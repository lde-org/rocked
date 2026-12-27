const environment = require("env")
const lua = require("lua-sys")
const luarocks = require("rocked.backend")

const rocked = {}

---@class rocked.raw.Description
---@field summary string
---@field detailed string
---@field homepage string
---@field license string

---@class rocked.raw.NativeSource
---@field sources string[]
---@field defines string[]?
---@field libraries string[]?
---@field incdirs string[]?
---@field libdirs string[]?

---@alias rocked.raw.BuildSource
--- | string
--- | rocked.raw.NativeSource

---@class rocked.raw.BuildInstall
---@field lua table<string, string>?
---@field bin table<string, string>?
---@field lib table<string, string>?
---@field conf table<string, string>?

---@class rocked.raw.PlatformBuild
---@field modules table<string, rocked.raw.BuildSource>?
---@field install rocked.raw.BuildInstall?

---@class rocked.raw.Build
---@field type string
---@field modules table<string, rocked.raw.BuildSource>?
---@field install rocked.raw.BuildInstall?
---@field copy_directories string[]?
---@field platforms table<string, rocked.raw.PlatformBuild>?
---@field makefile string?
---@field build_target string?
---@field install_target string?
---@field variables table<string, string>?
---@field build_variables table<string, string>?
---@field install_variables table<string, string>?
---@field build_command string?
---@field install_command string?
---@field build_pass boolean?
---@field install_pass boolean?
---@field cmake string? # Instead of a CMakeLists.txt.
---@field patches table<string, string>?
---@field extra_files table<string, string>?

--- The rockspec `test` section: `type` selects the backend, `script`/`command` are
--- the command backend's payload, `flags` are prepended to the runner's args.
---@class rocked.raw.Test
---@field type string?
---@field script string?
---@field command string?
---@field flags string[]?
---@field busted_executable string?
---@field platforms table<string, { flags: string[]? , script: string?, command: string? }>?

--- The rockspec `source` section. `dir` names the source directory inside an
--- archive, `file` the archive's own name, `md5` its expected digest.
---@class rocked.raw.Source
---@field url string
---@field branch string?
---@field tag string?
---@field dir string?
---@field file string?
---@field md5 string?

---@class rocked.raw.Output
---@field version string
---@field package string
---@field rockspec_format string?
---@field description rocked.raw.Description?
---@field source rocked.raw.Source
---@field dependencies string[]?
---@field build_dependencies string[]?
---@field test_dependencies string[]?
---@field external_dependencies table<string, { library?: string|string[], header?: string|string[], program?: string|string[] }>?
---@field test rocked.raw.Test?
---@field build rocked.raw.Build

--- Runs something in another directory.
---@generic T
---@param dir string?
---@param body fun(): boolean, T
---@return boolean
---@return T
local function runIn(dir, body)
	if not dir then return body() end
	const before = environment.cwd()
	environment.chdir(dir)
	const isDone, one, other = pcall(body)
	environment.chdir(before)
	if not isDone then error(one, 0) end
	return one, other
end

const DEFAULT_INSTRUCTION_LIMIT = 1e7
const DEFAULT_MEMORY_LIMIT = 64 * 1024 * 1024
const BYTECODE_SIGNATURE = 27

---@class rocked.Permissions
---@field execute? fun(command: string): boolean # allow running `command`; default: allow

---@class rocked.SandboxOpts
---@field packagePath string? # package.path for require() inside the sandbox
---@field cpath string?
---@field cwd string? # Where the backend starts. That of the whole process changes meanwhile.
---@field libDir string? # what luarocks.path.lib_dir() resolves to
---@field tree string? # Where rocks are installed, as LuaRocks does it. Backends look for others in there.
---@field modulesDir string? # Where the modules of all rocks are.
---@field name string? # Of the rock which is built.
---@field version string?
---@field download (fun(url: string, file: string): boolean?, string?)?
---@field unpack (fun(archive: string, dir: string): boolean?, string?)?
---@field gunzip (fun(file: string, target: string): boolean?, string?)?
---@field instructionLimit number?
---@field memoryLimit number? # bytes the guest state may hold; 0 removes the cap
---@field permissions rocked.Permissions? # per-action gates; unlisted actions default to allow
---@field luaBin string? # interpreter path backends see as cfg.variables.LUA
---@field onMessage fun(message: string)? # gets what a backend prints as an error
---@field luaDir string? # mock Lua install dir backends see as cfg.variables.LUA_DIR
---@field luaIncDir string?
---@field luaLibDir string?
---@field variables table<string, string>? # extra cfg.variables entries (overrides)

