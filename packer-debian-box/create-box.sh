#!/bin/bash

packer init ./debian.libvirt.pkr.hcl

packer validate ./debian.libvirt.pkr.hcl

packer build ./debian.libvirt.pkr.hcl

vagrant box add debian13-official ./debian13-libvirt.box --provider libvirt