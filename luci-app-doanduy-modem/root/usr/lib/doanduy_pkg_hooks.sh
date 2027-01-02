#!/bin/sh
# Unified package lifecycle hooks (postinst / prerm / deferred rpcd refresh)
# Shared by BOTH OpenWrt feed Makefile AND standalone CI IPK/APK builds.
# BusyBox ash / POSIX sh compatible (non-blocking flock -x -n, no bashisms, no bare exec stderr clobber).

export PATH=/usr/sbin:/usr/bin:/sbin:/bin

for _txl in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh "$(dirname "$0")/doanduy_uci_tx.sh"; do
	[ -n "$_txl" ] && [ -r "$_txl" ] && { . "$_txl"; break; }
done

DD_HOOK_SCRIPT="/usr/lib/doanduy_pkg_hooks.sh"
DD_RUN_DIR="${DOANDUY_RUN_DIR:-/var/run/doanduy}"
DD_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
DD_PENDING_DIR="${DD_RUN_DIR}/postinst_pending.d"
DD_TX_LOCK="${DD_LOCK_DIR}/dd_postinst_tx.lock"
DD_REFRESH_LOCK="${DD_LOCK_DIR}/dd_postinst_refresh.lock"
DD_INFLIGHT_LOCK="${DD_LOCK_DIR}/dd_rpcd_inflight.lock"
DD_TX_GATE="${DD_RUN_DIR}/postinst_tx_gate"
DD_RESTART_FLAG="${DD_RUN_DIR}/postinst_rpcd_restart"
DD_MANIFEST_FILE="${DD_RUN_DIR}/rpcd_manifest.sha256"
DD_PRERM_CLEANUP="${DD_RUN_DIR}/prerm_cleanup.sh"

_dd_ensure_run_dir() {
	local _my_uid="" _dir_uid=""
	[ -n "$DD_RUN_DIR" ] || return 1
	[ ! -L "$DD_RUN_DIR" ] || return 1
	(
		umask 077
		mkdir -p "$DD_RUN_DIR" "$DD_LOCK_DIR" 2>/dev/null || exit 1
		[ -d "$DD_RUN_DIR" ] && [ ! -L "$DD_RUN_DIR" ] || exit 1
		chmod 700 "$DD_RUN_DIR" 2>/dev/null || exit 1
	) || return 1
	_my_uid=$(id -u 2>/dev/null || echo 0)
	if command -v stat >/dev/null 2>&1; then
		_dir_uid=$(stat -c '%u' "$DD_RUN_DIR" 2>/dev/null || true)
		[ -n "$_dir_uid" ] && [ "$_dir_uid" = "$_my_uid" ] || return 1
	fi
	return 0
}

_dd_hash_stdin() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum 2>/dev/null | awk '{print $1}'
	elif command -v md5sum >/dev/null 2>&1; then
		md5sum 2>/dev/null | awk '{print $1}'
	else
		cksum 2>/dev/null | awk '{print $1 ":" $2}'
	fi
}

_dd_compute_rpcd_manifest_hash() {
	local _f="" _h="" _found=0
	{
		for _f in $(ls -1 /usr/share/rpcd/acl.d/*doanduy*.json 2>/dev/null | sort); do
			[ -r "$_f" ] || continue
			_found=1
			_h=$(_dd_hash_stdin < "$_f")
			printf 'ACL %s %s\n' "$_f" "$_h"
		done
		[ "$_found" -eq 1 ] || printf 'ACL MISSING\n'
		for _f in $(ls -1 /usr/libexec/rpcd/* 2>/dev/null | sort); do
			[ -r "$_f" ] || continue
			_h=$(_dd_hash_stdin < "$_f")
			printf 'RPCD %s %s\n' "$_f" "$_h"
		done
	} | _dd_hash_stdin
}

_dd_rpcd_live_timeout() {
	local _rp="" _rt=""
	for _rp in $(pidof rpcd 2>/dev/null || true); do
		if [ -r "/proc/${_rp}/cmdline" ]; then
			_rt=$(tr '\000' '\n' < "/proc/${_rp}/cmdline" 2>/dev/null | awk 'prev=="-t"{print $0; exit}{prev=$0}' | tr -dc '0-9')
			[ -n "$_rt" ] && { printf '%s\n' "$_rt"; return 0; }
		fi
	done
	printf '0\n'
}

_dd_rpcd_objects_live() {
	local _ulist="" _f="" _obj=""
	command -v ubus >/dev/null 2>&1 || return 1
	pidof rpcd >/dev/null 2>&1 || return 1
	_ulist=$(ubus list 2>/dev/null || true)
	[ -n "$_ulist" ] || return 1
	for _f in /usr/libexec/rpcd/doanduy.* /usr/libexec/rpcd/luci.sms-status; do
		[ -x "$_f" ] || continue
		_obj="${_f##*/}"
		printf '%s\n' "$_ulist" | grep -qxF "$_obj" || return 1
	done
	return 0
}

_dd_rpcd_live_ready() {
	local _rt=0
	_rt=$(_dd_rpcd_live_timeout)
	[ "${_rt:-0}" -ge 180 ] 2>/dev/null || return 1
	_dd_rpcd_objects_live
}

_dd_uhttpd_has_active_peers() {
	local _upids="" _up="" _fd="" _lnk="" _ino="" _inodes=" " _f=""
	_upids=$(pidof uhttpd 2>/dev/null || true)
	[ -n "$_upids" ] || return 1
	for _up in $_upids; do
		for _fd in "/proc/${_up}/fd/"*; do
			[ -L "$_fd" ] || continue
			_lnk=$(readlink "$_fd" 2>/dev/null || true)
			case "$_lnk" in
				socket:\[*\])
					_ino="${_lnk#socket:\[}"
					_ino="${_ino%\]}"
					[ -n "$_ino" ] && _inodes="${_inodes}${_ino} "
					;;
			esac
		done
	done
	[ "$_inodes" = " " ] && return 1
	for _f in /proc/net/tcp /proc/net/tcp6; do
		[ -r "$_f" ] || continue
		if awk -v inos="$_inodes" 'NR>1 && $4=="01" && index(inos, " " $10 " ")>0 { found=1; exit } END { exit !found }' "$_f" 2>/dev/null; then
			return 0
		fi
	done
	return 1
}

_dd_rpcd_or_pkg_busy() {
	[ -f "$DD_TX_GATE" ] && return 0
	if command -v flock >/dev/null 2>&1; then
		if [ -f /var/lock/opkg.lock ]; then
			( { command exec 4</var/lock/opkg.lock; } 2>/dev/null && flock -s -n 4 2>/dev/null ) || return 0
		fi
		if [ -f /lib/apk/db/lock ]; then
			( { command exec 4</lib/apk/db/lock; } 2>/dev/null && flock -s -n 4 2>/dev/null ) || return 0
		fi
	fi
	local _rpcd_pids="" _uhttpd_pids="" _pf="" _pid="" _cmd="" _argv0="" _ppid=""
	_rpcd_pids=" $(pidof rpcd 2>/dev/null || true) "
	_uhttpd_pids=" $(pidof uhttpd 2>/dev/null || true) "
	for _pf in /proc/[0-9]*/cmdline; do
		[ -r "$_pf" ] || continue
		_pid="${_pf#/proc/}"; _pid="${_pid%/cmdline}"
		[ "$_pid" = "$$" ] && continue
		_cmd=$(tr '\000' ' ' < "$_pf" 2>/dev/null || true)
		_argv0="${_cmd%% *}"
		case "$_argv0" in
			*/apk|apk|*/opkg|opkg) return 0 ;;
			*/ubus|ubus)
				case " $_cmd " in
					*" subscribe "*|*" listen "*) ;;
					*) return 0 ;;
				esac
				;;
		esac
		case " $_cmd " in
			*"/package-manager-call "*|*" package-manager-call "*) return 0 ;;
		esac
		if [ -r "/proc/${_pid}/stat" ]; then
			_ppid=$(sed 's/^.*)[[:space:]]*//' "/proc/${_pid}/stat" 2>/dev/null | awk '{print $2}')
			if [ -n "$_ppid" ] && [ "$_ppid" != "0" ] && [ "$_ppid" != "1" ]; then
				case "$_rpcd_pids" in
					*" ${_ppid} "*) return 0 ;;
				esac
				case "$_uhttpd_pids" in
					*" ${_ppid} "*) return 0 ;;
				esac
			fi
		fi
	done
	return 1
}

_dd_arm_refresh_cron() {
	local _cl="* * * * * if [ -r ${DD_HOOK_SCRIPT} ]; then /bin/sh ${DD_HOOK_SCRIPT} refresh_rpcd >/dev/null 2>&1; fi" _crc=0
	if command -v doanduy_crontab_update >/dev/null 2>&1; then
		( { command exec 6>&- 7>&- 8>&-; } 2>/dev/null || true; doanduy_crontab_update "doanduy_pkg_hooks.sh refresh_rpcd" add "$_cl" 2>/dev/null )
		_crc=$?
		[ "$_crc" -eq 0 ] || [ "$_crc" -eq 3 ] && return 0
		return 1
	fi
	return 1
}

_dd_disarm_refresh_cron() {
	if command -v doanduy_crontab_update >/dev/null 2>&1; then
		(
			{ command exec 6>&- 7>&- 8>&-; } 2>/dev/null || true
			_crc1=0; _crc2=0
			doanduy_crontab_update "doanduy_pkg_hooks.sh refresh_rpcd" remove 2>/dev/null || _crc1=$?
			doanduy_crontab_update "dd_postinst_refresh.sh" remove 2>/dev/null || _crc2=$?
			[ "$_crc1" -eq 0 ] || [ "$_crc1" -eq 3 ] || exit 1
			[ "$_crc2" -eq 0 ] || [ "$_crc2" -eq 3 ] || exit 1
			exit 0
		) || return 1
	fi
	return 0
}

_dd_pending_count() {
	local _c=0 _f=""
	[ -d "$DD_PENDING_DIR" ] || { printf '0\n'; return 0; }
	for _f in "$DD_PENDING_DIR"/*; do
		[ -f "$_f" ] && _c=$((_c + 1))
	done
	printf '%d\n' "$_c"
}

_dd_spawn_fd_clean() {
	local _arg="$1"
	local _close_exec='for _fdp in /proc/self/fd/*; do _fdn="${_fdp##*/}"; case "$_fdn" in ""|*[!0-9]*|0|1|2) continue ;; esac; eval "{ command exec ${_fdn}>&-; } 2>/dev/null || true"; done; exec /bin/sh "$_DD_S" "$_DD_A"'
	if [ -x /bin/ash ] || command -v ash >/dev/null 2>&1; then
		local _ash=""
		_ash=$(command -v ash 2>/dev/null || echo /bin/ash)
		_DD_S="$DD_HOOK_SCRIPT" _DD_A="$_arg" "$_ash" -c "$_close_exec" </dev/null >/dev/null 2>&1 &
		return 0
	elif command -v busybox >/dev/null 2>&1 && busybox ash -c 'true' >/dev/null 2>&1; then
		_DD_S="$DD_HOOK_SCRIPT" _DD_A="$_arg" busybox ash -c "$_close_exec" </dev/null >/dev/null 2>&1 &
		return 0
	elif command -v bash >/dev/null 2>&1; then
		_DD_S="$DD_HOOK_SCRIPT" _DD_A="$_arg" bash -c "$_close_exec" </dev/null >/dev/null 2>&1 &
		return 0
	elif command -v python3 >/dev/null 2>&1; then
		_DD_S="$DD_HOOK_SCRIPT" _DD_A="$_arg" python3 -c 'import os; os.closerange(3, 1024); os.execv("/bin/sh", ["/bin/sh", os.environ["_DD_S"], os.environ["_DD_A"]])' </dev/null >/dev/null 2>&1 &
		return 0
	elif command -v perl >/dev/null 2>&1; then
		_DD_S="$DD_HOOK_SCRIPT" _DD_A="$_arg" perl -MPOSIX -e 'for my $fd (3..1024) { POSIX::close($fd); } exec("/bin/sh", $ENV{_DD_S}, $ENV{_DD_A});' </dev/null >/dev/null 2>&1 &
		return 0
	fi
	return 1
}

_dd_write_manifest_atomic() {
	local _h="$1" _tmp="${DD_MANIFEST_FILE}.tmp.$$"
	mkdir -p "$(dirname "$DD_MANIFEST_FILE")" 2>/dev/null || true
	printf '%s\n' "$_h" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$DD_MANIFEST_FILE" 2>/dev/null || rm -f "$_tmp" 2>/dev/null || true
}

_dd_retire_tx_snapshot() {
	local _snap="$1" _f=""
	_dd_ensure_run_dir || return 1
	(
		if command -v flock >/dev/null 2>&1; then
			{ command exec 7>"$DD_TX_LOCK"; } 2>/dev/null || exit 1
			doanduy_flock_wait_fd 7 x 50 || exit 1
		fi
		for _f in $_snap; do
			[ -n "$_f" ] && rm -f "${DD_PENDING_DIR}/${_f}" 2>/dev/null || true
		done
		if [ "$(_dd_pending_count)" -eq 0 ] && [ ! -f "$DD_RESTART_FLAG" ] && [ ! -f /tmp/dd_postinst_rpcd_restart ]; then
			rmdir "$DD_PENDING_DIR" 2>/dev/null || true
			_dd_disarm_refresh_cron
		fi
		exit 0
	)
}

_dd_dnsmasq_needs_dhcp_script_reload() {
	local _dp="" _cmd=""
	[ -x /etc/hotplug.d/dhcp/25-doanduy-access ] || return 1
	[ -x /etc/init.d/dnsmasq ] || return 1
	# Never restart dnsmasq if Mesh L2 node has paused local DHCP/DNS!
	if [ -f /tmp/doanduy_mesh_node_paused ] || [ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null || true)" = "l2_node" ]; then
		return 1
	fi
	for _dp in $(pidof dnsmasq 2>/dev/null || true); do
		[ -r "/proc/${_dp}/cmdline" ] || continue
		_cmd=$(tr '\000' ' ' < "/proc/${_dp}/cmdline" 2>/dev/null || true)
		case " $_cmd " in
			*" --dhcp-script="*|*" -6 "*) ;;
			*)
				# Check generated config file referenced by -C for dhcp-script=
				local _cfg=""
				_cfg=$(printf '%s\n' "$_cmd" | awk '{for(i=1;i<=NF;i++) if($i=="-C" && i<NF){print $(i+1); exit}}')
				if [ -n "$_cfg" ] && [ -r "$_cfg" ] && grep -qE '^[[:space:]]*dhcp-script=' "$_cfg" 2>/dev/null; then
					continue
				fi
				return 0
				;;
		esac
	done
	return 1
}

