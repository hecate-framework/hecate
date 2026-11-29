---
title: Guides pratiques
description: Des recettes qui résolvent un problème précis avec hecate, écrites pour hecate 0.x et Lua 5.5.
hecate: "0.x"
lua: "5.5"
order: 0
source_revision: 9c2e1670e2e08b919db0b4399100c4b46c00a2a0
---

# Guides pratiques

Chaque guide résout un problème et suppose que vous connaissez les bases. Pour comprendre les
raisons d’une recette, lisez la page correspondante de la section
[Explications](../explanation/index.md).

## Réseau et processus

- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : se connecter, accepter des
  connexions, lire et écrire des lignes, fermer une seule direction, résoudre des noms.
- [Client et serveur TLS](tls-client-and-server.md) : faire confiance au magasin du système ou à
  une autorité privée, servir en TLS, exiger des certificats clients, lire les erreurs TLS.
- [Échéances et annulation sur les flux](deadlines-and-cancellation.md) : borner une connexion,
  une lecture ou une acceptation, et savoir ce que laisse une opération annulée.
- [UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) : les transports autres que TCP.
- [Lancer des processus enfants et se passer des connexions](run-processes-and-pass-connections.md) :
  `run_process`, `spawn`, le tube de messages et le transfert d’une connexion à un enfant.
- [Déléguer le travail lié au processeur au groupe de fils](offload-cpu-bound-work.md) : `reactor.offload`, fonctions
  autonomes, valeurs qui traversent, erreurs, annulation et taille du groupe.
- [Concurrence](concurrency.md) : fork et join, portées, select, échéances, canaux, et un mutex pour l’état partagé.

## Application

- [Déploiement multi-processus, arrêt en douceur et sondes de santé](multi-process-deployment.md) : workers,
  stratégies, signaux, période de grâce, rechargement progressif et route de santé.
- [Avant la mise en production](before-going-to-production.md) : une liste de contrôle de l’environnement, des détails
  d’erreur, de la journalisation et du masquage, des secrets, du journal d’accès, de l’écoute et des limites, des
  workers et de l’arrêt.
- [Servir et exporter le contrat](serve-and-export-the-contract.md) : servir le document OpenAPI 3.1, l’exporter en
  JSON, le contrôler et le comparer.

## HTTP

- [Acheminer les requêtes](route-requests.md) : gabarits de chemin, précédence, 404 et 405 avec
  `Allow`, décodage des pourcentages et segments point, routage inverse.
- [Valider des valeurs avec des schémas](validate-with-schemas.md) : déclarer des schémas, collecter les
  violations avec des chemins JSON Pointer, émettre du JSON Schema.

## Structure de l’application

- [Construire une application avec des modules de fonctionnalité](build-an-application.md) : contrôleurs et modules de routes regroupés en modules, `hecate.respond`, problèmes, démarrage.
- [Tester une application](test-an-application.md) : cas de test, démarrage de l’application avec des fakes, client
  en processus, couverture de routes, valeurs générées et propriétés avec réduction.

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
