-- test-pinned [package...]: runs the tests of the packages (default: every package but `test`) under a pinned earlier
-- build of `hecate.test`, recorded in `tools/pinned-hecate-test` (a commit, until a first release exists). The sources of
-- `packages/test` at that commit are exported to `.hecate/pinned/<commit>/` and put first on the module path of every test
-- file (first on the module path of the process that runs each test file). The same suite also runs under the current checkout
-- (`hecate test`): a disagreement between the two is a finding (docs/architecture/testing.md, "Self-hosting").
local util = require("lib.util")
local pinned = require("lib.pinned")

local PIN_FILE = "tools/pinned-hecate-test"

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("a")
  f:close()
  return text
end

return {
  description = "run the tests under the pinned earlier build of hecate.test (tools/pinned-hecate-test)",
  run = function(ctx)
    local text = read(ctx.root .. "/" .. PIN_FILE)
    if not text then return { ok = false, problems = { PIN_FILE .. " not found" } } end
    local sha, reason = pinned.parse(text)
    if not sha then return { ok = false, problems = { PIN_FILE .. ": " .. reason } } end

    local git = "git -C " .. util.quote(ctx.root)
    local _, found = util.capture(("%s cat-file -e %s^{commit} 2>&1"):format(git, sha))
    if not found then
      -- A shallow clone (the checkout of CI) lacks it: fetch that one commit, not the history.
      local fetched, fetch_ok = util.capture(("%s fetch --no-tags --depth=1 origin %s 2>&1"):format(git, sha))
      _, found = util.capture(("%s cat-file -e %s^{commit} 2>&1"):format(git, sha))
      if not found then
        return { ok = false, problems = { ("the pinned commit %s is not in this clone and `git fetch origin %s` %s: fetch the history (`git fetch --unshallow`)"):format(
          sha, sha:sub(1, 12), fetch_ok and "did not bring it" or ("failed (" .. fetched:gsub("%s+$", "") .. ")")) } }
      end
    end
    local listing, listed = util.capture(("%s ls-tree -r --name-only %s packages/test/src 2>&1"):format(git, sha))
    if not listed then return { ok = false, problems = { "cannot list the pinned sources: " .. listing } } end
    local destination = ctx.root .. "/.hecate/pinned/" .. sha
    for _, name in ipairs(util.list_dir(destination)) do util.remove_tree(destination .. "/" .. name) end
    local count = 0
    for path in listing:gmatch("[^\r\n]+") do
      local content, shown = util.capture(("%s show %s:%s"):format(git, sha, path))
      if not shown then return { ok = false, problems = { ("cannot read %s at %s"):format(path, sha) } } end
      local target = destination .. "/" .. path
      assert(util.mkdir(target:match("^(.*)/[^/]*$")))
      local f = assert(io.open(target, "wb"))
      f:write(content)
      f:close()
      count = count + 1
    end
    if count == 0 then return { ok = false, problems = { "the pinned commit has no packages/test/src" } } end

    local selected = pinned.packages(ctx.args, util.list_dir(ctx.root .. "/packages"))
    io.stderr:write(("test-pinned: hecate.test of %s (%d files) under %d package(s)\n"):format(sha:sub(1, 12), count, #selected))
    -- The pinned build predates `hecate test`: each test file runs in a process of its own through the entry point of
    -- that build (`hecate.test.main.run`), with the pinned sources first on the module path.
    local version = _VERSION:match("%d+%.%d+")
    local path, cpath = { destination .. "/packages/test/src" }, {}
    for _, name in ipairs(util.list_dir(ctx.root .. "/packages")) do path[#path + 1] = ctx.root .. "/packages/" .. name .. "/src" end
    path[#path + 1] = ctx.root .. "/tools"
    for _, tree in ipairs({ "/.hecate/rocks", "/spikes/rocks" }) do
      path[#path + 1] = ctx.root .. tree .. "/share/lua/" .. version
      cpath[#cpath + 1] = ctx.root .. tree .. "/lib/lua/" .. version
    end
    local lua_path, native_path = {}, {}
    for _, directory in ipairs(path) do lua_path[#lua_path + 1] = directory .. "/?.lua;" .. directory .. "/?/init.lua" end
    for _, directory in ipairs(cpath) do native_path[#native_path + 1] = directory .. "/?.so;" .. directory .. "/?.dll" end
    local prefix, native_prefix = table.concat(lua_path, ";") .. ";", table.concat(native_path, ";") .. ";"
    local function code_for(file)
      return ("arg[-1]=arg[-1] or arg[0] package.path=%q..package.path package.cpath=%q..package.cpath os.exit(require('hecate.test.main').run({ %q }))")
        :format(prefix, native_prefix, file)
    end
    local problems, count = {}, 0
    for _, name in ipairs(selected) do
      for _, file in ipairs(util.walk(ctx.root .. "/packages/" .. name .. "/tests", "_test.lua")) do
        count = count + 1
        local out, ok = util.capture(("%s -e %s 2>&1"):format(util.quote(util.interpreter()), util.quote(code_for(file))))
        if not ok then problems[#problems + 1] = file:sub(#ctx.root + 2) .. "\n" .. out end
      end
    end
    io.stderr:write(("test-pinned: %d test files\n"):format(count))
    if #problems > 0 then
      table.insert(problems, 1, "the suite fails under the pinned hecate.test (and passes, or not, under the current one: run `hecate test` to compare)")
    end
    return { ok = #problems == 0, problems = problems }
  end,
}
