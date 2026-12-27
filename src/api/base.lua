--- luarocks.fun, luarocks.dir and luarocks.util. Runs in the state of a backend, so it has no upvalues.
return function()
	const loaded = package.loaded
	const isWindows = package.config:sub(1, 1) == "\\"

	---@class rocked.api.Fun
	const fun = {}
	loaded["luarocks.fun"] = fun
	---@param list unknown[]
	---@param call function
	function fun.map(list, call)
		const out = {}
		for index = 1, #list do out[index] = call(list[index]) end
		return out
	end
	---@param list unknown[]
	---@param isWanted fun(item: unknown): boolean
	function fun.filter(list, isWanted)
		const out = {}
		for _, item in ipairs(list) do if isWanted(item) then out[#out + 1] = item end end
		return out
	end
	---@param list unknown[]
	---@param wanted unknown
	function fun.contains(list, wanted)
		for _, item in ipairs(list) do if item == wanted then return true end end
		return false
	end
	---@param one unknown[]
	---@param other unknown[]
	function fun.concat(one, other)
		const out = { unpack(one) }
		for _, item in ipairs(other) do out[#out + 1] = item end
		return out
	end
	---@param tbl table<string|integer, unknown>
	---@param call function
	function fun.traverse(tbl, call)
		const out = {}
		for key, value in pairs(tbl) do out[key] = type(value) == "table" and fun.traverse(value, call) or call(value) end
		return out
	end
	---@param list unknown[]
	function fun.reverse_in(list)
		for index = 1, math.floor(#list / 2) do list[index], list[#list - index + 1] = list[#list - index + 1], list[index] end
		return list
	end
	---@param list unknown[]
	---@param compare (fun(one: unknown, other: unknown): boolean)?
	function fun.sort_in(list, compare)
		table.sort(list, compare)
		return list
	end
	---@param call function
	function fun.flip(call)
		---@param one unknown
		---@param other unknown
		return function(one, other) return call(other, one) end
	end
	---@param list unknown[]
	---@param call function
	function fun.find(list, call)
		for _, item in ipairs(list) do
			const found = call(item)
			if found then return found end
		end
	end
	---@param call function
	function fun.partial(call, ...)
		const first, count = { ... }, select("#", ...)
		return function(...)
			const all, more = { unpack(first, 1, count) }, select("#", ...)
			for index = 1, more do all[count + index] = (select(index, ...)) end
			return call(unpack(all, 1, count + more))
		end
	end
	---@param call function
	function fun.memoize(call)
		const known = setmetatable({}, { __mode = "k" })
		---@param argument unknown
		return function(argument)
			if known[argument] == nil then known[argument] = call(argument) end
			return known[argument]
		end
	end

	---@class rocked.api.Dir
	const dir = {}
	loaded["luarocks.dir"] = dir
	loaded["luarocks.core.dir"] = dir
	---@param url string
	function dir.split_url(url)
		const protocol, pathname = tostring(url):match("^([^:]*)://(.*)")
		if protocol then return protocol, protocol == "file" and pathname:match("^/?(%a:.*)$") or pathname end
		return "file", dir.normalize(url)
	end
	---@param name string
	---@return string
	function dir.normalize(name)
		const protocol, rest = tostring(name):match("^(%a[%w+.-]+://)(.*)$")
		local text = (rest or tostring(name)):gsub("\\", "/")
		const drive = text:match("^%a:") or ""
		text = text:sub(#drive + 1)
		const isAbsolute, parts = text:sub(1, 1) == "/", {}
		for part in text:gmatch("[^/]+") do
			if part == ".." and #parts > 0 and parts[#parts] ~= ".." then
				parts[#parts] = nil
			elseif part ~= "." and not (part == ".." and isAbsolute) then
				parts[#parts + 1] = part
			end
		end
		text = drive .. (isAbsolute and "/" or "") .. table.concat(parts, "/")
		return (protocol or "") .. (text == "" and "." or text)
	end
	---@return string
	function dir.path(...)
		const parts = {}
		for index = 1, select("#", ...) do
			const part = (select(index, ...))
			for _, item in ipairs(type(part) == "table" and part or { part }) do if item ~= "" then parts[#parts + 1] = item end end
		end
		return #parts == 0 and "" or dir.normalize(table.concat(parts, "/"))
	end
	---@param name string
	---@return string
	function dir.base_name(name) return dir.normalize(name):match("[^/]*$") or "" end
	---@param name string
	---@return string
	function dir.dir_name(name) return dir.normalize(name):match("^(.*)/[^/]*$") or "" end
	---@param protocol string
	function dir.is_basic_protocol(protocol)
		return protocol == "http" or protocol == "https" or protocol == "ftp" or protocol == "file"
	end
	---@param url string
	---@return string
	function dir.deduce_base_dir(url)
		const known = { zip = "", git = "", tgz = "", tar = "", gz = "", bz2 = "" }
		return (dir.base_name(url):gsub("%.([^.]*)$", known):gsub("%.tar", ""))
	end

	---@class rocked.api.Arguments
	---@field n integer
	---@field [integer] unknown

	---@class rocked.api.Scheduled
	---@field fn function
	---@field args rocked.api.Arguments

	---@class rocked.api.Util
	const util = {}
	loaded["luarocks.util"] = util
	loaded["luarocks.core.util"] = util
	const scheduled = {} ---@type rocked.api.Scheduled[]
	-- What they print would be in the middle of what the program itself shows.
	function util.printout() end
	util.title, util.warning = util.printout, util.printout
	---@param default string?
	function util.this_program(default) return default or "luarocks" end
	function util.see_help() return "" end
	---@param text string
	function util.matchquote(text) return (text:gsub("[?%-+*%[%].%%()$^]", "%%%1")) end
	---@param text string
	---@param start string
	function util.starts_with(text, start) return text:sub(1, #start) == start end
	---@param text string
	---@param rest string
	function util.ends_with(text, rest) return rest == "" or text:sub(-#rest) == rest end
	---@param file string
	function util.exists(file)
		const handle = io.open(file, "r")
		if handle then handle:close() end
		return handle ~= nil
	end
	---@param text string
	function util.LQ(text) return ("%q"):format(text) end
	function util.lua_versions() return coroutine.wrap(function() coroutine.yield("5.1") end) end
	---@param tbl table<string|integer, unknown>
	function util.keys(tbl)
		const out = {}
		for key in pairs(tbl) do out[#out + 1] = key end
		return out
	end
	---@param tbl table<string|integer, unknown>
	---@param order (fun(one: unknown, other: unknown): boolean)|nil|unknown[]
	---@return fun(): string|integer|nil, unknown
	function util.sortedpairs(tbl, order)
		const keys = util.keys(tbl)
		if type(order) == "function" then
			table.sort(keys, order)
		else
			table.sort(keys, function(one, other)
				if type(one) == type(other) and type(one) ~= "table" and type(one) ~= "boolean" then return (one --[[@as number]]) < (other --[[@as number]]) end
				return tostring(one) < tostring(other)
			end)
		end
		local index = 0
		return function()
			index += 1
			const key = keys[index]
			if key ~= nil then return key, tbl[key] end
		end
	end
	---@param tbl table<string|integer, unknown>
	function util.deep_copy(tbl)
		const out = {}
		for key, value in pairs(tbl) do out[key] = type(value) == "table" and util.deep_copy(value) or value end
		return out
	end
	---@param tbl table<string|integer, unknown>
	util.make_shallow_copy = function(tbl)
		const out = {}
		for key, value in pairs(tbl) do out[key] = value end
		return out
	end
	---@param into table<string|integer, unknown>
	---@param from table<string|integer, unknown>
	function util.deep_merge(into, from)
		for key, value in pairs(from) do
			if type(value) == "table" and type(into[key]) == "table" then util.deep_merge(into[key] --[[@as table<string|integer, unknown>]], value) else into[key] = value end
		end
	end
	---@param into table<string|integer, unknown>
	---@param from table<string|integer, unknown>
	function util.deep_merge_under(into, from)
		for key, value in pairs(from) do
			if type(value) == "table" and type(into[key]) == "table" then util.deep_merge_under(into[key] --[[@as table<string|integer, unknown>]], value)
			elseif into[key] == nil then into[key] = value end
		end
	end
	---@param text string
	---@param separator string
	function util.split_string(text, separator)
		const out = {}
		for part in (text .. separator):gmatch("(.-)" .. util.matchquote(separator)) do out[#out + 1] = part end
		return out
	end
	--- Replaces each $(NAME). One that nobody knows becomes nothing.
	---@param tbl table<string|integer, unknown>
	---@param variables table<string, string>
	function util.variable_substitutions(tbl, variables)
		for key, value in pairs(tbl) do
			if type(value) == "string" then
				tbl[key] = value:gsub("%$%((%a[%a%d_]+)%)", function(name) return variables[name] ~= nil and tostring(variables[name]) or "" end)
			end
		end
	end
	---@param command string
	---@param format ("*l"|"*a")?
	function util.popen_read(command, format)
		const handle = io.popen(command .. (isWindows and " 2>NUL" or " 2>/dev/null"))
		const text = handle and (format == "*a" and handle:read("*a") or handle:read("*l")) or ""
		if handle then handle:close() end
		return text or ""
	end
	---@param call function
	function util.schedule_function(call, ...)
		const item = { fn = call, args = { n = select("#", ...), ... } --[[@as rocked.api.Arguments]] } ---@type rocked.api.Scheduled
		scheduled[#scheduled + 1] = item
		return item
	end
	---@param item unknown
	function util.remove_scheduled_function(item)
		for index, other in ipairs(scheduled) do
			if other == item then return table.remove(scheduled, index) end
		end
	end
	function util.run_scheduled_functions()
		while #scheduled > 0 do
			const item = table.remove(scheduled)
			item.fn(unpack(item.args, 1, item.args.n))
		end
	end
end
