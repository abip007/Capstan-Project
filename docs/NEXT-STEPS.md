# Step-by-step: complete the assignment (local Kubernetes)

Follow the assignment's 13 steps in order. Run every command in **Git Bash** from
`C:\DevOps\Capstan-Project`. 📸 marks a screenshot; save it to the path given.

**Already set up on this PC:**

| Piece | State | Where the credentials are (gitignored) |
|-------|-------|-----------------------------------|
| Kubernetes | Docker Desktop, context `docker-desktop`, StorageClass `standard` | — |
| Namespace + Secrets | `capstan` namespace, `postgres-credentials`, `django-secrets` | `secrets.env` (K8s teacher password) |
| Argo CD | installed, Application `capstan` registered | `kubectl -n argocd get secret argocd-initial-admin-secret ...` |
| SonarQube | http://localhost:9000, projects and Quality Gates created | `sonarqube/.env` (admin password, setup token, CI token) |

Show a password from these files when you need it:
`grep DJANGO_SUPERUSER_PASSWORD secrets.env`. **Never capture a password or token in a screenshot.**

---

## Step 1: Run the full application with Docker Compose

1. Create the Compose env file and set the three `change-me` values:
   ```bash
   cp .env.example .env
   openssl rand -hex 32          # paste this as DJANGO_SECRET_KEY
   notepad .env                  # also set POSTGRES_PASSWORD and DJANGO_SUPERUSER_PASSWORD
   ```
2. Build and start all four services:
   ```bash
   docker compose up -d --build
   docker compose ps                                  # db, redis healthy; backend, frontend Up
   ```
   📸 `evidence/01-docker-compose/compose-ps.png`: the `docker compose ps` output
3. Check that the migrations ran and the teacher account exists. The backend entrypoint does both on first start:
   ```bash
   docker compose logs backend | grep -E "Applying|migrations|Teacher account"
   docker compose exec backend python manage.py showmigrations results
   ```
   📸 `evidence/01-docker-compose/migrations-teacher.png`
4. In the browser, open http://localhost:3000:
   - 📸 `browser-home.png`: the home page
   - 📸 `browser-health.png`: http://localhost:3000/api/health/ showing `"status":"ok","database":"ok","redis":"ok"`
   - **Teacher Portal**: log in as `teacher` with the password from `.env`, then upload
     `backend/sample_results.csv`. 📸 `browser-login-upload.png` (Created/Updated summary)
   - **Check Result**: search `STU001`. 📸 `browser-lookup-db.png` (badge: *served from database*)
   - Search `STU001` again. 📸 `browser-lookup-cache.png` (badge: *served from cache*)
5. Optionally, run the scripted end-to-end test:
   ```bash
   set -a; . ./.env; set +a
   TEACHER_PASSWORD=$DJANGO_SUPERUSER_PASSWORD bash scripts/smoke-test.sh | tee evidence/01-docker-compose/smoke-test.txt
   ```
6. Stop Compose to free memory for the cluster. The data volumes are kept:
   `docker compose down`

## Step 2: Review the project and prepare the cluster

The namespace and storage check are already done (`evidence/02-cluster/prepare.txt`).
Capture them:
```bash
kubectl config current-context        # docker-desktop
kubectl get nodes -o wide             # 1 node Ready
kubectl get namespace capstan --show-labels
kubectl get storageclass              # standard (default): persistent storage available
```
📸 `evidence/02-cluster/cluster-ready.png`

For the review part, see [README.md](../README.md), `backend/Dockerfile`, `frontend/Dockerfile`,
`docker-compose.yml` and `gitops/`. The original repo's `k8s/` folder was replaced by `gitops/`.

## Step 3: Build and publish the images (done by CI)

CI builds both images, tags them `<run-number>-<git-sha>` (unique, so they support tracking
and rollback), and pushes them to Docker Hub. CI first needs credentials and the SonarQube
runner, so set those up now. This is also the setup for steps 8 and 9.

**3a. Docker Hub token.** At https://hub.docker.com go to **Account settings → Personal access
tokens → Generate new token**. Name it `capstan-ci`, give it **Read & Write** access, and copy it.

**3b. GitHub secrets.** In https://github.com/abip007/Capstan-Project go to
**Settings → Secrets and variables → Actions**:

