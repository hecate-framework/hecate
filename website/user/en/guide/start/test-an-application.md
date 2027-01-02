---
description: Test an application with hecate.test, write test cases, boot the application with fakes, send requests without a socket, see which routes a test never reached, and check properties over generated values.
order: 6
---

# Test an application

*How do I check that my application does what I declared, without starting a server by hand?*

The bookshelf project already has tests: [Create your first project](your-first-project.md) wrote `tests/books_test.lua`.
This guide explains what those tests are made of and everything else `hecate.test` can do. The package is **alpha**:
the parts listed at the end are not available yet.

```mermaid
flowchart TD
    F["tests/books_test.lua"] --> R["hecate test<br/>runs each test"]
    R --> B["test.boot<br/>boots the application"]
    B --> C["client<br/>sends requests<br/>(no socket)"]
    C --> A["assertions<br/>on the response"]
```

A test boots the real application, sends it requests through a client that opens no socket, and asserts on the
responses. It exercises the same code path as a request that comes from the network.

`hecate.test` runs each test in a reactor of its own, so a test can suspend, fork and wait like production code. A
test that leaves coroutines running fails, and they are cancelled, so one test never disturbs the next.

## Write a test case

A test case is a class created with `test.Case`. Each method whose name starts with `test_` is a test. The lifecycle
methods `set_up` and `tear_down` run around each test, `set_up_case` and `tear_down_case` around the whole case. Assertions
are methods of the case: `assert_equal` compares tables structurally and lists each difference by path, and
`assert_error` checks the class and the code of a raised error.

<!-- example: packages/test/examples/hecate.test.Runner.lua -->
```lua
-- Declare a test case, run it and read the summary. A test file does the
-- same without the last lines: it declares the case and returns it, and a
-- runner (or `test.run_parallel`) loads the file.
local core = require("hecate.core")
local test = require("hecate.test")

local GreetingTest = test.Case("GreetingTest")

function GreetingTest:test_a_greeting_is_polite()
  self:assert_match("^Hello", "Hello, Ada")
end

function GreetingTest:test_tables_are_compared_by_structure()
  self:assert_equal({ name = "Ada", tags = { "a" } }, { name = "Ada", tags = { "a" } })
end

core.finalise(GreetingTest)

local summary = test.Runner():run({ GreetingTest })
print(summary.total, summary.passed, summary.exit_code)
-- Prints: 2	2	0
```

A test file returns the finalised case instead of running it. `test.discover(directory)` finds the `*_test.lua` files under a directory,
`test.load(path)` loads one, and `test.Runner` runs the cases and sends events to a reporter: the console reporter
draws one line per suite, and `TapReporter`, `JUnitReporter` and `JsonLinesReporter` write the formats their names
give. Every reporter takes an options table whose `write` function receives the output (by default, standard
output). `discover` raises an error for a directory it cannot read, so a mistyped path is never a green run, and a
run without tests has `summary.empty = true`. A run summary carries `exit_code`, 0 when every test passed.

Tests can be targeted. The runner options `filter` (a Lua pattern on the full test name), `cases` (case names), `tags`
and `exclude_tags` select tests, and `test.parse_arguments(args)` turns the arguments of a command line
(`--filter`, `--case`, `--tag`, `--exclude-tag` and paths) into those options. A case declares tags with `tags`, and a
single test with `test_tags`.

## Boot the application

`test.boot(options, overrides)` boots a `hecate.kernel` application and returns a client, the application and a route
coverage. The `options` are those of `kernel.Application`. Each override replaces a service **after** every module has
bound its own, so a fake takes the place of the real service whoever bound it. An override is
`{ key = key, value = object }` for an existing object, or `{ key = key, definition = class_or_factory, options = {...} }`
for a class or a factory. A key that is not bound raises
`hecate.container.MissingBindingError`.

The client sends requests to the application without a socket, through the code path of the server. `get`, `post`,
`put`, `patch`, `delete`, `head` and `request` return the response and, when the action raised, the failure the server
would have logged. The `json` option encodes a value and sets the content type.

<!-- example: packages/test/examples/hecate.test.boot.lua -->
```lua
-- Boot an application for a test: replace a service by a fake, send requests
-- without a socket, and see which routes the test never reached.
local reactor = require("hecate.reactor")
local kernel = require("hecate.kernel")
local test = require("hecate.test")

local routes = kernel.routes("greetings")
routes:get("/greeting", {
  name = "show_greeting",
  action = function(request)
    return { text = request.services:resolve("greeter") }
  end,
})
routes:delete("/greeting", {
  name = "delete_greeting",
  action = function() return { deleted = true } end,
})

local options = {
  routes = { routes },
  modules = { {
    name = "greetings",
    services = function(c)
      c:bind("greeter", function() return "hello" end,
        { lifetime = "singleton" })
    end,
  } },
}

reactor.run(function()
  -- The override is applied after every module has bound its services.
  local client, _, coverage = test.boot(options, {
    { key = "greeter", value = "fake" },
  })
  local response = client:get("/greeting")
  print(response.status, response:read_content())
  -- Prints: 200	{"text":"fake"}
  print(client:get("/nowhere").status)
  -- Prints: 404
  print(coverage:report())
  -- Prints: 1 of 2 routes exercised
  -- not exercised: delete_greeting
end)
```

