# Object model (`hecate.core`)

Status: implemented in `hecate.core` (Phase 0 onwards); see [ADR 0007](../adr/0007-object-model.md) (Accepted).

Every Hecate component and every application built on Hecate uses this single object
model. No package may define its own class mechanism.

## Requirements

1. Classes with single inheritance, constructors (`init`) and calls to the
   superclass (`core.superclass(C).init(self, ...)`).
2. **Traits** (Schärli et al.) for horizontal reuse: composition is flat, conflicts
   between traits are errors unless explicitly resolved (exclusion or aliasing).
3. **Interfaces**: named sets of required methods. Conformance is checked when the
   class is finalised, not at call time.
4. Metamethods (`__tostring`, `__eq`, `__lt`, `__le`, `__len`, `__call`, `__close`,
   `__index` fallbacks) are inherited correctly.
5. `__close` support so that resources (connections, transactions, scopes) can be bound
   to Lua 5.4+/5.5 `<close>` variables.
6. Introspection: class name, superclass, traits, interfaces, `is_instance_of`,
   `implements`. Needed by the container, the kernel and the documentation generator.
7. Method lookup cost equal to a plain metatable `__index` table lookup after class
   finalisation (methods are flattened into the class table; no chained lookups on the
   hot path).
8. LuaLS-friendly: the declaration pattern must let LuaLS infer types with
   `---@class Name : Superclass` annotations.

## Declaration spelling

```lua
local core = require "hecate.core"

local Comparable = core.interface("Comparable", { "compare" })

local Timestamped = core.trait("Timestamped", {
  touch = function(self) self.updated_at = os.time() end,
})

---@class Money
local Money = core.class("Money", nil, {
  traits     = { Timestamped },
  implements = { Comparable },
})

function Money:init(amount, currency)
  self.amount, self.currency = amount, currency
end

function Money:compare(other) ... end

core.finalise(Money)        -- conformance and conflict checks; flattening
```

A class-level `__index` is a fallback consulted after the flattened lookup (and inherited).
Members it is known to provide are declared in the class options,
`fallback_provides = { "compare" }`: an explicit list of names that counts as provided for
interface conformance and trait `requires`, is never copied into the class, and is an
error at finalisation when no fallback stands behind it.

An inherited requirement (an interface of a superclass, a trait `requires` met by the
superclass) is satisfied only by a real function on the superclass class table (checked
with `rawget`), never by a fallback, unless the name is declared with `fallback_provides`.

The spelling was settled in ADR 0007 ("Final spelling"): `core.class("Money", Superclass,
options)`, an instance created by calling the class (`Money(...)`, which runs `init`), and
`core.finalise(C)` required before the first instantiation. It is identical across all
packages.

## Visibility

Lua has no access control. Convention:

- Fields and methods prefixed with `_` are private to the class.
- They are annotated `---@private` or `---@protected` for LuaLS.
- The linter is planned to report external access to `_`-prefixed members (no such rule exists yet).

## Value objects and immutability

`core.value_class` produces classes whose instances are frozen after construction
(writes raise an error) and compared structurally by `__eq`. Freezing must not cost
anything on reads.
A subclass of a value class stays a value class: freezing and the structural `__eq`
are inherited, even when the subclass is declared with `core.class`.

## Allocation without `init`

`core.allocate(Class)` returns an empty instance of a finalised class without calling `init`.
Code that fills the attributes from data it has already validated (the schema `build`, the ORM
building entities from rows) uses it instead of `Class(...)`; it is the only function that
creates an instance with `setmetatable` outside `Class(...)`. A `value_class` is refused
(`ArgumentError`): its instances are frozen after `init`; `core.instantiate_value(ValueClass, fields)`
is the counterpart for a `value_class`: it builds the frozen instance directly from a table of
attributes (copied, not adopted) without calling `init`, with the same freezing as construction,
and refuses anything but a finalised value class (`ArgumentError`, `ConformanceError`).
`core.is_value_class(class)` is the kind predicate for value classes.
`core.weak_table(mode?)` creates a table
with weak keys (default), values or both, for side tables keyed by instance.

## Errors

A single hierarchy rooted at `hecate.core.Error`:

- fields: `message`, `cause` (another error, for chaining), `context` (table),
  `traceback` (captured when created in debug mode);
- subclasses per domain: `ConfigurationError`, `ConformanceError`, `PreconditionError`
  (the caller broke the contract of an operation; Meyer, Design by Contract) with its two subclasses
  `ArgumentError` (a wrong argument) and `StateError` (the operation is not allowed in the current state
  of the object: closed, already serving, not prepared; OQ-77), `CancellationError`,
  `DeadlineExceededError`, `NonYieldableContextError`, `ClosedChannelError`, `NetworkError`, `IoError`, `ProtocolError`, `ValidationError`,
  `DatabaseError` (with SQLSTATE when available), etc.; `hecate.unicode.UnicodeError` (the root of the
  failures of the Unicode algorithms, [ADR 0032](../adr/0032-unicode-normalisation-packages.md)) with
  `InvalidUtf8Error` (`context.position`, the byte position of the first invalid byte) and `DataFormatError`
  (the data rock has a table layout the algorithms do not know), each with the code
  `hecate.unicode.<Class>`;
- `message` defaults to the class name when none is given;
- `__tostring` renders the cause chain;
- errors that cross the HTTP boundary map to problem details (RFC 9457) through an
  explicit mapping in the kernel, never by exposing internal messages by default;
- `core.error_class(name, code, parent?)` declares a subclass with its stable `code`
  (the full class name, for example `hecate.http.FieldTooLargeError`); every package declares its
  errors with it, never with a parallel mechanism;
- `core.Problem` is a marker interface (no member): a class that declares
  `implements = { core.Problem }` and carries the attributes `status` (400 to 599) and `title` is
  serialisable as an RFC 9457 problem (`hecate.openapi` recognises it by `core.implements`).

The signalling convention is decided in [ADR 0018](../adr/0018-error-signalling.md):
failures raise error objects, expected absence returns `nil`.

## Enumerations

`core.enumeration("Status", { "active", "disabled" })` yields a closed set of values
with `__tostring`, membership tests and schema integration (`schema.enumeration(Status)`).

## Compatibility shims

`hecate.core.compat` exposes the few library functions that differ between Lua versions
(`table_create`, ...). Library code calls the shim, never the version-specific function
directly, so that the 5.4 build (ADR 0001) needs no source changes beyond lowering.

## Other parts of the package

`hecate.core` also holds `core.status` (HTTP status codes and reason phrases, RFC 9110 section 15),
`core.sandbox` (a run of a chunk that describes data, with limits on instructions and memory; used for
configuration and project files) and `core.require_native` (loads a native module built on `mlua` on a
thread kept for the life of the process, OQ-162, OQ-163). The package depends on nothing and does no I/O.
