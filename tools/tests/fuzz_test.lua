local test = require("hecate.test")
local fuzz = require("lib.fuzz")
local util = require("lib.util")
local T = test.Case("FuzzTest")

function T:test_parse_reads_target_and_seconds()
  local options = assert(fuzz.parse({ "feed", "--seconds", "30" }))
  self:assert_equal("feed", options.target)
  self:assert_equal(30, options.seconds)
end

function T:test_parse_defaults_to_sixty_seconds()
  self:assert_equal(60, assert(fuzz.parse({ "feed" })).seconds)
end

function T:test_parse_rejects_a_missing_target_and_a_bad_duration()
  self:assert_nil(fuzz.parse({}))
  self:assert_nil(fuzz.parse({ "feed", "--seconds", "x" }))
  self:assert_nil(fuzz.parse({ "feed", "--seconds" }))
end

function T:test_find_locates_the_crate_of_a_target()
  local targets = { { package = "net", name = "feed" }, { package = "net", name = "private_key" } }
  self:assert_equal("net", fuzz.find(targets, "private_key").package)
  self:assert_nil(fuzz.find(targets, "missing"))
end

function T:test_command_runs_cargo_fuzz_with_a_time_limit()
  local cmd = fuzz.command("packages/net/native", "feed", 45)
  self:assert_true(cmd:find("cargo +nightly fuzz run feed", 1, true) ~= nil)
  self:assert_true(cmd:find("-max_total_time=45", 1, true) ~= nil)
end

function T:test_c_command_builds_a_sanitized_fuzzer_and_runs_it_with_a_time_limit()
  local cmd = fuzz.c_command({ cc = "clang", include = "/lua/include", lib = "/lua/lib/liblua.a", source = "csrc/fuzz/decode.c",
    binary = "work/fuzzer", corpus = "work/corpus", seeds = "csrc/fuzz/seeds", artifacts = "csrc/fuzz/artifacts" }, 45)
  self:assert_true(cmd:find("-fsanitize=fuzzer,address,undefined", 1, true) ~= nil)
  self:assert_true(cmd:find("liblua.a", 1, true) ~= nil)
  self:assert_true(cmd:find("-max_total_time=45", 1, true) ~= nil)
  self:assert_true(cmd:find("-artifact_prefix=", 1, true) ~= nil)
end

function T:test_c_command_links_the_extra_sources()
  local cmd = fuzz.c_command({ cc = "clang", include = "/i", lib = "/l/liblua.a", source = "csrc/fuzz/parse.c", binary = "b", corpus = "c",
    seeds = "s", artifacts = "a", extra = { "csrc/vendor/llhttp/api.c", "csrc/vendor/llhttp/llhttp.c" } }, 5)
  self:assert_true(cmd:find("api.c", 1, true) ~= nil and cmd:find("llhttp.c", 1, true) ~= nil)
end

function T:test_parse_reads_build_and_prebuilt_directories()
  self:assert_equal("out", assert(fuzz.parse({ "--build", "out" })).build)
  local options = assert(fuzz.parse({ "feed", "--prebuilt", "bin", "--seconds", "5" }))
  self:assert_equal("bin", options.prebuilt)
  self:assert_equal("feed", options.target)
  self:assert_equal(5, options.seconds)
end

function T:test_parse_rejects_inconsistent_build_arguments()
  self:assert_nil(fuzz.parse({ "--build" }))
  self:assert_nil(fuzz.parse({ "--build", "--seconds", "5" }))
  self:assert_nil(fuzz.parse({ "--build", "out", "feed" }))
  self:assert_nil(fuzz.parse({ "--build", "out", "--prebuilt", "bin" }))
  self:assert_nil(fuzz.parse({ "feed", "--prebuilt" }))
end

function T:test_build_command_builds_every_target_of_the_crate()
  local cmd = fuzz.build_command("packages/net/native")
  self:assert_true(cmd:find("cargo +nightly fuzz build", 1, true) ~= nil)
  self:assert_nil(cmd:find("-max_total_time", 1, true))
end

function T:test_run_command_runs_a_prebuilt_binary_with_its_corpus_and_a_time_limit()
  local cmd = fuzz.run_command({ binary = "bin/feed", corpus = "corpus/feed", artifacts = "artifacts/feed" }, 30)
  self:assert_true(cmd:find("feed", 1, true) ~= nil and cmd:find("corpus", 1, true) ~= nil) -- the quoting of paths differs on Windows
  self:assert_true(cmd:find("-artifact_prefix=", 1, true) ~= nil)
  self:assert_true(cmd:find("-max_total_time=30", 1, true) ~= nil)
  self:assert_nil(cmd:find("clang", 1, true))
  local with_seeds = fuzz.run_command({ binary = "b", corpus = "c", seeds = "seeds", artifacts = "a" }, 1)
  self:assert_true(with_seeds:find("seeds", 1, true) ~= nil)
