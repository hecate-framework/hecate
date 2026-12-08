---
description: Write and publish the documentation of your own project with hecate doc - one site for the people who call your API and one for the team who maintains it, built from Markdown and from your annotations, with the same theme as this site, as plain files you can host anywhere.
order: 9
---

# Document your project

*The bookshelf works. How do I document it, for the people who use it and for the people who maintain it, with the tools I already have?*

This site is built by `hecate.doc`, a static site generator that ships with the framework. The same tool builds the
documentation of *your* project: you write Markdown, it adds the navigation, the search, a theme with a light and a dark
mode, and the generated reference. The output is plain files, so you can open them from a folder or host them anywhere.
This page takes the bookshelf from no documentation to two sites. The code is the project
`examples/bookshelf-traffic`. The exact list of options is in the reference page
[Project documentation](../../reference/project-documentation.md), which this page does not repeat.

## Two readers, two sites

Who reads the documentation of the bookshelf? Two kinds of people, who want different things.

- The **user** is a developer who calls the API: what routes exist, how to upload a cover, what an error means.
- The **maintainer** is a developer of the bookshelf itself: how the code is organised, why a decision was made, how to
  release.

Mixing them makes both unhappy, so `hecate.doc` keeps them apart. An **audience** is the kind of reader a documentation
site is written for, and each audience is a content tree of its own, built into its own
[documentation site](../../reference/glossary.md#documentation). Two audiences are two sites, never one site with two
parts. A page has no audience key: its audience is the tree it lies in.

```mermaid
flowchart TD
    G["docs/"] --> U["user/en/*.md"]
    G --> M["maintainer/en/*.md"]
    G --> S["site.lua<br/>title, theme"]
    U --> UD["dist/user/<br/>site for callers"]
    M --> MD["dist/maintainer/<br/>site for the team"]
```

## Write the pages

A page is a Markdown file with a short header, the front matter, between lines of three dashes. The page title is its
first `#` heading. This is the layout of the bookshelf.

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

Each tree is laid out like a plain site: one directory per locale (`en` is the default), and `public/` for files that are
copied as they are. Each tree needs its own home page, `index.md`.

The front matter of a page has two keys that you will always write: `description`, the one-line summary that appears in
search and in link previews, and `order`, the position of the page in its sidebar. A `title` key overrides the title in the
navigation only. A page that is not ready carries `draft: true`: the build leaves it out of every output, so you can commit it and publish it later by deleting the key.

```text
---
description: Send the cover image of a book with a multipart request and read what the API kept.
order: 1
---

# Upload a cover image
```

The body is CommonMark with the usual extensions: tables, fenced code with highlighting, task lists. Two additions help a
real guide. Callouts are written `> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]` or `> [!CAUTION]`, and a fenced
block marked `mermaid` is drawn as a diagram, which is how the maintainer page of the bookshelf shows its modules. Raw HTML is
not supported: it is shown as text. Write links to other pages as relative paths to the `.md` file
(`[Upload a cover](guide/cover-images.md)`); the build checks them, so a broken link is a problem and not a surprise.

The one file that the whole project shares is `docs/site.lua`, a Lua file that returns a table of data, no code.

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

Only `title` is required. `base_path` is used for absolute addresses (the sitemap and the canonical links); the links
between pages stay relative, so the output opens from the file system.

## Tell the project where its documentation is

The project manifest `hecate.project.lua` has a `doc` section with the conventional layout. A project created by
`hecate new` already has it.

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

`guides_dir` is the root of the trees, `output_dir` is where the sites are written, `sources_dir` is where the Lua sources
are, and `package_name` asks for a **code reference**, which "What `hecate doc` writes for you" explains.

## Build

The command builds the sites.

```sh
hecate doc build --audience=user --audience=maintainer
```

By default only the maintainer site is built: an audience that you do not list is not built, and that is no error. A
listed audience whose tree does not exist is reported, with the file to add. `--output` changes the directory. Because the
manifest has a `package_name`, the command runs LuaLS and **asks first**, for a reason that the same section gives. Answer with
`--yes` in a script that you trust, such as a CI job.

The same build is a function, which is what the command calls, and the script `tour/documentation.lua` uses it directly,
into a temporary directory. Run it with `hecate run tour/documentation.lua`.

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

The first print is the report: no problems, two sites. `fail_on_problems = true` makes any problem an error instead of a
line in the report, which is what you want in a CI job: a broken link fails the build. The next lines are the pages of the
two sites, one `index.html` per page, one tree per audience. The two sites share no page and no search index. The
`maintainer` site has the architecture page with its diagram, and the `user` site the guide to the covers.

The output is only static files: HTML, a script file for the search, the theme and `404.html`. There is no server to run.
Open `docs/dist/user/en/index.html` in a browser, or copy the folder to any web host.

## What `hecate doc` writes for you

Besides the pages you write, the build generates pages from what your project already knows. A generated page is marked as
such (`generated: true` and a notice), is replaced at each build, and is never edited by hand.

- **The configuration reference.** One entry per configuration key, from the schema of the configuration of your
  application. It goes into the maintainer tree. Secrets never print their default. Without an application there is no such
  page; `hecate doc build` builds the application of your project for you when its module has a function `application`,
  as the bookshelf's has.
- **The code reference.** One page per module, class and function of your project, from the LuaLS annotations of your
  sources (`---@class`, `---@param`, `---@return`): the same reference as the one of this site. Public symbols go into the
  user tree, and internal ones (modules named `*.internal`, `private` and `package` classes) into the maintainer tree.
- **The licences page.** The rocks of your installed tree with their licences, on request (`licences_page`).
- **`llms.txt`.** With `generate_llms_txt = true` in `site.lua`, the build writes `llms.txt` and `llms-full.txt`, which
  help language models read your documentation. It is off by default.

> [!WARNING] The code reference runs LuaLS, and LuaLS runs code
> A plugin declared by any LuaLS configuration it reaches (`.luarc.json`, `.vscode/settings.json`) is executed with full
> file and command access, as the user who runs the build. Request a code reference only for a project you control. That is
> why `hecate doc build` warns and asks before it starts.

The generator produces no HTTP API reference. The OpenAPI contract is the documentation of the HTTP API: the application
serves it and `hecate contract export` writes it (see
[Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md)). A viewer such as Swagger UI is your
own wiring, for example a container next to the application (see
[Render the contract with Docker Compose](../ship-it/render-the-contract-with-docker-compose.md)). The code reference
documents the Lua modules and no route.

## Make it look like yours

The theme is the one of this site, in a light and a dark variant. Three keys of `site.lua` name files of `public/`.

- `logo_path` replaces the logo, as a path or a `{ light, dark }` pair.
- `favicon_path` replaces the favicon, an `.svg`, `.png` or `.ico` file.
- `stylesheet_path` is a CSS file loaded after the theme. It overrides the custom properties of the theme: colours, code
  highlighting, the three font families, radii, spacing and the width of the sidebar.

`sidebar_marker` draws an accent bar at the left of the current page. The hecate marks are never recoloured, and templates
cannot be overridden. [Theme tokens](../../reference/theme-tokens.md) lists every property.

## Translate, link, publish

**Locales.** Add a locale to `site.lua` and a directory next to `en/`. A page missing in another locale is built from the
default locale, with a visible notice, so you can translate progressively.

**Links between the two sites.** The builder cannot check a link from one site to the other: it is an ordinary link. Write
an absolute URL, or a relative path, which the browser reads from the output file and not from the source file: the page
`guide/a.md` of the maintainer site is written to `maintainer/en/guide/a/index.html`, so the user page `guide/` is
`../../../../user/en/guide/index.html`.

**Publishing.** The output is static, so any static host works. `hecate generate workflow docs-pages` writes a GitHub
Actions workflow that builds the site and publishes it to GitHub Pages on each push to the default branch, and
`hecate generate workflow ci --doc` adds `doc build` to your CI.

## Going further

- [Project documentation](../../reference/project-documentation.md): the reference. Every option of
  `generate_project_documentation`, every key of `site.lua`, the theme extension points and the llms files.
- [Theme tokens](../../reference/theme-tokens.md): every CSS property you can override.
- [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md): the documentation of the HTTP API
  itself.
- [Before going to production](../make-it-serious/before-going-to-production.md): what to check once the documentation is
  published and the application is ready.
- [Deliver to a server](../ship-it/deliver-to-a-server.md): the next part of the guide. The bookshelf is built and
  documented; put it where its users can reach it.
