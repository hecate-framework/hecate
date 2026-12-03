---
description: Garder le réacteur au service des autres clients pendant qu’un long calcul s’exécute - empreinte d’un catalogue sur le groupe de fils de libuv avec reactor.offload, écrire une fonction autonome, savoir quelles valeurs traversent et lesquelles non, traiter ses erreurs et dimensionner le groupe.
order: 4
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Déléguer le travail lié au processeur

*Une partie de mon code calcule longtemps. Comment l’empêcher de geler tous les autres clients ?*

La suspension partage le processeur pendant qu’un calcul *attend*. Un calcul qui *calcule* n’attend pas : il retient le
fil jusqu’à ce qu’il ait fini. L’étagère à livres a de tels travaux : calculer l’empreinte de chaque livre d’un
catalogue, hacher un mot de passe, compresser un export, analyser un gros document. Pendant que l’un d’eux s’exécute,
aucune autre requête du processus n’avance. Cette page montre comment déplacer ce travail vers un autre fil avec
`reactor.offload`, et ce que coûte ce déplacement : la fonction doit voyager seule, et ce qu’elle reçoit et renvoie est
copié.

Le code est le projet `examples/bookshelf-concurrent`. Ses scripts, ici, s’exécutent sur l’horloge réelle, parce que le
groupe de fils le fait.

