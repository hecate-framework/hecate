---
title: Référence
description: Où chercher une information dans hecate - la référence de code générée de chaque paquet, les codes d’erreur, les clés de configuration, la ligne de commande, les mots-clés de schéma, le constructeur de requêtes, l’outillage de documentation, les jetons de thème et le glossaire.
order: 0
source_hash: a079add39c7cbf80
---

# Référence

Le guide enseigne. La référence répond à une question précise : quelle est la signature de cette fonction, ce
qu’accepte cette clé, ce que signifie ce code. Lisez-la quand vous savez déjà ce que vous cherchez. Si vous ne savez pas encore
comment une chose fonctionne, commencez par le [guide](../guide/index.md) et revenez ici pour les détails.

```mermaid
flowchart TD
    Q["Que veux-je<br/>chercher ?"] --> A["Une fonction, une classe,<br/>un module"]
    Q --> B["Un mot"]
    Q --> C["Une clé ou un code"]
    Q --> D["Une commande ou<br/>un mot-clé"]
    A --> A1["Référence de code<br/>(une section par paquet)"]
    B --> B1["Glossaire"]
    C --> C1["Clés de configuration<br/>Codes d’erreur"]
    D --> D1["La commande hecate<br/>Mots-clés de schéma<br/>Jetons de thème<br/>Documentation d’un projet"]
```

## Partir de votre question

