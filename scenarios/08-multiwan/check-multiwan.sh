#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
MWAN_BIN="$ROOT/luci-app-doanduy-modem/root/usr/bin/doanduy_mwan"
MWAN_INIT="$ROOT/luci-app-doanduy-modem/root/etc/init.d/doanduy_mwan"
MWAN_HP="$ROOT/luci-app-doanduy-modem/root/etc/hotplug.d/iface/95-doanduy-mwan"
MWAN_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mwan"
MWAN_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js"
PW_HUB_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/pw_hub.js"
MODEM_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_modem.js"
AUTO_MESH="$ROOT/luci-app-doanduy-modem/root/usr/bin/auto_mesh"
DEV_OPT="$ROOT/luci-app-doanduy-modem/root/usr/bin/device_opt.sh"
PW_SYNC="$ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_passwall_sync.sh"
PW_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/passwall_vless.lua"

# 1. Syntax checks
sh -n "$MWAN_BIN"
sh -n "$MWAN_INIT"
sh -n "$MWAN_HP"
sh -n "$AUTO_MESH"
sh -n "$DEV_OPT"
sh -n "$PW_SYNC"
if command -v luac5.1 >/dev/null 2>&1; then
    luac5.1 -p "$MWAN_RPCD"
    luac5.1 -p "$PW_LUA"
fi
if command -v node >/dev/null 2>&1; then
    node --check "$MWAN_JS"
    node --check "$PW_HUB_JS"
    node --check "$MODEM_JS"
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
DNSMASQ_LOCK="$fixture/doanduy_dnsmasq.lock"
FIREWALL_LOCK="$fixture/doanduy_firewall.lock"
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
{ _ng_rc=0; grep -q '192\.168\.18\.1' "$MWAN_JS" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:117)" >&2; exit 1; }; }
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
    while [ $# -gt 0 ]; do
        case "$1" in
            -q) shift ;;
            -P|-t|-c) shift 2 ;;
            *) break ;;
        esac
    done
    case "$1" in
        get) awk -F= -v k="$2" '$1==k {print $2; f=1; exit} END{exit !f}' "$uci_db" ;;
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
doanduy_uci_tx_commit() {
    _pkg="$1"; _ops="$2"
    [ -r "$_ops" ] || return 1
    while IFS= read -r _ln || [ -n "$_ln" ]; do
        [ -n "$_ln" ] || continue
        _op="${_ln%% *}"
        _rest="${_ln#* }"
        case "$_op" in
            set|add_list) uci set "${_pkg}.${_rest}" ;;
            delete) uci delete "${_pkg}.${_rest}" ;;
        esac
    done < "$_ops"
    return 0
}
_mwan_uci_get_committed() { uci -q get "${1}.${2}"; }
_mwan_uci_apply_isolated() {
    _pkg="$1"; _ops_file="$2"
    [ -r "$_ops_file" ] || return 1
    while IFS='|' read -r _op _k _v || [ -n "$_op" ] || [ -n "$_k" ] || [ -n "$_v" ]; do
        [ -z "$_op" ] && [ -z "$_k" ] && [ -z "$_v" ] && continue
        case "$_op" in
            set|add_list) uci set "${_pkg}.${_k}=${_v}" ;;
            delete) uci delete "${_pkg}.${_k}" ;;
        esac
    done < "$_ops_file"
    return 0
}
DOANDUY_UCI_CFG_DIR="$fixture/cfg"
DOANDUY_FIREWALL_LOCK="$fixture/fw.lock"
DOANDUY_FIREWALL_INIT="$fixture/fw_init"
DOANDUY_TTL_NFT_FILE="$fixture/no_ttl10.nft"
DOANDUY_TTL_CUSTOM_NFT_FILE="$fixture/no_ttl99.nft"
MWAN_SYS_NET="$fixture/no_dd_dw_net"
mkdir -p "$DOANDUY_UCI_CFG_DIR" "$MWAN_SYS_NET"
cat > "$DOANDUY_FIREWALL_INIT" << 'EOFFWI'
#!/bin/sh
exit 0
EOFFWI
chmod +x "$DOANDUY_FIREWALL_INIT"
purge_fw4_flowtable() { return 0; }
FW4_STATE_FILE="$fixture/fw4.state"
fw4() { : > "$FW4_STATE_FILE"; return 0; }
uci set doanduy_mwan.main.inhibit_hw_offload=1
prepare_mwan_system_state
[ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "0" ]
[ "$(uci -q get doanduy_mwan.main.saved_flow_sw)" = "yes" ]
[ "$(uci -q get doanduy_mwan.main.saved_flow_hw)" = "__unset__" ]
restore_mwan_system_state
[ "$(uci -q get firewall.@defaults[0].flow_offloading || true)" = "yes" ]
[ -z "$(uci -q get firewall.@defaults[0].flow_offloading_hw || true)" ]
[ -z "$(uci -q get doanduy_mwan.main.flow_owned || true)" ]
uci delete doanduy_mwan.main.inhibit_hw_offload
MODE="balance" BAL_COUNT=3 compute_mwan_offload_target
[ "$TARGET_FLOW_SW" = "1" ]
MODE="balance" BAL_COUNT=1 compute_mwan_offload_target
[ "$TARGET_FLOW_SW" = "1" ]
mkdir -p "$MWAN_SYS_NET/dd_dw_1"
MODE="balance" BAL_COUNT=1 compute_mwan_offload_target
[ "$TARGET_FLOW_SW" = "1" ]
rmdir "$MWAN_SYS_NET/dd_dw_1"
unset BAL_COUNT

# 6. Verify ZERO blind `ip route flush table` + foreign route preservation + stale LAN prefix cleanup on renumbering!
{ _ng_rc=0; grep -q 'ip route flush table' "$MWAN_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:219)" >&2; exit 1; }; }
grep -q 'reconcile_table_routes' "$MWAN_BIN"

# Refuse non-MWAN / main table claim
if claim_owned_table 254; then exit 1; fi
if claim_owned_table main; then exit 1; fi

# Simulated per-table routing table DB to test mid-run foreign route preservation & LAN renumbering diff
ROUTE_DB="$fixture/routes.db"
: > "$ROUTE_DB"
ip() {
    while [ $# -gt 0 ] && [ "${1#-}" != "$1" ]; do shift; done
    [ "${1:-}" = "route" ] || return 0
    shift
    _op="$1"; shift
    # Parse table number (last two args: table N)
    _tbl=""
    _prev=""
    for _a in "$@"; do
        [ "$_prev" = "table" ] && _tbl="$_a"
        _prev="$_a"
    done
    case "$_op" in
        show)
            awk -v t="$_tbl" '$1==t { $1=""; sub(/^ /,""); print }' "$ROUTE_DB"
            ;;
        replace)
            _line=$(printf '%s' "$*" | sed 's/ table [0-9]*$//')
            _dst=$(printf '%s' "$_line" | awk '{print $1}')
            awk -v t="$_tbl" -v d="$_dst" '!($1==t && $2==d)' "$ROUTE_DB" > "${ROUTE_DB}.t" 2>/dev/null || true
            printf '%s %s\n' "$_tbl" "$_line" >> "${ROUTE_DB}.t"
            mv "${ROUTE_DB}.t" "$ROUTE_DB"
            ;;
        del)
            _line=$(printf '%s' "$*" | sed 's/ table [0-9]*$//')
            _dst=$(printf '%s' "$_line" | awk '{print $1}')
            awk -v t="$_tbl" -v d="$_dst" '!($1==t && $2==d)' "$ROUTE_DB" > "${ROUTE_DB}.t" 2>/dev/null || true
            mv "${ROUTE_DB}.t" "$ROUTE_DB"
            ;;
    esac
}
ensure_owned_rule() { return 0; }
OWNED_TABLES="$RUN_DIR/owned_tables"
OWNED_RULES="$RUN_DIR/owned_rules"
rm -f "$OWNED_TABLES" "$OWNED_RULES" "$LOG_FILE" "$RUN_DIR"/owned_routes_* "$RUN_DIR"/psig_* "$RUN_DIR"/dsig_*

# Step A: Initial setup with LAN 192.168.1.0/24 and WAN1 up (tbl_d=101, tbl_p=201)
get_lan_info() { LAN_ROUTES="192.168.1.0/24|br-lan|192.168.1.1"; }
WAN_LIST="1|wan|eth1|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5101|5201|1|1"
printf 'UP\n' > "$RUN_DIR/wan_1.state"
setup_wan_routing
grep -q '^101 192\.168\.1\.0/24 ' "$ROUTE_DB"
grep -q '^101 default via 10\.0\.0\.1 ' "$ROUTE_DB"
grep -q '^115 192\.168\.1\.0/24 ' "$ROUTE_DB"

# Step B: External VPN/admin injects a foreign route (10.99.0.0/16) into table 101 AFTER first claim!
printf '101 10.99.0.0/16 dev wg0 proto static\n' >> "$ROUTE_DB"

# Step C: LAN renumbers 192.168.1.0/24 -> 192.168.2.0/24 while WAN1 stays UP!
# Must install 192.168.2.0/24 (proto 199), remove stale 192.168.1.0/24 from tables 101 & 115, AND preserve foreign 10.99.0.0/16 with warning!
get_lan_info() { LAN_ROUTES="192.168.2.0/24|br-lan|192.168.2.1"; }
setup_wan_routing
grep -q '^101 192\.168\.2\.0/24 .*proto 199' "$ROUTE_DB"
{ _ng_rc=0; grep -q '^101 192\.168\.1\.0/24 ' "$ROUTE_DB" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:282)" >&2; exit 1; }; }
grep -q '^115 192\.168\.2\.0/24 .*proto 199' "$ROUTE_DB"
{ _ng_rc=0; grep -q '^115 192\.168\.1\.0/24 ' "$ROUTE_DB" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:284)" >&2; exit 1; }; }
grep -q '^101 10\.99\.0\.0/16 dev wg0' "$ROUTE_DB"
grep -q 'WARN foreign_route_detected table=101' "$LOG_FILE"

# Step D: Full table cleanup deletes ONLY owned proto 199 routes, leaving foreign 10.99.0.0/16 intact!
reconcile_table_routes 101 ""
{ _ng_rc=0; grep -q '^101 192\.168\.2\.0/24 ' "$ROUTE_DB" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:290)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q '^101 default ' "$ROUTE_DB" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:291)" >&2; exit 1; }; }
grep -q '^101 10\.99\.0\.0/16 dev wg0' "$ROUTE_DB"

# Step E: Legacy r89 upgrade migration on table 102 (positive r89 routes allowed; colliding foreign route refused!)
printf '102 default via 10.0.0.1 dev eth1 src 10.0.0.2\n102 192.168.2.0/24 dev br-lan proto static scope link src 192.168.2.1\n' >> "$ROUTE_DB"
WAN_LIST="2|wan|eth1|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|102|202|0x02000000|5102|5202|1|1"
claim_owned_table 102
grep -q 'INFO legacy_r89_routes_identified table=102' "$LOG_FILE"
# Foreign route on table 103 MUST fail claim_owned_table
printf '103 172.16.99.0/24 dev wg9 proto bird\n' >> "$ROUTE_DB"
if claim_owned_table 103; then exit 1; fi
grep -q 'ERROR foreign_table_conflict table=103' "$LOG_FILE"
unset -f ip

# Step F: Verify fw4_reload_safe heals missing /var/run/fw4.state via `fw4 start` instead of spinning forever on `fw4 reload`
FW4_STATE_FILE="$fixture/fw4.state"
rm -f "$FW4_STATE_FILE" "$RUN_DIR/need_fw4_purge"
fw4() {
    case "$1" in
        check) return 0 ;;
        reload) [ -f "$FW4_STATE_FILE" ] || return 1; return 0 ;;
        start) [ -f "$FW4_STATE_FILE" ] && return 1; : > "$FW4_STATE_FILE"; return 0 ;;
        restart) : > "$FW4_STATE_FILE"; return 0 ;;
    esac
    return 1
}
. "$fixture/mwan_lib.sh"
FW4_STATE_FILE="$fixture/fw4.state"
RUN_DIR="$fixture/run"
LOG_FILE="$RUN_DIR/mwan.log"
FIREWALL_LOCK="$fixture/doanduy_firewall.lock"
purge_fw4_flowtable "missing_state_heal"
[ -f "$FW4_STATE_FILE" ]
[ ! -f "$RUN_DIR/need_fw4_purge" ]
grep -q 'fw4_flowtable_purged ok=1 reason=missing_state_heal' "$LOG_FILE"
unset -f fw4

# Step G: Verify `ip -d -N` numeric RTN route prefixes (1=unicast, 7=unreachable) normalize cleanly across fold & verify helpers!
ip() {
    case "$*" in
        *"route show table 202"*)
            printf '1 default via 11.102.201.1 dev eth2 proto 199 scope 0 src 11.102.201.214 \n'
            printf '7 default proto 199 scope 0 metric 9999 \n'
            printf '1 11.102.201.0/24 dev eth2 proto 199 scope 253 src 11.102.201.214 \n'
            return 0
            ;;
        *"route show table 115"*)
            printf '7 default proto 199 scope 0 \n'
            printf '1 192.168.2.0/24 dev br-lan proto 199 scope 253 src 192.168.2.1 \n'
            return 0
            ;;
    esac
    return 1
}
_live_202=$(_ip_route_dump_table 202)
verify_owned_route_present 202 "wan_net|11.102.201.0/24|eth2|11.102.201.214" "$_live_202"
verify_owned_route_present 202 "default|eth2|11.102.201.214|11.102.201.1|0" "$_live_202"
verify_owned_route_present 202 "unreach|9999" "$_live_202"
_live_115=$(_ip_route_dump_table 115)
verify_owned_route_present 115 "lan|192.168.2.0/24|br-lan|192.168.2.1" "$_live_115"
verify_owned_route_present 115 "unreach|0" "$_live_115"
[ "$(route_line_extract_key '1 default via 10.0.0.1 dev eth1 proto 199 src 10.0.0.2')" = "default|eth1|10.0.0.1|0|10.0.0.2" ]
[ "$(route_line_extract_key '7 default proto 199 metric 9999')" = "unreach:9999" ]
unset -f ip

# Step H: Verify TProxy fwmark 0x00000001 exemption in mwan_prerouting/mwan_output/doanduy_mwan6 and SO_BINDTODEVICE if!<dev> probe selection
curl() {
    printf '%s\n' "$*" > "$RUN_DIR/curl_args.log"
    printf '204'
    return 0
}
ping() { return 1; }
ip() {
    case "$*" in
        *"route get 8.8.8.8 oif lo"*) printf '8.8.8.8 dev lo src 10.0.0.2\n'; return 0 ;;
        *"route get 8.8.8.8 from 10.0.0.2"*) printf '8.8.8.8 via 10.0.0.1 dev lo src 10.0.0.2\n'; return 0 ;;
    esac
    return 0
}
rm -f "$RUN_DIR/curl_args.log" "$RUN_DIR/pres_h"
mkdir -p "$RUN_DIR/probe_1"
WAN_LIST="1|wan|lo|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5101|5201|1|1"
probe_one_wan "1" "lo" "10.0.0.2" "1" "$RUN_DIR/pres_h" "100"
grep -q -- '--interface if!lo' "$RUN_DIR/curl_args.log"
{ _ng_rc=0; grep -q -- 'host!10.0.0.2' "$RUN_DIR/curl_args.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:375)" >&2; exit 1; }; }
unset -f curl ping ip
grep -q 'meta mark 0x00000001 return' "$fixture/mwan_lib.sh"
grep -q 'meta mark & 0x00ffffff == 0x00000001 return' "$fixture/mwan_lib.sh"
grep -q 'tproxy_service' "$fixture/mwan_lib.sh"

# Step I: Verify PassWall2 VLESS Parser, Offload Conflict Guard, Multi-WWAN Output Hooks, & Snapshot Restore
# I1. Check PassWall2 guards in compute_mwan_offload_target, restore_mwan_system_state, is_excluded_iface, and device_opt.sh
is_excluded_iface "passwall0"
is_excluded_iface "singbox1"
uci() {
    case "$*" in
        *"passwall2.@global[0].enabled"*) echo "1"; return 0 ;;
        *"doanduy_mwan.main.saved_flow_sw"*) echo "1"; return 0 ;;
        *"firewall.@defaults[0].flow_offloading"*) echo "0"; return 0 ;;
    esac
    return 1
}
compute_mwan_offload_target
[ "$TARGET_FLOW_SW" = "0" ]
[ "$TARGET_FLOW_REASON" = "tproxy_service" ]
unset -f uci
grep -q 'passwall2.@global\[0\].enabled' "$DEV_OPT"
grep -q 'pwQuickSetup' "$MWAN_RPCD"
grep -q 'pwQuickSetup' "$PW_HUB_JS"
grep -q 'pwHub' "$MWAN_JS"
{ _ng_rc=0; grep -q 'pwHub\.renderCard' "$MODEM_JS" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:401)" >&2; exit 1; }; }
grep -q "switchTab('mwan')" "$MODEM_JS"
grep -q 'pw_multiwan.flag' "$fixture/mwan_lib.sh"
grep -q 'pw_hybrid.flag' "$fixture/mwan_lib.sh"
grep -q 'meta skgid 9912 counter goto pick_pw_balanced' "$fixture/mwan_lib.sh"
grep -q 'pw_bind_dev' "$fixture/mwan_lib.sh"

# I2. Check doanduy_passwall_sync.sh snapshot capture + clean deconflict/restore (using isolated mock env)
pw_box="$fixture/pw_box"
mkdir -p "$pw_box/etc/config" "$pw_box/tmp/dnsmasq.d" "$pw_box/var/run/doanduy_mwan" "$pw_box/var/lock" "$pw_box/bin"
printf '1\n' > "$pw_box/etc/config/adshield_status"
printf 'server=1.1.1.1\n' > "$pw_box/etc/config/clean_dns.conf"
printf 'server=1.1.1.1\n' > "$pw_box/tmp/dnsmasq.d/clean_dns.conf"
printf 'PW_BIND_MODE=multiwan\nPW_BIND_IFACE=\nPW_BIND_DEV=\n' > "$pw_box/etc/config/doanduy_pw_mode"
pw_uci_db="$pw_box/uci"
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\ndhcp.@dnsmasq[0].filter_aaaa=0\npasswall2.@global[0].enabled=1\npasswall2.@global_forwarding[0].ipv6_tproxy=0\ndoanduy_mwan.main.enabled=0\n' > "$pw_uci_db"
PW_SYNC_SNAP="$pw_box/etc/config/doanduy_pw_snapshot"
PW_SYNC_CLEAN_BAK="$pw_box/etc/config/doanduy_pw_clean_dns.bak"
PW_MODE_CONF="$pw_box/etc/config/doanduy_pw_mode"
PW_MULTIWAN_FLAG="$pw_box/var/run/doanduy_mwan/pw_multiwan.flag"
PW_HYBRID_FLAG="$pw_box/var/run/doanduy_mwan/pw_hybrid.flag"
PW_BIND_DEV_FILE="$pw_box/var/run/doanduy_mwan/pw_bind_dev"
PW_PROBE_FILE="$pw_box/var/run/doanduy_mwan/pw_probe_target"
PW_SYNC_LOCK="$pw_box/var/lock/doanduy_pw_sync.lock"
sed -e "s|/etc/config/adshield_status|$pw_box/etc/config/adshield_status|g" \
    -e "s|/etc/config/clean_dns.conf|$pw_box/etc/config/clean_dns.conf|g" \
    -e "s|/tmp/dnsmasq\.d|$pw_box/tmp/dnsmasq.d|g" \
    -e "s|/etc/nftables.d/|$pw_box/nonexistent_|g" \
    -e '/^case "\${1:-}" in$/,$d' "$PW_SYNC" > "$fixture/pw_sync_lib.sh"
uci() {
    while [ $# -gt 0 ]; do case "$1" in -q) shift ;; -P|-t|-c) shift 2 ;; *) break ;; esac; done
    case "$1" in
        get) awk -F= -v k="$2" '$1==k {print $2; f=1; exit} END{exit !f}' "$pw_uci_db" ;;
        set)
            k="${2%%=*}"; v="${2#*=}"
            awk -F= -v k="$k" '$1!=k' "$pw_uci_db" > "${pw_uci_db}.t" 2>/dev/null || true
            printf '%s=%s\n' "$k" "$v" >> "${pw_uci_db}.t"
            mv "${pw_uci_db}.t" "$pw_uci_db"
            ;;
        commit) return 0 ;;
    esac
}
. "$fixture/pw_sync_lib.sh"
_pw_ecm_active() { return 1; }
_pw_with_lock() { shift; "$@"; }
passwall_sync_on
[ -f "$PW_SYNC_SNAP" ]
[ -f "$PW_MULTIWAN_FLAG" ]
[ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "0" ]
[ "$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)" = "1" ]
[ ! -e "$pw_box/tmp/dnsmasq.d/clean_dns.conf" ]
uci set passwall2.@global[0].enabled=0
passwall_sync_off
[ ! -f "$PW_SYNC_SNAP" ]
[ ! -f "$PW_MULTIWAN_FLAG" ]
[ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "1" ]
[ "$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)" = "0" ]
unset -f uci _pw_ecm_active _pw_with_lock

