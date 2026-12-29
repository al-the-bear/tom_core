# syntax=docker/dockerfile:1.4
#
# Production image of one advanced-sample server: an AOT-compiled executable
# with the native libraries its build hooks bundle (libsodium and BoringSSL,
# for the auth and app servers' tom_core_native_crypto), on a scratch base
# holding only the Dart runtime's shared libraries, the certificate bundle,
# and the package's assets/, database_migrations/ and openapi/ — the files the
# boot reads relative to its working directory.
#
# One Dockerfile builds all three servers; the build arguments name the
# package and its entry point:
#
#   docker build -f tom_ai/core/tom_core_samples/advanced_deploy/Dockerfile \
#     --build-arg PACKAGE=advanced_app_server \
#     --build-arg ENTRY=bin/app_server_start.dart \
#     -t advanced-app-server:local tom_ai
#
# The build context is the `tom_ai` directory, because the servers depend on
# their framework by path (tom_core_kernel, tom_core_server, the reflection
# generator, tom_core_openapi, tom_core_native_crypto). Dockerfile.dockerignore beside this file admits
# only those packages, so the context stays small.
#
# The reflection seed (`bin/*.reflection.dart`) is committed and compiled in;
# nothing is generated during the build.

# The advanced servers need Dart ^3.14.0 (their pubspecs); tom_core_native_crypto's
# BoringSSL binding (boring 0.6) needs at least 3.13.3.
ARG DART_VERSION=3.14

FROM dart:${DART_VERSION} AS build
ARG PACKAGE
ARG ENTRY
# libsodium is compiled from its bundled source by the sodium package's build
# hook (configure and make); BoringSSL is downloaded prebuilt by boring's.
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
WORKDIR /src/core/tom_core_samples/${PACKAGE}
RUN dart pub get
# `dart build cli`, not `dart compile exe`: the latter refuses packages with
# build hooks. The bundle is bin/<entry name> beside lib/ with the native
# libraries, which the executable loads from ../lib; on Linux the compiled
# program is lib/libdartaot<entry name>.so, which the executable finds by its
# own name. The bundle is copied whole, and the executable and its program are
# renamed together to the one name the entry point names.
RUN dart build cli -t "${ENTRY}" -o /out/build \
 && mkdir -p /out/app \
 && cp -r /out/build/bundle/. /out/app/ \
 && name="$(basename "${ENTRY}" .dart)" \
 && mv "/out/app/bin/${name}" /out/app/bin/server \
 && if [ -f "/out/app/lib/libdartaot${name}.so" ]; then \
      mv "/out/app/lib/libdartaot${name}.so" /out/app/lib/libdartaotserver.so; \
    fi \
 && cp -r assets database_migrations /out/app/ \
 && if [ -d openapi ]; then cp -r openapi /out/app/; fi \
 && mkdir -p /out/app/data

FROM scratch
# The Dart image's /runtime holds what an AOT executable needs from the
# system: the C library, the resolver and the CA bundle. The bundled libsodium
# and BoringSSL link against the C library alone.
COPY --from=build /runtime/ /
# Owned by the unprivileged user the container runs as, so a server that
# writes (the ops server's mail and anchor directories) can do so under
# /app/data without a writable root file system.
COPY --from=build --chown=65532:65532 /out/app /app
WORKDIR /app
USER 65532:65532
ENTRYPOINT ["/app/bin/server"]
