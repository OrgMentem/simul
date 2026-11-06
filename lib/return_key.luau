--!strict
-- Pane size is a heuristic: a Mac pane narrower than 65 cells or shorter
-- than 25 rows counts as touch. The Return key setting overrides that guess.
local ReturnKey = {}

function ReturnKey.touch(cols: number, rows: number): boolean
	return cols < 65 or rows < 25
end

function ReturnKey.read(value: any): string
	return if value == "send" or value == "newline" then value else "auto"
end

function ReturnKey.sends(mode: string?, touch: boolean?): boolean
	return mode == "send" or (ReturnKey.read(mode) == "auto" and touch ~= true)
end

function ReturnKey.submit(key: any, sends: boolean): boolean
	return key.name == "enter" and not key.ctrl and not key.alt
		and (key.meta == true or (not key.shift and sends))
end

return ReturnKey
