-- A private plugin directory for a test of the host/window request handoff.
return function(api)
	local old = { api.fs, api.json, api.plugin, api.sha256 }
	local files, dirs, values = {}, {}, {}
	local serial = 0
	api.fs = {
		list = function(dir)
			local out = {}
			for file in files do if file:match("^(.*)/[^/]+$") == dir then table.insert(out, file:match("([^/]+)$")) end end
			table.sort(out); return out
		end,
		exists = function(path) return files[path] ~= nil or dirs[path] == true end,
		mkdir = function(path) dirs[path] = true end,
		write = function(path, text) files[path] = text end, read = function(path) return assert(files[path]) end,
		remove = function(path) files[path] = nil end,
	}
	api.plugin = api.plugin or { data = "/request-fixture" }
	api.sha256 = api.sha256 or require("./fake_sha256")
	api.json = table.clone(api.json or {})
	api.json.encode = function(v)
		if old[2] and (type(v) ~= "table" or not v.op) then return old[2].encode(v) end
		serial += 1
		local text = "value-" .. serial
		values[text] = table.clone(v)
		return text
	end
	api.json.decode = function(text) return table.clone(assert(values[text])) end
	local function cleanup() api.fs, api.json, api.plugin, api.sha256 = old[1], old[2], old[3], old[4] end
	local function snapshot()
		local live = {}
		for _, text in files do
			local key = text:match("^%d+\n(.*)$") or text
			live[key] = values[key]
		end
		return { files = table.clone(files), dirs = table.clone(dirs), values = live, serial = serial }
	end
	local function restore(saved)
		files, dirs, values, serial = saved.files, saved.dirs, saved.values, saved.serial
	end
	return cleanup, snapshot, restore
end
