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
local evaluator_interface = require("hecate.query.evaluator_interface")
local plan_value = require("hecate.query.plan_value")
local errors = require("hecate.query.errors")
local core = require("hecate.core")

--- The node classes by name, to test a node with `hecate.core.is_instance_of(value, query.nodes.Selection)`; the `kind` of
--- a node says the same (`node.kind == "selection"`). A class called directly does not validate its fields: build nodes with
--- the builders, and use the classes to recognise them. Read-only.
---@class hecate.query.nodes
---@field AddAttribute hecate.query.AddAttribute
---@field AddConstraint hecate.query.AddConstraint
---@field Aggregate hecate.query.Aggregate
---@field AlterAttribute hecate.query.AlterAttribute
---@field AlterRelation hecate.query.AlterRelation
---@field ArrayType hecate.query.ArrayType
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
---@field DropConstraint hecate.query.DropConstraint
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
---@field Relation hecate.query.Relation  the node behind a relation namespace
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
--- Copies the node classes into a read-only table.
--- Complexity: time O(n), space O(n)
--- n number of node classes
---@param classes table<string, table>
function NodeClasses:init(classes)
  for name, class in pairs(classes) do self[name] = class end
end
core.finalise(NodeClasses)
local nodes = NodeClasses(node.classes)

--- The query builder: a relation (`relation` gives its attribute namespace, `from` the query over it), the operators of the
--- relational algebra (selection, projection, rename, join, union, intersection, difference, grouping, ordering, limit, offset,
--- distinct), aggregates, sub-queries, common table expressions, expressions, the data manipulation statements (`insert`,
--- `update`, `delete`, `returning`) and the database-schema definition API (`query.definition`: `create_relation`,
--- `alter_relation`, `create_index`, ..., the portable `types`), as immutable values that know no dialect and no data source.
--- The translators to a dialect live in `hecate.sql`.
---@class hecate.query
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field null hecate.query.Expression  the NULL of the database; it is projected, never compared (use `is_null`)
---@field nodes hecate.query.nodes  the node classes by name (`nodes.Selection`, `nodes.Join`, `nodes.Insert`, ...), read-only
---@field Node hecate.query.Node  base class of every node of a tree
---@field NodeList hecate.query.NodeList  the immutable list a node holds
---@field Expression hecate.query.Expression  a node that denotes a value
---@field TypedValue hecate.query.TypedValue  interface of a value object that a literal position accepts (a date, a decimal, an array)
---@field QueryExpression hecate.query.QueryExpression  a node that denotes a relation
---@field CommonTable hecate.query.CommonTable  the definition of a common table expression
---@field Statement hecate.query.Statement  base class of `insert`, `update` and `delete` (nodes that are not queries)
---@field DefinitionStatement hecate.query.DefinitionStatement  base class of the database-schema definitions (`create_relation`, ...): statements that are not queries
---@field DataType hecate.query.DataType  base class of the portable data types
---@field definition hecate.query.definition  the database-schema definition builders: `definition.create_relation`, `definition.types`, ...
---@field default hecate.query.Default  the marker of SQL `DEFAULT`, accepted by `values` and the assignments of an update only
---@field InvalidExpressionError hecate.query.InvalidExpressionError  an operand or an argument that cannot take part in an expression
---@field InvalidNameError hecate.query.InvalidNameError  a relation, attribute or alias name that is refused, or an unknown attribute of a closed namespace
---@field QueryStateError hecate.query.QueryStateError  a builder called on a statement in a state that does not allow it (a `core.StateError`)
---@field UnsupportedNodeError hecate.query.UnsupportedNodeError  a visitor or an evaluator without a handler for a node kind
---@field Evaluator hecate.query.Evaluator  the interface of what turns a tree into a plan (`name`, `capabilities`, `supports`, `compile`; ADR 0036)
---@field Plan hecate.query.Plan  the immutable result of `compile`: the bound `parameters` and the `evaluator` name; implementations subclass it
---@field features hecate.query.CapabilityValues  the optional features of node kinds an evaluator may refuse, by kind: `supports(kind, feature)`
---@field required_capabilities hecate.query.NodeList  the keys that every `capabilities()` must have: `collation`, `like_case_sensitive`, `integer_overflow`
---@field capability_values hecate.query.CapabilityValues  the valid values of each required capability key
local query = {}
query.version = "0.2.0rc1"

query.nodes = nodes
query.Node = node.Node
query.NodeList = node.NodeList
query.Expression = expression.Expression
query.TypedValue = expression.TypedValue
query.QueryExpression = query_expression.QueryExpression
query.CommonTable = query_expression.CommonTable
query.Statement = statement.Statement
query.DefinitionStatement = definition.DefinitionStatement
query.DataType = data_type.DataType
query.definition = definition.public
query.InvalidExpressionError = errors.InvalidExpressionError
query.InvalidNameError = errors.InvalidNameError
query.QueryStateError = errors.QueryStateError
query.UnsupportedNodeError = errors.UnsupportedNodeError
query.Evaluator = evaluator_interface.Evaluator
query.Plan = plan_value.Plan
query.required_capabilities = evaluator_interface.required_capabilities
query.capability_values = evaluator_interface.capability_values
query.features = evaluator_interface.features

query.null = expression.public.null
query.parameter = expression.public.parameter
query.conjunction = expression.public.conjunction
query.disjunction = expression.public.disjunction
query.raw = expression.public.raw
query.relation = query_expression.public.relation
query.from = query_expression.public.from
query.common_table = query_expression.public.common_table
query.with = query_expression.public.with
query.insert = statement.public.insert
query.update = statement.public.update
query.delete = statement.public.delete
query.default = statement.public.default
query.count = aggregate.public.count
query.count_distinct = aggregate.public.count_distinct
query.sum = aggregate.public.sum
query.average = aggregate.public.average
query.minimum = aggregate.public.minimum
query.maximum = aggregate.public.maximum

return query
