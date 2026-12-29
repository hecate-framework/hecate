---
description: Run the bookshelf in containers with Docker Compose - what an image, a container and Compose are, the two Hecate images, a development setup that reloads on change, and a locked-down production setup built in two stages.
order: 3
---

# Run an application with Docker Compose

*I want to run my application in a container, on my machine while I develop and on a server in production. What do I
write?*

A container runs the same files with the same dependencies wherever it starts, which is why teams ship applications in
them. This page explains the few ideas you need, then gives two setups for the bookshelf: one for development, one for
production. The code is the project `examples/bookshelf-shipped`. A Docker daemon and the `docker compose` command are
the only tools you need. You do not need Lua on the host.

> [!NOTE] The images come with a release
> The Hecate images are published with a Hecate release. In the files below, replace `<version>` with a published
> version, for example `0.1.0`.

## 1. Four words: image, container, Compose, registry

An **image** is a frozen file system plus a default command: the `hecate` executable, your files, and what they need. It
never changes once built. A **container** is a running copy of an image, isolated from the rest of the machine: it sees
its own files, its own processes and its own network. **Docker** builds images and runs containers. A **registry** is
a server that stores images, so that a server can pull the one you built.

**Docker Compose** describes several containers in one file and starts them with one command. Each entry is a
*service*: the image to use, the files to mount from your machine, the environment variables, the ports to open. In
development the bookshelf has two services: your application, and a viewer for its contract. In production it has one.

## 2. The two Hecate images

Hecate publishes two images, and each does one job.

- **`hecateframework/build`** holds the `hecate` executable and a C toolchain (compilers, CMake, git). It builds. Some
  dependencies of a project contain C code, and `hecate install` compiles them here.
- **`hecateframework/runtime`** holds the `hecate` executable and the system CA certificates (the trust store that TLS clients
  need), and runs as a user without privileges. It has no compiler, so it is small, and an attacker who enters it finds
  no tools. It runs.

Both come in two variants: `debian` (the default) and `alpine`, a smaller Linux. The tag says which:
`<version>-lua5.5-debian`, for example `0.1.0-lua5.5-debian`. You also find `<major.minor>` and `latest`, which is the
Debian one. Both exist for `linux/amd64` and `linux/arm64`.

A third image, **`hecateframework/dev`**, is for development containers (a `devcontainer.json`, for example): the build image
plus the language server (LuaLS) and debugging tools (gdb, strace, jq). It exists in the `debian` variant only, and it has
no code formatter, because none supports Lua 5.5 yet. Do not ship it.

The two work together in a **multi-stage build**: one Dockerfile starts from the build image, installs the dependencies,
then starts again from the runtime image and copies the result in. Only the last stage becomes the image you ship.

```mermaid
flowchart TD
    B["hecateframework/build<br/>executable + compiler"] -->|"hecate install --frozen"| T["your project<br/>+ lua_modules"]
    T -->|"copied into"| R["hecateframework/runtime<br/>executable only"]
    R --> I["your image<br/>registry.example.com/bookshelf"]
    I --> C["container"]
```

One more thing is true of every container. Inside it, `127.0.0.1` is the container itself, and the port that Docker
publishes reaches the container from outside, on its other interface. An application that listens on `127.0.0.1` inside
a container cannot be reached. It must listen on `0.0.0.0`, every interface. In the bookshelf that is the key
`http.host`, which you set with the variable `HECATE_HTTP__HOST=0.0.0.0`. The files below do it.

## 3. Development: the project mounted, reloaded on change

In development you do not want to rebuild an image at each edit. Instead, the container runs the build image, your
project is *mounted* into it (the container sees your folder, not a copy), and `hecate serve --watch` restarts the
application when a source file changes. The same file also starts Swagger UI, a viewer that draws the contract of the
API as a web page. This is `docker/compose/compose.dev.yaml` of the Hecate repository. Copy it into your project (or run `hecate generate compose`, which writes it with your version of Hecate filled in) and
replace `<version>`:

