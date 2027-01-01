---
description: Enrichir un livre de la bibliothèque avec les données d’un autre service grâce à hecate.http.Client - appeler une API JSON, réutiliser des connexions en pool, suivre ou refuser les redirections, borner chaque appel par un délai, et transformer chaque façon dont l’autre service peut échouer en une raison sur laquelle votre code peut agir.
order: 7
source_hash: f3a3109a7287a0be
---

# Utiliser le client HTTP

*La bibliothèque veut montrer ce qu’un autre service sait d’un livre. Comment l’appeler, et que faire quand il est lent, déplacé ou en panne ?*

La bibliothèque connaît un titre, un auteur et un ISBN. Un service de recherche en sait plus : le nombre de pages, l’éditeur, les sujets. La bibliothèque va l’appeler et ajouter sa réponse à `GET /books/{id}/details`. L’appel est facile à écrire et facile à rater, car un autre service échappe à votre contrôle : il peut être lent, il peut déménager, il peut répondre n’importe quoi, il peut avoir disparu. Quoi qu’il fasse, **son échec est désormais le vôtre**, sauf décision contraire de votre part. Cette page montre le client, puis chaque façon dont l’appel échoue et ce que la bibliothèque en fait. Le code est le projet
`examples/bookshelf-traffic`.

Exécutez les appels dans `reactor.run`. Chaque appel *suspend* la [coroutine](../../reference/glossary.md#concurrency) (*coroutine*) en cours, l’unité d’exécution de Lua, pendant qu’il attend le réseau : le réacteur exécute entre-temps d’autres coroutines. Comme le serveur, le client a besoin du module natif llhttp
(`lua tools/run.lua build-native http`).

## Appeler une API JSON

Cinq lignes font tout le travail : créer le client, faire un get, décoder, utiliser. Face à une vraie API, seule l’URL change, par exemple
`client:get("https://api.example.org/users/42")`. L’exemple s’exécute face à un serveur local pour pouvoir être testé.

<!-- example: packages/http/examples/hecate.http.Client.json.lua -->
```lua
-- Call a JSON API and decode the answer. The API is a local server here;
-- with a real one only the URL changes.
local reactor = require("hecate.reactor")
local json = require("hecate.json")
local http = require("hecate.http")

local function action(request)
  -- http never serialises: the action encodes the table and names its
  -- media type
  return http.Response(200, {
    content = json.encode({ id = 42, name = "Ada" }),
    fields = http.Fields({ { "Content-Type", "application/json" } }),
  })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local client <close> = http.Client()
  local response = client:get("http://127.0.0.1:" .. listener:local_address().port .. "/users/42")
  local user = response:read_json()
  print(response.status .. " " .. user.name)
  -- Prints: 200 Ada
  server:shutdown()
  reactor.join(serving)
end)
```

`response:read_json(limit?)` lit le contenu, borné comme `read_content`, et le décode. Un contenu qui n’est pas du JSON lève une `core.ProtocolError` dont `context.reason` vaut `invalid_json` ; le message ne contient jamais le contenu.
`response:media_type()` renvoie le `Content-Type` analysé, ou `nil` quand il est absent ou malformé : vérifiez-le avant de décoder si vous ne faites pas confiance à l’autre côté.

## Ce qui peut mal tourner

Entre votre code et l’autre service se trouvent un réseau et un pool de connexions. Un appel a plus d’une issue.

```mermaid
flowchart TD
    C["lookup(isbn)"] --> P["client<br/>pool de connexions"]
    P --> S["autre service"]
    S -->|"200 + JSON"| OK["détails"]
    S -->|"404"| U["inconnu"]
    S -->|"301"| P
    S -->|"500"| V["indisponible"]
    S -->|"trop lent"| T["délai dépassé"]
    S -->|"n'importe quoi"| G["mauvaise réponse"]
    P -->|"pas de connexion"| N["injoignable"]
```

La classe ci-dessous est la réponse de la bibliothèque à ce diagramme. Elle donne un nom à chaque issue, pour que la route qui l’utilise n’ait rien à savoir de HTTP.

<!-- example: examples/bookshelf-traffic/src/bookshelf/enrichment.lua -->
```lua
-- Asks another service what it knows about an ISBN. The call can fail in
-- five ways, and each one becomes a reason the caller can act on.
local core = require("hecate.core")
local http = require("hecate.http")
local net = require("hecate.net")
local reactor = require("hecate.reactor")

--- What the other service knows about a book.
---@class traffic.Details
---@field pages? integer
---@field publisher? string
---@field subjects? string[]

--- Where the lookup service is, and how long a call may take.
---@class traffic.LookupSettings
---@field url string
---@field timeout number  seconds

--- The client of the ISBN lookup service.
---@class traffic.Enrichment
---@field client hecate.http.Client  shared, with its pool of connections
---@field settings traffic.LookupSettings
---@overload fun(client: hecate.http.Client, settings: traffic.LookupSettings)
---  : traffic.Enrichment
local Enrichment = core.class("Enrichment")

--- Creates the client of the service at `settings.url`; every call is bounded
--- by `settings.timeout` seconds.
---@param client hecate.http.Client
---@param settings traffic.LookupSettings
function Enrichment:init(client, settings)
  self.client = client
  self.settings = settings
end

--- Looks an ISBN up. Returns the details, or nil and a reason: `unknown` (the
--- service has no such book), `timeout` (too slow), `unavailable` (the service
--- answered with an error), `unreachable` (no connection) or `bad_answer` (a
--- reply that is not what the contract says).
---@async
---@param isbn string
---@return traffic.Details? details
---@return string? reason
function Enrichment:lookup(isbn)
  local ok, response = pcall(self.client.get, self.client, self.settings.url .. "/isbn/" .. isbn, {
    request_timeout = self.settings.timeout,
    max_content = 64 * 1024,
  })
  if not ok then
    local failure = response
    if core.is_instance_of(failure, core.DeadlineExceededError) then return nil, "timeout" end
    if core.is_instance_of(failure, reactor.TransportError)
      or core.is_instance_of(failure, net.EndOfStreamError) then
      return nil, "unreachable"
    end
    if core.is_instance_of(failure, core.ProtocolError) or core.is_instance_of(failure, http.ParseError) then
      return nil, "bad_answer"
    end
    error(failure, 0)
  end
  -- Give the connection back to the pool whatever happens next.
  local result <close> = response
  if result.status == 404 then return nil, "unknown" end
  if not result:is_successful() then return nil, "unavailable" end
  local read, details = pcall(result.read_json, result)
  if not read then
    if core.is_instance_of(details, core.DeadlineExceededError) then return nil, "timeout" end
    return nil, "bad_answer"
  end
  if type(details) ~= "table" then return nil, "bad_answer" end
  return details, nil
end

return core.finalise(Enrichment)
```

Remarquez les choix.

- **Un seul client pour tout le programme.** `Enrichment` reçoit le client, il ne le crée pas. Le client possède un pool de
  connexions, et le pool n’aide que si le même client sert tous les appels.
- **Chaque appel a un délai.** `request_timeout` borne l’échange entier, pour qu’un service qui se fige ne puisse pas retenir votre
  requête pendant les cinq minutes par défaut.
- **Une borne de taille.** `max_content = 64 KiB` : la réponse d’une recherche est petite, et un service hostile ou défaillant ne doit pas vous
  faire lire un gigaoctet.
- **Les erreurs par classe.** Une échéance est `timeout`. Une connexion qui a échoué est `unreachable`. Une réponse qui viole le protocole
  est `bad_answer`. Tout le reste est un bogue, et est relevé de nouveau.
- **La réponse est fermée.** `local result <close> = response` rend la connexion au pool quoi qu’il arrive
  ensuite.
- **Un `404` n’est pas une erreur.** Un appel rend la main quand la tête de la réponse est arrivée. Un `404` ou un `500` est un retour normal :
  vous lisez `response.status` ou appelez `response:is_successful()`. Seul un échec de l’échange lève une erreur.

## La voir fonctionner, et la voir échouer

Le script `tour/client.lua` démarre un faux service de recherche sur un port local, `bookshelf.fake_lookup`, dont la réponse dépend de l’ISBN demandé. Le fake remplace le vrai, dans les visites guidées et les tests, et c’est une bonne habitude pour les vôtres. Lancez le script avec `hecate run tour/client.lua`.

<!-- example: examples/bookshelf-traffic/tour/client.lua -->
```lua
-- The bookshelf asks another service about an ISBN: what comes back, what
-- the pool does, and each way the call can fail. The other service is a fake
-- on a local port. Run it from the project directory:
-- `hecate run tour/client.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local Enrichment = require("bookshelf.enrichment")
local fake_lookup = require("bookshelf.fake_lookup")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local fake = fake_lookup.start()
  -- One client for the whole program: it owns the pool of connections.
  local client <close> = http.Client({ request_timeout = 10 })
  local enrichment = Enrichment(client, { url = fake.url, timeout = 0.3 })

  -- The happy path: the service knows the book.
  local found = enrichment:lookup(fake_lookup.DUNE)
  print(pretty(found))
  -- Prints: {
  --   "pages": 412,
  --   "publisher": "Chilton Books",
  --   "subjects": [
  --     "science fiction",
  --     "ecology"
  --   ]
  -- }
  print(fake.requests[#fake.requests])
  -- Prints: GET /isbn/9780441172719

  -- A second call reuses the connection of the first one.
  enrichment:lookup(fake_lookup.DUNE)
  local stats = client:pool_stats()
  print(stats.origins, stats.idle)
  -- Prints: 1	1

  -- A redirect is followed: the service moved Emma, and the client went on.
  local emma = enrichment:lookup(fake_lookup.EMMA)
  print(emma.publisher, #fake.requests)
  -- Prints: John Murray	4
  print(table.concat(fake.requests, "\n"))
  -- Prints: GET /isbn/9780441172719
  -- GET /isbn/9780441172719
  -- GET /isbn/9780141439587
  -- GET /catalogue/9780141439587

  -- The same request, told not to follow: the redirect itself comes back.
  local url = fake.url .. "/isbn/" .. fake_lookup.EMMA
  local moved = client:get(url, { redirects = false })
  print(moved.status, moved.fields:get("Location"))
  -- Prints: 301	/catalogue/9780141439587

  -- Each failure becomes a reason the caller can act on.
  local cases = {
    { "no such book", "9780000000009" },
    { "too slow", fake_lookup.SLOW },
    { "server error", fake_lookup.BROKEN },
    { "not JSON", fake_lookup.GARBLED },
    { "redirect loop", fake_lookup.LOOP },
  }
  for _, case in ipairs(cases) do
    local details, reason = enrichment:lookup(case[2])
    print(case[1], details, reason)
    -- Prints: no such book	nil	unknown
    -- too slow	nil	timeout
    -- server error	nil	unavailable
    -- not JSON	nil	bad_answer
    -- redirect loop	nil	bad_answer
  end

  -- And when nothing listens any more.
  fake.stop()
  local details, reason = enrichment:lookup(fake_lookup.DUNE)
  print("nothing listens", details, reason)
  -- Prints: nothing listens	nil	unreachable
end)
```

Lisez les affichages dans l’ordre.

**La réponse.** Le premier affichage est le corps décodé : pages, éditeur et sujets de Dune. Le second est la requête que le fake a vue : un seul `GET /isbn/…`.

**Le pool.** Après un second appel, le pool contient une connexion pour une origine (`1  1`) : les deux appels ont partagé une connexion au lieu d’en ouvrir deux. C’est tout l’intérêt de garder un seul client. Le pool est expliqué plus bas.

**La redirection.** Le service a déplacé Emma. L’affichage montre l’éditeur, et le journal du fake montre pourquoi le compte est de quatre requêtes : l’appel pour Dune deux fois, puis l’adresse d’Emma, qui a répondu `301`, puis la nouvelle. Le client a suivi la redirection pour vous. Avec `redirects = false`, la même requête renvoie le `301` lui-même, avec son `Location`.

**Les échecs.** Chacun a une cause différente et une réaction différente :

- `unknown` : le service a répondu `404`. Le livre est chez nous, mais ils n’en ont aucune trace. Ce n’est pas une erreur du
  service ; la route des détails répond `200` sans les données supplémentaires.
- `timeout` : le service a pris plus que les 0,3 seconde que nous avons accordées. La route répond `504 Gateway Timeout`.
- `unavailable` : le service a répondu `500`. La route répond `502 Bad Gateway`.
- `bad_answer` : le service a répondu `200` avec une page HTML (une page de maintenance), et une redirection qui pointe vers elle-même a été
  détectée comme une boucle (`redirect_loop`) et refusée. La route répond `502`.
- `unreachable` : plus rien n’écoute sur le port. Même réponse.

Pourquoi des statuts différents ? Un client de la bibliothèque doit pouvoir distinguer « le livre n’existe pas » de « un service dont nous dépendons
passe une mauvaise journée, réessayez plus tard ». Le module de routes des détails fait cette correspondance, avec les classes de problèmes que vous avez rencontrées dans
[Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md).

## Envoyer des requêtes

`http.Client(options?)` crée un client avec son propre pool. Fermez-le avec `<close>` quand vous avez fini. Chaque méthode a la sienne : `client:get(url, options?)` (aussi `head`, `delete`, `options`), `client:post(url, content?, options?)` (aussi
`put`, `patch`), et `client:request(method, url, options?)` pour toute autre.

L’URL doit être absolue, `http` ou `https`, et sans informations d’utilisateur. Toute autre forme lève une `ArgumentError` qui dit pourquoi,
par exemple `invalid URL: userinfo in a URL is refused (RFC 9110 section 4.2.4)`. Le client envoie le champ `Host` d’après
l’URL et pose lui-même `Content-Length` ou `Transfer-Encoding`.

Le contenu d’une requête est une chaîne (envoyée avec `Content-Length`), une table (envoyée en JSON avec
`Content-Type: application/json`), ou une fonction `content(write)` (diffusée avec le codage par morceaux, et jamais
rejouée).

```lua
local response = client:put(base .. "/items/7", { name = "pencil" }, {
  fields = { Authorization = "Bearer " .. token },
  request_timeout = 5,
})
```

Les options d’une requête sont `fields` (une table ou un objet `Fields`), `content`, `form` et `multipart` (qui s’excluent
mutuellement), `redirects`, `cross_origin_redirects` et `expect_continue`, `request_timeout`, `head_timeout` et
`content_timeout`, ainsi que `max_content` et `max_redirects`. Toute autre clé lève une `ArgumentError`, qui suggère le
nom valide le plus proche quand il y en a un. `strip_on_redirect` et les autres options appartiennent au client (voir
[`ClientOptions`](../../reference/http/ClientOptions.md)). Les formulaires sont dans
[Traiter les formulaires et le multipart](handle-forms-and-multipart.md).

## Lire la réponse, et rendre la connexion

Un appel rend la main quand la [tête](../../reference/glossary.md#http) (*head*) de la réponse est arrivée : sa ligne de statut et ses champs. Le contenu est lu paresseusement. `response:read_content(limit?)` renvoie tout le contenu (il n’y a pas de borne par défaut, et le contenu entier est tenu en mémoire : posez
`max_content` sur le client ou sur une requête pour le borner ; au-delà, `http.ContentError` avec
`context.reason = "too_large"`).
`response:stream_content()` renvoie un `ContentStream` et rien n’est mis en tampon au-delà d’une lecture : utilisez-le pour une grosse réponse, comme le montre
[Diffuser du contenu HTTP](stream-http-content.md).

Une réponse dont le contenu n’est pas lu retient sa connexion, et sa place dans le pool : un
[bail](../../reference/glossary.md#http) (*lease*), le droit d’utiliser une connexion pour un échange. Elle garde le bail jusqu’à ce que le
contenu soit lu jusqu’au bout, ou jusqu’à l’appel de `response:close()`, qui abandonne la connexion. Déclarez la réponse avec
`<close>` quand vous la diffusez, comme le fait `Enrichment`. Les réponses à HEAD, 204, 304 et au contenu de longueur nulle rendent leur
connexion aussitôt.

## Le pool

Le client garde des connexions par [origine](../../reference/glossary.md#http) (*origin*) : le schéma, l’hôte et le port d’une URL. Ouvrir une
connexion coûte un aller-retour (et une poignée de main pour HTTPS), donc en réutiliser une est bien plus rapide. HTTP/1.1 appelle cela une
[connexion persistante](../../reference/glossary.md#http) (*persistent connection*).

- `max_connections_per_origin`, 8 : connexions vers une origine, utilisées ou inactives. La requête suivante attend.
- `max_idle_connections`, 64 : connexions inactives au total.
- `idle_timeout`, 30 s : la durée de vie d’une connexion inactive. Elle est plus courte que les 75 secondes du serveur, si bien que le client
  ferme en premier.

Une connexion réutilisée peut se révéler morte avant qu’aucun octet de la réponse soit arrivé. La requête est alors rejouée une fois, sur une
nouvelle connexion. Cela ne vaut que pour les méthodes idempotentes avec un contenu rejouable : un `POST` n’est jamais répété.
`client:pool_stats()` rapporte `idle` et `origins`, comme l’a fait le script. `client:close()` ferme les connexions inactives et
refuse les requêtes suivantes : une requête sur un client fermé lève `core.StateError`.

## Redirections

Le client suit 301, 302, 303, 307 et 308 quand elles portent un `Location`, jusqu’à 10 fois (`max_redirects`). Passez
`redirects = false` pour recevoir la réponse de redirection elle-même.

- 301 et 302 transforment un `POST` en `GET`. 303 transforme tout sauf `GET` et `HEAD` en `GET`.
- `Authorization`, `Cookie`, `Proxy-Authorization`, `X-Api-Key` et `X-Auth-Token` sont retirés quand l’origine change, afin qu’
  une redirection ne puisse pas porter vos identifiants à quelqu’un d’autre. Ajoutez d’autres noms avec `strip_on_redirect`.
- Un 307 ou 308 qui enverrait le contenu vers une autre origine n’est pas suivi : la réponse est renvoyée. Posez
  `cross_origin_redirects = true` pour le suivre.
- Une redirection de https vers http est refusée, sauf si vous posez `allow_downgrade = true`.

Une redirection qui échoue lève une `ProtocolError`, et son `context.reason` dit pourquoi : `redirect_loop`, `too_many_redirects`,
`downgrade` ou `bad_location`. La boucle du script était un `redirect_loop`.

## Délais

Un [délai](../../reference/glossary.md#concurrency) (*timeout*), une durée relative en secondes, borne une partie de l’échange.

- `connect_timeout`, 30 s : la connexion et la poignée de main TLS.
- `head_timeout`, 30 s : de la fin de la requête à la fin de la tête de réponse.
- `content_timeout`, 60 s : l’attente entre deux lectures de contenu.
- `write_timeout`, 60 s : une écriture vers le serveur.
- `request_timeout`, 300 s : la requête entière, redirections et contenu compris.

Un contenu de réponse qui reste bloqué plus longtemps que `content_timeout` lève `http.ContentError` avec `context.reason = "timeout"`.
Les autres délais lèvent `core.DeadlineExceededError`, `request_timeout` compris quand il expire pendant le contenu.
`request_timeout` peut être réglé pour une seule requête, comme le fait `Enrichment` ; un téléchargement en flux qui dure légitimement plus de
cinq minutes demande une valeur plus grande. Une requête annulée ou qui échoue abandonne sa connexion.

## Gérer les échecs

Les erreurs sont des objets d’erreur du noyau (`core`). Voici ceux que vous attraperez :

- `reactor.TransportError` : la connexion a échoué. Son message et `context.attempts` peuvent lister les adresses vers lesquelles un nom
  s’est résolu. Ne les transmettez pas à un [pair](../../reference/glossary.md#concurrency) (*peer*).
- `core.DeadlineExceededError` : un délai a expiré (tous sauf `content_timeout`).
- `net.EndOfStreamError` : le serveur a fermé avant ou pendant la réponse.
- `net.TlsError` : la poignée de main ou la vérification TLS a échoué.
- `http.ParseError` : la réponse est malformée, ou dépasse une limite de `parser`.
- `http.ContentError` : le contenu dépasse `max_content` (`too_large`), ou est resté bloqué plus longtemps que `content_timeout`
  (`timeout`).
- `core.ProtocolError` : un problème de redirection, ou une réponse refusée (101 et les mises à niveau sont refusés).

La `ContentError` du client ne porte aucun `context.status` : un statut, c’est au serveur de le donner. Si elle s’échappe d’une action,
le serveur y répond par un `500`, ce qui explique pourquoi `Enrichment` attrape ce qu’il peut et le transforme en raison.

> [!WARNING] Le client ne filtre pas les adresses par défaut
> Un programme qui récupère des URL choisies par quelqu’un d’autre (webhooks, aperçus de liens) doit refuser les adresses privées, de boucle locale et
> de lien local, et une redirection peut y mener. Passez `check_address` (ci-dessous) pour le faire.

## Refuser les adresses internes

Un service qui récupère une URL choisie par ses utilisateurs peut être piégé pour appeler votre propre réseau (SSRF) : un nom
qui se résout en `127.0.0.1`, une adresse de métadonnées du nuage, ou une redirection vers l’une d’elles. Donnez au client
`check_address`, une fonction appelée avec chaque adresse IP résolue avant que le client ne se connecte à cette adresse.
Renvoyez `true` pour l’autoriser ; toute autre valeur écarte l’adresse ; quand il n’en reste aucune, la requête échoue avec une `TransportError` dont
`context.reason` vaut `check_address`.

```lua
local client = http.Client({
  -- Votre politique : boucle locale, privées, lien local.
  check_address = function(ip) return not is_internal(ip) end,
})
```

La vérification a lieu à chaque nouvelle connexion, redirections comprises, et la connexion est faite vers l’adresse qui a été
vérifiée : un nom qui change de réponse ensuite n’y gagne rien. Une connexion du pool est réutilisée sans nouvel appel. Hecate
ne fournit pas de liste de plages internes : la politique vous appartient. Pensez aux formes IPv6 mappées sur IPv4 comme
`::ffff:127.0.0.1`, et à `0.0.0.0` et `::`, qui atteignent la machine locale sur plusieurs systèmes. Seul `true` autorise une adresse ; toute autre valeur la refuse, et une erreur qu’elle lève fait échouer la requête.

## HTTPS, et ce qui n’existe pas encore

Pour https, le client fait confiance au magasin du système, et on ne peut pas lui dire de sauter la vérification. Les options TLS du client sont dans
[Fixer les limites, les délais et TLS](../ship-it/http-limits-timeouts-and-tls.md). Non disponibles : les proxys HTTP, la compression, un
stockage de cookies, HTTP/2, `Retry-After` et vos propres nouvelles tentatives. Seule une requête sur une connexion du pool qui est morte est répétée une fois.

## Aller plus loin

- [Utiliser le conteneur](use-the-container.md) : la question suivante. `Enrichment` a besoin d’un client, d’une URL et d’un délai : qui
  les construit, une seule fois, et ferme le pool quand l’application s’arrête ?
- [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) : borner une requête entière qui
  fait plusieurs appels, et non un seul.
- [Diffuser du contenu HTTP](stream-http-content.md) : lire une grosse réponse morceau par morceau.
- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) : envoyer un formulaire ou un fichier à un autre service.
- [Fixer les limites, les délais et TLS](../ship-it/http-limits-timeouts-and-tls.md) : les mêmes délais, côté serveur, et
  les options TLS.
- [Tester une application](../start/test-an-application.md) : remplacer le service par un fake dans un test.
