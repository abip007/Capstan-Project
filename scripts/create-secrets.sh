#!/usr/bin/env bash
# Prepares the cluster for the Capstan app (steps 2 and 4 of the assignment):
#   1. creates the dedicated namespace "capstan"
#   2. checks that a default StorageClass exists (needed by the StatefulSet PVCs)
#   3. creates/updates the Secrets from secrets.env (gitignored)
#
#   cp secrets.env.example secrets.env && $EDITOR secrets.env
#   scripts/create-secrets.sh [path/to/secrets.env]
#
# Secret values are passed to kubectl and never echoed. Argo CD does not manage
# these Secrets (they are not in Git), so it never prunes or overwrites them.
set -euo pipefail

NAMESPACE="${NAMESPACE:-capstan}"
ENV_FILE="${1:-$(dirname "$0")/../secrets.env}"

[[ -f "$ENV_FILE" ]] || { echo "Missing $ENV_FILE (copy secrets.env.example)"; exit 1; }
set -a; . "$ENV_FILE"; set +a

for v in POSTGRES_USER POSTGRES_PASSWORD DJANGO_SECRET_KEY DJANGO_SUPERUSER_USERNAME DJANGO_SUPERUSER_PASSWORD; do
  [[ -n "${!v:-}" ]] || { echo "$v is empty in $ENV_FILE"; exit 1; }
  [[ "${!v}" != "change-me" ]] || { echo "$v is still 'change-me' in $ENV_FILE"; exit 1; }
done

echo "== Namespace"
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace "$NAMESPACE" app.kubernetes.io/part-of=capstan --overwrite >/dev/null

echo "== Persistent storage"
kubectl get storageclass
if ! kubectl get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' | grep -q true; then
  echo "WARNING: no default StorageClass. The PVCs will stay Pending."
  echo "  Mark one as default:  kubectl patch storageclass <name> -p '{\"metadata\":{\"annotations\":{\"storageclass.kubernetes.io/is-default-class\":\"true\"}}}'"
  echo "  EKS needs the EBS CSI driver add-on; minikube/kind/k3s ship a default class."
fi

echo "== Secrets"
kubectl -n "$NAMESPACE" create secret generic postgres-credentials \
  --from-literal=POSTGRES_USER="$POSTGRES_USER" \
  --from-literal=POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl -n "$NAMESPACE" create secret generic django-secrets \
  --from-literal=DJANGO_SECRET_KEY="$DJANGO_SECRET_KEY" \
  --from-literal=DJANGO_SUPERUSER_USERNAME="$DJANGO_SUPERUSER_USERNAME" \
  --from-literal=DJANGO_SUPERUSER_PASSWORD="$DJANGO_SUPERUSER_PASSWORD" \
  --from-literal=DJANGO_SUPERUSER_EMAIL="${DJANGO_SUPERUSER_EMAIL:-teacher@example.com}" \
  --dry-run=client -o yaml | kubectl apply -f -

# Show key names only, never values.
for s in postgres-credentials django-secrets; do
  kubectl -n "$NAMESPACE" get secret "$s" \
    -o go-template='{{.metadata.name}}: {{range $k, $v := .data}}{{$k}}=<redacted> {{end}}{{"\n"}}'
done
echo "Done. Note: changing the PostgreSQL password later does not change it inside an existing database."
