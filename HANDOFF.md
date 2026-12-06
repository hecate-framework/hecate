<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Download page of the website (owner request of 2026-12-05; docs/roadmap.md, Phase 3)
- status: in-progress
- lock_until: 2026-12-06T15:31:11Z
- last_update: 2026-12-06T14:01:11Z

## Done

- Claimed the item (branch and draft pull request #265).
- Step 1 (reading): `hecate.doc` renders Markdown in safe mode (raw HTML and scripts are not passed through, `markdown.lua`), so the platform detection cannot live in a `.md` page. Static assets of a content tree are copied as is (`site.lua`); the theme CSS is `assets/theme.css`. Release asset names: `website/user/en/guide/start/install-hecate.md`.

## Next steps

1. Write the page as a standalone HTML file `website/download/index.html` (own section, not a guide page) built by a task `gen-download-page`, with a small script reading `releases.json` (releases: name, prerelease, assets with name, size, sha256), detecting OS and architecture (`navigator.userAgentData`, fallback `navigator.userAgent`), showing the matching asset first, the others below, the checksum, and a link to the install guide. No third-party dependency. Tests first (asset-to-platform mapping as a pure function, tested against the fixture).
2. Fixture `website/download/fixture-releases.json` (several versions, one pre-release, every platform) for the preview; submit a Playwright screenshot (deviceScaleFactor 2) to the owner before the real source.
3. Real data: fetch the GitHub releases API at build time (in `website.yml`), French page, CHANGELOG, roadmap.

## Decisions taken (and where they are recorded)

- Conservative design (no ADR yet; the owner may redirect): standalone page outside the Markdown builder, assembled into `website/dist/user/` by `website.yml`, reusing the theme CSS. Alternative: an opt-in raw-HTML page kind in `hecate.doc`; it changes a published package, so not chosen without the owner.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
