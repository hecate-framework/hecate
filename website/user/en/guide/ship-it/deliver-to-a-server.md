---
description: Put the bookshelf on a Linux server without a container - build a release archive in CI, run it as a systemd service, switch versions with a symbolic link, roll back, and put a reverse proxy in front for TLS.
order: 2
---

# Deliver to a server

*My application works on my machine. How do I put it on a Linux server, keep it running, and replace it with the next
version?*

This page takes the bookshelf from your repository to a Linux server that you reach with SSH, without a container. If you
prefer containers, [Run an application with Docker Compose](run-with-docker-compose.md) is the same story with images.
The server needs the `hecate` executable and nothing else: no Lua, no LuaRocks, no compiler.

The picture first. A **release** is one version of your application, built once and copied as a whole.

```mermaid
flowchart TD
    G["your repository"] --> CI["CI<br/>install, test, package"]
    CI --> A["bookshelf-0.1.0-linux-x86_64.tar.gz"]
    A --> R["server<br/>/srv/bookshelf/releases/0.1.0"]
    L["current<br/>(a symbolic link)"] --> R
    SD["systemd<br/>keeps it running"] --> L
    P["reverse proxy<br/>public port, TLS"] --> SD
```

The rest of the page builds this picture from the top. The code is the project `examples/bookshelf-shipped`, the
bookshelf with the `http` configuration of [the previous page](http-limits-timeouts-and-tls.md).

## 1. Build the release

A server must not build anything: it receives a finished archive. Build it in CI, on the operating system and the
processor architecture of the server, because the dependencies that contain C code are compiled for them. From the
project:

```sh
hecate install --frozen
hecate package
```

`hecate install --frozen` installs exactly what the lock file `hecate.lock` records, and fails if the lock and the
manifest disagree: the build cannot pick a newer dependency than the one you tested. `hecate package` then writes two
files: `bookshelf-0.1.0-linux-x86_64.tar.gz`, named after the project, its version and the platform, and the same name
followed by `.sha256`, a checksum to verify the copy.

The archive holds what runs: the manifest `hecate.project.lua`, the lock, `main.lua`, `src/`, `config/` and
`lua_modules/` (the installed dependencies), plus a `RELEASE` file that records the versions (of the project, of Hecate,
of Lua) and the platform. Tests, `.git`, `.hecate` and the documentation site are not in it. **Keep secrets out of the
project**: the archive is copied around. Passwords and keys come from the environment of the server, as section 3 shows.

## 2. Run the checks in CI

The checks that decide whether a version may ship run in CI, on every push. `hecate generate workflow ci` writes
`.github/workflows/ci.yml` (and `hecate new bookshelf --ci github` does it for a new project). On Linux, macOS and
Windows, the workflow installs the executable with the setup action `hecate-framework/hecate-actions/setup`, then runs
`hecate install --frozen`, `hecate test` and, for a project with a contract, `hecate contract export` and
`hecate contract lint`. Add `--doc` to build the documentation too.

The workflow calls only `hecate` commands, so a run in CI behaves like a run on your machine. The `version` that it gives
to the setup action is the release of Hecate, written `X.Y.Z-R` (for example `0.4.0-1`, with no `v`; a pre-release is
written directly after `X.Y.Z`: `0.4.2rc1-1`). After an upgrade of Hecate, regenerate the file with `--force`: the
command prints the difference first. To build the archive on the platform of the server, add a job that runs
`hecate install --frozen` and `hecate package`.

Three more workflows are worth having:

- `hecate generate workflow contract` writes `.github/workflows/contract.yml`. On every pull request it runs
  `hecate contract diff origin/<base branch>` and fails on a breaking change of the contract. Commit `openapi.json` on
  the base branch first, with `hecate contract export --output openapi.json`.
