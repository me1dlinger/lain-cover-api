# Runtime image only: it copies an already compiled binary.
#
# The binaries are compiled by the workflow on a runner of their own
# architecture (`dart compile exe`, the same SDK the tests use) and handed to
# this build as build/lain_cover_api-<arch>:
#
#   dart pub get
#   dart compile exe bin/lain_cover_api.dart -o build/lain_cover_api-amd64
#   docker build --platform linux/amd64 .
#
# Keeping compilation out of the image build means no Dart SDK is needed here
# and nothing has to be compiled under QEMU for the arm64 image.
#
# The base is Debian rather than Alpine: a compiled executable links against
# glibc, which musl cannot load, and Dart's sqlite3 binding loads the system
# libsqlite3.
FROM debian:bookworm-slim

# Buildx sets this to the target architecture (`amd64` / `arm64`), which picks
# the matching binary; a local build defaults to the host's architecture.
ARG TARGETARCH=amd64

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY build/lain_cover_api-${TARGETARCH} /app/lain_cover_api
COPY docs/ /app/docs/

RUN chmod +x /app/lain_cover_api

ENV PORT=8387
ENV DATA_DIR=/app/data
ENV API_KEY=admin@cover
ENV CONFIG_FILE=/app/config.conf

EXPOSE 8387

ENTRYPOINT ["/app/lain_cover_api"]
