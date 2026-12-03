-- Prints, for each hostile word, its bytes as a printf format (octal escapes)
-- (after a `w`) and simul.shell_quote of it, space-separated, for tests/shell-quote.test.sh.
local simul = require("../../lib/simul")

local words = {
	"it's",
	"a\\b",
	"\\",
	"'",
	"x\\';open -a Calculator;echo \\'b",
	"a b",
	"$HOME `id` $(id)",
	"end\\",
	"\\\\'",
	"%s %d",
	"",
}
for _, word in words do
	local escaped = string.gsub(word, ".", function(char: string): string
		return string.format("\\%03o", string.byte(char))
	end)
	print("w" .. escaped .. " " .. simul.shell_quote(word))
end
