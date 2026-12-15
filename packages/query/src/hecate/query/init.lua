-- hecate.query: the dialect-free query builder: immutable expression trees in the vocabulary of the relational algebra.
---@diagnostic disable: assign-type-mismatch  -- classes are constructors exported as their class (as `hecate.core` does)
global <const> require, pairs

local expression = require("hecate.query.expression")
local query_expression = require("hecate.query.query_expression")
local aggregate = require("hecate.query.aggregate")
local statement = require("hecate.query.statement")
local data_type = require("hecate.query.data_type")
local definition = require("hecate.query.definition")
local node = require("hecate.query.node")
local errors = require("hecate.query.errors")
local core = require("hecate.core")

--- The node classes by name, to test a node with `hecate.core.is_instance_of(value, query.nodes.Selection)`; the `kind` of
--- a node says the same (`node.kind == "selection"`). A class called directly does not validate its fields: build nodes with
--- the builders, and use the classes to recognise them. Read-only.
---@class hecate.query.nodes
---@field AddAttribute hecate.query.AddAttribute
---@field Aggregate hecate.query.Aggregate
---@field AlterAttribute hecate.query.AlterAttribute
---@field AlterRelation hecate.query.AlterRelation
---@field Arithmetic hecate.query.Arithmetic
---@field Assignment hecate.query.Assignment
---@field Attribute hecate.query.Attribute
---@field AttributeDefinition hecate.query.AttributeDefinition
---@field Between hecate.query.Between
---@field BinaryType hecate.query.DataType
---@field BooleanType hecate.query.DataType
---@field Check hecate.query.Check
---@field CommonTable hecate.query.CommonTable
---@field Comparison hecate.query.Comparison
---@field Conjunction hecate.query.Conjunction
---@field Constant hecate.query.Constant
---@field CreateIndex hecate.query.CreateIndex
---@field CreateRelation hecate.query.CreateRelation
---@field DateType hecate.query.DataType
---@field DecimalType hecate.query.DecimalType
---@field Default hecate.query.Default
---@field Delete hecate.query.Delete
---@field Difference hecate.query.Difference
---@field Disjunction hecate.query.Disjunction
---@field Distinct hecate.query.Distinct
---@field DropAttribute hecate.query.DropAttribute
---@field DropIndex hecate.query.DropIndex
---@field DropRelation hecate.query.DropRelation
---@field Exists hecate.query.Exists
---@field ForeignKey hecate.query.ForeignKey
---@field Grouping hecate.query.Grouping
---@field Having hecate.query.Having
---@field InList hecate.query.InList
---@field InQuery hecate.query.InQuery
---@field IndexKey hecate.query.IndexKey
---@field Insert hecate.query.Insert
---@field IntegerType hecate.query.IntegerType
---@field Intersection hecate.query.Intersection
---@field IsNull hecate.query.IsNull
---@field Join hecate.query.Join
---@field JsonType hecate.query.DataType
---@field Like hecate.query.Like
---@field Limit hecate.query.Limit
---@field Negation hecate.query.Negation
---@field Null hecate.query.Null
---@field Offset hecate.query.Offset
---@field OrderKey hecate.query.OrderKey
---@field Ordering hecate.query.Ordering
---@field Parameter hecate.query.Parameter
---@field PrimaryKey hecate.query.PrimaryKey
---@field Projection hecate.query.Projection
---@field Raw hecate.query.Raw
---@field RawDefinition hecate.query.RawDefinition
---@field Relation hecate.query.Relation
---@field Rename hecate.query.Rename
---@field RenameAttribute hecate.query.RenameAttribute
---@field RenameRelation hecate.query.RenameRelation
---@field RenamedQuery hecate.query.RenamedQuery
---@field ScalarQuery hecate.query.ScalarQuery
---@field Selection hecate.query.Selection
---@field TextType hecate.query.DataType
---@field TimeType hecate.query.DataType
---@field TimestampType hecate.query.TimestampType
---@field Tuple hecate.query.Tuple
---@field Union hecate.query.Union
---@field Unique hecate.query.Unique
---@field Update hecate.query.Update
---@field UuidType hecate.query.DataType
---@field VarcharType hecate.query.VarcharType
---@field With hecate.query.With
local NodeClasses = core.value_class("NodeClasses")
---@param classes table<string, table>
function NodeClasses:init(classes)
  for name, class in pairs(classes) do self[name] = class end
