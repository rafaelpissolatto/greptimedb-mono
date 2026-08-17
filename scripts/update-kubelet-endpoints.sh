#!/usr/bin/env bash
# Auto-detect Kind node internal IPs and patch the kubelet Endpoints
# in kube-system so the kubelet ServiceMonitor discovers all nodes.
set -euo pipefail

NODE_IPS=$(kubectl get nodes -o jsonpath='{.items[*].status.addresses[?(@.type=="InternalIP")].address}')

IPS=""
for ip in $NODE_IPS; do
  IPS+="{\"ip\":\"$ip\"},"
done
IPS="${IPS%,}"

kubectl patch endpoints kubelet -n kube-system --type=merge \
  -p "{\"subsets\":[{\"addresses\":[$IPS],\"ports\":[{\"name\":\"https-metrics\",\"port\":10250}]}]}" 2>/dev/null || \
  echo "Endpoints 'kubelet' not found in kube-system. Run 'make deploy-kubelet-service' first."

echo "Kubelet endpoints updated: $NODE_IPS"
