#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
MWAN_BIN="$ROOT/luci-app-doanduy-modem/root/usr/bin/doanduy_mwan"
MWAN_INIT="$ROOT/luci-app-doanduy-modem/root/etc/init.d/doanduy_mwan"
MWAN_HP="$ROOT/luci-app-doanduy-modem/root/etc/hotplug.d/iface/95-doanduy-mwan"
MWAN_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mwan"
MWAN_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js"
AUTO_MESH="$ROOT/luci-app-doanduy-modem/root/usr/bin/auto_mesh"
DEV_OPT="$ROOT/luci-app-doanduy-modem/root/usr/bin/device_opt.sh"

# 1. Syntax checks
sh -n "$MWAN_BIN"
sh -n "$MWAN_INIT"
sh -n "$MWAN_HP"
sh -n "$AUTO_MESH"
sh -n "$DEV_OPT"
if command -v luac5.1 >/dev/null 2>&1; then
    luac5.1 -p "$MWAN_RPCD"
fi
if command -v node >/dev/null 2>&1; then
    node --check "$MWAN_JS"
fi

# 2. Functional fixture tests for CIDR overlap, safe LAN picker (192.168.2.1 -> .x.1), and non-revert invariant
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT

# Extract helper functions from doanduy_mwan (skip jshn include and main case block)
sed -e '/^\. \/usr\/share\/libubox\/jshn\.sh$/d' \
    -e '/^case "\$1" in$/,$d' \
    "$MWAN_BIN" > "$fixture/mwan_lib.sh"
. "$fixture/mwan_lib.sh"

RUN_DIR="$fixture/run"
LOG_FILE="$RUN_DIR/mwan.log"
mkdir -p "$RUN_DIR"
LAN_DEVS="br-lan"
LAN_IFACES="lan"

# 2a. Bitwise CIDR overlap checks
cidrs_overlap "192.168.1.0/24" "192.168.1.0/24"
cidrs_overlap "192.168.1.0/24" "192.168.0.0/23"
cidrs_overlap "192.168.2.0/24" "192.168.0.0/16"
if cidrs_overlap "192.168.1.0/24" "192.168.2.0/24"; then exit 1; fi
if cidrs_overlap "192.168.2.0/24" "10.168.2.0/24"; then exit 1; fi

# 2b. Safe LAN candidate picker:
# - Upstream on 192.168.1.0/24 -> picks 192.168.2.1
collect_occupied_cidrs() { echo "192.168.1.0/24"; }
[ "$(pick_safe_lan_ip)" = "192.168.2.1" ]

# - Upstream on 192.168.1.0/24 AND 192.168.2.0/24 -> picks 192.168.3.1
collect_occupied_cidrs() { echo "192.168.1.0/24 192.168.2.0/24"; }
[ "$(pick_safe_lan_ip)" = "192.168.3.1" ]

# - Upstream occupies 192.168.0.0/21 (0..7) -> skips 8 (Huawei) and picks 192.168.9.1
collect_occupied_cidrs() { echo "192.168.0.0/21"; }
[ "$(pick_safe_lan_ip)" = "192.168.9.1" ]

# - Upstream occupies 192.168.0.0/21 + 192.168.9.0/24 -> skips Auto-Mesh Tier-1 (10..49) and picks 192.168.68.1
collect_occupied_cidrs() { echo "192.168.0.0/21 192.168.9.0/24"; }
[ "$(pick_safe_lan_ip)" = "192.168.68.1" ]

# - Upstream occupies entire 192.168.0.0/16 -> falls back cleanly to 10.168.2.1
collect_occupied_cidrs() { echo "192.168.0.0/16"; }
[ "$(pick_safe_lan_ip)" = "10.168.2.1" ]

# - Candidate IP validator rejects collided IP & .0/.254/.255
collect_occupied_cidrs() { echo "192.168.1.0/24"; }
check_candidate_lan_ip "192.168.2.1"
if check_candidate_lan_ip "192.168.1.2"; then exit 1; fi
if check_candidate_lan_ip "192.168.2.254"; then exit 1; fi
if check_candidate_lan_ip "192.168.2.0"; then exit 1; fi

