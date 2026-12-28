#!/bin/sh
# DOANDUY Universal Mesh/WPS Hardware Button Handler
# - Short press (< 10s): Toggle Auto-Mesh 10-minute pairing (or extend if already paired)
# - Long press (>= 10s): Force Unmesh (return to standalone 192.168.1.1)

TIMEOUT_FLAG="/tmp/doanduy_mesh_btn_timeout"
DEBOUNCE_FILE="/tmp/doanduy_mesh_btn_ts"
UNMESH_LOCK_FILE="/var/lock/doanduy_mesh_btn_unmesh.lock"

[ -x /usr/bin/auto_mesh ] || exit 0

_trigger_unmesh_once() {
	mkdir -p "$(dirname "$UNMESH_LOCK_FILE")" 2>/dev/null || true
	if command -v flock >/dev/null 2>&1; then
		(
			exec 9>"$UNMESH_LOCK_FILE"
			flock -n 9 || exit 0
			/usr/bin/auto_mesh button_unmesh
			sleep 2
		) >/dev/null 2>&1 &
		return 0
	fi
	if mkdir "${UNMESH_LOCK_FILE}.d" 2>/dev/null; then
		(
			/usr/bin/auto_mesh button_unmesh
			sleep 2
			rmdir "${UNMESH_LOCK_FILE}.d" 2>/dev/null || true
		) >/dev/null 2>&1 &
	fi
}

case "$ACTION" in
	pressed)
		rm -f "$TIMEOUT_FLAG"
		exit 10
		;;
	timeout)
		touch "$TIMEOUT_FLAG"
		_trigger_unmesh_once
		exit 0
		;;
	released)
		if [ -f "$TIMEOUT_FLAG" ]; then
			rm -f "$TIMEOUT_FLAG"
			exit 0
		fi
		now_s=$(date +%s 2>/dev/null || echo 0)
		last_s=$(cat "$DEBOUNCE_FILE" 2>/dev/null || echo 0)
		if [ "${now_s:-0}" -gt 0 ] && [ $((now_s - ${last_s:-0})) -lt 2 ]; then
			exit 0
		fi
		echo "$now_s" > "$DEBOUNCE_FILE"
		if [ "${SEEN:-0}" -ge 10 ]; then
			_trigger_unmesh_once
		else
			( /usr/bin/auto_mesh button_toggle ) >/dev/null 2>&1 &
		fi
		exit 0
		;;
esac

exit 0
