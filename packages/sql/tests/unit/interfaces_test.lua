local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlInterfacesTest")

function T:test_the_interfaces_exist_and_name_the_spec_methods()
  for name, methods in pairs({
    Driver = { "connect", "descriptor" },
    Connection = { "execute", "query", "prepare", "transaction", "close", "descriptor" },
    Statement = { "execute", "query", "close" },
    Transaction = { "commit", "rollback", "savepoint" },
  }) do
    self:assert_true(sql[name] ~= nil, name)
    local cls = core.class("Fake" .. name, nil, { implements = { sql[name] } })
    for _, method in ipairs(methods) do cls[method] = function() end end
    core.finalise(cls)
  end
end

function T:test_a_class_missing_a_method_does_not_conform()
  local cls = core.class("BadDriver", nil, { implements = { sql.Driver } })
  function cls:connect() end
  self:assert_error(function() core.finalise(cls) end)
end

return core.finalise(T)