<!-- example: docker/compose/compose.dev.yaml -->
```yaml
# Development: the application in the build image (it has the C toolchain, so `hecate install` can compile rocks), the
# project mounted and reloaded on change, and Swagger UI reading /openapi.json. The viewer and the application have
# different origins, so the application sends CORS response fields for the viewer (the `cors.*` keys, set below through
# the environment). Every image is pinned by tag; replace <version> with a published Hecate version (for example 0.1.0).
# Guide: website/user/en/guide/ship-it/run-with-docker-compose.md
#
#   docker compose -f compose.dev.yaml up
#   http://localhost:8081/   the viewer
#   http://localhost:8080/   the application
services:
  app:
    image: hecateframework/build:<version>-lua5.5-debian
    working_dir: /app
    volumes:
      - .:/app
      # The rocks are built for Linux: keep them out of the project folder when the host is macOS or Windows.
      - deps:/app/lua_modules
    command: ["sh", "-c", "hecate install && hecate serve --watch"]
    # The application must listen on 0.0.0.0 inside the container (the `host` of its server options). On a Linux host,
    # run as your user so that the files written to the mounted project are yours: `user: "1000:1000"`.
    environment:
      HECATE_ENV: development
      HECATE_CORS__ENABLED: "true"
      HECATE_CORS__ALLOWED_ORIGINS: http://localhost:8081
    ports:
      # Loopback only: /openapi.json is served because the application runs in development; do not publish it.
      - "127.0.0.1:8080:8080"
    stop_grace_period: 15s

  viewer:
    image: swaggerapi/swagger-ui:v5.18.2
    environment:
      URL: http://localhost:8080/openapi.json
    ports:
      - "127.0.0.1:8081:8080"
    depends_on:
      - app

volumes:
  deps:
```

Add one line under `environment` of the `app` service, as the comment says the application needs it to be reachable:

```yaml
      HECATE_HTTP__HOST: 0.0.0.0
```

Then, from the root of the project:

```sh
docker compose -f compose.dev.yaml up
```

Read what the file does. The `app` service runs `hecate install` (it downloads the dependencies into `lua_modules`, which
lives in a named volume, `deps`, because the rocks are built for Linux and must not land in your macOS or Windows
folder), then `hecate serve --watch`. `HECATE_ENV=development` selects `config/development.lua`, which sets one worker,
and turns on the contract route. The application answers on `http://localhost:8080/` and the viewer on
`http://localhost:8081/`. Both ports are published on the loopback interface only: no other machine can reach your
development server. The CORS lines let the viewer read the contract, and the page
[Render the contract with Docker Compose](render-the-contract-with-docker-compose.md) explains why they are needed.
`docker compose down` stops everything.

### Install the dependencies in a layer, for a bigger project

The file above installs the dependencies at each start. That is simple: one image, one command. It is also slow when
there are many dependencies or one that compiles, because the install runs every time. The alternative is to install in
the image, once. Docker keeps each step of a Dockerfile as a *layer* and reuses a layer when its inputs did not change,
so the install is redone only when the lock file changes. This is `Dockerfile.dev` of the project:

<!-- example: examples/bookshelf-shipped/Dockerfile.dev -->
```dockerfile
# The development image: the dependencies are installed in a layer, and the
# source is mounted over it by compose.dev-layers.yaml. The base image is
# Hecate 0.1.0, pinned by the digest of its manifest list: for another version,
# change the tag and the digest (`docker buildx imagetools inspect <image>`).
FROM hecateframework/build:0.1.0-lua5.5-debian@sha256:29206258665202792ba9824dc4e8853b1847dff64800971049abec7e9260c56b
WORKDIR /app
# The manifest and the lockfile alone: this layer is rebuilt only when they
# change.
COPY --chown=hecate hecate.project.lua hecate.lock ./
RUN hecate install --frozen
```

And this is the Compose file that builds it and mounts only the source over the result:

