---
description: Ce que signifie pour un calcul d’attendre, ce que sont une coroutine et le réacteur, pourquoi un seul processus peut servir des milliers de clients, et les règles qui rendent le tout sûr - points de suspension, portées, annulation - expliqués depuis zéro, avec des chronologies.
order: 1
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Le modèle de concurrence

*Que signifie pour un calcul d’attendre, et comment un seul processus peut-il servir plusieurs clients à la fois ?*

Vous n’avez peut-être jamais écrit de code qui fait plusieurs choses à la fois. Ce n’est pas un problème : cette page
part de zéro. Elle explique le problème, les deux idées que hecate emploie pour le résoudre (la coroutine et le
réacteur) et les quelques règles qui rendent le résultat sûr. Elle ne contient aucune recette à copier. La page
suivante, [Concurrence](concurrency.md), a les recettes, et celle-ci vous donne le tableau sur lequel elles reposent.

```mermaid
flowchart TD
    A["1. Un calcul<br/>qui attend"] --> B["2. La coroutine"]
    B --> C["3. Le réacteur"]
    C --> D["4. Points de suspension"]
    D --> E["5. Portées"]
    E --> F["6. Annulation"]
    F --> G["7. Plusieurs cœurs"]
```

## 1. Un calcul qui attend

Prenons l’étagère à livres. Pour afficher un livre, l’application demande le titre à un service de bibliothèque et le
nombre de pages à un service d’éditeur. Chaque question est une requête sur le réseau. La bibliothèque répond en
30 millisecondes, l’éditeur en 10.

Pendant ces millisecondes, votre code ne fait rien. Il envoie la question et attend la réponse. Le processeur est
inactif, parce que la réponse est quelque part sur le réseau. Pour un programme qui sert des clients, presque tout le
temps est de l’attente : celle du réseau, d’un disque, d’une base de données.

Voici ce qui se passe si le programme fait les deux choses l’une après l’autre, et qu’un deuxième client arrive entre
temps.

```mermaid
sequenceDiagram
    participant M as Votre code
    participant L as Bibliothèque
    participant P as Éditeur
    M->>L: demande (30 ms)
    L-->>M: réponse
    M->>P: demande (10 ms)
    P-->>M: réponse
    Note over M: 40 ms, et le deuxième client a attendu tout ce temps
```

Un programme qui s’arrête à chaque attente sert un client à la fois et passe sa vie à ne rien faire. Il y a trois
façons courantes d’en sortir :

- **Les fils d’exécution.** Le système d’exploitation exécute plusieurs flots de code, chacun avec sa propre pile.
  Chacun peut attendre pendant que les autres continuent. Cela fonctionne, mais deux fils peuvent toucher les mêmes
  données au même moment, ce qui est une source de bogues subtils, et chaque fil coûte de la mémoire.
- **Les rappels.** Vous n’attendez pas. Vous donnez une fonction à appeler quand la réponse arrive, et vous rendez la
  main. Rien n’est inactif, mais votre code est découpé en morceaux, et une séquence de trois étapes devient trois
  fonctions imbriquées.
- **Les coroutines.** Un flot de code qui peut se mettre en pause à une attente et être repris plus tard, sur le même
  fil. Le code garde la forme d’une séquence, et un seul flot s’exécute à un instant donné.

hecate utilise la troisième. Le reste de cette page explique comment.

## 2. La coroutine

