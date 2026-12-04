# Capstan runbook: assignment steps 1–13

Commands are for bash (Linux/macOS, or Git Bash/WSL on Windows). Each step says which evidence
to save under [`evidence/`](../evidence/README.md).

**Prerequisites:** Docker, `kubectl` and a Kubernetes cluster with a default StorageClass. Any
of these works: minikube, kind, k3s, kubeadm, or EKS with the EBS CSI add-on. You also need a
Docker Hub account and a SonarQube host (see [sonarqube.md](sonarqube.md)).

---

## 1. Run the full application with Docker Compose

```bash
git clone https://github.com/abip007/Capstan-Project.git capstan && cd capstan
cp .env.example .env            # set POSTGRES_PASSWORD, DJANGO_SECRET_KEY, DJANGO_SUPERUSER_PASSWORD
docker compose up -d --build
docker compose ps               # all 4 services "healthy"
```

* **Migrations and the teacher account:** `backend/entrypoint.sh` runs `migrate` and
  `createsuperuser --noinput` when the container starts, using `DJANGO_SUPERUSER_*` from
  `.env`. To check:
  `docker compose exec backend python manage.py showmigrations results` and
  `docker compose logs backend | grep Teacher`.
* **Browser:** open http://localhost:3000. Use *Teacher Portal* to log in and upload
  `backend/sample_results.csv`. Use *Check Result* to look up `STU001` twice: the badge
  changes from *served from database* to *served from cache*.
* **Scripted check:**
  `set -a; . ./.env; set +a; TEACHER_PASSWORD=$DJANGO_SUPERUSER_PASSWORD scripts/smoke-test.sh`

Evidence: `evidence/01-docker-compose/` (a sample run is already there), plus browser
screenshots.

## 2. Review the project and prepare the cluster

| File | Purpose |
|------|---------|
| `backend/Dockerfile` | python:3.12-slim, gunicorn :8000, non-root user, `/api/health/` health check |
| `frontend/Dockerfile` | multi-stage: Node build, then nginx:1.27. nginx proxies `/api`, `/admin` and `/static` to `BACKEND_URL` |
| `docker-compose.yml` | db, redis (AOF), backend and frontend with health checks and named volumes |
| `gitops/` | Kubernetes manifests (Kustomize) that Argo CD deploys |

The original `k8s/` folder and its `cd.yml`, which ran `kubectl apply` from CI, were replaced
by `gitops/` and Argo CD.

```bash
cp secrets.env.example secrets.env && vi secrets.env   # real values; gitignored
scripts/create-secrets.sh
```

The script creates the namespace `capstan`, prints the StorageClasses (and warns if none is the
default), and creates the Secrets. You can check them with
`kubectl get ns capstan` and `kubectl get storageclass`.

## 3. Build and publish the images

CI does this on every push to `main` (step 9). Images:

* `docker.io/<DOCKERHUB_USERNAME>/capstan-backend:<run>-<sha7>`
* `docker.io/<DOCKERHUB_USERNAME>/capstan-frontend:<run>-<sha7>`

Each tag is unique: the run number gives the order and the commit SHA links the image to its
source. `latest` is also pushed, but the manifests never use it, so rollbacks stay exact.
To build by hand:

```bash
TAG=manual-$(git rev-parse --short HEAD)
docker build -t docker.io/$USER/capstan-backend:$TAG backend
docker build -t docker.io/$USER/capstan-frontend:$TAG frontend
docker push docker.io/$USER/capstan-backend:$TAG && docker push docker.io/$USER/capstan-frontend:$TAG
```

If you keep the Docker Hub repositories private, give the cluster an `imagePullSecret`.

## 4. Application configuration

