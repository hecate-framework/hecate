---
description: Every constructor and option of hecate.schema, the JSON Schema 2020-12 keyword each one emits, the supported format values and the violation codes.
order: 2
---

<!-- Hand-written reference page (not generated): keep it in step with packages/schema/README.md and
docs/architecture/schemas-and-contracts.md. -->

# Schema keywords and formats

This page lists everything `hecate.schema` accepts: each constructor, its options, the
[JSON Schema](https://json-schema.org/draft/2020-12) 2020-12 keyword it emits, the values of `format` and the codes of
the [violations](glossary.md#types-and-validation). Read it when you write a schema and want to know whether an option
exists, how it is spelled, what the contract will say about it, or which `code` a client will receive.

It does not teach schemas. For that, read [Validate values with schemas](../guide/make-it-serious/validate-with-schemas.md),
which builds the bookshelf schemas step by step, and [Schemas and contracts](../guide/discover/schemas-and-contracts.md),
which explains why a schema is a value of the program. The signatures are in the generated reference of
[`hecate.schema`](schema/index.md).

Options follow the JSON Schema vocabulary in `snake_case` ([glossary](glossary.md#types-and-validation)). An unknown
option, an option of the wrong type or an inconsistent range (`minimum` above `maximum`) raises
`hecate.core.ArgumentError` at declaration, with the list of accepted options.

## The constructors at a glance

```mermaid
flowchart TD
    S["schema"] --> B["Base types<br/>string, integer, number,<br/>boolean, null, any"]
    S --> K["Constants<br/>literal, enumeration"]
    S --> C["Containers<br/>object, map, array"]
    S --> U["Sum types<br/>union, tagged_union"]
    S --> N["Names and classes<br/>named, of"]
    C --> W["Property wrappers<br/>optional, nullable, default"]
```

Each box is a section below. A schema is built by composing these constructors: an `object` holds schemas, and a
wrapper decorates one property of an object.

## One declaration, one document

This example declares a book and prints the JSON Schema it emits. Read it next to the sections below: `optional`
leaves `year` out of `required`, `enumeration` becomes `enum`, and the options become `minLength`, `maxLength`,
`minimum` and `maxItems`.

<!-- example: packages/schema/examples/hecate.schema.emission.lua -->
```lua
-- One declaration, and the JSON Schema document it emits. Each constructor of
-- the reference maps to a keyword: optional leaves a property out of
-- `required`, `enumeration` becomes `enum`, `array` takes `maxItems`.
local json = require("hecate.json")
local schema = require("hecate.schema")

local book = schema.object({
  title = schema.string({ min_length = 1, max_length = 200 }),
  year = schema.optional(schema.integer({ minimum = 1450 })),
  genre = schema.enumeration({ "novel", "essay" }),
  tags = schema.array(schema.string(), { max_items = 5 }),
})

print(json.encode(book:to_json_schema(), { pretty = true, canonical = true }))
-- Prints: {
--   "$schema": "https://json-schema.org/draft/2020-12/schema",
--   "additionalProperties": false,
--   "properties": {
--     "genre": {
--       "enum": [
--         "novel",
--         "essay"
--       ]
--     },
--     "tags": {
--       "items": {
--         "type": "string"
--       },
--       "maxItems": 5,
--       "type": "array"
--     },
--     "title": {
--       "maxLength": 200,
--       "minLength": 1,
--       "type": "string"
--     },
--     "year": {
--       "minimum": 1450,
--       "type": "integer"
--     }
--   },
--   "required": [
--     "genre",
--     "tags",
--     "title"
--   ],
--   "type": "object"
-- }
```

Notice that `required` lists `genre`, `tags` and `title` and not `year`, that `additionalProperties` is `false` by
default, and that the keys come out in alphabetical order: the encoding is canonical, so the same schema always emits
the same text.

## Base types

- `schema.string(options?)` accepts a Lua string and emits `type: string`.
- `schema.integer(options?)` accepts a Lua integer (`1.0` and `1.5` are refused) and emits `type: integer`.
- `schema.number(options?)` accepts any Lua number and emits `type: number`.
- `schema.boolean()` accepts `true` and `false` and emits `type: boolean`.
- `schema.null()` accepts `json.null` only and emits `type: null`.
- `schema.any()` accepts every value, `json.null` included, and emits `{}` (no constraint).

## String options

| Option | Type | Emits | Violation code |
|---|---|---|---|
| `min_length` | integer | `minLength` | `min_length` |
| `max_length` | integer | `maxLength` | `max_length` |
| `pattern` | Lua pattern | `pattern`, translated to ECMA-262 | `pattern` |
| `format` | one of the formats below | `format` | `format` |
| `logger` | object with `warning(message, fields)` | nothing | none |

- Lengths count UTF-8 characters. A string that is not valid UTF-8 gets the violation `invalid_utf8` when a length is
  declared.
- `pattern` is a Lua pattern, not a regular expression. Anchor it (`^...$`) and declare `max_length`: a Lua pattern
  can backtrack. The emission translates a subset exactly and refuses `%b`, `%f`, the position capture `()` and
  non-ASCII bytes, with an `ArgumentError` at emission. A malformed pattern (`ab%`, `(a`, `[a`) is refused at
  declaration.
- `logger` receives, at declaration, a warning for a pattern that cannot be emitted. Without it, the default logger of
  `hecate.log` receives it when that module is loaded.
- `pattern` and `format` are not checked on a string that already has an `invalid_utf8` or `max_length` violation.
  Without `max_length`, a string longer than 65536 bytes is not matched: it gets a `pattern` (or `format`) violation
  with `context.reason = "too_long_for_pattern"`.

## Formats

`format` accepts these values. Any other value is refused at declaration, with the list of accepted formats. The
checks are conservative subsets of the standards.

- `uuid` accepts 8-4-4-4-12 hexadecimal digits with hyphens, in either case (RFC 9562, text form).
- `date` accepts `YYYY-MM-DD`, a real calendar date, leap years included (RFC 3339 `full-date`).
- `date-time` accepts a `date`, `T` or `t`, `hh:mm:ss`, an optional fraction, then `Z`, `z` or `+hh:mm`/`-hh:mm`. A
  second of 60 is accepted (RFC 3339 `date-time`).
- `email` accepts one `@`, a non-empty local part and a dotted domain without empty labels. No whitespace or control
  character is allowed, and the text has at most 254 bytes (RFC 5321, length).
- `ipv4` accepts a dotted quad, each part 0 to 255, with no leading zero (RFC 2673, section 3.2).
- `uri` accepts a scheme followed by `:` and only unreserved, reserved and percent-encoded characters (RFC 3986).

Other formats of JSON Schema (`hostname`, `ipv6`, `time`, `uri-reference`, ...) are not supported.

## Number options

`schema.integer` and `schema.number` take the same options.

| Option | Type | Emits | Violation code |
|---|---|---|---|
| `minimum` | number | `minimum` | `minimum` |
| `maximum` | number | `maximum` | `maximum` |
| `exclusive_minimum` | number | `exclusiveMinimum` | `exclusive_minimum` |
| `exclusive_maximum` | number | `exclusiveMaximum` | `exclusive_maximum` |
| `multiple_of` | whole number greater than 0 | `multipleOf` | `multiple_of` |

`multiple_of` refuses a fractional divisor such as `0.01`: use integers in
[minor units](glossary.md#types-and-validation), or a `string` with a `pattern` for a fixed number of decimals.

## Constants

- `schema.literal(value)` accepts exactly `value`, emits `const` and reports the code `literal`.
- `schema.enumeration({ "a", "b" })` accepts one of the constants, emits `enum` and reports the code `enum`.
- `schema.enumeration(core_enumeration)` accepts the name of one member of a `hecate.core` enumeration, and `build`
  gives the member. It emits `type: string` and `enum`, and reports the code `enum`.

## Objects and maps

- `schema.object(properties, options?)` has the option `additional_properties` (boolean, default `false`). It emits
  `type: object`, `properties`, `required` and `additionalProperties`.
- `schema.map(value, options?)` has the options `min_properties` and `max_properties` (integers). It emits
  `type: object`, `additionalProperties: <value>`, `minProperties` and `maxProperties`.

Every property of an `object` is required unless it is wrapped (next section). An undeclared property is the violation
`additional_properties`; a missing one is `required`. A `map` has string keys that are not declared in advance, all
with the schema `value`. There is no key schema.

### Property wrappers

- `schema.optional(inner)`: the property may be absent. It emits the schema of `inner`, and the property is not in
  `required`.
- `schema.nullable(inner)`: the value may also be `json.null`. It emits `anyOf: [<inner>, { type: null }]`.
- `schema.default(inner, value)`: when the property is absent, `coerce` and `build` (not PATCH) supply a copy of
  `value`. It emits the schema of `inner` with `default`.

## Arrays

`schema.array(item, options?)`:

| Option | Type | Emits | Violation code |
|---|---|---|---|
| `min_items` | integer | `minItems` | `min_items` |
| `max_items` | integer | `maxItems` | `max_items` |
| `unique_items` | boolean | `uniqueItems` | `unique_items` |
| `delimiter` | non-empty string, default `","` | nothing | none |

`delimiter` is how `coerce` splits a text (a query parameter, for example) into items. The JSON Pointers of items are
0-based.

## Sum types

- `schema.union(alternatives)` accepts a value that at least one alternative accepts
  ([sum type](glossary.md#types-and-validation)). It emits `anyOf`.
- `schema.tagged_union(tag, variants)` takes `variants`, a map from a name to an `object` schema, and the property `tag`
  holds the name. It emits `oneOf`, each variant with its tag as `const`.

A `union` refuses at declaration every alternative that accepts null, except `schema.any()`: write
`schema.nullable(schema.union(...))`. Prefer `tagged_union` for objects that differ by a tag: it dispatches on the tag
and costs less.

## Names and classes

- `schema.of(Class)` is the schema of a class that implements `schema.Representable`
  ([class-bound schema](glossary.md#types-and-validation)). It emits a `$ref` to `$defs/<class name>`.
- `schema.named(name, inner)` is an inline schema given a name. It emits a `$ref` to `$defs/<name>`.

Two different bodies under one name in one emission raise `ArgumentError`.

## Keywords that are never emitted

The emission covers `type`, `enum`, `const`, the numeric, string, array and object keywords above, `properties`,
`required`, `additionalProperties`, `items`, `anyOf`, `oneOf`, `default`, `format`, `$defs` and local `$ref`. These
JSON Schema keywords have no constructor: `allOf`, `not`, `if`, `then`, `else`, `contains`, `prefixItems`,
`patternProperties`, `propertyNames`, `dependentSchemas`, `dependentRequired`, `unevaluatedProperties`,
`unevaluatedItems`, `$id`, anchors, `$dynamicRef`, remote `$ref` and the `content` keywords.

A predicate written in Lua (`refine`) is not offered: JSON Schema could not express it, and the emitted contract
would be looser than the check.

## Violation codes

Every [violation](glossary.md#types-and-validation) has a `path` (JSON Pointer, RFC 6901), a `code`, a `message` and
a `context`. The codes are stable. A client reads them in the `errors` of a `422` answer; [Validate values with schemas](../guide/make-it-serious/validate-with-schemas.md)
shows one.

| Code | Context fields | Raised by |
|---|---|---|
| `type` | `expected`, `received` | every kind, for a value of another type |
| `required` | `property` | `object`; `tagged_union` without its tag |
| `additional_properties` | `property` | `object` |
| `minimum`, `maximum` | `minimum`, `maximum` | `integer`, `number` |
| `exclusive_minimum`, `exclusive_maximum` | `exclusive_minimum`, `exclusive_maximum` | `integer`, `number` |
| `multiple_of` | `multiple_of` | `integer`, `number` |
| `min_length`, `max_length` | `min_length`, `max_length` | `string` |
| `invalid_utf8` | none | `string` with a declared length |
| `pattern` | `pattern`, and `reason`, `max_bytes` | `string` |
| `format` | `format`, and `reason`, `max_bytes` | `string` |
| `literal` | `value` | `literal` |
| `enum` | `values` | `enumeration` |
| `min_items`, `max_items` | `min_items`, `max_items` | `array` |
| `unique_items` | `index` | `array` |
| `min_properties`, `max_properties` | `min_properties`, `max_properties` | `map` |
| `union` | `alternatives` | `union` |
| `tagged_union` | `tag`, `values` | `tagged_union`, for an unknown tag |
| `coercion` | `expected` | `coerce`, and `build` with `coerce = true` |
| `depth_limit` | `max_depth` | every container, beyond 1000 levels, or beyond `limits.max_depth` when it is lower |
| `complexity_limit` | `max_steps` | a call that spends more than 1,000,000 steps |
| `too_many_violations` | `max` | a call that keeps 100 violations; it replaces the 101st |

`context.reason` of `pattern` and `format` is `too_long_for_pattern`, or `malformed_pattern` for a `pattern` that Lua
gave up on.

## Going further

- [Validate values with schemas](../guide/make-it-serious/validate-with-schemas.md): how to use these constructors on
  the bookshelf, and what the client reads when a rule is broken.
- [Map domain errors to problem details](../guide/make-it-serious/map-domain-errors-to-problem-details.md): how a
  violation becomes a `422` answer.
- [Schemas and contracts](../guide/discover/schemas-and-contracts.md): why a schema is a runtime value, and the limits
  of the translation to JSON Schema.
- [Error codes](error-codes.md): the error classes, as opposed to the violation codes of this page.
- The generated reference of [`hecate.schema`](schema/index.md): the signature of every function.
