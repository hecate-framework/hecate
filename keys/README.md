# Public keys of the release

The public halves of the keys that sign the Linux packages of a release (OQ-154). They are attached to every release and
checked by the `sign` job of `release.yml` against the secrets of the environment `release`.

| File | Key | Signs |
|---|---|---|
| `hecate-release.asc` | GPG, RSA 4096, certify-only key `25146B29262581F0817159776231CD18CE94C4AA` with a signing subkey (`E77BAF4231DE2BF2CC5CF62FF1262169A1C0128A`, expires 2028-12-04) | the `.rpm` and the detached `.sig` of the Arch package |
| `hecate-apk.rsa.pub` | RSA 4096, PEM | the Alpine `.apk` (copy it to `/etc/apk/keys/`) |

The `.deb` is not signed: trust will come from a signed apt repository. Verify an Arch package with
`gpg --import hecate-release.asc && gpg --verify <package>.sig <package>`; `pacman -U` checks the `.sig` next to the package, so trust the key once with
`pacman-key --add hecate-release.asc && pacman-key --lsign-key 25146B29262581F0817159776231CD18CE94C4AA`; an `.rpm` with `rpm --import hecate-release.asc && rpm --checksig <package>`.
