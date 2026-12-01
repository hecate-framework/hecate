---
title: Guides pratiques
description: Des recettes qui résolvent un problème précis avec hecate, écrites pour hecate 0.x et Lua 5.5.
hecate: "0.x"
lua: "5.5"
order: 0
source_revision: f62de47628a7cbc826cbe20a83b080a97487b6ac
---

# Guides pratiques

Chaque guide résout un problème et suppose que vous connaissez les bases. Pour comprendre les
raisons d’une recette, lisez la page correspondante de la section
[Explications](../explanation/index.md).

## Projets et livraison

- [Installer hecate](install-hecate.md) : les archives de publication et leurs sommes de contrôle, les paquets Linux
  (deb, rpm, Arch, Alpine), l’archive zip Windows et l’archive macOS.
- [Créer et exécuter un projet](create-and-run-a-project.md) : `hecate new`, `install`, `test`, `serve`, le contrat, la
  documentation et les dépendances, avec la commande `hecate`.
- [Livrer sur un serveur](deliver-to-a-server.md) : une archive de livraison, une unité systemd, des versions derrière
  un lien symbolique et un proxy inverse, sans Docker.

## Réseau et processus

- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : se connecter, accepter des
  connexions, lire et écrire des lignes, fermer une seule direction, résoudre des noms.
- [Client et serveur TLS](tls-client-and-server.md) : faire confiance au magasin du système ou à
  une autorité privée, servir en TLS, exiger des certificats clients, lire les erreurs TLS.
- [Échéances et annulation sur les flux](deadlines-and-cancellation.md) : borner une connexion,
  une lecture ou une acceptation, et savoir ce que laisse une opération annulée.
- [UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) : les transports autres que TCP.
- [Lancer des processus enfants et se passer des connexions](run-processes-and-pass-connections.md) :
  `run_process`, `spawn`, le tube de messages et le transfert d’une connexion à un enfant.
- [Déléguer le travail lié au processeur au groupe de fils](offload-cpu-bound-work.md) : `reactor.offload`, fonctions
  autonomes, valeurs qui traversent, erreurs, annulation et taille du groupe.
- [Concurrence](concurrency.md) : fork et join, portées, select, échéances, canaux, et un mutex pour l’état partagé.

## Application

- [Configurer une application](configure-an-application.md) : couches, variables d’environnement, secrets, validation
  au démarrage, clés de journalisation et de profondeur.
- [Faire correspondre les erreurs du domaine à des détails de problème](map-domain-errors-to-problem-details.md) : les
  classes de problème intégrées, les vôtres avec `problem.define`, renvoyées ou levées, la garde et
  `errors.expose_details`.
- [Construire une application avec des modules de fonctionnalité](build-an-application.md) : contrôleurs et modules de routes regroupés en modules, `hecate.respond`, problèmes, démarrage.
- [Filtres](filters.md) : les quatre couches de la chaîne et leur ordre, l’authentification et CORS écrits comme des
  filtres.
- [Déploiement multi-processus, arrêt en douceur et sondes de santé](multi-process-deployment.md) : workers,
  stratégies, signaux, période de grâce, rechargement progressif et route de santé.
- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : un fichier Compose pour le
  développement (image de construction, rechargement) et un pour la production (image d’exécution, lecture seule,
  sans compilateur).
- [Rendre le contrat avec Docker Compose](render-the-contract-with-docker-compose.md) : l’application dans l’image
  d’exécution publiée et un Swagger UI épinglé, reliés par CORS.
- [Avant la mise en production](before-going-to-production.md) : une liste de contrôle de l’environnement, des détails
  d’erreur, de la journalisation et du masquage, des secrets, du journal d’accès, de l’écoute et des limites, des
  workers et de l’arrêt.

## HTTP

- [Servir du HTTP](serve-http.md) : démarrer un serveur, écrire une action, répondre avec du JSON et des détails de
  problème, poser des cookies, arrêter.
- [Diffuser du contenu HTTP](stream-http-content.md) : lire le contenu d’une requête morceau par morceau et
  diffuser une réponse en flux.
- [Utiliser le client HTTP](use-the-http-client.md) : requêtes, connexions poolées, redirections, échéances et échecs.
- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) : formulaires urlencoded, téléversements et
  noms de fichiers non fiables.
- [Définir les limites, les délais et TLS du serveur HTTP](http-limits-timeouts-and-tls.md) : chaque borne, sa valeur
  par défaut, et HTTPS.
- [Acheminer les requêtes](route-requests.md) : gabarits de chemin, précédence, 404 et 405 avec
  `Allow`, décodage des pourcentages et segments point, routage inverse.
- [Valider des valeurs avec des schémas](validate-with-schemas.md) : déclarer des schémas, collecter les
  violations avec des chemins JSON Pointer, émettre du JSON Schema.

## Structure de l’application

- [Utiliser le conteneur](use-the-container.md) : enregistrer des services, choisir des durées de vie, valider le
  graphe au démarrage, résoudre par injection par constructeur, fermer les services et les remplacer dans les tests.
- [Tester une application](test-an-application.md) : cas de test, démarrage de l’application avec des fakes, client
  en processus, couverture de routes, valeurs générées et propriétés avec réduction.
- [Servir et exporter le contrat](serve-and-export-the-contract.md) : l’option `openapi`, le document servi, l’export
  en JSON, le contrôle et la comparaison des changements incompatibles.

## Performances

- [Mesurer les performances](../../../maintainer/fr/how-to/measure-performance/) : exécuter le benchmark d’écho TCP, lire ses
  chiffres et comparer une modification à sa base.

## Données

- [Encoder et décoder du JSON](encode-and-decode-json.md) : entiers et flottants, `null`, tableaux
  vides, sortie canonique et erreurs de décodage.
- [Normaliser des chaînes Unicode](normalise-unicode-strings.md) : comparer des noms en forme de normalisation C,
  décomposer, lire les erreurs, connaître et changer la version d’Unicode.
- [Journaliser des enregistrements structurés](log-structured-records.md) : gravités, contexte,
  puits, secrets et limites de volume.
