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
