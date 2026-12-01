---
description: Que se passe-t-il quand de vrais clients l’utilisent ?
order: 4
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Encaisser le trafic réel

*Que se passe-t-il quand de vrais clients l’utilisent ?*

Le routage en profondeur, les filtres, le JSON, les formulaires et les envois de fichiers, la diffusion en continu et l’appel d’autres services.

- [Acheminer les requêtes](route-requests.md) : Déclarer des routes comme des données, les compiler avec hecate.router, apparier des requêtes avec des segments statiques, paramétrés et génériques, répondre 404 et 405 avec Allow, et construire des URL à partir des noms de routes.
- [Servir du HTTP](serve-http.md) : Servir du HTTP/1.1 avec hecate.http.Server, écrire une action qui renvoie des chaînes, du JSON et des détails de problème, lire la requête, poser des cookies et arrêter le serveur en douceur.
- [Filtres](filters.md) : Envelopper des actions avec des filtres, la chaîne de responsabilité de hecate.kernel - les quatre niveaux et leur ordre, les court-circuits, l’authentification et CORS écrits comme des filtres, et ce qui n’existe pas encore.
- [Encoder et décoder du JSON](encode-and-decode-json.md) : Encoder et décoder du JSON avec hecate.json, distinguer entiers et flottants, écrire null et les tableaux vides, borner une entrée hostile et lire les erreurs de décodage.
- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) : Lire des formulaires urlencoded et des téléversements multipart dans une action, ne jamais faire confiance au nom de fichier d’un client, et envoyer des formulaires et des messages multipart avec le client.
- [Diffuser du contenu HTTP](stream-http-content.md) : Lire le contenu d’une requête fragment par fragment, diffuser une réponse avec une fonction, et savoir comment le serveur cadre, borne et purge le contenu.
- [Utiliser le client HTTP](use-the-http-client.md) : Envoyer des requêtes avec hecate.http.Client, lire ou diffuser les réponses, réutiliser des connexions du pool, suivre les redirections, fixer des délais et traiter les échecs.
- [Utiliser le conteneur](use-the-container.md) : Lier des services dans un conteneur, choisir des durées de vie singleton, scoped ou transient, valider le graphe au démarrage, résoudre par injection par constructeur, fermer les services et les remplacer dans les tests avec hecate.container.
