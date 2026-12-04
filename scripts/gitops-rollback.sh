#!/usr/bin/env bash
# Step 12 — roll back by reverting the deployment configuration in Git.
#
#   scripts/gitops-rollback.sh            # revert the most recent CI deploy commit
#   scripts/gitops-rollback.sh <commit>   # revert a specific deploy commit
#
# This only changes gitops/kustomization.yaml in Git. Argo CD notices the new
# commit and syncs the cluster back to the previous image tags. No kubectl.
set -euo pipefail
cd "$(dirname "$0")/.."

git fetch origin main
git checkout main
git pull --ff-only origin main

commit="${1:-$(git log -1 --format=%H --grep='^deploy: capstan' -- gitops/kustomization.yaml)}"
[[ -n "$commit" ]] || { echo "No 'deploy: capstan' commit found"; exit 1; }

echo "Reverting: $(git log -1 --format='%h %s' "$commit")"
echo "Image tags now:";    grep -A2 'name: capstan-' gitops/kustomization.yaml | grep newTag
git revert --no-edit "$commit"
echo "Image tags after:";  grep -A2 'name: capstan-' gitops/kustomization.yaml | grep newTag

git push origin main
cat <<'EOF'

Pushed. Watch Argo CD roll the Deployments back:
  kubectl -n argocd get application capstan -w
  kubectl -n capstan rollout status deploy/backend
  kubectl -n capstan get deploy -o custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image
EOF