| Tab | Name | Value |
|-----|------|-------|
| Secrets | `SONAR_HOST_URL` | `http://sonarqube:9000` |
| Secrets | `SONAR_TOKEN` | output of `grep SONAR_CI_TOKEN sonarqube/.env \| cut -d= -f2` |
| Secrets | `DOCKERHUB_TOKEN` | the Docker Hub token |
| Variables | `DOCKERHUB_USERNAME` | your Docker Hub username |

📸 `evidence/09-ci/github-secrets.png`: the Secrets list. GitHub shows names only, never values.

**3c. Repository settings.**
- **Settings → Actions → General → Workflow permissions**: select **Read and write permissions**, then Save.
- **Fork pull request workflows**: keep "Require approval", so nobody else's code runs on your PC.

**3d. Register the self-hosted runner.** It runs only the SonarQube job, next to your local SonarQube.
1. Go to **Settings → Actions → Runners → New self-hosted runner**. Copy the token from the
   `./config.sh --url ... --token XXXXX` line. It is valid for 1 hour.
2. Start the runner:
   ```bash
   cd sonarqube
   echo "RUNNER_TOKEN=XXXXX" >> .env
   docker compose --profile runner up -d
   docker compose logs -f runner        # wait for "Listening for Jobs", then Ctrl+C
   cd ..
   ```
3. Refresh the Runners page: `capstan-local-sonar` should be **Idle**. 📸 `evidence/09-ci/runner-idle.png`

**3e. Push. This starts the first CI run.**
```bash
git add -A
git status                               # must NOT list .env, secrets.env or sonarqube/.env
git commit -m "ci: local SonarQube with self-hosted runner; fix secret redaction"
git push origin main
```
In **Actions**, wait until all 6 jobs are green (5–10 minutes). Then:
- 📸 `evidence/03-images/dockerhub-tags.png`: Docker Hub repositories `capstan-backend` and
  `capstan-frontend` with a tag such as `5-abc1234`
- 📸 `evidence/03-images/ci-published-images.png`: the run's *Published images* summary
- Pull the tag-bump commit that CI made: `git pull`

If something fails:

| Symptom | Fix |
|---------|-----|
| SonarQube job stuck on "Waiting for a runner" | the runner is not running: `cd sonarqube && docker compose --profile runner up -d` |
| SonarQube step can't connect | `SONAR_HOST_URL` must be exactly `http://sonarqube:9000`; check SonarQube with `curl localhost:9000/api/system/status` |
| `401 unauthorized` at Docker login | wrong `DOCKERHUB_TOKEN`, or the `DOCKERHUB_USERNAME` variable is missing |
| `update-gitops` push refused | step 3c: Read and write permissions |

## Step 4: Application configuration (ConfigMap and Secrets)

- Non-sensitive settings go in the ConfigMap `app-config` ([gitops/configmap.yaml](../gitops/configmap.yaml), in Git).
- Credentials go in the Secrets `postgres-credentials` and `django-secrets`, which
  `scripts/create-secrets.sh` creates from `secrets.env`. They are **not** in Git.

```bash
{ kubectl -n capstan describe configmap app-config
  kubectl -n capstan describe secret postgres-credentials django-secrets; } | tee evidence/04-config/config.txt
git check-ignore -v .env secrets.env sonarqube/.env      # proves they are gitignored
```
`describe secret` shows sizes only, never values. 📸 `evidence/04-config/config.png`

## Step 5: PostgreSQL and Redis (StatefulSets)

These are already running (deployed by Argo CD).
```bash
kubectl -n capstan get statefulset,pods -l 'app.kubernetes.io/name in (postgres,redis)'
kubectl -n capstan get svc postgres redis        # CLUSTER-IP "None" = headless, no external port
kubectl -n capstan get pvc                       # data-postgres-0, data-redis-0: Bound
kubectl -n capstan exec redis-0 -- redis-cli CONFIG GET appendonly   # yes = persistence on
```
📸 `evidence/05-data/statefulsets.png`

## Step 6: Django backend

