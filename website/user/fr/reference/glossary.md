---
description: Le vocabulaire de hecate, tiré de la littérature académique, et les termes qu’il remplace.
order: 1
source_hash: 493a7e65756311bc
---

<!-- Public version of docs/glossary.md, adapted for the website (the name is never
     capitalised, links point to the repository, internal references are dropped, the tables
     are lists). Keep it in step with the source. -->
<!-- French version: each term is given in French with its English term in parentheses; the
     English term is the identifier or the reference. Decisions: website/user/fr/glossary-terms.md. -->

# Glossaire

Cette page dit ce que signifie chaque mot de hecate. Lisez-la quand un terme d’un guide, de la référence de code ou d’un
message d’erreur vous est nouveau, ou quand vous vous demandez pourquoi hecate dit « future » et non « promise ».
Chaque entrée donne la signification, la source du mot et, quand hecate évite un mot répandu, ce qu’il dit à la place.
Les mots sont groupés par thème : allez au thème dans le menu. Les pages du guide expliquent les idées derrière les
mots ; commencez par [Concepts clés](../guide/discover/key-concepts.md) si vous voulez l’image avant le vocabulaire.

hecate nomme les choses d’après la littérature académique plutôt que d’après les idiomes d’autres
langages ([ADR 0004](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0004-academic-vocabulary.md)).
Ce glossaire est **obligatoire** pour les API publiques, la documentation et le code interne. Les identifiants et les
termes de « À la place de » restent en anglais.

## Règles {#rules}

1. Préférer le terme établi dans la littérature à un terme popularisé par un langage ou un cadre
   applicatif (`future`, pas `promise` ; `fork`/`join`, pas `spawn`/`all`).
2. **Les normes l’emportent.** Quand une RFC ou une spécification que nous implémentons définit un
   terme, on l’utilise : sémantique HTTP (RFC 9110), détails de problème (RFC 9457), JSON Pointer
   (RFC 6901), gabarits d’URI (RFC 6570), JSON Schema 2020-12, OpenAPI 3.1, SQL.
3. Quand un terme théorique entre en collision avec un sens pratique très répandu (la *sélection*
   de l’algèbre relationnelle face au `SELECT` de SQL), on utilise le terme théorique et on
   documente la correspondance de façon visible (voir « Algèbre relationnelle et SQL »
   ci-dessous).
4. **Configuration, option, clé ; jamais « setting » (réglage).** La configuration est l’arbre validé avec lequel un
   processus démarre, une clé en est une entrée, une option est un argument d’une fonction ou d’une commande. Le nom
   qu’un produit ou une norme donne à sa propre chose reste tel quel (règle 2). « Expectation » et « hook » ne sont pas
   employés non plus.
5. Les identifiants sont en anglais, en `snake_case` pour les fonctions, méthodes, champs et
   modules, en `PascalCase` pour les classes, interfaces et traits.

## Concurrence {#concurrency}

- **coroutine** (*coroutine*) : la coroutine native de Lua, asymétrique et avec pile ; l’unité d’exécution.
  *Source :* de Moura & Ierusalimschy, *Revisiting Coroutines* (2009). *À la place de :* fiber, green thread.
- **réacteur** (*reactor*) : démultiplexeur d’événements qui distribue la disponibilité ou l’achèvement des
  entrées-sorties à des gestionnaires.
  *Source :* Schmidt, patron *Reactor* (1995). *À la place de :* event loop (acceptable en prose).
- **future** (*future*) : réceptacle d’une valeur produite par un calcul concurrent.
  *Source :* Baker & Hewitt (1977) ; Friedman & Wise (1976). *À la place de :* promise, task.
- **fork** (*fork*) : démarrer un calcul concurrent, en renvoyant une future.
  *Source :* Conway (1963). *À la place de :* spawn, go, launch.
- **lancer** (*spawn*) : démarrer un processus du système d’exploitation (`reactor.spawn`) ; jamais une coroutine, qui
  relève de `fork`.
  *Source :* POSIX `posix_spawn` ; ADR 0023. *À la place de :* spawn pour une coroutine.
- **join** (*join*) : attendre une ou plusieurs futures.
  *Source :* Conway (1963). *À la place de :* await all, gather, Promise.all.
- **select** (*select*) : attendre que la première de plusieurs alternatives soit prête.
  *Source :* Hoare, CSP (1978) ; Dijkstra, commandes gardées (1975). *À la place de :* race, any.
- **échéance** (*deadline*) : borne absolue sur l’achèvement d’un calcul. `reactor.deadline` accepte une échéance sous
  forme d’instant (`reactor.at`) ou de durée relative.
  *À la place de :* timeout, pour un instant.
- **délai** (*timeout*) : durée relative, en secondes, qui borne une opération. Une option ou un argument qui ne prend
  qu’une durée se nomme `…_timeout` (`handshake_timeout`), jamais `…_deadline`.
  *À la place de :* deadline, pour une durée.
