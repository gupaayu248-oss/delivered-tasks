# Solver image. Builds with `docker build --network none`: the base image is pinned by digest, and pnpm plus every
# workspace dependency (the lockfile-resolved node_modules trees of all workspace packages, unmodified registry releases)
# come from vendor.tar.gz, the vendored archive this task was built with. Nothing is downloaded.
FROM node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f

COPY vendor.tar.gz /opt/vendor.tar.gz
# The repository at upstream commit f21f224bad11e738840bda1f4b6d64dd7de4a425, without Git history.
COPY repo/ /app/

RUN set -eux; \
    usermod -l agent -d /home/agent -m node; groupmod -n agent node; \
    mkdir -p /opt/vendor; tar -xzf /opt/vendor.tar.gz -C /opt/vendor; rm -f /opt/vendor.tar.gz; \
    chown -R root:root /opt/vendor; chmod -R a+rX,go-w /opt/vendor; \
    printf '#!/bin/sh\nexec node /opt/vendor/pnpm/bin/pnpm.cjs "$@"\n' > /usr/local/bin/pnpm; \
    chmod 755 /usr/local/bin/pnpm; rm -f /usr/local/bin/yarn /usr/local/bin/yarnpkg; \
    tar -xf /opt/vendor/deps.tar -C /app; \
    chown -R agent:agent /app /home/agent; \
    mkdir -p /logs/verifier /logs/agent; chmod -R a+rwX /logs; \
    node --version; pnpm --version

ENV PNPM_CONFIG_OFFLINE=true PNPM_CONFIG_VERIFY_DEPS_BEFORE_RUN=false
USER agent
WORKDIR /app
CMD ["sleep", "infinity"]