do_enqueue_rpcd() {
	[ "${IPKG_NO_SCRIPT:-0}" = "1" ] && return 0
	[ -n "${IPKG_INSTROOT:-}" ] && return 0
	[ -n "${APK_INSTALL_ROOT:-}" ] && return 0

	_dd_ensure_run_dir || return 1
	rm -f /tmp/dd_postinst_draining 2>/dev/null || true
	if [ -f /tmp/dd_postinst_rpcd_restart ]; then
		: > "$DD_RESTART_FLAG" 2>/dev/null || true
		rm -f /tmp/dd_postinst_rpcd_restart 2>/dev/null || true
	fi

	# Carryover 2 & R7 P2 #1: Skip rpcd refresh if already live & matching manifest; otherwise publish per-transaction pending file AND arm durable cron retry atomically under DD_TX_LOCK BEFORE spawning worker!
	local _cur_mhash="" _app_mhash="" _skip_refresh=0 _tx_id=""
	_cur_mhash=$(_dd_compute_rpcd_manifest_hash)
	_app_mhash=$(cat "$DD_MANIFEST_FILE" 2>/dev/null || true)
	if _dd_rpcd_live_ready && [ -n "$_cur_mhash" ] && [ "$_cur_mhash" = "$_app_mhash" ] && [ ! -f "$DD_RESTART_FLAG" ]; then
		_skip_refresh=1
	fi

	if [ "$_skip_refresh" = "1" ]; then
		rm -f "$DD_TX_GATE" /tmp/dd_postinst_tx_gate /tmp/dd_postinst_pending /tmp/dd_postinst_refresh.sh /tmp/dd_postinst_worker.sh /tmp/dd_postinst_draining 2>/dev/null || true
		return 0
	fi

	_tx_id="tx_$(date +%s 2>/dev/null || echo 0)_$$"
	local _enq_rc=0
	(
		umask 077
		if command -v flock >/dev/null 2>&1; then
			{ command exec 7>"$DD_TX_LOCK"; } 2>/dev/null || exit 1
			doanduy_flock_wait_fd 7 x 50 || exit 1
		fi
		mkdir -p "$DD_PENDING_DIR" 2>/dev/null || exit 1
		printf '%s\n' "$_tx_id" > "${DD_PENDING_DIR}/${_tx_id}" 2>/dev/null || exit 1
		rm -f "$DD_TX_GATE" /tmp/dd_postinst_tx_gate /tmp/dd_postinst_pending /tmp/dd_postinst_refresh.sh /tmp/dd_postinst_worker.sh /tmp/dd_postinst_draining 2>/dev/null || true
		# Arm durable cron retry INSIDE DD_TX_LOCK BEFORE spawning worker or entering drain (R8 P1 #3 + R8 P2 #1)!
		_dd_arm_refresh_cron || exit 2
		exit 0
	) || _enq_rc=$?
	if [ "$_enq_rc" -eq 1 ]; then
		_dd_arm_refresh_cron || true
		logger -t luci-app-doanduy-modem -p daemon.err "ERR postinst failed to enqueue deferred rpcd refresh" 2>/dev/null || true
		return 1
	fi

	# Spawn clean FD-closing worker (durable cron is ALREADY armed if worker is SIGKILLed!)
	_dd_spawn_fd_clean worker || true
	if [ "$_enq_rc" -ne 0 ]; then
		logger -t luci-app-doanduy-modem -p daemon.err "ERR postinst failed to arm deferred rpcd refresh cron" 2>/dev/null || true
		return 1
	fi
	return 0
}

do_refresh_rpcd() {
	_dd_ensure_run_dir || return 1
	local _tx_snap="" _tx_rc=0 _f="" _cur_mhash="" _app_mhash="" _q=0 _ok=0 _w=0 _live_rt=0 _need_restart=0
	# Serialize BOTH pending-set inspection AND empty-queue cron disarm atomically under DD_TX_LOCK (closes R8 P2 #1)!
	_tx_snap=$(
		if command -v flock >/dev/null 2>&1; then
			{ command exec 7>"$DD_TX_LOCK"; } 2>/dev/null || exit 2
			doanduy_flock_wait_fd 7 x 50 || exit 2
		fi
		if [ -f /tmp/dd_postinst_rpcd_restart ]; then
			: > "$DD_RESTART_FLAG" 2>/dev/null || true
			rm -f /tmp/dd_postinst_rpcd_restart 2>/dev/null || true
		fi
		_s=""
		if [ -d "$DD_PENDING_DIR" ]; then
			for _f in "$DD_PENDING_DIR"/*; do
				[ -f "$_f" ] && _s="${_s}${_f##*/} "
			done
		fi
		if [ -z "$_s" ] && [ ! -f "$DD_RESTART_FLAG" ]; then
			rmdir "$DD_PENDING_DIR" 2>/dev/null || true
			_dd_disarm_refresh_cron
			exit 10
		fi
		printf '%s' "$_s"
		exit 0
	)
	_tx_rc=$?
	[ "$_tx_rc" -eq 10 ] && return 0
	[ "$_tx_rc" -ne 0 ] && return 1

	# Single active refresher via non-blocking FD 6 lock
	if command -v flock >/dev/null 2>&1; then
		{ command exec 6>"$DD_REFRESH_LOCK"; } 2>/dev/null || return 1
		flock -x -n 6 2>/dev/null || { { command exec 6>&-; } 2>/dev/null || true; return 0; }
	fi

	_cur_mhash=$(_dd_compute_rpcd_manifest_hash)
	_app_mhash=$(cat "$DD_MANIFEST_FILE" 2>/dev/null || true)

	# Carryover 2 optimization: Skip rpcd reload completely if live rpcd has -t >= 180, all objects are live, and manifest hash matches!
	if _dd_rpcd_live_ready && [ -n "$_cur_mhash" ] && [ "$_cur_mhash" = "$_app_mhash" ] && [ ! -f "$DD_RESTART_FLAG" ]; then
		_dd_retire_tx_snapshot "$_tx_snap"
		{ command exec 6>&-; } 2>/dev/null || true
		return 0
	fi

	# Quiet window before entering admission drain
	_q=0
	while [ "$_q" -lt 3 ]; do
		if _dd_rpcd_or_pkg_busy || _dd_uhttpd_has_active_peers; then
			{ command exec 6>&-; } 2>/dev/null || true
			return 1
		fi
		_q=$((_q + 1))
		[ "$_q" -lt 3 ] && sleep 1
	done

	# Ensure durable cron retry is armed under DD_TX_LOCK BEFORE taking drain lock (closes R8 P1 #3 + R9 P1 #6!)
	if ! (
		if command -v flock >/dev/null 2>&1; then
			{ command exec 7>"$DD_TX_LOCK"; } 2>/dev/null || exit 1
			doanduy_flock_wait_fd 7 x 50 || exit 1
		fi
		if [ "$(_dd_pending_count)" -gt 0 ] || [ -f "$DD_RESTART_FLAG" ]; then
			_dd_arm_refresh_cron || exit 1
		fi
		exit 0
	); then
		{ command exec 6>&-; } 2>/dev/null || true
		return 1
	fi

	_dd_drain_cleanup() {
		{ command exec 8>&-; } 2>/dev/null || true
		{ command exec 6>&-; } 2>/dev/null || true
	}
	trap '_dd_drain_cleanup' EXIT
	trap '_dd_drain_cleanup; exit 143' TERM
	trap '_dd_drain_cleanup; exit 130' INT
	trap '_dd_drain_cleanup; exit 129' HUP

	# Pure live-lock admission drain (ZERO /tmp/dd_postinst_draining sticky marker!):
	# Acquiring exclusive LOCK_EX on DD_INFLIGHT_LOCK both blocks new doanduy RPCD calls and drains in-flight LOCK_SH holders.
	# If this refresher is SIGKILLed, the kernel releases FD 8 immediately so RPCs NEVER brick!
	if command -v flock >/dev/null 2>&1; then
		if ! { command exec 8>"$DD_INFLIGHT_LOCK"; } 2>/dev/null || ! doanduy_flock_wait_fd 8 x 50; then
			_dd_drain_cleanup
			return 1
		fi
	elif [ "${DOANDUY_NO_FLOCK_TEST:-0}" != "1" ]; then
		_dd_drain_cleanup
		return 1
	fi

	# Re-verify package locks, rpcd/uhttpd children, and active uhttpd peer connections WHILE holding drain gate!
	if _dd_rpcd_or_pkg_busy || _dd_uhttpd_has_active_peers; then
		_dd_drain_cleanup
		return 1
	fi

	_live_rt=$(_dd_rpcd_live_timeout)
	if [ "${_live_rt:-0}" -ge 180 ] 2>/dev/null; then
		rm -f "$DD_RESTART_FLAG" 2>/dev/null || true
	else
		_need_restart=1
	fi
	[ -f "$DD_RESTART_FLAG" ] && _need_restart=1

	if [ "$_need_restart" = "1" ]; then
		if /etc/init.d/rpcd restart </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&-; then
			rm -f "$DD_RESTART_FLAG" 2>/dev/null || true
			_ok=1
		fi
	else
		if /etc/init.d/rpcd reload </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&-; then
			_ok=1
		elif /etc/init.d/rpcd restart </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&-; then
			rm -f "$DD_RESTART_FLAG" 2>/dev/null || true
			_ok=1
		fi
	fi

	if [ "$_ok" = "1" ]; then
		_w=0
		while [ "$_w" -lt 10 ]; do
			_dd_rpcd_objects_live && break
			_w=$((_w + 1))
			sleep 1
		done
		if _dd_rpcd_objects_live; then
			_dd_write_manifest_atomic "$_cur_mhash"
		else
			_ok=0
		fi
	fi

	{ command exec 8>&-; } 2>/dev/null || true
	if [ "$_ok" = "1" ]; then
		_dd_retire_tx_snapshot "$_tx_snap"
		{ command exec 6>&-; } 2>/dev/null || true
		return 0
	fi
	{ command exec 6>&-; } 2>/dev/null || true
	return 1
}

do_worker() {
	local _s=0 _n=0
	_s=$(cut -d. -f1 /proc/uptime 2>/dev/null || date +%s)
	while [ "$(_dd_pending_count)" -gt 0 ] || [ -f "$DD_RESTART_FLAG" ]; do
		do_refresh_rpcd >/dev/null 2>&1 && break || true
		[ "$(_dd_pending_count)" -eq 0 ] && [ ! -f "$DD_RESTART_FLAG" ] && break
		_n=$(cut -d. -f1 /proc/uptime 2>/dev/null || date +%s)
		[ $(( _n - _s )) -ge 120 ] && break
		sleep 2
	done
	# Verify durable cron under DD_TX_LOCK before reporting continuation (fail closed if scheduling failed!)
	if [ "$(_dd_pending_count)" -gt 0 ] || [ -f "$DD_RESTART_FLAG" ]; then
		local _wrc=0
		(
			if command -v flock >/dev/null 2>&1; then
				{ command exec 7>"$DD_TX_LOCK"; } 2>/dev/null || exit 1
				doanduy_flock_wait_fd 7 x 50 || exit 1
			fi
			[ "$(_dd_pending_count)" -eq 0 ] && [ ! -f "$DD_RESTART_FLAG" ] && exit 2
			_dd_arm_refresh_cron || exit 1
			exit 0
		) || _wrc=$?
		if [ "$_wrc" -eq 2 ]; then
			return 0
		elif [ "$_wrc" -eq 0 ]; then
			logger -t luci-app-doanduy-modem "INFO postinst deferred rpcd refresh continuing via serialized cron task" 2>/dev/null || true
			return 0
		else
			logger -t luci-app-doanduy-modem -p daemon.err "ERR postinst deferred rpcd refresh stalled and cron arm failed" 2>/dev/null || true
			return 1
		fi
	fi
	return 0
}