- **flux** (*stream*) : suite ordonnée d’octets lus, écrits et fermés dans l’ordre, sur un fichier, une connexion ou un
  autre flux.
  *Source :* Ritchie, *A Stream Input-Output System* (1984). *À la place de :* socket (pour les transports qui ne sont
  pas des sockets), channel (un canal transporte des valeurs entre coroutines).
- **contre-pression** (*back-pressure*) : un producteur se suspend tant que son consommateur est plus lent, au lieu de
  mettre en tampon sans borne.
  *Source :* spécification *Reactive Streams* (2015). *À la place de :* throttling, rate limiting.
- **fermeture partielle** (*half-close*) : terminer une direction d’une connexion pendant que l’autre reste utilisable
  (`shutdown`).
  *Source :* RFC 9293, section 3.6.
- **primaire** (*primary*) : le processus qui démarre, supervise et, pour certaines stratégies, alimente les workers
  (dans `test.run_parallel`, le processus qui exécute les fichiers de test dans des workers et rejoue leurs
  événements).
  *Source :* Buschmann et al., *Pattern-Oriented Software Architecture* vol. 1 (1996), patron Master-Slave.
  *À la place de :* master, coordinator, parent (pour la relation du système d’exploitation, « processus parent » est
  accepté).
- **worker** (*worker*) : un processus avec son propre réacteur qui fait le travail que lui confie le primaire (il sert
  des requêtes ; dans `test.run_parallel`, il exécute un fichier de test) ; les workers ne partagent rien.
  *Source :* Buschmann et al. (1996), patron Master-Slave. *À la place de :* slave, child process (pour la relation du
  système d’exploitation).
- **tube de messages** (*message pipe*) : une connexion à trames entre deux processus qui transporte des messages sous
  forme de chaînes et, facultativement, un handle de flux (`reactor.ipc`). À ne pas confondre avec `PipeStream`, un
  socket de flux local (socket de domaine Unix, tube nommé sous Windows).
  *Source :* POSIX `pipe(2)` ; ADR 0023. *À la place de :* channel (réservé à la communication entre coroutines).
- **transfert** (*hand-over*) : le primaire passe une connexion acceptée à un worker par le tube de messages (stratégie
  d’écoute `round_robin` ; `hand_over`, `HandOverTarget`, `HandOverListener`).
  *Source :* ADR 0023. *À la place de :* dispatch, pass, forward.
- **pair** (*peer*) : l’extrémité distante d’une connexion (`peer_address`) ou d’un tube de messages (`Peer`).
  *Source :* RFC 9293. *À la place de :* remote (dans « remote address »), client (quand le rôle est inconnu).
- **stratégie d’écoute** (*listening strategy*) : la façon dont les workers obtiennent leurs connexions : `reuseport` ou
  `round_robin` ([ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md)).
  *À la place de :* cluster mode.
- **calcul** (*computation*) : une unité en cours d’exécution du planificateur : une coroutine démarrée avec `fork` ou
  `detach`, ou la coroutine principale ; ce que possède une portée et ce que représente une future.
  *À la place de :* task.
- **point de suspension** (*suspension point*, suspendre) : un appel où la coroutine en cours cède la main au réacteur :
  toute opération d’entrée-sortie et toute primitive d’attente de `hecate.reactor` (`join`, `select`, `sleep`, `scope`,
  `deadline`, opérations sur les canaux et les verrous ; `fork`, `detach`, `with_ambient` et `ambient` exigent
  seulement une coroutine gérée). Un appel suspendu ne bloque pas le réacteur.
  *À la place de :* blocking, async.
- **annulation** (*cancellation*) : demande coopérative d’arrêter un calcul.
  *À la place de :* abort, kill.
- **portée** (*scope*) : région de concurrence structurée qui possède les calculs démarrés avec `fork`.
  *Source :* Sústrik (2016) ; Smith, *nursery* (2018). *À la place de :* task group, nursery.
- **contexte ambiant** (*ambient context*) : les liaisons clé-valeur immuables visibles par un calcul en cours et
  héritées, telles qu’elles sont au moment de l’appel, par les calculs qu’il démarre avec `fork` ou détache
  (`reactor.with_ambient`, `reactor.ambient`). Une exception au passage explicite, pour des valeurs transversales.
  *Source :* [ADR 0025](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0025-ambient-context.md) ; valeurs
  locales de tâche de Swift ; `ScopedValue` de Java. *À la place de :* thread-local, context variable, MDC.
- **liaison ambiante** (*ambient binding*) : une clé liée à une valeur pendant l’exécution d’un appel à `with_ambient` ;
  elle masque une liaison extérieure de la même clé et disparaît quand l’appel rend la main ou lève une erreur.
  *Source :* ADR 0025.
- **clé ambiante** (*ambient key*) : l’identité d’une liaison : toute valeur non nil, par convention une table privée au
  module, pour que deux paquets ne puissent pas entrer en collision.
  *Source :* ADR 0025.
- **contexte du journaliseur** (*logger context*) : les champs qu’un `Logger` ajoute à chaque enregistrement (option
  `context`, `with_context`) ; il l’emporte sur le contexte ambiant.
  *À la place de :* MDC.
