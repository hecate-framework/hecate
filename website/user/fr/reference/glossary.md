---
description: Le vocabulaire de hecate, tiré de la littérature académique, et les termes qu’il remplace.
hecate: "0.x"
lua: "5.5"
order: 1
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

<!-- Public version of docs/glossary.md, adapted for the website (the name is never
     capitalised, links point to the repository). Keep it in step with the source. -->
<!-- French version: each term is given in French with its English term in parentheses; the
     English term is the identifier or the reference. Decisions: website/user/fr/glossary-terms.md. -->

# Glossaire

hecate nomme les choses d’après la littérature académique plutôt que d’après les idiomes d’autres
langages ([ADR 0004](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0004-academic-vocabulary.md)).
Ce glossaire est **obligatoire** pour les API publiques, la documentation et le code interne.
Les identifiants et les termes de la colonne « À la place de » restent en anglais.

## Règles {#rules}

1. Préférer le terme établi dans la littérature à un terme popularisé par un langage ou un cadre
   applicatif (`future`, pas `promise` ; `fork`/`join`, pas `spawn`/`all`).
2. **Les normes l’emportent.** Quand une RFC ou une spécification que nous implémentons définit un
   terme, on l’utilise : sémantique HTTP (RFC 9110), détails de problème (RFC 9457), JSON Pointer
   (RFC 6901), gabarits d’URI (RFC 6570), JSON Schema 2020-12, OpenAPI 3.1, SQL.
3. Quand un terme théorique entre en collision avec un sens pratique très répandu (la *sélection*
   de l’algèbre relationnelle face au `SELECT` de SQL), on utilise le terme théorique et on
   documente la correspondance de façon visible (voir « Algèbre relationnelle et SQL »
   ci-dessous).
4. Les identifiants sont en anglais, en `snake_case` pour les fonctions, méthodes, champs et
   modules, en `PascalCase` pour les classes, interfaces et traits.

## Concurrence {#concurrency}

