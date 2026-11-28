#!/bin/sh
#
# Install the Vagrant insecure public key so `vagrant up` can connect the first
# time. Vagrant replaces it with a per-machine key on first boot.
#
set -eux

install -d -m 700 /home/vagrant/.ssh
install -m 600 /tmp/vagrant.pub /home/vagrant/.ssh/authorized_keys
rm -f /tmp/vagrant.pub
