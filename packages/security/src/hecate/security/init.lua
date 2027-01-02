-- Authentication, authorisation, token verification and password hashing (ADR 0039).
global <const> require

--- Authentication and authorisation of the requests of an application, and password hashing.
---@class hecate.security
---@field version string  version of the package
---@field Principal hecate.security.Principal  the identity a request was authenticated as
---@field BearerAuthentication hecate.security.BearerAuthentication  filter: bearer token authentication (RFC 6750)
---@field Authorisation hecate.security.Authorisation  filter: required scopes and a policy
---@field JwtVerifier hecate.security.JwtVerifier  verification of JSON Web Tokens (RFC 7519)
---@field Sessions hecate.security.Sessions  server-side sessions behind a cookie
---@field SessionAuthentication hecate.security.SessionAuthentication  filter: session cookie authentication
---@field MemorySessionStore hecate.security.MemorySessionStore  the sessions of one process
---@field PasswordHashing hecate.security.PasswordHashing  argon2id hashing and verification of passwords
local security = {}

security.version = "0.1.0"

security.Principal = require("hecate.security.principal")
security.BearerAuthentication = require("hecate.security.bearer")
security.Authorisation = require("hecate.security.authorisation")
security.JwtVerifier = require("hecate.security.jwt")
security.Sessions = require("hecate.security.sessions")
security.SessionAuthentication = require("hecate.security.session_authentication")
security.MemorySessionStore = require("hecate.security.session_store")
security.PasswordHashing = require("hecate.security.password")

return security
