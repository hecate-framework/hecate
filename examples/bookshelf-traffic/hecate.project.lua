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
