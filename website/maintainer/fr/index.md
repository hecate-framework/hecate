---
description: La documentation pour les personnes qui modifient hecate lui-même - comment le projet est organisé, où vivent ses spécifications, ses décisions, sa feuille de route, ses questions ouvertes et ses revues, comment la performance est mesurée, et comment commencer à contribuer.
source_hash: 750844792824792e
---

# hecate pour les mainteneurs

*Je veux modifier hecate. Par où commencer, et où tout est-il écrit ?*

Ce site est pour les personnes qui travaillent sur hecate lui-même : elles corrigent un paquet, implémentent le prochain
élément de la feuille de route, relisent un changement, ou décident de la façon dont le framework doit évoluer. Il
explique comment le projet est organisé et pourquoi, et il donne les documents de conception, qui sont la source de vérité
que suit le code.

Si vous construisez une application avec hecate sans jamais modifier le framework, vous n’êtes pas au bon endroit. Le
[site utilisateur](../../user/fr/) a le guide, la référence de l’API publique et le glossaire.

## Commencer ici

Lisez ces pages dans l’ordre. Chacune prend quelques minutes.

1. [Architecture et couches](explanation/architecture-and-layers.md) : comment les paquets sont répartis, pourquoi un
   paquet ne peut dépendre que de couches inférieures, à quoi sert le code natif, comment une requête traverse le
   framework et ce qui se passe au démarrage. C’est l’image à laquelle tout le reste est accroché.
2. Les [spécifications d’architecture](architecture/index.md) : un document par domaine (modèle objet, concurrence,
   réseau, HTTP et routage, schémas, configuration, test, documentation, outillage). Commencez par la vue d’ensemble,
   puis ouvrez celui du paquet que vous allez toucher.
3. Les [enregistrements de décision d’architecture](adr/index.md) : pourquoi les choix ont été faits, et lesquels sont
   contraignants.

## Où en est le projet

hecate est en version 0.1.0 (Lua 5.5). Les phases 0 à 3 de la feuille de route sont terminées, et chacune s’est achevée
par une porte dont le rapport est dans les [revues](reviews/index.md) : le runtime, la pile HTTP, le routeur, les
schémas, le conteneur, la configuration, le noyau, les contrats OpenAPI, le framework de test, le générateur de
documentation et la commande `hecate` existent et sont testés sous Linux, macOS et Windows. La phase 4, l’accès aux
données (pilotes, constructeur de requêtes, ORM, migrations), est écrite et sera livrée avec la 0.2.0, après sa porte.
Consultez la [feuille de route](roadmap.md) pour l’état exact : elle fait autorité.

## Ce que contient ce site

```mermaid
flowchart TD
    V["Pourquoi<br/>ADR, questions ouvertes"] --> S["Quoi<br/>spécifications d’architecture"]
    S --> R["Quand<br/>feuille de route"]
    R --> C["Est-ce fait ?<br/>revues"]
    S --> E["Comment c’est construit<br/>architecture et couches"]
    E --> P["À quelle vitesse<br/>mesurer la performance"]
```

Les cinq pages qui viennent du répertoire `docs/` du dépôt sont générées à chaque construction : ne les modifiez jamais
ici, modifiez la source dans `docs/`.

- **Les spécifications d’architecture** ([architecture](architecture/index.md), issues de `docs/architecture/`) disent ce
  que fait chaque domaine et comment : le modèle objet, le réacteur, la pile réseau, HTTP et le routage, les schémas et
  les contrats, le conteneur, la journalisation, la configuration, le test, la documentation, la ligne de commande, le
  versionnage, les normes de codage, l’automatisation du dépôt et la façon dont le travail est délégué à des agents.
- **Les enregistrements de décision d’architecture** ([ADR](adr/index.md), issus de `docs/adr/`) consignent chacun une
  décision : le contexte, la décision et ses conséquences. Un ADR `Accepted` est contraignant. Un ADR `Proposed` est
  l’hypothèse de travail : implémentez-le tel qu’écrit et consignez tout problème que vous trouvez dans les questions
  ouvertes.
- **La feuille de route** ([roadmap](roadmap.md), issue de `docs/roadmap.md`) liste ce qui est construit, dans quelle
  phase, et les critères de sortie de chaque phase. Chaque phase se termine par une porte qui vérifie la phase avant que
  la suivante ne commence.
- **Les questions ouvertes** ([open questions](open-questions.md), issues de `docs/open-questions.md`) contiennent ce que
  rien ne décide encore : des décisions qui attendent le propriétaire du projet, des recherches à mener et des limites
  connues. Quand la conception est muette, consignez la question là et poursuivez avec l’option la plus prudente.
- **Les revues** ([reviews](reviews/index.md), issues de `docs/reviews/`) sont les rapports des portes de phase et des
  revues de paquet, avec la disposition donnée à chaque constat.

Trois pages ne sont pas copiées de `docs/` :

- [Architecture et couches](explanation/architecture-and-layers.md), la vue d’ensemble ci-dessus.
- [Mesurer la performance](how-to/measure-performance.md) : comment les benchmarks sont exécutés, lus et comparés à une
  base.
