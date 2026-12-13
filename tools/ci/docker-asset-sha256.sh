#!/usr/bin/env bash
# Prints the sha256 of the release asset that a Docker image installs, after checking its build provenance.
#
#   tools/ci/docker-asset-sha256.sh <tag> <debian|alpine> <amd64|arm64>
#
# The checksum is the expected value the Dockerfiles check the download against (`--build-arg HECATE_SHA256`). It must not come
# from the `.sha256` file next to the asset: whoever can replace the asset can replace that file too (S13). The asset is
# downloaded here, and `gh attestation verify` proves that `release.yml` of this repository built it; the digest of what was
# verified is what the build then requires. Needs `gh` with GH_TOKEN. Used by `docker.yml`.
set -euo pipefail

tag=${1:?usage: docker-asset-sha256.sh <tag> <debian|alpine> <amd64|arm64>}
variant=${2:?variant}
arch=${3:?arch}
repo=${GITHUB_REPOSITORY:-hecate-framework/hecate}

version=${tag%-*}
revision=${tag##*-}
case "$arch" in amd64) cpu=x86_64 ;; arm64) cpu=aarch64 ;; *) echo "unsupported architecture $arch" >&2; exit 1 ;; esac
case "$variant" in
  debian) asset="hecate-${version}-${revision}-linux-${cpu}.tar.gz" ;;
  alpine) asset="hecate-$(echo "$version" | sed -E 's/(alpha|beta|rc|pre)/_\1/')-r${revision}.${cpu}.apk" ;;
  *) echo "unsupported variant $variant" >&2; exit 1 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh release download "$tag" --repo "$repo" --pattern "$asset" --dir "$work" >&2
gh attestation verify "$work/$asset" --repo "$repo" --signer-workflow "$repo/.github/workflows/release.yml" >&2
sha256sum "$work/$asset" | cut -d' ' -f1
