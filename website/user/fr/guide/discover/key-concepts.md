---
description: Les idées clés de hecate, chacune avec un schéma - le contrat, le chemin d’une requête, la concurrence qui se lit comme du code séquentiel, les erreurs comme détails de problème, la configuration, les modules et le conteneur, le modèle objet et les couches de paquets.
order: 2
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Concepts clés

*Quelles sont les quelques idées sur lesquelles repose le reste de hecate ?*

Cette page est une carte. Chaque section répond à une question, montre un schéma, explique l’idée en mots simples, et
dit où lire la suite. Lisez-la une fois après [Qu’est-ce que hecate ?](what-is-hecate.md), et revenez-y chaque fois
qu’une page ultérieure vous perd.

```mermaid
flowchart TD
    A["1. Le contrat"] --> B["2. Le chemin<br/>d’une requête"]
    B --> C["3. La concurrence"]
    B --> D["4. Les erreurs"]
    B --> E["5. La configuration"]
    B --> F["6. Les modules et<br/>le conteneur"]
    F --> G["7. Le modèle objet"]
    G --> H["8. Les paquets"]
```

## 1. Le contrat

*Comment une seule déclaration peut-elle piloter autant de choses ?*

```mermaid
flowchart TD
    S["Schéma<br/>(une valeur Lua)"] --> R["Route<br/>(une table Lua)"]
    R --> V["validate"]
    R --> O["Document<br/>OpenAPI"]
    R --> M["table de routes<br/>(introspection)"]
```

