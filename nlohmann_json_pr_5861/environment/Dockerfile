# Solver image. Builds with `docker build --network none`: the toolchain image is pinned by digest (gcc 13, GNU make,
# python3) and the only extra tool, valgrind 3.19 (callgrind/dhat, to measure instructions and heap use the way the
# grader does), is installed from the Debian package shipped in vendor/debs/.
FROM gcc:13-bookworm@sha256:d16b2374d2b82d59e597e1b890942304f18c1284081baefe864d29964b86279c

COPY vendor/debs/ /tmp/debs/
RUN set -eux; dpkg-deb -x /tmp/debs/valgrind_*.deb /; rm -rf /tmp/debs; valgrind --version; gcc --version | head -1

# The repository at the base commit, without Git history.
COPY repo/ /app/

RUN set -eux; \
    useradd -m -u 1000 -s /bin/bash agent; \
    chown -R agent:agent /app /home/agent; \
    mkdir -p /logs/verifier /logs/agent; chmod -R a+rwX /logs

USER agent
WORKDIR /app
CMD ["sleep", "infinity"]
