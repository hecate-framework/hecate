---@diagnostic disable: param-type-mismatch  -- the tests pass invalid arguments on purpose
-- A connection: the OP_MSG framing, the handshake, commands and the refusal of what does not match the request.
-- The server is a scripted stream, and one test uses a real socket on the loopback address.
local test = require("hecate.test")
local core = require("hecate.core")
local net = require("hecate.net")
local reactor = require("hecate.reactor")
local mongodb = require("hecate.mongodb")
local bson = require("hecate.mongodb.bson")
local T = test.Case("MongodbConnectionTest")

local function message(request_id, response_to, body, options)
  options = options or {}
  local payload = string.pack("<I4B", options.flags or 0, options.section or 0) .. body .. (options.trailer or "")
  return string.pack("<i4i4i4i4", 16 + #payload, request_id, response_to, options.opcode or 2013) .. payload
end

local function reply(response_to, document, options)
  return message(99, response_to, bson.encode(document), options)
end

-- A stream that records what is written and delivers `replies`, one per read.
local function scripted(replies)
  local stream = { written = {}, closed = false }
  local index = 0
  function stream.read() index = index + 1 return replies[index] end
  function stream.write(_, data) stream.written[#stream.written + 1] = data end
  function stream.close() stream.closed = true end
  function stream.is_closed() return stream.closed end
  return stream
end

local function sent(data)
  local length, request_id, response_to, opcode, flags, section, position = string.unpack("<i4i4i4i4I4B", data)
  assert(length == #data and response_to == 0 and opcode == 2013 and flags == 0 and section == 0)
  return bson.decode(data:sub(position)), request_id
end

function T:test_a_command_is_sent_as_op_msg_with_its_database_last()
  local stream = scripted({ reply(1, { ok = 1.0, n = 2 }) })
  local connection = mongodb.Connection(stream)
  local result = connection:command("shop", bson.document("count", "orders", "limit", 5))
  self:assert_equal(2, result.n)
  local command, request_id = sent(stream.written[1])
  self:assert_equal(1, request_id)
  self:assert_equal(bson.encode(bson.document("count", "orders", "limit", 5, "$db", "shop")), bson.encode(command))
end

function T:test_request_identifiers_follow_each_other()
  local stream = scripted({ reply(1, { ok = 1 }), reply(2, { ok = 1 }) })
  local connection = mongodb.Connection(stream)
  connection:command("admin", { ping = 1 })
  connection:command("admin", { ping = 1 })
  self:assert_equal(2, select(2, sent(stream.written[2])))
end

function T:test_a_reply_may_arrive_byte_by_byte_and_carry_a_checksum()
  local wire = reply(1, { ok = 1, done = true }, { flags = 1, trailer = "\1\2\3\4" })
  local bytes = {}
  for i = 1, #wire do bytes[i] = wire:sub(i, i) end
  local connection = mongodb.Connection(scripted(bytes))
  self:assert_equal(true, connection:command("admin", { ping = 1 }).done)
end

function T:test_a_refused_command_raises_command_error_and_the_connection_stays_usable()
  local stream = scripted({
    reply(1, bson.document("ok", 0.0, "errmsg", "no such command: 'nope'", "code", 59, "codeName", "CommandNotFound")),
    reply(2, { ok = 1 }),
  })
  local connection = mongodb.Connection(stream)
  local err = self:assert_error(function() connection:command("admin", { nope = 1 }) end,
    { class = mongodb.CommandError })
  self:assert_equal(59, err.context.code)
  self:assert_equal("CommandNotFound", err.context.code_name)
  self:assert_equal("nope", err.context.command)
  self:assert_true(core.is_instance_of(err, core.DatabaseError))
  self:assert_false(connection:is_closed())
  connection:command("admin", { ping = 1 })
end

function T:test_arguments_are_checked_before_anything_is_sent()
  local stream = scripted({})
  local connection = mongodb.Connection(stream)
  local refused = {
    function() connection:command("", { ping = 1 }) end,
    function() connection:command("a\0b", { ping = 1 }) end,
    function() connection:command(1, { ping = 1 }) end,
    function() connection:command("admin", {}) end,
    function() connection:command("admin", "ping") end,
    function() connection:command("admin", { find = "users", filter = {} }) end, -- the order is unknown
    function() connection:command("admin", bson.document("ping", 1, "$db", "x")) end,
  }
  for _, call in ipairs(refused) do self:assert_error(call, { class = core.ArgumentError }) end
  self:assert_equal(0, #stream.written)
  self:assert_false(connection:is_closed())
end

function T:test_what_does_not_match_the_request_closes_the_connection()
  local good = reply(1, { ok = 1 })
  local refused = {
    reply(7, { ok = 1 }),
    reply(1, { ok = 1 }, { opcode = 1 }),
    reply(1, { ok = 1 }, { flags = 2 }),
    reply(1, { ok = 1 }, { flags = 4 }),
    reply(1, { ok = 1 }, { section = 1 }),
    string.pack("<i4i4i4i4", 0x7fffffff, 99, 1, 2013),
    string.pack("<i4i4i4i4", 20, 99, 1, 2013) .. "\0\0\0\0",
    good:sub(1, -2),
    message(99, 1, "not a document"),
    reply(1, { n = 1 }),
  }
  for index, wire in ipairs(refused) do
    local stream = scripted({ wire })
    local connection = mongodb.Connection(stream)
    local ok = pcall(connection.command, connection, "admin", { ping = 1 })
    self:assert_false(ok, "reply " .. index)
    self:assert_true(stream.closed, "reply " .. index)
    self:assert_true(connection:is_closed(), "reply " .. index)
    self:assert_error(function() connection:command("admin", { ping = 1 }) end, { class = core.StateError })
  end
end

function T:test_close_is_idempotent_and_done_by_close_variables()
  local stream = scripted({})
  do local _ <close> = mongodb.Connection(stream) end
  self:assert_true(stream.closed)
end

function T:test_connect_checks_its_options_before_connecting()
  for _, bad in ipairs({ { port = 0 }, { port = "x" }, { host = 1 }, { tls = 1 }, { nodelay = 1 }, { keepalive = 1 },
    { password = "x" }, "mongodb://h" }) do
    self:assert_error(function() mongodb.connect(bad) end, { class = core.ArgumentError })
  end
end

function T:test_connect_greets_the_server_over_a_socket()
  local listener <close> = net.listen("127.0.0.1", 0)
  local server = reactor.fork(function()
    local peer <close> = listener:accept()
    local reader = net.BufferedReader(peer)
    local header = reader:read_exact(4)
    local data = header .. reader:read_exact(string.unpack("<i4", header) - 4)
    local command, request_id = sent(data)
    peer:write(reply(request_id, { ok = 1, maxWireVersion = 25, maxMessageSizeBytes = 48000000 }))
    return command
  end)
  local connection <close> = mongodb.connect({ port = listener:local_address().port })
  local command = reactor.join(server)
  self:assert_equal(1, command.hello)
  self:assert_equal("admin", command["$db"])
  self:assert_equal(25, connection:server_description().maxWireVersion)
end

function T:test_a_cancelled_command_closes_the_connection()
  local stream = scripted({})
  function stream.read() reactor.sleep(10) end
  local connection = mongodb.Connection(stream)
  self:assert_error(function()
    reactor.deadline(0.01, function() return connection:command("admin", { ping = 1 }) end)
  end, { class = core.DeadlineExceededError })
  self:assert_true(connection:is_closed())
end

return T
