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
| problem details | détails de problème | RFC 9457 ; `hecate.problem` en code |
| service | service | objet enregistré dans le conteneur |
| local stream socket (`PipeStream`) | socket Unix, tube nommé (Windows) | à distinguer du « tube de messages » |
| severity | gravité | RFC 5424 ; option `severity` de `hecate.log.Logger` ; jamais « niveau » ni « sévérité » |
| path template | gabarit de chemin | RFC 6570, sous-ensemble de niveau 1 ; jamais « motif d’URL » |
| route table | table de routes | liste des déclarations compilée au démarrage |
| dot segment | segment point | `.` ou `..` ; RFC 3986 section 3.3 |
| trailing slash | barre oblique finale | politique `trailing_slash` du routeur |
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
