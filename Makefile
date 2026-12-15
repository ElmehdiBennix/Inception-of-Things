SHELL := /bin/sh
.DEFAULT_GOAL := help

VAGRANT ?= vagrant
VAGRANT_DIR ?= p1
VM ?= ebennixS
BOX_NAME ?= debian13-libvirt
BOX_PROVIDER ?= libvirt
ENV_FILE ?= .env
SOPS ?= sops

.PHONY: help packer-box build remove provision ssh up suspend resume halt destroy host-ufw secrets secrets-encrypt secrets-check

help:
	@printf '%s\n' \
	  'Packer box:' \
	  '  make packer-box [build]  Build and register the custom Debian box' \
	  '  make packer-box remove   Remove the registered box (does not destroy VMs)' \
	  '  make remove              Alias for removing the registered box' \
	  'Secrets (sops + age):' \
	  '  make secrets             Edit the encrypted .env (re-encrypts on save)' \
	  '  make secrets-encrypt     Encrypt a plaintext .env in place' \
	  '  make secrets-check       Fail if .env is not sops-encrypted' \
	  'Part 1 Vagrant lab (runs in $(VAGRANT_DIR)/):' \
	  '  make up                  Create/start both VMs with libvirt' \
	  '  make provision           Re-run provisioning on both VMs' \
	  '  make ssh [VM=name]       SSH to one VM (default: $(VM))' \
	  '  make suspend | resume | halt' \
	  '  make destroy             Destroy both VMs and their disks' \
	  'Host prerequisites:' \
	  '  make host-ufw            Allow libvirt guest DHCP/DNS through ufw (sudo)'

# Preserve the existing `make packer-box build` spelling, while allowing the
# shorter `make packer-box` form. `build` is also available on its own.
packer-box:
	@if [ -z "$(filter build remove,$(MAKECMDGOALS))" ]; then $(MAKE) --no-print-directory build; fi

build:
	./packer-debian-box/create-box.sh

# `make packer-box remove` works because make treats both words as goals.
remove:
	$(VAGRANT) box remove "$(BOX_NAME)" --provider "$(BOX_PROVIDER)" --all --force

# `.env` is dotenv-formatted and encrypted with sops/age; see .env.template.
secrets:
	$(SOPS) "$(ENV_FILE)"

secrets-encrypt:
	$(SOPS) --encrypt --in-place --input-type dotenv --output-type dotenv "$(ENV_FILE)"

secrets-check:
	@if [ ! -f "$(ENV_FILE)" ]; then \
	  echo "error: $(ENV_FILE) is missing; see .env.template" >&2; exit 1; \
	fi
	@grep -q '^sops_version=' "$(ENV_FILE)" \
	  || { echo "error: $(ENV_FILE) is not sops-encrypted" >&2; exit 1; }
	@echo "$(ENV_FILE) is sops-encrypted"

provision:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) provision

ssh:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) ssh "$(VM)"

up:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) up --provider libvirt

suspend:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) suspend

resume:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) resume

halt:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) halt

destroy:
	cd "$(VAGRANT_DIR)" && $(VAGRANT) destroy -f

# libvirt's dnsmasq runs on the bridge; ufw's default DROP input policy silently
# eats guest DHCP/DNS, which leaves VMs without an IP and breaks `vagrant ssh`.
host-ufw:
	sudo ./scripts/libvirt-ufw.sh
