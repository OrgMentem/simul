--!strict
-- A turn that a restart cut off (a crash, a power loss): Tern restores the
-- panes of hidden tabs asleep, and omp goes on with the turn only once its pane
-- wakes (`omp --restore`). Until then the agent looks like one that finished.
--
-- Tern hibernates only an idle omp, so a sleeping pane whose session omp would
-- go on with was cut off. The host half asks that once for each pane that
-- sleeps (`CutOff.look`), by omp's own rules (its hasRestorableTurn and
-- restoreSession, omp 19.9): the turn of the session itself, and the subagents
-- it was running, which omp starts again also after a turn that ended. The
-- window half puts the answer on the agent (`CutOff.attach`), and **Continue**
-- on the card, or **Continue all**, wakes the pane (`wake-omp`).
local C = require("./contracts")
local Kv = require("./kv")

local CutOff = {}

export type Cut = C.CutOff

-- How many agents **Continue all** has waking at a time: each start is a new
-- omp and a model call, and all at once can bring down the Mac again.
CutOff.AT_ONCE = 2

local function key(window: string): string
	return "cut_off_v1:" .. C.window_name(window)
end

-- Arguments: `PANE`, `SESSION FILE` pairs. Prints `PANE<tab>AT<tab>TURN<tab>SUBS`
-- for each session, and `PANE<tab>-` for one whose end it cannot tell. It reads
-- the end of each file and decodes no line: a quote inside a JSON string is
-- escaped, so the patterns match keys only. A line that a crash cut short is no
-- entry, as for omp.
CutOff.SCRIPT = [==[
use strict; use warnings; use Time::Local qw(timegm); use File::Find; use JSON::PP;
sub when { my ($l) = @_;
  return undef unless defined $l && $l =~ /"timestamp":"(\d+)-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(\.\d+)?/;
  return timegm($6, $5, $4, $3, $2 - 1, $1) + ($7 || 0);
}
# The last $n bytes of a file as whole lines, and whether that is all of it.
sub tail { my ($f, $n) = @_;
  open(my $h, '<:raw', $f) or return;
  my $size = -s $h; my $from = $size > $n ? $size - $n : 0;
  seek($h, $from, 0); local $/; my $b = <$h>; close $h;
  return unless defined $b;
  my @l = split /\n/, $b;
  shift @l if $from > 0;
  # A crash can cut the last line short, or only its newline off.
  pop @l if @l && substr($b, -1) ne "\n" && !eval { JSON::PP->new->utf8->decode($l[-1]); 1 };
  return ($from == 0, [grep { /^\{.*\}\s*$/s } @l]);
}
sub entry { my ($l) = @_;
  my %e = (type => '', custom => '', role => '', stop => '');
  $e{type} = $1 if $l =~ /^\{"type":"(\w+)"/;
  # The entry's own keys: first in most types, last in the ones with data.
  my @k = $l =~ /"id":"([^"]*)","parentId":(null|"[^"]*"),"timestamp":/g;
  if (@k) {
    ($e{id}, $e{up}) = $l =~ /^\{"type":"\w+","id":/ ? @k[0, 1] : @k[-2, -1];
    $e{up} =~ s/"//g;
    $e{leaf} = $1 if $e{type} eq 'model_usage' && $l =~ /"activeLeafId":(null|"[^"]*")/;
    $e{leaf} =~ s/"//g if defined $e{leaf};
  }
  if ($e{type} eq 'message') {
    ($e{at}) = $l =~ /("timestamp":"[^"]*")/;
    ($e{role}) = $l =~ /"message":\{"role":"(\w+)"/;
    $e{role} = '' unless defined $e{role};
    if ($e{role} eq 'assistant') {
      my @s = $l =~ /"stopReason":"(\w+)"/g;
      $e{stop} = $s[-1] if @s;
      $e{calls} = 1 if index($l, '"type":"toolCall"') >= 0;
      $e{resumed} = 1 if index($l, '"errorMessage":"Previous OMP process exited before completing the turn."') >= 0;
      $e{complete} = 1 if index($l, '"completedAt":') >= 0;
    } elsif ($e{role} eq 'custom') {
      ($e{custom}) = $l =~ /"customType":"([^"]*)"/;
    }
  } elsif ($e{type} eq 'custom' || $e{type} eq 'custom_message') {
    ($e{custom}) = $l =~ /"customType":"([^"]*)"/;
    $e{hidden} = 1 if index($l, '"excludeFromContext":true') >= 0;
    if (($e{custom} || '') eq 'session_exit') {
      ($e{exit}) = $l =~ /"kind":"(\w+)"/;
      $e{exit} = '' unless defined $e{exit};
    }
  }
  $e{custom} = '' unless defined $e{custom};
  return \%e;
}
my $SNAP = 'eval-state-context';
sub snapshot { my ($e) = @_; return $e->{custom} eq $SNAP && ($e->{type} eq 'custom_message' || $e->{role} eq 'custom'); }
# omp's findTailIndex: the message that says how the session ended, -1 for none;
# undef when the lines read do not reach it.
sub end_of { my ($t, $whole) = @_;
  my ($e, $input) = (-1, 0);
  for (my $n = $#$t; $n >= 0; $n--) { my $s = $t->[$n];
    return $input ? $e : -1 if $s->{type} eq 'reset_boundary';
    if ($s->{type} eq 'custom_message') {
      $input = 1 if $s->{custom} ne $SNAP && !$s->{hidden};
      next;
    }
    next if $s->{type} ne 'message' || $s->{role} eq 'bashExecution' || $s->{role} eq 'pythonExecution';
    if (snapshot($s)) { $e = $n if $e < 0; next; }
    my $done = $s->{role} eq 'assistant' && $s->{stop} eq 'stop';
    return $e >= 0 && ($input || !$done) ? $e : $n;
  }
  return $whole ? $e : undef;
}
# omp's hasRestorableTurn: 1, 0, or undef when the lines read do not tell.
sub cut { my ($t, $whole) = @_;
  my $e = end_of($t, $whole);
  return undef unless defined $e;
  return 0 if $e < 0;
  for (my $n = $#$t; $n > $e; $n--) {
    next unless defined $t->[$n]{exit};
    return 0 if $t->[$n]{exit} eq 'normal';
  }
  my $m = $t->[$e];
  if ($m->{resumed} && $m->{stop} eq 'aborted') {
    return 1 if $m->{complete};
    for (my $n = $e - 1; $n >= 0; $n--) { my $s = $t->[$n];
      last if $s->{type} eq 'reset_boundary';
      next if $s->{type} ne 'message' && $s->{type} ne 'custom_message';
      return 1 unless snapshot($s);
      return cut([@$t[0 .. $n]], $whole);
    }
    return $whole ? 1 : undef;
  }
  return 0 if $m->{role} eq 'assistant' && !$m->{calls};
  if ($m->{role} eq 'toolResult') {
    for (my $n = $e; $n >= 0; $n--) { my $s = $t->[$n];
      return 1 if $s->{type} eq 'reset_boundary';
      next if $s->{role} ne 'assistant';
      return $s->{stop} eq 'error' || $s->{stop} eq 'aborted' ? 0 : 1;
    }
    return $whole ? 1 : undef;
  }
  return 1;
}
# The entries of a session's active branch (omp's getBranch): a rewind or /tree
# leaves others in the file. Undef when the lines read do not hold its end.
sub branch { my ($t, $whole) = @_;
  my @own = grep { defined $_->{id} && $_->{type} ne 'session' } @$t;
  return $whole ? [] : undef unless @own;
  my %by = map { $_->{id} => $_ } @own;
  my $leaf = defined $own[-1]{leaf} ? $own[-1]{leaf} : $own[-1]{id};
  return [] if $leaf eq 'null';
  if (!$by{$leaf}) {
    return undef unless $whole;
    my ($last) = grep { !defined $_->{leaf} || $_->{leaf} eq $_->{id} } reverse @own;
    return [] unless $last;
    $leaf = $last->{id};
  }
  my @b;
  while (my $e = delete $by{$leaf}) { unshift @b, $e; $leaf = $e->{up}; }
  return \@b;
}
# Whether a file's session was cut off, and when it wrote its last message. omp
# judges a session by its active branch ($tree), a subagent by its whole file.
sub judge { my ($f, $tree) = @_;
  for my $n (1 << 18, 1 << 22, 1 << 25) {
    my ($whole, $l) = tail($f, $n) or return;
    my $t = [map { entry($_) } @$l];
    $t = branch($t, $whole) if $tree;
    next unless $t;
    my $c = cut($t, $whole);
    next if !defined $c && !$whole;
    my ($last) = grep { $_->{type} eq 'message' } reverse @$t;
    return ($c, $last ? when($last->{at}) : undef);
  }
  return;
}
# When the session's last omp began, and the subagents it started again.
sub began { my ($f) = @_;
  for my $n (1 << 20, 1 << 24, 1 << 28) {
    my ($whole, $l) = tail($f, $n) or return;
    my %again;
    for my $s (reverse @$l) {
      next unless $s =~ /^\{"type":"custom"/;
      return (when($s), \%again) if index($s, '"customType":"session_activation"') >= 0;
      $again{$1} = 1 if $s =~ /"customType":"subagent_reactivation".*?"data":"([^"]*)"/;
    }
    return if $whole;
  }
  return;
}
sub revivable { my ($f) = @_;
  open(my $h, '<:raw', $f) or return 0;
  my $found = 0;
  while (my $l = <$h>) {
    if ($l =~ /^\{"type":"session_init"/) { $found = $l =~ /"isolated":true/ ? 0 : 1; }
    last if $. > 40;
  }
  close $h; return $found;
}
sub look { my ($file) = @_;
  my ($turn, $at) = judge($file, 1);
  return unless defined $turn && defined $at;
  my $subs = 0;
  (my $dir = $file) =~ s/\.jsonl$//;
  if (-d $dir) {
    my @f;
    find({ no_chdir => 1, wanted => sub {
      push @f, $_ if /([^\/]+)\.jsonl$/ && $1 !~ /^__advisor(\.|$)/ && index($1, '.bak') < 0 && -f $_;
    } }, $dir);
    my ($start, $again) = @f ? began($file) : ();
    if (defined $start) {
      for my $f (@f) {
        my ($id) = $f =~ /([^\/]+)\.jsonl$/;
        next if !$again->{$id} && (stat $f)[9] < int($start);
        next if -e "$f.tombstone";
        my ($c, $t) = judge($f, 0);
        next unless $c && defined $t && ($t > $start || $again->{$id}) && revivable($f);
        $subs++; $at = $t if $t > $at;
      }
    }
  }
  return join "\t", int($at), $turn, $subs;
}
$| = 1;
while (@ARGV >= 2) {
  my ($pane, $file) = (shift @ARGV, shift @ARGV);
  # A file that breaks a rule of this script says nothing of the others.
  my $said = eval { look($file) };
  print $pane, "\t", defined $said ? $said : '-', "\n";
}
]==]

