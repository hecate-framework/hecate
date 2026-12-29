local test = require("hecate.test")
local findings = require("lib.findings")
local util = require("lib.util")

local T = test.Case("FindingsTest")

local function result(rule, level, crate, root)
  return {
    ruleId = rule,
    level = level,
    message = { text = "message of " .. rule },
    locations = { { physicalLocation = { artifactLocation = { uri = "file://" .. (root or "/base") .. "/Cargo.toml" } } } },
    partialFingerprints = { ["cargo-deny/id"] = rule, ["cargo-deny/krate"] = crate },
  }
end

local function sarif(results, rules)
  return {
    version = "2.1.0",
    runs = { { tool = { driver = { name = "cargo-deny", rules = rules or {} } }, results = results } },
  }
end

function T:test_decode_reads_every_kind_of_value()
  local value = assert(util.decode_json('{"a":[1,2.5,-3e2,true,false,null,"x\\n\\u00e9\\ud83d\\ude00"],"b":{}}'))
  self:assert_equal(1, value.a[1])
  self:assert_equal(2.5, value.a[2])
  self:assert_equal(-300.0, value.a[3])
  self:assert_equal(true, value.a[4])
  self:assert_equal(false, value.a[5])
  self:assert_equal("x\né😀", value.a[7])
  self:assert_nil(next(value.b))
end

function T:test_decode_refuses_malformed_documents()
  for _, text in ipairs({ "", "{", "[1,]", '{"a" 1}', "tru", '"x', "{} {}", "01x" }) do
    self:assert_nil((util.decode_json(text)), text)
  end
end

function T:test_an_error_that_the_base_has_too_is_not_introduced()
  local base = sarif({ result("l:rejected", "error", "a@1.0.0") })
  local head = sarif({ result("l:rejected", "error", "a@1.0.0") })
  self:assert_equal(0, #findings.introduced(base, head))
end

function T:test_a_new_error_is_introduced_and_names_its_crate()
  local head = sarif({ result("l:rejected", "error", "a@1.0.0"), result("yanked", "warning", "b@1.0.0") })
  local new = findings.introduced(sarif({}), head)
  self:assert_equal(1, #new)
  self:assert_equal("l:rejected a@1.0.0: message of l:rejected", new[1])
end

function T:test_a_crate_of_the_workspace_is_the_same_in_both_checkouts()
  local base = sarif({ result("l:rejected", "error", "path+file:///base/native#own@0.0.0") })
  local head = sarif({ result("l:rejected", "error", "path+file:///head/native#own@0.0.0") })
  self:assert_equal(0, #findings.introduced(base, head))
end

local function advisory(id)
  local found = result("a:vulnerability", "error", "hyper@0.14.0")
  found.partialFingerprints["cargo-deny/advisory-id"] = id
  return found
end

function T:test_two_advisories_on_one_crate_are_two_findings()
  local head = sarif({ advisory("RUSTSEC-2021-0020"), advisory("RUSTSEC-2021-0078") })
  local new = findings.introduced(sarif({ advisory("RUSTSEC-2021-0020") }), head)
  self:assert_equal(1, #new)
  self:assert_true(new[1]:find("RUSTSEC-2021-0078", 1, true) ~= nil, new[1])
  local results = findings.merge({ { lockfile = "Cargo.lock", sarif = head } }).runs[1].results
  self:assert_true(results[1].partialFingerprints.primaryLocationLineHash
    ~= results[2].partialFingerprints.primaryLocationLineHash)
end

function T:test_without_a_base_every_error_is_introduced()
  self:assert_equal(1, #findings.introduced(nil, sarif({ result("l:rejected", "error", "a@1.0.0") })))
end

function T:test_load_refuses_what_is_not_the_report_of_a_run()
  self:assert_nil((findings.parse("")))
  self:assert_nil((findings.parse("{}")))
  self:assert_nil((findings.parse('{"version":"2.1.0","runs":[]}')))
  self:assert_not_nil((findings.parse('{"version":"2.1.0","runs":[{"tool":{"driver":{"name":"x"}},"results":[]}]}')))
end

function T:test_publish_merges_the_reports_of_a_tool_onto_their_lockfiles()
  local merged = findings.merge({
    { lockfile = "packages/a/native/Cargo.lock", sarif = sarif({ result("l:rejected", "error", "x@1.0.0") }, { { id = "l:rejected" } }) },
    { lockfile = "packages/b/native/Cargo.lock", sarif = sarif({ result("l:rejected", "error", "x@1.0.0") }, { { id = "l:rejected" } }) },
  })
  self:assert_equal(1, #merged.runs)
  self:assert_equal(1, #merged.runs[1].tool.driver.rules)
  local first, second = merged.runs[1].results[1], merged.runs[1].results[2]
  self:assert_equal("packages/a/native/Cargo.lock", first.locations[1].physicalLocation.artifactLocation.uri)
  self:assert_equal("l:rejected x@1.0.0: message of l:rejected", first.message.text)
  self:assert_true(first.partialFingerprints.primaryLocationLineHash ~= second.partialFingerprints.primaryLocationLineHash)
end

function T:test_publish_leaves_out_the_hygiene_warnings_of_cargo_deny()
  local merged = findings.merge({ { lockfile = "Cargo.lock", sarif = sarif({
    result("b:duplicate", "warning", "a@1.0.0"), result("l:license-not-encountered", "warning", "a@1.0.0"),
    result("a:yanked", "warning", "b@1.0.0"), result("b:banned", "error", "c@1.0.0"),
  }) } })
  self:assert_equal(2, #merged.runs[1].results)
  self:assert_equal("a:yanked", merged.runs[1].results[1].ruleId)
end

function T:test_serious_alerts_are_those_of_high_severity_or_errors_without_one()
  local pages = assert(util.decode_json([=[[[
    {"rule":{"security_severity_level":"critical","severity":"warning"}},
    {"rule":{"security_severity_level":"high","severity":"error"}},
    {"rule":{"security_severity_level":"medium","severity":"error"}}
  ],[
    {"rule":{"security_severity_level":null,"severity":"error"}},
    {"rule":{"security_severity_level":null,"severity":"warning"}},
    {"rule":{"severity":"note"}}
  ]]]=]))
  self:assert_equal(3, findings.serious(pages))
end

function T:test_an_answer_that_is_not_a_list_of_alerts_is_refused()
  self:assert_nil((findings.serious(assert(util.decode_json('{"message":"no analysis found"}')))))
  self:assert_nil((findings.serious(assert(util.decode_json('[{"message":"Not Found"}]')))))
  self:assert_equal(0, findings.serious(assert(util.decode_json("[[]]"))))
end

function T:test_an_empty_report_keeps_its_lists_as_lists()
  local text = findings.encode(findings.merge({ { lockfile = "Cargo.lock", sarif = sarif({}) } }))
  self:assert_true(text:find('"results":[]', 1, true) ~= nil, text)
  self:assert_true(text:find('"rules":[]', 1, true) ~= nil, text)
end

return T
