# Separate verifier image. The four submitted source folders (task.toml artifacts) are placed under
# /app/packages/*/src after the agent finishes. Service binaries come from pinned official images and
# npm packages from a local pnpm store: nothing is downloaded.
FROM postgres:18-bookworm@sha256:d010eedf02d9fddccef1645e12d6ea4154b2b412606e130bc2149740613fcbc0 AS pg
FROM redis:7.4-bookworm@sha256:19f8c410eb398a34e767a57c9fd37cb9fb6e8c7b34439db8e8b856d861c10669 AS redis
FROM mongo:7.0.14@sha256:0032d2ca20db5fa34926f196c8a43b74e34ed239a7f2453ff1505b6f12ba8ea6 AS mongo

FROM node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f

COPY --from=pg /usr/lib/postgresql /usr/lib/postgresql
COPY --from=pg /usr/share/postgresql /usr/share/postgresql
COPY --from=pg /usr/lib/x86_64-linux-gnu/liburing.so.2* /usr/lib/x86_64-linux-gnu/
COPY --from=redis /usr/local/bin/redis-server /usr/local/bin/redis-cli /usr/local/bin/
COPY --from=mongo /usr/bin/mongod /usr/local/bin/mongod

ENV MONGOMS_DOWNLOAD_DIR=/opt/mongodb-binaries
ENV MONGOMS_VERSION=7.0.14
ENV MONGOMS_SYSTEM_BINARY=/usr/local/bin/mongod
ENV MONGOMS_DISABLE_POSTINSTALL=1

# The starter monorepo without the four graded src/ folders, with its own node_modules installed
# from the offline pnpm store. Grading runs the submitted folders inside a copy of it, so the
# original package.json files, tsconfigs, vitest configurations, test helpers and tests are always
# the ones used. Both archives are .tar.gz so that no file here is byte-identical to a file under
# environment/.
COPY pnpm-offline.tar.gz agenda-base.tar.gz /opt/
RUN mkdir -p /opt/pnpm-offline /opt/agenda-base /opt/mongodb-binaries \
    && tar -xzf /opt/pnpm-offline.tar.gz -C /opt/pnpm-offline \
    && tar -xzf /opt/agenda-base.tar.gz -C /opt/agenda-base \
    && npm install -g --offline --no-audit --no-fund /opt/pnpm-offline/pnpm-10.30.3.tgz \
    && cd /opt/agenda-base \
    && pnpm install --offline --frozen-lockfile --ignore-scripts --store-dir /opt/pnpm-offline/store \
    && rm -rf /opt/pnpm-offline /opt/pnpm-offline.tar.gz /opt/agenda-base.tar.gz \
    && useradd --system --create-home --shell /bin/bash postgres

# PostgreSQL 18 client library for psql and createdb (the node image only has an older libpq).
COPY --from=pg /usr/lib/x86_64-linux-gnu/libpq.so.5* /usr/lib/x86_64-linux-gnu/

COPY test.sh core-ownership.test.ts repository-ownership.test.ts postgres-contract.test.ts redis-contract.test.ts harness.mjs /tests/

# The runner copies /logs/verifier out of this container after the tests. Create it up front and
# keep the container alive when no command is given.
RUN mkdir -p /logs/verifier
ENV PATH="/usr/lib/postgresql/18/bin:${PATH}"
CMD ["sleep", "infinity"]
