---
description: It runs. How do I build something real?
order: 3
---

# Make it serious

*It runs. How do I build something real?*

Your first project works: it answers requests and it has tests. A real application needs more, and it needs it in a
certain order. First, it must **refuse bad input** and say why. Then it must **answer its own errors** in a form that a
client can use. Then it needs **settings** that change between your laptop and a server, and **logs** that tell you what
happened. As it grows it needs a **structure**, and clients need its **contract**. Last comes a **checklist** before you
put it in front of real users.

```mermaid
flowchart TD
    V["Validate input<br/>refuse what is wrong"] --> E["Answer errors<br/>say what happened"]
    E --> C["Configure<br/>one app, many environments"]
    C --> L["Log<br/>know what happened"]
    L --> B["Structure<br/>feature modules"]
    B --> K["Publish the contract<br/>for clients"]
    K --> P["Before production<br/>the checklist"]
```

The first two pages continue the bookshelf of the previous part: they add rules to its schemas, a filter on its list,
authors, and errors of its own (a book that already exists). Each page names the next question at its end, and you can
read them in this order or jump to the one you need.

- [Validate input with schemas](validate-with-schemas.md): Add real rules to the bookshelf API with hecate.schema - lengths, a pattern, a range, optional and default values, a filter read from the query string - see exactly what a client receives when it breaks them, and learn the rest of the schema vocabulary.
- [Answer errors with problem details](map-domain-errors-to-problem-details.md): Answer every error of the bookshelf in the standard form of RFC 9457 problem details - the built-in classes, your own with problem.define, returning or raising a problem, what happens to an unexpected error, extra header fields, and errors.expose_details.
- [Configure an application](configure-an-application.md): Configure an application with hecate.config - layers, environment variables, secrets, validation at boot and the framework keys for logging, depth and shutdown.
- [Log structured records](log-structured-records.md): Log structured records with hecate.log, keep a context on a logger, hide secrets and limit the volume.
- [Build an application with feature modules](build-an-application.md): Build an application with hecate.Application - feature modules that group controllers and route modules, answers with hecate.respond, failures as problems, and booting the application.
- [Serve and export the contract](serve-and-export-the-contract.md): Serve the OpenAPI 3.1 document of an application, export it as JSON from code, and lint it with hecate.openapi - the openapi option, its defaults and the rules of the lint.
- [Before going to production](before-going-to-production.md): A checklist of what to verify before you deploy a hecate application - environment, logging and redaction, secrets, error details, the access log, listening and limits, workers and shutdown.

When you can answer these questions, continue with [Handle real traffic](../handle-real-traffic/index.md): what
happens when real clients use your API with forms, files, streams and other services.