| Terme | Signification | Référence | À la place de |
|---|---|---|---|
| coroutine (*coroutine*) | La coroutine native de Lua, asymétrique et avec pile ; l’unité d’exécution | de Moura & Ierusalimschy, *Revisiting Coroutines* (2009) | fiber, green thread |
| réacteur (*reactor*) | Démultiplexeur d’événements qui distribue la disponibilité ou l’achèvement des entrées-sorties à des gestionnaires | Schmidt, patron *Reactor* (1995) | event loop (acceptable en prose) |
| future (*future*) | Réceptacle d’une valeur produite par un calcul concurrent | Baker & Hewitt (1977) ; Friedman & Wise (1976) | promise, task |
| fork (*fork*) | Démarrer un calcul concurrent, en renvoyant une future | Conway (1963) | spawn, go, launch |
| lancer (*spawn*) | Démarrer un processus du système d’exploitation (`reactor.spawn`) ; jamais une coroutine, qui relève de `fork` | POSIX `posix_spawn` ; ADR 0023 | spawn pour une coroutine |
| join (*join*) | Attendre une ou plusieurs futures | Conway (1963) | await all, gather, Promise.all |
| select (*select*) | Attendre que la première de plusieurs alternatives soit prête | Hoare, CSP (1978) ; Dijkstra, commandes gardées (1975) | race, any |
| échéance (*deadline*) | Borne absolue sur l’achèvement d’un calcul. `reactor.deadline` accepte une échéance sous forme d’instant (`reactor.at`) ou de durée relative | — | timeout, pour un instant |
| délai (*timeout*) | Durée relative, en secondes, qui borne une opération. Une option ou un argument qui ne prend qu’une durée se nomme `…_timeout` (`handshake_timeout`), jamais `…_deadline` | — | deadline, pour une durée |
| flux (*stream*) | Suite ordonnée d’octets lus, écrits et fermés dans l’ordre, sur un fichier, une connexion ou un autre flux | Ritchie, *A Stream Input-Output System* (1984) | socket (pour les transports qui ne sont pas des sockets), channel (un canal transporte des valeurs entre coroutines) |
| contre-pression (*back-pressure*) | Un producteur se suspend tant que son consommateur est plus lent, au lieu de mettre en tampon sans borne | spécification *Reactive Streams* (2015) | throttling, rate limiting |
| fermeture partielle (*half-close*) | Terminer une direction d’une connexion pendant que l’autre reste utilisable (`shutdown`) | RFC 9293, section 3.6 | — |
| primaire (*primary*) | Le processus qui démarre, supervise et, pour certaines stratégies, alimente les workers (dans `test.run_parallel`, le processus qui exécute les fichiers de test dans des workers et rejoue leurs événements) | Buschmann et al., *Pattern-Oriented Software Architecture* vol. 1 (1996), patron Master-Slave | master, coordinator, parent (pour la relation du système d’exploitation, « processus parent » est accepté) |
| worker (*worker*) | Un processus avec son propre réacteur qui fait le travail que lui confie le primaire (il sert des requêtes ; dans `test.run_parallel`, il exécute un fichier de test) ; les workers ne partagent rien | Buschmann et al. (1996), patron Master-Slave | slave, child process (pour la relation du système d’exploitation) |
| tube de messages (*message pipe*) | Une connexion à trames entre deux processus qui transporte des messages sous forme de chaînes et, facultativement, un handle de flux (`reactor.ipc`). À ne pas confondre avec `PipeStream`, un socket de flux local (socket de domaine Unix, tube nommé sous Windows) | POSIX `pipe(2)` ; ADR 0023 | channel (réservé à la communication entre coroutines) |
| transfert (*hand-over*) | Le primaire passe une connexion acceptée à un worker par le tube de messages (stratégie d’écoute `round_robin` ; `hand_over`, `HandOverTarget`, `HandOverListener`) | [ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md) | dispatch, pass, forward |
| pair (*peer*) | L’extrémité distante d’une connexion (`peer_address`) ou d’un tube de messages (`Peer`) | RFC 9293 | remote (dans « remote address »), client (quand le rôle est inconnu) |
| stratégie d’écoute (*listening strategy*) | La façon dont les workers obtiennent leurs connexions : `reuseport` ou `round_robin` ([ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md)) | — | cluster mode |
| calcul (*computation*) | Une unité en cours d’exécution du planificateur : une coroutine démarrée avec `fork` ou `detach`, ou la coroutine principale ; ce que possède une portée et ce que représente une future | `concurrency.md` | task |
| point de suspension (*suspension point*, suspendre) | Un appel où la coroutine en cours cède la main au réacteur : toute opération d’entrée-sortie et toute primitive d’attente de `hecate.reactor` (`join`, `select`, `sleep`, `scope`, `deadline`, opérations sur les canaux et les verrous ; `fork`, `detach`, `with_ambient` et `ambient` exigent seulement une coroutine gérée). Un appel suspendu ne bloque pas le réacteur | `concurrency.md` | blocking, async |
| annulation (*cancellation*) | Demande coopérative d’arrêter un calcul | — | abort, kill |
| portée (*scope*) | Région de concurrence structurée qui possède les calculs démarrés avec `fork` | Sústrik (2016) ; Smith, *nursery* (2018) | task group, nursery |
| contexte ambiant (*ambient context*) | Les liaisons clé-valeur immuables visibles par un calcul en cours et héritées, telles qu’elles sont au moment de l’appel, par les calculs qu’il démarre avec `fork` ou détache (`reactor.with_ambient`, `reactor.ambient`). Une exception au passage explicite, pour des valeurs transversales | [ADR 0025](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0025-ambient-context.md) ; valeurs locales de tâche de Swift ; `ScopedValue` de Java | thread-local, context variable, MDC |
| liaison ambiante (*ambient binding*) | Une clé liée à une valeur pendant l’exécution d’un appel à `with_ambient` ; elle masque une liaison extérieure de la même clé et disparaît quand l’appel rend la main ou lève une erreur | ADR 0025 | — |
| clé ambiante (*ambient key*) | L’identité d’une liaison : toute valeur non nil, par convention une table privée au module, pour que deux paquets ne puissent pas entrer en collision | ADR 0025 | — |
| contexte du journaliseur (*logger context*) | Les champs qu’un `Logger` ajoute à chaque enregistrement (option `context`, `with_context`) ; il l’emporte sur le contexte ambiant | `logging.md` | MDC |
| champs de journal liés (*bound log fields*) | Les champs liés par `log.bind` dans le contexte ambiant, que lit le `context_provider` par défaut d’un journaliseur | `logging.md` ; ADR 0025 | — |
| contexte de requête (*request context*) | Les valeurs liées dans le contexte ambiant autour du service d’une requête : l’identifiant de requête (`kernel`, avec `log.bind`), éventuellement le principal (`security`) et un budget d’échéance ; prévu, pas encore implémenté | ADR 0025 | — |
| canal (*channel*) | Communication de valeurs entre coroutines | Hoare, CSP (1978) | queue (quand elle sert à communiquer) |
| sémaphore (*semaphore*) | Primitive de synchronisation à compteur | Dijkstra (1965) | limiter |
| mutex (*mutex*) | Verrou d’exclusion mutuelle | Dijkstra (1965) | lock (acceptable en prose) |
| moniteur (*monitor*) | Mutex avec variables de condition | Hoare (1974) ; Brinch Hansen (1973) | — |
| condition (*condition*) | Variable de condition attachée à un moniteur | Hoare (1974) | event, signal |

