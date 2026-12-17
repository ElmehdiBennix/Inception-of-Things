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

- `config.vm.box` and `config.vm.box_version` pin the custom `debian13-libvirt`
  box to `13.8.0.20261217.1`; `box_check_update = false` stops Vagrant from
  looking for a newer box online. The box is not downloaded from a registry: it
  is built with Packer from [`packer-debian-box/`](../packer-debian-box) and
  registered by `make packer-box`, which is the "box you build yourself" option
  the assignment allows (the Vagrantfile header names that origin).
- The box only exists for **libvirt**, so start with
  `vagrant up --provider libvirt` (Vagrant's default provider is VirtualBox).
- `config.vm.provider 'libvirt'` exposes libvirt-specific settings: `cpus = 1`
  and `memory = 1024` per machine, the minimum the subject advises. The provider
  is the `vagrant-libvirt` plugin, which translates these into a libvirt domain.
- `qemu_use_agent = true` lets Vagrant ask the `qemu-guest-agent` for the guest
  addresses instead of deriving them from DHCP leases.

### 2. Multi-machine topology and network

- `config.vm.define 'ebennixS'` creates a machine named `ebennixS` with hostname
  `ebennixS` and cluster IP `192.168.56.110`.
- `config.vm.define 'ebennixSW'` creates `ebennixSW` with hostname `ebennixSW`
  and cluster IP `192.168.56.111`. The subject wants the login followed by `S`
  for the server and `SW` for the server worker.
- `private_network` attaches both VMs to a libvirt-managed private network
  (`p10`, bridge `virbr2`, 192.168.56.0/24): the host can reach each VM at its
  static IP, and the two VMs can reach each other. Static IPs matter: the K3s
  server advertises `https://192.168.56.110:6443`, and the agent uses that same
  address to join.
- vagrant-libvirt attaches `private_network, ip:` to the libvirt network, and
  Vagrant's Debian guest capability writes the address into the guest as
  `/etc/systemd/network/50-vagrant-ens7.network` (`DHCP=no` + `Address=`), which
  outranks the box's `99-dhcp-all.network`. The management NIC `ens6` keeps
  DHCP, so there is a single default route and `ens7` is purely the cluster link.
- Both machines get their own provider block, so each VM is sized independently.

### 3. Provisioning

- The default `/vagrant` synced folder is disabled: vagrant-libvirt defaults to
  NFS, which needs an NFS export on the host (the box ships `nfs-common` and
  `rsync`, but p1 does not use `/vagrant`). Use `type: '9p'` instead if a shared
  folder is ever needed.
- The box uses `systemd-resolved` for DNS: `systemd-networkd` passes the
  DHCP-supplied resolver to it, and `/etc/resolv.conf` points at the resolved
  stub. Nothing is hard-coded to libvirt's gateway, so the guest can resolve
  names and download K3s on first boot; the Vagrantfile does not repeat that
  setup.
- Secrets live in the sops-encrypted `.env` at the repository root. When a
  command can provision (`up`, `provision`, `reload --provision`), the
  `Vagrantfile` decrypts it with `sops`, reads `K3S_TOKEN`, and passes it to the
  role script as a provisioner environment variable. The token is not uploaded
  to the guest or written to a tracked file. See `.env.template` and
  [`Part_1.md`](Part_1.md) for the workflow.
- The role script does the real work: `server.sh` installs K3s in `server` mode,
  `worker.sh` does the same in `agent` mode after waiting for
  `https://192.168.56.110:6443`. See [`Part_1.md`](Part_1.md) for the exact flags.
- Shell provisioners run as root (Vagrant's `privileged` default is true); the
  `vagrant` user has passwordless sudo from the preseed for interactive use.
- Provisioners run on the first `vagrant up`; `vagrant provision` re-runs them on
  a running machine, and `vagrant up --provision` forces them again. The K3s
  installs are guarded on their systemd unit, so re-provisioning does not
  restart a working cluster; changing the K3s flags needs `vagrant destroy -f`.

## Practice:

```bash
# from the repository root
make secrets                      # edit the encrypted .env (see .env.template
                                  # if you need your own age key)
make packer-box                   # build + register the box (once)
make up                           # create and provision both VMs

cd p1
vagrant box list                  # expect debian13-libvirt (libvirt, 13.8.0.20261217.1)
vagrant status                    # ebennixS + ebennixSW, running
vagrant ssh ebennixS              # kubectl get nodes
vagrant ssh ebennixSW             # systemctl is-active k3s-agent
vagrant provision                 # re-run provisioning (does not restart K3s)
vagrant halt                      # graceful shutdown
vagrant destroy -f                # delete both VMs and their disks
```

The same commands exist at the repository root: `make up`,
`make ssh VM=ebennixSW`, `make provision`, `make destroy`.

Requirements: `vagrant` with the `vagrant-libvirt` plugin, a running libvirt
daemon with QEMU/KVM, your user allowed to talk to libvirt (member of the
`libvirt` group or authorised through polkit), the box built and registered
(`make packer-box`), and `sops` + `age` with the key needed to decrypt `.env`.
Without that key, replace the recipient in `.sops.yaml` with your own and
re-encrypt a fresh `.env` (see `.env.template`).

Common gotchas: the wrong provider (the box is libvirt-only); a box version
mismatch after rebuilding (`vagrant destroy -f` then `vagrant up`); and a private
IP range that collides with an existing libvirt network.

If ufw is enabled, guests cannot reach libvirt's dnsmasq (DHCP, DNS) or the
internet until its bridge traffic is allowed. ufw's default `DROP` input policy
silently swallows UDP 67/68 and broadcasts, so the VM boots with no address and
`vagrant ssh` fails with "not yet ready for SSH". Run `sudo scripts/libvirt-ufw.sh`
(or `make host-ufw`) once per host; it adds `virbr+`/`vnet+` rules to
`/etc/ufw/before.rules` and reloads ufw.

## Conclusion:

The `Vagrantfile` is the single source of truth for Part 1: a pinned box, fixed
addresses, per-machine resources, the sops-backed secret, and one provisioning
entry point per role. Rebuilding the whole lab is
`vagrant destroy -f && vagrant up --provider libvirt`.

## References:

- Official Vagrant documentation: boxes, providers, networking, provisioners and the CLI. https://developer.hashicorp.com/vagrant/docs

- Vagrantfile configuration reference: every `config.vm.*` option used here. https://developer.hashicorp.com/vagrant/docs/vagrantfile

- Multi-machine environments: how `config.vm.define` and per-machine provider blocks work. https://developer.hashicorp.com/vagrant/docs/multi-machine

- Shell provisioner: `inline`, `path`, and when provisioning runs. https://developer.hashicorp.com/vagrant/docs/provisioning/shell

- Private networks: host-only networking and static IP configuration. https://developer.hashicorp.com/vagrant/docs/networking/private_network

- libvirt provider documentation: provider-specific options such as `cpus` and `memory`. https://developer.hashicorp.com/vagrant/docs/providers/libvirt

- vagrant-libvirt plugin source and issue tracker: installation and troubleshooting. https://github.com/vagrant-libvirt/vagrant-libvirt