| Setting | Where | Kind |
|---------|-------|------|
| `POSTGRES_DB`, `POSTGRES_HOST`, `POSTGRES_PORT`, `REDIS_URL`, `RESULT_CACHE_TTL`, `DJANGO_DEBUG`, `DJANGO_ALLOWED_HOSTS`, `DJANGO_CSRF_TRUSTED_ORIGINS`, `LOG_LEVEL` | `gitops/configmap.yaml` (`app-config`) | ConfigMap |
| `POSTGRES_USER`, `POSTGRES_PASSWORD` | Secret `postgres-credentials` | Secret |
| `DJANGO_SECRET_KEY`, `DJANGO_SUPERUSER_USERNAME/PASSWORD/EMAIL` | Secret `django-secrets` | Secret |
| `BACKEND_URL` (frontend) | `gitops/frontend.yaml` env | plain env |

No credential value is in Git. The Secrets are created from the gitignored `secrets.env` by
`scripts/create-secrets.sh`, and `settings.py` has no fallback passwords: the backend refuses
to start without `DJANGO_SECRET_KEY`.

## 5. PostgreSQL and Redis

These are defined in `gitops/postgres.yaml` and `gitops/redis.yaml`:

* There is one **StatefulSet** for each (`postgres-0`, `redis-0`).
* Each has a **headless Service** (`clusterIP: None`), which gives a stable identity such as
  `postgres-0.postgres.capstan.svc.cluster.local`.
* Each has a **volumeClaimTemplate**, which creates the 1 Gi PVCs `data-postgres-0` and
  `data-redis-0`.
* Redis runs with `--appendonly yes --appendfsync everysec` and RDB snapshots, writing to its
  PVC.
* Neither has a NodePort, LoadBalancer or Ingress, so both are reachable only inside the
  cluster.

## 6. Django backend

`gitops/backend.yaml` has a Deployment with 2 replicas and a ClusterIP Service `backend:8000`:

* It connects to `postgres.capstan.svc.cluster.local` and
  `redis://redis.capstan.svc.cluster.local:6379/0`.
* **Readiness probe:** `GET /api/health/`, which succeeds only when both PostgreSQL and Redis
  respond. **Liveness probe:** a TCP check, so a database outage does not cause restart loops.
* **Migrations and the teacher account:** the `backend-migrate` Job (`gitops/migrate-job.yaml`)
  runs as an Argo CD **Sync hook in wave 1**. That is after PostgreSQL and Redis (wave 0) are
  healthy and before the backend rolls out (wave 2). It runs on every sync, so each new image
  is migrated before it serves traffic. You can check it with `kubectl -n capstan logs job/backend-migrate`.

## 7. Frontend

`gitops/frontend.yaml` has a Deployment with 2 replicas and a **NodePort** Service on
`30080`. nginx proxies `/api` to `backend.capstan.svc.cluster.local:8000`. The DNS resolver
(kube-dns) is detected from `/etc/resolv.conf` at startup, so the same image works in Compose
and in Kubernetes. Ways to open the app:

* `kubectl -n capstan port-forward svc/frontend 8080:80`, then http://localhost:8080
* `http://<node-ip>:30080`. On minikube, use `minikube service frontend -n capstan --url`.
  On kind, map port 30080 in the cluster config.
* With an ingress controller, use `gitops/optional/ingress.yaml`.

## 8. SonarQube

See [sonarqube.md](sonarqube.md). In short: run `sonarqube/docker-compose.yml`, then
`sonarqube/setup-projects.sh`, then add the `SONAR_HOST_URL` and `SONAR_TOKEN` GitHub secrets.

## 9. CI pipeline (GitHub Actions)

The pipeline is [`.github/workflows/ci.yml`](../.github/workflows/ci.yml). It is triggered by
pushes to `main` (except changes limited to `gitops/`, docs or evidence), by pull requests
(tests and analysis only) and by manual runs.

```
backend-test ─┐                          (Postgres + Redis service containers, coverage.py)
frontend-test ┼─► sonarqube ─┐           (scan both, wait for the Quality Gates)
manifests ────┴──────────────┴─► build-push ─► update-gitops
                                  (Docker Hub,     (kustomize edit set image,
                                   <run>-<sha7>)    commit "[skip ci]" to main)
```

Repository settings, under *Settings → Secrets and variables → Actions*:

