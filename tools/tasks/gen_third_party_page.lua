-- gen-third-party-page: the page "Third-party dependencies" of the user documentation site (Reference), from files that already exist
-- (rockspecs, `packages/*/native/LICENSES-rust.md`, `packages/*/csrc/vendor/VENDORED.md`, `THIRD_PARTY_NOTICES`;
-- tools/lib/third_party.lua). Nothing is typed by hand.
-- Usage: gen-third-party-page [--check] [--out path]   (default website/user/en/reference/third-party-dependencies.md)
-- Unlike the code reference, the page is committed, so that its French translation can follow it and so that `--check`
-- (run by CI) fails when it is out of date: run the task without `--check` and commit the result.
local util = require("lib.util")
local generated_page = require("lib.generated_page")
local third_party = require("lib.third_party")
local components = require("lib.third_party_components")

local TASK, OUT = "gen-third-party-page", "website/user/en/reference/third-party-dependencies.md"

local function absolute(root, path)
  if path:find("^/") or path:find("^%a:[/\\]") then return path end
  return root .. "/" .. path
end

-- The French page is translated by hand, but its crate tables are not: they follow the English ones. Called before the
-- English page is written, so that what changed is known.
local function sync_french(root, read, rendered)
  local path = absolute(root, (OUT:gsub("/en/", "/fr/")))
  local french, english = read(path), read(absolute(root, OUT))
  if not french or not english then return end
  local synced = third_party.sync_translation(french, english, rendered)
  if synced == french then return end
  local f = assert(io.open(path, "wb"))
  f:write(synced)
  f:close()
end

return {
  description = "generate the third-party dependencies page of the user site (--check to verify only)",
  run = function(ctx)
    local options, usage = generated_page.arguments(ctx.args, TASK, OUT)
    if not options then return { ok = false, problems = { usage } } end
    local read = generated_page.read
    local data = { rocks = {}, crates = {}, libraries = {}, hecate_rocks = 0 }
    local problems = {}
    for _, name in ipairs(util.list_dir(ctx.root .. "/packages")) do
      local directory = ctx.root .. "/packages/" .. name
      for _, file in ipairs(util.list_dir(directory)) do
        if file:match("%.rockspec$") then
          local text = read(directory .. "/" .. file) or ""
          local parsed = third_party.parse_rockspec(text)
          if parsed then
            data.hecate_rocks = data.hecate_rocks + 1
            for _, rock in ipairs(third_party.parse_external_rocks(text)) do
              rock.package = parsed.name
              data.rocks[#data.rocks + 1] = rock
            end
          end
        end
      end
      local vendored = read(directory .. "/csrc/vendor/VENDORED.md")
      if vendored then
        local library = third_party.parse_vendored(vendored)
        if library then data.libraries[#data.libraries + 1] = library
        else problems[#problems + 1] = ("packages/%s/csrc/vendor/VENDORED.md: no name and version found"):format(name) end
      end
      local rust = read(directory .. "/native/LICENSES-rust.md")
      if rust then
        local crates = third_party.parse_rust_page(rust)
        if #crates == 0 then
          problems[#problems + 1] = ("packages/%s/native/LICENSES-rust.md: no crate found"):format(name)
        else
          data.crates[#data.crates + 1] = { module = rust:match("# Licences of the Rust crates of `([^`]+)`") or name, crates = crates }
        end
      end
    end
    table.sort(data.rocks, function(a, b) return a.name .. a.package < b.name .. b.package end)
    table.sort(data.libraries, function(a, b) return a.name < b.name end)
    table.sort(data.crates, function(a, b) return a.module < b.module end)
    data.components = components
    local font_files = {}
    for _, directory in ipairs({ "packages/doc/src/hecate/doc/theme/assets/fonts", "examples/hello/docs/maintainer/public/fonts" }) do
      for _, file in ipairs(util.list_dir(ctx.root .. "/" .. directory)) do font_files[#font_files + 1] = file end
    end
    for _, p in ipairs(third_party.check_components(components, third_party.parse_pinned(read(ctx.root .. "/tools/tasks/build_cli.lua") or ""), font_files)) do
      problems[#problems + 1] = p
    end
    data.notices = third_party.parse_notices(read(ctx.root .. "/THIRD_PARTY_NOTICES") or "")
    -- The vendored libraries and the Rust crates have their own tables.
    local kept = {}
    for _, notice in ipairs(data.notices) do
      local own = false
      for _, library in ipairs(data.libraries) do
        if notice.title:lower():find(library.name:lower(), 1, true) then own = true end
      end
      if not own then kept[#kept + 1] = notice end
    end
    data.notices = kept
    if #data.notices == 0 then problems[#problems + 1] = "THIRD_PARTY_NOTICES: no item found" end
    local state = "not written"
    if #problems == 0 then
      local page_problems
      local rendered = third_party.render(data)
      if options.out == OUT and not options.check then sync_french(ctx.root, read, rendered) end
      state, page_problems = generated_page.apply(absolute(ctx.root, options.out), options.out, rendered, {
        check = options.check, task = TASK, is_generated = function(content) return content:find(third_party.MARKER, 1, true) ~= nil end,
      })
      for _, p in ipairs(page_problems) do problems[#problems + 1] = p end
    end
    local crates = 0
    for _, module in ipairs(data.crates) do crates = crates + #module.crates end
    return {
      ok = #problems == 0,
      problems = problems,
      data = {
        file = options.out, state = state, rocks = #data.rocks, libraries = #data.libraries, crates = crates,
        notices = #data.notices,
      },
      lines = { ("%s: %d libraries, %d crates, %d other items (%s)"):format(options.out, #data.libraries, crates, #data.notices, state) },
    }
  end,
}
