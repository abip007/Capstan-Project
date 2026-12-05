# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A DevOps capstone: a three-tier "Result Publishing App" (React/Vite SPA served by nginx → Django REST + gunicorn → PostgreSQL 16, with Redis 7 as a cache) plus the delivery machinery around it: GitHub Actions CI, SonarQube Quality Gates, and GitOps deployment to Kubernetes through Argo CD. Most work here is about infrastructure and pipeline files rather than app features. [docs/RUNBOOK.md](docs/RUNBOOK.md) covers all 13 deployment steps, and [docs/NEXT-STEPS.md](docs/NEXT-STEPS.md) is the user's current to-do checklist. `evidence/` holds screenshots and command output that serve as proof of each step.

## Commands

Backend (run from `backend/`). Tests need **real PostgreSQL and Redis**, with no SQLite fallback. Start them with `docker compose up -d db redis` from the repo root and export the `POSTGRES_*`, `REDIS_URL` and `DJANGO_SECRET_KEY` env vars (CI uses `POSTGRES_HOST=localhost`):

```bash
pip install -r requirements-dev.txt
python manage.py check
python manage.py makemigrations --check --dry-run    # CI fails if migrations are missing
coverage run manage.py test --verbosity 2 && coverage report
python manage.py test results.tests.SomeTestClass.test_method   # single test
```

Frontend (run from `frontend/`):

```bash
npm ci
npm run dev                  # Vite on :3000, proxies /api to $VITE_BACKEND_URL (default http://localhost:8000)
npm test                     # vitest run
npm run test:coverage        # writes coverage/lcov.info, which SonarQube reads
npx vitest run tests/api.test.js            # single file
npx vitest run -t "name of test"            # single test by name
npm run build
```

Whole stack: `cp .env.example .env` (fill in the change-me values), then `docker compose up -d --build`. The app runs on http://localhost:3000 and the backend on :8000.

Manifest validation (same as CI): `kubectl kustomize gitops > rendered.yaml`, then run kubeconform `-strict` on it.

Scripts in `scripts/` are bash, so on Windows run them from Git Bash: `create-secrets.sh` (namespace and Secrets from the gitignored `secrets.env`), `smoke-test.sh`, `verify-k8s.sh` (needs `TEACHER_PASSWORD`), `gitops-rollback.sh`.

## Architecture and cross-file invariants

- **Same-origin `/api`**: the frontend never embeds a backend URL ([frontend/src/api.js](frontend/src/api.js)). In development the Vite proxy forwards `/api`. In containers, nginx ([frontend/nginx.conf.template](frontend/nginx.conf.template)) forwards `/api/`, `/admin/` and `/static/` to `$BACKEND_URL`. nginx resolves the backend on every request using `NGINX_RESOLVER`, which [frontend/docker-entrypoint.sh](frontend/docker-entrypoint.sh) reads from `/etc/resolv.conf`, so one image works under both Compose and Kubernetes. Don't hardcode a DNS IP.
- **Backend API** ([backend/results/views.py](backend/results/views.py)): `GET /api/results/<id>/` is public and cache-aside through Redis (`result:<id>` key, `RESULT_CACHE_TTL`). It returns `"source": "cache"|"database"`, which the UI displays. `POST /api/results/upload/` requires DRF token auth (`/api/auth/login/`), upserts CSV rows on (student_id, subject) inside a transaction, and invalidates the cache for the IDs it touched. `/api/health/` checks both DB and Redis and serves as the k8s readiness probe.
- **Settings use env vars only** ([backend/config/settings.py](backend/config/settings.py)): there is deliberately no default secret key or DB password, and startup fails when `DJANGO_SECRET_KEY` is unset and DEBUG is off. SonarQube flagged the old defaults, so don't add fallback credentials back.
- **Migrations**: [backend/entrypoint.sh](backend/entrypoint.sh) runs `migrate` and creates the teacher superuser when `RUN_MIGRATIONS=true`, which Compose sets. In Kubernetes the backend Deployment sets it to false. The Argo CD Sync-hook Job [gitops/migrate-job.yaml](gitops/migrate-job.yaml) (wave 1) handles migrations instead, ahead of the backend (wave 2) and frontend (wave 3).
- **GitOps flow** ([.github/workflows/ci.yml](.github/workflows/ci.yml)): tests → SonarQube scan with `sonar.qualitygate.wait=true` (a failing gate stops the pipeline) → build/push `docker.io/<user>/capstan-{backend,frontend}:<run>-<sha7>` → `kustomize edit set image` in [gitops/kustomization.yaml](gitops/kustomization.yaml) → bot commit `[skip ci]` to `main`. Argo CD ([argocd/application.yaml](argocd/application.yaml)) auto-syncs with prune and self-heal. CI never has cluster credentials or runs kubectl, so keep it that way. Manifests reference the images by the placeholder names `capstan-backend`/`capstan-frontend`, and kustomize rewrites them.
- **Local setup**: the cluster is Docker Desktop Kubernetes (kind-based, context `docker-desktop`, default StorageClass `standard`). SonarQube runs locally via [sonarqube/docker-compose.yml](sonarqube/docker-compose.yml), and the CI `sonarqube` job runs on the self-hosted runner container in that same file (`--profile runner`, label `capstan-sonar`). So the GitHub secret `SONAR_HOST_URL` is `http://sonarqube:9000`. All other jobs use GitHub-hosted runners.
- Pushes that touch only `gitops/`, `argocd/`, `docs/`, `evidence/`, `sonarqube/` or `*.md` skip CI (`paths-ignore`), which stops tag bumps from triggering CI again.
- **CI pushes commits to `main`**: always `git pull --rebase` before pushing.
- **Secrets are never committed**: `.env`, `secrets.env` and `sonarqube/.env` are gitignored, and only the `*.example` files are tracked. The k8s Secrets `postgres-credentials` and `django-secrets` come from `scripts/create-secrets.sh`, not from manifests.
- **SonarQube coverage wiring**: the backend uses `coverage xml` → `backend/coverage.xml` with `relative_files = True` in `.coveragerc`. The frontend uses `coverage/lcov.info`. Each project's `sonar-project.properties` sets its exclusions. Keep coverage high, because the Quality Gate enforces it on new code.
