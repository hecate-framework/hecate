---
description: Ce qu’est une connexion réseau, comment des octets voyagent entre deux processus, et pourquoi hecate.net suspend une coroutine au lieu de vous rappeler - flux, contre-pression, fermeture partielle, mise en tampon, annulation et raison pour laquelle close ne suspend jamais.
order: 1
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Le modèle de transport

*Que se passe-t-il entre mon `write` et le `read` de l’autre processus, et pourquoi l’API a-t-elle cette forme ?*

Presque tout Hecate vous cache le réseau : vous déclarez une route et le cadre applicatif la sert. Cette page passe sous
le capot. Elle commence par ce qu’est une connexion réseau, en mots simples, et s’achève sur les règles que suit
`hecate.net` quand les octets sont lents, en retard ou n’arrivent jamais. Aucune connaissance préalable n’est requise.
Chaque page suivante de cette partie s’appuie sur celle-ci.

## 1. Ce qu’est une connexion réseau

Deux programmes qui veulent se parler ont besoin de trois choses : une **adresse** qui dit quelle machine (`127.0.0.1`
désigne « cette machine-ci »), un **port** qui dit quel programme sur cette machine (un nombre de 1 à 65535), et une
règle qui dit ce que signifient les octets. Le réseau lui-même ne déplace que de petits paquets indépendants, et il peut
les perdre, les répéter ou les remettre dans le désordre.

