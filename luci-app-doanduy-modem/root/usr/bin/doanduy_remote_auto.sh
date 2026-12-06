#!/bin/sh
# [VERIFIED-GOLDEN: part4-tailscale-auto-provisioner | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Universal Tailscale Auto-Provisioner & Debian VM Mesh Bridge
. /usr/share/libubox/jshn.sh

LOCK_FILE="/var/run/doanduy_remote_auto.lock"
TS_PRIV_ROOT="/etc/tailscale/.doanduy_ts_priv"
TS_ACTIVE_MARKER="${TS_PRIV_ROOT}/active_tx"
TS_PENDING_MARKER="${TS_PRIV_ROOT}/pending_bak"
TS_AUTH_TMP_ROOT="/var/run/doanduy_ts_auth"
TS_AUTH_BOOT_FLAG="/var/run/doanduy_ts_auth_boot"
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

mkdir -p /var/run /var/lock /etc/config /etc/tailscale /var/lib/tailscale 2>/dev/null

exec 8>"$LOCK_FILE"
if [ "$1" = "ensure" ] || [ "$1" = "retire_pending" ]; then
	flock -n 8 2>/dev/null || exit 0
else
	_rl=0
	while ! flock -n 8 2>/dev/null; do
		_rl=$((_rl + 1))
		if [ "$_rl" -ge 15 ]; then
			echo '{"success":false,"message":"Đang có tiến trình Tailscale khác chạy, vui lòng thử lại sau."}'
			exit 1
		fi
		sleep 1
	done
fi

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

sync_path_best_effort() {
	local p="$1"
	if command -v fsync >/dev/null 2>&1 && [ -e "$p" ]; then
		fsync "$p" 2>/dev/null || true
	fi
}

# Atomically write/upgrade the managed fallback /etc/init.d/tailscale (v3: boot-gate + unified caller pgrp + exit-checked cleanup + cleanup-fail sentinel + EOF integrity marker!)
write_fallback_tailscale_init() {
	local _dst="${1:-/etc/init.d/tailscale}"
	local _tmp="${_dst}.tmp.$$"
	cat << 'TS_INIT_EOF' > "$_tmp" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null; return 1; }
#!/bin/sh /etc/rc.common
# doanduy_ts_init_v3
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
	[ -f /etc/config/tailscale_disabled ] && return 0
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
	procd_set_param respawn 3600 5 0
	procd_set_param stdout "$std_out"
	procd_set_param stderr "$std_err"
	procd_close_instance
}

