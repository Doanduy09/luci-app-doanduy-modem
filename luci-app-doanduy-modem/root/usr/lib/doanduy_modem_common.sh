#!/bin/sh
# Shared lightweight helpers for DoanDuy modem scripts (AT terminal parsing & char-dev sysfs pinning)

classify_at_terminal() {
	local resp="$1" cmd="${2:-}" keep_tag=""
	case "$cmd" in
		[Aa][Tt]+*|[Aa][Tt]!*)
			keep_tag=$(printf '%s' "$cmd" | sed -nE 's/^[Aa][Tt][+!]([A-Za-z0-9]+).*/\1/p' | tr 'a-z' 'A-Z')
			;;
	esac
	printf '%s\n' "$resp" | tr -d '\r' | awk -v keep="$keep_tag" '
		{
			line = $0
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
			if (line == "") next
			if (ok_cnt >= 1 || keep == "" || index(toupper(line), "+" keep ":") != 1) {
				if (line ~ /^\+(CNEMIU|CEREG|CREG|CGREG|C5GREG|CMTI|CDSI|CGEV|QIND|CTZV|CTZE|NITZ):/) next
				if (line == "RING" || line == "RDY" || line == "Call Ready" || line == "SMS Ready" || line == "+CFUN: 1" || line == "+CPIN: READY") next
			}
			last = line
			if (line == "OK") { ok_cnt++ }
			else if (line == "ERROR" || line ~ /^\+CME ERROR:/ || line ~ /^\+CMS ERROR:/ || line == "NO CARRIER" || line == "NO DIALTONE" || line == "BUSY" || line == "NO ANSWER" || line == "COMMAND NOT SUPPORT") {
				err_cnt++
				err_line = line
			}
		}
		END {
			if (err_cnt > 0) print "error|" err_line
			else if (ok_cnt == 1 && last == "OK") print "ok|"
			else print "incomplete|"
		}
	'
}

resolve_char_dev_sysfs() {
	local p="$1" sys_root="${2:-${WWAN_SYSFS:-/sys}}" r="" st_hex="" mj="" mn=""
	[ -n "$p" ] && [ -c "$p" ] || return 1
	if command -v lua >/dev/null 2>&1; then
		r=$(lua - "$p" "$sys_root" << 'EOF' 2>/dev/null
local ok, n = pcall(require, "nixio")
if not ok then os.exit(2) end
local st = n.fs.stat(arg[1])
if not st or st.type ~= "chr" or type(st.rdev) ~= "number" then os.exit(1) end
local b = n.bit
local hi = math.floor(st.rdev / 4294967296)
local maj = b.bor(b.band(b.rshift(st.rdev, 8), 0xFFF), b.band(hi, 0xFFFFF000))
local min = b.bor(b.band(st.rdev, 0xFF), b.band(b.rshift(st.rdev, 12), 0xFFF00))
local res = n.fs.realpath(string.format("%s/dev/char/%d:%d/device", arg[2], maj, min))
if not res or #res == 0 then res = n.fs.realpath(string.format("%s/dev/char/%d:%d", arg[2], maj, min)) end
if res and #res > 0 then io.write(res) else os.exit(1) end
EOF
		)
		if [ -n "$r" ]; then
			printf '%s\n' "$r"
			return 0
		fi
	fi
	st_hex=$(stat -Lc '%t %T' "$p" 2>/dev/null || true)
	case "$st_hex" in
		[0-9A-Fa-f]*' '[0-9A-Fa-f]*)
			case "$st_hex" in *[!0-9A-Fa-f\ ]*) return 1 ;; esac
			mj=$((0x${st_hex%% *}))
			mn=$((0x${st_hex##* }))
			if [ -e "${sys_root}/dev/char/${mj}:${mn}/device" ]; then
				readlink -f "${sys_root}/dev/char/${mj}:${mn}/device" 2>/dev/null
				return $?
			elif [ -e "${sys_root}/dev/char/${mj}:${mn}" ]; then
				readlink -f "${sys_root}/dev/char/${mj}:${mn}" 2>/dev/null
				return $?
			fi
			return 1
			;;
	esac
	return 1
}

dd_to_sysfs() {
	local p="$1" sys_root="${WWAN_SYSFS:-/sys}" b="" cls="" r=""
	[ -n "$p" ] || return 1
	case "$p" in
		"${sys_root}"/*|/sys/*)
			[ -e "$p" ] || return 1
			readlink -f "$p" 2>/dev/null || printf '%s\n' "$p"
			return 0
			;;
		/dev/*)
			if [ -c "$p" ]; then
				r=$(resolve_char_dev_sysfs "$p" "$sys_root" 2>/dev/null || true)
				[ -n "$r" ] && { printf '%s\n' "$r"; return 0; }
			fi
			b="${p##*/}"
			for cls in tty wwan usbmisc GobiQMI mhi_uci mhi; do
				[ -e "${sys_root}/class/${cls}/${b}/device" ] && { readlink -f "${sys_root}/class/${cls}/${b}/device" 2>/dev/null || printf '%s\n' "${sys_root}/class/${cls}/${b}/device"; return 0; }
				[ -e "${sys_root}/class/${cls}/${b}" ] && { readlink -f "${sys_root}/class/${cls}/${b}" 2>/dev/null || printf '%s\n' "${sys_root}/class/${cls}/${b}"; return 0; }
			done
			return 1
			;;
		*)
			if [ -e "${sys_root}/class/net/${p}/device" ]; then
				readlink -f "${sys_root}/class/net/${p}/device" 2>/dev/null || printf '%s\n' "${sys_root}/class/net/${p}/device"
				return 0
			elif [ -L "${sys_root}/class/net/${p}" ]; then
				readlink -f "${sys_root}/class/net/${p}" 2>/dev/null || printf '%s\n' "${sys_root}/class/net/${p}"
				return 0
			fi
			[ -e "$p" ] && { readlink -f "$p" 2>/dev/null || printf '%s\n' "$p"; return 0; }
			return 1
			;;
	esac
}

dd_physical_parent() {
	local p="$1" rel=""
	p=$(dd_to_sysfs "$p" 2>/dev/null || true)
	[ -n "$p" ] && [ -e "$p" ] || return 1
	for rel in "" "/.." "/../.." "/../../.." "/../../../.."; do
		if [ -r "${p}${rel}/idVendor" ] && [ -r "${p}${rel}/idProduct" ]; then
			[ "$(cat "${p}${rel}/bDeviceClass" 2>/dev/null || true)" = "09" ] && continue
			readlink -f "${p}${rel}" 2>/dev/null || printf '%s\n' "${p}${rel}"
			return 0
		fi
		if [ -r "${p}${rel}/vendor" ] && [ -r "${p}${rel}/device" ]; then
			local _pn=""
			_pn=$(readlink -f "${p}${rel}" 2>/dev/null || printf '%s' "${p}${rel}")
			case "${_pn##*/}" in
				????:??:??.?) printf '%s\n' "$_pn"; return 0 ;;
			esac
		fi
	done
	return 1
}

dd_allowed_usb_at_ifnums() {
	local vid pid
	vid=$(printf '%s' "${1:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	pid=$(printf '%s' "${2:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	case "${vid}:${pid}" in
		0e8d:7127) printf '06 03\n'; return 0 ;;
		0e8d:7126) printf '06 03 04\n'; return 0 ;;
		2c7c:0457) printf '02 07\n'; return 0 ;;
		2c7c:0900|2c7c:7001) printf '04 05\n'; return 0 ;;
		2c7c:0801|2c7c:0901|2c7c:6001|2c7c:6002|2c7c:6005|2c7c:6026) printf '02 03 04\n'; return 0 ;;
		2c7c:*) printf '02 03\n'; return 0 ;;
		1199:a001) printf '06 04 08 02 00\n'; return 0 ;;
		1199:*) printf '02 03 04 05\n'; return 0 ;;
		8087:095a|8087:0716|8087:0ac9|8087:*|2cb7:0007|2cb7:0009|2cb7:000a|2cb7:0210|1519:0452) printf '06 04 08 02 00\n'; return 0 ;;
		2cb7:*|1508:*) printf '02 03 04 05\n'; return 0 ;;
		413c:*|0489:*) printf '02 03 04\n'; return 0 ;;
		05c6:90d5) printf '02 03 05\n'; return 0 ;;
		05c6:*) printf '02 03 04\n'; return 0 ;;
		1e0e:9001) printf '02 03\n'; return 0 ;;
		1e0e:9011) printf '04 05\n'; return 0 ;;
		1bc7:105*|1bc7:106*|1bc7:107*|1bc7:108*|1bc7:1201) printf '04 05 03\n'; return 0 ;;
		1bc7:*) printf '02 03 04 05\n'; return 0 ;;
		305a:1421|305a:1404|2dee:4d23|3763:3c93) printf '01\n'; return 0 ;;
		2dee:4d38) printf '03\n'; return 0 ;;
		1782:4e00) printf '00 03\n'; return 0 ;;
		1782:4038|1782:4039|1782:4040|1782:4056|1782:4057|1782:4058) printf '02\n'; return 0 ;;
	esac
	return 1
}

dd_port_ifnum() {
	local p_dev="$1" ifn=""
	p_dev=$(dd_usb_ifdir_of "$p_dev" 2>/dev/null || dd_to_sysfs "$p_dev" 2>/dev/null || printf '%s' "$p_dev")
	[ -n "$p_dev" ] || return 1
	ifn=$(cat "${p_dev}/bInterfaceNumber" 2>/dev/null || cat "${p_dev}/../bInterfaceNumber" 2>/dev/null || true)
	ifn=$(printf '%s' "$ifn" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	[ -n "$ifn" ] || return 1
	printf '%s\n' "$ifn"
}

dd_usb_ifdir_of() {
	local _p="${1:-}" _rel=""
	[ -n "$_p" ] || return 1
	_p=$(dd_to_sysfs "$_p" 2>/dev/null || readlink -f "$_p" 2>/dev/null || printf '%s' "$_p")
	[ -n "$_p" ] || return 1
	for _rel in "" "/.." "/../.." "/../../.."; do
		if [ -r "${_p}${_rel}/bInterfaceNumber" ]; then
			readlink -f "${_p}${_rel}" 2>/dev/null || printf '%s\n' "${_p}${_rel}"
			return 0
		fi
	done
	return 1
}

dd_port_allowed_for_usb() {
	local p_dev="$1" vid="${2:-}" pid="${3:-}" _orig_p="$1" p_par="" allowed="" ifn="" _ifd="" _drv="" _icls="" _isub="" _iprt="" _if_txt="" _if_tok="" _is_acm=0 _t=""
	p_dev=$(dd_to_sysfs "$p_dev" 2>/dev/null || printf '%s' "$p_dev")
	[ -n "$p_dev" ] || return 0
	_ifd=$(dd_usb_ifdir_of "$p_dev" 2>/dev/null || true)
	if [ -z "$vid" ] || [ -z "$pid" ]; then
		p_par=$(dd_physical_parent "${_ifd:-$p_dev}" 2>/dev/null || true)
		if [ -n "$p_par" ] && [ -r "${p_par}/idVendor" ] && [ -r "${p_par}/idProduct" ]; then
			vid=$(tr 'A-F' 'a-f' < "${p_par}/idVendor" 2>/dev/null | tr -cd '0-9a-f')
			pid=$(tr 'A-F' 'a-f' < "${p_par}/idProduct" 2>/dev/null | tr -cd '0-9a-f')
		fi
	else
		vid=$(printf '%s' "$vid" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
		pid=$(printf '%s' "$pid" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	fi
	[ -n "$vid" ] && [ -n "$pid" ] || return 0
	if [ -n "$_ifd" ] && [ -d "$_ifd" ]; then
		if [ -L "$_ifd/driver" ]; then
			_drv=$(basename "$(readlink "$_ifd/driver" 2>/dev/null)" 2>/dev/null || true)
			case "$_drv" in
				option|option1|qcserial|sierra|cdc_acm|usbserial|usbserial_generic|usb_wwan|pl2303|ch341) ;;
				*) return 1 ;;
			esac
		fi
		[ -r "$_ifd/bInterfaceClass" ] && _icls=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceClass" 2>/dev/null | tr -cd '0-9a-f')
		[ -r "$_ifd/bInterfaceSubClass" ] && _isub=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceSubClass" 2>/dev/null | tr -cd '0-9a-f')
		[ -r "$_ifd/bInterfaceProtocol" ] && _iprt=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceProtocol" 2>/dev/null | tr -cd '0-9a-f')
		case "${_orig_p}:${p_dev}:${_drv}" in
			*ttyACM*|*:cdc_acm) _is_acm=1 ;;
			*)
				for _t in "$_ifd"/ttyACM[0-9]* "$_ifd"/tty/ttyACM[0-9]*; do
					[ -e "$_t" ] && { _is_acm=1; break; }
				done
				;;
		esac
		if [ -n "$_icls" ]; then
			case "$_icls" in
				08|01|03|0e|e0) return 1 ;;
				02)
					[ -z "$_isub" ] || [ "$_isub" = "02" ] || return 1
					;;
				ff)
					[ "$_is_acm" -eq 1 ] && [ "$_drv" != "cdc_acm" ] && return 1
					if [ "$_isub" = "42" ] && { [ "$_iprt" = "01" ] || [ "$_iprt" = "03" ]; }; then
						return 1
					fi
					;;
				*)
					[ "$_is_acm" -eq 1 ] && return 1
					;;
			esac
		fi
		if [ -r "$_ifd/interface" ]; then
			_if_txt=$(tr 'A-Z' 'a-z' < "$_ifd/interface" 2>/dev/null | tr -d '\r\n' || true)
			if [ -n "$_if_txt" ]; then
				_if_tok=" $(printf '%s' "$_if_txt" | tr -cs 'a-z0-9' ' ') "
				case "$_if_txt" in
					*diag*|*qcdm*|*nmea*|*gps*|*gnss*|*adb*|*fastboot*|*qmi*|*rmnet*|*mbim*|*mdlog*|*aplog*|*qdss*|*trace*|*audio*|*voice*) return 1 ;;
				esac
				case "$_if_tok" in
					*" dm "*|*" dm"[0-9]" "*|*" dpl "*|*" edl "*|*" log "*|*" log"[0-9]" "*|*" logs "*|*" logging "*|*" rndis "*|*" ncm "*|*" ecm "*|*" ndis "*) return 1 ;;
				esac
			fi
		fi
	fi
	allowed=$(dd_allowed_usb_at_ifnums "$vid" "$pid" 2>/dev/null) || return 0
	ifn=$(dd_port_ifnum "${_ifd:-$p_dev}" 2>/dev/null || true)
	[ -n "$ifn" ] || return 0
	case " $allowed " in
		*" $ifn "*) return 0 ;;
	esac
	return 1
}

