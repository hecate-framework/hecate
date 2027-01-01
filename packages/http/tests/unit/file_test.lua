---@diagnostic disable: undefined-field  -- the tests read the context of the errors they provoke
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local uv = require("luv")
local http = require("hecate.http")
local T = test.Case("FileResponseTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local function tmp(name) return uv.os_tmpdir() .. "/hecate-file-" .. uv.os_getpid() .. "-" .. name end

--- Builds root/page.html, root/data.bin, root/sub/note.txt and outside/secret.txt; runs `body(root)`; cleans up.
local function with_tree(body)
  local root, outside = tmp("root"), tmp("outside")
  reactor.run(function()
    reactor.fs.mkdir(root)
    reactor.fs.mkdir(root .. "/sub")
    reactor.fs.mkdir(outside)
    reactor.fs.write_file(root .. "/page.html", "<p>hi</p>")
    reactor.fs.write_file(root .. "/data.bin", "0123456789")
    reactor.fs.write_file(root .. "/sub/note.txt", "note")
    reactor.fs.write_file(outside .. "/secret.txt", "secret")
    local ok, err = pcall(body, root, outside)
    pcall(uv.fs_unlink, root .. "/link")
    for _, name in ipairs({ "/page.html", "/data.bin", "/sub/note.txt" }) do pcall(reactor.fs.remove, root .. name) end
    pcall(reactor.fs.rmdir, root .. "/sub")
    pcall(reactor.fs.rmdir, root)
    pcall(reactor.fs.remove, outside .. "/secret.txt")
    pcall(reactor.fs.rmdir, outside)
    if not ok then error(err, 0) end
  end)
end

function T:test_a_file_inside_the_root_is_sent_with_its_type_and_length()
  with_tree(function(root)
    local response = http.file.response(root, "page.html")
    self:assert_equal(200, response.status)
    self:assert_equal("<p>hi</p>", response.content)
    self:assert_equal("text/html; charset=utf-8", response.fields:get("Content-Type"))
    self:assert_equal("9", response.fields:get("Content-Length"))
    self:assert_nil(response.fields:get("Content-Disposition"))
    self:assert_equal("nosniff", response.fields:get("X-Content-Type-Options"))
  end)
end

function T:test_an_unknown_extension_is_octet_stream_and_a_subdirectory_is_served()
  with_tree(function(root)
    self:assert_equal("application/octet-stream", http.file.response(root, "data.bin").fields:get("Content-Type"))
    self:assert_equal("note", http.file.response(root, "sub/note.txt").content)
  end)
end

function T:test_the_options_choose_the_type_and_the_download_name()
  with_tree(function(root)
    local response = http.file.response(root, "data.bin", { content_type = "application/x-demo", download_as = 'a "b".bin' })
    self:assert_equal("application/x-demo", response.fields:get("Content-Type"))
    self:assert_equal([[attachment; filename="a \"b\".bin"; filename*=UTF-8''a%20%22b%22.bin]], response.fields:get("Content-Disposition"))
    local accent = http.file.response(root, "data.bin", { download_as = "é.txt" })
    self:assert_equal([[attachment; filename="_.txt"; filename*=UTF-8''%C3%A9.txt]], accent.fields:get("Content-Disposition"))
    local inline = http.file.response(root, "data.bin", { download_as = "x.bin", disposition = "inline" })
    self:assert_true(inline.fields:get("Content-Disposition"):find("^inline; "))
  end)
end

function T:test_a_download_name_cannot_inject_a_field()
  with_tree(function(root)
    for _, bad in ipairs({ "a\r\nSet-Cookie: x=1", "a\nb", "a\0b" }) do
      local ok, err = pcall(http.file.response, root, "data.bin", { download_as = bad })
      self:assert_false(ok)
      self:assert_true(core.is_instance_of(err, core.ArgumentError))
    end
  end)
end

function T:test_a_missing_file_and_an_unsafe_name_answer_a_404_without_the_name()
  with_tree(function(root, outside)
    local names = { "absent.txt", "../x", "/etc/passwd", "a\0b", "sub\\note.txt", "sub", "" }
    for _, name in ipairs(names) do
      local response = http.file.response(root, name)
      self:assert_equal(404, response.status, name)
      self:assert_nil(response.content:find("absent", 1, true))
    end
    local linked = pcall(uv.fs_symlink, outside .. "/secret.txt", root .. "/link")
    if linked then self:assert_equal(404, http.file.response(root, "link").status) end
  end)
end

function T:test_a_file_over_the_limit_is_refused_with_a_500_class_error()
  with_tree(function(root)
    local ok, err = pcall(http.file.response, root, "data.bin", { max_size = 5 })
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.IoError))
    self:assert_equal("too_large", err.context.reason)
  end)
