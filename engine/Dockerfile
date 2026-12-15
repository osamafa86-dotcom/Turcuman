# Tercüman engine image. Build from the repository root:
#   docker build -f engine/Dockerfile -t tercuman-engine .
# The build context is the whole repository, cut down by /.dockerignore to what the build reads.

# The pnpm that wrote pnpm-lock.yaml. There is no root package.json to carry a packageManager
# field, so this one ARG is where the version lives (CI pins the same one).
ARG PNPM_VERSION=10.28.0

# Base: pnpm and the four manifests, then pnpm's store filled from the lockfile. Its inputs are
# only pnpm-lock.yaml, pnpm-workspace.yaml and the two package.json files, so a source-only change
# reuses this stage and the production dependencies below, and adds just a new dist/.
FROM node:22-slim AS base
ARG PNPM_VERSION
# The version is pinned on purpose: no "update available" notices in the build output.
ENV npm_config_update_notifier=false
RUN npm install --global --no-fund --no-audit "pnpm@${PNPM_VERSION}"
WORKDIR /src
# The design workspace's package.json is here because the lockfile names it; its files are not needed.
COPY pnpm-lock.yaml pnpm-workspace.yaml ./
COPY engine/package.json engine/
COPY design/package.json design/
# The only step that asks the registry: every locked package, dev ones included, into the store.
RUN pnpm fetch

# The engine's production dependencies only, as plain directories (node-linker=hoisted) in
# /src/node_modules. --frozen-lockfile installs exactly the locked versions and resolves nothing;
# --offline takes every package from the store the base filled, so the registry is never asked.
# The node_modules that pnpm fetch leaves uses the default linker, and pnpm will not replace it
# without a terminal, so it goes first. The design workspace has no production dependencies.
FROM base AS prod-deps
RUN rm -rf node_modules engine/node_modules design/node_modules \
 && pnpm install --frozen-lockfile --prod --offline --config.node-linker=hoisted

# The full install (the compiler is a dev dependency), then the sources, then the build.
FROM base AS build
RUN pnpm install --frozen-lockfile --offline
COPY engine/ engine/
# --dir, not --filter: there is no root package.json, and a filtered run prints
# "No projects matched the filters" about the workspace root. Harmless, but noise.
RUN pnpm --dir engine run build

FROM node:22-slim
# The server prunes dangling images by this label after a rebuild, so only this project's go.
LABEL org.opencontainers.image.title="tercuman-engine"
ENV NODE_ENV=production
WORKDIR /app
# The work directory belongs to the user the engine runs as. The files below stay owned by root,
# so the engine can read its code but never change it.
RUN chown node:node /app
COPY --from=build /src/engine/package.json ./package.json
COPY --from=prod-deps /src/node_modules ./node_modules
COPY --from=build /src/engine/dist ./dist
USER node
EXPOSE 8080
# node itself makes the request: the slim image has no curl. Exit 0 only on a 2xx.
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:' + (process.env.PORT || 8080) + '/healthz').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
# Exec form: node is the process that receives SIGTERM, so the engine's graceful shutdown runs.
CMD ["node", "dist/main.js"]
