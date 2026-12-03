---
description: Ouvrir des connexions TLS avec le magasin de confiance du système ou une autorité privée, servir le worker de l’étagère en TLS avec l’acceptation en deux temps, négocier un protocole avec ALPN, exiger des certificats de client, fermer proprement et lire les erreurs TLS.
order: 6
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Client et serveur TLS

*Comment chiffrer une connexion à moi : me connecter à un serveur TLS, servir en TLS, et savoir ce que signifie un échec ?*

[Se connecter et servir en TCP](connect-and-serve-over-tcp.md) a construit le worker de l’étagère sur du TCP simple.
Quiconque se trouve sur le chemin peut lire cette conversation. Cette page place TLS en dessous, avec le même worker et
le même protocole.

> [!NOTE] Pour en savoir plus : ce que promet TLS
> TLS chiffre le flux, détecte les modifications, et permet au client de vérifier que le serveur détient un certificat
> pour le nom qu’il a demandé, signé par une autorité à laquelle il fait confiance. [TLS, confiance et
> sécurité](tls-trust-and-security.md) explique la poignée de main, la chaîne de certificats, le magasin de confiance et
> chaque protection, et pourquoi aucune ne peut être désactivée.

TLS est fourni par [rustls](https://github.com/rustls/rustls) dans un module natif. Construisez-le une fois avec
`lua tools/run.lua build-native net`. Sans lui, `net.tls.available()` renvoie `false` et la raison, et chaque appel TLS
lève `TlsError` avec `context.reason` valant `"native_missing"`.

```mermaid
flowchart TD
    A["worker shelfnet<br/>FIND, OK, NONE"] --> B["TlsStream<br/>poignée de main, chiffrement"]
    B --> C["TcpStream"]
    C --> D["réseau"]
```

## 1. Se connecter à un serveur public

Sans option, `net.connect_tls` vérifie le certificat du serveur par rapport au magasin de confiance du système
d’exploitation. Un serveur public fonctionne tel quel :

```lua
local stream <close> = net.connect_tls("example.org", 443, { alpn = { "http/1.1" } })
```

L’hôte est aussi le nom du serveur. Il est envoyé comme SNI, et le certificat doit lui correspondre. Passez `server_name`
quand vous vous connectez à une adresse mais que le certificat nomme un hôte. Il n’existe aucune option pour sauter une
vérification : voir [ce qui ne peut pas être désactivé](tls-trust-and-security.md).

## 2. Faire confiance à une autorité privée

Un service privé, ou un test, a un certificat d’une autorité que le système ne connaît pas. `ca_pem` ajoute cette
autorité au magasin de confiance ; `system_roots = false` ne fait confiance qu’à elle. Le script ci-dessous démarre le
worker de l’étagère en TLS, se connecte avec l’autorité jetable des tests du dépôt, et demande un livre :

<!-- example: examples/bookshelf-network/tour/tls_lookup.lua -->
```lua
-- The bookshelf worker over TLS: the conversation of `tour/lookup.lua`,
-- encrypted. Repository only: it needs the native TLS module
-- (`lua tools/run.lua build-native net`) and the throwaway certificates of
-- `packages/net/tests/fixtures`: run it from a checkout of the repository.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")
local tls = require("shelfnet.tls")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local serving = reactor.fork(tls.serve, listener, { ["9780441172719"] = "Dune" }, "server.pem", "server.key")

  -- The client trusts the authority that signed the certificate of the server,
  -- and nothing else; both sides agree on the application protocol.
  local client <close> = net.connect_tls("localhost", listener:local_address().port, {
    family = "inet", ca_pem = tls.fixture("ca.pem"), system_roots = false, alpn = { "shelf-line" },
  })
  print(client:version(), client:alpn())
  -- Prints: TLSv1.3	shelf-line
  print(shelfnet.find(client:reader(), client:writer(), "9780441172719"))
  -- Prints: OK Dune

  -- A clean end: `close_notify` tells the worker that nothing was cut.
  client:shutdown()
  serving:cancel()
end)
```

Le premier affichage montre ce sur quoi la poignée de main s’est accordée : TLS 1.3, et le protocole applicatif
`shelf-line` que les deux côtés ont demandé (ALPN). Le second est la conversation du worker en clair, inchangée :
`shelfnet.find` prend un lecteur et un écrivain, et ne sait pas que les octets sont chiffrés. Le client termine par
`shutdown()`, qui envoie `close_notify` (voir [Fermer un flux TLS](#6-fermer-un-flux-tls)). `system_roots = false` exige
`ca_pem`.

### Réutiliser une configuration

Construire une configuration de client charge le magasin du système, ce qui est la partie coûteuse. Avec la confiance par
défaut (racines du système, ni `ca_pem` ni certificat de client), `connect_tls` construit cette configuration une fois
par liste ALPN et la réutilise. Avec toute autre option de confiance, il en construit une nouvelle à chaque appel. Pour
vous connecter de nombreuses fois avec de telles options, construisez-la une fois avec `net.tls.client_config(options)`
et passez-la comme `tls_config` :

```lua
local config = net.tls.client_config({ ca_pem = ca, system_roots = false })
local stream <close> = net.connect_tls(host, port, { tls_config = config })
```

`tls_config` ne peut pas être combiné avec `ca_pem`, `system_roots`, `cert_pem`, `key_pem` ou `alpn` : ceux-ci
appartiennent à la configuration.

## 3. Servir en TLS

Un serveur construit d’abord une configuration à partir de sa chaîne de certificats et de sa clé avec
`net.tls.server_config`, puis accepte les connexions en deux temps, volontairement : `listener:accept()` renvoie le flux
TCP, et `net.tls.accept(stream, config)` exécute la poignée de main de cette seule connexion et prend possession du flux
(si la poignée de main échoue, le flux est fermé). C’est le serveur du script ci-dessus :

<!-- example: examples/bookshelf-network/src/shelfnet/tls.lua -->
```lua
--- TLS helpers of the tour: throwaway certificates and a worker over TLS.
--- Repository only: the certificates are the test fixtures of `hecate.net`
--- and the native TLS module must be built
--- (`lua tools/run.lua build-native net`).
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local tls = {}

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."

--- The text of a throwaway certificate or key of the tests of `hecate.net`.
---@param name string
---@return string
function tls.fixture(name)
  local file = assert(io.open(here .. "/../../../../packages/net/tests/fixtures/" .. name, "rb"))
  local pem = file:read("a")
  file:close()
  return pem
end

--- Serves the lookup protocol over TLS with the given certificate and key,
--- one computation per connection: the handshake is bounded, and never runs
--- in the accept loop. Cancel its future to stop it.
---@param listener hecate.net.TcpListener
---@param catalogue shelfnet.Catalogue
---@param certificate string  the name of a fixture
---@param key string  the name of a fixture
function tls.serve(listener, catalogue, certificate, key)
  local config = net.tls.server_config({
    cert_pem = tls.fixture(certificate), key_pem = tls.fixture(key), alpn = { "shelf-line" },
  })
  while true do
    local connection = listener:accept()
    reactor.fork(function()
      local ok, peer = pcall(net.tls.accept, connection, config, { handshake_timeout = 5 })
      if not ok then return end
      shelfnet.serve_connection(peer, catalogue)
    end)
  end
end

return tls
```

Remarquez que la poignée de main s’exécute dans `reactor.fork`, un calcul par connexion, et qu’elle est bornée par
`handshake_timeout`.

> [!TIP] Démarrer la poignée de main avec `fork`
> N’exécutez jamais la poignée de main dans la boucle d’acceptation elle-même. Un client qui se connecte puis ne dit rien
> bloquerait tous les autres clients jusqu’à 60 secondes. Démarrez une coroutine par connexion avec `fork` et exécutez
> `tls.accept` à l’intérieur.

La poignée de main est de toute façon bornée : 60 secondes par défaut pour `tls.accept`, et 10 pour `connect_tls` et
`tls.connect`. À l’expiration, le flux est fermé et `DeadlineExceededError` est levée. Un serveur peut lire le nom qu’un
client a demandé avec `stream:requested_server_name()`, mais il n’en tire pas la sélection d’un certificat : il y a une
chaîne de certificats par configuration. `stream:alpn()` renvoie le protocole sur lequel les deux côtés se sont
accordés, ou `nil` si aucun n’a été proposé.

## 4. Exiger des certificats de client

Le TLS mutuel demande au client de prouver qui il est. Côté serveur, passez `client_ca_pem` : l’autorité qui a signé les
certificats des clients. Les clients ont alors besoin de `cert_pem` et `key_pem`. L’exemple démarre avec `fork` la
poignée de main de chaque connexion, la borne, et accueille le client :

<!-- example: packages/net/examples/hecate.net.tls.server_config.lua -->
```lua
-- A TLS server that requires client certificates (mutual TLS). `client_ca_pem`
-- names the authority that signed the client certificates. The accept loop
-- forks the handshake of each connection and bounds it with
-- `handshake_timeout`, so that one silent client cannot stall it. Needs the
-- native TLS module (`lua tools/run.lua build-native`).
local reactor = require("hecate.reactor")
local net = require("hecate.net")

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."
local function fixture(name)
  local file = assert(io.open(here .. "/../tests/fixtures/" .. name, "rb"))
  local pem = file:read("a")
  file:close()
  return pem
end

reactor.run(function()
  local config = net.tls.server_config({
    cert_pem = fixture("server.pem"), key_pem = fixture("server.key"), client_ca_pem = fixture("ca.pem"),
  })
  local listener <close> = net.listen("127.0.0.1", 0)
  local acceptor = reactor.fork(function()
    while true do
      local connection = listener:accept()
      reactor.fork(function()
        -- The handshake owns `connection`: it is closed if the handshake fails.
        local ok, peer = pcall(net.tls.accept, connection, config, { handshake_timeout = 5 })
        if not ok then return end
        local reader, writer = peer:reader(), peer:writer()
        writer:write("welcome " .. reader:read_line() .. "\n")
        writer:flush()
        peer:read() -- until the client's close_notify
        peer:close()
      end)
    end
  end)
  local client <close> = net.connect_tls("localhost", listener:local_address().port, {
    family = "inet", ca_pem = fixture("ca.pem"), system_roots = false,
    cert_pem = fixture("client.pem"), key_pem = fixture("client.key"),
  })
  local reader, writer = client:reader(), client:writer()
  writer:write("alice\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: welcome alice
  client:shutdown()
  acceptor:cancel()
end)
```

Le serveur n’a rien affiché ; le client a affiché l’accueil, donc la poignée de main a réussi dans les deux sens. Un
client sans certificat de cette autorité échoue à la poignée de main.

### Vérifier la révocation

Sans `client_crl_pem`, le serveur ne vérifie pas la révocation des certificats de clients. Pour rejeter un certificat
révoqué, passez une ou plusieurs listes de révocation de certificats (PEM) dans `client_crl_pem`, avec `client_ca_pem`.
Les limites : une autorité intermédiaire a besoin de sa propre liste dans la même chaîne PEM, faute de quoi les
certificats qu’elle a émis sont refusés (un état de révocation inconnu est refusé) ; l’expiration d’une liste n’est pas
imposée ; et les listes sont lues une seule fois, donc construisez une nouvelle configuration pour en charger une plus
récente.

## 5. Choisir le protocole avec ALPN

ALPN permet aux deux côtés de s’accorder sur un protocole applicatif pendant la poignée de main. Passez
`alpn = { "shelf-line" }` des deux côtés. Quand les listes n’ont rien en commun, la poignée de main échoue avec la raison
`alpn_mismatch` ; quand elle réussit, `stream:alpn()` indique le résultat à chaque côté, comme l’a montré le premier
affichage ci-dessus. HTTP sur TLS l’emploie pour choisir `http/1.1`.

## 6. Fermer un flux TLS

TLS se termine proprement avec une alerte `close_notify` ([RFC 8446](https://www.rfc-editor.org/rfc/rfc8446), section
6.1). `close()` ne suspend jamais, donc elle ne peut pas en envoyer une. Appelez d’abord `shutdown()`, puis laissez
`<close>` s’exécuter :

```lua
stream:shutdown() -- sends close_notify; suspends
```

Côté réception, `read` renvoie `nil` après le `close_notify` du pair. Quand le transport se termine sans lui, `read` lève
`TlsError` avec la raison `truncated`, parce que les données peuvent être incomplètes (les derniers cas du script de
[TLS, confiance et sécurité](tls-trust-and-security.md) le montrent).

## 7. Lire une erreur TLS

Une poignée de main ou une vérification qui échoue lève `TlsError`. `context.reason` nomme le genre d’échec quand il est
reconnu :

- `untrusted_issuer` : la chaîne de certificats ne se termine pas par une autorité de confiance.
- `name_mismatch` : le certificat n’est pas valide pour le nom du serveur.
- `expired` et `not_yet_valid` : le certificat est hors de sa période de validité.
- `revoked` : l’autorité a révoqué le certificat.
- `alpn_mismatch` : les deux côtés n’ont aucun protocole applicatif en commun.
- `truncated` : le transport s’est terminé sans `close_notify`, donc les données peuvent être incomplètes.
- `transport_ended` : le transport s’est terminé pendant la poignée de main.
- `stalled` : la session TLS n’a pas progressé.
- `native_missing` : le module TLS natif n’est pas construit.

Sous macOS et Windows, le vérificateur du système d’exploitation rapporte de nombreux échecs sous forme de texte
seulement. `context.reason` est alors absent, et le message porte la cause. Testez la raison avec une valeur de repli, et
non comme une liste exhaustive.

## 8. Connaître les différences de plateforme

- Sous macOS et Windows, le vérificateur du système peut contrôler la révocation par le réseau pendant la poignée de
  main. Cet appel bloque le réacteur jusqu’à son achèvement. Employez `system_roots = false` quand c’est inacceptable.
- macOS refuse un certificat de serveur valide plus de 398 jours, même quand son autorité a été ajoutée avec `ca_pem`.
  Employez des certificats plus courts, ou `system_roots = false`.
- Un magasin du système vide ou incomplet est une erreur. La poignée de main lève une `TlsError` qui explique la cause et
  le remède : installer les certificats du système (les images Docker de Hecate le font), ou passer `ca_pem`.

## Pour aller plus loin

- [TLS, confiance et sécurité](tls-trust-and-security.md) : pourquoi chaque vérification existe, avec les six échecs
  affichés un par un.
- [Régler les limites, les délais et TLS du serveur HTTP](../ship-it/http-limits-timeouts-and-tls.md) : servir du HTTPS
  avec `http.Server`, avec les mêmes limites de poignée de main.
- [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) : ce que laisse derrière elle une
  poignée de main annulée.
- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : le worker en clair qui est sous cette page.
- Référence : [`net.connect_tls`](../../reference/net/tls.md#connect_tls), [`tls.accept`](../../reference/net/tls.md#accept),
  [`tls.server_config`](../../reference/net/tls.md#server_config), [`TlsStream`](../../reference/net/TlsStream.md),
  [`TlsError`](../../reference/net/TlsError.md).