**TCP** ([RFC 9293](https://www.rfc-editor.org/rfc/rfc9293)) est la couche qui masque cela. Le système d’exploitation
tient, pour chaque paire de programmes, une **connexion** : il numérote les octets, renvoie ceux qui sont perdus,
remet dans l’ordre ce qui est arrivé dans le désordre, et remet au programme un flux d’octets propre et ordonné. Chaque
extrémité d’une connexion est un **socket**. Un programme qui attend qu’on l’appelle possède un **socket d’écoute** :
pour chaque appelant qui arrive, il **accepte** une nouvelle connexion.

```mermaid
flowchart TD
    A["votre code<br/>read, write, accept"] --> B["hecate.net<br/>flux, tampons, TLS"]
    B --> C["hecate.reactor<br/>suspend et reprend des coroutines"]
    C --> D["libuv<br/>demande au système de signaler quand c’est prêt"]
    D --> E["le système d’exploitation<br/>TCP : ordre, retransmission, fenêtres"]
    E --> F["le réseau<br/>paquets désordonnés, avec pertes"]
```

Lisez l’image par le bas : chaque couche fait à celle du dessus une promesse plus simple. Le système transforme les
paquets en un flux d’octets ordonné. `hecate.reactor`, le paquet qui possède la boucle d’événements, enveloppe une fois
pour toutes les handles de libuv (TCP, UDP, tubes, résolution de noms). `hecate.net` s’appuie dessus et ajoute la
résolution de noms avant la connexion, le lecteur et l’écrivain tamponnés, et TLS. `net` ne parle jamais à libuv
lui-même : tout ce qui attend passe par le [réacteur](../../reference/glossary.md#concurrency), de sorte que les règles
ci-dessous valent pour tous les transports.

Une connexion a une courte vie, la même quoi que vous construisiez dessus :

```mermaid
sequenceDiagram
    participant C as client
    participant S as serveur
    Note over S: écoute sur un port
    C->>S: connect (trois paquets, la poignée de main)
    Note over S: accept renvoie une connexion
    C->>S: octets
    S->>C: octets
    C->>S: shutdown (plus d’octets de ma part)
    S->>C: derniers octets
    S->>C: close
```

La poignée de main coûte un aller-retour avant que le premier octet puisse circuler. C’est pourquoi le client HTTP de
Hecate garde les connexions et les réutilise, et pourquoi la page suivante compte les allers-retours d’un échange.

## 2. Un flux est fait d’octets, pas de messages

TCP vous donne un [flux](../../reference/glossary.md#concurrency) (*stream*) : une suite ordonnée d’octets qui est lue,
écrite et fermée dans l’ordre. Un fichier, un socket Unix, un tube nommé et une session TLS sont aussi des flux, si bien
qu’une seule API couvre le tout.

La surprise, pour un débutant, tient à ce qu’un flux ne conserve *pas* : les frontières de vos écritures. Écrivez 14
octets trois fois et l’autre côté peut lire 14, 28, 42 ou 5 octets d’un coup. L’importateur ci-dessous écrit trois ISBN,
une écriture chacun ; le worker lit une seule fois, une fois que les trois sont arrivés :

<!-- example: examples/bookshelf-network/tour/stream_framing.lua -->
```lua
-- A stream keeps the order of the bytes, not the boundaries of the writes.
-- Run it from the project directory: `hecate run tour/stream_framing.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local ready = reactor.Channel()
  local received = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    ready:receive() -- the importer has written everything
    received:send(peer:read(4096)) -- one read
  end)

  local importer <close> = net.connect("127.0.0.1", listener:local_address().port)
  importer:write("9780441172719\n")
  importer:write("9780141439587\n")
  importer:write("9780156001311\n")
  ready:send(true)

  -- Three writes of 14 bytes: one read returns what the system has received.
  local chunk = received:receive()
  print(#chunk, select(2, chunk:gsub("\n", "")))
  -- Prints: 42	3
end)
```

Remarquez l’affichage : une seule lecture a renvoyé les 42 octets, et les trois lignes sont à l’intérieur. Un programme
qui lit avec `read(4096)` en s’attendant à un ISBN cessera de fonctionner le jour où le réseau découpera le flux
autrement. C’est pourquoi chaque protocole définit sa propre **délimitation des messages** (*framing*) : des lignes
terminées par un saut de ligne, une longueur placée avant les données, une ligne vide après une tête. Le lecteur de
`hecate.net` aide pour les cas courants (`read_line`, `read_until`, `read_exact`), et les pages suivantes s’en servent.

L’interface `Stream` demande trois opérations :

- `read(max)` renvoie les octets que livre une réception, au plus `max`. Elle ne renvoie jamais une chaîne vide. Elle
  renvoie `nil` à la fin du flux.
- `write(data)` accepte la totalité de `data`, ou lève une erreur. Elle ne signale jamais une écriture partielle.
- `close()` est idempotente et ne suspend jamais, sauf `BufferedWriter:close`, qui vide d’abord son tampon.

Un flux peut aussi offrir `shutdown()` pour une fermeture partielle, et `is_closed()`. Les flux peuvent être utilisés
avec `<close>`. Ils se composent : le lecteur et l’écrivain tamponnés fonctionnent sur n’importe quel flux, et un flux
TLS est un flux au-dessus d’un autre flux, qu’il possède. Un socket UDP n’est pas un flux : chaque appel déplace un
datagramme, et les frontières comptent ([UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) l’explique).

## 3. Pourquoi un appel se suspend au lieu de vous rappeler

Un appel comme `read` doit attendre : la réponse n’est pas encore là. Un programme a trois façons classiques d’attendre.

- **Bloquer un thread.** Simple à lire, mais un thread par connexion : des milliers de connexions inactives coûtent des
  milliers de threads.
- **Des rappels** (*callbacks*). Un seul thread sert tout le monde, mais votre code est découpé en morceaux : « quand
  les octets arrivent, appelle cette fonction ». La logique d’une conversation est dispersée dans de nombreuses
  fonctions, et une erreur n’a pas de lieu unique où aller.
- **La suspension.** Votre code est écrit comme s’il bloquait. L’appel *suspend* la
  [coroutine](../../reference/glossary.md#concurrency) en cours, l’unité d’exécution propre à Lua, et le réacteur
  exécute les autres coroutines en attendant. Quand le système a une réponse, le réacteur reprend la coroutine
  exactement là où elle s’était arrêtée.

Hecate prend la troisième voie. Aucun rappel n’est jamais exposé à votre code.

```mermaid
sequenceDiagram
    participant A as coroutine A
    participant R as réacteur
    participant B as coroutine B
    participant O as système d’exploitation
    A->>R: read (suspension)
    R->>O: préviens-moi quand des octets arrivent
    R->>B: exécute B en attendant
    B->>R: write (suspension)
    O-->>R: octets pour A
    R->>A: reprise avec les octets
```

Un seul thread exécute tout, et pourtant A se lit comme du code séquentiel :

```lua
local line = reader:read_line()
writer:write(answer(line))
writer:flush()
```

Le prix est une règle : de telles fonctions doivent s’exécuter dans une coroutine gérée par le réacteur, par exemple
dans `reactor.run` ou dans une requête du serveur. En dehors d’une telle coroutine, elles lèvent
`NonYieldableContextError`. Il en va de même dans une fonction à travers laquelle Lua ne peut pas céder la main, comme le
comparateur de `table.sort`.

> [!NOTE] Pour aller plus loin : tout le modèle de concurrence
> Cette page emploie `fork`, `deadline` et `Channel` sans les enseigner. [Le modèle de
> concurrence](../concurrency-and-processes/concurrency-model.md) explique les calculs, les portées, les futures et la
> raison pour laquelle un appel suspendu ne bloque jamais le réacteur.

## 4. Contre-pression : un écrivain rapide rencontre un lecteur lent

Que se passe-t-il si l’importateur écrit plus vite que le worker ne lit ? Sans règle, les octets s’accumulent en mémoire
jusqu’à la mort du processus. La règle de Hecate est la [contre-pression](../../reference/glossary.md#concurrency)
(*back-pressure*) : le producteur *se suspend* au lieu d’accumuler des données.

```mermaid
flowchart LR
    W["écrivain"] --> SB["tampon d’envoi<br/>du système"]
    SB --> RB["tampon de réception<br/>du pair"]
    RB --> R["lecteur"]
    R -. "lit lentement" .-> RB
    RB -. "plein : la fenêtre se ferme" .-> SB
    SB -. "plein : write attend" .-> W
```

Suivez les flèches en pointillés. Le lecteur est lent, donc son tampon de réception se remplit. TCP dit à l’émetteur de
s’arrêter, avec une **fenêtre de réception** qui se réduit à zéro. Le propre tampon de l’émetteur se remplit. Le `write`
suivant n’a nulle part où mettre ses octets, donc il *se suspend* jusqu’à ce qu’il y ait de la place. L’importateur
attend, et rien ne grossit. Dans le script, le worker ne lit pas du tout, et l’importateur tente d’écrire 256 Mio sous
une échéance de 0,3 seconde :

<!-- example: examples/bookshelf-network/tour/backpressure.lua -->
```lua
-- Back-pressure: an importer writes a huge export to a worker that has not
-- started to read, and `write` suspends. Run it from the project directory:
-- `hecate run tour/backpressure.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local release = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    release:receive() -- the worker is busy: it reads nothing yet
    while peer:read() do end
  end)

  local importer = net.connect("127.0.0.1", listener:local_address().port)
  local block = ("x"):rep(65536)
  local sent = 0
  local ok, err = pcall(reactor.deadline, 0.3, function()
    for _ = 1, 4096 do -- 256 MiB, far more than the buffers of the system
      importer:write(block)
      sent = sent + #block
    end
  end)
  print(ok, core.is_instance_of(err, core.DeadlineExceededError))
  -- Prints: false	true
  print(sent > 0, sent < 4096 * #block)
  -- Prints: true	true

  -- A write that was cancelled closes the stream: how much of it left is
  -- unknown.
  print(importer:is_closed())
  -- Prints: true
  release:send(true)
end)
```

Remarquez trois choses. L’échéance a mis fin à la boucle, donc `write` s’est bien suspendu (le premier affichage).
Quelques octets ont été acceptés avant qu’il ne cale, mais beaucoup moins que 256 Mio (le deuxième). Et l’importateur
est fermé (le troisième), pour une raison que donne la section sur l’annulation. La même règle joue du côté de la
lecture : un flux TCP lit à l’avance jusqu’à 64 Kio, puis cesse de lire jusqu’à ce que votre code rattrape son retard,
si bien que la fenêtre du pair se ferme à son tour. Un tube de messages ne lit pas à l’avance.

Le lecteur tamponné borne aussi ce qu’un pair peut vous faire retenir : une ligne ou un enregistrement est limité à
65536 octets par défaut, et `read_exact` prend un paramètre `limit` pour la même raison. Un pair hostile qui n’envoie
jamais de saut de ligne ne peut pas faire croître votre mémoire sans borne.

## 5. Fermeture partielle : « je n’ai plus rien à dire »

Une connexion a deux directions. Comment un client dit-il « c’était toute ma requête » sans raccrocher, puisqu’il veut
encore la réponse ? Avec `shutdown()`, qui met fin à la direction sortante et laisse ouverte la direction entrante. C’est
une [fermeture partielle](../../reference/glossary.md#concurrency) (*half-close*).

```mermaid
sequenceDiagram
    participant I as importateur
    participant W as worker
    I->>W: trois ISBN
    I->>W: shutdown (fin de mon flux)
    Note over W: read renvoie nil : la requête est complète
    W->>I: imported 3 books
    W->>I: close
```

<!-- example: examples/bookshelf-network/tour/half_close.lua -->
```lua
-- Half-close: an importer sends its ISBNs, says that nothing more follows, and
-- keeps reading to get the receipt. Run it from the project directory:
-- `hecate run tour/half_close.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  reactor.fork(function()
    local peer <close> = listener:accept()
    local reader, writer = peer:reader(), peer:writer()
    local count = 0
    while reader:read_line() do count = count + 1 end -- until the half-close
    writer:write(("imported %d books\n"):format(count))
    writer:flush()
  end)

  local importer <close> = net.connect("127.0.0.1", listener:local_address().port)
  importer:write("9780441172719\n9780141439587\n9780156001311\n")
  importer:shutdown() -- nothing more from this side; the stream stays readable
  print(importer:reader():read_line())
  -- Prints: imported 3 books
end)
```

Le worker compte les lignes jusqu’à ce que `read_line` renvoie `nil`, ce qui est la fermeture partielle, puis répond sur
la même connexion. Remarquez que le reçu arrive après `shutdown` : l’importateur pouvait encore lire. Les protocoles qui
marquent ainsi la fin d’une requête s’appuient là-dessus. Pour TLS, `shutdown()` envoie aussi l’alerte `close_notify` qui
dit au pair que rien n’a été coupé ([TLS, confiance et sécurité](tls-trust-and-security.md) explique pourquoi c’est
important).

## 6. Mise en tampon : regrouper les petites écritures, garder les octets non lus

Chaque `write` sur un flux brut est un appel au système. L’**écrivain tamponné** regroupe les petites écritures et les
envoie quand vous appelez `flush`, ou quand son tampon atteint sa capacité (16384 octets par défaut, la taille d’un
enregistrement TLS). Une charge au moins aussi grande que la capacité, écrite alors que rien n’est en tampon, part
directement sur le flux, sans copie. Le **lecteur tamponné** garde les octets arrivés mais non consommés, de sorte que
`read_line` peut renvoyer une ligne et conserver la suivante. `read_until` examine chaque morceau une seule fois, donc
son coût est linéaire en la longueur de l’enregistrement, quel que soit le découpage.

Aucun des deux ne possède son flux : fermer un lecteur ou un écrivain ne ferme pas le flux qui est dessous. Fermer un
écrivain vide ce qu’il retient encore, même quand la portée qui l’entoure est annulée, dans la limite de
`close_timeout` (cinq secondes par défaut).

Un écrivain dont le vidage a échoué ou a été annulé est *empoisonné* : il ne peut pas savoir ce qui a été envoyé. Tant
qu’il n’est pas fermé, tout `write` ou `flush` ultérieur lève une `NetworkError` dont la `cause` est l’échec d’origine.
Fermer un écrivain empoisonné le ferme sans lever d’erreur, car son échec a déjà été signalé.

## 7. Annulation : ce qui est perdu, et ce qui ne l’est pas

Toute opération peut être [annulée](../../reference/glossary.md#concurrency), par une échéance ou par sa portée. Aucune
opération ne prend d’argument de délai : vous l’enveloppez dans `reactor.deadline`. Ce qui survit dépend d’un fait
concernant libuv : elle peut retirer une lecture ou une acceptation en attente, mais elle ne peut pas retirer une
écriture, une connexion ou un `shutdown` déjà confiés au système d’exploitation. Les règles en découlent :

- Un `read`, un `accept` ou un `receive_from` annulé laisse l’objet utilisable et ne perd rien.
- Un `write`, un `send_to`, un `shutdown` ou un `connect` annulé ferme l’objet, car la quantité envoyée est inconnue.

C’est pourquoi l’importateur de la section 4 a été fermé. Voici la première règle à l’œuvre : une échéance annule une
lecture sur un worker silencieux, et la lecture suivante obtient la réponse tardive.

<!-- example: examples/bookshelf-network/tour/cancel_read.lua -->
```lua
-- Cancellation: a deadline around a read on a silent worker. The read is
-- withdrawn and nothing is lost. Run it from the project directory:
-- `hecate run tour/cancel_read.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local answer = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    answer:receive() -- silent until told to answer
    peer:write("OK Dune\n")
    peer:read() -- until the client closes
  end)

  local client <close> = net.connect("127.0.0.1", listener:local_address().port)
  local reader = client:reader()
  local ok, failure = pcall(reactor.deadline, 0.05, function() return reader:read_line() end)
  print(ok, core.is_instance_of(failure, core.DeadlineExceededError), client:is_closed())
  -- Prints: false	true	false

  -- The stream and the reader are intact: the late answer is read now.
  answer:send(true)
  print(reader:read_line())
  -- Prints: OK Dune
end)
```

Remarquez que `client:is_closed()` vaut `false` après l’annulation, et que la réponse arrivée plus tard n’a pas été
perdue. Le tableau de toutes les opérations se trouve dans [Échéances et
annulation](../concurrency-and-processes/deadlines-and-cancellation.md).

## 8. Un seul lecteur à la fois

Une seule coroutine lit, accepte ou reçoit à la fois sur un objet. Un second appel concurrent lève `core.StateError` au
lieu d’attendre : deux lecteurs se partageraient les octets d’un même flux, et ce que chacun verrait dépendrait de
l’ordonnancement. Les écritures se comportent autrement : les écritures de plusieurs coroutines sont mises en file dans
l’ordre des appels, et un lecteur ou un écrivain tamponné met aussi en file un second appel concurrent au lieu de lever
une erreur.

Créez un seul lecteur tamponné par flux et gardez-le. La bibliothèque ne l’impose pas : un second lecteur sur le même
flux n’est pas refusé, et les deux lecteurs se partagent ses octets.

## 9. Pourquoi `close` ne suspend jamais

`close` est la dernière chose qui s’exécute quand un bloc `<close>` se termine, y compris quand la fin est causée par une
annulation. Une coroutine annulée doit libérer ses ressources sans attendre le réseau. Donc `close` rend la main
aussitôt, et réveille avec `ECANCELED` toutes les coroutines qui attendent sur l’objet.

La conséquence est que le `close` d’un flux ne peut pas faire un travail qui exige le réseau : il ne peut pas envoyer
un `close_notify` TLS. Vous le faites explicitement, avant la fin du bloc, avec `stream:shutdown()`. Un écrivain tamponné
est la seule exception : son `close` vide les octets en tampon sous `reactor.shield`, si bien que le vidage survit à une
annulation, et `close_timeout` empêche un pair bloqué de le bloquer à son tour.

## 10. Quand ça échoue

Un échec du transport lève `reactor.TransportError`, une `NetworkError`. `context.errno` est le nom libuv, comme
`ECONNREFUSED` (personne n’écoute), `EPIPE` (le pair est parti) ou `EBADF` (l’objet est fermé), et `context.operation`
nomme l’opération. `IoError` est réservée au système de fichiers et aux processus. Une poignée de main ou une
vérification TLS qui échoue lève `TlsError`, elle aussi une `NetworkError`.

## Pour aller plus loin

- [Le modèle HTTP](http-model.md) : la couche suivante. Ce qu’est un message HTTP sur le fil, et pourquoi le serveur a
  les limites qu’il a.
- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : construisez le worker de l’étagère avec tout ce qui
  précède : boucle d’acceptation, lignes tamponnées, limites, noms.
- [UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) : les transports qui ne sont pas TCP, et comment un nom
  devient une adresse.
- [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) : le tableau complet de ce que
  perd chaque opération annulée.
- Référence : [`hecate.net`](../../reference/net/index.md), [`Stream`](../../reference/net/Stream.md),
  [`hecate.reactor`](../../reference/reactor/index.md).
