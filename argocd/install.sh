#!/usr/bin/env bash
# Installs Argo CD into the current kubectl context and registers the Capstan
# Application. Run once per cluster, after scripts/create-secrets.sh.
set -euo pipefail
cd "$(dirname "$0")"

ARGOCD_VERSION="${ARGOCD_VERSION:-stable}"

echo "== Installing Argo CD ($ARGOCD_VERSION)"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

echo "== Registering the capstan AppProject and Application"
kubectl apply -n argocd -f project.yaml
kubectl apply -n argocd -f application.yaml

cat <<'EOF'

Argo CD is installed. Open the UI:
  kubectl -n argocd port-forward svc/argocd-server 8443:443     ->  https://localhost:8443
  user: admin
  password: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
  (change it after first login, then delete argocd-initial-admin-secret)

Watch the sync:
  kubectl -n argocd get application capstan -w
EOF
