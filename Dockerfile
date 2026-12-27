# Replace this with your own. Two things matter for a rollout:
#   1. the build argument VERSION ends up somewhere the running site can show it
#   2. HEALTHCHECK, so that the old version keeps answering until the new one does
FROM node:26-slim
WORKDIR /app
COPY app/ ./
ENV NODE_ENV=production
USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --start-interval=1s \
  CMD ["node", "-e", "fetch('http://127.0.0.1:3000/healthz').then((r) => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
# Last, so that a new version reuses every layer above
ARG VERSION=dev
ENV VERSION=$VERSION
CMD ["node", "server.mjs"]
