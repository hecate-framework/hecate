---
description: Run a hecate application with Docker Compose, in development (build image, reload, contract viewer) and in production (runtime image, read-only, no compiler).
hecate: "0.x"
lua: "5.5"
order: 24
---

# Run an application with Docker Compose

This guide is written for hecate 0.x and Lua 5.5. It gives one Compose file for development and one for production,
each on the image that suits it. The images are published with a Hecate release: replace `<version>` with one.

| Environment | Image | What it is for |
|---|---|---|
| Development | `hecate/build` | the `hecate` executable and a C toolchain: it installs the dependencies of the project, compiling those that need it, and reloads on change |
| Production | an image of yours, `FROM hecate/runtime` | the `hecate` executable and the CA certificates only: no compiler, no source tree to edit |

Both come in `debian` (the default) and `alpine` variants. Inside a container the application must listen on `0.0.0.0`,
not on `127.0.0.1`: set the `host` of the server options of your `Application` accordingly.

## Development

The file is `docker/compose/compose.dev.yaml` of the repository. Copy it into your project, replace `<version>`, and run
from the root of the project:

```sh
docker compose -f compose.dev.yaml up
```

The project is mounted, `hecate install` fetches its dependencies and `hecate serve --watch` restarts on change. The
rocks are kept in a named volume, because they are built for Linux. The application answers on
`http://localhost:8080/` and Swagger UI on `http://localhost:8081/`, with the
[contract rendered](render-the-contract-with-docker-compose.md). Both ports are published on the loopback interface only.

### Install the dependencies in an image layer

`compose.dev.yaml` runs `hecate install` each time the container starts. When that is too slow (a rock that compiles, such
as `luv`, takes a while on a fresh tree), install the dependencies when the image is built instead. Docker's layer cache
then repeats the install only when the lockfile changes. Add a `Dockerfile.dev` next to the Compose file:

```dockerfile
FROM hecate/build:<version>-lua5.5-debian
WORKDIR /app
# The manifest and the lockfile alone: this layer is rebuilt only when they change.
COPY --chown=hecate hecate.project.lua hecate.lock ./
RUN hecate install --frozen
```

and let the `app` service build it, mount the source over it and ask Compose to rebuild it when the lockfile changes
(`develop.watch` needs Docker Compose 2.22 or later):

```yaml
services:
  app:
    build:
      context: .
      dockerfile: Dockerfile.dev
    working_dir: /app
    volumes:
      - ./src:/app/src
      - ./config:/app/config
      - ./main.lua:/app/main.lua
    command: ["hecate", "serve", "--watch"]
    develop:
      watch:
        - action: rebuild
          path: hecate.lock
```

Start it with `docker compose -f compose.dev.yaml up --watch`. The installed tree stays in the image, and only your
source is mounted, so nothing built for Linux is written into the project folder. After a change of the dependencies,
`hecate.lock` changes, and Compose rebuilds the image and restarts the application.

## Production

Build the image of the application in two stages, so that the final image has no compiler:

```dockerfile
FROM hecate/build:<version>-lua5.5-debian AS build
WORKDIR /app
COPY --chown=hecate . .
RUN hecate install --frozen

FROM hecate/runtime:<version>-lua5.5-debian
COPY --from=build --chown=hecate /app /app
ENV HECATE_ENV=production
CMD ["hecate", "serve"]
```

`--frozen` installs exactly what `hecate.lock` records. Keep `.git`, tests and local files out of the image with a
`.dockerignore`. Push the image to your registry, then use `docker/compose/compose.prod.yaml`:

```sh
docker compose -f compose.prod.yaml up -d
```

The file runs the image as the non-root user of the runtime image, with a read-only root file system, no Linux
capabilities and `no-new-privileges`. The settings of the deployment and the secrets are in `app.env`, next to the
Compose file and outside version control (`HECATE_*` variables; a secret can be a file, `HECATE_<KEY>_FILE`). There is
no viewer: the contract is served only when the application runs in `development` or when you set `openapi.enabled`.
TLS and the public port are the job of the reverse proxy or load balancer of your platform; the port is published on the
loopback interface for it. `docker compose stop` sends `SIGTERM`, and the application finishes the requests in flight
before it exits (see [Multi-process deployment](multi-process-deployment.md)).

## Pin the images

Every image is pinned by tag. Pin digests (`image: name@sha256:...`) for a deployment, and update them on purpose.
