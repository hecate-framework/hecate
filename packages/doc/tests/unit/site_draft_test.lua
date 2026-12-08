---@diagnostic disable: need-check-nil  -- tests read files they have just built; a nil fails the assertion that follows
local test = require("hecate.test")
local doc = require("hecate.doc")
local T = test.Case("SiteDraftTest")

local function page(title, body, extra)
  return ("---\ntitle: %s\n%s---\n%s\n"):format(title, extra or "", body or "text")
end

local function build(files)
  local prefixed = {}
  for path, data in pairs(files) do prefixed["c/" .. path] = data end
  local fs = doc.MemoryFileSystem(prefixed)
  local report = doc.build({
    site_configuration = {
      title = "hecate",
      locales = { { code = "en", label = "English", lang = "en" }, { code = "fr", label = "Français", lang = "fr" } },
      site_origin = "https://x.test",
      generate_llms_txt = true,
    },
    guides_dir = "c",
    output_dir = "o",
    file_system = fs,
  })
  return fs, report
end

function T:test_a_draft_page_is_in_no_output()
  local fs, report = build({
    ["en/index.md"] = page("Home", "welcome [secret](wip.md)"),
    ["en/wip.md"] = page("Work in progress", "unpublishedmarker", "draft: true\n"),
    ["en/ok.md"] = page("Published", "text", "draft: false\n"),
  })
  self:assert_nil(fs:read("o/en/wip/index.html"))
  self:assert_equal(2, report.locales.en.pages)
  self:assert_true(fs:read("o/en/ok/index.html") ~= nil)
  self:assert_nil(fs:read("o/en/index.html"):find("Work in progress", 1, true), "not in the navigation")
  self:assert_nil(fs:read("o/sitemap.xml"):find("/wip/", 1, true))
  self:assert_nil(fs:read("o/llms.txt"):find("Work in progress", 1, true))
  self:assert_nil(fs:read("o/llms-full.txt"):find("unpublishedmarker", 1, true))
  self:assert_nil(fs:read("o/assets/search-en.js"):find("unpublishedmarker", 1, true), "not in the search index")
end

function T:test_a_link_to_a_draft_page_is_a_problem()
  local _, report = build({
    ["en/index.md"] = page("Home", "[x](wip.md)"),
    ["en/wip.md"] = page("Wip", "x", "draft: true\n"),
  })
  local found = false
  for _, problem in ipairs(report.problems) do
    if tostring(problem):find("wip", 1, true) then found = true end
  end
  self:assert_true(found)
end

function T:test_a_draft_of_the_default_locale_hides_the_page_in_every_locale()
  local fs = build({
    ["en/index.md"] = page("Home"),
    ["en/wip.md"] = page("Wip", "x", "draft: true\n"),
    ["fr/wip.md"] = page("Brouillon", "x"),
  })
  self:assert_nil(fs:read("o/fr/wip/index.html"))
end

function T:test_a_draft_of_another_locale_falls_back_to_the_default_page()
  local fs = build({
    ["en/index.md"] = page("Home"),
    ["en/a.md"] = page("Alpha", "english"),
    ["fr/a.md"] = page("Brouillon", "french", "draft: true\n"),
  })
  local html = fs:read("o/fr/a/index.html")
  self:assert_true(html ~= nil)
  self:assert_true(html:find("english", 1, true) ~= nil)
  self:assert_nil(html:find("french", 1, true))
end

return T
