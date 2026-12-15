# Packer

## Introduction:

Packer is HashiCorp's tool for building machine images from a single, versioned
template. Instead of clicking through an OS installer, Packer boots a VM, answers
the installer automatically, provisions it, and exports a reusable artifact.

In this project Packer builds a **Debian 13 Vagrant box for libvirt**: a `qemu`
builder installs Debian unattended (via preseed), provisioners install the
Vagrant insecure SSH key and shrink the image, and the `vagrant` post-processor
packages the result as `debian13-libvirt.box`.

## How it works:

Packer's core is a thin orchestrator; the actual work is done by plugins
(builders, provisioners, post-processors) that are downloaded per template:

```
   template (HCL)                plugins                        artifact
 ┌────────────────┐   ┌────────────────────────────┐   ┌────────────────────┐
 │ packer block   │   │ builder (qemu)             │   │ post-processor     │
 │ source         │──▶│  create disk, boot ISO,    │──▶│  (vagrant)         │
 │ build          │   │  wait for SSH, run         │   │  package .box      │
 │ provisioners   │   │  provisioners, shut down   │   │                    │
 └────────────────┘   └────────────────────────────┘   └────────────────────┘
        │                          ▲
        │                          │ communicator (SSH)
        └── variables ─────────────┘
```

1. `packer init` reads the `packer` block and installs the exact plugin
   versions (`qemu`, `vagrant`) under `~/.packer.d/plugins`. This is why the
   versions are pinned in the template: the core binary stays the same while the
   plugins do the provider-specific work.
2. `packer validate` parses the HCL, resolves variables and checks the
   configuration, paths and provisioners without booting anything.
3. `packer build` runs the source. The `qemu` builder creates an empty `qcow2`
   disk, attaches the ISO, boots the VM and "types" `boot_command` over VNC. The
   preseed served by Packer's built-in HTTP server makes the installer
   unattended.
4. The builder waits for SSH (`ssh_timeout`) with the credentials from the
   source, then runs the provisioners in order: `file` uploads the key,
   `scripts/vagrant.sh` installs it, `scripts/cleanup.sh` runs as root.
5. The builder executes `shutdown_command`, and the resulting disk artifact is
   handed to the `vagrant` post-processor, which wraps it into a `.box` tarball
   with a `metadata.json` and a generated `Vagrantfile` for the `libvirt`
   provider.

Architecturally, three separations matter: **core vs plugins** (the `packer`
binary only coordinates), **builder vs post-processor** (a builder produces a
provider-specific artifact, a post-processor adapts it into a distributable
format), and **builder vs communicator** (provisioners talk to the guest over
SSH, so the same shell scripts work with any builder that exposes SSH). One
`build` block can also reference several sources, and Packer builds them in
parallel.

## Logical Breakdown:

### 1. Template (`packer-debian-box/debian.libvirt.pkr.hcl`)

- `packer` block pins `required_version` and **exact** plugin versions
  (`qemu = 1.1.8`, `vagrant = 1.1.7`). Packer has no dependency lock file, so
  `>=` would resolve to whatever is newest on the build host.
- Variables pin the ISO (`13.8.0`) and its SHA-256 checksum. `image_url` uses
  Debian's `debian-cd/13.8.0/...` endpoint; the older `cdimage/archive` path in
  this repo returned 404, so use the `debian-cd` path for this release.
- `source "qemu" "debian13"` defines the VM: KVM acceleration, `qcow2` output,
  2 vCPU / 2048 MB RAM / 5000 MB disk for the build VM (the Part 1 VMs are
  smaller), plus disk tuning (`cpu_model = "host"`,
  `disk_cache = "unsafe"`, `disk_discard` / `disk_detect_zeroes = "unmap"`,
  `disk_compression = true`) to keep the box small and fast.
- `http_directory = "http"` serves that folder over Packer's built-in HTTP
  server, reachable inside the VM as `{{ .HTTPIP }}:{{ .HTTPPort }}`.
- `boot_wait = "10s"` gives the ISO menu time to draw; `boot_command` then boots
  the netinst ISO with `auto=true priority=critical preseed/url=...`, which turns
  the installer into an unattended one.
- `ssh_username` / `ssh_password` let Packer connect after install to run
  provisioners; `shutdown_command` powers the VM off cleanly when done.

### 2. Unattended install (`packer-debian-box/http/preseed.cfg`)

The preseed answers every installer question: locale and keymap, network,
mirror, UTC timezone, the `vagrant` user (root login disabled, sudo installed,
weak password explicitly allowed), simple non-LVM partitioning on `/dev/vda`,
`standard` + `ssh-server` tasks, extra packages (`sudo curl wget
qemu-guest-agent`), and GRUB.

It also keeps the box stable and minimal: `pkgsel/install-language-support`
is off, `pkgsel/update-policy` is `none` so `unattended-upgrades` does not mutate
the box on first boot, and a `late_command` grants passwordless sudo to
`vagrant` and stops the installed system's dhcpcd from managing
`/etc/resolv.conf`. The installer reboots on its own when finished.

