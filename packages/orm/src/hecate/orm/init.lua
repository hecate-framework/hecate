-- hecate.orm: data mapper with unit of work, identity map, associations and repositories (ADR 0011).
global <const> require

local metadata = require("hecate.orm.metadata")
local repository = require("hecate.orm.repository")
local unit_of_work = require("hecate.orm.unit_of_work")

--- Object-relational mapping.
---@class hecate.orm
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Entity hecate.orm.Entity  interface of a class that declares its mapping with a class-level `entity()`
---@field Metadata hecate.orm.Metadata
---@field UnitOfWork hecate.orm.UnitOfWork
---@field Repository hecate.orm.Repository
---@field entity fun(declaration: hecate.orm.EntityDeclaration): hecate.orm.EntityDeclaration
---@field of fun(class: table): hecate.orm.Metadata
---@field relation fun(class: table): hecate.query.RelationNamespace  attribute references for queries
local M = {
  version = "0.1.0",
  Entity = metadata.Entity,
  Metadata = metadata.Metadata,
  UnitOfWork = unit_of_work.UnitOfWork,
  Repository = repository.Repository,
  entity = metadata.entity,
  of = metadata.of,
  relation = metadata.relation,
}

return M
