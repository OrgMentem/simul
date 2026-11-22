--!strict
-- The plain Luau CLI has no tern.sha256. Return deterministic hex in the
-- same format, using two 32-bit hashes over the whole input.
return function(data: string): string
	local a, b = 2166136261, 5381
	for i = 1, #data do
		local c = string.byte(data, i)
		local x = bit32.bxor(a, c)
		a = (bit32.lshift(x, 24) + x * 403) % 4294967296
		b = (b * 33 + c) % 4294967296
	end
	return string.format("%08x%08x", a, b) .. string.rep("0", 48)
end