The `vagrant` / `vagrant` login and the vendored insecure key are the standard
public credentials of a Vagrant box, not repository secrets. The only real
secret in this project is the K3s token in `.env` (see
[`Part_1.md`](Part_1.md#secrets)).

### 3. Provisioners and packaging

- A `file` provisioner uploads the **vendored** `files/vagrant.pub` to
  `/tmp/vagrant.pub`, so provisioning needs no network access and never has to
  disable TLS verification.
- `files/99-dhcp-all.network` makes systemd-networkd DHCP any NIC, including the
  libvirt `ens6`/`ens7` names; `files/resolv.conf` is installed as a static
  `/etc/resolv.conf` pointing at the libvirt gateway, because the box ships
  neither systemd-resolved nor resolvconf and DHCP therefore never fills in the
  resolver (the guest would boot with an address but resolve no name). The build
  VM itself gets its address from ifupdown, whose dhcpcd rewrites
  `/etc/resolv.conf` and restores its own copy on exit, which would undo the
  static file after packaging; the preseed's `late_command` therefore adds
  `nohook resolv.conf` to `/etc/dhcpcd.conf` before the installed system boots.
- `scripts/vagrant.sh` (`set -eux`) installs that key as
  `~vagrant/.ssh/authorized_keys` with mode `600`, so a build fails loudly if any
  step does instead of producing a box you cannot log into.
- `scripts/cleanup.sh` runs as root and shrinks/resets the image: `apt autoremove`
  and `clean`, remove `/var/lib/apt/lists`, truncate logs, blank `/etc/machine-id`
  (so every clone gets a unique machine ID), drop the systemd random seed, clear
  `/tmp` and shell history, then `fstrim`.
- `qemu-guest-agent` is installed by the preseed and the build links its static
  unit into `multi-user.target.wants` (Debian's `[Install]` section is empty, so
  `systemctl enable` is a no-op). Debian's udev rule also starts it when the
  `org.qemu.guest_agent.0` virtio channel appears; the Packer VM has no channel,
  so the service only runs under libvirt
  (`qemu_use_agent = true` in `p1/Vagrantfile`).
- The `vagrant` post-processor sets `provider_override = "libvirt"` and writes
  `debian13-libvirt.box`, ready to be registered with Vagrant.

## Practice:

Everything lives in `packer-debian-box/`:

```bash
cd packer-debian-box
./create-box.sh
```

`create-box.sh` is the guarded entry point; it checks the required binaries
(`packer`, `vagrant`, `qemu-system-x86_64`, `qemu-img`), the `vagrant-libvirt`
plugin and every input file, then runs:

```bash
packer fmt -check -diff ./debian.libvirt.pkr.hcl  # formatting gate
packer init     ./debian.libvirt.pkr.hcl          # download pinned plugins
packer validate ./debian.libvirt.pkr.hcl          # syntax / config check
packer build    ./debian.libvirt.pkr.hcl          # build the box
vagrant box add debian13-libvirt.json             # metadata: provider + version
```

It removes a leftover `output-debian13-libvirt-box/` from an earlier failed run
(Packer refuses to reuse a non-empty output directory) and replaces an existing
box registration, so re-running it is safe.

One trap: vagrant-libvirt imports the box into libvirt's storage pool the first
time a VM uses it and keeps that copy. Replacing the Vagrant box does not touch
it, so after a rebuild the old image keeps booting until the VMs and the stale
pool volume (`debian13-libvirt_vagrant_box_image_13.8.0_box_0.img`) are gone.
`create-box.sh` warns when such a volume still exists.

Requirements: `packer`, `vagrant` with `vagrant-libvirt`, QEMU with KVM access.
The build opens a GUI window (`headless = false`); set it to `true` on a headless
host or CI. After it finishes, `vagrant box list` shows `debian13-libvirt
(libvirt, 13.8.0)`, and a Vagrantfile can use it with:

```ruby
config.vm.box         = 'debian13-libvirt'
config.vm.box_version = '13.8.0'
```

## Conclusion:

Packer turns a manual Debian install into a repeatable, versioned artifact: the
template pins the ISO, checksum and plugin versions, preseed makes the install
hands-off, and the provisioners leave a small, clean box that any Vagrantfile in
the project can consume. Rebuilding is just re-running the script; changing the
base image means bumping the ISO URL, archive URL and checksum.

## References:

- Official Packer documentation: templates, builders, provisioners, post-processors. https://developer.hashicorp.com/packer/docs

- QEMU builder reference: every option used in the `qemu` source block, including `iso_urls`, disk tuning and the communicator. https://developer.hashicorp.com/packer/integrations/hashicorp/qemu/latest/components/builder/qemu

- Vagrant post-processor reference: how artifacts become boxes, `provider_override`, `compression_level` and `vagrantfile_template`. https://developer.hashicorp.com/packer/integrations/hashicorp/vagrant/latest/components/post-processor/vagrant

- Chef Bento: real-world Packer templates for Debian (preseed, cleanup scripts, box packaging) used as a reference here. https://github.com/chef/bento/tree/main

- Debian installation guide, Appendix B: the full preseed parameter reference used to write `http/preseed.cfg`. https://www.debian.org/releases/stable/amd64/apb.en.html

- Debian example preseed file: a commented template showing the common installer answers. https://www.debian.org/releases/bookworm/example-preseed.txt

- Debian wiki preseed page: practical notes and gotchas for unattended installs. https://wiki.debian.org/DebianInstaller/Preseed