| Type | Name | Value |
|------|------|-------|
| Secret | `SONAR_HOST_URL` | `http://<sonarqube>:9000` |
| Secret | `SONAR_TOKEN` | SonarQube analysis token |
| Secret | `DOCKERHUB_TOKEN` | Docker Hub → Account settings → Personal access tokens (Read & Write) |
| Variable | `DOCKERHUB_USERNAME` | your Docker Hub username |

`update-gitops` pushes with the built-in `GITHUB_TOKEN` and requests `contents: write` itself.
If `main` is protected, allow GitHub Actions to push, or change the job to open a PR. Before
the first run, set `newName` in `gitops/kustomization.yaml` to your Docker Hub username. This
is optional, because CI overwrites it.

## 10. Argo CD

```bash
argocd/install.sh        # installs Argo CD, applies argocd/project.yaml and argocd/application.yaml
kubectl -n argocd get application capstan -w
```

`argocd/application.yaml` watches `gitops/` on `main` of
`https://github.com/abip007/Capstan-Project.git` with:

* `automated.prune: true`: objects deleted from Git are deleted from the cluster.
* `automated.selfHeal: true`: manual changes to the cluster are reverted. Test it with
  `kubectl -n capstan scale deploy/frontend --replicas=5`; Argo CD sets it back to 2.
* `CreateNamespace=true` and a retry policy.

Argo CD polls Git about every 3 minutes. For instant syncs, add a GitHub webhook to
`https://<argocd>/api/webhook`. The repository must be public, or registered in Argo CD with a
read-only deploy key.

**The CI pipeline never runs kubectl.** It has no kubeconfig, and its only output is a Git
commit.

The first sync only completes after CI has pushed real images. Until then the `initial` tag
does not exist and the Deployments show `ImagePullBackOff`.

## 11. Verify behaviour and persistence

```bash
TEACHER_PASSWORD=<teacher password> scripts/verify-k8s.sh
```

The script:

1. Lists StatefulSets, Deployments, Pods, Jobs, Services, **endpoints** and **PVCs/PVs**, and
   waits for all pods to be Ready.
2. Port-forwards the frontend. It checks `/api/health/` through nginx, logs in as the teacher,
   uploads the sample CSV, and looks up `STU001` twice: the first from the **database**, the
   second from the **cache**. It also greps the backend logs for `cache MISS` and `cache HIT`.
3. Deletes `postgres-0` and `redis-0`, waits for new pods (their UIDs are printed), and proves
   that the row count and the Redis key are unchanged.

Output goes to `evidence/11-k8s-verification/verify-<timestamp>.txt`. Also take browser
screenshots of the login, the upload and the two lookups.

## 12. Verify the CI/CD and GitOps workflow

**Change → CI → GitOps → Argo CD**

```bash
sed -i 's|<h1>Result Portal</h1>|<h1>Result Portal v2</h1>|' frontend/src/App.jsx
git commit -am "feat: show v2 in the header" && git push
```

1. In Actions → CI, every job should be green. The Quality Gate summary shows `OK` for both
   projects.
2. Docker Hub should have the new `<run>-<sha7>` tags.
3. `main` should have a `deploy: capstan <tag> [skip ci]` commit from `github-actions[bot]`.
4. Argo CD shows *Synced* / *Healthy* at the new revision:
   `kubectl -n capstan get deploy -o wide` shows the new image, and the browser shows "v2".

**A failed Quality Gate blocks publishing:** see [sonarqube.md §5](sonarqube.md#5-demonstrating-a-failed-gate-assignment-step-12).
*Build & push* and *Update gitops* are skipped, and no new tag appears.

**Rollback through Git**

```bash
scripts/gitops-rollback.sh          # git revert of the last "deploy:" commit, then push
kubectl -n argocd get application capstan -w
kubectl -n capstan get deploy -o custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image
```

The browser shows "Result Portal" again. In the Argo CD UI, *History and rollback* shows both
revisions.

## 13. Submit the evidence

Follow [evidence/README.md](../evidence/README.md). Before committing, redact tokens,
passwords, the Argo CD admin password, IP addresses you consider private and AWS account IDs.
The scripts never print secret values.
