---
description: Qu’y a-t-il en dessous ?
order: 7
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Jusqu’au réseau

*Qu’y a-t-il en dessous ?*

Sujets avancés et moins fréquentés : TCP, UDP, DNS, TLS, Unicode, et les essais qui expliquent le modèle de message HTTP, le modèle de transport, la confiance TLS et le modèle objet.

- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : Se connecter à un serveur TCP, accepter des connexions, lire et écrire des lignes, fermer une seule direction d’une connexion et résoudre des noms d’hôte avec hecate.net.
- [UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) : Échanger des datagrammes UDP, écouter sur des sockets Unix et des tubes nommés Windows, et résoudre des noms d’hôte avec hecate.net.
- [Client et serveur TLS](tls-client-and-server.md) : Ouvrir des connexions TLS avec le magasin de confiance du système ou une autorité privée, servir en TLS avec l’acceptation en deux temps, négocier ALPN, exiger des certificats clients et lire les erreurs TLS.
- [Normaliser des chaînes Unicode](normalise-unicode-strings.md) : Mettre des chaînes UTF-8 en forme de normalisation C ou D avec hecate.unicode, comparer des noms qui se ressemblent, lire les erreurs et savoir quelle version d’Unicode est utilisée.
- [Le modèle HTTP](http-model.md) : Comment hecate.http modélise les messages, mène une connexion de l’acceptation à la fermeture, borne chaque ressource, et pourquoi ses limites ont les valeurs par défaut qu’elles ont.
- [Le modèle de transport](transport-model.md) : Comment hecate déplace des octets sur le réseau : flux, suspension plutôt que rappels, contre-pression, fermeture partielle, tampons, règles d’annulation et pourquoi close ne suspend jamais.
- [Confiance TLS et valeurs par défaut de sécurité](tls-trust-and-security.md) : Pourquoi hecate vérifie les serveurs TLS avec le vérificateur du système d’exploitation, ce qu’ajoute ca_pem, ce qui ne peut pas être désactivé, et les réserves propres à chaque plateforme sur la révocation et la durée de vie des certificats.
- [Le modèle objet : classes, traits, interfaces](object-model.md) : Pourquoi hecate a un seul modèle objet, et comment il fonctionne - classes à héritage simple, traits à conflits explicites, interfaces vérifiées à la finalisation, classes-valeurs et hiérarchie d’erreurs.
