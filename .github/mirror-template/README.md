# Mirror template

Files in this directory are injected into every read-only mirror
(`<org>/hecate-<name>`) by the `split` task (ADR 0017). They are not used by the
monorepo itself.

- `READ-ONLY.md`: notice placed at the mirror root.
- `.github/workflows/close-pull-requests.yml`: closes a pull request opened on a mirror, a safety net: the owner disables pull requests in the settings of each mirror (`mirrors ensure` does not manage that setting).

`{{package}}`, `{{rock}}` and `{{org}}` are substituted by `split`.
