# Part 1 — K3s and Vagrant

## What the subject asks

- Two VMs, created by Vagrant, from the latest stable release of a distribution
  of your choice, with the bare minimum of resources (1 CPU, 512 MB or 1024 MB).
- Names: the login of a team member, followed by `S` for the server and `SW` for
  the server worker. Here: `ebennixS` and `ebennixSW`.
- A dedicated IP on a dedicated interface: `192.168.56.110` for `ebennixS` and
  `192.168.56.111` for `ebennixSW`.
- SSH on both machines with no password.
- K3s installed on both: controller mode on the server, agent mode on the worker,
  with `kubectl` available.
- The Vagrantfile must say where the box comes from (a distribution image or a
  box built yourself with Packer).

The distribution is Debian 13, built as a libvirt box by
[`packer-debian-box/`](../packer-debian-box). The subject warns that the
HashiCorp public registry is not guaranteed after 2026 and asks the Vagrantfile
to say where its box comes from; this one names its own Packer-built box.

## Topology

```
                        host (libvirt)
        ┌───────────────────────────────────────────────┐
        │ virbr1  192.168.121.0/24  management, DHCP, NAT│  ens6
        │ virbr2  192.168.56.0/24   cluster, static      │  ens7
        └───────────────────────────────────────────────┘
              │                              │
     192.168.56.110                  192.168.56.111
   ebennixS  (k3s server :6443) ⇄ ebennixSW (k3s agent)
```

`ens6` is the libvirt management NIC that Vagrant uses for SSH and that gives the
VM its default route. `ens7` is the dedicated cluster NIC, addressed statically.

## Files

| File | Role |
| --- | --- |
| [`p1/Vagrantfile`](../p1/Vagrantfile) | machines, box origin, NICs, provisioners |
| [`p1/scripts/server.sh`](../p1/scripts/server.sh) | K3s controller |
| [`p1/scripts/worker.sh`](../p1/scripts/worker.sh) | K3s agent |
| [`.env`](../.env) | sops-encrypted `K3S_TOKEN` shared by both roles |
| [`.env.template`](../.env.template) | secret setup instructions |

## Where the addresses come from

`private_network, ip:` is the declarative way to ask for the address, and that is
all the Vagrantfile does. vagrant-libvirt adds the NIC to the libvirt network,
then Vagrant's Debian guest capability writes the address into the guest itself
during `up`:

```ini
# /etc/systemd/network/50-vagrant-ens7.network
[Match]
Name=ens7
[Network]
DHCP=no
Address=192.168.56.110/24
```

`50-` sorts before the box's `99-dhcp-all.network`, so it wins for `ens7` only;
`ens6` keeps its DHCP lease. `DHCP=no` also avoids a second default route through
the cluster network. The role scripts run after this step and do not duplicate it.

## Secrets

The cluster token is a secret: anyone who has it can join a node. It lives in
`.env` at the repository root, in dotenv format, encrypted with sops + age.
`.sops.yaml` records the age recipient; the matching private key stays outside
the repository (`~/.config/sops/age/keys.txt`).

`p1/Vagrantfile` decrypts `.env` for the commands that can provision (`up`,
`provision`, `reload --provision`) and passes `K3S_TOKEN` to the role script as a
provisioner environment variable. The token is never uploaded to the guest nor
written to a tracked file. `vagrant destroy`, `ssh`, `status` and similar
commands do not need the key.

```bash
cp .env.template .env
$EDITOR .env                    # set K3S_TOKEN (openssl rand -hex 16)
make secrets-encrypt            # sops --encrypt --in-place .env
make secrets                    # later edits, re-encrypts on save
make secrets-check              # before committing
```

A plaintext `.env` is accepted locally by the Vagrantfile, but do not commit it.
[`.env.template`](../.env.template) documents the age key setup and how to use a
different recipient.

## Provisioning order

1. Vagrant's Debian guest writes `/etc/systemd/network/50-vagrant-ens7.network`
   and restarts `systemd-networkd`, so `ens7` already has its static address.
2. `scripts/server.sh` or `scripts/worker.sh` runs as root with `K3S_TOKEN` in
   its environment, and installs K3s (server or agent).

The server installs K3s with:

```
server --node-ip=192.168.56.110 --advertise-address=192.168.56.110
       --tls-san=192.168.56.110 --flannel-iface=ens7
       --write-kubeconfig-mode=644 --token=<token>
```

`--node-ip` is what makes the node register as `192.168.56.110` instead of the
management address, `--flannel-iface=ens7` keeps pod traffic on the cluster
network, and `--write-kubeconfig-mode=644` keeps `kubectl` usable as `vagrant`
(k3s's kubectl always reads `/etc/rancher/k3s/k3s.yaml`, which is mode 600).

The worker joins with `K3S_URL=https://192.168.56.110:6443`,
`K3S_TOKEN=<token>`, `--node-ip=192.168.56.111` and `--flannel-iface=ens7`.
Because `vagrant up` provisions both machines in parallel, the worker waits
(bounded to 5 minutes) for the server's API before installing.

## Verify

```bash
cd p1
vagrant up --provider libvirt
vagrant ssh ebennixS -c 'kubectl get nodes -o wide'
vagrant ssh ebennixSW -c 'systemctl is-active k3s-agent'
curl -k https://192.168.56.110:6443/ping      # from the host: pong
```

Both nodes must be `Ready`, with `INTERNAL-IP` `192.168.56.110` and
`192.168.56.111`. The first boot also has to show that the two VMs can reach each
other over the cluster network — that is the link K3s uses.

K3s installs are guarded on their systemd unit, so `vagrant provision` does not
restart a working cluster. Changing the K3s flags therefore needs
`vagrant destroy -f` (or removing the unit and re-provisioning).
