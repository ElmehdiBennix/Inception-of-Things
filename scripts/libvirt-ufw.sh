#!/bin/sh
#
# Allow libvirt guests to use the host's DHCP/DNS server and to route to the
# internet while ufw is enabled.
#
# Why this is needed: ufw's DEFAULT_INPUT_POLICY is DROP, and ufw's own
# after.rules send UDP 67/68 and broadcast traffic straight to that policy
# without logging it. libvirt's dnsmasq listens on the bridge
# (192.168.121.1:67, 192.168.121.1:53, ...), so a guest's DHCP DISCOVER and DNS
# queries are dropped before they reach it: the VM boots without an address,
# vagrant-libvirt cannot discover an IP and `vagrant ssh` fails with
# "provider ... is not yet ready for SSH". ufw's forward policy is DROP too, so
# guests also lose all TCP/UDP egress (ICMP is allowed explicitly).
#
# The rules are written into ufw's before.rules, so they survive `ufw reload`
# and reboots. Re-running the script is a no-op.
#
# Usage: sudo ./scripts/libvirt-ufw.sh
#
set -eu

RULES=/etc/ufw/before.rules
ANCHOR='-A ufw-before-input -p udp --sport 67 --dport 68 -j ACCEPT'
MARK='# libvirt guests: DHCP/DNS on the bridge'

if [ "$(id -u)" -ne 0 ]; then
  echo "must run as root: sudo $0" >&2
  exit 1
fi
if [ ! -f "$RULES" ]; then
  echo "$RULES not found; is ufw installed?" >&2
  exit 1
fi

if grep -qF -- "$MARK" "$RULES"; then
  echo "libvirt rules already present in $RULES"
else
  if ! grep -qF -- "$ANCHOR" "$RULES"; then
    echo "anchor rule not found in $RULES; insert the rules by hand" >&2
    exit 1
  fi

  block=$(mktemp)
  merged=$(mktemp)
  trap 'rm -f "$block" "$merged"' EXIT

  cat >"$block" <<'EOF'

# libvirt guests: DHCP/DNS on the bridge. ufw drops these silently: after.rules
# sends udp/67-68 and broadcasts straight to the DROP policy, so a guest never
# gets a lease from dnsmasq and never resolves names.
-A ufw-before-input -i virbr+ -p udp --dport 67 -j ACCEPT
-A ufw-before-input -i virbr+ -p udp --dport 53 -j ACCEPT
-A ufw-before-input -i virbr+ -p tcp --dport 53 -j ACCEPT
-A ufw-before-input -i vnet+ -p udp --dport 67 -j ACCEPT
-A ufw-before-input -i vnet+ -p udp --dport 53 -j ACCEPT
-A ufw-before-input -i vnet+ -p tcp --dport 53 -j ACCEPT

# libvirt guests: route their traffic (NAT to the uplink); replies match the
# conntrack rule above.
-A ufw-before-forward -i virbr+ -j ACCEPT
EOF

  line=$(grep -nF -- "$ANCHOR" "$RULES" | head -1 | cut -d: -f1)
  {
    head -n "$line" "$RULES"
    cat "$block"
    tail -n +"$((line + 1))" "$RULES"
  } >"$merged"

  cp -a "$RULES" "$RULES.bak"
  install -m 644 "$merged" "$RULES"
  echo "added libvirt rules to $RULES (backup: $RULES.bak)"
fi

if ufw status 2>/dev/null | grep -q '^Status: active'; then
  ufw reload
  echo "ufw reloaded; guests on libvirt bridges can use DHCP, DNS and NAT"
else
  echo "ufw is not active; the rules will apply when it is enabled"
fi
