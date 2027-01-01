#!/bin/sh
set -eu
root=luci-app-doanduy-modem/root/usr
eval "$(sed -n '/^_mesh_pick_wired_ip() {$/,/^}$/p' "$root/bin/auto_mesh")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
MESH_SYS_NET="$tmp/sys"
mkdir -p "$MESH_SYS_NET/eth0"
carrier="$MESH_SYS_NET/eth0/carrier"
echo 1 > "$carrier"
pick() { _mesh_pick_wired_ip eth0 192.168.1.11 "$1" "$2" 7; }
if (PATH=/nonexistent; awk() { return 0; }; pick '' ''); then exit 1; fi
arping() { echo 0 > "$carrier"; return 0; }
if pick "" ""; then exit 1; fi
arping() { return 0; }
if pick "" ""; then exit 1; fi
echo 1 > "$carrier"
arping() { return 1; }
if pick '' ''; then exit 1; fi
arping() { return 2; }
if pick '' ''; then exit 1; fi
arping() { [ "$8" = "192.168.1.58" ]; }
[ "$(pick '' '')" = 192.168.1.58 ]
arping() { return 0; }
if _mesh_pick_wired_ip eth0 999.1.2.3 "" "" 1; then exit 1; fi
[ "$(pick 192.168.1.99 '')" = 192.168.1.99 ]
[ "$(pick 192.168.1.11 '["192.168.1.10"]')" = 192.168.1.12 ]
[ "$(pick 192.168.2.99 '')" = 192.168.1.10 ]
echo 'PASS wired pool, gateway, topology, preferred IP, missing tool and probe errors'

# Stop at the first operation that would publish a new role.
(
	eval "$(sed -n '/^apply_wired_node_role() {$/,/^	local _my_role_ep=/p' "$root/bin/auto_mesh")
	return 42
	}"
	ACTION_EPOCH_FILE="$tmp/no_act_ep"
	is_r1_lan_tunnel_active() { return 1; }
	get_mesh_cfg() { CFG_NODE_IP=""; WIRED_MESH_TOPO=""; }
	get_mac_seed_oct() { echo 7; }
	_get_role_epoch() { echo 1; }
	log_mesh() { :; }
	arping() { return 1; }
	rc=0
	apply_wired_node_role eth0 192.168.1.1 1 || rc=$?
	[ "$rc" = 1 ]
	rc=0
	apply_wired_node_role eth0 192.168.1.1 2 || rc=$?
	[ "$rc" = 42 ]
)
echo 'PASS wired preflight blocks exhausted static pool and preserves DHCP path'

eval "$(sed -n '/^set_job_state() {$/,/^}$/p' "$root/bin/doanduy_ota")"
JOB_FILE="$tmp/job"
json_escape() { printf '%s' "$1"; }
chmod() { return 0; }
set_job_state idle ready app 100
prev=$(cat "$JOB_FILE")
case "$prev" in *'"state":"idle"'*) ;; *) exit 1 ;; esac
if (chmod() { return 1; }; set_job_state bad bad app 0); then exit 1; fi
if (mktemp() { return 1; }; set_job_state bad bad app 0); then exit 1; fi
if (mv() { return 1; }; set_job_state bad bad app 0); then exit 1; fi
if (mv() { exit 99; }; set_job_state interrupted bad app 1); then exit 1; fi
[ "$(cat "$JOB_FILE")" = "$prev" ]
echo 'PASS OTA job publication retains previous state on failure'

eval "$(sed -n '/^_ota_health() {$/,/^}$/p' "$root/libexec/rpcd/doanduy.ota")"
eval "$(sed -n '/^rotate_log_if_needed() {$/,/^}$/p; /^wd_lock_is_free() {$/,/^}$/p' "$root/bin/smart_modem_watchdog.sh")"
LOG_FILE="$tmp/mock.log"
awk 'BEGIN {for (i=1;i<=5000;i++) print "test-watchdog",i}' > "$LOG_FILE"
rotate_log_if_needed
[ "$(wc -l < "$LOG_FILE")" -eq 100 ]
[ "$(tail -n 1 "$LOG_FILE")" = "test-watchdog 5000" ]
: > "$tmp/lock"
flock() { return 1; }
if wd_lock_is_free "$tmp/lock"; then exit 1; fi
flock() { return 0; }
wd_lock_is_free "$tmp/lock"
echo 'PASS watchdog rotation and mocked lock contention'

tail() { printf '%s\n' '[Tầng 3 Thành Công] secret' 'chưa nhận IP' '[Tầng 4 Báo Cáo]'; }
df() { printf 'header\nfs 100 30 70 30%% /\n'; }
out=$(_ota_health)
case "$out" in *secret*) exit 1 ;; *'"events":"350"'*'"tmp_kb":70'*) ;; *) echo "$out"; exit 1 ;; esac
echo 'PASS health summary excludes raw logs'

# One lock for both channels, one successful run per overnight window.
(
	export TZ=UTC0
	STATE_FILE="$tmp/state"
	: > "$tmp/mesh"
	eval "$(sed -n '/^cmd_cron_tick() {$/,/^}$/p; /^cmd_mesh_upgrade() {$/,/^}$/p' "$root/bin/doanduy_ota" | sed 's|/tmp/auto_mesh_status.json|$tmp/mesh|g')"
	read_uci_cfg() { CFG_INTERVAL=6; CFG_MESH=1; CFG_MODE=auto_all; CFG_NIGHT=23:25; }
	date() {
		case "$1" in
			+%s) echo "$epoch" ;;
			+%H|+%M) command date -u -d "@$epoch" "$1" ;;
			*) command date "$@" ;;
		esac
	}
	jsonfilter() {
		case "$*" in
			*peers*) : ;;
			*role*) echo controller ;;
			*checked_at*) echo "$epoch" ;;
			*) echo true ;;
		esac
	}
	lua() { :; }
	cmd_notify() { :; }
	cmd_check() { return "$failed"; }
	acquire_lock() { [ "$LOCK_OWNED" = 0 ] || return 1; LOCK_OWNED=1; }
	release_lock() { LOCK_OWNED=0; }
	cmd_upgrade_app() { [ "$1" = --lock-held ] && calls="$calls A"; }
	cmd_upgrade_rom() { [ "$1" = --lock-held ] && calls="$calls R"; }
	doanduy_uci_tx_ops_argv() { LAST_AUTO_DATE="${3##*=}"; }
	epoch=1798068600 failed=1 LOCK_OWNED=0 calls="" LAST_AUTO_DATE=""
	if cmd_cron_tick; then exit 1; fi
	[ -z "$LAST_AUTO_DATE$calls" ]
	release_lock
	failed=0
	cmd_cron_tick
	[ "$calls" = " A R" ] && [ "$LAST_AUTO_DATE" = 2026-12-23 ] || exit 1
	release_lock
	epoch=1798070400
	cmd_cron_tick
	[ "$calls" = " A R" ]
)
echo 'PASS overnight OTA retries, shared App/ROM lock and midnight deduplication'
