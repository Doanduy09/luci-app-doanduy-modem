#!/bin/sh
# [VERIFIED-GOLDEN: part4-tailscale-auto-provisioner | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Universal Tailscale Auto-Provisioner & Debian VM Mesh Bridge
. /usr/share/libubox/jshn.sh
for _txl in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh "$(dirname "$0")/../lib/doanduy_uci_tx.sh" "$(dirname "$0")/../../lib/doanduy_uci_tx.sh"; do
	[ -n "$_txl" ] && [ -r "$_txl" ] && { . "$_txl"; break; }
done

LOCK_FILE="/var/run/doanduy_remote_auto.lock"
TS_PROFILE_LOCK="/var/run/doanduy_ts_profile.lock"
TS_PRIV_ROOT="/etc/tailscale/.doanduy_ts_priv"
TS_RUNTIME_DIR="${DOANDUY_RUN_DIR:-/var/run/doanduy}/tailscale"
TS_FUNNEL_LOG="${TS_RUNTIME_DIR}/ts_funnel.log"
TS_ACTIVE_MARKER="${TS_PRIV_ROOT}/active_tx"
TS_PENDING_MARKER="${TS_PRIV_ROOT}/pending_bak"
TS_PENDING_FUNNEL="${TS_PRIV_ROOT}/pending_funnel"
TS_AUTH_TMP_ROOT="/var/run/doanduy_ts_auth"
TS_AUTH_BOOT_FLAG="/var/run/doanduy_ts_auth_boot"
TS_ROT_QUEUE_DIR="${TS_ROT_QUEUE_DIR:-/var/run/doanduy_ts_rot}"
TS_ROT_Q_LOCK="${TS_ROT_QUEUE_DIR}/.queue.lock"
TS_ROT_WORKER_LOCK="${TS_ROT_QUEUE_DIR}/.worker.lock"
TS_ROT_LATEST_FILE="${TS_ROT_QUEUE_DIR}/latest_req_id"
TS_ROT_REQ_FILE="${TS_ROT_QUEUE_DIR}/pending_tx.json"
TS_ROT_STATUS_FILE="${TS_ROT_QUEUE_DIR}/status"
TS_ROT_MAX_ATTEMPTS="${TS_ROT_MAX_ATTEMPTS:-24}"
TS_ROT_RETRY_SLEEP="${TS_ROT_RETRY_SLEEP:-5}"
TS_LOCALAPI_SOCK="${TS_LOCALAPI_SOCK:-}"
VAULT_LOCK="${VAULT_LOCK:-/var/lock/doanduy_vault.lock}"
VAULT_COMMIT_JOURNAL="${VAULT_COMMIT_JOURNAL:-/etc/config/.doanduy_vault_commit.json}"
VAULT_MULTI_FILE="/etc/config/doanduy_vault_multi.json"
VAULT_FILE="/etc/config/doanduy_vault"
SECRETS_FILE="/etc/config/router_secrets.conf"
PERS_VAULT="/etc/config/personal_vault.conf"
LEGACY_VAULT="/etc/config/vault.conf"
TS_KEY_FILE="/etc/config/tailscale_authkey"
TS_DIS_FLAG="/etc/config/tailscale_disabled"
TS_BAD_KEY_FLAG="/etc/tailscale/.bad_key_sha"
DOANDUY_PUBLIC_PROXY_PORT="${DOANDUY_PUBLIC_PROXY_PORT:-8088}"
TS_PUBLIC_PROXY_PID="/var/run/doanduy_public_proxy.pid"

mkdir -p /var/run /var/lock /etc/config /etc/tailscale /var/lib/tailscale 2>/dev/null

ts_rot_is_valid_id() {
	printf '%s' "$1" | grep -qE '^rot_[A-Za-z0-9_]+$'
}

ts_mono_uptime() {
	awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0
}

ts_boot_id() {
	cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d ' \r\n'
}

# P2-02: Parse /proc/<pid>/stat starttime strictly AFTER the last ')' (handles comm with spaces/parens!)
ts_proc_starttime() {
	local _p="$1" _st=""
	case "$_p" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_p" -gt 1 ] && [ -r "/proc/${_p}/stat" ] || return 1
	_st=$(sed 's/^.*)[[:space:]]*//' "/proc/${_p}/stat" 2>/dev/null | awk '{if (NF < 20 || $1 == "Z" || $20 !~ /^[0-9]+$/) exit 1; printf "%s", $20}')
	[ -n "$_st" ] || return 1
	printf '%s' "$_st"
}

ts_proc_alive_identity() {
	local _p="$1" _exp_st="${2:-}" _cur_st=""
	_cur_st=$(ts_proc_starttime "$_p") || return 1
	[ -n "$_exp_st" ] || return 1
	[ "$_cur_st" = "$_exp_st" ]
}

# R8-06: Require matching published per-ID status (REQ_ID + STATE=pending) and matching latest_req_id before claiming!
ts_rot_has_valid_published_status_unlocked() {
	local _rid="$1" _stf="" _s_rid="" _s_st="" _lat=""
	ts_rot_is_valid_id "$_rid" || return 1
	_stf="${TS_ROT_QUEUE_DIR}/${_rid}.status"
	[ -f "$_stf" ] && [ ! -L "$_stf" ] || return 1
	_s_rid=$(awk -F= '$1=="REQ_ID"{print $2; exit}' "$_stf" 2>/dev/null | tr -d ' \r\n')
	_s_st=$(awk -F= '$1=="STATE"{print $2; exit}' "$_stf" 2>/dev/null | tr -d ' \r\n')
	[ "$_s_rid" = "$_rid" ] && { [ "$_s_st" = "pending" ] || [ "$_s_st" = "queued" ]; } || return 1
	[ -f "$TS_ROT_LATEST_FILE" ] && [ ! -L "$TS_ROT_LATEST_FILE" ] || return 1
	_lat=$(head -n1 "$TS_ROT_LATEST_FILE" 2>/dev/null | tr -d ' \r\n')
	[ "$_lat" = "$_rid" ]
}

_write_ts_rot_status_unlocked() {
	local st="$1" req_id="$2" reason="${3:-}" now_ts="" _st_tmp="" _item_st="" _lat="" _ok=1
	ts_rot_is_valid_id "$req_id" || return 1
	mkdir -p "$TS_ROT_QUEUE_DIR" 2>/dev/null || return 1
	chmod 700 "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
	now_ts=$(date +%s 2>/dev/null || echo 0)
	_item_st="${TS_ROT_QUEUE_DIR}/${req_id}.status"
	_st_tmp="${_item_st}.tmp.$$"
	rm -rf "$_item_st" 2>/dev/null || true
	[ ! -d "$_item_st" ] && [ ! -L "$_item_st" ] || _ok=0
	if [ "$_ok" = "1" ] && (umask 077; printf 'REQ_ID=%s\nSTATE=%s\nTS=%s\nREASON=%s\n' "$req_id" "$st" "$now_ts" "$reason" > "$_st_tmp" && chmod 600 "$_st_tmp") 2>/dev/null; then
		ts_fsync_strict "$_st_tmp" >/dev/null 2>&1 || true
		if ! mv -f "$_st_tmp" "$_item_st" 2>/dev/null || [ ! -f "$_item_st" ] || [ -L "$_item_st" ]; then
			rm -f "$_st_tmp" 2>/dev/null || true
			_ok=0
		fi
	else
		rm -f "$_st_tmp" 2>/dev/null || true
		_ok=0
	fi
	if [ ! -L "$TS_ROT_LATEST_FILE" ] && [ -f "$TS_ROT_LATEST_FILE" ]; then
		_lat=$(head -n1 "$TS_ROT_LATEST_FILE" 2>/dev/null | tr -d ' \r\n')
	fi
	if [ -z "$_lat" ] || [ "$_lat" = "$req_id" ]; then
		_st_tmp="${TS_ROT_STATUS_FILE}.tmp.$$"
		if (umask 077; printf 'REQ_ID=%s\nSTATE=%s\nTS=%s\nREASON=%s\n' "$req_id" "$st" "$now_ts" "$reason" > "$_st_tmp" && chmod 600 "$_st_tmp") 2>/dev/null; then
			ts_fsync_strict "$_st_tmp" >/dev/null 2>&1 || true
			if ! mv -f "$_st_tmp" "$TS_ROT_STATUS_FILE" 2>/dev/null; then
				rm -f "$_st_tmp" 2>/dev/null || true
				_ok=0
			fi
		else
			rm -f "$_st_tmp" 2>/dev/null || true
			_ok=0
		fi
	fi
	ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
	[ "$_ok" = "1" ] && return 0 || return 1
}

_flock_x_wait() {
	local _fd="$1" _sec="${2:-5}" _i=0 _max
	_max=$(( _sec * 5 ))
	command -v flock >/dev/null 2>&1 || return 0
	while [ "$_i" -lt "$_max" ]; do
		flock -x -n "$_fd" 2>/dev/null && return 0
		_i=$((_i + 1))
		usleep 200000 2>/dev/null || sleep 1
	done
	return 1
}

write_ts_rot_status() {
	local st="$1" req_id="${2:-${TS_ROT_REQ_ID:-}}" reason="${3:-}"
	[ -n "$req_id" ] || return 0
	mkdir -p "$TS_ROT_QUEUE_DIR" 2>/dev/null || return 0
	chmod 700 "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
	(
		exec 7>"$TS_ROT_Q_LOCK"
		_flock_x_wait 7 3 || true
		_write_ts_rot_status_unlocked "$st" "$req_id" "$reason"
	) 2>/dev/null || true
}

_migrate_legacy_rot_pending_unlocked() {
	[ -e "$TS_ROT_REQ_FILE" ] || [ -L "$TS_ROT_REQ_FILE" ] || return 0
	local _lraw="" _lrid="" _lkey="" _has_valid_newer=0 _rf="" _rf_bn="" _rf_id="" _ltmp="" _ldst="" _st_rid=""
	for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
		if [ -f "$_rf" ] && [ ! -L "$_rf" ]; then
			_rf_bn="${_rf##*/}"
			_rf_id="${_rf_bn%.json}"
			if ts_rot_has_valid_published_status_unlocked "$_rf_id" && [ "$_rf" -nt "$TS_ROT_REQ_FILE" ]; then
				_has_valid_newer=1
				break
			fi
		fi
	done
	if [ -L "$TS_ROT_REQ_FILE" ] || [ ! -f "$TS_ROT_REQ_FILE" ]; then
		rm -f "$TS_ROT_REQ_FILE" 2>/dev/null || true
		_st_rid=$(awk -F= '$1=="REQ_ID"{print $2; exit}' "$TS_ROT_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')
		if ts_rot_is_valid_id "$_st_rid"; then
			_write_ts_rot_status_unlocked "failed" "$_st_rid" "legacy_pending_invalid" || true
		fi
		return 0
	fi
	if [ "$_has_valid_newer" = "1" ]; then
		rm -f "$TS_ROT_REQ_FILE" 2>/dev/null || true
		ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
		return 0
	fi
	local _cat_rc=0
	_lraw=$(cat "$TS_ROT_REQ_FILE" 2>/dev/null) || _cat_rc=$?
	if [ "$_cat_rc" -ne 0 ]; then
		return 1
	fi
	if [ -n "$_lraw" ]; then
		_lrid=$(printf '%s' "$_lraw" | jsonfilter -e '$.ts_rot_req_id' 2>/dev/null | tr -d ' "\r\n\t')
		_lkey=$(printf '%s' "$_lraw" | jsonfilter -e '$.tailscale_auth_key' 2>/dev/null | tr -d ' "\r\n\t')
	fi
	if [ -z "$_lkey" ]; then
		rm -f "$TS_ROT_REQ_FILE" 2>/dev/null || true
		_st_rid=$(awk -F= '$1=="REQ_ID"{print $2; exit}' "$TS_ROT_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')
		if ! ts_rot_is_valid_id "$_st_rid"; then
			_st_rid="rot_legacy_$(date +%s 2>/dev/null || echo 0)"
		fi
		_write_ts_rot_status_unlocked "failed" "$_st_rid" "legacy_pending_unmigratable" || true
		return 0
	fi
	if ! ts_rot_is_valid_id "$_lrid"; then
		_lrid="rot_legacy_$(date +%s 2>/dev/null || echo 0)_$$"
		if command -v ucode >/dev/null 2>&1; then
			_lraw=$(ucode -e '
				let d = null;
				try { d = json(ARGV[0]); } catch(e) { exit(1); }
				if (type(d) != "object") exit(1);
				d.ts_rot_req_id = ARGV[1];
				print(sprintf("%J", d));
			' "$_lraw" "$_lrid" 2>/dev/null || true)
		else
			_lraw=""
		fi
	fi
	if [ -z "$_lraw" ] || ! ts_rot_is_valid_id "$_lrid"; then
		rm -f "$TS_ROT_REQ_FILE" 2>/dev/null || true
		_st_rid=$(awk -F= '$1=="REQ_ID"{print $2; exit}' "$TS_ROT_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')
		ts_rot_is_valid_id "$_st_rid" || _st_rid="rot_legacy_$(date +%s 2>/dev/null || echo 0)"
		_write_ts_rot_status_unlocked "failed" "$_st_rid" "legacy_pending_migrate_failed" || true
		return 0
	fi
	_ldst="${TS_ROT_QUEUE_DIR}/${_lrid}.json"
	_ltmp="${_ldst}.tmp.$$"
	_lat_tmp="${TS_ROT_LATEST_FILE}.tmp.$$"
	[ -d "$_ldst" ] && rm -rf "$_ldst" 2>/dev/null || true
	[ ! -d "$_ldst" ] && [ ! -L "$_ldst" ] || return 1
	[ -d "$TS_ROT_LATEST_FILE" ] && rm -rf "$TS_ROT_LATEST_FILE" 2>/dev/null || true
	[ ! -d "$TS_ROT_LATEST_FILE" ] && [ ! -L "$TS_ROT_LATEST_FILE" ] || return 1
	if (umask 077; printf '%s\n' "$_lraw" > "$_ltmp" && chmod 600 "$_ltmp") 2>/dev/null && \
	   ts_fsync_strict "$_ltmp" >/dev/null 2>&1 && \
	   mv -f "$_ltmp" "$_ldst" 2>/dev/null && \
	   [ -f "$_ldst" ] && [ ! -L "$_ldst" ] && \
	   ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1; then
		if (umask 077; printf '%s\n' "$_lrid" > "$_lat_tmp" && chmod 600 "$_lat_tmp") 2>/dev/null && \
		   ts_fsync_strict "$_lat_tmp" >/dev/null 2>&1 && \
		   mv -f "$_lat_tmp" "$TS_ROT_LATEST_FILE" 2>/dev/null && \
		   [ -f "$TS_ROT_LATEST_FILE" ] && [ ! -L "$TS_ROT_LATEST_FILE" ] && \
		   _write_ts_rot_status_unlocked "pending" "$_lrid" "migrated_legacy" && \
		   ts_rot_has_valid_published_status_unlocked "$_lrid"; then
			rm -f "$TS_ROT_REQ_FILE" 2>/dev/null || true
			ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
			return 0
		fi
		rm -f "$_lat_tmp" "$_ldst" 2>/dev/null || true
		ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
		return 1
	else
		rm -f "$_ltmp" "$_lat_tmp" 2>/dev/null || true
		return 1
	fi
}

_reap_dead_rot_claims_unlocked() {
	local _cf="" _bn="" _rid="" _sfx="" _pid="" _exp_st="" _st_state="" _st_rid="" _has_live=0 _mig_rc=0
	[ -d "$TS_ROT_QUEUE_DIR" ] || return 0
	_migrate_legacy_rot_pending_unlocked || _mig_rc=$?
	for _cf in "${TS_ROT_QUEUE_DIR}"/rot_*.claimed.*; do
		[ -e "$_cf" ] || continue
		[ -f "$_cf" ] && [ ! -L "$_cf" ] || continue
		_bn="${_cf##*/}"
		_rid="${_bn%%.claimed.*}"
		_sfx="${_bn##*.claimed.}"
		case "$_sfx" in
			*.*)
				_pid="${_sfx%%.*}"
				_exp_st="${_sfx#*.}"
				;;
			*)
				_pid="$_sfx"
				_exp_st=""
				;;
		esac
		if ! ts_proc_alive_identity "$_pid" "$_exp_st"; then
			if ts_rot_is_valid_id "$_rid"; then
				_write_ts_rot_status_unlocked "failed" "$_rid" "worker_crashed" || true
			fi
			rm -f "$_cf" 2>/dev/null || true
		fi
	done
	# Also detect any stranded non-terminal status whose queue item & live claim are both gone!
	if [ ! -L "$TS_ROT_STATUS_FILE" ] && [ -f "$TS_ROT_STATUS_FILE" ]; then
		_st_state=$(awk -F= '$1=="STATE"{print $2; exit}' "$TS_ROT_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')
		_st_rid=$(awk -F= '$1=="REQ_ID"{print $2; exit}' "$TS_ROT_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')
		if { [ "$_st_state" = "accepted" ] || [ "$_st_state" = "pending" ]; } && ts_rot_is_valid_id "$_st_rid"; then
			if [ ! -f "${TS_ROT_QUEUE_DIR}/${_st_rid}.json" ]; then
				_has_live=0
				for _cf in "${TS_ROT_QUEUE_DIR}/${_st_rid}".claimed.*; do
					[ -f "$_cf" ] && [ ! -L "$_cf" ] || continue
					_sfx="${_cf##*.claimed.}"
					case "$_sfx" in
						*.*) _pid="${_sfx%%.*}"; _exp_st="${_sfx#*.}" ;;
						*) _pid="$_sfx"; _exp_st="" ;;
					esac
					if ts_proc_alive_identity "$_pid" "$_exp_st"; then
						_has_live=1
						break
					fi
				done
				if [ "$_has_live" = "0" ]; then
					_write_ts_rot_status_unlocked "failed" "$_st_rid" "worker_crashed" || true
				fi
			fi
		fi
	fi
	return "$_mig_rc"
}

case "$1" in
	drain_rot_queue|public_proxy|ensure_public_proxy|stop_public_proxy|switch_profile) ;;
	*)
	exec 8>"$LOCK_FILE"
	if [ "$1" = "ensure" ] || [ "$1" = "retire_pending" ]; then
		flock -n 8 2>/dev/null || exit 0
	else
		_rl=0
		while ! flock -n 8 2>/dev/null; do
			_rl=$((_rl + 1))
			if [ "$_rl" -ge 15 ]; then
				if [ -n "${TS_ROT_REQ_ID:-}" ]; then
					write_ts_rot_status "pending" "$TS_ROT_REQ_ID" "lock_busy"
					if [ -f "${TS_ROT_QUEUE_DIR}/${TS_ROT_REQ_ID}.json" ]; then
						( /usr/bin/doanduy_remote_auto.sh drain_rot_queue "$TS_ROT_REQ_ID" ) </dev/null >/dev/null 2>&1 8>&- &
					fi
				fi
				echo '{"success":false,"message":"Đang có tiến trình Tailscale khác chạy, vui lòng thử lại sau."}'
				exit 1
			fi
			sleep 1
		done
	fi
	;;
esac

TS_TO_MODE="sh"
if command -v lua >/dev/null 2>&1 && printf 'local n=require("nixio"); assert(arg and arg[1]=="ok" and n.fork and n.setsid and n.execp and n.kill and n.waitpid and n.pipe and n.nanosleep and n.open and n.dup and n.stdin)\n' | lua - ok >/dev/null 2>&1; then
	TS_TO_MODE="nixio"
elif command -v setsid >/dev/null 2>&1; then
	TS_TO_MODE="setsid"
elif command -v timeout >/dev/null 2>&1; then
	if timeout -k 2 1 true >/dev/null 2>&1; then
		TS_TO_MODE="k"
	elif timeout -s KILL 1 true >/dev/null 2>&1; then
		TS_TO_MODE="kill"
	fi
fi

# Hard-deadline process-group executor for EVERY synchronous Tailscale CLI/service call under LOCK_FILE
# (uses Lua stdin script `lua -` so Lua 5.1 populates `arg[]`, closes FD 8/9, kills & drains entire process group even on early leader exit for service calls!)
run_ts_bounded() {
	local secs="$1"; shift
	local _rc=0 _is_svc=0 _own_pgrp=0
	case "$1" in /etc/init.d/tailscale) _is_svc=1 ;; esac
	case "$TS_TO_MODE" in
		nixio)
			_own_pgrp=1
			TS_CALLER_OWNS_PGRP="$_is_svc" lua - "$_is_svc" "$secs" "$@" 8>&- 9>&- << 'TS_PGRP_LUA_EOF'
local n = require("nixio")
local unpack = table.unpack or unpack
local drain = (arg[1] == "1")
local secs = tonumber(arg[2]) or 5
local cmd = arg[3]
local args = {}
for i = 4, #arg do args[#args + 1] = arg[i] end
local function mono()
	local f = io.open("/proc/uptime", "r")
	if f then
		local s = f:read("*l"); f:close()
		local v = s and tonumber(s:match("^([%d%.]+)"))
		if v then return v end
	end
	return nil
end
local rfd, wfd = n.pipe()
if not rfd then os.exit(125) end
local pid = n.fork()
if not pid then os.exit(125) end
if pid == 0 then
	rfd:close()
	n.setsid()
	local dn = n.open("/dev/null", "r")
	if dn then n.dup(dn, n.stdin); dn:close() end
	wfd:write("R")
	wfd:close()
	n.execp(cmd, unpack(args))
	os.exit(127)
end
wfd:close()
rfd:read(1)
rfd:close()
local start_m = mono()
local ticks, max_ticks, rc, reaped, timed_out = 0, math.max(1, math.floor(secs * 10)), nil, false, false
while true do
	local wp, st, code = n.waitpid(pid, "nohang")
	if wp and wp ~= 0 then
		reaped = true
		if st == "exited" then rc = tonumber(code) or 0
		elseif st == "signaled" or st == "killed" then rc = 128 + (tonumber(code) or 9)
		else rc = 1 end
		break
	elseif wp == nil then
		reaped = true
		rc = 1
		break
	end
	local cur_m = start_m and mono() or nil
	if (cur_m and (cur_m - start_m) >= secs) or (ticks >= max_ticks) then
		timed_out = true
		rc = 124
		break
	end
	n.nanosleep(0, 100000000)
	ticks = ticks + 1
end
if timed_out or (drain and n.kill(-pid, 0)) then
	n.kill(-pid, 15)
	for _ = 1, 10 do
		if not reaped then
			local wp2 = n.waitpid(pid, "nohang")
			if wp2 ~= false and wp2 ~= 0 then reaped = true end
		end
		if reaped and not n.kill(-pid, 0) then break end
		n.nanosleep(0, 100000000)
	end
	n.kill(-pid, 9)
	for _ = 1, 20 do
		if not reaped then
			local wp3 = n.waitpid(pid, "nohang")
			if wp3 ~= false and wp3 ~= 0 then reaped = true end
		end
		if reaped and not n.kill(-pid, 0) then break end
		n.kill(-pid, 9)
		n.nanosleep(0, 50000000)
	end
	if not reaped or n.kill(-pid, 0) then
		rc = 124
	end
end
os.exit(rc or 1)
TS_PGRP_LUA_EOF
			_rc=$?
			;;
		setsid|sh)
			local _pid="" _t=0 _w=0 _use_sid=0 _timed=0
			if [ "$TS_TO_MODE" = "setsid" ]; then
				_use_sid=1
				TS_CALLER_OWNS_PGRP="$_is_svc" setsid "$@" </dev/null 8>&- 9>&- &
			else
				"$@" </dev/null 8>&- 9>&- &
			fi
			_pid=$!
			while kill -0 "$_pid" 2>/dev/null; do
				if [ "$_t" -ge "$secs" ]; then
					_timed=1
					if [ "$_use_sid" = "1" ]; then
						kill -TERM "-$_pid" 2>/dev/null || true
					fi
					kill -TERM "$_pid" 2>/dev/null || true
					sleep 1
					if [ "$_use_sid" = "1" ]; then
						kill -KILL "-$_pid" 2>/dev/null || true
					fi
					kill -KILL "$_pid" 2>/dev/null || true
					wait "$_pid" 2>/dev/null || true
					_rc=124
					break
				fi
				sleep 1
				_t=$((_t + 1))
			done
			if [ "$_timed" = "0" ]; then
				wait "$_pid"
				_rc=$?
			fi
			if [ "$_use_sid" = "1" ] && { [ "$_timed" = "1" ] || { [ "$_is_svc" = "1" ] && kill -0 "-$_pid" 2>/dev/null; }; }; then
				if [ "$_timed" = "0" ]; then
					kill -TERM "-$_pid" 2>/dev/null || true
					sleep 1
					kill -KILL "-$_pid" 2>/dev/null || true
				fi
				_w=0
				while [ "$_w" -lt 20 ] && kill -0 "-$_pid" 2>/dev/null; do
					kill -KILL "-$_pid" 2>/dev/null || true
					usleep 50000 2>/dev/null || sleep 1
					_w=$((_w + 1))
				done
				if kill -0 "-$_pid" 2>/dev/null; then
					_rc=124
				fi
			fi
			;;
		k)    timeout -k 2 "$secs" "$@" </dev/null 8>&- 9>&- ; _rc=$? ;;
		kill) timeout -s KILL "$secs" "$@" </dev/null 8>&- 9>&- ; _rc=$? ;;
	esac
	if [ "$_is_svc" = "1" ]; then
		case "$_rc" in
			124|137|143)
				local _cp
				for _cp in $(pgrep -f "tailscaled --cleanup" 2>/dev/null); do
					kill -9 "$_cp" 2>/dev/null || true
				done
				;;
		esac
	fi
	return "$_rc"
}

ts_status_json_bounded() {
	run_ts_bounded 2 "$1" status --json 2>/dev/null
}

ensure_private_dir() {
	local d="$1"
	[ ! -L "$d" ] || return 1
	(umask 077; mkdir -p "$d" && chmod 700 "$d") 2>/dev/null || return 1
	[ ! -L "$d" ] && [ -d "$d" ]
}

ensure_ts_priv_root() {
	ensure_private_dir "$TS_PRIV_ROOT"
}

ts_fsync_strict() {
	local p="$1"
	[ -n "$p" ] && [ -e "$p" ] || return 1
	if command -v fsync >/dev/null 2>&1; then
		fsync "$p" >/dev/null 2>&1
		return $?
	fi
	if type doanduy_fsync_path >/dev/null 2>&1; then
		doanduy_fsync_path "$p"
		return $?
	fi
	return 1
}

sync_path_best_effort() {
	local p="$1"
	ts_fsync_strict "$p" >/dev/null 2>&1 || true
}

# Atomically write/upgrade the managed fallback /etc/init.d/tailscale (v3: boot-gate + unified caller pgrp + exit-checked cleanup + cleanup-fail sentinel + EOF integrity marker!)
write_fallback_tailscale_init() {
	local _dst="${1:-/etc/init.d/tailscale}"
	local _tmp="${_dst}.tmp.$$"
	cat << 'TS_INIT_EOF' > "$_tmp" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null; return 1; }
#!/bin/sh /etc/rc.common
# doanduy_ts_init_v4
USE_PROCD=1
START=99
STOP=10

_ts_cleanup_bounded() {
	[ -x /usr/sbin/tailscaled ] || return 0
	# When invoked under run_ts_bounded (which already owns & drains a setsid process group), stay in caller's process group and surface any non-zero cleanup exit!
	if [ "${TS_CALLER_OWNS_PGRP:-0}" = "1" ]; then
		if ! /usr/sbin/tailscaled --cleanup </dev/null >/dev/null 2>&1; then
			: > /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
			return 86
		fi
		return 0
	fi
	if command -v lua >/dev/null 2>&1 && printf 'local n=require("nixio"); assert(n.fork and n.setsid and n.execp and n.kill and n.waitpid and n.pipe and n.nanosleep and n.open and n.dup and n.stdin)\n' | lua - >/dev/null 2>&1; then
		lua - >/dev/null 2>&1 << 'TS_CLN_LUA_EOF'
local n = require("nixio")
local function mono()
	local f = io.open("/proc/uptime", "r")
	if f then
		local s = f:read("*l"); f:close()
		local v = s and tonumber(s:match("^([%d%.]+)"))
		if v then return v end
	end
	return nil
end
local rfd, wfd = n.pipe()
if not rfd then os.exit(86) end
local pid = n.fork()
if not pid then os.exit(86) end
if pid == 0 then
	rfd:close()
	n.setsid()
	local dn = n.open("/dev/null", "r")
	if dn then n.dup(dn, n.stdin); dn:close() end
	wfd:write("R")
	wfd:close()
	n.execp("/usr/sbin/tailscaled", "--cleanup")
	os.exit(127)
end
wfd:close(); rfd:read(1); rfd:close()
local start_m, ticks, reaped, exit_ok = mono(), 0, false, false
while true do
	local wp, st, code = n.waitpid(pid, "nohang")
	if wp and wp ~= 0 then
		reaped = true
		exit_ok = (st == "exited" and (tonumber(code) or 1) == 0)
		break
	elseif wp == nil then
		reaped = true
		exit_ok = false
		break
	end
	local cur_m = start_m and mono() or nil
	if (cur_m and (cur_m - start_m) >= 5) or (ticks >= 50) then
		n.kill(-pid, 15)
		for _ = 1, 10 do
			local wp2 = n.waitpid(pid, "nohang")
			if wp2 ~= false and wp2 ~= 0 then reaped = true; break end
			n.nanosleep(0, 100000000)
		end
		n.kill(-pid, 9)
		exit_ok = false
		break
	end
	n.nanosleep(0, 100000000)
	ticks = ticks + 1
end
for _ = 1, 20 do
	if not reaped then
		local wp3 = n.waitpid(pid, "nohang")
		if wp3 ~= false and wp3 ~= 0 then reaped = true end
	end
	if reaped and not n.kill(-pid, 0) then break end
	n.kill(-pid, 9)
	n.nanosleep(0, 50000000)
end
if not reaped or not exit_ok or n.kill(-pid, 0) then os.exit(86) end
os.exit(0)
TS_CLN_LUA_EOF
		local _crc=$?
		[ "$_crc" -eq 0 ] && return 0
		: > /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
		return 86
	elif command -v setsid >/dev/null 2>&1; then
		local _cp="" _t=0 _w=0 _timed=0 _wrc=0
		setsid /usr/sbin/tailscaled --cleanup </dev/null >/dev/null 2>&1 &
		_cp=$!
		while kill -0 "$_cp" 2>/dev/null; do
			if [ "$_t" -ge 5 ]; then
				_timed=1
				kill -TERM "-$_cp" 2>/dev/null || true
				sleep 1
				kill -KILL "-$_cp" 2>/dev/null || true
				break
			fi
			sleep 1
			_t=$((_t + 1))
		done
		wait "$_cp" 2>/dev/null
		_wrc=$?
		if [ "$_timed" = "0" ] && kill -0 "-$_cp" 2>/dev/null; then
			kill -TERM "-$_cp" 2>/dev/null || true
			sleep 1
		fi
		while [ "$_w" -lt 20 ] && kill -0 "-$_cp" 2>/dev/null; do
			kill -KILL "-$_cp" 2>/dev/null || true
			usleep 50000 2>/dev/null || sleep 1
			_w=$((_w + 1))
		done
		if [ "$_timed" = "1" ] || [ "$_wrc" -ne 0 ] || kill -0 "-$_cp" 2>/dev/null; then
			: > /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
			return 86
		fi
		return 0
	elif command -v timeout >/dev/null 2>&1; then
		if ! timeout -s KILL 5 /usr/sbin/tailscaled --cleanup </dev/null >/dev/null 2>&1; then
			: > /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
			return 86
		fi
		return 0
	fi
	: > /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
	return 86
}

start_service() {
	# doanduy_ts_boot_gate
	# doanduy_ts_boot_gate_v2
	[ -f /etc/config/tailscale_disabled ] && [ ! -f /var/run/doanduy_ts_auth_boot ] && return 0
	[ -f /etc/tailscale/.doanduy_ts_priv/active_tx ] && [ ! -f /var/run/doanduy_ts_auth_boot ] && return 0
	local state_file port std_err std_out fw_mode
	config_load tailscale 2>/dev/null
	config_get_bool std_out "settings" log_stdout 0
	config_get_bool std_err "settings" log_stderr 0
	config_get port "settings" port 41641
	config_get state_file "settings" state_file /etc/tailscale/tailscaled.state
	config_get fw_mode "settings" fw_mode nftables
	mkdir -p /etc/tailscale /var/lib/tailscale /dev/net
	[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null
	[ -x /usr/sbin/tailscaled ] || return 0
	_ts_cleanup_bounded || return 1
	procd_open_instance
	procd_set_param command /usr/sbin/tailscaled
	procd_set_param env TS_DEBUG_FIREWALL_MODE="$fw_mode"
	procd_append_param env TS_NO_LOGS_NO_SUPPORT=true
	procd_append_param command --port "$port"
	procd_append_param command --state "$state_file"
	if ! [ -d /sys/devices/virtual/misc/tun ] && ! lsmod 2>/dev/null | grep -q '^tun '; then
		procd_append_param command --tun=userspace-networking
	fi
	procd_set_param respawn 3600 5 5
	procd_set_param stdout "$std_out"
	procd_set_param stderr "$std_err"
	procd_close_instance
}

stop_service() {
	_ts_cleanup_bounded
}
# doanduy_ts_boot_gate_eof
TS_INIT_EOF
	if [ "$(tail -n1 "$_tmp" 2>/dev/null)" = "# doanduy_ts_boot_gate_eof" ] && grep -q 'doanduy_ts_init_v4' "$_tmp" 2>/dev/null && grep -q 'doanduy_ts_boot_gate_v2' "$_tmp" 2>/dev/null && grep -q 'procd_close_instance' "$_tmp" 2>/dev/null && grep -q '^stop_service() {' "$_tmp" 2>/dev/null && sh -n "$_tmp" 2>/dev/null && chmod 755 "$_tmp" 2>/dev/null && mv -f "$_tmp" "$_dst" 2>/dev/null; then
		sync_path_best_effort "$_dst"
		sync_path_best_effort "$(dirname "$_dst")"
		sync
		[ "$(tail -n1 "$_dst" 2>/dev/null)" = "# doanduy_ts_boot_gate_eof" ] && grep -q 'doanduy_ts_init_v4' "$_dst" 2>/dev/null && grep -q 'doanduy_ts_boot_gate_v2' "$_dst" 2>/dev/null && return 0
	fi
	rm -f "$_tmp" 2>/dev/null || true
	return 1
}

