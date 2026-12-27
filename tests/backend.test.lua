const env = require("env")
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")
const test = require("lde-test")

const base = path.join(env.tmpdir(), "rocked-api-tests")

--- Runs the text as a backend in a directory of its own.
---@param name string
---@param code string
---@param opts rocked.SandboxOpts?
---@param rockspec table<string, unknown>?
---@return string # The directory.
local function run(name, code, opts, rockspec)
	const dir = path.join(base, name)
	fs.rmdir(dir)
	fs.mkdirAll(path.join(dir, "backends", "luarocks", "build"))
	fs.mkdirAll(path.join(dir, "work"))
	fs.write(path.join(dir, "backends", "luarocks", "build", "it.lua"), "return { run = function(rockspec)\n" .. code .. "\nreturn true end }")
	opts = opts or {}
	opts.cwd, opts.packagePath, opts.tree = path.join(dir, "work"), path.join(dir, "backends", "?.lua"), path.join(dir, "tree")
	opts.modulesDir = dir
	const about = rockspec or {}
	about.name, about.version, about.build = "own", "1.0-1", about.build or { type = "it" }
	const before = env.cwd()
	const isDone, err = rocked.runBackend("it", about, opts)
	test.truthy(isDone, err)
	test.equal(env.cwd(), before)
	return dir
end

test.it("backends copy, move, find and delete files", function()
	const dir = run("files", [==[
		local fs, dir = require("luarocks.fs"), require("luarocks.dir")
		assert(fs.make_dir("a/b"))
		local file = assert(io.open("a/b/one.txt", "w"))
		file:write("one")
		file:close()
		assert(fs.copy("a/b/one.txt", "a") and fs.is_file("a/one.txt"))
		assert(fs.copy_contents("a", "c") and fs.is_file("c/b/one.txt"))
		assert(table.concat(fs.find("a"), " ") == "b b/one.txt one.txt", table.concat(fs.find("a"), " "))
		assert(fs.move("c/one.txt", "moved.txt") and not fs.exists("c/one.txt"))
		assert(fs.delete("c") and not fs.exists("c"))
		local before = fs.current_dir()
		assert(fs.change_dir("a") and fs.is_file("one.txt"))
		assert(fs.absolute_name("x") == dir.path(before, "a/x"))
		assert(fs.pop_dir() and fs.is_file("moved.txt"))
		assert(not fs.change_dir("missing"))
		local copied, err = fs.copy("missing", "x")
		assert(not copied and err:find("missing"))
	]==])
	test.equal(fs.read(path.join(dir, "work", "moved.txt")), "one")
end)

test.it("arguments of programs stay what they are", function()
	run("programs", [==[
		local fs, cfg = require("luarocks.fs"), require("luarocks.core.cfg")
		assert(fs.make_dir("with space"))
		assert(fs.execute(cfg.is_platform("windows") and "dir" or "ls", "with space"))
		assert(not fs.execute("exit 3"))
		if cfg.is_platform("windows") then
			local file = assert(io.open("with space/say.cmd", "w"))
			file:write("@echo %~1> said.txt")
			file:close()
			assert(fs.execute(fs.Q(fs.absolute_name("with space/say")), "a b"))
			assert(io.open("said.txt"):read("*l") == "a b")
		end
		local show = cfg.is_platform("windows") and 'echo %NAME%> out.txt' or 'printf %s "$NAME" > out.txt'
		if not cfg.is_platform("windows") then
			assert(fs.execute_env({ NAME = "it's $HOME" }, show))
			assert(io.open("out.txt"):read("*a") == "it's $HOME")
			assert(fs.execute("printf %s > two.txt", "a'b \"c\" $d"))
			assert(io.open("two.txt"):read("*a") == "a'b \"c\" $d")
		end
		local isThere, err = fs.is_tool_available("no-such-program", "It")
		assert(isThere == nil and err:find("It is installed"))
	]==])
end)

