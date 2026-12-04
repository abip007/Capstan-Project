#!/usr/bin/env bash
# Configures SonarQube for Capstan through its Web API (same result as the
# clicks described in docs/sonarqube.md):
#   - projects capstan-backend and capstan-frontend
#   - Quality Gate "capstan-gate" assigned to both
#   - a "capstan-strict" gate used to DEMONSTRATE a failing gate (step 12)
#
#   SONAR_HOST_URL=http://<host>:9000 SONAR_ADMIN_TOKEN=<admin user token> sonarqube/setup-projects.sh
#
# The CI token itself is created in the UI (My Account > Security) and stored
# only as the GitHub secret SONAR_TOKEN.
set -euo pipefail
: "${SONAR_HOST_URL:?}" "${SONAR_ADMIN_TOKEN:?}"

api() { curl -fsS -u "$SONAR_ADMIN_TOKEN:" -X POST "$SONAR_HOST_URL/api/$1" "${@:2}"; }
apiq() { api "$@" >/dev/null 2>&1 || true; }   # ignore "already exists"

for key in capstan-backend capstan-frontend; do
  apiq projects/create --data-urlencode "project=$key" --data-urlencode "name=Capstan - ${key#capstan-}"
  echo "project $key ready"
done

# Quality gate used by the pipeline. Conditions apply to NEW code (code changed
# since the previous analysis), the SonarQube "Clean as You Code" approach.
apiq qualitygates/create --data-urlencode "name=capstan-gate"
for cond in "new_reliability_rating GT 1" "new_security_rating GT 1" "new_maintainability_rating GT 1" \
            "new_coverage LT 80" "new_duplicated_lines_density GT 3" "new_security_hotspots_reviewed LT 100"; do
  set -- $cond
  apiq qualitygates/create_condition --data-urlencode "gateName=capstan-gate" \
    --data-urlencode "metric=$1" --data-urlencode "op=$2" --data-urlencode "error=$3"
done
echo "quality gate capstan-gate ready"

# Deliberately impossible gate (overall coverage must be 100%, backend is ~97%).
# Assign it to capstan-backend to show that a red gate stops image publishing.
apiq qualitygates/create --data-urlencode "name=capstan-strict"
apiq qualitygates/create_condition --data-urlencode "gateName=capstan-strict" \
  --data-urlencode "metric=coverage" --data-urlencode "op=LT" --data-urlencode "error=100"
echo "quality gate capstan-strict ready (for the failure demo)"

for key in capstan-backend capstan-frontend; do
  api qualitygates/select --data-urlencode "gateName=capstan-gate" --data-urlencode "projectKey=$key" >/dev/null
  echo "$key -> capstan-gate"
done

cat <<EOF

Failure demo:   api/qualitygates/select gateName=capstan-strict projectKey=capstan-backend
  curl -u "\$SONAR_ADMIN_TOKEN:" -X POST "$SONAR_HOST_URL/api/qualitygates/select" -d gateName=capstan-strict -d projectKey=capstan-backend
Restore:
  curl -u "\$SONAR_ADMIN_TOKEN:" -X POST "$SONAR_HOST_URL/api/qualitygates/select" -d gateName=capstan-gate -d projectKey=capstan-backend
EOF
