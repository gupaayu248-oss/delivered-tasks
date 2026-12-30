# Separate verifier image. The submitted /app/lib, /app/programs and /app/tests (task.toml artifacts) are placed under
# /app after the agent finishes. Builds with `docker build --network none` from the same digest-pinned toolchain image.
# The pristine starter ships as zstd-base.tar.gz, so no file here is byte-identical to a file under environment/.
FROM gcc:13-bookworm@sha256:d16b2374d2b82d59e597e1b890942304f18c1284081baefe864d29964b86279c

COPY zstd-base.tar.gz /opt/
RUN set -eux; \
    mkdir -p /opt/zstd-base; tar -xzf /opt/zstd-base.tar.gz -C /opt/zstd-base; rm -f /opt/zstd-base.tar.gz; \
    chown -R root:root /opt/zstd-base; chmod -R a+rX,go-w /opt/zstd-base; \
    useradd -M -r -s /usr/sbin/nologin runner; \
    mkdir -p /opt/oracle; cp -a /opt/zstd-base /var/tmp/ob; make -C /var/tmp/ob/tests -j4 fullbench >/dev/null; \
    cp /var/tmp/ob/tests/fullbench /opt/oracle/fullbench; rm -rf /var/tmp/ob; chmod 755 /opt/oracle /opt/oracle/fullbench; \
    command -v setpriv; gcc --version | head -1; make --version | head -1; python3 --version

COPY test.sh runner_entry.sh score_checks.py root_checks.py /tests/
COPY probes/ /tests/probes/
COPY consumer/ /tests/consumer/
COPY expected/ /tests/expected/
RUN chown -R root:root /tests && chmod -R go-rwx /tests && chmod 700 /tests/test.sh

# The runner copies /logs/verifier out of this container after the tests. Create it up front and keep the container
# alive when no command is given.
RUN mkdir -p /logs/verifier && chmod 755 /logs /logs/verifier
CMD ["sleep", "infinity"]
