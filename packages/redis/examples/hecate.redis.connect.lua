-- Connect, set a value and read it back. `HECATE_REDIS_URL` names the server
-- (default redis://127.0.0.1:6379); a null reply is nil.
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  connection:command("SET", "example:greeting", "hello", "EX", 60)
  print(connection:command("GET", "example:greeting"))
  -- Prints: hello
  print(connection:command("GET", "example:absent"))
  -- Prints: nil
  connection:command("DEL", "example:greeting")
end)
