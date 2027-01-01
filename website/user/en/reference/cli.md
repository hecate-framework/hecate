---
description: The commands of the hecate executable - what each one does, its options and its exit codes.
order: 5
---

# The `hecate` command

This page lists every command of the `hecate` executable, with its options. Read it when you know what you want to do
(create a project, add a rock, export the contract, package a release) and need the exact spelling of the command, or
when a script has to rely on an exit status. To learn the commands in the order you meet them, read
[The commands you use every day](../guide/start/create-and-run-a-project.md). To ship a project, read
[Deliver to a server](../guide/ship-it/deliver-to-a-server.md).

`hecate` is one executable that embeds Lua 5.5, LuaRocks and what the command line needs. It is the interpreter of a Lua
5.5 project: it runs the project's code in a child process with the project's modules on the path, so a machine needs no Lua
or LuaRocks of its own.

```mermaid
flowchart TD
    H["hecate"] --> P["Projects<br/>new, init, doctor,<br/>version, completion"]
    H --> D["Dependencies<br/>install, add, remove,<br/>outdated, update"]
    H --> R["Running and testing<br/>serve, run, test"]
    H --> C["Contract and docs<br/>contract, doc, generate meta"]
    H --> L["Delivery<br/>package, generate systemd,<br/>generate workflow"]
```

## Conventions

- `hecate <command> --help` prints the options of one command.
- Every command accepts `--json` for a machine-readable result.
- An exit status of `0` is success, `1` a failure of the command or of what it ran, and `2` a usage error.

## Projects

These commands create a project and check the machine it runs on.

- **`hecate new <name> [--template api|minimal] [--ci github]`** creates the directory `<name>` from a template and
  refuses one that exists.
  - `--ci github` also writes `.github/workflows/ci.yml` (see `hecate generate workflow`).
  - `api` (the default) is a health check and a resource with its schemas, route module and tests.
  - `minimal` is the health check alone.
  - Both write the manifest (with the `doc` layout), `main.lua`, `config/development.lua` and `config/test.lua`, the tests
    and a first documentation page.
- **`hecate init [--name <name>]`** adds the `minimal` template to the current directory, keeping every file that
  exists.
- **`hecate doctor`** checks the environment: Lua, LuaRocks, libuv, the native modules, a C compiler. In a project, it
  also compares the version of the executable with the `hecate.core` the project uses, and warns (without failing) when
  they differ: run `hecate install` or update the executable.
- **`hecate version`** prints the hecate, Lua, LuaRocks and libuv versions and the platform.
- **`hecate completion bash|zsh|fish|powershell`** prints the completion script of a shell.

## Dependencies

The dependencies of a project are rocks, listed in `hecate.project.lua` and locked in `hecate.lock` (commit it).
`rocks_servers` in the manifest lists extra LuaRocks servers, consulted before luarocks.org.
`database_file` names the file (relative to the project, not committed) that holds the connection URL of `hecate migrate`.

- **`hecate install [--frozen]`** installs the dependencies into `lua_modules` and writes `hecate.lock`.
  - With `--frozen` it installs exactly what the lock says. It fails when the manifest and the lock differ, or when an
    installed file differs from its recorded checksum.
    The check runs after LuaRocks has built the rocks (it builds while it downloads), so a rock that does not match the
    lock has already been built, and a build can run code: remove `lua_modules` and investigate the server.
  - Rocks with C code build with the headers of the embedded Lua, so no system Lua is needed.
- **`hecate add <rock>[@constraint] [--dev]`** adds a dependency to the manifest, installs it and updates the lock. The
  constraint defaults to `~> major.minor` of the installed version. `--dev` adds the rock to `development_dependencies`.
- **`hecate remove <rock>`** removes a dependency from the manifest and updates the lock.
- **`hecate outdated`** lists the rocks that have a newer version and whether the manifest's constraint allows it.
- **`hecate update [<rock>]`** takes the newest versions the constraints allow and rewrites the lock.

