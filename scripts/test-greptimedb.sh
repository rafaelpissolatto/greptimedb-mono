#!/usr/bin/env bash
# Smoke test for the GreptimeDB cluster.
# Verifies the GreptimeDBCluster is Running, the frontend responds,
# and a table can be created/inserted/queried through the SQL API.
set -euo pipefail

NAMESPACE="${NAMESPACE:-greptimedb}"
GREPTIMEDB_MODE="${GREPTIMEDB_MODE:-cluster}"
if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  FRONTEND_SVC="greptimedb"
else
  FRONTEND_SVC="greptimedb-frontend"
fi
PORT="${PORT:-18080}"
TIMEOUT=300

echo "╔════════════════════════════════════════════════════════════╗"
echo "║        GreptimeDB Cluster Smoke Test                       ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

pass() { echo -e "${GREEN}✓${NC} $1"; }
fail() { echo -e "${RED}✗${NC} $1"; exit 1; }
warn() { echo -e "${YELLOW}⚠${NC} $1"; }

if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  echo "=== STEP 1: Verify GreptimeDB (standalone) StatefulSet is ready ==="
  kubectl wait --for=condition=ready pod -n "$NAMESPACE" \
    -l app.kubernetes.io/name=greptimedb-standalone --timeout="${TIMEOUT}s"
  pass "GreptimeDB (standalone) pod is Running"

  echo ""
  echo "=== STEP 2: Verify component workloads ==="
  ready=$(kubectl get pod -n "$NAMESPACE" -l app.kubernetes.io/name=greptimedb-standalone \
    --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l)
  if [ "$ready" -ge 1 ]; then
    pass "standalone: $ready pod(s) running"
  else
    fail "standalone: no running pods found"
  fi
else
  echo "=== STEP 1: Verify GreptimeDBCluster is Running ==="
  kubectl wait --for=jsonpath='{.status.clusterPhase}'=Running greptimedbcluster/greptimedb \
    -n "$NAMESPACE" --timeout="${TIMEOUT}s"
  pass "GreptimeDBCluster 'greptimedb' is Running"

  echo ""
  echo "=== STEP 2: Verify component workloads ==="
  for component in frontend meta datanode flownode; do
    ready=$(kubectl get pod -n "$NAMESPACE" -l app.greptime.io/component="greptimedb-${component}" \
      --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l)
    if [ "$ready" -ge 1 ]; then
      pass "${component}: $ready pod(s) running"
    else
      fail "${component}: no running pods found"
    fi
  done
fi

echo ""
echo "=== STEP 3: Verify frontend Service ==="
kubectl get svc "$FRONTEND_SVC" -n "$NAMESPACE" >/dev/null 2>&1
pass "Service '${FRONTEND_SVC}' exists"

echo ""
echo "=== STEP 4: SQL round-trip through the frontend ==="
kubectl port-forward -n "$NAMESPACE" "svc/${FRONTEND_SVC}" "${PORT}:4000" &>/dev/null &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true' EXIT
sleep 2

SQL_URL="http://localhost:${PORT}/v1/sql?db=public"

# Create table
resp=$(curl -s -X POST "${SQL_URL}" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "sql=CREATE TABLE IF NOT EXISTS smoke_test (ts TIMESTAMP TIME INDEX, host STRING PRIMARY KEY, cpu DOUBLE) ENGINE=mito")
echo "$resp" | grep -q '"error"' && { echo "$resp"; fail "CREATE TABLE failed"; }
pass "CREATE TABLE succeeded"

# Insert a row
resp=$(curl -s -X POST "${SQL_URL}" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "sql=INSERT INTO smoke_test VALUES ('$(date +%s)000000000', 'kind-worker', 0.42)")
echo "$resp" | grep -q '"error"' && { echo "$resp"; fail "INSERT failed"; }
pass "INSERT succeeded"

# Query it back
rows=$(curl -s -X POST "${SQL_URL}" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "sql=SELECT * FROM smoke_test")
echo "$rows" | grep -q '"error"' && { echo "$rows"; fail "SELECT failed"; }
echo "$rows" | grep -q "kind-worker" || fail "SELECT returned no rows"
pass "SELECT returned the inserted row"

echo ""
echo "=== STEP 5: Verify Prometheus metrics endpoint ==="
metrics_ok=0
for _ in $(seq 1 10); do
  if curl -s "http://localhost:${PORT}/metrics" | grep -q "^greptime"; then
    metrics_ok=1
    break
  fi
  sleep 1
done
if [ "$metrics_ok" -eq 1 ]; then
  pass "Frontend /metrics endpoint is serving"
else
  warn "Frontend /metrics returned no greptime metrics yet"
fi

echo ""
echo "╔════════════════════════════════════════════════════════════╗"
echo "║         GreptimeDB Smoke Test Complete!                    ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""
echo "Summary:"
if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  echo "  - GreptimeDB (standalone): ✓ Running"
else
  echo "  - GreptimeDBCluster: ✓ Running"
  echo "  - Components:        ✓ frontend/meta/datanode/flownode"
fi
echo "  - SQL round-trip:    ✓ CREATE/INSERT/SELECT"
echo ""
echo "Next steps:"
echo "  1. Query data from Grafana (http://localhost:3000, admin/admin)"
echo "  2. Check monitoring: make logs-alloy"
