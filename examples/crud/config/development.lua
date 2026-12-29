-- `hecate serve --env development`: one process, and every SQL statement in
-- the log (`sql.query`, at severity debug; never the parameters).
return {
  server = { workers = 1 },
  errors = { expose_details = true },
  logging = { severity = "debug" },
}