- **Je veux connaître la signature d’une fonction ou d’une classe.** Ouvrez la [référence de code](#the-code-reference)
  de son paquet ci-dessous. Elle est générée à partir des annotations des sources, elle est donc exacte.
- **Je veux savoir ce qu’un mot signifie.** Ouvrez le [glossaire](glossary.md). Il dit aussi quel mot répandu hecate
  évite, et pourquoi.
- **Je veux savoir ce que fait une clé de configuration, ou comment la définir depuis l’environnement.** Ouvrez les
  [clés de configuration](configuration-keys.md). Pour apprendre d’abord comment fonctionne la configuration, lisez
  [Configurer une application](../guide/make-it-serious/configure-an-application.md).
- **J’ai obtenu une erreur et je veux savoir ce qu’elle signifie.** Ouvrez les [codes d’erreur](error-codes.md) : chaque
  classe d’erreur, son code stable et les valeurs de `context.reason`. Pour la façon dont une application répond à ses
  clients, lisez
  [Faire correspondre les erreurs du domaine à des détails de problème](../guide/make-it-serious/map-domain-errors-to-problem-details.md).
- **Je veux connaître une commande ou une option de `hecate`.** Ouvrez [la commande `hecate`](cli.md). Pour utiliser les
  commandes dans l’ordre, lisez [Les commandes de tous les jours](../guide/start/create-and-run-a-project.md).
- **Je veux savoir quels constructeurs et quelles options un schéma accepte, ou ce que signifie un code de violation.**
  Ouvrez [Mots-clés et formats de schéma](schema-keywords-and-formats.md). Pour apprendre d’abord les schémas, lisez
  [Valider des valeurs avec des schémas](../guide/make-it-serious/validate-with-schemas.md).
- **Je veux documenter mon propre projet, ou changer l’apparence de son site de documentation.** Ouvrez
  [Documentation d’un projet](project-documentation.md) pour le générateur, puis [Jetons de thème](theme-tokens.md) pour
  les couleurs, les polices et les espacements que vous pouvez redéfinir.

## La référence de code {#the-code-reference}

La référence de code est générée à partir des annotations LuaLS des sources, une section par paquet documenté. Elle
documente des modules, des classes et des fonctions Lua, et aucune route HTTP.

- [`hecate.core`](core/index.md) : modèle objet, erreurs.
- [`hecate.reactor`](reactor/index.md) : coroutines, futures, concurrence structurée, minuteurs, signaux, processus,
  système de fichiers, TCP, UDP, tubes et résolution de noms.
- [`hecate.net`](net/index.md) : flux, TCP, UDP, tubes, résolution de noms, TLS et la couche avec tampon.
- [`hecate.json`](json/index.md) : encodage, décodage, marqueurs et erreurs.
- [`hecate.log`](log/index.md) : enregistrements structurés, gravités de la RFC 5424, contexte et destinations.
- [`hecate.http`](http/index.md) : le serveur et le client HTTP/1.1, les messages, les flux de contenu, les formulaires
  et les détails de problème.
- [`hecate.router`](router/index.md) : le routeur à arbre radix, les gabarits de chemin, la mise en correspondance, le
  routage inverse et les erreurs de table de routes.
- [`hecate.schema`](schema/index.md) : types raffinés, validation, coercition et émission de JSON Schema.
- [`hecate.query`](query/index.md) : le constructeur de requêtes sans dialecte : opérateurs de l’algèbre relationnelle, instructions, définitions de schéma de base de données et contrat des nœuds pour les traducteurs.
- [`hecate.sql`](sql/index.md) : les interfaces des pilotes, le pool de connexions, les transactions et points de sauvegarde, la correspondance des types, l’instrumentation et les traducteurs vers chaque dialecte SQL.
- [`hecate.postgresql`](postgresql/index.md) : le pilote PostgreSQL : TLS, instructions préparées, `COPY`, `LISTEN`/`NOTIFY` et annulation.
- [`hecate.mysql`](mysql/index.md) : le pilote MySQL et MariaDB.
- [`hecate.sqlite`](sqlite/index.md) : le pilote SQLite.
- [`hecate.redis`](redis/index.md) : le client Redis : commandes, pipelines, transactions et publication/abonnement.
- [`hecate.orm`](orm/index.md) : le mapping de données : entités, unité de travail, table d’identité, associations et dépôts.
- [`hecate.migration`](migration/index.md) : les migrations versionnées et réversibles et leur exécuteur.
- [`hecate.openapi`](openapi/index.md) : le document OpenAPI 3.1 assemblé à partir de la table de routes, son encodage
  canonique, son analyse statique et la différence entre deux versions, avec ses ruptures de compatibilité.
- [`hecate.security`](security/index.md) : l’authentification par jeton porteur et par session, la vérification des JSON Web
  Tokens, l’autorisation par portées et politiques, et le hachage des mots de passe.
- [`hecate.container`](container/index.md) : le conteneur d’inversion de contrôle, les durées de vie, l’injection par
  constructeur, la validation au démarrage et la libération.
- [`hecate.config`](config/index.md) : la configuration en couches validée par des schémas, les variables
  d’environnement, les secrets et la `Configuration` immuable.
- [`hecate.kernel`](kernel/index.md) : l’application, les modules fonctionnels, les contrôleurs, les modules de routes,
  les filtres, les détails de problème, le superviseur et les stratégies d’écoute du service multiprocessus.
- [`hecate.test`](test/index.md) : le framework de test xUnit : cas, suites, fixtures, assertions, le client HTTP en
  processus, le test fondé sur les propriétés et la couverture.
- [`hecate`](hecate/index.md) : le méta-module qui réexporte la surface du framework pour les applications, et les noms
  de types qui les annotent.
- [`hecate.unicode`](unicode/index.md) : la normalisation Unicode des chaînes UTF-8, NFC et NFD, et la version d’Unicode
  utilisée.
- [`hecate.unicode_data`](unicode-data/index.md) : les tables générées de la base de données de caractères Unicode
  derrière `hecate.unicode`, versionnées par la version d’Unicode.
- [`hecate.doc`](doc/index.md) : le générateur de documentation et constructeur de sites statiques, et la génération de
  la documentation d’un projet.

## Les autres pages de référence

Deux pages sont générées à partir des sources et des spécifications :

- [Codes d’erreur](error-codes.md) : chaque classe d’erreur, son code stable, son parent et les valeurs de
  `context.reason`.
- [Clés de configuration](configuration-keys.md) : les clés que toute configuration déclare, leur type, leur valeur par
  défaut, leurs valeurs autorisées, leur variable d’environnement et leur signification.

Pages écrites à la main :

- [La commande `hecate`](cli.md) : chaque commande de l’exécutable, ses options et ses codes de sortie, et les clés du
  manifeste.
- [Mots-clés et formats de schéma](schema-keywords-and-formats.md) : chaque constructeur et chaque option de
  `hecate.schema`, le mot-clé de JSON Schema qu’il émet, les valeurs de `format` prises en charge et les codes de
  violation.
- [Le constructeur de requêtes](query-builder.md) : le vocabulaire de `hecate.query`, la correspondance entre algèbre relationnelle et SQL, NULL, instructions, définitions et erreurs.
- [Documentation d’un projet](project-documentation.md) : les pages générées pour un projet utilisateur, les fichiers
  meta de LuaLS, les points d’extension du thème et `llms.txt`.
- [Jetons de thème](theme-tokens.md) : chaque propriété personnalisée qu’un projet peut redéfinir (couleurs en clair et en
  sombre, coloration syntaxique, polices, rayons, espacements, largeur de la barre latérale) et comment fournir ses
  propres polices.
- [Dépendances tierces](third-party-dependencies.md) : tout ce sur quoi Hecate repose, avec sa version et sa licence, et un remerciement aux personnes qui le maintiennent.
- [Glossaire](glossary.md) : le vocabulaire utilisé partout dans la documentation et dans le code.
- [Compatibilité](compatibility.md) : les lignes de Lua, les plateformes et les versions de hecate qui fonctionnent ensemble.

## Pour aller plus loin

- [Concepts clés](../guide/discover/key-concepts.md) : les idées derrière les mots, en une page, si la référence vous
  semble trop dense.
- [Créer votre premier projet](../guide/start/your-first-project.md) : le plus court chemin pour voir ces pièces
  fonctionner ensemble.
- [Avant la mise en production](../guide/make-it-serious/before-going-to-production.md) : la liste de contrôle qui vous
  envoie vers la page du guide de chaque question d’exploitation.
