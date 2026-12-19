-- A transaction: MULTI, the commands and EXEC in one write. With WATCH on a
-- connection of its own, a key changed by someone else aborts the transaction.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  local other <close> = redis.connect(url)
  connection:command("SET", "example:balance", 100)
  local replies = connection:transaction(function(transaction)
    transaction:command("DECRBY", "example:balance", 30)
    transaction:command("INCRBY", "example:other", 30)
  end)
  print(replies[1], replies[2])
  -- Prints: 70	30

  connection:command("WATCH", "example:balance")
  other:command("SET", "example:balance", 0) -- someone else writes
  local ok, err = pcall(connection.transaction, connection, function(transaction)
    transaction:command("DECRBY", "example:balance", 10)
  end)
  print(ok, core.is_instance_of(err, redis.TransactionAbortedError))
  -- Prints: false	true
  connection:command("DEL", "example:balance", "example:other")
end)
