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
