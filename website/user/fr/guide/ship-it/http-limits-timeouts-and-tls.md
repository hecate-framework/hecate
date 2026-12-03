---
description: Borner ce qu’un client peut faire retenir à votre serveur avec des limites et des délais, lire chaque valeur par défaut, et servir du HTTPS - ce qu’est un certificat, pourquoi un client lui fait confiance, et comment en donner un à l’étagère à livres.
order: 1
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Définir les limites, les délais et TLS du serveur HTTP

*Mon serveur va rencontrer l’internet. Comment empêcher un mauvais client de nuire aux autres, et comment servir du
HTTPS ?*

Sur votre machine, chaque client, c’est vous. Sur l’internet, un client peut être lent, énorme, silencieux ou hostile,
et votre serveur doit les servir tous avec la même mémoire et les mêmes descripteurs de fichier. Cette page fait deux
choses. D’abord elle explique les **limites et les délais** du serveur HTTP, chacun avec le problème qu’il évite, et les
règle pour l’étagère à livres. Ensuite elle explique **TLS**, le protocole derrière HTTPS, depuis zéro, et donne un
certificat à l’étagère à livres. Le code est le projet `examples/bookshelf-shipped`, qui prolonge celui de
[Valider les entrées avec des schémas](../make-it-serious/validate-with-schemas.md).

## 1. Pourquoi un serveur a besoin de limites

Un serveur retient quelque chose pour chaque client : une connexion (un descripteur de fichier, que le système
d’exploitation distribue en nombre limité), un tampon pour la requête qu’il lit, et une coroutine qui la sert. Si un
client peut faire retenir ces ressources au serveur aussi longtemps qu’il le veut, quelques clients suffisent à les
épuiser. Le serveur refuse alors aussi les clients honnêtes.

Trois sortes de clients en sont la cause, par malchance ou exprès :

- Le client **énorme** envoie plus que prévu : une tête avec mille champs d’en-tête, ou un corps de plusieurs gigaoctets.
- Le client **lent** envoie une requête un octet à la fois, ou en envoie la moitié puis se tait. Le serveur attend la
  suite, et la connexion reste prise. La forme la plus connue s’appelle *slowloris*.
- Le client **absent** cesse de lire la réponse, ou laisse une connexion ouverte sans jamais envoyer d’autre requête.

