CLUSTER_NAME ?= greptimedb-cluster
NAMESPACE   ?= greptimedb

# GREPTIMEDB_MODE selects the deployment topology:
#   cluster    - distributed mode via greptimedb-operator CRD (frontend/meta/datanode/flownode), needs etcd
#   standalone - single-binary StatefulSet (charts/greptimedb-standalone), no etcd/operator needed
GREPTIMEDB_MODE ?= cluster

ifeq ($(GREPTIMEDB_MODE),standalone)
GREPTIMEDB_SVC := greptimedb
else
GREPTIMEDB_SVC := greptimedb-frontend
endif

.PHONY: cluster minio minio-manifest minio-helm etcd greptimedb-operator greptimedb grafana setup clean test validate-alloy \
        logs logs-alloy logs-prom-operator logs-greptimedb port-grafana port-greptime all \
        deploy-prom-operator deploy-alloy-operator deploy-alloy deploy-kubelet-service \
        metrics-server deploy-beyla clean-beyla

all: setup

# --- Cluster ---
cluster:
	@if kind get clusters 2>/dev/null | grep -q "^$(CLUSTER_NAME)$$"; then \
		echo "Cluster '$(CLUSTER_NAME)' already exists, skipping creation."; \
	else \
		kind create cluster --name $(CLUSTER_NAME) --config kind/kind-config.yaml; \
	fi

# --- Metrics Server ---
metrics-server:
	kubectl apply -f metric-server/components.yaml
	kubectl wait --for=condition=ready pod -n kube-system -l k8s-app=metrics-server --timeout=120s

# --- MinIO (object storage backend for datanode) ---
minio: minio-manifest

minio-manifest:
	kubectl create namespace $(NAMESPACE) 2>/dev/null || true
	kubectl apply -n $(NAMESPACE) -f minio/manifest.yaml
	kubectl wait --for=condition=ready pod -l app=minio -n $(NAMESPACE) --timeout=120s
	kubectl wait --for=condition=complete job/minio-create-buckets -n $(NAMESPACE) --timeout=120s

minio-helm:
	helm repo add minio https://charts.min.io/ --force-update || true
	helm repo update
	helm upgrade --install minio minio/minio \
		--namespace $(NAMESPACE) --create-namespace \
		--values minio/values.yaml \
		--wait

# --- Etcd (meta store, cluster mode only) ---
# Must be deployed before the GreptimeDBCluster CR is reconciled.
# Not needed in standalone mode - skipped by `setup` when GREPTIMEDB_MODE=standalone.
etcd:
	helm upgrade --install etcd oci://registry-1.docker.io/bitnamicharts/etcd \
		--version 12.0.8 \
		--namespace $(NAMESPACE) --create-namespace \
		--values etcd/values.yaml \
		--wait

# --- GreptimeDB Operator (CRD + controller for GreptimeDBCluster, cluster mode only) ---
# Not needed in standalone mode - charts/greptimedb-standalone is a plain
# StatefulSet chart with no operator/CRD involved.
greptimedb-operator:
	helm repo add greptime https://greptimeteam.github.io/helm-charts --force-update || true
	helm repo update
	helm dependency build ./charts/greptimedb-operator
	helm upgrade --install greptimedb-operator ./charts/greptimedb-operator \
		--namespace $(NAMESPACE) --create-namespace \
		--wait
	@kubectl get crd | grep -i greptime || echo "CRDs not found - check operator install"

# --- GreptimeDB (cluster: frontend/meta/datanode/flownode, or standalone: single StatefulSet) ---
# Topology picked by GREPTIMEDB_MODE (cluster|standalone, default cluster).
greptimedb:
ifeq ($(GREPTIMEDB_MODE),standalone)
	helm dependency build ./charts/greptimedb-standalone
	helm upgrade --install greptimedb ./charts/greptimedb-standalone \
		--namespace $(NAMESPACE) --create-namespace \
		--wait
else
	helm dependency build ./charts/greptimedb-cluster
	helm upgrade --install greptimedb ./charts/greptimedb-cluster \
		--namespace $(NAMESPACE) --create-namespace \
		--wait
	@kubectl wait --for=jsonpath='{.status.clusterPhase}'=Running greptimedbcluster/greptimedb \
		-n $(NAMESPACE) --timeout=600s
endif

# --- Grafana ---
grafana:
	helm repo add grafana-community https://grafana-community.github.io/helm-charts --force-update || true
	helm repo update
	helm upgrade --install grafana grafana-community/grafana \
		--namespace $(NAMESPACE) --create-namespace \
		--values grafana/values.yaml \
		--wait

# --- Prometheus Operator ---
deploy-prom-operator:
	helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update || true
	helm repo update
	helm dependency build ./charts/prometheus-operator
	# Extract and install CRDs first (required before templates using them can be applied)
	rm -rf /tmp/kube-prometheus-stack-crds
	mkdir -p /tmp/kube-prometheus-stack-crds
	tar xzf charts/prometheus-operator/charts/kube-prometheus-stack-*.tgz \
		-C /tmp/kube-prometheus-stack-crds \
		--strip-components=4 \
		--wildcards \
		'kube-prometheus-stack/charts/crds/crds/crd-*.yaml'
	kubectl apply --server-side -f /tmp/kube-prometheus-stack-crds/ 2>&1 || true
	sleep 5
	rm -rf /tmp/kube-prometheus-stack-crds
	helm upgrade --install prometheus-operator ./charts/prometheus-operator \
		--namespace $(NAMESPACE) --create-namespace \
		--wait

