---
description: Un guide qui suit les questions que vous vous posez en apprenant hecate, de la première idée aux sujets avancés.
order: 0
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Guide

hecate est un framework pour construire des API web en Lua. Vous déclarez une route et la forme de ses données une
seule fois, et hecate valide chaque requête, répond aux erreurs sous une forme standard et écrit le contrat OpenAPI de
votre API. Ce guide s’adresse aux développeurs qui veulent construire une telle API, qu’ils aient ou non déjà utilisé
Lua pour un serveur.

**Commencez par [Qu’est-ce que hecate ?](discover/what-is-hecate.md).** La page prend quelques minutes, montre un
exemple complet et dit ce qui fonctionne aujourd’hui. Suivez ensuite les parties ci-dessous.

Le guide suit les questions que vous vous posez à mesure que vous apprenez, dans l’ordre où elles surviennent. Les
trois premières parties se lisent dans l’ordre. Ensuite, allez directement à la question que vous avez : plus une
partie vient tard, plus elle est précise ou avancée. Rien n’est caché, c’est seulement plus loin.

```mermaid
flowchart TD
    A["Découvrir<br/>Qu’est-ce que c’est ?"] --> B["Démarrer<br/>Créer un projet"]
    B --> C["Passer au sérieux<br/>Une vraie application"]
    C --> D["Encaisser le trafic réel"]
    D --> E["Livrer"]
    E --> F["Concurrence<br/>et processus"]
    F --> G["Jusqu’au réseau"]
```

- [Découvrir](discover/index.md) : qu’est-ce que hecate, et à quel besoin répond-il ?
- [Démarrer](start/index.md) : comment créer mon propre projet ?
- [Passer au sérieux](make-it-serious/index.md) : il tourne. Comment construire quelque chose de réel ?
- [Encaisser le trafic réel](handle-real-traffic/index.md) : que se passe-t-il quand de vrais clients l’utilisent ?
- [Livrer](ship-it/index.md) : comment le mettre sur un serveur ?
- [Concurrence et processus](concurrency-and-processes/index.md) : comment fait-il beaucoup de choses à la fois, et comment le contrôler ?
- [Jusqu’au réseau](down-to-the-network/index.md) : qu’y a-t-il en dessous ?

Vous cherchez une signature précise, une clé de configuration ou un code d’erreur ? Allez à la [référence](../reference/index.md).
