-- Configuration of the production environment. It holds what differs from
-- the defaults and is safe to commit: the log goes to a collector as JSON
-- lines. The database password is not here: it comes from the environment
-- variable HECATE_DATABASE__PASSWORD or from a secret file.
return {
  logging = { sinks = { "json_lines" } },
  database = { host = "db.internal" },
}
