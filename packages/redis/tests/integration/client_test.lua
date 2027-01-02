-- The client against a real server: `HECATE_REDIS_URL` names one (a service container in CI); without it a
-- `redis-server` or `valkey-server` found on the PATH is started on a free port for each test. With none, the
-- tests are skipped visibly, and fail when `HECATE_REQUIRE_REDIS=1`.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local redis = require("hecate.redis")
local T = test.Case("RedisClientTest")

-- Keys are unique to a run, so a shared server (HECATE_REDIS_URL) can be reused and nothing is flushed.
local RUN = ("%d-%d"):format(os.time(), math.random(1, 1000000))
local function K(name) return "hecate-test:" .. RUN .. ":" .. name end

local function free_port()
  local listener = net.listen("127.0.0.1", 0, { family = "inet" })
  local port = listener:local_address().port
  listener:close()
  return port
end

local function on_path(program)
  local ok, result = pcall(reactor.run_process, program, { "--version" })
  return ok and result.code == 0
end

-- Runs `fn(url)` with a server; returns false (and prints) when none is available.
local function with_server(self, fn, extra)
  local url = os.getenv("HECATE_REDIS_URL")
  if url and extra then print("SKIP: this test needs its own server") return false end
  if url then fn(url) return true end
  local program
  for _, candidate in ipairs({ "redis-server", "valkey-server" }) do
    if on_path(candidate) then program = candidate break end
  end
  if not program then
    if os.getenv("HECATE_REQUIRE_REDIS") == "1" then self:fail("no Redis server: set HECATE_REDIS_URL or install redis-server") end
    print("SKIP: no Redis server")
    return false
  end
  local port = free_port()
  local args = { "--port", tostring(port), "--bind", "127.0.0.1", "--save", "", "--appendonly", "no" }
  for _, argument in ipairs(extra or {}) do args[#args + 1] = argument end
  local child = reactor.spawn(program, args, { stdout = "ignore", stderr = "ignore" })
  local ok, err = pcall(function()
    local address = "redis://127.0.0.1:" .. port
    for attempt = 1, 100 do
      local connected, probe = pcall(redis.connect, address, { password = extra and "right" or nil })
      if connected then probe:close() break end
      if attempt == 100 then error(probe, 0) end
      reactor.sleep(0.05)
    end
    fn(address)
  end)
  child:kill("SIGKILL")
  child:wait()
  if not ok then error(err, 0) end
  return true
end

function T:test_commands_roundtrip_every_scalar_type()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    self:assert_equal(3, c:protocol())
    self:assert_equal("OK", c:command("SET", K("k"), "v"))
    self:assert_equal("v", c:command("GET", K("k")))
    self:assert_nil(c:command("GET", K("absent")))
    self:assert_equal(1, c:command("INCR", K("n")))
    self:assert_equal("a\r\nb\0c", (function() c:command("SET", K("bin"), "a\r\nb\0c") return c:command("GET", K("bin")) end)())
    c:command("HSET", K("h"), "f", "1", "g", "2")
    local map = c:command("HGETALL", K("h"))
    self:assert_equal("1", map.f)
    self:assert_equal("2", map.g)
    self:assert_equal(2.5, c:command("INCRBYFLOAT", K("x"), 2.5) + 0)
    local list = c:command("MGET", K("k"), K("absent"))
    self:assert_equal("v", list[1])
    self:assert_true(list[2] == redis.null)
  end)
end

function T:test_a_server_error_is_raised_with_its_kind_and_the_connection_stays_usable()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    c:command("SET", K("s"), "x")
    local err = self:assert_error(function() c:command("LPUSH", K("s"), "y") end, { class = redis.RedisError })
    self:assert_equal("WRONGTYPE", err.context.kind)
    self:assert_equal("LPUSH", err.context.command)
    self:assert_equal("x", c:command("GET", K("s")))
  end)
end

function T:test_the_protocol_can_be_forced_to_resp2()
  with_server(self, function(url)
    local c <close> = redis.connect(url, { protocol = 2 })
    self:assert_equal(2, c:protocol())
    c:command("HSET", K("h"), "f", "1")
    local flat = c:command("HGETALL", K("h")) -- RESP2: a flat list
    self:assert_equal("f", flat[1])
    self:assert_equal("1", flat[2])
  end)
end

