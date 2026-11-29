#!/bin/sh
# DOANDUY Universal Mesh/WPS Hardware Button Handler
# - Short press (< 10s): Toggle Auto-Mesh 10-minute pairing (or extend if already paired)
# - Long press (>= 10s): Force Unmesh (return to standalone 192.168.1.1)

TIMEOUT_FLAG="/tmp/doanduy_mesh_btn_timeout"
DEBOUNCE_FILE="/tmp/doanduy_mesh_btn_ts"

[ -x /usr/bin/auto_mesh ] || exit 0

case "$ACTION" in
	pressed)
		rm -f "$TIMEOUT_FLAG"
		return 10
		;;
	timeout)
		touch "$TIMEOUT_FLAG"
		( /usr/bin/auto_mesh button_unmesh ) >/dev/null 2>&1 &
		return 0
		;;
	released)
		if [ -f "$TIMEOUT_FLAG" ]; then
			rm -f "$TIMEOUT_FLAG"
			return 0
		fi
		now_s=$(date +%s 2>/dev/null || echo 0)
		last_s=$(cat "$DEBOUNCE_FILE" 2>/dev/null || echo 0)
		if [ "${now_s:-0}" -gt 0 ] && [ $((now_s - ${last_s:-0})) -lt 2 ]; then
			return 0
		fi
		echo "$now_s" > "$DEBOUNCE_FILE"
		if [ "${SEEN:-0}" -ge 10 ]; then
			( /usr/bin/auto_mesh button_unmesh ) >/dev/null 2>&1 &
		else
			( /usr/bin/auto_mesh button_toggle ) >/dev/null 2>&1 &
		fi
		return 0
		;;
esac

return 0