La défense est la même à chaque fois : mettre une borne à chaque étape de l’échange, pour qu’aucune étape ne puisse
durer ou grandir sans fin. Une **limite** borne une taille ou un nombre. Un **[délai](../../reference/glossary.md#concurrency)**
borne une durée en secondes.

```mermaid
flowchart TD
    A["connexion acceptée"] --> B["tête<br/>tailles, head_timeout"]
    B --> C["contenu<br/>max_content, content_timeout,<br/>request_timeout"]
    C --> D["votre action<br/>(aucune limite, voir section 4)"]
    D --> E["réponse<br/>write_timeout"]
    E --> F["attente de la requête suivante<br/>idle_timeout"]
    F --> B
```

L’image suit une connexion. Une [tête](../../reference/glossary.md#http) est la première partie d’une requête : la ligne
de départ et les champs d’en-tête, jusqu’à la ligne vide. Le contenu est le corps. Chaque étape a sa propre borne, parce
que chaque étape est attaquée différemment. Chaque option a une valeur par défaut, donc un serveur n’est jamais sans
bornes par accident.

> [!NOTE] Pour aller plus loin : pourquoi ces valeurs par défaut
> [Le modèle HTTP](../down-to-the-network/http-model.md#pourquoi-ces-valeurs-par-défaut) donne la raison de
> chaque valeur et ce que choisissent les serveurs courants. Cette page est la liste à partir de laquelle les régler.

## 2. Contre quoi protège chaque limite

Lisez cette partie une fois, avant la liste des options. Chaque paragraphe nomme une étape, le problème et les bornes.

**La tête.** Un client pourrait envoyer une tête de n’importe quelle taille. L’analyseur refuse une cible de requête de
plus de 8192 octets (réponse `414`), un nom ou une valeur de champ de plus de 8192 octets, plus de 100 champs, ou une
tête de plus de 65536 octets au total (réponse `431`). Et il donne à la tête une échéance : `head_timeout`, 60 secondes
du premier octet de la tête à sa fin. L’échéance couvre la tête entière, donc un client qui envoie un octet toutes les
quelques secondes ne la prolonge pas. C’est ce qui arrête un slowloris. Une tête est petite, donc un budget de temps
pour sa totalité est équitable.

**Le contenu.** `max_content` est le plus gros corps que le serveur accepte : 1 Mio par défaut (réponse `413`). Il est
petit exprès, pour qu’aucune route n’accepte des téléversements par accident. Une route qui en a besoin en demande plus.
Un corps peut être gros et lent pour de bonnes raisons, donc deux délais le traitent plus doucement qu’une tête.
`content_timeout` (60 secondes) est le plus long que le serveur attende entre deux lectures : un téléversement lent mais
régulier n’est pas coupé. `request_timeout` (300 secondes) plafonne l’échange entier, de la fin de la tête au dernier
octet du corps, pour qu’un client qui envoie un octet par minute finisse quand même. Les deux répondent `408`.

**L’attente entre deux requêtes.** Une connexion peut être réutilisée pour plusieurs requêtes (une
[connexion persistante](../../reference/glossary.md#http)). `idle_timeout` (75 secondes) ferme celle qui reste
silencieuse, sans réponse. Les connexions inactives retiennent des descripteurs pour rien.

**La réponse.** Un client qui cesse de lire fait attendre indéfiniment l’écriture du serveur. `write_timeout`
(60 secondes) ferme la connexion. `drain_timeout` (5 secondes) couvre un cas voisin : quand une action n’a pas lu tout le
corps, le serveur lit le reste pour réutiliser la connexion, et abandonne après ce délai.

**Le nombre de connexions.** `max_connections` n’a pas de valeur par défaut. Sans elle, la limite est celle des
descripteurs du processus, et `idle_timeout` et `head_timeout` libèrent les descripteurs des clients silencieux.
Réglez-la sur un serveur exposé à l’internet : environ 80 % de la limite de descripteurs (50000 avec `ulimit -n 65536`,
ou 800 avec le 1024 habituel). Relevez aussi la limite de descripteurs (`ulimit -n`, ou `LimitNOFILE` dans une unité
systemd). Une connexion au-delà de la limite attend dans la file d’attente (*backlog*), la file des connexions que le
noyau a acceptées et que le serveur n’a pas encore prises. `backlog` (128) en est la taille ; quand elle est pleine, les
clients suivants attendent puis échouent sur un délai. Il n’y a pas de `503`.

**La poignée de main TLS.** La section 5 explique la poignée de main. Ici, il suffit de savoir qu’un client qui en
commence une et reste en panne retient une place. `handshake_timeout` (10 secondes), `max_handshakes` (64 à la fois) et
`max_handshake_bytes` (65536 octets lus d’un client avant la fin de la poignée de main) la bornent.

### Les options, en une liste

Toutes les options sont des options de `hecate.http.Server`, données à une `Application` par son option `server`. Les
limites de l’analyseur vont dans une table `parser`. Avec la valeur par défaut et ce que reçoit le client quand la borne
est franchie :

- `parser.max_target_size` : 8192 octets, `414`.
- `parser.max_field_size` : 8192 octets, `431`.
- `parser.max_fields` : 100, `431`.
- `parser.max_head_size` : 65536 octets, `431`.
- `max_content` : 1048576 octets, `413`.
- `head_timeout` : 60 s, `408`.
- `content_timeout` : 60 s, `408`.
- `request_timeout` : 300 s, `408`.
- `idle_timeout` : 75 s, la connexion se ferme sans réponse.
- `write_timeout` : 60 s, la connexion se ferme.
- `drain_timeout` : 5 s, la connexion se ferme.
- `max_connections` : aucune, l’excédent attend dans la file d’attente.
- `backlog` : 128, le noyau refuse.
- `handshake_timeout` : 10 s, `max_handshakes` : 64, `max_handshake_bytes` : 65536, seulement avec `tls`.

Une borne franchie reçoit des [détails de problème](../../reference/glossary.md#http) quand il y a quelque chose à
répondre, puis la connexion se ferme. Une option inconnue, ou une valeur hors plage, lève une `ArgumentError` à la
création du serveur : une faute de frappe arrête donc le démarrage. `http.Server.DEFAULTS` contient les valeurs que le
serveur applique.

Deux détails sur les délais. Derrière un proxy inverse, donnez au proxy un délai de keep-alive amont plus court que
`idle_timeout`, pour que ce soit le proxy qui ferme une connexion inactive et qu’il ne réutilise jamais une connexion
que le serveur vient de fermer. Et le [pipelining](../../reference/glossary.md#http), plusieurs requêtes envoyées sans
attendre les réponses, n’a besoin d’aucune option : le serveur lit au plus 16 Kio à la fois, et seulement après avoir
répondu à chaque requête déjà analysée.

## 3. Régler les limites de l’étagère à livres {#3-set-the-limits-of-the-bookshelf}

Les limites relèvent du déploiement : un portable et un serveur ne veulent pas les mêmes nombres. L’étagère à livres ne
les écrit donc pas dans le code. Elle déclare une section `http` dans sa configuration, et un petit module transforme
cette section en options du serveur. Voici `src/bookshelf/serving.lua` :

<!-- example: examples/bookshelf-shipped/src/bookshelf/serving.lua -->
```lua
-- How the application listens: the keys of the `http` section of the
-- configuration, and the options of the HTTP server that they become.
local schema = require("hecate.schema")

local serving = {}

-- The keys that the deployment sets, with the values of development. The
-- limit on the content is tighter than the default of the server (1 MiB): a
-- book is a few hundred bytes.
serving.properties = {
  http = schema.default(schema.object({
    host = schema.default(schema.string(), "127.0.0.1"),
    port = schema.default(schema.integer({ minimum = 0, maximum = 65535 }), 8080),
    max_content = schema.default(schema.integer({ minimum = 1 }), 65536),
    max_connections = schema.optional(schema.integer({ minimum = 1 })),
    head_timeout = schema.default(schema.number({ exclusive_minimum = 0 }), 10),
    idle_timeout = schema.default(schema.number({ exclusive_minimum = 0 }), 60),
    -- Paths of two files; when present, the server speaks HTTPS.
    tls = schema.optional(schema.object({
      certificate_file = schema.string(),
      key_file = schema.string(),
    })),
  }), {}),
}

--- Reads a whole file, or raises an error that names it.
---@param path string
---@return string
local function read_file(path)
  local file, message = io.open(path, "rb")
  if file == nil then error("cannot read " .. tostring(message), 0) end
  local text = file:read("a")
  file:close()
  return text
end

--- The options of `hecate.http.Server` for a configuration.
---@param configuration hecate.config.Configuration
---@return hecate.http.ServerOptions
function serving.server_options(configuration)
  local http = configuration:get("http")
  local options = {
    host = http.host,
    port = http.port,
    max_content = http.max_content,
    max_connections = http.max_connections,
    head_timeout = http.head_timeout,
    idle_timeout = http.idle_timeout,
  }
  if http.tls ~= nil then
    options.tls = {
      cert_pem = read_file(http.tls.certificate_file),
      key_pem = read_file(http.tls.key_file),
    }
  end
  return options
end

return serving
```

Le module fait deux choses. `serving.properties` déclare les clés, avec un schéma chacune et une valeur par défaut pour
la machine de développement. `serving.server_options` lit la [configuration](../../reference/glossary.md#configuration)
et renvoie les options. L’étagère à livres accepte un corps de 64 Kio au plus, là où la valeur par défaut du serveur est
1 Mio : un livre fait quelques centaines d’octets, et une borne plus petite ne coûte rien. Le `main.lua` du projet passe
les options à l’`Application` :

<!-- example: examples/bookshelf-shipped/main.lua -->
```lua
-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory. Where it listens, its limits and its TLS files come from the
-- `http` section of the configuration (`HECATE_HTTP__PORT`, ...); the
-- number of worker processes from `server.workers`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local config = require("hecate.config")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

local configuration = config.load({ properties = serving.properties })
local app = bookshelf.application({
  configuration = configuration,
  server = serving.server_options(configuration),
})
reactor.run(function() app:serve() end)
```

Un déploiement règle une clé depuis un fichier de `config/` ou depuis une variable d’environnement. Le nom de la
variable est `HECATE_`, puis le chemin de la clé en majuscules avec deux tirets bas entre les parties :
`http.max_content` devient `HECATE_HTTP__MAX_CONTENT`, et `http.tls.key_file` devient `HECATE_HTTP__TLS__KEY_FILE`. Une
valeur erronée, comme un port 70000, arrête le démarrage avec un message qui nomme la clé.

> [!NOTE] Pour aller plus loin : les couches de la configuration
> [Configurer une application](../make-it-serious/configure-an-application.md) explique les couches (valeurs par
> défaut, fichiers, variables, fichiers de secrets), comment un secret reste hors des journaux, et comment lire une clé.

Le script `tour/limits.lua` montre les limites à l’œuvre. Il règle trois clés comme le ferait un déploiement, avec des
variables, démarre l’application sur un vrai port, et lui envoie trois requêtes. Lancez-le depuis le répertoire du
projet avec `hecate run tour/limits.lua`.

<!-- example: examples/bookshelf-shipped/tour/limits.lua -->
```lua
-- What the limits of the server do. The application listens on a real
-- port here, with the limits of the configuration below. Run it from the
-- project directory: `hecate run tour/limits.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local http = require("hecate.http")
local json = require("hecate.json")
local net = require("hecate.net")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- The `http` section, set the way a deployment sets it: by variables of the
-- environment. Port 0 lets the system choose a free port, and one worker
-- keeps the application in this process.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_HTTP__MAX_CONTENT = "120",
  HECATE_HTTP__HEAD_TIMEOUT = "1",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})
print(configuration:get("http.max_content"), configuration:get("http.head_timeout"))
-- Prints: 120	1

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local base = "http://127.0.0.1:" .. app:local_address().port
  local client <close> = http.Client()

  -- A body within the limit is served as usual.
  local added = client:post(base .. "/authors", { name = "Frank Herbert" })
  print(added.status, pretty(added:read_json()))
  -- Prints: 201	{
  --   "id": 1,
  --   "name": "Frank Herbert"
  -- }

  -- A body over 120 bytes is refused before the action runs.
  local too_big = client:post(base .. "/authors", { name = ("x"):rep(200) })
  print(too_big.status, too_big.fields:get("Content-Type"))
  -- Prints: 413	application/problem+json
  print(pretty(too_big:read_json()))
  -- Prints: {
  --   "detail": "The request content exceeds the limit of the server.",
  --   "status": 413,
  --   "title": "Content Too Large",
  --   "type": "about:blank"
  -- }

  -- A client that starts a request head and stops: after `head_timeout`
  -- (1 second here) the server answers 408 and closes the connection.
  local slow <close> = net.connect("127.0.0.1", app:local_address().port)
  slow:write("GET /books HTTP/1.1\r\nHost: bookshelf\r\n")
  local answer = assert(slow:read())
  print((answer:match("^[^\r\n]*")))
  -- Prints: HTTP/1.1 408 Request Timeout

  app:shutdown()
  reactor.join(running)
end)
```

La première requête ajoute un auteur normal, et la réponse est l’auteur avec son identifiant : rien n’a changé pour un
client qui se comporte bien. Remarquez la deuxième réponse. Le corps de 200 octets a franchi la limite de 120, donc le
serveur a répondu `413` sous forme de [détails de problème](../../reference/glossary.md#http) et l’action ne s’est
jamais exécutée : aucun auteur n’a été ajouté, et le `422` du schéma n’a même pas été nécessaire. La limite du serveur
est le premier mur, le schéma le second. La troisième requête est un slowloris en deux lignes : la tête commence et ne
finit jamais, et une seconde plus tard le serveur répond `408 Request Timeout` et ferme la connexion, au lieu
d’attendre indéfiniment.

## 4. Borner l’action vous-même

Le serveur borne l’échange, pas votre code. Il n’a pas de délai pour une action : une action qui ne rend jamais la main
retient sa connexion. Bornez les appels lents à l’intérieur de l’action, avec `reactor.deadline` :

```lua
action = function(request)
  return reactor.deadline(5, function()
    return catalogue.find_book(shelf, request.parameters.path.id)
  end)
end
```

Quand l’échéance expire, `reactor.deadline` lève `DeadlineExceededError`, et l’application répond un `500` générique.
Interceptez l’erreur vous-même pour répondre un `503` à la place.

> [!NOTE] Pour aller plus loin : échéances et annulation
> Une [échéance](../../reference/glossary.md#concurrency) est une borne absolue sur un calcul, un délai une borne
> relative. [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) montre comment elles
> s’emboîtent et comment un calcul annulé fait son nettoyage.

## 5. TLS depuis zéro

Tout ce qui précède protège le serveur. TLS protège la conversation.

### Le problème

Une requête HTTP traverse le réseau en clair, par des machines que vous ne contrôlez pas : le wifi d’un café, les
routeurs d’un fournisseur. N’importe qui sur le chemin peut faire trois choses. Il peut la **lire** (un mot de passe, un
jeton de session). Il peut la **modifier** (un autre montant dans un paiement). Et il peut **se faire passer pour le
serveur**, de sorte que le client parle à un imposteur. HTTPS est du HTTP transporté dans TLS (*Transport Layer
Security*), une couche qui donne au client trois garanties : la **confidentialité** (personne sur le chemin ne peut lire
l’échange), l’**intégrité** (personne ne peut le modifier sans que le destinataire le remarque) et l’**authentification**
(le client sait qu’il parle au vrai serveur).

### Les idées en quatre mots

TLS repose sur quelques idées, et vous pouvez l’utiliser sans les mathématiques.

- Une **paire de clés** est deux nombres qui vont ensemble : une *clé publique*, que vous donnez à tout le monde, et une
  *clé privée*, que vous gardez secrète. Ce que la clé publique chiffre, seule la clé privée l’ouvre. Ce que la clé
  privée signe, n’importe qui peut le vérifier avec la clé publique.
- Un **certificat** est un petit document qui dit « cette clé publique appartient au nom `books.example.com` ». Il dit
  aussi de quand à quand il est valide. C’est une déclaration, donc n’importe qui pourrait en écrire un. Ce qui lui
  donne de la valeur, c’est l’élément suivant.
- Une **autorité de certification** (CA) est une organisation qui signe des certificats, après avoir vérifié que le
  demandeur contrôle le nom. Let’s Encrypt en est une, gratuite. Une signature est une preuve : elle dit « moi,
  l’autorité, je certifie ceci ».
- Un **magasin de confiance** est la liste des autorités auxquelles un client croit : le système d’exploitation en
  fournit un, avec une centaine d’autorités environ. Le client fait confiance à un certificat quand une autorité de son
  magasin l’a signé, directement ou par une chaîne d’autorités intermédiaires.

Pourquoi cela marche : le serveur prouve qu’il détient la clé privée qui va avec le certificat. Le certificat lie cette
clé au nom. L’autorité, en qui le client a confiance, se porte garante du lien. Un imposteur ne peut pas obtenir un tel
certificat pour un nom qu’il ne contrôle pas.

### La poignée de main

Avant le premier octet HTTP, le client et le serveur exécutent une **poignée de main** (*handshake*). Elle a lieu une
fois par connexion.

```mermaid
sequenceDiagram
    participant C as client
    participant S as serveur
    C->>S: bonjour, le nom que je veux (books.example.com)
    S->>C: chaîne de certificats, et une preuve de la clé privée
    Note over C: la chaîne est-elle signée par une autorité de confiance ?<br/>le nom est-il le bon ? est-elle encore valide ?
    C->>S: le secret de cette connexion, scellé pour le serveur
    Note over C,S: les deux dérivent les mêmes clés de session
    C->>S: requête HTTP, chiffrée
    S->>C: réponse HTTP, chiffrée
```

Le client vérifie trois choses : la chaîne se termine à une autorité de son magasin de confiance, le certificat est
bien pour le nom demandé, et la date du jour est dans les dates de validité. Si l’une échoue, le client s’arrête avant
d’envoyer quoi que ce soit. Ensuite le client et le serveur conviennent de clés nouvelles que eux seuls connaissent, et
l’échange HTTP se poursuit chiffré sous ces clés.

### Ce dont le serveur a besoin

Deux choses, dont l’une est un secret.

- La **chaîne de certificats** : votre certificat, puis les certificats intermédiaires qui mènent à l’autorité, dans un
  fichier PEM (un format texte qui commence par `-----BEGIN CERTIFICATE-----`). L’autorité vous la donne.
- La **clé privée**, dans un fichier PEM aussi. **Gardez-la secrète.** Quiconque la détient peut se faire passer pour
  votre serveur. Ne donnez le fichier qu’au processus : mode `0600`, monté comme un secret par votre plateforme, jamais
  dans le dépôt, jamais dans une image.

### Un certificat pour le travail local

Pour un test, vous pouvez être votre propre autorité. Cette commande produit un certificat et une clé pour
`localhost`, valides 30 jours :

```sh
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 \
  -keyout server.key -out server.pem -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1"
```

Un certificat qui se signe lui-même n’inspire confiance à personne, donc il faut dire à un client de lui faire
confiance : `curl --cacert server.pem https://localhost:8443/`. Pour un vrai serveur, obtenez un certificat auprès d’une
autorité publique. Let’s Encrypt en délivre gratuitement, et des outils comme `certbot` ou le proxy inverse Caddy les
obtiennent et les renouvellent pour vous. Un certificat vit des mois, pas des années : prévoyez son renouvellement.

### Servir du HTTPS depuis l’étagère à livres

Avec les deux fichiers en main, donnez leurs chemins aux clés `tls` de la section `http`. Le serveur parle alors HTTPS
sur son port, et seulement HTTPS. Le script `tour/tls.lua` le fait avec les clés jetables des tests de `hecate.net`, et
appelle l’application avec deux clients. TLS a besoin du module TLS natif de `hecate.net` ; quand il manque, l’erreur
nomme la commande qui le construit.

<!-- example: examples/bookshelf-shipped/tour/tls.lua -->
```lua
-- The application over HTTPS. The certificate and the key are the throwaway
-- files of the tests of `hecate.net` (use your own, see the guide). Run it
-- from the project directory: `hecate run tour/tls.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local core = require("hecate.core")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."
local fixtures = here .. "/../../../packages/net/tests/fixtures/"

--- Reads a whole file.
local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("a")
  file:close()
  return text
end

-- The two files are named by the configuration, as a deployment names them.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_HTTP__TLS__CERTIFICATE_FILE = fixtures .. "server.pem",
  HECATE_HTTP__TLS__KEY_FILE = fixtures .. "server.key",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local url = "https://localhost:" .. app:local_address().port .. "/health"

  -- A client that trusts the authority that signed the certificate.
  local trusting <close> = http.Client({
    tls = { ca_pem = read(fixtures .. "ca.pem"), system_roots = false },
  })
  local health = trusting:get(url)
  print(health.status, json.encode(health:read_json()))
  -- Prints: 200	{"status":"ok"}

  -- A client that knows only the authorities of the operating system
  -- refuses the connection: nobody it trusts vouches for this certificate.
  local strict <close> = http.Client()
  local refused, failure = pcall(strict.get, strict, url)
  print(refused, core.name(failure))
  -- Prints: false	TlsError

  app:shutdown()
  reactor.join(running)
end)
```

Le premier client fait confiance à l’autorité qui a signé le certificat de test (`ca_pem`), et la réponse est la sonde
de santé, lue sur une connexion chiffrée. Remarquez le second client. Il ne fait confiance qu’aux autorités du système
d’exploitation, et personne dans cette liste ne se porte garant d’un certificat jetable, donc il refuse la connexion
avant d’envoyer une requête : une `TlsError`. Sous Linux sa `reason` est `untrusted_issuer` ; le vérificateur d’une autre plateforme formule le refus
autrement, donc le script n’affiche que ce qui vaut partout. Ce refus est tout l’intérêt de
TLS. Il n’y a pas d’option pour ignorer la vérification, exprès : un client qui accepte n’importe quel certificat ne
protège rien.

Une poignée de main qui échoue n’envoie rien au client. Le serveur journalise `http.Server: TLS handshake failed`, avec
l’adresse du pair et la classe de la raison, et rien d’autre ne sort. Chaque connexion exécute sa poignée de main dans
son propre calcul, jamais dans la boucle qui accepte, donc un client silencieux ne retient que sa propre place.

### Terminer TLS dans l’application, ou devant elle {#terminate-tls-in-the-application-or-in-front-of-it}

Deux conceptions fonctionnent, et vous pouvez choisir selon ce que vous exploitez déjà.

- **Dans l’application**, comme ci-dessus. Rien d’autre à déployer, et le trafic est chiffré de bout en bout. Vous gérez
  les fichiers de certificat et leur renouvellement, et vous redémarrez ou rechargez l’application pour charger un
  certificat renouvelé.
- **Dans un proxy inverse** (Caddy, nginx, le répartiteur de charge de votre cloud), qui possède le port public et les
  certificats et parle en HTTP simple à l’application par la boucle locale ou un réseau privé. Le proxy renouvelle les
  certificats tout seul, et l’application reste simple. [Livrer sur un serveur](deliver-to-a-server.md) et les pages
  Docker Compose utilisent cette conception.

### Le côté client

`http.Client` fait confiance aux autorités du système d’exploitation, et la vérification ne peut pas être désactivée.
Son option `tls` *s’ajoute* à cette confiance. `ca_pem` ajoute une autorité, pour une autorité privée comme la CA d’une
entreprise. `system_roots = false` ne fait confiance qu’à `ca_pem`. `cert_pem` et `key_pem` présentent un certificat
client, pour les services qui doivent authentifier leurs appelants (*TLS mutuel*). Le `connect_timeout` du client couvre
aussi la poignée de main.

> [!NOTE] Pour aller plus loin : confiance, certificats client et ALPN
> [Confiance TLS et valeurs de sécurité par défaut](../down-to-the-network/tls-trust-and-security.md) explique pourquoi
> hecate délègue au vérificateur du système d’exploitation et en quoi les plateformes diffèrent.
> [Client et serveur TLS](../down-to-the-network/tls-client-and-server.md) montre les appels de plus bas niveau, les
> certificats client côté serveur, et le choix du protocole applicatif (ALPN).

## Pour aller plus loin

- [Livrer sur un serveur](deliver-to-a-server.md) : la question suivante. Les limites et le certificat sont prêts :
  comment l’application arrive-t-elle sur un serveur Linux et y reste-t-elle en marche ?
- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : la même chose, dans un conteneur.
- [Service multiprocessus](multi-process-serving.md) : chaque worker construit son serveur à partir des mêmes options.
  Pourquoi un processus ne suffit pas, et comment plusieurs partagent un port.
- [Le modèle HTTP](../down-to-the-network/http-model.md) : pourquoi chaque limite existe, et ce que l’analyseur refuse
  par conception.
- [Utiliser le client HTTP](../handle-real-traffic/use-the-http-client.md) : l’autre côté de ces délais, et ses options
  de confiance.
- [Avant la mise en production](../make-it-serious/before-going-to-production.md) : la liste de contrôle qui range ces
  réglages parmi les autres.
