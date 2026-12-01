---
description: What is hecate, and what need does it answer?
order: 1
---

# Discover

*What is hecate, and what need does it answer?*

Start here if you have never used the framework. These pages explain what hecate is for and the ideas it is built on,
with pictures, before you write any code. Read them in this order: each one answers the question the previous one
raises.

```mermaid
flowchart TD
    A["What is hecate?<br/>The need and the idea"] --> B["Key concepts<br/>The map of the ideas"]
    B --> C["Life of a request<br/>The path, step by step"]
    C --> D["Schemas and contracts<br/>Why data describes itself"]
    D --> E["Start<br/>Your first project"]
```

- [What is hecate?](what-is-hecate.md): The problem of an API whose routes, checks, errors, documentation and tests
  drift apart, and the idea that answers it: declare a route and its schemas once. Includes a complete example and what
  works today.
- [Key concepts](key-concepts.md): The contract, the path of a request, concurrency that reads like sequential code,
  problem details, configuration, modules and the container, the object model and the packages, one picture each.
- [The life of a request](life-of-a-request.md): What happens to an HTTP request in hecate, from the connection read by the reactor to the response written - filters, routing, validation, the action and serialisation.
- [Schemas and contracts](schemas-and-contracts.md): Why hecate.schema describes types as runtime data, how validation, coercion and build differ, what the presence set records, and the bounds and limits to know.

When you are ready to run something, go to [Start](../start/index.md).
