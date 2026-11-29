-- Base64 encoding and decoding.
package.path = "./?.lua;" .. package.path
local base64 = require("src/utils/base64_utils")

-- The examples of RFC 4648, which cover every amount of padding.
for bytes, text in pairs({
    [""] = "",
    f = "Zg==",
    fo = "Zm8=",
    foo = "Zm9v",
    foob = "Zm9vYg==",
    fooba = "Zm9vYmE=",
    foobar = "Zm9vYmFy",
}) do
    assert(base64.encode(bytes) == text, bytes .. " encodes to " .. text .. ", not " .. base64.encode(bytes))
    assert(base64.decode(text) == bytes, text .. " decodes to " .. bytes)
end

-- Every byte, and the characters at the ends of the alphabet.
local every_byte = {}
for byte = 0, 255 do
    every_byte[#every_byte + 1] = string.char(byte)
end
every_byte = table.concat(every_byte)
assert(base64.decode(base64.encode(every_byte)) == every_byte, "every byte comes back")
assert(base64.encode("\xFB\xFF\xBF") == "+/+/", "with + and / for 62 and 63")

local json_like = '{"name":"My scheme","tint":4882431,"part_tints":{"tabs":1122867}}\n'
assert(base64.decode(base64.encode(json_like)) == json_like, "text with quotes, braces and a line break comes back")
assert(not base64.encode(json_like):find("[^%w%+/=]"), "as safe characters only")

-- Text pasted with spaces and line breaks in it.
assert(base64.decode("  Zm9v\nYmFy \r\n") == "foobar", "spaces and line breaks are left out")

-- What isn't base64 is nil, not an error.
for _, text in ipairs({ "Zm9", "Zm9vY", "Zm9v!mFy", "Zg=a", "Z===", "Zm==Zm9v", "=Zm9", "Zm9vYg=" }) do
    assert(base64.decode(text) == nil, text .. " isn't base64")
end

print("base64_test: encoding, decoding and text that isn't base64 passed")
