---
description: Qu’y a-t-il en dessous ? Connexions, datagrammes, TLS, Unicode et modèle objet, expliqués depuis les principes premiers.
order: 7
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Jusqu’au réseau

*Qu’y a-t-il en dessous ?*

Tout ce qui précède reposait sur quelque chose que vous n’avez jamais eu à regarder : des octets qui traversent un réseau,
des messages HTTP bâtis avec eux, des sessions chiffrées, du texte sous de multiples graphies, et une seule façon de
fabriquer des objets. Cette partie regarde en dessous, pour le jour où vous écrirez votre propre protocole, déboguerez une
connexion, règlerez une limite ou vous demanderez sur quoi repose une promesse du cadre applicatif.

C’est la partie la plus avancée du guide et la moins visitée, et elle reste complète. Aucune page ne suppose que vous
connaissiez le protocole dont elle parle : chacune commence par dire ce qu’est la chose, pourquoi elle existe et comment
elle fonctionne, et ne montre le code qu’ensuite. Le code est le projet `examples/bookshelf-network` : un petit worker
d’étagère qui répond à une ligne par une ligne, en TCP, sur un socket local et en TLS, plus des scripts qui montrent
HTTP sous forme d’octets, des noms d’auteurs et des classes. Tout le réseau reste sur l’interface de bouclage.

```mermaid
flowchart TD
    T["Le modèle de transport<br/>flux, suspension, contre-pression"] --> H["Le modèle HTTP<br/>messages et limites"]
    T --> C["Se connecter et servir en TCP<br/>un worker à vous"]
    C --> U["UDP, sockets locaux, DNS<br/>les autres transports"]
    C --> S["TLS, confiance et sécurité<br/>ce qu’il protège"]
    S --> L["Client et serveur TLS<br/>chiffrer le worker"]
    N["Normaliser des chaînes Unicode<br/>un auteur, une graphie"]
    O["Le modèle objet<br/>une seule façon de faire des objets"]
```

Les deux premières pages sont des essais. Lisez-les d’abord si vous êtes curieux de savoir comment cela fonctionne ;
passez à la troisième si vous voulez écrire du code. Les deux dernières pages ne dépendent pas du tout du réseau.

- [Le modèle de transport](transport-model.md) : ce qu’est une connexion réseau, pourquoi un flux ne garde pas vos
  messages séparés, pourquoi un appel se suspend au lieu de vous rappeler, et ce qui se passe quand l’autre côté est
  lent, silencieux ou grossier.
- [Le modèle HTTP](http-model.md) : une requête HTTP et sa réponse octet par octet, où finit un message, comment vit une
  connexion, et pourquoi chaque limite du serveur a la valeur par défaut qu’elle a.
- [Se connecter et servir en TCP](connect-and-serve-over-tcp.md) : construire le worker de l’étagère : un protocole en
  lignes, une boucle d’acceptation qui sert de nombreux clients, et ce que lit un client quand personne n’écoute.
- [UDP, sockets Unix, tubes nommés et DNS](udp-pipes-and-dns.md) : comment un nom devient une adresse, quand un
  datagramme vaut mieux qu’un flux, et comment servir un programme de la même machine.
- [TLS, confiance et sécurité](tls-trust-and-security.md) : ce que TLS protège et ce qu’il ne protège pas, comment un
  client décide de faire confiance à un serveur, et les protections qui n’ont aucun interrupteur.
- [Client et serveur TLS](tls-client-and-server.md) : placer TLS sous le worker, faire confiance à une autorité privée,
  exiger des certificats de client et lire chaque échec.
- [Normaliser des chaînes Unicode](normalise-unicode-strings.md) : pourquoi deux noms d’auteurs qui se ressemblent sont
  des octets différents, et comment n’en faire qu’un.
- [Le modèle objet](object-model.md) : pourquoi Hecate a exactement une façon de fabriquer un objet, et ce que l’on
  vérifie d’une classe, d’un trait et d’une interface.
