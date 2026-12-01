---
description: It runs. How do I build something real?
order: 3
---

# Make it serious

*It runs. How do I build something real?*

Your first project works. These guides turn it into an application you can trust: validated input, useful errors, configuration, logs, a structure that scales, a published contract, and a checklist before production.

- [Validate values with schemas](validate-with-schemas.md): Declare schemas with hecate.schema, validate and coerce values with JSON Pointer error paths, build instances of your classes, and emit JSON Schema 2020-12.
- [Map domain errors to problem details](map-domain-errors-to-problem-details.md): Turn the errors of your domain into RFC 9457 problem details with hecate.problem - built-in classes, problem.define, returning or raising a problem, the guard, and errors.expose_details.
- [Configure an application](configure-an-application.md): Configure an application with hecate.config - layers, environment variables, secrets, validation at boot and the framework keys for logging, depth and shutdown.
- [Log structured records](log-structured-records.md): Log structured records with hecate.log, keep a context on a logger, hide secrets and limit the volume.
- [Build an application with feature modules](build-an-application.md): Build an application with hecate.Application - feature modules that group controllers and route modules, answers with hecate.respond, failures as problems, and booting the application.
- [Serve and export the contract](serve-and-export-the-contract.md): Serve the OpenAPI 3.1 document of an application, export it as JSON from code, and lint it with hecate.openapi - the openapi option, its defaults and the rules of the lint.
- [Before going to production](before-going-to-production.md): A checklist of what to verify before you deploy a hecate application - environment, logging and redaction, secrets, error details, the access log, listening and limits, workers and shutdown.
