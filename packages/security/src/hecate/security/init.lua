-- Authentication and authorisation (ADR 0039).
global <const> require

--- Authentication and authorisation of the requests of an application.
---@class hecate.security
---@field version string  version of the package
---@field Principal hecate.security.Principal  the identity a request was authenticated as
---@field BearerAuthentication hecate.security.BearerAuthentication  filter: bearer token authentication (RFC 6750)
---@field Authorisation hecate.security.Authorisation  filter: required scopes and a policy
local security = {}

security.version = "0.1.0"

security.Principal = require("hecate.security.principal")
security.BearerAuthentication = require("hecate.security.bearer")
security.Authorisation = require("hecate.security.authorisation")

return security
