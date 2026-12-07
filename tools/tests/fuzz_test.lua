local test = require("hecate.test")
local fuzz = require("lib.fuzz")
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

return require("hecate.core").finalise(T)
