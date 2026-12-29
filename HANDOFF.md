<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `tools`, CI: where security findings are shown and what they block (owner, 2026-12-28)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-29T11:20:00Z
- last_update: 2026-12-29T09:55:00Z

## Done

- Step 1: the rule written in `docs/architecture/automation.md` ("Security findings", with the state of each tool) and `SECURITY.md`.

## Next steps

1. Dependency findings: a tool task that compares the SARIF of `cargo audit` and `cargo deny` between base and head (tests first), then `security.yml` (pull request: fail on new ones only; `main`: upload to code scanning, never fail or print).
2. Fuzzing and sanitizers: same rule (`fuzz`, `sanitize` tasks, `native.yml`, `nightly.yml`); no crash input in artefacts or logs on `main`.
3. ClusterFuzzLite and Trivy.
4. Release gate on open serious alerts (`release-tag.yml`).
5. Record the choices to confirm as OQ-198 (file and mirror issue): meaning of "serious", Dependabot alerts (the workflow token cannot read them), how a crash input reaches maintainers.

## Decisions taken (and where they are recorded)

- "Serious" is `high` or `critical` severity, or level `error` without a severity (automation.md; to confirm, next step 5).
- OQ-195 to OQ-197 are used on the branch of #356: the next number is OQ-198.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
# cargo-deny 0.20.2 and cargo-audit 0.22.2 built into spikes/security-tools/
cargo install --locked cargo-deny --version 0.20.2 --root spikes/security-tools
cargo-deny -f sarif check   # from the crate directory
cargo-audit audit --format sarif
```
