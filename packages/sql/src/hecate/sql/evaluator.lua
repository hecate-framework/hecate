-- The SQL translators as evaluators of the query expression tree (ADR 0036): `sql.evaluator(descriptor)` wraps the translator
-- of a dialect in the `hecate.query.Evaluator` interface, so that a tree is compiled to a `hecate.sql.SqlPlan` (the
-- statements to send and the bound parameters) and the suite `hecate.query.evaluator_conformance` runs against it.
global <const> require, type, ipairs, error

local core = require("hecate.core")
local query = require("hecate.query")
local evaluator_interface = require("hecate.query.evaluator_interface")
local dialect = require("hecate.sql.dialect")

--- What `SqlEvaluator:compile` returns: the statements to send, in order (one, except for an `alter_relation`, which gives one
--- per alteration), as texts with the placeholders of the dialect, and the parameters of the first statement.
--- `plan.parameters` are in the order of the placeholders of the dialect: by number for numbered placeholders (`$1`, `@p1`: the
--- depth-first, left-to-right walk of the tree), in the order of the text for positional ones (`?`).
---@class hecate.sql.SqlPlan : hecate.query.Plan
---@field statements hecate.query.NodeList  the texts to send, in order
---@field dialect string
---@overload fun(fields: { parameters: any[], evaluator: string, statements: string[], dialect: string }): hecate.sql.SqlPlan
local SqlPlan = core.value_class("SqlPlan", query.Plan)
core.finalise(SqlPlan)

--- The evaluator of one dialect, built from the descriptor that a driver reports (`{ dialect, version, capabilities }`).
---@class hecate.sql.SqlEvaluator : hecate.query.Evaluator
---@field descriptor table
---@overload fun(descriptor: table): hecate.sql.SqlEvaluator
local SqlEvaluator = core.class("SqlEvaluator", nil, { implements = { query.Evaluator } })

--- Complexity: time O(1), space O(1)
---@param descriptor { dialect: string, [string]: any }
function SqlEvaluator:init(descriptor)
  self.descriptor = descriptor
  -- Raises `TranslationError` (`unsupported_dialect`) at once for a dialect without translator.
  local translating = dialect.translator_for(descriptor)
  self._name = translating.name
  self._rules = translating  -- only for `writes` and `supports_feature`: it holds no state of a translation
end

--- The dialect name (`"postgresql"`).
--- Complexity: time O(1), space O(1)
---@return string
function SqlEvaluator:name() return self._name end

--- What the dialect leaves to the database: the collation and the case sensitivity of `like` depend on the server and the
--- column, and an integer overflow is the database's.
--- Complexity: time O(1), space O(1)
---@return table<string, any>
function SqlEvaluator:capabilities()
  return { collation = "database", like_case_sensitive = "database", integer_overflow = "database" }
end

--- Whether the dialect writes the node kind (`Translator:writes`), and, with `feature` (`query.features`), whether this dialect on this server
--- writes that feature of it. `supports(kind)` stays true for a kind that the dialect writes in part. The feature answer is the
--- rule that the translation itself applies (`Translator:supports_feature`), so that it and `compile` cannot disagree.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@param kind string
---@param feature? string
---@return boolean
function SqlEvaluator:supports(kind, feature)
  if type(kind) ~= "string" or not self._rules:writes(kind) then return false end
  if feature == nil then return true end
  if type(feature) ~= "string" then return false end
  for _, name in ipairs(query.features[kind] or {}) do
    if name == feature then return self._rules:supports_feature(kind, feature) end
  end
  return false
end

--- Translates `root` (`statement:check()` first). A node kind that the dialect does not write, or a feature that the dialect refuses on this
--- server (`supports(kind, feature)` false), raises `UnsupportedNodeError` with `context.kind` and, for a feature,
--- `context.feature`. `sql.dialect.translate` called directly raises `TranslationError` (`unsupported_feature`) for the same
--- refusal: the evaluator reports it in the vocabulary of the evaluators, before translating.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param root hecate.query.Node
---@param options? table  none yet; accepted for the interface
---@return hecate.sql.SqlPlan
function SqlEvaluator:compile(root, options)
  evaluator_interface.prepare(root)
  evaluator_interface.walk_all(root, function(current)
    if not self._rules:writes(current.kind) then
      error(query.UnsupportedNodeError(("sql.Evaluator: %s does not write the node kind %s"):format(self._name, current.kind),
        { context = { kind = current.kind, evaluator = self._name } }), 0)
    end
    for _, feature in ipairs(evaluator_interface.used_features(current)) do
      if not self._rules:supports_feature(current.kind, feature) then
        error(query.UnsupportedNodeError(("sql.Evaluator: %s does not write the feature %s of the node kind %s"):format(
          self._name, feature, current.kind), { context = { kind = current.kind, feature = feature, evaluator = self._name } }), 0)
      end
    end
  end)
  local statements = dialect.translator_for(self.descriptor):translate(root)
  if #statements == 0 then error(core.StateError("sql.Evaluator: the translation gave no statement"), 0) end
  local texts = {}
  for index, statement in ipairs(statements) do texts[index] = statement.text end
  return SqlPlan({
    parameters = statements[1].parameters, evaluator = self._name, statements = texts, dialect = self._name,
  })
end

core.finalise(SqlEvaluator)

return { SqlEvaluator = SqlEvaluator, SqlPlan = SqlPlan }
