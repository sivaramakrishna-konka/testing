# Multi-stage build:
#   stage 1 (build): Node builds the React app into static files in /app/dist
#   stage 2 (run):   only nginx + those files; Node and node_modules are left behind (small image)

FROM node:22-alpine AS build
WORKDIR /app
COPY package.json ./
RUN npm install
COPY . .
RUN npm run build

# nginx-unprivileged runs as a non-root user and listens on 8080
FROM nginxinc/nginx-unprivileged:1.27-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080
# 127.0.0.1, not localhost: in Alpine "localhost" resolves to IPv6 ::1 first, and nginx listens on IPv4 only
HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