# Build & integrity-verify a staged guarded replacement of a stock or legacy init file BEFORE touching the live file or unmounting any RO boot stub!
# Verifies sh -n syntax, EOF trailer, and exact line-count delta so BusyBox awk ENOSPC truncation NEVER passes!
stage_tailscale_guarded_copy() {
	local _src="$1" _dst="$2" _src_n="" _dst_n=""
	[ -f "$_src" ] && [ -r "$_src" ] || return 1
	sh -n "$_src" 2>/dev/null || return 1
	if grep -q '_ts_cleanup_bounded' "$_src" 2>/dev/null && ! grep -q 'doanduy_ts_init_v4' "$_src" 2>/dev/null; then
		write_fallback_tailscale_init "$_dst"
		return $?
	fi
	if grep -q 'doanduy_ts_boot_gate_v2' "$_src" 2>/dev/null; then
		if cp -f "$_src" "$_dst" 2>/dev/null && cmp -s "$_src" "$_dst" 2>/dev/null && chmod 755 "$_dst" 2>/dev/null && sh -n "$_dst" 2>/dev/null; then
			sync_path_best_effort "$_dst"
			return 0
		fi
		rm -f "$_dst" 2>/dev/null || true
		return 1
	fi
	_src_n=$(awk 'END{print NR}' "$_src" 2>/dev/null | tr -cd '0-9')
	[ -n "$_src_n" ] && [ "$_src_n" -gt 0 ] 2>/dev/null || return 1
	if grep -q 'doanduy_ts_boot_gate' "$_src" 2>/dev/null; then
		if awk '
			BEGIN { done=0 }
			{
				if ($0 ~ /\[ -f \/etc\/config\/tailscale_disabled \] && return 0/) {
					print "\t# doanduy_ts_boot_gate_v2"
					print "\t[ -f /etc/config/tailscale_disabled ] && [ ! -f /var/run/doanduy_ts_auth_boot ] && return 0"
					done=1
					next
				}
				print
			}
			END { if (!done) exit 2 }
		' "$_src" > "$_dst" 2>/dev/null; then
			_dst_n=$(wc -l < "$_dst" 2>/dev/null | tr -cd '0-9')
			if [ -n "$_dst_n" ] && [ "$_dst_n" -eq "$((_src_n + 1))" ] 2>/dev/null && sh -n "$_dst" 2>/dev/null && chmod 755 "$_dst" 2>/dev/null && grep -q 'doanduy_ts_boot_gate_v2' "$_dst" 2>/dev/null; then
				sync_path_best_effort "$_dst"
				return 0
			fi
		fi
		rm -f "$_dst" 2>/dev/null || true
		return 1
	fi
	if awk '
		BEGIN { done=0 }
		{
			print
			if (!done && $0 ~ /^[ \t]*start_service[ \t]*\(\)[ \t]*\{[ \t]*$/) {
				print "\t# doanduy_ts_boot_gate"
				print "\t# doanduy_ts_boot_gate_v2"
				print "\t[ -f /etc/config/tailscale_disabled ] && [ ! -f /var/run/doanduy_ts_auth_boot ] && return 0"
				print "\t[ -f /etc/tailscale/.doanduy_ts_priv/active_tx ] && [ ! -f /var/run/doanduy_ts_auth_boot ] && return 0"
				done=1
			}
		}
		END {
			if (!done) exit 2
			print "# doanduy_ts_boot_gate_eof"
		}
	' "$_src" > "$_dst" 2>/dev/null; then
		_dst_n=$(wc -l < "$_dst" 2>/dev/null | tr -cd '0-9')
		if [ -n "$_dst_n" ] && [ "$_dst_n" -eq "$((_src_n + 5))" ] 2>/dev/null && [ "$(tail -n1 "$_dst" 2>/dev/null)" = "# doanduy_ts_boot_gate_eof" ] && sh -n "$_dst" 2>/dev/null && chmod 755 "$_dst" 2>/dev/null && grep -q 'doanduy_ts_boot_gate_v2' "$_dst" 2>/dev/null; then
			sync_path_best_effort "$_dst"
			return 0
		fi
	fi
	rm -f "$_dst" 2>/dev/null || true
	return 1
}

# Enforce recovery & shutdown boot-gates directly inside /etc/init.d/tailscale start_service()
# (ALWAYS pre-stages & verifies full guarded replacement on /etc/init.d BEFORE umount — using snapshot if present or managed v4 init if snapshot is missing — ZERO unmount-first window AND ZERO recovery deadlock!)
ensure_tailscale_init_guard() {
	[ -f /etc/init.d/tailscale ] || return 0
	local _was_stub=0 _ok=0 _staged="/etc/init.d/.tailscale.guard.$$"
	if grep -q 'doanduy_ts_ro_stub' /etc/init.d/tailscale 2>/dev/null; then
		_was_stub=1
		if [ -f /var/run/doanduy_ts_orig.init ]; then
			stage_tailscale_guarded_copy /var/run/doanduy_ts_orig.init "$_staged" || return 1
		else
			write_fallback_tailscale_init "$_staged" || return 1
		fi
		if ! umount /etc/init.d/tailscale 2>/dev/null || grep -q 'doanduy_ts_ro_stub' /etc/init.d/tailscale 2>/dev/null; then
			rm -f "$_staged" 2>/dev/null || true
			return 1
		fi
		if mv -f "$_staged" /etc/init.d/tailscale 2>/dev/null; then
			sync_path_best_effort /etc/init.d/tailscale
			sync_path_best_effort /etc/init.d
			sync
			grep -q 'doanduy_ts_boot_gate_v2' /etc/init.d/tailscale 2>/dev/null && sh -n /etc/init.d/tailscale 2>/dev/null && _ok=1
		fi
		rm -f "$_staged" 2>/dev/null || true
	else
		if grep -q 'doanduy_ts_boot_gate_v2' /etc/init.d/tailscale 2>/dev/null && { ! grep -q '_ts_cleanup_bounded' /etc/init.d/tailscale 2>/dev/null || grep -q 'doanduy_ts_init_v4' /etc/init.d/tailscale 2>/dev/null; }; then
			_ok=1
		elif stage_tailscale_guarded_copy /etc/init.d/tailscale "$_staged" && mv -f "$_staged" /etc/init.d/tailscale 2>/dev/null; then
			sync_path_best_effort /etc/init.d/tailscale
			sync_path_best_effort /etc/init.d
			sync
			grep -q 'doanduy_ts_boot_gate_v2' /etc/init.d/tailscale 2>/dev/null && sh -n /etc/init.d/tailscale 2>/dev/null && _ok=1
		fi
		rm -f "$_staged" 2>/dev/null || true
	fi
	if [ "$_ok" = "1" ]; then
		if grep -q 'doanduy_ts_boot_gate_v2' /etc/init.d/tailscale 2>/dev/null && { ! grep -q '_ts_cleanup_bounded' /etc/init.d/tailscale 2>/dev/null || grep -q 'doanduy_ts_init_v4' /etc/init.d/tailscale 2>/dev/null; }; then
			rm -f /var/run/doanduy_ts_blocked.init /var/run/doanduy_ts_orig.init 2>/dev/null || true
			return 0
		fi
	fi
	# Guard replacement failed after unmounting RO stub: immediately restore bind-mount and log CRITICAL if rebind fails!
	if [ "$_was_stub" = "1" ] && [ -f /var/run/doanduy_ts_blocked.init ]; then
		if ! { mount -o bind /var/run/doanduy_ts_blocked.init /etc/init.d/tailscale 2>/dev/null || mount --bind /var/run/doanduy_ts_blocked.init /etc/init.d/tailscale 2>/dev/null; } || ! grep -q 'doanduy_ts_ro_stub' /etc/init.d/tailscale 2>/dev/null; then
			logger -t doanduy_remote -p daemon.crit "CRITICAL: Failed to replace RO boot stub AND failed to re-bind /var/run/doanduy_ts_blocked.init over /etc/init.d/tailscale!"
		fi
	fi
	return 1
}

is_tailscale_enabled() {
	local _s
	for _s in /etc/rc.d/S*tailscale; do
		if [ -e "$_s" ] || [ -L "$_s" ]; then
			return 0
		fi
	done
	return 1
}

# Verify & persist stock Tailscale boot-gate disabled (ZERO /etc/rc.d/S*tailscale symlinks!)
verify_tailscale_disabled() {
	run_ts_bounded 5 /etc/init.d/tailscale disable >/dev/null 2>&1 || true
	local _s
	for _s in /etc/rc.d/S*tailscale; do
		[ -e "$_s" ] || [ -L "$_s" ] || continue
		rm -f "$_s" 2>/dev/null || return 1
	done
	for _s in /etc/rc.d/S*tailscale; do
		if [ -e "$_s" ] || [ -L "$_s" ]; then
			return 1
		fi
	done
	sync_path_best_effort /etc/rc.d
	sync
	return 0
}

# Verify & persist Tailscale boot autostart enabled (honoring explicit user TS_DIS_FLAG shutdown!)
enable_tailscale_verified() {
	[ -f "$TS_DIS_FLAG" ] && return 0
	[ -x /etc/init.d/tailscale ] || return 0
	run_ts_bounded 5 /etc/init.d/tailscale enable >/dev/null 2>&1 || true
	is_tailscale_enabled || return 1
	sync_path_best_effort /etc/rc.d
	sync
	return 0
}

# Strict RFC-8259 JSON parser (lua-cjson + exact structural object/array/null/duplicate-key checker) verifying ZERO registered procd tailscale instances:
# - Fails closed when procd is running without ubus, ubus errors, trailing garbage, comments, explicit null, arrays (including Unicode-escaped keys!), duplicate keys, or unexpected top-level keys!
procd_tailscale_instances_absent() {
	local _svc_json="" _compact=""
	if ! command -v ubus >/dev/null 2>&1; then
		pidof procd >/dev/null 2>&1 && return 1
		return 0
	fi
	_svc_json=$(run_ts_bounded 2 ubus call service list '{"name":"tailscale"}' 2>/dev/null) || return 1
	[ -n "$_svc_json" ] || return 1
	if command -v lua >/dev/null 2>&1 && printf 'require("cjson")\n' | lua - >/dev/null 2>&1; then
		lua - "$_svc_json" 8>&- 9>&- >/dev/null 2>&1 << 'TS_PROCD_LUA_EOF'
local cjson = require("cjson")
pcall(cjson.decode_invalid_numbers, false)
local raw = arg[1] or ""
local ok, _ = pcall(cjson.decode, raw)
if not ok then os.exit(2) end
local pos, len = 1, #raw
local function ws() pos = raw:match("^%s*()", pos) end
local function parse_str()
	local s = pos
	if raw:sub(pos, pos) ~= '"' then os.exit(2) end
	pos = pos + 1
	while pos <= len do
		local c = raw:sub(pos, pos)
		if c == "\\" then pos = pos + 2
		elseif c == '"' then
			pos = pos + 1
			local ok_s, val = pcall(cjson.decode, raw:sub(s, pos - 1))
			if not ok_s or type(val) ~= "string" then os.exit(2) end
			return val
		else pos = pos + 1 end
	end
	os.exit(2)
end
local parse_val
parse_val = function()
	ws()
	local c = raw:sub(pos, pos)
	if c == "{" then
		pos = pos + 1; ws()
		local o = { _t = "object", _k = {} }
		if raw:sub(pos, pos) == "}" then pos = pos + 1; return o end
		while true do
			ws(); local k = parse_str(); ws()
			if raw:sub(pos, pos) ~= ":" then os.exit(2) end
			pos = pos + 1
			if o._k[k] ~= nil then os.exit(2) end
			o._k[k] = parse_val()
			ws(); local sep = raw:sub(pos, pos)
			if sep == "," then pos = pos + 1
			elseif sep == "}" then pos = pos + 1; return o
			else os.exit(2) end
		end
	elseif c == "[" then
		pos = pos + 1; ws()
		local a = { _t = "array" }
		if raw:sub(pos, pos) == "]" then pos = pos + 1; return a end
		while true do
			parse_val(); ws(); local sep = raw:sub(pos, pos)
			if sep == "," then pos = pos + 1
			elseif sep == "]" then pos = pos + 1; return a
			else os.exit(2) end
		end
	elseif c == '"' then return { _t = "string", _v = parse_str() }
	else
		local tok = raw:match("^[^,%]%}%s]+", pos)
		if not tok then os.exit(2) end
		pos = pos + #tok
		if tok == "null" then return { _t = "null" } end
		return { _t = "prim" }
	end
end
local root = parse_val()
ws()
if pos <= len or root._t ~= "object" then os.exit(2) end
if next(root._k) == nil then os.exit(0) end
for k in pairs(root._k) do
	if k ~= "tailscale" then os.exit(2) end
end
local ts = root._k["tailscale"]
if not ts or ts._t ~= "object" then os.exit(2) end
local inst = ts._k["instances"]
if inst == nil then os.exit(0) end
if inst._t ~= "object" then os.exit(2) end
if next(inst._k) == nil then os.exit(0) end
os.exit(1)
TS_PROCD_LUA_EOF
		return $?
	fi
	_compact=$(printf '%s' "$_svc_json" | tr -d ' \t\r\n')
	[ "$_compact" = "{}" ] && return 0
	return 1
}

# Hard-bounded service stop + procd instance removal + PID exit verification (ALWAYS stops daemon even if boot-link disable fails, failing closed if cleanup timed out/survived or ANY gate failed!)
stop_tailscaled_verified() {
	local _i=0 _dis_ok=1 _svc_stop_ok=1 _svc_rc=0 _stop_ok=0 _procd_gone=0
	verify_tailscale_disabled || _dis_ok=0
	rm -f /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
	if [ -x /etc/init.d/tailscale ]; then
		run_ts_bounded 10 /etc/init.d/tailscale stop >/dev/null 2>&1
		_svc_rc=$?
		case "$_svc_rc" in
			86|124|137|143) _svc_stop_ok=0 ;;
		esac
		if [ -e /var/run/doanduy_ts_cleanup_fail ]; then
			rm -f /var/run/doanduy_ts_cleanup_fail 2>/dev/null || true
			_svc_stop_ok=0
		fi
	fi
	while [ "$_i" -lt 10 ]; do
		if procd_tailscale_instances_absent; then
			_procd_gone=1
			break
		fi
		command -v ubus >/dev/null 2>&1 && run_ts_bounded 2 ubus call service delete '{"name":"tailscale"}' >/dev/null 2>&1 || true
		usleep 200000 2>/dev/null || sleep 1
		_i=$((_i + 1))
	done
	_i=0
	killall -9 tailscaled 2>/dev/null || true
	while [ "$_i" -lt 15 ]; do
		if ! pidof tailscaled >/dev/null 2>&1; then
			_stop_ok=1
			break
		fi
		killall -9 tailscaled 2>/dev/null || true
		usleep 200000 2>/dev/null || sleep 1
		_i=$((_i + 1))
	done
	[ "$_dis_ok" = "1" ] || return 1
	[ "$_svc_stop_ok" = "1" ] || return 1
	[ "$_procd_gone" = "1" ] || return 1
	[ "$_stop_ok" = "1" ] || return 1
	# Final procd + PID + cleanup-helper cross-check (fail closed on ANY parser/ubus failure or surviving cleanup!)
	procd_tailscale_instances_absent || return 1
	! pidof tailscaled >/dev/null 2>&1 || return 1
	! pgrep -f "tailscaled --cleanup" >/dev/null 2>&1
}

# Reclaim ONLY unreferenced pre-publication staging orphans (protecting active_tx, pending_bak, and optional keep_name) BEFORE allocating flash!
reclaim_staging_orphans() {
	local keep_name="${1:-}"
	[ ! -L "$TS_PRIV_ROOT" ] && [ -d "$TS_PRIV_ROOT" ] || return 0
	local _act_name="" _mk_name="" _d="" _bn=""
	if [ ! -L "$TS_ACTIVE_MARKER" ] && [ -f "$TS_ACTIVE_MARKER" ]; then
		_act_name=$(head -n1 "$TS_ACTIVE_MARKER" 2>/dev/null | tr -d '\r\n')
		printf '%s' "$_act_name" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || return 1
	fi
	if [ ! -L "$TS_PENDING_MARKER" ] && [ -f "$TS_PENDING_MARKER" ]; then
		_mk_name=$(head -n1 "$TS_PENDING_MARKER" 2>/dev/null | tr -d '\r\n')
		printf '%s' "$_mk_name" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || return 1
	fi
	for _d in "${TS_PRIV_ROOT}"/run.*; do
		[ -e "$_d" ] || [ -L "$_d" ] || continue
		_bn="${_d##*/}"
		printf '%s' "$_bn" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || continue
		[ -n "$keep_name" ] && [ "$_bn" = "$keep_name" ] && continue
		[ -n "$_act_name" ] && [ "$_bn" = "$_act_name" ] && continue
		[ -n "$_mk_name" ] && [ "$_bn" = "$_mk_name" ] && continue
		if [ ! -L "$_d" ] && [ -d "$_d" ]; then
			rm -rf "$_d" 2>/dev/null || true
		fi
	done
	return 0
}

# Crash-safe retirement of active_tx: strictly validate pointer & durably verify unlink BEFORE deleting target directory!
retire_active_tx_dir() {
	local _dir="$1" _cur_a=""
	if [ -e "$TS_ACTIVE_MARKER" ] || [ -L "$TS_ACTIVE_MARKER" ]; then
		[ ! -L "$TS_ACTIVE_MARKER" ] && [ -f "$TS_ACTIVE_MARKER" ] && [ -r "$TS_ACTIVE_MARKER" ] || return 1
		_cur_a=$(head -n1 "$TS_ACTIVE_MARKER" 2>/dev/null) || return 1
		_cur_a=$(printf '%s' "$_cur_a" | tr -d '\r\n')
		printf '%s' "$_cur_a" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || return 1
		if [ -n "$_dir" ] && [ "$_cur_a" != "${_dir##*/}" ]; then
			return 1
		fi
		rm -f "$TS_ACTIVE_MARKER" 2>/dev/null || return 1
		[ ! -e "$TS_ACTIVE_MARKER" ] && [ ! -L "$TS_ACTIVE_MARKER" ] || return 1
		sync_path_best_effort "$TS_PRIV_ROOT"
		sync
	fi
	if [ -n "$_dir" ] && [ ! -L "$_dir" ] && [ -d "$_dir" ]; then
		rm -f "${_dir}/.active_tx" 2>/dev/null || true
		rm -rf "$_dir" 2>/dev/null || true
		sync_path_best_effort "$TS_PRIV_ROOT"
		sync
	fi
	return 0
}

retire_pending_ts_bak() {
	local keep_name="${1:-}"
	[ ! -L "$TS_PRIV_ROOT" ] && [ -d "$TS_PRIV_ROOT" ] || return 0
	local _mk_name="" _act_name="" _d="" _bn="" _target="" _ret=0
	if [ ! -L "$TS_PENDING_MARKER" ] && [ -f "$TS_PENDING_MARKER" ]; then
		_mk_name=$(head -n1 "$TS_PENDING_MARKER" 2>/dev/null | tr -d '\r\n')
	fi
	if [ ! -L "$TS_ACTIVE_MARKER" ] && [ -f "$TS_ACTIVE_MARKER" ]; then
		_act_name=$(head -n1 "$TS_ACTIVE_MARKER" 2>/dev/null | tr -d '\r\n')
		if ! printf '%s' "$_act_name" | grep -qE '^run\.[A-Za-z0-9_-]{6}$'; then
			# Corrupt/unreadable active_tx pointer — refuse to sweep blindly!
			return 1
		fi
	fi
	# Holding exclusive LOCK_FILE: protect keep_name and active_tx target; reclaim pending_bak target AND any unreferenced pre-publication staging orphans!
	for _d in "${TS_PRIV_ROOT}"/run.*; do
		[ -e "$_d" ] || [ -L "$_d" ] || continue
		_bn="${_d##*/}"
		printf '%s' "$_bn" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || continue
		[ -n "$keep_name" ] && [ "$_bn" = "$keep_name" ] && continue
		[ -n "$_act_name" ] && [ "$_bn" = "$_act_name" ] && continue
		if [ ! -L "$_d" ] && [ -d "$_d" ]; then
			rm -rf "$_d" 2>/dev/null || true
		fi
	done
	# Only remove pending_bak marker AFTER confirming its target directory no longer exists!
	if [ ! -L "$TS_PENDING_MARKER" ] && [ -f "$TS_PENDING_MARKER" ]; then
		if [ -z "$keep_name" ] || [ "$_mk_name" != "$keep_name" ]; then
			if printf '%s' "$_mk_name" | grep -qE '^run\.[A-Za-z0-9_-]{6}$'; then
				_target="${TS_PRIV_ROOT}/${_mk_name}"
				if [ ! -e "$_target" ]; then
					if rm -f "$TS_PENDING_MARKER" 2>/dev/null; then
						sync_path_best_effort "$TS_PRIV_ROOT"
						sync
					else
						_ret=1
					fi
				else
					_ret=1
				fi
			else
				rm -f "$TS_PENDING_MARKER" 2>/dev/null || _ret=1
				sync_path_best_effort "$TS_PRIV_ROOT"
				sync
			fi
		fi
	fi
	return "$_ret"
}

read_kv() {
	[ -f "$1" ] || return 0
	local v
	v=$(awk -v k="$2" 'BEGIN{FS="="} {k0=$1; gsub(/^[ \t]+|[ \t]+$/,"",k0); if(k0==k){val=substr($0,index($0,"=")+1); gsub(/\r/,"",val)}} END{printf "%s", val}' "$1" 2>/dev/null)
	case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
	printf '%s' "$v"
}

# Error-aware metadata KV reader: returns 0 (found), 2 (key absent), or 1 (I/O / awk error)!
read_kv_opt() {
	[ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
	local v="" _rc=0
	v=$(awk -v k="$2" 'BEGIN{FS="="} {k0=$1; gsub(/^[ \t]+|[ \t]+$/,"",k0); if(k0==k){found=1; val=substr($0,index($0,"=")+1); gsub(/\r/,"",val)}} END{if(!found) exit 2; printf "%s", val}' "$1" 2>/dev/null)
	_rc=$?
	if [ "$_rc" -eq 2 ]; then
		return 2
	elif [ "$_rc" -ne 0 ]; then
		return 1
	fi
	case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
	printf '%s' "$v"
	return 0
}

# Error-aware mandatory metadata KV reader: fails closed on unreadable file, awk error, OR missing key!
read_kv_strict() {
	read_kv_opt "$1" "$2" || return 1
}

read_tailscale_key() {
	local val="" v="" f
	for f in "$LEGACY_VAULT" "$SECRETS_FILE" "$PERS_VAULT" "$VAULT_FILE"; do
		[ -f "$f" ] || continue
		v=$(read_kv "$f" TAILSCALE_AUTH_KEY)
		[ -n "$v" ] && val="$v"
	done
	if [ -z "$val" ] && [ -f "$TS_KEY_FILE" ]; then
		val=$(head -n1 "$TS_KEY_FILE" 2>/dev/null | tr -d ' "\r\n\t')
	fi
	printf '%s' "$val"
}

# Strict RFC-8259 reader for doanduy_vault_multi.json tailscale_auth_key property:
# Outputs "1\t<val>" when key property exists, "0\t" when valid JSON object has no tailscale_auth_key property (e.g. camera-only update), or returns 1 on error/corrupt JSON!
read_multi_vault_ts_key_strict() {
	local _mf="$1"
	[ ! -L "$_mf" ] && [ -f "$_mf" ] && [ -r "$_mf" ] || return 1
	if command -v lua >/dev/null 2>&1 && printf 'require("cjson")\n' | lua - >/dev/null 2>&1; then
		lua - "$_mf" 8>&- 9>&- 2>/dev/null << 'TS_MULTI_LUA_EOF'
local cjson = require("cjson")
pcall(cjson.decode_invalid_numbers, false)
local f = io.open(arg[1], "r")
if not f then os.exit(1) end
local raw = f:read("*a")
f:close()
if not raw or not raw:match("^%s*{.*}%s*$") then os.exit(1) end
local ok, d = pcall(cjson.decode, raw)
if not ok or type(d) ~= "table" then os.exit(1) end
local v = d.tailscale_auth_key
if v == nil then
	io.write("0:")
	os.exit(0)
end
if type(v) ~= "string" then os.exit(1) end
io.write("1:" .. v)
os.exit(0)
TS_MULTI_LUA_EOF
		return $?
	fi
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			import { readfile } from "fs";
			let raw = readfile(ARGV[0]);
			if (raw == null) exit(1);
			let d = null;
			try { d = json(raw); } catch(e) { exit(1); }
			if (type(d) != "object") exit(1);
			if (!exists(d, "tailscale_auth_key")) { printf("0:"); exit(0); }
			if (type(d.tailscale_auth_key) != "string") exit(1);
			printf("1:%s", d.tailscale_auth_key);
			exit(0);
		' "$_mf" 8>&- 9>&- 2>/dev/null
		return $?
	fi
	return 1
}

# Error-aware authoritative Vault key reader (caller holds VAULT_LOCK FD 9):
# - Never suppresses read/open errors or accepts disappearing/disagreeing authoritative files
# - Recognizes confirmed uncommitted first enrollment BOTH on empty Vault AND camera-only doanduy_vault_multi.json!
read_tailscale_key_strict() {
	local had_prior_vault="${1:-1}" had_vault_file="${2:-0}" had_ts_key_file="${3:-0}"
	local val="" v="" _aw="" _f_found="0" _v_vault="" _kf="" _mw="" _v_multi="" f
	local _has_vault=0 _has_kf=0 _has_multi=0 _vault_has_key=0 _multi_has_key=0
	for f in "$LEGACY_VAULT" "$SECRETS_FILE" "$PERS_VAULT" "$VAULT_FILE"; do
		if [ -e "$f" ] || [ -L "$f" ]; then
			[ ! -L "$f" ] && [ -f "$f" ] && [ -r "$f" ] || return 1
			_aw=$(awk -v k="TAILSCALE_AUTH_KEY" 'BEGIN{FS="="} {k0=$1; gsub(/^[ \t]+|[ \t]+$/,"",k0); if(k0==k){found=1; val=substr($0,index($0,"=")+1); gsub(/\r/,"",val)}} END{printf "%d:%s", (found?1:0), val}' "$f" 2>/dev/null) || return 1
			_f_found="${_aw%%:*}"
			v="${_aw#*:}"
			case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
			[ -n "$v" ] && val="$v"
			if [ "$f" = "$VAULT_FILE" ]; then
				_has_vault=1
				_v_vault="$v"
				[ "$_f_found" = "1" ] && _vault_has_key=1
			fi
		fi
	done
	if [ "$had_vault_file" = "1" ] && [ "$_has_vault" != "1" ]; then
		return 1
	fi
	if [ -e "$TS_KEY_FILE" ] || [ -L "$TS_KEY_FILE" ]; then
		[ ! -L "$TS_KEY_FILE" ] && [ -f "$TS_KEY_FILE" ] && [ -r "$TS_KEY_FILE" ] || return 1
		_kf=$(head -n1 "$TS_KEY_FILE" 2>/dev/null) || return 1
		_kf=$(printf '%s' "$_kf" | tr -d ' "\r\n\t')
		[ -z "$val" ] && [ -n "$_kf" ] && val="$_kf"
		_has_kf=1
	fi
	if [ "$had_ts_key_file" = "1" ] && [ "$_has_kf" != "1" ]; then
		return 1
	fi
	if [ -e "$VAULT_MULTI_FILE" ] || [ -L "$VAULT_MULTI_FILE" ]; then
		_mw=$(read_multi_vault_ts_key_strict "$VAULT_MULTI_FILE") || return 1
		_has_multi=1
		if [ "${_mw%%:*}" = "1" ]; then
			_multi_has_key=1
			_v_multi="${_mw#*:}"
		fi
	fi
	# Cross-check authoritative files so zero-byte/keyless VAULT_FILE, split-brain, or partial writes ALWAYS fail closed!
	if [ "$_has_vault" = "1" ] && [ "$_vault_has_key" != "1" ]; then
		return 1
	fi
	if [ "$_has_vault" = "1" ] && [ "$_has_kf" = "1" ] && [ "$_v_vault" != "$_kf" ]; then
		return 1
	fi
	if [ "$_has_multi" = "1" ] && [ "$_multi_has_key" = "1" ]; then
		if [ "$_has_vault" = "1" ] && [ "$_v_multi" != "$_v_vault" ]; then
			return 1
		fi
		if [ "$_has_kf" = "1" ] && [ "$_v_multi" != "$_kf" ]; then
			return 1
		fi
	fi
	if [ "$_has_vault" = "0" ] && [ "$_has_kf" = "0" ]; then
		if [ "$_has_multi" = "1" ]; then
			# Camera-only doanduy_vault_multi.json (no tailscale_auth_key or empty string): confirmed no Tailscale key!
			if [ "$_multi_has_key" = "0" ] || [ -z "$_v_multi" ]; then
				printf '%s' "$val"
				return 0
			fi
			return 1
		fi
		if [ "$had_prior_vault" = "0" ]; then
			printf '%s' "$val"
			return 0
		fi
		return 1
	fi
	printf '%s' "$val"
	return 0
}

# Recover any Tailscale key-rotation transaction interrupted by power loss / reboot before completion!
recover_interrupted_ts_tx() {
	rm -f "$TS_AUTH_BOOT_FLAG" 2>/dev/null || true
	reclaim_staging_orphans || true
	[ ! -L "$TS_PRIV_ROOT" ] && [ -d "$TS_PRIV_ROOT" ] || return 0
	[ ! -L "$TS_ACTIVE_MARKER" ] && [ -f "$TS_ACTIVE_MARKER" ] || return 0
	local _aname="" _adir="" _sf="" _lf="" _hp="" _hl="" _irot="" _nkh="" _mver="" _mver_rc=0 _legacy_v1_6=0
	local _hpv="1" _hvf="0" _hkf="0" _hpe="0" _ok=1
	[ -r "$TS_ACTIVE_MARKER" ] || return 1
	_aname=$(head -n1 "$TS_ACTIVE_MARKER" 2>/dev/null) || return 1
	_aname=$(printf '%s' "$_aname" | tr -d '\r\n')
	printf '%s' "$_aname" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || return 1
	_adir="${TS_PRIV_ROOT}/${_aname}"
	[ ! -L "$_adir" ] && [ -d "$_adir" ] && [ ! -L "${_adir}/meta" ] && [ -f "${_adir}/meta" ] && [ -r "${_adir}/meta" ] || return 1
	# Strict core metadata read + cross-field consistency validation BEFORE ANY branch or destructive action!
	_sf=$(read_kv_strict "${_adir}/meta" TS_STATE_FILE) || return 1
	_lf=$(read_kv_strict "${_adir}/meta" TS_LEGACY_STATE) || return 1
	_hp=$(read_kv_strict "${_adir}/meta" HAD_PRIMARY) || return 1
	_hl=$(read_kv_strict "${_adir}/meta" HAD_LEGACY) || return 1
	_irot=$(read_kv_strict "${_adir}/meta" IS_KEY_ROTATION) || return 1
	_nkh=$(read_kv_strict "${_adir}/meta" NEW_KEY_SHA256) || return 1
	case "$_sf" in /*) ;; *) return 1 ;; esac
	case "$_lf" in ""|/*) ;; *) return 1 ;; esac
	case "$_hp" in 0|1) ;; *) return 1 ;; esac
	case "$_hl" in 0|1) ;; *) return 1 ;; esac
	case "$_irot" in 0|1) ;; *) return 1 ;; esac
	if [ "$_irot" = "1" ]; then
		printf '%s' "$_nkh" | grep -qE '^[0-9a-fA-F]{64}$' || return 1
	else
		# Reject corrupt metadata where IS_KEY_ROTATION=0 yet NEW_KEY_SHA256 is non-empty!
		[ -z "$_nkh" ] || return 1
	fi
	# Versioned metadata integrity check: v2 requires meta.sha256 + v2 fields; legacy v1 (004818d 6-field meta) remains safely recoverable across upgrades!
	_mver=$(read_kv_opt "${_adir}/meta" META_VER)
	_mver_rc=$?
	if [ "$_mver_rc" -eq 0 ]; then
		[ "$_mver" = "2" ] || return 1
		[ ! -L "${_adir}/meta.sha256" ] && [ -f "${_adir}/meta.sha256" ] && [ -r "${_adir}/meta.sha256" ] || return 1
		local _exp_msha="" _act_msha=""
		_exp_msha=$(head -n1 "${_adir}/meta.sha256" 2>/dev/null) || return 1
		_exp_msha=$(printf '%s' "$_exp_msha" | tr -d ' \r\n\t')
		printf '%s' "$_exp_msha" | grep -qE '^[0-9a-fA-F]{64}$' || return 1
		_act_msha=$(sha256sum "${_adir}/meta" 2>/dev/null | awk '{print $1}') || return 1
		[ "$_act_msha" = "$_exp_msha" ] || return 1
		_hpv=$(read_kv_strict "${_adir}/meta" HAD_PRIOR_VAULT) || return 1
		_hvf=$(read_kv_strict "${_adir}/meta" HAD_VAULT_FILE) || return 1
		_hkf=$(read_kv_strict "${_adir}/meta" HAD_TS_KEY_FILE) || return 1
		_hpe=$(read_kv_strict "${_adir}/meta" HAD_PRIOR_ENABLE) || return 1
		case "$_hpv" in 0|1) ;; *) return 1 ;; esac
		case "$_hvf" in 0|1) ;; *) return 1 ;; esac
		case "$_hkf" in 0|1) ;; *) return 1 ;; esac
		case "$_hpe" in 0|1) ;; *) return 1 ;; esac
		if { [ "$_hvf" = "1" ] || [ "$_hkf" = "1" ]; } && [ "$_hpv" != "1" ]; then
			return 1
		fi
	elif [ "$_mver_rc" -eq 2 ]; then
		# Unversioned legacy metadata (exact 6-field schema from 004818d OR exact 10-field schema from b70ce5f): must NOT have meta.sha256!
		[ ! -e "${_adir}/meta.sha256" ] || return 1
		local _leg_kind=""
		_leg_kind=$(awk '
			BEGIN { FS="="; n=0; ext=0 }
			{
				k=$1
				if (seen[k]++) exit 2
				if (k=="TS_STATE_FILE" || k=="TS_LEGACY_STATE" || k=="HAD_PRIMARY" || k=="HAD_LEGACY" || k=="IS_KEY_ROTATION" || k=="NEW_KEY_SHA256") {
					n++
				} else if (k=="HAD_PRIOR_VAULT" || k=="HAD_VAULT_FILE" || k=="HAD_TS_KEY_FILE" || k=="HAD_PRIOR_ENABLE") {
					n++; ext++
				} else {
					exit 2
				}
			}
			END {
				if (n == 6 && ext == 0) printf "6"
				else if (n == 10 && ext == 4) printf "10"
				else exit 2
			}
		' "${_adir}/meta" 2>/dev/null) || return 1
		if [ "$_leg_kind" = "10" ]; then
			_hpv=$(read_kv_strict "${_adir}/meta" HAD_PRIOR_VAULT) || return 1
			_hvf=$(read_kv_strict "${_adir}/meta" HAD_VAULT_FILE) || return 1
			_hkf=$(read_kv_strict "${_adir}/meta" HAD_TS_KEY_FILE) || return 1
			_hpe=$(read_kv_strict "${_adir}/meta" HAD_PRIOR_ENABLE) || return 1
			case "$_hpv" in 0|1) ;; *) return 1 ;; esac
			case "$_hvf" in 0|1) ;; *) return 1 ;; esac
			case "$_hkf" in 0|1) ;; *) return 1 ;; esac
			case "$_hpe" in 0|1) ;; *) return 1 ;; esac
			if { [ "$_hvf" = "1" ] || [ "$_hkf" = "1" ]; } && [ "$_hpv" != "1" ]; then
				return 1
			fi
		elif [ "$_leg_kind" = "6" ]; then
			_legacy_v1_6=1
			_hpv="1"; _hvf="0"; _hkf="0"; _hpe="0"
		else
			return 1
		fi
	else
		return 1
	fi

	# Replay any pending Vault journal first; treat ANY inconclusive Vault read or local key read error as PENDING (NEVER undo a potentially committed rotation)!
	if [ "$_irot" = "1" ]; then
		local _vg="" _vok="" _vrev="" _vhts="" _cur_k="" _ckh="" _vl=0 _committed=0 _inconclusive=0
		_vg=$("${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call get </dev/null 2>/dev/null || true)
		_vok=$(printf '%s' "$_vg" | jsonfilter -e '$.success' 2>/dev/null || true)
		if [ "$_vok" != "true" ] && [ "$_vok" != "1" ]; then
			# Vault returned busy/recovery_failed/error — treat as pending and retry later!
			return 1
		fi
		# For legacy 6-field first enrollment (004818d) with no prior Tailscale state: recognize confirmed uninitialized Vault (rev=1, has_tailscale_auth_key=false)!
		if [ "$_legacy_v1_6" = "1" ] && [ "$_hp" = "0" ] && [ "$_hl" = "0" ]; then
			_vrev=$(printf '%s' "$_vg" | jsonfilter -e '$.revision' 2>/dev/null | tr -cd '0-9')
			_vhts=$(printf '%s' "$_vg" | jsonfilter -e '$.has_tailscale_auth_key' 2>/dev/null || true)
			if [ "$_vrev" = "1" ] && { [ "$_vhts" = "false" ] || [ "$_vhts" = "0" ]; }; then
				_hpv="0"
			fi
		fi
		exec 9>"$VAULT_LOCK"
		while ! flock -s -n 9 2>/dev/null; do
			_vl=$((_vl + 1))
			[ "$_vl" -ge 5 ] && break
			sleep 1
		done
		if [ "$_vl" -ge 5 ]; then
			exec 9>&-
			return 1
		fi
		if [ -e "$VAULT_COMMIT_JOURNAL" ]; then
			_inconclusive=1
		elif _cur_k=$(read_tailscale_key_strict "$_hpv" "$_hvf" "$_hkf"); then
			if [ -n "$_cur_k" ]; then
				_ckh=$(printf '%s' "$_cur_k" | sha256sum 2>/dev/null | awk '{print $1}')
				if ! printf '%s' "$_ckh" | grep -qE '^[0-9a-fA-F]{64}$'; then
					_inconclusive=1
				elif [ "$_ckh" = "$_nkh" ]; then
					_committed=1
				fi
			fi
		else
			# Authoritative Vault key read failed -> treat as inconclusive/pending!
			_inconclusive=1
		fi
		exec 9>&-
		if [ "$_inconclusive" = "1" ]; then
			return 1
		fi
		if [ "$_committed" = "1" ]; then
			# Durably clear & verify disable flag BEFORE enabling autostart and retiring active_tx!
			if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
				if ! rm -f "$TS_DIS_FLAG" 2>/dev/null || [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
					logger -t doanduy_remote "CRITICAL: Could not clear $TS_DIS_FLAG during committed tx recovery"
					return 1
				fi
				sync_path_best_effort /etc/config
				sync
			fi
			# Atomically replace any RO-overlay boot stub with guarded real init script & finalize autostart BEFORE retiring active_tx!
			ensure_tailscale_init_guard || return 1
			enable_tailscale_verified || return 1
			retire_active_tx_dir "$_adir" || return 1
			run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
			return 0
		fi
	fi

	# Confirmed uncommitted power-interrupted transaction -> verify procd+daemon stop FIRST, then restore persisted pre-rotation state!
	if ! stop_tailscaled_verified; then
		logger -t doanduy_remote "CRITICAL: Could not stop tailscaled during interrupted tx recovery; backup preserved at ${_adir}"
		return 1
	fi
	if [ "$_hp" = "1" ]; then
		if [ -e "${_adir}/state_primary.bak" ]; then
			mkdir -p "$(dirname "$_sf")" 2>/dev/null || true
			if (umask 077; cp -f "${_adir}/state_primary.bak" "${_sf}.rec.$$" && chmod 600 "${_sf}.rec.$$" && mv -f "${_sf}.rec.$$" "$_sf"); then
				sync_path_best_effort "$_sf"
			else
				rm -f "${_sf}.rec.$$" 2>/dev/null
				_ok=0
			fi
		else
			_ok=0
		fi
	else
		if [ -e "$_sf" ]; then
			rm -f "$_sf" 2>/dev/null && [ ! -e "$_sf" ] || _ok=0
		fi
	fi
	if [ "$_ok" = "1" ] && [ "$_hl" = "1" ] && [ -n "$_lf" ]; then
		if [ -e "${_adir}/state_legacy.bak" ]; then
			mkdir -p "$(dirname "$_lf")" 2>/dev/null || true
			if (umask 077; cp -f "${_adir}/state_legacy.bak" "${_lf}.rec.$$" && chmod 600 "${_lf}.rec.$$" && mv -f "${_lf}.rec.$$" "$_lf"); then
				sync_path_best_effort "$_lf"
			else
				rm -f "${_lf}.rec.$$" 2>/dev/null
				_ok=0
			fi
		else
			_ok=0
		fi
	fi
	sync
	if [ "$_ok" = "1" ]; then
		ensure_tailscale_init_guard || return 1
		if [ ! -f "$TS_DIS_FLAG" ] && { [ "$_hpe" = "1" ] || { [ "$_legacy_v1_6" = "1" ] && { [ "$_hp" = "1" ] || [ "$_hl" = "1" ]; }; }; }; then
			# Restore boot autostart ONLY if it was enabled before and not disabled!
			enable_tailscale_verified || return 1
		elif [ "$_hp" != "1" ] && [ "$_hl" != "1" ]; then
			rm -f /etc/config/tailscale_ip 2>/dev/null || true
			sync
		fi
		retire_active_tx_dir "$_adir" || return 1
		retire_pending_funnel_for_tx "$_aname" || true
		if [ ! -f "$TS_DIS_FLAG" ] && { [ "$_hpe" = "1" ] || [ "$_legacy_v1_6" = "1" ]; } && { [ "$_hp" = "1" ] || [ "$_hl" = "1" ]; }; then
			run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
		fi
		return 0
	fi
	logger -t doanduy_remote "CRITICAL: Interrupted Tailscale tx recovery failed; tailscaled remains stopped and backup preserved at ${_adir}"
	return 1
}

has_root_password() {
	local h
	h=$(awk -F: '$1=="root"{print $2}' /etc/shadow 2>/dev/null)
	case "$h" in
		""|"!"|"*"|"!!"|"x") return 1 ;;
		*) return 0 ;;
	esac
}

get_lan_dev() {
	local dev=""
	dev=$(ubus call network.interface.lan status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null)
	[ -n "$dev" ] && [ -d "/sys/class/net/$dev" ] || dev="br-lan"
	printf '%s' "$dev"
}

find_ts_bin() {
	local b
	for b in /usr/sbin/tailscale /usr/bin/tailscale $(command -v tailscale 2>/dev/null); do
		[ -x "$b" ] && { printf '%s' "$b"; return 0; }
	done
	return 1
}

ensure_tailscale_binary() {
	mkdir -p /etc/tailscale /var/lib/tailscale /dev/net 2>/dev/null
	[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null

	if [ ! -x /usr/sbin/tailscaled ] && [ ! -x /usr/bin/tailscaled ]; then
		touch /tmp/.ts_installing
		rm -f /tmp/.ts_install.err
		# The package manager checks the configured repository and installs its dependencies.
		# Never unpack executable files from a temporary or unverified archive.
		local rc=1
		local _to=""
		command -v timeout >/dev/null 2>&1 && _to="timeout 120"
		if command -v apk >/dev/null 2>&1; then
			if $_to apk update >>/tmp/.ts_install.log 2>&1 && $_to apk add tailscale >>/tmp/.ts_install.log 2>&1; then
				rc=0
			fi
		elif command -v opkg >/dev/null 2>&1; then
			if $_to opkg update >>/tmp/.ts_install.log 2>&1 && $_to opkg install tailscale >>/tmp/.ts_install.log 2>&1; then
				rc=0
			fi
		fi
		rm -f /tmp/.ts_installing
		[ "$rc" = "0" ] || return 1
	fi

	[ ! -x /usr/sbin/tailscaled ] && [ -x /usr/bin/tailscaled ] && ln -sf /usr/bin/tailscaled /usr/sbin/tailscaled 2>/dev/null
	[ -x /usr/sbin/tailscaled ] || return 1
	[ -e /usr/sbin/tailscale ] || ln -sf /usr/sbin/tailscaled /usr/sbin/tailscale 2>/dev/null
	[ -e /usr/bin/tailscale ] || ln -sf /usr/sbin/tailscale /usr/bin/tailscale 2>/dev/null
	chmod +x /usr/sbin/tailscaled /usr/sbin/tailscale 2>/dev/null

	if [ ! -f /etc/init.d/tailscale ]; then
		write_fallback_tailscale_init || return 1
	fi
	# Atomically guard/upgrade /etc/init.d/tailscale FIRST (preserving any RO boot stub on failure!) BEFORE touching userspace-networking!
	ensure_tailscale_init_guard || return 1
	if [ -f /etc/init.d/tailscale ] && ! grep -q 'userspace-networking' /etc/init.d/tailscale 2>/dev/null; then
		sed -i '/procd_append_param command --state/a \	if ! [ -d /sys/devices/virtual/misc/tun ] && ! lsmod 2>/dev/null | grep -q '\''^tun '\''; then procd_append_param command --tun=userspace-networking; fi' /etc/init.d/tailscale 2>/dev/null
	fi

	if [ ! -f /etc/config/tailscale ]; then
		cat << 'TS_CONF_EOF' > /etc/config/tailscale
config settings 'settings'
	option log_stderr '0'
	option log_stdout '0'
	option port '41641'
	option state_file '/etc/tailscale/tailscaled.state'
	option fw_mode 'nftables'
TS_CONF_EOF
	fi
	return 0
}

resolve_hostname() {
	local h mac4 model lan_dev
	lan_dev=$(get_lan_dev)
	h=$(cat /etc/config/tailscale_hostname 2>/dev/null | tr -d '\r\n ')
	if [ -z "$h" ]; then
		h=$(uci -q get system.@system[0].hostname)
		case "$h" in
			""|OpenWrt|ImmortalWrt|DOANDUY|localhost)
				model=$(cat /tmp/sysinfo/model 2>/dev/null | tr -cs 'a-zA-Z0-9-' '-' | sed 's/^-//;s/-$//')
				mac4=$(cat "/sys/class/net/${lan_dev}/address" 2>/dev/null | tr -d ':\r\n' | tail -c 5)
				h="${model:-router}-${mac4:-0001}"
				;;
		esac
	fi
	h=$(printf '%s' "$h" | tr -cs 'a-zA-Z0-9-' '-' | sed 's/^-//;s/-$//' | cut -c1-48)
	printf '%s' "${h:-doanduy-router}"
}

resolve_subnet() {
	local saved lan_dev cidr="" lan_ip="" lan_mask="" lan_pfx=""
	saved=$(cat /etc/config/tailscale_subnet 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}' | head -n 1)
	if [ -n "$saved" ]; then
		cidr="$saved"
	else
		lan_dev=$(get_lan_dev)
		cidr=$(ip -4 -o addr show dev "$lan_dev" scope global 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="inet"){print $(i+1); exit}}')
		if [ -z "$cidr" ]; then
			lan_ip=$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}')
			case "$lan_ip" in
				*/*) cidr="$lan_ip" ;;
				*.*.*.*)
					lan_mask=$(uci -q get network.lan.netmask 2>/dev/null | tr -d ' \r\n')
					if [ -n "$lan_mask" ]; then
						lan_pfx=$(awk -v m="$lan_mask" 'BEGIN {
							n = split(m, o, ".");
							if (n != 4) exit 1;
							bits = 0; seen_zero = 0;
							for (i = 1; i <= 4; i++) {
								v = o[i] + 0;
								if (v == 255) b = 8;
								else if (v == 254) b = 7;
								else if (v == 252) b = 6;
								else if (v == 248) b = 5;
								else if (v == 240) b = 4;
								else if (v == 224) b = 3;
								else if (v == 192) b = 2;
								else if (v == 128) b = 1;
								else if (v == 0) b = 0;
								else exit 1;
								if (seen_zero && b > 0) exit 1;
								if (b < 8) seen_zero = 1;
								bits += b;
							}
							printf "%d", bits;
						}' 2>/dev/null || true)
					fi
					[ -n "$lan_pfx" ] || lan_pfx="24"
					cidr="${lan_ip}/${lan_pfx}"
					;;
			esac
		fi
		[ -n "$cidr" ] || cidr="192.168.1.1/24"
	fi
	awk -v c="$cidr" 'BEGIN {
		slash = index(c, "/");
		if (slash <= 1) { print "192.168.1.0/24"; exit 0; }
		ip = substr(c, 1, slash - 1);
		pfx = substr(c, slash + 1) + 0;
		if (pfx < 0 || pfx > 32) { print "192.168.1.0/24"; exit 0; }
		n = split(ip, o, ".");
		if (n != 4) { print "192.168.1.0/24"; exit 0; }
		rem = pfx;
		for (i = 1; i <= 4; i++) {
			v = o[i] + 0;
			if (v < 0 || v > 255) { print "192.168.1.0/24"; exit 0; }
			b = (rem >= 8) ? 8 : (rem > 0 ? rem : 0);
			rem -= b;
			step = 1;
			for (k = 0; k < (8 - b); k++) step *= 2;
			net[i] = int(v / step) * step;
		}
		printf "%d.%d.%d.%d/%d", net[1], net[2], net[3], net[4], pfx;
	}'
}

