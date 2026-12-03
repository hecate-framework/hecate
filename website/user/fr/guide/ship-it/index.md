---
description: Comment le mettre sur un serveur ?
order: 5
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Livrer

*Comment le mettre sur un serveur ?*

L’étagère à livres fonctionne sur votre machine, où chaque client, c’est vous. Un vrai serveur rencontre des clients
lents, des requêtes énormes et l’internet ouvert ; il doit démarrer tout seul, survivre à un plantage, s’arrêter sans
couper une requête et être remplacé par la version suivante. Cette partie répond à ces questions dans l’ordre où elles
se posent : d’abord **protéger** le serveur, ensuite le **livrer**, puis le **faire tourner sur tous les cœurs**.

```mermaid
flowchart TD
    L["Protéger<br/>limites, délais, TLS"] --> D["Livrer<br/>un serveur Linux, ou des conteneurs"]
    D --> C["Voir le contrat<br/>un visualiseur dans Compose"]
    C --> M["Utiliser tous les cœurs<br/>workers, signaux, rechargement"]
```

Les pages prolongent le projet `examples/bookshelf-shipped`, l’étagère à livres avec ses limites, ses fichiers TLS et
ses workers réglés par la configuration. Chaque page se termine par les questions qui viennent ensuite. Lisez-les dans
cet ordre, ou allez directement à celle dont vous avez besoin.

- [Définir les limites, les délais et TLS du serveur HTTP](http-limits-timeouts-and-tls.md) : ce qu’un mauvais client
  peut faire à votre serveur, comment chaque limite l’arrête, et ce qu’est un certificat, pour que vous puissiez servir
  du HTTPS et savoir pourquoi un client lui fait confiance.
- [Livrer sur un serveur](deliver-to-a-server.md) : une archive de livraison construite en CI, un service systemd, un
  lien symbolique pour changer de version et revenir en arrière, et un proxy inverse devant : votre application sur un
  serveur Linux, sans conteneur.
- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : ce que sont une image, un conteneur et
  Compose, les deux images de hecate, un environnement de développement qui recharge à chaque modification et une image
  de production verrouillée.
- [Rendre le contrat avec Docker Compose](render-the-contract-with-docker-compose.md) : lire votre contrat comme une
  page web à côté de l’application en marche, et comprendre pourquoi un navigateur a besoin de CORS pour que cela
  fonctionne.
- [Service multiprocessus](multi-process-serving.md) : pourquoi un processus n’utilise qu’un cœur, pourquoi les workers
  ne partagent rien, et comment ils partagent un même port.
- [Déploiement multiprocessus, arrêt en douceur et sondes de santé](multi-process-deployment.md) : démarrer les workers,
  les arrêter sans perdre une requête, les remplacer par du nouveau code sans interruption, et répondre à une sonde de
  santé.

Quand la question concerne la concurrence à l’intérieur d’un seul processus, allez à
[Concurrence et processus](../concurrency-and-processes/index.md). La liste de contrôle qui rassemble ces pages est
[Avant la mise en production](../make-it-serious/before-going-to-production.md).
