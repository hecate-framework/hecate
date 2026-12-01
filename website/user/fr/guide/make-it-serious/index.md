---
description: Ça tourne. Comment construire quelque chose de réel ?
order: 3
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Passer au sérieux

*Ça tourne. Comment construire quelque chose de réel ?*

Votre premier projet fonctionne. Ces guides en font une application de confiance : entrées validées, erreurs utiles, configuration, journaux, une structure qui tient la charge, un contrat publié et une liste de contrôle avant la production.

- [Valider des valeurs avec des schémas](../../../../user/en/guide/make-it-serious/validate-with-schemas/) *(page en anglais pour l’instant)* : Déclarer des schémas avec hecate.schema, valider et convertir des valeurs avec des chemins d’erreur JSON Pointer, construire des instances de vos classes et émettre du JSON Schema 2020-12.
- [Faire correspondre les erreurs du domaine à des détails de problème](../../../../user/en/guide/make-it-serious/map-domain-errors-to-problem-details/) *(page en anglais pour l’instant)* : Transformer les erreurs de votre domaine en détails de problème RFC 9457 avec hecate.problem - classes intégrées, problem.define, renvoyer ou lever un problème, la garde et errors.expose_details.
- [Configurer une application](configure-an-application.md) : Configurer une application avec hecate.config - couches, variables d’environnement, secrets, validation au démarrage et clés du framework pour la journalisation, la profondeur et l’arrêt.
- [Journaliser des enregistrements structurés](log-structured-records.md) : Journaliser des enregistrements structurés avec hecate.log, attacher un contexte à un journaliseur, masquer les secrets et limiter le volume.
- [Construire une application avec des modules de fonctionnalité](build-an-application.md) : Construire une application avec hecate.Application - des modules de fonctionnalité qui regroupent contrôleurs et modules de routes, des réponses avec hecate.respond, les échecs comme problèmes, et le démarrage de l’application.
- [Servir et exporter le contrat](serve-and-export-the-contract.md) : Servir le document OpenAPI 3.1 d’une application, l’exporter en JSON depuis le code et le contrôler avec hecate.openapi - l’option openapi, ses valeurs par défaut et les règles du contrôle de style.
- [Avant la mise en production](before-going-to-production.md) : Une liste de contrôle de ce qu’il faut vérifier avant de déployer une application hecate - environnement, journalisation et masquage, secrets, détails d’erreur, journal d’accès, écoute et limites, workers et arrêt.
