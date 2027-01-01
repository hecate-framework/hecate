# Testing (`hecate.test`)

Status: implemented in `packages/test` (Phase 3; the package is alpha; the database fixtures are in
`hecate.sql.fixture`); decision in
[ADR 0008](../adr/0008-own-test-framework.md) (Accepted).

## Goals

1. One idiom for testing the framework itself and applications built with it.
2. Tests run **inside the reactor**: code under test suspends transparently.
3. Contracts are verified automatically: every response produced in tests is checked
   against the route's declared schemas.
4. Fast feedback: unit tests of a package run in under a second.

## Vocabulary (xUnit)

*test case* (class whose `test_*` methods are tests), *test suite* (the cases of one test file: the unit of
reporting), *fixture* (set-up state; in `test.boot`, the container overrides of a booted application), *fake* (a
working substitute of a service bound over the real one), *assertion*, *lifecycle methods* (`set_up`, `tear_down`,
`set_up_case`, `tear_down_case`), *runner*, *reporter*; and, for property-based testing, *property*, *generator*, *seed*,
*counterexample* and *shrinking*. The glossary has one row for each (`docs/glossary.md`, "Testing").

## Surface (illustrative)

```lua
local test = require "hecate.test"

local RouterTest = test.Case("RouterTest")

function RouterTest:set_up()      self.router = Router() end
function RouterTest:tear_down()   end

function RouterTest:test_static_path_wins_over_parameter()
  self.router:add("GET", "/users/me", "me")
  self.router:add("GET", "/users/{id}", "show")
  self:assert_equal("me", self.router:match("GET", "/users/me").route.action)
end

return RouterTest
```

## Features

| Feature | Description |
|---|---|
| Discovery | `tests/**/*_test.lua`, each file returning one test case (a file that returns several cases is not supported; a directory that cannot be read is an error) |
| Lifecycle | `set_up`/`tear_down` per test, `set_up_case`/`tear_down_case` per case |
| Scope | each test runs in its own reactor scope; leaked coroutines fail the test |
| Assertions | equality (deep, with diff), errors (class + code), approximate numbers, pattern, table shape, properties (`assert_property`); the conformance of responses to their schemas is checked by `test.boot`, not by an assertion |
| Parametrisation | `Case.test_parameters`: one test per entry, named `Case.test_x[label]` (a `test.parametrise` function was not built: the data stays next to the method) |
| Property-based testing | generators derived from `hecate.schema` types (`test.generate`, `test.Generator`, `test.generate_invalid`, patterns included); properties with shrinking (`test.check_property`, `Case:assert_property`; QuickCheck, Claessen & Hughes 2000) |
| HTTP client | in-process client hitting the kernel without sockets (`test.Client`); a real-socket mode is not built: `Application:serve` with `hecate.http.Client` does it |
| Contract conformance | in test mode, every response is validated against its declared schema; a report lists routes never exercised |
| Fixtures | container overrides (`test.boot`); database fixtures with transactional rollback per test, delivered by the `sql` item |
| Synchronous cases | the case field `synchronous = true` runs the tests of the case outside a reactor (for tests of the runner, reporters and reactor, which start reactors themselves) |
| Fakes | fake clock for `reactor` (the runner option and case field `clock`, `"virtual"`: virtual time for deadlines and sleeps) |
| Reporters | console, TAP 14, JUnit XML, JSON |
| Coverage | line coverage via debug hooks (`test.LineCoverage`); `hecate test --coverage <file>` writes the LCOV report, `--coverage-include`, `--coverage-exclude` and `--coverage-source` choose the sources (the ones no test loads count as not covered), `--min-coverage [pattern=]percent` fails the run below a minimum (`LineCoverage.parse_threshold` raises `ArgumentError` with `context.reason` for a text that is no threshold); workers record from the start of their process and the primary merges their lines; run nightly with minimums of 90 % for `core`, `reactor`, `router` and `schema` |
| Leak detection | a test that leaves libuv handles open fails (`hecate test --leaks`, `HECATE_TEST_LEAKS`, runner option `leaks`; nightly) |
| Targeting | by file, case, test name pattern, tag and excluded tag (`slow`, `integration`, `database:postgresql`; `--tag`, `--exclude-tag`, the second wins) |
| Options | one parser reads the command line and the environment (`hecate.test.run_options`, class `RunOptions`; `HECATE_TEST_JOBS`, `HECATE_TEST_TIMEOUT` and `HECATE_TEST_LEAKS` give defaults that a flag overrides); a project sets the same defaults in the `test` section of `hecate.project.lua` (`cli-and-packaging.md`); an invalid value raises `ArgumentError` naming the option |
| Collections | the case field `collection = "<name>"`: the files whose cases share a collection never run at the same time in the workers of `run_parallel`, whatever the jobs and the stages (the xUnit collection; the permit of a collection is taken before the one of the stage); stages in the project file cover whole directories |
| Parallelism | multiple worker processes, each with its own reactor; one process per test file; a planning pass gives the total first, then the events stream over a message pipe and are replayed live in path order (`test.run_parallel`) |