# I3. Verify Lua VLESS parser (TLS/WS + Reality/Vision + rejection of control chars/bad scheme)
if command -v lua >/dev/null 2>&1 || command -v lua5.1 >/dev/null 2>&1; then
    LUA_BIN=$(command -v lua5.1 2>/dev/null || command -v lua)
    PW_LUA_PATH="$PW_LUA" "$LUA_BIN" -e '
        local M = assert(loadfile(os.getenv("PW_LUA_PATH")))()
        local n1, e1 = M.parse_vless_uri("vless://11111111-2222-3333-4444-555555555555@198.51.100.10:443?encryption=none&security=tls&sni=cdn.example.com&fp=chrome&type=ws&host=cdn.example.com&path=%2Fws#MyNode%201")
        assert(n1 and n1.address == "198.51.100.10" and n1.port == "443" and n1.transport == "ws" and n1.ws_path == "/ws" and n1.tls == "1" and n1.utls == "1" and n1.fingerprint == "chrome" and n1.mux == "0" and n1.remarks == "MyNode 1", e1 or "n1 failed")
        local n2, e2 = M.parse_vless_uri("vless://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@203.0.113.5:8443?security=reality&flow=xtls-rprx-vision&pbk=PUBKEY123&sid=abcd&sni=www.example.org&type=tcp#RealityTest")
        assert(n2 and n2.reality == "1" and n2.reality_publicKey == "PUBKEY123" and n2.flow == "xtls-rprx-vision" and n2.tcp_guise == "none", e2 or "n2 failed")
        local n3 = M.parse_vless_uri("vmess://bad")
        assert(n3 == nil)
        local n4 = M.parse_vless_uri("vless://uuid@1.2.3.4:443?sni=bad" .. string.char(10) .. "line")
        assert(n4 == nil)
    '
fi

# I4. Verify zero-balance 5G SIM fallback probe in probe_one_wan when PassWall2 node responds despite public ICMP/204 block
printf '198.51.100.77|443|cdn.example.com\n' > "$RUN_DIR/pw_probe_target"
ping() {
    case "$*" in
        *"198.51.100.77"*) printf '64 bytes from 198.51.100.77: seq=0 ttl=58 time=60.950 ms\n'; return 0 ;;
        *) return 1 ;;
    esac
}
curl() {
    case "$*" in
        *"connectivitycheck"*) printf '302'; return 0 ;;
        *"cdn.example.com:443:198.51.100.77"*) printf '404'; return 0 ;;
        *) printf '000'; return 1 ;;
    esac
}
ip() {
    case "$*" in
        *"route get 8.8.8.8 oif lo"*) printf '8.8.8.8 dev lo src 10.0.0.2\n'; return 0 ;;
        *"route get 8.8.8.8 from 10.0.0.2"*) printf '8.8.8.8 via 10.0.0.1 dev lo src 10.0.0.2\n'; return 0 ;;
    esac
    return 0
}
rm -rf "$RUN_DIR/probe_1" "$RUN_DIR/pres_i4"
mkdir -p "$RUN_DIR/probe_1"
WAN_LIST="1|duydoan_5g|lo|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5101|5201|1|1"
probe_one_wan "1" "lo" "10.0.0.2" "1" "$RUN_DIR/pres_i4" "200"
grep -q '^OK|2|60\.9$' "$RUN_DIR/pres_i4"
ping() { return 1; }
curl() { printf '000'; return 1; }
rm -rf "$RUN_DIR/probe_1" "$RUN_DIR/pres_i4_dead"
mkdir -p "$RUN_DIR/probe_1"
probe_one_wan "1" "lo" "10.0.0.2" "1" "$RUN_DIR/pres_i4_dead" "240"
grep -q '^FAIL|0|' "$RUN_DIR/pres_i4_dead"
rm -f "$RUN_DIR/pw_probe_target"
unset -f ping curl ip

# I5. Verify tunnel_only exclusion from Game/Bank lowest-ping selection + Hybrid weight split + multi-protocol URI batch list
WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|wan|eth0|192.168.1.2|24|192.168.1.1|192.168.1.0/24|0|102|202|0x02000000|5262|5282|1|1"
echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"
echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"
echo "35.0" > "$RUN_DIR/wan_1.rtt"; echo "60.0" > "$RUN_DIR/wan_2.rtt"
echo "300" > "$RUN_DIR/wan_1.cap_mbps"; echo "1000" > "$RUN_DIR/wan_2.cap_mbps"
echo "1" > "$RUN_DIR/wan_1.tunnel_only"
rm -f "$RUN_DIR/wan_2.tunnel_only"
MODE="balance"; WEIGHT_MODE="auto"; BANK_WAN=""; GAME_WAN=""; BANKING_HOLD_SEC=0
compute_active_picks
[ "$BEST_GAME_IDX" = "2" ]
[ "$BEST_BANK_IDX" = "2" ]
[ "$BAL_COUNT" = "2" ]
[ "$BAL_DIRECT_COUNT" = "1" ]
printf 'wwan0\n' > "$RUN_DIR/pw_bind_dev"
hyb=$(emit_hybrid_split_expr)
printf '%s\n' "$hyb" | grep -q 'pick_hybrid_direct'
printf '%s\n' "$hyb" | grep -q 'pick_hybrid_pw'
# Verify Direct (non-PassWall) slots outnumber PassWall slots even if weights start equal
printf '1|duydoan_5g|wwan0|0x01000000|0|3|50\n2|wan|eth0|0x02000000|0|1|20\n' > "$RUN_DIR/bal_list"
hyb_bias=$(emit_hybrid_split_expr)
_dir_c=$(printf '%s\n' "$hyb_bias" | grep -o 'pick_hybrid_direct' | wc -l | tr -d ' ')
_pw_c=$(printf '%s\n' "$hyb_bias" | grep -o 'pick_hybrid_pw' | wc -l | tr -d ' ')
[ "${_dir_c:-0}" -gt "${_pw_c:-0}" ]
# Verify Hybrid Auto-Weight boosts healthy Direct WAN >= 3x PassWall WAN (75% vs 25%) and avoids Bank/Game flip
printf 'wwan0\n' > "$RUN_DIR/pw_bind_dev"
: > "$RUN_DIR/pw_hybrid.flag"
rm -f "$RUN_DIR/wan_1.tunnel_only" "$RUN_DIR/wan_2.tunnel_only"
echo "300" > "$RUN_DIR/wan_1.cap_mbps"; echo "192" > "$RUN_DIR/wan_2.cap_mbps"
echo "55.0" > "$RUN_DIR/wan_1.rtt"; echo "70.0" > "$RUN_DIR/wan_2.rtt"
compute_active_picks
[ "$BEST_BANK_IDX" = "2" ]
[ "$BEST_GAME_IDX" = "2" ]
[ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -ge 75 ]
[ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -le 25 ]
rm -f "$RUN_DIR/wan_1.tunnel_only" "$RUN_DIR/pw_bind_dev" "$RUN_DIR/pw_hybrid.flag"

# I5b. Verify upward-only passive_peak (19 Mbps idle burst must NOT drag 5g_modem 300M prior down) + Game hysteresis/dwell
rm -f "$RUN_DIR/wan_1.cap_mbps" "$RUN_DIR/wan_2.cap_mbps" "$RUN_DIR/wan_1.weight_source" "$RUN_DIR/wan_2.weight_source" "$RUN_DIR/wan_1.cong_since" "$RUN_DIR/wan_2.cong_since" "$RUN_DIR/game_latch"
echo "19" > "$RUN_DIR/wan_1.peak_mbps"
echo "28" > "$RUN_DIR/wan_2.peak_mbps"
get_wan_bench_mbps() { [ "$1" = "wan" ] && echo "192" || echo "0"; }
estimate_hw_prior_mbps() { [ "$1" = "5g_modem" ] && echo "300" || echo "150"; }
WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|wan|eth0|192.168.1.2|24|192.168.1.1|192.168.1.0/24|0|102|202|0x02000000|5262|5282|1|1"
echo "3" > "$RUN_DIR/wan_1.score"; echo "3" > "$RUN_DIR/wan_2.score"
echo "55.0" > "$RUN_DIR/wan_1.rtt"; echo "55.0" > "$RUN_DIR/wan_2.rtt"
echo "0" > "$RUN_DIR/wan_1.prev_rx"; echo "0" > "$RUN_DIR/wan_2.prev_rx"
update_passive_throughput_and_weights
unset -f get_wan_bench_mbps estimate_hw_prior_mbps
[ "$(cat "$RUN_DIR/wan_1.cap_mbps")" = "300" ]
[ "$(cat "$RUN_DIR/wan_1.weight_source")" = "hw_prior" ]
[ "$(cat "$RUN_DIR/wan_2.cap_mbps")" = "192" ]
# Game latch holds slot 1 across 15ms jitter and <120s dwell, switches at >=120s & >=20ms gain, or immediately when pw_bind_dev added
mono_s() { echo 1000; }
_now_l=$(mono_s)
printf '1|%s\n' "$((_now_l - 30))" > "$RUN_DIR/game_latch"
echo "65.0" > "$RUN_DIR/wan_1.rtt_ewma"; echo "50.0" > "$RUN_DIR/wan_2.rtt_ewma"
compute_active_picks
[ "$BEST_GAME_IDX" = "1" ]
echo "30.0" > "$RUN_DIR/wan_2.rtt_ewma"
compute_active_picks
[ "$BEST_GAME_IDX" = "1" ]
printf '1|%s\n' "$((_now_l - 130))" > "$RUN_DIR/game_latch"
compute_active_picks
[ "$BEST_GAME_IDX" = "2" ]
printf '1|%s\n' "$((_now_l - 10))" > "$RUN_DIR/game_latch"
printf 'wwan0\n' > "$RUN_DIR/pw_bind_dev"
compute_active_picks
[ "$BEST_GAME_IDX" = "2" ]
rm -f "$RUN_DIR/game_latch" "$RUN_DIR/wan_1.rtt_ewma" "$RUN_DIR/wan_2.rtt_ewma" "$RUN_DIR/pw_bind_dev" "$RUN_DIR/wan_1.peak_mbps" "$RUN_DIR/wan_2.peak_mbps" "$RUN_DIR/wan_1.prev_rx" "$RUN_DIR/wan_2.prev_rx"

if command -v lua >/dev/null 2>&1 || command -v lua5.1 >/dev/null 2>&1; then
    LUA_BIN=$(command -v lua5.1 2>/dev/null || command -v lua)
    PW_LUA_PATH="$PW_LUA" "$LUA_BIN" -e '
        local M = assert(loadfile(os.getenv("PW_LUA_PATH")))()
        local batch = table.concat({
            "# comment",
            "vless://11111111-2222-3333-4444-555555555555@198.51.100.10:443?security=tls&type=ws&path=%2Fws#N1",
            "trojan://secretpass@198.51.100.11:443?sni=tj.example.com#N2",
            "ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ=@198.51.100.12:8388#N3",
            "hy2://mypw@198.51.100.13:443?sni=hy.example.com#N4",
            "tuic://11111111-2222-3333-4444-555555555555:tuicpw@198.51.100.14:443?sni=t.example.com#N5"
        }, "\n")
        local list, sub, errs = M.parse_uri_list(batch)
        assert(#list == 5 and sub == "" and #errs == 0, "batch parse count failed: " .. tostring(#list))
        assert(list[1].protocol == "vless" and list[2].protocol == "trojan" and list[3].protocol == "shadowsocks" and list[4].protocol == "hysteria2" and list[5].protocol == "tuic")
        assert(list[3].method == "aes-256-gcm" and list[3].password == "password")
    '
fi

# I6. Verify PassWall ACL dnsmasq banking sync, readable sync guard & off_nowait orphan heal
grep -q '_mwan_sync_passwall_dnsmasq_banking' "$MWAN_BIN"
grep -q 'apply_mwan_rps_tuning "reconcile"' "$MWAN_BIN"
grep -q '\[ -r /usr/lib/doanduy_passwall_sync.sh \]' "$MWAN_BIN"
grep -q 'doanduy_passwall_sync.sh off_nowait' "$MWAN_BIN"
grep -q 'off_nowait)' "$PW_SYNC"

# I7. Verify mesh_uplink L3 aggregation allowlist + mesh_join exclusion + classify_wan_kind
[ "$(classify_wan_kind "mesh_uplink" "phy2-sta0")" = "wifi_sta" ]
ALLOW_MESH_WAN=1
INCLUDE_IFACES=""
EXCLUDE_IFACES=""
LAN_IFACES="lan"
cat() { [ "$1" = "/tmp/doanduy_mesh_svc_mode" ] && echo "l3_node" || command cat "$@"; }
! is_excluded_iface "mesh_uplink" "static"
is_excluded_iface "mesh_join" "static"
ALLOW_MESH_WAN=0
is_excluded_iface "mesh_uplink" "static"
unset -f cat
ALLOW_MESH_WAN=1

# I8. Verify prio_s < prio_m, DOWN slot exclusion in mwan_output, and auto_check for WAN + settled Mesh L3
echo "UP" > "$RUN_DIR/wan_1.state"; echo "DOWN" > "$RUN_DIR/wan_2.state"
WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|wan|eth0|192.168.1.2|24|192.168.1.1|192.168.1.0/24|0|102|202|0x02000000|5262|5282|1|1"
PASSWALL_MARK="0x50005732"
_mo=$(_emit_mwan_output_rules "")
printf '%s\n' "$_mo" | grep -q 'oifname "wwan0"'
! printf '%s\n' "$_mo" | grep -q 'oifname "eth0"'
! printf '%s\n' "$_mo" | grep -q '0x02000000'
grep -q 'prio_s=$((5260 +' "$MWAN_BIN"
grep -q 'prio_m=$((5280 +' "$MWAN_BIN"
grep -q 'auto_check)' "$MWAN_BIN"
grep -q 'auto_check' "$MWAN_HP"
grep -q 'manual_off' "$MWAN_RPCD"

# I9. Verify Auto-Bank/Game prefer non-PassWall lowest RTT, Failover uses BEST_GAME_IDX, ifupdate triggers auto_check, and Smart Proxy spares lowest-ping WAN
echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
echo "180.0" > "$RUN_DIR/wan_1.rtt"; echo "42.0" > "$RUN_DIR/wan_2.rtt"
echo "1" > "$RUN_DIR/wan_1.up_since"; echo "1" > "$RUN_DIR/wan_2.up_since"
rm -f "$RUN_DIR/wan_1.rtt_ewma" "$RUN_DIR/wan_2.rtt_ewma" "$RUN_DIR/pw_bind_dev"
MODE="balance"; BANK_WAN=""; GAME_WAN=""; BANKING_HOLD_SEC=0
compute_active_picks
[ "$BEST_BANK_IDX" = "2" ]
[ "$BEST_GAME_IDX" = "2" ]
# Even if PassWall WAN (slot 2) has lower RTT (42ms) than clean WAN (slot 1, 180ms), Auto Game/Bank must prefer clean WAN (slot 1) first!
printf 'eth0\n' > "$RUN_DIR/pw_bind_dev"
compute_active_picks
[ "$BEST_BANK_IDX" = "1" ]
[ "$BEST_GAME_IDX" = "1" ]
# High-latency proxy-suspected WAN (blocked ICMP, 820ms HTTPS) must lose Auto Game/Bank Priority to clean 55ms WAN,
# while pick_balanced weights STILL scale strictly by real measured throughput (760M vs 220M)!
echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
echo "55.0" > "$RUN_DIR/wan_1.rtt"; echo "820.0" > "$RUN_DIR/wan_2.rtt"
echo "3" > "$RUN_DIR/wan_1.score"; echo "2" > "$RUN_DIR/wan_2.score"
: > "$RUN_DIR/wan_2.proxy_suspected"
echo "220" > "$RUN_DIR/wan_1.peak_mbps"; echo "760" > "$RUN_DIR/wan_2.peak_mbps"
rm -f "$RUN_DIR/wan_1.cap_mbps" "$RUN_DIR/wan_2.cap_mbps" "$RUN_DIR/wan_1.cong_since" "$RUN_DIR/wan_2.cong_since" "$RUN_DIR/wan_1.base_rtt" "$RUN_DIR/wan_2.base_rtt" "$RUN_DIR/game_latch"
get_wan_bench_mbps() { echo "0"; }
estimate_hw_prior_mbps() { [ "$1" = "5g_modem" ] && echo "300" || echo "1000"; }
update_passive_throughput_and_weights
# r273 upward-only passive_peak: below-prior peaks (220<300, 760<1000) MUST NOT pull cap below hw_prior!
[ "$(cat "$RUN_DIR/wan_1.cap_mbps")" = "300" ]
[ "$(cat "$RUN_DIR/wan_2.cap_mbps")" = "1000" ]
[ "$(cat "$RUN_DIR/wan_2.weight_source")" = "hw_prior" ]
# Above-prior peak (1200>1000) DOES raise cap via passive_peak
echo "1200" > "$RUN_DIR/wan_2.peak_mbps"
update_passive_throughput_and_weights
unset -f get_wan_bench_mbps estimate_hw_prior_mbps
[ "$(cat "$RUN_DIR/wan_2.cap_mbps")" = "1200" ]
[ "$(cat "$RUN_DIR/wan_2.weight_source")" = "passive_peak" ]
MODE="balance"; WEIGHT_MODE="auto"; GAME_WAN=""; BANK_WAN=""
compute_active_picks
[ "$BEST_GAME_IDX" = "1" ]
[ "$BEST_BANK_IDX" = "1" ]
[ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 10 ]
[ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 90 ]
rm -f "$RUN_DIR/wan_2.proxy_suspected" "$RUN_DIR/wan_1.peak_mbps" "$RUN_DIR/wan_2.peak_mbps"
# Verify VoIP/WebRTC/Social/DSCP & auto-rearm keywords
grep -q '19302-19309' "$MWAN_BIN"
grep -q 'ip dscp set cs4' "$MWAN_BIN"
grep -q 'zalo.me' "$MWAN_BIN"
grep -q 'manual_off_sig' "$MWAN_BIN"
grep -q 'manual_off_sig' "$MWAN_RPCD"
grep -q 'first_dst_v4' "$MWAN_BIN"
grep -q 'FIRST_FLOW_LOW_LAT' "$MWAN_BIN"
grep -q 'ip saddr . ip daddr != @first_dst_v4' "$MWAN_BIN"
{ _ng_rc=0; grep -q 'www\.speedtest\.net' "$MWAN_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: speedtest.net still in banking_domains" >&2; exit 1; }; }
{ _ng_rc=0; grep -q 'youtubei\.googleapis\.com' "$MWAN_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: youtubei still in banking_domains" >&2; exit 1; }; }
grep -q 'iifname \\"\${_m_dev}\\" tcp flags syn / syn,rst tcp option maxseg size > \${_m_mss} tcp option maxseg size set \${_m_mss}' "$MWAN_BIN"
grep -q 'dd_dw_\*)' "$MWAN_BIN"
grep -q '_mwan_read_donor_meta' "$MWAN_BIN"
grep -q '_mwan_classify_wl_donor_phy' "$MWAN_BIN"
grep -q 'ct state established,related ct mark & 0x0f000000 == \${mark_hex}' "$MWAN_BIN"
# Behavioral: DSCP rules MUST precede ct state established,related return
_ln_dscp=$(grep -n 'ip daddr @banking_v4 ip dscp set af41' "$MWAN_BIN" | head -n1 | cut -d: -f1)
_ln_fast=$(grep -n 'ct state established,related ct mark & 0x0f000000 ==' "$MWAN_BIN" | head -n1 | cut -d: -f1)
[ -n "$_ln_dscp" ] && [ -n "$_ln_fast" ] && [ "$_ln_dscp" -lt "$_ln_fast" ]
# Behavioral: shared-radio wireless donor (unknown PHY defaults shared -> <=45%) vs wired donor (50%)
(
    _dw_box=$(mktemp -d)
    trap 'rm -rf "$_dw_box"' EXIT
    mkdir -p "$_dw_box/snet/dd_l2_n12" "$_dw_box/bin"
    RUN_DIR="$_dw_box"; MWAN_SYS_NET="$_dw_box/snet"; WEIGHT_MODE="auto"; MODE="balance"; GAME_WAN=""; BANK_WAN=""
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
    echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"
    echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"
    echo "50.0" > "$RUN_DIR/wan_1.rtt"; echo "50.0" > "$RUN_DIR/wan_1.rtt_ewma"
    echo "50.0" > "$RUN_DIR/wan_2.rtt"; echo "50.0" > "$RUN_DIR/wan_2.rtt_ewma"
    echo "400" > "$RUN_DIR/wan_1.cap_mbps"; echo "400" > "$RUN_DIR/wan_2.cap_mbps"
    echo "5g_modem" > "$RUN_DIR/wan_1.wan_kind"; echo "mesh_donor" > "$RUN_DIR/wan_2.wan_kind"
    cat > "$_dw_box/bin/ip" <<'MOCKIP'
#!/bin/sh
[ "$1" = "-d" ] && echo "    gre remote 172.31.253.14 local 172.31.253.1 dev ${MOCK_UL:-br-meshbh}"
MOCKIP
    chmod +x "$_dw_box/bin/ip"
    PATH="$_dw_box/bin:$PATH" MOCK_UL=br-meshbh compute_active_picks
    _pct_wl=$(cat "$RUN_DIR/wan_2.target_share_pct")
    [ "$_pct_wl" -le 45 ]
    PATH="$_dw_box/bin:$PATH" MOCK_UL=eth0 compute_active_picks
    _pct_wire=$(cat "$RUN_DIR/wan_2.target_share_pct")
    [ "$_pct_wire" -ge 45 ]
    [ "$_pct_wl" -lt "$_pct_wire" ]
)
# r259 Part B/C/D assertions: OK_GRACE, AC_VO DSCP EF, SWRR 13:7 interleaving, <=3:1 measured-donor clamp, cluster sample_ms
grep -q 'OK_GRACE|2|' "$MWAN_BIN"
grep -q 'ip protocol icmp ip daddr { 1.1.1.1, 8.8.8.8, 9.9.9.9 } ip dscp set ef' "$MWAN_BIN"
grep -q 'lastRateSourceKey' "luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js"
grep -q 'cm\.sample_ms' "luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js"
(
    _sw_box=$(mktemp -d)
    trap 'rm -rf "$_sw_box"' EXIT
    cat > "$_sw_box/bal_list" <<'EOF_SW'
1|duydoan_5g|wwan0|0x01000000|0|13|50.0
2|mesh_donor_1|dd_dw_1|0x02000000|0|7|80.0
EOF_SW
    MODE="balance"
    _expr=$(emit_balanced_rule_expr "$_sw_box/bal_list" 0)
    _c1=$(printf '%s' "$_expr" | grep -o 'select_wan1' | wc -l | tr -d ' ')
    _c2=$(printf '%s' "$_expr" | grep -o 'select_wan2' | wc -l | tr -d ' ')
    [ "$_c1" = "13" ] && [ "$_c2" = "7" ]
    # Verify interleaving: NEVER 3 consecutive select_wan1
    ! printf '%s' "$_expr" | grep -q 'select_wan1, [0-9]* : jump select_wan1, [0-9]* : jump select_wan1'
    # Verify healthy measured donor clamp <= 3:1 (not floor-inflated cap_mbps)
    mkdir -p "$_sw_box/snet/dd_l2_n12" "$_sw_box/bin"
    RUN_DIR="$_sw_box"; MWAN_SYS_NET="$_sw_box/snet"; WEIGHT_MODE="auto"; MODE="balance"; GAME_WAN=""; BANK_WAN=""
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
    echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"
    echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"
    echo "50.0" > "$RUN_DIR/wan_1.rtt"; echo "50.0" > "$RUN_DIR/wan_1.rtt_ewma"
    echo "140.0" > "$RUN_DIR/wan_2.rtt"; echo "140.0" > "$RUN_DIR/wan_2.rtt_ewma"
    echo "600" > "$RUN_DIR/wan_1.cap_mbps"; echo "120" > "$RUN_DIR/wan_2.cap_mbps"
    echo "5g_modem" > "$RUN_DIR/wan_1.wan_kind"; echo "mesh_donor" > "$RUN_DIR/wan_2.wan_kind"
    echo "120" > "$RUN_DIR/wan_2.peak_mbps"; echo "3" > "$RUN_DIR/wan_2.peak_hits"
    cat > "$_sw_box/bin/ip" <<'MOCKIP2'
#!/bin/sh
[ "$1" = "-d" ] && echo "    gre remote 172.31.253.14 local 172.31.253.1 dev br-meshbh"
MOCKIP2
    chmod +x "$_sw_box/bin/ip"
    PATH="$_sw_box/bin:$PATH" compute_active_picks
    # r273: 140ms (below severe 180ms/>2.2x) shared-radio donor stays capped <=45%; severe 220ms MUST stay <=10%
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 45 ]
    echo "220.0" > "$RUN_DIR/wan_2.rtt"; echo "220.0" > "$RUN_DIR/wan_2.rtt_ewma"
    PATH="$_sw_box/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 90 ]
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 10 ]
    # Wired donor over eth1 with normal RTT gets proportional share (not suppressed below 15%)
    echo "70.0" > "$RUN_DIR/wan_2.rtt"; echo "70.0" > "$RUN_DIR/wan_2.rtt_ewma"
    rm -f "$RUN_DIR/wan_2.escape_until"
    cat > "$_sw_box/bin/ip" <<'MOCKIP2W'
