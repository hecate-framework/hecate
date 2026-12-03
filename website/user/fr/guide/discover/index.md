---
description: Qu’est-ce que hecate, et à quel besoin répond-il ?
order: 1
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Découvrir

*Qu’est-ce que hecate, et à quel besoin répond-il ?*

Commencez ici si vous n’avez jamais utilisé le framework. Ces pages expliquent à quoi sert hecate et les idées sur
lesquelles il repose, avec des schémas, avant que vous n’écriviez du code. Lisez-les dans cet ordre : chacune répond à
la question que soulève la précédente.

```mermaid
flowchart TD
    A["Qu’est-ce que hecate ?<br/>Le besoin et l’idée"] --> B["Concepts clés<br/>La carte des idées"]
    B --> C["La vie d’une requête<br/>Le chemin, pas à pas"]
    C --> D["Schémas et contrats<br/>Pourquoi les données se décrivent elles-mêmes"]
    D --> E["Démarrer<br/>Votre premier projet"]
```

- [Qu’est-ce que hecate ?](what-is-hecate.md) : le problème d’une API dont les routes, les vérifications, les erreurs,
  la documentation et les tests divergent, et l’idée qui y répond : déclarer une route et ses schémas une seule fois.
  Avec un exemple complet et ce qui fonctionne aujourd’hui.
- [Concepts clés](key-concepts.md) : le contrat, le chemin d’une requête, la concurrence qui se lit comme du code
  séquentiel, les détails de problème, la configuration, les modules et le conteneur, le modèle objet et les paquets,
  un schéma chacun.
- [La vie d’une requête](life-of-a-request.md) : ce qui arrive à une requête HTTP dans hecate, de la connexion lue par le réacteur à la réponse écrite - filtres, routage, validation, l’action et sérialisation.
- [Schémas et contrats](schemas-and-contracts.md) : pourquoi hecate.schema décrit les types comme des données d’exécution, en quoi la validation, la coercition et la construction diffèrent, ce que l’ensemble de présence enregistre, et les bornes et limites à connaître.

Quand vous êtes prêt à exécuter quelque chose, passez à [Démarrer](../start/index.md).
