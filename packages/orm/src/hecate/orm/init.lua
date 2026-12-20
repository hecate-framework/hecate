-- hecate.orm: data mapper with unit of work, identity map, associations and repositories (ADR 0011).
global <const> require

local metadata = require("hecate.orm.metadata")

--- Object-relational mapping.
---@class hecate.orm
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Entity hecate.orm.Entity  interface of a class that declares its mapping with a class-level `entity()`
---@field Metadata hecate.orm.Metadata
---@field entity fun(declaration: hecate.orm.EntityDeclaration): hecate.orm.EntityDeclaration
---@field of fun(class: table): hecate.orm.Metadata
local M = {
  version = "0.1.0",
  Entity = metadata.Entity,
  Metadata = metadata.Metadata,
  entity = metadata.entity,
  of = metadata.of,
}

return M
