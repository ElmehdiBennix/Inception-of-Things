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
BOX_VERSION="13.8.0"
BOX_PROVIDER="libvirt"

OUTPUT_DIR="output-debian13-libvirt-box"

################################################################################################

# Always run from this script's directory: http_directory and paths are relative.
cd "$(dirname "$(readlink -f "$0")")"

die() {
  echo "error: $*" >&2
  exit 1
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
[[ -f ./files/resolv.conf ]]   || die "resolver config not found: ./files/resolv.conf"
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

packer build "$TEMPLATE"

[[ -f "$BOX_FILE" ]] || die "build finished but '$BOX_FILE' was not produced"

# --- Register with Vagrant (idempotent) --------------------------------------
if vagrant box list | awk '{print $1}' | grep -qx "$BOX_NAME"; then
  echo "box '$BOX_NAME' already exists; replacing it"
  vagrant box remove "$BOX_NAME" --provider "$BOX_PROVIDER" --all --force
fi

vagrant box add "$BOX_JSON"
echo "done: '$BOX_NAME' ($BOX_VERSION) added from $BOX_FILE"

# vagrant-libvirt imports the box into libvirt's storage pool the first time a
# VM uses it and keeps that copy. Replacing the Vagrant box does not replace
# the imported image, so a rebuilt box is silently ignored by existing VMs.
if command -v virsh >/dev/null 2>&1; then
  stale=$(virsh -c qemu:///system vol-list default --details 2>/dev/null \
    | awk -v prefix="${BOX_NAME}_vagrant_box_image_" 'index($1, prefix) == 1 { print $1 }')
  if [ -n "$stale" ]; then
    echo "warning: stale libvirt pool image(s) still shadow this box:" >&2
    printf '  %s\n' $stale >&2
    echo "remove them (and the VMs cloned from them) to boot the new build:" >&2
    echo "  virsh -c qemu:///system vol-delete --pool default <name>" >&2
  fi
fi