- `hecate generate workflow docs-pages` writes `.github/workflows/docs.yml`. On a push to the default branch it builds
  the documentation with `hecate doc build --yes` and publishes it to GitHub Pages (set the source of Pages to "GitHub
  Actions").
- `hecate generate workflow release` writes `.github/workflows/release.yml`. When you push a tag, it tests and packages
  the project on Linux, macOS and Windows, then creates a draft GitHub Release with the archives, which you publish.

## 3. Prepare the server, once

Three things are set up once: a user, a place for the releases, and the service.

**A user and a place.** Run the application as a user of its own, without a shell, and give each release a directory:

```sh
sudo useradd --system --home-dir /srv/bookshelf --shell /usr/sbin/nologin bookshelf
sudo mkdir -p /srv/bookshelf/releases /etc/bookshelf
```

**The configuration of this server.** Put them in a file that only root and the service can read, `/etc/bookshelf/env`, one
`NAME=value` per line:

```text
HECATE_ENV=production
HECATE_HTTP__PORT=8080
```

The names are those of the [configuration](../../reference/glossary.md#configuration): `HECATE_HTTP__PORT` sets the key
`http.port` of the bookshelf. A secret goes here too (a database password, the path of a key file), never in the
archive. The application listens on `127.0.0.1` by default, so only a process of this machine reaches it: the reverse
proxy of section 5 will. Open no port of the firewall for 8080.

**The service.** [systemd](https://systemd.io/) is the program that starts services at boot, restarts them when they
fail, and stops them cleanly. A *unit* is the file that describes one. `hecate generate systemd` writes it:

```sh
hecate generate systemd --user bookshelf --executable /usr/local/bin/hecate \
  --working-directory /srv/bookshelf/current \
  --environment-file /etc/bookshelf/env --output bookshelf.service
```

Read the unit before you install it. It runs `hecate serve` in the working directory, as the user you named. It reads the
environment file. It restarts the service when it fails (`Restart=on-failure`). It stops it with `SIGTERM` and waits 35
seconds before it kills it (`TimeoutStopSec=35`), a little more than the 30 seconds that the application takes by default
to let the requests in flight finish: the [grace period](../../reference/glossary.md#http). And it forbids the process to
gain privileges. `systemctl reload` sends `SIGHUP`. `--workers` adds `--workers N` to the command. Install it:

```sh
sudo cp bookshelf.service /etc/systemd/system/bookshelf.service
sudo systemctl daemon-reload
sudo systemctl enable bookshelf
```

`hecate serve` never turns itself into a background daemon: the platform manages the process. That is why the unit is
this small.

## 4. Deploy a release

Each release goes into its own directory, and a symbolic link, `current`, says which one runs. A symbolic link is a name
that points to another path, and `ln -sfn` changes where it points in one step.

```sh
sha256sum -c bookshelf-0.1.0-linux-x86_64.tar.gz.sha256
sudo mkdir /srv/bookshelf/releases/0.1.0
sudo tar -xzf bookshelf-0.1.0-linux-x86_64.tar.gz -C /srv/bookshelf/releases/0.1.0
sudo ln -sfn /srv/bookshelf/releases/0.1.0 /srv/bookshelf/current
sudo systemctl restart bookshelf
```

The first line checks that the copy is intact. The next two unpack the release next to the others. The link then points
at it, and `restart` stops the old process gracefully and starts the new one. Look at it:

```sh
systemctl status bookshelf
journalctl -u bookshelf -f
curl http://127.0.0.1:8080/health
```

```text
{"status":"ok"}
```

To **roll back**, point the link at the previous release and restart: `ln -sfn /srv/bookshelf/releases/0.0.9
/srv/bookshelf/current`, then `systemctl restart bookshelf`. The old directory is still there, intact. That is the point
of one directory per release. Delete the oldest ones from time to time.

> [!WARNING] A reload does not switch releases
> `systemctl reload` replaces the worker processes one at a time, with no downtime (see
> [Multi-process deployment](multi-process-deployment.md)), but the new workers start in the directory where the primary
> runs, which is the release that was current when the service started. A reload picks up changed files in that
> directory. It does not follow a new `current` link. To switch releases, restart. A restart has a short gap between the
> old process stopping and the new one listening: a reverse proxy that retries hides it from most clients.

## 5. Put a reverse proxy in front

A **reverse proxy** is a server that receives the requests from the internet and forwards them to your application. It
owns the public ports 80 and 443 and the certificates, and speaks plain HTTP to `127.0.0.1:8080`. Caddy does it in three
lines, and gets and renews the certificate for the name by itself:

```text
books.example.com {
    reverse_proxy 127.0.0.1:8080
}
```

nginx and the load balancer of your cloud do the same job. With this design the application needs no `tls` keys. The
choice between the proxy and the application serving TLS itself is explained in
[Set limits, timeouts and TLS](http-limits-timeouts-and-tls.md#terminate-tls-in-the-application-or-in-front-of-it).
Remember the one rule of a proxy: give it an upstream keep-alive timeout shorter than the `idle_timeout` of the
application, so that the proxy never reuses a connection that the application has just closed.

> [!NOTE] See more: before the first deployment
> [Before going to production](../make-it-serious/before-going-to-production.md) is the checklist: the environment, the
> secrets, the logs, the contract route, the workers. Go through it once before you open the port.

## Going further

- [Set limits, timeouts and TLS](http-limits-timeouts-and-tls.md): what this page left out, the bounds of the server and
  HTTPS without a proxy.
- [Multi-process deployment](multi-process-deployment.md): the workers, signals, grace period and rolling reload that
  `systemctl reload` and `stop` rely on.
- [Run an application with Docker Compose](run-with-docker-compose.md): the same delivery with images instead of
  archives.
- [Configure an application](../make-it-serious/configure-an-application.md): the layers behind
  `/etc/bookshelf/env`, and secret files.
- [Log structured records](../make-it-serious/log-structured-records.md): what `journalctl` shows you, and how to make
  it useful.
