---
description: Exporter tout le catalogue comme une réponse diffusée en continu et importer un gros fichier comme un flux lu ligne par ligne, sans garder ni l’un ni l’autre en mémoire - ce que sont un flux et la contre-pression, comment le serveur délimite et borne le contenu, ce qui arrive au contenu qu’une action ne lit pas, et les limites actuelles.
order: 6
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Diffuser du contenu HTTP

*Le catalogue a grandi jusqu’à cent mille livres. Comment l’envoyer en entier, et lire un fichier de cette taille, sans le garder en mémoire ?*

Une liste de dix livres tient dans une chaîne. Cent mille livres, en JSON, font des dizaines de mégaoctets. Si l’action construit ce texte, elle le garde en mémoire pendant qu’il s’écrit, et dix clients qui le demandent en même temps en gardent dix copies. Un **flux** (*stream*) l’évite : le contenu est produit, envoyé et oublié morceau par morceau, si bien que l’usage de la mémoire reste constant quelle que soit la taille du contenu. Cette page construit ainsi deux routes de la bibliothèque, un export et un import. Le code est le projet `examples/bookshelf-traffic`.

## Ce qu’est un flux

Un [flux](../../reference/glossary.md#concurrency) est une suite ordonnée d’octets lue, écrite et fermée dans l’ordre. Vous n’obtenez pas le tout d’un coup. Vous obtenez des **morceaux** (*chunks*), à mesure qu’ils arrivent, et quand il n’y en a plus, le flux le dit.

Sur le fil, HTTP/1.1 peut envoyer une réponse dont la longueur n’est pas connue à l’avance. Au lieu d’un `Content-Length`, le serveur déclare `Transfer-Encoding: chunked`, et envoie chaque morceau avec sa propre taille, puis un dernier morceau vide. Le client lit des morceaux jusqu’à la fin. Rien dans votre code n’écrit de tailles : vous écrivez des octets, et le serveur les délimite.

La diffusion repose sur la [contre-pression](../../reference/glossary.md#concurrency) (*back-pressure*) : un producteur se suspend tant que son consommateur est plus lent, au lieu de mettre en tampon sans borne.

```mermaid
flowchart TD
    P["producteur<br/>lit les livres"] -->|"write(chunk)"| B["tampons du noyau<br/>et réseau"]
    B -->|"client lent :<br/>write attend"| P
    B --> C["client<br/>lit morceau par morceau"]
```

Côté serveur, cela marche dans les deux sens. Un client qui lit plus lentement que votre action n’écrit fait *suspendre* l’appel `write` : la coroutine attend, le réacteur sert d’autres requêtes, et rien ne s’accumule en mémoire. Un client qui envoie plus vite que votre action ne lit attend de la même façon dans les tampons du noyau.

## Diffuser une réponse : exporter le catalogue

Pour diffuser une réponse, donnez une fonction à `content`. Elle reçoit `write` et `flush` : chaque `write(data)` envoie un morceau, et `flush()` pousse aussitôt vers le client ce qui a été écrit. La fonction s’exécute dans la
[portée](../../reference/glossary.md#concurrency) (*scope*) de la requête.

Voici le module de routes des transferts. Regardez d’abord `export` : un objet JSON par ligne, écrit à mesure que les livres sont lus. Le format s’appelle NDJSON (*newline-delimited JSON*, JSON délimité par des sauts de ligne) : un fichier de valeurs JSON indépendantes, une par ligne. Il est diffusable parce que chaque ligne se suffit à elle-même, contrairement à un grand tableau qui n’est valide qu’à son dernier crochet.

<!-- example: examples/bookshelf-traffic/src/bookshelf/transfer.lua -->
```lua
-- The route module of the transfers, under the prefix `/books`: the whole
-- catalogue streamed out as JSON lines, and streamed in.
local hecate = require("hecate")
local http = require("hecate.http")
local json = require("hecate.json")
local catalogue = require("bookshelf.catalogue")
local lines = require("bookshelf.lines")
local schemas = require("bookshelf.schemas")

local transfer = {}

-- The longest line an import accepts, in bytes.
transfer.MAX_LINE = 4096

--- The streamed export: one JSON object per line (NDJSON), written as the
--- books are read, so the response is never built in memory.
---@param shelf traffic.Store
---@return hecate.http.Response
local function export(shelf)
  return http.Response(200, {
    fields = http.Fields({ ["Content-Type"] = "application/x-ndjson" }),
    content = function(write)
      for _, book in ipairs(shelf.books) do
        write(json.encode(schemas.Book:represent(book), { canonical = true }) .. "\n")
      end
    end,
  })
end

--- Reads an import: one JSON object per line, each validated like a book
--- added with `POST /books`. A bad line is reported with its number and does
--- not stop the others.
---@async
---@param shelf traffic.Store
---@param request hecate.kernel.Request
---@return { imported: integer, rejected: { line: integer, reason: string }[] }
local function import(shelf, request)
  local report = { imported = 0, rejected = {} }
  local function reject(number, reason)
    report.rejected[#report.rejected + 1] = { line = number, reason = reason }
  end
  for number, line in lines.each(request:stream_content(), transfer.MAX_LINE) do
    local decoded, value = pcall(json.decode, line)
    if line == "" then
      -- A blank line is skipped.
    elseif not decoded then
      reject(number, "not JSON: " .. tostring(value.context.reason) .. " at column " .. value.context.column)
    else
      local ok, built = schemas.NewBook:build(value)
      if not ok then
        local first = assert(built)[1]
        reject(number, first.path .. " " .. first.code)
      else
        local added, failure = pcall(catalogue.add_book, shelf, built)
        if added then
          report.imported = report.imported + 1
        else
          reject(number, tostring(failure.title))
        end
      end
    end
  end
  return report
end

--- The route module of the transfers over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function transfer.routes(shelf, protect)
  local routes = hecate.routes("transfer", { prefix = "/books" })

  -- `/books/export` is a literal segment: it wins over `/books/{id}`.
  routes:get("/export", {
    name = "books.export",
    summary = "Streams the whole catalogue, one JSON object per line",
    responses = { [200] = true },
    action = function() return export(shelf) end,
  })

  routes:post("/import", {
    name = "books.import",
    summary = "Imports books from a stream of JSON lines",
    responses = {
      [200] = schemas.ImportReport,
      [413] = hecate.problem.ContentTooLarge,
    },
    filters = { protect },
    action = function(request) return import(shelf, request) end,
  })

  return routes
end

return transfer
```

La route renvoie directement une `http.Response`. Le noyau sérialise une valeur, mais une réponse que vous construisez vous-même, avec un `Content-Type` et une fonction pour contenu, est transmise telle quelle. La route déclare `[200] = true` : un statut sans schéma déclaré.

## Lire une requête comme un flux : importer un fichier

L’autre sens. Le serveur ne lit le contenu d’une requête que quand l’action le demande. Il y a deux façons.

`request:read_content(limit?)` renvoie tout le contenu sous forme de chaîne, borné par l’option `max_content` du serveur
(1 Mio par défaut) et par `limit` quand elle est plus basse. Un contenu au-delà de la borne lève une `ContentError` de statut 413. Quand
la requête déclare un `Content-Length` supérieur à `max_content`, l’action ne s’exécute même pas.

`request:stream_content()` renvoie un `ContentStream`, que vous lisez morceau par morceau. `read()` renvoie le morceau suivant, et
`nil` après le dernier. Il a aussi `read_all(limit?)` et `is_finished()`. Le flux d’une requête est aussi borné par
`max_content`.

Un morceau n’est pas une ligne. Le réseau coupe les octets où il veut, au milieu d’un titre, au milieu d’un nombre. Pour lire un fichier NDJSON, il faut recoller les morceaux, et il ne faut pas laisser un client abuser de cela. Voici l’assistant que l’import utilise :

<!-- example: examples/bookshelf-traffic/src/bookshelf/lines.lua -->
```lua
-- Reads a stream of bytes line by line, holding one line in memory at a
-- time, however the chunks cut the text.
local hecate = require("hecate")

local lines = {}

--- Iterates over the lines of a stream: the line number and the line without
--- its line ending. A line longer than `max_line` bytes is refused with a 413
--- problem, so that a client cannot make the application buffer a whole file
--- by never sending a newline.
---@async
---@param stream hecate.http.ContentStream|{ read: fun(self: any): string? }
---@param max_line integer
---@return fun(): integer?, string?
function lines.each(stream, max_line)
  local pending, number, finished = "", 0, false
  local function refuse()
    error(hecate.problem.ContentTooLarge({
      detail = ("A line is longer than %d bytes."):format(max_line),
      extensions = { line = number + 1 },
    }))
  end
  return function()
    while true do
      local newline = pending:find("\n", 1, true)
      if newline then
        if newline - 1 > max_line then refuse() end
        local line = pending:sub(1, newline - 1)
        pending = pending:sub(newline + 1)
        number = number + 1
        return number, (line:gsub("\r$", ""))
      end
      if #pending > max_line then refuse() end
      if finished then
        if pending == "" then return nil end
        local line = pending
        pending, number = "", number + 1
        return number, line
      end
      local chunk = stream:read()
      if chunk == nil then finished = true else pending = pending .. chunk end
    end
  end
end

return lines
```

Il garde le texte reçu jusqu’ici, distribue chaque ligne complète, et garde le reste pour le morceau suivant. Il tient une ligne, jamais le fichier. Et il a une borne : une ligne plus longue que `max_line` est refusée avec un problème `413`. Sans elle, un client qui n’enverrait jamais de saut de ligne ferait mettre le flux entier en tampon par le serveur, ce que nous voulions éviter.

Voyons maintenant l’action d’import, dans `transfer.lua` ci-dessus. Pour chaque ligne, elle décode le JSON, construit un `NewBook` avec le schéma (les mêmes règles que `POST /books`), et ajoute le livre. Une mauvaise ligne n’arrête pas les autres. Elle est signalée avec son numéro, afin que la personne qui a préparé le fichier sache quelle ligne corriger.

Le script `tour/streaming.lua` exécute les deux routes sur une vraie socket, car la diffusion concerne le réseau. Lancez-le avec
`hecate run tour/streaming.lua`.

<!-- example: examples/bookshelf-traffic/tour/streaming.lua -->
```lua
-- Streams on a real socket: the catalogue exported line by line, and a big
-- import read as it arrives. Run it from the project directory:
-- `hecate run tour/streaming.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local lines = require("bookshelf.lines")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local application = bookshelf.application({ signals = false })
  local server = http.Server(application:boot(), { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local base = "http://127.0.0.1:" .. listener:local_address().port
  local client <close> = http.Client()
  local bearer = { Authorization = "Bearer s3cret" }

  client:post(base .. "/authors", { name = "Frank Herbert" }, { fields = bearer }):read_content()
  client:post(base .. "/authors", { name = "Jane Austen" }, { fields = bearer }):read_content()

  -- The import: the client sends the file in pieces that cut the lines
  -- anywhere. The server holds one line at a time, never the whole file.
  local pieces = {
    '{"title":"Dune","isbn":"9780441172719","author_id":1,"year":1965}\n{"title":"Em',
    'ma","isbn":"9780141439587","author_id":2}\n{"title":\n\n{"title":"Dune",',
    '"isbn":"9780441172719","author_id":1}\n{"title":"Persuasion","isbn":"9780141439682",',
    '"author_id":2}',
  }
  local imported = client:post(base .. "/books/import", function(write)
    for _, piece in ipairs(pieces) do write(piece) end
  end, { fields = bearer })
  print(imported.status, pretty(imported:read_json()))
  -- Prints: 200	{
  --   "imported": 3,
  --   "rejected": [
  --     {
  --       "line": 3,
  --       "reason": "not JSON: syntax at column 10"
  --     },
  --     {
  --       "line": 5,
  --       "reason": "Duplicate ISBN"
  --     }
  --   ]
  -- }

  -- The export: the response has no length, it is sent as the books are
  -- read. The client reads it as a stream too, one line at a time.
  local response <close> = client:get(base .. "/books/export")
  print(response.status, response.fields:get("Content-Type"), response.fields:get("Transfer-Encoding"))
  -- Prints: 200	application/x-ndjson	chunked
  for number, line in lines.each(response:stream_content(), 4096) do
    local book = json.decode(line)
    print(number, book.id, book.title)
    -- Prints: 1	1	Dune
    -- 2	2	Emma
    -- 3	3	Persuasion
  end

  -- A client that never sends a newline cannot make the server buffer for
  -- ever: a line over the limit is a 413.
  local endless = client:post(base .. "/books/import", function(write)
    for _ = 1, 3 do write(("x"):rep(2048)) end
  end, { fields = bearer })
  print(endless.status, endless:read_json().detail)
  -- Prints: 413	A line is longer than 4096 bytes.

  server:shutdown(5)
  reactor.join(serving)
  application.container:close()
end)
```

D’abord l’import. Le client envoie le fichier en quatre morceaux qui coupent les lignes n’importe où, même à l’intérieur de `"Em`/`ma"`. La réponse dit que trois livres ont été importés, et rejette la ligne 3, un titre non terminé, et la ligne 5, un livre dont l’ISBN est déjà sur l’étagère. La ligne 4 est vide et ignorée, bien qu’elle compte dans la numérotation. Remarquez que les numéros signalés sont ceux du *fichier*, quels que soient les morceaux.

Puis l’export. La réponse n’a pas de longueur : `Transfer-Encoding` vaut `chunked`, et le `Content-Type` dit
`application/x-ndjson`. Le client la lit aussi comme un flux, avec le même assistant, une ligne à la fois, et affiche les trois livres. Il ne garde jamais la réponse entière.

Enfin, la ligne sans fin. Trois morceaux de 2048 octets sans saut de ligne dépassent la limite de 4096 octets, et la réponse est un problème `413` qui le dit.

## Comment le serveur délimite le contenu

La délimitation d’une réponse dépend de ce que vous avez déclaré :

- **Pas de `Content-Length`** : le serveur envoie le contenu avec le codage de transfert par morceaux (*chunked*).
- **Un champ `Content-Length`** : le serveur envoie les octets bruts, et vous devez en écrire exactement ce nombre. Quand vous en écrivez
  un autre nombre, le serveur coupe le contenu et ferme la connexion.
- **Rien, pour un client HTTP/1.0** : le serveur envoie le contenu, qui se termine à la fermeture de la connexion.

### Un lecteur lent

L’appel `write` suspend tant que le client est lent. `write_timeout` (60 secondes) borne une écriture : il ferme la
connexion d’un lecteur qui ne lit jamais, et l’action qui écrit reçoit alors une `DeadlineExceededError`.

> [!WARNING] Un client déconnecté n’est pas encore détecté
> Pendant que votre action s’exécute, rien ne lit la connexion. Un client parti n’est remarqué qu’à l’écriture suivante, qui
> échoue. Un long calcul continue de tourner jusque-là (OQ-70).

### Ce qui arrive au contenu que l’action ne lit pas

Ce que l’action laisse non lu est drainé après la réponse, afin que la requête suivante sur la connexion puisse être analysée. Le drainage lit jusqu’à `max_content`, dans la limite de `drain_timeout` (5 secondes).

Un client peut envoyer `Expect: 100-continue` et attendre avant d’envoyer le contenu : il demande « accepterez-vous ceci ? » avant d’envoyer un gros fichier. Le serveur répond `100 Continue` quand l’action lit pour la première fois. Si l’action répond sans lire (un `401` venu d’un filtre, par exemple), le contenu n’a jamais été demandé : le serveur ferme alors la connexion après sa réponse, et le client doit en ouvrir une nouvelle. C’est une raison de plus pour que le filtre d’authentification de
[Filtres](filters.md) s’exécute avant toute lecture.

## Aller plus loin

- [Utiliser le client HTTP](use-the-http-client.md) : la question suivante. Lire une réponse comme un flux depuis un autre service, et
  ce que fait le client de ses connexions.
- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) : une lecture de contenu petite et bornée ; l’envoi de couverture.
- [Fixer les limites, les délais et TLS](../ship-it/http-limits-timeouts-and-tls.md) : `max_content`, `write_timeout`,
  `drain_timeout` et les autres limites.
- [Servir du HTTP](serve-http.md) : le serveur qui délimite le contenu.
- [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) : borner un long flux.
- [Le modèle HTTP](../down-to-the-network/http-model.md) : délimitation, codage par morceaux et connexions en détail.
