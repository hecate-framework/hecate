--- Publication order of the rocks of a release: every rock after the Hecate rocks it depends on.
local M = {}

--- Orders packages so that each one comes after its `hecate-*` dependencies (ties broken by name, so the
--- result is deterministic). Dependencies that are not in the list (external rocks) are ignored.
---@param packages { name: string, depends: string[] }[]
---@return string[]? order
---@return string? problem a dependency cycle, naming the rocks involved
function M.order(packages)
  local by_name, remaining = {}, 0
  for _, p in ipairs(packages) do
    by_name[p.name] = p
    remaining = remaining + 1
  end
  local done, order = {}, {}
  while remaining > 0 do
    local ready = {}
    for name, p in pairs(by_name) do
      if not done[name] then
        local ok = true
        for _, dep in ipairs(p.depends) do
          if by_name[dep] and not done[dep] then ok = false break end
        end
        if ok then ready[#ready + 1] = name end
      end
    end
    if #ready == 0 then
      local stuck = {}
      for name in pairs(by_name) do if not done[name] then stuck[#stuck + 1] = name end end
      table.sort(stuck)
      return nil, "dependency cycle between " .. table.concat(stuck, ", ")
    end
    table.sort(ready)
    for _, name in ipairs(ready) do
      done[name] = true
      order[#order + 1] = name
      remaining = remaining - 1
    end
  end
  return order
end

return M
