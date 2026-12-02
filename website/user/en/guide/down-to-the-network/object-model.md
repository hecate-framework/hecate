---
description: Why hecate has exactly one object model and how it works - classes with single inheritance, traits with explicit conflict resolution, interfaces checked when a class is finalised, value classes, enumerations and the error hierarchy.
order: 8
---

# The object model: classes, traits, interfaces

*What is an object in Hecate, and why is there exactly one way to make one?*

You have already used the answer without naming it. A controller is a class. An error such as `NotFound` is a class. A
schema bound to a book is a class. This page explains the model they share, `hecate.core`, in the order a reader needs
it: why it exists, the parts, how a class is declared and checked, and what each choice buys you. The decision is ADR
0007.

## 1. Why one object model

Lua has tables and metatables, not classes. Every Lua library that wants classes builds its own on top of metatables,
each in its own way. An application assembled from several libraries then mixes several ideas of what an object is, and
a tool that wants to ask "what is this?" has no single answer.

```mermaid
flowchart TD
    subgraph Usual["usual Lua libraries"]
    A1["library A<br/>its classes"]
    A2["library B<br/>other classes"]
    A3["your code<br/>a third way"]
    end
    subgraph Hecate["Hecate"]
    H["hecate.core<br/>one model"] --> K["kernel, container,<br/>schemas, errors,<br/>documentation, your classes"]
    end
```

Hecate has one: `hecate.core`. Controllers, services, errors, problem details, schemas bound to classes and the classes
of your application all use it, and no package defines a class mechanism of its own. Because every class goes through
the same door, the framework can inspect any of them: the kernel, the container and the documentation generator rely on the same
introspection functions.

## 2. The parts

