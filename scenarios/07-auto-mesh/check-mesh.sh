#!/bin/sh
set -eu

auto_mesh=${1:-luci-app-doanduy-modem/root/usr/bin/auto_mesh}
btn_sh=${2:-luci-app-doanduy-modem/root/usr/libexec/doanduy_mesh_button.sh}
init_sh=${3:-luci-app-doanduy-modem/root/etc/init.d/doanduy_mesh}
mesh_lua=${4:-luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_wifi.lua}

# 1. Syntax & structural checks
sh -n "$auto_mesh"
sh -n "$btn_sh"
sh -n "$init_sh"
if command -v luac5.1 >/dev/null 2>&1; then
    luac5.1 -p "$mesh_lua"
fi

# 2. Verify hardware button script contracts (pressed->10, timeout/SEEN>=10->unmesh, short->toggle)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT

sed -e "s|/tmp/doanduy_mesh_btn_timeout|$fixture/timeout|g" \
    -e "s|/tmp/doanduy_mesh_btn_ts|$fixture/ts|g" \
    -e "s|/var/lock/doanduy_mesh_btn_unmesh.lock|$fixture/unmesh.lock|g" \
    -e "s|/usr/bin/auto_mesh|$fixture/mock_auto_mesh|g" \
    "$btn_sh" > "$fixture/btn.sh"
chmod +x "$fixture/btn.sh"
cat << MOCK > "$fixture/mock_auto_mesh"
#!/bin/sh
echo "\$*" >> "$fixture/btn_calls"
MOCK
chmod +x "$fixture/mock_auto_mesh"

rc=0
ACTION=pressed sh "$fixture/btn.sh" || rc=$?
[ "$rc" -eq 10 ]
wait_btn_calls() {
  _bw=0
  while [ ! -s "$fixture/btn_calls" ] && [ "$_bw" -lt 20 ]; do
    usleep 200000 2>/dev/null || sleep 1
    _bw=$((_bw + 1))
  done
}
ACTION=released SEEN=2 sh "$fixture/btn.sh"
wait_btn_calls
grep -qx 'button_toggle' "$fixture/btn_calls"

rm -f "$fixture/ts" "$fixture/btn_calls"
ACTION=pressed sh "$fixture/btn.sh" || true
ACTION=released SEEN=10 sh "$fixture/btn.sh"
wait_btn_calls
grep -qx 'button_unmesh' "$fixture/btn_calls"

rm -f "$fixture/ts" "$fixture/btn_calls" "$fixture/unmesh.lock"
ACTION=timeout sh "$fixture/btn.sh"
wait_btn_calls
grep -qx 'button_unmesh' "$fixture/btn_calls"
[ -f "$fixture/timeout" ]
ACTION=released SEEN=11 sh "$fixture/btn.sh"
[ ! -f "$fixture/timeout" ]

# 3. Verify auto_mesh invariants against actual source functions
grep -q 'MESH_SCAN_NO_DDSCAN' "$auto_mesh"
grep -q 'Uplink \${target_ip:-DHCP}' "$auto_mesh"
grep -q 'ensure_mesh_buttons' "$init_sh"
grep -q 'handle_controller_cmd' "$auto_mesh"
grep -q 'handle_node_cmd' "$auto_mesh"
{ _ng_rc=0; grep -qE '\$\{[A-Za-z0-9_]+//' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:66)" >&2; exit 1; }; }

# Extract & run handle_pair_cmd + reconcile_once controller->node guard in isolated harness
sed -n '/^handle_pair_cmd() {$/,/^handle_controller_cmd() {$/p' "$auto_mesh" | sed '$d' > "$fixture/fn_pair.sh"
. "$fixture/fn_pair.sh"

IDLE_FLAG_FILE="$fixture/idle"
HAD_PEER_FILE="$fixture/had_peer"
SCAN_MISS_FILE="$fixture/miss"
NUDGE_DONE_FILE="$fixture/nudge"
LOST_TS_FILE="$fixture/lost"
PAIR_WINDOW_SEC=600
MESH_UCI="doanduy_mesh"

# Scenario A: Extending pairing on active Controller preserves HAD_PEER_FILE & does not blank cache
touch "$HAD_PEER_FILE" "$IDLE_FLAG_FILE"
ensure_mesh_uci() { :; }
is_r1_lan_tunnel_active() { return 1; }
get_active_role() { echo controller; }
DOANDUY_UCI_LOCK_DIR="$fixture"
DOANDUY_UCI_CFG_DIR="$fixture/etc_cfg"
uci() { echo "$*" >> "$fixture/uci_calls"; }
_mesh_uci_get_committed() { uci -q get "$1.$2"; }
_mesh_uci_apply_isolated() {
	echo "isolated $1" >> "$fixture/uci_calls"
	if [ -n "${2:-}" ] && [ -r "$2" ]; then
		while IFS= read -r _ol; do
			[ -n "$_ol" ] || continue
			_op="${_ol%% *}"
			_rest="${_ol#* }"
			case "$_op" in
				set|delete|add_list|del_list) uci "$_op" "${1}.${_rest}" ;;
				batch) printf '%s\n' "$_rest" | while IFS= read -r _bl; do [ -n "$_bl" ] && uci $_bl; done ;;
			esac
		done < "$2"
	fi
	return 0
}
start_pairing_window() { echo "$1" > "$fixture/pair_win"; }
write_instant_status_cache() { echo "CALLED" > "$fixture/instant_wiped"; }
log_mesh() { echo "$1" >> "$fixture/mesh_log"; }
reconcile_once() { :; }

handle_pair_cmd
[ -f "$HAD_PEER_FILE" ]
[ ! -e "$fixture/instant_wiped" ]
[ "$(cat "$fixture/pair_win")" = "600" ]

# Scenario B: Starting pairing from standalone clears stale HAD_PEER_FILE and initializes cache
rm -f "$fixture/instant_wiped"
get_active_role() { echo standalone; }
handle_pair_cmd
[ ! -e "$HAD_PEER_FILE" ]
[ -f "$fixture/instant_wiped" ]

# Scenario C: reconcile_once Controller->Node guard blocks Tier-2 Relay demotion when WAN drops >90s
sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_rec.sh"
sed -n '/^_mesh_should_use_flat_l2() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_rec.sh"
sed -n '/^_mesh_is_donor_enabled() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_rec.sh"
sed -n '/^_mesh_controller_has_donor_internet() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_rec.sh"
sed -n '/^reconcile_once() {$/,/^handle_pair_cmd() {$/p' "$auto_mesh" | sed '$d' >> "$fixture/fn_rec.sh"
. "$fixture/fn_rec.sh"
ACTION_EPOCH_FILE="$fixture/epoch"
DOANDUY_MWAN_STATUS_FILE="$fixture/no_mwan.json"
MESH_SYS_NET="$fixture/no_net"
CTRL_LOST_TS_FILE="$fixture/ctrl_lost"
PAIR_UNTIL_FILE="$fixture/pair_until"
DIRECT_OK_STREAK_FILE="$fixture/streak"
CACHE_FILE="$fixture/cache.json"
rm -f "$HAD_PEER_FILE" "$IDLE_FLAG_FILE" "$fixture/node_applied" "$fixture/refreshed"
echo 1 > "$ACTION_EPOCH_FILE"
cat "$ACTION_EPOCH_FILE" >/dev/null
touch "$HAD_PEER_FILE"
echo 1000 > "$CTRL_LOST_TS_FILE"
is_epoch_current() { [ "${1:-}" = "1" ]; }
get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=auto; }
get_active_role() { echo controller; }
get_pairing_remaining() { echo 300; }
check_direct_internet() { return 1; }
date() { echo 1200; }
mono_now() { echo 1200; }
has_local_modem_hw() { return 1; }
apply_controller_role() { :; }
ubus() { echo '{}'; }
scan_for_master_mesh() { FOUND_MESH_SSID="DOANDUY_MESH_R"; FOUND_MESH_TIER=2; FOUND_MESH_CHAN=36; FOUND_MESH_BSSID="AA:BB:CC:DD:EE:FF"; FOUND_MESH_RADIO=radio1; return 0; }
apply_node_role() { echo "tier=$5" > "$fixture/node_applied"; }
refresh_status_cache() { echo "refreshed" > "$fixture/refreshed"; }

reconcile_once
[ ! -e "$fixture/node_applied" ]
[ -f "$fixture/refreshed" ]

# Tier-1 primary discovery after >90s WAN outage DOES transition cleanly
scan_for_master_mesh() { FOUND_MESH_SSID="DOANDUY_MESH"; FOUND_MESH_TIER=1; FOUND_MESH_CHAN=36; FOUND_MESH_BSSID="11:22:33:44:55:66"; FOUND_MESH_RADIO=radio1; return 0; }
reconcile_once
[ "$(cat "$fixture/node_applied")" = "tier=1" ]

# Scenario C2: Cold-boot 5G modem router (<180s monotonic uptime, even if NTP wall clock jumped) NEVER flips to node
rm -f "$fixture/node_applied"
get_active_role() { echo standalone; }
has_local_modem_hw() { return 0; }
mono_now() { echo 45; }
date() { echo 999999; }
reconcile_once
[ ! -e "$fixture/node_applied" ]
unset -f date

# Scenario D: get_mesh_sta_ifname prefers mesh_sta ifname over unrelated managed STA
sed -n '/^get_mesh_sta_ifname() {$/,/^# Thử dò Gateway/p' "$auto_mesh" | sed '$d' > "$fixture/fn_sta.sh"
sed -i "s|/sys/class/net/|$fixture/net/|g" "$fixture/fn_sta.sh"
. "$fixture/fn_sta.sh"
mkdir -p "$fixture/net/phy1-sta0" "$fixture/net/wlan_other"
ubus() { echo '{"radio1":{"interfaces":[{"section":"mesh_sta","ifname":"phy1-sta0"}]}}'; }
jsonfilter() { echo phy1-sta0; }
iw() { printf 'Interface wlan_other\n\ttype managed\n'; }
[ "$(get_mesh_sta_ifname)" = "phy1-sta0" ]

# Scenario E: Relay AP gated behind relay_ap=1 (clean up leftover mesh_backhaul_ap once, zero reload when absent)
sed -n '/^ensure_node_relay_ap() {$/,/^get_mesh_sta_ifname() {$/p' "$auto_mesh" | sed "\$d; s|/var/run/doanduy_mesh|$fixture/run_mesh|g; s|/var/lock/doanduy_mesh_relay.lock|$fixture/relay.lock|g" > "$fixture/fn_relay.sh"
. "$fixture/fn_relay.sh"
rm -f "$fixture/uci_del" "$fixture/relay_reload"
get_mesh_cfg() { CFG_RELAY_AP=0; CFG_SSID=DOANDUY_MESH; }
uci() {
  if [ "$1" = "-q" ] && [ "$2" = "get" ] && [ "$3" = "wireless.mesh_backhaul_ap" ]; then
    [ ! -f "$fixture/uci_del" ] && echo "wifi-iface"
  elif [ "$1" = "-q" ] && [ "$2" = "delete" ] && [ "$3" = "wireless.mesh_backhaul_ap" ]; then
    touch "$fixture/uci_del"
  fi
}
safe_wifi_reload() { echo "$1" > "$fixture/relay_reload"; }
log_mesh() { :; }
ensure_node_relay_ap
[ -f "$fixture/uci_del" ]
[ -f "$fixture/relay_reload" ]

# Calling a second time when mesh_backhaul_ap is already absent does NOT trigger reload
rm -f "$fixture/relay_reload"
ensure_node_relay_ap
[ ! -e "$fixture/relay_reload" ]

# Scenario F: Wi-Fi sync/custom overrides, cache refresh, & per-band RPCD schema
mod_dir="${auto_mesh%%/root/*}"
mesh_rpcd="$mod_dir/root/usr/libexec/rpcd/doanduy.mesh"
mesh_js="$mod_dir/htdocs/luci-static/resources/doanduy/tab_mesh.js"
grep -q 'refresh_status_cache' "$auto_mesh"
grep -q 'synced_wifi_hash' "$mesh_lua"
grep -q 'resolve_band_security' "$mesh_lua"
grep -q 'enc_2g' "$mesh_rpcd"
grep -q 'refresh_cache' "$mesh_rpcd"
grep -q 'wifiHold' "$mesh_js"
grep -q 'admin/network/wireless' "$mesh_js"

relay_lua="$mod_dir/root/usr/lib/lua/doanduy/mesh_udp_relay.lua"
[ -f "$relay_lua" ]
if command -v luac5.1 >/dev/null 2>&1; then
  luac5.1 -p "$relay_lua"
fi
grep -q 'masq_dest' "$auto_mesh"
grep -q 'mesh_voice_dnat' "$auto_mesh"
grep -q 'export_mesh_lan_hosts_json' "$auto_mesh"
grep -q 'mesh_udp_relay.lua' "$auto_mesh"

# Scenario G: Wired Ethernet Backhaul probe/release, Mesh Group Key check, RPCD getDetails/setConfig & JS syntax
if command -v node >/dev/null 2>&1; then
  node --check "$mesh_js"
fi
sh -n "$mesh_rpcd"
sh "$mesh_rpcd" list | grep -q '"getDetails"'
sh "$mesh_rpcd" list | grep -q '"setConfig"'
grep -q 'wireless.mesh_backhaul_ap.key' "$auto_mesh"
grep -q 'wireless.mesh_sta.key' "$auto_mesh"
grep -q 'callMeshSetConfig' "$mesh_js"
grep -q 'callMeshGetDetails' "$mesh_js"
[ "$(grep -c '"cfg_mode":' "$auto_mesh")" -eq 2 ]
[ "$(grep -c '"uplink_type":' "$auto_mesh")" -eq 2 ]

sed -n '/^release_wired_wan_uplink() {$/,/^check_direct_internet() {$/p' "$auto_mesh" | sed '$d' > "$fixture/fn_wired.sh"
sed -n '/^_mesh_peer_auth_sig() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_wired.sh"
sed -n '/^_mesh_extract_children_subs() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_wired.sh"
. "$fixture/fn_wired.sh"
CFG_KEY="TestMeshKey#2026!"
CFG_SSID="DOANDUY_MESH"
WIRED_WAN_MARKER="$fixture/wired_marker"
MESH_RUN_DIR="$fixture/mesh_run"
mkdir -p "$fixture/sys_net/eth0"
uci() {
  case "$*" in
    "-q get network.mesh_uplink.device") cat "$fixture/up_dev" 2>/dev/null || true ;;
    "-q get network.wan.proto") echo "dhcp" ;;
    "-q get network.wan.disabled") echo "0" ;;
    "-q get network.lan.ipaddr") echo "192.168.1.1" ;;
    "-q get network.wan"|"-q get network.wan6") echo "interface" ;;
    "-q delete network.mesh_uplink.device"|"delete network.mesh_uplink.device") rm -f "$fixture/up_dev" ;;
    "set network.wan.disabled=0") echo "wan=0" >> "$fixture/wan_restored" ;;
    "set network.wan6.disabled=0") echo "wan6=0" >> "$fixture/wan_restored" ;;
    "commit network") : ;;
  esac
}
ubus() {
  if [ "$1" = "call" ] && [ "$2" = "network.interface.wan" ] && [ "$3" = "status" ]; then
    echo '{"up":true,"l3_device":"lo","route":[{"nexthop":"192.168.10.1"}]}'
  fi
}
jsonfilter() {
  local raw
  raw=$(cat)
  case "$*" in
    *"@.up"*) echo "true" ;;
    *"@.l3_device"*) echo "lo" ;;
    *"@.route[0].nexthop"*) echo "192.168.10.1" ;;
    *"@.role"*) printf '%s' "$raw" | sed -n 's/.*"role":"\([^"]*\)".*/\1/p' ;;
    *"@.mac"*) printf '%s' "$raw" | sed -n 's/.*"mac":"\([^"]*\)".*/\1/p' ;;
    *"@.ip"*) printf '%s' "$raw" | sed -n 's/.*"ip":"\([^"]*\)".*/\1/p' ;;
    *"@.lan_subnet"*) printf '%s' "$raw" | sed -n 's/.*"lan_subnet":"\([^"]*\)".*/\1/p' ;;
    *"@.ts"*) printf '%s' "$raw" | sed -n 's/.*"ts":\([0-9]*\).*/\1/p' ;;
    *"@.nonce"*) printf '%s' "$raw" | sed -n 's/.*"nonce":"\([^"]*\)".*/\1/p' ;;
    *"@.mesh_auth"*) printf '%s' "$raw" | sed -n 's/.*"mesh_auth":"\([^"]*\)".*/\1/p' ;;
  esac
}
get_all_local_macs() { echo ",AA:BB:CC:DD:EE:01,"; }
# Case 1: ISP modem without /mesh_node_info.json -> must NOT detect as wired mesh
fetch_http_fast() { echo ""; }
if probe_wired_mesh_upstream; then exit 1; fi
# Case 2: Self MAC echoed back -> must NOT detect as wired mesh
fetch_http_fast() { echo '{"role":"controller","mac":"AA:BB:CC:DD:EE:01"}'; }
if probe_wired_mesh_upstream; then exit 1; fi
# Case 2b: Unsigned upstream peer metadata -> must NOT detect as wired mesh
fetch_http_fast() { echo '{"role":"controller","mac":"11:22:33:44:55:66","ip":"192.168.10.1"}'; }
if probe_wired_mesh_upstream; then exit 1; fi
# Case 3: Valid signed upstream DOANDUY Controller -> detects wired mesh Tier 1 (challenge-response nonce-bound)
_t_ts=$(date +%s)
fetch_http_fast() {
  local _rn=""
  case "$1" in *nonce=*) _rn="${1#*nonce=}"; _rn="${_rn%%&*}" ;; esac
  local _sig=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "controller" "192.168.10.1" "11:22:33:44:55:66" "" "" "$_t_ts" "$_rn")
  echo "{\"role\":\"controller\",\"mac\":\"11:22:33:44:55:66\",\"ip\":\"192.168.10.1\",\"ts\":${_t_ts},\"nonce\":\"${_rn}\",\"mesh_auth\":\"${_sig}\"}"
}
probe_wired_mesh_upstream
[ "$WIRED_MESH_TIER" = "1" ]
[ "$WIRED_MESH_GW" = "192.168.10.1" ]
# Case 2c: Replay of static/stale nonce without echoing request nonce MUST be rejected
_t_static_sig=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "controller" "192.168.10.1" "11:22:33:44:55:66" "" "" "$_t_ts" "STATIC_OLD_NONCE")
fetch_http_fast() { echo "{\"role\":\"controller\",\"mac\":\"11:22:33:44:55:66\",\"ip\":\"192.168.10.1\",\"ts\":${_t_ts},\"nonce\":\"STATIC_OLD_NONCE\",\"mesh_auth\":\"${_t_static_sig}\"}"; }
if probe_wired_mesh_upstream; then exit 1; fi
# Case 3b: BusyBox arping + EUI-64 link-local probe when upstream gw_ip == 192.168.1.1
ubus() {
  if [ "$1" = "call" ] && [ "$2" = "network.interface.wan" ] && [ "$3" = "status" ]; then
    echo '{"up":true,"l3_device":"lo","route":[{"nexthop":"192.168.1.1"}]}'
  fi
}
jsonfilter() {
  local raw
  raw=$(cat)
  case "$*" in
    *"@.up"*) echo "true" ;;
    *"@.l3_device"*) echo "lo" ;;
    *"@.route[0].nexthop"*) echo "192.168.1.1" ;;
    *"@.role"*) printf '%s' "$raw" | sed -n 's/.*"role":"\([^"]*\)".*/\1/p' ;;
    *"@.mac"*) printf '%s' "$raw" | sed -n 's/.*"mac":"\([^"]*\)".*/\1/p' ;;
    *"@.ip"*) printf '%s' "$raw" | sed -n 's/.*"ip":"\([^"]*\)".*/\1/p' ;;
    *"@.lan_subnet"*) printf '%s' "$raw" | sed -n 's/.*"lan_subnet":"\([^"]*\)".*/\1/p' ;;
    *"@.ts"*) printf '%s' "$raw" | sed -n 's/.*"ts":\([0-9]*\).*/\1/p' ;;
    *"@.nonce"*) printf '%s' "$raw" | sed -n 's/.*"nonce":"\([^"]*\)".*/\1/p' ;;
    *"@.mesh_auth"*) printf '%s' "$raw" | sed -n 's/.*"mesh_auth":"\([^"]*\)".*/\1/p' ;;
  esac
}
arping() { echo "Unicast reply from 192.168.1.1 [00:11:22:33:44:55]  0.200ms"; }
ip() { :; }
sysctl() { :; }
ping() { :; }
curl() {
  local _rn="" _args="$*"
  case "$_args" in *nonce=*) _rn="${_args#*nonce=}"; _rn="${_rn%%[&\" ]*}" ;; esac
  case "$_args" in
    *"fe80::0211:22ff:fe33:4455%25lo"*)
      local _s2=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "controller" "192.168.1.1" "00:11:22:33:44:55" "" "" "$_t_ts" "$_rn")
      echo "{\"role\":\"controller\",\"mac\":\"00:11:22:33:44:55\",\"ip\":\"192.168.1.1\",\"ts\":${_t_ts},\"nonce\":\"${_rn}\",\"mesh_auth\":\"${_s2}\"}"
      ;;
  esac
}
probe_wired_mesh_upstream
[ "$WIRED_MESH_TIER" = "1" ]
[ "$WIRED_MESH_MAC" = "00:11:22:33:44:55" ]
unset -f arping ip sysctl ping curl

# Case 3c: Probe 192.168.1.1 WITHOUT arping using ip -6 neigh fe80:: discovery
ip() {
  if [ "$1" = "-6" ] && [ "$2" = "neigh" ]; then
    echo "fe80::0211:22ff:fe33:4455 lladdr 00:11:22:33:44:55 router REACHABLE"
  fi
}
sysctl() { :; }
ping() { :; }
_t_ts3=$((_t_ts + 1))
curl() {
  local _rn="" _args="$*"
  case "$_args" in *nonce=*) _rn="${_args#*nonce=}"; _rn="${_rn%%[&\" ]*}" ;; esac
  case "$_args" in
    *"fe80::0211:22ff:fe33:4455%25lo]/cgi-bin/mesh_probe"*)
      local _s3=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "controller" "192.168.1.1" "00:11:22:33:44:55" "" "" "$_t_ts3" "$_rn")
      echo "{\"role\":\"controller\",\"mac\":\"00:11:22:33:44:55\",\"ip\":\"192.168.1.1\",\"ts\":${_t_ts3},\"nonce\":\"${_rn}\",\"mesh_auth\":\"${_s3}\"}"
      ;;
    *"mesh_topology.json"*) echo '{"peers":[{"ip":"192.168.1.10"}]}' ;;
  esac
}
probe_wired_mesh_upstream
[ "$WIRED_MESH_TIER" = "1" ]
[ "$WIRED_MESH_MAC" = "00:11:22:33:44:55" ]
unset -f ip sysctl ping curl

# Case 3d: Verify rpcd setConfig preserves arg[1] instead of overwritten stdin
{ _ng_rc=0; grep -q 'local raw = io.read' "$mesh_rpcd" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:377)" >&2; exit 1; }; }
grep -q 'local raw = arg\[1\]' "$mesh_rpcd"

# Case 4: release_wired_wan_uplink restores wan/wan6 and clears wired device
echo "eth0" > "$fixture/up_dev"
echo "eth0" > "$WIRED_WAN_MARKER"
release_wired_wan_uplink
[ ! -e "$fixture/up_dev" ]
[ ! -e "$WIRED_WAN_MARKER" ]
grep -q 'wan=0' "$fixture/wan_restored"

# Case 5: r1_lan_tunnel active protects br-lan IP (192.168.1.10) from flush_brlan_master_subnet & reconcile
sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_flush.sh"
sed -n '/^flush_brlan_master_subnet() {$/,/^}/p' "$auto_mesh" >> "$fixture/fn_flush.sh"
. "$fixture/fn_flush.sh"
ip_del_called=0
ip() {
  if [ "$1" = "-4" ]; then
    echo "    inet 192.168.1.10/24 brd 192.168.1.255 scope global br-lan"
  elif [ "$1" = "addr" ] && [ "$2" = "del" ]; then
    ip_del_called=1
  fi
}
is_r1_lan_tunnel_active() { return 0; }
flush_brlan_master_subnet
[ "$ip_del_called" = "0" ]
unset -f ip is_r1_lan_tunnel_active
grep -q 'is_r1_lan_tunnel_active && return 0' "$auto_mesh"
grep -q '172.31.252.2' "$auto_mesh"
grep -q '172.31.252.2' "$mesh_rpcd"

# Case 6: Fresh install generates random per-cluster key (never repo DEFAULT_MESH_KEY) + live migration guard
evsw_lua="$mod_dir/root/usr/libexec/doanduy_evsw_watch.lua"
if command -v luac5.1 >/dev/null 2>&1; then
  luac5.1 -p "$evsw_lua"
fi
{ _ng_rc=0; grep -q 'etype == 5 and (ecode == 265 or ecode == 256)' "$evsw_lua" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:413)" >&2; exit 1; }; }
grep -q 'SW_MAX = 16' "$evsw_lua"
grep -q 'gen_random_mesh_key' "$auto_mesh"
grep -q 'has_existing_active_backhaul' "$auto_mesh"
{ _ng_rc=0; grep -q '\[ -z "\$CFG_KEY" \] && CFG_KEY="\$DEFAULT_MESH_KEY"' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:417)" >&2; exit 1; }; }

sed -n '/^gen_random_mesh_key() {$/,/^# Tìm netdev interface/p' "$auto_mesh" | sed '$d' > "$fixture/fn_key.sh"
. "$fixture/fn_key.sh"
MESH_UCI="doanduy_mesh"
DEFAULT_MESH_SSID="DOANDUY_MESH"
DEFAULT_MESH_KEY="DoanduyMesh@2026!Sec"
DEFAULT_NODE_IP="192.168.1.10"
_gen_k=$(gen_random_mesh_key)
[ -n "$_gen_k" ]
[ "$_gen_k" != "$DEFAULT_MESH_KEY" ]
[ "${#_gen_k}" -ge 20 ]
! is_shared_default_key "$_gen_k"
is_shared_default_key "$DEFAULT_MESH_KEY"
is_shared_default_key ""

# Case 7: ZX7981PD Controller (192.168.2.1 behind WAN 192.168.1.1) reports master_ip=192.168.2.1 & ignores WAN ARP 192.168.1.10
sed -n '/^_mesh_is_wan_web_exposed() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_status.sh"
sed -n '/^_mesh_reserved_ips_json() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_status.sh"
sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_status.sh"
sed -n '/^get_mesh_peers_json() {$/,/^enter_auto_idle() {$/p' "$auto_mesh" | sed '$d' >> "$fixture/fn_status.sh"
sed -i "s|/tmp/mesh_node_info.json|$fixture/mesh_node_info.json|g; s|/www/mesh_node_info.json|$fixture/www_node_info.json|g; s|/tmp/mesh_lan_hosts.json|$fixture/mesh_lan_hosts.json|g; s|/www/mesh_lan_hosts.json|$fixture/www_lan_hosts.json|g; s|/www/mesh_topology.json|$fixture/www_topo.json|g" "$fixture/fn_status.sh"
. "$fixture/fn_status.sh"
CACHE_FILE="$fixture/zx_status.json"
IDLE_FLAG_FILE="$fixture/zx_idle"
PAIR_UNTIL_FILE="$fixture/zx_pair"
MESH_ARP_FILE="$fixture/zx_arp"
PEER_IP_MAP_FILE="$fixture/zx_peer_map"
cat > "$MESH_ARP_FILE" << 'ARP_EOF'
IP address       HW type     Flags       HW address            Mask     Device
192.168.1.10     0x1         0x2         aa:bb:cc:dd:ee:10     *        eth1
192.168.1.1      0x1         0x2         aa:bb:cc:dd:ee:01     *        eth1
ARP_EOF
get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=auto; CFG_SSID=DOANDUY_MESH; CFG_KEY="$_gen_k"; CFG_RELAY_AP=0; CFG_PREFER_RELAY=0; }
get_active_role() { echo controller; }
get_pairing_remaining() { echo 0; }
get_best_mesh_radio() { echo radio1; }
get_node_ip() { echo 192.168.2.1; }
get_upstream_gateway() { echo 192.168.1.1; }
get_local_mesh_ap_bssid() { echo "AA:BB:CC:DD:EE:21"; }
get_local_uplink_info() { echo "||"; }
check_direct_internet() { return 0; }
export_mesh_lan_hosts_json() { :; }
get_wifi_summary_json() { echo '{"sync_mode":"master"}'; }
clear_mesh_mgmt_aliases() { :; }
update_mesh_led() { :; }
get_node_uplink_mac() { echo "AA:BB:CC:DD:EE:01"; }
json_esc() { printf '%s' "$1"; }
uci() {
  case "$*" in
    "-q get network.lan.ipaddr") echo "192.168.2.1" ;;
    "-q get wireless.radio1.channel") echo "36" ;;
    "-q get wireless.radio1.htmode") echo "HE160" ;;
    "-q get system.@system[0].hostname") echo "ZX7981PD" ;;
  esac
}
ubus() { echo '{"l3_device":"br-lan"}'; }
jsonfilter() { echo "br-lan"; }
iw() { :; }
ip() { :; }
refresh_status_cache
grep -q '"master_ip": "192.168.2.1"' "$CACHE_FILE"
grep -q '"peer_count": 0' "$CACHE_FILE"
grep -q '"peers": \[\]' "$CACHE_FILE"

# Case 8: RPCD run_bg avoids broken nixio wfd:fcntl, _fail_op_launch updates last_op, UI/auto_mesh surface r1_lan_tunnel & disconnected node
{ _ng_rc=0; grep -q 'fcntl(' "$mesh_rpcd" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:483)" >&2; exit 1; }; }
grep -q 'msg ~= "OK"' "$mesh_rpcd"
grep -q '_lastf="/tmp/doanduy_mesh_last_op.json"' "$mesh_rpcd"
grep -q '"r1_lan_tunnel_active":' "$auto_mesh"
grep -q 'mesh_uplink_allow_gw.proto=all' "$auto_mesh"
grep -q 'mesh_uplink_allow_lan_mgmt' "$auto_mesh"
grep -q 'cgi-bin/mesh_probe?nonce=' "$auto_mesh"
grep -q 'doanduy_mesh_wps_searching' "$auto_mesh"
grep -q 'doanduy_mesh_led_orig' "$auto_mesh"
grep -q 'r1_lan_tunnel_active' "$mesh_js"
grep -q 'Chờ kết nối lại Router Chính' "$mesh_js"

# Case 9: UDP relay single-instance lock, nixio.open_flags, dhcpv4 heal, /32 host-route signing & expiry normalization
udp_lua="$mod_dir/root/usr/lib/lua/doanduy/mesh_udp_relay.lua"
mesh_probe="$mod_dir/root/www/cgi-bin/mesh_probe"
if command -v luac5.1 >/dev/null 2>&1; then
  luac5.1 -p "$udp_lua"
fi
grep -q 'doanduy_mesh_udp_relay.lock' "$udp_lua"
grep -q 'printf '\''%s\\n'\'' "\$keep_pid" > "\$UDP_RELAY_PID"' "$auto_mesh"
grep -q 'n\.open_flags("wronly", "creat", "excl")' "$auto_mesh"
{ _ng_rc=0; grep -q 'n\.open(_hfn, {"wronly"' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:504)" >&2; exit 1; }; }
grep -q 'pre_mesh_dhcp_dhcpv4' "$auto_mesh"
grep -q 'lan\.dhcpv4=server' "$auto_mesh"
grep -q '|hr:' "$mesh_probe"
grep -q '_mesh_sync_node_upstream_hosts' "$auto_mesh"
grep -q '_mesh_sync_ctrl_marp' "$auto_mesh"

_sig_no_hr=$(_mesh_peer_auth_sig "$_gen_k" "DOANDUY_MESH" "node" "192.168.1.10" "AA:BB:CC:DD:EE:10" "192.168.10.0/24" "" "1796750000" "nonce123")
_sig_empty_hr=$(_mesh_peer_auth_sig "$_gen_k" "DOANDUY_MESH" "node" "192.168.1.10" "AA:BB:CC:DD:EE:10" "192.168.10.0/24" "" "1796750000" "nonce123" "")
_sig_with_hr=$(_mesh_peer_auth_sig "$_gen_k" "DOANDUY_MESH" "node" "192.168.1.10" "AA:BB:CC:DD:EE:10" "192.168.10.0/24" "" "1796750000" "nonce123" "192.168.1.145")
[ "$_sig_no_hr" = "$_sig_empty_hr" ]
[ "$_sig_no_hr" != "$_sig_with_hr" ]

sed -n '/^_mesh_expire_stale_peer_routes() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_exp.sh"
. "$fixture/fn_exp.sh"
: > "$fixture/deleted_routes"
ip() {
  if [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "show" ]; then
    echo "192.168.1.145 dev br-lan scope link"
    echo "192.168.1.99 dev br-lan scope link"
  elif [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "del" ]; then
    echo "$4" >> "$fixture/deleted_routes"
  fi
}
_mesh_expire_stale_peer_routes " 192.168.1.145/32| "
unset -f ip
{ _ng_rc=0; grep -qxF "192.168.1.145" "$fixture/deleted_routes" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:530)" >&2; exit 1; }; }
grep -qxF "192.168.1.99" "$fixture/deleted_routes"

# Case 10: Multi-Node onboarding window + Multi-WAN shifted subnet 192.168.2.x support + node preservation
mesh_join="$mod_dir/root/www/cgi-bin/mesh_join"
[ -f "$mesh_join" ]
sh -n "$mesh_join"
grep -q 'join_window_closed' "$mesh_join"
grep -q 'sync_mesh_join_ap' "$auto_mesh"
grep -q 'pick_free_node_ip "\$_up_pfx"' "$auto_mesh"
grep -q 'probe_tier2_gateway' "$auto_mesh"
sed -n '/^pick_free_node_ip() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_pick_ip.sh"
. "$fixture/fn_pick_ip.sh"
get_node_ip() { echo "192.168.2.1"; }
get_all_local_macs() { echo ",AA:BB:CC:DD:EE:01,"; }
get_mac_seed_oct() { echo "12"; }
uci() {
  case "$*" in
    "-q get network.lan.ipaddr") echo "192.168.2.1" ;;
    *) echo "" ;;
  esac
}
ubus() { echo '{"l3_device":"wlan0"}'; }
jsonfilter() { echo "wlan0"; }
ping() { return 0; }
_picked_2=$(pick_free_node_ip "192.168.2")
printf '%s' "$_picked_2" | grep -qE '^192\.168\.2\.[1-9][0-9]$'
unset -f ping ubus jsonfilter uci get_node_ip get_all_local_macs get_mac_seed_oct

# Case 11: Dormant /sys/class/net/r1lan_tun must NOT block L3 peer subnet/host routes when is_r1_lan_tunnel_active is false
rc=0
grep -qE '(\[ ! -e /sys/class/net/r1lan_tun \]|\[ -e /sys/class/net/r1lan_tun \])' "$auto_mesh" || rc=$?
[ "$rc" -eq 1 ]

# Case 12: _mesh_kick_stale_ap_clients prunes stale-subnet leases & deauths only out-of-subnet AP clients (skipping mesh_ap)
sed -n '/^_mesh_kick_stale_ap_clients() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_kick.sh"
. "$fixture/fn_kick.sh"
cat > "$fixture/dhcp.leases" << 'EOF'
1796886239 a0:bd:1d:d5:2e:e6 192.168.11.227 IPC 01:a0:bd:1d:d5:2e:e6
1796886240 30:24:50:92:c7:2c 192.168.10.249 CAM2 01:30:24:50:92:c7:2c
EOF
: > "$fixture/kicked_stas"
ubus() {
  case "$1 $2" in
    "list hostapd.*") printf 'hostapd.phy0-ap0\nhostapd.phy1-ap9\n' ;;
    "call network.wireless") echo '{"radio1":{"interfaces":[{"section":"mesh_ap","ifname":"phy1-ap9"}]}}' ;;
    "call hostapd.phy0-ap0")
      if [ "$3" = "get_clients" ]; then
        printf '{\n  "clients": {\n    "a0:bd:1d:d5:2e:e6": {"assoc": true},\n    "30:24:50:92:c7:2c": {"assoc": true}\n  }\n}\n'
      elif [ "$3" = "del_client" ]; then
        echo "$2|$4" >> "$fixture/kicked_stas"
      fi
      ;;
    "call hostapd.phy1-ap9")
      echo "$2|$3|$4" >> "$fixture/kicked_stas"
      ;;
  esac
}
jsonfilter() { echo "phy1-ap9"; }
MESH_DHCP_LEASES="$fixture/dhcp.leases" _mesh_kick_stale_ap_clients "192.168.10.1"
unset -f ubus jsonfilter
{ _ng_rc=0; grep -q '192\.168\.11\.227' "$fixture/dhcp.leases" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:591)" >&2; exit 1; }; }
grep -q '192\.168\.10\.249' "$fixture/dhcp.leases"
grep -q 'hostapd\.phy0-ap0.*a0:bd:1d:d5:2e:e6' "$fixture/kicked_stas"
{ _ng_rc=0; grep -q '30:24:50:92:c7:2c' "$fixture/kicked_stas" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:594)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q 'hostapd\.phy1-ap9' "$fixture/kicked_stas" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:595)" >&2; exit 1; }; }

# Case 13: Bonded Mesh Node (wan + mesh_uplink) preserves 192.168.1.1x role & bidirectional reboot-rejoin durability
(
  sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_reconcile.sh"
  sed -n '/^_mesh_should_use_flat_l2() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_reconcile.sh"
  sed -n '/^_mesh_is_donor_enabled() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_reconcile.sh"
  sed -n '/^_mesh_controller_has_donor_internet() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_reconcile.sh"
  sed -n '/^enter_auto_idle() {$/,/^handle_pair_cmd() {$/p' "$auto_mesh" | sed '$d' >> "$fixture/fn_reconcile.sh"
  sed -i "s|/tmp/doanduy_mesh_rejoin_probe_ts|$fixture/rejoin_probe_ts|g; s|/tmp/doanduy_mesh_nudge_ts|$fixture/nudge_ts|g; s|/tmp/doanduy_mesh_wps_searching|$fixture/wps_s|g; s|/tmp/doanduy_mesh_ctrl_ts|$fixture/ctrl_ts|g; s|/tmp/doanduy_mesh_offload_done|$fixture/off_done|g; s|/tmp/doanduy_mesh_2g_opt_done|$fixture/opt2g|g; s|/tmp/doanduy_mesh_hygiene_done|$fixture/hyg|g" "$fixture/fn_reconcile.sh"
  . "$fixture/fn_reconcile.sh"
  MESH_UCI="doanduy_mesh"
  CACHE_FILE="$fixture/r141_status.json"
  IDLE_FLAG_FILE="$fixture/r141_idle"
  PAIR_UNTIL_FILE="$fixture/r141_pair"
  HAD_PEER_FILE="$fixture/r141_had_peer"
  SCAN_MISS_FILE="$fixture/r141_miss"
  DIRECT_OK_STREAK_FILE="$fixture/r141_streak"
  NUDGE_DONE_FILE="$fixture/r141_nudge"
  LOST_TS_FILE="$fixture/r141_lost"
  CTRL_LOST_TS_FILE="$fixture/r141_clost"
  ACTION_EPOCH_FILE="$fixture/r141_ep"
  MESH_SYS_NET="$fixture/snet_empty"
  mkdir -p "$MESH_SYS_NET"
  PAIR_WINDOW_SEC=600
  WIFI_HELPER=""
  NODE_SVC_STATE_FILE="$fixture/r141_svc"
  NODE_PAUSED_FLAG="$fixture/r141_paused"
  NODE_SVC_MODE_FILE="$fixture/r141_svcmode"
  WIRED_WAN_MARKER="$fixture/r141_wwan"
  AP_ROAM_SNAP_FILE="$fixture/r141_apram"
  UNMESH_FW_RELOAD_PENDING="$fixture/r141_fw"
  echo "1" > "$ACTION_EPOCH_FILE"
  echo "500" > "$LOST_TS_FILE"

  ctrl_called=0; idle_called=0; stand_called=0; join_closed=0; uci_writes=0
  apply_controller_role() { ctrl_called=$((ctrl_called + 1)); }
  enter_auto_idle() { idle_called=$((idle_called + 1)); }
  restore_default_standalone() { stand_called=$((stand_called + 1)); }
  _mesh_close_join_window() { join_closed=$((join_closed + 1)); }
  is_epoch_current() { return 0; }
  is_r1_lan_tunnel_active() { return 1; }
  get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE="auto"; CFG_SSID="DOANDUY_MESH"; CFG_KEY="k"; CFG_RELAY_AP=0; CFG_PREFER_RELAY=0; CFG_WIFI_SYNC_MODE="custom"; }
  get_active_role() { echo "${MOCK_ROLE:-node}"; }
  mono_now() { echo "${MOCK_NOW:-600}"; }
  has_local_modem_hw() { return 1; }
  check_direct_internet() { return "${MOCK_INET:-0}"; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  get_mesh_sta_ifname() { echo "phy1-sta0"; }
  ubus() { echo '{"l3_device":"phy1-sta0","up":true,"ipv4-address":[{"address":"192.168.1.10"}]}'; }
  jsonfilter() {
    case "$*" in
      *"l3_device"*) echo "phy1-sta0" ;;
      *"ipv4"*) echo "192.168.1.10" ;;
      *"@.up"*) echo "true" ;;
      *"authorized_peer_count"*) echo "0" ;;
      *) echo "0" ;;
    esac
  }
  ping() { return "${MOCK_PING:-0}"; }
  probe_wired_mesh_upstream() { return 1; }
  verify_unique_node_ip() { :; }
  optimize_hw_offload() { :; }
  configure_roaming_on_user_aps() { echo 0; }
  optimize_2g_channel() { echo 0; }
  ensure_node_system_hygiene() { :; }
  ensure_node_relay_ap() { :; }
  maximize_all_5g_radios() { echo 0; }
  disable_mesh_sta_powersave() { :; }
  ensure_mesh_udp_relay() { :; }
  get_local_uplink_info() { echo "DE:D8:7C:54:8C:D8|"; }
  sync_mesh_join_ap() { :; }
  refresh_status_cache() { :; }
  flush_brlan_master_subnet() { :; }
  _is_uci_bool_true() { return 1; }
  sync_node_services() { :; }
  _mesh_wops_begin() { :; }
  _mesh_wops_commit() { return 1; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network mesh_uplink.device") echo "" ;;
      "network lan.ipaddr") echo "192.168.10.1" ;;
      "dhcp lan.dhcpv4") echo "server" ;;
      "dhcp lan.ignore") echo "0" ;;
      "doanduy_mesh mesh.pairing_history") echo "${MOCK_PH:-paired}" ;;
      "doanduy_mesh mesh.last_master_bssid") echo "DE:D8:7C:54:8C:D8" ;;
    esac
  }
  _mesh_uci_apply_isolated() { uci_writes=$((uci_writes + 1)); return 0; }
  uci() {
    case "$*" in
      "-q get doanduy_mwan.main.enabled") echo "1" ;;
      "-q get network.lan.ipaddr") echo "192.168.10.1" ;;
      *) echo "" ;;
    esac
  }
  touch "$fixture/r141_2g"; touch "$fixture/opt2g"; touch "$fixture/off_done"; touch "$fixture/hyg"

  # 13a: Node bonding wan + mesh_uplink (doanduy_mwan=1 + direct internet) stays node & never calls apply_controller_role
  MOCK_ROLE=node MOCK_INET=0 MOCK_PING=0 reconcile_once
  [ "$ctrl_called" = "0" ]
  [ "$stand_called" = "0" ]

  # 13b: Controller rebooting for 100s (up_ok=0) keeps paired node intact instead of wiping at 85s
  _mesh_sta_is_associated() { return 0; }
  probe_tier2_gateway() { :; }
  scan_for_master_mesh() { return 1; }
  ifup() { :; }
  MOCK_ROLE=node MOCK_INET=1 MOCK_PING=1 MOCK_NOW=600 reconcile_once
  [ "$ctrl_called" = "0" ]
  [ "$stand_called" = "0" ]
  [ "$idle_called" = "0" ]

  # 13c: Paired controller with 0 peers & ctrl_rem=0 keeps DOANDUY_MESH alive (closes join window, never enter_auto_idle)
  rm -f "$HAD_PEER_FILE" "$PAIR_UNTIL_FILE"
  get_pairing_remaining() { echo 0; }
  count_live_backhaul_stas() { echo 0; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "doanduy_mesh mesh.pairing_history") echo "paired" ;;
      "doanduy_mesh mesh.last_master_bssid") echo "" ;;
      *) echo "" ;;
    esac
  }
  MOCK_ROLE=controller MOCK_INET=0 reconcile_once
  [ "$idle_called" = "0" ]
  [ "$join_closed" -ge 1 ]
)

# Scenario M (Case 14): Flat L2 Unified LAN (192.168.1.x across Controller & Nodes, GRETAP + Wired Bridge + L2 Rescue DHCP)
(
  set -eu
  f14="$fixture/fn_flat_l2.sh"
  sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh" > "$f14"
  sed -n '/^_mesh_uci_opt_confirmed_absent() {$/,/^}$/p' "$auto_mesh" >> "$f14"
  sed -n '/^_mesh_get_underlay_gateway() {$/,/^}$/p' "$auto_mesh" >> "$f14"
  sed -n '/^_mesh_should_use_flat_l2() {$/,/^}$/p' "$auto_mesh" >> "$f14"
  sed -n '/^_mesh_is_donor_enabled() {$/,/^}$/p' "$auto_mesh" >> "$f14"
  sed -n '/^_mesh_controller_has_donor_internet() {$/,/^}$/p' "$auto_mesh" >> "$f14"
  sed -n '/^_mesh_get_brlan_dev_sec() {$/,/^_spawn_delayed_node_net_worker() {$/p' "$auto_mesh" | sed '$d' >> "$f14"
  sed -n '/^flush_brlan_master_subnet() {$/,/^}/p' "$auto_mesh" >> "$f14"
  sed -n '/^release_wired_wan_uplink() {$/,/^check_direct_internet() {$/p' "$auto_mesh" | sed '$d' >> "$f14"
  sed -n '/^_mesh_pick_wired_ip() {$/,/^apply_node_role() {$/p' "$auto_mesh" | sed '$d' >> "$f14"
  sed -n '/^apply_node_role() {$/,/^_mesh_unmesh_wireless_preflight() {$/p' "$auto_mesh" | sed '$d' >> "$f14"
  sed -n '/^reconcile_once() {$/,/^handle_pair_cmd() {$/p' "$auto_mesh" | sed '$d' >> "$f14"

  NODE_SVC_MODE_FILE="$fixture/f14_svc_mode"
  WIRED_WAN_MARKER="$fixture/f14_wired_mk"
  FLAT_L2_RESCUE_FLAG="$fixture/f14_l2_rescue"
  FLAT_L2_TUN_PREFIX="dd_l2_"
  FLAT_L2_NODE_TUN="dd_l2_tun"
  FLAT_BH_NET="mesh_bh"
  FLAT_BH_DEV="br-meshbh"
  FLAT_BH_PFX="172.31.253"
  DOANDUY_MESH_TEST_SKIP_KERNEL=1
  MESH_SYS_NET="$fixture/snet_empty"
  mkdir -p "$MESH_SYS_NET"
  MESH_UCI="doanduy_mesh"
  CFG_SSID="DOANDUY_MESH"
  LEGACY_MESH_SSID="SysMesh_Backhaul"
  FOUND_MESH_TIER="1"
  PAIR_WINDOW_SEC=600
  NODE_HOST_ROUTES=""
  NODE_HOST_ROUTE_KEEP=""
  WIFI_HELPER=""
  WIRED_MESH_GW=""
  WIRED_MESH_TIER="1"
  WIRED_MESH_DEV=""
  WIRED_MESH_MAC=""
  CFG_KEY="TestMeshKey#2026!"
  CFG_MODE="auto"
  CFG_ENABLED="1"
  CFG_TOPOLOGY="auto"
  LOST_TS_FILE="$fixture/f14_lost_ts"
  HAD_PEER_FILE="$fixture/f14_had_peer"
  NUDGE_DONE_FILE="$fixture/f14_nudge"
  PAIR_UNTIL_FILE="$fixture/f14_pair_until"
  SCAN_MISS_FILE="$fixture/f14_scan_miss"
  CTRL_LOST_TS_FILE="$fixture/f14_ctrl_lost"
  IDLE_FLAG_FILE="$fixture/f14_idle"
  NODE_SVC_STATE_FILE="$fixture/f14_svc_state"
  AP_ROAM_SNAP_FILE="$fixture/f14_roam_snap"
  MOCK_MWAN_EN=0
  MOCK_INET=1
  MOCK_FL_CALLS=0
  log_mesh() { echo "$*" >> "$fixture/f14_logs"; }
  . "$f14"
  is_r1_lan_tunnel_active() { return 1; }
  check_direct_internet() { return "${MOCK_INET:-0}"; }
  uci() {
    case "$*" in
      "-q get doanduy_mwan.main.enabled") echo "$MOCK_MWAN_EN" ;;
      "-q get network.lan.ipaddr") cat "$fixture/f14_lan_ip" 2>/dev/null || echo "192.168.1.10" ;;
      "-q get network.mesh_uplink.device"|"-q get network.mesh_uplink") echo "" ;;
      "-q get wireless.mesh_sta"|"-q get wireless.mesh_sta.device") echo "" ;;
      *) echo "" ;;
    esac
  }
  ip() {
    if [ "$1" = "addr" ] && [ "$2" = "del" ]; then MOCK_FL_CALLS=$((MOCK_FL_CALLS + 1)); fi
    case "$*" in
      *"addr show dev br-lan"*) echo "    inet 192.168.1.1/24" ;;
    esac
    return 0
  }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network lan.ipaddr") echo "192.168.10.1" ;;
      *) echo "" ;;
    esac
  }
  _get_lan_l3_device() { echo "br-lan"; }

  # 14a: _mesh_should_use_flat_l2 rules (MOCK_INET=0 means direct WAN UP, MOCK_INET=1 means WAN DOWN)
  CFG_TOPOLOGY="auto"; MOCK_MWAN_EN=0; MOCK_INET=0
  _mesh_should_use_flat_l2
  CFG_TOPOLOGY="auto"; MOCK_MWAN_EN=1; MOCK_INET=0
  if _mesh_should_use_flat_l2; then exit 1; fi
  CFG_TOPOLOGY="auto"; MOCK_MWAN_EN=1; MOCK_INET=1
  _mesh_should_use_flat_l2
  CFG_TOPOLOGY="flat_l2"; MOCK_MWAN_EN=1; MOCK_INET=0
  _mesh_should_use_flat_l2
  CFG_TOPOLOGY="l3_bonded"; MOCK_MWAN_EN=0; MOCK_INET=1
  if _mesh_should_use_flat_l2; then exit 1; fi

  # 14b: flush_brlan_master_subnet skips in l2_node, runs in l3_node
  echo "l2_node" > "$NODE_SVC_MODE_FILE"
  flush_brlan_master_subnet
  [ "$MOCK_FL_CALLS" = "0" ]
  echo "l3_node" > "$NODE_SVC_MODE_FILE"
  flush_brlan_master_subnet
  [ "$MOCK_FL_CALLS" -ge 1 ]

  # 14c: _mesh_ensure_ctrl_bh_net creates mesh_bh on 172.31.253.1 + firewall GRE proto 47
  : > "$fixture/f14_uci_ops"
  _mesh_uci_get_committed() { echo ""; }
  _mesh_uci_apply_isolated() { echo "PKG:$1" >> "$fixture/f14_uci_ops"; cat "$2" >> "$fixture/f14_uci_ops"; return 0; }
  _mesh_ensure_ctrl_bh_net "172.31.253.1"
  grep -q 'set mesh_bh.ipaddr=172.31.253.1' "$fixture/f14_uci_ops"
  grep -q 'set mesh_bh_allow_gre.proto=47' "$fixture/f14_uci_ops"

  # 14d: apply_wired_node_role Flat L2 bridges eth0 into br-lan dev, sets 192.168.1.10, l2_node, and rollback unbridges
  CFG_TOPOLOGY="auto"; MOCK_MWAN_EN=0; MOCK_INET=0
  WIRED_MESH_TOPO=""
  rm -f "$WIRED_WAN_MARKER" "$fixture/f14_uci_ops" "$fixture/f14_logs"
  _get_role_epoch() { echo "0"; }
  _bump_role_epoch() { echo "1"; }
  get_mesh_cfg() { CFG_TOPOLOGY="auto"; CFG_NODE_IP="192.168.1.10"; }
  clear_mesh_mgmt_aliases() { :; }
  _mesh_sync_ctrl_marp() { :; }
  set_bridge_stp_prio() { :; }
  get_mac_seed_oct() { echo "10"; }
  arping() { return 0; }
  ifup() { return 0; }
  ubus() { return 0; }
  record_pre_mesh_lan() { return 0; }
  doanduy_uci_read_committed() { printf "config wifi-iface 'ap0'
	option mode 'ap'
" > "$2"; return 0; }
  uci() {
    case "$*" in
      "-q get doanduy_mwan.main.enabled") echo "0" ;;
      "-q get network.lan.ipaddr") echo "192.168.1.1" ;;
      *-q\ show\ __tx_w*) echo "__tx_w.ap0=wifi-iface" ;;
      *) echo "" ;;
    esac
  }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network wan") echo "interface" ;;
      "network wan.disabled") echo "0" ;;
      "network lan.ipaddr") echo "192.168.1.1" ;;
      *) echo "" ;;
    esac
  }
  _mesh_get_brlan_dev_sec() { echo "cfg_brlan"; }
  _mesh_list_has_tok() {
    grep -q "^add_list $2.$3=$4$" "$fixture/f14_uci_ops" 2>/dev/null
  }
  _mesh_wops_begin() { echo "$fixture/f14_wops"; }
  _mesh_wops_emit() { :; }
  _mesh_wops_commit() { return 0; }
  maximize_all_5g_radios() { echo "0"; }
  sync_node_services() { echo "$1" > "$NODE_SVC_MODE_FILE"; return 0; }
  _verify_brlan_has_ip() { return 0; }
  safe_wifi_reload() { :; }
  safe_wifi_reload_sync() { :; }
  _mesh_kick_stale_ap_clients() { :; }
  MESH_SYS_NET="$fixture/wired_sys"
  mkdir -p "$MESH_SYS_NET/eth0"
  echo 1 > "$MESH_SYS_NET/eth0/carrier"
  apply_wired_node_role "eth0" "192.168.1.1" "1"
  [ "$(cat "$NODE_SVC_MODE_FILE")" = "l2_node" ]
  grep -q 'add_list cfg_brlan.ports=eth0' "$fixture/f14_uci_ops"
  grep -q 'set lan.ipaddr=192.168.1.10' "$fixture/f14_uci_ops"
  grep -q 'set lan.gateway=192.168.1.1' "$fixture/f14_uci_ops"
  grep -q 'delete mesh_uplink' "$fixture/f14_uci_ops"
  grep -q '1-MẠNG PHẲNG L2 DÂY' "$fixture/f14_logs"
  # Verify release_wired_wan_uplink unbridges eth0 from cfg_brlan
  : > "$fixture/f14_uci_ops"
  _mesh_list_has_tok() { [ "$2" = "cfg_brlan" ] && [ "$4" = "eth0" ]; }
  _mesh_uci_get_committed() { echo ""; }
  release_wired_wan_uplink
  grep -q 'del_list cfg_brlan.ports=eth0' "$fixture/f14_uci_ops"

  # 14e: apply_node_role Flat L2 wireless puts mesh_uplink on 172.31.253.x, br-lan on 192.168.1.x, l2_node & GRE proto 47
  rm -f "$WIRED_WAN_MARKER" "$fixture/f14_uci_ops"
  uci() {
    case "$*" in
      "-q get doanduy_mwan.main.enabled") echo "0" ;;
      "-q get network.lan.ipaddr") echo "192.168.1.1" ;;
      "-q get wireless."*|"-q get network.mesh_uplink.device") echo "" ;;
      *) echo "" ;;
    esac
  }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network lan.ipaddr") echo "192.168.1.1" ;;
      *) echo "" ;;
    esac
  }
  radio_supports_channel() { return 0; }
  get_best_mesh_radio() { echo "radio0"; }
  pick_free_node_ip() { echo "192.168.1.10"; }
  get_local_uplink_info() { echo ""; }
  stop_mesh_udp_relay() { :; }
  _mesh_sta_is_associated() { return 0; }
  heal_invalid_radio_channels() { echo "0"; }
  maximize_mesh_radio_perf() { echo "0"; }
  isolate_nss_offload_sta_radio() { echo "0"; }
  sync_mesh_join_ap() { :; }
  ensure_node_system_hygiene() { :; }
  optimize_hw_offload() { :; }
  configure_roaming_on_user_aps() { echo "0"; }
  optimize_2g_channel() { echo "0"; }
  ensure_node_relay_ap() { :; }
  _record_pre_mesh_dhcp_snapshot() { return 0; }
  disable_mesh_sta_powersave() { :; }
  _spawn_delayed_node_net_worker() { :; }
  fetch_http_fast() { echo ""; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  apply_node_role "DOANDUY_MESH" "36" "AA:BB:CC:DD:EE:FF" "radio0" "1"
  [ "$(cat "$NODE_SVC_MODE_FILE")" = "l2_node" ]
  grep -q 'set mesh_uplink.ipaddr=172.31.253.10' "$fixture/f14_uci_ops"
  grep -q 'set mesh_uplink.gateway=172.31.253.1' "$fixture/f14_uci_ops"
  grep -q 'set lan.ipaddr=192.168.1.10' "$fixture/f14_uci_ops"
  grep -q 'set lan.gateway=192.168.1.1' "$fixture/f14_uci_ops"
  grep -q 'set mesh_uplink_allow_gre.proto=47' "$fixture/f14_uci_ops"

  # 14f: reconcile_once L2 rescue DHCP guard at elapsed >= 45 and auto-stop on Main recovery
  echo "l2_node" > "$NODE_SVC_MODE_FILE"
  rm -f "$FLAT_L2_RESCUE_FLAG" "$LOST_TS_FILE" "$fixture/f14_uci_ops" "$fixture/f14_logs"
  echo "500" > "$LOST_TS_FILE"
  echo "1" > "$HAD_PEER_FILE"
  has_local_modem_hw() { return 1; }
  get_active_role() { echo "node"; }
  get_pairing_remaining() { echo "0"; }
  get_local_uplink_info() { echo ""; }
  get_mesh_sta_ifname() { echo "phy1-sta0"; }
  _mesh_get_underlay_gateway() { echo "172.31.253.1"; }
  udhcpc() { return 1; }
  ping() { return 1; }
  ifup() { :; }
  _mesh_sta_is_associated() { return 0; }
  scan_for_master_mesh() { return 1; }
  is_epoch_current() { return 0; }
  refresh_status_cache() { :; }
  with_dnsmasq_lock() { "$@"; }
  sync_node_services() { echo "$1" > "$fixture/f14_svc_called"; return 0; }
  date() { [ "$1" = "+%s" ] && echo "560" || echo "0"; }
  mono_now() { echo "560"; }
  _mesh_mono_uptime_int() { echo "560"; }
  check_direct_internet() { return 1; }
  restore_called=0
  restore_default_standalone() { restore_called=1; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "doanduy_mesh mesh.pairing_history") echo "paired" ;;
      "network lan.ipaddr") echo "192.168.1.10" ;;
      *) echo "" ;;
    esac
  }
  reconcile_once
  [ "$restore_called" = "0" ]
  [ -f "$FLAT_L2_RESCUE_FLAG" ]
  grep -q 'set lan.start=200' "$fixture/f14_uci_ops"
  # Recovery when Main returns
  ping() { return 0; }
  probe_wired_mesh_upstream() { return 1; }
  verify_unique_node_ip() { :; }
  ensure_mesh_udp_relay() { :; }
  disable_mesh_sta_powersave() { :; }
  stop_mesh_udp_relay() { :; }
  reconcile_once
  [ ! -f "$FLAT_L2_RESCUE_FLAG" ]
  [ "$(cat "$fixture/f14_svc_called")" = "l2_node" ]

  # 14g: _mesh_ensure_gretap_link recreates dd_l2_tun when lower dev changed (e.g. dev if18 after wifi reload)
  DOANDUY_MESH_TEST_SKIP_KERNEL=""
  MESH_SYS_NET="$fixture/snet"
  mkdir -p "$MESH_SYS_NET/phy1-sta0" "$MESH_SYS_NET/br-lan/brif" "$MESH_SYS_NET/dd_l2_tun"
  echo 1500 > "$MESH_SYS_NET/dd_l2_tun/mtu"
  : > "$fixture/f14_gre_cmds"
  ip() {
    if [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ]; then
      echo "21: dd_l2_tun@if18: <UP> mtu 1500 gretap remote 172.31.253.1 local 172.31.253.10 dev if18 ttl inherit"
      return 0
    fi
    echo "ip $*" >> "$fixture/f14_gre_cmds"
    return 0
  }
  _mesh_ensure_gretap_link "dd_l2_tun" "172.31.253.10" "172.31.253.1" "phy1-sta0" "br-lan"
  grep -q 'ip link del dev dd_l2_tun' "$fixture/f14_gre_cmds"
  grep -q 'ip link add dd_l2_tun type gretap local 172.31.253.10 remote 172.31.253.1 dev phy1-sta0' "$fixture/f14_gre_cmds"
  : > "$fixture/f14_gre_cmds"
  touch "$MESH_SYS_NET/br-lan/brif/dd_l2_tun"
  ip() {
    if [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ]; then
      echo "21: dd_l2_tun@phy1-sta0: <UP> mtu 1500 gretap remote 172.31.253.1 local 172.31.253.10 dev phy1-sta0 ttl 64 tos inherit"
      return 0
    fi
    echo "ip $*" >> "$fixture/f14_gre_cmds"
    return 0
  }
  _mesh_ensure_gretap_link "dd_l2_tun" "172.31.253.10" "172.31.253.1" "phy1-sta0" "br-lan"
  { _ng_rc=0; grep -q 'ip link del' "$fixture/f14_gre_cmds" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1017)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'ip link add' "$fixture/f14_gre_cmds" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1018)" >&2; exit 1; }; }
  # Only MTU drift fixes MTU in-place without recreating healthy GRETAP tunnel; failed add records error marker
  echo 1400 > "$MESH_SYS_NET/dd_l2_tun/mtu"
  : > "$fixture/f14_gre_cmds"
  _mesh_ensure_gretap_link "dd_l2_tun" "172.31.253.10" "172.31.253.1" "phy1-sta0" "br-lan"
  { _ng_rc=0; grep -q 'ip link del' "$fixture/f14_gre_cmds" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1023)" >&2; exit 1; }; }
  grep -q 'ip link set dev dd_l2_tun mtu 1500' "$fixture/f14_gre_cmds"
  FLAT_L2_GRETAP_ERR_FILE="$fixture/gretap.err"
  ip() {
    case "$1:$2:$3" in
      link:add:*) echo "RTNETLINK answers: Not supported"; return 2 ;;
      *) return 0 ;;
    esac
  }
  ! _mesh_ensure_gretap_link "dd_l2_new" "172.31.253.10" "172.31.253.1" "phy1-sta0" "br-lan"
  grep -q 'add:dd_l2_new:RTNETLINK answers: Not supported' "$fixture/gretap.err"
  DOANDUY_MESH_TEST_SKIP_KERNEL=1
  MESH_SYS_NET="$fixture/snet_empty"
  mkdir -p "$MESH_SYS_NET"

  # 14h: pick_free_node_ip honors own CFG_NODE_IP=192.168.1.10 even if old mesh_uplink held 192.168.1.10
  sed -n '/^pick_free_node_ip() {$/,/^}/p' "$auto_mesh" > "$fixture/fn_pick14.sh"
  . "$fixture/fn_pick14.sh"
  CFG_NODE_IP="192.168.1.10"
  get_node_ip() { echo "192.168.10.1"; }
  get_all_local_macs() { echo ",04:5F:A6:3B:64:82,06:5F:A6:3B:64:83,"; }
  ubus() { echo '{"l3_device":"phy1-sta0"}'; }
  jsonfilter() {
    local _raw=""; _raw=$(cat)
    case "$*" in
      *"l3_device"*) echo "phy1-sta0" ;;
      *"mac"*) echo "06:5F:A6:3B:64:83" ;;
    esac
  }
  fetch_http_fast() { echo '{"peers":[{"ip":"192.168.1.10","mac":"06:5F:A6:3B:64:83"}]}'; }
  ping() { return 0; }
  arping() { return 1; }
  awk() { case "$*" in *"/proc/net/arp"*) return 0 ;; *) command awk "$@" ;; esac; }
  uci() {
    case "$*" in
      "-q get network.mesh_uplink.ipaddr") echo "192.168.1.10" ;;
      "-q get network.lan.ipaddr") echo "192.168.10.1" ;;
      *) echo "" ;;
    esac
  }
  [ "$(pick_free_node_ip 192.168.1)" = "192.168.1.10" ]
  unset -f awk

  # 14i (r162): Rebooted L2 node without /tmp svc_mode or dd_l2_tun keeps 192.168.1.10 on br-lan (not flushed by line 9023)
  rm -f "$NODE_SVC_MODE_FILE"
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network mesh_uplink.ipaddr") echo "172.31.253.10" ;;
      "network lan.ipaddr") echo "192.168.1.10" ;;
      "network lan.gateway") echo "192.168.1.1" ;;
      *) echo "" ;;
    esac
  }
  _mesh_is_l2_mode_active
  : > "$fixture/f14_flushed"
  flush_brlan_master_subnet() { echo "FLUSHED" > "$fixture/f14_flushed"; }
  ping() { return 0; }
  _mesh_ensure_node_l2_tunnel() { :; }
  _mesh_get_underlay_gateway() { echo "172.31.253.1"; }
  _mesh_kick_stale_ap_clients() { :; }
  reconcile_once
  { _ng_rc=0; grep -q 'FLUSHED' "$fixture/f14_flushed" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1084)" >&2; exit 1; }; }
)

# Case 15 (r160): mesh_join dhcpv4=server + dnsmasq range self-heal, mesh_bssid affinity (+5000), and key/ssid mismatch trigger in reconcile_once
(
  c15="$fixture/c15_funcs.sh"
  mkdir -p "$fixture/c15_run"
  grep -q '"mesh_bssid":"%s"' "$mod_dir/root/www/cgi-bin/mesh_join"
  {
    sed -n '/^sync_mesh_join_ap() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_save_onboarded_creds() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^parse_iw_scan_mesh() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_is_donor_enabled() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_controller_has_donor_internet() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^reconcile_once() {$/,/^}$/p' "$auto_mesh"
  } > "$c15"
  . "$c15"

  CFG_ENABLED="1"
  CFG_RELAY_AP="0"
  CFG_SSID="DOANDUY_MESH"
  LEGACY_MESH_SSID="SysMesh_Backhaul"
  JOIN_MESH_SSID="DOANDUY_MESH_JOIN"
  JOIN_MESH_KEY="DDMeshJoin#2026"
  CFG_KEY="ddm_50021275def8b4733f6b48c9"
  CFG_PREFER_RELAY="0"
  ONBOARD_BSSID_FILE="$fixture/c15_onboard_bssid"
  ONBOARD_GW_FILE="$fixture/c15_onboard_gw"

  # 15a: sync_mesh_join_ap sets dhcp.mesh_join.dhcpv4=server and restarts dnsmasq
  _mesh_is_join_window_open() { return 0; }
  _mesh_pick_join_radio() { echo "radio0"; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network mesh_join.ipaddr") echo "192.168.252.1" ;;
      "firewall mesh_join_zone.name") echo "mesh_join" ;;
      "wireless mesh_join_ap.ssid") echo "DOANDUY_MESH_JOIN" ;;
      "wireless mesh_join_ap.device") echo "radio0" ;;
      "wireless mesh_join_ap.key") echo "DDMeshJoin#2026" ;;
      *) echo "" ;;
    esac
  }
  : > "$fixture/c15_dhcp_ops"
  _mesh_uci_apply_isolated() {
    [ "$1" = "dhcp" ] && cat "$2" >> "$fixture/c15_dhcp_ops"
    return 0
  }
  dnsmasq_ctl_locked() { echo "$1" > "$fixture/c15_dnsmasq_ctl"; }
  safe_wifi_reload() { :; }
  teardown_mesh_join_ap() { :; }
  sync_mesh_join_ap "controller"
  grep -q 'set mesh_join\.dhcpv4=server' "$fixture/c15_dhcp_ops"
  [ "$(cat "$fixture/c15_dnsmasq_ctl")" = "restart" ]

  # 15b: _mesh_save_onboarded_creds saves mesh_bssid to ONBOARD_BSSID_FILE
  get_mesh_cfg() { :; }
  log_mesh() { :; }
  jsonfilter() {
    local _raw=""; _raw=$(cat)
    case "$*" in
      *"@.ok"*) echo "true" ;;
      *"@.ssid"*) echo "DOANDUY_MESH" ;;
      *"@.key"*) echo "ddm_50021275def8b4733f6b48c9" ;;
      *"@.cluster_id"*) echo "2425a46ddbea3976" ;;
      *"@.controller_ip"*) echo "192.168.1.1" ;;
      *"@.mesh_bssid"*) echo "ca:7f:54:bc:aa:88" ;;
      *"@.used_ips"*) echo "192.168.1.1" ;;
    esac
  }
  _mesh_save_onboarded_creds '{"ok":true}'
  [ "$(cat "$ONBOARD_BSSID_FILE")" = "CA:7F:54:BC:AA:88" ]

  # 15c: parse_iw_scan_mesh prefers ONBOARD_BSSID (-60 dBm) over louder neighbor (-40 dBm)
  _best=$(printf 'BSS de:d8:7c:54:8c:d8(on phy1-sta0)\n\tprimary channel: 36\n\tsignal: -40.00 dBm\n\tSSID: DOANDUY_MESH\nBSS ca:7f:54:bc:aa:88(on phy1-sta0)\n\tprimary channel: 36\n\tsignal: -60.00 dBm\n\tSSID: DOANDUY_MESH\n' | parse_iw_scan_mesh "DOANDUY_MESH_R" ",00:11:22:33:44:55,")
  printf '%s' "$_best" | grep -q '|CA:7F:54:BC:AA:88|-60|1|'

  # 15d: reconcile_once invokes apply_node_role when mesh_sta.key mismatches CFG_KEY even if BSSID/channel match
  CFG_MODE="node"
  LOST_TS_FILE="$fixture/c15_lost"
  HAD_PEER_FILE="$fixture/c15_had"
  NUDGE_DONE_FILE="$fixture/c15_nudge"
  PAIR_UNTIL_FILE="$fixture/c15_pair"
  SCAN_MISS_FILE="$fixture/c15_miss"
  CTRL_LOST_TS_FILE="$fixture/c15_clost"
  IDLE_FLAG_FILE="$fixture/c15_idle"
  NODE_SVC_STATE_FILE="$fixture/c15_svc"
  NODE_SVC_MODE_FILE="$fixture/c15_mode"
  WIRED_WAN_MARKER="$fixture/c15_wired"
  AP_ROAM_SNAP_FILE="$fixture/c15_roam"
  rm -f "$fixture/c15_mode" "$fixture/c15_wired" "$NUDGE_DONE_FILE" /tmp/doanduy_mesh_nudge_ts
  echo "500" > "$LOST_TS_FILE"
  mkdir -p "$fixture/c15_nudge_dir"
  is_r1_lan_tunnel_active() { return 1; }
  ensure_mesh_uci() { :; }
  get_mesh_cfg() { :; }
  is_r1_lan_tunnel_active() { return 1; }
  _mesh_wops_begin() { echo "$fixture/c17_wops"; : > "$fixture/c17_wops"; }
  _mesh_wops_commit() { rm -f "${1:-}"; return 0; }
  WIFI_HELPER="$fixture/no_wifi_helper"
  stop_mesh_udp_relay() { :; }
  _mesh_uci_apply_isolated() { return 0; }
  _mesh_local_modem_all_no_sim() { return 1; }
  has_local_modem_hw() { return 1; }
  get_active_role() { echo "node"; }
  get_local_uplink_info() { echo ""; }
  _mesh_is_l2_mode_active() { return 1; }
  flush_brlan_master_subnet() { :; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  get_node_ip() { echo "192.168.1.10"; }
  get_pairing_remaining() { echo "0"; }
  verify_unique_node_ip() { :; }
  uci() { echo ""; }
  ubus() { echo ""; }
  jsonfilter() { echo ""; }
  ping() { return 1; }
  arping() { return 1; }
  sleep() { :; }
  get_wired_wan_uplink_if() { echo ""; }
  probe_wired_mesh_upstream() { return 1; }
  mono_now() { echo "520"; }
  get_mesh_sta_ifname() { echo "phy1-sta0"; }
  _mesh_sta_is_associated() { return 1; }
  ifup() { :; }
  _mesh_try_join_onboarding() { return 1; }
  scan_for_master_mesh() {
    FOUND_MESH_SSID="DOANDUY_MESH"
    FOUND_MESH_CHAN="36"
    FOUND_MESH_BSSID="CA:7F:54:BC:AA:88"
    FOUND_MESH_RADIO="radio1"
    FOUND_MESH_TIER="1"
    return 0
  }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "wireless mesh_sta.bssid") echo "CA:7F:54:BC:AA:88" ;;
      "wireless mesh_sta.device") echo "radio1" ;;
      "wireless radio1.channel") echo "36" ;;
      "wireless mesh_sta.key") echo "OLD_WRONG_KEY" ;;
      "wireless mesh_sta.ssid") echo "DOANDUY_MESH" ;;
      *) echo "" ;;
    esac
  }
  : > "$fixture/c15_applied"
  apply_node_role() { echo "$1|$3|$CFG_KEY" > "$fixture/c15_applied"; return 0; }
  sync_mesh_join_ap() { :; }
  is_epoch_current() { return 0; }
  refresh_status_cache() { :; }
  reconcile_once
  grep -q '^DOANDUY_MESH|CA:7F:54:BC:AA:88|ddm_50021275def8b4733f6b48c9$' "$fixture/c15_applied"
)

# Behavioral test 16: mt_wifi SiteSurvey parser & apclix0/rax0 driver abstraction
sh -n "$mod_dir/root/www/cgi-bin/mesh_join"
sh -n "$mod_dir/root/www/cgi-bin/mesh_probe"
(
  grep -q '_mesh_radio_drv_type' "$auto_mesh"
  grep -q 'get_site_survey' "$auto_mesh"
  grep -q 'apclix0' "$auto_mesh"
  grep -q '_mesh_sync_node_donor_uplink' "$auto_mesh"
  grep -q 'donor_uplink' "$mesh_js"
  grep -q 'donor_uplink' "$mesh_rpcd"
  sed -n '/^_mesh_radio_drv_type() {$/,/^get_local_uplink_info() {$/p' "$auto_mesh" | sed '$d' > "$fixture/fn_mtw.sh"
  sed -i "s|/sys/class/net/|$fixture/sys16/|g" "$fixture/fn_mtw.sh"
  mkdir -p "$fixture/sys16/rax0"
  MESH_SYS_NET="$fixture/sys16"
  uci() {
    case "$*" in
      "-q get wireless.radio1.type") echo "mtwifi" ;;
      "-q get wireless.radio0.type") echo "mac80211" ;;
      "-q get wireless.radio1.phy") echo "rax0" ;;
      *) echo "" ;;
    esac
  }
  get_radio_for_ifname() { echo "radio1"; }
  sleep() { :; }
  iwpriv() {
    case "$2" in
      get_site_survey)
        printf 'No  Ch   SSID                             BSSID               Security               Siganl(%%) W-Mode\n'
        printf '1   149  DOANDUY_MESH                     ca:7f:54:bc:aa:88   WPA2PSK/AES            92        11a/n/ac/ax\n'
        printf '2   36   Other_AP                         11:22:33:44:55:66   OPEN/NONE              40        11a\n'
        ;;
    esac
  }
  . "$fixture/fn_mtw.sh"
  get_radio_for_ifname() { echo "radio1"; }
  [ "$(_mesh_radio_drv_type radio1)" = "mtwifi" ]
  [ "$(_mesh_radio_drv_type radio0)" = "mac80211" ]
  _raw=$(_mesh_scan_wifi_raw "apclix0")
  echo "$_raw" | grep -q 'Address: CA:7F:54:BC:AA:88'
  echo "$_raw" | grep -q 'ESSID: "DOANDUY_MESH"'
  echo "$_raw" | grep -q 'Channel: 149'
)

# Behavioral test 17: donor_uplink=1 stays node even with local 5G + direct internet
(
  . "$fixture/fn_reconcile.sh"
  CFG_ENABLED="1"; CFG_MODE="auto"; CFG_DONOR_UPLINK="1"
  CFG_SSID="DOANDUY_MESH"; CFG_KEY="ddm_50021275def8b4733f6b48c9"
  CFG_WIFI_SYNC_MODE="custom"; CFG_RELAY_AP="0"; CFG_PREFER_RELAY="0"; CFG_TOPOLOGY="flat_l2"
  PAIR_UNTIL_FILE="$fixture/c17_pair"
  HAD_PEER_FILE="$fixture/c17_had"
  SCAN_MISS_FILE="$fixture/c17_miss"
  DIRECT_OK_STREAK_FILE="$fixture/c17_streak"
  NUDGE_DONE_FILE="$fixture/c17_nudge"
  LOST_TS_FILE="$fixture/c17_lost"
  CTRL_LOST_TS_FILE="$fixture/c17_clost"
  IDLE_FLAG_FILE="$fixture/c17_idle"
  NODE_SVC_STATE_FILE="$fixture/c17_svc_state"
  NODE_PAUSED_FLAG="$fixture/c17_paused"
  AP_ROAM_SNAP_FILE="$fixture/c17_roam"
  UNMESH_FW_RELOAD_PENDING="$fixture/c17_fw"
  WIRED_WAN_MARKER="$fixture/c17_wired"
  ensure_mesh_uci() { :; }
  get_mesh_cfg() { :; }
  is_r1_lan_tunnel_active() { return 1; }
  _mesh_wops_begin() { echo "$fixture/c17_wops"; : > "$fixture/c17_wops"; }
  _mesh_wops_commit() { rm -f "${1:-}"; return 0; }
  WIFI_HELPER="$fixture/no_wifi_helper"
  stop_mesh_udp_relay() { :; }
  _mesh_uci_apply_isolated() { return 0; }
  _mesh_local_modem_all_no_sim() { return 1; }
  has_local_modem_hw() { return 0; }
  get_active_role() { echo "node"; }
  get_local_uplink_info() { echo "CA:7F:54:BC:AA:88|DOANDUY_MESH|-45"; }
  _mesh_is_l2_mode_active() { return 0; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  _mesh_get_underlay_gateway() { echo "172.31.253.1"; }
  get_mesh_sta_ifname() { echo "phy1-sta0"; }
  check_direct_internet() { return 0; }
  ping() { return 0; }
  uci() { echo ""; }
  ubus() { echo '{"l3_device":"phy1-sta0"}'; }
  jsonfilter() { echo "phy1-sta0"; }
  mono_now() { echo "520"; }
  verify_unique_node_ip() { :; }
  _mesh_ensure_node_l2_tunnel() { :; }
  _mesh_sync_node_donor_uplink() { echo "donor_synced" > "$fixture/c17_donor"; return 0; }
  _mesh_teardown_node_donor_uplink() { :; }
  apply_controller_role() { echo "bad_ctrl" > "$fixture/c17_ctrl"; return 0; }
  ensure_node_system_hygiene() { :; }
  ensure_node_relay_ap() { :; }
  maximize_all_5g_radios() { echo "0"; }
  disable_mesh_sta_powersave() { :; }
  sync_node_services() { :; }
  sync_mesh_join_ap() { :; }
  is_epoch_current() { return 0; }
  refresh_status_cache() { :; }
  touch "$fixture/off_done" "$fixture/opt2g" "$fixture/hyg" 2>/dev/null || true
  : > "$fixture/c17_ctrl"
  : > "$fixture/c17_donor"
  reconcile_once
  [ ! -s "$fixture/c17_ctrl" ]
  grep -q 'donor_synced' "$fixture/c17_donor"
)

# Behavioral test 18: donor_uplink=auto on l2_node stays node + syncs donor; Controller stays controller on WAN loss when donor internet UP
(
  . "$fixture/fn_reconcile.sh"
  CFG_ENABLED="1"; CFG_MODE="auto"; CFG_DONOR_UPLINK="auto"
  CFG_SSID="DOANDUY_MESH"; CFG_KEY="ddm_50021275def8b4733f6b48c9"
  CFG_WIFI_SYNC_MODE="custom"; CFG_RELAY_AP="0"; CFG_PREFER_RELAY="0"; CFG_TOPOLOGY="flat_l2"
  PAIR_UNTIL_FILE="$fixture/c18_pair"; HAD_PEER_FILE="$fixture/c18_had"; SCAN_MISS_FILE="$fixture/c18_miss"
  DIRECT_OK_STREAK_FILE="$fixture/c18_streak"; NUDGE_DONE_FILE="$fixture/c18_nudge"; LOST_TS_FILE="$fixture/c18_lost"
  CTRL_LOST_TS_FILE="$fixture/c18_clost"; IDLE_FLAG_FILE="$fixture/c18_idle"; NODE_SVC_STATE_FILE="$fixture/c18_svc_state"
  NODE_PAUSED_FLAG="$fixture/c18_paused"; AP_ROAM_SNAP_FILE="$fixture/c18_roam"; UNMESH_FW_RELOAD_PENDING="$fixture/c18_fw"
  WIRED_WAN_MARKER="$fixture/c18_wired"; WIFI_HELPER="$fixture/no_wifi_helper"
  ensure_mesh_uci() { :; }
  get_mesh_cfg() { :; }
  is_r1_lan_tunnel_active() { return 1; }
  _mesh_wops_begin() { echo "$fixture/c18_wops"; : > "$fixture/c18_wops"; }
  _mesh_wops_commit() { rm -f "${1:-}"; return 0; }
  stop_mesh_udp_relay() { :; }
  _mesh_uci_apply_isolated() { return 0; }
  _mesh_local_modem_all_no_sim() { return 1; }
  has_local_modem_hw() { return 0; }
  get_active_role() { echo "node"; }
  get_local_uplink_info() { echo "CA:7F:54:BC:AA:88|DOANDUY_MESH|-45"; }
  _mesh_is_l2_mode_active() { return 0; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  _mesh_get_underlay_gateway() { echo "172.31.253.1"; }
  get_mesh_sta_ifname() { echo "phy1-sta0"; }
  check_direct_internet() { return 0; }
  ping() { return 0; }
  uci() { echo ""; }
  ubus() { echo '{"l3_device":"phy1-sta0"}'; }
  jsonfilter() { echo "phy1-sta0"; }
  mono_now() { echo "620"; }
  verify_unique_node_ip() { :; }
  _mesh_ensure_node_l2_tunnel() { :; }
  _mesh_is_donor_enabled() { [ "${CFG_DONOR_UPLINK:-auto}" != "0" ]; }
  _mesh_sync_node_donor_uplink() { echo "auto_donor_synced" > "$fixture/c18_donor"; return 0; }
  _mesh_teardown_node_donor_uplink() { :; }
  _mesh_controller_has_donor_internet() { return 0; }
  apply_controller_role() { echo "bad_ctrl" > "$fixture/c18_ctrl"; return 0; }
  ensure_node_system_hygiene() { :; }
  ensure_node_relay_ap() { :; }
  maximize_all_5g_radios() { echo "0"; }
  disable_mesh_sta_powersave() { :; }
  sync_node_services() { :; }
  sync_mesh_join_ap() { :; }
  is_epoch_current() { return 0; }
  refresh_status_cache() { :; }
  touch "$fixture/off_done" "$fixture/opt2g" "$fixture/hyg" 2>/dev/null || true
  : > "$fixture/c18_ctrl"; : > "$fixture/c18_donor"
  reconcile_once
  [ ! -s "$fixture/c18_ctrl" ]
  grep -q 'auto_donor_synced' "$fixture/c18_donor"

  # Controller direct WAN down past 90s MUST stay controller when donor internet is UP!
  get_active_role() { echo "controller"; }
  check_direct_internet() { return 1; }
  apply_node_role() { echo "bad_demote" > "$fixture/c18_demote"; return 0; }
  apply_controller_role() { :; }
  scan_for_master_mesh() { FOUND_MESH_TIER="1"; FOUND_MESH_SSID="OTHER"; FOUND_MESH_CHAN="36"; FOUND_MESH_BSSID="00:11:22:33:44:55"; return 0; }
  uci() {
    case "$*" in
      *"mesh_backhaul_ap"*) echo "mesh_backhaul_ap" ;;
      *) echo "" ;;
    esac
  }
  echo "1" > "$fixture/c18_clost"
  : > "$fixture/c18_demote"
  reconcile_once
  [ ! -s "$fixture/c18_demote" ]
  [ ! -f "$fixture/c18_clost" ]
)

# Static & Behavioral test 19: RFC1918 blackhole in table 299, MSS output hook, L7 non-captive check & multi-tier (up to MAX_MESH_TIER=5) relay + 4-tier tree walk
grep -q '10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10 0.0.0.0/8' "$auto_mesh"
grep -q 'chain output' "$auto_mesh"
grep -q '_mesh_node_has_verified_wan' "$auto_mesh"
grep -Fq '${_td_cur:-1}" -ge "${MAX_MESH_TIER:-5}"' "$auto_mesh"
grep -Fq 'MAX_MESH_TIER="${MAX_MESH_TIER:-5}"' "$auto_mesh"

# Behavioral test 20: Production _mesh_resolve_peer_tree against 4-hop chain, 2-node cycle, AND 9-node ring + relay_auth HMAC binding
cat > "$fixture/c20_nodes" <<'C20_EOF'
192.168.1.10|AA:00:00:00:00:10|N10|M10|BB:00:00:00:00:10|CC:00:00:00:00:01|-40|1|0
192.168.1.11|AA:00:00:00:00:11|N11|M11|BB:00:00:00:00:11|BB:00:00:00:00:10|-45|2|1
192.168.1.12|AA:00:00:00:00:12|N12|M12|BB:00:00:00:00:12|BB:00:00:00:00:11|-50|2|0
192.168.1.14|AA:00:00:00:00:14|N14|M14|BB:00:00:00:00:14|BB:00:00:00:00:12|-55|2|2
C20_EOF
cat > "$fixture/c20_cycle" <<'C20C_EOF'
192.168.1.20|AA:00:00:00:00:20|N20|M20|BB:00:00:00:00:20|BB:00:00:00:00:21|-40|2|0
192.168.1.21|AA:00:00:00:00:21|N21|M21|BB:00:00:00:00:21|BB:00:00:00:00:20|-42|2|0
C20C_EOF
cat > "$fixture/c20_ring9" <<'C20R_EOF'
192.168.1.31|AA:00:00:00:00:31|N31|M31|BB:00:00:00:00:31|BB:00:00:00:00:32|-40|2|0
192.168.1.32|AA:00:00:00:00:32|N32|M32|BB:00:00:00:00:32|BB:00:00:00:00:33|-40|2|0
192.168.1.33|AA:00:00:00:00:33|N33|M33|BB:00:00:00:00:33|BB:00:00:00:00:34|-40|2|0
192.168.1.34|AA:00:00:00:00:34|N34|M34|BB:00:00:00:00:34|BB:00:00:00:00:35|-40|2|0
192.168.1.35|AA:00:00:00:00:35|N35|M35|BB:00:00:00:00:35|BB:00:00:00:00:36|-40|2|0
192.168.1.36|AA:00:00:00:00:36|N36|M36|BB:00:00:00:00:36|BB:00:00:00:00:37|-40|2|0
192.168.1.37|AA:00:00:00:00:37|N37|M37|BB:00:00:00:00:37|BB:00:00:00:00:38|-40|2|0
192.168.1.38|AA:00:00:00:00:38|N38|M38|BB:00:00:00:00:38|BB:00:00:00:00:39|-40|2|0
192.168.1.39|AA:00:00:00:00:39|N39|M39|BB:00:00:00:00:39|BB:00:00:00:00:31|-40|2|0
C20R_EOF
sed -n '/^_mesh_hmac_sha256() {$/,/^_mesh_topo_kfp() {$/p' "$auto_mesh" | sed '$d' > "$fixture/fn_tree.sh"
sed -n '/^_mesh_resolve_peer_tree() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_tree.sh"
(
  # shellcheck disable=SC1090
  . "$fixture/fn_tree.sh"
  _c20_out=$(_mesh_resolve_peer_tree "$fixture/c20_nodes" "192.168.1.1" "CC:00:00:00:00:01" 5)
  printf '%s\n' "$_c20_out" | awk -F'|' '{print $1 "|" $2 "|" $8 "|" $11}' | grep -qx '192.168.1.10|192.168.1.1|1|0'
  printf '%s\n' "$_c20_out" | awk -F'|' '{print $1 "|" $2 "|" $8 "|" $11}' | grep -qx '192.168.1.11|192.168.1.10|2|0'
  printf '%s\n' "$_c20_out" | awk -F'|' '{print $1 "|" $2 "|" $8 "|" $11}' | grep -qx '192.168.1.12|192.168.1.11|3|0'
  printf '%s\n' "$_c20_out" | awk -F'|' '{print $1 "|" $2 "|" $8 "|" $11}' | grep -qx '192.168.1.14|192.168.1.12|4|0'
  _c20_cyc=$(_mesh_resolve_peer_tree "$fixture/c20_cycle" "192.168.1.1" "CC:00:00:00:00:01" 5)
  printf '%s\n' "$_c20_cyc" | awk -F'|' '{print $1 "|" $2 "|" $8 "|" $11}' | grep -qx '192.168.1.20|192.168.1.1|1|1'
  printf '%s\n' "$_c20_cyc" | awk -F'|' '{print $1 "|" $2 "|" $8 "|" $11}' | grep -qx '192.168.1.21|192.168.1.1|1|1'
  _c20_r9=$(_mesh_resolve_peer_tree "$fixture/c20_ring9" "192.168.1.1" "CC:00:00:00:00:01" 5)
  [ "$(printf '%s\n' "$_c20_r9" | awk -F'|' '$2=="192.168.1.1" && $8=="1" && $11=="1"' | wc -l | tr -cd '0-9')" -eq 9 ]
  # Unresolved wireless parent BSSID (missing parent relay) MUST also emit cyc=1!
  printf '192.168.1.40|AA:00:00:00:00:40|N40|M40|BB:00:00:00:00:40|DE:AD:BE:EF:00:99|-45|2|0\n' > "$fixture/c20_unres"
  _c20_ur=$(_mesh_resolve_peer_tree "$fixture/c20_unres" "192.168.1.1" "CC:00:00:00:00:01" 5)
  printf '%s\n' "$_c20_ur" | awk -F'|' '{print $1 "|" $2 "|" $11}' | grep -qx '192.168.1.40|192.168.1.1|1'
  if command -v lua >/dev/null 2>&1 && command -v sha256sum >/dev/null 2>&1; then
    _ra1=$(_mesh_relay_auth_sig "ClusterKey#2026!" "DOANDUY_MESH" "node" "192.168.1.10" "AA:00:00:00:00:10" "1797390000" "nonce99" "BB:00:00:00:00:10" "false" "CC:00:00:00:00:01" "2" "false")
    _ra2=$(_mesh_relay_auth_sig "ClusterKey#2026!" "DOANDUY_MESH" "node" "192.168.1.10" "AA:00:00:00:00:10" "1797390000" "nonce99" "" "true" "CC:00:00:00:00:01" "2" "false")
    _ra3=$(_mesh_relay_auth_sig "ClusterKey#2026!" "DOANDUY_MESH" "node" "192.168.1.10" "AA:00:00:00:00:10" "1797390000" "nonce99" "BB:00:00:00:00:10" "false" "CC:00:00:00:00:02" "2" "false")
    _ra4=$(_mesh_relay_auth_sig "ClusterKey#2026!" "DOANDUY_MESH" "node" "192.168.1.10" "AA:00:00:00:00:10" "1797390000" "nonce99" "BB:00:00:00:00:10" "false" "CC:00:00:00:00:01" "4" "false")
    _ra5=$(_mesh_relay_auth_sig "ClusterKey#2026!" "DOANDUY_MESH" "node" "192.168.1.10" "AA:00:00:00:00:10" "1797390000" "nonce99" "BB:00:00:00:00:10" "false" "CC:00:00:00:00:01" "2" "true")
    [ "${#_ra1}" -eq 64 ] && [ "${#_ra2}" -eq 64 ] && [ "${#_ra3}" -eq 64 ] && [ "${#_ra4}" -eq 64 ] && [ "${#_ra5}" -eq 64 ] && [ "$_ra1" != "$_ra2" ] && [ "$_ra1" != "$_ra3" ] && [ "$_ra1" != "$_ra4" ] && [ "$_ra1" != "$_ra5" ]
    # Producer test: collect_relay_children_json MUST signal incomplete=1 on unverified station, child reporting children_incomplete=true, or tampered children_incomplete=false without valid ddmesh-rel-v3 relay_auth; and incomplete=0 only when relay_auth authenticates false!
    sed -n '/^collect_relay_children_json() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_rc20.sh"
    sed -n '/^_mesh_peer_auth_sig() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_rc20.sh"
    sed -i "s|/tmp/dhcp.leases|$fixture/c20_leases|g; s|/proc/net/arp|$fixture/c20_arp|g" "$fixture/fn_rc20.sh"
    (
      . "$fixture/fn_rc20.sh"
      CFG_KEY="ClusterKey#2026!"; CFG_SSID="DOANDUY_MESH"
      resolve_mesh_backhaul_ap_ifname() { echo "phy1-ap1"; }
      _mesh_radio_drv_type() { echo "mac80211"; }
      _mesh_expire_stale_peer_routes() { :; }
      _mesh_extract_children_subs() { echo ""; }
      parse_dump_peer_metrics() { echo "-45|866 Mbps"; }
      merge_mesh_signal_label() { echo "-45 dBm"; }
      json_esc() { printf '%s' "$1"; }
      iw() {
        case "$*" in
          "dev phy1-ap1 info") return 0 ;;
          *) printf 'Station aa:00:00:00:00:cc (on phy1-ap1)\n' ;;
        esac
      }
      printf '0 aa:00:00:00:00:cc 192.168.14.10 C *\n' > "$fixture/c20_leases"
      : > "$fixture/c20_arp"
      # 1) Unreachable/failed child probe -> MUST return 1|[]
      fetch_http_fast() { echo ""; }
      _rc_fail=$(collect_relay_children_json "")
      [ "$_rc_fail" = "1|[]" ]
      # 2) Verified live nonce-bound child with children_incomplete:true -> MUST propagate 1|[...]
      _c20_ts=$(date +%s)
      jsonfilter() {
        _jf_in=$(cat)
        case "$2" in
          '@.model') echo "M" ;; '@.hostname') echo "H" ;; '@.mac') echo "AA:00:00:00:00:CC" ;;
          '@.role') echo "node" ;; '@.ip') echo "192.168.14.10" ;;
          '@.mesh_auth') printf '%s' "$_jf_in" | sed -n 's/.*"mesh_auth":"\([^"]*\)".*/\1/p' ;;
          '@.nonce') printf '%s' "$_jf_in" | sed -n 's/.*"nonce":"\([^"]*\)".*/\1/p' ;;
          '@.ts') echo "$_c20_ts" ;; '@.children_incomplete') printf '%s' "$_jf_in" | sed -n 's/.*"children_incomplete":\([a-z]*\).*/\1/p' ;;
          *) echo "" ;;
        esac
      }
      fetch_http_fast() {
        _fn_n="${1#*nonce=}"
        _fn_sig=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "" "" "$_c20_ts" "$_fn_n" "")
        _fn_ra=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "$_c20_ts" "$_fn_n" "" "true" "BB:00:00:00:00:10" "2" "true")
        printf '{"role":"node","ip":"192.168.14.10","mac":"AA:00:00:00:00:CC","ts":%s,"nonce":"%s","mesh_auth":"%s","mesh_bssid":"","uplink_bssid":"BB:00:00:00:00:10","tier_depth":2,"relay_ap_off":true,"relay_auth":"%s","children_incomplete":true,"children":[]}' "$_c20_ts" "$_fn_n" "$_fn_sig" "$_fn_ra"
      }
      _rc_prop=$(collect_relay_children_json "")
      [ "${_rc_prop%%|*}" = "1" ]
      # 3) Tampered child (children_incomplete flipped to false while relay_auth still signed for true!) -> MUST reject and return 1|[...]
      fetch_http_fast() {
        _fn_n="${1#*nonce=}"
        _fn_sig=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "" "" "$_c20_ts" "$_fn_n" "")
        _fn_ra=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "$_c20_ts" "$_fn_n" "" "true" "BB:00:00:00:00:10" "2" "true")
        printf '{"role":"node","ip":"192.168.14.10","mac":"AA:00:00:00:00:CC","ts":%s,"nonce":"%s","mesh_auth":"%s","mesh_bssid":"","uplink_bssid":"BB:00:00:00:00:10","tier_depth":2,"relay_ap_off":true,"relay_auth":"%s","children_incomplete":false,"children":[]}' "$_c20_ts" "$_fn_n" "$_fn_sig" "$_fn_ra"
      }
      _rc_tamper=$(collect_relay_children_json "")
      [ "${_rc_tamper%%|*}" = "1" ]
      # 4) Properly live nonce-signed child with children_incomplete:false (when cjson.safe present) -> MUST return 0|[...]
      if lua -e 'require("cjson.safe")' 2>/dev/null; then
        fetch_http_fast() {
          _fn_n="${1#*nonce=}"
          _fn_sig=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "" "" "$_c20_ts" "$_fn_n" "")
          _fn_ra=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "$_c20_ts" "$_fn_n" "" "true" "BB:00:00:00:00:10" "2" "false")
          printf '{"role":"node","ip":"192.168.14.10","mac":"AA:00:00:00:00:CC","ts":%s,"nonce":"%s","mesh_auth":"%s","mesh_bssid":"","uplink_bssid":"BB:00:00:00:00:10","tier_depth":2,"relay_ap_off":true,"relay_auth":"%s","children_incomplete":false,"children":[]}' "$_c20_ts" "$_fn_n" "$_fn_sig" "$_fn_ra"
        }
        _rc_ok=$(collect_relay_children_json "")
        [ "${_rc_ok%%|*}" = "0" ]
        # 5) Child with routed lan_subnet whose route install fails (e.g. foreign blackhole) -> MUST set incomplete=1!
        mesh_collect_connected_cidrs() { echo "192.168.10.0/24"; }
        mesh_safe_install_peer_route() { return 1; }
        uci() { case "$*" in *lan.ipaddr*) echo "192.168.10.1" ;; esac; }
        ubus() { echo '{"l3_device":"br-lan"}'; }
        jsonfilter() {
          _jf_in=$(cat)
          case "$2" in
            '@.l3_device') echo "br-lan" ;;
            '@.model') echo "M" ;; '@.hostname') echo "H" ;; '@.mac') echo "AA:00:00:00:00:CC" ;;
            '@.role') echo "node" ;; '@.ip') echo "192.168.14.10" ;; '@.lan_subnet') echo "192.168.60.0/24" ;;
            '@.mesh_auth') printf '%s' "$_jf_in" | sed -n 's/.*"mesh_auth":"\([^"]*\)".*/\1/p' ;;
            '@.nonce') printf '%s' "$_jf_in" | sed -n 's/.*"nonce":"\([^"]*\)".*/\1/p' ;;
            '@.ts') echo "$_c20_ts" ;; '@.children_incomplete') printf '%s' "$_jf_in" | sed -n 's/.*"children_incomplete":\([a-z]*\).*/\1/p' ;;
            *) echo "" ;;
          esac
        }
        fetch_http_fast() {
          _fn_n="${1#*nonce=}"
          _fn_sig=$(_mesh_peer_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "192.168.60.0/24" "" "$_c20_ts" "$_fn_n" "")
          _fn_ra=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.14.10" "AA:00:00:00:00:CC" "$_c20_ts" "$_fn_n" "" "true" "BB:00:00:00:00:10" "2" "false")
          printf '{"role":"node","ip":"192.168.14.10","mac":"AA:00:00:00:00:CC","lan_subnet":"192.168.60.0/24","ts":%s,"nonce":"%s","mesh_auth":"%s","mesh_bssid":"","uplink_bssid":"BB:00:00:00:00:10","tier_depth":2,"relay_ap_off":true,"relay_auth":"%s","children_incomplete":false,"children":[]}' "$_c20_ts" "$_fn_n" "$_fn_sig" "$_fn_ra"
        }
        _rc_rfail=$(collect_relay_children_json "")
        [ "${_rc_rfail%%|*}" = "1" ]
      fi
    )
    # Verify _mesh_show_exact_route BusyBox fallback catches blackhole /32 when `ip -4 route show exact` fails!
    sed -n '/^_mesh_show_exact_route() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_exr.sh"
    (
      . "$fixture/fn_exr.sh"
      ip() {
        case "$*" in
          "-4 route show exact "*) return 1 ;;
          "-4 route show 192.168.14.10/32") printf '192.168.14.0/24 via 192.168.1.10\nblackhole 192.168.14.10\n'; return 0 ;;
        esac
        return 1
      }
      _ex_out=$(_mesh_show_exact_route "192.168.14.10/32" "192.168.14.10")
      [ "$_ex_out" = "blackhole 192.168.14.10" ]
      ip() {
        case "$*" in
          "-4 route show exact "*) return 1 ;;
          "-4 route show 192.168.14.10/32") printf 'unrecognized_garbage_line\n'; return 0 ;;
        esac
        return 1
      }
      if _mesh_show_exact_route "192.168.14.10/32" "192.168.14.10" >/dev/null; then exit 1; fi
      ip() { return 1; }
      if _mesh_show_exact_route "192.168.14.10/32" "192.168.14.10" >/dev/null; then exit 1; fi
    )
    # Verify _mesh_show_table_197 (cold-boot ENOENT safe!), _mesh_show_probe_rules (pref 196 + ANY pref referencing table 197!), _mesh_cleanup_owned_probe_policy & _mesh_routes_all_p198 preserve pre-existing foreign rules & table-197 routes!
    sed -n '/^_mesh_routes_all_p198() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_pol.sh"
    sed -n '/^_mesh_rules_all_owned_probe() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_pol.sh"
    sed -n '/^_mesh_show_table_197() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_pol.sh"
    sed -n '/^_mesh_show_probe_rules() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_pol.sh"
    sed -n '/^_mesh_cleanup_owned_probe_policy() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_pol.sh"
    (
      . "$fixture/fn_pol.sh"
      : > "$fixture/pol_ops"
      ip() {
        case "$*" in
          "-N -4 rule show"|"-4 rule show")
            printf '196:\tfrom 192.168.1.0/24 lookup 197\n'
            printf '196:\tfrom all to 192.168.14.10 iif lo ipproto tcp dport 80 lookup 197 proto 198\n'
            printf '500:\tfrom all lookup 197\n'
            return 0 ;;
          "-N -4 route show table all"|"-4 route show table all")
            printf '10.0.0.0/24 via 192.168.1.2 dev wg0 table 197\n'
            printf '192.168.14.10 via 192.168.1.10 dev br-lan table 197 proto 198\n'
            return 0 ;;
          "-4 route show table 197") return 2 ;;
          *) printf '%s\n' "$*" >> "$fixture/pol_ops"; return 0 ;;
        esac
      }
      if _mesh_rules_all_owned_probe "$(_mesh_show_probe_rules)"; then exit 1; fi
      if _mesh_routes_all_p198 "$(_mesh_show_table_197)"; then exit 1; fi
      # Ambiguous/foreign rules or routes MUST skip all deletions cleanly!
      _mesh_cleanup_owned_probe_policy
      [ ! -s "$fixture/pol_ops" ]
      # Clean owned-only probe rule & table-197 route MUST be deleted with exact selectors (never blanket flush)!
      ip() {
        case "$*" in
          "-N -4 rule show"|"-4 rule show")
            printf '196:\tfrom all to 192.168.14.10 iif lo ipproto tcp dport 80 lookup 197 proto 198\n'
            return 0 ;;
          "-N -4 route show table all"|"-4 route show table all")
            printf '192.168.14.10 via 192.168.1.10 dev br-lan table 197 proto 198\n'
            return 0 ;;
          *) printf '%s\n' "$*" >> "$fixture/pol_ops"; return 0 ;;
        esac
      }
      _mesh_cleanup_owned_probe_policy
      grep -qxF -- '-4 rule del pref 196 iif lo to 192.168.14.10 ipproto tcp dport 80 lookup 197 protocol 198' "$fixture/pol_ops"
      grep -qxF -- '-4 route del 192.168.14.10 via 192.168.1.10 proto 198 table 197' "$fixture/pol_ops"
      if grep -qE 'route flush|^-4 rule del pref 196$' "$fixture/pol_ops"; then exit 1; fi
      # Cold-boot first-probe + foreign-rule (pref 500 proto 198 + marked pref 196 alone & alongside owned rule!) in a fresh network namespace
      if [ "$(id -u)" = "0" ] && command -v unshare >/dev/null 2>&1 && unshare -rn true 2>/dev/null; then
        unshare -rn sh -c '
          set -eu
          . "'"$fixture/fn_pol.sh"'"
          ip link set lo up
          # 1) Foreign rule at pref 500 referencing empty table 197 (even tagged proto 198!) MUST fail preflight & stay untouched!
          ip -4 rule add pref 500 from all lookup 197 protocol 198
          _rf=$(_mesh_show_probe_rules) && [ -n "$_rf" ]
          if _mesh_rules_all_owned_probe "$_rf"; then exit 1; fi
          _mesh_cleanup_owned_probe_policy
          _rf_after=$(_mesh_show_probe_rules) && [ -n "$_rf_after" ]
          ip -4 rule del pref 500 from all lookup 197 protocol 198
          # 2) Marked pref-196 rule ALONE & ALONGSIDE an owned probe rule MUST fail preflight and NEVER be deleted by cleanup!
          ip -4 rule add pref 196 from all to 192.168.99.99/32 fwmark 0x55 iif lo ipproto tcp dport 80 lookup 197 protocol 198
          _rm1=$(_mesh_show_probe_rules) && [ -n "$_rm1" ]
          if _mesh_rules_all_owned_probe "$_rm1"; then exit 1; fi
          _mesh_cleanup_owned_probe_policy
          _rm1_after=$(_mesh_show_probe_rules) && printf "%s\n" "$_rm1_after" | grep -q "fwmark 0x55"
          ip -4 rule add pref 196 iif lo to 192.168.99.99/32 ipproto tcp dport 80 lookup 197 protocol 198
          _rm2=$(_mesh_show_probe_rules)
          if _mesh_rules_all_owned_probe "$_rm2"; then exit 1; fi
          _mesh_cleanup_owned_probe_policy
          _rm2_after=$(_mesh_show_probe_rules) && printf "%s\n" "$_rm2_after" | grep -q "fwmark 0x55"
          ip -4 rule del pref 196 from all to 192.168.99.99/32 fwmark 0x55 iif lo ipproto tcp dport 80 lookup 197 protocol 198
          # 3) Now only the owned pref-196 probe rule remains -> cleanup deletes it cleanly to empty!
          _mesh_cleanup_owned_probe_policy
          _rm3=$(_mesh_show_probe_rules) && [ -z "$_rm3" ]
          # 4) Clean cold-boot (empty table 197, no foreign rules): preflight passes, installs probe, cleanup returns to empty!
          _r=$(_mesh_show_probe_rules) && [ -z "$_r" ] && _mesh_rules_all_owned_probe "$_r"
          _t=$(_mesh_show_table_197) && [ -z "$_t" ] && _mesh_routes_all_p198 "$_t"
          ip -4 route add 192.168.99.99/32 dev lo proto 198 table 197
          ip -4 rule add pref 196 iif lo to 192.168.99.99/32 ipproto tcp dport 80 lookup 197 protocol 198
          _r_live=$(_mesh_show_probe_rules) && [ -n "$_r_live" ] && _mesh_rules_all_owned_probe "$_r_live"
          _mesh_cleanup_owned_probe_policy
          _r2=$(_mesh_show_probe_rules) && [ -z "$_r2" ]
          _t2=$(_mesh_show_table_197) && [ -z "$_t2" ]
        '
      fi
    )
    # Verify cjson.null relay_ap on a detached peer triggers __DENY_RELAY__, while valid relay_ap=false (+ authenticated L3 management alias with real_ip) produces NO denial!
    if lua -e 'require("cjson.safe")' 2>/dev/null; then
      sed -n '/^_mesh_topo_kfp() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_guard.sh"
      sed -n '/^_mesh_get_scan_descendant_guard() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_guard.sh"
      sed -i "s|/tmp/master_topo_auth.json|$fixture/mta_c20.json|g" "$fixture/fn_guard.sh"
      . "$fixture/fn_guard.sh"
      CFG_KEY="ClusterKey#2026!"; CFG_SSID="DOANDUY_MESH"
      _k20=$(_mesh_topo_kfp)
      _mesh_mono_uptime_int() { echo "1000"; }
      get_upstream_gateway() { echo "192.168.1.1"; }
      get_node_ip() { echo "192.168.1.10"; }
      _mesh_get_live_direct_child_macs() { echo ""; return 0; }
      # Positive control: routed_incomplete=false + relay_ap=false + authenticated L3 management alias -> NO __DENY_RELAY__ (explicit fail on match so set -e cannot ignore!)
      printf '{"mono":995,"gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1797390000,"kfp":"%s","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","parent_ip":"192.168.1.1","mac":"AA:00:00:00:00:10","mesh_bssid":"BB:00:00:00:00:10","relay_ap":true},{"ip":"192.168.1.14","parent_ip":"192.168.1.1","mac":"AA:00:00:00:00:14","mesh_bssid":"","relay_ap":false},{"ip":"192.168.1.250","real_ip":"192.168.14.10","parent_ip":"192.168.1.10","mac":"AA:00:00:00:00:FA","mesh_bssid":"","tier_depth":2,"relay_ap":false}]}\n' "$_k20" > "$fixture/mta_c20.json"
      _g_ok=$(_mesh_get_scan_descendant_guard)
      if printf '%s\n' "$_g_ok" | grep -qx '__DENY_RELAY__'; then exit 1; fi
      # Negative test 1: routed_incomplete=true (failed/unattached routed child dropped from peers) -> MUST emit __DENY_RELAY__
      printf '{"mono":995,"gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1797390000,"kfp":"%s","routed_incomplete":true,"peers":[{"ip":"192.168.1.10","parent_ip":"192.168.1.1","mac":"AA:00:00:00:00:10","mesh_bssid":"BB:00:00:00:00:10","relay_ap":true}]}\n' "$_k20" > "$fixture/mta_c20.json"
      _g_inc=$(_mesh_get_scan_descendant_guard)
      printf '%s\n' "$_g_inc" | grep -qx '__DENY_RELAY__'
      # Negative test 2: detached peer with relay_ap:null (cjson.null) -> MUST emit __DENY_RELAY__
      printf '{"mono":995,"gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1797390000,"kfp":"%s","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","parent_ip":"192.168.1.1","mac":"AA:00:00:00:00:10","mesh_bssid":"BB:00:00:00:00:10","relay_ap":true},{"ip":"192.168.1.14","parent_ip":"192.168.1.1","mac":"AA:00:00:00:00:14","mesh_bssid":"","relay_ap":null}]}\n' "$_k20" > "$fixture/mta_c20.json"
      _g_out=$(_mesh_get_scan_descendant_guard)
      printf '%s\n' "$_g_out" | grep -qx '__DENY_RELAY__'
    fi
  fi
)
grep -q 'ddmesh-rel-v3' "$mod_dir/root/www/cgi-bin/mesh_probe"
grep -q 'relay_auth' "$mod_dir/root/www/cgi-bin/mesh_probe"
# Case 21 (r184): MTK mt_wifi Relay AP BSSID zero-MAC sysfs fallback, disabled-AP fail-closed, mesh_probe apcli* skip, and fw4 dd_dw_+ donor zone
grep -q 'add_list mesh_donor_zone.device=dd_dw_+' "$auto_mesh"
grep -q 'add_list mesh_donor_wan_zone.device=dd_dw_+' "$auto_mesh"
{ _ng_rc=0; grep -q 'set mesh_donor_wan_to_lan=forwarding' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1700)" >&2; exit 1; }; }
grep -q 'apcli\*) continue ;;' "$mod_dir/root/www/cgi-bin/mesh_probe"
(
  _mtk_d=$(mktemp -d)
  trap 'rm -rf "$_mtk_d"' EXIT
  mkdir -p "$_mtk_d/sys/rax0" "$_mtk_d/sys/rax2" "$_mtk_d/sys/apclix0"
  printf '0x1003\n' > "$_mtk_d/sys/rax0/flags"
  printf '0x1003\n' > "$_mtk_d/sys/rax2/flags"
  printf '0x1003\n' > "$_mtk_d/sys/apclix0/flags"
  printf '04:5F:A6:3B:64:80\n' > "$_mtk_d/sys/rax0/address"
  printf '06:5F:A6:3B:64:82\n' > "$_mtk_d/sys/rax2/address"
  printf '02:5F:A6:3B:64:99\n' > "$_mtk_d/sys/apclix0/address"
  sed -n '/^resolve_mesh_backhaul_ap_ifname() {$/,/^}/p' "$auto_mesh" | sed "s|/sys/class/net|$_mtk_d/sys|g" > "$_mtk_d/fn_mtk.sh"
  sed -n '/^get_local_mesh_ap_bssid() {$/,/^}/p' "$auto_mesh" | sed "s|/sys/class/net|$_mtk_d/sys|g" >> "$_mtk_d/fn_mtk.sh"
  . "$_mtk_d/fn_mtk.sh"
  CFG_SSID="DOANDUY_MESH"; LEGACY_MESH_SSID=""
  ubus() { echo '{}'; }
  iw() { return 1; }
  _mesh_radio_drv_type() { echo "mtwifi"; }
  _mesh_uci_get_committed() {
    case "$2" in
      mesh_backhaul_ap.device) echo "MT7981_1_2" ;;
      mesh_backhaul_ap.disabled) echo "${MOCK_BH_DIS:-0}" ;;
      mesh_backhaul_ap.ssid) echo "DOANDUY_MESH_R" ;;
      MT7981_1_2.phy) echo "rax0" ;;
      *) echo "" ;;
    esac
  }
  iwinfo() {
    case "$1" in
      rax0) printf 'rax0 ESSID: "TPT Lam 5G"\n Access Point: 04:5F:A6:3B:64:80\n Mode: Master\n' ;;
      rax2) printf 'rax2 ESSID: "DOANDUY_MESH_R"\n Access Point: 00:00:00:00:00:00\n Mode: Master\n' ;;
      apclix0) exit 1 ;;
    esac
  }
  # Must resolve exact rax2 (not rax0/rax1!) and fall back from 00:00:00:00:00:00 to UP Master sysfs unicast MAC 06:5F:A6:3B:64:82!
  [ "$(resolve_mesh_backhaul_ap_ifname)" = "rax2" ]
  [ "$(get_local_mesh_ap_bssid)" = "06:5F:A6:3B:64:82" ]
  # When mesh_backhaul_ap is disabled=1, resolve_mesh_backhaul_ap_ifname MUST fail closed!
  MOCK_BH_DIS=1
  ! resolve_mesh_backhaul_ap_ifname >/dev/null
  # Reject multicast MAC in sysfs fallback
  MOCK_BH_DIS=0
  printf '07:5F:A6:3B:64:82\n' > "$_mtk_d/sys/rax2/address"
  [ -z "$(get_local_mesh_ap_bssid)" ]
  # Verify multi-tier dd_bh_n* bridge ports enable brport/isolated=1 & hairpin_mode=0 (cuts multi-tier GRE-in-GRE broadcast reflection by ~64%)
  grep -q '_bn}/brport/isolated' "$auto_mesh"
  grep -q '_bn}/brport/hairpin_mode' "$auto_mesh"
  # Verify 24/7 SmartHome IGMP querier strictly on controller br-lan (0 on nodes/relays), two-way CS6 mesh_probe reply, default.rp_filter=2, and safe >1400 bridge MSS clamp
  grep -q 'bridge/multicast_querier' "$auto_mesh"
  grep -q '\[ "\$_mq_role" = "controller" \]' "$auto_mesh"
  grep -q 'net.ipv4.conf.default.rp_filter=2' "$auto_mesh"
  grep -q 'tcp sport 80 ip dscp set cs6' "$auto_mesh"
  grep -q 'ether type ip tcp flags syn / syn,rst tcp option maxseg size > 1360 tcp option maxseg size set 1360' "$auto_mesh"
  grep -q 'ether type ip6 tcp flags syn / syn,rst tcp option maxseg size > 1300 tcp option maxseg size set 1300' "$auto_mesh"
  { _ng_rc=0; grep -q 'vlan type ip tcp flags syn' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1755)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'vlan type ip6 tcp flags syn' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1756)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'ether type { ip, ip6 }' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1757)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'vlan type { ip, ip6 }' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1758)" >&2; exit 1; }; }
  grep -q 'logger -t doanduy_mesh "dd_mesh_l2_guard nft apply failed:' "$auto_mesh"
  (
    set -eu
    mkdir -p "$_mtk_d/l2sys/br-lan/brif"
    : > "$_mtk_d/l2sys/br-lan/brif/lan1"
    : > "$_mtk_d/l2sys/br-lan/brif/dd_l2_n10"
    printf '02:00:00:00:00:01\n' > "$_mtk_d/l2sys/br-lan/address"
    sed -n '/^_mesh_apply_l2_runtime_guards() {$/,/^_mesh_teardown_l2_tunnels() {$/p' "$auto_mesh" | sed "\$d; s|/sys/class/net|$_mtk_d/l2sys|g" > "$_mtk_d/fn_l2g.sh"
    . "$_mtk_d/fn_l2g.sh"
    _real_nft=$(command -v nft 2>/dev/null || true)
    _l2g_test_nft="$_mtk_d/dd_mesh_l2_guard_test.nft"
    _l2g_apply_cnt="$_mtk_d/dd_mesh_l2_apply_cnt"
    printf '0\n' > "$_l2g_apply_cnt"
    DOANDUY_MESH_TEST_SKIP_KERNEL=""
    MESH_SYS_NET="$_mtk_d/l2sys"
    FLAT_BH_PFX="172.31.253"
    _get_lan_l3_device() { echo "br-lan"; }
    sysctl() { return 0; }
    ip() { return 0; }
    logger() { return 0; }
    nft() {
      if [ "${1:-}" = "-f" ] && [ "${2:-}" = "-" ]; then
        _in=$(cat)
        case "$_in" in
          *"table bridge dd_mesh_l2_guard"*)
            printf '%s\n' "$_in" > "$_l2g_test_nft"
            printf '%s\n' "$(( $(cat "$_l2g_apply_cnt") + 1 ))" > "$_l2g_apply_cnt"
            ;;
        esac
        return 0
      fi
      if [ "${1:-}" = "list" ] && [ "${2:-}" = "table" ] && [ -s "$_l2g_test_nft" ]; then
        case "${3:-}:${4:-}" in
          bridge:dd_mesh_l2_guard)
            sed 's/meta //g; s/0x88a8/8021ad/g; s/0x8100/8021q/g; s/ether type 8021q vlan id/vlan id/g; s/@ll,240,24/@ll,128,24/g; s/@ll,272,24/@ll,160,24/g; s/@ll,256,24/@ll,144,24/g; s/@ll,336,24/@ll,224,24/g' "$_l2g_test_nft"
            return 0
            ;;
          inet:dd_mesh_l2_l3_guard|arp:dd_mesh_l2_arp_guard)
            sed 's/meta iifname/iifname/g; s/meta oifname/oifname/g' "$_l2g_test_nft"
            return 0
            ;;
        esac
      fi
      return 1
    }
    _mesh_apply_l2_runtime_guards "" ""
    [ "$(cat "$_l2g_apply_cnt")" = "1" ]
    # Second call with nftables 1.1.6 canonicalized output MUST be 100% idempotent (0 churn)
    _mesh_apply_l2_runtime_guards "" ""
    [ "$(cat "$_l2g_apply_cnt")" = "1" ]
    [ -s "$_l2g_test_nft" ]
    { _ng_rc=0; grep -q '%s' "$_l2g_test_nft" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1810)" >&2; exit 1; }; }
    { _ng_rc=0; grep -q 'ibrname' "$_l2g_test_nft" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1811)" >&2; exit 1; }; }
    grep -q '^delete table bridge dd_mesh_l2_guard$' "$_l2g_test_nft"
    grep -q '^delete table inet dd_mesh_l2_l3_guard$' "$_l2g_test_nft"
    grep -q '^delete table arp dd_mesh_l2_arp_guard$' "$_l2g_test_nft"
    grep -q 'set lan_ports' "$_l2g_test_nft"
    grep -q '"lan1"' "$_l2g_test_nft"
    { _ng_rc=0; grep -q '"dd_l2_n10"' "$_l2g_test_nft" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1817)" >&2; exit 1; }; }
    grep -q 'meta iifname @lan_ports ether type 0x0806 arp daddr ip { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta iifname @lan_ports vlan type ip @ll,240,24 { 0xac1ff9, 0xac1ffb, 0xac1ffd } drop' "$_l2g_test_nft"
    grep -q 'meta iifname @lan_ports vlan type arp @ll,336,24 { 0xac1ff9, 0xac1ffb, 0xac1ffd } drop' "$_l2g_test_nft"
    grep -q 'meta iifname "dd_l2_\*" ether type 0x0800 ip saddr { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta oifname "dd_l2_\*" ether type 0x0800 ip saddr { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta iifname "dd_l2_\*" ether type 0x0806 arp daddr ip { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta oifname "dd_l2_\*" ether type 0x0806 arp daddr ip { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'chain input' "$_l2g_test_nft"
    grep -q 'chain output' "$_l2g_test_nft"
    grep -q 'meta iifname "dd_l2_\*" ether type 8021q vlan id != 0 drop' "$_l2g_test_nft"
    grep -q 'meta oifname "dd_l2_\*" ether type 8021q vlan id != 0 drop' "$_l2g_test_nft"
    grep -q 'meta iifname "dd_l2_\*" ether type 0x88a8 drop' "$_l2g_test_nft"
    grep -q 'meta oifname "dd_l2_\*" ether type 0x88a8 drop' "$_l2g_test_nft"
    grep -q 'table inet dd_mesh_l2_l3_guard' "$_l2g_test_nft"
    grep -q 'meta iifname "br-lan" ip daddr { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta iifname "br-lan.\*" ip daddr { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta oifname "br-lan.\*" ip daddr { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'table arp dd_mesh_l2_arp_guard' "$_l2g_test_nft"
    grep -q 'meta iifname "br-lan.\*" arp daddr ip { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    grep -q 'meta oifname "br-lan.\*" arp daddr ip { 172.31.249.0/24, 172.31.251.0/24, 172.31.253.0/24 } drop' "$_l2g_test_nft"
    { _ng_rc=0; grep -q 'meta nfproto ipv6 drop' "$_l2g_test_nft" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:1838)" >&2; exit 1; }; }
    grep -q 'meta iifname "dd_l2_\*" ether saddr 02:00:00:00:00:01 drop' "$_l2g_test_nft"
    [ "$(grep -c 'maxseg size set' "$_l2g_test_nft")" -eq 8 ]
    # Verify Flat-L2 node mode (dd_l2_tun) blocks LAN->non-LAN IPv6 transit (seals donor ip6table=299 rule 20000) & stays idempotent
    _mesh_apply_l2_runtime_guards "dd_l2_tun" ""
    [ "$(cat "$_l2g_apply_cnt")" = "2" ]
    grep -q 'meta iifname "br-lan" meta oifname != "br-lan" meta oifname != "br-lan.\*" meta nfproto ipv6 drop' "$_l2g_test_nft"
    grep -q 'meta iifname "br-lan.\*" meta oifname != "br-lan" meta oifname != "br-lan.\*" meta nfproto ipv6 drop' "$_l2g_test_nft"
    _mesh_apply_l2_runtime_guards "dd_l2_tun" ""
    [ "$(cat "$_l2g_apply_cnt")" = "2" ]
    unset -f nft
    if [ -n "$_real_nft" ]; then
      if ! _nft_chk_err=$("$_real_nft" -c -f "$_l2g_test_nft" 2>&1); then
        case "$_nft_chk_err" in
          *"Operation not permitted"*|*"Permission denied"*) ;;
          *) printf 'nft -c failed: %s\n' "$_nft_chk_err" >&2; exit 1 ;;
        esac
      fi
    fi
  )
)

# Case 22 (r193): Q4 Primary Power-Loss Temporary Master Election + Q5 Original Primary Auto-Preemption & Blackhole Self-Demote
(
  set -eu
  f22="$fixture/fn_r193_tm.sh"
  sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh" > "$f22"
  sed -n '/^_mesh_should_use_flat_l2() {$/,/^}$/p' "$auto_mesh" >> "$f22"
  sed -n '/^_mesh_is_donor_enabled() {$/,/^}$/p' "$auto_mesh" >> "$f22"
  sed -n '/^_mesh_controller_has_donor_internet() {$/,/^}$/p' "$auto_mesh" >> "$f22"
  sed -n '/^enter_auto_idle() {$/,/^handle_pair_cmd() {$/p' "$auto_mesh" | sed '$d' >> "$f22"
  sed -i "s|/tmp/doanduy_mesh_tm_probe_ts|$fixture/c22_probe_ts|g; s|/tmp/doanduy_mesh_tm_noinet_ts|$fixture/c22_noinet_ts|g; s|/tmp/doanduy_mesh_nudge_ts|$fixture/c22_nudge_ts|g; s|/tmp/doanduy_mesh_failover_ts|$fixture/c22_fo_ts|g; s|/tmp/doanduy_mesh_donor_slot_active|$fixture/c22_slot|g" "$f22"
  . "$f22"

  MESH_UCI="doanduy_mesh"
  CACHE_FILE="$fixture/c22_status.json"
  IDLE_FLAG_FILE="$fixture/c22_idle"
  PAIR_UNTIL_FILE="$fixture/c22_pair"
  HAD_PEER_FILE="$fixture/c22_had"
  SCAN_MISS_FILE="$fixture/c22_miss"
  DIRECT_OK_STREAK_FILE="$fixture/c22_streak"
  NUDGE_DONE_FILE="$fixture/c22_nudge"
  LOST_TS_FILE="$fixture/c22_lost"
  CTRL_LOST_TS_FILE="$fixture/c22_clost"
  ACTION_EPOCH_FILE="$fixture/c22_ep"
  FLAT_L2_RESCUE_FLAG="$fixture/c22_rescue"
  TEMP_MASTER_FLAG="$fixture/c22_tm_flag"
  NODE_SVC_STATE_FILE="$fixture/c22_svc"
  NODE_PAUSED_FLAG="$fixture/c22_paused"
  NODE_SVC_MODE_FILE="$fixture/c22_svcmode"
  WIRED_WAN_MARKER="$fixture/c22_wwan"
  AP_ROAM_SNAP_FILE="$fixture/c22_apram"
  UNMESH_FW_RELOAD_PENDING="$fixture/c22_fw"
  MESH_SYS_NET="$fixture/c22_snet"
  mkdir -p "$MESH_SYS_NET"
  PAIR_WINDOW_SEC=600
  WIFI_HELPER=""
  echo "1" > "$ACTION_EPOCH_FILE"

  ctrl_cnt=0; node_cnt=0; stand_cnt=0; last_node_bssid=""
  apply_controller_role() { ctrl_cnt=$((ctrl_cnt + 1)); return 0; }
  apply_node_role() { node_cnt=$((node_cnt + 1)); last_node_bssid="$3"; return 0; }
  restore_default_standalone() { stand_cnt=$((stand_cnt + 1)); return 0; }
  _mesh_teardown_node_donor_uplink() { :; }
  _mesh_ensure_node_bh_net() { :; }
  _mesh_ensure_node_l2_tunnel() { :; }
  _mesh_get_underlay_gateway() { echo "172.31.253.1"; }
  _get_lan_l3_device() { echo "br-lan"; }
  _mesh_maybe_trigger_mwan_autocheck() { :; }
  sync_node_services() { :; }
  sync_mesh_join_ap() { :; }
  refresh_status_cache() { :; }
  flush_brlan_master_subnet() { :; }
  probe_wired_mesh_upstream() { return 1; }
  probe_tier2_gateway() { :; }
  _mesh_sta_is_associated() { return 1; }
  get_local_uplink_info() { echo "|"; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  get_mesh_sta_ifname() { echo "apclix0"; }
  start_pairing_window() { :; }
  log_mesh() { :; }
  is_epoch_current() { return 0; }
  is_r1_lan_tunnel_active() { return 1; }
  has_local_modem_hw() { return 0; }
  _mesh_local_modem_all_no_sim() { return 1; }
  _mesh_controller_has_donor_internet() { return 1; }
  check_direct_internet() { return "${MOCK_INET:-0}"; }
  get_active_role() { echo "${MOCK_ROLE:-node}"; }
  mono_now() { echo "${MOCK_NOW:-1000}"; }
  get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE="node"; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="k"; CFG_RELAY_AP=0; CFG_PREFER_RELAY=0; CFG_WIFI_SYNC_MODE="custom"; }
  ping() { return 1; }
  ifup() { :; }
  arping() { return 1; }
  ubus() { echo '{"l3_device":"apclix0","up":true,"ipv4-address":[{"address":"192.168.1.14"}]}'; }
  jsonfilter() {
    case "$*" in
      *"l3_device"*) echo "apclix0" ;;
      *"ipv4"*) echo "192.168.1.14" ;;
      *"@.up"*) echo "true" ;;
      *) echo "0" ;;
    esac
  }
  uci() {
    case "$*" in
      *"lan.ipaddr"*) echo "192.168.1.14" ;;
      *) echo "" ;;
    esac
  }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "doanduy_mesh mesh.pairing_history") echo "paired" ;;
      "doanduy_mesh mesh.orig_master_bssid"|"doanduy_mesh mesh.last_master_bssid") echo "DE:D8:7C:54:8C:D8" ;;
      "doanduy_mesh mesh.temp_master_wait") echo "${MOCK_TM_WAIT:-120}" ;;
      "doanduy_mesh mesh.temp_master_failover") echo "1" ;;
      *) echo "" ;;
    esac
  }

  # 22a: Donor Node (.14, mode=node + donor_uplink=1) loses Primary for 130s (>=120s), no Tier-1 on air -> promotes to Temporary Master!
  scan_for_master_mesh() { return 1; }
  echo "870" > "$LOST_TS_FILE"
  rm -f "$TEMP_MASTER_FLAG" "$fixture/c22_probe_ts" "$fixture/c22_noinet_ts"
  MOCK_ROLE=node MOCK_INET=0 MOCK_NOW=1000 MOCK_TM_WAIT=120 reconcile_once
  [ "$ctrl_cnt" = "1" ]
  [ -f "$TEMP_MASTER_FLAG" ]
  grep -q '^DE:D8:7C:54:8C:D8|1000$' "$TEMP_MASTER_FLAG"

  # 22b: Runner-up Donor Node (.11) reaches election wait while Winner #1 (.14) is ALREADY on air -> MUST NOT promote (0 split-brain), joins Winner #1!
  ctrl_cnt=0; node_cnt=0; last_node_bssid=""
  rm -f "$TEMP_MASTER_FLAG"
  echo "800" > "$LOST_TS_FILE"
  scan_for_master_mesh() { FOUND_MESH_SSID="DOANDUY_MESH"; FOUND_MESH_CHAN="36"; FOUND_MESH_BSSID="AA:BB:CC:DD:EE:14"; FOUND_MESH_RADIO="radio1"; FOUND_MESH_TIER="1"; return 0; }
  MOCK_ROLE=node MOCK_INET=0 MOCK_NOW=1000 MOCK_TM_WAIT=180 reconcile_once
  [ "$ctrl_cnt" = "0" ]
  [ "$node_cnt" = "1" ]
  [ "$last_node_bssid" = "AA:BB:CC:DD:EE:14" ]
  [ ! -f "$TEMP_MASTER_FLAG" ]

  # 22c: Temporary Master (.14, _has_usable_hw=1) detects Original Primary returning (even with shifted last-octet BSSID DE:D8:7C:54:8C:D9!) -> IMMEDIATELY steps down & rejoins Original Primary!
  ctrl_cnt=0; node_cnt=0; last_node_bssid=""
  printf 'DE:D8:7C:54:8C:D8|1000\n' > "$TEMP_MASTER_FLAG"
  rm -f "$fixture/c22_probe_ts"
  scan_for_master_mesh() { FOUND_MESH_SSID="DOANDUY_MESH"; FOUND_MESH_CHAN="36"; FOUND_MESH_BSSID="DE:D8:7C:54:8C:D9"; FOUND_MESH_RADIO="radio1"; FOUND_MESH_TIER="1"; return 0; }
  MOCK_ROLE=controller MOCK_INET=0 MOCK_NOW=1030 reconcile_once
  [ "$node_cnt" = "1" ]
  [ "$last_node_bssid" = "DE:D8:7C:54:8C:D9" ]
  [ ! -f "$TEMP_MASTER_FLAG" ]

  # 22d: Blackhole Guard — Temporary Master loses direct & donor Internet for >=45s -> self-demotes!
  stand_cnt=0
  printf 'DE:D8:7C:54:8C:D8|1000\n' > "$TEMP_MASTER_FLAG"
  echo "1010" > "$fixture/c22_noinet_ts"
  scan_for_master_mesh() { return 1; }
  MOCK_ROLE=controller MOCK_INET=1 MOCK_NOW=1060 reconcile_once
  [ "$stand_cnt" = "1" ]
  [ ! -f "$TEMP_MASTER_FLAG" ]

  # 22e: Node WITHOUT Internet (.10/.12/.13) losing Primary -> NEVER promotes to fake Master!
  ctrl_cnt=0
  rm -f "$TEMP_MASTER_FLAG"
  echo "800" > "$LOST_TS_FILE"
  scan_for_master_mesh() { return 1; }
  MOCK_ROLE=node MOCK_INET=1 MOCK_NOW=1000 MOCK_TM_WAIT=120 reconcile_once
  [ "$ctrl_cnt" = "0" ]
  [ ! -f "$TEMP_MASTER_FLAG" ]
)

# Case 23: Kernel/L2/IPv6/STP/Donor-MTU/Init/RPCD/UI Hygiene Regressions
(
  set -eu
  uci_def="$mod_dir/root/etc/uci-defaults/99-luci-app-doanduy-modem"
  mesh_init="$init_sh"

  # 23a: 99-luci-app-doanduy-modem skips ula_prefix on l2_node, includes iosm driver, and uses dd_at_lock_file_for_port for legacy at_mux
  grep -q '!= "l2_node"' "$uci_def"
  grep -q 'rmnet_nss|iosm)' "$uci_def"
  grep -q 'dd_at_lock_file_for_port' "$uci_def"

  # 23b: STP forward_delay uses legal kernel 200 (2s) with zero 100/400 writes and persists forward_delay=2
  { _ng_rc=0; grep -q 'echo 100 > /sys/class/net/br-lan/bridge/forward_delay' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2017)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'echo 400 > ' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2018)" >&2; exit 1; }; }
  grep -q 'echo 200 > /sys/class/net/br-lan/bridge/forward_delay' "$auto_mesh"
  grep -q 'forward_delay=2' "$auto_mesh"

  # 23c: Donor GRE tunnel MTU calculation min(underlay_mtu - 28, donor_wan_mtu) default 1420
  sed -n '/^_mesh_calc_donor_tun_mtu() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_dmtu.sh"
  . "$fixture/fn_dmtu.sh"
  MESH_SYS_NET="$fixture/dmtu_snet"
  mkdir -p "$MESH_SYS_NET/apclix0" "$MESH_SYS_NET/wwan0" "$MESH_SYS_NET/wg0"
  echo 1500 > "$MESH_SYS_NET/apclix0/mtu"
  echo 1500 > "$MESH_SYS_NET/wwan0/mtu"
  echo 1380 > "$MESH_SYS_NET/wg0/mtu"
  [ "$(_mesh_calc_donor_tun_mtu apclix0 wwan0)" = "1420" ]
  [ "$(_mesh_calc_donor_tun_mtu apclix0 wg0)" = "1380" ]
  echo 1420 > "$MESH_SYS_NET/apclix0/mtu"
  [ "$(_mesh_calc_donor_tun_mtu apclix0 wwan0)" = "1392" ]

  # 23d: l2_node IPv6 isolation, relay_ap=0 mesh_bh teardown, WAN-Web symlink removal, init/rpcd/tab_mesh hygiene, and zero 1-arg doanduy_uci_tx_commit
  grep -q 'delete globals.ula_prefix' "$auto_mesh"
  grep -q 'set lan.delegate=0' "$auto_mesh"
  grep -q 'set lan.ip6class=none' "$auto_mesh"
  grep -q 'net.ipv6.conf.br-lan.accept_ra=0' "$auto_mesh"
  grep -q 'set %s.ip6table=299' "$auto_mesh"
  grep -q 'Allow-DoanDuy-WAN-Web' "$auto_mesh"
  grep -q 'ZX7981PD' "$auto_mesh"
  grep -q 'AX6600' "$auto_mesh"
  grep -q 'delete mesh_sta.bssid' "$auto_mesh"
  { _ng_rc=0; grep -q 'doanduy_uci_tx_commit "\$MESH_UCI"' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2045)" >&2; exit 1; }; }
  grep -q 'service_stopped()' "$mesh_init"
  { _ng_rc=0; grep -q 'pgrep -f "/usr/bin/auto_mesh daemon"' "$mesh_init" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2047)" >&2; exit 1; }; }
  grep -q '/var/run/doanduy_locate_led.lock' "$mesh_rpcd"
  grep -q "while IFS='|' read -r _ld _ot" "$mesh_rpcd"
  grep -q 'var nextVitals = {};' "$mesh_js"

  # 23e: Separate EXIT vs INT/TERM traps, double-forked FD-closed arping, IPv6 SADR route selector extraction, _mesh_is_wan_web_exposed & sync_node_services l2_node IPv6 flush
  grep -q "trap 'exit 130' INT" "$auto_mesh"
  grep -q "trap 'exit 143' TERM" "$auto_mesh"
  { _ng_rc=0; grep -q 'EXIT INT TERM' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2055)" >&2; exit 1; }; }
  grep -q 'command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-' "$auto_mesh"
  sed -n '/^_mesh_is_wan_web_exposed() {$/,/^}$/p' "$auto_mesh" > "$fixture/fn_ip6sadr.sh"
  sed -n '/^_mesh_extract_nonll_ip6_route_specs() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_ip6sadr.sh"
  sed -n '/^_mesh_canon_v6_64() {$/,/^_mesh_teardown_node_donor_uplink() {$/p' "$auto_mesh" | sed '$d' >> "$fixture/fn_ip6sadr.sh"
  sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$auto_mesh" >> "$fixture/fn_ip6sadr.sh"
  sed -n '/^sync_node_services() {$/,/^set_bridge_stp_prio() {$/p' "$auto_mesh" | sed "\$d; s|/etc/init.d|$fixture/c23_initd|g; s|/etc/config/adshield_status|$fixture/c23_ad_st|g; s|/proc/sys|$fixture/c23_procsys|g; s|/tmp/resolv.conf|$fixture/c23_resolv.conf|g; s|/tmp/.resolv.conf.mesh|$fixture/c23_resolv.tmp|g; s|/var/run/doanduy_mwan|$fixture/c23_mwan_run|g" >> "$fixture/fn_ip6sadr.sh"
  . "$fixture/fn_ip6sadr.sh"
  [ "$(printf 'default from 2401:d800:933:a9e3::/64 via fe80::1 dev eth2 proto static metric 512 pref medium\n' | _mesh_extract_nonll_ip6_route_specs 1)" = "default from 2401:d800:933:a9e3::/64 via fe80::1 dev eth2 metric 512" ]
  [ -z "$(printf 'fe80::/64 dev br-lan proto kernel metric 256\nanycast fe80:: dev br-lan proto kernel metric 0\nmulticast ff00::/8 dev br-lan metric 256\nff00::/8 dev br-lan metric 256\n' | _mesh_extract_nonll_ip6_route_specs 0)" ]
  [ "$(printf 'unreachable fd8a:1234:5678::/48 dev br-lan proto static metric 2147483647\n' | _mesh_extract_nonll_ip6_route_specs 0)" = "unreachable fd8a:1234:5678::/48 metric 2147483647" ]
  MOCK_WAN_WEB_EN="1"
  uci() {
    case "$*" in
      "show firewall") printf "firewall.wan_web=rule\nfirewall.wan_web.name='Allow-DoanDuy-WAN-Web'\n" ;;
      "-q get firewall.wan_web.enabled") echo "$MOCK_WAN_WEB_EN" ;;
      "-q get firewall.wan_web.target") echo "ACCEPT" ;;
      *) echo "" ;;
    esac
  }
  _mesh_is_wan_web_exposed
  MOCK_WAN_WEB_EN="0"
  ! _mesh_is_wan_web_exposed
  mkdir -p "$fixture/c23_initd" "$fixture/c23_procsys/net/ipv6/conf/br-lan" "$fixture/c23_mwan_run"
  printf '1\n' > "$fixture/c23_procsys/net/ipv6/conf/br-lan/accept_ra"
  printf '1\n' > "$fixture/c23_procsys/net/ipv6/conf/br-lan/autoconf"
  NODE_SVC_MODE_FILE="$fixture/c23_svc_mode"
  NODE_SVC_STATE_FILE="$fixture/c23_svc_state"
  NODE_PAUSED_FLAG="$fixture/c23_paused"
  NODE_SVC_L3_PENDING="$fixture/c23_l3_pend"
  DOANDUY_MESH_TEST_SKIP_KERNEL=""
  : > "$fixture/c23_net_ops"
  : > "$fixture/c23_ip6_del"
  pidof() { return 1; }
  nft() { return 0; }
  sysctl() { echo "$*" >> "$fixture/c23_net_ops"; return 0; }
  ubus() { return 0; }
  with_dnsmasq_lock() { "$@"; }
  _mesh_resolve_adshield_confdirs() { echo ""; }
  _mesh_write_public_tmp_safe() { printf '%s\n' "$1" > "$NODE_SVC_MODE_FILE"; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "network globals.ula_prefix") echo "fd12:3456:789a::/48" ;;
      "network lan.ip6assign") echo "60" ;;
      "network lan.delegate") echo "1" ;;
      "network lan.ip6class") echo "" ;;
      *) echo "" ;;
    esac
  }
  _mesh_uci_apply_isolated() { cat "$2" >> "$fixture/c23_net_ops"; return 0; }
  ip() {
    case "$*" in
      "-6 route show dev br-lan")
        printf 'fe80::/64 proto kernel metric 256\n'
        printf '2401:d800:933:a9e3::/64 from :: proto kernel metric 256\n'
        ;;
      "-6 route show table main dev lo proto static metric 2147483647")
        printf 'unreachable 2401:d800:b45:233::/64 dev lo proto static metric 2147483647 pref medium\n'
        ;;
      "-6 rule show")
        printf '20000:\tfrom all to 2401:d800:b45:233:200:11ff:fe12:1314/64 lookup 299\n'
        ;;
      "-6 route del "*|"-6 route replace "*)
        echo "$*" >> "$fixture/c23_ip6_del"
        ;;
    esac
    return 0
  }
  MESH_DONOR_V6_STATE_FILE="$fixture/c23_donor_v6_saved"
  sync_node_services l2_node
  grep -q 'delete globals.ula_prefix' "$fixture/c23_net_ops"
  grep -q 'set lan.delegate=0' "$fixture/c23_net_ops"
  grep -q 'set lan.ip6class=none' "$fixture/c23_net_ops"
  grep -q 'net.ipv6.conf.br-lan.accept_ra=0' "$fixture/c23_net_ops"
  grep -q '^-6 route del 2401:d800:933:a9e3::/64 from :: metric 256 dev br-lan$' "$fixture/c23_ip6_del"
  grep -q '^-6 route del unreachable 2401:d800:b45:233::/64 dev lo metric 2147483647 table main$' "$fixture/c23_ip6_del"
  grep -q '^-6 route replace unreachable 2401:d800:b45:233::/64 dev lo metric 2147483647 table 299$' "$fixture/c23_ip6_del"
)

# Case 24: Track M1 r215 Regressions (Temp Master IPv6 LAN->WAN, Weak-Signal Tier-1 & Target BSSID, Multi-Hop orig_master_bssid & Root Reclaim Hysteresis, CGI fe80::%wan Guard, Canonical Hex & RPCD)
(
  set -eu
  c24_dir="$fixture/c24"
  mkdir -p "$c24_dir/l2sys/br-lan/brif" "$c24_dir/sys_net/br-lan" "$c24_dir/sys_net/eth1" "$c24_dir/etc_cfg"
  : > "$c24_dir/l2sys/br-lan/brif/lan1"
  printf '02:00:00:00:00:01\n' > "$c24_dir/l2sys/br-lan/address"
  printf '2\n' > "$c24_dir/sys_net/br-lan/ifindex"
  printf '3\n' > "$c24_dir/sys_net/eth1/ifindex"

  # 24a: Temporary Master (UCI mesh.mode='node' + TEMP_MASTER_FLAG / controller role) NEVER drops IPv6 LAN->WAN, _bh_hex uses canonical 0xa1ffd for <16 octets, and dd_mesh_mss scopes strictly to Mesh/Tunnel interfaces
  grep -q 'iifname { "dd_l2_\*", "br-mesh\*", "br-r1back\*", "apcli\*", "sta\*", "mesh\*" } tcp flags syn / syn,rst tcp option maxseg size > 1412 tcp option maxseg size set 1412' "$auto_mesh"
  grep -q 'oifname { "dd_l2_\*", "br-mesh\*", "br-r1back\*", "apcli\*", "sta\*", "mesh\*" } tcp flags syn / syn,rst tcp option maxseg size > 1412 tcp option maxseg size set 1412' "$auto_mesh"
  sed -n '/^_mesh_apply_l2_runtime_guards() {$/,/^_mesh_apply_tun_rps() {$/p' "$auto_mesh" | sed "\$d; s|/sys/class/net|$c24_dir/l2sys|g" > "$c24_dir/fn_l2g.sh"
  . "$c24_dir/fn_l2g.sh"
  DOANDUY_MESH_TEST_SKIP_KERNEL=""
  MESH_SYS_NET="$c24_dir/l2sys"
  FLAT_BH_PFX="10.31.253"
  TEMP_MASTER_FLAG="$c24_dir/tm_flag"
  NODE_SVC_MODE_FILE="$c24_dir/svc_mode"
  printf 'DE:D8:7C:54:8C:D8|1000\n' > "$TEMP_MASTER_FLAG"
  _get_lan_l3_device() { echo "br-lan"; }
  get_active_role() { echo "controller"; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "doanduy_mesh mesh.mode") echo "node" ;;
      "doanduy_mesh mesh.temp_master_active") echo "1" ;;
      *) echo "" ;;
    esac
  }
  sysctl() { return 0; }
  ip() { return 0; }
  logger() { return 0; }
  c24_nft="$c24_dir/out.nft"
  c24_cnt_f="$c24_dir/apply_cnt"
  printf '0\n' > "$c24_cnt_f"
  c24_del_l3g=0
  nft() {
    if [ "${1:-}" = "delete" ] && [ "${2:-}" = "table" ] && [ "${3:-}" = "inet" ] && [ "${4:-}" = "dd_mesh_l2_l3_guard" ]; then
      c24_del_l3g=$((c24_del_l3g + 1))
      return 0
    fi
    if [ "${1:-}" = "-f" ] && [ "${2:-}" = "-" ]; then
      _in=$(cat)
      case "$_in" in
        *"table bridge dd_mesh_l2_guard"*)
          printf '%s\n' "$_in" > "$c24_nft"
          printf '%s\n' "$(( $(cat "$c24_cnt_f") + 1 ))" > "$c24_cnt_f"
          ;;
      esac
      return 0
    fi
    if [ "${1:-}" = "list" ] && [ "${2:-}" = "table" ] && [ -s "$c24_nft" ]; then
      case "${3:-}:${4:-}" in
        bridge:dd_mesh_l2_guard)
          sed 's/meta //g; s/0x88a8/8021ad/g; s/0x8100/8021q/g; s/ether type 8021q vlan id/vlan id/g; s/@ll,240,24/@ll,128,24/g; s/@ll,272,24/@ll,160,24/g; s/@ll,256,24/@ll,144,24/g; s/@ll,336,24/@ll,224,24/g' "$c24_nft"
          return 0
          ;;
        inet:dd_mesh_l2_l3_guard|arp:dd_mesh_l2_arp_guard)
          sed 's/meta iifname/iifname/g; s/meta oifname/oifname/g' "$c24_nft"
          return 0
          ;;
      esac
    fi
    return 1
  }
  _mesh_apply_l2_runtime_guards "dd_l2_n14" "br-meshbh"
  [ "$(cat "$c24_cnt_f")" = "1" ]
  { _ng_rc=0; grep -q 'meta nfproto ipv6 drop' "$c24_nft" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2202)" >&2; exit 1; }; }
  grep -q '0xa1ffd } drop' "$c24_nft"
  # Canonical 0xa1ffd (no leading 0x0a) MUST be idempotent on second call
  _mesh_apply_l2_runtime_guards "dd_l2_n14" "br-meshbh"
  [ "$(cat "$c24_cnt_f")" = "1" ]
  # Tearing down dd_l2_tun on promotion MUST delete inet dd_mesh_l2_l3_guard
  _mesh_teardown_l2_tunnels "dd_l2_tun"
  [ "$c24_del_l3g" -eq 1 ]

  # 24b: parse_iw_scan_mesh classifies DOANDUY_MESH at <= -79 dBm as Tier 1 (anti-split-brain) and MESH_SCAN_TARGET_BSSID defeats louder Relay masking
  sed -n '/^parse_iw_scan_mesh() {$/,/^}$/p' "$auto_mesh" > "$c24_dir/fn_scan.sh"
  . "$c24_dir/fn_scan.sh"
  CFG_SSID="DOANDUY_MESH"
  LEGACY_MESH_SSID=""
  CFG_PREFER_RELAY="0"
  ONBOARD_BSSID_FILE="$c24_dir/no_ob"
  _weak_t1=$(printf 'BSS de:d8:7c:54:8c:d9(on phy1-sta0)\n\tprimary channel: 36\n\tsignal: -82.00 dBm\n\tSSID: DOANDUY_MESH\n' | parse_iw_scan_mesh "DOANDUY_MESH_R" ",00:11:22:33:44:55,")
  printf '%s' "$_weak_t1" | grep -q '^DOANDUY_MESH|36|DE:D8:7C:54:8C:D9|-82|1|'
  # With loud Relay (-42 dBm) + weak Original Master (-82 dBm): normal roaming chooses Relay (tier=2), while MESH_SCAN_TARGET_BSSID chooses Original Master (tier=1)!
  _mixed_bss='BSS aa:bb:cc:dd:ee:10(on phy1-sta0)
	primary channel: 36
	signal: -42.00 dBm
	SSID: DOANDUY_MESH_R
BSS de:d8:7c:54:8c:d9(on phy1-sta0)
	primary channel: 36
	signal: -82.00 dBm
	SSID: DOANDUY_MESH'
  _roam_pick=$(printf '%s\n' "$_mixed_bss" | parse_iw_scan_mesh "DOANDUY_MESH_R" ",00:11:22:33:44:55,")
  printf '%s' "$_roam_pick" | grep -q '^DOANDUY_MESH_R|36|AA:BB:CC:DD:EE:10|-42|2|'
  _tm_pick=$(printf '%s\n' "$_mixed_bss" | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="DE:D8:7C:54:8C:D8" parse_iw_scan_mesh "DOANDUY_MESH_R" ",00:11:22:33:44:55,")
  printf '%s' "$_tm_pick" | grep -q '^DOANDUY_MESH|36|DE:D8:7C:54:8C:D9|-82|1|'

  # 24c: mesh_probe emits temp_master & root_bssid; multi-hop Relay/TempMaster never contaminates orig_master_bssid; former Root Master reclaims controller ONLY after >=3 ticks & >=15s WAN stability
  probe_cgi="$mod_dir/root/www/cgi-bin/mesh_probe"
  cgi_guard="$mod_dir/root/usr/lib/doanduy_cgi_guard.sh"
  sh -n "$probe_cgi"
  sh -n "$cgi_guard"
  grep -q '"temp_master"' "$probe_cgi"
  grep -q '"root_bssid"' "$probe_cgi"

  {
    sed -n '/^_mesh_is_l2_mode_active() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_should_use_flat_l2() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_is_donor_enabled() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_controller_has_donor_internet() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^_mesh_bssid_matches_orig() {$/,/^}$/p' "$auto_mesh"
    sed -n '/^reconcile_once() {$/,/^handle_pair_cmd() {$/p' "$auto_mesh" | sed '$d'
  } > "$c24_dir/fn_rec24.sh"
  . "$c24_dir/fn_rec24.sh"
  MESH_UCI="doanduy_mesh"
  ACTION_EPOCH_FILE="$c24_dir/ep"; echo 1 > "$ACTION_EPOCH_FILE"
  PAIR_UNTIL_FILE="$c24_dir/pair"; HAD_PEER_FILE="$c24_dir/had"; SCAN_MISS_FILE="$c24_dir/miss"
  DIRECT_OK_STREAK_FILE="$c24_dir/streak"; NUDGE_DONE_FILE="$c24_dir/nudge"; LOST_TS_FILE="$c24_dir/lost"
  CTRL_LOST_TS_FILE="$c24_dir/clost"; IDLE_FLAG_FILE="$c24_dir/idle"; CACHE_FILE="$c24_dir/cache.json"
  NODE_SVC_STATE_FILE="$c24_dir/svc"; NODE_PAUSED_FLAG="$c24_dir/paused"; NODE_SVC_MODE_FILE="$c24_dir/svcm"
  WIRED_WAN_MARKER="$c24_dir/wired"; AP_ROAM_SNAP_FILE="$c24_dir/roam"; UNMESH_FW_RELOAD_PENDING="$c24_dir/fwp"
  TEMP_MASTER_FLAG="$c24_dir/no_tm"; FLAT_L2_RESCUE_FLAG="$c24_dir/no_rescue"; WIFI_HELPER=""
  is_epoch_current() { return 0; }
  is_r1_lan_tunnel_active() { return 1; }
  has_local_modem_hw() { return 1; }
  _mesh_is_l2_mode_active() { return 0; }
  _mesh_ensure_node_bh_net() { :; }
  _mesh_ensure_node_l2_tunnel() { :; }
  _mesh_get_underlay_gateway() { echo "172.31.253.1"; }
  _get_lan_l3_device() { echo "br-lan"; }
  get_upstream_gateway() { echo "192.168.1.1"; }
  get_mesh_sta_ifname() { echo "phy1-sta0"; }
  ubus() { echo '{"l3_device":"phy1-sta0","up":true,"ipv4-address":[{"address":"172.31.253.12"}]}'; }
  ping() { return 0; }
  sync_node_services() { :; }
  probe_wired_mesh_upstream() { return 1; }
  verify_unique_node_ip() { :; }
  optimize_hw_offload() { :; }
  configure_roaming_on_user_aps() { echo 0; }
  optimize_2g_channel() { echo 0; }
  ensure_node_system_hygiene() { :; }
  ensure_node_relay_ap() { :; }
  maximize_all_5g_radios() { echo 0; }
  disable_mesh_sta_powersave() { :; }
  stop_mesh_udp_relay() { :; }
  _mesh_wops_begin() { echo "$c24_dir/wops"; : > "$c24_dir/wops"; }
  _mesh_wops_commit() { rm -f "${1:-}"; return 1; }
  refresh_status_cache() { :; }
  sync_mesh_join_ap() { :; }
  _mesh_maybe_trigger_mwan_autocheck() { :; }
  start_pairing_window() { :; }
  get_pairing_remaining() { echo 300; }
  count_live_backhaul_stas() { echo 0; }
  log_mesh() { :; }
  get_local_uplink_info() { echo "AA:BB:CC:DD:EE:10|-55"; }
  : > "$c24_dir/uci_ops"
  _mesh_uci_apply_isolated() { [ -r "${2:-}" ] && cat "$2" >> "$c24_dir/uci_ops"; return 0; }
  fetch_http_fast() { echo "${MOCK_PROBE_JSON:-}"; }
  jsonfilter() {
    _jf_in=""
    if [ "${1:-}" = "-i" ]; then
      _jf_in=$(cat "$2" 2>/dev/null || true); shift 2
    else
      _jf_in=$(cat)
    fi
    case "$*" in
      *"l3_device"*) echo "phy1-sta0" ;;
      *"@.temp_master"*) printf '%s' "$_jf_in" | sed -n 's/.*"temp_master":\([a-z]*\).*/\1/p' ;;
      *"@.root_bssid"*) printf '%s' "$_jf_in" | sed -n 's/.*"root_bssid":"\([^"]*\)".*/\1/p' ;;
      *"@.role"*) printf '%s' "$_jf_in" | sed -n 's/.*"role":"\([^"]*\)".*/\1/p' ;;
      *) echo "0" ;;
    esac
  }
  get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE="auto"; CFG_DONOR_UPLINK="auto"; CFG_SSID="DOANDUY_MESH"; CFG_KEY="k"; CFG_RELAY_AP=0; CFG_PREFER_RELAY=0; }
  get_active_role() { echo "node"; }
  check_direct_internet() { return 1; }
  mono_now() { echo "${MOCK_NOW:-1000}"; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "wireless mesh_sta.ssid") echo "DOANDUY_MESH_R" ;;
      "doanduy_mesh mesh.pairing_history") echo "paired" ;;
      "doanduy_mesh mesh.last_master_bssid") echo "" ;;
      "doanduy_mesh mesh.orig_master_bssid") echo "" ;;
      *) echo "" ;;
    esac
  }
  # Multi-hop Relay without root_bssid MUST NOT poison orig_master_bssid with Relay's AA:BB:CC:DD:EE:10
  MOCK_PROBE_JSON='{"role":"node","temp_master":false,"root_bssid":""}' reconcile_once
  grep -q 'set mesh.last_master_bssid=AA:BB:CC:DD:EE:10' "$c24_dir/uci_ops"
  { _ng_rc=0; grep -q 'orig_master_bssid' "$c24_dir/uci_ops" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2326)" >&2; exit 1; }; }
  # Multi-hop Relay reporting valid root_bssid=DE:D8:7C:54:8C:D8 propagates true Root Master BSSID!
  : > "$c24_dir/uci_ops"
  MOCK_PROBE_JSON='{"role":"node","temp_master":false,"root_bssid":"DE:D8:7C:54:8C:D8"}' reconcile_once
  grep -q '^set mesh.orig_master_bssid=DE:D8:7C:54:8C:D8$' "$c24_dir/uci_ops"

  # Former Root Master (was_root_master=1) temporarily in role=node reclaims controller ONLY after >=3 ticks & >=15s direct WAN Internet
  c24_ctrl=0
  apply_controller_role() { c24_ctrl=$((c24_ctrl + 1)); }
  check_direct_internet() { return 0; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "doanduy_mesh mesh.was_root_master") echo "1" ;;
      "doanduy_mesh mesh.pairing_history") echo "paired" ;;
      *) echo "" ;;
    esac
  }
  rm -f "$DIRECT_OK_STREAK_FILE" "${DIRECT_OK_STREAK_FILE}.ts"
  MOCK_NOW=1000 reconcile_once
  [ "$c24_ctrl" -eq 0 ]
  MOCK_NOW=1008 reconcile_once
  [ "$c24_ctrl" -eq 0 ]
  # Streak=3 but elapsed=12s (<15s) -> still holds!
  MOCK_NOW=1012 reconcile_once
  [ "$c24_ctrl" -eq 0 ]
  # Streak=4 and elapsed=16s (>=15s) -> reclaims controller!
  MOCK_NOW=1016 reconcile_once
  [ "$c24_ctrl" -eq 1 ]

  # 24d: doanduy_cgi_guard.sh blocks fe80::%wan, fe80::%eth1, and zoneless fe80:: on WAN while allowing verified LAN fe80::
  (
    set -eu
    . "$cgi_guard"
    DOANDUY_SYS_CLASS_NET="$c24_dir/sys_net"
    DOANDUY_UCI_CFG_DIR="$c24_dir/etc_cfg"
    DOANDUY_CGI_DISABLE_UBUS=1
    printf "config interface 'lan'\n\toption device 'br-lan'\nconfig interface 'wan'\n\toption device 'eth1'\n" > "$c24_dir/etc_cfg/network"
    REMOTE_ADDR="fe80::1%br-lan" doanduy_cgi_check_lan_peer 0
    REMOTE_ADDR="fe80::1%2" doanduy_cgi_check_lan_peer 0
    ! REMOTE_ADDR="fe80::1%wan" doanduy_cgi_check_lan_peer 0
    ! REMOTE_ADDR="fe80::1%eth1" doanduy_cgi_check_lan_peer 0
    ! REMOTE_ADDR="fe80::1%3" doanduy_cgi_check_lan_peer 0
    ip() {
      case "$*" in
        "-6 neigh show to fe80::aa"*) echo "fe80::aa dev br-lan lladdr 00:11:22:33:44:55 REACHABLE" ;;
        "-6 neigh show to fe80::bb"*) echo "fe80::bb dev eth1 lladdr aa:bb:cc:dd:ee:ff STALE" ;;
        "-6 neigh show to fe80::cc"*) printf 'fe80::cc dev br-lan lladdr 00:11:22:33:44:55 STALE\nfe80::cc dev eth1 lladdr aa:bb:cc:dd:ee:ff REACHABLE\n' ;;
        *) echo "" ;;
      esac
    }
    REMOTE_ADDR="fe80::aa" doanduy_cgi_check_lan_peer 0
    ! REMOTE_ADDR="fe80::bb" doanduy_cgi_check_lan_peer 0
    ! REMOTE_ADDR="fe80::cc" doanduy_cgi_check_lan_peer 0
    ! REMOTE_ADDR="fe80::dd" doanduy_cgi_check_lan_peer 0
  )

  # 24e: get_mesh_peers_json 4-field empty output, Donor conntrack cleanup, and doanduy.mesh /tmp cleanup + CIDR strip + shifted LAN RFC1918 node_ip
  grep -q 'echo "0|0|false|\[\]"' "$auto_mesh"
  { _ng_rc=0; grep -q 'echo "0|0|\[\]"' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2384)" >&2; exit 1; }; }
  grep -q 'conntrack -D -q "\$_od_ip"' "$auto_mesh"
  grep -q 'os.remove(ops_file)' "$mesh_rpcd"
  [ "$(grep -c 'network.lan.ipaddr 2>/dev/null | cut -d/ -f1 | tr -cd' "$mesh_rpcd")" -ge 3 ]
  grep -q '(\$1==192 && \$2==168) || \$1==10 || (\$1==172 && \$2>=16 && \$2<=31)' "$mesh_rpcd"

  # 24f: Round-3 mesh_probe nonce mandatory across ALL callers, Wired Flat-L2 & RFC1918 verify_unique_node_ip + early-boot auto-mode IPv6 L2 guard
  { _ng_rc=0; grep -q 'cgi-bin/mesh_probe"' "$auto_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2391)" >&2; exit 1; }; }
  grep -q 'cgi-bin/mesh_probe?nonce=\${_rc_non}' "$auto_mesh"
  grep -q '_wired_l2=1' "$auto_mesh"
  grep -q '_mesh_is_l2_mode_active; }; then' "$auto_mesh"

  # 24g: r217 Donor WAN dynamic _4/_6 filter (duydoan_5g_2, wan_2, mwan_wifi_0 allowed; dynamic duydoan_5g_4/wan_6 skipped; hairpinned uplink excluded)
  #      + l3_node Donor WAN GRE sync with Hermes 3 anti-loop invariants (pref 5227 /32 underlay pin + table 299 unreachable /32 + pref 5230 iif dd_dw_* + dynamic TCPMSS)
  #      + dd_roam_state 5-column tries persistence
  (
    set -eu
    r217_d="$c24_dir/r217"
    mkdir -p "$r217_d/sys/phy1-sta0" "$r217_d/sys/wwan0" "$r217_d/sys/wwan1" "$r217_d/sys/eth1" "$r217_d/sys/wlan0" "$r217_d/sys/dd_dw_2" "$r217_d/lualib/cjson"
    cat > "$r217_d/lualib/cjson/safe.lua" << 'EOF_CJSON'
local M = {}
local function skip_ws(s, i) return s:match("^%s*()", i) end
local parse_val
local function parse_str(s, i)
  local out, j = {}, i + 1
  while j <= #s do
    local c = s:sub(j, j)
    if c == '"' then return table.concat(out), j + 1 end
    if c == '\\' then j = j + 1; c = s:sub(j, j) end
    out[#out + 1] = c; j = j + 1
  end
  return nil, j
end
local function parse_arr(s, i)
  local res, j = {}, skip_ws(s, i + 1)
  if s:sub(j, j) == ']' then return res, j + 1 end
  while j <= #s do
    local v; v, j = parse_val(s, j); res[#res + 1] = v; j = skip_ws(s, j)
    local c = s:sub(j, j)
    if c == ']' then return res, j + 1 end
    j = skip_ws(s, j + 1)
  end
  return res, j
end
local function parse_obj(s, i)
  local res, j = {}, skip_ws(s, i + 1)
  if s:sub(j, j) == '}' then return res, j + 1 end
  while j <= #s do
    local k; k, j = parse_str(s, skip_ws(s, j)); j = skip_ws(s, j)
    j = skip_ws(s, j + 1)
    local v; v, j = parse_val(s, j); res[k] = v; j = skip_ws(s, j)
    local c = s:sub(j, j)
    if c == '}' then return res, j + 1 end
    j = skip_ws(s, j + 1)
  end
  return res, j
end
parse_val = function(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == '"' then return parse_str(s, i)
  elseif c == '[' then return parse_arr(s, i)
  elseif c == '{' then return parse_obj(s, i)
  elseif s:sub(i, i + 3) == "true" then return true, i + 4
  elseif s:sub(i, i + 4) == "false" then return false, i + 5
  elseif s:sub(i, i + 3) == "null" then return nil, i + 4
  else
    local num, ni = s:match("^([%-0-9.eE+]+)()", i)
    return tonumber(num), ni or (i + 1)
  end
end
function M.decode(s)
  if type(s) ~= "string" or s == "" then return nil end
  local ok, v = pcall(parse_val, s, 1)
  return ok and v or nil
end
return M
EOF_CJSON
    export LUA_PATH="$r217_d/lualib/?.lua;;"
    jsonfilter() {
      _jfin=$(cat)
      case "${2:-}" in
        "@.l3_device") echo "phy1-sta0" ;;
        *"ipv4-address"*) echo "10.20.0.12" ;;
        *"nexthop"*) echo "10.20.0.1" ;;
        "@.peers['AA:BB:CC:DD:EE:12']") echo "2" ;;
        *) echo "" ;;
      esac
    }
    echo 1500 > "$r217_d/sys/phy1-sta0/mtu"
    echo 1400 > "$r217_d/sys/wwan0/mtu"
    echo 1440 > "$r217_d/sys/wwan1/mtu"
    echo 1500 > "$r217_d/sys/eth1/mtu"
    echo 1500 > "$r217_d/sys/wlan0/mtu"
    sed -n '/^_mesh_is_donor_enabled() {$/,/^_mesh_sync_ctrl_donor_peers() {$/p' "$auto_mesh" | sed '$d' > "$r217_d/fn_donor.sh"
    . "$r217_d/fn_donor.sh"
    MESH_SYS_NET="$r217_d/sys"
    MESH_UCI="doanduy_mesh"
    WIRED_WAN_MARKER="$r217_d/no_wired"
    CFG_DONOR_UPLINK="1"
    _mesh_is_l2_mode_active() { return 1; }
    _get_lan_l3_device() { echo "br-lan"; }
    get_upstream_gateway() { echo "10.20.0.1"; }
    get_node_ip() { echo "10.20.0.12"; }
    get_node_uplink_mac() { echo "AA:BB:CC:DD:EE:12"; }
    get_mesh_sta_ifname() { echo "phy1-sta0"; }
    _mesh_mono_uptime_int() { echo "900"; }
    _mesh_apply_tun_rps() { :; }
    _mesh_reconcile_dynamic_v6_subif() { :; }
    _mesh_uci_apply_isolated() { return 0; }
    _mesh_uci_get_committed() {
      case "$1 $2" in
        "doanduy_mesh mesh.master_lan_ip") echo "10.20.0.1" ;;
        "network mesh_uplink.ipaddr") echo "10.20.0.12" ;;
        "network mesh_uplink.gateway") echo "10.20.0.1" ;;
        *) echo "" ;;
      esac
    }
    fetch_http_fast() {
      printf '{"peers":{"AA:BB:CC:DD:EE:12":2}}\n'
    }
    ubus() {
      case "$*" in
        "call network.interface.mesh_uplink status")
          printf '{"up":true,"l3_device":"phy1-sta0","ipv4-address":[{"address":"10.20.0.12","mask":24}],"route":[{"target":"0.0.0.0","nexthop":"10.20.0.1"}]}\n'
          ;;
        "call network.interface dump")
          cat << 'EOF_DUMP'
{"interface":[
  {"interface":"duydoan_5g","up":true,"proto":"duydoan5g","l3_device":"wwan0","ipv4-address":[{"address":"100.64.1.2"}],"route":[{"target":"0.0.0.0","nexthop":"100.64.1.1"}]},
  {"interface":"duydoan_5g_4","up":true,"dynamic":true,"proto":"dhcp","device":"@duydoan_5g","l3_device":"wwan0","ipv4-address":[{"address":"100.64.1.2"}],"route":[{"target":"0.0.0.0","nexthop":"100.64.1.1"}]},
  {"interface":"duydoan_5g_2","up":true,"dynamic":false,"proto":"duydoan5g","l3_device":"wwan1","ipv4-address":[{"address":"100.64.2.2"}],"route":[{"target":"0.0.0.0","nexthop":"100.64.2.1"}]},
  {"interface":"wan_2","up":true,"dynamic":false,"proto":"dhcp","l3_device":"eth1","ipv4-address":[{"address":"192.0.2.10"}],"route":[{"target":"0.0.0.0","nexthop":"192.0.2.1"}]},
  {"interface":"wan_6","up":true,"dynamic":true,"proto":"dhcpv6","device":"@wan_2","l3_device":"eth1","ipv4-address":[{"address":"192.0.2.10"}],"route":[{"target":"0.0.0.0","nexthop":"192.0.2.1"}]},
  {"interface":"mwan_wifi_0","up":true,"dynamic":false,"proto":"dhcp","l3_device":"wlan0","ipv4-address":[{"address":"198.51.100.5"}],"route":[{"target":"0.0.0.0","nexthop":"198.51.100.1"}]},
  {"interface":"hairpin_wan","up":true,"dynamic":false,"proto":"dhcp","l3_device":"phy1-sta0","ipv4-address":[{"address":"10.20.0.12"}],"route":[{"target":"0.0.0.0","nexthop":"10.20.0.1"}]}
]}
EOF_DUMP
          ;;
      esac
    }
    curl() { printf '204'; }
    sysctl() { return 0; }
    IP_LOG="$r217_d/ip.log"
    NFT_LOG="$r217_d/nft.log"
    : > "$IP_LOG"; : > "$NFT_LOG"
    ip() {
      echo "$*" >> "$IP_LOG"
      case "$*" in
        "-d link show dev dd_dw_2") echo "dd_dw_2: gre remote 10.20.0.1 local 10.20.0.12 ikey 2502 tos inherit" ;;
        "-4 rule show") printf "5227: from all to 10.20.0.1 lookup main proto 198\n5228: from all to 172.31.250.0/24 lookup main proto 198\n" ;;
      esac
      return 0
    }
    nft() {
      if [ "${1:-}" = "-f" ]; then cat >> "$NFT_LOG"; fi
      return 0
    }
    rm -f /tmp/doanduy_mesh_donor_l7_cache /tmp/doanduy_mesh_donor_tbl299_sig /tmp/doanduy_mesh_donor_underlay_pin
    _mesh_node_has_verified_wan
    vdevs=$(cat /tmp/doanduy_mesh_donor_verified_devs)
    [ "$vdevs" = "wwan0 wwan1 eth1 wlan0" ]

    _mesh_sync_node_donor_uplink
    # Anti-loop invariant (a): /32 underlay pin to Controller 10.20.0.1 via phy1-sta0 in main + unreachable 10.20.0.1/32 in table 299 + pref 5227
    grep -q '^-4 route replace 10\.20\.0\.1/32 dev phy1-sta0 src 10\.20\.0\.12 proto 198 metric 5 table main$' "$IP_LOG"
    grep -q '^-4 route replace unreachable 10\.20\.0\.1/32 proto 198 table 299$' "$IP_LOG"
    grep -q '^-4 rule add pref 5227 to 10\.20\.0\.1/32 lookup main proto 198$' "$IP_LOG"
    # Anti-loop invariant (b): table 299 strictly bound to iif dd_dw_2
    grep -q '^-4 rule add pref 5230 iif dd_dw_2 lookup 299 proto 198$' "$IP_LOG"
    # Multi-modem nexthops in table 299 include duydoan_5g_2 (wwan1), wan_2 (eth1), mwan_wifi_0 (wlan0), and exclude phy1-sta0 hairpin
    grep -q 'nexthop via 100.64.2.1 dev wwan1 weight 1' "$IP_LOG"
    grep -q 'nexthop via 192.0.2.1 dev eth1 weight 1' "$IP_LOG"
    grep -q 'nexthop via 198.51.100.1 dev wlan0 weight 1' "$IP_LOG"
    { _ng_rc=0; grep -q 'table 299.*phy1-sta0' "$IP_LOG" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2558)" >&2; exit 1; }; }
    # Anti-loop invariant (c): dynamic TCPMSS clamp on dd_dw_* (wwan0 MTU 1400 -> dmtu 1400 -> MSS 1360)
    grep -q 'oifname "dd_dw_\*" tcp flags syn / syn,rst tcp option maxseg size > 1360 tcp option maxseg size set 1360' "$NFT_LOG"

    # Teardown cleans up pref 5227 and /32 underlay pin
    : > "$IP_LOG"
    _mesh_teardown_node_donor_uplink
    grep -q '^-4 rule del pref 5227$' "$IP_LOG"
    grep -q '^-4 route del 10\.20\.0\.1/32 proto 198 metric 5 table main$' "$IP_LOG"
    rm -f /tmp/doanduy_mesh_donor_l7_cache /tmp/doanduy_mesh_donor_tbl299_sig /tmp/doanduy_mesh_donor_underlay_pin
  )

  # Verify dd_roam_state 5-column tries persistence
  if command -v lua >/dev/null 2>&1; then
    grep -q 'line:match("\^(\[\^\\t\]+)\\t(\[\^\\t\]+)\\t(%d+)\\t(%d+)\\t(%d+)\$")' "$auto_mesh"
    grep -q 'string.format("%s\\t%s\\t%d\\t%d\\t%d\\n", m, ho, rec.streak, rec.last_ts, tonumber(rec.tries) or 0)' "$auto_mesh"
  fi
)


# Case 25: r225 10-minute idle Controller interface cleanup (mesh_bh, br-meshbh, Mesh-owned lan_rescue, firewall.mesh_bh_*)
(
  set -eu
  c25_dir="$fixture/c25"
  mkdir -p "$c25_dir/sys_net/br-meshbh/brif"
  rm -f "$c25_dir/uci_net" "$c25_dir/uci_fw" "$c25_dir/uci_mesh" "$c25_dir/ip_log" "$c25_dir/ifdown_log"
  cat > "$c25_dir/state.env" <<'EOF_S25'
NET_LAN="interface"
NET_LAN_IP="192.168.1.1"
NET_MESH_BH="interface"
NET_MESH_BH_DEV="device"
NET_LAN_RESCUE="interface"
NET_LAN_RESCUE_DEV="br-lan"
NET_LAN_RESCUE_PROTO="static"
NET_LAN_RESCUE_IP="192.168.1.254"
NET_LAN_RESCUE_NM="255.255.255.0"
NET_LAN_RESCUE_FL="1"
NET_LAN_RESCUE_GW=""
NET_LAN_RESCUE_V6=""
FW_MESH_BH_ZONE="zone"
MESH_OWNED_RESCUE="1"
MESH_PAIRING_HIST=""
MESH_PEERS=""
EOF_S25
  cat > "$c25_dir/fn.sh" <<'EOF_F25'
MESH_UCI="doanduy_mesh"
FLAT_BH_NET="mesh_bh"
FLAT_BH_DEV="br-meshbh"
EOF_F25
  sed -n '/^_is_mesh_owned_lan_rescue() {$/,/^}$/p' "$auto_mesh" >> "$c25_dir/fn.sh"
  sed -n '/^_mesh_has_ctrl_fw_residual() {$/,/^}$/p' "$auto_mesh" >> "$c25_dir/fn.sh"
  sed -n '/^_mesh_has_ctrl_residual_ifaces() {$/,/^}$/p' "$auto_mesh" >> "$c25_dir/fn.sh"
  sed -n '/^_mesh_can_teardown_ctrl_bh() {$/,/^}$/p' "$auto_mesh" >> "$c25_dir/fn.sh"
  . "$c25_dir/fn.sh"
  _get_lan_l3_device() { echo "br-lan"; }
  has_known_mesh_peers() { . "$c25_dir/state.env"; [ -n "$MESH_PEERS" ]; }
  _mesh_uci_get_committed() {
    . "$c25_dir/state.env"
    case "$1 $2" in
      "network lan") echo "$NET_LAN" ;;
      "network lan.ipaddr") echo "$NET_LAN_IP" ;;
      "network mesh_bh") echo "$NET_MESH_BH" ;;
      "network mesh_bh_dev") echo "$NET_MESH_BH_DEV" ;;
      "network lan_rescue") echo "$NET_LAN_RESCUE" ;;
      "network lan_rescue.device") echo "$NET_LAN_RESCUE_DEV" ;;
      "network lan_rescue.proto") echo "$NET_LAN_RESCUE_PROTO" ;;
      "network lan_rescue.ipaddr") echo "$NET_LAN_RESCUE_IP" ;;
      "network lan_rescue.netmask") echo "$NET_LAN_RESCUE_NM" ;;
      "network lan_rescue.force_link") echo "$NET_LAN_RESCUE_FL" ;;
      "network lan_rescue.gateway") echo "$NET_LAN_RESCUE_GW" ;;
      "network lan_rescue.ip6assign") echo "$NET_LAN_RESCUE_V6" ;;
      "firewall mesh_bh_zone") echo "$FW_MESH_BH_ZONE" ;;
      "doanduy_mesh mesh.mesh_owned_lan_rescue") echo "$MESH_OWNED_RESCUE" ;;
      "doanduy_mesh mesh.pairing_history") echo "$MESH_PAIRING_HIST" ;;
      *) echo "" ;;
    esac
  }
  # 25a: Unpaired idle Controller detects residual interfaces and allows teardown
  MESH_SYS_NET="$c25_dir/sys_net"
  DOANDUY_MESH_TEST_SKIP_KERNEL=""
  _mesh_can_teardown_ctrl_bh "idle"
  _mesh_has_ctrl_residual_ifaces
  _is_mesh_owned_lan_rescue

  # 25b: Paired Controller MUST NOT tear down mesh_bh on idle, but explicit disable MUST allow it
  sed -i 's/MESH_PAIRING_HIST=""/MESH_PAIRING_HIST="paired"/' "$c25_dir/state.env"
  ! _mesh_can_teardown_ctrl_bh "idle"
  _mesh_can_teardown_ctrl_bh "disabled"
  sed -i 's/MESH_PAIRING_HIST="paired"/MESH_PAIRING_HIST=""/' "$c25_dir/state.env"

  # 25c: Legacy pre-r225 Mesh rescue signature matches; operator custom rescue does NOT match & causes 0 loop
  sed -i 's/MESH_OWNED_RESCUE="1"/MESH_OWNED_RESCUE="0"/' "$c25_dir/state.env"
  _is_mesh_owned_lan_rescue
  sed -i 's/NET_LAN_RESCUE_IP="192.168.1.254"/NET_LAN_RESCUE_IP="10.99.0.254"/' "$c25_dir/state.env"
  ! _is_mesh_owned_lan_rescue

  # 25d: After cleanup (no mesh_bh, no mesh_bh_dev, no fw, no br-meshbh), custom rescue alone MUST return false (no reload loop!)
  sed -i 's/NET_MESH_BH="interface"/NET_MESH_BH=""/; s/NET_MESH_BH_DEV="device"/NET_MESH_BH_DEV=""/; s/FW_MESH_BH_ZONE="zone"/FW_MESH_BH_ZONE=""/' "$c25_dir/state.env"
  rmdir "$c25_dir/sys_net/br-meshbh/brif" "$c25_dir/sys_net/br-meshbh"
  ! _mesh_has_ctrl_residual_ifaces

  # 25e: Branch-scoped assertions (fixes false-positive whole-file grep!) inside disabled, idle, and restore_default_standalone
  _disabled_blk=$(sed -n '/CFG_ENABLED.*standalone/,/^[[:space:]]*return 0$/p' "$auto_mesh")
  printf '%s\n' "$_disabled_blk" | grep -q '_mesh_can_teardown_ctrl_bh "disabled" && _mesh_has_ctrl_residual_ifaces'
  ! printf '%s\n' "$_disabled_blk" | grep -q '_mesh_can_teardown_ctrl_bh "idle" && _mesh_has_ctrl_residual_ifaces'

  _idle_blk=$(sed -n '/if \[ -f.*IDLE_FLAG_FILE/,/^[[:space:]]*return 0$/p' "$auto_mesh")
  printf '%s\n' "$_idle_blk" | grep -q '_mesh_can_teardown_ctrl_bh "idle" && _mesh_has_ctrl_residual_ifaces'

  grep -q '_mesh_can_teardown_ctrl_bh "\$mode_after" && _mesh_has_ctrl_fw_residual' "$auto_mesh"
  grep -q 'delete %s\\ndelete %s_dev\\n' "$auto_mesh"
  grep -q 'mesh.mesh_owned_lan_rescue' "$auto_mesh"
  grep -q 'ip link del "\$_bh_dev_c"' "$auto_mesh"
  grep -q 'find "\$_brif_dir" -mindepth 1 -maxdepth 1' "$auto_mesh"

  # 25l: Operator-modified lan_rescue with stale mesh_owned_lan_rescue=1 marker MUST be preserved!
  sed -i 's/MESH_OWNED_RESCUE="0"/MESH_OWNED_RESCUE="1"/' "$c25_dir/state.env"
  sed -i 's/NET_LAN_RESCUE_IP="10.99.0.254"/NET_LAN_RESCUE_IP="10.77.0.254"/' "$c25_dir/state.env"
  ! _is_mesh_owned_lan_rescue
  sed -i 's/NET_LAN_RESCUE_IP="10.77.0.254"/NET_LAN_RESCUE_IP="192.168.1.254"/' "$c25_dir/state.env"
  _is_mesh_owned_lan_rescue

  # 25i: Saved paired_peers with missing pairing_history MUST preserve controller backhaul on idle
  sed -i 's/MESH_PAIRING_HIST=""/MESH_PAIRING_HIST=""/; s/MESH_PEERS=""/MESH_PEERS="AA:BB:CC:DD:EE:11"/' "$c25_dir/state.env"
  ! _mesh_can_teardown_ctrl_bh "idle"
  _mesh_can_teardown_ctrl_bh "disabled"
  sed -i 's/MESH_PEERS="AA:BB:CC:DD:EE:11"/MESH_PEERS=""/' "$c25_dir/state.env"

  # 25f/25g/25h/25o: Verify paired disabled cleans up, idle retries on network-only or firewall-only residue
  sed -i 's/MESH_PAIRING_HIST=""/MESH_PAIRING_HIST="paired"/' "$c25_dir/state.env"
  _mesh_can_teardown_ctrl_bh "disabled"
  _mesh_has_ctrl_residual_ifaces || true
  sed -i 's/MESH_PAIRING_HIST="paired"/MESH_PAIRING_HIST=""/; s/NET_MESH_BH=""/NET_MESH_BH="interface"/' "$c25_dir/state.env"
  _mesh_can_teardown_ctrl_bh "idle"
  _mesh_has_ctrl_residual_ifaces
  sed -i 's/NET_MESH_BH="interface"/NET_MESH_BH=""/; s/FW_MESH_BH_ZONE=""/FW_MESH_BH_ZONE="zone"/' "$c25_dir/state.env"
  _mesh_has_ctrl_residual_ifaces

  # 25j/25k/25p: Verify enter_auto_idle aborts safely when paired/known peers exist, and dormant forced-controller stops mesh_backhaul_ap BEFORE teardown
  sed -n '/^enter_auto_idle() {$/,/^}$/p' "$auto_mesh" > "$c25_dir/fn_idle.sh"
  . "$c25_dir/fn_idle.sh"
  IDLE_FLAG_FILE="$c25_dir/idle_flag"
  PAIR_UNTIL_FILE="$c25_dir/pair_until"
  SCAN_MISS_FILE="$c25_dir/scan_miss"
  HAD_PEER_FILE="$c25_dir/had_peer"
  LOST_TS_FILE="$c25_dir/lost_ts"
  NUDGE_DONE_FILE="$c25_dir/nudge"
  _c25_restored=0
  restore_default_standalone() { _c25_restored=$((_c25_restored + 1)); }
  refresh_status_cache() { :; }
  log_mesh() { :; }
  _mesh_close_join_window() { :; }
  sed -i 's/MESH_PAIRING_HIST=""/MESH_PAIRING_HIST="paired"/' "$c25_dir/state.env"
  rm -f "$IDLE_FLAG_FILE"
  enter_auto_idle "should_abort"
  [ ! -e "$IDLE_FLAG_FILE" ]
  [ "$_c25_restored" -eq 0 ]
  sed -i 's/MESH_PAIRING_HIST="paired"/MESH_PAIRING_HIST=""/' "$c25_dir/state.env"
  enter_auto_idle "should_idle"
  [ -f "$IDLE_FLAG_FILE" ]
  [ "$_c25_restored" -eq 1 ]

  # 25n: Verify teardown checks readable brif & empty via find exit-status capture before ip link del, and defers ifdown until after UCI commit
  grep -q 'if \[ "\$_cbh_rc" -eq 0 \]; then' "$auto_mesh"
  grep -q 'doanduy_mesh_ctrl_dormant' "$auto_mesh"
  grep -q '_brif_out=\$(find "\$_brif_dir" -mindepth 1 -maxdepth 1 2>/dev/null) || _brif_rc=\$?' "$auto_mesh"
  grep -q 'if \[ "\$_brif_rc" -eq 0 \] && \[ -z "\$_brif_out" \]; then' "$auto_mesh"

  # 25q: Two-cycle failure-injection test for _mesh_detach_ctrl_backhaul_ap_sync (commit fail, reload fail persists pending flag, retry cycle 2 with AP already deleted MUST still reload before passing!)
  sed -n '/^_mesh_detach_ctrl_backhaul_ap_sync() {$/,/^}$/p' "$auto_mesh" > "$c25_dir/fn_det.sh"
  . "$c25_dir/fn_det.sh"
  CTRL_AP_DETACH_RELOAD_PENDING="$c25_dir/ap_reload_pending"
  rm -f "$CTRL_AP_DETACH_RELOAD_PENDING"
  _mesh_wops_begin() { echo "$c25_dir/wops"; }
  _mesh_wops_emit() { :; }
  _mesh_wops_commit() { [ "${MOCK_WCOMMIT:-0}" = "0" ]; }
  _c25_reloads=0
  safe_wifi_reload_sync() { _c25_reloads=$((_c25_reloads + 1)); [ "${MOCK_WRELOAD:-0}" = "0" ]; }
  is_epoch_current() { [ "${MOCK_EP_OK:-1}" = "1" ]; }
  _mesh_uci_get_committed() {
    case "$1 $2" in
      "wireless mesh_backhaul_ap") [ "${MOCK_AP_EXISTS:-1}" = "1" ] && echo "wifi-iface" || echo "" ;;
      *) echo "" ;;
    esac
  }
  # Verify pending flag is created BEFORE _mesh_wops_commit and rolled back if commit fails with no pre-existing flag
  grep -q 'touch "\$_pend_f" 2>/dev/null || return 1' "$c25_dir/fn_det.sh"
  _t_line=$(grep -n 'touch "\$_pend_f"' "$c25_dir/fn_det.sh" | head -n 1 | cut -d: -f1)
  _c_line=$(grep -n '_mesh_wops_commit' "$c25_dir/fn_det.sh" | head -n 1 | cut -d: -f1)
  [ "$_t_line" -lt "$_c_line" ]
  ! MOCK_WCOMMIT=1 _mesh_detach_ctrl_backhaul_ap_sync "1"
  [ ! -e "$CTRL_AP_DETACH_RELOAD_PENDING" ]
  # Unwritable pending path MUST abort BEFORE committing deletion
  CTRL_AP_DETACH_RELOAD_PENDING="$c25_dir/no_such_dir/flag"
  _wcommit_called=0
  _mesh_wops_commit() { _wcommit_called=1; return 0; }
  ! _mesh_detach_ctrl_backhaul_ap_sync "1"
  [ "$_wcommit_called" -eq 0 ]
  CTRL_AP_DETACH_RELOAD_PENDING="$c25_dir/ap_reload_pending"
  _mesh_wops_commit() { [ "${MOCK_WCOMMIT:-0}" = "0" ]; }
  # Cycle 1: commit succeeds, wifi reload fails -> persists CTRL_AP_DETACH_RELOAD_PENDING!
  ! MOCK_WCOMMIT=0 MOCK_WRELOAD=1 MOCK_AP_EXISTS=1 _mesh_detach_ctrl_backhaul_ap_sync "1"
  [ -f "$CTRL_AP_DETACH_RELOAD_PENDING" ]
  # Cycle 2a: UCI AP is ALREADY deleted, reload still fails -> keeps pending flag and fails!
  ! MOCK_WCOMMIT=0 MOCK_WRELOAD=1 MOCK_AP_EXISTS=0 _mesh_detach_ctrl_backhaul_ap_sync "1"
  [ -f "$CTRL_AP_DETACH_RELOAD_PENDING" ]
  # Cycle 2b: UCI AP is deleted, reload succeeds -> clears pending flag and succeeds!
  _c25_reloads=0
  MOCK_WCOMMIT=0 MOCK_WRELOAD=0 MOCK_AP_EXISTS=0 MOCK_EP_OK=1 _mesh_detach_ctrl_backhaul_ap_sync "1"
  [ "$_c25_reloads" -eq 1 ]
  [ ! -e "$CTRL_AP_DETACH_RELOAD_PENDING" ]
  # Stale epoch fails even with clean reload
  ! MOCK_WCOMMIT=0 MOCK_WRELOAD=0 MOCK_AP_EXISTS=0 MOCK_EP_OK=0 _mesh_detach_ctrl_backhaul_ap_sync "1"

  # 25r: LuCI net_ifaces_clean.js syntax check, complete internal Mesh interface+device hiding (no toggle bar clutter), strict selector, MutationObserver loop guard & offline 10m idle teardown
  _clean_js="$mod_dir/htdocs/luci-static/resources/doanduy/net_ifaces_clean.js"
  [ -f "$_clean_js" ]
  if command -v node >/dev/null 2>&1; then
    node --check "$_clean_js"
  fi
  grep -q 'dd-mesh-collapsed .dd-mesh-internal-row' "$_clean_js"
  grep -q "admin/network/network" "$_clean_js"
  grep -q 'findObserverRoot' "$_clean_js"
  grep -q 'mesh_join' "$_clean_js"
  grep -q 'mesh_donor_' "$_clean_js"
  grep -q 'r1_mesh_rescue' "$_clean_js"
  grep -q 'br-meshbh' "$_clean_js"
  grep -q "uci\.load('doanduy_mesh')" "$_clean_js"
  grep -q 'dd-mesh-ifaces-toggle-bar' "$_clean_js"
  { _ng_rc=0; grep -q "document\.querySelector('\.cbi-section-table')" "$_clean_js" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2787)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'cbi-section-table, \.cbi-section-table' "$_clean_js" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2788)" >&2; exit 1; }; }
  { _ng_rc=0; grep -q 'row\.remove(' "$_clean_js" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2789)" >&2; exit 1; }; }
  grep -q "'require baseclass';" "$_clean_js"
  grep -q 'return baseclass\.extend(' "$_clean_js"
  { _ng_rc=0; grep -q 'innerHTML' "$_clean_js" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-mesh.sh:2792)" >&2; exit 1; }; }
  grep -q 'Hết 10 phút không tìm thấy Router Mesh -> Tự động tắt Auto-Mesh' "$auto_mesh"

  # 25s: Continuous hidden Auto-Mesh by default (CFG_ALWAYS_ON=1): never sleeps/idles after 10 min, auto-clears stale idle/dormant flags on upgrade, while always_on=0 keeps legacy 10-min idle opt-out
  grep -q 'CFG_ALWAYS_ON=' "$auto_mesh"
  grep -q '\[ -z "\$CFG_ALWAYS_ON" \] && CFG_ALWAYS_ON="1"' "$auto_mesh"
  _tab_mesh_js="$mod_dir/htdocs/luci-static/resources/doanduy/tab_mesh.js"
  [ -f "$_tab_mesh_js" ]
  if command -v node >/dev/null 2>&1; then
    node --check "$_tab_mesh_js"
  fi
  grep -q 'Chạy ẩn liên tục' "$_tab_mesh_js"
  (
    set -eu
    _f25s="$c25_dir/fn_always_on.sh"
    sed -n '/^reconcile_once() {$/,/^handle_pair_cmd() {$/p' "$auto_mesh" | sed '$d' > "$_f25s"
    sed -i "s|/tmp/doanduy_mesh_offload_done|$c25_dir/s_off|g; s|/tmp/doanduy_mesh_2g_opt_done|$c25_dir/s_opt2g|g; s|/tmp/doanduy_mesh_hygiene_done|$c25_dir/s_hyg|g" "$_f25s"
    . "$_f25s"
    MESH_UCI="doanduy_mesh"
    IDLE_FLAG_FILE="$c25_dir/s_idle"
    CTRL_DORMANT_FLAG="$c25_dir/s_dormant"
    PAIR_UNTIL_FILE="$c25_dir/s_pair"
    HAD_PEER_FILE="$c25_dir/s_had"
    SCAN_MISS_FILE="$c25_dir/s_miss"
    DIRECT_OK_STREAK_FILE="$c25_dir/s_streak"
    NUDGE_DONE_FILE="$c25_dir/s_nudge"
    LOST_TS_FILE="$c25_dir/s_lost"
    CTRL_LOST_TS_FILE="$c25_dir/s_clost"
    ACTION_EPOCH_FILE="$c25_dir/s_ep"
    NODE_SVC_STATE_FILE="$c25_dir/s_svc"
    NODE_PAUSED_FLAG="$c25_dir/s_paused"
    NODE_SVC_MODE_FILE="$c25_dir/s_svcmode"
    WIRED_WAN_MARKER="$c25_dir/s_wwan"
    AP_ROAM_SNAP_FILE="$c25_dir/s_apram"
    UNMESH_FW_RELOAD_PENDING="$c25_dir/s_fw"
    PAIR_WINDOW_SEC=600
    WIFI_HELPER=""
    echo "1" > "$ACTION_EPOCH_FILE"
    touch "$c25_dir/s_off" "$c25_dir/s_opt2g" "$c25_dir/s_hyg"
    idle_hit=0; join_hit=0; pair_start_hit=0
    enter_auto_idle() { idle_hit=$((idle_hit + 1)); touch "$IDLE_FLAG_FILE"; }
    _mesh_close_join_window() { join_hit=$((join_hit + 1)); }
    start_pairing_window() { pair_start_hit=$((pair_start_hit + 1)); }
    get_pairing_remaining() { echo 0; }
    count_live_backhaul_stas() { echo 0; }
    has_known_mesh_peers() { return 1; }
    is_epoch_current() { return 0; }
    is_r1_lan_tunnel_active() { return 1; }
    has_local_modem_hw() { return 1; }
    _mesh_local_modem_all_no_sim() { return 1; }
    check_direct_internet() { return 0; }
    get_active_role() { echo "controller"; }
    apply_controller_role() { :; }
    optimize_hw_offload() { :; }
    configure_roaming_on_user_aps() { echo 0; }
    optimize_2g_channel() { echo 0; }
    ensure_node_system_hygiene() { :; }
    maximize_all_5g_radios() { echo 0; }
    ensure_mesh_udp_relay() { :; }
    _mesh_maybe_trigger_mwan_autocheck() { :; }
    _mesh_is_l2_mode_active() { return 1; }
    get_local_uplink_info() { echo "|"; }
    sync_mesh_join_ap() { :; }
    refresh_status_cache() { :; }
    log_mesh() { :; }
    _mesh_uci_get_committed() { echo ""; }
    uci() { echo ""; }
    get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE="auto"; CFG_ALWAYS_ON="${MOCK_ALWAYS_ON:-1}"; CFG_SSID="DOANDUY_MESH"; CFG_KEY="k"; CFG_RELAY_AP=0; CFG_PREFER_RELAY=0; CFG_WIFI_SYNC_MODE="custom"; }
    # With default CFG_ALWAYS_ON=1: stale idle/dormant flags are cleared, controller stays alive (idle_hit=0), and 10m timer does not loop-restart
    touch "$IDLE_FLAG_FILE" "$CTRL_DORMANT_FLAG"
    MOCK_ALWAYS_ON=1 reconcile_once
    [ ! -e "$IDLE_FLAG_FILE" ]
    [ ! -e "$CTRL_DORMANT_FLAG" ]
    [ "$idle_hit" -eq 0 ]
    [ "$join_hit" -ge 1 ]
    [ "$pair_start_hit" -eq 0 ]
    # With explicit CFG_ALWAYS_ON=0: legacy 10-min auto_idle still triggers for unpaired auto controller
    idle_hit=0
    echo "1" > "$PAIR_UNTIL_FILE"
    MOCK_ALWAYS_ON=0 reconcile_once
    [ "$idle_hit" -eq 1 ]
    [ -f "$IDLE_FLAG_FILE" ]
  )
)

# r235 Table C: standalone residual cleanup & strict mesh_owned_lan_rescue
grep -q '_mesh_has_ctrl_fw_residual' luci-app-doanduy-modem/root/usr/bin/auto_mesh
grep -q 'nft delete table bridge dd_bh_guard' luci-app-doanduy-modem/root/usr/bin/auto_mesh
grep -F "uci.get('doanduy_mesh', 'mesh', 'mesh_owned_lan_rescue')" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/net_ifaces_clean.js >/dev/null
grep -F "if (marker === '0')" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/net_ifaces_clean.js >/dev/null
grep -F "if (marker === '1')" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/net_ifaces_clean.js >/dev/null

echo "Auto-Mesh passed button contract, active-peer preservation, STA resolution, Tier-2..5 multi-hop tree, leaf relay gate, per-band Wi-Fi, per-cluster key, ZX7981PD controller isolation, EV_SW range, host-route proxy-ARP, multi-node onboarding, Multi-WAN subnet sync, bonded-node reboot rejoin, Flat L2 192.168.1.x unified LAN, mtwifi SiteSurvey, Dual-Master & L3-Node Donor bonding, RFC1918 LAN support, and Primary Power-Loss Temporary Master Election + Auto-Restoration."

# r236: Verify preload module, narrowed net_ifaces_clean.js rules, toggle banner, and idempotent Argon head.ut cache helper
preload_js="luci-app-doanduy-modem/htdocs/luci-static/resources/preload/doanduy_net_ifaces_clean.js"
clean_js="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/net_ifaces_clean.js"
[ -f "$preload_js" ] || { echo "r236 MESH FAIL: missing $preload_js" >&2; exit 1; }
if command -v node >/dev/null 2>&1; then
  node --check "$preload_js"
  node --check "$clean_js"
  node -e '
const fs = require("fs");
const src = fs.readFileSync(process.argv[1], "utf8");
const mPref = src.match(/var INTERNAL_PREFIX_RE = (\/.*\/);/);
const mDev = src.match(/var INTERNAL_DEV_NAME_RE = (\/.*\/);/);
if (!mPref || !mDev) throw new Error("missing regex");
const prefRe = eval(mPref[1]);
const devRe = eval(mDev[1]);
for (const ok of ["mesh_donor_1", "mesh_donor_tun", "dd_dw_1", "dd_l2_tun", "dd_bh_tun", "dd_bh_n1", "dd_marp0"]) {
  if (!prefRe.test(ok)) throw new Error("expected prefix match: " + ok);
}
for (const bad of ["mesh_donor_custom", "lan", "wan", "duydoan_5g", "zx_wan"]) {
  if (prefRe.test(bad)) throw new Error("unexpected prefix match: " + bad);
}
for (const okd of ["br-meshbh", "br-r1back", "dd_bh_tun", "dd_bh_n1", "dd_dw_1"]) {
  if (!devRe.test(okd)) throw new Error("expected dev match: " + okd);
}
if (!src.includes("dd-mesh-ifaces-toggle-bar")) throw new Error("missing toggle bar");
if (!src.includes("uci.load(\x27network\x27)")) throw new Error("missing uci.load(network)");
if (!src.includes("marker === \x270\x27")) throw new Error("missing explicit marker=0 guard");
const fnMatch = src.match(/function isInternalDeviceRow\(row\) \{[\s\S]*?\n\t\}/);
if (!fnMatch) throw new Error("missing isInternalDeviceRow");
const isInternalDeviceRow = new Function("INTERNAL_PREFIX_RE", "INTERNAL_DEV_NAME_RE", "uci", fnMatch[0] + "; return isInternalDeviceRow;")(prefRe, devRe, { get: () => "" });
const mkRow = (sid, id, text) => ({
  id: id || "",
  getAttribute: (k) => k === "data-sid" ? sid : "",
  querySelector: () => text == null ? null : ({ textContent: text }),
});
for (const r of [
  mkRow("dev:dd_l2_n10", "cbi-network-dev:dd_l2_n10", "Loại: Bộ tương hợp ethernetThiết bị: dd_l2_n10Đã kết nối: có"),
  mkRow("dev:dd_l2_tun", "cbi-network-dev:dd_l2_tun", "Loại: Bộ tương hợp ethernetThiết bị: dd_l2_tunĐã kết nối: có"),
  mkRow("r1backdev", "cbi-network-r1backdev", "Loại: BridgeThiết bị: br-r1backĐã kết nối: có"),
  mkRow("mesh_bh_dev", "cbi-network-mesh_bh_dev", "Loại: BridgeThiết bị: br-meshbhĐã kết nối: có"),
  mkRow("", "cbi-network-dev:dd_l2_n14", "Thiết bị: dd_l2_n14Đã kết nối: có"),
  mkRow("cfg999", "cbi-network-cfg999", "Thiết bị: dd_l2_n14Đã kết nối: có"),
]) {
  if (!isInternalDeviceRow(r)) throw new Error("expected internal dev row hidden: " + JSON.stringify({ id: r.id, sid: r.getAttribute("data-sid") }));
}
for (const r of [
  mkRow("dev:lan1", "cbi-network-dev:lan1", "Thiết bị: lan1Đã kết nối: có"),
  mkRow("dev:wwan0", "cbi-network-dev:wwan0", "Thiết bị: wwan0Đã kết nối: có"),
  mkRow("dev:phy0-ap0", "cbi-network-dev:phy0-ap0", "Thiết bị: phy0-ap0Đã kết nối: có"),
  mkRow("cfg030f15", "cbi-network-cfg030f15", "Thiết bị: br-lanĐã kết nối: có"),
  mkRow("dev:mesh_donor_custom", "cbi-network-dev:mesh_donor_custom", "Thiết bị: mesh_donor_customĐã kết nối: có"),
  mkRow("dev:br-r1backData", "cbi-network-dev:br-r1backData", "Thiết bị: br-r1backDataĐã kết nối: có"),
  mkRow("dev:br-meshbhLink", "cbi-network-dev:br-meshbhLink", "Thiết bị: br-meshbhLinkĐã kết nối: có"),
  mkRow("cfg888", "cbi-network-cfg888", "Thiết bị: br-r1backTypeName"),
]) {
  if (isInternalDeviceRow(r)) throw new Error("unexpected internal dev row hidden: " + JSON.stringify({ id: r.id, sid: r.getAttribute("data-sid") }));
}
' "$clean_js"
fi
(
  _ar=$(mktemp -d "${TMPDIR:-/tmp}/dd_argon_r236.XXXXXX")
  trap 'rm -rf "$_ar"' EXIT INT TERM
  cat > "$_ar/head.ut" << 'EOF_ARG'
	<script src="{{ resource }}/cbi.js?v={{ version.luciversion }}"></script>
	<script src="{{ resource }}/luci.js?v={{ version.luciversion }}"></script>
EOF_ARG
  mkdir -p "$_ar/cache/luci-modulecache"
  DOANDUY_ARGON_HEAD_UT="$_ar/head.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
  grep -qF 'luci.js?v={{ version.luciversion }}{{ pkgs_update_time ? '\''-'\'' + pkgs_update_time : '\'''\'' }}"' "$_ar/head.ut" || { echo "r236 ARGON FAIL: luci.js not patched" >&2; exit 1; }
  _h1=$(sha256sum "$_ar/head.ut" | awk '{print $1}')
  DOANDUY_ARGON_HEAD_UT="$_ar/head.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
  _h2=$(sha256sum "$_ar/head.ut" | awk '{print $1}')
  [ "$_h1" = "$_h2" ] || { echo "r236 ARGON FAIL: not idempotent!" >&2; exit 1; }
  # Non-matching template MUST remain untouched
  printf '<script src="{{ resource }}/other.js?v=1"></script>\n' > "$_ar/other.ut"
  _o1=$(sha256sum "$_ar/other.ut" | awk '{print $1}')
  DOANDUY_ARGON_HEAD_UT="$_ar/other.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
  _o2=$(sha256sum "$_ar/other.ut" | awk '{print $1}')
  [ "$_o1" = "$_o2" ] || { echo "r236 ARGON FAIL: modified unexpected template!" >&2; exit 1; }
  # r267: Zero-FOUC no-password CSS sync/unsync, pkgs_update_time independence, malformed/symlink/RO safety & cache isolation
  mkdir -p "$_ar/cache/luci-modulecache"
  printf 'x\n' > "$_ar/cache/luci-indexcache.old"
  printf 'y\n' > "$_ar/cache/luci-modulecache/m.uc"
  cat > "$_ar/head_np.ut" << 'EOF_NP1'
	<script src="{{ resource }}/cbi.js?v={{ version.luciversion }}{{ pkgs_update_time ? '-' + pkgs_update_time : '' }}"></script>
	<script src="{{ resource }}/luci.js?v={{ version.luciversion }}{{ pkgs_update_time ? '-' + pkgs_update_time : '' }}"></script>
</head>
EOF_NP1
  _np_orig=$(sha256sum "$_ar/head_np.ut" | awk '{print $1}')
  printf '<head></head></head>\n' > "$_ar/double_head.ut"
  _dh_orig=$(sha256sum "$_ar/double_head.ut" | awk '{print $1}')
  printf '<html><head></head></html>\n' > "$_ar/sym_tgt.ut"
  _st_orig=$(sha256sum "$_ar/sym_tgt.ut" | awk '{print $1}')
  ln -s "$_ar/sym_tgt.ut" "$_ar/sym_head.ut"
  printf '<html><head></head></html>' > "$_ar/no_eol.ut"
  _ne_orig=$(sha256sum "$_ar/no_eol.ut" | awk '{print $1}')
  printf '<html><head></head></html>\n' > "$_ar/ro_head.ut"
  chmod 444 "$_ar/ro_head.ut"
  _ro_orig=$(sha256sum "$_ar/ro_head.ut" | awk '{print $1}')
  DOANDUY_LUCI_THEME_TEMPLATES="$_ar/head_np.ut:$_ar/other.ut:$_ar/double_head.ut:$_ar/sym_head.ut:$_ar/no_eol.ut:$_ar/ro_head.ut" \
    DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" \
    busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
  grep -qF '<!-- dd-hide-nopasswd-v2 -->' "$_ar/head_np.ut" || { echo "r267 FAIL: head_np.ut missing nopasswd v2 CSS" >&2; exit 1; }
  grep -qF 'pkgs_update_time' "$_ar/head_np.ut" || { echo "r267 FAIL: pkgs_update_time lost" >&2; exit 1; }
  grep -qF '<!-- dd-hide-nopasswd-v2 -->' "$_ar/no_eol.ut" || { echo "r267 FAIL: no_eol.ut missing nopasswd v2 CSS" >&2; exit 1; }
  [ ! -e "$_ar/cache/luci-indexcache.old" ] || { echo "r267 FAIL: indexcache not cleared" >&2; exit 1; }
  [ "$(sha256sum "$_ar/other.ut" | awk '{print $1}')" = "$_o1" ] || { echo "r267 FAIL: other.ut modified" >&2; exit 1; }
  [ "$(sha256sum "$_ar/double_head.ut" | awk '{print $1}')" = "$_dh_orig" ] || { echo "r267 FAIL: double_head.ut modified" >&2; exit 1; }
  [ "$(sha256sum "$_ar/sym_tgt.ut" | awk '{print $1}')" = "$_st_orig" ] || { echo "r267 FAIL: symlink target modified" >&2; exit 1; }
  [ "$(id -u)" = "0" ] || [ "$(sha256sum "$_ar/ro_head.ut" | awk '{print $1}')" = "$_ro_orig" ] || { echo "r267 FAIL: read-only template modified" >&2; exit 1; }
  chmod 644 "$_ar/ro_head.ut"
  _np_s1=$(sha256sum "$_ar/head_np.ut" | awk '{print $1}')
  DOANDUY_LUCI_THEME_TEMPLATES="$_ar/head_np.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" \
    busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
  [ "$(sha256sum "$_ar/head_np.ut" | awk '{print $1}')" = "$_np_s1" ] || { echo "r267 FAIL: sync_luci_cache not idempotent" >&2; exit 1; }
  DOANDUY_LUCI_THEME_TEMPLATES="$_ar/head_np.ut:$_ar/no_eol.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" \
    busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh unsync_luci_cache
  [ "$(sha256sum "$_ar/head_np.ut" | awk '{print $1}')" = "$_np_orig" ] || { echo "r267 FAIL: head_np.ut uninstall not byte-identical" >&2; exit 1; }
  [ "$(sha256sum "$_ar/no_eol.ut" | awk '{print $1}')" = "$_ne_orig" ] || { echo "r267 FAIL: no_eol.ut uninstall not byte-identical" >&2; exit 1; }
  # v2 strict migration: v1 -> v2 -> unsync restores byte-for-byte original; malformed/duplicate markers rejected untouched
  _v1_exact=$(sed -n "s/^_DD_NOPASSWD_LINE_V1='\\(.*\\)'$/\\1/p" luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh)
  printf '<html><head>\n%s\n</head></html>\n' "$_v1_exact" > "$_ar/mig_v1.ut"
  printf '<html><head>\n</head></html>\n' > "$_ar/mig_base.ut"
  _mig_base_sha=$(sha256sum "$_ar/mig_base.ut" | awk '{print $1}')
  printf '<html><head>\n<!-- dd-hide-nopasswd-v1 -->custom\n</head></html>\n' > "$_ar/bad_mark.ut"
  _bad_sha=$(sha256sum "$_ar/bad_mark.ut" | awk '{print $1}')
  printf '<html><head>\n%s\n%s\n</head></html>\n' "$_v1_exact" "$_v1_exact" > "$_ar/dup_mark.ut"
  _dup_sha=$(sha256sum "$_ar/dup_mark.ut" | awk '{print $1}')
  DOANDUY_LUCI_THEME_TEMPLATES="$_ar/mig_v1.ut:$_ar/bad_mark.ut:$_ar/dup_mark.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" \
    busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
  grep -qF '<!-- dd-hide-nopasswd-v2 -->' "$_ar/mig_v1.ut" || { echo "r267-v2 FAIL: v1 did not upgrade to v2" >&2; exit 1; }
  ! grep -qF '<!-- dd-hide-nopasswd-v1 -->' "$_ar/mig_v1.ut" || { echo "r267-v2 FAIL: stale v1 remained" >&2; exit 1; }
  [ "$(sha256sum "$_ar/bad_mark.ut" | awk '{print $1}')" = "$_bad_sha" ] || { echo "r267-v2 FAIL: malformed marker mutated" >&2; exit 1; }
  [ "$(sha256sum "$_ar/dup_mark.ut" | awk '{print $1}')" = "$_dup_sha" ] || { echo "r267-v2 FAIL: duplicate marker mutated" >&2; exit 1; }
  DOANDUY_LUCI_THEME_TEMPLATES="$_ar/mig_v1.ut:$_ar/bad_mark.ut:$_ar/dup_mark.ut" DOANDUY_LUCI_CACHE_ROOT="$_ar/cache" \
    busybox ash luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh unsync_luci_cache
  [ "$(sha256sum "$_ar/mig_v1.ut" | awk '{print $1}')" = "$_mig_base_sha" ] || { echo "r267-v2 FAIL: v1->v2->unsync not byte-identical" >&2; exit 1; }
  [ "$(sha256sum "$_ar/bad_mark.ut" | awk '{print $1}')" = "$_bad_sha" ] || { echo "r267-v2 FAIL: malformed marker mutated on unsync" >&2; exit 1; }
  [ "$(sha256sum "$_ar/dup_mark.ut" | awk '{print $1}')" = "$_dup_sha" ] || { echo "r267-v2 FAIL: duplicate marker mutated on unsync" >&2; exit 1; }
  rm -rf "$_ar"
)
if command -v node >/dev/null 2>&1; then
  node - "$preload_js" << 'NODEEOF_R267'
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const src = fs.readFileSync(process.argv[2], 'utf8');

function mkEl(tag, opts = {}) {
  const classes = new Set((opts.cls || '').split(/\s+/).filter(Boolean));
  const attrs = Object.assign({}, opts.attrs || {});
  const el = {
    tagName: tag.toUpperCase(),
    id: opts.id || '',
    textContent: opts.text || '',
    children: [],
    parentNode: null,
    classList: {
      add: (c) => classes.add(c),
      remove: (c) => classes.delete(c),
      contains: (c) => classes.has(c),
    },
    getAttribute: (k) => (k in attrs ? attrs[k] : null),
    appendChild: (ch) => { ch.parentNode = el; el.children.push(ch); return ch; },
    closest: (sel) => {
      const wants = sel.split(',').map((s) => s.trim());
      let cur = el;
      while (cur) {
        for (const w of wants) {
          if (w === '#view' && cur.id === 'view') return cur;
          if (w === 'noscript' && cur.tagName === 'NOSCRIPT') return cur;
          if (w === '[role="dialog"]' && cur.getAttribute('role') === 'dialog') return cur;
          if (w.startsWith('.') && cur.classList.contains(w.slice(1))) return cur;
        }
        cur = cur.parentNode;
      }
      return null;
    },
    querySelectorAll: (sel) => {
      const out = [];
      const walk = (n) => {
        for (const ch of n.children) {
          if (sel === 'a' && ch.tagName === 'A') out.push(ch);
          walk(ch);
        }
      };
      walk(el);
      return out;
    },
    querySelector: (sel) => {
      const tags = sel.split(',').map((s) => s.trim().toUpperCase());
      let hit = null;
      const walk = (n) => {
        for (const ch of n.children) {
          if (tags.includes(ch.tagName)) { hit = ch; return; }
          walk(ch);
          if (hit) return;
        }
      };
      walk(el);
      return hit;
    },
  };
  return el;
}

function mkAlert({ cls = 'alert-message error', role = null, h4 = '', links = [], rightBtnHref = null, hasForm = false, parent = null }) {
  const attrs = role ? { role } : {};
  const a = mkEl('div', { cls, attrs });
  if (h4) a.appendChild(mkEl('h4', { text: h4 }));
  for (const href of links) a.appendChild(mkEl('a', { attrs: { href } }));
  if (rightBtnHref) {
    const r = mkEl('div', { cls: 'right' });
    r.appendChild(mkEl('a', { cls: 'btn', attrs: { href: rightBtnHref } }));
    a.appendChild(r);
  }
  if (hasForm) a.appendChild(mkEl('input'));
  if (parent) parent.appendChild(a);
  return a;
}

function runPreload({ path, search = '', preStyle = false }) {
  const html = mkEl('html');
  const head = mkEl('head');
  const body = mkEl('body');
  const mc = mkEl('div', { id: 'maincontent' });
  const cont = mkEl('div', { cls: 'container' });
  const hdr = mkEl('header');
  const fill = mkEl('div', { cls: 'fill' });
  const hCont = mkEl('div', { cls: 'container' });
  const view = mkEl('div', { id: 'view' });
  const nos = mkEl('noscript');
  html.appendChild(head);
  html.appendChild(body);
  body.appendChild(hdr);
  hdr.appendChild(fill);
  fill.appendChild(hCont);
  body.appendChild(mc);
  mc.appendChild(cont);
  cont.appendChild(view);
  cont.appendChild(nos);
  if (preStyle) head.appendChild(mkEl('style', { id: 'dd-hide-nopasswd-css' }));

  const posArgon = mkAlert({ cls: 'alert-message error', h4: 'Chưa được cài đặt mật khẩu!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: cont });
  const posBoot = mkAlert({ cls: 'alert-message warning', h4: 'No password set!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: mc });
  const posViNoLink = mkAlert({ cls: 'alert-message error', h4: 'Chưa được cài đặt mật khẩu!', parent: cont });
  const posEnNoLink = mkAlert({ cls: 'alert-message warning', h4: '  No   password set! ', parent: hCont });

  const negFlash = mkAlert({ cls: 'alert-message warning', h4: 'System running in recovery (initramfs) mode.', rightBtnHref: '/cgi-bin/luci/admin/system/flash', parent: mc });
  const negSsh = mkAlert({ cls: 'alert-message warning', h4: 'SSH keys', rightBtnHref: '/cgi-bin/luci/admin/system/admin/sshkeys', parent: cont });
  const negMixed = mkAlert({ cls: 'alert-message warning', h4: 'No password set!', links: ['/cgi-bin/luci/admin/system/flash'], rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: cont });
  const negConflictNoBtn = mkAlert({ cls: 'alert-message warning', h4: 'No password set!', links: ['/cgi-bin/luci/admin/system/flash'], parent: cont });
  const negFade = mkAlert({ cls: 'alert-message fade-in', h4: 'No password set!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: mc });
  const negModal = mkAlert({ cls: 'alert-message modal', h4: 'No password set!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: mc });
  const negDialog = mkAlert({ cls: 'alert-message error', role: 'dialog', h4: 'No password set!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: mc });
  const negForm = mkAlert({ cls: 'alert-message error', h4: 'No password set!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', hasForm: true, parent: cont });
  const negView = mkAlert({ cls: 'alert-message error', h4: 'No password set!', rightBtnHref: '/cgi-bin/luci/admin/system/admin', parent: view });
  const negNos = mkAlert({ cls: 'alert-message error', h4: 'No password set!', parent: nos });

  const required = [];
  const doc = {
    readyState: 'complete',
    documentElement: html,
    head,
    body,
    getElementById: (id) => {
      let hit = null;
      const walk = (n) => { if (n.id === id) { hit = n; return; } for (const ch of n.children) { walk(ch); if (hit) return; } };
      walk(html);
      return hit;
    },
    querySelectorAll: (sel) => (sel === 'header > .fill > .container' ? [hCont] : []),
    createElement: (tag) => mkEl(tag),
    addEventListener: () => {},
  };
  const win = {
    location: { search },
    L: {
      env: { requestpath: path.split('/') },
      require: (m) => { required.push(m); return Promise.resolve(); },
    },
  };
  const modSrc = src.replace(/return baseclass\.extend\(/, 'globalThis.__DD_PRELOAD = (');
  const ctx = { window: win, document: doc, L: win.L, Promise, console, globalThis: {} };
  ctx.globalThis = ctx;
  vm.runInNewContext(modSrc.replace(/\}\);\s*$/, '});'), ctx);
  ctx.__DD_PRELOAD.__init__();
  return {
    html, head, required,
    pos: { posArgon, posBoot, posViNoLink, posEnNoLink },
    neg: { negFlash, negSsh, negMixed, negConflictNoBtn, negFade, negModal, negDialog, negForm, negView, negNos },
  };
}

for (const route of ['admin/status/overview', 'admin/modem/control', 'admin/system/admin', 'admin/network/network']) {
  const r = runPreload({ path: route });
  assert.equal(r.html.classList.contains('dd-show-nopasswd'), false);
  const st = r.head.children.find((c) => c.id === 'dd-hide-nopasswd-css');
  assert.ok(st && st.textContent.includes('html:not(.dd-show-nopasswd) .dd-nopasswd-alert-hidden'), route + ' missing Rule 1');
  assert.ok(st.textContent.includes(':not([role="dialog"])'), route + ' missing role=dialog exclusion');
  assert.ok(st.textContent.includes(':not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *)'), route + ' missing ancestor exclusion');
  assert.ok(st.textContent.includes('a:not([href$="/admin/system/admin"])'), route + ' missing conflicting link exclusion');
  for (const [k, el] of Object.entries(r.pos)) assert.equal(el.classList.contains('dd-nopasswd-alert-hidden'), true, route + ' should hide ' + k);
  for (const [k, el] of Object.entries(r.neg)) assert.equal(el.classList.contains('dd-nopasswd-alert-hidden'), false, route + ' must NOT hide ' + k);
  if (route === 'admin/network/network') assert.deepEqual(r.required, ['doanduy.net_ifaces_clean']);
  else assert.deepEqual(r.required, [], route + ' must not load net_ifaces_clean');
}
const ov = runPreload({ path: 'admin/modem/control', search: '?show_nopasswd=1', preStyle: true });
assert.equal(ov.html.classList.contains('dd-show-nopasswd'), true, 'show_nopasswd=1 must override pre-existing <head> style');
assert.equal(ov.html.classList.contains('dd-show-topchrome'), false, 'show_nopasswd=1 must NOT flip dd-show-topchrome');
assert.equal(ov.head.children.filter((c) => c.id === 'dd-hide-nopasswd-css').length, 1, 'must not duplicate <style id="dd-hide-nopasswd-css">');
assert.ok(ov.head.children.find((c) => c.id === 'dd-hide-nopasswd-css').textContent.includes('dd-show-topchrome'), 'pre-existing v1 <style> must upgrade in place to v2');
for (const q of ['?show_header=1', '?show_topchrome=1']) {
  const oh = runPreload({ path: 'admin/modem/control', search: q, preStyle: true });
  assert.equal(oh.html.classList.contains('dd-show-topchrome'), true, q + ' must set dd-show-topchrome');
  assert.equal(oh.html.classList.contains('dd-show-nopasswd'), false, q + ' must NOT set dd-show-nopasswd');
}
const ob = runPreload({ path: 'admin/modem/control', search: '?show_header=1&show_nopasswd=1', preStyle: true });
assert.equal(ob.html.classList.contains('dd-show-topchrome'), true);
assert.equal(ob.html.classList.contains('dd-show-nopasswd'), true);
console.log('[PASS] r267 global LuCI preload no-password banner & Argon top-chrome checks passed.');
NODEEOF_R267
fi

# r238: hidden backhaul AP migration, directed discovery, explicit Pair-only & fail-closed yield helper
grep -q 'set mesh_backhaul_ap.hidden=1' "$auto_mesh"
if grep -q 'set mesh_backhaul_ap.hidden=0' "$auto_mesh"; then
  echo "r238 FAIL: found mesh_backhaul_ap.hidden=0" >&2; exit 1
fi
grep -q '_mesh_should_probe_existing_master' "$auto_mesh"
grep -q '_mesh_try_yield_to_existing_master' "$auto_mesh"
grep -q 'SiteSurvey="$_target_ssid"' "$auto_mesh"
grep -q 'scan ssid "$CFG_SSID"' "$auto_mesh"
grep -q 'doanduy_mtwifi_survey.lock' "$auto_mesh"
if grep -q 'flock -w ' "$auto_mesh"; then
  echo "r238 FAIL: non-portable flock -w still present" >&2; exit 1
fi
if sed -n '/^run_daemon() {$/,/^}/p' "$auto_mesh" | grep -q '_mesh_open_join_window'; then
  echo "r238 FAIL: run_daemon must NOT auto-open DOANDUY_MESH_JOIN (ACK #2)" >&2; exit 1
fi
(
  _y238=$(mktemp -d "${TMPDIR:-/tmp}/dd_y238.XXXXXX")
  trap 'rm -rf "$_y238"' EXIT INT TERM
  cat > "$_y238/t.sh" << 'EOF_Y'
set -eu
MESH_UCI="doanduy_mesh"; CFG_ENABLED=1; CFG_MODE=auto; CFG_DONOR_UPLINK=auto
HAD_PEER_FILE="$1/no_had"; PEER_IP_MAP_FILE="$1/peer_map"; CACHE_FILE="$1/status.json"
PENDING_NODE_OP_FILE="$1/no_pend"; DOANDUY_MESH_TEST_ALLOW_YIELD=1
count_live_backhaul_stas() {
  [ "${MOCK_STA_ERR:-0}" = "1" ] && return 1
  printf '%s' "${MOCK_STAS-0}"
}
jsonfilter() {
  [ "${MOCK_JF_ERR:-0}" = "1" ] && return 1
  printf '%s' "${MOCK_AUTH-0}"
}
_mesh_uci_get_committed() {
  case "$2" in
    mesh) [ "${MOCK_UCI_ERR:-0}" = "1" ] && return 1; printf '%s' "mesh" ;;
    mesh.pairing_history) [ "${MOCK_UCI_ERR:-0}" = "1" ] && return 1; printf '%s' "${MOCK_HIST-unpaired}" ;;
    mesh.was_root_master) [ "${MOCK_WRM_ERR:-0}" = "1" ] && return 2; printf '%s' "${MOCK_WRM-0}" ;;
    mesh.paired_peers) printf '%s' "${MOCK_PEERS-}" ;;
    *) return 1 ;;
  esac
}
assert_no_yield() {
  _lbl="$1"
  if _mesh_should_probe_existing_master; then
    echo "r238 FAIL: expected NO yield for $_lbl" >&2; exit 1
  fi
}
assert_yield() {
  _lbl="$1"
  if ! _mesh_should_probe_existing_master; then
    echo "r238 FAIL: expected yield for $_lbl" >&2; exit 1
  fi
}
EOF_Y
  sed -n '/^_mesh_should_probe_existing_master() {$/,/^}$/p' "$auto_mesh" >> "$_y238/t.sh"
  cat >> "$_y238/t.sh" << 'EOF_Y2'
# Affirmative unpaired 0-peer auto router -> MUST probe
MOCK_HIST=unpaired; assert_yield "clean_unpaired"
# Empty pairing_history (without colon fallback!) -> MUST NOT yield
MOCK_HIST=""; assert_no_yield "empty_hist"
MOCK_HIST=unpaired
# Unreadable UCI -> MUST NOT yield
MOCK_UCI_ERR=1; assert_no_yield "uci_err"; MOCK_UCI_ERR=0
# Backend read error on optional flag -> MUST NOT yield
MOCK_WRM_ERR=1; assert_no_yield "wrm_read_err"; MOCK_WRM_ERR=0
# Already paired / saved peers -> MUST NOT yield
MOCK_HIST=paired; assert_no_yield "paired"; MOCK_HIST=unpaired
MOCK_WRM=1; assert_no_yield "was_root_master"; MOCK_WRM=0
MOCK_PEERS="aa:bb:cc:dd:ee:ff"; assert_no_yield "paired_peers"; MOCK_PEERS=""
# Active peer map entry or symlink -> MUST NOT yield
echo "dc:d8:7b:4a:5a:eb|192.168.1.13" > "$1/peer_map"; assert_no_yield "peer_map_entry"; rm -f "$1/peer_map"
ln -s /nonexistent "$1/peer_map"; assert_no_yield "peer_map_symlink"; rm -f "$1/peer_map"
# Live backhaul STA / error / non-numeric -> MUST NOT yield
MOCK_STAS=1; assert_no_yield "live_sta"; MOCK_STAS=0
MOCK_STAS="bad"; assert_no_yield "non_numeric_sta"; MOCK_STAS=0
MOCK_STA_ERR=1; assert_no_yield "sta_err"; MOCK_STA_ERR=0
# Corrupt status.json / authorized peer -> MUST NOT yield
echo '{"authorized_peer_count":1}' > "$1/status.json"
MOCK_AUTH=1; assert_no_yield "auth_peer"; MOCK_AUTH=0
MOCK_JF_ERR=1; assert_no_yield "corrupt_status_json"; MOCK_JF_ERR=0
rm -f "$1/status.json"
# Locked controller -> MUST NOT yield
CFG_MODE=controller; assert_no_yield "locked_controller"; CFG_MODE=auto
# Also verify _mesh_try_yield_to_existing_master yields ONLY on verified onboarding
cat > "$1/try_y.sh" << 'EOF_TY'
set -eu
YIELD_PROBE_TS_FILE="$1/yts"; DOANDUY_MESH_TEST_NO_JITTER=1; TY_RES="$1/res"
PAIR_UNTIL_FILE="$1/pu"; SCAN_MISS_FILE="$1/sm"; NUDGE_DONE_FILE="$1/nd"
LOST_TS_FILE="$1/lt"; CTRL_LOST_TS_FILE="$1/clt"
WIRED_MESH_DEV="eth0"; WIRED_MESH_GW="192.168.1.1"; WIRED_MESH_TIER="1"
FOUND_MESH_SSID="DOANDUY_MESH"; FOUND_MESH_CHAN="36"; FOUND_MESH_BSSID="dc:d8:7b:54:8c:d4"
FOUND_MESH_RADIO="radio0"; FOUND_MESH_TIER="1"
mono_now() { echo 100; }
is_epoch_current() { return 0; }
log_mesh() { :; }
get_mesh_cfg() { :; }
probe_wired_mesh_upstream() { return 1; }
_mesh_try_join_onboarding() { [ "${MOCK_JOIN_OK:-0}" = "1" ]; }
scan_for_master_mesh() { [ "${MOCK_SCAN_OK:-0}" = "1" ]; }
apply_node_role() { echo "YIELDED_NODE" > "$TY_RES"; return 0; }
EOF_TY
EOF_Y2
  busybox ash "$_y238/t.sh" "$_y238"
  sed -n '/^_mesh_try_yield_to_existing_master() {$/,/^}$/p' "$auto_mesh" >> "$_y238/try_y.sh"
  cat >> "$_y238/try_y.sh" << 'EOF_TY2'
MOCK_JOIN_OK=0; MOCK_SCAN_OK=1
if _mesh_try_yield_to_existing_master 1; then echo "r238 FAIL: yielded without JOIN" >&2; exit 1; fi
rm -f "$1/yts"
MOCK_JOIN_OK=1; MOCK_SCAN_OK=1
if ! _mesh_try_yield_to_existing_master 1; then echo "r238 FAIL: did not yield with JOIN" >&2; exit 1; fi
grep -q '^YIELDED_NODE$' "$1/res"
EOF_TY2
  busybox ash "$_y238/try_y.sh" "$_y238"
)
echo "r238 Auto-Mesh hidden backhaul, directed scan & 2-modem yield checks passed."

# r239 regression checks:
# 1) Hidden _R relay scan on mt_wifi when CFG_PREFER_RELAY=1 or Tier-1 RSSI < -75 dBm
grep -q '_need_rel_scan' "$auto_mesh"
grep -q 'CFG_PREFER_RELAY.*= "1"' "$auto_mesh"
# 2) ath11k onboarding duplicate backhaul teardown + bounded retry + rollback
grep -q 'dd_mesh_obap' "$auto_mesh"
# 3) CN/100 invalid DFS radio channel heal -> 149/36
grep -q '"\$_cc" = "CN" \] && \[ "\$cur_c" = "100"' "$auto_mesh"
# 4) l2_rescue_dhcp disables local DHCP BEFORE re-attaching dd_l2_tun
grep -q 'tam hoan gan lai dd_l2_tun tranh dual-DHCP' "$auto_mesh"
# 5) Temp Master rehydrate on reconcile
grep -q 'temp_master_active.*reconcile_once' "$auto_mesh" || grep -A2 'temp_master_active 2>/dev/null' "$auto_mesh" | grep -q 'reconcile_once'
# 6) Button atomic unmesh lock (flock-based, no age-breaking race)
grep -q 'UNMESH_LOCK_FILE' "$btn_sh"
grep -q 'flock -n 9' "$btn_sh"
# 7) mesh_join emits mesh_channel
grep -q '"mesh_channel"' "$mesh_join"
# 8) Concurrent execution check: two simultaneous button_unmesh triggers (timeout + released SEEN=11 with NO timeout flag) invoke button_unmesh EXACTLY ONCE
(
  _b239=$(mktemp -d)
  trap 'rm -rf "$_b239"' EXIT
  sed -e "s|/tmp/doanduy_mesh_btn_timeout|$_b239/timeout|g" \
      -e "s|/tmp/doanduy_mesh_btn_ts|$_b239/ts|g" \
      -e "s|/var/lock/doanduy_mesh_btn_unmesh.lock|$_b239/unmesh.lock|g" \
      -e "s|/usr/bin/auto_mesh|$_b239/mock_am|g" \
      "$btn_sh" > "$_b239/btn.sh"
  chmod +x "$_b239/btn.sh"
  printf '#!/bin/sh\necho "$*" >> "%s/calls"\nsleep 1\n' "$_b239" > "$_b239/mock_am"
  chmod +x "$_b239/mock_am"
  ( ACTION=released SEEN=11 sh "$_b239/btn.sh" ) &
  ( ACTION=released SEEN=11 sh "$_b239/btn.sh" ) &
  wait
  sleep 2
  [ "$(grep -cx 'button_unmesh' "$_b239/calls" 2>/dev/null || echo 0)" -eq 1 ]
)
# 8b) Live execution check: onboarding duplicate AP disables (not deletes), restores disabled state on scan fail, and respects epoch change
(
  _o239=$(mktemp -d)
  trap 'rm -rf "$_o239"' EXIT
  cat > "$_o239/t.sh" << 'EOF_O239'
set -eu
TDIR="$1"
YIELD_PROBE_TS_FILE="$TDIR/yts"; DOANDUY_MESH_TEST_NO_JITTER=1
PAIR_UNTIL_FILE="$TDIR/pu"; SCAN_MISS_FILE="$TDIR/sm"; NUDGE_DONE_FILE="$TDIR/nd"
LOST_TS_FILE="$TDIR/lt"; CTRL_LOST_TS_FILE="$TDIR/clt"
mono_now() { echo 100; }
is_epoch_current() { [ "${MOCK_EP_OK:-1}" = "1" ]; }
log_mesh() { :; }
get_mesh_cfg() { :; }
probe_wired_mesh_upstream() { return 1; }
_mesh_try_join_onboarding() { return 0; }
scan_for_master_mesh() { return 1; }
_mesh_uci_get_committed() {
  case "$2" in
    mesh_backhaul_ap) echo "wifi-iface" ;;
    mesh_backhaul_ap.disabled)
      if [ "${MOCK_AP_STATE:-unset}" = "1" ]; then echo "1"
      elif [ "${MOCK_PREV_DIS:-unset}" = "unset" ]; then return 1
      else echo "$MOCK_PREV_DIS"; fi ;;
  esac
}
_mesh_uci_apply_isolated() {
  cat "$2" >> "$TDIR/ops"
  grep -q 'mesh_backhaul_ap.disabled=1' "$2" && MOCK_AP_STATE=1
  grep -q 'delete mesh_backhaul_ap.disabled' "$2" && MOCK_AP_STATE=unset
  return "${MOCK_APPLY_RC:-0}"
}
safe_wifi_reload_sync() { echo "reload" >> "$TDIR/reloads"; return "${MOCK_RELOAD_RC:-0}"; }
apply_node_role() { echo "node" >> "$TDIR/roles"; return 0; }
apply_controller_role() { echo "ctrl" >> "$TDIR/roles"; return 0; }
EOF_O239
  sed -n '/^_mesh_try_yield_to_existing_master() {$/,/^}$/p' "$auto_mesh" >> "$_o239/t.sh"
  cat >> "$_o239/t.sh" << 'EOF_O239B'
# Scan fails -> disables then deletes disabled flag (restores unset), NEVER calls apply_controller_role
MOCK_AP_STATE=unset
if _mesh_try_yield_to_existing_master 1; then exit 1; fi
grep -qx 'set mesh_backhaul_ap.disabled=1' "$TDIR/ops"
grep -qx 'delete mesh_backhaul_ap.disabled' "$TDIR/ops"
[ "$MOCK_AP_STATE" = "unset" ]
[ ! -e "$TDIR/roles" ]
# Reload fails -> STILL rolls back disabled=1 (since UCI commit succeeded before reload!) & never calls apply_controller_role
: > "$TDIR/ops"; : > "$TDIR/reloads"; rm -f "$TDIR/yts"; MOCK_AP_STATE=unset
MOCK_RELOAD_RC=1
if _mesh_try_yield_to_existing_master 1; then exit 1; fi
grep -qx 'set mesh_backhaul_ap.disabled=1' "$TDIR/ops"
grep -qx 'delete mesh_backhaul_ap.disabled' "$TDIR/ops"
[ "$MOCK_AP_STATE" = "unset" ]
[ ! -e "$TDIR/roles" ]
# Epoch changed -> refuses to proceed
rm -f "$TDIR/yts"; : > "$TDIR/ops"
MOCK_RELOAD_RC=0; MOCK_EP_OK=0
if _mesh_try_yield_to_existing_master 1; then exit 1; fi
[ ! -s "$TDIR/ops" ]
EOF_O239B
  busybox ash "$_o239/t.sh" "$_o239"
)
# 8c) Behavioral check: l2_rescue_dhcp fails closed on missing conf / active LAN dhcp-range / unattached tunnel, passes DNS-only + UP br-lan tunnel
(
  _l2_239=$(mktemp -d)
  trap 'rm -rf "$_l2_239"' EXIT
  printf 'run_l2_blk() {\n' > "$_l2_239/blk.sh"
  awk '
    /if \[ -f "\$\{FLAT_L2_RESCUE_FLAG/ { on=1 }
    on { print }
    on && /^\t\t\t\tfi$/ { exit }
  ' "$auto_mesh" >> "$_l2_239/blk.sh"
  printf '[ "${_l2_keep_lost:-0}" = "1" ] || rm -f "$LOST_TS_FILE"\n}\n' >> "$_l2_239/blk.sh"
  [ -s "$_l2_239/blk.sh" ]
  busybox ash -n "$_l2_239/blk.sh"
  cat > "$_l2_239/t.sh" << 'EOF_L2T'
set -eu
TDIR="$1"
FLAT_L2_RESCUE_FLAG="$TDIR/rescue_flag"
LOST_TS_FILE="$TDIR/lost"
TEMP_MASTER_FLAG="$TDIR/tm_flag"
MESH_SYS_NET="$TDIR/sysnet"
FLAT_L2_NODE_TUN="dd_l2_tun"
DOANDUY_DNSMASQ_INIT="$TDIR/mock_dm"
DOANDUY_DNSMASQ_CONF_GLOB="$TDIR/dm_conf/*"
mkdir -p "$TDIR/dm_conf" "$MESH_SYS_NET/br-lan"
printf '#!/bin/sh\n[ "$1" = "running" ] && exit "${MOCK_DM_RUN:-0}"\nexit 0\n' > "$DOANDUY_DNSMASQ_INIT"
chmod +x "$DOANDUY_DNSMASQ_INIT"
sync_node_services() { return "${MOCK_SYNC_RC:-0}"; }
my_epoch=1
is_epoch_current() { [ "${MOCK_EPOCH_OK:-1}" = "1" ]; }
_mesh_is_l2_mode_active() { [ "${MOCK_L2:-1}" = "1" ]; }
with_dnsmasq_lock() {
  (
    if [ "${MOCK_DM_ACTIVE_IN_LOCK:-0}" = "1" ]; then
      export MOCK_DM_RUN=0
      printf 'dhcp-range=192.168.1.200,192.168.1.240,2m\n' > "$TDIR/dm_conf/dnsmasq.conf.cfg"
    fi
    "$@"
  )
}
_mesh_uci_get_committed() { echo "${MOCK_DHCP_IGNORE:-0}"; }
_mesh_ensure_node_l2_tunnel() {
  echo "called:reattach=${MESH_ALLOW_RESCUE_REATTACH:-0}" >> "$TDIR/tun_calls"
  if [ ! -f "$FLAT_L2_RESCUE_FLAG" ] || [ "${MESH_ALLOW_RESCUE_REATTACH:-0}" = "1" ]; then
    [ "${MOCK_TUN_ATTACH:-1}" = "1" ] && ln -sfn "$MESH_SYS_NET/br-lan" "$MESH_SYS_NET/dd_l2_tun/master"
  fi
  return "${MOCK_TUN_RC:-0}"
}
_mesh_kick_stale_ap_clients() { :; }
uci() {
  case "$*" in
    *network.lan.ipaddr*) echo "${MOCK_LAN_IP:-192.168.1.10/24}" ;;
    *network.lan.netmask*) echo "${MOCK_LAN_MASK:-}" ;;
    *) echo "192.168.1.10" ;;
  esac
}
log_mesh() { echo "$*" >> "$TDIR/log"; }
. "$TDIR/blk.sh"
run_case() {
  : > "$FLAT_L2_RESCUE_FLAG"; : > "$TDIR/log"; : > "$TDIR/tun_calls"
  run_l2_blk
}
# Pre-create UP tunnel attached to br-lan so Cases 1-2 prove the DHCP guard blocks _mesh_ensure_node_l2_tunnel itself!
mkdir -p "$MESH_SYS_NET/dd_l2_tun"; echo "0x1003" > "$MESH_SYS_NET/dd_l2_tun/flags"
ln -sfn "$MESH_SYS_NET/br-lan" "$MESH_SYS_NET/dd_l2_tun/master"
# Case 1: dnsmasq running but NO config file -> fail-closed (keeps flag, tunnel NOT called!)
MOCK_DM_RUN=0; rm -f "$TDIR/dm_conf/"*
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
# Case 2a: active LAN dhcp-range (set:lan, plain lan, untagged, guest/mesh_join overlapping /24) -> fail-closed!
echo "dhcp-range=set:lan,192.168.1.200,192.168.1.240,2m" > "$TDIR/dm_conf/dnsmasq.conf.main"
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
echo "dhcp-range=lan,192.168.1.200,192.168.1.240,2m" > "$TDIR/dm_conf/dnsmasq.conf.main"
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
echo "dhcp-range=192.168.1.200,192.168.1.240,2m" > "$TDIR/dm_conf/dnsmasq.conf.main"
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
echo "dhcp-range=set:guest,192.168.1.200,192.168.1.240,2m" > "$TDIR/dm_conf/dnsmasq.conf.main"
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
echo "dhcp-range=set:mesh_join,192.168.1.200,192.168.1.240,2m" > "$TDIR/dm_conf/dnsmasq.conf.main"
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
# Case 2b: /16 LAN makes 192.168.99.x overlap LAN -> fail-closed; missing netmask/CIDR -> fail-closed!
echo "dhcp-range=set:guest,192.168.99.10,192.168.99.50,12h" > "$TDIR/dm_conf/dnsmasq.conf.main"
MOCK_LAN_IP="192.168.1.10/16" run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
MOCK_LAN_IP="192.168.1.10" MOCK_LAN_MASK="" run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
# Case 2c: multi-instance (1 DNS-only + 1 broken symlink config) -> fail-closed!
echo "port=53" > "$TDIR/dm_conf/dnsmasq.conf.main"
ln -sfn "$TDIR/missing_conf" "$TDIR/dm_conf/dnsmasq.conf.second"
run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
rm -f "$TDIR/dm_conf/dnsmasq.conf.second"
# Case 3: DNS-only conf, tunnel exists and mock refuses to attach -> tunnel called with reattach=1, keeps flag!
rm -f "$MESH_SYS_NET/dd_l2_tun/master"
MOCK_TUN_ATTACH=0 run_case; [ -f "$FLAT_L2_RESCUE_FLAG" ]; grep -qx 'called:reattach=1' "$TDIR/tun_calls"
# Case 4: DNS-only conf + explicit non-LAN guest/mesh_join ranges on distinct subnets, tunnel UP AND master=br-lan -> removes flag!
printf 'port=53\ndhcp-range=set:mesh_join,192.168.252.10,192.168.252.20,2m\ndhcp-range=set:guest,192.168.99.10,192.168.99.50,12h\n' > "$TDIR/dm_conf/dnsmasq.conf.main"
ln -sfn "$MESH_SYS_NET/br-lan" "$MESH_SYS_NET/dd_l2_tun/master"
MOCK_LAN_IP="192.168.1.10" MOCK_LAN_MASK="255.255.255.0" run_case; [ ! -e "$FLAT_L2_RESCUE_FLAG" ]; grep -qx 'called:reattach=1' "$TDIR/tun_calls"
# Case 5 (r240 live P0 regression): UCI dhcp.lan.ignore=0 (left by rescue DHCP!) + dnsmasq stopped + tunnel initially nomaster -> MUST reattach with MESH_ALLOW_RESCUE_REATTACH=1 and clear flag!
rm -f "$MESH_SYS_NET/dd_l2_tun/master"
MOCK_DHCP_IGNORE=0 MOCK_DM_RUN=1 MOCK_TUN_ATTACH=1 run_case
[ ! -e "$FLAT_L2_RESCUE_FLAG" ]
grep -qx 'called:reattach=1' "$TDIR/tun_calls"
[ -e "$MESH_SYS_NET/dd_l2_tun/master" ]
# Case 6 (Codex r240 P1): missing init script OR init running rc=2 -> fail-closed (unverified dnsmasq state!)
_orig_dmi="$DOANDUY_DNSMASQ_INIT"
DOANDUY_DNSMASQ_INIT="$TDIR/no_such_init" run_case
[ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
DOANDUY_DNSMASQ_INIT="$_orig_dmi"
MOCK_DM_RUN=2 run_case
[ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]
# Case 7 (Codex r240 Spot C P1): LOST_TS_FILE >=10s -> does NOT kick & keeps LOST_TS_FILE when unattached; DOES kick & removes LOST_TS_FILE without manual reset when UP + master=br-lan
rm -f "$FLAT_L2_RESCUE_FLAG"
_mesh_kick_stale_ap_clients() { echo "kicked" >> "$TDIR/kicks"; }
NODE_PAUSED_FLAG="$TDIR/np"; : > "$NODE_PAUSED_FLAG"
NODE_SVC_MODE_FILE="$TDIR/sm"; echo "l2_node" > "$NODE_SVC_MODE_FILE"
LOST_TS_FILE="$TDIR/lost"; echo "10" > "$LOST_TS_FILE"
now_s=30
rm -f "$MESH_SYS_NET/dd_l2_tun/master" "$TDIR/kicks" "$TDIR/tun_calls"
MOCK_TUN_ATTACH=0 run_l2_blk
[ ! -s "$TDIR/kicks" ]; [ -f "$LOST_TS_FILE" ]
rm -f "$TDIR/kicks" "$TDIR/tun_calls"
MOCK_TUN_ATTACH=1 run_l2_blk
[ -s "$TDIR/kicks" ]; [ ! -e "$LOST_TS_FILE" ]
# Case 8 (Codex r242 round-3 P1 #1): DHCP becomes active during lock acquisition -> NO reattachment, rescue flag preserved!
rm -f "$MESH_SYS_NET/dd_l2_tun/master" "$TDIR/kicks" "$TDIR/tun_calls" "$TDIR/dm_conf"/*
: > "$FLAT_L2_RESCUE_FLAG"
MOCK_DM_RUN=1 MOCK_DM_ACTIVE_IN_LOCK=1 MOCK_TUN_ATTACH=1 run_l2_blk
[ -f "$FLAT_L2_RESCUE_FLAG" ]; [ ! -s "$TDIR/tun_calls" ]; [ ! -e "$MESH_SYS_NET/dd_l2_tun/master" ]
unset MOCK_DM_ACTIVE_IN_LOCK
# Case 9 (Codex r242 round-4 P1 #1): Successful reattach inside subshell lock MUST kick clients exactly once!
rm -f "$MESH_SYS_NET/dd_l2_tun/master" "$TDIR/kicks" "$TDIR/tun_calls" "$TDIR/dm_conf"/*
: > "$FLAT_L2_RESCUE_FLAG"
MOCK_DM_RUN=1 MOCK_TUN_ATTACH=1 run_l2_blk
[ ! -e "$FLAT_L2_RESCUE_FLAG" ]; [ "$(wc -l < "$TDIR/kicks")" -eq 1 ]
EOF_L2T
  busybox ash "$_l2_239/t.sh" "$_l2_239"
)
# 8d) Static guard: _td_cur never writes symlink-unsafe redirect to /tmp/doanduy_mesh_tier_depth
! sed -n '8298,8335p' "$auto_mesh" | grep -q '> /tmp/doanduy_mesh_tier_depth'
# 8e) Real Temp Master rehydrate block test: /tmp wiped, CFG_MODE=node, temp_master_active=1
(
  _tm239=$(mktemp -d)
  trap 'rm -rf "$_tm239"' EXIT
  printf 'run_tm_blk() {\n' > "$_tm239/blk.sh"
  awk '
    /# 0\. Master Tạm Thời/ { on=1; next }
    on { print }
    on && /^[[:space:]]*fi$/ { exit }
  ' "$auto_mesh" >> "$_tm239/blk.sh"
  printf '}\n' >> "$_tm239/blk.sh"
  [ -s "$_tm239/blk.sh" ]
  busybox ash -n "$_tm239/blk.sh"
  cat > "$_tm239/t.sh" << 'EOF_TM239'
set -eu
TDIR="$1"
TEMP_MASTER_FLAG="$TDIR/tm_flag"
MESH_UCI="doanduy_mesh"
CFG_MODE="node"
cur_role="controller"
rm -f "$TEMP_MASTER_FLAG"
_mesh_uci_get_committed() {
  case "$2" in
    mesh.temp_master_active) echo "1" ;;
    mesh.orig_master_bssid) echo "AA:BB:CC:DD:EE:01" ;;
    *) return 1 ;;
  esac
}
. "$TDIR/blk.sh"
run_tm_blk
[ -f "$TEMP_MASTER_FLAG" ]
grep -q '^AA:BB:CC:DD:EE:01|0$' "$TEMP_MASTER_FLAG"
EOF_TM239
  busybox ash "$_tm239/t.sh" "$_tm239"
)
# 9) Live execution check: mt_wifi hidden _R scan runs when Tier-1 RSSI is -82 dBm or CFG_PREFER_RELAY=1
(
  _s239=$(mktemp -d)
  trap 'rm -rf "$_s239"' EXIT
  cat > "$_s239/t.sh" << 'EOF_S239'
set -eu
TDIR="$1"
CFG_SSID="DOANDUY_MESH"; LEGACY_MESH_SSID="SysMesh_Athena"; CFG_PREFER_RELAY=1
MESH_SCAN_NO_DDSCAN=1; MESH_SCAN_TIER1_ONLY=0
FOUND_MESH_SSID=""; FOUND_MESH_CHAN=""; FOUND_MESH_BSSID=""; FOUND_MESH_RADIO=""; FOUND_MESH_SIG=""; FOUND_MESH_TIER=""
get_all_local_macs() { echo ",00:00:00:00:00:01,"; }
_mesh_mono_uptime_int() { echo 100; }
_mesh_all_scan_ifaces() { echo "ra0"; }
get_radio_ifname() { echo "ra0"; }
get_radio_for_ifname() { echo "radio0"; }
_mesh_radio_drv_type() { echo "mtwifi"; }
uci() {
  case "$*" in
    "show wireless") echo "wireless.radio0=wifi-device" ;;
    "-q get wireless.radio0.disabled") echo "0" ;;
    "-q get wireless.radio0.band") echo "5g" ;;
  esac
}
_mesh_scan_wifi_raw() {
  echo "$2" >> "$TDIR/scans"
  if [ "$2" = "DOANDUY_MESH" ]; then
    printf 'Cell 01 - Address: AA:BB:CC:DD:EE:01\n\tESSID: "DOANDUY_MESH"\n\tChannel: 36\n\tSignal: -82 dBm\n'
  elif [ "$2" = "DOANDUY_MESH_R" ]; then
    printf 'Cell 02 - Address: AA:BB:CC:DD:EE:02\n\tESSID: "DOANDUY_MESH_R"\n\tChannel: 149\n\tSignal: -52 dBm\n'
  fi
}
EOF_S239
  sed -n '/^scan_for_master_mesh() {$/,/^}$/p' "$auto_mesh" >> "$_s239/t.sh"
  cat >> "$_s239/t.sh" << 'EOF_S239B'
scan_for_master_mesh
grep -qx 'DOANDUY_MESH_R' "$TDIR/scans"
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH_R" ]
[ "$FOUND_MESH_TIER" = "2" ]
# Also when CFG_PREFER_RELAY=0 and Tier-1 RSSI is -82 dBm (< -75 dBm), MUST still scan _R!
: > "$TDIR/scans"; CFG_PREFER_RELAY=0
scan_for_master_mesh
grep -qx 'DOANDUY_MESH_R' "$TDIR/scans"
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH_R" ]
EOF_S239B
  busybox ash "$_s239/t.sh" "$_s239"
)
# 10) r241 M08 mtwifi recovery quiesce, single-pass live Tier-1, L2 >30s atomic fallback, & _dp_unrel hysteresis
(
  _r241=$(mktemp -d)
  trap 'rm -rf "$_r241"' EXIT
  # 10a) _mesh_mtwifi_resolve_recovery_apcli + single-session quiesce + partial fail restore + SIGTERM + missing flock
  cat > "$_r241/t10a.sh" << 'EOF_10A'
set -eu
TDIR="$1"
MESH_SYS_NET="$TDIR/sys"
MESH_MTWIFI_SURVEY_LOCK="$TDIR/survey.lock"
MESH_APCLI_RESTORE_PENDING_FILE="$TDIR/apcli_restore.pending"
CFG_SSID="DOANDUY_MESH"; LEGACY_MESH_SSID="SysMesh_Athena"; CFG_PREFER_RELAY=1
MESH_SCAN_NO_DDSCAN=1; MESH_SCAN_TIER1_ONLY=0
FOUND_MESH_SSID=""; FOUND_MESH_CHAN=""; FOUND_MESH_BSSID=""; FOUND_MESH_RADIO=""; FOUND_MESH_SIG=""; FOUND_MESH_TIER=""
get_all_local_macs() { echo ",00:00:00:00:00:01,"; }
_mesh_mono_uptime_int() { echo 200; }
_mesh_all_scan_ifaces() { echo "${MOCK_IFACES:-rax0}"; }
get_radio_ifname() {
  case "${1:-}" in
    radio0) echo "ra0" ;;
    *) echo "rax0" ;;
  esac
}
get_radio_for_ifname() {
  case "${1:-}" in
    ra0|apcli0) echo "radio0" ;;
    *) echo "MT7981_1_2" ;;
  esac
}
_mesh_radio_drv_type() { echo "mtwifi"; }
_mesh_parse_wifi_bssid() { grep -oE '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' | head -n 1 || true; }
log_mesh() { echo "$*" >> "$TDIR/mesh.log"; }
iw() { echo "iw:$*" >> "$TDIR/iw.log"; return 1; }
uci() {
  case "$*" in
    "show wireless")
      if [ "${MOCK_TWO_RADIOS:-0}" = "1" ]; then
        printf 'wireless.MT7981_1_2=wifi-device\nwireless.radio0=wifi-device\n'
      else
        echo "wireless.MT7981_1_2=wifi-device"
      fi ;;
    "-q get wireless.radio0.disabled") echo "0" ;;
    "-q get wireless.radio0.band") echo "2g" ;;
    "-q get wireless.MT7981_1_2.disabled") echo "0" ;;
    "-q get wireless.MT7981_1_2.band") echo "5g" ;;
  esac
}
_mesh_uci_get_committed() {
  case "$2" in
    mesh_sta) echo "wifi-iface" ;;
    mesh_sta.disabled) echo "0" ;;
    mesh_sta.device) echo "MT7981_1_2" ;;
    *) echo "" ;;
  esac
}
iwconfig() {
  [ "${MOCK_IWC_FAIL:-0}" = "1" ] && return 1
  if [ "${MOCK_ASSOC:-0}" = "1" ]; then
    echo "apclix0  ESSID:\"DOANDUY_MESH\"  Access Point: AA:BB:CC:DD:EE:01"
  else
    echo "apclix0  ESSID:\"\"  Access Point: Not-Associated"
  fi
}
iwpriv() {
  echo "$*" >> "$TDIR/iwpriv.log"
  case "$*" in
    *"ApCliEnable=0"*) [ "${MOCK_EN0_FAIL:-0}" = "1" ] && return 1 || return 0 ;;
    *"ApCliEnable=1"*) [ "${MOCK_EN1_FAIL:-0}" = "1" ] && return 1 || return 0 ;;
    *"set SiteSurvey="*) [ "${MOCK_SV_FAIL:-0}" = "1" ] && return 1 || return 0 ;;
    *"get_site_survey"*)
      if [ "${1:-}" = "ra0" ] && [ "${MOCK_TWO_RADIOS:-0}" = "1" ]; then
        printf '1  6   DOANDUY_MESH_R  AA:BB:CC:DD:EE:09  WPA2PSK/AES  200  96\n'
        return 0
      fi
      if [ "${MOCK_T1_PRESENT:-1}" = "1" ]; then
        printf '1  36  DOANDUY_MESH    AA:BB:CC:DD:EE:01  WPA2PSK/AES  200  %s\n' "${MOCK_T1_PCT:-80}"
      fi
      if [ "${MOCK_R_PRESENT:-1}" = "1" ]; then
        printf '2  36  DOANDUY_MESH_R  AA:BB:CC:DD:EE:02  WPA2PSK/AES  200  %s\n' "${MOCK_R_PCT:-90}"
      fi
      return 0 ;;
  esac
  return 0
}
flock() {
  [ "${MOCK_NO_FLOCK:-0}" = "1" ] && return 1
  if [ "${MOCK_FLOCK_BUSY_ONCE:-0}" = "1" ]; then
    if [ ! -f "$TDIR/fl_once" ]; then
      : > "$TDIR/fl_once"
      return 1
    fi
  fi
  return 0
}
sleep() {
  if [ "${MOCK_ASSOC_ON_SLEEP:-0}" = "1" ] && [ -f "$TDIR/fl_once" ]; then
    MOCK_ASSOC=1
  fi
  return 0
}
mkdir -p "$MESH_SYS_NET/rax0" "$MESH_SYS_NET/ra0" "$MESH_SYS_NET/apclix0" "$MESH_SYS_NET/apcli0"
echo "0x1003" > "$MESH_SYS_NET/rax0/flags"
echo "0x1003" > "$MESH_SYS_NET/ra0/flags"
echo "0x1003" > "$MESH_SYS_NET/apclix0/flags"
echo "0x1003" > "$MESH_SYS_NET/apcli0/flags"
echo "0" > "$MESH_SYS_NET/apclix0/carrier"
echo "0" > "$MESH_SYS_NET/apcli0/carrier"
echo "down" > "$MESH_SYS_NET/apclix0/operstate"
echo "down" > "$MESH_SYS_NET/apcli0/operstate"
EOF_10A
  sed -n '/^_mesh_mtwifi_resolve_recovery_apcli() {$/,/^}$/p' "$auto_mesh" >> "$_r241/t10a.sh"
  sed -n '/^_mesh_mtwifi_apcli_restore_allowed() {$/,/^}$/p' "$auto_mesh" >> "$_r241/t10a.sh"
  sed -n '/^_mesh_scan_wifi_raw() {$/,/^_mesh_try_join_onboarding() {$/p' "$auto_mesh" | sed '$d' >> "$_r241/t10a.sh"
  sed -n '/^scan_for_master_mesh() {$/,/^}$/p' "$auto_mesh" >> "$_r241/t10a.sh"
  cat >> "$_r241/t10a.sh" << 'EOF_10AB'
# 1) Associated -> MUST NOT resolve/quiesce
MOCK_ASSOC=1
if _mesh_mtwifi_resolve_recovery_apcli rax0 >/dev/null; then exit 1; fi
# 2) carrier=1 -> MUST NOT resolve/quiesce
MOCK_ASSOC=0; echo "1" > "$MESH_SYS_NET/apclix0/carrier"
if _mesh_mtwifi_resolve_recovery_apcli rax0 >/dev/null; then exit 1; fi
echo "0" > "$MESH_SYS_NET/apclix0/carrier"
# 3) iwconfig fails (unknown state) -> MUST NOT resolve/quiesce
MOCK_IWC_FAIL=1
if _mesh_mtwifi_resolve_recovery_apcli rax0 >/dev/null; then exit 1; fi
MOCK_IWC_FAIL=0
# 4) Non-recovery call -> MUST NOT disable ApCli
: > "$TDIR/iwpriv.log"
MESH_MTWIFI_RECOVERY_QUIESCE=0 scan_for_master_mesh
if grep -q 'ApCliEnable=0' "$TDIR/iwpriv.log"; then exit 1; fi
if grep -q 'ApCliAutoConnect=0' "$TDIR/iwpriv.log"; then exit 1; fi
# 5) Recovery + MESH_SCAN_PREFER_LIVE_TIER1=1 with live Tier-1 -> SINGLE survey, chooses DOANDUY_MESH even with CFG_PREFER_RELAY=1, restores ONCE!
: > "$TDIR/iwpriv.log"
MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH" ]
[ "$FOUND_MESH_TIER" = "1" ]
[ "$(grep -c 'SiteSurvey=' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
# 5b) Codex P1 #4: Primary -82 dBm (pct=36) vs cached Relay -52 dBm (pct=96) across 1 & 2 radios -> Primary MUST win!
: > "$TDIR/iwpriv.log"
MOCK_T1_PCT=36 MOCK_R_PCT=96 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH" ]
[ "$FOUND_MESH_TIER" = "1" ]
: > "$TDIR/iwpriv.log"
MOCK_TWO_RADIOS=1 MOCK_IFACES="ra0 rax0" MOCK_T1_PCT=36 MOCK_R_PCT=96 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH" ]
[ "$FOUND_MESH_TIER" = "1" ]
[ "$FOUND_MESH_RADIO" = "MT7981_1_2" ]
MOCK_TWO_RADIOS=0; MOCK_IFACES="rax0"; MOCK_T1_PCT=80; MOCK_R_PCT=90
# 6) Recovery + Tier-1 absent -> falls through to _R in SAME quiesce session (1 disable, 1 restore, 2 surveys)!
: > "$TDIR/iwpriv.log"
MOCK_T1_PRESENT=0 MOCK_R_PRESENT=1 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH_R" ]
[ "$FOUND_MESH_TIER" = "2" ]
[ "$(grep -c 'SiteSurvey=' "$TDIR/iwpriv.log")" -eq 2 ]
[ "$(grep -c 'ApCliAutoConnect=0' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
# 6b) Codex P1 #1: Association changes while waiting for flock -> MUST NOT disable ApCli!
: > "$TDIR/iwpriv.log"; rm -f "$TDIR/fl_once"
MOCK_T1_PRESENT=1 MOCK_ASSOC=0 MOCK_FLOCK_BUSY_ONCE=1 MOCK_ASSOC_ON_SLEEP=1 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
if grep -q 'ApCliAutoConnect=0' "$TDIR/iwpriv.log"; then exit 1; fi
if grep -q 'ApCliEnable=0' "$TDIR/iwpriv.log"; then exit 1; fi
MOCK_FLOCK_BUSY_ONCE=0; MOCK_ASSOC_ON_SLEEP=0; MOCK_ASSOC=0
# 7) Partial failure: ApCliAutoConnect=0 succeeds, ApCliEnable=0 fails -> MUST STILL restore once!
: > "$TDIR/iwpriv.log"
MOCK_EN0_FAIL=1 MOCK_T1_PRESENT=1 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
MOCK_EN0_FAIL=0
# 7b) Codex P1 #2: Restore failure retries 3x, logs WARN, keeps pending marker; next call self-heals!
: > "$TDIR/iwpriv.log"; : > "$TDIR/mesh.log"; rm -f "$MESH_APCLI_RESTORE_PENDING_FILE"
MOCK_EN1_FAIL=1 MOCK_T1_PRESENT=1 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 3 ]
grep -q 'WARN:' "$TDIR/mesh.log"
[ -s "$MESH_APCLI_RESTORE_PENDING_FILE" ]
grep -qx 'apclix0' "$MESH_APCLI_RESTORE_PENDING_FILE"
MOCK_EN1_FAIL=0; : > "$TDIR/iwpriv.log"
MESH_MTWIFI_RECOVERY_QUIESCE=0 scan_for_master_mesh
[ ! -e "$MESH_APCLI_RESTORE_PENDING_FILE" ]
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
# 7c) Pending marker held under active survey lock MUST NOT restore; disabled mesh_sta clears marker without re-enabling!
printf 'apclix0\n' > "$MESH_APCLI_RESTORE_PENDING_FILE"
: > "$TDIR/iwpriv.log"
MOCK_NO_FLOCK=1 MESH_MTWIFI_RECOVERY_QUIESCE=0 scan_for_master_mesh || true
[ -s "$MESH_APCLI_RESTORE_PENDING_FILE" ]
if grep -q 'ApCliEnable=1' "$TDIR/iwpriv.log"; then exit 1; fi
MOCK_NO_FLOCK=0
: > "$TDIR/iwpriv.log"
(
  _mesh_uci_get_committed() {
    case "$2" in
      mesh_sta) echo "wifi-iface" ;;
      mesh_sta.disabled) echo "1" ;;
      mesh_sta.device) echo "MT7981_1_2" ;;
      *) echo "" ;;
    esac
  }
  MESH_MTWIFI_RECOVERY_QUIESCE=0 scan_for_master_mesh || true
)
[ ! -e "$MESH_APCLI_RESTORE_PENDING_FILE" ]
if grep -q 'ApCliEnable=1' "$TDIR/iwpriv.log"; then exit 1; fi
# 7d) SIGTERM right during first mutation (ApCliAutoConnect=0) MUST STILL restore once!
: > "$TDIR/iwpriv.log"; : > "$TDIR/iw.log"
_sig7d_rc=0
(
  iwpriv() {
    echo "$*" >> "$TDIR/iwpriv.log"
    case "$*" in
      *"ApCliAutoConnect=0"*)
        read -r _spid _ < /proc/self/stat
        kill -TERM "$_spid" 2>/dev/null || true
        return 0 ;;
    esac
    return 0
  }
  MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh >/dev/null 2>&1
) || _sig7d_rc=$?
[ "$_sig7d_rc" -eq 143 ] || [ "$_sig7d_rc" -eq 130 ]
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
# 7e) mesh_sta disabled mid-survey -> restore MUST skip ApCliEnable=1/AutoConnect=3 and clear pending marker!
: > "$TDIR/iwpriv.log"; rm -f "$TDIR/mid_dis" "$MESH_APCLI_RESTORE_PENDING_FILE"
(
  _mesh_uci_get_committed() {
    case "$2" in
      mesh_sta) echo "wifi-iface" ;;
      mesh_sta.disabled) [ -f "$TDIR/mid_dis" ] && echo "1" || echo "0" ;;
      mesh_sta.device) echo "MT7981_1_2" ;;
      *) echo "" ;;
    esac
  }
  sleep() {
    if [ "${1:-}" = "1" ] && [ "${_MT_SURVEY_LOCK_HELD:-0}" = "1" ]; then
      : > "$TDIR/mid_dis"
    fi
    return 0
  }
  MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh >/dev/null 2>&1 || true
)
[ ! -e "$MESH_APCLI_RESTORE_PENDING_FILE" ]
if grep -q 'ApCliEnable=1' "$TDIR/iwpriv.log"; then exit 1; fi
if grep -q 'ApCliAutoConnect=3' "$TDIR/iwpriv.log"; then exit 1; fi
# 7f) Transient UCI read error (rc=2) during pending recovery & quiesced restore retries 3x, logs WARN, and preserves marker without restoring!
printf 'apclix0\n' > "$MESH_APCLI_RESTORE_PENDING_FILE"
: > "$TDIR/iwpriv.log"
(
  _mesh_uci_get_committed() { return 2; }
  MESH_MTWIFI_RECOVERY_QUIESCE=0 scan_for_master_mesh || true
)
[ -s "$MESH_APCLI_RESTORE_PENDING_FILE" ]
if grep -q 'ApCliEnable=1' "$TDIR/iwpriv.log"; then exit 1; fi
rm -f "$MESH_APCLI_RESTORE_PENDING_FILE"
: > "$TDIR/iwpriv.log"; : > "$TDIR/mesh.log"; rm -f "$TDIR/mid_err"
(
  _mesh_uci_get_committed() {
    [ -f "$TDIR/mid_err" ] && return 2
    case "$2" in
      mesh_sta) echo "wifi-iface" ;;
      mesh_sta.disabled) echo "0" ;;
      mesh_sta.device) echo "MT7981_1_2" ;;
      *) echo "" ;;
    esac
  }
  sleep() {
    if [ "${1:-}" = "1" ] && [ "${_MT_SURVEY_LOCK_HELD:-0}" = "1" ]; then
      : > "$TDIR/mid_err"
    fi
    return 0
  }
  MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh >/dev/null 2>&1 || true
)
[ -s "$MESH_APCLI_RESTORE_PENDING_FILE" ]
grep -q 'WARN:' "$TDIR/mesh.log"
if grep -q 'ApCliEnable=1' "$TDIR/iwpriv.log"; then exit 1; fi
# 7g) Discrepancy: committed lookup returns rc=1 while `uci show wireless` still lists mesh_sta / mesh_sta.device -> MUST return 2 & preserve marker!
printf 'apclix0\n' > "$MESH_APCLI_RESTORE_PENDING_FILE"
(
  uci() {
    case "$*" in
      "show wireless") printf 'wireless.MT7981_1_2=wifi-device\nwireless.mesh_sta=wifi-iface\nwireless.mesh_sta.device=MT7981_1_2\n' ;;
      *) echo "" ;;
    esac
  }
  _mesh_uci_get_committed() { return 1; }
  _drc=0; _mesh_mtwifi_apcli_restore_allowed apclix0 || _drc=$?
  [ "$_drc" -eq 2 ]
)
(
  uci() {
    case "$*" in
      "show wireless") printf 'wireless.MT7981_1_2=wifi-device\nwireless.mesh_sta=wifi-iface\nwireless.mesh_sta.device=MT7981_1_2\n' ;;
      *) echo "" ;;
    esac
  }
  _mesh_uci_get_committed() {
    case "$2" in
      mesh_sta) echo "wifi-iface" ;;
      mesh_sta.device) return 1 ;;
      *) echo "" ;;
    esac
  }
  _drc=0; _mesh_mtwifi_apcli_restore_allowed apclix0 || _drc=$?
  [ "$_drc" -eq 2 ]
)
rm -f "$MESH_APCLI_RESTORE_PENDING_FILE" "$TDIR/mid_err"
# 8) Missing flock -> MUST NOT quiesce ApCli!
: > "$TDIR/iwpriv.log"
command() {
  if [ "${1:-}" = "-v" ] && [ "${2:-}" = "flock" ]; then return 1; fi
  builtin command "$@"
}
if _mesh_mtwifi_resolve_recovery_apcli rax0 >/dev/null; then exit 1; fi
if grep -q 'ApCliAutoConnect=0' "$TDIR/iwpriv.log"; then exit 1; fi
# 9) Survey failure -> restores once!
unset -f command
: > "$TDIR/iwpriv.log"
MOCK_SV_FAIL=1 MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
# 10) Codex P1 #3: 2-radio abort/SIGTERM mid-survey -> restores once, returns 130/143, 0 surveys on 2nd radio, 0 iw fallback!
MOCK_SV_FAIL=0; MOCK_T1_PRESENT=0; MOCK_R_PRESENT=1; MOCK_TWO_RADIOS=1; MOCK_IFACES="rax0 ra0"
: > "$TDIR/iwpriv.log"; : > "$TDIR/iw.log"
_sig10_rc=0
(
  sleep() {
    if [ "${1:-}" = "1" ] && [ "${_MT_SURVEY_LOCK_HELD:-0}" = "1" ]; then
      return 130
    fi
    return 0
  }
  MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh >/dev/null 2>&1
) || _sig10_rc=$?
[ "$_sig10_rc" -eq 130 ]
[ "$(grep -c 'SiteSurvey=' "$TDIR/iwpriv.log")" -eq 1 ]
if grep -q '^ra0 set SiteSurvey=' "$TDIR/iwpriv.log"; then exit 1; fi
if [ -s "$TDIR/iw.log" ]; then exit 1; fi
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
# 10.2: real POSIX SIGTERM delivered to quiesce subshell + survey child without hanging or scanning 2nd radio
: > "$TDIR/iwpriv.log"; : > "$TDIR/iw.log"
_sig102_rc=0
(
  sleep() {
    if [ "${1:-}" = "1" ] && [ "${_MT_SURVEY_LOCK_HELD:-0}" = "1" ]; then
      read -r _spid _ _ _ppid _ < /proc/self/stat
      kill -TERM "$_ppid" "$_spid" 2>/dev/null || true
      command sleep 0.2
      return 143
    fi
    return 0
  }
  MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh >/dev/null 2>&1
) || _sig102_rc=$?
[ "$_sig102_rc" -eq 143 ] || [ "$_sig102_rc" -eq 130 ]
[ "$(grep -c 'SiteSurvey=' "$TDIR/iwpriv.log")" -eq 1 ]
if grep -q '^ra0 set SiteSurvey=' "$TDIR/iwpriv.log"; then exit 1; fi
if [ -s "$TDIR/iw.log" ]; then exit 1; fi
[ "$(grep -c 'ApCliEnable=1' "$TDIR/iwpriv.log")" -eq 1 ]
[ "$(grep -c 'ApCliAutoConnect=3' "$TDIR/iwpriv.log")" -eq 1 ]
MOCK_TWO_RADIOS=0; MOCK_IFACES="rax0"; MOCK_T1_PRESENT=1
EOF_10AB
  busybox ash "$_r241/t10a.sh" "$_r241"

  # 10b) L2 >30s atomic fallback: _R with BSSID, _R without BSSID, commit/reload failure retry, epoch guard, custom/L3/wired guard
  printf 'run_fb_blk() {\n' > "$_r241/fb.sh"
  awk '
    /if \[ "\$_ff_switched" = "0" \] && \[ "\$elapsed" -gt 30 \] && \[ -z "\$wired_up_dev" \] && _mesh_is_l2_mode_active/ { on=1 }
    on { print }
    on && /^\t\t\t\t\tfi$/ { exit }
  ' "$auto_mesh" >> "$_r241/fb.sh"
  printf '}\n' >> "$_r241/fb.sh"
  [ -s "$_r241/fb.sh" ]
  busybox ash -n "$_r241/fb.sh"
  cat > "$_r241/t10b.sh" << 'EOF_10B'
set -eu
TDIR="$1"
CFG_SSID="DOANDUY_MESH"; _ff_switched=0; _switched=0; elapsed=40; now_s=100; wired_up_dev=""; _l2_ugw="172.31.253.1"; up_dev="apclix0"; _l2_ldev="br-lan"; up_gw="192.168.1.1"; my_epoch="1"
mono_now() { echo "$now_s"; }
LOST_TS_FILE="$TDIR/lost"; echo "60" > "$LOST_TS_FILE"
_mesh_is_l2_mode_active() { [ "${MOCK_L2:-1}" = "1" ]; }
is_epoch_current() { [ "${MOCK_EPOCH_OK:-1}" = "1" ]; }
ping() { return 1; }
_ff_probe_up() { ping -c 1 -W 1 -I "${up_dev:-apclix0}" "${_l2_ugw:-172.31.253.1}" >/dev/null 2>&1; }
_mesh_uci_get_committed() {
  case "$2" in
    mesh_sta.bssid) echo "${MOCK_BSS:-}" ;;
    mesh_sta.ssid) echo "${MOCK_SSID:-}" ;;
  esac
}
_mesh_wops_begin() { mktemp "$TDIR/wops.XXXXXX"; }
_mesh_wops_commit() {
  [ "${MOCK_COMMIT_OK:-1}" = "1" ] || return 1
  cat "$1" >> "$TDIR/commits"
  rm -f "$1"
  return 0
}
safe_wifi_reload_sync() {
  echo "reload" >> "$TDIR/reloads"
  [ "${MOCK_RELOAD_OK:-1}" = "1" ]
}
log_mesh() { echo "$*" >> "$TDIR/log"; }
sed "s|/tmp/doanduy_mesh_fb_reload_pending|$TDIR/fb_pend|g; s|/tmp/doanduy_mesh_nudge_ts|$TDIR/nudge_ts|g" "$TDIR/fb.sh" > "$TDIR/fb_run.sh"
. "$TDIR/fb_run.sh"
reset_mocks() { : > "$TDIR/commits"; : > "$TDIR/reloads"; : > "$TDIR/log"; rm -f "$TDIR/fb_pend" "$TDIR/nudge_ts"; }
# Case 1: _R with BSSID -> deletes bssid AND resets ssid=DOANDUY_MESH in 1 batch, reloads sync, keeps LOST_TS_FILE!
reset_mocks; MOCK_SSID="DOANDUY_MESH_R"; MOCK_BSS="AA:BB:CC:DD:EE:02"
run_fb_blk
grep -qx 'delete mesh_sta.bssid' "$TDIR/commits"
grep -qx 'set mesh_sta.ssid=DOANDUY_MESH' "$TDIR/commits"
[ "$(wc -l < "$TDIR/reloads")" -eq 1 ]
[ ! -e "$TDIR/fb_pend" ]
[ -f "$LOST_TS_FILE" ]
# Case 2: _R without BSSID -> still resets ssid=DOANDUY_MESH!
reset_mocks; MOCK_SSID="DOANDUY_MESH_R"; MOCK_BSS=""
run_fb_blk
grep -qx 'set mesh_sta.ssid=DOANDUY_MESH' "$TDIR/commits"
[ "$(wc -l < "$TDIR/reloads")" -eq 1 ]
# Case 3: Reload failure -> keeps _fb_pend, retries reload on next tick WITHOUT rewriting UCI!
reset_mocks; MOCK_SSID="DOANDUY_MESH_R"; MOCK_BSS="AA:BB:CC:DD:EE:02"; MOCK_RELOAD_OK=0
run_fb_blk
[ -f "$TDIR/fb_pend" ]
[ ! -s "$TDIR/nudge_ts" ]
MOCK_SSID="DOANDUY_MESH"; MOCK_BSS=""; MOCK_RELOAD_OK=1; : > "$TDIR/commits"
run_fb_blk
[ ! -s "$TDIR/commits" ]
[ "$(wc -l < "$TDIR/reloads")" -eq 2 ]
[ ! -e "$TDIR/fb_pend" ]
# Case 4: Already clean DOANDUY_MESH with no BSSID -> 0 writes, 0 reloads!
reset_mocks; MOCK_SSID="DOANDUY_MESH"; MOCK_BSS=""
run_fb_blk
[ ! -s "$TDIR/commits" ]; [ ! -s "$TDIR/reloads" ]
# Case 5: Custom SSID with BSSID -> UNTOUCHED (Codex Condition #2)!
reset_mocks; MOCK_SSID="MyCustomUp"; MOCK_BSS="11:22:33:44:55:66"; : > "$TDIR/fb_pend"
run_fb_blk
[ ! -s "$TDIR/commits" ]; [ ! -s "$TDIR/reloads" ]; [ ! -e "$TDIR/fb_pend" ]
# Case 6: L3 mode / wired / stale epoch -> UNTOUCHED!
reset_mocks; MOCK_SSID="DOANDUY_MESH_R"; MOCK_BSS="AA:BB:CC:DD:EE:02"; MOCK_L2=0
run_fb_blk
[ ! -s "$TDIR/commits" ]; [ ! -s "$TDIR/reloads" ]
reset_mocks; MOCK_L2=1; wired_up_dev="eth1"
run_fb_blk
[ ! -s "$TDIR/commits" ]; [ ! -s "$TDIR/reloads" ]
reset_mocks; wired_up_dev=""; MOCK_EPOCH_OK=0
run_fb_blk
[ ! -s "$TDIR/commits" ]; [ ! -s "$TDIR/reloads" ]
# Case 7: Commit failure -> no reload, no _fb_pend!
reset_mocks; MOCK_EPOCH_OK=1; MOCK_COMMIT_OK=0
run_fb_blk
[ ! -s "$TDIR/reloads" ]; [ ! -e "$TDIR/fb_pend" ]
EOF_10B
  busybox ash "$_r241/t10b.sh" "$_r241"

  # 10c) Dynamic Path _dp_unrel hysteresis, 2 consecutive scans, 1->0 bypass survival, & cooldown
  printf 'run_unrel_blk() {\n' > "$_r241/ur.sh"
  awk '
    /elif \[ "\$CFG_PREFER_RELAY" != "1" \] && \[ -n "\$CFG_SSID" \] && \[ "\$_dp_cur_ssid" = "\$\{CFG_SSID\}_R" \]; then/ { on=1; next }
    on && /^\t\t\t\tfi$/ { exit }
    on { print }
  ' "$auto_mesh" >> "$_r241/ur.sh"
  printf '}\n' >> "$_r241/ur.sh"
  [ -s "$_r241/ur.sh" ]
  busybox ash -n "$_r241/ur.sh"
  cat > "$_r241/t10c.sh" << 'EOF_10C'
set -eu
TDIR="$1"
CFG_SSID="DOANDUY_MESH"; CFG_PREFER_RELAY=0; _dp_cur_ssid="DOANDUY_MESH_R"; _dp_cur_bss="AA:BB:CC:DD:EE:02"; my_epoch="1"
_ur_clk=1000
_mesh_mono_uptime_int() { echo "$_ur_clk"; }
is_epoch_current() { return 0; }
log_mesh() { :; }
refresh_status_cache() { :; }
apply_node_role() { echo "$1|$3|$4|$5" >> "$TDIR/roams"; return 0; }
scan_for_master_mesh() {
  [ "${MOCK_SC_OK:-1}" = "1" ] || return 1
  FOUND_MESH_SSID="${MOCK_F_SSID:-DOANDUY_MESH}"
  FOUND_MESH_CHAN="36"
  FOUND_MESH_BSSID="${MOCK_F_BSS:-AA:BB:CC:DD:EE:01}"
  FOUND_MESH_RADIO="MT7981_1_2"
  FOUND_MESH_SIG="${MOCK_F_SIG:--65}"
  FOUND_MESH_TIER="${MOCK_F_TIER:-1}"
  return 0
}
sed "s|/tmp/doanduy_mesh_roam_ts|$TDIR/roam_ts|g; s|/tmp/doanduy_mesh_unrel_bypass|$TDIR/bypass|g; s|/tmp/doanduy_mesh_unrel_cand|$TDIR/cand|g; s|/tmp/doanduy_mesh_unrel_scan_ts|$TDIR/scan_ts|g; s|/tmp/doanduy_mesh_weak_sig_cnt|$TDIR/wcnt|g; s|/tmp/doanduy_mesh_bssid_blacklist|$TDIR/bl|g" "$TDIR/ur.sh" > "$TDIR/ur_run.sh"
. "$TDIR/ur_run.sh"
reset_ur() { rm -f "$TDIR/roams" "$TDIR/roam_ts" "$TDIR/bypass" "$TDIR/cand" "$TDIR/scan_ts" "$TDIR/bl"; : > "$TDIR/roams"; }
# Case 1: Relay -52, Primary -85 or -75 -> STAYS on Relay!
reset_ur; _dp_cur_sig="-52"; MOCK_F_SIG="-85"; run_unrel_blk; [ ! -s "$TDIR/roams" ]; [ ! -e "$TDIR/cand" ]
_ur_clk=1200; MOCK_F_SIG="-75"; run_unrel_blk; [ ! -s "$TDIR/roams" ]; [ ! -e "$TDIR/cand" ]
# Case 2: Relay -68, Primary -65 -> 1st scan sets cand only; 2nd consecutive identical BSSID roams!
reset_ur; _dp_cur_sig="-68"; MOCK_F_SIG="-65"; _ur_clk=1000
run_unrel_blk; [ ! -s "$TDIR/roams" ]; [ -f "$TDIR/cand" ]
_ur_clk=1025; run_unrel_blk; [ "$(wc -l < "$TDIR/roams")" -eq 1 ]; grep -q '^DOANDUY_MESH|AA:BB:CC:DD:EE:01|' "$TDIR/roams"
# Case 3: Interleaved failure resets streak!
reset_ur; _dp_cur_sig="-68"; MOCK_F_SIG="-65"; _ur_clk=1000
run_unrel_blk; [ -f "$TDIR/cand" ]
_ur_clk=1025; MOCK_SC_OK=0; run_unrel_blk; [ ! -e "$TDIR/cand" ]; [ ! -s "$TDIR/roams" ]
_ur_clk=1250; MOCK_SC_OK=1; run_unrel_blk; [ ! -s "$TDIR/roams" ]; [ -f "$TDIR/cand" ]
# Case 4: BSSID change resets streak!
reset_ur; _dp_cur_sig="-68"; MOCK_F_SIG="-65"; MOCK_F_BSS="AA:BB:CC:DD:EE:01"; _ur_clk=1000
run_unrel_blk; [ -f "$TDIR/cand" ]
_ur_clk=1025; MOCK_F_BSS="AA:BB:CC:DD:EE:99"; run_unrel_blk; [ ! -s "$TDIR/roams" ]; grep -q '^AA:BB:CC:DD:EE:99|' "$TDIR/cand"
# Case 5: Active 300s cooldown blocks without bypass; bypass survives BOTH confirmation scans & roams!
reset_ur; echo 950 > "$TDIR/roam_ts"; _dp_cur_sig="-68"; MOCK_F_SIG="-65"; MOCK_F_BSS="AA:BB:CC:DD:EE:01"; _ur_clk=1000
run_unrel_blk; [ ! -e "$TDIR/cand" ]; [ ! -s "$TDIR/roams" ]
: > "$TDIR/bypass"; run_unrel_blk; [ -f "$TDIR/cand" ]; [ -f "$TDIR/bypass" ]; [ ! -s "$TDIR/roams" ]
_ur_clk=1025; run_unrel_blk; [ "$(wc -l < "$TDIR/roams")" -eq 1 ]; [ ! -e "$TDIR/bypass" ]; [ ! -e "$TDIR/cand" ]
# Case 6: Unknown relay RSSI -> requires Primary >= -70 dBm!
reset_ur; _dp_cur_sig=""; MOCK_F_SIG="-72"; _ur_clk=1000
run_unrel_blk; [ ! -e "$TDIR/cand" ]
_ur_clk=1200; MOCK_F_SIG="-69"; run_unrel_blk; [ -f "$TDIR/cand" ]
EOF_10C
  busybox ash "$_r241/t10c.sh" "$_r241"

  # 10d) r242 M08: _mesh_sta_carrier_zero, 5G-first + mt_wifi _ap dedup + Tier-1 strong early-break + 0 iw fallback + rescue DHCP guard-first ordering
  {
    printf 'CFG_SSID="DOANDUY_MESH"\nLEGACY_MESH_SSID="DOANDUY_LEGACY"\nCFG_PREFER_RELAY="1"\n'
    printf 'MESH_SYS_NET="%s/sn10d"\n' "$_r241"
    printf 'MESH_MTWIFI_SURVEY_LOCK="%s/mt10d.lock"\n' "$_r241"
    printf 'MESH_APCLI_RESTORE_PENDING_FILE="%s/pend10d"\n' "$_r241"
    awk '/^_mesh_sta_carrier_zero\(\) \{/,/^\}/' "$auto_mesh"
    awk '/^_mesh_mtwifi_resolve_recovery_apcli\(\) \{/,/^\}/' "$auto_mesh"
    awk '/^_mesh_mtwifi_apcli_restore_allowed\(\) \{/,/^\}/' "$auto_mesh"
    awk '/^_mesh_scan_wifi_raw\(\) \{/,/^\}/' "$auto_mesh"
    awk '/^parse_iw_scan_mesh\(\) \{/,/^\}/' "$auto_mesh"
    awk '/^scan_for_master_mesh\(\) \{/,/^\}/' "$auto_mesh"
  } > "$_r241/r242_lib.sh"
  busybox ash -n "$_r241/r242_lib.sh"
  cat > "$_r241/t10d.sh" << 'EOF_10D'
set -eu
TDIR="$1"
mkdir -p "$TDIR/sn10d/apclix0" "$TDIR/sn10d/rax0" "$TDIR/sn10d/ra0" "$TDIR/sn10d/eth1"
printf '0x1003\n' > "$TDIR/sn10d/apclix0/flags"
printf '0\n' > "$TDIR/sn10d/apclix0/carrier"
printf 'down\n' > "$TDIR/sn10d/apclix0/operstate"
printf '0x1003\n' > "$TDIR/sn10d/rax0/flags"
printf '0x1003\n' > "$TDIR/sn10d/ra0/flags"
printf '0x1003\n' > "$TDIR/sn10d/eth1/flags"
printf '0\n' > "$TDIR/sn10d/eth1/carrier"
uci() {
  if [ "${1:-}" = "-q" ] && [ "${2:-}" = "get" ]; then
    case "${3:-}" in
      network.mesh_uplink.device) echo "${MOCK_WIRED_DEV:-}"; return 0 ;;
      wireless.mesh_sta) echo "wifi-iface"; return 0 ;;
      wireless.mesh_sta.disabled) echo "0"; return 0 ;;
      wireless.mesh_sta.device) echo "MT7981_1_2"; return 0 ;;
      wireless.MT7981_1_1.band) echo "2g"; return 0 ;;
      wireless.MT7981_1_2.band) echo "5g"; return 0 ;;
      wireless.MT7981_1_2.phy) echo "rax0"; return 0 ;;
      wireless.MT7981_1_1.phy) echo "ra0"; return 0 ;;
      *) return 1 ;;
    esac
  fi
  return 0
}
_mesh_uci_get_committed() { uci -q get "${1}.${2}"; }
_mesh_mono_uptime_int() { echo 1000; }
get_all_local_macs() { echo ",FF:FF:FF:FF:FF:FF,"; }
_mesh_all_scan_ifaces() { echo "${MOCK_CANDS:-ra0 apclix0 rax0}"; }
_mesh_radio_drv_type() {
  case "${1:-}" in MT7981_*) echo "mtwifi" ;; *) echo "mac80211" ;; esac
}
get_radio_for_ifname() {
  case "${1:-}" in
    ra0|apcli0) echo "MT7981_1_1" ;;
    rax0|apclix0) echo "MT7981_1_2" ;;
    *) echo "" ;;
  esac
}
get_radio_ifname() { echo ""; }
get_mesh_sta_ifname() { echo "${MOCK_STA_IF:-apclix0}"; }
_mesh_parse_wifi_bssid() { awk 'match($0, /[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}/){print toupper(substr($0,RSTART,RLENGTH)); exit}'; }
iwconfig() { echo 'apclix0 ESSID:"" Access Point: Not-Associated'; }
iw() { echo "IW $*" >> "$TDIR/iw10d.log"; return 1; }
ip() { return 0; }
sleep() { return 0; }
iwpriv() {
  echo "$*" >> "$TDIR/iwpriv10d.log"
  local _if="$1" _cmd="$2" _arg="${3:-}"
  if [ "$_cmd" = "set" ]; then
    case "$_arg" in
      SiteSurvey=*) LAST_SV_IF="$_if"; LAST_SV_SS="${_arg#SiteSurvey=}"; return 0 ;;
      *) return 0 ;;
    esac
  fi
  if [ "$_cmd" = "get_site_survey" ]; then
    if [ -n "${MOCK_SV_FAIL_RC:-}" ] && [ "${MOCK_SV_FAIL_IF:-}" = "$_if" ] && { [ -z "${MOCK_SV_FAIL_SS:-}" ] || [ "${LAST_SV_SS:-}" = "$MOCK_SV_FAIL_SS" ]; }; then
      return "$MOCK_SV_FAIL_RC"
    fi
    if [ "${MOCK_SV_FAIL_IF:-}" = "$_if" ] && { [ -z "${MOCK_SV_FAIL_SS:-}" ] || [ "${LAST_SV_SS:-}" = "$MOCK_SV_FAIL_SS" ]; }; then
      return 1
    fi
    if [ "$_if" = "rax0" ] && [ "${MOCK_T1_SIG:-}" != "" ]; then
      printf '1  36  %s    11:22:33:44:55:66  WPA2PSK/AES  200  %s\n' "${MOCK_T1_SS:-DOANDUY_MESH}" "$MOCK_T1_SIG"
      return 0
    fi
    return 0
  fi
  return 0
}
. "$TDIR/r242_lib.sh"
# Test 1: _mesh_sta_carrier_zero positive wireless STA guards (reject usb0/wwan0/pppoe-wan/eth1)
MOCK_WIRED_DEV="" MOCK_STA_IF="apclix0" _mesh_sta_carrier_zero "apclix0"
if MOCK_WIRED_DEV="eth1" _mesh_sta_carrier_zero "apclix0"; then exit 1; fi
for _bad_if in eth1 usb0 wwan0 pppoe-wan ra0 rax0 rai0; do
  mkdir -p "$TDIR/sn10d/$_bad_if"
  printf '0x1003\n' > "$TDIR/sn10d/$_bad_if/flags"
  printf '0\n' > "$TDIR/sn10d/$_bad_if/carrier"
  if _mesh_sta_carrier_zero "$_bad_if"; then exit 1; fi
done
printf '1\n' > "$TDIR/sn10d/apclix0/carrier"
if _mesh_sta_carrier_zero "apclix0"; then exit 1; fi
printf '0\n' > "$TDIR/sn10d/apclix0/carrier"
printf '0x1002\n' > "$TDIR/sn10d/apclix0/flags"
if _mesh_sta_carrier_zero "apclix0"; then exit 1; fi
printf '0x1003\n' > "$TDIR/sn10d/apclix0/flags"
# Test 2: Reversed order (ra0 apclix0 rax0), strong primary Tier-1 (-68 dBm -> pct 64) -> surveys rax0 FIRST & ONLY ONCE, skips ra0 & duplicate apclix0, zero iw fallback!
: > "$TDIR/iwpriv10d.log"; : > "$TDIR/iw10d.log"
MOCK_CANDS="ra0 apclix0 rax0" MOCK_T1_SIG="64" MOCK_T1_SS="DOANDUY_MESH" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH" ]
[ "$FOUND_MESH_BSSID" = "11:22:33:44:55:66" ]
[ "$FOUND_MESH_TIER" = "1" ]
[ "$(grep -c 'SiteSurvey=' "$TDIR/iwpriv10d.log")" -eq 1 ]
grep -q '^rax0 set SiteSurvey=' "$TDIR/iwpriv10d.log"
if grep -q '^ra0 set SiteSurvey=' "$TDIR/iwpriv10d.log"; then exit 1; fi
if grep -qE '^IW dev (ra0|rax0|apcli)' "$TDIR/iw10d.log" 2>/dev/null; then exit 1; fi
# Test 3: Strong LEGACY_MESH_SSID does NOT early-break; still checks ra0 & deduplicates apclix0/rax0!
: > "$TDIR/iwpriv10d.log"; : > "$TDIR/iw10d.log"
MOCK_CANDS="ra0 apclix0 rax0" MOCK_T1_SIG="64" MOCK_T1_SS="DOANDUY_LEGACY" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh
[ "$(grep -c '^rax0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 1 ]
[ "$(grep -c '^rax0 set SiteSurvey=DOANDUY_MESH_R$' "$TDIR/iwpriv10d.log")" -eq 1 ]
if ! grep -q '^ra0 set SiteSurvey=' "$TDIR/iwpriv10d.log"; then exit 1; fi
if grep -qE '^IW dev (ra0|rax0|apcli)' "$TDIR/iw10d.log" 2>/dev/null; then exit 1; fi
# Test 4: Empty SUCCESSFUL survey deduplicates alias, FAILED survey does NOT deduplicate!
mkdir -p "$TDIR/sn10d/apcli0"
printf '0x1003\n' > "$TDIR/sn10d/apcli0/flags"
: > "$TDIR/iwpriv10d.log"
MOCK_CANDS="ra0 apcli0" MOCK_T1_SIG="" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c '^ra0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 1 ]
: > "$TDIR/iwpriv10d.log"
MOCK_CANDS="ra0 apcli0" MOCK_T1_SIG="" MOCK_SV_FAIL_IF="ra0" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c '^ra0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 2 ]
# Test 5: Quiesced apclix0/rax0 alias (carrier=0 triggers real ApCliEnable=0/1 quiesce!)
printf '0\n' > "$TDIR/sn10d/apclix0/carrier"
: > "$TDIR/iwpriv10d.log"
MOCK_CANDS="rax0 apclix0" MOCK_T1_SIG="" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
grep -q '^apclix0 set ApCliEnable=0$' "$TDIR/iwpriv10d.log"
grep -q '^apclix0 set ApCliEnable=1$' "$TDIR/iwpriv10d.log"
[ "$(grep -c '^rax0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 1 ]
# Mixed primary-fail / relay-ok -> rc=2 -> alias NOT deduplicated (retries rax0!)
: > "$TDIR/iwpriv10d.log"
MOCK_CANDS="rax0 apclix0" MOCK_T1_SIG="" MOCK_SV_FAIL_IF="rax0" MOCK_SV_FAIL_SS="DOANDUY_MESH" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c '^rax0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 2 ]
# Mixed primary-ok / relay-fail -> rc=2 -> alias NOT deduplicated (retries rax0!)
: > "$TDIR/iwpriv10d.log"
MOCK_CANDS="rax0 apclix0" MOCK_T1_SIG="" MOCK_SV_FAIL_IF="rax0" MOCK_SV_FAIL_SS="DOANDUY_MESH_R" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || true
[ "$(grep -c '^rax0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 2 ]
# Test 6: get_site_survey SIGTERM (143) propagates cleanly without continuing to alias!
: > "$TDIR/iwpriv10d.log"
_sig_rc=0
MOCK_CANDS="rax0 apclix0" MOCK_T1_SIG="" MOCK_SV_FAIL_IF="rax0" MOCK_SV_FAIL_SS="DOANDUY_MESH" MOCK_SV_FAIL_RC="143" MESH_MTWIFI_RECOVERY_QUIESCE=1 MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_PREFER_LIVE_TIER1=1 scan_for_master_mesh || _sig_rc=$?
[ "$_sig_rc" -eq 143 ]
[ "$(grep -c '^rax0 set SiteSurvey=DOANDUY_MESH$' "$TDIR/iwpriv10d.log")" -eq 1 ]
EOF_10D
  busybox ash "$_r241/t10d.sh" "$_r241"

  # 10e) Behavioral control-flow tests (fully sandboxed to $_r241, zero mutation of /tmp/doanduy_mesh_*)
  awk '/^			now_s=\$\(mono_now\)$/{if(!s){f=1;s=1}} f{print} /^			elif \[ "\$_ff_switched" = "0" \] && \[ "\$_ff_in_grace" = "0" \]; then$/{if(f) exit}' "$auto_mesh" > "$_r241/ff_blk.raw"
  printf '\t\t\t\t:\n\t\t\tfi\n' >> "$_r241/ff_blk.raw"
  sed "s|/tmp/doanduy_mesh_|${_r241}/dm_|g; s|/tmp/\.dd_bl\.|${_r241}/bl_|g" "$_r241/ff_blk.raw" > "$_r241/ff_blk.sh"
  [ "$(wc -l < "$_r241/ff_blk.sh")" -ge 150 ]
  busybox ash -n "$_r241/ff_blk.sh"
  cat > "$_r241/t10e.sh" << 'EOF_10E'
set -eu
TDIR="$1"
export HOME="$TDIR"
_clk_f="$TDIR/clk"
mono_now() { cat "$_clk_f"; }
_mesh_mono_uptime_int() { cat "$_clk_f"; }
log_mesh() { echo "$*" >> "$TDIR/mesh.log"; }
is_epoch_current() { [ "${MOCK_EPOCH_OK:-1}" = "1" ]; }
_get_role_epoch() { echo 1; }
_mesh_is_l2_mode_active() { [ "${MOCK_L2:-1}" = "1" ]; }
_mesh_should_use_flat_l2() { return 1; }
_get_lan_l3_device() { echo "br-lan"; }
_mesh_uci_get_committed() {
  case "${1}.${2}" in
    wireless.mesh_sta.bssid) echo "${MOCK_CUR_BSS:-AA:BB:CC:DD:EE:01}" ;;
    wireless.mesh_sta.ssid) echo "${MOCK_CUR_SS:-DOANDUY_MESH_R}" ;;
    wireless.mesh_sta.device) echo "MT7981_1_2" ;;
    wireless.MT7981_1_2.channel) echo "36" ;;
    wireless.mesh_sta.key) echo "secret" ;;
    doanduy_mesh.mesh.temp_master_failover) echo "0" ;;
    *) echo "" ;;
  esac
}
get_local_uplink_info() { echo "AA:BB:CC:DD:EE:01|"; }
check_direct_internet() { return 1; }
_mesh_temp_master_elect_wait() { echo 120; }
_mesh_wops_begin() { _wf="$TDIR/wops"; : > "$_wf"; echo "$_wf"; }
_mesh_wops_commit() { echo "WOPS:$(tr '\n' ';' < "$1")" >> "$TDIR/ev.log"; return 0; }
safe_wifi_reload_sync() { echo "WIFI_RELOAD" >> "$TDIR/ev.log"; return 0; }
_mesh_uci_apply_isolated() { echo "UCI:$1:$(tr '\n' ';' < "$2")" >> "$TDIR/ev.log"; return 0; }
with_dnsmasq_lock() {
  echo "LOCK_ENTER" >> "$TDIR/ev.log"
  [ "${MOCK_RECOVER_IN_LOCK:-0}" = "1" ] && MOCK_PING_UP=1
  "$@"
}
ping() {
  echo "PING:$*" >> "$TDIR/ping.log"
  if [ "${MOCK_PING_UP:-0}" = "1" ]; then
    [ -z "${MOCK_PING_REQ_IF:-}" ] && return 0
    case "$*" in *"-I ${MOCK_PING_REQ_IF} "*) return 0 ;; esac
  fi
  return 1
}
udhcpc() {
  echo "UDHCPC" >> "$TDIR/ev.log"
  [ "${MOCK_RECOVER_IN_UDHCPC:-0}" = "1" ] && MOCK_PING_UP=1
  return 1
}
scan_for_master_mesh() {
  echo "SCAN" >> "$TDIR/ev.log"
  echo "${MOCK_SCAN_END:-$(( $(cat "$_clk_f") + 5 ))}" > "$_clk_f"
  if [ "${MOCK_SCAN_RC:-0}" -eq 0 ]; then
    FOUND_MESH_SSID="DOANDUY_MESH"
    FOUND_MESH_CHAN="36"
    FOUND_MESH_BSSID="11:22:33:44:55:66"
    FOUND_MESH_RADIO="MT7981_1_2"
    FOUND_MESH_SIG="-65"
    FOUND_MESH_TIER="1"
    return 0
  fi
  FOUND_MESH_SSID=""; FOUND_MESH_BSSID=""
  return "${MOCK_SCAN_RC:-1}"
}
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$*" = "link set dev dd_l2_tun nomaster" ] && [ "${MOCK_NOMASTER_FAIL:-0}" = "0" ]; then
    rm -f "$TDIR/sn10e/dd_l2_tun/master"
  fi
  return 0
}
apply_node_role() { echo "SWITCH:$1:$3" >> "$TDIR/ev.log"; return 0; }
restore_default_standalone() { echo "STANDALONE" >> "$TDIR/ev.log"; return 0; }
start_pairing_window() { :; }
_mesh_try_join_onboarding() { :; }
reset_e() {
  rm -f "$TDIR"/dm_* "$TDIR"/bl_* "$TDIR/rd_flag" "$TDIR/rd_pend" "$TDIR/ev.log" "$TDIR/ping.log" "$TDIR/mesh.log" "$TDIR/dm.log"
  rm -rf "$TDIR/sn10e"
  mkdir -p "$TDIR/sn10e/dd_l2_tun"
  : > "$TDIR/ev.log"; : > "$TDIR/ping.log"; : > "$TDIR/mesh.log"; : > "$TDIR/dm.log"
  MESH_SYS_NET="$TDIR/sn10e"
  FLAT_L2_NODE_TUN="dd_l2_tun"
  FLAT_L2_RESCUE_FLAG="$TDIR/rd_flag"
  FLAT_L2_RESCUE_PENDING_FLAG="$TDIR/rd_pend"
  DOANDUY_MESH_TEST_SKIP_KERNEL=1
  unset DOANDUY_DNSMASQ_INIT 2>/dev/null || true
  NUDGE_DONE_FILE="$TDIR/nudge"
  HAD_PEER_FILE="$TDIR/had_peer"
  LOST_TS_FILE="$TDIR/lost_ts"
  SCAN_MISS_FILE="$TDIR/scan_miss"
  PAIR_WINDOW_SEC=600
  MESH_UCI="doanduy_mesh"
  CFG_SSID="DOANDUY_MESH"; CFG_KEY="secret"; CFG_MODE="auto"
  _n_paired="paired"; wired_up_dev=""; wired_timeout=210
  _l2_ugw="172.31.253.1"; _l2_ldev="br-lan"; up_dev="apclix0"; up_gw="192.168.1.1"
  my_epoch=1; lost_first=1000
  MOCK_L2=1; MOCK_PING_UP=0; MOCK_PING_REQ_IF=""; MOCK_SCAN_RC=0; MOCK_SCAN_END=""
  MOCK_RECOVER_IN_UDHCPC=0; MOCK_RECOVER_IN_LOCK=0; MOCK_NOMASTER_FAIL=0
  FOUND_MESH_SSID=""; FOUND_MESH_CHAN=""; FOUND_MESH_BSSID=""; FOUND_MESH_RADIO=""; FOUND_MESH_SIG=""; FOUND_MESH_TIER=""
}
run_blk() {
  _run_once() { . "$TDIR/ff_blk.sh"; }
  _run_once
}
# Case A: L3 mode (timeout ELIGIBLE!), successful switch crossing wired_timeout (215s) -> NO standalone restore!
reset_e; MOCK_L2=0; echo 1205 > "$_clk_f"; MOCK_SCAN_END=1215
run_blk
grep -q '^SWITCH:DOANDUY_MESH:11:22:33:44:55:66$' "$TDIR/ev.log"
if grep -q '^STANDALONE$' "$TDIR/ev.log"; then exit 1; fi
# Case B: Grace window at +13s AND +24s (PAST 12s scan throttle!) -> ZERO scans, ZERO switches, ZERO unpins, ZERO rescue DHCP!
MOCK_L2=1; : > "$TDIR/ev.log"; echo 1228 > "$_clk_f"; MOCK_SCAN_RC=0; MOCK_SCAN_END=1230
run_blk
if grep -qE '^(SCAN|SWITCH:|WOPS:|WIFI_RELOAD|UCI:dhcp:)' "$TDIR/ev.log"; then exit 1; fi
: > "$TDIR/ev.log"; echo 1239 > "$_clk_f"; MOCK_SCAN_RC=0; MOCK_SCAN_END=1240
run_blk
if grep -qE '^(SCAN|SWITCH:|WOPS:|WIFI_RELOAD|UCI:dhcp:)' "$TDIR/ev.log"; then exit 1; fi
# Case C: After grace window expires (>=25s post-switch) -> rescue DHCP activates!
echo 1245 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1246
run_blk
grep -q '^UCI:dhcp:' "$TDIR/ev.log"
[ -f "$TDIR/rd_flag" ] && [ ! -f "$TDIR/rd_pend" ]
# Case D: Upstream recovers during lock acquisition -> NO rescue DHCP!
reset_e; echo 1060 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1062; MOCK_RECOVER_IN_LOCK=1
run_blk
if grep -q '^UCI:dhcp:' "$TDIR/ev.log"; then exit 1; fi
[ ! -f "$TDIR/rd_flag" ]
# Case E: Failed scan starting at 23s and finishing at 48s -> immediate L2 unpin!
reset_e; echo 1023 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1048
run_blk
grep -q '^WOPS:.*delete mesh_sta.bssid' "$TDIR/ev.log"
grep -q '^WIFI_RELOAD$' "$TDIR/ev.log"
# Case F: L3 uplink recovers during scan crossing 210s (must probe up_dev apclix0, NOT br-lan) -> 0 SWITCH, 0 STANDALONE!
reset_e; MOCK_L2=0; MOCK_PING_UP=1; MOCK_PING_REQ_IF="apclix0"; echo 1205 > "$_clk_f"; MOCK_SCAN_RC=0; MOCK_SCAN_END=1215
run_blk
if grep -qE '^(SWITCH:|STANDALONE)' "$TDIR/ev.log"; then exit 1; fi
if grep -q 'PING:.*-I br-lan' "$TDIR/ping.log"; then exit 1; fi
# Case G: Repeated switch failure (_ff_try_cnt >= 2) in L3 mode crossing wired_timeout -> SWITCH fires, 0 STANDALONE!
reset_e; MOCK_L2=0; printf '1\n' > "$TDIR/dm_ff_sw_cnt"; echo 1210 > "$_clk_f"; MOCK_SCAN_RC=0; MOCK_SCAN_END=1215
run_blk
grep -q '^SWITCH:DOANDUY_MESH:11:22:33:44:55:66$' "$TDIR/ev.log"
if grep -q '^STANDALONE$' "$TDIR/ev.log"; then exit 1; fi
# Same repeat-switch case in L2 mode -> rescue DHCP activates immediately without extra 25s grace!
reset_e; MOCK_L2=1; printf '1\n' > "$TDIR/dm_ff_sw_cnt"; echo 1210 > "$_clk_f"; MOCK_SCAN_RC=0; MOCK_SCAN_END=1215
run_blk
grep -q '^UCI:dhcp:' "$TDIR/ev.log"
[ -f "$TDIR/rd_flag" ] && [ ! -f "$TDIR/rd_pend" ]
# Case H: Upstream recovers during udhcpc -> NO rescue DHCP, NO rd_flag!
reset_e; echo 1060 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1062; MOCK_RECOVER_IN_UDHCPC=1
run_blk
if grep -q '^UCI:dhcp:' "$TDIR/ev.log"; then exit 1; fi
[ ! -f "$TDIR/rd_flag" ]
# Case I: Failed dnsmasq restart keeps rd_flag + sets rd_pend; next tick retries restart ONLY (no re-UCI) and clears rd_pend!
reset_e
printf '#!/bin/sh\necho "DM:$*" >> "%s/dm.log"\n[ "$(cat "%s/dm.rc" 2>/dev/null || echo 0)" -eq 0 ]\n' "$TDIR" "$TDIR" > "$TDIR/mock_dm"
chmod +x "$TDIR/mock_dm"
echo 1 > "$TDIR/dm.rc"
DOANDUY_DNSMASQ_INIT="$TDIR/mock_dm"
echo 1060 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1062
run_blk
[ -f "$TDIR/rd_flag" ] && [ -f "$TDIR/rd_pend" ]
[ "$(grep -c '^DM:restart$' "$TDIR/dm.log")" -eq 1 ]
[ "$(grep -c '^UCI:dhcp:' "$TDIR/ev.log")" -eq 1 ]
echo 0 > "$TDIR/dm.rc"; echo 1075 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1077
run_blk
[ -f "$TDIR/rd_flag" ] && [ ! -f "$TDIR/rd_pend" ]
[ "$(grep -c '^DM:restart$' "$TDIR/dm.log")" -eq 2 ]
[ "$(grep -c '^UCI:dhcp:' "$TDIR/ev.log")" -eq 1 ]
# Case J: Real sysfs/ip path (no SKIP_KERNEL) — failed nomaster detach -> 0 UCI, 0 DM restart, no rd_flag!
reset_e; unset DOANDUY_MESH_TEST_SKIP_KERNEL
printf '#!/bin/sh\nif [ -e "%s/sn10e/dd_l2_tun/master" ]; then echo "DM_REJECT_MASTER" >> "%s/dm.log"; exit 1; fi\necho "DM:$*" >> "%s/dm.log"\n[ "$(cat "%s/dm.rc" 2>/dev/null || echo 0)" -eq 0 ]\n' "$TDIR" "$TDIR" "$TDIR" "$TDIR" > "$TDIR/mock_dm"
chmod +x "$TDIR/mock_dm"
DOANDUY_DNSMASQ_INIT="$TDIR/mock_dm"; echo 0 > "$TDIR/dm.rc"
: > "$TDIR/sn10e/dd_l2_tun/master"; MOCK_NOMASTER_FAIL=1
echo 1060 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1062
run_blk
if grep -q '^UCI:dhcp:' "$TDIR/ev.log"; then exit 1; fi
[ ! -f "$TDIR/rd_flag" ] && [ ! -s "$TDIR/dm.log" ]
# Case J2: Failed detachment during retry -> BOTH rd_flag and rd_pend survive, 0 DM restart!
: > "$TDIR/ev.log"; : > "$TDIR/dm.log"; : > "$TDIR/rd_flag"; : > "$TDIR/rd_pend"; : > "$TDIR/sn10e/dd_l2_tun/master"; MOCK_NOMASTER_FAIL=1
echo 1070 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1072
run_blk
[ -f "$TDIR/rd_flag" ] && [ -f "$TDIR/rd_pend" ] && [ ! -s "$TDIR/dm.log" ]
# Case K: Fresh ev.log — retry while master re-attached -> detaches FIRST, mock_dm rejects if master exists, then restarts!
: > "$TDIR/ev.log"; : > "$TDIR/dm.log"; : > "$TDIR/rd_flag"; : > "$TDIR/rd_pend"; : > "$TDIR/sn10e/dd_l2_tun/master"; MOCK_NOMASTER_FAIL=0
echo 1075 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1077
run_blk
grep -q '^IP:link set dev dd_l2_tun nomaster$' "$TDIR/ev.log"
[ ! -e "$TDIR/sn10e/dd_l2_tun/master" ] && [ ! -f "$TDIR/rd_pend" ]
[ "$(grep -c '^DM:restart$' "$TDIR/dm.log")" -eq 1 ]
if grep -q '^DM_REJECT_MASTER$' "$TDIR/dm.log"; then exit 1; fi
# Case L: Recovery during retry lock -> 0 DM restart, keeps rd_pend intact!
: > "$TDIR/rd_flag"; : > "$TDIR/rd_pend"; : > "$TDIR/dm.log"; MOCK_RECOVER_IN_LOCK=1
echo 1090 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1092
run_blk
[ ! -s "$TDIR/dm.log" ] && [ -f "$TDIR/rd_pend" ]
# Case M (Codex r242 round-4 P1 #2): Invalid pending-marker path -> 0 DHCP commits, 0 orphaned rd_flag!
reset_e; FLAT_L2_RESCUE_PENDING_FLAG="$TDIR/no_such_dir/rd_pend"
echo 1060 > "$_clk_f"; MOCK_SCAN_RC=1; MOCK_SCAN_END=1062
run_blk
if grep -q '^UCI:dhcp:' "$TDIR/ev.log"; then exit 1; fi
[ ! -f "$TDIR/rd_flag" ]
EOF_10E
  busybox ash "$_r241/t10e.sh" "$_r241"
  dash "$_r241/t10e.sh" "$_r241"

  # 10f) r243 M04: ath11k hidden-SSID (ESSID: unknown / SSID: \x00) exact-BSSID Temp Master step-down matching
  {
    printf 'CFG_SSID="DOANDUY_MESH"\nLEGACY_MESH_SSID="DOANDUY_LEGACY"\nCFG_KEY="secret"\nCFG_PREFER_RELAY="0"\n'
    printf 'MESH_SYS_NET="%s/sn10f"\nONBOARD_BSSID_FILE="%s/no_ob10f"\n' "$_r241" "$_r241"
    awk '/^parse_iw_scan_mesh\(\) \{/,/^\}/' "$auto_mesh"
    awk '/^scan_for_master_mesh\(\) \{/,/^\}/' "$auto_mesh"
  } | sed "s|/tmp/doanduy_mesh_bssid_blacklist|$_r241/bl10f|g" > "$_r241/r243_lib.sh"
  busybox ash -n "$_r241/r243_lib.sh"
  cat > "$_r241/t10f.sh" << 'EOF_10F'
set -eu
TDIR="$1"
mkdir -p "$TDIR/sn10f/phy2-ap0"
printf '0x1003\n' > "$TDIR/sn10f/phy2-ap0/flags"
uci() {
  case "$*" in
    "show wireless") echo "wireless.radio2=wifi-device" ;;
    "-q get wireless.radio2.disabled") echo "0" ;;
    "-q get wireless.radio2.band") echo "5g" ;;
    *) return 1 ;;
  esac
}
_mesh_mono_uptime_int() { echo 1000; }
get_all_local_macs() { echo ",FF:FF:FF:FF:FF:FF,"; }
_mesh_all_scan_ifaces() { echo "phy2-ap0"; }
get_radio_ifname() { echo "phy2-ap0"; }
get_radio_for_ifname() { echo "radio2"; }
_mesh_radio_drv_type() { echo "mac80211"; }
get_active_role() { echo "controller"; }
_mesh_scan_wifi_raw() { cat "$TDIR/mock_iwinfo"; }
iw() { echo "command failed: Resource busy (-16)" >&2; return 240; }
. "$TDIR/r243_lib.sh"
# 1) Hidden ESSID: unknown + exact target BSSID + WPA PSK + allow_hid=1 -> MATCHES!
cat > "$TDIR/mock_iwinfo" << 'EOF_C1'
Cell 06 - Address: AA:BB:CC:DD:EE:11
	  ESSID: unknown
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -22 dBm  Quality: 70/70
	  Encryption: WPA PSK (CCMP)
EOF_C1
MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh
[ "$FOUND_MESH_SSID" = "DOANDUY_MESH" ]
[ "$FOUND_MESH_BSSID" = "AA:BB:CC:DD:EE:11" ]
[ "$FOUND_MESH_CHAN" = "36" ]
[ "$FOUND_MESH_TIER" = "1" ]
# 2) Without allow_hid=1 -> REJECTED!
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" scan_for_master_mesh; then exit 1; fi
# 3) Adjacent VAP (same 5-octet prefix, different last byte) -> REJECTED!
sed 's/AA:BB:CC:DD:EE:11/AA:BB:CC:DD:EE:10/' "$TDIR/mock_iwinfo" > "$TDIR/mock_iwinfo.tmp" && mv "$TDIR/mock_iwinfo.tmp" "$TDIR/mock_iwinfo"
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
# 4) Exact BSSID broadcasting visible foreign SSID -> REJECTED!
cat > "$TDIR/mock_iwinfo" << 'EOF_C4'
Cell 06 - Address: AA:BB:CC:DD:EE:11
	  ESSID: "ForeignAP"
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -22 dBm  Quality: 70/70
	  Encryption: WPA PSK (CCMP)
EOF_C4
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
# 5) Exact BSSID with ESSID: unknown + Encryption: none while CFG_KEY set -> REJECTED!
cat > "$TDIR/mock_iwinfo" << 'EOF_C5'
Cell 06 - Address: AA:BB:CC:DD:EE:11
	  ESSID: unknown
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -22 dBm  Quality: 70/70
	  Encryption: none
EOF_C5
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
# 6) parse_iw_scan_mesh: SSID \x00\x00\x00 + RSN -> MATCHES; omitted-SSID ath11k dump with freq/chan + RSN -> MATCHES; truncated stub/open/WEP/mixed-NUL/key-mismatch -> REJECTED!
_iw_ok=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -24.00 dBm\n\tcapability: ESS Privacy\n\tSSID: \\x00\\x00\\x00\n\tDS Parameter set: channel 36\n\tprimary channel: 36\n\tRSN:\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -n "$_iw_ok" ]
printf '%s' "$_iw_ok" | grep -q '^DOANDUY_MESH|36|AA:BB:CC:DD:EE:11|-24|1|'
_iw_open=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -24.00 dBm\n\tcapability: ESS\n\tSSID: \\x00\\x00\\x00\n\tprimary channel: 36\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_open" ]
_iw_wep=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -24.00 dBm\n\tcapability: ESS Privacy\n\tSSID: \\x00\\x00\\x00\n\tprimary channel: 36\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_wep" ]
_iw_noss_ath=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tfreq: 5180.0\n\tsignal: -22.00 dBm\n\tlast seen: 80 ms ago\n\tRSN:\n\t\t * primary channel: 36\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 MESH_SCAN_MAX_SEEN_MS=15000 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
printf '%s' "$_iw_noss_ath" | grep -q '^DOANDUY_MESH|36|AA:BB:CC:DD:EE:11|-22|1|'
_iw_noss_noage=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tfreq: 5180.0\n\tsignal: -22.00 dBm\n\tlast seen: 80 ms ago\n\tRSN:\n\t\t * primary channel: 36\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_noss_noage" ]
_iw_open_wep=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tfreq: 5180.0\n\tcapability: ESS Privacy\n\tsignal: -22.00 dBm\n\tSSID: \\x00\\x00\\x00\n\tlast seen: 80 ms ago\n\tprimary channel: 36\n' | CFG_KEY="" MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 MESH_SCAN_MAX_SEEN_MS=15000 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_open_wep" ]
_iw_noss_stub=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -24.00 dBm\n\tcapability: ESS Privacy\n\tRSN:\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_noss_stub" ]
_iw_key_mismatch=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tfreq: 5180.0\n\tsignal: -22.00 dBm\n\tlast seen: 80 ms ago\n\tRSN:\n' | CFG_KEY="" MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_key_mismatch" ]
_iw_mix=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -24.00 dBm\n\tcapability: ESS Privacy\n\tSSID: \\x00DOANDUY_MESH\n\tprimary channel: 36\n\tRSN:\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
[ -z "$_iw_mix" ]
# 7) Missing Encryption line in iwinfo -> REJECTED!
cat > "$TDIR/mock_iwinfo" << 'EOF_C7'
Cell 06 - Address: AA:BB:CC:DD:EE:11
	  ESSID: unknown
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -22 dBm  Quality: 70/70
EOF_C7
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
# 8) Stale ONBOARD_BSSID_FILE ignored when allow_hid=0 OR when different explicit tgt supplied!
echo "AA:BB:CC:DD:EE:11" > "$TDIR/stale_ob10f"
cat > "$TDIR/mock_iwinfo" << 'EOF_C8'
Cell 06 - Address: AA:BB:CC:DD:EE:11
	  ESSID: unknown
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -22 dBm  Quality: 70/70
	  Encryption: WPA PSK (CCMP)
EOF_C8
if ONBOARD_BSSID_FILE="$TDIR/stale_ob10f" MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 scan_for_master_mesh; then exit 1; fi
if ONBOARD_BSSID_FILE="$TDIR/stale_ob10f" MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:99" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
# 9) Weaker exact hidden target (-70 dBm) strictly BEATS stronger visible sibling VAP (-30 dBm)!
cat > "$TDIR/mock_iwinfo" << 'EOF_C9'
Cell 01 - Address: AA:BB:CC:DD:EE:10
	  ESSID: "DOANDUY_MESH"
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -30 dBm  Quality: 70/70
	  Encryption: WPA PSK (CCMP)
Cell 02 - Address: AA:BB:CC:DD:EE:11
	  ESSID: unknown
	  Mode: Master  Frequency: 5.180 GHz  Band: 5 GHz  Channel: 36
	  Signal: -70 dBm  Quality: 40/70
	  Encryption: WPA PSK (CCMP)
EOF_C9
echo "AA:BB:CC:DD:EE:10" > "$TDIR/sib_ob10f"
ONBOARD_BSSID_FILE="$TDIR/sib_ob10f" MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh
[ "$FOUND_MESH_BSSID" = "AA:BB:CC:DD:EE:11" ]
_iw_comp=$(printf 'BSS aa:bb:cc:dd:ee:10(on phy2-ap0)\n\tsignal: -30.00 dBm\n\tSSID: DOANDUY_MESH\n\tprimary channel: 36\nBSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -70.00 dBm\n\tcapability: ESS Privacy\n\tSSID: \\x00\\x00\\x00\n\tprimary channel: 36\n\tRSN:\n' | ONBOARD_BSSID_FILE="$TDIR/sib_ob10f" MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
printf '%s' "$_iw_comp" | grep -q '^DOANDUY_MESH|36|AA:BB:CC:DD:EE:11|-70|1|'
# 10) Blacklisted target in parse_iw_scan_mesh -> REJECTED!
printf 'AA:BB:CC:DD:EE:11 9999\n' > "$TDIR/bl10f"
_iw_bl=$(printf 'BSS aa:bb:cc:dd:ee:11(on phy2-ap0)\n\tsignal: -24.00 dBm\n\tcapability: ESS Privacy\n\tSSID: \\x00\\x00\\x00\n\tprimary channel: 36\n\tRSN:\n' | MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 parse_iw_scan_mesh "" ",FF:FF:FF:FF:FF:FF,")
rm -f "$TDIR/bl10f"
[ -z "$_iw_bl" ]
# 11) r244 ath11k scan dump fallback when iwinfo fails (Netlink error) and iw scan returns -16 EBUSY
_mesh_scan_wifi_raw() { echo "Netlink error while awaiting scan results: No event received" >&2; return 1; }
iw() {
  case "$*" in
    *" scan dump"*) cat "$TDIR/mock_iw_dump" ;;
    *" scan "*) echo "command failed: Resource busy (-16)" >&2; return 240 ;;
    *) return 0 ;;
  esac
}
cat > "$TDIR/mock_iw_dump" << 'EOF_D1'
BSS aa:bb:cc:dd:ee:11(on phy2-ap0)
	freq: 5180.0
	capability: ESS (0x1111)
	signal: -22.00 dBm
	last seen: 80 ms ago
	RSN:	 * Version: 1
		 * primary channel: 36
EOF_D1
MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh
[ "$FOUND_MESH_BSSID" = "AA:BB:CC:DD:EE:11" ]
[ "$FOUND_MESH_CHAN" = "36" ]
sed 's/last seen: 80 ms ago/last seen: 1.200s ago/' "$TDIR/mock_iw_dump" > "$TDIR/mock_iw_dump.tmp" && mv "$TDIR/mock_iw_dump.tmp" "$TDIR/mock_iw_dump"
MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh
[ "$FOUND_MESH_BSSID" = "AA:BB:CC:DD:EE:11" ]
sed 's/last seen: 1.200s ago/last seen: 16000 ms ago/' "$TDIR/mock_iw_dump" > "$TDIR/mock_iw_dump.tmp" && mv "$TDIR/mock_iw_dump.tmp" "$TDIR/mock_iw_dump"
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
sed 's/last seen: 16000 ms ago/last seen: 25.000s ago/' "$TDIR/mock_iw_dump" > "$TDIR/mock_iw_dump.tmp" && mv "$TDIR/mock_iw_dump.tmp" "$TDIR/mock_iw_dump"
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
grep -v 'last seen:' "$TDIR/mock_iw_dump" > "$TDIR/mock_iw_dump.tmp" && mv "$TDIR/mock_iw_dump.tmp" "$TDIR/mock_iw_dump"
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
cat > "$TDIR/mock_iw_dump" << 'EOF_D2'
BSS aa:bb:cc:dd:ee:11(on phy2-ap0)
	freq: 5180.0
	capability: ESS (0x1111)
	signal: -22.00 dBm
	last seen: 80 ms ago
	RSN:	 * Version: 1
		 * primary channel: 36
EOF_D2
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" scan_for_master_mesh; then exit 1; fi
# Verify freq-only channel derivation (use 5745 -> 149, NOT default 36!)
sed 's/freq: 5180.0/freq: 5745.0/' "$TDIR/mock_iw_dump" | grep -v 'primary channel:' > "$TDIR/mock_iw_dump.tmp" && mv "$TDIR/mock_iw_dump.tmp" "$TDIR/mock_iw_dump"
MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh
[ "$FOUND_MESH_BSSID" = "AA:BB:CC:DD:EE:11" ]
[ "$FOUND_MESH_CHAN" = "149" ]
# Verify non-target visible sibling from iwinfo does NOT suppress exact-target scan dump recovery
_mesh_scan_wifi_raw() {
  printf 'Cell 01 - Address: AA:BB:CC:DD:EE:10\n\t  ESSID: "DOANDUY_MESH"\n\t  Channel: 36\n\t  Signal: -25 dBm\n\t  Encryption: WPA PSK (CCMP)\n'
}
MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh
[ "$FOUND_MESH_BSSID" = "AA:BB:CC:DD:EE:11" ]
[ "$FOUND_MESH_CHAN" = "149" ]
# Fresh visible exact-BSSID open network in scan dump while CFG_KEY set -> REJECTED!
_mesh_scan_wifi_raw() { echo "Netlink error while awaiting scan results: No event received" >&2; return 1; }
cat > "$TDIR/mock_iw_dump" << 'EOF_D3'
BSS aa:bb:cc:dd:ee:11(on phy2-ap0)
	freq: 5180.0
	capability: ESS
	signal: -20.00 dBm
	last seen: 50 ms ago
	SSID: DOANDUY_MESH
	primary channel: 36
EOF_D3
if MESH_SCAN_NO_DDSCAN=1 MESH_SCAN_TIER1_ONLY=1 MESH_SCAN_TARGET_BSSID="AA:BB:CC:DD:EE:11" MESH_SCAN_ALLOW_HIDDEN_TARGET_BSSID=1 scan_for_master_mesh; then exit 1; fi
EOF_10F
  busybox ash "$_r241/t10f.sh" "$_r241"
  dash "$_r241/t10f.sh" "$_r241"

  # 10g) r245: _mesh_quiesce_qca_nss_gre_l2 + Temp Master restore_orig & synced_wifi_hash guards
  awk '/^_mesh_quiesce_qca_nss_gre_l2\(\) \{/,/^\}/' "$auto_mesh" > "$_r241/r245_gre.sh"
  awk '/^_mesh_ensure_gretap_link\(\) \{/,/^\}/' "$auto_mesh" >> "$_r241/r245_gre.sh"
  busybox ash -n "$_r241/r245_gre.sh"
  cat > "$_r241/t10g.sh" << 'EOF_10G'
set -eu
TDIR="$1"
export DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk"
modprobe() { return 0; }
rm -rf "$TDIR/sysmod" "$TDIR/sysnet" "$TDIR/gre_fail" "$TDIR/gre_fail"* "$TDIR/gre_fail_m" "$TDIR/gre.lk" "$TDIR/gre_m.lk" "$TDIR/ecm_defunct" "$TDIR/ev.log" "$TDIR/rm_fail_once" "$TDIR/emptybin"
# Case A: confirmed "in use" contention + empty holders/ + owned gretap netdevices -> unloads qca_nss_gre AND reconstructs BOTH dd_l2_n11/dd_bh_n14 (NOT eth0 / unowned dd_l2_other)
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n11/brport" "$TDIR/sysnet/dd_bh_n14" "$TDIR/sysnet/dd_l2_other" "$TDIR/sysnet/eth0"
printf '1\n' > "$TDIR/sysnet/dd_l2_n11/brport/isolated"
printf '1\n' > "$TDIR/sysnet/dd_l2_n11/brport/hairpin_mode"
printf '0. nss interface id=35, netdevice=dd_l2_n11\n1. nss interface id=39, netdevice=dd_bh_n14\n' > "$TDIR/gre_stats"
printf '' > "$TDIR/ecm_defunct"
printf '' > "$TDIR/ev.log"
printf '' > "$TDIR/rm_fail_once"
rmmod() {
  echo "RMMOD:$*" >> "$TDIR/ev.log"
  if [ -f "$TDIR/rm_fail_once" ]; then
    rm -f "$TDIR/rm_fail_once"
    echo "rmmod: ERROR: Module qca_nss_gre is in use" >&2
    return 1
  fi
  rm -rf "$TDIR/sysmod/qca_nss_gre"
  return 0
}
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ] && [ "$3" = "dev" ]; then
    rm -rf "$TDIR/sysnet/$4"
  elif [ "$1" = "link" ] && [ "$2" = "add" ]; then
    mkdir -p "$TDIR/sysnet/$3"
  elif [ "$1" = "link" ] && [ "$2" = "set" ] && [ "$3" = "dev" ] && [ "$5" = "master" ]; then
    mkdir -p "$TDIR/sysnet/$4/brport"
    printf '0\n' > "$TDIR/sysnet/$4/brport/isolated"
    printf '0\n' > "$TDIR/sysnet/$4/brport/hairpin_mode"
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    if [ "${IP_SHOW_FAIL:-0}" = "1" ]; then
      return 1
    fi
    if [ "$5" = "dd_dw_1" ]; then
      printf '12: %s: <POINTOPOINT,UP> mtu 1420\n    gre remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
    elif [ "$5" = "dd_bh_n14" ]; then
      printf '11: %s: <BROADCAST,MULTICAST> mtu 1500 master br-lan\n    gretap remote 172.31.253.14 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
    else
      printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
    fi
  fi
  return 0
}
. "$TDIR/r245_gre.sh"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_ECM_DEFUNCT="$TDIR/ecm_defunct" MESH_NSS_GRE_STATS="$TDIR/gre_stats" _mesh_quiesce_qca_nss_gre_l2
[ ! -d "$TDIR/sysmod/qca_nss_gre" ]
[ -d "$TDIR/sysnet/eth0" ]
[ -d "$TDIR/sysnet/dd_l2_other" ]
[ -d "$TDIR/sysnet/dd_l2_n11" ]
[ -d "$TDIR/sysnet/dd_bh_n14" ]
[ "$(cat "$TDIR/sysnet/dd_l2_n11/brport/isolated")" = "1" ]
[ "$(cat "$TDIR/sysnet/dd_l2_n11/brport/hairpin_mode")" = "1" ]
grep -q '^IP:link add dd_l2_n11 type gretap' "$TDIR/ev.log"
grep -q '^IP:link add dd_bh_n14 type gretap' "$TDIR/ev.log"
grep -q '^IP:link set dev dd_l2_n11 up$' "$TDIR/ev.log"
if grep -q '^IP:link set dev dd_bh_n14 up$' "$TDIR/ev.log"; then exit 1; fi
[ "$(cat "$TDIR/ecm_defunct")" = "1" ]
# Case B: already unloaded -> strict no-op
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_ECM_DEFUNCT="$TDIR/ecm_defunct" _mesh_quiesce_qca_nss_gre_l2
[ ! -s "$TDIR/ev.log" ]
# Case C: first-try rmmod success -> does NOT tear down tunnels!
mkdir -p "$TDIR/sysmod/qca_nss_gre" "$TDIR/sysnet/dd_l2_n12"
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_ECM_DEFUNCT="$TDIR/ecm_defunct" _mesh_quiesce_qca_nss_gre_l2
[ -d "$TDIR/sysnet/dd_l2_n12" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
# Case D: permanent non-contention failure -> preserves tunnels, latches fail flag, skips repeat calls
mkdir -p "$TDIR/sysmod/qca_nss_gre" "$TDIR/sysnet/dd_l2_n13"
rmmod() { echo "RMMOD:$*" >> "$TDIR/ev.log"; echo "rmmod: Operation not permitted" >&2; return 1; }
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_ECM_DEFUNCT="$TDIR/ecm_defunct" _mesh_quiesce_qca_nss_gre_l2
[ -d "$TDIR/sysnet/dd_l2_n13" ]
[ -f "$TDIR/gre_fail" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_ECM_DEFUNCT="$TDIR/ecm_defunct" _mesh_quiesce_qca_nss_gre_l2
[ ! -s "$TDIR/ev.log" ]
# Case E: sysfs holders non-empty -> preserves tunnels & latches fail flag
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders/other_mod" "$TDIR/sysnet/dd_l2_n14"
rmmod() { echo "RMMOD:$*" >> "$TDIR/ev.log"; echo "Module qca_nss_gre is in use" >&2; return 1; }
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_ECM_DEFUNCT="$TDIR/ecm_defunct" _mesh_quiesce_qca_nss_gre_l2
[ -d "$TDIR/sysnet/dd_l2_n14" ]
[ -f "$TDIR/gre_fail" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
# Case F: invalid _mesh_ensure_gretap_link args do NOT invoke rmmod
rm -f "$TDIR/gre_fail"
rm -rf "$TDIR/sysmod/qca_nss_gre/holders"
printf '' > "$TDIR/ev.log"
if MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" FLAT_L2_GRETAP_ERR_FILE="$TDIR/gerr" _mesh_ensure_gretap_link "" "" "" ""; then exit 1; fi
[ ! -s "$TDIR/ev.log" ]
# Case G: missing rmmod command latches fail flag & preserves tunnels
mkdir -p "$TDIR/emptybin"
printf '' > "$TDIR/ev.log"
(
  unset -f rmmod 2>/dev/null || true
  PATH="$TDIR/emptybin" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail_m" MESH_QCA_GRE_LOCK="$TDIR/gre_m.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" _mesh_quiesce_qca_nss_gre_l2
)
[ -d "$TDIR/sysnet/dd_l2_n14" ]
[ -f "$TDIR/gre_fail_m" ]
# Case H: unowned contention (no dd_* in stats) -> preserves tunnels & latches fail flag
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n15"
printf '0. nss interface id=40, netdevice=foreign_gre0\n' > "$TDIR/gre_stats_none"
rmmod() { echo "RMMOD:$*" >> "$TDIR/ev.log"; echo "Module qca_nss_gre is in use" >&2; return 1; }
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_none" _mesh_quiesce_qca_nss_gre_l2
[ -d "$TDIR/sysnet/dd_l2_n15" ]
[ -f "$TDIR/gre_fail" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
# Case I: persistent busy across BOTH rmmod attempts -> rolls back dd_l2_n16, latches fail flag, repeat call is no-op (fully sandboxed)
rm -f "$TDIR/gre_fail"
rm -rf "$TDIR/rb_tmp_i"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n16" "$TDIR/rb_tmp_i"
printf '0. nss interface id=41, netdevice=dd_l2_n16\n' > "$TDIR/gre_stats_p"
printf '' > "$TDIR/ev.log"
MESH_GRE_RB_DIR="$TDIR/rb_tmp_i" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_p" _mesh_quiesce_qca_nss_gre_l2
[ -f "$TDIR/gre_fail" ]
[ -d "$TDIR/sysnet/dd_l2_n16" ]
[ "$(grep -c '^RMMOD:' "$TDIR/ev.log")" -eq 2 ]
grep -q '^IP:link add dd_l2_n16 type gretap' "$TDIR/ev.log"
printf '' > "$TDIR/ev.log"
MESH_GRE_RB_DIR="$TDIR/rb_tmp_i" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_p" _mesh_quiesce_qca_nss_gre_l2
[ ! -s "$TDIR/ev.log" ]
rm -rf "$TDIR/rb_tmp_i"
# Case J: routed gre tunnel (dd_dw_1) -> aborts before Pass 2, preserves BOTH tunnels, latches fail flag
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n17" "$TDIR/sysnet/dd_dw_1"
printf '0. nss interface id=42, netdevice=dd_l2_n17\n1. nss interface id=43, netdevice=dd_dw_1\n' > "$TDIR/gre_stats_j"
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_j" _mesh_quiesce_qca_nss_gre_l2
[ -f "$TDIR/gre_fail" ]
[ -d "$TDIR/sysnet/dd_l2_n17" ]
[ -d "$TDIR/sysnet/dd_dw_1" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
# Case K: failed ip -d link show -> aborts before Pass 2, preserves tunnel, latches fail flag
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n18"
printf '0. nss interface id=44, netdevice=dd_l2_n18\n' > "$TDIR/gre_stats_k"
printf '' > "$TDIR/ev.log"
IP_SHOW_FAIL=1 MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_k" _mesh_quiesce_qca_nss_gre_l2
[ -f "$TDIR/gre_fail" ]
[ -d "$TDIR/sysnet/dd_l2_n18" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
# Case L: failed ip link add on isolated tunnel -> skips mtu/master/up, keeps rollback file AND .iso marker, blocks next _mesh_ensure_gretap_link
rm -f "$TDIR/gre_fail" "$TDIR/gre_fail.iso_dd_l2_n21"
rm -rf "$TDIR/rb_tmp"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n21/brport" "$TDIR/sysnet/br-lan" "$TDIR/sysnet/phy2-sta0" "$TDIR/rb_tmp"
printf '1\n' > "$TDIR/sysnet/dd_l2_n21/brport/isolated"
printf '0. nss interface id=45, netdevice=dd_l2_n21\n' > "$TDIR/gre_stats_l"
printf '' > "$TDIR/ev.log"
printf '' > "$TDIR/warn.log"
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ] && [ "$3" = "dev" ]; then
    rm -rf "$TDIR/sysnet/$4"
  elif [ "$1" = "link" ] && [ "$2" = "add" ]; then
    return 1
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
  fi
  return 0
}
logger() { echo "$*" >> "$TDIR/warn.log"; }
_l_rc=0
MESH_GRE_RB_DIR="$TDIR/rb_tmp" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_l" _mesh_quiesce_qca_nss_gre_l2 || _l_rc=$?
[ "$_l_rc" -eq 1 ]
[ -f "$TDIR/gre_fail" ]
[ -f "$TDIR/gre_fail.iso_dd_l2_n21" ]
grep -q '^IP:link add dd_l2_n21 type gretap' "$TDIR/ev.log"
if grep -q '^IP:link set dev dd_l2_n21 mtu' "$TDIR/ev.log"; then exit 1; fi
if grep -q '^IP:link set dev dd_l2_n21 master' "$TDIR/ev.log"; then exit 1; fi
if grep -q '^IP:link set dev dd_l2_n21 up$' "$TDIR/ev.log"; then exit 1; fi
grep -q 'WARN: GRETAP rebuild incomplete' "$TDIR/warn.log"
[ -n "$(ls -A "$TDIR/rb_tmp" 2>/dev/null || true)" ]
# Subsequent reconcile recreates interface but MUST fail closed without isolation attribute
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "add" ]; then
    mkdir -p "$TDIR/sysnet/$3"
  fi
  return 0
}
printf '' > "$TDIR/ev.log"
if MESH_GRE_RB_DIR="$TDIR/rb_tmp" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" FLAT_L2_GRETAP_ERR_FILE="$TDIR/gerr_l" _mesh_ensure_gretap_link dd_l2_n21 172.31.253.13 172.31.253.1 phy2-sta0 br-lan; then exit 1; fi
grep -q '^iso_restore_failed:dd_l2_n21$' "$TDIR/gerr_l"
if grep -q '^IP:link set dev dd_l2_n21 up$' "$TDIR/ev.log"; then exit 1; fi
rm -rf "$TDIR/rb_tmp" "$TDIR/gre_fail.iso_dd_l2_n21"
# Case T: originally UP dd_bh_n14 with MISSING brport/isolated -> enforces isolated=1, fails closed (rc=1, nomaster, zero up, persists .iso marker=1)
rm -f "$TDIR/gre_fail" "$TDIR/gre_fail.iso_dd_bh_n14"
rm -rf "$TDIR/rb_tmp_t" "$TDIR/sysnet/dd_bh_n14"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_bh_n14" "$TDIR/rb_tmp_t"
[ ! -e "$TDIR/sysnet/dd_bh_n14/brport/isolated" ]
printf '0. nss interface id=55, netdevice=dd_bh_n14\n' > "$TDIR/gre_stats_t"
printf '' > "$TDIR/ev.log"
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ] && [ "$3" = "dev" ]; then
    rm -rf "$TDIR/sysnet/$4"
  elif [ "$1" = "link" ] && [ "$2" = "add" ]; then
    mkdir -p "$TDIR/sysnet/$3"
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    printf '11: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-meshbh\n    gretap remote 172.31.253.14 local 172.31.253.1 dev br-meshbh ttl 64 ikey 253 okey 253 tos inherit\n' "$5"
  fi
  return 0
}
_t_rc=0
MESH_GRE_RB_DIR="$TDIR/rb_tmp_t" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_t.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm_t.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_t" _mesh_quiesce_qca_nss_gre_l2 || _t_rc=$?
[ "$_t_rc" -eq 1 ]
[ -f "$TDIR/gre_fail.iso_dd_bh_n14" ]
[ "$(cat "$TDIR/gre_fail.iso_dd_bh_n14")" = "1" ]
[ "$(grep -c '^IP:link set dev dd_bh_n14 nomaster$' "$TDIR/ev.log")" -ge 2 ]
if grep -q '^IP:link set dev dd_bh_n14 up$' "$TDIR/ev.log"; then exit 1; fi
rm -rf "$TDIR/rb_tmp_t" "$TDIR/gre_fail.iso_dd_bh_n14"
# Case M: snapshot-write failure AFTER first successful snapshot -> aborts before Pass 2, zero detach/delete
rm -f "$TDIR/gre_fail"
rm -rf "$TDIR/rb_target"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n19" "$TDIR/sysnet/dd_l2_n20"
printf '0. nss interface id=46, netdevice=dd_l2_n19\n1. nss interface id=47, netdevice=dd_l2_n20\n' > "$TDIR/gre_stats_m"
printf '' > "$TDIR/ev.log"
mktemp() { printf '' > "$TDIR/rb_target"; echo "$TDIR/rb_target"; }
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    if [ "$5" = "dd_l2_n20" ]; then
      rm -f "$TDIR/rb_target"
      mkdir -p "$TDIR/rb_target"
    fi
    printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
  fi
  return 0
}
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_m" _mesh_quiesce_qca_nss_gre_l2
[ -f "$TDIR/gre_fail" ]
[ -d "$TDIR/sysnet/dd_l2_n19" ]
[ -d "$TDIR/sysnet/dd_l2_n20" ]
if grep -q '^IP:link set dev dd_l2_n19 nomaster' "$TDIR/ev.log"; then exit 1; fi
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
unset -f mktemp
rm -rf "$TDIR/rb_target"
# Case N: invalid brport/isolated value -> fails closed before Pass 2, preserves tunnel, latches fail flag
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n22/brport"
printf 'badval\n' > "$TDIR/sysnet/dd_l2_n22/brport/isolated"
printf '0. nss interface id=48, netdevice=dd_l2_n22\n' > "$TDIR/gre_stats_n"
printf '' > "$TDIR/ev.log"
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_n" _mesh_quiesce_qca_nss_gre_l2
[ -f "$TDIR/gre_fail" ]
[ -d "$TDIR/sysnet/dd_l2_n22" ]
if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
# Case O: GRE lock contention returns 75 from quiesce and causes _mesh_ensure_gretap_link to abort without mutating tunnels
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre" "$TDIR/sysnet/br-lan" "$TDIR/sysnet/phy2-sta0"
printf '' > "$TDIR/ev.log"
if command -v flock >/dev/null 2>&1; then
  (
    exec 9>"$TDIR/gre_busy.lk"
    flock -n 9
    _q_rc=0
    MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_busy.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" _mesh_quiesce_qca_nss_gre_l2 || _q_rc=$?
    [ "$_q_rc" -eq 75 ]
    if MESH_GRE_LOCK_RETRIES=1 MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_busy.lk" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" FLAT_L2_GRETAP_ERR_FILE="$TDIR/gerr" _mesh_ensure_gretap_link dd_l2_n23 172.31.253.13 172.31.253.1 phy2-sta0 br-lan; then exit 1; fi
    grep -q '^gre_lock_busy:dd_l2_n23$' "$TDIR/gerr"
    [ ! -s "$TDIR/ev.log" ]
  )
fi
# Case P: failed ip link del after nomaster+down on matching identity -> skips add, restores master and up
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n24"
printf '0. nss interface id=49, netdevice=dd_l2_n24\n' > "$TDIR/gre_stats_p2"
printf '' > "$TDIR/ev.log"
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ]; then
    return 1
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
  fi
  return 0
}
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_p2" _mesh_quiesce_qca_nss_gre_l2
if grep -q '^IP:link add dd_l2_n24' "$TDIR/ev.log"; then exit 1; fi
grep -q '^IP:link set dev dd_l2_n24 master br-lan$' "$TDIR/ev.log"
grep -q '^IP:link set dev dd_l2_n24 up$' "$TDIR/ev.log"
# Case Q: rescue DHCP flag activated between snapshot and reconstruction -> skips master br-lan reattach and up
rm -f "$TDIR/gre_fail" "$TDIR/rescue_q"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n25"
printf '0. nss interface id=50, netdevice=dd_l2_n25\n' > "$TDIR/gre_stats_q"
printf '' > "$TDIR/ev.log"
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ] && [ "$3" = "dev" ]; then
    rm -rf "$TDIR/sysnet/$4"
    printf '1\n' > "$TDIR/rescue_q"
  elif [ "$1" = "link" ] && [ "$2" = "add" ]; then
    mkdir -p "$TDIR/sysnet/$3"
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
  fi
  return 0
}
MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/rescue_q" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_q" _mesh_quiesce_qca_nss_gre_l2
[ -d "$TDIR/sysnet/dd_l2_n25" ]
if grep -q '^IP:link set dev dd_l2_n25 master' "$TDIR/ev.log"; then exit 1; fi
if grep -q '^IP:link set dev dd_l2_n25 up$' "$TDIR/ev.log"; then exit 1; fi
rm -f "$TDIR/rescue_q"
# Case R: failed brport/isolated restore -> detaches nomaster and does NOT bring interface up
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n26/brport" "$TDIR/rb_tmp_r"
printf '1\n' > "$TDIR/sysnet/dd_l2_n26/brport/isolated"
printf '0. nss interface id=51, netdevice=dd_l2_n26\n' > "$TDIR/gre_stats_r"
printf '' > "$TDIR/ev.log"
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ] && [ "$3" = "dev" ]; then
    rm -rf "$TDIR/sysnet/$4"
  elif [ "$1" = "link" ] && [ "$2" = "add" ]; then
    mkdir -p "$TDIR/sysnet/$3"
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
  fi
  return 0
}
_r_rc=0
MESH_GRE_RB_DIR="$TDIR/rb_tmp_r" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_r" _mesh_quiesce_qca_nss_gre_l2 || _r_rc=$?
[ "$_r_rc" -eq 1 ]
[ "$(grep -c '^IP:link set dev dd_l2_n26 nomaster$' "$TDIR/ev.log")" -ge 2 ]
if grep -q '^IP:link set dev dd_l2_n26 up$' "$TDIR/ev.log"; then exit 1; fi
rm -rf "$TDIR/rb_tmp_r"
# Case P2: failed ip link del with MISMATCHED identity -> returns 1, skips mtu/master/up, keeps rollback file
rm -f "$TDIR/gre_fail"
rm -rf "$TDIR/rb_tmp_p2"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n27" "$TDIR/rb_tmp_p2"
printf '0. nss interface id=52, netdevice=dd_l2_n27\n' > "$TDIR/gre_stats_p2m"
printf '' > "$TDIR/ev.log"
_p2_seen=0
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ]; then
    return 1
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    if [ ! -f "$TDIR/p2_flag" ]; then
      printf '1\n' > "$TDIR/p2_flag"
      printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
    else
      printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.99 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
    fi
  fi
  return 0
}
rm -f "$TDIR/p2_flag"
_p2_rc=0
MESH_GRE_RB_DIR="$TDIR/rb_tmp_p2" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_p2m" _mesh_quiesce_qca_nss_gre_l2 || _p2_rc=$?
[ "$_p2_rc" -eq 1 ]
if grep -q '^IP:link set dev dd_l2_n27 mtu' "$TDIR/ev.log"; then exit 1; fi
if grep -q '^IP:link set dev dd_l2_n27 master' "$TDIR/ev.log"; then exit 1; fi
if grep -q '^IP:link set dev dd_l2_n27 up$' "$TDIR/ev.log"; then exit 1; fi
[ -n "$(ls -A "$TDIR/rb_tmp_p2" 2>/dev/null || true)" ]
rm -rf "$TDIR/rb_tmp_p2" "$TDIR/p2_flag"
# Case Q2: DNS lock contention BEFORE Pass 2 -> returns 75, zero deletions, fail flag NOT latched
rm -f "$TDIR/gre_fail"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n28"
printf '0. nss interface id=53, netdevice=dd_l2_n28\n' > "$TDIR/gre_stats_q2"
printf '' > "$TDIR/ev.log"
if command -v flock >/dev/null 2>&1; then
  (
    exec 7>"$TDIR/dm_busy.lk"
    flock -n 7
    _q2_rc=0
    MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_q2.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm_busy.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_q2" _mesh_quiesce_qca_nss_gre_l2 || _q2_rc=$?
    [ "$_q2_rc" -eq 75 ]
    [ ! -f "$TDIR/gre_fail" ]
    [ -d "$TDIR/sysnet/dd_l2_n28" ]
    [ ! -s "$TDIR/ev.log" ]
  )
fi
# Case Q3: nested DNS lock contention (MESH_QCA_GRE_HOLD_LOCK=1 with fd 9 held) -> returns 75, zero deletions, no fail latch, no retained rollback file
rm -f "$TDIR/gre_fail"
rm -rf "$TDIR/rb_tmp_q3"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n28b" "$TDIR/rb_tmp_q3"
printf '0. nss interface id=53, netdevice=dd_l2_n28b\n' > "$TDIR/gre_stats_q3"
printf '' > "$TDIR/ev.log"
if command -v flock >/dev/null 2>&1; then
  (
    exec 7>"$TDIR/dm_busy.lk"
    flock -n 7
    exec 9>"$TDIR/gre_q3.lk"
    flock -n 9
    _q3_rc=0
    MESH_QCA_GRE_HOLD_LOCK=1 MESH_GRE_RB_DIR="$TDIR/rb_tmp_q3" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_q3.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm_busy.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_q3" _mesh_quiesce_qca_nss_gre_l2 || _q3_rc=$?
    [ "$_q3_rc" -eq 75 ]
    [ ! -f "$TDIR/gre_fail" ]
    [ -d "$TDIR/sysnet/dd_l2_n28b" ]
    grep -q '^IP:-d link show dev dd_l2_n28b$' "$TDIR/ev.log"
    if grep -q '^IP:link del' "$TDIR/ev.log"; then exit 1; fi
    if grep -q '^IP:link set dev dd_l2_n28b nomaster' "$TDIR/ev.log"; then exit 1; fi
    [ -z "$(ls -A "$TDIR/rb_tmp_q3" 2>/dev/null || true)" ]
  )
fi
rm -rf "$TDIR/rb_tmp_q3"
# Case R2: caller _mesh_ensure_gretap_link aborts on failed isolation restore AND stays blocked on 2nd call (fail_f already latched)
rm -f "$TDIR/gre_fail" "$TDIR/gre_fail.iso_dd_l2_n29"
rm -rf "$TDIR/rb_tmp_r2"
mkdir -p "$TDIR/sysmod/qca_nss_gre/holders" "$TDIR/sysnet/dd_l2_n29/brport" "$TDIR/sysnet/br-lan" "$TDIR/sysnet/phy2-sta0" "$TDIR/rb_tmp_r2"
printf '1\n' > "$TDIR/sysnet/dd_l2_n29/brport/isolated"
printf '0. nss interface id=54, netdevice=dd_l2_n29\n' > "$TDIR/gre_stats_r2"
printf '' > "$TDIR/ev.log"
ip() {
  echo "IP:$*" >> "$TDIR/ev.log"
  if [ "$1" = "link" ] && [ "$2" = "del" ] && [ "$3" = "dev" ]; then
    rm -rf "$TDIR/sysnet/$4"
  elif [ "$1" = "link" ] && [ "$2" = "add" ]; then
    mkdir -p "$TDIR/sysnet/$3"
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    printf '10: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lan\n    gretap remote 172.31.253.1 local 172.31.253.13 dev phy2-sta0 ttl 64 tos inherit\n' "$5"
  fi
  return 0
}
if MESH_GRE_RB_DIR="$TDIR/rb_tmp_r2" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_r2.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm_r2.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_r2" FLAT_L2_GRETAP_ERR_FILE="$TDIR/gerr_r2" _mesh_ensure_gretap_link dd_l2_n29 172.31.253.13 172.31.253.1 phy2-sta0 br-lan; then exit 1; fi
[ -f "$TDIR/gre_fail.iso_dd_l2_n29" ]
if grep -q '^IP:link set dev dd_l2_n29 up$' "$TDIR/ev.log"; then exit 1; fi
printf '' > "$TDIR/ev.log"
if MESH_GRE_RB_DIR="$TDIR/rb_tmp_r2" MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail" MESH_QCA_GRE_LOCK="$TDIR/gre_r2.lk" DOANDUY_DNSMASQ_LOCK="$TDIR/dm_r2.lk" FLAT_L2_RESCUE_FLAG="$TDIR/no_rescue_flag" MESH_SYS_MOD="$TDIR/sysmod" MESH_SYS_NET="$TDIR/sysnet" MESH_NSS_GRE_STATS="$TDIR/gre_stats_r2" FLAT_L2_GRETAP_ERR_FILE="$TDIR/gerr_r2" _mesh_ensure_gretap_link dd_l2_n29 172.31.253.13 172.31.253.1 phy2-sta0 br-lan; then exit 1; fi
grep -q '^iso_restore_failed:dd_l2_n29$' "$TDIR/gerr_r2"
if grep -q '^IP:link set dev dd_l2_n29 up$' "$TDIR/ev.log"; then exit 1; fi
rm -rf "$TDIR/rb_tmp_r2" "$TDIR/gre_fail.iso_dd_l2_n29"
EOF_10G
  sed -n '/if \[ "${MESH_ENTERING_TEMP_MASTER:-0}" != "1" \]/,/log_mesh "Thiết bị lên Router Chính/p' "$auto_mesh" > "$_r241/tm_blk.sh"
  printf '\t\t\t\tfi\n\t\t\tfi\n\t\tfi\n' >> "$_r241/tm_blk.sh"
  busybox ash -n "$_r241/tm_blk.sh"
  busybox ash "$_r241/t10g.sh" "$_r241"
  dash "$_r241/t10g.sh" "$_r241"
  # Run behavioral Temp Master guard check under both ash & dash
  cat > "$_r241/t10g_tm.sh" << 'EOF_TM'
set -u
TDIR="$1"
MESH_UCI="doanduy_mesh"
WIFI_HELPER="$TDIR/fake_wh.lua"
TEMP_MASTER_FLAG="$TDIR/no_tm_flag"
wifi_changed=0
: > "$WIFI_HELPER"
_mesh_uci_get_committed() { echo 0; }
log_mesh() { echo "LOG:$*" >> "$TDIR/tm.log"; }
lua() { echo "LUA:$*" >> "$TDIR/tm.log"; return 2; }
: > "$TDIR/tm.log"
MESH_ENTERING_TEMP_MASTER=1
. "$TDIR/tm_blk.sh"
[ ! -s "$TDIR/tm.log" ] || exit 1
MESH_ENTERING_TEMP_MASTER=0
. "$TDIR/tm_blk.sh"
grep -q 'LUA:.*restore_orig' "$TDIR/tm.log" || exit 1
[ "$wifi_changed" = "1" ] || exit 1
EOF_TM
  busybox ash "$_r241/t10g_tm.sh" "$_r241"
  dash "$_r241/t10g_tm.sh" "$_r241"
  # Behavioral hash-cleanup test for BOTH apply_node_role and reconcile_once step-down paths
  awk '/^apply_node_role\(\) \{/,/^}$/' "$auto_mesh" \
    | sed -n '/if \[ "\$(_mesh_uci_get_committed "\$MESH_UCI" mesh\.temp_master_active/,/^\tfi$/p' \
    | sed "s|/tmp/doanduy_mesh_applied_wifi_hash|$_r241/app_wh|g" > "$_r241/hc_an.sh"
  sed -n '/_tm_cops=\$(mktemp \/tmp\/dd_mesh_tmc/,/rm -f \/tmp\/doanduy_mesh_applied_wifi_hash/p' "$auto_mesh" \
    | sed "s|/tmp/doanduy_mesh_applied_wifi_hash|$_r241/app_wh|g" > "$_r241/hc_rc.sh"
  cat > "$_r241/t10g_hc.sh" << 'EOF_HC'
set -eu
TDIR="$1"
MESH_UCI="doanduy_mesh"
_mesh_uci_get_committed() { echo 1; }
_mesh_uci_apply_isolated() { cat "$2" >> "$TDIR/uci_ops.log"; return 0; }
: > "$TDIR/uci_ops.log"
_run_hc_an() { . "$1/hc_an.sh"; }
_run_hc_rc() { . "$1/hc_rc.sh"; }
printf 'abc\n' > "$TDIR/app_wh"
_run_hc_an "$TDIR"
[ ! -e "$TDIR/app_wh" ]
printf 'def\n' > "$TDIR/app_wh"
_run_hc_rc "$TDIR"
[ ! -e "$TDIR/app_wh" ]
[ "$(grep -c '^delete mesh\.synced_wifi_hash$' "$TDIR/uci_ops.log")" -eq 2 ]
EOF_HC
  busybox ash "$_r241/t10g_hc.sh" "$_r241"
  dash "$_r241/t10g_hc.sh" "$_r241"
  # Verify both election paths pass MESH_ENTERING_TEMP_MASTER
  grep -Fq 'MESH_ENTERING_TEMP_MASTER="$_auto_entering_tm" apply_controller_role' "$auto_mesh"
  grep -q 'MESH_ENTERING_TEMP_MASTER=1 apply_controller_role' "$auto_mesh"
  # Case S: backhaul creation & existing-maintenance paths (_bh_need=1 AND 0, _cbh_need=1 AND 0) run inside GRE lock
  sed -n '/local _bh_ok_l=1/,/ethtool -K "\$_udev" gro off/p' "$auto_mesh" > "$_r241/bh_tun.sh"
  printf '\t\t\t\tfi\n\t\t\tfi\n' >> "$_r241/bh_tun.sh"
  sed -n '/local _cbh_ok_l=1/,/_mesh_apply_tun_rps "\$_bn"/p' "$auto_mesh" > "$_r241/bh_ctrl.sh"
  printf '\t\t\tfi\n' >> "$_r241/bh_ctrl.sh"
  [ -s "$_r241/bh_tun.sh" ] || exit 1
  [ -s "$_r241/bh_ctrl.sh" ] || exit 1
  grep -q '_mesh_quiesce_nss_bh_safe' "$_r241/bh_tun.sh" || exit 1
  grep -q '_mesh_quiesce_nss_bh_safe' "$_r241/bh_ctrl.sh" || exit 1
  cat > "$_r241/t10g_bh.sh" << 'EOF_BH'
set -eu
TDIR="$1"
mkdir -p "$TDIR/rdir" "$TDIR/sysnet/dd_bh_tun/brport" "$TDIR/sysnet/dd_bh_n14/brport"
: > "$TDIR/sysnet/dd_bh_tun/brport/isolated"; : > "$TDIR/sysnet/dd_bh_tun/brport/hairpin_mode"
: > "$TDIR/sysnet/dd_bh_n14/brport/isolated"; : > "$TDIR/sysnet/dd_bh_n14/brport/hairpin_mode"
ip() { echo "IP:$*" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_quiesce_qca_nss_gre_l2() { echo "QUIESCE" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_quiesce_nss_bh_safe() { echo "QSAFE" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_install_bh_loop_guard() { echo "GUARD" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_apply_bh_guard_file() { echo "AGUARD" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_apply_tun_rps() { echo "RPS:$*" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_bh_force_down_all_locked() { echo "FDOWN" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_bh_del_link_locked() { echo "DEL:$*" >> "$TDIR/bh_ev.log"; return 0; }
_mesh_bh_verify_topo_auth() { echo "AA:BB:CC:DD:EE:01|14|2|true|192.168.1.13|13|AA:BB:CC:DD:EE:13|sig1|1700000100|kfp1"; }
get_local_uplink_info() { echo "AA:BB:CC:DD:EE:13|-35|2401"; }
_mesh_bh_live_sta_auth() { return 0; }
ethtool() { echo "ETHTOOL:$*" >> "$TDIR/bh_ev.log"; return 0; }
_rdir="$TDIR/rdir"; _snet="$TDIR/sysnet"; _loc=172.31.249.14; _rem=172.31.251.13; _udev=phy1-sta0; _bh_dev=br-meshbh; _dev=br-meshbh
_c_slot=14; _p_slot=13; _p_mbss="AA:BB:CC:DD:EE:13"; _is_wired=0; _ta_sig=sig1; _ta_ts=1700000100; _gw=192.168.1.1; _sip=192.168.1.14
_bn=dd_bh_n14; _dtype=W; _ifn=rax0; _cmac="02:00:00:00:00:14"; _arg5=radio0; _st_f="$TDIR/rdir/bh_guard.state"
MESH_SYS_NET="$TDIR/sysnet"; MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail"
MESH_QCA_GRE_LOCK="$TDIR/bh_busy.lk"
MESH_GRE_LOCK_RETRIES=1
if command -v flock >/dev/null 2>&1; then
  printf '' > "$TDIR/bh_ev.log"
  (
    exec 9>"$TDIR/bh_busy.lk"
    flock -n 9
    _run_bh1() { . "$TDIR/bh_tun.sh"; }
    _run_bh2() { . "$TDIR/bh_ctrl.sh"; }
    _bh_need=1; _cbh_need=1; _run_bh1; _run_bh2
    _bh_need=0; _cbh_need=0; _run_bh1; _run_bh2
    [ ! -s "$TDIR/bh_ev.log" ]
  )
  _run_bh1() { . "$TDIR/bh_tun.sh"; }
  _run_bh2() { . "$TDIR/bh_ctrl.sh"; }
  # Positive check when lock is free: both creation paths emit QSAFE + GUARD + RPS
  printf '' > "$TDIR/bh_ev.log"
  _bh_need=1; _run_bh1
  grep -q '^QSAFE$' "$TDIR/bh_ev.log"
  grep -q '^RPS:dd_bh_tun$' "$TDIR/bh_ev.log"
  printf '' > "$TDIR/bh_ev.log"
  _cbh_need=1; _run_bh2
  grep -q '^QSAFE$' "$TDIR/bh_ev.log"
  grep -q '^RPS:dd_bh_n14$' "$TDIR/bh_ev.log"
fi
EOF_BH
  busybox ash "$_r241/t10g_bh.sh" "$_r241"
  dash "$_r241/t10g_bh.sh" "$_r241"
)
# 10h) r246: heterogeneous GRETAP underlay MTU sync (_mesh_live_underlay_mtu, _mesh_sync_node_ctrl_umtu, _mesh_apply_l2_runtime_guards, controller /32 route mtu 1500)
(
  _r246=$(mktemp -d)
  trap 'rm -rf "$_r246"' EXIT
  awk '/^_mesh_live_underlay_mtu\(\) \{/,/^\}/' "$auto_mesh" > "$_r246/mtu.sh"
  awk '/^_mesh_sync_node_ctrl_umtu\(\) \{/,/^\}/' "$auto_mesh" >> "$_r246/mtu.sh"
  sed -n '/^_mesh_apply_l2_runtime_guards() {$/,/^_mesh_teardown_l2_tunnels() {$/p' "$auto_mesh" | sed '$d' >> "$_r246/mtu.sh"
  sed -n '/local _bh_rt_dev="\${FLAT_BH_DEV:-br-meshbh}"/,/local _had_l2_tun=0/p' "$auto_mesh" | sed '$d' > "$_r246/rt_sync.sh"
  [ -s "$_r246/mtu.sh" ]
  [ -s "$_r246/rt_sync.sh" ]
  cat > "$_r246/t10h.sh" << 'EOF_10H'
set -eu
TDIR="$1"
auto_mesh="$2"
. "$TDIR/mtu.sh"
_get_lan_l3_device() { echo br-lan; }
get_active_role() { echo "$FAKE_ROLE"; }
get_mesh_sta_ifname() { echo "$FAKE_STA"; }
_mesh_mono_uptime_int() { echo "${FAKE_MONO:-120}"; }
_mesh_is_l2_mode_active() { [ "${FAKE_L2:-1}" = "1" ]; }
get_local_uplink_info() { echo "${FAKE_UBSS:-DE:D8:7C:54:8C:D8}|-40|1200"; }
_mesh_uci_get_committed() {
  case "$2" in
    mesh_sta.ssid) echo "${FAKE_STA_SSID:-DOANDUY_MESH}" ;;
    lan.gateway) echo "${FAKE_LAN_GW:-192.168.1.1}" ;;
    mesh_uplink.device) echo "${FAKE_MUP_DEV:-}" ;;
    *) echo "" ;;
  esac
}
jsonfilter() {
  case "${1:-}:${2:-}:${3:-}" in
    -e:@.underlay_mtu:)
      sed -n 's/.*"underlay_mtu":[[:space:]]*\([0-9]*\).*/\1/p'
      ;;
    *) cat >/dev/null ;;
  esac
}
logger() { :; }
nft() {
  echo "NFT:$*" >> "$TDIR/nft.log"
  if [ "$1" = "list" ] && [ "$2" = "table" ] && [ "$4" = "dd_bh_guard" ]; then
    [ -s "$TDIR/bhg_live" ] && cat "$TDIR/bhg_live" || return 1
    return 0
  elif [ "$1" = "-f" ]; then
    cat > "$TDIR/nft_in.tmp"
    if grep -q 'table bridge dd_bh_guard {' "$TDIR/nft_in.tmp"; then
      sed '/^delete table bridge dd_bh_guard$/d' "$TDIR/nft_in.tmp" > "$TDIR/bhg_live"
    fi
    return 0
  fi
  return 0
}
sysctl() { echo "SYSCTL:$*" >> "$TDIR/sysctl.log"; return 0; }
ip() {
  echo "IP:$*" >> "$TDIR/ip.log"
  if [ "$1" = "link" ] && [ "$2" = "set" ] && [ "$3" = "dev" ] && [ "$5" = "mtu" ]; then
    local _d="$4" _m="$6"
    if [ -r "$MESH_SYS_NET/$_d/maxmtu" ]; then
      local _mx
      _mx=$(cat "$MESH_SYS_NET/$_d/maxmtu")
      [ "$_m" -le "$_mx" ] || return 1
    fi
    printf '%s\n' "$_m" > "$MESH_SYS_NET/$_d/mtu"
    return 0
  fi
  return 0
}

SN="$TDIR/sysnet"
SM="$TDIR/sysmod"
mkdir -p "$SN/br-meshbh/brif" "$SN/phy2-ap0" "$SN/dd_bh_n14" "$SN/br-lan" "$SN/dd_l2_tun" "$SM/ip_gre/parameters"
printf '1\n' > "$SM/ip_gre/parameters/log_ecn_error"
printf '1500\n' > "$SN/br-meshbh/mtu"
printf '1500\n' > "$SN/phy2-ap0/mtu"
printf '1550\n' > "$SN/phy2-ap0/maxmtu"
printf '1500\n' > "$SN/dd_bh_n14/mtu"
printf '1500\n' > "$SN/dd_bh_n14/maxmtu"
ln -s "$SN/phy2-ap0" "$SN/br-meshbh/brif/phy2-ap0"
ln -s "$SN/dd_bh_n14" "$SN/br-meshbh/brif/dd_bh_n14"
: > "$TDIR/ip.log"; : > "$TDIR/nft.log"; : > "$TDIR/sysctl.log"

# Controller with ath11k phys port -> raises phys + br-meshbh to 1550, keeps dd_bh_n14 at 1500, isolates sysfs/sysctl
MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TEST_ENABLE_MTU_GUARD=1 FAKE_ROLE=controller _mesh_apply_l2_runtime_guards "dd_l2_n10" "br-meshbh"
[ "$(cat "$SN/phy2-ap0/mtu")" = "1550" ]
[ "$(cat "$SN/br-meshbh/mtu")" = "1550" ]
[ "$(cat "$SN/dd_bh_n14/mtu")" = "1500" ]
[ "$(cat "$SM/ip_gre/parameters/log_ecn_error")" = "0" ]
[ ! -s "$TDIR/sysctl.log" ]
[ "$(MESH_SYS_NET="$SN" _mesh_live_underlay_mtu controller)" = "1550" ]

# Controller with mt_wifi port (maxmtu=1500) -> keeps br-meshbh at 1500
printf '1500\n' > "$SN/phy2-ap0/mtu"
printf '1500\n' > "$SN/phy2-ap0/maxmtu"
MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TEST_ENABLE_MTU_GUARD=1 FAKE_ROLE=controller _mesh_apply_l2_runtime_guards "dd_l2_n11" "br-meshbh"
[ "$(cat "$SN/br-meshbh/mtu")" = "1500" ]
[ "$(MESH_SYS_NET="$SN" _mesh_live_underlay_mtu controller)" = "1500" ]

# Controller with empty brif -> 1500
rm -f "$SN/br-meshbh/brif/phy2-ap0" "$SN/br-meshbh/brif/dd_bh_n14"
printf '1550\n' > "$SN/br-meshbh/mtu"
MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TEST_ENABLE_MTU_GUARD=1 FAKE_ROLE=controller _mesh_apply_l2_runtime_guards "dd_l2_n10" "br-meshbh"
[ "$(cat "$SN/br-meshbh/mtu")" = "1500" ]
[ "$(MESH_SYS_NET="$SN" _mesh_live_underlay_mtu controller)" = "1500" ]

# Node STA fail-closed MTU tests
mkdir -p "$SN/phy2-sta0"
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550\n' > "$SN/phy2-sta0/maxmtu"
printf '1\n' > "$TDIR/td"
rm -f "$TDIR/ctrl_umtu"

# Absent cache -> MUST downgrade 1550 -> 1500
CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

# Fresh valid cache -> upgrades 1500 -> 1550
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_MONO=120 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1550" ]
[ "$(MESH_SYS_NET="$SN" MESH_TIER_DEPTH_FILE="$TDIR/td" FAKE_STA=phy2-sta0 _mesh_live_underlay_mtu node)" = "1550" ]

# Stale (>180s), mismatched gateway, and mismatched BSSID -> downgrade 1550 -> 1500
FAKE_MONO=350 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

printf '1550\n' > "$SN/phy2-sta0/mtu"
FAKE_MONO=120 FAKE_LAN_GW=192.168.9.1 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

printf '1550\n' > "$SN/phy2-sta0/mtu"
FAKE_MONO=120 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=AA:BB:CC:DD:EE:99 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

# Cap to 1500 when ctrl_umtu=1500, tier_depth=2, or _R relay SSID
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1500|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
FAKE_MONO=120 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
printf '2\n' > "$TDIR/td"
CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]
[ "$(MESH_SYS_NET="$SN" MESH_TIER_DEPTH_FILE="$TDIR/td" FAKE_STA=phy2-sta0 _mesh_live_underlay_mtu node)" = "1500" ]

printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1\n' > "$TDIR/td"
CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH_R FAKE_ROLE=node FAKE_STA=phy2-sta0 MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_apply_l2_runtime_guards "dd_l2_tun" "phy2-sta0"
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

# _mesh_sync_node_ctrl_umtu: missing underlay_mtu purges cache, downgrades STA 1550->1500, and installs dd_mesh_mss
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
: > "$TDIR/nft.log"
CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_sync_node_ctrl_umtu '{"role":"controller"}' "192.168.1.1" "0"
[ ! -e "$TDIR/ctrl_umtu" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]
grep -q 'NFT:-f -' "$TDIR/nft.log"

# _mesh_sync_node_ctrl_umtu: wired marker or mesh_uplink.device purges cache and NEVER mutates MTU
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
: > "$TDIR/ip.log"; : > "$TDIR/wired_on"
CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/wired_on" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_sync_node_ctrl_umtu '{"underlay_mtu":1500}' "192.168.1.1" "0"
[ ! -e "$TDIR/ctrl_umtu" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1550" ]
[ ! -s "$TDIR/ip.log" ]

printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
FAKE_MUP_DEV=eth1 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_sync_node_ctrl_umtu '{"underlay_mtu":1500}' "192.168.1.1" "0"
[ ! -e "$TDIR/ctrl_umtu" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1550" ]
[ ! -s "$TDIR/ip.log" ]

# _mesh_sync_node_ctrl_umtu with preserve_ts=1 keeps original timestamp (never extends 180s freshness window)
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
FAKE_MUP_DEV="" FAKE_MONO=250 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_sync_node_ctrl_umtu '{"underlay_mtu":1550}' "192.168.1.1" "0" "" 1
[ "$(cat "$TDIR/ctrl_umtu")" = "1550|192.168.1.1|DE:D8:7C:54:8C:D8|100" ]

# Missing cache on _preserve_ts=1 stays absent (never creates fresh timestamp from unchanged snapshot)
rm -f "$TDIR/ctrl_umtu"
FAKE_MUP_DEV="" FAKE_MONO=250 CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 _mesh_sync_node_ctrl_umtu '{"underlay_mtu":1550}' "192.168.1.1" "0" "" 1
[ ! -e "$TDIR/ctrl_umtu" ]

# get_mesh_peers_json node-branch failure paths (failed ping & empty HTTP response) purge cache and downgrade STA 1550->1500
sed -n '/^get_mesh_peers_json() {$/,/^	\[ "\$role" = "controller" \]/p' "$auto_mesh" \
  | sed -e '$d' \
        -e "s|/tmp/master_topo_auth.json|$TDIR/master_topo_auth.json|g" \
        -e "s|/tmp/master_ctrl_topo.json|$TDIR/master_ctrl_topo.json|g" \
        -e "s|/tmp/master_topo_cache.json|$TDIR/master_topo_cache.json|g" \
        -e "s|/tmp/dd_topo_hwm|$TDIR/dd_topo_hwm|g" \
        -e "s|/tmp/\.dd_mtopo|$TDIR/.dd_mtopo|g" \
        -e "s|/www/mesh_ctrl_topo.json|$TDIR/www_mesh_ctrl_topo.json|g" \
  > "$TDIR/gpj_node.sh"
printf '}\n' >> "$TDIR/gpj_node.sh"
. "$TDIR/gpj_node.sh"
_mesh_sync_ctrl_marp() { :; }
get_upstream_gateway() { echo 192.168.1.1; }
_mesh_fetch_cluster_mwan_cache() { :; }
_mesh_pull_cluster_mwan_locked() { :; }
json_esc() { printf '%s' "$1"; }
ping() { return "${FAKE_PING_RC:-1}"; }
fetch_http_fast() { printf '%s' "${FAKE_HTTP:-}"; }
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
FAKE_PING_RC=1 FAKE_HTTP="" FAKE_MUP_DEV="" FAKE_MONO=120 LOCAL_MAC_CACHE="02:00:00:00:00:10" LOCAL_NAME_CACHE="n10" LOCAL_MODEL_CACHE="m10" CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 get_mesh_peers_json node 192.168.1.10 "" >/dev/null
[ ! -e "$TDIR/ctrl_umtu" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
FAKE_PING_RC=0 FAKE_HTTP="" FAKE_MUP_DEV="" FAKE_MONO=120 LOCAL_MAC_CACHE="02:00:00:00:00:10" LOCAL_NAME_CACHE="n10" LOCAL_MODEL_CACHE="m10" CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 get_mesh_peers_json node 192.168.1.10 "" >/dev/null
[ ! -e "$TDIR/ctrl_umtu" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]

# Real get_mesh_peers_json node-branch test with authenticated topology fixture:
# 1) stable BSSID positive control -> writes 1550 cache and allows phy2-sta0 mtu 1550
# 2) mid-fetch BSSID swap during fetch_http_fast -> rejects 1550 cache and downgrades phy2-sta0 1550->1500
_mesh_topo_sig() { echo "aabbccddeeff0011"; }
_mesh_topo_kfp() { echo "1122334455667788"; }
_mesh_topo_hwm_file() { echo "$TDIR/hwm_ts"; }
jsonfilter() {
  local _src="" _expr="" _has_i=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -i) _src=$(cat "$2" 2>/dev/null || true); _has_i=1; shift 2 ;;
      -e) _expr="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  [ "$_has_i" -eq 1 ] || _src=$(cat 2>/dev/null || true)
  case "$_expr" in
    @.role) printf '%s' "$_src" | sed -n 's/.*"role"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.mesh_ssid) printf '%s' "$_src" | sed -n 's/.*"mesh_ssid"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.master_ip) printf '%s' "$_src" | sed -n 's/.*"master_ip"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.topo_sig) printf '%s' "$_src" | sed -n 's/.*"topo_sig"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.routed_incomplete) printf '%s' "$_src" | sed -n 's/.*"routed_incomplete"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p' ;;
    @.ts) printf '%s' "$_src" | sed -n 's/.*"ts"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.underlay_mtu) printf '%s' "$_src" | sed -n 's/.*"underlay_mtu"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.peer_count) printf '%s' "$_src" | sed -n 's/.*"peer_count"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.authorized_peer_count) printf '%s' "$_src" | sed -n 's/.*"authorized_peer_count"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.topo_ver) printf '%s' "$_src" | sed -n 's/.*"topo_ver"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.master_bssid) printf '%s' "$_src" | sed -n 's/.*"master_bssid"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    *) : ;;
  esac
}
lua() { return 0; }
_fake_ts=$(date +%s)
_fake_mtopo=$(printf '{\n  "topo_ver": 2,\n  "master_bssid": "02:00:00:00:01:01",\n  "role": "controller",\n  "mesh_ssid": "DOANDUY_MESH",\n  "master_ip": "192.168.1.1",\n  "ts": %s,\n  "topo_sig": "aabbccddeeff0011",\n  "routed_incomplete": false,\n  "underlay_mtu": 1550,\n  "peer_count": 1,\n  "authorized_peer_count": 1,\n  "peers": [{"ip":"192.168.1.10"}]\n}\n' "$_fake_ts")
rm -f "$TDIR/hwm_ts" "$TDIR/ctrl_umtu" "$TDIR/master_topo_auth.json" "$TDIR/master_ctrl_topo.json" "$TDIR/master_topo_cache.json" "$TDIR/www_mesh_ctrl_topo.json"
printf '1500\n' > "$SN/phy2-sta0/mtu"
FAKE_PING_RC=0 FAKE_HTTP="$_fake_mtopo" FAKE_MUP_DEV="" FAKE_MONO=120 LOCAL_MAC_CACHE="02:00:00:00:00:10" LOCAL_NAME_CACHE="n10" LOCAL_MODEL_CACHE="m10" CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 FAKE_UBSS=DE:D8:7C:54:8C:D8 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 get_mesh_peers_json node 192.168.1.10 "" >/dev/null
[ "$(cat "$TDIR/ctrl_umtu")" = "1550|192.168.1.1|DE:D8:7C:54:8C:D8|120" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1550" ]

# Same authenticated fixture with a real BSSID swap inside fetch_http_fast -> MUST reject and downgrade 1550->1500
_fake_ts2=$((_fake_ts + 1))
_fake_mtopo2=$(printf '{\n  "topo_ver": 2,\n  "master_bssid": "02:00:00:00:01:01",\n  "role": "controller",\n  "mesh_ssid": "DOANDUY_MESH",\n  "master_ip": "192.168.1.1",\n  "ts": %s,\n  "topo_sig": "aabbccddeeff0011",\n  "routed_incomplete": false,\n  "underlay_mtu": 1550,\n  "peer_count": 1,\n  "authorized_peer_count": 1,\n  "peers": [{"ip":"192.168.1.10"}]\n}\n' "$_fake_ts2")
printf '0\n' > "$TDIR/ub_cnt"
printf '1550\n' > "$SN/phy2-sta0/mtu"
printf '1550|192.168.1.1|DE:D8:7C:54:8C:D8|100\n' > "$TDIR/ctrl_umtu"
get_local_uplink_info() {
  if [ "$(cat "$TDIR/ub_cnt")" = "0" ]; then
    echo "DE:D8:7C:54:8C:D8|-40|1200"
  else
    echo "AA:BB:CC:DD:EE:99|-40|1200"
  fi
}
fetch_http_fast() {
  printf '1\n' > "$TDIR/ub_cnt"
  printf '%s' "$FAKE_HTTP"
}
FAKE_PING_RC=0 FAKE_HTTP="$_fake_mtopo2" FAKE_MUP_DEV="" FAKE_MONO=120 LOCAL_MAC_CACHE="02:00:00:00:00:10" LOCAL_NAME_CACHE="n10" LOCAL_MODEL_CACHE="m10" CFG_SSID=DOANDUY_MESH FAKE_STA_SSID=DOANDUY_MESH FAKE_ROLE=node FAKE_STA=phy2-sta0 FAKE_LAN_GW=192.168.1.1 DOANDUY_MESH_TEST_SKIP_KERNEL="" WIRED_WAN_MARKER="$TDIR/no_wired" MESH_SYS_NET="$SN" MESH_SYS_MOD="$SM" MESH_TIER_DEPTH_FILE="$TDIR/td" MESH_CTRL_UMTU_FILE="$TDIR/ctrl_umtu" MESH_TEST_ENABLE_MTU_GUARD=1 get_mesh_peers_json node 192.168.1.10 "" >/dev/null
[ ! -e "$TDIR/ctrl_umtu" ]
[ "$(cat "$SN/phy2-sta0/mtu")" = "1500" ]
get_local_uplink_info() { echo "${FAKE_UBSS:-DE:D8:7C:54:8C:D8}|-40|1200"; }
fetch_http_fast() { printf '%s' "${FAKE_HTTP:-}"; }

# Controller /32 route mtu 1500 sync tests (mt_wifi, idempotent, ath11k cleanup, ath11k relay strip)
run_rt() {
  _bh_ip="$1"; _bh_need_mtu1500="$2"; _bh_pr_mbss="$3"; _bh_pr_td="$4"; _bh_cur_rts="$5"
  FLAT_BH_DEV=br-meshbh; FLAT_BH_PFX=172.31.253; MAX_MESH_TIER=5
  . "$TDIR/rt_sync.sh"
}
: > "$TDIR/ip.log"
run_rt 172.31.253.11 1 "" 1 "172.31.253.0/24 proto kernel scope link src 172.31.253.1"
grep -q 'IP:route replace 172.31.253.11/32 dev br-meshbh src 172.31.253.1 mtu 1500' "$TDIR/ip.log"
: > "$TDIR/ip.log"
run_rt 172.31.253.11 1 "" 1 "172.31.253.11 scope link src 172.31.253.1 mtu 1500"
[ ! -s "$TDIR/ip.log" ]
: > "$TDIR/ip.log"
run_rt 172.31.253.10 0 "" 1 "172.31.253.10 scope link src 172.31.253.1 mtu 1500"
grep -q 'IP:route del 172.31.253.10/32 dev br-meshbh' "$TDIR/ip.log"
: > "$TDIR/ip.log"
run_rt 172.31.253.10 0 "AA:BB:CC:DD:EE:02" 1 "172.31.253.10 scope link src 172.31.253.1 mtu 1500"
grep -q 'IP:route replace 172.31.253.10/32 dev br-meshbh src 172.31.253.1$' "$TDIR/ip.log"
EOF_10H
  busybox ash "$_r246/t10h.sh" "$_r246" "$auto_mesh"
  dash "$_r246/t10h.sh" "$_r246" "$auto_mesh"
)
echo "r239+r241+r242+r246 regression checks passed."

# r247: sta_mac L2 child completeness via REAL Controller emit -> ALL 3 consumers + REAL _m_same_snap writer + independent TTL90 vs first_mono<=180 + cold-start lock check
(
  _r247=$(mktemp -d)
  trap 'rm -rf "$_r247"' EXIT
  _mp_src="$mod_dir/root/www/cgi-bin/mesh_probe"
  sed -n '/^_mesh_hmac_sha256() {$/,/^}/p' "$auto_mesh" > "$_r247/fn.sh"
  sed -n '/^_mesh_relay_auth_sig() {$/,/^}/p' "$auto_mesh" >> "$_r247/fn.sh"
  sed -n '/^_mesh_auth_lookup_self_tier() {$/,/^}/p' "$auto_mesh" | sed "s|/tmp/master_topo_auth.json|$_r247/mta.json|g" >> "$_r247/fn.sh"
  sed -n '/^_mesh_get_scan_descendant_guard() {$/,/^}/p' "$auto_mesh" | sed "s|/tmp/master_topo_auth.json|$_r247/mta.json|g" >> "$_r247/fn.sh"
  sed -n '/^ensure_node_relay_ap() {$/,/^}/p' "$auto_mesh" | sed "s|/tmp/doanduy_mesh_tier_depth|$_r247/td|g; s|/var/lock/doanduy_mesh_relay.lock|$_r247/rlk|g" >> "$_r247/fn.sh"
  # Extract REAL Controller two-phase MAC claim + emit block
  sed -n '/# Two-phase global MAC ownership/,/\[ -n "\$_tmp_catt" \] && rm -f "\$_tmp_catt"/p' "$auto_mesh" > "$_r247/ctrl_emit.sh"
  # Extract REAL refresh_status_cache L2 completeness check block
  sed -n '/elif \[ -n "\$(printf .*_l2_cmacs/,/^\t\t\tfi$/p' "$auto_mesh" | sed -e '1s/^			elif/if/' -e "s|/tmp/master_topo_auth.json|$_r247/mta.json|g" > "$_r247/rsc_l2.sh"
  # Extract REAL mesh_probe LIVE_ST check block
  sed -n '/_kfp_p=\$(printf/,/^\t\t\telse$/p' "$_mp_src" | sed -e '$d' -e "s|/tmp/master_topo_auth.json|$_r247/mta.json|g" > "$_r247/mp_l2.sh"
  printf '\t\t\tfi\n' >> "$_r247/mp_l2.sh"
  # Extract REAL get_mesh_peers_json node-branch (_m_same_snap=1 writer)
  sed -n '/^get_mesh_peers_json() {$/,/^	\[ "\$role" = "controller" \]/p' "$auto_mesh" \
    | sed -e '$d' \
          -e "s|/tmp/master_topo_auth.json|$_r247/mta.json|g" \
          -e "s|/tmp/master_ctrl_topo.json|$_r247/mct.json|g" \
          -e "s|/tmp/master_topo_cache.json|$_r247/mtc.json|g" \
          -e "s|/tmp/dd_topo_hwm|$_r247/hwm|g" \
          -e "s|/tmp/\.dd_mtopo|$_r247/.dd_mtopo|g" \
          -e "s|/www/mesh_ctrl_topo.json|$_r247/www_mct.json|g" \
    > "$_r247/gpj_node.sh"
  printf '}\n' >> "$_r247/gpj_node.sh"

  cat <<'EOF_R247' > "$_r247/run.sh"
set -eu
TDIR="$1"
. "$TDIR/fn.sh"
. "$TDIR/gpj_node.sh"
CFG_KEY="ClusterKey#2026!R247"
CFG_SSID="DOANDUY_MESH"
DEFAULT_MESH_KEY="DoanduyMesh@2026!Sec"
CFG_RELAY_AP=1
MAX_MESH_TIER=5
_mesh_topo_kfp() { echo "aabbccddeeff0011"; }
_mesh_topo_sig() { echo "aabbccddeeff0011"; }
_mesh_topo_hwm_file() { echo "$TDIR/hwm_ts"; }
_mesh_mono_uptime_int() { echo "${FAKE_NM:-200}"; }
_mesh_sync_ctrl_marp() { :; }
_mesh_sync_node_ctrl_umtu() { :; }
_mesh_fetch_cluster_mwan_cache() { :; }
_mesh_pull_cluster_mwan_locked() { :; }
get_upstream_gateway() { echo "192.168.1.1"; }
get_node_ip() { echo "192.168.1.10"; }
_mesh_uci_get_committed() { echo "${FAKE_STA_SSID:-DOANDUY_MESH_R}"; }
_mesh_get_live_direct_child_macs() { printf '%s\n' "${FAKE_LIVE_MAC:-02:11:22:33:44:14}"; return 0; }
json_esc() { printf '%s' "$1"; }
_calc_mesh_tq() { echo 200; }
ping() { return 0; }
fetch_http_fast() { printf '%s' "${FAKE_HTTP:-}"; }
jsonfilter() {
  local _src="" _expr="" _has_i=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -i) _src=$(cat "$2" 2>/dev/null || true); _has_i=1; shift 2 ;;
      -e) _expr="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  [ "$_has_i" -eq 1 ] || _src=$(cat 2>/dev/null || true)
  case "$_expr" in
    @.role) printf '%s' "$_src" | sed -n 's/.*"role"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.mesh_ssid) printf '%s' "$_src" | sed -n 's/.*"mesh_ssid"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.master_ip) printf '%s' "$_src" | sed -n 's/.*"master_ip"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.gw) printf '%s' "$_src" | sed -n 's/.*"gw"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.ssid) printf '%s' "$_src" | sed -n 's/.*"ssid"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.kfp) printf '%s' "$_src" | sed -n 's/.*"kfp"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.sig) printf '%s' "$_src" | sed -n 's/.*"sig"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.topo_sig) printf '%s' "$_src" | sed -n 's/.*"topo_sig"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    @.routed_incomplete) printf '%s' "$_src" | sed -n 's/.*"routed_incomplete"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p' ;;
    @.ts) printf '%s' "$_src" | sed -n 's/.*"ts"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.peer_count) printf '%s' "$_src" | sed -n 's/.*"peer_count"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.authorized_peer_count) printf '%s' "$_src" | sed -n 's/.*"authorized_peer_count"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.topo_ver) printf '%s' "$_src" | sed -n 's/.*"topo_ver"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' ;;
    @.master_bssid) printf '%s' "$_src" | sed -n 's/.*"master_bssid"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ;;
    *) : ;;
  esac
}

# 1) _mesh_relay_auth_sig 12-arg backward compat vs 13-arg sta_mac binding
_s12=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.1.14" "AA:00:00:00:00:14" "1798000000" "n1" "" "true" "DE:00:00:00:00:10" "2" "false")
_s12e=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.1.14" "AA:00:00:00:00:14" "1798000000" "n1" "" "true" "DE:00:00:00:00:10" "2" "false" "")
_s13=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.1.14" "AA:00:00:00:00:14" "1798000000" "n1" "" "true" "DE:00:00:00:00:10" "2" "false" "02:11:22:33:44:14")
_s13b=$(_mesh_relay_auth_sig "$CFG_KEY" "$CFG_SSID" "node" "192.168.1.14" "AA:00:00:00:00:14" "1798000000" "n1" "" "true" "DE:00:00:00:00:10" "2" "false" "02:11:22:33:44:99")
[ "${#_s12}" -eq 64 ] || exit 1
[ "$_s12" = "$_s12e" ] || exit 1
[ "$_s13" != "$_s12" ] || exit 1
[ "$_s13" != "$_s13b" ] || exit 1

if lua -e 'require("cjson.safe")' 2>/dev/null; then
  # 2) REAL Controller emit -> ALL 3 REAL consumers:
  # Case A: B(.12).sta_mac collides with A(.14).mac (02:00:00:00:00:14) -> routed_incomplete=true, B sta_mac="", A mac_ambig=true, ALL 3 consumers reject!
  _run_ctrl_emit() {
    _claimed_mac_owner=" "; _ambig_macs=" "; _routed_inc="false"; _cip_to_aip_map=" "; peer_list=""; peer_count=0; auth_peer_count=0; _peer_tq_map=" "
    _tmp_tn_out="$TDIR/tn.out"; _tmp_catt="$TDIR/catt.out"; : > "$_tmp_catt"
    printf '%s\n' "$1" > "$_tmp_tn_out"
    . "$TDIR/ctrl_emit.sh"
  }
  _run_ctrl_emit "$(printf '192.168.1.10|192.168.1.1|02:00:00:00:00:10|02:11:22:33:44:10|n10|m10|DE:00:00:00:00:10|-40 dBm|1|0|true|220\n192.168.1.14|192.168.1.10|02:00:00:00:00:14|02:11:22:33:44:14|n14|m14||-45 dBm|2|0|false|200\n192.168.1.12|192.168.1.1|02:00:00:00:00:12|02:00:00:00:00:14|n12|m12||-42 dBm|1|0|false|210')"
  [ "$_routed_inc" = "true" ] || exit 1
  printf '%s' "$peer_list" | grep -q '"ip":"192.168.1.12".*"sta_mac":""' || exit 1
  printf '%s' "$peer_list" | grep -q '"ip":"192.168.1.14".*"mac_ambig":true' || exit 1
  printf '{"mono":190,"first_mono":100,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1798000000,"kfp":"aabbccddeeff0011","sig":"00","routed_incomplete":%s,"peers":[%s]}\n' "$_routed_inc" "$peer_list" > "$TDIR/mta.json"
  # 2a) Guard rejects
  _ga=$(FAKE_NM=200 FAKE_LIVE_MAC="02:00:00:00:00:14" _mesh_get_scan_descendant_guard)
  printf '%s\n' "$_ga" | grep -qx '__DENY_RELAY__' || exit 1
  # 2b) REAL refresh_status_cache L2 block rejects
  _ni_cinc="false"; up_gw="192.168.1.1"; lip="192.168.1.10"; _l2_cmacs="02:00:00:00:00:14"; FAKE_NM=200
  . "$TDIR/rsc_l2.sh"
  [ "$_ni_cinc" = "true" ] || exit 1
  # 2c) REAL mesh_probe LIVE_ST block (IS_L2=1, even with d.children containing the MAC!) rejects
  _live_st_ok=1; _live_st_err=0; _live_st_macs="02:00:00:00:00:14,"; _key="$CFG_KEY"; _ssid="$CFG_SSID"; _ip="192.168.1.10"; _cinc="false"
  _info_raw='{"children":[{"mac":"02:00:00:00:00:14"}]}'
  mkdir -p "$TDIR/bin"
  cat > "$TDIR/bin/cut" <<'EOC'
#!/bin/sh
if [ "${2:-}" = "/proc/uptime" ]; then echo 200; else exec /usr/bin/cut "$@"; fi
EOC
  cat > "$TDIR/bin/uci" <<'EOC'
#!/bin/sh
case "$*" in *network.lan.gateway*) echo 192.168.1.1 ;; *network.mesh_uplink.ipaddr*) echo 172.31.253.10 ;; *) exit 1 ;; esac
EOC
  chmod +x "$TDIR/bin/cut" "$TDIR/bin/uci"
  PATH="$TDIR/bin:$PATH" . "$TDIR/mp_l2.sh"
  [ "$_cinc" = "true" ] || exit 1

  # Case A2: Same colliding topology (A.mac ambiguous, A.sta_mac=02:11:22:33:44:14 unique) -> both completeness signers ACCEPT clean STA MAC while guard still denies!
  _ga2=$(FAKE_NM=200 FAKE_LIVE_MAC="02:11:22:33:44:14" _mesh_get_scan_descendant_guard)
  printf '%s\n' "$_ga2" | grep -qx '__DENY_RELAY__' || exit 1
  _ni_cinc="false"; _l2_cmacs="02:11:22:33:44:14"; FAKE_NM=200
  . "$TDIR/rsc_l2.sh"
  [ "$_ni_cinc" = "false" ] || exit 1
  _live_st_macs="02:11:22:33:44:14,"; _cinc="false"; _info_raw='{"children":[]}'
  PATH="$TDIR/bin:$PATH" . "$TDIR/mp_l2.sh"
  [ "$_cinc" = "false" ] || exit 1

  # Case B: Non-colliding direct child (sta_mac != mac) -> ALL 3 REAL consumers ACCEPT!
  _run_ctrl_emit "$(printf '192.168.1.10|192.168.1.1|02:00:00:00:00:10|02:11:22:33:44:10|n10|m10|DE:00:00:00:00:10|-40 dBm|1|0|true|220\n192.168.1.14|192.168.1.10|02:00:00:00:00:14|02:11:22:33:44:14|n14|m14||-45 dBm|2|0|false|200')"
  [ "$_routed_inc" = "false" ] || exit 1
  printf '{"mono":190,"first_mono":100,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1798000000,"kfp":"aabbccddeeff0011","sig":"00","routed_incomplete":%s,"peers":[%s]}\n' "$_routed_inc" "$peer_list" > "$TDIR/mta.json"
  _gb=$(FAKE_NM=200 FAKE_LIVE_MAC="02:11:22:33:44:14" _mesh_get_scan_descendant_guard)
  ! printf '%s\n' "$_gb" | grep -qx '__DENY_RELAY__' || exit 1
  _ni_cinc="false"; _l2_cmacs="02:11:22:33:44:14"; FAKE_NM=200
  . "$TDIR/rsc_l2.sh"
  [ "$_ni_cinc" = "false" ] || exit 1
  _live_st_macs="02:11:22:33:44:14,"; _cinc="false"; _info_raw='{"children":[]}'
  PATH="$TDIR/bin:$PATH" . "$TDIR/mp_l2.sh"
  [ "$_cinc" = "false" ] || exit 1

  # Case C: Cross-branch sta_mac (valid, parent_ip != self) -> guard rejects
  printf '{"mono":190,"first_mono":100,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1798000000,"kfp":"aabbccddeeff0011","sig":"00","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","parent_ip":"192.168.1.1","mac":"02:00:00:00:00:10","sta_mac":"02:11:22:33:44:10","mesh_bssid":"DE:00:00:00:00:10","tier_depth":1,"relay_ap":true},{"ip":"192.168.1.14","parent_ip":"192.168.1.1","mac":"02:00:00:00:00:14","sta_mac":"02:11:22:33:44:14","mesh_bssid":"","tier_depth":2,"relay_ap":false}]}\n' > "$TDIR/mta.json"
  _gc=$(FAKE_NM=200 FAKE_LIVE_MAC="02:11:22:33:44:14" _mesh_get_scan_descendant_guard)
  printf '%s\n' "$_gc" | grep -qx '__DENY_RELAY__' || exit 1

  # 3) REAL get_mesh_peers_json node-branch _m_same_snap=1 writer tests
  _now_ts=$(date +%s)
  _same_mtopo=$(printf '{\n  "topo_ver": 2,\n  "master_bssid": "",\n  "role": "controller",\n  "mesh_ssid": "DOANDUY_MESH",\n  "master_ip": "192.168.1.1",\n  "ts": %s,\n  "topo_sig": "aabbccddeeff0011",\n  "routed_incomplete": false,\n  "peer_count": 1,\n  "authorized_peer_count": 1,\n  "peers": [{"ip":"192.168.1.10","tier_depth":3}]\n}\n' "$_now_ts")
  mkdir -p "$TDIR/hwm"
  printf '%s\n' "$_now_ts" > "$TDIR/hwm_ts"
  # 3a) Valid refresh within first_mono + 180 -> updates mono=250, preserves first_mono=100
  printf '{"topo_ver":2,"master_bssid":"","mono":190,"first_mono":100,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":%s,"kfp":"aabbccddeeff0011","sig":"aabbccddeeff0011","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","tier_depth":3}]}\n' "$_now_ts" > "$TDIR/mta.json"
  FAKE_NM=250 FAKE_HTTP="$_same_mtopo" get_mesh_peers_json node 192.168.1.10 "" >/dev/null
  grep -q '"mono":250,"first_mono":100,' "$TDIR/mta.json" || exit 1
  # 3b) Beyond first_mono + 180 (nm=285) -> MUST NOT refresh mono
  FAKE_NM=285 FAKE_HTTP="$_same_mtopo" get_mesh_peers_json node 192.168.1.10 "" >/dev/null
  grep -q '"mono":250,"first_mono":100,' "$TDIR/mta.json" || exit 1
  # 3c) Malformed mono=190.5 or first_mono="bad" -> writer MUST NOT launder into valid cache!
  for _bad_w in \
    "{\"topo_ver\":2,\"master_bssid\":\"\",\"mono\":190.5,\"first_mono\":100,\"gw\":\"192.168.1.1\",\"up_gw\":\"192.168.1.1\",\"ssid\":\"DOANDUY_MESH\",\"ts\":${_now_ts},\"kfp\":\"aabbccddeeff0011\",\"sig\":\"aabbccddeeff0011\",\"routed_incomplete\":false,\"peers\":[{\"ip\":\"192.168.1.10\",\"tier_depth\":3}]}" \
    "{\"topo_ver\":2,\"master_bssid\":\"\",\"mono\":190,\"first_mono\":\"bad\",\"gw\":\"192.168.1.1\",\"up_gw\":\"192.168.1.1\",\"ssid\":\"DOANDUY_MESH\",\"ts\":${_now_ts},\"kfp\":\"aabbccddeeff0011\",\"sig\":\"aabbccddeeff0011\",\"routed_incomplete\":false,\"peers\":[{\"ip\":\"192.168.1.10\",\"tier_depth\":3}]}"; do
    printf '%s\n' "$_bad_w" > "$TDIR/mta.json"
    FAKE_NM=210 FAKE_HTTP="$_same_mtopo" get_mesh_peers_json node 192.168.1.10 "" >/dev/null
    ! grep -q '"mono":210,' "$TDIR/mta.json" || exit 1
    if FAKE_NM=210 _mesh_auth_lookup_self_tier 192.168.1.1 192.168.1.10 5 >/dev/null 2>&1; then exit 1; fi
  done

  # 4) Independent TTL90 vs first_mono<=180 checks
  printf '{"mono":250,"first_mono":100,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1798000000,"kfp":"aabbccddeeff0011","sig":"00","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","tier_depth":3}]}\n' > "$TDIR/mta.json"
  [ "$(FAKE_NM=280 _mesh_auth_lookup_self_tier 192.168.1.1 192.168.1.10 5)" = "3" ] || exit 1
  if FAKE_NM=281 _mesh_auth_lookup_self_tier 192.168.1.1 192.168.1.10 5 >/dev/null 2>&1; then exit 1; fi
  printf '{"mono":150,"first_mono":100,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1798000000,"kfp":"aabbccddeeff0011","sig":"00","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","tier_depth":3}]}\n' > "$TDIR/mta.json"
  if FAKE_NM=241 _mesh_auth_lookup_self_tier 192.168.1.1 192.168.1.10 5 >/dev/null 2>&1; then exit 1; fi

  # 5) ensure_node_relay_ap() cold-start fetches OUTSIDE MESH_RELAY_LOCK (verified via independent FD 9)
  rm -f "$TDIR/mta.json" "$TDIR/calls.log"
  printf '3\n' > "$TDIR/td"
  get_mesh_cfg() { :; }
  get_mesh_peers_json() {
    ( flock -n 9 ) 9>>"$TDIR/rlk" || exit 1
    printf 'FETCH:%s:%s\n' "$1" "$2" >> "$TDIR/calls.log"
    printf '{"mono":200,"first_mono":200,"gw":"192.168.1.1","up_gw":"192.168.1.1","ssid":"DOANDUY_MESH","ts":1798000000,"kfp":"aabbccddeeff0011","sig":"00","routed_incomplete":false,"peers":[{"ip":"192.168.1.10","tier_depth":3}]}\n' > "$TDIR/mta.json"
  }
  _ensure_node_relay_ap_locked() {
    if ( flock -n 9 ) 9>>"$TDIR/rlk"; then exit 1; fi
    printf 'LOCKED:%s:%s\n' "$1" "$(FAKE_NM=200 _mesh_auth_lookup_self_tier 192.168.1.1 192.168.1.10 5)" >> "$TDIR/calls.log"
  }
  FAKE_NM=200 ensure_node_relay_ap
  [ "$(cat "$TDIR/calls.log")" = "$(printf 'FETCH:node:192.168.1.10\nLOCKED:1:3')" ] || exit 1
fi
EOF_R247
  busybox ash -e "$_r247/run.sh" "$_r247"
  dash -e "$_r247/run.sh" "$_r247"
)
echo "r247 sta_mac & tier_gate regression checks passed."
# ==============================================================================
# Case 28 (r250): 160MHz Wide-Bandwidth Relay Floor, hw_gate Suppression,
# Crash-Safe Pending Lifecycle, Live Narrow/Unknown Containment & 3-State Absence
# ==============================================================================
(
  _r250=$(mktemp -d)
  trap 'rm -rf "$_r250"' EXIT
  AM_SRC="$mod_dir/root/usr/bin/auto_mesh"
  MP_SRC="$mod_dir/root/www/cgi-bin/mesh_probe"
  TX_SRC="$mod_dir/root/usr/lib/doanduy_uci_tx.sh"
  cp "$AM_SRC" "$_r250/auto_mesh"
  cp "$MP_SRC" "$_r250/mesh_probe"
  cp "$TX_SRC" "$_r250/uci_tx.sh"

  cat > "$_r250/run_r250.sh" << 'EOF_R250'
#!/bin/sh
set -eu
TDIR="$1"
. "$TDIR/uci_tx.sh"

# Extract REAL production functions from auto_mesh
awk '
  /^_mesh_wops_begin\(\) \{/,/^}$/ { print; next }
  /^_mesh_wops_emit\(\) \{/,/^}$/ { print; next }
  /^_mesh_wops_commit\(\) \{/,/^}$/ { print; next }
  /^isolate_nss_offload_sta_radio\(\) \{/,/^has_local_modem_hw\(\) \{/ { if ($0 !~ /^has_local_modem_hw/) print; next }
  /^_mesh_ensure_node_bh_net\(\) \{/,/^}$/ { print; next }
  /^_mesh_live_relay_ap_active\(\) \{/,/^}$/ { print; next }
  /^_mesh_netdev_iff_state\(\) \{/,/^get_mesh_sta_ifname\(\) \{/ { if ($0 !~ /^get_mesh_sta_ifname/) print; next }
  /^_mesh_committed_relay_ap_state\(\) \{/,/^}$/ { print; next }
' "$TDIR/auto_mesh" > "$TDIR/fns.sh"

# Extract REAL refresh_status_cache relay_ap_off block from auto_mesh
sed -n '/local _cur_td_ni="" _rel_supp=""/,/local _ni_stamac=""/p' "$TDIR/auto_mesh" | sed '$d' > "$TDIR/rsc_reloff.sh"

# Extract REAL mesh_probe ucode and lua relay_suppressed blocks
sed -n '/_rel_quad=\$(printf.*ucode -e/,/elif command -v lua/p' "$TDIR/mesh_probe" | sed '$d' > "$TDIR/mp_ucode.sh"
sed -n '/_rel_quad=\$(printf.*INFO_PATH=/,/^fi$/p' "$TDIR/mesh_probe" | sed '$d' > "$TDIR/mp_lua.sh"

. "$TDIR/fns.sh"

export DOANDUY_UCI_CFG_DIR="$TDIR/etc/config"
export DOANDUY_UCI_LOCK_DIR="$TDIR/lock"
export MESH_RELAY_STATE_DIR="$TDIR/rstate"
export MESH_SYS_NET="$TDIR/sysnet"
export DOANDUY_MESH_TEST_SKIP_KERNEL=1
mkdir -p "$DOANDUY_UCI_CFG_DIR" "$DOANDUY_UCI_LOCK_DIR" "$MESH_RELAY_STATE_DIR" "$MESH_SYS_NET" "$TDIR/tmp" "$TDIR/bin" "$TDIR/lualib/nixio" "$TDIR/lualib/cjson"

cat > "$TDIR/bin/uci" << 'EOUCI'
#!/usr/bin/env python3
import os, re, sys

cfg_dir = os.environ.get("DOANDUY_UCI_CFG_DIR", "/etc/config")
args = sys.argv[1:]
while args and args[0].startswith("-"):
    f = args.pop(0)
    if f in ("-c", "-t", "-p", "-P") and args:
        v = args.pop(0)
        if f == "-c":
            cfg_dir = v

def load_pkg(pkg):
    p = os.path.join(cfg_dir, pkg)
    secs = []
    if not os.path.isfile(p):
        return secs
    cur = None
    for raw in open(p, encoding="utf-8"):
        s = raw.strip()
        m = re.match(r"^config\s+(\S+)(?:\s+['\"]?([^'\"]+)['\"]?)?$", s)
        if m:
            cur = {"type": m.group(1), "name": m.group(2) or f"@anon_{len(secs)}", "opts": {}}
            secs.append(cur)
            continue
        m = re.match(r"^(option|list)\s+(\S+)\s+['\"]?(.*?)['\"]?$", s)
        if m and cur is not None:
            k, v = m.group(2), m.group(3)
            if m.group(1) == "list":
                cur["opts"].setdefault(k, []).append(v)
            else:
                cur["opts"][k] = v
    return secs

def save_pkg(pkg, secs):
    os.makedirs(cfg_dir, exist_ok=True)
    lines = []
    for s in secs:
        lines.append(f"config {s['type']} '{s['name']}'")
        for k, v in s["opts"].items():
            if isinstance(v, list):
                for item in v:
                    lines.append(f"\tlist {k} '{item}'")
            else:
                lines.append(f"\toption {k} '{v}'")
        lines.append("")
    with open(os.path.join(cfg_dir, pkg), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))

if not args:
    sys.exit(1)
cmd = args[0]
if cmd == "commit":
    sys.exit(0)
target = args[1] if len(args) > 1 else ""
if cmd == "show":
    parts = target.split(".")
    pkg = parts[0]
    secs = load_pkg(pkg)
    for s in secs:
        if len(parts) > 1 and s["name"] != parts[1]:
            continue
        print(f"{pkg}.{s['name']}={s['type']}")
        for k, v in s["opts"].items():
            if isinstance(v, list):
                print(f"{pkg}.{s['name']}.{k}='" + " ".join(v) + "'")
            else:
                print(f"{pkg}.{s['name']}.{k}='{v}'")
    sys.exit(0)
if cmd == "get":
    parts = target.split(".")
    if len(parts) < 2:
        sys.exit(1)
    secs = load_pkg(parts[0])
    for s in secs:
        if s["name"] == parts[1]:
            if len(parts) == 2:
                print(s["type"])
                sys.exit(0)
            if parts[2] in s["opts"]:
                v = s["opts"][parts[2]]
                print(" ".join(v) if isinstance(v, list) else v)
                sys.exit(0)
    sys.exit(1)
if cmd == "set":
    lhs, val = target.split("=", 1)
    val = val.strip("'\"")
    parts = lhs.split(".")
    secs = load_pkg(parts[0])
    sec = next((x for x in secs if x["name"] == parts[1]), None)
    if len(parts) == 2:
        if sec is None:
            secs.append({"type": val, "name": parts[1], "opts": {}})
        else:
            sec["type"] = val
    else:
        if sec is None:
            sec = {"type": "section", "name": parts[1], "opts": {}}
            secs.append(sec)
        sec["opts"][parts[2]] = val
    save_pkg(parts[0], secs)
    sys.exit(0)
if cmd == "delete":
    parts = target.split(".")
    secs = load_pkg(parts[0])
    if len(parts) == 2:
        secs = [x for x in secs if x["name"] != parts[1]]
    elif len(parts) >= 3:
        for x in secs:
            if x["name"] == parts[1]:
                x["opts"].pop(parts[2], None)
    save_pkg(parts[0], secs)
    sys.exit(0)
sys.exit(0)
EOUCI
chmod +x "$TDIR/bin/uci"

cat > "$TDIR/bin/jsonfilter" << 'EOJF'
#!/usr/bin/env python3
import json, re, sys
args = sys.argv[1:]
raw = ""
exprs = []
i = 0
while i < len(args):
    if args[i] == "-i" and i + 1 < len(args):
        raw = open(args[i + 1], encoding="utf-8").read()
        i += 2
    elif args[i] == "-e" and i + 1 < len(args):
        exprs.append(args[i + 1])
        i += 2
    else:
        i += 1
if not raw:
    raw = sys.stdin.read()
try:
    d = json.loads(raw)
except Exception:
    sys.exit(1)
for e in exprs:
    m = re.match(r"^@\.([A-Za-z0-9_-]+)\.interfaces\[\*\]\.ifname$", e)
    if m:
        for it in d.get(m.group(1), {}).get("interfaces", []):
            if "ifname" in it:
                print(it["ifname"])
        continue
    m = re.match(r"^@\.([A-Za-z0-9_-]+)\.interfaces\[@\.section='([^']+)'\]\.ifname$", e)
    if m:
        for it in d.get(m.group(1), {}).get("interfaces", []):
            if it.get("section") == m.group(2) and "ifname" in it:
                print(it["ifname"])
        continue
    m = re.match(r"^@\.([A-Za-z0-9_-]+)\.interfaces\[@\.section!='mesh_sta' && @\.section!='mesh_backhaul_ap'\]\.ifname$", e)
    if m:
        for it in d.get(m.group(1), {}).get("interfaces", []):
            if it.get("section") not in ("mesh_sta", "mesh_backhaul_ap") and "ifname" in it:
                print(it["ifname"])
        continue
    m = re.match(r"^@\.([A-Za-z0-9_-]+)$", e)
    if m and isinstance(d, dict) and m.group(1) in d:
        v = d[m.group(1)]
        print("true" if v is True else ("false" if v is False else v))
EOJF
chmod +x "$TDIR/bin/jsonfilter"

cat > "$TDIR/lualib/uci.lua" << 'EOLUCI'
local M = {}
local function parse_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local secs, cur = {}, nil
  for line in f:lines() do
    local s = line:match("^%s*(.-)%s*$")
    local st, sn = s:match("^config%s+(%S+)%s+['\"]?([^'\"]+)['\"]?$")
    if st and sn then
      cur = { [".type"] = st, [".name"] = sn }
      secs[sn] = cur
    elseif cur then
      local kw, ok, ov = s:match("^(%S+)%s+(%S+)%s+['\"]?(.-)['\"]?$")
      if kw == "option" and ok then cur[ok] = ov end
    end
  end
  f:close()
  return secs
end
function M.cursor(cdir)
  local dir = cdir or os.getenv("DOANDUY_UCI_CFG_DIR") or "/etc/config"
  local pkgs = {}
  local c = {}
  function c:load(p)
    local t = parse_file(dir .. "/" .. tostring(p))
    if not t then return false end
    pkgs[p] = t
    return true
  end
  function c:get(p, s, o)
    if not pkgs[p] then self:load(p) end
    local sec = pkgs[p] and pkgs[p][s]
    if not sec then return nil end
    if not o then return sec[".type"] end
    return sec[o]
  end
  function c:get_all(p, s)
    if not pkgs[p] then self:load(p) end
    return pkgs[p] and pkgs[p][s] or nil
  end
  return c
end
return M
EOLUCI

cat > "$TDIR/lualib/nixio/fs.lua" << 'EONFS'
local M = {}
local function stat_cmd(p, deref)
  local fl = deref and "-L" or ""
  local h = io.popen(string.format("stat %s -c '%%F|%%Y' %q 2>/dev/null", fl, p))
  if not h then return nil end
  local out = h:read("*l")
  h:close()
  if not out or out == "" then return nil end
  local ft, mt = out:match("^(.-)|(%d+)$")
  if not ft then return nil end
  local t = "other"
  if ft:find("regular") then t = "reg"
  elseif ft:find("symbolic") then t = "lnk"
  elseif ft:find("directory") then t = "dir" end
  return { type = t, mtime = tonumber(mt) or 0 }
end
function M.stat(p) return stat_cmd(p, true) end
function M.lstat(p) return stat_cmd(p, false) end
return M
EONFS

cat > "$TDIR/lualib/cjson/safe.lua" << 'EOCJSON'
local M = {}
function M.decode(s)
  if type(s) ~= "string" or not s:match("^%s*{.*}%s*$") then return nil end
  local t = {}
  for k, raw in s:gmatch('"([^"]+)"%s*:%s*([^,}]+)') do
    local v = raw:match("^%s*(.-)%s*$")
    if v:sub(1, 1) == '"' and v:sub(-1) == '"' then
      t[k] = v:sub(2, -2)
    elseif v == "true" then
      t[k] = true
    elseif v == "false" then
      t[k] = false
    elseif v == "null" then
      t[k] = nil
    else
      t[k] = tonumber(v) or v
    end
  end
  return t
end
return M
EOCJSON

export PATH="$TDIR/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LUA_PATH="$TDIR/lualib/?.lua;;"

PAUSED_APS_FILE="$DOANDUY_UCI_CFG_DIR/doanduy_mesh_paused_aps"
HAD_PEER_FILE="$TDIR/tmp/had_peer"
LAST_RELOAD_FILE="$TDIR/tmp/last_rel"
WIRED_WAN_MARKER="$TDIR/tmp/no_wired"
MESH_UCI="doanduy_mesh"
FLAT_BH_NET="mesh_bh"
FLAT_BH_DEV="br-meshbh"
MAX_MESH_TIER=5
_DD_SECRET_TMPS=""
touch "$HAD_PEER_FILE"
printf '0\n' > "$LAST_RELOAD_FILE"

FAKE_MONO=100
FAKE_NSS=1
FAKE_RELOAD_RC=0
FAKE_RELOAD_HOOK=""
FAKE_IW_FAIL_IF=""
FAKE_IWINFO_FAIL_IF=""
FAKE_IP_DOWN_FAIL=0

mono_now() { echo "$FAKE_MONO"; }
log_mesh() { :; }
_make_secret_tmp() { mktemp "$TDIR/tmp/sec.XXXXXX"; }
has_existing_active_backhaul() { [ -n "$(_mesh_uci_get_committed wireless mesh_backhaul_ap 2>/dev/null || true)" ] && [ "$(_mesh_uci_get_committed wireless mesh_backhaul_ap.disabled 2>/dev/null || echo 0)" != "1" ]; }
_capture_verified_key_rot() { return 1; }
is_shared_default_key() { return 1; }
resolve_mesh_backhaul_ap_ifname() { echo "${FAKE_RESOLVE_AP_IF:-}"; }
radio_is_ath11k_nss_offload() { [ "$FAKE_NSS" = "1" ]; }
_mesh_is_l2_mode_active() { [ "${FAKE_IS_L2:-1}" = "1" ]; }
_mesh_uci_get_committed() { uci -c "$DOANDUY_UCI_CFG_DIR" -q get "${1}.${2}" 2>/dev/null; }
_mesh_uci_apply_isolated() {
  local pkg="$1" ops="$2" line="" cmd="" rest=""
  [ "${FAKE_COMMIT_FAIL:-0}" = "1" ] && return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    cmd="${line%% *}"
    rest="${line#* }"
    case "$cmd" in
      set) uci -c "$DOANDUY_UCI_CFG_DIR" -q set "${pkg}.${rest}" ;;
      delete) uci -c "$DOANDUY_UCI_CFG_DIR" -q delete "${pkg}.${rest}" 2>/dev/null || true ;;
      add_list) uci -c "$DOANDUY_UCI_CFG_DIR" -q add_list "${pkg}.${rest}" ;;
      del_list) uci -c "$DOANDUY_UCI_CFG_DIR" -q del_list "${pkg}.${rest}" 2>/dev/null || true ;;
    esac
  done < "$ops"
  uci -c "$DOANDUY_UCI_CFG_DIR" -q commit "$pkg"
}
uci() {
  if [ "${1:-}" = "-c" ]; then
    command uci "$@"
  else
    command uci -c "$DOANDUY_UCI_CFG_DIR" "$@"
  fi
}
get_mesh_cfg() {
  CFG_SSID="DOANDUY_MESH"
  CFG_KEY="CustomMeshKey#2026"
  CFG_RELAY_AP=$(uci -q get doanduy_mesh.mesh.relay_ap 2>/dev/null || echo 1)
}
get_best_mesh_radio() { echo "radio2"; }
get_radio_ifname() {
  case "$1" in
    radio2) echo "phy2-sta0" ;;
    radio0) echo "phy0-ap0" ;;
    radio1) echo "phy1-ap0" ;;
    *) echo "$1" ;;
  esac
}
radio_supports_channel() {
  case "$1:$2" in
    radio2:36|radio2:52) return 0 ;;
    radio0:100) [ "${R0_HAS_100:-0}" = "1" ] ;;
    radio0:36) [ "${R0_HAS_36:-0}" = "1" ] ;;
    radio0:149) return 0 ;;
    radio1:100|radio1:36|radio1:149|radio1:37) return 0 ;;
    *) return 1 ;;
  esac
}
radio_channel_is_non_dfs() {
  case "$1:$2" in
    *:36|*:149|*:37) return 0 ;;
    *:100) [ "${CH100_NON_DFS:-1}" = "1" ] ;;
    *) return 1 ;;
  esac
}
safe_wifi_reload_sync() {
  [ -n "$FAKE_RELOAD_HOOK" ] && eval "$FAKE_RELOAD_HOOK"
  return "$FAKE_RELOAD_RC"
}
safe_wifi_reload() { safe_wifi_reload_sync; }

# Mock iw / iwinfo / ubus / ip / wifi
iw() {
  if [ "${1:-}" = "dev" ] && [ $# -eq 1 ]; then
    [ "${FAKE_IW_DEV_FAIL:-0}" = "1" ] && return 1
    printf '%s\n' "${FAKE_IW_DEVS:-}"
    return 0
  fi
  if [ "${1:-}" = "dev" ] && [ "${3:-}" = "info" ]; then
    [ "${2:-}" = "$FAKE_IW_FAIL_IF" ] && return 1
    local _v=""
    eval "_v=\${FAKE_IW_INFO_$(echo "$2" | tr '-' '_'):-}"
    [ -n "$_v" ] || return 1
    printf '%s\n' "$_v"
    return 0
  fi
  if [ "${1:-}" = "dev" ] && [ "${3:-}" = "del" ]; then
    [ "${FAKE_IW_DEL_OK:-0}" = "1" ] && rm -rf "$MESH_SYS_NET/$2" && FAKE_IW_DEVS=""
    return 0
  fi
  return 1
}
iwinfo() {
  local ifn="$1" sub="$2"
  [ "$ifn" = "$FAKE_IWINFO_FAIL_IF" ] && return 1
  if [ "$sub" = "htmodelist" ]; then
    case "$ifn" in
      phy2*) echo "${R2_HTLIST:-HE20 HE40 HE80 HE160}" ;;
      phy0*) echo "${R0_HTLIST:-HE20 HE40 HE80}" ;;
      phy1*) echo "${R1_HTLIST:-HE20 HE40 HE80 HE160}" ;;
      *) echo "HE20 HE40 HE80" ;;
    esac
    return 0
  fi
  if [ "$sub" = "txpowerlist" ]; then
    echo "20 dBm (100 mW)"
    return 0
  fi
  if [ "$sub" = "info" ]; then
    local _iv=""
    eval "_iv=\${FAKE_IWI_$(echo "$ifn" | tr '-' '_'):-}"
    [ -n "$_iv" ] || return 1
    printf '%s\n' "$_iv"
    return 0
  fi
  return 1
}
ubus() {
  if [ "${1:-}" = "call" ] && [ "${2:-}" = "network.wireless" ] && [ "${3:-}" = "status" ]; then
    if [ -n "${FAKE_WSTATUS:-}" ]; then
      printf '%s\n' "$FAKE_WSTATUS"
    else
      printf '{}\n'
    fi
    return 0
  fi
  return 0
}
ip() {
  if [ "${1:-}" = "link" ] && [ "${2:-}" = "set" ] && [ "${3:-}" = "dev" ] && [ "${5:-}" = "down" ]; then
    [ "$FAKE_IP_DOWN_FAIL" = "1" ] && return 1
    printf '0x1002\n' > "$MESH_SYS_NET/$4/flags" 2>/dev/null || true
    return 0
  fi
  return 0
}

reset_wireless() {
  rm -rf "$MESH_SYS_NET"/* "$MESH_RELAY_STATE_DIR"/* "$TDIR/tmp"/doanduy_mesh_* /tmp/doanduy_mesh_dfs_blocked_radio* /tmp/doanduy_mesh_relay_blocked_radio* /tmp/doanduy_mesh_dead_cnt_relay_* 2>/dev/null || true
  cat > "$DOANDUY_UCI_CFG_DIR/doanduy_mesh" << 'EOM'
config mesh 'mesh'
	option enabled '1'
	option relay_ap '1'
EOM
  cat > "$DOANDUY_UCI_CFG_DIR/network" << 'EON'
config interface 'lan'
	option proto 'static'
	option ipaddr '192.168.1.10'
EON
  cat > "$DOANDUY_UCI_CFG_DIR/wireless" << 'EOW'
config wifi-device 'radio2'
	option type 'mac80211'
	option band '5g'
	option channel '36'
	option htmode 'HE160'
	option country 'US'

config wifi-device 'radio0'
	option type 'mac80211'
	option band '5g'
	option channel '149'
	option htmode 'HE80'
	option country 'US'

config wifi-iface 'mesh_sta'
	option device 'radio2'
	option mode 'sta'
	option network 'mesh_uplink'
	option ssid 'DOANDUY_MESH'
	option key 'CustomMeshKey#2026'
	option encryption 'psk2'
	option disabled '0'

config wifi-iface 'default_radio2'
	option device 'radio2'
	option mode 'ap'
	option network 'lan'
	option ssid 'User5G'
	option disabled '0'
EOW
  mkdir -p "$MESH_SYS_NET/phy2-sta0/wireless"
  printf '1\n' > "$MESH_SYS_NET/phy2-sta0/carrier"
  printf 'up\n' > "$MESH_SYS_NET/phy2-sta0/operstate"
  printf '0x1003\n' > "$MESH_SYS_NET/phy2-sta0/flags"
  FAKE_IW_DEVS="Interface phy2-sta0"
  FAKE_IW_INFO_phy2_sta0="$(printf 'Interface phy2-sta0\n\ttype managed\n\tchannel 36 (5180 MHz), width: 160 MHz, center1: 5250 MHz')"
  FAKE_IWI_phy2_sta0='phy2-sta0 ESSID: "DOANDUY_MESH"
          Mode: Client  Channel: 36 (5.180 GHz)  HT Mode: HE160'
  FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"}]},"radio0":{"interfaces":[]}}'
}

# --- Test 1: ath11k_nss HE160 radio2 + HE80-only radio0 -> refuses radio0, suppresses via hw_gate, attests relay_ap_off=true in node cache + ucode/lua mesh_probe (both L2 & routed) ---
reset_wireless
FAKE_NSS=1; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
[ "$(get_best_relay_radio radio2)" = "radio2" ] || exit 1
FAKE_IS_L2=1 _ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
[ "$(uci -q get doanduy_mesh.mesh.relay_ap)" = "1" ] || exit 1
FAKE_IS_L2=0 _mesh_ensure_node_bh_net
[ "$(uci -q get network.mesh_bh.ipaddr)" = "172.31.252.1" ] || exit 1
FAKE_IS_L2=1 _mesh_ensure_node_bh_net

# Verify refresh_status_cache + ucode & lua mesh_probe attest relay_ap_off=true with fresh state & lock, and fail closed if telemetry later fails!
_run_rsc_reloff() { . "$TDIR/rsc_reloff.sh"; }
role="node"; _rsc_rlocked="1"; mbssid=""; CFG_RELAY_AP="1"; CFG_SSID="DOANDUY_MESH"; _ni_reloff="false"; _ni_rs=0
_run_rsc_reloff
[ "$_ni_reloff" = "true" ] || exit 1
_now_ts=$(date +%s)
printf '{"role":"node","ip":"192.168.1.10","ts":%s,"relay_ap_off":true,"mesh_bssid":"","uplink_bssid":"DE:D8:7C:54:8C:D8","children_incomplete":false}\n' "$_now_ts" > "$TDIR/node_info.json"
exec 6<"$TDIR/node_info.json"
_info_raw=$(cat "$TDIR/node_info.json"); _info="$TDIR/node_info.json"; _ts="$_now_ts"; _tier_depth="1"; _rel_locked="1"
if command -v ucode >/dev/null 2>&1; then
  . "$TDIR/mp_ucode.sh"
  printf '%s' "$_rel_quad" | grep -q '^|true|' || exit 1
fi
exec 6<"$TDIR/node_info.json"
. "$TDIR/mp_lua.sh"
printf '%s' "$_rel_quad" | grep -q '^|true|' || exit 1
exec 6<&-

# Telemetry loss AFTER suppression completed -> refresh_status_cache MUST NOT attest relay_ap_off=true!
FAKE_IW_FAIL_IF="phy2-sta0"
_ni_reloff="false"; _ni_rs=0
_run_rsc_reloff
[ "$_ni_reloff" = "false" ] || exit 1
FAKE_IW_FAIL_IF=""

# --- Test 2: PAUSED_APS_FILE retry safety on failed commit during NSS isolation ---
reset_wireless
uci set wireless.other_ap=wifi-iface
uci set wireless.other_ap.device='radio0'
uci set wireless.other_ap.mode='ap'
uci set wireless.other_ap.disabled='1'
uci commit wireless
printf 'other_ap\n' > "$PAUSED_APS_FILE"
FAKE_COMMIT_FAIL=1
_ensure_node_relay_ap_locked 1 || true
grep -qxF "other_ap" "$PAUSED_APS_FILE" || exit 1
[ ! -f "$MESH_RELAY_STATE_DIR/relay_suppressed" ] || exit 1
FAKE_COMMIT_FAIL=0
_ensure_node_relay_ap_locked 1
[ "$(uci -q get wireless.other_ap.disabled)" = "0" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

# --- Test 3: Wide-capable secondary radio0 initially on channel 149 -> stages channel 100 + HE160, clears pending ONLY after live >=160MHz verification ---
reset_wireless
R0_HTLIST="HE20 HE40 HE80 HE160"; R0_HAS_100=1; CH100_NON_DFS=1
[ "$(get_best_relay_radio radio2)" = "radio0" ] || exit 1
FAKE_RELOAD_HOOK='
  mkdir -p "$MESH_SYS_NET/phy0-ap0/wireless"
  printf "1\n" > "$MESH_SYS_NET/phy0-ap0/carrier"
  printf "up\n" > "$MESH_SYS_NET/phy0-ap0/operstate"
  printf "0x1003\n" > "$MESH_SYS_NET/phy0-ap0/flags"
  FAKE_IW_DEVS="Interface phy2-sta0
Interface phy0-ap0"
  FAKE_IW_INFO_phy0_ap0="$(printf "Interface phy0-ap0\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 100 (5500 MHz), width: 160 MHz, center1: 5570 MHz")"
  FAKE_IWI_phy0_ap0="phy0-ap0 ESSID: \"DOANDUY_MESH_R\"
          Mode: Master  Channel: 100 (5.500 GHz)  HT Mode: HE160"
  FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"}]},\"radio0\":{\"interfaces\":[{\"section\":\"mesh_backhaul_ap\",\"ifname\":\"phy0-ap0\"}]}}"
'
_ensure_node_relay_ap_locked 1
[ "$(uci -q get wireless.radio0.channel)" = "100" ] || exit 1
[ "$(uci -q get wireless.radio0.htmode)" = "HE160" ] || exit 1
[ "$(uci -q get wireless.mesh_backhaul_ap.device)" = "radio0" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
FAKE_RELOAD_HOOK=""

# --- Test 4: Dead-on-100 (up_ch=36) AND Dead-on-36 (up_ch=100) + different live vs staged channel -> records failed live channel & suppresses instead of falling back to 149 HE80 ---
printf '50\n' > /tmp/doanduy_mesh_relay_ts
FAKE_MONO=100
printf '0\n' > "$MESH_SYS_NET/phy0-ap0/carrier"
printf 'down\n' > "$MESH_SYS_NET/phy0-ap0/operstate"
# Reload stops dead phy0-ap0
FAKE_RELOAD_HOOK='rm -rf "$MESH_SYS_NET/phy0-ap0"; FAKE_IW_DEVS="Interface phy2-sta0"; FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"}]},\"radio0\":{\"interfaces\":[]}}"'
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ "$(uci -q get wireless.radio0.channel)" != "149" ] || exit 1
grep -qxF "ch_100" "$MESH_RELAY_STATE_DIR/relay_bad_ch_radio0" || exit 1
grep -qxF "high" "$MESH_RELAY_STATE_DIR/relay_bad_ch_radio0" || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

# Dead-on-36 with high-block uplink (up_ch=100) and committed channel=149 while live failed channel=36 -> blacklists 36 (low), NOT 100!
reset_wireless
R0_HTLIST="HE20 HE40 HE80 HE160"; R0_HAS_36=1; R0_HAS_100=1
uci set wireless.radio2.channel='100'
uci set wireless.radio0.channel='149'
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio0'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
FAKE_IW_INFO_phy2_sta0="$(printf 'Interface phy2-sta0\n\ttype managed\n\tchannel 100 (5500 MHz), width: 160 MHz')"
mkdir -p "$MESH_SYS_NET/phy0-ap0/wireless"
printf '0\n' > "$MESH_SYS_NET/phy0-ap0/carrier"
printf 'down\n' > "$MESH_SYS_NET/phy0-ap0/operstate"
printf '0x1003\n' > "$MESH_SYS_NET/phy0-ap0/flags"
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy0-ap0"
FAKE_IW_INFO_phy0_ap0="$(printf 'Interface phy0-ap0\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 36 (5180 MHz), width: 160 MHz')"
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"}]},"radio0":{"interfaces":[{"section":"mesh_backhaul_ap","ifname":"phy0-ap0"}]}}'
printf '50\n' > /tmp/doanduy_mesh_relay_ts
FAKE_MONO=100
FAKE_RELOAD_HOOK='rm -rf "$MESH_SYS_NET/phy0-ap0"; FAKE_IW_DEVS="Interface phy2-sta0"; FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"}]},\"radio0\":{\"interfaces\":[]}}"'
_ensure_node_relay_ap_locked 1
grep -qxF "ch_36" "$MESH_RELAY_STATE_DIR/relay_bad_ch_radio0" || exit 1
grep -qxF "low" "$MESH_RELAY_STATE_DIR/relay_bad_ch_radio0" || exit 1
! grep -qxF "ch_149" "$MESH_RELAY_STATE_DIR/relay_bad_ch_radio0" || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

# --- Test 5: Interruption after DFS deletion with second eligible wide radio1 available -> relay_reload_pending preserved across reselection until live wide proof ---
reset_wireless
R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
uci set wireless.radio1=wifi-device
uci set wireless.radio1.type='mac80211'
uci set wireless.radio1.band='5g'
uci set wireless.radio1.channel='149'
uci set wireless.radio1.htmode='HE80'
uci set wireless.radio1.country='US'
uci commit wireless
printf '1\n' > "$MESH_RELAY_STATE_DIR/relay_reload_pending"
# First pass: reload succeeds BUT replacement AP comes up only as missing -> pending MUST remain!
FAKE_RELOAD_HOOK=""
_ensure_node_relay_ap_locked 1
[ "$(uci -q get wireless.mesh_backhaul_ap.device)" = "radio1" ] || exit 1
[ "$(uci -q get wireless.radio1.channel)" = "100" ] || exit 1
[ "$(uci -q get wireless.radio1.htmode)" = "HE160" ] || exit 1
[ -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1

# Old 80MHz AP on phy0-ap0 survives reload alongside unreadable sibling phy9-ap0 -> precedence 2 > 1 contains phy0-ap0 (even when ip link down fails via iw del!), while sibling query error STILL retains pending!
FAKE_IP_DOWN_FAIL=1; FAKE_IW_DEL_OK=1
mkdir -p "$MESH_SYS_NET/phy0-ap0/wireless" "$MESH_SYS_NET/phy9-ap0/wireless" "$MESH_SYS_NET/phy1-ap0/wireless"
for _i in phy0-ap0 phy9-ap0 phy1-ap0; do
  printf '1\n' > "$MESH_SYS_NET/$_i/carrier"
  printf 'up\n' > "$MESH_SYS_NET/$_i/operstate"
  printf '0x1003\n' > "$MESH_SYS_NET/$_i/flags"
done
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy0-ap0
Interface phy1-ap0"
FAKE_IW_INFO_phy0_ap0="$(printf 'Interface phy0-ap0\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 149 (5745 MHz), width: 80 MHz')"
FAKE_IW_INFO_phy1_ap0="$(printf 'Interface phy1-ap0\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 100 (5500 MHz), width: 160 MHz')"
FAKE_IWINFO_FAIL_IF="phy9-ap0"
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"}]},"radio0":{"interfaces":[]},"radio1":{"interfaces":[{"section":"mesh_backhaul_ap","ifname":"phy1-ap0"}]}}'
_ensure_node_relay_ap_locked 1
[ ! -d "$MESH_SYS_NET/phy0-ap0" ] || exit 1
[ -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
# Clear sibling query error -> next pass verifies single 160MHz phy1-ap0 and clears pending!
rm -rf "$MESH_SYS_NET/phy9-ap0"
FAKE_IWINFO_FAIL_IF=""; FAKE_IP_DOWN_FAIL=0; FAKE_IW_DEL_OK=0
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy1-ap0"
_ensure_node_relay_ap_locked 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1

# --- Test 6: Shared-radio (non-NSS) reconnects & steady-state narrow drop + unknown-width expiry + dc_r>=3 crash recovery ---
reset_wireless
FAKE_NSS=0; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
# 6a) Stale HAD_PEER_FILE with carrier=0 -> MUST NOT create relay; suppresses via hw_gate!
printf '0\n' > "$MESH_SYS_NET/phy2-sta0/carrier"
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

# 6b) STA comes up at 160MHz -> creates shared HE160 relay on radio2 and clears pending once verified
printf '1\n' > "$MESH_SYS_NET/phy2-sta0/carrier"
FAKE_RELOAD_HOOK='
  mkdir -p "$MESH_SYS_NET/phy2-ap1/wireless"
  printf "1\n" > "$MESH_SYS_NET/phy2-ap1/carrier"
  printf "up\n" > "$MESH_SYS_NET/phy2-ap1/operstate"
  printf "0x1003\n" > "$MESH_SYS_NET/phy2-ap1/flags"
  FAKE_IW_DEVS="Interface phy2-sta0
Interface phy2-ap1"
  FAKE_IW_INFO_phy2_ap1="$(printf "Interface phy2-ap1\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 36 (5180 MHz), width: 160 MHz")"
  FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"},{\"section\":\"mesh_backhaul_ap\",\"ifname\":\"phy2-ap1\"}]},\"radio0\":{\"interfaces\":[]}}"
'
_ensure_node_relay_ap_locked 1
[ "$(uci -q get wireless.mesh_backhaul_ap.device)" = "radio2" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_suppressed" ] || exit 1
FAKE_RELOAD_HOOK=""

# 6c) Steady-state: STA stays 160MHz, but shared AP phy2-ap1 narrows to 80MHz -> immediate teardown + relay_blocked_radio2 + hw_gate!
FAKE_IW_INFO_phy2_ap1="$(printf 'Interface phy2-ap1\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 36 (5180 MHz), width: 80 MHz')"
FAKE_RELOAD_HOOK='rm -rf "$MESH_SYS_NET/phy2-ap1"; FAKE_IW_DEVS="Interface phy2-sta0"; FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"}]},\"radio0\":{\"interfaces\":[]}}"'
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ -f "$MESH_RELAY_STATE_DIR/relay_blocked_radio2" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1
FAKE_RELOAD_HOOK=""

# 6d) Unknown live width on active AP expires after 3 checks -> tears down & suppresses!
reset_wireless
FAKE_NSS=0; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
mkdir -p "$MESH_SYS_NET/phy2-ap1/wireless"
printf '1\n' > "$MESH_SYS_NET/phy2-ap1/carrier"
printf 'up\n' > "$MESH_SYS_NET/phy2-ap1/operstate"
printf '0x1003\n' > "$MESH_SYS_NET/phy2-ap1/flags"
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio2'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.network='mesh_bh'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.key='CustomMeshKey#2026'
uci set wireless.mesh_backhaul_ap.encryption='psk2'
uci set wireless.mesh_backhaul_ap.wds='0'
uci set wireless.mesh_backhaul_ap.hidden='1'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy2-ap1"
FAKE_IW_INFO_phy2_ap1="$(printf 'Interface phy2-ap1\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 36 (5180 MHz)')"
FAKE_IWI_phy2_ap1='phy2-ap1 ESSID: "DOANDUY_MESH_R"
          Mode: Master  Channel: 36 (5.180 GHz)  HT Mode: NOHT'
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"},{"section":"mesh_backhaul_ap","ifname":"phy2-ap1"}]},"radio0":{"interfaces":[]}}'
FAKE_MONO=100; _ensure_node_relay_ap_locked 1
[ -n "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
FAKE_MONO=105; _ensure_node_relay_ap_locked 1
[ -n "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
FAKE_RELOAD_HOOK='rm -rf "$MESH_SYS_NET/phy2-ap1"; FAKE_IW_DEVS="Interface phy2-sta0"; FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"}]},\"radio0\":{\"interfaces\":[]}}"'
FAKE_MONO=110; _ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

# 6e) Shared-radio reconnect onto 80MHz parent tears down existing relay; dc_r>=3 reload failure persists block + pending and retries cleanly
reset_wireless
FAKE_NSS=0; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio2'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
FAKE_IW_INFO_phy2_sta0="$(printf 'Interface phy2-sta0\n\ttype managed\n\tchannel 36 (5180 MHz), width: 80 MHz')"
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

reset_wireless
FAKE_NSS=0; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
mkdir -p "$MESH_SYS_NET/phy2-ap1/wireless"
printf '0\n' > "$MESH_SYS_NET/phy2-ap1/carrier"
printf 'down\n' > "$MESH_SYS_NET/phy2-ap1/operstate"
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio2'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"},{"section":"mesh_backhaul_ap","ifname":"phy2-ap1"}]},"radio0":{"interfaces":[]}}'
printf '50\n' > /tmp/doanduy_mesh_relay_ts
printf '2\n' > /tmp/doanduy_mesh_dead_cnt_relay_radio2
FAKE_MONO=100; FAKE_RELOAD_RC=1; FAKE_RELOAD_HOOK=""
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ -f "$MESH_RELAY_STATE_DIR/relay_blocked_radio2" ] || exit 1
[ -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
[ ! -f "$MESH_RELAY_STATE_DIR/relay_suppressed" ] || exit 1
rm -rf "$MESH_SYS_NET/phy2-ap1"
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"}]},"radio0":{"interfaces":[]}}'
FAKE_RELOAD_RC=0
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

# --- Test 7: Codex Post-Edit Audit P1 Regressions (7a reload-fail offender containment, 7b durable-state gate before UCI delete, 7c wide stale & renamed offender containment, 7d unreadable/malformed flags fail-closed) ---
# 7a) Failed reload with relay_reload_pending MUST STILL scan and contain a surviving HE80 offender while retaining pending!
reset_wireless
FAKE_NSS=0; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio2'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.network='mesh_bh'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.key='CustomMeshKey#2026'
uci set wireless.mesh_backhaul_ap.encryption='psk2'
uci set wireless.mesh_backhaul_ap.wds='0'
uci set wireless.mesh_backhaul_ap.hidden='1'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
mkdir -p "$MESH_SYS_NET/phy2-ap1/wireless"
printf '1\n' > "$MESH_SYS_NET/phy2-ap1/carrier"
printf 'up\n' > "$MESH_SYS_NET/phy2-ap1/operstate"
printf '0x1003\n' > "$MESH_SYS_NET/phy2-ap1/flags"
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy2-ap1"
FAKE_IW_INFO_phy2_ap1="$(printf 'Interface phy2-ap1\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 36 (5180 MHz), width: 80 MHz')"
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"},{"section":"mesh_backhaul_ap","ifname":"phy2-ap1"}]},"radio0":{"interfaces":[]}}'
printf '1\n' > "$MESH_RELAY_STATE_DIR/relay_reload_pending"
FAKE_RELOAD_RC=1; FAKE_IW_DEL_OK=1
_ensure_node_relay_ap_locked 1
[ -z "$(uci -q get wireless.mesh_backhaul_ap || true)" ] || exit 1
[ ! -d "$MESH_SYS_NET/phy2-ap1" ] || exit 1
[ -f "$MESH_RELAY_STATE_DIR/relay_blocked_radio2" ] || exit 1
[ -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
[ ! -f "$MESH_RELAY_STATE_DIR/relay_suppressed" ] || exit 1
FAKE_RELOAD_RC=0; FAKE_IW_DEL_OK=0

# 7b) If durable state persistence fails (e.g. symlinked relay_blocked_radio2), live offender path MUST NOT commit delete mesh_backhaul_ap, while stopping BSS non-restartingly!
reset_wireless
FAKE_NSS=0; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio2'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.network='mesh_bh'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.key='CustomMeshKey#2026'
uci set wireless.mesh_backhaul_ap.encryption='psk2'
uci set wireless.mesh_backhaul_ap.wds='0'
uci set wireless.mesh_backhaul_ap.hidden='1'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
mkdir -p "$MESH_SYS_NET/phy2-ap1/wireless"
printf '1\n' > "$MESH_SYS_NET/phy2-ap1/carrier"
printf 'up\n' > "$MESH_SYS_NET/phy2-ap1/operstate"
printf '0x1003\n' > "$MESH_SYS_NET/phy2-ap1/flags"
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy2-ap1"
FAKE_IW_INFO_phy2_ap1="$(printf 'Interface phy2-ap1\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 36 (5180 MHz), width: 80 MHz')"
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"},{"section":"mesh_backhaul_ap","ifname":"phy2-ap1"}]},"radio0":{"interfaces":[]}}'
ln -s /dev/null "$MESH_RELAY_STATE_DIR/relay_blocked_radio2"
_ensure_node_relay_ap_locked 1
[ "$(uci -q get wireless.mesh_backhaul_ap.device)" = "radio2" ] || exit 1
[ "$(cat "$MESH_SYS_NET/phy2-ap1/flags")" = "0x1002" ] || exit 1
rm -f "$MESH_RELAY_STATE_DIR/relay_blocked_radio2"

# 7c) Wide 160MHz stale relay BSS during suppression AND renamed second narrow offender on active rescan both get per-BSS stop controls!
reset_wireless
FAKE_NSS=1; R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
mkdir -p "$MESH_SYS_NET/rax9/wireless"
printf '1\n' > "$MESH_SYS_NET/rax9/carrier"
printf 'up\n' > "$MESH_SYS_NET/rax9/operstate"
printf '0x1003\n' > "$MESH_SYS_NET/rax9/flags"
FAKE_IWI_rax9='rax9 ESSID: "DOANDUY_MESH_R"
          Mode: Master  Channel: 36 (5.180 GHz)  HT Mode: HE160'
_ensure_node_relay_ap_locked 1
[ "$(cat "$MESH_SYS_NET/rax9/flags")" = "0x1002" ] || exit 1
[ "$(cat "$MESH_RELAY_STATE_DIR/relay_suppressed")" = "hw_gate" ] || exit 1

reset_wireless
R0_HTLIST="HE20 HE40 HE80 HE160"; R0_HAS_100=1; CH100_NON_DFS=1
mkdir -p "$MESH_SYS_NET/rax7/wireless" "$MESH_SYS_NET/rax8/wireless"
for _i in rax7 rax8; do
  printf '1\n' > "$MESH_SYS_NET/$_i/carrier"
  printf 'up\n' > "$MESH_SYS_NET/$_i/operstate"
  printf '0x1003\n' > "$MESH_SYS_NET/$_i/flags"
done
FAKE_IWI_rax7='rax7 ESSID: "DOANDUY_MESH_R"
          Mode: Master  Channel: 149 (5.745 GHz)  HT Mode: HE80'
FAKE_IWI_rax8='rax8 ESSID: "DOANDUY_MESH_R"
          Mode: Master  Channel: 157 (5.785 GHz)  HT Mode: HE80'
FAKE_RELOAD_HOOK='
  mkdir -p "$MESH_SYS_NET/phy0-ap0/wireless"
  printf "1\n" > "$MESH_SYS_NET/phy0-ap0/carrier"
  printf "up\n" > "$MESH_SYS_NET/phy0-ap0/operstate"
  printf "0x1003\n" > "$MESH_SYS_NET/phy0-ap0/flags"
  FAKE_IW_DEVS="Interface phy2-sta0
Interface phy0-ap0"
  FAKE_IW_INFO_phy0_ap0="$(printf "Interface phy0-ap0\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 100 (5500 MHz), width: 160 MHz")"
  FAKE_WSTATUS="{\"radio2\":{\"interfaces\":[{\"section\":\"mesh_sta\",\"ifname\":\"phy2-sta0\"}]},\"radio0\":{\"interfaces\":[{\"section\":\"mesh_backhaul_ap\",\"ifname\":\"phy0-ap0\"}]}}"
'
_ensure_node_relay_ap_locked 1
[ "$(cat "$MESH_SYS_NET/rax7/flags")" = "0x1002" ] || exit 1
[ "$(cat "$MESH_SYS_NET/rax8/flags")" = "0x1002" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
FAKE_RELOAD_HOOK=""

# 7d) Unreadable/malformed flags on a still-present wireless netdev MUST NOT count as confirmed absence unless query positively establishes non-relay state!
reset_wireless
mkdir -p "$MESH_SYS_NET/rax5/wireless"
printf 'GARBAGE\n' > "$MESH_SYS_NET/rax5/flags"
FAKE_IWI_rax5='rax5 ESSID: unknown
          Mode: Master  Channel: 0 (0.000 GHz)  HT Mode: NOHT'
_abs7=0
_mesh_check_live_relay_ap_absent "DOANDUY_MESH" || _abs7=$?
[ "$_abs7" -eq 2 ] || exit 1
# Once query positively establishes distinct non-relay SSID, absence returns 0!
FAKE_IWI_rax5='rax5 ESSID: "UserHome5G"
          Mode: Master  Channel: 36 (5.180 GHz)  HT Mode: HE160'
_abs7=0
_mesh_check_live_relay_ap_absent "DOANDUY_MESH" || _abs7=$?
[ "$_abs7" -eq 0 ] || exit 1

# 7e) MediaTek mtwifi path: iw binary installed, `iw dev` returns non-zero, complete `iwinfo` sysfs coverage resolves both wide relay verification (0) and absence (0)!
reset_wireless
FAKE_IW_DEV_FAIL=1
mkdir -p "$MESH_SYS_NET/rax1/wireless"
printf '1\n' > "$MESH_SYS_NET/rax1/carrier"
printf 'up\n' > "$MESH_SYS_NET/rax1/operstate"
printf '0x1003\n' > "$MESH_SYS_NET/rax1/flags"
FAKE_IWI_rax1='rax1 ESSID: "DOANDUY_MESH_R"
          Mode: Master  Channel: 36 (5.180 GHz)  HT Mode: HE160'
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"},{"section":"mesh_backhaul_ap","ifname":"rax1"}]},"radio0":{"interfaces":[]}}'
_v7e=0
_mesh_verify_live_relay_ap_wide "radio2" "DOANDUY_MESH_R" 1 || _v7e=$?
[ "$_v7e" -eq 0 ] || exit 1
rm -rf "$MESH_SYS_NET/rax1"
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"}]},"radio0":{"interfaces":[]}}'
_abs7e=0
_mesh_check_live_relay_ap_absent "DOANDUY_MESH" || _abs7e=$?
[ "$_abs7e" -eq 0 ] || exit 1
# Whereas if an interface in sysnet ALSO fails iwinfo while iw dev fails, error is retained!
mkdir -p "$MESH_SYS_NET/rax2/wireless"
printf '0x1003\n' > "$MESH_SYS_NET/rax2/flags"
FAKE_IWINFO_FAIL_IF="rax2"
_abs7e=0
_mesh_check_live_relay_ap_absent "DOANDUY_MESH" || _abs7e=$?
[ "$_abs7e" -eq 2 ] || exit 1
FAKE_IWINFO_FAIL_IF=""; FAKE_IW_DEV_FAIL=0

# 7f) Unmapped HE80 orphan alongside healthy committed HE160 replacement relay on radio1 -> stops orphan non-restartingly, NEVER blocks radio1 or deletes mesh_backhaul_ap, and clears pending!
reset_wireless
R0_HTLIST="HE20 HE40 HE80"; R0_HAS_100=0
uci set wireless.radio1=wifi-device
uci set wireless.radio1.type='mac80211'
uci set wireless.radio1.band='5g'
uci set wireless.radio1.channel='100'
uci set wireless.radio1.htmode='HE160'
uci set wireless.radio1.country='US'
uci set wireless.mesh_backhaul_ap=wifi-iface
uci set wireless.mesh_backhaul_ap.device='radio1'
uci set wireless.mesh_backhaul_ap.mode='ap'
uci set wireless.mesh_backhaul_ap.network='mesh_bh'
uci set wireless.mesh_backhaul_ap.ssid='DOANDUY_MESH_R'
uci set wireless.mesh_backhaul_ap.key='CustomMeshKey#2026'
uci set wireless.mesh_backhaul_ap.encryption='psk2'
uci set wireless.mesh_backhaul_ap.wds='0'
uci set wireless.mesh_backhaul_ap.hidden='1'
uci set wireless.mesh_backhaul_ap.disabled='0'
uci commit wireless
mkdir -p "$MESH_SYS_NET/phy1-ap0/wireless" "$MESH_SYS_NET/rax7/wireless"
for _i in phy1-ap0 rax7; do
  printf '1\n' > "$MESH_SYS_NET/$_i/carrier"
  printf 'up\n' > "$MESH_SYS_NET/$_i/operstate"
  printf '0x1003\n' > "$MESH_SYS_NET/$_i/flags"
done
FAKE_IW_DEVS="Interface phy2-sta0
Interface phy1-ap0"
FAKE_IW_INFO_phy1_ap0="$(printf 'Interface phy1-ap0\n\ttype AP\n\tssid DOANDUY_MESH_R\n\tchannel 100 (5500 MHz), width: 160 MHz')"
FAKE_IWI_rax7='rax7 ESSID: "DOANDUY_MESH_R"
          Mode: Master  Channel: 149 (5.745 GHz)  HT Mode: HE80'
FAKE_WSTATUS='{"radio2":{"interfaces":[{"section":"mesh_sta","ifname":"phy2-sta0"}]},"radio0":{"interfaces":[]},"radio1":{"interfaces":[{"section":"mesh_backhaul_ap","ifname":"phy1-ap0"}]}}'
printf '1\n' > "$MESH_RELAY_STATE_DIR/relay_reload_pending"
_ensure_node_relay_ap_locked 1
[ "$(cat "$MESH_SYS_NET/rax7/flags")" = "0x1002" ] || exit 1
[ "$(uci -q get wireless.mesh_backhaul_ap.device)" = "radio1" ] || exit 1
[ ! -f "$MESH_RELAY_STATE_DIR/relay_blocked_radio1" ] || exit 1
[ ! -f "$MESH_RELAY_STATE_DIR/relay_bad_ch_radio1" ] || exit 1
[ ! -e "$MESH_RELAY_STATE_DIR/relay_reload_pending" ] || exit 1
EOF_R250

  busybox ash -e "$_r250/run_r250.sh" "$_r250"
  dash -e "$_r250/run_r250.sh" "$_r250"
)
echo "r250 160MHz relay floor & hw_gate regression checks passed."


# ==============================================================================
# Case 29: r251.7 — 1-Hop Parent-Child dd_bh GRETAP Tree, Crash-Safe Guard,
#          ddmesh-topo-v2, Durable hop_slot, Wired GRE Scope, VLAN-0 & NSS Wrappers
# ==============================================================================
echo "=== Case 29: r251.7 1-Hop dd_bh Tree, Guard, Topo-v2, VLAN-0 & NSS Safety ==="
(
  _r251=$(mktemp -d)
  trap 'rm -rf "$_r251"' EXIT
  [ -n "${auto_mesh:-}" ] || auto_mesh="${ROOT_DIR}/luci-app-doanduy-modem/root/usr/bin/auto_mesh"
  [ -f "$auto_mesh" ] || exit 1

  # Extract r251.7 helper functions verbatim from auto_mesh (fail fast if any missing!)
  awk '/^_mesh_alloc_peer_hop_slot\(\) \{/,/^\}/' "$auto_mesh" > "$_r251/r251_lib.sh"
  awk '/^_mesh_netdev_iff_state\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  sed -n '/^_mesh_bh_rdir() {$/,/^_mesh_call_gretap_bh_safe() {$/p' "$auto_mesh" | sed '$d' >> "$_r251/r251_lib.sh"
  awk '/^_mesh_call_gretap_bh_safe\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  awk '/^_mesh_has_ctrl_fw_residual\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  awk '/^_mesh_has_node_fw_residual\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  awk '/^_mesh_hmac_sha256\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  awk '/^_mesh_topo_sig\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  awk '/^_mesh_topo_kfp\(\) \{/,/^\}/' "$auto_mesh" >> "$_r251/r251_lib.sh"
  [ -s "$_r251/r251_lib.sh" ] || exit 1
  grep -q '_mesh_alloc_peer_hop_slot()' "$_r251/r251_lib.sh" || exit 1
  grep -q '_mesh_quiesce_nss_bh_safe()' "$_r251/r251_lib.sh" || exit 1
  grep -q '_mesh_call_gretap_bh_safe()' "$_r251/r251_lib.sh" || exit 1
  grep -q '_mesh_apply_bh_guard_file()' "$_r251/r251_lib.sh" || exit 1
  grep -q '_mesh_verify_fw4_bh_dispatch()' "$_r251/r251_lib.sh" || exit 1

  # Provide pure-Lua minimal cjson.safe fallback if system lacks lua-cjson
  mkdir -p "$_r251/lualib/cjson"
  cat > "$_r251/lualib/cjson/safe.lua" << 'EOF_CJ'
local M = {}
local function skip_ws(s, i)
  while i <= #s and s:sub(i,i):match("%s") do i = i + 1 end
  return i
end
local parse_val
local function parse_str(s, i)
  i = i + 1
  local out = {}
  while i <= #s do
    local ch = s:sub(i,i)
    if ch == "\\" then
      local nxt = s:sub(i+1,i+1)
      if nxt == "n" then out[#out+1] = "\n"
      elseif nxt == "r" then out[#out+1] = "\r"
      elseif nxt == "t" then out[#out+1] = "\t"
      else out[#out+1] = nxt end
      i = i + 2
    elseif ch == '"' then
      return table.concat(out), i + 1
    else
      out[#out+1] = ch; i = i + 1
    end
  end
  return nil, i
end
parse_val = function(s, i)
  i = skip_ws(s, i)
  local ch = s:sub(i,i)
  if ch == '"' then return parse_str(s, i)
  elseif ch == '{' then
    local t = {}; i = skip_ws(s, i + 1)
    if s:sub(i,i) == '}' then return t, i + 1 end
    while i <= #s do
      local k; k, i = parse_str(s, i)
      i = skip_ws(s, i)
      if s:sub(i,i) ~= ':' then return nil, i end
      local v; v, i = parse_val(s, i + 1)
      t[k] = v
      i = skip_ws(s, i)
      local c = s:sub(i,i)
      if c == '}' then return t, i + 1 end
      if c ~= ',' then return nil, i end
      i = skip_ws(s, i + 1)
    end
  elseif ch == '[' then
    local t = {}; i = skip_ws(s, i + 1)
    if s:sub(i,i) == ']' then return t, i + 1 end
    while i <= #s do
      local v; v, i = parse_val(s, i)
      t[#t+1] = v
      i = skip_ws(s, i)
      local c = s:sub(i,i)
      if c == ']' then return t, i + 1 end
      if c ~= ',' then return nil, i end
      i = skip_ws(s, i + 1)
    end
  elseif s:sub(i, i+3) == 'true' then return true, i + 4
  elseif s:sub(i, i+4) == 'false' then return false, i + 5
  elseif s:sub(i, i+3) == 'null' then return nil, i + 4
  else
    local ns = s:match("^%-?%d+%.?%d*", i)
    if ns then return tonumber(ns), i + #ns end
  end
  return nil, i
end
function M.decode(s)
  if type(s) ~= "string" then return nil end
  local v = parse_val(s, 1)
  return v
end
return M
EOF_CJ

  cat > "$_r251/run_r251.sh" << 'EOF_R251'
set -eu
TDIR="$1"
auto_mesh="$2"
export LUA_PATH="$TDIR/lualib/?.lua;;"
. "$TDIR/r251_lib.sh"

export MESH_RUN_DIR="$TDIR/rdir"
export MESH_SYS_NET="$TDIR/sysnet"
export MESH_SYS_MOD="$TDIR/sysmod"
export MESH_QCA_GRE_LOCK="$TDIR/gre.lk"
export DOANDUY_DNSMASQ_LOCK="$TDIR/dm.lk"
export MESH_QCA_GRE_FAIL_FLAG="$TDIR/gre_fail"
export MESH_GRE_LOCK_RETRIES=1
export HOP_SLOT_MAP_FILE="$TDIR/hop_slots"
export HOP_SLOT_LOCK="$TDIR/hop_slots.lk"
export FLAT_BH_DEV="br-meshbh"
export FLAT_BH_NET="mesh_bh"
export MESH_UCI="doanduy_mesh"
export WIRED_WAN_MARKER="$TDIR/wired_marker"
export CFG_KEY="TestSecretKey#2026!R251"
export CFG_SSID="DOANDUY_MESH"
mkdir -p "$MESH_RUN_DIR" "$MESH_SYS_NET/br-meshbh" "$MESH_SYS_MOD"

# 1) Static contract checks: ddmesh-topo-v2, .253 decoupled enrollment, empty-set reconcile,
#    VLAN-0 preserved on dd_l2_*, no legacy dd_bh_n in .253 ARP or miss loops, fd 3 vs fd 6 separation
grep -q 'ddmesh-topo-v2|' "$auto_mesh" || exit 1
grep -q '"topo_ver": 2,' "$auto_mesh" || exit 1
grep -q '"master_bssid":' "$auto_mesh" || exit 1
grep -q '_bh_cand_ips' "$auto_mesh" || exit 1
grep -q '_mesh_reconcile_parent_bh_children "controller" "1" ""' "$auto_mesh" || exit 1
grep -q 'o>=2 && o<=254' "$auto_mesh" || exit 1
grep -q 'exec 6>"\$CFG_LOCK"' "$auto_mesh" || exit 1
grep -q 'exec 3>"\$_eb_lk"' "$auto_mesh" || exit 1
grep -q 'meta iifname "dd_l2_\*" ether type 8021q vlan id != 0 drop' "$auto_mesh" || exit 1
grep -q 'meta iifname "dd_l2_\*" vlan type ip @ll,216,8 47 drop' "$auto_mesh" || exit 1
grep -q 'meta iifname "dd_l2_\*" ether type 0x0800 ip protocol 47 drop' "$auto_mesh" || exit 1
grep -q '0xac1ff9' "$auto_mesh" || exit 1
grep -q '0xac1ffb' "$auto_mesh" || exit 1
# Direct callers 6514/6782/7531 and golden callers 5940/14305 all go through safe wrappers
[ "$(grep -c '_mesh_call_gretap_bh_safe ' "$auto_mesh")" -ge 2 ] || exit 1
[ "$(grep -c '_mesh_quiesce_nss_bh_safe' "$auto_mesh")" -ge 5 ] || exit 1

# 2) Durable hop_slot allocator: collision-free, invariant across IP/DHCP changes, rejects zero/broadcast
s1=$(_mesh_alloc_peer_hop_slot "02:aa:bb:cc:dd:01")
s2=$(_mesh_alloc_peer_hop_slot "02:aa:bb:cc:dd:02")
s1b=$(_mesh_alloc_peer_hop_slot "02:AA:BB:CC:DD:01")
[ "$s1" = "2" ] || exit 1
[ "$s2" = "3" ] || exit 1
[ "$s1b" = "2" ] || exit 1
if _mesh_alloc_peer_hop_slot "00:00:00:00:00:00" >/dev/null 2>&1; then exit 1; fi
if _mesh_alloc_peer_hop_slot "ff:ff:ff:ff:ff:ff" >/dev/null 2>&1; then exit 1; fi

# 3) ddmesh-topo-v2 HMAC changes when master_bssid changes (prevents BSSID substitution!)
sig_a=$(_mesh_topo_sig 1700000100 DOANDUY_MESH 192.168.1.1 '[]' false "02:11:22:33:44:55")
sig_b=$(_mesh_topo_sig 1700000100 DOANDUY_MESH 192.168.1.1 '[]' false "02:11:22:33:44:66")
[ -n "$sig_a" ] && [ -n "$sig_b" ] && [ "$sig_a" != "$sig_b" ] || exit 1

# 4) Scoped dd_bh_guard renderer:
#    - Tier-2+ inner .253.0/24 GRE arriving on br-meshbh via dd_bh_n* is NOT dropped in bh_in!
#    - .249/.251 GRE on br-meshbh via dd_bh_n* IS dropped!
#    - Wired GRE rules are strictly scoped with ibrname "br-lan"!
#    - VLAN 0 drop is NOT applied globally to dd_l2_* in dd_bh_guard!
cat > "$TDIR/gstate_test" << 'EOF_GS'
PARENT|1
CHILD|2|phy2-ap1|02:aa:bb:cc:dd:02
WIRED_CHILD|3|eth1|02:aa:bb:cc:dd:03|192.168.1.5|192.168.1.1|br-lan
EOF_GS
_mesh_bh_render_guard "$TDIR/gstate_test" "0123456789abcdef" > "$TDIR/rendered.nft"
grep -q 'comment "dd_bh_gen_0123456789abcdef"' "$TDIR/rendered.nft" || exit 1
grep -q 'ibrname "br-meshbh" meta iifname "phy2-ap1" ether saddr 02:aa:bb:cc:dd:02 ether type 0x0800 ip saddr 172.31.249.2 ip daddr 172.31.251.1 ip protocol 47 counter accept' "$TDIR/rendered.nft" || exit 1
grep -q 'ibrname "br-meshbh" meta iifname "phy2-ap1" ether saddr 02:aa:bb:cc:dd:02 ether type 0x0806 arp saddr ether 02:aa:bb:cc:dd:02 arp saddr ip 172.31.249.2 arp daddr ip 172.31.251.1 counter accept' "$TDIR/rendered.nft" || exit 1
grep -q 'ibrname "br-lan" meta iifname "eth1" ether saddr 02:aa:bb:cc:dd:03 ether type 0x0800 ip saddr 192.168.1.5 ip daddr 192.168.1.1 ip protocol 47 counter accept' "$TDIR/rendered.nft" || exit 1
grep -q 'ibrname "br-lan" ether type 0x0800 ip daddr 192.168.1.1 ip protocol 47 @th,16,16 0x6558 counter drop' "$TDIR/rendered.nft" || exit 1
grep -q 'ibrname "br-lan" ether type 0x0800 ip daddr 192.168.1.1 ip protocol 47 @th,32,32 253 counter drop' "$TDIR/rendered.nft" || exit 1
grep -q 'ibrname "br-meshbh" ether type 0x0800 ip saddr { 172.31.249.0/24, 172.31.251.0/24 } counter drop' "$TDIR/rendered.nft" || exit 1
grep -q 'oifname "dd_l2_\*" ether type ip ip daddr 172.31.253.0/24 ip protocol gre counter drop' "$TDIR/rendered.nft" || exit 1
# Ensure NO unscoped iifname dd_bh_* / dd_l2_* ip protocol 47 drop exists in bh_in!
if awk '/chain bh_in \{/,/\}/' "$TDIR/rendered.nft" | grep 'ip protocol 47' | grep 'dd_bh_' | grep -vq 'ibrname "br-lan"'; then
  exit 1
fi
# Ensure NO blanket VLAN 0 drop on dd_l2_* in dd_bh_guard!
if grep -q 'meta iifname { "dd_bh_\*", "dd_l2_\*" } vlan id >= 0' "$TDIR/rendered.nft"; then
  exit 1
fi

# 5) Crash-safe guard recovery: deleting 1 required rule while keeping dd_bh_gen_<hash> MUST fail verify & force links DOWN -> re-apply!
FAKE_NFT_LIVE="$TDIR/live_nft.txt"
EVLOG="$TDIR/ev.log"
: > "$EVLOG"
nft() {
  if [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$4" = "fw4" ] && [ "$5" = "input" ]; then
    echo 'iifname "br-meshbh" jump input_mesh_bh'
    return 0
  elif [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$4" = "fw4" ] && [ "$5" = "input_mesh_bh" ]; then
    printf 'meta l4proto gre ip saddr 172.31.249.0/24 ip daddr 172.31.251.1 accept\nmeta l4proto gre ip saddr 172.31.253.0/24 ip daddr 172.31.253.1 accept\nmeta l4proto gre ip saddr 172.31.249.0/24 ip daddr 172.31.251.0/24 accept\nmeta l4proto gre ip saddr 172.31.251.0/24 ip daddr 172.31.249.0/24 accept\njump reject_from_mesh_bh\n'
    return 0
  elif [ "$1" = "list" ] && [ "$2" = "table" ]; then
    [ -s "$FAKE_NFT_LIVE" ] || return 1
    cat "$FAKE_NFT_LIVE"
    return 0
  elif [ "$1" = "-f" ]; then
    echo "NFT_APPLY" >> "$EVLOG"
    sed '/^delete table bridge dd_bh_guard$/d' > "$FAKE_NFT_LIVE"
    return 0
  fi
  return 0
}
ip() {
  echo "IP:$*" >> "$EVLOG"
  if [ "$1" = "link" ] && [ "$2" = "set" ] && [ "$3" = "dev" ]; then
    local _d="$4" _act="$5"
    if [ "$_act" = "down" ]; then
      if [ "${FAKE_DOWN_FAIL:-0}" = "1" ]; then return 1; fi
      if [ "${FAKE_DOWN_STUCK_UP:-0}" != "1" ]; then
        printf '0x1002\n' > "$MESH_SYS_NET/$_d/flags"
        printf '1: %s: <BROADCAST,MULTICAST> mtu 1500\n' "$_d" > "$TDIR/iplink_$_d"
      fi
    elif [ "$_act" = "up" ]; then
      printf '0x1003\n' > "$MESH_SYS_NET/$_d/flags"
      printf '1: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500\n' "$_d" > "$TDIR/iplink_$_d"
    fi
    return 0
  elif [ "$1" = "link" ] && [ "$2" = "del" ]; then
    rm -rf "$MESH_SYS_NET/$4"
    return 0
  elif [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "get" ]; then
    printf '%s dev %s src %s\n' "$4" "${MOCK_RDEV:-br-meshbh}" "${6:-172.31.251.1}"
    return 0
  elif [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ]; then
    local _d="$5"
    if [ -r "$TDIR/iplink_$_d" ]; then cat "$TDIR/iplink_$_d"
    else printf '1: %s: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500\n    gretap remote 172.31.253.1 local 172.31.253.14 dev phy1-sta0 ttl 64 tos inherit\n' "$_d"; fi
    return 0
  fi
  return 0
}
_mesh_apply_bh_guard_file "$TDIR/gstate_test"
[ -f "$MESH_RUN_DIR/bh_guard.state" ] || exit 1
# Simulate tampering: delete 1 drop rule while keeping dd_bh_gen_<hash> comment intact!
_gen_cur=$(_mesh_bh_sha256_16 "$MESH_RUN_DIR/bh_guard.state")
sed '/oifname "dd_l2_\*"/d' "$FAKE_NFT_LIVE" > "$TDIR/tampered.nft"
if _mesh_verify_live_bh_guard "$TDIR/tampered.nft" "$_gen_cur"; then exit 1; fi
# Full live table passes verify (even with counter packets/bytes!)
sed 's/counter drop/counter packets 42 bytes 4200 drop/g' "$FAKE_NFT_LIVE" > "$TDIR/counted.nft"
_mesh_verify_live_bh_guard "$TDIR/counted.nft" "$_gen_cur" || exit 1

# 6) NSS wrappers:
#    6a) Absent-module fast path clears stale gre_fail marker WITHOUT calling golden helper (_mesh_quiesce_nss_bh_safe)
rm -rf "$MESH_SYS_MOD/qca_nss_gre"
: > "$MESH_QCA_GRE_FAIL_FLAG"
_mesh_quiesce_qca_nss_gre_l2() { echo "GOLDEN_QUIESCE" >> "$EVLOG"; return 0; }
_mesh_ensure_gretap_link() { echo "GOLDEN_GRETAP:$*" >> "$EVLOG"; return 0; }
_mesh_apply_tun_rps() { :; }
_mesh_apply_l2_runtime_guards() { :; }
: > "$EVLOG"
_mesh_quiesce_nss_bh_safe
[ ! -f "$MESH_QCA_GRE_FAIL_FLAG" ] || exit 1
if grep -q 'GOLDEN_QUIESCE' "$EVLOG"; then exit 1; fi

#    6b) Independently re-seed stale gre_fail marker -> _mesh_call_gretap_bh_safe steady-state fast path ALSO clears it!
: > "$MESH_QCA_GRE_FAIL_FLAG"
mkdir -p "$MESH_SYS_NET/dd_l2_tun" "$MESH_SYS_NET/br-lan/brif"
printf '1500\n' > "$MESH_SYS_NET/dd_l2_tun/mtu"
printf '0x1003\n' > "$MESH_SYS_NET/dd_l2_tun/flags"
ln -sfn "$MESH_SYS_NET/dd_l2_tun" "$MESH_SYS_NET/br-lan/brif/dd_l2_tun"
printf '1: dd_l2_tun: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500\n    gretap remote 172.31.253.1 local 172.31.253.14 dev phy1-sta0 ttl 64 tos inherit\n' > "$TDIR/iplink_dd_l2_tun"
: > "$MESH_RUN_DIR/bh_guard.state"
_mesh_apply_bh_guard_file "$MESH_RUN_DIR/bh_guard.state"
: > "$EVLOG"
_mesh_call_gretap_bh_safe dd_l2_tun 172.31.253.14 172.31.253.1 phy1-sta0 br-lan
[ ! -f "$MESH_QCA_GRE_FAIL_FLAG" ] || exit 1
if grep -q 'GOLDEN_GRETAP' "$EVLOG"; then exit 1; fi

#    6c) Simulate qca_nss_gre reload -> quiesce eligible again AND verifies dd_bh_n2 DOWN before GOLDEN_QUIESCE!
mkdir -p "$MESH_SYS_MOD/qca_nss_gre" "$MESH_SYS_NET/dd_bh_n2/brport" "$MESH_SYS_NET/br-meshbh/brif"
: > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; : > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
ln -sfn "$MESH_SYS_NET/dd_bh_n2" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_n2"
export CACHE_FILE="$TDIR/ctrl_status.json"
export MESH_TOPO_AUTH_FILE="$TDIR/mta_r251.json"
export MOCK_ACT_ROLE="controller"
get_active_role() { echo "${MOCK_ACT_ROLE:-controller}"; }
_now_c29=$(date +%s)
printf '{"role":"controller","topo_ver":2,"mesh_ssid":"DOANDUY_MESH","master_ip":"192.168.1.1","ts":%s,"peers":[{"ip":"192.168.1.14","parent_ip":"192.168.1.1","mac":"02:aa:bb:cc:dd:02","sta_mac":"02:aa:bb:cc:dd:02","tier_depth":1,"hop_slot":2,"l2_underlay":true,"relay_ap":true}]}\n' "$_now_c29" > "$CACHE_FILE"
printf '0x1003\n' > "$MESH_SYS_NET/dd_bh_n2/flags"
printf '1: dd_bh_n2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500\n    gretap remote 172.31.249.2 local 172.31.251.1 dev br-meshbh ttl 64 tos inherit\n' > "$TDIR/iplink_dd_bh_n2"
printf 'PARENT|1\nCHILD|2|phy2-ap1|02:aa:bb:cc:dd:02\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_bh_live_sta_auth() { return 0; }
_mesh_apply_bh_guard_file "$MESH_RUN_DIR/bh_guard.state"
: > "$EVLOG"
_mesh_quiesce_nss_bh_safe
_dline=$(grep -n '^IP:link set dev dd_bh_n2 down$' "$EVLOG" | head -n 1 | cut -d: -f1)
_qline=$(grep -n '^GOLDEN_QUIESCE$' "$EVLOG" | head -n 1 | cut -d: -f1)
[ -n "$_dline" ] && [ -n "$_qline" ] && [ "$_dline" -lt "$_qline" ] || exit 1

#    6d) Injected down failure / stuck-UP flags MUST abort BOTH wrappers BEFORE golden helper!
: > "$EVLOG"; FAKE_DOWN_FAIL=1
printf '0x1003\n' > "$MESH_SYS_NET/dd_bh_n2/flags"
if _mesh_quiesce_nss_bh_safe; then exit 1; fi
if grep -q 'GOLDEN_QUIESCE' "$EVLOG"; then exit 1; fi
: > "$EVLOG"
if _mesh_call_gretap_bh_safe dd_l2_tun 172.31.253.14 172.31.253.1 phy1-sta0 br-lan; then exit 1; fi
if grep -q 'GOLDEN_GRETAP' "$EVLOG"; then exit 1; fi
FAKE_DOWN_FAIL=0; FAKE_DOWN_STUCK_UP=1; : > "$EVLOG"
if _mesh_quiesce_nss_bh_safe; then exit 1; fi
if grep -q 'GOLDEN_QUIESCE' "$EVLOG"; then exit 1; fi
FAKE_DOWN_STUCK_UP=0

#    6e) Crash between nft commit & state rename with revoked peer -> guard recovery deletes revoked dd_bh_n2!
printf '0x1003\n' > "$MESH_SYS_NET/dd_bh_n2/flags"
printf '1: dd_bh_n2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500\n' > "$TDIR/iplink_dd_bh_n2"
printf 'PARENT|1\nCHILD|2|phy2-ap1|02:aa:bb:cc:dd:02\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_bh_live_sta_auth() { return 1; }
_mesh_install_bh_loop_guard
[ ! -d "$MESH_SYS_NET/dd_bh_n2" ] || exit 1
! grep -q '^CHILD|2|' "$MESH_RUN_DIR/bh_guard.state" || exit 1

# 7) _mesh_verify_fw4_bh_dispatch checks device->zone jump AND rule order before reject_from_*
_mesh_uci_get_committed() {
  case "$1.$2" in
    firewall.mesh_bh_zone) echo "$FAKE_MBHZ" ;;
    firewall.mesh_bh_allow_ctrl) echo "$FAKE_MBHC" ;;
    firewall.mesh_uplink_allow_bh_gre) echo "$FAKE_MUPBG" ;;
    *) echo "" ;;
  esac
}
FAKE_MBHZ="mesh_bh"; FAKE_MBHC=""; FAKE_MUPBG=""
_mesh_has_node_fw_residual || exit 1
FAKE_MBHZ=""; FAKE_MUPBG="rule"
_mesh_has_node_fw_residual || exit 1
FAKE_MUPBG=""
if _mesh_has_node_fw_residual; then exit 1; fi

# Runtime fw4 dispatch check (good vs reject-before-accept)
nft() {
  if [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$4" = "fw4" ] && [ "$5" = "input" ]; then
    echo 'iifname "br-meshbh" jump input_mesh_bh'
  elif [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$4" = "fw4" ] && [ "$5" = "input_mesh_bh" ]; then
    if [ "${FAKE_FW_BAD:-0}" = "1" ]; then
      printf 'jump reject_from_mesh_bh\nmeta l4proto gre ip saddr 172.31.249.0/24 ip daddr 172.31.251.1 accept\n'
    else
      printf 'meta l4proto gre ip saddr 172.31.249.0/24 ip daddr 172.31.251.1 accept\nmeta l4proto gre ip saddr 172.31.253.0/24 ip daddr 172.31.253.1 accept\njump reject_from_mesh_bh\n'
    fi
  fi
}
_mesh_verify_fw4_bh_dispatch mesh_bh br-meshbh controller || exit 1
FAKE_FW_BAD=1
if _mesh_verify_fw4_bh_dispatch mesh_bh br-meshbh controller; then exit 1; fi

# 8) Negative contract check: node topology parser strictly enforces topo_ver == 2
grep -q '\$_m_ver" = "2"' "$auto_mesh" || exit 1
grep -q 'topo_ver' "$auto_mesh" || exit 1
if printf '{"role":"controller","mesh_ssid":"DOANDUY_MESH","master_ip":"192.168.1.1","ts":1700000100,"topo_sig":"aa"}' | grep -q '"topo_ver":[[:space:]]*2'; then exit 1; fi
if printf '{"topo_ver":1,"role":"controller","mesh_ssid":"DOANDUY_MESH","master_ip":"192.168.1.1","ts":1700000100,"topo_sig":"aa"}' | grep -q '"topo_ver":[[:space:]]*2'; then exit 1; fi
# 9) nftables v1.1.6 (OpenWrt) & v1.0.6 (Debian) canonicalization verification
_mesh_bh_render_guard "$TDIR/gstate_test" "0123456789abcdef" > "$TDIR/v116_exp.nft"
sed -E \
  -e 's/meta iifname \{ "dd_bh_\*" \}/iifname "dd_bh_*"/g' \
  -e 's/meta oifname \{ "dd_bh_\*" \}/oifname "dd_bh_*"/g' \
  -e 's/meta iifname \{ "dd_bh_\*", "dd_l2_\*" \}/iifname { "dd_bh_*", "dd_l2_*" }/g' \
  -e 's/meta iifname \{ "dd_l2_\*", "dd_bh_\*" \}/iifname { "dd_bh_*", "dd_l2_*" }/g' \
  -e 's/meta oifname \{ "dd_bh_\*", "dd_l2_\*" \}/oifname { "dd_bh_*", "dd_l2_*" }/g' \
  -e 's/^(\t\t)(ibrname|obrname) /\1meta \2 /' \
  -e 's/meta iifname "/iifname "/g' \
  -e 's/0x8100/8021q/g' -e 's/0x88a8/8021ad/g' \
  -e 's/vlan type \{ 8021q, 8021ad \}/vlan type { 8021q, 8021ad }/g' \
  -e 's/ether type 0x0800 ip /ip /g' \
  -e 's/ether type 0x0806 arp /arp /g' \
  -e 's/ether type ip ip /ip /g' \
  -e 's/ip protocol 47/ip protocol gre/g' \
  -e 's/ip frag-off & 0x1fff != 0/ip frag-off \& 0x1fff != 0x0/g' \
  -e 's/@th,16,16 0x6558/gre protocol 0x6558/g' \
  -e 's/@th,32,32 253/@th,32,32 0xfd/g' \
  -e 's/@ll,128,16 0x0800 @ll,216,8 47/vlan type ip @ll,104,8 0x2f/g' \
  -e 's/@ll,128,16 \{ 8021q, 8021ad \}/vlan type { 0x8100, 0x88a8 }/g' \
  -e 's/counter (accept|drop)/counter packets 7 bytes 700 \1/g' \
  "$TDIR/v116_exp.nft" > "$TDIR/v116_live.nft"
nft() {
  if [ "$1" = "list" ] && [ "$2" = "table" ]; then
    cat "$TDIR/v116_live.nft"
    return 0
  fi
  return 0
}
_mesh_verify_live_bh_guard "$TDIR/v116_exp.nft" "0123456789abcdef" || exit 1
sed -E 's/ip frag-off & 0x1fff != 0x0/ip frag-off \& 8191 != 0/g; s/gre protocol 0x6558/th dport 25944/g' "$TDIR/v116_live.nft" > "$TDIR/v106_live.nft"
nft() {
  if [ "$1" = "list" ] && [ "$2" = "table" ]; then
    cat "$TDIR/v106_live.nft"
    return 0
  fi
  return 0
}
_mesh_verify_live_bh_guard "$TDIR/v116_exp.nft" "0123456789abcdef" || exit 1
# 10) Codex Post-Edit Audit regression tests (P0 lock ownership, P1 recovery/guard fail-closed, P2 negative nft equiv)
# 10a) _mesh_quiesce_nss_bh_safe MUST reject MESH_QCA_GRE_HOLD_LOCK=1 without fd3 & fd7 flags
if MESH_QCA_GRE_HOLD_LOCK=1 MESH_BH_HOLD_ENABLE_LOCK=0 MESH_DNSMASQ_HOLD_LOCK=0 _mesh_quiesce_nss_bh_safe; then exit 1; fi
# 10b) Both donor GRE paths acquire fd 3 -> fd 7 -> fd 9 and pass all 3 flags
[ "$(grep -c 'MESH_BH_HOLD_ENABLE_LOCK=1 MESH_DNSMASQ_HOLD_LOCK=1 MESH_QCA_GRE_HOLD_LOCK=1 _mesh_quiesce_nss_bh_safe' "$auto_mesh")" -ge 2 ] || exit 1
# 10c) Failed DOWN inside _mesh_install_bh_loop_guard MUST abort BEFORE _mesh_apply_bh_guard_file!
: > "$EVLOG"
mkdir -p "$MESH_SYS_NET/dd_bh_n2/brport"
: > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; : > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
_mesh_apply_bh_guard_file() { echo "BAD_POLICY_REPLACE" >> "$EVLOG"; return 0; }
FAKE_DOWN_FAIL=1
printf '0x1003\n' > "$MESH_SYS_NET/dd_bh_n2/flags"
printf 'PARENT|1\nCHILD|2|phy2-ap1|02:aa:bb:cc:dd:02\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_bh_live_sta_auth() { return 1; }
if MESH_BH_GUARD_STRICT=1 _mesh_install_bh_loop_guard; then exit 1; fi
if grep -q 'BAD_POLICY_REPLACE' "$EVLOG"; then exit 1; fi
FAKE_DOWN_FAIL=0
# 10d) Negative nft equivalence: keeping dd_bh_gen_<hash> while mutating interface, protocol, or @ll offset MUST fail verify!
sed 's/phy2-ap1/phy2-ap9/' "$TDIR/v116_live.nft" > "$TDIR/neg_if.nft"
nft() { [ "$1" = "list" ] && cat "$TDIR/neg_if.nft"; }
if _mesh_verify_live_bh_guard "$TDIR/v116_exp.nft" "0123456789abcdef"; then exit 1; fi
sed 's/ip protocol gre/ip protocol tcp/' "$TDIR/v116_live.nft" > "$TDIR/neg_pr.nft"
nft() { [ "$1" = "list" ] && cat "$TDIR/neg_pr.nft"; }
if _mesh_verify_live_bh_guard "$TDIR/v116_exp.nft" "0123456789abcdef"; then exit 1; fi
sed 's/@ll,104,8 0x2f/@ll,112,8 0x2f/' "$TDIR/v116_live.nft" > "$TDIR/neg_ll.nft"
nft() { [ "$1" = "list" ] && cat "$TDIR/neg_ll.nft"; }
if _mesh_verify_live_bh_guard "$TDIR/v116_exp.nft" "0123456789abcdef"; then exit 1; fi
# 10e) Functional single-rule deletion tests on real _mesh_apply_l2_runtime_guards()
(
  set -eu
  _ld="$TDIR/l2g_neg"
  rm -rf "$_ld"
  mkdir -p "$_ld/sys/br-lan/brif"
  : > "$_ld/sys/br-lan/brif/lan1"
  printf '02:00:00:00:00:01\n' > "$_ld/sys/br-lan/address"
  sed -n '/^_mesh_apply_l2_runtime_guards() {$/,/^_mesh_teardown_l2_tunnels() {$/p' "$auto_mesh" | sed '$d' > "$_ld/fn.sh"
  . "$_ld/fn.sh"
  DOANDUY_MESH_TEST_SKIP_KERNEL=""
  MESH_SYS_NET="$_ld/sys"
  FLAT_BH_PFX="172.31.253"
  _get_lan_l3_device() { echo "br-lan"; }
  _mesh_uci_get_committed() { echo ""; }
  get_active_role() { echo "controller"; }
  sysctl() { return 0; }
  ip() { return 0; }
  logger() { return 0; }
  printf '0\n' > "$_ld/cnt"
  nft() {
    if [ "${1:-}" = "-f" ] && [ "${2:-}" = "-" ]; then
      _in=$(cat)
      case "$_in" in *"table bridge dd_mesh_l2_guard"*)
        printf '%s\n' "$_in" > "$_ld/live.nft"
        printf '%s\n' "$(( $(cat "$_ld/cnt") + 1 ))" > "$_ld/cnt"
      ;; esac
      return 0
    fi
    if [ "${1:-}" = "list" ] && [ "${2:-}" = "table" ] && [ -s "$_ld/live.nft" ]; then
      awk -v fam="${3:-}" -v tbl="${4:-}" '
        $0=="table "fam" "tbl" {" { p=1 }
        p { print }
        p && $0=="}" { exit }
      ' "$_ld/live.nft" | sed 's/meta //g; s/0x88a8/8021ad/g; s/0x8100/8021q/g; s/ether type 8021q vlan id/vlan id/g; s/@ll,240,24/@ll,128,24/g; s/@ll,272,24/@ll,160,24/g; s/@ll,256,24/@ll,144,24/g; s/@ll,336,24/@ll,224,24/g'
      return 0
    fi
    return 1
  }
  _mesh_apply_l2_runtime_guards "" ""
  [ "$(cat "$_ld/cnt")" = "1" ] || exit 1
  _mesh_apply_l2_runtime_guards "" ""
  [ "$(cat "$_ld/cnt")" = "1" ] || exit 1
  # Delete ONLY input arp daddr ip rule (leaving ip saddr/daddr & arp saddr intact) -> MUST re-apply!
  awk '/chain input \{/{ci=1} /chain forward \{/{ci=0} ci && /iifname "dd_l2_\*"/ && /arp daddr ip/ && !d {d=1; next} {print}' "$_ld/live.nft" > "$_ld/tmp.nft" && mv -f "$_ld/tmp.nft" "$_ld/live.nft"
  _mesh_apply_l2_runtime_guards "" ""
  [ "$(cat "$_ld/cnt")" = "2" ] || exit 1
  # Delete ONLY forward oifname "dd_l2_*" tagged ip daddr (@ll,272,24) rule -> MUST re-apply!
  awk '/chain forward \{/{cf=1} /chain output \{/{cf=0} cf && /oifname "dd_l2_\*"/ && /@ll,272,24/ && !d {d=1; next} {print}' "$_ld/live.nft" > "$_ld/tmp.nft" && mv -f "$_ld/tmp.nft" "$_ld/live.nft"
  _mesh_apply_l2_runtime_guards "" ""
  [ "$(cat "$_ld/cnt")" = "3" ] || exit 1
  # Delete ONLY dd_mesh_l2_arp_guard input br-lan arp saddr ip rule -> MUST re-apply!
  awk '/table arp dd_mesh_l2_arp_guard \{/{ta=1} ta && /iifname "br-lan" arp saddr ip/ && !d {d=1; next} {print}' "$_ld/live.nft" > "$_ld/tmp.nft" && mv -f "$_ld/tmp.nft" "$_ld/live.nft"
  _mesh_apply_l2_runtime_guards "" ""
  [ "$(cat "$_ld/cnt")" = "4" ] || exit 1
  # Mutate predicate (narrow input arp daddr ip drop by prepending ether saddr) -> MUST re-apply!
  awk '/chain input \{/{ci=1} /chain forward \{/{ci=0} ci && /iifname "dd_l2_\*"/ && /arp daddr ip/ && !d {sub(/arp daddr ip/, "ether saddr 02:00:00:00:00:99 arp daddr ip"); d=1} {print}' "$_ld/live.nft" > "$_ld/tmp.nft" && mv -f "$_ld/tmp.nft" "$_ld/live.nft"
  _mesh_apply_l2_runtime_guards "" ""
  [ "$(cat "$_ld/cnt")" = "5" ] || exit 1
)

# 10f) Functional restore negative tests (P1 #1: reassigned child slot, bad route, missing brif, missing/0 wired carrier)
_mesh_apply_bh_guard_file() {
  cp "$1" "$MESH_RUN_DIR/bh_guard.state"
  return 0
}
MOCK_ACT_ROLE="node"
_mesh_bh_verify_topo_auth() { echo "02:00:00:00:00:01|13|1|true|192.168.1.1|1|02:00:00:00:00:01|sig1|1700000100|kfp1"; }
_mesh_uci_get_committed() {
  case "$1.$2" in
    network.lan.ipaddr) echo "192.168.1.13" ;;
    doanduy_mesh.mesh.master_lan_ip) echo "192.168.1.1" ;;
    *) echo "" ;;
  esac
}
printf '{"topo_ver":2,"peers":[{"ip":"192.168.1.14","parent_ip":"192.168.1.13","mac":"02:aa:bb:cc:dd:02","sta_mac":"02:aa:bb:cc:dd:02","tier_depth":2,"hop_slot":9,"l2_underlay":true,"relay_ap":true}]}\n' > "$MESH_TOPO_AUTH_FILE"
mkdir -p "$MESH_SYS_NET/dd_bh_n2/brport" "$MESH_SYS_NET/br-meshbh/brif"
printf '1\n' > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
ln -sfn "$MESH_SYS_NET/dd_bh_n2" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_n2"
printf 'PARENT|13\nCHILD|2|phy2-ap1|02:aa:bb:cc:dd:02\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_bh_live_sta_auth() { return 0; }
_mesh_restore_authorized_bh_locked || true
[ ! -d "$MESH_SYS_NET/dd_bh_n2" ] || exit 1
! grep -q '^CHILD|2|' "$MESH_RUN_DIR/bh_guard.state" || exit 1

MOCK_ACT_ROLE="controller"; MOCK_RDEV="lo"
mkdir -p "$MESH_SYS_NET/dd_bh_n2/brport" "$MESH_SYS_NET/br-meshbh/brif"
printf '1\n' > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
ln -sfn "$MESH_SYS_NET/dd_bh_n2" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_n2"
printf 'PARENT|1\nCHILD|2|phy2-ap1|02:aa:bb:cc:dd:02\n' > "$MESH_RUN_DIR/bh_guard.state"
if _mesh_restore_authorized_bh_locked; then exit 1; fi
[ ! -d "$MESH_SYS_NET/dd_bh_n2" ] || exit 1
! grep -q '^CHILD|2|' "$MESH_RUN_DIR/bh_guard.state" || exit 1
MOCK_RDEV="br-meshbh"

mkdir -p "$MESH_SYS_NET/dd_bh_n2/brport"
rm -rf "$MESH_SYS_NET/br-meshbh/brif"
printf '1\n' > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
printf 'PARENT|1\nCHILD|2|phy2-ap1|02:aa:bb:cc:dd:02\n' > "$MESH_RUN_DIR/bh_guard.state"
if _mesh_restore_authorized_bh_locked; then exit 1; fi
[ ! -d "$MESH_SYS_NET/dd_bh_n2" ] || exit 1
! grep -q '^CHILD|2|' "$MESH_RUN_DIR/bh_guard.state" || exit 1

_mesh_bh_live_fdb_port() { echo "eth1"; }
_mesh_bh_is_wireless_or_tun_port() { return 1; }
rm -rf "$MESH_SYS_NET/eth1"
if _mesh_bh_reconcile_state_entry_auth WIRED_CHILD 2 eth1 02:aa:bb:cc:dd:02 192.168.1.14 192.168.1.1 br-lan ""; then exit 1; fi
mkdir -p "$MESH_SYS_NET/eth1"
printf '0\n' > "$MESH_SYS_NET/eth1/carrier"
if _mesh_bh_reconcile_state_entry_auth WIRED_CHILD 2 eth1 02:aa:bb:cc:dd:02 192.168.1.14 192.168.1.1 br-lan ""; then exit 1; fi
: > "$WIRED_WAN_MARKER"
_mesh_bh_verify_topo_auth() { echo "02:00:00:00:00:01|2|1|true|192.168.1.1|1|02:00:00:00:00:01|sig1|1700000100|kfp1"; }
rm -f "$MESH_SYS_NET/eth1/carrier"
if _mesh_bh_reconcile_state_entry_auth WIRED_UPLINK 2 1 eth1 02:00:00:00:00:01 192.168.1.1 192.168.1.14 br-lan; then exit 1; fi
printf '0\n' > "$MESH_SYS_NET/eth1/carrier"
if _mesh_bh_reconcile_state_entry_auth WIRED_UPLINK 2 1 eth1 02:00:00:00:00:01 192.168.1.1 192.168.1.14 br-lan; then exit 1; fi

# 10f-5: Positive restore for WIRED_CHILD whose sta_mac != canonical mac -> MUST succeed and keep link UP!
MOCK_ACT_ROLE="controller"; MOCK_RDEV="br-lan"
printf '{"role":"controller","topo_ver":2,"mesh_ssid":"DOANDUY_MESH","master_ip":"192.168.1.1","ts":%s,"peers":[{"ip":"192.168.1.14","parent_ip":"192.168.1.1","mac":"02:aa:bb:cc:dd:02","sta_mac":"02:11:22:33:44:99","tier_depth":1,"hop_slot":2,"l2_underlay":true,"relay_ap":true}]}\n' "$(date +%s)" > "$CACHE_FILE"
mkdir -p "$MESH_SYS_NET/eth1" "$MESH_SYS_NET/dd_bh_n2/brport" "$MESH_SYS_NET/br-meshbh/brif"
printf '1\n' > "$MESH_SYS_NET/eth1/carrier"
printf '1\n' > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
ln -sfn "$MESH_SYS_NET/dd_bh_n2" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_n2"
_mesh_bh_live_fdb_port() { echo "eth1"; }
_mesh_bh_is_wireless_or_tun_port() { return 1; }
nft() {
  if [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$5" = "input" ]; then echo 'iifname "br-lan" jump input_lan'; return 0; fi
  if [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$5" = "input_lan" ]; then echo 'jump accept_from_lan'; return 0; fi
  return 0
}
printf 'PARENT|1\nWIRED_CHILD|2|eth1|02:aa:bb:cc:dd:02|192.168.1.14|192.168.1.1|br-lan\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_restore_authorized_bh_locked || exit 1
[ -d "$MESH_SYS_NET/dd_bh_n2" ] || exit 1

# 10f-6: Positive restore for wireless UPLINK verifies mesh_uplink + .253 IP + mesh_bh relay -> MUST succeed!
MOCK_ACT_ROLE="node"; MOCK_RDEV="phy1-sta0"
_mesh_uci_get_committed() {
  case "$1.$2" in
    network.lan.ipaddr) echo "192.168.1.13" ;;
    network.mesh_uplink.ipaddr) echo "172.31.253.13" ;;
    doanduy_mesh.mesh.master_lan_ip) echo "192.168.1.1" ;;
    *) echo "" ;;
  esac
}
_mesh_bh_verify_topo_auth() { echo "02:00:00:00:00:01|13|1|true|192.168.1.1|1|02:00:00:00:00:01|sig1|1700000100|kfp1"; }
get_local_uplink_info() { echo "02:00:00:00:00:01|-35|2401"; }
mkdir -p "$MESH_SYS_NET/dd_bh_tun/brport" "$MESH_SYS_NET/br-meshbh/brif"
printf '0\n' > "$MESH_SYS_NET/dd_bh_tun/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_tun/brport/hairpin_mode"
ln -sfn "$MESH_SYS_NET/dd_bh_tun" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_tun"
nft() {
  if [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$5" = "input" ]; then
    printf 'iifname "phy1-sta0" jump input_mesh_uplink\niifname "br-meshbh" jump input_mesh_bh\n'
  elif [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$5" = "input_mesh_uplink" ]; then
    printf 'meta l4proto gre ip saddr 172.31.251.0/24 ip daddr 172.31.249.0/24 accept\nmeta l4proto gre ip daddr 172.31.253.1 ip saddr 172.31.253.13 accept\njump reject_from_mesh_uplink\n'
  elif [ "$1" = "list" ] && [ "$2" = "chain" ] && [ "$5" = "input_mesh_bh" ]; then
    printf 'meta l4proto gre ip saddr 172.31.249.0/24 ip daddr 172.31.251.0/24 accept\njump reject_from_mesh_bh\n'
  fi
  return 0
}
printf 'PARENT|13\nUPLINK|13|1|phy1-sta0\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_restore_authorized_bh_locked || exit 1
[ -d "$MESH_SYS_NET/dd_bh_tun" ] || exit 1

# 10f-7: r251.9 donor candidate selection stability (wireless .253 miss -> omit, 2-miss expire, direct wired ok, relayed wired omit)
sed -n '/^_mesh_bh_is_wireless_or_tun_port() {$/,/^}$/p' "$2" > "$1/iswt.sh"
. "$1/iswt.sh"
{
  echo "_test_r2519_sel() {"
  sed -n '/# r251\.9:/,/# \/r251\.9/p' "$2"
  echo "}"
} > "$1/r251_9_sel.sh"
. "$1/r251_9_sel.sh"
MESH_DONOR_SLOTS_FILE="$1/donor_slots"
FLAT_BH_PFX="172.31.253"
FLAT_BH_DEV="br-meshbh"
MESH_SYS_NET="$1/dnet"
_bh_cache_dir="$1/bhcache"
mkdir -p "$MESH_SYS_NET/br-lan/brif/lan1" "$MESH_SYS_NET/br-lan/brif/dd_l2_n13" "$MESH_SYS_NET/dd_dw_2" "$_bh_cache_dir"
is_r1_lan_tunnel_active() { return 1; }
_mesh_bh_live_fdb_port() { echo "$MOCK_FDB_PORT"; }
lan_dev="br-lan"; lip="192.168.1.1"; lan_prefix="192.168.1"
nmac="02:AA:BB:CC:DD:14"; nip="192.168.1.14"; _j_sub="192.168.1.0/24"
_peer_auth_ok=1; _rdonor="true"; _rel_auth_ok=1; rubssid="02:00:00:00:00:13"; _cand_smac=""
printf '%s|2\n' "$nmac" > "$MESH_DONOR_SLOTS_FILE"
ip() {
  if [ "$1" = "-d" ] && [ "$2" = "link" ] && [ "$3" = "show" ] && [ "$4" = "dev" ] && [ "$5" = "dd_dw_2" ]; then
    echo "gre remote 172.31.253.44 local 172.31.253.1 dev br-meshbh ikey 2502 okey 2502 tos inherit"
    return 0
  fi
  return 0
}
# (1a) Hit with .253.44 suffix != .14 LAN suffix
_bh_d_map="${nmac}|172.31.253.44"; _donor_cands=""
_test_r2519_sel
[ "$_donor_cands" = " ${nmac}|172.31.253.1|172.31.253.44|br-meshbh" ] || { echo "FAIL 1a: $_donor_cands"; exit 1; }
# (1b) Single underlay miss while LAN probe succeeds (wireless L2) -> MUST omit (never flip to br-lan!)
_bh_d_map=""; _donor_cands=""; MOCK_FDB_PORT="dd_l2_n44"
_test_r2519_sel
[ -z "$_donor_cands" ] || { echo "FAIL 1b: $_donor_cands"; exit 1; }
# (1c) Single miss preserves healthy dd_dw_2 slot via _mesh_sync_ctrl_donor_peers hysteresis (_mc=1 < 2)
mkdir -p "$1/d_tmp"
_mesh_uci_get_committed() {
  case "$1.$2" in
    network.mesh_donor_2.ipaddr) echo "172.31.250.5" ;;
    network.mesh_donor_2.gateway) echo "172.31.250.6" ;;
    network.mesh_donor_2.device) echo "dd_dw_2" ;;
    network.mesh_donor_2.mtu) echo "1420" ;;
    network.mesh_donor_2) echo "interface" ;;
    firewall.mesh_donor_wan_zone) echo "zone" ;;
    firewall.mesh_donor_wan_zone.device) echo "dd_dw_+" ;;
    firewall.mesh_donor_wan_zone.network) echo "mesh_donor_2" ;;
    *) echo "" ;;
  esac
}
_d_sync_log="$1/d_sync.log"; : > "$_d_sync_log"
(
  sed -n '/^_mesh_sync_ctrl_donor_peers() {$/,/^_mesh_controller_has_donor_internet() {$/p' "$2" | sed '$d' \
    | sed "s|/tmp/doanduy_mesh_donor_miss_|$1/dmiss_|g; s|/tmp/mesh_donor_map.json|$1/dmap.json|g; s|/www/mesh_donor_map.json|$1/wdmap.json|g; s|/tmp/doanduy_mesh_donor_cands_count|$1/dcnt|g; s|\[ -x /etc/init.d/network \] && /etc/init.d/network reload|_mock_net_init reload|g; s|\[ -x /etc/init.d/firewall \] && /etc/init.d/firewall reload|_mock_fw_init reload|g" > "$1/dsync.sh"
  _mock_net_init() { echo "NET_RELOAD" >> "$_d_sync_log"; }
  _mock_fw_init() { echo "FW_RELOAD" >> "$_d_sync_log"; }
  _mesh_quiesce_nss_bh_safe() { echo "QUIESCE" >> "$_d_sync_log"; return 0; }
  _mesh_calc_donor_tun_mtu() { echo "1420"; }
  _mesh_apply_tun_rps() { :; }
  _mesh_ensure_donor_mss() { :; }
  _mesh_uci_apply_isolated() { echo "UCI" >> "$_d_sync_log"; return 0; }
  ifup() { echo "IFUP:$*" >> "$_d_sync_log"; return 0; }
  sysctl() { :; }
  ip() {
    case "$*" in
      "-d link show dev dd_dw_2") echo "gre remote 172.31.253.44 local 172.31.253.1 dev br-meshbh ikey 2502 okey 2502 tos inherit"; return 0 ;;
      "-4 addr show dev dd_dw_2") echo "    inet 172.31.250.5/30 peer 172.31.250.6/30 scope global dd_dw_2"; return 0 ;;
      "link del dev dd_dw_2"*) echo "DEL_DD_DW_2" >> "$_d_sync_log"; rm -rf "$MESH_SYS_NET/dd_dw_2"; return 0 ;;
    esac
    return 0
  }
  . "$1/dsync.sh"
  _mesh_sync_ctrl_donor_peers ""
  [ ! -s "$_d_sync_log" ] || { echo "FAIL 1c churn: $(cat "$_d_sync_log")"; exit 1; }
  [ -d "$MESH_SYS_NET/dd_dw_2" ] || { echo "FAIL 1c deleted on miss 1"; exit 1; }
  # Next cycle hit clears miss counter
  _mesh_sync_ctrl_donor_peers "${nmac}|172.31.253.1|172.31.253.44|br-meshbh"
  [ ! -e "$1/dmiss_2" ] || { echo "FAIL 1c miss counter not cleared"; exit 1; }
  [ ! -s "$_d_sync_log" ] || { echo "FAIL 1c hit churn: $(cat "$_d_sync_log")"; exit 1; }
  # (2) Two consecutive misses expire dd_dw_2 cleanly
  _mesh_sync_ctrl_donor_peers ""
  [ -d "$MESH_SYS_NET/dd_dw_2" ] || { echo "FAIL 2a deleted early"; exit 1; }
  _mesh_sync_ctrl_donor_peers ""
  grep -q '^DEL_DD_DW_2$' "$_d_sync_log" || { echo "FAIL 2b did not expire on miss 2"; exit 1; }
  grep -q '^NET_RELOAD$' "$_d_sync_log" || { echo "FAIL 2b missing NET_RELOAD"; exit 1; }
  grep -q '^FW_RELOAD$' "$_d_sync_log" || { echo "FAIL 2b missing FW_RELOAD"; exit 1; }
) || exit 1
# (3) Direct physical wired L2 donor -> emits br-lan tuple
nmac="02:AA:BB:CC:DD:15"; nip="192.168.1.15"; rubssid=""; _cand_smac=""; _bh_d_map=""; _donor_cands=""; MOCK_FDB_PORT="lan1"
_test_r2519_sel
[ "$_donor_cands" = " ${nmac}|192.168.1.1|192.168.1.15|br-lan" ] || { echo "FAIL 3 wired direct: $_donor_cands"; exit 1; }
# (4) Wired donor behind wireless relay (FDB on dd_l2_n13) -> MUST omit
_donor_cands=""; MOCK_FDB_PORT="dd_l2_n13"
_test_r2519_sel
[ -z "$_donor_cands" ] || { echo "FAIL 4 relayed wired: $_donor_cands"; exit 1; }
# (5) Routed L3 donor with no existing .253 binding -> emits br-lan tuple
_j_sub="192.168.20.0/24"; _donor_cands=""; MOCK_FDB_PORT=""
_test_r2519_sel
[ "$_donor_cands" = " ${nmac}|192.168.1.1|192.168.1.15|br-lan" ] || { echo "FAIL 5 routed: $_donor_cands"; exit 1; }

# 10f-8: r251.10 arp_announce=0 on wireless dd_bh endpoints + fail-closed when conf/all/arp_announce!=0
sed -n '/^_mesh_bh_ensure_arp_sysctls() {$/,/^}$/p' "$2" > "$1/arp_fn.sh"
. "$1/arp_fn.sh"
MESH_PROC_IPV4_CONF="$1/pconf"
mkdir -p "$MESH_PROC_IPV4_CONF/all" "$MESH_PROC_IPV4_CONF/br-meshbh" "$MESH_PROC_IPV4_CONF/phy1-sta0"
printf '0\n' > "$MESH_PROC_IPV4_CONF/all/arp_announce"
printf '0\n' > "$MESH_PROC_IPV4_CONF/br-meshbh/arp_ignore"
printf '2\n' > "$MESH_PROC_IPV4_CONF/br-meshbh/arp_announce"
printf '0\n' > "$MESH_PROC_IPV4_CONF/phy1-sta0/arp_ignore"
printf '2\n' > "$MESH_PROC_IPV4_CONF/phy1-sta0/arp_announce"
_mesh_bh_ensure_arp_sysctls "br-meshbh" || { echo "FAIL 10f-8a br-meshbh"; exit 1; }
_mesh_bh_ensure_arp_sysctls "phy1-sta0" || { echo "FAIL 10f-8a phy1-sta0"; exit 1; }
[ "$(tr -d ' \r\n' < "$MESH_PROC_IPV4_CONF/br-meshbh/arp_ignore")" = "1" ] || exit 1
[ "$(tr -d ' \r\n' < "$MESH_PROC_IPV4_CONF/br-meshbh/arp_announce")" = "0" ] || exit 1
[ "$(tr -d ' \r\n' < "$MESH_PROC_IPV4_CONF/phy1-sta0/arp_ignore")" = "1" ] || exit 1
[ "$(tr -d ' \r\n' < "$MESH_PROC_IPV4_CONF/phy1-sta0/arp_announce")" = "0" ] || exit 1
# Negative: conf/all/arp_announce=2 MUST fail closed WITHOUT lowering global value!
printf '2\n' > "$MESH_PROC_IPV4_CONF/all/arp_announce"
if _mesh_bh_ensure_arp_sysctls "br-meshbh"; then echo "FAIL 10f-8b should fail when all=2"; exit 1; fi
[ "$(tr -d ' \r\n' < "$MESH_PROC_IPV4_CONF/all/arp_announce")" = "2" ] || { echo "FAIL 10f-8b lowered all/arp_announce"; exit 1; }
# Restore test under all=2 prunes wireless CHILD & UPLINK while keeping WIRED_CHILD!
mkdir -p "$MESH_SYS_NET/dd_bh_n2/brport" "$MESH_SYS_NET/dd_bh_n3/brport" "$MESH_SYS_NET/dd_bh_tun/brport" "$MESH_SYS_NET/br-meshbh/brif"
printf '1\n' > "$MESH_SYS_NET/dd_bh_n2/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_n2/brport/hairpin_mode"
printf '1\n' > "$MESH_SYS_NET/dd_bh_n3/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_n3/brport/hairpin_mode"
printf '0\n' > "$MESH_SYS_NET/dd_bh_tun/brport/isolated"; printf '0\n' > "$MESH_SYS_NET/dd_bh_tun/brport/hairpin_mode"
ln -sfn "$MESH_SYS_NET/dd_bh_n2" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_n2"
ln -sfn "$MESH_SYS_NET/dd_bh_n3" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_n3"
ln -sfn "$MESH_SYS_NET/dd_bh_tun" "$MESH_SYS_NET/br-meshbh/brif/dd_bh_tun"
_mesh_bh_verify_child_tuple() { return 0; }
_mesh_bh_reconcile_state_entry_auth() { return 0; }
MOCK_ACT_ROLE="controller"
ip() {
  if [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "get" ]; then echo "$4 dev br-lan src 192.168.1.1"; return 0; fi
  return 0
}
printf 'PARENT|1\nWIRED_CHILD|2|eth1|02:aa:bb:cc:dd:02|192.168.1.14|192.168.1.1|br-lan\nCHILD|3|phy2-ap1|02:aa:bb:cc:dd:03\nUPLINK|13|1|phy1-sta0\n' > "$MESH_RUN_DIR/bh_guard.state"
_mesh_apply_bh_guard_file() { cp "$1" "$MESH_RUN_DIR/bh_guard.state"; return 0; }
_mesh_bh_del_link_locked() { rm -rf "$MESH_SYS_NET/$1"; return 0; }
_mesh_verify_fw4_bh_dispatch() { return 0; }
_mesh_restore_authorized_bh_locked || { echo "FAIL 10f-8c restore returned non-zero on selective ARP prune"; exit 1; }
grep -q '^WIRED_CHILD|2|' "$MESH_RUN_DIR/bh_guard.state" || { echo "FAIL 10f-8c WIRED_CHILD missing: $(cat "$MESH_RUN_DIR/bh_guard.state")"; exit 1; }
[ -d "$MESH_SYS_NET/dd_bh_n2" ] || { echo "FAIL 10f-8c dd_bh_n2 deleted"; exit 1; }
[ ! -e "$MESH_SYS_NET/dd_bh_n3" ] || { echo "FAIL 10f-8c dd_bh_n3 not deleted"; exit 1; }
[ ! -e "$MESH_SYS_NET/dd_bh_tun" ] || { echo "FAIL 10f-8c dd_bh_tun not deleted"; exit 1; }
! grep -q '^CHILD|3|' "$MESH_RUN_DIR/bh_guard.state" || { echo "FAIL 10f-8c wireless CHILD kept in state"; exit 1; }
! grep -q '^UPLINK|13|' "$MESH_RUN_DIR/bh_guard.state" || { echo "FAIL 10f-8c wireless UPLINK kept in state"; exit 1; }
[ -d "$MESH_SYS_NET/dd_bh_n2" ] || { echo "FAIL 10f-8c WIRED_CHILD pruned"; exit 1; }
! grep -q '\[ "\$_dtype" = "E" \]' "$2" || { echo "FAIL 10f-8e wrong E discriminator"; exit 1; }
grep -q '\[ "\$_dtype" = "L" \]' "$2" || { echo "FAIL 10f-8e missing L discriminator"; exit 1; }
# Verify zero hardcoded arp_announce=2 left in production auto_mesh
! grep -q 'echo 2 > "/proc/sys/net/ipv4/conf/' "$2" || { echo "FAIL 10f-8d leftover arp_announce=2"; exit 1; }
unset MESH_PROC_IPV4_CONF

echo "Case 29 (r251.7) passed."
EOF_R251

  busybox ash -e "$_r251/run_r251.sh" "$_r251" "$auto_mesh"
  dash -e "$_r251/run_r251.sh" "$_r251" "$auto_mesh"
)
echo "r251.7 1-hop dd_bh GRETAP tree regression checks passed."

# 4. Mesh 3D Real-Hardware Library, Matcher, Cutout, Topology & Icon Cache Checks (r252)
if command -v node >/dev/null 2>&1; then
  node - << 'NODEEOF_M3D'
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const crypto = require('node:crypto');
const root = process.cwd();
const resDir = path.join(root, 'luci-app-doanduy-modem', 'htdocs', 'luci-static', 'resources', 'doanduy');
const routersDir = path.join(resDir, 'routers');
const manifestPath = path.join(routersDir, 'manifest.json');
const manifestRaw = fs.readFileSync(manifestPath);
assert.equal(manifestRaw.includes(0x0d), false, 'CR byte found in manifest.json');
assert.ok(manifestRaw.length <= 240 * 1024, 'manifest.json must stay well below 524288B Lua cap: ' + manifestRaw.length);
const manifest = JSON.parse(manifestRaw.toString('utf8'));

// 4.1 Verify all 450..620 WebP ASCII LF JSON assets + unique SHA256 + budgets
assert.ok(manifest.devices.length >= 450 && manifest.devices.length <= 620, 'Expected 450..620 devices in manifest.json, got ' + manifest.devices.length);
assert.equal(manifest.count, manifest.devices.length, 'manifest.count must match manifest.devices.length');
let totalBytes = 0;
let rawWebpBytes = 0;
const kwMap = new Map();
const shaSet = new Set();
for (const dev of manifest.devices) {
  const fp = path.join(routersDir, dev.asset);
  assert.ok(fs.existsSync(fp), 'Missing asset: ' + dev.asset);
  const rawBuf = fs.readFileSync(fp);
  assert.equal(rawBuf.includes(0x0d), false, 'CR byte found in ' + dev.asset);
  totalBytes += rawBuf.length;
  const doc = JSON.parse(rawBuf.toString('utf8'));
  assert.equal(doc.id, dev.id);
  assert.ok(/^data:image\/webp;base64,[A-Za-z0-9+/=]+$/.test(doc.dataUrl), 'Bad dataUrl in ' + dev.asset);
  const bin = Buffer.from(doc.dataUrl.slice('data:image/webp;base64,'.length), 'base64');
  assert.equal(bin.subarray(0, 4).toString('ascii'), 'RIFF', 'Bad RIFF in ' + dev.asset);
  assert.equal(bin.subarray(8, 12).toString('ascii'), 'WEBP', 'Bad WEBP in ' + dev.asset);
  const sh = crypto.createHash('sha256').update(bin).digest('hex');
  assert.ok(!shaSet.has(sh), 'Duplicate WebP SHA256 in ' + dev.asset);
  shaSet.add(sh);
  rawWebpBytes += bin.length;
  assert.ok(bin.length <= 16 * 1024, 'WebP asset exceeds 16 KiB cap in ' + dev.asset + ': ' + bin.length);
  assert.ok(doc.w >= 16 && doc.w <= 384 && doc.h >= 16 && doc.h <= 384, 'Bad dims in ' + dev.asset);
  assert.equal(dev.accel, undefined, 'Fabricated static accel field must be absent in ' + dev.id);
  assert.equal(dev.antennas, undefined, 'Unverified static antennas field must be absent in ' + dev.id);
  assert.equal(typeof dev.chipset, 'string', 'chipset must be a string in ' + dev.id);
  if (dev.chipset) {
    assert.ok(!/wi-fi|mesh|tri-band|quad-band|auto|openwrt|cylinder|outdoor|antenna|cube|router|10g|2\.5g|ax\d{4}|ac\d{4}|be\d{4,5}|·|poe|usb|softrouter|flowoffload|aura|rgb|pocket|travel|isp/i.test(dev.chipset), 'Banned marketing/bogus token in chipset for ' + dev.id + ': ' + dev.chipset);
    assert.ok(!/^(arm64|x86_64|mips|aarch64)$/i.test(dev.chipset), 'Generic CPU arch must never be used as chipset in ' + dev.id + ': ' + dev.chipset);
  }
  for (const kw of dev.match_keywords || []) {
    const kl = kw.toLowerCase().trim();
    assert.ok(!kwMap.has(kl), 'Duplicate keyword: ' + kl + ' in ' + kwMap.get(kl) + ' and ' + dev.id);
    kwMap.set(kl, dev.id);
  }
}
assert.ok(rawWebpBytes <= 3350 * 1024, 'Raw WebP total too large: ' + rawWebpBytes);
assert.ok(totalBytes <= 4600 * 1024, 'ASCII JSON total too large: ' + totalBytes);

// Helper to load LuCI baseclass module in Node VM
function loadLuciMod(relPath, deps) {
  const src = fs.readFileSync(relPath, 'utf8');
  assert.equal(src.includes('\r'), false, 'CR found in ' + relPath);
  const cleaned = src.replace(/^'require\s+[^']+';\s*$/gm, '');
  const sandbox = Object.assign({
    baseclass: { extend: (o) => o },
    console, setTimeout, clearTimeout, setInterval, clearInterval, Date, Math, Object, Array, Number, String, Boolean, RegExp, JSON, Promise, Error, Uint8Array, Int32Array,
  }, deps || {});
  return vm.runInNewContext('(function(){\n' + cleaned + '\n})()', sandbox);
}

const matcher = loadLuciMod(path.join(resDir, 'mesh_router_matcher.js'));
const cutout = loadLuciMod(path.join(resDir, 'mesh_cutout.js'));

// 4.2 Matcher: 215/215 self-match + primary-source ground truths + negative alias checks
const byId = Object.fromEntries(manifest.devices.map((d) => [d.id, d]));
assert.equal(byId.jdcloud_arthur.chipset, 'Qualcomm IPQ6000');
assert.equal(byId.jdcloud_luban.chipset, 'MediaTek MT7621AT');
assert.equal(byId.zyxel_nwa50ax.chipset, 'MediaTek MT7621AT');
assert.equal(byId.zyxel_nr7101.chipset, 'MediaTek MT7621AT');
assert.equal(byId.dasan_h660gm.chipset, 'EcoNet EN7528');
assert.equal(byId.tplink_archer_be800.chipset, 'Qualcomm IPQ9574');
assert.equal(byId.tplink_deco_xe75.chipset, '', 'Deco XE75 Pro must not reuse non-Pro XE75 SoC');
assert.equal(byId.tplink_eap650.chipset, '', 'Indoor EAP650 must not reuse Outdoor IPQ5018');
assert.equal(byId.tplink_deco_x50.chipset, '', 'Deco X50 must not reuse X50-PoE v2 SoC');
assert.ok(!/realtek/i.test(byId.nokia_g2425g.chipset));
assert.ok(!/mediatek/i.test(byId.vnpt_ew12s.chipset));

for (const dev of manifest.devices) {
  const r = matcher.resolveRouter({ model: dev.title }, manifest, {});
  assert.equal(r.id, dev.id, 'Self-match failed for ' + dev.id + ' (got ' + r.id + ')');
}
assert.equal(matcher.resolveRouter({ model: 'JDCloud RE-SS-01' }, manifest, {}).id, 'jdcloud_arthur');
assert.equal(matcher.resolveRouter({ model: 'JDCloud Arthur' }, manifest, {}).id, 'jdcloud_arthur');
assert.equal(matcher.resolveRouter({ model: 'JDCloud RE-CP-02' }, manifest, {}).id, 'jdcloud_luban');
assert.equal(matcher.resolveRouter({ model: 'JDCloud Luban' }, manifest, {}).id, 'jdcloud_luban');
assert.equal(matcher.resolveRouter({ board_name: 'nr3053' }, manifest, {}).matchedBy, 'board_exact');
assert.equal(matcher.resolveRouter({ board_name: 'sdmc_nr3053' }, manifest, {}).matchedBy, 'board_name');
assert.equal(matcher.resolveRouter({ model: 'TP-Link EAP670' }, manifest, {}).matchedBy, 'fallback', 'EAP670 must not match EAP650');
assert.equal(matcher.resolveRouter({ model: 'Ubiquiti U6-LR' }, manifest, {}).matchedBy, 'fallback', 'U6-LR must not match U6-Pro');
assert.equal(matcher.resolveRouter({ model: 'Teltonika RUT956' }, manifest, {}).matchedBy, 'fallback', 'RUT956 must not match RUT955');
assert.equal(matcher.resolveRouter({ model: 'NETGEAR WAX202' }, manifest, {}).id, 'netgear_wax202');
assert.equal(matcher.resolveRouter({ model: 'NETGEAR WAX206' }, manifest, {}).id, 'netgear_wax206');
assert.equal(matcher.resolveRouter({ model: 'JDCloud RE-CS-02' }, manifest, {}).id, 'jdcloud_athena');
assert.equal(matcher.resolveRouter({ model: 'Wireless-Tag ZX7981PD (5G CPE DOAN BANG DUY)' }, manifest, {}).id, 'wt_zx7981pd');
assert.equal(matcher.resolveRouter({ model: 'SDMC NR3053' }, manifest, {}).id, 'sdmc_nr3053');
assert.equal(matcher.resolveRouter({ model: 'ASUS TUF-AX4200' }, manifest, {}).id, 'asus_tuf_ax4200');
assert.equal(matcher.resolveRouter({ model: 'ASUS TUF-AX6000' }, manifest, {}).id, 'asus_tuf_ax6000');
assert.equal(matcher.resolveRouter({ model: 'Unknown XYZ-9999', mac: '02:11:22:33:44:55' }, manifest, {}).matchedBy, 'fallback', 'LA/random MAC must be skipped');
assert.equal(matcher.resolveRouter({ model: 'Unknown XYZ-9999' }, manifest, {}).chipset, '', 'Fallback must never invent chipset');
// r272: Cross-device normalized title + match_keywords collision gate
const normMap = new Map();
for (const dev of manifest.devices) {
  for (const raw of [dev.title, ...(dev.match_keywords || [])]) {
    const n = matcher.normalizeText(raw);
    if (!n) continue;
    const prev = normMap.get(n);
    assert.ok(!prev || prev === dev.id, 'Normalized alias collision: "' + n + '" in ' + prev + ' and ' + dev.id);
    normMap.set(n, dev.id);
  }
}
// r272: Duydoan-IPQ-MDT new device matches, Cudy & EAP650 splits, and generic RFB negative checks
assert.equal(matcher.resolveRouter({ board_name: 'cudy,tr3000-v1-256mb', model: 'Cudy TR3000 v1 256MB' }, manifest, {}).id, 'cudy_tr3000');
assert.equal(matcher.resolveRouter({ board_name: 'cudy,wr3000-v1', model: 'Cudy WR3000' }, manifest, {}).id, 'cudy_wr3000');
assert.equal(matcher.resolveRouter({ board_name: 'cudy,ap3000-v1', model: 'Cudy AP3000' }, manifest, {}).id, 'cudy_ap3000');
assert.equal(matcher.resolveRouter({ model: 'Cudy AP3000 Outdoor' }, manifest, {}).id, 'cudy_ap3000_outdoor');
assert.equal(matcher.resolveRouter({ model: 'Cudy AP3000 v1 Outdoor' }, manifest, {}).id, 'cudy_ap3000_outdoor');
assert.equal(matcher.resolveRouter({ board_name: 'cudy,ap3000-v1-outdoor' }, manifest, {}).id, 'cudy_ap3000_outdoor');
assert.equal(matcher.resolveRouter({ model: 'AP3000' }, manifest, {}).matchedBy, 'fallback');
assert.equal(matcher.resolveRouter({ board_name: 'tplink,eap650-wall-v1', model: 'TP-Link EAP650-Wall v1' }, manifest, {}).id, 'tplink_eap650_wall');
assert.equal(matcher.resolveRouter({ board_name: 'tplink,eap650-outdoor-v1', model: 'TP-Link EAP650-Outdoor v1' }, manifest, {}).id, 'tplink_eap650_outdoor');
assert.equal(matcher.resolveRouter({ model: 'TP-Link EAP650' }, manifest, {}).id, 'tplink_eap650');
assert.equal(matcher.resolveRouter({ board_name: 'ruijie,rg-ma2820t', model: 'Ruijie RG-MA2820(T)' }, manifest, {}).id, 'ruijie_rg_ma2820t');
assert.equal(matcher.resolveRouter({ board_name: 'zlt,x28', model: 'Tozed / ZLT X28 & X28 PRO 5G CPE' }, manifest, {}).id, 'zlt_x28');
assert.equal(matcher.resolveRouter({ board_name: 'vsol,v2902a-s', model: 'VSOL V2902A-S' }, manifest, {}).id, 'vsol_v2902a_s');
assert.equal(matcher.resolveRouter({ board_name: 'bananapi,bpi-rv2-nand', model: 'Banana Pi BPi-RV2' }, manifest, {}).id, 'bananapi_bpi_rv2');
assert.equal(matcher.resolveRouter({ board_name: 'mediatek,mt7981-spim-snand-rfb' }, manifest, {}).matchedBy, 'fallback');
assert.equal(matcher.resolveRouter({ board_name: 'mediatek,mt7981' }, manifest, {}).matchedBy, 'fallback');
assert.equal(matcher.resolveRouter({ board_name: 'R103' }, manifest, {}).matchedBy, 'fallback');
assert.ok(!byId.ruijie_rg_ma2820t.chipset && !byId.zlt_x28.chipset && !byId.vsol_v2902a_s.chipset, 'Unverified/ARM64 chipset must stay empty');
// Duydoan-IPQ-MDT DTS ground-truth & cross-model negative checks
assert.equal(matcher.resolveRouter({ board_name: 'viettel,nr3053' }, manifest, {}).id, 'sdmc_nr3053');
assert.equal(matcher.resolveRouter({ board_name: 'wirelesstag,zx7981pd' }, manifest, {}).id, 'wt_zx7981pd');
assert.equal(matcher.resolveRouter({ board_name: 'xiaomi,be7000' }, manifest, {}).id, 'xiaomi_be7000');
assert.equal(matcher.resolveRouter({ board_name: 'glinet,gl-be6500' }, manifest, {}).id, 'gl_inet_gl_be6500');
assert.equal(matcher.resolveRouter({ board_name: 'jdcloud,re-cs-06' }, manifest, {}).id, 'jdcloud_be6500');
assert.notEqual(matcher.resolveRouter({ board_name: 'friendlyarm,nanopi-m5' }, manifest, {}).id, 'netgear_m6', 'NanoPi M5 must not match Netgear M6');
assert.notEqual(matcher.resolveRouter({ board_name: 'asus,zenwifi-bt8' }, manifest, {}).id, 'asus_zenwifi_xt8', 'ZenWiFi BT8 must not match ZenWiFi XT8');
assert.notEqual(matcher.resolveRouter({ board_name: 'asus,zenwifi-xt9' }, manifest, {}).id, 'asus_zenwifi_xt8', 'ZenWiFi XT9 must not match ZenWiFi XT8');
assert.notEqual(matcher.resolveRouter({ board_name: 'asus,zenwifi-et8' }, manifest, {}).id, 'asus_zenwifi_xt8', 'ZenWiFi ET8 must not match ZenWiFi XT8');
assert.notEqual(matcher.resolveRouter({ board_name: 'zte,zxhn-f7615v2' }, manifest, {}).id, 'zte_h196a', 'ZTE F7615v2 must not match H196A');
assert.equal(matcher.resolveRouter({ model: 'Router Chính', isRemoteMaster: true }, manifest, {}).needsAutoFetch, false, 'Generic remote master must not auto-fetch');
assert.equal(matcher.resolveRouter({ model: 'My Custom Brand X9000' }, manifest, { my_custom_brand_x9000: { model: 'My Custom Brand X9000' } }).matchedBy, 'custom_cache');
assert.equal(matcher.resolveRouter({ model: 'My Custom Brand X9000' }, manifest, { my_custom_brand_x9000: { model: 'My Custom Brand X9000' } }).chipset, '', 'Custom cache must never invent chipset');

// 4.3 Cutout sanitizer & allowlist
assert.equal(cutout.sanitizeModelForSearch('ASUS RT-BE88U 192.168.1.9 AA:BB:CC:DD:EE:FF'), 'ASUS RT-BE88U');
assert.equal(cutout.sanitizeModelForSearch('Router Phụ'), '');
assert.equal(cutout.isAllowedThumbnailUrl('https://ts2.mm.bing.net/th?id=OIP.abc123_XYZ-9'), true);
assert.equal(cutout.isAllowedThumbnailUrl('http://127.0.0.1/admin'), false);
assert.equal(cutout.isAllowedThumbnailUrl('https://evil.example/th?id=OIP.abc'), false);
assert.equal(cutout.isSafeRasterDataUrl('data:image/svg+xml;base64,PHN2Zz4='), false);
assert.equal(cutout.isSafeRasterDataUrl('javascript:alert(1)'), false);

// 4.3b Transient RPC error (e.g. 'busy') & thumbnail network failure MUST NOT trigger 24h negative caching
(async () => {
  let negSaveCalls = 0;
  const rBusy = await cutout.autoDiscoverAndSave({
    slug: 'transient_busy_model',
    model: 'ASUS RT-BE99',
    rpc: {
      discoverIcon: () => Promise.resolve({ success: false, code: 'busy' }),
      saveIcon: (_s, _m, _d, neg) => { if (neg) negSaveCalls++; return Promise.resolve({ success: true }); },
    },
  });
  assert.equal(rBusy.ok, false);
  assert.equal(rBusy.retryable, true);
  assert.equal(negSaveCalls, 0, 'Transient busy error must not persist negative cache');
  assert.equal(cutout.isNegativeCached('transient_busy_model', {}), false, 'Transient busy error must not mark client negative cache');

  let thumbNegCalls = 0;
  const cutoutFailThumb = loadLuciMod(path.join(resDir, 'mesh_cutout.js'), {
    fetch: () => Promise.reject(new Error('network_down')),
  });
  const rThumb = await cutoutFailThumb.autoDiscoverAndSave({
    slug: 'thumb_fail_model',
    model: 'ASUS RT-BE98',
    rpc: {
      discoverIcon: () => Promise.resolve({ success: true, candidates: [{ url: 'https://ts1.mm.bing.net/th?id=OIP.test123' }] }),
      saveIcon: (_s, _m, _d, neg) => { if (neg) thumbNegCalls++; return Promise.resolve({ success: true }); },
    },
  });
  assert.equal(rThumb.ok, false);
  assert.equal(rThumb.retryable, true);
  assert.equal(rThumb.reason, 'thumb_fetch_failed');
  assert.equal(thumbNegCalls, 0, 'Thumbnail network error must not persist negative cache');
  assert.equal(cutoutFailThumb.isNegativeCached('thumb_fail_model', {}), false);

  let mixNegCalls = 0;
  const cutoutMix = loadLuciMod(path.join(resDir, 'mesh_cutout.js'), {
    fetch: (u) => String(u).endsWith('1') ? Promise.resolve(new Response(new Blob(['x'], { type: 'image/jpeg' }))) : Promise.reject(new Error('offline')),
    Blob, Response,
    URL: { createObjectURL: () => 'blob:mock', revokeObjectURL: () => {} },
    Image: class { set src(_x) { this.naturalWidth = this.naturalHeight = 40; this.onload(); } },
    document: { createElement: () => ({ getContext: () => ({ drawImage() {}, getImageData: () => ({ data: new Uint8Array(40 * 40 * 4) }) }) }) },
  });
  const rMix = await cutoutMix.autoDiscoverAndSave({
    slug: 'mix_fail_model',
    model: 'ASUS RT-BE97',
    rpc: {
      discoverIcon: () => Promise.resolve({ success: true, candidates: [{ url: 'https://ts1.mm.bing.net/th?id=OIP.mix1' }, { url: 'https://ts2.mm.bing.net/th?id=OIP.mix2' }] }),
      saveIcon: (_s, _m, _d, neg) => { if (neg) mixNegCalls++; return Promise.resolve({ success: true }); },
    },
  });
  assert.equal(rMix.retryable, true, 'Mixed low-score + fetch error must remain retryable');
  assert.equal(mixNegCalls, 0, 'Mixed low-score + fetch error must not persist negative cache');
})().catch((e) => { console.error(e); process.exit(1); });

// 4.4 Topology normalizer edge cases + 100-toggle rAF leak check
let rafSeq = 1;
const activeRafs = new Set();
function makeEl(tag, attrs, children) {
  const el = {
    tag, attrs: attrs || {}, style: {}, dataset: {}, children: [], parent: null, isConnected: true, offsetParent: {},
    offsetWidth: 0, offsetHeight: 420, clientWidth: 960, clientHeight: 720, scrollTop: 0, scrollLeft: 0,
    value: (attrs && attrs.value) || '',
    className: (attrs && attrs.class) || '', textContent: '', listeners: Object.create(null), focused: false,
    get parentNode() { return this.parent; },
    set parentNode(p) { this.parent = p; },
    appendChild(c) {
      if (c && typeof c === 'object') {
        if (c.parent && c.parent !== this && typeof c.parent.removeChild === 'function') c.parent.removeChild(c);
        else if (c.parent === this) { const idx = this.children.indexOf(c); if (idx >= 0) this.children.splice(idx, 1); }
        c.parent = this;
      }
      this.children.push(c);
      return c;
    },
    insertBefore(c, ref) {
      if (c && typeof c === 'object') {
        if (c.parent && c.parent !== this && typeof c.parent.removeChild === 'function') c.parent.removeChild(c);
        else if (c.parent === this) { const oldI = this.children.indexOf(c); if (oldI >= 0) this.children.splice(oldI, 1); }
        c.parent = this;
      }
      const ri = ref ? this.children.indexOf(ref) : -1;
      if (ri >= 0) this.children.splice(ri, 0, c);
      else this.children.push(c);
      return c;
    },
    removeChild(c) {
      const i = this.children.indexOf(c);
      if (i >= 0) {
        this.children.splice(i, 1);
        if (c && typeof c === 'object' && c.parent === this) c.parent = null;
      }
      return c;
    },
    contains(t) {
      if (t === this) return true;
      for (const ch of this.children) {
        if (ch && typeof ch === 'object' && typeof ch.contains === 'function' && ch.contains(t)) return true;
      }
      return false;
    },
    get firstChild() { return this.children[0] || null; },
    focus() { this.focused = true; },
    getBoundingClientRect() {
      let sc = 1;
      for (let cur = this; cur; cur = cur.parent) {
        const m = String((cur.style && cur.style.transform) || '').match(/scale\(([\d.]+)\)/);
        if (m) { sc = Number(m[1]); break; }
      }
      if (this.className.includes('dd-m3d-scene')) return { left: 10, top: 20, width: 960 * sc, height: 420 * sc, bottom: 20 + 420 * sc };
      if (this.className.includes('dd-m3d-pedestal')) return { left: 10 + 100 * sc, top: 20 + 60 * sc, width: 148 * sc, height: 112 * sc, bottom: 20 + 172 * sc };
      return { left: 0, top: 0, width: 800, height: 600, bottom: 200 };
    },
    getContext() { return null; },
    addEventListener(ev, fn) { (this.listeners[ev] = this.listeners[ev] || []).push(fn); },
    removeEventListener(ev, fn) { if (this.listeners[ev]) this.listeners[ev] = this.listeners[ev].filter((f) => f !== fn); },
    dispatch(ev) { for (const fn of (this.listeners[ev] || [])) fn({ target: this, key: ev }); },
  };
  if (typeof children === 'string' || typeof children === 'number') {
    el.textContent = String(children);
  } else {
    for (const ch of (children || [])) el.appendChild(ch);
  }
  return el;
}
const mesh3d = loadLuciMod(path.join(resDir, 'mesh_3d.js'), {
  matcher, cutout,
  E: makeEl,
  document: { hidden: false, head: makeEl('head'), getElementById: () => null, createElement: makeEl, addEventListener: () => {}, removeEventListener: () => {} },
  window: { devicePixelRatio: 2, addEventListener: () => {}, removeEventListener: () => {}, matchMedia: () => ({ matches: false }) },
  fetch: () => Promise.resolve({ ok: false }),
  requestAnimationFrame: () => { const id = rafSeq++; activeRafs.add(id); return id; },
  cancelAnimationFrame: (id) => { activeRafs.delete(id); },
});

const searching = mesh3d.normalizeTopology({ success: true, role: 'searching_node', local_ip: '192.168.1.10', board_model: 'JDCloud RE-CS-02', peers: [] }, {});
assert.equal(searching.floors.length, 1);
assert.equal(searching.nodes[0].isSearching, true);

const cycle = mesh3d.normalizeTopology({
  success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-CS-02',
  peers: [
    { ip: '192.168.1.10', parent_ip: '192.168.1.11', model: 'SDMC NR3053' },
    { ip: '192.168.1.11', parent_ip: '192.168.1.10', model: 'ASUS TUF-AX4200' },
    { ip: '192.168.1.12', parent_ip: '192.168.1.12', model: 'ASUS TUF-AX6000' },
    { ip: '192.168.1.12', parent_ip: '192.168.1.1', model: 'DUP' },
    { ip: '192.168.1.13', parent_ip: '192.168.99.99', model: 'ZX7981PD', donor_slot_id: 2 },
  ]
}, {});
assert.equal(cycle.nodes.length, 5, 'Duplicate IP must be deduplicated');
assert.equal(cycle.edges.length, 4, 'All non-root nodes must attach without cycle crash');

const fleet16 = mesh3d.normalizeTopology({
  success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-CS-02',
  peers: Array.from({ length: 15 }, (_, i) => ({ ip: '192.168.1.' + (10 + i), parent_ip: i < 5 ? '192.168.1.1' : ('192.168.1.' + (10 + (i % 5))), model: 'SDMC NR3053' }))
}, {});
assert.equal(fleet16.nodes.length, 16);
assert.equal(fleet16.floors.length, 3);

const ctrl = mesh3d.createController({ container: makeEl('div'), rpc: {} });
for (let t = 0; t < 100; t++) {
  ctrl.setActive(true);
  ctrl.update(searching ? { success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', peers: [] } : null, {});
  ctrl.setActive(false);
}
assert.equal(ctrl.isAnimating(), false, 'rAF must stop after setActive(false)');
assert.equal(activeRafs.size, 0, 'No leaked rAF handles after 100 toggles');
ctrl.destroy();

// 4.4b Signal metrics, conduit colors, override keys, 1/6/12/32-node topologies, gallery pagination
assert.equal(mesh3d.parseSignalMetrics('Dây LAN', 0).badge, 'LAN', 'Wired without Mbps must not invent 1G LAN');
assert.equal(mesh3d.parseSignalMetrics('-55 dBm · 1200 Mbps', 0).isWeak, false, 'TQ=0 must not be treated as weak');
assert.equal(mesh3d.parseSignalMetrics('-78 dBm · 400 Mbps', 200).isWeak, true, 'RSSI <= -72 must be weak');
assert.equal(mesh3d.parseSignalMetrics('-60 dBm · 600 Mbps', 120).isWeak, true, 'TQ 1..139 must be weak');
assert.equal(mesh3d.getLinkColor(mesh3d.parseSignalMetrics('Dây', 0), false, false).stroke, '#ef4444');
assert.equal(mesh3d.getLinkColor(mesh3d.parseSignalMetrics('-50 dBm', 220), true, true).stroke, '#c084fc');
assert.equal(mesh3d.getLinkColor(mesh3d.parseSignalMetrics('Dây', 0), false, true).stroke, '#60a5fa');
assert.equal(mesh3d.getLinkColor(mesh3d.parseSignalMetrics('-78 dBm', 120), false, true).stroke, '#f59e0b');
assert.equal(mesh3d.getLinkColor(mesh3d.parseSignalMetrics('-45 dBm', 220), false, true).stroke, '#10b981');
assert.equal(mesh3d.getOverrideKeyForNode({ mac: '00:11:22:33:44:55', ip: '192.168.1.10' }), 'mac:00:11:22:33:44:55');
assert.equal(mesh3d.getOverrideKeyForNode({ mac: '02:11:22:33:44:55', ip: '192.168.1.10' }), 'ip:192.168.1.10');
for (const sz of [1, 6, 12, 32]) {
  const peers = Array.from({ length: sz - 1 }, (_, i) => ({
    ip: '192.168.1.' + (10 + i),
    parent_ip: i < 5 ? '192.168.1.1' : ('192.168.1.' + (10 + (i % 5))),
    model: 'SDMC NR3053'
  }));
  const tp = mesh3d.normalizeTopology({ success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-CS-02', peers }, {});
  assert.equal(tp.nodes.length, sz, 'Topology size mismatch for ' + sz);
  assert.equal(tp.edges.length, sz - 1, 'Edge count mismatch for ' + sz);
}

// 4.4c Unchanged-topology polling retries transient AUTO discovery after 60s backoff
(async () => {
  let fakeNow = 1000000;
  const origNow = Date.now;
  Date.now = () => fakeNow;
  let discoverCalls = 0;
  const sampleDataUrl = JSON.parse(fs.readFileSync(path.join(routersDir, manifest.devices[0].asset), 'utf8')).dataUrl;
  const mesh3dRetry = loadLuciMod(path.join(resDir, 'mesh_3d.js'), {
    matcher,
    cutout: Object.assign({}, cutout, {
      autoDiscoverAndSave: () => {
        discoverCalls++;
        return Promise.resolve({ ok: false, cutoutOk: true, savedOk: false, retryable: true, dataUrl: sampleDataUrl, reason: 'low_flash_space' });
      }
    }),
    E: makeEl,
    document: { hidden: false, head: makeEl('head'), getElementById: () => null, createElement: makeEl, addEventListener: () => {}, removeEventListener: () => {} },
    window: { devicePixelRatio: 1, addEventListener: () => {}, removeEventListener: () => {}, matchMedia: () => ({ matches: false }) },
    fetch: (u) => String(u).includes('manifest.json') ? Promise.resolve({ ok: true, json: () => Promise.resolve(manifest) }) : Promise.resolve({ ok: false }),
    requestAnimationFrame: () => 0,
    cancelAnimationFrame: () => {},
  });
  const rc = mesh3dRetry.createController({
    container: makeEl('div'),
    nowFn: () => fakeNow,
    telemetryGraceMs: 2500,
    rpc: { getIcons: () => Promise.resolve({ success: true, items: {}, neg: {}, overrides: { 'ip:192.168.1.1': { type: 'custom', id: 'evicted_slug' } } }) }
  });
  const unknownSt = { success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'ZZZ-BrandNew-X999', peers: [] };
  rc.setActive(true);
  rc.update(unknownSt, {});
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(discoverCalls, 0, 'Discovery must wait during 2500ms telemetry grace period before firing');
  fakeNow += 2600;
  rc.update(unknownSt, {});
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(discoverCalls, 1, 'Initial discovery must fire once after grace expires (even with evicted custom override)');
  // Open inspector & gallery and verify page cap <= 16 items
  rc.openInspector('192.168.1.1');
  const findAllByCls = (el, cls, acc) => {
    acc = acc || [];
    if (String(el.className || '').split(/\s+/).includes(cls)) acc.push(el);
    for (const c of (el.children || [])) findAllByCls(c, cls, acc);
    return acc;
  };
  const galBtns = findAllByCls(rc.element, 'dd-m3d-btn').filter((b) => String(b.textContent || '').includes('Đổi hình') || (b.children || []).some((ch) => String(ch).includes('Đổi hình')));
  if (galBtns[0] && galBtns[0].attrs && galBtns[0].attrs.click) galBtns[0].attrs.click();
  const galItems = findAllByCls(rc.element, 'dd-m3d-gal-item');
  assert.equal(galItems.length, 16, 'Gallery must render exact 16 items per page on 215-device catalog, got ' + galItems.length);
  fakeNow += 30000;
  rc.update(unknownSt, {});
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(discoverCalls, 1, 'Must respect 60s backoff on unchanged topology');
  fakeNow += 35000;
  rc.update(unknownSt, {});
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(discoverCalls, 2, 'Must retry discovery after 60s backoff even when topology is unchanged');
  rc.destroy();
  Date.now = origNow;

  // 4.4d Full gallery paging, search, close, concurrency<=3, manual AUTO force bypass, IP->MAC reset, eviction fallback, live Inspector, race/error & zoom math
  const docListeners = Object.create(null);
  const mkDoc = {
    hidden: false, head: makeEl('head'), getElementById: () => null, createElement: makeEl,
    addEventListener: (ev, fn) => { (docListeners[ev] = docListeners[ev] || []).push(fn); },
    removeEventListener: (ev, fn) => { if (docListeners[ev]) docListeners[ev] = docListeners[ev].filter((f) => f !== fn); },
  };
  const findAll = (el, pred, acc) => {
    acc = acc || [];
    if (pred(el)) acc.push(el);
    for (const c of (el.children || [])) findAll(c, pred, acc);
    return acc;
  };
  const hasCls = (el, cls) => String(el.className || '').split(/\s+/).includes(cls);
  const textOf = (el) => {
    if (el === null || el === undefined) return '';
    if (typeof el === 'string' || typeof el === 'number') return String(el);
    return String(el.textContent || '') + (el.children || []).map(textOf).join('');
  };

  // Manual AUTO force bypasses clientNegCache/sessionStorage while automatic discovery respects it
  const fakeSS = new Map();
  let forceDiscoverSeen = [];
  const cutoutForce = loadLuciMod(path.join(resDir, 'mesh_cutout.js'), {
    sessionStorage: { getItem: (k) => fakeSS.get(k) || null, setItem: (k, v) => fakeSS.set(k, v), removeItem: (k) => fakeSS.delete(k) },
  });
  cutoutForce.markNegative('force_retry_model');
  const rSkip = await cutoutForce.autoDiscoverAndSave({
    slug: 'force_retry_model', model: 'ASUS RT-FORCE1', force: false,
    rpc: { discoverIcon: (m, f) => { forceDiscoverSeen.push(f); return Promise.resolve({ success: true, candidates: [] }); }, saveIcon: () => Promise.resolve({ success: true }) }
  });
  assert.equal(rSkip.reason, 'negative_cached');
  assert.equal(forceDiscoverSeen.length, 0, 'Non-force AUTO must obey clientNegCache');
  await cutoutForce.autoDiscoverAndSave({
    slug: 'force_retry_model', model: 'ASUS RT-FORCE1', force: true,
    rpc: { discoverIcon: (m, f) => { forceDiscoverSeen.push(f); return Promise.resolve({ success: true, candidates: [] }); }, saveIcon: () => Promise.resolve({ success: true }) }
  });
  assert.deepEqual(forceDiscoverSeen, [true], 'Manual force=true must bypass clientNegCache/sessionStorage and pass force=true to RPC');

  // Gallery concurrency <= 3, paging, search, close + IP->MAC reset + eviction + live Inspector + race/error + zoom math
  let inflightAssets = 0, maxInflightAssets = 0;
  let overrideCalls = [];
  let resolveFirstOverride = null;
  let customRespMode = 'not_found';
  const m3dFull = loadLuciMod(path.join(resDir, 'mesh_3d.js'), {
    matcher, cutout: cutoutForce, E: makeEl, document: mkDoc,
    window: { devicePixelRatio: 1, addEventListener: () => {}, removeEventListener: () => {}, matchMedia: () => ({ matches: false }) },
    fetch: (u) => {
      const su = String(u);
      if (su.includes('manifest.json')) return Promise.resolve({ ok: true, json: () => Promise.resolve(manifest) });
      inflightAssets++;
      if (inflightAssets > maxInflightAssets) maxInflightAssets = inflightAssets;
      return new Promise((res) => setTimeout(() => {
        inflightAssets--;
        res({ ok: true, json: () => Promise.resolve({ dataUrl: sampleDataUrl }) });
      }, 5));
    },
    requestAnimationFrame: () => 0, cancelAnimationFrame: () => {},
  });
  const fullCtrl = m3dFull.createController({
    container: makeEl('div'),
    rpc: {
      getIcons: (slug) => {
        if (!slug) return Promise.resolve({
          success: true,
          items: { evict_me: { model: 'Old Evict' }, busy_keep: { model: 'Keep Me' } },
          neg: {},
          overrides: { 'ip:192.168.1.10': { type: 'catalog', id: 'jdcloud_athena', updated_at: 100 } }
        });
        if (slug === 'evict_me') return Promise.resolve({ success: false, code: customRespMode });
        if (slug === 'busy_keep') return Promise.resolve({ success: false, code: 'busy' });
        return Promise.resolve({ success: false, code: 'not_found' });
      },
      setIconOverride: (key, tt, tid) => {
        overrideCalls.push({ key, tt, tid });
        if (overrideCalls.length === 1) return new Promise((r) => { resolveFirstOverride = r; });
        return Promise.resolve({ success: false, code: 'low_flash_space' });
      },
      getDetails: () => Promise.resolve({ success: true, node_hosts: [{ ip: '192.168.1.1', hosts: [] }] })
    }
  });
  const topoBase = {
    success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'Old Evict',
    peers: [{ ip: '192.168.1.10', parent_ip: '192.168.1.1', model: 'SDMC NR3053', mac: '' }]
  };
  fullCtrl.setActive(true);
  fullCtrl.update(topoBase, { '192.168.1.1': { cpu_pct: 12, temp_c: 45, mem_avail_mb: 300, uptime_s: 120 } });
  await new Promise((r) => setTimeout(r, 35));
  assert.ok(maxInflightAssets <= 3, 'Max concurrent asset fetches must be <= 3, got ' + maxInflightAssets);

  // Open Inspector -> assert gallery button exists -> exact 16 items -> page 2 -> search -> close
  fullCtrl.openInspector('192.168.1.10');
  const galBtnsFull = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-btn') && textOf(e).includes('Đổi hình'));
  assert.equal(galBtnsFull.length, 1, 'Expected exactly 1 Đổi hình button');
  galBtnsFull[0].attrs.click();
  const page1Items = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item'));
  assert.equal(page1Items.length, 16, 'Gallery page 1 must render exact 16 items');
  const p1First = page1Items[0].attrs.title;
  const nextBtn = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-btn') && textOf(e).includes('Sau ▶'))[0];
  assert.ok(nextBtn, 'Expected Sau ▶ pagination button');
  nextBtn.attrs.click();
  const page2Items = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item'));
  assert.equal(page2Items.length, 16, 'Gallery page 2 must render exact 16 items');
  assert.notEqual(page2Items[0].attrs.title, p1First, 'Page 2 must show different items than page 1');

  // Search filters cleanly & live polling updates Inspector telemetry without replacing searchInp
  const searchInp = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-search'))[0];
  assert.ok(searchInp, 'Expected gallery search input');
  searchInp.value = 'be96u';
  searchInp.dispatch('input');
  const filtered = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item'));
  assert.ok(filtered.length >= 1 && filtered.length < 16, 'Search be96u must narrow gallery');
  searchInp.focus();
  fullCtrl.update(topoBase, { '192.168.1.10': { cpu_pct: 77, temp_c: 68, mem_avail_mb: 256, uptime_s: 3600 } });
  const searchInpAfter = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-search'))[0];
  assert.equal(searchInpAfter, searchInp, 'Live polling must NOT replace search input node');
  assert.ok(textOf(fullCtrl.element).includes('77%') && textOf(fullCtrl.element).includes('68°C'), 'Inspector telemetry must update live');

  // IP->MAC reset: peer gains valid global unicast MAC, reset MUST still delete ip:192.168.1.10 (serialized against double click)
  const topoWithMac = {
    success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'Old Evict',
    peers: [{ ip: '192.168.1.10', parent_ip: '192.168.1.1', model: 'SDMC NR3053', mac: '00:11:22:33:44:55' }]
  };
  fullCtrl.update(topoWithMac, {});
  const resetBtn = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-btn') && textOf(e).includes('↺ Mặc định'))[0];
  assert.ok(resetBtn, 'Expected ↺ Mặc định button for IP-pinned node after MAC arrives');
  resetBtn.attrs.click();
  resetBtn.attrs.click(); // duplicate click while first RPC is inflight MUST be serialized
  assert.equal(overrideCalls.length, 1, 'Concurrent override writes must be serialized');
  assert.equal(overrideCalls[0].key, 'ip:192.168.1.10', 'Must reset matched ip: key instead of newly-seen mac: key');
  assert.equal(overrideCalls[0].tt, 'reset');
  resolveFirstOverride({ success: false, code: 'low_flash_space' });
  await new Promise((r) => setTimeout(r, 15));
  assert.ok(textOf(fullCtrl.element).includes('Flash'), 'low_flash_space error must be visibly shown');

  // Verify pinning a NEW catalog item after MAC arrived uses mac:00:11:22:33:44:55 (live node, NOT stale IP-only closure)
  const pinItem = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item'))[0];
  assert.ok(pinItem, 'Expected filtered gallery item to pin');
  pinItem.attrs.click();
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(overrideCalls.length, 2, 'Expected second override RPC after first settled');
  assert.equal(overrideCalls[1].key, 'mac:00:11:22:33:44:55', 'New pin after MAC arrival must use live mac: key');
  assert.equal(overrideCalls[1].tt, 'catalog');

  // Verify delayed queued thumbnail is NOT dropped when user searches rapidly while queue is still pending
  const rapidSearch = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-search'))[0];
  rapidSearch.value = '';
  rapidSearch.dispatch('input');
  const page1TitleQueued = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item'))[15].attrs.title;
  rapidSearch.value = page1TitleQueued.split(' ')[0].toLowerCase();
  rapidSearch.dispatch('input');
  await new Promise((r) => setTimeout(r, 60));
  const rapidThumbs = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-thumb'));
  assert.ok(rapidThumbs.length >= 1 && rapidThumbs.some((t) => String(t.src || '').startsWith('data:image/webp;base64,')), 'Queued thumbnail reused by rapid search must still load valid src');

  // Zoom-invariant scene-space Bezier endpoints (75%, 100%, 125%) + Auto Vừa Khung + Fullscreen ESC fallback
  assert.equal(fullCtrl.isAutoFit(), true, '3D Auto Vừa Khung must be enabled by default');
  const yAt = (z) => { fullCtrl.applyZoom(z); const g = fullCtrl.getEdgeGeoms()[0]; return [Math.round(g.y1), Math.round(g.y2)]; };
  const y100 = yAt(1.0), y75 = yAt(0.75), y125 = yAt(1.25);
  assert.equal(fullCtrl.isAutoFit(), false, 'Manual applyZoom must disable auto-fit mode');
  assert.deepEqual(y75, y100, 'Zoom 75% Bezier endpoints must match 100%');
  assert.deepEqual(y125, y100, 'Zoom 125% Bezier endpoints must match 100%');
  fullCtrl.fitZoom();
  assert.equal(fullCtrl.isAutoFit(), true, 'Calling fitZoom() must re-enable auto-fit mode');
  const scrollerNarrow = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-scroller'))[0];
  const origScW = scrollerNarrow.clientWidth;
  scrollerNarrow.clientWidth = 360;
  fullCtrl.fitZoom();
  assert.ok(fullCtrl.getZoomScale() < 0.75 && fullCtrl.getZoomScale() >= 0.35, 'Narrow 360px 3D viewport must auto-scale below 75%, got ' + fullCtrl.getZoomScale());
  scrollerNarrow.clientWidth = origScW;
  fullCtrl.fitZoom();
  fullCtrl.toggleFullscreen();
  assert.ok(fullCtrl.element.className.includes('is-fs-fallback'), 'Fullscreen fallback class must toggle on');
  for (const fn of (docListeners.keydown || [])) fn({ key: 'Escape' });
  assert.ok(!fullCtrl.element.className.includes('is-fs-fallback'), 'ESC must exit fullscreen fallback');

  // Disappearing peer closes Inspector automatically
  fullCtrl.update({ success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'Old Evict', peers: [] }, {});
  const insClosed = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-inspector'))[0];
  assert.equal(insClosed.style.display, 'none', 'Inspector must close when selected node disappears');

  // Confirm mid-session eviction (not_found) clears customMeta while transient busy keeps customMeta
  const evictNodeSt = { success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'Old Evict', peers: [{ ip: '192.168.1.15', parent_ip: '192.168.1.1', model: 'Keep Me' }] };
  fullCtrl.update(evictNodeSt, {});
  await new Promise((r) => setTimeout(r, 35));
  const evictImgs = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-img'));
  assert.ok(evictImgs.length >= 2);
  // Open gallery under AUTO tab (clear prior search filter): 'Old Evict' (not_found) MUST be removed; 'Keep Me' (busy) MUST remain
  fullCtrl.openInspector('192.168.1.1');
  findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-btn') && textOf(e).includes('Đổi hình'))[0].attrs.click();
  const autoSearch = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-search'))[0];
  autoSearch.value = '';
  autoSearch.dispatch('input');
  findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-btn') && textOf(e) === 'AUTO')[0].attrs.click();
  const autoGalTitles = findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item')).map((e) => e.attrs.title);
  assert.ok(!autoGalTitles.includes('Old Evict'), 'Confirmed not_found custom icon must be removed from customMeta');
  assert.ok(autoGalTitles.includes('Keep Me'), 'Transient busy custom icon must remain in customMeta');

  // Confirm close gallery leaves 0 gal items
  fullCtrl.openInspector('192.168.1.1');
  fullCtrl.closeInspector();
  assert.equal(findAll(fullCtrl.element, (e) => hasCls(e, 'dd-m3d-gal-item')).length, 0);

  // Zero-fabrication UI tests: missing IP, missing vitals, measured CPU 0%, fallback label, no SoC on non-exact match
  fullCtrl.update({ success: true, role: 'controller', local_ip: '', master_ip: '', board_model: 'Unknown Custom Box 999', peers: [] }, {});
  const noIpText = textOf(fullCtrl.element);
  assert.ok(!noIpText.includes('192.168.1.1'), 'Missing local_ip must not fabricate 192.168.1.1');
  assert.ok(!noIpText.includes('__local__'), 'Internal __local__ key must never leak to UI');
  fullCtrl.openInspector('__local__');
  const zfText = textOf(fullCtrl.element);
  assert.ok(zfText.includes('Hình dự phòng'), 'Fallback node must display Hình dự phòng');
  assert.ok(!zfText.includes('SDMC NR3053'), 'Fallback node must not claim fallback model name');
  assert.ok(!zfText.includes('SoC:'), 'Fallback node must not show SoC');
  assert.ok(zfText.includes('— · —'), 'Missing vitals must render — · —');
  assert.ok(!zfText.includes('OpenWrt'), 'Must not invent OpenWrt chipset');
  // Real measured cpu_pct === 0 must be displayed honestly as 0% (not replaced by —)
  fullCtrl.update({ success: true, role: 'controller', local_ip: '192.168.5.1', master_ip: '192.168.5.1', board_model: 'SDMC NR3053', peers: [] }, { '192.168.5.1': { cpu_pct: 0, temp_c: 0, mem_avail_mb: 0, offload: '' } });
  fullCtrl.openInspector('192.168.5.1');
  const zeroCpuText = textOf(fullCtrl.element);
  assert.ok(zeroCpuText.includes('0% · —'), 'Measured CPU 0% must display honestly as 0% · —');
  assert.ok(!zeroCpuText.includes('MB · CPU'), 'Empty offload must not fabricate CPU offload');
  // Exact match with verified SoC displays SoC; non-exact boundary/override/revision-qualified matches hide SoC
  fullCtrl.update({ success: true, role: 'controller', local_ip: '192.168.5.2', master_ip: '192.168.5.2', board_model: 'JDCloud RE-SS-01', peers: [] }, {});
  fullCtrl.openInspector('192.168.5.2');
  assert.ok(textOf(fullCtrl.element).includes('SoC: Qualcomm IPQ6000'), 'Exact model match should display verified SoC');
  fullCtrl.update({ success: true, role: 'controller', local_ip: '192.168.5.3', master_ip: '192.168.5.3', board_model: 'Custom JDCloud RE-SS-01 Mod', peers: [] }, {});
  fullCtrl.openInspector('192.168.5.3');
  assert.ok(!textOf(fullCtrl.element).includes('SoC:'), 'Non-exact boundary match must not display SoC');
  // Revision-qualified single-SoC string (e.g. EC220-G5 (v2)) and multi-rev (MR80X v2/v3) must hide SoC
  for (const revModel of ['TP-Link EC220-G5', 'Mercusys MR80X']) {
    const rm = matcher.resolveRouter({ model: revModel }, manifest, {});
    assert.equal(rm.socVerified, false, revModel + ' must not set socVerified=true without confirmed hardware revision');
    fullCtrl.update({ success: true, role: 'controller', local_ip: '192.168.5.4', master_ip: '192.168.5.4', board_model: revModel, peers: [] }, {});
    fullCtrl.openInspector('192.168.5.4');
    assert.ok(!textOf(fullCtrl.element).includes('SoC:'), revModel + ' must not render unverified SoC in Inspector');
  }
  // Exact-alias speed-tier, ambiguous short-label, and cross-model negative matrix
  for (const badAlias of ['AX4200', 'AX6600', 'AX1800 Pro', 'AX3600', 'AX9000', 'BE800', 'BE6500', 'EAP225', 'EAP610', 'BPI-R3-Mini', 'Brume', 'Beryl', 'EC220', 'MR70X', 'Puli']) {
    const br = matcher.resolveRouter({ model: badAlias }, manifest, {});
    assert.equal(br.socVerified, false, badAlias + ' must never set socVerified=true');
    if (badAlias === 'Brume' || badAlias === 'Beryl') assert.notEqual(br.id, 'glinet_mt3000', badAlias + ' must not match glinet_mt3000');
    if (badAlias === 'MR70X') assert.notEqual(br.id, 'mercusys_mr80x', 'MR70X must not match mercusys_mr80x');
    if (badAlias === 'Puli') assert.notEqual(br.id, 'glinet_x3000', 'Puli must not match glinet_x3000');
    if (badAlias === 'EAP225') assert.notEqual(br.id, 'tplink_eap225', 'Indoor EAP225 must not match Outdoor EAP225');
    if (badAlias === 'EAP610') assert.notEqual(br.id, 'tplink_eap610', 'Indoor EAP610 must not match Outdoor EAP610');
    if (badAlias === 'BPI-R3-Mini') assert.notEqual(br.id, 'bananapi_bpir3', 'BPI-R3-Mini must not match standard BPI-R3');
    fullCtrl.update({ success: true, role: 'controller', local_ip: '192.168.5.5', master_ip: '192.168.5.5', board_model: badAlias, peers: [] }, {});
    fullCtrl.openInspector('192.168.5.5');
    assert.ok(!textOf(fullCtrl.element).includes('SoC:'), badAlias + ' must never display SoC in Inspector');
  }
  // Positive single-SoC unambiguous exact matches
  for (const [goodModel, expId] of [['JDCloud RE-SS-01', 'jdcloud_arthur'], ['ASUS TUF-AX4200', 'asus_tuf_ax4200'], ['GL.iNet Beryl AX (GL-MT3000)', 'glinet_mt3000']]) {
    const gr = matcher.resolveRouter({ model: goodModel }, manifest, {});
    assert.equal(gr.id, expId, goodModel + ' must match ' + expId);
    assert.equal(gr.socVerified, true, goodModel + ' must set socVerified=true');
  }
  // OUI / name / manual_override must never set socVerified=true
  assert.equal(matcher.resolveRouter({ model: 'Unknown Box', name: 'JDCloud RE-SS-01' }, manifest, {}).socVerified, false);
  // Strict IPv4 validation
  assert.equal(matcher.isValidIpv4('192.168.1.10'), true);
  assert.equal(matcher.isValidIpv4('999.999.999.999'), false);
  assert.equal(matcher.isValidIpv4('192.168.001.01'), false);
  assert.equal(matcher.isValidIpv4('__local__'), false);
  assert.equal(m3dFull.getOverrideKeyForNode({ ip: '999.999.999.999' }), '');
  assert.equal(m3dFull.getOverrideKeyForNode({ ip: '192.168.001.01' }), '');
  assert.equal(m3dFull.getOverrideKeyForNode({ ip: '__local__' }), '');
  assert.equal(m3dFull.getOverrideKeyForNode({ ip: '192.168.1.10' }), 'ip:192.168.1.10');
  fullCtrl.destroy();

  // 4.4e r261 Default 3D + Body-Portal Fullscreen + 2D drift-free auto-fit + modal ESC priority + cleanup
  const tabBodyClasses = new Set();
  const tabDocListeners = Object.create(null);
  const tabWinListeners = Object.create(null);
  let tabInDom = true;
  let mockModalOpen = false;
  const tabBody = Object.assign(makeEl('body'), {
    contains(t) { return tabInDom && (t === tabPane || (t && t.parent === tabBody) || tabPane.contains(t)); },
    classList: {
      toggle: (c, on) => on ? tabBodyClasses.add(c) : tabBodyClasses.delete(c),
      contains: (c) => tabBodyClasses.has(c)
    }
  });
  const tabDoc = {
    hidden: false, head: makeEl('head'), body: tabBody,
    getElementById: (id) => (id === 'modal_overlay' && mockModalOpen) ? { style: { display: 'block' }, offsetHeight: 400, classList: { contains: () => true } } : null,
    createElement: makeEl,
    addEventListener: (ev, fn) => { (tabDocListeners[ev] = tabDocListeners[ev] || []).push(fn); },
    removeEventListener: (ev, fn) => { if (tabDocListeners[ev]) tabDocListeners[ev] = tabDocListeners[ev].filter((f) => f !== fn); },
  };
  const tabWin = {
    innerWidth: 420, innerHeight: 680,
    addEventListener: (ev, fn) => { (tabWinListeners[ev] = tabWinListeners[ev] || []).push(fn); },
    removeEventListener: (ev, fn) => { if (tabWinListeners[ev]) tabWinListeners[ev] = tabWinListeners[ev].filter((f) => f !== fn); },
  };
  let mockStatusPayload = { success: true, role: 'controller', local_ip: '', master_ip: '', board_model: 'JDCloud RE-SS-01', peers: [] };
  const tabIntervals = [];
  const clearedIntervals = [];
  const mockObservers = [];
  class MockMutationObserver {
    constructor(cb) { this.cb = cb; this.target = null; this.disconnected = false; mockObservers.push(this); }
    observe(target, opts) { this.target = target; this.opts = opts; }
    disconnect() { this.disconnected = true; }
  }
  const m3dActiveEvents = [];
  let m3dCreated = 0;
  let m3dUpdates = 0;
  let m3dDestroyed = false;
  let m3dLastFsUi = null;
  const tabMeshMod = loadLuciMod(path.join(resDir, 'tab_mesh.js'), {
    matcher,
    mesh3d: {
      createController: () => {
        m3dCreated++;
        return {
          setActive(on) { m3dActiveEvents.push(!!on); },
          update() { m3dUpdates++; },
          notifyResize() {},
          syncOuterFullscreenUi(on) { m3dLastFsUi = !!on; },
          destroy() { m3dDestroyed = true; }
        };
      }
    },
    rpc: {
      declare: (def) => (..._args) => {
        if (def.method === 'status') return Promise.resolve(mockStatusPayload);
        if (def.method === 'getVitals') return Promise.resolve({ nodes: [] });
        return Promise.resolve({ success: true });
      }
    },
    ui: { addNotification: () => {} },
    E: makeEl,
    document: tabDoc,
    window: tabWin,
    MutationObserver: MockMutationObserver,
    confirm: () => true,
    setInterval: (fn) => { tabIntervals.push(fn); return tabIntervals.length; },
    clearInterval: (id) => { clearedIntervals.push(id); },
    setTimeout: () => 0,
    requestAnimationFrame: (fn) => { fn(); return 0; },
    cancelAnimationFrame: () => {},
  });
  const tabPane = tabMeshMod.renderPane({});
  const mockParent = makeEl('div');
  tabPane.parentNode = mockParent;
  tabPane.style.display = 'block';
  await tabPane._onShow();
  await new Promise((r) => setTimeout(r, 15));
  // R261-01: Default view is 3D with exactly one active controller receiving first status
  assert.equal(m3dCreated, 1, 'Default view must create exactly 1 3D controller on first show');
  assert.equal(m3dActiveEvents[m3dActiveEvents.length - 1], true, 'Default 3D controller must be active on first show');
  assert.ok(m3dUpdates >= 1, 'Default 3D controller must receive first status payload');
  assert.equal(m3dLastFsUi, true, 'Hosted 3D controller must sync fullscreen UI state');
  // Portal check: while fullscreen & visible, meshShell moves directly into document.body (single instance!)
  const countShells = (root) => findAll(root, (e) => hasCls(e, 'dd-mesh-pane-shell')).length;
  const meshShell = findAll(tabBody, (e) => hasCls(e, 'dd-mesh-pane-shell'))[0];
  assert.ok(meshShell && hasCls(meshShell, 'is-fullscreen'), 'Entering Mesh tab must open fullscreen overlay');
  assert.equal(meshShell.parentNode, tabBody, 'Fullscreen meshShell must portal to document.body to escape Argon sidebar');
  assert.equal(countShells(tabPane), 0, 'Original tabPane must not hold duplicate meshShell while portaled');
  assert.ok(tabBodyClasses.has('dd-mesh-fs-lock'), 'Fullscreen Mesh must lock background scroll');
  const exitBtn = findAll(meshShell, (e) => hasCls(e, 'dd-mesh-btn-fs'))[0];
  assert.ok(exitBtn && textOf(exitBtn).includes('Thoát toàn màn hình'), 'Fullscreen Mesh must display Exit button');
  // R261-02: Switch explicitly to 2D and confirm status refresh stays on 2D
  findAll(meshShell, (e) => e.tag === 'button' && textOf(e).includes('🌿 2D'))[0].attrs.click();
  assert.equal(m3dActiveEvents[m3dActiveEvents.length - 1], false, 'Switching to 2D must deactivate 3D controller');
  const tree2dText = textOf(meshShell);
  assert.ok(tree2dText.includes('JDCloud RE-SS-01') && tree2dText.includes('—'), '2D missing IP must render —');
  assert.ok(!tree2dText.includes('192.168.1.1'), '2D missing local_ip must not fabricate 192.168.1.1');
  assert.ok(!tree2dText.includes('__local__') && !tree2dText.includes('__master__'), '2D internal keys must never leak');
  assert.equal(findAll(meshShell, (e) => e.tag === 'a' && String(e.attrs && e.attrs.href || '').startsWith('http://')).length, 0, 'Missing IP must produce no http:// link');
  assert.equal(findAll(meshShell, (e) => e.tag === 'button' && textOf(e).includes('Đèn')).length, 0, 'Missing IP must produce no node action button');
  // R261-03: Exit/Re-enter restores meshShell cleanly into tabPane and back to body (20x loop)
  exitBtn.attrs.click();
  assert.ok(!hasCls(meshShell, 'is-fullscreen'), 'Clicking Exit must leave fullscreen');
  assert.equal(meshShell.parentNode, tabPane, 'Exiting fullscreen must restore meshShell into tabPane');
  assert.ok(!tabBodyClasses.has('dd-mesh-fs-lock'), 'Exiting fullscreen must unlock body scroll');
  assert.ok(textOf(exitBtn).includes('Toàn màn hình'), 'Inline mode button must switch to enter fullscreen');
  for (let rep = 0; rep < 10; rep++) {
    exitBtn.attrs.click();
    assert.equal(meshShell.parentNode, tabBody);
    exitBtn.attrs.click();
    assert.equal(meshShell.parentNode, tabPane);
  }
  // R261-06: Open LuCI modal takes ESC priority over Mesh fullscreen
  exitBtn.attrs.click();
  assert.ok(hasCls(meshShell, 'is-fullscreen'), 'Clicking enter button must re-enter fullscreen');
  mockModalOpen = true;
  for (const fn of (tabDocListeners.keydown || [])) fn({ key: 'Escape' });
  assert.ok(hasCls(meshShell, 'is-fullscreen'), 'ESC must yield to open LuCI modal_overlay');
  mockModalOpen = false;
  for (const fn of (tabDocListeners.keydown || [])) fn({ key: 'Escape' });
  assert.ok(!hasCls(meshShell, 'is-fullscreen'), 'ESC must exit Mesh fullscreen when no modal is open');
  assert.equal(meshShell.parentNode, tabPane, 'ESC exit must restore meshShell into tabPane');
  assert.ok(!tabBodyClasses.has('dd-mesh-fs-lock'), 'ESC exit must unlock body scroll');
  // R261-04 & R261-07: 2D Auto Vừa Khung scaling test (wide tree inside narrow 420x680 viewport, scroll-invariant)
  const btn2dAuto = findAll(meshShell, (e) => hasCls(e, 'dd-mesh-2d-zbtn') && textOf(e).includes('Auto vừa khung'))[0];
  assert.ok(btn2dAuto && hasCls(btn2dAuto, 'is-active'), '2D Auto vừa khung button must be active by default');
  const treeStage2d = findAll(meshShell, (e) => hasCls(e, 'dd-tree-stage'))[0];
  const treeEl2d = findAll(meshShell, (e) => hasCls(e, 'dd-tree'))[0];
  treeStage2d.clientWidth = 420;
  treeEl2d.offsetWidth = 1200;
  treeEl2d.offsetHeight = 760;
  btn2dAuto.attrs.click();
  const tfMatch = String(treeEl2d.style.transform || '').match(/scale\(([\d.]+)\)/);
  assert.ok(tfMatch && Number(tfMatch[1]) < 0.5 && Number(tfMatch[1]) >= 0.35, 'Wide 2D tree in 420x680 viewport must auto-scale < 0.5, got ' + treeEl2d.style.transform);
  // Inline auto-fit ignores getBoundingClientRect().top (scrollY invariance)
  const inlineScaleA = treeEl2d.style.transform;
  treeStage2d.getBoundingClientRect = () => ({ top: 320 });
  btn2dAuto.attrs.click();
  assert.equal(treeEl2d.style.transform, inlineScaleA, 'Inline 2D fit must be invariant to scroll position');
  const btn2dMinus = findAll(meshShell, (e) => hasCls(e, 'dd-mesh-2d-zbtn') && textOf(e) === '−')[0];
  btn2dMinus.attrs.click();
  assert.ok(!hasCls(btn2dAuto, 'is-active'), 'Manual 2D zoom must disable auto-fit highlight');
  btn2dAuto.attrs.click();
  assert.ok(hasCls(btn2dAuto, 'is-active'), 'Clicking 2D Auto vừa khung must restore auto-fit');

  // R261-05: Immediate hide & unmount cleanup while portaled (no orphan shell, lock, listeners or observers)
  await tabPane._onShow();
  findAll(meshShell, (e) => e.tag === 'button' && textOf(e).includes('🧊 3D'))[0].attrs.click();
  assert.equal(meshShell.parentNode, tabBody, 'Re-opened fullscreen shell must portal to body');
  assert.ok(tabBodyClasses.has('dd-mesh-fs-lock'), 'Re-opening Mesh must lock scroll');
  const styleObs = mockObservers.find((o) => o.target === tabPane);
  const mountObs = mockObservers.find((o) => o.target === tabBody);
  assert.ok(styleObs && mountObs, 'Both style and body mount MutationObservers must be active');
  assert.ok(mountObs.opts && mountObs.opts.childList === true && mountObs.opts.subtree === true, 'Mount observer must observe document.body subtree for ancestor removal');
  tabPane.style.display = 'none';
  styleObs.cb();
  assert.equal(meshShell.parentNode, tabPane, 'Hiding Mesh tab must immediately return portaled shell to tabPane');
  assert.ok(!tabBodyClasses.has('dd-mesh-fs-lock'), 'Hiding Mesh tab must immediately unlock body scroll');
  assert.equal(m3dActiveEvents[m3dActiveEvents.length - 1], false, 'Hiding Mesh tab must immediately deactivate 3D controller');
  tabPane.style.display = 'block';
  styleObs.cb();
  assert.equal(meshShell.parentNode, tabBody, 'Showing fullscreen Mesh tab again must re-portal shell to body');
  assert.ok(tabBodyClasses.has('dd-mesh-fs-lock'), 'Showing fullscreen Mesh tab again must restore scroll lock');
  tabInDom = false;
  mountObs.cb([{ type: 'childList', removedNodes: [mockParent] }]);
  assert.equal(countShells(tabBody), 0, 'Unmounting Mesh tab while portaled must remove shell from document.body');
  assert.ok(!tabBodyClasses.has('dd-mesh-fs-lock'), 'Removing ancestor containing Mesh tab must immediately unlock body scroll');
  assert.equal(m3dDestroyed, true, 'Unmounting Mesh tab must immediately destroy 3D controller');
  assert.equal(clearedIntervals.length, 1, 'Unmounting Mesh tab must clear poll interval immediately');
  assert.equal((tabDocListeners.keydown || []).length, 0, 'Unmounting Mesh tab must remove keydown listener immediately');
  assert.equal((tabWinListeners.resize || []).length, 0, 'Unmounting Mesh tab must remove window resize listener immediately');
  assert.equal(styleObs.disconnected && mountObs.disconnected, true, 'Both observers must disconnect on cleanup');

  // R261-08..R261-13: 3-pass matcher ambiguity guards, compound brands, firmware cleaning, OEM aliases & brand conflict guard
  assert.equal(matcher.resolveRouter({ model: 'Cudy M3000 v2 with Motorcomm YT8821 (OpenWrt U-Boot layout)' }, manifest, {}).id, 'cudy_m3000');
  assert.equal(matcher.resolveRouter({ model: 'Cudy M3000 v2 with Motorcomm YT8821 (OpenWrt U-Boot layout)' }, manifest, {}).socVerified, false);
  assert.equal(matcher.resolveRouter({ model: 'Cudy P2 v2' }, manifest, {}).matchedBy, 'fallback', 'Ambiguous Cudy P2 v2 must not pick arbitrary revision');
  assert.equal(matcher.resolveRouter({ model: 'Cudy P2 v2' }, manifest, {}).socVerified, false);
  assert.equal(matcher.resolveRouter({ model: 'GL.iNet GL-MT3600BE' }, manifest, {}).id, 'gl_inet_gl_mt3600be_beryl_7');
  assert.equal(matcher.resolveRouter({ board_name: 'glinet,gl-mt3600be' }, manifest, {}).id, 'gl_inet_gl_mt3600be_beryl_7');
  assert.equal(matcher.resolveRouter({ board_name: 'tplink,xx230v' }, manifest, {}).id, 'tp_link_xx230v');
  assert.equal(matcher.resolveRouter({ model: 'JDCloud RE-SS-01' }, manifest, { jdcloud_re_ss_01: { model: 'Old Approx' } }).matchedBy, 'model_exact', 'Pass 1 exact match must beat approximate custom_cache');
  assert.equal(matcher.resolveRouter({ model: 'ASUS Unknown X99', name: 'Cudy WR3000' }, manifest, {}).matchedBy, 'fallback', 'Brand conflict guard must block cross-brand hostname fallback');
  assert.equal(matcher.resolveRouter({ board_name: 'cudy,m3000-v1', model: 'Cudy M3000 v2' }, manifest, {}).socVerified, false, 'Contradictory revision must suppress socVerified');

  // R261-09, R261-10, R261-11, R261-17, R261-18: Delayed board_name invalidation, grace abort, 2h neg TTL, stale discovery guard
  let r261Now = 5000000;
  let r261Disc = 0;
  let resolveLateDisc = null;
  const r261M3d = loadLuciMod(path.join(resDir, 'mesh_3d.js'), {
    matcher,
    cutout: Object.assign({}, cutout, {
      autoDiscoverAndSave: (o) => {
        r261Disc++;
        if (r261Disc === 1) return new Promise((res) => { resolveLateDisc = () => res({ ok: true, cutoutOk: true, savedOk: true, dataUrl: sampleDataUrl }); });
        return Promise.resolve({ ok: false, cutoutOk: false, savedOk: false, retryable: false, reason: 'no_candidates' });
      }
    }),
    E: makeEl, document: mkDoc,
    window: { devicePixelRatio: 1, innerHeight: 900, addEventListener: () => {}, removeEventListener: () => {}, matchMedia: () => ({ matches: false }) },
    fetch: (u) => String(u).includes('manifest.json') ? Promise.resolve({ ok: true, json: () => Promise.resolve(manifest) }) : Promise.resolve({ ok: true, json: () => Promise.resolve({ dataUrl: sampleDataUrl }) }),
    requestAnimationFrame: () => 0, cancelAnimationFrame: () => {},
  });
  const r261Ctrl = r261M3d.createController({
    container: makeEl('div'),
    nowFn: () => r261Now,
    telemetryGraceMs: 2500,
    rpc: { getIcons: () => Promise.resolve({ success: true, items: {}, neg: {}, overrides: {} }) }
  });
  const r261St = { success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'Custom Mystery Box', peers: [] };
  r261Ctrl.setActive(true);
  await new Promise((r) => setTimeout(r, 15));
  r261Ctrl.update(r261St, {});
  assert.equal(r261Disc, 0, 'Must defer online discovery during grace');
  // R261-09 & R261-11: Delayed board_name resolves node during grace -> 0 discovery calls & Inspector updates!
  r261Ctrl.openInspector('192.168.1.1');
  r261Ctrl.update(r261St, { '192.168.1.1': { board_name: 'glinet,gl-mt3600be', cpu_pct: 10 } });
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(r261Disc, 0, 'Delayed board_name resolving to catalog during grace must fire 0 online discovery calls');
  assert.ok(textOf(r261Ctrl.element).includes('GL-MT3600BE'), 'Delayed board_name must invalidate topology signature and update Inspector');
  // R261-10 & R261-18: Legacy peer triggers discovery after grace; becomes overridden while inflight -> stale image ignored
  const peerSt = { success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01', peers: [{ ip: '192.168.1.50', parent_ip: '192.168.1.1', model: 'BrandX Rare 900' }] };
  r261Ctrl.update(peerSt, {});
  r261Now += 3000;
  r261Ctrl.update(peerSt, {});
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(r261Disc, 1, 'Legacy peer without board fields must trigger discovery once after grace');
  // Remove peer before discovery resolves
  r261Ctrl.update({ success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01', peers: [] }, {});
  resolveLateDisc();
  await new Promise((r) => setTimeout(r, 15));
  // R261-17: Definitive miss enters 2h neg state and becomes eligible again after 7200s
  const peer2St = { success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01', peers: [{ ip: '192.168.1.51', parent_ip: '192.168.1.1', model: 'BrandY Rare 901' }] };
  r261Ctrl.update(peer2St, { '192.168.1.51': { cpu_pct: 5 } });
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(r261Disc, 2, 'Definitive miss attempt #1');
  r261Now += 3600 * 1000; // 1 hour later -> still suppressed
  r261Ctrl.update(peer2St, { '192.168.1.51': { cpu_pct: 6 } });
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(r261Disc, 2, 'Negative cache must still suppress at 1 hour');
  r261Now += 3700 * 1000; // >2 hours total -> eligible again
  r261Ctrl.update(peer2St, { '192.168.1.51': { cpu_pct: 7 } });
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(r261Disc, 3, 'Negative cache must expire after 2 hours inside active tab');
  r261Ctrl.destroy();

  // R261-15: Top-3 candidate cutout fallback (candidate #1 score>=95 & #2 fail cutout, #3 succeeds -> 1 positive save)
  const makeTestRgba = (w, h, kind) => {
    const d = new Uint8Array(w * h * 4);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        d[i] = 255; d[i + 1] = 255; d[i + 2] = 255; d[i + 3] = 255;
        if (kind === 'thin' && y >= 48 && y <= 50 && x >= 10 && x <= 90) {
          d[i] = 30; d[i + 1] = 30; d[i + 2] = 30; d[i + 3] = 255;
        } else if (kind === 'good' && x >= 20 && x <= 80 && y >= 25 && y <= 75) {
          d[i] = 40; d[i + 1] = 50; d[i + 2] = 60; d[i + 3] = 255;
        } else if (kind === 'high_score_thin') {
          // Make border alpha=0 for +20 score bonus so score >= 95 while cutout produces ultra-thin remnant!
          if (x === 0 || y === 0 || x === w - 1 || y === h - 1) { d[i + 3] = 0; }
          else if (x >= 30 && x <= 70 && y >= 49 && y <= 50) { d[i] = 20; d[i + 1] = 20; d[i + 2] = 20; d[i + 3] = 255; }
        }
      }
    }
    return d;
  };
  let top3Saves = 0;
  let top3NegSaves = 0;
  let lastSavedUrl = '';
  const urlKindMap = {
    'https://ts1.mm.bing.net/th?id=OIP.cand1': 'high_score_thin',
    'https://ts2.mm.bing.net/th?id=OIP.cand2': 'thin',
    'https://ts3.mm.bing.net/th?id=OIP.cand3': 'good'
  };
  const cutoutTop3 = loadLuciMod(path.join(resDir, 'mesh_cutout.js'), {
    fetch: (u) => Promise.resolve(new Response(new Blob([String(u)], { type: 'image/jpeg' }))),
    Blob, Response,
    URL: { createObjectURL: (b) => b._mock || 'blob:x', revokeObjectURL: () => {} },
    Image: class {
      constructor() { this.naturalWidth = 100; this.naturalHeight = 100; }
      set src(_x) {
        const key = this._nextKey || 'good';
        this._kind = key;
        this.onload();
      }
    },
    document: {
      createElement: () => {
        let curKind = 'good';
        return {
          width: 100, height: 100,
          toDataURL: () => sampleDataUrl,
          getContext: () => ({
            drawImage(img) { curKind = img._kind || 'good'; },
            getImageData: (_x, _y, w, h) => ({ data: makeTestRgba(w, h, curKind) }),
            putImageData() {},
          })
        };
      }
    }
  });
  // Direct geometry assertions
  assert.equal(cutoutTop3.floodCutoutAndTrim({ naturalWidth: 100, naturalHeight: 100, _kind: 'thin' }, 185).ok, false, 'Ultra-thin remnant must fail cutout geometry');
  assert.equal(cutoutTop3.floodCutoutAndTrim({ naturalWidth: 100, naturalHeight: 100, _kind: 'good' }, 185).ok, true, 'Clean router silhouette must pass cutout geometry');
  // End-to-end autoDiscoverAndSave: cand1 (score >= 95) & cand2 fail cutout, cand3 succeeds -> 1 positive save
  const origBlob = Blob;
  let fetchSeq = 0;
  const cutoutTop3E2e = loadLuciMod(path.join(resDir, 'mesh_cutout.js'), {
    fetch: (u) => Promise.resolve(new Response(new origBlob([String(u)], { type: 'image/jpeg' }))),
    Blob: origBlob, Response,
    URL: { createObjectURL: () => 'blob:cand_' + (fetchSeq++), revokeObjectURL: () => {} },
    Image: class {
      constructor() { this.naturalWidth = 100; this.naturalHeight = 100; }
      set src(u) {
        this._kind = u.endsWith('_0') ? 'high_score_thin' : (u.endsWith('_1') ? 'thin' : 'good');
        this.onload();
      }
    },
    document: {
      createElement: () => {
        let curKind = 'good';
        return {
          width: 100, height: 100,
          toDataURL: () => sampleDataUrl,
          getContext: () => ({
            drawImage(img) { curKind = img._kind || 'good'; },
            getImageData: (_x, _y, w, h) => ({ data: makeTestRgba(w, h, curKind) }),
            putImageData() {},
          })
        };
      }
    }
  });
  const top3Res = await cutoutTop3E2e.autoDiscoverAndSave({
    slug: 'top3_fallback_test',
    model: 'ASUS RT-TOP3TEST',
    minScore: 60,
    rpc: {
      discoverIcon: () => Promise.resolve({ success: true, candidates: Object.keys(urlKindMap).map((u) => ({ url: u, title: 'ASUS RT-TOP3TEST' })) }),
      saveIcon: (_s, _m, dataUrl, neg) => {
        if (neg) top3NegSaves++;
        else { top3Saves++; lastSavedUrl = dataUrl; }
        return Promise.resolve({ success: true });
      }
    }
  });
  assert.equal(top3Res.ok, true, 'Top-3 cutout fallback must succeed when candidate #3 is valid: ' + JSON.stringify(top3Res));
  assert.equal(top3Saves, 1, 'Top-3 cutout fallback must persist exactly 1 positive save');
  assert.equal(top3NegSaves, 0, 'Top-3 cutout fallback must not persist negative cache on success');
  assert.ok(lastSavedUrl.startsWith('data:image/webp;base64,'));

  // R261-21: Exact remote master telemetry beats matching custom_cache
  const rmExact = matcher.resolveRouter(
    { model: 'JDCloud RE-SS-01', isRemoteMaster: true },
    manifest,
    { jdcloud_re_ss_01: { model: 'Old Approx Remote' } }
  );
  assert.equal(rmExact.id, 'jdcloud_arthur', 'Exact remote master model must beat approximate custom_cache');
  assert.equal(rmExact.matchedBy, 'model_exact');

  // R261-22: Exact model evaluated BEFORE weak board boundary match (and contradictory brands suppress socVerified)
  const exactOverWeak = matcher.resolveRouter(
    { board_name: 'jdcloud,re-cs-02-mod', model: 'JDCloud RE-SS-01' },
    manifest,
    {}
  );
  assert.equal(exactOverWeak.id, 'jdcloud_arthur', 'Exact model must take precedence over weak same-brand board boundary match');
  assert.equal(exactOverWeak.matchedBy, 'model_exact');
  const brandConflict = matcher.resolveRouter(
    { board_name: 'custom,sdmc_nr3053_mod', model: 'JDCloud RE-SS-01' },
    manifest,
    {}
  );
  assert.equal(brandConflict.socVerified, false, 'Contradictory board/model brands must suppress socVerified');

  // R261-24: Same IP reused by replacement MAC must NOT inherit old router's board_name/board_model
  const ipReuseTopo = r261M3d.normalizeTopology(
    {
      success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01',
      peers: [{ ip: '192.168.1.55', parent_ip: '192.168.1.1', model: 'Router Phụ', mac: '00:22:33:44:55:BB' }]
    },
    { '192.168.1.55': { _mac: '00:11:22:33:44:AA', board_name: 'glinet,gl-mt3600be', board_model: 'GL.iNet GL-MT3600BE', cpu_pct: 99 } }
  );
  const reusedPeer = ipReuseTopo.nodes.find((n) => n.ip === '192.168.1.55');
  assert.equal(reusedPeer.boardName, '', 'Replacement MAC at same IP must reject stale board_name');
  assert.equal(reusedPeer.hasVitals, false, 'Replacement MAC at same IP must not count stale vitals as fresh confirmation');
  assert.notEqual(reusedPeer.model, 'GL.iNet GL-MT3600BE', 'Replacement MAC at same IP must not inherit stale board_model');

  // R261-25 (both orders, incl. cold-start empty snapMac): older vitals RPC cannot overwrite or leak across MAC replacement
  let r25VitalsResolvers = [];
  let r25StatusObj = {
    success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01',
    peers: [{ ip: '192.168.1.60', parent_ip: '192.168.1.1', model: 'ASUS TUF-AX4200', mac: '00:AA:BB:CC:DD:01' }]
  };
  let r25LastVitalsSeen = null;
  let r25Now = 100000;
  const r25OrigNow = Date.now;
  Date.now = () => r25Now;
  const r25TabMod = loadLuciMod(path.join(resDir, 'tab_mesh.js'), {
    matcher,
    mesh3d: {
      createController: () => ({
        setActive() {},
        update(_s, vit) { r25LastVitalsSeen = vit; },
        notifyResize() {}, syncOuterFullscreenUi() {}, destroy() {}
      })
    },
    rpc: {
      declare: (def) => () => {
        if (def.method === 'status') return Promise.resolve(r25StatusObj);
        if (def.method === 'getVitals') return new Promise((res) => r25VitalsResolvers.push(res));
        return Promise.resolve({ success: true });
      }
    },
    ui: { addNotification: () => {} },
    E: makeEl, document: tabDoc, window: tabWin,
    MutationObserver: MockMutationObserver, confirm: () => true,
    setInterval: () => 1, clearInterval: () => {}, setTimeout: () => 0,
    requestAnimationFrame: (fn) => { fn(); return 0; }, cancelAnimationFrame: () => {},
  });
  tabInDom = true;
  const r25Pane = r25TabMod.renderPane({});
  r25Pane.style.display = 'block';
  await r25Pane._onShow(); // cold-start: vitals #0 starts with EMPTY snapMac before status #1 settles MAC :01
  r25Now += 3000;
  r25StatusObj = {
    success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01',
    peers: [{ ip: '192.168.1.60', parent_ip: '192.168.1.1', model: 'ASUS TUF-AX4200', mac: '00:AA:BB:CC:DD:02' }]
  };
  await r25Pane._onShow(); // status #2 replaces MAC :01 -> :02, bumps ipReplaceEpoch['192.168.1.60']
  assert.ok(r25VitalsResolvers.length >= 2, 'Expected >=2 vitals requests after MAC replacement');
  // Order A: stale cold-start #0 arrives FIRST (before newest) -> MUST be rejected!
  r25VitalsResolvers[0]({ nodes: [{ ip: '192.168.1.60', cpu_pct: 91, board_name: 'old-router' }] });
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(r25LastVitalsSeen && r25LastVitalsSeen['192.168.1.60'], undefined, 'Cold-start stale vitals arriving before newest must be rejected after MAC replacement');
  // Order B: newest arrives, then any remaining earlier responses arrive -> MUST NOT overwrite newest!
  const r25NewestIdx = r25VitalsResolvers.length - 1;
  r25VitalsResolvers[r25NewestIdx]({ nodes: [{ ip: '192.168.1.60', cpu_pct: 22, board_model: 'New Router' }] });
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(r25LastVitalsSeen['192.168.1.60'].cpu_pct, 22, 'Newest vitals response must apply');
  for (let oi = 1; oi < r25NewestIdx; oi++) {
    r25VitalsResolvers[oi]({ nodes: [{ ip: '192.168.1.60', cpu_pct: 88, board_model: 'Old Router' }] });
  }
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(r25LastVitalsSeen['192.168.1.60'].cpu_pct, 22, 'Older delayed vitals responses must NOT overwrite newer telemetry');
  Date.now = r25OrigNow;

  // R261-26: Real modal -> real 3D Inspector -> Mesh fullscreen ESC closes strictly ONE layer per press
  const escListeners = [];
  let r26ModalOpen = false;
  const r26BodyClasses = new Set();
  const r26Body = Object.assign(makeEl('body'), {
    contains(t) { return t === r26Pane || (t && t.parent === r26Body) || r26Pane.contains(t); },
    classList: {
      toggle: (c, on) => on ? r26BodyClasses.add(c) : r26BodyClasses.delete(c),
      contains: (c) => r26BodyClasses.has(c)
    }
  });
  const r26Doc = {
    hidden: false, head: makeEl('head'), body: r26Body,
    getElementById: (id) => (id === 'modal_overlay' && r26ModalOpen) ? { style: { display: 'block' }, offsetHeight: 400, classList: { contains: () => true } } : null,
    createElement: makeEl,
    addEventListener: (ev, fn) => { if (ev === 'keydown') escListeners.push(fn); },
    removeEventListener: (ev, fn) => { if (ev === 'keydown') { const idx = escListeners.indexOf(fn); if (idx >= 0) escListeners.splice(idx, 1); } },
  };
  const r26RealM3d = loadLuciMod(path.join(resDir, 'mesh_3d.js'), {
    matcher, cutout, E: makeEl, document: r26Doc,
    window: { devicePixelRatio: 1, innerHeight: 900, addEventListener: () => {}, removeEventListener: () => {}, matchMedia: () => ({ matches: false }) },
    fetch: () => Promise.resolve({ ok: true, json: () => Promise.resolve(manifest) }),
    requestAnimationFrame: () => 0, cancelAnimationFrame: () => {},
  });
  let r26RealCtrl = null;
  const r26TabMod = loadLuciMod(path.join(resDir, 'tab_mesh.js'), {
    matcher,
    mesh3d: { createController: (o) => { r26RealCtrl = r26RealM3d.createController(o); return r26RealCtrl; } },
    rpc: {
      declare: (def) => () => {
        if (def.method === 'status') return Promise.resolve({ success: true, role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-SS-01', peers: [] });
        if (def.method === 'getVitals') return Promise.resolve({ nodes: [] });
        return Promise.resolve({ success: true, items: {}, neg: {}, overrides: {} });
      }
    },
    ui: { addNotification: () => {} },
    E: makeEl, document: r26Doc, window: tabWin,
    MutationObserver: MockMutationObserver, confirm: () => true,
    setInterval: () => 1, clearInterval: () => {}, setTimeout: () => 0,
    requestAnimationFrame: (fn) => { fn(); return 0; }, cancelAnimationFrame: () => {},
  });
  const r26Pane = r26TabMod.renderPane({});
  r26Pane.style.display = 'block';
  await r26Pane._onShow();
  await new Promise((r) => setTimeout(r, 15));
  const r26Shell = findAll(r26Body, (e) => hasCls(e, 'dd-mesh-pane-shell'))[0];
  r26RealCtrl.openInspector('192.168.1.1');
  const r26Ins = findAll(r26Shell, (e) => hasCls(e, 'dd-m3d-inspector'))[0];
  assert.equal(r26Ins.style.display, 'block', 'Inspector must be open');
  assert.ok(hasCls(r26Shell, 'is-fullscreen'), 'Mesh fullscreen must be active');
  // Press 1: with LuCI modal open -> BOTH inspector and fullscreen stay open!
  r26ModalOpen = true;
  for (const fn of escListeners.slice()) fn({ key: 'Escape' });
  assert.equal(r26Ins.style.display, 'block', 'ESC with LuCI modal open must NOT close 3D Inspector');
  assert.ok(hasCls(r26Shell, 'is-fullscreen'), 'ESC with LuCI modal open must NOT close Mesh fullscreen');
  // Press 2: modal closed -> ONLY inspector closes, fullscreen remains open!
  r26ModalOpen = false;
  for (const fn of escListeners.slice()) fn({ key: 'Escape' });
  assert.equal(r26Ins.style.display, 'none', 'ESC #2 must close 3D Inspector');
  assert.ok(hasCls(r26Shell, 'is-fullscreen'), 'ESC #2 must keep Mesh fullscreen open');
  // Press 3: inspector closed -> Mesh fullscreen exits!
  for (const fn of escListeners.slice()) fn({ key: 'Escape' });
  assert.ok(!hasCls(r26Shell, 'is-fullscreen'), 'ESC #3 must exit Mesh fullscreen');
  r26RealCtrl.destroy();

  // R261-27: Negative-save busy, write failure & rejected RPC must NOT mark client negative cache and must stay retryable
  for (const [tag, saveImpl, expCode] of [
    ['busy', () => Promise.resolve({ success: false, code: 'busy' }), 'busy'],
    ['write_fail', () => Promise.resolve({ success: false, code: 'neg_write_failed' }), 'neg_write_failed'],
    ['rpc_reject', () => Promise.reject(new Error('rpc_down')), 'neg_save_rpc_error']
  ]) {
    const slug27 = 'neg_fail_' + tag;
    const c27 = loadLuciMod(path.join(resDir, 'mesh_cutout.js'), {
      fetch: () => Promise.resolve(new Response(new origBlob(['x'], { type: 'image/jpeg' }))),
      Blob: origBlob, Response,
      URL: { createObjectURL: () => 'blob:n27', revokeObjectURL: () => {} },
      Image: class { set src(_x) { this.naturalWidth = 100; this.naturalHeight = 100; this.onload(); } },
      document: { createElement: () => ({ width: 100, height: 100, getContext: () => ({ drawImage() {}, getImageData: (_x, _y, w, h) => ({ data: new Uint8Array(w * h * 4).fill(255) }) }) }) },
    });
    const r27 = await c27.autoDiscoverAndSave({
      slug: slug27,
      model: 'ASUS RT-NEG27',
      rpc: {
        discoverIcon: () => Promise.resolve({ success: true, candidates: [{ url: 'https://ts1.mm.bing.net/th?id=OIP.low27' }] }),
        saveIcon: saveImpl
      }
    });
    assert.equal(r27.retryable, true, 'R261-27 ' + tag + ' must remain retryable');
    assert.equal(r27.reason, expCode, 'R261-27 ' + tag + ' must propagate ' + expCode);
    assert.equal(c27.isNegativeCached(slug27, {}), false, 'R261-27 ' + tag + ' must NOT mark client negative cache');
  }

  // R261-28: Standalone mode parity under default 3D view
  const saTopo = mesh3d.normalizeTopology({
    success: true,
    cfg_enabled: false,
    cfg_mode: 'standalone',
    enabled: false,
    role: 'off',
    local_ip: '192.168.1.1',
    board_name: 'jdcloud,re-cs-02',
    board_model: 'JDCloud RE-CS-02',
    peers: [{ ip: '192.168.1.10', model: 'SDMC NR3053' }]
  }, {});
  assert.equal(saTopo.nodes.length, 1, 'R261-28 standalone must render only self node');
  assert.equal(saTopo.edges.length, 0, 'R261-28 standalone must have zero edges');
  assert.equal(saTopo.nodes[0].roleText, 'ROUTER ĐỘC LẬP (KHÔNG MESH)');
  assert.equal(saTopo.nodes[0].isPrimary, false);
  assert.equal(saTopo.nodes[0].isStandalone, true);
  assert.equal(saTopo.nodes[0].isSearching, false);
})().catch((e) => { console.error(e); process.exit(1); });

// 4.5 Check ACL parity & LF across new files
const rpcdSrc = fs.readFileSync(path.join(root, 'luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh'), 'utf8');
assert.equal(rpcdSrc.includes('\r'), false);
assert.ok(rpcdSrc.includes('getRouterIcons') && rpcdSrc.includes('discoverRouterIcon') && rpcdSrc.includes('saveRouterIcon') && rpcdSrc.includes('deleteRouterIcon') && rpcdSrc.includes('setRouterIconOverride'));
const aclDoc = JSON.parse(fs.readFileSync(path.join(root, 'luci-app-doanduy-modem/root/usr/share/rpcd/acl.d/luci-app-doanduy-modem.json'), 'utf8'));
assert.ok(aclDoc['luci-app-doanduy-modem'].write.ubus['doanduy.mesh'].includes('setRouterIconOverride'), 'write.ubus must include setRouterIconOverride');
assert.ok(!((aclDoc['luci-app-doanduy-modem'].read.ubus || {})['doanduy.mesh'] || []).includes('setRouterIconOverride'), 'read.ubus must NOT include setRouterIconOverride');
const luaSrc = fs.readFileSync(path.join(root, 'luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua'), 'utf8');
assert.equal(luaSrc.includes('\r'), false);
console.log('Mesh 3D asset/matcher/cutout/topology checks passed: ' + manifest.devices.length + ' assets (' + Math.round(rawWebpBytes / 1024) + ' KiB WebP, ' + Math.round(totalBytes / 1024) + ' KiB ASCII JSON, ' + Math.round(manifestRaw.length / 1024) + ' KiB manifest)');
NODEEOF_M3D
fi

if command -v luac5.1 >/dev/null 2>&1; then
  luac5.1 -p luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua
fi

LUA_BIN=""
command -v lua5.1 >/dev/null 2>&1 && LUA_BIN="lua5.1"
[ -z "$LUA_BIN" ] && command -v lua >/dev/null 2>&1 && LUA_BIN="lua"
if [ -n "$LUA_BIN" ]; then
  (
  _ic_t=$(mktemp -d)
  trap 'rm -rf "$_ic_t"' EXIT
  mkdir -p "$_ic_t/cache" "$_ic_t/lock"
  _sample_b64=$(node -e 'const fs=require("fs");const d=JSON.parse(fs.readFileSync("luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/jdcloud_athena.json","utf8"));console.log(d.dataUrl);')
  cat > "$_ic_t/run_lua_test.lua" << 'LUAHARN'
-- Ensure cjson.safe + nixio are available (real OpenWrt modules if installed, else deterministic CI shim)
local ok_cj = pcall(require, "cjson.safe")
if not ok_cj then
  local function jesc(s)
    return (tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t'))
  end
  local function encode(v)
    local t = type(v)
    if v == nil then return "null" end
    if t == "boolean" then return v and "true" or "false" end
    if t == "number" then return tostring(v) end
    if t == "string" then return '"' .. jesc(v) .. '"' end
    if t == "table" then
      local is_arr = (#v > 0)
      local out = {}
      if is_arr then
        for i = 1, #v do out[i] = encode(v[i]) end
        return "[" .. table.concat(out, ",") .. "]"
      else
        for k, val in pairs(v) do out[#out + 1] = '"' .. jesc(k) .. '":' .. encode(val) end
        return "{" .. table.concat(out, ",") .. "}"
      end
    end
    return "null"
  end
  local function decode(str)
    if type(str) ~= "string" then return nil end
    local i, n = 1, #str
    local function ws() while i <= n and str:sub(i,i):match("%s") do i = i + 1 end end
    local parse
    local function pstr()
      i = i + 1
      local out = {}
      while i <= n do
        local c = str:sub(i,i)
        if c == '"' then i = i + 1; return table.concat(out) end
        if c == '\\' then
          local e = str:sub(i+1,i+1)
          if e == 'n' then out[#out+1]='\n' elseif e == 'r' then out[#out+1]='\r'
          elseif e == 't' then out[#out+1]='\t' else out[#out+1]=e end
          i = i + 2
        else out[#out+1]=c; i = i + 1 end
      end
      return nil
    end
    parse = function()
      ws(); local c = str:sub(i,i)
      if c == '"' then return pstr() end
      if c == '{' then
        i = i + 1; local o = {}; ws()
        if str:sub(i,i) == '}' then i = i + 1; return o end
        while i <= n do
          ws(); local k = pstr(); ws(); if str:sub(i,i) ~= ':' then return nil end; i = i + 1
          local v = parse(); if k == nil then return nil end; o[k] = v; ws()
          local sep = str:sub(i,i); if sep == '}' then i = i + 1; return o end
          if sep ~= ',' then return nil end; i = i + 1
        end
        return nil
      end
      if c == '[' then
        i = i + 1; local a = {}; ws()
        if str:sub(i,i) == ']' then i = i + 1; return a end
        while i <= n do
          a[#a+1] = parse(); ws()
          local sep = str:sub(i,i); if sep == ']' then i = i + 1; return a end
          if sep ~= ',' then return nil end; i = i + 1
        end
        return nil
      end
      if str:sub(i,i+3) == "true" then i = i + 4; return true end
      if str:sub(i,i+4) == "false" then i = i + 5; return false end
      if str:sub(i,i+3) == "null" then i = i + 4; return nil end
      local num = str:match("^%-?%d+%.?%d*", i)
      if num then i = i + #num; return tonumber(num) end
      return nil
    end
    return parse()
  end
  package.preload["cjson.safe"] = function() return { encode = encode, decode = decode } end
end
local ok_nx = pcall(require, "nixio")
if not ok_nx then
  local function sh_q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
  local function lstat(p)
    local h = io.popen("stat -c '%F %s' " .. sh_q(p) .. " 2>/dev/null", "r")
    local line = h and h:read("*l") or nil; if h then h:close() end
    if not line then return nil end
    local sz = tonumber(line:match("(%d+)$")) or 0
    if line:find("symbolic link", 1, true) then return { type = "lnk", size = sz } end
    if line:find("directory", 1, true) then return { type = "dir", size = sz } end
    if line:find("regular", 1, true) then return { type = "reg", size = sz } end
    return { type = "other", size = sz }
  end
  local function stat_f(p)
    local h = io.popen("stat -L -c '%F %s' " .. sh_q(p) .. " 2>/dev/null", "r")
    local line = h and h:read("*l") or nil; if h then h:close() end
    if not line then return nil end
    local sz = tonumber(line:match("(%d+)$")) or 0
    if line:find("directory", 1, true) then return { type = "dir", size = sz } end
    if line:find("regular", 1, true) then return { type = "reg", size = sz } end
    return { type = "other", size = sz }
  end
  local nx = {
    getpid = function() return 12345 end,
    open_flags = function() return "w+" end,
    open = function(p, fl, _m)
      if os.getenv("MOCK_LOCK_FAIL") == "1" and p:find("doanduy_mesh_icon.lock", 1, true) then return nil end
      local mode = (fl == "w+") and "wb" or "wb"
      local f = io.open(p, mode)
      if not f then return nil end
      return {
        lock = function()
          if os.getenv("MOCK_DISC_BUSY") == "1" and p:find("doanduy_mesh_discover.lock", 1, true) then return false end
          return os.getenv("MOCK_LOCK_BUSY") ~= "1"
        end,
        write = function(_, s) local ok = f:write(s); return ok and #s or nil end,
        close = function() return f:close() end
      }
    end,
    fs = {
      lstat = lstat,
      stat = stat_f,
      mkdir = function(p) return os.execute("mkdir -p " .. sh_q(p)) == 0 or os.execute("mkdir -p " .. sh_q(p)) == true end,
      chmod = function(p, m) return os.execute("chmod " .. sh_q(m) .. " " .. sh_q(p)) == 0 or os.execute("chmod " .. sh_q(m) .. " " .. sh_q(p)) == true end,
      dir = function(p)
        local h = io.popen("ls -A1 " .. sh_q(p) .. " 2>/dev/null", "r")
        local items = {}
        if h then for fn in h:lines() do items[#items+1] = fn end; h:close() end
        local idx = 0
        return function() idx = idx + 1; return items[idx] end
      end
    }
  }
  package.preload["nixio"] = function() return nx end
end
local script = table.remove(arg, 1)
dofile(script)
LUAHARN
  _ic_env="DOANDUY_CUSTOM_ICON_DIR=$_ic_t/cache DOANDUY_ICON_NEG_FILE=$_ic_t/neg.json DOANDUY_ICON_OVERRIDES_FILE=$_ic_t/overrides.json DOANDUY_ICON_MANIFEST_FILE=luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json DOANDUY_ICON_LOCK_DIR=$_ic_t/lock DOANDUY_ICON_FREE_KB=4096"
  # Valid WebP save + get + delete
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon" <<EOF | grep -q '"success":true'
{"slug":"test_router_1","model":"Test Router 1","dataUrl":"$_sample_b64"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua getRouterIcons" <<'EOF' | grep -q '"test_router_1"'
{"slug":""}
EOF
  # Reject SVG XSS, malformed Base64 padding, and PNG without IDAT
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon" <<'EOF' | grep -q '"success":false'
{"slug":"evil_svg","model":"Evil","dataUrl":"data:image/svg+xml;base64,PHN2Zz48c2NyaXB0PmFsZXJ0KDEpPC9zY3JpcHQ+PC9zdmc+"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon" <<'EOF' | grep -q 'invalid_image_bytes'
{"slug":"bad_b64","model":"Bad","dataUrl":"data:image/png;base64,AA=A"}
EOF
  # Reject low flash space without deleting existing cache
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=512 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon <<EOF | grep -q 'low_flash_space'
{"slug":"low_flash_test","model":"Low Flash","dataUrl":"$_sample_b64"}
EOF
  [ -f "$_ic_t/cache/test_router_1.json" ]
  # Reject symlink target
  ln -s /etc/passwd "$_ic_t/cache/sym_test.json"
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon" <<EOF | grep -q 'target_symlink'
{"slug":"sym_test","model":"Sym","dataUrl":"$_sample_b64"}
EOF
  # Delete cleans up
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua deleteRouterIcon" <<'EOF' | grep -q '"success":true'
{"slug":"test_router_1"}
EOF
  [ ! -e "$_ic_t/cache/test_router_1.json" ]
  # Fail closed when locking is unavailable or busy
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 MOCK_LOCK_FAIL=1 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon <<EOF | grep -q 'lock_unavailable'
{"slug":"lock_fail_test","model":"Lock Fail","dataUrl":"$_sample_b64"}
EOF
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 MOCK_LOCK_BUSY=1 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua discoverRouterIcon <<'EOF' | grep -q '"code":"busy"'
{"model":"Busy Test X100"}
EOF
  # Negative cache
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon" <<'EOF' | grep -q '"negative_cached":true'
{"slug":"miss_model_99","model":"Miss Model 99","negative":true}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua discoverRouterIcon" <<'EOF' | grep -q '"cached_miss":true'
{"model":"Miss Model 99"}
EOF
  # Override persistence, validation, unchanged skip, symlink reject & reset (r254)
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q '"success":true'
{"key":"mac:00:11:22:33:44:55","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q '"unchanged":true'
{"key":"mac:00:11:22:33:44:55","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua getRouterIcons" <<'EOF' | grep -q 'mac:00:11:22:33:44:55'
{"slug":""}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q '"success":true'
{"key":"ip:192.168.1.10","target_type":"catalog","target_id":"asus_tuf_ax6000"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'bad_override_key'
{"key":"ip:999.1.1.1","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'bad_override_key'
{"key":"ip:192.168.01.1","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'unknown_catalog_id'
{"key":"ip:192.168.1.10","target_type":"catalog","target_id":"does_not_exist_999"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'missing_custom_icon'
{"key":"ip:192.168.1.10","target_type":"custom","target_id":"missing_slug"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q '"success":true'
{"key":"mac:00:11:22:33:44:55","target_type":"reset","target_id":""}
EOF
  rm -f "$_ic_t/overrides.json"
  ln -s /etc/passwd "$_ic_t/overrides.json"
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'target_symlink'
{"key":"ip:192.168.1.10","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  rm -f "$_ic_t/overrides.json"
  # Reject multicast & locally-administered/randomized MACs (parity with JS isValidGlobalUnicastMac)
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'bad_override_key'
{"key":"mac:01:11:22:33:44:55","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q 'bad_override_key'
{"key":"mac:02:11:22:33:44:55","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  # Discovery lock independence: discover busy MUST NOT block override/save (pass env directly — POSIX dash does not reliably export VAR=1 before eval)
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 MOCK_DISC_BUSY=1 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua discoverRouterIcon <<'EOF' | grep -q '"code":"busy"'
{"model":"Disc Busy X200"}
EOF
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 MOCK_DISC_BUSY=1 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride <<'EOF' | grep -q '"success":true'
{"key":"ip:192.168.1.20","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  # Low flash guard on setRouterIconOverride must preserve existing overrides.json
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=512 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride <<'EOF' | grep -q 'low_flash_space'
{"key":"ip:192.168.1.21","target_type":"catalog","target_id":"asus_tuf_ax6000"}
EOF
  grep -q 'ip:192.168.1.20' "$_ic_t/overrides.json"
  # 32/33 override quota eviction (oldest updated_at evicted cleanly)
  node -e 'const fs=require("fs");const o={};for(let i=1;i<=32;i++){o["ip:192.168.2."+i]={type:"catalog",id:"jdcloud_athena",updated_at:i===1?100:200};}fs.writeFileSync(process.argv[1],JSON.stringify(o));' "$_ic_t/overrides.json"
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q '"success":true'
{"key":"ip:192.168.2.33","target_type":"catalog","target_id":"asus_tuf_ax6000"}
EOF
  node -e 'const fs=require("fs");const o=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));const ks=Object.keys(o);if(ks.length!==32||o["ip:192.168.2.1"]||!o["ip:192.168.2.33"]){console.error("Bad 32/33 eviction",ks.length);process.exit(1);}' "$_ic_t/overrides.json"
  # Corrupt overrides.json recovery
  printf '{broken' > "$_ic_t/overrides.json"
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua getRouterIcons" <<'EOF' | grep -q '"success":true'
{"slug":""}
EOF
  eval "$_ic_env $LUA_BIN $_ic_t/run_lua_test.lua luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua setRouterIconOverride" <<'EOF' | grep -q '"success":true'
{"key":"ip:192.168.1.30","target_type":"catalog","target_id":"jdcloud_athena"}
EOF
  # Missing cache dir + specific slug returns not_found (enables mid-session eviction fallback)
  rm -rf "$_ic_t/empty_cache"
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/empty_cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua getRouterIcons <<'EOF' | grep -q '"code":"not_found"'
{"slug":"missing_slug_test"}
EOF
  # R261-17: 2-hour negative TTL expiry via DOANDUY_ICON_NOW (hit at 1h, expired at >2h)
  rm -f "$_ic_t/neg_ttl.json"
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg_ttl.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 DOANDUY_ICON_NOW=1700001000 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon <<'EOF' | grep -q '"negative_cached":true'
{"slug":"ttl_ci_miss","model":"TTL CI Miss","negative":true}
EOF
  DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg_ttl.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 DOANDUY_ICON_NOW=1700004600 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua discoverRouterIcon <<'EOF' | grep -q '"cached_miss":true'
{"model":"TTL CI Miss"}
EOF
  ! DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg_ttl.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 DOANDUY_ICON_NOW=1700008300 \
    "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua getRouterIcons <<'EOF' | grep -q 'ttl_ci_miss'
{"slug":""}
EOF
  # R261-19: 32/33 file-count eviction + 384 KiB byte-quota eviction
  mkdir -p "$_ic_t/cnt_cache"
  _ci=1
  while [ "$_ci" -le 33 ]; do
    _slug=$(printf 'ci_icon_%02d' "$_ci")
    DOANDUY_CUSTOM_ICON_DIR="$_ic_t/cnt_cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg_ttl.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 DOANDUY_ICON_NOW=$((1700000000 + _ci)) \
      "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon <<EOF | grep -q '"success":true'
{"slug":"$_slug","model":"CI Icon $_ci","dataUrl":"$_sample_b64"}
EOF
    _ci=$((_ci + 1))
  done
  [ "$(ls -1 "$_ic_t/cnt_cache"/*.json | wc -l | tr -d ' ')" -eq 32 ]
  [ ! -e "$_ic_t/cnt_cache/ci_icon_01.json" ]
  [ -f "$_ic_t/cnt_cache/ci_icon_33.json" ]
  mkdir -p "$_ic_t/byte_cache"
  _big_b64=$(node -e 'const fs=require("fs"),p=require("path"),d="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers";let best="";for(const f of fs.readdirSync(d)){if(!f.endsWith(".json")||f==="manifest.json")continue;const u=JSON.parse(fs.readFileSync(p.join(d,f),"utf8")).dataUrl||"";if(u.length<=44000&&u.length>best.length)best=u;}console.log(best);')
  _bi=1
  while [ "$_bi" -le 25 ]; do
    _bslug=$(printf 'ci_big_%02d' "$_bi")
    DOANDUY_CUSTOM_ICON_DIR="$_ic_t/byte_cache" DOANDUY_ICON_NEG_FILE="$_ic_t/neg_ttl.json" DOANDUY_ICON_OVERRIDES_FILE="$_ic_t/overrides.json" DOANDUY_ICON_MANIFEST_FILE="luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/routers/manifest.json" DOANDUY_ICON_LOCK_DIR="$_ic_t/lock" DOANDUY_ICON_FREE_KB=4096 DOANDUY_ICON_NOW=$((1700002000 + _bi)) \
      "$LUA_BIN" "$_ic_t/run_lua_test.lua" luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua saveRouterIcon <<EOF | grep -q '"success":true'
{"slug":"$_bslug","model":"CI Big $_bi","dataUrl":"$_big_b64"}
EOF
    _bi=$((_bi + 1))
  done
  _b_tot=$(cat "$_ic_t/byte_cache"/*.json | wc -c | tr -d ' ')
  _b_cnt=$(ls -1 "$_ic_t/byte_cache"/*.json | wc -l | tr -d ' ')
  [ "$_b_tot" -le 393216 ] && [ "$_b_cnt" -lt 25 ]
  # R261-23: mixed valid-empty + parser-failure must return parser_empty without negative write (verified in CI Lua too)
  grep -q 'had_parser_error' luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua
  grep -q 'local nw_res = with_lock(true' luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_icon_cache.lua
  )
  echo "mesh_icon_cache.lua security, quota & override tests passed."
fi
# R261-20: verify mesh_ota & rpcd/doanduy.mesh emit sanitized board_name, board_model & hostname in vitals
grep -q '"board_name":"%s","board_model":"%s","hostname":"%s"' luci-app-doanduy-modem/root/www/cgi-bin/mesh_ota
grep -q '"board_name":"%s","board_model":"%s","hostname":"%s"' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh
grep -q '_pbn=' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh
grep -q '_pbm=' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh
grep -q '_phn=' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh
# r259 Part A/D checks: 0600 cluster_mwan cache, pull_cluster_mwan CLI, near-field mtwifi TX power backoff behavioral test
grep -q 'chmod 600 "$_tmp"' luci-app-doanduy-modem/root/usr/bin/auto_mesh
grep -q 'pull_cluster_mwan)' luci-app-doanduy-modem/root/usr/bin/auto_mesh
grep -q 'PowerDropCtrl' luci-app-doanduy-modem/root/usr/bin/auto_mesh
_nf_ln=$(grep -n '_nf_tuned=1' luci-app-doanduy-modem/root/usr/bin/auto_mesh | head -n1 | cut -d: -f1)
_mp_ln=$(grep -n 'printf .*mcnt.*macnt.*_node_ri.*mpeers' luci-app-doanduy-modem/root/usr/bin/auto_mesh | head -n1 | cut -d: -f1)
[ -n "$_nf_ln" ] && [ -n "$_mp_ln" ] && [ "$_nf_ln" -lt "$_mp_ln" ]
grep -q 'sample_ms' luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe
grep -q 'pull_cluster_mwan' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mwan
if command -v jsonfilter >/dev/null 2>&1; then
  (
    _nf_t=$(mktemp -d)
    trap 'rm -rf "$_nf_t"' EXIT
    mkdir -p "$_nf_t/bin" "$_nf_t/state"
    printf '{"QUICK_DEVICE_CFGS":{"TxPower":{"option":"txpower","command":"PowerDropCtrl"}}}\n' > "$_nf_t/dat-defs.json"
    cat > "$_nf_t/bin/uci" <<'MOCKUCI'
#!/bin/sh
case "$*" in
  "show wireless") echo "wireless.MT7986_1_2=wifi-device" ;;
  "-q get network.lan.ipaddr") echo "192.168.1.14" ;;
  "-q get wireless.MT7986_1_2.type") echo "mtwifi" ;;
  "-q get wireless.MT7986_1_2.band") echo "5g" ;;
  "-q get wireless.MT7986_1_2.phy") echo "rax0" ;;
  "-q get wireless.MT7986_1_2.txpower") echo "100" ;;
esac
MOCKUCI
    cat > "$_nf_t/bin/iwpriv" <<MOCKIWP
#!/bin/sh
echo "IWPRIV:\$*" >> "$_nf_t/iwpriv.log"
MOCKIWP
    cat > "$_nf_t/bin/iwinfo" <<'MOCKIWI'
#!/bin/sh
echo "AA:BB:CC:DD:EE:FF  ${FAKE_CLI_RSSI:--45} dBm / -95 dBm"
MOCKIWI
    chmod +x "$_nf_t/bin/uci" "$_nf_t/bin/iwpriv" "$_nf_t/bin/iwinfo"
    awk '/^_mesh_nf_restore_one\(\) \{/,/^_mesh_fetch_cluster_mwan_cache\(\) \{/' luci-app-doanduy-modem/root/usr/bin/auto_mesh | sed '$d' | sed "s|/var/run/doanduy_mesh|$_nf_t/state|g" > "$_nf_t/nf.sh"
    echo '_mesh_mono_uptime_int() { echo "${FAKE_MONO:-100}"; }' >> "$_nf_t/nf.sh"
    echo 'log_mesh() { echo "LOG:$*" >> "'"$_nf_t"'/log"; }' >> "$_nf_t/nf.sh"
    _now=$(date +%s)
    printf '{"ts":%d,"peers":[{"ip":"192.168.1.14","signal":"-16 dBm • 108 Mbps"}]}\n' "$_now" > "$_nf_t/topo.json"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_MONO=100 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/topo.json' 'DE:D8:7C:54:8C:D8'"
    [ ! -s "$_nf_t/iwpriv.log" ]
    _now2=$((_now + 1))
    printf '{"ts":%d,"peers":[{"ip":"192.168.1.14","signal":"-16 dBm • 108 Mbps"}]}\n' "$_now2" > "$_nf_t/topo.json"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_MONO=135 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/topo.json' 'DE:D8:7C:54:8C:D8'"
    grep -q 'IWPRIV:rax0 set PercentageCtrl=1' "$_nf_t/iwpriv.log"
    grep -q 'IWPRIV:rax0 set PowerDropCtrl=50' "$_nf_t/iwpriv.log"
    : > "$_nf_t/iwpriv.log"
    _now3=$((_now + 2))
    printf '{"ts":%d,"peers":[{"ip":"192.168.1.14","signal":"-16 dBm • 108 Mbps"}]}\n' "$_now3" > "$_nf_t/topo.json"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_CLI_RSSI=-62 FAKE_MONO=150 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/topo.json' 'DE:D8:7C:54:8C:D8'"
    grep -q 'IWPRIV:rax0 set PowerDropCtrl=100' "$_nf_t/iwpriv.log"
    grep -q 'IWPRIV:rax0 set PercentageCtrl=0' "$_nf_t/iwpriv.log"
    [ ! -f "$_nf_t/state/nf_txp_MT7986_1_2.orig" ]
    # Re-engage backoff then test failed-restore keeps state file & missing-topology / missing-telemetry restore
    : > "$_nf_t/iwpriv.log"
    _now4=$((_now + 10)); _now5=$((_now + 11))
    printf '{"ts":%d,"peers":[{"ip":"192.168.1.14","signal":"-16 dBm • 108 Mbps"}]}\n' "$_now4" > "$_nf_t/topo.json"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_MONO=200 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/topo.json' 'DE:D8:7C:54:8C:D8'"
    printf '{"ts":%d,"peers":[{"ip":"192.168.1.14","signal":"-16 dBm • 108 Mbps"}]}\n' "$_now5" > "$_nf_t/topo.json"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_MONO=240 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/topo.json' 'DE:D8:7C:54:8C:D8'"
    [ -f "$_nf_t/state/nf_txp_MT7986_1_2.orig" ]
    # Failed restore MUST preserve state file
    cat > "$_nf_t/bin/iwpriv" <<'MOCKIWPF'
#!/bin/sh
exit 1
MOCKIWPF
    chmod +x "$_nf_t/bin/iwpriv"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_MONO=250 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/missing_topo.json' 'DE:D8:7C:54:8C:D8'"
    [ -f "$_nf_t/state/nf_txp_MT7986_1_2.orig" ]
    # Missing peer RSSI with working iwpriv MUST restore & delete state file
    cat > "$_nf_t/bin/iwpriv" <<MOCKIWPO
#!/bin/sh
echo "IWPRIV:\$*" >> "$_nf_t/iwpriv.log"
MOCKIWPO
    chmod +x "$_nf_t/bin/iwpriv"
    : > "$_nf_t/iwpriv.log"
    _now6=$((_now + 12))
    printf '{"ts":%d,"peers":[{"ip":"192.168.1.99","signal":"-40 dBm"}]}\n' "$_now6" > "$_nf_t/topo.json"
    PATH="$_nf_t/bin:$PATH" MTWIFI_DAT_DEFS="$_nf_t/dat-defs.json" FAKE_MONO=260 sh -c ". '$_nf_t/nf.sh'; _mesh_tune_nearfield_txpower '$_nf_t/topo.json' 'DE:D8:7C:54:8C:D8'"
    grep -q 'IWPRIV:rax0 set PowerDropCtrl=100' "$_nf_t/iwpriv.log"
    [ ! -f "$_nf_t/state/nf_txp_MT7986_1_2.orig" ]
  )
else
  echo "[SKIP] r259 near-field jsonfilter behavioral subtest skipped (jsonfilter absent on host)"
fi
echo "r259 Part A/D static & cache-security checks passed."

# r260 Regression: explicit standalone vs auto_idle classification, cfg_enabled emitter, auto vs pair split
grep -q '"cfg_enabled":' "$auto_mesh"
grep -q 'handle_auto_enable_cmd()' "$auto_mesh"
grep -q 'doanduy_reconcile_mtk_hnat mesh_wl_tun' "$auto_mesh"
grep -q 'auto)' "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh"
grep -q 'pair)' "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mesh"
grep -q "value: 'off'" "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js"
grep -q "value: 'auto'" "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js"
grep -q "ROUTER ĐỘC LẬP (KHÔNG MESH)" "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js"
echo "[PASS] r260 standalone UI + auto/pair split + MTK HNAT hook assertions"

# r262 Regression: forced-role status labels & H1 lifecycle hooks
grep -q "Router Chính (Cố định)" "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js"
grep -q "Router Phụ (Cố định)" "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js"
grep -q "_mesh_sync_mtk_hnat_now()" "$auto_mesh"
grep -q "doanduy_reconcile_mtk_hnat" "${ROOT_DIR:-$(pwd)}/luci-app-doanduy-modem/root/etc/uci-defaults/99-luci-app-doanduy-modem"
echo "[PASS] r262 forced-role labels + H1 auto_mesh lifecycle hook assertions"

# r268 Regression: pinned controller pair preservation + 1-row role-aware topbar + OTA tab badge & smart default tab
(
	set -eu
	_r268_dir=$(mktemp -d "${TMPDIR:-/tmp}/dd_r268.XXXXXX")
	trap 'rm -rf "$_r268_dir"' EXIT INT TERM
	sed -n '/^handle_pair_cmd() {$/,/^handle_controller_cmd() {$/p' "$auto_mesh" | sed '$d' > "$_r268_dir/fn_pair.sh"
	. "$_r268_dir/fn_pair.sh"
	IDLE_FLAG_FILE="$_r268_dir/idle"
	HAD_PEER_FILE="$_r268_dir/had_peer"
	SCAN_MISS_FILE="$_r268_dir/miss"
	NUDGE_DONE_FILE="$_r268_dir/nudge"
	LOST_TS_FILE="$_r268_dir/lost"
	PAIR_WINDOW_SEC=600
	MESH_UCI="doanduy_mesh"
	ensure_mesh_uci() { :; }
	is_r1_lan_tunnel_active() { return 1; }
	get_active_role() { echo controller; }
	_mesh_uci_get_committed() {
		[ "$2" = "mesh.mode" ] && echo controller && return 0
		return 1
	}
	_mesh_uci_apply_isolated() {
		cp "$2" "$_r268_dir/pair_ops"
		return 0
	}
	start_pairing_window() { :; }
	write_instant_status_cache() { :; }
	log_mesh() { :; }
	reconcile_once() { :; }
	handle_pair_cmd
	grep -qx 'set mesh.enabled=1' "$_r268_dir/pair_ops"
	{ _ng_rc=0; grep -q 'set mesh.mode=auto' "$_r268_dir/pair_ops" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: pinned controller pair overwrote mode to auto" >&2; exit 1; }; }
)
if command -v node >/dev/null 2>&1; then
	node - "${ROOT_DIR:-$(pwd)}" << 'EOF'
const assert = require('assert');
const fs = require('fs');
const path = require('path');

const rootDir = process.argv[2];
const resDir = path.join(rootDir, 'luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy');
const viewFile = path.join(rootDir, 'luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js');

function makeEl(tag, attrs, children) {
  const el = {
    tag: String(tag || 'div').toLowerCase(),
    attrs: attrs || {},
    children: [],
    style: {},
    className: (attrs && attrs.class) || '',
    id: (attrs && attrs.id) || '',
    value: (attrs && attrs.value !== undefined) ? String(attrs.value) : '',
    disabled: false,
    title: (attrs && attrs.title) || '',
    href: (attrs && attrs.href) || '',
    listeners: {},
    parentNode: null,
    isConnected: true,
    _text: null,
    classList: {
      toggle(c, on) {
        const s = new Set(String(el.className || '').split(/\s+/).filter(Boolean));
        if (on) s.add(c); else s.delete(c);
        el.className = Array.from(s).join(' ');
      },
      contains(c) { return String(el.className || '').split(/\s+/).includes(c); }
    },
    addEventListener(ev, fn) { (el.listeners[ev] = el.listeners[ev] || []).push(fn); },
    removeEventListener(ev, fn) {
      el.listeners[ev] = (el.listeners[ev] || []).filter((f) => f !== fn);
    },
    appendChild(ch) {
      if (ch == null) return ch;
      if (typeof ch !== 'object') { el.children.push(String(ch)); return ch; }
      if (ch.parentNode && ch.parentNode.removeChild) ch.parentNode.removeChild(ch);
      ch.parentNode = el;
      el.children.push(ch);
      return ch;
    },
    insertBefore(ch, ref) {
      if (ch.parentNode && ch.parentNode.removeChild) ch.parentNode.removeChild(ch);
      ch.parentNode = el;
      const i = el.children.indexOf(ref);
      if (i >= 0) el.children.splice(i, 0, ch); else el.children.push(ch);
      return ch;
    },
    removeChild(ch) {
      const i = el.children.indexOf(ch);
      if (i >= 0) { el.children.splice(i, 1); ch.parentNode = null; }
    },
    replaceChildren(...kids) { el.children = []; kids.forEach((k) => el.appendChild(k)); },
    contains(t) {
      if (t === el) return true;
      return el.children.some((c) => typeof c === 'object' && c && c.contains && c.contains(t));
    },
    querySelector() { return null; },
    querySelectorAll() { return []; },
    get firstChild() { return el.children[0] || null; },
    set textContent(v) { el._text = String(v); el.children = [String(v)]; },
    get textContent() {
      if (el._text !== null && el.children.length <= 1) return el._text;
      return el.children.map((c) => typeof c === 'string' ? c : (c && c.textContent || '')).join('');
    },
    setAttribute(k, v) { el.attrs[k] = v; if (k === 'id') el.id = v; if (k === 'href') el.href = v; },
    getAttribute(k) { return el.attrs[k]; }
  };
  if (attrs && attrs.style) {
    String(attrs.style).split(';').forEach((pair) => {
      const idx = pair.indexOf(':');
      if (idx > 0) {
        const k = pair.slice(0, idx).trim().replace(/-([a-z])/g, (_, ch) => ch.toUpperCase());
        el.style[k] = pair.slice(idx + 1).trim();
      }
    });
  }
  const kids = Array.isArray(children) ? children : (children !== undefined ? [children] : []);
  kids.forEach((k) => el.appendChild(k));
  if (el.tag === 'select' && !el.value) {
    const opt = el.children.find((c) => c && c.tag === 'option');
    if (opt) el.value = opt.value;
  }
  return el;
}

function findAll(node, pred, out = []) {
  if (!node || typeof node !== 'object') return out;
  if (pred(node)) out.push(node);
  for (const c of (node.children || [])) findAll(c, pred, out);
  return out;
}
function hasCls(el, c) { return String(el && el.className || '').split(/\s+/).includes(c); }
function txt(el) { return el ? String(el.textContent || '') : ''; }

function loadMod(filePath, env) {
  const code = fs.readFileSync(filePath, 'utf8');
  const deps = [];
  code.replace(/^'require\s+([^']+)'\s*;/gm, (_, d) => { deps.push(d.trim()); return ''; });
  const reqMap = {
    baseclass: { extend: (o) => o },
    view: { extend: (o) => o },
    matcher: env.matcher,
    mesh3d: env.mesh3d,
    rpc: env.rpc,
    ui: env.ui,
    tabSms: env.tabSms,
    tabModem: env.tabModem,
    tabSentinel: env.tabSentinel,
    smarthome: env.smarthome,
    tabMesh: env.tabMesh,
    tabMwan: env.tabMwan,
    tabOta: env.tabOta,
  };
  const body = code.replace(/^'require\s+[^']+'\s*;/gm, '');
  const vars = [];
  for (const d of deps) {
    const m = d.match(/\bas\s+(\w+)$/);
    vars.push(m ? m[1] : d.split('.').pop());
  }
  for (const k of ['tabSms', 'tabModem', 'tabSentinel', 'smarthome', 'tabMesh', 'tabMwan', 'tabOta']) {
    if (env[k] && !vars.includes(k)) vars.push(k);
  }
  const fn = new Function('E', 'document', 'window', 'MutationObserver', 'confirm', 'setInterval', 'clearInterval', 'setTimeout', 'requestAnimationFrame', 'cancelAnimationFrame', 'fetch', '_', ...vars, body);
  return fn(
    env.E, env.document, env.window, env.MutationObserver, env.confirm || (() => true),
    env.setInterval || (() => 1), env.clearInterval || (() => {}), env.setTimeout || ((f) => { f(); return 0; }),
    env.requestAnimationFrame || ((f) => { f(); return 0; }), env.cancelAnimationFrame || (() => {}),
    env.fetch || (() => Promise.resolve({ ok: true, json: () => Promise.resolve({}) })),
    (s) => s,
    ...vars.map((v) => reqMap[v])
  );
}

(async () => {
  // Part A: tab_mesh.js r268 topbar & role-aware matrix
  const body = makeEl('body');
  const doc = {
    hidden: false, head: makeEl('head'), body,
    getElementById: () => null, createElement: makeEl,
    addEventListener: () => {}, removeEventListener: () => {}
  };
  const win = { innerHeight: 900, location: { protocol: 'http:' }, addEventListener: () => {}, removeEventListener: () => {}, confirm: () => true };
  let curStatus = {};
  const matcher = loadMod(path.join(resDir, 'mesh_router_matcher.js'), { E: makeEl, document: doc, window: win });
  const tabMeshMod = loadMod(path.join(resDir, 'tab_mesh.js'), {
    matcher,
    mesh3d: { createController: () => ({ setActive() {}, update() {}, notifyResize() {}, syncOuterFullscreenUi() {}, destroy() {} }) },
    rpc: { declare: (d) => () => d.method === 'status' ? Promise.resolve(curStatus) : Promise.resolve({ nodes: [] }) },
    ui: { addNotification: () => {} },
    E: makeEl, document: doc, window: win,
    MutationObserver: class { observe() {} disconnect() {} },
    setInterval: () => 1, clearInterval: () => {}, setTimeout: () => 0
  });
  const pane = tabMeshMod.renderPane({});
  body.appendChild(pane);
  pane.style.display = 'block';

  // 1) inlineDefault keeps non-fullscreen; normal show enters fullscreen
  curStatus = {
    success: true, enabled: true, cfg_enabled: true, cfg_mode: 'auto', role: 'node',
    local_ip: '192.168.1.14', master_ip: '192.168.1.1', board_model: 'ASUS TUF-AX6000',
    svc_mode: 'l2_node', peers: [{ ip: '192.168.1.1', parent_ip: '192.168.1.1', model: 'JDCloud RE-CS-02' }]
  };
  await pane._onShow({ inlineDefault: true });
  let shell = findAll(body, (e) => hasCls(e, 'dd-mesh-pane-shell'))[0];
  assert.ok(!hasCls(shell, 'is-fullscreen'), 'inlineDefault must NOT enter fullscreen');
  let topbar = findAll(shell, (e) => hasCls(e, 'dd-mesh-topbar'))[0];
  assert.equal(findAll(topbar, (e) => e.tag === 'button' && txt(e).includes('Tắt Mesh')).length, 0, 'Duplicate red Tắt Mesh button must be removed from topbar');
  const devChip = findAll(topbar, (e) => hasCls(e, 'dd-mesh-dev-chip'))[0];
  assert.ok(txt(devChip).includes('ASUS TUF-AX6000') && txt(devChip).includes('192.168.1.14'), 'Node devChip must show model + IP');
  assert.ok(!txt(topbar).includes('192.168.1.x'), 'topoPill must not hardcode 192.168.1.x');
  assert.ok(txt(topbar).includes('Mạng phẳng L2'), 'topoPill must show Mạng phẳng L2 when lan_subnet absent');
  const btnOn = findAll(topbar, (e) => e.tag === 'button' && hasCls(e, 'cbi-button-apply'))[0];
  const btnGoMaster = findAll(topbar, (e) => e.tag === 'a' && hasCls(e, 'dd-mesh-go-master'))[0];
  const selRole = findAll(topbar, (e) => e.tag === 'select' && hasCls(e, 'dd-mesh-role-select'))[0];
  const btnApply = findAll(topbar, (e) => e.tag === 'button' && txt(e).trim() === 'Áp dụng')[0];
  assert.equal(btnOn.style.display, 'none', 'Connected Node must hide Ghép thêm Router');
  assert.equal(btnGoMaster.style.display, 'inline-flex', 'Connected Node must show Router Chính link');
  assert.equal(btnGoMaster.href, 'http://192.168.1.1/cgi-bin/luci/admin/modem/control');
  assert.equal(btnApply.style.display, 'none', 'Áp dụng must be hidden when unchanged');
  selRole.value = 'off';
  selRole.attrs.change();
  assert.equal(btnApply.style.display, 'inline-flex', 'Áp dụng must appear when dropdown changes');
  selRole.value = 'auto';
  selRole.attrs.change();
  assert.equal(btnApply.style.display, 'none', 'Áp dụng must hide again when reset to committed mode');

  // 2) Normal show enters fullscreen + Controller shows + Ghép thêm Router (3p)
  curStatus = {
    success: true, enabled: true, cfg_enabled: true, cfg_mode: 'controller', role: 'controller',
    local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-CS-02',
    peers: [{ ip: '192.168.1.14', parent_ip: '192.168.1.1', model: 'ASUS TUF-AX6000' }]
  };
  await pane._onShow();
  assert.ok(hasCls(shell, 'is-fullscreen'), 'Manual _onShow must enter fullscreen');
  assert.ok(hasCls(devChip, 'is-master') && txt(devChip).includes('👑'), 'Controller devChip must have master crown styling');
  assert.notEqual(btnOn.style.display, 'none', 'Controller must show Ghép thêm Router');
  assert.ok(txt(btnOn).includes('+ Ghép thêm Router (3p)'), 'Controller pair button must use crisp ASCII +');
  assert.equal(btnGoMaster.style.display, 'none', 'Controller must hide Router Chính link');

  // 3) Disconnected node hides both btnOn & btnGoMaster; missing IP shows no fake IP
  curStatus = { success: true, enabled: true, cfg_enabled: true, cfg_mode: 'auto', role: 'node', local_ip: '', master_ip: '192.168.1.1', board_model: 'ASUS TUF-AX4200', peers: [] };
  await pane._onShow();
  assert.equal(btnOn.style.display, 'none', 'Disconnected Node must hide pair button');
  assert.equal(btnGoMaster.style.display, 'none', 'Disconnected Node must hide Router Chính link');
  assert.ok(!txt(devChip).includes('192.168.'), 'Missing local_ip must not leak fake IP in devChip');

  // 4) r1_lan_tunnel locks controls and hides action buttons
  curStatus = { success: true, enabled: true, cfg_enabled: true, cfg_mode: 'auto', role: 'node', r1_lan_tunnel_active: true, local_ip: '192.168.1.14', master_ip: '192.168.1.1', board_model: 'ASUS TUF-AX6000', peers: [{ ip: '192.168.1.1' }] };
  await pane._onShow();
  assert.equal(selRole.disabled, true, 'r1_lan_tunnel must disable role dropdown');
  assert.equal(btnOn.style.display, 'none', 'r1_lan_tunnel must hide pair button');
  assert.equal(btnGoMaster.style.display, 'none', 'r1_lan_tunnel must hide Router Chính link');
  assert.equal(btnApply.style.display, 'none', 'r1_lan_tunnel must hide Apply button');

  // 5) modeOpInFlight locks controls across status refresh until callMeshSetMode resolves
  let resolveSetMode;
  let setModeCalls = 0;
  const inflightMod = loadMod(path.join(resDir, 'tab_mesh.js'), {
    matcher,
    mesh3d: { createController: () => ({ setActive() {}, update() {}, notifyResize() {}, syncOuterFullscreenUi() {}, destroy() {} }) },
    rpc: {
      declare: (d) => () => {
        if (d.method === 'status') return Promise.resolve({ success: true, enabled: true, cfg_enabled: true, cfg_mode: 'controller', role: 'controller', local_ip: '192.168.1.1', master_ip: '192.168.1.1', board_model: 'JDCloud RE-CS-02', peers: [] });
        if (d.method === 'setMode') { setModeCalls++; return new Promise((r) => { resolveSetMode = r; }); }
        return Promise.resolve({ nodes: [] });
      }
    },
    ui: { addNotification: () => {} },
    E: makeEl, document: doc, window: win,
    MutationObserver: class { observe() {} disconnect() {} },
    setInterval: () => 1, clearInterval: () => {}, setTimeout: () => 0
  });
  const ifPane = inflightMod.renderPane({});
  body.appendChild(ifPane);
  ifPane.style.display = 'block';
  await ifPane._onShow();
  const ifTop = findAll(ifPane.parentNode, (e) => hasCls(e, 'dd-mesh-topbar'))[findAll(ifPane.parentNode, (e) => hasCls(e, 'dd-mesh-topbar')).length - 1];
  const ifBtnOn = findAll(ifTop, (e) => e.tag === 'button' && hasCls(e, 'cbi-button-apply'))[0];
  const ifSel = findAll(ifTop, (e) => e.tag === 'select' && hasCls(e, 'dd-mesh-role-select'))[0];
  ifBtnOn.attrs.click();
  ifBtnOn.attrs.click(); // duplicate click while in-flight must be ignored
  assert.equal(setModeCalls, 1, 'modeOpInFlight must block duplicate setMode calls');
  await ifPane._onShow(); // intervening poll refresh
  assert.equal(ifSel.disabled, true, 'Intervening status refresh must NOT unlock controls during modeOpInFlight');
  assert.equal(ifBtnOn.disabled, true, 'Intervening status refresh must NOT unlock pair button during modeOpInFlight');
  resolveSetMode({ success: true });
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(ifSel.disabled, false, 'Controls must unlock once setMode resolves');

  // Part B: control.js smart default tab + OTA badge
  const makeCtrlEnv = (otaResp) => {
    let meshShowOpts = [];
    const byId = {};
    const cDoc = {
      head: makeEl('head'),
      body: makeEl('body'),
      createElement: makeEl,
      getElementById: (id) => byId[id] || null
    };
    const origMakeEl = (t, a, c) => {
      const e = makeEl(t, a, c);
      if (e.id) byId[e.id] = e;
      return e;
    };
    const mkPane = (tag) => {
      const el = origMakeEl('div', { id: 'pane-' + tag });
      el._onShow = (o) => { if (tag === 'mesh') meshShowOpts.push(o); };
      return el;
    };
    const mod = loadMod(viewFile, {
      E: origMakeEl, document: cDoc, window: win,
      rpc: { declare: (d) => () => d.method === 'status' ? Promise.resolve(otaResp) : Promise.resolve({}) },
      tabSms: { renderPane: () => mkPane('sms') },
      tabModem: { renderPane: () => mkPane('modem') },
      tabSentinel: { renderPane: () => mkPane('sentinel') },
      smarthome: { renderPane: () => mkPane('smarthome') },
      tabMesh: { renderPane: () => mkPane('mesh') },
      tabMwan: { renderPane: () => mkPane('mwan') },
      tabOta: { renderPane: () => mkPane('ota') },
      setTimeout: (fn, ms) => { if (!ms) fn(); return 0; }
    });
    return { mod, byId, meshShowOpts };
  };

  // Pure Wi-Fi router -> defaults to inline mesh; clicking tab triggers fullscreen (_onShow without inlineDefault)
  const wifiEnv = makeCtrlEnv({ state: { app: { update_available: true, latest: '2.9.0-r268' }, rom: { update_available: true, latest_version: 'ROM-NEW' } } });
  const wifiRoot = wifiEnv.mod.render([{}, { current_port: '', ports: [], available_ports: [], ports_meta: [], modems: [], lsusb_wwan: { detected: false } }, {}]);
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(wifiEnv.byId['pane-mesh'].style.display, 'block', 'Pure Wi-Fi router must default to mesh tab');
  assert.deepStrictEqual(wifiEnv.meshShowOpts[0], { inlineDefault: true }, 'Default mesh tab must open inline');
  wifiEnv.byId['tab-btn-mesh'].attrs.click();
  assert.equal(wifiEnv.meshShowOpts[1], undefined, 'Clicking mesh tab must call _onShow() without inlineDefault');
  assert.equal(wifiEnv.byId['dd-ota-tab-badge'].style.display, 'inline-flex', 'OTA badge must display when updates exist');
  assert.equal(txt(wifiEnv.byId['dd-ota-tab-badge']), '2 mới', 'OTA badge must count App + ROM updates');
  assert.ok(!txt(wifiRoot).includes('Mở trang Cập Nhật OTA'), 'Old full-width yellow OTA banner must be removed');

  // Modem router -> keeps modem_sim default
  const modEnv = makeCtrlEnv({ state: { app: { update_available: false }, rom: { update_available: false } } });
  modEnv.mod.render([{}, { current_port: '/dev/ttyUSB0', ports: ['/dev/ttyUSB0'], available_ports: ['/dev/ttyUSB0'], modems: [{ iface: 'duydoan_5g' }], lsusb_wwan: { detected: true } }, {}]);
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(modEnv.byId['pane-mesh'].style.display, 'none', 'Modem router must keep modem_sim default');
  assert.equal(modEnv.byId['dd-ota-tab-badge'].style.display, 'none', 'OTA badge must stay hidden when up to date');

  // Numeric sim_detected: 1 and inbox_data.iccid must keep modem_sim default
  const numSimEnv = makeCtrlEnv({});
  numSimEnv.mod.render([{ sim_detected: 1 }, { current_port: '', ports: [], available_ports: [], modems: [], lsusb_wwan: { detected: false } }, {}]);
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(numSimEnv.byId['pane-mesh'].style.display, 'none', 'Numeric sim_detected=1 must keep modem_sim default');
  const inboxIccidEnv = makeCtrlEnv({});
  inboxIccidEnv.mod.render([{ inbox_data: { iccid: '8984041234567890' } }, { current_port: '', ports: [], available_ports: [], modems: [], lsusb_wwan: { detected: false } }, {}]);
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(inboxIccidEnv.byId['pane-mesh'].style.display, 'none', 'smsRes.inbox_data.iccid must keep modem_sim default');

  // Timeout RPC -> fails safe to modem_sim default
  const toEnv = makeCtrlEnv({});
  toEnv.mod.render([{ _timed_out: true }, { current_port: '', ports: [], available_ports: [], modems: [], lsusb_wwan: { detected: false } }, {}]);
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(toEnv.byId['pane-mesh'].style.display, 'none', 'Timed-out RPC must fail safe to modem_sim');

  console.log('[PASS] r268 UI topbar + role matrix + OTA tab badge + smart default tab assertions');
})().catch((e) => { console.error(e); process.exit(1); });
EOF
fi

# r271: _mesh_purge_stale_ctrl_tunnels removes dangling dd_l2_n* on demoted l2_node while preserving dd_l2_tun & dd_dw_1
(
    set -eu
    _p271=$(mktemp -d)
    trap 'rm -rf "$_p271"' EXIT
    mkdir -p "$_p271/sys/dd_l2_n11" "$_p271/sys/dd_l2_n12" "$_p271/sys/dd_l2_tun" "$_p271/sys/dd_dw_1"
    sed -n '/^_mesh_purge_stale_ctrl_tunnels() {$/,/^}$/p' "luci-app-doanduy-modem/root/usr/bin/auto_mesh" > "$_p271/fn.sh"
    (
        MESH_SYS_NET="$_p271/sys"; FLAT_L2_TUN_PREFIX="dd_l2_"; FLAT_BH_DEV="br-meshbh"; FLAT_BH_PFX="172.31.253"
        TEMP_MASTER_FLAG="$_p271/no_tm"; MESH_UCI="doanduy_mesh"
        _mesh_uci_get_committed() { echo 0; }
        get_active_role() { echo "node"; }
        ip() { echo "ip:$*" >> "$_p271/ip.log"; }
        . "$_p271/fn.sh"
        _mesh_purge_stale_ctrl_tunnels
    )
    grep -q 'ip:link del dev dd_l2_n11' "$_p271/ip.log"
    grep -q 'ip:link del dev dd_l2_n12' "$_p271/ip.log"
    if grep -q 'dd_l2_tun' "$_p271/ip.log"; then echo "FAIL: purged dd_l2_tun" >&2; exit 1; fi
    if grep -q 'dd_dw_1' "$_p271/ip.log"; then echo "FAIL: purged dd_dw_1" >&2; exit 1; fi
    # Guard: controller AND unknown role MUST NOT purge dd_l2_n*
    for _gr in controller ""; do
        : > "$_p271/ip.log"
        (
            MESH_SYS_NET="$_p271/sys"; FLAT_L2_TUN_PREFIX="dd_l2_"; FLAT_BH_DEV="br-meshbh"; FLAT_BH_PFX="172.31.253"
            TEMP_MASTER_FLAG="$_p271/no_tm"; MESH_UCI="doanduy_mesh"
            _mesh_uci_get_committed() { echo 0; }
            get_active_role() { echo "$_gr"; }
            ip() { echo "ip:$*" >> "$_p271/ip.log"; }
            . "$_p271/fn.sh"
            _mesh_purge_stale_ctrl_tunnels
        )
        [ ! -s "$_p271/ip.log" ]
    done
    echo "[PASS] r271 _mesh_purge_stale_ctrl_tunnels demotion cleanup + controller/unknown guard"
)

# r273: Deferred AdShield restore strictly AFTER controller 2nd reload, verified IP, and rapid node->standalone->node preservation
(
    set -eu
    _p273=$(mktemp -d)
    trap 'rm -rf "$_p273"' EXIT
    _am="luci-app-doanduy-modem/root/usr/bin/auto_mesh"
    [ "$(grep -c 'ADSHIELD_DEFER_ENABLE=1 sync_node_services restore' "$_am")" -ge 3 ]
    # Verify _mesh_finalize_adshield_after_lan_ready is placed AFTER the 2nd network reload in apply_controller_role
    _ctrl_body=$(awk '/^apply_controller_role\(\) \{/,/^\}$/' "$_am")
    _r2_ln=$(printf '%s\n' "$_ctrl_body" | awk '/flush_secondary_node_ips/{print NR; exit}')
    _fin_ln=$(printf '%s\n' "$_ctrl_body" | awk '/_mesh_finalize_adshield_after_lan_ready/{print NR; exit}')
    [ -n "$_r2_ln" ] && [ -n "$_fin_ln" ] && [ "$_fin_ln" -gt "$_r2_ln" ]
    # Verify early finalize call before flush_secondary_node_ips is GONE
    _fin_cnt=$(printf '%s\n' "$_ctrl_body" | grep -c '_mesh_finalize_adshield_after_lan_ready' || true)
    [ "$_fin_cnt" -eq 1 ]
    # Verify snapshot preserves pending adshield=1 across rapid node -> standalone -> node
    grep -q 'NODE_SVC_STATE_FILE}\.adshield_restore' "$_am"
    # Verify restore_default_standalone marks _dhcp_apply_ok=0 unconditionally on dnsmasq/odhcpd failure
    grep -q 'if \[ "\$_dm_ok" != "1" \] || \[ "\$_odhcpd_ok" != "1" \]; then' "$_am"

    sed -n '/^_mesh_finalize_adshield_after_lan_ready() {$/,/^}$/p' "$_am" > "$_p273/fn_fin.sh"
    mkdir -p "$_p273/bin"
    sed -e "s|/usr/bin/adshield|$_p273/bin/adshield|g" \
        -e "s|/etc/config/adshield_status|$_p273/adshield_status|g" \
        "$_p273/fn_fin.sh" > "$_p273/fn_fin_test.sh"
    cat > "$_p273/bin/adshield" << 'AD273EOF'
#!/bin/sh
echo "ad:$*" >> "$TEST_AD_LOG"
[ "${TEST_AD_FAIL:-0}" = "1" ] && exit 1 || exit 0
AD273EOF
    chmod +x "$_p273/bin/adshield"
    NODE_PAUSED_FLAG="$_p273/paused"
    NODE_SVC_MODE_FILE="$_p273/svc_mode"
    NODE_SVC_STATE_FILE="$_p273/saved_svc"
    NODE_WORKER_EPOCH_FILE="$_p273/auto_mesh_epoch"
    ADSHIELD_LAN_READY_FILE="$_p273/adshield_lan_ready"
    printf '5\n' > "$NODE_WORKER_EPOCH_FILE"
    TEST_AD_LOG="$_p273/ad.log"
    TEST_AD_FAIL=0
    export TEST_AD_LOG TEST_AD_FAIL
    _mesh_publish_adshield_lan_ready() { printf '5|%s\n' "${1:-}" > "$ADSHIELD_LAN_READY_FILE"; echo 5; }
    . "$_p273/fn_fin_test.sh"

    # With marker present -> invokes serialized restore_if_pending <expected_ip4> <pub_ep> and propagates failure
    printf 'adshield=1\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
    : > "$TEST_AD_LOG"
    _mesh_finalize_adshield_after_lan_ready 192.168.1.1
    grep -qx 'ad:restore_if_pending 192.168.1.1 5' "$TEST_AD_LOG"
    if TEST_AD_FAIL=1 _mesh_finalize_adshield_after_lan_ready 192.168.1.1; then
        echo "FAIL r273: finalizer swallowed restore_if_pending error" >&2
        exit 1
    fi
    # Without marker & status=1 -> invokes refresh_firewall
    rm -f "${NODE_SVC_STATE_FILE}.adshield_restore"
    printf '1\n' > "$_p273/adshield_status"
    : > "$TEST_AD_LOG"
    _mesh_finalize_adshield_after_lan_ready 192.168.1.1
    grep -qx 'ad:refresh_firewall' "$TEST_AD_LOG"

    # Subtest A: Rapid node -> standalone (deferred) -> node preserves adshield=1 from .adshield_restore
    sed -n '/^sync_node_services() {$/,/^}$/p' "$_am" > "$_p273/fn_sns.sh"
    sed -e "s|/etc/config/adshield_status|$_p273/adshield_status|g" \
        -e "s|/etc/init.d/|$_p273/initd/|g" \
        -e "s|/usr/bin/adshield|$_p273/bin/adshield|g" \
        -e "s|/tmp/doanduy_mwan_upgrading|$_p273/no_mw_upg|g" \
        -e "s|/var/run/doanduy_mwan|$_p273/no_mw_run|g" \
        -e "s|/tmp/resolv.conf|$_p273/resolv.conf|g" \
        "$_p273/fn_sns.sh" > "$_p273/fn_sns_test.sh"
    mkdir -p "$_p273/initd"
    (
        DOANDUY_MESH_TEST_SKIP_KERNEL=1
        NODE_SVC_STATE_FILE="$_p273/saved_svc_r"
        NODE_PAUSED_FLAG="$_p273/paused_r"
        NODE_SVC_MODE_FILE="$_p273/svc_mode_r"
        MESH_UCI="doanduy_mesh"
        printf '0\n' > "$_p273/adshield_status"
        printf 'adshield=1\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
        rm -f "$NODE_SVC_STATE_FILE" "$NODE_PAUSED_FLAG" "$NODE_SVC_MODE_FILE"
        _mesh_resolve_adshield_confdirs() { :; }
        has_local_modem_hw() { return 1; }
        _mesh_uci_get_committed() { echo ""; }
        _mesh_is_donor_enabled() { return 1; }
        _mesh_local_modem_all_no_sim() { return 0; }
        pidof() { return 1; }
        nft() { return 1; }
        dnsmasq_ctl_locked() { return 0; }
        with_dnsmasq_lock() { "$@"; }
        DOANDUY_ADSHIELD_INTENT_LOCK="$_p273/intent.lock"
        ADSHIELD_INTENT_LOCK="$_p273/intent.lock"
        eval "$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")"

        _mesh_write_public_tmp_safe() { :; }
        get_upstream_gateway() { echo "192.168.1.1"; }
        log_mesh() { :; }
        . "$_p273/fn_sns_test.sh"
        sync_node_services l2_node
        [ -f "$NODE_SVC_STATE_FILE" ]
        grep -qx 'adshield=1' "$NODE_SVC_STATE_FILE"
        [ ! -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
    )

    # Subtest B: Controller 2nd network reload failure returns non-zero AND preserves .adshield_restore without invoking finalizer
    sed -n '/^apply_controller_role() {$/,/^}$/p' "$_am" > "$_p273/fn_ctrl.sh"
    sed -e "s|/etc/init.d/network|$_p273/bin/mock_net|g" \
        -e "s|/etc/init.d/odhcpd|$_p273/bin/mock_odhcpd|g" \
        -e "s|/tmp/doanduy_mesh_tier_depth|$_p273/tier_depth|g" \
        "$_p273/fn_ctrl.sh" > "$_p273/fn_ctrl_test.sh"
    cat > "$_p273/bin/mock_net" << 'MN273EOF'
#!/bin/sh
_c=$(cat "$TEST_NET_CNT" 2>/dev/null || echo 0)
_c=$((_c + 1))
echo "$_c" > "$TEST_NET_CNT"
echo "net:$_c:$*" >> "$TEST_NET_LOG"
[ "$_c" -ge 2 ] && exit 1
exit 0
MN273EOF
    cat > "$_p273/bin/mock_odhcpd" << 'MO273EOF'
#!/bin/sh
exit 0
MO273EOF
    chmod +x "$_p273/bin/mock_net" "$_p273/bin/mock_odhcpd"
    (
        TEST_NET_CNT="$_p273/net.cnt"
        TEST_NET_LOG="$_p273/net.log"
        export TEST_NET_CNT TEST_NET_LOG
        : > "$TEST_NET_CNT"; : > "$TEST_NET_LOG"; : > "$TEST_AD_LOG"
        NODE_SVC_STATE_FILE="$_p273/saved_svc_c"
        printf 'adshield=1\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
        MESH_UCI="doanduy_mesh"; CFG_KEY="TestStrongKey#2026"; CFG_SSID="DOANDUY_MESH"; RESCUE_IP="192.168.1.254"; LOST_TS_FILE="$_p273/no_lost"
        _bump_role_epoch() { echo 2; }
        _mesh_teardown_l2_tunnels() { :; }
        _mesh_teardown_node_donor_uplink() { :; }
        sync_node_services() { :; }
        get_mesh_cfg() { CFG_KEY="TestStrongKey#2026"; CFG_SSID="DOANDUY_MESH"; }
        is_shared_default_key() { return 1; }
        _mesh_ensure_ctrl_bh_net() { :; }
        release_wired_wan_uplink() { :; }
        set_bridge_stp_prio() { :; }
        get_best_mesh_radio() { echo radio1; }
        _mesh_uci_get_committed() {
            case "$1.$2" in
                network.lan.ipaddr) echo "192.168.1.14" ;;
                dhcp.lan.ignore) echo "0" ;;
                network.lan_rescue) echo "interface" ;;
                network.lan_rescue.ipaddr) echo "192.168.1.254" ;;
                *) echo "" ;;
            esac
        }
        uci() { echo 0; }
        is_mwan_lan_managed() { return 1; }
        record_pre_mesh_lan() { return 0; }
        _is_mesh_owned_lan_rescue() { return 1; }
        _mesh_uci_apply_isolated() { return 0; }
        _verify_brlan_has_ip() { return 0; }
        with_dnsmasq_lock() { return 0; }
        with_mesh_cfg_lock() { return 0; }
        _mesh_wops_begin() { echo ""; }
        optimize_hw_offload() { :; }
        _get_lan_l3_device() { echo br-lan; }
        flush_secondary_node_ips() { :; }
        ip() { :; }
        dnsmasq_ctl_locked() { return 0; }
        _mesh_finalize_adshield_after_lan_ready() { echo "FIN:$*" >> "$TEST_AD_LOG"; return 0; }
        log_mesh() { :; }
        arping() { :; }
        _ctrl_rc=0
        . "$_p273/fn_ctrl_test.sh"
        apply_controller_role || _ctrl_rc=$?
        [ "$_ctrl_rc" -ne 0 ]
        [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ ! -s "$TEST_AD_LOG" ]
    )

    # Subtest C: Successful node -> controller promotion with REAL record_pre_mesh_lan (mesh_owned_lan=1 + pre_mesh_dhcp_saved=1)
    #            and REAL adshield restore_if_pending succeeds and preserves rollback flags!
    (
        _cdir="$_p273/subc"
        mkdir -p "$_cdir/bin" "$_cdir/etc" "$_cdir/cfg" "$_cdir/run" "$_cdir/lock" "$_cdir/dnsmasq.d" "$_cdir/hosts"
        printf '1\n' > "$_cdir/run/auto_mesh_epoch"
        printf 'adshield=1\n' > "$_cdir/saved_svc.adshield_restore"
        printf '0\n' > "$_cdir/etc/status"
        printf '0\n' > "$_cdir/etc/family"
        : > "$_cdir/etc/custom.conf"
        printf 'network.lan.device=br-lan\nnetwork.lan.ipaddr=192.168.1.1\ndhcp.@dnsmasq[0]=dnsmasq\ndhcp.@dnsmasq[0].port=53\ndoanduy_mesh.mesh.mesh_owned_lan=1\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=1\n' > "$_cdir/uci.state"
        cp "$_cdir/uci.state" "$_cdir/uci.state.stage"
        printf 'doanduy_mesh.mesh.mesh_owned_lan=1\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=1\n' > "$_cdir/cfg/doanduy_mesh"
        printf 'table inet adshield {\n\tchain dstnat {\n\t\ttype nat hook prerouting priority -105; policy accept;\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' > "$_cdir/nft.state"
        cat > "$_cdir/bin/ip" << 'CE1'
#!/bin/sh
[ "$1" = "-4" ] && [ "$2" = "-o" ] && { echo "2: br-lan inet 192.168.1.1/24 scope global br-lan"; exit 0; }
exit 0
CE1
        cat > "$_cdir/bin/ubus" << 'CE2'
#!/bin/sh
[ "$1" = "call" ] && [ "$2" = "network.interface.lan" ] && { echo '{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"192.168.1.1"}]}'; exit 0; }
exit 0
CE2
        cat > "$_cdir/bin/jsonfilter" << 'CE3'
#!/bin/sh
_r=$(cat)
case "$*" in *"@.up"*) echo true ;; *"ipv4-address"*) echo 192.168.1.1 ;; esac
CE3
        cat > "$_cdir/bin/nft" << 'CE4'
#!/bin/sh
if [ "$1" = "-c" ]; then [ -s "$3" ] && exit 0 || exit 1
elif [ "$1" = "-f" ]; then cp "$2" "$TEST_C_NFT"; exit 0
elif [ "$1" = "delete" ]; then : > "$TEST_C_NFT"; exit 0
elif [ "$1" = "list" ] && [ "$2" = "tables" ]; then [ -s "$TEST_C_NFT" ] && echo "table inet adshield"; exit 0
elif [ "$1" = "-n" ] || [ "$1" = "list" ]; then [ -s "$TEST_C_NFT" ] && cat "$TEST_C_NFT" && exit 0 || exit 1
fi
exit 0
CE4
        cat > "$_cdir/bin/nslookup" << 'CE5'
#!/bin/sh
exit 0
CE5
        cat > "$_cdir/bin/uci" << 'CE6'
#!/bin/sh
_cd=""
while [ $# -gt 0 ]; do
    case "$1" in
        -c) _cd="$2"; shift 2 ;;
        -t) shift 2 ;;
        -q|-X) shift ;;
        *) break ;;
    esac
done
c="$1"; shift
_sf="$TEST_C_UCI"; _pp=""
if [ -n "$_cd" ] && [ -n "${1:-}" ]; then
    _pk="${1%%.*}"
    [ -r "${_cd}/${_pk}" ] && { _sf="${_cd}/${_pk}"; _pp="$_pk"; }
fi
case "$c" in
    get)
        _k="$1"
        [ -n "$_pp" ] && _k="doanduy_mesh.${_k#*.}"
        awk -v k="$_k" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); f=1; exit } END { exit(f ? 0 : 1) }' "$_sf" 2>/dev/null
        ;;
    show) cat "$_sf" 2>/dev/null ;;
esac
CE6
        cat > "$_cdir/bin/dnsmasq_init" << 'CE7'
#!/bin/sh
exit 0
CE7
        chmod +x "$_cdir/bin/"*
        printf '1|192.168.1.1\n' > "$_cdir/run/adshield_lan_ready"
        _c_out=$(TEST_C_NFT="$_cdir/nft.state" TEST_C_UCI="$_cdir/uci.state" \
            ADSHIELD_HOSTS_DIR="$_cdir/hosts" ADSHIELD_CONF_DIR="$_cdir/dnsmasq.d" \
            ADSHIELD_STATUS_FILE="$_cdir/etc/status" ADSHIELD_FAMILY_FILE="$_cdir/etc/family" \
            ADSHIELD_CUSTOM_FILE="$_cdir/etc/custom.conf" ADSHIELD_RUN_DIR="$_cdir/run" \
            ADSHIELD_LOCK_FILE="$_cdir/lock/ad.lock" ADSHIELD_NO_PREFETCH=1 \
            ADSHIELD_MESH_PAUSED_FILE="$_cdir/paused" ADSHIELD_MESH_SVC_MODE_FILE="$_cdir/svc_mode" \
            ADSHIELD_MESH_SAVED_SVC_FILE="$_cdir/saved_svc" \
            DOANDUY_ADSHIELD_INTENT_LOCK="$_cdir/lock/intent.lock" \
            DOANDUY_UCI_CFG_DIR="$_cdir/cfg" DOANDUY_UCI_LOCK_DIR="$_cdir/lock" \
            DOANDUY_DNSMASQ_LOCK="$_cdir/lock/dm.lock" DOANDUY_DNSMASQ_INIT="$_cdir/bin/dnsmasq_init" \
            PATH="$_cdir/bin:$PATH" sh "luci-app-doanduy-modem/root/usr/bin/adshield" restore_if_pending 192.168.1.1 1)
        printf '%s' "$_c_out" | grep -q '"restored":1'
        printf '%s' "$_c_out" | grep -q '"dns_hijack":1'
        [ ! -f "$_cdir/saved_svc.adshield_restore" ]
        grep -Fq 'dnat ip to 192.168.1.1:53' "$_cdir/nft.state"
        grep -qx 'doanduy_mesh.mesh.mesh_owned_lan=1' "$_cdir/uci.state"
        grep -qx 'doanduy_mesh.mesh.pre_mesh_dhcp_saved=1' "$_cdir/uci.state"
    )

    # Subtest D (Gate 3 / P1.2): Older controller completion CANNOT publish readiness for newer epoch;
    #            bump_action_epoch does NOT invalidate active role epoch or adshield_lan_ready!
    (
        MESH_RUN_DIR="$_p273/subd"
        NODE_WORKER_EPOCH_FILE="$MESH_RUN_DIR/auto_mesh_epoch"
        ACTION_EPOCH_FILE="$MESH_RUN_DIR/doanduy_mesh_action_epoch"
        ADSHIELD_LAN_READY_FILE="$MESH_RUN_DIR/adshield_lan_ready"
        ADSHIELD_ROLE_COMPLETE_FILE="$MESH_RUN_DIR/adshield_role_complete"
        ADSHIELD_INTENT_LOCK="$MESH_RUN_DIR/intent.lock"
        ADSHIELD_ROLE_COMPLETE_PENDING_FILE="$MESH_RUN_DIR/role_complete_pending"
        NODE_PAUSED_FLAG="$MESH_RUN_DIR/paused"
        NODE_SVC_MODE_FILE="$MESH_RUN_DIR/svc_mode"
        mkdir -p "$MESH_RUN_DIR"
        _mesh_write_run_file() { printf '%s\n' "$2" > "$1"; }
        eval "$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")"
        eval "$(sed -n '/^_bump_role_epoch() {$/,/^}$/p' "$_am")"
        eval "$(sed -n '/^bump_action_epoch() {$/,/^}$/p' "$_am")"
        eval "$(sed -n '/^_mesh_publish_adshield_lan_ready() {$/,/^}$/p' "$_am")"
        _ep1=$(_bump_role_epoch)
        _ep2=$(_bump_role_epoch)
        [ "$_ep1" = "1" ] && [ "$_ep2" = "2" ]
        _stale_rc=0
        _mesh_publish_adshield_lan_ready "192.168.1.1" "$_ep1" >/dev/null 2>&1 || _stale_rc=$?
        [ "$_stale_rc" -eq 75 ]
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        _ok_ep=$(_mesh_publish_adshield_lan_ready "192.168.1.1" "$_ep2")
        [ "$_ok_ep" = "2" ]
        [ "$(cat "$ADSHIELD_LAN_READY_FILE")" = "2|192.168.1.1" ]
        bump_action_epoch
        [ "$(cat "$NODE_WORKER_EPOCH_FILE")" = "2" ]
        [ "$(cat "$ADSHIELD_LAN_READY_FILE")" = "2|192.168.1.1" ]
        [ -s "$ACTION_EPOCH_FILE" ]
    )

    # Subtest E (Gate R6-3 / P1.1): Epoch acquisition failure (rc=1 or empty) aborts BOTH node-role functions before ANY teardown/commit/worker!
    (
        _e_spy="$_p273/e_spy.log"
        : > "$_e_spy"
        sed -n '/^apply_wired_node_role() {$/,/^}$/p' "$_am" > "$_p273/fn_wn.sh"
        sed -n '/^apply_node_role() {$/,/^}$/p' "$_am" > "$_p273/fn_an.sh"
        for _mode in fail empty; do
            (
                is_r1_lan_tunnel_active() { return 1; }
                get_mesh_cfg() { CFG_NODE_IP=""; WIRED_MESH_TOPO=""; }
                _get_role_epoch() { echo 1; }
                get_mac_seed_oct() { echo 12; }
                _mesh_pick_wired_ip() { echo "192.168.1.12"; }
                ACTION_EPOCH_FILE="$_p273/no_act_ep"
                if [ "$_mode" = "fail" ]; then
                    _bump_role_epoch() { return 1; }
                else
                    _bump_role_epoch() { printf ''; return 0; }
                fi
                _mesh_teardown_ctrl_donor_peers() { echo "td" >> "$_e_spy"; }
                _mesh_uci_apply_isolated() { echo "uci" >> "$_e_spy"; return 0; }
                _spawn_delayed_node_net_worker() { echo "wrk" >> "$_e_spy"; }
                . "$_p273/fn_wn.sh"
                . "$_p273/fn_an.sh"
                _wn_rc=0; apply_wired_node_role eth0 192.168.1.1 1 >/dev/null 2>&1 || _wn_rc=$?
                [ "$_wn_rc" -ne 0 ]
                _an_rc=0; apply_node_role DOANDUY_MESH 36 aa:bb:cc:dd:ee:ff radio1 1 >/dev/null 2>&1 || _an_rc=$?
                [ "$_an_rc" -ne 0 ]
            )
        done
        [ ! -s "$_e_spy" ]
    )

    # Subtest F (Gate R6-4 / P1.3): AdShield-only failure returns 75 from apply_controller_role; temp-master retains ownership & skips standalone fallback!
    (
        _tm_dir="$_p273/subf"
        mkdir -p "$_tm_dir"
        MESH_UCI="doanduy_mesh"
        TEMP_MASTER_FLAG="$_tm_dir/tm_flag"
        _tm_orig_b="aa:bb:cc:dd:ee:01"
        now_s=100
        _tm_ld="br-lan"
        log_mesh() { :; }
        _mesh_uci_apply_isolated() { cat "$2" >> "$_tm_dir/uci.ops"; return 0; }
        _mesh_uci_get_committed() { echo "192.168.1.1"; }
        refresh_status_cache() { echo "ref" >> "$_tm_dir/ev"; }
        restore_default_standalone() { echo "SA" >> "$_tm_dir/ev"; }
        # First confirm apply_controller_role returns 75 on AdShield-only failure (while net & dm succeeded)
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; CFG_KEY="TestStrongKey#2026"; CFG_SSID="DOANDUY_MESH"; RESCUE_IP="192.168.1.254"; LOST_TS_FILE="$_tm_dir/no_lost"
            TEST_NET_CNT="$_tm_dir/net.cnt"; TEST_NET_LOG="$_tm_dir/net.log"; export TEST_NET_CNT TEST_NET_LOG
            _mesh_finalize_adshield_after_lan_ready() { return 1; }
            _bump_role_epoch() { echo 3; }
            _mesh_teardown_l2_tunnels() { :; }
            _mesh_teardown_node_donor_uplink() { :; }
            sync_node_services() { :; }
            get_mesh_cfg() { CFG_KEY="TestStrongKey#2026"; CFG_SSID="DOANDUY_MESH"; }
            is_shared_default_key() { return 1; }
            _mesh_ensure_ctrl_bh_net() { :; }
            release_wired_wan_uplink() { :; }
            set_bridge_stp_prio() { :; }
            get_best_mesh_radio() { echo radio1; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    dhcp.lan.ignore) echo "0" ;;
                    *) echo "" ;;
                esac
            }
            uci() { echo 0; }
            is_mwan_lan_managed() { return 1; }
            _is_mesh_owned_lan_rescue() { return 1; }
            _mesh_uci_apply_isolated() { return 0; }
            _verify_brlan_has_ip() { return 0; }
            with_dnsmasq_lock() { return 0; }
            with_mesh_cfg_lock() { return 0; }
            _mesh_wops_begin() { echo ""; }
            _mesh_wops_emit() { :; }
            _mesh_wops_commit() { return 0; }
            stop_mesh_udp_relay() { :; }
            _is_uci_bool_true() { return 1; }
            _make_secret_tmp() { mktemp "$_tm_dir/sec.XXXXXX"; }
            maximize_mesh_radio_perf() { echo 0; }
            maximize_all_5g_radios() { echo 0; }
            restore_paused_user_aps() { echo 0; }
            configure_roaming_on_user_aps() { echo 0; }
            optimize_2g_channel() { echo 0; }
            optimize_hw_offload() { :; }
            _get_lan_l3_device() { echo br-lan; }
            flush_secondary_node_ips() { :; }
            ip() { :; }
            dnsmasq_ctl_locked() { return 0; }
            arping() { :; }
            safe_wifi_reload() { :; }
            sed -e "s|$_p273/bin/mock_net|$_tm_dir/mock_net_ok|g" "$_p273/fn_ctrl_test.sh" > "$_tm_dir/fn_ctrl_ok.sh"
            printf '#!/bin/sh\nexit 0\n' > "$_tm_dir/mock_net_ok"; chmod +x "$_tm_dir/mock_net_ok"
            . "$_tm_dir/fn_ctrl_ok.sh"
            _c75=0; apply_controller_role >/dev/null 2>&1 || _c75=$?
            [ "$_c75" -eq 75 ]
        )
        # Now verify temp-master failover block keeps ownership on rc=75 and does NOT call restore_default_standalone
        # Extract the clean if-block ending at `refresh_status_cache` + `return 0`
        _tm_blk="$_tm_dir/tm_blk.sh"
        awk '/local _tm_ctrl_rc=0/{f=1} f{print} f && /refresh_status_cache/{getline; print; exit}' "$_am" > "$_tm_blk"
        printf '\t\t\t\t\t\tfi\n' >> "$_tm_blk"
        _tm_run() {
            apply_controller_role() { return 75; }
            eval "$(cat "$_tm_blk")"
            restore_default_standalone "auto"
        }
        _tm_run
        [ -f "$TEMP_MASTER_FLAG" ]
        grep -qx 'set mesh.temp_master_active=1' "$_tm_dir/uci.ops"
        { _ng_rc=0; grep -qx 'SA' "$_tm_dir/ev" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }

        # Gate R7-1 (P1.1 & P2.1): Both failover temp-master & direct-Internet promotion paths write flags ONLY on rc=0/75 (never on rc=1),
        #                           and controller) CLI handles rc=75 as committed success with deferred AdShield sync!
        for _case in "0:ok" "75:ok" "1:fail" "1w:fail"; do
            _irc="${_case%%:*}"; _exp="${_case#*:}"
            _c_rc=1; [ "$_irc" = "0" ] && _c_rc=0; [ "$_irc" = "75" ] && _c_rc=75
            _fd="$_tm_dir/g1_${_irc}"
            mkdir -p "$_fd"
            rm -f "$_fd/tm_flag" "$_fd/ctrl_ts" "$_fd/uci.ops" "$_fd/ev"
            # Failover temp-master block
            (
                TEMP_MASTER_FLAG="$_fd/tm_flag"; _tm_orig_b="aa:bb:cc:dd:ee:01"; now_s=200; _tm_ld="br-lan"
                log_mesh() { :; }
                _mesh_uci_apply_isolated() { cat "$2" >> "$_fd/uci.ops"; return 0; }
                _mesh_uci_get_committed() { echo "192.168.1.1"; }
                refresh_status_cache() { echo "ref" >> "$_fd/ev"; }
                arping() { :; }
                apply_controller_role() { return "$_c_rc"; }
                _tm_g1_fn() {
                    eval "$(cat "$_tm_blk")"
                    echo "fallthrough" >> "$_fd/ev"
                }
                _tm_g1_fn
            )
            if [ "$_exp" = "ok" ]; then
                [ -f "$_fd/tm_flag" ]
                grep -qx 'set mesh.temp_master_active=1' "$_fd/uci.ops"
                { _ng_rc=0; grep -qx 'fallthrough' "$_fd/ev" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            else
                [ ! -f "$_fd/tm_flag" ]
                [ ! -s "$_fd/uci.ops" ]
                grep -qx 'fallthrough' "$_fd/ev"
            fi
            # Direct-Internet promotion block
            _di_blk="$_fd/di_blk.sh"
            awk '/local _di_ctrl_rc=0/{f=1} f{print} f && /lua "\$WIFI_HELPER" publish/{getline; print; exit}' "$_am" | sed "s|/tmp/doanduy_mesh_ctrl_ts|$_fd/ctrl_ts|g" > "$_di_blk"
            _di_ret=0
            (
                TEMP_MASTER_FLAG="$_fd/tm_flag2"; _auto_entering_tm=1; _auto_omb="aa:bb:cc:dd:ee:02"; now_s=200
                WIFI_HELPER="$_fd/no_wh"
                log_mesh() { :; }
                _mesh_uci_apply_isolated() { cat "$2" >> "$_fd/uci_di.ops"; return 0; }
                refresh_status_cache() { echo "ref_di" >> "$_fd/ev_di"; }
                optimize_hw_offload() { echo "off" >> "$_fd/ev_di"; }
                _mesh_guard_mtk_wed_rps() { :; }
                _mesh_wops_begin() { echo ""; }
                configure_roaming_on_user_aps() { echo 0; }
                optimize_2g_channel() { echo 0; }
                apply_controller_role() { return "$_c_rc"; }
                _di_fn() {
                    eval "$(cat "$_di_blk")"
                    return 0
                }
                _di_fn
            ) || _di_ret=$?
            if [ "$_exp" = "ok" ]; then
                [ "$_di_ret" -eq 0 ]
                [ -f "$_fd/ctrl_ts" ]
                [ -f "$_fd/tm_flag2" ]
                grep -qx 'set mesh.temp_master_active=1' "$_fd/uci_di.ops"
            else
                [ "$_di_ret" -eq 1 ]
                [ ! -f "$_fd/ctrl_ts" ]
                [ ! -f "$_fd/tm_flag2" ]
                [ ! -s "$_fd/uci_di.ops" ]
            fi
        done
        # CLI controller) dispatcher with rc=75 AND an existing valid cache JSON (R8 P2.1)!
        eval "$(sed -n '/^_mesh_emit_status_json_deferred() {$/,/^}$/p' "$_am")"
        _cli_blk="$_tm_dir/cli_ctrl.sh"
        awk '/^\tcontroller\)$/{f=1; next} f && /^\t\t;;$/{exit} f{print}' "$_am" > "$_cli_blk"
        printf '{"role":"controller","ip":"192.168.1.1","ts":1700000000}\n' > "$_tm_dir/valid_cache.json"
        _cli_out=$(
            CACHE_FILE="$_tm_dir/valid_cache.json"
            MESH_OP_ID="op75"
            bump_action_epoch() { :; }
            run_locked() { return 75; }
            _mesh_uci_get_committed() { echo "192.168.1.1"; }
            _finish_mesh_op_atomic() { printf 'FIN:%s:%s:%s:%s\n' "$1" "$2" "$3" "$4" > "$_tm_dir/cli_fin.log"; }
            eval "$(cat "$_cli_blk")"
        )
        grep -qx 'FIN:op75:true:false:controller' "$_tm_dir/cli_fin.log"
        printf '%s' "$_cli_out" | grep -q '"role":"controller"'
        printf '%s' "$_cli_out" | grep -q '"ip":"192.168.1.1"'
        printf '%s' "$_cli_out" | grep -q '"success":true'
        printf '%s' "$_cli_out" | grep -q '"adshield_deferred":true'
        # CLI reconcile) + handle_reconcile_cmd in controller mode (R8 P2.2):
        #   - hard fail (rc=1) -> skips WIFI_HELPER publish, exits 1 with busy:false
        #   - rc=75 with valid cache -> exits 0 with adshield_deferred:true
        #   - lock busy (rc=11) -> exits 11 with busy:true
        _hrec_fn="$_tm_dir/hrec.sh"
        sed -n '/^handle_reconcile_cmd() {$/,/^}$/p' "$_am" > "$_hrec_fn"
        _rec_cli="$_tm_dir/cli_rec.sh"
        awk '/^\treconcile\)$/{f=1; next} f && /^\t\t;;$/{exit} f{print}' "$_am" > "$_rec_cli"
        _rec_f_out=""; _rec_f_rc=0; : > "$_tm_dir/rec_pub.log"
        : > "$_tm_dir/fake_wh.lua"
        _rec_f_out=$(
            CACHE_FILE="$_tm_dir/valid_cache.json"; WIFI_HELPER="$_tm_dir/fake_wh.lua"
            IDLE_FLAG_FILE="$_tm_dir/no_i"; SCAN_MISS_FILE="$_tm_dir/no_s"; NUDGE_DONE_FILE="$_tm_dir/no_n"; LOST_TS_FILE="$_tm_dir/no_l"; CTRL_LOST_TS_FILE="$_tm_dir/no_c"
            PAIR_WINDOW_SEC=600; MESH_UCI="doanduy_mesh"
            is_r1_lan_tunnel_active() { return 1; }
            ensure_mesh_uci() { :; }
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=controller; }
            _mesh_uci_get_committed() { echo 0; }
            start_pairing_window() { :; }
            apply_controller_role() { return 1; }
            refresh_status_cache() { :; }
            lua() { echo "PUB:$*" >> "$_tm_dir/rec_pub.log"; }
            bump_action_epoch() { :; }
            get_active_role() { echo controller; }
            . "$_hrec_fn"
            run_locked() { "$@"; }
            eval "$(cat "$_rec_cli")"
        ) || _rec_f_rc=$?
        [ "$_rec_f_rc" -eq 1 ]
        [ ! -s "$_tm_dir/rec_pub.log" ]
        printf '%s' "$_rec_f_out" | grep -q '"success":false'
        printf '%s' "$_rec_f_out" | grep -q '"busy":false'
        : > "$_tm_dir/rec_pub.log"
        _rec_75_out=$(
            CACHE_FILE="$_tm_dir/valid_cache.json"; WIFI_HELPER="$_tm_dir/fake_wh.lua"
            IDLE_FLAG_FILE="$_tm_dir/no_i"; SCAN_MISS_FILE="$_tm_dir/no_s"; NUDGE_DONE_FILE="$_tm_dir/no_n"; LOST_TS_FILE="$_tm_dir/no_l"; CTRL_LOST_TS_FILE="$_tm_dir/no_c"
            PAIR_WINDOW_SEC=600; MESH_UCI="doanduy_mesh"
            is_r1_lan_tunnel_active() { return 1; }
            ensure_mesh_uci() { :; }
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=controller; }
            _mesh_uci_get_committed() { echo 0; }
            start_pairing_window() { :; }
            apply_controller_role() { return 75; }
            refresh_status_cache() { :; }
            lua() { echo "PUB:$*" >> "$_tm_dir/rec_pub.log"; }
            bump_action_epoch() { :; }
            get_active_role() { echo controller; }
            . "$_hrec_fn"
            run_locked() { "$@"; }
            eval "$(cat "$_rec_cli")"
        )
        grep -q 'publish' "$_tm_dir/rec_pub.log"
        printf '%s' "$_rec_75_out" | grep -q '"success":true'
        printf '%s' "$_rec_75_out" | grep -q '"adshield_deferred":true'
        _rec_11_rc=0
        _rec_11_out=$(
            CACHE_FILE="$_tm_dir/valid_cache.json"
            bump_action_epoch() { :; }
            run_locked() { return 11; }
            eval "$(cat "$_rec_cli")"
        ) || _rec_11_rc=$?
        [ "$_rec_11_rc" -eq 11 ]
        printf '%s' "$_rec_11_out" | grep -q '"busy":true'
    )

    # Subtest G (Gate R7-2 / R8 P1.1): Incomplete role epoch MUST block readiness recovery;
    #                                  completed role epoch heals transient adshield_lan_ready failure on SAME epoch;
    #                                  stale epoch publish is rejected with rc=75 when a newer epoch supersedes it!
    (
        _gd="$_p273/subg"
        mkdir -p "$_gd/run" "$_gd/lock" "$_gd/etc" "$_gd/cfg" "$_gd/bin" "$_gd/dnsmasq.d" "$_gd/hosts"
        MESH_RUN_DIR="$_gd/run"
        NODE_WORKER_EPOCH_FILE="$MESH_RUN_DIR/auto_mesh_epoch"
        ADSHIELD_LAN_READY_FILE="$MESH_RUN_DIR/adshield_lan_ready"
        ADSHIELD_ROLE_COMPLETE_FILE="$MESH_RUN_DIR/adshield_role_complete"
        ADSHIELD_INTENT_LOCK="$_gd/lock/intent.lock"
        ADSHIELD_ROLE_COMPLETE_PENDING_FILE="$_gd/lock/role_complete_pending"
        MESH_ROLE_COMPLETE_RETRY_TRIES=0
        DOANDUY_ADSHIELD_INTENT_LOCK="$ADSHIELD_INTENT_LOCK"
        NODE_PAUSED_FLAG="$_gd/paused"
        NODE_SVC_MODE_FILE="$_gd/svc_mode"
        NODE_SVC_STATE_FILE="$_gd/saved_svc"
        WIRED_WAN_MARKER="$_gd/no_ww"
        UNMESH_FW_RELOAD_PENDING="$_gd/no_fw_pend"
        MESH_UCI="doanduy_mesh"
        printf '3\n' > "$NODE_WORKER_EPOCH_FILE"
        printf 'adshield=1\nadshield_restore_gen=mesh:3:g7:1:1\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
        printf '0\n' > "$_gd/etc/status"
        printf '0\n' > "$_gd/etc/family"
        : > "$_gd/etc/custom.conf"
        printf 'network.lan.device=br-lan\nnetwork.lan.ipaddr=192.168.1.1\ndhcp.@dnsmasq[0]=dnsmasq\ndhcp.@dnsmasq[0].port=53\n' > "$_gd/uci.state"
        printf 'doanduy_mesh.mesh.mesh_owned_lan=0\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=0\n' > "$_gd/cfg/doanduy_mesh"
        : > "$_gd/nft.state"
        cat > "$_gd/bin/ad_wrap_g7" << 'G7AD'
#!/bin/sh
ADSHIELD_HOSTS_DIR="$TEST_G7/hosts" ADSHIELD_CONF_DIR="$TEST_G7/dnsmasq.d" \
ADSHIELD_STATUS_FILE="$TEST_G7/etc/status" ADSHIELD_FAMILY_FILE="$TEST_G7/etc/family" \
ADSHIELD_CUSTOM_FILE="$TEST_G7/etc/custom.conf" ADSHIELD_RUN_DIR="$TEST_G7/run" \
ADSHIELD_NFT_FILE="$TEST_G7/run/adshield_nft.conf" ADSHIELD_DNAT_IP4_FILE="$TEST_G7/run/adshield_dnat_ip4" \
ADSHIELD_DNAT_IP6_FILE="$TEST_G7/run/adshield_dnat_ip6" ADSHIELD_REDIRECT_PORT_FILE="$TEST_G7/run/adshield_redirect_port" \
ADSHIELD_LOCK_FILE="$TEST_G7/lock/ad.lock" ADSHIELD_NO_PREFETCH=1 \
ADSHIELD_MESH_PAUSED_FILE="$TEST_G7/paused" ADSHIELD_MESH_SVC_MODE_FILE="$TEST_G7/svc_mode" \
ADSHIELD_MESH_SAVED_SVC_FILE="$TEST_G7/saved_svc" DOANDUY_ADSHIELD_INTENT_LOCK="$TEST_G7/lock/intent.lock" \
DOANDUY_UCI_CFG_DIR="$TEST_G7/cfg" DOANDUY_UCI_LOCK_DIR="$TEST_G7/lock" \
DOANDUY_DNSMASQ_LOCK="$TEST_G7/lock/dm.lock" DOANDUY_DNSMASQ_INIT="$TEST_G7/bin/dnsmasq_init" \
TEST_G7_NFT="$TEST_G7/nft.state" TEST_G7_UCI="$TEST_G7/uci.state" PATH="$TEST_G7/bin:$PATH" \
sh "$TEST_G7_REAL_AD" "$@"
G7AD
        cat > "$_gd/bin/ip" << 'G7IP'
#!/bin/sh
[ "$1" = "-4" ] && [ "$2" = "-o" ] && { echo "2: br-lan inet 192.168.1.1/24 scope global br-lan"; exit 0; }
exit 0
G7IP
        cat > "$_gd/bin/ubus" << 'G7UB'
#!/bin/sh
[ "$1" = "call" ] && [ "$2" = "network.interface.lan" ] && { echo '{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"192.168.1.1"}]}'; exit 0; }
exit 0
G7UB
        cat > "$_gd/bin/jsonfilter" << 'G7JF'
#!/bin/sh
_r=$(cat)
case "$*" in *"@.up"*) echo true ;; *"ipv4-address"*) echo 192.168.1.1 ;; esac
G7JF
        cat > "$_gd/bin/nft" << 'G7NF'
#!/bin/sh
if [ "$1" = "-c" ]; then [ -s "$3" ] && exit 0 || exit 1
elif [ "$1" = "-f" ]; then cp "$2" "$TEST_G7_NFT"; exit 0
elif [ "$1" = "delete" ]; then : > "$TEST_G7_NFT"; exit 0
elif [ "$1" = "list" ] && [ "$2" = "tables" ]; then [ -s "$TEST_G7_NFT" ] && echo "table inet adshield"; exit 0
elif [ "$1" = "-n" ] || [ "$1" = "list" ]; then [ -s "$TEST_G7_NFT" ] && cat "$TEST_G7_NFT" && exit 0 || exit 1
fi
exit 0
G7NF
        cat > "$_gd/bin/nslookup" << 'G7NS'
#!/bin/sh
exit 0
G7NS
        cat > "$_gd/bin/dnsmasq_init" << 'G7DM'
#!/bin/sh
exit 0
G7DM
        cat > "$_gd/bin/uci" << 'G7UC'
#!/bin/sh
_cd=""
while [ $# -gt 0 ]; do
    case "$1" in -c) _cd="$2"; shift 2 ;; -t) shift 2 ;; -q|-X) shift ;; *) break ;; esac
done
c="$1"; shift; _sf="$TEST_G7_UCI"; _pp=""
if [ -n "$_cd" ] && [ -n "${1:-}" ]; then
    _pk="${1%%.*}"; [ -r "${_cd}/${_pk}" ] && { _sf="${_cd}/${_pk}"; _pp="$_pk"; }
fi
case "$c" in
    get) _k="$1"; [ -n "$_pp" ] && _k="doanduy_mesh.${_k#*.}"; awk -v k="$_k" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); f=1; exit } END { exit(f ? 0 : 1) }' "$_sf" 2>/dev/null ;;
    show) cat "$_sf" 2>/dev/null ;;
esac
G7UC
        chmod +x "$_gd/bin/"*
        sed -e "s|/usr/bin/adshield|$_gd/bin/ad_wrap_g7|g" -e "s|/etc/config/adshield_status|$_gd/etc/status|g" -e 's|\[ -x /usr/bin/adshield \]|true|g' << EOF_G7F > "$_gd/fn_g7.sh"
$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")
$(sed -n '/^_bump_role_epoch() {$/,/^}$/p' "$_am")
$(sed -n '/^_mesh_record_pending_role_complete() {$/,/^}$/p' "$_am")
$(sed -n '/^_mesh_mark_role_epoch_complete() {$/,/^}$/p' "$_am")
$(sed -n '/^_mesh_spawn_role_complete_retry() {$/,/^}$/p' "$_am")
$(sed -n '/^_mesh_publish_adshield_lan_ready() {$/,/^}$/p' "$_am")
$(sed -n '/^_mesh_finalize_adshield_after_lan_ready() {$/,/^}$/p' "$_am")
$(sed -n '/^_mesh_recover_adshield_readiness_if_needed() {$/,/^}$/p' "$_am")
EOF_G7F
        sed -i "s|/usr/bin/adshield|$_gd/bin/ad_wrap_g7|g; s|/etc/config/adshield_status|$_gd/etc/status|g" "$_gd/fn_g7.sh"
        TEST_G7="$_gd"; TEST_G7_REAL_AD="$PWD/luci-app-doanduy-modem/root/usr/bin/adshield"
        export TEST_G7 TEST_G7_REAL_AD
        get_active_role() { echo "controller"; }
        _mesh_uci_get_committed() {
            case "$1.$2" in
                network.lan.ipaddr) echo "192.168.1.1" ;;
                doanduy_mesh.mesh.lan_reload_pending|doanduy_mesh.mesh.dhcp_restore_pending) echo "0" ;;
                *) echo "" ;;
            esac
        }
        _verify_brlan_has_ip() { return 0; }
        . "$_gd/fn_g7.sh"
        # Negative (R8 P1.1): Uncompleted epoch 3 (role_complete absent or stale 2, no pending) MUST refuse recovery!
        if _mesh_recover_adshield_readiness_if_needed >/dev/null 2>&1; then exit 1; fi
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ "$(cat "$_gd/etc/status")" = "0" ]
        printf '2\n' > "$ADSHIELD_ROLE_COMPLETE_FILE"
        if _mesh_recover_adshield_readiness_if_needed >/dev/null 2>&1; then exit 1; fi
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        rm -f "$ADSHIELD_ROLE_COMPLETE_FILE"
        # Compound failure (R9 / R8 P1.3): BOTH role_complete AND adshield_lan_ready fail on completed epoch 3 ->
        # _mesh_spawn_role_complete_retry persists pending=3; after storage recovers, _mesh_recover_adshield_readiness_if_needed heals epoch 3!
        mkdir -p "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        if _mesh_mark_role_epoch_complete "3" >/dev/null 2>&1; then exit 1; fi
        if _mesh_publish_adshield_lan_ready "192.168.1.1" "3" >/dev/null 2>&1; then exit 1; fi
        _mesh_spawn_role_complete_retry "192.168.1.1" "3"
        [ "$(cat "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE")" = "3" ]
        [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ "$(cat "$_gd/etc/status")" = "0" ]
        rmdir "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        # Epoch is still 3 AND pending=3 -> recovery promotes role_complete=3, clears pending, publishes 3|192.168.1.1, and restores via real adshield!
        _mesh_recover_adshield_readiness_if_needed
        [ "$(cat "$ADSHIELD_ROLE_COMPLETE_FILE")" = "3" ]
        [ ! -e "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE" ]
        [ "$(cat "$ADSHIELD_LAN_READY_FILE")" = "3|192.168.1.1" ]
        [ ! -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ "$(cat "$_gd/etc/status")" = "1" ]
        grep -Fq 'dnat ip to 192.168.1.1:53' "$_gd/nft.state"
        # Superseding epoch 4 via _bump_role_epoch clears complete/pending/ready and rejects stale epoch 3 with rc=75!
        printf '3\n' > "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE"
        _ep4=$(_bump_role_epoch)
        [ "$_ep4" = "4" ]
        [ ! -e "$ADSHIELD_ROLE_COMPLETE_FILE" ]
        [ ! -e "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE" ]
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        _sup_rc=0
        _mesh_publish_adshield_lan_ready "192.168.1.1" "3" >/dev/null 2>&1 || _sup_rc=$?
        [ "$_sup_rc" -eq 75 ]
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        # R10: Real asynchronous retry worker heals pending epoch 3 WITHOUT manual recovery call!
        printf '3\n' > "$NODE_WORKER_EPOCH_FILE"
        printf 'adshield=1\nadshield_restore_gen=mesh:3:g7a:1:1\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
        printf '0\n' > "$_gd/etc/status"
        : > "$_gd/nft.state"
        mkdir -p "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        MESH_ROLE_COMPLETE_RETRY_TRIES=4 MESH_ROLE_COMPLETE_RETRY_SLEEP=1 _mesh_spawn_role_complete_retry "192.168.1.1" "3"
        [ "$(cat "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE")" = "3" ]
        rmdir "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        _aw=0
        while [ "$_aw" -lt 25 ] && [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]; do
            sleep 0.2 2>/dev/null || sleep 1
            _aw=$((_aw + 1))
        done
        [ "$(cat "$ADSHIELD_ROLE_COMPLETE_FILE" 2>/dev/null || true)" = "3" ]
        [ ! -e "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE" ]
        [ "$(cat "$ADSHIELD_LAN_READY_FILE" 2>/dev/null || true)" = "3|192.168.1.1" ]
        [ ! -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ "$(cat "$_gd/etc/status")" = "1" ]
        grep -Fq 'dnat ip to 192.168.1.1:53' "$_gd/nft.state"
        # R10: Real asynchronous retry worker cancels cleanly when superseded by epoch 4!
        printf 'adshield=1\nadshield_restore_gen=mesh:3:g7c:1:2\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
        printf '0\n' > "$_gd/etc/status"
        : > "$_gd/nft.state"
        rm -f "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        mkdir -p "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        MESH_ROLE_COMPLETE_RETRY_TRIES=3 MESH_ROLE_COMPLETE_RETRY_SLEEP=1 _mesh_spawn_role_complete_retry "192.168.1.1" "3"
        rmdir "$ADSHIELD_ROLE_COMPLETE_FILE" "$ADSHIELD_LAN_READY_FILE"
        _ep4c=$(_bump_role_epoch)
        [ "$_ep4c" = "4" ]
        sleep 2
        [ ! -e "$ADSHIELD_ROLE_COMPLETE_FILE" ]
        [ ! -e "$ADSHIELD_ROLE_COMPLETE_PENDING_FILE" ]
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ "$(cat "$_gd/etc/status")" = "0" ]
        [ ! -s "$_gd/nft.state" ]
    )

    # Subtest H (Gate R7-3 / P1.3): _mesh_wops_commit failure in BOTH apply_controller_role and restore_default_standalone
    #                               aborts with rc=1 BEFORE publishing adshield_lan_ready or restoring AdShield!
    (
        _hd="$_p273/subh"
        mkdir -p "$_hd"
        NODE_SVC_STATE_FILE="$_hd/saved_svc"
        ADSHIELD_LAN_READY_FILE="$_hd/adshield_lan_ready"
        printf 'adshield=1\n' > "${NODE_SVC_STATE_FILE}.adshield_restore"
        : > "$_hd/ad.log"
        : > "$_hd/wops.log"
        # 3a. apply_controller_role with mesh_sta present (wifi_changed=1) & failing _mesh_wops_commit
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; CFG_KEY="TestStrongKey#2026"; CFG_SSID="DOANDUY_MESH"; RESCUE_IP="192.168.1.254"; LOST_TS_FILE="$_hd/no_lost"
            _mesh_finalize_adshield_after_lan_ready() { echo "FIN_CTRL:$*" >> "$_hd/ad.log"; touch "$ADSHIELD_LAN_READY_FILE"; return 0; }
            _bump_role_epoch() { echo 5; }
            _mesh_teardown_l2_tunnels() { :; }
            _mesh_teardown_node_donor_uplink() { :; }
            stop_mesh_udp_relay() { :; }
            _is_uci_bool_true() { return 1; }
            _make_secret_tmp() { mktemp "$_hd/sec.XXXXXX"; }
            sync_node_services() { :; }
            get_mesh_cfg() { CFG_KEY="TestStrongKey#2026"; CFG_SSID="DOANDUY_MESH"; }
            is_shared_default_key() { return 1; }
            _mesh_ensure_ctrl_bh_net() { :; }
            release_wired_wan_uplink() { :; }
            set_bridge_stp_prio() { :; }
            get_best_mesh_radio() { echo radio1; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    dhcp.lan.ignore) echo "0" ;;
                    wireless.mesh_sta) echo "wifi-iface" ;;
                    *) echo "" ;;
                esac
            }
            uci() { echo 0; }
            is_mwan_lan_managed() { return 1; }
            _is_mesh_owned_lan_rescue() { return 1; }
            _mesh_uci_apply_isolated() { return 0; }
            _verify_brlan_has_ip() { return 0; }
            with_dnsmasq_lock() { return 0; }
            with_mesh_cfg_lock() { return 0; }
            _mesh_wops_begin() { echo "$_hd/wops"; }
            _mesh_wops_emit() { echo "$1" >> "$_hd/wops"; }
            _mesh_wops_commit() { echo "WOPS_FAIL_CTRL" >> "$_hd/wops.log"; return 1; }
            maximize_mesh_radio_perf() { echo 0; }
            maximize_all_5g_radios() { echo 0; }
            restore_paused_user_aps() { echo 0; }
            configure_roaming_on_user_aps() { echo 0; }
            optimize_2g_channel() { echo 0; }
            optimize_hw_offload() { :; }
            _get_lan_l3_device() { echo br-lan; }
            flush_secondary_node_ips() { :; }
            ip() { :; }
            dnsmasq_ctl_locked() { return 0; }
            arping() { :; }
            log_mesh() { :; }
            printf '#!/bin/sh\nexit 0\n' > "$_hd/mock_net_ok"; chmod +x "$_hd/mock_net_ok"
            sed -n '/^apply_controller_role() {$/,/^}$/p' "$_am" | sed -e "s|/etc/init.d/network|$_hd/mock_net_ok|g" -e "s|/tmp/doanduy_mesh_tier_depth|$_hd/td|g" > "$_hd/fn_ctrl_h.sh"
            . "$_hd/fn_ctrl_h.sh"
            _hc=0; apply_controller_role >/dev/null 2>&1 || _hc=$?
            [ "$_hc" -eq 1 ]
        )
        grep -qx 'WOPS_FAIL_CTRL' "$_hd/wops.log"
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ ! -s "$_hd/ad.log" ]
        # 3b. restore_default_standalone with mesh_sta present (wifi_changed=1) & failing _mesh_wops_commit
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            UNMESH_FW_RELOAD_PENDING="$_hd/no_fw_pend"; AP_ROAM_SNAP_FILE="$_hd/no_roam"
            NODE_PAUSED_FLAG="$_hd/no_paused"; NODE_SVC_MODE_FILE="$_hd/no_svc_mode"; WIRED_WAN_MARKER="$_hd/no_ww"
            IDLE_FLAG_FILE="$_hd/no_idle"; CTRL_DORMANT_FLAG="$_hd/no_dorm"; PAIR_UNTIL_FILE="$_hd/no_pair"; HAD_PEER_FILE="$_hd/no_had"
            is_r1_lan_tunnel_active() { return 1; }
            _bump_role_epoch() { echo 6; }
            _mesh_finalize_adshield_after_lan_ready() { echo "FIN_SA:$*" >> "$_hd/ad.log"; touch "$ADSHIELD_LAN_READY_FILE"; return 0; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    wireless.mesh_sta) echo "wifi-iface" ;;
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    network.lan.netmask) echo "255.255.255.0" ;;
                    doanduy_mesh.mesh.lan_reload_pending|doanduy_mesh.mesh.dhcp_restore_pending|doanduy_mesh.mesh.mesh_owned_lan|doanduy_mesh.mesh.pre_mesh_dhcp_saved) echo "0" ;;
                    *) echo "" ;;
                esac
            }
            _mesh_uci_apply_isolated() { return 0; }
            _mesh_teardown_l2_tunnels() { :; }
            _mesh_teardown_ctrl_donor_peers() { :; }
            _mesh_teardown_node_donor_uplink() { :; }
            stop_mesh_udp_relay() { :; }
            _is_uci_bool_true() { return 1; }
            _make_secret_tmp() { mktemp "$_hd/sec.XXXXXX"; }
            _mesh_can_teardown_ctrl_bh() { return 1; }
            _mesh_has_ctrl_fw_residual() { return 1; }
            _mesh_has_node_fw_residual() { return 1; }
            _mesh_wops_begin() { echo "$_hd/wops_sa"; }
            _mesh_wops_emit() { echo "$1" >> "$_hd/wops_sa"; }
            _mesh_wops_commit() { echo "WOPS_FAIL_SA" >> "$_hd/wops.log"; return 1; }
            release_wired_wan_uplink() { return 0; }
            sync_node_services() { return 0; }
            restore_paused_user_aps() { echo 0; }
            _verify_brlan_has_ip() { return 0; }
            _get_lan_l3_device() { echo br-lan; }
            flush_secondary_node_ips() { :; }
            dnsmasq_ctl_locked() { return 0; }
            with_dnsmasq_lock() { return 0; }
            _mesh_kick_stale_ap_clients() { :; }
            _try_finalize_pending_ops() { :; }
            safe_wifi_reload() { :; }
            log_mesh() { :; }
            sed -n '/^restore_default_standalone() {$/,/^}$/p' "$_am" > "$_hd/fn_sa_h.sh"
            . "$_hd/fn_sa_h.sh"
            _hs=0; restore_default_standalone "auto" >/dev/null 2>&1 || _hs=$?
            [ "$_hs" -eq 1 ]
        )
        grep -qx 'WOPS_FAIL_SA' "$_hd/wops.log"
        [ ! -e "$ADSHIELD_LAN_READY_FILE" ]
        [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]
        [ ! -s "$_hd/ad.log" ]
        # 3c. Full reconcile_once disabled AND idle paths with failing _mesh_wops_commit (R8 P1.1):
        #     even though get_active_role returns "standalone", reconcile_once MUST propagate rc=1 and NEVER run recovery/AdShield!
        for _rmode in disabled idle; do
            _rd="$_hd/ro_${_rmode}"
            mkdir -p "$_rd"
            printf 'adshield=1\n' > "$_rd/saved_svc.adshield_restore"
            : > "$_rd/ad.log"
            : > "$_rd/wops.log"
            _ro_rc=0
            (
                set +u
                _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
                MESH_UCI="doanduy_mesh"
                DOANDUY_MESH_TEST_SKIP_KERNEL=1
                ACTION_EPOCH_FILE="$_rd/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
                NODE_WORKER_EPOCH_FILE="$_rd/role_ep"; echo 0 > "$NODE_WORKER_EPOCH_FILE"
                ADSHIELD_LAN_READY_FILE="$_rd/adshield_lan_ready"
                ADSHIELD_ROLE_COMPLETE_FILE="$_rd/adshield_role_complete"
                ADSHIELD_INTENT_LOCK="$_rd/intent.lock"
                ADSHIELD_ROLE_COMPLETE_PENDING_FILE="$_rd/role_complete_pending"
                DOANDUY_ADSHIELD_INTENT_LOCK="$ADSHIELD_INTENT_LOCK"
                NODE_SVC_STATE_FILE="$_rd/saved_svc"
                UNMESH_FW_RELOAD_PENDING="$_rd/no_fw_pend"; AP_ROAM_SNAP_FILE="$_rd/no_roam"
                NODE_PAUSED_FLAG="$_rd/no_paused"; NODE_SVC_MODE_FILE="$_rd/no_svc_mode"; WIRED_WAN_MARKER="$_rd/no_ww"
                IDLE_FLAG_FILE="$_rd/idle_flag"; CTRL_DORMANT_FLAG="$_rd/no_dorm"; PAIR_UNTIL_FILE="$_rd/no_pair"; HAD_PEER_FILE="$_rd/no_had"
                SCAN_MISS_FILE="$_rd/no_sm"; DIRECT_OK_STREAK_FILE="$_rd/no_ds"; NUDGE_DONE_FILE="$_rd/no_nd"; LOST_TS_FILE="$_rd/no_lt"
                if [ "$_rmode" = "idle" ]; then
                    touch "$IDLE_FLAG_FILE"
                    get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=auto; CFG_ALWAYS_ON=0; }
                else
                    get_mesh_cfg() { CFG_ENABLED=0; CFG_MODE=standalone; CFG_ALWAYS_ON=0; }
                fi
                is_r1_lan_tunnel_active() { return 1; }
                is_epoch_current() { return 0; }
                is_mesh_lan_owned() { return 1; }
                _mesh_uci_get_committed() {
                    case "$1.$2" in
                        wireless.mesh_sta) echo "wifi-iface" ;;
                        network.lan.ipaddr) echo "192.168.1.1" ;;
                        network.lan.netmask) echo "255.255.255.0" ;;
                        doanduy_mesh.mesh.lan_reload_pending|doanduy_mesh.mesh.dhcp_restore_pending|doanduy_mesh.mesh.mesh_owned_lan|doanduy_mesh.mesh.pre_mesh_dhcp_saved) echo "0" ;;
                        *) echo "" ;;
                    esac
                }
                _mesh_uci_apply_isolated() { return 0; }
                _mesh_teardown_l2_tunnels() { :; }
                _mesh_teardown_ctrl_donor_peers() { :; }
                _mesh_teardown_node_donor_uplink() { :; }
                stop_mesh_udp_relay() { :; }
                _is_uci_bool_true() { return 1; }
                _make_secret_tmp() { mktemp "$_rd/sec.XXXXXX"; }
                _mesh_can_teardown_ctrl_bh() { return 1; }
                _mesh_has_ctrl_fw_residual() { return 1; }
                _mesh_has_node_fw_residual() { return 1; }
                _mesh_wops_begin() { echo "$_rd/wops_ro"; }
                _mesh_wops_emit() { echo "$1" >> "$_rd/wops_ro"; }
                _mesh_wops_commit() { echo "WOPS_FAIL_RO_${_rmode}" >> "$_rd/wops.log"; return 1; }
                release_wired_wan_uplink() { return 0; }
                sync_node_services() { return 0; }
                restore_paused_user_aps() { echo 0; }
                _verify_brlan_has_ip() { return 0; }
                _get_lan_l3_device() { echo br-lan; }
                flush_secondary_node_ips() { :; }
                dnsmasq_ctl_locked() { return 0; }
                with_dnsmasq_lock() { return 0; }
                _mesh_kick_stale_ap_clients() { :; }
                _try_finalize_pending_ops() { :; }
                safe_wifi_reload() { :; }
                refresh_status_cache() { :; }
                log_mesh() { :; }
                uci() { echo ""; }
                _mesh_finalize_adshield_after_lan_ready() { echo "FIN_RO_${_rmode}" >> "$_rd/ad.log"; return 0; }
                eval "$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")"
                eval "$(sed -n '/^_bump_role_epoch() {$/,/^}$/p' "$_am")"
                eval "$(sed -n '/^_mesh_mark_role_epoch_complete() {$/,/^}$/p' "$_am")"
                eval "$(sed -n '/^_mesh_recover_adshield_readiness_if_needed() {$/,/^}$/p' "$_am")"
                eval "$(sed -n '/^get_active_role() {$/,/^}$/p' "$_am")"
                eval "$(sed -n '/^restore_default_standalone() {$/,/^}$/p' "$_am")"
                eval "$(sed -n '/^reconcile_once() {$/,/^}$/p' "$_am")"
                reconcile_once
            ) || _ro_rc=$?
            [ "$_ro_rc" -eq 1 ]
            grep -qx "WOPS_FAIL_RO_${_rmode}" "$_rd/wops.log"
            [ ! -e "$_rd/adshield_role_complete" ]
            [ ! -e "$_rd/adshield_lan_ready" ]
            [ -f "$_rd/saved_svc.adshield_restore" ]
            [ ! -s "$_rd/ad.log" ]
        done
        # 3d. Simulated reboot after failed standalone wireless commit (R9 / R8 P1.1):
        #     volatile /var/run/doanduy/* is wiped while committed doanduy_mesh says enabled=0/standalone,
        #     persistent .adshield_restore=1 remains, and committed wireless.mesh_sta is still active.
        #     Real 96-doanduy-adshield -> real adshield MUST defer until mesh_sta is cleared!
        _rb="$_hd/ro_reboot"
        mkdir -p "$_rb/run" "$_rb/lock" "$_rb/etc" "$_rb/cfg" "$_rb/bin" "$_rb/dnsmasq.d" "$_rb/hosts"
        printf 'adshield=1\n' > "$_rb/saved_svc.adshield_restore"
        printf '0\n' > "$_rb/etc/status"
        printf '0\n' > "$_rb/etc/family"
        : > "$_rb/etc/custom.conf"
        : > "$_rb/nft.state"
        printf 'doanduy_mesh.mesh.enabled=0\ndoanduy_mesh.mesh.mode=standalone\n' > "$_rb/cfg/doanduy_mesh"
        printf 'wireless.mesh_sta=wifi-iface\nwireless.mesh_sta.mode=sta\n' > "$_rb/cfg/wireless"
        printf 'network.lan.device=br-lan\nnetwork.lan.ipaddr=192.168.1.1\n' > "$_rb/cfg/network"
        printf 'dhcp.@dnsmasq[0]=dnsmasq\ndhcp.@dnsmasq[0].port=53\n' > "$_rb/cfg/dhcp"
        printf 'config defaults\n' > "$_rb/cfg/firewall"
        cat > "$_rb/bin/ip" << 'RBIP'
#!/bin/sh
[ "$1" = "-4" ] && [ "$2" = "-o" ] && { echo "2: br-lan inet 192.168.1.1/24 scope global br-lan"; exit 0; }
exit 0
RBIP
        cat > "$_rb/bin/ubus" << 'RBUB'
#!/bin/sh
[ "$1" = "call" ] && [ "$2" = "network.interface.lan" ] && { echo '{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"192.168.1.1"}]}'; exit 0; }
exit 0
RBUB
        cat > "$_rb/bin/jsonfilter" << 'RBJF'
#!/bin/sh
_r=$(cat)
case "$*" in *"@.up"*) echo true ;; *"ipv4-address"*) echo 192.168.1.1 ;; *"active"*) printf '%s' "$_r" | sed -n 's/.*"active":\([0-9]*\).*/\1/p' ;; *"dns_hijack"*) printf '%s' "$_r" | sed -n 's/.*"dns_hijack":\([0-9]*\).*/\1/p' ;; esac
RBJF
        cat > "$_rb/bin/nft" << 'RBNF'
#!/bin/sh
if [ "$1" = "-c" ]; then [ -s "$3" ] && exit 0 || exit 1
elif [ "$1" = "-f" ]; then cp "$2" "$TEST_RB_NFT"; exit 0
elif [ "$1" = "delete" ]; then : > "$TEST_RB_NFT"; exit 0
elif [ "$1" = "list" ] && [ "$2" = "tables" ]; then [ -s "$TEST_RB_NFT" ] && echo "table inet adshield"; exit 0
elif [ "$1" = "-n" ] || [ "$1" = "list" ]; then [ -s "$TEST_RB_NFT" ] && cat "$TEST_RB_NFT" && exit 0 || exit 1
fi
exit 0
RBNF
        cat > "$_rb/bin/nslookup" << 'RBNS'
#!/bin/sh
exit 0
RBNS
        cat > "$_rb/bin/dnsmasq_init" << 'RBDM'
#!/bin/sh
exit 0
RBDM
        cat > "$_rb/bin/uci" << 'RBUC'
#!/bin/sh
_cd=""
while [ $# -gt 0 ]; do
    case "$1" in -c) _cd="$2"; shift 2 ;; -t) shift 2 ;; -q|-X) shift ;; *) break ;; esac
done
c="${1:-}"; shift 2>/dev/null || true
_pk="${1%%.*}"
_sf=""
if [ -n "$_cd" ] && [ -n "$_pk" ] && [ -r "${_cd}/${_pk}" ]; then
    _sf="${_cd}/${_pk}"
elif [ -n "$_pk" ] && [ -r "${TEST_RB_CFG}/${_pk}" ]; then
    _sf="${TEST_RB_CFG}/${_pk}"
fi
case "$c" in
    get)
        [ -n "$_sf" ] || exit 1
        # Normalize temp __tx_<pkg>_<pid>.<opt> back to real <pkg>.<opt> inside file
        awk -v k="$1" '
            BEGIN {
                k2 = k
                if (match(k2, /^__tx_[a-z0-9_]+_[0-9]+\./)) {
                    pfx = substr(k2, 6, RLENGTH - 6)
                    sub(/_[0-9]+$/, "", pfx)
                    k2 = pfx "." substr(k2, RLENGTH + 1)
                }
            }
            index($0, k "=") == 1 { print substr($0, length(k) + 2); f=1; exit }
            index($0, k2 "=") == 1 { print substr($0, length(k2) + 2); f=1; exit }
            END { exit(f ? 0 : 1) }
        ' "$_sf" 2>/dev/null ;;
    show)
        if [ -z "$_pk" ]; then cat "$TEST_RB_CFG"/* 2>/dev/null; exit 0; fi
        [ -n "$_sf" ] || exit 1
        cat "$_sf" 2>/dev/null ;;
    *) exit 0 ;;
esac
RBUC
        cat > "$_rb/bin/ad_wrap_rb" << 'RBAD'
#!/bin/sh
ADSHIELD_HOSTS_DIR="$TEST_RB/hosts" ADSHIELD_CONF_DIR="$TEST_RB/dnsmasq.d" \
ADSHIELD_STATUS_FILE="$TEST_RB/etc/status" ADSHIELD_FAMILY_FILE="$TEST_RB/etc/family" \
ADSHIELD_CUSTOM_FILE="$TEST_RB/etc/custom.conf" ADSHIELD_RUN_DIR="$TEST_RB/run" \
ADSHIELD_NFT_FILE="$TEST_RB/run/adshield_nft.conf" ADSHIELD_DNAT_IP4_FILE="$TEST_RB/run/adshield_dnat_ip4" \
ADSHIELD_DNAT_IP6_FILE="$TEST_RB/run/adshield_dnat_ip6" ADSHIELD_REDIRECT_PORT_FILE="$TEST_RB/run/adshield_redirect_port" \
ADSHIELD_LOCK_FILE="$TEST_RB/lock/ad.lock" ADSHIELD_NO_PREFETCH=1 \
ADSHIELD_MESH_PAUSED_FILE="$TEST_RB/paused" ADSHIELD_MESH_SVC_MODE_FILE="$TEST_RB/svc_mode" \
ADSHIELD_MESH_SAVED_SVC_FILE="$TEST_RB/saved_svc" \
ADSHIELD_WIRED_WAN_MARKER="$TEST_RB/wired_wan" ADSHIELD_UNMESH_FW_PENDING="$TEST_RB/fw_pend" \
ADSHIELD_AP_ROAM_SNAP_FILE="$TEST_RB/roam_snap" ADSHIELD_PAUSED_APS_FILE="$TEST_RB/paused_aps" \
DOANDUY_ADSHIELD_INTENT_LOCK="$TEST_RB/lock/intent.lock" DOANDUY_UCI_CFG_DIR="$TEST_RB/cfg" \
DOANDUY_UCI_LOCK_DIR="$TEST_RB/lock" DOANDUY_DNSMASQ_LOCK="$TEST_RB/lock/dm.lock" \
DOANDUY_DNSMASQ_INIT="$TEST_RB/bin/dnsmasq_init" \
DOANDUY_CRONTAB_FILE="$TEST_RB/cron.root" DOANDUY_CRONTAB_LOCK="$TEST_RB/lock/cron.lock" \
TEST_RB_NFT="$TEST_RB/nft.state" \
TEST_RB_CFG="$TEST_RB/cfg" PATH="$TEST_RB/bin:$PATH" sh "$TEST_RB_REAL_AD" "$@"
RBAD
        chmod +x "$_rb/bin/"*
        # 1) Volatile run dir empty (post-reboot) + committed wireless.mesh_sta still present -> MUST DEFER!
        ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 ADSHIELD_HP_MAX_TRIES=1 \
            ADSHIELD_BIN="$_rb/bin/ad_wrap_rb" ADSHIELD_STATUS_FILE="$_rb/etc/status" \
            ADSHIELD_MESH_SAVED_SVC_FILE="$_rb/saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_rb/paused" \
            ADSHIELD_MESH_SVC_MODE_FILE="$_rb/svc_mode" ADSHIELD_RUN_DIR="$_rb/run" \
            TEST_RB="$_rb" TEST_RB_REAL_AD="$PWD/luci-app-doanduy-modem/root/usr/bin/adshield" \
            PATH="$_rb/bin:$PATH" sh "luci-app-doanduy-modem/root/etc/hotplug.d/iface/96-doanduy-adshield"
        [ -f "$_rb/saved_svc.adshield_restore" ]
        [ "$(cat "$_rb/etc/status")" = "0" ]
        [ ! -s "$_rb/nft.state" ]
        # 2) Clear residual wireless.mesh_sta and re-run real hotplug -> restores cleanly!
        : > "$_rb/cfg/wireless"
        rm -f "$_rb/run/adshield_hp.pending" "$_rb/run/adshield_hp.retry" "$_rb/run/adshield_hp.lock"
        ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 ADSHIELD_HP_MAX_TRIES=1 \
            ADSHIELD_BIN="$_rb/bin/ad_wrap_rb" ADSHIELD_STATUS_FILE="$_rb/etc/status" \
            ADSHIELD_MESH_SAVED_SVC_FILE="$_rb/saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_rb/paused" \
            ADSHIELD_MESH_SVC_MODE_FILE="$_rb/svc_mode" ADSHIELD_RUN_DIR="$_rb/run" \
            TEST_RB="$_rb" TEST_RB_REAL_AD="$PWD/luci-app-doanduy-modem/root/usr/bin/adshield" \
            PATH="$_rb/bin:$PATH" sh "luci-app-doanduy-modem/root/etc/hotplug.d/iface/96-doanduy-adshield"
        [ ! -f "$_rb/saved_svc.adshield_restore" ]
        [ "$(cat "$_rb/etc/status")" = "1" ]
        grep -Fq 'dnat ip to 192.168.1.1:53' "$_rb/nft.state"
        # 3e. R10 / P1.1: Standalone teardown still rejects roam_snap; Temporary-Master reboot with empty volatile run/,
        #     legitimate roam_snap, temp_master_active=1, active mesh_backhaul_ap, and healthy WAN rehydrates ownership,
        #     probes original master immediately (even at now_s=12), establishes fresh epoch 1 + proof + readiness, and restores AdShield!
        _tmr="$_hd/ro_tm_reboot"
        mkdir -p "$_tmr/run" "$_tmr/lock" "$_tmr/etc" "$_tmr/cfg" "$_tmr/bin" "$_tmr/dnsmasq.d" "$_tmr/hosts"
        cp -p "$_rb/bin/"* "$_tmr/bin/"
        printf 'adshield=1\n' > "$_tmr/saved_svc.adshield_restore"
        printf '0\n' > "$_tmr/etc/status"
        printf '0\n' > "$_tmr/etc/family"
        : > "$_tmr/etc/custom.conf"
        : > "$_tmr/nft.state"
        printf 'wifi-iface|ra0|ieee80211r|0\n' > "$_tmr/roam_snap"
        printf 'network.lan.device=br-lan\nnetwork.lan.ipaddr=192.168.1.1\n' > "$_tmr/cfg/network"
        printf 'dhcp.@dnsmasq[0]=dnsmasq\ndhcp.@dnsmasq[0].port=53\n' > "$_tmr/cfg/dhcp"
        printf 'config defaults\n' > "$_tmr/cfg/firewall"
        # First confirm standalone teardown STILL rejects roam_snap via real 96-doanduy-adshield!
        printf 'doanduy_mesh.mesh.enabled=0\ndoanduy_mesh.mesh.mode=standalone\n' > "$_tmr/cfg/doanduy_mesh"
        : > "$_tmr/cfg/wireless"
        cat > "$_tmr/bin/ad_wrap_tmr" << 'TMRAD'
#!/bin/sh
ADSHIELD_HOSTS_DIR="$TEST_RB/hosts" ADSHIELD_CONF_DIR="$TEST_RB/dnsmasq.d" \
ADSHIELD_STATUS_FILE="$TEST_RB/etc/status" ADSHIELD_FAMILY_FILE="$TEST_RB/etc/family" \
ADSHIELD_CUSTOM_FILE="$TEST_RB/etc/custom.conf" ADSHIELD_RUN_DIR="$TEST_RB/run" \
ADSHIELD_NFT_FILE="$TEST_RB/run/adshield_nft.conf" ADSHIELD_DNAT_IP4_FILE="$TEST_RB/run/adshield_dnat_ip4" \
ADSHIELD_DNAT_IP6_FILE="$TEST_RB/run/adshield_dnat_ip6" ADSHIELD_REDIRECT_PORT_FILE="$TEST_RB/run/adshield_redirect_port" \
ADSHIELD_LOCK_FILE="$TEST_RB/lock/ad.lock" ADSHIELD_NO_PREFETCH=1 \
ADSHIELD_MESH_PAUSED_FILE="$TEST_RB/paused" ADSHIELD_MESH_SVC_MODE_FILE="$TEST_RB/svc_mode" \
ADSHIELD_MESH_SAVED_SVC_FILE="$TEST_RB/saved_svc" \
ADSHIELD_WIRED_WAN_MARKER="$TEST_RB/wired_wan" ADSHIELD_UNMESH_FW_PENDING="$TEST_RB/fw_pend" \
ADSHIELD_AP_ROAM_SNAP_FILE="$TEST_RB/roam_snap" ADSHIELD_PAUSED_APS_FILE="$TEST_RB/paused_aps" \
DOANDUY_ADSHIELD_INTENT_LOCK="$TEST_RB/lock/intent.lock" DOANDUY_UCI_CFG_DIR="$TEST_RB/cfg" \
DOANDUY_UCI_LOCK_DIR="$TEST_RB/lock" DOANDUY_DNSMASQ_LOCK="$TEST_RB/lock/dm.lock" \
DOANDUY_DNSMASQ_INIT="$TEST_RB/bin/dnsmasq_init" \
DOANDUY_CRONTAB_FILE="$TEST_RB/cron.root" DOANDUY_CRONTAB_LOCK="$TEST_RB/lock/cron.lock" \
TEST_RB_NFT="$TEST_RB/nft.state" \
TEST_RB_CFG="$TEST_RB/cfg" PATH="$TEST_RB/bin:$PATH" sh "$TEST_RB_REAL_AD" "$@"
TMRAD
        chmod +x "$_tmr/bin/ad_wrap_tmr"
        ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 ADSHIELD_HP_MAX_TRIES=1 \
            ADSHIELD_BIN="$_tmr/bin/ad_wrap_tmr" ADSHIELD_STATUS_FILE="$_tmr/etc/status" \
            ADSHIELD_MESH_SAVED_SVC_FILE="$_tmr/saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_tmr/paused" \
            ADSHIELD_MESH_SVC_MODE_FILE="$_tmr/svc_mode" ADSHIELD_RUN_DIR="$_tmr/run" \
            TEST_RB="$_tmr" TEST_RB_REAL_AD="$PWD/luci-app-doanduy-modem/root/usr/bin/adshield" \
            PATH="$_tmr/bin:$PATH" sh "luci-app-doanduy-modem/root/etc/hotplug.d/iface/96-doanduy-adshield"
        [ -f "$_tmr/saved_svc.adshield_restore" ]
        [ "$(cat "$_tmr/etc/status")" = "0" ]
        [ ! -s "$_tmr/nft.state" ]
        # Now switch to Temporary-Master post-reboot state with active mesh_backhaul_ap + temp_master_active=1!
        printf 'doanduy_mesh.mesh.enabled=1\ndoanduy_mesh.mesh.mode=node\ndoanduy_mesh.mesh.donor_uplink=1\ndoanduy_mesh.mesh.temp_master_active=1\ndoanduy_mesh.mesh.orig_master_bssid=DE:D8:7C:54:8C:D8\n' > "$_tmr/cfg/doanduy_mesh"
        printf 'wireless.mesh_backhaul_ap=wifi-iface\nwireless.mesh_backhaul_ap.disabled=0\n' > "$_tmr/cfg/wireless"
        rm -f "$_tmr/run/adshield_hp.pending" "$_tmr/run/adshield_hp.retry" "$_tmr/run/adshield_hp.lock"
        # Cold-boot hotplug MUST defer while temp_master_active=1 and epoch is absent!
        ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 ADSHIELD_HP_MAX_TRIES=1 \
            ADSHIELD_BIN="$_tmr/bin/ad_wrap_tmr" ADSHIELD_STATUS_FILE="$_tmr/etc/status" \
            ADSHIELD_MESH_SAVED_SVC_FILE="$_tmr/saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_tmr/paused" \
            ADSHIELD_MESH_SVC_MODE_FILE="$_tmr/svc_mode" ADSHIELD_RUN_DIR="$_tmr/run" \
            TEST_RB="$_tmr" TEST_RB_REAL_AD="$PWD/luci-app-doanduy-modem/root/usr/bin/adshield" \
            PATH="$_tmr/bin:$PATH" sh "luci-app-doanduy-modem/root/etc/hotplug.d/iface/96-doanduy-adshield"
        [ -f "$_tmr/saved_svc.adshield_restore" ]
        [ "$(cat "$_tmr/etc/status")" = "0" ]
        # Run real reconcile_once wired to real adshield (with now_s=12, empty run/, no TEMP_MASTER_FLAG)!
        : > "$_tmr/uci_ops.log"
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            TEST_RB="$_tmr"; TEST_RB_REAL_AD="$PWD/luci-app-doanduy-modem/root/usr/bin/adshield"
            export TEST_RB TEST_RB_REAL_AD
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            ACTION_EPOCH_FILE="$_tmr/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
            NODE_WORKER_EPOCH_FILE="$_tmr/run/auto_mesh_epoch"
            ADSHIELD_LAN_READY_FILE="$_tmr/run/adshield_lan_ready"
            ADSHIELD_ROLE_COMPLETE_FILE="$_tmr/run/adshield_role_complete"
            ADSHIELD_ROLE_COMPLETE_PENDING_FILE="$_tmr/lock/role_complete_pending"
            ADSHIELD_INTENT_LOCK="$_tmr/lock/intent.lock"
            DOANDUY_ADSHIELD_INTENT_LOCK="$ADSHIELD_INTENT_LOCK"
            MESH_ROLE_COMPLETE_RETRY_TRIES=0
            TEMP_MASTER_FLAG="$_tmr/run/tm_flag"
            NODE_SVC_STATE_FILE="$_tmr/saved_svc"
            NODE_PAUSED_FLAG="$_tmr/paused"; NODE_SVC_MODE_FILE="$_tmr/svc_mode"
            WIRED_WAN_MARKER="$_tmr/wired_wan"; UNMESH_FW_RELOAD_PENDING="$_tmr/fw_pend"
            AP_ROAM_SNAP_FILE="$_tmr/roam_snap"; PAUSED_APS_FILE="$_tmr/paused_aps"
            IDLE_FLAG_FILE="$_tmr/no_idle"; CTRL_DORMANT_FLAG="$_tmr/no_dorm"; PAIR_UNTIL_FILE="$_tmr/no_pair"; HAD_PEER_FILE="$_tmr/no_had"
            SCAN_MISS_FILE="$_tmr/no_sm"; DIRECT_OK_STREAK_FILE="$_tmr/no_ds"; NUDGE_DONE_FILE="$_tmr/no_nd"; LOST_TS_FILE="$_tmr/no_lt"
            CTRL_LOST_TS_FILE="$_tmr/no_clt"; FLAT_L2_RESCUE_FLAG="$_tmr/no_l2r"
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
            ensure_mesh_uci() { :; }
            get_active_role() { echo controller; }
            is_r1_lan_tunnel_active() { return 1; }
            is_epoch_current() { return 0; }
            start_pairing_window() { :; }
            PAIR_WINDOW_SEC=600
            mono_now() { echo 12; }
            has_local_modem_hw() { return 1; }
            _mesh_local_modem_all_no_sim() { return 1; }
            check_direct_internet() { return 0; }
            scan_for_master_mesh() { echo "PROBED" >> "$_tmr/probe.log"; return 1; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    doanduy_mesh.mesh.enabled|doanduy_mesh.mesh.donor_uplink|doanduy_mesh.mesh.temp_master_active) echo "1" ;;
                    doanduy_mesh.mesh.mode) echo "node" ;;
                    doanduy_mesh.mesh.orig_master_bssid|doanduy_mesh.mesh.last_master_bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    doanduy_mesh.mesh.lan_reload_pending|doanduy_mesh.mesh.dhcp_restore_pending) echo "0" ;;
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    network.lan.netmask) echo "255.255.255.0" ;;
                    dhcp.lan.ignore) echo "0" ;;
                    wireless.mesh_backhaul_ap) echo "wifi-iface" ;;
                    wireless.mesh_backhaul_ap.disabled) echo "0" ;;
                    wireless.mesh_backhaul_ap.network) echo "mesh_bh" ;;
                    wireless.mesh_backhaul_ap.hidden) echo "1" ;;
                    wireless.mesh_backhaul_ap.ssid) echo "DOANDUY_MESH" ;;
                    wireless.mesh_backhaul_ap.key) echo "TestStrongKey#2026" ;;
                    *) echo "" ;;
                esac
            }
            _mesh_uci_apply_isolated() { echo "UCI:$1:$(tr '\n' ';' < "$2")" >> "$_tmr/uci_ops.log"; return 0; }
            _mesh_teardown_l2_tunnels() { :; }
            _mesh_teardown_node_donor_uplink() { :; }
            stop_mesh_udp_relay() { :; }
            sync_node_services() { return 0; }
            is_shared_default_key() { return 1; }
            _mesh_ensure_ctrl_bh_net() { :; }
            release_wired_wan_uplink() { :; }
            set_bridge_stp_prio() { :; }
            get_best_mesh_radio() { echo radio1; }
            is_mwan_lan_managed() { return 1; }
            _is_mesh_owned_lan_rescue() { return 1; }
            _verify_brlan_has_ip() { return 0; }
            _get_lan_l3_device() { echo br-lan; }
            with_dnsmasq_lock() { return 0; }
            with_mesh_cfg_lock() { return 0; }
            _mesh_wops_begin() { echo "$_tmr/wops_tmr"; }
            _mesh_wops_emit() { :; }
            _mesh_wops_commit() { return 0; }
            has_existing_active_backhaul() { return 0; }
            resolve_mesh_backhaul_ap_ifname() { echo ""; }
            _capture_verified_key_rot() { return 1; }
            _make_secret_tmp() { mktemp "$_tmr/sec.XXXXXX"; }
            restore_paused_user_aps() { echo 0; }
            configure_roaming_on_user_aps() { echo 0; }
            optimize_2g_channel() { echo 0; }
            optimize_hw_offload() { :; }
            _mesh_maybe_trigger_mwan_autocheck() { :; }
            sync_mesh_join_ap() { :; }
            refresh_status_cache() { :; }
            _mesh_sync_node_upstream_hosts() { :; }
            _is_uci_bool_true() { return 1; }
            uci() { echo ""; }
            log_mesh() { :; }
            for _fn in _with_adshield_intent_lock _bump_role_epoch _mesh_record_pending_role_complete _mesh_mark_role_epoch_complete _mesh_spawn_role_complete_retry _mesh_publish_adshield_lan_ready _mesh_finalize_adshield_after_lan_ready _mesh_recover_adshield_readiness_if_needed apply_controller_role reconcile_once; do
                sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/usr/bin/adshield|$_tmr/bin/ad_wrap_tmr|g" -e "s|/etc/config/adshield_status|$_tmr/etc/status|g" -e 's|\[ -x /usr/bin/adshield \]|true|g' -e "s|/tmp/doanduy_mesh_tm_probe_ts|$_tmr/run/tm_probe_ts|g" -e "s|/tmp/doanduy_mesh_tm_noinet_ts|$_tmr/run/tm_noinet_ts|g" -e "s|/tmp/doanduy_mesh_tier_depth|$_tmr/run/td|g" -e "s|/tmp/doanduy_mesh_offload_done|$_tmr/run/offload_done|g" > "$_tmr/fn_${_fn}.sh"
                . "$_tmr/fn_${_fn}.sh"
            done
            reconcile_once
        )
        grep -qx 'PROBED' "$_tmr/probe.log"
        [ "$(cat "$_tmr/run/tm_flag")" = "DE:D8:7C:54:8C:D8|0" ]
        { _ng_rc=0; grep -q 'delete mesh.temp_master_active' "$_tmr/uci_ops.log" 2>/dev/null || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
        [ "$(cat "$_tmr/run/auto_mesh_epoch")" = "1" ]
        [ "$(cat "$_tmr/run/adshield_role_complete")" = "1" ]
        [ "$(cat "$_tmr/run/adshield_lan_ready")" = "1|192.168.1.1" ]
        [ -f "$_tmr/roam_snap" ]
        [ ! -f "$_tmr/saved_svc.adshield_restore" ]
        [ "$(cat "$_tmr/etc/status")" = "1" ]
        grep -Fq 'dnat ip to 192.168.1.1:53' "$_tmr/nft.state"
        # 3f. R11 / P1.1: Temporary-master demotion MUST preserve ownership & Multi-WAN when epoch acquisition fails!
        _tmf="$_hd/ro_tm_demote_fail"
        mkdir -p "$_tmf/run" "$_tmf/lock" "$_tmf/etc" "$_tmf/cfg" "$_tmf/bin"
        printf '#!/bin/sh\necho "MWAN_INIT:$*" >> "%s/mwan.log"\nexit 0\n' "$_tmf" > "$_tmf/bin/mock_mwan_init"
        printf '#!/bin/sh\necho "MWAN_BIN:$*" >> "%s/mwan.log"\nexit 0\n' "$_tmf" > "$_tmf/bin/mock_mwan_bin"
        chmod +x "$_tmf/bin/mock_mwan_init" "$_tmf/bin/mock_mwan_bin"
        # Part 1: Original master returns at now_s=12, _bump_role_epoch fails in real apply_node_role -> rc=1, ownership & mwan kept!
        printf 'DE:D8:7C:54:8C:D8|0\n' > "$_tmf/run/tm_flag"
        : > "$_tmf/uci_ops.log"; : > "$_tmf/mwan.log"
        _f1_rc=0
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            ACTION_EPOCH_FILE="$_tmf/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
            NODE_WORKER_EPOCH_FILE="$_tmf/run/auto_mesh_epoch"
            TEMP_MASTER_FLAG="$_tmf/run/tm_flag"
            IDLE_FLAG_FILE="$_tmf/no_idle"; CTRL_DORMANT_FLAG="$_tmf/no_dorm"; PAIR_UNTIL_FILE="$_tmf/no_pair"; HAD_PEER_FILE="$_tmf/no_had"
            SCAN_MISS_FILE="$_tmf/no_sm"; DIRECT_OK_STREAK_FILE="$_tmf/no_ds"; NUDGE_DONE_FILE="$_tmf/no_nd"; LOST_TS_FILE="$_tmf/no_lt"
            CTRL_LOST_TS_FILE="$_tmf/no_clt"; FLAT_L2_RESCUE_FLAG="$_tmf/no_l2r"
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
            ensure_mesh_uci() { :; }
            get_active_role() { echo controller; }
            is_r1_lan_tunnel_active() { return 1; }
            is_epoch_current() { return 0; }
            start_pairing_window() { :; }
            PAIR_WINDOW_SEC=600
            mono_now() { echo 12; }
            has_local_modem_hw() { return 1; }
            _mesh_local_modem_all_no_sim() { return 1; }
            _mesh_bssid_matches_orig() { [ "$(printf '%s' "$1" | tr 'a-z' 'A-Z')" = "$(printf '%s' "$2" | tr 'a-z' 'A-Z')" ]; }
            scan_for_master_mesh() { FOUND_MESH_SSID="DOANDUY_MESH"; FOUND_MESH_CHAN="36"; FOUND_MESH_BSSID="DE:D8:7C:54:8C:D8"; FOUND_MESH_RADIO="radio1"; FOUND_MESH_TIER="1"; return 0; }
            _bump_role_epoch() { echo "EPOCH_FAIL_1" >> "$_tmf/epoch.log"; return 1; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    doanduy_mesh.mesh.enabled|doanduy_mesh.mesh.donor_uplink|doanduy_mesh.mesh.temp_master_active) echo "1" ;;
                    doanduy_mesh.mesh.mode) echo "node" ;;
                    doanduy_mesh.mesh.orig_master_bssid|doanduy_mesh.mesh.last_master_bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    *) echo "" ;;
                esac
            }
            _mesh_uci_apply_isolated() { echo "UCI:$1:$(tr '\n' ';' < "$2")" >> "$_tmf/uci_ops.log"; return 0; }
            _mesh_teardown_ctrl_donor_peers() { echo "TEARDOWN_DONOR" >> "$_tmf/mwan.log"; }
            refresh_status_cache() { :; }
            log_mesh() { :; }
            for _fn in apply_node_role reconcile_once; do
                sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/etc/init.d/doanduy_mwan|$_tmf/bin/mock_mwan_init|g" -e "s|/usr/bin/doanduy_mwan|$_tmf/bin/mock_mwan_bin|g" -e "s|/tmp/doanduy_mesh_tm_probe_ts|$_tmf/run/tm_probe_ts|g" -e "s|/tmp/doanduy_mesh_tm_noinet_ts|$_tmf/run/tm_noinet_ts|g" > "$_tmf/fn_${_fn}.sh"
                . "$_tmf/fn_${_fn}.sh"
            done
            reconcile_once
        ) || _f1_rc=$?
        [ "$_f1_rc" -eq 1 ]
        grep -qx 'EPOCH_FAIL_1' "$_tmf/epoch.log"
        [ -f "$_tmf/run/tm_flag" ]
        [ ! -s "$_tmf/mwan.log" ]
        { _ng_rc=0; grep -q 'delete mesh.temp_master_active' "$_tmf/uci_ops.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
        # Part 2: 45s Internet-loss fallback, _bump_role_epoch fails in real restore_default_standalone -> rc=1, ownership & timer kept!
        printf 'DE:D8:7C:54:8C:D8|0\n' > "$_tmf/run/tm_flag"
        printf '10\n' > "$_tmf/run/tm_noinet_ts"
        : > "$_tmf/uci_ops.log"; : > "$_tmf/epoch.log"
        _f2_rc=0
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            ACTION_EPOCH_FILE="$_tmf/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
            NODE_WORKER_EPOCH_FILE="$_tmf/run/auto_mesh_epoch"
            TEMP_MASTER_FLAG="$_tmf/run/tm_flag"
            IDLE_FLAG_FILE="$_tmf/no_idle"; CTRL_DORMANT_FLAG="$_tmf/no_dorm"; PAIR_UNTIL_FILE="$_tmf/no_pair"; HAD_PEER_FILE="$_tmf/no_had"
            SCAN_MISS_FILE="$_tmf/no_sm"; DIRECT_OK_STREAK_FILE="$_tmf/no_ds"; NUDGE_DONE_FILE="$_tmf/no_nd"; LOST_TS_FILE="$_tmf/no_lt"
            CTRL_LOST_TS_FILE="$_tmf/no_clt"; FLAT_L2_RESCUE_FLAG="$_tmf/no_l2r"
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
            ensure_mesh_uci() { :; }
            get_active_role() { echo controller; }
            is_r1_lan_tunnel_active() { return 1; }
            is_epoch_current() { return 0; }
            start_pairing_window() { :; }
            PAIR_WINDOW_SEC=600
            mono_now() { echo 60; }
            has_local_modem_hw() { return 1; }
            _mesh_local_modem_all_no_sim() { return 1; }
            check_direct_internet() { return 1; }
            _mesh_controller_has_donor_internet() { return 1; }
            scan_for_master_mesh() { return 1; }
            _bump_role_epoch() { echo "EPOCH_FAIL_2" >> "$_tmf/epoch.log"; return 1; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    doanduy_mesh.mesh.enabled|doanduy_mesh.mesh.donor_uplink|doanduy_mesh.mesh.temp_master_active) echo "1" ;;
                    doanduy_mesh.mesh.mode) echo "node" ;;
                    doanduy_mesh.mesh.orig_master_bssid|doanduy_mesh.mesh.last_master_bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    *) echo "" ;;
                esac
            }
            _mesh_uci_apply_isolated() { echo "UCI:$1:$(tr '\n' ';' < "$2")" >> "$_tmf/uci_ops.log"; return 0; }
            refresh_status_cache() { :; }
            log_mesh() { :; }
            for _fn in restore_default_standalone reconcile_once; do
                sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/tmp/doanduy_mesh_tm_probe_ts|$_tmf/run/tm_probe_ts|g" -e "s|/tmp/doanduy_mesh_tm_noinet_ts|$_tmf/run/tm_noinet_ts|g" > "$_tmf/fn_${_fn}.sh"
                . "$_tmf/fn_${_fn}.sh"
            done
            reconcile_once
        ) || _f2_rc=$?
        [ "$_f2_rc" -eq 1 ]
        grep -qx 'EPOCH_FAIL_2' "$_tmf/epoch.log"
        [ -f "$_tmf/run/tm_flag" ]
        [ -f "$_tmf/run/tm_noinet_ts" ]
        { _ng_rc=0; grep -q 'delete mesh.temp_master_active' "$_tmf/uci_ops.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
        # Part 3 (R12 / P1.1): Temp-master demotion via real apply_node_role + real sync_node_services
        # when with_dnsmasq_lock returns 1 -> rc=1, TEMP_MASTER_FLAG + temp_master_active=1 + .adshield_restore kept,
        # NODE_SVC_STATE_FILE absent, mwan.log empty!
        printf 'DE:D8:7C:54:8C:D8|0\n' > "$_tmf/run/tm_flag"
        printf 'adshield=1\n' > "$_tmf/saved_svc.adshield_restore"
        rm -f "$_tmf/saved_svc" "$_tmf/paused" "$_tmf/svc_mode" "$_tmf/lock.log"
        : > "$_tmf/uci_ops.log"; : > "$_tmf/mwan.log"
        _f3_rc=0
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            ACTION_EPOCH_FILE="$_tmf/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
            NODE_WORKER_EPOCH_FILE="$_tmf/run/auto_mesh_epoch"
            TEMP_MASTER_FLAG="$_tmf/run/tm_flag"
            NODE_SVC_STATE_FILE="$_tmf/saved_svc"
            NODE_PAUSED_FLAG="$_tmf/paused"
            NODE_SVC_MODE_FILE="$_tmf/svc_mode"
            NODE_SVC_L3_PENDING="$_tmf/l3_pend"
            ONBOARD_GW_FILE="$_tmf/no_ogw"
            CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; CFG_NODE_IP="192.168.1.14"; DEFAULT_NODE_IP="192.168.1.14"; CFG_DONOR_UPLINK=1
            is_r1_lan_tunnel_active() { return 1; }
            _bump_role_epoch() { echo 2; }
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
            ensure_mesh_uci() { :; }
            clear_mesh_mgmt_aliases() { :; }
            _get_lan_l3_device() { echo br-lan; }
            _mesh_sync_ctrl_marp() { :; }
            set_bridge_stp_prio() { :; }
            radio_supports_channel() { return 0; }
            get_best_mesh_radio() { echo radio1; }
            get_upstream_gateway() { echo 192.168.1.1; }
            _mesh_should_use_flat_l2() { return 0; }
            pick_free_node_ip() { echo 192.168.1.14; }
            _mesh_mono_uptime_int() { echo 100; }
            _mesh_wops_begin() { echo "$_tmf/wops"; : > "$_tmf/wops"; }
            _mesh_wops_emit() { echo "$1" >> "$_tmf/wops"; }
            has_existing_active_sta() { return 0; }
            is_key_rotation_acknowledged() { return 1; }
            ping() { return 0; }
            optimize_hw_offload() { :; }
            ensure_node_system_hygiene() { :; }
            _mesh_resolve_adshield_confdirs() { echo "$_tmf/no_ad"; }
            has_local_modem_hw() { return 1; }
            _mesh_write_public_tmp_safe() { printf '%s\n' "$1" > "$NODE_SVC_MODE_FILE"; }
            _mesh_write_run_file() { printf '%s\n' "$2" > "$1"; }
            with_dnsmasq_lock() { echo "LOCK_FAIL_3" >> "$_tmf/lock.log"; return 1; }
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    doanduy_mesh.mesh.enabled|doanduy_mesh.mesh.donor_uplink|doanduy_mesh.mesh.temp_master_active) echo "1" ;;
                    doanduy_mesh.mesh.mode) echo "node" ;;
                    doanduy_mesh.mesh.orig_master_bssid|doanduy_mesh.mesh.last_master_bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    wireless.mesh_sta.ssid) echo "DOANDUY_MESH" ;;
                    wireless.mesh_sta.bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    *) echo "" ;;
                esac
            }
            _mesh_uci_apply_isolated() { echo "UCI:$1:$(tr '\n' ';' < "$2")" >> "$_tmf/uci_ops.log"; return 0; }
            log_mesh() { :; }
            for _fn in sync_node_services apply_node_role; do
                sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/etc/init.d/doanduy_mwan|$_tmf/bin/mock_mwan_init|g" -e "s|/usr/bin/doanduy_mwan|$_tmf/bin/mock_mwan_bin|g" -e "s|/etc/config/adshield_status|$_tmf/etc/status|g" > "$_tmf/fn_${_fn}.sh"
                . "$_tmf/fn_${_fn}.sh"
            done
            apply_node_role "DOANDUY_MESH" "36" "DE:D8:7C:54:8C:D8" "radio1" "1"
        ) || _f3_rc=$?
        [ "$_f3_rc" -eq 1 ]
        grep -qx 'LOCK_FAIL_3' "$_tmf/lock.log"
        [ -f "$_tmf/run/tm_flag" ]
        [ -f "$_tmf/saved_svc.adshield_restore" ]
        [ ! -f "$_tmf/saved_svc" ]
        [ ! -s "$_tmf/mwan.log" ]
        { _ng_rc=0; grep -q 'delete mesh.temp_master_active' "$_tmf/uci_ops.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
        # Part 4 (R13 / P1.1): Failure INSIDE locked _mesh_node_dns_pause_locked (dnsmasq disable fails after stop)
        # rolls back partial suspension after releasing FD 7 -> dnsmasq re-enabled/started, .adshield_restore restored,
        # NODE_PAUSED_FLAG/NODE_SVC_MODE_FILE/NODE_SVC_STATE_FILE absent, TEMP_MASTER_FLAG kept, mwan.log empty!
        printf 'DE:D8:7C:54:8C:D8|0\n' > "$_tmf/run/tm_flag"
        printf 'adshield=1\n' > "$_tmf/saved_svc.adshield_restore"
        rm -f "$_tmf/saved_svc" "$_tmf/paused" "$_tmf/svc_mode" "$_tmf/dm.log"
        : > "$_tmf/uci_ops.log"; : > "$_tmf/mwan.log"
        mkdir -p "$_tmf/initd"
        cat > "$_tmf/initd/dnsmasq" <<DM4EOF
#!/bin/sh
echo "dm:\$*" >> "$_tmf/dm.log"
case "\$1" in
    enabled|stop|enable|start|restart) exit 0 ;;
    disable) exit 1 ;;
    running) exit 1 ;;
esac
exit 0
DM4EOF
        chmod +x "$_tmf/initd/dnsmasq"
        _f4_rc=0
        (
            set +u
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            ACTION_EPOCH_FILE="$_tmf/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
            NODE_WORKER_EPOCH_FILE="$_tmf/run/auto_mesh_epoch"
            TEMP_MASTER_FLAG="$_tmf/run/tm_flag"
            NODE_SVC_STATE_FILE="$_tmf/saved_svc"
            NODE_PAUSED_FLAG="$_tmf/paused"
            NODE_SVC_MODE_FILE="$_tmf/svc_mode"
            NODE_SVC_L3_PENDING="$_tmf/l3_pend"
            ONBOARD_GW_FILE="$_tmf/no_ogw"
            DOANDUY_ADSHIELD_INTENT_LOCK="$_tmf/lock/intent.lock"
            ADSHIELD_INTENT_LOCK="$_tmf/lock/intent.lock"
            CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; CFG_NODE_IP="192.168.1.14"; DEFAULT_NODE_IP="192.168.1.14"; CFG_DONOR_UPLINK=1
            is_r1_lan_tunnel_active() { return 1; }
            _bump_role_epoch() { echo 2; }
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
            ensure_mesh_uci() { :; }
            clear_mesh_mgmt_aliases() { :; }
            _get_lan_l3_device() { echo br-lan; }
            _mesh_sync_ctrl_marp() { :; }
            set_bridge_stp_prio() { :; }
            radio_supports_channel() { return 0; }
            get_best_mesh_radio() { echo radio1; }
            get_upstream_gateway() { echo 192.168.1.1; }
            _mesh_should_use_flat_l2() { return 0; }
            pick_free_node_ip() { echo 192.168.1.14; }
            _mesh_mono_uptime_int() { echo 100; }
            _mesh_wops_begin() { echo "$_tmf/wops"; : > "$_tmf/wops"; }
            _mesh_wops_emit() { echo "$1" >> "$_tmf/wops"; }
            has_existing_active_sta() { return 0; }
            is_key_rotation_acknowledged() { return 1; }
            ping() { return 0; }
            optimize_hw_offload() { :; }
            ensure_node_system_hygiene() { :; }
            _mesh_resolve_adshield_confdirs() { echo "$_tmf/no_ad"; }
            has_local_modem_hw() { return 1; }
            _mesh_write_public_tmp_safe() { printf '%s\n' "$1" > "$NODE_SVC_MODE_FILE"; }
            _mesh_write_run_file() { printf '%s\n' "$2" > "$1"; }
            with_dnsmasq_lock() { "$@"; }
            eval "$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")"
            _mesh_uci_get_committed() {
                case "$1.$2" in
                    doanduy_mesh.mesh.enabled|doanduy_mesh.mesh.donor_uplink|doanduy_mesh.mesh.temp_master_active) echo "1" ;;
                    doanduy_mesh.mesh.mode) echo "node" ;;
                    doanduy_mesh.mesh.orig_master_bssid|doanduy_mesh.mesh.last_master_bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    network.lan.ipaddr) echo "192.168.1.1" ;;
                    wireless.mesh_sta.ssid) echo "DOANDUY_MESH" ;;
                    wireless.mesh_sta.bssid) echo "DE:D8:7C:54:8C:D8" ;;
                    *) echo "" ;;
                esac
            }
            _mesh_uci_apply_isolated() { echo "UCI:$1:$(tr '\n' ';' < "$2")" >> "$_tmf/uci_ops.log"; return 0; }
            log_mesh() { :; }
            for _fn in sync_node_services apply_node_role; do
                sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/etc/init.d/doanduy_mwan|$_tmf/bin/mock_mwan_init|g" -e "s|/usr/bin/doanduy_mwan|$_tmf/bin/mock_mwan_bin|g" -e "s|/etc/init.d/|$_tmf/initd/|g" -e "s|/etc/config/adshield_status|$_tmf/etc/status|g" -e "s|/usr/bin/adshield|$_tmf/no_adshield|g" > "$_tmf/fn4_${_fn}.sh"
                . "$_tmf/fn4_${_fn}.sh"
            done
            apply_node_role "DOANDUY_MESH" "36" "DE:D8:7C:54:8C:D8" "radio1" "1"
        ) || _f4_rc=$?
        [ "$_f4_rc" -eq 1 ]
        grep -qx 'dm:stop' "$_tmf/dm.log"
        grep -qx 'dm:disable' "$_tmf/dm.log"
        grep -qx 'dm:enable' "$_tmf/dm.log"
        grep -qx 'dm:start' "$_tmf/dm.log"
        [ ! -f "$_tmf/paused" ]
        [ ! -f "$_tmf/svc_mode" ]
        [ ! -f "$_tmf/saved_svc" ]
        grep -qx 'adshield=1' "$_tmf/saved_svc.adshield_restore"
        [ -f "$_tmf/run/tm_flag" ]
        [ ! -s "$_tmf/mwan.log" ]
        # Part 5 (R13 / P1.2): Late _mesh_wops_commit failure in apply_node_role with stateful UCI mock
        # -> rc=1, delayed worker NOT spawned, role epoch bumped twice (entry + rollback), network.mesh_uplink absent,
        # network.lan.ipaddr=192.168.1.1, get_active_role=controller, .adshield_restore restored, mwan.log empty,
        # TEMP_MASTER_FLAG + temp_master_active=1 kept!
        _tm5="$_tmf/part5"
        mkdir -p "$_tm5/cfg" "$_tm5/run" "$_tm5/lock" "$_tm5/etc" "$_tm5/bin" "$_tm5/initd"
        printf 'DE:D8:7C:54:8C:D8|0\n' > "$_tm5/run/tm_flag"
        printf 'adshield=1\n' > "$_tm5/saved_svc.adshield_restore"
        printf '0\n' > "$_tm5/etc/status"
        printf '#!/bin/sh\nexit 0\n' > "$_tm5/initd/dnsmasq"
        chmod +x "$_tm5/initd/dnsmasq"
        printf 'lan.ipaddr=192.168.1.1\nlan.netmask=255.255.255.0\n' > "$_tm5/cfg/network"
        : > "$_tm5/cfg/dhcp"; : > "$_tm5/cfg/firewall"; : > "$_tm5/cfg/dropbear"
        printf 'mesh_backhaul_ap=wifi-iface\nmesh_backhaul_ap.disabled=0\n' > "$_tm5/cfg/wireless"
        printf 'mesh.enabled=1\nmesh.mode=node\nmesh.donor_uplink=1\nmesh.temp_master_active=1\nmesh.orig_master_bssid=DE:D8:7C:54:8C:D8\nmesh.last_master_bssid=DE:D8:7C:54:8C:D8\n' > "$_tm5/cfg/doanduy_mesh"
        cat > "$_tm5/bin/uci" <<UCI5EOF
#!/bin/sh
[ "\$1" = "-q" ] && shift
[ "\$1" = "get" ] && shift
_k="\$1"
_p="\${_k%%.*}"
_r="\${_k#*.}"
[ -f "$_tm5/cfg/\$_p" ] || exit 1
_v=\$(awk -F= -v k="\$_r" '\$1==k { sub(/^[^=]*=/, ""); print; f=1 } END { if (!f) exit 1 }' "$_tm5/cfg/\$_p") || exit 1
printf '%s\n' "\$_v"
UCI5EOF
        chmod +x "$_tm5/bin/uci"
        : > "$_tm5/worker.log"; : > "$_tm5/epoch.log"; : > "$_tm5/mwan.log"
        printf '1\n' > "$_tm5/ep_seq"
        _f5_rc=0
        (
            set +u
            PATH="$_tm5/bin:$PATH"
            _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
            MESH_UCI="doanduy_mesh"; DOANDUY_MESH_TEST_SKIP_KERNEL=1
            ACTION_EPOCH_FILE="$_tm5/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
            NODE_WORKER_EPOCH_FILE="$_tm5/run/auto_mesh_epoch"
            TEMP_MASTER_FLAG="$_tm5/run/tm_flag"
            IDLE_FLAG_FILE="$_tm5/no_idle"
            WIRED_WAN_MARKER="$_tm5/no_wwan"
            FLAT_L2_NODE_TUN="dd_l2_tun_none"
            NODE_SVC_STATE_FILE="$_tm5/saved_svc"
            NODE_PAUSED_FLAG="$_tm5/paused"
            NODE_SVC_MODE_FILE="$_tm5/svc_mode"
            NODE_SVC_L3_PENDING="$_tm5/l3_pend"
            ONBOARD_GW_FILE="$_tm5/no_ogw"
            DOANDUY_ADSHIELD_INTENT_LOCK="$_tm5/lock/intent.lock"
            ADSHIELD_INTENT_LOCK="$_tm5/lock/intent.lock"
            CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; CFG_NODE_IP="192.168.1.14"; DEFAULT_NODE_IP="192.168.1.14"; CFG_DONOR_UPLINK=1; CFG_MODE="node"; CFG_ENABLED="1"
            is_r1_lan_tunnel_active() { return 1; }
            _bump_role_epoch() { _s=$(cat "$_tm5/ep_seq"); _s=$((_s + 1)); echo "$_s" > "$_tm5/ep_seq"; echo "$_s" >> "$_tm5/epoch.log"; echo "$_s"; }
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
            ensure_mesh_uci() { :; }
            clear_mesh_mgmt_aliases() { :; }
            _get_lan_l3_device() { echo br-lan; }
            _mesh_sync_ctrl_marp() { :; }
            set_bridge_stp_prio() { :; }
            radio_supports_channel() { return 0; }
            get_best_mesh_radio() { echo radio1; }
            get_upstream_gateway() { echo 192.168.1.1; }
            _mesh_should_use_flat_l2() { return 0; }
            _mesh_is_l2_mode_active() { return 1; }
            pick_free_node_ip() { echo 192.168.1.14; }
            _mesh_mono_uptime_int() { echo 100; }
            _mesh_wops_begin() { echo "$_tm5/wops"; : > "$_tm5/wops"; }
            _mesh_wops_emit() { echo "$1" >> "$_tm5/wops"; }
            _mesh_wops_commit() { return 1; }
            has_existing_active_sta() { return 1; }
            is_key_rotation_acknowledged() { return 1; }
            heal_invalid_radio_channels() { echo 0; }
            maximize_mesh_radio_perf() { echo 0; }
            maximize_all_5g_radios() { echo 0; }
            isolate_nss_offload_sta_radio() { echo 0; }
            configure_roaming_on_user_aps() { echo 0; }
            optimize_2g_channel() { echo 0; }
            ping() { return 0; }
            optimize_hw_offload() { :; }
            ensure_node_system_hygiene() { :; }
            _mesh_resolve_adshield_confdirs() { echo "$_tm5/no_ad"; }
            has_local_modem_hw() { return 1; }
            _mesh_write_public_tmp_safe() { printf '%s\n' "$1" > "$NODE_SVC_MODE_FILE"; }
            _mesh_write_run_file() { printf '%s\n' "$2" > "$1"; }
            _spawn_delayed_node_net_worker() { echo "WORKER:$*" >> "$_tm5/worker.log"; }
            fetch_http_fast() { echo ""; }
            with_dnsmasq_lock() { "$@"; }
            eval "$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")"
            _mesh_uci_get_committed() {
                local _p="$1" _r="$2"
                [ -f "$_tm5/cfg/$_p" ] || return 1
                awk -F= -v k="$_r" '$1==k { sub(/^[^=]*=/, ""); print; f=1 } END { if (!f) exit 1 }' "$_tm5/cfg/$_p"
            }
            _mesh_uci_opt_confirmed_absent() {
                [ -z "$(_mesh_uci_get_committed "$1" "$2" 2>/dev/null)" ]
            }
            _mesh_uci_apply_isolated() {
                local _p="$1" _f="$2" _st="" _op="" _rest="" _k="" _v=""
                _st="$_tm5/cfg/$_p"
                [ -f "$_st" ] || : > "$_st"
                while IFS=' ' read -r _op _rest; do
                    [ -n "$_op" ] || continue
                    case "$_op" in
                        delete)
                            _k="$_rest"
                            awk -F= -v k="$_k" '$1!=k && index($1, k ".")!=1' "$_st" > "$_st.tmp" && mv -f "$_st.tmp" "$_st"
                            ;;
                        set)
                            _k="${_rest%%=*}"; _v="${_rest#*=}"
                            awk -F= -v k="$_k" '$1!=k' "$_st" > "$_st.tmp" && printf '%s=%s\n' "$_k" "$_v" >> "$_st.tmp" && mv -f "$_st.tmp" "$_st"
                            ;;
                        add_list)
                            _k="${_rest%%=*}"; _v="${_rest#*=}"
                            awk -F= -v k="$_k" -v v="$_v" 'BEGIN{f=0} $1==k{sub(/^[^=]*=/,""); print k "=" $0 " " v; f=1; next} {print} END{if(!f) print k "=" v}' "$_st" > "$_st.tmp" && mv -f "$_st.tmp" "$_st"
                            ;;
                    esac
                done < "$_f"
                return 0
            }
            log_mesh() { :; }
            for _fn in get_active_role record_pre_mesh_lan sync_node_services apply_node_role; do
                sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/etc/init.d/doanduy_mwan|$_tmf/bin/mock_mwan_init|g" -e "s|/usr/bin/doanduy_mwan|$_tmf/bin/mock_mwan_bin|g" -e "s|/etc/init.d/|$_tm5/initd/|g" -e "s|/etc/config/adshield_status|$_tm5/etc/status|g" -e "s|/usr/bin/adshield|$_tm5/no_adshield|g" > "$_tm5/fn5_${_fn}.sh"
                . "$_tm5/fn5_${_fn}.sh"
            done
            apply_node_role "DOANDUY_MESH" "36" "DE:D8:7C:54:8C:D8" "radio1" "1"
        ) || _f5_rc=$?
        [ "$_f5_rc" -eq 1 ]
        [ ! -s "$_tm5/worker.log" ]
        [ "$(wc -l < "$_tm5/epoch.log" | tr -d ' ')" -eq 2 ]
        { _ng_rc=0; grep -q '^mesh_uplink=' "$_tm5/cfg/network" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
        grep -qx 'lan.ipaddr=192.168.1.1' "$_tm5/cfg/network"
        _gar5=$(
            PATH="$_tm5/bin:$PATH"; MESH_UCI="doanduy_mesh"; IDLE_FLAG_FILE="$_tm5/no_idle"; WIRED_WAN_MARKER="$_tm5/no_wwan"; FLAT_L2_NODE_TUN="dd_l2_tun_none"
            get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; }
            _mesh_is_l2_mode_active() { return 1; }
            . "$_tm5/fn5_get_active_role.sh"
            get_active_role
        )
        [ "$_gar5" = "controller" ]
        [ ! -f "$_tm5/saved_svc" ]
        grep -qx 'adshield=1' "$_tm5/saved_svc.adshield_restore"
        [ ! -s "$_tm5/mwan.log" ]
        [ -f "$_tm5/run/tm_flag" ]
        grep -qx 'mesh.temp_master_active=1' "$_tm5/cfg/doanduy_mesh"
        # Part 6 (R14/R15/R16/R17/R18: P1.1-P1.4, anon AP shift, L3->L2 FW rollback, FW rc=3, FW reload fail + recovery reload, Wi-Fi reload fail + sync recovery):
        for _p6_case in 6a 6b 6c 6c_anon 6c_anon_shift 6d_net 6d_dhcp 6e 6f_fw 6g_fw_rc3 6h_fw_reload_fail 6i_wifi_reload_fail; do
            _tm6="$_tmf/part6_${_p6_case}"
            mkdir -p "$_tm6/cfg" "$_tm6/run" "$_tm6/lock" "$_tm6/etc" "$_tm6/bin" "$_tm6/initd"
            : > "$_tm6/mwan.log"
            printf '#!/bin/sh\necho "MWAN_INIT:$*" >> "%s/mwan.log"\nexit 0\n' "$_tm6" > "$_tm6/bin/mock_mwan_init"
            printf '#!/bin/sh\necho "MWAN_BIN:$*" >> "%s/mwan.log"\nexit 0\n' "$_tm6" > "$_tm6/bin/mock_mwan_bin"
            chmod +x "$_tm6/bin/mock_mwan_init" "$_tm6/bin/mock_mwan_bin"
            printf 'DE:D8:7C:54:8C:D8|0\n' > "$_tm6/run/tm_flag"
            printf 'adshield=1\n' > "$_tm6/saved_svc.adshield_restore"
            printf '0\n' > "$_tm6/etc/status"
            printf '#!/bin/sh\nexit 0\n' > "$_tm6/initd/dnsmasq"
            chmod +x "$_tm6/initd/dnsmasq"
            if [ "$_p6_case" = "6h_fw_reload_fail" ]; then
                printf '#!/bin/sh\necho "fw:$1" >> "%s/fw_reload.log"\ncnt=$(wc -l < "%s/fw_reload.log" | tr -d " ")\n[ "$cnt" -eq 1 ] && exit 1\nexit 0\n' "$_tm6" "$_tm6" > "$_tm6/initd/firewall"
                chmod +x "$_tm6/initd/firewall"
            fi
            if [ "$_p6_case" = "6d_net" ]; then
                printf 'lan.ipaddr=192.168.1.1\nlan.netmask=255.255.255.0\nlan_rescue=interface\nlan_rescue.device=br-lan\nlan_rescue.proto=static\nlan_rescue.ipaddr=192.168.1.254\nlan_rescue.netmask=255.255.255.0\nlan_rescue.force_link=1\n' > "$_tm6/cfg/network"
            else
                printf 'lan.ipaddr=192.168.1.1\nlan.netmask=255.255.255.0\n' > "$_tm6/cfg/network"
            fi
            if [ "$_p6_case" = "6a" ] || [ "$_p6_case" = "6d_dhcp" ]; then
                printf 'lan.ignore=1\nlan.leasetime=12h\n' > "$_tm6/cfg/dhcp"
            else
                : > "$_tm6/cfg/dhcp"
            fi
            if [ "$_p6_case" = "6f_fw" ] || [ "$_p6_case" = "6g_fw_rc3" ] || [ "$_p6_case" = "6h_fw_reload_fail" ]; then
                printf 'mesh_uplink_zone=zone\nmesh_uplink_zone.name=mesh_uplink\nmesh_uplink_zone.network=mesh_uplink\nmesh_uplink_zone.input=REJECT\nmesh_uplink_zone.output=ACCEPT\nmesh_uplink_zone.forward=ACCEPT\nmesh_uplink_zone.masq=1\nmesh_lan_to_uplink=forwarding\nmesh_lan_to_uplink.src=lan\nmesh_lan_to_uplink.dest=mesh_uplink\nmesh_uplink_to_lan=forwarding\nmesh_uplink_to_lan.src=mesh_uplink\nmesh_uplink_to_lan.dest=lan\nmesh_voice_dnat=redirect\nmesh_voice_dnat.src=lan\nmesh_voice_dnat.dest=mesh_uplink\nmesh_voice_dnat.dest_ip=192.168.1.1\nmesh_voice_dnat.target=DNAT\n' > "$_tm6/cfg/firewall"
            else
                : > "$_tm6/cfg/firewall"
            fi
            : > "$_tm6/cfg/dropbear"
            if [ "$_p6_case" = "6c" ]; then
                printf 'radio1=wifi-device\nradio1.type=mac80211\nmesh_backhaul_ap=wifi-iface\nmesh_backhaul_ap.disabled=0\ndefault_radio1=wifi-iface\ndefault_radio1.device=radio1\ndefault_radio1.mode=ap\ndefault_radio1.encryption=psk2\ndefault_radio1.ieee80211r=0\n' > "$_tm6/cfg/wireless"
            elif [ "$_p6_case" = "6c_anon" ]; then
                printf 'radio1=wifi-device\nradio1.type=mac80211\nmesh_backhaul_ap=wifi-iface\nmesh_backhaul_ap.disabled=0\n@wifi-iface[0]=wifi-iface\n@wifi-iface[0].device=radio1\n@wifi-iface[0].mode=ap\n@wifi-iface[0].encryption=psk2\n@wifi-iface[0].ieee80211r=0\n' > "$_tm6/cfg/wireless"
            elif [ "$_p6_case" = "6c_anon_shift" ]; then
                printf 'radio1=wifi-device\nradio1.type=mac80211\n@wifi-iface[0]=wifi-iface\n@wifi-iface[0].device=radio1\n@wifi-iface[0].mode=sta\n@wifi-iface[0].ssid=MESH_BH\n@wifi-iface[1]=wifi-iface\n@wifi-iface[1].device=radio1\n@wifi-iface[1].mode=ap\n@wifi-iface[1].encryption=psk2\n@wifi-iface[1].ieee80211r=0\n' > "$_tm6/cfg/wireless"
            else
                printf 'mesh_backhaul_ap=wifi-iface\nmesh_backhaul_ap.disabled=0\n' > "$_tm6/cfg/wireless"
            fi
            if [ "$_p6_case" = "6e" ]; then
                printf 'existing_ap|ieee80211r|0|1\n' > "$_tm6/roam_snap"
            fi
            printf 'mesh.enabled=1\nmesh.mode=node\nmesh.donor_uplink=1\nmesh.temp_master_active=1\nmesh.orig_master_bssid=DE:D8:7C:54:8C:D8\nmesh.last_master_bssid=DE:D8:7C:54:8C:D8\n' > "$_tm6/cfg/doanduy_mesh"
            cat > "$_tm6/bin/uci" <<UCI6EOF
#!/bin/sh
_cfgdir="$_tm6/cfg"
while [ "\$#" -gt 0 ]; do
    case "\$1" in
        -c) _cfgdir="\$2"; shift 2 ;;
        -t) shift 2 ;;
        -q) shift ;;
        *) break ;;
    esac
done
if [ "\$1" = "show" ] && [ -n "\$2" ]; then
    _arg="\$2"
    case "\$_arg" in
        *.*) _p="\${_arg%%.*}"; _sec="\${_arg#*.}" ;;
        *) _p="\$_arg"; _sec="" ;;
    esac
    [ -f "\$_cfgdir/\$_p" ] || exit 1
    if grep -q '^config ' "\$_cfgdir/\$_p" 2>/dev/null; then
        awk -v p="\$_p" -v target="\$_sec" '
            /^[ \t]*config[ \t]+/ {
                t=\$2; s=\$3; gsub(/[\047"]/, "", s)
                if (s == "") { c=idx[t]+0; idx[t]=c+1; s="@" t "[" c "]" }
                cur=s
                if (target == "" || cur == target) { print p "." cur "=" t; f=1 }
                next
            }
            /^[ \t]*option[ \t]+/ {
                k=\$2; v=\$0; sub(/^[ \t]*option[ \t]+[^ \t]+[ \t]+/, "", v); gsub(/^\047|\047$/, "", v)
                if (target == "" || cur == target) { print p "." cur "." k "=\047" v "\047"; f=1 }
                next
            }
            END { if (target != "" && !f) exit 1 }
        ' "\$_cfgdir/\$_p"
        exit \$?
    fi
    if [ -n "\$_sec" ]; then
        awk -v p="\$_p" -v s="\$_sec" 'index(\$0, s "=") == 1 || index(\$0, s ".") == 1 { print p "." \$0; f=1 } END { if (!f) exit 1 }' "\$_cfgdir/\$_p"
        exit \$?
    fi
    awk -v p="\$_p" '{ print p "." \$0 }' "\$_cfgdir/\$_p"
    exit 0
fi
[ "\$1" = "get" ] && shift
_k="\$1"; _p="\${_k%%.*}"; _r="\${_k#*.}"
[ -f "\$_cfgdir/\$_p" ] || exit 1
_v=\$(awk -F= -v k="\$_r" '\$1==k { sub(/^[^=]*=/, ""); print; f=1 } END { if (!f) exit 1 }' "\$_cfgdir/\$_p") || exit 1
printf '%s\n' "\$_v"
UCI6EOF
            chmod +x "$_tm6/bin/uci"
            printf '1\n' > "$_tm6/ep_seq"
            : > "$_tm6/net_apply_cnt"
            : > "$_tm6/dhcp_apply_cnt"
            _f6_rc=0
            (
                set +u
                PATH="$_tm6/bin:$PATH"
                _DD_SECRET_TMPS=""; WIFI_HELPER="/nonexistent"
                MESH_UCI="doanduy_mesh"
                if [ "$_p6_case" = "6h_fw_reload_fail" ]; then
                    DOANDUY_MESH_TEST_SKIP_KERNEL=""
                else
                    DOANDUY_MESH_TEST_SKIP_KERNEL=1
                fi
                ACTION_EPOCH_FILE="$_tm6/run/act_ep"; echo 1 > "$ACTION_EPOCH_FILE"
                NODE_WORKER_EPOCH_FILE="$_tm6/run/auto_mesh_epoch"
                TEMP_MASTER_FLAG="$_tm6/run/tm_flag"
                IDLE_FLAG_FILE="$_tm6/no_idle"; WIRED_WAN_MARKER="$_tm6/no_wwan"; FLAT_L2_NODE_TUN="dd_l2_tun_none"
                AP_ROAM_SNAP_FILE="$_tm6/roam_snap"
                NODE_SVC_STATE_FILE="$_tm6/saved_svc"; NODE_PAUSED_FLAG="$_tm6/paused"; NODE_SVC_MODE_FILE="$_tm6/svc_mode"; NODE_SVC_L3_PENDING="$_tm6/l3_pend"
                ONBOARD_GW_FILE="$_tm6/no_ogw"
                DOANDUY_ADSHIELD_INTENT_LOCK="$_tm6/lock/intent.lock"; ADSHIELD_INTENT_LOCK="$_tm6/lock/intent.lock"
                CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; CFG_NODE_IP="192.168.1.14"; DEFAULT_NODE_IP="192.168.1.14"; CFG_DONOR_UPLINK=1; CFG_MODE="node"; CFG_ENABLED="1"
                is_r1_lan_tunnel_active() { return 1; }
                _bump_role_epoch() { _s=$(cat "$_tm6/ep_seq"); _s=$((_s + 1)); echo "$_s" > "$_tm6/ep_seq"; echo "$_s"; }
                get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; CFG_ALWAYS_ON=0; CFG_DONOR_UPLINK=1; CFG_SSID="DOANDUY_MESH"; CFG_KEY="TestStrongKey#2026"; }
                ensure_mesh_uci() { :; }
                clear_mesh_mgmt_aliases() { :; }
                _get_lan_l3_device() { echo br-lan; }
                _mesh_sync_ctrl_marp() { :; }
                _mesh_teardown_ctrl_donor_peers() { echo "TEARDOWN_DONOR" >> "$_tm6/mwan.log"; }
                set_bridge_stp_prio() { :; }
                radio_supports_channel() { return 0; }
                get_best_mesh_radio() { echo radio1; }
                get_upstream_gateway() { echo 192.168.1.1; }
                _mesh_is_l2_mode_active() { return 1; }
                if [ "$_p6_case" = "6a" ] || [ "$_p6_case" = "6d_dhcp" ] || [ "$_p6_case" = "6h_fw_reload_fail" ]; then
                    _mesh_should_use_flat_l2() { return 1; }
                else
                    _mesh_should_use_flat_l2() { return 0; }
                fi
                pick_free_node_ip() { echo 192.168.1.14; }
                _mesh_mono_uptime_int() { echo 100; }
                _mesh_wops_begin() { echo "$_tm6/wops"; : > "$_tm6/wops"; }
                _mesh_wops_emit() { echo "$1" >> "$_tm6/wops"; }
                _mesh_wops_commit() {
                    if [ "$_p6_case" = "6c" ] || [ "$_p6_case" = "6c_anon" ] || [ "$_p6_case" = "6c_anon_shift" ]; then
                        _mesh_uci_apply_isolated wireless "$1" || true
                        if [ "$_p6_case" = "6c_anon_shift" ]; then
                            # Simulate anonymous index shift: @wifi-iface[0] removed, @wifi-iface[1] shifted down to @wifi-iface[0]
                            awk '!/^@wifi-iface\[0\][=.]/' "$_tm6/cfg/wireless" | sed 's/@wifi-iface\[1\]/@wifi-iface[0]/g' > "$_tm6/cfg/wireless.shf" && mv -f "$_tm6/cfg/wireless.shf" "$_tm6/cfg/wireless"
                        fi
                        rm -f "$1" 2>/dev/null || true
                        return 3
                    fi
                    if [ "$_p6_case" = "6h_fw_reload_fail" ] || [ "$_p6_case" = "6i_wifi_reload_fail" ]; then
                        _mesh_uci_apply_isolated wireless "$1" || true
                        rm -f "$1" 2>/dev/null || true
                        return 0
                    fi
                    return 1
                }
                if [ "$_p6_case" = "6c_anon" ]; then
                    doanduy_uci_read_committed() {
                        _dp="$1"; _dout="$2"
                        [ "$_dp" = "wireless" ] || return 1
                        cat > "$_dout" <<'WRA6EOF'
config wifi-device 'radio1'
	option type 'mac80211'

config wifi-iface 'mesh_backhaul_ap'
	option disabled '0'

config wifi-iface
	option device 'radio1'
	option mode 'ap'
	option encryption 'psk2'
	option ieee80211r '0'
WRA6EOF
                        return 0
                    }
                fi
                if [ "$_p6_case" = "6e" ]; then
                    mktemp() {
                        case "$*" in *dd_mesh_anroam*) return 1 ;; esac
                        command mktemp "$@"
                    }
                fi
                has_existing_active_sta() { return 1; }
                is_key_rotation_acknowledged() { return 1; }
                _is_uci_bool_true() { [ "$1" = "1" ] || [ "$1" = "true" ] || [ "$1" = "yes" ]; }
                heal_invalid_radio_channels() { echo 0; }
                maximize_mesh_radio_perf() { echo 0; }
                maximize_all_5g_radios() { echo 0; }
                isolate_nss_offload_sta_radio() { echo 0; }
                if [ "$_p6_case" != "6c" ] && [ "$_p6_case" != "6c_anon" ] && [ "$_p6_case" != "6c_anon_shift" ]; then
                    configure_roaming_on_user_aps() { echo 0; }
                fi
                optimize_2g_channel() { echo 0; }
                ping() { return 0; }
                optimize_hw_offload() { :; }
                ensure_node_system_hygiene() { :; }
                safe_wifi_reload() { return 0; }
                safe_wifi_reload_sync() {
                    if [ "$_p6_case" = "6i_wifi_reload_fail" ]; then
                        echo "wreload" >> "$_tm6/wreload.log"
                        [ "$(wc -l < "$_tm6/wreload.log" | tr -d ' ')" -eq 1 ] && return 1
                    fi
                    return 0
                }
                _mesh_resolve_adshield_confdirs() { echo "$_tm6/no_ad"; }
                has_local_modem_hw() { return 1; }
                _mesh_write_public_tmp_safe() { printf '%s\n' "$1" > "$NODE_SVC_MODE_FILE"; }
                _mesh_write_run_file() { printf '%s\n' "$2" > "$1"; }
                _spawn_delayed_node_net_worker() { :; }
                fetch_http_fast() { echo ""; }
                _record_pre_mesh_dhcp_snapshot() {
                    _dops6=$(mktemp "$_tm6/dsnp.XXXXXX")
                    printf 'set mesh.pre_mesh_dhcp_saved=1\nset mesh.pre_mesh_dhcp_ignore=1\n' > "$_dops6"
                    _mesh_uci_apply_isolated "$MESH_UCI" "$_dops6"
                    rm -f "$_dops6"
                }
                # 6a exercises REAL subshell FD-7 boundary!
                with_dnsmasq_lock() { ( "$@" ); }
                eval "$(sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$_am")"
                _mesh_uci_get_committed() {
                    local _p="$1" _r="$2"
                    [ -f "$_tm6/cfg/$_p" ] || return 1
                    awk -F= -v k="$_r" '$1==k { sub(/^[^=]*=/, ""); print; f=1 } END { if (!f) exit 1 }' "$_tm6/cfg/$_p"
                }
                _mesh_uci_opt_confirmed_absent() {
                    [ -z "$(_mesh_uci_get_committed "$1" "$2" 2>/dev/null)" ]
                }
                _mesh_uci_apply_isolated() {
                    local _p="$1" _f="$2" _st="" _op="" _rest="" _k="" _v="" _nc=0 _dc=0 _ret=0
                    if [ "$_p6_case" = "6a" ] && [ "$_p" = "dhcp" ]; then
                        return 1
                    fi
                    if [ "$_p6_case" = "6b" ] && [ "$_p" = "network" ]; then
                        _nc=$(cat "$_tm6/net_apply_cnt" 2>/dev/null || echo 0)
                        _nc=$((_nc + 1))
                        echo "$_nc" > "$_tm6/net_apply_cnt"
                        [ "$_nc" -ge 2 ] && return 1
                    fi
                    if [ "$_p6_case" = "6d_net" ] && [ "$_p" = "network" ]; then
                        _nc=$(cat "$_tm6/net_apply_cnt" 2>/dev/null || echo 0)
                        _nc=$((_nc + 1))
                        echo "$_nc" > "$_tm6/net_apply_cnt"
                        [ "$_nc" -eq 1 ] && _ret=3
                    fi
                    if [ "$_p6_case" = "6d_dhcp" ] && [ "$_p" = "dhcp" ]; then
                        _dc=$(cat "$_tm6/dhcp_apply_cnt" 2>/dev/null || echo 0)
                        _dc=$((_dc + 1))
                        echo "$_dc" > "$_tm6/dhcp_apply_cnt"
                        [ "$_dc" -eq 1 ] && _ret=4
                    fi
                    if [ "$_p6_case" = "6g_fw_rc3" ] && [ "$_p" = "firewall" ]; then
                        return 3
                    fi
                    _st="$_tm6/cfg/$_p"
                    [ -f "$_st" ] || : > "$_st"
                    while IFS=' ' read -r _op _rest; do
                        [ -n "$_op" ] || continue
                        case "$_op" in
                            delete)
                                _k="$_rest"
                                awk -F= -v k="$_k" '$1!=k && index($1, k ".")!=1' "$_st" > "$_st.tmp" && mv -f "$_st.tmp" "$_st"
                                ;;
                            set)
                                _k="${_rest%%=*}"; _v="${_rest#*=}"
                                awk -F= -v k="$_k" '$1!=k' "$_st" > "$_st.tmp" && printf '%s=%s\n' "$_k" "$_v" >> "$_st.tmp" && mv -f "$_st.tmp" "$_st"
                                ;;
                            add_list)
                                _k="${_rest%%=*}"; _v="${_rest#*=}"
                                awk -F= -v k="$_k" -v v="$_v" 'BEGIN{f=0} $1==k{sub(/^[^=]*=/,""); print k "=" $0 " " v; f=1; next} {print} END{if(!f) print k "=" v}' "$_st" > "$_st.tmp" && mv -f "$_st.tmp" "$_st"
                                ;;
                        esac
                    done < "$_f"
                    return "$_ret"
                }
                log_mesh() { :; }
                for _fn in get_active_role record_pre_mesh_lan sync_node_services apply_node_role _record_ap_field_orig configure_roaming_on_user_aps _is_mesh_owned_lan_rescue; do
                    if [ "$_p6_case" != "6c" ] && [ "$_p6_case" != "6c_anon" ] && [ "$_p6_case" != "6c_anon_shift" ] && { [ "$_fn" = "_record_ap_field_orig" ] || [ "$_fn" = "configure_roaming_on_user_aps" ]; }; then
                        continue
                    fi
                    sed -n "/^${_fn}() {\$/,/^}\$/p" "$_am" | sed -e "s|/etc/init.d/doanduy_mwan|$_tm6/bin/mock_mwan_init|g" -e "s|/usr/bin/doanduy_mwan|$_tm6/bin/mock_mwan_bin|g" -e "s|/etc/init.d/|$_tm6/initd/|g" -e "s|/etc/config/adshield_status|$_tm6/etc/status|g" -e "s|/usr/bin/adshield|$_tm6/no_adshield|g" > "$_tm6/fn6_${_fn}.sh"
                    . "$_tm6/fn6_${_fn}.sh"
                done
                apply_node_role "DOANDUY_MESH" "36" "DE:D8:7C:54:8C:D8" "radio1" "1"
            ) || _f6_rc=$?
            [ "$_f6_rc" -eq 1 ]
            if [ "$_p6_case" = "6a" ]; then
                { _ng_rc=0; grep -q '^mesh\.pre_mesh_dhcp_saved=' "$_tm6/cfg/doanduy_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            elif [ "$_p6_case" = "6b" ]; then
                grep -qx 'mesh.mesh_owned_lan=1' "$_tm6/cfg/doanduy_mesh"
                grep -qx 'mesh.pre_mesh_lan_ip=192.168.1.1' "$_tm6/cfg/doanduy_mesh"
            elif [ "$_p6_case" = "6c" ]; then
                { _ng_rc=0; grep -q '^mesh_sta=' "$_tm6/cfg/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                grep -qx 'mesh_backhaul_ap=wifi-iface' "$_tm6/cfg/wireless"
                grep -qx 'default_radio1.ieee80211r=0' "$_tm6/cfg/wireless"
                for _ro in ft_over_ds ft_psk_generate_local mobility_domain disassoc_low_ack ieee80211k ieee80211v bss_transition ieee80211w; do
                    { _ng_rc=0; grep -q "^default_radio1\.${_ro}=" "$_tm6/cfg/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                done
                [ ! -e "$_tm6/roam_snap" ]
                _gar6=$(
                    PATH="$_tm6/bin:$PATH"; MESH_UCI="doanduy_mesh"; IDLE_FLAG_FILE="$_tm6/no_idle"; WIRED_WAN_MARKER="$_tm6/no_wwan"; FLAT_L2_NODE_TUN="dd_l2_tun_none"
                    get_mesh_cfg() { CFG_ENABLED=1; CFG_MODE=node; }
                    _mesh_is_l2_mode_active() { return 1; }
                    . "$_tm6/fn6_get_active_role.sh"
                    get_active_role
                )
                [ "$_gar6" = "controller" ]
            elif [ "$_p6_case" = "6c_anon" ]; then
                { _ng_rc=0; grep -q '^mesh_sta=' "$_tm6/cfg/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                grep -qx 'mesh_backhaul_ap=wifi-iface' "$_tm6/cfg/wireless"
                grep -qxF '@wifi-iface[0]=wifi-iface' "$_tm6/cfg/wireless"
                grep -qxF '@wifi-iface[0].ieee80211r=0' "$_tm6/cfg/wireless"
                for _ro in ft_over_ds ft_psk_generate_local mobility_domain disassoc_low_ack ieee80211k ieee80211v bss_transition ieee80211w; do
                    { _ng_rc=0; grep -qF "@wifi-iface[0].${_ro}=" "$_tm6/cfg/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                done
                [ ! -e "$_tm6/roam_snap" ]
            elif [ "$_p6_case" = "6c_anon_shift" ]; then
                # After shift @wifi-iface[1]->@wifi-iface[0], rollback resolves @anon_ap#0 to shifted @wifi-iface[0] and restores ieee80211r=0
                grep -qxF '@wifi-iface[0]=wifi-iface' "$_tm6/cfg/wireless"
                grep -qxF '@wifi-iface[0].ieee80211r=0' "$_tm6/cfg/wireless"
                for _ro in ft_over_ds ft_psk_generate_local mobility_domain disassoc_low_ack ieee80211k ieee80211v bss_transition ieee80211w; do
                    { _ng_rc=0; grep -qF "@wifi-iface[0].${_ro}=" "$_tm6/cfg/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                done
                [ ! -e "$_tm6/roam_snap" ]
            elif [ "$_p6_case" = "6h_fw_reload_fail" ]; then
                [ "$(wc -l < "$_tm6/fw_reload.log" | tr -d ' ')" -eq 2 ]
                grep -qx 'mesh_uplink_zone.forward=ACCEPT' "$_tm6/cfg/firewall"
                grep -qx 'mesh_voice_dnat.dest_ip=192.168.1.1' "$_tm6/cfg/firewall"
                [ -f "$_tm6/run/tm_flag" ]
                { _ng_rc=0; grep -qE 'TEARDOWN_DONOR|MWAN_(INIT|BIN):(stop|disable|cleanup)' "$_tm6/mwan.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            elif [ "$_p6_case" = "6i_wifi_reload_fail" ]; then
                [ "$(wc -l < "$_tm6/wreload.log" | tr -d ' ')" -eq 2 ]
                { _ng_rc=0; grep -q '^mesh_sta=' "$_tm6/cfg/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                grep -qx 'mesh_backhaul_ap=wifi-iface' "$_tm6/cfg/wireless"
                [ -f "$_tm6/run/tm_flag" ]
                { _ng_rc=0; grep -qE 'TEARDOWN_DONOR|MWAN_(INIT|BIN):(stop|disable|cleanup)' "$_tm6/mwan.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            elif [ "$_p6_case" = "6d_net" ]; then
                [ "$(cat "$_tm6/net_apply_cnt" 2>/dev/null || echo 0)" -ge 2 ]
                grep -qx 'lan_rescue.force_link=1' "$_tm6/cfg/network"
                { _ng_rc=0; grep -q '^mesh_uplink=' "$_tm6/cfg/network" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                { _ng_rc=0; grep -q '^mesh\.mesh_owned_lan=' "$_tm6/cfg/doanduy_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
                _lr_rc=0
                (
                    _mesh_uci_get_committed() {
                        local _p="$1" _r="$2"
                        [ -f "$_tm6/cfg/$_p" ] || return 1
                        awk -F= -v k="$_r" '$1==k { sub(/^[^=]*=/, ""); print; f=1 } END { if (!f) exit 1 }' "$_tm6/cfg/$_p"
                    }
                    _get_lan_l3_device() { echo br-lan; }
                    . "$_tm6/fn6__is_mesh_owned_lan_rescue.sh"
                    _is_mesh_owned_lan_rescue
                ) || _lr_rc=$?
                [ "$_lr_rc" -eq 0 ]
            elif [ "$_p6_case" = "6d_dhcp" ]; then
                [ "$(cat "$_tm6/dhcp_apply_cnt" 2>/dev/null || echo 0)" -ge 2 ]
                grep -qx 'lan.ignore=1' "$_tm6/cfg/dhcp"
                grep -qx 'lan.leasetime=12h' "$_tm6/cfg/dhcp"
                { _ng_rc=0; grep -q '^mesh\.pre_mesh_dhcp_saved=' "$_tm6/cfg/doanduy_mesh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            elif [ "$_p6_case" = "6e" ]; then
                grep -qx 'existing_ap|ieee80211r|0|1' "$_tm6/roam_snap"
                [ ! -e "$_tm6/saved_svc" ]
                [ ! -e "$_tm6/paused" ]
                { _ng_rc=0; grep -q '^mesh_uplink=' "$_tm6/cfg/network" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            elif [ "$_p6_case" = "6f_fw" ] || [ "$_p6_case" = "6g_fw_rc3" ]; then
                grep -qx 'mesh_uplink_zone.forward=ACCEPT' "$_tm6/cfg/firewall"
                grep -qx 'mesh_uplink_zone.masq=1' "$_tm6/cfg/firewall"
                grep -qx 'mesh_lan_to_uplink.dest=mesh_uplink' "$_tm6/cfg/firewall"
                grep -qx 'mesh_voice_dnat.dest_ip=192.168.1.1' "$_tm6/cfg/firewall"
                { _ng_rc=0; grep -q '^mesh_uplink_allow_bh_gre=' "$_tm6/cfg/firewall" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
            fi
        done
    )

    echo "[PASS] r273 controller/standalone guards, real barrier, FD-5 epoch gating, R6 epoch-fail & R7 promotion/recovery/wops gates"
    # Verify Round-18 P1 #5 unconditionally (real OpenWrt combined named+anonymous @wifi-iface[N] index shift):
    _j18=$(mktemp -d)
    mkdir -p "$_j18/cfg" "$_j18/delta" "$_j18/bin"
    cat > "$_j18/cfg/wireless" <<'W18EOF'
config wifi-device 'radio1'
	option type 'mac80211'

config wifi-iface 'mesh_sta'
	option device 'radio1'
	option mode 'sta'

config wifi-iface
	option device 'radio1'
	option mode 'ap'
	option ieee80211r '1'
W18EOF
    cat > "$_j18/bin/uci" <<'U18EOF'
#!/bin/sh
_cdir=""; _tdir=""
while [ $# -gt 0 ]; do
    case "$1" in
        -c) _cdir="$2"; shift 2 ;;
        -t) _tdir="$2"; shift 2 ;;
        -q) shift ;;
        *) break ;;
    esac
done
_cmd="${1:-}"; shift || true
_arg="${1:-}"
_pkg="${_arg%%.*}"; _rest="${_arg#*.}"
_f="${_cdir}/${_pkg}"
[ -f "$_f" ] || exit 1
case "$_cmd" in
    delete)
        awk -v target="$_rest" '
            /^[ \t]*config[ \t]+/ {
                s=$3; gsub(/[\047"]/, "", s)
                skip = (s == target)
            }
            !skip { print }
        ' "$_f" > "$_f.tmp" && mv -f "$_f.tmp" "$_f"
        ;;
    set|add_list|del_list)
        exit 0
        ;;
    show)
        awk -v p="$_pkg" '
            /^[ \t]*config[ \t]+/ {
                t=$2; s=$3; gsub(/[\047"]/, "", s)
                c=idx[t]+0; idx[t]=c+1
                if (s == "") cur="@" t "[" c "]"
                else cur=s
                print p "." cur "=" t
                next
            }
            /^[ \t]*option[ \t]+/ {
                k=$2; v=$0; sub(/^[ \t]*option[ \t]+[^ \t]+[ \t]+/, "", v); gsub(/^\047|\047$/, "", v)
                print p "." cur "." k "=\047" v "\047"
            }
        ' "$_f"
        ;;
    *) exit 1 ;;
esac
U18EOF
    chmod +x "$_j18/bin/uci"
    printf 'delete mesh_sta\n' > "$_j18/base.ops"
    printf '@anon_ap#0|ieee80211r|0\n' > "$_j18/ap_pre"
    (
        set -eu
        PATH="$_j18/bin:$PATH"
        _an_ap_pre_file="$_j18/ap_pre"
        _AN_WRB_BASE="$_j18/base.ops"
        _AN_WRB_PF_MARK="$_j18/pf.mark"
        _mesh_uci_get_committed() { return 1; }
        _fn_res=$(awk '/^\t_an_resolve_anon_ap_sec\(\) \{/,/^\t\}$/' "$_am")
        _fn_pf=$(awk '/^\t_an_wireless_rb_preflight\(\) \{/,/^\t\}$/' "$_am")
        eval "$_fn_res"
        eval "$_fn_pf"
        _an_wireless_rb_preflight "$_j18/cfg" "wireless" "$_j18/delta" "$_j18/out.ops"
    )
    [ -f "$_j18/pf.mark" ]
    grep -qx 'delete mesh_sta' "$_j18/out.ops"
    grep -qxF 'set @wifi-iface[0].ieee80211r=0' "$_j18/out.ops"
    # Verify Round-19 P1 #3: _an_fw_l3_matches rejects missing GRE target=ACCEPT or missing DNAT target=DNAT
    (
        set -eu
        dnat_tgt="192.168.1.1"; sub_lan_ip="192.168.1.14"; _n_underlay_ip="172.31.253.14"
        eval "$(awk '/^\t_an_fw_l3_matches\(\) \{/,/^\t\}$/' "$_am")"
        _mock_fw_val() {
            case "$1" in
                mesh_uplink_zone.name|mesh_uplink_zone.network|mesh_lan_to_uplink.dest|mesh_uplink_to_lan.src|mesh_uplink_allow_gw.src|mesh_uplink_deny_bh.src|mesh_uplink_allow_lan_mgmt.src|mesh_uplink_allow_gre.src|mesh_uplink_allow_lan_icmp.src|mesh_voice_dnat.dest) echo "mesh_uplink" ;;
                mesh_uplink_zone.input|mesh_uplink_deny_bh.target) echo "REJECT" ;;
                mesh_uplink_zone.output|mesh_uplink_zone.forward|mesh_uplink_allow_gw.target|mesh_uplink_allow_lan_mgmt.target|mesh_uplink_allow_gre.target|mesh_uplink_allow_lan_icmp.target) echo "ACCEPT" ;;
                mesh_uplink_zone.masq|mesh_uplink_zone.mtu_fix) echo "1" ;;
                mesh_uplink_zone.masq_dest) echo "!192.168.0.0/16 !10.0.0.0/8 !172.16.0.0/12" ;;
                mesh_lan_to_uplink.src|mesh_uplink_to_lan.dest|mesh_voice_dnat.src) echo "lan" ;;
                mesh_uplink_allow_gw.src_ip|mesh_voice_dnat.dest_ip) echo "$dnat_tgt" ;;
                mesh_uplink_allow_gw.proto) echo "all" ;;
                mesh_uplink_deny_bh.src_ip) echo "172.31.252.0/23 172.31.250.0/24" ;;
                mesh_uplink_deny_bh.proto) echo "tcp icmp" ;;
                mesh_uplink_allow_lan_mgmt.src_ip|mesh_uplink_allow_lan_icmp.src_ip) echo "192.168.0.0/16 10.0.0.0/8 172.16.0.0/12" ;;
                mesh_uplink_allow_lan_mgmt.proto) echo "tcp" ;;
                mesh_uplink_allow_lan_mgmt.dest_port) echo "80 443 22" ;;
                mesh_uplink_allow_gre.proto) echo "47" ;;
                mesh_uplink_allow_lan_icmp.proto) echo "icmp" ;;
                mesh_uplink_allow_lan_icmp.icmp_type) echo "echo-request" ;;
                mesh_voice_dnat.proto) echo "udp" ;;
                mesh_voice_dnat.src_dport|mesh_voice_dnat.dest_port) echo "8995" ;;
                mesh_voice_dnat.src_dip) echo "$sub_lan_ip" ;;
                mesh_voice_dnat.target) echo "DNAT" ;;
                *) echo "" ;;
            esac
        }
        _mesh_uci_get_committed() { _mock_fw_val "$2"; }
        _an_fw_l3_matches
        _mesh_uci_get_committed() { [ "$2" = "mesh_uplink_allow_gre.target" ] && return 1; _mock_fw_val "$2"; }
        if _an_fw_l3_matches; then exit 1; fi
        _mesh_uci_get_committed() { [ "$2" = "mesh_voice_dnat.target" ] && return 1; _mock_fw_val "$2"; }
        if _an_fw_l3_matches; then exit 1; fi
    )
    # Verify _mesh_uci_opt_confirmed_absent fails closed on read/lock error (rc=2) and succeeds only on missing pkg (rc=1) or absent opt
    (
        PATH="$_j18/bin:$PATH"
        _db_fn=$(mktemp)
        sed -n '/^_mesh_uci_opt_confirmed_absent() {$/,/^}/p' "$_am" > "$_db_fn"
        . "$_db_fn"
        rm -f "$_db_fn"
        doanduy_uci_read_committed() { return 1; }
        if _mesh_uci_opt_confirmed_absent dropbear main.Interface; then exit 1; fi
        doanduy_uci_read_committed() { return 2; }
        _mesh_uci_opt_confirmed_absent dropbear main.Interface
        doanduy_uci_read_committed() { printf "config dropbear 'main'\n\toption Port '22'\n" > "$2"; return 0; }
        _mesh_uci_opt_confirmed_absent dropbear main.Interface
        doanduy_uci_read_committed() { printf "config dropbear 'main'\n\toption Interface 'lan'\n" > "$2"; return 0; }
        if _mesh_uci_opt_confirmed_absent dropbear main.Interface; then exit 1; fi
        # Verify against real doanduy_uci_tx.sh implementation on missing package file
        _utx_tmp=$(mktemp -d)
        DOANDUY_UCI_CFG_DIR="$_utx_tmp/etc"
        DOANDUY_UCI_LOCK_DIR="$_utx_tmp/lock"
        DOANDUY_NO_FLOCK_TEST=1
        mkdir -p "$DOANDUY_UCI_CFG_DIR" "$DOANDUY_UCI_LOCK_DIR"
        . "luci-app-doanduy-modem/root/usr/lib/doanduy_uci_tx.sh"
        _mesh_uci_opt_confirmed_absent dropbear main.Interface
        rm -rf "$_utx_tmp"
    )
    rm -rf "$_j18"
    # Verify mesh_probe donor_rat / donor_auth signature parity with auto_mesh _mesh_donor_auth_sig
    _mp_f="luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe"
    grep -q 'ddmesh-donor-v1|' "$_mp_f"
    grep -q 'd\.donor_rat' "$_mp_f"
    grep -q 'd\.donor_auth' "$_mp_f"
    grep -q 'donor_meta_mesh_donor_' "$_am"
    _ds_tmp=$(mktemp)
    sed -n '/^_mesh_donor_auth_sig() {$/,/^}/p' "$_am" > "$_ds_tmp"
    _ds_out=$(. "$_ds_tmp"; _mesh_donor_auth_sig "TestKey123" "DOANDUY_MESH" "aa:bb:cc:dd:ee:11" "1700000100" "n1" "5g" "2")
    rm -f "$_ds_tmp"
    _ds_exp=$(printf 'ddmesh-donor-v1|%s|%s|%s|%s|%s|%s|%s' "TestKey123" "DOANDUY_MESH" "AA:BB:CC:DD:EE:11" "1700000100" "n1" "5g" "2" | sha256sum | awk '{print $1}')
    [ "$_ds_out" = "$_ds_exp" ]
)