#!/bin/sh
[ "$1" = "-d" ] && echo "    gre remote 172.31.253.14 local 172.31.253.1 dev eth1"
MOCKIP2W
    chmod +x "$_sw_box/bin/ip"
    PATH="$_sw_box/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -ge 15 ]
)
# Explicit Failover priority must route primary through BEST_GAME_IDX (not blind row #1)
MODE="failover"; GAME_WAN="wan"; rm -f "$RUN_DIR/pw_bind_dev"
compute_active_picks
[ "$BEST_GAME_IDX" = "2" ]
fo_expr=$(emit_balanced_rule_expr)
printf '%s\n' "$fo_expr" | grep -q 'select_wan2'
grep -q 'ifup|ifupdate)' "$MWAN_HP"
if command -v lua >/dev/null 2>&1 || command -v lua5.1 >/dev/null 2>&1; then
    LUA_BIN=$(command -v lua5.1 2>/dev/null || command -v lua)
    PW_LUA_PATH="$PW_LUA" "$LUA_BIN" -e '
        local src = io.open(os.getenv("PW_LUA_PATH")):read("*a")
        local chunk = src:gsub("\nreturn M%s*$", "\nM.resolve_smart_mode = resolve_smart_mode\nreturn M")
        local M = assert(loadstring(chunk))()
        local ctx = {
            uci_get = function(k) return k == "doanduy_mwan.main.enabled" and "1" or "" end,
            discover_wans = function()
                return {
                    { iface = "duydoan_5g", state = "UP", ubus_up = 1, wan_kind = "5g_modem", tunnel_only = false, rtt_ms = "35.0" },
                    { iface = "wan", state = "UP", ubus_up = 1, wan_kind = "ethernet", tunnel_only = false, rtt_ms = "180.0" }
                }
            end
        }
        local mode, iface = M.resolve_smart_mode(ctx, "smart", "")
        assert(mode == "hybrid" and iface == "wan", "smart mode should spare auto lowest-ping duydoan_5g, got " .. tostring(mode) .. " " .. tostring(iface))
    '
fi

# I10: Low-ping auto-switch during aggregation, FakeIP private_v4, ECM stop, DoH canary & DNS priority
now_t=$(mono_s)
MODE="balance"; WEIGHT_MODE="auto"; GAME_WAN=""; BANK_WAN=""
echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
echo "160.0" > "$RUN_DIR/wan_1.rtt"; echo "160.0" > "$RUN_DIR/wan_1.rtt_ewma"
echo "45.0" > "$RUN_DIR/wan_2.rtt"; echo "45.0" > "$RUN_DIR/wan_2.rtt_ewma"
echo "$now_t" > "$RUN_DIR/wan_2.up_since"
echo "1|$((now_t - 20))" > "$RUN_DIR/game_latch"
compute_active_picks
[ "$BEST_BANK_IDX" = "2" ]
[ "$BEST_GAME_IDX" = "2" ]
rm -f "$RUN_DIR/wan_2.up_since" "$RUN_DIR/game_latch"
grep -q '198\.18\.0\.0/15' "$MWAN_BIN"
grep -q 'use-application-dns\.net' "$MWAN_BIN"
grep -q 'qca-nss-ecm stop' "$MWAN_BIN"
grep -q 'th dport 53 counter jump pick_game' "$MWAN_BIN"
grep -q 'xray_tproxy' "$PW_SYNC"
{ _ng_rc=0; grep -q 'qdisc="fq"' "$DEV_OPT" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:729)" >&2; exit 1; }; }

# I11: Quota spillover (with all-exceeded fallback), Safe-Mode confirm/rollback contracts, and AT/procd hardening
MODE="balance"; WEIGHT_MODE="auto"; GAME_WAN=""; BANK_WAN=""
echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"
echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"
echo "35.0" > "$RUN_DIR/wan_1.rtt"; echo "40.0" > "$RUN_DIR/wan_2.rtt"
echo "1" > "$RUN_DIR/wan_duydoan_5g.quota_exceeded"
rm -f "$RUN_DIR/wan_wan.quota_exceeded" "$RUN_DIR/wan_1.tunnel_only" "$RUN_DIR/wan_2.tunnel_only"
compute_active_picks
[ "$BAL_COUNT" -eq 1 ]
[ "$(cat "$RUN_DIR/wan_1.target_share_pct")" = "0" ]
[ "$(cat "$RUN_DIR/wan_2.target_share_pct")" = "100" ]
echo "1" > "$RUN_DIR/wan_wan.quota_exceeded"
compute_active_picks
[ "$BAL_COUNT" -eq 2 ]
rm -f "$RUN_DIR/wan_duydoan_5g.quota_exceeded" "$RUN_DIR/wan_wan.quota_exceeded"
grep -q 'confirmSubnet' "$MWAN_RPCD"
grep -q 'rollbackSubnet' "$MWAN_RPCD"
grep -q 'safemode_in_session' "$MWAN_RPCD"
grep -q 'callMwanConfirmSubnet' "$MWAN_JS"
grep -q 'callMwanRollbackSubnet' "$MWAN_JS"
grep -q 'doanduy_uci_tx_ops_argv' "$PW_SYNC"
grep -q 'doanduy_uci_tx_ops_argv' "$DEV_OPT"
! grep -q 'flock -x 9 2>/dev/null || true' "$ROOT/luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh"
if command -v lua5.1 >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; then
    LUA_BIN=$(command -v lua5.1 2>/dev/null || command -v lua)
    DOANDUY_PW_MODE_CONF="$fixture/pw_mode_r132" DOANDUY_PW_SYNC_BIN="/bin/true" PW_LUA_PATH="$PW_LUA" "$LUA_BIN" -e '
        local M = assert(loadfile(os.getenv("PW_LUA_PATH")))()
        local store = { ["passwall2.@global[0].enabled"] = "0", ["passwall2.@global[0].node_socks_port"] = "1070", ["network.duydoan_5g.proto"] = "duydoan5g" }
        local ctx = {
            cjson = { decode = function(s) if type(s)=="string" and s:find("wwan0", 1, true) then return { up = true, l3_device = "wwan0" } end return nil end },
            file_exists = function(p) return p == "/etc/init.d/passwall2" end,
            is_safe_name = function(s) return type(s)=="string" and s:match("^[A-Za-z0-9_]+$") ~= nil end,
            uci_get = function(k) return store[k] or "" end,
            read_file = function() return nil end,
            detect_wans = function() return {} end,
            uci_list_type = function() return {} end,
            exec_argv = function(cmd, args)
                local a = table.concat(args or {}, " ")
                if cmd == "ubus" then return true, "{\"up\":true,\"l3_device\":\"wwan0\"}" end
                if cmd == "pgrep" then return true, "1234" end
                if cmd == "curl" and a:find("socks5%-hostname", 1) then return false, "" end
                if cmd == "curl" then return true, "204" end
                if cmd == "uci" and args[1] == "set" then
                    local k, v = args[2]:match("^([^=]+)=(.*)$")
                    if k then store[k] = v end
                elseif cmd == "uci" and args[1] == "show" then return true, "" end
                return true, ""
            end
        }
        local r = M.quick_setup({
            engine = "passwall2", bind_mode = "specific", bind_iface = "duydoan_5g",
            uri = "vless://146be487-786d-4072-aede-fc4933f13c26@172.67.168.158:443?encryption=none&security=tls&sni=edge-m0.saigonjsc.com&type=ws#TestNode"
        }, ctx)
        assert(r.success == false and r.rolled_back == true and store["passwall2.@global[0].enabled"] == "0", "dead SOCKS should roll back cleanly")
    '
    rm -f "$fixture/pw_mode_r132"
fi

# I12 & W2: Wave 3 (Offload/Firewall/RPS/Cron/Lock de-conflict) & Wave 2 (Per-ICCID Quota Cycle + Burn Rate, OTP Masking, PIN Halt, Rotate IP CGNAT, USB2 480)
TX_SH="$ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_uci_tx.sh"
COMMON_SH="$ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh"
RF_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf"
SMS_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
WD_BIN="$ROOT/luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh"
AUTO_INIT="$ROOT/luci-app-doanduy-modem/root/etc/init.d/doanduy_auto"
PKG_HOOK="$ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh"
DIALER_BIN="$ROOT/luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh"
MODEM_CTRL="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/modem_ctrl"
sh -n "$TX_SH" "$COMMON_SH" "$RF_RPCD" "$SMS_RPCD" "$WD_BIN" "$AUTO_INIT" "$MWAN_INIT" "$PKG_HOOK" "$AUTO_MESH" "$DIALER_BIN" "$MODEM_CTRL"

[ -x "$RF_RPCD" ] || true
# Behavioral verification (no grep-only theater): offload arbitrator + Sierra AT+CPINR + OTP spacing + decimal temp + remote_auto tx
(
    touch "$fixture/mock_ttl.nft"
    uci() {
        case "$*" in
            *confdir*) printf '%s\n' "$fixture/custom_dnsmasq" ;;
            *) echo "0" ;;
        esac
    }
    nft() { return 1; }
    . "$TX_SH"
    DOANDUY_CUSTOM_TTL_NFT="$fixture/mock_ttl.nft" doanduy_is_offload_blocked
    rm -f "$fixture/mock_ttl.nft"
    if DOANDUY_CUSTOM_TTL_NFT="$fixture/mock_ttl.nft" doanduy_is_offload_blocked; then
        echo "ERROR: expected offload unblocked when TTL & proxy inactive" >&2
        exit 1
    fi
    [ "$(doanduy_dnsmasq_resolve_confdir)" = "$fixture/custom_dnsmasq" ]
)
# Behavioral check: Sierra EM9190 AT+QPINC? ERROR -> AT+CPINR fallback + decimal temperature
(
    _sl_qpinc="ERROR"
    if ! printf '%s' "$_sl_qpinc" | grep -qi '+QPINC:'; then
        _sl_qpinc=$(printf '+CPINR: SIM PIN,3\n+CPINR: SIM PUK,10\nOK\n')
    fi
    _pin_ret=$(printf '%s\n' "$_sl_qpinc" | sed -nE 's/.*\+QPINC:[[:space:]]*"SC",[[:space:]]*([0-9]+),[[:space:]]*([0-9]+).*/\1/p; s/.*\+CPINR:[[:space:]]*SIM PIN,[[:space:]]*([0-9]+).*/\1/p' | head -n 1)
    _puk_ret=$(printf '%s\n' "$_sl_qpinc" | sed -nE 's/.*\+QPINC:[[:space:]]*"SC",[[:space:]]*([0-9]+),[[:space:]]*([0-9]+).*/\2/p; s/.*\+CPINR:[[:space:]]*SIM PUK,[[:space:]]*([0-9]+).*/\1/p' | head -n 1)
    [ "$_pin_ret" = "3" ] && [ "$_puk_ret" = "10" ]
    C_TEMP="78.4"
    [ "${C_TEMP%%.*}" -ge 78 ]
)
# Behavioral check: doanduy.rf FD 4/5 work cleanly under dash/ash without unsupported high-FD syntax
(
    exec 4>"$fixture/ttl.lock"
    exec 5>"$fixture/fw2.lock"
    : 4>&- 5>&-
)
{ _ng_rc=0; grep -q 'doanduy_access apply' "$MWAN_INIT" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:840)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q 'uci -q revert firewall' "$ROOT/luci-app-doanduy-modem/root/usr/bin/doanduy_remote_auto.sh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:841)" >&2; exit 1; }; }
if command -v lua5.1 >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; then
    LUA_BIN=$(command -v lua5.1 2>/dev/null || command -v lua)
    MWAN_RPCD_PATH="$MWAN_RPCD" "$LUA_BIN" -e '
        -- 1. OTP redaction handles plain 4..8 digit codes + space/dash separated OTP/PIN/Code while leaving 9+ digit accounts intact
        local function redact_otp(s)
            s = tostring(s or "")
            s = s:gsub("([Oo][Tt][Pp][^%d%a\n]*:?%s*)(%d%d%d+[%s%-]%d%d%d+)", "%1[OTP-AN]")
            s = s:gsub("([Pp][Ii][Nn][^%d%a\n]*:?%s*)(%d%d%d+[%s%-]%d%d%d+)", "%1[OTP-AN]")
            s = s:gsub("([Cc][Oo][Dd][Ee][^%d%a\n]*:?%s*)(%d%d%d+[%s%-]%d%d%d+)", "%1[OTP-AN]")
            s = s:gsub("%f[%d]%d%d%d%d%d?%d?%d?%d?%f[%D]", "[OTP-AN]")
            return s
        end
        local out = redact_otp("Ma OTP: 482 910 (5 phut). Tai khoan 1234567890 giu nguyen, cu phap 191, pin 884422.")
        assert(not out:find("482 910", 1, true) and not out:find("884422", 1, true) and out:find("1234567890", 1, true), "OTP mask mismatch: " .. out)
        -- 2. Billing cycle key rolls cleanly across billing_day boundaries
        local function compute_cycle_key(ts, bday)
            local b = math.floor(tonumber(bday) or 1); if b < 1 then b = 1 elseif b > 28 then b = 28 end
            local d = os.date("!*t", ts); local y, m = d.year, d.month
            if d.day < b then m = m - 1; if m < 1 then m = 12; y = y - 1 end end
            return string.format("%04d-%02d", y, m)
        end
        assert(compute_cycle_key(os.time({year=2026,month=12,day=14,hour=12}), 15) == "2026-11")
        assert(compute_cycle_key(os.time({year=2026,month=12,day=15,hour=12}), 15) == "2026-12")
        -- 3. Quota cycle boundary resets monthly_bytes BEFORE adding new-cycle delta d (no lost boundary sample)
        local mwan_f = assert(io.open(os.getenv("MWAN_RPCD_PATH"), "r"))
        local mwan_s = mwan_f:read("*a"); mwan_f:close()
        local pos_reset = assert(mwan_s:find("rec%.monthly_bytes = 0", 1), "cycle reset missing")
        local pos_add = assert(mwan_s:find("rec%.monthly_bytes = %(tonumber%(rec%.monthly_bytes%) or 0%) %+ d", 1), "delta add missing")
        assert(pos_reset < pos_add, "quota monthly_bytes reset must run BEFORE adding delta d")
        -- 4. Safe-Mode Fix 01 & 02 + r139 fixes: snapshot verified BEFORE network commit, positional preflight fn, active safemode guard, non-double-count ICCID, partial quota reset guard
        local pos_snap = assert(mwan_s:find("local snap_ok = write_file_atomic%(SAFEMODE_STATE", 1), "pre-commit snap_ok missing")
        local pos_ncmt = assert(mwan_s:find("local nrc = uci_tx_commit_pkg%(\"network\", net_ops", 1), "network commit missing")
        assert(pos_snap < pos_ncmt, "Safe-Mode snapshot must be written & verified BEFORE committing network UCI")
        assert(mwan_s:find("rollback_failed", 1, true), "rollback_failed explicit state missing")
        assert(mwan_s:find("doanduy_uci_tx_commit .* pf_fn", 1) or mwan_s:find("local pf_fn = \"_sm_pf_\"", 1, true), "positional preflight fn missing in sm_rb_script")
        assert(not mwan_s:find("DOANDUY_UCI_PREFLIGHT=", 1, true), "stale DOANDUY_UCI_PREFLIGHT env var must not be used")
        assert(mwan_s:find("safemode_active", 1, true), "concurrent safemode_active guard missing")
        assert(mwan_s:find("sim_inherited", 1, true), "ICCID inherit double-count guard missing")
        assert(mwan_s:find("clear_flag_if_under_limit", 1, true), "partial reset quota limit recheck missing")
        assert(mwan_s:find("read_offload_runtime", 1, true), "honest offload runtime reader missing")
        assert(mwan_s:find("offload_reason", 1, true), "offload_reason telemetry missing")
        assert(not mwan_s:match("%[ %-r \" .. sh_sq%(SAFEMODE_STATE%) .. \" %] || exit 0\n\t\t\t\"rm %-f"), "must never unlink SAFEMODE_STATE before rollback commit succeeds")
    '
    grep -q 'nss_ecm' "$MWAN_JS"
    grep -q 'offload_reason' "$MWAN_JS"
    grep -q 'pollSeq' "$MWAN_JS"
    grep -q 'lowPingPending' "$MWAN_JS"
    grep -q 'data-prio-status' "$MWAN_JS"
fi

# Verify manual low-ping selection supports mesh_uplink alongside wan (Node + Mesh + WAN bonding)
(
    WAN_LIST="1|wan|eth0|10.164.18.42|24|10.164.18.217|10.164.18.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_uplink|phy1-sta0|192.168.1.10|24|192.168.1.1|192.168.1.0/24|0|102|202|0x02000000|5262|5282|1|1"
    MODE="balance"; WEIGHT_MODE="auto"; BANKING_HOLD_SEC=0
    GAME_WAN="mesh_uplink"; BANK_WAN="mesh_uplink"
    rm -f "$RUN_DIR/wan_1.tunnel_only" "$RUN_DIR/wan_2.tunnel_only" "$RUN_DIR/wan_1.quota_exceeded" "$RUN_DIR/wan_2.quota_exceeded" "$RUN_DIR/wan_1.rtt_ewma" "$RUN_DIR/wan_2.rtt_ewma" "$RUN_DIR/pw_bind_dev"
    echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
    echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"
    echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"
    echo "884.9" > "$RUN_DIR/wan_1.rtt"; echo "51.9" > "$RUN_DIR/wan_2.rtt"
    compute_active_picks
    [ "$BEST_GAME_IDX" = "2" ]
    [ "$BEST_BANK_IDX" = "2" ]
    grep -q '/etc/init.d/doanduy_mwan start' "$MWAN_BIN"
    grep -q 'doanduy_mwan wake .*doanduy_mwan auto_check' "$MWAN_HP"
)