- **champs de journal liés** (*bound log fields*) : les champs liés par `log.bind` dans le contexte ambiant, que lit le
  `context_provider` par défaut d’un journaliseur.
  *Source :* ADR 0025.
- **contexte de requête** (*request context*) : les valeurs liées dans le contexte ambiant autour du service d’une
  requête : l’identifiant de requête (`kernel`, avec `log.bind`), éventuellement le principal (`security`) et un budget
  d’échéance ; prévu, pas encore implémenté.
  *Source :* ADR 0025.
- **canal** (*channel*) : communication de valeurs entre coroutines.
  *Source :* Hoare, CSP (1978). *À la place de :* queue (quand elle sert à communiquer).
- **sémaphore** (*semaphore*) : primitive de synchronisation à compteur.
  *Source :* Dijkstra (1965). *À la place de :* limiter.
- **mutex** (*mutex*) : verrou d’exclusion mutuelle.
  *Source :* Dijkstra (1965). *À la place de :* lock (acceptable en prose).
- **moniteur** (*monitor*) : mutex avec variables de condition.
  *Source :* Hoare (1974) ; Brinch Hansen (1973).
- **condition** (*condition*) : variable de condition attachée à un moniteur.
  *Source :* Hoare (1974). *À la place de :* event, signal.

## Sécurité {#security}

- **authentification** (*authentication*) : établir de quelle partie vient une requête.
  *Source :* RFC 9110, section 11. *À la place de :* login (comme nom du mécanisme).
- **autorisation** (*authorisation*) : décider si cette partie a le droit de faire ce qu’elle demande.
  *Source :* NIST SP 800-162. *À la place de :* permission check, guard.
- **principal** (*principal*) : l’identité sous laquelle une requête a été authentifiée.
  *À la place de :* user, identity object.
- **portée (d’un principal)** (*scope*) : une permission nommée accordée à un principal. L’autre sens de *portée* est
  celui de la concurrence structurée.
  *Source :* RFC 6749, section 3.3.
- **revendication** (*claim*) : une affirmation sur un principal, telle qu’un jeton la porte.
  *Source :* RFC 7519.
- **politique** (*policy*) : une fonction du principal et de la requête qui accorde ou refuse.
  *Source :* NIST SP 800-162. *À la place de :* rule, voter, guard.
- **session** (*session*) : un état que le serveur conserve pour un principal d’une requête à l’autre, désigné par un
  cookie.
  *Source :* OWASP ASVS V7.

## Modèle objet et architecture {#object-model-and-architecture}

- **classe** (*class*) : gabarit d’objets au comportement partagé.
- **trait** (*trait*) : ensemble réutilisable de méthodes composé dans une classe, avec résolution explicite des
  conflits.
  *Source :* Schärli, Ducasse, Nierstrasz, Black (2003). *À la place de :* mixin (sauf si des mixins linéarisés sont
  visés), concern.
- **interface** (*interface*) : ensemble de signatures de méthodes requises, dont la conformité est vérifiée.
  *À la place de :* protocol (acceptable), contract (réservé aux contrats d’API).
- **finalisation** (*finalisation*) : étape qui résout la composition des traits et la conformité aux interfaces, puis
  aplatit les membres dans la table de la classe.
  *Source :* Schärli et al. (2003). *À la place de :* build, seal, compile.
- **conformité** (*conformance*) : une classe fournit chaque méthode qu’exige une interface.
  *À la place de :* compliance.
- **superclasse** (*superclass*) : classe dont une classe hérite (héritage simple).
  *À la place de :* parent class, base class.
- **énumération** (*enumeration*) : ensemble fermé et nommé de valeurs.
  *À la place de :* enum.
- **chaîne de causes** (*cause chain*) : erreurs liées par `cause`, rendues par `__tostring`.
- **précondition** (*precondition*) : ce que l’appelant d’une opération doit garantir : des arguments valides et un objet
  dans un état qui permet l’opération. Une précondition rompue est une erreur de programmation et lève une
  `PreconditionError` : une `ArgumentError` pour un argument faux, une `StateError` pour un objet dans le mauvais état
  (fermé, déjà en service, non préparé).
  *Source :* Meyer, *Object-Oriented Software Construction* (1988), conception par contrat. *À la place de :* illegal
  state, invalid operation (pour une erreur d’état).
- **inversion de contrôle** (*inversion of control*) : le cadre applicatif appelle le code de l’utilisateur.
  *Source :* Fowler (2004).
- **conteneur** (*container*) : objet qui résout et construit des dépendances.
  *Source :* Fowler (2004). *À la place de :* service locator (un anti-patron, pas un synonyme).
- **service** (*service*) : un objet enregistré dans le conteneur et résolu par lui.
  *Source :* Fowler (2004). *À la place de :* bean, provider.
