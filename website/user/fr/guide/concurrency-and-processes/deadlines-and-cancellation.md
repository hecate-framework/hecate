---
description: Borner les connexions, lectures, écritures et acceptations avec reactor.deadline, et savoir ce que laisse chaque opération annulée.
order: 4
source_revision: b0aee5bed8eadda22efb09d1222d66ac062b3614
---

# Échéances et annulation sur les flux

Ce guide montre comment borner une opération réseau dans le temps, et dans quel état se trouve un flux après
l’annulation d’une opération. Il suppose que vous savez
[vous connecter et servir en TCP](../down-to-the-network/connect-and-serve-over-tcp.md).

## Borner une opération avec `reactor.deadline`

Les connexions, lectures, écritures et acceptations de `hecate.net` ne prennent aucun argument de délai. Vous bornez
n’importe laquelle de la même façon : enveloppez l’appel dans `reactor.deadline(seconds, fn, ...)`.

```lua
local stream <close> = reactor.deadline(5, net.connect, "example.org", 80)
```

`reactor.deadline` exécute `fn` avec les arguments qui suivent et renvoie ses résultats. Quand l’[échéance](../../reference/glossary.md#concurrency)
(*deadline*), la borne de l’appel, est passée la première, elle [annule](../../reference/glossary.md#concurrency) `fn` et
lève `DeadlineExceededError`. L’annulation est une demande coopérative d’arrêt : la
[coroutine](../../reference/glossary.md#concurrency) annulée la reçoit à son prochain point de suspension, c’est-à-dire à
son prochain appel qui attend.

Une annulation peut aussi venir d’ailleurs, par exemple d’un `reactor.scope` englobant. Celle-là lève plutôt
`CancellationError`. Les deux classes sont sœurs sous `Error` : une `DeadlineExceededError` n’est pas une
`CancellationError`. L’état dans lequel un [flux](../../reference/glossary.md#concurrency) est laissé est le même pour les
deux.

Deux options portent un délai qui leur est propre. `handshake_timeout` borne une poignée de main TLS, et
`close_timeout` borne le vidage que fait `BufferedWriter:close`. Les deux sont décrites plus bas.

## Borner une connexion

L’échéance autour de `net.connect` borne aussi la résolution de noms, parce que `net.connect` résout l’hôte dans
l’appel. L’extrait ci-dessus donne donc 5 secondes à toute la connexion, résolution comprise.

Une annulation arrête `connect` immédiatement. Elle annule chaque tentative en cours et n’essaie pas l’adresse
suivante. Les connexions à moitié ouvertes sont fermées : rien ne fuit.

`net.connect_tls` a deux bornes :

- Le `reactor.deadline` que vous placez autour borne l’appel entier : résolution, connexion TCP et poignée de main TLS.
- L’option `handshake_timeout` (10 secondes par défaut) borne la poignée de main TLS seule.

```lua
local stream <close> = reactor.deadline(5, net.connect_tls, host, 443, { handshake_timeout = 5 })
```

## Borner une lecture

Une lecture annulée ne perd rien. Le flux et le lecteur restent utilisables, et les octets déjà arrivés restent dans le
lecteur. Vous pouvez lire de nouveau plus tard.

Dans l’exemple ci-dessous, le serveur reste silencieux au-delà de l’échéance. La première lecture est annulée ; la
seconde reçoit la réponse.

<!-- example: packages/net/examples/hecate.net.TcpStream.read.lua -->
```lua
-- A deadline around a read. The server stays silent, so the read is cancelled
-- when the deadline passes. Nothing is lost: the stream and the reader are
-- intact, and the next read gets the answer when it comes. (A write cancelled
-- by a deadline would have closed the stream.)
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local release = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    release:receive() -- stay silent until told to answer
    peer:write("late\n")
  end)
  local client <close> = net.connect("127.0.0.1", listener:local_address().port)
  local reader = client:reader()
  local ok, err = pcall(reactor.deadline, 0.05, function() return reader:read_line() end)
  local late = not ok and core.is_instance_of(err, core.DeadlineExceededError)
  release:send(true)
  print(("deadline exceeded: %s; then read: %s"):format(tostring(late), reader:read_line()))
end)
-- Prints: deadline exceeded: true; then read: late
```

C’est l’idiome du délai d’inactivité. Exécutez la lecture dans une échéance. Sur `DeadlineExceededError`, décidez
d’attendre encore ou de fermer le flux.

## Borner une acceptation

```lua
local ok, stream = pcall(reactor.deadline, 30, function() return listener:accept() end)
```

Un `accept` annulé garde l’écouteur ouvert, avec les connexions déjà en file d’attente. Il en va de même pour un
écouteur de tube.

C’est ainsi qu’un serveur arrête sa boucle d’acceptation : il annule la coroutine qui l’exécute, puis ferme l’écouteur.

## Ce que laisse une opération annulée

Une lecture ou une acceptation peut être retirée : rien n’a encore été pris au pair. Une écriture, non. Dès que le
système d’exploitation a pris une partie des octets, personne ne sait combien ont été envoyés. Une telle opération
ferme son objet plutôt que de le laisser dans un état inconnu.

| Opération | Après une annulation |
|---|---|
| `read`, `read_line`, `read_until`, `read_exact`, `read_some` | Le flux et le lecteur sont intacts. Rien n’est perdu. |
| `TcpListener:accept`, `PipeListener:accept` | L’écouteur et ses connexions en file sont conservés. |
| `UdpSocket:receive_from` | Le socket est intact. Aucun datagramme n’est perdu. |
| `write` | Le flux est fermé. |
| `shutdown` | Le flux est fermé, sauf si l’opération était terminée. |
| `net.connect`, `net.connect_pipe` | La connexion à moitié ouverte est fermée. Aucune autre adresse n’est essayée. |
| `UdpSocket:send_to` | Le socket est fermé. |
| `writer:flush`, et un `writer:write` qui vide le tampon | L’écrivain est empoisonné et le flux est fermé. |
| Poignée de main TLS qui dépasse `handshake_timeout` | Le flux est fermé. |

## Connaître l’écrivain empoisonné

Un `BufferedWriter` dont le vidage a échoué, ou dont le vidage a été annulé, ne peut pas dire quelle part de son tampon
est partie. Envoyer le reste serait une erreur : le pair recevrait des octets après un trou.

L’écrivain est donc *empoisonné*. Chaque appel suivant lève une `NetworkError` dont la `cause` est l’échec qui l’a
empoisonné. Pour un vidage annulé, cette cause est la `CancellationError` que l’écriture a reçue, même quand c’est une
échéance qui l’a annulée.

```lua
local ok, err = pcall(reactor.deadline, 2, function() writer:flush() end)
if not ok then
  -- The stream is closed and the writer is poisoned: open a new connection.
end
```

Lire sur le même flux n’est pas non plus une option : l’écriture annulée l’a fermé. Considérez une écriture annulée
comme la fin de la connexion.

## Laisser `close` vider un écrivain

`BufferedWriter:close` vide les octets que l’écrivain détient encore. Il exécute ce vidage sous `reactor.shield`, si
bien que le vidage s’achève dans un bloc `<close>` même pendant que la coroutine est annulée.

L’option d’écrivain `close_timeout` (5 secondes par défaut) borne ce vidage. Si le pair est bloqué, `close` lève
`DeadlineExceededError`. L’écrivain est fermé malgré tout, et les octets non envoyés sont abandonnés.

`close` n’arrête pas le flux. Pour terminer proprement une conversation, appelez aussi `shutdown`. Voir
[Le modèle de transport](../down-to-the-network/transport-model.md).

## Exécuter un nettoyage pendant que la portée est annulée

Une fois qu’une [portée](../../reference/glossary.md#concurrency) (*scope*), la région qui possède un groupe de calculs,
est annulée, chaque point de suspension qu’elle contient lève de nouveau. Une étape de nettoyage qui doit attendre,
comme vider un tampon ou envoyer un message de fermeture, échouerait donc aussitôt.

Exécutez une telle étape avec `reactor.shield(limit, fn)`. Le bouclier tient l’annulation des portées englobantes hors
de son corps. Il a une échéance qui lui est propre, pour qu’un pair bloqué ne puisse pas bloquer l’arrêt.

```lua
local ok = pcall(reactor.shield, 5, function()
  writer:flush()
  stream:shutdown()
end)
-- A deadline of 5 seconds bounds the cleanup.
-- ok is false if it expired or failed.
```

L’annulation arrivée entre-temps n’est pas perdue. Elle est levée de nouveau au premier point de suspension après le
bouclier.

## Voir aussi

- [Se connecter et servir en TCP](../down-to-the-network/connect-and-serve-over-tcp.md)
- [Concurrence](concurrency.md) : `reactor.deadline`, les portées et `select`
- Référence : [`reactor.deadline`](../../reference/reactor/functions/deadline.md),
  [`reactor.shield`](../../reference/reactor/functions/shield.md),
  [`BufferedWriter`](../../reference/net/BufferedWriter.md)
