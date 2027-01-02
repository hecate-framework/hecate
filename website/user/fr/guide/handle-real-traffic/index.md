---
description: Que se passe-t-il quand de vrais clients l’utilisent ?
order: 4
source_hash: d47536eb9711f407
---

# Encaisser le trafic réel

*Que se passe-t-il quand de vrais clients l’utilisent ?*

La bibliothèque fonctionne, et ses tests passent. Les vrais clients sont moins polis que les tests. Ils envoient des chemins qui se recouvrent, des formulaires et des fichiers, du JSON écrit par d’autres systèmes, des fichiers trop gros pour tenir en mémoire. La bibliothèque doit à son tour appeler d’autres services, qui sont lents, déménagent et tombent en panne. Cette partie suit la bibliothèque à mesure qu’elle rencontre chacune de ces situations, une question à la fois. Elle prolonge le projet de la partie précédente, sous le nom `examples/bookshelf-traffic`.

```mermaid
flowchart TD
    R["Router<br/>quel code répond ?"] --> S["Servir<br/>une vraie socket, un arrêt propre"]
    S --> F["Filtrer<br/>qui appelle ?"]
    F --> J["JSON<br/>qu'est-ce qui change sur le fil ?"]
    J --> M["Formulaires et fichiers<br/>que ne faut-il pas croire ?"]
    M --> T["Flux<br/>un contenu trop gros pour être gardé"]
    T --> C["Client<br/>un autre service échoue"]
    C --> D["Conteneur<br/>qui construit quoi ?"]
    D --> O["Documenter<br/>pour les utilisateurs et pour l'équipe"]
```

Cette partie n’est pas faite pour être lue d’une traite. Chaque page répond à une question et se termine en nommant la suivante. Sautez directement à celle que vous avez. L’ordre ci-dessous est celui dans lequel les questions se posent habituellement.

- [Acheminer les requêtes](route-requests.md) : vos routes commencent à se recouvrir, `/books/export` et `/books/{id}`. Laquelle l’emporte, que lit un client quand aucune ne convient, et comment construire une URL sans l’écrire deux fois ?
- [Servir du HTTP](serve-http.md) : un serveur n’est qu’une fonction appelée à chaque requête. Placez la bibliothèque sur une vraie socket, posez un cookie, voyez à quoi ressemble une erreur vue de l’extérieur, et arrêtez-vous sans couper une requête en cours.
- [Filtres](filters.md) : protégez les routes d’écriture par un jeton porteur, et laissez une page web d’un autre site appeler l’API, avec du code qui enveloppe chaque action au lieu de vivre dans chacune.
- [Encoder et décoder du JSON](encode-and-decode-json.md) : un grand identifiant qui garde ses derniers chiffres, une liste vide qui reste une liste, un `null` qui n’est pas une absence, et une erreur qui vous donne la ligne et la colonne.
- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) : recevoir une image de couverture pour un livre, et comprendre pourquoi le nom de fichier et le type de média que le client envoie ne sont que des affirmations.
- [Diffuser du contenu HTTP](stream-http-content.md) : exporter un catalogue de toute taille et importer un fichier de toute taille avec une mémoire qui ne grossit pas.
- [Utiliser le client HTTP](use-the-http-client.md) : interroger un autre service sur un ISBN, et nommer chacune des façons dont il peut échouer : inconnu, trop lent, cassé, déplacé, disparu.
- [Utiliser le conteneur](use-the-container.md) : la recherche a besoin d’un client, d’une URL et d’un délai. Laissez le conteneur les construire une seule fois, donnez à chaque requête son propre audit, et refusez un mauvais câblage au démarrage.
- [Utiliser SQL](use-sql.md) : conserver les livres dans une base : un pool de connexions pour de nombreuses
  requêtes, une transaction avec des points de sauvegarde, des paramètres passés sans risque.
- [Utiliser PostgreSQL](use-postgresql.md), [SQLite](use-sqlite.md), [MySQL et MariaDB](use-mysql.md) : se connecter à sa
  base, et savoir comment ses valeurs et ses erreurs arrivent dans votre code.
- [Utiliser Redis](use-redis.md) : un cache et une notification quand un livre change. Commandes, pipelines, transactions et abonnements, et ce qu’un appel annulé fait à la connexion.
- [Utiliser l’ORM](use-orm.md) : la bibliothèque a des auteurs et des livres. Faire correspondre des classes à des relations sans leur apprendre l’existence de la base, écrire d’un coup les changements d’une transaction métier, et charger une association avec une requête au lieu d’une par livre.
- [Migrer le schéma](migrate-the-schema.md) : changer le schéma de la base avec des fichiers de migration réversibles,
  appliqués dans l’ordre.
- [Hacher les mots de passe](hash-passwords.md) : la bibliothèque reçoit des comptes. Que conserver, pour qu’une base de
  données volée ne livre pas les mots de passe ?
- [Connecter les utilisateurs avec des sessions](use-sessions.md) : inscription, connexion et déconnexion pour un
  navigateur.
- [Accepter des jetons porteurs](use-bearer-tokens.md) : vérifier le JSON Web Token qu’envoie un programme.
- [Autoriser les requêtes](authorise-requests.md) : exiger des portées, appliquer une politique, et déclarer les deux
  dans le contrat.
- [Documenter votre projet](document-your-project.md) : construire un site de documentation pour les personnes qui appellent l’API et un pour l’équipe, avec l’outil qui construit celui-ci.

Quand votre application rencontre le trafic réel, continuez avec [La mise en service](../ship-it/index.md) : limites, TLS, conteneurs et
plusieurs processus.
