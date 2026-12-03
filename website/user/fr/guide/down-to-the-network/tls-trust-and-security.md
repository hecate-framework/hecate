---
description: Ce que TLS protège et ce qu’il ne protège pas, comment une chaîne de certificats prouve l’identité d’un serveur, pourquoi hecate se fie par défaut au magasin du système d’exploitation, et les protections qui n’ont aucun interrupteur.
order: 5
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# TLS, confiance et sécurité

*Que protège TLS, comment un client décide-t-il de faire confiance à un serveur, et que ne puis-je jamais désactiver ?*

Quand votre programme se connecte à `library.example` par internet, trois choses peuvent mal tourner : quelqu’un écoute
les octets, quelqu’un les modifie, ou quelqu’un répond *en se faisant passer pour* `library.example`. TLS répond aux
trois. Cette page explique comment, en mots simples, puis les choix que Hecate fait pour vous (ADR 0024, accepté le
2026-10-18). Pour l’utiliser, lisez [Client et serveur TLS](tls-client-and-server.md).

## 1. Ce que TLS protège, et ce qu’il ne protège pas

**TLS** (*Transport Layer Security*, [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446) pour la version 1.3) enveloppe un
flux TCP dans une couche qui fait trois promesses :

- **Confidentialité.** Ce que vous envoyez est chiffré : une machine sur le chemin ne voit que du bruit.
- **Intégrité.** Un octet modifié en route est détecté, et la connexion échoue au lieu de le livrer.
- **Authentification.** Le client sait qu’il parle au détenteur d’un *certificat* valide pour le nom qu’il a demandé. (Le
  serveur peut aussi demander un certificat au client : c’est le TLS mutuel.)

Ce que TLS ne protège pas compte autant. La machine sur le chemin voit toujours l’adresse à laquelle vous vous connectez,
le nom que vous demandez (dans le premier message, sauf si des mécanismes supplémentaires le cachent), ainsi que la
taille et le moment de ce que vous échangez. Et une fois les octets déchiffrés chez le serveur, TLS ne dit rien de ce que
le serveur en fait. Un flux TLS n’est pas un serveur sûr ; c’est un *tube* sûr vers un serveur auquel vous avez choisi de
faire confiance.

