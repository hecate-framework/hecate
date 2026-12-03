---
description: Comment créer mon propre projet ?
order: 2
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Démarrer

*Comment créer mon propre projet ?*

L’idée vous plaît et vous voulez essayer. Cette partie vous mène de rien à un projet à vous qui tourne, répond à des
requêtes et a des tests. Vous partez d’un répertoire vide et vous finissez avec une API d’étagère de livres : des
livres et des auteurs, gardés en mémoire. Les autres parties du guide continuent avec cette même étagère.

```mermaid
flowchart TD
    I["Installer hecate<br/>un seul exécutable"] --> F["Créer votre premier projet<br/>hecate new, lancer, appeler, modifier"]
    F --> A["Anatomie d’un projet<br/>à quoi sert chaque fichier"]
    A --> E["Commandes de tous les jours<br/>la boucle quotidienne"]
    E --> T["Tester une application<br/>des tests qui la démarrent"]
```

Lisez les cinq pages dans cet ordre. La première met la commande `hecate` sur votre machine. La deuxième est le
tutoriel : vous tapez chaque commande, vous modifiez chaque fichier, et vous voyez le résultat à chaque étape. La
troisième ouvre le projet que vous avez fait et dit à quoi sert chaque partie. La quatrième liste les commandes que
vous utiliserez tous les jours. La cinquième va plus loin sur les tests.

- [Installer hecate](install-hecate.md) : installer l’exécutable hecate à partir d’une livraison - les archives et la vérification de leur somme de contrôle, les paquets Linux (deb, rpm, Arch, Alpine), le zip Windows, l’archive macOS, le plancher de la glibc et les versions préliminaires.
- [Créer votre premier projet](your-first-project.md) : partir d’un répertoire vide, créer un projet avec hecate new, le lancer, l’appeler avec curl, puis transformer l’exemple généré en votre propre API d’étagère de livres et regarder le contrat suivre.
- [Anatomie d’un projet](anatomy-of-a-project.md) : à quoi sert chaque fichier et chaque dossier d’un projet hecate, comment une requête les traverse, ceux que vous modifiez et ceux que hecate crée pour vous.
- [Commandes de tous les jours](create-and-run-a-project.md) : les commandes que vous utilisez tous les jours sur un projet hecate - tester, servir avec un observateur, exporter et comparer le contrat, construire la documentation et tenir les dépendances à jour.
- [Tester une application](test-an-application.md) : tester une application avec hecate.test, écrire des cas de test, démarrer l’application avec des fakes, envoyer des requêtes sans socket, voir quelles routes un test n’a jamais atteintes, et vérifier des propriétés sur des valeurs générées.

Quand votre projet tourne et que vous avez lu ces pages, continuez avec [Passer au sérieux](../make-it-serious/index.md) :
comment le transformer en une application à laquelle vous pouvez faire confiance.
