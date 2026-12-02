-- Normalization Form C makes the two spellings one, and the shelf holds each
-- author once. Run it from the project directory:
-- `hecate run tour/names_normalise.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local unicode = require("hecate.unicode")

local typed = "M\u{E1}rquez"
local imported = "Ma\u{301}rquez"

-- The composed form, for both.
print(unicode.nfc(typed) == unicode.nfc(imported), #unicode.nfc(imported))
-- Prints: true	8
print(unicode.is_nfc(typed), unicode.is_nfc(imported))
-- Prints: true	false

-- Normalise once, at the door: what the shelf stores and compares is the
-- composed form.
local shelf = {}
for _, name in ipairs({ typed, imported, "Jane Austen" }) do
  shelf[unicode.nfc(name)] = true
end
local count = 0
for _ in pairs(shelf) do count = count + 1 end
print(count)
-- Prints: 2
