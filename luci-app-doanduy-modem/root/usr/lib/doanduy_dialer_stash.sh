#!/bin/sh
# Shared dialer interface stash helper: hide proto=duydoan5g from Network/Interfaces when NO_SIM or no modem, restore on SIM insert.

DD_STASH_UCI="${DOANDUY_STASH_UCI:-doanduy_5g_stash}"
DD_NET_UCI="${DOANDUY_NET_UCI:-network}"
DD_FW_UCI="${DOANDUY_FW_UCI:-firewall}"
DD_STASH_CFG_DIR="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
DD_STASH_LOCK="${DOANDUY_STASH_LOCK:-/var/lock/doanduy_dialer_stash.lock}"
DD_STASH_SYS="${WWAN_SYSFS:-/sys}"

_dd_uci() {
	if [ "$DD_STASH_CFG_DIR" = "/etc/config" ]; then
		uci "$@"
	else
		uci -c "$DD_STASH_CFG_DIR" "$@"
	fi
}

_dd_stash_flock_wait() {
	local _fd="$1" _max="${2:-25}" _i=0
	command -v flock >/dev/null 2>&1 || return 0
	while ! flock -n "$_fd" 2>/dev/null; do
		_i=$((_i + 1))
		[ "$_i" -lt "$_max" ] || return 1
		usleep 200000 2>/dev/null || sleep 1
	done
	return 0
}

_dd_stash_tx() {
	local pkg="$1" ops_f="$2" _line="" _rc=0
	if [ "$DD_STASH_CFG_DIR" = "/etc/config" ]; then
		if ! command -v doanduy_uci_tx_commit >/dev/null 2>&1 && [ -r /usr/lib/doanduy_uci_tx.sh ]; then
			. /usr/lib/doanduy_uci_tx.sh 2>/dev/null || true
		fi
		if command -v doanduy_uci_tx_commit >/dev/null 2>&1; then
			if [ "$pkg" = "$DD_STASH_UCI" ]; then
				DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit "$pkg" "$ops_f" || _rc=$?
			else
				doanduy_uci_tx_commit "$pkg" "$ops_f" || _rc=$?
			fi
			[ "$_rc" -eq 0 ] || [ "$_rc" -eq 3 ] && return 0
			return 1
		fi
	fi
	[ -f "${DD_STASH_CFG_DIR}/${pkg}" ] || ( umask 077; : > "${DD_STASH_CFG_DIR}/${pkg}" ) 2>/dev/null || true
	while IFS= read -r _line || [ -n "$_line" ]; do
		[ -n "$_line" ] || continue
		case "$_line" in
			set\ *) _dd_uci -q set "${pkg}.${_line#set }" >/dev/null 2>&1 || return 1 ;;
			add_list\ *) _dd_uci -q add_list "${pkg}.${_line#add_list }" >/dev/null 2>&1 || return 1 ;;
			delete\ *) _dd_uci -q delete "${pkg}.${_line#delete }" >/dev/null 2>&1 || true ;;
			*) return 1 ;;
		esac
	done < "$ops_f"
	if [ "$pkg" = "$DD_STASH_UCI" ]; then
		( umask 077; _dd_uci commit "$pkg" >/dev/null 2>&1 )
		_rc=$?
		chmod 600 "${DD_STASH_CFG_DIR}/${DD_STASH_UCI}" 2>/dev/null || true
		return "$_rc"
	fi
	_dd_uci commit "$pkg" >/dev/null 2>&1
}