do_postinst() {
	[ "${IPKG_NO_SCRIPT:-0}" = "1" ] && return 0
	[ -n "${IPKG_INSTROOT:-}" ] && return 0
	[ -n "${APK_INSTALL_ROOT:-}" ] && return 0

	local _bak_dir="/etc/config/.doanduy_upgrade_backups" _owned_dispatch="" _tgt="" _apkn="" _safe_name=""
	_dd_ensure_run_dir || true
	local _inh_gen="" _inh_fail=0
	if ! _inh_gen=$(_dd_write_upgrade_inhibit_token "postinst") || [ -z "$_inh_gen" ]; then
		_inh_fail=1
		logger -t luci-app-doanduy-modem -p daemon.err "postinst: failed to publish upgrade_inhibit token" 2>/dev/null || true
	fi
	printf '%s|%s\n' "$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || echo 0)" "$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)" > /etc/config/.duydoan_post_upgrade 2>/dev/null && chmod 600 /etc/config/.duydoan_post_upgrade 2>/dev/null || true
	rm -f /tmp/doanduy-wd-state/nosim_streak_* /var/run/doanduy/wd-state/iface_* /tmp/doanduy_mesh_hygiene_done 2>/dev/null || true
	mkdir -p "$_bak_dir" "$DD_LOCK_DIR" /var/run 2>/dev/null || true
	_owned_dispatch="/etc/uci-defaults/99-luci-app-doanduy-modem /etc/init.d/doanduy_mesh /etc/init.d/doanduy_mwan /etc/init.d/doanduy_access /etc/init.d/doanduy_auto /etc/init.d/doanduy_ota /etc/init.d/doanduy_vm_tunnel /etc/init.d/doanduy_ts_recover /etc/init.d/smart_modem_watchdog /etc/init.d/cloud_cam_nvr /etc/hotplug.d/iface/95-doanduy-mwan /etc/hotplug.d/iface/96-doanduy-adshield /etc/hotplug.d/iface/98-doanduy-wwan-rps /etc/hotplug.d/iface/99-doanduy-tailscale /etc/hotplug.d/tty/98-doanduy-modem-unpark /etc/hotplug.d/ntp/25-doanduy-access /etc/hotplug.d/neigh/25-doanduy-access /etc/hotplug.d/dhcp/25-doanduy-access /etc/rc.button/BTN_0 /etc/rc.button/BTN_9 /usr/lib/doanduy_pkg_hooks.sh /usr/lib/doanduy_cgi_guard.sh"
	for _tgt in $_owned_dispatch; do
		_apkn="${_tgt}.apk-new"
		_safe_name=$(printf '%s' "$_tgt" | tr '/' '_')
		if [ -f "$_apkn" ]; then
			if [ -f "$_tgt" ] && [ "$_tgt" -nt "$_apkn" ]; then
				mv -f "$_apkn" "${_bak_dir}/${_safe_name}.apk-new" 2>/dev/null || rm -f "$_apkn" 2>/dev/null || true
			else
				[ -f "$_tgt" ] && cp -p "$_tgt" "${_bak_dir}/${_safe_name}.pre-upgrade.bak" 2>/dev/null || true
				if ! { mv -f "$_apkn" "$_tgt" 2>/dev/null && chmod 755 "$_tgt" 2>/dev/null; }; then
					mv -f "$_apkn" "${_bak_dir}/${_safe_name}.apk-new.failed" 2>/dev/null || rm -f "$_apkn" 2>/dev/null || true
				fi
			fi
		fi
		if [ -f "${_tgt}.pre-upgrade.bak" ]; then
			mv -f "${_tgt}.pre-upgrade.bak" "${_bak_dir}/${_safe_name}.pre-upgrade.bak" 2>/dev/null || rm -f "${_tgt}.pre-upgrade.bak" 2>/dev/null || true
		fi
	done

	# Clear any leftover prerm recovery script or legacy /tmp drain marker from a previous removal/version
	rm -f /var/run/doanduy_auto.stopped /var/run/doanduy_access.stopped "$DD_PRERM_CLEANUP" "${DD_RUN_DIR}/prerm_dnsmasq_pending" /tmp/dd_prerm_cleanup.sh /tmp/dd_postinst_draining 2>/dev/null || true
	if command -v doanduy_crontab_update >/dev/null 2>&1; then
		doanduy_crontab_update "prerm_cleanup.sh" remove 2>/dev/null || true
		doanduy_crontab_update "dd_prerm_cleanup.sh" remove 2>/dev/null || true
	fi

	local _defaults_fail=0 _enq_rc=0 _df=""
	for _df in /etc/uci-defaults/99-doanduy-* /etc/uci-defaults/99-luci-app-doanduy-modem; do
		[ -f "$_df" ] || continue
		case "$_df" in *.apk-new|*.pre-upgrade.bak) continue ;; esac
		if DOANDUY_POSTINST_RUNNING=1 /bin/sh "$_df" >/dev/null 2>&1 </dev/null; then
			rm -f "$_df"
		else
			_defaults_fail=1
			logger -t luci-app-doanduy-modem -p daemon.err "postinst: uci-defaults ${_df} failed" 2>/dev/null || true
		fi
	done
	_dd_sync_luci_caches || true
	rm -f /www/luci-static/resources/doanduy/*.js.gz /www/luci-static/resources/preload/doanduy_net_ifaces_clean.js.gz /www/luci-static/resources/view/modem/*.js.gz /www/luci-static/resources/view/status/include/*.js.gz /www/luci-static/resources/protocol/*.js.gz 2>/dev/null || true
	rm -f /www/cgi-bin/sim_manager /usr/bin/wwan_smart_dialer.sh /tmp/luci-indexcache* 2>/dev/null || true
	# Retire legacy sysfixtine/all monolith installer so reboots NEVER overwrite packaged files back to legacy snapshots.
	local _leg_sv=""
	for _leg_sv in /etc/init.d/sysfixtine /etc/init.d/sysfixtine_mesh; do
		if [ -x "$_leg_sv" ]; then
			"$_leg_sv" stop >/dev/null 2>&1 || true
			"$_leg_sv" disable >/dev/null 2>&1 || true
		fi
		rm -f "$_leg_sv" 2>/dev/null || true
	done
	rm -f /etc/rc.d/*sysfixtine* /usr/bin/sysfixtine /usr/bin/all /tmp/combined_core.sh /tmp/combined_all.pid /tmp/combined_core.pid \
	      /usr/share/luci/menu.d/luci-app-all-control.json /usr/share/luci/menu.d/luci-app-modem-control.json 2>/dev/null || true
	if [ -f /etc/rc.local ] && grep -qE '/usr/bin/(sysfixtine|all)' /etc/rc.local 2>/dev/null; then
		grep -vE '/usr/bin/(sysfixtine|all)' /etc/rc.local > /tmp/.rc.local.clean.$$ 2>/dev/null && mv -f /tmp/.rc.local.clean.$$ /etc/rc.local 2>/dev/null || rm -f /tmp/.rc.local.clean.$$ 2>/dev/null
	fi
	rm -rf /tmp/luci-modulecache 2>/dev/null || true

	# Carryover 10: Enable & restart doanduy_mesh on ALL topologies including fresh L2 tunnel nodes (so reboot always starts sync_l2_daemon)!
	if [ -x /etc/init.d/doanduy_mesh ]; then
		/etc/init.d/doanduy_mesh enable >/dev/null 2>&1 </dev/null || true
		/etc/init.d/doanduy_mesh restart >/dev/null 2>&1 </dev/null || true
	fi
	if [ -x /etc/init.d/doanduy_access ] && /etc/init.d/doanduy_access enabled 2>/dev/null; then
		/etc/init.d/doanduy_access restart >/dev/null 2>&1 </dev/null || true
	fi
	# R6 New 14: If dnsmasq started before /etc/hotplug.d/dhcp/25-doanduy-access existed, reload dnsmasq so OpenWrt activates --dhcp-script!
	if _dd_dnsmasq_needs_dhcp_script_reload; then
		(
			mkdir -p "$DD_LOCK_DIR" 2>/dev/null || true
			if command -v flock >/dev/null 2>&1; then
				{ command exec 7>"${DD_LOCK_DIR}/doanduy_dnsmasq.lock"; } 2>/dev/null || exit 1
				doanduy_flock_wait_fd 7 x 50 || exit 1
			fi
			if [ ! -f /tmp/doanduy_mesh_node_paused ] && [ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null || true)" != "l2_node" ]; then
				/etc/init.d/dnsmasq reload </dev/null >/dev/null 2>&1 7>&- || /etc/init.d/dnsmasq restart </dev/null >/dev/null 2>&1 7>&- || true
			fi
		) || true
	fi
	rm -f /var/run/doanduy_mesh/relay_reload_pending /tmp/run/doanduy_mesh/relay_reload_pending 2>/dev/null || true
	local _mwan_dpid="" _mwan_alive=0
	[ -r /var/run/doanduy_mwan/daemon.pid ] && _mwan_dpid=$(tr -cd '0-9' < /var/run/doanduy_mwan/daemon.pid 2>/dev/null || true)
	[ -n "$_mwan_dpid" ] && [ -d "/proc/${_mwan_dpid}" ] && _mwan_alive=1
	if [ -x /etc/init.d/doanduy_mwan ] && { [ "$_mwan_alive" = "1" ] || [ "$(uci -q get doanduy_mwan.main.enabled 2>/dev/null)" = "1" ]; }; then
		# Always restart doanduy_mwan on package install/upgrade because apk/opkg unlinks old /usr/bin/doanduy_mwan inode (leaving fd -> (deleted))
		: > /tmp/doanduy_mwan_upgrading 2>/dev/null || true
		/etc/init.d/doanduy_mwan restart >/dev/null 2>&1 </dev/null || true
		rm -f /tmp/doanduy_mwan_upgrading 2>/dev/null || true
	fi
	if [ -x /etc/init.d/cloud_cam_nvr ] && /etc/init.d/cloud_cam_nvr enabled 2>/dev/null; then
		/etc/init.d/cloud_cam_nvr restart >/dev/null 2>&1 </dev/null || logger -t cloud_cam_nvr -p daemon.err "postinst restart incomplete" 2>/dev/null || true
	fi
	chmod +x /etc/init.d/doanduy_vm_tunnel /usr/lib/doanduy_cgi_guard.sh 2>/dev/null || true
	if [ -x /etc/init.d/doanduy_vm_tunnel ] && [ -x /usr/bin/cloudflared ] && [ -r /etc/dropbear/duytv_tunnel_id ]; then
		/etc/init.d/doanduy_vm_tunnel enable >/dev/null 2>&1 </dev/null || true
		if ! pgrep -f "dbclient.*/etc/dropbear/duytv_tunnel_id" >/dev/null 2>&1; then
			/etc/init.d/doanduy_vm_tunnel start >/dev/null 2>&1 </dev/null || true
		fi
	fi

	do_enqueue_rpcd
	_enq_rc=$?
	if [ -n "$_inh_gen" ]; then
		_dd_schedule_upgrade_inhibit_release "$_inh_gen" || _inh_fail=1
	elif [ ! -f "${DD_RUN_DIR}/upgrade_inhibit" ] && [ ! -f /var/run/doanduy_auto.stopped ] && [ -x "${DOANDUY_ADSHIELD_BIN:-/usr/bin/adshield}" ]; then
		logger -t luci-app-doanduy-modem -p daemon.warn "postinst: skipping inhibit unlink (empty gen); running direct AdShield reconcile" 2>/dev/null || true
		"${DOANDUY_ADSHIELD_BIN:-/usr/bin/adshield}" refresh_firewall >/dev/null 2>&1 || true
	fi
	{ [ "$_defaults_fail" -ne 0 ] || [ "$_inh_fail" -ne 0 ]; } && return 1
	return "$_enq_rc"
}

_dd_write_upgrade_inhibit_token() {
	local _tag="${1:-pkg}" _lk="${DD_LOCK_DIR:-/var/lock}/doanduy_upgrade_inhibit.lock" _tok="" _seq=0 _sf="${DD_RUN_DIR}/.upgrade_inhibit_seq"
	mkdir -p "${DD_LOCK_DIR:-/var/lock}" "$DD_RUN_DIR" 2>/dev/null || return 1
	(
		if command -v flock >/dev/null 2>&1; then
			{ command exec 6>"$_lk"; } 2>/dev/null || exit 1
			local _wi=0
			while ! flock -x -n 6 2>/dev/null; do
				_wi=$((_wi + 1))
				[ "$_wi" -ge 50 ] && exit 1
				usleep 100000 2>/dev/null || sleep 1
			done
		fi
		[ -r "$_sf" ] && _seq=$(tr -dc '0-9' < "$_sf" 2>/dev/null || echo 0)
		[ -n "$_seq" ] || _seq=0
		_seq=$((_seq + 1))
		( umask 077; printf '%s\n' "$_seq" > "${_sf}.tmp.$$" && mv -f "${_sf}.tmp.$$" "$_sf" ) 2>/dev/null || { rm -f "${_sf}.tmp.$$" 2>/dev/null || true; exit 1; }
		_tok="${_tag}:$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || echo 0):$$:$(awk '{print $1}' /proc/uptime 2>/dev/null || echo 0):${_seq}"
		( umask 077; printf '%s\n' "$_tok" > "${DD_RUN_DIR}/upgrade_inhibit.tmp.$$" && mv -f "${DD_RUN_DIR}/upgrade_inhibit.tmp.$$" "${DD_RUN_DIR}/upgrade_inhibit" ) 2>/dev/null || { rm -f "${DD_RUN_DIR}/upgrade_inhibit.tmp.$$" 2>/dev/null || true; exit 1; }
		[ -s "${DD_RUN_DIR}/upgrade_inhibit" ] || exit 1
		printf '%s\n' "$_tok"
	)
}

_dd_pkg_tx_active() {
	local _opkg_lk="${OPKG_LOCK_FILE:-/var/lock/opkg.lock}" _apk_lk="${APK_LOCK_FILE:-/lib/apk/db/lock}" _pf="" _pid="" _cmd="" _argv0=""
	[ -f "$DD_TX_GATE" ] && return 0
	if command -v flock >/dev/null 2>&1; then
		if [ -f "$_opkg_lk" ]; then
			( { command exec 4<"$_opkg_lk"; } 2>/dev/null && flock -s -n 4 2>/dev/null ) || return 0
		fi
		if [ -f "$_apk_lk" ]; then
			( { command exec 4<"$_apk_lk"; } 2>/dev/null && flock -s -n 4 2>/dev/null ) || return 0
		fi
	fi
	if [ "${DOANDUY_IGNORE_HOST_PKG_PROCS:-0}" != "1" ]; then
		for _pf in /proc/[0-9]*/cmdline; do
			[ -r "$_pf" ] || continue
			_pid="${_pf#/proc/}"; _pid="${_pid%/cmdline}"
			[ "$_pid" = "$$" ] && continue
			_cmd=$(tr '\000' ' ' < "$_pf" 2>/dev/null || true)
			_argv0="${_cmd%% *}"
			case "$_argv0" in
				*/apk|apk|*/opkg|opkg) return 0 ;;
			esac
		done
	fi
	return 1
}