end

function T:test_arguments_are_checked()
  local ok, err = pcall(http.file.response, "", "x")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  ok = pcall(http.file.response, "/tmp", 1)
  self:assert_false(ok)
end

function T:test_hidden_names_long_names_and_loops_answer_404_and_active_types_are_sandboxed()
  with_tree(function(root)
    reactor.fs.write_file(root .. "/.env", "k=v")
    reactor.fs.write_file(root .. "/a.svg", "<svg/>")
    local loop = pcall(uv.fs_symlink, "loop", root .. "/loop")
    self:assert_equal(404, http.file.response(root, ".env").status)
    self:assert_equal(404, http.file.response(root, "sub/../.env").status)
    self:assert_equal(200, http.file.response(root, ".env", { allow_hidden = true }).status)
    self:assert_equal(404, http.file.response(root, string.rep("a", 5000)).status)
    self:assert_equal(404, http.file.response(root, string.rep("a", 300)).status)
    if loop then self:assert_equal(404, http.file.response(root, "loop").status) end
    self:assert_equal("sandbox; default-src 'none'", http.file.response(root, "a.svg").fields:get("Content-Security-Policy"))
    self:assert_nil(http.file.response(root, "data.bin").fields:get("Content-Security-Policy"))
    pcall(uv.fs_unlink, root .. "/loop")
    pcall(reactor.fs.remove, root .. "/.env")
    pcall(reactor.fs.remove, root .. "/a.svg")
  end)
end

function T:test_a_media_type_given_by_the_caller_that_runs_script_is_sandboxed()
  with_tree(function(root)
    for _, content_type in ipairs({ "text/html", "Image/SVG+XML", "application/xhtml+xml; charset=utf-8",
      "application/javascript", "text/xml", "application/rss+xml" }) do
      local response = http.file.response(root, "data.bin", { content_type = content_type })
      self:assert_equal("sandbox; default-src 'none'", response.fields:get("Content-Security-Policy"), content_type)
    end
    local plain = http.file.response(root, "data.bin", { content_type = "application/pdf" })
    self:assert_nil(plain.fields:get("Content-Security-Policy"))
  end)
end

-- NTFS gives `.env` a short name such as `ENV~1`; a symbolic link stands for it here.
function T:test_a_short_name_does_not_reach_a_hidden_file()
  with_tree(function(root)
    reactor.fs.write_file(root .. "/.env", "k=v")
    local linked = uv.fs_symlink(root .. "/.env", root .. "/ENV~1")
    if linked then
      self:assert_equal(404, http.file.response(root, "ENV~1").status)
      self:assert_equal(200, http.file.response(root, "ENV~1", { allow_hidden = true }).status)
      pcall(uv.fs_unlink, root .. "/ENV~1")
    end
    pcall(reactor.fs.remove, root .. "/.env")
  end)
end

function T:test_a_root_that_does_not_exist_is_a_failure_of_the_server_not_a_404()
  reactor.run(function()
    local ok, err = pcall(http.file.response, tmp("no-such-root"), "a.txt")
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, reactor.IoError))
  end)
end

function T:test_unknown_and_misused_options_are_refused()
  with_tree(function(root)
    for _, options in ipairs({ { maxsize = 1 }, { disposition = "inline" }, { content_type = "a\r\nb: c" }, { content_type = 1 } }) do
      local ok, err = pcall(http.file.response, root, "data.bin", options)
      self:assert_false(ok)
      self:assert_true(core.is_instance_of(err, core.ArgumentError))
    end
  end)
end

return T