<!-- example: examples/bookshelf-shipped/compose.dev-layers.yaml -->
```yaml
# Development with the dependencies in an image layer: `docker compose -f
# compose.dev-layers.yaml up --watch` (Docker Compose 2.22 or later). It is
# compose.dev.yaml of the Hecate repository, with the `app` service built from
# Dockerfile.dev instead of installing at each start.
services:
  app:
    build:
      context: .
      dockerfile: Dockerfile.dev
    working_dir: /app
    volumes:
      # Only the source is mounted: the installed tree stays in the image.
      - ./src:/app/src
      - ./config:/app/config
      - ./main.lua:/app/main.lua
    command: ["hecate", "serve", "--watch"]
    environment:
      HECATE_ENV: development
      # Inside the container the application listens on every interface.
      HECATE_HTTP__HOST: 0.0.0.0
      HECATE_CORS__ENABLED: "true"
      HECATE_CORS__ALLOWED_ORIGINS: http://localhost:8081
    ports:
      - "127.0.0.1:8080:8080"
    stop_grace_period: 15s
    develop:
      watch:
        # A change of the dependencies rebuilds the image.
        - action: rebuild
          path: hecate.lock

  viewer:
    image: swaggerapi/swagger-ui:v5.18.2
    environment:
      URL: http://localhost:8080/openapi.json
    ports:
      - "127.0.0.1:8081:8080"
    depends_on:
      - app
```

Start it with `docker compose -f compose.dev-layers.yaml up --watch`. The `develop.watch` rule needs Docker Compose 2.22
or later: when `hecate.lock` changes, Compose rebuilds the image and restarts the application. Your edits to `src/` need
no rebuild, since the source is mounted. Which one to choose? Start with the first file. Move to the second when the
install at start becomes a nuisance: many dependencies, a rock that compiles, or a team that waits for the start.

## 4. Production: an image built in two stages

In production nothing is mounted and nothing is compiled. You build an image of the application, push it to a registry,
and the server runs it. This is the `Dockerfile` of the project:

<!-- example: examples/bookshelf-shipped/Dockerfile -->
```dockerfile
# The image of the bookshelf, in two stages. The base images are Hecate 0.1.0,
# pinned by the digest of their manifest list: for another version, change the
# tag and the digest (`docker buildx imagetools inspect hecateframework/build:<tag>`).

# Stage 1: the build image has a C toolchain, so that `hecate install` can
# compile the rocks that need it.
FROM hecateframework/build:0.1.0-lua5.5-debian@sha256:29206258665202792ba9824dc4e8853b1847dff64800971049abec7e9260c56b AS build
WORKDIR /app
COPY --chown=hecate . .
# Exactly what hecate.lock records, nothing newer.
RUN hecate install --frozen

