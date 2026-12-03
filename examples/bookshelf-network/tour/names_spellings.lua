-- Two spellings of one author name: they look the same and are not equal. Run
-- it from the project directory: `hecate run tour/names_spellings.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

--- The code points of a text, written as `U+XXXX`.
local function points(text)
  local list = {}
  for _, point in utf8.codes(text) do list[#list + 1] = ("U+%04X"):format(point) end
  return table.concat(list, " ")
end

-- A librarian types the name with the accented letter on the keyboard; an
-- import from a file system that stores letters and accents apart writes it
-- the other way. Both read "Márquez".
local typed = "M\u{E1}rquez"
local imported = "Ma\u{301}rquez"
print(typed, imported)
-- Prints: Márquez	Márquez
print(points(typed))
-- Prints: U+004D U+00E1 U+0072 U+0071 U+0075 U+0065 U+007A
print(points(imported))
-- Prints: U+004D U+0061 U+0301 U+0072 U+0071 U+0075 U+0065 U+007A

-- Not one byte string, so not equal, not the same key of a table, not the
-- same length.
print(typed == imported, #typed, #imported)
-- Prints: false	8	9

-- A shelf that keys its authors by name holds the same author twice.
local shelf = { [typed] = true, [imported] = true, ["Jane Austen"] = true }
local count = 0
for _ in pairs(shelf) do count = count + 1 end
print(count)
-- Prints: 3