test.it("a program which fails says why, unless it was only asked", function()
	const messages = {} ---@type string[]
	run("reasons", [==[
		local fs = require("luarocks.fs")
		assert(not fs.execute("echo reason 1>&2 && exit 1"))
		assert(not fs.execute_quiet("echo unwanted 1>&2 && exit 1"))
	]==], { onMessage = function(message) messages[#messages + 1] = message end })
	test.equal(#messages, 1)
	test.includes(messages[1] or "", "reason")
end)

test.it("names, paths and addresses are split as by LuaRocks", function()
	run("names", [==[
		local dir, path = require("luarocks.dir"), require("luarocks.path")
		assert(dir.path("a", "", "b/", "../c") == "a/c")
		assert(dir.normalize("/x/./y//z/") == "/x/y/z" and dir.normalize("C:\\x\\y") == "C:/x/y" and dir.normalize("../a") == "../a")
		assert(dir.base_name("/a/b.c") == "b.c" and dir.dir_name("/a/b.c") == "/a")
		local protocol, rest = dir.split_url("https://example.com/a.tar.gz")
		assert(protocol == "https" and rest == "example.com/a.tar.gz")
		assert(dir.deduce_base_dir("https://example.com/a-1.0.tar.gz") == "a-1.0")
		assert(path.path_to_module("a/b/c.lua") == "a.b.c" and path.module_to_path("a.b.c") == "a/b/")
	]==])
end)

test.it("rocks which are installed already are found by name and version", function()
	const dir = path.join(base, "installed-tree")
	for _, version in ipairs({ "1.9-1", "1.10-1", "2.0-1" }) do
		const place = path.join(dir, "lib", "luarocks", "rocks-5.1", "other", version)
		fs.mkdirAll(place)
		fs.write(path.join(place, "rock_manifest"), 'rock_manifest = { conf = { ["x.h"] = "" } }')
	end
	run("installed", ([==[
		local search, queries, manif = require("luarocks.search"), require("luarocks.queries"), require("luarocks.manif")
		local name, version = search.pick_installed_rock(queries.from_dep_string("Other >= 1.0, < 2"), %q)
		assert(name == "other" and version == "1.10-1", version)
		assert(manif.load_rock_manifest(name, version, %q).conf["x.h"] == "")
		local missing, err = search.pick_installed_rock(queries.from_dep_string("other > 3"), %q)
		assert(missing == nil and err:find("other"))
		assert(tostring(queries.from_dep_string("me/a ~> 1.2, != 1.3")) == "me/a ~> 1.2, ~= 1.3")
	]==]):format(dir, dir, dir))
end)

test.it("a rockspec has the methods and fields that LuaRocks adds", function()
	run("rockspec", [==[
		assert(rockspec:type() == "rockspec" and rockspec:format_is_at_least("3.0") and not rockspec:format_is_at_least("3.1"))
		assert(rockspec.source.protocol == "https" and rockspec.source.file == "a-1.tar.gz" and rockspec.source.dir == "a-1")
		assert(rockspec.dependencies[1].name == "lpeg" and rockspec.dependencies[1].constraints[1].op == ">=")
		assert(rockspec.variables.MINE == "1" and #rockspec.build_dependencies == 0)
		local path = require("luarocks.path")
		assert(path.conf_dir("own", "1.0-1") == "/stage/conf")
		assert(path.conf_dir("other", "1.0-1"):find("rocks%-5.1/other/1.0%-1/conf$"))
	]==], { variables = { CONFDIR = "/stage/conf", MINE = "1" } },
		{ rockspec_format = "3.0", source = { url = "https://example.com/a-1.tar.gz" }, dependencies = { "lpeg >= 1.0" } })
end)

test.it("tables and JSON are written and read again", function()
	run("data", [==[
		local persist, json = require("luarocks.persist"), require("luarocks.vendor.dkjson")
		assert(persist.save_from_table("data.lua", { one = { 1, "two", ["a-b"] = true, ["end"] = {} }, text = "a\n\"b" }))
		local read = assert(persist.load_into_table("data.lua"))
		assert(read.one[2] == "two" and read.one["a-b"] == true and type(read.one["end"]) == "table" and read.text == "a\n\"b")
		local missing, _, kind = persist.load_into_table("missing.lua")
		assert(missing == nil and kind == "open")
		local text = json.encode({ list = { 1, 2.5, json.null }, name = "a\"\\\n\1" })
		assert(text == [[{"list":[1,2.5,null],"name":"a\"\\\n\u0001"}]], text)
		local value = json.decode('{"a": [1, {"b": "\\u00e9\\n"}], "c": null, "d": -1.5e2, "e": false, "f": {}}')
		assert(value.a[2].b == "\195\169\n" and value.c == nil and value.d == -150 and value.e == false and next(value.f) == nil)
		local broken, _, err = json.decode('{"a" 1}')
		assert(broken == nil and err:find(":"))
	]==])
end)

test.it("the builtin backend installs Lua modules for another one", function()
	const dir = run("builtin", [==[
		local fs, builtin = require("luarocks.fs"), require("luarocks.build.builtin")
		fs.make_dir("src/a")
		for _, name in ipairs({ "src/a/init.lua", "src/a/b.lua" }) do
			local file = io.open(name, "w")
			file:write("return 1")
			file:close()
		end
		assert(builtin.run(rockspec))
	]==], { variables = { LUADIR = path.join(base, "builtin", "out") } })
	test.truthy(fs.exists(path.join(dir, "out", "a", "init.lua")))
	test.truthy(fs.exists(path.join(dir, "out", "a", "b.lua")))
end)

test.it("what the host cannot do is an error for the backend", function()
	run("missing", [==[
		local isDone, err = require("luarocks.fs").download("https://example.com/x", "x")
		assert(isDone == false and err:find("download"))
	]==])
	run("download", [==[
		local isDone, file = require("luarocks.fs").download("https://example.com/x")
		assert(isDone and io.open(file):read("*a") == "https://example.com/x")
	]==], { download = function(url, file) return fs.write(file, url) end })
end)

test.it("what a backend adds to the files of the rockspec is installed", function()
	const dir = run("added", [==[
		for _, name in ipairs({ "tool", "known", "x.lua" }) do
			local file = io.open(name, "w")
			file:write(name)
			file:close()
		end
		rockspec.build.install.bin[2] = "tool"
		rockspec.build.install.lua = { ["a.b.x"] = "x.lua" }
	]==], { variables = { BINDIR = path.join(base, "added", "bin"), LUADIR = path.join(base, "added", "lua") } },
		{ build = { type = "it", install = { bin = { "known" } } } })
	test.equal(fs.read(path.join(dir, "bin", "tool")), "tool")
	test.equal(fs.read(path.join(dir, "lua", "a", "b", "x.lua")), "x.lua")
	test.falsy(fs.exists(path.join(dir, "bin", "known")))
end)
