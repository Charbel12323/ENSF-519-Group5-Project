FROM node:22-alpine AS build
WORKDIR /app
# Keep npm and Prisma notices out of the build log.
ENV npm_config_audit=false npm_config_fund=false npm_config_update_notifier=false \
    PRISMA_HIDE_UPDATE_MESSAGE=1
COPY package*.json ./
# npm ci generates the Prisma client from the schema (postinstall).
COPY prisma ./prisma
RUN --mount=type=cache,target=/root/.npm npm ci
COPY . .
# Drop dev dependencies so the runtime stage can reuse node_modules. The Prisma CLI stays
# because migrations run at startup.
RUN npm run build && npm prune --omit=dev

FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY package*.json ./
COPY --from=build /app/node_modules ./node_modules
COPY prisma ./prisma
COPY --from=build /app/dist ./dist

EXPOSE 4000
# exec so the server receives SIGTERM when the container stops.
CMD ["sh", "-c", "node node_modules/prisma/build/index.js migrate deploy && exec node dist/index.js"]