dd_valid_hw_uid() {
	local u="$1" cur_im="${2:-}"
	u=$(printf '%s' "$u" | tr -cd 'A-Za-z0-9._-')
	[ "${#u}" -ge 4 ] || return 1
	[ -n "$cur_im" ] && [ "$u" = "$cur_im" ] && return 1
	case "$u" in
		0000*|ffff*|FFFF*|123456*|0123456*|default*|DEFAULT*|unknown*|UNKNOWN*|none|NONE|null|NULL) return 1 ;;
	esac
	[ -n "$(printf '%s' "$u" | tr -d "$(printf '%s' "$u" | cut -c1)")" ] || return 1
	return 0
}

dd_read_pcie_dsn() {
	local node="$1" dsn=""
	if [ -r "$node/serial_number" ]; then
		dsn=$(tr -cd '0-9A-Fa-f-' < "$node/serial_number" 2>/dev/null | tr 'A-F-' 'a-f' | tr -d '-')
		dd_valid_hw_uid "$dsn" && [ "${#dsn}" -ge 8 ] && { printf '%s\n' "$dsn"; return 0; }
	fi
	if [ -r "$node/dsn" ]; then
		dsn=$(tr -cd '0-9A-Fa-f-' < "$node/dsn" 2>/dev/null | tr 'A-F-' 'a-f' | tr -d '-')
		dd_valid_hw_uid "$dsn" && [ "${#dsn}" -ge 8 ] && { printf '%s\n' "$dsn"; return 0; }
	fi
	if [ -r "$node/config" ] && command -v lua >/dev/null 2>&1; then
		dsn=$(lua - "$node/config" << 'EOF' 2>/dev/null
local f = io.open(arg[1], "rb")
if not f then os.exit(1) end
local cfg = f:read(4096)
f:close()
if not cfg or #cfg < 268 then os.exit(1) end
local function u32le(s, off)
	local b0, b1, b2, b3 = s:byte(off + 1, off + 4)
	if not b3 then return nil end
	return b0 + b1 * 256 + b2 * 65536 + b3 * 16777216
end
local seen = {}
local off = 256
while off >= 256 and off + 12 <= #cfg and not seen[off] do
	seen[off] = true
	local hdr = u32le(cfg, off)
	if not hdr or hdr == 0 or hdr == 4294967295 then break end
	local cap_id = hdr % 65536
	local next_off = math.floor(hdr / 1048576) % 4096
	if cap_id == 3 then
		local out = {}
		for k = 11, 4, -1 do
			out[#out + 1] = string.format("%02x", cfg:byte(off + k + 1))
		end
		io.write(table.concat(out))
		os.exit(0)
	end
	if next_off < 256 then break end
	off = next_off
end
os.exit(1)
EOF
		)
		dd_valid_hw_uid "$dsn" && [ "${#dsn}" -eq 16 ] && { printf '%s\n' "$dsn"; return 0; }
	fi
	return 1
}

dd_resolve_card_uid_sysfs() {
	local node="$1" vid="" pid="" ser="" ven="" dev="" dsn="" _slot_id=""
	node=$(dd_physical_parent "$node" 2>/dev/null || readlink -f "$node" 2>/dev/null || printf '%s' "$node")
	[ -n "$node" ] && [ -e "$node" ] || return 1
	_slot_id=$(printf '%s' "${node##*/}" | tr ':' '_' | tr -cd 'A-Za-z0-9._-')
	if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
		vid=$(tr 'A-F' 'a-f' < "$node/idVendor" 2>/dev/null | tr -cd '0-9a-f')
		pid=$(tr 'A-F' 'a-f' < "$node/idProduct" 2>/dev/null | tr -cd '0-9a-f')
		[ -r "$node/serial" ] && ser=$(tr -cd 'A-Za-z0-9._-' < "$node/serial" 2>/dev/null)
		# Do not compare immutable USB iSerial against mutable IMEI (keeps identity invariant across IMEI spoofs).
		if dd_valid_hw_uid "$ser"; then
			printf 'usb:%s:%s:sn=%s\n' "$vid" "$pid" "$ser"
			return 0
		fi
		if [ -n "$vid" ] && [ -n "$pid" ] && [ -n "$_slot_id" ]; then
			printf 'usb:%s:%s:slot=%s\n' "$vid" "$pid" "$_slot_id"
			return 0
		fi
		return 1
	elif [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
		ven=$(tr 'A-F' 'a-f' < "$node/vendor" 2>/dev/null | tr -cd '0-9a-fx')
		dev=$(tr 'A-F' 'a-f' < "$node/device" 2>/dev/null | tr -cd '0-9a-fx')
		dsn=$(dd_read_pcie_dsn "$node" 2>/dev/null || true)
		if dd_valid_hw_uid "$dsn"; then
			printf 'pci:%s:%s:dsn=%s\n' "$ven" "$dev" "$dsn"
			return 0
		fi
		if [ -n "$ven" ] && [ -n "$dev" ] && [ -n "$_slot_id" ]; then
			printf 'pci:%s:%s:slot=%s\n' "$ven" "$dev" "$_slot_id"
			return 0
		fi
		return 1
	fi
	return 1
}

dd_sanitize_card_key() {
	printf '%s' "${1:-}" | tr ':/=' '___' | tr -cd 'A-Za-z0-9._-'
}

# Return "<card_uid>|<gen_tag>" binding physical identity + transport enumeration generation.
# Distinguishes two identical VID:PID modems even when iSerial is missing or duplicated, and changes
# <gen_tag> across USB re-enumeration (busnum:devnum) or host reboot (boot_id).
dd_resolve_card_gen_sysfs() {
	local node="$1" uid="" slot_id="" busn="" devn="" boot_id="" gen=""
	node=$(dd_physical_parent "$node" 2>/dev/null || readlink -f "$node" 2>/dev/null || printf '%s' "$node")
	[ -n "$node" ] && [ -e "$node" ] || return 1
	uid=$(dd_resolve_card_uid_sysfs "$node" 2>/dev/null || true)
	[ -n "$uid" ] || return 1
	slot_id=$(printf '%s' "${node##*/}" | tr ':' '_' | tr -cd 'A-Za-z0-9._-')
	# Append slot when card_uid only used sn= so two cards with identical factory serials stay distinct.
	case "$uid" in
		*:slot=*) ;;
		*) [ -n "$slot_id" ] && uid="${uid}:slot=${slot_id}" ;;
	esac
	[ -r /proc/sys/kernel/random/boot_id ] && boot_id=$(tr -cd '0-9a-f-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-13)
	if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
		[ -r "$node/busnum" ] && busn=$(tr -cd '0-9' < "$node/busnum" 2>/dev/null)
		[ -r "$node/devnum" ] && devn=$(tr -cd '0-9' < "$node/devnum" 2>/dev/null)
		gen="u:${boot_id:-noboot}:${slot_id:-x}:${busn:-0}:${devn:-0}"
	elif [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
		gen="p:${boot_id:-noboot}:${slot_id:-x}"
	else
		gen="g:${boot_id:-noboot}:${slot_id:-x}"
	fi
	printf '%s|%s\n' "$uid" "$gen"
}

# Strict duplicate-serial-safe identity comparison.
# When expected contains ':slot=', require exact ':slot=' match (never prefix-match a different slot!).
# Trailing ':<MODEL>' suffix (no extra ':') is allowed only when the base UID matches identically.
dd_card_uid_matches() {
	local _exp="${1:-}" _lu="${2:-}" _lgu="${3:-}" _suf=""
	[ -n "$_exp" ] || return 0
	[ -n "$_lu" ] || [ -n "$_lgu" ] || return 1
	case "$_exp" in
		*:slot=*)
			[ -n "$_lgu" ] || return 1
			[ "$_exp" = "$_lgu" ] && return 0
			case "$_exp" in
				"${_lgu}:"*)
					_suf="${_exp#"${_lgu}:"}"
					case "$_suf" in *:*) return 1 ;; esac
					return 0
					;;
			esac
			return 1
			;;
		*)
			[ -n "$_lgu" ] && [ "$_exp" = "$_lgu" ] && return 0
			[ -n "$_lu" ] && [ "$_exp" = "$_lu" ] && return 0
			if [ -n "$_lu" ]; then
				case "$_exp" in
					"${_lu}:"*)
						_suf="${_exp#"${_lu}:"}"
						case "$_suf" in ''|slot=*|*:*) return 1 ;; esac
						return 0
						;;
				esac
			fi
			return 1
			;;
	esac
}

dd_card_op_lock_file() {
	local uid="$1" ld="${2:-${WWAN_LOCK_DIR:-${WD_LOCK_DIR:-/var/lock}}}" ck=""
	ck=$(dd_sanitize_card_key "$uid")
	[ -n "$ck" ] || ck="default"
	printf '%s/doanduy_card_%s.lock\n' "$ld" "$ck"
}

# Count distinct physical WWAN USB/PCIe parent slots currently enumerated.
dd_count_detected_modems() {
	local _rows="" _seen=" " _cnt=0 _slot="" _rest=""
	_rows=$(dd_lsusb_detect_wwan 2>/dev/null || true)
	[ -n "$_rows" ] || { printf '0\n'; return 0; }
	while IFS='|' read -r _slot _rest; do
		[ -n "$_slot" ] || continue
		case "$_seen" in
			*" ${_slot} "*) ;;
			*) _seen="${_seen}${_slot} "; _cnt=$((_cnt + 1)) ;;
		esac
	done <<EOF_DD_CNT
$_rows
EOF_DD_CNT
	printf '%d\n' "$_cnt"
}

dd_at_resp_valid() {
	local resp="$1" tier="${2:-strong}"
	[ -n "$resp" ] || return 1
	printf '%s' "$resp" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR' && return 1
	case "$(classify_at_terminal "$resp" "ATI")" in
		ok\|*) ;;
		*) return 1 ;;
	esac
	if [ "$tier" = "strong" ]; then
		printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5[025]|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Dell|DW58|DW59|T77W|T99W|Air724|OpenLuat' && return 0
		return 1
	fi
	return 0
}