- A [class](../../reference/glossary.md#object-model-and-architecture) is a template for objects, with single
  inheritance from one [superclass](../../reference/glossary.md#object-model-and-architecture).
- A [trait](../../reference/glossary.md#object-model-and-architecture) is a reusable set of methods composed into a
  class.
- An [interface](../../reference/glossary.md#object-model-and-architecture) is a named list of methods that a class
  must have.
- A **value class** has instances that are frozen and compared by value.
- An [enumeration](../../reference/glossary.md#object-model-and-architecture) is a closed set of named values.

On the bookshelf, they relate like this:

```mermaid
classDiagram
    class Shelvable {
        <<interface>>
        shelf_mark()
    }
    class Labelled {
        <<trait>>
        label()
    }
    class Book {
        title
        isbn
        shelf_mark()
    }
    class Atlas {
        scale
        shelf_mark()
    }
    class Isbn {
        <<value class>>
        digits
    }
    Book ..|> Shelvable : implements
    Book ..> Labelled : uses
    Atlas --|> Book : superclass
    Book --> Isbn
```

The spelling is the same everywhere: `core.class(name, superclass?, options?)`, methods written on the class table, `init`
as the constructor, and `core.finalise(Class)` before the first instance. `Class(...)` creates an instance and calls
`init`. A method of the superclass is called explicitly: `core.superclass(Atlas).init(self, ...)`.

<!-- example: examples/bookshelf-network/tour/classes_basic.lua -->
```lua
-- The object model on the bookshelf: an enumeration, an interface, a trait, a
-- value class and classes with a subclass. Run it from the project directory:
-- `hecate run tour/classes_basic.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")

-- An enumeration is a closed set of named values.
local Condition = core.enumeration("ShelfCondition", { "new", "worn", "lost" })

-- An interface lists the methods a class must have.
local Shelvable = core.interface("Shelvable", { "shelf_mark" })

-- A trait is a set of methods that unrelated classes can share. `requires`
-- names what the trait needs from the class that uses it.
local Labelled = core.trait("Labelled", {
  label = function(self) return self:shelf_mark() .. ": " .. self.title end,
}, { requires = { "shelf_mark" } })

-- A value class: frozen after `init`, compared by value.
local Isbn = core.value_class("ShelfIsbn")
function Isbn:init(digits) self.digits = digits end
core.finalise(Isbn)

-- A class, with the trait and the interface.
local Book = core.class("ShelfBook", nil, { traits = { Labelled }, implements = { Shelvable } })
function Book:init(title, isbn)
  self.title, self.isbn, self.condition = title, isbn, Condition.new
end
function Book:shelf_mark() return "B-" .. self.isbn.digits:sub(-4) end
core.finalise(Book)

-- A subclass inherits, and calls its superclass explicitly.
local Atlas = core.class("ShelfAtlas", Book)
function Atlas:init(title, isbn, scale)
  core.superclass(Atlas).init(self, title, isbn)
  self.scale = scale
end
function Atlas:shelf_mark() return "A-" .. self.isbn.digits:sub(-4) end
core.finalise(Atlas)

local dune = Book("Dune", Isbn("9780441172719"))
print(dune:label())
-- Prints: B-2719: Dune
local atlas = Atlas("World Atlas", Isbn("9780198606789"), "1:50000000")
print(atlas:label())
-- Prints: A-6789: World Atlas

-- Introspection: the superclass, the instances, the interfaces.
print(core.name(core.superclass(Atlas)), core.is_instance_of(atlas, Book))
-- Prints: ShelfBook	true
print(core.implements(Atlas, Shelvable), core.implements(Isbn, Shelvable))
-- Prints: true	false

-- A value object is compared by value, and cannot change.
print(Isbn("9780441172719") == dune.isbn)
-- Prints: true
local written, refusal = pcall(function() dune.isbn.digits = "0" end)
print(written, core.name(refusal))
-- Prints: false	ConformanceError

-- An enumeration member has a name.
print(dune.condition == Condition.new, tostring(dune.condition))
-- Prints: true	new
```

Read the prints. The trait gave `Book` a `label` that calls `shelf_mark`, a method the class defines: the trait said it
`requires` it. `Atlas` inherited `label` and overrode `shelf_mark`, so the same call gives `A-6789` for an atlas. The
introspection functions answer questions about any class: its superclass, whether an object is an instance of it,
whether it implements an interface. The value object `Isbn` equals another with the same digits, and writing to it
raises a `ConformanceError`. The enumeration member is a named value, not a string that could be mistyped.

## 3. Finalisation: check once, early

[Finalisation](../../reference/glossary.md#object-model-and-architecture) is the step that turns a declaration into a
class ready to use. `core.finalise` does three things:

1. It composes the traits and checks their conflicts.
2. It checks [conformance](../../reference/glossary.md#object-model-and-architecture): every method that an interface or a
   trait requires is present.
3. It flattens the members of the superclass and of the traits into the class table.

Every problem is reported at once, in one `ConformanceError`, and before any instance exists. A class that forgets a
method of its interface fails when the program loads it, not when a request finally calls the method. This is the same
choice as the boot of an application: what can be checked early is checked early.

<!-- example: examples/bookshelf-network/tour/classes_finalise.lua -->
```lua
-- Finalisation: what is checked when a class is declared, not when it is
-- used. Run it from the project directory:
-- `hecate run tour/classes_finalise.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")

local Shelvable = core.interface("Shelvable", { "shelf_mark" })

-- A class that forgets a method of its interface fails at finalisation, when
-- the program loads it, not when a request finally calls the method.
local Pamphlet = core.class("ShelfPamphlet", nil, { implements = { Shelvable } })
local finalised, failure = pcall(core.finalise, Pamphlet)
print(finalised, core.name(failure))
-- Prints: false	ConformanceError
print(failure.message:match("missing method %S+"))
-- Prints: missing method shelf_mark

-- Two traits that give different methods under one name are a conflict.
local Plain = core.trait("Plain", { label = function() return "plain" end })
local Fancy = core.trait("Fancy", { label = function() return "fancy" end })
local Clash = core.class("ShelfClash", nil, { traits = { Plain, Fancy } })
local ok, conflict = pcall(core.finalise, Clash)
print(ok, core.name(conflict))
-- Prints: false	ConformanceError

-- The class decides: here the second trait gives up `label` and offers it
-- under another name.
local Resolved = core.class("ShelfResolved", nil, {
  traits = { Plain, { Fancy, exclude = { "label" }, alias = { label = "fancy_label" } } },
})
core.finalise(Resolved)
print(Resolved():label(), Resolved():fancy_label())
-- Prints: plain	fancy

-- An instance cannot be made before the class is finalised.
local Draft = core.class("ShelfDraft")
local made, early = pcall(function() return Draft() end)
print(made, core.name(early))
-- Prints: false	ConformanceError
```

The first two prints are a class that does not implement its interface: the error names the missing method. The next
two are a conflict between traits, and the fix, which the class must write itself. The last print shows that an
instance of a class that was never finalised is refused too.

Flattening is a performance choice. After finalisation, finding a method is one lookup in the class table, the cost of a
plain metatable, whatever the depth of the inheritance. There is no chain of `__index` tables to walk on every call.

## 4. Traits instead of multiple inheritance

A class has one superclass. To share behaviour across unrelated classes, Hecate uses traits (Schärli, Ducasse,
Nierstrasz and Black, 2003), not multiple inheritance or mixins. Why? Multiple inheritance raises the question "which
parent's method wins?", and every language answers it with rules you must remember. Mixins answer it silently, by the
order in which they are applied.

A trait makes you decide. The composition of traits is flat, and its conflicts are errors. When two traits give
different functions under the same name, finalisation fails, unless the class resolves the conflict itself: it defines the
member, or excludes it from one trait (`{ Trait, exclude = { "name" } }`), possibly keeping it under another name
(`alias = { name = "other_name" }`), as the script did. When names collide, the members of the class win over those of its
traits, which win over the inherited ones. A trait can declare the methods it needs from its class (`requires`); they are
checked at finalisation, like the methods of an interface.

## 5. Interfaces

An interface names a set of methods. `implements = { Shelvable }` makes finalisation check that the class has them, and
`core.implements(Class, Shelvable)` answers the question at run time. The kernel, the container and the documentation
generator rely on these declarations and on the other introspection functions (`core.name`, `core.superclass`,
`core.is_instance_of`). The word *contract* is reserved for API contracts: an interface is a check of a class, not of an
HTTP API.

## 6. Values and immutability

`core.value_class` declares a class whose instances are frozen after `init`: a write raises an error, and `==` compares
them attribute by attribute. A [value object](../../reference/glossary.md#object-model-and-architecture), such as an
amount of money, a date range or an ISBN, is then safe to share between computations: nobody can change it behind your
back, and two equal values are interchangeable. Freezing costs nothing on reads.

## 7. Errors are classes too

`hecate.core.Error` is the root of one error hierarchy. `PreconditionError` means the caller broke the
[precondition](../../reference/glossary.md#object-model-and-architecture) of an operation, with two subclasses:
`ArgumentError` for a wrong argument and `StateError` for an object used in the wrong state, such as a closed client or
a server that already serves. Then `ValidationError`, `CancellationError`, `NetworkError` and the others. An error has a
`message`, a stable `code`, a `context` table and a `cause`.

<!-- example: examples/bookshelf-network/tour/classes_errors.lua -->
```lua
-- Errors are classes too: one hierarchy, a stable code, a context and a cause.
-- Run it from the project directory: `hecate run tour/classes_errors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")

local cause = core.StateError("the shelf is closed", { context = { shelf = "poetry" } })
local failure = core.IoError("could not save the shelf", { cause = cause })

print(core.is_instance_of(cause, core.PreconditionError), failure.code)
-- Prints: true	hecate.core.IoError
print(cause.context.shelf, failure.cause == cause)
-- Prints: poetry	true

-- The cause chain, as `tostring` renders it.
print(tostring(failure))
-- Prints: hecate.core.IoError: could not save the shelf
-- caused by: hecate.core.StateError: the shelf is closed
```

Notice the `code`, which a program can test without parsing a message; the `context`, the facts about this failure; and
the cause chain, which `tostring` renders. Failures raise these objects, and an expected absence returns `nil`.

Problem details are a subclass of `Error`, which is why an action can raise `hecate.problem.NotFound { ... }` and the
kernel can tell it from any other error.

> [!NOTE] See more: answering errors
> [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md) shows how to declare
> the errors of your own domain and what the application does with each class.

## 8. Conventions instead of enforcement

Lua has no access control. A member whose name starts with `_` is private to its class by convention, and annotated
`---@private` or `---@protected` for the type checker. The declarations are written so that the Lua language server
infers the types from `---@class Book : Superclass` annotations. A class may also declare a fallback `__index` for names
it computes; the names that the fallback provides are listed in `fallback_provides`, so that finalisation can count them
for conformance.

## Going further

- [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md): the error hierarchy
  at work in an HTTP application.
- [Validate values with schemas](../make-it-serious/validate-with-schemas.md): give a class its own schema with the
  interface `schema.Representable`.
- [Use the container](../handle-real-traffic/use-the-container.md): how services, built from classes, are resolved by
  what they declare.
- [Key concepts](../discover/key-concepts.md): where the object model sits among the other ideas of Hecate.
- Reference: [`hecate.core`](../../reference/core/index.md).