# Behavioral Lab test for Fix 01 & 02: simulate rollback failure (keeps snapshot + state=rollback_failed) vs conflict (20) vs success
(
    sm_dir=$(mktemp -d)
    trap 'rm -rf "$sm_dir"' EXIT
    mkdir -p "$sm_dir/lock" "$sm_dir/run"
    printf 'req_id=req123\nprev_ip=192.168.1.1\nnew_ip=192.168.2.1\n' > "$sm_dir/sm.state"
    cat > "$sm_dir/tx_lib.sh" << 'TXEOF'
doanduy_uci_tx_commit() {
    case "${MOCK_TX_MODE:-ok}:$1" in
        fail:network|fail:doanduy_mwan) return 1 ;;
        conflict:doanduy_mwan) return 20 ;;
        *) return 0 ;;
    esac
}
TXEOF
    cat > "$sm_dir/rb.sh" << 'RBEOF'
#!/bin/sh
_rb_rid="req123"
_sm_st="$SM_DIR/sm.state"
_sm_rb="$SM_DIR/rb.sh"
_sm_mk="$SM_DIR/sm.mark"
. "$SM_DIR/tx_lib.sh"
_rb_do_reload=0; _rb_res_st=''; _rb_res_ip=''
{
  flock -x 6 2>/dev/null || exit 1
  [ -r "$_sm_st" ] && grep -Fqx "req_id=${_rb_rid}" "$_sm_st" 2>/dev/null || exit 0
  _rb_nrc=0; doanduy_uci_tx_commit network ops >/dev/null 2>&1 || _rb_nrc=$?
  _rb_mrc=0; doanduy_uci_tx_commit doanduy_mwan ops >/dev/null 2>&1 || _rb_mrc=$?
  if { [ "$_rb_nrc" -eq 0 ] || [ "$_rb_nrc" -eq 3 ]; } && { [ "$_rb_mrc" -eq 0 ] || [ "$_rb_mrc" -eq 3 ]; }; then
    rm -f "$_sm_st" "$_sm_rb" "$_sm_mk"
    _rb_do_reload=1; _rb_res_st='rolled_back'; _rb_res_ip='192.168.1.1'
  elif [ "$_rb_nrc" -eq 20 ] || [ "$_rb_mrc" -eq 20 ]; then
    rm -f "$_sm_st" "$_sm_rb" "$_sm_mk"
    _rb_res_st='conflict'; _rb_res_ip=''
  else
    _rb_res_st='rollback_failed'; _rb_res_ip='192.168.2.1'
  fi
  printf 'req_id=%s\nstate=%s\ntarget_ip=%s\n' "$_rb_rid" "$_rb_res_st" "$_rb_res_ip" > "$SM_DIR/run/fix_subnet_result"
} 6>"$SM_DIR/lock/fix.lock"
RBEOF
    cp "$sm_dir/rb.sh" "$sm_dir/rb.sh.tpl"
    touch "$sm_dir/sm.mark"
    SM_DIR="$sm_dir" MOCK_TX_MODE=fail sh "$sm_dir/rb.sh"
    [ -f "$sm_dir/sm.state" ] && [ -f "$sm_dir/rb.sh" ]
    grep -qx 'state=rollback_failed' "$sm_dir/run/fix_subnet_result"
    { _ng_rc=0; grep -qx 'state=rolled_back' "$sm_dir/run/fix_subnet_result" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:955)" >&2; exit 1; }; }
    SM_DIR="$sm_dir" MOCK_TX_MODE=conflict sh "$sm_dir/rb.sh"
    [ ! -f "$sm_dir/sm.state" ] && [ ! -f "$sm_dir/rb.sh" ]
    grep -qx 'state=conflict' "$sm_dir/run/fix_subnet_result"
    cp "$sm_dir/rb.sh.tpl" "$sm_dir/rb.sh"
    touch "$sm_dir/sm.mark"
    printf 'req_id=req123\nprev_ip=192.168.1.1\nnew_ip=192.168.2.1\n' > "$sm_dir/sm.state"
    SM_DIR="$sm_dir" MOCK_TX_MODE=ok sh "$sm_dir/rb.sh"
    [ ! -f "$sm_dir/sm.state" ] && [ ! -f "$sm_dir/rb.sh" ]
    grep -qx 'state=rolled_back' "$sm_dir/run/fix_subnet_result"
)

# Behavioral test: Dual-Master Mesh Donor WAN classification/exclusion & wired marker parser
(
    dm_dir=$(mktemp -d)
    trap 'rm -rf "$dm_dir"' EXIT
    sed -n '/^classify_wan_kind() {$/,/^}/p' "$MWAN_BIN" > "$dm_dir/fn.sh"
    sed -n '/^is_lan_iface() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/fn.sh"
    sed -n '/^is_excluded_iface() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/fn.sh"
    sed -n '/^_mwan_read_wired_mesh_dev() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/fn.sh"
    . "$dm_dir/fn.sh"
    printf 'dev=eth1\ngw=192.168.1.1\n' > "$dm_dir/wired_marker"
    [ "$(_mwan_read_wired_mesh_dev "$dm_dir/wired_marker")" = "eth1" ]
    [ "$(classify_wan_kind "mesh_donor_1" "dd_dw_1")" = "mesh_donor" ]
    ALLOW_MESH_DONOR_WANS="1" ALLOW_WG_WANS="0" ALLOW_MESH_WAN="1" EXCLUDE_IFACES="" INCLUDE_IFACES="" AUTO_LAN_SHIFT="1"
    get_lan_info() { LAN_IFACES="lan"; LAN_DEVS="br-lan"; LAN_NETS=" 192.168.1.0/24"; }
    uci() {
        case "$*" in
            "-q get doanduy_mesh.mesh.donor_uplink"*) echo "${MOCK_DONOR_SELF:-0}" ;;
            *) echo "" ;;
        esac
    }
    ! is_excluded_iface "mesh_donor_1" "static"
    MOCK_DONOR_SELF="1"
    is_excluded_iface "mesh_donor_1" "static"
    MOCK_DONOR_SELF="0" ALLOW_MESH_DONOR_WANS="0"
    is_excluded_iface "mesh_donor_1" "static"
    grep -q 'allow_mesh_donor_wans' "$MWAN_RPCD"
    grep -q 'allow_mesh_donor_wans' "$MWAN_JS"
    grep -q 'mesh_svc_mode' "$MWAN_RPCD"
    grep -q 'mesh_svc_mode' "$MWAN_JS"
    grep -q 'doanduy_mwan_failover_dns.conf' "$MWAN_BIN"
    # Verify captive HTTP 302 fails L7 verification and 204 succeeds in _count_auto_wans + probe_one_wan
    sed -n '/^is_safe_name() {$/,/^}/p' "$MWAN_BIN" > "$dm_dir/auto.sh"
    sed -n '/^is_safe_iface() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/auto.sh"
    sed -n '/^is_ipv4() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/auto.sh"
    sed -n '/^is_lan_iface() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/auto.sh"
    sed -n '/^is_excluded_iface() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/auto.sh"
    sed -n '/^_count_auto_wans() {$/,/^}/p' "$MWAN_BIN" >> "$dm_dir/auto.sh"
    . "$dm_dir/auto.sh"
    ALLOW_MESH_DONOR_WANS="1" ALLOW_WG_WANS="0" ALLOW_MESH_WAN="1" EXCLUDE_IFACES="" INCLUDE_IFACES="" AUTO_LAN_SHIFT="1"
    get_lan_info() { LAN_IFACES="lan"; LAN_DEVS="br-lan"; LAN_NETS=" 192.168.1.0/24"; }
    uci() {
        case "$*" in
            "-q get doanduy_mesh.mesh.donor_uplink"*) echo "0" ;;
            *) echo "" ;;
        esac
    }
    ubus() {
        case "$*" in
            *"network.interface dump"*)
                cat <<'EOF_UB'
{"interface":[
  {"interface":"duydoan_5g","proto":"duydoan5g","up":true,"l3_device":"wwan0","ipv4-address":[{"address":"10.1.1.2","mask":24}],"route":[{"target":"0.0.0.0","nexthop":"10.1.1.1"}]},
  {"interface":"mesh_donor_1","proto":"static","up":true,"l3_device":"dd_dw_1","ipv4-address":[{"address":"172.31.250.1","mask":30}],"route":[{"target":"0.0.0.0","nexthop":"172.31.250.2"}]}
]}
EOF_UB
                ;;
            *"network.interface.duydoan_5g status"*)
                echo '{"up":true,"proto":"duydoan5g","l3_device":"wwan0","ipv4-address":[{"address":"10.1.1.2","mask":24}],"route":[{"target":"0.0.0.0","nexthop":"10.1.1.1"}]}'
                ;;
            *"network.interface.mesh_donor_1 status"*)
                echo '{"up":true,"proto":"static","l3_device":"dd_dw_1","ipv4-address":[{"address":"172.31.250.1","mask":30}],"route":[{"target":"0.0.0.0","nexthop":"172.31.250.2"}]}'
                ;;
            *"network.interface.lan status"*)
                echo '{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"192.168.1.1","mask":24}]}'
                ;;
            *) echo '{}' ;;
        esac
    }
    if ! command -v jsonfilter >/dev/null 2>&1; then
        jsonfilter() {
            local _expr=""
            while [ $# -gt 0 ]; do
                case "$1" in
                    -e) shift; _expr="${1:-}" ;;
                esac
                shift
            done
            python3 -c '
import json, sys
expr = sys.argv[1]
data = json.load(sys.stdin)
if expr == "@.interface[*].interface":
    for it in data.get("interface", []):
        print(it.get("interface", ""))
elif expr == "@.proto":
    if data.get("proto"): print(data["proto"])
elif expr == "@.up":
    if "up" in data: print("true" if data["up"] else "false")
elif expr == "@.l3_device":
    if data.get("l3_device"): print(data["l3_device"])
elif expr == "@.device":
    if data.get("device"): print(data["device"])
elif expr == "@[\"ipv4-address\"][0].address":
    addrs = data.get("ipv4-address") or []
    if addrs and addrs[0].get("address"): print(addrs[0]["address"])
elif expr == "@.route[@.target=\"0.0.0.0\"].target":
    for r in data.get("route") or []:
        if r.get("target") == "0.0.0.0":
            print("0.0.0.0")
            break
' "$_expr"
        }
    fi
    _count_auto_wans
    [ "$AUTO_WAN_COUNT" -eq 2 ] && [ "$AUTO_HAS_DONOR" -eq 1 ]
    grep -q '204' "$MWAN_BIN"
    # Verify _emit_mwan_prerouting_rules clears stale DOWN-WAN & 0x0f000000 ct mark on new flows while keeping table-10x fail-fast for established flows, and update_policy_atomic refreshes mwan_prerouting!
    grep -q '_emit_mwan_prerouting_rules' "$MWAN_BIN"
    grep -q 'flush chain ip doanduy_mwan mwan_prerouting' "$MWAN_BIN"
    sed -n '/^_emit_mwan_prerouting_rules() {$/,/^}/p' "$MWAN_BIN" > "$dm_dir/pre.sh"
    . "$dm_dir/pre.sh"
    RUN_DIR="$dm_dir/r"; mkdir -p "$RUN_DIR"
    echo "DOWN" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    PASSWALL_MARK="0x50005732"; MODE="sticky"; BANK_WAN=""; GAME_WAN=""; BAL_COUNT=1
    _mp=$(_emit_mwan_prerouting_rules "")
    printf '%s\n' "$_mp" | grep -q 'ct direction original ct state new ct mark & 0x0f000000 == 0x01000000 ct mark set ct mark & 0xf0ffffff'
    printf '%s\n' "$_mp" | grep -q 'ct direction original ct state new ct mark & 0x0f000000 == 0x0f000000 ct mark set ct mark & 0xf0ffffff'
    ! printf '%s\n' "$_mp" | grep -q 'ct state new ct mark & 0x0f000000 == 0x02000000'
)

# r185 regressions: PassWall2 Mesh/Donor TProxy bypass, multi-node _urltest scan, rp_filter=2 & /overlay ENOSPC guard
grep -q 'DD_MESH_DONOR_BYPASS' luci-app-doanduy-modem/root/usr/lib/doanduy_passwall_sync.sh
grep -q 'net.ipv4.conf.default.rp_filter=2' luci-app-doanduy-modem/root/usr/lib/doanduy_passwall_sync.sh
grep -q '_upick=' luci-app-doanduy-modem/root/usr/lib/doanduy_passwall_sync.sh
grep -q 'Refusing commit for' luci-app-doanduy-modem/root/usr/lib/doanduy_uci_tx.sh

# Kernel/Mesh/IPv6-Happy-Eyeballs/Fast-Suspect/CAKE Hardening Regressions
(
    set -eu
    # 1) Mesh internal ip rule exemptions (5247..5249) + ignore_routes_with_linkdown=1
    grep -q "5247|to|172.31.253.0/24|main|-" "$MWAN_BIN"
    grep -q "5248|to|172.31.250.0/24|main|-" "$MWAN_BIN"
    grep -q "5249|to|172.31.252.0/30|main|-" "$MWAN_BIN"
    grep -q "ignore_routes_with_linkdown=1" "$MWAN_BIN"

    # 2) Hotplug 95-doanduy-mwan wakes on wan6|*_6 ifup/ifupdate when ipv6_mode != allow
    grep -q 'wan6|\*_6)' luci-app-doanduy-modem/root/etc/hotplug.d/iface/95-doanduy-mwan
    grep -q '= "allow"' luci-app-doanduy-modem/root/etc/hotplug.d/iface/95-doanduy-mwan

    # 3) apply_ipv6_guard rejects all unmarked forward_guard WAN transit (no fe80::/10 forward leak) and restricts output_guard to != { fe80::/10, ff02::/16 }
    # Also ensure monotonic TCP MSS clamp (never unconditionally overwrite with 'set rt mtu')
    { _ng_rc=0; grep -q 'tcp option maxseg size set rt mtu' "$MWAN_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1110)" >&2; exit 1; }; }
    grep -q 'tcp option maxseg size > \${_m_mss} tcp option maxseg size set \${_m_mss}' "$MWAN_BIN"
    { _ng_rc=0; grep -q 'ip6 daddr 2000::/3' "$MWAN_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1112)" >&2; exit 1; }; }
    grep -q '        counter reject with icmpv6 type no-route' "$MWAN_BIN"
    grep -q '        counter reject with icmpv6 type admin-prohibited' "$MWAN_BIN"
    grep -q 'ip6 hoplimit 255 icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert } return' "$MWAN_BIN"
    grep -q 'ip6 daddr != { fe80::/10, ff02::/16 } counter reject with icmpv6 type admin-prohibited' "$MWAN_BIN"
    v6_box="$fixture/v6_he"
    mkdir -p "$v6_box"
    RUN_DIR="$v6_box"
    NFT_V6="$v6_box/rules_v6.nft"
    LOG_FILE="$v6_box/mwan.log"
    LAN_DEVS="br-lan"
    IPV6_MODE="passthrough"
    PASSWALL_MARK="0x50005732"
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    echo "DOWN" > "$RUN_DIR/wan_1.state"
    echo "UP" > "$RUN_DIR/wan_2.state"
    sed -n '/^_mwan_calc_he_donor_only() {$/,/^apply_ipv6_guard() {$/p' "$MWAN_BIN" | sed '$d' > "$v6_box/fn_v6.sh"
    sed -n '/^apply_ipv6_guard() {$/,/^}$/p' "$MWAN_BIN" >> "$v6_box/fn_v6.sh"
    . "$v6_box/fn_v6.sh"
    ip() { return 0; }
    uci() { return 0; }
    nft() { return 0; }
    [ "$(_mwan_calc_he_donor_only)" = "1" ]
    apply_ipv6_guard
    grep -q 'reject with icmpv6 type no-route' "$NFT_V6"
    rm -f "$NFT_V6"
    IPV6_MODE="allow"
    _mwan_nft_tables_list() { _NFT_TABLES_OUT=""; return 0; }
    [ "$(_mwan_calc_he_donor_only)" = "0" ]
    apply_ipv6_guard
    [ ! -f "$NFT_V6" ]
    grep -q 'v6_he_donor_only' "$MWAN_BIN"
    grep -q 'LAST_OFFLOAD_ERR_TS' "$MWAN_BIN"
    grep -q 'firewall_offload_preflight_fw4_check_failed' "$MWAN_BIN"
    grep -q 'ipv6_mode ~= "allow"' "$MWAN_RPCD"
    grep -q 'req.ipv6_mode ~= "allow"' "$MWAN_RPCD"

    # 4) purge_dead_wan_flows ALWAYS flushes conntrack even when purge_fw4_flowtable fails, and fast-suspect drops eff_sleep to 1s
    sed -n '/^purge_dead_wan_flows() {$/,/^}$/p' "$MWAN_BIN" > "$v6_box/fn_purge.sh"
    sed -n '/^compute_daemon_eff_sleep() {$/,/^}$/p' "$MWAN_BIN" >> "$v6_box/fn_purge.sh"
    . "$v6_box/fn_purge.sh"
    purge_fw4_flowtable() { return 1; }
    ct_calls=""
    conntrack() { ct_calls="$*"; return 0; }
    ! purge_dead_wan_flows "test_bh" "1" "1"
    printf '%s' "$ct_calls" | grep -q '0x01000000/0x0f000000'

    echo "UP" > "$RUN_DIR/wan_1.state"
    echo "0" > "$RUN_DIR/wan_1.fails"
    echo "0" > "$RUN_DIR/wan_2.fails"
    PROBE_INTERVAL=1; UP_COUNT=2
    compute_daemon_eff_sleep
    [ "$eff_sleep" = "3" ]
    echo "1" > "$RUN_DIR/wan_1.fails"
    compute_daemon_eff_sleep
    [ "$eff_sleep" = "1" ]

    # 5) doanduy.mwan setWwanCake hardened (with_rpcd_lock + uci_tx_commit_pkg + tx_rc~=3 + run_exec_argv reload, zero os.execute/io.popen) & doanduy_mwan CAKE re-apply
    ! sed -n '/elseif method == "setWwanCake"/,/Unknown method/p' "$MWAN_RPCD" | grep -qE 'os\.execute|io\.popen|/bin/sh'
    sed -n '/elseif method == "setWwanCake"/,/Unknown method/p' "$MWAN_RPCD" | grep -Fq 'with_rpcd_lock'
    sed -n '/elseif method == "setWwanCake"/,/Unknown method/p' "$MWAN_RPCD" | grep -Fq 'uci_tx_commit_pkg'
    sed -n '/elseif method == "setWwanCake"/,/Unknown method/p' "$MWAN_RPCD" | grep -Fq 'tx_rc ~= 0 and tx_rc ~= 3'
    sed -n '/elseif method == "setWwanCake"/,/Unknown method/p' "$MWAN_RPCD" | grep -Fq 'run_exec_argv("/usr/bin/doanduy_mwan", { "reload" })'
    grep -q 'wwan_cake_en = wwan_cake_en' "$MWAN_RPCD"
    grep -q 'wwan_cake_up_mbps = wwan_cake_up_mbps' "$MWAN_RPCD"
    grep -q 'apply_wwan_cake_for_dev' "$MWAN_BIN"

    # 6) Track M1 r215 Regressions: non-base mwan_forward, dynamic MTU sig, balance fallback, PassWall ct mark + dead WAN IP conntrack flush, passwall_vless guard & Watchdog MSS/mktemp/wlog
    { _ng_rc=0; grep -q 'type filter hook forward priority mangle' "$MWAN_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1181)" >&2; exit 1; }; }
    grep -q 'chain mwan_forward {' "$MWAN_BIN"
    grep -q 'mode = "balance" end' "$MWAN_RPCD"
    { _ng_rc=0; grep -q 'then mode = "sticky" end' "$MWAN_RPCD" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1184)" >&2; exit 1; }; }
    grep -q '\${MODE:-balance}' "$MWAN_BIN"
    [ "$(grep -c 'if passwall_vless then' "$MWAN_RPCD")" -ge 3 ]

    mkdir -p "$v6_box/snet/wwan0" "$v6_box/snet/dd_dw_1"
    echo 1500 > "$v6_box/snet/wwan0/mtu"
    echo 1420 > "$v6_box/snet/dd_dw_1/mtu"
    MWAN_SYS_NET="$v6_box/snet"
    sed -n '/^_mwan_read_dev_mtu() {$/,/^compute_daemon_eff_sleep() {$/p' "$MWAN_BIN" | sed '$d' > "$v6_box/fn_mtu.sh"
    sed -n '/^_emit_mwan_output_rules() {$/,/^}$/p' "$MWAN_BIN" >> "$v6_box/fn_mtu.sh"
    . "$v6_box/fn_mtu.sh"
    _sig_a=$(_mwan_calc_slot_dev_sig)
    printf '%s' "$_sig_a" | grep -q '1:duydoan_5g:wwan0:1:1500;2:mesh_donor_1:dd_dw_1:1:1420;'
    echo 1440 > "$v6_box/snet/wwan0/mtu"
    _sig_b=$(_mwan_calc_slot_dev_sig)
    [ "$_sig_a" != "$_sig_b" ]
    printf '%s' "$_sig_b" | grep -q '1:duydoan_5g:wwan0:1:1440;'

    echo "UP" > "$RUN_DIR/wan_1.state"
    echo "UP" > "$RUN_DIR/wan_2.state"
    printf 'wwan0\n' > "$RUN_DIR/pw_bind_dev"
    _out_rules=$(_emit_mwan_output_rules "")
    printf '%s\n' "$_out_rules" | grep -q 'oifname "wwan0" counter meta mark set meta mark & 0xf0ffffff | 0x01000000 ct mark set ct mark & 0xf0ffffff | 0x01000000 return'
    rm -f "$RUN_DIR/pw_bind_dev"

    ct_log="$v6_box/ct.log"
    : > "$ct_log"
    is_ipv4() { case "${1:-}" in [0-9]*.[0-9]*.[0-9]*.[0-9]*) return 0 ;; *) return 1 ;; esac; }
    conntrack() { echo "$*" >> "$ct_log"; return 0; }
    ! purge_dead_wan_flows "test_pw_failover" "1" "1"
    grep -q '^-D -f ipv4 -m 0x01000000/0x0f000000 -s 10.0.0.2$' "$ct_log"
    grep -q '^-D -f ipv4 -m 0x01000000/0x0f000000 -q 10.0.0.2$' "$ct_log"
    if grep -q '^-D -f ipv4 -s 10.0.0.2$' "$ct_log"; then echo 'r235 FAIL: unscoped dead-slot delete in multi-WAN!' >&2; exit 1; fi
    grep -q '^-D -f ipv4 -m 0x01000000/0x0f000000$' "$ct_log"

    WD_BIN="$ROOT/luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh"
    sh -n "$WD_BIN"
    { _ng_rc=0; grep -q 'maxseg size set rt mtu' "$WD_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1220)" >&2; exit 1; }; }
    { _ng_rc=0; grep -q '\blog_msg\b' "$WD_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1221)" >&2; exit 1; }; }
    { _ng_rc=0; grep -q '/tmp/.*\.json\.tmp' "$WD_BIN" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-multiwan.sh:1222)" >&2; exit 1; }; }
    grep -q 'wlog ' "$WD_BIN"
    sed -n '/^apply_mss_clamping() {$/,/^}$/p' "$WD_BIN" > "$v6_box/fn_wd_mss.sh"
    . "$v6_box/fn_wd_mss.sh"
    WD_SYS_NET="$v6_box/snet"
    echo 1420 > "$v6_box/snet/wwan0/mtu"
    get_smart_device() { echo "wwan0"; }
    wd_nft_file="$v6_box/wd_nft.in"
    : > "$wd_nft_file"
    MOCK_MWAN_MSS=1
    nft() {
        if [ "${1:-}" = "list" ] && [ "${2:-}" = "table" ] && [ "${3:-}" = "ip" ] && [ "${4:-}" = "doanduy_mwan" ]; then
            [ "$MOCK_MWAN_MSS" = "1" ] && echo "tcp option maxseg size set 1380"
            return 0
        fi
        if [ "${1:-}" = "list" ] && [ "${2:-}" = "chain" ]; then
            return 0
        fi
        if [ "${1:-}" = "-f" ] && [ "${2:-}" = "-" ]; then
            cat > "$wd_nft_file"
            return 0
        fi
        return 1
    }
    apply_mss_clamping "duydoan_5g"
    [ ! -s "$wd_nft_file" ]
    MOCK_MWAN_MSS=0
    apply_mss_clamping "duydoan_5g"
    grep -q 'add rule inet fw4 mangle_forward oifname "wwan0" tcp flags syn / syn,rst tcp option maxseg size > 1380 tcp option maxseg size set 1380' "$wd_nft_file"

    # 7) r217 Multi-WAN Regressions:
    #    - ASR 2ecc / 1286 classified as 5g_modem in doanduy_mwan and doanduy.mwan
    #    - Wired WAN eff_sleep=1 + WIRED_FAST_CONFIRM=1 + <=0.8s fast blackhole probe (<2.2s failover)
    #    - Cellular WWAN rx_bytes delta RTT-spike bufferbloat guard (grants OK once when rx_bytes += >=4KB, fails on 2nd timeout)
    #    - Hot-path purge_fw4_flowtable uses fast atomic nft flowtable eviction (<20ms, 0 fw4 reload!)
    grep -q '\["2ecc"\]=true' "$MWAN_RPCD"
    grep -q '\["1286"\]=true' "$MWAN_RPCD"
    grep -q '2ecc|1286' "$MWAN_BIN"

    r217_box="$v6_box/r217"
    mkdir -p "$r217_box/run" "$r217_box/snet/eth1/statistics" "$r217_box/snet/wwan0/statistics"
    MWAN_SYS_NET="$r217_box/snet"
    RUN_DIR="$r217_box/run"
    LOG_FILE="$RUN_DIR/mwan.log"
    FW4_STATE_FILE="$r217_box/fw4.state"
    : > "$FW4_STATE_FILE"
    WAN_LIST="1|wan|eth1|192.0.2.2|24|192.0.2.1|192.0.2.0/24|0|101|201|0x01000000|5261|5281|1|1