dd_card_pin_read() {
	local card_key="$1" pins_file="${2:-${DOANDUY_AT_PINS_FILE:-/etc/config/doanduy_at_pins.dat}}"
	card_key=$(dd_sanitize_card_key "$card_key")
	[ -n "$card_key" ] && [ -r "$pins_file" ] || return 1
	awk -F'|' -v ck="$card_key" '$1=="PIN" && $2==ck && $4!="" { val=$3 "|" $4 "|" $5 } END { if (val != "") print val }' "$pins_file" 2>/dev/null
}

dd_card_pin_port() {
	local _row="" _rest=""
	_row=$(dd_card_pin_read "$@" 2>/dev/null || true)
	[ -n "$_row" ] || return 1
	_rest="${_row#*|}"
	printf '%s\n' "${_rest%%|*}"
}

dd_card_pin_write() {
	local card_key="$1" ifn="${2:-}" port="${3:-}" slot="${4:-}" pins_file="${5:-${DOANDUY_AT_PINS_FILE:-/etc/config/doanduy_at_pins.dat}}"
	card_key=$(dd_sanitize_card_key "$card_key")
	local dir tmp="" rc=0
	[ -n "$card_key" ] && [ -n "$port" ] || return 1
	dir=$(dirname "$pins_file")
	mkdir -p "$dir" 2>/dev/null || return 1
	if command -v mktemp >/dev/null 2>&1; then
		tmp=$(umask 077 && mktemp "${dir}/.${pins_file##*/}.tmp.XXXXXX" 2>/dev/null || true)
	else
		tmp="${dir}/.${pins_file##*/}.tmp.$$"
		[ ! -L "$tmp" ] && ( umask 077; set -C; : > "$tmp" ) 2>/dev/null || tmp=""
	fi
	[ -n "$tmp" ] && [ ! -L "$tmp" ] && [ -f "$tmp" ] || return 1
	if [ -r "$pins_file" ]; then
		awk -F'|' -v ck="$card_key" '!( $1=="PIN" && $2==ck ) && NF>=4 { print $0 }' "$pins_file" > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	else
		: > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	fi
	printf 'PIN|%s|%s|%s|%s\n' "$card_key" "$ifn" "$port" "$slot" >> "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	chmod 600 "$tmp" 2>/dev/null || true
	if command -v doanduy_fsync_path >/dev/null 2>&1; then
		doanduy_fsync_path "$tmp" >/dev/null 2>&1 || true
	fi
	mv -f "$tmp" "$pins_file" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	if command -v doanduy_fsync_path >/dev/null 2>&1; then
		doanduy_fsync_path "$dir" >/dev/null 2>&1 || true
	else
		sync 2>/dev/null || true
	fi
	return 0
}

dd_at_lock_file_for_port() {
	local _p="${1:-}" _sys_root="${2:-${WWAN_SYSFS:-/sys}}" _ld="${3:-${WWAN_LOCK_DIR:-${WD_LOCK_DIR:-/var/lock}}}"
	local _b="" _c="" _n="" _par="" _d="" _rp="" _bcls="" _i=0
	[ -n "${MODEM_LOCK_FILE:-}" ] && { printf '%s\n' "$MODEM_LOCK_FILE"; return 0; }
	case "$_p" in
		usb:*)
			_d=$(printf '%s' "${_p#usb:}" | tr -cd 'A-Za-z0-9._-')
			[ -n "$_d" ] && { printf '%s/modem_at_usb_%s.lock\n' "$_ld" "$_d"; return 0; }
			;;
		pci:*)
			_d=$(printf '%s' "${_p#pci:}" | tr -cd 'A-Za-z0-9._-')
			[ -n "$_d" ] && { printf '%s/modem_at_pci_%s.lock\n' "$_ld" "$_d"; return 0; }
			;;
	esac
	if [ -n "$_p" ]; then
		if [ -L "$_p" ] && [ ! -d "$_p" ]; then
			_rp=$(readlink -f "$_p" 2>/dev/null || true)
			[ -n "$_rp" ] && _p="$_rp"
		fi
		if [ -d "$_p" ]; then
			_n=$(readlink -f "$_p" 2>/dev/null || true)
			[ -n "$_n" ] || _n=$(CDPATH= cd -P "$_p" 2>/dev/null && pwd || true)
		else
			_b="${_p##*/}"
			if [ -n "$_b" ]; then
				for _c in tty wwan usbmisc GobiQMI mhi_uci mhi; do
					if [ -e "${_sys_root}/class/${_c}/${_b}/device" ]; then
						_n=$(readlink -f "${_sys_root}/class/${_c}/${_b}/device" 2>/dev/null || true)
						[ -n "$_n" ] || _n=$(CDPATH= cd -P "${_sys_root}/class/${_c}/${_b}/device" 2>/dev/null && pwd || true)
						[ -n "$_n" ] && break
					fi
				done
			fi
			if [ -z "$_n" ] && [ -c "$_p" ]; then
				_n=$(resolve_char_dev_sysfs "$_p" "$_sys_root" 2>/dev/null || true)
			fi
		fi
		while [ -n "$_n" ] && [ "$_n" != "/" ] && [ "$_i" -lt 10 ]; do
			if [ -r "$_n/idVendor" ] && [ -r "$_n/idProduct" ]; then
				_bcls=""
				[ -r "$_n/bDeviceClass" ] && _bcls=$(cat "$_n/bDeviceClass" 2>/dev/null | tr -d ' \r\n' || true)
				if [ "$_bcls" != "09" ]; then
					printf '%s/modem_at_usb_%s.lock\n' "$_ld" "$(printf '%s' "${_n##*/}" | tr -cd 'A-Za-z0-9._-')"
					return 0
				fi
			fi
			if [ -r "$_n/vendor" ] && [ -r "$_n/device" ]; then
				case "${_n##*/}" in
					????:??:??.?)
						printf '%s/modem_at_pci_%s.lock\n' "$_ld" "$(printf '%s' "${_n##*/}" | tr -cd 'A-Za-z0-9._-')"
						return 0
						;;
				esac
			fi
			_par="${_n%/*}"; [ "$_par" != "$_n" ] || break; _n="$_par"; _i=$((_i + 1))
		done
	fi
	printf '%s/modem_at.lock\n' "$_ld"
}

dd_fd9_matches_lock() {
	local _lf="${1:-}" _f9_id="" _lf_id="" _f9_p="" _lf_p=""
	[ -n "$_lf" ] && [ -e /proc/self/fd/9 ] && [ -e "$_lf" ] || return 1
	if command -v stat >/dev/null 2>&1; then
		_f9_id=$(stat -Lc '%d:%i' /proc/self/fd/9 2>/dev/null || true)
		_lf_id=$(stat -Lc '%d:%i' "$_lf" 2>/dev/null || true)
		[ -n "$_f9_id" ] && [ "$_f9_id" = "$_lf_id" ] && return 0
		return 1
	fi
	_f9_p=$(readlink -f /proc/self/fd/9 2>/dev/null || true)
	_lf_p=$(readlink -f "$_lf" 2>/dev/null || true)
	[ -n "$_f9_p" ] && [ "$_f9_p" = "$_lf_p" ]
}

dd_timeout_run() {
	local _sec="$1" _is_fn=0 _trc=0
	shift
	[ "$#" -gt 0 ] || return 1
	case "$_sec" in ''|*[!0-9.]*|0) "$@"; return $? ;; esac
	case "$(type "$1" 2>/dev/null || true)" in *function*|*builtin*) _is_fn=1 ;; esac
	if [ "$_is_fn" -eq 0 ] && command -v timeout >/dev/null 2>&1; then
		if timeout --version >/dev/null 2>&1 && timeout -k 1 1 true >/dev/null 2>&1; then
			timeout -k 1 "$_sec" "$@" || _trc=$?
			case "$_trc" in 143|137) _trc=124 ;; esac
			return "$_trc"
		fi
		local _has_lk_fd=0 _fd_chk=""
		for _fd_chk in 3 4 5 6 7 8 9; do
			[ -e "/proc/self/fd/${_fd_chk}" ] && { _has_lk_fd=1; break; }
		done
		if [ "$_has_lk_fd" -eq 0 ]; then
			if timeout -k 1 1 true >/dev/null 2>&1; then
				timeout -k 1 "$_sec" "$@" || _trc=$?
				case "$_trc" in 143|137) _trc=124 ;; esac
				return "$_trc"
			elif timeout 1 true >/dev/null 2>&1; then
				timeout "$_sec" "$@" || _trc=$?
				case "$_trc" in 143|137) _trc=124 ;; esac
				return "$_trc"
			elif timeout -t 1 true >/dev/null 2>&1; then
				timeout -t "$_sec" "$@" || _trc=$?
				case "$_trc" in 143|137) _trc=124 ;; esac
				return "$_trc"
			fi
		fi
	fi
	(
		set +e
		_cpid=""
		_wpid=""
		_rc=0
		_sfd=4
		if [ -e /proc/self/fd/4 ]; then
			for _cand_fd in 8 5; do
				[ ! -e "/proc/self/fd/${_cand_fd}" ] && { _sfd="$_cand_fd"; break; }
			done
		fi
		if [ ! -e "/proc/self/fd/${_sfd}" ] && [ -e /proc/self/fd/0 ] && eval "{ command exec ${_sfd}<&0; } 2>/dev/null"; then
			eval "\"\$@\" <&${_sfd} ${_sfd}<&- &"
			_cpid=$!
			eval "{ command exec ${_sfd}<&-; } 2>/dev/null || true"
		else
			"$@" &
			_cpid=$!
		fi
		_tflag="/tmp/.dd_tmo.$$.${_cpid}"
		rm -f "$_tflag" 2>/dev/null || true
		(
			set +e
			{ command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
			_sp=""
			trap '[ -n "$_sp" ] && kill "$_sp" 2>/dev/null || true; exit 0' TERM INT
			sleep "$_sec" >/dev/null 2>&1 &
			_sp=$!
			wait "$_sp" 2>/dev/null || exit 0
			if kill -0 "$_cpid" 2>/dev/null; then
				: > "$_tflag" 2>/dev/null || true
				kill -TERM "$_cpid" 2>/dev/null || true
				sleep 1 >/dev/null 2>&1 &
				_sp=$!
				wait "$_sp" 2>/dev/null || true
				kill -KILL "$_cpid" 2>/dev/null || true
			fi
		) </dev/null >/dev/null 2>&1 &
		_wpid=$!
		wait "$_cpid" 2>/dev/null || _rc=$?
		kill "$_wpid" 2>/dev/null || true
		wait "$_wpid" 2>/dev/null || true
		if [ -e "$_tflag" ]; then
			rm -f "$_tflag" 2>/dev/null || true
			case "$_rc" in 143|137) _rc=124 ;; esac
		fi
		exit "$_rc"
	)
	return $?
}

dd_run_lsusb_safe() {
	if [ -n "${DOANDUY_LSUSB_OUT:-}" ]; then
		printf '%s\n' "$DOANDUY_LSUSB_OUT"
		return 0
	fi
	if [ -n "${DOANDUY_LSUSB_FILE:-}" ] && [ -r "${DOANDUY_LSUSB_FILE}" ]; then
		cat "$DOANDUY_LSUSB_FILE" 2>/dev/null
		return 0
	fi
	command -v lsusb >/dev/null 2>&1 || return 1
	if command -v timeout >/dev/null 2>&1; then
		if timeout 1 true >/dev/null 2>&1; then
			( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 2 lsusb ) </dev/null 2>/dev/null || true
		else
			( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout -t 2 lsusb ) </dev/null 2>/dev/null || true
		fi
		return 0
	fi
	( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec lsusb ) </dev/null 2>/dev/null || true
}

