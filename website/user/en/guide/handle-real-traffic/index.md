---
description: What happens when real clients use it?
order: 4
---

# Handle real traffic

*What happens when real clients use it?*

The bookshelf works, and its tests pass. Real clients are less polite than tests. They send paths that overlap, forms and
files, JSON written by other systems, files too big to hold in memory. The bookshelf in turn has to call other services,
which are slow, move and fail. This part follows the bookshelf as it meets each of these, one question at a time. It
continues the project of the previous part, as `examples/bookshelf-traffic`.

```mermaid
flowchart TD
    R["Route<br/>which code answers?"] --> S["Serve<br/>a real socket, a clean stop"]
    S --> F["Filter<br/>who is calling?"]
    F --> J["JSON<br/>what changes on the wire?"]
    J --> M["Forms and files<br/>what must I not trust?"]
    M --> T["Streams<br/>content too big to hold"]
    T --> C["Client<br/>another service fails"]
    C --> D["Container<br/>who builds what?"]
    D --> O["Document<br/>for users and for the team"]
```

This part is not meant to be read in one go. Each page answers one question and ends by naming the next. Jump to the one
you have. The order below is the order in which the questions usually come.

- [Route requests](route-requests.md): your routes start to overlap, `/books/export` and `/books/{id}`. Which one wins, what
  does a client read when none fits, and how do you build a URL without writing it twice?
- [Serve HTTP](serve-http.md): a server is only a function called once per request. Put the bookshelf on a real socket, set a
  cookie, see what an error looks like from outside, and stop without cutting a request in flight.
- [Filters](filters.md): protect the writing routes with a bearer token, and let a web page from another site call the API,
  with code that wraps every action instead of living in each one.
- [Encode and decode JSON](encode-and-decode-json.md): a big identifier that keeps its last digits, an empty list that stays a
  list, a `null` that is not an absence, and an error that tells you the line and the column.
- [Handle forms and multipart](handle-forms-and-multipart.md): take a cover image for a book, and learn why the file name and
  the media type the client sends are only claims.
- [Stream HTTP content](stream-http-content.md): export a catalogue of any size and import a file of any size with a memory
  that does not grow.
- [Use the HTTP client](use-the-http-client.md): ask another service about an ISBN, and give each way it can fail a name:
  unknown, too slow, broken, moved, gone.
- [Use the container](use-the-container.md): the lookup needs a client, a URL and a timeout. Let the container build them
  once, give each request its own audit, and refuse a wrong wiring at boot.
- [Use SQL](use-sql.md): keep the books in a database: one pool for many requests, a transaction with savepoints,
  parameters passed safely.
- [Use PostgreSQL](use-postgresql.md), [SQLite](use-sqlite.md), [MySQL and MariaDB](use-mysql.md): connect to your
  database, and know how its values and its errors reach your code.
- [Use Redis](use-redis.md): a cache and a notification when a book changes. Commands, pipelines, transactions and
  subscriptions, and what a cancelled call does to the connection.
- [Use the ORM](use-orm.md): the bookshelf gets authors and books. Map classes to relations without teaching them about the database, write
  the changes of a business transaction at once, and load an association with one query instead of one per book.
- [Migrate the schema](migrate-the-schema.md): change the database schema with reversible migration files, applied in
  order.
- [Hash passwords](hash-passwords.md): the bookshelf gets accounts. What do you store, so that a stolen database does not
  give the passwords away?
- [Sign users in with sessions](use-sessions.md): sign-up, login and logout for a browser.
- [Accept bearer tokens](use-bearer-tokens.md): verify the JSON Web Token a program sends.
- [Authorise requests](authorise-requests.md): require scopes, apply a policy, and declare both in the contract.
- [Document your project](document-your-project.md): build a documentation site for the people who call the API and one for the
  team, with the tool that builds this one.

When your application meets real traffic, continue with [Ship it](../ship-it/index.md): limits, TLS, containers and
several processes.
