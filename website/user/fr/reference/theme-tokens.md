---
description: Chaque propriété personnalisée du thème de hecate.doc qu’un projet peut redéfinir, ce qu’elle affecte et comment fournir ses propres polices.
order: 4
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Jetons de thème

Cette page est pour vous si le site de documentation de votre projet doit ressembler à votre projet et non à hecate : vos
couleurs, vos polices, vos espacements. Elle liste chaque propriété que vous pouvez redéfinir et ce que chacune affecte.
Lisez-la avec un fichier CSS ouvert. Les autres façons de donner une identité à un site (le logo, le favicon, le marqueur
de la barre latérale) et les clés de configuration du site sont dans
[Documentation d’un projet](project-documentation.md).

Le thème de `hecate.doc` est une feuille de style construite sur des propriétés personnalisées (variables CSS). Un projet
change l’apparence de son site de documentation en les redéfinissant dans un fichier CSS, nommé par la clé de
configuration du site `stylesheet_path`.

```mermaid
flowchart TD
    T["Feuille de style du thème<br/>(déclare les jetons)"] --> M["Votre fichier CSS<br/>(public/my-theme.css)"]
    M --> P["Chaque page<br/>(votre fichier est lié en dernier)"]
    M --> C["Couleurs<br/>jeux clair et sombre"]
    M --> F["Polices<br/>trois familles"]
    M --> S["Forme et disposition<br/>rayons, espacements, largeurs"]
```

## Où va le fichier

1. Mettez le fichier CSS dans le répertoire `public/` de la racine de contenu, par exemple `public/my-theme.css`. La
   construction copie `public/` à la racine du site.
2. Nommez-le dans `site.lua` : `stylesheet_path = "my-theme.css"`. Le chemin est relatif à `public/`, se termine par
   `.css` et ne contient ni `..`, ni schéma, ni requête, ni segment caché. Un fichier manquant fait échouer la
   construction avant que quoi que ce soit ne soit écrit.
3. Le fichier est lié après la feuille de style du thème, sur chaque page : une règle de même spécificité l’emporte donc.

Seules les propriétés personnalisées sont une interface. Les noms de classes et le balisage des pages peuvent changer
d’une version à l’autre.

```css
:root {
  --earth: #c2410c;
  --serif: "Fira Sans", system-ui, sans-serif;
  --radius-md: 12px;
}
```

## Couleurs

Les couleurs viennent en deux jeux : le jeu clair dans `:root`, et le jeu sombre. Le thème applique le jeu sombre quand
le système du lecteur le préfère et que le lecteur n’a pas choisi le clair, ou quand le lecteur a choisi le sombre avec
le bouton de bascule. Votre fichier doit redéfinir le jeu sombre aux deux mêmes endroits, faute de quoi les pages
sombres gardent les couleurs du thème :

```css
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) { --earth: #ff8a4c; }
}
:root[data-theme="dark"] { --earth: #ff8a4c; }
```

- `--surface-100` : fond de page, en-tête, navigation locale, et fond d’une entrée de la barre latérale survolée ou
  courante.
- `--surface-200` : barre latérale, blocs de code, code en ligne, en-têtes de tableau, encadrés, avis et bouton de
  recherche.
- `--surface-300` : éléments en relief : cartes précédent et suivant, boutons de copie, menu des langues, boîte de
  dialogue de recherche.
- `--border` : filets : en-tête, barre latérale, tableaux, traits au-dessus des titres de deuxième niveau, pied de page.
- `--border-strong` : cadres qui doivent rester visibles : boutons, bouton de recherche, cartes, barre d’une citation.
- `--ink` : texte courant et titres de troisième niveau.
- `--ink-muted` : texte secondaire : la ligne « écrit pour », le plan, les entrées de la barre latérale, les légendes.
- `--moon` : titre de la page, titres de premier et de deuxième niveau, l’encadré de note.
- `--earth` : l’accent : liens, page et section courantes, anneau de focus, boutons principaux, l’encadré d’astuce.
- `--on-earth` : texte sur un bouton `--earth` plein.
- `--success` : lignes insérées dans les diffs colorés.
- `--danger` : lignes supprimées dans les diffs colorés, les encadrés d’avertissement et de mise en garde.
- `--moonlight` : déclarée par la charte graphique ; la feuille de style actuelle ne l’utilise pas.

Gardez un rapport de contraste d’au moins 4,5:1 entre chaque couleur de texte et la surface sur laquelle elle est posée
(WCAG 2.2, 1.4.3), dans les deux jeux. La construction ne le vérifie pas.

### Coloration syntaxique

Le code coloré utilise huit propriétés, dans les deux jeux.

- `--hl-keyword` colore les mots-clés, les mots de stockage et les noms de balises.
- `--hl-string` colore les chaînes.
- `--hl-number` colore les nombres et les constantes.
- `--hl-function` colore les noms de fonctions.
- `--hl-type` colore les types et les annotations de type.
- `--hl-parameter` colore les paramètres et les noms d’attributs.
- `--hl-escape` colore les séquences d’échappement dans les chaînes.
- `--hl-comment` colore les commentaires, composés en italique.

Les opérateurs, la ponctuation et les noms de propriétés prennent `--ink`.

