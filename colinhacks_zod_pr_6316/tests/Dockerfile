# Separate verifier image. The submitted /app/packages/zod/src (task.toml artifacts) is placed at that path after the
# agent finishes. Builds with `docker build --network none`: the base image is pinned by digest and the vendored
# node_modules tree comes from node-modules.tar.gz. Both archives here are .tar.gz so that no file is byte-identical
# to a file under environment/.
FROM node:22-bookworm@sha256:9e8b1147e80ab337b0f2f41bfac690fea276ca07260da6131096cee403152d63

# Read-only vendored toolchain and the pristine starter repository without the runtime files of packages/zod/src
# (its test files are kept). Grading puts the submitted runtime files into a copy of it, so every test file,
# configuration file and script is always the original one.
COPY node-modules.tar.gz zod-base.tar.gz /opt/
RUN set -eux; \
    mkdir -p /opt/vendor /opt/zod-base; \
    tar -xzf /opt/node-modules.tar.gz -C /opt/vendor; tar -xzf /opt/zod-base.tar.gz -C /opt/zod-base; \
    rm -f /opt/node-modules.tar.gz /opt/zod-base.tar.gz; \
    chown -R root:root /opt/vendor /opt/zod-base; chmod -R a+rX,go-w /opt/vendor /opt/zod-base; \
    useradd -M -r -s /usr/sbin/nologin runner; \
    command -v setpriv; node --version; python3 --version

COPY test.sh runner_entry.sh score_checks.py /tests/
COPY probes/ /tests/probes/
COPY expected/ /tests/expected/
RUN chown -R root:root /tests && chmod -R go-rwx /tests && chmod 700 /tests/test.sh

# The runner copies /logs/verifier out of this container after the tests. Create it up front and keep the container
# alive when no command is given.
RUN mkdir -p /logs/verifier && chmod 755 /logs /logs/verifier
CMD ["sleep", "infinity"]