> [!NOTE] Pour aller plus loin : pourquoi un seul fil
> Un processus hecate exécute un [réacteur](../../reference/glossary.md#concurrency) sur un fil. Les calculs se
> relaient, et un tour ne se termine que quand le calcul [se suspend](../../reference/glossary.md#concurrency). Un
> calcul qui n’attend jamais ne termine donc jamais son tour.
> [Le modèle de concurrence](concurrency-model.md#4-suspension-points) explique les tours et les points de
> suspension.

```mermaid
sequenceDiagram
    participant R as Fil du réacteur
    participant P as Fil du groupe
    Note over R: les autres clients sont servis
    R->>P: offload(fingerprint_all, books)
    Note over R: l’appelant est suspendu,<br/>le réacteur continue
    Note over P: le calcul s’exécute
    P-->>R: le résultat, copié
    Note over R: l’appelant reprend
```

## 1. Déplacer un calcul vers le groupe de fils

`reactor.offload(fn, ...)` exécute `fn(...)` sur un fil du groupe de fils de libuv, et renvoie ses résultats. Il
suspend l’appelant, comme tout appel qui attend, donc le réacteur continue d’exécuter les autres calculs. Appelez-le
dans `reactor.run`.

`tour/offload.lua` calcule l’empreinte de deux livres : le hachage FNV-1a de leur texte, mélangé 100 000 fois pour
alourdir le travail. Il exécute d’abord le travail sur le fil du réacteur, puis sur le groupe, avec un métronome qui
compte les tours que le réacteur lui donne. Lancez-le depuis le répertoire du projet avec
`hecate run tour/offload.lua`.

<!-- example: examples/bookshelf-concurrent/tour/offload.lua -->
```lua
-- Fingerprint the books of a catalogue: CPU-bound work, on the reactor thread
-- and then on the thread pool. Run it from the project directory:
-- `hecate run tour/offload.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

--- A fingerprint of each book: the FNV-1a hash of its text, mixed `rounds`
--- times to make the work worth a thread. It captures nothing from the
--- surrounding code, so it can run in another Lua state: everything it needs
--- is an argument.
---@param books { isbn: string, title: string }[]
---@param rounds integer
---@return table<string, string> fingerprints  by ISBN
local function fingerprint_all(books, rounds)
  local result = {}
  for _, book in ipairs(books) do
    local text = book.isbn .. "|" .. book.title
    local hash = 0xcbf29ce484222325
    for _ = 1, rounds do
      for index = 1, #text do
        hash = (hash ~ text:byte(index)) * 0x100000001b3
      end
    end
    result[book.isbn] = ("%016x"):format(hash)
  end
  return result
end

local books = {
  { isbn = "9780441172719", title = "Dune" },
  { isbn = "9780141439587", title = "Emma" },
}
local ROUNDS = 100000

reactor.run(function()
  -- A ticker that counts the turns the reactor gives it. It runs whenever
  -- the main computation waits.
  local ticks = 0
  local ticker = reactor.fork(function()
    while true do
      reactor.sleep(0.001)
      ticks = ticks + 1
    end
  end)
  reactor.sleep(0.01)

  -- On the reactor thread: nothing else runs until the function returns.
  ticks = 0
  local inline = fingerprint_all(books, ROUNDS)
  print(("on the reactor: the ticker ran %d times meanwhile"):format(ticks))
  -- Prints: on the reactor: the ticker ran 0 times meanwhile

  -- On the thread pool: the caller waits, the reactor goes on.
  ticks = 0
  local offloaded = reactor.offload(fingerprint_all, books, ROUNDS)
  print(("on the pool: the ticker ran meanwhile: %s"):format(ticks > 0 and "yes" or "no"))
  -- Prints: on the pool: the ticker ran meanwhile: yes
  ticker:cancel()

  -- The same result: the table of results was copied back.
  print(pretty(offloaded))
  -- Prints: {
  --   "9780141439587": "e69d4db3c4909625",
  --   "9780441172719": "8bb20854a8aa05a5"
  -- }
  print(offloaded["9780441172719"] == inline["9780441172719"])
  -- Prints: true
end)
```

Lisez les sorties dans l’ordre :

- Sur le fil du réacteur, **le métronome s’est exécuté 0 fois**. Pendant toute la durée du calcul, rien d’autre ne s’est
  exécuté. Dans un serveur, c’est chaque client gelé.
- Sur le groupe, **le métronome s’est exécuté entre-temps** : le réacteur était libre. L’appelant était suspendu sur
  `offload`, comme il le serait sur une lecture de socket.
- Le résultat est une table d’empreintes, copiée depuis l’autre fil, et elle est égale à ce que le fil du réacteur a
  calculé : le travail est le même, seul son lieu a changé.

## 2. Écrire une fonction autonome

La fonction s’exécute dans un état Lua séparé, avec un environnement neuf à chaque appel. Elle voit les bibliothèques
standard et `require`. Elle ne voit rien de votre programme : aucune de vos globales, aucun module que vous avez
chargé, aucun réacteur.

La fonction voyage jusqu’au groupe sous forme de bytecode. Les variables locales qu’elle capture dans le code qui
l’entoure (ses *upvalues*) ne voyagent pas avec elle. `offload` refuse donc une fonction qui capture autre chose que
l’environnement global, et lève une `ArgumentError` qui nomme la variable. Ce dont la fonction a besoin arrive en
argument. C’est pourquoi `fingerprint_all` dans le script prend `books` et `rounds`, et définit ses auxiliaires à
l’intérieur.

Pour utiliser un module sur le groupe, faites-en un `require` dans la fonction. Le fil du groupe cherche dans les
chemins des variables d’environnement `LUA_PATH` et `LUA_CPATH`, pas dans un `package.path` que votre programme a
modifié en cours d’exécution.

Trois règles en découlent :

- la fonction ne doit rien appeler qui se suspende ;
- une globale qu’elle affecte disparaît avec l’appel ;
- elle ne doit pas modifier les tables de la bibliothèque standard, que partage chaque appel suivant sur ce fil.

## 3. Savoir ce qui traverse et ce qui ne traverse pas

Les arguments et les résultats sont **copiés** d’un état Lua à l’autre. Les valeurs qui peuvent traverser sont :

- `nil`, les booléens et les chaînes, de toute longueur et avec n’importe quels octets ;
- les nombres : un entier reste un entier, un flottant reste un flottant ;
- les tables simples de ces valeurs : sans métatable, avec des clés booléennes, numériques ou chaînes, sans cycle, sur
  100 niveaux d’imbrication au plus.

Une table atteinte deux fois est copiée deux fois. Il n’y a pas de limite au nombre d’arguments ou de résultats, et
`nil` garde sa place. Une fonction, une coroutine, un userdata, ou une table avec une métatable (une instance de
classe) ne peut pas traverser.

`tour/offload_rules.lua` montre chaque règle, et ce que voit l’appelant quand elle est enfreinte.

<!-- example: examples/bookshelf-concurrent/tour/offload_rules.lua -->
```lua
-- What an offloaded function may capture, receive and return, and how its
-- failures arrive. Run it from the project directory:
-- `hecate run tour/offload_rules.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.run(function()
  -- A function that uses a local of the code around it cannot travel: the
  -- pool thread has no such variable. It is refused before anything runs.
  local rounds = 3
  local ok, err = pcall(reactor.offload, function() return rounds end)
  print(ok, core.name(err))
  -- Prints: false	ArgumentError
  print(err.message:match("captures the local variable %w+"))
  -- Prints: captures the local variable rounds

  -- Pass it as an argument.
  print(reactor.offload(function(n) return n * 2 end, rounds))
  -- Prints: 6

  -- Plain tables are copied, in and out: the pool never sees your table.
  local shelf = { { title = "Dune", pages = 412 }, { title = "Emma", pages = 474 } }
  local total = reactor.offload(function(list)
    local sum = 0
    for _, book in ipairs(list) do sum = sum + book.pages end
    list[1].title = "changed on the pool"
    return sum
  end, shelf)
  print(total, shelf[1].title)
  -- Prints: 886	Dune

  -- An instance of a class has a metatable: it does not cross.
  local Book = core.class("Book")
  core.finalise(Book)
  ok, err = pcall(reactor.offload, function(book) return book end, Book())
  print(ok, core.name(err))
  -- Prints: false	ArgumentError

  -- An error of the function reaches the caller as an `OffloadError`.
  ok, err = pcall(reactor.offload, function() error("corrupt catalogue", 0) end)
  print(core.name(err), err.context.reason, err.message)
  -- Prints: OffloadError	raised	reactor.offload: corrupt catalogue
end)
```

Lisez-le dans l’ordre :

1. Une fonction qui utilise `rounds`, une variable locale du code qui l’entoure, est refusée avant que rien ne
   s’exécute. Le message nomme la variable. Le remède est l’argument :
   `reactor.offload(function(n) return n * 2 end, rounds)`.
2. La fonction a modifié `list[1].title` et renvoyé une somme. Le `shelf[1].title` de l’appelant vaut toujours
   `"Dune"` : le groupe a travaillé sur une copie, donc il ne peut pas modifier vos données et vous ne pouvez pas
   partager de données avec lui. Ce que vous voulez récupérer, vous le renvoyez.
3. Une instance de classe ne traverse pas, ni en argument ni en résultat. Transformez-la en une table simple de ce dont
   la fonction a besoin (le `represent` d’un schéma le fait pour les instances d’un schéma lié à une classe) et
   reconstruisez l’instance au retour.
4. Une erreur dans la fonction atteint l’appelant sous la forme de `reactor.OffloadError`, dont le `context.reason` vaut
   `"raised"`. Le message est `reactor.offload:` suivi du message d’origine. Le contexte a aussi `traceback`, la trace
   d’appels sur le fil du groupe, et `code`, le code d’une erreur de hecate. L’objet d’erreur d’origine reste sur le
   groupe.

Deux autres raisons existent : `"result"` (un résultat ne peut pas être copié) et `"pool_thread"` (le fil du groupe
lui-même a échoué : la fonction ne peut pas y être chargée, ou les arguments ne peuvent pas être décodés).

## 4. Borner le travail, pas seulement l’attente

Une fonction qui attend dans la file (section 5) n’est jamais démarrée si son appelant est annulé, par
`reactor.deadline` ou par sa portée. Une fonction qui s’exécute déjà ne peut pas être interrompue :

- son appelant est libéré aussitôt, et le résultat tardif est écarté ;
- le fil du groupe reste occupé jusqu’à ce que la fonction rende la main ;
- `reactor.run` ne rend pas la main avant que la fonction l’ait fait.

Une échéance protège donc l’appelant, pas le groupe. Donnez à un long travail sa propre limite : une taille d’entrée
maximale, ou un nombre de tours. Voir [Échéances et annulation](deadlines-and-cancellation.md).

## 5. Dimensionner le groupe

Le groupe a 4 fils par défaut. Il est partagé avec le système de fichiers et avec la résolution de noms. Pour que le
travail délégué ne prenne jamais tous les fils, 3 fonctions au plus s’exécutent à la fois sur le groupe : la taille du
groupe moins un. Les appels suivants attendent dans une file et démarrent dans l’ordre d’arrivée. Changez la limite avec
l’option `max_offloads` du réacteur :

```lua
reactor.Reactor({ max_offloads = 2 }):run(main)
```

La taille du groupe est fixée à sa première utilisation, et ses fils ne se terminent jamais. Un programme qui délègue
beaucoup règle la variable d’environnement `UV_THREADPOOL_SIZE` (de 1 à 1024) avant de démarrer. La limite par défaut
la suit.

## 6. Quand cela en vaut la peine

Un appel copie ses arguments et ses résultats et charge la fonction sur le fil du groupe. Un aller-retour coûte des
dizaines de microsecondes, et copier une grande table coûte du temps sur le fil du réacteur, proportionnel à sa taille.
Déléguez du travail d’une milliseconde ou plus, et laissez les fonctions courtes où elles sont. L’empreinte d’un livre
est trop petite pour être déléguée une à une : déléguez le catalogue entier, comme le fait le script.

Ce que la fonction alloue reste dans l’état Lua du fil du groupe après son retour, jusqu’à ce que ce fil exécute de
nouveau du Lua. Un programme peut retenir jusqu’à la taille du groupe fois le pic d’allocation d’un appel. Une fonction
qui construit de grosses données abandonne ses références vers elles, puis appelle `collectgarbage()`, avant de rendre
la main.

Quand un cœur ne suffit pas même avec le groupe, la réponse est plus de processus, chacun avec son propre réacteur :
[Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md).

## Pour aller plus loin

- [Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md) : quand le travail est un
  programme à part entière, ou que vous voulez plus de cœurs pour tout le serveur.
- [Échéances et annulation](deadlines-and-cancellation.md) : ce que laisse derrière lui un `offload` annulé, et les
  limites que vous posez autour.
- [Concurrence](concurrency.md) : les primitives qui exécutent plusieurs délégations à la fois, comme quelques workers
  sur un canal.
- [Le modèle de concurrence](concurrency-model.md) : la raison d’être d’offload.
- Référence : [`hecate.reactor`](../../reference/reactor/index.md).
