-- Site configuration of the public website, read by `hecate.doc` (ADR 0012). Data only:
-- the file is evaluated with an empty environment. One site per tree; build each with
--   lua packages/doc/bin/build.lua website/user --config website/site.lua --audience user --out website/dist/user --strict
-- (the output goes to website/dist, which is git-ignored).
return {
  title = "hecate", -- the name is never capitalised (brand kit)
  description = {
    en = "A modular, contract-first web API framework for Lua 5.5.",
    fr = "Un cadre applicatif modulaire, piloté par contrat, pour les API web en Lua 5.5.",
  },
  base_path = "/",
  sidebar_marker = true, -- the accent bar of the current page in the sidebar is opt-in; the website keeps it
  site_origin = "https://hecate.theandre.dev", -- provisional domain (OQ-10)
  default_locale = "en",
  locales = {
    { code = "en", label = "English" },
    { code = "fr", label = "Français" },
  },
  -- Sections of OUTLINE.md. A section without any page yet is left out of the navigation.
  top_links = {
    { text = { en = "Guide", fr = "Guide" }, link = "guide/" },
    { text = { en = "Reference", fr = "Référence" }, link = "reference/" },
    -- The download page is not a Markdown page: `gen-download-page` writes it next to the site (`<locale>/index.html`).
    { text = { en = "Download", fr = "Téléchargement" }, link = "../user/download/{locale}/index.html" },
    -- The two sites link to each other (`../` is relative to the root of the site, `{locale}` is the locale of the page);
    -- the link to the site being built is left out.
    { text = { en = "Maintainers", fr = "Mainteneurs" }, link = "../maintainer/{locale}/index.html", audience = "maintainer" },
    { text = { en = "Users", fr = "Utilisateurs" }, link = "../user/{locale}/index.html", audience = "user" },
    { text = { en = "Community", fr = "Communauté" }, link = "community/" },
  },
  repository_url = "https://github.com/hecate-framework/hecate",
  -- The builder is given `--audience user` or `--audience maintainer` (OQ-146): the name of the tree comes before `{path}`.
  edit_link_template = "https://github.com/hecate-framework/hecate/edit/main/website/{path}",
  source_edit_link_template = "https://github.com/hecate-framework/hecate/edit/main/{path}", -- generated reference pages
  generate_llms_txt = true, -- writes llms.txt and llms-full.txt (default locale, published pages)
  exclude_file_names = { "README.md", "glossary-terms.md" }, -- the translators' notes are not pages
}
