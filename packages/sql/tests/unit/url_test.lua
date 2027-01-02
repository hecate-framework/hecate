local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlUrlTest")

function T:test_a_full_url_is_split()
  local u = sql.parse_url("postgresql://app:p%40ss@db.example.com:5433/shop?sslmode=require&application_name=x%20y")
  self:assert_equal("postgresql", u.scheme)
  self:assert_equal("app", u.user)
  self:assert_equal("p@ss", u.password)
  self:assert_equal("db.example.com", u.host)
  self:assert_equal(5433, u.port)
  self:assert_equal("shop", u.database)
  self:assert_equal("require", u.options.sslmode)
  self:assert_equal("x y", u.options.application_name)
end

function T:test_optional_parts_are_absent()
  local u = sql.parse_url("mysql://localhost/shop")
  self:assert_equal("localhost", u.host)
  self:assert_equal(nil, u.port)
  self:assert_equal(nil, u.user)
  self:assert_equal(nil, u.password)
  self:assert_equal("shop", u.database)
  self:assert_equal(0, #u.options)
end

function T:test_a_file_url_keeps_the_path_as_database()
  local u = sql.parse_url("sqlite:///var/data/app.db")
  self:assert_equal("sqlite", u.scheme)
  self:assert_equal(nil, u.host)
  self:assert_equal("/var/data/app.db", u.database)
  self:assert_equal(":memory:", sql.parse_url("sqlite://:memory:").database)
end

function T:test_an_ipv6_host_is_unbracketed()
  local u = sql.parse_url("postgresql://[::1]:5432/x")
  self:assert_equal("::1", u.host)
  self:assert_equal(5432, u.port)
end

function T:test_malformed_urls_raise_invalid_url_error_without_the_password()
  for _, bad in ipairs({ "", "nothing", "postgresql://h:notaport/x", "postgresql://h:70000/x", "://h/x" }) do
    local err = self:assert_error(function() sql.parse_url(bad) end)
    self:assert_true(core.is_instance_of(err, sql.InvalidUrlError), bad)
  end
  local err = self:assert_error(function() sql.parse_url("postgresql://u:secretpw@h:bad/x") end)
  self:assert_equal(nil, err.message:find("secretpw", 1, true))
  self:assert_equal(nil, tostring(err.context.url):find("secretpw", 1, true))
end

function T:test_redact_hides_the_password()
  self:assert_equal("postgresql://u:***@h/x", sql.redact_url("postgresql://u:secret@h/x"))
  self:assert_equal("postgresql://h/x", sql.redact_url("postgresql://h/x"))
end

function T:test_redaction_holds_for_a_malformed_url()
  for _, bad in ipairs({
    "postgresql://u:s3cr/et@h/x", "postgresql://u:s3cr?et@h/x", "postgresql://u:s3cr#et@h/x",
    "postgresql:u:s3cret@h/x", "u:s3cret@h",
  }) do
    self:assert_equal(nil, sql.redact_url(bad):find("s3cr", 1, true), bad)
  end
  local err = self:assert_error(function() sql.parse_url("postgresql://u:s3cr/et@h/x") end)
  self:assert_equal(nil, err.context.url:find("s3cr", 1, true))
end

function T:test_a_secret_query_option_is_redacted()
  self:assert_equal("postgresql://h/x?password=***&sslmode=require&api_token=***",
    sql.redact_url("postgresql://h/x?password=s3cret&sslmode=require&api_token=abc"))
end

function T:test_an_at_sign_after_an_authority_without_one_is_refused_without_the_text()
  -- an unencoded `?`, `#` or `/` in a password would move its tail into a query option or the database name
  for _, bad in ipairs({
    "postgresql://app:12?s3cret@h/db", "postgresql://app:12#s3cret@h/db", "postgresql://app:12/s3cret@h/db",
    "postgresql://h/db?option=s3cret@x",
  }) do
    local err = self:assert_error(function() sql.parse_url(bad) end)
    self:assert_true(core.is_instance_of(err, sql.InvalidUrlError), bad)
    self:assert_true(err.message:find("percent-encode", 1, true) ~= nil, err.message)
    self:assert_equal(nil, (err.message .. err.context.url):find("s3cret", 1, true), bad)
  end
  self:assert_equal("/var/a@b.db", sql.parse_url("sqlite:///var/a@b.db").database)
  self:assert_equal("a@b", sql.parse_url("postgresql://u:p@h/db?x=a%40b").options.x)
end

return core.finalise(T)