_dd_schedule_upgrade_inhibit_release() {
	local _gen="${1:-}" _ad_bin="${DOANDUY_ADSHIELD_BIN:-/usr/bin/adshield}" _msf="${DOANDUY_MESH_SAVED_SVC_FILE:-/etc/config/doanduy_mesh_saved_svc}" _wait_s="${DOANDUY_UPGRADE_INHIBIT_SEC:-20}" _lk="${DD_LOCK_DIR:-/var/lock}/doanduy_upgrade_inhibit.lock"
	[ -n "$_gen" ] || return 1
	_dd_inhibit_release_worker() {
		local _rel_rc=0 _itry=0 _irc=0 _cur_tok="" _p=0 _max_p="${DOANDUY_PRERM_MAX_BUSY_POLLS:-18}"
		[ "$_wait_s" -gt 0 ] 2>/dev/null && sleep "$_wait_s"
		case "$_gen" in
			prerm:*)
				while _dd_pkg_tx_active; do
					[ "$(cat "${DD_RUN_DIR}/upgrade_inhibit" 2>/dev/null || true)" = "$_gen" ] || return 0
					_p=$((_p + 1))
					if [ "$_p" -ge "$_max_p" ]; then
						command -v logger >/dev/null 2>&1 && logger -t luci-app-doanduy-modem -p daemon.warn "prerm: package transaction still active after ${_max_p} checks; keeping upgrade_inhibit" 2>/dev/null || true
						return 75
					fi
					if [ "$_wait_s" -gt 0 ] 2>/dev/null; then
						sleep "$_wait_s"
					else
						usleep 100000 2>/dev/null || sleep 1
					fi
				done
				;;
		esac
		mkdir -p "${DD_LOCK_DIR:-/var/lock}" 2>/dev/null || true
		(
			if command -v flock >/dev/null 2>&1; then
				{ command exec 6>"$_lk"; } 2>/dev/null || exit 1
				local _wi=0
				while ! flock -x -n 6 2>/dev/null; do
					_wi=$((_wi + 1))
					[ "$_wi" -ge 50 ] && exit 1
					usleep 100000 2>/dev/null || sleep 1
				done
			fi
			[ -n "$_gen" ] || exit 1
			_cur_tok=$(cat "${DD_RUN_DIR}/upgrade_inhibit" 2>/dev/null || true)
			if [ -z "$_cur_tok" ] || [ "$_cur_tok" != "$_gen" ]; then
				exit 2
			fi
			case "$_gen" in
				prerm:*) _dd_pkg_tx_active && exit 75 ;;
			esac
			rm -f "${DD_RUN_DIR}/upgrade_inhibit" 2>/dev/null || exit 1
			[ ! -e "${DD_RUN_DIR}/upgrade_inhibit" ] || exit 1
			exit 0
		) || _rel_rc=$?
		if [ "$_rel_rc" -eq 2 ]; then
			return 0
		elif [ "$_rel_rc" -eq 75 ]; then
			command -v logger >/dev/null 2>&1 && logger -t luci-app-doanduy-modem -p daemon.warn "prerm: transaction became active before unlink; keeping upgrade_inhibit" 2>/dev/null || true
			return 75
		elif [ "$_rel_rc" -ne 0 ]; then
			command -v logger >/dev/null 2>&1 && logger -t luci-app-doanduy-modem -p daemon.warn "postinst: failed to clear upgrade_inhibit (rc=$_rel_rc)" 2>/dev/null || true
			return 1
		fi
		# FD 6 lock is now released BEFORE invoking AdShield; run bounded logged reconcile.
		if [ ! -f /var/run/doanduy_auto.stopped ] && [ -x "$_ad_bin" ]; then
			_itry=0
			while [ "$_itry" -lt 3 ]; do
				_itry=$((_itry + 1))
				[ ! -f "${DD_RUN_DIR}/upgrade_inhibit" ] && [ ! -f /var/run/doanduy_auto.stopped ] || return 0
				_irc=0
				if [ -f "${_msf}.adshield_restore" ]; then
					"$_ad_bin" restore_if_pending >/dev/null 2>&1 || _irc=$?
				else
					"$_ad_bin" refresh_firewall >/dev/null 2>&1 || _irc=$?
				fi
				[ "$_irc" -eq 0 ] || [ "$_irc" -eq 2 ] && return 0
				[ "$_itry" -lt 3 ] && sleep "${DOANDUY_UPGRADE_RECONCILE_SLEEP:-2}"
			done
			command -v logger >/dev/null 2>&1 && logger -t luci-app-doanduy-modem -p daemon.warn "postinst: AdShield reconcile failed after upgrade_inhibit release (rc=$_irc)" 2>/dev/null || true
			return "$_irc"
		fi
	}
	if [ "${DOANDUY_UPGRADE_INHIBIT_SYNC:-0}" = "1" ]; then
		_dd_inhibit_release_worker
	else
		( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _dd_inhibit_release_worker ) </dev/null >/dev/null 2>&1 &
	fi
}

_dd_stage_prerm_recovery() {
	local _tmp="" _my_uid="" _f_uid=""
	if ! _dd_ensure_run_dir; then
		logger -t luci-app-doanduy-modem -p daemon.err "prerm: private run dir verification failed ($DD_RUN_DIR); refusing to stage recovery cron" 2>/dev/null || true
		return 1
	fi
	_tmp="${DD_PRERM_CLEANUP}.tmp.$$"
	rm -f "$_tmp" 2>/dev/null || true
	(
		umask 077
		( set -C; : > "$_tmp" ) 2>/dev/null || exit 1
		cat << 'EOF_CLEANUP' > "$_tmp"
#!/bin/sh
# Self-contained post-removal cleanup using ONLY stock OS binaries (for APK post-hook purge recovery).
# Refuses to act if luci-app-doanduy-modem is still installed (e.g., aborted opkg remove / upgrade).
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

SELF_SCRIPT="$0"
DM_PENDING_FLAG="$(dirname "$SELF_SCRIPT")/prerm_dnsmasq_pending"
LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
CRON_FILE="${DOANDUY_CRONTAB_FILE:-/etc/crontabs/root}"
SLOTS_FILE="${DOANDUY_MWAN_SLOTS:-/etc/doanduy_mwan.slots}"
OWNED_TABLES_FILE="${DOANDUY_MWAN_OWNED_TABLES:-/var/run/doanduy_mwan/owned_tables}"
OWNED_ROUTES_DIR="${DOANDUY_MWAN_OWNED_ROUTES_DIR:-$(dirname "$OWNED_TABLES_FILE")}"
BANK_PATHS_FILE="${DOANDUY_MWAN_BANK_PATHS:-/etc/doanduy_mwan_banking_paths}"
PKG_HOOK_PROBE="${DD_PKG_HOOK_PROBE:-/usr/lib/doanduy_pkg_hooks.sh}"
APK_DB="${APK_INSTALLED_DB:-/lib/apk/db/installed}"
OPKG_DB="${OPKG_STATUS_DB:-/usr/lib/opkg/status}"
OPKG_LOCK_FILE="${OPKG_LOCK_FILE:-/var/lock/opkg.lock}"
APK_LOCK_FILE="${APK_LOCK_FILE:-/lib/apk/db/lock}"

_self_disarm_and_exit() {
	local _cdir="" _ctmp=""
	_cdir=$(dirname "$CRON_FILE")
	mkdir -p "$LOCK_DIR" "$_cdir" "$(dirname "$SELF_SCRIPT")" 2>/dev/null || exit 1
	local _cr_pend="$(dirname "$SELF_SCRIPT")/prerm_cron_reload_pending" _need_reload=0
	(
		umask 077
		mkdir -p "$LOCK_DIR" "$_cdir" 2>/dev/null || exit 1
		if command -v flock >/dev/null 2>&1; then
			{ command exec 9>"${LOCK_DIR}/doanduy_crontab.lock"; } 2>/dev/null || exit 1
			_i=0
			while ! flock -x -n 9 2>/dev/null; do
				_i=$((_i + 1))
				[ "$_i" -ge 30 ] && exit 1
				sleep 1
			done
		fi
		[ -f "$_cr_pend" ] && _need_reload=1
		if [ -f "$CRON_FILE" ] && [ ! -L "$CRON_FILE" ] && [ -r "$CRON_FILE" ] && grep -Eq '(prerm_cleanup\.sh|/usr/bin/adshield update|/usr/bin/doanduy_access sync|/usr/bin/daily_vip_renew\.sh|/usr/bin/doanduy_ota cron_tick|refresh_ip_dns|cron\.daily|wan_refresh)' "$CRON_FILE" 2>/dev/null; then
			( umask 077; : > "$_cr_pend" ) 2>/dev/null || exit 1
			_ctmp=$(mktemp "${_cdir}/.root.dd.XXXXXX" 2>/dev/null || true)
			if [ -n "$_ctmp" ] && [ -f "$_ctmp" ]; then
				_grc=0
				grep -Ev '(prerm_cleanup\.sh|/usr/bin/adshield update|/usr/bin/doanduy_access sync|/usr/bin/daily_vip_renew\.sh|/usr/bin/doanduy_ota cron_tick)' "$CRON_FILE" > "$_ctmp" 2>/dev/null || _grc=$?
				if [ "$_grc" -eq 1 ]; then
					: > "$_ctmp" 2>/dev/null || _grc=2
				fi
				if [ "$_grc" -le 1 ]; then
					chmod 600 "$_ctmp" 2>/dev/null || true
					if mv -f "$_ctmp" "$CRON_FILE" 2>/dev/null; then
						_need_reload=1
					else
						rm -f "$_ctmp" 2>/dev/null || true
						exit 1
					fi
				else
					rm -f "$_ctmp" 2>/dev/null || true
					exit 1
				fi
			else
				exit 1
			fi
		fi
		if [ "$_need_reload" = "1" ] && [ -x /etc/init.d/cron ] && [ -z "${DOANDUY_SKIP_CRON_RELOAD:-}" ]; then
			/etc/init.d/cron reload >/dev/null 2>&1 4<&- 5<&- 9>&- || /etc/init.d/cron restart >/dev/null 2>&1 4<&- 5<&- 9>&- || exit 1
		fi
		rm -f "$_cr_pend" 2>/dev/null || true
	) || exit 1
	rm -f "$SELF_SCRIPT" "$DM_PENDING_FLAG" "$_cr_pend" /tmp/dd_prerm_cleanup.sh 2>/dev/null || true
	exit 0
}

# Hold shared package-manager locks in the main shell across BOTH absence verification AND destructive teardown!
if command -v flock >/dev/null 2>&1; then
	if [ -f "$OPKG_LOCK_FILE" ]; then
		{ command exec 4<"$OPKG_LOCK_FILE"; } 2>/dev/null || exit 1
		flock -s -n 4 2>/dev/null || exit 1
	fi
	if [ -f "$APK_LOCK_FILE" ]; then
		{ command exec 5<"$APK_LOCK_FILE"; } 2>/dev/null || exit 1
		flock -s -n 5 2>/dev/null || exit 1
	fi
fi

# Gate ALL destructive teardown on CONFIRMED ABSENCE of luci-app-doanduy-modem!
_pkg_installed=0
if command -v apk >/dev/null 2>&1; then
	apk info -e luci-app-doanduy-modem >/dev/null 2>&1 && _pkg_installed=1
fi
if [ "$_pkg_installed" = "0" ] && [ -r "$APK_DB" ]; then
	grep -Fxq 'P:luci-app-doanduy-modem' "$APK_DB" 2>/dev/null && _pkg_installed=1
fi
if [ "$_pkg_installed" = "0" ] && command -v opkg >/dev/null 2>&1; then
	opkg status luci-app-doanduy-modem 2>/dev/null | grep -q 'Status:.*installed' && _pkg_installed=1
fi
if [ "$_pkg_installed" = "0" ] && [ -r "$OPKG_DB" ]; then
	awk 'BEGIN{RS=""} /^Package:[[:space:]]*luci-app-doanduy-modem(\n|$)/ && /Status:[^\n]*installed/{found=1} END{exit !found}' "$OPKG_DB" 2>/dev/null && _pkg_installed=1
fi
if [ "$_pkg_installed" = "0" ] && [ -x "$PKG_HOOK_PROBE" ]; then
	_pkg_installed=1
fi
if [ "$_pkg_installed" = "1" ]; then
	# Package is still installed (aborted opkg remove or completed upgrade): self-disarm with ZERO teardown!
	_self_disarm_and_exit
fi

_remain=0

# 1) Verified nftables teardown (exact IPv6 guard table name: ip6 doanduy_mwan6!)
if command -v nft >/dev/null 2>&1; then
	_nt_out=""
	if _nt_out=$(nft list tables 2>/dev/null); then
		for _t in "ip doanduy_mwan" "ip6 doanduy_mwan6" "inet doanduy_mwan" "inet adshield" "inet doanduy_access"; do
			if printf '%s\n' "$_nt_out" | grep -qx "table ${_t}"; then
				nft delete table $_t >/dev/null 2>&1 || true
			fi
		done
		if _nt_out=$(nft list tables 2>/dev/null); then
			for _t in "ip doanduy_mwan" "ip6 doanduy_mwan6" "inet doanduy_mwan" "inet adshield" "inet doanduy_access"; do
				printf '%s\n' "$_nt_out" | grep -qx "table ${_t}" && _remain=1
			done
		else
			_remain=1
		fi
	else
		_remain=1
	fi
fi

# 2) Exact ownership-predicated ip rule & route cleanup (NEVER delete foreign proto 199 rules or flush foreign table 115!)
_dump_tbl_folded() {
	local _t="$1" _out=""
	_fold() {
		awk -v want="$1" -v allmode="$2" '
		BEGIN {
			tmap["main"] = "254"; tmap["local"] = "255"; tmap["default"] = "253"; tmap["unspec"] = "0"
			while ((getline l < "/etc/iproute2/rt_tables") > 0) {
				sub(/#.*/, "", l)
				if (split(l, f, /[ \t]+/) >= 2 && f[1] ~ /^[0-9]+$/) tmap[f[2]] = f[1]
			}
			close("/etc/iproute2/rt_tables")
			want_num = (want in tmap) ? tmap[want] : want
			cur = ""; in_want = 0
		}
		function flush_cur() {
			if (cur != "" && in_want) print cur
			cur = ""; in_want = 0
		}
		/^[ \t]*$/ { next }
		/^[ \t]+/ {
			if (in_want && cur != "") {
				s = $0; gsub(/^[ \t]+|[ \t]+$/, "", s); gsub(/[ \t]+/, " ", s)
				cur = cur " " s
			}
			next
		}
		{
			flush_cur()
			line = $0
			sub(/^[ \t]*unicast[ \t]+/, "", line)
			if (allmode == "1") {
				n = split(line, a, /[ \t]+/)
				tt = ""
				for (i = 1; i <= n; i++) {
					if (a[i] == "table" && i < n) { tt = a[i+1]; break }
				}
				tn = (tt == "") ? "254" : ((tt in tmap) ? tmap[tt] : tt)
				if (tn != want_num) { in_want = 0; next }
				gsub(/(^|[ \t])table[ \t]+[^ \t]+([ \t]|$)/, " ", line)
			}
			gsub(/[ \t]+/, " ", line); sub(/^ /, "", line); sub(/ $/, "", line)
			cur = line; in_want = 1
		}
		END { flush_cur() }
		'
	}
	if _out=$(ip -4 -d -N route show table "$_t" 2>/dev/null) || _out=$(ip -4 -N route show table "$_t" 2>/dev/null) || _out=$(ip -4 -d route show table "$_t" 2>/dev/null) || _out=$(ip -4 route show table "$_t" 2>/dev/null); then
		[ -n "$_out" ] && printf '%s\n' "$_out" | _fold "$_t" 0
		return 0
	fi
	if _out=$(ip -4 -d -N route show table all 2>/dev/null) || _out=$(ip -4 -N route show table all 2>/dev/null) || _out=$(ip -4 -d route show table all 2>/dev/null) || _out=$(ip -4 route show table all 2>/dev/null); then
		[ -n "$_out" ] && printf '%s\n' "$_out" | _fold "$_t" 1
		return 0
	fi
	return 1
}

_is_mwan_owned_rule_line() {
	local _line="$1" _pr="" _norm="" _slot=0 _exp_tbl=0 _exp_hex="" _tok=""
	printf '%s\n' "$_line" | grep -qE '(^|[[:space:]])proto(col)?[[:space:]]+199([[:space:]]|$)' || return 1
	_pr=$(printf '%s' "$_line" | awk -F: '{print $1}' | tr -dc '0-9')
	[ -n "$_pr" ] || return 1
	_norm=$(printf '%s\n' "$_line" | sed -E 's/^[[:space:]]*[0-9]+:[[:space:]]*//; s/[[:space:]]+/ /g; s/[[:space:]]+$//; s/(^| )proto(col)? [^ ]+( |$)/ /g; s/[[:space:]]+/ /g; s/^ //; s/ $//')
	case "$_pr" in
		5279)
			printf '%s\n' "$_norm" | grep -qE '^from all iif lo (lookup (main|254) suppress_prefixlength 0|suppress_prefixlength 0 lookup (main|254))$' && {
				printf '5279|from all iif lo lookup main suppress_prefixlength 0\n'
				return 0
			}
			;;
		5298)
			_tok=$(printf '%s\n' "$_norm" | sed -nE 's/^from all (iif lo fwmark (0|0x0)\/0x0?f000000|fwmark (0|0x0)\/0x0?f000000 iif lo) lookup ([0-9]+)$/\4/p')
			if [ -n "$_tok" ] && [ "$_tok" -ge 101 ] && [ "$_tok" -le 114 ] 2>/dev/null; then
				printf '5298|from all iif lo fwmark 0/0x0f000000 lookup %s\n' "$_tok"
				return 0
			fi
			;;
		5315)
			printf '%s\n' "$_norm" | grep -qE '^from all fwmark 0x0?f000000/0x0?f000000 lookup 115$' && {
				printf '5315|fwmark 0x0f000000/0x0f000000 lookup 115\n'
				return 0
			}
			;;
		*)
			if [ "$_pr" -ge 5281 ] && [ "$_pr" -le 5294 ] 2>/dev/null; then
				_slot=$((_pr - 5280))
				_exp_tbl=$((200 + _slot))
				_tok=$(printf '%s\n' "$_norm" | sed -nE "s/^from ([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)(\/32)? lookup ${_exp_tbl}$/\1/p")
				if [ -n "$_tok" ]; then
					printf '%s|from %s lookup %s\n' "$_pr" "$_tok" "$_exp_tbl"
					return 0
				fi
			elif [ "$_pr" -ge 5301 ] && [ "$_pr" -le 5314 ] 2>/dev/null; then
				_slot=$((_pr - 5300))
				_exp_tbl=$((100 + _slot))
				_exp_hex=$(printf '%x' "$_slot")
				if printf '%s\n' "$_norm" | grep -qE "^from all fwmark 0x0?${_exp_hex}000000/0x0?f000000 lookup ${_exp_tbl}$"; then
					printf '%s|fwmark 0x0%s000000/0x0f000000 lookup %s\n' "$_pr" "$_exp_hex" "$_exp_tbl"
					return 0
				fi
			fi
			;;
	esac
	return 1
}

