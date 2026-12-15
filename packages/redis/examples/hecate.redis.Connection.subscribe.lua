-- Publish and subscribe: a subscription owns its connection, so the
-- publisher uses another one.
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local publisher <close> = redis.connect(url)
  local subscription <close> = redis.connect(url):subscribe({ "example:news" }, { "example:log.*" })
  local received = reactor.fork(function()
    return { subscription:next(), subscription:next() }
  end)
  -- PUBLISH returns the number of receivers: retry until the subscription is registered
  while publisher:command("PUBLISH", "example:news", "hello") == 0 do reactor.sleep(0.01) end
  while publisher:command("PUBLISH", "example:log.error", "boom") == 0 do reactor.sleep(0.01) end
  local first, second = table.unpack(reactor.join(received))
  print(first.kind, first.channel, first.payload)
  -- Prints: message	example:news	hello
  print(second.kind, second.pattern, second.channel, second.payload)
  -- Prints: pmessage	example:log.*	example:log.error	boom
end)
