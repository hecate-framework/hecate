---
description: Écrire un petit serveur TCP et son client avec hecate.net - un protocole en lignes pour un worker de l’étagère, la boucle d’acceptation, les lignes tamponnées, les limites, les erreurs de connexion et les options de connect et listen.
order: 3
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Se connecter et servir en TCP

*Comment écrire un serveur à moi, et un client pour lui, sur une simple connexion TCP ?*

HTTP n’est pas la seule conversation qui vaille la peine. Un worker qui répond à des questions sur l’étagère, un
importateur qui l’alimente, un petit outil qui parle à une base de données : tous partent d’une connexion et de quelques
règles sur ce que signifient les octets. Cette page en construit un, le **worker de l’étagère**, de la première ligne du
protocole jusqu’à un serveur qui traite plusieurs clients à la fois, avec `hecate.net`.

> [!NOTE] Pour en savoir plus : ce qu’est une connexion
> Une connexion TCP relie deux programmes par un flux ordonné d’octets, identifié par une adresse et un port. Elle
> conserve l’ordre des octets mais pas les frontières de vos écritures, donc un protocole doit dire où finit un message.
> [Le modèle de transport](transport-model.md) explique la connexion, le flux, et pourquoi tout appel qui attend
> *suspend* la coroutine en cours au lieu de vous rappeler. Chaque appel ci-dessous qui attend le fait, et s’exécute
> dans `reactor.run`.

## 1. Concevoir d’abord le protocole

Avant tout code, décidez de ce que disent les deux côtés. Le worker parle à raison d’une ligne par question et d’une
ligne par réponse :

```mermaid
sequenceDiagram
    participant C as client
    participant W as worker
    C->>W: FIND 9780441172719
    W->>C: OK Dune
    C->>W: FIND 9780000000000
    W->>C: NONE
    C->>W: LIST
    W->>C: ERR expected FIND <isbn>
```

La délimitation des messages (*framing*) est la ligne : une requête se termine au premier saut de ligne, et une réponse
aussi. `FIND <isbn>` reçoit pour réponse `OK <title>` ou `NONE` ; tout le reste reçoit `ERR <reason>`. Un protocole
texte comme celui-ci est facile à lire dans un terminal et à tester. Il a aussi un piège que partagent tous les
protocoles en lignes : un pair qui n’envoie jamais de saut de ligne. Le worker ci-dessous borne la ligne à 64 octets.

## 2. Le worker

`shelfnet` est le module du projet d’exemple. Ses fonctions sont la réponse à une ligne, le service d’une connexion, la
boucle d’acceptation, et l’appel du client :

<!-- example: examples/bookshelf-network/src/shelfnet/init.lua -->
```lua
--- A line protocol for a bookshelf worker: one line asks, one line answers.
---
--- `FIND <isbn>` is answered by `OK <title>` or `NONE`; anything else is
--- answered by `ERR <reason>`. Lines end with a line feed.
local reactor = require("hecate.reactor")
local core = require("hecate.core")
local net = require("hecate.net")

local shelfnet = {}

--- The longest request line a worker reads, in bytes.
shelfnet.MAX_LINE = 64

--- The titles of a shelf, by ISBN.
---@alias shelfnet.Catalogue table<string, string>

--- A connection of any transport: TCP, a Unix socket or TLS.
---@alias shelfnet.Connection
---| hecate.net.TcpStream
---| hecate.net.PipeStream
---| hecate.net.TlsStream

--- The answer to one request line.
---@param catalogue shelfnet.Catalogue
---@param line string
---@return string
function shelfnet.answer(catalogue, line)
  local isbn = line:match("^FIND (%d+)$")
  if isbn == nil then return "ERR expected FIND <isbn>" end
  local title = catalogue[isbn]
  if title == nil then return "NONE" end
  return "OK " .. title
end

--- Serves one connection until the client closes its end.
---@param connection shelfnet.Connection
---@param catalogue shelfnet.Catalogue
function shelfnet.serve_connection(connection, catalogue)
  local peer <close> = connection
  local reader = peer:reader({ limit = shelfnet.MAX_LINE })
  local writer = peer:writer()
  while true do
    local ok, line = pcall(reader.read_line, reader)
    if not ok then
      -- A line over the limit: answer, then drop the client.
      if not core.is_instance_of(line, core.ProtocolError) then error(line, 0) end
      writer:write("ERR line too long\n")
      writer:flush()
      return
    end
    if line == nil then return end -- the client closed its end
    writer:write(shelfnet.answer(catalogue, line) .. "\n")
    writer:flush()
  end
end

--- Accepts connections for ever and serves each in a computation of its own,
--- so a slow client never delays the others. Cancel its future to stop it.
---@param listener hecate.net.TcpListener
---@param catalogue shelfnet.Catalogue
function shelfnet.serve(listener, catalogue)
  while true do
    reactor.fork(shelfnet.serve_connection, listener:accept(), catalogue)
  end
end

--- Asks for one ISBN on a connection and returns the answer line.
---@param reader hecate.net.BufferedReader
---@param writer hecate.net.BufferedWriter
---@param isbn string
---@return string
function shelfnet.find(reader, writer, isbn)
  writer:write("FIND " .. isbn .. "\n")
  writer:flush()
  return (assert(reader:read_line(), "the worker closed the connection"))
end

return shelfnet
```

