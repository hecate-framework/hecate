---
description: Comment fait-il plusieurs choses à la fois, et comment le contrôler ?
order: 6
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Concurrence et processus

*Comment fait-il plusieurs choses à la fois, et comment le contrôler ?*

Un service passe l’essentiel de son temps à attendre : un réseau, un disque, une base de données. Cette partie explique
comment hecate transforme cette attente en travail pour d’autres clients, et comment vous la contrôlez : lancer
plusieurs choses à la fois, arrêter ce qui est trop lent, écarter un calcul lourd, utiliser plusieurs cœurs.

Les cinq pages sont en anglais pour l’instant.

- [Le modèle de concurrence](../../../../user/en/guide/concurrency-and-processes/concurrency-model/) (page en anglais
  pour l’instant) : ce qu’est un calcul qui attend, une coroutine, le réacteur. À lire en premier.
- [Faire du travail en même temps](../../../../user/en/guide/concurrency-and-processes/concurrency/) (page en anglais
  pour l’instant) : fork, join, select, canaux, sémaphore et mutex.
- [Échéances et annulation](../../../../user/en/guide/concurrency-and-processes/deadlines-and-cancellation/) (page en
  anglais pour l’instant) : arrêter d’attendre, et ce que laisse chaque opération annulée.
- [Déléguer le travail lié au processeur](../../../../user/en/guide/concurrency-and-processes/offload-cpu-bound-work/)
  (page en anglais pour l’instant) : `reactor.offload` et le groupe de fils.
- [Lancer des processus et se passer des connexions](../../../../user/en/guide/concurrency-and-processes/run-processes-and-pass-connections/)
  (page en anglais pour l’instant) : `run_process`, `spawn`, tube de messages, passation de connexion.
