---
title: Everyday commands
description: The commands you use every day on a hecate project - test, serve with a watcher, export and compare the contract, build the documentation and keep the dependencies up to date.
order: 5
---

# The commands you use every day

*Which `hecate` commands do I type while I work on a project, and what does each one do?*

You already ran `hecate new`, `install`, `test`, `serve` and `contract export` in [Create your first project](your-first-project.md).
This page is the rest of the toolbox, with the options you will want, grouped by the moment you use them. Every
command prints its own options with `hecate <command> --help`, and the whole list is in the
[reference of the command](../../reference/cli.md). A command exits with `0` on success, `1` when it or what it ran
failed, and `2` when you used it wrongly.

```mermaid
flowchart TD
    W["write code"] --> T["hecate test"]
    T --> S["hecate serve --watch"]
    S --> K["hecate contract diff"]
    K --> C["commit"]
    C --> W
```

The loop of a working day: you write, you test, you run it and look at it, you check that no client is broken, you
commit. The sections below follow that loop.

## While you write: test and serve

```sh
hecate test
hecate test --filter "unknown_book"
hecate test --jobs 4
```

`hecate test` runs the files of `tests/`. `--filter` keeps the tests whose full name matches a Lua pattern, which is
handy while you fix one test. `--jobs 4` runs the test files in four worker processes at once, which pays off when
the suite grows. Two more options select tests by case (`--case`) or by tag (`--tag`, `--exclude-tag`). The command
exits with `1` if a test fails, so it can gate a commit or a CI job.

```sh
hecate serve --env development --watch
```

`hecate serve` runs `main.lua`. `--watch` restarts the application when a `.lua` file of `src/`, `config/` or `main.lua`
changes, so you save and call again. `--env development` chooses the environment, hence which `config/` file is read.
The default is `production`, which starts one worker process per core minus one; `--workers 2` chooses the number.
The port comes from the variable `PORT` (8080 by default), for example `PORT=9000 hecate serve --env development`.
Ctrl+C stops the application gracefully: it finishes the requests in progress first.

> [!NOTE] See more: environments and workers
> Several workers are several processes of the same application, sharing one port, so that a busy server uses all its
> cores. [Configure an application](../make-it-serious/configure-an-application.md) explains the environments, and
> [Multi-process deployment](../ship-it/multi-process-deployment.md) explains how the workers share the connections.

## Before you commit: the contract

```sh
hecate contract export --output openapi.json
hecate contract lint openapi.json
hecate contract diff main
```

`export` writes the OpenAPI 3.1 [contract](../make-it-serious/serve-and-export-the-contract.md) of the application: the
manifest's `contract` section gives its title and version. `lint` checks the document against the rules of a good
contract and exits with `1` when it finds an error. `diff main` compares the `openapi.json` committed on the git ref
`main` with the application as it is now, lists what changed, and exits with `1` when the change would break an
existing client: a removed route, a new required property in a request, a stricter bound. Run it before you open a pull request.

```sh
hecate generate meta
```

`generate meta` writes `meta/bookshelf.schemas.lua`, a declaration file that lets your editor know the types of the
schemas of the contract. List the folder `meta` in `workspace.library` of the `.luarc.json` of your editor.

## When you document: the site

```sh
hecate doc build --yes
```

The site goes to `docs/dist`: one folder of static files, built from the Markdown pages of `docs/` and the reference of
the code of `src/`. The files need no server: open `docs/dist/maintainer/index.html` from the file system, or publish
the folder on any static host. The code reference runs LuaLS, which runs the plugins that its configuration declares:
build only a project you trust, and answer the question (or pass `--yes`) knowingly.

## When a library changes: dependencies

```sh
hecate install
hecate add plc@"~> 0.5"
hecate outdated
hecate update
```

`install` puts the libraries of the manifest in `lua_modules/` and writes `hecate.lock`. Commit the lock, and use
`hecate install --frozen` in CI and on servers: it installs exactly what the lock says, and fails when the manifest and
the lock disagree or when an installed file does not match its recorded checksum. `add` and `remove` edit the manifest
and the lock; `outdated` lists the libraries that have a newer version and whether your constraints allow it; `update`
takes the newest versions they allow.

## When something looks wrong

```sh
hecate version
hecate doctor
```

`version` prints the versions of hecate, Lua, LuaRocks and libuv and the platform. `doctor` checks the environment: Lua,
LuaRocks, libuv, the native modules and a C compiler. Inside a project it also compares the version of the executable
with the `hecate.core` that the project uses, and warns when they differ: run `hecate install`, or update the
executable.

## Going further

- [Test an application](test-an-application.md): the next step of the loop, writing tests that boot the application and
  call it.
- [Validate input with schemas](../make-it-serious/validate-with-schemas.md): the first thing a real application needs
  beyond the generated project.
- [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md): serve the OpenAPI document from
  the application itself, and the rules of the lint.
- [Deliver to a server](../ship-it/deliver-to-a-server.md): `hecate package`, the systemd unit and the CI workflows,
  when you are ready to put the project on a machine.
