# ClusterFuzzLite builder image (ADR 0034). It builds the `cargo-fuzz` targets of `packages/net/native/fuzz` with the
# sanitizer flags that ClusterFuzzLite sets at build time; `build.sh` copies the binaries to $OUT.
# The base image is pinned by digest (OpenSSF Scorecard, Pinned-Dependencies); refresh it with the tag `latest` of
# gcr.io/oss-fuzz-base/base-builder-rust when ClusterFuzzLite asks for a newer builder (docker/README.md, "Base image pins").
FROM gcr.io/oss-fuzz-base/base-builder-rust@sha256:5c525c956402dbbef44910f1c8a48e44927ef949048fc03070bc8346e76e3e0c

# The fuzz binaries link the Lua library of the toolchain (a Lua module has no Lua symbols of its own): build the pinned
# Lua of the repository (tools/bootstrap/bootstrap.sh checks its SHA-256) before the sources are copied. The build context is
# the checkout, filtered by `Dockerfile.dockerignore` (the root `.dockerignore` is for the images of `docker/`).
COPY tools/bootstrap $SRC/hecate/tools/bootstrap
RUN $SRC/hecate/tools/bootstrap/bootstrap.sh --prefix /opt/hecate-toolchain

COPY . $SRC/hecate
WORKDIR $SRC/hecate
COPY .clusterfuzzlite/build.sh $SRC/
