return {
  name = "crud",
  version = "0.1.0",
  lua = "5.5",
  dependencies = {
    hecate = "~> 0.1",
    ["hecate-orm"] = "~> 0.1",
    ["hecate-migration"] = "~> 0.1",
    -- The driver of your database; keep the one you use.
    ["hecate-postgresql"] = "~> 0.1",
    ["hecate-mysql"] = "~> 0.1",
    ["hecate-sqlite"] = "~> 0.1",
  },
  contract = { title = "crud", version = "0.1.0" },
}
