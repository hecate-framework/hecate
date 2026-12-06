-- The Docker Compose files of `hecate generate compose`: the examples of `docker/compose/` of the monorepo, with the
-- Hecate version filled in (and, in `dev`, the sentence that asks for it dropped). A test compares them with those files, so the documentation and the command cannot drift.
global <const> string

---@class hecate.cli.templates.compose
local compose = {}

--- The kinds of file, by name.
---@type table<string, boolean>
compose.kinds = { dev = true, prod = true }

local DEV = [=[
# Development: the application in the build image (it has the C toolchain, so `hecate install` can compile rocks), the
# project mounted and reloaded on change, and Swagger UI reading /openapi.json. The viewer and the application have
# different origins, so the application sends CORS response fields for the viewer (the `cors.*` keys, set below through
# the environment). Every image is pinned by tag@PIN@
# Guide: website/user/en/guide/ship-it/run-with-docker-compose.md
#
#   docker compose -f compose.dev.yaml up
#   http://localhost:8081/   the viewer
#   http://localhost:8080/   the application
services:
  app:
    image: hecateframework/build:@VERSION@-lua5.5-debian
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
]=]

local PROD = [=[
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
    # SIGTERM drains the requests in flight (ADR 0023): leave more time than the grace timeout of the application.
    stop_grace_period: 30s
]=]

--- The text of a Compose file.
---@param kind string  `dev` or `prod`
---@param version string  the Hecate version written into the image tag of `dev`; the file of the monorepo has `<version>` there
---@return string
function compose.text(kind, version)
  if kind == "dev" then
    local safe = version:gsub("%%", "%%%%")
    return (DEV:gsub("@PIN@", ": the tag of the build image is the Hecate version that generated this file."):gsub("@VERSION@", safe))
  end
  return PROD
end

return compose
