---
description: Every custom property of the hecate.doc theme that a project can override, what it affects, and how to ship its own fonts.
order: 4
---

# Theme tokens

This page is for you if the documentation site of your project should look like your project and not like hecate: your
colours, your fonts, your spacing. It lists every property you can override and what each one affects. Read it with a
CSS file open. The other ways to give a site its identity (the logo, the favicon, the sidebar marker) and the site
configuration keys are in [Project documentation](project-documentation.md).

The theme of `hecate.doc` is one stylesheet built on custom properties (CSS variables). A project changes the look of its
documentation site by overriding them in one CSS file, named by the site configuration key `stylesheet_path`.

```mermaid
flowchart TD
    T["Theme stylesheet<br/>(declares the tokens)"] --> M["Your CSS file<br/>(public/my-theme.css)"]
    M --> P["Every page<br/>(your file is linked last)"]
    M --> C["Colours<br/>light and dark sets"]
    M --> F["Fonts<br/>three families"]
    M --> S["Shape and layout<br/>radii, spacing, widths"]
```

## Where the file goes

1. Put the CSS file in the `public/` directory of the content root, for example `public/my-theme.css`. The build copies
   `public/` to the root of the site.
2. Name it in `site.lua`: `stylesheet_path = "my-theme.css"`. The path is relative to `public/`, ends with `.css`, and has no `..`,
   scheme, query or hidden segment. A file that is missing fails the build before anything is written.
3. The file is linked after the stylesheet of the theme, on every page, so a rule of the same specificity wins.

Only custom properties are an interface. The class names and the markup of the pages can change between versions.

```css
:root {
  --earth: #c2410c;
  --serif: "Fira Sans", system-ui, sans-serif;
  --radius-md: 12px;
}
```

## Colours

Colours come in two sets: the light set in `:root`, and the dark set. The theme applies the dark set when the reader's
system prefers it and the reader has not chosen light, or when the reader chose dark with the toggle. Your file must
override the dark set in the same two places, or the dark pages keep the colours of the theme:

```css
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) { --earth: #ff8a4c; }
}
:root[data-theme="dark"] { --earth: #ff8a4c; }
```

- `--surface-100`: page background, header, local navigation, and the background of a hovered or current sidebar entry.
- `--surface-200`: sidebar, code blocks, inline code, table headers, callouts, notices and the search button.
- `--surface-300`: raised elements: previous and next cards, copy buttons, the language menu, the search dialog.
- `--border`: hairlines: header, sidebar, tables, rules above second-level headings, footer.
- `--border-strong`: frames that must stay visible: buttons, the search button, cards, the bar of a quotation.
- `--ink`: body text and third-level headings.
- `--ink-muted`: secondary text: the "written for" line, outline, sidebar entries, captions.
- `--moon`: page title, first- and second-level headings, the note callout.
- `--earth`: the accent: links, the current page and section, the focus ring, primary buttons, the tip callout.
- `--on-earth`: text on a filled `--earth` button.
- `--success`: inserted lines in highlighted diffs.
- `--danger`: deleted lines in highlighted diffs, the warning and caution callouts.
- `--moonlight`: declared by the brand kit; the current stylesheet does not use it.

Keep a contrast ratio of at least 4.5:1 between each text colour and the surface it is set on (WCAG 2.2, 1.4.3), in both
sets. The build does not check it.

### Code highlighting

Highlighted code uses eight properties, in both sets.

- `--hl-keyword` colours keywords, storage words and tag names.
- `--hl-string` colours strings.
- `--hl-number` colours numbers and constants.
- `--hl-function` colours function names.
- `--hl-type` colours types and type annotations.
- `--hl-parameter` colours parameters and attribute names.
- `--hl-escape` colours escape sequences in strings.
- `--hl-comment` colours comments, set in italic.

Operators, punctuation and property names take `--ink`.

Diagrams (Mermaid) are drawn from `--surface-*`, `--ink`, `--ink-muted`, `--border-strong` and `--earth`, and are drawn
again when the colour set changes, so they follow your palette without further work.

## Fonts

- `--serif` sets the body text, the headings and the title of the home page. Default: STIX Two Text.
- `--sans` sets the interface text: header, sidebar, outline, tables, buttons, callout titles, search. Default: Fira Sans.
- `--mono` sets code blocks and inline code. Default: Fira Code.

Each is a CSS `font-family` list. The theme declares the families it ships (STIX Two Text, Fira Sans, Fira Code), so a
list can name one of them for another role: `--serif: "Fira Sans", sans-serif;` sets the body in Fira Sans. Sizes and
line heights are not properties.

To use your own font files, put them in `public/` and declare them in the same CSS file with `@font-face`. A relative
`url()` is resolved against the CSS file, so with `public/my-theme.css` and `public/fonts/body.woff2`:

```css
@font-face {
  font-family: "Body";
  font-weight: 400 700;
  font-display: swap;
  src: url("fonts/body.woff2") format("woff2");
}
:root { --serif: "Body", Georgia, serif; --sans: "Body", system-ui, sans-serif; }
```

Check the licence of every font you ship; the build does not. Two things stay as they are: the theme still preloads
STIX Two Text and Fira Sans in regular weight on each page, so a project that replaces both downloads them for nothing,
and the files are served by your host with the type it chooses, so serve `.woff2` as `font/woff2`. Without any font file,
a system font list works and costs nothing: `--sans: system-ui, sans-serif;`.

## Shape and layout

- `--radius-sm` sets the corner radius of small elements: inline code, keys, list entries, the focus ring. Default: 2px.
- `--radius-md` sets the corner radius of blocks: code blocks, callouts, cards, buttons, dialogs. Default: 4px.
- `--space-1`, `--space-2`, `--space-4`, `--space-6`, `--space-12` set the spacing scale of margins and padding. Default: 4, 8, 16, 24, 48px.
- `--sidebar-width` sets the width of the sidebar column, and the left margin of the footer beside it. Default: 272px.
- `--header-height` sets the height of the sticky header, and the offset of everything that sticks below it. Default: 64px.
- `--local-nav-height` sets the height of the bar of the outline and sidebar buttons on narrow screens. Default: 48px.

A logo is shown at 45 px high, so keep `--header-height` at 56px or more if you use one.

## What is not a token

- The properties `--show-light`, `--show-dark`, `--show-light-inline`, `--show-dark-inline`, `--callout` and `--icon`
  belong to the theme: they switch the logo and the toggle icon, and style callouts. Do not set them.
- The hecate marks are never recoloured. The `logo_path` key replaces the logo, and the image is shown as it is, never
  recoloured. The `favicon_path` key replaces the favicon. One hecate asset remains in a project site: the pattern strip of the
  home layout (`layout: home`); a project that does not want it avoids that layout.
- The accent bar of the current page in the sidebar is opt-in: set `sidebar_marker = true` in `site.lua`. Without it
  the current page is shown by a stronger weight and a tint (`--surface-100`), so `--earth` is not used there.
- Templates are not overridable.

## Example

The documentation of the `hello` example, `examples/hello/docs`, has its own palette in both sets, its own radii and
sidebar width, the Inter family for the body (shipped in its `public/fonts/`), a system monospace stack for code, and its own logo
and favicon. Build it with
`lua examples/hello/build_docs.lua`.

## Going further

- [Project documentation](project-documentation.md): the site configuration keys, the generated pages, and the logo,
  favicon and sidebar marker that complete the identity of a site.
- [The `hecate` command](cli.md): `hecate doc build`, which builds the site you just styled.
- [Anatomy of a project](../guide/start/anatomy-of-a-project.md): where the `docs` directory sits among the files of a project.
