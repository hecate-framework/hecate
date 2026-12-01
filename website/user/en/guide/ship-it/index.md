---
description: How do I put it on a server?
order: 5
---

# Ship it

*How do I put it on a server?*

Limits and timeouts, TLS, delivery to a server, containers, several processes and graceful shutdown.

- [Set limits, timeouts and TLS on the HTTP server](http-limits-timeouts-and-tls.md): Set the limits, timeouts and TLS options of hecate.http.Server, read the defaults, and configure TLS trust for hecate.http.Client.
- [Deliver to a server](deliver-to-a-server.md): Deliver a hecate application to a server without Docker - a release archive, a systemd unit, a symbolic link to switch versions and a reverse proxy for TLS.
- [Run an application with Docker Compose](run-with-docker-compose.md): Run a hecate application with Docker Compose, in development (build image, reload, contract viewer) and in production (runtime image, read-only, no compiler).
- [Render the contract with Docker Compose](render-the-contract-with-docker-compose.md): Render the OpenAPI contract of an application in Swagger UI with Docker Compose - the application in the published runtime image and a pinned viewer image.
- [Multi-process deployment, graceful shutdown and health checks](multi-process-deployment.md): Serve a hecate application with several worker processes, stop it gracefully, replace its workers without downtime, and answer health checks with a plain route.
- [Multi-process serving](multi-process-serving.md): The design of multi-process serving in hecate (ADR 0023): share-nothing workers, a primary, two listening strategies and a message pipe, and which parts exist today.
