# What to do now: step by step

Do these in order. Run every command in **Git Bash**, from the repo folder
`E:\devops\capstanproject\capstan`, unless the step says otherwise.

Recommended setup (cheapest and simplest):

| Piece | Where |
|-------|-------|
| Kubernetes cluster | Docker Desktop's built-in Kubernetes (free, on your PC) |
| SonarQube | a small AWS EC2 VM, because GitHub's runners must reach it over the internet |
| Images | Docker Hub |

> **Rule:** CI commits to `main` (the tag bumps). Always run `git pull` before you push.

---

## Step 1: Take the Docker Compose screenshots (the stack is still running)

1. Find your teacher password: open `capstan/.env` and copy the value of `DJANGO_SUPERUSER_PASSWORD`.
2. Open http://localhost:3000 in a browser and take these screenshots:
   - `evidence/01-docker-compose/browser-home.png`: the home page.
   - `browser-health.png`: http://localhost:3000/api/health/ showing `"status":"ok"`.
   - `browser-login-upload.png`: Teacher Portal, log in as `teacher`, upload
     `backend/sample_results.csv`, with the "Created/Updated" summary visible.
   - `browser-lookup-db.png`: Check Result, `STU001`, with the badge showing **served from database**.
     If it says cache, upload the CSV again first; uploading clears the cache.
   - `browser-lookup-cache.png`: search `STU001` again, with the badge showing **served from cache**.
3. Take a screenshot of the terminal output of `docker compose ps`.
4. Stop the stack to free memory: `docker compose down`. This keeps the data volumes.

## Step 2: Docker Hub token

1. Log in at https://hub.docker.com and note your **username**.
2. Go to **Account settings → Personal access tokens → Generate new token**. Name it
   `capstan-ci`, give it **Read & Write** access, and copy the token.
3. If your username is not `abip007`, edit `gitops/kustomization.yaml` and replace `abip007`
   in both `newName:` lines. This is optional, because CI overwrites them on its first run.

## Step 3: SonarQube on an EC2 VM

1. In the AWS Console, go to **EC2 → Launch instance**:
   - AMI: **Ubuntu 24.04**. Type: **t3.medium** (4 GB RAM is the minimum). Disk: **20 GB**.
   - Security group inbound rules: **SSH 22** from *My IP*, and **Custom TCP 9000** from
     `0.0.0.0/0`. GitHub runner IPs change, so port 9000 has to be open to everyone.
2. SSH in and install Docker:
   ```bash
   ssh -i <key>.pem ubuntu@<EC2-PUBLIC-IP>
   curl -fsSL https://get.docker.com | sudo sh
   sudo usermod -aG docker ubuntu && exit        # log out and back in
   ssh -i <key>.pem ubuntu@<EC2-PUBLIC-IP>
   ```
3. Start SonarQube:
   ```bash
   echo "vm.max_map_count=524288" | sudo tee /etc/sysctl.d/99-sonarqube.conf && sudo sysctl --system
   git clone https://github.com/abip007/Capstan-Project.git && cd Capstan-Project/sonarqube
   echo "SONAR_DB_PASSWORD=$(openssl rand -hex 16)" > .env
   docker compose up -d
   curl -s localhost:9000/api/system/status       # repeat until "status":"UP" (1–3 min)
   ```
4. In your browser, open `http://<EC2-PUBLIC-IP>:9000`, log in as `admin` / `admin`, and set a
   new password.
5. Create an admin token: click the avatar, then **My Account → Security**. Name it `setup`,
   type **User token**, then **Generate** and copy it.
6. Still on the VM, create the projects and Quality Gates:
   ```bash
   cd ~/Capstan-Project
   SONAR_HOST_URL=http://localhost:9000 SONAR_ADMIN_TOKEN=<setup-token> bash sonarqube/setup-projects.sh
   ```
7. Create the CI token in the same place (**My Account → Security**). Name it `github-ci`, type
   **Global Analysis Token**, then copy it.

## Step 4: GitHub secrets and variable

Go to https://github.com/abip007/Capstan-Project, then **Settings → Secrets and variables → Actions**.

| Tab | Name | Value |
|-----|------|-------|
| Secrets | `SONAR_HOST_URL` | `http://<EC2-PUBLIC-IP>:9000` |
| Secrets | `SONAR_TOKEN` | the `github-ci` token |
| Secrets | `DOCKERHUB_TOKEN` | the Docker Hub token |
| Variables | `DOCKERHUB_USERNAME` | your Docker Hub username |

## Step 5: First CI run

1. Go to GitHub, then **Actions → CI → Run workflow → main → Run workflow**.
2. Wait until all 6 jobs are green. That takes about 5–8 minutes.
3. Take these screenshots:
   - `evidence/09-ci/ci-success.png`: the run page with every job green, scrolled down so the
     summary (Quality Gate OK, published images, GitOps) is visible.
   - `evidence/08-sonarqube/backend-passed.png` and `frontend-passed.png`: in SonarQube, open
     each project's dashboard, which should show **Passed**.
   - `evidence/03-images/dockerhub-tags.png`: Docker Hub showing `capstan-backend` and
     `capstan-frontend` with a tag like `1-f16986e`.
4. In GitHub **Code → Commits**, you should now see `deploy: capstan <tag> [skip ci]` by
   github-actions[bot].
5. Pull it locally: `git pull`.

If a job fails, open the log. The usual causes are:

| Error | Cause |
|-------|-------|
| `401` / `unauthorized` at Docker login | wrong token, or the username variable is missing |
| SonarQube timeout | port 9000 is closed, or the `SONAR_HOST_URL` secret is wrong |
| `update-gitops` push refused | Settings → Actions → General → Workflow permissions → choose *Read and write* |

