---
description: Pourquoi hecate a un seul modèle objet, et comment il fonctionne - classes à héritage simple, traits à conflits explicites, interfaces vérifiées à la finalisation, classes-valeurs et hiérarchie d’erreurs.
order: 9
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Le modèle objet : classes, traits, interfaces

Cette page explique le modèle objet de `hecate.core` et les raisons de sa forme. La décision est l’ADR 0007.

## Pourquoi un seul modèle objet

Lua a des métatables, pas de classes. Chaque bibliothèque Lua construit ses propres classes dessus, chacune à sa
manière : une application assemblée à partir de plusieurs bibliothèques mélange donc plusieurs idées de ce qu’est un
objet. hecate n’en a qu’une : `hecate.core`. Les contrôleurs, les services, les erreurs, les détails de problème, les
schémas liés à des classes et les classes de votre application l’utilisent tous. Aucun paquet ne définit son propre
mécanisme de classes.

## Les éléments

| Élément | Ce que c’est |
|---|---|
| [classe](../../reference/glossary.md#object-model-and-architecture) (*class*) | un gabarit d’objets ; héritage simple à partir d’une [superclasse](../../reference/glossary.md#object-model-and-architecture) (*superclass*) |
| [trait](../../reference/glossary.md#object-model-and-architecture) (*trait*) | un ensemble réutilisable de méthodes composé dans une classe |
| [interface](../../reference/glossary.md#object-model-and-architecture) (*interface*) | une liste nommée de méthodes qu’une classe doit avoir |
| classe-valeur (*value class*) | une classe dont les instances sont figées et comparées par valeur |
| [énumération](../../reference/glossary.md#object-model-and-architecture) (*enumeration*) | un ensemble fermé de valeurs nommées |

Une classe est déclarée, munie de méthodes, puis finalisée. L’exemple déclare une interface, un trait qui s’appuie
dessus, une classe qui utilise les deux, et une classe-valeur :

<!-- example: packages/core/examples/hecate.core.trait.lua -->
```lua
-- A trait adds methods to a class; an interface lists the methods a class
-- must have. Both are checked once, when the class is finalised.
local core = require("hecate.core")

local Comparable = core.interface("Comparable", { "compare" })
local Ordered = core.trait("Ordered", {
  less_than = function(self, other) return self:compare(other) < 0 end,
}, { requires = { "compare" } })

local Money = core.class("Money", nil, {
  traits = { Ordered }, implements = { Comparable },
})
function Money:init(cents) self.cents = cents end
function Money:compare(other) return self.cents - other.cents end
core.finalise(Money)

print(Money(150):less_than(Money(200)), core.implements(Money, Comparable))
-- Prints: true	true

-- A class that misses a required method fails at finalisation, not later.
local Broken = core.class("Broken", nil, { implements = { Comparable } })
local ok, err = pcall(core.finalise, Broken)
print(ok, core.name(err))
-- Prints: false	ConformanceError

-- A value class is frozen after `init` and compared by value.
local Point = core.value_class("Point")
function Point:init(x, y) self.x, self.y = x, y end
core.finalise(Point)
print(Point(1, 2) == Point(1, 2))
-- Prints: true
local written, refusal = pcall(function() Point(1, 2).x = 3 end)
print(written, core.name(refusal))
-- Prints: false	ConformanceError
```

L’écriture est la même partout : `core.class(name, superclass?, options?)`, des méthodes écrites sur la table de la
classe, `init` comme constructeur, et `core.finalise(Class)` avant la première instance. `Class(...)` crée une
instance et appelle `init`. Une méthode de la superclasse s’appelle explicitement : `core.superclass(Money).init(self, ...)`.

## La finalisation

La [finalisation](../../reference/glossary.md#object-model-and-architecture) (*finalisation*) est l’étape qui transforme
une déclaration en une classe prête à l’emploi. `core.finalise` fait trois choses :

1. Elle compose les traits et vérifie leurs conflits.
2. Elle vérifie la [conformité](../../reference/glossary.md#object-model-and-architecture) (*conformance*) : chaque
   méthode qu’une interface ou un trait exige est présente.
3. Elle aplatit les membres de la superclasse et des traits dans la table de la classe.

Tous les problèmes sont signalés d’un coup, dans une seule `ConformanceError`, et avant qu’une instance n’existe. Une
classe qui oublie une méthode de son interface échoue au chargement du programme, pas quand une requête appelle enfin
la méthode. C’est le même choix que pour le démarrage d’une application : ce qui peut être vérifié tôt l’est.

L’aplatissement est un choix de performance. Après la finalisation, trouver une méthode coûte une recherche dans la
table de la classe, le coût d’une métatable simple, quelle que soit la profondeur de l’héritage. Il n’y a pas de
chaîne de tables `__index` à parcourir à chaque appel.

## Des traits plutôt que l’héritage multiple

Une classe a une seule superclasse. Pour partager du comportement entre des classes sans rapport, hecate utilise des
traits (Schärli, Ducasse, Nierstrasz et Black, 2003), pas l’héritage multiple ni les mixins.

La composition des traits est plate, et ses conflits sont des erreurs. Quand deux traits fournissent des fonctions
différentes sous le même nom, la finalisation échoue, sauf si la classe résout elle-même le conflit : elle définit le
membre, ou l’exclut d’un des traits (`{ Trait, exclude = { "name" } }`), éventuellement en le gardant sous un autre
nom (`alias = { name = "other_name" }`). Les mixins résolvent un tel conflit en silence, selon l’ordre dans lequel ils
sont appliqués ; un trait vous oblige à décider. Quand des noms entrent en collision, les membres de la classe
l’emportent sur ceux de ses traits, qui l’emportent sur les membres hérités.

Un trait peut déclarer les méthodes dont il a besoin de la part de sa classe (`requires`). Elles sont vérifiées à la
finalisation, comme les méthodes d’une interface.

## Les interfaces

Une interface nomme un ensemble de méthodes. `implements = { Comparable }` fait vérifier par la finalisation que la
classe les a, et `core.implements(Class, Comparable)` répond à la question à l’exécution. Le noyau, le conteneur et
le générateur de documentation s’appuient sur ces déclarations et sur les autres fonctions d’introspection
(`core.name`, `core.superclass`, `core.is_instance_of`).

Le mot *contrat* est réservé aux contrats d’API. Une interface est une vérification d’une classe, pas d’une API HTTP.

## Valeurs et immutabilité

`core.value_class` déclare une classe dont les instances sont figées après `init` : une écriture lève une erreur, et
`==` les compare attribut par attribut. Un [objet-valeur](../../reference/glossary.md#object-model-and-architecture)
(*value object*), comme un montant d’argent ou une plage de dates, peut alors être partagé sans risque entre des
calculs. Figer ne coûte rien en lecture.

## Les erreurs sont aussi des classes

`hecate.core.Error` est la racine d’une hiérarchie d’erreurs unique : `PreconditionError` quand l’appelant a rompu la
[précondition](../../reference/glossary.md#object-model-and-architecture) (*precondition*) d’une opération (ses
sous-classes `ArgumentError`, un argument erroné, et `StateError`, un objet utilisé dans un mauvais état, comme un
client fermé ou un serveur qui sert déjà), `ValidationError`, `CancellationError`, `NetworkError` et les autres. Une
erreur a un `message`, un `code` stable, une table `context` et une `cause` ; `tostring` rend la
[chaîne de causes](../../reference/glossary.md#object-model-and-architecture) (*cause chain*). Les échecs lèvent ces
objets, et une absence attendue renvoie `nil`.

Les détails de problème sont une sous-classe de `Error`, ce qui permet à une action de lever
`hecate.problem.NotFound { ... }` et au noyau de la distinguer de toute autre erreur. Voir
[Faire correspondre les erreurs du domaine à des détails de problème](../../../../../user/en/guide/make-it-serious/map-domain-errors-to-problem-details/).

## Des conventions plutôt qu’une contrainte

Lua n’a pas de contrôle d’accès. Un membre dont le nom commence par `_` est privé à sa classe par convention, et
annoté `---@private` ou `---@protected` pour le vérificateur de types. Les déclarations sont écrites pour que le
serveur de langage Lua infère les types à partir des annotations `---@class Money : Superclass`.

Une classe peut aussi déclarer un `__index` de repli pour des noms qu’elle calcule. Les noms que ce repli fournit sont
listés dans `fallback_provides`, afin que la finalisation puisse les compter pour la conformité.

## Voir aussi

- [Architecture et couches (page en anglais)](../../../../../maintainer/en/explanation/architecture-and-layers/)
- Référence : [`hecate.core`](../../reference/core/index.md)