- **portée de service** (*service scope*) : la région dans laquelle un service `scoped` a une seule instance
  (`Container:open_scope`) ; le noyau en ouvre une par requête sous le nom `request.services`. Pas une portée du
  réacteur.
  *À la place de :* request scope, scope (seul, qui nomme la région de concurrence structurée).
- **action** (*action*) : la fonction qui sert une requête : une méthode de contrôleur, une fonction de route, ou la
  fonction donnée à `http.Server` ; ce que les filtres enveloppent. « Gestionnaire » (*handler*) est réservé aux
  gestionnaires d’achèvement d’E/S du réacteur.
  *À la place de :* handler.
- **contrôleur, module de routes, module fonctionnel** (*controller, route module, feature module*) : les deux styles de
  déclaration de routes (une classe d’actions, ou `hecate.routes(name)`) et le regroupement que fait le noyau en module
  fonctionnel ([ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md)).
  *Source :* ADR 0006. *À la place de :* router group, blueprint, plugin ; « module » seul, ambigu avec un module Lua.
- **chaîne de responsabilité** (*chain of responsibility*) : gestionnaires ordonnés autour d’une action.
  *Source :* Gamma et al. (1994). *À la place de :* middleware stack.
- **filtre** (*filter*) : un élément de la chaîne autour d’une action.
  *À la place de :* middleware.
- **racine de composition** (*composition root*) : lieu unique où le graphe d’objets est assemblé.
  *Source :* Seemann (2011). *À la place de :* bootstrap file.
- **entité** (*entity*) : une classe dont les instances ont une identité et sont persistées par un data mapper.
  *Source :* Evans (2003). *À la place de :* model, record.
- **objet-valeur** (*value object*) : objet immuable comparé par valeur.
  *Source :* Evans (2003). *À la place de :* DTO (quand l’immuabilité est visée).
- **représentation** (*representation*) : la forme transférable de l’état d’une ressource.
  *Source :* Fielding (2000) ; RFC 9110. *À la place de :* DTO, view model.

## Données {#data}

- **relation** (*relation*) : ensemble de n-uplets sur un en-tête d’attributs.
  *Source :* Codd (1970). *À la place de :* table (dans l’API de l’ORM ; « table » reste correct pour le DDL SQL).
- **n-uplet** (*tuple*) : élément d’une relation.
  *Source :* Codd (1970). *À la place de :* row, record.
- **attribut** (*attribute*) : composant nommé et typé d’un en-tête.
  *Source :* Codd (1970). *À la place de :* column, field (dans les métadonnées de mappage).
- **prédicat** (*predicate*) : condition booléenne sur des n-uplets.
  *Source :* Codd (1970). *À la place de :* where clause.
- **projection** (*projection*, π) : restriction à un sous-ensemble d’attributs.
  *Source :* Codd (1970). *À la place de :* select columns.
- **sélection / restriction** (*selection / restriction*, σ) : restriction aux n-uplets qui satisfont un prédicat.
  *Source :* Codd (1970). *À la place de :* where / filter.
- **jointure** (*join*, ⋈) : combinaison de relations selon un prédicat.
  *Source :* Codd (1970).
- **table dérivée** (*derived table*) : une requête devenue relation par un alias, `relation(query, { alias })` ; ses attributs
  gardent les noms que la requête donne et sont qualifiés par l’alias.
  *Source :* ISO/IEC 9075-2 (derived table) ; Codd (1970), renommage. *À la place de :* inline view, subquery in `FROM`.
- **table commune** (*common table*) : une requête nommée, définie à part de son emploi, qu’une autre requête lit comme une
  relation (`common_table`, `with`) ; une table récursive déclare les noms de ses attributs et `query` ne l’évalue jamais.
  *Source :* ISO/IEC 9075-2 (with clause). *À la place de :* CTE (comme nom ; « common table expression » est le terme SQL).
- **agrégat** (*aggregate*) : valeur calculée sur les n-uplets d’un groupe, ou de toute l’entrée sans groupement (`count`,
  `sum`, `average`, `minimum`, `maximum`) ; refusé dans une sélection, une condition de jointure et une clé de groupement.
  *Source :* ISO/IEC 9075-2 (set function). *À la place de :* aggregation function, aggregate function.
- **sous-requête** (*sub-query*) : requête employée comme valeur ou comme prédicat à l’intérieur d’une autre (`scalar`,
  `exists`, `in_query`) ; elle peut lire les attributs de la requête qui l’entoure.
  *Source :* ISO/IEC 9075-2 (subquery). *À la place de :* nested select, inner query.
- **paramètre lié** (*bound parameter*) : littéral qu’une instruction porte à part de son texte : un nœud `parameter` qu’un
  traducteur lie, dans l’ordre qu’il documente, et que le pilote envoie, jamais écrit dans le texte
  ni échappé.
  *Source :* ISO/IEC 9075-2 (dynamic parameter). *À la place de :* valeur interpolée ; placeholder (pour la marque dans le texte).
