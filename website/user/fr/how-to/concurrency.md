---
description: Exécuter du travail en concurrence avec hecate.reactor - fork et join, portées, select, échéances, canaux, et un mutex pour protéger l’état partagé entre des points de suspension.
hecate: "0.x"
lua: "5.5"
order: 18
source_revision: 127cb3d2f023c24467492b8959dd7bc7bc0390d7
---

# Concurrence : fork, join, select, échéances, canaux et état partagé

Ce guide montre les primitives de concurrence de `hecate.reactor` sur de petites tâches. Il est écrit pour hecate 0.x
et Lua 5.5. Pour le modèle qui les sous-tend, lisez [Le modèle de concurrence](../explanation/concurrency-model.md).

Chaque primitive ci-dessous s’exécute dans `reactor.run(fn)`, qui exécute `fn` dans une
[coroutine](../reference/glossary.md#concurrency) gérée et retourne quand elle et tout ce qu’elle a démarré sont
terminés. Une action de `hecate.http.Server` ou d’une `Application` s’exécute déjà dans l’une d’elles. En dehors
d’une coroutine gérée, une primitive lève `NonYieldableContextError`.

## Exécuter des calculs en même temps

`reactor.fork(fn, ...)` démarre un [calcul](../reference/glossary.md#concurrency) (*computation*) et renvoie aussitôt
une [future](../reference/glossary.md#concurrency) (*future*). `reactor.join(f1, f2, ...)` attend chaque future et
renvoie leurs premières valeurs, dans l’ordre des arguments.

<!-- example: packages/reactor/examples/hecate.reactor.join.lua -->
```lua
-- Fork computations, then join them: `join` returns their values in
-- argument order. Inside a scope, a computation that fails cancels its
-- siblings, and the scope raises the failure once every child has ended.
local reactor = require("hecate.reactor")

local function fetch(name, seconds)
  reactor.sleep(seconds) -- stands for a request to another service
  return name .. " ready"
end

reactor.run(function()
  local users = reactor.fork(fetch, "users", 0.02)
  local orders = reactor.fork(fetch, "orders", 0.01)
  print(reactor.join(users, orders))
  -- Prints: users ready	orders ready

  local slow
  local ok, err = pcall(reactor.scope, function(scope)
    slow = scope:fork(fetch, "report", 10)
    local failing = scope:fork(function()
      reactor.sleep(0.01)
      error("no stock", 0)
    end)
    return reactor.join(slow, failing)
  end)
  print(ok, err, slow:state())
  -- Prints: false	no stock	cancelled
end)
```

Les deux récupérations de la première partie se chevauchent : le `join` prend environ 20 millisecondes, pas 30.

Un calcul appartient à la [portée](../reference/glossary.md#concurrency) (*scope*) qui s’exécutait quand il a été
démarré. `reactor.scope(fn)` ouvre une portée propre et ne retourne que lorsque tous les calculs démarrés dedans sont
terminés. Quand l’un échoue, la portée annule les autres et lève le premier échec, comme le montre la seconde partie de
l’exemple. Utilisez une portée dès que vous voulez traiter l’échec d’un groupe : l’échec d’un calcul démarré
directement dans une portée extérieure fait échouer cette portée extérieure, même si vous interceptez l’erreur de
`join`.

Une future a aussi `value()` (attend son résultat), `cancel()`, `done()` et `state()`, l’un de `pending`,
`completed`, `failed` et `cancelled`.

## Attendre le premier résultat

`reactor.select(...)` attend la première de plusieurs alternatives, renvoie sa position et sa valeur, et annule les
futures perdantes. Une alternative est une future ou une opération sur un canal.

<!-- example: packages/reactor/examples/hecate.reactor.select.lua -->
```lua
-- `select` waits for the first of several alternatives and cancels the
-- futures that lost. `deadline` bounds a computation in time.
local core = require("hecate.core")
local reactor = require("hecate.reactor")

local function fetch(name, seconds)
  reactor.sleep(seconds)
  return name
end

reactor.run(function()
  -- The first mirror to answer wins; the other one is cancelled.
  local index, value = reactor.select(
    reactor.fork(fetch, "mirror-a", 0.05),
    reactor.fork(fetch, "mirror-b", 0.01))
  print(index, value)
  -- Prints: 2	mirror-b

  -- A channel operation is an alternative too: here, a stop request.
  local jobs, stop = reactor.Channel(0), reactor.Channel(0)
  reactor.fork(function() stop:send("stop") end)
  print(reactor.select(jobs:receive_op(), stop:receive_op()))
  -- Prints: 2	stop

  -- `deadline` returns the results of the function, or raises when late.
  print(reactor.deadline(1, fetch, "in time", 0.01))
  -- Prints: in time
  local ok, err = pcall(reactor.deadline, 0.01, fetch, "late", 10)
  print(ok, core.name(err))
  -- Prints: false	DeadlineExceededError
end)
```

Quand plusieurs alternatives sont prêtes en même temps, la première dans l’ordre des arguments l’emporte : l’ordre est
une priorité, pas un choix aléatoire. Une opération sur un canal ne prend effet que si c’est celle qui est
sélectionnée : un `receive_op()` perdant ne prend aucune valeur et un `send_op(v)` perdant n’envoie rien.

## Borner le temps

`reactor.deadline(limit, fn, ...)` exécute `fn` et renvoie ses résultats, ou l’annule et lève
`DeadlineExceededError` si elle est en retard. `limit` est un [délai](../reference/glossary.md#concurrency)
(*timeout*) en secondes ou un instant obtenu par `reactor.at(seconds)`. Utilisez un instant pour partager une même
[échéance](../reference/glossary.md#concurrency) (*deadline*) entre plusieurs étapes :

```lua
local finish = reactor.at(reactor.now() + 2)
local user = reactor.deadline(finish, load_user, id)
local orders = reactor.deadline(finish, load_orders, id)
```

Une échéance est délivrée aux points de suspension. Un calcul pur qui ne se suspend jamais n’est pas interrompu ;
déplacez-le vers le groupe de fils avec [`reactor.offload`](offload-cpu-bound-work.md). Ce que laisse une lecture ou
une écriture annulée est décrit dans [Échéances et annulation sur les flux](deadlines-and-cancellation.md).

## Passer des valeurs par un canal

Un [canal](../reference/glossary.md#concurrency) (*channel*) transporte des valeurs entre des coroutines.
`reactor.Channel(capacity)` contient jusqu’à `capacity` valeurs ; avec une capacité de 0, chaque `send` attend un
`receive` (un rendez-vous).

<!-- example: packages/reactor/examples/hecate.reactor.Channel.lua -->
```lua
-- A channel carries values from producers to consumers. A full channel
-- suspends its sender (back-pressure); a closed one is drained, then
-- `receive` raises `ClosedChannelError`.
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.run(function()
  local queue = reactor.Channel(2) -- holds at most two values
  local producer = reactor.fork(function()
    for n = 1, 5 do queue:send(n) end
    queue:close()
  end)
  local sum = 0
  while true do
    local ok, value = pcall(queue.receive, queue)
    if not ok then
      print(core.name(value))
      -- Prints: ClosedChannelError
      break
    end
    sum = sum + value
  end
  reactor.join(producer)
  print(sum)
  -- Prints: 15
end)
```

- `send` suspend tant que le canal est plein : un producteur rapide attend un consommateur lent
  ([contre-pression](../reference/glossary.md#concurrency), *back-pressure*).
- `close()` termine le canal. Les récepteurs prennent d’abord les valeurs encore tamponnées, puis `receive` lève
  `ClosedChannelError`. Un `send` sur un canal fermé la lève aussi.
- `length()` et `capacity()` indiquent son remplissage.

Pour limiter le nombre de calculs qui font quelque chose en même temps (des appels à un service distant, par
exemple), utilisez un [sémaphore](../reference/glossary.md#concurrency) (*semaphore*) :
`local permit <close> = semaphore:acquire()` attend l’une de ses `n` unités et la rend quand `permit` sort de la
portée.

## Protéger l’état partagé

Le réacteur exécute une coroutine à la fois : le code entre deux points de suspension n’est donc jamais entrelacé avec
un autre code. Une séquence lecture-modification-écriture qui se suspend au milieu n’est pas sûre : une autre
coroutine peut s’exécuter à ce moment et modifier le même état.

<!-- example: packages/reactor/examples/hecate.reactor.Mutex.lua -->
```lua
-- Coroutines run one at a time, but a read-modify-write that spans a
-- suspension point can interleave with another one. A mutex makes the
-- sequence exclusive; its permit is released when it goes out of scope.
local reactor = require("hecate.reactor")

reactor.run(function()
  local balance = 100
  local function withdraw(amount)
    local current = balance
    reactor.sleep(0.001) -- a suspension point: another coroutine runs
    balance = current - amount
  end
  reactor.join(reactor.fork(withdraw, 30), reactor.fork(withdraw, 20))
  print(balance) -- one update is lost
  -- Prints: 80

  balance = 100
  local mutex = reactor.Mutex()
  local function withdraw_exclusively(amount)
    local permit <close> = mutex:lock()
    local current = balance
    reactor.sleep(0.001)
    balance = current - amount
  end
  reactor.join(reactor.fork(withdraw_exclusively, 30),
    reactor.fork(withdraw_exclusively, 20))
  print(balance)
  -- Prints: 50
end)
```

`mutex:lock()` attend que le [mutex](../reference/glossary.md#concurrency) soit libre et renvoie un permis. Une
variable `<close>` le libère à la fin du bloc, par retour ou par erreur. Les attentes obtiennent le mutex dans l’ordre
d’arrivée.

Préférez les conceptions qui n’ont pas besoin de verrou :

- gardez l’état local à une requête, ou dans un service à portée (*scoped*) du conteneur
  ([Utiliser le conteneur](use-the-container.md)) ;
- donnez l’état à un seul calcul et envoyez-lui des messages par un canal ;
- ne vous suspendez pas au milieu d’une séquence lecture-modification-écriture.

L’état d’un processus n’est pas partagé avec les autres [workers](../reference/glossary.md#concurrency) d’un serveur
multiprocessus : l’état partagé a sa place dans une base de données.

Pour une condition sur laquelle attendre, `reactor.Monitor()` fournit un [moniteur](../reference/glossary.md#concurrency)
(*monitor*) et ses conditions. Il suit la sémantique de Mesa : un attendant réveillé doit tester de nouveau sa
condition dans une boucle `while`.

## Éviter les pièges

- **Un calcul détaché survit à sa portée.** `reactor.detach(fn)` démarre `fn` dans la portée de l’application. Son
  échec ne se voit qu’à travers sa future, ou à travers l’option `on_unobserved_failure` du réacteur quand rien
  ne l’attend. Utilisez-le pour du travail qui doit survivre à la requête, et seulement dans ce cas.
- **Certains appels ne peuvent pas se suspendre.** Le comparateur de `table.sort`, la fonction de remplacement de
  `string.gsub`, certaines métaméthodes appelées depuis C et un module en cours de chargement par `require` ne
  peuvent pas se suspendre. Un appel qui suspend à cet endroit lève `NonYieldableContextError`.
- **Le nettoyage dans une portée annulée ne peut pas se suspendre**, sauf s’il s’exécute dans
  `reactor.shield(limit, fn)`. Voir
  [Échéances et annulation sur les flux](deadlines-and-cancellation.md).

## Voir aussi

- [Le modèle de concurrence](../explanation/concurrency-model.md)
- [Déléguer le travail lié au processeur au groupe de fils](offload-cpu-bound-work.md)
- Référence : [`hecate.reactor`](../reference/reactor/index.md)