function T:test_a_pipeline_sends_one_write_and_matches_replies_to_requests_with_errors_in_place()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    local replies = c:pipeline(function(p)
      p:command("SET", K("a"), "1")
      p:command("LPUSH", K("a"), "x") -- WRONGTYPE
      p:command("GET", K("a"))
      p:command("GET", K("absent"))
      p:command("INCR", K("a"))
    end)
    self:assert_equal(5, #replies)
    self:assert_equal("OK", replies[1])
    self:assert_true(core.is_instance_of(replies[2], redis.RedisError))
    self:assert_equal("LPUSH", replies[2].context.command)
    self:assert_equal("1", replies[3])
    self:assert_true(replies[4] == redis.null)
    self:assert_equal(2, replies[5])
    self:assert_equal(0, #c:pipeline(function() end))
  end)
end

function T:test_a_large_pipeline_does_not_deadlock()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    local value = string.rep("x", 1000)
    local replies = c:pipeline(function(p)
      for i = 1, 5000 do p:command("SET", K("k") .. i, value) end
      for i = 1, 5000 do p:command("GET", K("k") .. i) end
    end)
    self:assert_equal(10000, #replies)
    self:assert_equal(value, replies[10000])
  end)
end

function T:test_concurrent_tasks_share_one_connection_and_get_their_own_replies()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    local futures = {}
    for i = 1, 50 do
      futures[i] = reactor.fork(function()
        c:command("SET", K("c") .. i, tostring(i))
        return c:command("GET", K("c") .. i)
      end)
    end
    for i = 1, 50 do self:assert_equal(tostring(i), reactor.join(futures[i])) end
  end)
end

function T:test_a_transaction_returns_the_replies_of_exec()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    local replies = c:transaction(function(t)
      t:command("SET", K("t"), "1")
      t:command("INCR", K("t"))
      t:command("LPUSH", K("t"), "x") -- fails at run time, does not roll back
    end)
    self:assert_equal("OK", replies[1])
    self:assert_equal(2, replies[2])
    self:assert_true(core.is_instance_of(replies[3], redis.RedisError))
    self:assert_equal("2", c:command("GET", K("t")))
  end)
end

function T:test_a_transaction_with_a_refused_command_raises_execabort()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    local err = self:assert_error(function()
      c:transaction(function(t) t:command("SET", K("t2"), "1") t:command("NOSUCHCOMMAND") end)
    end, { class = redis.RedisError })
    self:assert_equal("EXECABORT", err.context.kind)
    self:assert_nil(c:command("GET", K("t2")))
  end)
end

function T:test_a_watched_key_that_changed_aborts_the_transaction()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    local other <close> = redis.connect(url)
    c:command("SET", K("w"), "1")
    c:command("WATCH", K("w"))
    other:command("SET", K("w"), "2")
    self:assert_error(function() c:transaction(function(t) t:command("SET", K("w"), "3") end) end,
      { class = redis.TransactionAbortedError })
    self:assert_equal("2", c:command("GET", K("w")))
  end)
end

