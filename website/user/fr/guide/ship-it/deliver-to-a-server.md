---
description: Mettre l’étagère à livres sur un serveur Linux sans conteneur - construire une archive de livraison en CI, l’exécuter comme service systemd, changer de version avec un lien symbolique, revenir en arrière, et placer un proxy inverse devant pour TLS.
order: 2
source_hash: 1b3f49f6079d93ec
---

# Livrer sur un serveur

*Mon application fonctionne sur ma machine. Comment la mettre sur un serveur Linux, la garder en marche et la remplacer
par la version suivante ?*

Cette page emmène l’étagère à livres de votre dépôt jusqu’à un serveur Linux que vous atteignez par SSH, sans
conteneur. Si vous préférez les conteneurs, [Exécuter une application avec Docker Compose](run-with-docker-compose.md)
raconte la même histoire avec des images. Le serveur n’a besoin que de l’exécutable `hecate` et de rien d’autre : ni
Lua, ni LuaRocks, ni compilateur.

L’image d’abord. Une **livraison** (*release*) est une version de votre application, construite une fois et copiée en
bloc.

```mermaid
flowchart TD
    G["votre dépôt"] --> CI["CI<br/>installer, tester, empaqueter"]
    CI --> A["bookshelf-0.1.0-linux-x86_64.tar.gz"]
    A --> R["serveur<br/>/srv/bookshelf/releases/0.1.0"]
    L["current<br/>(un lien symbolique)"] --> R
    SD["systemd<br/>la garde en marche"] --> L
    P["proxy inverse<br/>port public, TLS"] --> SD
```

Le reste de la page construit cette image par le haut. Le code est le projet `examples/bookshelf-shipped`, l’étagère à
livres avec la configuration `http` de [la page précédente](http-limits-timeouts-and-tls.md).

## 1. Construire la livraison

Un serveur ne doit rien construire : il reçoit une archive terminée. Construisez-la en CI, sur le système
d’exploitation et l’architecture de processeur du serveur, parce que les dépendances qui contiennent du code C sont
compilées pour eux. Depuis le projet :

```sh
hecate install --frozen
hecate package
```

`hecate install --frozen` installe exactement ce que le fichier de verrou `hecate.lock` enregistre, et échoue si le
verrou et le manifeste divergent : la construction ne peut pas choisir une dépendance plus récente que celle que vous
avez testée. `hecate package` écrit ensuite deux fichiers : `bookshelf-0.1.0-linux-x86_64.tar.gz`, nommé d’après le
projet, sa version et la plateforme, et le même nom suivi de `.sha256`, une somme de contrôle pour vérifier la copie.

L’archive contient ce qui s’exécute : le manifeste `hecate.project.lua`, le verrou, `main.lua`, `src/`, `config/` et
`lua_modules/` (les dépendances installées), plus un fichier `RELEASE` qui enregistre les versions (du projet, de
hecate, de Lua) et la plateforme. Les tests, `.git`, `.hecate` et le site de documentation n’y sont pas. **Gardez les
secrets hors du projet** : l’archive est copiée un peu partout. Les mots de passe et les clés viennent de
l’environnement du serveur, comme le montre la section 3.

## 2. Exécuter les vérifications en CI

Les vérifications qui décident si une version peut être livrée s’exécutent en CI, à chaque envoi.
`hecate generate workflow ci` écrit `.github/workflows/ci.yml` (et `hecate new bookshelf --ci github` le fait pour un
nouveau projet). Sous Linux, macOS et Windows, le workflow installe l’exécutable avec l’action de mise en place
`hecate-framework/hecate-actions/setup`, puis exécute `hecate install --frozen`, `hecate test` et, pour un projet avec
un contrat, `hecate contract export` et `hecate contract lint`. Ajoutez `--doc` pour construire aussi la documentation.

Le workflow n’appelle que des commandes `hecate`, donc une exécution en CI se comporte comme une exécution sur votre
machine. La `version` qu’il donne à l’action de mise en place est la livraison de hecate, écrite `X.Y.Z-R` (par exemple
`0.4.0-1`, sans `v` ; une préversion s’écrit directement après `X.Y.Z` : `0.4.2rc1-1`). Après une mise à jour de
hecate, régénérez le fichier avec `--force` : la commande affiche d’abord la différence. Pour construire l’archive sur
la plateforme du serveur, ajoutez un job qui exécute `hecate install --frozen` et `hecate package`.