## Framework test policy

- Every package: unit tests (no I/O), integration tests when it performs I/O.
- Drivers: integration matrix against real servers (service containers).
- Parsers and codecs: fuzzing (C) and property tests (Lua).
- Suspension documentation check: functions annotated `---@async` are the ones observed
  to yield. `packages/reactor/tests/unit/suspension_test.lua` instruments `coroutine.yield`, runs each
  public function of `hecate.reactor` on a path where it has to wait, and compares with the tag read from
  the source; an untested tagged function must be in its justified allowlist.
- Cross-platform: the whole suite runs on Linux, macOS and Windows.

## Console output and IDE integration

The runner reports a run as a stream of events (`run_started`, `suite_started`, `test_started`,
`test_finished`, `suite_finished`, `run_finished`) delivered as they happen to a reporter
(`Reporter:handle`); reporters never read the results after the fact. A *suite* is a test script (the
file a case is loaded from; a case declared in code is a suite of its own name).

The console reporter writes one line per suite, `PASS`, `FAIL` or `TEST` (in progress) with the number
of assertions, failed and errored tests, and a loading bar with one cell per test. The bar is capped
(40 cells) and by the terminal width; beyond that, cells are scaled and a cell is red when any test it stands
for failed or errored. On a terminal the line is redrawn in place; elsewhere each suite line is written
once, completed, with no cursor control. Colour honours `NO_COLOR`, `FORCE_COLOR` and terminal detection
or an explicit option; escape sequences are confined to one module. Details of failures and errors are
printed after the last suite.

For IDE embedding, the JSON-lines reporter writes the same events as one JSON object per line (documented
schema, flushed per line, no colour, no cursor control); an adapter reads it. The JUnit XML
reporter reports on the same events. The TAP reporter announces its plan first and reports on the same events. Reporters write only
through their `write` function, so standard output carries nothing but the reporter's output, and the exit
status is `Summary.exit_code`.

## Self-hosting

A framework that tests itself can hide its own defects: a bug in the runner can make the tests of the runner pass. The
repository therefore runs its whole suite twice. The task `test` runs it under the current checkout of `hecate.test`. The
task `test-pinned` runs the tests of every package but `test` under a pinned earlier build of the framework, recorded in
`tools/pinned-hecate-test` (the commit of the tag of a released version, `0.1.0rc4-0` today; it is bumped on purpose, never
by a tool). A disagreement between the two runs is a finding: either the current framework changed the verdict of a test
(a regression, or a fix to confirm), or a test depends on a behaviour of the current framework. The tests of `packages/test`
run only under the current checkout, because they are about its sources. The CI job runs `test-pinned` on Linux, after
`test`.

## The repository runs its tests with `hecate test`

The bootstrap harness (`tools/harness/`, ADR 0008) is deleted. The CI runs `lua packages/cli/bin/hecate.lua test <directories>`
(the command of a project, started from the sources of the checkout) with the project file at the root, `hecate.project.lua`:
the module path of every package, the stages (the pure tests run four files at a time, the integration tests and the examples
one at a time afterwards) and the timeout. Nothing of the test execution is a task of `tools/`: the task `test` only maps
package names to the arguments of that command, and the nightly runs use `--leaks` and `--coverage` of the same command.
The one exception is `test-pinned`, which runs each file through the entry point of an earlier build of `hecate.test`, which
cannot be driven by the command of the current checkout.

A test of the repository may run inside a reactor only if it does not start one: a case that runs a reactor, a runner or a
discovery itself sets `synchronous = true`, and its tests run outside any reactor.
