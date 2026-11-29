---
description: Une liste de contrôle de ce qu’il faut vérifier avant de déployer une application hecate - environnement, journalisation et masquage, secrets, détails d’erreur, journal d’accès, écoute et limites, workers et arrêt.
hecate: "0.x"
lua: "5.5"
order: 15
source_revision: 2d1454139f302f0187359e251e0eada379cc6e0f
---

# Avant la mise en production

Ce guide est une liste de contrôle à parcourir avant de déployer une application construite avec `hecate.kernel`. Il
est écrit pour hecate 0.x et Lua 5.5.

Chaque point nomme la clé ou l’option qui le commande, et sa valeur par défaut. La plupart des valeurs par défaut sont
déjà le choix sûr. La liste dit lesquelles, et lesquelles vous devez régler vous-même.

Une *clé* est lue dans la [configuration](../reference/glossary.md#configuration), l’arbre clé-valeur validé avec lequel
le processus est démarré. Les clés viennent de fichiers, de variables d’environnement et de fichiers de secrets, et
`Application({ configuration = configuration })` les applique. Une option explicite de `Application` l’emporte sur sa
clé.

Certains réglages sont des *options* seulement, sans clé ni variable d’environnement : les points le disent. La façon
dont les couches, les fichiers et les variables d’environnement se combinent est dans
[Configurer une application](configure-an-application.md).

## L’environnement {#the-environment}

L’[environnement](../reference/glossary.md#configuration) est le nom du profil de déploiement. Il sélectionne
`config/<environment>.lua`.

- [ ] **L’environnement est `production`.** C’est l’option `environment` de `config.load`, sinon `HECATE_ENV`, sinon
  `production`. Un processus à qui l’on ne dit rien s’exécute en production.

  Vérifiez qu’aucun script de déploiement, aucune image ni aucun fichier `.env` ne règle `HECATE_ENV=development` ou
  `HECATE_ENV=test`. Pour échouer vite, vérifiez `configuration:environment() == "production"` dans votre point
  d’entrée.
- [ ] **`config/production.lua` tient les réglages de développement à l’écart.** Les valeurs de développement et de
  test appartiennent seulement à `config/development.lua` et `config/test.lua` :

  - `errors.expose_details = true` ;
  - `requests.inputs = "lax"` ;
  - un `server.grace_timeout` bas.

  Ne les mettez jamais dans `config/default.lua`, que tous les environnements lisent.
- [ ] **La validation des réponses est désactivée, ou activée par choix.** L’option `validate_responses` (sans clé)
  vaut `true` en `development` et `test`, et `false` ailleurs. Ne l’activez en production que si vous acceptez son coût
  sur chaque réponse.

## Détails d’erreur {#error-details}

- [ ] **`errors.expose_details` vaut `false`** (par défaut ; `HECATE_ERRORS__EXPOSE_DETAILS`). Quand il vaut `true` :

  - une entrée 422 porte le message de chaque [violation](../reference/glossary.md#types-and-validation) ;
  - une 500 porte le membre d’extension `debug`.

  `debug` contient la classe de l’erreur, son message et, quand l’objet d’erreur en porte une, sa trace. Pour une
  erreur Lua ordinaire, le message nomme le fichier source et la ligne. `debug.message` contient le message de l’erreur
  et celui de chacune de ses causes : le texte d’une erreur de pilote enveloppée atteint donc aussi le client.
- [ ] **Ne vous fiez pas au seul avertissement de démarrage.** L’application journalise un `warning` de code
  `expose_details_in_production` au démarrage quand la clé vaut `true`. Elle ne le fait que si une `configuration` est
  donnée et que son environnement est exactement `production`.

  Un environnement nommé `staging` ne donne aucun avertissement. Pas plus que `expose_details = true` passé comme
  option sans configuration. Faites échouer le déploiement si l’enregistrement apparaît.
- [ ] **`requests.inputs` vaut `strict`** (par défaut ; `HECATE_REQUESTS__INPUTS`). Une requête qui porte un paramètre
  de requête non déclaré est alors refusée par une 422. La réponse nomme chacun de ces paramètres, jamais sa valeur : un
  client apprend donc tout de suite qu’il a mal orthographié un paramètre.

## Journalisation {#logging}

- [ ] **Chargez la configuration avec `kernel.load_configuration`**, pas directement avec `config.load`. Elle passe
  `hecate.log.Secret` comme option `wrap_secret` : chaque puits de journalisation affiche alors une clé secrète comme
  `[redacted]`.

  `config.load` seul fait de même seulement quand `hecate.log` est déjà chargé. Sinon il utilise sa propre classe.
  Cette classe affiche toujours `[redacted]` avec `tostring`, mais un puits ne la reconnaît pas comme un secret.
- [ ] **Laissez la configuration construire le journaliseur.** Une option `logger` explicite de `Application` remplace
  le journaliseur construit à partir des clés `logging.*`. Aucune ne s’applique alors, `logging.redact` comprise :
  donnez à un tel journaliseur sa propre liste `redact`.
- [ ] **Choisissez la gravité.** Une [gravité](../reference/glossary.md#logging) est l’urgence d’un enregistrement.
  `logging.severity` vaut `informational` par défaut (`HECATE_LOGGING__SEVERITY`).

  Les noms sont les huit gravités de la RFC 5424, de `emergency` à `debug` ; il n’y a pas de `info`. `debug` en
  production enregistre bien plus que nécessaire. `logging.severities` donne à un journaliseur une gravité propre,
  appariée exactement à son nom.
- [ ] **Choisissez les puits.** `logging.sinks` vaut `{ "console" }` par défaut : des lignes lisibles sur la sortie
  standard.

  - Utilisez `json_lines` quand une plateforme collecte les journaux : un objet JSON par ligne, toujours sur la sortie
    standard.
  - `file` exige `logging.file.path`.
  - Réglez `logging.async = true` pour envelopper chaque puits dans un `AsyncSink` quand un puits est lent, afin qu’il
    ne retarde pas une requête.
- [ ] **Sachez ce que `logging.async` perd.** Chaque `AsyncSink` met en file au plus 1024 enregistrements. Au-delà, il
  en abandonne en silence. Le puits les compte, mais le journaliseur construit à partir de la configuration ne donne pas
  accès à ce compte.
- [ ] **Prenez en charge les permissions et la rétention du fichier de journal.** Le puits `file` crée son fichier avec
  les permissions que le umask du processus laisse, et il ne fait jamais de rotation. Réglez vous-même le umask, les
  permissions du répertoire et la rétention.

### Ce que le framework enregistre {#what-the-framework-records}

- [ ] **Sachez ce que le framework enregistre.** À `informational` et au-dessus, il enregistre :

  - l’adresse d’écoute (`informational`), les workers démarrés et rechargés (`notice`), et les signaux reçus
    (`notice`) ;
  - une erreur non gérée d’une action (`error`, « unhandled error while serving a request ») ;
  - une erreur causée par le client (`warning`, « request refused »), avec les mêmes champs qu’une erreur non gérée ;
  - une action qui échoue d’une façon que le noyau ne traite pas lui-même, comme une échéance expirée (`error`,
    « http.Server: the action failed »), avec la méthode, le chemin sans la requête, et l’erreur ;
  - une poignée de main TLS échouée (`warning`), avec l’adresse du [pair](../reference/glossary.md#concurrency),
    l’extrémité distante de la connexion. Derrière un proxy, c’est l’adresse du proxy ;
  - les échecs d’acceptation, et les connexions qu’un worker n’a pas pu prendre (`warning`).

  L’enregistrement d’une erreur non gérée contient la méthode, le chemin **sans** la requête, la classe de l’erreur,
  son code, son message et la trace.

  - Tant que `errors.expose_details` vaut false, le champ `traceback` nomme chaque cause de l’erreur par sa seule
    classe et son seul code (`caused by: hecate.postgresql.QueryError (23505)`), jamais par son message.
  - Avec la clé à true (développement et test), il porte aussi le message de chaque cause. Une erreur de pilote
    enveloppée amène alors son texte dans les journaux.
  - Avec la clé à true, une erreur qui porte des violations (un `check` échoué) journalise aussi le JSON Pointer de la
    première dans le champ `pointer`. Ce pointeur peut contenir une clé envoyée par le client ; aucun message ne la
    nomme jamais.

  Certaines réponses ne sont **pas** journalisées :

  - une entrée que le noyau refuse (422, 400 pour un contenu qui n’est pas du JSON, 415), qui est renvoyée, non levée ;
  - un problème de statut inférieur à 500 qu’une action renvoie ou lève ;
  - les requêtes que le serveur refuse avant qu’une action s’exécute (400, 408, 413, 414, 417, 431, 501).

  Seul un journal d’accès les voit.

  L’adresse du pair est une donnée personnelle dans certaines juridictions : décidez combien de temps les
  enregistrements sont conservés.
- [ ] **Tenez les données personnelles hors des chemins.** Le `path` journalisé abandonne la requête, mais pas les
  paramètres de chemin. Une route comme `/users/{email}` écrit l’adresse électronique dans chaque enregistrement d’une
  requête échouée.
- [ ] **Ne journalisez jamais l’argument de `on_error` en entier.** L’option `on_error` de `server` reçoit l’objet
  d’erreur lui-même, avec son contexte et ses causes. Une chaîne de connexion ou un message de pilote peut s’y trouver.
  Enregistrez plutôt sa classe et son code.

## Secrets {#secrets}

- [ ] **Chaque clé secrète figure dans `secrets`.** Passez les chemins pointés des feuilles à
  `kernel.load_configuration`, par exemple `secrets = { "database.password", "session.signing_key" }`.

  Une clé listée est enveloppée après validation dans un [objet secret](../reference/glossary.md#configuration) :
  `tostring` donne `[redacted]`, et seul `reveal()` donne la valeur. Un chemin inconnu est une `ArgumentError` au
  chargement : une faute de frappe ne peut donc pas laisser une clé sans protection.

  Une clé qui n’est pas listée est une chaîne ordinaire. Elle est affichée en entier par `describe()`, dans les
  journaux et dans tout message que l’application construit avec elle. Les erreurs de validation de `config.load` ne
  citent jamais une valeur, listée ou non.

  Une fois chaque clé secrète listée, `configuration:describe()` peut être journalisé sans risque au démarrage.
- [ ] **Les secrets viennent de fichiers de secrets**, ou à défaut de variables d’environnement, jamais d’un fichier du
  dépôt. Un [fichier de secret](../reference/glossary.md#configuration) contient la valeur d’une clé secrète. Une clé
  secrète est lue dans :

  - le fichier nommé par `<NAME>_FILE`, par exemple `HECATE_DATABASE__PASSWORD_FILE` ;
  - ou `<secrets_directory>/<NAME>`, quand l’option `secrets_directory` est réglée, comme un secret Docker ou
    Kubernetes est monté.

  Un fichier de secret l’emporte sur la variable d’environnement. Préférez les fichiers : les processus enfants héritent
  de l’environnement, et sous Linux `/proc/<pid>/environ` le montre.
- [ ] **Appelez `reveal()` au dernier moment**, là où la valeur est utilisée (le pilote, la fonction de signature). Ne
  rangez jamais la valeur révélée dans un champ d’enregistrement ou d’erreur.

## Le masquage ne lit pas le texte libre {#redaction-does-not-read-free-text}

Le journaliseur masque par **nom de champ**, jamais en parcourant du texte. C’est le point le plus facile à rater.

- [ ] **`logging.redact` liste les noms de vos propres champs sensibles** (`HECATE_LOGGING__REDACT`, séparés par des
  virgules). Les noms s’ajoutent à `log.DEFAULT_REDACT`, la liste intégrée, qui n’est jamais remplacée. Cette liste
  contient `password`, `secret`, `token`, `api_key`, `authorization`, `cookie`, `session` et d’autres.

  Les noms sont appariés exactement, sans tenir compte de la casse : `user_pin` ne correspond pas à `pin`.
- [ ] **Les noms ne sont appariés que dans les tables ordinaires.** Un champ imbriqué dans une table ordinaire est
  masqué à toute profondeur, jusqu’à 16 niveaux : `{ headers = { authorization = token } }` est sûr.

  Un objet avec une métatable, comme `request.fields`, n’est pas inspecté, et le puits `json_lines` l’écrit tel quel.
  Copiez plutôt les champs dont vous avez besoin dans une table ordinaire.
- [ ] **Aucun secret n’est jamais écrit dans un message ou un message d’erreur.**
  `logger:error("login failed for " .. password)` enregistre le mot de passe. De même
  `error("cannot connect with " .. dsn)` : le message d’une erreur non gérée est un champ de l’enregistrement, et le
  client le reçoit aussi quand `errors.expose_details` vaut `true`.

  Mettez les valeurs dans des champs nommés, ou mieux, omettez-les : `logger:warning("login failed", { user = id })`.

## Le journal d’accès {#the-access-log}

Le framework n’écrit pas de journal d’accès de lui-même. Si vous en voulez un, passez un crochet `on_response` dans
l’option `server` de `Application`. Il reçoit, une fois par réponse :

- la méthode et le `target` ;
- le statut ;
- les octets envoyés et la durée ;
- `failed` : la réponse n’a pas été envoyée complètement ;
- `refused` : le serveur a répondu avant qu’une action s’exécute.

Les points ci-dessous s’appliquent à ce crochet.

- [ ] **Retirez la requête de `target` avant de l’enregistrer.** `target` est la cible de requête telle que reçue,
  requête comprise. Une chaîne de requête peut porter un jeton (`?access_token=...`), une adresse électronique ou un
  code de réinitialisation.

  Enregistrez la partie avant `?`, comme le font les enregistrements du framework. Ou enregistrez seulement les
  paramètres de requête que vous savez inoffensifs.
- [ ] **N’enregistrez ni les champs d’en-tête de la requête ni son contenu.** La liste de masquage apparie des noms de
  champs : `Authorization` et `Cookie` ne sont donc cachés que sous ces noms, dans une table ordinaire.
- [ ] **Gardez le crochet léger**, ou passez l’enregistrement à un `AsyncSink` : il s’exécute à chaque réponse. Une
  erreur levée par le crochet est écartée : testez-le.

## Écoute et limites {#listening-and-limits}

- [ ] **Le serveur écoute là où vous le voulez.** `host`, option de `server` sans clé de configuration, vaut
  `127.0.0.1` par défaut : cette machine seulement.

  Dans un conteneur, réglez `server = { host = "0.0.0.0" }` (ou `"::"`), faute de quoi un port publié ne répond à rien.
  L’hôte doit être une adresse numérique. Un nom est refusé, car il se lierait à chaque adresse qu’il résout.
- [ ] **Bornez le nombre de connexions.** `max_connections`, option de `server` sans clé de configuration, n’a pas de
  limite par défaut. Fixez-en une sous la limite de descripteurs du processus (`ulimit -n`), en laissant de la place à
  la base de données et aux connexions sortantes.
- [ ] **Bornez le temps d’une action.** Le serveur n’a pas de délai sur l’action. Enveloppez le travail lent dans
  `reactor.deadline`, dans l’action ou dans un filtre, pour qu’une dépendance bloquée ne retienne pas une connexion
  indéfiniment.

  Attrapez la `DeadlineExceededError` et répondez vous-même 503 ou 504. Non attrapée, elle donne une 500 générique et
  un enregistrement de journal sans trace.
- [ ] **Vérifiez les limites de contenu et de temps.** Deux bornes s’appliquent à chaque requête :

  - le contenu d’une requête est limité à 1 Mio (`max_content`, une 413 au-delà) ;
  - le contenu d’une requête doit arriver dans les 300 secondes qui suivent sa [tête](../reference/glossary.md#http),
    sa ligne de départ et ses champs (`request_timeout`, une 408 au-delà).

  Elles s’appliquent à tout le serveur. Ne les relevez que si une route comme un téléversement l’exige, et acceptez que
  chaque route reçoive la borne plus haute. Chaque borne et sa valeur par défaut sont dans
  [Régler les limites, les délais et TLS du serveur HTTP](http-limits-timeouts-and-tls.md).
- [ ] **Abaissez la profondeur d’imbrication si vos documents sont peu profonds.** `limits.max_depth` (1000 par défaut,
  le plafond ; `HECATE_LIMITS__MAX_DEPTH`) borne ensemble l’imbrication acceptée par `hecate.json` et `hecate.schema`.
  Une valeur plus basse rend un document hostile et très imbriqué moins coûteux à refuser.
- [ ] **Avec TLS, bornez les poignées de main.** `max_handshakes`, `handshake_timeout` et `max_handshake_bytes` limitent
  ce qu’un client silencieux ou lent peut retenir avant sa première requête. Voir la section TLS du guide des limites.

## Workers et arrêt {#workers-and-shutdown}

- [ ] **Choisissez le nombre de workers.** `server.workers` vaut `"auto"` par défaut : un worker par cœur moins un, au
  moins 1 (`HECATE_SERVER__WORKERS` ; `1` signifie un processus qui sert seul, comme dans les configurations de
  développement et de test générées ; `hecate serve --workers N` le règle pour une exécution).

  Au-dessus de 1, le [primaire](../reference/glossary.md#concurrency), le processus qui démarre et supervise les
  workers, démarre autant de [workers](../reference/glossary.md#concurrency). Il répartit les connexions avec
  `server.strategy`, la [stratégie d’écoute](../reference/glossary.md#concurrency) (`auto` vaut `round_robin` tant que
  `reuseport` n’est pas pris en charge). Voir [Le service multi-processus](../explanation/multi-process-serving.md).
- [ ] **Les signaux atteignent le processus.** Exécutez l’application comme premier processus du conteneur, ou derrière
  un init qui transmet les signaux.

  - `SIGTERM` et `SIGINT` démarrent un arrêt en douceur ; un second arrête aussitôt.
  - Avec plusieurs workers, `SIGHUP` les remplace un par un par des workers qui exécutent le code nouveau. Avec un seul
    processus, il est ignoré.
  - Windows ne délivre pas `SIGTERM` : là, seul Ctrl+C arrête en douceur.
- [ ] **Gardez la gestion des signaux active.** Avec `signals = false`, l’application ne surveille pas les signaux. Un
  processus ordinaire se termine alors sur `SIGTERM` sans purger. Le premier processus d’un conteneur Linux l’ignore :
  rien ne se passe donc jusqu’à ce que la plateforme le tue à son délai.
- [ ] **`server.grace_timeout` est plus court que le délai d’arrêt de la plateforme.** C’est la
  [période de grâce](../reference/glossary.md#http), qui vaut 30 secondes par défaut
  (`HECATE_SERVER__GRACE_TIMEOUT`). Sur `SIGTERM` ou `SIGINT`, les requêtes en cours disposent de ce temps pour se
  terminer, puis elles sont annulées.

  `docker stop` attend 10 secondes avant de tuer le processus, Kubernetes 30 secondes par défaut. Avec les valeurs par
  défaut des deux, la plateforme tue le processus avant que hecate ait fini. Réglez la clé quelques secondes sous le
  délai de la plateforme, ou relevez celui de la plateforme.

## Étapes suivantes {#next-steps}

- [Configurer une application](configure-an-application.md) : les couches, les variables d’environnement et les fichiers
  de secrets en détail.
- [Journaliser des enregistrements structurés](log-structured-records.md) : puits, secrets et limites de volume.
- [Régler les limites, les délais et TLS du serveur HTTP](http-limits-timeouts-and-tls.md) : chaque borne et sa valeur
  par défaut.
