rockspec_format = "3.0"
package = "hecate-security"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-security.git",
}

description = {
  summary = "Authentication (bearer tokens, JWT, sessions), authorisation policies, password hashing.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-http",
  "hecate-json",
  "hecate-kernel",
  "hecate-log",
  "hecate-reactor",
  "luasodium >= 2.4.1, < 2.5",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.security"] = "src/hecate/security/init.lua",
    ["hecate.security.authorisation"] = "src/hecate/security/authorisation.lua",
    ["hecate.security.bearer"] = "src/hecate/security/bearer.lua",
    ["hecate.security.internal.audit"] = "src/hecate/security/internal/audit.lua",
    ["hecate.security.internal.challenge"] = "src/hecate/security/internal/challenge.lua",
    ["hecate.security.internal.copy"] = "src/hecate/security/internal/copy.lua",
    ["hecate.security.internal.jws"] = "src/hecate/security/internal/jws.lua",
    ["hecate.security.jwt"] = "src/hecate/security/jwt.lua",
    ["hecate.security.password"] = "src/hecate/security/password.lua",
    ["hecate.security.principal"] = "src/hecate/security/principal.lua",
    ["hecate.security.session_authentication"] = "src/hecate/security/session_authentication.lua",
    ["hecate.security.session_store"] = "src/hecate/security/session_store.lua",
    ["hecate.security.sessions"] = "src/hecate/security/sessions.lua",
  },
}
