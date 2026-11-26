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
  default = "https://cdimage.debian.org/debian-cd/13.8.0/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso"
}

variable "image_checksum" {
  type    = string
  default = "sha256:3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e"
}

source "qemu" "debian13" {
  accelerator  = "kvm"
  format       = "qcow2"
  headless     = false

  iso_url      = var.image_url
  iso_checksum = var.image_checksum

  cpus         = 2
  memory       = 2048
  disk_size    = "5000M"

  vm_name = "debian13.8.0-packer"

  http_directory = "http"
  
  boot_wait = "5s"
  boot_command = [
    "<esc><wait>",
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

  provisioner "shell" {
    inline = [
      "echo 'Preparing box for Vagrant...'",
      "mkdir -p /home/vagrant/.ssh",
      "chmod 700 /home/vagrant/.ssh",
      "wget --no-check-certificate https://raw.githubusercontent.com/hashicorp/vagrant/main/keys/vagrant.pub -O /home/vagrant/.ssh/authorized_keys",
      "chmod 600 /home/vagrant/.ssh/authorized_keys",
      "chown -R vagrant:vagrant /home/vagrant/.ssh",
    ]
  }

  post-processor "vagrant" {
    provider_override = "libvirt"
    output            = "debian13-libvirt.box"
  }
}

