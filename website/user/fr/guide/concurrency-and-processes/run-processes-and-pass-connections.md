---
description: Exécuter un autre programme depuis un processus hecate jusqu’à sa fin ou le garder en vie, lui parler par un tube de messages, lui transférer une connexion ouverte, et connaître les primitives sur lesquelles repose le service multiprocessus - spawn, run_process, Peer, transfert, reuseport et signaux.
order: 5
source_hash: 910bbcb76dda0cfa
---

# Lancer des processus et transmettre des connexions

*Comment lancer un autre programme depuis mon application, lui parler et lui donner une connexion ?*

Un réacteur utilise un cœur. Quand l’étagère à livres en a besoin de plus, ou doit exécuter un programme qui n’est pas
du Lua, elle utilise d’autres processus : un programme qui exporte le catalogue, un vérificateur qui valide des ISBN
toute la journée, un worker qui sert une partie des connexions. Cette page montre les primitives de `hecate.reactor`
pour cela : exécuter un programme et capturer sa sortie, en garder un en vie et échanger des messages avec lui, et lui
transmettre une connexion ouverte.

Ce sont aussi les éléments sur lesquels est construit le serveur multiprocessus de hecate lui-même. Si vous voulez
seulement servir avec plusieurs workers, vous n’avez pas besoin de cette page : voyez
[Déploiement multiprocessus](../ship-it/multi-process-deployment.md).