Responses are validated against the schemas the routes declare, so a response that breaks the contract answers `500`
in the test. Pass `validate_responses = false` in the options to turn it off. The coverage lists the named routes
that a request matched, `exercised()` and `missed()`, and `report()` prints both (the router of the application
matches, before any filter runs). A `404`, a `405` and an automatic
`OPTIONS` answer exercise no route.

## Check properties

An example-based test checks the values you thought of. A property is checked over values generated from a schema, so
it covers the ones you did not. `test.generate(schema, seed)` returns one valid value, and `test.Generator` gives a
reproducible sequence with `next()`. The seed defaults to 1 everywhere, and the same seed gives the same values on
every platform. `check_property` runs `runs` values (100 by default) of a property, which fails by returning `false` or by raising, and shrinks the first counterexample: integers move toward
zero, strings and arrays get shorter, objects lose properties, and a candidate is kept only if the schema still accepts
it. `Case:assert_property` does the same inside a test and names the seed and the counterexample in the failure.

<!-- example: packages/test/examples/hecate.test.check_property.lua -->
```lua
-- Check a property over values generated from a schema. A failing property
-- is shrunk to a small counterexample that still conforms to the schema.
local schema = require("hecate.schema")
local test = require("hecate.test")

local age = schema.integer({ minimum = 0, maximum = 120 })

-- A property fails by returning false (or by raising).
local ok = test.check_property(age, function(n) return n >= 0 end)
print(ok.ok, ok.runs)
-- Prints: true	100

-- The seed makes the run reproducible; the counterexample is the smallest
-- failing value the shrinking reached.
local result = test.check_property(age, function(n) return n < 18 end,
  { seed = 7 })
print(result.ok, result.counterexample)
-- Prints: false	18

-- Values that break the schema in exactly one place, with the violation.
local value, expected = test.generate_invalid(age, 1)
print(age:validate(value), expected.code)
-- Prints: false	minimum
```

`generate_invalid` is the other direction. It breaks a valid value in exactly one place and returns the violation that
validation reports, with its JSON Pointer `path` and its `code`, which makes it the way to test that a route refuses
what it must refuse.

## Run files in parallel

`test.run_parallel(paths, options)` runs each test file in a worker process of its own, with its own reactor, and
returns the same summary as `Runner:run`. It suspends, so call it inside `reactor.run`. The option `jobs` is the
number of workers running at once (default 2), the runner options `filter`, `cases`, `tags`, `exclude_tags` and `clock` reach every worker as they are, `reporter`
receives the events, and `lua` names the interpreter that runs a worker
(default: the one that started the script).

The primary, the process that calls `run_parallel`, first asks the worker of each file for its plan, so `run_started`
announces the total of the whole run. It then runs the files `jobs` at a time. The events of the first unfinished file
reach the reporter as they happen, and those of later files wait for their turn, so the stream has the shape of a
sequential run and a console shows progress while the files run. A worker that cannot start, dies or sends something
unreadable becomes an errored suite; it never stops the run.

<!-- example: packages/test/examples/hecate.test.run_parallel.lua -->
```lua
-- Run test files in worker processes. The events reach the reporter live and
-- in the order of the files. The test file is written here so that the
-- example stands alone; yours are the `*_test.lua` files of a directory
-- (`test.discover`).
local reactor = require("hecate.reactor")
local test = require("hecate.test")

local directory = os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp"
local path = directory .. "/hecate_example_greeting_test.lua"
local file = assert(io.open(path, "w"))
file:write([[
local test = require("hecate.test")
local GreetingTest = test.Case("GreetingTest")
function GreetingTest:test_a_greeting() self:assert_match("^Hello", "Hello, Ada") end
return require("hecate.core").finalise(GreetingTest)
]])
file:close()

reactor.run(function()
  local summary = test.run_parallel({ path }, { jobs = 2 })
  print(summary.total, summary.passed, summary.exit_code)
  -- Prints: 1	1	0
end)
os.remove(path)
```

Two limits: each file is loaded twice, once to plan and once to run, and what a test prints to its standard output is
dropped (its standard error reaches that of the primary). Tests that use a fixed port or a shared database must not run
at the same time: the next section says how to keep them apart.

## Keep some tests from running together

`hecate test --jobs 4` runs four test files at once. That is safe for tests that touch nothing shared, and wrong for a test
that listens on a fixed port, writes a fixed file or uses the one database of the project. There are two ways to say so.
Use the first one by default, and the second when the rule is about directories, not about tests.

**A collection, on the test case (the first choice).** Give the case the name of what it shares:

```lua
local DatabaseTest = test.Case("DatabaseTest")
DatabaseTest.collection = "database"
```

