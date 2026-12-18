# Inception-of-Things

A 42 project introducing Kubernetes through **K3s**, **K3d** and **GitOps with
Argo CD**, running on local VMs managed by Vagrant/libvirt. The full assignment
is in [`subject/en.subject.pdf`](subject/en.subject.pdf).

## Status

Parts **1 and 2** are implemented. Part 3 and the bonus are described by the
subject but do not have code in this repository yet.

## Overview

- **Part 1 — K3s and Vagrant:** two Debian 13 VMs (`ebennixS` and `ebennixSW`) on
  a private network, running a K3s server and agent.
- **Part 2 — K3s and three applications:** one Debian 13 VM (`ebennixS`) running
  K3s server mode, with three web apps exposed by a single Ingress: `app1.com`,
  `app2.com` (3 replicas) and app3 as the default.
- **Part 3 — K3d and Argo CD:** a K3d cluster with Argo CD watching a Git
  repository and syncing the cluster from it (not implemented yet).
- **Bonus — GitLab:** a local GitLab instance used as the Git source for Argo CD
  (not implemented yet).

Supporting material: a custom Debian 13 libvirt box built with Packer, so the
VMs do not depend on public Vagrant boxes. The box is a development image with
the standard `vagrant`/`vagrant` SSH credentials (root login disabled); do not
expose its SSH port to untrusted networks.

## Repository structure

```
.
├── Docs/                  # Explanations for Packer, Vagrant, K3s, Parts 1-2
├── p1/                    # Part 1 — K3s server + agent on Vagrant VMs
├── p2/                    # Part 2 — K3s server + three apps behind Ingress
├── packer-debian-box/     # Debian 13 libvirt box built with Packer
├── scripts/               # Host-side helpers (ufw rules for libvirt)
├── subject/               # 42 subject (en.subject.pdf)
├── .env                   # sops-encrypted lab secrets (K3S_TOKEN)
├── .env.local             # optional gitignored plaintext override (local only)
├── .env.template          # secret setup instructions
├── .sops.yaml             # age recipient used to encrypt .env
├── Makefile
└── README.md
```

## Quick start

Requirements:

- Vagrant with the `vagrant-libvirt` plugin, libvirt + QEMU/KVM, and permission
  to use the libvirt socket.
- Packer, to build the custom box.
- `sops` and `age`, to encrypt/decrypt `.env` (not needed with `.env.local`).

```bash
# 1. Secrets: the Vagrantfiles prefer a plaintext, gitignored .env.local when
#    it exists, and otherwise decrypt .env with sops. For a local run without
#    the age key:
printf 'K3S_TOKEN=%s\n' "$(openssl rand -hex 16)" > .env.local
chmod 600 .env.local
#    With the age key, edit the encrypted .env instead with `make secrets`.

# 2. Build and register the Debian 13 box (once)
make packer-box

# 3. Create the two Part 1 VMs and provision K3s
make PART=p1 up            # `make up` also defaults to p1

# 4. Check the Part 1 cluster
make PART=p1 ssh VM=ebennixS
kubectl get nodes -o wide

# 5. Part 2: one VM with K3s, three apps and an Ingress
make PART=p2 up
make PART=p2 ssh
kubectl get ingress
```

Each part is an independent Vagrant environment: select it with `PART=p1`,
`PART=p2`, `PART=p3` or `PART=bonus`. `make up` keeps defaulting to p1.

If the host runs ufw, run `make host-ufw` once first: ufw's default input policy
silently drops the guests' DHCP/DNS traffic to libvirt's dnsmasq, so the VMs boot
without an address and `vagrant ssh` fails.

## Secrets

`p1/Vagrantfile` and `p2/Vagrantfile` resolve `K3S_TOKEN` from the repository
root in this order:

1. `.env.local`, when present: a plaintext dotenv file listed in `.gitignore`,
   meant for local or mock runs without the sops key.
2. `.env`, decrypted with sops when it is sops-encrypted. The committed `.env`
   is stored **encrypted** with sops + age; the matching age private key stays
   outside the repository (by default `~/.config/sops/age/keys.txt`) and
   `.sops.yaml` only contains the public recipient.

The token is handed to the role scripts through the provisioner environment and
never uploaded to the guests. Use `make secrets` to edit the encrypted file,
`make secrets-encrypt` to encrypt a plaintext one, and `make secrets-check`
before committing. Never commit a plaintext `.env`/`.env.local` or an age private
key. `.env.template` documents both paths.

## Make targets

```bash
make help                         # list all targets
make packer-box                   # build + register the Debian box
make packer-box remove            # unregister the box (does not destroy VMs)
make secrets                      # edit .env (sops)
make secrets-encrypt              # encrypt a plaintext .env
make secrets-check                # ensure .env is encrypted
make PART=p1 up                   # create/provision the selected part (default p1)
make PART=p2 up                   # Part 2: one K3s VM + apps + Ingress
make PART=p2 provision            # re-run provisioning
make PART=p1 ssh VM=ebennixSW     # SSH to one VM
make PART=p2 status               # Vagrant status for the selected part
make PART=p2 halt | suspend | resume
make PART=p2 destroy              # delete the selected part's VMs and disks
make host-ufw                     # allow libvirt DHCP/DNS through ufw (sudo)
```

## Documentation

| Document | Content |
| --- | --- |
| [`Docs/Part_1.md`](Docs/Part_1.md) | Part 1 walkthrough: topology, static IPs, secrets, K3s |
| [`Docs/Part_2.md`](Docs/Part_2.md) | Part 2 walkthrough: one VM, three apps, Ingress, and the Kubernetes terms involved |
| [`Docs/Vagrant.md`](Docs/Vagrant.md) | Vagrant, libvirt and the Part 1 VM definitions |
| [`Docs/Packer.md`](Docs/Packer.md) | Building the Debian 13 Vagrant box with Packer |
| [`Docs/K3s.md`](Docs/K3s.md) | K3s server/agent setup and cluster basics |
