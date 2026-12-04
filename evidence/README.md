# Deployment evidence

Put each item in its folder. Text output from the scripts goes in as-is. Screenshots go in as
PNG files with the names shown. **Redact credentials before committing:** tokens, passwords,
the Argo CD admin password, `kubectl get secret -o yaml` output and AWS account IDs. None of
the scripts print secret values.

| # | Evidence | How to produce it | File(s) | Status |
|---|----------|-------------------|---------|--------|
| 1 | Docker Compose run: all services healthy, migrations, teacher account, CSV upload, cache | `scripts/smoke-test.sh` + commands in RUNBOOK §1 | `01-docker-compose/compose-run.txt`, `browser-*.png` | text ✅ captured · screenshots ☐ |
| 2 | Namespace and default StorageClass | `scripts/create-secrets.sh` output | `02-cluster/prepare.txt` | ☐ |
| 3 | Published images with unique tags | Docker Hub tags page; CI *Build & push* summary | `03-images/dockerhub-tags.png` | ☐ |
| 4 | ConfigMap and Secrets (key names only) | `kubectl -n capstan describe configmap app-config` / `describe secret` (`describe` hides values) | `04-config/config.txt` | ☐ |
| 5–7 | Workload readiness, Service endpoints, bound PVCs | `scripts/verify-k8s.sh`, section 1 | `11-k8s-verification/verify-*.txt` | ☐ |
| 8 | SonarQube Quality Gate passed for both projects | SonarQube project dashboards | `08-sonarqube/backend-passed.png`, `frontend-passed.png` (local pre-flight run: `local-sonarqube-run.txt` ✅) | ☐ |
| 9 | Successful CI run | Actions run page with all jobs green + summary | `09-ci/ci-success.png` | ☐ |
| 10 | Argo CD Application Synced/Healthy, auto-sync, self-heal, prune | Argo CD UI; `kubectl -n argocd get application capstan -o wide` | `10-argocd/app-synced.png`, `app.txt` | ☐ |
| 11 | App works through the frontend: health, login, upload, lookup DB → cache | `scripts/verify-k8s.sh`, section 2; browser | `11-k8s-verification/verify-*.txt`, `browser-*.png` | ☐ |
| 11 | Persistence after recreating `postgres-0` and `redis-0` | `scripts/verify-k8s.sh`, section 3 | same file | ☐ |
| 12 | Code change → new images → GitOps commit → Argo CD deploys it | Actions run, `deploy:` commit, Argo CD history, browser showing "v2" | `12-gitops-flow/*.png` | ☐ |
| 12 | Failed Quality Gate blocks publishing | Actions run: *Scan backend* red, *Build & push* skipped | `12-gitops-flow/gate-failed.png` | ☐ |
| 12 | Rollback by reverting Git | `scripts/gitops-rollback.sh` output, Argo CD history, image before/after | `12-gitops-flow/rollback.txt`, `rollback.png` | ☐ |

Raw, unredacted captures can go in `evidence/raw/`, which is gitignored.
