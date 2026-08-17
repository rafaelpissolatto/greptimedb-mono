# AGENTS.md

Deploys GreptimeDB on a local Kind cluster, backed by MinIO (S3), with a
Grafana + Alloy + Prometheus Operator monitoring stack. Topology is picked by
`GREPTIMEDB_MODE`: `cluster` (default; frontend/meta/datanode/flownode via
greptimedb-operator CRD, needs etcd) or `standalone` (single StatefulSet via
`charts/greptimedb-standalone`, no etcd/operator). See `README.md` for
architecture and access details.

## Commands

`Makefile` is the source of truth for every command — read it rather than
guessing flags. Two equivalent entry points exist:

- `make <target>` — granular targets (`cluster`, `minio`, `etcd`,
  `greptimedb-operator`, `greptimedb`, `grafana`, `setup-monitoring`, `test`,
  `validate-alloy`, `clean`, `logs*`, `port-*`). Prefer this when iterating on
  one component. Pass `GREPTIMEDB_MODE=standalone` to switch topology, e.g.
  `make setup GREPTIMEDB_MODE=standalone`.
- `scripts/setup.sh` / `scripts/clean.sh` — the same full sequence as
  `make setup` / `make clean`, run standalone (no `make` dependency), also
  honoring `GREPTIMEDB_MODE`. Keep both in sync if you change the deploy order
  or mode-branching logic in one.

Run `make test` (SQL round-trip via the frontend) and `make validate-alloy`
(monitoring CRDs/pods) to verify a deployment, not manual `kubectl` probing —
both also honor `GREPTIMEDB_MODE`.

## Critical constraints

- **Deploy order is load-bearing, not stylistic**: in cluster mode, MinIO and
  etcd must be `Ready` *before* the `GreptimeDBCluster` CR is applied, or the
  operator reconciles against a backend that isn't there yet. Don't reorder
  `make setup` / `scripts/setup.sh` without preserving `cluster → minio → etcd
  → greptimedb-operator → greptimedb → grafana → monitoring` (standalone mode
  drops the `etcd`/`greptimedb-operator` steps — see `GREPTIMEDB_MODE` above).
- **S3 credential bridge**: MinIO's root creds live in the `minio` Secret as
  `rootUser`/`rootPassword`; GreptimeDB's datanode expects
  `access-key-id`/`secret-access-key`. `charts/greptimedb-cluster/templates/`
  re-shapes one into the other as the `greptime-s3-credentials` Secret — don't
  wire the datanode directly to the `minio` Secret.
- **Prometheus Operator CRDs must be applied before any chart that uses
  them** (e.g. `ServiceMonitor` in `manifests/alloy/`). The `deploy-prom-operator`
  target extracts CRDs from the packaged `kube-prometheus-stack-*.tgz` and
  applies them with `--server-side` ahead of the chart install — this is why
  that target looks more involved than a plain `helm upgrade --install`.
- **Kubelet scrape target is patched, not discovered**: `manifests/kubelet/`
  creates a headless `Endpoints` object that `scripts/update-kubelet-endpoints.sh`
  must patch with the Kind nodes' internal IPs after the nodes exist. Re-run
  it (`make deploy-kubelet-service`) if node IPs change (e.g. cluster recreated).
- Namespace is `greptimedb` (`NAMESPACE` in `Makefile`); cluster name is
  `greptimedb-cluster` (`CLUSTER_NAME`). Both are overridable env vars, not
  hardcoded per-command — don't hardcode them in new scripts either.
- **The GreptimeDB Service name depends on `GREPTIMEDB_MODE`**:
  `greptimedb-frontend` in cluster mode, `greptimedb` in standalone mode
  (`fullnameOverride` in `charts/greptimedb-standalone/values.yaml`). Don't
  hardcode either name in new scripts/manifests — branch on `GREPTIMEDB_MODE`
  like `Makefile`/`scripts/*.sh` already do. Standalone mode also has no
  static `ServiceMonitor` for GreptimeDB itself
  (`manifests/alloy/20-servicemonitor-greptimedb.yaml` is cluster-only); it's
  discovered instead via the `PodMonitor` that `charts/greptimedb-standalone`
  creates (`monitoring.enabled: true`), picked up automatically by the
  existing `prometheus.operator.podmonitors` component in
  `manifests/alloy/10-alloy-instance.yaml`.
- **Alloy discovery doesn't self-heal after a host suspend/resume**: if Kind
  runs on a machine that sleeps (WSL2, laptop), the whole cluster's containers
  restart on resume. If the apiserver isn't reachable yet at that instant,
  Alloy's `prometheus.operator.servicemonitors`/`podmonitors` components can
  get stuck permanently `unhealthy` (logged as `error running crd manager`)
  and silently stop sending any samples — `remote_write` itself stays
  `healthy`, so nothing looks broken except stale data. Symptom: metric
  *names* still resolve in Grafana (old tables) but no recent values. Check
  `docker ps` uptime vs. `SELECT max(greptime_timestamp) FROM <table>` before
  assuming a config bug; fix is `kubectl delete pod -n greptimedb -l
  app.kubernetes.io/name=alloy,app.kubernetes.io/instance=self-monitor` to
  force rediscovery.
