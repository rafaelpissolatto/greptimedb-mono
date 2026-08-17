# Alloy Operator

Helm chart wrapper for Grafana Alloy Operator.

## Overview

This chart installs:
- **Alloy Operator** controller for managing Alloy instances
- **CRDs** for the `Alloy` resource type

The operator automatically reconciles `kind: Alloy` resources and manages StatefulSets/Deployments for running Alloy instances.

## Installation

### Prerequisites

```bash
# Add Helm repository
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update
```

### Basic Installation

```bash
helm upgrade --install alloy-operator ./charts/alloy-operator \
  --namespace monitoring --create-namespace \
  --wait
```

## Verification

### Check Operator

```bash
# Verify operator is running
kubectl get deploy -n monitoring -l app.kubernetes.io/name=alloy-operator

# View operator logs
kubectl logs -n monitoring -l app.kubernetes.io/name=alloy-operator -f
```

### Check for Alloy CRD

```bash
# List all Alloy CRDs
kubectl get alloys -A

# Describe a specific Alloy
kubectl describe alloy self-monitor -n monitoring
```

## Usage

Once installed, you can create Alloy instances:

### Alloy Instance Example

```yaml
apiVersion: grafana.com/v1alpha1
kind: Alloy
metadata:
  name: self-monitor
  namespace: monitoring
spec:
  replicas: 3
  image:
    repository: grafana/alloy
    tag: v1.17.0
  
  config: |
    // Your Alloy configuration here
    prometheus.scrape "default" {
      targets    = discovery.relabel.default.output
      scrape_interval = "30s"
      forward_to = [prometheus.remote_write.default.receiver]
    }
    
    prometheus.remote_write "default" {
      endpoint {
        url = "http://mimir-monolithic.monitoring.svc.cluster.local:8080/api/prom/push"
      }
    }
```

## Configuration

See `values.yaml` for all available options. Key settings:

- `alloyOperator.enabled` - Enable/disable chart
- `alloyOperator.replicas` - Operator replicas
- `alloyOperator.resources` - Resource requests/limits
- `alloyOperator.image` - Operator image

## References

- [Grafana Alloy Documentation](https://grafana.com/docs/alloy/latest/)
- [Alloy Configuration Reference](https://grafana.com/docs/alloy/latest/reference/config/)
- [Alloy Operator GitHub](https://github.com/grafana/alloy)
