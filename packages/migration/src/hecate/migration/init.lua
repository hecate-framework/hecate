-- hecate.migration: versioned, reversible database schema migrations with checksums.
global <const> require

local errors = require("hecate.migration.errors")
local migration = require("hecate.migration.migration")
local migrator = require("hecate.migration.migrator")
local sha256 = require("hecate.migration.sha256")

---@class hecate.migration
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field MigrationError hecate.migration.MigrationError
---@field Migration hecate.migration.Migration
---@field Migrator hecate.migration.Migrator
---@field Context hecate.migration.Context
--- Reads a migration from the text of its file.
--- Complexity: time O(n), space O(n)
--- n bytes of the source
---@field from_source fun(file_name: string, source: string): hecate.migration.Migration
--- SHA-256 as hexadecimal.
--- Complexity: time O(n), space O(n)
--- n bytes of the text
---@field checksum fun(text: string): string
local M = {
  version = "0.2.0rc1",
  MigrationError = errors.MigrationError,
  Migration = migration.Migration,
  from_source = migration.from_source,
  Migrator = migrator.Migrator,
  Context = migrator.Context,
  checksum = sha256.sha256,
}

return M
