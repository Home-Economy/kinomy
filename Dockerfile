# One image for production: the API (serving the built web app), the market
# service and the migration runner. Pick the process with the container command:
#   node server/src/index.js          API + web app (default)
#   node server/src/market/index.js   market service (exactly one copy)
#   node scripts/migrate.js           apply db/migrations, then exit
# See deploy/README.md.

FROM node:22-bookworm-slim AS web
WORKDIR /app/web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
# Public by design (the same key ships in the phone apps).
ARG VITE_CLERK_PUBLISHABLE_KEY
ENV VITE_CLERK_PUBLISHABLE_KEY=$VITE_CLERK_PUBLISHABLE_KEY
RUN test -n "$VITE_CLERK_PUBLISHABLE_KEY" || (echo "VITE_CLERK_PUBLISHABLE_KEY build arg is required" && exit 1)
RUN npm run build

FROM node:22-bookworm-slim
ENV NODE_ENV=production
WORKDIR /app
# Root package: pg, for the migration runner.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY server/package.json server/package-lock.json server/
RUN cd server && npm ci --omit=dev
COPY server/src server/src
COPY scripts/migrate.js scripts/
COPY db/migrations db/migrations
COPY --from=web /app/web/dist web/dist
# Photo storage; a fresh named volume copies this ownership.
RUN mkdir -p data/uploads && chown -R node:node data
USER node
EXPOSE 8787
CMD ["node", "server/src/index.js"]
