---
description: Borner un appel lent avec reactor.deadline, partager une échéance entre plusieurs étapes, comprendre ce que l’annulation fait à un calcul, savoir ce que laissent derrière elles chaque lecture, écriture, connexion et acceptation annulée, et exécuter avec reactor.shield un nettoyage qui doit attendre.
order: 3
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Échéances et annulation

*Un appel est trop lent. Comment arrêter de l’attendre, et que laisse derrière lui cet arrêt ?*

Tout service que vous appelez peut être lent, ou muet. Une requête qui attend indéfiniment retient une connexion, une
coroutine et de la mémoire, alors que le client est déjà parti. Vous donnez donc une limite à chaque appel, et quand la
limite est dépassée, vous arrêtez. Cette page montre comment poser une limite sur les recherches et les sockets de
l’étagère à livres, ce qui arrive au calcul que vous arrêtez, et dans quel état se trouve un flux ensuite. Cette
dernière partie est celle qui surprend : une lecture arrêtée ne perd rien, mais une écriture arrêtée ferme le flux.

Le code est le projet `examples/bookshelf-concurrent`, qui prolonge la [page précédente](concurrency.md). Ses scripts
s’exécutent sur une horloge virtuelle, où le temps saute jusqu’au minuteur suivant, donc les durées qu’ils affichent
sont exactes.