_has_preceding_foreign_proto199_rule() {
	local _target_pr="$1" _target_raw="$2" _all_rules="$3" _line="" _lpr=""
	while IFS= read -r _line; do
		[ -n "$_line" ] || continue
		[ "$_line" = "$_target_raw" ] && return 1
		_lpr=$(printf '%s' "$_line" | awk -F: '{print $1}' | tr -dc '0-9')
		[ "$_lpr" = "$_target_pr" ] || continue
		if ! _is_mwan_owned_rule_line "$_line" >/dev/null 2>&1 && \
		   printf '%s\n' "$_line" | grep -qE '(^|[[:space:]])proto(col)?[[:space:]]+199([[:space:]]|$)'; then
			return 0
		fi
	done <<EOF_PFR
$_all_rules
EOF_PFR
	return 1
}

_is_mwan_owned_route_line() {
	local _tb="$1" _rline="$2" _t115_owned="$3" _dst="" _udst="" _dev="" _via="" _src="" _scp="" _met=""
	local _ownf="${OWNED_ROUTES_DIR}/owned_routes_${_tb}" _desf="${OWNED_ROUTES_DIR}/desired_routes_${_tb}"
	local _rf="" _rkind="" _r2="" _r3="" _r4="" _r5=""
	printf '%s\n' "$_rline" | grep -qE '(^|[[:space:]])proto(col)?[[:space:]]+199([[:space:]]|$)' || return 1
	printf '%s\n' "$_rline" | grep -qE '(^|[[:space:]])nexthop([[:space:]]|$)' && return 1
	[ -r "$_ownf" ] || [ -r "$_desf" ] || return 1
	_dst=$(printf '%s' "$_rline" | awk '{print $1}')
	_udst=$(printf '%s' "$_rline" | awk '{print $2}')
	_dev=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="dev" && i<NF){print $(i+1); exit}}')
	_via=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="via" && i<NF){print $(i+1); exit}}')
	_src=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="src" && i<NF){print $(i+1); exit}}')
	_scp=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="scope" && i<NF){print $(i+1); exit}}')
	_met=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="metric" && i<NF){print $(i+1); exit}}')
	for _rf in "$_ownf" "$_desf"; do
		[ -r "$_rf" ] || continue
		while IFS='|' read -r _rkind _r2 _r3 _r4 _r5; do
			[ -n "$_rkind" ] || continue
			case "$_rkind" in
				default)
					[ "$_tb" != "115" ] || continue
					[ "$_dst" = "default" ] || continue
					[ -n "$_dev" ] && [ "$_dev" = "$_r2" ] || continue
					case "$_scp" in ""|0|universe) ;; *) continue ;; esac
					[ -z "$_met" ] || [ "$_met" = "0" ] || continue
					if [ "$_r4" = "0.0.0.0" ]; then
						[ -z "$_via" ] || continue
					else
						[ "$_via" = "$_r4" ] || continue
					fi
					if [ -n "$_r3" ]; then
						[ "$_src" = "$_r3" ] || continue
					else
						[ -z "$_src" ] || continue
					fi
					return 0
					;;
				lan|wan_net)
					[ "$_dst" = "$_r2" ] && [ -n "$_dev" ] && [ "$_dev" = "$_r3" ] && [ -z "$_via" ] || continue
					case "$_scp" in ""|link|253) ;; *) continue ;; esac
					[ -z "$_met" ] || [ "$_met" = "0" ] || continue
					if [ -n "$_r4" ]; then
						[ "$_src" = "$_r4" ] || continue
					else
						[ -z "$_src" ] || continue
					fi
					if [ "$_tb" = "115" ]; then
						[ "$_t115_owned" = "1" ] || [ -r "$_ownf" ] || [ -r "$_desf" ] || continue
					fi
					return 0
					;;
				unreach)
					[ "$_dst" = "unreachable" ] || continue
					{ [ "$_udst" = "default" ] || [ "$_udst" = "0.0.0.0/0" ]; } || continue
					[ -z "$_via" ] && [ -z "$_dev" ] || continue
					[ "${_met:-0}" = "${_r2:-0}" ] || continue
					return 0
					;;
			esac
		done < "$_rf"
	done
	return 1
}

_owned_r5315=0
_t115_explicit_owned=0
if command -v ip >/dev/null 2>&1; then
	_rules=""
	if _rules=$(ip -4 -d -N rule show 2>/dev/null); then
		while IFS= read -r _rl; do
			[ -n "$_rl" ] || continue
			_spec=$(_is_mwan_owned_rule_line "$_rl" || true)
			if [ -n "$_spec" ]; then
				_pr="${_spec%%|*}"
				_sel="${_spec#*|}"
				[ "$_pr" = "5315" ] && _owned_r5315=1
				if _has_preceding_foreign_proto199_rule "$_pr" "$_rl" "$_rules"; then
					_remain=1
					continue
				fi
				# shellcheck disable=SC2086
				ip -4 rule del prio "$_pr" proto 199 $_sel 2>/dev/null || true
			fi
		done <<EOF_RDEL
$_rules
EOF_RDEL
		if _rules2=$(ip -4 -d -N rule show 2>/dev/null); then
			_still_r=0
			while IFS= read -r _rl2; do
				[ -n "$_rl2" ] || continue
				if _is_mwan_owned_rule_line "$_rl2" >/dev/null 2>&1; then
					_still_r=1
					break
				fi
			done <<EOF_RCHK
$_rules2
EOF_RCHK
			[ "$_still_r" = "1" ] && _remain=1
		else
			_remain=1
		fi
	else
		_remain=1
	fi

	# Scan ONLY tables recorded in slots/owned_tables (plus 115 ONLY when owned or rule 5315 was ours) and delete ONLY MWAN-owned routes!
	_cand_tbls=""
	if [ -r "$SLOTS_FILE" ]; then
		_stbls=$(awk -F= '$2 ~ /^[0-9]+$/ && $2>=1 && $2<=14 {print 100+$2; print 200+$2}' "$SLOTS_FILE" 2>/dev/null || true)
		_cand_tbls="${_cand_tbls} ${_stbls}"
	fi
	if [ -r "$OWNED_TABLES_FILE" ]; then
		_otbls=$(awk '$1 ~ /^[0-9]+$/ && (($1>=101 && $1<=115) || ($1>=201 && $1<=214)) {print $1}' "$OWNED_TABLES_FILE" 2>/dev/null || true)
		_cand_tbls="${_cand_tbls} ${_otbls}"
		grep -Fqx '115' "$OWNED_TABLES_FILE" 2>/dev/null && _t115_explicit_owned=1
	fi
	[ "$_owned_r5315" = "1" ] && _cand_tbls="${_cand_tbls} 115"
	_cand_tbls=$(printf '%s\n' $_cand_tbls | sort -u)
	for _tb in $_cand_tbls; do
		[ -n "$_tb" ] || continue
		_dump=$(_dump_tbl_folded "$_tb" 2>/dev/null) || { _remain=1; continue; }
		[ -n "$_dump" ] || continue
		while IFS= read -r _rline; do
			[ -n "$_rline" ] || continue
			_is_mwan_owned_route_line "$_tb" "$_rline" "$_t115_explicit_owned" || continue
			_dst=$(printf '%s' "$_rline" | awk '{print $1}')
			_dev=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="dev" && i<NF){print $(i+1); exit}}')
			_via=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="via" && i<NF){print $(i+1); exit}}')
			_scp=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="scope" && i<NF){print $(i+1); exit}}')
			_met=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="metric" && i<NF){print $(i+1); exit}}')
			_src=$(printf '%s' "$_rline" | awk '{for(i=1;i<=NF;i++) if($i=="src" && i<NF){print $(i+1); exit}}')
			case "$_scp" in 253) _scp=link ;; 254) _scp=host ;; 255) _scp=nowhere ;; 0) _scp=global ;; esac
			case "$_dst" in
				unreachable)
					if [ -n "$_met" ] && [ "$_met" != "0" ]; then
						ip -4 route del unreachable 0.0.0.0/0 metric "$_met" proto 199 table "$_tb" 2>/dev/null || \
						ip -4 route del unreachable default metric "$_met" proto 199 table "$_tb" 2>/dev/null || true
					else
						ip -4 route del unreachable 0.0.0.0/0 proto 199 table "$_tb" 2>/dev/null || \
						ip -4 route del unreachable default proto 199 table "$_tb" 2>/dev/null || true
					fi
					;;
				default)
					if [ -n "$_dev" ]; then
						ip -4 route del default ${_via:+via "$_via"} dev "$_dev" ${_scp:+scope "$_scp"} ${_src:+src "$_src"} metric "${_met:-0}" proto 199 table "$_tb" 2>/dev/null || \
						{ [ -z "$_met" ] && ip -4 route del default ${_via:+via "$_via"} dev "$_dev" ${_scp:+scope "$_scp"} ${_src:+src "$_src"} proto 199 table "$_tb" 2>/dev/null; } || true
					fi
					;;
				*)
					if [ -n "$_dst" ] && [ -n "$_dev" ]; then
						ip -4 route del "$_dst" dev "$_dev" ${_scp:+scope "$_scp"} ${_src:+src "$_src"} metric "${_met:-0}" proto 199 table "$_tb" 2>/dev/null || \
						{ [ -z "$_met" ] && ip -4 route del "$_dst" dev "$_dev" ${_scp:+scope "$_scp"} ${_src:+src "$_src"} proto 199 table "$_tb" 2>/dev/null; } || true
					fi
					;;
			esac
		done <<EOF_RTDEL
$_dump
EOF_RTDEL
		if _dump2=$(_dump_tbl_folded "$_tb" 2>/dev/null); then
			while IFS= read -r _rline2; do
				[ -n "$_rline2" ] || continue
				if _is_mwan_owned_route_line "$_tb" "$_rline2" "$_t115_explicit_owned"; then
					_remain=1
					break
				fi
			done <<EOF_RTCHK
$_dump2
EOF_RTCHK
		else
			_remain=1
		fi
	done
fi

# 3) Remove package DNS fragments (write-ahead pending marker BEFORE unlinking!) and restart dnsmasq if changed
_dm_changed=0
_ensure_dm_pending() {
	[ -f "$DM_PENDING_FLAG" ] && return 0
	mkdir -p "$(dirname "$DM_PENDING_FLAG")" 2>/dev/null || return 1
	( umask 077; : > "$DM_PENDING_FLAG" ) 2>/dev/null || return 1
	[ -f "$DM_PENDING_FLAG" ]
}
for _d in /tmp/dnsmasq.d /tmp/dnsmasq.*.d; do
	[ -d "$_d" ] || continue
	for _fn in adblock.conf clean_dns.conf doh_shield.conf 99-doanduy-clean-dns.conf doanduy_mwan_banking.conf 99-doanduy-mwan-banking.conf upstream_failover.conf; do
		if [ -e "${_d}/${_fn}" ] || [ -L "${_d}/${_fn}" ]; then
			if ! _ensure_dm_pending; then
				_remain=1
				continue
			fi
			if rm -f "${_d}/${_fn}" 2>/dev/null && [ ! -e "${_d}/${_fn}" ] && [ ! -L "${_d}/${_fn}" ]; then
				_dm_changed=1
			else
				_remain=1
			fi
		fi
	done