## Modèle objet et architecture {#object-model-and-architecture}

| Terme | Signification | Référence | À la place de |
|---|---|---|---|
| classe (*class*) | Gabarit d’objets au comportement partagé | — | — |
| trait (*trait*) | Ensemble réutilisable de méthodes composé dans une classe, avec résolution explicite des conflits | Schärli, Ducasse, Nierstrasz, Black (2003) | mixin (sauf si des mixins linéarisés sont visés), concern |
| interface (*interface*) | Ensemble de signatures de méthodes requises, dont la conformité est vérifiée | — | protocol (acceptable), contract (réservé aux contrats d’API) |
| finalisation (*finalisation*) | Étape qui résout la composition des traits et la conformité aux interfaces, puis aplatit les membres dans la table de la classe | Schärli et al. (2003) | build, seal, compile |
| conformité (*conformance*) | Une classe fournit chaque méthode qu’exige une interface | — | compliance |
| superclasse (*superclass*) | Classe dont une classe hérite (héritage simple) | — | parent class, base class |
| énumération (*enumeration*) | Ensemble fermé et nommé de valeurs | — | enum |
| chaîne de causes (*cause chain*) | Erreurs liées par `cause`, rendues par `__tostring` | — | — |
| précondition (*precondition*) | Ce que l’appelant d’une opération doit garantir : des arguments valides et un objet dans un état qui permet l’opération. Une précondition rompue est une erreur de programmation et lève une `PreconditionError` : une `ArgumentError` pour un argument faux, une `StateError` pour un objet dans le mauvais état (fermé, déjà en service, non préparé) | Meyer, *Object-Oriented Software Construction* (1988), conception par contrat ; OQ-77 | illegal state, invalid operation (pour une erreur d’état) |
| inversion de contrôle (*inversion of control*) | Le cadre applicatif appelle le code de l’utilisateur | Fowler (2004) | — |
| conteneur (*container*) | Objet qui résout et construit des dépendances | Fowler (2004) | service locator (un anti-patron, pas un synonyme) |
| service (*service*) | Un objet enregistré dans le conteneur et résolu par lui | Fowler (2004) | bean, provider |
| portée de service (*service scope*) | La région dans laquelle un service `scoped` a une seule instance (`Container:open_scope`) ; le noyau en ouvre une par requête sous le nom `request.services`. Pas une portée du réacteur | — | request scope, scope (seul, qui nomme la région de concurrence structurée) |
| action (*action*) | La fonction qui sert une requête : une méthode de contrôleur, une fonction de route, ou la fonction donnée à `http.Server` ; ce que les filtres enveloppent. « Gestionnaire » (*handler*) est réservé aux gestionnaires d’achèvement d’E/S du réacteur | `http-and-routing.md` | handler |
| contrôleur, module de routes, module fonctionnel (*controller, route module, feature module*) | Les deux styles de déclaration de routes (une classe d’actions, ou `hecate.routes(name)`) et le regroupement que fait le noyau en module fonctionnel ([ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md)) | ADR 0006 ; `http-and-routing.md` | router group, blueprint, plugin ; « module » seul, ambigu avec un module Lua |
| chaîne de responsabilité (*chain of responsibility*) | Gestionnaires ordonnés autour d’une action | Gamma et al. (1994) | middleware stack |
| filtre (*filter*) | Un élément de la chaîne autour d’une action | — | middleware |
| racine de composition (*composition root*) | Lieu unique où le graphe d’objets est assemblé | Seemann (2011) | bootstrap file |
| entité (*entity*) | Une classe dont les instances ont une identité et sont persistées par un data mapper | Evans (2003) | model, record |
| objet-valeur (*value object*) | Objet immuable comparé par valeur | Evans (2003) | DTO (quand l’immuabilité est visée) |
| représentation (*representation*) | La forme transférable de l’état d’une ressource | Fielding (2000) ; RFC 9110 | DTO, view model |

