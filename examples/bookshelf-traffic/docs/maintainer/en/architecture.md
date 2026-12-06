---
description: The modules of src/bookshelf, what each one knows and what it may call.
order: 1
---

# Architecture

The route modules know HTTP. The domain does not.

```mermaid
flowchart TD
    R["route modules<br/>authors, books, details"] --> D["catalogue<br/>the domain"]
    R --> E["enrichment<br/>client of the lookup service"]
    S["services<br/>the composition root"] --> E
    S --> D
    D --> P["problems<br/>the errors of the domain"]
```

`services.lua` is the one place that says which service needs which. A route module asks its request for a service
with `request.services:resolve(key)`, and a test replaces a service with `test.boot` overrides.