dd_is_xmm_vidpid() {
	local _v _p
	_v=$(printf '%s' "${1:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	_p=$(printf '%s' "${2:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	case "${_v}:${_p}" in
		8087:*|8086:7560|8086:7360|2cb7:0007|2cb7:0009|2cb7:000a|2cb7:0210|1199:a001|1519:0452) return 0 ;;
	esac
	return 1
}

dd_is_unswitched_usb_modem() {
	local _v _p
	_v=$(printf '%s' "${1:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	_p=$(printf '%s' "${2:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	case "${_v}:${_p}" in
		12d1:1f01|12d1:14fe|12d1:15ca|12d1:1446|12d1:1505|19d2:1225|19d2:1517|19d2:2000|19d2:0166|2001:a407|2001:a40a|2357:0200|1bbb:f000|1bbb:f017|05c6:1000|0e8d:0002|0e8d:7109|1e0e:f000|2cb7:0001) return 0 ;;
	esac
	return 1
}

dd_is_hostless_dhcp_vidpid() {
	local _v _p
	_v=$(printf '%s' "${1:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	_p=$(printf '%s' "${2:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	case "${_v}:${_p}" in
		12d1:14db|12d1:14dc|12d1:1442|12d1:157d|12d1:1597|19d2:1403|19d2:1405|1bbb:0195|1bbb:022c|2001:7e35|2001:7e3d|2357:000d|1782:4e00|1286:4e3c|2ecc:3010|2ecc:3012) return 0 ;;
	esac
	return 1
}

dd_pci_mhi_vendor() {
	local _node="${1:-}" _sv=""
	if [ -n "$_node" ] && [ -r "$_node/subsystem_vendor" ]; then
		_sv=$(sed 's/^0x//' "$_node/subsystem_vendor" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	fi
	case "$_sv" in
		17cb|1eac) printf 'quectel\n' ;;
		18d7|1199) printf 'sierra\n' ;;
		1c5d|1bc7) printf 'telit\n' ;;
		105b|0489|413c) printf 'foxconn\n' ;;
		2cb7) printf 'fibocom\n' ;;
		*) printf 'qualcomm\n' ;;
	esac
}

dd_wwan_vidpid_meta() {
	local _v _p
	_v=$(printf '%s' "${1:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	_p=$(printf '%s' "${2:-}" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	_DD_META_VENDOR=""
	_DD_META_GEN="4G"
	case "${_v}:${_p}" in
		0e8d:7126|0e8d:7127|14c3:4d75|0e8d:4d75) _DD_META_VENDOR="fibocom"; _DD_META_GEN="5G" ;;
		0e8d:0002|0e8d:00a5|0e8d:7109) _DD_META_VENDOR="mediatek"; _DD_META_GEN="4G" ;;
		2c7c:0800|2c7c:0801|2c7c:0802|2c7c:0900|2c7c:7001|2c7c:0316|2c7c:0122|1eac:*) _DD_META_VENDOR="quectel"; _DD_META_GEN="5G" ;;
		2c7c:*) _DD_META_VENDOR="quectel"; _DD_META_GEN="4G" ;;
		8087:*|8086:7560|8086:7360|1519:0452) _DD_META_VENDOR="fibocom"; _DD_META_GEN="4G" ;;
		2cb7:0104|2cb7:0105|2cb7:010b|2cb7:0110|2cb7:0111|2cb7:0115|2cb7:01a2|2cb7:01a3|2cb7:01a4|2cb7:0a04|2cb7:0a05|2cb7:0a06|2cb7:0a07|1508:1001) _DD_META_VENDOR="fibocom"; _DD_META_GEN="5G" ;;
		2cb7:*|1508:*) _DD_META_VENDOR="fibocom"; _DD_META_GEN="4G" ;;
		1199:90d2|1199:90d3|1199:90e1|1199:90e3|1199:0308) _DD_META_VENDOR="sierra"; _DD_META_GEN="5G" ;;
		1199:*|18d7:*) _DD_META_VENDOR="sierra"; _DD_META_GEN="4G" ;;
		413c:815*|413c:a10*) return 1 ;;
		413c:81df|413c:81e0|413c:81e4|413c:8217|0489:e0b4|0489:e0b5|0489:e0db|0489:e0f3|105b:*) _DD_META_VENDOR="foxconn"; _DD_META_GEN="5G" ;;
		413c:81*|413c:82*|0489:e0*) _DD_META_VENDOR="foxconn"; _DD_META_GEN="4G" ;;
		17cb:0306|17cb:0308|17cb:0309|17cb:*) _DD_META_VENDOR=$(dd_pci_mhi_vendor "${3:-}"); _DD_META_GEN="5G" ;;
		05c6:90d5|05c6:90db) _DD_META_VENDOR="qualcomm"; _DD_META_GEN="5G" ;;
		05c6:*) _DD_META_VENDOR="qualcomm"; _DD_META_GEN="4G" ;;
		12d1:15c3|12dc:*|3466:*) _DD_META_VENDOR="huawei"; _DD_META_GEN="5G" ;;
		12d1:*) _DD_META_VENDOR="huawei"; _DD_META_GEN="4G" ;;
		19d2:1485|19d2:1489) _DD_META_VENDOR="zte"; _DD_META_GEN="5G" ;;
		19d2:*) _DD_META_VENDOR="zte"; _DD_META_GEN="4G" ;;
		2ecc:*|1286:4e3c) _DD_META_VENDOR="asr"; _DD_META_GEN="4G" ;;
		1e0e:9011) _DD_META_VENDOR="simcom"; _DD_META_GEN="5G" ;;
		1e0e:*|1a0e:*) _DD_META_VENDOR="simcom"; _DD_META_GEN="4G" ;;
		2dee:4d22|2dee:4d23|2dee:4d38) _DD_META_VENDOR="meig"; _DD_META_GEN="5G" ;;
		2dee:*) _DD_META_VENDOR="meig"; _DD_META_GEN="4G" ;;
		1bc7:1050|1bc7:1070|1c5d:*) _DD_META_VENDOR="telit"; _DD_META_GEN="5G" ;;
		1bc7:*) _DD_META_VENDOR="telit"; _DD_META_GEN="4G" ;;
		305a:1421|305a:1404) _DD_META_VENDOR="gosuncn"; _DD_META_GEN="5G" ;;
		305a:*) _DD_META_VENDOR="gosuncn"; _DD_META_GEN="4G" ;;
		1e2d:00b3|1e2d:00b7) _DD_META_VENDOR="thales"; _DD_META_GEN="5G" ;;
		1e2d:*) _DD_META_VENDOR="thales"; _DD_META_GEN="4G" ;;
		3763:*) _DD_META_VENDOR="neoway"; _DD_META_GEN="4G" ;;
		1782:4e00) _DD_META_VENDOR="openluat"; _DD_META_GEN="4G" ;;
		1782:*) _DD_META_VENDOR="unisoc"; _DD_META_GEN="4G" ;;
		1bbb:*) _DD_META_VENDOR="alcatel"; _DD_META_GEN="4G" ;;
		2001:4a*|2001:3c*|2001:1a*) return 1 ;;
		2001:7e*|2001:a4*|2001:a8*|2001:ab*) _DD_META_VENDOR="dlink"; _DD_META_GEN="4G" ;;
		2357:060*) return 1 ;;
		2357:000d|2357:020*|2357:900*) _DD_META_VENDOR="tplink"; _DD_META_GEN="4G" ;;
		2cd2:*) _DD_META_VENDOR="mikrotik"; _DD_META_GEN="4G" ;;
		1546:01a*) return 1 ;;
		1546:11*) _DD_META_VENDOR="ublox"; _DD_META_GEN="4G" ;;
		*) return 1 ;;
	esac
	return 0
}

dd_lsusb_desc_for_vidpid() {
	local _ls_text="$1" _vp="$2"
	[ -n "$_ls_text" ] && [ -n "$_vp" ] || return 1
	printf '%s\n' "$_ls_text" | awk -v vp="$_vp" '
		{
			low = tolower($0)
			idx = index(low, "id " vp)
			if (idx > 0) {
				desc = substr($0, idx + 3 + length(vp))
				gsub(/^[[:space:]]+|[[:space:]\r]+$/, "", desc)
				gsub(/\|/, "/", desc)
				if (desc != "") { print desc; exit }
			}
		}
	'
}

# Unified USB smartphone tethering classifier (shared by dd_lsusb_detect_wwan, duydoan5g_dialer, stash & hotplug).
# Return 0 iff USB device is a phone tether (ipheth, OEM phone VID even with ttyACM*, or shared chipset VID with ADB ff/42/01).
dd_is_usb_phone_sysfs() {
	local _u_root="${1:-}" _drv="${2:-}" _vid="${3:-}" _pid="${4:-}"
	local _ifd="" _ic="" _is="" _ip="" _has_adb=0 _has_ttyusb=0 _has_ttyacm=0
	_vid=$(printf '%s' "$_vid" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	_pid=$(printf '%s' "$_pid" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	[ "$_drv" = "ipheth" ] && return 0
	[ "$_vid" = "05ac" ] && return 0
	[ -n "$_u_root" ] && [ -d "$_u_root" ] || return 1
	[ -z "$_vid" ] && [ -r "$_u_root/idVendor" ] && _vid=$(tr 'A-F' 'a-f' < "$_u_root/idVendor" 2>/dev/null | tr -cd '0-9a-f')
	[ -z "$_pid" ] && [ -r "$_u_root/idProduct" ] && _pid=$(tr 'A-F' 'a-f' < "$_u_root/idProduct" 2>/dev/null | tr -cd '0-9a-f')
	case "$_drv" in
		""|rndis_host|cdc_ether|cdc_ncm|cdc_subset) ;;
		*) return 1 ;;
	esac
	if find "$_u_root" -maxdepth 4 \( -name 'cdc-wdm*' -o -name 'wwan*mbim*' -o -name 'wwan*qmi*' -o -name 'qcqmi*' \) 2>/dev/null | grep -q .; then
		return 1
	fi
	case "$_vid" in
		12d1|2ecc|1286|2c7c|2cb7|8087|1508|1519|1199|12dc|3466|1e0e|1a0e|2dee|1bc7|305a|1e2d|3763|413c|19d2|1bbb|2001|2357|2cd2|1546)
			return 1 ;;
	esac
	case "$_vid" in
		04e8|18d1|2717|22d9|2d95|2a70|0fce|22b8|0bb4|1004|29a9)
			return 0 ;;
	esac
	for _ifd in "$_u_root"/*:*; do
		[ -d "$_ifd" ] || continue
		_ic=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceClass" 2>/dev/null | tr -cd '0-9a-f' || true)
		_is=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceSubClass" 2>/dev/null | tr -cd '0-9a-f' || true)
		_ip=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceProtocol" 2>/dev/null | tr -cd '0-9a-f' || true)
		[ "${_ic}:${_is}:${_ip}" = "ff:42:01" ] && _has_adb=1
	done
	find "$_u_root" -maxdepth 4 -name 'ttyUSB*' 2>/dev/null | grep -q . && _has_ttyusb=1
	find "$_u_root" -maxdepth 4 -name 'ttyACM*' 2>/dev/null | grep -q . && _has_ttyacm=1
	case "$_vid" in
		05c6|0e8d|1782|0489)
			[ "$_has_adb" -eq 1 ] && [ "$_has_ttyusb" -eq 0 ] && return 0
			return 1 ;;
	esac
	[ "$_has_ttyusb" -eq 0 ] && [ "$_has_ttyacm" -eq 0 ] && return 0
	[ "$_has_adb" -eq 1 ] && [ "$_has_ttyusb" -eq 0 ] && return 0
	return 1
}

# Build a sanitized per-enumeration netdev identity token (returns 1 on transiently unreadable sysfs).
dd_netdev_card_gen() {
	local _nd="${1:-}" _sys_r="${WWAN_SYSFS:-/sys}" _idx="" _devp="" _par="" _vid="" _pid="" _ser="" _bus="" _dnum="" _raw=""
	[ -n "$_nd" ] && [ -d "${_sys_r}/class/net/${_nd}" ] || return 1
	_idx=$(tr -cd '0-9' < "${_sys_r}/class/net/${_nd}/ifindex" 2>/dev/null || true)
	[ -n "$_idx" ] || return 1
	_devp=$(readlink -f "${_sys_r}/class/net/${_nd}/device" 2>/dev/null || true)
	[ -n "$_devp" ] || return 1
	_par=$(dd_physical_parent "$_devp" 2>/dev/null || true)
	if [ -n "$_par" ] && [ -r "$_par/idVendor" ] && [ -r "$_par/idProduct" ]; then
		_vid=$(tr 'A-F' 'a-f' < "$_par/idVendor" 2>/dev/null | tr -cd '0-9a-f')
		_pid=$(tr 'A-F' 'a-f' < "$_par/idProduct" 2>/dev/null | tr -cd '0-9a-f')
		[ -r "$_par/serial" ] && _ser=$(tr -cd 'A-Za-z0-9._-' < "$_par/serial" 2>/dev/null || true)
		[ -r "$_par/busnum" ] && _bus=$(tr -cd '0-9' < "$_par/busnum" 2>/dev/null || true)
		[ -r "$_par/devnum" ] && _dnum=$(tr -cd '0-9' < "$_par/devnum" 2>/dev/null || true)
		_raw="i${_idx}:u:${_par##*/}:${_vid}:${_pid}:${_ser}:${_bus}.${_dnum}"
	elif [ -n "$_par" ] && [ -r "$_par/vendor" ] && [ -r "$_par/device" ]; then
		_vid=$(sed 's/^0x//' "$_par/vendor" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
		_pid=$(sed 's/^0x//' "$_par/device" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
		_raw="i${_idx}:p:${_par##*/}:${_vid}:${_pid}"
	else
		_raw="i${_idx}:d:${_devp##*/}"
	fi
	printf '%s\n' "$(printf '%s' "$_raw" | tr -cd 'A-Za-z0-9._:-')"
}

dd_netdev_lock_path() {
	local _safe=""
	_safe=$(printf '%s' "${1:-}" | tr -cd 'A-Za-z0-9_.-')
	[ -n "$_safe" ] || _safe="none"
	printf '%s/doanduy_netdev_%s.lock\n' "${WWAN_LOCK_DIR:-/var/lock}" "$_safe"
}

dd_claim_owner_alive() {
	local _cf="${1:-}" _self="${2:-}" _c_if="" _c_pid="" _c_ticks="" _c_gen="" _cur_ticks=""
	[ -r "$_cf" ] || return 1
	IFS='|' read -r _c_if _c_pid _c_ticks _c_gen < "$_cf" 2>/dev/null || return 1
	[ -n "$_c_if" ] || return 1
	[ -n "$_self" ] && [ "$_c_if" = "$_self" ] && return 1
	case "$_c_pid" in ''|*[!0-9]*|0|1) return 1 ;; esac
	kill -0 "$_c_pid" 2>/dev/null || return 1
	if [ -n "$_c_ticks" ] && [ "$_c_ticks" != "0" ] && [ -r "/proc/${_c_pid}/stat" ]; then
		_cur_ticks=$(sed 's/^.*)[[:space:]]*//' "/proc/${_c_pid}/stat" 2>/dev/null | awk '{print $20}')
		[ -n "$_cur_ticks" ] && [ "$_cur_ticks" = "$_c_ticks" ] || return 1
	fi
	return 0
}

