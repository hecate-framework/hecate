# Build matrix of the Hecate images (docker buildx bake -f docker/bake.hcl <target>).
# Run from the repository root. Specification: docs/architecture/versioning-and-distribution.md#docker-images

# A published release, `X.Y.Z[pre]`: the images install its rocks and its executable, so the default does not build.
variable "HECATE_VERSION" { default = "0.0.0-dev" }
variable "HECATE_REVISION" { default = "1" }
# The sha256 of the release asset of the image (`tools/ci/docker-asset-sha256.sh`): required, the build does not trust the release page.
variable "HECATE_SHA256" { default = "" }
variable "LUA_LINE" { default = "5.5" }
variable "REGISTRY" { default = "hecateframework" }

group "default" {
  targets = ["runtime", "build", "dev"]
}

target "image" {
  context   = "."
  platforms = ["linux/amd64", "linux/arm64"]
  args = {
    HECATE_VERSION  = HECATE_VERSION
    HECATE_REVISION = HECATE_REVISION
    HECATE_SHA256   = HECATE_SHA256
    LUA_VERSION    = LUA_LINE
  }
}

target "runtime" {
  inherits   = ["image"]
  name       = "runtime-${variant}"
  matrix     = { variant = ["debian", "alpine"] }
  dockerfile = "docker/runtime/Dockerfile.${variant}"
  tags       = ["${REGISTRY}/runtime:${HECATE_VERSION}-lua${LUA_LINE}-${variant}"]
}

target "build" {
  inherits   = ["image"]
  name       = "build-${variant}"
  matrix     = { variant = ["debian", "alpine"] }
  dockerfile = "docker/build/Dockerfile.${variant}"
  tags       = ["${REGISTRY}/build:${HECATE_VERSION}-lua${LUA_LINE}-${variant}"]
}

target "dev" {
  inherits   = ["image"]
  name       = "dev-${variant}"
  matrix     = { variant = ["debian"] }
  dockerfile = "docker/dev/Dockerfile.${variant}"
  tags       = ["${REGISTRY}/dev:${HECATE_VERSION}-lua${LUA_LINE}-${variant}"]
}
