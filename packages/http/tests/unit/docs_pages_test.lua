-- The documentation must not drift from the code: the refusal list of the forms page is compared with the real map of
-- `FormError` reasons and statuses.
local test = require("hecate.test")
local form = require("hecate.http.form")
local T = test.Case("DocsPagesTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
-- the repository root: the path of this file is relative when `hecate test` is given a relative path
local root = here:match("^(.*)/packages/http/tests/unit/") or (here:find("^packages/http/tests/unit/") and ".")

local function read(path)
  local file = assert(io.open(root .. "/" .. path, "rb"), "missing " .. path)
  local text = file:read("a")
  file:close()
  return text
end

function T:test_the_forms_page_lists_every_form_error_reason_with_its_real_status()
  local text = read("website/user/en/guide/handle-real-traffic/handle-forms-and-multipart.md")
  local section = text:match("## Limits and refusals(.-)\n## ") or text:match("## Limits and refusals(.*)$")
  self:assert_not_nil(section, "the page has a Limits and refusals section")
  -- The refusals are bullets: "- `reason`, `other_reason`: 400."
  local documented = {}
  for reasons, status in section:gmatch("\n%- ([^\n:]+): (%d+)%.") do
    for reason in reasons:gmatch("`([%w_]+)`") do
      self:assert_nil(documented[reason], "listed twice: " .. reason)
      documented[reason] = tonumber(status)
    end
  end
  for reason, status in pairs(form.REASONS) do
    self:assert_equal(status, documented[reason], "the page and the code disagree on " .. reason)
  end
  for reason in pairs(documented) do
    self:assert_not_nil(form.REASONS[reason], "the page lists a reason the code does not have: " .. reason)
  end
end

function T:test_every_reason_builds_an_error_with_its_status_and_an_unknown_one_is_refused()
  for reason, status in pairs(form.REASONS) do
    local err = form.failure(reason, "x")
    self:assert_equal(status, err.context.status)
    self:assert_equal(reason, err.context.reason)
  end
  self:assert_error(function() form.failure("not_a_reason", "x") end)
end

return require("hecate.core").finalise(T)