Les diagrammes (Mermaid) sont dessinés à partir de `--surface-*`, `--ink`, `--ink-muted`, `--border-strong` et
`--earth`, et sont redessinés quand le jeu de couleurs change : ils suivent donc votre palette sans travail
supplémentaire.

## Polices

- `--serif` règle le texte courant, les titres et le titre de la page d’accueil. Par défaut : STIX Two Text.
- `--sans` règle le texte de l’interface : en-tête, barre latérale, plan, tableaux, boutons, titres d’encadrés,
  recherche. Par défaut : Fira Sans.
- `--mono` règle les blocs de code et le code en ligne. Par défaut : Fira Code.

Chacune est une liste CSS `font-family`. Le thème déclare les familles qu’il fournit (STIX Two Text, Fira Sans,
Fira Code), si bien qu’une liste peut nommer l’une d’elles pour un autre rôle : `--serif: "Fira Sans", sans-serif;`
règle le texte courant en Fira Sans. Les tailles et les hauteurs de ligne ne sont pas des propriétés.

Pour utiliser vos propres fichiers de police, mettez-les dans `public/` et déclarez-les dans le même fichier CSS avec
`@font-face`. Une `url()` relative est résolue par rapport au fichier CSS : avec `public/my-theme.css` et
`public/fonts/body.woff2` :

```css
@font-face {
  font-family: "Body";
  font-weight: 400 700;
  font-display: swap;
  src: url("fonts/body.woff2") format("woff2");
}
:root { --serif: "Body", Georgia, serif; --sans: "Body", system-ui, sans-serif; }
```

Vérifiez la licence de chaque police que vous fournissez ; la construction ne le fait pas. Deux choses restent ce
qu’elles sont : le thème précharge toujours STIX Two Text et Fira Sans en graisse normale sur chaque page, si bien qu’un
projet qui remplace les deux les télécharge pour rien, et les fichiers sont servis par votre hébergeur avec le type qu’il
choisit, donc servez `.woff2` en `font/woff2`. Sans aucun fichier de police, une liste de polices système fonctionne et
ne coûte rien : `--sans: system-ui, sans-serif;`.

## Forme et disposition

- `--radius-sm` règle le rayon des coins des petits éléments : code en ligne, touches, entrées de liste, anneau de
  focus. Par défaut : 2px.
- `--radius-md` règle le rayon des coins des blocs : blocs de code, encadrés, cartes, boutons, boîtes de dialogue. Par
  défaut : 4px.
- `--space-1`, `--space-2`, `--space-4`, `--space-6`, `--space-12` règlent l’échelle d’espacement des marges et des
  remplissages. Par défaut : 4, 8, 16, 24, 48px.
- `--sidebar-width` règle la largeur de la colonne de la barre latérale, et la marge gauche du pied de page à côté
  d’elle. Par défaut : 272px.
- `--header-height` règle la hauteur de l’en-tête fixe, et le décalage de tout ce qui reste collé en dessous. Par défaut :
  64px.
- `--local-nav-height` règle la hauteur de la barre des boutons du plan et de la barre latérale sur les écrans étroits.
  Par défaut : 48px.

Un logo est affiché à 45 px de haut : gardez donc `--header-height` à 56px ou plus si vous en utilisez un.

## Ce qui n’est pas un jeton

- Les propriétés `--show-light`, `--show-dark`, `--show-light-inline`, `--show-dark-inline`, `--callout` et `--icon`
  appartiennent au thème : elles commutent le logo et l’icône de bascule, et mettent en forme les encadrés. Ne les
  définissez pas.
- Les marques de hecate ne sont jamais recolorées. La clé `logo_path` remplace le logo, et l’image est affichée telle
  quelle, jamais recolorée. La clé `favicon_path` remplace le favicon. Un élément de hecate subsiste dans le site d’un
  projet : la bande de motif de la disposition d’accueil (`layout: home`) ; un projet qui n’en veut pas évite cette
  disposition.
- La barre d’accent de la page courante dans la barre latérale est facultative : définissez `sidebar_marker = true` dans
  `site.lua`. Sans elle, la page courante est signalée par une graisse plus forte et une teinte (`--surface-100`) :
  `--earth` n’y est donc pas utilisée.
- Les gabarits ne sont pas redéfinissables.

## Exemple

La documentation de l’exemple `hello`, `examples/hello/docs`, a sa propre palette dans les deux jeux, ses propres rayons
et sa propre largeur de barre latérale, la famille Inter pour le texte courant (fournie dans son `public/fonts/`), une
pile monospace système pour le code, et son propre logo et son propre favicon. Construisez-la avec
`lua examples/hello/build_docs.lua`.

## Pour aller plus loin

- [Documentation d’un projet](project-documentation.md) : les clés de configuration du site, les pages générées, et le
  logo, le favicon et le marqueur de la barre latérale qui complètent l’identité d’un site.
- [La commande `hecate`](cli.md) : `hecate doc build`, qui construit le site que vous venez de mettre en forme.
- [Anatomie d’un projet](../guide/start/anatomy-of-a-project.md) : où se place le répertoire `docs` parmi les fichiers
  d’un projet.
