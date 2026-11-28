# Vagrant

## Introduction:

Vagrant is a CLI for creating and managing reproducible virtual machines from a
single declarative `Vagrantfile`. It separates the machine definition (box,
CPU/RAM, network, provisioners) from the provider that actually runs it
(VirtualBox, libvirt, VMware, ...).

In this project Vagrant runs the **Part 1** lab: two Debian 13 VMs on libvirt,
using the custom box built in [`packer-debian-box/`](../packer-debian-box).
Those VMs are the K3s server and agent used by the later parts.

## How it works:

Vagrant is a thin core around provider plugins. The `Vagrantfile` describes
*what* the machine should be; the provider decides *how* to build it:

```
        Vagrantfile (Ruby DSL)
                 │  vagrant up
                 ▼
      ┌─────────────────────┐   provider plugin   ┌──────────────────┐
      │ Vagrant core        │ ──────────────────▶ │ libvirt API      │
      │  boxes, lifecycle,  │                     │  (QEMU/KVM)      │
      │  provisioning       │ ◀────────────────── │  domain + disk   │
      └─────────────────────┘   SSH communicator  └──────────────────┘
```

1. Vagrant evaluates the `Vagrantfile` (a Ruby DSL) and turns each
   `config.vm.define` block into a machine, merging global settings with
   per-machine ones.
2. `vagrant up` resolves the box: name + version + provider must match an
   installed box in `~/.vagrant.d/boxes`. If it is missing, Vagrant downloads it
   from a registry; here it is registered locally by
   [`create-box.sh`](../packer-debian-box/create-box.sh).
3. The provider plugin (`vagrant-libvirt`) imports the box's `qcow2` image as
   the domain disk, applies `cpus`/`memory`, and creates the private network with
   the requested IP.
4. The VM boots; Vagrant waits for SSH, then runs the provisioners in order.
   State (machine IDs, keys, box metadata) is kept in `.vagrant/`, which is why
   later commands can find the machines again.
5. `vagrant status`, `ssh`, `halt`, `destroy` act on that state; they never
   re-read the box, only the `Vagrantfile` and `.vagrant/`.

Architecturally, the important points are **provider abstraction** (the core
knows nothing about hypervisors; `config.vm.provider` hands that to a plugin),
**provider-specific boxes** (a `.box` is a tarball of `metadata.json` + disk +
`Vagrantfile`, exactly what the Packer post-processor produces — see
[`Packer.md`](Packer.md)), and **independent machines** (each `define` block has
its own lifecycle and state directory, so one VM can be rebuilt without touching
the other).

## Logical Breakdown:

### 1. Box and provider (`p1/Vagrantfile`)

- `config.vm.box` and `config.vm.box_version` pin the custom
  `debian13-official` box to `13.8.0`; `box_check_update = false` stops Vagrant
  from looking for a newer box online. The box is built and registered by
  [`Docs/Packer.md`](Packer.md), so the VM contents are reproducible.
- The box only exists for **libvirt**, so start with
  `vagrant up --provider libvirt` (Vagrant's default provider is VirtualBox).
- `config.vm.provider 'libvirt'` exposes libvirt-specific settings: `cpus = 2`
  and `memory = 2048` per machine. The provider is the `vagrant-libvirt` plugin,
  which translates these into a libvirt domain.

### 2. Multi-machine topology and network

- `config.vm.define 'Server'` creates a machine named `Server` with hostname
  `ebennixServer` and private IP `192.168.56.110`.
- `config.vm.define 'ServerWorker'` creates `ServerWorker` with hostname
  `ebennixServerWorker` and private IP `192.168.56.111`.
- `private_network` attaches both VMs to a libvirt-managed private network: the
  host can reach each VM at its static IP, and the two VMs can reach each other.
  Static IPs matter: the K3s server advertises `https://192.168.56.110:6443`, and
  the agent uses that same address to join.
- Both machines get their own provider block, so each VM is sized independently.

### 3. Provisioning

- Each machine runs an inline shell provisioner: `apt-get update` followed by
  `apt-get -y upgrade`, executed as `vagrant`, which has passwordless sudo from
  the preseed.
- The per-role scripts `p1/scripts/server.sh` and `p1/scripts/worker.sh` are
  already wired in the file but commented out. They are where the K3s server
  install and the agent join belong.
- Provisioners run on the first `vagrant up`; `vagrant provision` re-runs them on
  a running machine, and `vagrant up --provision` forces them again.

## Practice:

```bash
cd p1
vagrant box list                  # expect debian13-official (13.8.0)
vagrant status                    # Server + ServerWorker, not created
vagrant up --provider libvirt     # create and provision both VMs
vagrant ssh Server
vagrant ssh ServerWorker
vagrant provision Server          # re-run provisioning after editing a script
vagrant halt                      # graceful shutdown
vagrant destroy -f                # delete both VMs and their disks
```

Requirements: `vagrant` with the `vagrant-libvirt` plugin, a running libvirt
daemon with QEMU/KVM, your user in the `libvirt` group, and the box registered
(`packer-debian-box/create-box.sh`).

Common gotchas: the wrong provider (the box is libvirt-only); a box version
mismatch after rebuilding (`vagrant destroy -f` then `vagrant up`); and a private
IP range that collides with an existing libvirt network.

## Conclusion:

The `Vagrantfile` is the single source of truth for Part 1: a pinned box, fixed
addresses, per-machine resources, and one provisioning entry point per role.
Rebuilding the whole lab is `vagrant destroy -f && vagrant up --provider libvirt`.

## Refrances:

- Official Vagrant documentation: boxes, providers, networking, provisioners and the CLI. https://developer.hashicorp.com/vagrant/docs

- Vagrantfile configuration reference: every `config.vm.*` option used here. https://developer.hashicorp.com/vagrant/docs/vagrantfile

- Multi-machine environments: how `config.vm.define` and per-machine provider blocks work. https://developer.hashicorp.com/vagrant/docs/multi-machine

- Shell provisioner: `inline`, `path`, and when provisioning runs. https://developer.hashicorp.com/vagrant/docs/provisioning/shell

- Private networks: host-only networking and static IP configuration. https://developer.hashicorp.com/vagrant/docs/networking/private_network

- libvirt provider documentation: provider-specific options such as `cpus` and `memory`. https://developer.hashicorp.com/vagrant/docs/providers/libvirt

- vagrant-libvirt plugin source and issue tracker: installation and troubleshooting. https://github.com/vagrant-libvirt/vagrant-libvirt
