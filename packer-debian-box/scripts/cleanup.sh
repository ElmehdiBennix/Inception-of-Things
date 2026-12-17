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

# The installed image uses systemd-networkd only. The installer's ifupdown
# config targets ens3, which does not match libvirt's ens6/ens7, and leaves two
# managers in place on hosts where the primary NIC is ens3. Remove it and
# disable the service so only systemd-networkd owns the interfaces.
systemctl disable networking.service || true
rm -f /etc/network/interfaces
rm -rf /etc/network/interfaces.d

# systemd-resolved gets DHCP DNS from systemd-networkd over D-Bus; point
# /etc/resolv.conf at the stub resolver instead of a hard-coded gateway.
systemctl enable systemd-resolved.service
systemctl start systemd-resolved.service
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

# Root already has no password (root login was disabled in the preseed).
# Also block root and X11 sessions over SSH.
install -d -m 0755 /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/99-vagrant-box.conf <<'EOF'
PermitRootLogin no
X11Forwarding no
EOF
sshd -t
systemctl reload ssh

# Truncate logs so the box does not ship build-time noise. journald keeps its
# binary journal outside those files, so stop it and remove the build
# machine's journal directory entirely.
systemctl stop systemd-journald.service systemd-journald.socket systemd-journald-dev-log.socket 2>/dev/null || true
rm -rf /var/log/journal
find /var/log -type f -exec truncate --size=0 {} \;
rm -rf /var/log/installer

# Every clone must generate its own identity: SSH host keys, machine-id,
# dhcpcd DUID/secret and systemd random seed. Debian's sshd-keygen.service is
# gated on ConditionFirstBoot=yes, which does not fire reliably after the
# machine-id has been reset; generate per-clone keys explicitly before sshd.
rm -f /etc/ssh/ssh_host_*
cat > /etc/systemd/system/ssh-host-keys.service <<'EOF'
[Unit]
Description=Generate SSH host keys if missing
Before=ssh.service
ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key

[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable ssh-host-keys.service
truncate -s 0 /etc/machine-id
if [ -f /var/lib/dbus/machine-id ]; then
  truncate -s 0 /var/lib/dbus/machine-id
fi
rm -rf /var/lib/dhcpcd
rm -f /var/lib/systemd/random-seed

# Drop the build hostname entry; Vagrant adds the VM's own entry on first boot.
sed -i '/^127\.0\.1\.1[[:space:]]/d' /etc/hosts

# Do not make every apt update download source indexes in a runtime box.
sed -i '/^deb-src[[:space:]]/d' /etc/apt/sources.list

# Leave a package manifest in the image for provenance.
dpkg-query -W -f='${Package} ${Version}\n' | sort > /var/lib/box-packages.txt

# Clear temporary files and shell history.
rm -rf /tmp/* /var/tmp/*
rm -f /home/vagrant/.bash_history /root/.bash_history
rm -f /home/vagrant/.wget-hsts /root/.wget-hsts
rm -f /home/vagrant/.sudo_as_admin_successful

# Return freed blocks to the host (pairs with disk_discard = "unmap").
fstrim -av || true
