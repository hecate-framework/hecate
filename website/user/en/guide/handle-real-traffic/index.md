---
description: What happens when real clients use it?
order: 4
---

# Handle real traffic

*What happens when real clients use it?*

Routing in depth, filters, JSON, forms and uploads, streaming, and calling other services.

- [Route requests](route-requests.md): Declare routes as data, compile them with hecate.router, match requests with static, parameter and wildcard segments, answer 404 and 405 with Allow, and build URLs from route names.
- [Serve HTTP](serve-http.md): Serve HTTP/1.1 with hecate.http.Server, write an action that returns strings, JSON and problem details, read the request, set cookies and shut down gracefully.
- [Filters](filters.md): Wrap actions with filters, the chain of responsibility of hecate.kernel - the four layers and their order, short-circuits, authentication and CORS written as filters, and what is not available yet.
- [Encode and decode JSON](encode-and-decode-json.md): Encode and decode JSON with hecate.json, keep integers and floats apart, write null and empty arrays, bound hostile input and read decode errors.
- [Handle forms and multipart](handle-forms-and-multipart.md): Read urlencoded forms and multipart uploads in an action, never trust a client filename, and send forms and multipart messages with the client.
- [Stream HTTP content](stream-http-content.md): Read request content chunk by chunk, stream a response with a function, and know how the server frames, bounds and drains content.
- [Use the HTTP client](use-the-http-client.md): Send requests with hecate.http.Client, read or stream responses, reuse pooled connections, follow redirects, set deadlines and handle failures.
- [Use the container](use-the-container.md): Bind services in a container, choose singleton, scoped or transient lifetimes, validate the graph at boot, resolve by constructor injection, close services and replace them in tests with hecate.container.