done
_bp_all_gone=1
if [ -e "$BANK_PATHS_FILE" ] || [ -L "$BANK_PATHS_FILE" ]; then
	_bp_raw=""
	if [ -f "$BANK_PATHS_FILE" ] && [ ! -L "$BANK_PATHS_FILE" ] && [ -r "$BANK_PATHS_FILE" ] && _bp_raw=$(cat "$BANK_PATHS_FILE" 2>/dev/null); then
		while IFS= read -r _bp || [ -n "$_bp" ]; do
			[ -n "$_bp" ] && { [ -e "$_bp" ] || [ -L "$_bp" ]; } || continue
			if ! _ensure_dm_pending; then
				_bp_all_gone=0
				_remain=1
				continue
			fi
			if rm -f "$_bp" 2>/dev/null && [ ! -e "$_bp" ] && [ ! -L "$_bp" ]; then
				_dm_changed=1
			else
				_bp_all_gone=0
				_remain=1
			fi
		done <<EOF_BP_RAW
$_bp_raw
EOF_BP_RAW
	else
		_bp_all_gone=0
		_remain=1
	fi
fi
rm -f /tmp/hosts/adblock /tmp/adshield_nft.conf /etc/nftables.d/adshield.nft 2>/dev/null || true
if { [ "$_dm_changed" = "1" ] || [ -f "$DM_PENDING_FLAG" ]; } && [ -x /etc/init.d/dnsmasq ]; then
	if (
		mkdir -p "$LOCK_DIR" 2>/dev/null || true
		if command -v flock >/dev/null 2>&1; then
			{ command exec 7>"${LOCK_DIR}/doanduy_dnsmasq.lock"; } 2>/dev/null || exit 1
			_i=0
			while ! flock -x -n 7 2>/dev/null; do
				_i=$((_i + 1))
				[ "$_i" -ge 30 ] && exit 1
				sleep 1
			done
		fi
		_dm_svc_mode=$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null || true)
		if [ "$_dm_svc_mode" = "l2_node" ] || { [ -f /tmp/doanduy_mesh_node_paused ] && [ "$_dm_svc_mode" != "l3_node" ]; } || ! /etc/init.d/dnsmasq enabled >/dev/null 2>&1; then
			exit 0
		fi
		/etc/init.d/dnsmasq restart </dev/null >/dev/null 2>&1 4<&- 5<&- 7>&- || /etc/init.d/dnsmasq reload </dev/null >/dev/null 2>&1 4<&- 5<&- 7>&-
	); then
		rm -f "$DM_PENDING_FLAG" 2>/dev/null || true
	else
		_remain=1
	fi
elif [ "$_dm_changed" = "1" ]; then
	rm -f "$DM_PENDING_FLAG" 2>/dev/null || true
fi
# 4) Recover leftover Wired Mesh WAN snapshot / mesh_uplink if prerm unmesh was interrupted
_mesh_remain=0
if [ -f /etc/config/doanduy_mesh_wired_wan ] || [ -n "$(uci -q get network.mesh_uplink 2>/dev/null || true)" ] || [ -n "$(uci -q get firewall.mesh_uplink_zone 2>/dev/null || true)" ]; then
	if [ -x /usr/bin/auto_mesh ]; then
		/usr/bin/auto_mesh unmesh </dev/null >/dev/null 2>&1 || _mesh_remain=1
	else
		_mwan_snap=$(cat /etc/config/doanduy_mesh_wired_wan 2>/dev/null || true)
		_mw_en=0; _mw6_en=0
		_pw_v=$(printf '%s\n' "$_mwan_snap" | awk -F= '$1=="prev_wan_dis"{print $2; exit}')
		_pw6_v=$(printf '%s\n' "$_mwan_snap" | awk -F= '$1=="prev_wan6_dis"{print $2; exit}')
		if [ -n "$_pw_v" ] || [ -n "$_pw6_v" ]; then
			[ "$_pw_v" != "1" ] && _mw_en=1
			[ -n "$_pw6_v" ] && [ "$_pw6_v" != "1" ] && _mw6_en=1
		else
			case "$_mwan_snap" in *'|wan_dis=0'*) _mw_en=1 ;; *'|'*) ;; *) _mw_en=1 ;; esac
			case "$_mwan_snap" in *'|wan6_dis=0'*) _mw6_en=1 ;; esac
		fi
		_net_ok=1
		uci -q delete network.mesh_uplink 2>/dev/null || true
		[ "$_mw_en" = "1" ] && [ -n "$(uci -q get network.wan 2>/dev/null || true)" ] && { uci -q set network.wan.disabled='0' 2>/dev/null || _net_ok=0; }
		[ "$_mw6_en" = "1" ] && [ -n "$(uci -q get network.wan6 2>/dev/null || true)" ] && { uci -q set network.wan6.disabled='0' 2>/dev/null || _net_ok=0; }
		# Restore full pre_mesh_lan snapshot (including dns & force_link!) if auto_mesh was already removed before fallback
		_m_owned_lan=$(uci -q get doanduy_mesh.mesh.mesh_owned_lan 2>/dev/null || true)
		_m_pre_ip=$(uci -q get doanduy_mesh.mesh.pre_mesh_lan_ip 2>/dev/null || true)
		if [ "$_m_owned_lan" = "1" ] || [ -n "$_m_pre_ip" ]; then
			_m_pre_nm=$(uci -q get doanduy_mesh.mesh.pre_mesh_lan_netmask 2>/dev/null || true)
			_m_pre_gw=$(uci -q get doanduy_mesh.mesh.pre_mesh_lan_gateway 2>/dev/null || true)
			_m_pre_dns=$(uci -q get doanduy_mesh.mesh.pre_mesh_lan_dns 2>/dev/null || true)
			_m_pre_met=$(uci -q get doanduy_mesh.mesh.pre_mesh_lan_metric 2>/dev/null || true)
			_m_pre_fl=$(uci -q get doanduy_mesh.mesh.pre_mesh_lan_force_link 2>/dev/null || true)
			[ -n "$_m_pre_ip" ] && [ "$_m_pre_ip" != "__unset__" ] && { uci -q set "network.lan.ipaddr=$_m_pre_ip" 2>/dev/null || _net_ok=0; }
			[ -n "$_m_pre_nm" ] && [ "$_m_pre_nm" != "__unset__" ] && { uci -q set "network.lan.netmask=$_m_pre_nm" 2>/dev/null || _net_ok=0; }
			if [ "$_m_pre_gw" = "__unset__" ] || [ -z "$_m_pre_gw" ]; then uci -q delete network.lan.gateway 2>/dev/null || true; else uci -q set "network.lan.gateway=$_m_pre_gw" 2>/dev/null || _net_ok=0; fi
			uci -q delete network.lan.dns 2>/dev/null || true
			if [ -n "$_m_pre_dns" ] && [ "$_m_pre_dns" != "__unset__" ]; then
				for _mdn in $_m_pre_dns; do
					[ -n "$_mdn" ] && { uci -q add_list "network.lan.dns=$_mdn" 2>/dev/null || _net_ok=0; }
				done
			fi
			if [ "$_m_pre_met" = "__unset__" ] || [ -z "$_m_pre_met" ]; then uci -q delete network.lan.metric 2>/dev/null || true; else uci -q set "network.lan.metric=$_m_pre_met" 2>/dev/null || _net_ok=0; fi
			if [ "$_m_pre_fl" = "__unset__" ] || [ -z "$_m_pre_fl" ]; then uci -q delete network.lan.force_link 2>/dev/null || true; else uci -q set "network.lan.force_link=$_m_pre_fl" 2>/dev/null || _net_ok=0; fi
		fi
		uci -q commit network 2>/dev/null || _net_ok=0
		if [ "$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_saved 2>/dev/null || echo 0)" = "1" ]; then
			_m_ign=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_ignore 2>/dev/null || true)
			_m_st=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_start 2>/dev/null || true)
			_m_lt=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_leasetime 2>/dev/null || true)
			_m_ra=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_ra 2>/dev/null || true)
			_m_dv6=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_dhcpv6 2>/dev/null || true)
			_m_rad=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_ra_default 2>/dev/null || true)
			_m_rft=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_ra_flags_type 2>/dev/null || true)
			_m_rfv=$(uci -q get doanduy_mesh.mesh.pre_mesh_dhcp_ra_flags 2>/dev/null || true)
			if [ "$_m_ign" = "__unset__" ]; then uci -q delete dhcp.lan.ignore 2>/dev/null || true; elif [ -n "$_m_ign" ]; then uci -q set "dhcp.lan.ignore=$_m_ign" 2>/dev/null || _net_ok=0; fi
			if [ "$_m_st" = "__unset__" ]; then uci -q delete dhcp.lan.start 2>/dev/null || true; elif [ -n "$_m_st" ]; then uci -q set "dhcp.lan.start=$_m_st" 2>/dev/null || _net_ok=0; fi
			if [ "$_m_lt" = "__unset__" ]; then uci -q delete dhcp.lan.leasetime 2>/dev/null || true; elif [ -n "$_m_lt" ]; then uci -q set "dhcp.lan.leasetime=$_m_lt" 2>/dev/null || _net_ok=0; fi
			if [ "$_m_ra" = "__unset__" ]; then uci -q delete dhcp.lan.ra 2>/dev/null || true; elif [ -n "$_m_ra" ]; then uci -q set "dhcp.lan.ra=$_m_ra" 2>/dev/null || _net_ok=0; fi
			if [ "$_m_dv6" = "__unset__" ]; then uci -q delete dhcp.lan.dhcpv6 2>/dev/null || true; elif [ -n "$_m_dv6" ]; then uci -q set "dhcp.lan.dhcpv6=$_m_dv6" 2>/dev/null || _net_ok=0; fi
			if [ "$_m_rad" = "__unset__" ]; then uci -q delete dhcp.lan.ra_default 2>/dev/null || true; elif [ -n "$_m_rad" ]; then uci -q set "dhcp.lan.ra_default=$_m_rad" 2>/dev/null || _net_ok=0; fi
			uci -q delete dhcp.lan.ra_flags 2>/dev/null || true
			uci -q delete dhcp.mesh_uplink 2>/dev/null || true
			if [ "$_m_rft" = "list" ] && [ -n "$_m_rfv" ]; then
				for _rf in $_m_rfv; do uci -q add_list "dhcp.lan.ra_flags=$_rf" 2>/dev/null || _net_ok=0; done
			elif [ -n "$_m_rfv" ] && [ "$_m_rfv" != "__unset__" ]; then
				uci -q set "dhcp.lan.ra_flags=$_m_rfv" 2>/dev/null || _net_ok=0
			fi
			uci -q commit dhcp 2>/dev/null || _net_ok=0
			if [ -x /etc/init.d/dnsmasq ]; then
				/etc/init.d/dnsmasq restart >/dev/null 2>&1 || _net_ok=0
			fi
		elif [ -n "$(uci -q get dhcp.mesh_uplink 2>/dev/null || true)" ]; then
			uci -q delete dhcp.mesh_uplink 2>/dev/null || true
			uci -q commit dhcp 2>/dev/null || _net_ok=0
			if [ -x /etc/init.d/dnsmasq ]; then
				/etc/init.d/dnsmasq restart >/dev/null 2>&1 || _net_ok=0
			fi
		fi
		if [ -f /etc/config/doanduy_mesh_saved_svc ] && [ -x /etc/init.d/odhcpd ]; then
			_m_odh_v=$(awk -F= '$1=="odhcpd"{print $2; exit}' /etc/config/doanduy_mesh_saved_svc 2>/dev/null || true)
			if [ "$_m_odh_v" = "1" ]; then
				/etc/init.d/odhcpd enable >/dev/null 2>&1 || _net_ok=0
				/etc/init.d/odhcpd start >/dev/null 2>&1 || _net_ok=0
			fi
		fi
		for _fs in mesh_uplink_zone mesh_lan_to_uplink mesh_uplink_to_lan mesh_uplink_allow_gw mesh_voice_dnat; do
			uci -q delete "firewall.${_fs}" 2>/dev/null || true
		done
		uci -q commit firewall 2>/dev/null || _net_ok=0
		if [ "$_net_ok" = "1" ] && { [ ! -x /etc/init.d/network ] || /etc/init.d/network reload >/dev/null 2>&1; } && { [ ! -x /etc/init.d/firewall ] || /etc/init.d/firewall reload >/dev/null 2>&1; }; then
			[ "$_mw_en" = "1" ] && [ -n "$(uci -q get network.wan 2>/dev/null || true)" ] && { ubus call network.interface.wan up >/dev/null 2>&1 || ifup wan >/dev/null 2>&1 || _mesh_remain=1; }
			[ "$_mw6_en" = "1" ] && [ -n "$(uci -q get network.wan6 2>/dev/null || true)" ] && { ubus call network.interface.wan6 up >/dev/null 2>&1 || ifup wan6 >/dev/null 2>&1 || _mesh_remain=1; }
			[ "$_net_ok" = "1" ] && [ "$_mesh_remain" = "0" ] && rm -f /etc/config/doanduy_mesh_wired_wan /etc/config/doanduy_mesh_wired_wan.dir_unsynced 2>/dev/null || true
		else
			_mesh_remain=1
		fi
	fi
fi
[ "$_mesh_remain" = "0" ] || _remain=1

if [ "$_remain" = "0" ] && [ "$_bp_all_gone" = "1" ]; then
	rm -f "$BANK_PATHS_FILE" "$OWNED_TABLES_FILE" "${OWNED_ROUTES_DIR}"/owned_routes_* "${OWNED_ROUTES_DIR}"/desired_routes_* 2>/dev/null || true
	_self_disarm_and_exit
fi
exit 1
EOF_CLEANUP
		chmod 700 "$_tmp" 2>/dev/null || exit 1
		mv -f "$_tmp" "$DD_PRERM_CLEANUP" 2>/dev/null || exit 1
		exit 0
	) || { rm -f "$_tmp" 2>/dev/null || true; return 1; }

	# Verify published recovery script is a real executable non-symlink file owned by current uid BEFORE scheduling root cron!
	_my_uid=$(id -u 2>/dev/null || echo 0)
	if [ ! -f "$DD_PRERM_CLEANUP" ] || [ -L "$DD_PRERM_CLEANUP" ] || [ ! -x "$DD_PRERM_CLEANUP" ]; then
		rm -f "$DD_PRERM_CLEANUP" 2>/dev/null || true
		return 1
	fi
	if command -v stat >/dev/null 2>&1; then
		_f_uid=$(stat -c '%u' "$DD_PRERM_CLEANUP" 2>/dev/null || true)
		if [ -z "$_f_uid" ] || [ "$_f_uid" != "$_my_uid" ]; then
			return 1
		fi
	fi
	command -v doanduy_crontab_update >/dev/null 2>&1 || return 1
	local _crc=0
	doanduy_crontab_update "prerm_cleanup.sh" add "* * * * * ${DD_PRERM_CLEANUP} >/dev/null 2>&1" 2>/dev/null || _crc=$?
	[ "$_crc" -eq 0 ] || [ "$_crc" -eq 3 ] || return 1
	return 0
}

