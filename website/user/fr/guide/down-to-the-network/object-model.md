---
description: Pourquoi hecate a exactement un modèle objet et comment il fonctionne - classes à héritage simple, traits à résolution explicite des conflits, interfaces vérifiées à la finalisation d’une classe, classes-valeurs, énumérations et hiérarchie d’erreurs.
order: 8
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Le modèle objet : classes, traits, interfaces

*Qu’est-ce qu’un objet dans Hecate, et pourquoi n’y a-t-il qu’une seule façon d’en faire un ?*

Vous avez déjà employé la réponse sans la nommer. Un contrôleur est une classe. Une erreur comme `NotFound` est une
classe. Un schéma lié à un livre est une classe. Cette page explique le modèle qu’ils partagent, `hecate.core`, dans
l’ordre dont un lecteur a besoin : pourquoi il existe, les éléments, comment une classe est déclarée et vérifiée, et ce
que chaque choix vous apporte. La décision est l’ADR 0007.

## 1. Pourquoi un seul modèle objet

Lua a des tables et des métatables, pas de classes. Toute bibliothèque Lua qui veut des classes construit les siennes
au-dessus des métatables, chacune à sa façon. Une application assemblée à partir de plusieurs bibliothèques mélange alors
plusieurs idées de ce qu’est un objet, et un outil qui veut demander « qu’est-ce que c’est ? » n’a aucune réponse unique.

```mermaid
flowchart TD
    subgraph Usual["bibliothèques Lua usuelles"]
    A1["bibliothèque A<br/>ses classes"]
    A2["bibliothèque B<br/>d’autres classes"]
    A3["votre code<br/>une troisième façon"]
    end
    subgraph Hecate["Hecate"]
    H["hecate.core<br/>un seul modèle"] --> K["noyau, conteneur,<br/>schémas, erreurs,<br/>documentation, vos classes"]
    end
```

Hecate en a un : `hecate.core`. Les contrôleurs, les services, les erreurs, les détails de problème, les schémas liés à
des classes et les classes de votre application l’emploient tous, et aucun paquet ne définit un mécanisme de classes
qui lui soit propre. Parce que toute classe passe par la même porte, le cadre applicatif peut les inspecter toutes : le
noyau, le conteneur et le générateur de documentation s’appuient sur les mêmes fonctions d’introspection.

## 2. Les éléments

