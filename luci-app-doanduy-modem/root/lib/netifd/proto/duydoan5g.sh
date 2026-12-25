#!/bin/sh
# [VERIFIED-GOLDEN: part3-netifd-proto-duydoan5g | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
. /lib/functions.sh
. /lib/netifd/netifd-proto.sh
init_proto "$@"

proto_duydoan5g_init_config() {
	available=1
	no_device=1
	proto_config_add_string "apn"
	proto_config_add_string "pincode"
	proto_config_add_string "username"
	proto_config_add_string "password"
	proto_config_add_string "auth"
	proto_config_add_string "pdptype"
	proto_config_add_int "mtu"
	proto_config_add_int "delay"
	proto_config_add_string "pdp_index"
	proto_config_add_boolean "force_apn"
	proto_config_add_string "device"
	proto_config_add_string "wwan_proto"
	proto_config_add_int "qmap_mux"
	proto_config_add_boolean "auto_apn"
	proto_config_add_string "passthrough_mode"
	proto_config_add_string "passthrough_port"
	proto_config_add_string "passthrough_mgmt_ip"
	proto_config_add_defaults
}

proto_duydoan5g_setup() {
	local interface="$1"
	local apn pincode username password auth pdptype mtu delay metric pdp_index force_apn device wwan_proto qmap_mux auto_apn passthrough_mode passthrough_port passthrough_mgmt_ip
	json_get_vars apn pincode username password auth pdptype mtu delay metric pdp_index force_apn device wwan_proto qmap_mux auto_apn passthrough_mode passthrough_port passthrough_mgmt_ip

	[ -z "$apn" ] && apn="v-internet"
	[ -z "$pdptype" ] && pdptype="ipv4v6"
	[ -z "$mtu" ] && mtu="1460"
	[ -z "$metric" ] && metric="10"
	[ -z "$delay" ] && delay="0"
	[ -z "$force_apn" ] && force_apn="0"

	logger -t duydoan5g "Launching supervised 5G dialer for $interface (APN: $apn, PDP: $pdptype, MTU: $mtu, QMAP: ${qmap_mux:-off}, PT: ${passthrough_mode:-off})"
	rm -f "/var/run/duydoan5g_teardown_done_${interface}" 2>/dev/null || true
	proto_run_command "$interface" /usr/bin/duydoan5g_dialer.sh \
		"$interface" "$apn" "$pdptype" "$mtu" "$metric" "" "" "" "$auth" "$delay" "$pdp_index" "$force_apn" "$device" "$wwan_proto" "$qmap_mux" "$auto_apn" "$passthrough_mode" "$passthrough_port" "$passthrough_mgmt_ip"
}

