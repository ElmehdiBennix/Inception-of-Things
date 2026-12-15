# K3s

## Introduction

K3s is a lightweight Kubernetes distribution packaged as a single binary. It
keeps the Kubernetes API and control plane but replaces or trims the heavy parts:
SQLite instead of etcd by default, an embedded containerd, flannel for pod
networking, and bundled Traefik / ServiceLB / local-path-provisioner add-ons.
That makes it a good fit for the small VMs used in this project.

Part 1 runs two roles:

- `ebennixS` — K3s **server** (control plane), reachable at
  `https://192.168.56.110:6443`.
- `ebennixSW` — K3s **agent** (worker), joined to that server.

## How it works

The server generates the cluster state and a join token. An agent only needs the
server URL and that token:

```
ebennixS :6443  ──join──▶  ebennixSW
   server                     agent
   /var/lib/rancher/k3s       k3s-agent.service
```

- The install script (`https://get.k3s.io`) writes a systemd unit and starts it.
  The project guards the install on `/etc/systemd/system/k3s.service` and
  `/etc/systemd/system/k3s-agent.service`, so re-provisioning does not restart a
  working cluster.
- The token comes from the sops-encrypted `.env` (see
  [`Part_1.md`](Part_1.md)); Vagrant passes it to the role script as
  `K3S_TOKEN`. The server stores its copy under `/var/lib/rancher/k3s/server/`.
- `--node-ip` pins the node's advertised address to the cluster NIC, and
  `--flannel-iface=ens7` keeps pod traffic on the same network. Without them K3s
  would pick the management NIC and the two VMs would talk over the wrong link.
- `--write-kubeconfig-mode=644` makes `/etc/rancher/k3s/k3s.yaml` readable by the
  `vagrant` user, because K3s's `kubectl` always loads that path. Without it
  `kubectl` fails with "permission denied" unless run through `sudo k3s kubectl`.

## Logical Breakdown

### 1. Server flags

```
server
  --node-ip=192.168.56.110
  --advertise-address=192.168.56.110
  --tls-san=192.168.56.110
  --flannel-iface=ens7
  --write-kubeconfig-mode=644
  --token=<token>
```

`--tls-san` adds the cluster IP to the API certificate, so clients that connect
to `https://192.168.56.110:6443` do not fail certificate validation.

### 2. Agent join

```
K3S_URL=https://192.168.56.110:6443
K3S_TOKEN=<token>
agent --node-ip=192.168.56.111 --flannel-iface=ens7
```

`vagrant up` provisions both machines in parallel, so `worker.sh` first waits
(bounded to five minutes) for `https://192.168.56.110:6443/ping`.

### 3. Cluster checks

```bash
kubectl get nodes -o wide
kubectl get pods -A
kubectl cluster-info
systemctl status k3s          # server
systemctl status k3s-agent    # worker
journalctl -u k3s -n 50       # server logs
```

Both nodes should be `Ready`, with `INTERNAL-IP` `192.168.56.110` and
`192.168.56.111`.

## Practice

```bash
cd p1
vagrant up --provider libvirt
vagrant ssh ebennixS -c 'kubectl get nodes -o wide'
vagrant ssh ebennixSW -c 'systemctl is-active k3s-agent'
```

From the host, the API answers:

```bash
curl -k https://192.168.56.110:6443/ping   # pong
```

## Conclusion

K3s gives a real Kubernetes API with a fraction of the footprint: one server
binary, one agent binary, and a shared token. Pinning the node IP, the API
certificate SAN and the flannel interface to the dedicated cluster network is
what keeps the two VMs talking over `ens7` rather than the libvirt management
NIC.

## References

- K3s documentation: architecture, server/agent modes, configuration options.
  https://docs.k3s.io/
- K3s configuration file and CLI flags: `--node-ip`, `--advertise-address`,
  `--tls-san`, `--flannel-iface`, `--write-kubeconfig-mode`.
  https://docs.k3s.io/cli/server
- K3s agent configuration and `K3S_URL` / `K3S_TOKEN`.
  https://docs.k3s.io/cli/agent
- Kubernetes documentation: nodes, kubeconfig and kubectl.
  https://kubernetes.io/docs/concepts/architecture/nodes/
- Flannel: the pod network used by K3s by default.
  https://github.com/flannel-io/flannel