Quatre points du code méritent une lecture lente.

- `answer` ne sait rien du réseau : elle transforme une ligne en une ligne, si bien qu’un test unitaire n’a besoin
  d’aucun socket.
- `serve_connection` prend une connexion en `<close>` : quoi qu’il arrive, erreur ou annulation, elle est fermée quand la
  fonction se termine. Elle enveloppe le flux dans un lecteur et un écrivain tamponnés. `peer:reader({ limit = 64 })`
  fait lever à `read_line` une `ProtocolError` quand une ligne dépasse 64 octets, et le worker répond puis abandonne ce
  client.
- `read_line` renvoie `nil` quand le client a fermé proprement son extrémité. C’est la façon normale de terminer une
  conversation.
- `serve` boucle sur `accept` et démarre avec `fork` **une coroutine par connexion**, si bien qu’un client lent ne
  retarde personne. Elle ne rend jamais la main : pour l’arrêter, annulez la future que `fork` a renvoyée.

## 3. L’exécuter

Le script `tour/lookup.lua` démarre le worker sur un port libre et lui parle. Lancez-le depuis le répertoire du projet
avec `hecate run tour/lookup.lua`.

<!-- example: examples/bookshelf-network/tour/lookup.lua -->
```lua
-- A bookshelf worker over TCP: it answers one line with one line. Run it from
-- the project directory: `hecate run tour/lookup.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local catalogue = {
  ["9780441172719"] = "Dune",
  ["9780141439587"] = "Emma",
}