--- A rockspec runs with an empty environment. The shared string metatable stays
--- intact: rockspecs compute versions from strings (`("1.0"):gsub(...)`) and
--- LuaRocks accepts that, so detaching it rejected ~5% of published rockspecs for
--- no security gain — the string library does no I/O and `load` is not in the
--- environment.
const ROCKSPEC_ENV = {}

--- Guest functions are rejected; only data crosses the boundary.
---@param v unknown
---@return unknown
local function materialize(v)
	if type(v) == "function" then
		error("rockspec contains executable values (functions); only data is supported", 0)
	end
	if type(v) ~= "table" then return v end
	local mt = getmetatable(v)
	if not (mt and rawget(mt, "_is_lua_value") == true) then return v end
	local out = {}
	for k, val in (v --[[@as lua.Table]]):pairs() do
		out[materialize(k)] = materialize(val)
	end
	return out
end

--- A chunk's environment is its whole view of the world, so building it from the
--- whitelist *is* the isolation: the guest keeps its standard library, the sandboxed
--- chunk never sees it. Clearing the globals table key by key instead cost a bridge
--- round trip per key (~0.7 µs, hundreds per state) and tripped a LuaJIT trace-exit
--- bug (lj_snap_restore) on the bulk deletion.
local ENV_LOADER = [==[
	local source, chunkName, names = ...
	local env = {}
	for i = 1, #names do
		local name = names[i]
		env[name] = _G[name]
	end
	local f, err = loadstring(source, chunkName)
	if not f then error(err, 0) end
	setfenv(f, env)
	return f, env
]==]

---@param state lua.State
---@param names string[] # globals the chunk may see; nothing else is reachable
---@param code string
---@param chunkName string
---@return lua.Chunk chunk
---@return lua.Table env # the chunk's environment: everything it defines lands here
local function loadInEnv(state, names, code, chunkName)
	if code:byte(1) == BYTECODE_SIGNATURE then
		error("rockspec must be Lua source, not precompiled bytecode", 0)
	end

	const ok, chunk, env = state:load(ENV_LOADER, "@rocked-env"):setMode("text"):pcall(code, chunkName, names)
	if not ok then error("rocked: cannot compile the chunk: " .. tostring(chunk), 0) end
	return chunk --[[@as lua.Chunk]], env --[[@as lua.Table]]
end

