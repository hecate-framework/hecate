---
description: Translate or refresh a website page
---

Translate: $ARGUMENTS (format: `<page path under website/en> <locale>`)

Use the `translator-<locale>` agent if it exists, otherwise follow
`website/CLAUDE.md`. Preserve structure, anchors, code and front matter; set
`source_hash` with `lua tools/run.lua check-translations --stamp <french page>` once the translation matches the English page.
