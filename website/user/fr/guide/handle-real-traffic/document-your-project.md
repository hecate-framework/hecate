---
description: Écrire et publier la documentation de votre propre projet avec hecate doc - un site pour les personnes qui appellent votre API et un pour l’équipe qui la maintient, construits à partir de Markdown et de vos annotations, avec le même thème que ce site, sous forme de simples fichiers que vous pouvez héberger n’importe où.
order: 9
source_hash: af20cc79955fc380
---

# Documenter votre projet

*La bibliothèque fonctionne. Comment la documenter, pour ceux qui l’utilisent et pour ceux qui la maintiennent, avec les outils que j’ai déjà ?*

Ce site est construit par `hecate.doc`, un générateur de sites statiques livré avec le cadre applicatif. Le même outil construit la documentation de *votre* projet : vous écrivez du Markdown, il ajoute la navigation, la recherche, un thème avec un mode clair et un mode sombre, et la référence générée. La sortie est constituée de simples fichiers, que vous pouvez ouvrir depuis un dossier ou héberger n’importe où. Cette page mène la bibliothèque de l’absence de documentation à deux sites. Le code est le projet `examples/bookshelf-traffic`. La liste exacte des options se trouve dans la page de référence
[Documentation de projet](../../reference/project-documentation.md), que cette page ne répète pas.

## Deux lecteurs, deux sites

Qui lit la documentation de la bibliothèque ? Deux sortes de personnes, qui veulent des choses différentes.

- L’**utilisateur** est un développeur qui appelle l’API : quelles routes existent, comment envoyer une couverture, ce que signifie une erreur.
- Le **mainteneur** est un développeur de la bibliothèque elle-même : comment le code est organisé, pourquoi une décision a été prise, comment
  publier une version.

