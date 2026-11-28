#!/bin/sh
#
# Shrink the image and reset per-machine state before it is packaged.
# Runs as root through `sudo -E sh -eux` from the Packer build block.
#
set -eux

export DEBIAN_FRONTEND=noninteractive

# Drop package caches and anything left over from the install.
apt-get -y autoremove --purge
apt-get -y clean
rm -rf /var/lib/apt/lists/*

# Truncate logs so the box does not ship build-time noise.
find /var/log -type f -exec truncate --size=0 {} \;

# Every clone should generate its own machine-id (journald, DHCP DUID, ...).
truncate -s 0 /etc/machine-id
if [ -f /var/lib/dbus/machine-id ]; then
  truncate -s 0 /var/lib/dbus/machine-id
fi
rm -f /var/lib/systemd/random-seed

# Clear temporary files and shell history.
rm -rf /tmp/* /var/tmp/*
rm -f /home/vagrant/.bash_history /root/.bash_history
rm -f /home/vagrant/.wget-hsts /root/.wget-hsts

# Return freed blocks to the host (pairs with disk_discard = "unmap").
fstrim -av || true
