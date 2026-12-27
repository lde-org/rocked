--- The modules of LuaRocks which its backends use. They are in `rocked.api`, and run where the backend runs. What they need
--- from outside is here: functions which take and return only strings, numbers and booleans, as nothing else gets across.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const versions = require("rocked.version")

const isWindows = jit.os == "Windows"
const SHELL, SHELL_FLAG = isWindows and "cmd" or "sh", isWindows and "/c" or "-c"

-- What LuaRocks says about a system, the most general one first.
const PLATFORMS = { ---@type table<string, string>
	Windows = "windows win32 mingw mingw32", OSX = "unix bsd macosx macos", Linux = "unix linux", BSD = "unix bsd freebsd",
}
const EXTENSIONS = { Windows = "dll", OSX = "dylib" } ---@type table<string, string>
const PROCESSORS = { x64 = "x86_64", x86 = "x86", arm64 = "aarch64", arm = "arm" } ---@type table<string, string>

const luarocks = {}

--- What a backend itself sees. The modules it requires have all of Lua.
const GLOBALS = {
	"string", "table", "math", "package",
	"assert", "error", "getmetatable", "ipairs", "next", "pairs", "pcall", "rawequal", "rawget", "rawset", "require", "select",
	"setmetatable", "tonumber", "tostring", "type", "unpack", "xpcall",
}

---@return string[]
function luarocks.backendEnv() return GLOBALS end

---@param tool string
---@return boolean
local function isToolAvailable(tool)
	const endings = isWindows and { "", ".exe", ".cmd", ".bat" } or { "" } ---@type string[]
	const isPath = tool:find("[/\\]") ~= nil
	for dir in (isPath and "." or env.var("PATH") or ""):gmatch(isWindows and "[^;]+" or "[^:]+") do
		for _, ending in ipairs(endings) do
			if fs.isfile(isPath and tool .. ending or path.join(dir, tool .. ending)) then return true end
		end
	end
	return false
end

