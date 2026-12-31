local test = require("hecate.test")
local sanitize = require("lib.sanitize")
local T = test.Case("SanitizeTest")

function T:test_cflags_enable_both_sanitizers_and_stop_on_undefined_behaviour()
  local flags = sanitize.cflags()
  self:assert_true(flags:find("address,undefined", 1, true) ~= nil)
  self:assert_true(flags:find("-fsanitize-undefined-trap-on-error", 1, true) ~= nil)
end

function T:test_runtime_accepts_a_path_and_rejects_a_bare_name()
  self:assert_equal("/usr/lib/gcc/x86_64-linux-gnu/13/libasan.so", sanitize.runtime("/usr/lib/gcc/x86_64-linux-gnu/13/libasan.so\n"))
  self:assert_nil(sanitize.runtime("libasan.so\n"))
  self:assert_nil(sanitize.runtime(""))
end

function T:test_the_runtime_name_depends_on_the_platform()
  self:assert_equal("libasan.so", sanitize.runtime_name(false))
  self:assert_equal("libclang_rt.asan_osx_dynamic.dylib", sanitize.runtime_name(true))
end

function T:test_environment_inserts_the_runtime_with_dyld_on_macos()
  local env = sanitize.environment("/x/libclang_rt.asan_osx_dynamic.dylib", true)
  self:assert_true(env:find("DYLD_INSERT_LIBRARIES=/x/libclang_rt.asan_osx_dynamic.dylib", 1, true) == 1)
  self:assert_nil(env:find("LD_PRELOAD", 1, true))
end

function T:test_environment_keeps_the_preload_for_the_workers()
  -- AddressSanitizer strips the preload from its own environment unless told not to (macOS workers of `hecate test`)
  self:assert_true(sanitize.environment("/x/libclang_rt.asan_osx_dynamic.dylib", true):find("strip_env=0", 1, true) ~= nil)
end

function T:test_environment_preloads_the_runtime()
  self:assert_true(sanitize.environment("/x/libasan.so"):find("LD_PRELOAD=/x/libasan.so", 1, true) == 1)
end

function T:test_environment_writes_reports_to_files_and_reports_the_traps()
  local env = sanitize.environment("/x/libasan.so", false, "/r/logs/report")
  self:assert_true(env:find("log_path=/r/logs/report", 1, true) ~= nil)
  -- undefined behaviour traps (SIGILL, SIGTRAP on arm64): without these the report would be an unexplained crash
  self:assert_true(env:find("handle_sigill=1", 1, true) ~= nil)
  self:assert_true(env:find("handle_sigtrap=1", 1, true) ~= nil)
end

local LINUX = [[
AddressSanitizer:DEADLYSIGNAL
=================================================================
==6779==ERROR: AddressSanitizer: ILL on unknown address 0x7fd358ede47c (pc 0x7fd358ede47c T0)
    #0 0x7fd358ede47c in overflow /home/runner/work/hecate/packages/json/csrc/dtoa.c:5
    #1 0x563afbb9567a in luaD_precall (/opt/lua-5.5/bin/lua+0xf67a) (BuildId: e117)
]]

local HEAP = [[
==12==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x602000000014 at pc 0x55d5
WRITE of size 1 at 0x602000000014 thread T0
    #0 0x7f11 in __interceptor_memcpy (/usr/lib/libasan.so+0x1)
    #1 0x7f12 in parse_header+0x1c (http_parser.so:arm64+0x3f)

0x602000000014 is located 0 bytes to the right of 4-byte region
allocated by thread T0 here:
    #0 0x7f13 in malloc (/usr/lib/libasan.so+0x2)
    #1 0x7f14 in other /home/runner/work/hecate/packages/http/csrc/other.c:9
]]

function T:test_a_report_is_identified_by_its_kind_and_the_frame_in_the_project()
  local found = sanitize.parse(LINUX)
  self:assert_equal(1, #found)
  self:assert_equal("ILL", found[1].kind)
  self:assert_equal("overflow", found[1].symbol)
  self:assert_equal("packages/json/csrc/dtoa.c", found[1].path)
  self:assert_equal(5, found[1].line)
end

function T:test_the_frames_of_the_runtime_and_of_the_allocation_are_not_the_place_of_a_finding()
  local found = sanitize.parse(HEAP)
  self:assert_equal(1, #found)
  self:assert_equal("heap-buffer-overflow", found[1].kind)
  self:assert_equal("parse_header", found[1].symbol)
  self:assert_nil(found[1].path)
end

function T:test_a_text_without_an_error_holds_no_finding()
  self:assert_equal(0, #sanitize.parse("==1==WARNING: AddressSanitizer failed to allocate\n"))
end

function T:test_only_the_findings_that_the_base_does_not_have_are_introduced()
  local base = sanitize.parse(LINUX)
  local moved = sanitize.parse((LINUX:gsub("dtoa%.c:5", "dtoa.c:50"):gsub("7fd358ede47c", "1234")))
  self:assert_equal(0, #sanitize.introduced(base, moved))
  local head = sanitize.parse(LINUX .. HEAP)
  local new = sanitize.introduced(base, head)
  self:assert_equal(1, #new)
  self:assert_equal("heap-buffer-overflow", new[1].kind)
end

function T:test_a_finding_without_a_function_is_never_taken_for_one_of_the_base()
  local text = "==1==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x1\n    #0 0x7f11  (/x/json.so+0x3f)\n"
  self:assert_equal(1, #sanitize.introduced(sanitize.parse(text), sanitize.parse(text)))
end

function T:test_the_sarif_report_holds_one_error_per_distinct_finding()
  local found = sanitize.parse(LINUX .. LINUX)
  local sarif = sanitize.sarif(found)
  local run = sarif.runs[1]
  self:assert_equal(1, #run.results)
  self:assert_equal("error", run.results[1].level)
  self:assert_equal("packages/json/csrc/dtoa.c", run.results[1].locations[1].physicalLocation.artifactLocation.uri)
  self:assert_true(run.results[1].message.text:find("in overflow", 1, true) ~= nil)
  -- an empty report closes the alerts that a previous run opened
  self:assert_equal(0, #sanitize.sarif({}).runs[1].results)
end

return require("hecate.core").finalise(T)
