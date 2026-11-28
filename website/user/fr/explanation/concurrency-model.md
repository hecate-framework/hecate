---
description: Comment hecate exécute du code concurrent - un réacteur par processus, des coroutines qui se suspendent de façon transparente, la liste exacte des points de suspension, la concurrence structurée avec les portées, l’annulation coopérative et les processus pour plusieurs cœurs.
hecate: "0.x"
lua: "5.5"
order: 8
source_revision: 127cb3d2f023c24467492b8959dd7bc7bc0390d7
---

# Le modèle de concurrence

Cette page explique comment hecate exécute de nombreux calculs à la fois dans un seul processus, et les règles qui
les gardent sûrs. Elle est écrite pour hecate 0.x et Lua 5.5. Les décisions sont l’ADR 0002 (libuv par luv) et
l’ADR 0003 (concurrence transparente et structurée). Pour les recettes, lisez
[Concurrence](../../../../user/en/how-to/concurrency/).

## Un réacteur, de nombreuses coroutines

Un processus hecate exécute un [réacteur](../reference/glossary.md#concurrency) (*reactor*) sur un fil : la boucle
d’événements de libuv, atteinte par la liaison luv. Chaque [calcul](../reference/glossary.md#concurrency)
(*computation*) concurrent (une requête, une tâche de fond, un test) est une
[coroutine](../reference/glossary.md#concurrency) Lua que le réacteur planifie.

Quand une coroutine lance une opération d’E/S, le réacteur la soumet à libuv et *suspend* la coroutine. D’autres
coroutines s’exécutent pendant ce temps. Quand libuv rapporte le résultat, le réacteur reprend la coroutine avec
lui. Un seul fil peut donc attendre des milliers de connexions.

## Suspension transparente

Le code qui lit un flux ressemble à du code bloquant :

```lua
local line = reader:read_line()
writer:write("echo: " .. line .. "\n")
```

Il n’y a ni `await`, ni rappel, ni future renvoyée par chaque appel. Les fonctions ne sont pas « colorées » : une
fonction qui fait des E/S s’appelle comme n’importe quelle autre, et la fonction qui l’appelle ne change pas de
signature.

L’autre style, des futures explicites et `await` partout, a été étudié et rejeté. Il rend asynchrone tout appelant
d’une fonction asynchrone, jusqu’en haut, et répand la plomberie de la concurrence dans du code que cela n’intéresse
pas. Dans hecate, la concurrence n’est explicite que là où vous la voulez : `fork`, `join`, `select`, `deadline`,
les canaux et les verrous.

Appeler une opération suspensive hors d’une coroutine gérée par le réacteur lève aussitôt
`NonYieldableContextError`. Rien ne bloque jamais silencieusement le fil du réacteur.

## Points de suspension

La suspension étant invisible dans le code, la liste des appels qui peuvent suspendre est fixe et documentée. Un
[point de suspension](../reference/glossary.md#concurrency) (*suspension point*) est :

- toute opération d’E/S : réseau, système de fichiers, processus, signaux, résolution de noms, `offload` ;
- `join`, `select`, `sleep`, `scope`, `deadline` et `shield` ;
- les opérations des canaux, sémaphores, mutex, moniteurs et conditions qui attendent.

Rien d’autre ne suspend. `fork` et `detach` démarrent un calcul sans suspendre. Un calcul pur, aussi long soit-il,
ne suspend jamais : il garde le fil jusqu’à sa fin. La référence marque chaque fonction suspensive avec
`---@async`, et un test du réacteur vérifie que les marques correspondent à ce que font les fonctions.

Certains endroits ne peuvent pas suspendre du tout, car Lua ne peut pas y céder la main : le comparateur de
`table.sort`, la fonction de remplacement de `string.gsub`, les métaméthodes appelées depuis C, un module en cours de
chargement par `require`. Un appel suspensif à cet endroit lève `NonYieldableContextError` avec une explication, au
lieu du générique « attempt to yield across a C-call boundary » de Lua.

## État partagé entre points de suspension

Les coroutines s’exécutent une à une : le code entre deux points de suspension s’exécute sans interruption. C’est la
raison pour laquelle un réacteur n’a besoin d’aucun verrou pour la plupart des états. C’est aussi le piège : l’état
peut changer *à travers* n’importe quel point de suspension. Une séquence lecture-modification-écriture qui appelle
une base de données au milieu peut s’entrelacer avec la même séquence dans une autre requête.

Le cadre décourage donc l’état mutable au niveau d’un module. L’état qui appartient à une requête vit dans la
requête, ou dans un service à portée du [conteneur](../reference/glossary.md#object-model-and-architecture). Quand
un état doit être partagé, un [mutex](../reference/glossary.md#concurrency) protège la séquence qui traverse un
point de suspension.

## Concurrence structurée

Tout calcul démarré avec `fork` appartient à une [portée](../reference/glossary.md#concurrency) (*scope*). Les
règles :

1. Une portée ne se termine pas avant que tous ses calculs soient terminés.
2. Quand un calcul échoue, sa portée annule les autres et lève l’échec. Les erreurs remontent.
3. Quand une portée est annulée, chaque calcul qu’elle contient est annulé. L’annulation descend.
4. Le travail qui doit survivre à sa portée est démarré avec `reactor.detach`, qui le place dans la portée de
   l’application. L’échappatoire est visible dans le code.

Le serveur HTTP exécute chaque requête dans sa propre portée. Un calcul démarré avec `fork` pendant le service d’une
requête ne peut pas lui survivre à son insu : la requête n’est pas terminée tant qu’il n’est pas terminé, et un arrêt
l’annule une fois la période de grâce écoulée. Sans cette règle, le travail de fond démarré par une requête fuit,
garde des connexions et échoue là où personne ne regarde.

La conception suit la littérature sur la concurrence structurée : Sústrik (2016) et la *nursery* de Smith (2018). Le
vocabulaire suit Conway (`fork`, `join`) et Hoare (`select`, canaux) : voir le
[glossaire](../reference/glossary.md#concurrency).

## Annulation coopérative

L’[annulation](../reference/glossary.md#concurrency) (*cancellation*) est une demande, pas une interruption. Elle
est délivrée comme une `CancellationError` levée au prochain point de suspension de la coroutine annulée, puis à
chaque point de suspension suivant de la portée annulée, jusqu’à la fin de la coroutine. Une coroutine qui ne
suspend jamais n’est jamais annulée. Une [échéance](../reference/glossary.md#concurrency) (*deadline*) fonctionne de
la même façon, avec `DeadlineExceededError`.

Comme l’erreur est levée, les variables `<close>` de la coroutine se ferment pendant le dépilement. Leur nettoyage
s’exécute, mais il ne peut pas suspendre tant que sa portée est annulée : chaque suspension lèverait de nouveau.
`reactor.shield(limit, fn)` exécute à l’abri de l’annulation le nettoyage qui doit suspendre (vider un tampon, une
poignée de main de fermeture), borné par sa propre échéance.

Les erreurs d’annulation et d’échéance ne sont jamais transformées en détails de problème par le noyau : elles
appartiennent à la portée qui les a levées.

## Valeurs qui suivent un calcul

Certaines valeurs concernent tous les calculs d’une requête, comme un identifiant de requête pour les journaux. Les
passer à travers chaque fonction est du bruit. Le [contexte ambiant](../reference/glossary.md#concurrency)
(`reactor.with_ambient`, `reactor.ambient`, ADR 0025) les lie à un calcul et à ce qu’il démarre avec `fork`, telles
qu’elles sont au moment du `fork`. Les liaisons sont immuables. C’est une exception au passage explicite, réservée
aux valeurs transversales ; `log.bind` l’utilise.

## Plusieurs cœurs : des processus, pas des fils

Un réacteur utilise un cœur. Pour en utiliser plusieurs, hecate exécute plusieurs processus, chacun avec son propre
réacteur et rien de partagé : les [workers](../reference/glossary.md#concurrency) du
[service multi-processus](multi-process-serving.md). Des fils exigeraient un état Lua chacun, une copie de chaque
valeur qui traverse, et des modules natifs tous sûrs vis-à-vis des fils.

La seule exception est `reactor.offload`, pour le travail lié au processeur : une fonction autonome s’exécute dans
un état Lua séparé sur le groupe de fils de libuv, et ses arguments et résultats sont copiés. Voir
[Déléguer le travail lié au processeur au groupe de fils](../../../../user/en/how-to/offload-cpu-bound-work/).

## Tests

Un réacteur peut tourner sur une horloge virtuelle (`reactor.Reactor({ clock = "virtual" })`) : le temps saute au
prochain minuteur quand rien n’est prêt, si bien que les tests d’échéances et de `sleep` s’exécutent aussitôt et
donnent chaque fois le même résultat.

## Voir aussi

- [Concurrence](../../../../user/en/how-to/concurrency/)
- [Le modèle de transport](transport-model.md)
- [Échéances et annulation sur les flux](../how-to/deadlines-and-cancellation.md)
- Référence : [`hecate.reactor`](../reference/reactor/index.md)
