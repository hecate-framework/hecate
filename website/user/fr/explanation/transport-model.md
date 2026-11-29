---
description: Comment hecate déplace des octets sur le réseau : flux, suspension plutôt que rappels, contre-pression, fermeture partielle, tampons, règles d’annulation et pourquoi close ne suspend jamais.
hecate: "0.x"
lua: "5.5"
order: 1
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

# Le modèle de transport

Cette page explique comment `hecate.reactor` et `hecate.net` déplacent des octets entre processus, et pourquoi l’API a
la forme qu’elle a. Elle est écrite pour hecate 0.x et Lua 5.5. Pour les recettes, lisez
[Se connecter et servir en TCP](../how-to/connect-and-serve-over-tcp.md).

## Deux couches

Deux paquets se partagent le travail. `hecate.reactor` enveloppe une seule fois les handles réseau de libuv : TCP, UDP,
tubes et résolution de noms. `hecate.net` s’appuie dessus. Il ajoute la résolution de noms avant la connexion, le
lecteur et l’écrivain tamponnés, et TLS.

`net` ne parle jamais à libuv lui-même. Tout ce qui attend passe par le [réacteur](../reference/glossary.md#concurrency)
(*reactor*), le démultiplexeur d’événements qui ordonnance les coroutines d’un processus. C’est pourquoi les règles
ci-dessous valent pour chaque transport.

## Flux

Un [flux](../reference/glossary.md#concurrency) (*stream*) est une suite ordonnée d’octets lus, écrits et fermés dans
l’ordre. Une connexion TCP, un socket Unix, un tube nommé et une session TLS sont tous des flux. L’interface `Stream`
demande trois opérations :

- `read(max)` renvoie les octets qu’une réception a livrés, au plus `max`. Il ne renvoie jamais de chaîne vide. Il
  renvoie `nil` à la fin du flux.
- `write(data)` accepte la totalité de `data`, ou lève une erreur. Il ne signale jamais une écriture partielle.
- `close()` est idempotent et ne suspend jamais, sauf `BufferedWriter:close`, qui vide d’abord son tampon (voir
  ci-dessous).

Un flux peut aussi offrir `shutdown()` pour une fermeture partielle, et `is_closed()`. Les flux sont utilisables avec
`<close>`.

Les flux se composent. Le lecteur et l’écrivain tamponnés fonctionnent sur n’importe quel flux. Un flux TLS est un flux
au-dessus d’un autre flux, qu’il possède.

Un socket UDP n’est pas un flux. Chaque appel déplace un datagramme, et les frontières comptent.

## Suspension plutôt que rappels

Aucun rappel (*callback*) n’est jamais exposé à votre code. Un appel comme `read` suspend la
[coroutine](../reference/glossary.md#concurrency) en cours, l’unité d’exécution de Lua. Le réacteur exécute d’autres
coroutines pendant ce temps et reprend celle-ci quand le système d’exploitation a une réponse. Votre action se lit donc
comme du code séquentiel :

```lua
local line = reader:read_line()
writer:write(answer(line))
writer:flush()
```

Le prix à payer est que ces fonctions doivent être appelées depuis une coroutine gérée. En dehors, elles lèvent
`NonYieldableContextError`. Il en va de même dans une fonction à travers laquelle Lua ne peut pas céder la main, comme
le comparateur de `table.sort`.

## Contre-pression

Un producteur ne doit pas dépasser son consommateur sans borne. Dans hecate, le producteur *suspend* au lieu d’empiler
les données en mémoire. C’est la [contre-pression](../reference/glossary.md#concurrency) (*back-pressure*).

Elle agit des deux côtés d’une connexion :

- `write` suspend jusqu’à ce que le système d’exploitation ait accepté les données. Quand le pair lit lentement, sa
  fenêtre de réception se remplit et vos écritures attendent.
- Côté lecture, un flux TCP lit à l’avance jusqu’à 64 Kio, puis cesse de lire tant que votre code n’a pas rattrapé son
  retard. La fenêtre du pair se ferme alors, et ses écritures attendent à leur tour. Un tube de messages ne lit pas à
  l’avance.
- Le lecteur tamponné borne une ligne ou un enregistrement (65536 octets par défaut) : un pair ne peut donc pas vous
  faire mettre en tampon une ligne sans limite. `read_exact` prend un `limit` pour la même raison.

## Fermeture partielle

Une connexion a deux directions. `shutdown()` termine la direction sortante et laisse la direction entrante ouverte :
c’est une [fermeture partielle](../reference/glossary.md#concurrency) (*half-close*). Le pair voit la fin du flux,
répond, puis ferme.

Dans l’exemple, le client envoie sa requête, puis appelle `shutdown`. Le serveur lit jusqu’à la fin du flux, puis
répond :

<!-- example: packages/net/examples/hecate.net.TcpStream.shutdown.lua -->
```lua
-- A half-close. The client sends its request, then calls `shutdown` to say that
-- nothing more follows; it can still read. The server reads until the end of
-- the stream, then answers.
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  reactor.fork(function()
    local peer <close> = listener:accept()
    local reader, writer = peer:reader(), peer:writer()
    local size = 0
    while true do
      local chunk = reader:read_some(4096)
      if chunk == nil then break end -- the client's half-close
      size = size + #chunk
    end
    writer:write(("received %d bytes\n"):format(size))
    writer:flush()
  end)
  local client <close> = net.connect("127.0.0.1", listener:local_address().port)
  client:write(("x"):rep(1000))
  client:shutdown() -- no more data from this side; the stream stays readable
  print(client:reader():read_line())
end)
-- Prints: received 1000 bytes
```

Les protocoles qui marquent ainsi la fin d’une requête s’y appuient. Pour TLS, `shutdown()` envoie aussi
`close_notify`.

## Tampons

Le lecteur tamponné garde les octets arrivés mais non consommés. `read_until` explore chaque fragment une seule fois :
le coût est donc linéaire en la longueur de l’enregistrement, quel que soit son découpage.

L’écrivain tamponné rassemble les petites écritures. Il les envoie quand `flush` est appelé, ou que le tampon atteint sa
capacité (16384 octets par défaut, un enregistrement TLS). Une charge au moins aussi grande que la capacité, écrite
quand rien n’est en tampon, va directement au flux, sans copie.

Ni le lecteur ni l’écrivain ne possède son flux. Fermer un écrivain vide ce qu’il détient encore, même quand la portée
qui l’entoure est annulée. Le vidage est borné par `close_timeout`, cinq secondes par défaut.

Un écrivain dont le vidage a échoué ou a été annulé est *empoisonné* : il ne peut pas savoir ce qui a été envoyé.
Jusqu’à sa fermeture, chaque `write` ou `flush` suivant lève une `NetworkError` dont la `cause` est l’échec d’origine.
Fermer un écrivain empoisonné le ferme sans rien lever, car son échec a déjà été signalé.

## Règles d’annulation

Toute opération peut être [annulée](../reference/glossary.md#concurrency), par une échéance ou par sa portée (*scope*).
libuv peut retirer une lecture ou une acceptation en attente. Il ne peut pas retirer une écriture, une connexion ou un
`shutdown` déjà remis au système d’exploitation. Les règles en découlent :

- Un `read`, `accept` ou `receive_from` annulé laisse l’objet utilisable et ne perd rien.
- Un `write`, `send_to`, `shutdown` ou `connect` annulé ferme l’objet, parce que la quantité envoyée est inconnue.

Dans l’exemple, une échéance annule une lecture sur un serveur silencieux. Le flux et le lecteur restent intacts, et la
lecture suivante reçoit la réponse tardive :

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

Aucune opération ne prend d’argument de délai : vous l’enveloppez dans `reactor.deadline`. Le tableau de chaque
opération est dans [Échéances et annulation sur les flux](../how-to/deadlines-and-cancellation.md).

## Un seul lecteur à la fois

Une seule coroutine lit, accepte ou reçoit à la fois sur un objet. Un second appel concurrent lève `core.StateError` au
lieu d’attendre. Deux lecteurs se partageraient les octets d’un même flux : les données vues par chacun dépendraient de
l’ordonnancement.

Les écritures se comportent autrement. Les écritures de plusieurs coroutines sont mises en file dans l’ordre des
appels. Un lecteur ou un écrivain tamponné met aussi en file un second appel concurrent au lieu de lever une erreur.

Créez un seul lecteur tamponné par flux. La bibliothèque ne l’impose pas : un second lecteur sur le même flux n’est pas
refusé, et les deux lecteurs se partagent ses octets.

## Pourquoi `close` ne suspend jamais

`close` est la dernière chose qui s’exécute à la fin d’un bloc `<close>`, y compris quand la fin est causée par une
annulation. Une coroutine annulée doit pouvoir libérer ses ressources sans attendre le réseau : `close` rend donc la
main tout de suite et réveille chaque coroutine qui attend sur l’objet, avec `ECANCELED`.

La conséquence est que le `close` d’un flux ne peut pas faire de travail qui exige le réseau : il ne peut pas envoyer
un `close_notify` TLS. Vous le faites explicitement, avant la fin du bloc : `stream:shutdown()`.

Un écrivain tamponné est la seule exception. Son `close` vide les octets en tampon sous `reactor.shield`, si bien que le
vidage survit à une annulation. L’option `close_timeout` (5 secondes par défaut) empêche un pair bloqué de le bloquer.

## Erreurs

Un échec du transport lève `reactor.TransportError`, une `NetworkError`. Son contexte dit ce qui a échoué :

- `context.errno` est le nom libuv, comme `ECONNREFUSED`, `EPIPE` ou `EBADF` (un objet fermé) ;
- `context.operation` nomme l’opération.

`IoError` est réservée au système de fichiers et aux processus. Une poignée de main ou une vérification TLS qui échoue
lève `TlsError`, aussi une `NetworkError`.

## Voir aussi

- [Échéances et annulation sur les flux](../how-to/deadlines-and-cancellation.md)
- [Confiance TLS et valeurs par défaut de sécurité](tls-trust-and-security.md)
- Référence : [`hecate.net`](../reference/net/index.md), [`Stream`](../reference/net/Stream.md),
  [`hecate.reactor`](../reference/reactor/index.md)
