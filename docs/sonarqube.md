# SonarQube setup

The CI pipeline analyses the backend and the frontend as two SonarQube projects. Images are
built only when both Quality Gates pass.

| Project key        | Code                         | Configuration                                   | Coverage report             |
|--------------------|------------------------------|-------------------------------------------------|-----------------------------|
| `capstan-backend`  | Django (`backend/`)          | [backend/sonar-project.properties](../backend/sonar-project.properties)   | `coverage.xml` (coverage.py) |
| `capstan-frontend` | React (`frontend/src`)       | [frontend/sonar-project.properties](../frontend/sonar-project.properties) | `coverage/lcov.info` (Vitest) |

## 1. Run the server

You need a host that GitHub-hosted runners can reach on port 9000. A cloud VM with at least
2 vCPU and 4 GB RAM is enough.

```bash
cd sonarqube
sudo sysctl -w vm.max_map_count=524288      # Elasticsearch; persist it in /etc/sysctl.conf
cp .env.example .env && vi .env             # SONAR_DB_PASSWORD
docker compose up -d
curl -s localhost:9000/api/system/status    # wait for "status":"UP"
```

Open `http://<host>:9000` and log in as `admin` / `admin`. SonarQube makes you change the
password on first login.

**This project runs SonarQube on the local PC.** The `sonarqube` CI job runs on a
[self-hosted runner](https://docs.github.com/actions/hosting-your-own-runners) container
(`runner` service, Compose profile `runner`, label `capstan-sonar`) that sits on the same
Compose network, so `SONAR_HOST_URL` is `http://sonarqube:9000`. See
[NEXT-STEPS.md, step 3](NEXT-STEPS.md) for registering it. Fork pull requests are kept off
that runner by an `if:` guard in the workflow.

## 2. Projects and Quality Gates

You can do this from the UI. You can also run the script, which uses the Web API with an admin
token from *My Account → Security → Generate token*, type **User**:

```bash
SONAR_HOST_URL=http://<host>:9000 SONAR_ADMIN_TOKEN=<admin token> sonarqube/setup-projects.sh
```

The script creates:

* **capstan-backend** and **capstan-frontend** projects.
* Quality Gate **capstan-gate**, assigned to both projects. Its conditions apply to *new
  code* ("Clean as You Code"):

  | Metric                         | Fails when |
  |--------------------------------|-----------|
  | Reliability rating             | worse than A |
  | Security rating                | worse than A |
  | Maintainability rating         | worse than A |
  | Coverage on new code           | < 80 % |
  | Duplicated lines on new code   | > 3 % |
  | Security hotspots reviewed     | < 100 % |
  | New issues (recent versions add this condition) | > 0 |

* Quality Gate **capstan-strict**, which requires 100 % overall coverage. It is used only to
  demonstrate a failing gate.

## 3. Token for CI

Create a token for the pipeline under *My Account → Security*. A **Global analysis token** is
enough, or create a dedicated `ci` user with *Execute Analysis* permission. Then add these in
GitHub under **Settings → Secrets and variables → Actions → Secrets**:

| Secret           | Value |
|------------------|-------|
| `SONAR_HOST_URL` | `http://<host>:9000` |
| `SONAR_TOKEN`    | the token |

The token exists only in GitHub's encrypted secrets. It is never written to a file, and
GitHub masks it in logs.

## 4. How the gate blocks publishing

The `sonarqube` job runs `SonarSource/sonarqube-scan-action` with
`-Dsonar.qualitygate.wait=true`. The scanner waits for SonarQube to process the analysis. If
the gate is red, the scanner exits with a non-zero code and the step fails. `build-push` has
`needs: [sonarqube, ...]`, so it is skipped, and so is `update-gitops`. No image is pushed and
Git does not change.

## 5. Demonstrating a failed gate (assignment step 12)

```bash
# Make the backend gate impossible to pass
curl -u "$SONAR_ADMIN_TOKEN:" -X POST "$SONAR_HOST_URL/api/qualitygates/select" \
     -d gateName=capstan-strict -d projectKey=capstan-backend
# Trigger CI: push any backend/frontend change, or GitHub → Actions → CI → "Run workflow"
echo "# quality gate demo" >> backend/results/__init__.py
git commit -am "test: quality gate failure demo" && git push
```

Expected result:

* *Scan backend* logs `QUALITY GATE STATUS: FAILED` and the step fails.
* *Build & push images* and *Update image tags* show as **skipped**.
* Docker Hub has no new tag, `gitops/kustomization.yaml` is unchanged and Argo CD does nothing.

Restore the normal gate afterwards:

```bash
curl -u "$SONAR_ADMIN_TOKEN:" -X POST "$SONAR_HOST_URL/api/qualitygates/select" \
     -d gateName=capstan-gate -d projectKey=capstan-backend
```

The alternative is to commit code that breaks a new-code condition, for example a new
untested function, so that new-code coverage drops below 80 %.

## Pre-flight check

I validated the configuration against a local SonarQube 26.12. Both projects passed
`capstan-gate`: backend coverage was 95.6 % and frontend 99.4 %, with 0 bugs, 0
vulnerabilities and 0 code smells. With `capstan-strict` the scanner exited with code 3. The
output is in [evidence/08-sonarqube/local-sonarqube-run.txt](../evidence/08-sonarqube/local-sonarqube-run.txt).
