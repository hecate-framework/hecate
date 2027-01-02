---
description: Comment un nom devient une adresse (DNS), quand préférer des datagrammes UDP à un flux TCP, et comment servir un socket Unix local ou un tube nommé Windows - avec un notificateur de l’étagère et le même worker sur un socket local.
order: 4
source_hash: 3c9b34432ee4f670
---

# UDP, sockets Unix, tubes nommés et DNS

*Et si l’autre extrémité n’est pas un serveur TCP que j’atteins par un numéro : un nom d’hôte, un datagramme, un
programme de ma propre machine ?*

[Se connecter et servir en TCP](connect-and-serve-over-tcp.md) a employé le transport le plus courant. Cette page couvre
les trois autres qu’offre `hecate.net`, dans l’ordre où vous les rencontrez : d’abord comment un **nom** devient une
adresse (tous les autres transports en ont besoin), puis **UDP**, qui envoie des messages au lieu d’un flux, puis les
**sockets locaux**, qui restent sur une seule machine. Chacun est présenté avant d’être utilisé.

Tous les appels ci-dessous qui attendent suspendent la [coroutine](../../reference/glossary.md#concurrency) en cours :
elle se met en pause et laisse les autres s’exécuter. Lancez-les dans `reactor.run`.

## 1. DNS : d’un nom à une adresse

Le réseau déplace des paquets entre des **adresses** : `127.0.0.1` (IPv4) ou `::1` (IPv6). Les gens emploient des
**noms** : `library.example`. Le **Domain Name System** (DNS, système de noms de domaine) est l’annuaire qui associe
l’un à l’autre. L’interroger s’appelle *résoudre* un nom. Un nom peut avoir plusieurs adresses, des deux sortes, et la
réponse arrive dans l’ordre que choisit le résolveur du système.

```mermaid
sequenceDiagram
    participant A as votre code
    participant R as réacteur
    participant P as pool de threads
    participant D as résolveur
    A->>R: net.resolve("localhost")
    R->>P: cherche-le (un thread, pas le réacteur)
    P->>D: demande au système
    D-->>P: 127.0.0.1, ::1
    P-->>R: adresses
    R->>A: reprise avec la liste
```

La recherche est un appel bloquant du système d’exploitation, donc le réacteur l’exécute dans le **pool de threads** de
libuv et reprend votre coroutine avec le résultat : les autres coroutines ne sont pas retenues.
`net.resolve(host, options?)` renvoie une liste de `{ ip, family }` dans l’ordre du résolveur, jamais vide. L’option
`family` (`"inet"` ou `"inet6"`) ne garde qu’une sorte.

<!-- example: examples/bookshelf-network/tour/resolve.lua -->
```lua
-- DNS: a name becomes numeric addresses, in the order of the resolver. Run it
-- from the project directory: `hecate run tour/resolve.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  for _, address in ipairs(net.resolve("localhost", { family = "inet" })) do
    print(address.ip, address.family)
    -- Prints: 127.0.0.1	inet
  end

  -- Connecting does it for you: the host of `net.connect` may be a name.
  local listener <close> = net.listen("127.0.0.1", 0)
  local client <close> = net.connect("localhost", listener:local_address().port, { family = "inet" })
  print(client:peer_address().ip)
  -- Prints: 127.0.0.1
end)
```

Le premier affichage est la liste pour `localhost`, restreinte à IPv4. Le second montre que vous appelez rarement
`resolve` vous-même pour TCP : l’hôte de `net.connect` peut être un nom, et `connect` le résout d’abord. Vous l’appelez
quand une API ne prend que des adresses numériques, comme UDP plus bas.

Quand un nom ne se résout pas, `resolve` lève une `reactor.TransportError`. Son message et `context.host` portent le
nom, et `context.errno` est le code du résolveur, par exemple `EAI_NONAME` (« ce nom n’existe pas »). Deux limites à
connaître. Le pool de threads compte quatre threads par défaut, donc de nombreuses résolutions lentes peuvent se mettre en
file les unes derrière les autres. Et il n’y a pas de cache : chaque appel interroge de nouveau. Bornez une résolution
avec `reactor.deadline` comme tout autre appel ; une résolution annulée rend la main aussitôt, et son résultat tardif est
écarté.

## 2. UDP : des messages, pas un flux

TCP construit une connexion et garantit que chaque octet arrive, une fois, dans l’ordre. Cette garantie coûte une poignée
de main, et elle fait qu’un paquet en retard retient tout ce qui le suit. **UDP** ([RFC
768](https://www.rfc-editor.org/rfc/rfc768)) renonce à la garantie et à la connexion. Vous envoyez un **datagramme** :
un message autonome vers une adresse et un port. Il peut arriver, arriver deux fois, arriver dans le désordre, ou ne pas
arriver, et personne ne vous le dit.

- Choisissez TCP quand chaque octet compte et que l’ordre compte : une conversation, un fichier, HTTP.
- Choisissez UDP pour de petits messages indépendants dont le dernier compte plus que tous les autres, ou dont vous gérez
  vous-même la perte : une notification, un signal de vie, une métrique, une recherche de nom.

```mermaid
flowchart LR
    subgraph TCP
    A1["client"] -- "connexion, puis un flux<br/>ordonné, retransmis" --> B1["serveur"]
    end
    subgraph UDP
    A2["émetteur"] -- "datagramme<br/>pas de connexion, pas de promesse" --> B2["récepteur"]
    end
