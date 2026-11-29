---
description: Exécuter des fonctions Lua liées au processeur sur le groupe de fils de libuv avec reactor.offload, pour que le réacteur continue de servir les autres calculs.
hecate: "0.x"
lua: "5.5"
order: 15
source_revision: 127cb3d2f023c24467492b8959dd7bc7bc0390d7
---

# Déléguer le travail lié au processeur au groupe de fils

Ce guide montre comment exécuter un long calcul hors du fil du réacteur avec `reactor.offload`. Il est écrit pour
hecate 0.x et Lua 5.5.

Le [réacteur](../reference/glossary.md#concurrency) (*reactor*), le démultiplexeur d’événements de `hecate.reactor`,
exécute tous les calculs sur un seul fil. Un calcul qui travaille longtemps sans
[se suspendre](../reference/glossary.md#concurrency), c’est-à-dire sans rendre la main au réacteur, arrête tous les
autres calculs jusqu’à sa fin. Hacher un mot de passe, compresser un fichier et analyser un gros document sont de
tels calculs.

`reactor.offload(fn, ...)` exécute à la place une telle fonction sur le groupe de fils de libuv, et ne suspend que
l’appelant. Appelez-le dans `reactor.run`, comme tout appel qui suspend.

## Exécuter une fonction sur le groupe

`offload` prend la fonction et ses arguments, et renvoie les résultats de la fonction :

<!-- example: packages/reactor/examples/hecate.reactor.offload.lua -->
```lua
-- A CPU-bound function runs on the libuv thread pool while the reactor
-- keeps serving other computations. The function is self-contained: what
-- it needs arrives as arguments, and its results are copied back.
local reactor = require("hecate.reactor")

reactor.run(function()
  local ticks = 0
  local ticker = reactor.fork(function()
    while true do
      reactor.sleep(0.001)
      -- Counted after a completed sleep: the reactor was free meanwhile.
      ticks = ticks + 1
    end
  end)
  local count, largest = reactor.offload(function(limit)
    -- The primes below `limit`, by trial division: deliberately slow work.
    local primes = {}
    for n = 2, limit do
      local prime = true
      for d = 2, math.floor(math.sqrt(n)) do
        if n % d == 0 then prime = false; break end
      end
      if prime then primes[#primes + 1] = n end
    end
    return #primes, primes[#primes]
  end, 200000)
  ticker:cancel()
  print(("%d primes, the largest is %d, the reactor ticked: %s"):format(count, largest, tostring(ticks > 0)))
end)
-- Prints: 17984 primes, the largest is 199999, the reactor ticked: true
```

Pendant le calcul des nombres premiers, le métronome (`ticker`) continue de tourner sur le fil du réacteur.

La fonction s’exécute dans l’état Lua séparé d’un fil du groupe, avec un environnement neuf à chaque appel. Elle voit
les bibliothèques standard et `require`. Elle ne voit rien du fil du réacteur : aucune de vos globales, aucun module
chargé, aucun réacteur.

Trois règles en découlent :

- la fonction ne doit rien appeler qui suspende ;
- une globale qu’elle assigne disparaît avec l’appel ;
- elle ne doit pas modifier les tables des bibliothèques standard, que tous les appels suivants sur ce fil partagent.

## Écrire une fonction autonome

La fonction voyage vers le fil du groupe sous forme de bytecode. Les variables locales qu’elle capture dans le code
environnant (ses upvalues) ne voyagent pas avec elle.

`offload` refuse donc une fonction qui capture autre chose que l’environnement global. Il lève une `ArgumentError` qui
nomme la variable. Passez plutôt la valeur en argument :

```lua
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.run(function()
  local rounds = 10
  local ok, err = pcall(reactor.offload, function() return rounds end)
  print(ok, core.name(err))
  -- Prints: false	ArgumentError
  print(reactor.offload(function(n) return n * 2 end, rounds))
  -- Prints: 20
end)
```

Pour utiliser un module sur le fil du groupe, faites-en le `require` dans la fonction. Le fil du groupe cherche dans
les chemins des variables d’environnement `LUA_PATH` et `LUA_CPATH`. Il ne voit pas un `package.path` que votre
programme a modifié en cours d’exécution.

## Savoir ce qui traverse

Les arguments et les résultats sont copiés d’un état Lua à l’autre. Ces valeurs peuvent traverser :

- `nil`, les booléens et les chaînes, de toute longueur et avec n’importe quels octets ;
- les nombres : un entier reste un entier, et un flottant reste un flottant ;
- les tables simples construites avec elles. Une table simple n’a pas de métatable, ses clés sont des booléens, des
  nombres ou des chaînes, elle ne se contient pas elle-même, et elle a au plus 100 niveaux d’imbrication.

```lua
local reactor = require("hecate.reactor")

reactor.run(function()
  local copy = reactor.offload(function(t) return t end, { 1, { 2.0 }, "x" })
  print(math.type(copy[1]), math.type(copy[2][1]), copy[3])
  -- Prints: integer	float	x
  print(reactor.offload(function(...) return select("#", ...) end, 1, nil, 3))
  -- Prints: 3
end)
```

Le nombre d’arguments ou de résultats n’est pas limité, et les valeurs `nil` gardent leur place, comme le montre le
second appel.

Une table atteinte deux fois est copiée deux fois : les copies sont des tables distinctes.

Certaines valeurs ne peuvent pas traverser : une fonction, une coroutine, un userdata, ou une table avec une
métatable (une instance de classe, par exemple).

- Comme argument, une telle valeur lève `ArgumentError` avant que rien ne s’exécute.
- Comme résultat, elle lève `reactor.OffloadError`.

## Gérer les erreurs

Une erreur levée par la fonction parvient à l’appelant sous forme de `reactor.OffloadError`, avec `err.context.reason`
valant `"raised"` :

```lua
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.run(function()
  local ok, err = pcall(reactor.offload, function()
    error("corrupt input", 0)
  end)
  print(core.name(err), err.context.reason)
  -- Prints: OffloadError	raised
  print(err.message)
  -- Prints: reactor.offload: corrupt input
end)
```

Le message commence par `reactor.offload:`, suivi du message d’origine. Pour un objet d’erreur, c’est son champ
`message`. Une chaîne levée avec une position la garde : `reactor.offload: app.lua:12: corrupt input`.

Le contexte porte deux champs de plus :

- `err.context.traceback` contient la trace d’appels sur le fil du groupe ;
- `err.context.code` garde le code d’une erreur hecate.

L’objet d’erreur d’origine reste sur le fil du groupe.

Deux autres raisons existent :

- `"result"` : un résultat ne peut pas être copié ;
- `"pool_thread"` : le fil du groupe lui-même a échoué. La fonction ne peut pas y être chargée, ou les arguments ne
  peuvent pas être décodés.

## Borner le travail, pas seulement l’attente

Une fonction qui attend dans la file (voir plus bas) n’est jamais démarrée si son appelant est
[annulé](../reference/glossary.md#concurrency), par `reactor.deadline` ou par sa
[portée](../reference/glossary.md#concurrency), la région qui possède les calculs démarrés avec `fork` dans elle.

Une fonction qui s’exécute déjà sur le groupe ne peut pas être interrompue :

- son appelant est libéré aussitôt, et le résultat est écarté à son arrivée ;
- le fil du groupe reste occupé jusqu’au retour de la fonction ;
- `reactor.run` ne retourne pas avant la fonction.

Donnez au travail long sa propre limite, par exemple une taille d’entrée maximale ou un nombre de tours.

## Dimensionner le groupe

Le groupe a 4 fils par défaut. Il est partagé avec le système de fichiers et la résolution de noms.

Pour que le travail délégué ne prenne jamais tous les fils, au plus 3 fonctions s’exécutent sur le groupe à la fois :
la taille du groupe moins un. Les appels suivants attendent dans une file et démarrent dans l’ordre d’arrivée.
Changez la limite avec l’option `max_offloads` du réacteur :

```lua
reactor.Reactor({ max_offloads = 2 }):run(main)
```

La taille du groupe est fixée à sa première utilisation, et ses fils ne se terminent jamais. Un programme qui délègue
beaucoup définit la variable d’environnement `UV_THREADPOOL_SIZE` (de 1 à 1024) avant de démarrer. La limite par
défaut la suit.

### Ne déléguer que le travail long

Chaque appel copie ses arguments et ses résultats, et charge la fonction sur le fil du groupe. Un aller-retour coûte
quelques dizaines de microsecondes. Copier une grande table coûte du temps sur le fil du réacteur, proportionnel à sa
taille.

Déléguez le travail d’une milliseconde ou plus, et gardez les fonctions courtes sur le fil du réacteur.

### Libérer la mémoire sur le fil du groupe

Ce que la fonction alloue reste dans l’état Lua du fil du groupe après son retour, jusqu’à ce que ce fil exécute de
nouveau du Lua. Un programme peut retenir jusqu’à la taille du groupe fois le pic d’allocation d’un appel.

Une fonction qui construit de grosses données les abandonne avant de retourner : elle efface ses références vers ces
données, puis appelle `collectgarbage()`.

## Voir aussi

- [Concurrence](concurrency.md) : échéances, portées et annulation.
- [Le modèle de concurrence](../explanation/concurrency-model.md) : pourquoi un seul réacteur, et des processus pour
  plusieurs cœurs.
- Référence : [`hecate.reactor`](../reference/reactor/index.md)