# Return 0 iff netdev is explicitly owned by another enabled non-mwan_auto UCI interface or a live dialer claim.
dd_netdev_owned_by_other_uci() {
	local _nd="${1:-}" _self="${2:-}" _run_d="${WWAN_RUN_DIR:-/var/run/doanduy}" _cfg_d="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
	local _sec="" _dis="" _proto="" _dev="" _ifn="" _cf="" _uci_bin="uci"
	[ -n "$_nd" ] || return 1
	_cf="${_run_d}/claimed_netdev_$(printf '%s' "$_nd" | tr -cd 'A-Za-z0-9_.-')"
	dd_claim_owner_alive "$_cf" "$_self" && return 0
	[ "$_cfg_d" != "/etc/config" ] && _uci_bin="uci -c $_cfg_d"
	for _sec in $($_uci_bin -q show network 2>/dev/null | sed -n "s/^network\.\([^.=]*\)=interface$/\1/p"); do
		[ "$_sec" = "$_self" ] && continue
		case "$_sec" in mwan_auto_*|loopback) continue ;; esac
		_dis=$($_uci_bin -q get "network.${_sec}.disabled" 2>/dev/null || echo 0)
		[ "$_dis" = "1" ] && continue
		_proto=$($_uci_bin -q get "network.${_sec}.proto" 2>/dev/null || true)
		_dev=$($_uci_bin -q get "network.${_sec}.device" 2>/dev/null || true)
		_ifn=$($_uci_bin -q get "network.${_sec}.ifname" 2>/dev/null || true)
		if [ "$_dev" = "$_nd" ] || [ "$_ifn" = "$_nd" ]; then
			[ "$_proto" != "duydoan5g" ] && return 0
			[ "$_proto" = "duydoan5g" ] && [ -r "$_cf" ] && dd_claim_owner_alive "$_cf" "$_self" && return 0
		fi
	done
	return 1
}

