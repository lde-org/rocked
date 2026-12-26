const test = require("lde-test")
const manifests = require("rocked.manifest")
const rockVersions = require("rocked.version")
const Manifest = manifests.Manifest

const MANIFEST = [[
modules = {}
commands = {}
repository = {
   ["luafilesystem"] = {
      ["1.8.0-1"] = {
         {
            arch = "rockspec"
         }, {
            arch = "src"
         }
      },
      ["1.7.0-2"] = {
         {
            arch = "rockspec"
         }
      }
   },
   luasystem = {
      ["0.4.5-1"] = {
         {
            arch = "rockspec"
         }, {
            arch = "src"
         }
      },
      ["0.5.0-1"] = {
         {
            arch = "rockspec"
         }, {
            arch = "src"
         }
      }
   },
   ["some-pkg"] = {
      ["1.0.0-1"] = {
         {
            arch = "src"
         }
      }
   }
}
]]

---@param manifest rocked.Manifest
---@param name string
---@param constraint string?
---@return string?
local function rockspecUrl(manifest, name, constraint)
	return manifests.listBest(manifest, name, constraint)[1]?.rockspecUrl
end

test.it("finds quoted package", function()
	local m = Manifest.new(MANIFEST)
	local known = m:package("luafilesystem")
	test.truthy(known) ---@cast versions -nil
	test.truthy(known["1.8.0-1"])
	test.equal(known["1.8.0-1"]?.[1]?.arch, "rockspec")
end)

test.it("finds unquoted package (ident key)", function()
	local m = Manifest.new(MANIFEST)
	local known = m:package("luasystem")
	test.truthy(known) ---@cast versions -nil
	test.truthy(known["0.5.0-1"])
end)

test.it("returns all versions for a package", function()
	local m = Manifest.new(MANIFEST)
	local known = m:package("luafilesystem") ---@cast versions -nil
	test.truthy(known["1.8.0-1"])
	test.truthy(known["1.7.0-2"])
end)

test.it("returns multiple arch entries per version", function()
	local m = Manifest.new(MANIFEST)
	local known = m:package("luafilesystem") ---@cast versions -nil
	local entries = known["1.8.0-1"]
	test.equal(entries?.[1]?.arch, "rockspec")
	test.equal(entries?.[2]?.arch, "src")
end)

test.it("returns nil for unknown package", function()
	local m = Manifest.new(MANIFEST)
	test.equal(m:package("doesnotexist"), nil)
end)

test.it("handles non-rockspec only entries", function()
	local m = Manifest.new(MANIFEST)
	local known = m:package("some-pkg") ---@cast versions -nil
	test.equal(known["1.0.0-1"]?.[1]?.arch, "src")
end)

test.it("getUrl prefers src over rockspec", function()
	local m = Manifest.new(MANIFEST)
	local url, arch, err = manifests.getUrl(m, "luafilesystem")
	test.equal(err, nil)
	test.equal(arch, "src") ---@cast url -nil
	test.truthy(url:find(".src.rock", 1, true))
end)

test.it("getUrl falls back to rockspec when no src available", function()
	local m = Manifest.new(MANIFEST)
	local url, arch, err = manifests.getUrl(m, "luafilesystem", "1.7.0-2")
	test.equal(err, nil)
	test.equal(arch, "rockspec") ---@cast url -nil
	test.truthy(url:find(".rockspec", 1, true))
end)

test.it("getUrl returns src for src-only package", function()
	local m = Manifest.new(MANIFEST)
	local url, arch, err = manifests.getUrl(m, "some-pkg")
	test.equal(err, nil)
	test.equal(arch, "src") ---@cast url -nil
	test.truthy(url:find("some-pkg-1.0.0-1.src.rock", 1, true))
end)