Dans Hecate, une session TLS est un `TlsStream`, un [flux](../../reference/glossary.md#concurrency) au-dessus d’un autre
flux qu’il possède. Tout ce que dit [le modèle de transport](transport-model.md) s’y applique.

## 2. La poignée de main

Avant qu’un seul octet de votre conversation ne circule, les deux côtés exécutent une **poignée de main** (*handshake*) :
ils s’accordent sur des clés et le serveur prouve qui il est.

```mermaid
sequenceDiagram
    participant C as client
    participant S as serveur
    C->>S: ClientHello (nom du serveur, protocoles, part de clé)
    S->>C: ServerHello (part de clé)
    S->>C: chaîne de certificats et preuve de la clé
    Note over C: vérifie la chaîne, le nom, les dates
    C->>S: finished
    S->>C: finished
    C->>S: octets chiffrés (votre protocole)
    S->>C: octets chiffrés
    C->>S: close_notify
    S->>C: close_notify
```

Remarquez ce que le client envoie en premier : le **nom du serveur** (SNI, [RFC
6066](https://www.rfc-editor.org/rfc/rfc6066)), pour qu’une machine qui sert de nombreux noms sache quel certificat
présenter, et la liste des **protocoles applicatifs** qu’il parle (ALPN, [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301)),
pour que les deux s’accordent sur ce qui vient ensuite (`http/1.1`, ou votre propre `shelf-line`). La seule étape qui
demande de la confiance est la troisième : le client doit décider si le certificat est bon. Cette décision est le sujet
de cette page.

## 3. Comment un client décide : certificats et chaînes

Un **certificat** est une déclaration signée : « cette clé publique appartient à ces noms, entre ces dates ». Le
signataire est une **autorité de certification** (AC). Le serveur détient la clé privée correspondante, donc lui seul peut
prouver qu’il possède le certificat.

Qui se porte garant de l’AC ? Une autre AC au-dessus d’elle, jusqu’à une **racine** que le client tient déjà pour sûre.
La liste des racines auxquelles un client fait confiance est son **magasin de confiance** (*trust store*).

```mermaid
flowchart TD
    R["autorité racine<br/>dans le magasin de confiance"] -->|"signe"| I["autorité intermédiaire"]
    I -->|"signe"| L["certificat du serveur<br/>noms, dates, clé publique"]
    L -->|"le serveur envoie cette chaîne"| C["le client vérifie chaque maillon"]
```

Le client n’accepte un serveur que si tout ce qui suit est vrai :

- **La chaîne.** Chaque certificat est signé par le suivant, et le dernier est une racine du magasin de confiance.
- **Le nom.** Le certificat est valide pour le nom auquel vous vous êtes connecté, ou pour `server_name` ([RFC
  6125](https://www.rfc-editor.org/rfc/rfc6125)). Sans cette vérification, n’importe quel certificat valide pour
  n’importe quel site conviendrait.
- **Les dates.** Le certificat est dans sa période de validité.
- **La révocation**, quand la plateforme la vérifie (section 7).

Le script ci-dessous se connecte de cinq façons à des serveurs locaux et affiche ce que le client a lu à chaque fois. Il
utilise des certificats jetables des tests de `hecate.net`, issus d’une autorité privée :

<!-- example: examples/bookshelf-network/tour/tls_refusals.lua -->
```lua
-- What a client reads when it cannot trust a server, and what it cannot
-- switch off. Repository only: it needs the native TLS module
-- (`lua tools/run.lua build-native net`) and the throwaway certificates of
-- `packages/net/tests/fixtures`: run it from a checkout of the repository.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local tls = require("shelfnet.tls")

--- The reason of the error a client reads, or `nil` when it connected.
local function refusal(port, options)
  options.family, options.system_roots = "inet", false
  local ok, err = pcall(net.connect_tls, "localhost", port, options)
  if ok then
    err:shutdown() -- close_notify, so that the worker sees a clean end
    err:close()
    return nil
  end
  assert(core.is_instance_of(err, net.TlsError))
  ---@cast err any
  return err.context.reason
end

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local port = listener:local_address().port
  local serving = reactor.fork(tls.serve, listener, {}, "server.pem", "server.key")

  -- Each way a client can refuse a server names its reason.
  print(refusal(port, { ca_pem = tls.fixture("other_ca.pem") }))
  -- Prints: untrusted_issuer
  print(refusal(port, { ca_pem = tls.fixture("ca.pem"), server_name = "library.example" }))
  -- Prints: name_mismatch
  print(refusal(port, { ca_pem = tls.fixture("ca.pem"), alpn = { "other" } }))
  -- Prints: alpn_mismatch
  print(refusal(port, { ca_pem = tls.fixture("ca.pem") }))
  -- Prints: nil

  -- A certificate outside its validity period.
  local old <close> = net.listen("127.0.0.1", 0)
  local serving_old = reactor.fork(tls.serve, old, {}, "expired.pem", "expired.key")
  print(refusal(old:local_address().port, { ca_pem = tls.fixture("expired_ca.pem") }))
  -- Prints: expired

  -- A server that hangs up without `close_notify` cannot tell the client that
  -- the answer is complete: the end of the stream is an error, not an end.
  local rude <close> = net.listen("127.0.0.1", 0)
  local config = net.tls.server_config({
    cert_pem = tls.fixture("server.pem"), key_pem = tls.fixture("server.key"),
  })
  reactor.fork(function()
    local peer = net.tls.accept(rude:accept(), config)
    peer:write("OK Dune\n")
    peer:close() -- no `shutdown` first: no close_notify
  end)
  local victim <close> = net.connect_tls("localhost", rude:local_address().port, {
    family = "inet", ca_pem = tls.fixture("ca.pem"), system_roots = false,
  })
  local reader = victim:reader()
  print(reader:read_line())
  -- Prints: OK Dune
  local complete, truncated = pcall(reader.read_line, reader)
  ---@cast truncated any
  print(complete, truncated.context.reason)
  -- Prints: false	truncated

  -- There is no option that skips the verification, and a mistyped one is an
  -- error, not a silent no-op.
  local accepted, err = pcall(net.tls.client_config, { verify = false })
  print(accepted, core.name(err))
  -- Prints: false	ArgumentError

  serving_old:cancel()
  serving:cancel()
end)
```

Lisez les affichages dans l’ordre. `untrusted_issuer` : le client faisait confiance à une autre autorité, donc la chaîne
ne s’achevait pas sur une racine qu’il connaissait. `name_mismatch` : le certificat est pour `localhost`, le client a
demandé `library.example`. `alpn_mismatch` : aucun protocole applicatif en commun. `nil` : la bonne autorité, le bon nom
et le bon protocole ; il s’est connecté. `expired` : les dates. Puis quelque chose qu’aucune vérification ne détecte à
elle seule : un serveur qui a fermé sans le `close_notify` final laisse le client incapable de distinguer une réponse
complète d’une réponse coupée, donc la fin du flux lève `TlsError` avec la raison `truncated` au lieu de renvoyer `nil`.
C’est pourquoi `stream:shutdown()` existe sur les flux TLS, et pourquoi un client termine une conversation avec lui. Le
dernier affichage est le sujet de la section 5.

## 4. À qui un client fait confiance par défaut

Par défaut, Hecate laisse le système d’exploitation décider. `net.connect_tls` et `net.tls.client_config` vérifient le
certificat du serveur avec le vérificateur du système d’exploitation. Sous Windows et macOS, ce sont les services propres
du système d’exploitation qui vérifient la chaîne. Sous Linux, les répertoires de certificats habituels sont lus. Sans
aucune option, un serveur public fonctionne. Le crate Rust qui fournit cela est `rustls-platform-verifier`, employé avec
le fournisseur de cryptographie `ring` ; il ajoute de quatre à sept petits crates par plateforme au module natif.

Deux autres conceptions ont été envisagées et écartées.

- **Ne faire confiance qu’à ce que l’appelant passe dans `ca_pem`.** Cela n’ajoute rien aux dépendances. Mais rien ne
  fonctionne contre un serveur public tant que vous n’avez pas livré un lot d’autorités, et les magasins diffèrent selon
  la plateforme. TLS doit fonctionner d’emblée.
- **Embarquer une liste de racines dans hecate.** La liste est la même partout. Mais elle devient périmée à chaque
  version, et elle ignore ce que l’administrateur de la machine a décidé de croire ou de ne pas croire.

Le magasin du système d’exploitation suit la politique propre de la machine, et un administrateur peut la changer sans
nouvelle version de Hecate.

### Ce qu’ajoute `ca_pem`

`ca_pem` **ajoute** des ancres de confiance au magasin du système. Il sert pour une autorité privée : une racine
d’entreprise, ou l’autorité d’un environnement de test. Les racines du système restent dignes de confiance.
`system_roots = false` retire les racines du système et ne fait confiance qu’à `ca_pem`, dont il a alors besoin. Vous
obtenez un ensemble de confiance fermé, et un vérificateur identique sur chaque plateforme, sans aucune politique du
système d’exploitation. Les tests de Hecate l’emploient pour rester hermétiques, tout comme les scripts de cette partie.

Plus l’ensemble de confiance est large, plus il y a d’autorités qui peuvent se porter garantes de n’importe quel nom. Si
vous ne vous connectez qu’à des services que vous exploitez, préférez `system_roots = false` avec votre propre autorité :
cela rétablit l’ensemble étroit.

### Un magasin vide est une erreur

Si le magasin du système est vide ou incomplet, une poignée de main échoue avec un émetteur inconnu et lève `TlsError`. Il
n’y a aucun repli silencieux sur autre chose. Quand la poignée de main échoue avec la raison `untrusted_issuer` et que le
magasin du système était digne de confiance, le message de l’erreur donne le remède : installer les certificats du
système, ou passer `ca_pem`. Les images Docker de Hecate les installent (`ca-certificates`), de sorte que la valeur par
défaut fonctionne dans un conteneur.

## 5. Ce qui ne peut pas être désactivé

Certaines protections n’ont aucun interrupteur. Une option qui désactiverait la vérification n’existe pas, et en passer
une est une erreur : le dernier affichage du script, `ArgumentError`, est `net.tls.client_config({ verify = false })`.
Les protections qui restent actives sont celles-ci :

- **La vérification elle-même.** Aucune option n’installe un vérificateur qui accepte tous les certificats. Le seul
  vérificateur personnalisé est celui de la plateforme, et `ca_pem` ne fait qu’ajouter des ancres. Des options comme
  `verify` ou `insecure` n’existent pas : les passer lève `ArgumentError`. De même pour une option de serveur passée à
  une configuration de client.
- **La vérification du nom du serveur.** Le certificat doit être valide pour le nom auquel vous vous connectez, ou pour
  `server_name`. C’est vérifié sur les trois plateformes.
- **Le plancher des protocoles.** Hecate emploie les valeurs par défaut de rustls : TLS 1.3 et 1.2. Il n’y a aucune
  option pour activer des versions plus anciennes ou d’autres suites de chiffrement.
- **0-RTT.** Il est désactivé. (Le 0-RTT permet à un client d’envoyer des données dès son tout premier message, au prix
  d’attaques par rejeu.)

Vous pouvez toujours rendre une connexion peu sûre dans votre propre code : vous connecter au mauvais hôte, ou faire
confiance à une autorité privée de façon trop large. La bibliothèque retire l’interrupteur, pas la responsabilité.

## 6. TLS mutuel

Un serveur peut exiger que le client prouve lui aussi qui il est. Côté serveur, `client_ca_pem` nomme l’autorité qui a
signé les certificats des clients ; un client sans certificat valide échoue à la poignée de main. Cela remplace un mot de
passe par un certificat que la clé du client prouve. [Client et serveur TLS](tls-client-and-server.md) en construit un.

## 7. Révocation : reprendre un certificat

Un certificat est valide jusqu’à sa date de fin, mais une clé peut fuiter plus tôt. La **révocation** est la façon dont
une autorité dit « ne faites plus confiance à celui-ci », par **OCSP** (*Online Certificate Status Protocol*, [RFC
6960](https://www.rfc-editor.org/rfc/rfc6960)) ou par des listes, les **CRL**. Qu’un certificat révoqué soit refusé
dépend de la plateforme.

- **Windows et macOS :** le système d’exploitation vérifie la révocation, et peut récupérer l’état par le réseau
  pendant la poignée de main.
- **Linux :** aucune vérification de révocation.
- **`system_roots = false` :** aucune politique du système d’exploitation et aucune entrée-sortie. Il n’y a de
  vérification de révocation sur aucune plateforme.

La récupération sous Windows et macOS a un coût. Un processus Hecate exécute un [réacteur](../../reference/glossary.md#concurrency),
la boucle d’événements qui ordonnance toutes ses [coroutines](../../reference/glossary.md#concurrency). Cet appel réseau
**bloque le réacteur**, et avec lui chaque coroutine du processus, jusqu’à ce que le répondeur réponde ou que le système
abandonne. Les adresses viennent de l’autorité de certification, pas du serveur que vous contactez, donc un serveur ne
peut pas diriger le retard vers une adresse à lui ; une autorité lente peut néanmoins retarder une poignée de main. Si
une poignée de main ne doit jamais bloquer, employez `system_roots = false` et acceptez que la révocation ne soit pas
vérifiée.

Côté serveur, un serveur qui demande des certificats de clients (`client_ca_pem`) n’en vérifie la révocation que si vous
lui donnez des listes dans `client_crl_pem`.

## 8. Une règle de plateforme : 398 jours sous macOS

macOS refuse un certificat de serveur valide plus de 398 jours. Il le fait même quand l’autorité de certification a été
ajoutée avec `ca_pem`, parce que la politique du système d’exploitation s’applique. Les certificats de longue durée d’une
autorité privée échouent donc sous macOS avec la confiance par défaut. Des certificats de courte durée, ou
`system_roots = false`, l’évitent. L’erreur est le texte propre du système : elle signale « not standards compliant », et
`context.reason` peut être absent.

## 9. Ce qui n’est pas encore fourni

- les réglages de reprise de session ;
- la politique d’agrafage OCSP (*OCSP stapling*) ;
- l’actualisation ou la récupération des listes de révocation de certificats ;
- la sélection d’un certificat selon le SNI côté serveur ;
- les détails d’un certificat au-delà des octets DER du certificat du pair ;
- Android (le vérificateur de plateforme y exige un environnement d’exécution Java).

## Pour aller plus loin

- [Client et serveur TLS](tls-client-and-server.md) : la question suivante : écrire le client et le serveur, avec ALPN et
  des certificats de client.
- [Le modèle de transport](transport-model.md) : les règles de flux que respecte un `TlsStream`, et pourquoi `close` ne
  peut pas envoyer `close_notify`.
- [Le modèle HTTP](http-model.md) : HTTPS est du HTTP sur le flux que vous venez de sécuriser.
- [Régler les limites, les délais et TLS du serveur HTTP](../ship-it/http-limits-timeouts-and-tls.md) : les options TLS
  de `http.Server` pour un déploiement.
- Référence : [`hecate.net.tls`](../../reference/net/tls.md), [`TlsError`](../../reference/net/TlsError.md).
