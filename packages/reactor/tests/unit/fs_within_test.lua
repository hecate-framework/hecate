local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local uv = require("luv")
local T = test.Case("FsWithinTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local function tmp(name) return uv.os_tmpdir() .. "/hecate-within-" .. uv.os_getpid() .. "-" .. name end
local function slashes(path) return (path:gsub("\\", "/")) end

--- Builds root/ok.txt, root/sub/inner.txt and outside/secret.txt; runs `body(root, outside)`; cleans up.
local function with_tree(body)
  local root, outside = tmp("root"), tmp("outside")
  reactor.run(function()
    reactor.fs.mkdir(root)
    reactor.fs.mkdir(root .. "/sub")
    reactor.fs.mkdir(outside)
    reactor.fs.write_file(root .. "/ok.txt", "fine")
    reactor.fs.write_file(root .. "/sub/inner.txt", "deep")
    reactor.fs.write_file(outside .. "/secret.txt", "secret")
    local ok, err = pcall(body, root, outside)
    for _, path in ipairs({ root .. "/link", root .. "/linkdir" }) do pcall(uv.fs_unlink, path) end
    pcall(reactor.fs.remove, root .. "/ok.txt")
    pcall(reactor.fs.remove, root .. "/sub/inner.txt")
    pcall(reactor.fs.rmdir, root .. "/sub")
    pcall(reactor.fs.rmdir, root)
    pcall(reactor.fs.remove, outside .. "/secret.txt")
    pcall(reactor.fs.rmdir, outside)
    if not ok then error(err, 0) end
  end)
end

function T:test_a_name_inside_the_root_is_read()
  with_tree(function(root)
    self:assert_equal("fine", reactor.fs.read_file_within(root, "ok.txt"))
    self:assert_equal("deep", reactor.fs.read_file_within(root, "sub/inner.txt"))
    self:assert_equal("deep", reactor.fs.read_file_within(root, "sub/./inner.txt"))
    local resolved = reactor.fs.resolve_within(root, "sub/inner.txt")
    self:assert_equal(slashes(reactor.fs.realpath(root)) .. "/sub/inner.txt", slashes(resolved))
  end)
end

function T:test_unsafe_names_are_refused_before_the_file_system_is_touched()
  with_tree(function(root, outside)
    local names = {
      "", "/etc/passwd", "../x", "sub/../../x", "..", "a\\b", "C:\\x", "C:x", "ok.txt:stream", "a\0b",
      "CON", "con.txt", "sub/NUL", "Com1.log", "lpt9", "trailing.", "trailing ", "sub/../..",
      outside .. "/secret.txt",
    }
    for _, name in ipairs(names) do
      local err = self:assert_error(function() reactor.fs.resolve_within(root, name) end)
      self:assert_true(core.is_instance_of(err, core.ArgumentError), ("%q is refused"):format(name))
      self:assert_equal("unsafe_name", err.context.reason, ("%q"):format(name))
    end
  end)
end

function T:test_a_non_string_name_or_root_is_an_argument_error()
  ---@diagnostic disable: param-type-mismatch  -- the arguments are invalid on purpose
  with_tree(function(root)
    self:assert_error(function() reactor.fs.resolve_within(root, 12) end)
    self:assert_error(function() reactor.fs.resolve_within(nil, "ok.txt") end)
  end)
end

function T:test_a_symbolic_link_that_leaves_the_root_is_refused()
  with_tree(function(root, outside)
    local made = uv.fs_symlink(outside .. "/secret.txt", root .. "/link")
    local made_dir = uv.fs_symlink(outside, root .. "/linkdir", { dir = true })
    if not made or not made_dir then return end -- Windows without the privilege: nothing to check
    local err = self:assert_error(function() reactor.fs.read_file_within(root, "link") end)
    self:assert_equal("outside_root", err.context.reason)
    err = self:assert_error(function() reactor.fs.read_file_within(root, "linkdir/secret.txt") end)
    self:assert_equal("outside_root", err.context.reason)
  end)
end

function T:test_a_missing_file_is_an_io_error_not_an_unsafe_name()
  with_tree(function(root)
    local err = self:assert_error(function() reactor.fs.read_file_within(root, "absent.txt") end)
    self:assert_true(core.is_instance_of(err, reactor.IoError))
  end)
end

function T:test_a_root_that_is_a_prefix_of_a_sibling_does_not_admit_it()
  with_tree(function(root, outside)
    local sibling = root .. "-sibling"
    reactor.fs.mkdir(sibling)
    reactor.fs.write_file(sibling .. "/x.txt", "x")
    local made = uv.fs_symlink(sibling, root .. "/linkdir", { dir = true })
    local ok, err = pcall(function()
      if made then
        local refused = self:assert_error(function() reactor.fs.read_file_within(root, "linkdir/x.txt") end)
        self:assert_equal("outside_root", refused.context.reason)
      end
    end)
    pcall(uv.fs_unlink, root .. "/linkdir")
    pcall(reactor.fs.remove, sibling .. "/x.txt")
    pcall(reactor.fs.rmdir, sibling)
    if not ok then error(err, 0) end
  end)
end

function T:test_is_safe_name_follows_the_rules_of_resolve_within()
  for _, name in ipairs({ "a.txt", "dir/a.txt", "./a" }) do self:assert_true(reactor.fs.is_safe_name(name), name) end
  for _, name in ipairs({ "", "/a", "../a", "a\\b", "a:b", "a\0b", "NUL", "a." }) do self:assert_false(reactor.fs.is_safe_name(name), name) end
  self:assert_false(reactor.fs.is_safe_name(nil))
end

function T:test_every_windows_device_name_is_refused()
  for _, name in ipairs({ "COM0", "lpt0.txt", "CONIN$", "conout$.log", "COM\u{B9}", "com\u{B2}.txt", "LPT\u{B3}" }) do
    self:assert_false(reactor.fs.is_safe_name(name), name)
  end
  for _, name in ipairs({ "COM10", "CONSOLE", "com\u{E9}" }) do self:assert_true(reactor.fs.is_safe_name(name), name) end
end

-- A backtracking trim of the spaces of a segment is quadratic: minutes at this length.
function T:test_a_long_run_of_spaces_is_checked_in_linear_time()
  local name = "x" .. string.rep(" ", 200000) .. "x"
  local start = uv.hrtime()
  self:assert_true(reactor.fs.is_safe_name(name))
  self:assert_true((uv.hrtime() - start) / 1e9 < 5)
end

return T