## Running and testing

- **`hecate serve [--watch] [--workers <n>] [--env <name>]`** runs `main.lua` in a child process.
  - `--watch` restarts it when a `.lua` file of `src`, `config` or `main.lua` changes.
  - `--workers` sets `HECATE_SERVER__WORKERS` (a number or `auto`).
  - `--env` sets `HECATE_ENV`, for example `development`. Without it the variable is left as it is, and then the
    environment is `production`.
  - Ctrl+C and `SIGTERM` stop the application gracefully.
- **`hecate run <script> [--env <name>] [-- <arguments>]`** runs a script of the project: a name from `scripts` in the
  manifest, or a `.lua` file inside the project. Arguments for it follow `--`.
- **`hecate test [<path>...] [options]`** runs the tests of the project (default `tests/`) with the project's
  dependencies on the module path. It does everything a continuous-integration job needs, with nothing else installed:

  | Option | Effect |
  | --- | --- |
  | `--filter <pattern>`, `--case <name>`, `--tag <tag>`, `--exclude-tag <tag>` | select the tests |
  | `--jobs <n>` | run the test files in that many worker processes at once (default: one process, in order) |
  | `--timeout <seconds>` | fail a test that runs longer |
  | `--leaks` | fail a test that leaves a libuv handle open |
  | `--reporter <name[:file]>` | `console`, `tap`, `junit` or `json`, repeatable; a reporter with a file writes it, at most one writes to the terminal |
  | `--announce <none\|suite\|test>` | name each file or test when it starts (plain output) |
  | `--module-path <directory>`, `--native-path <directory>` | put a directory of Lua or native modules on the module path, before those of the project (repeatable; `*` stands for any directory name) |
  | `--coverage <file>` | record line coverage and write the LCOV report to `<file>` |
  | `--coverage-include <pattern>`, `--coverage-exclude <pattern>` | record only the sources whose path matches the first pattern (default `/src/`), and leave out those that match the second |
  | `--coverage-source <directory>` | count the Lua files of a directory even when no test loads them |
  | `--min-coverage <n>` or `<pattern>=<n>` | fail when coverage, overall or of the files matching the pattern, is below `n` percent |

  Defaults for all of these live in the `test` section of the manifest (see below).

## Contract and documentation

`--output` always names where the command writes: a **file** for every command that writes one file (`contract export`,
`generate`, `package`) and a **directory** for `doc build`, which writes a whole site. `--help` shows which (`--output=<file>`
or `--output=<dir>`).

- **`hecate contract export [--output <file>] [--pretty]`** writes the OpenAPI 3.1 document of the application. The module
  named like the project must have `application(options)`; the manifest's `contract` section gives the title and version.
- **`hecate contract lint <file>`** lints an OpenAPI document. It exits with `1` on an error finding.
- **`hecate contract diff <old> <new>`** or **`hecate contract diff <ref>`** lists the changes between two documents, or
  between the `openapi.json` of a git ref and the application now. The ref is read with `git show`; `--file` names another
  file. It exits with `1` on a breaking change.
- **`hecate doc build [--audience <name>] [--output <dir>] [--yes]`** builds the documentation site of the project into
  `docs/dist`. When the project asks for a code reference, LuaLS runs the plugins its configuration declares, so the
  command asks first (`--yes` answers for CI). `--audience` is repeatable and takes `user` or `maintainer`; anything else
  exits with 2 before the build starts. With `--json` the result lists the `sites` that were built.
- **`hecate generate meta [--namespace <name>] [--output <file>] [--force]`** writes the LuaLS declaration file of the
  schemas of the contract, `meta/<module>.schemas.lua` by default. List `meta` in `workspace.library` of `.luarc.json`.
  `--force` overwrites an existing output file after printing the unified diff of the existing and the new content
  (`unchanged`, and no rewrite, when they are equal; with `--json` the diff is the `diff` field).

