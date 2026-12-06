<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Download page of the website (owner request of 2026-12-05; docs/roadmap.md, Phase 3)
- status: waiting-owner
- lock_until: 2026-12-06T15:41:18Z
- last_update: 2026-12-06T14:11:18Z

## Done

- Claimed the item (branch and draft pull request #265).
- Step 1 (reading): `hecate.doc` renders Markdown in safe mode (raw HTML and scripts are not passed through, `markdown.lua`), so the platform detection cannot live in a `.md` page. Static assets of a content tree are copied as is (`site.lua`); the theme CSS is `assets/theme.css`. Release asset names: `website/user/en/guide/start/install-hecate.md`.

- Step 2 (preview): `tools/lib/download_page.lua` (classify assets, render static HTML), task `gen-download-page --fixture`, `website/download/{download.css,download.js,fixture-releases.lua}`, test `tools/tests/download_page_test.lua`. Preview screenshot: `docs/reviews/download-page-preview.png` (FAKE data, banner on the page; delete the screenshot before review). Typecheck and lint pass.

- Step 3 (owner feedback): per-OS tabs (Linux, macOS, Windows; sections without script), Linux distribution dropdown (deb, rpm, Arch, Alpine, Other = archive) before any Linux recommendation. Screenshots `docs/reviews/download-page-preview*.png` (delete before review).

- Step 4 (owner feedback): the page uses the real theme (`theme.css`, fonts, logos copied by `gen-download-page` into `assets/`, header and footer of the site), styled select. Screenshots `docs/reviews/download-page-preview.png` (light, Linux) and `-windows-dark.png`.

## Next steps

1. **Waiting for the owner to judge the preview** (screenshot above; `lua tools/run.lua gen-download-page --fixture --out spikes/download-preview`).
2. Real data: fetch the GitHub releases API at build time (in `website.yml`), French page, CHANGELOG, roadmap.

## Decisions taken (and where they are recorded)

- Conservative design (no ADR yet; the owner may redirect): standalone page outside the Markdown builder, assembled into `website/dist/user/` by `website.yml`, reusing the theme CSS. Alternative: an opt-in raw-HTML page kind in `hecate.doc`; it changes a published package, so not chosen without the owner.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
