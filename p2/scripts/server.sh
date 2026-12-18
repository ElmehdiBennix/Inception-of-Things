#!/bin/bash
# ebennixS: K3s controller for Part 2 (single node).
#
# Runs as root (Vagrant's shell provisioner is privileged by default).
set -euo pipefail

IFACE=ens7
IP=192.168.56.110
TOKEN=${K3S_TOKEN:?K3S_TOKEN is not set (see .env.template)}

# --- K3s controller ---------------------------------------------------------
# The address on $IFACE comes from `private_network, ip:` in the Vagrantfile:
# Vagrant's Debian guest writes /etc/systemd/network/50-vagrant-$IFACE.network
# before this provisioner runs, but its systemd-networkd restart is
# asynchronous, so wait for the address to appear. Fail clearly if it does not.
if ! timeout 30 bash -c "until ip -o addr show $IFACE | grep -q 'inet $IP/'; do sleep 1; done"; then
  echo "error: $IP is not configured on $IFACE" >&2
  exit 1
fi

# Install once: `vagrant provision` must not restart a working server. New flags
# therefore need `vagrant destroy -f`, or `rm /etc/systemd/system/k3s.service`.
# --write-kubeconfig-mode=644 keeps `kubectl` usable as the vagrant user: k3s's
# kubectl always reads /etc/rancher/k3s/k3s.yaml, mode 600 by default.
if [ ! -f /etc/systemd/system/k3s.service ]; then
  curl -sfL -o /tmp/k3s-install.sh https://get.k3s.io
  env INSTALL_K3S_EXEC="server \
    --node-ip=$IP \
    --advertise-address=$IP \
    --tls-san=$IP \
    --flannel-iface=$IFACE \
    --write-kubeconfig-mode=644 \
    --token=$TOKEN" \
    sh /tmp/k3s-install.sh
fi

# The installer returns once the systemd unit is started, not when the API can
# serve requests. Wait for the node object before apps.sh applies manifests.
KUBECTL=/usr/local/bin/kubectl
if [ ! -x "$KUBECTL" ]; then
  KUBECTL=$(command -v kubectl || true)
fi
if [ -z "${KUBECTL:-}" ]; then
  echo "error: kubectl not found after the K3s install" >&2
  exit 1
fi
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

echo "waiting for the K3s API and node to become ready ..."
if ! timeout 300 bash -c "until $KUBECTL get nodes -o name 2>/dev/null | grep -q '^node/'; do sleep 2; done"; then
  echo "error: the K3s API did not become ready" >&2
  exit 1
fi
if ! "$KUBECTL" wait --for=condition=Ready node --all --timeout=180s; then
  echo "error: the K3s node did not become Ready" >&2
  exit 1
fi
