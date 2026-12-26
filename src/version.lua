--- Versions of LuaRocks, with the rules it has for them: "1.0.2" also stands for "1.0.2-1", and "1.0rc1" is before "1.0".
const versions = {}

---@class rocked.Version
---@field parts number[]
---@field revision number? # What follows the last "-".

--- How much earlier or later than the number alone. What is still developed is newer than anything else.
const WORDS = { ---@type table<string, number>
	dev = 120000000, scm = 110000000, cvs = 100000000, rc = -1000, pre = -10000, beta = -100000, alpha = -1000000,
}

---@param text string
---@return rocked.Version
function versions.parse(text)
	const main, revision = text:match("^%s*(.*)%-(%d+)%s*$")
	local rest = main or text:match("^%s*(.-)%s*$") or ""
	const parts = {} ---@type number[]
	local index = 1
	while rest ~= "" do
		const digits, afterDigits = rest:match("^(%d+)[%.%-_]*(.*)$")
		if digits then
			const number = tonumber(digits) or 0
			-- A number after a word belongs to it: "rc2".
			parts[index] = parts[index] and parts[index] + number / 100000 or number
			index += 1
			rest = afterDigits or ""
		else
			const word, afterWord = rest:match("^(%a+)[%.%-_]*(.*)$")
			if not word then break end
			parts[index] = WORDS[word] or word:byte() / 1000
			rest = afterWord or ""
		end
	end
	return { parts = parts, revision = tonumber(revision) }
end

--- The revision only counts if both have one.
---@param one rocked.Version
---@param other rocked.Version
---@return number # Less than 0 if the first one is older.
function versions.compare(one, other)
	for index = 1, math.max(#one.parts, #other.parts) do
		const difference = (one.parts[index] or 0) - (other.parts[index] or 0)
		if difference ~= 0 then return difference end
	end
	return one.revision and other.revision and one.revision - other.revision or 0
end

--- "1.2" stands for all of 1.2.x.
---@param version rocked.Version
---@param prefix rocked.Version
---@return boolean
function versions.startsWith(version, prefix)
	for index, part in ipairs(prefix.parts) do
		if (version.parts[index] or 0) ~= part then return false end
	end
	return prefix.revision == nil or prefix.revision == version.revision
end

---@param version rocked.Version
---@param operator string
---@param wanted rocked.Version
---@return boolean
local function holds(version, operator, wanted)
	if operator == "~>" then return versions.startsWith(version, wanted) end
	const difference = versions.compare(version, wanted)
	if operator == "==" or operator == "=" or operator == "" then return difference == 0 end
	if operator == "~=" or operator == "!=" then return difference ~= 0 end
	if operator == ">" then return difference > 0 end
	if operator == "<" then return difference < 0 end
	if operator == ">=" then return difference >= 0 end
	return operator == "<=" and difference <= 0
end

--- Whether a version is one that a dependency asks for, like ">= 1.2, < 2". Without an operator it is an exact one.
---@param version string
---@param constraint string
---@return boolean
function versions.satisfies(version, constraint)
	const parsed = versions.parse(version)
	for operator, wanted in constraint:gmatch("([<>=~!]*)%s*([%w%._%-]+)") do
		if not holds(parsed, operator, versions.parse(wanted)) then return false end
	end
	return true
end

return versions