-- Regression: getUrl must pick the LATEST version first, then prefer src within that version.
-- Previously it would find the latest src version independently, returning an old version
-- even when a newer version existed with only a rockspec.
test.it("getUrl picks latest version even if older version has src", function()
	local m = Manifest.new([[
repository = {
   mypkg = {
      ["2.0.0-1"] = { { arch = "rockspec" } },
      ["1.0.0-1"] = { { arch = "rockspec" }, { arch = "src" } }
   }
}
]])
	local url, arch, err = manifests.getUrl(m, "mypkg")
	test.equal(err, nil) ---@cast url -nil
	-- Must use 2.0.0-1 (latest), not 1.0.0-1 (has src but older)
	test.truthy(url:find("mypkg-2.0.0-1", 1, true))
	test.equal(arch, "rockspec")
end)

test.it("getUrl prefers src when latest version has both src and rockspec", function()
	local m = Manifest.new([[
repository = {
   mypkg = {
      ["2.0.0-1"] = { { arch = "rockspec" }, { arch = "src" } },
      ["1.0.0-1"] = { { arch = "rockspec" } }
   }
}
]])
	local url, arch, err = manifests.getUrl(m, "mypkg")
	test.equal(err, nil) ---@cast url -nil
	test.truthy(url:find("mypkg-2.0.0-1.src.rock", 1, true))
	test.equal(arch, "src")
end)

--
-- satisfies: version constraint comparisons
--

test.it("satisfies orders by numeric parts and revision", function()
	test.truthy(rockVersions.satisfies("1.8.0-1", ">= 1.7.0-2"))
	test.falsy(rockVersions.satisfies("1.7.0-2", ">= 1.8.0-1"))
	test.truthy(rockVersions.satisfies("1.8.0-2", "> 1.8.0-1"), "revision must sort: 1.8.0-2 > 1.8.0-1")
	test.falsy(rockVersions.satisfies("1.8.0-1", "> 1.8.0-2"))
	test.truthy(rockVersions.satisfies("1.10.0-1", "> 1.9.0-1"), "10 must sort after 9 (numeric, not lexicographic)")
end)

test.it("satisfies handles the comparison operators", function()
	test.truthy(rockVersions.satisfies("1.5.0-1", "<= 1.5.0-1"))
	test.truthy(rockVersions.satisfies("1.5.0-1", "< 1.6.0-1"))
	test.truthy(rockVersions.satisfies("1.5.0-1", "== 1.5.0-1"))
	test.truthy(rockVersions.satisfies("1.5.0-1", "= 1.5.0-1"))
	test.truthy(rockVersions.satisfies("1.5.0-1", "~= 1.6.0-1"))
	test.falsy(rockVersions.satisfies("1.5.0-1", "~ 1.5.0-1"), "unknown operators never satisfy")
end)

test.it("satisfies treats a missing revision as 0 (0.5-0 satisfies >= 0.5)", function()
	test.truthy(rockVersions.satisfies("0.5-0", ">= 0.5"))
	test.truthy(rockVersions.satisfies("0.5", "== 0.5-0"))
end)

test.it("satisfies implements pessimistic ~> constraints", function()
	test.truthy(rockVersions.satisfies("1.2.5-1", "~> 1.2"))
	test.falsy(rockVersions.satisfies("1.3.0-1", "~> 1.2"), "~> 1.2 must exclude 1.3")
	test.truthy(rockVersions.satisfies("1.9.0-1", "~> 1"))
	test.falsy(rockVersions.satisfies("2.0.0-1", "~> 1"), "~> 1 must exclude 2.x")
end)

--
-- constraint-aware URL/version resolution
--

test.it("getUrl honors a version constraint", function()
	local m = Manifest.new(MANIFEST)
	-- luasystem has 0.4.5-1 and 0.5.0-1; >= 0.4 picks 0.5.0-1.
	local url, arch, err = manifests.getUrl(m, "luasystem", ">= 0.4")
	test.equal(err, nil)
	test.equal(arch, "src") ---@cast url -nil
	test.truthy(url:find("luasystem-0.5.0-1.src.rock", 1, true))

	-- A constraint excluding every version reports no match.
	local none, noneArch, noneErr = manifests.getUrl(m, "luasystem", "> 99")
	test.equal(none, nil)
	test.equal(noneArch, nil)
	test.truthy(noneErr)
end)

