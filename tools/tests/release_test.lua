local test = require("hecate.test")
local util = require("lib.util")
local task = require("tasks.release")
local T = test.Case("ReleaseTest")

local GOOD = "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n### Added\n\n- `core`: first.\n"

local function write(path, data)
  util.mkdir(path:match("^(.*)/[^/]*$"))
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

function T:set_up()
  self.root = assert(util.make_temp_dir(".hecate/tmp", "release-test"))
  write(self.root .. "/VERSION", "0.1.0\n")
  write(self.root .. "/CHANGELOG.md", GOOD)
  write(self.root .. "/website/user/en/reference/compatibility.md", "| Hecate | Lua |\n|---|---|\n| 0.x | 5.5 |\n")
  write(self.root .. "/docs/adr/README.md", "| [0011](0011-x.md) | ORM follows Data Mapper | Proposed |\n| [0001](0001-x.md) | Lua | Accepted |\n")
end

function T:tear_down() util.remove_tree(self.root) end

function T:test_the_compatibility_page_needs_a_row_naming_the_lua_line()
  self:assert_equal(0, #task.compatibility_problems("| 0.x | 5.5 |\n", "0.4.2rc1", "5.5"))
  self:assert_equal(1, #task.compatibility_problems("| 0.x | 5.4 |\n", "0.4.2", "5.5"))
  self:assert_equal(1, #task.compatibility_problems("| 1.x | 5.5 |\n", "0.4.2", "5.5"))
  write(self.root .. "/website/user/en/reference/compatibility.md", "nothing\n")
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_true(not report.ok)
end

function T:test_release_notes_group_the_entries_by_kind_then_by_scope()
  local text = "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n## [0.2.0] — 2026-12-05 — Lua 5.5\n\n### Added\n\n"
    .. "- `router`: reverse routing.\n- feat(core): sandbox.\n- `router`: a second one,\n  on two lines.\n\n### Fixed\n\n- fix(kernel): headers.\n\n"
    .. "## [0.1.0] — 2026-11-01 — Lua 5.5\n\n### Added\n\n- `core`: old.\n"
  local notes, problem = task.release_notes(text, "0.2.0")
  notes = assert(notes, problem)
  self:assert_true(notes:find("### Added\n\n#### core\n\n%- sandbox%.\n\n#### router\n\n%- reverse routing%.\n%- a second one,\n  on two lines%.", 1) ~= nil, notes)
  self:assert_true(notes:find("### Fixed\n\n#### kernel\n\n%- headers%.") ~= nil, notes)
  self:assert_true(not notes:find("old", 1, true))
  local none, missing = task.release_notes(text, "9.9.9")
  self:assert_true(none == nil and missing ~= nil)
end

function T:test_the_notes_task_writes_the_file_of_the_version()
  write(self.root .. "/CHANGELOG.md", "# Changelog\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n### Added\n\n- `core`: first.\n")
  local report = task.run({ root = self.root, args = { "notes", "--out=notes.md" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local f = assert(io.open(self.root .. "/notes.md", "rb"))
  local body = f:read("a")
  f:close()
  self:assert_true(body:find("#### core", 1, true) ~= nil, body)
end

function T:test_limit_notes_keeps_a_short_text_and_cuts_a_long_one_at_an_entry()
  local short = "### Added\n\n#### core\n\n- one.\n"
  local kept, cut = task.limit_notes(short, 1000)
  self:assert_equal(short, kept)
  self:assert_true(not cut)
  local entries = {}
  for i = 1, 40 do entries[i] = "- entry number " .. i .. " of the list." end
  local long = "### Added\n\n#### core\n\n" .. table.concat(entries, "\n") .. "\n\n### Fixed\n\n#### kernel\n\n- last.\n"
  local limited, truncated = task.limit_notes(long, 400)
  self:assert_true(truncated)
  self:assert_true(#limited <= 400, tostring(#limited))
  self:assert_true(limited:find("CHANGELOG.md", 1, true) ~= nil, limited)
  self:assert_true(not limited:find("last.", 1, true), limited)
  -- The cut is at a whole entry: the text before the notice ends with "of the list." and never with a half line.
  self:assert_true(limited:find("of the list%.\n\n_") ~= nil, limited)
end

function T:test_limit_notes_does_not_leave_a_heading_without_entries()
  local text = "### Added\n\n#### core\n\n- " .. string.rep("a", 60) .. "\n\n#### router\n\n- " .. string.rep("b", 200) .. "\n"
  local limited, truncated = task.limit_notes(text, 300)
  self:assert_true(truncated)
  self:assert_true(not limited:find("#### router", 1, true), limited)
  self:assert_true(limited:find("#### core", 1, true) ~= nil, limited)
end

function T:test_the_notes_task_stays_under_the_limit_of_github()
  local entries = {}
  for i = 1, 3000 do entries[i] = "- feat(core): a long enough entry number " .. i .. " to fill the section of the changelog." end
  write(self.root .. "/CHANGELOG.md", "# Changelog\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n### Added\n\n" .. table.concat(entries, "\n") .. "\n")
  local report = task.run({ root = self.root, args = { "notes", "--out=notes.md" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_true(report.data.truncated)
  local f = assert(io.open(self.root .. "/notes.md", "rb"))
  local body = f:read("a")
  f:close()
  self:assert_true(#body <= 100000, tostring(#body))
  self:assert_true(body:find("CHANGELOG.md", 1, true) ~= nil)
  local custom = task.run({ root = self.root, args = { "notes", "--out=small.md", "--max-bytes=2000" } })
  self:assert_true(custom.ok and custom.data.truncated)
  local g = assert(io.open(self.root .. "/small.md", "rb"))
  local small = g:read("a")
  g:close()
  self:assert_true(#small <= 2001, tostring(#small))
  local bad = task.run({ root = self.root, args = { "notes", "--max-bytes=ten" } })
  self:assert_true(not bad.ok)
end

function T:test_a_releasable_tree_passes()
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("0.1.0", report.data.version)
  self:assert_equal("0011 ORM follows Data Mapper", report.data.proposed[1])
  self:assert_equal(1, #report.data.proposed)
end

function T:test_a_missing_version_section_is_reported()
  write(self.root .. "/VERSION", "0.2.0\n")
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("[0.2.0]", 1, true) ~= nil)
end

function T:test_unreleased_entries_and_a_missing_lua_line_are_reported()
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01\n\n- `core`: first.\n")
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_equal(2, #report.problems)
end

function T:test_a_failing_gate_fails_the_task()
  local gates = {}
  for _, name in ipairs(task.GATES) do gates[name] = function() return { ok = true, problems = {} } end end
  gates["check-versions"] = function() return { ok = false, problems = { "rockspec differs" } } end
  local report = task.run({ root = self.root, args = { "verify" }, gates = gates })
  self:assert_false(report.ok)
  self:assert_equal("check-versions: rockspec differs", report.problems[1])
end

function T:test_prepare_moves_the_unreleased_entries_to_a_dated_section()
  write(self.root .. "/CHANGELOG.md", "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n### Added\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n- `core`: first.\n")
  local report = task.run({ root = self.root, args = { "prepare", "0.2.0" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local changelog = assert(io.open(self.root .. "/CHANGELOG.md", "rb")):read("a")
  self:assert_true(changelog:find("## [Unreleased] — Lua 5.5\n\n## [0.2.0] — 2026-12-24 — Lua 5.5\n\n### Added\n\n- `core`: pending.", 1, true) ~= nil)
  self:assert_equal("0.2.0\n", assert(io.open(self.root .. "/VERSION", "rb")):read("a"))
  self:assert_true(task.run({ root = self.root, args = { "verify", "--skip-gates" } }).ok)
end

local WITH_CANDIDATES = "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n### Fixed\n\n- `kernel`: newest.\n\n"
  .. "## [0.1.0rc2] — 2026-12-09 — Lua 5.5\n\n### Added\n\n- `core`: second candidate.\n\n### Fixed\n\n- `tools`: a fix of rc2.\n\n"
  .. "## [0.1.0rc1] — 2026-12-08 — Lua 5.5\n\n### Added\n\n- `core`: first candidate,\n  on two lines.\n\n"
  .. "## [0.0.9] — 2026-11-01 — Lua 5.5\n\n### Added\n\n- `core`: older.\n\n## [0.0.9rc1] — 2026-10-30 — Lua 5.5\n\n### Added\n\n- `core`: older candidate.\n"

function T:test_a_stable_version_folds_the_candidates_since_the_last_stable_version()
  write(self.root .. "/VERSION", "0.1.0rc2\n")
  write(self.root .. "/CHANGELOG.md", WITH_CANDIDATES)
  local report = task.run({ root = self.root, args = { "prepare", "0.1.0" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local changelog = assert(io.open(self.root .. "/CHANGELOG.md", "rb")):read("a")
  local expected = "## [Unreleased] — Lua 5.5\n\n## [0.1.0] — 2026-12-24 — Lua 5.5\n\n"
    .. "### Fixed\n\n- `kernel`: newest.\n- `tools`: a fix of rc2.\n\n"
    .. "### Added\n\n- `core`: second candidate.\n- `core`: first candidate,\n  on two lines.\n\n"
    .. "## [0.0.9] — 2026-11-01"
  self:assert_true(changelog:find(expected, 1, true) ~= nil, changelog)
  self:assert_true(not changelog:find("## [0.1.0rc", 1, true), changelog)
  -- A candidate below the last stable version belongs to that version and stays.
  self:assert_true(changelog:find("## [0.0.9rc1]", 1, true) ~= nil, changelog)
  self:assert_true(task.run({ root = self.root, args = { "verify", "--skip-gates" } }).ok)
end

function T:test_a_stable_version_can_be_prepared_from_the_candidates_alone()
  write(self.root .. "/VERSION", "0.1.0rc1\n")
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n## [0.1.0rc1] — 2026-12-08 — Lua 5.5\n\n### Added\n\n- `core`: first candidate.\n")
  local report = task.run({ root = self.root, args = { "prepare", "0.1.0" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local changelog = assert(io.open(self.root .. "/CHANGELOG.md", "rb")):read("a")
  self:assert_true(changelog:find("## [0.1.0] — 2026-12-24 — Lua 5.5\n\n### Added\n\n- `core`: first candidate.", 1, true) ~= nil, changelog)
end

function T:test_a_candidate_does_not_fold_the_earlier_candidates()
  write(self.root .. "/CHANGELOG.md", WITH_CANDIDATES)
  local report = task.run({ root = self.root, args = { "prepare", "0.1.0rc3" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local changelog = assert(io.open(self.root .. "/CHANGELOG.md", "rb")):read("a")
  self:assert_true(changelog:find("## [0.1.0rc3] — 2026-12-24 — Lua 5.5\n\n### Fixed\n\n- `kernel`: newest.\n\n## [0.1.0rc2]", 1, true) ~= nil, changelog)
end

function T:test_prepare_sets_the_version_field_of_the_modules()
  write(self.root .. "/packages/core/hecate-core-scm-1.rockspec", 'package = "hecate-core"\nversion = "scm-1"\n')
  write(self.root .. "/packages/core/src/hecate/core/init.lua", 'local core = {\n  version = "0.1.0",\n  other = 1,\n}\nreturn core\n')
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n")
  local report = task.run({ root = self.root, args = { "prepare", "0.2.0" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local text = assert(io.open(self.root .. "/packages/core/src/hecate/core/init.lua", "rb")):read("a")
  self:assert_equal('local core = {\n  version = "0.2.0",\n  other = 1,\n}\nreturn core\n', text)
end

function T:test_prepare_refuses_a_bad_version_an_empty_unreleased_and_a_version_going_back()
  self:assert_false(task.run({ root = self.root, args = { "prepare", "v1.0" } }).ok)
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.2.0" }, today = "2026-12-24" }).ok)
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n- `core`: first.\n")
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.1.0" }, today = "2026-12-24" }).ok)
end

function T:test_a_revision_adds_the_unreleased_entries_to_the_section_of_the_released_version()
  write(self.root .. "/CHANGELOG.md", "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n### Fixed\n\n- `ci`: a fix.\n\n### Added\n\n- `doc`: a page.\n\n"
    .. "## [0.1.0] — 2026-12-01 — Lua 5.5\n\n### Added\n\n- `core`: first.\n\n## [0.0.9] — 2026-11-01 — Lua 5.5\n\n- `core`: older.\n")
  local report = task.run({ root = self.root, args = { "prepare", "0.1.0", "1" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local changelog = assert(io.open(self.root .. "/CHANGELOG.md", "rb")):read("a")
  local expected = "## [Unreleased] — Lua 5.5\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n"
    .. "### Added\n\n- `core`: first.\n- `doc`: a page.\n\n### Fixed\n\n- `ci`: a fix.\n\n## [0.0.9]"
  self:assert_true(changelog:find(expected, 1, true) ~= nil, changelog)
  self:assert_equal("0.1.0\n", assert(io.open(self.root .. "/VERSION", "rb")):read("a"), "VERSION is the version, not the revision")
  self:assert_true(task.run({ root = self.root, args = { "verify", "--skip-gates" } }).ok)
end

function T:test_a_revision_needs_the_version_to_be_released_and_entries_to_add()
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n- `core`: first.\n")
  local same = task.run({ root = self.root, args = { "prepare", "0.1.0" }, today = "2026-12-24" })
  self:assert_false(same.ok)
  self:assert_true(same.problems[1]:find("revision", 1, true) ~= nil, same.problems[1]) -- it says how to release a revision
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.2.0", "1" }, today = "2026-12-24" }).ok, "no revision 1 of an unreleased version")
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.1.0", "x" }, today = "2026-12-24" }).ok)
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n- `core`: first.\n")
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.1.0", "1" }, today = "2026-12-24" }).ok, "nothing to add")
end

function T:test_other_subcommands_are_refused()
  self:assert_false(task.run({ root = self.root, args = { "binaries" } }).ok)
end

function T:test_sign_writes_sorted_checksums_and_skips_itself()
  write(self.root .. "/art/b.txt", "abc")
  write(self.root .. "/art/a.txt", "")
  write(self.root .. "/art/sub/c.txt", "x")
  local report = task.run({ root = self.root, args = { "sign", "art" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, report.data.files)
  local f = assert(io.open(self.root .. "/art/SHA256SUMS", "rb"))
  local text = f:read("a")
  f:close()
  self:assert_equal("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  a.txt\n"
    .. "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  b.txt\n", text)
  -- a second run does not checksum the checksum file
  self:assert_equal(2, task.run({ root = self.root, args = { "sign", "art" } }).data.files)
end

function T:test_sign_needs_a_directory_with_files()
  self:assert_false(task.run({ root = self.root, args = { "sign" } }).ok)
  self:assert_false(task.run({ root = self.root, args = { "sign", "missing" } }).ok)
  util.mkdir(self.root .. "/empty")
  self:assert_false(task.run({ root = self.root, args = { "sign", "empty" } }).ok)
end

function T:test_sign_packages_signs_the_apk_the_rpm_and_the_arch_package_and_refreshes_the_checksums()
  local linux_package = require("lib.linux_package")
  local sha256 = require("lib.sha256")
  if not (select(2, util.capture("gzip --version >/dev/null 2>&1")) and select(2, util.capture("openssl version >/dev/null 2>&1"))) then return end
  local key = self.root .. "/k.rsa"
  self:assert_true(select(2, util.capture(("openssl genrsa -out %s 2048 2>/dev/null"):format(util.quote(key)))))
  local files = linux_package.files("apk", { executable = "x", license = "l", completions = { bash = "b", zsh = "z", fish = "f" } })
  local apk = assert(linux_package.apk(files, assert(linux_package.versions("0.1.0-1")), { scratch = self.root }))
  write(self.root .. "/dist/hecate-0.1.0-r1.x86_64.apk", apk)
  write(self.root .. "/dist/hecate-0.1.0-r1.x86_64.apk.sha256", sha256.hex(apk) .. "  hecate-0.1.0-r1.x86_64.apk\n")
  write(self.root .. "/dist/hecate-0.1.0-1.x86_64.rpm", "rpm bytes")
  write(self.root .. "/dist/hecate-0.1.0-1-x86_64.pkg.tar.zst", "arch bytes")
  write(self.root .. "/dist/hecate_0.1.0-1_amd64.deb", "deb bytes")
  write(self.root .. "/pass", "secret\n")
  local commands = {}
  local report = task.run({ root = self.root, args = { "sign-packages", "dist", "--apk-key=k.rsa", "--apk-key-name=hecate-apk.rsa.pub",
    "--gpg-key-id=ABCD", "--gpg-passphrase-file=pass", "--gpg-home=gnupg" },
    run = function(cmd)
      commands[#commands + 1] = cmd
      local out = cmd:match("%-%-output ['\"]([^'\"]+)['\"]")
      if out then write(out, "signature") end
      if cmd:find("rpmsign", 1, true) then write(self.root .. "/dist/hecate-0.1.0-1.x86_64.rpm", "signed rpm bytes") end
      return "", true
    end })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local signed = assert(io.open(self.root .. "/dist/hecate-0.1.0-r1.x86_64.apk", "rb")):read("a")
  self:assert_equal(apk, signed:sub(-#apk))
  self:assert_true(#signed > #apk)
  self:assert_equal(sha256.hex(signed) .. "  hecate-0.1.0-r1.x86_64.apk\n", assert(io.open(self.root .. "/dist/hecate-0.1.0-r1.x86_64.apk.sha256", "rb")):read("a"))
  self:assert_equal("signature", assert(io.open(self.root .. "/dist/hecate-0.1.0-1-x86_64.pkg.tar.zst.sig", "rb")):read("a"))
  self:assert_equal(2, #commands, "one rpmsign and one gpg")
  local rpmsign, detach
  for _, command in ipairs(commands) do
    if command:find("^rpmsign") then rpmsign = command elseif command:find("^gpg ") then detach = command end
  end
  self:assert_true(rpmsign and rpmsign:find("--addsign", 1, true) ~= nil and rpmsign:find("ABCD", 1, true) ~= nil and rpmsign:find("--passphrase-file", 1, true) ~= nil, tostring(rpmsign))
  self:assert_true(detach and detach:find("--detach-sign", 1, true) ~= nil and detach:find("--local-user ", 1, true) ~= nil and detach:find("ABCD", 1, true) ~= nil, tostring(detach))
  self:assert_equal(sha256.hex("signed rpm bytes") .. "  hecate-0.1.0-1.x86_64.rpm\n", assert(io.open(self.root .. "/dist/hecate-0.1.0-1.x86_64.rpm.sha256", "rb")):read("a"))
  self:assert_equal(nil, io.open(self.root .. "/dist/hecate_0.1.0-1_amd64.deb.sig"), "the deb is not signed (no apt repository yet)")
  -- a failing signer fails the task
  local failing = task.run({ root = self.root, args = { "sign-packages", "dist", "--apk-key=k.rsa", "--apk-key-name=k", "--gpg-key-id=ABCD" },
    run = function() return "no secret key", false end })
  self:assert_false(failing.ok)
  self:assert_false(task.run({ root = self.root, args = { "sign-packages", "dist" } }).ok, "the keys are required")
end

local function rock_tree(root)
  write(root .. "/VERSION", "0.1.0\n")
  write(root .. "/packages/core/hecate-core-scm-1.rockspec",
    'rockspec_format = "3.0"\npackage = "hecate-core"\nversion = "scm-1"\n\nsource = {\n  url = "git+https://github.com/hecate-framework/hecate-core.git",\n}\n\ndescription = {\n  license = "MIT",\n}\n\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n')
  write(root .. "/packages/net/hecate-net-scm-1.rockspec",
    'rockspec_format = "3.0"\npackage = "hecate-net"\nversion = "scm-1"\n\nsource = {\n  url = "git+https://github.com/hecate-framework/hecate-net.git",\n}\n\ndescription = {\n  license = "MIT",\n}\n\ndependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-core",\n}\n')
  write(root .. "/packages/hecate/hecate-scm-1.rockspec",
    'rockspec_format = "3.0"\npackage = "hecate"\nversion = "scm-1"\n\nsource = {\n  url = "git+https://github.com/hecate-framework/hecate.git",\n}\n\ndescription = {\n  license = "MIT",\n}\n\ndependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-net",\n}\n\nbuild = {\n  type = "builtin",\n  modules = {\n    ["hecate"] = "src/hecate/init.lua",\n  },\n}\n')
  write(root .. "/packages/unicode-data/hecate-unicode-data-scm-1.rockspec",
    'rockspec_format = "3.0"\npackage = "hecate-unicode-data"\nversion = "scm-1"\n\nsource = {\n  url = "git+https://github.com/hecate-framework/hecate-unicode-data.git",\n}\n\ndescription = {\n  license = "MIT",\n}\n\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n')
  write(root .. "/packages/unicode-data/src/hecate/unicode_data/init.lua", 'return { unicode_version = "18.0.0" }\n')
end

function T:test_publish_rocks_uploads_each_rock_after_its_dependencies_with_the_tag_of_its_mirror()
  rock_tree(self.root)
  local commands = {}
  local report = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs" },
    run = function(cmd) commands[#commands + 1] = cmd return "abc\trefs/tags/0.1.0-0", true end })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local uploads = {}
  for _, command in ipairs(commands) do
    -- util.quote uses single quotes on POSIX and double quotes on Windows
    local file = command:match("^luarocks upload ['\"]([^'\"]+)['\"]")
    if file then uploads[#uploads + 1] = file:match("[^/\\]+$") end
  end
  self:assert_equal("hecate-core-0.1.0-0.rockspec", uploads[1])
  self:assert_equal("hecate-unicode-data-18.0.0-0.rockspec", uploads[2], "versioned by the Unicode version (ADR 0032)")
  self:assert_equal("hecate-net-0.1.0-0.rockspec", uploads[3], "after hecate-core, which it depends on")
  self:assert_equal("hecate-0.1.0-0.rockspec", uploads[4], "the meta-rock comes last, built from the monorepo at the tag (OQ-157)")
  self:assert_equal(4, #uploads)
  self:assert_equal(0, #report.data.skipped)
  local meta = assert(io.open(self.root .. "/rockspecs/hecate-0.1.0-0.rockspec", "rb")):read("a")
  self:assert_true(meta:find('tag = "0.1.0-0"', 1, true) ~= nil and meta:find('"packages/hecate/src/hecate/init.lua"', 1, true) ~= nil, meta)
  local text = assert(io.open(self.root .. "/rockspecs/hecate-unicode-data-18.0.0-0.rockspec", "rb")):read("a")
  self:assert_true(text:find('tag = "v18.0.0"', 1, true) ~= nil, "the mirror of unicode-data is tagged v<Unicode version>")
  self:assert_true(assert(io.open(self.root .. "/rockspecs/hecate-core-0.1.0-0.rockspec", "rb")):read("a"):find('tag = "0.1.0-0"', 1, true) ~= nil)
  local checked = 0
  for _, command in ipairs(commands) do if command:find("git ls-remote", 1, true) then checked = checked + 1 end end
  self:assert_equal(4, checked, "every source (the mirrors and the monorepo) is asked for its tag first")
  self:assert_equal(nil, (table.concat(commands, "\n")):find("secret", 1, true))
end

function T:test_publish_rocks_skips_a_revision_that_the_server_already_has_and_stops_on_any_other_failure()
  -- The data rock `hecate-unicode-data` is versioned by Unicode (18.0.0-0), not by the framework: a release that does not change
  -- it finds its revision on luarocks.org, which refuses a second upload, and that is not a failure of the release.
  rock_tree(self.root)
  local uploads = {}
  local report = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs" },
    run = function(cmd)
      if cmd:find("git ls-remote", 1, true) then return "abc\trefs/tags/0.1.0-0", true end
      if cmd:find("upload_config.lua", 1, true) then return "", true end
      uploads[#uploads + 1] = cmd
      if cmd:find("hecate-unicode-data", 1, true) then return "Error: Revision 18.0.0-0 already exists on the server.", false end
      return "", true
    end })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(4, #uploads, "every rock is tried, the ones after the skipped one too")
  self:assert_equal(1, #report.data.skipped)
  self:assert_equal("hecate-unicode-data", report.data.skipped[1])
  self:assert_equal(3, #report.data.uploaded)
  local failing = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs" },
    run = function(cmd)
      if cmd:find("git ls-remote", 1, true) then return "abc\trefs/tags/0.1.0-0", true end
      if cmd:find("hecate-net", 1, true) then return "Error: API failure: /upload", false end
      return "", true
    end })
  self:assert_false(failing.ok)
  self:assert_true(failing.problems[1]:find("hecate-net", 1, true) ~= nil, failing.problems[1])
  -- A rock of the lockstep is new at every release: a revision that exists is an error for it.
  local lockstep = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs" },
    run = function(cmd)
      if cmd:find("git ls-remote", 1, true) then return "abc\trefs/tags/0.1.0-0", true end
      if cmd:find("hecate-net", 1, true) then return "Error: Revision 0.1.0-0 already exists on the server.", false end
      return "", true
    end })
  self:assert_false(lockstep.ok)
  self:assert_true(lockstep.problems[1]:find("hecate-net", 1, true) ~= nil, lockstep.problems[1])
end

function T:test_publish_rocks_stops_when_a_mirror_has_no_tag_yet_and_dry_run_uploads_nothing()
  rock_tree(self.root)
  local uploads = 0
  local missing = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs" },
    run = function(cmd) if cmd:find("luarocks upload", 1, true) then uploads = uploads + 1 end return "", true end })
  self:assert_false(missing.ok)
  self:assert_true(missing.problems[1]:find("tag", 1, true) ~= nil, missing.problems[1])
  self:assert_equal(0, uploads, "nothing is uploaded before every mirror has the tag")
  local dry = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs", "--dry-run" },
    run = function(cmd) if cmd:find("luarocks upload", 1, true) then uploads = uploads + 1 end return "abc\trefs/tags/0.1.0-0", true end })
  self:assert_true(dry.ok, table.concat(dry.problems, "\n"))
  self:assert_equal(0, uploads)
  self:assert_false(task.run({ root = self.root, args = { "publish-rocks" } }).ok, "the tag is required")
  self:assert_false(task.run({ root = self.root, args = { "publish-rocks", "--tag=v0.1.0-0" } }).ok, "no v")
end

function T:test_publish_rocks_can_upload_only_the_binary_rocks()
  rock_tree(self.root)
  write(self.root .. "/binary/hecate-net-0.1.0-0.linux-x86_64.rock", "rock")
  write(self.root .. "/binary/readme.txt", "x")
  local uploads, commands = {}, {}
  local report = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs", "--binary-rocks=binary", "--binary-only" },
    run = function(cmd)
      local file = cmd:match("^luarocks upload .*['\"]([^'\"]+)['\"]")  -- the last quoted word: the file
      if file then uploads[#uploads + 1] = file:match("[^/\\]+$") commands[#commands + 1] = cmd end
      return "abc\trefs/tags/0.1.0-0", true
    end })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(1, #uploads)
  self:assert_equal("hecate-net-0.1.0-0.linux-x86_64.rock", uploads[1])
  -- `luarocks upload <rockspec> <rock>`: the rock goes where a source rock goes; the rockspec exists already, hence --force
  self:assert_true(commands[1]:find("--force", 1, true) ~= nil and commands[1]:find("hecate-net-0.1.0-0.rockspec", 1, true) ~= nil, commands[1])
  local unknown = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs", "--binary-rocks=binary", "--binary-only" },
    run = function() return "abc\trefs/tags/0.1.0-0", true end })
  self:assert_true(unknown.ok)
  write(self.root .. "/binary/hecate-other-0.1.0-0.linux-x86_64.rock", "rock")
  local stranger = task.run({ root = self.root, args = { "publish-rocks", "--tag=0.1.0-0", "--out=rockspecs", "--binary-rocks=binary", "--binary-only" },
    run = function() return "abc\trefs/tags/0.1.0-0", true end })
  self:assert_false(stranger.ok, "a binary rock without a rockspec of this release is refused")
end

function T:test_packages_takes_the_tag_of_the_release()
  local pm = require("lib.package_manifests")
  local lines = {}
  for _, a in ipairs({ pm.archive_name("0.1.0-0", "darwin", "aarch64"), pm.archive_name("0.1.0-0", "darwin", "x86_64"),
    pm.archive_name("0.1.0-0", "linux", "aarch64"), pm.archive_name("0.1.0-0", "linux", "x86_64"),
    pm.archive_name("0.1.0-0", "windows", "x86_64", "zip") }) do
    lines[#lines + 1] = ("cd"):rep(32) .. "  " .. a
  end
  write(self.root .. "/dist/SHA256SUMS", table.concat(lines, "\n") .. "\n")
  local report = task.run({ root = self.root, args = { "packages", "dist", "--out=out", "--tag=0.1.0-0" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("0.1.0-0", report.data.version)
  self:assert_true(assert(io.open(self.root .. "/out/hecate.rb", "rb")):read("a"):find("0.1.0-0", 1, true) ~= nil)
end

local ROCK = 'package = "hecate-net"\nversion = "scm-1"\ndescription = {\n  license = "MIT",\n}\ndependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-core >= 0.1.0",\n}\n'

function T:test_sbom_lists_the_packages_and_their_dependencies()
  write(self.root .. "/packages/core/hecate-core-scm-1.rockspec", 'package = "hecate-core"\nversion = "scm-1"\ndescription = {\n  license = "MIT",\n}\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n')
  write(self.root .. "/packages/net/hecate-net-scm-1.rockspec", ROCK)
  local report = task.run({ root = self.root, args = { "sbom" }, today = "2026-12-01" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, report.data.packages)
  local f = assert(io.open(self.root .. "/" .. report.data.file, "rb"))
  local text = f:read("a")
  f:close()
  self:assert_true(text:find('"spdxVersion":"SPDX-2.3"', 1, true) ~= nil)
  self:assert_true(text:find('"versionInfo":"0.1.0"', 1, true) ~= nil)
  self:assert_true(text:find('"licenseDeclared":"MIT"', 1, true) ~= nil)
  self:assert_true(text:find('"relationshipType":"DEPENDS_ON"', 1, true) ~= nil)
  self:assert_true(text:find('"relatedSpdxElement":"SPDXRef-Package-hecate-core"', 1, true) ~= nil)
end

local LOCK = '# generated\nversion = 4\n\n[[package]]\nname = "autocfg"\nversion = "1.5.1"\nsource = "registry+https://github.com/rust-lang/crates.io-index"\nchecksum = "f2032f911046de80f0a198e0901378627c33f59ea0ac00e363d481118bd70a53"\n\n[[package]]\nname = "hecate_json"\nversion = "0.1.0"\ndependencies = [\n "autocfg",\n]\n'
local VENDORED = "# Vendored: yyjson\n\n- Upstream: <https://github.com/ibireme/yyjson>\n- Version: 0.10.0 (tag `0.10.0`)\n- License: MIT (see `LICENSE`)\n"

function T:test_sbom_lists_crates_and_vendored_libraries()
  write(self.root .. "/packages/json/hecate-json-scm-1.rockspec", 'package = "hecate-json"\nversion = "scm-1"\ndescription = {\n  license = "MIT",\n}\n')
  write(self.root .. "/packages/json/native/Cargo.lock", LOCK)
  write(self.root .. "/packages/json/csrc/vendor/VENDORED.md", VENDORED)
  local report = task.run({ root = self.root, args = { "sbom" }, today = "2026-12-01" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, report.data.externals)
  local f = assert(io.open(self.root .. "/" .. report.data.file, "rb"))
  local text = f:read("a")
  f:close()
  self:assert_true(text:find('"referenceLocator":"pkg:cargo/autocfg@1.5.1"', 1, true) ~= nil)
  self:assert_true(text:find("f2032f911046de80f0a198e0901378627c33f59ea0ac00e363d481118bd70a53", 1, true) ~= nil)
  self:assert_true(text:find('"name":"yyjson"', 1, true) ~= nil)
  self:assert_true(text:find('"relationshipType":"CONTAINS"', 1, true) ~= nil)
  self:assert_true(text:find('"name":"hecate_json"', 1, true) == nil, "path crates are not third-party")
end

function T:test_sbom_without_packages_fails()
  self:assert_false(task.run({ root = self.root, args = { "sbom" } }).ok)
end

function T:test_rocks_come_after_their_dependencies()
  write(self.root .. "/packages/net/hecate-net-scm-1.rockspec", ROCK)
  write(self.root .. "/packages/core/hecate-core-scm-1.rockspec", 'package = "hecate-core"\nversion = "scm-1"\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n')
  local report = task.run({ root = self.root, args = { "rocks", "--plan" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("hecate-core", report.data.order[1])
  self:assert_equal("hecate-net 0.1.0-1", report.data.rocks[2])
end

function T:test_rocks_refuse_a_dependency_cycle_and_an_empty_tree()
  self:assert_false(task.run({ root = self.root, args = { "rocks" } }).ok)
  local plan = require("lib.rock_plan")
  local order, problem = plan.order({ { name = "a", depends = { "b" } }, { name = "b", depends = { "a" } } })
  self:assert_nil(order)
  self:assert_true((problem or ""):find("a, b", 1, true) ~= nil)
end

function T:test_packages_writes_the_formula_and_manifests_from_the_checksums()
  local pm = require("lib.package_manifests")
  local lines = {}
  for _, a in ipairs({ pm.archive_name("0.1.0-1", "darwin", "aarch64"), pm.archive_name("0.1.0-1", "darwin", "x86_64"),
    pm.archive_name("0.1.0-1", "linux", "aarch64"), pm.archive_name("0.1.0-1", "linux", "x86_64"),
    pm.archive_name("0.1.0-1", "windows", "x86_64", "zip") }) do
    lines[#lines + 1] = ("cd"):rep(32) .. "  " .. a
  end
  write(self.root .. "/dist/SHA256SUMS", table.concat(lines, "\n") .. "\n")
  local report = task.run({ root = self.root, args = { "packages", "dist", "--out=out" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_true(assert(io.open(self.root .. "/out/hecate.rb", "rb")):read("a"):find("class Hecate", 1, true) ~= nil)
  self:assert_true(util.is_dir(self.root .. "/out/winget"))
end

function T:test_packages_without_checksums_fails()
  local report = task.run({ root = self.root, args = { "packages", "dist" } })
  self:assert_false(report.ok)
end

return require("hecate.core").finalise(T)
