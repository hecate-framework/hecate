---
description: Chaque propriété personnalisée du thème de hecate.doc qu’un projet peut redéfinir, ce qu’elle affecte et comment fournir ses propres polices.
hecate: "0.x"
lua: "5.5"
order: 4
source_revision: 2d1454139f302f0187359e251e0eada379cc6e0f
---

# Jetons de thème

Le thème de `hecate.doc` est une feuille de style construite sur des propriétés personnalisées (variables CSS). Un projet
change l’apparence de son site de documentation en les redéfinissant dans un fichier CSS, nommé par la clé de
configuration du site `stylesheet_path`. Cette page liste chaque propriété que vous pouvez redéfinir et ce qu’elle
affecte, pour hecate 0.x et Lua 5.5. Les clés de configuration elles-mêmes sont dans
[Documentation d’un projet](project-documentation.md).

## Où va le fichier {#where-the-file-goes}

1. Mettez le fichier CSS dans le répertoire `public/` de la racine de contenu, par exemple `public/my-theme.css`. La
   construction copie `public/` à la racine du site.
2. Nommez-le dans `site.lua` : `stylesheet_path = "my-theme.css"`. Le chemin est relatif à `public/`, se termine par
   `.css` et ne contient ni `..`, ni schéma, ni requête, ni segment caché. Un fichier manquant fait échouer la
   construction avant que quoi que ce soit soit écrit.
3. Le fichier est lié après la feuille de style du thème, sur chaque page : une règle de même spécificité l’emporte
   donc.

Seules les propriétés personnalisées sont une interface. Les noms de classes et le balisage des pages peuvent changer
d’une version à l’autre.

```css
:root {
  --earth: #c2410c;
  --serif: "Fira Sans", system-ui, sans-serif;
  --radius-md: 12px;
}
```

## Couleurs {#colours}

Les couleurs viennent en deux jeux : le jeu clair dans `:root`, et le jeu sombre. Le thème applique le jeu sombre quand
le système du lecteur le préfère et que le lecteur n’a pas choisi le clair, ou quand le lecteur a choisi le sombre avec
la bascule. Votre fichier doit redéfinir le jeu sombre aux deux mêmes endroits, faute de quoi les pages sombres gardent
les couleurs du thème :

```css
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) { --earth: #ff8a4c; }
}
:root[data-theme="dark"] { --earth: #ff8a4c; }
```

| Propriété | Ce qu’elle affecte |
|---|---|
| `--surface-100` | Fond de page, en-tête, navigation locale, et fond d’une entrée de barre latérale survolée ou courante. |
| `--surface-200` | Barre latérale, blocs de code, code en ligne, en-têtes de tableau, encadrés, avis et bouton de recherche. |
| `--surface-300` | Éléments en relief : cartes précédent et suivant, boutons de copie, menu de langue, boîte de recherche. |
| `--border` | Filets : en-tête, barre latérale, tableaux, traits au-dessus des titres de deuxième niveau, pied de page. |
| `--border-strong` | Cadres qui doivent rester visibles : boutons, bouton de recherche, cartes, barre d’une citation. |
| `--ink` | Texte courant et titres de troisième niveau. |
| `--ink-muted` | Texte secondaire : la ligne « écrit pour », plan, entrées de barre latérale, légendes. |
| `--moon` | Titre de page, titres de premier et deuxième niveaux, encadré de note. |
| `--earth` | L’accent : liens, page et section courantes, anneau de focus, boutons principaux, encadré d’astuce. |
| `--on-earth` | Texte sur un bouton `--earth` plein. |
| `--success` | Lignes insérées dans les différences colorées. |
| `--danger` | Lignes supprimées dans les différences colorées, encadrés d’avertissement et de mise en garde. |
| `--moonlight` | Déclarée par le kit de marque ; la feuille de style actuelle ne l’utilise pas. |

Gardez un rapport de contraste d’au moins 4,5:1 entre chaque couleur de texte et la surface sur laquelle elle est posée
(WCAG 2.2, 1.4.3), dans les deux jeux. La construction ne le vérifie pas.

### Coloration du code {#code-highlighting}

Le code coloré utilise huit propriétés, dans les deux jeux.

| Propriété | Ce qu’elle colore |
|---|---|
| `--hl-keyword` | Mots-clés, mots de stockage et noms de balises. |
| `--hl-string` | Chaînes. |
| `--hl-number` | Nombres et constantes. |
| `--hl-function` | Noms de fonctions. |
| `--hl-type` | Types et annotations de types. |
| `--hl-parameter` | Paramètres et noms d’attributs. |
| `--hl-escape` | Séquences d’échappement dans les chaînes. |
| `--hl-comment` | Commentaires, composés en italique. |

