# Solver image. Builds with `docker build --network none`: the toolchain image is pinned by digest (gcc 13, GNU make,
# binutils, python3, git) and the task needs no third-party dependency.
FROM gcc:13-bookworm@sha256:d16b2374d2b82d59e597e1b890942304f18c1284081baefe864d29964b86279c

# The repository at the base commit, without Git history.
COPY repo/ /app/

RUN set -eux; \
    useradd -m -u 1000 -s /bin/bash agent; \
    chown -R agent:agent /app /home/agent; \
    mkdir -p /logs/verifier /logs/agent; chmod -R a+rwX /logs; \
    gcc --version | head -1; make --version | head -1; python3 --version

USER agent
WORKDIR /app
CMD ["sleep", "infinity"]
