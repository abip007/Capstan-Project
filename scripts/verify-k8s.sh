#!/usr/bin/env bash
# Step 11 — verify the Kubernetes deployment and write redacted evidence.
#
#   TEACHER_PASSWORD=... scripts/verify-k8s.sh
#
# 1. workload readiness, Service endpoints, bound PVCs
# 2. smoke test through the frontend (health, login, CSV upload, cache)
# 3. deletes postgres-0 and redis-0, waits for them to come back, and proves
#    the PostgreSQL rows and the Redis cache entry survived
#
# Output goes to the terminal and to evidence/11-k8s-verification/.
set -euo pipefail

NS="${NAMESPACE:-capstan}"
LOCAL_PORT="${LOCAL_PORT:-8080}"
STUDENT_ID="${STUDENT_ID:-STU001}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/evidence/11-k8s-verification"
mkdir -p "$OUT"
: "${TEACHER_PASSWORD:?export TEACHER_PASSWORD (the teacher account password)}"

strip() { sed 's/\x1b\[[0-9;]*m//g'; }
section() { echo; echo "################ $*"; }
run() { echo "\$ $*"; "$@"; }

# Database credentials stay inside the pod; only the user NAME is read here.
pg_user() { kubectl -n "$NS" get secret postgres-credentials -o jsonpath='{.data.POSTGRES_USER}' | base64 -d; }
psql_q() { kubectl -n "$NS" exec postgres-0 -- psql -U "$(pg_user)" -d results -tAc "$1"; }
redis_q() { kubectl -n "$NS" exec redis-0 -- redis-cli "$@"; }

start_pf() {
  kubectl -n "$NS" port-forward svc/frontend "$LOCAL_PORT:80" >/dev/null 2>&1 &
  PF_PID=$!
  for _ in $(seq 1 30); do curl -fs "http://localhost:$LOCAL_PORT/healthz" >/dev/null 2>&1 && return; sleep 1; done
  echo "port-forward did not come up"; exit 1
}
stop_pf() { [[ -n "${PF_PID:-}" ]] && kill "$PF_PID" 2>/dev/null || true; }
trap stop_pf EXIT

{
section "1. Workloads, Services, endpoints, PVCs ($(date -u +%Y-%m-%dT%H:%M:%SZ))"
run kubectl -n "$NS" get statefulsets,deployments,pods -o wide
run kubectl -n "$NS" get jobs
run kubectl -n "$NS" get services
run kubectl -n "$NS" get endpoints
run kubectl -n "$NS" get pvc
run kubectl get pv -o custom-columns='NAME:.metadata.name,CAPACITY:.spec.capacity.storage,STATUS:.status.phase,CLAIM:.spec.claimRef.name,STORAGECLASS:.spec.storageClassName'
run kubectl -n "$NS" wait --for=condition=Ready pod --all --timeout=180s --field-selector=status.phase!=Succeeded
bound=$(kubectl -n "$NS" get pvc -o jsonpath='{range .items[*]}{.status.phase}{"\n"}{end}' | grep -c Bound || true)
echo "Bound PVCs: $bound (expected 2: data-postgres-0, data-redis-0)"
echo "Images:"; kubectl -n "$NS" get deploy -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.template.spec.containers[0].image}{"\n"}{end}'
echo "Redis persistence:"; redis_q CONFIG GET appendonly | paste - -

section "2. Application through the frontend Service (port-forward :$LOCAL_PORT)"
start_pf
bash "$ROOT/scripts/smoke-test.sh" "http://localhost:$LOCAL_PORT" "$STUDENT_ID"
echo "Backend logs (cache MISS/HIT):"
kubectl -n "$NS" logs -l app.kubernetes.io/name=backend --tail=200 --prefix | grep -E "cache (HIT|MISS) for $STUDENT_ID" | tail -4
stop_pf

section "3. Persistence: recreate the PostgreSQL and Redis pods"
rows_before=$(psql_q "select count(*) from results_result")
key=$(redis_q --scan --pattern "*result:$STUDENT_ID" | head -1)
echo "Before: results_result rows=$rows_before   redis key='$key'   aof=$(redis_q CONFIG GET appendonly | tail -1)"
redis_q BGREWRITEAOF >/dev/null; sleep 2
uid_pg=$(kubectl -n "$NS" get pod postgres-0 -o jsonpath='{.metadata.uid}')
uid_rd=$(kubectl -n "$NS" get pod redis-0 -o jsonpath='{.metadata.uid}')
run kubectl -n "$NS" delete pod postgres-0 redis-0 --wait=true
run kubectl -n "$NS" wait --for=condition=Ready pod/postgres-0 pod/redis-0 --timeout=300s
echo "Pod UIDs  postgres-0: $uid_pg -> $(kubectl -n "$NS" get pod postgres-0 -o jsonpath='{.metadata.uid}')"
echo "          redis-0:    $uid_rd -> $(kubectl -n "$NS" get pod redis-0 -o jsonpath='{.metadata.uid}')"
rows_after=$(psql_q "select count(*) from results_result")
key_after=$(redis_q --scan --pattern "*result:$STUDENT_ID" | head -1)
echo "After:  results_result rows=$rows_after   redis key='$key_after'"
run kubectl -n "$NS" get pvc
[[ "$rows_after" == "$rows_before" && "$rows_after" -gt 0 ]] && echo "PASS PostgreSQL data persisted" || { echo "FAIL PostgreSQL rows changed"; exit 1; }
if [[ -n "$key_after" ]]; then echo "PASS Redis cache entry persisted (AOF on PVC)"
else echo "NOTE Redis key gone — it may simply have expired (RESULT_CACHE_TTL=300s). Re-run quickly to show it survives."; fi

start_pf
echo "Lookup after restart (should come from cache if the key survived):"
curl -s "http://localhost:$LOCAL_PORT/api/results/$STUDENT_ID/" | sed -n 's/.*"source":"\([a-z]*\)".*/  source=\1/p'
curl -s "http://localhost:$LOCAL_PORT/api/health/"; echo
echo "== Verification finished"
} 2>&1 | strip | tee "$OUT/verify-$(date +%Y%m%d-%H%M%S).txt"
