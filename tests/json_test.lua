-- JSON encoding and decoding.
package.path = "./?.lua;" .. package.path
local json = require("src/utils/json_utils")

-- A saved scheme comes back as it was.
local scheme = {
    name = 'My "dusk" \\ scheme\n',
    base = "classic",
    tint = 0x4A87FF,
    part_tints = { tabs = 0x112233, frames = 0 },
    own_text_colours = true,
    heading_text = 0xFCC907,
    body_text = 0xA6C7D6,
}
local text = json.encode(scheme)
assert(not text:find("\n"), "on one line, the name's line break escaped")
local decoded = json.decode(text)
assert(decoded.name == scheme.name and decoded.base == "classic" and decoded.own_text_colours == true, "strings and booleans come back")
assert(decoded.tint == 0x4A87FF and math.type(decoded.tint) == "integer", "integers come back as integers")
assert(decoded.part_tints.tabs == 0x112233 and decoded.part_tints.frames == 0, "with the table inside it")
assert(json.encode(scheme) == text, "the same table is the same text every time")

-- What encoding writes.
assert(json.encode({ 1, "two", false }) == '[1,"two",false]', "arrays")
assert(json.encode({}) == "{}", "an empty table is an object")
assert(json.encode({ b = 1, a = 2 }) == '{"a":2,"b":1}', "objects, keys in order")
assert(json.encode(0.5) == "0.5" and json.decode(json.encode(0.1)) == 0.1, "floats, exactly")
assert(json.encode("\1\127é") == '"\\u0001\127é"', "control characters escaped, the rest as it is")
for _, value in ipairs({ { [1] = 1, [3] = 3 }, { [true] = 1 }, 0 / 0, math.huge, print }) do
    assert(not pcall(json.encode, value), "what JSON can't hold is an error: " .. tostring(value))
end

-- What decoding reads.
assert(json.decode(" { \"a\" : [ 1 , -2.5e1 , true , null ] } \n").a[2] == -25, "whitespace anywhere between values")
assert(json.decode('{"a":null}').a == nil, "null is nil")
assert(json.decode('"\\u00e9\\ud83d\\ude00\\/"') == "é😀/", "escapes, a surrogate pair among them")
assert(json.decode("0") == 0 and json.decode("-0.0") == 0 and json.decode("1E2") == 100, "numbers as JSON writes them")
local nested = string.rep("[", 64) .. string.rep("]", 64)
assert(json.decode(nested) ~= nil, "nesting as deep as allowed")

-- What isn't JSON is nil and a reason, not an error.
for _, bad in ipairs({
    "", " ", "{", "[1,]", "[1 2]", '{"a" 1}', '{"a":1,}', "{a:1}", "{1:1}", '{"a":1} x', "tru", "nul",
    "01", "1.", ".5", "1e", "+1", "-", '"abc', '"a\nb"', '"\\x"', '"\\u12"', '"\\ud83d"', "'a'",
    string.rep("[", 66) .. string.rep("]", 66),
}) do
    local value, problem = json.decode(bad)
    assert(value == nil and type(problem) == "string", bad .. " isn't JSON")
end
local _, problem = json.decode('{"a":1,}')
assert(problem:find("at character 8"), "the reason says where: " .. problem)

print("json_test: encoding, decoding and text that isn't JSON passed")
