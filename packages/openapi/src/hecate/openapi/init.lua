-- hecate.openapi: assembles an OpenAPI 3.1 document from route entries, project information and schemas
-- (docs/architecture/schemas-and-contracts.md, "hecate.openapi"; OpenAPI Specification 3.1.0). The document
-- assembly lives here, the lint and the contract diff in `internal/`; the served endpoint and the export hook are
-- in `hecate.kernel` (`Application:contract`), the `hecate contract` commands in `hecate.cli`.
global <const> require, type, pairs, ipairs, error, string, table, math, tostring, next

local core = require("hecate.core")
local json = require("hecate.json")
local schema = require("hecate.schema")
local Components = require("hecate.openapi.internal.components")
local diff = require("hecate.openapi.internal.diff")
local lint = require("hecate.openapi.internal.lint")
local problem_details = require("hecate.openapi.internal.problem_details")

--- The contact of the API (OpenAPI 3.1 section 4.8.3).
---@class hecate.openapi.Contact
---@field name? string
---@field url? string
---@field email? string

--- The licence of the API (section 4.8.4): `identifier` (an SPDX expression) and `url` are mutually exclusive.
---@class hecate.openapi.License
---@field name string
---@field identifier? string
---@field url? string

--- Project information (section 4.8.2). The project version of the manifest is the usual `version`.
---@class hecate.openapi.Info
---@field title string
---@field version string  the version of the API, not of OpenAPI
---@field summary? string
---@field description? string
---@field terms_of_service? string  a URI
---@field contact? hecate.openapi.Contact
---@field license? hecate.openapi.License

--- A server (section 4.8.5).
---@class hecate.openapi.Server
---@field url string
---@field description? string

--- A route entry, as plain data: the shape of `hecate.kernel.RouteEntry` (this package does not depend on the
--- kernel; the fields it does not read, such as `filters` and `action`, are ignored).
---@class hecate.openapi.RouteEntry
---@field method string  upper case
---@field path string  the full path template (`{id}`, and `{rest...}` for a wildcard, documented as `{rest}`)
---@field name string  mandatory, non-empty and unique; becomes the `operationId`
---@field summary? string
---@field description? string
---@field tags? string[]
---@field deprecated? boolean
---@field parameters? { path?: table<string, hecate.schema.Schema>, query?: table<string, hecate.schema.Schema>, fields?: table<string, hecate.schema.Schema>, cookies?: table<string, hecate.schema.Schema> }
---@field content? table<string, hecate.schema.Schema>  request schema per media type
---@field content_optional? boolean  true: the request body is not required (`required: false`); default and absent: required
---@field responses? table<integer, hecate.schema.Schema|table|true>  schema, problem class (implements `core.Problem`; class attributes `status` 400..599 and `title`) or `true`
---@field security? table[]  requirements, kept as declared

--- A tag of the document (section 4.8.22): `external_docs` is written `externalDocs`.
---@class hecate.openapi.Tag
---@field name string
---@field description? string
---@field external_docs? hecate.openapi.ExternalDocs

--- External documentation (section 4.8.23).
---@class hecate.openapi.ExternalDocs
---@field url string
---@field description? string

--- Options of `build`.
---@class hecate.openapi.BuildOptions
---@field info hecate.openapi.Info
---@field routes hecate.openapi.RouteEntry[]
---@field servers? hecate.openapi.Server[]
---@field tags? hecate.openapi.Tag[]  ordered: the display order is the list order; tags that routes use and the list omits are appended alphabetically
---@field external_docs? hecate.openapi.ExternalDocs  rendered as `externalDocs`
---@field security_schemes? table<string, table>  Security Scheme Objects (section 4.8.27) by name, written as the specification names their fields; when given, a route requirement may only name one of them

--- Document assembly and encoding.
---@class hecate.openapi
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
local openapi = {}
openapi.version = "0.1.0"

--- The version of the OpenAPI Specification the documents follow.
openapi.VERSION = "3.1.0"

local METHODS <const> = { GET = "get", PUT = "put", POST = "post", DELETE = "delete", OPTIONS = "options",
  HEAD = "head", PATCH = "patch" }

local function refuse(message, context)
  error(core.ArgumentError("hecate.openapi.build: " .. message, context and { context = context } or nil), 0)
end

local function describe(value)
  if type(value) == "string" then return ("string %q"):format(value) end
  return type(value)
end

--- Checks that `value` is a table whose keys are among `allowed` and returns it.
local function check_table(value, where, allowed)
  if type(value) ~= "table" then refuse(where .. " must be a table, got " .. describe(value)) end
  for key in pairs(value) do
    if not allowed[key] then refuse(("unknown field %s in %s"):format(describe(key), where)) end
  end
  return value
