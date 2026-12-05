#!/bin/sh
# Installs a release package with the tool of the distribution, INSIDE a container of that distribution, and runs it
# (run by .github/workflows/release.yml with `docker run`, the packages mounted read-only at /packages and this
# directory at /ci):
#
#   docker run --rm -v "$PWD/dist:/packages:ro" -v "$PWD/tools/ci:/ci:ro" -e HECATE_VERSION=0.1.0 debian:12 sh /ci/release-linux-smoke.sh deb
#
# With the public keys that signed the packages mounted at /keys (`hecate-release.asc`, `hecate-apk.rsa.pub`), the signatures
# are verified too: `rpm --checksig`, `gpg --verify` of the Arch package, and `apk add` without `--allow-untrusted`.
# The format is deb, rpm, archlinux or apk. HECATE_VERSION is `X.Y.Z[pre]`, the content of the VERSION file: `hecate
# version` must print `Hecate <HECATE_VERSION> (...)`. Checks: the install, `hecate version`, `hecate completion bash`, the
# three completion files, and the removal. Exit status 0 when all of that works.
set -eu

format="${1:?usage: release-linux-smoke.sh deb|rpm|archlinux|apk}"
: "${HECATE_VERSION:?HECATE_VERSION is required}"
cd /packages

case "$format" in
  deb)
    # The package of the architecture of this machine (the artifact holds the amd64 and the arm64 one).
    package=$(ls hecate_*_"$(dpkg --print-architecture)".deb)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y "./$package"
    dpkg -s hecate
    dpkg -L hecate
    remove() { apt-get remove -y hecate; }
    ;;
  rpm)
    package=$(ls hecate-*."$(uname -m)".rpm)
    if [ -f /keys/hecate-release.asc ]; then
      rpm --import /keys/hecate-release.asc
      # "digests signatures OK": the signature is checked with the imported key ("digests OK" alone is not enough)
      rpm --checksig "$package" | tee /tmp/checksig
      grep -q "signatures OK" /tmp/checksig
    fi
    dnf -y install "./$package"
    rpm -qi hecate
    rpm -ql hecate
    remove() { dnf -y remove hecate; }
    ;;
  archlinux)
    package=$(ls hecate-*.pkg.tar.zst)
    if [ -f /keys/hecate-release.asc ]; then
      gpg --import /keys/hecate-release.asc
      gpg --verify "$package.sig" "$package"
      # `pacman -U` checks the `.sig` that sits next to the package: its keyring must trust the key (what a user does once).
      fingerprint=$(gpg --show-keys --with-colons /keys/hecate-release.asc | awk -F: '/^fpr:/ { print $10; exit }')
      pacman-key --init
      pacman-key --add /keys/hecate-release.asc
      pacman-key --lsign-key "$fingerprint"
    fi
    pacman -U --noconfirm "./$package"
    pacman -Qi hecate
    pacman -Ql hecate
    remove() { pacman -R --noconfirm hecate; }
    ;;
  apk)
    # The package of the architecture of this machine (the artifact holds the x86_64 and the aarch64 one).
    package=$(ls hecate-*."$(uname -m)".apk)
    if [ -f /keys/hecate-apk.rsa.pub ]; then
      # The signature is verified against the key installed as the name it was signed under: no --allow-untrusted.
      cp /keys/hecate-apk.rsa.pub /etc/apk/keys/hecate-apk.rsa.pub
      apk add --no-cache "./$package"
    else
      apk add --no-cache --allow-untrusted "./$package"
    fi
    apk info -L hecate
    remove() { apk del hecate; }
    ;;
  *) echo "unknown format: $format" >&2; exit 2 ;;
esac

hecate version
version=$(hecate version | head -n 1)
case "$version" in
  "Hecate $HECATE_VERSION ("*) echo "version ok: $version" ;;
  *) echo "expected 'Hecate $HECATE_VERSION (...)', got '$version'" >&2; exit 1 ;;
esac

script=$(hecate completion bash)
if [ -z "$script" ]; then echo "hecate completion bash printed nothing" >&2; exit 1; fi
hecate completion zsh >/dev/null
hecate completion fish >/dev/null

for file in /usr/share/bash-completion/completions/hecate /usr/share/zsh/site-functions/_hecate /usr/share/fish/vendor_completions.d/hecate.fish; do
  if [ ! -s "$file" ]; then echo "missing or empty: $file" >&2; exit 1; fi
done
if command -v bash >/dev/null 2>&1; then bash -n /usr/share/bash-completion/completions/hecate; fi
test -x /usr/bin/hecate

remove
hash -r 2>/dev/null || true
if command -v hecate >/dev/null 2>&1; then echo "hecate is still installed after the removal" >&2; exit 1; fi
if [ -e /usr/share/bash-completion/completions/hecate ]; then echo "the completion file is still there after the removal" >&2; exit 1; fi
echo "smoke test passed: $package ($format)"