```

La différence essentielle pour votre code est la **frontière**. Un flux ne conserve pas les frontières de vos écritures ;
un datagramme les conserve toujours. Trois appels à `send_to` sont trois datagrammes, et trois appels à `receive_from`
renvoient exactement ces trois-là. Le notificateur de l’étagère ci-dessous est informé de chaque livre qu’ajoute
l’importateur :

<!-- example: examples/bookshelf-network/tour/datagrams.lua -->
```lua
-- UDP: a notifier hears about every book added to the shelf. Each datagram is
-- one message; none is split or merged with another. Run it from the project
-- directory: `hecate run tour/datagrams.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local notifier <close> = net.bind_udp("127.0.0.1", 0)
  local importer <close> = net.bind_udp("127.0.0.1", 0)
  local target = notifier:local_address().port

  -- `send_to` takes a numeric address: resolve a name first with `net.resolve`.
  for _, isbn in ipairs({ "9780441172719", "9780141439587", "9780156001311" }) do
    importer:send_to("127.0.0.1", target, "added " .. isbn)
  end
  for _ = 1, 3 do
    local payload, from = notifier:receive_from()
    print(payload, from.ip, from.port == importer:local_address().port)
    -- Prints: added 9780441172719	127.0.0.1	true
    -- added 9780141439587	127.0.0.1	true
    -- added 9780156001311	127.0.0.1	true
  end
end)
```

`net.bind_udp(host, port, options?)` lie un `UdpSocket` à la première adresse en laquelle `host` se résout ; le port `0`
choisit un port libre, et la seule option est `family`. Remarquez l’affichage : chaque `receive_from` a renvoyé une charge
et l’adresse de son émetteur sous la forme `{ ip, port, family }`, ce qui permet au récepteur de répondre.
`send_to(host, port, data)` met la destination en premier, comme `net.connect`, et ne prend qu’une **adresse
numérique**. Un nom d’hôte lève `ArgumentError`, dont le message renvoie à `net.resolve` : un datagramme n’a pas de
connexion, donc il n’y a pas de seconde adresse sur laquelle réessayer. C’est vous qui choisissez l’adresse. Une charge
peut être vide.

Un socket UDP ne sert qu’un `receive_from` à la fois ; un second appel concurrent lève `StateError`. Un `receive_from`
annulé ne perd aucun datagramme ; un `send_to` annulé ferme le socket (les mêmes règles que pour les flux, voir [le
modèle de transport](transport-model.md)).

> [!WARNING] Ne supposez pas la livraison
> UDP ne signale rien : un datagramme peut être perdu, dupliqué ou réordonné, et `send_to` qui rend la main signifie
> seulement que le système l’a accepté. Un récepteur qui ne lit pas assez vite voit l’excédent jeté par le noyau, sans
> que l’émetteur en soit informé. `hecate.net` n’ajoute ni retransmission, ni acquittement, ni ordre : construisez-les
> au-dessus d’UDP, ou utilisez TCP. Un datagramme n’est jamais livré en partie : celui qui dépasse le tampon de
> réception (65536 octets, plus que toute charge UDP) est écarté et `receive_from` lève `TransportError` avec `errno`
> `EMSGSIZE` ; le socket reste ouvert. Dimensionnez vos datagrammes en dessous de la MTU du chemin (environ 1200 octets
> sont sûrs sur internet). `::` est à double pile sur Linux et macOS, et IPv6 seulement sous Windows par défaut, sans
> option pour le changer.

## 3. Sockets locaux : un flux qui ne quitte jamais la machine

Deux programmes sur une même machine, un worker et le programme qui le supervise, n’ont pas besoin d’une adresse sur le
réseau. Un **socket de domaine Unix** est un flux comme TCP, avec une adresse qui est un **chemin dans le système de
fichiers** au lieu d’un nombre. Sous Windows, la même idée est un **tube nommé**, dont le chemin a la forme
`\\.\pipe\name`. Ses avantages : rien d’extérieur à la machine ne peut l’atteindre, les permissions du fichier disent qui
peut se connecter, et il évite les couches réseau.

