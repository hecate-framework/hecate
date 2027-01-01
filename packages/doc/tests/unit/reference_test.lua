---@diagnostic disable: need-check-nil, undefined-field  -- tests index generated pages that a failing assertion would reveal
-- The reference generator: the nine-section template, the marks of generated pages, links,
-- determinism, the golden pages of the fixture package, and the writer that replaces them.
-- To accept a deliberate change of the output: HECATE_DOC_UPDATE_GOLDEN=1 lua tools/run.lua test doc
local test = require("hecate.test")
local doc = require("hecate.doc")
local reactor = require("hecate.reactor")
local reference = require("hecate.doc.reference")
local reference_site = require("hecate.doc.reference_site")
local json = require("hecate.json")
local core = require("hecate.core")
local T = test.Case("ReferenceTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local fixtures = (debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/unit/")) .. "/fixtures/reference"
local fs = doc.SystemFileSystem()

local function read(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local text = file:read("a")
  file:close()
  return text
end

local export_text = assert(read(fixtures .. "/export.json"))

local function examples(symbol)
  if symbol == "hecate.demo.add" then
    return read(fixtures .. "/root/packages/demo/examples/hecate.demo.add.lua"), "packages/demo/examples/hecate.demo.add.lua"
  end
end

local function generate(inputs, options)
  return reference.generate(inputs or { { name = "demo", export = export_text } }, options or { examples = examples })
end

local SECTIONS = {
  "## Syntax", "## Parameters and return values", "## Errors raised", "## May suspend", "## Examples",
  "## Specifications and standards", "## Compatibility", "## See also",
}

--- Positions of the template sections in a page: they must exist and be in this order.
local function assert_sections_in_order(self, content, path)
  local position = 0
  for _, heading in ipairs(SECTIONS) do
    local found = content:find("\n" .. heading .. "\n", position + 1, true)
    self:assert_not_nil(found, path .. " lacks " .. heading)
    self:assert_true(found > position, path .. ": " .. heading .. " is out of order")
    position = found
  end
end

function T:test_the_complexity_block_is_a_row_and_not_part_of_the_description()
  local entries = json.decode(export_text)
  local found
  for _, entry in ipairs(entries) do
    if entry.name == "hecate.demo" then
      for _, field in ipairs(entry.fields) do
        if field.name == "add" then found = field end
      end
    end
  end
  self:assert_not_nil(found, "the fixture export has hecate.demo.add")
  found.rawdesc = found.rawdesc .. "\nComplexity: time O(n log m), space O(1) amortised\nn number of items\nm number of keys"
  local page = generate({ { name = "demo", export = json.encode(entries) } }).pages["reference/demo/functions/add.md"]
  self:assert_not_nil(page:find("**Complexity**: time `O(n log m)`, space `O(1) amortised`, where `n` is the number of items; "
    .. "`m` is the number of keys.", 1, true), page)
  self:assert_nil(page:find("\nn number of items", 1, true))
  -- Without a block the page has no row.
  self:assert_nil(generate().pages["reference/demo/functions/add.md"]:find("Complexity", 1, true))
end

function T:test_undocumented_bare_fields_are_skipped_without_renaming_the_members_that_are_kept()
  -- Regression: a skipped field used to overwrite the name of the member kept before it (or fail
  -- when it came first), depending on the iteration order of a table: many of them make it certain.
  local entries = json.decode(export_text)
  local module
  for _, entry in ipairs(entries) do
    if entry.name == "hecate.demo" then module = entry end
  end
  self:assert_not_nil(module, "the fixture export has the module hecate.demo")
  for index = 1, 40 do
    module.fields[#module.fields + 1] = { name = "bare_" .. index, type = "setfield", visible = "public", rawdesc = "", view = "any" }
  end
  local pages = generate({ { name = "demo", export = json.encode(entries) } }).pages
  self:assert_not_nil(pages["reference/demo/functions/add.md"])
  for path in pairs(pages) do self:assert_nil(path:find("bare_", 1, true), path) end
  self:assert_nil(pages["reference/demo/index.md"]:find("bare_", 1, true))
end

function T:test_the_fixture_package_renders_to_the_golden_pages()
  local result = generate()
  self:assert_equal(0, #result.problems, table.concat(result.problems, "\n"))
  local update = os.getenv("HECATE_DOC_UPDATE_GOLDEN")
  for _, path in ipairs(result.order) do
    if update then fs:write(fixtures .. "/golden/" .. path, result.pages[path]) end
    local expected = read(fixtures .. "/golden/" .. path)
    self:assert_not_nil(expected, "missing golden page " .. path .. "; run with HECATE_DOC_UPDATE_GOLDEN=1")
    self:assert_equal(expected, result.pages[path], path)
  end
  local listed = {}
  for _, entry in ipairs(fs:list(fixtures .. "/golden/reference/demo") or {}) do
    if not entry.is_directory then listed[#listed + 1] = entry.name end
  end
  self:assert_equal(4, #listed, "a golden page that the generator no longer writes must be deleted")
end

function T:test_every_page_is_marked_as_generated_and_has_front_matter()
  local result = generate()
  self:assert_true(#result.order >= 8)
  for _, path in ipairs(result.order) do
    local content = result.pages[path]
    self:assert_true(reference.is_generated(content), path)
    self:assert_true(content:find("Do not edit", 1, true) ~= nil, path)
    local meta, body = doc.front_matter.parse(content, path)
    self:assert_true(meta.generated, path)
    self:assert_true(meta.title ~= nil and meta.title ~= "", path)
    self:assert_true(meta.description ~= nil and meta.description ~= "", path)
    self:assert_true(body:find("^%s*<!%-%- Generated by hecate%.doc") ~= nil, path .. ": the marker comes first")
  end
end

function T:test_function_and_class_pages_follow_the_nine_section_template()
  local result = generate()
  for _, path in ipairs(result.order) do
    local content = result.pages[path]
    self:assert_true(content:find("\n# hecate%.demo") ~= nil, path)
    assert_sections_in_order(self, content, path)
  end
end

function T:test_async_is_shown_in_the_may_suspend_section()
  local pages = generate().pages
  local wait = pages["reference/demo/functions/wait.md"]
  self:assert_true(wait:find("---@async", 1, true) ~= nil, "the syntax block keeps ---@async")
  self:assert_true(wait:find("## May suspend\n\nMay suspend the running coroutine", 1, true) ~= nil)
  self:assert_true(pages["reference/demo/functions/add.md"]:find("## May suspend\n\nDoes not suspend.", 1, true) ~= nil)
  local counter = pages["reference/demo/Counter.md"]
  self:assert_true(counter:find("## May suspend\n\nThese members may suspend", 1, true) ~= nil)
  self:assert_true(counter:find("[`Counter:wait_for`](#wait_for)", 1, true) ~= nil)
  self:assert_true(pages["reference/demo/CounterError.md"]:find("## May suspend\n\nNo member suspends.", 1, true) ~= nil)
end

function T:test_parameter_and_return_descriptions_survive()
  local add = generate().pages["reference/demo/functions/add.md"]
  self:assert_true(add:find("| `a` | `integer` | the first addend |", 1, true) ~= nil)
  self:assert_true(add:find("| `sum` | `integer` | the sum of the addends |", 1, true) ~= nil)
  local wait = generate().pages["reference/demo/functions/wait.md"]
  self:assert_true(wait:find("| `options?` | `{ quiet: boolean }` | behaviour switches |", 1, true) ~= nil,
    "an optional parameter is marked on its name, its type is shown without the `?`")
end

function T:test_raises_since_implements_and_see_paragraphs_feed_their_sections()
  local pages = generate().pages
  local add = pages["reference/demo/functions/add.md"]
  self:assert_true(add:find("## Errors raised\n\nRaises [`hecate.demo.CounterError`](../CounterError.md)", 1, true) ~= nil)
  self:assert_true(add:find("Introduced in hecate 0.2.", 1, true) ~= nil, "a Since paragraph")
  self:assert_true(add:find("- [`hecate.demo.wait`](wait.md)", 1, true) ~= nil, "---@see")
  self:assert_nil(add:find("Since 0.2", 1, true), "the Since paragraph is not repeated in the prose")
  self:assert_true(pages["reference/demo/functions/wait.md"]:find("## Specifications and standards\n\nImplements RFC 2119", 1, true) ~= nil)
  self:assert_true(pages["reference/demo/functions/name.md"]:find("Introduced in hecate 0.x. Lua 5.5.", 1, true) ~= nil)
end

function T:test_examples_come_from_the_tested_files()
  local add = generate().pages["reference/demo/functions/add.md"]
  self:assert_true(add:find("```lua\n-- Adds two integers.", 1, true) ~= nil)
  self:assert_true(add:find("Source: `packages/demo/examples/hecate.demo.add.lua`", 1, true) ~= nil)
  self:assert_true(generate().pages["reference/demo/functions/name.md"]:find("## Examples\n\nNone yet.", 1, true) ~= nil)
end

function T:test_private_members_and_internal_classes_are_left_out()
  local result = generate()
  for _, path in ipairs(result.order) do
    local content = result.pages[path]
    self:assert_nil(content:find("_secret", 1, true), path)
    self:assert_nil(content:find("_hidden", 1, true), path)
  end
  local export = json.decode(export_text)
  export[#export + 1] = { name = "hecate.demo.internal.Hidden", type = "type", fields = {}, defines = {} }
  local with_internal = generate({ { name = "demo", export = export } })
  self:assert_equal(#result.order, #with_internal.order)
end

function T:test_a_documented_definition_wins_over_a_bare_assignment_of_the_same_name()
  -- `wait` is exported twice: an undocumented assignment in init.lua, the definition in waiting.lua.
  local wait = generate().pages["reference/demo/functions/wait.md"]
  self:assert_true(wait:find("Suspends the running coroutine", 1, true) ~= nil)
  self:assert_true(wait:find("---@param seconds number", 1, true) ~= nil)
end

function T:test_output_is_deterministic_and_independent_of_input_form()
  local first = generate()
  local second = generate({ { name = "demo", export = json.decode(export_text) } })
  self:assert_equal(#first.order, #second.order)
  for index, path in ipairs(first.order) do
    self:assert_equal(path, second.order[index])
    self:assert_equal(first.pages[path], second.pages[path], path)
  end
  for _, content in pairs(first.pages) do
    self:assert_nil(content:find("file://", 1, true))
    self:assert_nil(content:find("/home/", 1, true))
    self:assert_nil(content:find("%d%d%d%d%-%d%d%-%d%d"), "no date in generated pages")
  end
end

function T:test_symbols_of_other_packages_are_linked_when_their_export_is_given()
  local other = {
    { name = "hecate.core.CancellationError", type = "type", rawdesc = " Raised on cancellation.",
      fields = {}, defines = { { type = "doc.class" } } },
    { name = "hecate.core", type = "type", rawdesc = " The core.", fields = {}, defines = { { type = "doc.class" } } },
  }
  local pair = generate({ { name = "core", export = other }, { name = "demo", export = export_text } })
  local wait = pair.pages["reference/demo/functions/wait.md"]
  self:assert_true(wait:find("[`hecate.core.CancellationError`](../../core/CancellationError.md)", 1, true) ~= nil)
  local alone = generate().pages["reference/demo/functions/wait.md"]
  self:assert_true(alone:find("`hecate.core.CancellationError`", 1, true) ~= nil)
  self:assert_nil(alone:find("CancellationError.md", 1, true), "no page, no link")
end

function T:test_a_field_of_the_module_page_has_no_anchor_to_link_to()
  local export = {
    { name = "hecate.x", type = "type", rawdesc = " The module.", defines = { { type = "doc.class" } }, fields = {
      { name = "Thing", type = "doc.field", rawdesc = "a thing", extends = { view = "string" } },
      { name = "act", type = "setfield", rawdesc = " Acts.\n\n Raises `hecate.x.Thing` and `hecate.x:other`.",
        extends = { type = "function", args = {}, returns = {}, view = "function hecate.x.act()" } },
    } },
  }
  local act = generate({ { name = "x", export = export } }).pages["reference/x/functions/act.md"]
  self:assert_true(act:find("Raises `hecate.x.Thing`", 1, true) ~= nil)
  self:assert_nil(act:find("index.md#", 1, true))
end

function T:test_package_order_gives_the_module_pages_their_sidebar_order()
  local pair = generate({ { name = "demo", export = export_text }, { name = "other", export = {} } })
  self:assert_true(pair.pages["reference/demo/index.md"]:find("\norder: 10\n", 1, true) ~= nil)
end

function T:test_a_pipe_in_a_type_does_not_break_the_table()
  local export = json.decode(export_text)
  for _, entry in ipairs(export) do
    if entry.name == "hecate.demo" then
      for _, field in ipairs(entry.fields) do
        if field.name == "add" and field.extends and field.extends.args then field.extends.args[1].view = "integer|string" end
      end
    end
  end
  local add = generate({ { name = "demo", export = export } }).pages["reference/demo/functions/add.md"]
  self:assert_true(add:find("| `a` | `integer\\|string` |", 1, true) ~= nil)
end

function T:test_an_unreadable_export_is_a_problem_and_other_packages_are_still_generated()
  local result = generate({ { name = "broken", export = "{ not json" }, { name = "demo", export = export_text } })
  self:assert_equal(1, #result.problems)
  self:assert_true(result.problems[1]:find("broken", 1, true) ~= nil)
  self:assert_true(result.pages["reference/demo/index.md"] ~= nil)
end

function T:test_pages_that_would_clash_on_a_case_insensitive_file_system_are_reported()
  local export = json.decode(export_text)
  local copy = json.decode(export_text)
  for _, entry in ipairs(copy) do
    if entry.name == "hecate.demo.Counter" then
      entry.name = "hecate.demo.counter"
      export[#export + 1] = entry
    end
  end
  local result = generate({ { name = "demo", export = export } })
  self:assert_true(#result.problems >= 1)
  self:assert_true(result.problems[1]:find("same page", 1, true) ~= nil)
end

function T:test_invalid_inputs_raise_an_argument_error()
  ---@type any[]
  local invalid = { "x", { { name = 1, export = {} } }, { { name = "demo" } } }
  for _, inputs in ipairs(invalid) do
    local err = self:assert_error(function() reference.generate(inputs) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError))
  end
end

function T:test_the_writer_replaces_the_pages_of_a_package_and_refuses_a_hand_written_directory()
  local memory = doc.MemoryFileSystem({
    ["en/reference/demo/Stale.md"] = reference.GENERATED:format("demo") .. "\n",
    ["en/reference/demo/functions/old.md"] = reference.GENERATED:format("demo") .. "\n",
    ["en/reference/glossary.md"] = "# Glossary\n",
    ["en/reference/other/Mine.md"] = "# Written by hand\n",
  })
  local result = generate()
  local problems = reference_site.write(memory, "en", result, { "demo", "other" })
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("other", 1, true) ~= nil)
  self:assert_nil(memory:read("en/reference/demo/Stale.md"), "a stale generated page is removed")
  self:assert_nil(memory:read("en/reference/demo/functions/old.md"))
  self:assert_not_nil(memory:read("en/reference/demo/index.md"))
  self:assert_equal("# Glossary\n", memory:read("en/reference/glossary.md"), "hand-written pages are untouched")
  self:assert_equal("# Written by hand\n", memory:read("en/reference/other/Mine.md"))
end

function T:test_a_site_with_the_generated_pages_builds_in_strict_mode_with_a_sidebar_entry_per_page()
  local files = {
    ["site.lua"] = "return { title = 'demo', top_links = { { text = 'Reference', link = 'reference/' } } }",
    ["en/index.md"] = "---\ntitle: Home\n---\n\n# Home\n\nSee the [reference](reference/demo/index.md).\n",
  }
  local result = generate()
  for path, content in pairs(result.pages) do files["en/" .. path] = content end
  local memory = doc.MemoryFileSystem(files)
  local report = doc.build({
    site_configuration = doc.load_site_configuration(memory, "site.lua"), guides_dir = ".", output_dir = "dist", file_system = memory, fail_on_problems = true,
  })
  self:assert_equal(0, #report.problems, table.concat(report.problems, "\n"))
  local page = memory:read("dist/en/reference/demo/Counter/index.html")
  self:assert_not_nil(page)
  -- The links are relative to the page (`en/reference/demo/Counter/`).
  for _, url in ipairs({ "../index.html", "../CounterError/index.html", "../functions/add/index.html",
    "../functions/wait/index.html" }) do
    self:assert_true(page:find('href="' .. url .. '"', 1, true) ~= nil, "sidebar entry " .. url)
  end
  self:assert_true(page:find('id="wait_for"', 1, true) ~= nil, "a member has a stable anchor")
end

-- `SystemFileSystem` suspends: every test of this file runs inside a reactor.
for name, method in pairs(T) do
  if type(name) == "string" and name:find("^test_") and type(method) == "function" then
    T[name] = function(...) return reactor.run(method, ...) end
  end
end

-- Audiences (OQ-144): internal modules and non-public symbols are maintainer documentation.
local function export_with_visibility()
  local export = json.decode(export_text)
  for _, entry in ipairs(export) do
    if entry.name == "hecate.demo.Counter" then
      for _, field in ipairs(entry.fields) do
        if field.name == "_secret" then
          for index, name in ipairs({ "pkg_only", "priv_only", "prot_only" }) do
            local copy = json.decode(json.encode(field))
            copy.name = name
            copy.visible = ({ "package", "private", "protected" })[index]
            entry.fields[#entry.fields + 1] = copy
          end
        end
      end
    end
  end
  export[#export + 1] = { name = "hecate.demo.internal.Hidden", type = "type", fields = {}, rawdesc = " Hidden.",
    defines = { { type = "doc.class", file = "hecate/demo/internal/hidden.lua", visible = "public", rawdesc = " Hidden." } } }
  export[#export + 1] = { name = "hecate.demo.Restricted", type = "type", fields = {}, rawdesc = " Restricted.",
    defines = { { type = "doc.class", file = "hecate/demo/restricted.lua", visible = "package", rawdesc = " Restricted." } } }
  return export
end

function T:test_symbols_that_are_not_public_are_never_listed_as_members()
  local result = generate({ { name = "demo", export = export_with_visibility() } }, { examples = examples })
  for _, path in ipairs(result.order) do
    for _, name in ipairs({ "pkg_only", "priv_only", "prot_only" }) do
      self:assert_nil(result.pages[path]:find(name, 1, true), path .. " lists " .. name)
    end
  end
end

-- No page carries an `audience` key (it is refused by the builder): the audience of a page is the tree it is written into,
-- and `result.audiences` tells which one.
local function has_audience_key(content)
  return content:match("\naudience: ") ~= nil
end

function T:test_by_default_internal_and_non_public_classes_are_not_generated_and_no_page_carries_an_audience_key()
  local plain = generate()
  local result = generate({ { name = "demo", export = export_with_visibility() } }, { examples = examples })
  self:assert_equal(#plain.order, #result.order)
  for _, path in ipairs(result.order) do
    self:assert_false(has_audience_key(result.pages[path]), path)
    self:assert_equal("user", result.audiences[path], path)
  end
end

function T:test_with_internal_the_internal_and_non_public_classes_are_maintainer_pages_of_the_result()
  local result = generate({ { name = "demo", export = export_with_visibility() } }, { examples = examples, internal = true })
  local plain = generate()
  self:assert_equal(#plain.order + 2, #result.order)
  local maintainer, user = {}, 0
  for _, path in ipairs(result.order) do
    self:assert_false(has_audience_key(result.pages[path]), path)
    local audience = result.audiences[path]
    self:assert_not_nil(audience, path)
    if audience == "maintainer" then maintainer[#maintainer + 1] = path else user = user + 1 end
  end
  self:assert_equal("reference/demo/Hidden.md,reference/demo/Restricted.md", table.concat(maintainer, ","))
  self:assert_equal(#plain.order, user)
end

function T:test_split_audiences_make_each_page_link_only_to_pages_of_its_audience()
  local inputs = { { name = "demo", export = export_with_visibility() } }
  local function opts(split) return { examples = examples, internal = true, split_audiences = split } end
  local joined = generate(inputs, opts(false))
  local split = generate(inputs, opts(true))
  self:assert_equal(table.concat(joined.order, ","), table.concat(split.order, ","), "the same pages")
  for _, path in ipairs(joined.order) do self:assert_equal(joined.audiences[path], split.audiences[path], path) end
  -- The module page names the classes of its audience only.
  self:assert_not_nil(joined.pages["reference/demo/index.md"]:find("Hidden", 1, true))
  self:assert_nil(split.pages["reference/demo/index.md"]:find("Hidden", 1, true))
  self:assert_nil(split.pages["reference/demo/index.md"]:find("Restricted", 1, true))
  -- A page of the other audience has no link to the module page, a page of its own has.
  self:assert_nil(split.pages["reference/demo/Hidden.md"]:find("](index.md", 1, true))
  self:assert_not_nil(joined.pages["reference/demo/Hidden.md"]:find("](index.md", 1, true))
  -- No page of one audience links to a page of the other.
  for _, path in ipairs(split.order) do
    for target in split.pages[path]:gmatch("%]%(([^)#]*%.md)") do
      local directory = path:match("^(.*)/[^/]*$")
      local resolved = target:gsub("^%./", "")
      while resolved:find("^%.%./") do
        resolved = resolved:gsub("^%.%./", "")
        directory = directory:match("^(.*)/[^/]*$") or ""
      end
      resolved = directory == "" and resolved or (directory .. "/" .. resolved)
      if split.audiences[resolved] then
        self:assert_equal(split.audiences[path], split.audiences[resolved], path .. " links to " .. resolved)
      end
    end
  end
  -- A name that was removed is refused by the closed list, with what to use instead.
  local err = self:assert_error(function() generate(inputs, { label_audiences = true }) end)
  self:assert_not_nil(tostring(err):find("label_audiences", 1, true), tostring(err))
  self:assert_not_nil(tostring(err):find("was removed", 1, true), tostring(err))
  self:assert_error(function() generate(inputs, { separate_sites = true }) end)
  self:assert_error(function() generate(inputs, { separate_audience_sites = true }) end)
end

-- The module of a package is `hecate.<name>` with the dashes of the name written as underscores (`unicode-data` is
-- `hecate.unicode_data`), except the meta-package `hecate`, whose module is `hecate` itself.
function T:test_the_module_of_a_package_follows_its_name()
  self:assert_equal("hecate.unicode_data", reference.module_name("unicode-data"))
  self:assert_equal("hecate.core", reference.module_name("core"))
  self:assert_equal("hecate", reference.module_name("hecate"))
end

function T:test_a_package_with_a_dash_in_its_name_gets_its_pages()
  local export = {
    { name = "hecate.unicode_data", type = "type", rawdesc = " The tables.", defines = { { type = "doc.class" } }, fields = {
      { name = "format", type = "doc.field", rawdesc = "the layout", extends = { view = "integer" } },
    } },
  }
  local result = generate({ { name = "unicode-data", export = export } })
  self:assert_not_nil(result.pages["reference/unicode-data/index.md"], "the module page")
  self:assert_equal(0, #result.problems, table.concat(result.problems, "\n"))
end

function T:test_the_meta_package_gets_its_pages_and_its_type_names()
  local export = {
    { name = "hecate", type = "type", rawdesc = " The framework surface.", defines = { { type = "doc.class" } }, fields = {
      { name = "routes", type = "setfield", rawdesc = " Creates a route module.",
        extends = { type = "function", args = {}, returns = {}, view = "function hecate.routes()" } },
    } },
    { name = "hecate.Controller", type = "type", rawdesc = " The superclass of controllers.", fields = {},
      defines = { { type = "doc.class" } } },
  }
  local result = generate({ { name = "hecate", export = export } })
  self:assert_not_nil(result.pages["reference/hecate/index.md"], "the module page")
  self:assert_not_nil(result.pages["reference/hecate/Controller.md"], "a type name of the surface")
  self:assert_not_nil(result.pages["reference/hecate/functions/routes.md"])
  self:assert_equal(0, #result.problems, table.concat(result.problems, "\n"))
end

function T:test_every_data_access_package_is_documented_by_default()
  local documented = {}
  for _, name in ipairs(require("hecate.doc.reference_site").DEFAULT_PACKAGES) do documented[name] = true end
  for _, name in ipairs({ "query", "sql", "postgresql", "mysql", "sqlite", "redis", "orm", "migration" }) do
    self:assert_true(documented[name] == true, name .. " has no code reference")
  end
end

return require("hecate.core").finalise(T)
