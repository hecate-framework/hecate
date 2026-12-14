---@diagnostic disable: param-type-mismatch  -- the tests pass invalid arguments on purpose
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local T = test.Case("UdpTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local LOOPBACK = "127.0.0.1"

--- Runs `fn` on a reactor and checks that no libuv handle is left open.
local function run(self, fn)
  local before = reactor.Reactor.open_handles()
  local result = reactor.run(fn)
  self:assert_equal(before, reactor.Reactor.open_handles())
  return result
end

function T:test_datagram_round_trip_with_sender_address()
  local result = run(self, function()
    local server <close> = reactor.bind_udp(LOOPBACK, 0)
    local client <close> = reactor.bind_udp(LOOPBACK, 0)
    client:send_to(LOOPBACK, server:local_address().port, "ping")
    local data, from = server:receive_from()
    server:send_to(from.ip, from.port, data:upper())
    local reply, back = client:receive_from()
    return { data = data, from = from, reply = reply, back = back, client_port = client:local_address().port,
      server_port = server:local_address().port }
  end)
  self:assert_equal("ping", result.data)
  self:assert_equal("PING", result.reply)
  self:assert_equal(LOOPBACK, result.from.ip)
  self:assert_equal("inet", result.from.family)
  self:assert_equal(result.client_port, result.from.port)
  self:assert_equal(result.server_port, result.back.port)
end

function T:test_receive_suspends_until_a_datagram_arrives()
  local data = run(self, function()
    local server <close> = reactor.bind_udp(LOOPBACK, 0)
    local port = server:local_address().port
    reactor.fork(function()
      local client <close> = reactor.bind_udp(LOOPBACK, 0)
      -- Send only once the receiver is parked (bounded poll, no fixed delay).
      for _ = 1, 5000 do
        if server._receiving then break end ---@diagnostic disable-line: invisible
        reactor.sleep(0.001)
      end
      client:send_to(LOOPBACK, port, "late")
    end)
    return (server:receive_from())
  end)
  self:assert_equal("late", data)
end

function T:test_a_second_concurrent_receive_is_a_state_error()
  local err = run(self, function()
    local server <close> = reactor.bind_udp(LOOPBACK, 0)
    local first = reactor.fork(function() return server:receive_from() end)
    for _ = 1, 5000 do
      if server._receiving then break end ---@diagnostic disable-line: invisible
      reactor.sleep(0.001)
    end
    local ok, failure = pcall(server.receive_from, server)
    self:assert_false(ok)
    first:cancel()
    return failure
  end)
  self:assert_true(core.is_instance_of(err, core.StateError), tostring(err))
end

function T:test_cancelled_receive_keeps_socket_and_loses_nothing()
  local data = run(self, function()
    local server <close> = reactor.bind_udp(LOOPBACK, 0)
    local port = server:local_address().port
    local ok = pcall(reactor.deadline, 0.02, function() server:receive_from() end)
    local client <close> = reactor.bind_udp(LOOPBACK, 0)
    client:send_to(LOOPBACK, port, "after")
    return { ok = ok, data = (server:receive_from()), closed = server:is_closed() }
  end)
  self:assert_false(data.ok)
  self:assert_false(data.closed)
  self:assert_equal("after", data.data)
end

function T:test_close_wakes_a_waiting_receiver_with_transport_error()
  local err = run(self, function()
    local server = reactor.bind_udp(LOOPBACK, 0)
    local waiter = reactor.fork(function() return pcall(server.receive_from, server) end)
    for _ = 1, 5000 do -- let the receiver park (bounded poll)
      if server._receiving then break end ---@diagnostic disable-line: invisible
      reactor.sleep(0.001)
    end
    self:assert_true(server._receiving, "the receiver parked") ---@diagnostic disable-line: invisible
    server:close()
    server:close() -- idempotent
    local ok, e = waiter:value()
    return ok and nil or e
  end)
  self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
  self:assert_equal("ECANCELED", err.context.errno)
end

function T:test_closed_socket_raises_ebadf()
  run(self, function()
    local socket = reactor.bind_udp(LOOPBACK, 0)
    socket:close()
    local err = self:assert_error(function() socket:send_to(LOOPBACK, 9, "x") end)
    self:assert_equal("EBADF", err.context.errno)
  end)
end

function T:test_invalid_arguments_and_bind_failure()
  run(self, function()
    local taken <close> = reactor.bind_udp(LOOPBACK, 0)
    local err = self:assert_error(function() reactor.bind_udp(LOOPBACK, taken:local_address().port) end)
    self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
    err = self:assert_error(function() reactor.bind_udp("not-an-address", 0) end)
    self:assert_equal("EINVAL", err.context.errno)
    self:assert_true(core.is_instance_of(self:assert_error(function() reactor.bind_udp(LOOPBACK, -1) end), core.ArgumentError))
    self:assert_true(core.is_instance_of(self:assert_error(function() taken:send_to(LOOPBACK, 9, 1) end), core.ArgumentError))
  end)
end

function T:test_a_truncated_datagram_is_discarded_whole_and_the_socket_stays_usable()
  -- libuv's receive buffer (64 KiB) exceeds any UDP payload, so truncation is reached through
  -- the smallest seam: a handle that reports `partial`, as libuv does for a short buffer.
  local callback
  local handle = {
    recv_start = function(_, fn) callback = fn return 0 end,
    recv_stop = function() callback = nil end,
    close = function() end,
    is_closing = function() return false end,
  }
  local address = { ip = LOOPBACK, port = 9, family = "inet" }
  run(self, function()
    local socket <close> = reactor.UdpSocket(handle)
    local function feed(...)
      local args = table.pack(...)
      reactor.fork(function()
        for _ = 1, 5000 do
          if callback then break end
          reactor.sleep(0.001)
        end
        callback(table.unpack(args, 1, args.n))
      end)
    end
    feed(nil, "head of a larger datag", address, { partial = true })
    local err = self:assert_error(function() socket:receive_from() end)
    self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
    self:assert_equal("EMSGSIZE", err.context.errno)
    self:assert_equal("receive_from", err.context.operation)
    self:assert_false(socket:is_closed())
    feed(nil, "whole", address, {})
    self:assert_equal("whole", (socket:receive_from())) -- the next datagram is delivered intact
  end)
end

function T:test_a_datagram_larger_than_the_mtu_is_delivered_whole()
  local size = 8000 -- above any MTU (fragmented) and below the 9216-byte limit that macOS puts on a sent datagram
  local data = run(self, function()
    local server <close> = reactor.bind_udp(LOOPBACK, 0)
    local client <close> = reactor.bind_udp(LOOPBACK, 0)
    client:send_to(LOOPBACK, server:local_address().port, string.rep("x", size))
    return (server:receive_from())
  end)
  self:assert_equal(size, #data)
end

function T:test_datagrams_sent_to_a_socket_nobody_reads_are_dropped_not_merged_or_cut()
  -- Delivery is not guaranteed: the kernel queue is finite, so a flood to an idle socket loses
  -- datagrams (no retransmission, no error for the sender); the survivors arrive whole.
  local count, size, received, whole = 4000, 1000, 0, true
  run(self, function()
    local server <close> = reactor.bind_udp(LOOPBACK, 0)
    local client <close> = reactor.bind_udp(LOOPBACK, 0)
    local port = server:local_address().port
    local payload = string.rep("d", size)
    for _ = 1, count do client:send_to(LOOPBACK, port, payload) end
    pcall(reactor.deadline, 0.3, function()
      while true do
        local data = server:receive_from()
        received = received + 1
        if data ~= payload then whole = false end
      end
    end)
  end)
  -- How many survive depends on the queue size of the operating system: only their integrity is asserted.
  self:assert_true(received <= count, "received " .. received .. " of " .. count)
  self:assert_true(whole)
end

return require("hecate.core").finalise(T)
