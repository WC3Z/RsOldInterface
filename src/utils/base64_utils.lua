-- Base64: any bytes as text of 64 safe characters, four for every three bytes, with = padding the
-- last four when the bytes don't divide by three.
local base64 = {}

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local padding = ("="):byte()

-- The value (0-63) of each character's byte.
local values = {}
for index = 1, #alphabet do
    values[alphabet:byte(index)] = index - 1
end

---@param value integer 0-63
---@return string
local function character(value)
    return alphabet:sub(value + 1, value + 1)
end

---@param bytes string
---@return string
function base64.encode(bytes)
    local pieces = {}
    for start = 1, #bytes, 3 do
        local first, second, third = bytes:byte(start, start + 2)
        local group = (first << 16) | ((second or 0) << 8) | (third or 0)
        pieces[#pieces + 1] = character((group >> 18) & 63)
            .. character((group >> 12) & 63)
            .. (second and character((group >> 6) & 63) or "=")
            .. (third and character(group & 63) or "=")
    end
    return table.concat(pieces)
end

-- The bytes the text stands for, or nil when it isn't base64. Spaces and line breaks in it are
-- left out, as text pasted in may have them.
---@param text string
---@return string?
function base64.decode(text)
    text = text:gsub("%s", "")
    if #text % 4 ~= 0 then
        return nil
    end
    local pieces = {}
    for start = 1, #text, 4 do
        local a, b, c, d = text:byte(start, start + 3)
        -- = may only pad the end: the last character, or the last two.
        local padded = 0
        if start + 3 == #text and d == padding then
            padded = c == padding and 2 or 1
        end
        local first, second = values[a], values[b]
        local third = padded == 2 and 0 or values[c]
        local fourth = padded > 0 and 0 or values[d]
        if first == nil or second == nil or third == nil or fourth == nil then
            return nil
        end
        local group = (first << 18) | (second << 12) | (third << 6) | fourth
        local three_bytes = string.char((group >> 16) & 255, (group >> 8) & 255, group & 255)
        pieces[#pieces + 1] = three_bytes:sub(1, 3 - padded)
    end
    return table.concat(pieces)
end

return base64
