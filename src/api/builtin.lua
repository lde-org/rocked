--- luarocks.build.builtin, which other backends call before or after they have done their own work.
return function()
	const loaded = package.loaded
	const fs = loaded["luarocks.fs"] --[[@as rocked.api.Fs]]
	const dir = loaded["luarocks.dir"] --[[@as rocked.api.Dir]]
	const path = loaded["luarocks.path"] --[[@as rocked.api.Path]]
	const util = loaded["luarocks.util"] --[[@as rocked.api.Util]]
	const cfg = loaded["luarocks.core.cfg"] --[[@as rocked.api.Cfg]]
	const builtin = {}
	loaded["luarocks.build.builtin"] = builtin

	---@class rocked.api.Native
	---@field sources string[]|string|nil
	---@field libraries string[]|string|nil
	---@field defines string[]|string|nil
	---@field incdirs string[]|string|nil
	---@field libdirs string[]|string|nil
	---@field [integer] string

	---@class rocked.api.Build
	---@field type string
	---@field modules table<string, string|rocked.api.Native>?
	---@field install table<string, table<string|integer, string>>?
	---@field copy_directories string[]?

	---@class rocked.api.Rockspec
	---@field name string
	---@field version string
	---@field build rocked.api.Build
	---@field variables table<string, string>

	---@param value string|string[]|nil
	---@return string[]
	local function toList(value)
		if type(value) == "table" then return value end
		return value and { value } or {}
	end

	--- What a rockspec without a list of modules means: all that is in src/, lua/ or lib/, or beside it.
	---@param libraries string[]?
	---@param incdirs string[]?
	---@param libdirs string[]?
	function builtin.autodetect_modules(libraries, incdirs, libdirs)
		const skipped = { spec = true, [".luarocks"] = true, lua_modules = true, ["test.lua"] = true, ["tests.lua"] = true }
		local root, prefix = ".", ""
		for _, name in ipairs({ "src", "lua", "lib" }) do
			if fs.is_dir(name) then
				root, prefix = name, name .. "/"
				break
			end
		end
		const modules = {} ---@type table<string, string|rocked.api.Native>
		for _, file in ipairs(fs.find(root)) do
			if not skipped[file:match("^[^/]*") or ""] then
				if file:find("%.lua$") then
					modules[path.path_to_module(file)] = prefix .. file
				elseif file:find("%.c$") then
					const handle = io.open(prefix .. file, "r")
					const text = handle and handle:read("*a") or ""
					if handle then handle:close() end
					modules[text:match("int%s+luaopen_([%w_]+)") or path.path_to_module(file)] = {
						sources = prefix .. file, libraries = libraries, incdirs = incdirs, libdirs = libdirs,
					}
				end
			end
		end

		const programs = fs.is_dir("src/bin") and "src/bin" or fs.is_dir("bin") and "bin" or nil
		local install ---@type { bin: string[] }?
		local copied ---@type string[]?
		if programs then
			const list = {} ---@type string[]
			for index, file in ipairs(fs.list_dir(programs)) do list[index] = programs .. "/" .. file end
			install = { bin = list }
		end
		for _, name in ipairs({ "doc", "docs", "samples", "tests" }) do
			if fs.is_dir(name) then
				copied = copied or {}
				copied[#copied + 1] = name
			end
		end
		return modules, install, copied
	end

	---@param into string[]
	---@param form string
	---@param values string|string[]|nil
	---@param variables table<string, string>
	local function addFlags(into, form, values, variables)
		const list = { unpack(toList(values)) }
		util.variable_substitutions(list, variables)
		for _, value in ipairs(list) do into[#into + 1] = form:format(value) end
	end

	---@param variables table<string, string>
	---@param ... string
	local function getCommand(variables, ...)
		const parts = {} ---@type string[]
		for index, name in ipairs({ ... }) do parts[index] = variables[name] or "" end
		return table.concat(parts, " ")
	end

	--- All compilers which lde uses take the arguments of gcc, also on Windows.
	---@param name string
	---@param module rocked.api.Native
	---@param variables table<string, string>
	---@param target string
	---@return boolean?
	---@return string? err
	local function compile(name, module, variables, target)
		const objects = {} ---@type string[]
		for _, source in ipairs(toList(module.sources or module --[[@as string[] ]])) do
			const object = source:gsub("%.[^.]*$", "") .. ".o"
			const args = { "-c", "-o", object, "-I" .. (variables.LUA_INCDIR or ""), source } ---@type string[]
			addFlags(args, "-D%s", module.defines, variables)
			addFlags(args, "-I%s", module.incdirs, variables)
			if not fs.execute(getCommand(variables, "CC", "CFLAGS"), unpack(args)) then return nil, "Failed compiling object " .. tostring(object) end
			objects[#objects + 1] = object
		end
		const args = { "-o", target, unpack(objects) } ---@type string[]
		addFlags(args, "-L%s", module.libdirs, variables)
		if cfg.gcc_rpath then addFlags(args, "-Wl,-rpath,%s", module.libdirs, variables) end
		addFlags(args, "-l%s", module.libraries, variables)
		if cfg.link_lua_explicitly then args[#args + 1] = dir.path(variables.LUA_LIBDIR, variables.LUALIB or "") end
		fs.make_dir(dir.dir_name(target))
		if not fs.execute(getCommand(variables, "LD", "LDFLAGS", "LIBFLAG"), unpack(args)) then
			return nil, "Failed compiling module " .. name
		end
		return true
	end

	---@param rockspec rocked.api.Rockspec
	---@param isDryRun boolean?
	function builtin.run(rockspec, isDryRun)
		const build, variables = rockspec.build, rockspec.variables
		for _, name in ipairs({ "CC", "LD", "CFLAGS", "LDFLAGS", "LIBFLAG" }) do variables[name] = variables[name] or os.getenv(name) or "" end
		if variables.LD == "" then variables.LD = variables.CC or "" end
		if not build.modules then
			const found, install, copied = builtin.autodetect_modules()
			build.modules, build.install, build.copy_directories = found, build.install or install, build.copy_directories or copied
		end
		const luaDir, libDir = path.lua_dir(rockspec.name, rockspec.version), path.lib_dir(rockspec.name, rockspec.version)
		for name, module in pairs(build.modules or {}) do
			const last = name:match("[^.]+$") or name
			if type(module) == "string" and module:find("%.lua$") then
				const isInit = dir.base_name(module) == "init.lua" and not name:find("%.init$")
				const folder = path.module_to_path(isInit and name .. ".init" or name)
				const target = dir.path(luaDir, folder, isInit and "init.lua" or last .. ".lua")
				if not isDryRun then
					fs.make_dir(dir.dir_name(target))
					const isDone, err = fs.copy(module, target)
					if not isDone then return nil, "Failed installing " .. module .. " in " .. target .. ": " .. tostring(err) end
				end
			else
				const target = dir.path(libDir, path.module_to_path(name), last .. "." .. cfg.lib_extension)
				const isDone, err = compile(name, type(module) == "table" and module or { module }, variables, target)
				if not isDone then return nil, err end
			end
		end
		if not isDryRun and fs.is_dir("lua") then return fs.copy_contents("lua", luaDir) end
		return true
	end
end
