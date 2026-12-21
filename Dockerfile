ARG GHC_VERSION=9.10.3
ARG NODE_VERSION=26
ARG LTS_RESOLVER=lts-24.73

FROM node:${NODE_VERSION}-alpine AS frontend-build
ARG TARGETARCH
RUN install -d -o node -g node /app /app/frontend
WORKDIR /app/frontend
USER node
COPY --chown=node:node frontend/package.json frontend/package-lock.json ./
RUN --mount=type=cache,id=simpletickets-npm-${TARGETARCH},target=/home/node/.npm,uid=1000,gid=1000,mode=0700,sharing=locked \
    npm ci --prefer-offline
COPY --chown=node:node frontend/index.html frontend/tsconfig.json frontend/vite.config.ts frontend/compress.ts ./
COPY --chown=node:node frontend/src ./src
RUN npm run build

FROM node:${NODE_VERSION}-bookworm-slim AS export-dependencies
WORKDIR /app/frontend
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --prefer-offline

FROM haskell:${GHC_VERSION}-slim-bookworm AS build-base
RUN apt-get update && apt-get install -y --no-install-recommends \
    libgmp-dev libffi-dev zlib1g-dev libncurses-dev libpq-dev ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -o 33 -g 33 -m 0700 /app /var/www
ENV HOME=/var/www
USER 33:33
WORKDIR /app
COPY --chown=33:33 stack.yaml stack.yaml.lock package.yaml ./
# Cache the compiler-specific dependencies independently of the lockfile layer.
FROM build-base AS dependencies
ARG GHC_VERSION
ARG LTS_RESOLVER
ARG TARGETARCH
RUN --mount=type=cache,id=simpletickets-stack-${TARGETARCH}-${GHC_VERSION},target=/var/www/.stack,uid=33,gid=33,mode=0700,sharing=locked \
    stack --system-ghc --no-install-ghc build --resolver "${LTS_RESOLVER}" --only-dependencies --test --no-run-tests \
    && cp -a /var/www/.stack /var/www/prebuilt

# docker run cannot see BuildKit mounts. Export a self-contained test image.
FROM build-base AS tools
COPY --from=dependencies --chown=33:33 /var/www/prebuilt /var/www/.stack

FROM tools AS backend-build
ARG TARGETARCH
ARG GHC_VERSION
ARG BUILD_MODE=prod
COPY --chown=33:33 app ./app
COPY --chown=33:33 src ./src
COPY --chown=33:33 sql/postgres_indexes.sql sql/report.sql sql/membership_rules.sql ./sql/
COPY --chown=33:33 templates ./templates
COPY --chown=33:33 config/settings.yml config/models.persistentmodels config/routes.yesodroutes config/favicon.ico config/robots.txt ./config/
RUN --mount=type=cache,id=simpletickets-work-${TARGETARCH}-${GHC_VERSION}-${BUILD_MODE},target=/app/.stack-work,uid=33,gid=33,mode=0700,sharing=locked \
    case "$BUILD_MODE" in \
        dev) optimization=--fast ;; \
        prod) optimization=--ghc-options=-O2 ;; \
        *) echo "Expected BUILD_MODE=dev or prod" >&2; exit 1 ;; \
    esac && stack --system-ghc --no-install-ghc build "$optimization" --copy-bins --local-bin-path /app/bin

FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    libatomic1 libgmp10 libpq5 ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -o 33 -g 33 -m 0700 /var/lib/simpletickets
WORKDIR /app
COPY --from=export-dependencies /usr/local/bin/node /usr/local/bin/node
COPY --from=export-dependencies /app/frontend/node_modules /app/frontend/node_modules
COPY --chown=0:33 --chmod=0440 frontend/asset-export.mts frontend/avatar-worker.mts /app/frontend/
# The browser bundle stays in Nginx. Node runs the bounded export worker.
COPY --from=backend-build --chown=0:33 /app/bin/simple-tickets ./bin/simple-tickets
RUN node --version && chgrp -R 33 /app \
    && find /app -type d -exec chmod 0550 {} + \
    && chmod 0550 /app/bin/simple-tickets
ENV LANG=C.UTF-8 YESOD_SESSION_KEY_FILE=/var/lib/simpletickets/client_session_key.aes
USER 33:33
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD ["curl", "-fsS", "http://127.0.0.1:3000/api/health"]
CMD ["/bin/sh", "-c", "umask 077 && exec /app/bin/simple-tickets"]

# Publish a complete release before atomically switching the development pointer.
FROM node:${NODE_VERSION}-alpine AS asset-publisher
RUN install -d -o node -g node /publish
COPY --from=frontend-build /app/static/dist /app/static/dist
COPY --chown=0:1000 --chmod=0440 frontend/publish.ts /app/publish.ts
USER node
CMD ["node", "/app/publish.ts"]

FROM nginx:1.31.11-alpine@sha256:25a0ee122bb000ec1286aa01f6dd34c8e01fb1a2c730e723398c513093cdc2c8 AS nginx-runtime
COPY --chown=0:101 --chmod=0440 config/nginx/encoding.js /etc/nginx/encoding.js
COPY --chown=0:101 --chmod=0440 config/nginx/nginx.prod.conf.template /etc/nginx/nginx.prod.conf.template
COPY --chown=0:101 --chmod=0440 config/nginx/docker-entrypoint-tls.sh /docker-entrypoint-tls.sh
COPY --from=frontend-build --chown=0:101 /app/static/dist /srv/www/static/dist
RUN find /srv/www/static/dist -type d -exec chmod 0550 {} + \
    && find /srv/www/static/dist -type f -exec chmod 0440 {} +
USER 101:101
ENTRYPOINT ["/bin/sh", "/docker-entrypoint-tls.sh"]
