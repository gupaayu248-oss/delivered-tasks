# Solver image. Builds with `docker build --network none`: the base image is pinned by digest and every development
# dependency (vitest, tsx, typescript, @types/node and their dependencies) comes from node-modules.tar, the vendored
# node_modules tree this task was built with. Nothing is downloaded.
FROM node:22-bookworm@sha256:9e8b1147e80ab337b0f2f41bfac690fea276ca07260da6131096cee403152d63

COPY node-modules.tar /opt/node-modules.tar
# The repository at the base commit, without Git history.
COPY repo/ /app/

RUN set -eux; \
    # the official node image already owns uid 1000 (user "node"): rename it to the agent user
    groupmod -n agent node; usermod -l agent -d /home/agent -m node; \
    tar -xf /opt/node-modules.tar -C /app; rm -f /opt/node-modules.tar; \
    chown -R agent:agent /app /home/agent; \
    mkdir -p /logs/verifier /logs/agent; chmod -R a+rwX /logs; \
    node --version; /app/node_modules/.bin/vitest --version; /app/node_modules/.bin/tsc --version

ENV PATH=/app/node_modules/.bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
USER agent
WORKDIR /app
CMD ["sleep", "infinity"]