# --- Alloy Operator ---
deploy-alloy-operator:
	helm repo add grafana https://grafana.github.io/helm-charts --force-update || true
	helm repo update
	helm dependency build ./charts/alloy-operator
	helm upgrade --install alloy-operator ./charts/alloy-operator \
		--namespace $(NAMESPACE) --create-namespace \
		--wait

# --- Alloy Instances ---
# 10-alloy-instance.yaml remote_write target is templated to GREPTIMEDB_SVC.
# 20-servicemonitor-greptimedb.yaml only applies in cluster mode (selects the
# frontend's app.greptime.io/component label); standalone mode is instead
# auto-discovered via the PodMonitor that charts/greptimedb-standalone creates.
deploy-alloy:
	kubectl wait --for=condition=available deployment/alloy-operator -n $(NAMESPACE) --timeout=120s
	kubectl apply -f manifests/alloy/00-namespace.yaml -f manifests/alloy/05-serviceaccount.yaml \
		-f manifests/alloy/30-servicemonitor-grafana.yaml -f manifests/alloy/35-servicemonitor-minio.yaml
	sed 's/greptimedb-frontend\.greptimedb\.svc/$(GREPTIMEDB_SVC).greptimedb.svc/' manifests/alloy/10-alloy-instance.yaml | kubectl apply -f -
ifeq ($(GREPTIMEDB_MODE),standalone)
	kubectl delete -f manifests/alloy/20-servicemonitor-greptimedb.yaml --ignore-not-found
else
	kubectl apply -f manifests/alloy/20-servicemonitor-greptimedb.yaml
endif
	kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=alloy -n $(NAMESPACE) --timeout=300s

# --- Kubelet Service (for Alloy to scrape via ServiceMonitor) ---
deploy-kubelet-service:
	kubectl apply -f manifests/kubelet/
	./scripts/update-kubelet-endpoints.sh

# --- Beyla (eBPF traffic source) ---
# Not part of `setup`: Beyla runs privileged with hostPID/hostNetwork and is
# opt-in. Picked up automatically by the existing self-monitor Alloy via the
# ServiceMonitor in manifests/beyla/ - no Alloy config change needed.
deploy-beyla:
	kubectl apply -f manifests/beyla/
	kubectl rollout status ds/beyla -n $(NAMESPACE) --timeout=180s

clean-beyla:
	kubectl delete -f manifests/beyla/ --ignore-not-found

# --- Monitoring Setup ---
setup-monitoring: deploy-prom-operator deploy-alloy-operator deploy-alloy deploy-kubelet-service
	@echo "Monitoring stack deployed successfully"

# --- Full setup ---
# Deploy order matters: MinIO + etcd must be up before the GreptimeDBCluster CR reconciles.
# etcd/greptimedb-operator are skipped when GREPTIMEDB_MODE=standalone (not needed).
setup: cluster metrics-server minio $(if $(filter standalone,$(GREPTIMEDB_MODE)),,etcd greptimedb-operator) greptimedb grafana setup-monitoring
	@echo ""
	@echo "Setup complete. (GREPTIMEDB_MODE=$(GREPTIMEDB_MODE))"
	@echo "Grafana:      kubectl port-forward -n $(NAMESPACE) svc/grafana 3000:80"
	@echo "GreptimeDB:   kubectl port-forward -n $(NAMESPACE) svc/$(GREPTIMEDB_SVC) 4000:4000"

# --- Test ---
test:
	NAMESPACE=$(NAMESPACE) GREPTIMEDB_MODE=$(GREPTIMEDB_MODE) ./scripts/test-greptimedb.sh

# --- Validation ---
validate-alloy:
	GREPTIMEDB_MODE=$(GREPTIMEDB_MODE) ./scripts/test-alloy.sh

# --- Utilities ---
logs:
ifeq ($(GREPTIMEDB_MODE),standalone)
	kubectl -n $(NAMESPACE) logs -l app.kubernetes.io/name=greptimedb-standalone -f
else
	kubectl -n $(NAMESPACE) logs -l greptimedb.greptime.io/component=greptimedb-frontend -f
endif

logs-alloy:
	kubectl logs -n $(NAMESPACE) -l app=alloy -f

logs-prom-operator:
	kubectl logs -n $(NAMESPACE) -l app.kubernetes.io/name=prometheus-operator -f

logs-greptimedb:
	kubectl logs -n $(NAMESPACE) -l app.kubernetes.io/name=greptimedb -f

port-grafana:
	kubectl port-forward -n $(NAMESPACE) svc/grafana 3000:80

port-greptime:
	kubectl port-forward -n $(NAMESPACE) svc/$(GREPTIMEDB_SVC) 4000:4000

# --- Cleanup ---
clean:
	kind delete cluster --name $(CLUSTER_NAME)