dd_lsusb_detect_wwan() {
	local _flt="${1:-}" _sys_root="${WWAN_SYSFS:-/sys}" _dev_root="${WWAN_DEV_ROOT:-${DOANDUY_DEV_ROOT:-/dev}}"
	local _flt_slot="" _p_par="" _ls_out="" _seen_dirs=" " _seen_vp=" " _cand_dirs="" _d="" _rp="" _bcls=""
	if [ -n "$_flt" ] && [ "$_flt" != "all" ] && [ "$_flt" != "auto" ]; then
		case "$_flt" in
			usb:*|pci:*) _flt_slot="$_flt" ;;
			*)
				_p_par=$(dd_physical_parent "$_flt" 2>/dev/null || true)
				if [ -n "$_p_par" ]; then
					if [ -r "$_p_par/idVendor" ]; then
						_flt_slot="usb:${_p_par##*/}"
					elif [ -r "$_p_par/vendor" ]; then
						_flt_slot="pci:${_p_par##*/}"
					fi
				fi
				;;
		esac
		[ -n "$_flt_slot" ] || return 1
	fi
	_ls_out=$(dd_run_lsusb_safe 2>/dev/null || true)

	if [ -d "$_sys_root/bus/usb/devices" ]; then
		for _d in "$_sys_root/bus/usb/devices"/*; do
			[ -e "$_d" ] || continue
			case "${_d##*/}" in *:*) continue ;; esac
			[ -r "$_d/idVendor" ] && [ -r "$_d/idProduct" ] && _cand_dirs="${_cand_dirs} ${_d}"
		done
	fi
	if [ -z "$_cand_dirs" ] && [ -d "$_sys_root/devices" ]; then
		for _d in $(find "$_sys_root/devices" -maxdepth 4 -name idVendor 2>/dev/null | sort); do
			_cand_dirs="${_cand_dirs} ${_d%/idVendor}"
		done
	fi

	for _d in $_cand_dirs; do
		[ -r "$_d/idVendor" ] && [ -r "$_d/idProduct" ] || continue
		_rp=$(readlink -f "$_d" 2>/dev/null || printf '%s' "$_d")
		case "$_seen_dirs" in *" ${_rp} "*) continue ;; esac
		_seen_dirs="${_seen_dirs}${_rp} "
		_bcls=$(tr 'A-F' 'a-f' < "$_rp/bDeviceClass" 2>/dev/null | tr -d ' \r\n' || true)
		[ "$_bcls" = "09" ] && continue
		local _sid="${_rp##*/}" _slot="" _vid="" _pid="" _vp="" _known=0 _mfg="" _prod="" _desc=""
		_slot="usb:${_sid}"
		[ -n "$_flt_slot" ] && [ "$_flt_slot" != "$_slot" ] && continue
		_vid=$(tr 'A-F' 'a-f' < "$_rp/idVendor" 2>/dev/null | tr -cd '0-9a-f')
		_pid=$(tr 'A-F' 'a-f' < "$_rp/idProduct" 2>/dev/null | tr -cd '0-9a-f')
		[ -n "$_vid" ] && [ -n "$_pid" ] || continue
		case "$_vid" in 1d6b|0bda|0b95) continue ;; esac
		_vp="${_vid}:${_pid}"
		_seen_vp="${_seen_vp}${_vp} "
		if dd_wwan_vidpid_meta "$_vid" "$_pid"; then _known=1; fi

		local _ifd="" _icls="" _isub="" _iprt="" _ifn="" _if_drv="" _np="" _nd="" _nd_drv="" _cp="" _cn="" _tp="" _tn=""
		local _has_mbim=0 _has_ncm=0 _has_qmi=0 _has_dhcp=0 _has_storage=0 _has_ttyacm=0
		local _mbim_net="" _mbim_drv="" _mbim_ctrl="" _ncm_net="" _ncm_drv="" _qmi_net="" _qmi_drv="" _qmi_ctrl=""
		local _dhcp_net="" _dhcp_drv="" _any_ctrl="" _best_at="" _best_at_pri=99 _at_pri=50
		for _ifd in "$_rp/${_sid}:"*; do
			[ -d "$_ifd" ] || continue
			_icls=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceClass" 2>/dev/null | tr -d ' \r\n' || true)
			_isub=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceSubClass" 2>/dev/null | tr -d ' \r\n' || true)
			_iprt=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceProtocol" 2>/dev/null | tr -d ' \r\n' || true)
			_ifn=$(tr 'A-F' 'a-f' < "$_ifd/bInterfaceNumber" 2>/dev/null | tr -d ' \r\n' || true)
			_if_drv=""
			if [ -L "$_ifd/driver" ]; then
				_if_drv=$(basename "$(readlink "$_ifd/driver" 2>/dev/null)" 2>/dev/null || true)
			fi
			[ "$_icls" = "08" ] && _has_storage=1 || true
			for _np in "$_ifd"/net/*; do
				[ -d "$_np" ] || continue
				_nd="${_np##*/}"
				if [ -d "$_np/wireless" ] || [ -d "$_np/phy80211" ] || [ -e "$_np/brport" ] || [ -L "$_np/master" ] || \
				   [ -d "$_sys_root/class/net/${_nd}/wireless" ] || [ -d "$_sys_root/class/net/${_nd}/phy80211" ] || \
				   [ -e "$_sys_root/class/net/${_nd}/brport" ] || [ -L "$_sys_root/class/net/${_nd}/master" ]; then
					continue
				fi
				_nd_drv="$_if_drv"
				if [ -z "$_nd_drv" ] && [ -L "$_sys_root/class/net/${_nd}/device/driver" ]; then
					_nd_drv=$(basename "$(readlink "$_sys_root/class/net/${_nd}/device/driver" 2>/dev/null)" 2>/dev/null || true)
				fi
				case "$_nd_drv" in
					r8152|r8153_ecm|ax88179_178a|asix|rtl8150|smsc95xx|smsc75xx|lan78xx|aqc111|dm9601|sr9700|mcs7830|pegasus|kaweth|catc|gl620a|net1080|plusb|ch9200|mt76*|mt79*|rt2800*|rtl8*|ath9k*|ath10k*) continue ;;
				esac
				case "${_nd_drv}:${_icls}:${_isub}:${_iprt}" in
					cdc_mbim:*|*:02:0e:*)
						_has_mbim=1
						[ -n "$_mbim_net" ] || { _mbim_net="$_nd"; _mbim_drv="${_nd_drv:-cdc_mbim}"; }
						;;
					qmi_wwan*:*|GobiNet:*)
						_has_qmi=1
						[ -n "$_qmi_net" ] || { _qmi_net="$_nd"; _qmi_drv="$_nd_drv"; }
						;;
					cdc_ncm:*|*:02:0d:*)
						_has_ncm=1
						[ -n "$_ncm_net" ] || { _ncm_net="$_nd"; _ncm_drv="${_nd_drv:-cdc_ncm}"; }
						;;
					huawei_cdc_ncm:*|cdc_ether:*|rndis_host:*|sierra_net:*|cdc_subset:*|ipheth:*|*:02:06:*|*:e0:01:03|*:02:02:ff|*:ff:01:03)
						_has_dhcp=1
						[ -n "$_dhcp_net" ] || { _dhcp_net="$_nd"; _dhcp_drv="${_nd_drv:-cdc_ether}"; }
						;;
				esac
			done
			for _cp in "$_ifd"/usbmisc/cdc-wdm* "$_ifd"/wwan/wwan* "$_ifd"/GobiQMI/qcqmi*; do
				[ -e "$_cp" ] || continue
				_cn="${_cp##*/}"
				case "${_if_drv}:${_icls}:${_isub}:${_cn}" in
					cdc_mbim:*|*:02:0e:*|*:*:*:*mbim*|*:*:*:*MBIM*)
						[ -n "$_mbim_ctrl" ] || _mbim_ctrl="${_dev_root}/${_cn}"
						_has_mbim=1
						;;
					qmi_wwan*:*|GobiNet:*|*:*:*:*qmi*|*:*:*:*QMI*|*:*:*:qcqmi*)
						[ -n "$_qmi_ctrl" ] || _qmi_ctrl="${_dev_root}/${_cn}"
						_has_qmi=1
						;;
					*)
						[ -n "$_any_ctrl" ] || _any_ctrl="${_dev_root}/${_cn}"
						;;
				esac
			done
			for _tp in "$_ifd"/ttyUSB[0-9]* "$_ifd"/tty/ttyUSB[0-9]* "$_ifd"/ttyACM[0-9]* "$_ifd"/tty/ttyACM[0-9]*; do
				[ -e "$_tp" ] || continue
				_tn="${_tp##*/}"
				case "$_tn" in ttyACM*) _has_ttyacm=1 ;; esac
				if dd_port_allowed_for_usb "$_ifd" "$_vid" "$_pid"; then
					_at_pri=50
					local _if_lbl_tok=""
					if [ -r "$_ifd/interface" ]; then
						_if_lbl_tok=" $(tr 'A-Z' 'a-z' < "$_ifd/interface" 2>/dev/null | tr -cs 'a-z0-9' ' ') "
					fi
					case "$_if_lbl_tok" in
						*" at "*) _at_pri=0 ;;
						*)
							if dd_is_xmm_vidpid "$_vid" "$_pid"; then
								case "$_ifn" in
									06) _at_pri=1 ;;
									04) _at_pri=2 ;;
									08) _at_pri=3 ;;
									02) _at_pri=9 ;;
									00) _at_pri=8 ;;
								esac
							elif case "${_vid}:${_pid}" in 1bc7:105*|1bc7:106*|1bc7:107*|1bc7:108*|1bc7:1201|2c7c:0900|2c7c:7001) true ;; *) false ;; esac; then
								case "$_ifn" in
									04) _at_pri=1 ;;
									05) _at_pri=2 ;;
									03) _at_pri=3 ;;
									02) _at_pri=4 ;;
								esac
							else
								case "$_ifn" in
									02) _at_pri=1 ;;
									03) _at_pri=2 ;;
									04) _at_pri=3 ;;
									05) _at_pri=4 ;;
									06) _at_pri=5 ;;
								esac
							fi
							;;
					esac
					if [ "$_at_pri" -lt "$_best_at_pri" ]; then
						_best_at_pri="$_at_pri"
						_best_at="${_dev_root}/${_tn}"
					fi
				fi
			done
		done

		local _rec_proto="" _dial_mode="" _out_net="" _out_ctrl="" _out_drv=""
		if [ "$_has_mbim" -eq 1 ]; then
			_rec_proto="mbim"
			_dial_mode="cm_mbim"
			_out_net="$_mbim_net"
			_out_drv="${_mbim_drv:-cdc_mbim}"
			_out_ctrl="${_mbim_ctrl:-$_any_ctrl}"
		elif [ "$_has_ncm" -eq 1 ] && dd_is_xmm_vidpid "$_vid" "$_pid" && { [ "$_has_ttyacm" -eq 1 ] || [ -n "$_best_at" ]; }; then
			_rec_proto="xmm"
			_dial_mode="xmm_ncm"
			_out_net="$_ncm_net"
			_out_drv="${_ncm_drv:-cdc_ncm}"
			_out_ctrl="$_best_at"
		elif [ "$_has_qmi" -eq 1 ]; then
			_rec_proto="qmi"
			_dial_mode="cm_qmi"
			_out_net="$_qmi_net"
			_out_drv="${_qmi_drv:-qmi_wwan}"
			_out_ctrl="${_qmi_ctrl:-$_any_ctrl}"
		elif [ "$_has_dhcp" -eq 1 ] || [ "$_has_ncm" -eq 1 ]; then
			_rec_proto="dhcp"
			_out_net="${_dhcp_net:-$_ncm_net}"
			_out_drv="${_dhcp_drv:-$_ncm_drv}"
			if dd_is_usb_phone_sysfs "$_rp" "$_out_drv" "$_vid" "$_pid"; then
				_best_at=""
				_dial_mode="phone_dhcp"
				_DD_META_VENDOR="phone"
				_DD_META_GEN="5G"
			elif [ "$_DD_META_VENDOR" = "fibocom" ] && [ "$_vid" = "0e8d" ] && [ -n "$_best_at" ]; then
				_dial_mode="fm350_usb"
			elif dd_is_hostless_dhcp_vidpid "$_vid" "$_pid" || [ -z "$_best_at" ]; then
				_dial_mode="hostless_dhcp"
			else
				_dial_mode="at_dhcp"
			fi
		elif dd_is_unswitched_usb_modem "$_vid" "$_pid" && [ "$_has_storage" -eq 1 ]; then
			_rec_proto="usbmode_switch"
			_dial_mode="usbmode_switch"
			_out_drv="usb-storage"
		elif dd_is_unswitched_usb_modem "$_vid" "$_pid" && [ -z "$_best_at" ]; then
			_rec_proto="usbmode_switch"
			_dial_mode="usbmode_switch"
			_out_drv="usb-storage"
		elif [ "$_known" -eq 1 ] && [ -n "$_best_at" ]; then
			_rec_proto="modemmanager"
			_dial_mode="modemmanager"
			_out_drv="option"
			_out_ctrl="$_best_at"
		else
			continue
		fi

		_desc=$(dd_lsusb_desc_for_vidpid "$_ls_out" "$_vp" 2>/dev/null || true)
		if [ -z "$_desc" ]; then
			[ -r "$_rp/manufacturer" ] && _mfg=$(tr -d '\r\n|' < "$_rp/manufacturer" 2>/dev/null || true)
			[ -r "$_rp/product" ] && _prod=$(tr -d '\r\n|' < "$_rp/product" 2>/dev/null || true)
			_desc="${_mfg}${_mfg:+ }${_prod}"
			_desc=$(printf '%s' "$_desc" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
		fi
		[ -n "$_desc" ] || _desc="${_DD_META_VENDOR:-usb} ${_vp}"
		printf '%s|usb|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
			"$_slot" "$_vp" "$_rec_proto" "$_dial_mode" "$_out_net" "$_out_ctrl" "$_best_at" "$_out_drv" \
			"${_DD_META_VENDOR:-unknown}" "${_DD_META_GEN:-4G}" "$_rp" "$_desc"
	done

	# Emit lsusb-discovered unswitched 4G Mass Storage sticks not yet enumerated as WWAN sysfs nodes
	if [ -n "$_ls_out" ] && [ -z "$_flt_slot" ]; then
		printf '%s\n' "$_ls_out" | awk '
			{
				low = tolower($0)
				if (match(low, /id [0-9a-f]{4}:[0-9a-f]{4}/)) {
					vp = substr(low, RSTART + 3, 9)
					desc = substr($0, RSTART + 12)
					gsub(/^[[:space:]]+|[[:space:]\r]+$/, "", desc)
					gsub(/\|/, "/", desc)
					bus = "0"; dev = "0"
					if (match(low, /bus [0-9]+/)) { bus = substr(low, RSTART + 4, RLENGTH - 4) }
					if (match(low, /device [0-9]+/)) { dev = substr(low, RSTART + 7, RLENGTH - 7) }
					print bus "-" dev "|" vp "|" desc
				}
			}
		' | while IFS='|' read -r _lbd _lvp _ldesc; do
			[ -n "$_lvp" ] || continue
			case "$_seen_vp" in *" ${_lvp} "*) continue ;; esac
			local _lv="${_lvp%%:*}" _lp="${_lvp#*:}"
			if dd_is_unswitched_usb_modem "$_lv" "$_lp"; then
				dd_wwan_vidpid_meta "$_lv" "$_lp" || true
				printf 'usb:lsusb-%s|usb|%s|usbmode_switch|usbmode_switch||||usb-storage|%s|%s||%s\n' \
					"$_lbd" "$_lvp" "${_DD_META_VENDOR:-unknown}" "${_DD_META_GEN:-4G}" "${_ldesc:-$_lvp}"
			fi
		done
	fi

	# PCIe WWAN scan (iosm Intel XMM 7560/7360, mtk_t7xx FM350/T700, mhi_net Qualcomm X55/X62/X65/EM919x)
	local _pci_dirs="" _pd="" _prp="" _seen_pci=" "
	if [ -d "$_sys_root/bus/pci/devices" ]; then
		for _pd in "$_sys_root/bus/pci/devices"/*; do
			[ -e "$_pd" ] && [ -r "$_pd/vendor" ] && [ -r "$_pd/device" ] && _pci_dirs="${_pci_dirs} ${_pd}"
		done
	fi
	if [ -z "$_pci_dirs" ] && [ -d "$_sys_root/devices" ]; then
		for _pd in $(find "$_sys_root/devices" -maxdepth 4 -name vendor 2>/dev/null | sort); do
			_pci_dirs="${_pci_dirs} ${_pd%/vendor}"
		done
	fi
	for _pd in $_pci_dirs; do
		[ -r "$_pd/vendor" ] && [ -r "$_pd/device" ] || continue
		_prp=$(readlink -f "$_pd" 2>/dev/null || printf '%s' "$_pd")
		case "${_prp##*/}" in ????:??:??.?) ;; *) continue ;; esac
		case "$_seen_pci" in *" ${_prp} "*) continue ;; esac
		_seen_pci="${_seen_pci}${_prp} "
		local _pslot="pci:${_prp##*/}" _pvid="" _ppid="" _pvp="" _pdrv="" _pknown=0
		[ -n "$_flt_slot" ] && [ "$_flt_slot" != "$_pslot" ] && continue
		_pvid=$(sed 's/^0x//' "$_prp/vendor" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
		_ppid=$(sed 's/^0x//' "$_prp/device" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
		[ -n "$_pvid" ] && [ -n "$_ppid" ] || continue
		_pvp="${_pvid}:${_ppid}"
		if [ -L "$_prp/driver" ]; then
			_pdrv=$(basename "$(readlink "$_prp/driver" 2>/dev/null)" 2>/dev/null || true)
		fi
		if dd_wwan_vidpid_meta "$_pvid" "$_ppid"; then _pknown=1; fi
		if [ "$_pvid" = "17cb" ]; then
			_DD_META_VENDOR=$(dd_pci_mhi_vendor "$_prp")
			_DD_META_GEN="5G"
		fi
		local _pnet="" _pmbim="" _pqmi="" _pat="" _pnp="" _pcp="" _pcn=""
		for _pnp in "$_prp"/net/* "$_sys_root"/class/net/*; do
			[ -e "$_pnp" ] || continue
			local _pcand_nd="${_pnp##*/}"
			if [ -d "$_pnp/wireless" ] || [ -d "$_pnp/phy80211" ] || [ -e "$_pnp/brport" ] || [ -L "$_pnp/master" ] || \
			   [ -d "$_sys_root/class/net/${_pcand_nd}/wireless" ] || [ -d "$_sys_root/class/net/${_pcand_nd}/phy80211" ] || \
			   [ -e "$_sys_root/class/net/${_pcand_nd}/brport" ] || [ -L "$_sys_root/class/net/${_pcand_nd}/master" ]; then
				continue
			fi
			case "$_pnp" in
				"$_prp"/net/*) [ -n "$_pnet" ] || _pnet="$_pcand_nd" ;;
				*)
					local _pnd_sys=""
					_pnd_sys=$(readlink -f "$_pnp/device" 2>/dev/null || true)
					case "${_pnd_sys}/" in
						"${_prp}/"*) [ -n "$_pnet" ] || _pnet="$_pcand_nd" ;;
					esac
					;;
			esac
		done
		for _pcp in "$_prp"/wwan/wwan* "$_prp"/mhi*/wwan/wwan* "$_sys_root"/class/wwan/wwan* "$_sys_root"/class/mhi_uci/mhi*; do
			[ -e "$_pcp" ] || continue
			case "$_pcp" in
				"$_prp"/*) ;;
				*)
					local _pcs=""
					_pcs=$(readlink -f "$_pcp/device" 2>/dev/null || readlink -f "$_pcp" 2>/dev/null || true)
					case "${_pcs}/" in "${_prp}/"*) ;; *) continue ;; esac
					;;
			esac
			_pcn="${_pcp##*/}"
			case "$_pcn" in
				*mbim*|*MBIM*) [ -n "$_pmbim" ] || _pmbim="${_dev_root}/${_pcn}" ;;
				*qmi*|*QMI*)   [ -n "$_pqmi" ] || _pqmi="${_dev_root}/${_pcn}" ;;
				*at*|*AT*|*DUN*) [ -n "$_pat" ] || _pat="${_dev_root}/${_pcn}" ;;
			esac
		done
		if [ -z "$_pdrv" ] && [ -n "$_pnet" ] && [ -L "$_sys_root/class/net/${_pnet}/device/driver" ]; then
			_pdrv=$(basename "$(readlink "$_sys_root/class/net/${_pnet}/device/driver" 2>/dev/null)" 2>/dev/null || true)
		fi
		case "$_pdrv" in
			iosm|mtk_t7xx|mhi_net|mhi-pci-generic|mhi_pci_generic) ;;
			*) [ "$_pknown" -eq 1 ] && { [ -n "$_pnet" ] || [ -n "$_pmbim" ] || [ -n "$_pqmi" ] || [ -n "$_pat" ]; } || continue ;;
		esac
		local _prec="" _pmode="" _pctrl=""
		if [ "$_pdrv" = "iosm" ] || dd_is_xmm_vidpid "$_pvid" "$_ppid"; then
			_prec="xmm"; _pmode="xmm_pcie"; _pctrl="$_pat"; _DD_META_VENDOR="fibocom"; _DD_META_GEN="4G"
		elif [ "$_pdrv" = "mtk_t7xx" ] || { { [ "$_pvp" = "14c3:4d75" ] || [ "$_pvp" = "0e8d:4d75" ]; } && [ -n "$_pmbim" ]; }; then
			_prec="mbim"; _pmode="mtk_pcie"; _pctrl="$_pmbim"; _DD_META_VENDOR="fibocom"; _DD_META_GEN="5G"
		elif [ -n "$_pqmi" ]; then
			_prec="qmi"; _pmode="cm_qmi"; _pctrl="$_pqmi"
		elif [ -n "$_pmbim" ]; then
			_prec="mbim"; _pmode="cm_mbim"; _pctrl="$_pmbim"
		else
			continue
		fi
		printf '%s|pci|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
			"$_pslot" "$_pvp" "$_prec" "$_pmode" "$_pnet" "$_pctrl" "$_pat" "${_pdrv:-pcie}" \
			"${_DD_META_VENDOR:-qualcomm}" "${_DD_META_GEN:-5G}" "$_prp" "PCIe ${_DD_META_VENDOR:-WWAN} ${_pvp}"
	done
	return 0
}

