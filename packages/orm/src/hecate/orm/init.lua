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
--- Validates a declaration of an entity and returns it as written.
--- Complexity: time O(a + s), space O(a + s)
--- a number of declared attribute names (attributes, key, generated, foreign keys)
--- s number of associations
---@field entity fun(declaration: hecate.orm.EntityDeclaration): hecate.orm.EntityDeclaration
--- The metadata of an entity class, built at first use and cached. The bound is that of the first call for a class; later calls are O(1).
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes
--- s number of associations
---@field of fun(class: table): hecate.orm.Metadata
--- Attribute references for queries. The bound is that of the first call for a class; later calls are O(1).
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes
--- s number of associations
---@field relation fun(class: table): hecate.query.RelationNamespace
local M = {
  version = "0.2.0rc1",
  Entity = metadata.Entity,
  Metadata = metadata.Metadata,
  UnitOfWork = unit_of_work.UnitOfWork,
  Repository = repository.Repository,
  entity = metadata.entity,
  of = metadata.of,
  relation = metadata.relation,
}

return M
