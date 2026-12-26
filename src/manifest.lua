--- The manifests of luarocks.org: which rocks there are, their versions, and where these are.
const ffi = require("ffi")

const versions = require("rocked.version")

ffi.cdef [[
	void* memchr(const void* s, int c, size_t n);
]]

local ROCKSPEC_BASE = "https://luarocks.org"

const manifests = {}

---@class rocked.ManifestEntry
---@field arch "rockspec" | "src" | string

--- Plain byte search, not the Lua pattern engine (~100x slower over the manifest).

---@param b integer?
local function isWordByte(b)
	return b ~= nil and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95)
end

---@param raw string
---@param i integer
local function skipWS(raw, i)
	local c = string.byte(raw, i)
	while c == 32 or c == 9 or c == 10 or c == 13 do
		i += 1
		c = string.byte(raw, i)
	end
	return i
end

---@param raw string
---@param i integer
local function keyEqBrace(raw, i)
	i = skipWS(raw, i)
	if string.byte(raw, i) ~= 61 then return nil end -- "="
	i = skipWS(raw, i + 1)
	if string.byte(raw, i) ~= 123 then return nil end -- "{"
	return i
end

---@param raw string
---@param name string
local function findIdentKey(raw, name)
	local pos = 1
	const nlen = #name
	while true do
		local start = raw:find(name, pos, true)
		if not start then return nil end
		-- standalone identifier: previous and next byte are not word chars
		if not isWordByte(string.byte(raw, start - 1)) and not isWordByte(string.byte(raw, start + nlen)) then
			local brace = keyEqBrace(raw, start + nlen)
			if brace then return brace end
		end
		pos = start + 1
	end
end

