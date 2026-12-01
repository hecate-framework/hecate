---
description: A guide that follows the questions you ask while you learn hecate, from the first idea to the advanced topics.
order: 0
---

# Guide

hecate is a framework for building web APIs in Lua. You declare a route and the shape of its data once, and hecate
validates every request, answers errors in a standard form and writes the OpenAPI contract of your API. This guide is
for developers who want to build such an API, whether or not they have used Lua for a server before.

**Begin with [What is hecate?](discover/what-is-hecate.md).** It takes a few minutes, shows a complete example, and
tells you what works today. Then follow the parts below.

The guide follows the questions you ask as you learn, in the order they arise. The first three parts are meant to be
read in order. After that, jump to the question you have: the later a part comes, the more specific or advanced it
is. Nothing is hidden, it is only later.

```mermaid
flowchart TD
    A["Discover<br/>What is it?"] --> B["Start<br/>Create a project"]
    B --> C["Make it serious<br/>A real application"]
    C --> D["Handle real traffic"]
    D --> E["Ship it"]
    E --> F["Concurrency<br/>and processes"]
    F --> G["Down to<br/>the network"]
```

- [Discover](discover/index.md): What is hecate, and what need does it answer?
- [Start](start/index.md): How do I create my own project?
- [Make it serious](make-it-serious/index.md): It runs. How do I build something real?
- [Handle real traffic](handle-real-traffic/index.md): What happens when real clients use it?
- [Ship it](ship-it/index.md): How do I put it on a server?
- [Concurrency and processes](concurrency-and-processes/index.md): How does it do many things at once, and how do I control it?
- [Down to the network](down-to-the-network/index.md): What is underneath?

Looking for a precise signature, a configuration key or an error code? Go to the [reference](../reference/index.md).
