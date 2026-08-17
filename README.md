# GreptimeDB Cluster

Deploy [GreptimeDB](https://greptime.com/) on a local [Kind](https://kind.sigs.k8s.io/)
Kubernetes cluster, with self-monitoring via Grafana Alloy. Supports two
topologies, selected with `GREPTIMEDB_MODE`:

- **`cluster`** (default) - distributed mode (frontend/meta/datanode/flownode)
  via the [GreptimeDB Operator](https://github.com/GreptimeTeam/greptimedb-operator), backed by etcd
- **`standalone`** - single-binary StatefulSet, no etcd/operator involved

## Architecture

- **GreptimeDB** - `cluster` mode: distributed cluster deployed via the
  GreptimeDB Operator; `standalone` mode: a single StatefulSet
  (`charts/greptimedb-standalone`)
- **MinIO** - S3-compatible object storage for GreptimeDB, both modes
- **Etcd** - metadata store backing the meta component (`cluster` mode only)
- **Grafana** - pre-configured with GreptimeDB as a data source
- **Alloy** - scrapes GreptimeDB, Grafana & MinIO metrics via ServiceMonitors/PodMonitors
- **Prometheus Operator** - manages ServiceMonitor/PodMonitor CRDs for declarative target discovery

## Prerequisites

- [Kind](https://kind.sigs.k8s.io/docs/user/quick-start/) v0.20+
- [Helm](https://helm.sh/docs/intro/install/) v3.12+
- [kubectl](https://kubernetes.io/docs/tasks/tools/) v1.27+
- [Docker](https://docs.docker.com/engine/install/)

## Quick Start

```bash
# Create Kind cluster and deploy everything (cluster mode, default)
make setup

# ...or standalone mode (no etcd/operator)
make setup GREPTIMEDB_MODE=standalone

# Port-forward Grafana
make port-grafana

# Port-forward GreptimeDB
make port-greptime
```

## Make Targets

| Target | Description |
|---|---|
| `setup` | Full deployment: Kind -> Metrics Server -> MinIO -> [Etcd -> GreptimeDB Operator ->] GreptimeDB -> Grafana -> Monitoring (bracketed steps skipped when `GREPTIMEDB_MODE=standalone`) |
| `clean` | Delete Kind cluster |
| `test` | SQL round-trip smoke test against GreptimeDB |
| `port-grafana` | Forward Grafana (3000) |
| `port-greptime` | Forward GreptimeDB (4000) |
| `deploy-alloy-operator` / `deploy-alloy` | Deploy Alloy Operator and Alloy instances |
| `validate-alloy` | Run alloy/monitoring validation checks |
| `logs` / `logs-alloy` / `logs-prom-operator` / `logs-greptimedb` | Tail logs from monitoring/database pods |

All targets accept `GREPTIMEDB_MODE=cluster` (default) or `GREPTIMEDB_MODE=standalone`.

## Project Structure

```
charts/greptimedb-operator/    # Wrapper chart for the GreptimeDB Operator (cluster mode)
charts/greptimedb-cluster/     # Wrapper chart for the GreptimeDBCluster CR (cluster mode)
charts/greptimedb-standalone/  # Wrapper chart for standalone GreptimeDB (standalone mode)
charts/alloy-operator/         # Wrapper chart for Grafana Alloy Operator
charts/prometheus-operator/    # Wrapper chart for kube-prometheus-stack
manifests/alloy/               # Alloy CRs and ServiceMonitors
manifests/kubelet/             # Kubelet Endpoints object for node metrics scraping
minio/                         # MinIO deployment manifests
etcd/                          # Etcd Helm values (meta store, cluster mode only)
grafana/                       # Grafana Helm values
kind/                          # Kind cluster configuration
scripts/                       # Standalone setup/clean/test scripts
metric-server/                 # Kubernetes Metrics Server manifest
```

## Grafana Access

1. Run `make port-grafana`
2. Open http://localhost:3000
3. Default credentials: `admin` / `admin`

## GreptimeDB Access

1. Run `make port-greptime`
2. SQL API: `http://localhost:4000/v1/sql?db=public`
