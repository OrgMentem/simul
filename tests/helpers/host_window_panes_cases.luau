--!nonstrict
local Cases = {}

function Cases.run()
	assert(require("./host_daemon_panes_cases").host("") == nil, "a window's own host half stores none")
	print("ok host daemon panes: a window's own host half stores none")
end

return Cases
