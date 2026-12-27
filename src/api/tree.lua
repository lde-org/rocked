--- What is installed where: luarocks.core.cfg, luarocks.path, luarocks.manif, luarocks.search, and those which have nothing
--- to do here, as whoever runs the backend does it.
---@class rocked.api.About
---@field platforms string # Separated by spaces.
---@field extension string # Of a library which is no module.
---@field arch string
---@field system string
---@field tree string
---@field modules string # The directory of the modules.
---@field luaPath string
---@field luaCPath string
---@field name string # Of the rock which is built.
---@field version string

---@param host rocked.api.Host
---@param variables table<string, string>
---@param about rocked.api.About
return function(host, variables, about)
	const loaded = package.loaded
	const dir = loaded["luarocks.dir"] --[[@as rocked.api.Dir]]
	const vers = loaded["luarocks.core.vers"] --[[@as rocked.api.Vers]]
	const util = loaded["luarocks.util"] --[[@as rocked.api.Util]]
	const platforms = {} ---@type table<string, boolean>
	for name in about.platforms:gmatch("%S+") do platforms[name] = true end
	const isWindows = platforms.windows == true
	const persist = loaded["luarocks.persist"] --[[@as rocked.api.Persist]]
	const rocksSubdir = "lib/luarocks/rocks-5.1"

	const trees = { { name = "user", root = about.tree } } ---@type { name: string, root: string }[]
	---@class rocked.api.Cfg
	---@field lib_extension string
	---@field gcc_rpath boolean
	---@field link_lua_explicitly boolean
	const cfg = {
		program_version = "3.13.0", program_name = "luarocks", lua_version = "5.1", lua_interpreter = "lua",
		luajit_version = jit.version, cache = { luajit_version = jit.version, luajit_version_checked = true },
		-- On macOS as well, where only what a compiler makes is a .dylib.
		lib_extension = isWindows and "dll" or "so", external_lib_extension = about.extension, obj_extension = "o",
		target_cpu = about.arch, arch = about.system .. "-" .. about.arch, gcc_rpath = not isWindows, link_lua_explicitly = isWindows,
		variables = variables, rocks_subdir = rocksSubdir, lua_modules_path = "share/lua/5.1", lib_modules_path = "lib/lua/5.1",
		root_dir = about.tree, rocks_trees = trees, rocks_dir = dir.path(about.tree, rocksSubdir),
		project_dir = nil, verbose = false, deps_mode = "none", platforms = platforms, accept_unknown_fields = true,
		rocks_provided = { lua = "5.1-1", luajit = "2.1-1", luabitop = "2.1-1" }, rocks_servers = { "https://luarocks.org" },
		external_deps_dirs = isWindows and {} or { "/usr/local", "/usr", "/" }, user_agent = "lde", web_browser = "xdg-open",
	}
	loaded["luarocks.core.cfg"], loaded["luarocks.cfg"] = cfg, cfg
	---@param name string
	function cfg.is_platform(name) return platforms[name] == true end
	function cfg.init() return true end
	function cfg.init_package_paths() end
	function cfg.package_paths() return about.luaPath, about.luaCPath, dir.path(about.tree, "bin") end
	function cfg.each_platform()
		return coroutine.wrap(function() for name in pairs(platforms) do coroutine.yield(name) end end)
	end
	function cfg.print_platforms() return about.platforms end

	---@class rocked.api.Path
	---@field lib_dir fun(name: string, version: string, tree: string|{ root: string }|nil): string
	---@field lua_dir fun(name: string, version: string, tree: string|{ root: string }|nil): string
	---@field bin_dir fun(name: string, version: string, tree: string|{ root: string }|nil): string
	---@field conf_dir fun(name: string, version: string, tree: string|{ root: string }|nil): string
	---@field doc_dir fun(name: string, version: string, tree: string|{ root: string }|nil): string
	const path = {}
	loaded["luarocks.path"], loaded["luarocks.core.path"] = path, path
	---@param tree string|{ root: string }|nil
	---@return string
	function path.root_dir(tree) return type(tree) == "table" and tree.root or tree --[[@as string?]] or about.tree end
	path.rocks_tree_to_string = path.root_dir
	---@param tree string|{ root: string }|nil
	function path.rocks_dir(tree) return dir.path(path.root_dir(tree), rocksSubdir) end
	---@param rocksDir string
	function path.root_from_rocks_dir(rocksDir) return rocksDir:match("^(.*)/" .. util.matchquote(rocksSubdir) .. ".*$") end
	---@param name string
	---@param tree string|{ root: string }|nil
	function path.versions_dir(name, tree) return dir.path(path.rocks_dir(tree), name) end
	--- Whoever builds a rock says where its own files go.
	---@param variable unknown
	---@param name string
	---@param version string
	---@param tree string|{ root: string }|nil
	local function getOwn(variable, name, version, tree)
		const isOwn = name == about.name and version == about.version and (not tree or path.root_dir(tree) == about.tree)
		return isOwn and variables[variable] or nil
	end
	---@param name string
	---@param version string
	---@param tree string|{ root: string }|nil
	function path.install_dir(name, version, tree)
		return getOwn("PREFIX", name, version, tree) or dir.path(path.rocks_dir(tree), name, version)
	end
	for _, folder in ipairs({ "lib", "lua", "bin", "conf", "doc" }) do
		---@param name string
		---@param version string
		---@param tree string|{ root: string }|nil
		path[folder .. "_dir"] = function(name, version, tree)
			return getOwn(folder:upper() .. "DIR", name, version, tree) or dir.path(path.install_dir(name, version, tree), folder)
		end
	end
	---@param name string
	---@param version string
	---@param tree string|{ root: string }|nil
	function path.rockspec_file(name, version, tree) return dir.path(path.install_dir(name, version, tree), name .. "-" .. version .. ".rockspec") end
	---@param name string
	---@param version string
	---@param tree string|{ root: string }|nil
	function path.rock_manifest_file(name, version, tree) return dir.path(path.install_dir(name, version, tree), "rock_manifest") end
	---@param name string
	---@param version string
	---@param tree string|{ root: string }|nil
	function path.rock_namespace_file(name, version, tree) return dir.path(path.install_dir(name, version, tree), "rock_namespace") end
	---@param tree string|{ root: string }|nil
	function path.manifest_file(tree) return dir.path(path.rocks_dir(tree), "manifest") end
	---@param name string
	---@param version string
	---@param tree string|{ root: string }|nil
	function path.read_namespace(name, version, tree)
		const handle = io.open(path.rock_namespace_file(name, version, tree), "r")
		const text = handle and handle:read("*a") or nil
		if handle then handle:close() end
		return text
	end
	---@param tree string|{ root: string }|nil
	function path.deploy_bin_dir(tree) return dir.path(path.root_dir(tree), "bin") end
	-- Here, both are one directory.
	function path.deploy_lua_dir() return dir.normalize(about.modules) end
	path.deploy_lib_dir = path.deploy_lua_dir
	function path.package_paths() return about.luaPath, about.luaCPath end
	function path.use_tree() end
	---@param call fun(tree: { root: string }, ...: unknown): unknown
	function path.map_trees(_, call, ...) return { call({ root = about.tree }, ...) or 0 } end
	---@param module string
	function path.module_to_path(module) return (module:gsub("[^.]*$", ""):gsub("%.", "/")) end
	---@param file string
	function path.path_to_module(file)
		const name = file:match("^(.*)%.%a+$") or file
		return (name:gsub("[/\\]", "."):gsub("^%.+", ""):gsub("%.+$", ""))
	end
	---@param file string
	function path.parse_name(file)
		const name = dir.base_name(file)
		if name:find("%.rock$") then return name:match("(.*)-([^-]+-%d+)%.([^.]+)%.rock$") end
		return name:match("(.*)-([^-]+-%d+)%.(rockspec)")
	end
	-- As they were called long ago.
	path.join, path.directory = dir.path, dir.dir_name

	const manif, search = {}, {}
	loaded["luarocks.manif"], loaded["luarocks.core.manif"], loaded["luarocks.search"] = manif, manif, search
	---@param name string
	---@param version string
	---@param root string?
	function manif.load_rock_manifest(name, version, root)
		const found = persist.load_into_table(path.rock_manifest_file(name, version, root))
		if not found then return nil, "rock_manifest file not found for " .. name .. " " .. version end
		return found.rock_manifest
	end
	---@param kind string
	---@param file string
	function manif.get_provided_item(kind, file)
		if kind == "bin" then return "command", file end
		return "module", path.path_to_module(file)
	end
	function manif.get_current_provider() end
	---@param query rocked.api.Query
	function manif.get_versions(query, _)
		const found = {}
		for _, version in ipairs(host.list(path.versions_dir(query.name))) do found[#found + 1] = version end
		return found, trees[1]
	end
	---@param query rocked.api.Query
	---@param tree string|{ root: string }|nil
	function search.pick_installed_rock(query, tree)
		local best ---@type string?
		for _, version in ipairs(host.list(path.versions_dir(query.name, tree))) do
			const isThere = host.exists(path.rock_manifest_file(query.name, version, tree))
			if isThere and vers.match_constraints(version, query.constraints) and vers.compare_versions(version, best) then best = version end
		end
		if not best then return nil, "cannot find package " .. tostring(query) end
		return query.name, best, tree or trees[1], path.rocks_dir(tree)
	end

	const deps, repos = {}, {}
	loaded["luarocks.deps"], loaded["luarocks.repos"] = deps, repos
	function deps.fulfill_dependencies() return true end
	function deps.check_external_deps() return true end
	function deps.check_lua_incdir() return true end
	function deps.check_lua_libdir() return true end
	function repos.run_hook() return true end
	function repos.has_binaries() return false end
	---@param name string
	---@param version string
	function repos.is_installed(name, version) return host.exists(path.rock_manifest_file(name, version)) end
	loaded["luarocks.loader"] = {}
	util.get_luajit_version = function() return jit.version end
	util.printerr = function(...)
		const parts = {}
		for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
		host.message(table.concat(parts, "\t"))
	end
end