test.it("listBest returns versions sorted descending, filtered by constraint", function()
	local m = Manifest.new(MANIFEST)
	local all = manifests.listBest(m, "luafilesystem")
	test.equal(#all, 2)
	test.equal(all[1]?.version, "1.8.0-1")
	test.equal(all[2]?.version, "1.7.0-2")

	local constrained = manifests.listBest(m, "luafilesystem", ">= 1.8")
	test.equal(#constrained, 1)
	test.equal(constrained[1]?.version, "1.8.0-1")

	test.equal(#manifests.listBest(m, "doesnotexist"), 0)
end)

--
-- version constraints without the luarocks revision suffix
--

test.it("bare version resolves to the highest revision of that version", function()
	local m = Manifest.new(MANIFEST)
	local url = rockspecUrl(m, "luafilesystem", "1.8.0")
	test.truthy(url and url:find("luafilesystem-1.8.0-1.rockspec", 1, true))
end)

test.it("partial version prefix matches every minor of that series", function()
	local m = Manifest.new(MANIFEST)
	-- 1.7 → the only 1.7.x version (1.7.0-2); 1.8 → 1.8.0-1
	local url = rockspecUrl(m, "luafilesystem", "1.7")
	test.truthy(url and url:find("luafilesystem-1.7.0-2.rockspec", 1, true))
	url = rockspecUrl(m, "luafilesystem", "1.8")
	test.truthy(url and url:find("luafilesystem-1.8.0-1.rockspec", 1, true))
end)

test.it("exact version with revision still matches exactly", function()
	local m = Manifest.new(MANIFEST)
	local url = rockspecUrl(m, "luafilesystem", "1.7.0-2")
	test.truthy(url and url:find("luafilesystem-1.7.0-2.rockspec", 1, true))
end)

test.it("bare version with no matching release reports an error", function()
	local m = Manifest.new(MANIFEST)
	local url, _, err = manifests.getUrl(m, "luafilesystem", "1.9")
	test.falsy(url)
	test.truthy(err and err:find("satisfies: 1.9", 1, true))
end)

test.it("listBest resolves a bare version to the best revision", function()
	local m = Manifest.new(MANIFEST)
	local best = manifests.listBest(m, "luafilesystem", "1.8.0")
	test.equal(#best, 1)
	test.equal(best[1]?.version, "1.8.0-1")
end)

test.it("a version without a revision stands for all of them", function()
	test.truthy(rockVersions.satisfies("1.0.2-1", "== 1.0.2"))
	test.truthy(rockVersions.satisfies("0.4.1-3", "= 0.4.1"))
	test.falsy(rockVersions.satisfies("1.0.2-1", "== 1.0.2-2"))
	test.truthy(rockVersions.satisfies("1.0.2-7", "<= 1.0.2"))
	test.falsy(rockVersions.satisfies("1.0.2-7", "> 1.0.2"))
	test.truthy(rockVersions.satisfies("1.2.9-1", "~> 1.2"))
	test.falsy(rockVersions.satisfies("1.3-1", "~> 1.2"))
	test.truthy(rockVersions.satisfies("1.2-1", "~> 1"))
	test.falsy(rockVersions.satisfies("1.5-1", ">= 1, < 1.5"))
	test.truthy(rockVersions.satisfies("1.5-1", "1.5"))
end)

test.it("words in a version have an order", function()
	const ordered = { "1.0alpha1-1", "1.0beta1-1", "1.0beta2-1", "1.0rc1-1", "1.0-1", "1.0.1-1", "scm-1", "dev-1" }
	for index = 2, #ordered do
		const older, newer = rockVersions.parse(ordered[index - 1]), rockVersions.parse(ordered[index])
		test.truthy(rockVersions.compare(older, newer) < 0, ordered[index - 1] .. " is before " .. ordered[index])
	end
	test.truthy(rockVersions.satisfies("scm-1", ">= 3"))
end)
