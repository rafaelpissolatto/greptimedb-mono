# Prometheus Operator

Helm chart wrapper for the official `kube-prometheus-stack` chart.

## Overview

This chart installs:
- **Prometheus Operator** controller for managing monitoring resources
- **All 10 CRDs** required for declarative monitoring setup:
  - `ServiceMonitor` - discover and scrape Prometheus targets
  - `PrometheusRule` - alerting and recording rules
  - `AlertmanagerConfig` - AlertManager configuration
  - And others...

## What's NOT Installed

This chart intentionally disables:
- Prometheus instance (we don't need a standalone Prometheus)
- Alertmanager instance (we use Mimir's AlertManager)
- Node exporter
- kube-state-metrics
- CoreDNS metrics scraper
- kubelet metrics scraper

## Installation

### Prerequisites

```bash
# Add Helm repository
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
```

### Basic Installation

```bash
helm upgrade --install prometheus-operator ./charts/prometheus-operator \
  --namespace monitoring --create-namespace \
  --wait
```

## Verification

### Check CRDs

```bash
# List all installed CRDs
kubectl api-resources | grep monitoring.coreos.com

# Expected output:
# servicemonitors                   monitoring.coreos.com/v1    true    ServiceMonitor
# prometheusrules                   monitoring.coreos.com/v1    true    PrometheusRule
# ...etc
```

### Check Operator

```bash
# Verify operator is running
kubectl get deploy -n monitoring -l app.kubernetes.io/name=prometheus-operator

# View operator logs
kubectl logs -n monitoring -l app.kubernetes.io/name=prometheus-operator -f
```

## Usage

Once installed, you can create monitoring resources:

### ServiceMonitor Example

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: my-app
  namespace: monitoring
spec:
  selector:
    matchLabels:
      app: my-app
  endpoints:
  - port: metrics
    interval: 30s
```

## Configuration

See `values.yaml` for all available options. Key settings:

- `kubePrometheusStack.enabled` - Enable/disable chart
- `kubePrometheusStack.prometheusOperator.enabled` - Enable/disable operator
- `kubePrometheusStack.prometheusOperator.resources` - Resource requests/limits
- `kubePrometheusStack.crds.enabled` - Enable/disable CRD installation

## References

- [Prometheus Operator Documentation](https://prometheus-operator.dev/)
- [ServiceMonitor CRD Reference](https://prometheus-operator.dev/docs/operator/api/#servicemonitor)
- [kube-prometheus-stack Helm Chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack)
