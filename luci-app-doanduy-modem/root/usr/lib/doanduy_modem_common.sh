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
	for rel in "" "/.." "/../.." "/../../.."; do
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
		2c7c:0801) printf '02 03 04\n'; return 0 ;;
		2c7c:*) printf '02 03\n'; return 0 ;;
		1199:*) printf '02 03\n'; return 0 ;;
		8087:095a|8087:0716|8087:0ac9|8087:*|2cb7:0007|2cb7:0009) printf '06 04 08 02 00\n'; return 0 ;;
		2cb7:*|1508:*) printf '02 03\n'; return 0 ;;
		413c:*|0489:*) printf '02 03 04\n'; return 0 ;;
		05c6:90d5) printf '02 03 05\n'; return 0 ;;
		05c6:*) printf '02 03 04\n'; return 0 ;;
		1e0e:9001) printf '02 03\n'; return 0 ;;
		1e0e:9011) printf '04 05\n'; return 0 ;;
		1bc7:*) printf '02 03\n'; return 0 ;;
		305a:1421|305a:1404|2dee:4d23|3763:3c93) printf '01\n'; return 0 ;;
		2dee:4d38) printf '03\n'; return 0 ;;
		1782:4e00) printf '00 03\n'; return 0 ;;
		1782:4038|1782:4039|1782:4040|1782:4056|1782:4057|1782:4058) printf '02\n'; return 0 ;;
	esac
	return 1
}

dd_port_ifnum() {
	local p_dev="$1" ifn=""
	p_dev=$(dd_to_sysfs "$p_dev" 2>/dev/null || printf '%s' "$p_dev")
	[ -n "$p_dev" ] || return 1
	ifn=$(cat "${p_dev}/bInterfaceNumber" 2>/dev/null || cat "${p_dev}/../bInterfaceNumber" 2>/dev/null || true)
	ifn=$(printf '%s' "$ifn" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
	[ -n "$ifn" ] || return 1
	printf '%s\n' "$ifn"
}

dd_port_allowed_for_usb() {
	local p_dev="$1" vid="${2:-}" pid="${3:-}" p_par="" allowed="" ifn=""
	p_dev=$(dd_to_sysfs "$p_dev" 2>/dev/null || printf '%s' "$p_dev")
	[ -n "$p_dev" ] || return 0
	if [ -z "$vid" ] || [ -z "$pid" ]; then
		p_par=$(dd_physical_parent "$p_dev" 2>/dev/null || true)
		if [ -n "$p_par" ] && [ -r "${p_par}/idVendor" ] && [ -r "${p_par}/idProduct" ]; then
			vid=$(tr 'A-F' 'a-f' < "${p_par}/idVendor" 2>/dev/null)
			pid=$(tr 'A-F' 'a-f' < "${p_par}/idProduct" 2>/dev/null)
		fi
	fi
	[ -n "$vid" ] && [ -n "$pid" ] || return 0
	allowed=$(dd_allowed_usb_at_ifnums "$vid" "$pid" 2>/dev/null) || return 0
	ifn=$(dd_port_ifnum "$p_dev" 2>/dev/null || true)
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