proto_duydoan5g_teardown() {
	local interface="$1" dpid="" id_pid="" dstart="" cur_start="" w=0 holds_wdm=0 fdp="" lkp="" dd_run="${WWAN_RUN_DIR:-/var/run/doanduy}" _id_line="" _id_rest=""
	logger -t duydoan5g "Gracefully stopping 5G dialer for $interface..."
	dpid=$(cat "/var/run/duydoan5g_${interface}.pid" 2>/dev/null | tr -cd '0-9')
	if [ -r "${dd_run}/duydoan5g_${interface}.id" ]; then
		read -r _id_line < "${dd_run}/duydoan5g_${interface}.id" 2>/dev/null || _id_line=""
		case "$_id_line" in
			*"|"*)
				id_pid="${_id_line%%|*}"
				_id_rest="${_id_line#*|}"
				dstart="${_id_rest%%|*}"
				;;
		esac
		id_pid=$(printf '%s' "$id_pid" | tr -cd '0-9')
		dstart=$(printf '%s' "$dstart" | tr -cd '0-9')
		if [ -n "$dpid" ] && [ -n "$id_pid" ] && [ "$id_pid" != "$dpid" ]; then
			if [ -n "$dstart" ] && [ -r "/proc/${id_pid}/stat" ] && [ -r "/proc/${id_pid}/cmdline" ]; then
				cur_start=$(sed 's/^.*)[[:space:]]*//' "/proc/${id_pid}/stat" 2>/dev/null | awk '{print $20}')
				if [ -n "$cur_start" ] && [ "$cur_start" = "$dstart" ] && tr '\0' ' ' < "/proc/${id_pid}/cmdline" 2>/dev/null | grep -q 'duydoan5g_dialer'; then
					dpid="$id_pid"
				elif tr '\0' ' ' < "/proc/${dpid}/cmdline" 2>/dev/null | grep -q 'duydoan5g_dialer'; then
					dstart=""
				else
					dpid=""
				fi
			elif tr '\0' ' ' < "/proc/${dpid}/cmdline" 2>/dev/null | grep -q 'duydoan5g_dialer'; then
				dstart=""
			else
				dpid=""
			fi
		elif [ -z "$dpid" ] && [ -n "$id_pid" ]; then
			dpid="$id_pid"
		fi
	fi
	# Record stop token before signaling so delayed setup transitions stay fenced against stale teardown
	mkdir -p "$dd_run" 2>/dev/null && chmod 700 "$dd_run" 2>/dev/null || true
	printf '%s|%s\n' "${dpid:-0}" "$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)" >> "${dd_run}/stop_${interface}" 2>/dev/null || true
	if [ -f "${dd_run}/stop_${interface}" ] && [ "$(wc -l < "${dd_run}/stop_${interface}" 2>/dev/null || echo 0)" -gt 12 ]; then
		tail -n 8 "${dd_run}/stop_${interface}" > "${dd_run}/stop_${interface}.tmp.$$" 2>/dev/null && mv -f "${dd_run}/stop_${interface}.tmp.$$" "${dd_run}/stop_${interface}" 2>/dev/null || true
	fi
	proto_kill_command "$interface" 15
	# Poll within 3s (< upstream netifd 5s teardown timer); verify start_ticks to avoid PID-reuse false checks (spaces in comm safe)
	while [ -n "$dpid" ] && kill -0 "$dpid" 2>/dev/null && [ "$w" -lt 15 ]; do
		if [ -n "$dstart" ] && [ -r "/proc/${dpid}/stat" ]; then
			cur_start=$(sed 's/^.*)[[:space:]]*//' "/proc/${dpid}/stat" 2>/dev/null | awk '{print $20}')
			[ -n "$cur_start" ] && [ "$cur_start" != "$dstart" ] && { dpid=""; break; }
		fi
		usleep 200000 2>/dev/null || { sleep 1; w=$((w + 4)); }
		w=$((w + 1))
	done
	if [ -n "$dpid" ] && kill -0 "$dpid" 2>/dev/null; then
		if [ -n "$dstart" ] && [ -r "/proc/${dpid}/stat" ]; then
			cur_start=$(sed 's/^.*)[[:space:]]*//' "/proc/${dpid}/stat" 2>/dev/null | awk '{print $20}')
			[ -n "$cur_start" ] && [ "$cur_start" != "$dstart" ] && dpid=""
		fi
	fi
	if [ -n "$dpid" ] && kill -0 "$dpid" 2>/dev/null; then
		# NEVER SIGKILL a process holding an open /dev/cdc-wdm*, MBIM/QMI/MHI, or usbfs FD (prevents kernel URB -EIO wedge)!
		for fdp in "/proc/${dpid}/fd/"*; do
			[ -L "$fdp" ] || continue
			lkp=$(readlink "$fdp" 2>/dev/null || true)
			case "$lkp" in
				/dev/cdc-wdm*|/dev/wwan*mbim*|/dev/wwan*qmi*|/dev/mhi*|/dev/ttyACM*|/dev/bus/usb/*) holds_wdm=1; break ;;
			esac
		done
		if [ "$holds_wdm" -eq 0 ] && [ -n "$dstart" ] && [ -r "/proc/${dpid}/stat" ] && [ -r "/proc/${dpid}/cmdline" ]; then
			cur_start=$(sed 's/^.*)[[:space:]]*//' "/proc/${dpid}/stat" 2>/dev/null | awk '{print $20}')
			if [ -n "$cur_start" ] && [ "$cur_start" = "$dstart" ] && tr '\0' ' ' < "/proc/${dpid}/cmdline" 2>/dev/null | grep -q 'duydoan5g_dialer'; then
				# Signal through netifd's tracked task table (C waitpid-fenced, zero bare-PID reuse race!)
				proto_kill_command "$interface" 9
				sleep 1
				if ! kill -0 "$dpid" 2>/dev/null; then
					dpid=""
				elif [ -r "/proc/${dpid}/stat" ]; then
					cur_start=$(sed 's/^.*)[[:space:]]*//' "/proc/${dpid}/stat" 2>/dev/null | awk '{print $20}')
					[ -n "$cur_start" ] && [ "$cur_start" != "$dstart" ] && dpid=""
				fi
			fi
		fi
		if [ -n "$dpid" ] && kill -0 "$dpid" 2>/dev/null; then
			printf '%s|%s|dirty\n' "$dpid" "${dstart:-0}" > "${dd_run}/dirty_${interface}" 2>/dev/null || true
			logger -t duydoan5g "Dialer $interface ($dpid) teardown left dirty without SIGKILL (holds_wdm=$holds_wdm)"
			return 1
		fi
	fi
	rm -f "${dd_run}/dirty_${interface}" 2>/dev/null || true
	date +%s > "/var/run/duydoan5g_teardown_done_${interface}" 2>/dev/null || true
}

add_protocol duydoan5g
# [/VERIFIED-GOLDEN]
