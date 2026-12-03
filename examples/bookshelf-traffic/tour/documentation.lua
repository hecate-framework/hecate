-- Builds the two documentation sites of this project, as `hecate doc build`
-- does, into a temporary directory. Run it from the project directory:
-- `hecate run tour/documentation.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local doc = require("hecate.doc")
local reactor = require("hecate.reactor")
local uv = require("luv")

-- The project directory: where this script lives, one level up.
local here = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

reactor.run(function()
  local files = doc.SystemFileSystem()
  local output = assert(uv.fs_mkdtemp(uv.os_tmpdir():gsub("\\", "/") .. "/bookshelf-docs-XXXXXX"))
  local report = doc.generate_project_documentation({
    project_dir = here,
    audiences = { "user", "maintainer" },
    output_dir = output,
    fail_on_problems = true,
  })
  print(#report.problems, #report.sites)
  -- Prints: 0	2

  -- One site per audience, each with its own pages.
  local pages = {}
  local function walk(directory, relative)
    for _, entry in ipairs(files:list(directory) or {}) do
      local path = relative .. "/" .. entry.name
      if entry.is_directory then
        walk(directory .. "/" .. entry.name, path)
      elseif entry.name == "index.html" and path:find("^/%a+/en/") then
        pages[#pages + 1] = path:sub(2)
      end
    end
  end
  walk(output, "")
  table.sort(pages)
  for _, page in ipairs(pages) do print(page) end
  -- Prints: maintainer/en/architecture/index.html
  -- maintainer/en/index.html
  -- user/en/guide/cover-images/index.html
  -- user/en/index.html
  files:remove_tree(output)
end)
