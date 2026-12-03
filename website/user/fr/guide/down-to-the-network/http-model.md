---
description: Ce qu’est un message HTTP sur le fil, comment une connexion vit de l’acceptation à la fermeture, où finit un message, et pourquoi chaque limite de hecate.http a la valeur par défaut qu’elle a.
order: 2
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Le modèle HTTP

*À quoi ressemble une requête HTTP sur le fil, comment vit une connexion, et pourquoi les limites du serveur sont-elles
ce qu’elles sont ?*

Vous écrivez des actions et des routes, et le cadre applicatif les transforme en HTTP. Cela suffit pendant des années.
Cette page est pour le jour où vous lisez une requête en échec dans un journal, où vous réglez une limite, ou où vous
vous demandez ce qu’un mandataire fait de votre trafic. Elle part des octets et construit par-dessus, et elle ne suppose
que l’essentiel du [modèle de transport](transport-model.md) : une connexion est un flux ordonné d’octets, et un flux ne
conserve pas les frontières de ce qui a été écrit.

## 1. HTTP est une conversation de messages texte

HTTP est une règle qui dit ce que signifient les octets d’un flux. Un côté, le **client**, envoie une **requête**.
L’autre, le **serveur**, envoie une **réponse**. Il n’y a rien d’autre dans le protocole : chaque échange est une requête
et une réponse.

```mermaid
flowchart TD
    A["action, route, filtres<br/>votre code et hecate.kernel"] --> B["hecate.http<br/>messages, connexion, limites"]
    B --> C["hecate.net<br/>flux, TLS"]
    C --> D["TCP"]
```