Trois autres workflows valent la peine :

- `hecate generate workflow contract` écrit `.github/workflows/contract.yml`. À chaque pull request, il exécute
  `hecate contract diff origin/<base branch>` et échoue sur un changement incompatible du contrat. Validez d’abord
  `openapi.json` sur la branche de base, avec `hecate contract export --output openapi.json`.
- `hecate generate workflow docs-pages` écrit `.github/workflows/docs.yml`. À chaque envoi sur la branche par défaut, il
  construit la documentation avec `hecate doc build --yes` et la publie sur GitHub Pages (réglez la source de Pages sur
  « GitHub Actions »).
- `hecate generate workflow release` écrit `.github/workflows/release.yml`. Quand vous poussez une étiquette, il teste
  et empaquette le projet sous Linux, macOS et Windows, puis crée un brouillon de livraison GitHub avec les archives,
  que vous publiez.

## 3. Préparer le serveur, une fois

Trois choses se mettent en place une fois : un utilisateur, un emplacement pour les livraisons, et le service.

**Un utilisateur et un emplacement.** Exécutez l’application sous un utilisateur à elle, sans shell, et donnez un
répertoire à chaque livraison :

```sh
sudo useradd --system --home-dir /srv/bookshelf --shell /usr/sbin/nologin bookshelf
sudo mkdir -p /srv/bookshelf/releases /etc/bookshelf
```

**La configuration de ce serveur.** Mettez-les dans un fichier que seuls root et le service peuvent lire,
`/etc/bookshelf/env`, un `NAME=value` par ligne :

```text
HECATE_ENV=production
HECATE_HTTP__PORT=8080
```