--- Clears a guest table in place. In place, because LuaJIT's require() reads the module
--- cache from a registry entry that still points at this table; guest-side, because
--- clearing through the bridge costs a round trip per key. Keys are collected first:
--- deleting during a traversal trips a LuaJIT trace-exit bug (lj_snap_restore).
local CACHE_CLEAR = [==[
	local tbl = ...
	local drop = {}
	for k in pairs(tbl) do drop[#drop + 1] = k end
	for i = 1, #drop do tbl[drop[i]] = nil end
]==]

--- What Lua itself has loaded: `require "string"` is allowed anywhere. The modules of a backend see these as globals
--- already.
local STANDARD_MODULES = [==[
	local loaded = ...
	for _, name in ipairs({ "string", "table", "math", "io", "os", "debug", "coroutine", "package", "bit", "jit" }) do
		loaded[name] = _G[name]
	end
	-- The one of the program, which is there in LuaRocks.
	_G.arg = { [-1] = "lua", [0] = "luarocks" }
]==]

--- Run `fn` against a fresh guest state: an instruction limit (which also keeps the
--- guest on the interpreter, so the count hook fires) and a memory cap.
---@param opts rocked.SandboxOpts?
---@param names string[] # the sandbox's whole global environment
---@generic T
---@param fn fun(state: lua.State, names: string[]): boolean, T
---@return boolean ok
---@return T resultOrErr
local function sandbox(opts, names, fn)
	opts = opts or {}
	local state = lua:lde():new()
	const g = state:globals()
	local reachesModules = false
	for _, name in ipairs(names) do
		if name == "require" or name == "package" then reachesModules = true end
	end

	-- The guest keeps its own `package`, but not its search path or module cache: a
	-- backend's require() must reach the installed tree and the polyfills that
	-- `luarocks.setup` registers below, never the standard library.
	const packageTable = g:get("package") --[[@as lua.Table?]]
	if packageTable then
		packageTable:set("path", opts.packagePath or "")
		packageTable:set("cpath", opts.cpath or "")
	end

	-- lua-sys adds it in a way that has no type.
	const hooked = state --[[@as unknown]] --[[@as { setHook: fun(self: unknown, fn: fun(), mask: string, count: integer) }]]
	hooked:setHook(function()
		error("Rockspec took too long to run")
	end, "count", opts.instructionLimit or DEFAULT_INSTRUCTION_LIMIT)
	state:setMemoryLimit(opts.memoryLimit or DEFAULT_MEMORY_LIMIT)

	-- Only a chunk that can reach `require` needs the cache emptied; a rockspec has
	-- no globals at all, so its sandbox skips the work.
	if packageTable and reachesModules then
		const clear = state:load(CACHE_CLEAR, "@rocked-cache"):setMode("text")
		for _, field in ipairs({ "loaded", "preload" }) do
			const cache = packageTable:get(field) --[[@as lua.Table?]]
			if cache then
				const cleared = clear:pcall(cache)
				if not cleared then error("rocked: cannot clear package." .. field, 0) end
				if field == "loaded" then
					const isFilled, err = state:load(STANDARD_MODULES, "@rocked-modules"):setMode("text"):pcall(cache)
					if not isFilled then error("rocked: cannot fill package.loaded: " .. tostring(err), 0) end
				end
			end
		end
	end

	local ok, a, b = pcall(fn, state, names)
	state:close()
	if not ok then return false, a --[[@as string?]] end
	return a, b
end

--- The sandbox needs lua-sys for chunk modes and memory limits.
local function checkSandboxSupport()
	const probe = lua:lde():new()
	const hasMemoryLimit = type(probe.setMemoryLimit) == "function"
	const hasChunkMode   = type(probe:load("", "probe").setMode) == "function"
	probe:close()

	local missing = {}
	if not hasChunkMode then missing[#missing + 1] = "Chunk:setMode" end
	if not hasMemoryLimit then missing[#missing + 1] = "State:setMemoryLimit" end
	if #missing > 0 then
		error("rocked needs a lua-sys with " .. table.concat(missing, " and ") ..
			"", 0)
	end
end
checkSandboxSupport()

---@type string[]
const ROCKSPEC_FIELDS = {
	"package", "version", "rockspec_format", "description", "source",
	"dependencies", "build_dependencies", "test_dependencies",
	"external_dependencies", "build", "test", "variables",
}

---@param spec string
---@param permissions rocked.Permissions? # per-action gates for sandbox side effects
---@return boolean ok
---@return rocked.raw.Output|string|nil resultOrErr # What it says, or why it could not be read.
function rocked.parse(spec, permissions)
	return sandbox({ permissions = permissions }, ROCKSPEC_ENV, function(state, names)
		const chunk, env = loadInEnv(state, names, spec, "t")
		const ok, err = chunk:pcall()
		if not ok then return false, err end

		local out = {} ---@type table<string, unknown>
		for _, field in ipairs(ROCKSPEC_FIELDS) do
			const v = env:get(field)
			if v ~= nil then out[field] = materialize(v) end
		end

		local build = out.build --[[@as { type: string? }?]]
		if not build then
			-- Format 3.0+ defaults to a builtin build; older formats require one.
			const format = out.rockspec_format
			const major = format and tonumber(tostring(format):match("^(%d+)"))
			if major and major >= 3 then
				build = { type = "builtin" }
				out.build = build
			else
				return false, "No build section found"
			end
		end

		build.type = build.type or "builtin"
		return true, out
	end)
end

--- It may be the rock of a certain user: "user/name". Names may contain dots, so the name ends at the first whitespace, not the first '.'/operator.
---@param depStr string
---@return string? name
---@return string? version # Constraint such as ">= 1.1.0"; nil when unconstrained
function rocked.parseDependency(depStr)
	local name, rest = depStr:match("^([%w%.%-_]+/?[%w%.%-_]*)%s*(.*)")
	if not name then return nil, nil end
	return name, rest ~= "" ? rest : nil
end

---@param depStr string
---@return string? gitUrl
function rocked.gitDependency(depStr)
	const url = depStr:match("^%s*(git%+?%w+://%S+)%s*$")
		or depStr:match("^%s*(git://%S+)%s*$")
		or depStr:match("^%s*(https?://%S+%.git)%s*$")
	return url
end

--- A named constant so the long literal is not an unindented argument expression.
local BACKEND_DRIVER = [[
	local build_type, rockspec = ...
	-- What LuaRocks adds when it reads one.
	local cfg, dir = require("luarocks.core.cfg"), require("luarocks.dir")
	local vers, queries = require("luarocks.core.vers"), require("luarocks.queries")
	setmetatable(rockspec, { __index = {
		type = function() return "rockspec" end,
		format_is_at_least = function(self, version)
			return vers.parse_version(self.rockspec_format or "1.0") >= vers.parse_version(version)
		end,
	} })
	local variables = {}
	for _, list in ipairs({ cfg.variables, rockspec.variables or {} }) do
		for name, value in pairs(list) do variables[name] = value end
	end
	rockspec.variables, rockspec.rocks_provided = variables, cfg.rocks_provided
	local source = rockspec.source
	if source and source.url then
		source.protocol, source.pathname = dir.split_url(source.url)
		source.file = source.file or dir.base_name(source.url)
		source.dir_set = source.dir ~= nil
		source.dir = source.dir or dir.deduce_base_dir(source.url)
	end
	for _, field in ipairs({ "dependencies", "build_dependencies", "test_dependencies" }) do
		local list = {}
		for index, text in ipairs(rockspec[field] or {}) do list[index] = assert(queries.from_dep_string(text)) end
		rockspec[field] = list
	end
	local driver = require("luarocks.build." .. build_type)
	-- Whoever runs the backend installs what the rockspec names. A backend may add to it, and nobody else knows about that.
	local fs, path, isKnown = require("luarocks.fs"), require("luarocks.path"), {}
	local function eachFile(visit)
		for kind, files in pairs(rockspec.build and rockspec.build.install or {}) do
			for key, file in pairs(files) do visit(kind, key, file) end
		end
	end
	eachFile(function(kind, key, file) isKnown[kind .. "\n" .. key .. "\n" .. file] = true end)
	local result, buildErr = driver.run(rockspec, false)
	require("luarocks.util").run_scheduled_functions()
	if result == true then
		eachFile(function(kind, key, file)
			local get = path[kind .. "_dir"]
			if isKnown[kind .. "\n" .. key .. "\n" .. file] or not get then return end
			local place = dir.base_name(file)
			if type(key) == "string" then
				place = (kind == "lua" or kind == "lib") and dir.path(path.module_to_path(key), place) or key
			end
			local target = dir.path(get(rockspec.name, rockspec.version), place)
			fs.make_dir(dir.dir_name(target))
			assert(fs.copy(file, target, kind == "bin" and "exec" or nil))
		end)
	end
	if result ~= true then
		error(tostring(buildErr or "backend returned false"), 0)
	end
]]

--- LuaRocks' test-backend contract: `require("luarocks.test.<type>")` and call
--- `run_tests(rockspec.test, args)`. Returns nil+err instead of raising, since a
--- failing suite is a normal outcome.
local TEST_BACKEND_DRIVER = [[
	local test_type, rockspec, args = ...
	local loaded, driver = pcall(require, "luarocks.test." .. test_type)
	if not loaded then
		error("failed loading test execution module luarocks.test." .. test_type, 0)
	end
	local ok, err = driver.run_tests(rockspec.test, args)
	if ok == nil then
		error(tostring(err or "test backend returned false"), 0)
	end
]]

--- The one sandbox that gets the luarocks.* polyfills, spared from the module-cache strip.
---@param testType string
---@param rockspec unknown # Host-side rockspec data (coerced into the guest)
---@param args string[] # flags + CLI args, as LuaRocks passes them
---@param opts rocked.SandboxOpts?
---@return boolean ok
---@return string? err
function rocked.runTestBackend(testType, rockspec, args, opts)
	const backendOpts = opts or {}
	return runIn(backendOpts.cwd, || -> sandbox(backendOpts, luarocks.backendEnv(), function(state, names)
		luarocks.setup(state, backendOpts)
		const chunk = loadInEnv(state, names, TEST_BACKEND_DRIVER, "@rocked-test-backend")
		const ok, err = chunk:pcall(testType, state:table(rockspec --[[@as table<string, unknown>]]), state:table(args))
		if ok then return true end
		return false, err --[[@as string?]]
	end))
end

---@param buildType string
---@param rockspec unknown # Host-side rockspec data (coerced into the guest)
---@param opts rocked.SandboxOpts?
---@return boolean ok
---@return string? err
function rocked.runBackend(buildType, rockspec, opts)
	const backendOpts = opts or {}
	const about = rockspec --[[@as { name: string?, version: string? }]]
	backendOpts.name, backendOpts.version = backendOpts.name or about.name, backendOpts.version or about.version
	return runIn(backendOpts.cwd, || -> sandbox(backendOpts, luarocks.backendEnv(), function(state, names)
		luarocks.setup(state, backendOpts)
		const chunk = loadInEnv(state, names, BACKEND_DRIVER, "@rocked-backend")
		const ok, err = chunk:pcall(buildType, state:table(rockspec --[[@as table<string, unknown>]]))
		if ok then return true end
		return false, err --[[@as string?]]
	end))
end

return rocked
