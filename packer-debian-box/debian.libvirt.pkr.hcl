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

# Debian removes old point releases from /debian-cd/ once a newer one ships we will use the archive image for the job.
variable "image_archive_url" {
  type    = string
  default = "https://cdimage.debian.org/mirror/cdimage/archive/13.8.0/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso"
}

variable "image_checksum" {
  type    = string
  default = "sha256:3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e"
}

source "qemu" "debian13" {
  accelerator = "kvm"
  format      = "qcow2"
  headless    = false

  iso_urls     = [var.image_archive_url]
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

  provisioner "shell" {
    inline = [
      "sudo mv /tmp/99-dhcp-all.network /etc/systemd/network/99-dhcp-all.network",
      "sudo systemctl enable systemd-networkd",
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