configure_vm_routing() {
	local net_chg=0 ts_zone=""
	if [ "$(uci -q get network.tailscale.device)" != "tailscale0" ]; then
		DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_ops_argv network \
			"set tailscale=interface" \
			"set tailscale.proto=none" \
			"set tailscale.device=tailscale0" >/dev/null 2>&1 && net_chg=1
	fi
	# Never add global main-table 100.64.0.0/10 route (hijacks Viettel/VNPT/MobiFone 4G/5G CGNAT WANs; tailscaled owns table 52!)
	if [ -n "$(uci -q get network.tailscale_cgnat 2>/dev/null)" ]; then
		doanduy_uci_tx_ops_argv network "delete tailscale_cgnat" >/dev/null 2>&1 && net_chg=1
	fi
	if [ "$(uci -q get network.tailscale_cgnat6.target)" != "fd7a:115c:a1e0::/48" ]; then
		DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_ops_argv network \
			"set tailscale_cgnat6=route6" \
			"set tailscale_cgnat6.interface=tailscale" \
			"set tailscale_cgnat6.target=fd7a:115c:a1e0::/48" >/dev/null 2>&1 && net_chg=1
	fi
	[ "$net_chg" = "1" ] && { /etc/init.d/network reload </dev/null >/dev/null 2>&1 || true; }

	ts_zone=$(uci show firewall 2>/dev/null | grep -i "\.name='tailscale'" | cut -d'.' -f2 | head -n 1)
	if [ -z "$ts_zone" ] || ! uci show firewall 2>/dev/null | grep -q "\.src='tailscale'"; then
		local _fw_ops="" _fw_rc=0
		_fw_ops=$(mktemp /tmp/dd_ts_fw_ops.XXXXXX 2>/dev/null || true)
		if [ -n "$_fw_ops" ] && [ -f "$_fw_ops" ]; then
			: > "$_fw_ops"
			if [ -z "$(uci show firewall 2>/dev/null | grep -i "\.name='tailscale'")" ]; then
				cat >> "$_fw_ops" << 'EOF_TSFW'
add zone
set @zone[-1].name=tailscale
set @zone[-1].input=ACCEPT
set @zone[-1].output=ACCEPT
set @zone[-1].forward=ACCEPT
set @zone[-1].masq=1
set @zone[-1].mtu_fix=1
set @zone[-1].device=tailscale0
add_list @zone[-1].network=tailscale
EOF_TSFW
			fi
			if ! uci show firewall 2>/dev/null | grep -q "\.src='tailscale'"; then
				cat >> "$_fw_ops" << 'EOF_TSFWD'
add forwarding
set @forwarding[-1].src=tailscale
set @forwarding[-1].dest=lan
add forwarding
set @forwarding[-1].src=lan
set @forwarding[-1].dest=tailscale
add forwarding
set @forwarding[-1].src=tailscale
set @forwarding[-1].dest=wan
EOF_TSFWD
			fi
			DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit firewall "$_fw_ops" >/dev/null 2>&1 || _fw_rc=$?
			rm -f "$_fw_ops" 2>/dev/null || true
			[ "$_fw_rc" -eq 0 ] || [ "$_fw_rc" -eq 3 ] && /etc/init.d/firewall reload </dev/null >/dev/null 2>&1 || true
		fi
	fi

	if [ "$(uci -q get uhttpd.main.rfc1918_filter)" = "1" ]; then
		doanduy_uci_tx_ops_argv uhttpd "set main.rfc1918_filter=0" >/dev/null 2>&1 && \
			/etc/init.d/uhttpd reload </dev/null >/dev/null 2>&1 || true
	fi
}

