-- The records of the security events (OWASP ASVS V16), through the default logger, which the application sets. A record
-- holds a reason, the method and the path of the request, and the subject when known; never a credential.
global <const> require

local log = require("hecate.log")

local audit = {}

--- Logs one event, with the code `hecate.security.<event>`.
---
--- Complexity: time O(1), space O(1), besides the sinks
---@param severity "informational"|"warning"
---@param event "authentication_refused"|"authorisation_refused"|"request_refused"|"session_started"
---@param request hecate.http.Request
---@param reason? string
---@param subject? string
function audit.record(severity, event, request, reason, subject)
  local logger = log.default()
  logger:log(severity, "security: " .. event:gsub("_", " "), {
    code = "hecate.security." .. event, reason = reason, method = request.method, path = request.path, subject = subject,
  })
end

return audit
