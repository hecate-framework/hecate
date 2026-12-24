-- The driver over a real TCP socket against a loopback server that plays a trivial PostgreSQL (no server needed).
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local postgresql = require("hecate.postgresql")
local backend = require("hecate.postgresql.backend")
local T = test.Case("PostgresqlTcpTest")

function T:test_connect_query_and_close_over_tcp()
  local listener = net.listen("127.0.0.1", 0, { family = "inet" })
  local port = listener:local_address().port
  local scope_done = false
  reactor.scope(function(scope)
    scope:fork(function()
      local stream = listener:accept()
      local respond = backend.trivial_server()
      while true do
        local chunk = stream:read()
        if chunk == nil then break end
        local reply = respond(chunk)
        if reply and #reply > 0 then stream:write(reply) end
      end
      stream:close()
      scope_done = true
    end)
    local c = postgresql.connect({ user = "bob", host = "127.0.0.1", port = port, tls = false })
    self:assert_equal("16.0", c:server_version())
    self:assert_equal(0, c:query("SELECT 1"):count())
    self:assert_true(c:ping())
    c:terminate()
  end)
  listener:close()
  self:assert_true(scope_done)
end

function T:test_a_server_that_closes_during_login_is_an_error()
  local listener = net.listen("127.0.0.1", 0, { family = "inet" })
  local port = listener:local_address().port
  reactor.scope(function(scope)
    scope:fork(function()
      local stream = listener:accept()
      stream:read()
      stream:close()
    end)
    local ok, err = pcall(postgresql.connect, { user = "bob", host = "127.0.0.1", port = port, tls = false })
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.NetworkError))
  end)
  listener:close()
end

return core.finalise(T)