cmd_up() {
	local key_in="$1" enable_funnel="$2" quiet="$3" readonly_vault="${4:-0}"
	local pending_tx_json="" pending_tx_rev="" rot_req_id="${TS_ROT_REQ_ID:-}" claimed_file="${TS_ROT_CLAIMED_FILE:-}"
	finish_rot_terminal() {
		local _st="$1" _rsn="${2:-}"
		if [ -n "$rot_req_id" ]; then
			mkdir -p "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
			chmod 700 "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
			(
				exec 7>"$TS_ROT_Q_LOCK"
				_flock_x_wait 7 5 || true
				# Durably persist terminal status FIRST, THEN remove claim file so crashes leave claim intact for reaping (P2-02)!
				if _write_ts_rot_status_unlocked "$_st" "$rot_req_id" "$_rsn"; then
					if [ -n "$claimed_file" ]; then
						rm -f "$claimed_file" 2>/dev/null || true
						local _cdir=""
						_cdir=$(dirname "$claimed_file")
						case "$_cdir" in /tmp/ts_*_priv.*) rmdir "$_cdir" 2>/dev/null || true ;; esac
						ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
					fi
				fi
			) 2>/dev/null || true
			claimed_file=""
		elif [ -n "$claimed_file" ]; then
			rm -f "$claimed_file" 2>/dev/null || true
			local _cdir=""
			_cdir=$(dirname "$claimed_file")
			case "$_cdir" in /tmp/ts_*_priv.*) rmdir "$_cdir" 2>/dev/null || true ;; esac
			claimed_file=""
		fi
	}
	finish_rot_fail() {
		finish_rot_terminal "failed" "${1:-error}"
	}
	if [ -n "$rot_req_id" ]; then
		if ! ts_rot_is_valid_id "$rot_req_id"; then
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"code":"invalid_rot_req_id","message":"Mã yêu cầu đổi Tailscale Key không hợp lệ!"}'
			return 1
		fi
		# Atomically claim the exact immutable per-ID queue item under TS_ROT_Q_LOCK; NEVER touch or unlink another request's file!
		if [ -z "$claimed_file" ]; then
			local _my_st="" _src_item="${TS_ROT_QUEUE_DIR}/${rot_req_id}.json" _dst_claim="" _claim_ok=0
			_my_st=$(ts_proc_starttime "$$" || true)
			_dst_claim="${TS_ROT_QUEUE_DIR}/${rot_req_id}.claimed.$$.${_my_st}"
			mkdir -p "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
			chmod 700 "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
			exec 7>"$TS_ROT_Q_LOCK"
			if _flock_x_wait 7 5; then
				if [ -n "$_my_st" ] && ts_rot_has_valid_published_status_unlocked "$rot_req_id" && [ ! -L "$_src_item" ] && [ -f "$_src_item" ] && mv "$_src_item" "$_dst_claim" 2>/dev/null; then
					_claim_ok=1
				else
					local _cur_st=""
					_cur_st=$(awk -F= '$1=="STATE"{print $2; exit}' "${TS_ROT_QUEUE_DIR}/${rot_req_id}.status" 2>/dev/null | tr -d ' \r\n')
					if [ "$_cur_st" != "succeeded" ] && [ "$_cur_st" != "superseded" ]; then
						_write_ts_rot_status_unlocked "failed" "$rot_req_id" "claim_missing" || true
					fi
				fi
			fi
			{ command exec 7>&-; } 2>/dev/null || true
			if [ "$_claim_ok" != "1" ]; then
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"code":"rotation_claim_missing","message":"Yêu cầu đổi Tailscale Key không tồn tại hoặc đã bị thay thế — từ chối xác thực bằng khóa cũ!"}'
				return 1
			fi
			claimed_file="$_dst_claim"
		fi
		if [ -L "$claimed_file" ] || [ ! -f "$claimed_file" ]; then
			finish_rot_fail "claim_missing"
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"code":"rotation_claim_missing","message":"Không tìm thấy tệp yêu cầu đổi Tailscale Key đã nhận quyền!"}'
			return 1
		fi
		# Retain $claimed_file on disk until terminal status is durably persisted (P2-02)!
		pending_tx_json=$(cat "$claimed_file" 2>/dev/null || true)
		local _claimed_rid="" _claimed_key=""
		if [ -n "$pending_tx_json" ]; then
			_claimed_rid=$(printf '%s' "$pending_tx_json" | jsonfilter -e '$.ts_rot_req_id' 2>/dev/null | tr -d ' "\r\n\t')
			pending_tx_rev=$(printf '%s' "$pending_tx_json" | jsonfilter -e '$.expected_revision' 2>/dev/null | tr -cd '0-9')
			_claimed_key=$(printf '%s' "$pending_tx_json" | jsonfilter -e '$.tailscale_auth_key' 2>/dev/null | tr -d ' "\r\n\t')
		fi
		if [ -z "$pending_tx_json" ] || [ "$_claimed_rid" != "$rot_req_id" ] || [ -z "$_claimed_key" ]; then
			finish_rot_fail "claim_mismatch"
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"code":"rotation_claim_mismatch","message":"Nội dung yêu cầu đổi Tailscale Key không khớp mã định danh — đã hủy an toàn trước khi xác thực!"}'
			return 1
		fi
		key_in="$_claimed_key"
		write_ts_rot_status "accepted" "$rot_req_id" "running"
	elif [ -n "${TS_PENDING_TX_FILE:-}" ] && [ -f "$TS_PENDING_TX_FILE" ]; then
		pending_tx_json=$(cat "$TS_PENDING_TX_FILE" 2>/dev/null || true)
		rm -f "$TS_PENDING_TX_FILE" 2>/dev/null
		local _tdir
		_tdir=$(dirname "$TS_PENDING_TX_FILE")
		case "$_tdir" in /tmp/ts_*_priv.*) rmdir "$_tdir" 2>/dev/null || true ;; esac
		if [ -n "$pending_tx_json" ]; then
			pending_tx_rev=$(printf '%s' "$pending_tx_json" | jsonfilter -e '$.expected_revision' 2>/dev/null | tr -cd '0-9')
			if [ -z "$key_in" ]; then
				key_in=$(printf '%s' "$pending_tx_json" | jsonfilter -e '$.tailscale_auth_key' 2>/dev/null | tr -d ' "\r\n\t')
			fi
		fi
	fi
	if [ -z "$key_in" ] && [ -n "${TS_KEY_INPUT_FILE:-}" ] && [ -f "$TS_KEY_INPUT_FILE" ]; then
		key_in=$(head -n1 "$TS_KEY_INPUT_FILE" 2>/dev/null | tr -d ' "\r\n\t')
		rm -f "$TS_KEY_INPUT_FILE" 2>/dev/null
		local _kdir
		_kdir=$(dirname "$TS_KEY_INPUT_FILE")
		case "$_kdir" in /tmp/ts_*_priv.*) rmdir "$_kdir" 2>/dev/null || true ;; esac
	fi
	# Preserve durable TS_DIS_FLAG through enrollment & rollback; only clear after verified authentication!
	local was_disabled=0 had_prior_running=0
	if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
		was_disabled=1
	fi
	pidof tailscaled >/dev/null 2>&1 && had_prior_running=1
	rm -f /tmp/.ts_auth_url 2>/dev/null
	if [ ! -x /usr/sbin/tailscaled ] && [ ! -x /usr/bin/tailscaled ] && [ "$quiet" != "1" ] && [ "${TS_SYNC_MODE:-0}" != "1" ]; then
		touch /tmp/.ts_installing
		rm -f /tmp/.ts_install.log
		local bg_kf="" bg_txf="" bg_dir=""
		if [ -n "$pending_tx_json" ] || [ -n "$key_in" ]; then
			bg_dir=$(mktemp -d /tmp/ts_bg_priv.XXXXXX) || { echo '{"success":false,"message":"Không thể tạo thư mục tạm an toàn!"}'; return 1; }
			chmod 700 "$bg_dir" 2>/dev/null || { rm -rf "$bg_dir" 2>/dev/null; return 1; }
			if [ -n "$pending_tx_json" ]; then
				bg_txf="${bg_dir}/pending_tx.json"
				if ! (umask 077; printf '%s\n' "$pending_tx_json" > "$bg_txf" && chmod 600 "$bg_txf"); then
					rm -rf "$bg_dir" 2>/dev/null
					return 1
				fi
			elif [ -n "$key_in" ]; then
				bg_kf="${bg_dir}/authkey"
				if ! (umask 077; printf '%s\n' "$key_in" > "$bg_kf" && chmod 600 "$bg_kf"); then
					rm -rf "$bg_dir" 2>/dev/null
					return 1
				fi
			fi
		fi
		TS_SYNC_MODE=1 TS_KEY_INPUT_FILE="$bg_kf" TS_PENDING_TX_FILE="$bg_txf" TS_ROT_CLAIMED_FILE="$bg_txf" TS_ROT_REQ_ID="$rot_req_id" /usr/bin/doanduy_remote_auto.sh up_sync "" "$enable_funnel" >/tmp/.ts_install.log 2>&1 </dev/null 8>&- &
		json_init
		json_add_boolean "success" 1
		json_add_boolean "installing" 1
		json_add_string "message" "⏳ Đang tải & cài Tailscale (~1-2 phút). Giao diện sẽ tự cập nhật link đăng nhập hoặc IP khi xong!"
		json_dump
		return 0
	fi
	if ! ensure_tailscale_binary; then
		finish_rot_fail "install_failed"
		[ "$quiet" = "1" ] && return 1
		local inst_err
		inst_err=$(tail -n 3 /tmp/.ts_install.log 2>/dev/null | tr '\n' ' ')
		json_init
		json_add_boolean "success" 0
		json_add_string "message" "Không cài được Tailscale từ kho gói OpenWrt${inst_err:+ ($inst_err)}."
		json_dump
		return 1
	fi

	local ts_bin
	ts_bin=$(find_ts_bin)
	[ -n "$ts_bin" ] || { finish_rot_fail "missing_ts_bin"; return 1; }

	# First recover any prior power-interrupted key rotation persisted on flash!
	if ! recover_interrupted_ts_tx; then
		finish_rot_fail "recovery_failed"
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"code":"recovery_failed","message":"Không thể phục hồi bản sao lưu Tailscale từ phiên bị gián đoạn trước đó — đã dừng an toàn để bảo vệ khóa cũ!"}'
		return 1
	fi

	local key="$key_in" prev_key="" is_new=0 auth_file="" orig_ts_rev="1"
	prev_key=$(read_tailscale_key)
	[ -z "$key" ] && key="$prev_key"

	local ts_priv_dir="" ts_auth_dir="" auth_file="" state_bak1="" state_bak2="" had_state=0 had_primary=0 had_legacy=0 mutated_state=0
	local had_prior_vault=0 had_vault_file=0 had_ts_key_file=0 had_prior_enable=0
	local ts_state_file="" ts_legacy_state="/var/lib/tailscale/tailscaled.state"
	ts_state_file=$(uci -q get tailscale.settings.state_file 2>/dev/null | tr -d '\r\n')
	[ -n "$ts_state_file" ] || ts_state_file="/etc/tailscale/tailscaled.state"
	[ "$ts_state_file" = "$ts_legacy_state" ] && ts_legacy_state=""

	if ! ensure_ts_priv_root || ! ensure_private_dir "$TS_AUTH_TMP_ROOT"; then
		finish_rot_fail "priv_dir_failed"
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo thư mục gốc an toàn (0700) cho Tailscale!"}'
		return 1
	fi
	# Reclaim unreferenced pre-publication staging orphans under exclusive lock BEFORE allocating new flash space!
	reclaim_staging_orphans || true
	ts_priv_dir=$(mktemp -d "${TS_PRIV_ROOT}/run.XXXXXX") || {
		finish_rot_fail "priv_dir_failed"
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo thư mục sao lưu bền vững (0700) cho Tailscale!"}'
		return 1
	}
	chmod 700 "$ts_priv_dir" 2>/dev/null || { rm -rf "$ts_priv_dir" 2>/dev/null; finish_rot_fail "priv_dir_failed"; return 1; }
	# Pre-allocate .active_tx protection marker BEFORE any mutation so failure paths NEVER need disk allocation to preserve backups!
	if ! (umask 077; printf 'active\n' > "${ts_priv_dir}/.active_tx" && chmod 600 "${ts_priv_dir}/.active_tx"); then
		rm -rf "$ts_priv_dir" 2>/dev/null
		finish_rot_fail "active_tx_failed"
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo dấu bảo vệ giao dịch Tailscale trên bộ nhớ bền vững!"}'
		return 1
	fi

	if [ -n "$key" ]; then
		[ "$key" != "$prev_key" ] && is_new=1
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			if [ -n "$pending_tx_json" ] && [ -n "$pending_tx_rev" ] && [ "$pending_tx_rev" -gt 0 ] 2>/dev/null; then
				orig_ts_rev="$pending_tx_rev"
			else
				local vg_res="" vg_ok="" vg_rev=""
				vg_res=$( "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call get </dev/null 2>/dev/null || true )
				vg_ok=$(printf '%s' "$vg_res" | jsonfilter -e '$.success' 2>/dev/null || true)
				vg_rev=$(printf '%s' "$vg_res" | jsonfilter -e '$.revision' 2>/dev/null | tr -cd '0-9')
				if { [ "$vg_ok" != "true" ] && [ "$vg_ok" != "1" ]; } || [ -z "$vg_rev" ] || [ "$vg_rev" -le 0 ] 2>/dev/null; then
					rm -rf "$ts_priv_dir" 2>/dev/null
					finish_rot_fail "vault_unavailable"
					[ "$quiet" = "1" ] && return 1
					echo '{"success":false,"code":"vault_unavailable","message":"Không đọc được phiên bản Kho Key hiện tại — hủy đổi Tailscale Key để bảo vệ dữ liệu!"}'
					return 1
				fi
				orig_ts_rev="$vg_rev"
			fi
		fi
		# ALWAYS authenticate from a volatile tmpfs 0600 file inside a private 0700 directory (never persist authkey on flash)!
		ts_auth_dir=$(mktemp -d "${TS_AUTH_TMP_ROOT}/a.XXXXXX") || {
			rm -rf "$ts_priv_dir" 2>/dev/null
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể tạo thư mục xác thực tạm (0700) cho Tailscale!"}'
			return 1
		}
		chmod 700 "$ts_auth_dir" 2>/dev/null || { rm -rf "$ts_auth_dir" "$ts_priv_dir" 2>/dev/null; return 1; }
		auth_file="${ts_auth_dir}/authkey"
		if ! (umask 077; printf '%s\n' "$key" > "$auth_file" && chmod 600 "$auth_file"); then
			rm -rf "$ts_auth_dir" "$ts_priv_dir" 2>/dev/null
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể tạo tệp xác thực Tailscale tạm an toàn (0600)!"}'
			return 1
		fi
	fi

	local hn subnet
	hn=$(resolve_hostname)
	subnet=$(resolve_subnet)

	complete_ts_tx_cleanup() {
		rm -f "$auth_file" "$TS_AUTH_BOOT_FLAG" 2>/dev/null || true
		[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null || true
		# Crash-safe ordering: durably remove & verify active_tx pointer BEFORE deleting target dir/files!
		retire_active_tx_dir "$ts_priv_dir"
	}

	restore_tailscale_state() {
		rm -f "$TS_AUTH_BOOT_FLAG" 2>/dev/null || true
		retire_pending_funnel_for_tx "${ts_priv_dir##*/}" || true
		# Never touch existing enrollment if this run did not mutate Tailscale state files!
		if [ "$mutated_state" != "1" ]; then
			if [ "$was_disabled" = "1" ] && [ "$had_prior_running" = "0" ] && pidof tailscaled >/dev/null 2>&1; then
				stop_tailscaled_verified || return 1
			fi
			complete_ts_tx_cleanup || return 1
			return 0
		fi
		local rest_ok=1
		if [ -n "$ts_bin" ]; then
			run_ts_bounded 5 "$ts_bin" down >/dev/null 2>&1 || true
		fi
		# Verify tailscaled is genuinely stopped (and not respawned by procd) BEFORE restoring files or claiming stopped!
		if ! stop_tailscaled_verified; then
			logger -t doanduy_remote "CRITICAL: rollback_failed — could not stop tailscaled; backup preserved at ${ts_priv_dir}"
			rm -f "$auth_file" 2>/dev/null
			[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
			return 1
		fi
		# Primary state path: restore backup if it existed before mutation, else remove newly created state!
		if [ "$had_primary" = "1" ]; then
			if [ -n "$state_bak1" ] && [ -e "$state_bak1" ]; then
				mkdir -p "$(dirname "$ts_state_file")" 2>/dev/null || true
				if (umask 077; cp -f "$state_bak1" "${ts_state_file}.rest.$$" && chmod 600 "${ts_state_file}.rest.$$" && mv -f "${ts_state_file}.rest.$$" "$ts_state_file"); then
					sync_path_best_effort "$ts_state_file"
				else
					rm -f "${ts_state_file}.rest.$$" 2>/dev/null
					rest_ok=0
					logger -t doanduy_remote "CRITICAL: rollback_failed — failed restoring ${ts_state_file}; backup preserved at ${state_bak1}"
				fi
			else
				rest_ok=0
			fi
		else
			if [ -e "$ts_state_file" ]; then
				rm -f "$ts_state_file" 2>/dev/null && [ ! -e "$ts_state_file" ] || rest_ok=0
			fi
		fi
		# Legacy state path: restore backup if we removed legacy state during this mutation!
		if [ "$had_legacy" = "1" ] && [ -n "$ts_legacy_state" ]; then
			if [ -n "$state_bak2" ] && [ -e "$state_bak2" ]; then
				mkdir -p "$(dirname "$ts_legacy_state")" 2>/dev/null || true
				if (umask 077; cp -f "$state_bak2" "${ts_legacy_state}.rest.$$" && chmod 600 "${ts_legacy_state}.rest.$$" && mv -f "${ts_legacy_state}.rest.$$" "$ts_legacy_state"); then
					sync_path_best_effort "$ts_legacy_state"
				else
					rm -f "${ts_legacy_state}.rest.$$" 2>/dev/null
					rest_ok=0
					logger -t doanduy_remote "CRITICAL: rollback_failed — failed restoring ${ts_legacy_state}; backup preserved at ${state_bak2}"
				fi
			else
				rest_ok=0
			fi
		fi
		sync
		# ONLY restore autostart, retire active_tx, AND restart tailscaled AFTER 100% verified restoration!
		if [ "$rest_ok" = "1" ]; then
			if [ ! -f "$TS_DIS_FLAG" ] && [ "$had_prior_enable" = "1" ]; then
				if ! enable_tailscale_verified; then
					logger -t doanduy_remote "CRITICAL: rollback_failed — restored state but could not verify tailscale enable; keeping active_tx at ${ts_priv_dir}"
					rm -f "$auth_file" 2>/dev/null
					[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
					return 1
				fi
			elif [ "$had_primary" != "1" ] && [ "$had_legacy" != "1" ]; then
				rm -f /etc/config/tailscale_ip 2>/dev/null || true
				sync
			fi
			if ! complete_ts_tx_cleanup; then
				logger -t doanduy_remote "CRITICAL: rollback_failed — restored state but could not retire active_tx at ${ts_priv_dir}"
				return 1
			fi
			if [ ! -f "$TS_DIS_FLAG" ] && { [ "$had_prior_running" = "1" ] || [ "$had_prior_enable" = "1" ]; } && { [ "$had_primary" = "1" ] || [ "$had_legacy" = "1" ]; }; then
				run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
			fi
			return 0
		fi
		logger -t doanduy_remote "CRITICAL: rollback_failed — tailscaled remains stopped & persistent backup kept at ${ts_priv_dir}"
		rm -f "$auth_file" 2>/dev/null
		[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
		return 1
	}

	cleanup_ts_priv() {
		rm -f "$auth_file" 2>/dev/null
		[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
		# NEVER discard persistent state backups while pre-allocated .active_tx or backup files remain!
		if [ ! -e "${ts_priv_dir}/.active_tx" ] && [ ! -e "$state_bak1" ] && [ ! -e "$state_bak2" ]; then
			rm -rf "$ts_priv_dir" 2>/dev/null
		fi
	}

	if [ "$is_new" = "1" ] || [ ! -s "$ts_state_file" ]; then
		mutated_state=1
		# ALWAYS back up EVERY existing state file onto PERSISTENT storage & sync BEFORE removing ANY live state!
		if [ -e "$ts_state_file" ]; then
			state_bak1="${ts_priv_dir}/state_primary.bak"
			if (umask 077; cp -f "$ts_state_file" "$state_bak1" && chmod 600 "$state_bak1"); then
				had_primary=1
				had_state=1
			else
				complete_ts_tx_cleanup
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể sao lưu bền vững trạng thái Tailscale chính trước khi đặt lại!"}'
				return 1
			fi
		fi
		local remove_legacy=0
		[ "$is_new" = "1" ] && [ -n "$ts_legacy_state" ] && [ -e "$ts_legacy_state" ] && remove_legacy=1
		if [ "$remove_legacy" = "1" ]; then
			state_bak2="${ts_priv_dir}/state_legacy.bak"
			if (umask 077; cp -f "$ts_legacy_state" "$state_bak2" && chmod 600 "$state_bak2"); then
				had_legacy=1
				had_state=1
			else
				complete_ts_tx_cleanup
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể sao lưu bền vững trạng thái Tailscale phụ (/var/lib) trước khi đặt lại!"}'
				return 1
			fi
		fi
		# Record pre-mutation Vault & boot-enable state BEFORE writing transaction metadata or disabling autostart!
		[ -e "$VAULT_FILE" ] && had_vault_file=1
		[ -e "$TS_KEY_FILE" ] && had_ts_key_file=1
		if [ "$had_vault_file" = "1" ] || [ "$had_ts_key_file" = "1" ] || [ -e "$VAULT_MULTI_FILE" ]; then
			had_prior_vault=1
		fi
		is_tailscale_enabled && had_prior_enable=1
		# Persist transaction metadata & active_tx recovery pointer + sync BEFORE deleting live state files!
		local _act_tmp="${TS_ACTIVE_MARKER}.tmp.$$" _is_rot="0" _new_kh=""
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			_is_rot="1"
			_new_kh=$(printf '%s' "$key" | sha256sum 2>/dev/null | awk '{print $1}')
			if ! printf '%s' "$_new_kh" | grep -qE '^[0-9a-fA-F]{64}$'; then
				complete_ts_tx_cleanup || true
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể tính mã băm SHA-256 cho khóa Tailscale mới — hủy an toàn!"}'
				return 1
			fi
		fi
		if ! (umask 077; printf 'META_VER=2\nTS_STATE_FILE=%s\nTS_LEGACY_STATE=%s\nHAD_PRIMARY=%s\nHAD_LEGACY=%s\nIS_KEY_ROTATION=%s\nNEW_KEY_SHA256=%s\nHAD_PRIOR_VAULT=%s\nHAD_VAULT_FILE=%s\nHAD_TS_KEY_FILE=%s\nHAD_PRIOR_ENABLE=%s\n' "$ts_state_file" "$ts_legacy_state" "$had_primary" "$had_legacy" "$_is_rot" "$_new_kh" "$had_prior_vault" "$had_vault_file" "$had_ts_key_file" "$had_prior_enable" > "${ts_priv_dir}/meta" && chmod 600 "${ts_priv_dir}/meta" && sha256sum "${ts_priv_dir}/meta" | awk '{print $1}' > "${ts_priv_dir}/meta.sha256" && grep -qE '^[0-9a-fA-F]{64}$' "${ts_priv_dir}/meta.sha256" && chmod 600 "${ts_priv_dir}/meta.sha256" && printf '%s\n' "${ts_priv_dir##*/}" > "$_act_tmp" && chmod 600 "$_act_tmp" && mv -f "$_act_tmp" "$TS_ACTIVE_MARKER"); then
			rm -f "$_act_tmp" 2>/dev/null
			complete_ts_tx_cleanup || true
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể ghi dấu phục hồi bền vững trên flash trước khi đặt lại Tailscale!"}'
			return 1
		fi
		sync_path_best_effort "$state_bak1"
		sync_path_best_effort "$state_bak2"
		sync_path_best_effort "${ts_priv_dir}/meta"
		sync_path_best_effort "${ts_priv_dir}/meta.sha256"
		sync_path_best_effort "$TS_ACTIVE_MARKER"
		sync_path_best_effort "$TS_PRIV_ROOT"
		# Disable stock START=80 auto-start BEFORE mutating live state so a mid-rotation reboot runs recovery BEFORE activating any uncommitted state!
		if ! stop_tailscaled_verified; then
			local _abort_restored=1
			if [ "$had_prior_enable" = "1" ]; then
				enable_tailscale_verified || _abort_restored=0
			fi
			if [ "$_abort_restored" = "1" ]; then
				complete_ts_tx_cleanup || _abort_restored=0
			else
				rm -f "$auth_file" "$TS_AUTH_BOOT_FLAG" 2>/dev/null || true
				[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null || true
			fi
			if [ "$_abort_restored" = "1" ] && [ "$had_state" = "1" ] && [ ! -f "$TS_DIS_FLAG" ] && ! pidof tailscaled >/dev/null 2>&1; then
				run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
			fi
			[ "$quiet" = "1" ] && return 1
			if [ "$_abort_restored" = "1" ]; then
				echo '{"success":false,"message":"Không thể dừng tiến trình tailscaled đang chạy trước khi đặt lại trạng thái — đã hủy an toàn và giữ nguyên cấu hình cũ!"}'
			else
				echo '{"success":false,"code":"rollback_failed","message":"CẢNH BÁO: Không thể dừng tailscaled và không thể khôi phục cờ tự khởi động — đã giữ dấu phục hồi trên flash!"}'
			fi
			return 1
		fi
		sync
		local rm_ok=1
		if [ -e "$ts_state_file" ]; then
			rm -f "$ts_state_file" 2>/dev/null && [ ! -e "$ts_state_file" ] || rm_ok=0
		fi
		if [ "$rm_ok" = "1" ] && [ "$remove_legacy" = "1" ] && [ -e "$ts_legacy_state" ]; then
			rm -f "$ts_legacy_state" 2>/dev/null && [ ! -e "$ts_legacy_state" ] || rm_ok=0
		fi
		if [ "$rm_ok" != "1" ]; then
			local _rd0=0
			restore_tailscale_state && _rd0=1
			cleanup_ts_priv
			[ "$quiet" = "1" ] && return 1
			if [ "$_rd0" = "1" ]; then
				echo '{"success":false,"message":"Không thể xóa trạng thái Tailscale cũ trước khi xác thực Key mới — đã khôi phục an toàn!"}'
			else
				echo '{"success":false,"code":"rollback_failed","message":"CẢNH BÁO: Không thể xóa trạng thái cũ và khôi phục THẤT BẠI — đã giữ bản sao lưu bền vững trên flash!"}'
			fi
			return 1
		fi
		# Start tailscaled for auth via volatile tmpfs flag (never survives reboot!) WITHOUT enabling boot auto-start until Vault commit / pending_auth completes!
		if ! (umask 077; : > "$TS_AUTH_BOOT_FLAG") 2>/dev/null; then
			local _rd0b=0
			restore_tailscale_state && _rd0b=1
			cleanup_ts_priv
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể tạo cờ tạm xác thực Tailscale trong /var/run — đã khôi phục an toàn!"}'
			return 1
		fi
		run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
		rm -f "$TS_AUTH_BOOT_FLAG" 2>/dev/null || true
		sleep 2
	elif ! pidof tailscaled >/dev/null 2>&1; then
		# Start tailscaled via volatile tmpfs auth boot gate WITHOUT clearing TS_DIS_FLAG or enabling boot autostart until auth succeeds!
		if ! (umask 077; : > "$TS_AUTH_BOOT_FLAG") 2>/dev/null; then
			complete_ts_tx_cleanup || true
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể tạo cờ tạm xác thực Tailscale trong /var/run!"}'
			return 1
		fi
		run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
		rm -f "$TS_AUTH_BOOT_FLAG" 2>/dev/null || true
		sleep 2
	fi

	configure_vm_routing

	set -- up "--hostname=$hn" "--advertise-routes=$subnet" --advertise-exit-node --accept-dns=false
	[ -n "$key" ] && [ -n "$auth_file" ] && [ -f "$auth_file" ] && set -- "$@" "--authkey=file:${auth_file}"
	[ "$is_new" = "1" ] && set -- "$@" --reset

	local _pf_intent="" _pf_tx_id="${ts_priv_dir##*/}"
	case "$enable_funnel" in
		1|true) _pf_intent="1" ;;
		0|false) _pf_intent="0" ;;
	esac
	local up_rc=0
	if [ -n "$key" ]; then
		# Require private per-run tmpfs 0600 authkey AND hard-bounded tailscale up exit code!
		run_ts_bounded 20 "$ts_bin" "$@" >/tmp/.ts_up.log 2>&1
		up_rc=$?
		rm -f "$auth_file" 2>/dev/null
		[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
	else
		# Stage enrollment-bound pending_funnel (HANDED_OFF=0) BEFORE launching browser login so write/dir collision aborts cleanly AND interrupted runs are NEVER replayed!
		if [ -n "$_pf_intent" ]; then
			mkdir -p "$TS_PRIV_ROOT" 2>/dev/null || true
			if ! write_pending_funnel_marker "$_pf_tx_id" "$_pf_intent" "0" "$had_state" "" "" "" "" ""; then
				local _rdf=0
				restore_tailscale_state && _rdf=1
				cleanup_ts_priv
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				json_add_string "code" "pending_funnel_write_failed"
				if [ "$_rdf" = "1" ]; then
					json_add_string "message" "Không thể ghi dấu cấu hình Tailscale Funnel trước khi đăng nhập trình duyệt — đã hủy và khôi phục an toàn!"
				else
					json_add_string "message" "CẢNH BÁO: Không thể ghi dấu Tailscale Funnel và khôi phục trạng thái cũ thất bại!"
				fi
				json_dump
				return 1
			fi
		else
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		fi
		for _tp in $(pgrep -f "tailscale up" 2>/dev/null); do kill "$_tp" 2>/dev/null || true; done
		"$ts_bin" "$@" >/tmp/.ts_up.log 2>&1 </dev/null 8>&- &
	fi

	local wait_c=0 ts_ip="" auth_url="" ts_backend="" ts_st_json=""
	while [ "$wait_c" -lt 10 ]; do
		ts_st_json=""
		if [ -z "$key" ] || [ "$up_rc" -eq 0 ]; then
			ts_st_json=$(ts_status_json_bounded "$ts_bin" || true)
			ts_backend=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
			if [ "$ts_backend" = "Running" ]; then
				ts_ip=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
				[ -n "$ts_ip" ] && break
			fi
		fi
		if [ -z "$key" ]; then
			auth_url=$(grep -oE 'https://login\.tailscale\.com/[A-Za-z0-9/_-]+' /tmp/.ts_up.log 2>/dev/null | head -n 1)
			[ -z "$auth_url" ] && auth_url=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.AuthURL' 2>/dev/null || true)
			[ -n "$auth_url" ] && break
		elif [ "$up_rc" -ne 0 ]; then
			break
		fi
		sleep 1
		wait_c=$((wait_c + 1))
	done

	if [ -n "$ts_ip" ] && [ "$ts_backend" = "Running" ] && { [ -z "$key" ] || [ "$up_rc" -eq 0 ]; }; then
		rm -f "$TS_BAD_KEY_FLAG" 2>/dev/null || true
		# Commit explicit key rotation (preserving complete submitted key list when initiated from Vault) ONLY AFTER verified Tailscale auth!
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			local v_res="" v_ok="" v_code="" v_msg=""
			if [ -n "$pending_tx_json" ]; then
				v_res=$( printf '%s\n' "$pending_tx_json" | VAULT_TS_VERIFIED=1 VAULT_TEST_NO_DAEMON=1 "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call save 2>/dev/null || true )
			else
				v_res=$( (
					json_init
					json_add_int "expected_revision" "$orig_ts_rev"
					json_add_string "tailscale_auth_key" "$key"
					json_dump
				) | VAULT_TS_VERIFIED=1 VAULT_TEST_NO_DAEMON=1 "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call save 2>/dev/null || true )
			fi
			v_ok=$(printf '%s' "$v_res" | jsonfilter -e '$.success' 2>/dev/null || true)
			v_code=$(printf '%s' "$v_res" | jsonfilter -e '$.code' 2>/dev/null || true)
			if [ "$v_ok" != "true" ] && [ "$v_ok" != "1" ]; then
				v_msg=$(printf '%s' "$v_res" | jsonfilter -e '$.message' 2>/dev/null || true)
				# Trigger Vault recovery via get, then atomically inspect journal absence + authoritative key UNDER VAULT_LOCK (FD 9)!
				local g_res="" g_ok="" rec_key="" vault_state="pending" _vl=0 _vgot=0
				g_res=$("${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call get </dev/null 2>/dev/null || true)
				g_ok=$(printf '%s' "$g_res" | jsonfilter -e '$.success' 2>/dev/null || true)
				exec 9>"$VAULT_LOCK"
				while ! flock -s -n 9 2>/dev/null; do
					_vl=$((_vl + 1))
					[ "$_vl" -ge 5 ] && break
					sleep 1
				done
				if [ "$_vl" -lt 5 ]; then
					_vgot=1
					if [ ! -e "$VAULT_COMMIT_JOURNAL" ]; then
						if rec_key=$(read_tailscale_key_strict "$had_prior_vault" "$had_vault_file" "$had_ts_key_file"); then
							if { [ "$g_ok" = "true" ] || [ "$g_ok" = "1" ]; } && [ "$rec_key" = "$key" ]; then
								vault_state="committed"
							elif [ "$v_code" != "commit_pending" ] && { [ "$g_ok" = "true" ] || [ "$g_ok" = "1" ]; } && [ "$rec_key" != "$key" ]; then
								vault_state="safe_rollback"
							fi
						fi
					fi
				fi
				{ command exec 9>&-; } 2>/dev/null || true
				if [ "$vault_state" = "committed" ]; then
					: # Confirmed durable recovery + no journal + exact key under VAULT_LOCK!
				elif [ "$vault_state" = "safe_rollback" ]; then
					local rest_done=0
					if restore_tailscale_state; then
						rest_done=1
					fi
					cleanup_ts_priv
					finish_rot_fail "vault_commit_failed"
					[ "$quiet" = "1" ] && return 1
					json_init
					json_add_boolean "success" 0
					if [ "$rest_done" = "1" ]; then
						json_add_string "code" "vault_commit_failed"
						json_add_string "message" "${v_msg:-Kho Key không lưu được Key mới — đã khôi phục trạng thái Tailscale cũ an toàn!}"
					else
						json_add_string "code" "rollback_failed"
						json_add_string "message" "CẢNH BÁO: Kho Key từ chối lưu và khôi phục trạng thái Tailscale cũ THẤT BẠI — đã dừng tailscaled và giữ bản sao lưu tại ${ts_priv_dir}!"
					fi
					json_dump
					return 1
				else
					# Unresolved Vault outcome (busy, live journal, or inconclusive get): KEEP persistent rollback copy & active_tx INTACT until Vault resolves!
					rm -f "$auth_file" 2>/dev/null
					[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
					logger -t doanduy_remote "WARNING: vault_commit_pending (${v_code:-unknown}) — persistent Tailscale rollback copy preserved at ${ts_priv_dir}"
					finish_rot_fail "vault_commit_pending"
					[ "$quiet" = "1" ] && return 1
					json_init
					json_add_boolean "success" 0
					json_add_string "code" "vault_commit_pending"
					json_add_string "message" "${v_msg:-Tailscale đã xác thực Key mới nhưng Kho Key đang bận/chờ phục hồi — đã giữ nguyên bản sao lưu phục hồi trên flash cho tới khi Kho Key chốt xong!}"
					json_dump
					return 1
				fi
			fi
		fi
		# Clear durable disable flag ONLY AFTER verified Tailscale authentication & Vault commit succeeded!
		if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
			rm -f "$TS_DIS_FLAG" 2>/dev/null || true
			if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
				rm -f "$auth_file" 2>/dev/null
				[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
				logger -t doanduy_remote "WARNING: Tailscale authenticated & Vault committed, but clearing ${TS_DIS_FLAG} failed!"
				finish_rot_fail "clear_disable_flag_failed"
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				json_add_string "code" "clear_disable_flag_failed"
				json_add_string "message" "Tailscale đã kết nối nhưng không gỡ được cờ khóa /etc/config/tailscale_disabled (bộ nhớ có thể chỉ đọc)!"
				json_dump
				return 1
			fi
			sync_path_best_effort /etc/config
			sync
		fi
		# Finalize boot autostart BEFORE clearing active_tx so a crash in the finalization gap never strands Tailscale disabled!
		if ! enable_tailscale_verified; then
			rm -f "$auth_file" 2>/dev/null
			[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
			logger -t doanduy_remote "WARNING: Tailscale authenticated & Vault committed, but enabling autostart failed — retaining active_tx for boot finalization!"
			finish_rot_fail "enable_autostart_failed"
			[ "$quiet" = "1" ] && return 1
			json_init
			json_add_boolean "success" 0
			json_add_string "code" "enable_autostart_failed"
			json_add_string "message" "Tailscale đã kết nối nhưng không bật lại được dịch vụ khởi động cùng hệ thống — đã giữ dấu hoàn tất để tự khôi phục!"
			json_dump
			return 1
		fi
		if ! complete_ts_tx_cleanup; then
			logger -t doanduy_remote "WARNING: Tailscale committed & enabled, but retiring active_tx failed — retaining transaction state for boot finalization!"
			finish_rot_fail "retire_tx_failed"
			[ "$quiet" = "1" ] && return 1
			json_init
			json_add_boolean "success" 0
			json_add_string "code" "retire_tx_failed"
			json_add_string "message" "Tailscale đã kết nối nhưng không xóa được dấu giao dịch tạm — đã giữ nguyên để tự hoàn tất an toàn!"
			json_dump
			return 1
		fi
		finish_rot_terminal "succeeded" ""
		retire_pending_ts_bak || true
		rm -f /tmp/.ts_auth_url 2>/dev/null
		local funnel_note="" funnel_active=0 funnel_ok=1 funnel_code="funnel_state_mismatch" funnel_err="" _cur_dns=""
		local _cur_dns="" _cur_pid="" _cur_nk="" _cur_nid="" _cur_tn=""
		_cur_dns=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
		[ -z "$_cur_dns" ] && { ts_st_json=$(ts_status_json_bounded "$ts_bin" || true); _cur_dns=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t'); }
		_cur_pid=$(ts_read_profile_id "$ts_bin" "$ts_state_file")
		_cur_nk=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.Self.PublicKey' 2>/dev/null | tr -d ' \r\n\t')
		ts_is_valid_node_key "$_cur_nk" || _cur_nk=""
		_cur_nid=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.Self.ID' 2>/dev/null | tr -d ' \r\n\t')
		ts_is_valid_node_id "$_cur_nid" || _cur_nid=""
		_cur_tn=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.CurrentTailnet.Name' 2>/dev/null | tr -d ' \r\n\t')
		printf '%s\n' "$ts_ip" > /etc/config/tailscale_ip
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		if [ "$enable_funnel" = "1" ] || [ "$enable_funnel" = "true" ]; then
			if has_root_password; then
				local _eft_rc=0
				if ! ensure_public_proxy; then
					funnel_active=0
					funnel_ok=0
					funnel_code="public_proxy_failed"
					funnel_note=" (CẢNH BÁO: Không khởi chạy được listener giới hạn quyền 127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT} — từ chối mở Funnel trực tiếp vào LuCI!)"
				else
					enable_funnel_targeted "$ts_bin" "$_cur_dns" "$_cur_pid" "$_cur_nk" "$_cur_nid" "$_cur_tn"
					_eft_rc=$?
					if [ "$_eft_rc" -eq 0 ] && verify_funnel_endpoint_active "$ts_bin" "$_cur_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT"; then
						funnel_active=1
					elif [ "$_eft_rc" -eq 3 ]; then
						funnel_active=0
						funnel_ok=0
						funnel_code="funnel_blocked_sibling"
						funnel_note=" (CẢNH BÁO: Từ chối bật Funnel trên :443 vì đang có Serve route/TCP/Foreground khác trên cùng host:443 — tránh lộ dịch vụ nội bộ!)"
					elif [ "$_eft_rc" -eq 4 ]; then
						funnel_active=0
						funnel_ok=0
						funnel_code="profile_drift_rollback_failed"
						funnel_note=" (CẢNH BÁO: Profile Tailscale thay đổi trong lúc ghi Funnel và khôi phục preimage thất bại — đã lưu dấu sửa chữa!)"
					else
						funnel_active=0
						funnel_ok=0
						funnel_err=$(grep -v '^$' "$TS_FUNNEL_LOG" 2>/dev/null | tail -n 1 | tr '\r\n' ' ')
						funnel_note=" (CẢNH BÁO: KHÔNG bật hoặc xác minh được Tailscale Funnel HTTPS :443 -> 127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT}${funnel_err:+ — $funnel_err})"
					fi
				fi
			else
				funnel_active=0
				funnel_ok=0
				funnel_note=" (Đã bỏ qua Funnel HTTPS vì router chưa đặt mật khẩu root!)"
			fi
		elif [ "$enable_funnel" = "0" ] || [ "$enable_funnel" = "false" ]; then
			verify_funnel_disabled_positive "$ts_bin"
			_vfd_rc=$?
			if [ "$_vfd_rc" -ne 0 ]; then
				disable_funnel_targeted "$ts_bin" "$_cur_pid" "$_cur_nk" "$_cur_nid" "$_cur_tn" "$_cur_dns"
				_dft_rc=$?
				if [ "$_dft_rc" -eq 4 ]; then
					funnel_active=0
					funnel_ok=0
					funnel_code="profile_drift_rollback_failed"
					funnel_note=" (CẢNH BÁO: Profile Tailscale thay đổi trong lúc tắt Funnel và khôi phục preimage thất bại!)"
				else
					verify_funnel_disabled_positive "$ts_bin"
					_vfd_rc=$?
				fi
			fi
			if [ "$funnel_ok" = "1" ] && [ "$_vfd_rc" -eq 0 ]; then
				funnel_active=0
				stop_public_proxy_if_unused >/dev/null 2>&1 || true
			elif [ "$funnel_ok" = "1" ] && [ "$_vfd_rc" -eq 2 ]; then
				funnel_active=1
				funnel_ok=0
				funnel_code="funnel_state_mismatch"
				funnel_note=" (CẢNH BÁO: KHÔNG tắt được Tailscale Funnel công khai — endpoint vẫn đang mở!)"
			elif [ "$funnel_ok" = "1" ]; then
				funnel_active=0
				funnel_ok=0
				funnel_code="funnel_status_unknown"
				funnel_note=" (CẢNH BÁO: Không nhận được xác nhận tích cực rằng Tailscale Funnel đã tắt!)"
			fi
		else
			if [ -n "$_cur_dns" ] && verify_funnel_endpoint_active "$ts_bin" "$_cur_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT"; then
				ensure_public_proxy >/dev/null 2>&1 || true
				funnel_active=1
			fi
		fi
		[ "$quiet" = "1" ] && { [ "$funnel_ok" = "1" ] && return 0 || return 1; }
		json_init
		if [ "$funnel_ok" = "1" ]; then
			json_add_boolean "success" 1
		else
			json_add_boolean "success" 0
			json_add_string "code" "$funnel_code"
		fi
		json_add_boolean "tailscale_funnel" "$funnel_active"
		json_add_string "tailscale_ip" "$ts_ip"
		json_add_string "hostname" "$hn"
		json_add_string "subnet" "$subnet"
		if [ "$funnel_ok" = "1" ]; then
			json_add_string "message" "Đã tự động cài đặt, nối mạng Tailscale & Debian VM thành công! IP: ${ts_ip} (${hn})${funnel_note}"
		else
			json_add_string "message" "Tailscale đã nối mạng (${ts_ip}), nhưng trạng thái Funnel chưa khớp yêu cầu${funnel_note}"
		fi
		json_dump
		[ "$funnel_ok" = "1" ] && return 0 || return 1
	elif [ -n "$auth_url" ]; then
		# Always retire ANY prior pending-auth backup directory first; abort BEFORE replacing marker if prior target could not be retired!
		rm -f "$auth_file" 2>/dev/null
		[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
		local _cur_name="${ts_priv_dir##*/}"
		if ! retire_pending_ts_bak "$_cur_name"; then
			local _rd1=0
			restore_tailscale_state && _rd1=1
			cleanup_ts_priv
			[ "$quiet" = "1" ] && return 1
			json_init
			json_add_boolean "success" 0
			if [ "$_rd1" = "1" ]; then
				json_add_string "message" "Không thể dọn bản sao lưu Tailscale tạm trước đó — giữ nguyên dấu theo dõi cũ và đã khôi phục trạng thái!"
			else
				json_add_string "code" "rollback_failed"
				json_add_string "message" "CẢNH BÁO: Không thể dọn bản sao lưu cũ và khôi phục trạng thái hiện tại THẤT BẠI — đã giữ bản sao lưu bền vững!"
			fi
			json_dump
			return 1
		fi
		if [ "$had_state" = "1" ]; then
			local _mk_tmp="${TS_PENDING_MARKER}.tmp.$$"
			if ! (umask 077; printf '%s\n' "$_cur_name" > "$_mk_tmp" && chmod 600 "$_mk_tmp" && mv -f "$_mk_tmp" "$TS_PENDING_MARKER"); then
				rm -f "$_mk_tmp" "$TS_PENDING_FUNNEL" 2>/dev/null || true
				local _rd2=0
				restore_tailscale_state && _rd2=1
				cleanup_ts_priv
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				if [ "$_rd2" = "1" ]; then
					json_add_string "message" "Không thể ghi dấu theo dõi bản sao lưu Tailscale tạm — đã khôi phục trạng thái cũ an toàn!"
				else
					json_add_string "code" "rollback_failed"
					json_add_string "message" "CẢNH BÁO: Không thể ghi dấu theo dõi và khôi phục trạng thái cũ THẤT BẠI — đã giữ bản sao lưu bền vững!"
				fi
				json_dump
				return 1
			fi
			# Crash-safe handoff: durably sync pending_bak + enable autostart FIRST, THEN verify active_tx unlink BEFORE reporting pending_auth!
			sync_path_best_effort "$TS_PENDING_MARKER"
			sync_path_best_effort "$TS_PRIV_ROOT"
			sync
			if ! enable_tailscale_verified || ! rm -f "$TS_ACTIVE_MARKER" 2>/dev/null || [ -e "$TS_ACTIVE_MARKER" ]; then
				rm -f "$TS_PENDING_MARKER" "$TS_PENDING_FUNNEL" 2>/dev/null || true
				sync_path_best_effort "$TS_PRIV_ROOT"
				sync
				local _rd2b=0
				restore_tailscale_state && _rd2b=1
				cleanup_ts_priv
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				if [ "$_rd2b" = "1" ]; then
					json_add_string "message" "Không thể hoàn tất chuyển giao dấu theo dõi đăng nhập Tailscale — đã khôi phục trạng thái cũ an toàn!"
				else
					json_add_string "code" "rollback_failed"
					json_add_string "message" "CẢNH BÁO: Chuyển giao dấu theo dõi và khôi phục trạng thái cũ THẤT BẠI — đã giữ bản sao lưu bền vững!"
				fi
				json_dump
				return 1
			fi
			sync_path_best_effort "$TS_PRIV_ROOT"
			sync
			rm -f "${ts_priv_dir}/.active_tx" 2>/dev/null || true
			sync_path_best_effort "$ts_priv_dir"
			sync
		else
			if ! enable_tailscale_verified || ! complete_ts_tx_cleanup; then
				rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
				local _rd2c=0
				restore_tailscale_state && _rd2c=1
				cleanup_ts_priv
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				if [ "$_rd2c" = "1" ]; then
					json_add_string "message" "Không thể hoàn tất kích hoạt hoặc dọn dấu giao dịch trước khi chờ đăng nhập trình duyệt — đã khôi phục an toàn!"
				else
					json_add_string "code" "rollback_failed"
					json_add_string "message" "CẢNH BÁO: Không thể hoàn tất dọn dấu giao dịch và khôi phục THẤT BẠI — đã giữ dấu phục hồi trên flash!"
				fi
				json_dump
				return 1
			fi
		fi
		# P1-11: Split fresh browser enrollment cleanly! Never run Serve mutation on AuthURL path and NEVER fail enrollment just because profile_id/node_key are not yet assigned during NeedsLogin!
		if [ -n "$_pf_intent" ]; then
			local _ho_st="$ts_st_json" _ho_pid="" _ho_nk="" _ho_nid="" _ho_tn="" _ho_dns="" _ho_nonce="" _ho_estate="ENROLLMENT_PENDING"
			[ -z "$_ho_st" ] && _ho_st=$(ts_status_json_bounded "$ts_bin" || true)
			_ho_nk=$(printf '%s' "$_ho_st" | jsonfilter -e '$.Self.PublicKey' 2>/dev/null | tr -d ' \r\n\t')
			ts_is_valid_node_key "$_ho_nk" || _ho_nk=""
			_ho_nid=$(printf '%s' "$_ho_st" | jsonfilter -e '$.Self.ID' 2>/dev/null | tr -d ' \r\n\t')
			ts_is_valid_node_id "$_ho_nid" || _ho_nid=""
			_ho_tn=$(printf '%s' "$_ho_st" | jsonfilter -e '$.CurrentTailnet.Name' 2>/dev/null | tr -d ' \r\n\t')
			_ho_dns=$(printf '%s' "$_ho_st" | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
			_ho_pid=$(ts_read_profile_id "$ts_bin" "$ts_state_file")
			_ho_nonce=$(ts_new_enroll_nonce)
			if [ -n "$_ho_pid" ] || { [ -n "$_ho_nk" ] && [ -n "$_ho_nid" ]; }; then
				_ho_estate="PINNED"
			fi
			if ! write_pending_funnel_marker "$_cur_name" "$_pf_intent" "1" "$had_state" "$_ho_pid" "$_ho_nk" "$_ho_nid" "$_ho_tn" "$_ho_dns" "$_ho_nonce" "$_ho_estate"; then
				rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
				local _rd2d=0
				restore_tailscale_state && _rd2d=1
				cleanup_ts_priv
				finish_rot_fail "pending_funnel_handoff_failed"
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				json_add_string "code" "pending_funnel_handoff_failed"
				if [ "$_rd2d" = "1" ]; then
					json_add_string "message" "Không thể chốt đồng bộ dấu chuyển giao Tailscale Funnel sau khi tạo link đăng nhập — đã khôi phục an toàn!"
				else
					json_add_string "message" "CẢNH BÁO: Không thể chốt dấu chuyển giao Tailscale Funnel và khôi phục trạng thái cũ THẤT BẠI!"
				fi
				json_dump
				return 1
			fi
		else
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		fi
		printf '%s\n' "$auth_url" > /tmp/.ts_auth_url
		[ "$quiet" = "1" ] && return 0
		json_init
		json_add_boolean "success" 1
		json_add_string "code" "ENROLLMENT_PENDING"
		json_add_boolean "pending_auth" 1
		json_add_string "auth_url" "$auth_url"
		json_add_string "message" "Mở link xác thực trên trình duyệt để thêm Router vào Tailscale: ${auth_url}"
		json_dump
	else
		retire_pending_funnel_for_tx "$_pf_tx_id" || true
		local _rd3=0
		restore_tailscale_state && _rd3=1
		cleanup_ts_priv
		finish_rot_fail "auth_failed"
		local _ts_bad_log=""
		_ts_bad_log=$(grep -iE 'invalid key|not valid|unable to validate|expired|revoked' /tmp/.ts_up.log 2>/dev/null | tail -n 1 || true)
		[ -z "$_ts_bad_log" ] && _ts_bad_log=$(logread 2>/dev/null | tail -n 25 | grep -iE 'tailscaled.*(invalid key|not valid|unable to validate)' | tail -n 1 || true)
		if [ -n "$key" ] && [ -n "$_ts_bad_log" ]; then
			local _bsha=""
			_bsha=$(printf '%s' "$key" | sha256sum 2>/dev/null | awk '{print $1}')
			[ -n "$_bsha" ] && printf '%s\n' "$_bsha" > "$TS_BAD_KEY_FLAG" 2>/dev/null || true
			logger -t doanduy_remote "Tailscale auth key bị từ chối (hết hạn/không hợp lệ) — tạm dừng tự đăng nhập để tránh spam log cho tới khi cập nhật key mới."
			local _chk_be=""
			_chk_be=$(ts_status_json_bounded "$ts_bin" 2>/dev/null | jsonfilter -e '$.BackendState' 2>/dev/null || true)
			[ "$_chk_be" != "Running" ] && stop_tailscaled_verified >/dev/null 2>&1 || true
		fi
		[ "$quiet" = "1" ] && return 1
		local ts_err
		ts_err=$(grep -v '^$' /tmp/.ts_up.log 2>/dev/null | tail -n 2 | tr '\n' ' ')
		json_init
		json_add_boolean "success" 0
		if [ "$_rd3" != "1" ]; then
			json_add_string "code" "rollback_failed"
			json_add_string "message" "Xác thực Tailscale thất bại (rc=${up_rc}, state=${ts_backend:-unknown}) và khôi phục trạng thái cũ THẤT BẠI — đã giữ bản sao lưu bền vững!"
		else
			json_add_string "message" "Xác thực Tailscale thất bại (rc=${up_rc}, state=${ts_backend:-unknown})${ts_err:+ — $ts_err}."
		fi
		json_dump
	fi
}

cmd_down() {
	local _flag_ok=0 _guard_ok=1 _stop_ok=0
	rm -f "$TS_AUTH_BOOT_FLAG" "$TS_PENDING_FUNNEL" /tmp/.ts_auth_url /tmp/.ts_installing 2>/dev/null || true
	mkdir -p "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
	(
		exec 7>"$TS_ROT_Q_LOCK"
		_flock_x_wait 7 3 || true
		_reap_dead_rot_claims_unlocked
		for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
			[ -e "$_rf" ] || continue
			_rbn="${_rf##*/}"
			_rrid="${_rbn%.json}"
			rm -f "$_rf" 2>/dev/null || true
			_write_ts_rot_status_unlocked "failed" "$_rrid" "tailscale_disabled"
		done
		if [ -f "$TS_ROT_REQ_FILE" ]; then
			_d_rq=$(awk -F= '$1=="REQ_ID"{print $2; exit}' "$TS_ROT_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')
			rm -f "$TS_ROT_REQ_FILE" 2>/dev/null || true
			[ -n "$_d_rq" ] && _write_ts_rot_status_unlocked "failed" "$_d_rq" "tailscale_disabled"
		fi
	) 2>/dev/null || true
	if (umask 022; printf '1\n' > "$TS_DIS_FLAG") 2>/dev/null && [ -f "$TS_DIS_FLAG" ]; then
		sync_path_best_effort "$TS_DIS_FLAG"
		sync_path_best_effort /etc/config
		sync
		_flag_ok=1
	fi
	if [ -f /etc/init.d/tailscale ]; then
		ensure_tailscale_init_guard || _guard_ok=0
	fi
	retire_pending_ts_bak || true
	for _tp in $(pgrep -f "tailscale up" 2>/dev/null); do kill "$_tp" 2>/dev/null || true; done
	local ts_bin
	ts_bin=$(find_ts_bin)
	if [ -n "$ts_bin" ]; then
		# N10: Never run `tailscale serve reset` on ordinary Down (preserves operator's private Serve web/TCP mappings!); verified daemon shutdown ends exposure cleanly.
		run_ts_bounded 5 "$ts_bin" down >/dev/null 2>&1 || true
	fi
	if stop_tailscaled_verified; then
		_stop_ok=1
	fi
	stop_public_proxy_if_unused >/dev/null 2>&1 || true
	if [ "$_flag_ok" = "1" ] && [ "$_guard_ok" = "1" ] && [ "$_stop_ok" = "1" ]; then
		json_init
		json_add_boolean "success" 1
		json_add_string "message" "Đã tắt Tailscale và khóa khởi động lại an toàn."
		json_dump
		return 0
	fi
	json_init
	json_add_boolean "success" 0
	json_add_string "code" "down_incomplete"
	json_add_string "message" "Không thể tắt hoàn toàn hoặc khóa tự khởi động Tailscale (flag=${_flag_ok}, guard=${_guard_ok}, stop=${_stop_ok})!"
	json_dump
	return 1
}

cmd_ensure() {
	process_pending_vault_rotation && exit 0
	[ -f "$TS_DIS_FLAG" ] && exit 0
	recover_interrupted_ts_tx || exit 0
	local key ts_bin cur_ip="" key_sha="" bad_sha=""
	key=$(read_tailscale_key)
	if [ -z "$key" ]; then
		ts_bin=$(find_ts_bin)
		if [ -n "$ts_bin" ] && pidof tailscaled >/dev/null 2>&1; then
			local _st0 _be0
			_st0=$(ts_status_json_bounded "$ts_bin" 2>/dev/null || true)
			_be0=$(printf '%s' "$_st0" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
			if [ "$_be0" != "Running" ] && logread 2>/dev/null | tail -n 30 | grep -qiE 'tailscaled.*(invalid key|not valid|unable to validate)'; then
				logger -t doanduy_remote "Phát hiện tailscaled lặp lỗi invalid key (chưa có Auth Key mới) — đã dừng dịch vụ để chống tràn syslog."
				stop_tailscaled_verified >/dev/null 2>&1 || true
			fi
		fi
		exit 0
	fi
	key_sha=$(printf '%s' "$key" | sha256sum 2>/dev/null | awk '{print $1}')
	bad_sha=$(cat "$TS_BAD_KEY_FLAG" 2>/dev/null | tr -d ' \r\n')

	ts_bin=$(find_ts_bin)
	local prev_key=""
	prev_key=$(head -n1 "$TS_KEY_FILE" 2>/dev/null | tr -d ' "\r\n\t')
	if [ -n "$ts_bin" ] && pidof tailscaled >/dev/null 2>&1 && [ "$key" = "$prev_key" ]; then
		local cur_st="" cur_be="" st_rc=0
		cur_st=$(ts_status_json_bounded "$ts_bin")
		st_rc=$?
		# If tailscaled timed out (GNU 124 / BusyBox SIGTERM 143 / SIGKILL 137), release lock immediately instead of falling through to cmd_up!
		case "$st_rc" in 124|137|143) exit 0 ;; esac
		cur_ip=$(printf '%s' "$cur_st" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
		cur_be=$(printf '%s' "$cur_st" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
		if [ -n "$cur_ip" ]; then
			if [ "$cur_be" = "Running" ]; then
				rm -f "$TS_BAD_KEY_FLAG" 2>/dev/null || true
				if [ -f "$TS_PENDING_FUNNEL" ]; then
					apply_pending_funnel_if_needed "$ts_bin" "$cur_st" || true
				fi
				[ ! -e "$TS_PENDING_FUNNEL" ] && { retire_pending_ts_bak || true; }
				rm -f /tmp/.ts_auth_url 2>/dev/null
			fi
			if has_root_password && [ "${DOANDUY_PUBLIC_PROXY_PORT:-8088}" != "80" ]; then
				local _ens_dns=""
				_ens_dns=$(printf '%s' "$cur_st" | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
				if _ts_funnel_bypasses_proxy "$ts_bin" "$DOANDUY_PUBLIC_PROXY_PORT"; then
					if [ -n "$_ens_dns" ] && verify_funnel_endpoint_active "$ts_bin" "$_ens_dns" 443 80; then
						{ ensure_public_proxy >/dev/null 2>&1 && enable_funnel_targeted "$ts_bin" "$_ens_dns" >/dev/null 2>&1 && verify_funnel_endpoint_active "$ts_bin" "$_ens_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT" && ! _ts_funnel_bypasses_proxy "$ts_bin" "$DOANDUY_PUBLIC_PROXY_PORT"; } || disable_funnel_targeted "$ts_bin" >/dev/null 2>&1 || true
					else
						disable_funnel_targeted "$ts_bin" >/dev/null 2>&1 || true
					fi
				elif [ -n "$_ens_dns" ] && verify_funnel_endpoint_active "$ts_bin" "$_ens_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT"; then
					ensure_public_proxy >/dev/null 2>&1 || disable_funnel_targeted "$ts_bin" >/dev/null 2>&1 || true
				fi
			fi
			if ! has_root_password; then
				verify_funnel_disabled_positive "$ts_bin" || disable_funnel_targeted "$ts_bin" >/dev/null 2>&1 || true
			fi
			configure_vm_routing
			exit 0
		fi
		# Stop runaway invalid-key syslog spam if daemon is stuck retrying a rejected key!
		if logread 2>/dev/null | tail -n 30 | grep -qiE 'tailscaled.*(invalid key|not valid|unable to validate)'; then
			[ -n "$key_sha" ] && printf '%s\n' "$key_sha" > "$TS_BAD_KEY_FLAG" 2>/dev/null || true
			logger -t doanduy_remote "Phát hiện tailscaled lặp lỗi invalid key — đã dừng dịch vụ để chống tràn syslog cho tới khi anh cập nhật Auth Key mới."
			stop_tailscaled_verified >/dev/null 2>&1 || true
			exit 0
		fi
	fi
	if [ -n "$key_sha" ] && [ -n "$bad_sha" ] && [ "$key_sha" = "$bad_sha" ]; then
		pidof tailscaled >/dev/null 2>&1 && stop_tailscaled_verified >/dev/null 2>&1 || true
		exit 0
	fi

	# Wait up to 30s for WAN readiness on cold boot before pulling/connecting
	local i=0 ready=0
	while [ "$i" -lt 10 ]; do
		if ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 2 223.5.5.5 >/dev/null 2>&1; then
			ready=1
			break
		fi
		sleep 3
		i=$((i + 1))
	done
	[ "$ready" = "1" ] || [ -x /usr/sbin/tailscaled ] || exit 0
	# Re-read latest Vault key AFTER WAN wait and stay strictly read-only with respect to Vault
	key=$(read_tailscale_key)
	[ -n "$key" ] || exit 0
	cmd_up "$key" "keep" "1" "1"
}

ts_is_valid_node_key() {
	local k="$1" body=""
	[ -n "$k" ] || return 1
	case "$k" in
		nodekey:*)
			body="${k#nodekey:}"
			[ -n "$body" ] || return 1
			printf '%s' "$body" | grep -qE '^0+$' && return 1
			return 0
			;;
		*)
			printf '%s' "$k" | grep -qE '^0+$' && return 1
			return 0
			;;
	esac
}

ts_is_valid_node_id() {
	local id="$1"
	[ -n "$id" ] || return 1
	printf '%s' "$id" | grep -qE '^0+$' && return 1
	return 0
}

ts_new_enroll_nonce() {
	local rnd=""
	if [ -r /dev/urandom ] && command -v hexdump >/dev/null 2>&1; then
		rnd=$(hexdump -n 8 -e '8/1 "%02x"' /dev/urandom 2>/dev/null || true)
	fi
	[ -n "$rnd" ] || rnd="$(date +%s 2>/dev/null || echo 0)_$$"
	printf 'en_%s' "$rnd"
}

ts_read_profile_id() {
	local ts_bin="$1" st_file="${2:-}" pid="" sock="" _pjson=""
	# 1. Prefer live LocalAPI /localapi/v0/profiles/current (authoritative active profile ID even before netmap!)
	sock=$(find_ts_localapi_sock 2>/dev/null || true)
	if [ -n "$sock" ] && command -v curl >/dev/null 2>&1; then
		_pjson=$(run_ts_bounded 2 curl --unix-socket "$sock" -sS "http://local-tailscaled.sock/localapi/v0/profiles/current" 2>/dev/null || true)
		if [ -n "$_pjson" ]; then
			if command -v jsonfilter >/dev/null 2>&1; then
				pid=$(printf '%s' "$_pjson" | jsonfilter -e '$.ID' 2>/dev/null | tr -d ' \r\n\t')
			elif command -v ucode >/dev/null 2>&1; then
				pid=$(ucode -e 'try { let d = json(ARGV[0]); if (type(d) == "object" && type(d.ID) == "string") print(d.ID); } catch(e) {}' "$_pjson" 2>/dev/null | tr -d ' \r\n\t')
			fi
		fi
	fi
	# 2. Fallback to tailscaled.state _current-profile
	if [ -z "$pid" ]; then
		[ -n "$st_file" ] || st_file=$(uci -q get tailscale.settings.state_file 2>/dev/null | tr -d '\r\n')
		[ -n "$st_file" ] || st_file="/etc/tailscale/tailscaled.state"
		if [ -f "$st_file" ] && [ ! -L "$st_file" ]; then
			if command -v jsonfilter >/dev/null 2>&1; then
				pid=$(jsonfilter -i "$st_file" -e '$["_current-profile"]' 2>/dev/null | tr -d ' \r\n\t')
			elif command -v ucode >/dev/null 2>&1; then
				pid=$(ucode -e 'import { readfile } from "fs"; try { let d = json(readfile(ARGV[0])); if (type(d) == "object" && type(d["_current-profile"]) == "string") print(d["_current-profile"]); } catch(e) {}' "$st_file" 2>/dev/null | tr -d ' \r\n\t')
			fi
		fi
	fi
	# 3. Fallback to `tailscale switch --list`
	if [ -z "$pid" ] && [ -n "$ts_bin" ]; then
		pid=$(run_ts_bounded 2 "$ts_bin" switch --list 2>/dev/null | awk '$0 ~ /\*$/ {print $1; exit}' | tr -d ' \r\n\t')
	fi
	printf '%s' "$pid"
}

# Verify active Tailscale profile/node matches pinned identity right at the mutation boundary (P1-11).
# Return: 0 = verified match, 2 = active profile/node CHANGED (retire!), 1 = unreadable/incomplete (fail closed & retry!)
ts_verify_pinned_identity() {
	local ts_bin="$1" exp_pid="$2" exp_nk="$3" exp_nid="$4" exp_tn="$5" exp_dns="$6" st_json="${7:-}"
	local live_pid="" live_nk="" live_nid="" live_tn="" live_dns=""
	[ -z "$st_json" ] && st_json=$(ts_status_json_bounded "$ts_bin" || true)
	live_pid=$(ts_read_profile_id "$ts_bin" "")
	live_nk=$(printf '%s' "$st_json" | jsonfilter -e '$.Self.PublicKey' 2>/dev/null | tr -d ' \r\n\t')
	ts_is_valid_node_key "$live_nk" || live_nk=""
	live_nid=$(printf '%s' "$st_json" | jsonfilter -e '$.Self.ID' 2>/dev/null | tr -d ' \r\n\t')
	ts_is_valid_node_id "$live_nid" || live_nid=""
	live_tn=$(printf '%s' "$st_json" | jsonfilter -e '$.CurrentTailnet.Name' 2>/dev/null | tr -d ' \r\n\t')
	live_dns=$(printf '%s' "$st_json" | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
	if { [ -n "$exp_pid" ] && [ -n "$live_pid" ] && [ "$exp_pid" != "$live_pid" ]; } || \
	   { [ -n "$exp_nk" ]  && [ -n "$live_nk" ]  && [ "$exp_nk"  != "$live_nk" ]; } || \
	   { [ -n "$exp_nid" ] && [ -n "$live_nid" ] && [ "$exp_nid" != "$live_nid" ]; } || \
	   { [ -n "$exp_tn" ]  && [ -n "$live_tn" ]  && [ "$exp_tn"  != "$live_tn" ]; } || \
	   { [ -n "$exp_dns" ] && [ -n "$live_dns" ] && [ "$exp_dns" != "$live_dns" ]; }; then
		return 2
	fi
	if { [ -n "$exp_pid" ] && [ -z "$live_pid" ]; } || \
	   { [ -n "$exp_nk" ]  && [ -z "$live_nk" ]; } || \
	   { [ -n "$exp_nid" ] && [ -z "$live_nid" ]; } || \
	   { [ -n "$exp_tn" ]  && [ -z "$live_tn" ]; } || \
	   { [ -n "$exp_dns" ] && [ -z "$live_dns" ]; }; then
		return 1
	fi
	if [ -z "$live_pid" ] && { [ -z "$live_nk" ] || [ -z "$live_nid" ]; }; then
		return 1
	fi
	return 0
}

# Enrollment-bound Funnel intent marker helpers (TX_ID + INTENT + HANDED_OFF + HAS_BAK + ENROLL_NONCE + ENROLL_STATE + BOOT_ID/DEADLINE_MONO + active profile/node identity)
# N14 + Grok A6: Requires checked fsync on BOTH marker file AND parent directory BEFORE returning 0; uses /proc/uptime + boot_id deadlines!
write_pending_funnel_marker() {
	local tx_id="$1" intent="$2" handed_off="$3" has_bak="${4:-0}" prof_id="${5:-}" node_key="${6:-}" node_id="${7:-}" tailnet="${8:-}" dns_name="${9:-}" enroll_nonce="${10:-}" enroll_state="${11:-ENROLLMENT_PENDING}" deadline_mono="${12:-}" boot_id="${13:-}"
	local _tmp="${TS_PENDING_FUNNEL}.tmp.$$" _body="" _chk="" _now_m=""
	[ ! -d "$TS_PENDING_FUNNEL" ] && [ ! -L "$TS_PENDING_FUNNEL" ] || return 1
	ts_is_valid_node_key "$node_key" || node_key=""
	ts_is_valid_node_id "$node_id" || node_id=""
	[ -n "$boot_id" ] || boot_id=$(ts_boot_id)
	if [ -z "$deadline_mono" ]; then
		_now_m=$(ts_mono_uptime)
		deadline_mono=$(( _now_m + ${TS_PENDING_FUNNEL_TTL:-1800} ))
	fi
	_body=$(printf 'TX_ID=%s\nINTENT=%s\nHANDED_OFF=%s\nHAS_BAK=%s\nENROLL_NONCE=%s\nENROLL_STATE=%s\nBOOT_ID=%s\nDEADLINE_MONO=%s\nPROFILE_ID=%s\nNODE_KEY=%s\nNODE_ID=%s\nTAILNET=%s\nDNS_NAME=%s' \
		"$tx_id" "$intent" "$handed_off" "$has_bak" "$enroll_nonce" "$enroll_state" "$boot_id" "$deadline_mono" "$prof_id" "$node_key" "$node_id" "$tailnet" "$dns_name")
	if (umask 077; printf '%s\n' "$_body" > "$_tmp" && chmod 600 "$_tmp") 2>/dev/null && \
	   ts_fsync_strict "$_tmp" && \
	   mv -f "$_tmp" "$TS_PENDING_FUNNEL" 2>/dev/null && \
	   [ -f "$TS_PENDING_FUNNEL" ] && [ ! -L "$TS_PENDING_FUNNEL" ]; then
		if _chk=$(cat "$TS_PENDING_FUNNEL" 2>/dev/null) && [ "$_chk" = "$_body" ] && \
		   ts_fsync_strict "$TS_PENDING_FUNNEL" && \
		   ts_fsync_strict "$TS_PRIV_ROOT"; then
			return 0
		fi
	fi
	rm -f "$_tmp" 2>/dev/null || true
	[ -d "$TS_PENDING_FUNNEL" ] && rm -f "${TS_PENDING_FUNNEL}/${TS_PENDING_FUNNEL##*/}.tmp.$$" 2>/dev/null || true
	return 1
}

retire_pending_funnel_for_tx() {
	local tx_id="$1" _raw="" _m_tx="" _m_ho=""
	[ -f "$TS_PENDING_FUNNEL" ] && [ ! -L "$TS_PENDING_FUNNEL" ] || return 0
	if ! _raw=$(cat "$TS_PENDING_FUNNEL" 2>/dev/null); then
		return 1
	fi
	_m_tx=$(printf '%s\n' "$_raw" | awk -F= '$1=="TX_ID"{print $2; exit}' | tr -d ' \r\n')
	_m_ho=$(printf '%s\n' "$_raw" | awk -F= '$1=="HANDED_OFF"{print $2; exit}' | tr -d ' \r\n')
	if [ -n "$tx_id" ] && [ "$_m_tx" = "$tx_id" ]; then
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || return 1
		sync_path_best_effort "$TS_PRIV_ROOT"
	elif [ "$_m_ho" = "0" ]; then
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || return 1
		sync_path_best_effort "$TS_PRIV_ROOT"
	fi
	return 0
}

find_ts_localapi_sock() {
	if [ -n "$TS_LOCALAPI_SOCK" ]; then
		[ -S "$TS_LOCALAPI_SOCK" ] && { printf '%s' "$TS_LOCALAPI_SOCK"; return 0; }
		return 1
	fi
	for _s in /var/run/tailscale/tailscaled.sock /run/tailscale/tailscaled.sock; do
		[ -S "$_s" ] && { printf '%s' "$_s"; return 0; }
	done
	return 1
}

# Strip ONLY AllowFunnel entries from a validated ipn.ServeConfig JSON while preserving ALL TCP, Web, Services, ProxyProtocol, AcceptAppCaps, and array/object types verbatim (P1-01)!
strip_allow_funnel_json() {
	local _raw="$1"
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let d = null;
			try { d = json(ARGV[0]); } catch(e) { exit(1); }
			if (d == null) exit(0);
			if (type(d) != "object") exit(1);
			function strip_af(obj) {
				if (type(obj) != "object") return;
				delete obj.AllowFunnel;
				if (type(obj.Services) == "object") {
					for (let k in keys(obj.Services)) strip_af(obj.Services[k]);
				}
				if (type(obj.Foreground) == "object") {
					for (let k in keys(obj.Foreground)) strip_af(obj.Foreground[k]);
				}
			}
			strip_af(d);
			print(sprintf("%J", d));
		' "$_raw" 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1; then
		lua - "$_raw" 8>&- 9>&- 2>/dev/null << 'TS_STRIP_AF_LUA_EOF'
local raw = arg[1] or ""
local pos, len = 1, #raw
local OBJ_MT, ARR_MT, NULL = {}, {}, {}
local function ws() pos = raw:match("^[ \t\r\n]*()", pos) end
local function fail() os.exit(1) end
local function parse_str()
	if raw:sub(pos, pos) ~= '"' then fail() end
	pos = pos + 1
	local out = {}
	while pos <= len do
		local c = raw:sub(pos, pos)
		if c == '"' then pos = pos + 1; return table.concat(out) end
		if c == "\\" then
			pos = pos + 1
			local e = raw:sub(pos, pos)
			if e == '"' or e == "\\" or e == "/" then out[#out+1] = e; pos = pos + 1
			elseif e == "b" then out[#out+1] = "\b"; pos = pos + 1
			elseif e == "f" then out[#out+1] = "\f"; pos = pos + 1
			elseif e == "n" then out[#out+1] = "\n"; pos = pos + 1
			elseif e == "r" then out[#out+1] = "\r"; pos = pos + 1
			elseif e == "t" then out[#out+1] = "\t"; pos = pos + 1
			elseif e == "u" then
				local hex = raw:sub(pos + 1, pos + 4)
				if not hex:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then fail() end
				local cp = tonumber(hex, 16)
				pos = pos + 5
				if cp >= 0xD800 and cp <= 0xDBFF and raw:sub(pos, pos + 1) == "\\u" then
					local h2 = raw:sub(pos + 2, pos + 5)
					if not h2:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then fail() end
					local lo = tonumber(h2, 16)
					if lo >= 0xDC00 and lo <= 0xDFFF then
						cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
						pos = pos + 6
					end
				end
				if cp < 0x80 then out[#out+1] = string.char(cp)
				elseif cp < 0x800 then out[#out+1] = string.char(0xC0 + math.floor(cp/64), 0x80 + (cp%64))
				elseif cp < 0x10000 then out[#out+1] = string.char(0xE0 + math.floor(cp/4096), 0x80 + (math.floor(cp/64)%64), 0x80 + (cp%64))
				else out[#out+1] = string.char(0xF0 + math.floor(cp/262144), 0x80 + (math.floor(cp/4096)%64), 0x80 + (math.floor(cp/64)%64), 0x80 + (cp%64)) end
			else fail() end
		elseif string.byte(c) < 32 then fail()
		else out[#out+1] = c; pos = pos + 1 end
	end
	fail()
end
local parse_val
parse_val = function()
	ws()
	if pos > len then fail() end
	local c = raw:sub(pos, pos)
	if c == "{" then
		pos = pos + 1; ws()
		local o = setmetatable({}, OBJ_MT)
		if raw:sub(pos, pos) == "}" then pos = pos + 1; return o end
		while true do
			ws(); local k = parse_str(); ws()
			if raw:sub(pos, pos) ~= ":" then fail() end
			pos = pos + 1
			o[k] = parse_val()
			ws(); local s = raw:sub(pos, pos)
			if s == "," then pos = pos + 1
			elseif s == "}" then pos = pos + 1; return o
			else fail() end
		end
	elseif c == "[" then
		pos = pos + 1; ws()
		local a = setmetatable({}, ARR_MT)
		if raw:sub(pos, pos) == "]" then pos = pos + 1; return a end
		local i = 1
		while true do
			a[i] = parse_val(); i = i + 1
			ws(); local s = raw:sub(pos, pos)
			if s == "," then pos = pos + 1
			elseif s == "]" then pos = pos + 1; return a
			else fail() end
		end
	elseif c == '"' then return parse_str()
	elseif raw:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
	elseif raw:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
	elseif raw:sub(pos, pos + 3) == "null" then pos = pos + 4; return NULL
	else
		local nstr = raw:match("^%-?[0-9]+%.?[0-9]*[eE]?[%+%-]?[0-9]*", pos)
		if not nstr or not nstr:match("^%-?0$") and not nstr:match("^%-?[1-9][0-9]*$") and not nstr:match("^%-?0%.[0-9]+$") and not nstr:match("^%-?[1-9][0-9]*%.[0-9]+$") and not nstr:match("^%-?0[eE][%+%-]?[0-9]+$") and not nstr:match("^%-?[1-9][0-9]*[eE][%+%-]?[0-9]+$") and not nstr:match("^%-?0%.[0-9]+[eE][%+%-]?[0-9]+$") and not nstr:match("^%-?[1-9][0-9]*%.[0-9]+[eE][%+%-]?[0-9]+$") then fail() end
		pos = pos + #nstr
		local nv = tonumber(nstr)
		if not nv or nv ~= nv or nv == math.huge or nv == -math.huge then fail() end
		return nv
	end
end
local function enc_str(s)
	return '"' .. s:gsub('[%z\1-\31"\\]', function(ch)
		if ch == '"' then return '\\"'
		elseif ch == "\\" then return "\\\\"
		elseif ch == "\b" then return "\\b"
		elseif ch == "\f" then return "\\f"
		elseif ch == "\n" then return "\\n"
		elseif ch == "\r" then return "\\r"
		elseif ch == "\t" then return "\\t"
		else return string.format("\\u%04x", string.byte(ch)) end
	end) .. '"'
end
local enc_val
enc_val = function(v)
	if v == NULL then return "null"
	elseif type(v) == "boolean" then return v and "true" or "false"
	elseif type(v) == "number" then
		if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%.0f", v) end
		return tostring(v)
	elseif type(v) == "string" then return enc_str(v)
	elseif type(v) == "table" then
		if getmetatable(v) == ARR_MT then
			local p = {}
			for i = 1, #v do p[i] = enc_val(v[i]) end
			return "[" .. table.concat(p, ",") .. "]"
		else
			local p = {}
			for k, val in pairs(v) do p[#p+1] = enc_str(tostring(k)) .. ":" .. enc_val(val) end
			return "{" .. table.concat(p, ",") .. "}"
		end
	end
	fail()
end
local d = parse_val()
ws()
if pos <= len or type(d) ~= "table" or getmetatable(d) ~= OBJ_MT then fail() end
local function strip_af(obj)
	if type(obj) ~= "table" or getmetatable(obj) ~= OBJ_MT then return end
	obj.AllowFunnel = nil
	if type(obj.Services) == "table" and getmetatable(obj.Services) == OBJ_MT then
		for _, v in pairs(obj.Services) do strip_af(v) end
	end
	if type(obj.Foreground) == "table" and getmetatable(obj.Foreground) == OBJ_MT then
		for _, v in pairs(obj.Foreground) do strip_af(v) end
	end
end
strip_af(d)
io.write(enc_val(d))
TS_STRIP_AF_LUA_EOF
		return $?
	fi
	return 1
}

# Build updated ServeConfig JSON adding/enabling LuCI HTTPS :443 "/" -> http://127.0.0.1:<bport> + AllowFunnel[host:443]=true while preserving unrelated Serve entries on OTHER host:ports!
# R8-01: REFUSE (exit 3 -> funnel_blocked_sibling) if ANY non-root sibling Web mount OR TCP/Foreground handler exists on <host>:443!
add_luci_funnel_json() {
	local _raw="$1" _dns="$2" _port="${3:-443}" _bport="${4:-$DOANDUY_PUBLIC_PROXY_PORT}"
	[ -n "$_dns" ] && [ -n "$_raw" ] || return 1
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let raw = ARGV[0], host = ARGV[1], port = ARGV[2] || "443", bport = ARGV[3] || "8088";
			if ((+bport) == 80 || (+port) == 80) exit(3);
			let d = null;
			try { d = json(raw); } catch(e) { exit(1); }
			if (d == null) d = {};
			if (type(d) != "object") exit(1);
			let hp = lc(host + ":" + port);
			let hp_orig = host + ":" + port;
			if (!exists(d, "TCP")) d.TCP = {};
			if (type(d.TCP) != "object") exit(1);
			if (exists(d.TCP, "80") && type(d.TCP["80"]) == "object" && length(keys(d.TCP["80"])) > 0) exit(3);
			if (exists(d.TCP, port)) {
				if (type(d.TCP[port]) != "object") exit(1);
				let tp = d.TCP[port];
				if (tp.HTTP === true || (type(tp.TCPForward) == "string" && tp.TCPForward != "") || (type(tp.TerminateTLS) == "string" && tp.TerminateTLS != "")) exit(3);
				for (let tk in keys(tp)) {
					if (tk != "HTTPS") exit(3);
				}
			} else {
				d.TCP[port] = {};
			}
			d.TCP[port].HTTPS = true;
			if (!exists(d, "Web")) d.Web = {};
			if (type(d.Web) != "object") exit(1);
			if (exists(d, "Foreground")) {
				if (type(d.Foreground) != "object") exit(1);
				for (let fk in keys(d.Foreground)) {
					let fg = d.Foreground[fk];
					if (type(fg) != "object") continue;
					if (type(fg.TCP) == "object" && exists(fg.TCP, port) && type(fg.TCP[port]) == "object" && length(keys(fg.TCP[port])) > 0) exit(3);
					if (type(fg.Web) == "object") {
						for (let fwk in keys(fg.Web)) {
							if (lc(fwk) == hp && type(fg.Web[fwk]) == "object" && type(fg.Web[fwk].Handlers) == "object" && length(keys(fg.Web[fwk].Handlers)) > 0) exit(3);
						}
					}
					if (type(fg.AllowFunnel) == "object") {
						for (let fak in keys(fg.AllowFunnel)) {
							if (lc(fak) == hp && fg.AllowFunnel[fak] === true) exit(3);
						}
					}
				}
			}
			let matched_wk = null;
			for (let wk in keys(d.Web)) {
				let lwk = lc(wk);
				if (lwk == lc(host + ":80") || lwk == ":80") exit(3);
				if (lwk == hp) {
					if (matched_wk != null) exit(3);
					matched_wk = wk;
				}
			}
			let use_hp = matched_wk || hp_orig;
			if (!exists(d.Web, use_hp)) d.Web[use_hp] = { Handlers: {} };
			if (type(d.Web[use_hp]) != "object") exit(1);
			if (!exists(d.Web[use_hp], "Handlers")) d.Web[use_hp].Handlers = {};
			if (type(d.Web[use_hp].Handlers) != "object") exit(1);
			for (let mk in keys(d.Web[use_hp].Handlers)) {
				if (mk != "/") exit(3);
			}
			let curh = d.Web[use_hp].Handlers["/"];
			if (type(curh) == "object") {
				if ((type(curh.Path) == "string" && curh.Path != "") || (type(curh.Text) == "string" && curh.Text != "")) exit(3);
				if (type(curh.Proxy) == "string" && curh.Proxy != "") {
					let pm = match(curh.Proxy, /^http:\/\/(127\.0\.0\.1|localhost|\[::1\])(?::([1-9][0-9]*))?\/?$/);
					let ep = pm ? (pm[2] || "80") : "";
					if (!pm || ((+ep) != 80 && (+ep) != (+bport))) exit(3);
				}
			}
			d.Web[use_hp].Handlers["/"] = { Proxy: "http://127.0.0.1:" + bport };
			if (!exists(d, "AllowFunnel")) d.AllowFunnel = {};
			if (type(d.AllowFunnel) != "object") exit(1);
			for (let afk in keys(d.AllowFunnel)) {
				if ((lc(afk) == lc(host + ":80") || lc(afk) == ":80") && d.AllowFunnel[afk] === true) exit(3);
			}
			d.AllowFunnel[use_hp] = true;
			print(sprintf("%J", d));
		' "$_raw" "$_dns" "$_port" "$_bport" 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1; then
		lua - "$_raw" "$_dns" "$_port" "$_bport" 8>&- 9>&- 2>/dev/null << 'TS_ADD_FUNNEL_LUA_EOF'
local raw, host, port, bport = arg[1] or "", arg[2] or "", arg[3] or "443", arg[4] or "8088"
local ok_c, cjson = pcall(require, "cjson")
if not ok_c or host == "" then os.exit(1) end
if tonumber(bport) == 80 or tonumber(port) == 80 then os.exit(3) end
if raw:match("^%s*null%s*$") then raw = "{}" end
local ok_d, d = pcall(cjson.decode, raw)
if not ok_d or type(d) ~= "table" then os.exit(1) end
local hp = (host .. ":" .. port):lower()
local hp_orig = host .. ":" .. port
d.TCP = d.TCP or {}
if type(d.TCP) ~= "table" then os.exit(1) end
if type(d.TCP["80"]) == "table" and next(d.TCP["80"]) ~= nil then os.exit(3) end
if d.TCP[port] ~= nil then
	if type(d.TCP[port]) ~= "table" then os.exit(1) end
	local tp = d.TCP[port]
	if tp.HTTP == true or (type(tp.TCPForward) == "string" and tp.TCPForward ~= "") or (type(tp.TerminateTLS) == "string" and tp.TerminateTLS ~= "") then os.exit(3) end
	for tk in pairs(tp) do if tk ~= "HTTPS" then os.exit(3) end end
else
	d.TCP[port] = {}
end
d.TCP[port].HTTPS = true
d.Web = d.Web or {}
if type(d.Web) ~= "table" then os.exit(1) end
if type(d.Foreground) == "table" then
	for _, fg in pairs(d.Foreground) do
		if type(fg) == "table" then
			if type(fg.TCP) == "table" and type(fg.TCP[port]) == "table" and next(fg.TCP[port]) ~= nil then os.exit(3) end
			if type(fg.Web) == "table" then
				for fwk, fwv in pairs(fg.Web) do
					if type(fwk) == "string" and fwk:lower() == hp and type(fwv) == "table" and type(fwv.Handlers) == "table" and next(fwv.Handlers) ~= nil then os.exit(3) end
				end
			end
			if type(fg.AllowFunnel) == "table" then
				for fak, fav in pairs(fg.AllowFunnel) do
					if type(fak) == "string" and fak:lower() == hp and fav == true then os.exit(3) end
				end
			end
		end
	end
end
local matched_wk = nil
for wk in pairs(d.Web) do
	if type(wk) == "string" then
		local lwk = wk:lower()
		if lwk == (host .. ":80"):lower() or lwk == ":80" then os.exit(3) end
		if lwk == hp then
			if matched_wk ~= nil then os.exit(3) end
			matched_wk = wk
		end
	end
end
local use_hp = matched_wk or hp_orig
d.Web[use_hp] = d.Web[use_hp] or { Handlers = {} }
if type(d.Web[use_hp]) ~= "table" then os.exit(1) end
d.Web[use_hp].Handlers = d.Web[use_hp].Handlers or {}
if type(d.Web[use_hp].Handlers) ~= "table" then os.exit(1) end
for mk in pairs(d.Web[use_hp].Handlers) do
	if mk ~= "/" then os.exit(3) end
end
local curh = d.Web[use_hp].Handlers["/"]
if type(curh) == "table" then
	if (type(curh.Path) == "string" and curh.Path ~= "") or (type(curh.Text) == "string" and curh.Text ~= "") then os.exit(3) end
	if type(curh.Proxy) == "string" and curh.Proxy ~= "" then
		local h, p = curh.Proxy:match("^http://([^/:]+):?(%d*)/?$")
		if not h then os.exit(3) end
		local hl = h:lower()
		if hl ~= "127.0.0.1" and hl ~= "localhost" and hl ~= "[::1]" then os.exit(3) end
		local ep = (p ~= "" and tonumber(p)) or 80
		if ep ~= 80 and ep ~= tonumber(bport) then os.exit(3) end
	end
end
d.Web[use_hp].Handlers["/"] = { Proxy = "http://127.0.0.1:" .. tostring(bport) }
d.AllowFunnel = d.AllowFunnel or {}
if type(d.AllowFunnel) == "table" then
	for afk, afv in pairs(d.AllowFunnel) do
		if type(afk) == "string" and (afk:lower() == (host .. ":80"):lower() or afk:lower() == ":80") and afv == true then os.exit(3) end
	end
end
d.AllowFunnel = d.AllowFunnel or {}
if type(d.AllowFunnel) ~= "table" then os.exit(1) end
d.AllowFunnel[use_hp] = true
io.write(cjson.encode(d))
TS_ADD_FUNNEL_LUA_EOF
		return $?
	fi
	return 1
}

_ensure_ts_runtime_dir() {
	local _d="$TS_RUNTIME_DIR"
	mkdir -p "$(dirname "$_d")" 2>/dev/null || return 1
	[ ! -L "$_d" ] || return 1
	mkdir -p "$_d" 2>/dev/null || return 1
	chmod 700 "$_d" 2>/dev/null || true
	[ -d "$_d" ] && [ ! -L "$_d" ]
}

ts_read_profile_id_lapi() {
	local sock="${1:-}" ts_bin="${2:-}" _pjson="" _pid=""
	[ -n "$sock" ] || sock=$(find_ts_localapi_sock 2>/dev/null || true)
	if [ -n "$sock" ] && command -v curl >/dev/null 2>&1; then
		_pjson=$(run_ts_bounded 2 curl --unix-socket "$sock" -sS "http://local-tailscaled.sock/localapi/v0/profiles/current" 2>/dev/null || true)
		if [ -n "$_pjson" ]; then
			if command -v jsonfilter >/dev/null 2>&1; then
				_pid=$(printf '%s' "$_pjson" | jsonfilter -e '$.ID' 2>/dev/null | tr -d ' \r\n\t')
			elif command -v ucode >/dev/null 2>&1; then
				_pid=$(ucode -e 'try { let d = json(ARGV[0]); if (type(d) == "object" && type(d.ID) == "string") print(d.ID); } catch(e) {}' "$_pjson" 2>/dev/null | tr -d ' \r\n\t')
			fi
		fi
		[ -n "$_pid" ] && { printf '%s' "$_pid"; return 0; }
	fi
	ts_read_profile_id "$ts_bin" ""
}

ts_serve_json_equal() {
	local _a="$1" _b="$2"
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let a = null, b = null;
			try { a = json(ARGV[0]); b = json(ARGV[1]); } catch(e) { exit(1); }
			if (a == null) a = {};
			if (b == null) b = {};
			function eq(x, y, depth) {
				if (type(x) != type(y)) return false;
				if (type(x) == "array") {
					if (length(x) != length(y)) return false;
					for (let i = 0; i < length(x); i++) if (!eq(x[i], y[i], depth + 1)) return false;
					return true;
				}
				if (type(x) == "object") {
					let kx = [], ky = [];
					for (let k in keys(x)) { if (!(depth == 0 && k == "ETag")) push(kx, k); }
					for (let k in keys(y)) { if (!(depth == 0 && k == "ETag")) push(ky, k); }
					if (length(kx) != length(ky)) return false;
					for (let i = 0; i < length(kx); i++) {
						let k = kx[i];
						if (!exists(y, k) || !eq(x[k], y[k], depth + 1)) return false;
					}
					return true;
				}
				return x === y;
			}
			exit(eq(a, b, 0) ? 0 : 1);
		' "$_a" "$_b" 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1; then
		lua - "$_a" "$_b" 8>&- 9>&- 2>/dev/null << 'TS_JSON_EQ_LUA'
local ok_c, cjson = pcall(require, "cjson")
if not ok_c then os.exit(1) end
local s1, s2 = arg[1] or "", arg[2] or ""
if s1:match("^%s*null%s*$") then s1 = "{}" end
if s2:match("^%s*null%s*$") then s2 = "{}" end
local ok1, a = pcall(cjson.decode, s1)
local ok2, b = pcall(cjson.decode, s2)
if not ok1 or not ok2 then os.exit(1) end
local function eq(x, y, depth)
	if type(x) ~= type(y) then return false end
	if type(x) ~= "table" then return x == y end
	local n1 = 0
	for k, v in pairs(x) do
		if not (depth == 0 and k == "ETag") then
			n1 = n1 + 1
			if y[k] == nil or not eq(v, y[k], depth + 1) then return false end
		end
	end
	local n2 = 0
	for k in pairs(y) do
		if not (depth == 0 and k == "ETag") then n2 = n2 + 1 end
	end
	return n1 == n2
end
os.exit(eq(a, b, 0) and 0 or 1)
TS_JSON_EQ_LUA
		return $?
	fi
	return 1
}

_ts_strip_host_funnel_json() {
	local _raw="$1" _dns="$2" _port="${3:-443}"
	[ -n "$_raw" ] && [ -n "$_dns" ] || return 1
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let d = null, hp = lc(ARGV[1] + ":" + (ARGV[2] || "443"));
			try { d = json(ARGV[0]); } catch(e) { exit(1); }
			if (type(d) != "object") exit(1);
			if (type(d.AllowFunnel) == "object") {
				for (let k in keys(d.AllowFunnel)) {
					if (lc(k) == hp) delete d.AllowFunnel[k];
				}
			}
			if (type(d.Web) == "object") {
				for (let k in keys(d.Web)) {
					if (lc(k) == hp && type(d.Web[k]) == "object" && type(d.Web[k].Handlers) == "object") {
						delete d.Web[k].Handlers["/"];
						if (length(keys(d.Web[k].Handlers)) == 0) delete d.Web[k];
					}
				}
			}
			print(sprintf("%J", d));
		' "$_raw" "$_dns" "$_port" 2>/dev/null
		return $?
	fi
	strip_allow_funnel_json "$_raw"
}

_ts_cleanup_drifted_host_funnel() {
	local sock="$1" ts_bin="$2" drifted_pid="$3" foreign_dns="$4"
	local _ldir="" _hdr="" _body="" _new="" _code="" _raw="" _etag="" _pcode="" _cur="" _own_dns=""
	[ -n "$sock" ] && [ -n "$drifted_pid" ] && [ -n "$foreign_dns" ] || return 1
	_ensure_ts_runtime_dir || return 1
	_ldir=$(mktemp -d "${TS_RUNTIME_DIR}/lapi.XXXXXX" 2>/dev/null || true)
	[ -n "$_ldir" ] && [ -d "$_ldir" ] || return 1
	_hdr="${_ldir}/hdr"; _body="${_ldir}/body"; _new="${_ldir}/new"
	_own_dns=$(ts_status_json_bounded "$ts_bin" 2>/dev/null | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
	if [ -n "$_own_dns" ] && [ "$(printf '%s' "$_own_dns" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$foreign_dns" | tr 'A-Z' 'a-z')" ]; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 0
	fi
	_cur=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
	if [ "$_cur" != "$drifted_pid" ]; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 1
	fi
	_code=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -D "$_hdr" -o "$_body" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
	if [ "$_code" != "200" ] || [ ! -f "$_body" ]; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 1
	fi
	_raw=$(cat "$_body" 2>/dev/null || true)
	_etag=$(awk 'BEGIN{IGNORECASE=1} /^etag:[ \t]*/{sub(/^etag:[ \t]*/,""); sub(/[ \t\r\n]+$/,""); print; exit}' "$_hdr" 2>/dev/null)
	[ -n "$_etag" ] || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
	if ! _ts_strip_host_funnel_json "$_raw" "$foreign_dns" 443 > "$_new"; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 1
	fi
	if ts_serve_json_equal "$_raw" "$(cat "$_new" 2>/dev/null || true)"; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 0
	fi
	[ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" = "$drifted_pid" ] || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
	_pcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -X POST -H "Content-Type: application/json" -H "If-Match: ${_etag}" --data-binary "@${_new}" -o /dev/null -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
	if [ "$_pcode" != "200" ] && [ "$_pcode" != "204" ]; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 1
	fi
	_cur=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
	_code=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -o "$_body" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
	if [ "$_cur" = "$drifted_pid" ] && [ "$_code" = "200" ] && ts_serve_json_equal "$(cat "$_body" 2>/dev/null || true)" "$(cat "$_new" 2>/dev/null || true)"; then
		rm -rf "$_ldir" 2>/dev/null || true
		return 0
	fi
	rm -rf "$_ldir" 2>/dev/null || true
	return 1
}

_ts_funnel_bypasses_proxy() {
	local ts_bin="$1" bport="${2:-$DOANDUY_PUBLIC_PROXY_PORT}" up_ports="" _raw="" sock=""
	up_ports=$(resolve_uhttpd_all_ports 2>/dev/null || echo "80")
	sock=$(find_ts_localapi_sock 2>/dev/null || true)
	if [ -n "$sock" ] && command -v curl >/dev/null 2>&1; then
		_raw=$(run_ts_bounded 3 curl --unix-socket "$sock" -sS "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
	fi
	if [ -z "$_raw" ] && [ -n "$ts_bin" ]; then
		_raw=$(run_ts_bounded 3 "$ts_bin" funnel status --json 2>/dev/null || true)
		[ -z "$_raw" ] && _raw=$(run_ts_bounded 3 "$ts_bin" serve status --json 2>/dev/null || true)
	fi
	[ -n "$_raw" ] || return 1
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let d = null, bport = +(ARGV[1] || "8088"), uports_s = ARGV[2] || "80";
			let umap = { "80": true };
			for (let p in split(uports_s, /[ ,]+/)) { if (p != "") umap[p] = true; }
			try { d = json(ARGV[0]); } catch(e) { exit(1); }
			if (type(d) != "object") exit(1);
			function has_bypass(cfg) {
				if (type(cfg) != "object") return false;
				let af_ports = {};
				if (type(cfg.AllowFunnel) == "object") {
					let any_af = false;
					for (let k in keys(cfg.AllowFunnel)) {
						if (cfg.AllowFunnel[k] === true) {
							any_af = true;
							let apm = match(k, /:([0-9]+)$/);
							if (apm) af_ports[apm[1]] = true;
							if (match(lc(k), /:80$/)) return true;
							if (type(cfg.Web) == "object") {
								for (let wk in keys(cfg.Web)) {
									if (lc(wk) == lc(k) && type(cfg.Web[wk]) == "object" && type(cfg.Web[wk].Handlers) == "object") {
										for (let hk in keys(cfg.Web[wk].Handlers)) {
											if (hk != "/") return true;
											let h = cfg.Web[wk].Handlers[hk];
											if (type(h) == "object" && type(h.Proxy) == "string") {
												let pm = match(h.Proxy, /^https?:\/\/(127\.0\.0\.1|localhost|\[::1\])(?::([1-9][0-9]*))?(\/.*)?$/);
												if (pm) {
													let ep_s = pm[2] || (match(lc(h.Proxy), /^https:/) ? "443" : "80");
													let ep = +ep_s;
													if ((ep == 80 || umap[ep_s]) && ep != bport) return true;
												}
											}
										}
									}
								}
							}
						}
					}
					if (any_af && type(cfg.TCP) == "object") {
						for (let tk in keys(cfg.TCP)) {
							if (af_ports[tk] && type(cfg.TCP[tk]) == "object" && length(keys(cfg.TCP[tk])) > 0) {
								if (tk != "443" || (cfg.TCP[tk].TCPForward != null && cfg.TCP[tk].TCPForward != "")) return true;
							}
						}
					}
				}
				if (type(cfg.Foreground) == "object") {
					for (let fk in keys(cfg.Foreground)) { if (has_bypass(cfg.Foreground[fk])) return true; }
				}
				return false;
			}
			exit(has_bypass(d) ? 0 : 1);
		' "$_raw" "$bport" "$up_ports" 2>/dev/null
		return $?
	fi
	return 1
}

ts_save_serve_repair_marker() {
	local pid="$1" pre_file="$2" exp_dns="${3:-}" applied_file="${4:-}" _rdir="${TS_PRIV_ROOT}/serve_repair" _rf="" _rt="" _pre_raw="" _app_raw=""
	[ -n "$pid" ] && [ -f "$pre_file" ] || return 1
	_pre_raw=$(cat "$pre_file" 2>/dev/null || true)
	[ -n "$_pre_raw" ] || return 1
	[ -n "$applied_file" ] && [ -f "$applied_file" ] && _app_raw=$(cat "$applied_file" 2>/dev/null || true)
	mkdir -p "$_rdir" 2>/dev/null || return 1
	chmod 700 "$_rdir" 2>/dev/null || true
	_rf="${_rdir}/${pid}.json"
	_rt="${_rf}.tmp.$$"
	if command -v ucode >/dev/null 2>&1; then
		if (umask 077; ucode -e '
			let pre = null, app = null;
			try { pre = json(ARGV[0]); } catch(e) { exit(1); }
			if (type(pre) != "object") exit(1);
			if (length(ARGV) > 2 && ARGV[2] != "") {
				try {
					let parsed_app = json(ARGV[2]);
					if (type(parsed_app) == "object") app = parsed_app;
				} catch(e) {}
			}
			let out = { host: lc(ARGV[1] || ""), pre: pre };
			if (app != null) out.applied = app;
			printf("%J\n", out);
		' "$_pre_raw" "$exp_dns" "$_app_raw" > "$_rt" && chmod 600 "$_rt") 2>/dev/null && ts_fsync_strict "$_rt" && mv -f "$_rt" "$_rf" 2>/dev/null && ts_fsync_strict "$_rdir"; then
			return 0
		fi
		rm -f "$_rt" 2>/dev/null || true
	fi
	if (umask 077; cp "$pre_file" "$_rt" 2>/dev/null && chmod 600 "$_rt") && ts_fsync_strict "$_rt" && mv -f "$_rt" "$_rf" 2>/dev/null && ts_fsync_strict "$_rdir"; then
		return 0
	fi
	rm -f "$_rt" 2>/dev/null || true
	return 1
}

_ts_merge_serve_repair_json() {
	local cur_raw="$1" marker_raw="$2"
	command -v ucode >/dev/null 2>&1 || return 1
	ucode -e '
		let cur = null, m = null;
		try { cur = json(ARGV[0]); } catch(e) { exit(1); }
		try { m = json(ARGV[1]); } catch(e) { exit(1); }
		if (type(cur) != "object" || type(m) != "object") exit(1);
		let deep_eq = null;
		deep_eq = function(a, b) {
			if (type(a) != type(b)) return false;
			if (type(a) == "array") {
				if (length(a) != length(b)) return false;
				for (let i = 0; i < length(a); i++) {
					if (!deep_eq(a[i], b[i])) return false;
				}
				return true;
			}
			if (type(a) == "object") {
				let ka = keys(a), kb = keys(b);
				if (length(ka) != length(kb)) return false;
				for (let k in ka) {
					if (!exists(b, k) || !deep_eq(a[k], b[k])) return false;
				}
				return true;
			}
			return a === b;
		};
		let host = (type(m.host) == "string") ? lc(m.host) : "";
		let pre = (type(m.pre) == "object") ? m.pre : m;
		let has_app = (type(m.applied) == "object");
		let app = has_app ? m.applied : null;
		if (host == "") {
			if (type(cur.AllowFunnel) == "object" && (!exists(pre, "AllowFunnel") || length(keys(pre.AllowFunnel || {})) == 0)) {
				if (!has_app || (type(app.AllowFunnel) == "object" && deep_eq(cur.AllowFunnel, app.AllowFunnel))) {
					delete cur.AllowFunnel;
				}
			}
			printf("%J\n", cur);
			exit(0);
		}
		let hp = host + ":443";
		let find_ci = function(obj, want) {
			if (type(obj) != "object") return null;
			for (let k in keys(obj)) { if (lc(k) == want) return k; }
			return null;
		};
		let pre_afk = find_ci(pre.AllowFunnel, hp);
		let cur_afk = find_ci(cur.AllowFunnel, hp);
		let app_afk = has_app ? find_ci(app.AllowFunnel, hp) : null;
		let af_unchanged = true;
		if (has_app) {
			if (cur_afk == null && app_afk == null) af_unchanged = true;
			else if (cur_afk != null && app_afk != null) af_unchanged = deep_eq(cur.AllowFunnel[cur_afk], app.AllowFunnel[app_afk]);
			else af_unchanged = false;
		}
		if (af_unchanged) {
			if (pre_afk != null) {
				if (type(cur.AllowFunnel) != "object") cur.AllowFunnel = {};
				if (cur_afk != null && cur_afk != pre_afk) delete cur.AllowFunnel[cur_afk];
				cur.AllowFunnel[pre_afk] = pre.AllowFunnel[pre_afk];
			} else if (cur_afk != null) {
				delete cur.AllowFunnel[cur_afk];
				if (length(keys(cur.AllowFunnel)) == 0) delete cur.AllowFunnel;
			}
		}
		let pre_wk = find_ci(pre.Web, hp);
		let cur_wk = find_ci(cur.Web, hp);
		let app_wk = has_app ? find_ci(app.Web, hp) : null;
		let pre_has_root = (pre_wk != null && type(pre.Web[pre_wk]) == "object" && type(pre.Web[pre_wk].Handlers) == "object" && exists(pre.Web[pre_wk].Handlers, "/"));
		let cur_has_root = (cur_wk != null && type(cur.Web[cur_wk]) == "object" && type(cur.Web[cur_wk].Handlers) == "object" && exists(cur.Web[cur_wk].Handlers, "/"));
		let app_has_root = (has_app && app_wk != null && type(app.Web[app_wk]) == "object" && type(app.Web[app_wk].Handlers) == "object" && exists(app.Web[app_wk].Handlers, "/"));
		let root_unchanged = true;
		if (has_app) {
			if (!cur_has_root && !app_has_root) root_unchanged = true;
			else if (cur_has_root && app_has_root) root_unchanged = deep_eq(cur.Web[cur_wk].Handlers["/"], app.Web[app_wk].Handlers["/"]);
			else root_unchanged = false;
		}
		let pre_root = pre_has_root ? pre.Web[pre_wk].Handlers["/"] : null;
		if (root_unchanged) {
			if (pre_has_root) {
				let dst_wk = cur_wk || pre_wk;
				if (type(cur.Web) != "object") cur.Web = {};
				if (type(cur.Web[dst_wk]) != "object") cur.Web[dst_wk] = {};
				if (type(cur.Web[dst_wk].Handlers) != "object") cur.Web[dst_wk].Handlers = {};
				cur.Web[dst_wk].Handlers["/"] = pre_root;
			} else if (cur_has_root) {
				delete cur.Web[cur_wk].Handlers["/"];
				if (length(keys(cur.Web[cur_wk].Handlers)) == 0) {
					delete cur.Web[cur_wk].Handlers;
					if (length(keys(cur.Web[cur_wk])) == 0) {
						delete cur.Web[cur_wk];
						if (length(keys(cur.Web)) == 0) delete cur.Web;
					}
				}
			}
		}
		let pre_has_443 = (type(pre.TCP) == "object" && type(pre.TCP["443"]) == "object");
		if (!pre_has_443 && type(cur.TCP) == "object" && type(cur.TCP["443"]) == "object" && (cur.TCP["443"].TCPForward == null || cur.TCP["443"].TCPForward == "")) {
			let other_443 = false;
			if (type(cur.Web) == "object") {
				for (let k in keys(cur.Web)) { if (match(lc(k), /:443$/)) { other_443 = true; break; } }
			}
			if (!other_443) {
				delete cur.TCP["443"];
				if (length(keys(cur.TCP)) == 0) delete cur.TCP;
			}
		}
		printf("%J\n", cur);
	' "$cur_raw" "$marker_raw" 2>/dev/null
}

ts_reconcile_serve_repairs() {
	local ts_bin="$1" _rdir="${TS_PRIV_ROOT}/serve_repair" _rf="" _pid="" _cur="" _cur2="" _sock="" _ldir="" _hdr="" _body="" _patch="" _etag="" _pcode="" _vcode="" _mark_raw="" _cur_raw="" _want_raw=""
	[ -d "$_rdir" ] || return 0
	_sock=$(find_ts_localapi_sock 2>/dev/null || true)
	[ -n "$_sock" ] && command -v curl >/dev/null 2>&1 || return 0
	_ensure_ts_runtime_dir || return 0
	(
		exec 5>"$TS_PROFILE_LOCK" 2>/dev/null || exit 0
		command -v flock >/dev/null 2>&1 && { flock -x 5 2>/dev/null || exit 0; }
		for _rf in "$_rdir"/*.json; do
			[ -f "$_rf" ] && [ ! -L "$_rf" ] || continue
			_pid="${_rf##*/}"
			_pid="${_pid%.json}"
			[ -n "$_pid" ] || continue
			_cur=$(ts_read_profile_id_lapi "$_sock" "$ts_bin")
			if [ "$_cur" != "$_pid" ]; then
				continue
			fi
			_mark_raw=$(cat "$_rf" 2>/dev/null || true)
			[ -n "$_mark_raw" ] || continue
			_ldir=$(mktemp -d "${TS_RUNTIME_DIR}/lapi.XXXXXX" 2>/dev/null || true)
			[ -n "$_ldir" ] && [ -d "$_ldir" ] || continue
			_hdr="${_ldir}/hdr"
			_body="${_ldir}/body"
			_patch="${_ldir}/patch"
			local _rtry=0
			while [ "$_rtry" -lt 3 ]; do
				_rtry=$((_rtry + 1))
				rm -f "$_hdr" "$_body" "$_patch" 2>/dev/null || true
				if [ "$(run_ts_bounded 5 curl --unix-socket "$_sock" -sS -D "$_hdr" -o "$_body" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)" != "200" ]; then
					break
				fi
				[ "$(ts_read_profile_id_lapi "$_sock" "$ts_bin")" = "$_pid" ] || break
				_cur_raw=$(cat "$_body" 2>/dev/null || true)
				if ! _want_raw=$(_ts_merge_serve_repair_json "$_cur_raw" "$_mark_raw"); then
					break
				fi
				if ts_serve_json_equal "$_cur_raw" "$_want_raw"; then
					rm -f "$_rf" 2>/dev/null || true
					ts_fsync_strict "$_rdir" >/dev/null 2>&1 || true
					break
				fi
				_etag=$(awk 'BEGIN{IGNORECASE=1} /^etag:[ \t]*/{sub(/^etag:[ \t]*/,""); sub(/[ \t\r\n]+$/,""); print; exit}' "$_hdr" 2>/dev/null)
				[ -n "$_etag" ] || break
				printf '%s\n' "$_want_raw" > "$_patch" 2>/dev/null || break
				[ "$(ts_read_profile_id_lapi "$_sock" "$ts_bin")" = "$_pid" ] || break
				_pcode=$(run_ts_bounded 5 curl --unix-socket "$_sock" -sS -X POST -H "Content-Type: application/json" -H "If-Match: ${_etag}" --data-binary "@${_patch}" -o /dev/null -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
				case "$_pcode" in
					200|204)
						_cur2=$(ts_read_profile_id_lapi "$_sock" "$ts_bin")
						_vcode=$(run_ts_bounded 5 curl --unix-socket "$_sock" -sS -o "$_body" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
						if [ "$_cur2" = "$_pid" ] && [ "$(ts_read_profile_id_lapi "$_sock" "$ts_bin")" = "$_pid" ] && [ "$_vcode" = "200" ] && ts_serve_json_equal "$(cat "$_body" 2>/dev/null || true)" "$_want_raw"; then
							rm -f "$_rf" 2>/dev/null || true
							ts_fsync_strict "$_rdir" >/dev/null 2>&1 || true
						fi
						break
						;;
					412) continue ;;
					*) break ;;
				esac
			done
			rm -rf "$_ldir" 2>/dev/null || true
		done
	)
}

ts_restore_serve_preimage_on_drift() {
	local sock="$1" pre_file="$2" target_pid="${3:-}" ts_bin="${4:-}" return_pid="${5:-}" exp_dns="${6:-}" applied_file="${7:-}"
	local _rtry=0 _ldir="" _rhdr="" _rbody="" _rpatch="" _rcode="" _retag="" _rpcode="" _cur_pid="" _cur_pid2="" _vcode="" _switched=0 _pre_raw="" _app_raw="" _wrap_mark="" _want_raw=""
	[ -n "$sock" ] && [ -f "$pre_file" ] || return 1
	[ -n "$target_pid" ] || {
		ts_save_serve_repair_marker "${return_pid:-unknown}" "$pre_file" "$exp_dns" "$applied_file" || true
		return 1
	}
	_pre_raw=$(cat "$pre_file" 2>/dev/null || true)
	[ -n "$_pre_raw" ] || return 1
	[ -n "$applied_file" ] && [ -f "$applied_file" ] && _app_raw=$(cat "$applied_file" 2>/dev/null || true)
	if command -v ucode >/dev/null 2>&1; then
		_wrap_mark=$(ucode -e '
			let pre = null, app = null;
			try { pre = json(ARGV[0]); } catch(e) { exit(1); }
			if (type(pre) != "object") exit(1);
			if (length(ARGV) > 2 && ARGV[2] != "") {
				try {
					let parsed_app = json(ARGV[2]);
					if (type(parsed_app) == "object") app = parsed_app;
				} catch(e) {}
			}
			let out = { host: lc(ARGV[1] || ""), pre: pre };
			if (app != null) out.applied = app;
			printf("%J\n", out);
		' "$_pre_raw" "$exp_dns" "$_app_raw" 2>/dev/null || true)
	fi
	[ -n "$_wrap_mark" ] || { ts_save_serve_repair_marker "$target_pid" "$pre_file" "$exp_dns" "$applied_file" || true; return 1; }
	_ensure_ts_runtime_dir || { ts_save_serve_repair_marker "$target_pid" "$pre_file" "$exp_dns" "$applied_file" || true; return 1; }
	_ldir=$(mktemp -d "${TS_RUNTIME_DIR}/lapi.XXXXXX" 2>/dev/null || true)
	[ -n "$_ldir" ] && [ -d "$_ldir" ] || { ts_save_serve_repair_marker "$target_pid" "$pre_file" "$exp_dns" "$applied_file" || true; return 1; }
	_rhdr="${_ldir}/rhdr"
	_rbody="${_ldir}/rbody"
	_rpatch="${_ldir}/rpatch"
	while [ "$_rtry" -lt 3 ]; do
		_rtry=$((_rtry + 1))
		rm -f "$_rhdr" "$_rbody" "$_rpatch" 2>/dev/null || true
		_cur_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
		if [ "$_cur_pid" != "$target_pid" ]; then
			if [ -n "$ts_bin" ]; then
				run_ts_bounded 5 "$ts_bin" switch "$target_pid" >/dev/null 2>&1 || true
				_cur_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
				[ "$_cur_pid" = "$target_pid" ] && _switched=1
			fi
			[ "$_cur_pid" = "$target_pid" ] || break
		fi
		_rcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -D "$_rhdr" -o "$_rbody" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
		[ "$_rcode" = "200" ] || break
		_cur_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
		[ "$_cur_pid" = "$target_pid" ] || continue
		_want_raw=$(_ts_merge_serve_repair_json "$(cat "$_rbody" 2>/dev/null || true)" "$_wrap_mark") || break
		if ts_serve_json_equal "$(cat "$_rbody" 2>/dev/null || true)" "$_want_raw"; then
			if [ "$_switched" = "1" ] && [ -n "$return_pid" ] && [ "$return_pid" != "$target_pid" ] && [ -n "$ts_bin" ]; then
				run_ts_bounded 5 "$ts_bin" switch "$return_pid" >/dev/null 2>&1 || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
				[ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" = "$return_pid" ] || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
			fi
			rm -rf "$_ldir" 2>/dev/null || true
			return 0
		fi
		_retag=$(awk 'BEGIN{IGNORECASE=1} /^etag:[ \t]*/{sub(/^etag:[ \t]*/,""); sub(/[ \t\r\n]+$/,""); print; exit}' "$_rhdr" 2>/dev/null)
		[ -n "$_retag" ] || break
		printf '%s\n' "$_want_raw" > "$_rpatch" 2>/dev/null || break
		_cur_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
		[ "$_cur_pid" = "$target_pid" ] || continue
		_rpcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -X POST -H "Content-Type: application/json" -H "If-Match: ${_retag}" --data-binary "@${_rpatch}" -o /dev/null -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
		case "$_rpcode" in
			200|204)
				_cur_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
				_vcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -o "$_rbody" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
				_cur_pid2=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
				if [ "$_cur_pid" != "$target_pid" ] || [ "$_cur_pid2" != "$target_pid" ] || [ "$_vcode" != "200" ] || ! ts_serve_json_equal "$(cat "$_rbody" 2>/dev/null || true)" "$_want_raw"; then
					continue
				fi
				if [ "$_switched" = "1" ] && [ -n "$return_pid" ] && [ "$return_pid" != "$target_pid" ] && [ -n "$ts_bin" ]; then
					run_ts_bounded 5 "$ts_bin" switch "$return_pid" >/dev/null 2>&1 || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
					[ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" = "$return_pid" ] || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
				fi
				rm -rf "$_ldir" 2>/dev/null || true
				return 0
				;;
			412) continue ;;
			*) break ;;
		esac
	done
	rm -rf "$_ldir" 2>/dev/null || true
	ts_save_serve_repair_marker "$target_pid" "$pre_file" "$exp_dns" "$applied_file" || true
	return 1
}

# Conditionally clear ONLY AllowFunnel via Tailscale LocalAPI (REQUIRED non-empty ETag + If-Match + fresh GET retry on 412; P1-05, P1-11)!
# Enforces profile_id BEFORE GET, inside 412 loop BEFORE POST, AND immediately AFTER POST with readback verification!
disable_funnel_via_localapi() {
	local exp_pid="${1:-}" exp_nk="${2:-}" exp_nid="${3:-}" exp_tn="${4:-}" exp_dns="${5:-}" ts_bin="${6:-}"
	(
	exec 5>"$TS_PROFILE_LOCK" 2>/dev/null || true
	command -v flock >/dev/null 2>&1 && { flock -x 5 2>/dev/null || return 1; }
	local sock="" _try=0 _ldir="" _hdr="" _body="" _new="" _vbody="" _code="" _etag="" _raw="" _new_raw="" _prc=1 _pcode="" _vcode="" _idrc=0 _mut_pid="" _post_pid2="" _clean_rc=0 _exp_cur=""
	[ -z "$exp_pid" ] && exp_pid=$(ts_read_profile_id "$ts_bin" "")
	sock=$(find_ts_localapi_sock) || return 1
	command -v curl >/dev/null 2>&1 || return 1
	_ensure_ts_runtime_dir || return 1
	_ldir=$(mktemp -d "${TS_RUNTIME_DIR}/lapi.XXXXXX" 2>/dev/null || true)
	[ -n "$_ldir" ] && [ -d "$_ldir" ] || return 1
	_hdr="${_ldir}/hdr"
	_body="${_ldir}/body"
	_new="${_ldir}/new"
	_vbody="${_ldir}/vbody"
	while [ "$_try" -lt 3 ]; do
		_try=$((_try + 1))
		rm -f "$_hdr" "$_body" "$_new" "$_vbody" 2>/dev/null || true
		if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ] || [ -n "$exp_dns" ]; then
			ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
			_idrc=$?
			[ "$_idrc" -eq 0 ] || { rm -rf "$_ldir" 2>/dev/null || true; return "$_idrc"; }
		fi
		_code=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -D "$_hdr" -o "$_body" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
		if [ "$_code" != "200" ] || [ ! -f "$_body" ]; then
			rm -rf "$_ldir" 2>/dev/null || true
			return 1
		fi
		if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ] || [ -n "$exp_dns" ]; then
			ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
			_idrc=$?
			if [ "$_idrc" -ne 0 ]; then
				rm -rf "$_ldir" 2>/dev/null || true
				return "$_idrc"
			fi
		fi
		_raw=$(cat "$_body" 2>/dev/null || true)
		parse_funnel_status_json "$_raw"; _prc=$?
		if [ "$_prc" -eq 0 ]; then
			rm -rf "$_ldir" 2>/dev/null || true
			return 0
		elif [ "$_prc" -ne 2 ]; then
			rm -rf "$_ldir" 2>/dev/null || true
			return 1
		fi
		_etag=$(awk 'BEGIN{IGNORECASE=1} /^etag:[ \t]*/{sub(/^etag:[ \t]*/,""); sub(/[ \t\r\n]+$/,""); print; exit}' "$_hdr" 2>/dev/null)
		# P1-05: Fail closed if ETag is missing — NEVER send an unconditional POST over concurrent Serve edits!
		if [ -z "$_etag" ]; then
			logger -t doanduy_remote "WARN refusing unconditional serve-config POST because LocalAPI GET omitted ETag"
			rm -rf "$_ldir" 2>/dev/null || true
			return 1
		fi
		if ! strip_allow_funnel_json "$_raw" > "$_new"; then
			rm -rf "$_ldir" 2>/dev/null || true
			return 1
		fi
		_new_raw=$(cat "$_new" 2>/dev/null || true)
		# Re-check active profile immediately BEFORE conditional POST (P1-11)
		if [ -n "$exp_pid" ] && [ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" != "$exp_pid" ]; then
			rm -rf "$_ldir" 2>/dev/null || true
			return 2
		fi
		_pcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -X POST -H "Content-Type: application/json" -H "If-Match: ${_etag}" --data-binary "@${_new}" -o /dev/null -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
		case "$_pcode" in
			200|204)
				_mut_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
				_vcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -o "$_vbody" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
				_post_pid2=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
				if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ] || [ -n "$exp_dns" ]; then
					ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
					_idrc=$?
					if [ "$_idrc" -eq 2 ] || { [ -n "$exp_pid" ] && { [ "$_mut_pid" != "$exp_pid" ] || [ "$_post_pid2" != "$exp_pid" ]; }; }; then
						logger -t doanduy_remote "WARN active Tailscale profile changed across disable POST (${exp_pid} -> ${_mut_pid}) — verifying target profile"
						_clean_rc=0
						if [ -n "$_mut_pid" ] && [ "$_mut_pid" != "$exp_pid" ] && [ -n "$exp_dns" ]; then
							_ts_cleanup_drifted_host_funnel "$sock" "$ts_bin" "$_mut_pid" "$exp_dns" || _clean_rc=1
						fi
						if [ -n "$exp_pid" ] && [ -n "$ts_bin" ]; then
							run_ts_bounded 5 "$ts_bin" switch "$exp_pid" >/dev/null 2>&1 || _clean_rc=1
							if [ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" = "$exp_pid" ]; then
								_exp_cur=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
								if [ -n "$_exp_cur" ] && ! ts_serve_json_equal "$_exp_cur" "$_raw"; then
									ts_restore_serve_preimage_on_drift "$sock" "$_body" "$exp_pid" "$ts_bin" "$_mut_pid" "$exp_dns" "$_new" || _clean_rc=1
								fi
							else
								_clean_rc=1
							fi
						fi
						rm -rf "$_ldir" 2>/dev/null || true
						[ "$_clean_rc" -eq 0 ] && return 2 || return 4
					elif [ "$_idrc" -ne 0 ]; then
						rm -rf "$_ldir" 2>/dev/null || true
						return "$_idrc"
					fi
				fi
				if [ "$_vcode" != "200" ] || ! ts_serve_json_equal "$(cat "$_vbody" 2>/dev/null || true)" "$_new_raw"; then
					logger -t doanduy_remote "WARN serve-config readback mismatch after disable POST on ${exp_pid} (possible round-trip switch)"
					continue
				fi
				rm -rf "$_ldir" 2>/dev/null || true
				return 0
				;;
			412)
				continue
				;;
			*)
				rm -rf "$_ldir" 2>/dev/null || true
				return 1
				;;
		esac
	done
	rm -rf "$_ldir" 2>/dev/null || true
	return 1
	)
}

# Remove ONLY public Funnel ingress via conditional LocalAPI ETag/If-Match (ZERO destructive CLI funnel off fallback; P1-05)!
disable_funnel_targeted() {
	local ts_bin="$1" exp_pid="${2:-}" exp_nk="${3:-}" exp_nid="${4:-}" exp_tn="${5:-}" exp_dns="${6:-}" _vrc=1 _lrc=1
	if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ] || [ -n "$exp_dns" ]; then
		ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns" || return $?
	fi
	verify_funnel_disabled_positive "$ts_bin"; _vrc=$?
	[ "$_vrc" -eq 0 ] && return 0
	disable_funnel_via_localapi "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns" "$ts_bin"
	_lrc=$?
	[ "$_lrc" -eq 0 ] && return 0
	logger -t doanduy_remote "WARN conditional LocalAPI Funnel disable failed (rc=${_lrc}); refusing destructive CLI funnel off fallback"
	return "$_lrc"
}

# Enable LuCI :443 "/" -> 127.0.0.1:<DOANDUY_PUBLIC_PROXY_PORT> Funnel via conditional LocalAPI when available (R8-01 sibling refusal + P1-11 profile_id check before GET, before POST, and after POST with readback & drift cleanup)!
enable_funnel_targeted() {
	local ts_bin="$1" exp_dns="$2" exp_pid="${3:-}" exp_nk="${4:-}" exp_nid="${5:-}" exp_tn="${6:-}"
	(
	exec 5>"$TS_PROFILE_LOCK" 2>/dev/null || true
	command -v flock >/dev/null 2>&1 && { flock -x 5 2>/dev/null || return 1; }
	local sock="" _try=0 _ldir="" _hdr="" _body="" _new="" _vbody="" _code="" _etag="" _raw="" _new_raw="" _pcode="" _vcode="" _idrc=0 _arc=1 _cli_raw="" _mut_pid="" _post_pid2="" _cprc=1
	[ -z "$exp_pid" ] && exp_pid=$(ts_read_profile_id "$ts_bin" "")
	if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ]; then
		ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
		_idrc=$?
		[ "$_idrc" -eq 0 ] || return "$_idrc"
	fi
	_ensure_ts_runtime_dir || return 1
	rm -f "$TS_FUNNEL_LOG" 2>/dev/null || true
	sock=$(find_ts_localapi_sock 2>/dev/null || true)
	if [ -n "$sock" ]; then
		command -v curl >/dev/null 2>&1 && { command -v ucode >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; } || return 1
		[ -n "$exp_dns" ] || return 1
		_ldir=$(mktemp -d "${TS_RUNTIME_DIR}/lapi.XXXXXX" 2>/dev/null || true)
		[ -n "$_ldir" ] && [ -d "$_ldir" ] || return 1
		_hdr="${_ldir}/hdr"
		_body="${_ldir}/body"
		_new="${_ldir}/new"
		_vbody="${_ldir}/vbody"
		while [ "$_try" -lt 3 ]; do
			_try=$((_try + 1))
			rm -f "$_hdr" "$_body" "$_new" "$_vbody" 2>/dev/null || true
			# Check profile_id BEFORE GET (P1-11)
			if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ]; then
				ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
				_idrc=$?
				[ "$_idrc" -eq 0 ] || { rm -rf "$_ldir" 2>/dev/null || true; return "$_idrc"; }
			fi
			_code=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -D "$_hdr" -o "$_body" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
			[ "$_code" = "200" ] && [ -f "$_body" ] || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
			if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ]; then
				ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
				_idrc=$?
				if [ "$_idrc" -ne 0 ]; then
					rm -rf "$_ldir" 2>/dev/null || true
					return "$_idrc"
				fi
			fi
			_raw=$(cat "$_body" 2>/dev/null || true)
			_etag=$(awk 'BEGIN{IGNORECASE=1} /^etag:[ \t]*/{sub(/^etag:[ \t]*/,""); sub(/[ \t\r\n]+$/,""); print; exit}' "$_hdr" 2>/dev/null)
			[ -n "$_etag" ] || { rm -rf "$_ldir" 2>/dev/null || true; return 1; }
			parse_funnel_status_json "$_raw"
			case $? in 0|2) ;; *) rm -rf "$_ldir" 2>/dev/null || true; return 1 ;; esac
			add_luci_funnel_json "$_raw" "$exp_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT" > "$_new"
			_arc=$?
			if [ "$_arc" -eq 2 ] || [ "$_arc" -eq 3 ]; then
				# R8-01: Non-root sibling Web mount OR TCP/Foreground/incompatible handler exists on <host>:443 — REFUSE, NO POST!
				logger -t doanduy_remote "WARN funnel_blocked_sibling: refusing AllowFunnel on ${exp_dns}:443 due to sibling/existing handler"
				rm -rf "$_ldir" 2>/dev/null || true
				return 3
			elif [ "$_arc" -ne 0 ]; then
				rm -rf "$_ldir" 2>/dev/null || true
				return 1
			fi
			_new_raw=$(cat "$_new" 2>/dev/null || true)
			if ts_serve_json_equal "$_raw" "$_new_raw"; then
				if [ -n "$exp_pid" ] && [ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" != "$exp_pid" ]; then
					rm -rf "$_ldir" 2>/dev/null || true
					return 2
				fi
				rm -rf "$_ldir" 2>/dev/null || true
				return 0
			fi
			# Re-check profile_id inside 412 loop immediately BEFORE POST (P1-11)
			if [ -n "$exp_pid" ] && [ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" != "$exp_pid" ]; then
				rm -rf "$_ldir" 2>/dev/null || true
				return 2
			fi
			_pcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -X POST -H "Content-Type: application/json" -H "If-Match: ${_etag}" --data-binary "@${_new}" -o "$TS_FUNNEL_LOG" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
			case "$_pcode" in
				200|204)
					# Immediately AFTER POST: verify profile_id AND readback serve-config match intended write!
					_mut_pid=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
					_vcode=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS -o "$_vbody" -w '%{http_code}' "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
					_post_pid2=$(ts_read_profile_id_lapi "$sock" "$ts_bin")
					if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ]; then
						ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
						_idrc=$?
						if [ "$_idrc" -eq 2 ] || { [ -n "$exp_pid" ] && { [ "$_mut_pid" != "$exp_pid" ] || [ "$_post_pid2" != "$exp_pid" ]; }; }; then
							logger -t doanduy_remote "WARN active Tailscale profile changed across enable POST (${exp_pid} -> ${_mut_pid}) — cleaning up safely"
							_clean_rc=0
							if [ -n "$_mut_pid" ] && [ "$_mut_pid" != "$exp_pid" ]; then
								_ts_cleanup_drifted_host_funnel "$sock" "$ts_bin" "$_mut_pid" "$exp_dns" || _clean_rc=1
							fi
							if [ -n "$exp_pid" ] && [ -n "$ts_bin" ]; then
								run_ts_bounded 5 "$ts_bin" switch "$exp_pid" >/dev/null 2>&1 || true
								if [ "$(ts_read_profile_id_lapi "$sock" "$ts_bin")" = "$exp_pid" ]; then
									_exp_cur=$(run_ts_bounded 5 curl --unix-socket "$sock" -sS "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
									if [ -n "$_exp_cur" ] && ! ts_serve_json_equal "$_exp_cur" "$_raw"; then
										ts_restore_serve_preimage_on_drift "$sock" "$_body" "$exp_pid" "$ts_bin" "$_mut_pid" "$exp_dns" "$_new" || _clean_rc=1
									fi
								fi
							fi
							rm -rf "$_ldir" 2>/dev/null || true
							[ "$_clean_rc" -eq 0 ] && return 2 || return 4
						elif [ "$_idrc" -ne 0 ]; then
							rm -rf "$_ldir" 2>/dev/null || true
							return "$_idrc"
						fi
					fi
					if [ "$_vcode" != "200" ] || ! ts_serve_json_equal "$(cat "$_vbody" 2>/dev/null || true)" "$_new_raw"; then
						logger -t doanduy_remote "WARN serve-config readback mismatch after enable POST on ${exp_pid} (possible round-trip switch)"
						continue
					fi
					rm -rf "$_ldir" 2>/dev/null || true
					return 0
					;;
				412)
					continue
					;;
				*)
					rm -rf "$_ldir" 2>/dev/null || true
					return 1
					;;
			esac
		done
		rm -rf "$_ldir" 2>/dev/null || true
		return 1
	fi
	# CLI fallback ONLY when LocalAPI socket is absent: fail closed unless sibling check positively passes AND identity stays pinned!
	[ -n "$exp_dns" ] && [ -n "$ts_bin" ] || return 1
	_cli_raw=$(run_ts_bounded 3 "$ts_bin" serve status --json 2>/dev/null || true)
	[ -z "$_cli_raw" ] && _cli_raw=$(run_ts_bounded 3 "$ts_bin" funnel status --json 2>/dev/null || true)
	[ -n "$_cli_raw" ] || return 1
	parse_funnel_status_json "$_cli_raw"
	_cprc=$?
	[ "$_cprc" -eq 0 ] || [ "$_cprc" -eq 2 ] || return 1
	add_luci_funnel_json "$_cli_raw" "$exp_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT" >/dev/null 2>&1
	_arc=$?
	if [ "$_arc" -eq 2 ] || [ "$_arc" -eq 3 ]; then
		return 3
	elif [ "$_arc" -ne 0 ]; then
		return 1
	fi
	if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ]; then
		ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns"
		_idrc=$?
		[ "$_idrc" -eq 0 ] || return "$_idrc"
	fi
	run_ts_bounded 10 "$ts_bin" funnel --bg "$DOANDUY_PUBLIC_PROXY_PORT" >"$TS_FUNNEL_LOG" 2>&1 || {
		run_ts_bounded 5 "$ts_bin" serve --bg "$DOANDUY_PUBLIC_PROXY_PORT" >"$TS_FUNNEL_LOG" 2>&1 || true
		run_ts_bounded 10 "$ts_bin" funnel --bg --https=443 "$DOANDUY_PUBLIC_PROXY_PORT" >>"$TS_FUNNEL_LOG" 2>&1 || true
	}
	if [ -n "$exp_pid" ] || [ -n "$exp_nk" ] || [ -n "$exp_nid" ] || [ -n "$exp_tn" ]; then
		ts_verify_pinned_identity "$ts_bin" "$exp_pid" "$exp_nk" "$exp_nid" "$exp_tn" "$exp_dns" || return $?
	fi
	return 0
	)
}

# N13: Verify EXACT intended LuCI Funnel endpoint (host:443, TCP["443"].HTTPS==true, Web[host:443].Handlers["/"].Proxy==127.0.0.1:80, AllowFunnel[host:443]==true)!
verify_funnel_endpoint_active() {
	local ts_bin="$1" exp_dns="${2:-}" exp_port="${3:-443}" exp_bport="${4:-$DOANDUY_PUBLIC_PROXY_PORT}" _raw="" sock=""
	[ -n "$exp_dns" ] || exp_dns=$(ts_status_json_bounded "$ts_bin" 2>/dev/null | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
	[ -n "$exp_dns" ] || return 1
	sock=$(find_ts_localapi_sock 2>/dev/null || true)
	if [ -n "$sock" ] && command -v curl >/dev/null 2>&1; then
		_raw=$(run_ts_bounded 3 curl --unix-socket "$sock" -sS "http://local-tailscaled.sock/localapi/v0/serve-config" 2>/dev/null || true)
	fi
	if [ -z "$_raw" ] && [ -n "$ts_bin" ]; then
		_raw=$(run_ts_bounded 3 "$ts_bin" funnel status --json 2>/dev/null || true)
		[ -z "$_raw" ] && _raw=$(run_ts_bounded 3 "$ts_bin" serve status --json 2>/dev/null || true)
	fi
	[ -n "$_raw" ] || return 1
	parse_funnel_status_json "$_raw"
	[ $? -eq 2 ] || return 1
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let raw = ARGV[0], host = lc(ARGV[1] || ""), port = ARGV[2] || "443", bport = ARGV[3] || "80";
			if (!host) exit(1);
			let hp = host + ":" + port;
			let d = null;
			try { d = json(raw); } catch(e) { exit(1); }
			if (type(d) != "object") exit(1);
			if (type(d.TCP) != "object" || type(d.TCP[port]) != "object" || d.TCP[port].HTTPS !== true) exit(1);
			for (let tk in keys(d.TCP)) {
				if (type(d.TCP[tk]) == "object" && length(keys(d.TCP[tk])) > 0) {
					if (tk != port || (d.TCP[tk].TCPForward != null && d.TCP[tk].TCPForward != "")) exit(1);
				}
			}
			if (type(d.AllowFunnel) != "object") exit(1);
			let af_ok = false;
			for (let k in keys(d.AllowFunnel)) {
				if (lc(k) == hp && d.AllowFunnel[k] === true) af_ok = true;
			}
			if (!af_ok) exit(1);
			if (type(d.Web) != "object") exit(1);
			let wobj = null;
			for (let k in keys(d.Web)) {
				if (lc(k) == hp) { wobj = d.Web[k]; break; }
			}
			if (type(wobj) != "object" || type(wobj.Handlers) != "object") exit(1);
			for (let hk in keys(wobj.Handlers)) {
				if (hk != "/") exit(1);
			}
			let h = wobj.Handlers["/"];
			if (type(h) != "object" || type(h.Proxy) != "string") exit(1);
			if (exists(h, "Path") && h.Path != "") exit(1);
			if (exists(h, "Text") && h.Text != "") exit(1);
			let p = h.Proxy;
			let pm = match(p, /^http:\/\/(127\.0\.0\.1|localhost|\[::1\])(?::([1-9][0-9]*))?\/?$/);
			if (!pm) exit(1);
			let actual_p = +(pm[2] || "80");
			if (actual_p != (+bport)) exit(1);
			exit(0);
		' "$_raw" "$exp_dns" "$exp_port" "$exp_bport" 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1; then
		lua - "$_raw" "$exp_dns" "$exp_port" "$exp_bport" 8>&- 9>&- 2>/dev/null << 'TS_VFE_LUA_EOF'
local raw, host, port, bport = arg[1] or "", (arg[2] or ""):lower(), arg[3] or "443", arg[4] or "80"
if host == "" then os.exit(1) end
local hp = host .. ":" .. port
local pos, len = 1, #raw
local OBJ_MT, ARR_MT, NULL = {}, {}, {}
local function ws() pos = raw:match("^[ \t\r\n]*()", pos) end
local function fail() os.exit(1) end
local function parse_str()
	if raw:sub(pos, pos) ~= '"' then fail() end
	pos = pos + 1
	local out = {}
	while pos <= len do
		local c = raw:sub(pos, pos)
		if c == '"' then pos = pos + 1; return table.concat(out) end
		if c == "\\" then
			pos = pos + 1
			local e = raw:sub(pos, pos)
			if e == '"' or e == "\\" or e == "/" then out[#out+1] = e; pos = pos + 1
			elseif e == "n" then out[#out+1] = "\n"; pos = pos + 1
			elseif e == "r" then out[#out+1] = "\r"; pos = pos + 1
			elseif e == "t" then out[#out+1] = "\t"; pos = pos + 1
			elseif e == "b" then out[#out+1] = "\b"; pos = pos + 1
			elseif e == "f" then out[#out+1] = "\f"; pos = pos + 1
			elseif e == "u" then
				local hex = raw:sub(pos + 1, pos + 4)
				if not hex:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then fail() end
				local cp = tonumber(hex, 16); pos = pos + 5
				out[#out+1] = (cp < 128) and string.char(cp) or "?"
			else fail() end
		else out[#out+1] = c; pos = pos + 1 end
	end
	fail()
end
local parse_val
parse_val = function()
	ws()
	local c = raw:sub(pos, pos)
	if c == "{" then
		pos = pos + 1; ws()
		local o = setmetatable({}, OBJ_MT)
		if raw:sub(pos, pos) == "}" then pos = pos + 1; return o end
		while true do
			ws(); local k = parse_str(); ws()
			if raw:sub(pos, pos) ~= ":" then fail() end
			pos = pos + 1; o[k] = parse_val(); ws()
			local s = raw:sub(pos, pos)
			if s == "," then pos = pos + 1 elseif s == "}" then pos = pos + 1; return o else fail() end
		end
	elseif c == "[" then
		pos = pos + 1; ws()
		local a = setmetatable({}, ARR_MT)
		if raw:sub(pos, pos) == "]" then pos = pos + 1; return a end
		while true do
			a[#a+1] = parse_val(); ws()
			local s = raw:sub(pos, pos)
			if s == "," then pos = pos + 1 elseif s == "]" then pos = pos + 1; return a else fail() end
		end
	elseif c == '"' then return parse_str()
	elseif raw:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
	elseif raw:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
	elseif raw:sub(pos, pos + 3) == "null" then pos = pos + 4; return NULL
	else
		local nstr = raw:match("^%-?[0-9]+%.?[0-9]*[eE]?[%+%-]?[0-9]*", pos)
		if not nstr then fail() end
		pos = pos + #nstr
		return tonumber(nstr) or fail()
	end
end
local function is_obj(v) return type(v) == "table" and getmetatable(v) == OBJ_MT end
local d = parse_val(); ws()
if pos <= len or not is_obj(d) then fail() end
if not is_obj(d.TCP) or not is_obj(d.TCP[port]) or d.TCP[port].HTTPS ~= true then fail() end
for tk, tv in pairs(d.TCP) do
	if is_obj(tv) and next(tv) ~= nil then
		if tk ~= port or (type(tv.TCPForward) == "string" and tv.TCPForward ~= "") then fail() end
	end
end
if not is_obj(d.AllowFunnel) then fail() end
local af_ok = false
for k, v in pairs(d.AllowFunnel) do if k:lower() == hp and v == true then af_ok = true end end
if not af_ok then fail() end
if not is_obj(d.Web) then fail() end
local wobj = nil
for k, v in pairs(d.Web) do if k:lower() == hp then wobj = v; break end end
if not is_obj(wobj) or not is_obj(wobj.Handlers) then fail() end
for hk in pairs(wobj.Handlers) do
	if hk ~= "/" then fail() end
end
local h = wobj.Handlers["/"]
if not is_obj(h) or type(h.Proxy) ~= "string" then fail() end
if (type(h.Path) == "string" and h.Path ~= "") or (type(h.Text) == "string" and h.Text ~= "") then fail() end
local function is_loopback_proxy(p, exp_bport)
	if type(p) ~= "string" then return false end
	local exp = tonumber(exp_bport)
	if not exp or exp < 1 or exp > 65535 then return false end
	local rest = p:match("^http://(.+)$")
	if not rest then return false end
	rest = rest:gsub("/$", "")
	local host, port_s
	if rest:sub(1, 1) == "[" then
		local h6, p6 = rest:match("^(%[[^%]]+%]):(%d+)$")
		if h6 then
			host, port_s = h6, p6
		else
			if rest:find(":", 1, true) and not rest:match("^%[[^%]]+%]$") then return false end
			host, port_s = rest, nil
		end
	else
		local h4, p4 = rest:match("^([^:]+):(%d+)$")
		if h4 then
			host, port_s = h4, p4
		else
			if rest:find(":", 1, true) then return false end
			host, port_s = rest, nil
		end
	end
	local hl = host:lower()
	if hl ~= "127.0.0.1" and hl ~= "localhost" and hl ~= "[::1]" then return false end
	local pn = 80
	if port_s ~= nil then
		if port_s:match("^0") then return false end
		pn = tonumber(port_s)
		if not pn then return false end
	end
	return pn == exp
end
if not is_loopback_proxy(h.Proxy, bport) then fail() end
os.exit(0)
TS_VFE_LUA_EOF
		return $?
	fi
	return 1
}

# Atomically claim the newest queued Vault Tailscale rotation item under TS_ROT_Q_LOCK (caller MUST already hold LOCK_FILE!)
# R8-06: Refuse claiming any queue item lacking matching published status & latest_req_id; P2-02: embed proc starttime in claim name!
claim_next_vault_rotation() {
	local _chosen_id="" _chosen_src="" _dst="" _rf="" _bn="" _rid="" _lat="" _my_st=""
	[ -d "$TS_ROT_QUEUE_DIR" ] || return 1
	exec 7>"$TS_ROT_Q_LOCK"
	if ! _flock_x_wait 7 5; then
		{ command exec 7>&-; } 2>/dev/null || true
		return 1
	fi
	_reap_dead_rot_claims_unlocked
	if [ ! -L "$TS_ROT_LATEST_FILE" ] && [ -f "$TS_ROT_LATEST_FILE" ]; then
		_lat=$(head -n1 "$TS_ROT_LATEST_FILE" 2>/dev/null | tr -d ' \r\n')
	fi
	if ts_rot_is_valid_id "$_lat" && [ ! -L "${TS_ROT_QUEUE_DIR}/${_lat}.json" ] && [ -f "${TS_ROT_QUEUE_DIR}/${_lat}.json" ] && \
	   ts_rot_has_valid_published_status_unlocked "$_lat"; then
		_chosen_id="$_lat"
		_chosen_src="${TS_ROT_QUEUE_DIR}/${_lat}.json"
	else
		# Clean up any unacknowledged orphan .json items lacking matching published status/latest_req_id (R8-06)
		for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
			[ -f "$_rf" ] && [ ! -L "$_rf" ] || continue
			_bn="${_rf##*/}"
			_rid="${_bn%.json}"
			if ! ts_rot_has_valid_published_status_unlocked "$_rid"; then
				rm -f "$_rf" 2>/dev/null || true
			fi
		done
		ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
	fi
	if [ -z "$_chosen_id" ]; then
		{ command exec 7>&-; } 2>/dev/null || true
		return 1
	fi
	_my_st=$(ts_proc_starttime "$$" || true)
	if [ -z "$_my_st" ]; then
		{ command exec 7>&-; } 2>/dev/null || true
		return 1
	fi
	# Supersede any older unclaimed queued items without touching active .claimed.* items!
	for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
		[ -e "$_rf" ] || continue
		[ "$_rf" = "$_chosen_src" ] && continue
		[ -f "$_rf" ] && [ ! -L "$_rf" ] || continue
		_bn="${_rf##*/}"
		_rid="${_bn%.json}"
		rm -f "$_rf" 2>/dev/null || true
		ts_rot_is_valid_id "$_rid" && _write_ts_rot_status_unlocked "superseded" "$_rid" "superseded_by_${_chosen_id}" || true
	done
	_dst="${TS_ROT_QUEUE_DIR}/${_chosen_id}.claimed.$$.${_my_st}"
	if mv "$_chosen_src" "$_dst" 2>/dev/null; then
		_write_ts_rot_status_unlocked "accepted" "$_chosen_id" "claimed" || true
		{ command exec 7>&-; } 2>/dev/null || true
		printf '%s|%s\n' "$_chosen_id" "$_dst"
		return 0
	fi
	{ command exec 7>&-; } 2>/dev/null || true
	return 1
}

# Pick up & execute any queued Vault Tailscale key rotation while already holding LOCK_FILE
process_pending_vault_rotation() {
	local _ran=0 _loops=0 _pair="" _rid="" _cpath=""
	while [ "$_loops" -lt 4 ]; do
		_loops=$((_loops + 1))
		_pair=$(claim_next_vault_rotation) || break
		_rid="${_pair%%|*}"
		_cpath="${_pair#*|}"
		_ran=1
		TS_SYNC_MODE=1 TS_ROT_CLAIMED_FILE="$_cpath" TS_ROT_REQ_ID="$_rid" cmd_up "" "keep" "1" "0" || true
		# Safety net: if cmd_up returned without releasing its own claim on an unexpected error path, finalize it durably now!
		if [ -f "$_cpath" ] && [ ! -L "$_cpath" ]; then
			(
				exec 7>"$TS_ROT_Q_LOCK"
				_flock_x_wait 7 5 || true
				if _write_ts_rot_status_unlocked "failed" "$_rid" "rotation_failed"; then
					rm -f "$_cpath" 2>/dev/null || true
					ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
				fi
			) 2>/dev/null || true
		fi
	done
	[ "$_ran" = "1" ] && return 0 || return 1
}

# Dedicated bounded background retry worker for queued Vault Tailscale rotations (P2-02)
# Zero missed wakeup protocol: startup acquires TS_ROT_Q_LOCK (FD 7) before non-blocking flock(FD 6); exit releases FD 6 WHILE holding FD 7!
cmd_drain_rot_queue() {
	mkdir -p "$TS_ROT_QUEUE_DIR" /var/run 2>/dev/null || true
	chmod 700 "$TS_ROT_QUEUE_DIR" 2>/dev/null || true
	exec 7>"$TS_ROT_Q_LOCK"
	_flock_x_wait 7 10 || { { command exec 7>&-; } 2>/dev/null || true; exit 0; }
	exec 6>"$TS_ROT_WORKER_LOCK"
	if ! flock -x -n 6 2>/dev/null; then
		# Active worker already holds FD 6 and has NOT entered its exit critical section under FD 7 yet — it will see any published item!
		{ command exec 6>&-; } 2>/dev/null || true
		{ command exec 7>&-; } 2>/dev/null || true
		exit 0
	fi
	{ command exec 7>&-; } 2>/dev/null || true
	exec 8>"$LOCK_FILE"
	local _attempt=0 _has_items=0 _mig_pending=0 _rf="" _bn="" _rid="" _reap_rc=0
	while :; do
		_has_items=0
		_mig_pending=0
		_reap_rc=0
		exec 7>"$TS_ROT_Q_LOCK"
		if _flock_x_wait 7 5; then
			_reap_dead_rot_claims_unlocked || _reap_rc=$?
			for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
				if [ -f "$_rf" ] && [ ! -L "$_rf" ]; then
					_bn="${_rf##*/}"
					_rid="${_bn%.json}"
					if ts_rot_has_valid_published_status_unlocked "$_rid"; then
						_has_items=1
						break
					else
						rm -f "$_rf" 2>/dev/null || true
						ts_fsync_strict "$TS_ROT_QUEUE_DIR" >/dev/null 2>&1 || true
					fi
				fi
			done
			if [ "$_reap_rc" -ne 0 ] || { [ -f "$TS_ROT_REQ_FILE" ] && [ ! -L "$TS_ROT_REQ_FILE" ]; }; then
				_mig_pending=1
			fi
			if [ "$_has_items" != "1" ] && [ "$_mig_pending" != "1" ]; then
				# Release worker singleton lock FD 6 WHILE holding TS_ROT_Q_LOCK (FD 7) so a concurrent publisher cannot miss wakeup!
				flock -u 6 2>/dev/null || true
				{ command exec 6>&-; } 2>/dev/null || true
				{ command exec 7>&-; } 2>/dev/null || true
				exit 0
			fi
		fi
		{ command exec 7>&-; } 2>/dev/null || true
		if [ "$_has_items" != "1" ] && [ "$_mig_pending" = "1" ]; then
			_attempt=$((_attempt + 1))
			if [ "$_attempt" -ge "$TS_ROT_MAX_ATTEMPTS" ]; then
				exec 7>"$TS_ROT_Q_LOCK"
				if _flock_x_wait 7 5; then
					flock -u 6 2>/dev/null || true
					{ command exec 6>&-; } 2>/dev/null || true
					{ command exec 7>&-; } 2>/dev/null || true
				fi
				exit 1
			fi
			sleep "$TS_ROT_RETRY_SLEEP"
			continue
		fi
		if flock -n 8 2>/dev/null; then
			_attempt=0
			process_pending_vault_rotation || true
			flock -u 8 2>/dev/null || true
		else
			_attempt=$((_attempt + 1))
			exec 7>"$TS_ROT_Q_LOCK"
			if _flock_x_wait 7 5; then
				if [ "$_attempt" -ge "$TS_ROT_MAX_ATTEMPTS" ]; then
					for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
						[ -f "$_rf" ] && [ ! -L "$_rf" ] || continue
						_bn="${_rf##*/}"
						_rid="${_bn%.json}"
						rm -f "$_rf" 2>/dev/null || true
						ts_rot_is_valid_id "$_rid" && _write_ts_rot_status_unlocked "failed" "$_rid" "lock_timeout_exhausted" || true
					done
					flock -u 6 2>/dev/null || true
					{ command exec 6>&-; } 2>/dev/null || true
					{ command exec 7>&-; } 2>/dev/null || true
					exit 1
				else
					for _rf in "${TS_ROT_QUEUE_DIR}"/rot_*.json; do
						[ -f "$_rf" ] && [ ! -L "$_rf" ] || continue
						_bn="${_rf##*/}"
						_rid="${_bn%.json}"
						ts_rot_is_valid_id "$_rid" && _write_ts_rot_status_unlocked "pending" "$_rid" "lock_busy_retry_${_attempt}_${TS_ROT_MAX_ATTEMPTS}" || true
					done
				fi
			fi
			{ command exec 7>&-; } 2>/dev/null || true
			sleep "$TS_ROT_RETRY_SLEEP"
		fi
	done
}

# Parse Tailscale serve/funnel --json strictly per ipn.ServeConfig schema with object-aware decoders (P1-01)!
# Supports ProxyProtocol, AcceptAppCaps, and preserves future handler fields while rejecting [] at object/map keys!
# Return 0 = valid ipn.ServeConfig JSON & Funnel OFF, 2 = valid JSON & Funnel ON, 1 = invalid/unknown schema JSON!
parse_funnel_status_json() {
	local _raw="$1" _af=""
	[ -n "$_raw" ] || return 1
	if command -v ucode >/dev/null 2>&1; then
		ucode -e '
			let d = null;
			try { d = json(ARGV[0]); } catch(e) { exit(1); }
			if (d == null) exit(0);
			if (type(d) != "object") exit(1);
			let serve_keys = { TCP: true, Web: true, AllowFunnel: true, Services: true, Foreground: true, ETag: true };
			let svc_keys = { TCP: true, Web: true, AllowFunnel: true, Services: true, Foreground: true, ETag: true, Tun: true };
			function check_cfg(cfg, is_svc, depth) {
				if (depth > 8 || type(cfg) != "object") return 1;
				let allowed = is_svc ? svc_keys : serve_keys;
				for (let k in keys(cfg)) {
					if (!allowed[k]) return 1;
				}
				let found_on = false;
				if (exists(cfg, "ETag") && cfg.ETag != null) {
					if (type(cfg.ETag) != "string") return 1;
				}
				if (is_svc && exists(cfg, "Tun") && cfg.Tun != null) {
					if (type(cfg.Tun) != "bool") return 1;
				}
				if (exists(cfg, "TCP")) {
					if (type(cfg.TCP) != "object") return 1;
					for (let pk in keys(cfg.TCP)) {
						if (!match(pk, /^[0-9]+$/) || +pk < 1 || +pk > 65535) return 1;
						let th = cfg.TCP[pk];
						if (type(th) != "object") return 1;
						if (exists(th, "HTTPS") && th.HTTPS != null && type(th.HTTPS) != "bool") return 1;
						if (exists(th, "HTTP") && th.HTTP != null && type(th.HTTP) != "bool") return 1;
						if (exists(th, "TCPForward") && th.TCPForward != null && type(th.TCPForward) != "string") return 1;
						if (exists(th, "TerminateTLS") && th.TerminateTLS != null && type(th.TerminateTLS) != "string") return 1;
						if (exists(th, "ProxyProtocol") && th.ProxyProtocol != null && (type(th.ProxyProtocol) != "int" || th.ProxyProtocol < 0)) return 1;
					}
				}
				if (exists(cfg, "Web")) {
					if (type(cfg.Web) != "object") return 1;
					for (let wk in keys(cfg.Web)) {
						if (length(wk) == 0) return 1;
						let wc = cfg.Web[wk];
						if (type(wc) != "object") return 1;
						if (exists(wc, "Handlers")) {
							if (type(wc.Handlers) != "object") return 1;
							for (let p in keys(wc.Handlers)) {
								if (length(p) == 0) return 1;
								let hv = wc.Handlers[p];
								if (type(hv) != "object") return 1;
								if (exists(hv, "Path") && hv.Path != null && type(hv.Path) != "string") return 1;
								if (exists(hv, "Proxy") && hv.Proxy != null && type(hv.Proxy) != "string") return 1;
								if (exists(hv, "Text") && hv.Text != null && type(hv.Text) != "string") return 1;
								if (exists(hv, "AcceptAppCaps") && hv.AcceptAppCaps != null) {
									if (type(hv.AcceptAppCaps) != "array") return 1;
									for (let ci = 0; ci < length(hv.AcceptAppCaps); ci++) {
										if (type(hv.AcceptAppCaps[ci]) != "string") return 1;
									}
								}
							}
						}
					}
				}
				if (exists(cfg, "AllowFunnel")) {
					if (type(cfg.AllowFunnel) != "object") return 1;
					for (let hk in keys(cfg.AllowFunnel)) {
						if (length(hk) == 0) return 1;
						let v = cfg.AllowFunnel[hk];
						if (type(v) != "bool") return 1;
						if (v == true) found_on = true;
					}
				}
				if (exists(cfg, "Services")) {
					if (type(cfg.Services) != "object") return 1;
					for (let sk in keys(cfg.Services)) {
						if (length(sk) == 0) return 1;
						let rc = check_cfg(cfg.Services[sk], true, depth + 1);
						if (rc == 1) return 1;
						if (rc == 2) found_on = true;
					}
				}
				if (exists(cfg, "Foreground")) {
					if (type(cfg.Foreground) != "object") return 1;
					for (let fk in keys(cfg.Foreground)) {
						if (length(fk) == 0) return 1;
						let rc = check_cfg(cfg.Foreground[fk], false, depth + 1);
						if (rc == 1) return 1;
						if (rc == 2) found_on = true;
					}
				}
				return found_on ? 2 : 0;
			}
			exit(check_cfg(d, false, 0));
		' "$_raw" 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1; then
		lua - "$_raw" 8>&- 9>&- 2>/dev/null << 'TS_FUNNEL_LUA_EOF'
-- Pure-Lua RFC-8259 object-aware JSON parser: distinguishes {} (OBJ_MT) from [] (ARR_MT) with zero cjson dependency (P1-01)!
local raw = arg[1] or ""
local pos, len = 1, #raw
local OBJ_MT, ARR_MT, NULL = {}, {}, {}
local function ws() pos = raw:match("^[ \t\r\n]*()", pos) end
local function fail() os.exit(1) end
local function parse_str()
	if raw:sub(pos, pos) ~= '"' then fail() end
	pos = pos + 1
	local out = {}
	while pos <= len do
		local c = raw:sub(pos, pos)
		if c == '"' then pos = pos + 1; return table.concat(out) end
		if c == "\\" then
			pos = pos + 1
			local e = raw:sub(pos, pos)
			if e == '"' or e == "\\" or e == "/" then out[#out+1] = e; pos = pos + 1
			elseif e == "b" then out[#out+1] = "\b"; pos = pos + 1
			elseif e == "f" then out[#out+1] = "\f"; pos = pos + 1
			elseif e == "n" then out[#out+1] = "\n"; pos = pos + 1
			elseif e == "r" then out[#out+1] = "\r"; pos = pos + 1
			elseif e == "t" then out[#out+1] = "\t"; pos = pos + 1
			elseif e == "u" then
				local hex = raw:sub(pos + 1, pos + 4)
				if not hex:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then fail() end
				local cp = tonumber(hex, 16); pos = pos + 5
				out[#out+1] = (cp < 128) and string.char(cp) or "?"
			else fail() end
		elseif string.byte(c) < 32 then fail()
		else out[#out+1] = c; pos = pos + 1 end
	end
	fail()
end
local parse_val
parse_val = function()
	ws()
	if pos > len then fail() end
	local c = raw:sub(pos, pos)
	if c == "{" then
		pos = pos + 1; ws()
		local o = setmetatable({}, OBJ_MT)
		if raw:sub(pos, pos) == "}" then pos = pos + 1; return o end
		while true do
			ws(); local k = parse_str(); ws()
			if raw:sub(pos, pos) ~= ":" then fail() end
			pos = pos + 1
			o[k] = parse_val()
			ws(); local s = raw:sub(pos, pos)
			if s == "," then pos = pos + 1
			elseif s == "}" then pos = pos + 1; return o
			else fail() end
		end
	elseif c == "[" then
		pos = pos + 1; ws()
		local a = setmetatable({}, ARR_MT)
		if raw:sub(pos, pos) == "]" then pos = pos + 1; return a end
		local i = 1
		while true do
			a[i] = parse_val(); i = i + 1
			ws(); local s = raw:sub(pos, pos)
			if s == "," then pos = pos + 1
			elseif s == "]" then pos = pos + 1; return a
			else fail() end
		end
	elseif c == '"' then return parse_str()
	elseif raw:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
	elseif raw:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
	elseif raw:sub(pos, pos + 3) == "null" then pos = pos + 4; return NULL
	else
		local nstr = raw:match("^%-?[0-9]+%.?[0-9]*[eE]?[%+%-]?[0-9]*", pos)
		if not nstr or (not nstr:match("^%-?0$") and not nstr:match("^%-?[1-9][0-9]*$") and not nstr:match("^%-?0%.[0-9]+$") and not nstr:match("^%-?[1-9][0-9]*%.[0-9]+$") and not nstr:match("^%-?0[eE][%+%-]?[0-9]+$") and not nstr:match("^%-?[1-9][0-9]*[eE][%+%-]?[0-9]+$") and not nstr:match("^%-?0%.[0-9]+[eE][%+%-]?[0-9]+$") and not nstr:match("^%-?[1-9][0-9]*%.[0-9]+[eE][%+%-]?[0-9]+$")) then fail() end
		pos = pos + #nstr
		local nv = tonumber(nstr)
		if not nv or nv ~= nv or nv == math.huge or nv == -math.huge then fail() end
		return nv
	end
end
local function is_obj(v) return type(v) == "table" and getmetatable(v) == OBJ_MT end
local function is_arr(v) return type(v) == "table" and getmetatable(v) == ARR_MT end
local d = parse_val()
ws()
if pos <= len then fail() end
if d == NULL then os.exit(0) end
if not is_obj(d) then fail() end
local serve_keys = { TCP=true, Web=true, AllowFunnel=true, Services=true, Foreground=true, ETag=true }
local svc_keys = { TCP=true, Web=true, AllowFunnel=true, Services=true, Foreground=true, ETag=true, Tun=true }
local function check_cfg(cfg, is_svc, depth)
	if depth > 8 or not is_obj(cfg) then return 1 end
	local allowed = is_svc and svc_keys or serve_keys
	for k in pairs(cfg) do if not allowed[k] then return 1 end end
	local found_on = false
	if cfg.ETag ~= nil and cfg.ETag ~= NULL and type(cfg.ETag) ~= "string" then return 1 end
	if is_svc and cfg.Tun ~= nil and cfg.Tun ~= NULL and type(cfg.Tun) ~= "boolean" then return 1 end
	if cfg.TCP ~= nil then
		if not is_obj(cfg.TCP) then return 1 end
		for pk, th in pairs(cfg.TCP) do
			local pn = tonumber(pk)
			if not pk:match("^[0-9]+$") or not pn or pn < 1 or pn > 65535 or not is_obj(th) then return 1 end
			if th.HTTPS ~= nil and th.HTTPS ~= NULL and type(th.HTTPS) ~= "boolean" then return 1 end
			if th.HTTP ~= nil and th.HTTP ~= NULL and type(th.HTTP) ~= "boolean" then return 1 end
			if th.TCPForward ~= nil and th.TCPForward ~= NULL and type(th.TCPForward) ~= "string" then return 1 end
			if th.TerminateTLS ~= nil and th.TerminateTLS ~= NULL and type(th.TerminateTLS) ~= "string" then return 1 end
			if th.ProxyProtocol ~= nil and th.ProxyProtocol ~= NULL and (type(th.ProxyProtocol) ~= "number" or th.ProxyProtocol < 0 or th.ProxyProtocol ~= math.floor(th.ProxyProtocol)) then return 1 end
		end
	end
	if cfg.Web ~= nil then
		if not is_obj(cfg.Web) then return 1 end
		for wk, wc in pairs(cfg.Web) do
			if wk == "" or not is_obj(wc) then return 1 end
			if wc.Handlers ~= nil then
				if not is_obj(wc.Handlers) then return 1 end
				for p, hv in pairs(wc.Handlers) do
					if p == "" or not is_obj(hv) then return 1 end
					if hv.Path ~= nil and hv.Path ~= NULL and type(hv.Path) ~= "string" then return 1 end
					if hv.Proxy ~= nil and hv.Proxy ~= NULL and type(hv.Proxy) ~= "string" then return 1 end
					if hv.Text ~= nil and hv.Text ~= NULL and type(hv.Text) ~= "string" then return 1 end
					if hv.AcceptAppCaps ~= nil and hv.AcceptAppCaps ~= NULL then
						if not is_arr(hv.AcceptAppCaps) then return 1 end
						for i = 1, #hv.AcceptAppCaps do
							if type(hv.AcceptAppCaps[i]) ~= "string" then return 1 end
						end
					end
				end
			end
		end
	end
	if cfg.AllowFunnel ~= nil then
		if not is_obj(cfg.AllowFunnel) then return 1 end
		for hk, v in pairs(cfg.AllowFunnel) do
			if hk == "" or type(v) ~= "boolean" then return 1 end
			if v == true then found_on = true end
		end
	end
	if cfg.Services ~= nil then
		if not is_obj(cfg.Services) then return 1 end
		for sk, sc in pairs(cfg.Services) do
			if sk == "" then return 1 end
			local rc = check_cfg(sc, true, depth + 1)
			if rc == 1 then return 1 end
			if rc == 2 then found_on = true end
		end
	end
	if cfg.Foreground ~= nil then
		if not is_obj(cfg.Foreground) then return 1 end
		for fk, fc in pairs(cfg.Foreground) do
			if fk == "" then return 1 end
			local rc = check_cfg(fc, false, depth + 1)
			if rc == 1 then return 1 end
			if rc == 2 then found_on = true end
		end
	end
	return found_on and 2 or 0
end
os.exit(check_cfg(d, false, 0))
TS_FUNNEL_LUA_EOF
		return $?
	fi
	if command -v jsonfilter >/dev/null 2>&1; then
		if printf '%s' "$_raw" | tr -d ' \t\r\n' | grep -qx 'null'; then
			return 0
		fi
		printf '%s' "$_raw" | jsonfilter -e '@' >/dev/null 2>&1 || return 1
		# Without a strict schema parser (ucode/lua), accept ONLY exact empty object {} as OFF!
		if printf '%s' "$_raw" | tr -d ' \t\r\n' | grep -qx '{}'; then
			return 0
		fi
		_af=$(printf '%s' "$_raw" | jsonfilter -e '$.AllowFunnel.*' -e '$.Foreground.*.AllowFunnel.*' -e '$.Services.*.AllowFunnel.*' 2>/dev/null || true)
		printf '%s\n' "$_af" | grep -qx 'true' && return 2
		return 1
	fi
	return 1
}

# Require POSITIVE parseable confirmation that Funnel is OFF (return 0=confirmed OFF, 2=still ON, 1=unknown/failed/empty!)
verify_funnel_disabled_positive() {
	local ts_bin="$1" _jf="" _jf_rc=1 _js="" _js_rc=1 _fst="" _fst_rc=1 _fst2="" _sst_rc=1 _prc=1
	_jf=$(run_ts_bounded 3 "$ts_bin" funnel status --json 2>/dev/null); _jf_rc=$?
	if [ "$_jf_rc" -eq 0 ]; then
		_prc=1
		parse_funnel_status_json "$_jf"; _prc=$?
		[ "$_prc" -eq 0 ] && return 0
		[ "$_prc" -eq 2 ] && return 2
	fi
	_js=$(run_ts_bounded 3 "$ts_bin" serve status --json 2>/dev/null); _js_rc=$?
	if [ "$_js_rc" -eq 0 ]; then
		_prc=1
		parse_funnel_status_json "$_js"; _prc=$?
		[ "$_prc" -eq 0 ] && return 0
		[ "$_prc" -eq 2 ] && return 2
	fi
	_fst=$(run_ts_bounded 3 "$ts_bin" funnel status 2>/dev/null); _fst_rc=$?
	_fst2=$(run_ts_bounded 3 "$ts_bin" serve status 2>/dev/null); _sst_rc=$?
	if [ "$_fst_rc" -eq 124 ] || [ "$_fst_rc" -eq 137 ] || [ "$_fst_rc" -eq 143 ] || \
	   [ "$_sst_rc" -eq 124 ] || [ "$_sst_rc" -eq 137 ] || [ "$_sst_rc" -eq 143 ]; then
		return 1
	fi
	if printf '%s\n%s\n' "$_fst" "$_fst2" | grep -qi "Funnel on"; then
		return 2
	fi
	if [ "$_fst_rc" -eq 0 ] && printf '%s' "$_fst" | grep -qiE 'No serve config|Not serving|Funnel is not enabled|Funnel off'; then
		return 0
	fi
	if [ "$_sst_rc" -eq 0 ] && printf '%s' "$_fst2" | grep -qiE 'No serve config|Not serving|Funnel is not enabled|Funnel off'; then
		return 0
	fi
	return 1
}

apply_pending_funnel_if_needed() {
	local ts_bin="$1" cur_st="${2:-}" _raw="" _tx_id="" _intent="" _handed_off="" _has_bak="" _rec_nonce="" _rec_estate="" _rec_boot="" _rec_dl="" _rec_pid="" _rec_nk="" _rec_nid="" _rec_tn="" _rec_dns="" _mk_name="" _vrc=0 _erc=0 _drc=0 _cur_boot="" _now_m=""
	[ -f "$TS_PENDING_FUNNEL" ] && [ ! -L "$TS_PENDING_FUNNEL" ] || return 0
	# Distinguish transient I/O read failure (preserve marker for retry!) from invalid/unhanded-off content!
	if ! _raw=$(cat "$TS_PENDING_FUNNEL" 2>/dev/null); then
		logger -t doanduy_remote "WARN transient I/O failure reading pending_funnel marker; keeping marker for retry"
		return 1
	fi
	_tx_id=$(printf '%s\n' "$_raw" | awk -F= '$1=="TX_ID"{print $2; exit}' | tr -d ' \r\n')
	_intent=$(printf '%s\n' "$_raw" | awk -F= '$1=="INTENT"{print $2; exit}' | tr -d ' \r\n')
	_handed_off=$(printf '%s\n' "$_raw" | awk -F= '$1=="HANDED_OFF"{print $2; exit}' | tr -d ' \r\n')
	_has_bak=$(printf '%s\n' "$_raw" | awk -F= '$1=="HAS_BAK"{print $2; exit}' | tr -d ' \r\n')
	_rec_nonce=$(printf '%s\n' "$_raw" | awk -F= '$1=="ENROLL_NONCE"{print $2; exit}' | tr -d ' \r\n')
	_rec_estate=$(printf '%s\n' "$_raw" | awk -F= '$1=="ENROLL_STATE"{print $2; exit}' | tr -d ' \r\n')
	_rec_boot=$(printf '%s\n' "$_raw" | awk -F= '$1=="BOOT_ID"{print $2; exit}' | tr -d ' \r\n')
	_rec_dl=$(printf '%s\n' "$_raw" | awk -F= '$1=="DEADLINE_MONO"{print $2; exit}' | tr -cd '0-9')
	_rec_pid=$(printf '%s\n' "$_raw" | awk -F= '$1=="PROFILE_ID"{print $2; exit}' | tr -d ' \r\n')
	_rec_nk=$(printf '%s\n' "$_raw" | awk -F= '$1=="NODE_KEY"{print $2; exit}' | tr -d ' \r\n')
	_rec_nid=$(printf '%s\n' "$_raw" | awk -F= '$1=="NODE_ID"{print $2; exit}' | tr -d ' \r\n')
	_rec_tn=$(printf '%s\n' "$_raw" | awk -F= '$1=="TAILNET"{print $2; exit}' | tr -d ' \r\n')
	_rec_dns=$(printf '%s\n' "$_raw" | awk -F= '$1=="DNS_NAME"{print $2; exit}' | tr -d ' \r\n')
	# Sanitize any legacy placeholder zero node key/ID so it never poisons comparison (P1-11)!
	ts_is_valid_node_key "$_rec_nk" || _rec_nk=""
	ts_is_valid_node_id "$_rec_nid" || _rec_nid=""
	# Grok A6: Enforce monotonic (/proc/uptime + boot_id) deadline on pending enrollment Funnel intent!
	_cur_boot=$(ts_boot_id)
	if [ -n "$_rec_boot" ] && [ -n "$_cur_boot" ] && [ "$_rec_boot" != "$_cur_boot" ]; then
		logger -t doanduy_remote "INFO retiring expired pending_funnel marker (${_tx_id:-none}): boot_id changed"
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		sync_path_best_effort "$TS_PRIV_ROOT"
		return 0
	fi
	if [ -n "$_rec_dl" ]; then
		_now_m=$(ts_mono_uptime)
		if [ "$_now_m" -gt "$_rec_dl" ] 2>/dev/null; then
			logger -t doanduy_remote "INFO retiring expired pending_funnel marker (${_tx_id:-none}): monotonic deadline passed"
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		fi
	fi
	# Require completed enrollment handoff + valid tx ID + enrollment nonce + either pinned identity or explicit ENROLLMENT_PENDING!
	if [ "$_handed_off" != "1" ] || ! printf '%s' "$_tx_id" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || [ -z "$_rec_nonce" ] || \
	   { [ "$_rec_estate" != "ENROLLMENT_PENDING" ] && [ -z "$_rec_pid" ] && { [ -z "$_rec_nk" ] || [ -z "$_rec_nid" ]; }; }; then
		logger -t doanduy_remote "INFO retiring unhanded-off/unbound pending_funnel marker (tx=${_tx_id:-none}, handed_off=${_handed_off:-none})"
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		sync_path_best_effort "$TS_PRIV_ROOT"
		return 0
	fi
	if [ -f "$TS_PENDING_MARKER" ] && [ ! -L "$TS_PENDING_MARKER" ]; then
		_mk_name=$(head -n1 "$TS_PENDING_MARKER" 2>/dev/null | tr -d ' \r\n')
		if [ -n "$_mk_name" ] && [ "$_mk_name" != "$_tx_id" ]; then
			logger -t doanduy_remote "INFO retiring stale pending_funnel marker (${_tx_id} != active pending ${_mk_name})"
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		fi
	elif [ "$_has_bak" = "1" ]; then
		logger -t doanduy_remote "INFO retiring orphaned pending_funnel marker (${_tx_id}: required pending_bak missing)"
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		sync_path_best_effort "$TS_PRIV_ROOT"
		return 0
	fi
	[ -z "$cur_st" ] && cur_st=$(ts_status_json_bounded "$ts_bin" || true)
	ts_verify_pinned_identity "$ts_bin" "$_rec_pid" "$_rec_nk" "$_rec_nid" "$_rec_tn" "$_rec_dns" "$cur_st"
	_vrc=$?
	if [ "$_vrc" -eq 2 ]; then
		logger -t doanduy_remote "INFO retiring pending_funnel marker (${_tx_id}): active Tailscale profile changed"
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		sync_path_best_effort "$TS_PRIV_ROOT"
		return 0
	elif [ "$_vrc" -ne 0 ]; then
		logger -t doanduy_remote "WARN pending_funnel identity verification incomplete for ${_tx_id}; deferring retry"
		return 1
	fi
	local _live_pid="" _live_nk="" _live_nid="" _live_tn="" _live_dns=""
	_live_pid=$(ts_read_profile_id "$ts_bin" "")
	_live_nk=$(printf '%s' "$cur_st" | jsonfilter -e '$.Self.PublicKey' 2>/dev/null | tr -d ' \r\n\t')
	ts_is_valid_node_key "$_live_nk" || _live_nk=""
	_live_nid=$(printf '%s' "$cur_st" | jsonfilter -e '$.Self.ID' 2>/dev/null | tr -d ' \r\n\t')
	ts_is_valid_node_id "$_live_nid" || _live_nid=""
	_live_tn=$(printf '%s' "$cur_st" | jsonfilter -e '$.CurrentTailnet.Name' 2>/dev/null | tr -d ' \r\n\t')
	_live_dns=$(printf '%s' "$cur_st" | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//' | tr -d ' \r\n\t')
	# Merge & durably pin full live identity fields into pending_funnel BEFORE attempting Funnel mutation so retries stay bound to THIS profile & node!
	local _pin_pid="${_rec_pid:-$_live_pid}" _pin_nk="${_rec_nk:-$_live_nk}" _pin_nid="${_rec_nid:-$_live_nid}" _pin_tn="${_rec_tn:-$_live_tn}" _pin_dns="${_rec_dns:-$_live_dns}"
	if [ -z "$_pin_pid" ] && { [ -z "$_pin_nk" ] || [ -z "$_pin_nid" ]; }; then
		logger -t doanduy_remote "WARN cannot verify active Tailscale profile/node identity for pending_funnel ${_tx_id}; refusing to apply"
		return 1
	fi
	if [ "$_pin_pid" != "$_rec_pid" ] || [ "$_pin_nk" != "$_rec_nk" ] || [ "$_pin_nid" != "$_rec_nid" ] || [ "$_pin_tn" != "$_rec_tn" ] || [ "$_pin_dns" != "$_rec_dns" ] || [ "$_rec_estate" = "ENROLLMENT_PENDING" ]; then
		write_pending_funnel_marker "$_tx_id" "$_intent" "1" "${_has_bak:-0}" "$_pin_pid" "$_pin_nk" "$_pin_nid" "$_pin_tn" "$_pin_dns" "$_rec_nonce" "PINNED" "$_rec_dl" "$_rec_boot" || return 1
	fi
	if [ "$_intent" = "1" ]; then
		if ! has_root_password; then
			logger -t doanduy_remote "WARN pending Funnel skipped after browser login: root password not set"
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		fi
		if ! ensure_public_proxy; then
			logger -t doanduy_remote "WARN pending Funnel deferred (${_tx_id}): failed to start loopback public_proxy on 127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT}"
			return 1
		fi
		enable_funnel_targeted "$ts_bin" "$_pin_dns" "$_pin_pid" "$_pin_nk" "$_pin_nid" "$_pin_tn"
		_erc=$?
		if [ "$_erc" -eq 2 ]; then
			logger -t doanduy_remote "INFO retiring pending_funnel marker (${_tx_id}): active Tailscale profile changed at mutation boundary"
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		elif [ "$_erc" -eq 3 ]; then
			logger -t doanduy_remote "WARN retiring pending_funnel marker (${_tx_id}): funnel_blocked_sibling on ${_pin_dns}:443"
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		elif [ "$_erc" -eq 4 ]; then
			logger -t doanduy_remote "ERROR pending Funnel hit profile drift and rollback failed (${_tx_id}); keeping marker"
			return 1
		elif [ "$_erc" -eq 0 ] && verify_funnel_endpoint_active "$ts_bin" "$_pin_dns" 443 "$DOANDUY_PUBLIC_PROXY_PORT"; then
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		fi
		logger -t doanduy_remote "WARN pending Funnel enable verification failed after browser login; keeping pending_funnel marker"
		return 1
	elif [ "$_intent" = "0" ]; then
		if verify_funnel_disabled_positive "$ts_bin"; then
			stop_public_proxy_if_unused >/dev/null 2>&1 || true
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		fi
		disable_funnel_targeted "$ts_bin" "$_pin_pid" "$_pin_nk" "$_pin_nid" "$_pin_tn" "$_pin_dns"
		_drc=$?
		if [ "$_drc" -eq 2 ]; then
			logger -t doanduy_remote "INFO retiring pending_funnel marker (${_tx_id}): active Tailscale profile changed at disable boundary"
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		elif [ "$_drc" -eq 4 ]; then
			logger -t doanduy_remote "ERROR pending Funnel disable hit profile drift and rollback failed (${_tx_id}); keeping marker"
			return 1
		elif [ "$_drc" -eq 0 ] && verify_funnel_disabled_positive "$ts_bin"; then
			stop_public_proxy_if_unused >/dev/null 2>&1 || true
			rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
			sync_path_best_effort "$TS_PRIV_ROOT"
			return 0
		fi
		logger -t doanduy_remote "WARN pending Funnel disable verification failed after browser login; keeping pending_funnel marker"
		return 1
	fi
	rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
	sync_path_best_effort "$TS_PRIV_ROOT"
	return 0
}

cmd_retire_pending() {
	# Always recover interrupted tx, reclaim staging orphans, reconcile serve repairs, and pick up any queued Vault rotation under lock!
	recover_interrupted_ts_tx || exit 0
	reclaim_staging_orphans || true
	process_pending_vault_rotation || true
	local ts_bin="" cur_st="" cur_ip="" cur_be=""
	ts_bin=$(find_ts_bin) || exit 0
	pidof tailscaled >/dev/null 2>&1 || exit 0
	ts_reconcile_serve_repairs "$ts_bin" || true
	cur_st=$(ts_status_json_bounded "$ts_bin" || true)
	cur_be=$(printf '%s' "$cur_st" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
	[ "$cur_be" = "Running" ] || exit 0
	cur_ip=$(printf '%s' "$cur_st" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
	[ -n "$cur_ip" ] || exit 0
	if [ -f /tmp/.ts_auth_url ] || [ -e "$TS_PENDING_MARKER" ] || [ -f "$TS_PENDING_FUNNEL" ]; then
		if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
			rm -f "$TS_DIS_FLAG" 2>/dev/null || true
			sync_path_best_effort /etc/config
			sync
		fi
		enable_tailscale_verified || true
		printf '%s\n' "$cur_ip" > /etc/config/tailscale_ip 2>/dev/null || true
		apply_pending_funnel_if_needed "$ts_bin" "$cur_st" || true
	fi
	# Retain pending_bak until TS_PENDING_FUNNEL reaches a terminal state (applied or retired)!
	if [ ! -e "$TS_PENDING_FUNNEL" ]; then
		retire_pending_ts_bak || true
	fi
	rm -f /tmp/.ts_auth_url 2>/dev/null
}

cmd_switch_profile() {
	local _target="${1:-}" ts_bin=""
	[ -n "$_target" ] || return 1
	ts_bin=$(find_ts_bin) || return 1
	(
		exec 5>"$TS_PROFILE_LOCK" 2>/dev/null || true
		command -v flock >/dev/null 2>&1 && { flock -x 5 2>/dev/null || exit 1; }
		rm -f "$TS_PENDING_FUNNEL" 2>/dev/null || true
		sync_path_best_effort "$TS_PRIV_ROOT"
		run_ts_bounded 10 "$ts_bin" switch "$_target"
	)
}

resolve_uhttpd_all_ports() {
	local raw="" tok="" p="" h="" seen=" 80 " out="80"
	raw=$(uci -q show uhttpd 2>/dev/null | sed -n 's/.*\.listen_https\?=//p' | tr -d "'\"")
	for tok in $raw; do
		case "$tok" in
			\[*\]:*) p="${tok##*:}" ;;
			*:*) p="${tok##*:}" ;;
			*) p="$tok" ;;
		esac
		case "$p" in ''|*[!0-9]*) continue ;; esac
		[ "$p" -ge 1 ] && [ "$p" -le 65535 ] || continue
		case "$seen" in
			*" $p "*) ;;
			*) seen="${seen}${p} "; out="${out} ${p}" ;;
		esac
	done
	printf '%s' "$out"
}

resolve_uhttpd_loopback_port() {
	local raw="" tok="" p="" h="" found=""
	raw=$(uci -q get uhttpd.main.listen_http 2>/dev/null || true)
	for tok in $raw; do
		case "$tok" in
			\[*\]:*) continue ;;
			*:*) h="${tok%:*}"; p="${tok##*:}" ;;
			*) h="0.0.0.0"; p="$tok" ;;
		esac
		case "$p" in ''|*[!0-9]*) continue ;; esac
		[ "$p" -ge 1 ] && [ "$p" -le 65535 ] || continue
		case "$h" in
			127.0.0.1) printf '%s' "$p"; return 0 ;;
			""|0.0.0.0) [ -z "$found" ] && found="$p" ;;
		esac
	done
	printf '%s' "${found:-80}"
}

_proxy_tcp_ready() {
	local port="$1"
	command -v lua >/dev/null 2>&1 || return 1
	lua - "$port" 8>&- 9>&- 2>/dev/null << 'EOF_PRX_CHK'
local n = require("nixio")
local port = tonumber(arg[1]) or 8088
local s = n.socket("inet", "stream")
if not s then os.exit(1) end
s:setblocking(false)
local ok = s:connect("127.0.0.1", port)
if not ok then
	local fds = {{ fd = s, events = n.poll_flags("out") }}
	local rc = n.poll(fds, 200)
	if not rc or rc <= 0 or (fds[1].revents or 0) <= 0 or s:getopt("socket", "error") ~= 0 then
		s:close(); os.exit(1)
	end
end
s:close()
os.exit(0)
EOF_PRX_CHK
}

_proxy_pid_owns_port() {
	local pid="$1" port="$2" _inodes="" _fd="" _lnk="" _ino=""
	case "$pid:$port" in *[!0-9:]*|:*|*:|*:*:*) return 1 ;; esac
	[ -r /proc/net/tcp ] && [ -d "/proc/${pid}/fd" ] || return 0
	_inodes=$(awk -v p="$port" '
		NR > 1 && $4 == "0A" {
			hexp = sprintf("%04X", p + 0)
			loc = toupper($2)
			if (loc == ("0100007F:" hexp) || loc == ("7F000001:" hexp)) print $10
		}
	' /proc/net/tcp 2>/dev/null || true)
	[ -n "$_inodes" ] || return 1
	for _fd in "/proc/${pid}/fd"/*; do
		[ -L "$_fd" ] || continue
		_lnk=$(readlink "$_fd" 2>/dev/null || true)
		case "$_lnk" in
			socket:\[*\]*)
				_ino="${_lnk#socket:[}"
				_ino="${_ino%%]*}"
				for _w in $_inodes; do
					[ "$_ino" = "$_w" ] && return 0
				done
				;;
		esac
	done
	return 1
}

ensure_public_proxy() {
	local port="${1:-$DOANDUY_PUBLIC_PROXY_PORT}" up_port="" _ppid="" _pst="" _pport="" _pcmd="" _i=0
	case "$port" in ''|*[!0-9]*) return 1 ;; esac
	[ "$port" -ge 1 ] && [ "$port" -le 65535 ] && [ "$port" != "80" ] || return 1
	up_port=$(resolve_uhttpd_loopback_port)
	if [ -f "$TS_PUBLIC_PROXY_PID" ] && [ ! -L "$TS_PUBLIC_PROXY_PID" ]; then
		_ppid=$(awk -F: '{print $1}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
		_pst=$(awk -F: '{print $2}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
		_pport=$(awk -F: '{print $3}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
		[ -r "/proc/${_ppid}/cmdline" ] && _pcmd=$(tr '\000' ' ' < "/proc/${_ppid}/cmdline" 2>/dev/null || true)
		if [ -n "$_ppid" ] && [ -n "$_pst" ] && [ "$_pport" = "$port" ] && \
		   ts_proc_alive_identity "$_ppid" "$_pst" && printf '%s' "$_pcmd" | grep -q 'public_proxy' && \
		   _proxy_pid_owns_port "$_ppid" "$port" && _proxy_tcp_ready "$port"; then
			return 0
		fi
		[ -n "$_ppid" ] && [ -n "$_pst" ] && ts_proc_alive_identity "$_ppid" "$_pst" && printf '%s' "$_pcmd" | grep -q 'public_proxy' && kill -TERM "$_ppid" 2>/dev/null || true
		rm -f "$TS_PUBLIC_PROXY_PID" 2>/dev/null || true
	fi
	if _proxy_tcp_ready "$port"; then
		logger -t doanduy_remote "WARN refusing public Funnel: unverified foreign listener already bound to 127.0.0.1:${port}"
		return 1
	fi
	(
		{ command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
		exec "$0" public_proxy "$port" "$up_port" </dev/null >/dev/null 2>&1
	) &
	while [ "$_i" -lt 25 ]; do
		if [ -f "$TS_PUBLIC_PROXY_PID" ] && [ ! -L "$TS_PUBLIC_PROXY_PID" ]; then
			_ppid=$(awk -F: '{print $1}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
			_pst=$(awk -F: '{print $2}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
			_pport=$(awk -F: '{print $3}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
			[ -r "/proc/${_ppid}/cmdline" ] && _pcmd=$(tr '\000' ' ' < "/proc/${_ppid}/cmdline" 2>/dev/null || true)
			if [ -n "$_ppid" ] && [ -n "$_pst" ] && [ "$_pport" = "$port" ] && \
			   ts_proc_alive_identity "$_ppid" "$_pst" && printf '%s' "$_pcmd" | grep -q 'public_proxy' && \
			   _proxy_pid_owns_port "$_ppid" "$port" && _proxy_tcp_ready "$port"; then
				return 0
			fi
		fi
		usleep 100000 2>/dev/null || sleep 1
		_i=$((_i + 1))
	done
	return 1
}

stop_public_proxy_if_unused() {
	local ts_bin="" _ppid="" _pst=""
	if [ -f /tmp/remote_web.state ] || [ -f "${DOANDUY_RUN_DIR:-/var/run/doanduy}/remote_web/remote_web.state" ]; then
		return 0
	fi
	ts_bin=$(find_ts_bin 2>/dev/null || true)
	if [ -n "$ts_bin" ] && pidof tailscaled >/dev/null 2>&1; then
		if run_ts_bounded 2 "$ts_bin" funnel status 2>/dev/null | grep -qi "Funnel on"; then
			return 0
		fi
	fi
	if [ -f "$TS_PUBLIC_PROXY_PID" ] && [ ! -L "$TS_PUBLIC_PROXY_PID" ]; then
		_ppid=$(awk -F: '{print $1}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
		_pst=$(awk -F: '{print $2}' "$TS_PUBLIC_PROXY_PID" 2>/dev/null | tr -cd '0-9')
		if [ -n "$_ppid" ] && [ -n "$_pst" ] && ts_proc_alive_identity "$_ppid" "$_pst"; then
			kill -TERM "$_ppid" 2>/dev/null || true
		fi
		rm -f "$TS_PUBLIC_PROXY_PID" 2>/dev/null || true
	fi
	return 0
}

# Grok A1: Dedicated loopback-only reverse proxy (127.0.0.1:8088) enforcing Host/Origin checks,
# restricted LuCI path allowlist, and /ubus JSON-RPC ACL (blocks doanduy.vault, doanduy.smarthome, file, uci writes, password/flash).
cmd_public_proxy() {
	local listen_port="${1:-$DOANDUY_PUBLIC_PROXY_PORT}" up_port="${2:-}" _my_st=""
	[ -n "$up_port" ] || up_port=$(resolve_uhttpd_loopback_port)
	command -v lua >/dev/null 2>&1 || return 1
	_my_st=$(ts_proc_starttime "$$" 2>/dev/null || echo "")
	exec lua - "$listen_port" "$up_port" "$TS_PUBLIC_PROXY_PID" "$_my_st" 8>&- 9>&- << 'EOF_PUBLIC_PROXY'
local n = require("nixio")
local ok_cj, cjson = pcall(require, "cjson")
if not ok_cj then os.exit(1) end
local lport = tonumber(arg[1]) or 8088
local uport = tonumber(arg[2]) or 80
local pid_file = arg[3] or ""
local my_st = arg[4] or ""

local srv = n.socket("inet", "stream")
if not srv then os.exit(1) end
pcall(function() srv:setsockopt("socket", "reuseaddr", 1) end)
if not srv:bind("127.0.0.1", lport) then srv:close(); os.exit(1) end
if not srv:listen(16) then srv:close(); os.exit(1) end
if pid_file ~= "" and my_st ~= "" then
	local my_pid = tostring(n.getpid and n.getpid() or "")
	if my_pid ~= "" then
		local tmp = pid_file .. ".tmp." .. my_pid
		pcall(function() n.fs.unlink(tmp) end)
		local pf = n.open(tmp, n.open_flags("wronly", "creat", "excl"), "0644")
		if pf then
			pf:write(string.format("%s:%s:%d\n", my_pid, my_st, lport))
			pf:close()
			if not (n.fs.rename or os.rename)(tmp, pid_file) then
				pcall(function() n.fs.unlink(tmp) end)
				srv:close(); os.exit(1)
			end
		else
			srv:close(); os.exit(1)
		end
	end
end

local function send_err(c, code, reason, body)
	local b = body or (tostring(code) .. " " .. reason .. "\n")
	local resp = string.format(
		"HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n%s",
		code, reason, #b, b
	)
	pcall(function()
		local sent = 0
		while sent < #resp do
			local w = c:send(resp:sub(sent + 1))
			if not w or w <= 0 then break end
			sent = sent + w
		end
	end)
end

local function recv_exact(c, initial, need, timeout_ms)
	local buf = initial or ""
	local t0 = os.time()
	while #buf < need do
		if (os.time() - t0) * 1000 > (timeout_ms or 5000) then return nil end
		local rc = n.poll({{ fd = c, events = n.poll_flags("in") }}, 1000)
		if not rc or rc <= 0 then return nil end
		local ch = c:recv(math.min(8192, need - #buf))
		if not ch or ch == "" then return nil end
		buf = buf .. ch
	end
	return buf:sub(1, need)
end

local BLOCKED_OBJECTS = {
	["doanduy.vault"] = true,
	["doanduy.smarthome"] = true,
	["doanduy.ota"] = true,
	["doanduy.profile"] = true,
	["doanduy.cctv"] = true,
	["doanduy.rf"] = true,
	["doanduy.sim"] = true,
	["luci.sms-status"] = true,
	["modem_ctrl"] = true,
	["file"] = true,
}
local BLOCKED_UCI_METHODS = {
	set = true, add = true, delete = true, commit = true, apply = true, revert = true, rename = true, order = true,
}
local SENSITIVE_UCI_PKGS = {
	camera = true, cctv_bot = true, doanduy_vault = true, dropbear = true, uhttpd = true, rpcd = true,
	wireless = true, network = true, doanduy_mesh = true, passwall = true, passwall2 = true,
	shadowsocksr = true, openclash = true, mihomo = true, doanduy_mwan = true, doanduy_ota = true,
}
local BLOCKED_REMOTE_METHODS = {
	tailscaleUp = true, tailscaleDown = true, toggleWanPort = true, startTunnel = true, stopTunnel = true,
}

local function rpc_item_allowed(item)
	if type(item) ~= "table" then return false end
	if item.method ~= "call" then return false end
	local p = item.params
	if type(p) ~= "table" or #p < 3 then return false end
	local obj = tostring(p[2] or "")
	local meth = tostring(p[3] or "")
	local args = type(p[4]) == "table" and p[4] or {}
	if BLOCKED_OBJECTS[obj] then return false end
	if obj == "uci" then
		if BLOCKED_UCI_METHODS[meth] then return false end
		local cfg = tostring(args.config or "")
		if cfg == "" or SENSITIVE_UCI_PKGS[cfg] then return false end
	elseif obj == "luci" then
		if meth == "setPassword" or meth == "setInitAction" or meth == "getInitList" then return false end
	elseif obj == "system" then
		if meth == "reboot" or meth == "sysupgrade" or meth == "watchdog" then return false end
	elseif obj == "doanduy.remote" then
		if BLOCKED_REMOTE_METHODS[meth] then return false end
	end
	return true
end

local function ubus_body_allowed(body)
	if not body or body == "" or #body > 262144 then return false end
	local ok, dec = pcall(cjson.decode, body)
	if not ok or type(dec) ~= "table" then return false end
	if dec[1] ~= nil then
		for i = 1, #dec do
			if not rpc_item_allowed(dec[i]) then return false end
		end
		return #dec > 0
	end
	return rpc_item_allowed(dec)
end

local function pct_decode_ascii(s)
	return (tostring(s or "")):gsub("%%(%x%x)", function(h)
		local b = tonumber(h, 16)
		if b == 0 then return "\0" end
		return string.char(b)
	end)
end

local function path_allowed(method, raw_target)
	local path = (raw_target or ""):match("^([^?]+)") or ""
	local dec = pct_decode_ascii(path)
	if dec:find("\0", 1, true) or dec:match("[%c]") then return false end
	local norm = dec:gsub("/+", "/"):lower()
	local raw_low = path:lower()
	if raw_low:find("..", 1, true) or raw_low:find("%2e", 1, true) or norm:find("..", 1, true) then return false end
	if path == "/" or path == "/favicon.ico" then
		return (method == "GET" or method == "HEAD")
	end
	if path:sub(1, 13) == "/luci-static/" then
		return (method == "GET" or method == "HEAD")
	end
	if path == "/ubus" or path == "/ubus/" then
		return (method == "POST")
	end
	if norm == "/cgi-bin/luci" or norm:sub(1, 14) == "/cgi-bin/luci/" then
		if norm:find("/admin/system/flash", 1, true)
		   or norm:find("/admin/system/admin", 1, true)
		   or norm:find("/admin/system/crontab", 1, true)
		   or norm:find("/admin/system/startup", 1, true)
		   or norm:find("/admin/services/doanduy/vault", 1, true)
		   or norm:find("/admin/services/doanduy/smarthome", 1, true) then
			return false
		end
		return (method == "GET" or method == "HEAD" or method == "POST")
	end
	return false
end

local function handle_client(c)
	c:setblocking(true)
	local raw = ""
	local hdr_end = nil
	local t0 = os.time()
	while #raw < 32768 do
		if (os.time() - t0) > 5 then c:close(); return end
		local rc = n.poll({{ fd = c, events = n.poll_flags("in") }}, 2000)
		if not rc or rc <= 0 then break end
		local ch = c:recv(4096)
		if not ch or ch == "" then break end
		raw = raw .. ch
		hdr_end = raw:find("\r\n\r\n", 1, true)
		if hdr_end then break end
	end
	if not hdr_end then send_err(c, 400, "Bad Request"); c:close(); return end
	local hdr_blk = raw:sub(1, hdr_end - 1)
	local rest = raw:sub(hdr_end + 4)
	local req_line = hdr_blk:match("^([^\r\n]+)") or ""
	local method, target, ver = req_line:match("^(%u+)%s+(%S+)%s+HTTP/(1%.[01])$")
	if not method or not target or not path_allowed(method, target) then
		send_err(c, 403, "Forbidden", '{"error":"forbidden_path"}\n'); c:close(); return
	end

	local host_hdr, origin_hdr, cl_val, has_te, has_cl = nil, nil, 0, false, false
	local fwd_hdrs = {}
	local first = true
	for line in hdr_blk:gmatch("[^\r\n]+") do
		if first then first = false
		else
			local k, v = line:match("^([^:]+):(.*)$")
			if not k then send_err(c, 400, "Bad Request"); c:close(); return end
			local kl = k:lower():gsub("^%s+", ""):gsub("%s+$", "")
			local vl = v:gsub("^%s+", ""):gsub("%s+$", "")
			if kl == "host" then host_hdr = vl; fwd_hdrs[#fwd_hdrs+1] = "Host: " .. vl
			elseif kl == "origin" then origin_hdr = vl; fwd_hdrs[#fwd_hdrs+1] = "Origin: " .. vl
			elseif kl == "transfer-encoding" then has_te = true
			elseif kl == "content-length" then
				if has_cl or not vl:match("^%d+$") then send_err(c, 400, "Bad Request"); c:close(); return end
				has_cl = true
				cl_val = tonumber(vl)
			elseif kl ~= "connection" and kl ~= "proxy-connection" and kl ~= "keep-alive" and kl ~= "x-forwarded-for" then
				fwd_hdrs[#fwd_hdrs+1] = k .. ": " .. vl
			end
		end
	end
	if has_te or not host_hdr or host_hdr == "" or cl_val > 262144 then
		send_err(c, 403, "Forbidden", '{"error":"invalid_headers"}\n'); c:close(); return
	end
	if (method == "POST" or method == "PUT" or method == "DELETE") and origin_hdr and origin_hdr ~= "" then
		local o_host = origin_hdr:match("^https?://([^/]+)")
		if not o_host or o_host:lower() ~= host_hdr:lower() then
			send_err(c, 403, "Forbidden", '{"error":"origin_mismatch"}\n'); c:close(); return
		end
	end

	local body = ""
	if cl_val > 0 then
		body = (#rest >= cl_val) and rest:sub(1, cl_val) or recv_exact(c, rest, cl_val, 8000)
		if not body or #body ~= cl_val then
			send_err(c, 400, "Bad Request"); c:close(); return
		end
	end
	local path_only = target:match("^([^?]+)") or ""
	if path_only == "/ubus" or path_only == "/ubus/" then
		if not ubus_body_allowed(body) then
			send_err(c, 403, "Forbidden", '{"jsonrpc":"2.0","error":{"code":-32002,"message":"Access denied on public proxy"}}\n')
			c:close()
			return
		end
	end

	local up = n.socket("inet", "stream")
	if not up or not up:connect("127.0.0.1", uport) then
		if up then up:close() end
		send_err(c, 502, "Bad Gateway", '{"error":"upstream_unavailable"}\n')
		c:close()
		return
	end
	local out_req = string.format("%s %s HTTP/1.1\r\n%s%sContent-Length: %d\r\nConnection: close\r\n\r\n%s",
		method, target, table.concat(fwd_hdrs, "\r\n"), (#fwd_hdrs > 0 and "\r\n" or ""), #body, body)
	local sent = 0
	while sent < #out_req do
		local w = up:send(out_req:sub(sent + 1))
		if not w or w <= 0 then break end
		sent = sent + w
	end
	while true do
		local rc = n.poll({{ fd = up, events = n.poll_flags("in") }}, 15000)
		if not rc or rc <= 0 then break end
		local chunk = up:recv(8192)
		if not chunk or chunk == "" then break end
		local s2 = 0
		while s2 < #chunk do
			local w2 = c:send(chunk:sub(s2 + 1))
			if not w2 or w2 <= 0 then up:close(); c:close(); return end
			s2 = s2 + w2
		end
	end
	up:close()
	c:close()
end

local MAX_CHILDREN = 24
local active_pids = {}
local active_cnt = 0
local function reap_children()
	while true do
		local ok, wpid = pcall(n.waitpid, -1, "nohang")
		if not ok or not wpid or wpid <= 0 then break end
		if active_pids[wpid] then
			active_pids[wpid] = nil
			active_cnt = math.max(0, active_cnt - 1)
		end
	end
end
while true do
	reap_children()
	local cli = srv:accept()
	if cli then
		reap_children()
		if active_cnt >= MAX_CHILDREN then
			pcall(function() cli:send("HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nContent-Length: 0\r\n\r\n") end)
			cli:close()
		else
			local pid = n.fork()
			if pid == 0 then
				srv:close()
				handle_client(cli)
				os.exit(0)
			elseif pid and pid > 0 then
				active_pids[pid] = true
				active_cnt = active_cnt + 1
				cli:close()
			else
				cli:close()
			end
		end
	end
end
EOF_PUBLIC_PROXY
}

case "$1" in
	up)              cmd_up "$2" "$3" "0" ;;
	up_sync)         cmd_up "$2" "$3" "1" ;;
	down)            cmd_down ;;
	ensure)          cmd_ensure ;;
	recover)         recover_interrupted_ts_tx ;;
	install_guard)   ensure_tailscale_init_guard ;;
	retire_pending)  cmd_retire_pending ;;
	drain_rot_queue) cmd_drain_rot_queue ;;
	switch_profile)  cmd_switch_profile "$2" ;;
	public_proxy)    cmd_public_proxy "$2" "$3" ;;
	ensure_public_proxy) ensure_public_proxy "$2" ;;
	stop_public_proxy)   stop_public_proxy_if_unused ;;
	*)               echo "Usage: $0 {up [key] [funnel]|down|ensure|recover|install_guard|retire_pending|drain_rot_queue|switch_profile <id>|public_proxy [port]}"; exit 1 ;;
esac
# [/VERIFIED-GOLDEN]
