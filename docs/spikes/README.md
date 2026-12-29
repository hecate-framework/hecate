# Spikes

Time-boxed research reports answering entries of [open-questions.md](../open-questions.md).
One file per spike: `<OQ-id>-<slug>.md` with question, method, findings (versions and
platforms), recommendation and remaining risks. Use the `/spike` command.

Spike reports and scripts are history: they keep the vocabulary and the names of their time (HTTP "headers", "task",
"handler", modules that were removed since). Only a factual contradiction with a decided name or status is corrected,
with a dated note; the measurements are never rewritten.

## Compiled sources carry a `.txt` suffix

C and Rust sources, and Cargo manifests and lockfiles, are committed as `name.c.txt`, `lib.rs.txt`, `Cargo.toml.txt`: throwaway
code that nothing ships must not raise security or code-quality alerts, which would bury the ones that matter (owner,
2026-12-28). To build a spike again, copy its directory to `spikes/<id>/` and strip the suffix there:

```sh
find spikes/<id> -name '*.txt' -exec sh -c 'mv "$1" "${1%.txt}"' _ {} \;
```