dd_lsusb_eval_slot() {
	local _row=""
	DD_WWAN_SLOT=""; DD_WWAN_BUS=""; DD_WWAN_VIDPID=""; DD_WWAN_PROTO=""; DD_WWAN_MODE=""
	DD_WWAN_NETDEV=""; DD_WWAN_CTRL=""; DD_WWAN_AT=""; DD_WWAN_DRV=""; DD_WWAN_VENDOR=""
	DD_WWAN_GEN=""; DD_WWAN_SYSFS=""; DD_WWAN_DESC=""
	_row=$(dd_lsusb_detect_wwan "${1:-}" 2>/dev/null | head -n 1 || true)
	[ -n "$_row" ] || return 1
	IFS='|' read -r DD_WWAN_SLOT DD_WWAN_BUS DD_WWAN_VIDPID DD_WWAN_PROTO DD_WWAN_MODE \
		DD_WWAN_NETDEV DD_WWAN_CTRL DD_WWAN_AT DD_WWAN_DRV DD_WWAN_VENDOR DD_WWAN_GEN \
		DD_WWAN_SYSFS DD_WWAN_DESC <<EOF_DD_WWAN
$_row
EOF_DD_WWAN
	[ -n "$DD_WWAN_PROTO" ]
}

# --- r230: Zero-Flash-Wear Daily & Monthly Data Usage Accumulator ---
# Samples netdev rx_bytes/tx_bytes in RAM (/tmp/dd_traffic) and flushes to Flash
# (/etc/config/doanduy_traffic) at most once every 900s (15 min) or on day/month rollover.
dd_traffic_sample() {
	local key="$1" netdev="$2" force_flush="${3:-0}"
	local ram_dir="${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}"
	local pst_dir="${DD_TRAFFIC_PERSIST_DIR:-/etc/config/doanduy_traffic}"
	local sys_root="${DD_SYSFS_ROOT:-${WWAN_SYSFS:-/sys}}"
	local safe_k="" rx=0 tx=0 prev_rx="" prev_tx="" drx=0 dtx=0
	local today="" month="" now_ep=0 last_fl=0
	local d_date="" d_rx=0 d_tx=0 m_date="" m_rx=0 m_tx=0 rolled=0
	safe_k=$(printf '%s' "${key:-default}" | tr -cd 'A-Za-z0-9_-')
	[ -n "$safe_k" ] && [ -n "$netdev" ] || return 1
	[ -r "${sys_root}/class/net/${netdev}/statistics/rx_bytes" ] || return 1
	mkdir -p "$ram_dir" 2>/dev/null || return 1
	now_ep=$(date +%s 2>/dev/null || echo 0)
	case "$now_ep" in ''|*[!0-9]*) now_ep=0 ;; esac
	local _ntp_ok=0
	local _ntp_synced=0
	if [ "${DD_TRAFFIC_NTP_SYNCED:-0}" = "1" ] || [ -f /var/run/ntpd.synced ]; then _ntp_synced=1; fi
	if [ -n "${DD_TRAFFIC_DATE:-}" ]; then
		today="$DD_TRAFFIC_DATE"
		_ntp_ok=1
	else
		today=$(date +%Y-%m-%d 2>/dev/null || echo 1970-01-01)
		[ "$now_ep" -ge 1735689600 ] 2>/dev/null && _ntp_ok=1
	fi
	month=$(printf '%s' "$today" | cut -c1-7)
	local ram_st="${ram_dir}/stats_${safe_k}"
	local pst_st="${pst_dir}/stats_${safe_k}"
	local cur_f="${ram_dir}/last_${safe_k}"
	local fl_f="${ram_dir}/flush_${safe_k}"
	local _lk_f="${ram_dir}/lock_${safe_k}"
	(
		if command -v flock >/dev/null 2>&1; then
			_fw=0
			while ! flock -x -n 9 2>/dev/null; do
				_fw=$((_fw + 1))
				[ "$_fw" -ge 10 ] && exit 0
				usleep 200000 2>/dev/null || sleep 1
			done
		fi
		rx=$(tr -cd '0-9' < "${sys_root}/class/net/${netdev}/statistics/rx_bytes" 2>/dev/null || echo 0)
		tx=$(tr -cd '0-9' < "${sys_root}/class/net/${netdev}/statistics/tx_bytes" 2>/dev/null || echo 0)
		[ -n "$rx" ] || rx=0
		[ -n "$tx" ] || tx=0
		if [ ! -f "$ram_st" ] && [ -f "$pst_st" ]; then
			cp -f "$pst_st" "$ram_st" 2>/dev/null || true
		fi
		if [ -r "$ram_st" ]; then
			IFS='|' read -r d_date d_rx d_tx m_date m_rx m_tx < "$ram_st" 2>/dev/null || true
		fi
		case "$d_rx" in ''|*[!0-9]*) d_rx=0 ;; esac
		case "$d_tx" in ''|*[!0-9]*) d_tx=0 ;; esac
		case "$m_rx" in ''|*[!0-9]*) m_rx=0 ;; esac
		case "$m_tx" in ''|*[!0-9]*) m_tx=0 ;; esac
		if [ "$_ntp_ok" = "1" ]; then
			if [ -z "$d_date" ] || [ "$today" \> "$d_date" ] || { [ "$_ntp_synced" = "1" ] && [ "$d_date" \> "$today" ]; }; then
				[ "$d_date" != "$today" ] && { d_date="$today"; d_rx=0; d_tx=0; rolled=1; }
			fi
			if [ -z "$m_date" ] || [ "$month" \> "$m_date" ] || { [ "$_ntp_synced" = "1" ] && [ "$m_date" \> "$month" ]; }; then
				[ "$m_date" != "$month" ] && { m_date="$month"; m_rx=0; m_tx=0; rolled=1; }
			fi
		else
			[ -n "$d_date" ] || d_date="$today"
			[ -n "$m_date" ] || m_date="$month"
		fi
		if [ -r "$cur_f" ]; then
			IFS='|' read -r prev_rx prev_tx < "$cur_f" 2>/dev/null || true
			case "$prev_rx" in ''|*[!0-9]*) prev_rx="" ;; esac
			case "$prev_tx" in ''|*[!0-9]*) prev_tx="" ;; esac
		fi
		if [ -n "$prev_rx" ] && [ -n "$prev_tx" ]; then
			IFS='|' read -r d_rx d_tx m_rx m_tx <<EOF_TRK
$(awk -v rx="$rx" -v tx="$tx" -v prx="$prev_rx" -v ptx="$prev_tx" -v dr="$d_rx" -v dt="$d_tx" -v mr="$m_rx" -v mt="$m_tx" 'BEGIN{
	drx = (rx >= prx ? rx - prx : rx);
	dtx = (tx >= ptx ? tx - ptx : tx);
	printf "%.0f|%.0f|%.0f|%.0f\n", dr + drx, dt + dtx, mr + drx, mt + dtx;
}')
EOF_TRK
		fi
		printf '%s|%s\n' "$rx" "$tx" > "${cur_f}.tmp.$$" 2>/dev/null && mv -f "${cur_f}.tmp.$$" "$cur_f" 2>/dev/null || rm -f "${cur_f}.tmp.$$" 2>/dev/null
		printf '%s|%s|%s|%s|%s|%s\n' "$d_date" "$d_rx" "$d_tx" "$m_date" "$m_rx" "$m_tx" > "${ram_st}.tmp.$$" 2>/dev/null && mv -f "${ram_st}.tmp.$$" "$ram_st" 2>/dev/null || rm -f "${ram_st}.tmp.$$" 2>/dev/null
		[ -r "$fl_f" ] && last_fl=$(tr -cd '0-9' < "$fl_f" 2>/dev/null || echo 0)
		case "$last_fl" in ''|*[!0-9]*) last_fl=0 ;; esac
		if [ "$_ntp_ok" = "1" ] && { [ "$force_flush" = "1" ] || [ "$rolled" = "1" ] || [ "$last_fl" -eq 0 ] || [ $((now_ep - last_fl)) -ge 900 ]; }; then
			if mkdir -p "$pst_dir" 2>/dev/null; then
				printf '%s|%s|%s|%s|%s|%s\n' "$d_date" "$d_rx" "$d_tx" "$m_date" "$m_rx" "$m_tx" > "${pst_st}.tmp.$$" 2>/dev/null && \
					mv -f "${pst_st}.tmp.$$" "$pst_st" 2>/dev/null || rm -f "${pst_st}.tmp.$$" 2>/dev/null
				printf '%s\n' "$now_ep" > "$fl_f" 2>/dev/null || true
			fi
		fi
	) 9>"$_lk_f"
	return 0
}

dd_traffic_read_kv() {
	local key="$1"
	local ram_dir="${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}"
	local pst_dir="${DD_TRAFFIC_PERSIST_DIR:-/etc/config/doanduy_traffic}"
	local safe_k="" today="" month="" d_date="" d_rx=0 d_tx=0 m_date="" m_rx=0 m_tx=0 src=""
	safe_k=$(printf '%s' "${key:-default}" | tr -cd 'A-Za-z0-9_-')
	today="${DD_TRAFFIC_DATE:-$(date +%Y-%m-%d 2>/dev/null || echo 1970-01-01)}"
	month=$(printf '%s' "$today" | cut -c1-7)
	[ -r "${ram_dir}/stats_${safe_k}" ] && src="${ram_dir}/stats_${safe_k}"
	[ -z "$src" ] && [ -r "${pst_dir}/stats_${safe_k}" ] && src="${pst_dir}/stats_${safe_k}"
	if [ -n "$src" ]; then
		IFS='|' read -r d_date d_rx d_tx m_date m_rx m_tx < "$src" 2>/dev/null || true
	fi
	case "$d_rx" in ''|*[!0-9]*) d_rx=0 ;; esac
	case "$d_tx" in ''|*[!0-9]*) d_tx=0 ;; esac
	case "$m_rx" in ''|*[!0-9]*) m_rx=0 ;; esac
	case "$m_tx" in ''|*[!0-9]*) m_tx=0 ;; esac
	if [ -z "$d_date" ] || [ "$today" \> "$d_date" ]; then d_date="$today"; d_rx=0; d_tx=0; fi
	if [ -z "$m_date" ] || [ "$month" \> "$m_date" ]; then m_date="$month"; m_rx=0; m_tx=0; fi
	awk -v dd="$d_date" -v dr="$d_rx" -v dt="$d_tx" -v md="$m_date" -v mr="$m_rx" -v mt="$m_tx" 'BEGIN{
		printf "DAY_DATE=%s\nDAY_RX=%.0f\nDAY_TX=%.0f\nDAY_MB=%.1f\nMON_DATE=%s\nMON_RX=%.0f\nMON_TX=%.0f\nMON_MB=%.1f\n",
			dd, dr, dt, (dr+dt)/1048576.0, md, mr, mt, (mr+mt)/1048576.0
	}'
}

