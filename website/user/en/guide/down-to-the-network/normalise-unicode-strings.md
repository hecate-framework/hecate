---
description: Why two author names that look identical are not equal, what code points and UTF-8 bytes are, and how to put text in Normalization Form C or D with hecate.unicode so that it compares, stores and keys correctly.
order: 7
---

# Normalise Unicode strings

*Two author names look exactly the same on screen, and my code says they differ. Why, and what do I do about it?*

The bookshelf stores authors. A librarian types "Márquez", and an import from another system brings "Márquez" too. The
shelf now lists the same author twice, and no `==` finds the duplicate. Nothing is wrong with the eyes of the reader or
with the comparison: the two strings really are different bytes. This page explains why, and the small tool of
`hecate.unicode` that fixes it.

## 1. Text is numbers, and numbers are bytes

A computer stores numbers. To store text, every character gets a number, its **code point**, in the **Unicode**
standard: `A` is U+0041, `é` is U+00E9, `😀` is U+1F600. Files and networks carry bytes, so the code points are written
as bytes in an **encoding**. Hecate uses **UTF-8**: the code points of ASCII take one byte, the others two to four.

```mermaid
flowchart LR
    A["character<br/>é"] --> B["code point<br/>U+00E9"]
    B --> C["UTF-8 bytes<br/>C3 A9"]
```

The thing to remember: a string is bytes, and `==` compares bytes. Two strings are equal only if they hold the same
bytes, whatever they look like.

## 2. The same letter, two spellings

Unicode has a **combining accent**, U+0301, that attaches to the letter before it. So "á" can be written as one code
point, the precomposed letter U+00E1, or as two: the letter `a` followed by the accent U+0301. Both display as "á". The
Unicode Standard (section 3.7) calls them *canonically equivalent*: they are the same text, spelled differently.

Where do the two spellings come from? Different keyboards and input methods produce one or the other. A file system on
macOS writes names in the second form, while one on Linux keeps what it was given. Text copied from a web page, a
spreadsheet or a database arrives in whichever form its author's tool chose. The script below shows the name of the
author in both forms, and what that does:

<!-- example: examples/bookshelf-network/tour/names_spellings.lua -->
```lua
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
```

The first print shows two names that read the same. The next two lines show why they differ: the first has seven code
points, the second eight, because the `a` and its accent are apart. The comparison is `false`, the byte lengths are 8
and 9, and a table keyed by name holds three entries instead of two: "Márquez" twice. A duplicate check, a search, a
unique index and a cache key all fail the same way.

## 3. Normalise: choose one spelling

The **normalization forms** ([UAX #15](https://www.unicode.org/reports/tr15/)) pick one spelling for each class of
equivalent strings. `hecate.unicode` provides the two canonical forms.

```mermaid
flowchart TD
    A["typed<br/>U+00E1"] --> N["unicode.nfc"]
    B["imported<br/>U+0061 U+0301"] --> N
    N --> C["one string<br/>U+00E1"]
```

**Normalization Form C** (NFC) is the *composed* form: a letter and its marks become the precomposed letter when one
exists. It is the form most of the web and most databases use, and the right default for storing and comparing text.
Normalise both sides before you compare, or normalise once, at the door, before you store:

<!-- example: examples/bookshelf-network/tour/names_normalise.lua -->
```lua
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
```

Notice the three prints. After `nfc`, the two names are equal, and the imported one is back to eight bytes. `is_nfc`
tells whether a string is already in the form: the typed name is, the imported one is not. (It normalises and compares,
so it costs as much as `nfc`; call `nfc` directly.) And the shelf, which keys its authors by the normalised name, now
holds two entries: Márquez once.

Normalise **at the boundary** where text enters your program or leaves it for a comparison: the body of a request, a
file name, an import. Do it once, and keep the normalised value; every later `==`, lookup or index then agrees. The form
is stable: normalising a normalised string changes nothing, and a string made only of ASCII is returned as it is,
without a copy.

## 4. The other form, the order of marks, and errors

`unicode.nfd(text)` returns the **decomposed** form: each letter is split into its base and its marks. It is the
mirror of NFC and is rarely the one you store, but some systems (macOS file names) use it, and it is how you take a
letter apart. Marks on one letter come in a **canonical order**, so that the order in which a keyboard produced them
does not matter. Some code points exist only for compatibility with older standards, such as the angstrom sign, and
are replaced by the ordinary letter:

<!-- example: examples/bookshelf-network/tour/names_forms.lua -->
```lua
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
```

Read the prints. The decomposed name has the accent apart, as the imported one had. Two orders of the marks on one `a`
are different strings, and one string once normalised. A Hangul syllable becomes three conjoining letters (`3`), by
arithmetic and without a table, and the angstrom sign U+212B becomes the letter `Å` U+00C5. The last print is an
error: a string that is not well-formed UTF-8 (a stray byte, an overlong form, a surrogate) raises an
`InvalidUtf8Error` whose `context.position` is the 1-based byte of the first byte that is not valid. Here the byte
`\xED` is Latin-1 for `í`: the text came from another encoding. A value that is not a string raises an `ArgumentError`.

A code point that the Unicode version in use does not assign passes through unchanged. Several marks on one letter, the
many scripts with compositions (Latin with several marks, Cyrillic, Greek with tonos, Hangul) all work the same way.

## 5. Which Unicode version, and what is not provided

The tables of `hecate.unicode` come from the rock `hecate-unicode-data`, so the Unicode version is the one of that rock,
not of the framework. `unicode.unicode_version` is the version of the installed tables, for example `"18.0.0"`. To use
a newer one, install a newer `hecate-unicode-data`; nothing else changes:

```sh
luarocks install hecate-unicode-data
```

The Unicode normalization stability policy guarantees that the form of a string made of already assigned characters never
changes. Processes that run on different versions of the data agree on every such string; they differ only on a character
that the newer version assigns, which the older version leaves unchanged. A rolling upgrade needs no coordination, and
nothing you store depends on the version. There is no setting to replace the tables at run time. `hecate-unicode-data`
is released under the Unicode License v3, `hecate-unicode` under the MIT licence.

Not provided: the **compatibility** forms (NFKC and NFKD, which also merge look-alikes such as the ligature `ﬁ` and the
letter pair `fi`), case mapping and case folding, grapheme and word segmentation, and collation (the order in which a
language sorts its names). The decision is recorded in ADR 0032 of the repository. A comparison "without regard to case"
is therefore not a job for `nfc`.

## Going further

- [Validate values with schemas](../make-it-serious/validate-with-schemas.md): where the text of a request enters the
  application, and the rules it can be checked against.
- [Encode and decode JSON](../handle-real-traffic/encode-and-decode-json.md): how text travels in a request or a
  response body as JSON.
- [The transport model](transport-model.md): why bytes, not characters, are what a stream carries.
- Reference: [`hecate.unicode`](../../reference/unicode/index.md).