> [!NOTE] Pour aller plus loin : ce qu’est l’annulation
> L’[annulation](../../reference/glossary.md#concurrency) est une demande coopérative d’arrêter un
> [calcul](../../reference/glossary.md#concurrency). Elle est remise au prochain
> [point de suspension](../../reference/glossary.md#concurrency) du calcul, le prochain appel qui attend, sous la forme
> d’une erreur qui le déroule. [Le modèle de concurrence](concurrency-model.md#6-cancellation-is-a-request)
> explique pourquoi c’est une demande et non une interruption.

```mermaid
flowchart TD
    D["L’échéance est dépassée<br/>(ou une portée est annulée)"] --> W["Le calcul est<br/>à un appel qui attend"]
    W --> E["L’appel lève<br/>DeadlineExceededError"]
    E --> C["Le nettoyage s’exécute :<br/>les variables close se ferment"]
    C --> R["L’erreur atteint<br/>le code qui a posé la limite"]
```

## 1. Borner un appel avec `reactor.deadline`

`reactor.deadline(limit, fn, ...)` exécute `fn(...)` et renvoie ses résultats. Si `fn` n’est pas terminée quand la
limite est dépassée, elle l’annule et lève `DeadlineExceededError`. La `limit` est un
[délai](../../reference/glossary.md#concurrency), un nombre de secondes, ou un instant produit par
`reactor.at(seconds)`, qui est une [échéance](../../reference/glossary.md#concurrency) absolue.

<!-- example: examples/bookshelf-concurrent/tour/deadline.lua -->
```lua
-- Bound the time of a lookup, and share one deadline between two steps. Run
-- it from the project directory: `hecate run tour/deadline.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")
local sources = require("shelfwork.sources")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbn = "9780441172719"
  local started = reactor.now()

  -- In time: the lookup needs 0.03 s and has 0.05 s.
  local record = reactor.deadline(0.05, records.fetch, isbn)
  print(record.title, ("%.2f s"):format(reactor.now() - started))
  -- Prints: Dune	0.03 s

  -- Late: a mirror that takes 5 s. The deadline cancels the lookup, and with
  -- it every source it asked, and raises an error.
  local mirror = { name = "mirror", delay = 5, data = {} }
  started = reactor.now()
  local ok, err = pcall(reactor.deadline, 0.05, records.fetch, isbn, { sources.library, mirror })
  print(ok, core.name(err), ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	DeadlineExceededError	0.05 s

  -- Two steps with a timeout each: each one is in time, the pair is not.
  started = reactor.now()
  reactor.deadline(0.05, sources.fetch, sources.library, isbn)
  reactor.deadline(0.05, sources.fetch, sources.library, isbn)
  print(("two timeouts: %.2f s"):format(reactor.now() - started))
  -- Prints: two timeouts: 0.06 s

  -- Two steps that share one instant: the second gets what is left of it.
  started = reactor.now()
  local finish = reactor.at(started + 0.05)
  reactor.deadline(finish, sources.fetch, sources.library, isbn)
  ok, err = pcall(reactor.deadline, finish, sources.fetch, sources.library, isbn)
  print(ok, core.name(err), ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	DeadlineExceededError	0.05 s
end)
```

Lisez les sorties dans l’ordre :

- **Dans les temps.** La recherche demande 0,03 s et disposait de 0,05 s, donc vous obtenez l’enregistrement et l’appel
  a pris ce qu’il a pris.
- **En retard.** Une des sources est un miroir qui prend 5 s. L’échéance est dépassée après 0,05 s. L’appel n’a pas
  attendu 5 s : il a levé `DeadlineExceededError` à 0,05 s. Et l’annulation est descendue : la recherche était une
  portée, donc la recherche dans la bibliothèque et la recherche dans le miroir ont été annulées toutes les deux. Rien
  ne continue de s’exécuter derrière l’erreur.
- **Deux délais.** Chaque étape disposait de 0,05 s, chacune a pris 0,03 s, donc aucune étape n’était en retard. Mais
  la paire a pris 0,06 s. Si l’on avait promis une réponse en 0,05 s au client, c’est un échec qu’aucun délai isolé ne
  peut voir.
- **Un seul instant.** Le remède est de prendre un instant, `reactor.at(started + 0.05)`, et de le passer à chaque
  étape. La seconde étape ne reçoit que ce qui reste des 0,05 s, et elle est annulée quand l’instant est atteint. C’est
  l’idiome pour une requête qui a un budget total : calculer l’instant une fois, le passer vers le bas.

Une limite de zéro ou moins, ou un instant dans le passé, expire aussitôt : l’appel est annulé à son premier point de
suspension. Un nombre qui n’est pas fini lève `ArgumentError`.

Deux classes d’erreur existent, toutes deux sous `Error`. `DeadlineExceededError` dit qu’une échéance est dépassée.
`CancellationError` dit que quelque chose d’autre a annulé le calcul, une portée englobante par exemple. L’une n’est pas
une espèce de l’autre. L’état dans lequel un flux est laissé après elles est le même.

Une échéance est remise aux points de suspension. Une boucle qui calcule et n’attend jamais n’est pas interrompue par
elle : déplacez ce travail vers le groupe de fils avec [`reactor.offload`](offload-cpu-bound-work.md).

## 2. Ce que laisse derrière elle une opération annulée

Une échéance autour d’un appel à `reactor.sleep` ne laisse rien. Une échéance autour d’un socket laisse un socket, et
son état dépend de ce que l’opération avait déjà fait. La règle tient en une phrase : une opération qui peut être
retirée laisse son objet intact, et une qui ne le peut pas est retirée en fermant l’objet.

Une lecture ou une acceptation peut être retirée, parce que rien n’a encore été pris au pair. Une écriture ne le peut
pas : une fois que le système d’exploitation a pris une partie des octets, personne ne sait combien ont été envoyés, et
le flux est donc fermé au lieu d’être laissé dans un état inconnu. Le script joue les trois sur un *notificateur*, un
service qui dit à l’étagère à livres quand un livre arrive. Il utilise des sockets, donc il s’exécute sur l’horloge
réelle.

<!-- example: examples/bookshelf-concurrent/tour/cancelled_io.lua -->
```lua
-- What a cancelled read, accept and write leave behind, on a notifier that
-- tells the bookshelf when a book arrives. Run it from the project directory:
-- `hecate run tour/cancelled_io.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- This script uses the real clock: sockets are real.
reactor.run(function()
  local listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local port = listener:local_address().port

  -- An accept that nobody answers is cancelled; the listener is intact and
  -- accepts the connection that comes later.
  local ok, err = pcall(reactor.deadline, 0.05, function() return listener:accept() end)
  print(ok, core.name(err), listener:is_closed())
  -- Prints: false	DeadlineExceededError	false

  local notifier = reactor.fork(function()
    local peer <close> = listener:accept()
    reactor.sleep(0.15) -- the notifier has nothing to say yet
    peer:write("new book: 9780441172719\n")
  end)
  local stream <close> = reactor.connect_tcp("127.0.0.1", port)

  -- A read that is cancelled loses nothing: ask again.
  ok, err = pcall(reactor.deadline, 0.05, function() return stream:read() end)
  print(ok, core.name(err), stream:is_closed())
  -- Prints: false	DeadlineExceededError	false
  print((assert(stream:read()):gsub("\n$", "")))
  -- Prints: new book: 9780441172719

  -- A write cannot be taken back: the system may have sent part of it. A
  -- cancelled write closes the stream. Here the peer never reads, so a
  -- large write waits for room that does not come.
  reactor.join(notifier)
  local deaf_listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local deaf = reactor.fork(function()
    local peer <close> = deaf_listener:accept()
    reactor.sleep(0.5) -- never reads
  end)
  local sender <close> = reactor.connect_tcp("127.0.0.1", deaf_listener:local_address().port)
  ok, err = pcall(reactor.deadline, 0.05, function() sender:write(("x"):rep(64 * 1024 * 1024)) end)
  print(ok, core.name(err), sender:is_closed())
  -- Prints: false	DeadlineExceededError	true
  deaf:cancel()
end)
```

Lisez les trois résultats :

- **L’acceptation.** Personne ne s’est connecté en 0,05 s, donc l’acceptation a été annulée. L’écouteur est ouvert
  (`is_closed()` vaut `false`) et accepte ensuite la connexion qui arrive plus tard. Toute connexion déjà en file est
  conservée aussi. C’est ainsi qu’un serveur arrête sa boucle d’acceptation : il annule le calcul qui l’exécute, puis
  ferme l’écouteur.
- **La lecture.** Le notificateur est resté muet pendant 0,15 s. La lecture a été annulée et le flux est resté ouvert.
  Lire de nouveau a donné la ligne. C’est l’idiome du délai d’inactivité : lire dans une échéance, et sur
  `DeadlineExceededError` décider d’attendre encore ou de fermer.
- **L’écriture.** Le pair ne lit jamais, donc une écriture de 64 Mio ne peut pas se terminer. L’échéance l’a annulée,
  et le flux est fermé. Traitez une écriture annulée comme la fin de la connexion, et ouvrez-en une nouvelle.

La liste complète, selon ce que chaque opération retire :

- **Intactes après une annulation :** toute lecture (`read`, `read_line`, `read_until`, `read_exact`, `read_some`),
  l’acceptation d’un `TcpListener` ou d’un `PipeListener`, et `UdpSocket:receive_from`. Aucun octet et aucun datagramme
  n’est perdu.
- **Fermés après une annulation :** `write`, `shutdown` (sauf s’il était terminé), `UdpSocket:send_to`, une poignée de
  main TLS qui dépasse `handshake_timeout`, et un `writer:flush` ou un `writer:write` qui vide le tampon.
- **Une connexion** (`net.connect`, `net.connect_pipe`) ferme sa connexion à demi ouverte et n’essaie pas une autre
  adresse.

L’échéance autour de `net.connect` borne aussi la résolution de noms, parce que l’appel résout l’hôte à l’intérieur.
Ceci donne cinq secondes à la connexion entière, résolution comprise :

```lua
local stream <close> = reactor.deadline(5, net.connect, "example.org", 80)
```

`net.connect_tls` a deux bornes. L’échéance que vous placez autour borne l’appel entier : résolution, connexion TCP et
poignée de main TLS. L’option `handshake_timeout` (10 secondes par défaut) borne la poignée de main seule. Un nom qui
se termine par `_timeout` est toujours une durée ; une échéance est un instant ou une durée donnée à
`reactor.deadline`.

```lua
local stream <close> = reactor.deadline(5, net.connect_tls, host, 443, { handshake_timeout = 5 })
```

### L’écrivain empoisonné

Un `BufferedWriter` rassemble de petites écritures et les envoie par morceaux plus grands. Si son vidage échoue ou est
annulé, il ne peut pas dire quelle part de son tampon est partie, et envoyer le reste mettrait des octets après un
trou. L’écrivain est donc *empoisonné* : tout appel suivant lève une `NetworkError` dont la `cause` est l’échec qui l’a
empoisonné. Pour un vidage annulé, la cause est la `CancellationError` que l’écriture a reçue, même quand c’est une
échéance qui l’a annulé.

```lua
local ok, err = pcall(reactor.deadline, 2, function() writer:flush() end)
if not ok then
  -- The stream is closed and the writer is poisoned: open a new connection.
end
```

`BufferedWriter:close` vide les octets qu’il détient encore, sous `reactor.shield` (section 3), pour que le vidage se
termine dans un bloc `<close>` même pendant que le calcul est annulé. L’option `close_timeout` (5 secondes par défaut)
borne ce vidage : si le pair est bloqué, `close` lève `DeadlineExceededError`, l’écrivain est fermé quand même et les
octets non envoyés sont abandonnés. `close` ne termine pas le flux ; pour finir proprement une conversation, appelez
aussi `shutdown` ([Le modèle de transport](../down-to-the-network/transport-model.md)).

### Autres opérations

La même règle vaut au-delà des flux. Un `reactor.run_process` annulé termine son enfant. Un `process:wait()` annulé
laisse l’enfant en cours d’exécution. Un `peer:receive()` annulé garde le pair et ne perd rien ; un `peer:send()`
annulé le ferme. Un appel à `reactor.offload` qui attend encore dans la file ne démarre jamais ; un appel en cours
d’exécution ne peut pas être interrompu, et son appelant est libéré aussitôt ([Déléguer le travail lié au
processeur](offload-cpu-bound-work.md)).

## 3. Exécuter un nettoyage pendant qu’une portée est annulée {#3-run-cleanup-while-a-scope-is-cancelled}

L’annulation est une erreur, donc le calcul se déroule en sens inverse, et ses variables `<close>` se ferment au
passage. C’est ce qui rend `local stream <close> = ...` sûr : un calcul annulé ne fuit pas le flux.

Il y a un piège. Une fois qu’une [portée](../../reference/glossary.md#concurrency) est annulée, chaque point de
suspension à l’intérieur lève de nouveau, jusqu’à la fin du calcul. Une étape de nettoyage qui doit attendre, comme
enregistrer l’avancement auprès d’un service lent ou envoyer un message de clôture, lève à sa première attente et ne se
termine jamais.

`reactor.shield(limit, fn)` exécute `fn` hors de portée de l’annulation des portées qui l’englobent. La `limit` est sa
propre échéance, obligatoire, pour qu’un pair bloqué ne puisse pas empêcher un arrêt.

<!-- example: examples/bookshelf-concurrent/tour/cleanup.lua -->
```lua
-- What the cleanup of a cancelled computation may do. Run it from the project
-- directory: `hecate run tour/cleanup.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local archive = {}

  -- A cleanup that has to wait: it saves the progress of the import to a
  -- slow service.
  local function save_progress()
    reactor.sleep(0.01)
    archive[#archive + 1] = "progress saved"
  end

  --- An import that is too slow for its deadline, and whose `<close>`
  --- variable runs `cleanup` as the import is cancelled.
  local function import_with(cleanup)
    archive = {}
    local ok, err = pcall(reactor.deadline, 0.02, function()
      local _ <close> = setmetatable({}, { __close = cleanup })
      reactor.sleep(1) -- the import
    end)
    return ok, core.name(err), #archive
  end

  -- Unprotected: the scope is cancelled, so the wait of the cleanup raises
  -- again and the progress is lost.
  print(import_with(save_progress))
  -- Prints: false	DeadlineExceededError	0

  -- In a shield, bounded by a deadline of its own, the cleanup completes.
  -- The error of the deadline is raised all the same.
  print(import_with(function() reactor.shield(1, save_progress) end))
  -- Prints: false	DeadlineExceededError	1
end)
```

La première sortie est l’échec. L’import a été annulé par son échéance, la variable `<close>` a exécuté le nettoyage, le
nettoyage a essayé d’attendre 0,01 s, et l’attente a levé : l’avancement n’a pas été enregistré (le compte est 0). Dans
la seconde, le même nettoyage s’exécute dans un bouclier d’une seconde et se termine (le compte est 1). L’erreur de
l’échéance est levée quand même : le bouclier protège le nettoyage, pas le calcul. Une annulation qui arrive pendant
que le bouclier s’exécute n’est pas perdue non plus ; elle est levée de nouveau au premier point de suspension après le
bouclier.

Utilisez un bouclier pour les quelques lignes qui doivent vraiment attendre, et gardez-le court. Un corps qui ne se
suspend jamais n’est pas borné par sa limite, et des boucliers imbriqués ne bornent chacun que leur propre corps.

## Pour aller plus loin

- [Déléguer le travail lié au processeur](offload-cpu-bound-work.md) : une échéance ne peut pas interrompre une boucle
  qui n’attend jamais. Voici où va cette boucle.
- [Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md) : annuler un programme
  enfant, et ce que `kill` fait que l’annulation ne fait pas.
- [Concurrence](concurrency.md) : les portées et `select` qui décident de qui est annulé.
- [Se connecter et servir en TCP](../down-to-the-network/connect-and-serve-over-tcp.md) : les flux de cette page, en
  détail.
- [Limites, délais et TLS HTTP](../ship-it/http-limits-timeouts-and-tls.md) : les délais que le serveur applique aux
  requêtes à votre place.
- Référence : [`reactor.deadline`](../../reference/reactor/functions/deadline.md),
  [`reactor.shield`](../../reference/reactor/functions/shield.md),
  [`BufferedWriter`](../../reference/net/BufferedWriter.md).