_dd_clear_morning_5g_cron() {
	local _cf="/etc/crontabs/root" _lk="/var/lock/doanduy_cron.lock" _tmp="" _chg=0
	[ -f "$_cf" ] || return 0
	mkdir -p "$(dirname "$_lk")" 2>/dev/null || true
	(
		if command -v flock >/dev/null 2>&1; then
			{ command exec 6>>"$_lk"; } 2>/dev/null || exit 0
			_wi=0; while ! flock -x -n 6 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 50 ] && exit 0; usleep 100000 2>/dev/null || sleep 1; done
		fi
		grep -qF "# DOANDUY_5G_AM" "$_cf" 2>/dev/null || exit 0
		_tmp="${_cf}.tmp.$$"
		grep -vF "# DOANDUY_5G_AM" "$_cf" > "$_tmp" 2>/dev/null || true
		chmod 600 "$_tmp" 2>/dev/null || true
		mv -f "$_tmp" "$_cf" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null || true; exit 1; }
		exit 2
	) || _chg=$?
	if [ "$_chg" -eq 2 ] && [ -x /etc/init.d/cron ]; then
		( { command exec 6>&-; } 2>/dev/null || true; /etc/init.d/cron reload >/dev/null 2>&1 || true )
	fi
}

do_prerm_module() {
	local _mod="$1"
	case "$_mod" in
		mwan)
			[ -x /etc/init.d/doanduy_mwan ] && { /etc/init.d/doanduy_mwan stop >/dev/null 2>&1 || true; /etc/init.d/doanduy_mwan disable >/dev/null 2>&1 || true; }
			[ -x /usr/bin/doanduy_mwan ] && /usr/bin/doanduy_mwan cleanup >/dev/null 2>&1 || true
			;;
		dialer)
			[ -x /etc/init.d/smart_modem_watchdog ] && { /etc/init.d/smart_modem_watchdog stop >/dev/null 2>&1 || true; /etc/init.d/smart_modem_watchdog disable >/dev/null 2>&1 || true; }
			_dd_clear_morning_5g_cron
			;;
		sms)
			command -v doanduy_crontab_update >/dev/null 2>&1 && doanduy_crontab_update "/usr/bin/daily_vip_renew.sh" remove 2>/dev/null || true
			;;
		adshield)
			[ -x /usr/bin/adshield ] && /usr/bin/adshield off >/dev/null 2>&1 || true
			[ -x /usr/bin/clean_dns.sh ] && /usr/bin/clean_dns.sh off >/dev/null 2>&1 || true
			command -v doanduy_crontab_update >/dev/null 2>&1 && doanduy_crontab_update "/usr/bin/adshield update" remove 2>/dev/null || true
			;;
		sentinel)
			[ -x /etc/init.d/cloud_cam_nvr ] && { /etc/init.d/cloud_cam_nvr stop >/dev/null 2>&1 || true; /etc/init.d/cloud_cam_nvr disable >/dev/null 2>&1 || true; }
			[ -x /usr/bin/remote_web_tunnel.sh ] && /usr/bin/remote_web_tunnel.sh stop silent >/dev/null 2>&1 || true
			[ -x /etc/init.d/doanduy_vm_tunnel ] && { /etc/init.d/doanduy_vm_tunnel stop >/dev/null 2>&1 || true; /etc/init.d/doanduy_vm_tunnel disable >/dev/null 2>&1 || true; }
			;;
		rf|smarthome|common)
			;;
	esac
	_dd_clear_luci_caches
	return 0
}

do_prerm() {
	[ "${IPKG_NO_SCRIPT:-0}" = "1" ] && return 0
	[ -n "${IPKG_INSTROOT:-}" ] && return 0
	[ -n "${APK_INSTALL_ROOT:-}" ] && return 0

	# Module-scoped removal: e.g. `doanduy_pkg_hooks.sh prerm mod adshield` (never tears down Mesh!)
	if [ "${1:-}" = "mod" ] && [ -n "${2:-}" ]; then
		if [ "${3:-}" = "upgrade" ] || [ "${PKG_UPGRADE:-0}" = "1" ]; then
			return 0
		fi
		do_prerm_module "$2"
		return $?
	fi

	_dd_ensure_run_dir || true
	# Signal admission gate so any deferred rpcd refresh yields until this package transaction finishes
	: > "$DD_TX_GATE" 2>/dev/null || true

	# On upgrade (opkg `prerm upgrade <ver>`, APK `PKG_UPGRADE=1`, or APK multi-arg upgrade `$# >= 2`), preserve live filtering across upgrade!
	if [ "${1:-}" = "upgrade" ] || [ "${PKG_UPGRADE:-0}" = "1" ] || [ "$#" -ge 2 ]; then
		local _prerm_gen=""
		if ! _prerm_gen=$(_dd_write_upgrade_inhibit_token "prerm") || [ -z "$_prerm_gen" ]; then
			logger -t luci-app-doanduy-modem -p daemon.err "prerm: failed to publish upgrade_inhibit token" 2>/dev/null || true
			rm -f "$DD_TX_GATE" /tmp/dd_postinst_tx_gate 2>/dev/null || true
			return 1
		fi
		_dd_schedule_upgrade_inhibit_release "$_prerm_gen" || true
		/etc/init.d/doanduy_access stop >/dev/null 2>&1 || true
		/etc/init.d/cloud_cam_nvr stop >/dev/null 2>&1 || true
		[ -x /usr/bin/remote_web_tunnel.sh ] && /usr/bin/remote_web_tunnel.sh stop silent >/dev/null 2>&1 || true
		/etc/init.d/smart_modem_watchdog stop >/dev/null 2>&1 || true
		/etc/init.d/doanduy_mesh stop >/dev/null 2>&1 || true
		/etc/init.d/doanduy_auto stop >/dev/null 2>&1 || true
		rm -f "$DD_TX_GATE" /tmp/dd_postinst_tx_gate 2>/dev/null || true
		return 0
	fi

	# True package removal: run verified teardown of EVERY filtering/routing subsystem while binaries are present!
	local _teardown_fail=0 _failed_parts="" _ntbls=""
	if [ -x /etc/init.d/doanduy_mwan ]; then
		/etc/init.d/doanduy_mwan stop >/dev/null 2>&1 || { _teardown_fail=1; _failed_parts="${_failed_parts} mwan_stop"; }
		/etc/init.d/doanduy_mwan disable >/dev/null 2>&1 || true
	fi
	/etc/init.d/cloud_cam_nvr stop >/dev/null 2>&1 || true
	/etc/init.d/cloud_cam_nvr disable >/dev/null 2>&1 || true
	[ -x /usr/bin/remote_web_tunnel.sh ] && /usr/bin/remote_web_tunnel.sh stop silent >/dev/null 2>&1 || true
	/etc/init.d/smart_modem_watchdog stop >/dev/null 2>&1 || true
	/etc/init.d/smart_modem_watchdog disable >/dev/null 2>&1 || true
	/etc/init.d/doanduy_mesh stop >/dev/null 2>&1 || true
	# Unmesh BEFORE disabling adshield/clean_dns/mwan so unmesh service restore never re-enables package filters after teardown verification!
	if [ -x /usr/bin/auto_mesh ]; then
		if [ -f /etc/config/doanduy_mesh_wired_wan ] || [ -n "$(uci -q get network.mesh_uplink 2>/dev/null || true)" ] || [ "$(uci -q get doanduy_mesh.mesh.mesh_owned_lan 2>/dev/null || true)" = "1" ]; then
			/usr/bin/auto_mesh unmesh </dev/null >/dev/null 2>&1 || { _teardown_fail=1; _failed_parts="${_failed_parts} mesh_unmesh"; }
		fi
	fi
	/etc/init.d/doanduy_mesh disable >/dev/null 2>&1 || true
	: > /var/run/doanduy_auto.stopped 2>/dev/null || true
	: > /var/run/doanduy_access.stopped 2>/dev/null || true
	/etc/init.d/doanduy_auto stop >/dev/null 2>&1 || true
	/etc/init.d/doanduy_auto disable >/dev/null 2>&1 || true
	if [ -x /etc/init.d/doanduy_ota ]; then
		/etc/init.d/doanduy_ota stop >/dev/null 2>&1 || true
		/etc/init.d/doanduy_ota disable >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/doanduy_vm_tunnel ]; then
		/etc/init.d/doanduy_vm_tunnel stop >/dev/null 2>&1 || true
		/etc/init.d/doanduy_vm_tunnel disable >/dev/null 2>&1 || true
	fi

	if [ -x /usr/bin/doanduy_mwan ]; then
		/usr/bin/doanduy_mwan cleanup >/dev/null 2>&1 || { _teardown_fail=1; _failed_parts="${_failed_parts} mwan_cleanup"; }
	fi
	if [ -x /usr/bin/adshield ]; then
		/usr/bin/adshield off >/dev/null 2>&1 || { _teardown_fail=1; _failed_parts="${_failed_parts} adshield"; }
	fi
	if [ -x /usr/bin/clean_dns.sh ]; then
		/usr/bin/clean_dns.sh off >/dev/null 2>&1 || { _teardown_fail=1; _failed_parts="${_failed_parts} clean_dns"; }
	fi
	if [ -x /etc/init.d/doanduy_access ]; then
		/etc/init.d/doanduy_access stop >/dev/null 2>&1 || true
		/etc/init.d/doanduy_access disable >/dev/null 2>&1 || true
	fi
	if [ -x /usr/bin/doanduy_access ]; then
		/usr/bin/doanduy_access cleanup >/dev/null 2>&1 || { _teardown_fail=1; _failed_parts="${_failed_parts} access"; }
	fi

	# Independent live kernel verification that no package nft tables survived teardown (fail closed if `nft list tables` fails!)
	if command -v nft >/dev/null 2>&1; then
		if ! _ntbls=$(nft list tables 2>/dev/null); then
			_teardown_fail=1
			_failed_parts="${_failed_parts} nft:list"
		else
			for _t in "table ip doanduy_mwan" "table ip6 doanduy_mwan6" "table inet doanduy_mwan" "table inet adshield" "table inet doanduy_access"; do
				if printf '%s\n' "$_ntbls" | grep -qxF "$_t"; then
					_teardown_fail=1
					_failed_parts="${_failed_parts} nft:${_t##* }"
				fi
			done
		fi
	fi

	# Remove ALL package cron entries atomically under shared crontab lock and verify exit status
	_dd_disarm_refresh_cron || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:refresh"; }
	if command -v doanduy_crontab_update >/dev/null 2>&1; then
		doanduy_crontab_update "/usr/bin/adshield update" remove 2>/dev/null || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:adshield"; }
		doanduy_crontab_update "/usr/bin/doanduy_access sync" remove 2>/dev/null || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:access"; }
		doanduy_crontab_update "/usr/bin/daily_vip_renew.sh" remove 2>/dev/null || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:vip_renew"; }
		doanduy_crontab_update "/usr/bin/doanduy_ota cron_tick" remove 2>/dev/null || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:ota"; }
	fi
	[ -e /usr/bin/smart_modem_watchdog.sh ] && _dd_clear_morning_5g_cron

	rm -rf "$DD_PENDING_DIR" /tmp/dd_postinst_pending.d 2>/dev/null || true
	rm -f "$DD_TX_GATE" "$DD_RESTART_FLAG" /tmp/dd_postinst_tx_gate /tmp/dd_postinst_draining /tmp/dd_postinst_rpcd_restart /tmp/dd_postinst_pending /tmp/dd_postinst_refresh.sh /tmp/dd_postinst_worker.sh "$DD_MANIFEST_FILE" 2>/dev/null || true

	if [ "$_teardown_fail" -eq 0 ] && command -v doanduy_crontab_update >/dev/null 2>&1; then
		doanduy_crontab_update "prerm_cleanup.sh" remove 2>/dev/null || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:prerm"; }
		doanduy_crontab_update "dd_prerm_cleanup.sh" remove 2>/dev/null || { _teardown_fail=1; _failed_parts="${_failed_parts} cron:dd_prerm"; }
	fi

	if [ "$_teardown_fail" -ne 0 ]; then
		logger -t luci-app-doanduy-modem -p daemon.err "prerm: verified teardown failed (${_failed_parts}) — staging confirmed-absence recovery and returning nonzero" 2>/dev/null || true
		# Stage self-contained recovery in private 0700 dir (only executes if package is CONFIRMED ABSENT after APK purge; no-ops if opkg aborted removal!)
		if ! _dd_stage_prerm_recovery; then
			logger -t luci-app-doanduy-modem -p daemon.err "prerm: recovery cron staging failed — launching bounded detached absence-verified retry loop" 2>/dev/null || true
			[ -x "$DD_PRERM_CLEANUP" ] && (
				{ command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
				_ri=0
				while [ "$_ri" -lt 360 ] && [ -x "$DD_PRERM_CLEANUP" ]; do
					sleep 10
					"$DD_PRERM_CLEANUP" && exit 0
					_ri=$((_ri + 1))
				done
			) >/dev/null 2>&1 </dev/null &
		fi
		return 1
	fi

	_dd_unsync_luci_nopasswd_css || true
	rm -f "$DD_PRERM_CLEANUP" "${DD_RUN_DIR}/prerm_dnsmasq_pending" /tmp/dd_prerm_cleanup.sh /etc/doanduy_mwan_banking_paths /etc/config/doanduy_*.apk-new /etc/config/doanduy_*-opkg 2>/dev/null || true
	return 0
}