## Données {#data}

| Terme | Signification | Référence | À la place de |
|---|---|---|---|
| relation (*relation*) | Ensemble de n-uplets sur un en-tête d’attributs | Codd (1970) | table (dans l’API de l’ORM ; « table » reste correct pour le DDL SQL) |
| n-uplet (*tuple*) | Élément d’une relation | Codd (1970) | row, record |
| attribut (*attribute*) | Composant nommé et typé d’un en-tête | Codd (1970) | column, field (dans les métadonnées de mappage) |
| prédicat (*predicate*) | Condition booléenne sur des n-uplets | Codd (1970) | where clause |
| projection (*projection*, π) | Restriction à un sous-ensemble d’attributs | Codd (1970) | select columns |
| sélection / restriction (*selection / restriction*, σ) | Restriction aux n-uplets qui satisfont un prédicat | Codd (1970) | where / filter |
| jointure (*join*, ⋈) | Combinaison de relations selon un prédicat | Codd (1970) | — |
| data mapper (*data mapper*) | Déplace des données entre des objets et une base de données, en les gardant indépendants | Fowler, *PoEAA* (2002) | — |
| unité de travail (*unit of work*) | Suit les changements pendant une transaction métier et les valide de façon atomique | Fowler, *PoEAA* (2002) | session, entity manager |
| table d’identités (*identity map*) | Garantit que chaque n-uplet est chargé une seule fois par unité de travail | Fowler, *PoEAA* (2002) | cache |
| dépôt (*repository*) | Accès aux agrégats à la manière d’une collection | Evans (2003) ; Fowler (2002) | DAO |
| schéma de base de données (*database schema*) | Les relations, contraintes et index d’une base de données (DDL SQL) ; pas une déclaration de type de `hecate.schema` | ISO/IEC 9075 | schema (seul, dans l’accès aux données) |
| migration (*migration*) | Transformation de schéma versionnée et réversible | — | — |
| pool de connexions (*connection pool*) | Ensemble borné de connexions réutilisables | — | — |

### Algèbre relationnelle et SQL {#relational-algebra-and-sql}

| Algèbre relationnelle (API de hecate) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (aussi `restriction`) | `WHERE ...` |
| `join` | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |

Ce tableau figure en tête des pages de référence `query` et `orm`.

## Types et validation {#types-and-validation}