- **constante** (*constant*) : le littéral d’une définition de schéma de base de données (une valeur par défaut, une
  vérification) : une définition ne lie rien, donc `query` valide la valeur et le traducteur l’écrit en ligne, échappée.
  *Source :* ISO/IEC 9075-2 (default clause, check constraint). *À la place de :* literal, bound value (dans une définition).
- **instruction** (*statement*) : nœud qui modifie les données (`insert`, `update`, `delete`) ou le schéma de base de données
  (une définition) ; ce n’est pas une requête : aucun opérateur, jointure, sous-requête ni table commune ne l’accepte, et
  `statement:check()` la refuse tant qu’elle est incomplète.
  *Source :* ISO/IEC 9075-2. *À la place de :* command ; query (pour une instruction qui modifie des données).
- **évaluateur** (*evaluator*) : ce qui transforme un arbre en quelque chose d’exécutable (`hecate.query.Evaluator`) : un
  traducteur SQL, plus tard un évaluateur sur des listes ; il se nomme, déclare ses `capabilities()`, dit ce qu’il prend en
  charge (`supports`) et compile (`compile`) un arbre en plan.
  *Source :* [ADR 0036](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0036-query-evaluators.md).
  *À la place de :* engine, driver ; « traducteur » reste correct pour les évaluateurs SQL.
- **plan** (*plan*) : résultat immuable de `compile` : les valeurs liées dans l’ordre où l’évaluateur les lie et ce dont l’évaluateur a
  besoin pour les exécuter (pour SQL, le texte ; sur des listes, une chaîne de fermetures) ; compilé une fois, exécuté
  plusieurs fois.
  *Source :* [ADR 0036](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0036-query-evaluators.md).
  *À la place de :* prepared statement (en général), query (pour le résultat).
- **data mapper** (*data mapper*) : déplace des données entre des objets et une base de données, en les gardant
  indépendants.
  *Source :* Fowler, *PoEAA* (2002).
- **unité de travail** (*unit of work*) : suit les changements pendant une transaction métier et les valide de façon
  atomique.
  *Source :* Fowler, *PoEAA* (2002). *À la place de :* session, entity manager.
- **table d’identités** (*identity map*) : garantit que chaque n-uplet est chargé une seule fois par unité de travail.
  *Source :* Fowler, *PoEAA* (2002). *À la place de :* cache.
- **dépôt** (*repository*) : accès aux agrégats à la manière d’une collection.
  *Source :* Evans (2003) ; Fowler (2002). *À la place de :* DAO.
- **schéma de base de données** (*database schema*) : les relations, contraintes et index d’une base de données
  (DDL SQL) ; pas une déclaration de type de `hecate.schema`.
  *Source :* ISO/IEC 9075. *À la place de :* schema (seul, dans l’accès aux données).
- **migration** (*migration*) : transformation versionnée et réversible du schéma de base de données.
- **pool de connexions** (*connection pool*) : ensemble borné de connexions réutilisables.

### Algèbre relationnelle et SQL {#relational-algebra-and-sql}

