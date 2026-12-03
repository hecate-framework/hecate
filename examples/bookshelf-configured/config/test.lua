-- Configuration of the test environment: one process, details in the errors
-- and a password that only works in the tests.
return {
  server = { workers = 1 },
  errors = { expose_details = true },
  database = { password = "test-only" },
}
