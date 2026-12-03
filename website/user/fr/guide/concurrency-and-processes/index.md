---
description: Comment fait-il plusieurs choses à la fois, et comment le contrôler ?
order: 6
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Concurrence et processus

*Comment fait-il plusieurs choses à la fois, et comment le contrôler ?*

Un service passe l’essentiel de son temps à attendre : un réseau, un disque, une base de données. Cette partie explique
comment hecate transforme cette attente en travail pour d’autres clients, et comment vous la contrôlez : démarrer
plusieurs choses à la fois, arrêter ce qui est trop lent, écarter un calcul lourd, utiliser plus d’un cœur.

Lisez la première page même si vous n’avez jamais vu de code qui attend. Elle part de zéro, avec des chronologies, et
les quatre autres pages s’appuient sur elle. Lisez ensuite ce que votre question exige.

```mermaid
flowchart TD
    M["1. Le modèle de concurrence<br/>ce qu’est attendre"] --> C["2. Faire du travail en même temps"]
    C --> D["3. Échéances et annulation"]
    M --> O["4. Déléguer le travail lié au processeur"]
    O --> P["5. Lancer des processus et transmettre des connexions"]
```

- [Le modèle de concurrence](concurrency-model.md) : ce qu’est un calcul qui attend, ce que sont une coroutine et le
  réacteur, et pourquoi un seul processus peut servir des milliers de clients. Commencez ici.
- [Faire du travail en même temps](concurrency.md) : chercher un livre auprès de trois services à la fois, prendre la
  première réponse, répartir le travail entre quelques workers, et garder un stock partagé juste.
- [Échéances et annulation](deadlines-and-cancellation.md) : le service est lent. Arrêtez d’attendre, et apprenez ce que
  laisse derrière elle une lecture, une écriture ou une acceptation annulée.
- [Déléguer le travail lié au processeur](offload-cpu-bound-work.md) : un calcul gèle tous les clients. Déplacez-le vers
  un fil du groupe et voyez ce qui peut le traverser.
- [Lancer des processus et transmettre des connexions](run-processes-and-pass-connections.md) : exécuter un programme, en
  garder un en vie, lui parler et lui remettre une connexion : les éléments derrière plusieurs workers.

Le code de ces pages est le projet testé `examples/bookshelf-concurrent` du dépôt.