---@param dir string
---@param into string[]
---@param prefix string
local function addNames(dir, into, prefix)
	for entry in fs.readdir(dir) or || -> nil do
		into[#into + 1] = prefix .. entry.name
		if entry.type == "dir" then addNames(path.join(dir, entry.name), into, prefix .. entry.name .. "/") end
	end
end

---@param dir string
---@return string
local function list(dir)
	const names = {} ---@type string[]
	for entry in fs.isdir(dir) and fs.readdir(dir) or || -> nil do names[#names + 1] = entry.name end
	table.sort(names)
	return table.concat(names, "\n")
end

---@param dir string
---@return string
local function find(dir)
	const names = {} ---@type string[]
	if fs.isdir(dir) then addNames(dir, names, "") end
	table.sort(names)
	return table.concat(names, "\n")
end

const MAX_ERROR = 4000

---@param command string
---@param opts rocked.SandboxOpts
---@param isQuiet boolean? # Whether a failure is only an answer.
---@param isPlain boolean? # As `os.execute` does it: who calls that knows about the quotes.
---@return boolean
local function execute(command, opts, isQuiet, isPlain)
	const allow = opts.permissions?.execute
	if allow and allow(command) == false then return false end
	-- cmd.exe takes the first and the last quote of a line away, which may be those of two paths. With /s it is always the
	-- first and the last one of all.
	const args = isWindows and not isPlain and { "/d", "/s", SHELL_FLAG, '"' .. command .. '"' } or { SHELL_FLAG, command }
	const code, _, err = process.exec(SHELL, args, isWindows and { unsafe = true } or nil)
	if code == 0 then return true end
	-- A backend says that something failed, and not why.
	if opts.onMessage and not isQuiet and err and err ~= "" then opts.onMessage(command .. ":\n" .. err:sub(-MAX_ERROR)) end
	return false
end

---@param file string
---@return boolean
local function delete(file)
	if fs.isdir(file) and not fs.islink(file) then return fs.rmdir(file) ~= false end
	return fs.delete(file)
end

---@param name string
---@return fun(): boolean, string
local function missing(name)
	return function() return false, "a backend wants to " .. name .. ", and nothing here can" end
end

---@param opts rocked.SandboxOpts
---@return table<string, function>
local function getHost(opts)
	return {
		exists = fs.exists, isDir = fs.isdir, isFile = fs.isfile, list = list, find = find, delete = delete,
		currentDir = env.cwd, changeDir = env.chdir, isToolAvailable = isToolAvailable,
		---@param dir string
		makeDir = function(dir)
			fs.mkdirAll(dir)
			return fs.isdir(dir)
		end,
		---@param from string
		---@param to string
		copy = function(from, to) return fs.copy(from, to) and fs.isfile(to) end,
		---@param from string
		---@param to string
		move = function(from, to) return (fs.move(from, to)) end,
		---@param file string
		makeExecutable = function(file) if not isWindows then fs.chmod(file, 0x1ed) end end, -- rwxr-xr-x
		---@param command string
		---@param isQuiet boolean?
		---@param isPlain boolean?
		execute = function(command, isQuiet, isPlain) return execute(command, opts, isQuiet, isPlain) end,
		---@param message string
		message = function(message) if opts.onMessage then opts.onMessage(message) end end,
		---@param one string
		---@param other string
		compareVersions = function(one, other) return versions.compare(versions.parse(one), versions.parse(other)) end,
		---@param version string
		---@param constraint string
		satisfies = function(version, constraint) return versions.satisfies(version, constraint) end,
		download = opts.download or missing("download something"),
		unpack = opts.unpack or missing("unpack an archive"),
		gunzip = opts.gunzip or missing("unpack a file"),
	}
end

--- Puts the functions into a table there. A list comes as one text, as there is a limit for the number of results.
const COLLECT = [==[
	local count, host, names = select("#", ...), {}, { ... }
	for index = 1, count, 2 do host[names[index]] = names[index + 1] end
	for _, name in ipairs({ "list", "find" }) do
		local get = host[name]
		host[name] = function(dir)
			local found = {}
			for item in get(dir):gmatch("[^\n]+") do found[#found + 1] = item end
			return found
		end
	end
	return host
]==]

const PARTS = { "base", "files", "versions", "tree", "builtin", "json" }

---@param opts rocked.SandboxOpts
---@return table<string, string>
local function getVariables(opts)
	const libDir = opts.libDir or ""
	const variables = { ---@type table<string, string>
		LUA = opts.luaBin or "lua", LUA_INCDIR = opts.luaIncDir or "", LUA_LIBDIR = opts.luaLibDir or "", LUA_DIR = opts.luaDir or "",
		LIBDIR = libDir, LUADIR = libDir,
	}
	for name, value in pairs(opts.variables or {}) do variables[name] = value end
	return variables
end

---@param state lua.State
---@param opts rocked.SandboxOpts?
function luarocks.setup(state, opts)
	opts = opts or {}
	const functions = {} ---@type (string|function)[]
	for name, call in pairs(getHost(opts)) do
		functions[#functions + 1] = name
		functions[#functions + 1] = call
	end
	const isCollected, host = state:load(COLLECT, "@rocked-host"):pcall(unpack(functions))
	if not isCollected then error("rocked: " .. tostring(host), 0) end

	const about = state:table({
		platforms = PLATFORMS[jit.os] or "unix", extension = EXTENSIONS[jit.os] or "so", arch = PROCESSORS[jit.arch] or jit.arch,
		system = jit.os == "OSX" and "macosx" or jit.os:lower(), tree = opts.tree or opts.libDir or "",
		modules = opts.modulesDir or opts.libDir or "", luaPath = opts.packagePath or "", luaCPath = opts.cpath or "",
		name = opts.name or "", version = opts.version or "",
	})
	const variables = state:table(getVariables(opts))
	for _, part in ipairs(PARTS) do
		const load = require("rocked.api." .. part) --[[@as function]]
		const isDone, err = state:load(string.dump(load), "@rocked-" .. part):pcall(host, variables, about)
		if not isDone then error("rocked: cannot prepare '" .. part .. "': " .. tostring(err), 0) end
	end
end

return luarocks
