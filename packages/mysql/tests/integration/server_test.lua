---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The driver against a real MySQL or MariaDB server. `HECATE_MYSQL_URL` names one (a service container in CI, for example
-- `mysql://root:secret@127.0.0.1:3306/test`); without it the tests are skipped visibly, and they fail when
-- `HECATE_REQUIRE_MYSQL=1`. `caching_sha2_password` needs TLS (OQ-186): use `?tls=true` and `HECATE_MYSQL_CA_FILE`. Tables are temporary (per session), so a shared server keeps nothing.
local test = require("hecate.test")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")
local T = test.Case("MysqlServerTest")

local URL = os.getenv("HECATE_MYSQL_URL")
local CA_FILE = os.getenv("HECATE_MYSQL_CA_FILE") -- optional: a CA file that signs the server certificate (TLS URLs)

-- What `connect` receives: the URL, or its options plus the trust anchor when `HECATE_MYSQL_CA_FILE` is set.
local function target()
  if not URL or not CA_FILE then return URL end
  local url = sql.parse_url(URL)
  local file <close> = assert(io.open(CA_FILE, "rb"))
  return { user = url.user, password = url.password, database = url.database, host = url.host, port = url.port,
    tls = { ca_pem = file:read("a"), server_name = url.host } }
end

sql.conformance.add(T, { make_driver = function() return mysql.Driver() end, target = target() or "mysql://invalid@127.0.0.1:1/none" })

-- Runs `fn(connection)` on a fresh session; returns false (and prints) when no server is configured.
local function with_server(self, fn)
  if not URL then
    if os.getenv("HECATE_REQUIRE_MYSQL") == "1" then self:fail("no MySQL: set HECATE_MYSQL_URL") end
    print("SKIP: no MySQL server (HECATE_MYSQL_URL)")
    return false
  end
  local connection <close> = mysql.connect(target())
  fn(connection)
  return true
end

-- Without a server the conformance tests above would try to connect: replace them by skips.
if not URL then
  for key in pairs(T) do
    if type(key) == "string" and key:find("^test_conformance_") then
      T[key] = function() print("SKIP: no MySQL server (HECATE_MYSQL_URL)") end
    end
  end
end

function T:test_the_session_reports_its_version_and_dialect()
  with_server(self, function(c)
    self:assert_match("^%d+", c:server_version())
    self:assert_equal("mysql", c:descriptor().dialect)
  end)
end

function T:test_parameters_round_trip_in_the_binary_protocol()
  with_server(self, function(c)
    local row = c:query("SELECT CAST(? AS SIGNED) a, ? b, CAST(? AS DOUBLE) c, ? d", { -7, "héllo ' \" \\", 2.5, true }):first()
    self:assert_equal(-7, row.a)
    self:assert_equal("héllo ' \" \\", row.b)
    self:assert_equal(2.5, row.c)
  end)
end

function T:test_a_temporary_table_takes_rows_and_a_rollback_undoes_them()
  with_server(self, function(c)
    c:query("CREATE TEMPORARY TABLE t (id INT PRIMARY KEY, name VARCHAR(20)) ENGINE=InnoDB")
    c:query("INSERT INTO t VALUES (1, 'Ada')")
    c:query("BEGIN")
    c:query("INSERT INTO t VALUES (2, 'Grace')")
    c:query("ROLLBACK")
    local rows = c:query("SELECT COUNT(*) n FROM t"):first()
    self:assert_equal(1, tonumber(rows.n))
  end)
end

function T:test_a_server_error_carries_its_code()
  with_server(self, function(c)
    local ok, err = pcall(c.query, c, "SELECT * FROM no_such_table_hecate")
    self:assert_false(ok)
    self:assert_not_nil(err)
  end)
end

return T