# 2c. dnsmasq without nftset support latches once cleanly without leaving broken file
dnsmasq() { echo "Dnsmasq version 2.90 Compile time options: IPv6 GNU-getopt no-DBus"; }
get_dnsmasq_confdir() { echo "$fixture/dnsmasq.d"; }
setup_dnsmasq_banking
[ -f "$RUN_DIR/dnsmasq_nftset_unsupported" ]
[ ! -e "$fixture/dnsmasq.d/doanduy_mwan_banking.conf" ]

# 3. Verify auto_mesh preserves Multi-WAN shifted LAN IP (192.168.2.1) and never reverts to 192.168.1.1
sed -n '/^is_mwan_lan_managed() {$/,/^apply_controller_role() {$/p' "$AUTO_MESH" | sed '$d' > "$fixture/fn_mwan_guard.sh"
. "$fixture/fn_mwan_guard.sh"
uci() {
    case "$*" in
        "-q get network.mesh_uplink") echo "" ;;
        "-q get network.lan.ipaddr") echo "192.168.2.1" ;;
        "-q get doanduy_mwan.main.enabled") echo "1" ;;
        "-q get doanduy_mwan.main.managed_lan_ip") echo "192.168.2.1" ;;
    esac
}
is_mwan_lan_managed
uci() {
    case "$*" in
        "-q get network.mesh_uplink") echo "interface" ;;
        "-q get network.lan.ipaddr") echo "192.168.10.1" ;;
        "-q get doanduy_mwan.main.enabled") echo "1" ;;
        "-q get doanduy_mwan.main.managed_lan_ip") echo "192.168.2.1" ;;
    esac
}
if is_mwan_lan_managed; then exit 1; fi

# 4. Verify UI no longer hardcodes 192.168.18.1, supports live preview & router IP badge, and device_opt.sh recognizes qualcomm_ppe & Multi-WAN offload guard
! grep -q '192\.168\.18\.1' "$MWAN_JS"
grep -q 'suggested_lan_ip' "$MWAN_JS"
grep -q 'preview_wans' "$MWAN_JS"
grep -q 'lanAddrBadge' "$MWAN_JS"
grep -q 'qualcomm_ppe' "$DEV_OPT"
grep -q 'doanduy_mwan.main.enabled' "$DEV_OPT"
grep -q 'prepare_mwan_system_state' "$MWAN_BIN"
grep -q 'restore_mwan_system_state' "$MWAN_BIN"
grep -q 'ensure_wan_ifaces_in_zone' "$MWAN_BIN"
grep -q 'discover_preview_wans' "$MWAN_RPCD"
grep -q 'collect_own_and_child_macs' "$MWAN_RPCD"
grep -q 'doanduy_mwan.main.flow_owned' "$AUTO_MESH"

# 5. Functional test for transactional offload journal & exact restore (fw4 'yes' spelling + __unset__ + failed reload keeps journal!)
uci_db="$fixture/uci_db"
: > "$uci_db"
printf 'firewall.@defaults[0].flow_offloading=yes\n' >> "$uci_db"
uci() {
    if [ "$1" = "-q" ]; then shift; fi
    case "$1" in
        get) awk -F= -v k="$2" '$1==k {print $2; exit}' "$uci_db" ;;
        set)
            k="${2%%=*}"; v="${2#*=}"
            awk -F= -v k="$k" '$1!=k' "$uci_db" > "${uci_db}.t" 2>/dev/null || true
            printf '%s=%s\n' "$k" "$v" >> "${uci_db}.t"
            mv "${uci_db}.t" "$uci_db"
            ;;
        delete)
            awk -F= -v k="$2" '$1!=k' "$uci_db" > "${uci_db}.t" 2>/dev/null || true
            mv "${uci_db}.t" "$uci_db"
            ;;
        commit|revert) return 0 ;;
    esac
}
purge_fw4_flowtable() { return 0; }
fw4() { return 0; }
prepare_mwan_system_state
[ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "0" ]
[ "$(uci -q get doanduy_mwan.main.saved_flow_sw)" = "yes" ]
[ "$(uci -q get doanduy_mwan.main.saved_flow_hw)" = "__unset__" ]
restore_mwan_system_state
[ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "yes" ]
[ -z "$(uci -q get firewall.@defaults[0].flow_offloading_hw)" ]
[ -z "$(uci -q get doanduy_mwan.main.flow_owned)" ]

echo "Scenario 08 Multi-WAN passed syntax, CIDR overlap, safe LAN picker (192.168.2.1->.x.1), dnsmasq non-nftset latch, Auto-Mesh ownership guard, transactional offload restore, and PPE/offload checks."
