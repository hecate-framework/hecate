---
description: Accepter ce qu’envoie un formulaire de navigateur et ce qu’envoie un envoi de fichier - lire les formulaires urlencoded et les messages multipart dans une action, ranger la couverture d’un livre sous un nom que vous avez choisi, ne jamais croire un nom de fichier ni un type de média affirmé par le client, et connaître chaque limite et chaque refus.
order: 5
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Traiter les formulaires et le multipart

*Un client veut m’envoyer quelque chose qui n’est pas du JSON : un formulaire HTML, ou la couverture d’un livre. Comment le lire, et que ne dois-je jamais croire ?*

La bibliothèque parle JSON. Mais une simple page HTML poste un formulaire, et un livre a besoin d’une couverture, que personne ne veut envoyer sous forme de texte JSON. Les deux arrivent comme contenu d’une requête, dans deux autres formats. Cette page les présente, construit l’envoi de couverture de la bibliothèque, et met l’accent là où il doit être : **tout ce qu’un client envoie à propos d’un fichier est une affirmation**, et votre code ne doit pas prendre une affirmation pour un fait. Le code est le projet `examples/bookshelf-traffic`.

Les analyseurs de formulaires sont en Lua pur. Ils n’ont besoin d’aucun module natif.

## Deux formats

Une requête annonce son format dans son champ `Content-Type`. Trois comptent pour la bibliothèque.

- `application/json`, celui que vous connaissez.
- `application/x-www-form-urlencoded` : ce qu’un navigateur envoie par défaut pour un `<form>`. Le contenu est une liste de
  paires `name=value` jointes par `&`, avec les caractères spéciaux écrits `%XX` et l’espace écrit `+` :
  `name=Ursula+K.+Le+Guin`. Un nom peut se répéter (`tag=math&tag=code`).
- `multipart/form-data` : ce qu’un navigateur envoie quand un formulaire contient un fichier. Le contenu est une suite de **parties**, chacune avec
  ses propres champs d’en-tête et son propre contenu, séparées par une **frontière** (*boundary*), une ligne faite d’une chaîne aléatoire que l’émetteur
  a choisie et annoncée dans le `Content-Type` :

```text
Content-Type: multipart/form-data; boundary=XYZ

--XYZ
Content-Disposition: form-data; name="alt"

A grey cover with a lantern
--XYZ
Content-Disposition: form-data; name="cover"; filename="dispossessed.png"
Content-Type: image/png

<the bytes of the image>
--XYZ--
```

Chaque partie a un `name` (le champ du formulaire), et une partie fichier a aussi un `filename` et un `content_type`. La dernière frontière
se termine par deux tirets de plus.

```mermaid
flowchart TD
    R["requête<br/>Content-Type donne le format"] --> J["application/json<br/>le noyau le lit"]
    R --> U["urlencoded<br/>request:read_form()"]
    R --> M["multipart<br/>request:stream_parts()"]
```

Le noyau ne lit que le JSON pour vous, et seulement quand la route déclare `content`. Pour les deux autres, une route ne déclare pas de `content`, et l’action demande elle-même le contenu, comme ci-dessous.

## Lire un formulaire urlencoded

`request:read_form(limits?)` lit le contenu et renvoie un `Form`. Un `Form` a `get(name)`, la première valeur ou
`nil`, `get_all(name)`, toutes les valeurs dans l’ordre, ainsi que `count()` et `pairs()`.

<!-- example: packages/http/examples/hecate.http.Request.read_form.lua -->
```lua
-- An action that reads a urlencoded form. The client sends pairs with
-- `form`; a name that repeats keeps its order.
local reactor = require("hecate.reactor")
local http = require("hecate.http")

local function action(request)
  local form = request:read_form({ max_pairs = 50 })
  local tags = table.concat(form:get_all("tag"), ",")
  return http.Response(200, { content = form:get("name") .. " " .. tags })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local url = "http://127.0.0.1:" .. listener:local_address().port .. "/"
  local client <close> = http.Client()
  local response = client:post(url, nil, {
    form = { { "name", "Ada Lovelace" }, { "tag", "math" }, { "tag", "code" } },
  })
  print(response:read_content())
  -- Prints: Ada Lovelace math,code
  server:shutdown()
  reactor.join(serving)
end)
```

