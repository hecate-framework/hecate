---
description: Un framework d’API web modulaire, fondé sur le contrat, pour Lua 5.5.
layout: home
actions: ["Commencer ici | guide/ | primary", "Lire la référence | reference/", "Site des mainteneurs | ../maintainer/{locale}/index.html", "Code source | https://github.com/hecate-framework/hecate"]
source_hash: c81193c913027541
---

# hecate

hecate est un framework pour construire des API web en Lua. Vous déclarez chaque route une seule fois, avec les
schémas de ce qu’elle reçoit et de ce qu’elle répond. hecate valide ensuite chaque requête, répond aux erreurs sous une
forme standard et écrit le contrat OpenAPI que lisent vos clients. Les routes, les vérifications, les erreurs et la
documentation viennent d’une seule déclaration : elles ne peuvent donc pas diverger.

```mermaid
flowchart TD
    D["Une déclaration<br/>route + schémas"] --> V["Validation"]
    D --> E["Réponses d’erreur"]
    D --> C["Contrat OpenAPI"]
```

hecate est plus qu’un routeur. Il apporte son propre runtime asynchrone, son serveur et son client HTTP, sa
configuration, sa journalisation, son framework de test et son générateur de documentation, ainsi qu’un outil en ligne
de commande qui crée et lance des projets. Il apporte aussi un constructeur de requêtes, des pilotes de bases de
données, un mappeur objet-relationnel et des migrations. Tous partagent une même façon de construire des objets et de
signaler des erreurs.

> [!NOTE] État du projet
> hecate est en alpha. Le runtime, HTTP, le routeur, les schémas, la configuration, le conteneur, le noyau, le document
> OpenAPI, le framework de test, le générateur de documentation, l’outil en ligne de commande et l’accès aux données
> (SQL, les pilotes PostgreSQL, MySQL, MariaDB, SQLite et Redis, le mappeur objet-relationnel et les migrations) sont
> implémentés. L’accès aux données arrive avec la version 0.2.0. La sécurité, les gabarits et WebSocket sont spécifiés,
> mais pas implémentés. Voyez le [guide](guide/index.md) et la [référence](reference/index.md) générée. Ce site grandit
> avec le code.

## Principes

- **Déclarer une fois, dériver le reste.** Une route et ses schémas sont de simples données Lua. La validation, le
  contrat OpenAPI et les réponses d’erreur en sont calculés : il n’y a pas de seconde description à tenir à jour.
- **Un seul framework, pas un assemblage.** Chaque composant partage le modèle objet, le modèle d’erreurs, le
  vocabulaire et le cycle de livraison. Vous n’avez pas à coller un routeur, un validateur et un serveur de
  provenances différentes.
- **Un code qui se lit comme du code séquentiel.** Attendre le réseau suspend la coroutine en cours et laisse les
  autres requêtes s’exécuter. Il n’y a ni rappel ni `await`.
- **Échouer tôt.** La configuration, les routes, les schémas et les dépendances sont vérifiés au démarrage de
  l’application, pas à la première requête.

Vous ne savez pas par où commencer ? Lisez [Qu’est-ce que hecate ?](guide/discover/what-is-hecate.md).
