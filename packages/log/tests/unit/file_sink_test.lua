---@diagnostic disable: missing-fields, param-type-mismatch, assign-type-mismatch  -- the tests pass invalid options and arguments on purpose
local test = require("hecate.test")
local json = require("hecate.json")
local log = require("hecate.log")
local T = test.Case("FileSinkTest")

local function read(path)
  local handle = assert(io.open(path, "rb"))
  local text = handle:read("a")
  handle:close()
  return text
end

function T:test_records_are_appended_as_json_lines()
  local path = os.tmpname()
  local sink = log.FileSink({ path = path })
  local logger = log.Logger({ sinks = { sink }, clock = function() return 1000000000 end })
  logger:error("one")
  sink:close()
  local again = log.FileSink({ path = path })
  log.Logger({ sinks = { again } }):error("two")
  again:close()
  local lines = {}
  for line in read(path):gmatch("[^\n]+") do lines[#lines + 1] = json.decode(line) end
  os.remove(path)
  self:assert_equal(2, #lines)
  self:assert_equal("one", lines[1].message)
  self:assert_equal("two", lines[2].message)
end

function T:test_a_record_is_readable_while_the_file_is_open()
  local path = os.tmpname()
  local sink = log.FileSink({ path = path })
  log.Logger({ sinks = { sink } }):error("visible")
  local text = read(path)
  sink:close()
  os.remove(path)
  self:assert_true(text:find("visible", 1, true) ~= nil)
end

function T:test_writes_after_close_are_ignored()
  local path = os.tmpname()
  local sink = log.FileSink({ path = path })
  sink:close()
  log.Logger({ sinks = { sink } }):error("late")
  local text = read(path)
  os.remove(path)
  self:assert_equal("", text)
end

function T:test_an_unopenable_path_raises()
  self:assert_error(function() log.FileSink({ path = "/nonexistent-dir/x/log" }) end)
  self:assert_error(function() log.FileSink({}) end)
end

function T:test_a_failed_write_raises_and_the_logger_counts_it()
  -- Portable: the file handle is replaced by one whose write reports a full disk, as `file:write` does.
  local real_open = io.open
  local closed = false
  local fake = {
    setvbuf = function() return true end,
    write = function() return nil, "no space left on device", 28 end,
    close = function() closed = true return true end,
  }
  ---@diagnostic disable-next-line: duplicate-set-field, assign-type-mismatch
  io.open = function() return fake end
  local ok, sink = pcall(function() return log.FileSink({ path = "unused.log" }) end)
  io.open = real_open
  self:assert_true(ok, "the sink could not be created")
  local logger = log.Logger({ sinks = { sink } })
  logger:informational("x")
  self:assert_equal(1, logger:failures())
  local raised, err = pcall(sink.write, sink, log.Record(log.Severity.informational, "y", {}, {}, 0))
  self:assert_true(not raised)
  self:assert_not_nil(tostring(err):find("no space left on device", 1, true))
  sink:close()
  self:assert_true(closed)
end

-- Documented in website/user/en/guide/make-it-serious/before-going-to-production.md (Logging).
function T:test_a_secret_is_written_as_redacted()
  local path = os.tmpname()
  local sink = log.FileSink({ path = path })
  log.Logger({ sinks = { sink } }):error("login", { password = log.Secret("hunter2"), nested = { token = log.Secret("tok") } })
  sink:close()
  local text = read(path)
  os.remove(path)
  self:assert_nil(text:find("hunter2", 1, true))
  self:assert_nil(text:find("tok\"", 1, true))
  local object = json.decode(text:match("[^\n]+"))
  self:assert_equal("[redacted]", object.fields.password)
  self:assert_equal("[redacted]", object.fields.nested.token)
end


-- Documented in website/user/en/guide/make-it-serious/before-going-to-production.md (Logging): the file sink creates its file with the
-- permissions the umask of the process leaves (0666 masked), and never rotates it: every record goes to that one file.
function T:test_the_file_is_created_with_the_umask_and_never_rotated()
  local path = os.tmpname()
  os.remove(path) -- os.tmpname may create the file: let the sink create it
  local sink = log.FileSink({ path = path })
  local logger = log.Logger({ sinks = { sink } })
  for index = 1, 2000 do logger:notice("record", { index = index, padding = string.rep("x", 100) }) end
  sink:close()
  local count = 0
  for _ in read(path):gmatch("[^\n]+") do count = count + 1 end
  self:assert_equal(2000, count)
  self:assert_nil(io.open(path .. ".1", "rb"), "no rotated file")
  if package.config:sub(1, 1) == "/" then
    local uv = require("luv")
    local shell = assert(io.popen("umask"))
    local umask = tonumber(shell:read("l"), 8)
    shell:close()
    local stat = assert(uv.fs_stat(path))
    self:assert_equal(0x1B6 & ~umask, stat.mode & 0x1FF)
  end
  os.remove(path)
end

return require("hecate.core").finalise(T)