end

function T:test_c_build_command_only_compiles()
  local cmd = fuzz.c_build_command({ cc = "clang", include = "/i", lib = "/l/liblua.a", source = "d.c", binary = "out/d" })
  self:assert_true(cmd:find("-fsanitize=fuzzer,address,undefined", 1, true) ~= nil)
  self:assert_nil(cmd:find("-max_total_time", 1, true))
end

function T:test_tail_keeps_the_last_lines_and_says_how_many_were_omitted()
  local text = "a\nb\nc\nd\ne\n"
  self:assert_equal("c\nd\ne", fuzz.tail(text, 3):gsub("^.-\n", ""))
  self:assert_true(fuzz.tail(text, 3):find("2 earlier lines omitted", 1, true) ~= nil)
  self:assert_equal("a\nb", fuzz.tail("a\nb\n", 3))
end

function T:test_parse_reads_the_base_and_report_directories_of_a_prebuilt_run()
  self:assert_equal("old", assert(fuzz.parse({ "feed", "--prebuilt", "bin", "--base", "old" })).base)
  self:assert_equal("out", assert(fuzz.parse({ "feed", "--prebuilt", "bin", "--report", "out" })).report)
  self:assert_nil(fuzz.parse({ "feed", "--base", "old" }))
  self:assert_nil(fuzz.parse({ "feed", "--report", "out" }))
  self:assert_nil(fuzz.parse({ "feed", "--prebuilt", "bin", "--base", "old", "--report", "out" }))
end

function T:test_new_inputs_are_those_the_run_wrote()
  self:assert_equal("crash-b", table.concat(fuzz.new_inputs({ "crash-a" }, { "crash-a", "crash-b" }), ","))
  self:assert_equal(0, #fuzz.new_inputs({ "crash-a" }, { "crash-a" }))
end

function T:test_an_input_that_the_base_fails_on_too_is_not_introduced()
  local ran = {}
  local introduced = fuzz.introduced({ "crash-a", "crash-b" }, function(name)
    ran[#ran + 1] = name
    return name == "crash-b" -- the base passes on crash-b only
  end, true)
  self:assert_equal("crash-b", table.concat(introduced, ","))
  self:assert_equal(2, #ran)
end

function T:test_replay_command_runs_one_input()
  local cmd = fuzz.replay_command("old/feed", "artifacts/crash-a")
  self:assert_true(cmd:find(util.quote("old/feed") .. " " .. util.quote("artifacts/crash-a"), 1, true) ~= nil)
end

function T:test_undefined_behaviour_stops_a_fuzzer_so_that_it_is_a_failure()
  -- also for a binary of the base, whatever flags it was built with
  local option = "UBSAN_OPTIONS=halt_on_error=1"
  self:assert_equal(1, fuzz.replay_command("old/feed", "crash-a"):find(option, 1, true))
  self:assert_equal(1, fuzz.run_command({ binary = "b", corpus = "c", artifacts = "a" }, 1):find(option, 1, true))
end

function T:test_a_base_fuzzer_that_cannot_run_at_all_excuses_no_input()
  local introduced = fuzz.introduced({ "crash-a", "crash-b" }, function() return false end, false)
  self:assert_equal("crash-a,crash-b", table.concat(introduced, ","))
end

local function report(inputs)
  return fuzz.sarif({ target = "feed", source = "packages/net/native/fuzz/fuzz_targets/feed.rs",
    log = "noise\nSUMMARY: AddressSanitizer: heap-buffer-overflow", inputs = inputs })
end

function T:test_a_report_holds_the_input_the_log_and_one_error_per_input()
  local run = report({ { name = "crash-a", bytes = "abc" }, { name = "crash-b", bytes = "" } }).runs[1]
  self:assert_equal(2, #run.results)
  local result = run.results[1]
  self:assert_equal("error", result.level)
  self:assert_equal("fuzz/feed", result.ruleId)
  self:assert_equal("fuzz/feed", run.tool.driver.rules[1].id)
  self:assert_equal("packages/net/native/fuzz/fuzz_targets/feed.rs", result.locations[1].physicalLocation.artifactLocation.uri)
  self:assert_true(result.message.text:find("YWJj", 1, true) ~= nil)
  self:assert_true(result.message.text:find("heap-buffer-overflow", 1, true) ~= nil)
  self:assert_equal("feed crash-a", result.partialFingerprints.primaryLocationLineHash)
end

function T:test_an_input_over_the_limit_is_left_out_of_the_report()
  local text = report({ { name = "crash-a", bytes = ("x"):rep(fuzz.INPUT_LIMIT + 1) } }).runs[1].results[1].message.text
  self:assert_true(#text < fuzz.INPUT_LIMIT)
  self:assert_true(text:find("too large", 1, true) ~= nil)
end

return require("hecate.core").finalise(T)
