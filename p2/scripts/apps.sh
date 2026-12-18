#!/bin/bash
# ebennixS: apply the Part 2 application and Ingress manifests.
#
# Runs as root after server.sh; the Vagrant file provisioner has uploaded
# p2/confs to /home/vagrant/p2-confs. `kubectl apply` is idempotent, so this
# also handles `vagrant provision` without recreating the cluster.
set -euo pipefail

CONFS=/home/vagrant/p2-confs
KUBECTL=/usr/local/bin/kubectl
if [ ! -x "$KUBECTL" ]; then
  KUBECTL=$(command -v kubectl || true)
fi
if [ -z "${KUBECTL:-}" ]; then
  echo "error: kubectl not found" >&2
  exit 1
fi
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

if [ ! -d "$CONFS" ]; then
  echo "error: $CONFS not found (did the Vagrant file provisioner run?)" >&2
  exit 1
fi

# server.sh normally guarantees this; keep a bounded guard for re-provisions.
if ! timeout 120 bash -c "until $KUBECTL get nodes -o name 2>/dev/null | grep -q '^node/'; do sleep 2; done"; then
  echo "error: the K3s API is not reachable" >&2
  exit 1
fi

"$KUBECTL" apply -f "$CONFS"

# Fail the provision if an image cannot be pulled or a Deployment never becomes
# ready, instead of leaving a silently broken lab.
for deployment in app1 app2 app3; do
  "$KUBECTL" rollout status "deployment/$deployment" --timeout=180s
done