## Database migrations

The commands read the `migrations/` directory of the project (files named `<timestamp>_<name>.lua`) and run the runner of
`hecate.migration` in the interpreter of the project, so the project needs `hecate install` and the rock of its database
driver (`hecate-postgresql`, `hecate-mysql` or `hecate-sqlite`). The connection URL comes, in this order, from `--database=<url>`
(it overrides the rest, but an option shows in the process list), from the file named by `database_file` in
`hecate.project.lua` (a Lua file of the project that returns `{ url = "postgresql://user:secret@host/app" }`, not committed:
add it to `.gitignore`), and from the variable `HECATE_DATABASE_URL`.
The scheme picks the driver: `postgresql` (or `postgres`), `mysql` (or `mariadb`), `sqlite`. `--directory=<path>` names
another migrations directory.

- **`hecate migrate [--to=<id>]`** applies the pending migrations in order, none after `--to` when it is given. Any
  other word after `migrate` is refused (`unknown subcommand`).
- **`hecate migrate status`** lists every migration as `applied`, `pending`, `changed` (the file was edited after it was
  applied) or `missing` (applied, but its file is gone). It exits with `1` when one is `changed` or `missing`.
- **`hecate migrate rollback [--steps=<n>]`** undoes the latest applied migrations, one by default, newest first. It prints
  the target URL, password masked, before it runs, and says so when no migration is applied. A migration without `down`
  stops it before anything is undone. It asks for no confirmation.
- **`hecate migrate new [<name>]`** writes `migrations/<UTC timestamp>_<name>.lua` (`<UTC timestamp>.lua` when the name is left out) from a template with an empty `up` and `down`.
  The name uses lower case letters, digits and underscores. It needs no database.

The scheme of the URL is checked before anything runs (exit `2` when it is none of the four above; the URL is never
printed). When a migration fails, the command exits with `1` and says what was done and why it stopped, for example
`applied 1, 2; 3 failed: ...`, with a hint for the reasons the runner names: `checksum_mismatch` (write a new migration instead
of editing an applied one), `irreversible` (the migration named has no `down`) and `unknown_target` (see `hecate migrate
status`). A `cause` (a line of the
output, a key under `--json`) names the error the migration raised by its class and codes, or by its line in the file, never
by its message. Under `--json` the answer holds `ok: false`, `reason`, `message`, `id`, `name` and the identifiers `applied` (or
`rolled_back`). The password never appears in a message. When the driver rock is not a dependency of the project, the error says
to add `hecate-<driver>` to the dependencies of the manifest and run `hecate install`. The variable `HECATE_DATABASE_URL` is
read by the command line only: it is not the configuration key `database.url` of the application.

## Delivery

- **`hecate package [--output <file>]`** writes the release archive of the project and its `.sha256`: the manifest, the
  lock, `main.lua`, `src`, `config`, `lua_modules` and a `RELEASE` file. Run `hecate install --frozen` first, on the
  platform of the server. Files of `config` and `src` whose name looks like a secret (`.env`, `*.pem`, `*.key`, `credentials*`...)
  and symbolic links stay out of the archive; `lua_modules` goes whole, as the lock verified it. See [Deliver to a server](../guide/ship-it/deliver-to-a-server.md).
- **`hecate generate systemd [--user <name>] [--workers <n>] [--working-directory <dir>] [--environment-file <file>] [--executable <path>] [--output <file>] [--force]`**
  prints, or writes, the systemd unit that runs `hecate serve`: it stops on `SIGTERM` and reloads on `SIGHUP`.
  - `--working-directory` and `--environment-file` are paths on the server (absolute); a value with a line break is
    refused.
  - `--force` overwrites an existing output file after printing the unified diff of the existing and the new content
    (`unchanged`, and no rewrite, when they are equal; with `--json` the diff is the `diff` field).
