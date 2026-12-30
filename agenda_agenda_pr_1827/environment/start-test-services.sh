#!/usr/bin/env bash
# Starts the local servers the backend test suites expect, using their default URLs:
#   PostgreSQL 18: postgresql://agenda:agenda@localhost:5432/agenda_test
#   Redis 7.4:     redis://localhost:6379
# The MongoDB tests need no server: mongodb-memory-server starts the bundled mongod itself.
# Safe to run again.
set -euo pipefail

PGBIN=/usr/lib/postgresql/18/bin
DATA=/var/lib/agenda-test-db
SOCK=/var/run/agenda-test-db

if "$PGBIN/pg_isready" -q -h 127.0.0.1 -p 5432; then
    echo "PostgreSQL is already accepting connections on 127.0.0.1:5432"
else
    mkdir -p "$SOCK"
    chown postgres:postgres "$SOCK"
    if [[ ! -s "$DATA/PG_VERSION" ]]; then
        mkdir -p "$DATA"
        chown postgres:postgres "$DATA"
        runuser -u postgres -- "$PGBIN/initdb" -D "$DATA" -U postgres \
            --auth-local=trust --auth-host=scram-sha-256 >/dev/null
    fi
    runuser -u postgres -- "$PGBIN/pg_ctl" -D "$DATA" -l "$DATA/server.log" -w -t 120 \
        -o "-c listen_addresses=127.0.0.1 -c port=5432 -c max_connections=200 -c fsync=off -k $SOCK" start >/dev/null
    runuser -u postgres -- "$PGBIN/psql" -h "$SOCK" -U postgres -tAc \
        "SELECT 1 FROM pg_roles WHERE rolname = 'agenda'" | grep -q 1 \
        || runuser -u postgres -- "$PGBIN/psql" -h "$SOCK" -U postgres -qc \
            "CREATE ROLE agenda LOGIN PASSWORD 'agenda'"
    runuser -u postgres -- "$PGBIN/psql" -h "$SOCK" -U postgres -tAc \
        "SELECT 1 FROM pg_database WHERE datname = 'agenda_test'" | grep -q 1 \
        || runuser -u postgres -- "$PGBIN/createdb" -h "$SOCK" -U postgres -O agenda agenda_test
    echo "PostgreSQL 18 is running on 127.0.0.1:5432 (database agenda_test, user agenda)"
fi

if redis-cli -h 127.0.0.1 -p 6379 ping >/dev/null 2>&1; then
    echo "Redis is already accepting connections on 127.0.0.1:6379"
else
    redis-server --bind 127.0.0.1 --port 6379 --save '' --appendonly no --daemonize yes \
        --logfile /var/log/agenda-test-redis.log
    for _ in $(seq 1 50); do
        redis-cli -h 127.0.0.1 -p 6379 ping >/dev/null 2>&1 && break
        sleep 0.2
    done
    redis-cli -h 127.0.0.1 -p 6379 ping >/dev/null
    echo "Redis 7.4 is running on 127.0.0.1:6379"
fi