end

local function check_string(value, where, required)
  if value == nil and not required then return nil end
  if type(value) ~= "string" or value == "" then refuse(where .. " must be a non-empty string, got " .. describe(value)) end
  return value
end

local function copy_fields(source, target, where, names)
  for from, to in pairs(names) do
    target[to] = check_string(source[from], where .. "." .. from, false)
  end
end

local function info_object(info)
  check_table(info, "info", { title = true, version = true, summary = true, description = true, terms_of_service = true,
    contact = true, license = true })
  check_string(info.title, "info.title", true)
  check_string(info.version, "info.version", true)
  local object = { title = info.title, version = info.version }
  copy_fields(info, object, "info", { summary = "summary", description = "description", terms_of_service = "termsOfService" })
  if info.contact ~= nil then
    check_table(info.contact, "info.contact", { name = true, url = true, email = true })
    object.contact = {}
    copy_fields(info.contact, object.contact, "info.contact", { name = "name", url = "url", email = "email" })
  end
  if info.license ~= nil then
    check_table(info.license, "info.license", { name = true, identifier = true, url = true })
    check_string(info.license.name, "info.license.name", true)
    if info.license.identifier ~= nil and info.license.url ~= nil then
      refuse("info.license has both identifier and url; OpenAPI 3.1 section 4.8.4 makes them mutually exclusive")
    end
    object.license = {}
    copy_fields(info.license, object.license, "info.license", { name = "name", identifier = "identifier", url = "url" })
  end
  return object
end

local function servers_list(servers)
  if servers == nil then return nil end
  if type(servers) ~= "table" then refuse("servers must be a list, got " .. describe(servers)) end
  local list = {}
  for index, server in ipairs(servers) do
    local where = "servers[" .. index .. "]"
    check_table(server, where, { url = true, description = true })
    check_string(server.url, where .. ".url", true)
    list[index] = { url = server.url, description = check_string(server.description, where .. ".description", false) }
  end
  if #list == 0 then return nil end
  return list
end

--- External documentation (section 4.8.23) as an object, or nil when absent.
local function external_docs_object(value, where)
  if value == nil then return nil end
  check_table(value, where, { url = true, description = true })
  check_string(value.url, where .. ".url", true)
  return { url = value.url, description = check_string(value.description, where .. ".description", false) }
end

--- The listed tags (section 4.8.22) in list order, validated; the names of the list in a set.
local function listed_tags(tags)
  if tags == nil then return {}, {} end
  if type(tags) ~= "table" then refuse("tags must be a list, got " .. describe(tags)) end
  local list, listed = {}, {}
  for index, tag in ipairs(tags) do
    local where = "tags[" .. index .. "]"
    check_table(tag, where, { name = true, description = true, external_docs = true })
    check_string(tag.name, where .. ".name", true)
    if listed[tag.name] then refuse(("duplicate tag name in %s.name"):format(where), { index = index }) end
    listed[tag.name] = true
    list[index] = { name = tag.name, description = check_string(tag.description, where .. ".description", false),
      externalDocs = external_docs_object(tag.external_docs, where .. ".external_docs") }
  end
  return list, listed
end

--- A path template of the router as an OpenAPI path template (section 4.8.2): `{rest...}` is written `{rest}`.
---@param path string
---@return string
local function openapi_path(path)
  return (string.gsub(path, "{([%a_][%w_]*)%.%.%.}", "{%1}"))
end