# Stage 2: the runtime image has the `hecate` executable and the CA
# certificates, and no compiler. It runs as the user `hecate`, not as root.
FROM hecateframework/runtime:0.1.0-lua5.5-debian@sha256:d839337d1947df6bcd70cdde21ae545e50770201d307a6dc8bd987818728257c
COPY --from=build --chown=hecate /app /app
# Inside a container the application listens on every interface; the
# platform decides who reaches the port.
ENV HECATE_ENV=production HECATE_HTTP__HOST=0.0.0.0
EXPOSE 8080
CMD ["hecate", "serve"]
```

The first stage copies the project and installs the locked dependencies. The second starts from the runtime image and
copies the whole `/app` tree from the first: the final image has your code and its dependencies, and no compiler. The
`.dockerignore` of the project keeps `.git`, the tests and local files out of the copy. `ENV` sets the environment of
the container: `production` selects `config/production.lua` (several workers, a bound on the connections, a grace
period), and the host is every interface.

Build and push it:

```sh
docker build -t registry.example.com/bookshelf:1.0.0 .
docker push registry.example.com/bookshelf:1.0.0
```

The server runs it with `docker/compose/compose.prod.yaml` of the Hecate repository. Copy it next to a file `app.env`
that holds the configuration of this deployment, and replace the image with yours:

<!-- example: docker/compose/compose.prod.yaml -->
```yaml
# Production: the application image that you build `FROM hecateframework/runtime` (two stages, see the guide), run read-only as the
# non-root user of the image, with no compiler, no viewer and no source mounted. Secrets and the deployment's settings come
# from a file outside the repository. TLS and the public port belong to the platform's reverse proxy or load balancer.
# Replace the image with yours, pinned by tag or digest. Guide: website/user/en/guide/ship-it/run-with-docker-compose.md
#
#   docker compose -f compose.prod.yaml up -d
services:
  app:
    image: registry.example.com/my-app:1.0.0
    restart: unless-stopped
    environment:
      HECATE_ENV: production
    env_file:
      # HECATE_* settings and secrets (a secret can be a file: HECATE_<KEY>_FILE). Never commit it.
      - app.env
    ports:
      # Loopback: the reverse proxy of the host forwards to it. Publish it elsewhere only on purpose.
      - "127.0.0.1:8080:8080"
    read_only: true
    tmpfs:
      - /tmp
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    # SIGTERM drains the requests in flight (ADR 0023): leave more time than the grace period of the application.
    stop_grace_period: 30s
```

```sh
docker compose -f compose.prod.yaml up -d
```

`-d` runs it in the background. The file locks the container down, and each line has a reason:

- `read_only: true` makes the root file system read-only, so that code that got in cannot write a file, with `tmpfs` for
  `/tmp`, a scratch space in memory.
- `cap_drop: ALL` removes the Linux *capabilities*, the fine-grained privileges of root, and `no-new-privileges` forbids
  a process to gain any. The image already runs as a user without privileges.
- `restart: unless-stopped` starts the container again when it fails and after a reboot of the machine.
- `stop_grace_period` is how long Docker waits after it sends `SIGTERM` before it kills the container.

The configuration and the secrets are in `app.env`, next to the Compose file and outside version control: `HECATE_*`
variables, one per line. A secret can be a file instead, `HECATE_<KEY>_FILE`, which suits secrets mounted by your
platform. The port is published on the loopback interface for the reverse proxy of the host, which owns the public port
and the certificates: [Deliver to a server](deliver-to-a-server.md) shows one. There is no viewer in production, and the
contract route is off unless the application runs in `development` or you set `openapi.enabled`.

Two numbers belong together. `docker compose stop` sends `SIGTERM`, and the application stops accepting connections and
lets the requests in flight finish for its grace period, then exits. `config/production.lua` sets that period to 20
seconds, shorter than the 30 seconds of `stop_grace_period`: if Docker killed the container first, the requests in
flight would be cut. The same holds for any platform. `docker stop` alone waits 10 seconds by default and Kubernetes 30.
The workers of a container are explained in [Multi-process deployment](multi-process-deployment.md); `workers = "auto"`
may count the cores of the host and not the CPU limit of your container, so if you limit its CPUs, set
`HECATE_SERVER__WORKERS` to a number yourself.

## 5. Pin the images

Every image is named by a tag, and a tag can be moved. For a deployment, pin by *digest* (`image: name@sha256:...`) so
that the same bytes run every time, and update the digests on purpose, when you have read what changed.

## Going further

- [Render the contract with Docker Compose](render-the-contract-with-docker-compose.md): the viewer of the development
  file, and why a browser needs CORS to read the contract.
- [Multi-process deployment](multi-process-deployment.md): the workers in the container, `SIGTERM` and the grace period,
  and the health route a platform probes.
- [Deliver to a server](deliver-to-a-server.md): the same delivery without a container, and the reverse proxy.
- [Set limits, timeouts and TLS](http-limits-timeouts-and-tls.md): the bounds that you set with `app.env`.
- [Configure an application](../make-it-serious/configure-an-application.md): `HECATE_*` variables and secret files.
