# Build matrix of the Hecate images (docker buildx bake -f docker/bake.hcl <target>).
# Run from the repository root. Specification: docs/architecture/versioning-and-distribution.md#docker-images

# A published release, `X.Y.Z[pre]`: the images install its rocks and its executable, so the default does not build.
variable "HECATE_VERSION" { default = "0.0.0-dev" }
variable "HECATE_REVISION" { default = "1" }
variable "LUA_LINE" { default = "5.5" }
variable "REGISTRY" { default = "hecate" }

group "default" {
  targets = ["runtime", "build"]
}

target "image" {
  context   = "."
  # amd64 only: the release builds the `hecate` executable for Linux x86_64 only (roadmap, Docker images).
  platforms = ["linux/amd64"]
  args = {
    HECATE_VERSION  = HECATE_VERSION
    HECATE_REVISION = HECATE_REVISION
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
