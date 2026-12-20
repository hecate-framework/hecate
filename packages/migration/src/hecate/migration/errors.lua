-- Error classes of hecate.migration (ADR 0018: one hierarchy).
global <const> require

local core = require("hecate.core")

--- A migration is invalid, or cannot be run in the state the database is in. `context.reason` is stable:
--- `invalid_file_name`, `invalid_source`, `invalid_migration`, `duplicate_id`, `checksum_mismatch`,
--- `missing_migration`, `out_of_order`, `irreversible`, `failed`, `unknown_target`. `context.id` names the migration.
--- When a migration itself failed (`failed`), `cause` is the error it raised.
---@class hecate.migration.MigrationError : hecate.core.Error
---@field context { reason?: string, id?: string, name?: string, [string]: any }
local MigrationError = core.error_class("MigrationError", "hecate.migration.MigrationError")

return { MigrationError = MigrationError }