stop_service() {
	_ts_cleanup_bounded
}
# doanduy_ts_boot_gate_eof
TS_INIT_EOF
	if [ "$(tail -n1 "$_tmp" 2>/dev/null)" = "# doanduy_ts_boot_gate_eof" ] && grep -q 'doanduy_ts_init_v3' "$_tmp" 2>/dev/null && grep -q 'doanduy_ts_boot_gate' "$_tmp" 2>/dev/null && grep -q 'procd_close_instance' "$_tmp" 2>/dev/null && grep -q '^stop_service() {' "$_tmp" 2>/dev/null && sh -n "$_tmp" 2>/dev/null && chmod 755 "$_tmp" 2>/dev/null && mv -f "$_tmp" "$_dst" 2>/dev/null; then
		sync_path_best_effort "$_dst"
		sync_path_best_effort "$(dirname "$_dst")"
		sync
		[ "$(tail -n1 "$_dst" 2>/dev/null)" = "# doanduy_ts_boot_gate_eof" ] && grep -q 'doanduy_ts_init_v3' "$_dst" 2>/dev/null && grep -q 'doanduy_ts_boot_gate' "$_dst" 2>/dev/null && return 0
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
	if grep -q '_ts_cleanup_bounded' "$_src" 2>/dev/null && ! grep -q 'doanduy_ts_init_v3' "$_src" 2>/dev/null; then
		write_fallback_tailscale_init "$_dst"
		return $?
	fi
	if grep -q 'doanduy_ts_boot_gate' "$_src" 2>/dev/null; then
		if cp -f "$_src" "$_dst" 2>/dev/null && cmp -s "$_src" "$_dst" 2>/dev/null && chmod 755 "$_dst" 2>/dev/null && sh -n "$_dst" 2>/dev/null; then
			sync_path_best_effort "$_dst"
			return 0
		fi
		rm -f "$_dst" 2>/dev/null || true
		return 1
	fi
	_src_n=$(awk 'END{print NR}' "$_src" 2>/dev/null | tr -cd '0-9')
	[ -n "$_src_n" ] && [ "$_src_n" -gt 0 ] 2>/dev/null || return 1
	if awk '
		BEGIN { done=0 }
		{
			print
			if (!done && $0 ~ /^[ \t]*start_service[ \t]*\(\)[ \t]*\{[ \t]*$/) {
				print "\t# doanduy_ts_boot_gate"
				print "\t[ -f /etc/config/tailscale_disabled ] && return 0"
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
		if [ -n "$_dst_n" ] && [ "$_dst_n" -eq "$((_src_n + 4))" ] 2>/dev/null && [ "$(tail -n1 "$_dst" 2>/dev/null)" = "# doanduy_ts_boot_gate_eof" ] && sh -n "$_dst" 2>/dev/null && chmod 755 "$_dst" 2>/dev/null && grep -q 'doanduy_ts_boot_gate' "$_dst" 2>/dev/null; then
			sync_path_best_effort "$_dst"
			return 0
		fi
	fi
	rm -f "$_dst" 2>/dev/null || true
	return 1
}

# Enforce recovery & shutdown boot-gates directly inside /etc/init.d/tailscale start_service()
# (ALWAYS pre-stages & verifies full guarded replacement on /etc/init.d BEFORE umount — using snapshot if present or managed v3 init if snapshot is missing — ZERO unmount-first window AND ZERO recovery deadlock!)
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
			grep -q 'doanduy_ts_boot_gate' /etc/init.d/tailscale 2>/dev/null && sh -n /etc/init.d/tailscale 2>/dev/null && _ok=1
		fi
		rm -f "$_staged" 2>/dev/null || true
	else
		if grep -q 'doanduy_ts_boot_gate' /etc/init.d/tailscale 2>/dev/null && { ! grep -q '_ts_cleanup_bounded' /etc/init.d/tailscale 2>/dev/null || grep -q 'doanduy_ts_init_v3' /etc/init.d/tailscale 2>/dev/null; }; then
			_ok=1
		elif stage_tailscale_guarded_copy /etc/init.d/tailscale "$_staged" && mv -f "$_staged" /etc/init.d/tailscale 2>/dev/null; then
			sync_path_best_effort /etc/init.d/tailscale
			sync_path_best_effort /etc/init.d
			sync
			grep -q 'doanduy_ts_boot_gate' /etc/init.d/tailscale 2>/dev/null && sh -n /etc/init.d/tailscale 2>/dev/null && _ok=1
		fi
		rm -f "$_staged" 2>/dev/null || true
	fi
	if [ "$_ok" = "1" ]; then
		if grep -q 'doanduy_ts_boot_gate' /etc/init.d/tailscale 2>/dev/null && { ! grep -q '_ts_cleanup_bounded' /etc/init.d/tailscale 2>/dev/null || grep -q 'doanduy_ts_init_v3' /etc/init.d/tailscale 2>/dev/null; }; then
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
			# Atomically replace any RO-overlay boot stub with guarded real init script & finalize autostart BEFORE retiring active_tx!
			ensure_tailscale_init_guard || return 1
			enable_tailscale_verified || return 1
			retire_active_tx_dir "$_adir" || return 1
			if [ ! -f "$TS_DIS_FLAG" ]; then
				run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
			fi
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
		if [ "$_hp" = "1" ] || [ "$_hl" = "1" ] || [ "$_hpe" = "1" ]; then
			# Restore boot autostart (honoring TS_DIS_FLAG) BEFORE retiring active_tx!
			enable_tailscale_verified || return 1
		else
			rm -f /etc/config/tailscale_ip 2>/dev/null || true
			sync
		fi
		retire_active_tx_dir "$_adir" || return 1
		if { [ "$_hp" = "1" ] || [ "$_hl" = "1" ]; } && [ ! -f "$TS_DIS_FLAG" ]; then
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
		if command -v apk >/dev/null 2>&1; then
			if apk update >>/tmp/.ts_install.log 2>&1 && apk add tailscale >>/tmp/.ts_install.log 2>&1; then
				rc=0
			fi
		elif command -v opkg >/dev/null 2>&1; then
			if opkg update >>/tmp/.ts_install.log 2>&1 && opkg install tailscale >>/tmp/.ts_install.log 2>&1; then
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
	local saved lan_ip lan_dev
	saved=$(cat /etc/config/tailscale_subnet 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}' | head -n 1)
	[ -n "$saved" ] && { printf '%s' "$saved"; return 0; }
	lan_dev=$(get_lan_dev)
	lan_ip=$(uci -q get network.lan.ipaddr 2>/dev/null | cut -d'/' -f1)
	[ -z "$lan_ip" ] && lan_ip=$(ip -4 addr show dev "$lan_dev" 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1 | head -n 1)
	[ -z "$lan_ip" ] && lan_ip="192.168.1.1"
	printf '%s' "$lan_ip" | awk -F. '{print $1"."$2"."$3".0/24"}'
}

configure_vm_routing() {
	local net_chg=0 fw_chg=0 uh_chg=0 dh_chg=0 ts_zone=""
	if [ "$(uci -q get network.tailscale.device)" != "tailscale0" ]; then
		uci set network.tailscale=interface
		uci set network.tailscale.proto='none'
		uci set network.tailscale.device='tailscale0'
		net_chg=1
	fi
	# Never add global main-table 100.64.0.0/10 route (hijacks Viettel/VNPT/MobiFone 4G/5G CGNAT WANs; tailscaled owns table 52!)
	if [ -n "$(uci -q get network.tailscale_cgnat 2>/dev/null)" ]; then
		uci -q delete network.tailscale_cgnat
		net_chg=1
	fi
	if [ "$(uci -q get network.tailscale_cgnat6.target)" != "fd7a:115c:a1e0::/48" ]; then
		uci set network.tailscale_cgnat6=route6
		uci set network.tailscale_cgnat6.interface='tailscale'
		uci set network.tailscale_cgnat6.target='fd7a:115c:a1e0::/48'
		net_chg=1
	fi
	[ "$net_chg" = "1" ] && { uci commit network; /etc/init.d/network reload </dev/null >/dev/null 2>&1 || true; }

	ts_zone=$(uci show firewall 2>/dev/null | grep -i "\.name='tailscale'" | cut -d'.' -f2 | head -n 1)
	if [ -z "$ts_zone" ]; then
		ts_zone=$(uci add firewall zone)
		uci set "firewall.${ts_zone}.name=tailscale"
		uci set "firewall.${ts_zone}.input=ACCEPT"
		uci set "firewall.${ts_zone}.output=ACCEPT"
		uci set "firewall.${ts_zone}.forward=ACCEPT"
		uci set "firewall.${ts_zone}.masq=1"
		uci set "firewall.${ts_zone}.mtu_fix=1"
		uci set "firewall.${ts_zone}.device=tailscale0"
		uci add_list "firewall.${ts_zone}.network=tailscale" 2>/dev/null
		fw_chg=1
	fi
	if ! uci show firewall 2>/dev/null | grep -q "\.src='tailscale'"; then
		local f1 f2 f3
		f1=$(uci add firewall forwarding); uci set "firewall.${f1}.src=tailscale"; uci set "firewall.${f1}.dest=lan"
		f2=$(uci add firewall forwarding); uci set "firewall.${f2}.src=lan";       uci set "firewall.${f2}.dest=tailscale"
		f3=$(uci add firewall forwarding); uci set "firewall.${f3}.src=tailscale"; uci set "firewall.${f3}.dest=wan"
		fw_chg=1
	fi
	[ "$fw_chg" = "1" ] && { uci commit firewall; /etc/init.d/firewall reload </dev/null >/dev/null 2>&1 || true; }

	if [ "$(uci -q get uhttpd.main.rfc1918_filter)" = "1" ]; then
		uci set uhttpd.main.rfc1918_filter='0'
		uci commit uhttpd
		/etc/init.d/uhttpd reload </dev/null >/dev/null 2>&1 || true
	fi
}

cmd_up() {
	local key_in="$1" enable_funnel="$2" quiet="$3" readonly_vault="${4:-0}"
	if [ -z "$key_in" ] && [ -n "${TS_KEY_INPUT_FILE:-}" ] && [ -f "$TS_KEY_INPUT_FILE" ]; then
		key_in=$(head -n1 "$TS_KEY_INPUT_FILE" 2>/dev/null | tr -d ' "\r\n\t')
		rm -f "$TS_KEY_INPUT_FILE" 2>/dev/null
		local _kdir
		_kdir=$(dirname "$TS_KEY_INPUT_FILE")
		case "$_kdir" in /tmp/ts_*_priv.*) rmdir "$_kdir" 2>/dev/null || true ;; esac
	fi
	if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
		rm -f "$TS_DIS_FLAG" 2>/dev/null || true
		if [ -e "$TS_DIS_FLAG" ] || [ -L "$TS_DIS_FLAG" ]; then
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể gỡ cờ khóa Tailscale (/etc/config/tailscale_disabled) — bộ nhớ có thể đang chỉ đọc!"}'
			return 1
		fi
		sync_path_best_effort /etc/config
		sync
	fi
	rm -f /tmp/.ts_auth_url 2>/dev/null
	if [ ! -x /usr/sbin/tailscaled ] && [ ! -x /usr/bin/tailscaled ] && [ "$quiet" != "1" ] && [ "${TS_SYNC_MODE:-0}" != "1" ]; then
		touch /tmp/.ts_installing
		rm -f /tmp/.ts_install.log
		local bg_kf="" bg_dir=""
		if [ -n "$key_in" ]; then
			bg_dir=$(mktemp -d /tmp/ts_bg_priv.XXXXXX) || { echo '{"success":false,"message":"Không thể tạo thư mục tạm an toàn!"}'; return 1; }
			chmod 700 "$bg_dir" 2>/dev/null || { rm -rf "$bg_dir" 2>/dev/null; return 1; }
			bg_kf="${bg_dir}/authkey"
			if ! (umask 077; printf '%s\n' "$key_in" > "$bg_kf" && chmod 600 "$bg_kf"); then
				rm -rf "$bg_dir" 2>/dev/null
				return 1
			fi
		fi
		TS_SYNC_MODE=1 TS_KEY_INPUT_FILE="$bg_kf" /usr/bin/doanduy_remote_auto.sh up_sync "" "$enable_funnel" >/tmp/.ts_install.log 2>&1 </dev/null 8>&- &
		json_init
		json_add_boolean "success" 1
		json_add_boolean "installing" 1
		json_add_string "message" "⏳ Đang tải & cài Tailscale (~1-2 phút). Giao diện sẽ tự cập nhật link đăng nhập hoặc IP khi xong!"
		json_dump
		return 0
	fi
	if ! ensure_tailscale_binary; then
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
	[ -n "$ts_bin" ] || return 1

	# First recover any prior power-interrupted key rotation persisted on flash!
	if ! recover_interrupted_ts_tx; then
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
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo thư mục gốc an toàn (0700) cho Tailscale!"}'
		return 1
	fi
	# Reclaim unreferenced pre-publication staging orphans under exclusive lock BEFORE allocating new flash space!
	reclaim_staging_orphans || true
	ts_priv_dir=$(mktemp -d "${TS_PRIV_ROOT}/run.XXXXXX") || {
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo thư mục sao lưu bền vững (0700) cho Tailscale!"}'
		return 1
	}
	chmod 700 "$ts_priv_dir" 2>/dev/null || { rm -rf "$ts_priv_dir" 2>/dev/null; return 1; }
	# Pre-allocate .active_tx protection marker BEFORE any mutation so failure paths NEVER need disk allocation to preserve backups!
	if ! (umask 077; printf 'active\n' > "${ts_priv_dir}/.active_tx" && chmod 600 "${ts_priv_dir}/.active_tx"); then
		rm -rf "$ts_priv_dir" 2>/dev/null
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo dấu bảo vệ giao dịch Tailscale trên bộ nhớ bền vững!"}'
		return 1
	fi

	if [ -n "$key" ]; then
		[ "$key" != "$prev_key" ] && is_new=1
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			local vg_res="" vg_ok="" vg_rev=""
			vg_res=$( "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call get </dev/null 2>/dev/null || true )
			vg_ok=$(printf '%s' "$vg_res" | jsonfilter -e '$.success' 2>/dev/null || true)
			vg_rev=$(printf '%s' "$vg_res" | jsonfilter -e '$.revision' 2>/dev/null | tr -cd '0-9')
			if { [ "$vg_ok" != "true" ] && [ "$vg_ok" != "1" ]; } || [ -z "$vg_rev" ] || [ "$vg_rev" -le 0 ] 2>/dev/null; then
				rm -rf "$ts_priv_dir" 2>/dev/null
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"code":"vault_unavailable","message":"Không đọc được phiên bản Kho Key hiện tại — hủy đổi Tailscale Key để bảo vệ dữ liệu!"}'
				return 1
			fi
			orig_ts_rev="$vg_rev"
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
		# Never touch existing enrollment if this run did not mutate Tailscale state files!
		if [ "$mutated_state" != "1" ]; then
			complete_ts_tx_cleanup || return 1
			return 0
		fi
		local rest_ok=1
		if [ -n "$ts_bin" ]; then
			run_ts_bounded 5 "$ts_bin" serve reset >/dev/null 2>&1 || true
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
			if [ "$had_primary" = "1" ] || [ "$had_legacy" = "1" ] || [ "$had_prior_enable" = "1" ]; then
				if ! enable_tailscale_verified; then
					logger -t doanduy_remote "CRITICAL: rollback_failed — restored state but could not verify tailscale enable; keeping active_tx at ${ts_priv_dir}"
					rm -f "$auth_file" 2>/dev/null
					[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
					return 1
				fi
			else
				rm -f /etc/config/tailscale_ip 2>/dev/null || true
				sync
			fi
			if ! complete_ts_tx_cleanup; then
				logger -t doanduy_remote "CRITICAL: rollback_failed — restored state but could not retire active_tx at ${ts_priv_dir}"
				return 1
			fi
			if { [ "$had_primary" = "1" ] || [ "$had_legacy" = "1" ]; } && [ ! -f "$TS_DIS_FLAG" ]; then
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
		run_ts_bounded 5 /etc/init.d/tailscale enable >/dev/null 2>&1 || true
		run_ts_bounded 10 /etc/init.d/tailscale start >/dev/null 2>&1 || true
		sleep 2
	fi

	configure_vm_routing

	set -- up "--hostname=$hn" "--advertise-routes=$subnet" --advertise-exit-node --accept-dns=false
	[ -n "$key" ] && [ -n "$auth_file" ] && [ -f "$auth_file" ] && set -- "$@" "--authkey=file:${auth_file}"
	[ "$is_new" = "1" ] && set -- "$@" --reset

	local up_rc=0
	if [ -n "$key" ]; then
		# Require private per-run tmpfs 0600 authkey AND hard-bounded tailscale up exit code!
		run_ts_bounded 20 "$ts_bin" "$@" >/tmp/.ts_up.log 2>&1
		up_rc=$?
		rm -f "$auth_file" 2>/dev/null
		[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
	else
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
		# Commit explicit key rotation ONLY AFTER verified Tailscale auth (up_rc=0 & BackendState=Running & ts_ip), via ONE revision-checked Vault writer!
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			local v_res="" v_ok="" v_code="" v_msg=""
			v_res=$( (
				json_init
				json_add_int "expected_revision" "$orig_ts_rev"
				json_add_string "tailscale_auth_key" "$key"
				json_dump
			) | VAULT_TS_VERIFIED=1 VAULT_TEST_NO_DAEMON=1 "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call save 2>/dev/null || true )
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
				exec 9>&-
				if [ "$vault_state" = "committed" ]; then
					: # Confirmed durable recovery + no journal + exact key under VAULT_LOCK!
				elif [ "$vault_state" = "safe_rollback" ]; then
					local rest_done=0
					if restore_tailscale_state; then
						rest_done=1
					fi
					cleanup_ts_priv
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
		# Finalize boot autostart BEFORE clearing active_tx so a crash in the finalization gap never strands Tailscale disabled!
		if ! enable_tailscale_verified; then
			rm -f "$auth_file" 2>/dev/null
			[ -n "$ts_auth_dir" ] && rm -rf "$ts_auth_dir" 2>/dev/null
			logger -t doanduy_remote "WARNING: Tailscale authenticated & Vault committed, but enabling autostart failed — retaining active_tx for boot finalization!"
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
			[ "$quiet" = "1" ] && return 1
			json_init
			json_add_boolean "success" 0
			json_add_string "code" "retire_tx_failed"
			json_add_string "message" "Tailscale đã kết nối nhưng không xóa được dấu giao dịch tạm — đã giữ nguyên để tự hoàn tất an toàn!"
			json_dump
			return 1
		fi
		retire_pending_ts_bak || true
		rm -f /tmp/.ts_auth_url 2>/dev/null
		local funnel_note=""
		printf '%s\n' "$ts_ip" > /etc/config/tailscale_ip
		if [ "$enable_funnel" = "1" ] || [ "$enable_funnel" = "true" ]; then
			if has_root_password; then
				run_ts_bounded 5 "$ts_bin" serve --bg 80 >/dev/null 2>&1 || true
				"$ts_bin" funnel --bg 80 </dev/null >/dev/null 2>&1 8>&- &
			else
				funnel_note=" (Đã bỏ qua Funnel HTTPS vì router chưa đặt mật khẩu root!)"
			fi
		fi
		[ "$quiet" = "1" ] && return 0
		json_init
		json_add_boolean "success" 1
		json_add_string "tailscale_ip" "$ts_ip"
		json_add_string "hostname" "$hn"
		json_add_string "subnet" "$subnet"
		json_add_string "message" "Đã tự động cài đặt, nối mạng Tailscale & Debian VM thành công! IP: ${ts_ip} (${hn})${funnel_note}"
		json_dump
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
				rm -f "$_mk_tmp" 2>/dev/null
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
				rm -f "$TS_PENDING_MARKER" 2>/dev/null || true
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
		printf '%s\n' "$auth_url" > /tmp/.ts_auth_url
		[ "$quiet" = "1" ] && return 0
		json_init
		json_add_boolean "success" 1
		json_add_boolean "pending_auth" 1
		json_add_string "auth_url" "$auth_url"
		json_add_string "message" "Mở link xác thực trên trình duyệt để thêm Router vào Tailscale: ${auth_url}"
		json_dump
	else
		local _rd3=0
		restore_tailscale_state && _rd3=1
		cleanup_ts_priv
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
	rm -f "$TS_AUTH_BOOT_FLAG" /tmp/.ts_auth_url /tmp/.ts_installing 2>/dev/null || true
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
		run_ts_bounded 5 "$ts_bin" serve reset >/dev/null 2>&1 || true
		run_ts_bounded 5 "$ts_bin" down >/dev/null 2>&1 || true
	fi
	if stop_tailscaled_verified; then
		_stop_ok=1
	fi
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
				retire_pending_ts_bak || true
				rm -f /tmp/.ts_auth_url 2>/dev/null
			fi
			if ! has_root_password; then
				run_ts_bounded 2 "$ts_bin" serve status 2>/dev/null | grep -qi "Funnel on" && run_ts_bounded 5 "$ts_bin" serve reset >/dev/null 2>&1 || true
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
	cmd_up "$key" "0" "1" "1"
}

cmd_retire_pending() {
	# Always reclaim unreferenced staging orphans under lock even when Tailscale is offline!
	reclaim_staging_orphans || true
	local ts_bin="" cur_st="" cur_ip="" cur_be=""
	ts_bin=$(find_ts_bin) || exit 0
	pidof tailscaled >/dev/null 2>&1 || exit 0
	cur_st=$(ts_status_json_bounded "$ts_bin" || true)
	cur_be=$(printf '%s' "$cur_st" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
	[ "$cur_be" = "Running" ] || exit 0
	cur_ip=$(printf '%s' "$cur_st" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
	[ -n "$cur_ip" ] || exit 0
	retire_pending_ts_bak || true
	rm -f /tmp/.ts_auth_url 2>/dev/null
}

case "$1" in
	up)             cmd_up "$2" "$3" "0" ;;
	up_sync)        cmd_up "$2" "$3" "1" ;;
	down)           cmd_down ;;
	ensure)         cmd_ensure ;;
	recover)        recover_interrupted_ts_tx ;;
	install_guard)  ensure_tailscale_init_guard ;;
	retire_pending) cmd_retire_pending ;;
	*)              echo "Usage: $0 {up [key] [funnel]|down|ensure|recover|install_guard|retire_pending}"; exit 1 ;;
esac
# [/VERIFIED-GOLDEN]
