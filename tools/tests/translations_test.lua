local test = require("hecate.test")
local translations = require("lib.translations")
local T = test.Case("TranslationsTest")

function T:test_reads_the_stamp_from_the_front_matter()
  local text = "---\ndescription: x\nsource_hash: abc123\n---\n# T\n"
  self:assert_equal("abc123", translations.source_hash(text))
end

function T:test_a_page_without_front_matter_has_no_stamp()
  self:assert_nil(translations.source_hash("# T\nsource_hash: abc\n"))
end

function T:test_the_former_stamp_is_recognised()
  self:assert_true(translations.has_former_stamp("---\ndescription: x\nsource_revision: abc123\n---\n# T\n"))
  self:assert_false(translations.has_former_stamp("---\ndescription: x\nsource_hash: abc123\n---\n# T\n"))
end

function T:test_the_hash_follows_the_content_and_ignores_the_line_ends()
  local a = translations.content_hash("# T\n\ntext\n")
  self:assert_equal(translations.LENGTH, #a)
  self:assert_equal(a, translations.content_hash("# T\r\n\r\ntext\r\n"))
  self:assert_true(a ~= translations.content_hash("# T\n\ntext!\n"))
end

function T:test_status_follows_the_stamp_and_the_content()
  self:assert_equal("unstamped", translations.status(nil, "a"))
  self:assert_equal("stale", translations.status("a", "b"))
  self:assert_equal("ok", translations.status("a", "a"))
end

function T:test_stamping_replaces_the_former_stamp_and_keeps_the_rest()
  local text = "---\ndescription: d\norder: 2\nsource_revision: abc\n---\n# T\n"
  local stamped = translations.stamp(text, "0123")
  self:assert_equal("---\ndescription: d\norder: 2\nsource_hash: 0123\n---\n# T\n", stamped)
  self:assert_equal(stamped, translations.stamp(assert(stamped), "0123"), "stamping twice changes nothing")
  self:assert_equal("---\ndescription: d\nsource_hash: 9\n---\nbody", translations.stamp("---\ndescription: d\nsource_hash: 1\n---\nbody", "9"))
  self:assert_nil(translations.stamp("# no front matter\n", "0123"))
end

return require("hecate.core").finalise(T)