dd_dialer_has_modem_hw() {
	local _p="" _nd="" _drv=""
	for _p in /dev/wwan*at* /dev/mhi_* /dev/cdc-wdm* /dev/ttyUSB* /dev/ttyACM* /dev/ttyFMI*; do
		[ -e "$_p" ] && return 0
	done
	for _nd in "${DD_STASH_SYS}"/class/net/*; do
		[ -e "${_nd}/device/driver" ] || continue
		_drv=$(basename "$(readlink -f "${_nd}/device/driver" 2>/dev/null || true)" 2>/dev/null || true)
		case "$_drv" in
			qmi_wwan*|cdc_mbim*|cdc_ncm*|rndis_host*|sierra_net*|mhi_net*|mtk_t7xx*|iosm*|cdc_ether*) return 0 ;;
		esac
	done
	return 1
}

dd_dialer_list_stashed() {
	local _f="${DD_STASH_CFG_DIR}/${DD_STASH_UCI}"
	[ -s "$_f" ] || return 0
	_dd_uci -q show "$DD_STASH_UCI" 2>/dev/null | sed -n "s/^${DD_STASH_UCI}\.\([A-Za-z0-9_-]*\)=stash$/\1/p"
}

_dd_probe_at_port() {
	local _p="$1" _out="" _gr="" _now="" _bn="" _wtype=""
	[ -c "${_p:-}" ] || return 1
	case "$_p" in
		*cdc-wdm*|*mbim*|*qmi*|*MBIM*|*QMI*) return 1 ;;
		/dev/wwan*)
			_bn="${_p##*/}"
			if [ -r "${DD_STASH_SYS}/class/wwan/${_bn}/type" ]; then
				_wtype=$(tr -d '\r\n' < "${DD_STASH_SYS}/class/wwan/${_bn}/type" 2>/dev/null || true)
				[ "$_wtype" = "AT" ] || return 1
			else
				case "$_bn" in *at*|*AT*|*DUN*) ;; *) return 1 ;; esac
			fi
			;;
	esac
	if ! command -v dd_port_allowed_for_usb >/dev/null 2>&1 && [ -r /usr/lib/doanduy_modem_common.sh ]; then
		. /usr/lib/doanduy_modem_common.sh 2>/dev/null || true
	fi
	if command -v dd_port_allowed_for_usb >/dev/null 2>&1; then
		dd_port_allowed_for_usb "$_p" >/dev/null 2>&1 || return 1
	fi
	if [ -r /var/lock/doanduy_sms_renew.grace_until ]; then
		_gr=$(tr -cd '0-9' < /var/lock/doanduy_sms_renew.grace_until 2>/dev/null || echo 0)
		_now=$(date +%s 2>/dev/null || echo 0)
		[ "${_gr:-0}" -gt "${_now:-0}" ] && return 1
	fi
	if command -v flock >/dev/null 2>&1 && [ -e /var/lock/doanduy_sms_renew.lock ]; then
		( { command exec 7<"/var/lock/doanduy_sms_renew.lock"; } 2>/dev/null && flock -s -n 7 ) 2>/dev/null || return 1
	fi
	[ -x /usr/bin/read_pcie_sms.lua ] || command -v atinout >/dev/null 2>&1 || return 1
	local _at_lk="/var/lock/modem_at.lock"
	if ! command -v dd_at_lock_file_for_port >/dev/null 2>&1 && [ -r /usr/lib/doanduy_modem_common.sh ]; then
		. /usr/lib/doanduy_modem_common.sh 2>/dev/null || true
	fi
	command -v dd_at_lock_file_for_port >/dev/null 2>&1 && _at_lk=$(dd_at_lock_file_for_port "$_p")
	_out=$(
		mkdir -p "$(dirname "$_at_lk")" 2>/dev/null || true
		{ command exec 9>"$_at_lk"; } 2>/dev/null || exit 0
		_dd_stash_flock_wait 9 8 || exit 0
		{ command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true
		_r=""
		if [ -x /usr/bin/read_pcie_sms.lua ]; then
			_r=$(_AT_FLOCKED=1 _MODEM_AT_LOCKED=1 timeout 3 /usr/bin/read_pcie_sms.lua -p "$_p" --at-timeout 1500 --at "AT+CPIN?" 2>/dev/null || true)
		elif command -v atinout >/dev/null 2>&1; then
			_r=$(printf 'AT+CPIN?\r' | timeout 2 atinout - "$_p" - 2>/dev/null || true)
		fi
		if [ -n "$_r" ] && ! printf '%s' "$_r" | grep -qiE '\+CPIN:|\+CME ERROR:' && printf '%s' "$_r" | grep -qi 'ERROR'; then
			if [ -x /usr/bin/read_pcie_sms.lua ]; then
				_AT_FLOCKED=1 _MODEM_AT_LOCKED=1 timeout 3 /usr/bin/read_pcie_sms.lua -p "$_p" --at-timeout 1500 --at "AT+CMEE=1" >/dev/null 2>&1 || true
				_r=$(_AT_FLOCKED=1 _MODEM_AT_LOCKED=1 timeout 3 /usr/bin/read_pcie_sms.lua -p "$_p" --at-timeout 1500 --at "AT+CPIN?" 2>/dev/null || true)
			elif command -v atinout >/dev/null 2>&1; then
				printf 'AT+CMEE=1\r' | timeout 2 atinout - "$_p" - >/dev/null 2>&1 || true
				_r=$(printf 'AT+CPIN?\r' | timeout 2 atinout - "$_p" - 2>/dev/null || true)
			fi
		fi
		printf '%s' "$_r"
	)
	if printf '%s' "$_out" | grep -qiE '\+CPIN:[[:space:]]*(READY|SIM PIN|SIM PUK)'; then
		return 0
	elif printf '%s' "$_out" | grep -qiE 'SIM not inserted|\+CME ERROR:[[:space:]]*10([^0-9]|$)|not inserted|no SIM'; then
		return 2
	fi
	return 1
}

