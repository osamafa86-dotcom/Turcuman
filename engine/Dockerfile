# Tercüman engine image. Build from the repository root:
#   docker build -f engine/Dockerfile -t tercuman-engine .
# The build context is the whole repository, cut down by /.dockerignore to what the build reads.

# The pnpm that wrote pnpm-lock.yaml. There is no root package.json to carry a packageManager
# field, so this one ARG is where the version lives (CI pins the same one).
ARG PNPM_VERSION=10.28.0

FROM node:22-slim AS build
ARG PNPM_VERSION
RUN npm install --global --no-fund --no-audit "pnpm@${PNPM_VERSION}"
WORKDIR /src

# Manifests first, so the dependency layer is reused while only sources change. The design
# workspace's package.json is here because the lockfile names it; its files are not needed.
COPY pnpm-lock.yaml pnpm-workspace.yaml ./
COPY engine/package.json engine/
COPY design/package.json design/
RUN pnpm install --frozen-lockfile

COPY engine/ engine/
# Build, then gather the engine's production dependencies (no dev dependencies, no design
# workspace) into /out from the store the install above filled. --legacy: pnpm 10 deploys a
# workspace without injected packages only in legacy mode.
RUN pnpm --filter engine build \
 && pnpm --filter engine deploy --prod --legacy --offline /out

FROM node:22-slim
# The server prunes dangling images by this label after a rebuild, so only this project's go.
LABEL org.opencontainers.image.title="tercuman-engine"
ENV NODE_ENV=production
WORKDIR /app
# The work directory belongs to the user the engine runs as. The files below stay owned by root,
# so the engine can read its code but never change it.
RUN chown node:node /app
COPY --from=build /out/package.json ./package.json
COPY --from=build /out/node_modules ./node_modules
COPY --from=build /src/engine/dist ./dist
USER node
EXPOSE 8080
# node itself makes the request: the slim image has no curl. Exit 0 only on a 2xx.
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:' + (process.env.PORT || 8080) + '/healthz').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
# Exec form: node is the process that receives SIGTERM, so the engine's graceful shutdown runs.
CMD ["node", "dist/main.js"]
