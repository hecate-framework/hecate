# Vendored: SQLite

- Upstream: <https://sqlite.org/>
- Version: 3.55.0 (amalgamation `sqlite-amalgamation-3550000.zip`, <https://sqlite.org/2026/sqlite-amalgamation-3550000.zip>)
- Archive digests: SHA-256 `c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782`; SHA3-256
  `d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214` (the digest published on <https://sqlite.org/download.html>).
- License: public domain (see `LICENSE`: the blessing of the SQLite sources, <https://sqlite.org/copyright.html>;
  `LICENSE` is written for Hecate, SQLite ships no licence file).
- `sqlite3.c` and `sqlite3.h` are unmodified copies from the archive. `sqlite3ext.h` and `shell.c` are not vendored
  (no extension loading, no command-line shell).
- The compile-time options are set by `tools/tasks/build_native.lua`, never by editing these files.

| File | SHA-256 |
| --- | --- |
| `sqlite3.c` | `d16663a4682aed21b2e595c68d94758b94c1efba655636093cf18f12b4c1df5a` |
| `sqlite3.h` | `40f64c4288bb9ec835d5f8926bfcbb610e715af625d4041a4d82beaaa3945ed6` |
| `LICENSE` | `4176353faaa04fd810952888d0ebf1e01a82c4e4989f2da51d154cedfe0e617e` |
