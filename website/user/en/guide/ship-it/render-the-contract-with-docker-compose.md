---
description: Read the OpenAPI contract of the bookshelf as a web page - run the application and Swagger UI side by side with Docker Compose, and understand why a browser only lets the viewer read the contract because of CORS.
order: 4
---

# Render the contract with Docker Compose

*My application serves its contract as JSON. How do I look at it as a page I can read and try?*

The [contract](../../reference/glossary.md) of the bookshelf is a JSON document in the OpenAPI format: every route, its
inputs, its answers, its errors. It is made for programs. A person wants a page. A **viewer** draws the document as a
page that lists the routes and lets you call them. **Swagger UI** is a popular one, and it is a ready-made container
image.

Hecate serves the JSON, `GET /openapi.json`, and no viewer page. A viewer is your own wiring, and this page shows one
wiring with two containers, for development. If the words image, container and Compose are new, read the first two
sections of [Run an application with Docker Compose](run-with-docker-compose.md) first. They take five minutes, and this
page builds on them.

```mermaid
flowchart TD
    B["your browser"] -->|"1. the page"| V["viewer<br/>localhost:8081"]
    B -->|"2. /openapi.json"| A["bookshelf<br/>localhost:8080"]
```

You open the viewer, and the viewer's page then fetches the contract from the application. Two servers, two ports. That
second step is what the page is about.

## 1. Run the stack

The two containers are the two services of `docker/compose/compose.dev.yaml` of the Hecate repository, shown in full in
[Run an application with Docker Compose](run-with-docker-compose.md#3-development-the-project-mounted-reloaded-on-change).
Copy the file into your project, replace `<version>` with a published Hecate version, add
`HECATE_HTTP__HOST: 0.0.0.0` under `environment` of the `app` service (the bookshelf must listen on every interface
inside a container), and run, from the root of the project:

```sh
docker compose -f compose.dev.yaml up
```

Open `http://localhost:8081/`. You see the routes of the bookshelf: `GET /books`, `POST /books`, `GET /books/{id}`, the
authors, and the health check. Open one, press "Try it out", and the viewer calls the application on
`http://localhost:8080/` and shows its answer, `422` problem details included. Every schema of `schemas.lua` is there,
with its lengths and its pattern: the rules that refuse a book are the rules this page shows.

The application container is the build image. It holds the `hecate` executable, which embeds Lua 5.5 and LuaRocks, and a
C toolchain. Your project is mounted at `/app`, `hecate install` installs its dependencies and `hecate serve --watch`
runs it: nothing is built into an image. Edit a schema, save, and reload the viewer: the contract follows.

## 2. Why the viewer needs CORS

The viewer is a web page, and a browser puts a rule on web pages: the **same-origin policy**. A page may read answers
only from its own *origin*, which is the scheme, the host and the port of its address. The viewer lives at
`http://localhost:8081` and the contract at `http://localhost:8080`. The port differs, so the origins differ, and the
browser would let the viewer send the request but refuse to give it the answer. The rule exists so that a page from an
evil site cannot read, with *your* browser and *your* login, the answers of your bank.

A server can relax the rule for a page it trusts. **CORS**, cross-origin resource sharing, is the mechanism: the browser
sends the request with a header field `Origin` that names the page's origin, and the server answers with
`Access-Control-Allow-Origin` that names the origin it accepts. If they are the same, the browser gives the answer to
the page.

```mermaid
sequenceDiagram
    participant V as viewer page
    participant B as browser
    participant A as bookshelf
    V->>B: fetch http://localhost:8080/openapi.json
    B->>A: GET /openapi.json, Origin: http://localhost:8081
    A->>B: 200, Access-Control-Allow-Origin: http://localhost:8081
    Note over B: same as the page's origin: allowed
    B->>V: the contract
```

Hecate ships a CORS filter, off by default. The Compose file turns it on with two variables of the environment, which are
the keys `cors.enabled` and `cors.allowed_origins` of the [configuration](../../reference/glossary.md#configuration):

```yaml
      HECATE_CORS__ENABLED: "true"
      HECATE_CORS__ALLOWED_ORIGINS: http://localhost:8081
```

The script `tour/cors.lua` of the project shows what the application answers with that configuration. Run it from the
project directory with `hecate run tour/cors.lua`.

<!-- example: examples/bookshelf-shipped/tour/cors.lua -->
```lua
-- Why the viewer can read the contract: the CORS fields that the application
-- sends for the origin of the viewer, and only for it. Run it from the
-- project directory: `hecate run tour/cors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local http = require("hecate.http")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

-- The settings of compose.dev.yaml, as the environment of the application.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_CORS__ENABLED = "true",
  HECATE_CORS__ALLOWED_ORIGINS = "http://localhost:8081",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    -- Served in any environment here (by default only in development).
    openapi = { enabled = true, info = { title = "bookshelf", version = "0.1.0" } },
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local url = "http://127.0.0.1:" .. app:local_address().port .. "/openapi.json"
  local client <close> = http.Client()

  -- A page of another site: the answer carries no permission, so the
  -- browser keeps the script of that page from reading it.
  local other = client:get(url, { fields = { Origin = "https://evil.example" } })
  print(other.status, other.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	nil

  -- The page of the viewer: its origin is allowed, and the answer says so.
  local viewer = client:get(url, { fields = { Origin = "http://localhost:8081" } })
  print(viewer.status, viewer.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	http://localhost:8081
  print(viewer.fields:get("Vary"))
  -- Prints: Origin

  app:shutdown()
  reactor.join(running)
end)
```

Notice that the server answers `200` to both pages: CORS does not stop the server from answering, it tells the browser
what to give to the page. The page of the other site gets an answer with no `Access-Control-Allow-Origin`, so the
browser withholds it from that page. The viewer's origin is named, and the browser hands over the contract. `Vary:
Origin` tells caches that the answer depends on the `Origin` of the request.

Keep the list of origins to the viewer, and never use `*` for anything that is not public: `*` lets every site read the
answers of the application with the credentials of the visitor's browser. The filter refuses `*` together with
credentials and together with other origins.

## 3. Make the contract available

The application serves the document by default only in the `development` environment, and the Compose file sets
`HECATE_ENV=development`. The contract describes every route of the application, so in another environment the route is
off. To serve it there anyway, give the `openapi` option `enabled = true`, and keep the route unreachable from the
internet: it is a map of your API for an attacker. Both ports of the Compose file are published on the loopback interface
only, for the same reason.

> [!NOTE] See more: serving and exporting the contract
> [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md) shows the `openapi` option, how
> to export the document to a file with `hecate contract export`, and the lint and the diff that CI runs on it.

## 4. Pin the images

Every image of the Compose file is pinned by tag, the viewer included (`swaggerapi/swagger-ui:v5.18.2`). For a
deployment, pin digests (`image: name@sha256:...`), and update them on purpose.

## Going further

- [Run an application with Docker Compose](run-with-docker-compose.md): the file above, the build image, and the
  production setup that has no viewer.
- [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md): the route, the export and the
  breaking-change check.
- [Filters](../handle-real-traffic/filters.md): the CORS filter among the others, and how to write your own.
- [Deliver to a server](deliver-to-a-server.md): where the contract is not served, and how the application goes to
  production.
