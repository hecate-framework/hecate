<!-- Terminology decisions of the French translation. Maintained by the translator-fr agent;
     not a site page (excluded in website/site.lua). Source: docs/glossary.md. -->

# Décisions terminologiques (français)

Règle : l’identifiant de code reste en anglais, en police de code. En prose, le terme français
est donné suivi du terme anglais entre parenthèses et en italique à la première occurrence d’une
page (avec un lien vers le glossaire), puis le terme français seul.

| Terme anglais | Terme français | Remarque |
|---|---|---|
| coroutine | coroutine | |
| reactor | réacteur | « reactor » dans `hecate.reactor`, `reactor.run` (identifiants) |
| future | future (féminin) | |
| fork | `fork` ; « démarrer une coroutine avec `fork` » | verbe de l’API, gardé tel quel |
| spawn | `spawn` ; « lancer / démarrer un processus » | jamais pour une coroutine |
| join | `join` | |
| select | `select` | |
| deadline | échéance | `reactor.deadline` en code ; un instant, ou une durée pour `reactor.deadline` |
| timeout | délai | durée relative ; `handshake_timeout` en code |
| stream | flux | |
| back-pressure | contre-pression | |
| half-close | fermeture partielle | |
| primary | primaire | |
| worker | worker | emprunt usuel, gardé en anglais |
| message pipe | tube de messages | « pipe » seul : tube ; « named pipe » : tube nommé |
| listening strategy | stratégie d’écoute | |
| cancellation | annulation | |
| scope | portée | `reactor.scope` en code |
| ambient context | contexte ambiant | `reactor.with_ambient` et `reactor.ambient` en code |
| ambient binding | liaison ambiante | |
| ambient key | clé ambiante | |
| logger context | contexte du journaliseur | `Logger:with_context` en code |
| bound log fields | champs de journal liés | `log.bind` en code |
| request context | contexte de requête | prévu, pas encore implémenté |
| channel | canal | |
| semaphore, monitor | sémaphore, moniteur | |
| handshake | poignée de main | TLS ; `handshake_timeout` en code |
| callback | rappel | |
| buffer, buffered | tampon, tamponné | |
| poisoned writer | écrivain empoisonné | |
| reader, writer | lecteur, écrivain | classes `BufferedReader`, `BufferedWriter` en code |
| listener | écouteur | |
| peer | pair | classe `Peer` en code |
| trust store, trust anchor | magasin de confiance, ancre de confiance | |
| tuple | n-uplet | |
| identity map | table d’identités | |
| repository | dépôt | |
| refinement type | type raffiné | |
| unit of work | unité de travail | |
| data mapper | data mapper | |
| container | conteneur | |
| filter | filtre | |
| composition root | racine de composition | |
| value object | objet-valeur | |
| computation | calcul | unité en cours d’exécution du planificateur ; jamais « tâche » |
| suspension point, suspend | point de suspension, suspendre | un appel suspendu ne bloque pas le réacteur |
| action | action | méthode ou fonction appelée par une route ; « gestionnaire » seulement pour les gestionnaires d’achèvement d’E/S |
| controller, route module, feature module | contrôleur, module de routes, module fonctionnel | |
| entity | entité | |
| database schema | schéma de base de données | « schéma » seul : déclaration de type (`hecate.schema`) |
| derived table | table dérivée | `relation(query, { alias })` en code |
| common table | table commune | `common_table`, `with` en code ; « expression de table commune » est le terme SQL |
| aggregate | agrégat | `count`, `sum`, ... en code |
| sub-query | sous-requête | `scalar`, `exists`, `in_query` en code |
| bound parameter | paramètre lié | nœud `parameter` ; jamais « paramètre interpolé » |
| constant (of a definition) | constante | nœud `constant` ; le littéral écrit en ligne par le traducteur |
| statement | instruction | `insert`, `update`, `delete` et les définitions ; jamais « requête » |
| evaluator | évaluateur | `hecate.query.Evaluator` en code |
| plan | plan | résultat de `compile` |
| problem details | détails de problème | RFC 9457 ; `hecate.problem` en code |
| service | service | objet enregistré dans le conteneur |
| local stream socket (`PipeStream`) | socket Unix, tube nommé (Windows) | à distinguer du « tube de messages » |
| severity | gravité | RFC 5424 ; option `severity` de `hecate.log.Logger` ; jamais « niveau » ni « sévérité » |
| path template | gabarit de chemin | RFC 6570, sous-ensemble de niveau 1 ; jamais « motif d’URL » |
| route table | table de routes | liste des déclarations compilée au démarrage |
| dot segment | segment point | `.` ou `..` ; RFC 3986 section 3.3 |
| trailing slash | barre oblique finale | option `strict_trailing_slash` du routeur |
| violation | violation (féminin) | un motif de non-conformité avec chemin JSON Pointer, code et message ; `context.violations` en code |
| class-bound schema | schéma lié à une classe | `schema.of(Class)` en code |
| presence set | ensemble de présence | `schema.sent` en code |
| work budget | budget de travail | nombre d’étapes d’un appel ; violation `complexity_limit` ; jamais « délai » |
| sum type, product type | type somme, type produit | `union` et `tagged_union` ; `object` |
| representation (of an instance) | représentation | `Schema:represent` en code ; RFC 9110 |
| minor units | unités mineures | centimes pour l’argent |
| fail-fast | à échec rapide | unions qui s’arrêtent à la première violation |
| validator (internal) | validateur (fonction de validation compilée) | interne à `hecate.schema`, jamais le nom d’un type |
| build (of an instance) | construire (une instance) | `Schema:build` en code ; jamais « hydrater » |
| Representable | Représentable | interface `schema.Representable` en code ; classe dont les instances ont une représentation ; jamais « contrat » |
| represent | représenter | `Schema:represent` en code |
| union (sum type) | union (type somme) | `schema.union` ; à distinguer de l’union relationnelle (`UNION` SQL) |
| test case | cas de test | `test.Case` ; en code, `Case` |
| test suite | suite de tests | les cas d’un fichier de test ; l’unité de rapport |
| fixture | fixture | terme établi, gardé en anglais (« jeu d’essai » seulement en prose, jamais dans l’interface) |
| fake | fake (doublure) | une doublure fonctionnelle d’un service ; jamais « mock » ni « stub » |
| lifecycle methods | méthodes de cycle de vie | `set_up`, `tear_down`, `set_up_case`, `tear_down_case` ; jamais « hooks » |
| property (testing) | propriété | un prédicat qui doit tenir pour toute valeur d’un générateur |
| generator (testing) | générateur | `test.Generator` |
| seed | graine (*seed*) | l’entier qui fixe la suite d’un générateur |
| counterexample | contre-exemple | |
| shrinking | réduction (*shrinking*) | réduire un contre-exemple à un plus petit qui échoue encore |
| line coverage | couverture de lignes | |
| audience | audience | `user` ou `maintainer` ; un arbre de contenu et un site chacune |
| documentation site | site de documentation | construit par `hecate.doc` à partir d’un arbre d’audience |
| generated page | page générée | `generated: true` ; jamais modifiée à la main |
| code reference | référence de code | générée à partir des annotations LuaLS ; jamais « référence d’API » |
| licences page | page des licences | `third-party-licences.md` |
| grace period | période de grâce | `Server:shutdown`, option `grace_timeout` ; à distinguer du délai de purge d’une réponse (`drain_timeout`) |
| environment (deployment) | environnement | `development`, `test`, `production` ; variable `HECATE_ENV` |
| release archive | archive de livraison | `hecate package` |
| origin | origine | schéma, hôte et port d’une URL (RFC 6454) ; clé du pool de connexions du client ; jamais « site » ni « domaine » |
| head | tête (tête de requête, tête de réponse) | ligne de départ et champs jusqu’à la ligne vide (RFC 9112) ; jamais « en-tête », qui désigne un champ ; `head_timeout` en code |
| persistent connection | connexion persistante | RFC 9112 section 9.3 ; « keep-alive » acceptable en prose, entre parenthèses |
| pipelining | pipelining ; verbe : envoyer en pipeline | plusieurs requêtes envoyées sans attendre les réponses, servies dans l’ordre ; jamais « traitement par lots » |
| lease | bail | droit d’utiliser une connexion du pool pour un échange, jusqu’à la lecture ou la fermeture du contenu de la réponse ; jamais « ticket » |
| assertion | assertion | vérification faite par un test ; une assertion qui échoue lève `AssertionFailure` |
| runner | runner | exécute les cas de test, chacun dans son propre réacteur ; gardé tel quel (options du runner) |
| reporter | reporter | consomme les événements d’une exécution : console, TAP, JUnit XML ou lignes JSON ; gardé tel quel |
| user documentation | documentation utilisateur | pages de l’audience `user` ; jamais « documentation publique » |
| maintainer documentation | documentation mainteneur | pages de l’audience `maintainer` ; jamais « documentation interne » |
| guide | guide | page Markdown écrite à la main, par opposition à une page générée |
| API reference | référence d’API | réservé au contrat OpenAPI de l’API HTTP ; jamais pour la référence de code Lua |
| front matter | préambule | métadonnées YAML en tête d’une page |
| plugin (LuaLS) | greffon | jamais « plugin » en prose ; `Lua.runtime.plugin` en code |
| viewer (of the OpenAPI contract) | afficheur | Swagger UI, par exemple |
| roadmap | feuille de route | `docs/roadmap.md` |
| gate (phase gate) | porte | porte de phase ; les « portes » de la CI (`lint`, `typecheck`) |
| layer (of packages) | couche | Fondation, Exécution, Protocole, Framework, Données, Outillage, Méta |
| dispatcher (kernel) | répartiteur | construit à l’étape 4 de `boot` |
| round (benchmark) | tour | exécution de la charge répétée ; médiane et dispersion sur les tours |
| coordinated omission | omission coordonnée (*coordinated omission*) | générateur de charge en boucle ouverte |
| accessor `secrets()` | accesseur | renvoie les chemins à points des clés secrètes |
| contract-first | fondé sur le contrat | « contract-first » gardé entre parenthèses à la première occurrence |
| bookshelf (exemple fil rouge) | étagère de livres ; `bookshelf` en code | jamais « bibliothèque », ambigu avec une bibliothèque logicielle |
| release (GitHub) | livraison | `<version>-<révision>` ; jamais « version » seul, qui désigne `<version>` ; « version préliminaire » pour pre-release |
| checksum | somme de contrôle | le fichier `.sha256` contient l’empreinte (*digest*) |
| drift | dérive | les descriptions d’une API qui cessent de s’accorder avec elle |
| health check | contrôle de santé | route `/health` |
| composition root (dans un projet) | racine de composition | `src/<nom>/init.lua` |
| bookshelf (exemple courant) | la bibliothèque | l’exemple continu du guide ; « bibliothèque » au sens de meuble à livres, jamais de bibliothèque logicielle (« paquet », « module ») ; `bookshelf` en code |
| chain of responsibility | chaîne de responsabilité | liste ordonnée de filtres autour d’une action |
| bearer token | jeton porteur | `Authorization: Bearer` |
| preflight request | requête de contrôle préalable (*preflight*) | CORS ; requête `OPTIONS` du navigateur |
| same-origin policy | politique de même origine | CORS : « partage de ressources entre origines » |
| wildcard (path template) | joker | `{path...}` ; notation propre au routeur |
| radix tree | arbre radix | structure du routeur compilé |
| boundary (multipart) | frontière | séparateur des parties d’un message `multipart/form-data` |
| part (multipart) | partie | `Part`, `request:stream_parts` en code |
| chunk, chunked (transfer coding) | morceau, par morceaux | `Transfer-Encoding: chunked` ; « codage par morceaux » |
| redirect | redirection | `redirects`, `max_redirects` en code |
| pool (of connections) | pool | emprunt usuel, gardé en anglais ; « pool de connexions » |
| lone surrogate | demi-codet isolé (*lone surrogate*) | UTF-16, RFC 8259 |
| decode, encode (JSON) | décoder, encoder | `json.decode`, `json.encode` en code |
| NDJSON | NDJSON (JSON délimité par des sauts de ligne) | un objet JSON par ligne |
| canonical (JSON) | canonique, canonisation | RFC 8785, `canonical = true` en code |
| framing | délimitation des messages (*framing*) | où finit un message dans un flux ; jamais « trame » (réservé aux tubes de messages « à trames ») |
| start line | ligne de départ | RFC 9112 ; fait partie de la tête |
| reason phrase | phrase de raison | RFC 9112 ; le texte après le code d’état |
| chunk, chunked | fragment, `chunked` | `Transfer-Encoding: chunked` reste tel quel en code |
| request smuggling | dissimulation de requêtes (*request smuggling*) | |
| proxy | mandataire | RFC 9110 |
| receive window | fenêtre de réception | TCP |
| round trip | aller-retour | |
| accept loop | boucle d’acceptation | |
| listening socket | socket d’écoute | |
| certificate authority (CA) | autorité de certification (AC) | |
| mutual TLS | TLS mutuel | |
| revocation | révocation | OCSP, CRL gardés tels quels |
| code point | point de code (*code point*) | Unicode |
| normalization form | forme normalisée | NFC, NFD tels quels |
| value class | classe-valeur | `core.value_class` en code ; ses instances sont des objets-valeurs |
| shield (`reactor.shield`) | bouclier | région protégée de l’annulation ; `reactor.shield` en code |
| scheduler | ordonnanceur | la boucle qui reprend les coroutines |
| structured concurrency | concurrence structurée | Sústrik (2016) ; Smith, *nursery* (2018) |
| release (livraison) | livraison (*release*) | une version de l’application construite une fois et copiée en bloc ; `RELEASE` en code |
| reverse proxy | proxy inverse | Caddy, nginx, répartiteur de charge |
| load balancer | répartiteur de charge | |
| rolling reload | rechargement progressif | remplacement des workers un par un ; `SIGHUP`, `Application:reload` |
| graceful shutdown | arrêt en douceur | période de grâce, `grace_timeout` |
| health check, liveness probe | sonde de santé, sonde de vivacité | route `/health` ; « readiness probe » : sonde de disponibilité |
| hand-over (verb: hand over) | transfert ; transférer | glossaire : stratégie `round_robin` ; jamais « passation » |
| spawn (a process) | lancer (*spawn*) | `reactor.spawn` en code ; on garde `fork` pour une coroutine |
| thread pool | groupe de fils | libuv ; `reactor.offload` ; « fil » pour thread |
| same-origin policy, CORS | politique de même origine, CORS | CORS : partage de ressources entre origines |
| trust store, certificate authority | magasin de confiance, autorité de certification (CA) | |
| digest (image) | condensat (*digest*) | `image: name@sha256:...` |
| layer (Docker) | couche | |
| multi-stage build | construction en plusieurs étapes | |
| backlog | file d’attente (*backlog*) | option `backlog` en code |
| slowloris | slowloris | nom propre d’attaque, gardé tel quel |
| notifier | notificateur | service de l’exemple `bookshelf-concurrent` |
| bookshelf (exemple courant) | étagère | « l’étagère » en prose pour l’application et son catalogue en mémoire ; `bookshelf` en code |
| logger | journaliseur | `Logger`, `log.default()` en code |
| record (log) | enregistrement | un message constant et des champs nommés ; « journal » désigne l’ensemble |
| sink (log) | destination (*sink*) | `ConsoleSink`, `JsonLinesSink`, `logging.sinks` en code |
| redaction | masquage | par nom de champ ou par enveloppe `log.Secret` ; `[redacted]` en code |
| secret object, secret file | objet secret, fichier de secret | `reveal()` en code |
| guard | garde | la fonction du noyau qui transforme en réponse ce qui échappe à l’action |
| problem (problem details) | problème (détails de problème) | `hecate.problem.*` en code |
| feature module | module fonctionnel | `hecate.kernel.FeatureModule` en code |
| route module | module de routes | `hecate.routes(name)` en code |
| lifetime, bind | durée de vie, lier | `singleton`, `scoped`, `transient`, `container:bind` en code |
| coercion | coercition | `Schema:coerce` en code |
| finding (lint) | constat | `openapi.lint` |
| breaking (change) | incompatible | `openapi.diff`, drapeau `breaking` en code |
| pattern (Lua) | motif Lua | jamais « expression régulière » ; `pattern` en code |
| See more / Going further / Going deeper / What you have now | Pour en savoir plus / Pour aller plus loin / Pour approfondir / Ce que vous avez maintenant | titres de section des pages du guide |
| configuration | configuration | l’arbre validé dont un processus démarre ; jamais « réglages » |
| key | clé | une entrée de la configuration |
| option | option | un argument d’une fonction ou d’une commande (`--jobs`) |
| setting | non utilisé | dire configuration, clé ou option ; jamais « réglage » ni « paramètre de configuration » ; un nom propre à un produit est gardé (`.vscode/settings.json`) |
| manifest | manifeste | le fichier `hecate.project.lua` |
| project template | gabarit de projet | les fichiers que `hecate new` écrit |
| project script | script de projet | une commande déclarée dans le manifeste ou un fichier Lua du projet, lancé par `hecate run` |
| driver (database) | pilote | `hecate.sql.Driver`, `postgresql.Driver()` en code |
| channel binding (SCRAM) | liaison de canal (*channel binding*) | `SCRAM-SHA-256-PLUS` |
| authentication, authorisation | authentification, autorisation | jamais « login » pour le mécanisme |
| principal | principal | `security.Principal` en code |
| scope (of a principal) | portée | permission nommée (OAuth) ; à distinguer de la portée de la concurrence structurée ; `scopes` en code |
| claim | revendication (*claim*) | RFC 7519 ; `principal.claims` en code |
| policy | politique | option `policy` en code |
| session, session store | session, magasin de sessions | `security.Sessions`, `store` en code |
| password hash, to hash | empreinte de mot de passe ; hacher, hachage | « sel » pour salt |
| verifier, challenge | vérificateur, défi | fonction `verify` ; `WWW-Authenticate` |
| security scheme | schéma de sécurité | OpenAPI ; toujours qualifié, car « schéma » seul désigne une déclaration de type |
