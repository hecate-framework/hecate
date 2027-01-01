-- Settings that every environment shares. The URL of the database holds a
-- password, so it is not here: it comes from HECATE_DATABASE__URL, or from
-- HECATE_DATABASE_URL, which `hecate migrate` reads too.
return {
  database = { pool_size = 10 },
}