La bibliothèque l’utilise pour `POST /authors/form`, un auteur ajouté depuis une simple page HTML : l’action lit le formulaire,
vérifie le `name` avec le même schéma que la route JSON, et répond de la même façon. La première moitié du script ci-dessous l’appelle.

`read_form` lève une `FormError` de statut 415 quand le `Content-Type` n’est pas urlencoded. L’analyseur est strict par choix. Ces entrées sont refusées avec un 400 plutôt que devinées : une séquence de pourcentage malformée (`%`, `%4`, `%zz`), un texte qui n’est pas de l’UTF-8 valide, et un octet NUL. `+` est une espace, `%XX` est un octet, le premier `=` sépare un nom de sa valeur, et les paires vides entre `&` sont ignorées. Les limites sont `max_pairs` (1000) et `max_size` (1 Mio) ; au-delà de l’une ou l’autre, le formulaire est refusé avec un 413. Le `max_content` du serveur s’applique d’abord, et `limits.max_size` ne peut que l’abaisser.

Pour construire le texte vous-même, utilisez `http.form.encode_urlencoded(pairs)`. Pour analyser une chaîne sans requête, utilisez
`http.form.parse_urlencoded(text, limits?)`.

## Envoyer une couverture : lire un message multipart

`request:stream_parts(limits?)` renvoie un lecteur. `reader:next_part()` suspend jusqu’à ce que la partie suivante soit prête et renvoie une
`Part`, ou `nil` après la dernière. Une partie a `name`, `filename` et `content_type`, ses propres `fields`,
`read_content(limit?)`, `stream_content()` et `safe_filename()`.

Le lecteur ne tire du contenu que quand il en a besoin. Il tient un morceau, les champs d’en-tête de la partie courante et la queue d’une frontière possible : jamais le message entier. Une partie que vous laissez non lue est sautée. Les parties arrivent dans l’ordre, et les noms dupliqués sont livrés dans l’ordre aussi.

Voici le module de routes qui reçoit la couverture d’un livre.

<!-- example: examples/bookshelf-traffic/src/bookshelf/covers.lua -->
```lua
-- The route module of the covers, under the prefix `/books`: the cover image
-- of a book, uploaded as multipart/form-data and downloaded back.
local hecate = require("hecate")
local http = require("hecate.http")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local covers = {}

-- The largest cover, in bytes.
covers.MAX_COVER = 512 * 1024

-- The first bytes of the two image formats the shelf accepts. The client's
-- `Content-Type` and file name are claims; the bytes are the evidence.
local SIGNATURES = {
  { prefix = "\137PNG\r\n\26\n", media_type = "image/png", extension = "png" },
  { prefix = "\255\216\255", media_type = "image/jpeg", extension = "jpg" },
}

--- What the bytes are, by their signature: the media type and the extension
--- to use, or nil.
---@param bytes string
---@return { media_type: string, extension: string }?
function covers.sniff(bytes)
  for _, signature in ipairs(SIGNATURES) do
    if bytes:sub(1, #signature.prefix) == signature.prefix then return signature end
  end
  return nil
end

--- Reads the multipart upload of a cover: a part `cover` with the image and
--- an optional part `alt` with its description.
---@async
---@param request hecate.kernel.Request
---@return string? bytes
---@return string? original_name  the name the client sent, never used as a path
---@return string? alt
local function read_cover(request)
  local reader = request:stream_parts({ max_parts = 4, max_part_size = covers.MAX_COVER })
  local bytes, original_name, alt
  while true do
    local part = reader:next_part()
    if part == nil then break end
    if part.name == "cover" then
      -- `part.filename` is the client's text. Keep the conservative base name
      -- as data, never as a path.
      bytes, original_name = part:read_content(), part:safe_filename()
    elseif part.name == "alt" then
      alt = part:read_content(200)
    end
  end
  return bytes, original_name, alt
end

--- The route module of the covers over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function covers.routes(shelf, protect)
  local routes = hecate.routes("covers", { prefix = "/books" })

  routes:put("/{id}/cover", {
    name = "books.cover.put",
    summary = "Uploads the cover image of a book (multipart/form-data)",
    parameters = { path = { id = schemas.BookId } },
    responses = {
      [201] = schemas.CoverReceipt,
      [404] = hecate.problem.NotFound,
      [415] = hecate.problem.UnsupportedMediaType,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      local id = assert(request.parameters.path).id
      if not shelf.books[id] then return catalogue.find_book(shelf, id) end
      local bytes, original_name, alt = read_cover(request)
      if bytes == nil then
        return hecate.problem.UnprocessableContent({ detail = "The part `cover` is missing." })
      end
      local kind = covers.sniff(bytes)
      if kind == nil then
        return hecate.problem.UnsupportedMediaType({ detail = "The cover must be a PNG or a JPEG image." })
      end
      -- The file name is ours. The name the client sent is only data.
      local cover = {
        book_id = id,
        file = ("cover-%d.%s"):format(id, kind.extension),
        original_name = original_name,
        media_type = kind.media_type,
        size = #bytes,
        alt = alt,
        bytes = bytes,
      }
      catalogue.set_cover(shelf, cover)
      return hecate.respond(201, cover)
    end,
  })

  routes:get("/{id}/cover", {
    name = "books.cover.get",
    summary = "Downloads the cover image of a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = true, [404] = hecate.problem.NotFound },
    action = function(request)
      local cover = shelf.covers[assert(request.parameters.path).id]
      if cover == nil then
        return hecate.problem.NotFound({ detail = "This book has no cover." })
      end
      return http.Response(200, {
        fields = http.Fields({ ["Content-Type"] = cover.media_type }),
        content = cover.bytes,
      })
    end,
  })

  return routes
end

return covers
```