dd_dialer_probe_sim_present() {
	local _p="${1:-}" _iface="${2:-}" _cands="" _c="" _rc=1 _saw_nosim=0 _sdev="" _pin_p="" _meta_p="" _dp=""
	if [ -n "$_p" ]; then
		_dd_probe_at_port "$_p"
		return $?
	fi
	if [ -n "$_iface" ] && [ -r "/tmp/duydoan5g_modem_meta_${_iface}" ]; then
		_meta_p=$(awk -F= '$1=="META_AT_PORT"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$/,"",v); print v; exit}' "/tmp/duydoan5g_modem_meta_${_iface}" 2>/dev/null || true)
		[ -c "${_meta_p:-}" ] && _cands="$_meta_p"
	fi
	if [ -x /usr/bin/doanduy-modem-port ]; then
		_dp=$(/usr/bin/doanduy-modem-port at ${_iface:+"$_iface"} --allow-standby 2>/dev/null || true)
		[ -c "${_dp:-}" ] && case " $_cands " in *" $_dp "*) ;; *) _cands="${_cands:+$_cands }$_dp" ;; esac
	fi
	if [ -n "$_iface" ]; then
		_sdev=$(_dd_uci -q get "${DD_STASH_UCI}.${_iface}.device" 2>/dev/null || true)
		[ -n "$_sdev" ] || _sdev=$(_dd_uci -q get "${DD_NET_UCI}.${_iface}.device" 2>/dev/null || true)
		case "$_sdev" in
			/dev/ttyUSB*|/dev/ttyACM*|/dev/ttyFMI*|/dev/wwan*at*|/dev/mhi_DUN*)
				[ -c "$_sdev" ] && case " $_cands " in *" $_sdev "*) ;; *) _cands="${_cands:+$_cands }$_sdev" ;; esac
				;;
		esac
		if [ -r /etc/config/doanduy_at_pins.dat ]; then
			_pin_p=""
			if [ -n "$_sdev" ] && command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1 && command -v dd_card_pin_port >/dev/null 2>&1; then
				_s_ck=$(dd_resolve_card_uid_sysfs "$_sdev" 2>/dev/null || true)
				[ -n "$_s_ck" ] && _pin_p=$(dd_card_pin_port "$_s_ck" /etc/config/doanduy_at_pins.dat 2>/dev/null || true)
			fi
			[ -c "${_pin_p:-}" ] && case " $_cands " in *" $_pin_p "*) ;; *) _cands="${_cands:+$_cands }$_pin_p" ;; esac
		fi
	fi
	if [ -r /etc/config/doanduy_at_pins.dat ] && [ -z "$_cands" ]; then
		_pin_p=$(awk -F'|' '$1=="PIN" && NF>=4 && $4 ~ /^\/dev\// {print $4; exit}' /etc/config/doanduy_at_pins.dat 2>/dev/null || true)
		[ -c "${_pin_p:-}" ] && _cands="$_pin_p"
	fi
	for _c in /dev/wwan*at* /dev/mhi_DUN* /dev/ttyFMI* /dev/ttyUSB2 /dev/ttyUSB3 /dev/ttyUSB0 /dev/ttyUSB* /dev/ttyACM2 /dev/ttyACM1 /dev/ttyACM0 /dev/ttyACM*; do
		[ -c "$_c" ] || continue
		case " $_cands " in *" $_c "*) ;; *) _cands="${_cands:+$_cands }$_c" ;; esac
	done
	for _c in $_cands; do
		if _dd_probe_at_port "$_c"; then
			return 0
		else
			_rc=$?
			[ "$_rc" -eq 2 ] && _saw_nosim=1
		fi
	done
	[ "$_saw_nosim" -eq 1 ] && return 2
	return 1
}

