-- JSON: Lua values as text and back. Tables whose keys are 1, 2, 3... are arrays, other tables
-- objects, whose keys must be strings. JSON's null is nil, so it leaves a key out of an object.
local json = {}

-- How deep arrays and objects may be inside each other. Much deeper than anything the plugin
-- writes, and shallow enough that text made to be deep can't run Lua out of stack.
local deepest = 64

-- Characters a string can't hold as they are, and what they're written as.
local escapes = {
    ['"'] = '\\"',
    ["\\"] = "\\\\",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

---@param text string
---@return string
local function encode_string(text)
    local escaped = text:gsub('[\0-\31"\\]', function (character)
        return escapes[character] or string.format("\\u%04x", character:byte())
    end)
    return '"' .. escaped .. '"'
end

---@param number number
---@return string
local function encode_number(number)
    if math.type(number) == "integer" then
        return string.format("%d", number)
    end
    if number ~= number or number == math.huge or number == -math.huge then
        error("JSON has no " .. tostring(number))
    end
    -- Enough digits for the same number to come back.
    return string.format("%.17g", number)
end

-- Whether a table's keys are 1, 2, 3... with none missing. An empty table is an object.
---@param value table
---@return boolean
local function is_array(value)
    local count = 0
    for _ in pairs(value) do
        count = count + 1
    end
    return count > 0 and #value == count
end

local encode_value

---@param value table
---@param depth integer
---@return string
local function encode_table(value, depth)
    if depth > deepest then
        error("JSON nested deeper than " .. deepest)
    end
    local pieces = {}
    if is_array(value) then
        for index, item in ipairs(value) do
            pieces[index] = encode_value(item, depth + 1)
        end
        return "[" .. table.concat(pieces, ",") .. "]"
    end
    -- In order, so the same table is always the same text.
    local keys = {}
    for key in pairs(value) do
        if type(key) ~= "string" then
            error("a JSON object's keys are strings, not " .. type(key))
        end
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for index, key in ipairs(keys) do
        pieces[index] = encode_string(key) .. ":" .. encode_value(value[key], depth + 1)
    end
    return "{" .. table.concat(pieces, ",") .. "}"
end

---@param value any
---@param depth integer
---@return string
function encode_value(value, depth)
    local value_type = type(value)
    if value_type == "string" then
        return encode_string(value)
    elseif value_type == "number" then
        return encode_number(value)
    elseif value_type == "boolean" then
        return tostring(value)
    elseif value == nil then
        return "null"
    elseif value_type == "table" then
        return encode_table(value, depth)
    end
    error("JSON can't hold a " .. value_type)
end

-- The value as JSON text, on one line. Errors for what JSON can't hold: functions, tables with
-- keys that aren't strings (other than arrays), and numbers that aren't finite.
---@param value any
---@return string
function json.encode(value)
    return encode_value(value, 0)
end

-- Reading text: a parser keeps its place in the text, and stops with an error message at the
-- first thing that isn't JSON.
---@class JsonParser
---@field text string
---@field position integer The next character to read.

---@param parser JsonParser
---@param problem string
local function fail(parser, problem)
    error({ message = problem .. " at character " .. parser.position }, 0)
end

---@param parser JsonParser
local function skip_whitespace(parser)
    parser.position = parser.text:find("[^ \t\r\n]", parser.position) or #parser.text + 1
end

---@param parser JsonParser
---@return string # The next character, or "" at the end.
local function peek(parser)
    return parser.text:sub(parser.position, parser.position)
end

---@param parser JsonParser
---@param expected string
local function expect(parser, expected)
    if peek(parser) ~= expected then
        fail(parser, "expected " .. expected)
    end
    parser.position = parser.position + 1
end

-- Reads a \u escape's four hex digits, as a number.
---@param parser JsonParser
---@return integer
local function read_hex_code(parser)
    local digits = parser.text:match("^%x%x%x%x", parser.position)
    if digits == nil then
        fail(parser, "expected four hex digits")
    end
    parser.position = parser.position + 4
    return tonumber(digits, 16)
end

local unescaped = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

-- The character a \u escape stands for, as UTF-8. Characters beyond the first 65536 are written
-- as two escapes (a surrogate pair).
---@param parser JsonParser
---@return string
local function read_unicode_escape(parser)
    local code = read_hex_code(parser)
    local is_high_surrogate = code >= 0xD800 and code <= 0xDBFF
    if is_high_surrogate and parser.text:sub(parser.position, parser.position + 1) == "\\u" then
        parser.position = parser.position + 2
        local low = read_hex_code(parser)
        if low < 0xDC00 or low > 0xDFFF then
            fail(parser, "expected the second half of a surrogate pair")
        end
        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
    elseif code >= 0xD800 and code <= 0xDFFF then
        fail(parser, "expected a whole surrogate pair")
    end
    return utf8.char(code)
end

---@param parser JsonParser
---@return string
local function read_string(parser)
    expect(parser, '"')
    local pieces = {}
    while true do
        -- Plain characters up to the next quote, backslash or control character.
        local plain_end = parser.text:find('[\0-\31"\\]', parser.position)
        if plain_end == nil then
            fail(parser, "the text ends in a string")
        end
        pieces[#pieces + 1] = parser.text:sub(parser.position, plain_end - 1)
        parser.position = plain_end
        local character = peek(parser)
        if character == '"' then
            parser.position = parser.position + 1
            return table.concat(pieces)
        elseif character ~= "\\" then
            fail(parser, "a control character in a string")
        end
        local escaped = parser.text:sub(parser.position + 1, parser.position + 1)
        parser.position = parser.position + 2
        if escaped == "u" then
            pieces[#pieces + 1] = read_unicode_escape(parser)
        elseif unescaped[escaped] then
            pieces[#pieces + 1] = unescaped[escaped]
        else
            parser.position = parser.position - 1
            fail(parser, "an unknown escape")
        end
    end
end

-- Moves past what the pattern matches right where the parser is. Whether it matched.
---@param parser JsonParser
---@param pattern string Starts with ^.
---@return boolean
local function skip(parser, pattern)
    local _, last = parser.text:find(pattern, parser.position)
    if last == nil then
        return false
    end
    parser.position = last + 1
    return true
end

-- A number as JSON writes them: a minus maybe, a whole part without leading zeros, then maybe a
-- point with digits and an exponent with digits.
---@param parser JsonParser
---@return number
local function read_number(parser)
    local start = parser.position
    skip(parser, "^%-")
    if not (skip(parser, "^0") or skip(parser, "^[1-9]%d*")) then
        fail(parser, "expected a digit")
    end
    if skip(parser, "^%.") and not skip(parser, "^%d+") then
        fail(parser, "expected a digit after the point")
    end
    if skip(parser, "^[eE][-+]?") and not skip(parser, "^%d+") then
        fail(parser, "expected a digit in the exponent")
    end
    return tonumber(parser.text:sub(start, parser.position - 1))
end

local read_value

---@param parser JsonParser
---@param depth integer
---@return table
local function read_array(parser, depth)
    expect(parser, "[")
    local array = {}
    skip_whitespace(parser)
    if peek(parser) == "]" then
        parser.position = parser.position + 1
        return array
    end
    local count = 0
    while true do
        count = count + 1
        array[count] = read_value(parser, depth + 1)
        skip_whitespace(parser)
        if peek(parser) == "]" then
            parser.position = parser.position + 1
            return array
        end
        expect(parser, ",")
    end
end

---@param parser JsonParser
---@param depth integer
---@return table
local function read_object(parser, depth)
    expect(parser, "{")
    local object = {}
    skip_whitespace(parser)
    if peek(parser) == "}" then
        parser.position = parser.position + 1
        return object
    end
    while true do
        skip_whitespace(parser)
        local key = read_string(parser)
        skip_whitespace(parser)
        expect(parser, ":")
        object[key] = read_value(parser, depth + 1)
        skip_whitespace(parser)
        if peek(parser) == "}" then
            parser.position = parser.position + 1
            return object
        end
        expect(parser, ",")
    end
end

---@param parser JsonParser
---@param depth integer
---@return any
function read_value(parser, depth)
    if depth > deepest then
        fail(parser, "nested deeper than " .. deepest)
    end
    skip_whitespace(parser)
    local character = peek(parser)
    if character == "{" then
        return read_object(parser, depth)
    elseif character == "[" then
        return read_array(parser, depth)
    elseif character == '"' then
        return read_string(parser)
    elseif character == "-" or character:match("%d") then
        return read_number(parser)
    end
    if skip(parser, "^true") then
        return true
    elseif skip(parser, "^false") then
        return false
    elseif skip(parser, "^null") then
        return nil
    end
    fail(parser, "expected a value")
end

-- The value JSON text holds, or nil and what's wrong with it when it isn't JSON. Doesn't error.
---@param text string
---@return any value
---@return string? problem
function json.decode(text)
    local parser = { text = text, position = 1 }
    local read, value = pcall(function ()
        local value = read_value(parser, 0)
        skip_whitespace(parser)
        if parser.position <= #text then
            fail(parser, "more after the value")
        end
        return value
    end)
    if read then
        return value, nil
    end
    if type(value) == "table" and value.message then
        return nil, value.message
    end
    -- Anything else is a mistake in this file: let it be seen.
    error(value, 0)
end

return json
