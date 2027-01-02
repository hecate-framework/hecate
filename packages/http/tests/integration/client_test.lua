---@diagnostic disable: missing-fields, param-type-mismatch, need-check-nil, assign-type-mismatch  -- the tests pass invalid arguments on purpose
-- The client against the in-repo server on port 0 (and small scripted servers for what a real server never does).
-- Order-based assertions; timeouts are small but never what a test measures.
local test = require("hecate.test")
local core = require("hecate.core")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local http = require("hecate.http")
-- Without a logger the server writes to the standard error stream (OQ-79): tests keep it quiet.
local QUIET <const> = require("hecate.log").Logger({ sinks = { require("hecate.log").MemorySink() }, severity = "debug" })
local T = test.Case("ClientTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local dir = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):gsub("/[^/]*$", "")
local support = dofile(dir .. "/../fixtures/client.lua")
local with_server = support.with_server
local Response, Client = http.Response, http.Client

local function base(port, path) return "http://127.0.0.1:" .. port .. (path or "/") end

--- A response with `value` serialised as JSON (the server never does: OQ-76 a).
local function json_response(value)
  return Response(200, { content = json.encode(value), fields = http.Fields({ { "Content-Type", "application/json" } }) })
end

--- A action that describes the request it got.
local function describe(request)
  local fields = {}
  for name, value in request.fields:lines() do fields[#fields + 1] = { name, value } end
  return json_response({
    method = request.method, target = request.target, content = request:read_content(), fields = fields,
    peer_port = request:peer_address().port,
  })
end

local function field(info, name)
  for _, pair in ipairs(info.fields) do
    if string.lower(pair[1]) == string.lower(name) then return pair[2] end
  end
end

--- A scripted server: `script(stream, index)` runs for each accepted connection. Returns the listener port and a
--- table counting the accepted connections.
local function scripted(script)
  local listener = net.listen("127.0.0.1", 0)
  local state = { accepted = 0, port = listener:local_address().port, listener = listener }
  state.loop = reactor.fork(function()
    while true do
      local ok, stream = pcall(listener.accept, listener)
      if not ok then return end
      state.accepted = state.accepted + 1
      local index = state.accepted
      reactor.fork(function()
        pcall(script, stream, index)
        stream:close()
      end)
    end
  end)
  function state.stop() listener:close() end
  return state
end

--- Reads one request head from a stream (until the blank line); nil at the end of the stream.
local function read_head(stream)
  local buffer = ""
  while not buffer:find("\r\n\r\n", 1, true) do
    local chunk = stream:read()
    if chunk == nil then return nil end
    buffer = buffer .. chunk
  end
  return buffer
end

local function run(self, fn)
  local before = reactor.Reactor.open_handles()
  reactor.run(function() reactor.deadline(25, fn) end)
  self:assert_equal(before, reactor.Reactor.open_handles(), "libuv handles left open")
end

-- Requests ----------------------------------------------------------------------------------------------------------

function T:test_get_returns_the_head_and_reads_the_content_lazily()
  with_server(self, describe, nil, function(port)
    local client <close> = Client()
    local response = client:get(base(port, "/a/b?x=1"))
    self:assert_equal(200, response.status)
    self:assert_equal("OK", response.reason)
    self:assert_nil(response.content, "the content is not read yet")
    local info = json.decode(response:read_content())
    self:assert_equal("GET", info.method)
    self:assert_equal("/a/b?x=1", info.target)
    self:assert_equal("127.0.0.1:" .. port, field(info, "Host"))
    self:assert_equal("hecate-http", field(info, "User-Agent"))
    self:assert_equal(base(port, "/a/b?x=1"), response.url)
  end)
end

function T:test_post_sends_a_string_with_its_length_and_a_function_chunked_and_a_table_as_json()
  with_server(self, describe, nil, function(port)
    local client <close> = Client()
    local info = json.decode(client:post(base(port), "hello"):read_content())
    self:assert_equal("hello", info.content)
    self:assert_equal("5", field(info, "Content-Length"))
    local streamed = json.decode(client:post(base(port), function(write) write("ab"); write(""); write("cde") end):read_content())
    self:assert_equal("abcde", streamed.content)
    self:assert_equal("chunked", field(streamed, "Transfer-Encoding"))
    self:assert_nil(field(streamed, "Content-Length"))
    local as_json = json.decode(client:post(base(port), { a = 1 }):read_content())
    self:assert_equal("application/json", field(as_json, "Content-Type"))
    local empty = json.decode(client:post(base(port)):read_content())
    self:assert_equal("0", field(empty, "Content-Length"))
  end)
end

function T:test_the_host_field_omits_a_default_port_and_brackets_ipv6()
  local url = http.url
  self:assert_equal("example.org", url.parse("http://example.org:80/").authority)
  self:assert_equal("[::1]:8080", url.parse("http://[::1]:8080/").authority)
end

function T:test_fields_and_urls_that_could_inject_or_hide_are_refused()
  with_server(self, describe, nil, function(port)
    local client <close> = Client()
    self:assert_error(function() client:get(base(port), { fields = { ["X-A"] = "1\r\nX-Injected: yes" } }) end)
    self:assert_error(function() client:get(base(port), { fields = { ["X A"] = "1" } }) end)
    self:assert_error(function() client:get("http://user:secret@127.0.0.1:" .. port .. "/") end)
    self:assert_error(function() client:get("http://127.0.0.1:" .. port .. "/a\r\nX: y") end)
    self:assert_error(function() client:get("/relative") end)
    self:assert_error(function() client:request("GE T", base(port)) end)
    self:assert_error(function() client:request("GET", base(port), { content = 42 }) end)
    local info = json.decode(client:get(base(port), { fields = { ["Host"] = "evil.example", ["Content-Length"] = "99" } }):read_content())
    self:assert_equal("127.0.0.1:" .. port, field(info, "Host"), "the Host field comes from the URL")
  end)
end

function T:test_head_204_and_304_have_no_content_and_the_connection_is_reused()
  local peers = {}
  with_server(self, function(request)
    peers[#peers + 1] = request:peer_address().port
    if request.path == "/204" then return Response(204) end
    if request.path == "/304" then return Response(304) end
    return Response(200, { content = "hello" })
  end, nil, function(port)
    local client <close> = Client()
    local head = client:head(base(port, "/x"))
    self:assert_equal("5", head.fields:get("Content-Length"))
    self:assert_equal("", head:read_content())
    self:assert_equal("", client:get(base(port, "/204")):read_content())
    self:assert_equal("", client:get(base(port, "/304")):read_content())
    self:assert_equal("hello", client:get(base(port, "/x")):read_content())
    self:assert_equal(peers[1], peers[4], "one connection served all four requests")
  end)
end

function T:test_the_response_content_streams_chunk_by_chunk()
  with_server(self, function()
    return Response(200, { content = function(write) for i = 1, 5 do write(("chunk" .. i):rep(1000)) reactor.sleep(0.01) end end })
  end, nil, function(port)
    local client <close> = Client()
    local response = client:get(base(port))
    local stream, count, total = response:stream_content(), 0, 0
    while true do
      local chunk = stream:read()
      if chunk == nil then break end
      count, total = count + 1, total + #chunk
    end
    self:assert_equal(30000, total)
    self:assert_true(count >= 2, "several chunks, not one buffer: " .. count)
  end)
end

function T:test_read_content_has_no_default_limit()
  -- OQ-71 / OQ-66: no default bound (the owner's decision, as for `run_process`); a bound is opt-in, per client or per request.
  local size = 11 * 1048576
  with_server(self, function() return Response(200, { content = ("x"):rep(size) }) end, nil, function(port)
    local client <close> = Client()
    self:assert_equal(size, #client:get(base(port)):read_content())
  end)
end

function T:test_read_content_is_bounded_by_the_limit()
  with_server(self, function() return Response(200, { content = ("x"):rep(1000) }) end, nil, function(port)
    local client <close> = Client({ max_content = 100 })
    local err = self:assert_error(function() client:get(base(port)):read_content() end)
    self:assert_true(core.is_instance_of(err, http.ContentError))
    self:assert_equal("too_large", err.context.reason)
    self:assert_nil(err.context.status, "a status is the server's to give, not the client's (OQ-82)")
    local roomy <close> = Client()
    local ok = roomy:get(base(port)):read_content(5000)
    self:assert_equal(1000, #ok)
    local lowered = self:assert_error(function() roomy:get(base(port)):read_content(10) end)
    self:assert_equal("too_large", lowered.context.reason)
    self:assert_nil(lowered.context.status, "a limit given to read_content gives no status either")
  end)
end

-- Pool ----------------------------------------------------------------------------------------------------------------

function T:test_a_connection_is_reused_while_idle_and_not_after_the_idle_timeout()
  run(self, function()
    local server = scripted(function(stream)
      while read_head(stream) do stream:write(support.ok("x")) end
    end)
    local client <close> = Client({ idle_timeout = 0.5 })
    client:get(base(server.port)):read_content()
    client:get(base(server.port)):read_content()
    self:assert_equal(1, server.accepted, "reused")
    reactor.sleep(0.7)
    client:get(base(server.port)):read_content()
    self:assert_equal(2, server.accepted, "the idle connection expired")
    server.stop()
  end)
end

function T:test_a_response_holds_its_connection_until_read_or_closed_and_close_discards_it()
  local ports = {} -- the client port of each request, in order of arrival
  with_server(self, function(request)
    ports[#ports + 1] = request:peer_address().port
    return Response(200, { content = tostring(ports[#ports]) })
  end, nil, function(port)
    local client <close> = Client()
    local first = client:get(base(port))
    local second = client:get(base(port)) -- the first still holds its connection: a second one opens
    self:assert_true(ports[1] ~= ports[2], "two responses held, two connections")
    first:read_content()
    second:read_content()
    local unread = client:get(base(port)) -- reuses one of the two pooled connections
    unread:close() -- not read: the connection is dropped, not pooled
    unread:close() -- idempotent
    client:get(base(port)):read_content()
    self:assert_true(ports[4] ~= ports[3], "the connection of the unread response was dropped, not reused")
    self:assert_true(ports[4] == ports[1] or ports[4] == ports[2], "the other pooled connection was reused, no new one opened")
  end)
end

function T:test_max_connections_per_origin_makes_the_next_request_wait()
  with_server(self, function(request) return Response(200, { content = request.path }) end, nil, function(port)
    local client <close> = Client({ max_connections_per_origin = 1 })
    local first = client:get(base(port, "/1"))
    local order = {}
    local second = reactor.fork(function()
      local response = client:get(base(port, "/2"))
      order[#order + 1] = "second " .. response:read_content()
    end)
    reactor.sleep(0.1)
    self:assert_equal(0, #order, "waiting for the lease")
    order[#order + 1] = "first " .. first:read_content()
    second:value()
    self:assert_equal("first /1", order[1])
    self:assert_equal("second /2", order[2])
  end)
end

function T:test_a_pooled_connection_that_the_peer_closed_does_not_fail_the_next_request()
  run(self, function()
    local server = scripted(function(stream)
      read_head(stream)
      stream:write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok") -- keep-alive announced, then closed
    end)
    local client <close> = Client()
    local url = base(server.port)
    self:assert_equal("ok", client:get(url):read_content())
    reactor.sleep(0.1) -- the close arrives
    self:assert_equal("ok", client:get(url):read_content())
    self:assert_equal(2, server.accepted)
    server.stop()
    server.loop:cancel()
  end)
end

function T:test_a_reused_connection_that_dies_is_retried_for_get_and_not_for_post()
  run(self, function()
    local server = scripted(function(stream, index)
      read_head(stream)
      stream:write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
      if index == 1 then
        read_head(stream) -- the second request on the first connection: closed without an answer
        return
      end
      while read_head(stream) do stream:write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok") end
    end)
    local client <close> = Client()
    local url = base(server.port)
    self:assert_equal("ok", client:get(url):read_content())
    self:assert_equal("ok", client:get(url):read_content(), "GET retried on a new connection")
    self:assert_equal(2, server.accepted)

    local server2 = scripted(function(stream, index)
      read_head(stream)
      stream:write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
      read_head(stream)
    end)
    local other <close> = Client()
    other:get(base(server2.port)):read_content()
    local err = self:assert_error(function() other:post(base(server2.port), "data") end)
    self:assert_true(core.is_instance_of(err, core.NetworkError), tostring(err))
    self:assert_equal(1, server2.accepted, "a POST is not repeated")
    server.stop(); server.loop:cancel(); server2.stop(); server2.loop:cancel()
  end)
end

function T:test_a_closed_client_refuses_requests_and_drops_its_idle_connections()
  with_server(self, describe, nil, function(port)
    local client = Client()
    client:get(base(port)):read_content()
    client:close()
    client:close()
    local err = self:assert_error(function() client:get(base(port)) end)
    self:assert_true(core.is_instance_of(err, core.StateError), tostring(err))
  end)
end

-- Redirects -------------------------------------------------------------------------------------------------------------

local last_method -- the method of the last request that reached the final resource

local function redirecting(request)
  local path = request.path
  local function to(status, location) return Response(status, { fields = http.Fields({ { "Location", location } }) }) end
  if path == "/301" then return to(301, "/final") end
  if path == "/302" then return to(302, "/final") end
  if path == "/303" then return to(303, "/final") end
  if path == "/307" then return to(307, "/final") end
  if path == "/308" then return to(308, "/final") end
  if path == "/relative" then return to(302, "sub/page") end
  if path == "/sub/page" then return Response(200, { content = "page" }) end
  if path == "/loop-a" then return to(302, "/loop-b") end
  if path == "/loop-b" then return to(302, "/loop-a") end
  if path == "/chain" then return to(302, "/chain?" .. tostring((tonumber(request.query) or 0) + 1)) end
  last_method = request.method
  local info = { method = request.method, content = request:read_content() }
  return json_response(info)
end

function T:test_redirects_change_the_method_as_rfc_9110_section_15_4_says()
  with_server(self, redirecting, nil, function(port)
    local client <close> = Client()
    local function final(status, method, content)
      local response = client:request(method, base(port, "/" .. status), { content = content })
      return json.decode(response:read_content())
    end
    self:assert_equal("GET", final(301, "POST", "x").method)
    self:assert_equal("GET", final(302, "POST", "x").method)
    self:assert_equal("GET", final(303, "PUT", "x").method)
    self:assert_equal("PUT", final(301, "PUT", "x").method)
    local kept = final(307, "POST", "body")
    self:assert_equal("POST", kept.method)
    self:assert_equal("body", kept.content)
    self:assert_equal("POST", final(308, "POST", "body").method)
    client:request("HEAD", base(port, "/303")):close()
    self:assert_equal("HEAD", last_method, "a HEAD stays a HEAD after a 303")
  end)
end

function T:test_a_307_with_a_streamed_content_is_returned_not_followed()
  with_server(self, redirecting, nil, function(port)
    local client <close> = Client()
    local response = client:post(base(port, "/307"), function(write) write("data") end)
    self:assert_equal(307, response.status)
    response:close()
  end)
end

function T:test_a_relative_location_is_resolved_and_redirects_can_be_switched_off()
  with_server(self, redirecting, nil, function(port)
    local client <close> = Client()
    self:assert_equal("page", client:get(base(port, "/relative")):read_content())
    local raw = client:get(base(port, "/302"), { redirects = false })
    self:assert_equal(302, raw.status)
    self:assert_equal("/final", raw.fields:get("Location"))
    raw:close()
  end)
end

function T:test_redirect_loops_and_chains_beyond_the_cap_are_protocol_errors()
  with_server(self, redirecting, nil, function(port)
    local client <close> = Client({ max_redirects = 3 })
    local loop = self:assert_error(function() client:get(base(port, "/loop-a")) end)
    self:assert_true(core.is_instance_of(loop, core.ProtocolError))
    self:assert_equal("redirect_loop", loop.context.reason)
    -- The path and the query of a URL may hold a secret (CWE-532): the message names the origin only.
    self:assert_nil((tostring(loop):find("/loop-", 1, true)))
    local chain = self:assert_error(function() client:get(base(port, "/chain")) end)
    self:assert_equal("too_many_redirects", chain.context.reason)
  end)
end

function T:test_credentials_are_stripped_on_a_cross_origin_redirect_and_kept_on_the_same_origin()
  local seen = {}
  run(self, function()
    local function start(action)
      local server = http.Server(action, { port = 0, logger = QUIET })
      local listener = server:listen()
      return listener:local_address().port, server, reactor.fork(server.serve, server, listener)
    end
    local target_port, target, target_serving = start(function(request)
      seen[#seen + 1] = { authorization = request.fields:get("Authorization"), cookie = request.fields:get("Cookie") }
      return Response(200, { content = "target" })
    end)
    local port, origin, origin_serving = start(function(request)
      if request.path == "/same" then return Response(302, { fields = http.Fields({ { "Location", "/ok" } }) }) end
      if request.path == "/ok" then
        seen[#seen + 1] = { authorization = request.fields:get("Authorization"), cookie = request.fields:get("Cookie") }
        return Response(200, { content = "same" })
      end
      return Response(302, { fields = http.Fields({ { "Location", base(target_port, "/t") } }) })
    end)
    local client <close> = Client()
    local fields = { Authorization = "Bearer s3cret", Cookie = "sid=1" }
    self:assert_equal("target", client:get(base(port, "/cross"), { fields = fields }):read_content())
    local cross = seen[#seen]
    self:assert_nil(cross.authorization)
    self:assert_nil(cross.cookie)
    self:assert_equal("same", client:get(base(port, "/same"), { fields = fields }):read_content())
    local same = seen[#seen]
    self:assert_equal("Bearer s3cret", same.authorization)
    self:assert_equal("sid=1", same.cookie)
    client:close()
    target:shutdown(2)
    origin:shutdown(2)
    target_serving:value()
    origin_serving:value()
  end)
end

-- Failures --------------------------------------------------------------------------------------------------------------

function T:test_a_refused_connection_is_a_transport_error()
  run(self, function()
    local listener = net.listen("127.0.0.1", 0)
    local port = listener:local_address().port
    listener:close()
    local client <close> = Client({ connect_timeout = 5 })
    local err = self:assert_error(function() client:get(base(port)) end)
    self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
  end)
end

function T:test_a_slow_head_is_a_deadline_error_and_the_client_stays_usable()
  with_server(self, function(request)
    if request.path == "/slow" then reactor.sleep(30) end
    return Response(200, { content = "fast" })
  end, nil, function(port)
    local client <close> = Client({ head_timeout = 0.3 })
    local err = self:assert_error(function() client:get(base(port, "/slow")) end)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
    self:assert_equal("fast", client:get(base(port, "/fast")):read_content())
  end)
end

function T:test_content_that_stalls_between_reads_is_a_content_error_and_the_connection_is_dropped()
  with_server(self, function()
    return Response(200, { content = function(write, flush) write("first"); flush(); reactor.sleep(30) end })
  end, nil, function(port)
    local client <close> = Client({ content_timeout = 0.3 })
    local response = client:get(base(port))
    local stream = response:stream_content()
    self:assert_equal("first", stream:read())
    local err = self:assert_error(function() stream:read() end)
    self:assert_true(core.is_instance_of(err, http.ContentError), tostring(err))
    self:assert_equal("timeout", err.context.reason)
    self:assert_nil(err.context.status)
    self:assert_true(core.is_instance_of(err.cause, core.DeadlineExceededError), "the expired read is the cause")
    self:assert_true(stream:is_finished() == false)
  end)
end

function T:test_content_that_stalls_past_the_whole_exchange_deadline_is_a_deadline_error()
  with_server(self, function()
    return Response(200, { content = function(write, flush) write("first"); flush(); reactor.sleep(30) end })
  end, nil, function(port)
    local client <close> = Client({ content_timeout = 20, request_timeout = 0.5 })
    local stream = client:get(base(port)):stream_content()
    self:assert_equal("first", stream:read())
    local err = self:assert_error(function() stream:read() end)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError), tostring(err))
  end)
end

function T:test_the_total_timeout_covers_the_whole_request()
  with_server(self, function()
    return Response(200, { content = function(write) for _ = 1, 100 do write("x"); reactor.sleep(0.05) end end })
  end, nil, function(port)
    local client <close> = Client({ request_timeout = 0.5 })
    local err = self:assert_error(function() client:get(base(port)):read_content() end)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError), "the whole-exchange deadline stays a deadline error")
    self:assert_error(function() Client():get(base(port), { request_timeout = 0 }) end)
  end)
end

function T:test_cancelling_the_request_drops_its_connection()
  local entered = reactor.Semaphore(0)
  with_server(self, function()
    entered:release()
    reactor.sleep(30)
    return Response(200)
  end, nil, function(port)
    local client <close> = Client()
    local request = reactor.fork(function() client:get(base(port)) end)
    entered:acquire() -- the action runs: the request waits for its head
    request:cancel()
    pcall(function() request:value() end)
    self:assert_equal("cancelled", request:state())
  end)
end

function T:test_a_malformed_response_is_a_parse_error()
  run(self, function()
    local server = scripted(function(stream)
      read_head(stream)
      stream:write("NOT HTTP AT ALL\r\n\r\n")
    end)
    local client <close> = Client()
    local err = self:assert_error(function() client:get(base(server.port)) end)
    self:assert_true(core.is_instance_of(err, require("hecate.http.parser").ParseError), tostring(err))
    server.stop(); server.loop:cancel()
  end)
end

function T:test_a_reason_phrase_with_control_characters_is_refused_OQ_67()
  run(self, function()
    local server = scripted(function(stream)
      read_head(stream)
      stream:write("HTTP/1.1 200 O\27[31mK\r\nContent-Length: 0\r\n\r\n")
    end)
    local client <close> = Client()
    local err = self:assert_error(function() client:get(base(server.port)) end)
    self:assert_true(core.is_instance_of(err, core.ProtocolError), tostring(err))
    self:assert_equal("reason_phrase", err.context.reason)
    server.stop(); server.loop:cancel()
  end)
end

function T:test_the_limits_of_the_parser_apply_to_the_response_head()
  run(self, function()
    local server = scripted(function(stream)
      read_head(stream)
      stream:write("HTTP/1.1 200 OK\r\nX-Big: " .. ("a"):rep(500) .. "\r\nContent-Length: 0\r\n\r\n")
    end)
    local client <close> = Client({ parser = { max_field_size = 100 } })
    local err = self:assert_error(function() client:get(base(server.port)) end)
    self:assert_equal("field_value_too_large", err.context.reason)
    self:assert_nil(err.context.status) -- a response has no status to answer with (OQ-82)
    server.stop(); server.loop:cancel()
  end)
end

function T:test_a_server_that_closes_before_answering_is_an_end_of_stream_error()
  run(self, function()
    local server = scripted(function(stream) read_head(stream) end)
    local client <close> = Client()
    local err = self:assert_error(function() client:post(base(server.port), "x") end)
    self:assert_true(core.is_instance_of(err, net.EndOfStreamError), tostring(err))
    server.stop(); server.loop:cancel()
  end)
end

-- Expect: 100-continue ---------------------------------------------------------------------------------------------

--- A scripted server that records the request head and what follows it, optionally answering with `interim` (written at
--- once) before reading the `Content-Length` bytes, and then with `final` (default: 200 echoing the content).
local function expecting_server(record, interim, final)
  return scripted(function(stream)
    local head = read_head(stream)
    record.head = head
    record.with_head = head:match("\r\n\r\n(.*)$")
    if interim ~= nil then stream:write(interim) end
    record.after_interim = true
    local length = tonumber(head:match("Content%-Length: (%d+)")) or 0
    local received = record.with_head
    while #received < length do
      local chunk = stream:read()
      if chunk == nil then break end
      received = received .. chunk
    end
    record.received = received
    stream:write(final or ("HTTP/1.1 200 OK\r\nContent-Length: " .. #received .. "\r\n\r\n" .. received))
  end)
end

local function count_expect(head)
  local count = 0
  for _ in head:gmatch("\r\n[Ee][Xx][Pp][Ee][Cc][Tt]:") do count = count + 1 end
  return count
end

function T:test_expect_continue_adds_the_field_and_sends_the_content_right_after_the_100()
  run(self, function()
    local record = {}
    local server = scripted(function(stream)
      local head = read_head(stream)
      record.head = head
      record.with_head = head:match("\r\n\r\n(.*)$")
      -- RFC 9110 section 10.1.1: nothing but the head may arrive before the 100 Continue.
      local ok, extra = pcall(reactor.deadline, 0.2, stream.read, stream)
      record.before_100 = (ok and extra) or ""
      stream:write("HTTP/1.1 100 Continue\r\n\r\n")
      local received = ""
      while #received < 7 do received = received .. stream:read() end
      record.received = received
      stream:write("HTTP/1.1 200 OK\r\nContent-Length: " .. #received .. "\r\n\r\n" .. received)
    end)
    -- A generous expect timeout: the 100 must be what releases the content, not the fallback.
    local client <close> = Client({ expect_timeout = 5 })
    local started = reactor.now()
    self:assert_equal("payload", client:post(base(server.port), "payload", { expect_continue = true }):read_content())
    self:assert_true(reactor.now() - started < 2.5, "the content waited for the expect timeout instead of the 100")
    self:assert_not_nil(record.head:find("\r\nExpect: 100-continue\r\n", 1, true), record.head)
    self:assert_equal(1, count_expect(record.head))
    self:assert_equal("", record.with_head, "no content byte in the head packet")
    self:assert_equal("", record.before_100, "no content byte before the 100 Continue")
    self:assert_equal("payload", record.received)
    server.stop(); server.loop:cancel()
  end)
end

function T:test_expect_continue_does_not_send_the_content_when_a_final_status_answers_first()
  for _, status in ipairs({ "417 Expectation Failed", "401 Unauthorized" }) do
    run(self, function()
      local record = {}
      local server = scripted(function(stream)
        record.head = read_head(stream)
        stream:write("HTTP/1.1 " .. status .. "\r\nContent-Length: 0\r\n\r\n")
        local ok, extra = pcall(reactor.deadline, 0.3, stream.read, stream)
        record.after = (ok and extra) or ""
      end)
      local client <close> = Client({ expect_timeout = 5 })
      local started = reactor.now()
      local response = client:post(base(server.port), "payload", { expect_continue = true })
      self:assert_equal(tonumber(status:match("^%d+")), response.status)
      self:assert_true(reactor.now() - started < 2.5, "the client waited for the expect timeout")
      self:assert_not_nil(record.head:find("\r\nExpect: 100-continue\r\n", 1, true), record.head)
      response:read_content()
      client:close()
      reactor.sleep(0.4)
      self:assert_equal("", record.after, "the content was sent after a final status (" .. status .. ")")
      server.stop(); server.loop:cancel()
    end)
  end
end

function T:test_the_expect_field_is_sent_only_when_asked_and_with_content()
  local cases = {
    { "no content", function(client, port) return client:get(base(port), { expect_continue = true }) end },
    { "expect_continue false", function(client, port) return client:post(base(port), "data", { expect_continue = false }) end },
    { "expect_continue absent", function(client, port) return client:post(base(port), "data") end },
  }
  for _, case in ipairs(cases) do
    run(self, function()
      local record = {}
      local server = expecting_server(record)
      local client <close> = Client()
      case[2](client, server.port):read_content()
      self:assert_equal(0, count_expect(record.head), case[1] .. ": " .. record.head)
      server.stop(); server.loop:cancel()
    end)
  end
end

function T:test_an_explicit_expect_field_is_not_duplicated()
  run(self, function()
    local record = {}
    local server = expecting_server(record, "HTTP/1.1 100 Continue\r\n\r\n")
    local client <close> = Client({ expect_timeout = 5 })
    local started = reactor.now()
    local fields = { Expect = "100-continue" }
    self:assert_equal("data", client:post(base(server.port), "data", { expect_continue = true, fields = fields }):read_content())
    self:assert_equal(1, count_expect(record.head), record.head)
    self:assert_true(reactor.now() - started < 2.5, "the content waited for the expect timeout instead of the 100")
    server.stop(); server.loop:cancel()
  end)
end

function T:test_expect_continue_gives_up_waiting_and_sends_the_content()
  run(self, function()
    local server = scripted(function(stream)
      local head = read_head(stream)
      local length = tonumber(head:match("Content%-Length: (%d+)"))
      local received = head:match("\r\n\r\n(.*)$")
      while #received < length do received = received .. stream:read() end
      stream:write("HTTP/1.1 200 OK\r\nContent-Length: " .. #received .. "\r\n\r\n" .. received) -- never sent 100
    end)
    local client <close> = Client({ expect_timeout = 0.2 })
    self:assert_equal("data", client:post(base(server.port), "data", { expect_continue = true, fields = { Expect = "100-continue" } }):read_content())
    server.stop(); server.loop:cancel()
  end)
end

-- Settings --------------------------------------------------------------------------------------------------------------

function T:test_defaults_and_validation()
  local d = Client.DEFAULTS
  self:assert_equal(30, d.connect_timeout)
  self:assert_equal(30, d.head_timeout)
  self:assert_equal(60, d.content_timeout)
  self:assert_equal(10, d.max_redirects)
  self:assert_equal(8, d.max_connections_per_origin)
  self:assert_equal(30, d.idle_timeout)
  self:assert_true(d.idle_timeout < http.Server.DEFAULTS.idle_timeout, "pooled connections expire before the server's")
  self:assert_equal(false, d.allow_downgrade)
  local function bad(options) self:assert_error(function() Client(options) end) end
  bad("x")
  bad({ unknown = 1 })
  bad({ connect_timeout = 0 })
  bad({ head_timeout = math.huge })
  bad({ max_redirects = -1 })
  bad({ max_connections_per_origin = 0 })
  bad({ max_content = 1.5 })
  bad({ user_agent = "a\r\nb" })
  bad({ user_agent = "" })
  bad({ tls = "x" })
  bad({ allow_downgrade = "yes" })
  bad({ parser = { max_fields = 0 } })
  bad({ request_timeout = -1 })
end

-- Security review ----------------------------------------------------------------------------------------------------

function T:test_the_pool_stays_bounded_across_many_origins_and_leaves_no_handle()
  local before = reactor.Reactor.open_handles()
  reactor.run(function()
    local servers = {}
    for i = 1, 12 do
      local server = http.Server(function(request) return Response(200, { content = request.path }) end, { port = 0, logger = QUIET })
      local listener = server:listen()
      servers[i] = { server = server, port = listener:local_address().port, serving = reactor.fork(server.serve, server, listener) }
    end
    local client <close> = Client({ max_idle_connections = 4 })
    for i = 1, 12 do
      self:assert_equal("/x", client:get(base(servers[i].port, "/x")):read_content())
      local stats = client:pool_stats()
      self:assert_true(stats.idle <= 4, "idle " .. stats.idle .. " after origin " .. i)
    end
    self:assert_equal(4, client:pool_stats().idle)
    self:assert_true(client:pool_stats().origins <= 5, "origins without idle connections are forgotten: " .. client:pool_stats().origins)
    client:close()
    self:assert_equal(0, client:pool_stats().idle)
    for _, entry in ipairs(servers) do
      entry.server:shutdown(2)
      entry.serving:value()
    end
  end)
  self:assert_equal(before, reactor.Reactor.open_handles(), "libuv handles left open")
end

function T:test_expired_idle_connections_of_other_origins_are_swept_at_every_checkout()
  with_server(self, describe, nil, function(port)
    local client <close> = Client({ idle_timeout = 0.5 })
    client:get(base(port, "/a")):read_content()
    self:assert_equal(1, client:pool_stats().idle)
    reactor.sleep(0.7)
    -- a request to another origin (same server, other name) sweeps the expired one
    client:get("http://localhost:" .. port .. "/b"):read_content()
    self:assert_true(client:pool_stats().idle <= 1, "the expired connection was closed")
  end)
end

local function redirecting_to(location_of)
  return function(request)
    if request.path == "/start" then return Response(307, { fields = http.Fields({ { "Location", location_of() } }) }) end
    return Response(200, { content = request.method .. ":" .. request:read_content() })
  end
end

function T:test_a_cross_origin_307_that_would_replay_content_is_returned_not_followed()
  run(self, function()
    local target = http.Server(redirecting_to(function() return "/x" end), { port = 0, logger = QUIET })
    local target_listener = target:listen()
    local target_port = target_listener:local_address().port
    local target_serving = reactor.fork(target.serve, target, target_listener)
    local origin = http.Server(redirecting_to(function() return base(target_port, "/landing") end), { port = 0, logger = QUIET })
    local origin_listener = origin:listen()
    local origin_port = origin_listener:local_address().port
    local origin_serving = reactor.fork(origin.serve, origin, origin_listener)
    local client <close> = Client()
    local response = client:post(base(origin_port, "/start"), "secret body")
    self:assert_equal(307, response.status, "not replayed to another origin")
    response:close()
    local get_response = client:request("GET", base(origin_port, "/start"))
    self:assert_equal(200, get_response.status, "no content to replay: followed")
    get_response:close()
    local allowing <close> = Client({ cross_origin_redirects = true })
    self:assert_equal("POST:secret body", allowing:post(base(origin_port, "/start"), "secret body"):read_content())
    local per_request = client:post(base(origin_port, "/start"), "x", { cross_origin_redirects = true })
    self:assert_equal("POST:x", per_request:read_content())
    client:close()
    allowing:close()
    target:shutdown(2); origin:shutdown(2); target_serving:value(); origin_serving:value()
  end)
end

function T:test_more_credential_fields_are_stripped_on_an_origin_change_and_the_list_extends()
  local seen = {}
  run(self, function()
    local target = http.Server(function(request)
      local names = {}
      for name in request.fields:lines() do names[#names + 1] = string.lower(name) end
      seen[#seen + 1] = names
      return Response(200, { content = "t" })
    end, { port = 0, logger = QUIET })
    local target_listener = target:listen()
    local target_port = target_listener:local_address().port
    local target_serving = reactor.fork(target.serve, target, target_listener)
    local origin = http.Server(function() return Response(302, { fields = http.Fields({ { "Location", base(target_port, "/t") } }) }) end, { port = 0, logger = QUIET })
    local origin_listener = origin:listen()
    local origin_port = origin_listener:local_address().port
    local origin_serving = reactor.fork(origin.serve, origin, origin_listener)
    local client <close> = Client({ strip_on_redirect = { "X-Custom-Secret" } })
    client:get(base(origin_port, "/"), { fields = {
      ["X-Api-Key"] = "k", ["X-Auth-Token"] = "t", ["Proxy-Authorization"] = "p", Authorization = "a", Cookie = "c",
      ["X-Custom-Secret"] = "s", ["X-Keep"] = "kept",
    } }):read_content()
    local names = table.concat(seen[1], ",")
    for _, gone in ipairs({ "x-api-key", "x-auth-token", "proxy-authorization", "authorization", "cookie", "x-custom-secret" }) do
      self:assert_nil(names:find(gone, 1, true), gone .. " was forwarded: " .. names)
    end
    self:assert_not_nil(names:find("x-keep", 1, true))
    client:close()
    target:shutdown(2); origin:shutdown(2); target_serving:value(); origin_serving:value()
  end)
end

function T:test_the_expect_wait_skips_other_interim_responses_and_fails_on_a_closed_connection()
  run(self, function()
    local server = scripted(function(stream)
      local head = read_head(stream)
      stream:write("HTTP/1.1 102 Processing\r\n\r\nHTTP/1.1 100 Continue\r\n\r\n")
      local length = tonumber(head:match("Content%-Length: (%d+)"))
      local received = head:match("\r\n\r\n(.*)$")
      while #received < length do received = received .. stream:read() end
      stream:write("HTTP/1.1 200 OK\r\nContent-Length: " .. #received .. "\r\n\r\n" .. received)
    end)
    local client <close> = Client()
    self:assert_equal("data", client:post(base(server.port), "data", { expect_continue = true }):read_content())
    server.stop(); server.loop:cancel()
    local closing = scripted(function(stream) read_head(stream) end) -- closes without any interim response
    local other <close> = Client({ expect_timeout = 5 })
    local err = self:assert_error(function() other:post(base(closing.port), "data", { expect_continue = true }) end)
    self:assert_true(core.is_instance_of(err, core.NetworkError), tostring(err))
    closing.stop(); closing.loop:cancel()
  end)
end

function T:test_a_connection_with_bytes_left_after_the_response_is_not_pooled()
  run(self, function()
    local server = scripted(function(stream)
      while read_head(stream) do
        stream:write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nokHTTP/1.1 2") -- the start of another response
      end
    end)
    local client <close> = Client()
    self:assert_equal("ok", client:get(base(server.port)):read_content())
    self:assert_equal("ok", client:get(base(server.port)):read_content())
    self:assert_equal(2, server.accepted, "the first connection was not reused")
    server.stop(); server.loop:cancel()
  end)
end

-- Per-request options and the content of a response --------------------------------------------------------------------

function T:test_per_request_options_override_the_client_and_unknown_keys_are_refused()
  with_server(self, function(request)
    if request.path == "/slow" then reactor.sleep(30) end
    if request.path == "/json" then return json_response({ id = 42 }) end
    if request.path == "/broken" then return Response(200, { content = "{not json", fields = http.Fields({ { "Content-Type", "application/json; charset=utf-8" } }) }) end
    if request.path == "/chain" then return Response(302, { fields = http.Fields({ { "Location", "/chain?" .. tostring((tonumber(request.query) or 0) + 1) } }) }) end
    return Response(200, { content = ("x"):rep(1000) })
  end, nil, function(port)
    local client <close> = Client({ head_timeout = 30 })
    self:assert_error(function() client:get(base(port), { head_timeouts = 1 }) end)
    self:assert_error(function() client:get(base(port), { max_content = -1 }) end)
    self:assert_error(function() client:get(base(port), { head_timeout = 0 }) end)
    local err = self:assert_error(function() client:get(base(port, "/slow"), { head_timeout = 0.3 }) end)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
    local chain = self:assert_error(function() client:get(base(port, "/chain"), { max_redirects = 1 }) end)
    self:assert_equal("too_many_redirects", chain.context.reason)
    local big = client:get(base(port, "/x"), { max_content = 100 })
    local stream_err = self:assert_error(function() big:stream_content():read_all() end)
    self:assert_true(core.is_instance_of(stream_err, http.ContentError), "max_content applies to the stream too")
    big:close()
    local json_response = client:get(base(port, "/json"))
    self:assert_equal("application/json", json_response:media_type():essence())
    self:assert_equal(42, json_response:read_json().id)
    local broken = client:get(base(port, "/broken"))
    self:assert_equal("utf-8", broken:media_type().parameters.charset)
    local bad = self:assert_error(function() broken:read_json() end)
    self:assert_true(core.is_instance_of(bad, core.ProtocolError))
    self:assert_equal("invalid_json", bad.context.reason)
    self:assert_nil(tostring(bad):find("not json", 1, true), "the content is not echoed")
    self:assert_nil(client:head(base(port, "/x")):media_type())
  end)
end

function T:test_error_messages_do_not_echo_field_names_or_values_or_urls()
  local function message(fn) return tostring(self:assert_error(fn)) end
  self:assert_nil(message(function() http.Fields():add("X-SECRET-THREE", "a\1b") end):find("SECRET", 1, true))
  self:assert_nil(message(function() http.Fields():add("Bad Name SECRET-FOUR", "v") end):find("SECRET", 1, true))
  self:assert_nil(message(function() Client():get("http://user:SECRET-SIX@example.org/") end):find("SECRET", 1, true))
end

return require("hecate.core").finalise(T)
