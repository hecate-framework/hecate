---
description: Conserver des mots de passe avec hecate.security - calculer l’empreinte à l’inscription et la vérifier à la connexion avec argon2id, répondre de la même façon pour un compte inconnu, augmenter le coût plus tard et connaître les limites.
order: 17
source_hash: 4f9a72b2a3e5c60b
---

# Hacher les mots de passe

*La bibliothèque veut des comptes. Que dois-je conserver, pour qu’une base de données volée ne livre pas les mots de passe ?*

Vous conservez une *empreinte de mot de passe* (*password hash*) : une chaîne dont on ne peut pas relire le mot de passe.
`security.PasswordHashing` la calcule avec argon2id (RFC 9106), une fonction volontairement lente et gourmande en
mémoire. Chaque essai d’un attaquant coûte autant que votre propre connexion.

## Avant de commencer

`hecate.security` est un rock à part, `hecate-security`. Il ne fait pas partie du rock `hecate`, et il n’est pas encore
dans une livraison : il arrive avec une livraison postérieure à la 0.1.0. Un projet l’ajoute alors avec
`hecate add hecate-security`.

Il a aussi besoin de la bibliothèque libsodium du système.
[Installer hecate](../start/install-hecate.md#libsodium-for-hecatesecurity) dit comment l’obtenir sur chaque plateforme.

## Hacher et vérifier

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

Trois appels suffisent :

- `hashing:hash(password)` renvoie la chaîne à conserver. Elle fait moins de 128 caractères.
- `hashing:verify(password, stored)` répond `true` seulement pour le mot de passe de l’empreinte.
- `hashing:needs_rehash(stored)` indique que l’empreinte a été calculée avec un autre coût.

`hash` et `verify` *suspendent* le [calcul](../../reference/glossary.md#object-model-and-architecture) qui les appelle,
c’est-à-dire la coroutine en cours : le travail s’exécute sur un fil du
[groupe de fils](../concurrency-and-processes/offload-cpu-bound-work.md). Pendant ce temps, le réacteur sert d’autres
requêtes.

## Ne pas révéler quels comptes existent

Un gestionnaire de connexion peut échouer de deux façons : le compte n’existe pas, ou le mot de passe est faux. Les deux
doivent avoir la même apparence.

- Envoyez le même statut et le même contenu.
- Appelez `verify` dans les deux cas, avec `stored = nil` pour le compte inconnu. L’appel coûte un hachage et répond
  `false`.

Une route d’inscription répond en général qu’un nom est pris, ce qui révèle que le compte existe. Décidez si votre
application peut l’accepter.

## Borner la longueur

Un mot de passe fait au plus 4096 octets. `hash` lève `hecate.core.ArgumentError` pour un mot de passe plus long, et
`verify` répond `false`. Refusez les mots de passe trop longs dans le
[schéma](../make-it-serious/validate-with-schemas.md), la déclaration de l’entrée, pour que le client reçoive un problème
et non un `500`. `max_length` compte des caractères, et un caractère occupe jusqu’à 4 octets.

## Le coût

Par défaut : 2 passes sur 64 Mio. `passes` et `memory` (en octets) les modifient :

```lua
local hashing = security.PasswordHashing({ passes = 3 })
```

Chaque hachage en cours retient sa mémoire. Il ne s’en exécute à la fois qu’autant que le groupe compte de fils. hecate
n’a pas de limiteur de débit : limitez vous-même les tentatives de connexion, par exemple sur votre proxy inverse.

Les anciennes empreintes restent valables après un changement de coût. À la prochaine connexion réussie, `needs_rehash`
répond `true` : hachez de nouveau le mot de passe et conservez la nouvelle chaîne.

## Pour aller plus loin

- [Connecter les utilisateurs avec des sessions](use-sessions.md) : la question suivante, comment l’utilisateur reste
  connecté.
- [Déporter le travail lié au processeur](../concurrency-and-processes/offload-cpu-bound-work.md) : là où le hachage
  s’exécute.
- La référence de code de [`PasswordHashing`](../../reference/security/index.md).
