#!/bin/bash
# ebennixSW: K3s agent joined to ebennixS over the cluster network.
#
# Runs as root (Vagrant's shell provisioner is privileged by default).
set -euo pipefail

SERVER=192.168.56.110
IFACE=ens7
IP=192.168.56.111
TOKEN=${K3S_TOKEN:?K3S_TOKEN is not set (see .env.template)}

# --- K3s agent --------------------------------------------------------------
# The address on $IFACE comes from `private_network, ip:` in the Vagrantfile:
# Vagrant's Debian guest writes /etc/systemd/network/50-vagrant-$IFACE.network
# before this provisioner runs, but its systemd-networkd restart is
# asynchronous, so wait for the address to appear. Fail clearly if it does not.
if ! timeout 30 bash -c "until ip -o addr show $IFACE | grep -q 'inet $IP/'; do sleep 1; done"; then
  echo "error: $IP is not configured on $IFACE" >&2
  exit 1
fi

# `vagrant up` provisions both machines in parallel, so wait for the server's
# API before joining (bounded, to fail instead of hanging).
echo "waiting for https://$SERVER:6443 ..."
if ! timeout 300 bash -c "until curl -ksf https://$SERVER:6443/ping >/dev/null 2>&1; do sleep 2; done"; then
  echo "error: $SERVER:6443 did not become reachable" >&2
  exit 1
fi

# Install once: `vagrant provision` must not restart a working agent. New flags
# therefore need `vagrant destroy -f`, or `rm /etc/systemd/system/k3s-agent.service`.
if [ ! -f /etc/systemd/system/k3s-agent.service ]; then
  curl -sfL -o /tmp/k3s-install.sh https://get.k3s.io
  env K3S_URL="https://$SERVER:6443" K3S_TOKEN="$TOKEN" \
    INSTALL_K3S_EXEC="agent --node-ip=$IP --flannel-iface=$IFACE" \
    sh /tmp/k3s-install.sh
fi
