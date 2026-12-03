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