| Terme | Signification | Référence | À la place de |
|---|---|---|---|
| type raffiné (*refinement type*) | Un type de base restreint par des prédicats (`integer` avec `minimum = 1`) | Freeman & Pfenning (1991) | constrained type, validator |
| type somme / union étiquetée (*sum type / tagged union*) | Valeur qui est exactement l’une de plusieurs variantes | — | discriminated union (acceptable, terme d’OpenAPI) |
| type produit (*product type*) | Enregistrement de composants nommés | — | — |
| coercition (*coercion*) | Conversion d’une entrée textuelle en valeur typée | — | casting, parsing (quand la coercition est visée) |
| schéma (*schema*) | Déclaration d’un type utilisable pour la validation, la coercition et l’émission de contrats | JSON Schema 2020-12 | model, DTO |
| violation (*violation*) | Une raison pour laquelle une valeur n’est pas conforme à un schéma, avec son chemin JSON Pointer, un code et un message ; `validate` les collecte toutes | RFC 6901 | error (pour une raison), failure |
| schéma lié à une classe (*class-bound schema*) | Le schéma d’une classe, renvoyé par son `schema()` de niveau classe et nommé par `schema.of(Class)` ; la classe possède le nom du schéma, et `build` en fabrique une instance | [ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md) | model, DTO |
| ensemble de présence (*presence set*) | Les noms des attributs qui étaient présents dans le contenu à partir duquel une instance a été construite, `null` explicite compris (`schema.sent`) ; il distingue inchangé et effacé dans un PATCH | — | dirty flags, `json.null` comme valeur d’attribut |
| budget de travail (*work budget*) | Le nombre fixe d’étapes qu’un appel à `validate`, `coerce` ou `build` peut dépenser avant de se terminer par une violation `complexity_limit` | — | timeout, pour un nombre d’étapes |
| validateur (*validator*) | La vérification compilée d’un schéma, une fermeture faite à la déclaration qui ajoute des violations ; interne, jamais le nom d’un type ni d’un objet public | — | un synonyme de type raffiné ou de schéma |
| build (*build*) | `Schema:build` : valider un contenu décodé, puis fabriquer l’instance de chaque partie liée à une classe (sans appeler `init`) | — | construct, hydrate, deserialise |
| Représentable (*Representable*) | Interface d’une classe dont les instances ont une représentation, déclarée une fois par le `schema()` de niveau classe que l’interface exige (`schema.Representable`) ; `schema.of` refuse une classe qui ne la déclare pas | Fielding (2000) ; RFC 9110 | DTO, view model |
| représenter (*represent*) | `Schema:represent` : convertir une instance en valeurs simples de sa représentation, pour les encoder en JSON | RFC 9110 | serialise |
| mode à échec rapide (*fail-fast mode*) | Le mode dans lequel un validateur s’arrête à sa première violation et ne construit aucun détail ; une `union` s’en sert pour décider de ses alternatives | — | short-circuit mode |
| unités mineures (*minor units*) | La plus petite unité d’une monnaie (les centimes), tenue dans un entier plutôt que dans une fraction décimale | ISO 4217 | decimals, pour l’argent |
| union (type somme) (*union (sum type)*) | Le constructeur `union` de `schema` est un type somme (`anyOf`) ; ce n’est pas l’`UNION` relationnel du constructeur de requêtes (voir le tableau SQL plus haut), et le contexte dit lequel est visé | JSON Schema 2020-12 section 10.2.1.2 | — |

Les mots-clés de schéma suivent le vocabulaire de JSON Schema 2020-12 en `snake_case` :
`minimum`, `maximum`, `exclusive_minimum`, `multiple_of`, `min_length`, `max_length`, `pattern`,
`format`, `min_items`, `max_items`, `unique_items`, `enum`, `const`.

## HTTP {#http}