end
core.finalise(NodeClasses)
local nodes = NodeClasses(node.classes)

--- The query builder: a relation, the operators of the relational algebra (selection, projection, rename, join, union,
--- intersection, difference, grouping, ordering, limit, offset, distinct), aggregates, sub-queries, common table
--- expressions, expressions, the data manipulation statements (`insert`, `update`, `delete`, `returning`) and the database-schema definition API (`create_relation`, `alter_relation`, `create_index`, ..., the portable `types`), as immutable values that know no dialect and no data source. The translators to a
--- dialect live in `hecate.sql`.
---@class hecate.query
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field null hecate.query.Expression  the NULL of the database; it is projected, never compared (use `is_null`)
---@field nodes hecate.query.nodes  the node classes by name (`nodes.Selection`, `nodes.Join`, `nodes.Insert`, ...), read-only
---@field Node hecate.query.Node  base class of every node of a tree
---@field NodeList hecate.query.NodeList  the immutable list a node holds
---@field Expression hecate.query.Expression  a node that denotes a value
---@field QueryExpression hecate.query.QueryExpression  a node that denotes a relation
---@field Relation hecate.query.Relation  a named relation
---@field CommonTable hecate.query.CommonTable  the definition of a common table expression
---@field Statement hecate.query.Statement  base class of `insert`, `update` and `delete` (nodes that are not queries)
---@field Definition hecate.query.Definition  base class of the database-schema definitions (`create_relation`, ...): statements that are not queries
---@field DataType hecate.query.DataType  base class of the portable data types
---@field types hecate.query.types  the portable data types: `query.types.integer`, `query.types.varchar(n)`, ...
---@field default hecate.query.Default  the marker of SQL `DEFAULT`, accepted by `values` and the assignments of an update only
---@field InvalidExpressionError hecate.query.InvalidExpressionError  an operand or an argument that cannot take part in an expression
---@field InvalidNameError hecate.query.InvalidNameError  a relation, attribute or alias name that is refused
---@field UnsupportedNodeError hecate.query.UnsupportedNodeError  a visitor without a handler for a node kind
local query = {}
query.version = "0.1.0rc8"

query.nodes = nodes
query.Node = node.Node
query.NodeList = node.NodeList
query.Expression = expression.Expression
query.QueryExpression = query_expression.QueryExpression
query.Relation = query_expression.Relation
query.CommonTable = query_expression.CommonTable
query.Statement = statement.Statement
query.Definition = definition.Definition
query.DataType = data_type.DataType
query.types = data_type.public.types
query.InvalidExpressionError = errors.InvalidExpressionError
query.InvalidNameError = errors.InvalidNameError
query.UnsupportedNodeError = errors.UnsupportedNodeError

query.null = expression.public.null
query.parameter = expression.public.parameter
query.conjunction = expression.public.conjunction
query.disjunction = expression.public.disjunction
query.negation = expression.public.negation
query.raw = expression.public.raw
query.relation = query_expression.public.relation
query.scalar = query_expression.public.scalar
query.exists = query_expression.public.exists
query.common_table = query_expression.public.common_table
query.with = query_expression.public.with
query.insert = statement.public.insert
query.update = statement.public.update
query.delete = statement.public.delete
query.default = statement.public.default
query.attribute_definition = definition.public.attribute_definition
query.primary_key = definition.public.primary_key
query.unique = definition.public.unique
query.foreign_key = definition.public.foreign_key
query.check = definition.public.check
query.create_relation = definition.public.create_relation
query.drop_relation = definition.public.drop_relation
query.rename_relation = definition.public.rename_relation
query.alter_relation = definition.public.alter_relation
query.add_attribute = definition.public.add_attribute
query.drop_attribute = definition.public.drop_attribute
query.rename_attribute = definition.public.rename_attribute
query.alter_attribute = definition.public.alter_attribute
query.create_index = definition.public.create_index
query.drop_index = definition.public.drop_index
query.raw_definition = definition.public.raw_definition
query.count = aggregate.public.count
query.count_distinct = aggregate.public.count_distinct
query.sum = aggregate.public.sum
query.average = aggregate.public.average
query.minimum = aggregate.public.minimum
query.maximum = aggregate.public.maximum

return query
