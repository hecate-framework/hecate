---
description: Ce qui arrive à une requête HTTP dans hecate, de la connexion lue par le réacteur à la réponse écrite - filtres, routage, validation, l’action et sérialisation.
order: 3
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# La vie d’une requête

*Que fait hecate entre l’arrivée d’une requête et le départ d’une réponse ?*

Une requête est un message d’un client : une méthode (`GET`, `POST`), un chemin (`/books/7`), des champs d’en-tête et
parfois un contenu. La réponse est un message en retour. Entre les deux, hecate lit, trouve le bon code, vérifie
l’entrée, exécute votre action et écrit le résultat. Cette page suit une requête à travers ces étapes. Elle emploie les
mots introduits par les [concepts clés](key-concepts.md) : filtre, route, schéma, action.

```mermaid
flowchart TD
    A["Requête lue"] --> B["Filtres globaux"]
    B --> C{"Route<br/>trouvée ?"}
    C -- non --> E["404 / 405 / 400<br/>problème"]
    C -- oui --> D["Filtres de route"]
    D --> V{"Entrée<br/>valide ?"}
    V -- non --> U["Problème 422"]
    V -- oui --> X["Votre action"]
    X --> R["Réponse écrite"]
    E --> R
    U --> R
```

Le schéma montre les trois issues : un problème parce qu’aucune route ne correspond, un problème parce que l’entrée est
incorrecte, ou votre action. Les trois se terminent de la même façon, par une réponse écrite. Les étapes numérotées
ci-dessous donnent l’ordre exact, y compris les parties que le schéma laisse de côté. La façon dont les paquets sont
organisés en couches est expliquée dans [Architecture et couches](../../../../../maintainer/fr/explanation/architecture-and-layers/), sur le site des mainteneurs.

1. Le réacteur signale qu’une connexion est lisible. `http.Server` analyse la tête de la requête avec llhttp.
2. Le serveur exécute l’action de l’application dans une nouvelle [coroutine](../../reference/glossary.md#concurrency),
   dans une [portée](../../reference/glossary.md#concurrency) propre à cette requête.
3. Les [filtres](../../reference/glossary.md#object-model-and-architecture) globaux de l’application s’exécutent.
4. À l’intérieur, le garde attrape les erreurs, et le routeur fait correspondre la méthode et le chemin. Une requête qui
   ne correspond à rien reçoit une réponse de problème `404`, `405` ou `400`, qui remonte à travers les filtres
   globaux.
5. Les filtres du module fonctionnel, du contrôleur et de la route s’exécutent.
6. Le noyau convertit par coercition et valide les paramètres de chemin, la requête, les champs d’en-tête, les cookies
   et le contenu par rapport aux schémas de la route. Un échec est une réponse de problème `422`.
7. L’[action](../../reference/glossary.md#object-model-and-architecture) s’exécute : une méthode de contrôleur ou une
   fonction. Elle renvoie une valeur, une `Response` ou un problème.
8. Le noyau sérialise le résultat en une
   [représentation](../../reference/glossary.md#object-model-and-architecture), en la validant par rapport au schéma de
   réponse en développement et en test.
9. Le serveur écrit la réponse. L’écriture se suspend jusqu’à ce que les octets soient remis au système.

Les entrées sont validées après les filtres, juste avant l’action : un filtre qui refuse une requête (l’authentification,
par exemple) ne coûte aucune lecture de son contenu. La portée de la requête ne se termine pas avant que tous les
calculs démarrés avec `fork` pendant le service de la requête soient terminés : un travail d’arrière-plan ne peut donc
pas survivre à sa requête sans qu’on le remarque.

## Aller plus loin

- [Schémas et contrats](schemas-and-contracts.md) : les schémas de l’étape 6, et pourquoi ce sont des valeurs que le
  framework peut lire.
- [Filtres](../handle-real-traffic/filters.md) : la chaîne des étapes 3 et 5, avec l’authentification et CORS écrits
  comme filtres.
- [Faire correspondre les erreurs de domaine aux détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) :
  comment sont construits les problèmes des étapes 4 et 6, et comment déclarer les vôtres.
- [Le modèle de concurrence](../concurrency-and-processes/concurrency-model.md) : pourquoi l’étape 2 donne à chaque
  requête sa propre coroutine et sa propre portée.
