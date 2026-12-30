# Service binaries come from pinned official images; nothing is downloaded during the build.
FROM postgres:18-bookworm@sha256:d010eedf02d9fddccef1645e12d6ea4154b2b412606e130bc2149740613fcbc0 AS pg
FROM redis:7.4-bookworm@sha256:19f8c410eb398a34e767a57c9fd37cb9fb6e8c7b34439db8e8b856d861c10669 AS redis
FROM mongo:7.0.14@sha256:0032d2ca20db5fa34926f196c8a43b74e34ed239a7f2453ff1505b6f12ba8ea6 AS mongo

FROM node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f

# PostgreSQL 18 (server, extensions, data files and the one shared library the node image lacks),
# Redis 7.4 (needs only libssl3/libcrypto3, already present) and MongoDB 7.0.14's mongod, which
# mongodb-memory-server uses instead of downloading one (MONGOMS_SYSTEM_BINARY).
COPY --from=pg /usr/lib/postgresql /usr/lib/postgresql
COPY --from=pg /usr/share/postgresql /usr/share/postgresql
COPY --from=pg /usr/lib/x86_64-linux-gnu/liburing.so.2* /usr/lib/x86_64-linux-gnu/
COPY --from=redis /usr/local/bin/redis-server /usr/local/bin/redis-cli /usr/local/bin/
COPY --from=mongo /usr/bin/mongod /usr/local/bin/mongod

ENV PNPM_HOME=/opt/pnpm
ENV MONGOMS_DOWNLOAD_DIR=/opt/mongodb-binaries
ENV MONGOMS_VERSION=7.0.14
ENV MONGOMS_SYSTEM_BINARY=/usr/local/bin/mongod
ENV MONGOMS_DISABLE_POSTINSTALL=1

# pnpm 10.30.3 (the repository's packageManager) and a pnpm store filled from pnpm-lock.yaml, so
# the install needs no network. The store stays in the image (same layer, hard-linked) for later
# offline installs.
ENV npm_config_store_dir=/opt/pnpm-offline/store
COPY repo/ /app/
COPY pnpm-offline.tar.xz /opt/pnpm-offline.tar.xz
WORKDIR /app
RUN mkdir -p /opt/pnpm-offline /opt/mongodb-binaries \
    && tar -xJf /opt/pnpm-offline.tar.xz -C /opt/pnpm-offline \
    && rm /opt/pnpm-offline.tar.xz \
    && npm install -g --offline --no-audit --no-fund /opt/pnpm-offline/pnpm-10.30.3.tgz \
    && pnpm install --offline --frozen-lockfile --ignore-scripts

# PostgreSQL 18 client library: psql and createdb need it, and the node image only has an older libpq.
COPY --from=pg /usr/lib/x86_64-linux-gnu/libpq.so.5* /usr/lib/x86_64-linux-gnu/
COPY start-test-services.sh /usr/local/bin/start-test-services
RUN chmod 0755 /usr/local/bin/start-test-services \
    && useradd --system --create-home --shell /bin/bash postgres \
    && mkdir -p /logs/verifier /logs/agent

ENV PATH="/usr/lib/postgresql/18/bin:${PATH}"
CMD ["sleep", "infinity"]