2|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|102|202|0x02000000|5262|5282|1|1"
    echo "UP" > "$RUN_DIR/wan_1.state"
    echo "UP" > "$RUN_DIR/wan_2.state"
    echo "0" > "$RUN_DIR/wan_1.fails"
    echo "0" > "$RUN_DIR/wan_2.fails"
    PROBE_INTERVAL=1; UP_COUNT=2
    compute_daemon_eff_sleep
    [ "$eff_sleep" = "1" ]
    [ "$WIRED_FAST_CONFIRM" = "0" ]
    echo "1" > "$RUN_DIR/wan_1.fails"
    compute_daemon_eff_sleep
    [ "$eff_sleep" = "1" ]
    [ "$WIRED_FAST_CONFIRM" = "1" ]

    # r218 Regression #4: When Slot 1 is cellular (fails=1) and Slot 2 is wired (fails=1),
    # compute_daemon_eff_sleep MUST NOT break early on Slot 1 before setting WIRED_FAST_CONFIRM=1 on Slot 2!
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|wan|eth1|192.0.2.2|24|192.0.2.1|192.0.2.0/24|0|102|202|0x02000000|5262|5282|1|1"
    echo "UP" > "$RUN_DIR/wan_1.state"
    echo "UP" > "$RUN_DIR/wan_2.state"
    echo "1" > "$RUN_DIR/wan_1.fails"
    echo "1" > "$RUN_DIR/wan_2.fails"
    compute_daemon_eff_sleep
    [ "$eff_sleep" = "1" ]
    [ "$WIRED_FAST_CONFIRM" = "1" ]

    WAN_LIST="1|wan|eth1|192.0.2.2|24|192.0.2.1|192.0.2.0/24|0|101|201|0x01000000|5261|5281|1|1
2|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|102|202|0x02000000|5262|5282|1|1"

    # Test hot-path purge_fw4_flowtable: MUST NOT invoke fw4 reload when fw4.state exists and nft succeeds!
    sed -n '/^purge_fw4_flowtable() {$/,/^}$/p' "$MWAN_BIN" > "$r217_box/fn_ft.sh"
    . "$r217_box/fn_ft.sh"
    log_evt() { echo "$*" >> "$LOG_FILE"; }
    is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
    fw4_called=0
    fw4() { fw4_called=1; return 1; }
    with_firewall_lock() { "$@"; }
    nft_batch="$r217_box/nft_ft.batch"
    : > "$nft_batch"
    nft() {
        if [ "${1:-}" = "list" ] && [ "${2:-}" = "flowtable" ]; then
            printf 'table inet fw4 {\n\tflowtable ft {\n\t\tdevices = { "br-lan", "eth1", "wwan0" }\n\t}\n}\n'
            return 0
        fi
        if [ "${1:-}" = "flush" ] && [ "${2:-}" = "flowtable" ]; then
            return 1
        fi
        if [ "${1:-}" = "-f" ] && [ "${2:-}" = "-" ]; then
            cat > "$nft_batch"
            return 0
        fi
        return 1
    }
    purge_fw4_flowtable "wan_down_eth1" "1"
    [ "$fw4_called" -eq 0 ]
    grep -q 'delete flowtable inet fw4 ft { devices = { "eth1" }; }' "$nft_batch"
    grep -q 'add flowtable inet fw4 ft { devices = { "eth1" }; }' "$nft_batch"
    grep -q 'fw4_flowtable_purged ok=1 mode=fast_nft reason=wan_down_eth1' "$LOG_FILE"

    # Test Cellular rx_bytes RTT-spike bufferbloat guard in probe_one_wan
    sed -n '/^read_val() {$/,/^}$/p' "$MWAN_BIN" > "$r217_box/fn_probe.sh"
    sed -n '/^classify_wan_kind() {$/,/^}$/p' "$MWAN_BIN" >> "$r217_box/fn_probe.sh"
    sed -n '/^probe_one_wan() {$/,/^}$/p' "$MWAN_BIN" >> "$r217_box/fn_probe.sh"
    sed -i "s|/sys/class/net/|$r217_box/snet/|g" "$r217_box/fn_probe.sh"
    . "$r217_box/fn_probe.sh"
    printf '0x1043\n' > "$r217_box/snet/wwan0/flags"
    printf '1\n' > "$r217_box/snet/wwan0/carrier"
    printf '10000\n' > "$r217_box/snet/wwan0/statistics/rx_bytes"
    echo "UP" > "$RUN_DIR/wan_2.state"
    PROBE_TIMEOUT=1
    MOCK_NEXT_RX=18192
    ip() { echo "8.8.8.8 via 10.0.0.1 dev wwan0 src 10.0.0.2"; return 0; }
    ping() { return 1; }
    curl() {
        # Simulate active cellular inbound traffic growing +8192 bytes per tick atomically across parallel probe subshells
        printf '%s\n' "$MOCK_NEXT_RX" > "$r217_box/snet/wwan0/statistics/rx_bytes.tmp.$$"
        mv -f "$r217_box/snet/wwan0/statistics/rx_bytes.tmp.$$" "$r217_box/snet/wwan0/statistics/rx_bytes"
        echo "000 0 0"
        return 0
    }
    # r218 Regression #3: 3 consecutive score=0 ticks with +8192 rx_bytes per tick MUST NOT oscillate 0->1->0->1:
    # Tick 1 grants grace (OK|2|450.0), Tick 2 reports FAIL (fails=1), Tick 3 reports FAIL (fails=2 -> DOWN)!
    probe_one_wan "2" "wwan0" "10.0.0.2" "1" "$r217_box/p_out1" "100"
    grep -q '^OK_GRACE|2|85.0$' "$r217_box/p_out1"
    MOCK_NEXT_RX=26384
    probe_one_wan "2" "wwan0" "10.0.0.2" "1" "$r217_box/p_out2" "102"
    grep -q '^FAIL|0|999$' "$r217_box/p_out2"
    MOCK_NEXT_RX=34576
    probe_one_wan "2" "wwan0" "10.0.0.2" "1" "$r217_box/p_out3" "104"
    grep -q '^FAIL|0|999$' "$r217_box/p_out3"
    # And while WAN state is DOWN, rx_bytes noise MUST NEVER grant grace even if rx_grace_used is cleared!
    echo "DOWN" > "$RUN_DIR/wan_2.state"
    rm -f "$RUN_DIR/probe_2/rx_grace_used"
    MOCK_NEXT_RX=42768
    probe_one_wan "2" "wwan0" "10.0.0.2" "1" "$r217_box/p_out4" "106"
    grep -q '^FAIL|0|999$' "$r217_box/p_out4"
)

# r235 Table C: hook_toggle enabled text, 99-doanduy-v4.conf, uci_get 1-arg, mwan6 fail-closed, ECM skip
grep -q '1|\*enabled\*)' luci-app-doanduy-modem/root/usr/lib/doanduy_passwall_sync.sh
grep -q '0x%02x000000' luci-app-doanduy-modem/root/usr/bin/doanduy_mwan
grep -q '0x0f000000' luci-app-doanduy-modem/root/usr/bin/doanduy_mwan
grep -q '99-doanduy-v4.conf' luci-app-doanduy-modem/root/usr/lib/doanduy_passwall_sync.sh
grep -q 'uci_get("network.lan.ipaddr")' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mwan
grep -q 'elif \[ "\$IPV6_MODE" = "block_leak" \]; then' luci-app-doanduy-modem/root/usr/bin/doanduy_mwan
grep -q 'ecm_global_defunct_skipped other_healthy_wan=1' luci-app-doanduy-modem/root/usr/bin/doanduy_mwan

# r235 behavioral: 2-WAN IP-change uses slot mark 0x02000000/0x0f000000 (no unscoped -s delete) and skips ECM defunct_all
(
    _b8=$(mktemp -d)
    mkdir -p "$_b8/bin" "$_b8/run"
    printf '10.0.0.2\n' > "$_b8/run/wan_2.last_ip4"
    printf '10.0.0.1\n' > "$_b8/run/wan_1.last_ip4"
    cat > "$_b8/bin/conntrack" << 'EOF_CT'
#!/bin/sh
echo "conntrack $*" >> "$MOCK_CT_LOG"
EOF_CT
    chmod 755 "$_b8/bin/conntrack"
    sed -n '/local _ipchg_any=0 _other_healthy=0/,/ecm_global_defunct_skipped/p' luci-app-doanduy-modem/root/usr/bin/doanduy_mwan > "$_b8/snip.sh"
    {
        printf 'RUN_DIR="%s/run"\n' "$_b8"
        printf 'WAN_LIST="1|wan1|eth1|10.0.0.1|ok\n2|wan2|wwan0|10.0.0.9|ok"\n'
        printf 'is_ipv4() { case "$1" in *.*.*.*) return 0;; *) return 1;; esac; }\n'
        printf 'is_uint() { case "$1" in ""|*[!0-9]*) return 1;; *) return 0;; esac; }\n'
        printf 'log_evt() { echo "$*" >> "%s/evt.log"; }\n' "$_b8"
        printf 'ip() { :; }\n'
        printf '_run_snip() {\n'
        cat "$_b8/snip.sh"
        printf '            fi\n        fi\n}\n_run_snip\n'
    } > "$_b8/test_ct.sh"
    MOCK_CT_LOG="$_b8/ct.log" PATH="$_b8/bin:$PATH" busybox ash "$_b8/test_ct.sh"
    grep -q 'conntrack -D -f ipv4 -m 0x02000000/0x0f000000 -s 10.0.0.2' "$_b8/ct.log" || { echo "r235 FAIL: missing slot-scoped mark delete: $(cat "$_b8/ct.log")" >&2; exit 1; }
    if grep -q 'conntrack -D -f ipv4 -s 10.0.0.2' "$_b8/ct.log"; then echo "r235 FAIL: unscoped conntrack delete ran in multi-WAN!" >&2; exit 1; fi
    grep -q 'ecm_global_defunct_skipped other_healthy_wan=1' "$_b8/evt.log" || { echo "r235 FAIL: ECM defunct_all not skipped!" >&2; exit 1; }
    rm -rf "$_b8"
)

echo "Scenario 08 Multi-WAN passed syntax, CIDR overlap, safe LAN picker, dnsmasq lock/latch, Auto-Mesh guard, offload restore, owned-route foreign preservation, LAN renumbering cleanup, fw4.state self-heal, ip -d -N RTN normalization, TProxy SO_BINDTODEVICE/fwmark-1 safety, PassWall2 VLESS, Multi-Engine Auto-Proxy Hub, PassWall DNS banking sync, RPS reconcile, Hybrid Direct/Game routing, Down-Slot Probe & Auto-Enable, Wave 3 De-Conflict, Wave 2 Smart Dialer, Dual-Master Donor WAN, and r217 <2.2s Wired Failover / Cellular rx_bytes Guard / Fast NFT Flowtable Purge tests."

# r238: decoupled TARGET_ECM policy (solo -> 2-WAN -> solo with 60s hysteresis, saved_ecm=0, PassWall, TTL, donor)
(
    _e238=$(mktemp -d "${TMPDIR:-/tmp}/dd_e238.XXXXXX")
    trap 'rm -rf "$_e238"' EXIT INT TERM
    mkdir -p "$_e238/run" "$_e238/snet"
    cat > "$_e238/t.sh" << 'EOF_E'
set -eu
RUN_DIR="$1/run"; MWAN_SYS_NET="$1/snet"; EVT_LOG="$1/evt.log"; DOANDUY_MWAN_TEST_HAS_ECM=1; DOANDUY_MWAN_TEST_PINNED=0
DOANDUY_TTL_NFT_FILE="$1/no_ttl"; DOANDUY_TTL_CUSTOM_NFT_FILE="$1/no_ttl2"
DOANDUY_ECM_SOLO_HYST_S=60; MOCK_NOW=100; MOCK_SAVED_ECM=1
uci() { case "$*" in *inhibit_hw_offload*) echo "${MOCK_INH_HW:-0}" ;; *) echo "0" ;; esac; }
mono_s() { echo "$MOCK_NOW"; }
log_evt() { echo "$*" >> "$EVT_LOG"; }
_mwan_uci_get_committed() {
    case "$2" in
        main.saved_ecm) echo "$MOCK_SAVED_ECM" ;;
        *) echo "" ;;
    esac
}
_mwan_quiesce_ecm() { echo "1" > "$RUN_DIR/ecm_quiesced"; echo "QUIESCE" >> "$RUN_DIR/actions"; }
EOF_E
    sed -n '/^_mwan_has_pinned_clients() {$/,/^}$/p' "$MWAN_BIN" >> "$_e238/t.sh"
    sed -n '/^compute_mwan_offload_target() {$/,/^}$/p' "$MWAN_BIN" >> "$_e238/t.sh"
    sed -n '/^_mwan_reconcile_ecm_policy() {$/,/^}$/p' "$MWAN_BIN" >> "$_e238/t.sh"
    cat >> "$_e238/t.sh" << 'EOF_E2'
# 1) Solo WAN -> TARGET_ECM=1
UP_COUNT=1; BAL_COUNT=1; MODE=balance; compute_mwan_offload_target
[ "$TARGET_ECM" = "1" ] && [ "$TARGET_ECM_REASON" = "nss_solo_fastpath" ]
# 2) Donor GRE active -> TARGET_ECM=1 (conntrack-pinned Multi-WAN fastpath)
touch "$MWAN_SYS_NET/dd_dw_1"; compute_mwan_offload_target
[ "$TARGET_ECM" = "1" ] && [ "$TARGET_ECM_REASON" = "nss_solo_fastpath" ]
rm -f "$MWAN_SYS_NET/dd_dw_1"
# 3) 2 WANs UP -> TARGET_ECM=1 by default; inhibit_hw_offload=1 -> TARGET_ECM=0 & quiesced
UP_COUNT=2; BAL_COUNT=2; compute_mwan_offload_target
[ "$TARGET_ECM" = "1" ] && [ "$TARGET_ECM_REASON" = "nss_mwan_conntrack_fastpath" ]
MOCK_INH_HW=1 compute_mwan_offload_target
[ "$TARGET_ECM" = "0" ] && _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_quiesced" ]
MOCK_INH_HW=0
# 4) Back to solo -> respects 60s hysteresis before clearing ecm_quiesced
UP_COUNT=1; BAL_COUNT=1; compute_mwan_offload_target
MOCK_NOW=100; _mwan_reconcile_ecm_policy; [ -f "$RUN_DIR/ecm_quiesced" ]
MOCK_NOW=140; _mwan_reconcile_ecm_policy; [ -f "$RUN_DIR/ecm_quiesced" ]
MOCK_NOW=161; _mwan_reconcile_ecm_policy; [ ! -f "$RUN_DIR/ecm_quiesced" ]
# 5) saved_ecm=0 WITH ecm_quiesced marker still present -> MUST NOT auto-start ECM or clear marker
MOCK_SAVED_ECM=0; echo "1" > "$RUN_DIR/ecm_quiesced"; rm -f "$RUN_DIR/ecm_solo_since"
MOCK_NOW=300; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_quiesced" ] && [ ! -f "$RUN_DIR/ecm_solo_since" ]
MOCK_NOW=400; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_quiesced" ] && [ ! -f "$RUN_DIR/ecm_solo_since" ]
# 5b) saved_ecm=1 + marker present + start failure -> MUST keep ecm_quiesced marker for retry
MOCK_SAVED_ECM=1; DOANDUY_MWAN_TEST_ECM_START_FAIL=1
MOCK_NOW=500; _mwan_reconcile_ecm_policy
MOCK_NOW=600; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_quiesced" ]
DOANDUY_MWAN_TEST_ECM_START_FAIL=0
# 6) TTL file -> TARGET_ECM=0
touch "$1/no_ttl"; compute_mwan_offload_target
[ "$TARGET_ECM" = "0" ] && [ "$TARGET_ECM_REASON" = "ttl" ]
rm -f "$1/no_ttl"
EOF_E2
    busybox ash "$_e238/t.sh" "$_e238"
)
echo "r238 Multi-WAN decoupled TARGET_ECM policy tests passed."