dd_traffic_reset() {
	local key="$1" scope="${2:-all}"
	local ram_dir="${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}"
	local pst_dir="${DD_TRAFFIC_PERSIST_DIR:-/etc/config/doanduy_traffic}"
	local safe_k="" today="" month="" d_date="" d_rx=0 d_tx=0 m_date="" m_rx=0 m_tx=0
	safe_k=$(printf '%s' "${key:-default}" | tr -cd 'A-Za-z0-9_-')
	today="${DD_TRAFFIC_DATE:-$(date +%Y-%m-%d 2>/dev/null || echo 1970-01-01)}"
	month=$(printf '%s' "$today" | cut -c1-7)
	mkdir -p "$ram_dir" "$pst_dir" 2>/dev/null || true
	local _lk_f="${ram_dir}/lock_${safe_k}" _src=""
	(
		if command -v flock >/dev/null 2>&1; then
			_fw=0; while ! flock -x -n 9 2>/dev/null; do _fw=$((_fw + 1)); [ "$_fw" -ge 10 ] && exit 1; usleep 200000 2>/dev/null || sleep 1; done
		fi
		[ -r "${ram_dir}/stats_${safe_k}" ] && _src="${ram_dir}/stats_${safe_k}"
		[ -z "$_src" ] && [ -r "${pst_dir}/stats_${safe_k}" ] && _src="${pst_dir}/stats_${safe_k}"
		if [ "$scope" = "day" ] && [ -n "$_src" ]; then
			IFS='|' read -r d_date d_rx d_tx m_date m_rx m_tx < "$_src" 2>/dev/null || true
			case "$m_rx" in ''|*[!0-9]*) m_rx=0 ;; esac
			case "$m_tx" in ''|*[!0-9]*) m_tx=0 ;; esac
			d_date="$today"; d_rx=0; d_tx=0
			if [ -z "$m_date" ] || [ "$month" \> "$m_date" ]; then m_date="$month"; m_rx=0; m_tx=0; fi
		else
			d_date="$today"; d_rx=0; d_tx=0; m_date="$month"; m_rx=0; m_tx=0
		fi
		printf '%s|%s|%s|%s|%s|%s\n' "$d_date" "$d_rx" "$d_tx" "$m_date" "$m_rx" "$m_tx" > "${ram_dir}/stats_${safe_k}.tmp.$$" 2>/dev/null && mv -f "${ram_dir}/stats_${safe_k}.tmp.$$" "${ram_dir}/stats_${safe_k}" 2>/dev/null || rm -f "${ram_dir}/stats_${safe_k}.tmp.$$" 2>/dev/null
		printf '%s|%s|%s|%s|%s|%s\n' "$d_date" "$d_rx" "$d_tx" "$m_date" "$m_rx" "$m_tx" > "${pst_dir}/stats_${safe_k}.tmp.$$" 2>/dev/null && mv -f "${pst_dir}/stats_${safe_k}.tmp.$$" "${pst_dir}/stats_${safe_k}" 2>/dev/null || rm -f "${pst_dir}/stats_${safe_k}.tmp.$$" 2>/dev/null
		rm -f "${ram_dir}/last_${safe_k}" 2>/dev/null || true
	) 9>"$_lk_f"
}

# --- r230: Safe Non-Executing KV Loader/Saver for Dual-SIM Failover & Data Quota ---
dd_smart_sim_load_conf() {
	local iface="${1:-}" cfg_dir="${DD_SMART_SIM_CFG_DIR:-/etc/config}" f="" _ln="" _k="" _v=""
	AUTO_SIM_FAILOVER=0; PRIMARY_SIM=1; FAILOVER_MIN=3; FAILBACK_MIN=30
	SWITCH_ON_QUOTA=0; DAILY_LIMIT_MB=0; MONTHLY_LIMIT_MB=0; ALERT_PCT=80; TG_ALERT=1
	local safe_if=""
	safe_if=$(printf '%s' "$iface" | tr -cd 'A-Za-z0-9_-')
	if [ -n "$safe_if" ] && [ -r "${cfg_dir}/doanduy_smart_sim_${safe_if}.conf" ]; then
		f="${cfg_dir}/doanduy_smart_sim_${safe_if}.conf"
	elif [ -r "${cfg_dir}/doanduy_smart_sim.conf" ]; then
		f="${cfg_dir}/doanduy_smart_sim.conf"
	fi
	[ -n "$f" ] || return 0
	while IFS= read -r _ln; do
		case "$_ln" in *=*) ;; *) continue ;; esac
		_k="${_ln%%=*}"; _v=$(printf '%s' "${_ln#*=}" | tr -cd '0-9')
		[ -n "$_v" ] || continue
		case "$_k" in
			AUTO_SIM_FAILOVER) [ "$_v" = "1" ] && AUTO_SIM_FAILOVER=1 || AUTO_SIM_FAILOVER=0 ;;
			PRIMARY_SIM)       [ "$_v" = "2" ] && PRIMARY_SIM=2 || PRIMARY_SIM=1 ;;
			FAILOVER_MIN)      [ "$_v" -ge 1 ] && [ "$_v" -le 60 ] && FAILOVER_MIN="$_v" ;;
			FAILBACK_MIN)      [ "$_v" -ge 0 ] && [ "$_v" -le 1440 ] && FAILBACK_MIN="$_v" ;;
			SWITCH_ON_QUOTA)   [ "$_v" = "1" ] && SWITCH_ON_QUOTA=1 || SWITCH_ON_QUOTA=0 ;;
			DAILY_LIMIT_MB)    [ "$_v" -ge 0 ] && [ "$_v" -le 10485760 ] && DAILY_LIMIT_MB="$_v" ;;
			MONTHLY_LIMIT_MB)  [ "$_v" -ge 0 ] && [ "$_v" -le 104857600 ] && MONTHLY_LIMIT_MB="$_v" ;;
			ALERT_PCT)         [ "$_v" -ge 50 ] && [ "$_v" -le 100 ] && ALERT_PCT="$_v" ;;
			TG_ALERT)          [ "$_v" = "0" ] && TG_ALERT=0 || TG_ALERT=1 ;;
		esac
	done < "$f"
}

dd_smart_sim_save_conf() {
	local iface="$1" cfg_dir="${DD_SMART_SIM_CFG_DIR:-/etc/config}" safe_if="" dst="" tmp=""
	safe_if=$(printf '%s' "$iface" | tr -cd 'A-Za-z0-9_-')
	dst="${cfg_dir}/doanduy_smart_sim${safe_if:+_${safe_if}}.conf"
	mkdir -p "$cfg_dir" 2>/dev/null || return 1
	tmp="${dst}.tmp.$$"
	cat <<EOF_SS > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
AUTO_SIM_FAILOVER=${AUTO_SIM_FAILOVER:-0}
PRIMARY_SIM=${PRIMARY_SIM:-1}
FAILOVER_MIN=${FAILOVER_MIN:-3}
FAILBACK_MIN=${FAILBACK_MIN:-30}
SWITCH_ON_QUOTA=${SWITCH_ON_QUOTA:-0}
DAILY_LIMIT_MB=${DAILY_LIMIT_MB:-0}
MONTHLY_LIMIT_MB=${MONTHLY_LIMIT_MB:-0}
ALERT_PCT=${ALERT_PCT:-80}
TG_ALERT=${TG_ALERT:-1}
EOF_SS
	mv -f "$tmp" "$dst" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	return 0
}

# --- r230: Safe Single-Device Soft USB/PCIe Driver Unbind -> Rebind ---
# Unbinds and rebinds ONLY the target modem's own USB device or PCIe slot driver
# (NEVER touches USB hubs bDeviceClass=09, sibling modems, or parent PCI bridges).
dd_soft_bus_rebind() {
	local target="${1:-}" sys_root="${DD_SYSFS_ROOT:-${WWAN_SYSFS:-/sys}}" slp="${DD_REBIND_SLEEP_SEC:-1}"
	local rp="" dev_id="" bcls="" drv_dir=""
	[ -n "$target" ] || { printf 'error:empty_target\n'; return 1; }
	case "$target" in *..*|*' '*) printf 'error:invalid_path\n'; return 1 ;; esac
	rp=$(readlink -f "$target" 2>/dev/null || printf '%s' "$target")
	[ -d "$rp" ] || { printf 'error:not_found\n'; return 1; }
	# Walk up to either a non-hub USB device or a PCIe slot
	local cur="$rp" i=0 par=""
	while [ -n "$cur" ] && [ "$cur" != "/" ] && [ "$i" -lt 8 ]; do
		if [ -r "$cur/idVendor" ] && [ -r "$cur/idProduct" ]; then
			bcls=$(tr -d ' \r\n' < "$cur/bDeviceClass" 2>/dev/null || true)
			[ "$bcls" = "09" ] && { printf 'error:refuse_usb_hub\n'; return 1; }
			dev_id="${cur##*/}"
			case "$dev_id" in
				[0-9]*-[0-9]*)
					if [ -w "${sys_root}/bus/usb/drivers/usb/unbind" ] && [ -w "${sys_root}/bus/usb/drivers/usb/bind" ]; then
						printf '%s' "$dev_id" > "${sys_root}/bus/usb/drivers/usb/unbind" 2>/dev/null || { printf 'error:usb_unbind_failed\n'; return 1; }
						[ "$slp" -gt 0 ] 2>/dev/null && sleep "$slp"
						printf '%s' "$dev_id" > "${sys_root}/bus/usb/drivers/usb/bind" 2>/dev/null || { printf 'error:usb_bind_failed\n'; return 1; }
						printf 'ok:usb:%s\n' "$dev_id"
						return 0
					fi
					printf 'error:usb_driver_unwritable\n'; return 1
					;;
			esac
		fi
		if [ -r "$cur/vendor" ] && [ -r "$cur/device" ]; then
			dev_id="${cur##*/}"
			case "$dev_id" in
				[0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f].[0-9a-f])
					if [ -L "$cur/driver" ] || [ -d "$cur/driver" ]; then
						drv_dir=$(readlink -f "$cur/driver" 2>/dev/null || true)
						if [ -n "$drv_dir" ] && [ -w "$drv_dir/unbind" ] && [ -w "$drv_dir/bind" ]; then
							printf '%s' "$dev_id" > "$drv_dir/unbind" 2>/dev/null || { printf 'error:pci_unbind_failed\n'; return 1; }
							[ "$slp" -gt 0 ] 2>/dev/null && sleep "$slp"
							printf '%s' "$dev_id" > "$drv_dir/bind" 2>/dev/null || { printf 'error:pci_bind_failed\n'; return 1; }
							printf 'ok:pci:%s\n' "$dev_id"
							return 0
						fi
					fi
					printf 'error:pci_driver_unwritable\n'; return 1
					;;
			esac
		fi
		par="${cur%/*}"; [ "$par" != "$cur" ] || break; cur="$par"; i=$((i + 1))
	done
	printf 'error:unsupported_bus\n'
	return 1
}

dd_external_modem_manager_active() {
	# Return 0 when ModemManager owns the modem and no enabled duydoan5g profile is active.
	if command -v pidof >/dev/null 2>&1 && pidof ModemManager >/dev/null 2>&1; then
		if ! uci -q show network 2>/dev/null | grep -q "\.proto='duydoan5g'"; then
			return 0
		fi
		local _if=""
		for _if in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([^.=]*\)\.proto='duydoan5g'$/\1/p"); do
			[ "$(uci -q get "network.${_if}.disabled" 2>/dev/null || echo 0)" != "1" ] && return 1
		done
		return 0
	fi
	return 1
}

