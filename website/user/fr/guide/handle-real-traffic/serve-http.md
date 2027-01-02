---
description: Comprendre ce qu’est un serveur hecate - une fonction appelée à chaque requête - démarrer la bibliothèque sur une vraie socket, lire la requête, construire des réponses, poser des cookies, voir à quoi ressemble une erreur côté client, et arrêter le serveur sans perdre une requête en cours.
order: 2
source_hash: 8f84d5fe9b20a0b7
---

# Servir du HTTP

*Comment la bibliothèque devient-elle un serveur que de vrais clients peuvent appeler, et comment s’arrête-t-elle sans perdre une requête ?*

Jusqu’ici, la bibliothèque répondait aux requêtes d’un client de test, sans socket. Les vrais clients se connectent à un port et parlent HTTP. Cette page montre la couche qui s’en charge. Elle est petite : un seul objet, `http.Server`, et une seule idée, l’[action](../../reference/glossary.md#object-model-and-architecture) (*action*), la fonction qui sert une requête. Une fois cette idée acquise, le noyau, le routeur et votre propre code n’en sont que des variations. Le code est le projet `examples/bookshelf-traffic`.

## Un serveur est une fonction appelée à chaque requête

HTTP/1.1 est une conversation en texte. Un client ouvre une connexion, écrit une requête (une ligne de départ, des champs d’en-tête, éventuellement du contenu) et lit une réponse. Le travail du serveur est de lire les requêtes sur les connexions, d’appeler votre code et d’écrire la réponse qu’il renvoie.

`hecate.http` est cette couche, et rien de plus. Il n’a ni routage ni validation. Vous donnez au serveur **une seule action**, une fonction qui prend une `Request` et renvoie une `Response`, et il l’appelle pour chaque requête.

```mermaid
flowchart TD
    C["client<br/>ouvre une connexion"] --> S["http.Server<br/>lit une requête"]
    S --> A["votre action<br/>Request en entrée, Response en sortie"]
    A --> S
    S --> W["écrit la réponse<br/>garde la connexion"]
```

Le noyau s’inscrit dans la même image. `application:boot()` renvoie une action : une fonction de requête qui l’achemine, exécute les filtres, valide les entrées, appelle l’action de la route et sérialise le résultat. Un serveur au-dessus d’une application démarrée n’est que `http.Server(action)`. C’est pourquoi un client de test, qui appelle directement cette fonction, exerce le même code que la production.

Les appels qui attendent le réseau *suspendent* la [coroutine](../../reference/glossary.md#concurrency) (*coroutine*) en cours, l’unité d’exécution de Lua : la coroutine attend, et le réacteur exécute entre-temps d’autres coroutines. Le serveur exécute chaque action dans sa propre coroutine, si bien que votre action peut lire le contenu, appeler une base de données ou un autre service sans bloquer personne. Tout s’exécute dans `reactor.run`, qui démarre le réacteur.

> [!NOTE] Le module natif
> Le serveur, le client et l’analyseur ont besoin du module natif llhttp (`lua tools/run.lua build-native http`).
> `require("hecate.http")` fonctionne sans lui : le modèle de messages, les formulaires et les cookies sont là. `Server`, `Client` et
> `Parser` valent alors nil, et `http.available()` renvoie `false` et la raison.

## Le plus petit serveur

Quatre lignes servent `hello` sur `127.0.0.1:8080`. Lancez le fichier, puis interrogez-le depuis un autre terminal avec
`curl http://127.0.0.1:8080/`.

<!-- example: packages/http/examples/hecate.http.Server.hello.lua -->
```lua
-- The smallest server: it listens on 127.0.0.1:8080 and answers every
-- request with "hello".
local http, reactor = require("hecate.http"), require("hecate.reactor")
local function action() return http.Response(200, { content = "hello\n" }) end
reactor.run(function() http.Server(action, { port = 8080 }):serve() end)
-- Answers: hello
```

Au démarrage, le serveur journalise un enregistrement informatif, `http.Server: listening on 127.0.0.1:8080 (loopback only)`, sur le flux d’erreur standard par le journaliseur par défaut. Passez votre propre `logger` (un `hecate.log.Logger`) pour le remplacer.

`http.Server(action, options?)` ne fait que créer le serveur. `server:listen()` lie l’adresse et renvoie l’écouteur, et `server:serve(listener?)` accepte des connexions jusqu’à l’arrêt du serveur. `serve` seul fait les deux.

## Servir la bibliothèque

Voyons maintenant la bibliothèque. Le script `tour/serve.lua` démarre l’application, enveloppe son action dans une petite action à lui, démarre un serveur sur un port libre et l’appelle avec le client HTTP. Lancez-le avec `hecate run tour/serve.lua`.

<!-- example: examples/bookshelf-traffic/tour/serve.lua -->
```lua
-- Serves the bookshelf over a real socket: the booted application is an
-- action, a wrapper adds a cookie, and a shutdown waits for the request in
-- flight. Run it from the project directory: `hecate run tour/serve.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

reactor.run(function()
  -- `boot` decides everything that can be decided before the first request
  -- and returns the action of the application: a function of a request.
  local application = bookshelf.application({ signals = false })
  local serve = application:boot()

  -- An action wraps another one. This one remembers the last book a client
  -- looked at in a cookie, and answers two paths of its own.
  local function action(request)
    if request.path == "/last" then
      local last = request:cookies().last_book
      return http.Response(200, { content = "last book: " .. tostring(last) })
    elseif request.path == "/slow" then
      reactor.sleep(0.2)
      return http.Response(200, { content = "finished" })
    elseif request.path == "/boom" then
      error(core.Error("the shelf is on fire: /srv/secret/path"))
    end
    local response = serve(request)
    local book = request.path:match("^/books/(%d+)$")
    if book and response.status == 200 then
      response:set_cookie(http.SetCookie({
        name = "last_book", value = book, path = "/", http_only = true, same_site = "Lax",
      }))
    end
    return response
  end

  local server = http.Server(action, {
    port = 0,
    -- The server logs a failure of an action, then calls `on_error`.
    on_error = function(err)
      print("on_error saw: " .. err.message)
      -- Prints: on_error saw: the shelf is on fire: /srv/secret/path
    end,
  })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local base = "http://127.0.0.1:" .. listener:local_address().port
  local client <close> = http.Client()
  local bearer = { Authorization = "Bearer s3cret" }

  local health = client:get(base .. "/health")
  print(health.status, health:read_content())
  -- Prints: 200	{"status":"ok"}

  client:post(base .. "/authors", { name = "Frank Herbert" }, { fields = bearer }):read_content()
  local dune = { title = "Dune", isbn = "9780441172719", author_id = 1 }
  client:post(base .. "/books", dune, { fields = bearer }):read_content()

  -- A cookie goes out in a `Set-Cookie` field and comes back in `Cookie`.
  local shown = client:get(base .. "/books/1")
  print(shown.fields:get("Set-Cookie"))
  -- Prints: last_book=1; Path=/; HttpOnly; SameSite=Lax
  local last = client:get(base .. "/last", { fields = { Cookie = "last_book=1" } })
  print(last:read_content())
  -- Prints: last book: 1

  -- A failure of the action never reaches the client: it gets a generic 500.
  local boom = client:get(base .. "/boom")
  print(boom.status, json.encode(boom:read_json(), { pretty = true, canonical = true }))
  -- Prints: 500	{
  --   "detail": "The server could not process the request.",
  --   "status": 500,
  --   "title": "Internal Server Error",
  --   "type": "about:blank"
  -- }

  -- A graceful shutdown: the request in flight finishes, then the server
  -- returns.
  local slow = reactor.fork(function()
    local other <close> = http.Client()
    local response = other:get(base .. "/slow")
    return { response.status, response.fields:get("Connection"), response:read_content() }
  end)
  reactor.sleep(0.05)
  server:shutdown(5)
  reactor.join(serving)
  local finished = reactor.join(slow)
  print(finished[1], finished[2], finished[3])
  -- Prints: 200	close	finished
  application.container:close()
end)
```

Lisez-le dans l’ordre.

`application:boot()` fait tout ce qui peut être décidé avant la première requête, et renvoie l’action. L’option `signals` vaut `false` ici, car le script gère lui-même sa fin (voir « Arrêter le serveur sans perdre une requête »).

L’enveloppe est une action qui en appelle une autre. Remarquez ce qu’elle utilise de la requête : `request.path`, `request:cookies()`, et ce qu’elle construit : `http.Response(status, { content = ... })`. Une requête a `method`, `target` (la cible brute de la requête), ses parties `path` et `query`, `fields` (un objet `Fields` insensible à la casse), `peer_address()`, `cookies()` et `media_type()`, ainsi que des méthodes qui lisent le contenu, que les pages suivantes utilisent. `path` et `query` sont bruts : ni décodés du pourcentage, ni normalisés.

Le premier affichage montre `{"status":"ok"}` : la route de santé a répondu par une vraie socket, avec les octets que vous pourriez voir avec `curl`.

### Choisir l’adresse

L’hôte par défaut est `127.0.0.1` : le serveur n’est joignable que depuis cette machine. Pour servir toutes les interfaces, dites-le avec `http.Server(action, { host = "0.0.0.0", port = 8080 })`. Utilisez `"::"` pour IPv6. L’hôte doit être une adresse numérique : un nom lève une `ArgumentError`, car un nom peut se résoudre en plusieurs adresses. Le port par défaut est 8080, et le port `0` en choisit un libre, que `listener:local_address().port` vous indique, comme le fait le script.

> [!WARNING] Le défaut est la boucle locale, volontairement
> Un serveur qui démarre par défaut sur toutes les interfaces est exposé par accident. Dans un conteneur, le serveur doit écouter sur
> `"0.0.0.0"` : avec le défaut, `docker run -p 8080:8080` publie un port auquel rien ne répond, et le symptôme vu depuis
> l’hôte est une connexion réinitialisée ou fermée aussitôt.

### Connaître les valeurs par défaut

- Le contenu d’une requête est limité à 1 Mio (`max_content`). Au-delà, c’est un 413, avant que votre action ne s’exécute quand la longueur est déclarée.
- `request_timeout` vaut 300 secondes pour une requête entière.
- Il n’y a aucun délai sur l’action et aucune limite sur le nombre de connexions.

Chaque limite et sa valeur par défaut figurent dans [la page des limites](../ship-it/http-limits-timeouts-and-tls.md) et dans
`Server.DEFAULTS`.

## Construire une réponse

`http.Response(status, options?)` crée une réponse. Les options sont `fields` (un objet `Fields`), `content` et `reason`. Le contenu est `nil` (pas de contenu), une chaîne (les octets, envoyés avec `Content-Length`), ou une fonction `content(write, flush)` qui diffuse en continu (voir [Diffuser du contenu HTTP](stream-http-content.md)).

`http` ne manipule que des octets et ne sérialise jamais. Une table comme contenu lève une `ArgumentError` : encodez-la vous-même avec `json.encode` et posez `Content-Type`. (Dans le noyau, vous renvoyez une table et le cadre applicatif le fait pour vous, avec le schéma de la route.) Construisez les champs à partir d’une table ou d’un objet `Fields` :

```lua
local fields = http.Fields({ ["Content-Type"] = "text/plain" })
fields:add("Cache-Control", "no-store")
return http.Response(200, { fields = fields, content = "ready" })
```

`Fields` lève une `ArgumentError` pour un nom qui n’est pas un jeton, et pour une valeur contenant CR, LF, NUL ou un autre caractère de contrôle (HTAB est permis). Une réponse invalide, comme un statut hors de 100 à 599, devient un 500.

Le serveur règle certaines choses lui-même :

- Il n’envoie jamais de contenu pour `HEAD`, 1xx, 204, 205 et 304. Un 205 part avec `Content-Length: 0`.
- Il pose `Content-Length`, `Transfer-Encoding` et `Connection`, et remplace les vôtres. Pour un contenu diffusé en continu, un `Content-Length` que vous posez est la longueur que vous promettez : quand la fonction écrit un autre nombre d’octets, le serveur coupe le contenu et ferme la connexion. Un 304 garde le `Content-Length` que vous posez.
- Il ajoute un champ `Date` quand la réponse n’en a pas.

## Répondre aux erreurs avec des détails de problème {#answer-errors-with-problem-details}

Une réponse d’erreur est un [détail de problème](../../reference/glossary.md#http) (*problem details*) : un objet JSON de la
[RFC 9457](https://www.rfc-editor.org/rfc/rfc9457), avec le type de média `application/problem+json`.
`http.problem.response(status, detail?)` en construit un. Son `type` est `about:blank` et son `title` la formule du statut. Le statut doit être de 400 à 599.

Quand une action lève une erreur, le serveur répond avec des détails de problème génériques, choisis selon la classe de l’erreur. La dernière requête du script le montre : l’action a levé une erreur qui portait un chemin, `/srv/secret/path`, et le client n’a lu que `The server could not process the request.`

C’est voulu. **Le texte d’une erreur n’atteint jamais le client** : ni message, ni adresse, ni numéro d’erreur. Une erreur de `hecate.http` qui porte un statut client le garde (un contenu au-delà de la limite est un 413, un formulaire malformé un 400, un formulaire d’un autre type de média un 415). Tout le reste est un 500. Le serveur journalise l’échec à la gravité `error`, puis appelle `on_error`, que le script utilise pour montrer ce que voit l’opérateur : le message entier.

> [!NOTE] Pour en savoir plus : vos propres problèmes
> Une application de `hecate.kernel` fait correspondre pour vous les erreurs de son domaine à des détails de problème, avec un statut, un `type` et
> des extensions à vous. [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md)
> montre comment les déclarer et les renvoyer.

## Poser et lire des cookies

Un cookie est une petite valeur que le serveur demande au client de renvoyer lors de ses requêtes suivantes. L’enveloppe du script retient le dernier livre consulté. `request:cookies()` renvoie une table du nom vers la valeur. Pour poser un cookie, formatez un champ `Set-Cookie` avec `http.SetCookie` et ajoutez-le avec `response:set_cookie(cookie)`. Chaque cookie part dans son propre champ `Set-Cookie`.

L’affichage sous `shown` est ce champ : `last_book=1; Path=/; HttpOnly; SameSite=Lax`. Remarquez les attributs. `HttpOnly` cache le cookie aux scripts de la page. `SameSite=Lax` empêche le navigateur de l’envoyer lors de requêtes inter-sites. Pour un cookie qui identifie une session, posez aussi `secure = true` afin qu’il ne circule que par HTTPS.

## Arrêter le serveur sans perdre une requête

Arrêter un serveur brutalement coupe les requêtes en cours, et les clients lisent une connexion réinitialisée. `server:shutdown(grace)` l’arrête poliment et rend la main une fois que `serve` a terminé. Il procède dans l’ordre :

1. Il cesse d’accepter des connexions.
2. Il ferme les connexions inactives : celles qui ont servi une requête et attendent la suivante, sans aucun octet de celle-ci.
3. Il laisse chaque requête en cours se terminer, y compris celle dont la tête n’est arrivée qu’en partie. Leurs réponses portent `Connection: close`.
4. Quand la [période de grâce](../../reference/glossary.md#http) (*grace period*) expire (`grace_timeout`, 30 secondes par défaut), il annule les requêtes restantes.

La fin du script le montre. Une requête vers `/slow` est en cours, et dure 200 millisecondes. Le script appelle `shutdown` après 50 millisecondes. L’arrêt attend, et le dernier affichage montre la requête lente terminée avec un `200` et `Connection: close` : elle n’a pas été coupée.

`serve` ne rend la main qu’une fois toutes les connexions terminées : démarrez-le donc avec `fork` et faites-lui un `join` après `shutdown`, comme le fait le script. Un serveur n’a pas de forme `<close>` : `shutdown` suspend pendant qu’il attend les requêtes, et une portée `<close>` ne peut pas suspendre.

Un programme arrête son serveur sur `SIGINT` ou `SIGTERM`. `Application:serve()` le fait pour vous : il gère les deux signaux, laisse les requêtes en cours se terminer pendant `grace_timeout` secondes (la clé de configuration `server.grace_timeout`), et ferme le conteneur à son retour. C’est ce qu’appelle le `main.lua` du projet. Quand vous écrivez la boucle vous-même, un calcul attend le signal et `select` rend la main quand il arrive :

<!-- example: packages/http/examples/hecate.http.Server.shutdown.lua -->
```lua
-- Stop a server on SIGINT or SIGTERM: one computation waits for the signal,
-- another serves, and the shutdown gives the requests in flight ten seconds.
-- A `<close>` scope cannot stop a server, because `shutdown` suspends while
-- it waits for them. Here a request stands in for the signal.
local reactor = require("hecate.reactor")
local http = require("hecate.http")

local function action() return http.Response(200, { content = "hello" }) end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local signalled = reactor.fork(reactor.wait_signal, "sigint", "sigterm")
  -- In a program, only the signal ends the wait.
  local finished = reactor.fork(function()
    local client <close> = http.Client()
    print(client:get("http://127.0.0.1:" .. listener:local_address().port .. "/"):read_content())
    -- Prints: hello
  end)
  reactor.select(signalled, finished)
  server:shutdown(10)
  reactor.join(serving)
end)
```

## Ce que le serveur fait pour vous

- Il garde ouvertes des [connexions persistantes](../../reference/glossary.md#http) (*keep-alive*) pour plusieurs requêtes.
- Il répond aux requêtes [envoyées en pipeline](../../reference/glossary.md#http) (*pipelined*) dans l’ordre des requêtes.
- Il répond à `Expect: 100-continue` quand l’action lit le contenu pour la première fois. Toute autre attente est un 417.
- Il répond 400 à une requête HTTP/1.1 sans exactement un champ `Host`, à toute requête avec plusieurs lignes `Host`, à une cible de requête avec un fragment (`/a#x`), et à la cible `*` avec une méthode autre que `OPTIONS`.
- Il répond 501 à une requête `Upgrade` ou `CONNECT`.

Le serveur n’applique aucun délai à votre action : une action qui ne rend jamais la main retient sa connexion. Bornez-la avec
`reactor.deadline` dans l’action, comme l’expliquent
[Fixer les limites, les délais et TLS](../ship-it/http-limits-timeouts-and-tls.md) et
[Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md).

## Envoyer un fichier désigné par le client

Une route comme `/files/{name}` donne à l’action un nom choisi par le client. Ne le concaténez jamais vous-même à un
répertoire : `../../etc/passwd` sort du répertoire. `http.file.response(root, name, options)` fait les vérifications et
construit la réponse :

```lua
return http.file.response("public", request.params.name, { download_as = "export.csv" })
```

Le nom doit être relatif, sans `..`, octet NUL, barre oblique inverse, deux-points ni nom de périphérique Windows, et le
chemin réel (liens symboliques suivis) doit rester dans `root`. Un nom refusé et un fichier absent donnent le même
problème `404`, qui ne nomme ni l’un ni l’autre. La réponse porte `Content-Type` (selon l’extension, ou
`options.content_type`), `Content-Length` et `X-Content-Type-Options: nosniff` ; `download_as` ajoute
`Content-Disposition` avec `filename` et `filename*` ([RFC 8187](https://www.rfc-editor.org/rfc/rfc8187)). Choisissez ce nom dans votre code : des caractères de
contrôle ou de l’UTF-8 invalide lèvent `ArgumentError`. Un nom dont un segment commence par un point (`.env`) donne aussi `404`, sauf `allow_hidden = true`, et les fichiers `html`, `svg`, `js` et `xml` (selon l’extension ou `content_type`) portent `Content-Security-Policy: sandbox`. Le fichier est
lu en entier et borné par `max_size` (16 Mio). La vérification et la lecture sont deux étapes : gardez `root` hors de
portée d’écrivains non fiables. Pour écrire des noms tirés d’une archive, testez chacun avec
`reactor.fs.is_safe_name(name)` d’abord.

## Aller plus loin

- [Filtres](filters.md) : la question suivante. Envelopper l’action d’une route pour authentifier une requête ou répondre à CORS avant
  que le moindre de vos codes ne s’exécute.
- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) et [Diffuser du contenu HTTP](stream-http-content.md) : ce que fait
  une action du contenu d’une requête, et comment une réponse s’écrit morceau par morceau.
- [Utiliser le client HTTP](use-the-http-client.md) : l’autre côté. Le script ci-dessus a utilisé le client pour appeler le serveur ; la
  page le montre en profondeur.
- [Acheminer les requêtes](route-requests.md) : ce qui s’est passé entre le serveur et votre action.
- [Fixer les limites, les délais et TLS](../ship-it/http-limits-timeouts-and-tls.md) : avant de placer le serveur devant du vrai
  trafic.
- [Le modèle HTTP](../down-to-the-network/http-model.md) : les messages eux-mêmes.