--- The description of a response (section 4.8.17, required): the reason phrase of the code (RFC 9110 section 15), or the
--- class of the code for a code without a phrase.
---@param code integer
---@return string
local function description_of(code)
  local phrase = core.status.reason(code)
  if phrase ~= nil then return phrase end
  return ({ "Informational", "Success", "Redirection", "Client Error", "Server Error" })[code // 100]
end

local function sorted_keys(map)
  local keys = {}
  for key in pairs(map) do keys[#keys + 1] = key end
  table.sort(keys)
  return keys
end

--- The parameter objects of one location, ordered by name (section 4.8.12).
local LOCATIONS <const> = { { "path", "path" }, { "query", "query" }, { "fields", "header" }, { "cookies", "cookie" } }

local function parameters_of(entry, components, where)
  local list = {}
  local declared = entry.parameters or {}
  for _, location in ipairs(LOCATIONS) do
    local map = declared[location[1]] or {}
    for _, name in ipairs(sorted_keys(map)) do
      local s = map[name]
      local required = location[2] == "path" or (s.kind ~= "optional" and s.kind ~= "default")
      list[#list + 1] = { name = name, ["in"] = location[2], required = required,
        schema = components:convert(s, where .. " parameter " .. name) }
    end
  end
  if #list == 0 then return nil end
  return list
end

local function responses_of(entry, components, where)
  local responses = {}
  local any = false
  for code, declared in pairs(entry.responses or {}) do
    any = true
    local key = tostring(code)
    if declared == true then
      responses[key] = { description = description_of(code) }
    elseif problem_details.is_class(declared) then
      responses[key] = { description = declared.title, content = { [problem_details.MEDIA_TYPE] = {
        schema = { ["$ref"] = "#/components/schemas/" .. problem_details.NAME } } } }
    else
      responses[key] = { description = description_of(code), content = { ["application/json"] = {
        schema = components:convert(declared, where .. " response " .. key) } } }
    end
  end
  -- OpenAPI 3.1 section 4.8.16: `responses` holds at least one response. A route that declares none still
  -- appears, with a `default` response that says so; the lint of a later step reports it.
  if not any then responses.default = { description = "No response is declared for this route." } end
  return responses
end

-- The fields of each type of Security Scheme Object (section 4.8.27): true when required.
local SCHEME_FIELDS <const> = {
  apiKey = { name = true, ["in"] = true },
  http = { scheme = true, bearerFormat = false },
  mutualTLS = {},
  oauth2 = { flows = true },
  openIdConnect = { openIdConnectUrl = true },
}

--- The `securitySchemes` component, a copy of the declared objects, or nil when none are declared.
local function security_schemes_of(declared)
  if declared == nil then return nil end
  if type(declared) ~= "table" then refuse("options.security_schemes must be a table of names to objects, got " .. describe(declared)) end
  local schemes = {}
  for name, scheme in pairs(declared) do
    -- The keys of `components` (section 4.8.7).
    if type(name) ~= "string" or not string.match(name, "^[A-Za-z0-9%.%-_]+$") then
      refuse("options.security_schemes names hold letters, digits, '.', '-' and '_' only")
    end
    local where = "options.security_schemes." .. name
    if type(scheme) ~= "table" then refuse(where .. " must be a table, got " .. describe(scheme)) end
    local fields = SCHEME_FIELDS[scheme.type]
    if fields == nil then refuse(where .. ".type must be apiKey, http, mutualTLS, oauth2 or openIdConnect") end
    local copy = {}
    ---@cast fields table<string, boolean>
    for key, value in pairs(scheme) do
      if key ~= "type" and key ~= "description" and fields[key] == nil then
        refuse(("unknown field %s in %s"):format(describe(key), where))
      end
      if key == "flows" then
        if type(value) ~= "table" then refuse(where .. ".flows must be a table") end
      else
        check_string(value, where .. "." .. key, true)
      end
      copy[key] = value
    end
    for key, required in pairs(fields) do
      if required and scheme[key] == nil then refuse(where .. "." .. key .. " is required") end
    end
    if scheme.type == "apiKey" and scheme["in"] ~= "query" and scheme["in"] ~= "header" and scheme["in"] ~= "cookie" then
      refuse(where .. '.in must be "query", "header" or "cookie"')
    end
    schemes[name] = copy
  end
  if next(schemes) == nil then return nil end
  return schemes
end

local function operation_of(entry, components)
  local where = ("route %q"):format(entry.name)
  local operation = {
    operationId = entry.name, summary = entry.summary, description = entry.description,
    deprecated = entry.deprecated == true or nil,
    parameters = parameters_of(entry, components, where),
    responses = responses_of(entry, components, where),
  }
  if entry.tags ~= nil and #entry.tags > 0 then
    operation.tags = {}
    for index, tag in ipairs(entry.tags) do operation.tags[index] = tag end
  end
  if entry.content ~= nil and next(entry.content) ~= nil then
    local content = {}
    for media_type, s in pairs(entry.content) do
      content[media_type] = { schema = components:convert(s, where .. " request content " .. media_type) }
    end
    operation.requestBody = { required = entry.content_optional ~= true, content = content }
  end
  if entry.security ~= nil and #entry.security > 0 then
    operation.security = json.array()
    for index, requirement in ipairs(entry.security) do
      -- OpenAPI 3.1 section 4.8.30: a requirement maps each scheme name to an ARRAY of scopes, `[]` when none. The
      -- declared requirement is copied (never modified) and every scope list marked, so that `encode` writes `[]`.
      local copy = {}
      for scheme, scopes in pairs(requirement) do
        copy[scheme] = json.array({ table.unpack(scopes) })
      end
      operation.security[index] = copy
    end
  end
  return operation
end

local function check_entry(entry, index)
  local where = "routes[" .. index .. "]"
  if type(entry) ~= "table" then refuse(where .. " must be a route entry (a table), got " .. describe(entry)) end
  if type(entry.method) ~= "string" or METHODS[entry.method] == nil then
    refuse(where .. ".method must be an HTTP method in upper case, got " .. describe(entry.method))
  end
  if type(entry.path) ~= "string" or string.sub(entry.path, 1, 1) ~= "/" then
    refuse(where .. ".path must be a path template starting with '/', got " .. describe(entry.path))
  end
  check_string(entry.name, where .. ".name", true)
  if entry.content_optional ~= nil and type(entry.content_optional) ~= "boolean" then
    refuse(where .. ".content_optional must be a boolean, got " .. describe(entry.content_optional))
  end
  for _, field in ipairs({ "content", "responses" }) do
    if entry[field] ~= nil and type(entry[field]) ~= "table" then refuse(where .. "." .. field .. " must be a table, got " .. describe(entry[field])) end
  end
  if entry.security ~= nil then
    if type(entry.security) ~= "table" then refuse(where .. ".security must be a list of requirements, got " .. describe(entry.security)) end
    for position, requirement in ipairs(entry.security) do
      if type(requirement) ~= "table" then refuse(("%s.security[%d] must be a table (scheme name to list of scopes), got %s"):format(where, position, describe(requirement))) end
      for scheme, scopes in pairs(requirement) do
        if type(scheme) ~= "string" or type(scopes) ~= "table" then
          refuse(("%s.security[%d] must map scheme names to lists of scopes"):format(where, position))
        end
        for _, scope in ipairs(scopes) do
          if type(scope) ~= "string" then refuse(("%s.security[%d] scopes must be strings"):format(where, position)) end
        end
      end
    end
  end
  for _, map in pairs(entry.content or {}) do
    if not schema.is_schema(map) then refuse(where .. ".content must hold schemas (hecate.schema)") end
  end
  for code, declared in pairs(entry.responses or {}) do
    if math.type(code) ~= "integer" or code < 100 or code > 599 then
      refuse(where .. ".responses keys are status codes (100..599), got " .. describe(code))
    end
    if problem_details.is_class(declared) then
      -- the class attributes are data of the user's class: validated here, never echoed (no user data in messages)
      local here = ("route %q response %d"):format(entry.name, code)
      if not core.status.is_error(declared.status) then
        refuse(here .. ": the problem class attribute status must be an integer from 400 to 599")
      end
      if type(declared.title) ~= "string" then refuse(here .. ": the problem class attribute title must be a string") end
    elseif declared ~= true and not schema.is_schema(declared) then
      refuse(("route %q response %d must be a schema, a problem class (implements core.Problem) or true, got %s"):format(entry.name, code, type(declared)))
    end
  end
  for _, location in pairs(entry.parameters or {}) do
    for name, s in pairs(location) do
      if not schema.is_schema(s) then refuse(("%s.parameters %q must be a schema (hecate.schema)"):format(where, tostring(name))) end
    end
  end
end

--- Assembles an OpenAPI 3.1 document, a table of plain values that `encode` writes. Every route of `routes` appears
--- as one operation, in whatever order the routes are given: the content of the result does not depend on it,
--- which keeps contract diffs stable. The schemas of `hecate.schema` are emitted with `to_json_schema`; their
--- `$defs` become `components.schemas` and their references `#/components/schemas/...` (OQ-89). The problem details
--- schema (RFC 9457) is the component `ProblemDetails`, referenced by the responses declared with a problem class.
--- A wildcard `{rest...}` of the router is written `{rest}` in the document: OpenAPI has no wildcard segment, so
--- the document loses the information that the parameter spans several segments. `options.tags` lists the tags in
--- display order with descriptions; `options.external_docs` becomes `externalDocs`. Every route needs a non-empty
--- string `name`, which is its `operationId`. Raises `hecate.core.ArgumentError` for invalid options, for a route
--- without a name, for a problem class whose `status` or `title` is invalid, for a duplicate or non-string tag name, for two routes with the same method and path or the same
--- name, and for two different schemas under one component name.
---@param options hecate.openapi.BuildOptions
---@return table document
function openapi.build(options)
  check_table(options, "options", { info = true, routes = true, servers = true, tags = true, external_docs = true,
    security_schemes = true })
  if options.info == nil then refuse("options.info is required") end
  if type(options.routes) ~= "table" then refuse("options.routes must be a list of route entries, got " .. describe(options.routes)) end
  local document = { openapi = openapi.VERSION, info = info_object(options.info), servers = servers_list(options.servers),
    externalDocs = external_docs_object(options.external_docs, "external_docs") }
  local tags, listed = listed_tags(options.tags)
  local security_schemes = security_schemes_of(options.security_schemes)

  local components = Components()
  components:define(problem_details.NAME, problem_details.schema(), "the built-in problem details schema")

  local entries = {}
  local operations, names = {}, {}
  for index, entry in ipairs(options.routes) do
    check_entry(entry, index)
    if options.security_schemes ~= nil then
      for _, requirement in ipairs(entry.security or {}) do
        for scheme in pairs(requirement) do
          if options.security_schemes[scheme] == nil then
            refuse(("route %q requires the security scheme %q, which options.security_schemes does not declare"):format(entry.name, scheme))
          end
        end
      end
    end
    local key = entry.method .. " " .. openapi_path(entry.path)
    if operations[key] then refuse(("two routes document the operation %s (%q and %q)"):format(key, operations[key], entry.name), { operation = key }) end
    if names[entry.name] then refuse(("two routes are named %q"):format(entry.name), { name = entry.name }) end
    operations[key], names[entry.name] = entry.name, entry.name
    entries[#entries + 1] = { key = key, entry = entry }
  end
  table.sort(entries, function(a, b)
    local pa, pb = openapi_path(a.entry.path), openapi_path(b.entry.path)
    if pa ~= pb then return pa < pb end
    return a.entry.method < b.entry.method
  end)

  local paths, tag_set = {}, {}
  for _, item in ipairs(entries) do
    local entry = item.entry
    local path = openapi_path(entry.path)
    paths[path] = paths[path] or {}
    paths[path][METHODS[entry.method]] = operation_of(entry, components)
    for _, tag in ipairs(entry.tags or {}) do tag_set[tag] = true end
  end
  document.paths = paths
  -- Listed tags first, in list order; the tags that routes use and the list omits follow alphabetically.
  for _, name in ipairs(sorted_keys(tag_set)) do
    if not listed[name] then tags[#tags + 1] = { name = name } end
  end
  if #tags > 0 then document.tags = tags end
  document.components = { schemas = components.schemas, securitySchemes = security_schemes }
  return document
end

--- Compares two documents (tables, as `build` returns or `hecate.json` decodes them) and lists the changes from `old`
--- to `new`, each classified as breaking or not for a client of the API. The list is sorted (by `path`, `kind`,
--- `message`), so equal inputs give the same list; messages name rules and property names, never a value of the
--- contract. `$ref` into `components.schemas` is resolved. Request schemas are inputs: a narrowed type, a new required
--- property or parameter, removed enum values or stricter bounds are breaking. Response schemas are outputs: a removed
--- response, property or media type, or a changed type, is breaking. Changes of `default`, `description`, `summary`,
--- `example`/`examples`, `tags`, `deprecated` and `security` are listed too (kinds `default_changed`,
--- `description_changed`, `summary_changed`, `example_changed`, `tags_changed`, `deprecated_changed`,
--- `security_changed`) and are never breaking, except a security requirement that became stricter. Neither document is modified. Raises
--- `hecate.core.ArgumentError` when an argument is not a table.
---@param old table  the previous contract
---@param new table  the current contract
---@return hecate.openapi.Change[] changes
function openapi.diff(old, new)
  return diff.compare(old, new)
end

--- Lints a document (a table, as `build` returns it or `hecate.json` decodes it) and lists the findings, sorted by
--- `path` then `rule`. Errors: `operation-id-missing`, `response-description-missing`, `response-undocumented` (a route
--- that declares no response). Warnings: `description-missing`, `example-missing` (request content and `2xx` response
--- content), `tag-unused` (a listed tag no operation uses). Messages name rules and locations, never a value of the
--- contract. The document is not modified. Raises `hecate.core.ArgumentError` when it is not a table.
---@param document table
---@return hecate.openapi.Finding[] findings
function openapi.lint(document)
  return lint.run(document)
end

--- Encodes a document as JSON text with the members of every object in a fixed order (`canonical`, RFC 8785
--- section 3.2.3), so that two equal documents give the same bytes.
---@param document table
---@param options? { pretty?: boolean, indent?: integer|string }
---@return string
function openapi.encode(document, options)
  local encode_options = { canonical = true }
  if options ~= nil then
    encode_options.pretty = options.pretty
    encode_options.indent = options.indent
  end
  return json.encode(document, encode_options)
end

return openapi
