# Inception-of-Things

A 42 project introducing Kubernetes through **K3s**, **K3d** and **GitOps with
Argo CD**, running on local VMs managed by Vagrant/libvirt. The full assignment
is in [`subject/en.subject.pdf`](subject/en.subject.pdf).

## Overview

The project is split into three mandatory parts and a bonus:

- **Part 1 — K3s and Vagrant:** two VMs (`Server` and `ServerWorker`) on a private
  network, running a K3s server and agent.
- **Part 2 — K3s and three applications:** one K3s node running three replicated
  web apps, routed by hostname through an Ingress.
- **Part 3 — K3d and Argo CD:** a K3d cluster with Argo CD watching a Git
  repository and syncing the cluster from it (GitOps).
- **Bonus — GitLab:** a local GitLab instance used as the Git source for Argo CD.

Supporting material: a custom Debian 13 libvirt box built with Packer, so the
VMs do not depend on public Vagrant boxes.

## Repository Structure

```
.
├── Docs/                  # Explanations, notes and references for each topic
├── p1/                    # Part 1 — K3s on Vagrant VMs
├── p2/                    # Part 2 — three apps exposed through Ingress
├── p3/                    # Part 3 — K3d + Argo CD (GitOps)
├── bonus/                 # Bonus — GitLab + Argo CD
├── packer-debian-box/     # Debian 13 libvirt box built with Packer
├── subject/               # 42 subject (en.subject.pdf)
├── Makefile
└── README.md
```

## Documentation

Detailed explanations live in [`Docs/`](Docs):

| Document | Content |
| --- | --- |
| [`Docs/Packer.md`](Docs/Packer.md) | Building the Debian 13 Vagrant box with Packer, preseed and cleanup |
| [`Docs/Vagrant.md`](Docs/Vagrant.md) | Vagrant, libvirt and the VM definitions used in Part 1 |
| [`Docs/K3s.md`](Docs/K3s.md) | K3s server/agent setup and cluster basics |
| [`Docs/Helm.md`](Docs/Helm.md) | Helm charts and package management for the cluster |
| [`Docs/ArgoCD.md`](Docs/ArgoCD.md) | Argo CD, GitOps and application syncing |
| [`Docs/Part_1.md`](Docs/Part_1.md) | Part 1 walkthrough |
| [`Docs/Part_2.md`](Docs/Part_2.md) | Part 2 walkthrough |
| [`Docs/Part_3.md`](Docs/Part_3.md) | Part 3 walkthrough |
| [`Docs/Bonus.md`](Docs/Bonus.md) | Bonus walkthrough |
