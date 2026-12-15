packer {
  required_version = ">= 1.10.0"

  # Exact versions: Packer has no dependency lock file
  required_plugins {
    qemu = {
      version = "= 1.1.8"
      source  = "github.com/hashicorp/qemu"
    }
    vagrant = {
      version = "= 1.1.7"
      source  = "github.com/hashicorp/vagrant"
    }
  }
}

# The versioned debian-cd endpoint redirects to an available mirror for this ISO.
variable "image_url" {
  type    = string
  default = "https://cdimage.debian.org/debian-cd/13.8.0/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso"
}

variable "image_checksum" {
  type    = string
  default = "sha256:3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e"
}

source "qemu" "debian13" {
  accelerator = "kvm"
  format      = "qcow2"
  headless    = false

  iso_urls     = [var.image_url]
  iso_checksum = var.image_checksum

  cpus               = 2
  memory             = 2048
  disk_size          = "5000M"
  cpu_model          = "host"
  disk_cache         = "unsafe"
  disk_discard       = "unmap"
  disk_detect_zeroes = "unmap"
  disk_compression   = true

  vm_name = "debian13.8.0-packer"

  http_directory = "http"

  boot_wait = "10s"
  boot_command = [
    "<esc><wait5>",
    "install auto=true priority=critical preseed/url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/preseed.cfg locale=en_US keymap=us hostname=debian13 domain=local <enter>",
  ]

  ssh_username = "vagrant"
  ssh_password = "vagrant"
  ssh_timeout  = "20m"

  shutdown_command = "echo 'vagrant' | sudo -S shutdown -P now"
}

build {
  name    = "debian13-libvirt-box"
  sources = ["source.qemu.debian13"]

  # Vendor the Vagrant insecure key in the repo: no TLS bypass, no dependency
  # on raw.githubusercontent.com at build time.
  provisioner "file" {
    source      = "files/vagrant.pub"
    destination = "/tmp/vagrant.pub"
  }

  # Install systemd-networkd config so ANY additional NIC (private_network) gets
  # DHCP automatically. Fixes "Waiting for domain to get an IP address..." on libvirt.
  provisioner "file" {
    source      = "files/99-dhcp-all.network"
    destination = "/tmp/99-dhcp-all.network"
  }

  # systemd-networkd has no resolver integration in this box (no
  # systemd-resolved, no resolvconf), so DHCP never writes /etc/resolv.conf.
  # Without this, the guest gets an address but resolves no name.
  provisioner "file" {
    source      = "files/resolv.conf"
    destination = "/tmp/resolv.conf"
  }

  provisioner "shell" {
    inline = [
      "sudo mv /tmp/99-dhcp-all.network /etc/systemd/network/99-dhcp-all.network",
      "sudo install -m 0644 /tmp/resolv.conf /etc/resolv.conf",
      "sudo systemctl enable systemd-networkd",
    ]
  }

  # qemu-guest-agent comes from the preseed (pkgsel/include). Debian ships it
  # as a static unit (its [Install] section is empty), started by the udev rule
  # for the org.qemu.guest_agent.0 virtio channel; `systemctl enable` is a
  # no-op for it, so link it into multi-user.target explicitly.
  provisioner "shell" {
    inline = [
      "sudo mkdir -p /etc/systemd/system/multi-user.target.wants",
      "sudo ln -sf /usr/lib/systemd/system/qemu-guest-agent.service /etc/systemd/system/multi-user.target.wants/qemu-guest-agent.service",
    ]
  }

  provisioner "shell" {
    script = "scripts/vagrant.sh"
  }

  # Shrink the image and reset per-machine state before packaging.
  provisioner "shell" {
    execute_command = "sudo -E sh -eux '{{ .Path }}'"
    script          = "scripts/cleanup.sh"
  }

  post-processor "vagrant" {
    provider_override = "libvirt"
    output            = "debian13-libvirt.box"
  }
}

