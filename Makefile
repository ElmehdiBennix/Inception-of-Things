SHELL := /bin/sh
.DEFAULT_GOAL := help

VAGRANT ?= vagrant
PART ?= p1
VM ?= ebennixS
BOX_NAME ?= debian13-libvirt
BOX_PROVIDER ?= libvirt
ENV_FILE ?= .env
SOPS ?= sops

.PHONY: help check-part packer-box build remove provision ssh status up suspend resume halt destroy host-ufw secrets secrets-encrypt secrets-check

help:
	@printf '%s\n' \
	  'Parts (PART=p1|p2|p3|bonus, default: $(PART)):' \
	  '  make PART=p2 up          Create/start the selected part with libvirt' \
	  '  make PART=p2 provision   Re-run provisioning on the selected part' \
	  '  make PART=p2 ssh         SSH to one VM (VM=$(VM))' \
	  '  make PART=p2 status      Show Vagrant status for the selected part' \
	  '  make PART=p2 suspend|resume|halt' \
	  '  make PART=p2 destroy     Destroy the selected part and its disks' \
	  'Packer box:' \
	  '  make packer-box [build]  Build and register the custom Debian box' \
	  '  make packer-box remove   Remove the registered box (does not destroy VMs)' \
	  '  make remove              Alias for removing the registered box' \
	  'Secrets (sops + age):' \
	  '  make secrets             Edit the encrypted .env (re-encrypts on save)' \
	  '  make secrets-encrypt     Encrypt a plaintext .env in place' \
	  '  make secrets-check       Fail if .env is not sops-encrypted' \
	  'Host prerequisites:' \
	  '  make host-ufw            Allow libvirt guest DHCP/DNS through ufw (sudo)'

check-part:
	@if [ ! -d "$(PART)" ]; then \
	  echo "error: part directory '$(PART)' not found (expected p1, p2, p3 or bonus)" >&2; \
	  exit 1; \
	fi
	@if [ ! -f "$(PART)/Vagrantfile" ]; then \
	  echo "error: '$(PART)/Vagrantfile' not found" >&2; \
	  exit 1; \
	fi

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

# Part lifecycle. Each part is a standalone Vagrant environment; select it with
# PART=p2 (or p3/bonus once implemented). The default stays p1.
provision: check-part
	cd "$(PART)" && $(VAGRANT) provision

ssh: check-part
	cd "$(PART)" && $(VAGRANT) ssh "$(VM)"

status: check-part
	cd "$(PART)" && $(VAGRANT) status

up: check-part
	cd "$(PART)" && $(VAGRANT) up --provider libvirt

suspend: check-part
	cd "$(PART)" && $(VAGRANT) suspend

resume: check-part
	cd "$(PART)" && $(VAGRANT) resume

halt: check-part
	cd "$(PART)" && $(VAGRANT) halt

destroy: check-part
	cd "$(PART)" && $(VAGRANT) destroy -f

# libvirt's dnsmasq runs on the bridge; ufw's default DROP input policy silently
# eats guest DHCP/DNS, which leaves VMs without an IP and breaks `vagrant ssh`.
host-ufw:
	sudo ./scripts/libvirt-ufw.sh