Les termes de la RFC 9110 sont utilisés tels que définis : *resource* (ressource),
*representation* (représentation), *method* (méthode), *status code* (code d’état), *field*
(champ d’en-tête), *content* (contenu du message), *media type* (type de média). Les erreurs sont
des *problem details* (détails de problème, RFC 9457 ; `hecate.problem.*` est l’espace de noms). Les paramètres de chemin suivent la syntaxe des gabarits d’URI
(RFC 6570, sous-ensemble de niveau 1).

| Terme | Signification | Source | À la place de |
|---|---|---|---|
| origine (*origin*) | Le schéma, l’hôte et le port d’une URL : la clé du pool de connexions du client et l’unité de la règle de même origine pour les redirections | RFC 6454 ; RFC 9110 section 4.3.1 | site, domaine |
| tête (*head*) | La ligne de départ et les champs d’un message, jusqu’à la ligne vide comprise (une tête de requête, une tête de réponse) | RFC 9112 section 2.1 (« message head ») | header, qui ne nomme un seul champ qu’en prose sur les champs ; preamble |
| connexion persistante (*persistent connection*) | Une connexion gardée ouverte pour plusieurs messages (keep-alive) | RFC 9112 section 9.3 | keep-alive connection (acceptable en prose) |
| pipelining (*pipelining*) | Plusieurs requêtes envoyées sur une connexion sans attendre les réponses, servies dans l’ordre des requêtes | RFC 9112 section 9.3.2 | batching |
| bail (*lease*) | Le droit d’utiliser une connexion d’un pool pour un échange, détenu jusqu’à la lecture ou la fermeture du contenu de la réponse | Gray et Cheriton (1989) | ticket, checkout token |
| gabarit de chemin (*path template*) | Le chemin d’une route avec ses paramètres : segments littéraux, paramètres `{id}` (un segment entier, ou une expression entourée de texte littéral) et un segment générique de dernier segment `{path...}` ; un sous-ensemble du niveau 1 de la RFC 6570 | RFC 6570 section 1.2 | route pattern, URL pattern |
| table de routes (*route table*) | La liste des déclarations de routes qu’un routeur compile au démarrage, et que l’introspection rend | [ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md) | routing table, URL map |
| segment point (*dot segment*) | Un segment de chemin `.` ou `..`, résolu avant le routage | RFC 3986 section 3.3, section 5.2.4 | relative segment |
| période de grâce (*grace period*) | Le temps que `Server:shutdown` laisse aux requêtes en cours pour se terminer avant de les annuler | ADR 0023 | drain timeout (c’est la purge du contenu non lu d’une réponse) |

## Configuration {#configuration}

| Terme | Signification | Référence | À la place de |
|---|---|---|---|
| configuration (*configuration*) | L’arbre clé-valeur immuable et validé avec lequel un processus démarre, fusionné à partir de couches (`hecate.config`) ; son accesseur `secrets()` renvoie les chemins pointés de ses clés secrètes, triés | The Twelve-Factor App, facteur III | settings, options (une table `options` est l’argument d’un appel) |
| couche de configuration (*configuration layer*) | Une source de la fusion, par précédence croissante : valeurs par défaut du schéma, `config/default.lua`, `config/<environment>.lua`, variables d’environnement, fichiers de secrets | — | profile (pour une couche), override |
| environnement (*environment*) | Le nom du profil de déploiement (`development`, `test`, `production`) qui sélectionne `config/<environment>.lua` (`production` par défaut) | facteur III | stage, mode |
| fichier de secret (*secret file*) | Un fichier qui contient la valeur d’une clé secrète, tel qu’une plateforme de conteneurs le monte | — | key file |
| variable d’environnement (*environment variable*) | Une valeur textuelle nommée de l’environnement du processus (`HECATE_DATABASE__PORT`) ; couche 4 de la configuration, son nom dérivé du chemin d’une feuille ; `<PREFIX>_ENV` nomme l’environnement | facteur III | env var, flag |
| feuille (*leaf*) | Une clé déclarée qui n’est pas un `object` : un scalaire, une énumération ou un tableau ; l’unité que peut fournir une variable d’environnement ou un fichier de secret | — | setting, option |
| `Section`, `List` | Les valeurs figées d’une configuration : une `Section` contient un objet ou un dictionnaire, une `List` un tableau (même vide) ; une écriture lève `ConformanceError` | — | table, dict, map (pour l’objet figé) |
| objet secret (*secret object*) | L’enveloppe de la valeur d’une clé secrète (`hecate.log.Secret`, sinon `hecate.config.Secret`) : `tostring` donne `[redacted]` et `reveal()` donne la valeur | — | masked value, sensitive string |
| clés du framework (*framework keys*) | Les clés que toute configuration déclare, `logging.*`, `limits.max_depth`, `errors.expose_details`, `requests.inputs`, `cors.*` et `server.*`, qu’une application ne peut pas redéclarer | — | built-in settings, core options |

