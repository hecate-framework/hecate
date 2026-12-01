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
