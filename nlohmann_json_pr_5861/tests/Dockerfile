# Separate verifier image. The submitted /app/include and /app/single_include (task.toml artifacts) are placed under
# /app after the agent finishes. Builds with `docker build --network none` from the same digest-pinned toolchain image.
# valgrind ships as valgrind-deb.tar.gz and the pristine starter (the repository without include/ and single_include/)
# as nlj-base.tar.gz, so no file here is byte-identical to a file under environment/.
FROM gcc:13-bookworm@sha256:d16b2374d2b82d59e597e1b890942304f18c1284081baefe864d29964b86279c

COPY valgrind-deb.tar.gz nlj-base.tar.gz /opt/
RUN set -eux; \
    mkdir -p /tmp/debs; tar -xzf /opt/valgrind-deb.tar.gz -C /tmp/debs; dpkg-deb -x /tmp/debs/valgrind_*.deb /; \
    rm -rf /tmp/debs /opt/valgrind-deb.tar.gz; \
    mkdir -p /opt/nlj-base; tar -xzf /opt/nlj-base.tar.gz -C /opt/nlj-base; rm -f /opt/nlj-base.tar.gz; \
    chown -R root:root /opt/nlj-base; chmod -R a+rX,go-w /opt/nlj-base; \
    useradd -M -r -s /usr/sbin/nologin runner; \
    command -v setpriv; valgrind --version; gcc --version | head -1; python3 --version

COPY test.sh runner_entry.sh score_checks.py /tests/
COPY probes/ /tests/probes/
COPY gate/ /tests/gate/
COPY expected/ /tests/expected/
RUN chown -R root:root /tests && chmod -R go-rwx /tests && chmod 700 /tests/test.sh

# The runner copies /logs/verifier out of this container after the tests. Create it up front and keep the container
# alive when no command is given.
RUN mkdir -p /logs/verifier && chmod 755 /logs /logs/verifier
CMD ["sleep", "infinity"]
