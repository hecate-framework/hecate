-- Configuration of the development environment
-- (`hecate serve --env development`): one process.
return {
  server = { workers = 1 },
}
