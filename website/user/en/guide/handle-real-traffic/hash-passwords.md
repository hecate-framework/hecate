---
description: Store passwords with hecate.security - hash at sign-up and verify at login with argon2id, answer the same way for an unknown account, raise the cost later, and know the limits.
order: 17
---

# Hash passwords

*The bookshelf wants accounts. What do I store, so that a stolen database does not give the passwords away?*

You store a *password hash*: a string from which the password cannot be read back. `security.PasswordHashing` makes it
with argon2id (RFC 9106), a function that is slow and uses much memory on purpose. Each guess of an attacker costs as
much as your own login.

## Before you start

`hecate.security` is a rock of its own, `hecate-security`. It is not part of the `hecate` rock, and it is not in a
release yet: it arrives with a release after 0.1.0. A project then adds it with `hecate add hecate-security`.

It also needs the libsodium library of the system. [Install hecate](../start/install-hecate.md#libsodium-for-hecatesecurity)
says how to get it on each platform.

## Hash and verify

<!-- example: packages/security/examples/hecate.security.PasswordHashing.lua -->
```lua
-- Password hashing with argon2id: store the hash at sign-up, verify at login.
-- Hashing runs on a pool thread, so it needs the reactor.
local reactor = require("hecate.reactor")
local security = require("hecate.security")

reactor.run(function()
  local hashing = security.PasswordHashing()

  -- Sign-up: keep this string. It carries the salt and the cost.
  local stored = hashing:hash("correct horse battery staple")
  print(stored:match("^%$argon2id%$"))
  -- Prints: $argon2id$

  -- Login.
  print(hashing:verify("correct horse battery staple", stored))
  -- Prints: true
  print(hashing:verify("Tr0ub4dor&3", stored))
  -- Prints: false

  -- An unknown account has no hash: pass nil. The call costs one hash, so
  -- that the time of the answer does not tell which accounts exist.
  print(hashing:verify("anything", nil))
  -- Prints: false

  -- After you raise the cost, make old hashes again at the next login.
  local stronger = security.PasswordHashing({ passes = 3 })
  print(hashing:needs_rehash(stored), stronger:needs_rehash(stored))
  -- Prints: false	true
end)
```

Three calls are enough:

- `hashing:hash(password)` returns the string to store. It is shorter than 128 characters.
- `hashing:verify(password, stored)` answers `true` only for the password of the hash.
- `hashing:needs_rehash(stored)` tells that the hash was made with another cost.

`hash` and `verify` *suspend* the [computation](../../reference/glossary.md#object-model-and-architecture) that calls
them, which is the running coroutine: the work runs on a thread of the
[pool](../concurrency-and-processes/offload-cpu-bound-work.md). The reactor serves other requests meanwhile.

## Do not tell which accounts exist

A login handler has two ways to fail: the account does not exist, or the password is wrong. Both must look the same.

- Send the same status and the same content.
- Call `verify` in both cases, with `stored = nil` for the unknown account. It costs one hash and answers `false`.

A sign-up route usually answers that a name is taken, which does tell that the account exists. Decide whether your
application can accept that.

## Bound the length

A password is at most 4096 bytes. `hash` raises `hecate.core.ArgumentError` for a longer one, and `verify` answers
`false`. Refuse long passwords in the
[schema](../make-it-serious/validate-with-schemas.md), the declaration of the input, so that the client gets a problem
and not a `500`. `max_length` counts characters, and a character takes up to 4 bytes.

## The cost

The default is 2 passes over 64 MiB. `passes` and `memory` (in bytes) change it:

```lua
local hashing = security.PasswordHashing({ passes = 3 })
```

Each hash in progress holds its memory. Only as many run at once as the pool has threads. hecate has no rate limiter:
limit the login attempts yourself, for example at your reverse proxy.

Old hashes keep working after you change the cost. At the next successful login, `needs_rehash` answers `true`: hash
the password again and store the new string.

## Going further

- [Sign users in with sessions](use-sessions.md): the next question, how the user stays signed in.
- [Offload CPU-bound work](../concurrency-and-processes/offload-cpu-bound-work.md): where the hash runs.
- The code reference of [`PasswordHashing`](../../reference/security/index.md).