reactor.run(function()
  -- Port 0 asks the system for a free port; `local_address` tells which.
  local listener <close> = net.listen("127.0.0.1", 0)
  local address = listener:local_address()
  print(address.ip, address.port > 0, address.family)
  -- Prints: 127.0.0.1	true	inet

  local serving = reactor.fork(shelfnet.serve, listener, catalogue)

  local client <close> = net.connect("127.0.0.1", address.port)
  local reader, writer = client:reader(), client:writer()
  print(shelfnet.find(reader, writer, "9780441172719"))
  -- Prints: OK Dune
  print(shelfnet.find(reader, writer, "9780000000000"))
  -- Prints: NONE

  -- A request the protocol does not know is answered, not ignored.
  writer:write("LIST\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: ERR expected FIND <isbn>

  -- A line longer than the worker accepts ends the conversation.
  writer:write(("9"):rep(200) .. "\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: ERR line too long
  print(reader:read_line())
  -- Prints: nil

  serving:cancel()
end)
```

Le premier affichage montre ce que `listen` a lié : le port `0` demande au système un port libre, et `local_address()`
dit lequel (`address.port` est ici un nombre supérieur à zéro ; le vôtre diffère). La famille `inet` signifie IPv4.

Vient ensuite la conversation. `FIND` répond avec le titre ou avec `NONE` ; une requête que le protocole ne connaît pas
reçoit une réponse, elle n’est pas ignorée. La dernière requête compte 200 chiffres : la limite du lecteur a joué, le
worker a répondu `ERR line too long` et a fermé la connexion, ce qui explique que la lecture suivante soit `nil`, la fin
du flux.

## 4. Se connecter

`net.connect(host, port, options?)` ouvre une connexion et renvoie un `TcpStream`. L’hôte peut être un nom ou une adresse
numérique. Un nom doit d’abord être résolu en adresses, et une machine peut en avoir plusieurs (IPv4 et IPv6). `connect`
les essaie dans l’ordre où le résolveur les donne, comme le recommande la RFC 8305 (« Happy Eyeballs ») :

- la tentative suivante démarre après 250 millisecondes, ou aussitôt quand une tentative échoue ;
- la première tentative qui se connecte l’emporte ;
- les tentatives perdantes sont annulées.

Les options sont `nodelay` (`true` par défaut : les petites écritures partent aussitôt au lieu d’attendre d’être
fusionnées), `keepalive` (`false` par défaut), `keepalive_delay` et `family` (`"inet"` ou `"inet6"`). Une option inconnue
lève `ArgumentError` avant que quoi que ce soit ne soit résolu.

Quand aucune adresse ne se connecte, `connect` lève une `reactor.TransportError`. Son message nomme l’hôte et les
adresses essayées. Une connexion à un port sans écouteur est le cas courant :

<!-- example: examples/bookshelf-network/tour/connect_refused.lua -->
```lua
-- What a client reads when nobody listens. Run it from the project directory:
-- `hecate run tour/connect_refused.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  -- A port that was free a moment ago, and has no listener now.
  local listener = net.listen("127.0.0.1", 0)
  local port = listener:local_address().port
  listener:close()

  local ok, err = pcall(net.connect, "127.0.0.1", port)
  ---@cast err any
  print(ok, core.is_instance_of(err, reactor.TransportError))
  -- Prints: false	true
  print(err.context.errno, err.context.host, err.context.port == port)
  -- Prints: ECONNREFUSED	127.0.0.1	true
  print(#err.context.attempts, err.context.attempts[1].address)
  -- Prints: 1	127.0.0.1

  -- An option that does not exist is refused before anything is resolved.
  local mistyped, refusal = pcall(net.connect, "127.0.0.1", port, { timeout = 5 })
  print(mistyped, core.name(refusal))
  -- Prints: false	ArgumentError
end)
```

Remarquez `context.errno` : `ECONNREFUSED` est le nom libuv de « personne n’écoute à cette adresse ».
`context.attempts` liste chaque adresse essayée avec son propre errno (une ici). Le troisième affichage est une erreur
du programmeur, pas du réseau, et il lève une autre classe d’erreur : `ArgumentError`, une
[précondition](../../reference/glossary.md#object-model-and-architecture) rompue par l’appelant.

## 5. Lire et écrire

En pratique, vous enveloppez un flux dans un lecteur tamponné et un écrivain tamponné, un de chaque par flux :

```lua
local reader, writer = stream:reader(), stream:writer()
```

Le lecteur et l’écrivain offrent ces appels :

- `reader:read_line()` renvoie une ligne sans sa fin de ligne. Il renvoie `nil` quand le flux s’est terminé
  proprement avant le moindre octet d’une nouvelle ligne.
- `reader:read_until(delimiter)` renvoie les octets qui précèdent un délimiteur.
- `reader:read_exact(count, limit)` renvoie exactement `count` octets, ou lève `EndOfStreamError` quand le flux se
  termine avant. Les octets reçus restent dans le lecteur (`context.buffered`).
- `writer:write(data)` ajoute à un tampon. Rien n’est garanti de quitter le processus avant que `writer:flush()` ne
  rende la main.

Passez `limit` à `read_exact` quand `count` vient du [pair](../../reference/glossary.md#concurrency), l’autre extrémité
de la connexion : un pair hostile ne peut alors pas vous faire mettre en tampon sans borne. Les lignes et les
enregistrements sont limités à 65536 octets par défaut, et un plus long lève `ProtocolError` ; passez `{ limit = n }` à
`stream:reader()` pour le changer, comme l’a fait le worker.

> [!TIP] Un lecteur par flux
> `stream:reader()` crée un nouveau lecteur à chaque appel. Deux lecteurs sur un même flux se partageraient ses octets.
> Créez un seul lecteur par flux et gardez-le.

Vous pouvez aussi appeler directement `stream:read(max)` et `stream:write(data)`. `write` accepte la totalité de `data`
ou lève une erreur. Elle ne renvoie jamais un compte partiel.

## 6. Fermer avec `<close>`

Les flux, les écouteurs, les lecteurs et les écrivains implémentent le protocole `<close>` de Lua 5.5. Déclarez-les avec
`local stream <close> = ...`, et ils sont fermés à la fin du bloc, même sur une erreur ou une annulation. `close` est
idempotente. Fermer un lecteur ou un écrivain ne ferme pas le flux qui est dessous. Fermer un écrivain vide ce qu’il
tient encore en tampon, dans la limite de `close_timeout` (5 secondes par défaut), et lève une erreur si le vidage
échoue ou dépasse le délai. Après `close`, tout usage lève `reactor.TransportError` avec `context.errno` valant `EBADF`.

## 7. Servir

`net.listen(host, port, options?)` lie une adresse et renvoie un `TcpListener`. `listener:accept()` se suspend jusqu’à ce
qu’un client se connecte et renvoie un `TcpStream`. La boucle d’acceptation de `shelfnet.serve` est l’idiome :
`accept`, `fork`, on recommence. Annuler un `accept` conserve l’écouteur et les connexions déjà en file d’attente chez
lui, ce qui est la façon d’arrêter proprement une boucle.

Les options de `listen` sont celles de `connect`, plus `backlog` (128 par défaut, le nombre de connexions que le système
met en file pendant que votre boucle est occupée) et `reuseport`.

> [!NOTE] Un nom, plusieurs adresses
> `net.listen("localhost", port)` lie chaque adresse que liste le résolveur, généralement `127.0.0.1` et `::1`, sur le
> même port. `accept` prend les connexions de toutes. Une adresse que la machine ne peut pas lier (pas d’IPv6, par
> exemple) est ignorée. Passez une adresse numérique, ou `family`, pour n’en lier qu’une. Un service de production passe
> une adresse numérique : un nom qui lie toutes les adresses élargit la surface d’écoute.

> [!WARNING] `reuseport` n’est pas encore utilisable
> `reuseport = true` permet à plusieurs processus d’écouter sur un même port. Il lève aujourd’hui `TransportError` avec
> `ENOTSUP`, parce que luv 1.53 ne l’expose pas pour TCP (OQ-43). Vérifiez d’abord `reactor.supports_reuseport()`. Voir
> [Servir avec plusieurs processus](../ship-it/multi-process-serving.md) pour la stratégie qui fonctionne aujourd’hui.

## Pour aller plus loin

- [Le modèle de transport](transport-model.md) : contre-pression, fermeture partielle, mise en tampon et annulation :
  ce que font les appels ci-dessus quand le pair est lent ou silencieux.
- [UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) : le même worker sur un socket local, des datagrammes à
  la place des flux, et ce que fait vraiment la résolution d’un nom.
- [Client et serveur TLS](tls-client-and-server.md) : chiffrer cette conversation même, et refuser les serveurs auxquels
  vous ne pouvez pas faire confiance.
- [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) : borner chaque appel de cette
  page avec `reactor.deadline`.
- Référence : [`hecate.net`](../../reference/net/index.md), [`TcpStream`](../../reference/net/TcpStream.md),
  [`TcpListener`](../../reference/net/TcpListener.md).
