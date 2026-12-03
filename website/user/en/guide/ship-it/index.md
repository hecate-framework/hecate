---
description: How do I put it on a server?
order: 5
---

# Ship it

*How do I put it on a server?*

The bookshelf works on your machine, where every client is you. A real server meets slow clients, huge requests and the
open internet, and it must start by itself, survive a crash, stop without cutting a request, and be replaced by the next
version. This part answers those questions in the order they come: first **protect** the server, then **deliver** it,
then **run it on every core**.

```mermaid
flowchart TD
    L["Protect<br/>limits, timeouts, TLS"] --> D["Deliver<br/>a Linux server, or containers"]
    D --> C["See the contract<br/>a viewer in Compose"]
    C --> M["Use every core<br/>workers, signals, reload"]
```

The pages continue the project `examples/bookshelf-shipped`, the bookshelf with its limits, its TLS files and its
workers set by the configuration. Each page ends with the questions that come next. Read them in this order, or jump to
the one you need.

- [Set limits, timeouts and TLS on the HTTP server](http-limits-timeouts-and-tls.md): what can one bad client do to your
  server, how each limit stops it, and what a certificate is, so that you can serve HTTPS and know why a client trusts it.
- [Deliver to a server](deliver-to-a-server.md): a release archive built in CI, a systemd service, a symbolic link to
  switch versions and roll back, and a reverse proxy in front: your application on a Linux server, without a container.
- [Run an application with Docker Compose](run-with-docker-compose.md): what an image, a container and Compose are, the
  two Hecate images, a development setup that reloads on change and a locked-down production image.
- [Render the contract with Docker Compose](render-the-contract-with-docker-compose.md): read your contract as a web page
  next to the running application, and understand why a browser needs CORS to let that happen.
- [Multi-process serving](multi-process-serving.md): why one process uses one core, why the workers share nothing, and how
  they share one port.
- [Multi-process deployment, graceful shutdown and health checks](multi-process-deployment.md): start the workers, stop
  them without losing a request, replace them with new code without downtime, and answer a health check.

When the question is about concurrency inside one process, go to
[Concurrency and processes](../concurrency-and-processes/index.md). The checklist that gathers these pages is
[Before going to production](../make-it-serious/before-going-to-production.md).