Une route n’est pas cachée dans une fonction ou un commentaire. C’est une table Lua : une méthode, un chemin, les
[schémas](../../reference/glossary.md#types-and-validation) de ce qui entre et de ce qui sort, les problèmes qu’elle
peut répondre, et l’[action](../../reference/glossary.md#object-model-and-architecture) qui fait le travail. Un schéma
est aussi une valeur Lua, et il est immuable.

Comme les deux sont de simples données, le framework peut les lire. Au démarrage, il compile les routes en un routeur
et chaque schéma en une vérification rapide. Pour chaque requête, il valide l’entrée par rapport à eux. À la demande,
il parcourt les mêmes données pour produire le document OpenAPI 3.1, le *contrat*. La liste des routes déclarées
s’appelle la [table de routes](../../reference/glossary.md#http), et l’application peut vous la rendre.

Ce que le schéma ne peut pas dire : le contrat n’est pas généré à partir de commentaires ni d’un second fichier. Il est
calculé à partir des valeurs exactes sur lesquelles le serveur s’exécute : les deux ne peuvent donc pas se contredire.

**En savoir plus.** [Schémas et contrats](schemas-and-contracts.md) explique pourquoi un schéma est une valeur
d’exécution, en quoi la validation, la coercition et la construction diffèrent, et les limites de la traduction vers
JSON Schema.

## 2. Le chemin d’une requête

*Que fait hecate entre l’arrivée d’une requête et le départ d’une réponse ?*

```mermaid
flowchart TD
    N["Connexion<br/>lue par le serveur"] --> F["Filtres"]
    F --> T["Routeur<br/>trouve la route"]
    T --> I["Validation<br/>des entrées"]
    I --> X["Votre action"]
    X --> O["Encodage<br/>de la réponse"]
    O --> W["Réponse<br/>écrite"]
```

Un client se connecte et envoie une requête. Le serveur l’analyse. Les
[filtres](../../reference/glossary.md#object-model-and-architecture) s’exécutent en premier : ce sont les couches
autour de votre action, où vous mettez ce qui concerne plusieurs routes, comme l’authentification. Puis le routeur
trouve la route qui correspond à la méthode et au chemin. Les entrées sont converties par coercition et validées par
rapport aux schémas de cette route. Alors seulement votre action s’exécute, avec les données vérifiées. Ce qu’elle
renvoie est encodé en JSON et écrit en retour.

Ce que le schéma ne peut pas dire : une requête qui ne correspond à aucune route, ou qui échoue à la validation,
n’atteint jamais l’action. Elle reçoit une réponse d’erreur, qui remonte à travers les filtres comme toute autre
réponse. Et les entrées sont validées après les filtres : un filtre qui refuse une requête (un identifiant manquant)
ne coûte donc aucune lecture du contenu.

**En savoir plus.** [La vie d’une requête](life-of-a-request.md) suit le même chemin pas à pas, avec l’ordre exact des
filtres et ce que garantit la portée de la requête.

## 3. La concurrence qui se lit comme du code séquentiel

*Comment un seul processus peut-il servir beaucoup de clients à la fois ?*

```mermaid
sequenceDiagram
    participant A as Requête A
    participant R as Réacteur
    participant B as Requête B
    A->>R: lire la base de données (suspend)
    R->>B: exécuter
    B->>R: écrire un fichier (suspend)
    R->>A: la base a répondu (reprend)
```

L’attente est la partie lente d’un service : celle du réseau, d’un disque, d’une base de données. Un processus qui
s’arrêterait à chaque attente ne servirait qu’un client à la fois.

hecate exécute un [réacteur](../../reference/glossary.md#concurrency) dans chaque processus. Un réacteur est une boucle
qui surveille beaucoup d’attentes à la fois et réveille celui qui est prêt. Chaque requête s’exécute dans sa propre
[coroutine](../../reference/glossary.md#concurrency) Lua, une fonction qui peut se mettre en pause et être reprise plus
tard. Quand votre code appelle une opération qui doit attendre, comme la lecture d’une connexion, la coroutine
*se suspend* : elle se met en pause, le réacteur exécute une autre requête, et quand les données sont arrivées la
première coroutine continue là où elle s’était arrêtée.

Pour vous, cela ne change rien à la façon dont le code se lit :

```lua
local line = reader:read_line()
writer:write("echo: " .. line .. "\n")
```

La première ligne peut se suspendre longtemps. Elle ressemble pourtant à un appel normal qui renvoie une valeur. Il n’y
a ni rappel ni `await`. Les fonctions qui peuvent se suspendre forment une liste exacte et documentée : les
[points de suspension](../../reference/glossary.md#concurrency).

Ce que le schéma ne peut pas dire : la suspension n’aide pas le code qui calcule longtemps sans attendre. Ce code
retient le fil d’exécution, et toutes les autres requêtes attendent. Le calcul lourd va dans un autre processus, et
plusieurs processus [worker](../../reference/glossary.md#concurrency) utilisent plusieurs cœurs. La concurrence n’est
explicite que là où vous la demandez : vous démarrez un calcul concurrent avec `fork` et vous attendez sa future avec
`join`, dans une [portée](../../reference/glossary.md#concurrency) qui ne se termine pas avant eux.

**En savoir plus.** [Le modèle de concurrence](../concurrency-and-processes/concurrency-model.md) liste chaque point
de suspension, explique les portées, l’annulation et ce qui reste sûr entre deux suspensions, et montre comment les
processus utilisent les cœurs.

## 4. Les erreurs comme détails de problème

*Que voit un client quand quelque chose tourne mal ?*

```mermaid
flowchart TD
    E1["Entrée incorrecte"] --> P["Problème"]
    E2["Ressource manquante"] --> P
    E3["Bogue dans votre code"] --> G["500 générique"]
    P --> J["application/problem+json"]
    G --> J
```

Une API qui répond à une erreur par une forme différente sur chaque route force chaque client à apprendre chaque forme.
La norme [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457) y remédie : une erreur est un objet JSON, de type de média
`application/problem+json`, qui contient un `type` (une URI qui nomme le genre de problème), un `title`, un `status` et
un `detail` pour cette occurrence. Des membres supplémentaires peuvent ajouter des données, par exemple quels champs
étaient invalides.

Dans hecate, un [problème](../../reference/glossary.md#http) est une classe. Vous renvoyez une instance depuis une
action, ou vous la levez à n’importe quelle profondeur de votre code, et le framework la transforme en cette réponse.
Les classes des statuts courants existent (`NotFound`, `Conflict`, `UnprocessableContent`), et vous déclarez les vôtres
pour les erreurs de votre domaine. Les problèmes qu’une route peut répondre font partie de sa déclaration : ils sont
donc aussi dans le contrat.

Ce que le schéma ne peut pas dire : une erreur qui n’est *pas* un problème, un bogue ou un appel de base de données
qui échoue, ne fuit jamais. Le client reçoit un `500` générique qui ne nomme rien, et la vraie erreur va au journal. La
clé de configuration `errors.expose_details` permet à une configuration de développement de choisir d’en montrer plus.

**En savoir plus.** [Faire correspondre les erreurs de domaine aux détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md)
montre comment déclarer vos propres problèmes et comment une erreur de domaine devient une réponse.

## 5. La configuration en couches

*Comment une même application tourne-t-elle sur mon portable, dans les tests et en production ?*

```mermaid
flowchart TD
    L1["1. Valeurs par défaut<br/>(dans le schéma)"] --> L2["2. config/default.lua"]
    L2 --> L3["3. config/ENV.lua"]
    L3 --> L4["4. Variables<br/>d’environnement"]
    L4 --> L5["5. Fichiers de secrets"]
    L5 --> C["Configuration<br/>(immuable)"]
```

La [configuration](../../reference/glossary.md#configuration) d’un processus est un seul arbre de valeurs : un port,
une adresse de base de données, une gravité de journalisation. hecate la construit à partir de cinq
[couches](../../reference/glossary.md#configuration). Chaque couche ultérieure l’emporte sur les précédentes. Le schéma
donne les valeurs par défaut. `config/default.lua` contient les valeurs que partagent tous les environnements.
`config/<environment>.lua` contient celles de `development`, `test` ou `production`. Les variables d’environnement,
comme `HECATE_DATABASE__PORT`, ajustent une valeur pour un déploiement sans changer de fichier. Les fichiers de secrets
fournissent des valeurs qui ne doivent vivre ni dans un dépôt ni dans l’environnement, comme une plateforme de
conteneurs les monte.

La configuration se déclare avec un schéma, comme tout le reste. Au démarrage, hecate valide le résultat : une
application dont une valeur manque ou est invalide ne démarre pas, au lieu d’échouer à la première requête qui en a
besoin. Le résultat est immuable, et un secret s’affiche `[redacted]`.

Ce que le schéma ne peut pas dire : le nom de l’environnement décide quel fichier est la couche 3. C’est `production`
sauf si vous le fixez : un réglage oublié mène donc au choix le plus sûr.

**En savoir plus.** [Configurer une application](../make-it-serious/configure-an-application.md) déclare les clés d’une
application et montre chaque couche à l’œuvre.

## 6. Modules, contrôleurs et conteneur

*Comment organiser une application qui dépasse un seul fichier ?*

```mermaid
flowchart TD
    APP["Application"] --> M1["Module fonctionnel<br/>books"]
    APP --> M2["Module fonctionnel<br/>authors"]
    M1 --> C1["Contrôleur<br/>(une classe)"]
    M2 --> C2["Module de routes<br/>(des fonctions)"]
    C1 --> S["Services<br/>(issus du conteneur)"]
    C2 --> S
```

Il y a deux façons de déclarer des routes. Un [contrôleur](../../reference/glossary.md#object-model-and-architecture)
est une classe dont les méthodes sont les actions, pour une fonctionnalité qui a un état et des dépendances. Un module
de routes, fait avec `hecate.routes(name)`, est une liste de routes dont les actions sont de simples fonctions, pour un
petit service. Les deux produisent les mêmes données de route. Un *module fonctionnel* est l’unité qui regroupe les
routes d’une fonctionnalité, par exemple tout ce qui concerne les livres, et une `Application` est une liste de modules
fonctionnels.

Vos actions ont besoin de choses : une connexion de base de données, une horloge, un expéditeur de courriels. Le
[conteneur](../../reference/glossary.md#object-model-and-architecture) les construit et les remet. Vous déclarez chaque
[service](../../reference/glossary.md#object-model-and-architecture) avec les services qu’il exige, et une durée de
vie : une instance pour tout le processus, une par requête, ou une nouvelle à chaque fois. Le conteneur vérifie le
graphe entier au démarrage : un service manquant est donc une erreur avant la première requête, et un test peut en
remplacer un par un fake.

Ce que le schéma ne peut pas dire : le conteneur n’est pas un global dans lequel on puise de n’importe où. Le framework
construit votre contrôleur avec ce dont il a besoin : votre code reçoit donc ses dépendances au lieu de les chercher.
C’est ce qu’on appelle l’inversion de contrôle.

**En savoir plus.** [Construire une application](../make-it-serious/build-an-application.md) regroupe des routes en
modules fonctionnels. [Utiliser le conteneur](../handle-real-traffic/use-the-container.md) couvre les durées de vie,
l’injection et les fakes dans les tests.

## 7. Le modèle objet en un paragraphe

*Pourquoi tous les paquets se ressemblent-ils ?*

```mermaid
flowchart TD
    CL["Classe"] --> SU["Superclasse<br/>(héritage simple)"]
    CL --> TR["Traits<br/>(méthodes réutilisées)"]
    CL --> IF["Interfaces<br/>(méthodes requises)"]
```

Chaque paquet construit ses objets avec le même petit système de `hecate.core`. Une classe a une superclasse. Le
comportement que partagent plusieurs classes vient des traits, des ensembles de méthodes composés dans une classe, et
un conflit entre deux traits doit être résolu par nom. Une interface liste les méthodes qu’une classe doit avoir. Après
avoir déclaré une classe, vous la *finalisez* : cette étape résout les traits et vérifie les interfaces, de sorte
qu’une inadéquation est une erreur au chargement. Les erreurs sont des classes du même système, et elles portent une
chaîne de causes.

Ce que le schéma ne peut pas dire : le modèle objet est la raison pour laquelle un contrôleur, un problème et une
classe liée à un schéma se ressemblent. Apprenez-le une fois, et chaque paquet devient prévisible.

**En savoir plus.** [Le modèle objet](../down-to-the-network/object-model.md) explique l’héritage simple, les traits,
les interfaces, la finalisation et la hiérarchie d’erreurs, et pourquoi hecate les a choisis.

## 8. Les paquets comme couches

*De quoi le framework est-il fait, et qu’est-ce qui dépend de quoi ?*

```mermaid
flowchart TD
    F["Framework<br/>kernel, config, container, openapi"]
    P["Protocole<br/>http, router, schema"]
    R["Runtime<br/>reactor, net, json, log"]
    O["Fondation<br/>core"]
    F --> P --> R --> O
```

hecate est un ensemble de paquets en couches. Un paquet ne dépend que de paquets d’une couche inférieure, et aucun
paquet ne dépend d’un paquet situé au-dessus de lui. La fondation contient le modèle objet. Le runtime contient le
réacteur, le réseau, JSON et la journalisation. La couche protocole parle HTTP, route et décrit les données. La couche
framework relie le tout à votre application : le noyau est l’endroit où vivent le chemin de la requête, les filtres et
l’application.

Deux groupes se tiennent à côté des couches. Les paquets de données (SQL, pilotes, mappeur) et l’outillage (la ligne de
commande, le framework de test et le générateur de documentation) utilisent les couches mais ne font pas partie du
chemin de la requête. Les paquets de données ne sont pas encore implémentés.

Ce que le schéma ne peut pas dire : vous importez rarement ces paquets un par un. `require("hecate")` donne la surface
dont une application a besoin, et les modules individuels sont là quand vous les voulez.

**En savoir plus.** La [référence](../../reference/index.md) documente chaque paquet à partir de son source. La façon
dont les couches sont imposées se trouve sur le site des mainteneurs, dans
[Architecture et couches](../../../../../maintainer/fr/explanation/architecture-and-layers/).

## Aller plus loin

- [La vie d’une requête](life-of-a-request.md) : le chemin de la section 2, pas à pas, avec l’ordre des filtres.
- [Schémas et contrats](schemas-and-contracts.md) : ce qu’un schéma peut dire, et ce qu’il ne sait pas encore traduire.
- [Créer votre premier projet](../start/your-first-project.md) : quittez la théorie et lancez une API d’étagère de
  livres.
- [Anatomie d’un projet](../start/anatomy-of-a-project.md) : où vit chacun des concepts ci-dessus dans les fichiers.
- [Valider l’entrée avec des schémas](../make-it-serious/validate-with-schemas.md) : votre premier vrai usage du
  contrat.
- [Le modèle de concurrence](../concurrency-and-processes/concurrency-model.md) : les règles derrière la section 3,
  quand vous en avez besoin.