function T:test_publish_subscribe_delivers_messages_and_pattern_messages()
  with_server(self, function(url)
    local publisher <close> = redis.connect(url)
    local subscription <close> = redis.connect(url):subscribe({ "news" }, { "log.*" })
    -- wait for both acknowledgements through a first message
    local received = reactor.fork(function()
      local messages = {}
      for _ = 1, 2 do messages[#messages + 1] = subscription:next() end
      return messages
    end)
    local deadline = reactor.now() + 5
    while reactor.now() < deadline do
      if publisher:command("PUBLISH", "news", "hello") > 0 then break end
      reactor.sleep(0.01)
    end
    while reactor.now() < deadline do
      if publisher:command("PUBLISH", "log.error", "boom") > 0 then break end
      reactor.sleep(0.01)
    end
    local messages = reactor.join(received)
    self:assert_equal("message", messages[1].kind)
    self:assert_equal("news", messages[1].channel)
    self:assert_equal("hello", messages[1].payload)
    self:assert_equal("pmessage", messages[2].kind)
    self:assert_equal("log.*", messages[2].pattern)
    self:assert_equal("log.error", messages[2].channel)
    self:assert_equal("boom", messages[2].payload)
  end)
end

function T:test_a_subscription_works_in_resp2_and_survives_a_cancelled_wait()
  with_server(self, function(url)
    local publisher <close> = redis.connect(url)
    local subscription <close> = redis.connect(url, { protocol = 2 }):subscribe({ "c" })
    self:assert_error(function() reactor.deadline(0.2, function() return subscription:next() end) end,
      { class = core.DeadlineExceededError })
    self:assert_false(subscription:is_closed())
    local received = reactor.fork(function() return subscription:next() end)
    local deadline = reactor.now() + 5
    while reactor.now() < deadline do
      if publisher:command("PUBLISH", "c", "after") > 0 then break end
      reactor.sleep(0.01)
    end
    local message = reactor.join(received)
    self:assert_equal("after", message.payload)
    self:assert_equal(1, subscription:count())
  end)
end

function T:test_push_messages_between_replies_do_not_shift_pipelined_replies()
  with_server(self, function(url)
    local pushes = {}
    local c <close> = redis.connect(url, { on_push = function(push) pushes[#pushes + 1] = push.kind end })
    local other <close> = redis.connect(url)
    c:command("SET", K("tracked"), "1")
    c:command("CLIENT", "TRACKING", "ON")
    c:command("GET", K("tracked"))
    other:command("SET", K("tracked"), "2") -- the server pushes `invalidate` to `c`
    local replies = c:pipeline(function(p)
      p:command("ECHO", "first")
      p:command("ECHO", "second")
    end)
    self:assert_equal("first", replies[1])
    self:assert_equal("second", replies[2])
    self:assert_equal("invalidate", pushes[1])
  end)
end

function T:test_two_computations_waiting_on_one_subscription_each_get_a_whole_message()
  with_server(self, function(url)
    local publisher <close> = redis.connect(url)
    local channel = K("two")
    local subscription <close> = redis.connect(url):subscribe({ channel })
    local first = reactor.fork(function() return subscription:next() end)
    local second = reactor.fork(function() return subscription:next() end)
    local deadline = reactor.now() + 5
    while reactor.now() < deadline do
      if publisher:command("PUBLISH", channel, "a") > 0 then break end
      reactor.sleep(0.01)
    end
    publisher:command("PUBLISH", channel, "b")
    local payloads = { reactor.join(first).payload, reactor.join(second).payload }
    table.sort(payloads)
    self:assert_equal("a", payloads[1])
    self:assert_equal("b", payloads[2])
  end)
end

function T:test_closing_a_subscription_ends_a_pending_wait_with_nil()
  with_server(self, function(url)
    local subscription <close> = redis.connect(url):subscribe({ K("closing") })
    local waiting = reactor.fork(function() return { message = subscription:next() } end)
    reactor.sleep(0.05)
    subscription:close()
    self:assert_nil(reactor.join(waiting).message)
    self:assert_nil(subscription:next())
  end)
end

function T:test_a_cancelled_command_closes_the_connection_so_replies_never_mismatch()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    self:assert_error(function() reactor.deadline(0.1, function() return c:command("BLPOP", K("empty"), 5) end) end,
      { class = core.DeadlineExceededError })
    self:assert_true(c:is_closed())
    self:assert_error(function() c:command("GET", K("k")) end, { class = core.StateError })
  end)
end

function T:test_a_wrong_password_is_a_redis_error_and_the_right_one_logs_in()
  with_server(self, function(url)
    local err = self:assert_error(function() redis.connect(url, { password = "nope" }) end)
    self:assert_true(core.is_instance_of(err, redis.RedisError))
    self:assert_equal("WRONGPASS", err.context.kind)
    local missing = self:assert_error(function() redis.connect(url) end)
    self:assert_equal("NOAUTH", missing.context.kind)
    local c <close> = redis.connect(url, { password = "right", protocol = 2 })
    self:assert_equal("PONG", c:command("PING"))
    local c3 <close> = redis.connect(url, { password = "right", client_name = "hecate-test" })
    self:assert_equal("hecate-test", c3:command("CLIENT", "GETNAME"))
  end, { "--requirepass", "right" })
end

function T:test_a_database_is_selected_from_the_url()
  with_server(self, function(url)
    -- overrides, not a path appended to the URL: `url` may already name a database
    local a <close> = redis.connect(url, { database = 1 })
    local b <close> = redis.connect(url, { database = 2 })
    a:command("SET", K("d"), "one")
    self:assert_nil(b:command("GET", K("d")))
  end)
end

function T:test_commands_that_break_reply_matching_are_refused_before_anything_is_sent()
  with_server(self, function(url)
    local c <close> = redis.connect(url)
    for _, name in ipairs({ "SUBSCRIBE", "psubscribe", "MONITOR", "MULTI", "EXEC" }) do
      self:assert_error(function() c:command(name, "x") end, { class = core.ArgumentError })
    end
    self:assert_error(function() c:command("CLIENT", "REPLY", "OFF") end, { class = core.ArgumentError })
    self:assert_error(function() c:pipeline(function(p) p:command("SUBSCRIBE", "x") end) end, { class = core.ArgumentError })
    self:assert_error(function() c:command("SET", K("nilarg"), nil, "EX", "10") end, { class = core.ArgumentError })
    self:assert_equal("PONG", c:command("PING")) -- still usable
  end)
end

return T