- Dépendances tierces : ce que hecate utilise sans l’avoir écrit, avec la version et la licence de chaque élément, est une page publique du site utilisateur (Référence, `website/user/fr/reference/third-party-dependencies.md`). Elle est générée à partir des rockspecs, de `Cargo.lock`, des `VENDORED.md` et de `tools/lib/third_party_components.lua`.

## Comment commencer à contribuer

Tout ce qui suit est énoncé par `CLAUDE.md` à la racine du dépôt, qui est le premier fichier à lire, et par les
documents vers lesquels il renvoie.

1. **Lisez `CLAUDE.md` et `docs/glossary.md`.** `CLAUDE.md` donne les sources de vérité par ordre de précédence (les ADR
   acceptés, puis les spécifications, les README des paquets, la feuille de route et l’expérience développeur visée), les
   règles non négociables et la définition de « terminé ». Le glossaire est le vocabulaire obligatoire : hecate dit
   `future` et non `promise`, `fork` et `join` et non `spawn` et `all`.
2. **Respectez les règles.** Le code est en Lua 5.5 uniquement, sans aucune globale implicite, et en anglais partout dans
   le dépôt. Un paquet ne dépend que de paquets d’une couche inférieure. Aucune dépendance tierce n’est ajoutée sans
   ADR (voir la page des dépendances tierces de la référence utilisateur). Chaque API publique porte des annotations LuaLS, qui alimentent la référence générée.
3. **Choisissez un élément.** Prenez le prochain élément non coché de la feuille de route, ou celui qu’on vous a donné.
   Lisez sa spécification, le README du paquet et les ADR qu’ils citent. Si l’élément exige une décision qui manque,
   consignez-la d’abord : un nouvel ADR au statut `Proposed`, ou une entrée dans les questions ouvertes.
4. **Écrivez les tests d’abord, puis le code.** Les tests s’exécutent sous `hecate test` : `lua tools/run.lua test <package>`
   exécute ceux d’un paquet. Lancez les portes avant de pousser : `lua tools/run.lua lint`, `typecheck` (après
   `setup-luals`) et les vérifications du catalogue (`lua tools/run.lua --list`) ; `affected --base origin/main` dit
   quels paquets un changement atteint.
5. **Terminez le travail.** La définition de « terminé » comprend les tests, les annotations, la référence et le README du
   paquet, l’entrée de `CHANGELOG.md` sous `[Unreleased]`, et les benchmarks quand un chemin critique change.
6. **Travaillez sur une branche et ouvrez une pull request.** Les commits suivent Conventional Commits, avec le paquet
   pour portée, par exemple `feat(router): ...`. Suivez la CI sous Linux, macOS et Windows et corrigez ce qui échoue. Ne
   poussez jamais sur `main`, ne forcez jamais un push, ne créez jamais de tag.

```mermaid
flowchart TD
    A["Choisir un élément<br/>de la feuille de route"] --> B["Lire la spécification,<br/>le README, les ADR"]
    B --> D{"Décision<br/>manquante ?"}
    D -- oui --> E["Écrire un ADR (Proposed)<br/>ou une question ouverte"]
    D -- non --> F["Les tests d’abord,<br/>puis le code"]
    E --> F
    F --> G["Portes : lint, typecheck,<br/>tests, vérifications"]
    G --> H["Documentation, README,<br/>CHANGELOG"]
    H --> I["Branche et<br/>pull request"]
    I --> J["CI sur trois plateformes,<br/>le propriétaire fusionne"]
```

Certaines décisions appartiennent au seul propriétaire du projet : promouvoir un ADR à `Accepted`, ajouter une dépendance
tierce, figer une API publique, créer une version, publier, résoudre les questions ouvertes qui exigent une décision, et
fusionner dans `main`. Quand votre travail atteint l’une d’elles, écrivez ce qui est nécessaire et arrêtez-vous là.

L’essentiel du travail se fait avec des agents, un spécialiste par paquet, plus des relecteurs pour l’architecture, la
terminologie, l’API, l’expérience développeur, les tests, la performance, la sécurité, le code natif et la
portabilité. Les sessions s’exécutent le plus souvent dans le cloud de Claude Code, sous Linux, et un long travail est
découpé en étapes reprenables par le *relais* (`.claude/commands/relay.md`, avec une note `HANDOFF.md` sur la branche).
macOS et Windows sont vérifiés par la CI de la pull request. La spécification est [Développement assisté par IA](architecture/ai-assisted-development.md).

## Pour aller plus loin

- [Architecture et couches](explanation/architecture-and-layers.md) : la prochaine page à lire, la carte des paquets.
- [Mesurer la performance](how-to/measure-performance.md) : que faire quand votre changement touche un chemin critique.
- [La vue d’ensemble de l’architecture](architecture/overview.md) : le graphe des couches généré à partir des rockspecs,
  la politique du code natif, le cycle de vie d’une requête et la séquence de démarrage.
- [La feuille de route](roadmap.md) : quel élément prendre ensuite.
- [Le site utilisateur](../../user/fr/) : ce que lisent les personnes qui utilisent votre travail, et le vocabulaire
  qu’elles rencontrent.