## Journalisation {#logging}

Les gravités (*severities*) suivent la RFC 5424 : `emergency`, `alert`, `critical`, `error`, `warning`,
`notice`, `informational`, `debug`.
Une *gravité* est l’urgence d’un enregistrement ; un journaliseur enregistre les gravités au moins aussi urgentes que
son option `severity` (jamais « niveau » ni « seuil »).

Une *gravité nommée* (*named severity*) est une entrée de `logging.severities` : la gravité du journaliseur dont le
`name` est cette clé, appariée exactement (jamais « niveau par journaliseur »).

## Test {#testing}

Termes xUnit (ADR 0008, `docs/architecture/testing.md`) et termes du test fondé sur les propriétés.

| Terme | Signification | Référence | À la place de |
|---|---|---|---|
| cas de test (*test case*) | Une classe dont les méthodes `test_*` sont des tests (`test.Case`) | Meszaros, *xUnit Test Patterns* (2007) | test class, spec |
| suite de tests (*test suite*) | Les cas chargés depuis un fichier de test ; l’unité de rapport (`suite_started`) | Meszaros (2007) | test group |
| fixture (*fixture*) | L’état qu’un test met en place avant de s’exécuter ; dans `test.boot`, les surcharges du conteneur d’une application démarrée | Meszaros (2007) | context, scenario |
| fake (*fake*) | Une doublure fonctionnelle d’un service, liée à la place du vrai dans un test (une doublure de test) | Meszaros (2007) | mock, stub, spy |
| assertion (*assertion*) | Une vérification que fait un test ; une assertion qui échoue lève `AssertionFailure` | Meszaros (2007) | expectation, matcher |
| méthodes de cycle de vie (*lifecycle methods*) | `set_up`, `tear_down`, `set_up_case` et `tear_down_case` d’un cas de test | Meszaros (2007) | hooks, before and after |
| runner (*runner*) | Exécute les cas de test, chaque test dans son propre réacteur, et rapporte des événements | Meszaros (2007) | test harness |
| reporter (*reporter*) | Consomme les événements d’une exécution : console, TAP, JUnit XML ou lignes JSON | Meszaros (2007) | formatter, listener |
| propriété (*property*) | Un prédicat qui doit tenir pour toute valeur qu’un générateur produit | Claessen et Hughes, QuickCheck (2000) | invariant test, fuzz test |
| générateur (*generator*) | Une source de valeurs valides pour un schéma, pilotée par une graine (`test.Generator`) | QuickCheck (2000) | factory, faker |
| graine (*seed*) | L’entier qui fixe la suite d’un générateur | QuickCheck (2000) | random state |
| contre-exemple (*counterexample*) | Une valeur pour laquelle une propriété échoue | QuickCheck (2000) | failing input |
| réduction (*shrinking*) | Réduire un contre-exemple à un plus petit qui échoue encore | QuickCheck (2000) | minimisation, reduction |
| couverture de lignes (*line coverage*) | Les lignes des sources qui se sont exécutées pendant une exécution (`test.LineCoverage`, LCOV) | aucune | code coverage (accepté en prose) |