Une [coroutine](../../reference/glossary.md#concurrency) est une fonction qui peut se mettre en pause au milieu et être
reprise plus tard au même endroit, avec ses variables intactes. C’est une fonctionnalité de Lua lui-même :
`coroutine.create` en crée une, `coroutine.resume` l’exécute jusqu’à ce qu’elle se mette en pause (`coroutine.yield`),
et le `resume` suivant continue après la pause.

Le script `tour/coroutines.lua` du projet `examples/bookshelf-concurrent` le montre avec du Lua pur, sans hecate.
Lancez-le depuis le répertoire du projet avec `hecate run tour/coroutines.lua`.

<!-- example: examples/bookshelf-concurrent/tour/coroutines.lua -->
```lua
-- A coroutine is a function that can pause and be resumed, with plain Lua.
-- Run it from the project directory: `hecate run tour/coroutines.lua`.
local events = {}

-- A lookup that asks a service, then pauses until the answer is there.
local lookup = coroutine.create(function(isbn)
  events[#events + 1] = "asks about " .. isbn
  local answer = coroutine.yield("waiting for the library")
  events[#events + 1] = "resumed with " .. answer
  return "done"
end)

print(coroutine.resume(lookup, "9780441172719"))
-- Prints: true	waiting for the library
print(coroutine.status(lookup))
-- Prints: suspended
print(coroutine.resume(lookup, "Dune"))
-- Prints: true	done
print(table.concat(events, "; "))
-- Prints: asks about 9780441172719; resumed with Dune

-- Two lookups and a loop that resumes them: the smallest possible scheduler.
-- Each one runs until its first pause, so both questions are asked before
-- either answer is used.
local log = {}
local function new_lookup(name)
  return coroutine.create(function()
    log[#log + 1] = name .. " asks"
    coroutine.yield() -- the wait for the answer
    log[#log + 1] = name .. " has its answer"
  end)
end

local lookups = { new_lookup("library"), new_lookup("publisher") }
for _ = 1, 2 do
  for _, running in ipairs(lookups) do coroutine.resume(running) end
end
print(table.concat(log, "\n"))
-- Prints: library asks
-- publisher asks
-- library has its answer
-- publisher has its answer
```

Lisez les quatre premiers `print`. Le premier `resume` exécute la fonction jusqu’à `yield` : la fonction a interrogé
l’ISBN, puis s’est mise en pause, et la valeur donnée à `yield` est revenue comme résultat de `resume`. L’état est
`suspended` : la coroutine ne s’exécute pas et n’est pas terminée. Le second `resume` passe `"Dune"`, qui devient le
résultat de `yield` dans la fonction, et la fonction se termine. Remarquez que la liste `events` montre les deux
moitiés d’une même fonction, avec une pause entre les deux.

La seconde moitié du script est l’idée de toute la page. Deux coroutines démarrent chacune une recherche et se mettent
en pause. Une boucle les reprend toutes les deux, de sorte que les deux questions sont posées avant qu’une réponse
serve. Cette boucle est un ordonnanceur, le plus petit possible. Rien ne s’exécute en parallèle : une coroutine
s’exécute, se met en pause, puis une autre s’exécute. Mais aucune coroutine ne retient les autres pendant qu’elle
attend.

Ce qui manque, c’est la partie qui sait *quand* une réponse est arrivée, pour que la boucle ne reprenne une coroutine
que lorsqu’elle a quelque chose à faire. C’est le réacteur.

## 3. Le réacteur

Un [réacteur](../../reference/glossary.md#concurrency) est cette boucle, faite pour de bon. Chaque processus hecate en
exécute un. Il demande au système d’exploitation de le prévenir quand quelque chose est prêt (une connexion a des
données, un minuteur a expiré, un fichier a été lu), et il reprend la coroutine qui l’attendait. En dessous, c’est la
boucle d’événements de libuv, que hecate atteint par la liaison `luv`.

```mermaid
flowchart TD
    R["Réacteur<br/>(un par processus)"] -->|"reprend"| C1["Coroutine A"]
    R -->|"reprend"| C2["Coroutine B"]
    C1 -->|"se suspend : attend des E/S"| R
    C2 -->|"se suspend : attend un minuteur"| R
    OS["Système d’exploitation<br/>dit ce qui est prêt"] --> R
```

Chaque unité de travail concurrent dans hecate est une coroutine exécutée par le réacteur : une requête, une tâche de
fond, un test. Le glossaire appelle une telle unité un [calcul](../../reference/glossary.md#concurrency). Quand un
calcul appelle une opération qui doit attendre, il **se suspend** : le réacteur enregistre l’attente auprès du système
d’exploitation, puis exécute un autre calcul. Quand l’attente est terminée, le réacteur reprend le premier, et l’appel
rend son résultat.

C’est pourquoi un seul fil peut attendre des milliers de connexions à la fois. Les attentes se recouvrent, et seul le
travail entre elles occupe le processeur.

### Vous n’écrivez jamais `yield`

Dans le script ci-dessus, vous appeliez `coroutine.yield` vous-même. Avec hecate, non. Les opérations qui attendent se
suspendent d’elles-mêmes :

```lua
local line = reader:read_line()
writer:write("echo: " .. line .. "\n")
```

La première ligne peut se suspendre longtemps, et elle se lit pourtant comme un appel ordinaire qui renvoie une valeur.
Il n’y a ni rappel, ni `await`, ni genre particulier de fonction. Une fonction qui lit sur une connexion s’appelle comme
n’importe quelle autre, et les fonctions qui l’appellent ne changent pas. C’est un choix de conception de hecate :
l’autre style, où chaque fonction asynchrone doit être appelée avec `await`, étend ce marquage à tous les appelants de
tous les appelants. Ici, la concurrence n’apparaît dans le code que là où vous la demandez, avec `fork`, `join`,
`select`, `deadline`, les canaux et les verrous.

### À quoi ressemble le temps

`tour/waiting.lua` exécute les deux questions de la section 1 sur les vraies primitives, d’abord l’une après l’autre,
puis en même temps.

<!-- example: examples/bookshelf-concurrent/tour/waiting.lua -->
```lua
-- Two questions to two services, one after the other and then at the same
-- time. Run it from the project directory: `hecate run tour/waiting.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local sources = require("shelfwork.sources")

local isbn = "9780441172719"

-- A virtual clock: time jumps to the next timer instead of passing, so the
-- durations below are exact and the same on every run. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local events = {}
  local function ask(source)
    events[#events + 1] = "ask " .. source.name
    local entry = sources.fetch(source, isbn)
    events[#events + 1] = "got " .. source.name
    return entry
  end

  -- One after the other: the second question waits for the first answer.
  local started = reactor.now()
  ask(sources.library)
  ask(sources.publisher)
  print(("%s (%.2f s)"):format(table.concat(events, ", "), reactor.now() - started))
  -- Prints: ask library, got library, ask publisher, got publisher (0.04 s)

  -- At the same time: both questions are asked, then both answers awaited.
  events = {}
  started = reactor.now()
  local library = reactor.fork(ask, sources.library)
  local publisher = reactor.fork(ask, sources.publisher)
  reactor.join(library, publisher)
  print(("%s (%.2f s)"):format(table.concat(events, ", "), reactor.now() - started))
  -- Prints: ask library, ask publisher, got publisher, got library (0.03 s)
end)
```

Le premier `print` est la suite des événements : chaque question est posée et reçoit sa réponse avant que la suivante
commence, et le tout dure 0,04 s. Dans la seconde partie, `reactor.fork` démarre un calcul et rend la main tout de
suite, et `reactor.join` attend les deux. Remarquez l’ordre des événements : les deux questions sont posées d’abord,
puis l’éditeur répond (il est plus rapide), puis la bibliothèque. Le tout dure 0,03 s, la durée de la question la plus
lente et non la somme.

(Le script s’exécute sur une *horloge virtuelle* : quand tous les calculs attendent, le temps saute jusqu’au minuteur
suivant au lieu de s’écouler. Les durées sont ainsi exactes et la sortie identique à chaque exécution, et c’est aussi
ainsi que l’on teste du code qui dort. Dans un programme, vous appelez `reactor.run(main)`, qui utilise l’horloge
réelle. [Concurrence](concurrency.md) explique `fork` et `join` en profondeur.)

## 4. Points de suspension {#4-suspension-points}

Comme la suspension est invisible dans le code, hecate fixe la liste des appels qui peuvent se suspendre, et la
documente. Un [point de suspension](../../reference/glossary.md#concurrency) est :

- toute opération d’E/S : réseau, système de fichiers, processus enfants, signaux, résolution de noms et `offload` ;
- `join`, `select`, `sleep`, `scope`, `deadline` et `shield` ;
- les opérations des canaux, sémaphores, mutex, moniteurs et conditions qui doivent attendre.

Rien d’autre ne se suspend. `fork` et `detach` démarrent un calcul sans se suspendre. La référence marque chaque
fonction qui se suspend `---@async`, et un test du réacteur vérifie que les marques correspondent à ce que font les
fonctions.

Deux conséquences comptent tous les jours.

**Un long calcul ne se suspend jamais.** Une boucle qui calcule pendant deux secondes, sans attente, retient le fil
pendant deux secondes, et tous les autres calculs du processus attendent. La suspension ne partage le fil qu’aux points
où un calcul attend autre chose. Pour un calcul qui est long parce qu’il *calcule*, hecate a
[`reactor.offload`](offload-cpu-bound-work.md).

**Certains endroits ne peuvent pas se suspendre.** Lua ne peut pas mettre une coroutine en pause au milieu de la
fonction de comparaison de `table.sort`, dans la fonction de remplacement de `string.gsub`, dans une métaméthode
appelée depuis C, ni pendant que `require` charge un module. Un appel qui se suspend dans l’un d’eux lève
`NonYieldableContextError`, avec un message qui dit pourquoi. La même erreur est levée aussitôt si vous appelez une
opération qui se suspend hors d’une coroutine que le réacteur exécute, afin que rien ne gèle jamais le fil en silence.
`reactor.run(fn)` est la façon d’entrer dans une telle coroutine : elle exécute `fn` dans une coroutine gérée et rend
la main quand `fn` et tout ce qu’elle a démarré sont terminés. Une action du serveur HTTP, et chaque test, s’exécute
déjà dans l’une d’elles.

### Ce qui reste sûr entre deux points de suspension

Les coroutines s’exécutent une à la fois, donc le code entre deux points de suspension n’est jamais interrompu par un
autre calcul. C’est pourquoi la plupart des états n’ont pas besoin de verrou. C’est aussi le piège : *au travers* d’un
point de suspension, l’état peut changer. Une séquence qui lit une valeur, interroge une base de données, puis réécrit
la valeur peut s’entrelacer avec la même séquence dans une autre requête. Le cadre applicatif décourage l’état mutable
au niveau du module pour cette raison, et [Concurrence](concurrency.md) montre l’échec sur l’étagère à livres et son
remède, le mutex.

## 5. Portées : une concurrence qui a une forme {#5-scopes-concurrency-with-a-shape}

`fork` démarre un calcul. Que se passe-t-il si celui qui l’a démarré se termine, ou échoue, alors que le nouveau
s’exécute encore ? Sans règle, le calcul est laissé derrière, personne ne voit son échec, et il peut garder une
connexion pour toujours. C’est la fuite que supprime la *concurrence structurée* : chaque calcul démarré avec `fork`
appartient à une [portée](../../reference/glossary.md#concurrency), et une portée a la forme d’un bloc de code.

```mermaid
flowchart TD
    S["Portée d’une requête"] --> A["recherche : bibliothèque"]
    S --> B["recherche : éditeur"]
    S --> C["recherche : couvertures"]
    B -->|"échoue"| X["la portée annule<br/>les autres et<br/>lève l’échec"]
```

Quatre règles :

1. Une portée ne se termine pas avant que tous ses calculs soient terminés.
2. Quand un calcul échoue, sa portée annule les autres et lève l’échec. Les erreurs remontent.
3. Quand une portée est annulée, tous les calculs qu’elle contient sont annulés. L’annulation descend.
4. Le travail qui doit survivre à sa portée est démarré avec `reactor.detach`, qui le place dans la portée de
   l’application. L’échappatoire est visible dans le code.

`tour/scope.lua` montre les trois premières sur l’étagère à livres : une recherche dans un service qui ne répond
jamais, et une autre dans un service en panne.

<!-- example: examples/bookshelf-concurrent/tour/scope.lua -->
```lua
-- A scope owns the computations forked in it. Run it from the project
-- directory: `hecate run tour/scope.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.Reactor({ clock = "virtual" }):run(function()
  local events = {}
  local slow
  local ok, err = pcall(reactor.scope, function(scope)
    slow = scope:fork(function()
      -- Runs when this computation ends, however it ends.
      local _ <close> = setmetatable({}, {
        __close = function() events[#events + 1] = "the library lookup is cleaned up" end,
      })
      reactor.sleep(5) -- a service that does not answer
    end)
    scope:fork(function()
      reactor.sleep(0.01)
      error("archive: connection refused", 0)
    end)
    -- The function of the scope ends here, but the scope does not: it waits
    -- for both computations.
  end)
  print(ok, err)
  -- Prints: false	archive: connection refused
  print(slow:state(), core.is_instance_of(select(2, pcall(slow.value, slow)), core.CancellationError))
  -- Prints: cancelled	true
  print(events[1])
  -- Prints: the library lookup is cleaned up
end)
```

Lisez les sorties dans l’ordre. La portée a levé l’erreur du calcul qui échoue, alors même que la fonction qui avait
ouvert la portée avait déjà rendu la main : la portée a attendu ses deux calculs. La recherche lente est `cancelled`,
et demander sa valeur lève une `CancellationError`. Et son nettoyage s’est exécuté : la variable `<close>` s’est fermée
pendant que le calcul se déroulait en sens inverse. C’est la garantie derrière la règle 3, et la section suivante
l’explique.

Le serveur HTTP exécute chaque requête dans une portée qui lui est propre. Un calcul que votre action démarre avec
`fork` ne peut pas survivre à la requête sans qu’on le remarque : la requête n’est pas terminée avant que le calcul
le soit, et un arrêt l’annule une fois la période de grâce écoulée.

La conception suit la littérature sur la concurrence structurée (Sústrik 2016 ; la *nursery* de Smith 2018). Le
vocabulaire suit Conway (`fork`, `join`) et Hoare (`select`, canaux).

## 6. L’annulation est une demande {#6-cancellation-is-a-request}

L’[annulation](../../reference/glossary.md#concurrency) n’interrompt jamais un calcul au milieu d’une ligne. C’est une
demande qui est remise au prochain point de suspension du calcul : l’appel qui attend lève une `CancellationError` (une
`DeadlineExceededError` quand une [échéance](../../reference/glossary.md#concurrency) en est la cause). L’erreur est
levée de nouveau à chaque point de suspension suivant de la portée annulée, jusqu’à la fin du calcul. Un calcul qui ne
se suspend jamais n’est jamais annulé.

Comme l’annulation est une erreur, les variables `<close>` du calcul se ferment pendant qu’il se déroule en sens
inverse, et votre nettoyage s’exécute. Mais ce nettoyage ne peut pas lui-même attendre, puisque chaque attente lèverait
l’erreur de nouveau. Pour un nettoyage qui doit attendre, comme vider un tampon ou dire au revoir à un pair, il y a
`reactor.shield`. La page [Échéances et annulation](deadlines-and-cancellation.md) montre les deux et ce que laisse
derrière elle chaque opération annulée.

Le noyau ne transforme jamais une erreur d’annulation ou d’échéance en détails de problème : elles appartiennent à la
portée qui les a levées.

## 7. Les valeurs qui suivent un calcul, et plusieurs cœurs

Certaines valeurs concernent tous les calculs d’une requête, comme un identifiant de requête pour les journaux. Les
passer par chaque fonction n’est que du bruit. Le [contexte ambiant](../../reference/glossary.md#concurrency) lie une
valeur à un calcul et à ce qu’il démarre avec `fork` (`reactor.with_ambient`, `reactor.ambient`). Les liaisons sont
immuables, et c’est une exception au passage explicite, réservée aux valeurs transversales. `log.bind` l’utilise.

Un réacteur s’exécute sur un fil, donc sur un cœur. Pour en utiliser plusieurs, hecate exécute plusieurs processus,
chacun avec son propre réacteur et rien de partagé : les [workers](../../reference/glossary.md#concurrency) d’un
serveur multiprocessus. Un fil aurait besoin d’un état Lua à lui et d’une copie de chaque valeur qui le traverse ;
hecate n’a donc pas de fils qui exécutent librement votre code Lua. La seule exception est `reactor.offload`, pour le
travail qui calcule : une fonction autonome s’exécute dans un état Lua séparé sur le groupe de fils de libuv, et ses
arguments et ses résultats sont copiés.

```mermaid
flowchart TD
    P["Processus primaire"] --> W1["Worker 1<br/>réacteur propre"]
    P --> W2["Worker 2<br/>réacteur propre"]
    W1 --> T["groupe de fils<br/>(offload)"]
```

> [!NOTE] Pour aller plus loin : utiliser les cœurs
> [Déléguer le travail lié au processeur](offload-cpu-bound-work.md) montre le groupe de fils sur l’étagère à livres, et
> [Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md) montre les primitives sur
> lesquelles le [service multiprocessus](../ship-it/multi-process-serving.md) est construit.

## Pour aller plus loin

- [Concurrence](concurrency.md) : fork, join, select, canaux et mutex, sur une étagère à livres qui cherche un livre
  dans plusieurs sources à la fois.
- [Échéances et annulation](deadlines-and-cancellation.md) : borner un appel dans le temps, et savoir ce que laisse
  derrière elle une lecture, une écriture ou une connexion annulée.
- [Déléguer le travail lié au processeur](offload-cpu-bound-work.md) : que faire quand la partie lente est un calcul, et
  non une attente.
- [Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md) : programmes enfants,
  tubes de messages et transfert de connexions.
- [Le modèle de transport](../down-to-the-network/transport-model.md) : la même suspension sur les flux et les
  connexions.
- Référence : [`hecate.reactor`](../../reference/reactor/index.md).