Comme c’est un flux, l’API est celle de TCP. Le worker de la page précédente le sert sans changement :

<!-- example: examples/bookshelf-network/tour/local_socket.lua -->
```lua
-- A Unix-domain socket (a named pipe on Windows): the stream API is the one of
-- TCP, so the worker of `tour/lookup.lua` serves it unchanged. Run it from the
-- project directory: `hecate run tour/local_socket.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local WINDOWS = package.config:sub(1, 1) == "\\"
local name = ("shelf-%x-%d"):format(os.time(), math.random(0, 1 << 30))
local path = WINDOWS and ("\\\\.\\pipe\\" .. name)
  or ((os.getenv("TMPDIR") or "/tmp") .. "/" .. name .. ".sock")

reactor.run(function()
  -- The path must not exist; `mode` says who may connect (default: the owner).
  local listener <close> = net.listen_pipe(path, { mode = "owner" })
  local serving = reactor.fork(function()
    while true do
      reactor.fork(shelfnet.serve_connection, listener:accept(), { ["9780441172719"] = "Dune" })
    end
  end)

  local client <close> = net.connect_pipe(path)
  print(shelfnet.find(client:reader(), client:writer(), "9780441172719"))
  -- Prints: OK Dune
  print(client:path() == path)
  -- Prints: true
  serving:cancel()
end)
```

`net.listen_pipe(path, options?)` écoute et ne se suspend pas. `net.connect_pipe(path)` se suspend et renvoie le
`PipeStream`, qui a l’API de `TcpStream` (`reader`, `writer`, `shutdown`, `close`...) plus `path()`. Le script a affiché
la réponse du worker, puis le chemin du flux.

> [!NOTE] À ne pas confondre avec un tube de messages
> `PipeStream` est un socket de flux local. Le [tube de messages](../../reference/glossary.md#concurrency) de
> `reactor.ipc`, qui transporte des messages à trames entre un primaire et ses workers, est autre chose. [Lancer des
> processus et transmettre des connexions](../concurrency-and-processes/run-processes-and-pass-connections.md) l’utilise.

### Options et permissions

- `backlog` est un entier positif, 128 par défaut. Il est ignoré sous Windows.
- `mode` fixe les permissions du fichier de socket : `"owner"` (par défaut), `"readable"`, `"writable"` ou
  `"readwrite"`. Il n’a aucun effet sous Windows.

Se connecter à un socket de domaine Unix exige la permission d’écriture, donc `"readable"` n’est d’aucune utilité pour se
connecter sous POSIX. Employez `"writable"` ou `"readwrite"` pour laisser d’autres utilisateurs se connecter. Sous Unix,
le socket est créé dans un répertoire privé avec ses permissions définitives, puis lié à votre chemin, de sorte qu’aucun
autre utilisateur ne peut se connecter entre-temps. Si le système de fichiers refuse le lien, le socket est lié
directement et restreint juste après.

### Le chemin et ses restes

Le chemin ne doit pas exister : lier un chemin existant échoue avec `EADDRINUSE`. L’écouteur supprime son fichier de
socket en se fermant. Après un plantage, un fichier périmé subsiste : supprimez-le avant d’écouter de nouveau. Un
processus tué au mauvais moment peut aussi laisser un répertoire vide nommé `.hs-XXXXXX` à côté du chemin de votre
socket ; nettoyez-les de temps en temps :

```sh
find /run/myapp -maxdepth 1 -name '.hs-*' -type d -empty -delete
```

Un nom de tube Windows compte au plus 256 caractères. Un chemin de socket Unix compte au plus 107 octets (103 sous
macOS), le NUL final exclu. Un chemin plus long lève `ArgumentError`. Sous Windows, un chemin périmé après un plantage
n’est pas un problème : le tube disparaît avec le processus.

## Pour aller plus loin

- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : retour au worker que ces transports portent.
- [Le modèle de transport](transport-model.md) : pourquoi `send_to` et `write` sont annulés différemment, et comment
  fonctionne la contre-pression pour chaque transport.
- [Client et serveur TLS](tls-client-and-server.md) : chiffrer un flux TCP ; un socket local n’en a pas besoin, puisque
  rien ne quitte la machine.
- [Lancer des processus et transmettre des connexions](../concurrency-and-processes/run-processes-and-pass-connections.md) :
  quand deux processus d’une même machine doivent se passer des connexions entières, pas des octets.
- Référence : [`net.bind_udp`](../../reference/net/functions/bind_udp.md), [`UdpSocket`](../../reference/net/UdpSocket.md),
  [`net.resolve`](../../reference/net/functions/resolve.md),
  [`net.listen_pipe`](../../reference/net/functions/listen_pipe.md),
  [`net.connect_pipe`](../../reference/net/functions/connect_pipe.md).
