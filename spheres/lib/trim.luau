--!strict
-- `text` without the white space at its ends, in one pass: the pattern
-- `^%s*(.-)%s*$` is quadratic in a long run of spaces inside the text.
return function(text: string): string
	local first = string.find(text, "%S")
	return if first == nil then "" else string.match(text, "^.*%S", first) :: string
end
