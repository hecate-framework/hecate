---
description: Render the OpenAPI contract of an application in Swagger UI with Docker Compose - the application in the published runtime image and a pinned viewer image.
hecate: "0.x"
lua: "5.5"
order: 25
---

# Render the contract with Docker Compose

The application serves only the JSON contract, `GET /openapi.json` (see [Serve and export the contract](serve-and-export-the-contract.md)).
It has no viewer page: a viewer is your own wiring. This guide is written for hecate 0.x and Lua 5.5 and shows one
wiring with two containers. It needs a published Hecate release: the images are published with the release.

## Run the stack

The file is `docker/compose/compose.dev.yaml` of the repository, described in [Run an application with Docker Compose](run-with-docker-compose.md).
Copy it into your project, replace `<version>` with a published Hecate version, and run, from the root of the project:

```sh
docker compose -f compose.dev.yaml up
```

Open `http://localhost:8081/` for the viewer. The application answers on `http://localhost:8080/`.

The application container is the published build image, which contains the `hecate` executable (it embeds Lua 5.5
and LuaRocks) and a C toolchain. Your project is mounted at `/app`, `hecate install` installs its dependencies and
`hecate serve --watch` runs it: nothing is built into an image. Inside a
container the application must listen on `0.0.0.0`, not on `127.0.0.1`: set the `host` of the server options of
your `Application` accordingly. To ship the application as an image instead of mounting it, build it in two stages: `FROM hecate/build`, copy the
project and run `hecate install` (some rocks compile), then `FROM hecate/runtime` and copy the project with its tree.

## Why CORS

A browser enforces the same-origin policy. The viewer and the application have different origins (two ports), so the
viewer can read `/openapi.json` only if the application sends CORS response fields for the origin of the viewer. The compose
file turns the shipped CORS filter on through the environment (`HECATE_CORS__ENABLED` and `HECATE_CORS__ALLOWED_ORIGINS`,
the keys `cors.enabled` and `cors.allowed_origins`). Keep the list of origins to the viewer: do not use `*`.

## Make the contract available

The document is served by default only in the `development` environment. The compose file sets `HECATE_ENV=development`.
To serve it in another environment, give the `openapi` option `enabled = true` instead, and keep the route
unreachable from the internet: it describes every route of the application. Both ports are published on the loopback
interface only.

## Pin the images

Every image of the compose file is pinned by tag. Pin digests (`image: name@sha256:...`) for a deployment, and
update them on purpose.
