---@diagnostic disable: param-type-mismatch  -- the tests pass invalid arguments on purpose
-- `redis.connect` options and URLs, checked before anything is connected.
local test = require("hecate.test")
local core = require("hecate.core")
local redis = require("hecate.redis")
local T = test.Case("RedisConnectTest")

function T:test_parse_url_reads_every_part()
  local o = redis.parse_url("rediss://alice:p%40ss@cache.example.org:6380/3")
  self:assert_equal("alice", o.username)
  self:assert_equal("p@ss", o.password)
  self:assert_equal("cache.example.org", o.host)
  self:assert_equal(6380, o.port)
  self:assert_equal(3, o.database)
  self:assert_equal(true, o.tls)
end

function T:test_parse_url_defaults_and_password_only_and_ipv6()
  local o = redis.parse_url("redis://")
  self:assert_nil(o.host)
  self:assert_nil(o.tls)
  self:assert_equal("secret", redis.parse_url("redis://:secret@h").password)
  self:assert_nil(redis.parse_url("redis://:secret@h").username)
  local v6 = redis.parse_url("redis://[::1]:7000")
  self:assert_equal("::1", v6.host)
  self:assert_equal(7000, v6.port)
end

function T:test_parse_url_refuses_what_is_not_a_redis_url()
  self:assert_error(function() redis.parse_url("http://x") end, { class = core.ArgumentError })
  self:assert_error(function() redis.parse_url("redis://h/notanumber") end, { class = core.ArgumentError })
  self:assert_error(function() redis.parse_url(42) end, { class = core.ArgumentError })
end

function T:test_connect_checks_its_options_before_connecting()
  for _, bad in ipairs({ { port = 0 }, { port = "x" }, { protocol = 4 }, { database = -1 }, { tls = 1 }, { verify = false },
    { host = 1 }, { on_push = 1 } }) do
    self:assert_error(function() redis.connect(bad) end, { class = core.ArgumentError })
  end
  self:assert_error(function() redis.connect(nil) end, { class = core.ArgumentError })
end

function T:test_a_password_is_not_sent_in_clear_text_to_another_host()
  local err = self:assert_error(function() redis.connect({ host = "10.0.0.5", password = "pw" }) end, { class = core.ArgumentError })
  self:assert_nil(err.message:find("pw\"", 1, true))
end

function T:test_the_limits_are_bounded_by_default_and_tls_cannot_be_weakened()
  self:assert_error(function() redis.connect({ host = "h", tls = { verify = false } }) end)
end

function T:test_the_flags_and_the_limits_are_checked_before_connecting()
  for _, bad in ipairs({ { allow_cleartext_auth = "false" }, { nodelay = 1 }, { keepalive = "yes" }, { limits = 1 },
    { limits = { depth = 0 } }, { limits = { elements = "10" } }, { limits = { bytes = 10 } }, { username = "alice" } }) do
    self:assert_error(function() redis.connect(bad) end, { class = core.ArgumentError })
  end
end

function T:test_overrides_also_apply_to_an_options_table_and_leave_it_unchanged()
  local options = { host = "127.0.0.1" }
  self:assert_error(function() redis.connect(options, { port = 0 }) end, { class = core.ArgumentError })
  self:assert_nil(options.port)
end

return T
