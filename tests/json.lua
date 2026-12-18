-- A small JSON reader for the tests (strings.json, tests/fixtures/*.json):
--   local json = dofile(root .. "/tests/json.lua")
--   local t = json.decode(text)   -- or json.read(path)
-- The tests read strings.json as the game does, a JSON object per
-- language, so the order of the languages in the file and the escapes in a
-- value ("\n", "\"", "\u00e4") come out as the game sees them. Objects are
-- tables, arrays are tables from 1, null is nil. An object's key order is
-- kept in its metatable's __keys (strings.json's language order).

local json = {}

local function fail(s, i, what)
	error(("json: %s at byte %d near %q"):format(what, i, s:sub(i, i + 20)), 0)
end

local function skip(s, i)
	return s:find("[^ \t\r\n]", i) or #s + 1
end

-- a code point as UTF-8
local function utf8(cp)
	if cp < 0x80 then return string.char(cp) end
	if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40) end
	if cp < 0x10000 then
		return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
	end
	return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
		0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local ESC = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local value

local function str(s, i)
	-- s:sub(i, i) is the opening quote
	local out, j = {}, i + 1
	while true do
		local k = s:find('["\\]', j)
		if not k then fail(s, i, "unclosed string") end
		out[#out + 1] = s:sub(j, k - 1)
		if s:sub(k, k) == '"' then return table.concat(out), k + 1 end
		local e = s:sub(k + 1, k + 1)
		if e == "u" then
			local cp = tonumber(s:sub(k + 2, k + 5), 16)
			if not cp then fail(s, k, "bad \\u") end
			local nextAt = k + 6
			-- a surrogate pair: one code point
			if cp >= 0xD800 and cp <= 0xDBFF and s:sub(nextAt, nextAt + 1) == "\\u" then
				local lo = tonumber(s:sub(nextAt + 2, nextAt + 5), 16)
				if lo and lo >= 0xDC00 and lo <= 0xDFFF then
					cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
					nextAt = nextAt + 6
				end
			end
			out[#out + 1] = utf8(cp)
			j = nextAt
		elseif ESC[e] then
			out[#out + 1] = ESC[e]
			j = k + 2
		else
			fail(s, k, "bad escape")
		end
	end
end

local function obj(s, i)
	local t, keys = {}, {}
	i = skip(s, i + 1)
	if s:sub(i, i) == "}" then return setmetatable(t, { __keys = keys }), i + 1 end
	while true do
		if s:sub(i, i) ~= '"' then fail(s, i, "expected a key") end
		local k
		k, i = str(s, i)
		i = skip(s, i)
		if s:sub(i, i) ~= ":" then fail(s, i, "expected :") end
		local v
		v, i = value(s, skip(s, i + 1))
		if t[k] == nil then keys[#keys + 1] = k end
		t[k] = v
		i = skip(s, i)
		local c = s:sub(i, i)
		if c == "}" then return setmetatable(t, { __keys = keys }), i + 1 end
		if c ~= "," then fail(s, i, "expected , or }") end
		i = skip(s, i + 1)
	end
end

local function arr(s, i)
	local t = {}
	i = skip(s, i + 1)
	if s:sub(i, i) == "]" then return t, i + 1 end
	while true do
		local v
		v, i = value(s, i)
		t[#t + 1] = v
		i = skip(s, i)
		local c = s:sub(i, i)
		if c == "]" then return t, i + 1 end
		if c ~= "," then fail(s, i, "expected , or ]") end
		i = skip(s, i + 1)
	end
end

value = function(s, i)
	i = skip(s, i)
	local c = s:sub(i, i)
	if c == "{" then return obj(s, i) end
	if c == "[" then return arr(s, i) end
	if c == '"' then return str(s, i) end
	if s:sub(i, i + 3) == "true" then return true, i + 4 end
	if s:sub(i, i + 4) == "false" then return false, i + 5 end
	if s:sub(i, i + 3) == "null" then return nil, i + 4 end
	local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
	if num and num ~= "" and tonumber(num) then return tonumber(num), i + #num end
	fail(s, i, "unexpected")
end

function json.decode(s)
	local v, i = value(s, 1)
	i = skip(s, i)
	if i <= #s then fail(s, i, "trailing text") end
	return v
end

function json.read(path)
	local fh = assert(io.open(path, "rb"))
	local text = fh:read("*a")
	fh:close()
	return json.decode(text)
end

-- an object's keys in the file's order
function json.keys(t)
	local mt = getmetatable(t)
	return mt and mt.__keys or {}
end

return json
