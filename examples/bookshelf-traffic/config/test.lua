-- Configuration of the test environment (`hecate serve --env test`): one
-- process.
return {
  server = { workers = 1 },
}
