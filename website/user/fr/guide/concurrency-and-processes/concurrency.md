---
description: Chercher un livre auprès de plusieurs services à la fois avec fork et join, prendre la première réponse avec select, faire passer du travail par un canal à quelques workers, limiter ce que voit un service avec un sémaphore, et protéger un état partagé avec un mutex.
order: 2
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Faire du travail en même temps

*Comment faire plusieurs choses à la fois, les attendre, prendre la première réponse et partager des données entre elles en toute sécurité ?*

L’étagère à livres affiche un livre avec son titre, son auteur, son nombre de pages et sa couverture. Ces faits vivent
dans trois services, donc chaque livre demande trois requêtes. Faites l’une après l’autre, elles prennent la somme de
leurs durées. Faites en même temps, elles prennent la durée de la plus lente. Cette page le fait, puis ajoute les
autres outils du réacteur sur le même scénario : prendre la première réponse, importer de nombreux livres avec quelques
workers, et garder juste un compteur partagé.

Le code est le projet `examples/bookshelf-concurrent`. Ce n’est pas une application HTTP : c’est le travail de fond de
l’étagère à livres, et ses services sont des fakes avec une latence propre, afin que les pages puissent afficher des
résultats exacts. Dans votre projet, vous remplacez l’appel factice par une requête du
[client HTTP](../handle-real-traffic/use-the-http-client.md).

