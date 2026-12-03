---
description: Ça tourne. Comment construire quelque chose de vrai ?
order: 3
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Passer au sérieux

*Ça tourne. Comment construire quelque chose de vrai ?*

Votre premier projet fonctionne : il répond aux requêtes et il a des tests. Une vraie application demande davantage, et
dans un certain ordre. D’abord, elle doit **refuser les entrées invalides** et dire pourquoi. Ensuite, elle doit
**répondre à ses propres erreurs** sous une forme qu’un client peut exploiter. Puis il lui faut des **réglages** qui
changent entre votre portable et un serveur, et des **journaux** qui disent ce qui s’est passé. En grandissant, elle a
besoin d’une **structure**, et ses clients ont besoin de son **contrat**. Enfin vient une **liste de vérifications**
avant de la mettre devant de vrais utilisateurs.

```mermaid
flowchart TD
    V["Valider les entrées<br/>refuser ce qui est faux"] --> E["Répondre aux erreurs<br/>dire ce qui s'est passé"]
    E --> C["Configurer<br/>une application, plusieurs environnements"]
    C --> L["Journaliser<br/>savoir ce qui s'est passé"]
    L --> B["Structurer<br/>modules fonctionnels"]
    B --> K["Publier le contrat<br/>pour les clients"]
    K --> P["Avant la production<br/>la liste de vérifications"]
```

L’étagère de la partie précédente grandit page après page, et chaque page se termine par un projet que vous pouvez
lancer : après la deuxième page, elle refuse les données invalides et répond à ses propres erreurs ; après la quatrième,
elle a des réglages et un journal ; après la sixième, elle est organisée en modules fonctionnels, et les deux dernières
pages lui donnent un contrat et une liste de vérifications. Les pages se lisent dans cet ordre, et chacune dit quelle
question suivante elle ouvre. Si vous avez un problème précis, allez directement à sa page : chacune part du problème et
explique ce dont elle a besoin.

- [Valider les entrées avec des schémas](validate-with-schemas.md) : un livre a besoin d’un ISBN de 13 chiffres et d’une
  année qui n’est pas 12. Ajoutez les règles, filtrez une liste à partir de la chaîne de requête, et lisez exactement ce
  que reçoit un client qui les enfreint.
- [Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) : l’ISBN est valide mais
  déjà sur l’étagère. Répondez à chaque erreur sous une seule forme standard, et voyez à quoi ressemble un bogue pour un
  client.
- [Configurer une application](configure-an-application.md) : le même code doit tourner sur votre portable, dans les
  tests et sur un serveur, avec un mot de passe de base de données que personne ne doit lire. Déclarez des réglages,
  superposez-les en couches, et voyez d’où vient chaque valeur.
- [Journaliser des enregistrements structurés](log-structured-records.md) : retrouver après coup ce qui s’est passé.
  Écrivez des enregistrements avec des champs, marquez chaque enregistrement d’une requête avec son identifiant, et
  gardez les mots de passe hors du journal.
- [Construire une application avec des modules fonctionnels](build-an-application.md) : livres, auteurs, statistiques.
  Mettez chaque fonctionnalité à sa place, laissez les contrôleurs recevoir leurs services, et faites refuser un
  assemblage erroné dès le démarrage.
- [Servir et exporter le contrat](serve-and-export-the-contract.md) : donnez la description exacte de votre API à ceux
  qui l’appellent, vérifiez-la avec le lint, et repérez un changement incompatible avant qu’un client ne le fasse.
- [Avant la mise en production](before-going-to-production.md) : le dernier regard. Une liste de vérifications et un
  script, de l’environnement à l’arrêt, qui mène à la partie suivante.

Quand vous savez répondre à ces questions, l’étagère est prête à quitter votre machine : poursuivez avec
[Livrer](../ship-it/index.md) pour la livrer, ou avec [Encaisser le trafic réel](../handle-real-traffic/index.md) pour
ce qui se passe quand de vrais clients utilisent votre API avec des formulaires, des fichiers, des flux et d’autres
services.