Lisez l’action de `PUT /books/{id}/cover`, car chaque ligne est une décision.

1. Le livre doit exister. L’action le vérifie d’abord, et répond `404` avant de lire un seul contenu.
2. `read_cover` parcourt les parties. La partie `cover` est lue avec une borne (`max_part_size`, ici 512 Kio), la partie `alt` avec
   une borne de 200 octets. Aucune lecture n’est sans borne.
3. Les octets sont examinés. `sniff` compare les premiers octets avec la signature d’un PNG et d’un JPEG, et décide du
   type de média d’après *eux*.
4. Le nom de fichier est choisi par l’application : `cover-<id>.<extension>`. Ce que le client a appelé le fichier est gardé
   comme donnée, dans `original_name`.

Le script `tour/forms.lua` envoie des requêtes à ces routes. Lancez-le avec `hecate run tour/forms.lua`.

<!-- example: examples/bookshelf-traffic/tour/forms.lua -->
```lua
-- Forms and uploads: an author from an HTML form, and the cover of a book
-- from a multipart upload. Run it from the project directory:
-- `hecate run tour/forms.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

local PNG = "\137PNG\r\n\26\n" .. ("\0"):rep(32)

reactor.run(function()
  local client = test.boot(bookshelf.options())
  local bearer = { Authorization = "Bearer s3cret" }

  -- An HTML form arrives as `name=value` pairs joined by `&`.
  local body = http.form.encode_urlencoded({ { "name", "Ursula K. Le Guin" } })
  print(body)
  -- Prints: name=Ursula+K.+Le+Guin
  local form_fields = {
    Authorization = bearer.Authorization,
    ["Content-Type"] = "application/x-www-form-urlencoded",
  }
  local author = client:post("/authors/form", { content = body, fields = form_fields })
  print(author.status, pretty(author:read_json()))
  -- Prints: 201	{
  --   "id": 1,
  --   "name": "Ursula K. Le Guin"
  -- }

  -- The parser is strict: a broken percent sequence is a 400, and JSON sent
  -- to a form route is a 415. Neither answer echoes what was sent.
  local broken = client:post("/authors/form", { content = "name=%zz", fields = form_fields })
  print(broken.status, broken:read_json().title)
  -- Prints: 400	Bad Request
  local wrong = client:post("/authors/form", { json = { name = "X" }, fields = bearer })
  print(wrong.status, wrong:read_json().title)
  -- Prints: 415	Unsupported Media Type

  -- A book to attach a cover to.
  client:post("/books", {
    json = { title = "The Dispossessed", isbn = "9780061054884", author_id = 1 },
    fields = bearer,
  })

  -- A multipart message: a file part with a hostile file name, and a text
  -- part. `build` returns the content and the `Content-Type` with the boundary.
  local function upload(id, parts)
    local content, content_type = http.multipart.build(parts)
    ---@cast content string
    return client:put("/books/" .. id .. "/cover", {
      content = content,
      fields = { Authorization = bearer.Authorization, ["Content-Type"] = content_type },
    })
  end
  local stored = upload(1, {
    { name = "alt", content = "A grey cover with a lantern" },
    { name = "cover", filename = "../../etc/passwd.png", content_type = "image/png", content = PNG },
  })
  print(stored.status, pretty(stored:read_json()))
  -- Prints: 201	{
  --   "alt": "A grey cover with a lantern",
  --   "book_id": 1,
  --   "file": "cover-1.png",
  --   "media_type": "image/png",
  --   "original_name": "passwd.png",
  --   "size": 40
  -- }

  local fetched = client:get("/books/1/cover")
  print(fetched.status, fetched.fields:get("Content-Type"), #fetched:read_content())
  -- Prints: 200	image/png	40

  -- The client's claims are not the evidence: a text file called `cover.png`
  -- with the media type `image/png` is refused after its bytes are read.
  local fake = upload(1, {
    { name = "cover", filename = "cover.png", content_type = "image/png", content = "<?php echo 1;" },
  })
  print(fake.status, fake:read_json().detail)
  -- Prints: 415	The cover must be a PNG or a JPEG image.

  local empty = upload(1, { { name = "alt", content = "no image" } })
  print(empty.status, empty:read_json().detail)
  -- Prints: 422	The part `cover` is missing.

  -- A part over its limit is a 413, and the file is never kept.
  local large = upload(1, {
    { name = "cover", filename = "big.png", content = PNG .. ("x"):rep(600 * 1024) },
  })
  print(large.status, large:read_json().title)
  -- Prints: 413	Content Too Large
end)
```

Parcourons les affichages.

Les deux premiers concernent le formulaire urlencoded : les paires sur le fil, puis l’auteur créé à partir d’elles. Remarquez ce que font les erreurs. Une séquence de pourcentage cassée est un `400`, et du JSON envoyé à une route de formulaire est un `415`. Aucune des deux réponses ne répète ce que le client a envoyé.

Puis la couverture. La partie fichier a été envoyée avec le nom `../../etc/passwd.png`, une tentative classique d’écrire hors du répertoire d’envoi. Le reçu dit ce que l’application a gardé : `file` vaut `cover-1.png`, un nom qu’elle a généré, et `original_name` vaut `passwd.png`, le nom de base conservateur de ce qui a été envoyé. Les répertoires ont disparu. La `size` est de 40 octets, les octets qui ont été lus. Le téléchargement qui suit sert l’image avec le type de média que *l’application* a décidé.

Les deux affichages suivants sont des refus. Un texte appelé `cover.png`, avec le type de média `image/png` dans sa partie, est refusé avec
`415` : les affirmations disaient image, les octets non. Un envoi sans partie `cover` est un `422`. Et une couverture de 600 Kio est un
`413` : elle a franchi `max_part_size`, et le contenu n’a jamais été gardé.

## Ne jamais croire ce que dit un client d’un fichier

> [!WARNING] Un nom de fichier client n’est pas un chemin, et un type de média n’est pas un fait
> `part.filename` et `part.content_type` sont les valeurs brutes envoyées par le client. Rangez le fichier sous un nom que vous générez,
> et gardez le nom du client comme donnée. Décidez du type d’après les octets. Aucun code de `hecate.http` n’ouvre un fichier par un nom
> venu d’un client.

`part:safe_filename()` réduit le nom de fichier à un nom de base conservateur, ce qui explique que le reçu montre `passwd.png` :

- il retire les répertoires (`/` et `\`), les caractères de contrôle et les caractères `< > : " | ? *` ;
- il retire les points initiaux, ainsi que les points et espaces finaux ;
- il coupe le nom à 255 octets, jamais au milieu d’un caractère UTF-8 ;
- il renvoie `nil` pour un nom de périphérique Windows (`CON`, `PRN`, `AUX`, `NUL`, `COM1` à `COM9`, `LPT1` à `LPT9`, avec ou
  sans extension), et quand il ne reste rien.

Le résultat reste le choix du client. Il réduit le risque d’une astuce de chemin ; il ne rend pas le nom digne de confiance.
C’est pourquoi l’application ne l’utilise pas non plus comme chemin.

## Limites et refus

Les limites d’un message multipart, et ce qui se passe au-delà :

- `max_parts` : 100 parties. Au-delà, un 413.
- `max_part_fields_size` : 8192 octets pour les champs d’en-tête d’une partie. Au-delà, un 413.
- `max_part_size` : 1 Mio pour une partie. Au-delà, un 413 (`ContentError`).
- `max_total_size` : 1 Mio pour le message entier. Au-delà, un 413.

Le `max_content` du serveur borne d’abord le message entier. Relevez les deux quand vous acceptez des envois plus gros, et abaissez-les
(comme le fait `covers.lua`) quand vous en acceptez moins.

Le lecteur n’analyse pas un `multipart/mixed` imbriqué : il arrive comme une seule partie, avec le message interne pour contenu.
`Content-Transfer-Encoding` est ignoré.

Une `FormError` porte `context.reason` et `context.status`. Dans une action, vous pouvez la laisser s’échapper : le serveur répond avec des
[détails de problème](../../reference/glossary.md#http) qui ne répètent rien de l’entrée.

- `unsupported_media_type` : 415.
- `bad_boundary`, `bad_part_fields`, `missing_name`, `truncated` : 400.
- `too_many_parts`, `part_fields_too_large`, `total_too_large` : 413.
- `bad_percent_encoding`, `invalid_utf8`, `nul_in_value` : 400.
- `too_many_pairs`, `too_large` : 413.

## Envoyer des formulaires et du multipart avec le client

Les mêmes formats sont disponibles quand votre code est le client (voir [Utiliser le client HTTP](use-the-http-client.md)). Passez
`form` pour envoyer du contenu urlencoded, une liste de paires `{ name, value }` :

```lua
client:post(url, nil, { form = { { "q", "lua 5.5" }, { "page", "2" } } })
```

Passez `multipart` pour envoyer du `multipart/form-data`. Chaque partie est `{ name, filename?, content_type?, content }`, et `content` est
une chaîne ou une fonction qui diffuse en continu :

```lua
client:post(url, nil, {
  multipart = {
    { name = "title", content = "report" },
    { name = "upload", filename = "data.csv", content_type = "text/csv",
      content = function(write) write("a,b\n"); write("1,2\n") end },
  },
})
```

La frontière est aléatoire. Avec seulement des parties chaînes, le message est envoyé avec `Content-Length` et peut être rejoué. Avec une partie fonction, il est diffusé en continu avec le codage par morceaux (*chunked*). Le script ci-dessus utilise `http.multipart.build(parts)`, qui renvoie
le contenu et le `Content-Type` avec sa frontière, pour parler à l’application sans socket.

## Aller plus loin

- [Diffuser du contenu HTTP](stream-http-content.md) : la question suivante. Une couverture est petite ; un catalogue entier ne l’est pas. Lire et
  écrire le contenu morceau par morceau.
- [Utiliser le client HTTP](use-the-http-client.md) : envoyer des formulaires et des fichiers à un autre service.
- [Servir du HTTP](serve-http.md) : où se règlent `max_content` et les autres limites du serveur.
- [Fixer les limites, les délais et TLS](../ship-it/http-limits-timeouts-and-tls.md) : les limites dont a besoin un serveur public.
- [Encoder et décoder du JSON](encode-and-decode-json.md) : le format que le reste de l’API utilise.
- [Le modèle HTTP](../down-to-the-network/http-model.md) : messages, champs et contenu sur le fil.
