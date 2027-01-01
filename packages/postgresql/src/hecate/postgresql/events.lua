-- What the server says on its own: notifications (`NOTIFY`) and notices, as read-only values.
global <const> require

local core = require("hecate.core")

--- A notification of a channel the session listens to (PostgreSQL documentation, "NOTIFY").
---@class hecate.postgresql.Notification
---@field pid integer  the server process of the session that notified
---@field channel string
---@field payload string  empty when none was given
---@overload fun(pid: integer, channel: string, payload: string): hecate.postgresql.Notification
local Notification = core.value_class("Notification")

--- Complexity: time O(1), space O(1)
---@param pid integer
---@param channel string
---@param payload string
function Notification:init(pid, channel, payload) self.pid, self.channel, self.payload = pid, channel, payload end

--- A notice or warning of the server (`NoticeResponse`), in its safe view: never the DETAIL or the CONTEXT.
---@class hecate.postgresql.Notice
---@field severity? string  `WARNING`, `NOTICE`, `DEBUG`, `INFO` or `LOG`, as the server writes it
---@field sqlstate? string
---@field message string  a data exception names its condition only (OQ-111)
---@field hint? string
---@overload fun(fields: { severity?: string, sqlstate?: string, message: string, hint?: string }): hecate.postgresql.Notice
local Notice = core.value_class("Notice")

--- Complexity: time O(1), space O(1)
---@param fields { severity?: string, sqlstate?: string, message: string, hint?: string }
function Notice:init(fields)
  self.severity, self.sqlstate, self.message, self.hint = fields.severity, fields.sqlstate, fields.message, fields.hint
end

return { Notification = core.finalise(Notification), Notice = core.finalise(Notice) }
