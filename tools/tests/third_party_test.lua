local test = require("hecate.test")
local third_party = require("lib.third_party")
local translations = require("lib.translations")
local T = test.Case("ThirdPartyTest")

function T:test_external_rocks_leave_out_lua_and_our_rocks()
  local rocks = third_party.parse_external_rocks('package = "x"\ndependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-core",\n  "luafilesystem >= 1.8",\n}\n')
  self:assert_equal(1, #rocks)
  self:assert_equal("luafilesystem", rocks[1].name)
  self:assert_equal(">= 1.8", rocks[1].constraint)
end

function T:test_rust_page_rows()
  local crates = third_party.parse_rust_page(table.concat({
    "| Crate | Version | Declared licence | Relied on | Texts | Notes |",
    "|---|---|---|---|---|---|",
    "| `bstr` | 1.13.1 | MIT OR Apache-2.0 | MIT | [1](#licence-text-1) |  |",
    "| `memchr` | 2.8.3 | Unlicense OR MIT | Unlicense | [13](#a) |  |",
  }, "\n"))
  self:assert_equal(2, #crates)
  self:assert_equal("bstr", crates[1].name)
  self:assert_equal("1.13.1", crates[1].version)
  self:assert_equal("MIT OR Apache-2.0", crates[1].declared)
  self:assert_equal("Unlicense", crates[2].relied)
end

local NOTICES = table.concat({
  "THIRD-PARTY NOTICES", "====", "",
  "1. Fonts", "--------", "",
  "Location: packages/doc/fonts/ (a, b)", "Licence: SIL Open Font License, Version 1.1 (text next to each font).", "",
  "5. llhttp (parser)", "------------------", "",
  "Location: packages/http/csrc/vendor/ (x;", "Source: https://github.com/nodejs/llhttp, tag v9.",
  "0e8. Licence: MIT, Copyright Fedor Indutny, 2018.", "",
  "6. Not third-party", "------------------", "", "Original work.", "",
}, "\n")

function T:test_notices_keep_the_items_that_state_a_licence()
  local items = third_party.parse_notices(NOTICES)
  self:assert_equal(2, #items)
  self:assert_equal("Fonts", items[1].title)
  self:assert_equal("SIL Open Font License, Version 1.1", items[1].licence)
  self:assert_equal("packages/doc/fonts/", items[1].location)
  self:assert_equal("MIT", items[2].licence)
  self:assert_equal("https://github.com/nodejs/llhttp", items[2].source)
end

function T:test_render_is_deterministic_and_marked()
  local data = {
    rocks = {}, hecate_rocks = 3, libraries = { { name = "yyjson", version = "0.10.0", license = "MIT" } },
    crates = { { module = "hecate-json-encode", crates = { { name = "bstr", version = "1", declared = "MIT", relied = "MIT" } } } },
    notices = { { title = "Fonts", licence = "OFL", location = "a/" } },
  }
  local page = third_party.render(data)
  self:assert_equal(page, third_party.render(data))
  self:assert_true(page:find(third_party.MARKER, 1, true) ~= nil)
  self:assert_true(page:find("| yyjson | 0.10.0 | MIT |", 1, true) ~= nil)
  self:assert_true(page:find("| `bstr` | 1 | MIT | MIT |", 1, true) ~= nil)
  self:assert_true(page:find("none requires a Lua rock", 1, true) ~= nil)
end

local PINS_TEXT = table.concat({
  'local LUV = { url = "https://github.com/luvit/luv", tag = "1.53.0-1", commit = "61e08e7" }',
  'local LFS = { url = "https://github.com/lunarmodules/luafilesystem", tag = "v1_9_0", commit = "a186" }',
}, "\n")

local COMPONENTS = {
  { name = "luv", kind = "library", pin = { url = "https://github.com/luvit/luv", tag = "1.53.0-1" } },
  { name = "luafilesystem", kind = "library", pin = { url = "https://github.com/lunarmodules/luafilesystem", tag = "v1_9_0" } },
  { name = "Fira Sans", kind = "font", family = "fira-sans" },
}

function T:test_pins_are_read_from_a_build_script()
  local pins = third_party.parse_pinned(PINS_TEXT)
  self:assert_equal(2, #pins)
  self:assert_equal("1.53.0-1", pins[1].tag)
  self:assert_equal("https://github.com/lunarmodules/luafilesystem", pins[2].url)
end

function T:test_a_complete_list_has_no_problem()
  self:assert_equal(0, #third_party.check_components(COMPONENTS, third_party.parse_pinned(PINS_TEXT), { "fira-sans-latin-400-normal.woff2" }))
end

function T:test_a_pin_without_a_component_is_a_problem()
  local pins = third_party.parse_pinned(PINS_TEXT .. '\nlocal NEW = { url = "https://github.com/x/new", tag = "v1", commit = "c" }')
  local problems = third_party.check_components(COMPONENTS, pins, {})
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("x/new", 1, true) ~= nil)
end

function T:test_a_bumped_pin_is_a_problem_until_the_list_follows()
  local pins = third_party.parse_pinned((PINS_TEXT:gsub("1%.53%.0%-1", "1.54.0-1")))
  local problems = third_party.check_components(COMPONENTS, pins, {})
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("1.54.0-1", 1, true) ~= nil)
end

function T:test_a_component_whose_pin_was_removed_is_a_problem()
  local pins = third_party.parse_pinned(PINS_TEXT:match("^[^\n]*"))
  local problems = third_party.check_components(COMPONENTS, pins, {})
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("luafilesystem", 1, true) ~= nil)
end

function T:test_a_font_family_without_a_component_is_a_problem()
  local problems = third_party.check_components(COMPONENTS, third_party.parse_pinned(PINS_TEXT), {
    "fira-sans-latin-400-normal.woff2", "fira-sans-latin-600-normal.woff2", "lora-latin-400-normal.woff2", "OFL-lora.txt",
  })
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("lora", 1, true) ~= nil)
end

local function page(heading, count, version, prose)
  return table.concat({
    "---", "order: 8", "---", "", prose, "", "| `outside` | 1 |", "",
    heading, "", count, "", "| Crate | Version |", "|---|---|", "| `comrak` | " .. version .. " |", "", "## End", "",
  }, "\n")
end

local function french(version, stamp)
  local text = page("### Crates de `doc`", "1 crates, compilés.", version, "Texte.")
  return (text:gsub("order: 8", "order: 8\nsource_hash: " .. stamp))
end

function T:test_the_translation_takes_the_new_crate_rows_and_is_stamped()
  local old = page("### Crates of `doc`", "1 crates, compiled.", "1.4.0", "Text.")
  local new = page("### Crates of `doc`", "2 crates, compiled.", "1.5.0", "Text.")
  local out = third_party.sync_translation(french("1.4.0", translations.content_hash(old)), old, new)
  self:assert_true(out:find("| `comrak` | 1.5.0 |", 1, true) ~= nil)
  self:assert_true(out:find("2 crates, compilés.", 1, true) ~= nil)
  self:assert_true(out:find("| `outside` | 1 |", 1, true) ~= nil)
  self:assert_equal(translations.content_hash(new), translations.source_hash(out))
end

function T:test_a_change_of_prose_leaves_the_translation_stale()
  local old = page("### Crates of `doc`", "1 crates, compiled.", "1.4.0", "Text.")
  local new = page("### Crates of `doc`", "1 crates, compiled.", "1.5.0", "Other text.")
  local stamp = translations.content_hash(old)
  local out = third_party.sync_translation(french("1.4.0", stamp), old, new)
  self:assert_true(out:find("| `comrak` | 1.5.0 |", 1, true) ~= nil)
  self:assert_equal(stamp, translations.source_hash(out))
end

function T:test_a_stale_translation_is_not_stamped()
  local old = page("### Crates of `doc`", "1 crates, compiled.", "1.4.0", "Text.")
  local new = page("### Crates of `doc`", "1 crates, compiled.", "1.5.0", "Text.")
  local out = third_party.sync_translation(french("1.4.0", "0000000000000000"), old, new)
  self:assert_equal("0000000000000000", translations.source_hash(out))
end

return require("hecate.core").finalise(T)
