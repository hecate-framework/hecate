-- Where each setting of the bookshelf comes from, layer by layer. Run it from
-- the project directory: `hecate run tour/layers.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

--- Reads a file of the project: `config/production.lua` and the others.
local function read_file(path)
  local file, message = io.open(root .. "/" .. path, "rb")
  if not file then return nil, message, true end
  local text = file:read("a")
  file:close()
  return text
end

-- The environment of this run, written here so that the output does not
-- depend on your machine. A real process reads the real one.
local variables = {
  HECATE_ENV = "production",
  HECATE_DATABASE__PASSWORD = "s3cr3t",
  HECATE_SHELF__DEFAULT_LIMIT = "5",
}
local configuration = settings.load({
  getenv = function(name) return variables[name] end,
  read_file = read_file,
})
print(configuration:environment())
-- Prints: production

-- `get` reads a value by its dotted path, `source` says which layer won.
for _, path in ipairs({ "shelf.name", "shelf.default_limit", "database.host", "database.port", "errors.expose_details" }) do
  print(path, configuration:get(path), configuration:source(path))
  -- Prints: shelf.name	Bookshelf	config/default.lua
  -- shelf.default_limit	5	environment variable HECATE_SHELF__DEFAULT_LIMIT
  -- database.host	db.internal	config/production.lua
  -- database.port	5432	config/default.lua
  -- errors.expose_details	false	schema default
end

-- The password is a secret: printing it shows nothing, `reveal` gives it.
local password = configuration:get("database.password")
print(password, configuration:source("database.password"))
-- Prints: [redacted]	environment variable HECATE_DATABASE__PASSWORD
print(password:reveal())
-- Prints: s3cr3t

-- `describe` is the text to log at boot: one line per key, secrets hidden,
-- each with its source in parentheses (cut here to fit the page).
for line in configuration:describe():gmatch("[^\n]+") do
  if line:find("^database") then print((line:gsub(" %(.*$", ""))) end
  -- Prints: database.host = "db.internal"
  -- database.password = [redacted]
  -- database.port = 5432
end

-- The name of the variable of a key is derived from its path.
print(config.variable_name("HECATE", { "database", "password" }))
-- Prints: HECATE_DATABASE__PASSWORD

-- A secret file, as a container platform mounts it, wins over the variable.
local mounted = settings.load({
  getenv = function(name)
    return ({
      HECATE_ENV = "production",
      HECATE_DATABASE__PASSWORD = "from-the-environment",
    })[name]
  end,
  secrets_directory = "/run/secrets",
  read_file = function(path)
    if path == "/run/secrets/HECATE_DATABASE__PASSWORD" then return "from-a-file\n" end
    return read_file(path)
  end,
})
print(mounted:get("database.password"):reveal(), mounted:source("database.password"))
-- Prints: from-a-file	secret file /run/secrets/HECATE_DATABASE__PASSWORD

-- Without a password in any layer, the boot fails, and says where to set it.
local ok, failure = pcall(settings.load --[[@as function]], {
  getenv = function(name) return name == "HECATE_ENV" and "production" or nil end,
  read_file = read_file,
})
print(ok, failure.context.violations[1].path, failure.context.violations[1].code)
-- Prints: false	database.password	required

-- Every problem is reported at once, not only the first: a text that is not
-- a port, a key nobody declared, a missing secret.
local files = {
  ["config/default.lua"] = "return { shelf = {}, database = {} }",
  ["config/production.lua"] = "return { databse = { host = 'x' } }",
}
local _, bad = pcall(settings.load --[[@as function]], {
  getenv = function(name)
    return ({ HECATE_ENV = "production", HECATE_DATABASE__PORT = "eighty" })[name]
  end,
  read_file = function(path)
    if files[path] then return files[path] end
    return nil, "no such file", true
  end,
})
for _, violation in ipairs(bad.context.violations) do
  print(violation.path, violation.code, violation.source)
  -- Prints: database.password	required	-
  -- database.port	coercion	environment variable HECATE_DATABASE__PORT
  -- databse	additional_properties	config/production.lua
end