_DD_NOPASSWD_PREFIX='<!-- dd-hide-nopasswd-'
_DD_NOPASSWD_MARKER='<!-- dd-hide-nopasswd-v2 -->'
_DD_NOPASSWD_LINE_V1='<!-- dd-hide-nopasswd-v1 --><style id="dd-hide-nopasswd-css">html:not(.dd-show-nopasswd) .dd-nopasswd-alert-hidden{display:none !important;}html:not(.dd-show-nopasswd) #maincontent > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))),html:not(.dd-show-nopasswd) #maincontent > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))),html:not(.dd-show-nopasswd) header > .fill > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))){display:none !important;}</style>'
_DD_NOPASSWD_LINE='<!-- dd-hide-nopasswd-v2 --><style id="dd-hide-nopasswd-css">html:not(.dd-show-nopasswd) .dd-nopasswd-alert-hidden{display:none !important;}html:not(.dd-show-nopasswd) #maincontent > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))),html:not(.dd-show-nopasswd) #maincontent > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))),html:not(.dd-show-nopasswd) header > .fill > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))){display:none !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary{background:transparent !important;background-color:transparent !important;box-shadow:none !important;border:0 !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary::after,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #argon-appearance{display:none !important;content:none !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > #maincontent{margin-top:0 !important;}@media screen and (min-width:769px){html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .fill{padding:0.25rem 0 0 !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .fill > .container{min-height:0 !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators > [data-indicator="poll-status"],html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #xhr_poll_status{display:none !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > #maincontent > .container{padding-top:0.75rem !important;}@supports selector(:has(*)){html:not(.dd-show-topchrome):not(.dd-show-nopasswd) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary:not(:has(#indicators > :not([data-indicator="poll-status"]),.pull-right > :not(#xhr_poll_status),.fill > .container > .alert-message:not(.dd-nopasswd-alert-hidden))){display:none !important;}html.dd-show-nopasswd:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary:not(:has(#indicators > :not([data-indicator="poll-status"]),.pull-right > :not(#xhr_poll_status),.fill > .container > .alert-message)){display:none !important;}}}@media screen and (max-width:768px){html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .fill{padding:0.4rem 0 !important;}html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators span[data-style="inactive"]{color:var(--text-strong,#1e293b) !important;}html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand,html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators span[data-style="inactive"],html:not(.dd-show-topchrome) body.dark:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html:not(.dd-show-topchrome) body.dark:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html:not(.dd-show-topchrome) body.dark:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand{color:var(--text-strong,#e2e8f0) !important;}}@media screen and (max-width:768px) and (prefers-color-scheme:dark){html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand,html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators span[data-style="inactive"]{color:var(--text-strong,#e2e8f0) !important;}}</style>'

_dd_marker_counts() {
	awk -v pfx="$_DD_NOPASSWD_PREFIX" -v v1="$_DD_NOPASSWD_LINE_V1" -v v2="$_DD_NOPASSWD_LINE" '
		BEGIN { any=0; c1=0; c2=0 }
		{
			if (index($0, pfx) > 0) any++
			if ($0 == v1) c1++
			if ($0 == v2) c2++
		}
		END { printf "%d %d %d\n", any, c1, c2 }
	' "$1" 2>/dev/null || printf '0 0 0\n'
}

_dd_clear_luci_caches() {
	local _croot="${DOANDUY_LUCI_CACHE_ROOT:-/tmp}"
	[ -n "$_croot" ] || _croot="/tmp"
	rm -rf "${_croot}"/luci-indexcache* "${_croot}"/luci-modulecache/* 2>/dev/null || true
}

_dd_luci_theme_template_list() {
	if [ -n "${DOANDUY_LUCI_THEME_TEMPLATES:-}" ]; then
		printf '%s\n' "$DOANDUY_LUCI_THEME_TEMPLATES" | tr ':\t ' '\n\n\n' | sed '/^$/d'
		return 0
	fi
	if [ -n "${DOANDUY_ARGON_HEAD_UT:-}" ]; then
		printf '%s\n' "$DOANDUY_ARGON_HEAD_UT"
		return 0
	fi
	printf '%s\n' \
		/usr/share/ucode/luci/template/themes/argon/head.ut \
		/usr/share/ucode/luci/template/themes/argon/header.ut \
		/usr/lib/lua/luci/view/themes/argon/header.htm \
		/usr/share/ucode/luci/template/themes/bootstrap/header.ut \
		/usr/lib/lua/luci/view/themes/bootstrap/header.htm \
		/usr/share/ucode/luci/template/themes/material/header.ut \
		/usr/lib/lua/luci/view/themes/material/header.htm
}

_dd_count_close_head() {
	awk 'BEGIN{c=0} {s=tolower($0); while((i=index(s,"</head>"))>0){c++; s=substr(s,i+7)}} END{print c}' "$1" 2>/dev/null || printf '0\n'
}

_dd_sync_argon_head_cache() {
	# Isolate fixture tests when DOANDUY_LUCI_THEME_TEMPLATES is set without DOANDUY_ARGON_HEAD_UT.
	if [ -n "${DOANDUY_LUCI_THEME_TEMPLATES:-}" ] && [ -z "${DOANDUY_ARGON_HEAD_UT:-}" ]; then
		return 0
	fi
	local _af="${DOANDUY_ARGON_HEAD_UT:-/usr/share/ucode/luci/template/themes/argon/head.ut}" _tmp=""
	[ -f "$_af" ] && [ ! -L "$_af" ] || return 0
	grep -q 'pkgs_update_time' "$_af" 2>/dev/null && return 0
	grep -qF '<script src="{{ resource }}/luci.js?v={{ version.luciversion }}"></script>' "$_af" 2>/dev/null || return 0
	_tmp="${_af}.ddtmp.$$"
	sed \
		-e 's|cbi\.js?v={{ version\.luciversion }}"|cbi.js?v={{ version.luciversion }}{{ pkgs_update_time ? '"'"'-'"'"' + pkgs_update_time : '"'"''"'"' }}"|g' \
		-e 's|luci\.js?v={{ version\.luciversion }}"|luci.js?v={{ version.luciversion }}{{ pkgs_update_time ? '"'"'-'"'"' + pkgs_update_time : '"'"''"'"' }}"|g' \
		"$_af" > "$_tmp" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null || true; return 1; }
	if [ ! -s "$_tmp" ] || ! grep -qF 'luci.js?v={{ version.luciversion }}{{ pkgs_update_time ? '"'"'-'"'"' + pkgs_update_time : '"'"''"'"' }}"' "$_tmp" 2>/dev/null; then
		rm -f "$_tmp" 2>/dev/null || true
		return 1
	fi
	chmod 644 "$_tmp" 2>/dev/null || true
	mv -f "$_tmp" "$_af" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null || true; return 1; }
	_dd_clear_luci_caches
	return 0
}

_dd_sync_luci_nopasswd_css() {
	case "$_DD_NOPASSWD_LINE" in
		*'{{'*|*'{%'*|*'{#'*|*'<%'*) return 1 ;;
	esac
	local _changed=0 _tf="" _tdir="" _hcnt=0 _tmp="" _orig_mode="" _orig_ug="" _tmp_ug="" _no_eol=0 _mc_any=0 _mc_v1=0 _mc_v2=0 _out_any=0 _out_v1=0 _out_v2=0
	for _tf in $(_dd_luci_theme_template_list); do
		[ -f "$_tf" ] && [ ! -L "$_tf" ] || continue
		_tdir=$(dirname "$_tf")
		[ -w "$_tf" ] && [ -w "$_tdir" ] || continue
		read -r _mc_any _mc_v1 _mc_v2 << EOF_MC
$(_dd_marker_counts "$_tf")
EOF_MC
		# Already cleanly on v2 -> skip with zero writes.
		[ "$_mc_any" = "1" ] && [ "$_mc_v2" = "1" ] && continue
		# Reject duplicate, edited, or mixed markers without touching the template.
		[ "$_mc_any" = "0" ] || { [ "$_mc_any" = "1" ] && [ "$_mc_v1" = "1" ]; } || continue
		_hcnt=$(_dd_count_close_head "$_tf")
		[ "$_hcnt" = "1" ] || continue
		_no_eol=0
		if [ -s "$_tf" ] && [ "$(tail -c 1 "$_tf" 2>/dev/null | wc -l | tr -dc '0-9')" = "0" ]; then
			_no_eol=1
		fi
		_tmp=$(mktemp "${_tf}.ddnp.XXXXXX" 2>/dev/null || true)
		[ -n "$_tmp" ] && [ -f "$_tmp" ] || continue
		_orig_mode=""
		_orig_ug=""
		if command -v stat >/dev/null 2>&1; then
			_orig_mode=$(stat -c '%a' "$_tf" 2>/dev/null || true)
			_orig_ug=$(stat -c '%u:%g' "$_tf" 2>/dev/null || true)
		fi
		if ! awk -v v1="$_DD_NOPASSWD_LINE_V1" -v ins="$_DD_NOPASSWD_LINE" -v replace_v1="$_mc_v1" -v noeol="$_no_eol" '
			BEGIN { done=0; n=0 }
			{ lines[++n] = $0 }
			END {
				for (i = 1; i <= n; i++) {
					if (replace_v1 == 1) {
						if (done == 0 && lines[i] == v1) {
							print ins
							done = 1
							continue
						}
					} else if (done == 0 && index(tolower(lines[i]), "</head>") > 0) {
						print ins
						done = 1
					}
					if (i == n && noeol == 1)
						printf "%s", lines[i]
					else
						print lines[i]
				}
			}
		' "$_tf" > "$_tmp" 2>/dev/null; then
			rm -f "$_tmp" 2>/dev/null || true
			continue
		fi
		read -r _out_any _out_v1 _out_v2 << EOF_OMC
$(_dd_marker_counts "$_tmp")
EOF_OMC
		if [ ! -s "$_tmp" ] || [ "$_out_any" != "1" ] || [ "$_out_v1" != "0" ] || [ "$_out_v2" != "1" ] || [ "$(_dd_count_close_head "$_tmp")" != "1" ]; then
			rm -f "$_tmp" 2>/dev/null || true
			continue
		fi
		if [ -n "$_orig_mode" ] && ! chmod "$_orig_mode" "$_tmp" 2>/dev/null; then
			rm -f "$_tmp" 2>/dev/null || true
			continue
		fi
		if [ -n "$_orig_ug" ]; then
			_tmp_ug=$(stat -c '%u:%g' "$_tmp" 2>/dev/null || true)
			if [ "$_tmp_ug" != "$_orig_ug" ] && ! chown "$_orig_ug" "$_tmp" 2>/dev/null; then
				rm -f "$_tmp" 2>/dev/null || true
				continue
			fi
		fi
		if mv -f "$_tmp" "$_tf" 2>/dev/null; then
			_changed=1
		else
			rm -f "$_tmp" 2>/dev/null || true
		fi
	done
	[ "$_changed" = "1" ] && _dd_clear_luci_caches
	return 0
}

_dd_unsync_luci_nopasswd_css() {
	local _changed=0 _tf="" _tdir="" _tmp="" _orig_mode="" _orig_ug="" _tmp_ug="" _no_eol=0 _hcnt=0 _mc_any=0 _mc_v1=0 _mc_v2=0 _out_any=0
	for _tf in $(_dd_luci_theme_template_list); do
		[ -f "$_tf" ] && [ ! -L "$_tf" ] || continue
		_tdir=$(dirname "$_tf")
		[ -w "$_tf" ] && [ -w "$_tdir" ] || continue
		read -r _mc_any _mc_v1 _mc_v2 << EOF_UMC
$(_dd_marker_counts "$_tf")
EOF_UMC
		[ "$_mc_any" = "0" ] && continue
		# Require exactly one unmodified owned v1 or v2 line; reject malformed/duplicate/mixed markers.
		[ "$_mc_any" = "1" ] && { [ "$_mc_v1" = "1" ] || [ "$_mc_v2" = "1" ]; } || continue
		_no_eol=0
		if [ -s "$_tf" ] && [ "$(tail -c 1 "$_tf" 2>/dev/null | wc -l | tr -dc '0-9')" = "0" ]; then
			_no_eol=1
		fi
		_tmp=$(mktemp "${_tf}.ddnpu.XXXXXX" 2>/dev/null || true)
		[ -n "$_tmp" ] && [ -f "$_tmp" ] || continue
		_orig_mode=""
		_orig_ug=""
		if command -v stat >/dev/null 2>&1; then
			_orig_mode=$(stat -c '%a' "$_tf" 2>/dev/null || true)
			_orig_ug=$(stat -c '%u:%g' "$_tf" 2>/dev/null || true)
		fi
		if ! awk -v v1="$_DD_NOPASSWD_LINE_V1" -v v2="$_DD_NOPASSWD_LINE" -v noeol="$_no_eol" '
			BEGIN { n=0 }
			{ if ($0 != v1 && $0 != v2) lines[++n] = $0 }
			END {
				for (i = 1; i <= n; i++) {
					if (i == n && noeol == 1)
						printf "%s", lines[i]
					else
						print lines[i]
				}
			}
		' "$_tf" > "$_tmp" 2>/dev/null; then
			rm -f "$_tmp" 2>/dev/null || true
			continue
		fi
		_hcnt=$(_dd_count_close_head "$_tmp")
		read -r _out_any _ _ << EOF_UOMC
$(_dd_marker_counts "$_tmp")
EOF_UOMC
		if [ "$_hcnt" -lt 1 ] || [ "$_out_any" != "0" ]; then
			rm -f "$_tmp" 2>/dev/null || true
			continue
		fi
		if [ -n "$_orig_mode" ] && ! chmod "$_orig_mode" "$_tmp" 2>/dev/null; then
			rm -f "$_tmp" 2>/dev/null || true
			continue
		fi
		if [ -n "$_orig_ug" ]; then
			_tmp_ug=$(stat -c '%u:%g' "$_tmp" 2>/dev/null || true)
			if [ "$_tmp_ug" != "$_orig_ug" ] && ! chown "$_orig_ug" "$_tmp" 2>/dev/null; then
				rm -f "$_tmp" 2>/dev/null || true
				continue
			fi
		fi
		if mv -f "$_tmp" "$_tf" 2>/dev/null; then
			_changed=1
		else
			rm -f "$_tmp" 2>/dev/null || true
		fi
	done
	[ "$_changed" = "1" ] && _dd_clear_luci_caches
	return 0
}

_dd_sync_luci_caches() {
	_dd_sync_argon_head_cache || true
	_dd_sync_luci_nopasswd_css || true
	return 0
}

case "${1:-}" in
	postinst) shift; do_postinst "$@" ;;
	prerm) shift; do_prerm "$@" ;;
	enqueue_rpcd) do_enqueue_rpcd ;;
	refresh_rpcd) do_refresh_rpcd ;;
	sync_luci_cache) _dd_sync_luci_caches ;;
	unsync_luci_cache) _dd_unsync_luci_nopasswd_css ;;
	worker) do_worker ;;
	*)
		echo "Usage: $0 {postinst|prerm|enqueue_rpcd|refresh_rpcd|sync_luci_cache|unsync_luci_cache|worker}" >&2
		exit 1
		;;
esac