dd_dialer_park_iface() {
	local iface="${1:-duydoan_5g}" reason="${2:-no_sim}" _sops="" _nops="" _rc=1 _k="" _v=""
	case "$iface" in [A-Za-z0-9_-]*) ;; *) return 1 ;; esac
	[ "${DOANDUY_FORCE_PARK:-0}" != "1" ] && [ -e "${DOANDUY_RUN_DIR:-/var/run/doanduy}/upgrade_inhibit" ] && return 1
	[ "$(_dd_uci -q get "${DD_NET_UCI}.${iface}.proto" 2>/dev/null || true)" = "duydoan5g" ] || return 0
	mkdir -p "$DD_STASH_CFG_DIR" /var/lock 2>/dev/null || true
	(
		{ command exec 8>"$DD_STASH_LOCK"; } 2>/dev/null || exit 1
		_dd_stash_flock_wait 8 || exit 1
		[ "$(_dd_uci -q get "${DD_NET_UCI}.${iface}.proto" 2>/dev/null || true)" = "duydoan5g" ] || exit 0
		_sops=$(mktemp /tmp/dd_stash_s.XXXXXX 2>/dev/null || true)
		_nops=$(mktemp /tmp/dd_stash_n.XXXXXX 2>/dev/null || true)
		[ -n "$_sops" ] && [ -n "$_nops" ] || { rm -f "$_sops" "$_nops"; exit 1; }
		{
			[ -n "$(_dd_uci -q get "${DD_STASH_UCI}.${iface}" 2>/dev/null || true)" ] && printf 'delete %s\n' "$iface"
			printf 'set %s=stash\nset %s.schema=1\nset %s.reason=%s\n' "$iface" "$iface" "$iface" "$reason"
			for _k in apn pdptype mtu metric peerdns pincode username password auth delay pdp_index force_apn device wwan_proto auto disabled defaultroute ipv6 ip4table ip6table delegate norelease doanduy_wwan_profile ifname; do
				_v=$(_dd_uci -q get "${DD_NET_UCI}.${iface}.${_k}" 2>/dev/null || true)
				[ -n "$_v" ] && printf 'set %s.%s=%s\n' "$iface" "$_k" "$_v"
			done
			for _v in $(_dd_uci -q get "${DD_NET_UCI}.${iface}.dns" 2>/dev/null || true); do
				[ -n "$_v" ] && printf 'add_list %s.dns=%s\n' "$iface" "$_v"
			done
		} > "$_sops"
		printf 'delete %s\n' "$iface" > "$_nops"
		if _dd_stash_tx "$DD_STASH_UCI" "$_sops" && _dd_stash_tx "$DD_NET_UCI" "$_nops"; then
			chmod 600 "${DD_STASH_CFG_DIR}/${DD_STASH_UCI}" 2>/dev/null || true
			_rc=0
		fi
		rm -f "$_sops" "$_nops" 2>/dev/null || true
		exit "$_rc"
	) || return $?
	logger -t duydoan5g "Parked $iface ($reason) -> hidden from Network/Interfaces until SIM ready" 2>/dev/null || true
	if [ "${DOANDUY_STASH_NO_RELOAD:-0}" != "1" ]; then
		( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; /sbin/ubus -t 5 call "network.interface.${iface}" down >/dev/null 2>&1 || true; sleep 1; /sbin/ubus -t 5 call network reload >/dev/null 2>&1 || true ) </dev/null >/dev/null 2>&1 &
	fi
	return 0
}

