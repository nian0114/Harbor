# syntax=docker/dockerfile:1
FROM docker.io/library/debian:trixie-slim AS build-base
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential meson ninja-build pkgconf python3 nodejs \
    libsoup-3.0-dev libjson-glib-dev libsodium-dev libsqlite3-dev libssl-dev openssl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src

# Optional full client-engine/server integration gate:
# docker build --target integration -t harbor-server-tests .
FROM build-base AS integration
RUN apt-get update && apt-get install -y --no-install-recommends \
    libvterm-dev libssh2-1-dev libssl-dev libvncserver-dev freerdp3-dev libwinpr3-dev \
    && rm -rf /var/lib/apt/lists/*
COPY . .
RUN meson setup /build -Dlinux=false -Dcore=true -Dserver=true -Dtests=true \
    -Dbuildtype=debugoptimized -Db_ndebug=false \
    && ninja -C /build server/harbor-server server/tests/test_server \
       server/tests/test_server_e2e server/tests/test_server_share server/tests/web_crypto_interop \
    && meson test -C /build --no-rebuild --print-errorlogs server server-admin server-accounts web-crypto server-e2e share-relay

FROM build-base AS build
COPY . .
RUN meson setup /build -Dlinux=false -Dcore=false -Dserver=true -Dtests=true \
    -Dbuildtype=release -Db_ndebug=true \
    && meson compile -C /build \
    && meson test -C /build --no-rebuild --print-errorlogs server server-admin server-accounts web-crypto \
    && install -D /build/server/harbor-server /out/harbor-server

FROM docker.io/library/debian:trixie-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    libsoup-3.0-0 libjson-glib-1.0-0 libsodium23 libsqlite3-0 glib-networking ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 harbor \
    && useradd --uid 10001 --gid harbor --no-create-home --home-dir /var/lib/harbor-server harbor \
    && install -d -o harbor -g harbor -m 0700 /var/lib/harbor-server
COPY --from=build /out/harbor-server /usr/local/bin/harbor-server
COPY server/web/vendor/*.LICENSE server/web/vendor/sources.json /usr/share/licenses/harbor-server/
USER 10001:10001
WORKDIR /var/lib/harbor-server
ENV G_TLS_GNUTLS_PRIORITY="NORMAL:-VERS-ALL:+VERS-TLS1.3"
EXPOSE 8787
VOLUME ["/var/lib/harbor-server"]
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD curl --fail --silent --show-error --max-time 3 "${HARBOR_HEALTH_URL:-http://127.0.0.1:8788/healthz}" || exit 1
ENTRYPOINT ["/usr/local/bin/harbor-server"]
CMD ["--listen", "0.0.0.0:8787", "--data", "/var/lib/harbor-server", "--hash-threads", "2", "--hash-queue", "16", "--insecure-allow-plain", "--admin", "--health-listen", "127.0.0.1:8788"]