-- The answers in the script's output, by pane: false for a session that ended
-- well or tells nothing.
function CutOff.read(stdout: string): { [string]: Cut | false }
	local out: { [string]: Cut | false } = {}
	for pane, said in string.gmatch(stdout, "(%d+)\t([^\n]*)\n") do
		local at, turn, subs = string.match(said :: string, "^(%d+)\t([01])\t(%d+)$")
		local n = if subs ~= nil then tonumber(subs) :: number else 0
		out[pane] = if turn == "1" or n > 0 then { at = tonumber(at) :: number, turn = turn == "1", subs = n } else false
	end
	return out
end

-- Host half ----------------------------------------------------------------------

-- The most sessions one run asks about, and how long it may take: the first
-- run after a restart reads files that no cache holds yet.
local MOST = 40
local TIMEOUT_MS = 60000
CutOff.RETRY_S = 60

-- The session file each sleeping pane was asked about, and what was found.
-- `slept` counts the looks that had a pane awake: an answer about a sleep that
-- ended says nothing of the next one.
local asked: { [string]: string } = {}
local slept: { [string]: number } = {}
local found: { [string]: Cut } = {}
local busy = false
local retry_at = 0

-- A new primary asks again (another VM's answers are not here).
function CutOff.reset()
	asked, slept, found, busy, retry_at = {}, {}, {}, false, 0
end

-- One window's part of a look (`tern inspect`'s `rows`). A sleeping pane's
-- session does not change, so each is asked once until its pane is awake.
-- `rt` runs the script, `api` holds the store.
function CutOff.look(rt: any, api: any, window: string, rows: { any }, owns: (number?) -> boolean, warn: (key: string, ...any) -> ())
	local sleeping: { string } = {}
	local due: { { id: string, file: string, slept: number } } = {}
	local args: { string } = { "/usr/bin/perl", "-e", CutOff.SCRIPT, "--" }
	local free = not busy and os.time() >= retry_at
	for _, row in rows do
		if type(row) ~= "table" or type(row.pane) ~= "number" then continue end
		local id = string.format("%d", row.pane)
		local file = row.omp_session_file
		if row.hibernated ~= true or row.exited ~= nil or type(file) ~= "string" or file == "" then
			asked[id], found[id], slept[id] = nil, nil, (slept[id] or 0) + 1
			continue
		end
		table.insert(sleeping, id)
		if asked[id] ~= file then
			found[id] = nil
			if free and #due < MOST then
				table.insert(due, { id = id, file = file, slept = slept[id] or 0 })
				table.insert(args, id)
				table.insert(args, file)
			end
		end
	end
	local name = key(window)
	-- What the store says of a pane with no answer yet stands (a reload, a run
	-- that failed).
	local function publish()
		local stored = api.kv.get(name)
		local out: { [string]: Cut } = {}
		for _, id in sleeping do
			out[id] = if asked[id] ~= nil then found[id] elseif type(stored) == "table" then C.read_cut_off(stored[id]) else nil
		end
		local value = if next(out) ~= nil then out else nil
		if not Kv.equal(stored, value) and owns(nil) then
			Kv.fence(api, name, owns)
			Kv.set(api, name, value)
		end
	end
	publish()
	if #due == 0 then return end
	local mine = asked
	busy = true
	-- `cwd`: the plugin's folder may be gone (an update, a removal).
	local started, why = pcall(require("./deadline").run, rt, args, { timeout_ms = TIMEOUT_MS, cwd = "/" }, function(result: any)
		-- A new tenure asks by itself.
		if asked ~= mine then return end
		busy = false
		local answers = CutOff.read(result.stdout)
		if result.status ~= 0 or result.timed_out then
			retry_at = os.time() + CutOff.RETRY_S
			warn("cut-off", "cannot look for turns that a restart interrupted", result.status, result.stderr)
			-- The run ended in the first session with no answer: the next run
			-- goes on after it, and its mark stays as it is.
			local stored = api.kv.get(name)
			for _, one in due do
				if answers[one.id] == nil then
					answers[one.id] = (if type(stored) == "table" then C.read_cut_off(stored[one.id]) else nil) or false
					break
				end
			end
		end
		for _, one in due do
			local answer = answers[one.id]
			if answer == nil or (slept[one.id] or 0) ~= one.slept then continue end
			asked[one.id], found[one.id] = one.file, if answer then answer else nil
		end
		publish()
	end)
	if not started then
		busy = false
		retry_at = os.time() + CutOff.RETRY_S
		error(why, 0)
	end
