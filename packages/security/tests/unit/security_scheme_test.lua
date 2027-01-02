local test = require("hecate.test")
local openapi = require("hecate.openapi")
local security = require("hecate.security")
local T = test.Case("SecuritySchemeTest")

function T:test_the_schemes_of_the_package_are_accepted_by_the_document()
  local bearer = security.BearerAuthentication({ verify = function() return nil end })
  local sessions = security.Sessions({ store = security.MemorySessionStore() })
  local document = openapi.build({
    info = { title = "Orders", version = "1.0.0" },
    security_schemes = { bearer = bearer:security_scheme(), session = sessions:security_scheme() },
    routes = {},
  })
  self:assert_equal("http", document.components.securitySchemes.bearer.type)
  self:assert_equal("__Host-session", document.components.securitySchemes.session.name)
end

return T
