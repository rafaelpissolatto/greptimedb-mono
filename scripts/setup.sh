#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-greptimedb-cluster}"
NAMESPACE="${NAMESPACE:-greptimedb}"
# GREPTIMEDB_MODE: cluster (default, via operator CRD, needs etcd) or standalone (single StatefulSet, no etcd)
GREPTIMEDB_MODE="${GREPTIMEDB_MODE:-cluster}"
if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  GREPTIMEDB_SVC="greptimedb"
else
  GREPTIMEDB_SVC="greptimedb-frontend"
fi

echo "=== Creating Kind cluster: ${CLUSTER_NAME} ==="
kind create cluster --name "$CLUSTER_NAME" --config kind/kind-config.yaml

echo "=== Installing Metrics Server ==="
kubectl apply -f metric-server/components.yaml
kubectl wait --for=condition=ready pod -n kube-system -l k8s-app=metrics-server --timeout=120s
echo "  Metrics Server ready."

echo "=== Adding Helm repositories ==="
helm repo add greptime https://greptimeteam.github.io/helm-charts --force-update || true
helm repo add minio https://charts.min.io/ --force-update || true
helm repo add grafana-community https://grafana-community.github.io/helm-charts --force-update || true
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update || true
helm repo add grafana https://grafana.github.io/helm-charts --force-update || true
helm repo update

echo "=== Creating namespace: ${NAMESPACE} ==="
kubectl create namespace "$NAMESPACE" 2>/dev/null || true

echo "=== Installing MinIO (object storage for datanode) ==="
kubectl apply -n "$NAMESPACE" -f minio/manifest.yaml
kubectl wait --for=condition=ready pod -l app=minio -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=complete job/minio-create-buckets -n "$NAMESPACE" --timeout=120s
echo "  MinIO ready."

if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  echo "=== Installing GreptimeDB (standalone) ==="
  helm dependency build ./charts/greptimedb-standalone
  helm upgrade --install greptimedb ./charts/greptimedb-standalone \
    --namespace "$NAMESPACE" --create-namespace \
    --wait
  echo "  GreptimeDB (standalone) ready."
else
  echo "=== Installing Etcd (meta store) ==="
  helm upgrade --install etcd oci://registry-1.docker.io/bitnamicharts/etcd \
    --version 12.0.8 \
    --namespace "$NAMESPACE" --create-namespace \
    --values etcd/values.yaml \
    --wait
  echo "  Etcd ready."

  echo "=== Installing GreptimeDB Operator ==="
  helm dependency build ./charts/greptimedb-operator
  helm upgrade --install greptimedb-operator ./charts/greptimedb-operator \
    --namespace "$NAMESPACE" --create-namespace \
    --wait
  echo "  GreptimeDB Operator ready."

  echo "=== Installing GreptimeDB Cluster ==="
  helm dependency build ./charts/greptimedb-cluster
  helm upgrade --install greptimedb ./charts/greptimedb-cluster \
    --namespace "$NAMESPACE" --create-namespace \
    --wait
  echo "  GreptimeDB Cluster ready."
fi

echo "=== Installing Grafana ==="
helm upgrade --install grafana grafana-community/grafana \
  --namespace "$NAMESPACE" \
  --values grafana/values.yaml \
  --wait
echo "  Grafana ready."

echo "=== Installing Prometheus Operator ==="
helm dependency build ./charts/prometheus-operator
helm upgrade --install prometheus-operator ./charts/prometheus-operator \
  --namespace "$NAMESPACE" \
  --wait
echo "  Prometheus Operator ready."

echo "=== Installing Alloy Operator ==="
helm dependency build ./charts/alloy-operator
helm upgrade --install alloy-operator ./charts/alloy-operator \
  --namespace "$NAMESPACE" \
  --wait
echo "  Alloy Operator ready."

echo "=== Deploying Alloy Instances ==="
kubectl apply -f manifests/alloy/00-namespace.yaml -f manifests/alloy/05-serviceaccount.yaml \
  -f manifests/alloy/30-servicemonitor-grafana.yaml -f manifests/alloy/35-servicemonitor-minio.yaml
sed "s/greptimedb-frontend\.greptimedb\.svc/${GREPTIMEDB_SVC}.greptimedb.svc/" manifests/alloy/10-alloy-instance.yaml | kubectl apply -f -
if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  # Standalone's PodMonitor (from charts/greptimedb-standalone) is auto-discovered instead.
  kubectl delete -f manifests/alloy/20-servicemonitor-greptimedb.yaml --ignore-not-found
else
  kubectl apply -f manifests/alloy/20-servicemonitor-greptimedb.yaml
fi
kubectl wait --for=condition=ready pod -l app=alloy -n "$NAMESPACE" --timeout=300s
echo "  Alloy instances ready."

echo "=== Deploying kubelet Service ==="
kubectl apply -f manifests/kubelet/
./scripts/update-kubelet-endpoints.sh

echo "=== Waiting for all core pods ==="
if [ "$GREPTIMEDB_MODE" = "standalone" ]; then
  kubectl wait --for=condition=ready pod \
    -l app.kubernetes.io/name=greptimedb-standalone \
    -n "$NAMESPACE" --timeout=300s
else
  kubectl wait --for=condition=ready pod \
    -l app.kubernetes.io/name=greptimedb \
    -n "$NAMESPACE" --timeout=300s
fi

echo ""
echo "╔════════════════════════════════════════════════════════════╗"
echo "║            Setup complete! (GREPTIMEDB_MODE=$GREPTIMEDB_MODE)"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""
echo "Port forwarding:"
echo "  Grafana:    kubectl port-forward -n $NAMESPACE svc/grafana 3000:80"
echo "  GreptimeDB: kubectl port-forward -n $NAMESPACE svc/$GREPTIMEDB_SVC 4000:4000"
echo ""
echo "Access:"
echo "  Grafana URL:    http://localhost:3000 (admin/admin)"
echo "  GreptimeDB SQL: http://localhost:4000/v1/sql?db=public"
echo ""
echo "Verification:"
echo "  make validate-alloy    # Run validation tests"
echo "  make test              # Run smoke tests"
echo ""
echo "Monitoring:"
echo "  make logs-alloy        # View Alloy logs"
echo "  make logs-prom-operator # View Prometheus Operator logs"
echo ""
echo "Cleanup:"
echo "  make clean             # Delete the Kind cluster"
