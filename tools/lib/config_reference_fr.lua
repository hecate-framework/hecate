-- The French meaning of each framework configuration key, for the French page of `gen-config-reference`
-- (website/user/fr/reference/configuration-keys.md). The English meanings come from the key tables of
-- docs/architecture/configuration.md; these are their translation, kept here because the specification is English
-- only. `gen-config-reference` fails when a declared key has no entry or an entry names no declared key, so a new key
-- cannot ship untranslated. Keep the entries in step with the English meanings.
return {
  ["cors.allow_credentials"] = "refusé avec `*`",
  ["cors.allowed_headers"] = "les champs d’en-tête qu’une requête de contrôle préalable (*preflight*) peut demander, "
    .. "comparés sans tenir compte de la casse",
  ["cors.allowed_methods"] = "les méthodes qu’une requête de contrôle préalable (*preflight*) peut demander",
  ["cors.allowed_origins"] = "des origines sérialisées (`https://app.example.com` : schéma, hôte, port facultatif, "
    .. "sans chemin), ou l’entrée unique `*` ; obligatoire quand le filtre est activé",
  ["cors.enabled"] = "installe le filtre comme filtre global le plus externe",
  ["cors.exposed_headers"] = "les champs d’en-tête de la réponse qu’une page peut lire",
  ["cors.max_age"] = "secondes pendant lesquelles un navigateur peut mettre en cache une réponse de pré-vérification "
    .. "(preflight)",
  ["errors.expose_details"] = "liée à l’option `expose_details` du noyau : une entrée 422 porte son message "
    .. "et une réponse 500 porte le membre `debug` (OQ-112). Le noyau journalise un avertissement (`warning`) au "
    .. "démarrage quand elle vaut vrai dans l’environnement `production`",
  ["limits.max_depth"] = "l’imbrication la plus profonde de tableaux et d’objets acceptée par `hecate.json` "
    .. "(`decode`, `encode`) et par la garde de profondeur de `hecate.schema`",
  ["logging.async"] = "enveloppe chaque destination (*sink*) dans un `AsyncSink` (demande un réacteur en cours "
    .. "d’exécution à la première écriture)",
  ["logging.file.path"] = "le fichier de la destination `file` (`FileSink({ path })`) ; obligatoire quand "
    .. "`logging.sinks` contient `file`",
  ["logging.redact"] = "noms de champs ajoutés à `log.DEFAULT_REDACT` (la liste intégrée du journal par défaut, "
    .. "OQ-111) : leurs valeurs deviennent des secrets. La liste n’est pas remplacée ; les noms sont comparés "
    .. "exactement, sans tenir compte de la casse, et le texte libre n’est jamais masqué",
  ["logging.severities"] = "gravités nommées : un journal dont le `name` est une clé de la table prend cette gravité "
    .. "au lieu de `logging.severity`",
  ["logging.severity"] = "l’option `severity` du journal par défaut : la gravité la moins urgente qui est enregistrée",
  ["logging.sinks"] = "les destinations (*sink*) du journal par défaut, dans l’ordre ; un tableau vide est permis "
    .. "(le journal n’enregistre rien nulle part)",
  ["requests.inputs"] = "liée à l’option `inputs` du répartiteur : politique pour les paramètres de "
    .. "requête non déclarés (OQ-114)",
  ["server.grace_timeout"] = "secondes qu’un arrêt en douceur laisse aux requêtes en cours pour se terminer avant de "
    .. "les annuler ; doit être plus court que le délai d’arrêt du déploiement (`docker stop` attend 10 s par "
    .. "défaut, Kubernetes 30 s)",
  ["server.strategy"] = "comment les connexions parviennent aux workers (ADR 0023, "
    .. "décision 2) ; utilisée seulement quand `server.workers` est supérieur à 1",
  ["server.workers"] = "nombre de workers (`auto` vaut `max(1, cores - 1)`, résolu par le "
    .. "noyau, ADR 0023, OQ-122) ; `1` sert dans le processus lui-même, davantage lance un superviseur dans le "
    .. "processus primaire (ADR 0023)",
}
