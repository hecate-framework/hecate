---@diagnostic disable: undefined-field, missing-fields, assign-type-mismatch
-- `postgresql.connect`, the URL and the driver, and the conformance suite of `hecate.sql`.
local test = require("hecate.test")
local core = require("hecate.core")
local net = require("hecate.net")
local sql = require("hecate.sql")
local postgresql = require("hecate.postgresql")
local backend = require("hecate.postgresql.backend")
local ScriptedStream = require("hecate.postgresql.scripted")
local T = test.Case("PostgresqlConnectTest")

-- Every connection of the driver talks to a scripted server that accepts anything.
local function scripted_driver()
  return postgresql.Driver({ stream = ScriptedStream({ responder = backend.trivial_server() }) })
end
sql.conformance.add(T, { make_driver = scripted_driver, target = "postgresql://bob@localhost/app" })

function T:test_a_url_gives_the_options()
  local o = postgresql.parse_url("postgresql://bob:p%40ss@db.example:6543/app?sslmode=require&application_name=web&connect_timeout=5")
  self:assert_equal("bob", o.user)
  self:assert_equal("p@ss", o.password)
  self:assert_equal("db.example", o.host)
  self:assert_equal(6543, o.port)
  self:assert_equal("app", o.database)
  self:assert_equal(true, o.tls)
  self:assert_equal("web", o.application_name)
  self:assert_equal(5, o.connect_timeout)
  self:assert_equal(false, postgresql.parse_url("postgres://u@h/d?sslmode=disable").tls)
  self:assert_equal("prefer", postgresql.parse_url("postgres://u@h/d?sslmode=prefer").tls)
  self:assert_nil(postgresql.parse_url("postgres://u@h/d").tls)
end

-- What `connect` decides for TLS when the caller says nothing: the first bytes it writes are an `SSLRequest` or not, and a
-- server answering `N` is refused only when TLS is required.
function T:test_tls_is_required_by_default_for_a_host_that_is_not_local()
  local function tls_of(host)
    local seen
    local stream = ScriptedStream({ responder = backend.trivial_server() })
    local original = net.connect
    net.connect = function() return ScriptedStream({ replies = { "N" } }) end
    local ok, err = pcall(postgresql.connect, { user = "u", host = host })
    net.connect = original
    seen = not ok and err.context and err.context.reason
    stream:close()
    return seen
  end
  for _, host in ipairs({ "db.example.org", "10.0.0.5", "192.168.1.1", "127.example.org" }) do
    self:assert_equal("tls_unsupported", tls_of(host), host)
  end
  for _, host in ipairs({ "localhost", "LocalHost", "127.0.0.1", "127.1.2.3", "::1" }) do
    self:assert_true(tls_of(host) ~= "tls_unsupported", host)
  end
end

function T:test_a_bad_url_is_refused_without_echoing_the_password()
  self:assert_error(function() postgresql.parse_url("mysql://u@h/d") end, { class = core.ArgumentError })
  self:assert_error(function() postgresql.parse_url("postgres://u@h/d?sslmode=bogus") end, { class = core.ArgumentError })
  self:assert_error(function() postgresql.parse_url("postgres://u@h/d?unknown=1") end, { class = core.ArgumentError })
  local ok, err = pcall(postgresql.parse_url, "postgres://u:hunter2@h:99999/d")
  self:assert_false(ok)
  self:assert_nil(tostring(err.message):find("hunter2", 1, true))
  self:assert_nil(tostring(err.context.url):find("hunter2", 1, true))
end

function T:test_options_are_validated_before_anything_is_opened()
  local function refused(options)
    local ok, err = pcall(postgresql.connect, options)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.ArgumentError))
  end
  refused({})
  refused({ user = "" })
  refused({ user = "u", port = 0 })
  refused({ user = "u", bogus = 1 })
  refused({ user = "u", tls = 3 })
  refused({ user = "u", tls = "disable" }) -- one way to say it: `false` (`sslmode=disable` in a URL)
  refused({ user = "u", connect_timeout = -1 })
  refused({ user = "u", statement_cache_size = 0 })
  refused({ user = "u", on_notice = "x" })
  refused({ user = "u", parameters = { a = 1 } })
  refused({ user = "u", host = "/var/run/postgresql", tls = true })
  refused(42)
end

function T:test_connect_uses_a_given_stream_and_the_options_of_the_url()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("client_encoding", "UTF8"), backend.ready("I") } })
  local c = postgresql.connect("postgresql://bob@localhost/app?application_name=web", { stream = stream })
  self:assert_match("application_name%zweb%z", stream:written())
  self:assert_match("database%zapp%z", stream:written())
  self:assert_equal(0, #stream.writes - 1)
  c:close()
end

function T:test_the_driver_defaults_lose_to_the_target()
  local stream = ScriptedStream({ responder = backend.trivial_server() })
  local driver = postgresql.Driver({ stream = stream, application_name = "default", user = "nobody" })
  local c = driver:connect({ user = "bob" })
  self:assert_match("user%zbob%z", stream:written())
  self:assert_match("application_name%zdefault%z", stream:written())
  c:close()
  self:assert_equal("postgresql", driver:descriptor().dialect)
end

function T:test_an_unreachable_server_is_a_connection_error()
  local listener = net.listen("127.0.0.1", 0, { family = "inet" })
  local port = listener:local_address().port
  listener:close()
  local ok, err = pcall(postgresql.connect, { user = "u", host = "127.0.0.1", port = port, tls = false })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal("unreachable", err.context.reason)
end

function T:test_the_pool_works_over_the_driver()
  local pool = sql.Pool({ driver = scripted_driver(), url = "postgresql://bob@localhost/app", max_size = 1 })
  local value = pool:with(function(connection) return connection:query("SELECT 1") end)
  self:assert_equal(0, value:count())
  pool:close()
end


function T:test_a_url_connect_timeout_must_be_a_finite_decimal()
  self:assert_equal(2.5, postgresql.parse_url("postgres://u@h/d?connect_timeout=2.5").connect_timeout)
  for _, value in ipairs({ "nan", "inf", "-inf", "0x10", "1e999", "abc" }) do
    self:assert_error(function() postgresql.parse_url("postgres://u@h/d?connect_timeout=" .. value) end, { class = core.ArgumentError })
  end
end

return core.finalise(T)