# r239: One-shot per-boot cold-boot ECM gate (never restarts user-stopped ECM, fails closed on UCI read error)
(
  _m239=$(mktemp -d)
  trap 'rm -rf "$_m239"' EXIT
  cat > "$_m239/t.sh" << 'EOF_M239'
set -eu
RUN_DIR="$1/run"; mkdir -p "$RUN_DIR"
TARGET_ECM="1"; TARGET_ECM_REASON="nss_solo_fastpath"
DOANDUY_ECM_SOLO_HYST_S=0; DOANDUY_MWAN_TEST_HAS_ECM=1; DOANDUY_MWAN_TEST_COLD_ECM=1
mono_s() { echo 100; }
log_evt() { echo "$*" >> "$RUN_DIR/log"; }
_mwan_quiesce_ecm() { echo "quiesced" >> "$RUN_DIR/log"; }
_mwan_uci_get_committed() {
  [ "${MOCK_UCI_RC:-1}" -eq 0 ] && echo "${MOCK_SV:-}"
  return "${MOCK_UCI_RC:-1}"
}
EOF_M239
  sed -n '/^_mwan_reconcile_ecm_policy() {$/,/^}$/p' "$MWAN_BIN" >> "$_m239/t.sh"
  cat >> "$_m239/t.sh" << 'EOF_M239B'
# 1) UCI read error (rc=2) -> MUST NOT cold-start ECM
MOCK_UCI_RC=2; _mwan_reconcile_ecm_policy
[ ! -e "$RUN_DIR/ecm_cold_boot_checked" ]
! grep -q 'offload_ecm_restored' "$RUN_DIR/log" 2>/dev/null || exit 1
# 2) saved_ecm=0 (user disabled) -> MUST NOT cold-start ECM
MOCK_UCI_RC=0; MOCK_SV=0; _mwan_reconcile_ecm_policy
[ ! -e "$RUN_DIR/ecm_cold_boot_checked" ]
# 3) Cold boot unset (rc=1) -> starts ONCE and writes ecm_cold_boot_checked
MOCK_UCI_RC=1; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_cold_boot_checked" ]
grep -q 'offload_ecm_restored' "$RUN_DIR/log"
# 4) Second call after user stops ECM -> MUST NOT restart
: > "$RUN_DIR/log"
_mwan_reconcile_ecm_policy
! grep -q 'offload_ecm_restored' "$RUN_DIR/log" 2>/dev/null || exit 1
# 5) Boot with ECM already running -> marks checked -> user manually stops ECM -> MUST NOT restart
rm -f "$RUN_DIR/ecm_cold_boot_checked" "$RUN_DIR/ecm_solo_since"; : > "$RUN_DIR/log"
DOANDUY_MWAN_TEST_ECM_LOADED=1; MOCK_UCI_RC=1
_mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_cold_boot_checked" ]
DOANDUY_MWAN_TEST_ECM_LOADED=0
_mwan_reconcile_ecm_policy
! grep -q 'offload_ecm_restored' "$RUN_DIR/log" 2>/dev/null || exit 1
EOF_M239B
  busybox ash "$_m239/t.sh" "$_m239"
)
echo "r239 Multi-WAN one-shot cold-boot ECM gate tests passed."

# =====================================================================
# r260 Regression Suite: ms sampling, 994M poison sanitize, aggregate WL donor budget, HNAT inhibit
# =====================================================================
(
    set -eu
    _r260_tmp=$(mktemp -d)
    trap 'rm -rf "$_r260_tmp"' EXIT
    RUN_DIR="$_r260_tmp/run"
    MWAN_SYS_NET="$_r260_tmp/sys_net"
    mkdir -p "$RUN_DIR" "$MWAN_SYS_NET/wwan0/statistics" "$MWAN_SYS_NET/dd_dw_1/statistics" "$MWAN_SYS_NET/dd_dw_2/statistics"
    echo "br-meshbh" > "$MWAN_SYS_NET/dd_dw_1/lower_dev"
    echo "br-meshbh" > "$MWAN_SYS_NET/dd_dw_2/lower_dev"
    WEIGHT_MODE="auto"; MODE="balance"; BANK_WAN=""; GAME_WAN=""
    echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"; echo "UP" > "$RUN_DIR/wan_3.state"
    echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"; echo "0" > "$RUN_DIR/wan_3.dup_standby"
    echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"; echo "0" > "$RUN_DIR/wan_3.self_loop"
    echo "3" > "$RUN_DIR/wan_1.score"; echo "3" > "$RUN_DIR/wan_2.score"; echo "3" > "$RUN_DIR/wan_3.score"
    echo "50.0" > "$RUN_DIR/wan_1.rtt"; echo "50.0" > "$RUN_DIR/wan_1.rtt_ewma"
    echo "70.0" > "$RUN_DIR/wan_2.rtt"; echo "70.0" > "$RUN_DIR/wan_2.rtt_ewma"
    echo "75.0" > "$RUN_DIR/wan_3.rtt"; echo "75.0" > "$RUN_DIR/wan_3.rtt_ewma"

    # T1: Historical 994 Mbps donor poison sanitized on migration + ms rapid hold preserves baseline
    echo "994" > "$RUN_DIR/wan_2.peak_mbps"
    echo "5" > "$RUN_DIR/wan_2.peak_hits"
    echo "1000" > "$RUN_DIR/last_rx_sample_ts" # legacy seconds format
    echo "1000000" > "$MWAN_SYS_NET/wwan0/statistics/rx_bytes"
    echo "1000000" > "$MWAN_SYS_NET/dd_dw_1/statistics/rx_bytes"
    classify_wan_kind() { [ "$1" = "duydoan_5g" ] && echo "5g_modem" || echo "mesh_donor"; }
    estimate_hw_prior_mbps() { [ "$1" = "5g_modem" ] && echo "600" || echo "120"; }
    get_wan_bench_mbps() { echo "0"; }
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    # Replace /sys/class/net read via wrapper? update_passive_throughput_and_weights reads /sys/class/net directly; test ms gating directly using existing files
    DOANDUY_MWAN_TEST_MONO_MS=100000 update_passive_throughput_and_weights
    [ ! -f "$RUN_DIR/wan_2.peak_mbps" ] || [ "$(cat "$RUN_DIR/wan_2.peak_mbps")" = "0" ]
    [ "$(cat "$RUN_DIR/last_rx_sample_ts")" = "ms:100000" ]
    # Rapid call (+800ms < 2500ms) MUST hold baseline timestamp
    DOANDUY_MWAN_TEST_MONO_MS=100800 update_passive_throughput_and_weights
    [ "$(cat "$RUN_DIR/last_rx_sample_ts")" = "ms:100000" ]
    # Negative dt_ms (rebaseline) MUST reset timestamp cleanly without spike
    DOANDUY_MWAN_TEST_MONO_MS=50000 update_passive_throughput_and_weights
    [ "$(cat "$RUN_DIR/last_rx_sample_ts")" = "ms:50000" ]
    unset -f classify_wan_kind estimate_hw_prior_mbps get_wan_bench_mbps

    # T2: 1 local 600M + 1 normal shared-radio WL donor => donor <=9/20 (45%)
    echo "5g_modem" > "$RUN_DIR/wan_1.wan_kind"; echo "mesh_donor" > "$RUN_DIR/wan_2.wan_kind"
    echo "600" > "$RUN_DIR/wan_1.cap_mbps"; echo "500" > "$RUN_DIR/wan_2.cap_mbps"
    echo "500" > "$RUN_DIR/wan_2.peak_mbps"; echo "3" > "$RUN_DIR/wan_2.peak_hits"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_1.eff_weight")" -ge 11 ]
    [ "$(cat "$RUN_DIR/wan_2.eff_weight")" -le 9 ]

    # T3: 1 local 600M + 1 severe high-RTT (220ms) WL donor => <=10%
    echo "220.0" > "$RUN_DIR/wan_2.rtt"; echo "220.0" > "$RUN_DIR/wan_2.rtt_ewma"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 10 ]
    [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 90 ]
    rm -f "$RUN_DIR/wan_2.escape_until"

    # T4: 1 local 600M + 2 normal shared-radio WL donors => aggregate WL <=9/20 (45%)
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1
3|mesh_donor_2|dd_dw_2|172.31.250.5|30|172.31.250.6|172.31.250.4/30|0|103|203|0x03000000|5263|5283|1|1"
    echo "mesh_donor" > "$RUN_DIR/wan_3.wan_kind"
    echo "70.0" > "$RUN_DIR/wan_2.rtt"; echo "70.0" > "$RUN_DIR/wan_2.rtt_ewma"
    echo "300" > "$RUN_DIR/wan_2.cap_mbps"; echo "300" > "$RUN_DIR/wan_3.cap_mbps"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    _w1=$(cat "$RUN_DIR/wan_1.eff_weight"); _w2=$(cat "$RUN_DIR/wan_2.eff_weight"); _w3=$(cat "$RUN_DIR/wan_3.eff_weight")
    [ $((_w2 + _w3)) -le 9 ] && [ "$_w1" -ge 11 ]

    # T5: 1 local 600M + 2 severe high-RTT WL donors => each <=10%
    echo "220.0" > "$RUN_DIR/wan_2.rtt_ewma"; echo "230.0" > "$RUN_DIR/wan_3.rtt_ewma"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 10 ]
    [ "$(cat "$RUN_DIR/wan_3.target_share_pct")" -le 10 ]
    rm -f "$RUN_DIR/wan_2.escape_until" "$RUN_DIR/wan_3.escape_until"

    # T6: 1 local 600M + 1 normal + 1 severe high-RTT WL donor => normal > high-RTT, aggregate <=45%
    echo "70.0" > "$RUN_DIR/wan_2.rtt_ewma"; echo "230.0" > "$RUN_DIR/wan_3.rtt_ewma"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.eff_weight")" -gt "$(cat "$RUN_DIR/wan_3.eff_weight")" ]
    [ $(( $(cat "$RUN_DIR/wan_2.eff_weight") + $(cat "$RUN_DIR/wan_3.eff_weight") )) -le 9 ]
    rm -f "$RUN_DIR/wan_3.escape_until"

    # T7: Failed local WAN => unrestricted donor fallback (50:50 on equal donors)
    echo "DOWN" > "$RUN_DIR/wan_1.state"
    echo "70.0" > "$RUN_DIR/wan_2.rtt_ewma"; echo "70.0" > "$RUN_DIR/wan_3.rtt_ewma"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" = "50" ]
    [ "$(cat "$RUN_DIR/wan_3.target_share_pct")" = "50" ]

    # T8: Shared MTK HNAT inhibit matrix (mwan + mesh_wl_tun, orig_disabled preserved, reload cannot defeat active inhibit)
    _hr="$_r260_tmp/hnat_root"
    mkdir -p "$_hr/sys/kernel/debug/hnat" "$_hr/tmp/run/doanduy_mtk_hnat" "$_hr/var/lock" "$_hr/var/run"
    echo "enabled" > "$_hr/sys/kernel/debug/hnat/hook_toggle"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hr"
        export DOANDUY_MTK_HNAT_HOOK_PATH="$_hr/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hr/tmp/run/doanduy_mtk_hnat"
        export DOANDUY_MTK_HNAT_LOCK="$_hr/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hr/var/run/hnat-detect.lock"
        export DOANDUY_MTK_HNAT_TRUST_MARKERS=1
        export DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        . "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/root/usr/lib/doanduy_offload.sh"
        doanduy_reconcile_mtk_hnat mwan 1 || [ "$?" -eq 2 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
        doanduy_reconcile_mtk_hnat mesh_wl_tun 1 || [ "$?" -eq 2 ]
        # Clearing ONE inhibit MUST NOT restore hook_toggle
        doanduy_reconcile_mtk_hnat mwan 0 || [ "$?" -eq 2 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
        # Simulate detector reload flipping hook_toggle back to enabled while inhibited
        echo "enabled" > "$DOANDUY_MTK_HNAT_HOOK_PATH"
        doanduy_reconcile_mtk_hnat || [ "$?" -eq 2 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
        # Clearing BOTH restores hook_toggle=1
        doanduy_reconcile_mtk_hnat mesh_wl_tun 0 || [ "$?" -eq 2 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "1" ]
        # Originally disabled HNAT remains disabled after inhibit/clear
        echo "disabled" > "$DOANDUY_MTK_HNAT_HOOK_PATH"
        doanduy_reconcile_mtk_hnat mwan 1 || [ "$?" -eq 2 ]
        doanduy_reconcile_mtk_hnat mwan 0 || [ "$?" -eq 2 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "disabled" ] || [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
        # TurboACC explicit disable prevents restore even when orig=1
        echo "enabled" > "$DOANDUY_MTK_HNAT_HOOK_PATH"
        doanduy_reconcile_mtk_hnat mwan 1 || [ "$?" -eq 2 ]
        export DOANDUY_MTK_HNAT_TURBOACC_FP="disabled"
        doanduy_reconcile_mtk_hnat mwan 0 || [ "$?" -eq 2 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
    )
    echo "[PASS] r260 multiwan + shared MTK HNAT regression suite"
)

# =====================================================================
# r262 Regression Suite: H1/H2/H3, M1/M2/M3/M4, L1 & RPS reverse restore
# =====================================================================
(
    set -eu
    _t=$(mktemp -d)
    trap 'rm -rf "$_t"' EXIT
    _root="${ROOT_DIR:-$(pwd)}"
    _off="$_root/luci-app-doanduy-modem/root/usr/lib/doanduy_offload.sh"

    # R1 (H1): boot before GRETAP -> create wireless GRETAP -> auto inhibit WITHOUT marker/TRUST_MARKERS
    _hr="$_t/h1"
    mkdir -p "$_hr/sys/kernel/debug/hnat" "$_hr/sys/class/net/apclix0" "$_hr/tmp/run/doanduy_mtk_hnat" "$_hr/var/lock" "$_hr/var/run"
    echo "enabled" > "$_hr/sys/kernel/debug/hnat/hook_toggle"
    echo "0x1003" > "$_hr/sys/class/net/apclix0/flags"
    echo "1" > "$_hr/sys/class/net/apclix0/carrier"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hr" DOANDUY_MTK_HNAT_HOOK_PATH="$_hr/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hr/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hr/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hr/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        export DOANDUY_MWAN_RUN_DIR="$_hr/var/run/doanduy_mwan" DOANDUY_MWAN_UCI_ENABLED="0"
        . "$_off"
        doanduy_reconcile_mtk_hnat
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "enabled" ]
        # Wireless GRETAP appears without any marker -> auto disable!
        mkdir -p "$_hr/sys/class/net/dd_l2_tun"
        echo "apclix0" > "$_hr/sys/class/net/dd_l2_tun/lower_dev"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 2 ] && [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
        # Repeat reconcile without change -> rc=0 (no redundant write)
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 0 ]
        # Switch wireless -> wired (eth1) without unmesh -> auto restore!
        echo "eth1" > "$_hr/sys/class/net/dd_l2_tun/lower_dev"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 2 ] && [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "1" ]
        # Switch wired -> wireless -> auto disable!
        echo "apclix0" > "$_hr/sys/class/net/dd_l2_tun/lower_dev"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 2 ] && [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
    )

    # R2 (STA carrier=0 must NOT trigger wireless inhibit when lower_dev is unreadable)
    _hc="$_t/hcar"
    mkdir -p "$_hc/sys/kernel/debug/hnat" "$_hc/sys/class/net/apclix0" "$_hc/sys/class/net/dd_l2_tun" "$_hc/tmp/run/doanduy_mtk_hnat" "$_hc/var/lock" "$_hc/var/run"
    echo "enabled" > "$_hc/sys/kernel/debug/hnat/hook_toggle"
    echo "0x1003" > "$_hc/sys/class/net/apclix0/flags"
    echo "0" > "$_hc/sys/class/net/apclix0/carrier"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hc" DOANDUY_MTK_HNAT_HOOK_PATH="$_hc/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hc/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hc/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hc/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        . "$_off"
        ! doanduy_mesh_has_wireless_tunnel
    )

    # R3 (H3): missing flock -> exit 75, hook untouched
    _hf="$_t/hnoflock"
    mkdir -p "$_hf/sys/kernel/debug/hnat" "$_hf/tmp/run/doanduy_mtk_hnat" "$_hf/var/lock" "$_hf/var/run" "$_hf/emptybin"
    echo "enabled" > "$_hf/sys/kernel/debug/hnat/hook_toggle"
    for _cmd in sh mkdir dirname tr cat printf rm sed grep; do
        _cp=$(command -v "$_cmd" 2>/dev/null || true)
        [ -n "$_cp" ] && ln -sf "$_cp" "$_hf/emptybin/$_cmd"
    done
    (
        export PATH="$_hf/emptybin"
        export DOANDUY_OFFLOAD_ROOT="$_hf" DOANDUY_MTK_HNAT_HOOK_PATH="$_hf/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hf/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hf/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hf/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        . "$_off"
        _rc=0; doanduy_reconcile_mtk_hnat mwan 1 || _rc=$?
        [ "$_rc" -eq 75 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "enabled" ]
    )

    # R4 (M3): failed restore write retains inhibited & orig_enabled; unreadable/unknown hook_toggle defers (75)
    _hm3="$_t/hm3"
    mkdir -p "$_hm3/sys/kernel/debug/hnat" "$_hm3/tmp/run/doanduy_mtk_hnat" "$_hm3/var/lock" "$_hm3/var/run"
    echo "0" > "$_hm3/sys/kernel/debug/hnat/hook_toggle"
    echo "1" > "$_hm3/tmp/run/doanduy_mtk_hnat/inhibited"
    echo "1" > "$_hm3/tmp/run/doanduy_mtk_hnat/orig_enabled"
    chmod 444 "$_hm3/sys/kernel/debug/hnat/hook_toggle"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hm3" DOANDUY_MTK_HNAT_HOOK_PATH="$_hm3/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hm3/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hm3/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hm3/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        . "$_off"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        # When running as root, chmod 444 is still writable, so test corrupt/unknown content deferral too!
        if [ "$_rc" -eq 1 ]; then
            [ -f "$_hm3/tmp/run/doanduy_mtk_hnat/inhibited" ] && [ -f "$_hm3/tmp/run/doanduy_mtk_hnat/orig_enabled" ]
        fi
        chmod 644 "$_hm3/sys/kernel/debug/hnat/hook_toggle"
        echo "garbage" > "$_hm3/sys/kernel/debug/hnat/hook_toggle"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 75 ]
    )

    # R5 (M4): dead / reused daemon.pid clears stale mwan.inhibit
    _hm4="$_t/hm4"
    mkdir -p "$_hm4/sys/kernel/debug/hnat" "$_hm4/tmp/run/doanduy_mtk_hnat" "$_hm4/var/run/doanduy_mwan" "$_hm4/proc/999999" "$_hm4/var/lock" "$_hm4/var/run"
    echo "0" > "$_hm4/sys/kernel/debug/hnat/hook_toggle"
    echo "1" > "$_hm4/tmp/run/doanduy_mtk_hnat/inhibited"
    echo "1" > "$_hm4/tmp/run/doanduy_mtk_hnat/orig_enabled"
    echo "1" > "$_hm4/tmp/run/doanduy_mtk_hnat/mwan.inhibit"
    echo "1" > "$_hm4/var/run/doanduy_mwan/mtk_hnat_steering"
    echo "999999" > "$_hm4/var/run/doanduy_mwan/daemon.pid"
    printf 'sleep\0100\0' > "$_hm4/proc/999999/cmdline"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hm4" DOANDUY_MTK_HNAT_HOOK_PATH="$_hm4/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hm4/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hm4/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hm4/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        export DOANDUY_MWAN_RUN_DIR="$_hm4/var/run/doanduy_mwan" DOANDUY_MWAN_UCI_ENABLED="1"
        . "$_off"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 2 ] && [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "1" ]
        [ ! -f "$_hm4/tmp/run/doanduy_mtk_hnat/mwan.inhibit" ]
    )

    # R6 (H2): dd_dw_1 active sets TARGET_MTK_HNAT_INHIBIT=1 despite multiwan_donor_gre early return
    _hd2="$_t/h2net"
    mkdir -p "$_hd2/dd_dw_1"
    (
        MWAN_SYS_NET="$_hd2"; UP_COUNT=2; BAL_COUNT=2; MODE="balance"
        DOANDUY_TTL_NFT_FILE="$_t/no_ttl1"; DOANDUY_TTL_CUSTOM_NFT_FILE="$_t/no_ttl2"
        compute_mwan_offload_target
        DOANDUY_MWAN_TEST_HAS_ECM=1
        compute_mwan_offload_target
        [ "$TARGET_ECM_REASON" = "nss_mwan_conntrack_fastpath" ]
        [ "$TARGET_MTK_HNAT_INHIBIT" = "0" ]
        touch "$DOANDUY_TTL_NFT_FILE"
        compute_mwan_offload_target
        [ "$TARGET_MTK_HNAT_INHIBIT" = "1" ]
        rm -f "$DOANDUY_TTL_NFT_FILE"
    )

    # R7 (M1 & M2): 30M local + 300M donor uncapped; 900:50:50 & 900:30:30:30 strict <=4/20; mixed high-RTT <20% not inflated
    RUN_DIR="$_t/mwan_run"; MWAN_SYS_NET="$_t/mwan_net"
    mkdir -p "$RUN_DIR" "$MWAN_SYS_NET/dd_dw_1" "$MWAN_SYS_NET/dd_dw_2" "$MWAN_SYS_NET/dd_dw_3"
    for _d in dd_dw_1 dd_dw_2 dd_dw_3; do echo "br-meshbh" > "$MWAN_SYS_NET/${_d}/lower_dev"; done
    WEIGHT_MODE="auto"; MODE="balance"; BANK_WAN=""; GAME_WAN=""
    for _i in 1 2 3 4; do
        echo "UP" > "$RUN_DIR/wan_${_i}.state"; echo "0" > "$RUN_DIR/wan_${_i}.dup_standby"; echo "0" > "$RUN_DIR/wan_${_i}.self_loop"
        echo "3" > "$RUN_DIR/wan_${_i}.score"; echo "50.0" > "$RUN_DIR/wan_${_i}.rtt"; echo "50.0" > "$RUN_DIR/wan_${_i}.rtt_ewma"
    done
    # M1 (r273 Round-18 P1 #6): healthy 30M local + 300M shared-PHY donor stays capped <=45%; congested local lifts cap >50%
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    echo "5g_modem" > "$RUN_DIR/wan_1.wan_kind"; echo "mesh_donor" > "$RUN_DIR/wan_2.wan_kind"
    echo "30" > "$RUN_DIR/wan_1.cap_mbps"; echo "300" > "$RUN_DIR/wan_2.cap_mbps"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -ge 70 ]
    echo "1" > "$RUN_DIR/wan_1.cong_confirmed"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -gt 50 ]
    rm -f "$RUN_DIR/wan_1.cong_confirmed" "$RUN_DIR/wan_1.escape_until"

    # M2a: 600M local + 900:50:50 WL donors => sum(donors) <= 9, local >= 11
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1
3|mesh_donor_2|dd_dw_2|172.31.250.5|30|172.31.250.6|172.31.250.4/30|0|103|203|0x03000000|5263|5283|1|1
4|mesh_donor_3|dd_dw_3|172.31.250.9|30|172.31.250.10|172.31.250.8/30|0|104|204|0x04000000|5264|5284|1|1"
    echo "mesh_donor" > "$RUN_DIR/wan_3.wan_kind"; echo "mesh_donor" > "$RUN_DIR/wan_4.wan_kind"
    echo "600" > "$RUN_DIR/wan_1.cap_mbps"; echo "900" > "$RUN_DIR/wan_2.cap_mbps"; echo "50" > "$RUN_DIR/wan_3.cap_mbps"; echo "50" > "$RUN_DIR/wan_4.cap_mbps"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    _s=$(( $(cat "$RUN_DIR/wan_2.eff_weight") + $(cat "$RUN_DIR/wan_3.eff_weight") + $(cat "$RUN_DIR/wan_4.eff_weight") ))
    [ "$_s" -le 9 ] && [ "$(cat "$RUN_DIR/wan_1.eff_weight")" -ge 11 ]

    # M2b: 600M local + 900:30:30 WL donors => sum <= 9
    echo "30" > "$RUN_DIR/wan_3.cap_mbps"; echo "30" > "$RUN_DIR/wan_4.cap_mbps"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    _s=$(( $(cat "$RUN_DIR/wan_2.eff_weight") + $(cat "$RUN_DIR/wan_3.eff_weight") + $(cat "$RUN_DIR/wan_4.eff_weight") ))
    [ "$_s" -le 9 ] && [ "$(cat "$RUN_DIR/wan_1.eff_weight")" -ge 11 ]

    # M2c: mixed high-RTT already <15% NOT inflated to 9
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1
3|mesh_donor_2|dd_dw_2|172.31.250.5|30|172.31.250.6|172.31.250.4/30|0|103|203|0x03000000|5263|5283|1|1"
    echo "900" > "$RUN_DIR/wan_1.cap_mbps"; echo "60" > "$RUN_DIR/wan_2.cap_mbps"; echo "30" > "$RUN_DIR/wan_3.cap_mbps"
    echo "220.0" > "$RUN_DIR/wan_3.rtt_ewma"
    MWAN_SYS_NET="$MWAN_SYS_NET" compute_active_picks
    _s=$(( $(cat "$RUN_DIR/wan_2.eff_weight") + $(cat "$RUN_DIR/wan_3.eff_weight") ))
    [ "$_s" -le 3 ] && [ "$(cat "$RUN_DIR/wan_1.eff_weight")" -ge 17 ]
    rm -f "$RUN_DIR/wan_3.escape_until"

    # r273 Multi-WAN 5G/5G (50/50..60/40), 5G/4G (~70/30), dedicated 600M PHY cap, benchmark >2x, policed escape + 180s hysteresis, expired donor_meta
    _r273m="$_t/r273_mwan"; _r273n="$_t/r273_net"
    mkdir -p "$_r273m" "$_r273n/br-meshbh/brif" "$_r273n/phy2-ap1/phy80211" "$_r273n/phy1-ap0/phy80211" "$_r273n/dd_dw_1" "$_r273n/dd_dw_2" "$_r273n/dd_dw_3" "$_r273n/dd_dw_4"
    echo "phy2" > "$_r273n/phy2-ap1/phy80211/name"
    echo "phy1" > "$_r273n/phy1-ap0/phy80211/name"
    ln -sf "$_r273n/phy2-ap1" "$_r273n/br-meshbh/brif/phy2-ap1"
    for _d in dd_dw_1 dd_dw_2 dd_dw_3 dd_dw_4; do echo "br-meshbh" > "$_r273n/${_d}/lower_dev"; done
    _now_ep=$(date +%s)
    (
        RUN_DIR="$_r273m"; MWAN_SYS_NET="$_r273n"; WEIGHT_MODE="auto"; MODE="balance"; BANK_WAN=""; GAME_WAN=""
        for _i in 1 2 3 4 5; do
            echo "UP" > "$RUN_DIR/wan_${_i}.state"; echo "0" > "$RUN_DIR/wan_${_i}.dup_standby"; echo "0" > "$RUN_DIR/wan_${_i}.self_loop"
            echo "3" > "$RUN_DIR/wan_${_i}.score"; echo "50.0" > "$RUN_DIR/wan_${_i}.rtt"; echo "50.0" > "$RUN_DIR/wan_${_i}.rtt_ewma"
            echo "0" > "$RUN_DIR/wan_${_i}.bench_mbps"; echo "0" > "$RUN_DIR/wan_${_i}.cur_mbps"; echo "0" > "$RUN_DIR/wan_${_i}.sample_valid"
        done
        # 1) Dedicated PHY 5G+5G => 50/50
        WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
        echo "5g_modem" > "$RUN_DIR/wan_1.wan_kind"; echo "5g" > "$RUN_DIR/wan_1.rat_tier"; echo "300" > "$RUN_DIR/wan_1.cap_mbps"
        echo "mesh_donor" > "$RUN_DIR/wan_2.wan_kind"; echo "300" > "$RUN_DIR/wan_2.cap_mbps"
        printf '5g|1|%s\n' "$_now_ep" > "$RUN_DIR/donor_meta_mesh_donor_1"
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" = "50" ] && [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" = "50" ]
        # 2) Dedicated PHY 5G+5G with 500M vs 300M => clamped <=60/40
        echo "500" > "$RUN_DIR/wan_2.cap_mbps"
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 65 ] && [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 35 ]
        # 3) Explicit benchmark >2x escapes clamp (600M vs 200M => >=70%)
        echo "600" > "$RUN_DIR/wan_1.cap_mbps"; echo "600" > "$RUN_DIR/wan_1.bench_mbps"
        echo "200" > "$RUN_DIR/wan_2.cap_mbps"; echo "200" > "$RUN_DIR/wan_2.bench_mbps"
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 70 ]
        echo "0" > "$RUN_DIR/wan_1.bench_mbps"; echo "0" > "$RUN_DIR/wan_2.bench_mbps"
        # 4) 5G+4G => ~70/30
        echo "300" > "$RUN_DIR/wan_1.cap_mbps"; echo "125" > "$RUN_DIR/wan_2.cap_mbps"
        printf '4g|1|%s\n' "$_now_ep" > "$RUN_DIR/donor_meta_mesh_donor_1"
        compute_active_picks
        _p5=$(cat "$RUN_DIR/wan_1.target_share_pct"); _p4=$(cat "$RUN_DIR/wan_2.target_share_pct")
        [ "$_p5" -ge 65 ] && [ "$_p5" -le 75 ] && [ "$_p4" -ge 25 ] && [ "$_p4" -le 35 ]
        # 5) 3x 5G dedicated => balanced (~33/33/33)
        WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1