> [!NOTE] Pour aller plus loin : ce que « en même temps » veut dire ici
> Chaque calcul est une [coroutine](../../reference/glossary.md#concurrency) Lua exécutée par le
> [réacteur](../../reference/glossary.md#concurrency) du processus. Quand l’une attend le réseau, elle
> *se suspend*, et une autre s’exécute. Rien ne s’exécute en parallèle sur deux cœurs ; les attentes se recouvrent.
> [Le modèle de concurrence](concurrency-model.md) explique depuis zéro les coroutines, le réacteur et la suspension.

Chaque primitive ci-dessous s’exécute dans `reactor.run(fn)`, qui exécute `fn` dans une coroutine gérée et rend la
main une fois que `fn` et tout ce qu’elle a démarré sont terminés. Une action du serveur HTTP et chaque test
s’exécutent déjà dans l’une d’elles. En dehors, un appel qui se suspend lève `NonYieldableContextError`. Les scripts
utilisent une horloge virtuelle (`reactor.Reactor({ clock = "virtual" }):run(fn)`) : le temps saute jusqu’au minuteur
suivant, donc les durées qu’ils affichent sont exactes et identiques à chaque exécution. Dans un programme, appelez
`reactor.run`.

```mermaid
flowchart TD
    F["fork / join<br/>faire plusieurs choses, tout attendre"] --> S["scope<br/>un groupe qui échoue ensemble"]
    S --> SE["select<br/>prendre la première"]
    SE --> CH["canal + sémaphore<br/>passer du travail, le limiter"]
    CH --> M["mutex<br/>protéger un état partagé"]
```

## 1. Fork et join : interroger trois services à la fois

Les trois services sont dans `src/shelfwork/sources.lua`. Chacun a un nom, une latence et les livres qu’il connaît :

<!-- example: examples/bookshelf-concurrent/src/shelfwork/sources.lua -->
```lua
-- Three services that know something about a book, and one that is down.
-- They stand for the remote services a bookshelf asks: each call suspends for
-- the latency of the service, as a real request would, then answers.
local reactor = require("hecate.reactor")

---@class shelfwork.Source
---@field name string
---@field delay number  the latency of the service, in seconds
---@field data table<string, table>  what the service knows, by ISBN
---@field down? boolean  the service refuses connections

local sources = {}

---@type shelfwork.Source
sources.library = {
  name = "library",
  delay = 0.03,
  data = {
    ["9780441172719"] = { title = "Dune", author = "Frank Herbert" },
    ["9780141439587"] = { title = "Emma", author = "Jane Austen" },
  },
}

---@type shelfwork.Source
sources.publisher = {
  name = "publisher",
  delay = 0.01,
  data = {
    ["9780441172719"] = { pages = 412 },
    ["9780141439587"] = { pages = 474 },
  },
}

---@type shelfwork.Source
sources.covers = {
  name = "covers",
  delay = 0.02,
  data = {
    ["9780441172719"] = { cover = "https://covers.example/dune.jpg" },
  },
}

---@type shelfwork.Source
sources.archive = { name = "archive", delay = 0.01, data = {}, down = true }

--- The sources that a record is made from.
---@type shelfwork.Source[]
sources.all = { sources.library, sources.publisher, sources.covers }

--- Asks one source for an ISBN.
---@async
---@param source shelfwork.Source
---@param isbn string
---@return table? entry  what the source knows, nil when it knows nothing
function sources.fetch(source, isbn)
  reactor.sleep(source.delay)
  if source.down then error(source.name .. ": connection refused", 0) end
  return source.data[isbn]
end

return sources
```

`sources.fetch(source, isbn)` dort pendant la latence de la source, comme le ferait une vraie requête, puis répond avec
ce que la source sait de l’ISBN, ou `nil`. La bibliothèque donne le titre et l’auteur, l’éditeur le nombre de pages, le
service de couvertures l’adresse d’une image.

`reactor.fork(fn, ...)` démarre `fn(...)` comme un nouveau [calcul](../../reference/glossary.md#concurrency) et
renvoie aussitôt une [future](../../reference/glossary.md#concurrency), sans attendre. Une future est le réceptacle
d’une valeur qu’un calcul produira. `reactor.join(f1, f2, ...)` attend que chaque future soit terminée et renvoie leurs
valeurs, dans l’ordre des arguments.

```mermaid
sequenceDiagram
    participant M as records.fetch
    participant L as library
    participant P as publisher
    participant C as covers
    M->>L: fork
    M->>P: fork
    M->>C: fork
    P-->>M: pages (10 ms)
    C-->>M: couverture (20 ms)
    L-->>M: titre (30 ms)
    Note over M: join : 30 ms en tout
```

Voici la fonction de l’étagère à livres qui le fait, `src/shelfwork/records.lua` :

<!-- example: examples/bookshelf-concurrent/src/shelfwork/records.lua -->
```lua
-- The record of a book: what every source knows, merged.
local reactor = require("hecate.reactor")
local sources = require("shelfwork.sources")

---@class shelfwork.Record
---@field isbn string
---@field title? string
---@field author? string
---@field pages? integer
---@field cover? string

local records = {}

--- Asks every source about an ISBN at the same time and merges the answers.
--- The calls overlap, so the record takes as long as the slowest source, not
--- the sum of them. If a source fails, the others are cancelled and the
--- failure is raised.
---@async
---@param isbn string
---@param list? shelfwork.Source[]  the sources to ask, `sources.all` by default
---@return shelfwork.Record
function records.fetch(isbn, list)
  return reactor.scope(function(scope)
    local futures = {}
    for index, source in ipairs(list or sources.all) do
      futures[index] = scope:fork(sources.fetch, source, isbn)
    end
    local record = { isbn = isbn }
    for _, future in ipairs(futures) do
      for key, value in pairs(future:value() or {}) do record[key] = value end
    end
    return record
  end)
end

return records
```

`records.fetch` démarre un calcul par source avec `fork`, puis attend chaque future avec `future:value()` et fusionne ce
qu’elles savent en un seul enregistrement. Les trois sont démarrées avant que la première soit attendue, ce qui leur
permet de se recouvrir. Voyons maintenant le script `tour/fork_join.lua`. Lancez-le depuis le répertoire du projet avec
`hecate run tour/fork_join.lua`.

<!-- example: examples/bookshelf-concurrent/tour/fork_join.lua -->
```lua
-- Fetch the record of a book from three sources at once. Run it from the
-- project directory: `hecate run tour/fork_join.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")
local sources = require("shelfwork.sources")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbn = "9780441172719"

  -- By hand: `fork` starts a computation and returns a future at once;
  -- `join` waits for the futures and returns their values in argument order.
  local library, publisher = reactor.join(
    reactor.fork(sources.fetch, sources.library, isbn),
    reactor.fork(sources.fetch, sources.publisher, isbn))
  print(library.title, publisher.pages)
  -- Prints: Dune	412

  -- The same with every source, merged into one record.
  local started = reactor.now()
  local record = records.fetch(isbn)
  print(pretty(record))
  -- Prints: {
  --   "author": "Frank Herbert",
  --   "cover": "https://covers.example/dune.jpg",
  --   "isbn": "9780441172719",
  --   "pages": 412,
  --   "title": "Dune"
  -- }
  print(("%.2f s"):format(reactor.now() - started))
  -- Prints: 0.03 s

  -- A book that no source knows is a record with only its ISBN.
  print(pretty(records.fetch("9780140449136")))
  -- Prints: {
  --   "isbn": "9780140449136"
  -- }

  -- One source is down: the others are cancelled, and the failure is raised
  -- by the scope, after the time of the first failure, not of the slowest.
  started = reactor.now()
  local ok, err = pcall(records.fetch, isbn, { sources.library, sources.archive, sources.covers })
  print(ok, err, ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	archive: connection refused	0.01 s
end)
```

Lisez les sorties dans l’ordre :

- La première est l’usage simple : deux `fork`, un `join`. Les valeurs reviennent dans l’ordre des arguments, pas dans
  l’ordre d’arrivée des réponses (l’éditeur a répondu en premier). C’est pourquoi `library.title` est le titre.
- L’enregistrement est la fusion de trois réponses : l’auteur et le titre de la bibliothèque, les pages de l’éditeur, la
  couverture du service de couvertures. Et il a pris 0,03 s, la latence de la source la plus lente, là où l’une après
  l’autre il aurait pris 0,06 s.
- Un livre qu’aucune source ne connaît donne un enregistrement avec son seul ISBN. Une réponse manquante est `nil`, pas
  une erreur.
- Le dernier cas est le plus intéressant. La source `archive` est en panne : elle lève une erreur après 0,01 s. La
  portée que `records.fetch` a ouverte a annulé les deux autres recherches et levé cette erreur, après 0,01 s et non
  après 0,03 s. L’appelant reçoit une seule erreur, et rien ne continue de s’exécuter derrière lui.

## 2. Portées : un groupe qui réussit ou échoue ensemble

Le dernier comportement vient de `reactor.scope(fn)`, que `records.fetch` utilise. Une portée possède les calculs
démarrés avec `fork` en son sein et obéit à quatre règles. Elle ne se termine pas avant qu’ils soient tous terminés.
Quand l’un échoue, elle annule les autres et lève le premier échec. Annuler une portée annule tout ce qu’elle contient.
Et le travail qui doit lui survivre est démarré avec `reactor.detach`.

Utilisez une portée chaque fois que vous voulez traiter l’échec d’un groupe, comme le fait `records.fetch`. Un calcul
démarré avec `fork` directement dans la portée de l’appelant, en dehors de toute portée à vous, fait échouer la portée
de l’appelant quand il échoue, même si vous interceptez l’erreur de `join`.

Une future a aussi `value()` (attend son résultat, ou lève l’échec), `cancel()`, `done()` et `state()`, qui vaut l’un de
`pending`, `completed`, `failed` et `cancelled`.

> [!NOTE] Pour aller plus loin : la concurrence structurée
> Les quatre règles s’appellent la concurrence structurée : un calcul ne survit jamais au bloc de code qui l’a démarré.
> [Le modèle de concurrence](concurrency-model.md#5-scopes-concurrency-with-a-shape) explique
> pourquoi, et [Échéances et annulation](deadlines-and-cancellation.md) montre ce que laisse derrière lui un calcul
> annulé.

## 3. Select : prendre la première réponse

Parfois vous ne voulez qu’une réponse. La couverture d’un livre est sur deux miroirs, un lointain et un proche, et le
premier à répondre gagne. `reactor.select(...)` attend la première de plusieurs alternatives, renvoie sa position et sa
valeur, et annule les futures qui ont perdu. Une alternative est une future ou une opération sur un canal.

<!-- example: examples/bookshelf-concurrent/tour/select.lua -->
```lua
-- Take the first answer, and stop a loop on a signal. Run it from the project
-- directory: `hecate run tour/select.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  --- Asks one mirror of the cover service.
  local function mirror(name, delay)
    return reactor.fork(function()
      reactor.sleep(delay)
      return "cover from " .. name
    end)
  end

  -- The first mirror to answer wins; the other one is cancelled.
  local far, near = mirror("eu", 0.05), mirror("us", 0.02)
  local index, cover = reactor.select(far, near)
  print(index, cover)
  -- Prints: 2	cover from us

  -- The loser is told to stop; it stops at its next turn, not at once.
  reactor.sleep(0)
  print(far:state(), near:state())
  -- Prints: cancelled	completed

  -- A channel operation is an alternative too. This loop handles ISBNs until
  -- a stop request arrives.
  local jobs, stop = reactor.Channel(0), reactor.Channel(0)
  reactor.fork(function()
    jobs:send("9780441172719")
    jobs:send("9780141439587")
    reactor.sleep(0.01)
    stop:send("stop")
  end)
  local handled = {}
  while true do
    local which, value = reactor.select(jobs:receive_op(), stop:receive_op())
    if which == 2 then break end
    handled[#handled + 1] = value
  end
  print(table.concat(handled, ", "))
  -- Prints: 9780441172719, 9780141439587
end)
```

La première sortie dit que la deuxième alternative a gagné, avec sa valeur. Les futures montrent ce qui est arrivé à la
perdante : `cancelled`. (La perdante s’arrête à son prochain tour, pas à l’instant, c’est pourquoi le script lui en
donne un avec `reactor.sleep(0)` avant de regarder.)

La seconde partie utilise une opération sur un canal comme alternative : une boucle qui traite des ISBN jusqu’à
l’arrivée d’une demande d’arrêt. `jobs:receive_op()` et `stop:receive_op()` sont des alternatives que `select` attend
ensemble. La boucle a traité les deux ISBN, puis la demande d’arrêt l’a terminée. Une opération sur un canal ne prend
effet que si c’est celle qui est sélectionnée : un `receive_op()` perdant ne prend aucune valeur et un `send_op(v)`
perdant n’envoie rien.

Quand plusieurs alternatives sont prêtes en même temps, la première dans l’ordre des arguments gagne. L’ordre est une
priorité, pas un choix aléatoire. Pour borner la durée d’un appel, l’outil n’est pas `select` mais `reactor.deadline`,
sur la page suivante.

## 4. Canaux : faire passer du travail à quelques workers

Démarrer un calcul avec `fork` par ISBN convient pour trois services, et pas pour dix mille livres : vous poseriez dix
mille questions aux services en même temps. La forme habituelle est quelques workers qui prennent des tâches dans une
file.

Un [canal](../../reference/glossary.md#concurrency) transporte des valeurs entre coroutines.
`reactor.Channel(capacity)` contient jusqu’à `capacity` valeurs. `send` se suspend tant que le canal est plein, donc un
producteur rapide attend des workers lents : c’est la [contre-pression](../../reference/glossary.md#concurrency).
`receive` se suspend tant qu’il est vide. Avec une capacité de 0, chaque `send` attend un `receive`. `close()` termine
le canal : les récepteurs prennent d’abord ce qui est encore dans le tampon, puis `receive` lève `ClosedChannelError`,
de même qu’un `send` sur un canal fermé.

Voici `src/shelfwork/importer.lua` :

<!-- example: examples/bookshelf-concurrent/src/shelfwork/importer.lua -->
```lua
-- The importer: fetches the records of many ISBNs with a few workers.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")

local importer = {}

--- Fetches the record of each ISBN, `workers` at a time. A producer sends the
--- ISBNs through a channel with room for two, so it waits when the workers
--- are busy; each worker takes the next ISBN when it is free.
---@async
---@param isbns string[]
---@param workers integer
---@param on_done? fun(record: shelfwork.Record)  called as each record is ready
---@return shelfwork.Record[] records  in the order of `isbns`
function importer.run(isbns, workers, on_done)
  local jobs = reactor.Channel(2)
  local result = {}
  reactor.scope(function(scope)
    scope:fork(function()
      for index, isbn in ipairs(isbns) do jobs:send({ index = index, isbn = isbn }) end
      jobs:close()
    end)
    for _ = 1, workers do
      scope:fork(function()
        while true do
          local ok, job = pcall(jobs.receive, jobs)
          if not ok then
            -- Closed and drained: the work is over. Anything else is a failure.
            if core.is_instance_of(job, core.ClosedChannelError) then return end
            error(job, 0)
          end
          result[job.index] = records.fetch(job.isbn)
          if on_done then on_done(result[job.index]) end
        end
      end)
    end
  end)
  return result
end

return importer
```

Un calcul envoie les ISBN et ferme le canal. `workers` calculs bouclent : prendre une tâche, chercher l’enregistrement,
le ranger à la position de la tâche. Quand le canal est fermé et vide, `receive` lève `ClosedChannelError`, et le worker
se termine. Toute autre erreur est un vrai échec et est levée de nouveau, pour que la portée la traite. La portée se
termine quand tout le monde a terminé, et `importer.run` renvoie les enregistrements dans l’ordre des ISBN, quel que
soit l’ordre dans lequel les workers ont fini.

<!-- example: examples/bookshelf-concurrent/tour/importer.lua -->
```lua
-- Import many records with a few workers, and limit what a service sees. Run
-- it from the project directory: `hecate run tour/importer.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local importer = require("shelfwork.importer")
local sources = require("shelfwork.sources")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbns = { "9780441172719", "9780141439587", "9780141439518", "9780140449136" }

  -- Four records, two workers at a time: two rounds of 0.03 s.
  local started = reactor.now()
  local finished = {}
  local imported = importer.run(isbns, 2, function(record)
    finished[#finished + 1] = record.isbn
  end)
  print(("%.2f s"):format(reactor.now() - started))
  -- Prints: 0.06 s
  print(table.concat(finished, ", "))
  -- Prints: 9780441172719, 9780141439587, 9780141439518, 9780140449136
  for index, record in ipairs(imported) do
    print(index, record.isbn, record.title or "(unknown)")
  end
  -- Prints: 1	9780441172719	Dune
  -- 2	9780141439587	Emma
  -- 3	9780141439518	(unknown)
  -- 4	9780140449136	(unknown)

  -- A semaphore bounds how many computations are inside a section at once:
  -- the library accepts two requests at a time, and five are made.
  local permits = reactor.Semaphore(2)
  local inside, peak = 0, 0
  started = reactor.now()
  local futures = {}
  for n = 1, 5 do
    futures[n] = reactor.fork(function()
      local permit <close> = permits:acquire()
      inside = inside + 1
      peak = math.max(peak, inside)
      sources.fetch(sources.library, isbns[1])
      inside = inside - 1
    end)
  end
  reactor.join(table.unpack(futures))
  print(("at most %d at once, %.2f s"):format(peak, reactor.now() - started))
  -- Prints: at most 2 at once, 0.09 s
end)
```

Quatre livres avec deux workers prennent deux tours de 0,03 s : 0,06 s, contre 0,12 s un par un et 0,03 s avec les
quatre en même temps. Les workers ont fini les ISBN dans cet ordre, et les enregistrements reviennent dans l’ordre de
la liste, avec le titre quand une source connaissait le livre. Vous choisissez le nombre de workers : c’est le nombre de
questions que vos services voient à la fois.

La seconde partie du script est l’autre façon de limiter ce nombre. Un [sémaphore](../../reference/glossary.md#concurrency)
compte des unités. `reactor.Semaphore(2)` en a deux ; `permits:acquire()` en attend une et renvoie un permis, et
`local permit <close> = ...` le rend à la fin du bloc, par retour ou par erreur. Cinq recherches sont passées par un
sémaphore de deux : jamais plus de deux à la fois, et trois tours de 0,03 s, donc 0,09 s. Utilisez un canal quand le
travail passe par une équipe fixe, et un sémaphore quand n’importe quel calcul peut faire le travail mais que seuls
quelques-uns à la fois peuvent être dans une section.

## 5. Un mutex : protéger un état partagé

Le réacteur exécute un calcul à la fois, donc le code entre deux points de suspension n’est jamais entrelacé avec un
autre code. Une séquence qui se suspend au milieu n’est pas sûre : un autre calcul peut s’exécuter là et modifier le
même état. Voici deux membres qui empruntent le dernier exemplaire d’un livre.

<!-- example: examples/bookshelf-concurrent/tour/lending.lua -->
```lua
-- Two members borrow the last copy of a book. Run it from the project
-- directory: `hecate run tour/lending.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local copies = 1
  local lent = {}

  -- Check the stock, check the member's card with another service, then take
  -- the copy. The second step suspends, and another member can run there.
  local function lend(member)
    if copies > 0 then
      reactor.sleep(0.01) -- a suspension point
      copies = copies - 1
      lent[#lent + 1] = member
    end
  end

  reactor.join(reactor.fork(lend, "ada"), reactor.fork(lend, "grace"))
  print(copies, table.concat(lent, ", "))
  -- Prints: -1	ada, grace

  -- The same, with the whole sequence under a mutex: one member at a time.
  copies, lent = 1, {}
  local mutex = reactor.Mutex()
  local function lend_exclusively(member)
    local permit <close> = mutex:lock() -- released when the function ends
    lend(member)
  end

  reactor.join(reactor.fork(lend_exclusively, "ada"), reactor.fork(lend_exclusively, "grace"))
  print(copies, table.concat(lent, ", "))
  -- Prints: 0	ada
end)
```

La première sortie est fausse, et c’est toute la leçon. Les deux membres ont vu `copies > 0`, les deux ont attendu la
vérification de leur carte (un point de suspension), et les deux ont pris un exemplaire : le stock est de -1 et deux
membres détiennent l’unique exemplaire. Personne n’a levé d’erreur. La seconde sortie utilise un
[mutex](../../reference/glossary.md#concurrency). `mutex:lock()` attend que le mutex soit libre et renvoie un permis,
et une variable `<close>` le libère à la fin de la fonction, par retour ou par erreur. La vérification et la mise à
jour forment maintenant une séquence exclusive : Ada obtient l’exemplaire, Grace n’en trouve aucun. Les calculs en attente
obtiennent le mutex dans l’ordre d’arrivée.

Préférez les conceptions qui n’ont pas besoin de verrou :

- gardez l’état local à une requête, ou dans un service à portée du conteneur
  ([Utiliser le conteneur](../handle-real-traffic/use-the-container.md)) ;
- donnez l’état à un seul calcul et envoyez-lui des messages par un canal ;
- ne vous suspendez pas au milieu d’une séquence lecture-modification-écriture.

L’état d’un processus n’est pas partagé avec les autres [workers](../../reference/glossary.md#concurrency) d’un
serveur multiprocessus : ce sur quoi plusieurs processus doivent s’accorder, comme le stock d’un livre, a sa place dans
une base de données.

Pour attendre qu’une condition devienne vraie, `reactor.Monitor()` donne un [moniteur](../../reference/glossary.md#concurrency)
et ses conditions. Un calcul réveillé doit tester sa condition de nouveau dans une boucle `while`, parce qu’un autre
calcul a pu la modifier avant lui.

## 6. Pièges

- **Un calcul détaché survit à sa portée.** `reactor.detach(fn)` démarre `fn` dans la portée de l’application. Son
  échec ne se voit que par sa future, ou par l’option `on_unobserved_failure` du réacteur quand rien ne l’attend.
  Utilisez-le pour le travail qui doit survivre à la requête, et seulement pour cela.
- **Un long calcul retient le fil.** La concurrence fait se recouvrir les attentes. Une boucle qui calcule pendant une
  seconde arrête tous les autres calculs. Voir [Déléguer le travail lié au processeur](offload-cpu-bound-work.md).
- **Certains appels ne peuvent pas se suspendre.** La fonction de comparaison de `table.sort`, la fonction de
  remplacement de `string.gsub`, certaines métaméthodes et un module en cours de chargement par `require` ne le
  peuvent pas. Un appel qui se suspend à ces endroits lève `NonYieldableContextError`.
- **Le nettoyage dans une portée annulée ne peut pas se suspendre**, sauf s’il s’exécute dans `reactor.shield`. Voir
  [Exécuter un nettoyage pendant qu’une portée est annulée](deadlines-and-cancellation.md#3-run-cleanup-while-a-scope-is-cancelled).

## Pour aller plus loin

- [Échéances et annulation](deadlines-and-cancellation.md) : la recherche est trop lente. Bornez-la, et sachez ce que
  laisse derrière elle chaque opération annulée.
- [Déléguer le travail lié au processeur](offload-cpu-bound-work.md) : la partie lente est un calcul, pas une attente.
- [Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md) : utiliser plusieurs
  cœurs avec plusieurs processus.
- [Le modèle de concurrence](concurrency-model.md) : le tableau derrière ces primitives, si vous êtes venu ici d’abord.
- Référence : [`hecate.reactor`](../../reference/reactor/index.md).
