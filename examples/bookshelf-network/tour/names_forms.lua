-- The other form, the order of marks and a string that is not UTF-8. Run it
-- from the project directory: `hecate run tour/names_forms.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local unicode = require("hecate.unicode")

--- The code points of a text, written as `U+XXXX`.
local function points(text)
  local list = {}
  for _, point in utf8.codes(text) do list[#list + 1] = ("U+%04X"):format(point) end
  return table.concat(list, " ")
end

-- Normalization Form D is the other choice: letters and marks apart.
print(points(unicode.nfd("M\u{E1}rquez")))
-- Prints: U+004D U+0061 U+0301 U+0072 U+0071 U+0075 U+0065 U+007A

-- Marks on one letter come in a canonical order, whatever the keyboard did.
local one = "a\u{301}\u{323}"
local other = "a\u{323}\u{301}"
print(one == other, unicode.nfc(one) == unicode.nfc(other))
-- Prints: false	true

-- A Hangul syllable splits into its jamo by arithmetic, and the angstrom sign
-- becomes the letter A with a ring.
print(utf8.len(unicode.nfd("\u{AC01}")), points(unicode.nfc("\u{212B}")))
-- Prints: 3	U+00C5

-- A string that is not UTF-8 is refused, with the position of the first
-- wrong byte.
local ok, err = pcall(unicode.nfc, "Garc\xEDa")
---@cast err any
print(ok, err.code, err.context.position)
-- Prints: false	hecate.unicode.InvalidUtf8Error	5