After the first CI run, Argo CD deploys the migration Job, then the backend.
```bash
kubectl -n capstan get deploy backend; kubectl -n capstan get svc backend    # ClusterIP (internal)
kubectl -n capstan get jobs
kubectl -n capstan logs job/backend-migrate      # migrations applied + "Teacher account ... created"
kubectl -n capstan describe deploy backend | grep -E "Readiness|POSTGRES_HOST|REDIS_URL" -A1
kubectl -n capstan get configmap app-config -o jsonpath='{.data.POSTGRES_HOST}{"\n"}{.data.REDIS_URL}{"\n"}'
```
📸 `evidence/06-backend/backend.png`

> **If the backend never appears:** before CI ran, Argo CD tried to start the migration Job
> with the placeholder tag `initial`, and that sync can get stuck on it. In the Argo CD UI
> (step 10), open the **capstan** app and click **Terminate** on the running operation, then
> **Sync → Synchronize**. Or run
> `kubectl -n capstan delete job -l app.kubernetes.io/name=backend-migrate` and click **Sync**.

## Step 7: Frontend

```bash
kubectl -n capstan get deploy frontend; kubectl -n capstan get svc frontend
kubectl -n capstan port-forward svc/frontend 8080:80       # keep this terminal open
```
Open **http://localhost:8080**. Docker Desktop's kind-based cluster does not publish NodePort
30080 to Windows, so use the port-forward. nginx proxies `/api` to
`backend.capstan.svc.cluster.local:8000`.
📸 `evidence/07-frontend/browser-home.png`

## Step 8: SonarQube

1. Open http://localhost:9000 and log in as `admin` (the password is in
   `grep SONAR_ADMIN_PASSWORD sonarqube/.env`).
2. Screenshots:
   - 📸 `evidence/08-sonarqube/projects.png`: **Projects** page, both projects **Passed**
   - 📸 `backend-passed.png` and `frontend-passed.png`: each project's overview (coverage, issues)
   - 📸 `quality-gate.png`: **Quality Gates → capstan-gate** with its conditions
   - 📸 `ci-gate-log.png`: in the CI run, *SonarQube analysis → Scan backend* log showing
     `QUALITY GATE STATUS: PASSED`
3. Tokens are stored securely: `SONAR_TOKEN` exists only as a GitHub secret (screenshot from 3b),
   and the local copy is in gitignored `sonarqube/.env`.

The gate blocks publishing because `build-push` has `needs: [sonarqube, ...]`. A red gate fails
the scan step, so the images are never built. Step 12 demonstrates this.

## Step 9: CI pipeline (GitHub Actions)

Pipeline: [.github/workflows/ci.yml](../.github/workflows/ci.yml). It runs on every push to `main`:
checkout → backend tests (real PostgreSQL + Redis) + frontend tests → SonarQube scan + Quality
Gate → build, tag and push images → `kustomize edit set image` → commit to `gitops/`.

- 📸 `evidence/09-ci/ci-success.png`: the run page with all jobs green (the graph)
- 📸 `evidence/09-ci/ci-summary.png`: the summary below it (Quality Gate table, images, GitOps)
- 📸 `evidence/09-ci/gitops-commit.png`: **Code → Commits** showing
  `deploy: capstan <tag> [skip ci]` by github-actions[bot]

## Step 10: Argo CD continuous delivery

1. Open the UI. Keep this running in a second terminal:
   ```bash
   kubectl -n argocd port-forward svc/argocd-server 8443:443
   ```
   Get the password:
   `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo`
   Then open https://localhost:8443, accept the certificate warning, and log in as `admin`.
2. Wait for **capstan: Synced, Healthy**.
   - 📸 `evidence/10-argocd/app-synced.png`: the app tree (all resources green)
   - 📸 `evidence/10-argocd/app-details.png`: **App Details**, showing Auto-sync ✔, Prune ✔, Self-heal ✔
   - `kubectl -n argocd get application capstan -o wide | tee evidence/10-argocd/app.txt`
3. Self-heal demo:
   ```bash
   kubectl -n capstan scale deploy/frontend --replicas=5
   kubectl -n capstan get deploy frontend -w      # Argo CD resets it to 2 within seconds; Ctrl+C
   ```
   📸 `evidence/10-argocd/self-heal.png`
4. CI never deploys: the workflow has no kubeconfig. Its only `kubectl` use is
   `kubectl kustomize` in the manifest-validation job, which renders YAML offline.

## Step 11: Verify behaviour and persistence

