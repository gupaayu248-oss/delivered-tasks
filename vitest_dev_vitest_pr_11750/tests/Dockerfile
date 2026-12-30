# Separate verifier image. The submitted /app/packages/vitest/src, /app/packages/utils/src and
# /app/packages/web-worker/src (task.toml artifacts) are placed at those paths after the agent finishes. Builds with
# `docker build --network none`: the base image is pinned by digest and pnpm plus the vendored dependency archive come
# from vendor.tar.xz (the same files as the solver image's vendor.tar.gz, compressed differently, so no file is
# byte-identical to a file under environment/).
FROM node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f

# Read-only vendored toolchain, and the pristine starter repository without the three graded directories. Grading puts
# the submitted directories into a copy of it, so every package manifest, build configuration and test file is always
# the original one.
COPY vendor.tar.xz vitest-base.tar.gz /opt/
RUN set -eux; \
    mkdir -p /opt/vendor /opt/vitest-base; \
    tar -xJf /opt/vendor.tar.xz -C /opt/vendor; tar -xzf /opt/vitest-base.tar.gz -C /opt/vitest-base; \
    rm -f /opt/vendor.tar.xz /opt/vitest-base.tar.gz; \
    chown -R root:root /opt/vendor /opt/vitest-base; chmod -R a+rX,go-w /opt/vendor /opt/vitest-base; \
    printf '#!/bin/sh\nexec node /opt/vendor/pnpm/bin/pnpm.cjs "$@"\n' > /usr/local/bin/pnpm; \
    chmod 755 /usr/local/bin/pnpm; rm -f /usr/local/bin/yarn /usr/local/bin/yarnpkg; \
    userdel -r node || true; useradd -M -r -s /usr/sbin/nologin runner; \
    command -v setpriv; node --version; pnpm --version; python3 --version

COPY test.sh runner_entry.sh score_checks.py /tests/
COPY probes/ /tests/probes/
COPY expected/ /tests/expected/
RUN chown -R root:root /tests && chmod -R go-rwx /tests && chmod 700 /tests/test.sh

# The runner copies /logs/verifier out of this container after the tests. Create it up front and keep the container
# alive when no command is given.
RUN mkdir -p /logs/verifier && chmod 755 /logs /logs/verifier
CMD ["sleep", "infinity"]
