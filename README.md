# Capstan: three-tier Kubernetes deployment with CI/CD and GitOps

This repository deploys the **Result Publishing App** (React + nginx, Django, PostgreSQL,
Redis) to Kubernetes. It includes:

* a GitHub Actions CI pipeline
* SonarQube Quality Gates for the backend and the frontend
* delivery through Argo CD

The application code comes from
[roy35-909/3-tire-app](https://github.com/roy35-909/3-tire-app).

* **Students** look up their results by Student ID, with no login. Lookups are cached in
  Redis, and the UI shows whether a result was served from the *database* or the *cache*.
* **Teachers** log in and upload a CSV of results (see
  [backend/sample_results.csv](backend/sample_results.csv)).

## Architecture

```
                         ┌───────────────────────── Kubernetes namespace "capstan" ─────────────────────────┐
 Browser ──► NodePort    │  frontend (Deployment ×2)        backend (Deployment ×2)                         │
   :30080 / port-forward─┼─► nginx + React  ──/api,/admin──► Django + gunicorn :8000 ──► postgres-0          │
                         │   Service: NodePort               Service: ClusterIP   │      StatefulSet + PVC   │
                         │                                   readiness /api/health └──► redis-0 (AOF)        │
                         │                                   backend-migrate Job        StatefulSet + PVC   │
                         │                                   (Argo CD Sync hook)        headless Services   │
                         └────────────────────────────────────────────────────────────────────────▲─────────┘
                                                                                                  │ sync
 git push ─► GitHub Actions: tests ─► SonarQube + Quality Gate ─► build/push ─► bump tag ─► gitops/ ─► Argo CD
                                         (fail = stop)            Docker Hub     (git commit)
```

| Tier | Component | Kubernetes objects |
|------|-----------|--------------------|
| Presentation | React SPA served by nginx, which proxies `/api` | Deployment, NodePort Service `frontend:80` (node port 30080) |
| Application | Django REST + gunicorn | Deployment, ClusterIP Service `backend:8000`, migrate Job |
| Data | PostgreSQL 16 | StatefulSet, headless Service `postgres`, PVC `data-postgres-0` |
| Cache | Redis 7, AOF persistence | StatefulSet, headless Service `redis`, PVC `data-redis-0` |
| Config | settings / credentials | ConfigMap `app-config`; Secrets `postgres-credentials`, `django-secrets` (created by a script, not stored in Git) |

## Repository layout

| Path | Contents |
|------|----------|
| `backend/`, `frontend/` | Application source, Dockerfiles, tests, `sonar-project.properties` |
| `docker-compose.yml`, `.env.example` | Local stack (step 1) |
| `gitops/` | Kustomize manifests: the GitOps source that Argo CD deploys |
| `argocd/` | Argo CD `Application`, `AppProject` and install script |
| `.github/workflows/ci.yml` | CI pipeline |
| `sonarqube/` | SonarQube server (Compose) and project/Quality Gate setup script |
| `scripts/` | `create-secrets.sh`, `smoke-test.sh`, `verify-k8s.sh`, `gitops-rollback.sh` |
| `docs/` | [NEXT-STEPS.md](docs/NEXT-STEPS.md) (do-this-now checklist), [RUNBOOK.md](docs/RUNBOOK.md) (all 13 steps), [sonarqube.md](docs/sonarqube.md) |
| `evidence/` | Deployment evidence and its [checklist](evidence/README.md) |

## Quick start: Docker Compose

```bash
cp .env.example .env              # set the three change-me values
docker compose up -d --build
```

* App: http://localhost:3000. Log in as `teacher` with your `DJANGO_SUPERUSER_PASSWORD`.
* Health: http://localhost:3000/api/health/
* Smoke test: `set -a; . ./.env; set +a; TEACHER_PASSWORD=$DJANGO_SUPERUSER_PASSWORD scripts/smoke-test.sh`

## Deploy to Kubernetes

```bash
# 1. Namespace, StorageClass check and Secrets (values from the gitignored secrets.env)
cp secrets.env.example secrets.env && vi secrets.env
scripts/create-secrets.sh

# 2. Argo CD and the capstan Application
argocd/install.sh

# 3. Configure GitHub (secrets SONAR_HOST_URL, SONAR_TOKEN, DOCKERHUB_TOKEN; variable
#    DOCKERHUB_USERNAME) and push to main. CI builds the images and commits the tags to
#    gitops/, then Argo CD syncs them.

# 4. Verify readiness, endpoints, PVCs, the app and persistence
TEACHER_PASSWORD=... scripts/verify-k8s.sh
```

## Access

| What | How |
|------|-----|
| App | `kubectl -n capstan port-forward svc/frontend 8080:80`, then http://localhost:8080, or `http://<node-ip>:30080` |
| Teacher login | the username and password from `secrets.env` (`DJANGO_SUPERUSER_*`) |
| Django admin | `/admin/` on the same address |
| Argo CD | `kubectl -n argocd port-forward svc/argocd-server 8443:443`, then https://localhost:8443 (user `admin`) |
| SonarQube | `http://<sonarqube-host>:9000` |

## CI/CD flow

1. A push to `main` runs the backend tests against real PostgreSQL and Redis (coverage.py),
   the frontend tests (Vitest), and Kubernetes manifest validation.
2. SonarQube analyses both projects and the pipeline **waits for the Quality Gates**. If a gate
   fails, the pipeline stops and no image is published.
3. The images are built and pushed as `docker.io/<user>/capstan-{backend,frontend}:<run>-<sha7>`.
4. `kustomize edit set image` updates `gitops/kustomization.yaml`, and the pipeline commits the
   change with `[skip ci]`.
5. Argo CD (auto-sync, self-heal, prune) sees the commit and syncs. The migration Job runs
   before the new backend rolls out.
6. **Rollback:** `scripts/gitops-rollback.sh` reverts the tag commit, and Argo CD restores the
   previous images.

The pipeline has no cluster credentials and never runs `kubectl`.

## Security notes

* No credential values are stored in Git: `.env`, `secrets.env` and `sonarqube/.env` are
  gitignored, and only `*.example` files are committed.
* `settings.py` has no fallback secret key or database password.
* CI credentials are GitHub encrypted secrets. The pipeline itself uses only throwaway values
  for its ephemeral test database.
* PostgreSQL and Redis have no external exposure.

## Changes to the original app

* Added backend tests (16 tests, about 96 % coverage) and frontend tests (16 tests, about
  99 % coverage) so that SonarQube has coverage data.
* The frontend nginx DNS resolver is detected from `/etc/resolv.conf`. It was previously a
  hardcoded kube-dns IP.
* Removed the hardcoded default secret key and database password, and the recursive
  `COPY . .` in the backend image. SonarQube flagged both as vulnerabilities.
* Replaced the `k8s/` folder and its kubectl-based `cd.yml` with `gitops/` and Argo CD.