1. In the browser at http://localhost:8080 (port-forward from step 7):
   - `/api/health/` 📸 `evidence/11-k8s-verification/browser-health.png`
   - Teacher Portal: log in as `teacher` with the password from `grep DJANGO_SUPERUSER_PASSWORD secrets.env`,
     then upload the CSV. 📸 `browser-upload.png`
   - `STU001` lookup 📸 `browser-lookup-db.png`, then again 📸 `browser-lookup-cache.png`
2. Run the full check: readiness, endpoints, PVCs, the app test, and recreating the
   postgres/redis pods. It writes `evidence/11-k8s-verification/verify-*.txt`.
   ```bash
   TEACHER_PASSWORD=$(grep DJANGO_SUPERUSER_PASSWORD secrets.env | cut -d= -f2) LOCAL_PORT=8081 bash scripts/verify-k8s.sh
   ```
   📸 `evidence/11-k8s-verification/persistence.png`: the end of the output (PASS lines and pod UIDs changed)
3. Refresh the browser: STU001 is still there after the pods were recreated.

## Step 12: Verify the CI/CD and GitOps workflow

**12a. A code change goes all the way to the cluster**
```bash
git pull
sed -i 's|<h1>Result Portal</h1>|<h1>Result Portal v2</h1>|' frontend/src/App.jsx
git commit -am "feat: show v2 in the header" && git push
```
1. Actions: all green and a new tag. 📸 `evidence/12-gitops-flow/ci-v2.png`
2. A new `deploy: capstan <tag>` commit appears. 📸 `deploy-commit.png`
3. Argo CD syncs within about 3 minutes (click **Refresh** to speed it up).
   📸 `argocd-synced-v2.png` (History shows the new revision)
4. Refresh http://localhost:8080 (restart the port-forward if it dropped). The header says
   **Result Portal v2**. 📸 `browser-v2.png`

**12b. A failed Quality Gate blocks publishing**
```bash
. sonarqube/.env
curl -u "$SONAR_ADMIN_TOKEN:" -X POST http://localhost:9000/api/qualitygates/select -d gateName=capstan-strict -d projectKey=capstan-backend
git pull
echo "# quality gate demo" >> backend/results/__init__.py
git commit -am "test: quality gate failure demo" && git push
```
1. Actions: **Scan backend** is red (`QUALITY GATE STATUS: FAILED`), and **Build & push** and
   **Update image tags** are *skipped*. 📸 `evidence/12-gitops-flow/gate-failed.png`
2. SonarQube shows capstan-backend **Failed**. 📸 `gate-failed-sonar.png`
3. Docker Hub has no new tag. 📸 `gate-failed-no-image.png`
4. Restore the normal gate:
   ```bash
   curl -u "$SONAR_ADMIN_TOKEN:" -X POST http://localhost:9000/api/qualitygates/select -d gateName=capstan-gate -d projectKey=capstan-backend
   ```

**12c. Roll back by reverting Git**
```bash
bash scripts/gitops-rollback.sh | tee evidence/12-gitops-flow/rollback.txt
```
The script reverts the latest `deploy:` commit (v2) and pushes. Argo CD syncs the previous tags.
```bash
kubectl -n capstan get deploy -o custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image | tee -a evidence/12-gitops-flow/rollback.txt
```
- The browser shows **Result Portal** without "v2". 📸 `browser-rolled-back.png`
- Argo CD **History and rollback** shows the revert revision. 📸 `rollback-argocd.png`

## Step 13: Submit the evidence

1. Open every file in `evidence/` and check that no password, token or Argo CD password is
   visible. Blur any that are.
2. Tick the boxes in [evidence/README.md](../evidence/README.md).
3. Commit. Evidence-only commits do not trigger CI.
   ```bash
   git pull
   git add evidence && git commit -m "docs: deployment evidence" && git push
   ```
4. Submit https://github.com/abip007/Capstan-Project. It contains the Compose file, `gitops/`
   manifests, the CI pipeline, the SonarQube config (`sonarqube/`, `*/sonar-project.properties`),
   the Argo CD manifests (`argocd/`) and the README.

## Clean up afterwards

```bash
cd sonarqube && docker compose --profile runner down     # SonarQube + runner (data kept)
```
Optionally, turn off Kubernetes in Docker Desktop.