- Une [classe](../../reference/glossary.md#object-model-and-architecture) est un gabarit d’objets, à héritage simple
  d’une [superclasse](../../reference/glossary.md#object-model-and-architecture).
- Un [trait](../../reference/glossary.md#object-model-and-architecture) est un ensemble réutilisable de méthodes composé
  dans une classe.
- Une [interface](../../reference/glossary.md#object-model-and-architecture) est une liste nommée de méthodes qu’une
  classe doit avoir.
- Une **classe-valeur** (*value class*) a des instances figées et comparées par valeur.
- Une [énumération](../../reference/glossary.md#object-model-and-architecture) est un ensemble fermé de valeurs nommées.

Sur l’étagère, ils sont liés ainsi :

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
    Book ..|> Shelvable : implémente
    Book ..> Labelled : utilise
    Atlas --|> Book : superclasse
    Book --> Isbn
```

L’écriture est la même partout : `core.class(name, superclass?, options?)`, des méthodes écrites sur la table de la
classe, `init` comme constructeur, et `core.finalise(Class)` avant la première instance. `Class(...)` crée une instance
et appelle `init`. Une méthode de la superclasse s’appelle explicitement : `core.superclass(Atlas).init(self, ...)`.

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

Lisez les affichages. Le trait a donné à `Book` un `label` qui appelle `shelf_mark`, une méthode que la classe définit :
le trait disait qu’il l’exigeait (`requires`). `Atlas` a hérité de `label` et redéfini `shelf_mark`, si bien que le même
appel donne `A-6789` pour un atlas. Les fonctions d’introspection répondent à des questions sur n’importe quelle classe :
sa superclasse, si un objet en est une instance, si elle implémente une interface. L’objet-valeur `Isbn` est égal à un
autre de mêmes chiffres, et y écrire lève une `ConformanceError`. Le membre d’énumération est une valeur nommée, pas une
chaîne qu’on pourrait mal orthographier.

## 3. Finalisation : vérifier une fois, tôt

La [finalisation](../../reference/glossary.md#object-model-and-architecture) est l’étape qui transforme une déclaration
en une classe prête à l’emploi. `core.finalise` fait trois choses :

1. Elle compose les traits et vérifie leurs conflits.
2. Elle vérifie la [conformité](../../reference/glossary.md#object-model-and-architecture) : chaque méthode qu’exige une
   interface ou un trait est présente.
3. Elle aplatit les membres de la superclasse et des traits dans la table de la classe.

Chaque problème est signalé d’un coup, dans une seule `ConformanceError`, et avant qu’aucune instance n’existe. Une
classe qui oublie une méthode de son interface échoue quand le programme la charge, pas quand une requête finit par
appeler la méthode. C’est le même choix que le démarrage d’une application : ce qui peut être vérifié tôt l’est tôt.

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

Les deux premiers affichages concernent une classe qui n’implémente pas son interface : l’erreur nomme la méthode
manquante. Les deux suivants concernent un conflit entre traits, et le remède, que la classe doit écrire elle-même. Le
dernier affichage montre qu’une instance d’une classe jamais finalisée est refusée aussi.

L’aplatissement est un choix de performance. Après la finalisation, trouver une méthode est une seule recherche dans la
table de la classe, le coût d’une simple métatable, quelle que soit la profondeur de l’héritage. Il n’y a pas de chaîne
de tables `__index` à parcourir à chaque appel.

## 4. Des traits plutôt que l’héritage multiple

Une classe a une seule superclasse. Pour partager un comportement entre des classes sans lien, Hecate emploie des traits
(Schärli, Ducasse, Nierstrasz et Black, 2003), pas l’héritage multiple ni des mixins. Pourquoi ? L’héritage multiple
soulève la question « la méthode de quel parent l’emporte ? », et chaque langage y répond par des règles qu’il faut
retenir. Les mixins y répondent en silence, par l’ordre dans lequel ils sont appliqués.

Un trait vous oblige à décider. La composition de traits est plate, et ses conflits sont des erreurs. Quand deux traits
donnent des fonctions différentes sous un même nom, la finalisation échoue, à moins que la classe ne résolve elle-même
le conflit : elle définit le membre, ou l’exclut de l’un des traits (`{ Trait, exclude = { "name" } }`), en le gardant
éventuellement sous un autre nom (`alias = { name = "other_name" }`), comme l’a fait le script. Quand des noms
entrent en collision, les membres de la classe l’emportent sur ceux de ses traits, qui l’emportent sur ceux qui sont
hérités. Un trait peut déclarer les méthodes dont il a besoin de la part de sa classe (`requires`) ; elles sont vérifiées
à la finalisation, comme les méthodes d’une interface.

## 5. Interfaces

Une interface nomme un ensemble de méthodes. `implements = { Shelvable }` fait vérifier à la finalisation que la classe
les a, et `core.implements(Class, Shelvable)` répond à la question à l’exécution. Le noyau, le conteneur et le
générateur de documentation s’appuient sur ces déclarations et sur les autres fonctions d’introspection (`core.name`,
`core.superclass`, `core.is_instance_of`). Le mot *contrat* est réservé aux contrats d’API : une interface est une
vérification d’une classe, pas d’une API HTTP.

## 6. Valeurs et immutabilité

`core.value_class` déclare une classe dont les instances sont figées après `init` : une écriture lève une erreur, et
`==` les compare attribut par attribut. Un [objet-valeur](../../reference/glossary.md#object-model-and-architecture),
comme une somme d’argent, un intervalle de dates ou un ISBN, peut alors être partagé sans risque entre des calculs :
personne ne peut le modifier dans votre dos, et deux valeurs égales sont interchangeables. Figer ne coûte rien en
lecture.

## 7. Les erreurs sont aussi des classes

`hecate.core.Error` est la racine d’une hiérarchie d’erreurs unique. `PreconditionError` signifie que l’appelant a rompu
la [précondition](../../reference/glossary.md#object-model-and-architecture) d’une opération, avec deux sous-classes :
`ArgumentError` pour un argument faux et `StateError` pour un objet utilisé dans le mauvais état, comme un client fermé
ou un serveur qui sert déjà. Puis `ValidationError`, `CancellationError`, `NetworkError` et les autres. Une erreur a un
`message`, un `code` stable, une table `context` et une `cause`.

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

Remarquez le `code`, qu’un programme peut tester sans analyser un message ; le `context`, les faits sur cet échec ; et la
chaîne de causes, que `tostring` rend. Les échecs lèvent ces objets, et une absence attendue renvoie `nil`.

Les détails de problème sont une sous-classe de `Error`, ce qui explique qu’une action puisse lever
`hecate.problem.NotFound { ... }` et que le noyau puisse la distinguer de toute autre erreur.

> [!NOTE] Pour en savoir plus : répondre aux erreurs
> [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) montre
> comment déclarer les erreurs de votre propre domaine et ce que l’application fait de chaque classe.

## 8. Des conventions plutôt qu’une contrainte

Lua n’a aucun contrôle d’accès. Un membre dont le nom commence par `_` est privé à sa classe par convention, et annoté
`---@private` ou `---@protected` pour le vérificateur de types. Les déclarations sont écrites de façon que le serveur de
langage de Lua infère les types à partir des annotations `---@class Book : Superclass`. Une classe peut aussi déclarer un
`__index` de repli pour des noms qu’elle calcule ; les noms que fournit ce repli sont listés dans `fallback_provides`,
afin que la finalisation puisse les compter pour la conformité.

## Pour aller plus loin

- [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) : la
  hiérarchie d’erreurs au travail dans une application HTTP.
- [Valider des valeurs avec des schémas](../make-it-serious/validate-with-schemas.md) : donner à une classe son propre
  schéma avec l’interface `schema.Representable`.
- [Utiliser le conteneur](../handle-real-traffic/use-the-container.md) : comment les services, construits à partir de
  classes, sont résolus d’après ce qu’ils déclarent.
- [Concepts clés](../discover/key-concepts.md) : la place du modèle objet parmi les autres idées de Hecate.
- Référence : [`hecate.core`](../../reference/core/index.md).
