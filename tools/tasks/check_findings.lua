-- check-findings: what the security tools reported (automation.md, "Security findings"). The reports are SARIF files named
-- `<tool>.<package>.sarif` (`cargo-deny.net.sarif`).
--   check-findings <head> --base <base>   fails on the errors of <head> that <base> does not have (a pull request)
--   check-findings <head> --publish <out> writes one `<tool>.sarif` per tool for code scanning and prints no finding (main)
--   check-findings --alerts <file>        fails while a serious alert of code scanning is open (a release); prints a count
local util = require("lib.util")
local findings = require("lib.findings")

local USAGE = "usage: check-findings <reports> (--base <reports> | --publish <directory>) | check-findings --alerts <file>"

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function alerts(path)
  local pages = util.decode_json(read(path) or "")
  local count = pages and findings.serious(pages)
  if not count then return { ok = false, problems = { path .. " is not a list of alerts: code scanning was not read" } } end
  if count == 0 then return { ok = true, problems = {} } end
  return { ok = false, problems = { ("%d serious alert(s) open in code scanning: no release until they are closed"):format(count) } }
end

return {
  description = "findings of the security tools: fail on the new ones, or prepare them for code scanning",
  run = function(ctx)
    if ctx.args[1] == "--alerts" and ctx.args[2] and not ctx.args[3] then return alerts(ctx.args[2]) end
    local head, mode, other = ctx.args[1], ctx.args[2], ctx.args[3]
    if not other or (mode ~= "--base" and mode ~= "--publish") or ctx.args[4] then
      return { ok = false, problems = { USAGE } }
    end
    local names = {}
    for _, name in ipairs(util.list_dir(head)) do
      if name:match("^[%w-]+%.[%w_-]+%.sarif$") then names[#names + 1] = name end
    end
    table.sort(names)
    if #names == 0 then return { ok = false, problems = { "no report in " .. head .. ": did the tools run?" } } end

    local problems, tools, order = {}, {}, {}
    for _, name in ipairs(names) do
      local tool, package = name:match("^([%w-]+)%.([%w_-]+)%.sarif$")
      local sarif, problem = findings.parse(read(head .. "/" .. name) or "")
      if not sarif then
        problems[#problems + 1] = ("%s is not a report (%s): the tool did not run"):format(name, problem)
      elseif mode == "--publish" then
        if not tools[tool] then
          tools[tool], order[#order + 1] = {}, tool
        end
        table.insert(tools[tool], { lockfile = "packages/" .. package .. "/native/Cargo.lock", sarif = sarif })
      else
        local base
        local text = read(other .. "/" .. name)
        if text then
          base, problem = findings.parse(text)
          if not base then problems[#problems + 1] = ("%s of the base is not a report (%s)"):format(name, problem) end
        end
        if not text or base then
          for _, line in ipairs(findings.introduced(base, sarif)) do
            problems[#problems + 1] = ("%s (%s): %s"):format(tool, package, line)
          end
        end
      end
    end

    if mode == "--publish" then
      util.mkdir(other)
      for _, tool in ipairs(order) do
        local f = assert(io.open(other .. "/" .. tool .. ".sarif", "wb"))
        f:write(findings.encode(findings.merge(tools[tool])))
        f:close()
      end
    end
    return { ok = #problems == 0, problems = problems }
  end,
}
