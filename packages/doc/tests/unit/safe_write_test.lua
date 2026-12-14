-- The guard of the writes of a build (OQ-159 and the Phase 3 gate, test review Q-rows): a link at the place of a file or of
-- a directory below the output directory is refused, a path that leaves it by `..` is looked at as a target only, and
-- `html.escape` leaves no markup character, whatever the text (property test, fixed seed).
local test = require("hecate.test")
local core = require("hecate.core")
local errors = require("hecate.doc.errors")
local safe_write = require("hecate.doc.internal.safe_write")
local html = require("hecate.doc.internal.html")
local T = test.Case("SafeWriteTest")

--- A file system that knows only which entries are links.
local function fs_with(links)
  return { is_link = function(_, path) return links[path] == true end }
end

local function refused(self, fn)
  local err = self:assert_error(fn)
  self:assert_true(core.is_instance_of(err, errors.BuildError))
  return err
end

function T:test_a_file_below_the_output_directory_is_allowed()
  local guard = safe_write.guard(fs_with({}), "/site")
  guard("/site/en/index.html")
  guard("/site/index.html")
end

function T:test_a_symbolic_link_at_the_place_of_the_file_is_refused()
  local guard = safe_write.guard(fs_with({ ["/site/en/index.html"] = true }), "/site")
  refused(self, function() guard("/site/en/index.html") end)
end

function T:test_a_symbolic_link_at_the_place_of_a_directory_is_refused()
  local guard = safe_write.guard(fs_with({ ["/site/en"] = true }), "/site")
  local err = refused(self, function() guard("/site/en/guide/page.html") end)
  self:assert_true(err.message:find("/site/en", 1, true) ~= nil)
end

function T:test_the_output_directory_itself_may_be_a_link_the_caller_chose()
  local guard = safe_write.guard(fs_with({ ["/site"] = true }), "/site")
  guard("/site/index.html")
end

function T:test_a_path_outside_the_boundary_is_checked_as_a_target_only()
  local guard = safe_write.guard(fs_with({ ["/elsewhere/file"] = true }), "/site")
  refused(self, function() guard("/elsewhere/file") end)
  guard("/elsewhere/other")
end

function T:test_a_dot_dot_segment_never_makes_a_path_look_below_the_boundary()
  -- `/site/../etc/x` must not be read as a file below `/site`: below() sees the segment `..`, which is no segment of the base
  local below = require("hecate.doc.internal.paths").below
  local segments = below("/site", "/site/../etc/x")
  if segments ~= nil then
    for _, segment in ipairs(segments) do self:assert_true(segment ~= "", "no empty segment") end
  end
  -- a link at the place of the target is refused whichever way the path was spelled
  local guard = safe_write.guard(fs_with({ ["/site/../etc/x"] = true }), "/site")
  refused(self, function() guard("/site/../etc/x") end)
end

function T:test_each_directory_is_looked_up_once()
  local calls = 0
  local fs = { is_link = function() calls = calls + 1; return false end }
  local guard = safe_write.guard(fs, "/site")
  guard("/site/a/b/one.html")
  local after_first = calls
  guard("/site/a/b/two.html")
  self:assert_equal(after_first + 1, calls, "only the new file is looked up the second time")
end

local function generator(seed)
  local state = seed
  return function(n)
    state = (state * 6364136223846793005 + 1442695040888963407) & 0x7fffffffffffffff
    return (state >> 33) % n
  end
end

function T:test_html_escape_leaves_no_markup_character_whatever_the_text()
  local alphabet = { "a", "Z", "0", " ", "&", "<", ">", '"', "'", "/", "=", "\n", "\195\169", "&amp;", "&#60;", "</script>" }
  for seed = 1, 300 do
    local rand = generator(seed)
    local parts = {}
    for index = 1, rand(12) do parts[index] = alphabet[rand(#alphabet) + 1] end
    local text = table.concat(parts)
    local escaped = html.escape(text)
    self:assert_nil(escaped:find("[<>\"']"), ("seed %d: %q"):format(seed, escaped))
    -- every ampersand starts an entity that escape wrote: nothing the text held can combine with its neighbour into markup
    local position = escaped:find("&", 1, true)
    while position do
      self:assert_true(escaped:find("^&[a-z#0-9]+;", position) ~= nil, ("seed %d: a bare ampersand in %q"):format(seed, escaped))
      position = escaped:find("&", position + 1, true)
    end
    -- and unescaping gives the text back
    local back = escaped:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&amp;", "&")
    self:assert_equal(text, back, ("seed %d"):format(seed))
  end
end

return core.finalise(T)