Les noms sont ceux de la [configuration](../../reference/glossary.md#configuration) : `HECATE_HTTP__PORT` règle la clé
`http.port` de l’étagère à livres. Un secret va ici aussi (un mot de passe de base de données, le chemin d’un fichier de
clé), jamais dans l’archive. L’application écoute sur `127.0.0.1` par défaut, donc seul un processus de cette machine
l’atteint : ce sera le proxy inverse de la section 5. N’ouvrez aucun port du pare-feu pour 8080.

**Le service.** [systemd](https://systemd.io/) est le programme qui démarre les services au démarrage de la machine, les
relance quand ils échouent, et les arrête proprement. Une *unité* est le fichier qui en décrit un.
`hecate generate systemd` l’écrit :

```sh
hecate generate systemd --user bookshelf --executable /usr/local/bin/hecate \
  --working-directory /srv/bookshelf/current \
  --environment-file /etc/bookshelf/env --output bookshelf.service
```

Lisez l’unité avant de l’installer. Elle exécute `hecate serve` dans le répertoire de travail, sous l’utilisateur que
vous avez nommé. Elle lit le fichier d’environnement. Elle relance le service quand il échoue (`Restart=on-failure`).
Elle l’arrête avec `SIGTERM` et attend 35 secondes avant de le tuer (`TimeoutStopSec=35`), un peu plus que les 30
secondes que l’application prend par défaut pour laisser finir les requêtes en cours : la
[période de grâce](../../reference/glossary.md#http). Et elle interdit au processus d’acquérir des privilèges.
`systemctl reload` envoie `SIGHUP`. `--workers` ajoute `--workers N` à la commande. Installez-la :

```sh
sudo cp bookshelf.service /etc/systemd/system/bookshelf.service
sudo systemctl daemon-reload
sudo systemctl enable bookshelf
```

`hecate serve` ne se transforme jamais en démon d’arrière-plan : c’est la plateforme qui gère le processus. C’est
pourquoi l’unité est si petite.

## 4. Déployer une livraison {#4-deploy-a-release}

Chaque livraison va dans son propre répertoire, et un lien symbolique, `current`, dit laquelle s’exécute. Un lien
symbolique est un nom qui pointe vers un autre chemin, et `ln -sfn` change sa cible en une seule étape.

```sh
sha256sum -c bookshelf-0.1.0-linux-x86_64.tar.gz.sha256
sudo mkdir /srv/bookshelf/releases/0.1.0
sudo tar -xzf bookshelf-0.1.0-linux-x86_64.tar.gz -C /srv/bookshelf/releases/0.1.0
sudo ln -sfn /srv/bookshelf/releases/0.1.0 /srv/bookshelf/current
sudo systemctl restart bookshelf
```

La première ligne vérifie que la copie est intacte. Les deux suivantes décompressent la livraison à côté des autres. Le
lien pointe ensuite vers elle, et `restart` arrête l’ancien processus en douceur et démarre le nouveau. Regardez-le :

```sh
systemctl status bookshelf
journalctl -u bookshelf -f
curl http://127.0.0.1:8080/health
```

```text
{"status":"ok"}
```

Pour **revenir en arrière**, faites pointer le lien vers la livraison précédente et redémarrez :
`ln -sfn /srv/bookshelf/releases/0.0.9 /srv/bookshelf/current`, puis `systemctl restart bookshelf`. L’ancien répertoire
est toujours là, intact. C’est l’intérêt d’un répertoire par livraison. Supprimez les plus anciens de temps en temps.

> [!WARNING] Un rechargement ne change pas de livraison
> `systemctl reload` remplace les processus workers un par un, sans interruption (voir
> [Déploiement multiprocessus](multi-process-deployment.md)), mais les nouveaux workers démarrent dans le répertoire où
> s’exécute le primaire, c’est-à-dire la livraison qui était courante quand le service a démarré. Un rechargement prend
> en compte les fichiers modifiés dans ce répertoire. Il ne suit pas un nouveau lien `current`. Pour changer de
> livraison, redémarrez. Un redémarrage laisse un court intervalle entre l’arrêt de l’ancien processus et l’écoute du
> nouveau : un proxy inverse qui réessaie le cache à la plupart des clients.

## 5. Placer un proxy inverse devant

Un **proxy inverse** est un serveur qui reçoit les requêtes de l’internet et les transmet à votre application. Il
possède les ports publics 80 et 443 et les certificats, et parle en HTTP simple à `127.0.0.1:8080`. Caddy le fait en
trois lignes, et obtient et renouvelle tout seul le certificat du nom :

```text
books.example.com {
    reverse_proxy 127.0.0.1:8080
}
```

nginx et le répartiteur de charge de votre cloud font le même travail. Avec cette conception, l’application n’a besoin
d’aucune clé `tls`. Le choix entre le proxy et l’application qui sert TLS elle-même est expliqué dans
[Définir les limites, les délais et TLS](http-limits-timeouts-and-tls.md#terminate-tls-in-the-application-or-in-front-of-it).
Retenez l’unique règle d’un proxy : donnez-lui un délai de keep-alive amont plus court que l’`idle_timeout` de
l’application, pour que le proxy ne réutilise jamais une connexion que l’application vient de fermer.

> [!NOTE] Pour aller plus loin : avant le premier déploiement
> [Avant la mise en production](../make-it-serious/before-going-to-production.md) est la liste de contrôle :
> l’environnement, les secrets, les journaux, la route du contrat, les workers. Parcourez-la une fois avant d’ouvrir le
> port.

## Pour aller plus loin

- [Définir les limites, les délais et TLS](http-limits-timeouts-and-tls.md) : ce que cette page a laissé de côté, les
  bornes du serveur et HTTPS sans proxy.
- [Déploiement multiprocessus](multi-process-deployment.md) : les workers, les signaux, la période de grâce et le
  rechargement progressif sur lesquels reposent `systemctl reload` et `stop`.
- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : la même livraison avec des images au lieu
  d’archives.
- [Configurer une application](../make-it-serious/configure-an-application.md) : les couches derrière
  `/etc/bookshelf/env`, et les fichiers de secrets.
- [Journaliser avec des enregistrements structurés](../make-it-serious/log-structured-records.md) : ce que vous montre
  `journalctl`, et comment le rendre utile.
