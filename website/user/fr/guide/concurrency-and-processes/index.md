---
description: Comment fait-il plusieurs choses à la fois, et comment le contrôler ?
order: 6
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Concurrence et processus

*Comment fait-il plusieurs choses à la fois, et comment le contrôler ?*

Échéances et annulation, travail qui ne doit pas bloquer, et processus enfants. Lisez d’abord le modèle de concurrence.

- [Le modèle de concurrence](concurrency-model.md) : Comment hecate exécute du code concurrent - un réacteur par processus, des coroutines qui se suspendent de façon transparente, la liste exacte des points de suspension, la concurrence structurée avec les portées, l’annulation coopérative et les processus pour plusieurs cœurs.
- [Concurrence : fork, join, select, échéances, canaux et état partagé](concurrency.md) : Exécuter du travail en concurrence avec hecate.reactor - fork et join, portées, select, échéances, canaux, et un mutex pour protéger l’état partagé entre des points de suspension.
- [Échéances et annulation sur les flux](deadlines-and-cancellation.md) : Borner les connexions, lectures, écritures et acceptations avec reactor.deadline, et savoir ce que laisse chaque opération annulée.
- [Déléguer le travail lié au processeur au groupe de fils](offload-cpu-bound-work.md) : Exécuter des fonctions Lua liées au processeur sur le groupe de fils de libuv avec reactor.offload, pour que le réacteur continue de servir les autres calculs.
- [Lancer des processus enfants et se passer des connexions](run-processes-and-pass-connections.md) : Exécuter des programmes jusqu’à leur terme ou les laisser tourner avec hecate.reactor, dialoguer avec un enfant par un tube de messages et lui passer une connexion ouverte.
