-- LISTEN and NOTIFY: one connection listens, another sends. The payload
-- is bound, never written into SQL.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local listener <close> = postgresql.connect(url)
  local sender <close> = postgresql.connect(url)
  listener:listen("bookshelf_events")
  sender:notify("bookshelf_events", "a book was added")
  local notification = reactor.deadline(5, listener.next_notification, listener)
  print(notification.channel, notification.payload)
  -- Prints: bookshelf_events	a book was added
end)
