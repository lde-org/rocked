--- luarocks.vendor.dkjson, which some backends write settings with. Only what they call.
return function()
	const json = { null = setmetatable({}, { __tostring = function() return "null" end }) }
	package.loaded["luarocks.vendor.dkjson"] = json

	const util = package.loaded["luarocks.util"] --[[@as rocked.api.Util]]
	const escapes = { ---@type table<string, string>
		 ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t", ["\b"] = "\\b", ["\f"] = "\\f" }
	---@param byte string
	local function escape(byte) return escapes[byte] or ("\\u%04x"):format(byte:byte()) end
	---@param text string
	local function quote(text) return '"' .. text:gsub('[%z\1-\31"\\]', escape) .. '"' end
	---@param value unknown
	---@param isIndented boolean
	---@param indent string
	local function encode(value, isIndented, indent)
		if value == nil or value == json.null then return "null" end
		if type(value) == "string" then return quote(value) end
		if type(value) ~= "table" then return tostring(value) end
		const about = getmetatable(value) --[[@as { __jsontype: string? }?]]
		const isList = #value > 0 or about?.__jsontype == "array"
		const inner, parts = indent .. (isIndented and "  " or ""), {}
		if isList then
			for index, item in ipairs(value) do parts[index] = encode(item, isIndented, inner) end
		else
			for key, item in util.sortedpairs(value) do
				parts[#parts + 1] = quote(tostring(key)) .. (isIndented and ": " or ":") .. encode(item, isIndented, inner)
			end
		end
		if #parts == 0 then return isList and "[]" or "{}" end
		const open, close = isList and "[" or "{", isList and "]" or "}"
		if not isIndented then return open .. table.concat(parts, ",") .. close end
		return open .. "\n" .. inner .. table.concat(parts, ",\n" .. inner) .. "\n" .. indent .. close
	end
	---@param value unknown
	---@param options { indent: boolean? }?
	function json.encode(value, options) return encode(value, options ~= nil and options.indent == true, "") end

	const plain = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
	---@class rocked.api.Reader
	---@field read fun(text: string, at: integer, null: unknown): unknown, integer
	const reader = {}
	---@param text string
	---@param at integer
	local function skip(text, at) return text:find("[^ \t\r\n]", at) or #text + 1 end
	---@param text string
	---@param at integer
	local function readString(text, at)
		const parts, from = {}, at + 1
		local position = from
		while true do
			const stop = text:find('["\\]', position)
			if not stop then error("unterminated string at " .. at, 0) end
			parts[#parts + 1] = text:sub(position, stop - 1)
			if text:sub(stop, stop) == '"' then return table.concat(parts), stop + 1 end
			const kind = text:sub(stop + 1, stop + 1)
			if kind == "u" then
				const code = tonumber(text:sub(stop + 2, stop + 5), 16) or 63
				parts[#parts + 1] = code < 128 and string.char(code)
					or code < 2048 and string.char(192 + math.floor(code / 64), 128 + code % 64)
					or string.char(224 + math.floor(code / 4096), 128 + math.floor(code / 64) % 64, 128 + code % 64)
				position = stop + 6
			else
				parts[#parts + 1] = plain[kind] or kind
				position = stop + 2
			end
		end
	end
	---@param text string
	---@param at integer
	---@param null unknown
	---@return unknown
	---@return integer
	function reader.read(text, at, null)
		at = skip(text, at)
		const start = text:sub(at, at)
		if start == '"' then return readString(text, at) end
		if start == "{" or start == "[" then
			const out, close = {} --[[@as table<string|integer, unknown>]], start == "{" and "}" or "]"
			at = skip(text, at + 1)
			while text:sub(at, at) ~= close do
				local key = #out + 1 ---@type string|integer
				if start == "{" then
					key, at = readString(text, at)
					at = skip(text, at)
					if text:sub(at, at) ~= ":" then error("no ':' at " .. at, 0) end
					at += 1
				end
				const item, after = reader.read(text, at, null)
				out[key] = item
				at = skip(text, after)
				const next = text:sub(at, at)
				if next == "," then at = skip(text, at + 1) elseif next ~= close then error("no ',' at " .. at, 0) end
			end
			return out, at + 1
		end
		for word, value in pairs({ ["true"] = true, ["false"] = false }) do
			if text:sub(at, at + #word - 1) == word then return value, at + #word end
		end
		if text:sub(at, at + 3) == "null" then return null, at + 4 end
		const digits = text:match("^-?[%d.eE+-]+", at)
		if not digits or not tonumber(digits) then error("unexpected character at " .. at, 0) end
		return tonumber(digits), at + #digits
	end
	---@param text string
	---@param at integer
	---@param null unknown
	function json.decode(text, at, null)
		const isDone, value, after = pcall(reader.read, text, at or 1, null)
		if not isDone then return nil, #text + 1, value end
		return value, after
	end
end
