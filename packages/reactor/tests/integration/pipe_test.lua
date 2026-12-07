local test = require("hecate.test")
local core = require("hecate.core")
local uv = require("luv")
local reactor = require("hecate.reactor")
local pipe = require("hecate.reactor.pipe")
local T = test.Case("PipeTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local is_windows = package.config:sub(1, 1) == "\\"
math.randomseed(os.time(), uv.os_getpid())

--- A socket path unique to this process and run (process id, counter, random part); named pipe
--- syntax on Windows. The file is removed by `with_listener` (libuv unlinks it on close, but a
--- failed test must not leave it behind).
local counter = 0
local created = {}
local function pipe_path()
  counter = counter + 1
  local name = ("hp%x-%d-%x"):format(uv.os_getpid(), counter, math.random(0, 0xffffff))
  if is_windows then return "\\\\.\\pipe\\" .. name end
  local path = uv.os_tmpdir() .. "/" .. name .. ".sock"
  created[#created + 1] = path
  return path
end

function T:tear_down()
  for _, path in ipairs(created) do os.remove(path) end
  created = {}
end

local function with_listener(self, fn, options)
  local before = reactor.Reactor.open_handles()
  local result = reactor.run(function()
    local path = pipe_path()
    local listener <close> = reactor.listen_pipe(path, options)
    return fn(listener, path)
  end)
  self:assert_equal(before, reactor.Reactor.open_handles())
  return result
end

local function errno_of(self, fn)
  local err = self:assert_error(fn)
  self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
  return err.context.errno
end

function T:test_echo_round_trip()
  local reply = with_listener(self, function(listener, path)
    reactor.fork(function()
      local peer <close> = listener:accept()
      peer:write(peer:read():upper())
    end)
    local client <close> = reactor.connect_pipe(path)
    client:write("hello")
    return client:read()
  end)
  self:assert_equal("HELLO", reply)
end

function T:test_shutdown_gives_end_of_stream()
  local result = with_listener(self, function(listener, path)
    reactor.fork(function()
      local peer <close> = listener:accept()
      peer:write("bye")
      peer:shutdown()
    end)
    local client <close> = reactor.connect_pipe(path)
    local first = client:read()
    return { first, client:read() }
  end)
  self:assert_equal("bye", result[1])
  self:assert_nil(result[2])
end

function T:test_listener_reports_its_path()
  with_listener(self, function(listener, path) self:assert_equal(path, listener:path()) end)
end

function T:test_connect_to_missing_path_is_a_transport_error()
  reactor.run(function()
    local err = self:assert_error(function() reactor.connect_pipe(pipe_path()) end)
    self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
  end)
end

function T:test_malformed_arguments_are_rejected()
  reactor.run(function()
    local err = self:assert_error(function() reactor.listen_pipe("") end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError))
    err = self:assert_error(function() reactor.listen_pipe(pipe_path(), { nope = 1 }) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError))
  end)
end