end

-- Window half --------------------------------------------------------------------

-- Marks the sleeping agents of `list` (Hibernate.attach ran on it) that a
-- restart cut off.
function CutOff.attach(api: any, cx: any, list: { any })
	local ok, states = pcall(api.kv.get, key(cx:window_key()))
	if not ok or type(states) ~= "table" then return end
	for _, agent in list do
		if agent.sleep == "asleep" then agent.cut_off = C.read_cut_off(states[tostring(agent.pane)]) end
	end
end

-- Roster ------------------------------------------------------------------------

-- How long a wake may take before its place goes to the next agent (the
-- window's own limit is shorter), and how long a woken agent's card stays
-- without the row while the list still has it asleep.
local LOST_MS = 75000
local WOKEN_S = 20

-- `waiting`: the agents still to wake, in the lane's order; `going`: the
-- `wake-omp` record of each pane that wakes; `failed`: why one did not.
type Wait = { pane: number, at: number, all: boolean }
type Run = { waiting: { Wait }, going: { [number]: string }, failed: { [number]: string }, woken: { [number]: number } }
local runs: { [any]: Run } = setmetatable({}, { __mode = "k" }) :: any

local function run_of(ui: any): Run
	local run = runs[ui]
	if run == nil then
		run = { waiting = {}, going = {}, failed = {}, woken = {} }
		runs[ui] = run
	end
	return run
end

local function waits(run: Run, pane: number): boolean
	for _, wait in run.waiting do
		if wait.pane == pane then return true end
	end
	return false
end

-- The roster's side of a wake. `agent`: a pane's agent as the list has it now;
-- `make`: sends its `wake-omp` record and gives the id, nil when it could not
-- go; `later`: calls back after some ms.
export type Deps = {
	agent: (pane: number) -> C.Agent?,
	make: (agent: C.Agent) -> string?,
	later: (ms: number, fn: () -> ()) -> (),
}

-- Wakes the next agents. One that went on, was cut off again or (from
-- **Continue all**) dismissed while it waited is passed over. When a record
-- cannot go, nothing more starts, and the row offers the rest again.
local function step(ui: any, deps: Deps)
	local run = run_of(ui)
	local going = 0
	for _ in run.going do going += 1 end
	while going < CutOff.AT_ONCE and #run.waiting > 0 do
		local wait = table.remove(run.waiting, 1) :: Wait
		local agent = deps.agent(wait.pane)
		local cut = if agent ~= nil then agent.cut_off else nil
		if agent == nil or cut == nil or cut.at ~= wait.at or (wait.all and agent.dismissed) then continue end
		local id = deps.make(agent)
		if id == nil then
			table.clear(run.waiting)
			return
		end
		run.going[wait.pane] = id
		going += 1
		deps.later(LOST_MS, function() CutOff.answer(ui, id, "it took too long", deps) end)
	end
end

-- `all`: from **Continue all**, which leaves a dismissed agent alone.
function CutOff.start(ui: any, panes: { number }, all: boolean, deps: Deps)
	local run = run_of(ui)
	for _, pane in panes do
		local agent = deps.agent(pane)
		if agent ~= nil and agent.cut_off ~= nil and run.going[pane] == nil and not waits(run, pane) then
			run.failed[pane] = nil
			table.insert(run.waiting, { pane = pane, at = agent.cut_off.at, all = all })
		end
	end
	step(ui, deps)
end

-- You dismiss the agent of `pane`: it waits for no wake any more.
function CutOff.drop(ui: any, pane: number)
	local waiting = if runs[ui] ~= nil then runs[ui].waiting else {}
	for i = #waiting, 1, -1 do
		if waiting[i].pane == pane then table.remove(waiting, i) end
	end
end

-- The final answer to `wake-omp` record `id`: nil, or why the pane did not
-- wake. True when it was one of these.
function CutOff.answer(ui: any, id: string, why: string?, deps: Deps): boolean
	local run = runs[ui]
	for pane, record in if run ~= nil then run.going else {} do
		if record ~= id then continue end
		run.going[pane] = nil
		run.failed[pane] = why
		if why == nil then run.woken[pane] = os.time() end
		step(ui, deps)
		return true
	end
	return false
end

-- What the card of `agent` shows of it: "cut" (with why the last wake failed),
-- "wakes", "waits" (for its turn to wake), or nil.
function CutOff.shown(ui: any, agent: C.Agent, now: number): (string?, string?)
	if agent.cut_off == nil then return nil, nil end
	local run = runs[ui]
	if run == nil then return "cut", nil end
	if run.going[agent.pane] ~= nil then return "wakes", nil end
	if waits(run, agent.pane) then return "waits", nil end
	local at = run.woken[agent.pane]
	if at ~= nil and now - at <= WOKEN_S then return nil, nil end
	return "cut", run.failed[agent.pane]
end

-- The agents of `list` that **Continue all** wakes, and how many wake or wait
-- for their turn now. A dismissed one stays as it is.
function CutOff.count(ui: any, list: C.List, now: number): ({ number }, number)
	local out: { number } = {}
	local wakes = 0
	for _, agent in list.agents do
		local shown = if agent.dismissed ~= true then CutOff.shown(ui, agent, now) else nil
		if shown == "cut" then
			table.insert(out, agent.pane)
		elseif shown ~= nil then
			wakes += 1
		end
	end
	return out, wakes
end

return CutOff