`hecate.http` parle HTTP/1.1 ([RFC 9112](https://www.rfc-editor.org/rfc/rfc9112)) et suit la sémantique de la
[RFC 9110](https://www.rfc-editor.org/rfc/rfc9110) : *méthode*, *cible*, *code d’état*, *champ*, *contenu* et *type de
média*. Il n’a ici ni routage, ni HTTP/2, ni WebSocket. HTTPS est le même protocole au-dessus d’un flux TLS, et rien
d’autre ne change ([TLS, confiance et sécurité](tls-trust-and-security.md)).

## 2. Un message, octet par octet

Un message est un texte de forme fixe : une **ligne de départ**, puis des **champs** (un `Nom: valeur` par ligne), puis
une ligne vide, puis le **contenu**, s’il y en a un. Les lignes se terminent par un retour chariot et un saut de ligne
(`\r\n`, noté CRLF). La ligne de départ et les champs ensemble forment la [tête](../../reference/glossary.md#http)
(*head*) du message.

```mermaid
flowchart TD
    S["ligne de départ<br/>GET /books/9780441172719 HTTP/1.1"] --> F["champs<br/>Host: localhost<br/>Connection: close"]
    F --> E["ligne vide<br/>CRLF"]
    E --> C["contenu<br/>facultatif"]
```

Le script ci-dessous fait ce que ferait `curl`, sans aucune bibliothèque HTTP côté client : il écrit les octets d’une
requête dans un socket et affiche ce que le serveur renvoie, avec les fins de ligne rendues visibles. Le serveur est un
`http.Server` dont l’action répond par le titre d’un livre ou par un 404.

<!-- example: examples/bookshelf-network/tour/wire_exchange.lua -->
```lua
-- HTTP as bytes: what a client writes and what the server answers. Run it from
-- the project directory: `hecate run tour/wire_exchange.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

local BOOKS = { ["9780441172719"] = "Dune" }

-- The action answers a request: the title of a book, or a 404.
local function action(request)
  local isbn = request.path:match("^/books/(%d+)$")
  if isbn and BOOKS[isbn] then
    return http.Response(200, { content = BOOKS[isbn] })
  end
  return http.Response(404, { content = "no such book" })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local port = listener:local_address().port

  -- A request is a start line, fields, an empty line and the content.
  print(wire.visible(wire.converse(port, table.concat({
    "GET /books/9780441172719 HTTP/1.1\r\n",
    "Host: localhost\r\n",
    "Connection: close\r\n",
    "\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Content-Length: 4\r\n
  -- Connection: close\r\n
  -- \r\n
  -- Dune

  -- Two requests sent at once on one connection are answered in order, and
  -- the connection stays open between them. The first answer ends where its
  -- `Content-Length` says: after `Dune`.
  print(wire.visible(wire.converse(port, table.concat({
    "GET /books/9780441172719 HTTP/1.1\r\nHost: localhost\r\n\r\n",
    "GET /books/0 HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Content-Length: 4\r\n
  -- \r\n
  -- DuneHTTP/1.1 404 Not Found\r\n
  -- Content-Length: 12\r\n
  -- Connection: close\r\n
  -- \r\n
  -- no such book

  server:shutdown()
  reactor.join(serving)
end)
```

Lisez le premier affichage. La requête tient en quatre lignes : `GET` est la **méthode** (ce qu’il faut faire),
`/books/9780441172719` la **cible** (sur quoi le faire), `HTTP/1.1` la version. `Host` est obligatoire en HTTP/1.1, car
un même serveur peut héberger plusieurs noms. La réponse commence par `HTTP/1.1 200 OK` : un **code d’état** (200, « ça
a marché ») et une phrase de raison. Viennent ensuite les champs, la ligne vide, et le contenu `Dune`. Le serveur envoie
aussi un champ `Date`, que l’utilitaire supprime parce qu’il change à chaque exécution. L’utilitaire lui-même est petit, et
mérite d’être lu une fois :

<!-- example: examples/bookshelf-network/src/shelfnet/wire.lua -->
```lua
--- Helpers to talk HTTP as bytes, the way a client that is not an HTTP
--- library would: write bytes to a socket, read what comes back.
local net = require("hecate.net")

local wire = {}

--- Writes `bytes` to the server on `port` and returns everything that comes
--- back until the server closes the connection.
---@param port integer
---@param bytes string
---@return string
function wire.converse(port, bytes)
  local connection <close> = net.connect("127.0.0.1", port)
  connection:write(bytes)
  local received = {}
  while true do
    local chunk = connection:read()
    if chunk == nil then break end
    received[#received + 1] = chunk
  end
  return table.concat(received)
end

--- Makes the line ends of a message visible, and drops its `Date` field,
--- which changes at every run.
---@param message string
---@return string
function wire.visible(message)
  local text = message:gsub("Date: [^\r]*\r\n", "")
  return (text:gsub("\r\n", "\\r\\n\n"))
end

--- The status line of a response, without its line end.
---@param message string
---@return string?
function wire.status(message)
  return message:match("^HTTP/1.1 ([^\r]*)\r\n")
end

return wire
```

Le second affichage montre deux faits à la fois. Les deux requêtes ont été écrites d’un coup sur une seule connexion, et
les réponses sont revenues dans l’ordre : le 200, puis le 404. C’est le **pipelining** ([RFC
9112](https://www.rfc-editor.org/rfc/rfc9112) section 9.3.2) : la première réponse est immédiatement suivie de la
seconde, sans rien entre elles que son `Content-Length: 4`. La connexion est restée ouverte entre les deux requêtes,
parce que les connexions HTTP/1.1 sont [persistantes](../../reference/glossary.md#http) sauf si un côté dit
`Connection: close`, comme le fait la seconde requête.

## 3. Où finit le contenu ?

Un flux n’a pas de frontières de messages, donc chaque message doit dire où finit son contenu. Il y a deux façons. Avec
un champ `Content-Length`, le contenu fait exactement ce nombre d’octets (comme ci-dessus). Quand l’émetteur ne connaît
pas encore la longueur (il diffuse une longue liste, par exemple), il emploie `Transfer-Encoding: chunked` : le contenu
est envoyé en **fragments** (*chunks*), chacun étant sa taille en hexadécimal, un CRLF, ses octets et un CRLF. Un
fragment de taille `0` le termine.

<!-- example: examples/bookshelf-network/tour/wire_chunked.lua -->
```lua
-- A response whose length is not known in advance is sent in chunks. Run it
-- from the project directory: `hecate run tour/wire_chunked.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

-- An action whose content is a function that writes it piece by piece.
local function action()
  return http.Response(200, {
    content = function(write)
      write("Dune\n")
      write("Emma\n")
    end,
  })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)

  -- Each chunk is its size in hexadecimal, then its bytes; a chunk of size 0
  -- ends the content.
  print(wire.visible(wire.converse(listener:local_address().port, table.concat({
    "GET /titles HTTP/1.1\r\n",
    "Host: localhost\r\n",
    "Connection: close\r\n",
    "\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Transfer-Encoding: chunked\r\n
  -- Connection: close\r\n
  -- \r\n
  -- 5\r\n
  -- Dune
  -- \r\n
  -- 5\r\n
  -- Emma
  -- \r\n
  -- 0\r\n
  -- \r\n
  --

  server:shutdown()
  reactor.join(serving)
end)
```

Remarquez le `5`, qui est la taille de `Dune\n`, et le fragment `0` à la fin. La ligne vide après l’affichage est le
dernier CRLF. L’action a seulement donné une fonction qui écrit ; le serveur a choisi la délimitation d’après ce qu’on
lui a donné.

C’est le point le plus délicat du protocole. Si deux machines sur le chemin, un mandataire et un serveur par exemple, ne
s’accordent pas sur l’endroit où finit un message, un attaquant peut cacher une seconde requête à l’intérieur de la
première : la **dissimulation de requêtes** (*request smuggling*). C’est pourquoi les champs de délimitation
appartiennent au protocole, pas à votre code. Le serveur fixe `Content-Length`, `Transfer-Encoding` et `Connection`, et
remplace ceux de l’action. Le client fixe lui-même `Host`, `Content-Length` et `Transfer-Encoding`, conserve votre champ
`Connection`, et ne réutilise pas une connexion après un `Connection: close` que vous avez envoyé.

## 4. Le modèle de message de Hecate

Un message est une simple donnée accompagnée de quelques méthodes, avec le vocabulaire de la RFC 9110.

- `Request` contient une `method`, une `target` (et son `path` et sa `query`), des `fields` et un contenu.
- `Response` contient un `status`, une `reason`, des `fields` et un contenu.
- `Fields` contient les champs d’un message.
- `MediaType` analyse et formate les valeurs de `Content-Type`, et `Status` connaît les phrases de raison et les codes
  d’état qui ne portent jamais de contenu.
- `Cookie` et `SetCookie` analysent le champ `Cookie` et formatent `Set-Cookie`, comme l’exige la RFC 6265.

Les mêmes classes servent le serveur et le client. Une [action](../../reference/glossary.md#object-model-and-architecture),
la fonction qui sert une requête, renvoie une `Response` ; le client en renvoie une aussi, dont le contenu est encore sur
le fil. Les `Fields` ne sont pas sensibles à la casse, peuvent contenir plusieurs valeurs pour un même nom, et gardent
leur ordre. Ils refusent CR, LF et NUL dans une valeur, ainsi que les noms qui ne sont pas des jetons, de sorte qu’un
saut de ligne dissimulé ne devient jamais un second champ :

<!-- example: examples/bookshelf-network/tour/fields.lua -->
```lua
-- The header fields of a message: case-insensitive names, several values for
-- one name, and a refusal of line breaks in a value. Run it from the project
-- directory: `hecate run tour/fields.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local http = require("hecate.http")

local fields = http.Fields()
fields:add("Set-Cookie", "shelf=poetry")
fields:add("set-cookie", "theme=dark")
print(fields:get("SET-COOKIE"), #fields:get_all("Set-Cookie"))
-- Prints: shelf=poetry	2

-- A line break in a value would end the field and start another one: the
-- classic way to inject a field into a response. `Fields` refuses it.
local ok, err = pcall(fields.set, fields, "X-Note", "one\r\nSet-Cookie: admin=1")
print(ok, core.name(err))
-- Prints: false	ArgumentError
print(#fields:get_all("Set-Cookie"))
-- Prints: 2
```

Remarquez que `Set-Cookie` est le seul champ qui n’est jamais combiné en une seule ligne, ce qui explique l’existence de
`get_all` : les cookies restent deux valeurs.

### Le contenu est un flux

Le contenu d’un message peut être volumineux, c’est donc un [flux](../../reference/glossary.md#concurrency) lu à la
demande. Une requête de serveur et une réponse de client donnent un `ContentStream` : `read()` renvoie un fragment à la
fois, et `read_content(limit?)` collecte tout le contenu dans une limite donnée. Le contenu d’une réponse que vous
construisez est `nil`, une chaîne, ou une fonction qui écrit, ce qui fait d’une réponse un flux. `http` manipule des
octets et ne sérialise jamais une réponse : le constructeur `Response` refuse une table, qui relève de la couche
au-dessus (le noyau et ses schémas). Le client fait exception : le contenu d’une requête de client peut être une table,
que le client encode en JSON.

## 5. La vie d’une connexion

```mermaid
sequenceDiagram
    participant C as client
    participant S as serveur
    C->>S: connect
    Note over S: accept : un calcul par connexion
    C->>S: requête 1
    Note over S: une portée, une coroutine exécute l’action
    S->>C: réponse 1
    C->>S: requête 2 (même connexion)
    S->>C: réponse 2
    Note over S: idle_timeout, Connection: close, erreur ou shutdown
    S->>C: close
```

Le serveur construit chaque couche du travail sur une [portée](../../reference/glossary.md#concurrency), la région qui
possède les calculs démarrés avec `fork` en son sein :

1. `serve` exécute une boucle d’acceptation dans une portée. Chaque connexion acceptée est un calcul de cette portée, de
   sorte qu’un client lent ne retarde personne.
2. Avec TLS, la poignée de main s’exécute dans le calcul propre de la connexion, jamais dans la boucle d’acceptation.
3. La connexion lit le flux par morceaux d’au plus 16 Kio et alimente un analyseur incrémental (llhttp, choisi dans
   l’ADR 0019). Elle reçoit des événements : une tête, des données, la fin d’un message.
4. Chaque requête reçoit sa propre portée et une [coroutine](../../reference/glossary.md#concurrency) qui exécute
   l’action. Annuler la portée annule l’action et ce qu’elle a démarré avec `fork`.
5. Le serveur écrit la réponse, purge le contenu que l’action a laissé non lu, et passe à la requête suivante. Les
   connexions persistantes sont la valeur par défaut de HTTP/1.1.
6. La connexion prend fin sur `Connection: close`, une erreur, un délai ou un arrêt.

Une connexion sert ses requêtes une par une : la concurrence vient des connexions, pas des requêtes à l’intérieur de
l’une d’elles. Le serveur ne lit les octets suivants qu’après avoir répondu à toutes les requêtes déjà analysées. C’est
encore de la [contre-pression](../../reference/glossary.md#concurrency) : un client qui envoie en pipeline plus vite que
l’action ne travaille attend dans les tampons du noyau, pas dans la mémoire du serveur.

### Les erreurs ne fuient jamais

Une erreur devient des détails de problème ([RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)), avec un texte fixe
choisi d’après la classe de l’échec. Un échec d’action, un échec réseau et un échec d’analyse ont chacun le leur. Le
texte de l’erreur réelle, une adresse ou un numéro d’erreur n’atteint jamais le client ; l’application le reçoit par
`on_error`. C’est une règle de sécurité : un message d’erreur est une donnée sur votre serveur.

### Arrêt en douceur

`shutdown(grace_timeout)` cesse d’accepter. Il ferme les connexions qui attendent une prochaine requête, et laisse
chaque requête en cours se terminer, avec `Connection: close`. Ce n’est que lorsque la [période de
grâce](../../reference/glossary.md#http) expire que les requêtes restantes sont annulées. Rien n’est coupé au milieu
d’une réponse, sauf si elle est en retard. Une connexion neuve, qui n’a pas encore reçu un seul octet de sa première
requête, n’est pas fermée aussitôt : elle dispose d’une seconde, ou de la période de grâce si elle est plus courte, pour
commencer sa requête, qui est alors servie avec `Connection: close`.

## 6. Le pool de connexions du client

Ouvrir une connexion coûte un aller-retour, et une poignée de main TLS coûte davantage. Aussi un client garde-t-il des
connexions inactives par [origine](../../reference/glossary.md#http) : le schéma, l’hôte et le port d’une URL. Le pool
suit quelques règles qui rendent la réutilisation sûre :

- Une connexion inactive expire après 30 secondes, avant les 75 du serveur, de sorte que c’est le client qui ferme.
- Une connexion qui a du contenu non lu, ou des octets restants après une réponse, n’est jamais rendue au pool.
- Une requête annulée ou en échec abandonne sa connexion, car son état est inconnu.
- Une connexion réutilisée peut se révéler morte avant qu’aucun octet de la réponse ne soit arrivé. La requête est alors
  retentée une fois, sur une nouvelle connexion, quand sa méthode est idempotente et que son contenu peut être renvoyé
  (aucun, ou une chaîne). Un POST n’est jamais répété : le serveur l’a peut-être traité.

## 7. Pourquoi ces limites

Chaque limite existe parce qu’une ressource non bornée est une attaque. Un serveur qui accepte une tête de n’importe
quelle taille, ou qui attend indéfiniment un octet, peut être retenu par un seul client à la connexion lente. Le serveur
borne chaque étape séparément, parce que les attaques diffèrent. Le script ci-dessous lance un serveur avec de petites
limites et lui envoie quatre mauvaises requêtes ; le serveur répond à chacune par un code d’état et ferme :

<!-- example: examples/bookshelf-network/tour/wire_refusals.lua -->
```lua
-- What the server refuses, and the status it answers, for a head that never
-- ends, content over the limit, two lengths and a target of 9000 bytes. Run it
-- from the project directory: `hecate run tour/wire_refusals.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

local function action(request)
  return http.Response(200, { content = request:read_content() })
end

reactor.run(function()
  -- Small limits, so that each refusal comes quickly.
  local server = http.Server(action, { port = 0, head_timeout = 0.3, max_content = 16 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local port = listener:local_address().port

  local requests = {
    -- The head stops before its empty line: the client has gone quiet.
    "GET / HTTP/1.1\r\nHost: localhost\r\n",
    -- 17 bytes of content, the limit is 16.
    "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 17\r\n\r\n" .. ("x"):rep(17),
    -- Two ways to say where the content ends: a request smuggler's tool.
    "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4\r\n"
      .. "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
    -- A target longer than the parser accepts.
    "GET /" .. ("a"):rep(9000) .. " HTTP/1.1\r\nHost: localhost\r\n\r\n",
  }
  for _, request in ipairs(requests) do
    print(wire.status(wire.converse(port, request)))
    -- Prints: 408 Request Timeout
    -- 413 Content Too Large
    -- 400 Bad Request
    -- 414 URI Too Long
  end

  server:shutdown()
  reactor.join(serving)
end)
```

Remarquez que le serveur n’a exécuté l’action pour aucune d’elles, et que chaque refus est un code d’état distinct :
`408` pour le client silencieux, `413` pour le contenu au-delà de la limite, `400` pour deux longueurs à la fois, `414`
pour une cible de 9000 octets. Voici contre quoi chaque réglage protège :

- **La tête** : `head_timeout` est une échéance sur toute la tête, comptée depuis son premier octet, en plus des limites
  de l’analyseur. Il arrête un client qui envoie un octet par intervalle (l’attaque s’appelle slowloris).
- **L’attente entre deux requêtes** : `idle_timeout` ferme les connexions inactives qui retiennent des descripteurs.
- **Le contenu** : `max_content`, `content_timeout` et `request_timeout` arrêtent un corps énorme et un corps qui
  arrive au compte-gouttes.
- **La réponse** : `write_timeout` arrête un lecteur qui ne lit jamais.
- **Le contenu non lu** : `drain_timeout` arrête un client qui garde une connexion occupée après la réponse.
- **La poignée de main** : `handshake_timeout`, `max_handshakes` et `max_handshake_bytes` arrêtent un client qui fait
  traîner la poignée de main TLS.

Deux choix méritent un mot. Le premier est le genre de borne sur la tête et sur le contenu. `head_timeout` est une
échéance sur toute la tête ; `content_timeout` est un délai entre deux lectures. Une tête est petite, donc un budget de
temps pour sa totalité est équitable, et c’est la défense contre un client qui envoie un octet à la fois. Le contenu peut
être volumineux et lent en toute légitimité, donc seul un blocage le coupe. `request_timeout` plafonne le temps total,
de sorte qu’un client qui envoie un octet par lecture finit quand même par être arrêté.

Le second est `max_connections`, qui n’a pas de limite par défaut. Un bon nombre dépend de la limite de descripteurs du
processus, que fixe le déploiement, et de la présence éventuelle d’un mandataire qui plafonne les connexions en amont.
Plutôt que de deviner, le serveur reste borné par la limite de descripteurs, `idle_timeout` et `head_timeout`, et le
guide dit de la régler. Quand la boucle d’acceptation rencontre l’épuisement des descripteurs (`EMFILE`, `ENFILE`) ou
tout autre échec d’acceptation, les connexions en service continuent d’être servies. La boucle ralentit de 50 ms à 1 s et
reprend d’elle-même, et signale la rafale une seule fois.

### Pourquoi ces valeurs par défaut

Les valeurs suivent ce que choisissent les serveurs courants (nginx, Apache, Node, Go) :

- `max_content` vaut 1 Mio. Une action qui a besoin de plus le demande, de sorte qu’aucun point d’accès n’accepte des
  envois de fichiers par accident.
- `head_timeout` et `content_timeout` valent 60 secondes, et `request_timeout` 300.
- `idle_timeout` vaut 75 secondes, la valeur de nginx. Un mandataire placé devant hecate devrait en employer une plus
  courte.
- `backlog` vaut 128, et le port 8080.
- Les limites de l’analyseur sont 8 Kio pour une cible et un champ, 100 champs et 64 Kio pour une tête.
- L’hôte par défaut est `127.0.0.1`. Exposer le serveur est un acte explicite.

Une valeur par défaut est une affirmation sur le cas typique. Les valeurs sont sûres, pas optimisées : mesurez votre
propre charge avant d’en augmenter une.

> [!NOTE] Pour en savoir plus : régler les limites
> [Régler les limites, les délais et TLS du serveur HTTP](../ship-it/http-limits-timeouts-and-tls.md) montre comment
> régler chaque option, dans le code et dans la configuration, et quelles valeurs vérifier avant de passer en production.

## 8. Rigueur

L’analyseur accepte HTTP/1.0 et HTTP/1.1 et rien d’autre. Il refuse ce que la RFC 9112 qualifie de dangereux quand deux
lecteurs pourraient être en désaccord sur l’endroit où finit un message : un `Content-Length` accompagné de
`Transfer-Encoding` (le troisième refus du script), plusieurs valeurs de `Content-Length`, et une ligne de requête sans
version. Ce sont les bases de la dissimulation de requêtes. Là où llhttp est plus strict que la RFC, hecate garde le
comportement le plus strict. Les formulaires suivent le même principe : une séquence de pourcentage malformée est
refusée au lieu d’être devinée. Le champ `Host` doit être un seul hôte et port valides, et une cible de forme absolue
n’est acceptée que si son autorité est égale à `Host`.

## 9. Ce que le serveur et le client ne font pas

- Pas de délai par requête pour les actions : une action qui ne rend jamais la main retient sa connexion.
- Un client qui se déconnecte pendant que son action s’exécute n’est pas détecté avant la prochaine écriture.
- Pas de limite du nombre de requêtes par connexion.
- `Transfer-Encoding: gzip, chunked` est lu comme chunked et n’est pas décompressé.
- Le client n’a ni prise en charge d’un mandataire, ni compression, ni magasin de cookies (*cookie jar*), ni crochet pour filtrer les
  adresses.
- Pas de HTTP/2.

## Pour aller plus loin

- [Le modèle de transport](transport-model.md) : ce qui se construit sous cette page : flux, contre-pression et
  annulation.
- [Servir du HTTP](../handle-real-traffic/serve-http.md) : exécuter un `http.Server` et ses actions dans une vraie
  application.
- [Régler les limites, les délais et TLS du serveur HTTP](../ship-it/http-limits-timeouts-and-tls.md) : mettre en œuvre
  les limites de la section 7 avant la production.
- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : les mêmes idées un niveau plus bas, avec un protocole
  qui est le vôtre.
- [TLS, confiance et sécurité](tls-trust-and-security.md) : ce qui change quand le flux sous HTTP est chiffré.
