packer {
  required_plugins {
    qemu = {
      version = ">= 1.1.8"
      source  = "github.com/hashicorp/qemu"
    }
    vagrant = {
      version = ">= 1.1.7"
      source  = "github.com/hashicorp/vagrant"
    }
  }
}

variable "image_url" {
  type    = string
  default = "https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/debian-13.7.0-amd64-netinst.iso"
}

variable "image_checksum" {
  type    = string
  default = "sha256:a7ef94ac2fb9a7fec454552abd629b7cc9d5155c886165a45649f5ce6167e355"
}

source "qemu" "debian13" {
  accelerator = "kvm"
  format      = "qcow2"
  headless    = false

  iso_url      = var.image_url
  iso_checksum = var.image_checksum
  disk_size    = "5000M"

  cpus   = 2
  memory = 2048

  vm_name = "debian13-packer"

  ssh_username = "vagrant"
  ssh_password = "vagrant"
  ssh_timeout  = "20m"

  boot_wait = "10s"
  boot_command = [
    "<esc><wait>",
    "install auto=true priority=critical preseed/url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/preseed.cfg locale=en_US keymap=us hostname=debian13 domain=local <enter>",
  ]

  http_directory = "http"
  shutdown_command = "echo 'vagrant' | sudo -S shutdown -P now"
}

build {
  name    = "debian13-libvirt-box"
  sources = ["source.qemu.debian13"]

  provisioner "shell" {
    inline = [
      "echo 'Preparing box for Vagrant...'",
      "mkdir -p /home/vagrant/.ssh",
      "chmod 700 /home/vagrant/.ssh",
      "wget --no-check-certificate https://raw.githubusercontent.com/hashicorp/vagrant/main/keys/vagrant.pub -O /home/vagrant/.ssh/authorized_keys",
      "chmod 600 /home/vagrant/.ssh/authorized_keys",
      "chown -R vagrant:vagrant /home/vagrant/.ssh",
      "echo 'vagrant ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/vagrant"
    ]
  }

  post-processor "vagrant" {
    provider_override = "libvirt"
    output            = "debian13-libvirt.box"
  }
}