Les opérateurs, la ponctuation et les noms de propriétés prennent `--ink`.

Les diagrammes (Mermaid) sont dessinés à partir de `--surface-*`, `--ink`, `--ink-muted`, `--border-strong` et
`--earth`, et sont redessinés quand le jeu de couleurs change : ils suivent donc votre palette sans travail
supplémentaire.

## Polices {#fonts}

| Propriété | Ce qu’elle règle | Par défaut |
|---|---|---|
| `--serif` | Texte courant, titres, titre de la page d’accueil. | STIX Two Text |
| `--sans` | Texte d’interface : en-tête, barre latérale, plan, tableaux, boutons, titres d’encadrés, recherche. | Fira Sans |
| `--mono` | Blocs de code et code en ligne. | Fira Code |

Chacune est une liste `font-family` de CSS. Le thème déclare les familles qu’il fournit (STIX Two Text, Fira Sans, Fira
Code) : une liste peut donc nommer l’une d’elles pour un autre rôle : `--serif: "Fira Sans", sans-serif;` met le texte
courant en Fira Sans. Les tailles et les hauteurs de ligne ne sont pas des propriétés.

Pour utiliser vos propres fichiers de police, mettez-les dans `public/` et déclarez-les dans le même fichier CSS avec
`@font-face`. Un `url()` relatif est résolu par rapport au fichier CSS : avec `public/my-theme.css` et
`public/fonts/body.woff2` :

```css
@font-face {
  font-family: "Body";
  font-weight: 400 700;
  font-display: swap;
  src: url("fonts/body.woff2") format("woff2");
}
:root { --serif: "Body", Georgia, serif; --sans: "Body", system-ui, sans-serif; }
```

Vérifiez la licence de chaque police que vous fournissez ; la construction ne le fait pas. Deux choses restent
inchangées : le thème précharge toujours STIX Two Text et Fira Sans en graisse normale sur chaque page, de sorte qu’un
projet qui remplace les deux les télécharge pour rien, et les fichiers sont servis par votre hôte avec le type qu’il
choisit : servez donc `.woff2` en `font/woff2`. Sans aucun fichier de police, une liste de polices du système
fonctionne et ne coûte rien : `--sans: system-ui, sans-serif;`.

## Forme et mise en page {#shape-and-layout}

| Propriété | Ce qu’elle règle | Par défaut |
|---|---|---|
| `--radius-sm` | Rayon des coins des petits éléments : code en ligne, touches, entrées de liste, anneau de focus. | 2px |
| `--radius-md` | Rayon des coins des blocs : blocs de code, encadrés, cartes, boutons, boîtes de dialogue. | 4px |
| `--space-1`, `--space-2`, `--space-4`, `--space-6`, `--space-12` | L’échelle d’espacement des marges et du remplissage. | 4, 8, 16, 24, 48px |
| `--sidebar-width` | Largeur de la colonne de la barre latérale, et marge gauche du pied de page à côté d’elle. | 272px |
| `--header-height` | Hauteur de l’en-tête fixe, et décalage de tout ce qui se fixe en dessous. | 64px |
| `--local-nav-height` | Hauteur de la barre des boutons de plan et de barre latérale sur les écrans étroits. | 48px |

Un logo est affiché à 45 px de haut : gardez donc `--header-height` à 56px ou plus si vous en utilisez un.

## Ce qui n’est pas un jeton {#what-is-not-a-token}

- Les propriétés `--show-light`, `--show-dark`, `--show-light-inline`, `--show-dark-inline`, `--callout` et `--icon`
  appartiennent au thème : elles basculent le logo et l’icône de la bascule, et mettent en forme les encadrés. Ne les
  réglez pas.
- Les marques hecate ne sont jamais recolorées. La clé `logo_path` remplace le logo, et l’image est affichée telle
  quelle, jamais recolorée. La clé `favicon_path` remplace le favicon. Un élément hecate reste dans le site d’un
  projet : la bande de motif de la mise en page d’accueil (`layout: home`) ; un projet qui n’en veut pas évite cette
  mise en page.
- La barre d’accent de la page courante dans la barre latérale est facultative : réglez `sidebar_marker = true` dans
  `site.lua`. Sans cela, la page courante est signalée par une graisse plus forte et une teinte (`--surface-100`) :
  `--earth` n’y est donc pas utilisée.
- Les gabarits ne sont pas redéfinissables.

## Exemple {#example}

La documentation de l’exemple `hello`, `examples/hello/docs`, a sa propre palette dans les deux jeux, ses propres rayons
et sa propre largeur de barre latérale, la famille Inter pour le texte courant (fournie dans son `public/fonts/`), une
pile de polices à chasse fixe du système pour le code, et ses propres logo et favicon. Construisez-la avec
`lua examples/hello/build_docs.lua`.
