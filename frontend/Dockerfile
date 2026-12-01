FROM node:22-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY . .
RUN mkdir -p public
# Backend address for the /api proxy, baked in at build time.
ARG BACKEND_INTERNAL_URL=http://backend:4000
RUN npm run build

FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production
# Listen on all interfaces (Docker sets HOSTNAME to the container id).
ENV HOSTNAME=0.0.0.0
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static
COPY --from=build /app/public ./public

EXPOSE 3000
CMD ["node", "server.js"]