function T:test_a_unix_socket_path_longer_than_the_platform_limit_is_refused()
  if package.config:sub(1, 1) == "\\" then return end -- named pipes have no such limit
  reactor.run(function()
    local path = "/tmp/" .. ("x"):rep(200)
    local err = self:assert_error(function() reactor.listen_pipe(path) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
    err = self:assert_error(function() reactor.connect_pipe(path) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
  end)
end

function T:test_the_socket_is_restricted_to_its_owner_by_default_and_mode_opens_it()
  if is_windows then return end -- named pipes use the default security; `mode` has no effect
  for _, case in ipairs({
    { options = nil, mode = tonumber("600", 8) },
    { options = { mode = "owner" }, mode = tonumber("600", 8) },
    { options = { mode = "readwrite" }, mode = tonumber("666", 8) },
    { options = { mode = "readable" }, mode = tonumber("444", 8) },
    { options = { mode = "writable" }, mode = tonumber("222", 8) },
  }) do
    with_listener(self, function(_, path)
      local stat = assert(uv.fs_stat(path))
      self:assert_equal(case.mode, stat.mode & tonumber("777", 8), ("mode %o"):format(case.mode))
    end, case.options)
  end
end

--- A private directory for one socket, so that its entries can be listed.
local function private_directory()
  local directory = assert(uv.fs_mkdtemp(uv.os_tmpdir() .. "/hecate-pipe-XXXXXX"))
  created[#created + 1] = directory .. "/s"
  return directory
end

local function entries(directory)
  local names = {}
  local request = assert(uv.fs_scandir(directory))
  while true do
    local name = uv.fs_scandir_next(request)
    if not name then break end
    names[#names + 1] = name
  end
  return names
end

function T:test_the_socket_never_leaves_a_temporary_entry_and_is_removed_on_close()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  reactor.run(function()
    local listener <close> = reactor.listen_pipe(path)
    self:assert_equal(path, listener:path())
    self:assert_equal("s", table.concat(entries(directory), ","))
    reactor.fork(function()
      local peer <close> = listener:accept()
      ---@cast peer hecate.reactor.PipeStream
      self:assert_equal(path, peer:path()) -- the requested path, not an internal one
      peer:write("ok")
    end)
    local client <close> = reactor.connect_pipe(path)
    self:assert_equal("ok", client:read())
    listener:close()
    self:assert_equal("", table.concat(entries(directory), ","))
  end)
  assert(uv.fs_rmdir(directory))
end

function T:test_the_socket_is_bound_inside_a_private_directory_never_at_the_final_path()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  local probe = uv.new_pipe(false)
  local methods = getmetatable(probe).__index
  probe:close()
  self:assert_equal("function", type(methods.bind))
  local original, seen = methods.bind, {}
  methods.bind = function(handle, bound_path, ...)
    local info = { path = bound_path, directory_mode = uv.fs_stat(bound_path:match("^(.*)/[^/]*$")).mode & tonumber("777", 8) }
    seen[#seen + 1] = info
    return original(handle, bound_path, ...)
  end
  local ok, err = pcall(reactor.run, function() reactor.listen_pipe(path):close() end)
  methods.bind = original
  self:assert_true(ok, tostring(err))
  self:assert_equal(1, #seen)
  self:assert_true(seen[1].path ~= path, "bound at the final path")
  self:assert_equal(tonumber("700", 8), seen[1].directory_mode)
  assert(uv.fs_rmdir(directory))
end

function T:test_closing_does_not_remove_a_file_that_replaced_the_socket()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  reactor.run(function()
    local listener = reactor.listen_pipe(path)
    assert(uv.fs_unlink(path))
    local file = assert(io.open(path, "w")) -- another file now lives at the path
    file:write("not a socket")
    file:close()
    listener:close()
  end)
  local file = io.open(path, "r")
  self:assert_true(file ~= nil, "the file that replaced the socket was removed")
  ---@cast file -nil
  self:assert_equal("not a socket", file:read("a"))
  file:close()
  os.remove(path)
  assert(uv.fs_rmdir(directory))
end

function T:test_closing_removes_the_socket_file_even_when_the_base_close_raises()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  local tcp = require("hecate.reactor.tcp")
  local base_close = tcp.TcpListener.close
  reactor.run(function()
    local listener = reactor.listen_pipe(path)
    tcp.TcpListener.close = function(self_listener)
      base_close(self_listener)
      error("close failed", 0)
    end
    local ok, err = pcall(listener.close, listener)
    tcp.TcpListener.close = base_close
    self:assert_false(ok)
    self:assert_equal("close failed", err)
  end)
  self:assert_equal("", table.concat(entries(directory), ","))
  assert(uv.fs_rmdir(directory))
end

function T:test_a_link_failure_that_is_not_about_missing_hard_links_raises()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  local link = uv.fs_link
  uv.fs_link = function() return nil, "EACCES: permission denied" end
  local before = reactor.Reactor.open_handles()
  local ok, err = pcall(reactor.run, function() reactor.listen_pipe(path) end)
  uv.fs_link = link
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
  self:assert_equal("EACCES", err.context.errno)
  self:assert_equal("", table.concat(entries(directory), ","), "no socket, no private directory")
  self:assert_equal(before, reactor.Reactor.open_handles())
  assert(uv.fs_rmdir(directory))
end

function T:test_every_error_that_means_no_hard_links_falls_back_to_a_direct_bind()
  if is_windows then return end
  local link = uv.fs_link
  for _, code in ipairs({ "EPERM", "ENOTSUP", "EOPNOTSUPP", "EXDEV", "ENOSYS", "EMLINK" }) do
    local directory = private_directory()
    local path = directory .. "/s"
    uv.fs_link = function() return nil, code .. ": refused" end
    local ok, err = pcall(reactor.run, function() reactor.listen_pipe(path):close() end)
    uv.fs_link = link
    self:assert_true(ok, code .. ": " .. tostring(err))
    assert(uv.fs_rmdir(directory))
  end
end

function T:test_an_embedded_nul_in_a_path_is_rejected_but_a_leading_one_names_an_abstract_socket()
  local check = pipe._check_path
  for _, path in ipairs({ "/tmp/a\0b", "a\0" }) do
    local err = self:assert_error(function() check("reactor.listen_pipe", path, false) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError), path)
    self:assert_error(function() check("reactor.listen_pipe", path, true) end)
  end
  check("reactor.listen_pipe", "\0hecate-abstract", false) -- must not raise
  local err = self:assert_error(function() reactor.run(function() reactor.connect_pipe("/tmp/a\0b") end) end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  err = self:assert_error(function() reactor.listen_pipe("/tmp/a\0b") end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

function T:test_a_filesystem_that_refuses_the_link_falls_back_to_bind_then_chmod()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  local link = uv.fs_link
  uv.fs_link = function() return nil, "EPERM: operation not permitted" end
  local ok, err = pcall(reactor.run, function()
    local listener <close> = reactor.listen_pipe(path)
    self:assert_equal(path, listener:path())
    local stat = assert(uv.fs_stat(path))
    self:assert_equal(tonumber("600", 8), stat.mode & tonumber("777", 8))
    local client <close> = reactor.connect_pipe(path)
    reactor.fork(function() local peer <close> = listener:accept(); peer:write("ok") end)
    self:assert_equal("ok", client:read())
  end)
  uv.fs_link = link
  self:assert_true(ok, tostring(err))
  self:assert_equal("", table.concat(entries(directory), ",")) -- no private directory left, the socket was removed on close
  assert(uv.fs_rmdir(directory))
end

function T:test_a_stale_file_at_the_path_is_still_eaddrinuse_and_nothing_is_left_behind()
  if is_windows then return end
  local directory = private_directory()
  local path = directory .. "/s"
  assert(io.open(path, "w")):close()
  reactor.run(function()
    self:assert_equal("EADDRINUSE", errno_of(self, function() reactor.listen_pipe(path) end))
  end)
  self:assert_equal("s", table.concat(entries(directory), ","))
  os.remove(path)
  assert(uv.fs_rmdir(directory))
end

function T:test_a_mode_does_not_stop_the_owner_from_connecting()
  local reply = with_listener(self, function(listener, path)
    reactor.fork(function()
      local peer <close> = listener:accept()
      peer:write("hi")
    end)
    local client <close> = reactor.connect_pipe(path)
    return client:read()
  end, { mode = "readwrite" })
  self:assert_equal("hi", reply)
end

function T:test_options_are_validated()
  reactor.run(function()
    for _, options in ipairs({
      { backlog = 0 }, { backlog = -1 }, { backlog = 1.5 }, { backlog = "8" }, { mode = "all" }, { mode = 7 }, { nope = 1 },
    }) do
      local err = self:assert_error(function() reactor.listen_pipe(pipe_path(), options) end)
      self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
    end
    ---@diagnostic disable-next-line: param-type-mismatch  -- the point is to pass a wrong type
    local err = self:assert_error(function() reactor.listen_pipe(pipe_path(), "x") end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError))
  end)
end

function T:test_a_windows_pipe_name_is_limited_to_256_characters()
  pipe._check_path("reactor.listen_pipe", "\\\\.\\pipe\\" .. ("n"):rep(256), true)
  pipe._check_path("reactor.listen_pipe", ("n"):rep(256), true)
  for _, path in ipairs({ "\\\\.\\pipe\\" .. ("n"):rep(257), ("n"):rep(257), "\\\\?\\pipe\\" .. ("n"):rep(300) }) do
    local err = self:assert_error(function() pipe._check_path("reactor.listen_pipe", path, true) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
    self:assert_true(tostring(err):find("256", 1, true) ~= nil, tostring(err))
  end
end

function T:test_listening_on_a_used_path_raises_eaddrinuse_and_leaks_nothing()
  with_listener(self, function(_, path)
    self:assert_equal("EADDRINUSE", errno_of(self, function() reactor.listen_pipe(path) end))
  end)
  if is_windows then return end
  local path = pipe_path()
  assert(io.open(path, "w")):close() -- an existing file of another kind
  local before = reactor.Reactor.open_handles()
  reactor.run(function()
    self:assert_equal("EADDRINUSE", errno_of(self, function() reactor.listen_pipe(path) end))
  end)
  self:assert_equal(before, reactor.Reactor.open_handles())
end

function T:test_connecting_to_a_missing_path_leaks_no_handle()
  local before = reactor.Reactor.open_handles()
  reactor.run(function()
    local errno = errno_of(self, function() reactor.connect_pipe(pipe_path()) end)
    self:assert_true(errno == "ENOENT" or errno == "ECONNREFUSED", tostring(errno))
  end)
  self:assert_equal(before, reactor.Reactor.open_handles())
end

function T:test_a_cancelled_accept_keeps_the_listener()
  with_listener(self, function(listener, path)
    local ok, err = pcall(reactor.deadline, 0.02, function() return listener:accept() end)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError), tostring(err))
    self:assert_false(listener:is_closed())
    local client <close> = reactor.connect_pipe(path)
    local peer <close> = listener:accept()
    client:write("still works")
    self:assert_equal("still works", peer:read())
  end)
end

function T:test_close_and_scope_exit_close_the_streams_and_the_listener()
  local before = reactor.Reactor.open_handles()
  reactor.run(function()
    local path = pipe_path()
    local listener = reactor.listen_pipe(path)
    local acceptor = reactor.fork(function() local peer <close> = listener:accept() return peer:read() end)
    do
      local client <close> = reactor.connect_pipe(path)
      self:assert_false(client:is_closed())
      self:assert_equal(path, client:path())
    end
    self:assert_nil(acceptor:value()) -- the end of the client ended the stream
    self:assert_false(listener:is_closed())
    listener:close()
    listener:close()
    self:assert_true(listener:is_closed())
    self:assert_equal("EBADF", errno_of(self, function() listener:accept() end))
  end)
  self:assert_equal(before, reactor.Reactor.open_handles())
end

function T:test_many_concurrent_connections()
  local count = 50
  local total = with_listener(self, function(listener, path)
    reactor.fork(function()
      for _ = 1, count do
        local peer = listener:accept()
        reactor.fork(function()
          local stream <close> = peer
          stream:write(stream:read())
        end)
      end
    end)
    local futures = {}
    for index = 1, count do
      futures[index] = reactor.fork(function()
        local client <close> = reactor.connect_pipe(path)
        client:write(tostring(index))
        return tonumber(client:read())
      end)
    end
    local sum = 0
    for index = 1, count do sum = sum + futures[index]:value() end
    return sum
  end, { backlog = 64 })
  self:assert_equal(count * (count + 1) // 2, total)
end

return require("hecate.core").finalise(T)