- **`hecate generate compose [dev|prod] [--output <file>] [--force]`** writes the Docker Compose example of the
  documentation, `dev` by default, into `docker-compose.yml`, and nothing more: it is not tailored to the project. `dev`
  runs the application in the build image (the tag is the version of Hecate) with the project mounted and a Swagger UI
  viewer; `prod` runs an image that you build `FROM hecateframework/runtime`. It keeps an existing file unless `--force`, which
  prints the unified diff first (`unchanged`, nothing rewritten, when equal). See
  [Run with Docker Compose](../guide/ship-it/run-with-docker-compose.md).
- **`hecate generate workflow <ci|contract|docs-pages|release> [--provider github] [--doc] [--output <file>] [--force]`** writes a
  workflow of the project, `.github/workflows/<kind>.yml` by default (`docs.yml` for `docs-pages`). It keeps an existing
  file unless `--force`, which prints the unified diff of the existing and the new file, then overwrites (identical
  content: `unchanged`, nothing rewritten; with `--json` the diff is the `diff` field). The four kinds:
  - `ci` runs on every push and pull request, on Linux, macOS and Windows: checkout, the setup action of hecate
    (`hecate-framework/hecate-actions/setup`, `version` in the form `X.Y.Z-R`, for example `0.4.0-1`, or `0.4.2rc1-1` for
    a pre-release), `hecate install --frozen`, `hecate test`, then `hecate contract export` and `hecate contract lint`
    when the manifest has a `contract` section, and `hecate doc build --yes` with `--doc`.
  - `contract` (needs a `contract` section) runs on pull requests with the whole history and runs
    `hecate contract diff origin/<base branch>`, which fails on a breaking change: `openapi.json` must be committed on the
    base branch.
  - `docs-pages` runs on a push to the default branch, builds the documentation with `hecate doc build --yes` and
    publishes `docs/dist` to GitHub Pages. Set the source of Pages to "GitHub Actions"; the site has relative links, so
    it needs no base path.

  - `release` runs when a tag is pushed: on Linux, macOS and Windows it runs `hecate install --frozen`, `hecate test` and
    `hecate package`, then a last job creates a **draft** GitHub Release holding every archive and its `.sha256`, which you
    review and publish. It is a draft: complete it for your own delivery.

  See [Deliver to a server](../guide/ship-it/deliver-to-a-server.md).

## The manifest

`hecate.project.lua` is a Lua file that returns a table, read with no globals. Its keys are:

- `name`, `version`, `description`, `license` and `lua`;
- `dependencies` and `development_dependencies`;
- `scripts` and `rocks_servers`;
- `contract`, with `title`, `version` and `servers`;
- `test`, the defaults of `hecate test`: `paths`, `module_path` and `native_path` (extra directories of Lua and of native modules; a `*` stands for any directory name,
  `packages/*/src`), `jobs`, `timeout`, `leaks`, `reporters`, `announce`, `stages` (a list of `{ match, jobs }`: files whose
  path matches run together, `jobs` at a time; files no stage describes run last, one at a time; a `collection` on a test case keeps its files apart from each other, see [Test an application](../guide/start/test-an-application.md)) and `coverage`
  (`lcov`, `include`, `exclude`, `sources`, `minimum`, a list of `{ percent, pattern }`); flags override them;
- `doc`, with `guides_dir`, `output_dir`, `sources_dir`, `package_name` and `site_configuration_path`.

See [The commands you use every day](../guide/start/create-and-run-a-project.md) for a tour.

## Going further

- [Create your first project](../guide/start/your-first-project.md): what `hecate new` writes and why, file by file.
- [Anatomy of a project](../guide/start/anatomy-of-a-project.md): what each file of the manifest layout is for.
- [Serve and export the contract](../guide/make-it-serious/serve-and-export-the-contract.md): what `hecate contract`
  gives you and how to keep it from breaking.
- [Multi-process deployment](../guide/ship-it/multi-process-deployment.md): what `--workers` does at run time.
