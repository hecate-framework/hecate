# The image of the bookshelf, in two stages. Replace <version> with a
# published Hecate version (for example 0.1.0).

# Stage 1: the build image has a C toolchain, so that `hecate install` can
# compile the rocks that need it.
FROM hecateframework/build:<version>-lua5.5-debian AS build
WORKDIR /app
COPY --chown=hecate . .
# Exactly what hecate.lock records, nothing newer.
RUN hecate install --frozen

# Stage 2: the runtime image has the `hecate` executable and the CA
# certificates, and no compiler. It runs as the user `hecate`, not as root.
FROM hecateframework/runtime:<version>-lua5.5-debian
COPY --from=build --chown=hecate /app /app
# Inside a container the application listens on every interface; the
# platform decides who reaches the port.
ENV HECATE_ENV=production HECATE_HTTP__HOST=0.0.0.0
EXPOSE 8080
CMD ["hecate", "serve"]
