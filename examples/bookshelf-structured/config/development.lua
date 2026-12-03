-- Configuration of the development environment
-- (`hecate serve --env development`): one process, details in the errors, a
-- verbose log, and a password that only works on this machine.
return {
  server = { workers = 1 },
  errors = { expose_details = true },
  logging = { severity = "debug" },
  database = { password = "development-only" },
}
