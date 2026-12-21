# The image of the bookshelf, in two stages. The base images are Hecate 0.1.0,
# pinned by the digest of their manifest list: for another version, change the
# tag and the digest (`docker buildx imagetools inspect hecateframework/build:<tag>`).

# Stage 1: the build image has a C toolchain, so that `hecate install` can
# compile the rocks that need it.
FROM hecateframework/build:0.1.0-lua5.5-debian@sha256:29206258665202792ba9824dc4e8853b1847dff64800971049abec7e9260c56b AS build
WORKDIR /app
COPY --chown=hecate . .
# Exactly what hecate.lock records, nothing newer.
RUN hecate install --frozen

# Stage 2: the runtime image has the `hecate` executable and the CA
# certificates, and no compiler. It runs as the user `hecate`, not as root.
FROM hecateframework/runtime:0.1.0-lua5.5-debian@sha256:d839337d1947df6bcd70cdde21ae545e50770201d307a6dc8bd987818728257c
COPY --from=build --chown=hecate /app /app
# Inside a container the application listens on every interface; the
# platform decides who reaches the port.
ENV HECATE_ENV=production HECATE_HTTP__HOST=0.0.0.0
EXPOSE 8080
CMD ["hecate", "serve"]