> [!NOTE] Pour aller plus loin : primaire et workers
> Un processus [primaire](../../reference/glossary.md#concurrency) démarre et supervise des
> [workers](../../reference/glossary.md#concurrency). Chaque worker a son propre réacteur et ne partage rien avec les
> autres. Le primaire peut transférer chaque connexion acceptée à un worker par un
> [tube de messages](../../reference/glossary.md#concurrency).
> [Service multiprocessus](../ship-it/multi-process-serving.md) explique la conception et les deux façons dont les
> workers obtiennent des connexions.

```mermaid
flowchart TD
    P["Votre processus<br/>(primaire)"] -->|"run_process :<br/>s’exécute, capture, se termine"| E["programme d’export"]
    P -->|"spawn + tube de messages :<br/>reste en vie"| C["programme vérificateur"]
    P -->|"transfert :<br/>une connexion ouverte"| W["worker"]
```

D’abord les mots. Dans hecate, [lancer](../../reference/glossary.md#concurrency) (*spawn*) signifie démarrer un
processus du système d’exploitation. Démarrer une [coroutine](../../reference/glossary.md#concurrency) est un `fork`,
jamais un `spawn`. Ni `run_process` ni `spawn` ne démarrent un shell : vous donnez le programme et une liste
d’arguments, il n’y a donc aucune citation à rater.

Le code est le projet `examples/bookshelf-concurrent`. Les programmes qu’il exécute sont l’interpréteur Lua lui-même
(`arg[-1]`), pour que les scripts n’exigent rien d’installé. Dans votre code, vous nommez le programme que vous voulez.

## 1. Exécuter un programme jusqu’à sa fin

`reactor.run_process(program, args, options)` démarre le programme, suspend le calcul jusqu’à la fin du programme, et
renvoie `{ code, signal, stdout, stderr }` : le code de sortie, le signal qui l’a terminé (0 s’il n’y en a pas), et tout
ce que le programme a écrit sur ses deux flux de sortie. C’est l’appel pour un export, une conversion, une commande
`git`.

> [!WARNING] La sortie est gardée en mémoire
> `run_process` garde en mémoire tout ce que le programme écrit jusqu’à sa fin, sans limite de taille. Un programme qui
> écrit sans fin, ou une très grande quantité, épuise la mémoire de votre processus. Utilisez-le pour les programmes dont
> la sortie est petite. Si un programme peut écrire beaucoup, faites-le écrire dans un fichier (la plupart prennent un
> argument pour cela) et lisez le fichier par morceaux.

<!-- example: examples/bookshelf-concurrent/tour/run_process.lua -->
```lua
-- Run a program to completion and capture what it writes. Run it from the
-- project directory: `hecate run tour/run_process.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- The program is the Lua interpreter that runs this file (`arg[-1]`), so that
-- the script needs nothing installed. Yours is the program you want to run.
local LUA = arg[-1]

reactor.run(function()
  -- A program that runs to completion: its output is captured.
  local export = reactor.run_process(LUA, {
    "-e", "print('9780441172719,Dune'); io.stderr:write('1 book\\n'); os.exit(0)",
  })
  print(export.code, export.signal)
  -- Prints: 0	0

  -- (Windows ends its lines with "\r\n": strip both.)
  print(("stdout: %s | stderr: %s"):format(export.stdout:gsub("\r?\n$", ""), export.stderr:gsub("\r?\n$", "")))
  -- Prints: stdout: 9780441172719,Dune | stderr: 1 book

  -- A program that exits with an error code is not an error of the call: the
  -- code is in the result.
  local failed = reactor.run_process(LUA, { "-e", "os.exit(3)" })
  print(failed.code)
  -- Prints: 3

  -- A program that cannot be started raises.
  local ok, err = pcall(reactor.run_process, "no-such-program-on-this-machine")
  print(ok, core.name(err))
  -- Prints: false	IoError
end)
```

Lisez les sorties. Le programme a écrit une ligne sur chaque flux, et les deux ont été capturées, avec le code de
sortie 0 et aucun signal. Un programme qui sort avec le code 3 n’est pas un échec de l’appel : `run_process` rend la
main normalement et le code est dans le résultat, c’est donc à vous de décider ce que signifie un code non nul. Seul un
programme qui ne peut pas être démarré du tout lève une erreur, `IoError`.

Les options sont `env` (des variables ajoutées à l’environnement que l’enfant hérite) et `cwd` (son répertoire de
travail ; un nom de programme relatif en dépend alors). Si le calcul est annulé, par exemple par une échéance, l’enfant
est terminé, et l’appel lève une erreur une fois l’enfant récolté.

## 2. Garder un enfant en vie

`reactor.spawn(program, args, options)` démarre l’enfant et renvoie aussitôt un `Process`. Utilisez-le pour un
programme qui reste en vie et auquel vous parlez. Ses options sont `env`, `cwd`, `stdout` et `stderr` (`"inherit"`, la
valeur par défaut, ou `"ignore"`), `ipc` (`true` ouvre un tube de messages vers l’enfant) et, sous Unix, `own_group` :
l’enfant reçoit un groupe de processus à lui, de sorte qu’un Ctrl+C envoyé au groupe de premier plan du terminal ne
vous atteint que vous, et c’est à vous de décider de le lui transmettre ou non.

Le `Process` a :

- `pid`, l’identifiant donné par le système d’exploitation ;
- `wait()`, qui se suspend jusqu’à ce que l’enfant se termine et renvoie `{ code, signal }`. Plusieurs calculs peuvent
  attendre. Annuler une attente laisse l’enfant en cours d’exécution ;
- `kill(signal?)`, qui envoie un signal (`"sigterm"` par défaut ; `"sigkill"` ne peut pas être intercepté) et ne se
  suspend pas ;
- `is_running()` ;
- `ipc`, le tube de messages, si vous en avez demandé un.

L’enfant est à vous. Attendez-le ou tuez-le, et fermez `process.ipc` quand vous avez fini. `kill` est un signal, pas le
mécanisme d’annulation : annuler le calcul qui attend n’arrête pas l’enfant. `kill` ne fait rien pour un enfant déjà
terminé. Un signal invalide lève `IoError`.

Un enfant en cours d’exécution garde le réacteur en vie, donc l’attendre sans rien d’autre en suspens n’est pas un
interblocage. Mais `reactor.run` rend la main quand son calcul principal se termine, qu’un enfant s’exécute encore ou
non. Attendez vos enfants, ou tuez-les, avant que le calcul principal se termine.

> [!WARNING] Chemins de recherche relatifs
> Un enfant qui est un autre processus Lua trouve ses modules par `package.path`. Ce chemin peut contenir des entrées
> relatives, qui cessent de fonctionner quand vous fixez `cwd`. Rendez-les absolues, ou passez `package.path` et
> `package.cpath` à l’enfant par `LUA_PATH_5_5` et `LUA_CPATH_5_5` dans `env`, comme le font les scripts.

## 3. Parler à un enfant par un tube de messages

Un tube de messages est une connexion à trames entre deux processus. Il transporte des messages sous forme de chaînes
et, facultativement, une connexion ouverte. (Ce n’est pas un *canal*, qui sert aux coroutines d’un seul processus, ni
un `PipeStream`, qui est un socket de flux local.) Démarrez l’enfant avec `ipc = true`. Le parent utilise
`process.ipc`, un `Peer` ; l’enfant atteint son extrémité avec `reactor.ipc.parent()`.

L’exemple est un vérificateur d’ISBN. L’enfant lit des ISBN envoyés par le parent et répond `valid` ou `invalid` d’après
le chiffre de contrôle, jusqu’à ce que le parent ferme le tube.

<!-- example: examples/bookshelf-concurrent/tour/checker.lua -->
```lua
-- Keep a checker process running and talk to it over a message pipe. Run it
-- from the project directory: `hecate run tour/checker.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- The child is the Lua interpreter that runs this file (`arg[-1]`), so that the
-- script needs nothing installed. Yours is the program you want to keep.
local LUA = arg[-1]

-- The checker: reads ISBNs from its parent until the parent closes the pipe,
-- and answers whether the check digit of each one is right.
local CHECKER = [[
local reactor = require('hecate.reactor')
reactor.run(function()
  local parent = reactor.ipc.parent()
  while true do
    local isbn = parent:receive()
    if isbn == nil then break end -- the parent closed the pipe
    local sum = 0
    for i = 1, 13 do
      sum = sum + tonumber(isbn:sub(i, i)) * (i % 2 == 1 and 1 or 3)
    end
    parent:send(sum % 10 == 0 and 'valid' or 'invalid')
  end
end)
]]

reactor.run(function()
  -- A child that stays alive, with a message pipe to it.
  local process = reactor.spawn(LUA, { "-e", CHECKER }, {
    ipc = true,
    env = { LUA_PATH_5_5 = package.path, LUA_CPATH_5_5 = package.cpath },
  })
  local peer <close> = assert(process.ipc)
  for _, isbn in ipairs({ "9780441172719", "9780141439587", "9780441172710" }) do
    peer:send(isbn)
    print(isbn, (peer:receive()))
    -- Prints: 9780441172719	valid
    -- 9780141439587	valid
    -- 9780441172710	invalid
  end

  -- Closing our end tells the child that we are gone: its `receive` returns
  -- nil, it ends, and `wait` gives its status.
  peer:close()
  local status = process:wait()
  print(status.code, process:is_running())
  -- Prints: 0	false
end)
```

Les trois ISBN sont revenus dans l’ordre, chacun avec la réponse de l’autre processus. Le dernier se termine par 0 au
lieu de 9, donc son chiffre de contrôle est faux. Après la boucle, `peer:close()` a dit à l’enfant que son parent était
parti : son `receive` a renvoyé `nil`, la boucle s’est terminée, l’enfant est sorti, et `wait` a donné le code de sortie
0 et `is_running()` vaut maintenant `false`.

Les deux extrémités utilisent les mêmes méthodes :

- `peer:send(message, stream?, options?)` se suspend jusqu’à ce que le message soit remis au système d’exploitation.
- `peer:receive()` se suspend et renvoie `message, stream?`. Il renvoie `nil` quand l’autre extrémité a fermé le tube.
  C’est ainsi qu’un enfant apprend que son parent est parti. (Le script met l’appel entre parenthèses pour n’afficher
  que le message.)
- `peer:close()` est idempotent et ne se suspend jamais. Un pair peut être déclaré `<close>`.

`reactor.ipc.parent()` renvoie `nil` dans un processus qui n’a pas été démarré avec un tube de messages, et le même pair
à chaque appel. Les messages que l’enfant a envoyés avant de se terminer restent lisibles jusqu’à ce que vous fermiez
`process.ipc`.

Un message est une chaîne d’au plus 16 Mio. Passez `{ max_message = n }` à `reactor.Peer` ou à `reactor.ipc.parent`
pour une autre limite, plus basse ou plus haute, jusqu’à 4294967295 octets. Sérialisez vous-même les données
structurées, par exemple en JSON : `hecate.reactor` ne dépend d’aucune bibliothèque JSON.

Un seul calcul peut recevoir à la fois : un second lève `StateError`. Un `receive` annulé garde le pair ouvert et ne
perd rien ; un `send` annulé le ferme, parce que la quantité envoyée est inconnue. Un processus que l’enfant démarre à
son tour ne reçoit ni le tube ni la variable qui l’annonce : seul l’enfant démarré avec `ipc = true` peut parler à son
parent.

Les erreurs sont des `TransportError` : `EPROTO` pour une trame mal formée (le pair est fermé), `EPIPE` pour un tube qui
se termine au milieu d’une trame, `EBADF` pour un pair fermé, `ECANCELED` pour un calcul qui attendait pendant que le
pair se fermait. La page de [`Peer`](../../reference/reactor/Peer.md) les liste toutes.

## 4. Transférer une connexion à un worker

`peer:send(message, stream)` passe un `TcpStream` ouvert avec un message. Le `receive` de l’autre extrémité renvoie les
deux. À partir de là, seul le destinataire possède la connexion : la copie de l’expéditeur est fermée quand le
[transfert](../../reference/glossary.md#concurrency) est terminé. C’est ainsi qu’un primaire donne les connexions
acceptées à ses workers.

```mermaid
sequenceDiagram
    participant R as Lecteur
    participant P as Primaire
    participant W as Worker
    R->>P: se connecte
    P->>P: accepte
    P->>W: send("reader 1", connexion)
    W->>R: écrit sur la connexion
    W-->>P: "done" (accusé de réception)
```

<!-- example: examples/bookshelf-concurrent/tour/hand_over.lua -->
```lua
-- A primary accepts connections and hands them to a worker process. Run it
-- from the project directory: `hecate run tour/hand_over.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- The worker: receives a message and a connection, answers on the
-- connection, and tells its primary that it is done.
local WORKER = [[
local reactor = require('hecate.reactor')
reactor.run(function()
  local primary = reactor.ipc.parent()
  while true do
    local message, connection = primary:receive()
    if message == nil then break end -- the primary closed the pipe
    connection:write('worker: ' .. message .. ' served\n')
    connection:close()
    primary:send('done')
  end
end)
]]

reactor.run(function()
  local listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local port = listener:local_address().port

  -- Two readers connect and wait for an answer.
  local readers = {}
  for n = 1, 2 do
    readers[n] = reactor.fork(function()
      local connection <close> = reactor.connect_tcp("127.0.0.1", port)
      return connection:read()
    end)
  end

  local process = reactor.spawn(arg[-1], { "-e", WORKER }, {
    ipc = true,
    env = { LUA_PATH_5_5 = package.path, LUA_CPATH_5_5 = package.cpath },
  })
  local peer <close> = assert(process.ipc)

  -- The primary accepts each connection and hands it over with a message.
  -- Then it waits for the acknowledgement before it goes on: the hand-over
  -- is complete only then.
  for n = 1, 2 do
    peer:send("reader " .. n, listener:accept())
    print((peer:receive()))
    -- Prints: done
    -- done
  end

  -- Which client connects first is not specified, so the two answers are
  -- sorted before they are printed.
  local first, second = reactor.join(readers[1], readers[2])
  local answers = { (first:gsub("\n$", "")), (second:gsub("\n$", "")) }
  table.sort(answers)
  print(answers[1], answers[2])
  -- Prints: worker: reader 1 served	worker: reader 2 served

  peer:close()
  process:wait()
end)
```

Deux lecteurs se sont connectés au primaire. Pour chacun, le primaire a accepté la connexion et l’a envoyée avec un
message ; le worker a écrit sa réponse directement au lecteur et fermé la connexion ; le primaire a attendu le `done`
avant de continuer. Remarquez ce qu’ont reçu les lecteurs : une réponse écrite par l’autre processus, sur une connexion
que le primaire avait acceptée.

Les règles :

- Seul un `TcpStream` peut être transféré, et il doit être ouvert. Il ne doit pas avoir été lu : les octets qu’il a déjà
  reçus resteraient chez l’expéditeur, donc `send` refuse un flux sur lequel `read` a été appelé, avec `ArgumentError`.
- Utiliser le flux chez l’expéditeur après le transfert lève `TransportError` avec `EBADF`. Avec
  `{ keep_open = true }` en troisième argument, l’expéditeur garde le flux ouvert et le ferme lui-même.
- Un flux en transit dans le tube de messages n’est détenu par aucun processus, et macOS peut l’écarter quand un autre
  socket Unix se ferme. Un expéditeur qui ne peut pas perdre une connexion garde donc le flux jusqu’à ce que le
  destinataire l’ait acquitté par un message, comme le fait le script. Le noyau du cadre applicatif fait de même.

> [!WARNING] Windows
> Le système d’exploitation duplique le socket pour le destinataire, et le duplicata n’est valide que tant que le socket
> de l’expéditeur est ouvert. L’expéditeur le ferme dès que `send` rend la main, ce qui peut être avant que le
> destinataire appelle `receive`. Faites acquitter le destinataire par un message, et ne laissez pas l’expéditeur
> sortir avant que l’accusé de réception arrive.

## 5. Partager un port à la place

L’autre façon d’alimenter plusieurs processus est de laisser chacun écouter sur le même port, avec l’option `reuseport`
de `reactor.listen_tcp` et `net.listen` : le noyau répartit les connexions. Cela exige un luv qui expose `reuseport`
pour TCP, ce que luv 1.53 ne fait pas (OQ-43) : l’appel lève alors `TransportError` avec `ENOTSUP`. Testez d’abord, et
repliez-vous sur un processus qui accepte et transfère chaque connexion, comme ci-dessus :

```lua
if reactor.supports_reuseport() then
  -- Every worker does this.
  listener = reactor.listen_tcp("0.0.0.0", 8080, { reuseport = true })
else
  -- The primary accepts and passes each connection to a worker with
  -- peer:send(message, stream).
end
```

Là où cela fonctionne, `supports_reuseport()` ne dit rien de la répartition : macOS accepte l’indicateur et ne répartit
pas. `reactor.supports_spawn()` et `reactor.supports_handle_passing()` sont des vérifications du même genre pour les
primitives de cette page. Elles renvoient `true`, ou `false` et une raison, et ne démarrent rien, de sorte qu’un test
peut s’ignorer lui-même là où elles disent `false`.

Quand vous construisez vous-même sur ces primitives, la supervision est à écrire par vous : disponibilité, redémarrages,
arrêt. Une `Application` démarrée avec plus d’un worker les supervise elle-même.

## 6. Ne pas perdre un signal entre deux attentes

Un enfant, ou l’application entière, est arrêté par des signaux : `SIGTERM` d’une plateforme de conteneurs, `SIGINT` de
Ctrl+C. `reactor.wait_signal(name, ...)` se suspend jusqu’à ce qu’un des signaux nommés arrive et renvoie son nom. Il ne
surveille que pendant qu’il attend : un signal délivré entre deux appels subit l’action par défaut, qui termine le
processus.

Pour traiter des signaux dans une boucle, créez un observateur une fois avec `reactor.watch_signals("sigint", "sigterm")`
et appelez `watcher:wait()` dans la boucle. L’observateur possède ses handles jusqu’à `close` (il peut être déclaré
`<close>`), met en file jusqu’à 16 signaux arrivés pendant que personne n’attend (un nom déjà en file n’est pas mis en
file deux fois), et survit à l’annulation d’un calcul en attente.

## 7. Différences entre plateformes

Sous Windows :

- `kill` ne prend en charge que `SIGTERM`, `SIGKILL`, `SIGINT` et `0` ; tout autre signal échoue avec `ENOSYS`. Les
  trois premiers terminent le processus sur-le-champ, sans possibilité de nettoyer.
- Un enfant terminé par `kill` rapporte `code` 1 et `signal` 0. Détectez un plantage ou un `kill` par `code` ; `signal`
  n’a de sens que sous Unix.
- Un programme est cherché d’abord dans le répertoire de travail, puis dans `PATH`, donc un nom de programme relatif
  dépend de `cwd`.
- Un script `.cmd` ou `.bat` ne peut pas être démarré directement, et n’est pas trouvé sans son extension. Exécutez
  `cmd.exe` avec `/c` et le script.
- `"inherit"` exige une sortie standard et une sortie d’erreur valides dans votre processus. Un service qui n’en a pas
  passe `"ignore"`.
- Les noms de variables d’environnement ne sont pas sensibles à la casse dans `env`.

## Pour aller plus loin

- [Service multiprocessus](../ship-it/multi-process-serving.md) : comment le cadre applicatif utilise ces primitives, et
  les deux stratégies pour donner leurs connexions aux workers.
- [Déploiement multiprocessus](../ship-it/multi-process-deployment.md) : démarrer un serveur avec plusieurs workers,
  avec arrêt en douceur et sondes de santé.
- [Échéances et annulation](deadlines-and-cancellation.md) : ce que laisse derrière elle l’annulation d’un
  `run_process`, d’un `wait` ou d’un `send`.
- [Déléguer le travail lié au processeur](offload-cpu-bound-work.md) : quand un fil du groupe suffit et qu’aucun
  processus n’est nécessaire.
- [Se connecter et servir en TCP](../down-to-the-network/connect-and-serve-over-tcp.md) : les connexions que vous
  transférez.
- Référence : [`reactor.spawn`](../../reference/reactor/functions/spawn.md),
  [`reactor.run_process`](../../reference/reactor/functions/run_process.md),
  [`Process`](../../reference/reactor/Process.md), [`Peer`](../../reference/reactor/Peer.md),
  [`reactor.ipc`](../../reference/reactor/ipc.md).