dd_dialer_unpark_iface() {
	local target="${1:-}" _rest_f="" _fw_chg_f="" _restored="" _fw_chg=0 _if=""
	[ -s "${DD_STASH_CFG_DIR}/${DD_STASH_UCI}" ] || return 1
	mkdir -p /var/lock 2>/dev/null || true
	_rest_f=$(mktemp /tmp/dd_unstash_list.XXXXXX 2>/dev/null || true)
	_fw_chg_f=$(mktemp /tmp/dd_unstash_fwc.XXXXXX 2>/dev/null || true)
	(
		{ command exec 8>"$DD_STASH_LOCK"; } 2>/dev/null || exit 1
		_dd_stash_flock_wait 8 || exit 1
		local _ifaces="" _nops="" _sops="" _fops="" _k="" _v="" _was_dis="" _reason="" _wz="" _zlist="" _zi=0 _zn="" _already_z=0
		_ifaces=$(dd_dialer_list_stashed)
		[ -n "$_ifaces" ] || exit 1
		for _if in $_ifaces; do
			[ -n "$target" ] && [ "$target" != "$_if" ] && continue
			if [ -z "$(_dd_uci -q get "${DD_NET_UCI}.${_if}" 2>/dev/null || true)" ]; then
				_reason=$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.reason" 2>/dev/null || true)
				_was_dis=$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.disabled" 2>/dev/null || true)
				_nops=$(mktemp /tmp/dd_unstash_n.XXXXXX 2>/dev/null || true)
				[ -n "$_nops" ] || continue
				{
					printf 'set %s=interface\nset %s.proto=duydoan5g\n' "$_if" "$_if"
					for _k in apn pdptype mtu metric peerdns pincode username password auth delay pdp_index force_apn device wwan_proto defaultroute ipv6 ip4table ip6table delegate norelease doanduy_wwan_profile ifname qmap_mux auto_apn passthrough_mode passthrough_port passthrough_mgmt_ip; do
						_v=$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.${_k}" 2>/dev/null || true)
						[ -n "$_v" ] && printf 'set %s.%s=%s\n' "$_if" "$_k" "$_v"
					done
					for _v in $(_dd_uci -q get "${DD_STASH_UCI}.${_if}.dns" 2>/dev/null || true); do
						[ -n "$_v" ] && printf 'add_list %s.dns=%s\n' "$_if" "$_v"
					done
					[ -n "$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.apn" 2>/dev/null || true)" ] || printf 'set %s.apn=v-internet\n' "$_if"
					[ -n "$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.pdptype" 2>/dev/null || true)" ] || printf 'set %s.pdptype=ipv4v6\n' "$_if"
					[ -n "$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.mtu" 2>/dev/null || true)" ] || printf 'set %s.mtu=1460\n' "$_if"
					[ -n "$(_dd_uci -q get "${DD_STASH_UCI}.${_if}.metric" 2>/dev/null || true)" ] || printf 'set %s.metric=10\n' "$_if"
					if [ "$_was_dis" = "1" ] || [ "$_reason" = "user_disabled" ]; then
						printf 'set %s.auto=0\nset %s.disabled=1\n' "$_if" "$_if"
					else
						printf 'set %s.auto=1\n' "$_if"
					fi
				} > "$_nops"
				_dd_stash_tx "$DD_NET_UCI" "$_nops" || { rm -f "$_nops"; continue; }
				rm -f "$_nops"
				if [ -f "${DD_STASH_CFG_DIR}/${DD_FW_UCI}" ]; then
					(
						if [ "$DD_STASH_CFG_DIR" = "/etc/config" ]; then
							{ command exec 7>"/var/lock/doanduy_firewall.lock"; } 2>/dev/null || exit 0
							_dd_stash_flock_wait 7 || exit 0
						fi
						_wz="" _already_z=0 _zi=0
						while [ "$_zi" -lt 32 ]; do
							_zn=$(_dd_uci -q get "${DD_FW_UCI}.@zone[$_zi].name" 2>/dev/null || true)
							[ -n "$_zn" ] || break
							[ "$_zn" = "wan" ] && _wz="@zone[$_zi]"
							_zlist=" $(_dd_uci -q get "${DD_FW_UCI}.@zone[$_zi].network" 2>/dev/null || true) "
							case "$_zlist" in *" $_if "*) _already_z=1; break ;; esac
							_zi=$((_zi + 1))
						done
						if [ "$_already_z" -eq 0 ] && [ -n "$_wz" ]; then
							_fops=$(mktemp /tmp/dd_unstash_f.XXXXXX 2>/dev/null || true)
							if [ -n "$_fops" ]; then
								printf 'add_list %s.network=%s\n' "$_wz" "$_if" > "$_fops"
								if _dd_stash_tx "$DD_FW_UCI" "$_fops"; then
									[ -n "$_fw_chg_f" ] && echo "1" > "$_fw_chg_f" 2>/dev/null || true
								fi
								rm -f "$_fops"
							fi
						fi
					)
				fi
			fi
			_sops=$(mktemp /tmp/dd_unstash_s.XXXXXX 2>/dev/null || true)
			if [ -n "$_sops" ]; then
				printf 'delete %s\n' "$_if" > "$_sops"
				_dd_stash_tx "$DD_STASH_UCI" "$_sops" || true
				rm -f "$_sops"
			fi
			[ -n "$_rest_f" ] && printf '%s\n' "$_if" >> "$_rest_f" 2>/dev/null || true
		done
		[ -n "$(dd_dialer_list_stashed)" ] || rm -f "${DD_STASH_CFG_DIR}/${DD_STASH_UCI}" 2>/dev/null || true
		[ -s "$_rest_f" ]
	) || { rm -f "$_rest_f" "$_fw_chg_f" 2>/dev/null || true; return 1; }
	_restored=$(tr '\n' ' ' < "$_rest_f" 2>/dev/null || true)
	[ -s "$_fw_chg_f" ] && _fw_chg=1
	rm -f "$_rest_f" "$_fw_chg_f" 2>/dev/null || true
	rm -f /tmp/master_sim_status /tmp/duydoan5g_sim_status_* /tmp/duydoan5g_rf_status.cache 2>/dev/null || true
	logger -t duydoan5g "Restored parked dialer interface(s) -> ${_restored}" 2>/dev/null || true
	if [ "${DOANDUY_STASH_NO_RELOAD:-0}" != "1" ]; then
		if [ "$_fw_chg" -eq 1 ] && [ -x /etc/init.d/firewall ]; then
			(
				{ command exec 7>"/var/lock/doanduy_firewall.lock"; } 2>/dev/null || true
				_dd_stash_flock_wait 7 || true
				{ command exec 3>&- 4>&- 5>&- 6>&- 8>&- 9>&-; } 2>/dev/null || true
				/etc/init.d/firewall reload >/dev/null 2>&1 7>&- || true
			)
		fi
		"${DOANDUY_UBUS_BIN:-/sbin/ubus}" -t 5 call network reload >/dev/null 2>&1 || { [ -z "${DOANDUY_IFUP_BIN:-}" ] && /etc/init.d/network reload >/dev/null 2>&1; } || true
		for _if in $_restored; do
			[ -n "$target" ] && [ "$target" != "$_if" ] && continue
			[ "$(_dd_uci -q get "${DD_NET_UCI}.${_if}.disabled" 2>/dev/null || echo 0)" != "1" ] && { "${DOANDUY_UBUS_BIN:-/sbin/ubus}" -t 5 call "network.interface.${_if}" up >/dev/null 2>&1 || "${DOANDUY_IFUP_BIN:-/sbin/ifup}" "$_if" >/dev/null 2>&1 || true; }
		done
	fi
	return 0
}