Files whose cases are in the same collection never run at the same time as one another, whatever `--jobs` says. Files of
another collection, and files with no collection, run alongside them as usual. The rule lives next to the test that needs
it, so a new test file that uses the database only has to repeat that one line, and nobody has to remember a list. This is
the same idea as an xUnit collection.

**Stages, in the project file (for a whole directory).** Stages say which files run together and which run one at a time
afterwards, by the path of the file. Put them in the `test` section of `hecate.project.lua`:

```lua
return {
  name = "shop",
  test = {
    jobs = 4,
    stages = {
      -- these files run four at a time
      { match = { "/tests/unit/" }, jobs = 4 },
      -- then these, one at a time
      { match = "/tests/integration/", jobs = 1 },
    },
  },
}
```

A file belongs to the first stage whose `match` (a Lua pattern, or a list of them, on the path of the file) fits it. A
stage without `match` must come last and takes the rest. A stage ends before the next one starts, and a file that no stage
takes runs last, alone, which is the safe choice for a file nobody described. Collections still apply inside a stage.

| You want to say... | Use |
| --- | --- |
| "this test needs the database, or port 8080" | a `collection` on its case |
| "everything under `tests/integration` runs one at a time" | a stage with `jobs = 1` |
| "only a few files may run together, the others alone" | stages, with `jobs` set for the first |

Without `--jobs` and without stages, the files run one after the other in one process, and neither applies.

## Measure line coverage

`test.LineCoverage` records which lines of your sources run. Pass one to the runner, or to `run_parallel`, whose
workers send their lines back, then read the figures.

<!-- example: packages/test/examples/hecate.test.LineCoverage.lua -->
```lua
-- Record which lines of the sources run while a runner works, then read the
-- figures and the LCOV report. `include` is a Lua pattern on the path of a
-- source; this example records itself.
local core = require("hecate.core")
local test = require("hecate.test")

local function double(n)
  return n * 2
end

local DoubleTest = test.Case("DoubleTest")
function DoubleTest:test_double() self:assert_equal(4, double(2)) end
core.finalise(DoubleTest)

local coverage = test.LineCoverage({ include = "hecate.test.LineCoverage" })
local summary = test.Runner({ coverage = coverage }):run({ DoubleTest })
print(summary.ok, coverage:report().percent > 0)
-- Prints: true	true
print(coverage:lcov():find("^SF:") ~= nil)
-- Prints: true
```

`include` is a Lua pattern (or a predicate) matched against the path of each source, with `/` separators; `exclude`
removes sources again. On Windows both ignore case (the option `case_insensitive` sets it). Only lines that hold code count, so comments and lines made of block delimiters do not. A
region between the comments `-- coverage: off` and `-- coverage: on` is left out: use it for code that runs in another
Lua state, such as a pool thread, which the line hook cannot see. The report is plain LCOV, which `genhtml` and most
coverage services read. Recording slows the run, so turn it on for a coverage run only.

## Stop a test that hangs

A test that waits for something that never happens would hold the run for ever. The runner option `timeout` gives each
test a number of seconds on the reactor clock, `set_up` and `tear_down` included: a test that goes over fails with the
message `the test exceeded the timeout of 30 s`, and the others still run. The limit can only interrupt a test when it
suspends (a sleep, a read, a wait on a future): a test that loops without suspending cannot be stopped from inside the
process, so a command line run (`hecate.test.main`) also reads `HECATE_TEST_TIMEOUT`, and a continuous-integration job
keeps its own time limit.

The option `leaks = true` checks what a test leaves behind: besides the coroutines that the runner always checks, a test
that ends with more libuv handles open than it started with (a timer, a socket, a process that nobody closed) fails with
`leaked 1 libuv handle(s)`. A case whose tests start a reactor themselves, or run a `test.Runner`, sets
`synchronous = true`: its tests then run outside any reactor, because a reactor cannot start inside another.

## Limits

- A `pattern` is generated from the subset that `hecate.schema` accepts, in ASCII only. A string schema that also has
  a `format`, or whose `min_length` and `max_length` no string of the pattern fits, raises `ArgumentError`.
- Integers shrink toward zero, one step at a time near a far bound.
- A failure message shows the values that were compared, and a counterexample is printed whole: do not give a test real
  secrets.
- Coverage counts lines, not branches, and it sees only code running in the Lua state of the test.

## Going further

- [Use SQL](../handle-real-traffic/use-sql.md): a database transaction per test, rolled back after it
  (`sql.fixture.transactional`).
- [Everyday commands](create-and-run-a-project.md): `hecate test --filter`, `--jobs` and the rest of the daily loop.
- [Validate input with schemas](../make-it-serious/validate-with-schemas.md): what to test next, the refusals of an
  API, with the `422` answers that the schemas produce.
- [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md): test the errors of
  your domain, with the status and the type a client reads.
- [Build an application with feature modules](../make-it-serious/build-an-application.md): the fakes of `test.boot`
  matter more once an application has services.