## Step 6: Turn on Kubernetes in Docker Desktop

1. Go to **Docker Desktop → Settings → Kubernetes → Enable Kubernetes**, then **Apply & restart**.
   Wait for the green "Kubernetes running" status.
2. Check it:
   ```bash
   kubectl config use-context docker-desktop
   kubectl get nodes                  # 1 node Ready
   kubectl get storageclass           # "hostpath (default)": persistent storage is available
   ```

## Step 7: Namespace and Secrets (assignment steps 2 and 4)

```bash
cp secrets.env.example secrets.env
notepad secrets.env                   # replace every change-me; remember the teacher password
mkdir -p evidence/02-cluster evidence/03-images evidence/04-config evidence/08-sonarqube evidence/09-ci evidence/10-argocd evidence/12-gitops-flow
bash scripts/create-secrets.sh | tee evidence/02-cluster/prepare.txt
```

## Step 8: Install Argo CD and create the Application (step 10)

```bash
bash argocd/install.sh
```

1. In a **second** Git Bash window, keep this running:
   `kubectl -n argocd port-forward svc/argocd-server 8443:443`
2. Get the admin password:
   `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo`
3. Open https://localhost:8443, accept the certificate warning, and log in as `admin`.
4. Wait until the **capstan** app shows **Synced** and **Healthy**. That takes 1–3 minutes.
   Then:
   ```bash
   kubectl -n capstan get pods        # postgres-0, redis-0, 2× backend, 2× frontend Running
   kubectl -n argocd get application capstan -o wide | tee evidence/10-argocd/app.txt
   ```
5. Take a screenshot: `evidence/10-argocd/app-synced.png`, showing the app tree, plus the
   *App Details* panel with Auto-sync, Prune and Self-heal enabled.

## Step 9: Open the app on Kubernetes (step 7)

Open **http://localhost:30080**. Docker Desktop exposes NodePorts on localhost. Log in with the
teacher password from `secrets.env`, upload the CSV, and look up `STU001` twice. Save the
screenshots as `evidence/11-k8s-verification/browser-*.png`.

## Step 10: Verification script (step 11)

```bash
TEACHER_PASSWORD='<teacher password from secrets.env>' bash scripts/verify-k8s.sh
```

The script shows readiness, endpoints and bound PVCs, runs the app test with the cache check,
then deletes the PostgreSQL and Redis pods and shows that the data is still there. The output
is saved automatically in `evidence/11-k8s-verification/`.

ConfigMap and Secrets evidence (`describe` shows key names only, never values):

```bash
{ kubectl -n capstan describe configmap app-config; kubectl -n capstan describe secret postgres-credentials django-secrets; } | tee evidence/04-config/config.txt
```

## Step 11: Self-heal demo (optional but impressive)

```bash
kubectl -n capstan scale deploy/frontend --replicas=5
kubectl -n capstan get deploy frontend -w     # Argo CD puts it back to 2 within seconds
```

## Step 12: Code change goes through the whole CI/CD path (step 12)

```bash
git pull
sed -i 's|<h1>Result Portal</h1>|<h1>Result Portal v2</h1>|' frontend/src/App.jsx
git commit -am "feat: show v2 in the header" && git push
```

1. Watch Actions. All jobs should go green, with a new tag such as `2-abc1234`.
2. A new `deploy:` commit appears. Within about 3 minutes Argo CD syncs it. Click **Refresh**
   in Argo CD to make it faster.
3. Refresh http://localhost:30080. The header should say **Result Portal v2**.
4. Save screenshots in `evidence/12-gitops-flow/`: the CI run, the `deploy:` commit, Argo CD
   **History and rollback**, and the browser showing v2.

## Step 13: A failed Quality Gate blocks publishing (step 12)

Run this on the EC2 VM, or anywhere with the setup token:

```bash
curl -u "<setup-token>:" -X POST "http://<EC2-IP>:9000/api/qualitygates/select" -d gateName=capstan-strict -d projectKey=capstan-backend
```

On your PC:

```bash
git pull
echo "# quality gate demo" >> backend/results/__init__.py
git commit -am "test: quality gate failure demo" && git push
```

1. In Actions, **Scan backend** should be red with `QUALITY GATE STATUS: FAILED`, and
   **Build & push** and **Update gitops** should be grey (*skipped*).
2. Docker Hub should have no new tag.
3. Save the screenshot as `evidence/12-gitops-flow/gate-failed.png`.
4. Restore the normal gate:
   ```bash
   curl -u "<setup-token>:" -X POST "http://<EC2-IP>:9000/api/qualitygates/select" -d gateName=capstan-gate -d projectKey=capstan-backend
   ```

## Step 14: Rollback through Git (step 12)

```bash
bash scripts/gitops-rollback.sh | tee evidence/12-gitops-flow/rollback.txt
kubectl -n capstan get deploy -o custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image
```

After Argo CD syncs, the image tags go back to the previous ones and the browser shows
**Result Portal** without "v2". Save a screenshot of Argo CD history as
`evidence/12-gitops-flow/rollback.png`.

## Step 15: Submit (step 13)

1. Open every evidence file and screenshot and check that no passwords, tokens or the Argo CD
   admin password are visible. Blur them if they are.
2. Tick the boxes in `evidence/README.md`.
3. Commit and push. Evidence-only commits do not trigger CI.
   ```bash
   git pull
   git add evidence && git commit -m "docs: deployment evidence" && git push
   ```
4. Submit the link: https://github.com/abip007/Capstan-Project

## Step 16: Clean up (avoid AWS charges)

- **Stop** or terminate the EC2 SonarQube VM when you are done.
- Optionally turn off Kubernetes in Docker Desktop.
- Remove the local SonarQube left from my test run:
  `cd sonarqube && docker compose down`
