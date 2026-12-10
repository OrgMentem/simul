--!strict
local Budget = {}
Budget.DEFAULT = "32000"
Budget.CHOICES = { { Budget.DEFAULT, "32k" }, { "16000", "16k" }, { "24000", "24k" }, { "48000", "48k" }, { "off", "Off" } }

function Budget.valid(value: any): boolean
	for _, option in Budget.CHOICES do
		if option[1] == value then return true end
	end
	return false
end

return Budget
