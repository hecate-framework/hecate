local test = require("harness.test")
local translations = require("lib.translations")
local T = test.Case("TranslationsTest")

function T:test_reads_the_stamp_from_the_front_matter()
  local text = "---\ndescription: x\nsource_revision: abc123\n---\n# T\n"
  self:assert_equal("abc123", translations.source_revision(text))
end

function T:test_a_page_without_front_matter_has_no_stamp()
  self:assert_nil(translations.source_revision("# T\nsource_revision: abc\n"))
end

function T:test_status_follows_the_stamp_and_the_history()
  self:assert_equal("unstamped", translations.status(nil, function() return false end))
  self:assert_equal("unknown", translations.status("a", function() return nil end))
  self:assert_equal("stale", translations.status("a", function() return true end))
  self:assert_equal("ok", translations.status("a", function() return false end))
end

return T