---@param raw string
---@param name string
local function findQuotedKey(raw, name)
	local lit = '["' .. name .. '"]'
	local pos = 1
	while true do
		local start = raw:find(lit, pos, true)
		if not start then return nil end
		local brace = keyEqBrace(raw, start + #lit)
		if brace then return brace end
		pos = start + 1
	end
end

---@class rocked.Manifest
---@field _raw string
---@field _cache table<string, table<string, rocked.ManifestEntry[]> | false>?
const Manifest = {}
Manifest.__index = Manifest

---@param raw string
function Manifest.new(raw)
	return setmetatable({ _raw = raw }, Manifest)
end

---@param name string
---@return table<string, rocked.ManifestEntry[]>? entries
---@return string? err
function Manifest:package(name)
	local cache = self._cache
	if not cache then
		cache = {}
		self._cache = cache
	end
	if cache[name] ~= nil then return cache[name] or nil end

	local raw = self._raw
	-- The published manifest uses unquoted identifier keys; the quoted form is a fallback.
	local braceStart = findIdentKey(raw, name) or findQuotedKey(raw, name)
	if not braceStart then
		cache[name] = false
		return nil, "Package not found in luarocks: " .. name
	end

	const ptr = ffi.cast("const char*", raw)
	const rawlen = #raw
	local openByte = string.byte('{')
	local closeByte = string.byte('}')
	local depth = 0
	local i = braceStart - 1 -- 0-based
	local blockEnd = braceStart

	while i < rawlen do
		const nextOpen  = ffi.C.memchr(ptr + i, openByte, rawlen - i)
		const nextClose = ffi.C.memchr(ptr + i, closeByte, rawlen - i)
		const openPos   = nextOpen ~= nil ? tonumber(ffi.cast("size_t", nextOpen) - ffi.cast("size_t", ptr)) : rawlen
		const closePos  = nextClose ~= nil and tonumber(ffi.cast("size_t", nextClose) - ffi.cast("size_t", ptr)) or
			rawlen

		if openPos >= rawlen and closePos >= rawlen then break end

		if openPos < closePos then
			depth += 1
			i = openPos + 1
		else
			depth -= 1
			if depth == 0 then
				blockEnd = closePos + 1 -- 1-based
				break
			end
			i = closePos + 1
		end
	end

	const block = raw:sub(braceStart, blockEnd)

	local found = {} ---@type table<string, rocked.ManifestEntry[]>
	for verKey, verBody in block:gmatch('%["([^"]+)"%]%s*=%s*(%b{})') do
		local entries = {} ---@type rocked.ManifestEntry[]
		for arch in verBody:gmatch('arch%s*=%s*"([^"]+)"') do
			entries[#entries + 1] = { arch = arch }
		end
		found[verKey] = entries
	end

	cache[name] = found
	return found
end

--- Formats one manifest version's rockspec and src URLs.
---@param name string
---@param version string
---@param entries rocked.ManifestEntry[]
---@return string? rockspecUrl
---@return string? srcUrl
local function urlsFor(name, version, entries)
	local hasSrc, hasRockspec = false, false
	for _, entry in ipairs(entries) do
		if entry.arch == "src" then hasSrc = true end
		if entry.arch == "rockspec" then hasRockspec = true end
	end

	const rockspecUrl = hasRockspec ? string.format("%s/%s-%s.rockspec", ROCKSPEC_BASE, name, version) : nil
	const srcUrl = hasSrc ? string.format("%s/%s-%s.src.rock", ROCKSPEC_BASE, name, version) : nil
	return rockspecUrl, srcUrl
end

--- "1.8" without an operator is version 1.8, or if there is none, the newest 1.8.x.
---@param sorted string[] # The newest one first.
---@param constraint string
---@return string?
local function findPlain(sorted, constraint)
	const wanted = versions.parse(constraint)
	for _, version in ipairs(sorted) do
		if versions.compare(versions.parse(version), wanted) == 0 then return version end
	end
	for _, version in ipairs(sorted) do
		if versions.startsWith(versions.parse(version), wanted) then return version end
	end
	return nil
end

--- Versions of `name` matching `constraint`, newest first.
---@param manifest rocked.Manifest
---@param name string
---@param constraint string?
---@return { version: string, entries: rocked.ManifestEntry[] }[]? matches
---@return string? err
local function matching(manifest, name, constraint)
	const known, err = manifest:package(name)
	if not known then return nil, err or "Package not found in luarocks: " .. name end

	local sorted = {} ---@type string[]
	for version in pairs(known) do sorted[#sorted + 1] = version end
	table.sort(sorted, |one, other| -> versions.compare(versions.parse(one), versions.parse(other)) > 0)
	const wanted = constraint or ""
	const isPlain = wanted:find("^%s*[%w%._%-]+%s*$") ~= nil
	if isPlain then
		const version = findPlain(sorted, wanted)
		sorted = version and { version } or {}
	end

	const matches = {}
	for _, version in ipairs(sorted) do
		if isPlain or versions.satisfies(version, wanted) then
			matches[#matches + 1] = { version = version, entries = assert(known[version]) }
		end
	end
	return matches
end

--- Both URLs belong to one version, so graph resolution and content download can't disagree.
---@param manifest rocked.Manifest
---@param name string
---@param constraint string?
---@return string? version
---@return string? rockspecUrl  -- https://luarocks.org/<name>-<ver>.rockspec (nil if no rockspec entry)
---@return string? srcUrl       -- https://luarocks.org/<name>-<ver>.src.rock (nil if no src entry)
---@return string? err
local function getBest(manifest, name, constraint)
	const matches, err = matching(manifest, name, constraint)
	if not matches then return nil, nil, nil, err end

	for _, match in ipairs(matches) do
		const rockspecUrl, srcUrl = urlsFor(name, match.version, match.entries)
		if rockspecUrl or srcUrl then
			return match.version, rockspecUrl, srcUrl, nil
		end
	end

	return nil, nil, nil,
		"No version of '" .. name .. "'" .. (constraint and (" satisfies: " .. constraint) or " found")
end

---@param manifest rocked.Manifest
---@param name string
---@param constraint string?
---@return string? url
---@return "src"|"rockspec"|nil arch
---@return string? err
function manifests.getUrl(manifest, name, constraint)
	local _, rockspecUrl, srcUrl, err = getBest(manifest, name, constraint)
	if not rockspecUrl and not srcUrl then return nil, nil, err end
	if srcUrl then return srcUrl, "src" end
	return rockspecUrl, "rockspec"
end

--- Newest first, so callers can skip versions the engine can't use.
---@param manifest rocked.Manifest
---@param name string
---@param constraint string?
---@return { version: string, rockspecUrl: string?, srcUrl: string? }[]
function manifests.listBest(manifest, name, constraint)
	const matches = matching(manifest, name, constraint)
	if not matches then return {} end

	const out = {}
	for _, match in ipairs(matches) do
		const rockspecUrl, srcUrl = urlsFor(name, match.version, match.entries)
		out[#out + 1] = { version = match.version, rockspecUrl = rockspecUrl, srcUrl = srcUrl }
	end
	return out
end

manifests.Manifest = Manifest

return manifests
