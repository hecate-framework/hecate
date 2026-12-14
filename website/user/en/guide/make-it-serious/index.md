---
description: It runs. How do I build something real?
order: 3
---

# Make it serious

*It runs. How do I build something real?*

Your first project works: it answers requests and it has tests. A real application needs more, and it needs it in a
certain order. First, it must **refuse bad input** and say why. Then it must **answer its own errors** in a form that a
client can use. Then it needs a **configuration** that changes between your laptop and a server, and **logs** that tell you what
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

The bookshelf of the previous part grows page by page, and each page ends with a project you can run: after the second
page it refuses bad data and answers its own errors, after the fourth it has a configuration and a log, after the sixth it is
organised in feature modules, and the last two pages give it a contract and a checklist. The pages are meant to be read
in this order, and each one says which next question it opens. If you have a specific problem, jump to its page: each
one starts from the problem and explains what it needs.

- [Validate input with schemas](validate-with-schemas.md): a book needs an ISBN of 13 digits and a year that is not 12.
  Add the rules, filter a list from the query string, and read exactly what a client receives when it breaks them.
- [Answer errors with problem details](map-domain-errors-to-problem-details.md): the ISBN is valid but already on the
  shelf. Answer every error in one standard form, and see what a bug looks like to a client.
- [Configure an application](configure-an-application.md): the same code must run on your laptop, in the tests and on a
  server, with a database password nobody may read. Declare keys, layer them, and see where each value comes from.
- [Log structured records](log-structured-records.md): find out afterwards what happened. Write records with fields,
  tag every record of a request with its id, and keep passwords out of the log.
- [Build an application with feature modules](build-an-application.md): books, authors, statistics. Put each feature in
  its place, let controllers receive their services, and have a wrong assembly refused at boot.
- [Serve and export the contract](serve-and-export-the-contract.md): give your API's exact description to the people who
  call it, lint it, and catch a breaking change before a client does.
- [Before going to production](before-going-to-production.md): the last look. A checklist and a script, from the
  environment to the shutdown, that leads into the next part.

When you can answer these questions, the bookshelf is ready to leave your machine: continue with
[Ship it](../ship-it/index.md) to deliver it, or with [Handle real traffic](../handle-real-traffic/index.md) for what
happens when real clients use your API with forms, files, streams and other services.