Les mélanger rend les deux malheureux, c’est pourquoi `hecate.doc` les garde séparés. Une **audience** est la sorte de lecteur pour laquelle un site de documentation est écrit, et chaque audience est un arbre de contenu à part, construit dans son propre
[site de documentation](../../reference/glossary.md#documentation) (*documentation site*). Deux audiences sont deux sites, jamais un site en deux
parties. Une page n’a pas de clé d’audience : son audience est l’arbre dans lequel elle se trouve.

```mermaid
flowchart TD
    G["docs/"] --> U["user/en/*.md"]
    G --> M["maintainer/en/*.md"]
    G --> S["site.lua<br/>titre, thème"]
    U --> UD["dist/user/<br/>site pour les appelants"]
    M --> MD["dist/maintainer/<br/>site pour l'équipe"]
```

## Écrire les pages

Une page est un fichier Markdown avec un court en-tête, le front matter, entre des lignes de trois tirets. Le titre de la page est son
premier titre `#`. Voici la disposition de la bibliothèque.

```text
docs/
  site.lua                       title, description, theme: one file for the project
  user/
    en/index.md                  the home page of the user site
    en/guide/cover-images.md
  maintainer/
    en/index.md                  the home page of the maintainer site
    en/architecture.md
    public/                      static files (a logo, a stylesheet) of this site
```

Chaque arbre est organisé comme un site simple : un répertoire par langue (`en` est la langue par défaut), et `public/` pour les fichiers qui sont
copiés tels quels. Chaque arbre a besoin de sa propre page d’accueil, `index.md`.

Le front matter d’une page a deux clés que vous écrirez toujours : `description`, le résumé en une ligne qui apparaît dans la
recherche et dans les aperçus de liens, et `order`, la position de la page dans sa barre latérale. Une clé `title` remplace le titre dans la
navigation seulement. Une page qui n’est pas prête porte `draft: true` : la construction l’exclut de toutes les sorties, vous pouvez donc la valider et la publier plus tard en supprimant la clé.

```text
---
description: Send the cover image of a book with a multipart request and read what the API kept.
order: 1
---

# Upload a cover image
```

Le corps est du CommonMark avec les extensions habituelles : tableaux, code délimité avec coloration, listes de tâches. Deux ajouts aident un
vrai guide. Les encadrés s’écrivent `> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]` ou `> [!CAUTION]`, et un bloc délimité
marqué `mermaid` est dessiné comme un diagramme, c’est ainsi que la page mainteneur de la bibliothèque montre ses modules. Le HTML brut n’est
pas pris en charge : il est affiché comme du texte. Écrivez les liens vers d’autres pages comme des chemins relatifs vers le fichier `.md`
(`[Upload a cover](guide/cover-images.md)`) ; la construction les vérifie, si bien qu’un lien cassé est un problème et non une surprise.

Le seul fichier que tout le projet partage est `docs/site.lua`, un fichier Lua qui renvoie une table de données, sans code.

<!-- example: examples/bookshelf-traffic/docs/site.lua -->
```lua
-- Site configuration of the documentation, read by `hecate doc build`
-- (data only).
return {
  title = "bookshelf",
  description = "The documentation of bookshelf.",
  base_path = "/",
}
```

Seul `title` est obligatoire. `base_path` sert aux adresses absolues (le plan du site et les liens canoniques) ; les liens
entre pages restent relatifs, si bien que la sortie s’ouvre depuis le système de fichiers.

## Dire au projet où est sa documentation

Le manifeste de projet `hecate.project.lua` a une section `doc` avec la disposition conventionnelle. Un projet créé par
`hecate new` l’a déjà.

<!-- example: examples/bookshelf-traffic/hecate.project.lua -->
```lua
return {
  name = "bookshelf",
  version = "0.1.0",
  lua = "5.5",
  dependencies = {
    hecate = "~> 0.1",
  },
  -- `hecate doc build`: the conventional layout (guides in docs/, sources in
  -- src/, the sites in docs/dist/).
  doc = {
    guides_dir = "docs",
    output_dir = "docs/dist",
    sources_dir = "src",
    package_name = "bookshelf",
  },
  contract = { title = "bookshelf", version = "0.1.0" },
}
```

`guides_dir` est la racine des arbres, `output_dir` est l’endroit où les sites sont écrits, `sources_dir` est l’endroit où se trouvent les sources Lua,
et `package_name` demande une **référence de code** (*code reference*), que « Ce que `hecate doc` écrit pour vous » explique.

## Construire

La commande construit les sites.

```sh
hecate doc build --audience=user --audience=maintainer
```

Par défaut, seul le site mainteneur est construit : une audience que vous ne listez pas n’est pas construite, et ce n’est pas une erreur. Une
audience listée dont l’arbre n’existe pas est signalée, avec le fichier à ajouter. `--output` change le répertoire. Comme le
manifeste a un `package_name`, la commande lance LuaLS et **demande d’abord**, pour une raison que la même section donne. Répondez par
`--yes` dans un script de confiance, comme une tâche d’intégration continue.

La même construction est une fonction, que la commande appelle, et le script `tour/documentation.lua` l’utilise directement,
dans un répertoire temporaire. Lancez-le avec `hecate run tour/documentation.lua`.

<!-- example: examples/bookshelf-traffic/tour/documentation.lua -->
```lua
-- Builds the two documentation sites of this project, as `hecate doc build`
-- does, into a temporary directory. Run it from the project directory:
-- `hecate run tour/documentation.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local doc = require("hecate.doc")
local reactor = require("hecate.reactor")
local uv = require("luv")

-- The project directory: where this script lives, one level up.
local here = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

reactor.run(function()
  local files = doc.SystemFileSystem()
  local output = assert(uv.fs_mkdtemp(uv.os_tmpdir():gsub("\\", "/") .. "/bookshelf-docs-XXXXXX"))
  local report = doc.generate_project_documentation({
    project_dir = here,
    audiences = { "user", "maintainer" },
    output_dir = output,
    fail_on_problems = true,
  })
  print(#report.problems, #report.sites)
  -- Prints: 0	2

  -- One site per audience, each with its own pages.
  local pages = {}
  local function walk(directory, relative)
    for _, entry in ipairs(files:list(directory) or {}) do
      local path = relative .. "/" .. entry.name
      if entry.is_directory then
        walk(directory .. "/" .. entry.name, path)
      elseif entry.name == "index.html" and path:find("^/%a+/en/") then
        pages[#pages + 1] = path:sub(2)
      end
    end
  end
  walk(output, "")
  table.sort(pages)
  for _, page in ipairs(pages) do print(page) end
  -- Prints: maintainer/en/architecture/index.html
  -- maintainer/en/index.html
  -- user/en/guide/cover-images/index.html
  -- user/en/index.html
  files:remove_tree(output)
end)
```

Le premier affichage est le rapport : aucun problème, deux sites. `fail_on_problems = true` fait de tout problème une erreur au lieu d’une
ligne du rapport, ce que vous voulez dans une tâche d’intégration continue : un lien cassé fait échouer la construction. Les lignes suivantes sont les pages des
deux sites, un `index.html` par page, un arbre par audience. Les deux sites ne partagent ni page ni index de recherche. Le site
`maintainer` a la page d’architecture avec son diagramme, et le site `user` le guide des couvertures.

La sortie n’est constituée que de fichiers statiques : HTML, un fichier de script pour la recherche, le thème et `404.html`. Il n’y a aucun serveur à lancer.
Ouvrez `docs/dist/user/en/index.html` dans un navigateur, ou copiez le dossier vers n’importe quel hébergeur web.

## Ce que `hecate doc` écrit pour vous

En plus des pages que vous écrivez, la construction génère des pages à partir de ce que votre projet sait déjà. Une page générée est marquée
comme telle (`generated: true` et un avis), est remplacée à chaque construction, et n’est jamais modifiée à la main.

- **La référence de configuration.** Une entrée par clé de configuration, à partir du schéma de la configuration de votre
  application. Elle va dans l’arbre mainteneur. Les secrets n’affichent jamais leur valeur par défaut. Sans application, il n’y a pas une telle
  page ; `hecate doc build` construit pour vous l’application de votre projet quand son module a une fonction `application`,
  comme celui de la bibliothèque.
- **La référence de code.** Une page par module, classe et fonction de votre projet, à partir des annotations LuaLS de vos
  sources (`---@class`, `---@param`, `---@return`) : la même référence que celle de ce site. Les symboles publics vont dans l’arbre
  utilisateur, et les internes (modules nommés `*.internal`, classes `private` et `package`) dans l’arbre mainteneur.
- **La page des licences.** Les rocks de votre arbre installé avec leurs licences, sur demande (`licences_page`).
- **`llms.txt`.** Avec `generate_llms_txt = true` dans `site.lua`, la construction écrit `llms.txt` et `llms-full.txt`, qui
  aident les modèles de langage à lire votre documentation. C’est désactivé par défaut.

> [!WARNING] La référence de code lance LuaLS, et LuaLS exécute du code
> Un greffon déclaré par toute configuration LuaLS qu’il atteint (`.luarc.json`, `.vscode/settings.json`) est exécuté avec un accès complet aux
> fichiers et aux commandes, sous l’identité de l’utilisateur qui lance la construction. Ne demandez une référence de code que pour un projet que vous contrôlez. C’est
> pourquoi `hecate doc build` avertit et demande avant de démarrer.

Le générateur ne produit aucune référence d’API HTTP. Le contrat OpenAPI est la documentation de l’API HTTP : l’application
le sert et `hecate contract export` l’écrit (voir
[Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md)). Un visualiseur tel que Swagger UI est votre
propre câblage, par exemple un conteneur à côté de l’application (voir
[Rendre le contrat avec Docker Compose](../ship-it/render-the-contract-with-docker-compose.md)). La référence de code
documente les modules Lua et aucune route.

## Lui donner votre apparence

Le thème est celui de ce site, en variante claire et sombre. Trois clés de `site.lua` désignent des fichiers de `public/`.

- `logo_path` remplace le logo, sous forme de chemin ou de paire `{ light, dark }`.
- `favicon_path` remplace l’icône du site, un fichier `.svg`, `.png` ou `.ico`.
- `stylesheet_path` est un fichier CSS chargé après le thème. Il redéfinit les propriétés personnalisées du thème : couleurs, coloration
  du code, les trois familles de polices, rayons, espacements et largeur de la barre latérale.

`sidebar_marker` dessine une barre d’accent à gauche de la page courante. Les marques de hecate ne sont jamais recolorées, et les gabarits
ne peuvent pas être redéfinis. [Jetons de thème](../../reference/theme-tokens.md) liste chaque propriété.

## Traduire, relier, publier

**Langues.** Ajoutez une langue à `site.lua` et un répertoire à côté de `en/`. Une page manquante dans une autre langue est construite à partir de la
langue par défaut, avec un avis visible, ce qui vous permet de traduire progressivement.

**Liens entre les deux sites.** Le constructeur ne peut pas vérifier un lien d’un site vers l’autre : c’est un lien ordinaire. Écrivez
une URL absolue, ou un chemin relatif, que le navigateur lit à partir du fichier de sortie et non du fichier source : la page
`guide/a.md` du site mainteneur est écrite dans `maintainer/en/guide/a/index.html`, donc la page utilisateur `guide/` est
`../../../../user/en/guide/index.html`.

**Publication.** La sortie est statique, donc n’importe quel hébergeur statique convient. `hecate generate workflow docs-pages` écrit un
workflow GitHub Actions qui construit le site et le publie sur GitHub Pages à chaque poussée sur la branche par défaut, et
`hecate generate workflow ci --doc` ajoute `doc build` à votre intégration continue.

## Aller plus loin

- [Documentation de projet](../../reference/project-documentation.md) : la référence. Chaque option de
  `generate_project_documentation`, chaque clé de `site.lua`, les points d’extension du thème et les fichiers llms.
- [Jetons de thème](../../reference/theme-tokens.md) : chaque propriété CSS que vous pouvez redéfinir.
- [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) : la documentation de l’API HTTP
  elle-même.
- [Avant de passer en production](../make-it-serious/before-going-to-production.md) : ce qu’il faut vérifier une fois la documentation
  publiée et l’application prête.
- [Livrer sur un serveur](../ship-it/deliver-to-a-server.md) : la partie suivante du guide. La bibliothèque est construite et
  documentée ; placez-la là où ses utilisateurs peuvent l’atteindre.
