--- luarocks.core.vers, luarocks.queries and luarocks.persist.
---@param host rocked.api.Host
return function(host)
	const loaded = package.loaded
	---@class rocked.api.Vers
	const vers = {}
	loaded["luarocks.core.vers"], loaded["luarocks.vers"] = vers, vers
	---@class rocked.api.Version
	---@field string string

	---@class rocked.api.Constraint
	---@field op string
	---@field version rocked.api.Version
	---@field no_upgrade boolean?

	---@class rocked.api.Query
	---@field name string
	---@field namespace string?
	---@field constraints rocked.api.Constraint[]
	---@field substring boolean?
	---@field arch string?

	const Version = {
		---@param one rocked.api.Version
		---@param other rocked.api.Version
		__eq = function(one, other) return host.compareVersions(one.string, other.string) == 0 end,
		---@param one rocked.api.Version
		---@param other rocked.api.Version
		__lt = function(one, other) return host.compareVersions(one.string, other.string) < 0 end,
		---@param one rocked.api.Version
		---@param other rocked.api.Version
		__le = function(one, other) return host.compareVersions(one.string, other.string) <= 0 end,
		---@param self rocked.api.Version
		__tostring = function(self) return self.string end,
	}
	---@param text string
	---@return rocked.api.Version
	function vers.parse_version(text) return setmetatable({ string = tostring(text) }, Version) --[[@as rocked.api.Version]] end
	---@param one string
	---@param other string?
	function vers.compare_versions(one, other) return one ~= nil and (other == nil or host.compareVersions(tostring(one), tostring(other)) > 0) end
	---@param version string
	---@param constraints rocked.api.Constraint[]?
	function vers.match_constraints(version, constraints)
		for _, constraint in ipairs(constraints or {}) do
			if not host.satisfies(tostring(version), (constraint.op or "==") .. " " .. tostring(constraint.version)) then return false end
		end
		return true
	end

	---@class rocked.api.Queries
	const queries = {}
	loaded["luarocks.queries"] = queries
	const Query = { __index = {} }
	function Query.__index.type() return "query" end
	---@param self rocked.api.Query
	Query.__tostring = function(self)
		const parts = {} ---@type string[]
		for _, constraint in ipairs(self.constraints) do parts[#parts + 1] = constraint.op .. " " .. tostring(constraint.version) end
		return (self.namespace and self.namespace .. "/" or "") .. self.name .. (#parts > 0 and " " .. table.concat(parts, ", ") or "")
	end
	---@param name string
	---@param namespace string?
	---@param version string?
	---@param isPart boolean?
	---@param arch string?
	---@param operator string?
	---@return rocked.api.Query
	function queries.new(name, namespace, version, isPart, arch, operator)
		const constraints = version and { { op = operator or "==", version = vers.parse_version(version) } } or {}
		return setmetatable({ name = name:lower(), namespace = namespace and namespace:lower(), constraints = constraints, substring = isPart, arch = arch }, Query) --[[@as rocked.api.Query]]
	end
	---@param arch string?
	function queries.all(arch) return queries.new("", nil, nil, true, arch) end
	---@param text string
	---@return rocked.api.Query?
	---@return string? err
	function queries.from_dep_string(text)
		const full, rest = tostring(text):match("^%s*([%w%.%-_]*/?[%w][%w%.%-_]*)%s*(.*)$")
		if not full then return nil, "failed to extract dependency name from '" .. tostring(text) .. "'" end
		const namespace, name = full:match("^([^/]+)/(.+)$")
		const query = queries.new(name or full, namespace)
		for part in (rest or ""):gmatch("[^,]+") do
			const isPinned, operator, version = part:match("^%s*(@?)([<>=~!]*)%s*([%w%._%-]+)%s*$")
			if not version then return nil, "cannot parse constraint '" .. (rest or "") .. "' in '" .. text .. "'" end
			query.constraints[#query.constraints + 1] = {
				op = operator == "" and "==" or operator == "=" and "==" or operator == "!=" and "~=" or operator,
				version = vers.parse_version(version), no_upgrade = isPinned == "@" or nil,
			}
		end
		return query
	end

	const util = loaded["luarocks.util"] --[[@as rocked.api.Util]]
	---@class rocked.api.Persist
	const persist = {}
	loaded["luarocks.persist"], loaded["luarocks.core.persist"] = persist, persist
	---@param file string
	---@param into table<string|integer, unknown>?
	function persist.load_into_table(file, into)
		const handle, openError = io.open(file, "r")
		if not handle then return nil, openError, "open" end
		const text = handle:read("*a")
		handle:close()
		const chunk, loadError = loadstring((text:gsub("^#[^\n]*", "")), "@" .. file)
		if not chunk then return nil, "Error loading file: " .. tostring(loadError), "load" end
		const result = into or {}
		setfenv(chunk, result --[[@as table<string, unknown>]])
		const isDone, err = pcall(chunk)
		if not isDone then return nil, "Error running file: " .. tostring(err), "run" end
		return result, {}
	end
	---@param key unknown
	local function isName(key) return type(key) == "string" and key:find("^[%a_][%w_]*$") ~= nil and loadstring("local " .. key) ~= nil end
	---@param value unknown
	---@param indent string
	---@return string
	local function toText(value, indent)
		if type(value) ~= "table" then return type(value) == "string" and ("%q"):format(value) or tostring(value) end
		const inner, lines = indent .. "   ", {} ---@type string, string[]
		for index, item in ipairs(value) do lines[index] = inner .. toText(item, inner) end
		const count = #lines
		for key, item in util.sortedpairs(value) do
			if type(key) ~= "number" or key < 1 or key > count or key % 1 ~= 0 then
				lines[#lines + 1] = inner .. (isName(key) and tostring(key) or "[" .. toText(key, "") .. "]") .. " = " .. toText(item, inner)
			end
		end
		return #lines == 0 and "{}" or "{\n" .. table.concat(lines, ",\n") .. "\n" .. indent .. "}"
	end
	---@param tbl table<string|integer, unknown>
	function persist.save_from_table_to_string(tbl)
		const lines = {} ---@type string[]
		for key, value in util.sortedpairs(tbl) do lines[#lines + 1] = tostring(key) .. " = " .. toText(value, "") .. "\n" end
		return table.concat(lines)
	end
	---@param file string
	---@param text string
	local function save(file, text)
		const handle, err = io.open(file, "w")
		if not handle then return nil, "Cannot create file at " .. file .. ": " .. tostring(err) end
		handle:write(text)
		handle:close()
		return true
	end
	---@param file string
	---@param tbl table<string|integer, unknown>
	function persist.save_from_table(file, tbl) return save(file, persist.save_from_table_to_string(tbl)) end
	---@param file string
	---@param tbl table<string|integer, unknown>
	function persist.save_as_module(file, tbl) return save(file, "return " .. toText(tbl, "") .. "\n") end
end
