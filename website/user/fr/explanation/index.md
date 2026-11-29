---
title: Explications
description: Les concepts et les raisons de conception de hecate, écrits pour hecate 0.x et Lua 5.5.
hecate: "0.x"
lua: "5.5"
order: 0
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

# Explications

Ces pages expliquent comment hecate fonctionne et pourquoi il est conçu ainsi. Elles ne donnent
pas de recettes : les [guides pratiques](../how-to/index.md) en donnent.

- [Architecture et couches](../../../maintainer/fr/explanation/architecture-and-layers/) : les paquets et leurs couches,
  le code natif et un démarrage qui valide tout (site mainteneur).
- [La vie d’une requête](life-of-a-request.md) : de la connexion lue par le réacteur à la réponse écrite.
- [Le modèle objet](object-model.md) : classes, traits, interfaces, finalisation, classes-valeurs et erreurs.
- [Le modèle de concurrence](concurrency-model.md) : le réacteur, la suspension transparente, les points de
  suspension, la concurrence structurée et l’annulation coopérative.
- [Le modèle de transport](transport-model.md) : flux, suspension plutôt que rappels,
  contre-pression, fermeture partielle, tampons et annulation.
- [Confiance TLS et valeurs par défaut de sécurité](tls-trust-and-security.md) : pourquoi le
  vérificateur du système d’exploitation, ce qui ne peut pas être désactivé, et les réserves
  propres à chaque plateforme.
- [Service multiprocessus](multi-process-serving.md) : workers sans état partagé, stratégies
  d’écoute et tube de messages, et ce qui existe aujourd’hui.
- [Le modèle HTTP](http-model.md) : les messages, la vie d’une connexion, et pourquoi les limites ont leurs valeurs
  par défaut.
- [Schémas et contrats](schemas-and-contracts.md) : pourquoi les schémas sont des données d’exécution,
  validation, coercition et build, l’ensemble de présence, les bornes de sûreté et les limites à connaître.

Le vocabulaire est défini dans le [glossaire](../reference/glossary.md).
