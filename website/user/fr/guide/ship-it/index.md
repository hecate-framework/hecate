---
description: Comment le mettre sur un serveur ?
order: 5
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Livrer

*Comment le mettre sur un serveur ?*

Limites et délais, TLS, livraison sur un serveur, conteneurs, plusieurs processus et arrêt en douceur.

- [Définir les limites, les délais et TLS du serveur HTTP](http-limits-timeouts-and-tls.md) : Définir les limites, les délais et les options TLS de hecate.http.Server, lire les valeurs par défaut, et configurer la confiance TLS de hecate.http.Client.
- [Livrer sur un serveur](deliver-to-a-server.md) : Livrer une application hecate sur un serveur sans Docker : une archive de livraison, une unité systemd, un lien symbolique pour changer de version et un proxy inverse pour TLS.
- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : Exécuter une application hecate avec Docker Compose, en développement (image de construction, rechargement, visionneuse du contrat) et en production (image d’exécution, lecture seule, sans compilateur).
- [Rendre le contrat avec Docker Compose](render-the-contract-with-docker-compose.md) : Rendre le contrat OpenAPI d’une application dans Swagger UI avec Docker Compose - l’application dans l’image d’exécution publiée et une image de visionneuse épinglée.
- [Déploiement multi-processus, arrêt en douceur et sondes de santé](multi-process-deployment.md) : Servir une application hecate avec plusieurs processus workers, l’arrêter en douceur, remplacer ses workers sans interruption et répondre aux sondes de santé avec une route ordinaire.
- [Service multiprocessus](multi-process-serving.md) : La conception du service multiprocessus dans hecate (ADR 0023) : workers sans état partagé, un primaire, deux stratégies d’écoute et un tube de messages, et ce qui existe aujourd’hui.
