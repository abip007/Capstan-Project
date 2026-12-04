#!/usr/bin/env bash
# End-to-end check of the running app THROUGH THE FRONTEND (nginx -> Django).
# Works the same against Docker Compose and Kubernetes.
#
#   TEACHER_PASSWORD=... scripts/smoke-test.sh [BASE_URL] [STUDENT_ID]
#
#   BASE_URL     default http://localhost:3000   (Compose)
#                e.g.   http://localhost:8080    (kubectl port-forward svc/frontend 8080:80)
#                       http://<node-ip>:30080   (NodePort)
#   TEACHER_USERNAME default "teacher"; TEACHER_PASSWORD is required.
#
# Tokens and passwords are never printed.
set -euo pipefail

BASE_URL="${1:-http://localhost:3000}"
STUDENT_ID="${2:-STU001}"
TEACHER_USERNAME="${TEACHER_USERNAME:-teacher}"
: "${TEACHER_PASSWORD:?export TEACHER_PASSWORD (the teacher account password)}"
CSV="${CSV:-$(dirname "$0")/../backend/sample_results.csv}"

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
field() { sed -n "s/.*\"$1\": *\"\{0,1\}\([^\",}]*\).*/\1/p"; }

echo "== Smoke test against $BASE_URL ($(date -u +%Y-%m-%dT%H:%M:%SZ))"

echo "-- 1. Frontend (nginx) is serving"
curl -fsS "$BASE_URL/healthz" >/dev/null && pass "GET /healthz" || fail "GET /healthz"
curl -fsS "$BASE_URL/" | grep -q '<div id="root">' && pass "GET / returns the React app" || fail "GET /"

echo "-- 2. Backend health through the frontend proxy (checks PostgreSQL + Redis)"
health=$(curl -sS "$BASE_URL/api/health/")
echo "     $health"
[[ "$health" == *'"status":"ok"'* ]] && pass "database ok, redis ok" || fail "health is not ok"

echo "-- 3. Teacher login"
login=$(curl -sS -X POST "$BASE_URL/api/auth/login/" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$TEACHER_USERNAME\",\"password\":\"$TEACHER_PASSWORD\"}")
token=$(printf '%s' "$login" | field token)
[[ -n "$token" ]] && pass "token received (${#token} chars, value redacted)" || fail "login failed: $login"

echo "-- 4. Upload sample CSV ($(basename "$CSV"))"
upload=$(curl -sS -H "Authorization: Token $token" -F "file=@$CSV" "$BASE_URL/api/results/upload/")
echo "     $upload"
[[ "$upload" == *'"errors":[]'* ]] && pass "upload accepted" || fail "upload failed"

echo "-- 5. Look up $STUDENT_ID twice"
first=$(curl -sS "$BASE_URL/api/results/$STUDENT_ID/")
second=$(curl -sS "$BASE_URL/api/results/$STUDENT_ID/")
echo "     1st: source=$(printf '%s' "$first" | field source)  name=$(printf '%s' "$first" | field student_name)  total=$(printf '%s' "$first" | field total_marks)"
echo "     2nd: source=$(printf '%s' "$second" | field source)"
[[ "$first" == *'"source":"database"'* ]] && pass "1st lookup served from database" \
  || fail "1st lookup was not from the database (already cached? the upload should clear it)"
[[ "$second" == *'"source":"cache"'* ]] && pass "2nd lookup served from Redis cache" || fail "2nd lookup not cached"

echo "-- 6. Unknown student returns 404"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE_URL/api/results/NOPE999/")
[[ "$code" == 404 ]] && pass "GET /api/results/NOPE999/ -> 404" || fail "expected 404, got $code"

echo "== All checks passed"
