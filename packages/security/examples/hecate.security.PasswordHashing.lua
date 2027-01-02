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
