--- luarocks.fs. The current directory is the one of the process, as backends also use the functions of Lua.
---@class rocked.api.Host
---@field exists fun(file: string): boolean
---@field isDir fun(file: string): boolean
---@field isFile fun(file: string): boolean
---@field list fun(dir: string): string[]
---@field find fun(dir: string): string[]
---@field delete fun(file: string): boolean
---@field currentDir fun(): string
---@field changeDir fun(dir: string): boolean
---@field isToolAvailable fun(name: string): boolean
---@field makeDir fun(dir: string): boolean
---@field copy fun(from: string, to: string): boolean
---@field move fun(from: string, to: string): boolean
---@field makeExecutable fun(file: string)
---@field execute fun(command: string, isQuiet: boolean?, isPlain: boolean?): boolean
---@field message fun(text: string)
---@field compareVersions fun(one: string, other: string): number
---@field satisfies fun(version: string, constraint: string): boolean
---@field download fun(url: string, file: string): boolean?, string?
---@field unpack fun(archive: string, dir: string): boolean?, string?
---@field gunzip fun(file: string, target: string): boolean?, string?

---@param host rocked.api.Host
return function(host)
	const loaded = package.loaded
	const dir = loaded["luarocks.dir"] --[[@as rocked.api.Dir]]
	const isWindows = package.config:sub(1, 1) == "\\"
	---@class rocked.api.Fs
	const fs = {}
	loaded["luarocks.fs"] = fs
	const above = {} ---@type string[] # Where `pop_dir` goes back to.

	function fs.init() end
	---@param file string
	function fs.exists(file) return host.exists(file) end
	---@param file string
	function fs.is_dir(file) return host.isDir(file) end
	---@param file string
	function fs.is_file(file) return host.isFile(file) end
	function fs.current_dir() return host.currentDir() end
	function fs.set_time() return true end
	---@param file string
	function fs.is_writable(file) return host.exists(file) end
	---@param file string
	---@param relativeTo string?
	---@return string
	function fs.absolute_name(file, relativeTo)
		file = dir.normalize(file)
		if file:sub(1, 1) == "/" or file:find("^%a:") or file:find("^%a[%w+.-]+://") then return file end
		return dir.path(relativeTo or fs.current_dir(), file)
	end
	dir.absolute_name = fs.absolute_name
	---@param file string
	function fs.is_lua(file)
		const handle = io.open(file, "rb")
		const text = handle and handle:read("*a") or ""
		if handle then handle:close() end
		return handle ~= nil and loadstring((text:gsub("^#[^\n]*", ""))) ~= nil
	end

	---@param name string
	---@return boolean?
	---@return string? err
	function fs.change_dir(name)
		if type(name) ~= "string" or not host.isDir(name) then return nil, "directory not found: " .. tostring(name) end
		above[#above + 1] = fs.current_dir()
		host.changeDir(name)
		return true
	end
	function fs.pop_dir()
		const before = table.remove(above)
		if before then host.changeDir(before) end
		return before ~= nil
	end
	function fs.change_dir_to_root() return fs.change_dir("/") end

	---@param name string
	function fs.make_dir(name) return host.makeDir(name) end
	---@param name string
	function fs.remove_dir_if_empty(name) if host.isDir(name) and #fs.list_dir(name) == 0 then host.delete(name) end end
	fs.remove_dir_tree_if_empty = fs.remove_dir_if_empty
	---@param name string
	---@return string?
	---@return string? err
	function fs.make_temp_dir(name)
		const base = os.getenv("TMPDIR") or os.getenv("TEMP") or os.getenv("TMP") or "/tmp"
		for attempt = 1, 1000 do
			const place = dir.path(base, ("luarocks_%s-%d-%d"):format(name:gsub("[/\\]", "_"), os.time(), attempt))
			if not host.exists(place) and host.makeDir(place) then return place end
		end
		return nil, "cannot make a temporary directory"
	end

	---@param at string?
	---@return string[]
	function fs.list_dir(at) return host.list(at or fs.current_dir()) end
	---@param at string?
	---@return string[]
	function fs.find(at) return host.find(at or fs.current_dir()) end
	---@param at string?
	---@return fun(): string?
	function fs.dir(at)
		const names = fs.list_dir(at)
		local index = 0
		return function()
			index += 1
			return names[index]
		end
	end
	fs.dir_iterator = fs.dir

	---@param source string
	---@param target string
	---@param permissions string?
	---@return boolean?
	---@return string? err
	function fs.copy(source, target, permissions)
		if host.isDir(target) then target = dir.path(target, dir.base_name(source)) end
		if not host.isFile(source) then return nil, "no such file: " .. tostring(source) end
		if not host.copy(source, target) then return nil, "cannot copy " .. source .. " to " .. target end
		if permissions == "exec" then host.makeExecutable(target) end
		return true
	end
	---@param source string
	---@param target string
	---@return boolean?
	---@return string? err
	function fs.copy_binary(source, target) return fs.copy(source, target, "exec") end
	---@param source string
	---@param target string
	---@param permissions string?
	---@return boolean?
	---@return string? err
	function fs.copy_contents(source, target, permissions)
		if not host.isDir(source) then return nil, source .. " is not a directory" end
		for _, name in ipairs(fs.find(source)) do
			const from, to = dir.path(source, name), dir.path(target, name)
			if host.isDir(from) then
				host.makeDir(to)
			else
				host.makeDir(dir.dir_name(to))
				const isDone, err = fs.copy(from, to, permissions)
				if not isDone then return nil, err end
			end
		end
		return true
	end
	---@param source string
	---@param target string
	---@param permissions string?
	---@return boolean?
	---@return string? err
	function fs.move(source, target, permissions)
		if host.isDir(target) then target = dir.path(target, dir.base_name(source)) end
		if not host.move(source, target) then return nil, "cannot move " .. source .. " to " .. target end
		if permissions == "exec" then host.makeExecutable(target) end
		return true
	end
	---@param name string
	function fs.delete(name) return host.delete(name) end
	---@param file string
	---@param mode string?
	function fs.set_permissions(file, mode)
		if mode == "exec" then host.makeExecutable(file) end
		return true
	end

	---@param text unknown
	function fs.Q(text)
		const plain = tostring(text)
		if isWindows then return '"' .. plain:gsub('"', '\\"') .. '"' end
		return "'" .. plain:gsub("'", "'\\''") .. "'"
	end
	---@param command string
	function fs.quote_args(command, ...)
		const parts = { command }
		for index = 1, select("#", ...) do
			const part = (select(index, ...))
			parts[#parts + 1] = fs.Q(part)
		end
		return table.concat(parts, " ")
	end
	---@param directory string
	---@param command string
	function fs.command_at(directory, command) return (isWindows and "cd /d " or "cd ") .. fs.Q(directory) .. " && " .. command end
	---@param command string
	function fs.quiet(command) return command .. (isWindows and " 1> NUL 2> NUL" or " 1> /dev/null 2> /dev/null") end
	---@param command string
	function fs.quiet_stderr(command) return command .. (isWindows and " 2> NUL" or " 2> /dev/null") end
	---@param name string
	---@param value unknown
	function fs.export_cmd(name, value)
		return isWindows and ('SET "%s=%s"'):format(name, value) or ("export %s=%s"):format(name, fs.Q(value))
	end
	---@param command string
	function fs.execute_string(command) return host.execute(command) end
	---@param command string
	function fs.execute(command, ...) return host.execute(fs.quote_args(command, ...)) end
	---@param command string
	function fs.execute_quiet(command, ...) return host.execute(fs.quote_args(command, ...), true) end
	---@param variables table<string, string>
	---@param command string
	function fs.execute_env(variables, command, ...)
		const parts = {}
		for name, value in pairs(variables or {}) do parts[#parts + 1] = fs.export_cmd(name, tostring(value)) end
		parts[#parts + 1] = fs.quote_args(command, ...)
		return host.execute(table.concat(parts, isWindows and " && " or "; "))
	end
	---@param program string
	---@param name string
	function fs.is_tool_available(program, name)
		if host.isToolAvailable(program) then return true end
		return nil, ("'%s' program not found. Make sure %s is installed and is available in your PATH"):format(program, name or program)
	end

	---@param url string
	---@param file string
	---@return boolean
	---@return string? file # Or the error.
	---@return boolean?
	function fs.download(url, file)
		const target = fs.absolute_name(file or dir.base_name(url))
		const isDone, err = host.download(url, target)
		if not isDone then return false, err end
		return true, target, false
	end
	---@param archive string
	---@return boolean?
	---@return string? err
	function fs.unpack_archive(archive)
		const isDone, err = host.unpack(fs.absolute_name(archive), fs.current_dir())
		if not isDone then return nil, err end
		return true
	end
	fs.unzip = fs.unpack_archive
	---@param file string
	---@param target string
	function fs.gunzip(file, target) return host.gunzip(file, target or (file:gsub("%.gz$", ""))) end
	function fs.get_md5() return nil, "no MD5 checksums here" end
	function fs.check_md5() return true end

	---@param command string?
	os.execute = function(command)
		if command == nil then return 1 end
		return host.execute(command, false, true) and 0 or 256
	end
	print = function() end
	-- As the real one does, for `io.write(a):write(b)`.
	const streams = io --[[@as unknown]] --[[@as table<string, unknown>]]
	streams.write = function() return io.stdout end
	const silent = { write = function() return io.stdout end, flush = function() end, setvbuf = function() end, close = function() end }
	io.stdout = silent --[[@as unknown]] --[[@as file*]]

	const fetch = {}
	loaded["luarocks.fetch"] = fetch
	---@param url string
	---@param file string
	function fetch.fetch_url(url, file)
		const protocol, pathname = dir.split_url(url)
		if protocol == "file" then return fs.absolute_name(pathname) end
		const isDone, target = fs.download(url, file)
		if not isDone then return nil, "Failed downloading " .. url .. ": " .. tostring(target), "network" end
		return target
	end
end
