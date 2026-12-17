# Inception-of-Things

A 42 project introducing Kubernetes through **K3s**, **K3d** and **GitOps with
Argo CD**, running on local VMs managed by Vagrant/libvirt. The full assignment
is in [`subject/en.subject.pdf`](subject/en.subject.pdf).

## Status

Only **Part 1** is implemented. Parts 2, 3 and the bonus are described by the
subject but do not have code in this repository yet.

## Overview

- **Part 1 — K3s and Vagrant:** two Debian 13 VMs (`ebennixS` and `ebennixSW`) on
  a private network, running a K3s server and agent.
- **Part 2 — K3s and three applications:** one K3s node running three replicated
  web apps, routed by hostname through an Ingress (not implemented yet).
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
├── Docs/                  # Explanations for Packer, Vagrant, K3s and Part 1
├── p1/                    # Part 1 — K3s server + agent on Vagrant VMs
├── packer-debian-box/     # Debian 13 libvirt box built with Packer
├── scripts/               # Host-side helpers (ufw rules for libvirt)
├── subject/               # 42 subject (en.subject.pdf)
├── .env                   # sops-encrypted lab secrets (K3S_TOKEN)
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
- `sops` and `age`, to encrypt/decrypt `.env`.

```bash
# 1. Secrets: .env is committed encrypted. With the age key, edit the token
#    with `make secrets`; without it, replace the recipient and encrypt a new
#    .env as described in .env.template.
make secrets

# 2. Build and register the Debian 13 box (once)
make packer-box

# 3. Create the two VMs and provision K3s
make up

# 4. Check the cluster
make ssh VM=ebennixS
kubectl get nodes -o wide
```

If the host runs ufw, run `make host-ufw` once first: ufw's default input policy
silently drops the guests' DHCP/DNS traffic to libvirt's dnsmasq, so the VMs boot
without an address and `vagrant ssh` fails.

## Secrets

`.env` is stored in the repository **encrypted** with sops + age. The matching
age private key stays outside the repository (by default
`~/.config/sops/age/keys.txt`); `.sops.yaml` only contains the public recipient.
`p1/Vagrantfile` decrypts `.env` when it needs the K3s token and passes it to the
role scripts through the provisioner environment.

Use `make secrets` to edit the encrypted file, `make secrets-encrypt` to encrypt a
plaintext one, and `make secrets-check` before committing. Never commit a
plaintext `.env` or an age private key. `.env.template` documents how to use your
own age key if you cannot decrypt the committed file.

## Make targets

```bash
make help                 # list all targets
make packer-box           # build + register the Debian box
make packer-box remove    # unregister the box (does not destroy VMs)
make secrets              # edit .env (sops)
make secrets-encrypt      # encrypt a plaintext .env
make secrets-check        # ensure .env is encrypted
make up                   # vagrant up --provider libvirt
make provision            # re-run provisioning (does not restart K3s)
make ssh VM=ebennixSW     # SSH to one VM
make halt | suspend | resume
make destroy              # delete both VMs and their disks
make host-ufw             # allow libvirt DHCP/DNS through ufw (sudo)
```

## Documentation

| Document | Content |
| --- | --- |
| [`Docs/Part_1.md`](Docs/Part_1.md) | Part 1 walkthrough: topology, static IPs, secrets, K3s |
| [`Docs/Vagrant.md`](Docs/Vagrant.md) | Vagrant, libvirt and the Part 1 VM definitions |
| [`Docs/Packer.md`](Docs/Packer.md) | Building the Debian 13 Vagrant box with Packer |
| [`Docs/K3s.md`](Docs/K3s.md) | K3s server/agent setup and cluster basics |
