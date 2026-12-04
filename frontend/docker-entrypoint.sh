#!/bin/sh
# nginx resolves the backend per request (see nginx.conf.template) and needs a
# DNS server address. Unless NGINX_RESOLVER is set explicitly, use the first
# nameserver from /etc/resolv.conf: Docker's embedded DNS (127.0.0.11) under
# Compose, the kube-dns Service IP under Kubernetes. Then hand over to the
# stock nginx entrypoint, which renders the template with envsubst.
set -e

if [ -z "${NGINX_RESOLVER:-}" ]; then
  NGINX_RESOLVER=$(awk '/^nameserver/ && $2 !~ /:/ { print $2; exit }' /etc/resolv.conf)
  export NGINX_RESOLVER
fi
echo "capstan: BACKEND_URL=${BACKEND_URL} NGINX_RESOLVER=${NGINX_RESOLVER}"

exec /docker-entrypoint.sh "$@"
