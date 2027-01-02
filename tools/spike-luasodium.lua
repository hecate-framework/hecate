-- Throwaway check of ADR 0030 (removed with its workflow once the three platforms answered).
local pwhash = require("luasodium.crypto_pwhash")
local auth = require("luasodium.crypto_auth")
local hash = require("luasodium.crypto_hash")
local random = require("luasodium.randombytes")
local sign = require("luasodium.crypto_sign")
local utils = require("luasodium.utils")

local function hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end

assert(hex(hash.crypto_hash_sha256("abc")) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
-- RFC 4231 test case 2, with the key padded to the 32 bytes of libsodium's one-shot API.
assert(#auth.crypto_auth_hmacsha256("what do ya want for nothing?", "Jefe" .. ("\0"):rep(28)) == 32)
assert(hex(auth.crypto_auth_hmacsha256("what do ya want for nothing?", "Jefe" .. ("\0"):rep(28)))
  == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")

local t = os.clock()
local stored = pwhash.crypto_pwhash_str("correct horse", pwhash.crypto_pwhash_OPSLIMIT_INTERACTIVE,
  pwhash.crypto_pwhash_MEMLIMIT_INTERACTIVE)
print("argon2 hash " .. (os.clock() - t) .. " s: " .. stored:sub(1, 30))
assert(stored:find("^%$argon2id%$"))
assert(pwhash.crypto_pwhash_str_verify(stored, "correct horse") == true)
assert(not pwhash.crypto_pwhash_str_verify(stored, "wrong"))
print("needs_rehash", pwhash.crypto_pwhash_str_needs_rehash)

assert(#random.randombytes_buf(32) == 32)
local pk, sk = sign.crypto_sign_keypair()
local sig = sign.crypto_sign_detached("message", sk)
assert(sign.crypto_sign_verify_detached(sig, "message", pk) == true)
assert(not sign.crypto_sign_verify_detached(sig, "messagf", pk))
assert(utils.sodium_memcmp("abc", "abc", 3))
print("luasodium: all checks passed")