| Algèbre relationnelle (API de hecate) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (aussi `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

Ce tableau figure en tête des pages de référence `query` et `orm`.

## Types et validation {#types-and-validation}

- **type raffiné** (*refinement type*) : un type de base restreint par des prédicats (`integer` avec `minimum = 1`).
  *Source :* Freeman & Pfenning (1991). *À la place de :* constrained type, validator.
- **type somme / union étiquetée** (*sum type / tagged union*) : valeur qui est exactement l’une de plusieurs variantes.
  *À la place de :* discriminated union (acceptable, terme d’OpenAPI).
- **type produit** (*product type*) : enregistrement de composants nommés.
- **coercition** (*coercion*) : conversion d’une entrée textuelle en valeur typée.
  *À la place de :* casting, parsing (quand la coercition est visée).
- **schéma** (*schema*) : déclaration d’un type utilisable pour la validation, la coercition et l’émission de contrats.
  *Source :* JSON Schema 2020-12. *À la place de :* model, DTO.
- **violation** (*violation*) : une raison pour laquelle une valeur n’est pas conforme à un schéma, avec son chemin
  JSON Pointer, un code et un message ; `validate` les collecte toutes.
  *Source :* RFC 6901. *À la place de :* error (pour une raison), failure.
- **schéma lié à une classe** (*class-bound schema*) : le schéma d’une classe, renvoyé par son `schema()` de niveau
  classe et nommé par `schema.of(Class)` ; la classe possède le nom du schéma, et `build` en fabrique une instance.
  *Source :* [ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md).
  *À la place de :* model, DTO.
- **ensemble de présence** (*presence set*) : les noms des attributs qui étaient présents dans le contenu à partir
  duquel une instance a été construite, `null` explicite compris (`schema.sent`) ; il distingue inchangé et effacé dans
  un PATCH.
  *À la place de :* dirty flags, `json.null` comme valeur d’attribut.
- **budget de travail** (*work budget*) : le nombre fixe d’étapes qu’un appel à `validate`, `coerce` ou `build` peut
  dépenser avant de se terminer par une violation `complexity_limit`.
  *À la place de :* timeout, pour un nombre d’étapes.
- **validateur** (*validator*) : la vérification compilée d’un schéma, une fermeture faite à la déclaration qui ajoute
  des violations ; interne, jamais le nom d’un type ni d’un objet public.
  *À la place de :* un synonyme de type raffiné ou de schéma.
- **build** (*build*) : `Schema:build` : valider un contenu décodé, puis fabriquer l’instance de chaque partie liée à
  une classe (sans appeler `init`).
  *À la place de :* construct, hydrate, deserialise.
- **Représentable** (*Representable*) : interface d’une classe dont les instances ont une représentation, déclarée une
  fois par le `schema()` de niveau classe que l’interface exige (`schema.Representable`) ; `schema.of` refuse une
  classe qui ne la déclare pas.
  *Source :* Fielding (2000) ; RFC 9110. *À la place de :* DTO, view model.
- **représenter** (*represent*) : `Schema:represent` : convertir une instance en valeurs simples de sa représentation,
  pour les encoder en JSON.
  *Source :* RFC 9110. *À la place de :* serialise.
- **mode à échec rapide** (*fail-fast mode*) : le mode dans lequel un validateur s’arrête à sa première violation et ne
  construit aucun détail ; une `union` s’en sert pour décider de ses alternatives.
  *À la place de :* short-circuit mode.
- **unités mineures** (*minor units*) : la plus petite unité d’une monnaie (les centimes), tenue dans un entier plutôt
  que dans une fraction décimale.
  *Source :* ISO 4217. *À la place de :* decimals, pour l’argent.
- **union (type somme)** (*union (sum type)*) : le constructeur `union` de `schema` est un type somme (`anyOf`) ; ce
  n’est pas l’`UNION` relationnel du constructeur de requêtes (voir le tableau SQL plus haut), et le contexte dit
  lequel est visé.
  *Source :* JSON Schema 2020-12 section 10.2.1.2.

Les mots-clés de schéma suivent le vocabulaire de JSON Schema 2020-12 en `snake_case` : `minimum`,
`maximum`, `exclusive_minimum`, `multiple_of`, `min_length`, `max_length`, `pattern`,
`format`, `min_items`, `max_items`, `unique_items`, `enum`, `const`.

## HTTP {#http}

Les termes de la RFC 9110 sont utilisés tels que définis : *resource* (ressource),
*representation* (représentation), *method* (méthode), *status code* (code d’état), *field*
(champ d’en-tête), *content* (contenu du message), *media type* (type de média).
Les erreurs sont des *problem details* (détails de problème, RFC 9457 ; `hecate.problem.*` est l’espace de noms). Les
paramètres de chemin suivent la syntaxe des gabarits d’URI (RFC 6570, sous-ensemble de niveau 1).

- **origine** (*origin*) : le schéma, l’hôte et le port d’une URL : la clé du pool de connexions du client et l’unité de
  la règle de même origine pour les redirections.
  *Source :* RFC 6454 ; RFC 9110 section 4.3.1. *À la place de :* site, domaine.
- **tête** (*head*) : la ligne de départ et les champs d’un message, jusqu’à la ligne vide comprise (une tête de
  requête, une tête de réponse).
  *Source :* RFC 9112 section 2.1 (« message head »). *À la place de :* header (le mot ne nomme un seul champ qu’en
  prose sur les champs), preamble.
- **connexion persistante** (*persistent connection*) : une connexion gardée ouverte pour plusieurs messages
  (keep-alive).
  *Source :* RFC 9112 section 9.3. *À la place de :* keep-alive connection (acceptable en prose).
- **pipelining** (*pipelining*) : plusieurs requêtes envoyées sur une connexion sans attendre les réponses, servies dans
  l’ordre des requêtes.
  *Source :* RFC 9112 section 9.3.2. *À la place de :* batching.
- **bail** (*lease*) : le droit d’utiliser une connexion d’un pool pour un échange, détenu jusqu’à la lecture ou la
  fermeture du contenu de la réponse.
  *Source :* Gray et Cheriton (1989). *À la place de :* ticket, checkout token.
- **gabarit de chemin** (*path template*) : le chemin d’une route avec ses paramètres : segments littéraux, paramètres
  `{id}` (un segment entier, ou une expression entourée de texte littéral) et un segment générique de dernier segment
  `{path...}` ; un sous-ensemble du niveau 1 de la RFC 6570.
  *Source :* RFC 6570 section 1.2. *À la place de :* route pattern, URL pattern.
- **table de routes** (*route table*) : la liste des déclarations de routes qu’un routeur compile au démarrage, et que
  l’introspection rend.
  *Source :* [ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md).
  *À la place de :* routing table, URL map.
- **segment point** (*dot segment*) : un segment de chemin `.` ou `..`, résolu avant le routage.
  *Source :* RFC 3986 section 3.3, section 5.2.4. *À la place de :* relative segment.
- **période de grâce** (*grace period*) : le temps que `Server:shutdown` laisse aux requêtes en cours pour se terminer
  avant de les annuler.
  *Source :* [ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md).
  *À la place de :* drain timeout (c’est la purge du contenu non lu d’une réponse).

## Configuration {#configuration}

- **configuration** (*configuration*) : l’arbre clé-valeur immuable et validé avec lequel un processus démarre,
  fusionné à partir de couches (`hecate.config`) ; son accesseur `secrets()` renvoie les chemins à points de ses clés
  secrètes, triés.
  *Source :* The Twelve-Factor App, facteur III. *À la place de :* settings, options (une table `options` est
  l’argument d’un appel).
- **couche de configuration** (*configuration layer*) : une source de la fusion, par précédence croissante : valeurs par
  défaut du schéma, `config/default.lua`, `config/<environment>.lua`, variables d’environnement, fichiers de secrets.
  *À la place de :* profile (pour une couche), override.
- **environnement** (*environment*) : le nom du profil de déploiement (`development`, `test`, `production`) qui
  sélectionne `config/<environment>.lua` (`production` par défaut).
  *Source :* facteur III. *À la place de :* stage, mode.
- **fichier de secret** (*secret file*) : un fichier qui contient la valeur d’une clé secrète, tel qu’une plateforme de
  conteneurs le monte.
  *À la place de :* key file.
- **variable d’environnement** (*environment variable*) : une valeur textuelle nommée de l’environnement du processus
  (`HECATE_DATABASE__PORT`) ; couche 4 de la configuration, son nom dérivé du chemin d’une feuille ; `<PREFIX>_ENV`
  nomme l’environnement.
  *Source :* facteur III. *À la place de :* env var, flag.
- **feuille** (*leaf*) : une clé déclarée qui n’est pas un `object` : un scalaire, une énumération ou un tableau ;
  l’unité que peut fournir une variable d’environnement ou un fichier de secret.
  *À la place de :* setting, option.
- **`Section`, `List`** : les valeurs figées d’une configuration : une `Section` contient un objet ou un dictionnaire,
  une `List` un tableau (même vide) ; une écriture lève `ConformanceError`.
  *À la place de :* table, dict, map (pour l’objet figé).
- **objet secret** (*secret object*) : l’enveloppe de la valeur d’une clé secrète (`hecate.log.Secret`, sinon
  `hecate.config.Secret`) : `tostring` donne `[redacted]` et `reveal()` donne la valeur.
  *À la place de :* masked value, sensitive string.
- **clés du framework** (*framework keys*) : les clés que toute configuration déclare, `logging.*`, `limits.max_depth`,
  `errors.expose_details`, `requests.inputs`, `server.*` et `cors.*`, qu’une application ne peut pas redéclarer.
  *À la place de :* built-in settings, core options.

## Documentation {#documentation}

- **audience** (*audience*) : le genre de lecteur pour lequel un site de documentation est écrit : `user` ou
  `maintainer`. Chaque audience est un arbre de contenu à elle, `<guides_dir>/<audience>/`, construit en un site de
  documentation à lui ; une page n’a pas de clé d’audience, son audience est l’arbre dans lequel elle se trouve. Un
  second axe à côté du type Diátaxis, qui range les pages selon ce qu’elles font pour le lecteur.
  *Source :* Diátaxis. *À la place de :* persona, role, level.
- **documentation utilisateur** (*user documentation*) : les pages de l’audience `user` : comment construire, exécuter
  et exploiter une application sur l’API publique, avec les concepts et les points d’extension publics qui aident. Le
  « utilisateur » est ici le lecteur de la documentation de l’application, distinct de la personne qui écrit un projet
  hecate (qui est mainteneur de ce projet).
  *À la place de :* end-user documentation, public documentation.
- **documentation mainteneur** (*maintainer documentation*) : les pages de l’audience `maintainer` : comment modifier
  hecate ou le projet lui-même (architecture, ADR, internes, CI et livraison, la référence des modules `*.internal`).
  *À la place de :* internal documentation, developer documentation, contributor docs.
- **guide** (*guide*) : une page Markdown écrite à la main d’un arbre de contenu
  (`<guides_dir>/<audience>/<locale>/*.md`), par opposition à une page générée. C’est son origine qui est visée, pas son
  type Diátaxis (tutoriel, guide pratique, explication, référence).
  *À la place de :* doc page (pour une page écrite à la main), manual.
- **site de documentation** (*documentation site*) : le site statique que `hecate.doc` construit à partir d’un arbre
  d’audience (`<guides_dir>/<audience>/`) dans son propre répertoire, `<out>/<audience>/` : deux audiences font deux
  sites de documentation, jamais un site en deux parties. Le « site » n’est ici jamais une origine, qui est le schéma,
  l’hôte et le port d’une URL.
  *À la place de :* docs site, website (le site web est `website/`, le site de documentation du framework), portal.
- **page générée** (*generated page*) : une page que `hecate.doc` écrit dans l’arbre de contenu et marque comme générée
  (`generated: true`, un commentaire d’en-tête) ; elle n’est jamais modifiée à la main et est remplacée à chaque
  construction.
  *À la place de :* auto-generated doc, stub.
- **page des licences** (*licences page*) : la page générée `third-party-licences.md` qui liste les rocks d’un arbre
  installé avec leurs licences et ce que le site embarque (`licences_page`).
  *À la place de :* credits page, NOTICE page, attributions.
- **complexité en temps, complexité en espace** (*time complexity, space complexity*) : le nombre asymptotique d’étapes, et de mémoire, dont une fonction a besoin en fonction de grandeurs que l’appelant voit (arguments, résultats). Chaque fonction publique les indique dans un bloc de complexité à la fin de sa documentation, au pire cas sauf qualificatif `amortised` ou `expected` ; le travail d’un système externe et le corps d’un rappel ne sont pas comptés.
- **référence de code** (*code reference*) : la référence des modules, classes et fonctions Lua générée à partir des
  annotations LuaLS (`reference/<package_name>/`) ; elle documente du code Lua et aucune route HTTP.
  *Source :* ADR 0012. *À la place de :* API docs, API reference.
- **référence d’API** (*API reference*) : réservée à la référence de l’API HTTP, qui est le contrat OpenAPI :
  `hecate.doc` n’en produit pas (le contrat est servi par `openapi` et un afficheur relève du montage de l’utilisateur).
  *Source :* OpenAPI 3.1 ; ADR 0012 (amendé le 2026-11-19), ADR 0022. *À la place de :* code reference (pour du code
  Lua).

## Journalisation {#logging}

Les gravités (*severities*) suivent la RFC 5424 : `emergency`, `alert`, `critical`, `error`, `warning`,
`notice`, `informational`, `debug`.
Une *gravité* est l’urgence d’un enregistrement ; un journaliseur enregistre les gravités au moins aussi urgentes que
son option `severity` (jamais « niveau » ni « seuil »).

Une *gravité nommée* (*named severity*) est une entrée de `logging.severities` : la gravité du journaliseur dont le
`name` est cette clé, appariée exactement (jamais « niveau par journaliseur »).

## Test {#testing}

Termes xUnit (ADR 0008, `docs/architecture/testing.md`) et termes du test fondé sur les propriétés.

- **cas de test** (*test case*) : une classe dont les méthodes `test_*` sont des tests (`test.Case`).
  *Source :* Meszaros, *xUnit Test Patterns* (2007). *À la place de :* test class, spec.
- **suite de tests** (*test suite*) : les cas chargés depuis un fichier de test ; l’unité de rapport (`suite_started`).
  *Source :* Meszaros (2007). *À la place de :* test group.
- **fixture** (*fixture*) : l’état qu’un test met en place avant de s’exécuter ; dans `test.boot`, les surcharges du
  conteneur d’une application démarrée.
  *Source :* Meszaros (2007). *À la place de :* context, scenario.
- **fake** (*fake*) : une doublure fonctionnelle d’un service, liée à la place du vrai dans un test (une doublure de
  test).
  *Source :* Meszaros (2007). *À la place de :* mock, stub, spy.
- **assertion** (*assertion*) : une vérification que fait un test ; une assertion qui échoue lève `AssertionFailure`.
  *Source :* Meszaros (2007). *À la place de :* expectation, matcher.
- **méthodes de cycle de vie** (*lifecycle methods*) : `set_up`, `tear_down`, `set_up_case` et `tear_down_case` d’un cas
  de test.
  *Source :* Meszaros (2007). *À la place de :* hooks, before and after.
- **runner** (*runner*) : exécute les cas de test, chaque test dans son propre réacteur, et rapporte des événements.
  *Source :* Meszaros (2007). *À la place de :* test harness.
- **reporter** (*reporter*) : consomme les événements d’une exécution : console, TAP, JUnit XML ou lignes JSON.
  *Source :* Meszaros (2007). *À la place de :* formatter, listener.
- **propriété** (*property*) : un prédicat qui doit tenir pour toute valeur qu’un générateur produit.
  *Source :* Claessen et Hughes, QuickCheck (2000). *À la place de :* invariant test, fuzz test.
- **générateur** (*generator*) : une source de valeurs valides pour un schéma, pilotée par une graine
  (`test.Generator`).
  *Source :* QuickCheck (2000). *À la place de :* factory, faker.
- **graine** (*seed*) : l’entier qui fixe la suite d’un générateur.
  *Source :* QuickCheck (2000). *À la place de :* random state.
- **contre-exemple** (*counterexample*) : une valeur pour laquelle une propriété échoue.
  *Source :* QuickCheck (2000). *À la place de :* failing input.
- **réduction** (*shrinking*) : réduire un contre-exemple à un plus petit qui échoue encore.
  *Source :* QuickCheck (2000). *À la place de :* minimisation, reduction.
- **couverture de lignes** (*line coverage*) : les lignes des sources qui se sont exécutées pendant une exécution
  (`test.LineCoverage`, LCOV).
  *À la place de :* code coverage (accepté en prose).
