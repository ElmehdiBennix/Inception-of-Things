#!/usr/bin/env bash
#
# Build the Debian 13 libvirt Vagrant box with Packer (This is a one shot build script run once).
# Usage: ./create-box.sh
#
set -euo pipefail

TEMPLATE="./debian.libvirt.pkr.hcl"

################################################################################################
## VARS

BOX_FILE="./debian13-libvirt.box"
BOX_JSON="debian13-libvirt.json"

BOX_NAME="debian13-libvirt"
BOX_VERSION="13.8.0.20261217.1"
BOX_PROVIDER="libvirt"

OUTPUT_DIR="output-debian13-libvirt-box"

################################################################################################

# Always run from this script's directory: http_directory and paths are relative.
cd "$(dirname "$(readlink -f "$0")")"

die() {
  echo "error: $*" >&2
  exit 1
}

stale_pool_images() {
  command -v virsh >/dev/null 2>&1 || return 0
  virsh -c qemu:///system vol-list default --details 2>/dev/null \
    | awk -v prefix="${BOX_NAME}_vagrant_box_image_${BOX_VERSION}_" 'index($1, prefix) == 1 { print $1 }'
}

# --- Preconditions -----------------------------------------------------------
for cmd in packer vagrant qemu-system-x86_64 qemu-img; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' not found in PATH"
done

vagrant plugin list 2>/dev/null | grep -q '^vagrant-libvirt ' \
  || die "vagrant-libvirt plugin is not installed (vagrant plugin install vagrant-libvirt)"

[[ -f "$TEMPLATE" ]]           || die "template not found: $TEMPLATE"
[[ -d ./http ]]                || die "preseed directory not found: ./http"
[[ -f ./http/preseed.cfg ]]    || die "preseed file not found: ./http/preseed.cfg"
[[ -f ./files/vagrant.pub ]]   || die "vagrant public key not found: ./files/vagrant.pub"
[[ -f ./scripts/vagrant.sh ]]  || die "provisioner script not found: ./scripts/vagrant.sh"
[[ -f ./scripts/cleanup.sh ]]  || die "provisioner script not found: ./scripts/cleanup.sh"

if [[ ! -w /dev/kvm ]]; then
  echo "warning: /dev/kvm is not writable; the build may fail or be very slow" >&2
fi

# --- Build -------------------------------------------------------------------
# Fail early on unformatted HCL instead of producing noisy diffs later.
packer fmt -check -diff "$TEMPLATE" \
  || die "HCL is not formatted; run 'packer fmt $TEMPLATE'"

packer init     "$TEMPLATE"
packer validate "$TEMPLATE"

# A failed build leaves the output directory behind, and Packer refuses to
# reuse a non-empty one. Remove only this build's directory.
rm -rf "$OUTPUT_DIR"

# vagrant-libvirt imports the box into libvirt's storage pool the first time a
# VM uses it and keeps that copy. Replacing the Vagrant box does not replace
# the imported image, so a rebuilt box of the same version is silently ignored
# by existing VMs. Refuse early rather than build and test the old image.
stale=$(stale_pool_images)
if [ -n "$stale" ]; then
  echo "warning: stale libvirt pool image(s) already exist for $BOX_NAME $BOX_VERSION:" >&2
  printf '  %s\n' $stale >&2
  echo "remove them (and the VMs cloned from them) before rebuilding:" >&2
  echo "  virsh -c qemu:///system vol-delete --pool default <name>" >&2
  if [[ "${SKIP_SMOKE_TEST:-0}" != "1" ]]; then
    die "refusing to build while stale pool image(s) exist (or set SKIP_SMOKE_TEST=1)"
  fi
fi

packer build "$TEMPLATE"

[[ -f "$BOX_FILE" ]] || die "build finished but '$BOX_FILE' was not produced"

# Keep a checksum next to the artifact for release/verification.
( cd "$(dirname "$BOX_FILE")" && sha256sum "$(basename "$BOX_FILE")" > "$(basename "$BOX_FILE").sha256" )
echo "sha256: $(awk '{print $1}' "$BOX_FILE.sha256")"

# --- Register with Vagrant (idempotent) --------------------------------------
if vagrant box list | awk '{print $1}' | grep -qx "$BOX_NAME"; then
  echo "box '$BOX_NAME' already exists; replacing it"
  vagrant box remove "$BOX_NAME" --provider "$BOX_PROVIDER" --all --force
fi

vagrant box add "$BOX_JSON"
echo "done: '$BOX_NAME' ($BOX_VERSION) added from $BOX_FILE"

# --- Smoke test --------------------------------------------------------------
# Boot two fresh clones: each must have its own host key and machine-id, all
# required services must be active, and DNS must resolve through
# systemd-resolved. Set SKIP_SMOKE_TEST=1 to skip.
if [[ "${SKIP_SMOKE_TEST:-0}" != "1" ]]; then
  smoke_dir=$(mktemp -d)
  cleanup_smoke() {
    if [[ -f "$smoke_dir/Vagrantfile" ]]; then
      ( cd "$smoke_dir" && vagrant destroy -f ) >/dev/null 2>&1 || true
    fi
    rm -rf "$smoke_dir"
  }
  trap cleanup_smoke EXIT

  cat > "$smoke_dir/Vagrantfile" <<EOF
Vagrant.configure("2") do |config|
  config.vm.box = "$BOX_NAME"
  config.vm.box_version = "$BOX_VERSION"
  config.vm.box_check_update = false
  config.vm.synced_folder ".", "/vagrant", disabled: true

  config.vm.provider :libvirt do |libvirt|
    libvirt.driver = "kvm"
    libvirt.qemu_use_agent = true
  end

  config.vm.define "smoke1" do |machine|
    machine.vm.hostname = "smoke1"
  end

  config.vm.define "smoke2" do |machine|
    machine.vm.hostname = "smoke2"
  end
end
EOF

  vagrant_ssh() {
    ( cd "$smoke_dir" && vagrant ssh "$1" -c "$2" )
  }

  echo "smoke test: booting two fresh clones"
  ( cd "$smoke_dir" && vagrant up --provider libvirt )

  key1=$(vagrant_ssh smoke1 'ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub' | awk '{print $2}')
  key2=$(vagrant_ssh smoke2 'ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub' | awk '{print $2}')
  [[ -n "$key1" && "$key1" != "$key2" ]] \
    || die "smoke test: clones share the SSH host key ($key1)"

  id1=$(vagrant_ssh smoke1 'cat /etc/machine-id')
  id2=$(vagrant_ssh smoke2 'cat /etc/machine-id')
  [[ -n "$id1" && "$id1" != "$id2" ]] \
    || die "smoke test: clones share the machine-id ($id1)"

  for vm in smoke1 smoke2; do
    vagrant_ssh "$vm" 'systemctl is-active --quiet qemu-guest-agent systemd-resolved systemd-networkd' \
      || die "smoke test: required services are not active on $vm"
    vagrant_ssh "$vm" 'getent hosts deb.debian.org >/dev/null' \
      || die "smoke test: DNS resolution failed on $vm"
    vagrant_ssh "$vm" 'test -L /etc/resolv.conf' \
      || die "smoke test: /etc/resolv.conf is not a symlink on $vm"
  done

  echo "smoke test: ok"
fi
