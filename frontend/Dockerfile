# ---- Stage 1: build the React app ----
FROM node:20-alpine AS build

WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build

# ---- Stage 2: serve static files with nginx ----
FROM nginx:1.27-alpine

# host:port of the Django backend, as reachable from this container.
# Kubernetes sets the fully-qualified Service name (nginx's resolver ignores
# DNS search domains).
ENV BACKEND_URL=backend:8000
# NGINX_RESOLVER is detected from /etc/resolv.conf at start-up unless set.

COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY docker-entrypoint.sh /capstan-entrypoint.sh
RUN sed -i 's/\r$//' /capstan-entrypoint.sh && chmod +x /capstan-entrypoint.sh
COPY --from=build /app/dist /usr/share/nginx/html

EXPOSE 80

HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
    CMD wget -qO- http://127.0.0.1/healthz || exit 1

ENTRYPOINT ["/capstan-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