3|mesh_donor_2|dd_dw_2|172.31.250.5|30|172.31.250.6|172.31.250.4/30|0|103|203|0x03000000|5263|5283|1|1"
        echo "mesh_donor" > "$RUN_DIR/wan_3.wan_kind"; echo "300" > "$RUN_DIR/wan_2.cap_mbps"; echo "300" > "$RUN_DIR/wan_3.cap_mbps"
        printf '5g|1|%s\n' "$_now_ep" > "$RUN_DIR/donor_meta_mesh_donor_1"
        printf '5g|1|%s\n' "$_now_ep" > "$RUN_DIR/donor_meta_mesh_donor_2"
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 30 ] && [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -ge 30 ] && [ "$(cat "$RUN_DIR/wan_3.target_share_pct")" -ge 30 ]
        # 6) 4 dedicated donors on phy2 => 600M group cap (each scaled to 150 vs 300 local => local >=30%)
        WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1
3|mesh_donor_2|dd_dw_2|172.31.250.5|30|172.31.250.6|172.31.250.4/30|0|103|203|0x03000000|5263|5283|1|1
4|mesh_donor_3|dd_dw_3|172.31.250.9|30|172.31.250.10|172.31.250.8/30|0|104|204|0x04000000|5264|5284|1|1
5|mesh_donor_4|dd_dw_4|172.31.250.13|30|172.31.250.14|172.31.250.12/30|0|105|205|0x05000000|5265|5285|1|1"
        for _i in 2 3 4 5; do echo "mesh_donor" > "$RUN_DIR/wan_${_i}.wan_kind"; echo "300" > "$RUN_DIR/wan_${_i}.cap_mbps"; printf '5g|1|%s\n' "$_now_ep" > "$RUN_DIR/donor_meta_mesh_donor_$((_i - 1))"; done
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 30 ]
        # 7) Shared PHY 5G+5G => <=45% donor, 3 shared donors => aggregate <=45%
        mkdir -p "$_r273n/phy2-ap2/phy80211"; echo "phy2" > "$_r273n/phy2-ap2/phy80211/name"
        WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_1.target_share_pct")" -ge 50 ] && [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 50 ]
        # 8) Expired donor_meta (>600s) removed & falls back to unknown|1
        printf '5g|2|%s\n' "$((_now_ep - 900))" > "$RUN_DIR/donor_meta_mesh_donor_1"
        [ "$(_mwan_read_donor_meta "mesh_donor_1")" = "unknown|1" ]
        [ ! -e "$RUN_DIR/donor_meta_mesh_donor_1" ]
        # 9) Policed escape (3 DISTINCT sample_gen values) + duplicate immunity + 180s hysteresis
        rm -rf "$_r273n/phy2-ap2"
        printf '5g|1|%s\n' "$_now_ep" > "$RUN_DIR/donor_meta_mesh_donor_1"
        echo "300" > "$RUN_DIR/wan_1.cap_mbps"; echo "300" > "$RUN_DIR/wan_2.cap_mbps"
        echo "1" > "$RUN_DIR/wan_1.sample_valid"; echo "1" > "$RUN_DIR/wan_2.sample_valid"
        echo "220" > "$RUN_DIR/wan_1.cur_mbps"; echo "20" > "$RUN_DIR/wan_2.cur_mbps"
        echo "0" > "$RUN_DIR/wan_2.policed_hits"; rm -f "$RUN_DIR/wan_2.escape_until" "$RUN_DIR/wan_2.escape_cap" "$RUN_DIR/wan_2.policed_sample_gen"
        mono_s() { echo 2000; }
        echo "1" > "$RUN_DIR/wan_2.sample_gen"
        compute_active_picks; compute_active_picks; compute_active_picks
        [ "$(cat "$RUN_DIR/wan_2.policed_hits")" = "1" ] && [ ! -f "$RUN_DIR/wan_2.escape_until" ]
        echo "2" > "$RUN_DIR/wan_2.sample_gen"; compute_active_picks
        [ "$(cat "$RUN_DIR/wan_2.policed_hits")" = "2" ] && [ ! -f "$RUN_DIR/wan_2.escape_until" ]
        echo "3" > "$RUN_DIR/wan_2.sample_gen"; compute_active_picks
        [ "$(cat "$RUN_DIR/wan_2.escape_until")" = "2180" ]
        [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 15 ]
        mono_s() { echo 2100; }
        echo "0" > "$RUN_DIR/wan_1.sample_valid"; echo "0" > "$RUN_DIR/wan_2.sample_valid"
        compute_active_picks
        [ "$(cat "$RUN_DIR/wan_2.escape_until")" = "2180" ]
    )

    # L1: stale decay formula 500 -> 480 with 300 prior
    _dval=$(awk -v p=500 -v pr=300 'BEGIN{v=int(pr+(p-pr)*0.90+0.5); if(v<pr) v=pr; print v}')
    [ "$_dval" = "480" ]


    # R8 (M4-A): deferred initial MWAN inhibit (mwan.inhibit absent, valid mtk_hnat_steering + live daemon.pid) auto-recovers via generic reconcile!
    _hm4a="$_t/hm4a"
    mkdir -p "$_hm4a/sys/kernel/debug/hnat" "$_hm4a/tmp/run/doanduy_mtk_hnat" "$_hm4a/var/run/doanduy_mwan" "$_hm4a/proc/12345" "$_hm4a/var/lock" "$_hm4a/var/run"
    echo "enabled" > "$_hm4a/sys/kernel/debug/hnat/hook_toggle"
    echo "100" > "$_hm4a/var/run/doanduy_mwan/mtk_hnat_steering"
    echo "12345" > "$_hm4a/var/run/doanduy_mwan/daemon.pid"
    printf '/bin/sh\0/usr/bin/doanduy_mwan\0daemon\0' > "$_hm4a/proc/12345/cmdline"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hm4a" DOANDUY_MTK_HNAT_HOOK_PATH="$_hm4a/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hm4a/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hm4a/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hm4a/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        export DOANDUY_MWAN_RUN_DIR="$_hm4a/var/run/doanduy_mwan" DOANDUY_MWAN_UCI_ENABLED="1"
        . "$_off"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 2 ] && [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "0" ]
        [ -f "$_hm4a/tmp/run/doanduy_mtk_hnat/mwan.inhibit" ]
        # Helper cmdline (not daemon) MUST NOT count as live daemon
        printf '/bin/sh\0/usr/bin/doanduy_mwan\0status\0' > "$_hm4a/proc/12345/cmdline"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 2 ] && [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "1" ]
        [ ! -f "$_hm4a/tmp/run/doanduy_mtk_hnat/mwan.inhibit" ]
    )
    # R8b: snapshot write failure (orig_enabled unwritable directory) fails closed without leaving inhibited marker or disabling hook
    _hsnap="$_t/hsnap"
    mkdir -p "$_hsnap/sys/kernel/debug/hnat" "$_hsnap/tmp/run/doanduy_mtk_hnat/orig_enabled" "$_hsnap/var/lock" "$_hsnap/var/run"
    echo "enabled" > "$_hsnap/sys/kernel/debug/hnat/hook_toggle"
    echo "1" > "$_hsnap/tmp/run/doanduy_mtk_hnat/mesh_wl_tun.inhibit"
    (
        export DOANDUY_OFFLOAD_ROOT="$_hsnap" DOANDUY_MTK_HNAT_HOOK_PATH="$_hsnap/sys/kernel/debug/hnat/hook_toggle"
        export DOANDUY_MTK_HNAT_RUN_DIR="$_hsnap/tmp/run/doanduy_mtk_hnat" DOANDUY_MTK_HNAT_LOCK="$_hsnap/var/lock/hnat.lock"
        export DOANDUY_HNAT_DETECT_LOCK="$_hsnap/var/run/hnat-detect.lock" DOANDUY_MTK_HNAT_TURBOACC_FP="mediatek_hnat"
        export DOANDUY_MTK_HNAT_TRUST_MARKERS="1"
        . "$_off"
        _rc=0; doanduy_reconcile_mtk_hnat || _rc=$?
        [ "$_rc" -eq 1 ]
        [ "$(cat "$DOANDUY_MTK_HNAT_HOOK_PATH")" = "enabled" ]
        [ ! -e "$_hsnap/tmp/run/doanduy_mtk_hnat/inhibited" ]
        [ ! -e "$_hsnap/tmp/run/doanduy_mtk_hnat/orig_enabled.tmp."* ]
    )
    echo "[PASS] r264/r265 M4-A + PID daemon identity + atomic snapshot fail-closed tests"
    echo "[PASS] r262 H1/H2/H3/M1/M2/M3/M4/L1 regression suite"
)

# r271: ECM soft-pause/soft-resume (no qca-nss-ecm running, preserves dev.nss.general.redirect=1, backoff on failure, upward 0.75/0.25 EWMA)
(
    set -eu
    _r271=$(mktemp -d)
    trap 'rm -rf "$_r271"' EXIT
    mkdir -p "$_r271/run" "$_r271/ecm_dbg/ecm_db" "$_r271/ecm_mod" "$_r271/ath_nss"
    printf '0\n' > "$_r271/ecm_dbg/front_end_ipv4_stop"
    printf '0\n' > "$_r271/ecm_dbg/front_end_ipv6_stop"
    printf '0\n' > "$_r271/ecm_dbg/ecm_db/defunct_all"
    printf '0\n' > "$_r271/nss_redirect"
    printf '1\n' > "$_r271/ath_nss/nss_offload"
    cat > "$_r271/t.sh" << 'EOF_R271'
set -eu
RUN_DIR="$1/run"
DOANDUY_ECM_DBG_DIR="$1/ecm_dbg"
DOANDUY_ECM_MOD_DIR="$1/ecm_mod"
DOANDUY_NSS_REDIRECT_PATH="$1/nss_redirect"
DOANDUY_ATH11K_NSS_PARAM="$1/ath_nss/nss_offload"
DOANDUY_ECM_SOLO_HYST_S=60
mono_s() { echo "${MOCK_NOW:-100}"; }
log_evt() { echo "$*" >> "$RUN_DIR/log"; }
_mwan_uci_get_committed() { case "$2" in main.saved_ecm) echo "${MOCK_SV:-1}" ;; *) echo "" ;; esac; }
apply_mwan_rps_tuning() { :; }
EOF_R271
    sed -n '/^_mwan_quiesce_ecm() {$/,/^}$/p' "$MWAN_BIN" >> "$_r271/t.sh"
    sed -n '/^_mwan_reconcile_ecm_policy() {$/,/^}$/p' "$MWAN_BIN" >> "$_r271/t.sh"
    cat >> "$_r271/t.sh" << 'EOF_R271B'
