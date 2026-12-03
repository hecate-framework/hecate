-- Settings that every environment shares. Environment files and variables
-- override them; nothing secret belongs here.
return {
  shelf = {
    name = "Bookshelf",
    default_limit = 20,
  },
  database = {
    host = "localhost",
    port = 5432,
  },
}
