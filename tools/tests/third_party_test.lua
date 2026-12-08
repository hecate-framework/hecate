local test = require("hecate.test")
local third_party = require("lib.third_party")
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

return require("hecate.core").finalise(T)