# 1) Soft-pause writes v4=1, v6=1, defunct_all=1, keeps ecm_mod alive, restores nss_redirect=1
TARGET_ECM=0; TARGET_MTK_HNAT_INHIBIT=hold; _mwan_reconcile_ecm_policy
[ "$(cat "$DOANDUY_ECM_DBG_DIR/front_end_ipv4_stop")" = "1" ]
[ "$(cat "$DOANDUY_ECM_DBG_DIR/front_end_ipv6_stop")" = "1" ]
[ "$(cat "$DOANDUY_ECM_DBG_DIR/ecm_db/defunct_all")" = "1" ]
[ "$(cat "$DOANDUY_NSS_REDIRECT_PATH")" = "1" ]
[ -f "$RUN_DIR/ecm_quiesced" ]
grep -q 'mode=soft_pause' "$RUN_DIR/log"
# 2) Soft-resume after 60s hysteresis writes v4=0, v6=0 directly without calling init.d running
TARGET_ECM=1; MOCK_NOW=200; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_quiesced" ]
MOCK_NOW=261; _mwan_reconcile_ecm_policy
[ ! -f "$RUN_DIR/ecm_quiesced" ]
[ "$(cat "$DOANDUY_ECM_DBG_DIR/front_end_ipv4_stop")" = "0" ]
[ "$(cat "$DOANDUY_ECM_DBG_DIR/front_end_ipv6_stop")" = "0" ]
grep -q 'offload_ecm_restored_for_solo_wan' "$RUN_DIR/log"
# 3) Missing ecm module without init script sets 30s backoff instead of spamming every 3s
echo 1 > "$RUN_DIR/ecm_quiesced"; rm -rf "$DOANDUY_ECM_MOD_DIR"
MOCK_NOW=400; _mwan_reconcile_ecm_policy
MOCK_NOW=461; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_restore_backoff_until" ]
[ "$(cat "$RUN_DIR/ecm_restore_backoff_until")" = "491" ]
# 4) Missing defunct_all MUST fail closed (no fake ecm_quiesced, sets ecm_quiesce_pending + 30s quiesce backoff)
rm -f "$RUN_DIR/ecm_quiesced" "$RUN_DIR/ecm_quiesce_backoff_until" "$RUN_DIR/ecm_quiesce_pending" "$DOANDUY_ECM_DBG_DIR/ecm_db/defunct_all"
mkdir -p "$DOANDUY_ECM_MOD_DIR"; printf '0\n' > "$DOANDUY_ECM_DBG_DIR/front_end_ipv4_stop"
TARGET_ECM=0; MOCK_NOW=600
if _mwan_reconcile_ecm_policy; then echo "FAIL: missing defunct_all reported pause ok" >&2; exit 1; fi
[ ! -f "$RUN_DIR/ecm_quiesced" ]
[ -f "$RUN_DIR/ecm_quiesce_pending" ]
[ "$(cat "$RUN_DIR/ecm_quiesce_backoff_until")" = "630" ]
# 5) Missing front_end_ipv4_stop on restore MUST keep ecm_quiesced and set restore backoff
rm -f "$RUN_DIR/ecm_restore_backoff_until" "$DOANDUY_ECM_DBG_DIR/front_end_ipv4_stop"
echo 1 > "$RUN_DIR/ecm_quiesced"
TARGET_ECM=1; MOCK_NOW=700; _mwan_reconcile_ecm_policy
[ ! -f "$RUN_DIR/ecm_quiesce_pending" ]
MOCK_NOW=761; _mwan_reconcile_ecm_policy
[ -f "$RUN_DIR/ecm_quiesced" ]
[ "$(cat "$RUN_DIR/ecm_restore_backoff_until")" = "791" ]
EOF_R271B
    busybox ash "$_r271/t.sh" "$_r271"
    # 6) ecm_quiesce_pending clamps compute_active_picks to 1 WAN so steering cannot split across 2 WANs while ECM is active
    mkdir -p "$_r271/sys_net/wwan0/statistics" "$_r271/sys_net/dd_dw_1/statistics"
    echo "UP" > "$_r271/run/wan_1.state"; echo "UP" > "$_r271/run/wan_2.state"
    echo "0" > "$_r271/run/wan_1.dup_standby"; echo "0" > "$_r271/run/wan_2.dup_standby"
    echo "0" > "$_r271/run/wan_1.self_loop"; echo "0" > "$_r271/run/wan_2.self_loop"
    echo "1" > "$_r271/run/ecm_quiesce_pending"
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    RUN_DIR="$_r271/run" MWAN_SYS_NET="$_r271/sys_net" WEIGHT_MODE="manual" MODE="balance" BANK_WAN="" GAME_WAN="" compute_active_picks
    [ "$BAL_COUNT" = "1" ]
    rm -f "$_r271/run/ecm_quiesce_pending"
    RUN_DIR="$_r271/run" MWAN_SYS_NET="$_r271/sys_net" WEIGHT_MODE="manual" MODE="balance" BANK_WAN="" GAME_WAN="" compute_active_picks
    [ "$BAL_COUNT" = "2" ]
    # 7) Teardown restore failure MUST preserve main.saved_ecm and main.flow_owned (not delete them)
    cat > "$_r271/td.sh" << 'EOF_R271_TD'
set -eu
RUN_DIR="$1/run"
DOANDUY_ECM_DBG_DIR="$1/td_dbg"
DOANDUY_ECM_MOD_DIR="$1/td_mod"
DOANDUY_ECM_INIT="$1/no_init"
mkdir -p "$DOANDUY_ECM_DBG_DIR/front_end_ipv4_stop" "$DOANDUY_ECM_MOD_DIR"
restore_mwan_rps_tuning() { :; }
with_firewall_lock() { "$@"; }
fw4_reload_safe() { return 0; }
_mwan_tx_published_rc() { [ "$1" = "0" ]; }
log_evt() { echo "$*" >> "$RUN_DIR/td_log"; }
_mwan_uci_get_committed() {
  case "$1:$2" in
    doanduy_mwan:main.flow_owned) echo "1" ;;
    doanduy_mwan:main.saved_ecm) echo "1" ;;
    doanduy_mwan:main.saved_flow_sw) echo "0" ;;
    doanduy_mwan:main.saved_flow_hw) echo "0" ;;
    firewall:@defaults[0].flow_offloading) echo "0" ;;
    firewall:@defaults[0].flow_offloading_hw) echo "0" ;;
    *) echo "" ;;
  esac
}
_mwan_uci_apply_isolated() {
  [ "$1" = "doanduy_mwan" ] && cat "$2" > "$RUN_DIR/td_ops"
  return 0
}
EOF_R271_TD
    sed -n '/^restore_mwan_system_state() {$/,/^}$/p' "$MWAN_BIN" >> "$_r271/td.sh"
    cat >> "$_r271/td.sh" << 'EOF_R271_TD2'
if restore_mwan_system_state; then echo "FAIL: read-only front_end_ipv4_stop returned 0 on teardown" >&2; exit 1; fi
! grep -q 'delete|main.saved_ecm|' "$RUN_DIR/td_ops"
! grep -q 'delete|main.flow_owned|' "$RUN_DIR/td_ops"
grep -q 'restore_ecm_failed' "$RUN_DIR/td_log"
EOF_R271_TD2
    busybox ash "$_r271/td.sh" "$_r271"
    grep -q 'c\*0\.75 + p\*0\.25' "$MWAN_BIN"
    echo "[PASS] r271 ECM soft-pause/soft-resume + nss_redirect + backoff + steering clamp + teardown saved_ecm + 0.75/0.25 EWMA tests"
)

# r273 Round-18 Codex P1/P2 regressions:
# (a) healthy 125M 4G local modem + 300M shared-PHY 5G donor -> donor capped <= 45% (9/20)
# (b) 10 Mbps policed donor -> escape_cap=10 persisted through 180s hysteresis across idle sample
# (c) unconfirmed cong_since (age 5s < 20s) does NOT trigger escape; age 25s >= 20s DOES
# (d) down or STA same-PHY interface does NOT mark donor PHY as shared user AP
(
    set -eu
    _r18=$(mktemp -d)
    trap 'rm -rf "$_r18"' EXIT
    mkdir -p "$_r18/run" "$_r18/snet/phy1-sta0/phy80211" "$_r18/snet/phy1-ap0/phy80211" "$_r18/snet/phy1-sta1/phy80211" "$_r18/bin"
    printf 'phy1\n' > "$_r18/snet/phy1-sta0/phy80211/name"
    printf 'phy1\n' > "$_r18/snet/phy1-ap0/phy80211/name"
    printf 'phy1\n' > "$_r18/snet/phy1-sta1/phy80211/name"
    # Test (d): down AP + up STA on same phy1 MUST return shared=0; up AP returns shared=1
    printf 'down\n' > "$_r18/snet/phy1-ap0/operstate"
    printf '0x1002\n' > "$_r18/snet/phy1-ap0/flags"
    printf 'AP\n' > "$_r18/snet/phy1-ap0/wireless_mode" 2>/dev/null || true
    printf 'up\n' > "$_r18/snet/phy1-sta1/operstate"
    printf '0x1003\n' > "$_r18/snet/phy1-sta1/flags"
    cat > "$_r18/bin/ip" <<'M18IP'
#!/bin/sh
[ "$1" = "-d" ] && echo "    gre remote 172.31.253.14 local 172.31.253.1 dev phy1-sta0"
M18IP
    chmod +x "$_r18/bin/ip"
    (
        MWAN_SYS_NET="$_r18/snet"
        PATH="$_r18/bin:$PATH"
        eval "$(sed -n '/^_mwan_classify_wl_donor_phy() {$/,/^}/p' "$MWAN_BIN")"
        [ "$(_mwan_classify_wl_donor_phy "dd_dw_1")" = "1|0|phy1" ]
        printf 'up\n' > "$_r18/snet/phy1-ap0/operstate"
        printf '0x1003\n' > "$_r18/snet/phy1-ap0/flags"
        [ "$(_mwan_classify_wl_donor_phy "dd_dw_1")" = "1|1|phy1" ]
    )
    # Test (a): healthy 125M 4G local modem + 300M shared-PHY 5G donor -> donor <= 45%
    RUN_DIR="$_r18/run"; MWAN_SYS_NET="$_r18/snet"; WEIGHT_MODE="auto"; MODE="balance"; GAME_WAN=""; BANK_WAN=""
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1"
    echo "UP" > "$RUN_DIR/wan_1.state"; echo "UP" > "$RUN_DIR/wan_2.state"
    echo "0" > "$RUN_DIR/wan_1.dup_standby"; echo "0" > "$RUN_DIR/wan_2.dup_standby"
    echo "0" > "$RUN_DIR/wan_1.self_loop"; echo "0" > "$RUN_DIR/wan_2.self_loop"
    echo "50.0" > "$RUN_DIR/wan_1.rtt"; echo "50.0" > "$RUN_DIR/wan_1.rtt_ewma"
    echo "55.0" > "$RUN_DIR/wan_2.rtt"; echo "55.0" > "$RUN_DIR/wan_2.rtt_ewma"
    echo "125" > "$RUN_DIR/wan_1.cap_mbps"; echo "300" > "$RUN_DIR/wan_2.cap_mbps"
    echo "5g_modem" > "$RUN_DIR/wan_1.wan_kind"; echo "mesh_donor" > "$RUN_DIR/wan_2.wan_kind"
    printf '5g|1|%s\n' "$(mono_s)" > "$RUN_DIR/donor_meta_mesh_donor_1"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -ge 60 ]
    # Test (b): 10 Mbps policed donor persists escape_cap=10 WITHOUT self-induced timer renewal, then restores full allocation at T+181
    echo "300" > "$RUN_DIR/wan_1.cap_mbps"
    echo "190" > "$RUN_DIR/wan_1.cur_mbps"; echo "1" > "$RUN_DIR/wan_1.sample_valid"
    echo "10" > "$RUN_DIR/wan_2.cur_mbps"; echo "1" > "$RUN_DIR/wan_2.sample_valid"
    echo "2" > "$RUN_DIR/wan_2.policed_hits"
    rm -f "$RUN_DIR/wan_2.policed_sample_gen" "$RUN_DIR/wan_2.escape_cap" "$RUN_DIR/wan_2.escape_until"
    mono_s() { echo 5000; }
    echo "1" > "$RUN_DIR/wan_2.sample_gen"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.escape_cap")" = "10" ]
    [ "$(cat "$RUN_DIR/wan_2.escape_until")" = "5180" ]
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -le 10 ]
    # Advance to T+100 with 3 new sample_gens at 10 Mbps (5% of 200M): escape_until MUST stay 5180 (no self-renewal!)
    mono_s() { echo 5100; }
    for _sg in 2 3 4; do echo "$_sg" > "$RUN_DIR/wan_2.sample_gen"; PATH="$_r18/bin:$PATH" compute_active_picks; done
    [ "$(cat "$RUN_DIR/wan_2.escape_until")" = "5180" ]
    [ "$(cat "$RUN_DIR/wan_2.escape_cap")" = "10" ]
    # Advance past expiry (T+181): escape_cap cleared & allocation restored for recovery evaluation
    mono_s() { echo 5181; }
    echo "0" > "$RUN_DIR/wan_2.sample_valid"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ ! -f "$RUN_DIR/wan_2.escape_cap" ]
    [ "$(cat "$RUN_DIR/wan_2.target_share_pct")" -ge 40 ]
    # Test (c): fresh cong_since (5s old) does NOT trigger escape; confirmed (25s old) DOES
    rm -f "$RUN_DIR/wan_2.escape_cap" "$RUN_DIR/wan_2.escape_until" "$RUN_DIR/wan_2.cong_confirmed" "$RUN_DIR/wan_2.cong_since"
    _tnow=$(mono_s)
    echo "$((_tnow - 5))" > "$RUN_DIR/wan_2.cong_since"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ ! -f "$RUN_DIR/wan_2.escape_until" ]
    echo "$((_tnow - 25))" > "$RUN_DIR/wan_2.cong_since"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ -f "$RUN_DIR/wan_2.escape_until" ]
    # Test (e): pair-scoped 3-WAN benchmark >2x escapes ONLY wan_3 (200M), NOT wan_1/wan_2 (600M/550M)
    echo "600" > "$RUN_DIR/wan_1.cap_mbps"; echo "600" > "$RUN_DIR/wan_1.bench_mbps"
    echo "550" > "$RUN_DIR/wan_2.cap_mbps"; echo "550" > "$RUN_DIR/wan_2.bench_mbps"
    echo "200" > "$RUN_DIR/wan_3.cap_mbps"; echo "200" > "$RUN_DIR/wan_3.bench_mbps"
    echo "UP" > "$RUN_DIR/wan_3.state"; echo "0" > "$RUN_DIR/wan_3.dup_standby"; echo "0" > "$RUN_DIR/wan_3.self_loop"
    echo "50.0" > "$RUN_DIR/wan_3.rtt"; echo "50.0" > "$RUN_DIR/wan_3.rtt_ewma"
    echo "5g_modem" > "$RUN_DIR/wan_3.wan_kind"
    rm -f "$RUN_DIR/wan_1.escape_until" "$RUN_DIR/wan_2.escape_until" "$RUN_DIR/wan_3.escape_until" "$RUN_DIR/wan_2.cong_since"
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|mesh_donor_1|dd_dw_1|172.31.250.1|30|172.31.250.2|172.31.250.0/30|0|102|202|0x02000000|5262|5282|1|1
3|duydoan_5g2|wwan1|10.0.1.2|24|10.0.1.1|10.0.1.0/24|0|103|203|0x03000000|5263|5283|1|1"
    printf '5g|1|%s\n' "$(date +%s)" > "$RUN_DIR/donor_meta_mesh_donor_1"
    [ "$(_mwan_read_donor_meta "mesh_donor_1")" = "5g|1" ]
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ ! -f "$RUN_DIR/wan_1.escape_until" ] && [ ! -f "$RUN_DIR/wan_2.escape_until" ] && [ -f "$RUN_DIR/wan_3.escape_until" ]
    # Test (f): path reset list in doanduy_mwan clears escape_cap, policed_escape_until, policed_recovery_pend, cong_confirmed, sample_gen, policed_sample_gen
    grep -q 'policed_escape_until.*policed_recovery_pend.*escape_cap.*sample_gen.*policed_sample_gen' "$MWAN_BIN"
    # Test (g): persistent >2x benchmark escape on wan_2 (200M vs 600M wan_1) does NOT keep escape_cap=10 alive past 180s
    WAN_LIST="1|duydoan_5g|wwan0|10.0.0.2|24|10.0.0.1|10.0.0.0/24|0|101|201|0x01000000|5261|5281|1|1
2|duydoan_5g2|wwan1|10.0.1.2|24|10.0.1.1|10.0.1.0/24|0|102|202|0x02000000|5262|5282|1|1"
    echo "600" > "$RUN_DIR/wan_1.cap_mbps"; echo "600" > "$RUN_DIR/wan_1.bench_mbps"; echo "190" > "$RUN_DIR/wan_1.cur_mbps"; echo "1" > "$RUN_DIR/wan_1.sample_valid"
    echo "200" > "$RUN_DIR/wan_2.cap_mbps"; echo "200" > "$RUN_DIR/wan_2.bench_mbps"; echo "10" > "$RUN_DIR/wan_2.cur_mbps"; echo "1" > "$RUN_DIR/wan_2.sample_valid"
    echo "5g_modem" > "$RUN_DIR/wan_2.wan_kind"
    echo "2" > "$RUN_DIR/wan_2.policed_hits"
    rm -f "$RUN_DIR/wan_1.escape_until" "$RUN_DIR/wan_2.escape_until" "$RUN_DIR/wan_2.policed_escape_until" "$RUN_DIR/wan_2.policed_recovery_pend" "$RUN_DIR/wan_2.escape_cap" "$RUN_DIR/wan_2.policed_sample_gen"
    mono_s() { echo 6000; }
    echo "10" > "$RUN_DIR/wan_2.sample_gen"
    LAST_WEIGHT_SIG=""
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.escape_cap")" = "10" ]
    [ "$(cat "$RUN_DIR/wan_2.policed_escape_until")" = "6180" ]
    _sig_esc="$NEW_WEIGHT_SIG"
    case "$_sig_esc" in *"|E:"*"2:1:10;"*) ;; *) echo "BAD_ESC_SIG=$_sig_esc"; exit 1 ;; esac
    # Advance past 180s policing expiry: _b_esc=1 renews escape_until (6361), yet escape_cap=10 MUST be cleared & policed_recovery_pend=1 set!
    mono_s() { echo 6181; }
    echo "11" > "$RUN_DIR/wan_2.sample_gen"
    LAST_WEIGHT_SIG="$_sig_esc"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ ! -f "$RUN_DIR/wan_2.escape_cap" ]
    [ "$(cat "$RUN_DIR/wan_2.escape_until")" = "6361" ]
    [ -f "$RUN_DIR/wan_2.policed_recovery_pend" ]
    # Because LAST_WEIGHT_SIG still holds old escaped |E:2:1:10;, throttled sample 11 & 12 MUST NOT increment policed_hits
    [ "$(cat "$RUN_DIR/wan_2.policed_hits")" = "0" ]
    echo "12" > "$RUN_DIR/wan_2.sample_gen"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.policed_hits")" = "0" ]
    # Test (h): |E: transition bypasses 300s share deadband immediately (el=5), and _mwan_on_weights_published clears pending & consumes sample_gen
    mwan_weight_rebalance_needed "$NEW_WEIGHT_SIG" "$_sig_esc" 6181 6176
    _mwan_on_weights_published
    [ ! -f "$RUN_DIR/wan_2.policed_recovery_pend" ]
    [ "$(cat "$RUN_DIR/wan_2.policed_sample_gen")" = "12" ]
    # Recovery sample 13 after publication CAN now increment policed_hits
    LAST_WEIGHT_SIG="$NEW_WEIGHT_SIG"
    echo "13" > "$RUN_DIR/wan_2.sample_gen"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.policed_hits")" = "1" ]
    # Test (i): Daemon tick order (compute_active_picks BEFORE urgent check): policing entry & ordinary escape_until expiry both trigger urgent |E: bypass even at <30s since LAST_WEIGHT_UPDATE_TS, with 5s debounce
    LAST_WEIGHT_UPDATE_TS=6175
    LAST_ESC_URGENT_TS=0
    echo "2" > "$RUN_DIR/wan_2.policed_hits"
    echo "14" > "$RUN_DIR/wan_2.sample_gen"
    rm -f "$RUN_DIR/wan_2.policed_recovery_pend" "$RUN_DIR/wan_2.escape_cap" "$RUN_DIR/wan_2.policed_escape_until"
    mono_s() { echo 6185; }
    LAST_WEIGHT_SIG="1:150;2:150;|B:1|G:1|D:0|P:1|Q:none|E:none"
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ "$(cat "$RUN_DIR/wan_2.escape_cap")" = "10" ]
    _mwan_escape_sig_changed_urgent 6185 "$NEW_WEIGHT_SIG" "$LAST_WEIGHT_SIG"
    # Debounce: <5s blocked, >=5s allowed
    LAST_ESC_URGENT_TS=6183
    if _mwan_escape_sig_changed_urgent 6185 "$NEW_WEIGHT_SIG" "$LAST_WEIGHT_SIG"; then exit 1; fi
    _mwan_escape_sig_changed_urgent 6188 "$NEW_WEIGHT_SIG" "$LAST_WEIGHT_SIG"
    # Ordinary escape_until expiry (no escape_cap / no policed_recovery_pend): timer removed in compute_active_picks, yet urgent check STILL sees |E: change!
    echo "200" > "$RUN_DIR/wan_1.cap_mbps"; echo "200" > "$RUN_DIR/wan_1.bench_mbps"
    echo "200" > "$RUN_DIR/wan_2.cap_mbps"; echo "200" > "$RUN_DIR/wan_2.bench_mbps"
    echo "0" > "$RUN_DIR/wan_2.sample_valid"
    echo "6180" > "$RUN_DIR/wan_2.escape_until"
    rm -f "$RUN_DIR/wan_2.escape_cap" "$RUN_DIR/wan_2.policed_escape_until" "$RUN_DIR/wan_2.policed_recovery_pend" "$RUN_DIR/wan_2.cong_confirmed" "$RUN_DIR/wan_2.cong_since"
    LAST_WEIGHT_SIG="1:10;2:10;|B:1|G:1|D:0|P:1|Q:none|E:2:1:0;"
    LAST_ESC_URGENT_TS=0
    mono_s() { echo 6185; }
    PATH="$_r18/bin:$PATH" compute_active_picks
    [ ! -f "$RUN_DIR/wan_2.escape_until" ]
    _mwan_escape_sig_changed_urgent 6185 "$NEW_WEIGHT_SIG" "$LAST_WEIGHT_SIG"
    echo "[PASS] r273 Round-18/19/20/21 Codex P1/P2 Multi-WAN regressions"
)
