---
description: How do I create my own project?
order: 2
---

# Start

*How do I create my own project?*

You like the idea and want to try it. This part takes you from nothing to a project of your own that runs, answers
requests and has tests. You start from an empty directory and you end with a bookshelf API: books and authors, kept in
memory. The other parts of the guide continue the same bookshelf.

```mermaid
flowchart TD
    I["Install hecate<br/>one executable"] --> F["Create your first project<br/>hecate new, run, call, change"]
    F --> A["Anatomy of a project<br/>what each file is for"]
    A --> E["Everyday commands<br/>the daily loop"]
    E --> T["Test an application<br/>tests that boot it"]
```

Read the five pages in this order. The first one gets the `hecate` command on your machine. The second is the tutorial:
you type every command and edit every file, and you see the result at each step. The third opens the project you made
and says what each part is for. The fourth lists the commands you will use every day. The fifth goes deeper into
tests.

- [Install hecate](install-hecate.md): Install the hecate executable from a release - the archives and how to verify their checksum, the Linux packages (deb, rpm, Arch, Alpine), the Windows zip, the macOS archive, the glibc floor and pre-release versions.
- [Create your first project](your-first-project.md): Start from an empty directory, create a project with hecate new, run it, call it with curl, then turn the generated example into your own bookshelf API and watch the contract follow.
- [Anatomy of a project](anatomy-of-a-project.md): What each file and folder of a hecate project is for, how a request travels through them, which ones you edit, and which ones hecate creates for you.
- [Everyday commands](create-and-run-a-project.md): The commands you use every day on a hecate project - test, serve with a watcher, export and compare the contract, build the documentation and keep the dependencies up to date.
- [Test an application](test-an-application.md): Test an application with hecate.test, write test cases, boot the application with fakes, send requests without a socket, see which routes a test never reached, and check properties over generated values.

When your project runs and you have read these pages, continue with [Make it serious](../make-it-serious/index.md): how
to turn it into an application you can trust.
