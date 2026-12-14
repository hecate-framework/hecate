# `hecate-router`

> Radix-tree router over URI templates (RFC 6570 level-1 subset) with 404/405 handling and reverse routing.

| | |
|---|---|
| Module | `hecate.router` |
| Rock | `hecate-router` |
| Layer | 2 — Protocol |
| Roadmap phase | 2 |
| Status | alpha — implemented in Phase 2: templates, matching, 404/405, reverse routing, introspection |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core) |
| Used by | `hecate`, `kernel`, `openapi` |
| Native code | none |
| Specification | [http-and-routing.md](../../docs/architecture/http-and-routing.md) |
| Decisions | [ADR 0006](../../docs/adr/0006-declarative-routes-as-runtime-data.md) |
| Agent | [`pkg-router`](../../.claude/agents/pkg-router.md) |
| Repository | read-only mirror `hecate-framework/hecate-router`, generated from this directory (ADR 0017) |

## Responsibilities

- compile route tables into a radix tree at boot
- static > parameter > wildcard precedence
- `Allow` field for 405
- reverse routing (URI generation from route name and parameters)
- route table introspection

## Non-goals

- parameter validation (done by kernel with `schema`)

## Standards and references

- RFC 6570 (URI Template)
- RFC 3986 (URI)

## Public API

`local router = require("hecate.router")`. The reference is generated from the annotations
(`website/user/en/reference/router/`); the guide is [Route requests](../../website/user/en/guide/handle-real-traffic/route-requests.md).

- `router.Router(routes, options?)`: compiles a route table once, at boot.
  - `Router:match(method, raw_path)`: returns a `Match` (`status` 200, 204, 400, 404 or 405, `route`, `parameters`,
    `allow`, `segments`, `reason`). `raw_path` is `http.Request.path`.
  - `Router:url_for(name, parameters?)`: reverse routing.
  - `Router:list_routes()` and `Router:route_by_name(name)`: route table introspection.
  - options: `strict_trailing_slash` (default `false`: `/a` and `/a/` are one path; `true`: two), `automatic_head` (default `true`),
    `automatic_options` (default `true`).
- `router.RouteTableError`: a `ConfigurationError` raised at boot; `context.reason` is `invalid_route`,
  `invalid_method`, `invalid_template`, `duplicate_name` or `ambiguous_route`.
- `router.template`: `parse(text, trailing_slash?)` (raises `ArgumentError`, `context.reason` and `context.detail`), `try_parse(text, trailing_slash?)` (returns the template or `nil`) and `expand(template, parameters)` (errors named
  `router.template.expand:`; through `url_for` they are named `router.Router:url_for:`).
- `router.path`: `split(raw, trailing_slash?)` and `decode(text)` (both raise `ArgumentError` with `context.reason` for a path or text that cannot be read), `try_split` and `try_decode` (the value or `nil`, never raising) and `encode(text, keep_delimiters?)`. The policy
  defaults to `"ignore"`, as for `Router`; another value is an `ArgumentError`.

### Behaviour

- A path template is a subset of RFC 6570 level 1: literal segments, parameters `{id}` (alone or with literal text around
  them, as in `{id}.json` and `v{major}`, one expression per segment) and a last-segment wildcard `{path...}` (the
  notation is the router's own). Several expressions in one segment (`{a}-{b}`) are refused.
- Precedence is static, then parameter with literal text (longest text first), then plain parameter, then wildcard,
  segment by segment, with backtracking. A route that does not serve
  the method is skipped for a lower-precedence one that does. Two parameters with literal text of the same length that
  can match one segment (`/f/a{x}` and `/f/{y}b`, both match `/f/a1b`) have no precedence between them: when both
  routes serve one method for a common path, the table is ambiguous.
- Matching cost grows with the length of the path. A static segment is one hash lookup, independent of the number of
  routes; the parameters with literal text at one node are scanned one by one; backtracking is bounded by the tree
  nodes the path reaches.
- 404 when no route has the path; 405 with a sorted `Allow` when the path exists for other methods; `HEAD` falls back to
  `GET` and `OPTIONS` answers 204 with `Allow`, unless a route is declared or the option is off.
- The request path is read as OQ-75 asks: each segment is percent-decoded on its own (`%2F` is data), dot segments are
  resolved first (RFC 3986 section 5.2.4; `%2E` is a dot), a malformed percent sequence or `%00` is status 400, and a
  wildcard never matches a segment whose decoded text holds `/`.
- `/a` and `/a/` are the same path by default (`strict_trailing_slash = false`, a documented gap to RFC 3986; `true` follows
  it); the router never redirects. Under `"strict"`, a wildcard does not match a path ending with a slash.
- Ambiguous tables (the same method for the same paths, with no precedence between the routes) are rejected at boot,
  naming both routes. A route table is a list with exactly the keys 1..n; anything else is an `ArgumentError`.

### Gaps to the standards

Every gap, with its reason (security or major performance only), is listed in the guide
[Route requests](../../website/user/en/guide/handle-real-traffic/route-requests.md#differences-from-the-standards-and-from-common-expectations):
RFC 6570 level 1 only, one expression per segment, the router's own wildcard notation, no empty values, wildcards
refuse an encoded slash, status 400 for an unreadable path, `url_for` refuses dot-segment and NUL values, no UTF-8
check, no redirect, and `/a` = `/a/` by default.

### Security note for actions

A `{param}` binds the *decoded* segment, so it may hold `/` or `\` (from `%2F`, `%5C`); a wildcard rejects segments holding `/`.
An action that maps a parameter to a file reads it with `reactor.fs.read_file_within(root, name)` (or `resolve_within`), which rejects `..`, absolute names, `\` and `:` and checks the real path against the root; never trust the parameter as a path.

## Layout

```text
src/hecate/router/init.lua      public entry point
src/hecate/router/router.lua    Router
src/hecate/router/tree.lua      compiled radix tree over segments
src/hecate/router/template.lua  path templates
src/hecate/router/path.lua      request path decoding and dot segments
src/hecate/router/errors.lua    RouteTableError
tests/unit/                     unit, property (oracle) and example tests
examples/  benchmarks/match.lua
```
