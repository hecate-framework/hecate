-- A pipeline: one write, one reply per command, in order. A failing command
-- is a RedisError value at its position; the others ran.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  local replies = connection:pipeline(function(pipeline)
    pipeline:command("SET", "example:counter", 10)
    pipeline:command("INCR", "example:counter")
    pipeline:command("LPUSH", "example:counter", "x") -- the key holds a string
    pipeline:command("GET", "example:counter")
  end)
  print(#replies, replies[1], replies[2], replies[4])
  -- Prints: 4	OK	11	11
  print(core.is_instance_of(replies[3], redis.RedisError), replies[3].context.kind)
  -- Prints: true	WRONGTYPE
  connection:command("DEL", "example:counter")
end)
