#!/bin/sh
# DOANDUY eMMC/Cache-Backed 24/7 Segmented NVR Recorder Daemon v8.5 (45MB cap -> Telegram + NAS)
export PATH="${CCTV_PATH_PREFIX:+${CCTV_PATH_PREFIX}:}/usr/sbin:/usr/bin:/sbin:/bin"
for _txl in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh "$(dirname "$0")/../lib/doanduy_uci_tx.sh" "$(dirname "$0")/../../lib/doanduy_uci_tx.sh"; do
	[ -n "$_txl" ] && [ -r "$_txl" ] && { . "$_txl"; break; }
done
RUN_DIR="${CCTV_RUN_DIR:-/var/run}"
LOCK_DIR="${CCTV_LOCK_DIR:-/var/lock}"
RETRY_DIR="${CCTV_RETRY_DIR:-${LOCK_DIR}/nvr_retries}"
PID_FILE="${CCTV_PID_FILE:-${RUN_DIR}/cloud_cam_recorder.pid}"
VAULT_MULTI_FILE="${VAULT_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}"
DOANDUY_VAULT_BIN="${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}"
SELF_BIN="${CCTV_SELF_BIN:-/usr/bin/cloud_cam_recorder_daemon.sh}"
FFMPEG_BIN="${CCTV_FFMPEG_BIN:-/usr/bin/ffmpeg}"
DHCP_LEASES="${CCTV_DHCP_LEASES:-/tmp/dhcp.leases}"
ARP_FILE="${CCTV_ARP_FILE:-/proc/net/arp}"
if [ -n "${CCTV_MAX_CONCURRENT:-}" ]; then
	MAX_CONCURRENT_UPLOADS="$CCTV_MAX_CONCURRENT"
elif [ "$(awk '/^MemTotal:/ {print $2+0; exit}' /proc/meminfo 2>/dev/null || echo 2097152)" -lt 1258291 ]; then
	MAX_CONCURRENT_UPLOADS=1
else
	MAX_CONCURRENT_UPLOADS=2
fi

read_vault_rev() {
	local rv="1"
	if [ -f "$VAULT_MULTI_FILE" ]; then
		rv=$(jsonfilter -i "$VAULT_MULTI_FILE" -e '$.revision' 2>/dev/null | tr -cd '0-9')
	fi
	printf '%s' "${rv:-1}"
}

# R8-05: Read ONLY committed /etc/config/camera via doanduy_uci_read_committed (NEVER import /tmp/.uci/camera staged edits!).
_cam_uci_parse_file() {
	local f="$1" mode="$2" arg1="${3:-}"
	[ -r "$f" ] || return 1
	awk -v mode="$mode" -v arg1="$arg1" '
		function reset_tok_state() {
			delete toks
			ntok = 0; in_sq = 0; in_dq = 0; esc = 0; buf = ""; has_tok = 0
		}
		function process_stmt(    kw, t, n) {
			if (ntok < 1) return
			kw = toks[1]
			if (kw == "config" && ntok >= 2) {
				t = toks[2]
				n = (ntok >= 3) ? toks[3] : ""
				cur = n; cur_t = t; cur_idx++
				if (mode == "list_cams" && cur_t == "camera" && cur != "") {
					cam_list[++n_cams] = cur
				} else if (mode == "dump") {
					printf "S\t%d\t%s\t%s\n", cur_idx, cur_t, cur
				}
				return
			}
			if (mode == "dump" && (kw == "option" || kw == "list") && ntok >= 3) {
				v_s = toks[3]
				gsub(/[\t\r\n]/, " ", v_s)
				printf "O\t%d\t%s\t%s\t%s\t%s\n", cur_idx, cur_t, cur, toks[2], v_s
				return
			}
			if (kw == "option" && ntok >= 3) {
				if (mode != "get" || cur != want_sec) return
				if (toks[2] == want_opt) {
					val = toks[3]
					found = 1
				}
			}
		}
		BEGIN {
			cur = ""; cur_t = ""; cur_idx = 0; found = 0; val = ""
			reset_tok_state()
			if (mode == "get") {
				dot = index(arg1, ".")
				if (dot <= 1) exit 1
				want_sec = substr(arg1, 1, dot - 1)
				want_opt = substr(arg1, dot + 1)
			}
		}
		{
			s = $0
			sub(/\r$/, "", s)
			n = length(s)
			for (i = 1; i <= n; i++) {
				ch = substr(s, i, 1)
				if (esc) {
					buf = buf ch
					has_tok = 1
					esc = 0
					continue
				}
				if (in_sq) {
					if (ch == "\x27") in_sq = 0
					else { buf = buf ch; has_tok = 1 }
				} else if (in_dq) {
					if (ch == "\\") esc = 1
					else if (ch == "\"") in_dq = 0
					else { buf = buf ch; has_tok = 1 }
				} else {
					if (ch == "#" && !has_tok) break
					if (ch == " " || ch == "\t") {
						if (has_tok) { ntok++; toks[ntok] = buf; buf = ""; has_tok = 0 }
					} else if (ch == "\x27") {
						in_sq = 1; has_tok = 1
					} else if (ch == "\"") {
						in_dq = 1; has_tok = 1
					} else if (ch == "\\") {
						esc = 1; has_tok = 1
					} else {
						buf = buf ch; has_tok = 1
					}
				}
			}
			if (esc) {
				esc = 0
				next
			}
			if (in_sq || in_dq) {
				buf = buf "\n"
				has_tok = 1
				next
			}
			if (has_tok) { ntok++; toks[ntok] = buf; buf = ""; has_tok = 0 }
			process_stmt()
			reset_tok_state()
		}
		END {
			if (in_sq || in_dq || esc) exit 1
			if (has_tok) { ntok++; toks[ntok] = buf; buf = ""; has_tok = 0 }
			if (ntok > 0) process_stmt()
			if (mode == "get") {
				if (!found) exit 2
				printf "%s", val
			} else if (mode == "list_cams") {
				for (ci = 1; ci <= n_cams; ci++) print cam_list[ci]
			}
		}
	' "$f" 2>/dev/null
}

_cam_uci_mock_fallback_allowed() {
	local cfg_dir="${DOANDUY_UCI_CFG_DIR:-${CCTV_UCI_CONFDIR:-/etc/config}}"
	[ ! -e "${cfg_dir}/camera" ] && [ ! -L "${cfg_dir}/camera" ] || return 1
	command -v uci >/dev/null 2>&1 || return 1
	local _ub=""
	_ub=$(command -v uci 2>/dev/null || true)
	[ -n "$_ub" ] && [ "$_ub" != "/sbin/uci" ] && return 0
	return 1
}

cam_uci_snapshot_open() {
	local cfg_dir="${DOANDUY_UCI_CFG_DIR:-${CCTV_UCI_CONFDIR:-/etc/config}}" tmpf="" rc=1
	CAM_UCI_SNAP_FILE=""
	tmpf=$(mktemp /tmp/dd_nvr_cam_uci.XXXXXX 2>/dev/null || true)
	[ -n "$tmpf" ] || return 1
	if type doanduy_uci_read_committed >/dev/null 2>&1; then
		rc=0
		DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}" DOANDUY_UCI_CFG_DIR="$cfg_dir" doanduy_uci_read_committed camera "$tmpf" || rc=$?
	else
		if [ ! -e "${cfg_dir}/camera" ] && [ ! -L "${cfg_dir}/camera" ]; then
			rc=2
		elif [ -r "${cfg_dir}/camera" ] && [ ! -L "${cfg_dir}/camera" ] && cat "${cfg_dir}/camera" > "$tmpf" 2>/dev/null; then
			rc=0
		else
			rc=1
		fi
	fi
	if [ "$rc" -eq 0 ]; then
		CAM_UCI_SNAP_FILE="$tmpf"
		return 0
	fi
	rm -f "$tmpf" 2>/dev/null || true
	return "$rc"
}

cam_uci_snapshot_get() {
	local snap_f="$1" sec="$2" opt="$3"
	if [ -n "$snap_f" ]; then
		_cam_uci_parse_file "$snap_f" get "${sec}.${opt}"
		return $?
	fi
	if _cam_uci_mock_fallback_allowed; then
		uci -q get "camera.${sec}.${opt}" 2>/dev/null
		return $?
	fi
	return 1
}

cam_uci_get() {
	local sec="$1" opt="$2" snap_f="" rc=0 out=""
	cam_uci_snapshot_open || rc=$?
	if [ "$rc" -eq 0 ]; then
		snap_f="$CAM_UCI_SNAP_FILE"
		_pr_rc=0
		out=$(_cam_uci_parse_file "$snap_f" get "${sec}.${opt}") || _pr_rc=$?
		rm -f "$snap_f" 2>/dev/null || true
		[ "$_pr_rc" -eq 0 ] && printf '%s' "$out"
		return "$_pr_rc"
	elif [ "$rc" -eq 2 ] && _cam_uci_mock_fallback_allowed; then
		uci -q get "camera.${sec}.${opt}" 2>/dev/null
		return $?
	fi
	return 1
}

cam_uci_list_cams() {
	local snap_f="" rc=0 out=""
	cam_uci_snapshot_open || rc=$?
	if [ "$rc" -eq 0 ]; then
		snap_f="$CAM_UCI_SNAP_FILE"
		out=$(_cam_uci_parse_file "$snap_f" list_cams) || { rm -f "$snap_f" 2>/dev/null || true; return 1; }
		rm -f "$snap_f" 2>/dev/null || true
		[ -n "$out" ] && printf '%s\n' "$out"
		return 0
	elif [ "$rc" -eq 2 ] && _cam_uci_mock_fallback_allowed; then
		uci show camera 2>/dev/null | grep "=camera$" | cut -d'.' -f2 | cut -d'=' -f1
		return 0
	fi
	return 1
}

# Route ALL recorder camera writebacks through ONE durable, 2-phase journaled Vault transaction!
commit_recorder_cam_update() {
	local cam_id="$1" orig_rev="$2" orig_ip="$3" orig_rtsp="$4" new_ip="$5" new_rtsp="$6" clear_auto="${7:-0}" orig_auto="${8:-}" orig_mac="${9:-}" orig_en="${10:-1}" orig_mc="${11:-}"
	if [ "$new_ip" = "$orig_ip" ] && [ "$new_rtsp" = "$orig_rtsp" ] && [ "${clear_auto:-0}" = "0" ]; then
		return 0
	fi
	[ -x "$DOANDUY_VAULT_BIN" ] || return 1
	local res="" ok=""
	res=$( (
		. "${DOANDUY_JSHN_SH:-/usr/share/libubox/jshn.sh}"
		json_init
		json_add_int "expected_revision" "${orig_rev:-1}"
		json_add_string "cam_id" "$cam_id"
		json_add_string "expected_ip" "$orig_ip"
		json_add_string "expected_rtsp" "$orig_rtsp"
		json_add_string "expected_mac" "$orig_mac"
		[ -n "$orig_mc" ] && json_add_string "expected_mac_cleared" "$orig_mc"
		json_add_string "expected_enabled" "$orig_en"
		if [ -n "$orig_auto" ]; then
			json_add_string "expected_auto_rtsp" "$orig_auto"
		elif [ "${clear_auto:-0}" = "1" ]; then
			json_add_string "expected_auto_rtsp" "1"
		fi
		json_add_string "new_ip" "$new_ip"
		json_add_string "new_rtsp" "$new_rtsp"
		json_add_int "clear_auto" "$clear_auto"
		json_dump
	) | VAULT_TEST_NO_DAEMON=1 "$DOANDUY_VAULT_BIN" call patchCamera 2>/dev/null || true )
	ok=$(printf '%s' "$res" | jsonfilter -e '$.success' 2>/dev/null || true)
	if [ "$ok" = "true" ] || [ "$ok" = "1" ]; then
		return 0
	fi
	logger -t cloud_cam_nvr "Skipping stale/rejected recorder writeback for ${cam_id} (rev=${orig_rev})"
	return 1
}

parse_rtsp_endpoint() {
	awk -v u="$1" '
	BEGIN {
		if (match(u, /^[Rr][Tt][Ss][Pp][Ss]?:\/\//)) {
			scheme = tolower(substr(u, 1, RLENGTH - 3))
			rest = substr(u, RLENGTH + 1)
		} else {
			exit 1
		}
		cut = length(rest) + 1
		for (i = 1; i <= length(rest); i++) {
			ch = substr(rest, i, 1)
			if (ch == "/" || ch == "?" || ch == "#") { cut = i; break }
		}
		auth = substr(rest, 1, cut - 1)
		at = 0
		for (i = 1; i <= length(auth); i++) {
			if (substr(auth, i, 1) == "@") at = i
		}
		hp = (at > 0) ? substr(auth, at + 1) : auth
		host = hp; port = ""
		if (substr(hp, 1, 1) == "[") {
			rb = index(hp, "]")
			if (rb > 0) {
				host = substr(hp, 1, rb)
				rem = substr(hp, rb + 1)
				if (substr(rem, 1, 1) == ":") port = substr(rem, 2)
			}
		} else {
			col = index(hp, ":")
			if (col > 0) {
				host = substr(hp, 1, col - 1)
				port = substr(hp, col + 1)
			}
		}
		if (port == "") port = (scheme == "rtsps") ? "322" : "554"
		if (host == "") exit 1
		printf "%s %s\n", host, port
	}'
}

replace_rtsp_host() {
	awk -v u="$1" -v nh="$2" '
	BEGIN {
		if (!match(u, /^[Rr][Tt][Ss][Pp][Ss]?:\/\//)) { printf "%s", u; exit 0 }
		prefix = substr(u, 1, RLENGTH)
		rest = substr(u, RLENGTH + 1)
		cut = length(rest) + 1
		for (i = 1; i <= length(rest); i++) {
			ch = substr(rest, i, 1)
			if (ch == "/" || ch == "?" || ch == "#") { cut = i; break }
		}
		auth = substr(rest, 1, cut - 1)
		tail = substr(rest, cut)
		at = 0
		for (i = 1; i <= length(auth); i++) {
			if (substr(auth, i, 1) == "@") at = i
		}
		uinfo = (at > 0) ? substr(auth, 1, at) : ""
		hp = (at > 0) ? substr(auth, at + 1) : auth
		portpart = ""
		if (substr(hp, 1, 1) == "[") {
			rb = index(hp, "]")
			if (rb > 0) portpart = substr(hp, rb + 1)
		} else {
			col = index(hp, ":")
			if (col > 0) portpart = substr(hp, col)
		}
		if (index(nh, ":") > 0 && substr(nh, 1, 1) != "[") nh = "[" nh "]"
		printf "%s%s%s%s%s", prefix, uinfo, nh, portpart, tail
	}'
}

probe_rtsp_tcp() {
	local host="$1" port="${2:-554}"
	[ -n "$host" ] || return 1
	case "$port" in ''|*[!0-9]*) port="554" ;; esac
	if [ -n "${CCTV_TCP_PROBE_CMD:-}" ]; then
		"$CCTV_TCP_PROBE_CMD" "$host" "$port" >/dev/null 2>&1
		return $?
	fi
	if command -v lua >/dev/null 2>&1 && lua -e 'require("nixio")' >/dev/null 2>&1; then
		lua - "$host" "$port" << 'LUA_TCP_PROBE' >/dev/null 2>&1
local nixio = require("nixio")
local host = (arg[1] or ""):gsub("^%[", ""):gsub("%]$", "")
local port = tonumber(arg[2]) or 554
local fam = host:find(":", 1, true) and "inet6" or "inet"
local s = nixio.socket(fam, "stream")
if not s then os.exit(1) end
s:setblocking(false)
local ok, errno = s:connect(host, port)
if ok then s:close(); os.exit(0) end
if errno ~= nil and errno ~= 115 and errno ~= 11 then s:close(); os.exit(1) end
local fds = {{ fd = s, events = nixio.poll_flags("out") }}
local rc = nixio.poll(fds, 1500)
if not rc or rc <= 0 or (fds[1].revents or 0) <= 0 or s:getopt("socket", "error") ~= 0 then
	s:close()
	os.exit(1)
end
s:close()
os.exit(0)
LUA_TCP_PROBE
		return $?
	fi
	if command -v python3 >/dev/null 2>&1; then
		python3 -c 'import socket,sys; h=sys.argv[1].strip("[]"); s=socket.create_connection((h,int(sys.argv[2])),1.5); s.close()' "$host" "$port" >/dev/null 2>&1
		return $?
	fi
	if command -v nc >/dev/null 2>&1; then
		if nc -z -w 2 "$host" "$port" >/dev/null 2>&1; then
			return 0
		fi
		# Check if nc failed due to unsupported -z vs real refused port
		if nc -h 2>&1 | grep -q -- '-z'; then
			return 1
		fi
		timeout -k 1 2 nc -w 2 "$host" "$port" </dev/null >/dev/null 2>&1
		return $?
	fi
	return 0
}

ensure_ffmpeg() {
	if [ ! -x "$FFMPEG_BIN" ] && [ "$FFMPEG_BIN" = "/usr/bin/ffmpeg" ]; then
		local _cand="" _ow="" _perm=""
		for _cand in /mnt/mmcblk0p27/bin/ffmpeg /mnt/*/bin/ffmpeg; do
			[ -f "$_cand" ] && [ -x "$_cand" ] && [ ! -L "$_cand" ] || continue
			_ow=$(stat -c '%u' "$_cand" 2>/dev/null || echo "")
			_perm=$(stat -c '%a' "$_cand" 2>/dev/null || echo "")
			case "${_ow}:${_perm}" in
				0:755|0:750|0:700|0:555|0:500)
					ln -sf "$_cand" /usr/bin/ffmpeg 2>/dev/null && break
					;;
			esac
		done
	fi
	[ -x "$FFMPEG_BIN" ] || command -v ffmpeg >/dev/null 2>&1
}

canon_path_resolve() {
	local raw="$1" cur="" tail="" anc="" rp=""
	[ -n "$raw" ] || return 1
	case "$raw" in
		*..*|*/) [ "$raw" = "/" ] || raw="${raw%/}" ;;
	esac
	case "$raw" in
		*..*) return 1 ;;
	esac
	if [ -e "$raw" ]; then
		rp=$(readlink -f "$raw" 2>/dev/null || true)
		[ -n "$rp" ] || return 1
		printf '%s\n' "$rp"
		return 0
	fi
	if [ -L "$raw" ]; then
		return 1
	fi
	cur="$raw"
	tail=""
	while [ -n "$cur" ] && [ "$cur" != "/" ] && [ ! -e "$cur" ]; do
		[ -L "$cur" ] && return 1
		tail="$(basename "$cur")${tail:+/${tail}}"
		cur=$(dirname "$cur")
	done
	[ -n "$cur" ] && [ -e "$cur" ] || return 1
	anc=$(readlink -f "$cur" 2>/dev/null || true)
	[ -n "$anc" ] || return 1
	[ "$anc" = "/" ] && anc=""
	printf '%s\n' "${anc}/${tail}"
	return 0
}

check_rw_mount_active() {
	local mp="$1"
	[ -n "$mp" ] || return 1
	if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" = "1" ]; then
		return 0
	fi
	awk -v mp="$mp" '
		$2 == mp && $3 != "squashfs" && $3 != "romfs" && $4 !~ /(^|,)ro(,|$)/ { ok = 1; exit }
		END { exit (ok ? 0 : 1) }
	' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null || return 1
	local mi_file="${CCTV_PROC_MOUNTINFO:-/proc/self/mountinfo}"
	if [ -n "${CCTV_PROC_MOUNTINFO:-}" ] || { [ -z "${CCTV_PROC_MOUNTS:-}" ] && [ -r "$mi_file" ]; }; then
		[ -r "$mi_file" ] || return 1
		awk -v mp="$mp" '
			{
				m = $5
				gsub(/\\040/, " ", m)
				if (m != mp) next
				if ($6 ~ /(^|,)ro(,|$)/) next
				sep = 0
				for (i = 7; i <= NF; i++) {
					if ($i == "-") { sep = i; break }
				}
				if (sep == 0) next
				fst = $(sep + 1)
				sopt = $(sep + 3)
				if (fst == "squashfs" || fst == "romfs") next
				if (sopt ~ /(^|,)ro(,|$)/) next
				ok = 1; exit
			}
			END { exit (ok ? 0 : 1) }
		' "$mi_file" 2>/dev/null || return 1
	fi
	return 0
}

# R8-10: ONE canonical resolve_cache_root() that runs readlink -f FIRST, finds the mountpoint for THAT canonical path,
# and computes rel_sub strictly relative to the canonical path!
resolve_cache_root() {
	local raw="$1" rp="" mp="" mp_real="" rel="" mdev="" pdev="" rdev=""
	RESOLVED_CACHE_DIR=""
	RESOLVED_CACHE_MP=""
	RESOLVED_CACHE_MP_REAL=""
	RESOLVED_CACHE_REL=""
	RESOLVED_CACHE_DEV=""
	RESOLVED_CACHE_PDEV=""
	RESOLVED_CACHE_RDEV=""
	rp=$(canon_path_resolve "$raw") || return 1
	case "$rp" in
		*..*|/mnt/mmcblk0p20|/mnt/mmcblk0p20/*) return 1 ;;
		/mnt/*)
			mp=$(awk -v target="$rp" '
				{
					mp = $2
					if (mp == "/" || target == mp || index(target, mp "/") == 1) {
						if (length(mp) > best_len) {
							best_len = length(mp)
							best_mp = mp
							best_fs = $3
							best_opt = $4
						}
					}
				}
				END {
					if (best_mp ~ /^\/mnt\// && best_mp != "/mnt/mmcblk0p20" && best_fs != "squashfs" && best_fs != "romfs" && best_opt !~ /(^|,)ro(,|$)/) {
						printf "%s\n", best_mp
						exit 0
					}
					exit 1
				}
			' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null) || return 1
			[ -n "$mp" ] && [ -d "$mp" ] || return 1
			check_rw_mount_active "$mp" || return 1
			mp_real=$(readlink -f "$mp" 2>/dev/null || printf '%s' "$mp")
			case "$rp" in
				"$mp"|"$mp"/*) ;;
				*) return 1 ;;
			esac
			rel="${rp#${mp}}"
			rel="${rel#/}"
			rel="${rel%/}"
			case "$rel" in *..*|/*) return 1 ;; esac
			if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
				mdev=$(stat -c '%d' "$mp" 2>/dev/null || true)
				pdev=$(stat -c '%d' /mnt 2>/dev/null || true)
				rdev=$(stat -c '%d' / 2>/dev/null || true)
				case "$mdev" in ''|*[!0-9]*) return 1 ;; esac
				[ -n "$pdev" ] && [ "$mdev" = "$pdev" ] && return 1
				[ -n "$rdev" ] && [ "$mdev" = "$rdev" ] && return 1
			fi
			RESOLVED_CACHE_DIR="$rp"
			RESOLVED_CACHE_MP="$mp"
			RESOLVED_CACHE_MP_REAL="$mp_real"
			RESOLVED_CACHE_REL="$rel"
			RESOLVED_CACHE_DEV="$mdev"
			RESOLVED_CACHE_PDEV="$pdev"
			RESOLVED_CACHE_RDEV="$rdev"
			return 0
			;;
		*)
			RESOLVED_CACHE_DIR="$rp"
			return 0
			;;
	esac
}

get_mnt_mountpoint() {
	resolve_cache_root "$1" || return 1
	[ -n "$RESOLVED_CACHE_MP" ] || return 1
	printf '%s\n' "$RESOLVED_CACHE_MP"
}

is_mounted_rw_mnt() {
	resolve_cache_root "$1" || return 1
	[ -n "$RESOLVED_CACHE_MP" ] && [ -d "$RESOLVED_CACHE_MP" ]
}

verify_mnt_pinned() {
	local mp="$1" exp_dev="$2" parent_dev="$3" cam_d="${4:-}" part_f="${5:-}" mp_dev="" p_now="" r_now="" c_dev="" f_dev=""
	if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" = "1" ]; then
		return 0
	fi
	check_rw_mount_active "$mp" || return 1
	mp_dev=$(stat -c '%d' "$mp" 2>/dev/null || true)
	p_now=$(stat -c '%d' /mnt 2>/dev/null || true)
	r_now=$(stat -c '%d' / 2>/dev/null || true)
	[ -n "$mp_dev" ] && [ "$mp_dev" = "$exp_dev" ] || return 1
	[ -n "$parent_dev" ] && [ "$mp_dev" = "$parent_dev" ] && return 1
	[ -n "$p_now" ] && [ "$mp_dev" = "$p_now" ] && return 1
	[ -n "$r_now" ] && [ "$mp_dev" = "$r_now" ] && return 1
	if [ -n "$cam_d" ] && [ -e "$cam_d" ]; then
		c_dev=$(stat -c '%d' "$cam_d" 2>/dev/null || true)
		[ "$c_dev" = "$exp_dev" ] || return 1
	fi
	if [ -n "$part_f" ] && [ -e "$part_f" ]; then
		f_dev=$(stat -c '%d' "$part_f" 2>/dev/null || true)
		[ "$f_dev" = "$exp_dev" ] || return 1
	fi
	return 0
}

ensure_cache_dir_safe() {
	local dir="$1" mp="" mp_dev="" p_dev="" r_dev="" rel=""
	[ -n "$dir" ] || return 1
	case "$dir" in
		/mnt/*)
			resolve_cache_root "$dir" || return 1
			mp="$RESOLVED_CACHE_MP"
			mp_dev="$RESOLVED_CACHE_DEV"
			p_dev="$RESOLVED_CACHE_PDEV"
			r_dev="$RESOLVED_CACHE_RDEV"
			rel="$RESOLVED_CACHE_REL"
			(
				cd "$mp" 2>/dev/null || exit 1
				if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
					_cd=$(stat -c '%d' . 2>/dev/null || true)
					_mpd=$(stat -c '%d' "$mp" 2>/dev/null || true)
					[ -n "$_cd" ] && [ "$_cd" = "$mp_dev" ] && [ "$_mpd" = "$mp_dev" ] && [ "$_cd" != "$p_dev" ] && [ "$_cd" != "$r_dev" ] || exit 1
					check_rw_mount_active "$mp" || exit 1
				fi
				[ -z "$rel" ] || mkdir -p "./${rel}" 2>/dev/null || exit 1
				exit 0
			)
			return $?
			;;
		*)
			mkdir -p "$dir" 2>/dev/null
			return $?
			;;
	esac
}

_sync_path_strict() {
	local p="$1" _rc=0
	[ -n "$p" ] && [ -e "$p" ] && [ ! -L "$p" ] || return 1
	if type doanduy_fsync_path >/dev/null 2>&1; then
		doanduy_fsync_path "$p"
		_rc=$?
		[ "$_rc" -eq 0 ]
		return $?
	fi
	if command -v ucode >/dev/null 2>&1; then
		ucode - "$p" << 'UCODE_FSYNC' 2>/dev/null
import { open, lstat } from 'fs';
let st = lstat(ARGV[0]);
if (!st || st.type == 'link') exit(1);
let fd = open(ARGV[0], 'r');
if (!fd) exit(1);
let ok = true;
try { if (!fd.sync()) ok = false; } catch(e) { ok = false; }
fd.close();
if (!ok) exit(1);
exit(0);
UCODE_FSYNC
		return $?
	fi
	sync 2>/dev/null
}

finalize_pinned_segment() {
	local use_pin="$1" mp="$2" mp_real="$3" mdev="$4" pdev="$5" rsub="$6" part_p="$7" out_p="$8"
	local rec_sec="${9:-}" rec_mac="${10:-}" rec_ip="${11:-}" rec_rh="${12:-}"
	local p_base="" o_base="" id_part="" id_final=""
	p_base=$(basename "$part_p")
	o_base=$(basename "$out_p")
	if [ "$use_pin" != "1" ]; then
		if [ -n "$rec_sec" ]; then
			local out_dir=""
			out_dir=$(dirname "$out_p")
			id_part="${out_dir}/.${o_base}.id.part.$$"
			id_final="${out_dir}/.${o_base}.id"
			[ ! -L "$id_final" ] || return 1
			rm -f "$id_part" 2>/dev/null || true
			(umask 077; set -C; printf 'REC_CAM_SEC=%s\nREC_CAM_MAC=%s\nREC_CAM_IP=%s\nREC_RTSP_HASH=%s\n' \
				"$rec_sec" "$rec_mac" "$rec_ip" "$rec_rh" > "$id_part") 2>/dev/null || { rm -f "$id_part" 2>/dev/null; return 1; }
			_sync_path_strict "$id_part" || { rm -f "$id_part" 2>/dev/null; return 1; }
			mv -f "$id_part" "$id_final" 2>/dev/null || { rm -f "$id_part" 2>/dev/null; return 1; }
			_sync_path_strict "$id_final" || { rm -f "$id_final" 2>/dev/null; return 1; }
			_sync_path_strict "$out_dir" || { rm -f "$id_final" 2>/dev/null; return 1; }
		fi
		if ! _sync_path_strict "$part_p" || ! mv -f "$part_p" "$out_p" 2>/dev/null; then
			[ -n "$id_final" ] && rm -f "$id_final" 2>/dev/null || true
			return 1
		fi
		_sync_path_strict "$out_p" || return 1
		_sync_path_strict "$(dirname "$out_p")" || return 1
		return 0
	fi
	local rdev=""
	rdev=$(stat -c '%d' / 2>/dev/null || true)
	(
		cd "$mp" 2>/dev/null || exit 1
		if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
			_d=$(stat -c '%d' . 2>/dev/null || true)
			_mpd=$(stat -c '%d' "$mp" 2>/dev/null || true)
			_pd=$(stat -c '%d' /mnt 2>/dev/null || true)
			[ -n "$_d" ] && [ "$_d" = "$mdev" ] && [ "$_mpd" = "$mdev" ] && [ "$_d" != "$pdev" ] && [ "$_d" != "$_pd" ] && [ "$_d" != "$rdev" ] || exit 1
			check_rw_mount_active "$mp" || exit 1
		fi
		cd "./${rsub}" 2>/dev/null || exit 1
		if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
			_d2=$(stat -c '%d' . 2>/dev/null || true)
			_mpd2=$(stat -c '%d' "$mp" 2>/dev/null || true)
			_fd=$(stat -c '%d' "./${p_base}" 2>/dev/null || true)
			_rp=$(pwd -P 2>/dev/null || readlink -f . 2>/dev/null || true)
			[ -n "$_d2" ] && [ "$_d2" = "$mdev" ] && [ "$_mpd2" = "$mdev" ] && [ "$_fd" = "$mdev" ] && [ "$_d2" != "$pdev" ] && [ "$_d2" != "$rdev" ] || exit 1
			case "$_rp" in
				"$mp"|"$mp"/*|"$mp_real"|"$mp_real"/*) ;;
				*) exit 1 ;;
			esac
			check_rw_mount_active "$mp" || exit 1
		fi
		if [ -n "$rec_sec" ]; then
			id_part="./.${o_base}.id.part.$$"
			id_final="./.${o_base}.id"
			[ ! -L "$id_final" ] || exit 1
			rm -f "$id_part" 2>/dev/null || true
			(umask 077; set -C; printf 'REC_CAM_SEC=%s\nREC_CAM_MAC=%s\nREC_CAM_IP=%s\nREC_RTSP_HASH=%s\n' \
				"$rec_sec" "$rec_mac" "$rec_ip" "$rec_rh" > "$id_part") 2>/dev/null || { rm -f "$id_part" 2>/dev/null; exit 1; }
			_sync_path_strict "$id_part" || { rm -f "$id_part" 2>/dev/null; exit 1; }
			mv -f "$id_part" "$id_final" 2>/dev/null || { rm -f "$id_part" 2>/dev/null; exit 1; }
			_sync_path_strict "$id_final" || { rm -f "$id_final" 2>/dev/null; exit 1; }
			_sync_path_strict "." || { rm -f "$id_final" 2>/dev/null; exit 1; }
		fi
		if ! _sync_path_strict "./${p_base}" || ! mv -f "./${p_base}" "./${o_base}" 2>/dev/null; then
			[ -n "$id_final" ] && rm -f "$id_final" 2>/dev/null || true
			exit 1
		fi
		_sync_path_strict "./${o_base}" || exit 1
		_sync_path_strict "." || exit 1
		if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
			_od=$(stat -c '%d' "./${o_base}" 2>/dev/null || true)
			_mpd3=$(stat -c '%d' "$mp" 2>/dev/null || true)
			[ -n "$_od" ] && [ "$_od" = "$mdev" ] && [ "$_mpd3" = "$mdev" ] && check_rw_mount_active "$mp" || exit 1
		fi
		exit 0
	)
}

get_cache_dir() {
	local cfg_dir="" mnt_best="" mnt_p="" avail_kb=0 best_kb=0
	cfg_dir=$(cam_uci_get settings cache_dir 2>/dev/null || echo "")
	if [ -n "$cfg_dir" ]; then
		case "$cfg_dir" in
			/mnt/*)
				if resolve_cache_root "$cfg_dir"; then
					printf '%s\n' "$RESOLVED_CACHE_DIR"
					return 0
				fi
				;;
			/tmp/*)
				if resolve_cache_root "$cfg_dir"; then
					printf '%s\n' "$RESOLVED_CACHE_DIR"
					return 0
				fi
				echo "$cfg_dir"
				return 0
				;;
		esac
	fi
	if resolve_cache_root "/mnt/mmcblk0p27/cctv_cache"; then
		printf '%s\n' "$RESOLVED_CACHE_DIR"
		return 0
	fi
	for mnt_p in $(awk '$2 ~ /^\/mnt\/[^\/]+$/ && $2 != "/mnt/mmcblk0p20" && $3 != "squashfs" && $3 != "romfs" && $4 !~ /(^|,)ro(,|$)/ {print $2}' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null); do
		[ -d "$mnt_p" ] && is_mounted_rw_mnt "$mnt_p" || continue
		avail_kb=$(df -Pk "$mnt_p" 2>/dev/null | awk 'NR==2{print $4}')
		case "$avail_kb" in ''|*[!0-9]*) avail_kb=0 ;; esac
		if [ "$avail_kb" -ge 102400 ] && [ "$avail_kb" -gt "$best_kb" ]; then
			best_kb="$avail_kb"
			mnt_best="$mnt_p"
		fi
	done
	if [ -n "$mnt_best" ]; then
		if resolve_cache_root "${mnt_best}/cctv_cache"; then
			printf '%s\n' "$RESOLVED_CACHE_DIR"
		else
			echo "${mnt_best}/cctv_cache"
		fi
	else
		echo "/tmp/cctv_cache"
	fi
}

get_cache_cap_mb() {
	local dir="$1" mem_mb=0 cap_mb=1024
	case "$dir" in
		/mnt/*)
			cap_mb=$(cam_uci_get settings cache_max_mb 2>/dev/null || echo "1024")
			case "$cap_mb" in ''|*[!0-9]*) cap_mb=1024 ;; esac
			[ "$cap_mb" -lt 64 ] && cap_mb=64
			echo "$cap_mb"
			;;
		*)
			mem_mb=$(awk '/^MemTotal:/{print int($2/1024)}' "${CCTV_MEMINFO:-/proc/meminfo}" 2>/dev/null || echo 256)
			case "$mem_mb" in ''|*[!0-9]*) mem_mb=256 ;; esac
			cap_mb=$(( mem_mb / 8 ))
			[ "$cap_mb" -lt 24 ] && cap_mb=24
			[ "$cap_mb" -gt 64 ] && cap_mb=64
			echo "$cap_mb"
			;;
	esac
}

has_enough_tmpfs_ram() {
	local dir="$1" avail_mb=0 active_cams=1 need_mb=32
	case "$dir" in
		/mnt/*) return 0 ;;
	esac
	active_cams=$(cam_uci_list_cams 2>/dev/null | wc -l | tr -dc '0-9')
	[ -z "$active_cams" ] || [ "$active_cams" -lt 1 ] && active_cams=1
	need_mb=$(( 32 + active_cams * 10 ))
	avail_mb=$(awk '/^MemAvailable:/{a=int($2/1024)} /^MemFree:/{f=int($2/1024)} END{print (a>0 ? a : f)}' "${CCTV_MEMINFO:-/proc/meminfo}" 2>/dev/null || echo 64)
	case "$avail_mb" in ''|*[!0-9]*) avail_mb=64 ;; esac
	[ "$avail_mb" -ge "$need_mb" ]
}

reserve_tmpfs_slot() {
	local cam_id="$1" dir="$2" seg_mb="${3:-12}"
	case "$dir" in
		/mnt/*) return 0 ;;
	esac
	local res_dir="${RUN_DIR}/cctv_tmpfs_res"
	local res_lock="${LOCK_DIR}/cctv_tmpfs_reserve.lock"
	mkdir -p "$res_dir" "$LOCK_DIR" 2>/dev/null || true
	(
		flock -x 7 2>/dev/null || exit 1
		local reserved_mb=0 rf="" rpid="" rmb="" avail_mb=0 cap_mb=0 used_mb=0
		for rf in "$res_dir"/*.res; do
			[ -f "$rf" ] || continue
			read -r rpid rmb < "$rf" 2>/dev/null || { rm -f "$rf" 2>/dev/null; continue; }
			case "$rpid" in ''|*[!0-9]*) rm -f "$rf" 2>/dev/null; continue ;; esac
			case "$rmb" in ''|*[!0-9]*) rmb=0 ;; esac
			if ! kill -0 "$rpid" 2>/dev/null; then
				rm -f "$rf" 2>/dev/null
				continue
			fi
			if [ "$rf" != "${res_dir}/${cam_id}.res" ]; then
				reserved_mb=$(( reserved_mb + rmb ))
			fi
		done
		avail_mb=$(awk '/^MemAvailable:/{a=int($2/1024)} /^MemFree:/{f=int($2/1024)} END{print (a>0 ? a : f)}' "${CCTV_MEMINFO:-/proc/meminfo}" 2>/dev/null || echo 64)
		case "$avail_mb" in ''|*[!0-9]*) avail_mb=64 ;; esac
		cap_mb=$(get_cache_cap_mb "$dir")
		used_mb=$(du -sm "$dir" 2>/dev/null | awk '{print $1}' || echo 0)
		case "$used_mb" in ''|*[!0-9]*) used_mb=0 ;; esac
		# Reclaim oldest unclaimed clips (evicting .quarantine/ BEFORE active cameras!) under the same accounting lock so tmpfs doesn't stall below cap_mb!
		while [ $(( used_mb + reserved_mb + seg_mb )) -gt "$cap_mb" ] || [ $(( avail_mb - reserved_mb )) -lt $(( 32 + seg_mb )) ]; do
			_ev_ok=0
			_ev_list=$(list_evictable_clips_oldest_first "$dir")
			[ -n "$_ev_list" ] || break
			while IFS= read -r _ec; do
				[ -f "$_ec" ] || continue
				if delete_clip_if_unclaimed "$_ec"; then
					logger -t cloud_cam_nvr "WARN Evicting clip under admission budget (used=${used_mb}MB+res=${reserved_mb}MB+seg=${seg_mb}MB > cap=${cap_mb}MB): $_ec"
					_ev_ok=1
					break
				fi
			done <<EOF_EV
$_ev_list
EOF_EV
			[ "$_ev_ok" -eq 1 ] || break
			used_mb=$(du -sm "$dir" 2>/dev/null | awk '{print $1}' || echo 0)
			case "$used_mb" in ''|*[!0-9]*) used_mb=0 ;; esac
			avail_mb=$(awk '/^MemAvailable:/{a=int($2/1024)} /^MemFree:/{f=int($2/1024)} END{print (a>0 ? a : f)}' "${CCTV_MEMINFO:-/proc/meminfo}" 2>/dev/null || echo 64)
			case "$avail_mb" in ''|*[!0-9]*) avail_mb=64 ;; esac
		done
		if [ $(( avail_mb - reserved_mb )) -lt $(( 32 + seg_mb )) ]; then
			exit 1
		fi
		if [ $(( used_mb + reserved_mb + seg_mb )) -gt "$cap_mb" ]; then
			exit 1
		fi
		printf '%s %s\n' "$$" "$seg_mb" > "${res_dir}/${cam_id}.res"
		exit 0
	) 7>"$res_lock"
}

release_tmpfs_slot() {
	local cam_id="$1"
	rm -f "${RUN_DIR}/cctv_tmpfs_res/${cam_id}.res" 2>/dev/null || true
}

# BusyBox-portable oldest-first clip listing (BusyBox find lacks GNU -printf; stat -c '%Y' / date -r work on BusyBox & GNU!)
list_clips_oldest_first() {
	local root="$1" mind="${2:-2}" maxd="${3:-2}" _f="" _ts=""
	find "$root" -mindepth "$mind" -maxdepth "$maxd" -type f -name "Clip_*.mkv" 2>/dev/null | while IFS= read -r _f; do
		[ -f "$_f" ] || continue
		_ts=$(stat -c '%Y' "$_f" 2>/dev/null || date -r "$_f" '+%s' 2>/dev/null || echo 0)
		case "$_ts" in ''|*[!0-9]*) _ts=0 ;; esac
		printf '%s\t%s\n' "$_ts" "$_f"
	done | sort -n -k1,1 | cut -f2-
}

# List .quarantine/<cam>/Clip_*.mkv (oldest first) BEFORE active <cam>/Clip_*.mkv so quarantined clips NEVER starve active cameras (P2-08)!
list_evictable_clips_oldest_first() {
	local root="$1"
	if [ -d "${root}/.quarantine" ]; then
		list_clips_oldest_first "${root}/.quarantine" 2 2
	fi
	list_clips_oldest_first "$root" 2 2
}

record_cache_root() {
	local root="$1" rf="${RUN_DIR}/cctv_known_roots" rp=""
	[ -n "$root" ] || return 0
	rp=$(canon_path_resolve "$root" 2>/dev/null || printf '%s' "$root")
	mkdir -p "$RUN_DIR" 2>/dev/null || true
	if [ ! -f "$rf" ] || ! grep -Fqx "$rp" "$rf" 2>/dev/null; then
		printf '%s\n' "$rp" >> "$rf" 2>/dev/null || true
	fi
}

list_known_cache_roots() {
	{
		[ -n "${CACHE_DIR:-}" ] && { canon_path_resolve "$CACHE_DIR" 2>/dev/null || printf '%s\n' "$CACHE_DIR"; }
		printf '%s\n' "/tmp/cctv_cache"
		canon_path_resolve "/mnt/mmcblk0p27/cctv_cache" 2>/dev/null || printf '%s\n' "/mnt/mmcblk0p27/cctv_cache"
		if [ -f "${RUN_DIR}/cctv_known_roots" ]; then
			while IFS= read -r _kr; do
				[ -n "$_kr" ] || continue
				canon_path_resolve "$_kr" 2>/dev/null || printf '%s\n' "$_kr"
			done < "${RUN_DIR}/cctv_known_roots"
		fi
		awk '$2 ~ /^\/mnt\/[^\/]+$/ && $2 != "/mnt/mmcblk0p20" && $3 != "squashfs" && $3 != "romfs" && $4 !~ /(^|,)ro(,|$)/ {print $2 "/cctv_cache"}' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null || true
	} | awk 'NF && !seen[$0]++'
}

sweep_orphan_parts() {
	local part_list="" root="" open_list="" active_f="" cid="" lpid="" active_p="" pf="" rp="" roots_nl=""
	roots_nl=$(list_known_cache_roots)
	while IFS= read -r root; do
		[ -n "$root" ] && [ -d "$root" ] || continue
		part_list="${part_list}$(find "$root" -type f -name "Clip_*.mkv.part" 2>/dev/null || true)
"
	done <<EOF_SR
$roots_nl
EOF_SR
	part_list=$(printf '%s' "$part_list" | awk 'NF && !seen[$0]++')
	[ -n "$part_list" ] || return 0

	# Build open-file set from /proc/*/fd and live worker active output trackers in one pass
	open_list=$(
		for pdir in /proc/[0-9]*; do
			[ -d "${pdir}/fd" ] || continue
			ls -l "${pdir}/fd" 2>/dev/null || true
		done | awk -F' -> ' 'NF>=2 {print $2}'
		for active_f in "${RUN_DIR}"/cctv_active_*.out; do
			[ -f "$active_f" ] || continue
			cid="${active_f#${RUN_DIR}/cctv_active_}"
			cid="${cid%.out}"
			read -r lpid lst < "${RUN_DIR}/cctv_loop_${cid}.pid" 2>/dev/null || { lpid=""; lst=""; }
			if [ -n "$lpid" ] && pid_matches_identity "$lpid" "$lst" "cloud_cam_recorder_daemon\.sh.*loop ${cid}( |$)"; then
				active_p=$(cat "$active_f" 2>/dev/null || true)
				if [ -n "$active_p" ]; then
					printf '%s\n' "$active_p"
					readlink -f "$active_p" 2>/dev/null || true
				fi
			else
				rm -f "$active_f" 2>/dev/null || true
			fi
		done
	)

	printf '%s\n' "$part_list" | while IFS= read -r pf; do
		[ -f "$pf" ] || continue
		rp=$(readlink -f "$pf" 2>/dev/null || printf '%s' "$pf")
		if printf '%s\n' "$open_list" | grep -Fqx "$pf" 2>/dev/null || \
		   printf '%s\n' "$open_list" | grep -Fqx "$rp" 2>/dev/null; then
			continue
		fi
		logger -t cloud_cam_nvr "Sweeping orphan partial recording: $pf"
		rm -f "$pf" 2>/dev/null || true
	done
}

clip_key_for_path() {
	local p="$1" rp="" k=""
	rp=$(readlink -f "$p" 2>/dev/null || printf '%s' "$p")
	k=$(printf '%s' "$rp" | md5sum 2>/dev/null | awk '{print $1}')
	[ -n "$k" ] || k=$(basename "$rp" | tr -cd 'A-Za-z0-9._-')
	printf '%s' "$k"
}

ensure_clip_lock_dir() {
	local d="${LOCK_DIR}/cctv_clips"
	mkdir -p "$LOCK_DIR" 2>/dev/null || return 1
	[ ! -L "$d" ] || return 1
	if [ ! -d "$d" ]; then
		(umask 077; mkdir -p -m 0700 "$d") 2>/dev/null || return 1
	fi
	[ -d "$d" ] && [ ! -L "$d" ] || return 1
	chmod 0700 "$d" 2>/dev/null || return 1
	return 0
}

sweep_legacy_and_stale_clip_locks() {
	rm -f "${LOCK_DIR}"/cctv_clip_b_*.lock 2>/dev/null || true
	local d="${LOCK_DIR}/cctv_clips" cf="" ckey="" slk=""
	[ -d "$d" ] && [ ! -L "$d" ] || return 0
	for cf in $(find "$d" -maxdepth 1 -type f -name 'claim_*.lock' -mmin +30 2>/dev/null || true); do
		[ -f "$cf" ] && [ ! -L "$cf" ] || continue
		ckey="${cf##*/claim_}"
		ckey="${ckey%.lock}"
		slk=$(clip_lock_for_key "$ckey") || continue
		(
			lock_clip_stripe_wait 7 || exit 0
			[ -f "$cf" ] && [ ! -L "$cf" ] || exit 0
			if ( flock -x -n 9 2>/dev/null ) 9<"$cf"; then
				rm -f "$cf" 2>/dev/null || true
			fi
		) 7>"$slk"
	done
}

lock_clip_stripe_wait() {
	local fd="$1" tries=40
	while ! flock -x -n "$fd" 2>/dev/null; do
		tries=$((tries - 1))
		[ "$tries" -le 0 ] && return 1
		usleep 50000 2>/dev/null || sleep 1
	done
	return 0
}

clip_lock_for_key() {
	local k="$1" b=""
	b=$(printf '%s' "$k" | cut -c1-2 | tr 'A-F' 'a-f')
	case "$b" in [0-9a-f][0-9a-f]) ;; *) b="00" ;; esac
	ensure_clip_lock_dir >/dev/null 2>&1 || return 1
	printf '%s/cctv_clips/b_%s.lock' "$LOCK_DIR" "$b"
}

clip_claim_for_key() {
	local k="$1" sk=""
	sk=$(printf '%s' "$k" | tr -cd 'A-Za-z0-9._-')
	[ -n "$sk" ] || return 1
	ensure_clip_lock_dir >/dev/null 2>&1 || return 1
	printf '%s/cctv_clips/claim_%s.lock' "$LOCK_DIR" "$sk"
}

is_clip_claimed() {
	local clip="$1" ckey="" cclaim=""
	ckey=$(clip_key_for_path "$clip")
	[ -n "$ckey" ] || return 1
	cclaim=$(clip_claim_for_key "$ckey") || return 1
	[ -f "$cclaim" ] && [ ! -L "$cclaim" ] || return 1
	( flock -x -n 9 2>/dev/null ) 9<"$cclaim" && return 1 || return 0
}

# Shared multi-format receipt retirement helper (current digest, Round 5 full-path+size, and legacy relative-path) — runs ONLY AFTER clip absence/move AND directory fsync!
_purge_receipt_dir_pinned() {
	local croot="$1" rname="$2" ids="$3"
	[ -n "$croot" ] && [ -n "$rname" ] && [ -n "$ids" ] || return 1
	if command -v python3 >/dev/null 2>&1; then
		_DD_CROOT="$croot" _DD_RNAME="$rname" _DD_IDS="$ids" python3 -c '
import os, stat, sys, errno
croot = os.environ["_DD_CROOT"]
rname = os.environ["_DD_RNAME"]
ids = [x for x in os.environ["_DD_IDS"].split(",") if x]
uid = os.geteuid()
dflags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_DIRECTORY", 0)
cfd = os.open(croot, dflags)
try:
    cst = os.fstat(cfd)
    if not stat.S_ISDIR(cst.st_mode) or cst.st_uid not in (uid, 0):
        sys.exit(1)
    try:
        rfd = os.open(rname, dflags, dir_fd=cfd)
    except OSError as e:
        if e.errno == errno.ENOENT:
            sys.exit(0)
        sys.exit(1)
    try:
        rst = os.fstat(rfd)
        if not stat.S_ISDIR(rst.st_mode) or rst.st_uid != uid:
            sys.exit(1)
        for ent in os.listdir(rfd):
            if ent.endswith(".done") and any(f"_{i}_" in ent for i in ids):
                est = os.lstat(ent, dir_fd=rfd)
                if not stat.S_ISDIR(est.st_mode):
                    os.unlink(ent, dir_fd=rfd)
        os.fsync(rfd)
    finally:
        os.close(rfd)
finally:
    os.close(cfd)
' 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1 && printf 'require("nixio")\n' | lua - >/dev/null 2>&1; then
		_DD_CROOT="$croot" _DD_RNAME="$rname" _DD_IDS="$ids" lua -e '
			local n = require("nixio")
			local fs = n.fs
			local croot = os.getenv("_DD_CROOT")
			local rname = os.getenv("_DD_RNAME")
			local ids = {}
			for tok in (os.getenv("_DD_IDS") or ""):gmatch("[^,]+") do ids[#ids + 1] = tok end
			local uid = n.getuid and n.getuid() or 0
			local cst = fs.lstat(croot)
			if not cst or cst.type ~= "dir" or (cst.uid ~= uid and cst.uid ~= 0) then os.exit(1) end
			local _cd = n.chdir or fs.chdir
			if not _cd or not _cd(croot) then os.exit(1) end
			local cfd = n.open(".", n.open_flags("rdonly"))
			if not cfd then os.exit(1) end
			local cfst = cfd:stat()
			cfd:close()
			if not cfst or cfst.dev ~= cst.dev or cfst.ino ~= cst.ino or cfst.type ~= "dir" then os.exit(1) end
			local rst = fs.lstat("./" .. rname)
			if not rst then os.exit(0) end
			if rst.type ~= "dir" or rst.uid ~= uid or not _cd("./" .. rname) then os.exit(1) end
			local rfd = n.open(".", n.open_flags("rdonly"))
			if not rfd then os.exit(1) end
			local rfst = rfd:stat()
			if not rfst or rfst.dev ~= rst.dev or rfst.ino ~= rst.ino or rfst.type ~= "dir" or rfst.uid ~= uid then
				rfd:close(); os.exit(1)
			end
			local del_ok = true
			local it = fs.dir(".")
			if it then
				for ent in it do
					if ent ~= "." and ent ~= ".." and ent:sub(-5) == ".done" then
						local hit = false
						for _, idv in ipairs(ids) do
							if ent:find("_" .. idv .. "_", 1, true) then hit = true; break end
						end
						if hit then
							local est = fs.lstat("./" .. ent)
							if est and est.type ~= "dir" then
								local uok = os.remove("./" .. ent)
								if not uok or fs.lstat("./" .. ent) then del_ok = false end
							end
						end
					end
				end
			end
			local sok, serr = rfd:sync()
			if not sok then
				local en = tonumber(serr) or 0
				if en == 22 or en == 95 or en == 45 then sok = true end
			end
			rfd:close()
			os.exit((del_ok and sok) and 0 or 1)
		' 2>/dev/null
		return $?
	fi
	return 1
}

cleanup_receipts_after_clip_gone() {
	local orig_clip="$1" pre_sz="$2" pre_sha="$3" pre_rp="$4" ckey="$5"
	[ ! -e "$orig_clip" ] || return 1
	local _cdir="" _croot="/tmp"
	_cdir=$(dirname "$orig_clip")
	case "$orig_clip" in /mnt/*) _croot=$(dirname "$_cdir") ;; esac
	if type doanduy_fsync_dir_ancestors >/dev/null 2>&1 && [ -d "$_cdir" ] && [ -d "$_croot" ]; then
		doanduy_fsync_dir_ancestors "$_cdir" "$_croot" >/dev/null 2>&1 || return 1
	else
		_sync_path_strict "$_cdir" || return 1
	fi
	if [ -x "${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" ]; then
		"${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" cleanup_clip_receipts "$orig_clip" "$pre_sz" "$pre_sha" "$pre_rp" >/dev/null 2>&1
		return $?
	fi
	local _ev_croot="/tmp" _ev_rp="${pre_rp:-$orig_clip}" _ev_rel="" _id1="" _id2="" _id3="" _ids=""
	case "$orig_clip" in
		/mnt/*) _ev_croot="$(dirname "$(dirname "$orig_clip")")" ;;
	esac
	_ev_rel="$(basename "$(dirname "$orig_clip")")/$(basename "$orig_clip")"
	_id1=$(printf '%s|%s|%s' "$_ev_rp" "${pre_sz:-0}" "${pre_sha:-0}" | md5sum 2>/dev/null | awk '{print $1}')
	_id2=$(printf '%s|%s' "$_ev_rp" "${pre_sz:-0}" | md5sum 2>/dev/null | awk '{print $1}')
	_id3=$(printf '%s|%s' "$_ev_rel" "${pre_sz:-0}" | md5sum 2>/dev/null | awk '{print $1}')
	_ids="${_id1},${_id2},${_id3}"
	_purge_receipt_dir_pinned "$_ev_croot" ".cctv_receipts" "$_ids" || return 1
	if [ "$_ev_croot" != "/tmp" ]; then
		_purge_receipt_dir_pinned "/tmp" ".cctv_receipts" "$_ids" || return 1
	fi
	rm -f "/tmp/.cctv_nas_done_${ckey}" "/tmp/.cctv_tg_done_${ckey}" "${RETRY_DIR}/nvr_retry_${ckey}" "/tmp/.nvr_retry_${ckey}" 2>/dev/null || true
	return 0
}

delete_clip_if_unclaimed() {
	local clip="$1" ckey="" clock="" cclaim=""
	[ -e "$clip" ] || return 1
	ensure_clip_lock_dir || return 1
	ckey=$(clip_key_for_path "$clip")
	[ -n "$ckey" ] || return 1
	clock=$(clip_lock_for_key "$ckey") || return 1
	cclaim=$(clip_claim_for_key "$ckey") || return 1
	(
		lock_clip_stripe_wait 9 || exit 75
		if [ -f "$cclaim" ]; then
			if [ -L "$cclaim" ] || ! ( flock -x -n 8 2>/dev/null ) 8<"$cclaim"; then
				exit 75
			fi
			rm -f "$cclaim" 2>/dev/null || true
		fi
		[ -e "$clip" ] || exit 1
		_ev_rp=$(readlink -f "$clip" 2>/dev/null || printf '%s' "$clip")
		_ev_sz=$(wc -c < "$clip" 2>/dev/null | tr -dc '0-9')
		_ev_sha=""
		[ -f "$clip" ] && _ev_sha=$(head -c 65536 "$clip" 2>/dev/null | sha256sum 2>/dev/null | awk '{print $1}')
		rm -f "$clip" "$(dirname "$clip")/.$(basename "$clip").id" 2>/dev/null || true
		[ ! -e "$clip" ] || exit 1
		cleanup_receipts_after_clip_gone "$clip" "${_ev_sz:-0}" "${_ev_sha:-0}" "$_ev_rp" "$ckey" || exit 1
		exit 0
	) 9>"$clock"
}

trigger_pending_uploads() {
	local max_spawn="${1:-$MAX_CONCURRENT_UPLOADS}" spawned=0 active_disp=0 root="" clip="" cid="" ckey="" clock="" rcnt=0 next_ts=0 now_ep=0 roots_nl="" clips_nl=""
	active_disp=$(pgrep -f "cctv_bot_daemon\.sh dispatch_video" 2>/dev/null | wc -l | tr -dc '0-9')
	[ -n "$active_disp" ] || active_disp=0
	if [ "$active_disp" -ge "$max_spawn" ]; then
		return 0
	fi
	now_ep=$(date +%s 2>/dev/null || echo 0)
	roots_nl=$(list_known_cache_roots)
	while IFS= read -r root; do
		[ -n "$root" ] && [ -d "$root" ] || continue
		clips_nl=$(find "$root" -mindepth 2 -maxdepth 2 -type f -name "Clip_*.mkv" -mmin +1 2>/dev/null | sort || true)
		[ -n "$clips_nl" ] || continue
		while IFS= read -r clip; do
			[ -n "$clip" ] && [ -f "$clip" ] || continue
			[ $(( active_disp + spawned )) -ge "$max_spawn" ] && return 0
			is_clip_claimed "$clip" && continue
			ckey=$(clip_key_for_path "$clip")
			clock=$(clip_lock_for_key "$ckey")
			rcnt=0; next_ts=0
			if [ ! -L "$RETRY_DIR" ] && [ -r "${RETRY_DIR}/nvr_retry_${ckey}" ] && [ ! -L "${RETRY_DIR}/nvr_retry_${ckey}" ]; then
				read -r rcnt next_ts < "${RETRY_DIR}/nvr_retry_${ckey}" 2>/dev/null || true
			fi
			case "$rcnt" in ''|*[!0-9]*) rcnt=0 ;; esac
			case "$next_ts" in ''|*[!0-9]*) next_ts=0 ;; esac
			# Exponential per-clip backoff (never permanently drops retries on outage recovery!)
			[ "$next_ts" -gt "$now_ep" ] 2>/dev/null && continue
			cid=$(basename "$(dirname "$clip")")
			[ -n "$cid" ] || continue
			case "$cid" in .*|settings|global) continue ;; esac
			# N06: NEVER run an unlocked UCI existence precheck here; let the claimed cctv_bot_daemon.sh
			# dispatcher make deletion/quarantine decisions exclusively from its locked committed snapshot!
			logger -t cloud_cam_nvr "🔁 Queuing async retry (${cid}, attempt $((rcnt + 1))): ${clip}"
			(
				_drc=0
				"${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" dispatch_video "$cid" "$clip" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- || _drc=$?
				# N18: Confirmed delivery (rc=0) or confirmed quarantine (rc=2) MUST NEVER recreate .nvr_retry_*!
				if [ "$_drc" -eq 0 ] || [ "$_drc" -eq 2 ]; then
					[ ! -e "$clip" ] && [ ! -L "$RETRY_DIR" ] && rm -f "${RETRY_DIR}/nvr_retry_${ckey}" 2>/dev/null || true
				elif [ "$_drc" -ne 75 ]; then
					# Write backoff ONLY while the original clip STILL exists and is unclaimed under its stripe/per-clip lock!
					ensure_clip_lock_dir >/dev/null 2>&1 || true
					_cclaim=$(clip_claim_for_key "$ckey" 2>/dev/null || true)
					(
						lock_clip_stripe_wait 9 || exit 0
						if [ -n "$_cclaim" ] && [ -f "$_cclaim" ]; then
							if [ -L "$_cclaim" ] || ! ( flock -x -n 8 2>/dev/null ) 8<"$_cclaim"; then
								exit 0
							fi
						fi
						if [ -f "$clip" ]; then
							_n_att=$((rcnt + 1))
							_exp=$_n_att; [ "$_exp" -gt 4 ] && _exp=4
							_delay=$(( 60 << _exp ))
							[ "$_delay" -gt 300 ] && _delay=300
							_now2=$(date +%s 2>/dev/null || echo 0)
							if [ ! -L "$RETRY_DIR" ] && (umask 077; mkdir -m 700 -p "$RETRY_DIR") 2>/dev/null && [ -d "$RETRY_DIR" ] && [ ! -L "$RETRY_DIR" ]; then
								_rtmp=$(umask 077 && mktemp "${RETRY_DIR}/.nvr_retry_${ckey}.tmp.XXXXXX" 2>/dev/null || true)
								if [ -n "$_rtmp" ] && [ -f "$_rtmp" ] && [ ! -L "$_rtmp" ]; then
									if printf '%d %d\n' "$_n_att" "$((_now2 + _delay))" > "$_rtmp" 2>/dev/null && chmod 600 "$_rtmp" 2>/dev/null; then
										mv -f "$_rtmp" "${RETRY_DIR}/nvr_retry_${ckey}" 2>/dev/null || rm -f "$_rtmp" 2>/dev/null || true
									else
										rm -f "$_rtmp" 2>/dev/null || true
									fi
								fi
							fi
						else
							[ ! -L "$RETRY_DIR" ] && rm -f "${RETRY_DIR}/nvr_retry_${ckey}" 2>/dev/null || true
						fi
					) 9>"$clock"
				fi
			) </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			spawned=$((spawned + 1))
		done <<EOF_CL
$clips_nl
EOF_CL
	done <<EOF_RT
$roots_nl
EOF_RT
	return 0
}

CACHE_DIR=$(get_cache_dir)

get_pid_starttime() {
	local pid="$1"
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	[ -r "/proc/${pid}/stat" ] || return 1
	awk '{sub(/^.*\) /, ""); print $20}' "/proc/${pid}/stat" 2>/dev/null
}

write_pid_record() {
	local pf="$1" pid="$2" st=""
	st=$(get_pid_starttime "$pid" 2>/dev/null || true)
	printf '%s %s\n' "$pid" "$st" > "$pf"
}

pid_matches_identity() {
	local pid="$1" exp_st="$2" pat="$3" cur_st="" cmd=""
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$pid" 2>/dev/null || return 1
	if [ -n "$exp_st" ]; then
		cur_st=$(get_pid_starttime "$pid" 2>/dev/null || true)
		[ -n "$cur_st" ] && [ "$cur_st" = "$exp_st" ] || return 1
	fi
	if [ -n "$pat" ] && [ -r "/proc/${pid}/cmdline" ]; then
		cmd=$(tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null || true)
		printf '%s' "$cmd" | grep -Eq "$pat" 2>/dev/null || return 1
	fi
	return 0
}

is_flock_held() {
	local lf="$1"
	[ -f "$lf" ] || return 1
	( flock -x -n 9 2>/dev/null ) 9>"$lf" && return 1 || return 0
}

is_master_running() {
	local p="" st=""
	if is_flock_held "${LOCK_DIR}/cctv_master.lock"; then
		return 0
	fi
	if [ -f "$PID_FILE" ]; then
		read -r p st < "$PID_FILE" 2>/dev/null || true
		if pid_matches_identity "$p" "$st" "cloud_cam_recorder_daemon\.sh.*master"; then
			return 0
		fi
	fi
	return 1
}

is_worker_running() {
	local cam_id="$1" p="" st=""
	local pidf="${RUN_DIR}/cctv_loop_${cam_id}.pid"
	if is_flock_held "${LOCK_DIR}/cctv_loop_${cam_id}.lock"; then
		return 0
	fi
	if [ -f "$pidf" ]; then
		read -r p st < "$pidf" 2>/dev/null || true
		if pid_matches_identity "$p" "$st" "cloud_cam_recorder_daemon\.sh.*loop ${cam_id}( |$)"; then
			return 0
		fi
	fi
	return 1
}

is_running() {
	local lf=""
	is_master_running && return 0
	for lf in "${LOCK_DIR}"/cctv_loop_*.lock; do
		[ -f "$lf" ] || continue
		is_flock_held "$lf" && return 0
	done
	return 1
}

stop_verified_pid_graceful() {
	local pid="$1" st="$2" pat="$3" wait_s="${4:-6}" i=0
	pid_matches_identity "$pid" "$st" "$pat" || return 0
	kill -TERM "$pid" 2>/dev/null || true
	while [ "$i" -lt "$wait_s" ]; do
		pid_matches_identity "$pid" "$st" "$pat" || return 0
		sleep 1
		i=$((i + 1))
	done
	if pid_matches_identity "$pid" "$st" "$pat"; then
		kill -KILL "$pid" 2>/dev/null || true
		sleep 1
	fi
}

stop_pids_graceful() {
	local p="" i=0 alive=0
	[ "$#" -gt 0 ] || return 0
	for p in "$@"; do
		[ -n "$p" ] && kill -TERM "$p" 2>/dev/null || true
	done
	while [ "$i" -lt 6 ]; do
		alive=0
		for p in "$@"; do
			if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
				alive=1
				break
			fi
		done
		[ "$alive" -eq 0 ] && return 0
		sleep 1
		i=$((i + 1))
	done
	for p in "$@"; do
		[ -n "$p" ] && kill -KILL "$p" 2>/dev/null || true
	done
}

lookup_live_neigh_mac_for_ip() {
	local ip="${1#[}" mac=""
	ip="${ip%]}"
	[ -n "$ip" ] || return 0
	if command -v ip >/dev/null 2>&1; then
		mac=$(ip neigh show to "$ip" 2>/dev/null | awk 'toupper($NF) ~ /^(REACHABLE|DELAY|PROBE|STALE|PERMANENT)$/ { for(i=1;i<=NF;i++) if($i=="lladdr" && i<NF) print tolower($(i+1)) }' | tail -n 1)
	fi
	if [ -z "$mac" ] && [ -f "$ARP_FILE" ]; then
		mac=$(awk -v ip="$ip" 'NR>1 && $3 != "0x0" && $1 == ip && $4 != "00:00:00:00:00:00" {print tolower($4)}' "$ARP_FILE" 2>/dev/null | tail -n 1)
	fi
	printf '%s' "$mac"
}

resolve_probe_ip() {
	local raw="${1#[}" ip=""
	raw="${raw%]}"
	[ -n "$raw" ] || return 1
	if printf '%s' "$raw" | grep -qE '^([0-9]{1,3}(\.[0-9]{1,3}){3}|[0-9A-Fa-f:]*:[0-9A-Fa-f:]*)$'; then
		printf '%s' "$raw"
		return 0
	fi
	# Lua 5.1 runs -e before populating arg[], so pass host via environment variable!
	if command -v lua >/dev/null 2>&1 && lua -e 'require("nixio")' >/dev/null 2>&1; then
		ip=$(CCTV_RESOLVE_HOST="$raw" lua -e 'local n=require("nixio"); local a=n.getaddrinfo(os.getenv("CCTV_RESOLVE_HOST")); if a and a[1] and a[1].address then io.write(a[1].address) end' 2>/dev/null || true)
	fi
	if [ -z "$ip" ] && command -v python3 >/dev/null 2>&1; then
		ip=$(python3 -c 'import socket,sys; print(socket.getaddrinfo(sys.argv[1], None)[0][4][0])' "$raw" 2>/dev/null || true)
	fi
	[ -n "$ip" ] || return 1
	printf '%s' "$ip"
	return 0
}

lookup_ip_for_mac() {
	local mac="$1" ip="" lease_ip="" lease_live_mac=""
	[ -n "$mac" ] || return 0
	# Prefer live kernel neighbor / active ARP over potentially stale DHCP leases!
	if command -v ip >/dev/null 2>&1; then
		ip=$(ip neigh show 2>/dev/null | awk -v m="$mac" 'tolower($0) ~ tolower(m) && toupper($NF) ~ /^(REACHABLE|DELAY|PROBE|STALE|PERMANENT)$/ {print $1}' | tail -n 1)
	fi
	if [ -z "$ip" ] && [ -f "$ARP_FILE" ]; then
		ip=$(awk -v m="$mac" 'NR>1 && $3 != "0x0" && tolower($4) == tolower(m) {print $1}' "$ARP_FILE" 2>/dev/null | tail -n 1)
	fi
	if [ -z "$ip" ] && [ -f "$DHCP_LEASES" ]; then
		lease_ip=$(awk -v m="$mac" 'tolower($2) == tolower(m) {print $3}' "$DHCP_LEASES" 2>/dev/null | tail -n 1)
		if [ -n "$lease_ip" ]; then
			lease_live_mac=$(lookup_live_neigh_mac_for_ip "$lease_ip")
			# Veto stale DHCP lease when live neighbor table proves another MAC owns that IP!
			if [ -z "$lease_live_mac" ] || [ "$lease_live_mac" = "$(printf '%s' "$mac" | tr 'A-Z' 'a-z')" ]; then
				ip="$lease_ip"
			fi
		fi
	fi
	if [ -z "$ip" ] && [ -r "${CCTV_MESH_STATUS:-/tmp/auto_mesh_status.json}" ] && command -v lua >/dev/null 2>&1; then
		local _mesh_st="${CCTV_MESH_STATUS:-/tmp/auto_mesh_status.json}" _peers="" _pip="" _hjson=""
		_peers=$(CCTV_MESH_ST="$_mesh_st" lua -e '
			local ok,c=pcall(require,"cjson.safe"); if not ok then return end
			local f=io.open(os.getenv("CCTV_MESH_ST") or "","r"); if not f then return end
			local d=c.decode(f:read("*a") or ""); f:close()
			if d and type(d.peers)=="table" then
				for _,p in ipairs(d.peers) do
					if type(p.ip)=="string" and p.ip:match("^%d+%.%d+%.%d+%.%d+$") then print(p.ip) end
				end
			end
		' 2>/dev/null || true)
		for _pip in $_peers; do
			if command -v uclient-fetch >/dev/null 2>&1; then
				_hjson=$(uclient-fetch -q -T 1 -O - "http://${_pip}/mesh_lan_hosts.json" 2>/dev/null || true)
			elif command -v curl >/dev/null 2>&1; then
				_hjson=$(curl -fsSL --max-time 1 "http://${_pip}/mesh_lan_hosts.json" 2>/dev/null || true)
			fi
			[ -n "$_hjson" ] || continue
			ip=$(printf '%s' "$_hjson" | CCTV_WANT_MAC="$mac" lua -e '
				local ok,c=pcall(require,"cjson.safe"); if not ok then return end
				local want=string.lower(os.getenv("CCTV_WANT_MAC") or ""); if want=="" then return end
				local d=c.decode(io.read("*a") or ""); if not d or type(d.hosts)~="table" then return end
				local sub=(type(d.lan_subnet)=="string" and d.lan_subnet:match("^(%d+%.%d+%.%d+%.)0/24$")) or ""
				local fb=""
				for _,h in ipairs(d.hosts) do
					if h.online ~= false and type(h.mac)=="string" and type(h.ip)=="string" and string.lower(h.mac)==want and h.ip:match("^%d+%.%d+%.%d+%.%d+$") then
						if sub~="" and h.ip:sub(1,#sub)==sub then io.write(h.ip); return end
						if fb=="" then fb=h.ip end
					end
				end
				if fb~="" then io.write(fb) end
			' 2>/dev/null || true)
			[ -n "$ip" ] && break
		done
	fi
	printf '%s' "$ip"
}

lookup_mac_for_ip() {
	local ip="$1" mac=""
	[ -n "$ip" ] || return 0
	# Live kernel neighbor / ARP ALWAYS overrides stale DHCP lease cache!
	mac=$(lookup_live_neigh_mac_for_ip "$ip")
	if [ -z "$mac" ] && [ -f "$DHCP_LEASES" ]; then
		mac=$(awk -v ip="$ip" '$3 == ip {print tolower($2)}' "$DHCP_LEASES" 2>/dev/null | tail -n 1)
	fi
	printf '%s' "$mac"
}

resolve_cam_endpoint() {
	local cam_id="$1"
	RESOLVED_CAM_IP=""
	RESOLVED_CAM_URL=""
	RESOLVED_CAM_PORT=""
	RESOLVED_ORIG_REV=""
	RESOLVED_UCI_IP=""
	RESOLVED_UCI_RTSP=""
	RESOLVED_UCI_AUTO="0"
	RESOLVED_UCI_MAC=""
	RESOLVED_UCI_MAC_RAW=""

	local orig_rev="" orig_ip="" orig_rtsp="" orig_auto="" _snap_f="" _snap_rc=0
	local _cfg_port="" uci_mac_raw="" uci_mac_cleared=""
	cam_uci_snapshot_open || _snap_rc=$?
	if [ "$_snap_rc" -eq 1 ]; then
		return 1
	elif [ "$_snap_rc" -eq 0 ]; then
		_snap_f="$CAM_UCI_SNAP_FILE"
	elif ! _cam_uci_mock_fallback_allowed; then
		return 1
	fi
	orig_rev=$(read_vault_rev)
	orig_ip=$(cam_uci_snapshot_get "$_snap_f" "$cam_id" ip 2>/dev/null || echo "")
	orig_rtsp=$(cam_uci_snapshot_get "$_snap_f" "$cam_id" rtsp_url 2>/dev/null || echo "")
	orig_auto=$(cam_uci_snapshot_get "$_snap_f" "$cam_id" auto_rtsp 2>/dev/null || echo "0")
	_cfg_port=$(cam_uci_snapshot_get "$_snap_f" "$cam_id" port 2>/dev/null || echo "554")
	uci_mac_raw=$(cam_uci_snapshot_get "$_snap_f" "$cam_id" mac 2>/dev/null || echo "")
	uci_mac_cleared=$(cam_uci_snapshot_get "$_snap_f" "$cam_id" mac_cleared 2>/dev/null || echo "0")
	[ -n "$_snap_f" ] && rm -f "$_snap_f" 2>/dev/null || true
	[ "$orig_auto" = "1" ] || orig_auto="0"
	[ -n "$orig_rtsp" ] || return 1

	local ep="" url_host="" rtsp_port=""
	ep=$(parse_rtsp_endpoint "$orig_rtsp" 2>/dev/null || true)
	url_host=$(printf '%s' "$ep" | awk '{print $1}')
	rtsp_port=$(printf '%s' "$ep" | awk '{print $2}')
	[ -z "$rtsp_port" ] && rtsp_port="$_cfg_port"
	case "$rtsp_port" in ''|*[!0-9]*) rtsp_port="554" ;; esac

	local cam_mac=""
	cam_mac="$uci_mac_raw"
	if [ -z "$cam_mac" ] && [ "$uci_mac_cleared" != "1" ]; then
		[ "$cam_id" = "cam1" ] && cam_mac="a0:bd:1d:d5:2e:e6"
		[ "$cam_id" = "cam_cong" ] && cam_mac="30:24:50:92:c7:2c"
		[ "$cam_id" = "cam_cong_fixed" ] && cam_mac="30:24:50:92:c7:2c"
		[ "$cam_id" = "cam_192_168_1_144" ] && cam_mac="1c:4d:89:68:75:db"
		[ -z "$cam_mac" ] && cam_mac=$(lookup_learned_dhcp_mac_for_cam "$cam_id" "${orig_ip:-$url_host}" 2>/dev/null || true)
	fi

	local cam_mac_lc="" dyn_ip="" url_host_mac="" orig_ip_mac=""
	if [ -n "$cam_mac" ]; then
		cam_mac_lc=$(printf '%s' "$cam_mac" | tr 'A-Z' 'a-z')
		dyn_ip=$(lookup_ip_for_mac "$cam_mac_lc")
		[ -n "$url_host" ] && url_host_mac=$(lookup_mac_for_ip "$url_host")
		[ -n "$orig_ip" ] && orig_ip_mac=$(lookup_mac_for_ip "$orig_ip")
		# Prefer current live/MAC-verified IP when camera moved, vetoing any candidate with conflicting live neighbor MAC
		local dyn_live_mac=""
		[ -n "$dyn_ip" ] && dyn_live_mac=$(lookup_live_neigh_mac_for_ip "$dyn_ip")
		if [ -n "$dyn_ip" ] && { [ -z "$dyn_live_mac" ] || [ "$dyn_live_mac" = "$cam_mac_lc" ]; } && { [ "$dyn_ip" != "$url_host" ] || [ "$dyn_ip" != "$orig_ip" ]; }; then
			if probe_rtsp_tcp "$dyn_ip" "$rtsp_port"; then
				# Re-read live neighbor MAC AFTER TCP probe (which refreshes kernel ARP) to veto stale leases reassigned to another device!
				local post_probe_mac=""
				post_probe_mac=$(lookup_live_neigh_mac_for_ip "$dyn_ip")
				if [ -n "$post_probe_mac" ] && [ "$post_probe_mac" != "$cam_mac_lc" ]; then
					logger -t cloud_cam_nvr "Rejected stale lease IP $dyn_ip for $cam_id (post-probe live MAC=$post_probe_mac != $cam_mac_lc)"
				else
					local new_rtsp=""
					new_rtsp=$(replace_rtsp_host "$orig_rtsp" "$dyn_ip")
					if [ "$dyn_ip" != "$orig_ip" ] || [ "$new_rtsp" != "$orig_rtsp" ]; then
						if ! commit_recorder_cam_update "$cam_id" "$orig_rev" "$orig_ip" "$orig_rtsp" "$dyn_ip" "$new_rtsp" 0 "$orig_auto" "$uci_mac_raw" "1" "$uci_mac_cleared"; then
							return 1
						fi
						logger -t cloud_cam_nvr "Updated dynamic IP for $cam_id -> $dyn_ip"
					fi
					RESOLVED_CAM_IP="$dyn_ip"
					RESOLVED_CAM_URL="$new_rtsp"
					RESOLVED_CAM_PORT="$rtsp_port"
					RESOLVED_ORIG_REV=$(read_vault_rev)
					RESOLVED_UCI_IP="$dyn_ip"
					RESOLVED_UCI_RTSP="$new_rtsp"
					RESOLVED_UCI_AUTO="$orig_auto"
					RESOLVED_UCI_MAC="${uci_mac_raw:-$cam_mac}"
					RESOLVED_UCI_MAC_RAW="$uci_mac_raw"
					return 0
				fi
			fi
		fi
	fi

	# Reject URL host if DHCP/ARP proves a different MAC owns it
	local url_host_rejected=0
	if [ -n "$cam_mac_lc" ] && [ -n "$url_host_mac" ] && [ "$url_host_mac" != "$cam_mac_lc" ]; then
		url_host_rejected=1
	fi
	local orig_ip_rejected=0
	if [ -n "$cam_mac_lc" ] && [ -n "$orig_ip_mac" ] && [ "$orig_ip_mac" != "$cam_mac_lc" ]; then
		orig_ip_rejected=1
	fi

	# Probe the exact URL host first when not MAC-rejected; normalize IPv6 brackets and resolve hostnames to exact numeric IP before MAC-bound probing!
	if [ -n "$url_host" ] && [ "$url_host_rejected" -eq 0 ]; then
		local url_probe_ip="" url_can_probe=1
		url_probe_ip=$(resolve_probe_ip "$url_host" 2>/dev/null || true)
		if [ -n "$cam_mac_lc" ] && [ -z "$url_probe_ip" ]; then
			url_can_probe=0
		fi
		[ -n "$url_probe_ip" ] || url_probe_ip="${url_host#[}"
		url_probe_ip="${url_probe_ip%]}"
		if [ "$url_can_probe" -eq 1 ] && probe_rtsp_tcp "$url_probe_ip" "$rtsp_port"; then
			local post_url_mac=""
			[ -n "$cam_mac_lc" ] && post_url_mac=$(lookup_live_neigh_mac_for_ip "$url_probe_ip")
			if [ -n "$cam_mac_lc" ] && [ -n "$post_url_mac" ] && [ "$post_url_mac" != "$cam_mac_lc" ]; then
				logger -t cloud_cam_nvr "Rejected URL host IP $url_probe_ip for $cam_id (post-probe live MAC=$post_url_mac != $cam_mac_lc)"
			else
				# Pin plain rtsp:// authority host to exact verified numeric IP (prevents DNS rebinding/multi-A mismatch between probe & FFmpeg; keep hostname for rtsps:// TLS SNI!)
				local pinned_url="$orig_rtsp"
				case "$orig_rtsp" in
					[Rr][Tt][Ss][Pp][Ss]://*) pinned_url="$orig_rtsp" ;;
					*) [ -n "$url_probe_ip" ] && pinned_url=$(replace_rtsp_host "$orig_rtsp" "$url_probe_ip") ;;
				esac
				RESOLVED_CAM_IP="$url_probe_ip"
				RESOLVED_CAM_URL="$pinned_url"
				RESOLVED_CAM_PORT="$rtsp_port"
				RESOLVED_ORIG_REV="$orig_rev"
				RESOLVED_UCI_IP="$orig_ip"
				RESOLVED_UCI_RTSP="$orig_rtsp"
				RESOLVED_UCI_AUTO="$orig_auto"
				RESOLVED_UCI_MAC="${uci_mac_raw:-$cam_mac}"
				RESOLVED_UCI_MAC_RAW="$uci_mac_raw"
				return 0
			fi
		fi
	fi

	# If UCI ip differs from URL host and is not MAC-rejected, probe normalized UCI ip and align URL + UCI via CAS
	if [ -n "$orig_ip" ] && [ "$orig_ip" != "$url_host" ] && [ "$orig_ip_rejected" -eq 0 ]; then
		local orig_probe_ip="" orig_can_probe=1
		orig_probe_ip=$(resolve_probe_ip "$orig_ip" 2>/dev/null || true)
		if [ -n "$cam_mac_lc" ] && [ -z "$orig_probe_ip" ]; then
			orig_can_probe=0
		fi
		[ -n "$orig_probe_ip" ] || orig_probe_ip="${orig_ip#[}"
		orig_probe_ip="${orig_probe_ip%]}"
		if [ "$orig_can_probe" -eq 1 ] && probe_rtsp_tcp "$orig_probe_ip" "$rtsp_port"; then
			local post_orig_mac=""
			[ -n "$cam_mac_lc" ] && post_orig_mac=$(lookup_live_neigh_mac_for_ip "$orig_probe_ip")
			if [ -n "$cam_mac_lc" ] && [ -n "$post_orig_mac" ] && [ "$post_orig_mac" != "$cam_mac_lc" ]; then
				logger -t cloud_cam_nvr "Rejected configured IP $orig_probe_ip for $cam_id (post-probe live MAC=$post_orig_mac != $cam_mac_lc)"
			else
				local aligned_rtsp="" pinned_aligned=""
				aligned_rtsp=$(replace_rtsp_host "$orig_rtsp" "$orig_ip")
				if [ "$aligned_rtsp" != "$orig_rtsp" ]; then
					if ! commit_recorder_cam_update "$cam_id" "$orig_rev" "$orig_ip" "$orig_rtsp" "$orig_ip" "$aligned_rtsp" 0 "$orig_auto" "$uci_mac_raw" "1"; then
						return 1
					fi
				fi
				pinned_aligned="$aligned_rtsp"
				case "$aligned_rtsp" in
					[Rr][Tt][Ss][Pp][Ss]://*) pinned_aligned="$aligned_rtsp" ;;
					*) [ -n "$orig_probe_ip" ] && pinned_aligned=$(replace_rtsp_host "$aligned_rtsp" "$orig_probe_ip") ;;
				esac
				RESOLVED_CAM_IP="$orig_probe_ip"
				RESOLVED_CAM_URL="$pinned_aligned"
				RESOLVED_CAM_PORT="$rtsp_port"
				RESOLVED_ORIG_REV=$(read_vault_rev)
				RESOLVED_UCI_IP="$orig_ip"
				RESOLVED_UCI_RTSP="$aligned_rtsp"
				RESOLVED_UCI_AUTO="$orig_auto"
				RESOLVED_UCI_MAC="${uci_mac_raw:-$cam_mac}"
				RESOLVED_UCI_MAC_RAW="$uci_mac_raw"
				return 0
			fi
		fi
	fi

	return 1
}

resolve_cam_ip() {
	if resolve_cam_endpoint "$1"; then
		echo "$RESOLVED_CAM_IP"
		return 0
	fi
	return 1
}

run_camera_loop() {
	local cam_id="$1"
	mkdir -p "$LOCK_DIR" "$RUN_DIR" 2>/dev/null || true
	local cam_lock="${LOCK_DIR}/cctv_loop_${cam_id}.lock"
	exec 8>"$cam_lock"
	if ! flock -n 8 2>/dev/null; then
		logger -t cloud_cam_nvr "Loop for $cam_id already active. Skipping."
		return 0
	fi

	local active_out_file="${RUN_DIR}/cctv_active_${cam_id}.out"
	local pid_file_cam="${RUN_DIR}/cctv_loop_${cam_id}.pid"
	local ff_pid_file="${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid"
	local concat_file="${RUN_DIR}/cctv_ffconcat_${cam_id}.txt"
	CHILD_FF_PID=""
	CHILD_FF_ST=""
	STOP_REQUESTED=0

	reap_cam_ffmpeg() {
		local _wpid="$CHILD_FF_PID" _wst="$CHILD_FF_ST" _c="" _i=0
		if [ -n "$_wpid" ]; then
			# Signal entire process group (-_wpid) + wrapper + direct children (handles BusyBox timeout watchdog fork + ffmpeg!)
			if pid_matches_identity "$_wpid" "$_wst" ""; then
				kill -TERM -- "-$_wpid" 2>/dev/null || true
				kill -TERM "$_wpid" 2>/dev/null || true
			fi
			for _c in $(pgrep -P "$_wpid" 2>/dev/null || true); do
				kill -TERM "$_c" 2>/dev/null || true
			done
			while [ "$_i" -lt 5 ]; do
				if ! pid_matches_identity "$_wpid" "$_wst" ""; then
					break
				fi
				sleep 1 8>&-
				_i=$((_i + 1))
			done
			if pid_matches_identity "$_wpid" "$_wst" ""; then
				for _c in $(pgrep -P "$_wpid" 2>/dev/null || true); do
					kill -KILL "$_c" 2>/dev/null || true
				done
				kill -KILL -- "-$_wpid" 2>/dev/null || true
				kill -KILL "$_wpid" 2>/dev/null || true
			fi
			wait "$_wpid" 2>/dev/null || true
		fi
		CHILD_FF_PID=""
		CHILD_FF_ST=""
		rm -f "$ff_pid_file" "$concat_file" 2>/dev/null || true
	}

	_write_cam_loop_url_hash() {
		local _cid="$1" _uval="$2" _dst="" _tmp=""
		mkdir -p "$RUN_DIR" 2>/dev/null || return 1
		[ ! -L "$RUN_DIR" ] || return 1
		_dst="${RUN_DIR}/cctv_loop_url_${_cid}"
		[ ! -L "$_dst" ] || return 1
		_tmp=$( (umask 077; mktemp "${RUN_DIR}/.cam_url.${_cid}.XXXXXX") 2>/dev/null || true )
		[ -n "$_tmp" ] && [ -f "$_tmp" ] || return 1
		if ! (umask 077; printf '%s\n' "$_uval" | md5sum | awk '{print $1}' > "$_tmp" && chmod 600 "$_tmp") 2>/dev/null || ! mv -f "$_tmp" "$_dst" 2>/dev/null; then
			rm -f "$_tmp" 2>/dev/null || true
			return 1
		fi
		return 0
	}

	cleanup_cam_loop() {
		reap_cam_ffmpeg
		release_tmpfs_slot "$cam_id"
		rm -f "$active_out_file" "$pid_file_cam" "${RUN_DIR}/cctv_loop_url_${cam_id}" 2>/dev/null || true
	}
	trap 'STOP_REQUESTED=1; cleanup_cam_loop; exit 0' TERM INT
	trap 'cleanup_cam_loop' EXIT

	write_pid_record "$pid_file_cam" "$$"
	logger -t cloud_cam_nvr "Starting 24/7 NVR loop for $cam_id" 8>&-
	local fail_count=0 clip_seq=0
	new_clip_uid() {
		clip_seq=$((clip_seq + 1))
		local _rnd=""
		if [ -r /dev/urandom ] && command -v hexdump >/dev/null 2>&1; then
			_rnd=$(hexdump -n 3 -e '3/1 "%02x"' /dev/urandom 2>/dev/null || true)
		fi
		[ -n "$_rnd" ] || _rnd=$(awk '{gsub(/[^0-9]/,"",$1); print $1}' /proc/uptime 2>/dev/null || echo 0)
		printf 'p%s_s%s_%s' "$$" "$clip_seq" "$_rnd"
	}
	while [ "$STOP_REQUESTED" -eq 0 ]; do
		local _g_rec="" _g_rc=0 _c_en="" _c_en_rc=0 _c_rec="" _c_rec_rc=0
		_g_rec=$(cam_uci_get settings record_247 8>&-) || _g_rc=$?
		if [ "$_g_rc" -eq 1 ]; then
			logger -t cloud_cam_nvr "WARN transient global camera UCI read failure for ${cam_id}; keeping worker alive" 8>&-
			sleep 5 8>&-
			continue
		fi
		[ "$_g_rec" = "1" ] || break
		_c_en=$(cam_uci_get "$cam_id" enabled 8>&-) || _c_en_rc=$?
		if [ "$_c_en_rc" -eq 1 ]; then
			logger -t cloud_cam_nvr "WARN transient enabled UCI read failure for ${cam_id}; keeping worker alive" 8>&-
			sleep 5 8>&-
			continue
		fi
		[ "${_c_en:-1}" = "1" ] || break
		_c_rec=$(cam_uci_get "$cam_id" record_247 8>&-) || _c_rec_rc=$?
		if [ "$_c_rec_rc" -eq 1 ]; then
			logger -t cloud_cam_nvr "WARN transient record_247 UCI read failure for ${cam_id}; keeping worker alive" 8>&-
			sleep 5 8>&-
			continue
		fi
		[ "${_c_rec:-1}" != "0" ] || break
		ensure_ffmpeg 8>&- || { sleep 30 8>&-; continue; }
		CACHE_DIR=$(get_cache_dir 8>&-)
		record_cache_root "$CACHE_DIR" 8>&-
		if ! resolve_cam_endpoint "$cam_id" 8>&-; then
			# Preserve resolver rejection (MAC mismatch, TCP unreachable, or CAS conflict) — NEVER fall back to stale URL!
			fail_count=$(( fail_count + 1 ))
			[ "$fail_count" -ge 6 ] && fail_count=6
			sleep $(( fail_count * 10 )) 8>&-
			continue
		fi
		local cam_ip="$RESOLVED_CAM_IP"
		local r_url="$RESOLVED_CAM_URL"
		local loop_rev="$RESOLVED_ORIG_REV"
		local cas_uci_ip="$RESOLVED_UCI_IP"
		local cas_uci_rtsp="$RESOLVED_UCI_RTSP"
		local cas_uci_auto="$RESOLVED_UCI_AUTO"
		local cas_uci_mac="$RESOLVED_UCI_MAC"
		local cas_uci_raw_mac="$RESOLVED_UCI_MAC_RAW"
		# Hash the committed UCI RTSP URL (not runtime IP-pinned URL) to match reload_daemon_locked!
		_write_cam_loop_url_hash "$cam_id" "${cas_uci_rtsp:-$r_url}" || true
		fail_count=0

		local dur_mins=""
		dur_mins=$(cam_uci_get "$cam_id" duration 8>&- || cam_uci_get settings default_duration 8>&- || echo "10")
		local dur_sec=$(( dur_mins * 60 ))
		[ "$dur_sec" -lt 60 ] && dur_sec=600

		# R8-10 + N09: Canonicalize cache root via resolve_cache_root(), compute rel_sub strictly against canonical path,
		# and verify BOTH path stat AND cwd stat AND active /proc/self/mountinfo before opening any segment!
		CACHE_DIR=$(get_cache_dir 8>&-)
		local use_mnt_pin=0 mnt_mp="" mnt_mp_real="" mnt_dev="" parent_mnt_dev="" root_mnt_dev="" rel_sub="" MNT_ABORTED=0
		case "$CACHE_DIR" in
			/mnt/*)
				local _mnt_ok=0
				if resolve_cache_root "$CACHE_DIR" 8>&-; then
					CACHE_DIR="$RESOLVED_CACHE_DIR"
					mnt_mp="$RESOLVED_CACHE_MP"
					mnt_mp_real="$RESOLVED_CACHE_MP_REAL"
					mnt_dev="$RESOLVED_CACHE_DEV"
					parent_mnt_dev="$RESOLVED_CACHE_PDEV"
					root_mnt_dev="$RESOLVED_CACHE_RDEV"
					rel_sub="${RESOLVED_CACHE_REL:+${RESOLVED_CACHE_REL}/}${cam_id}"
					case "$rel_sub" in
						*..*|/*|'') _mnt_ok=0 ;;
						*) _mnt_ok=1 ;;
					esac
				fi
				if [ "$_mnt_ok" = "1" ] && (
					cd "$mnt_mp" 2>/dev/null || exit 1
					if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
						_cd0=$(stat -c '%d' . 2>/dev/null || true)
						_mpd0=$(stat -c '%d' "$mnt_mp" 2>/dev/null || true)
						_pd0=$(stat -c '%d' /mnt 2>/dev/null || true)
						_rd0=$(stat -c '%d' / 2>/dev/null || true)
						[ -n "$_cd0" ] && [ "$_cd0" = "$mnt_dev" ] && [ "$_mpd0" = "$mnt_dev" ] && [ "$_cd0" != "$parent_mnt_dev" ] && [ "$_cd0" != "$_pd0" ] && [ "$_cd0" != "$_rd0" ] || exit 1
						check_rw_mount_active "$mnt_mp" || exit 1
					fi
					mkdir -p "./${rel_sub}" 2>/dev/null || exit 1
					cd "./${rel_sub}" 2>/dev/null || exit 1
					if [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
						_cd1=$(stat -c '%d' . 2>/dev/null || true)
						_mpd1=$(stat -c '%d' "$mnt_mp" 2>/dev/null || true)
						_rp1=$(pwd -P 2>/dev/null || readlink -f . 2>/dev/null || true)
						[ -n "$_cd1" ] && [ "$_cd1" = "$mnt_dev" ] && [ "$_mpd1" = "$mnt_dev" ] && [ "$_cd1" != "$parent_mnt_dev" ] && [ "$_cd1" != "$root_mnt_dev" ] || exit 1
						case "$_rp1" in
							"$mnt_mp"|"$mnt_mp"/*|"$mnt_mp_real"|"$mnt_mp_real"/*) ;;
							*) exit 1 ;;
						esac
						check_rw_mount_active "$mnt_mp" || exit 1
					fi
					exit 0
				) 8>&-; then
					use_mnt_pin=1
				else
					logger -t cloud_cam_nvr "⚠️ External cache mount unavailable for ${CACHE_DIR}; falling back to /tmp/cctv_cache (12MB cap)" 8>&-
					CACHE_DIR="/tmp/cctv_cache"
					use_mnt_pin=0
				fi
				;;
		esac
		record_cache_root "$CACHE_DIR" 8>&-
		local cam_dir="${CACHE_DIR}/${cam_id}"
		if [ "$use_mnt_pin" = "0" ]; then
			mkdir -p "$cam_dir" 8>&-
		fi
		local seg_fs=47185920
		local seg_mb=45
		if [ "$use_mnt_pin" = "1" ]; then
			seg_fs=47185920; seg_mb=45
		else
			seg_fs=12582912; seg_mb=12
		fi
		if ! has_enough_tmpfs_ram "$CACHE_DIR" 8>&- || ! reserve_tmpfs_slot "$cam_id" "$CACHE_DIR" "$seg_mb" 8>&-; then
			logger -t cloud_cam_nvr "⚠️ Low RAM/tmpfs budget while caching on ${CACHE_DIR}; pausing NVR segment for ${cam_id} to prevent OOM." 8>&-
			sleep 30 8>&-
			continue
		fi
		local out_file="${cam_dir}/Clip_$(date +%Y%m%d_%H%M%S)_$(new_clip_uid).mkv"
		local part_file="${out_file}.part"
		local cname=""
		cname=$(cam_uci_get "$cam_id" name 8>&- || echo "$cam_id")

		run_ffmpeg_rtsp() {
			local rtsp_u="$1" dur_s="$2" max_fs="$3" out_p="$4" esc_u to_s _rc=0 p_base="" _has_to_k=0 _mi_arg=""
			esc_u=$(printf '%s' "$rtsp_u" | tr -d '\r\n' | sed "s/'/'\\\\''/g")
			to_s=$((dur_s + 45))
			p_base=$(basename "$out_p")
			printf '%s\n' "$out_p" > "$active_out_file"
			(
				umask 077
				rm -f "$concat_file" 2>/dev/null || true
				[ ! -L "$concat_file" ] || exit 1
				printf "ffconcat version 1.0\nfile '%s'\noption rtsp_transport tcp\noption timeout 10000000\n" "$esc_u" > "$concat_file"
			) 8>&-
			timeout -s TERM -k 5 1 true >/dev/null 2>&1 8>&- && _has_to_k=1
			if [ -n "${CCTV_PROC_MOUNTINFO:-}" ]; then
				_mi_arg="$CCTV_PROC_MOUNTINFO"
			elif [ -z "${CCTV_PROC_MOUNTS:-}" ] && [ -r /proc/self/mountinfo ]; then
				_mi_arg="/proc/self/mountinfo"
			fi
			# Launch recorder in its own process group (setsid) while keeping FD 8 ONLY on the active recorder so cleanup kills the entire group cleanly!
			# When caching on /mnt/*, pin & verify BOTH cwd stat -c '%d' AND path stat -c '%d' "$mp" AND active mountinfo inside child, opening RELATIVE ./${p_base} (N09)!
			if [ "$use_mnt_pin" = "1" ]; then
				local _pin_sh='
_mp="$1"; _mpr="$2"; _mdev="$3"; _pdev="$4"; _rdev="$5"; _rsub="$6"; _pm="$7"; _mi="$8"; _allow="$9"; shift 9
_chk_mi() {
	awk -v mp="$_mp" '\''$2==mp && $3!="squashfs" && $3!="romfs" && $4!~/(^|,)ro(,|$)/{ok=1;exit} END{exit(ok?0:1)}'\'' "$_pm" 2>/dev/null || return 1
	if [ -n "$_mi" ]; then
		awk -v mp="$_mp" '\''{m=$5; gsub(/\\040/," ",m); if(m!=mp) next; if($6~/(^|,)ro(,|$)/) next; sep=0; for(i=7;i<=NF;i++){if($i=="-"){sep=i;break}}; if(sep==0) next; fst=$(sep+1); sopt=$(sep+3); if(fst=="squashfs"||fst=="romfs") next; if(sopt~/(^|,)ro(,|$)/) next; ok=1; exit} END{exit(ok?0:1)}'\'' "$_mi" 2>/dev/null || return 1
	fi
	return 0
}
cd "$_mp" 2>/dev/null || exit 91
if [ "$_allow" != "1" ]; then
	_d=$(stat -c "%d" . 2>/dev/null || true)
	_mpd=$(stat -c "%d" "$_mp" 2>/dev/null || true)
	_pd=$(stat -c "%d" /mnt 2>/dev/null || true)
	[ -n "$_d" ] && [ "$_d" = "$_mdev" ] && [ "$_mpd" = "$_mdev" ] && [ "$_d" != "$_pdev" ] && [ "$_d" != "$_pd" ] && [ "$_d" != "$_rdev" ] || exit 91
	_chk_mi || exit 91
fi
mkdir -p "./${_rsub}" 2>/dev/null || exit 91
cd "./${_rsub}" 2>/dev/null || exit 91
if [ "$_allow" != "1" ]; then
	_d2=$(stat -c "%d" . 2>/dev/null || true)
	_mpd2=$(stat -c "%d" "$_mp" 2>/dev/null || true)
	_rp=$(pwd -P 2>/dev/null || readlink -f . 2>/dev/null || true)
	[ -n "$_d2" ] && [ "$_d2" = "$_mdev" ] && [ "$_mpd2" = "$_mdev" ] && [ "$_d2" != "$_pdev" ] && [ "$_d2" != "$_rdev" ] || exit 91
	case "$_rp" in "$_mp"|"$_mp"/*|"$_mpr"|"$_mpr"/*) ;; *) exit 91 ;; esac
	_chk_mi || exit 91
fi
exec "$@"
'
				if command -v setsid >/dev/null 2>&1; then
					if [ "$_has_to_k" = "1" ]; then
						setsid sh -c "$_pin_sh" _ "$mnt_mp" "$mnt_mp_real" "$mnt_dev" "$parent_mnt_dev" "$root_mnt_dev" "$rel_sub" "${CCTV_PROC_MOUNTS:-/proc/mounts}" "$_mi_arg" "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" \
							timeout -s TERM -k 5 "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "./${p_base}" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					else
						setsid sh -c "$_pin_sh" _ "$mnt_mp" "$mnt_mp_real" "$mnt_dev" "$parent_mnt_dev" "$root_mnt_dev" "$rel_sub" "${CCTV_PROC_MOUNTS:-/proc/mounts}" "$_mi_arg" "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" \
							timeout -s TERM "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "./${p_base}" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					fi
				else
					if [ "$_has_to_k" = "1" ]; then
						sh -c "$_pin_sh" _ "$mnt_mp" "$mnt_mp_real" "$mnt_dev" "$parent_mnt_dev" "$root_mnt_dev" "$rel_sub" "${CCTV_PROC_MOUNTS:-/proc/mounts}" "$_mi_arg" "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" \
							timeout -s TERM -k 5 "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "./${p_base}" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					else
						sh -c "$_pin_sh" _ "$mnt_mp" "$mnt_mp_real" "$mnt_dev" "$parent_mnt_dev" "$root_mnt_dev" "$rel_sub" "${CCTV_PROC_MOUNTS:-/proc/mounts}" "$_mi_arg" "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" \
							timeout -s TERM "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "./${p_base}" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					fi
				fi
			else
				if command -v setsid >/dev/null 2>&1; then
					if [ "$_has_to_k" = "1" ]; then
						setsid timeout -s TERM -k 5 "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "$out_p" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					else
						setsid timeout -s TERM "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "$out_p" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					fi
				else
					if [ "$_has_to_k" = "1" ]; then
						timeout -s TERM -k 5 "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "$out_p" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					else
						timeout -s TERM "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
							-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
							-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -flush_packets 1 -cluster_time_limit 5000 -f matroska "$out_p" </dev/null >/dev/null 2>&1 6>&- 7>&- &
					fi
				fi
			fi
			CHILD_FF_PID=$!
			CHILD_FF_ST=$(get_pid_starttime "$CHILD_FF_PID" 2>/dev/null || true)
			write_pid_record "$ff_pid_file" "$CHILD_FF_PID"
			if [ "$use_mnt_pin" = "1" ] && [ "${CCTV_ALLOW_UNMOUNTED_LOCAL:-0}" != "1" ]; then
				local _chk_i=0
				while kill -0 "$CHILD_FF_PID" 2>/dev/null; do
					if [ "$STOP_REQUESTED" -eq 1 ]; then
						reap_cam_ffmpeg
						return 143
					fi
					if ! verify_mnt_pinned "$mnt_mp" "$mnt_dev" "$parent_mnt_dev" "$cam_dir" "$out_p" 8>&-; then
						logger -t cloud_cam_nvr "⚠️ External cache mount ${mnt_mp} disappeared/changed during recording (${cam_id}) — aborting segment!" 8>&-
						reap_cam_ffmpeg
						MNT_ABORTED=1
						return 91
					fi
					if [ "$_chk_i" -lt 3 ]; then
						usleep 200000 2>/dev/null || sleep 1 8>&-
					else
						sleep 2 8>&-
					fi
					_chk_i=$((_chk_i + 1))
				done
			fi
			wait "$CHILD_FF_PID" 2>/dev/null || _rc=$?
			CHILD_FF_PID=""
			CHILD_FF_ST=""
			rm -f "$ff_pid_file" "$concat_file" 2>/dev/null || true
			if [ "$use_mnt_pin" = "1" ] && { [ "$_rc" -eq 91 ] || ! verify_mnt_pinned "$mnt_mp" "$mnt_dev" "$parent_mnt_dev" "$cam_dir" "$out_p" 8>&-; }; then
				MNT_ABORTED=1
				return 91
			fi
			return "$_rc"
		}
		logger -t cloud_cam "📹 Recording NVR (<= $((seg_fs/1048576))MB): ${cname} (${dur_mins}p) -> ${out_file}"
		run_ffmpeg_rtsp "$r_url" "$dur_sec" "$seg_fs" "$part_file"
		local ff_rc=$?
		[ "$STOP_REQUESTED" -eq 1 ] && break
		if [ "$MNT_ABORTED" -eq 1 ]; then
			rm -f "$active_out_file" 2>/dev/null || true
			release_tmpfs_slot "$cam_id"
			sleep 2 8>&-
			continue
		fi

		local sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
		if [ "$ff_rc" -ne 0 ] && [ "$ff_rc" -ne 124 ] && [ "$ff_rc" -ne 137 ] && [ "$ff_rc" -ne 143 ] && [ "$sz" -le 524288 ]; then
			sz=0
		fi
		if [ "$sz" -le 10240 ]; then
			rm -f "$part_file" 2>/dev/null
			if [ "$cas_uci_auto" = "1" ]; then
				local base_cred="" p_path="" try_url=""
				base_cred=$(printf '%s' "$r_url" | sed -E 's|^(rtsps?://[^/]+).*|\1|')
				for p_path in \
					"cam/realmonitor?channel=1&subtype=1" \
					"Streaming/Channels/101" \
					"Streaming/Channels/102" \
					"stream1" \
					"stream2" \
					"onvif1" \
					"live/ch00_0" \
					"h264Preview_01_main"; do
					[ "$STOP_REQUESTED" -eq 1 ] && break
					[ "$MNT_ABORTED" -eq 1 ] && break
					try_url="${base_cred}/${p_path}"
					[ "$try_url" = "$r_url" ] && continue
					out_file="${cam_dir}/Clip_$(date +%Y%m%d_%H%M%S)_$(new_clip_uid).mkv"
					part_file="${out_file}.part"
					run_ffmpeg_rtsp "$try_url" "$dur_sec" "$seg_fs" "$part_file"
					[ "$MNT_ABORTED" -eq 1 ] && break
					sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
					if [ "$sz" -gt 10240 ]; then
						if commit_recorder_cam_update "$cam_id" "$loop_rev" "$cas_uci_ip" "$cas_uci_rtsp" "$cam_ip" "$try_url" 1 "$cas_uci_auto" "$cas_uci_raw_mac" "1"; then
							cas_uci_rtsp="$try_url"
							_write_cam_loop_url_hash "$cam_id" "$cas_uci_rtsp" || true
							logger -t cloud_cam "✅ Tự nhận đúng luồng RTSP cho ${cname}: ${p_path}"
						fi
						break
					fi
					rm -f "$part_file" 2>/dev/null
				done
			else
				local sub_url=$(echo "$r_url" | sed 's/subtype=0/subtype=1/g')
				if [ "$sub_url" != "$r_url" ] && [ "$STOP_REQUESTED" -eq 0 ] && [ "$MNT_ABORTED" -eq 0 ]; then
					logger -t cloud_cam "⚡ Sub-stream fallback (subtype=1) for ${cname}"
					out_file="${cam_dir}/Clip_$(date +%Y%m%d_%H%M%S)_$(new_clip_uid).mkv"
					part_file="${out_file}.part"
					run_ffmpeg_rtsp "$sub_url" "$dur_sec" "$seg_fs" "$part_file"
					sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
				fi
			fi
		fi

		local _rec_mac_lc="" _rec_rtsp_raw="" _rec_rtsp_h="EMPTY" _out_base=""
		_rec_mac_lc=$(printf '%s' "${cas_uci_mac:-}" | tr 'A-Z' 'a-z')
		_rec_rtsp_raw="${cas_uci_rtsp:-}"
		if [ -n "$_rec_rtsp_raw" ]; then
			_rec_rtsp_h=$(printf '%s' "$_rec_rtsp_raw" | sha256sum 2>/dev/null | awk '{print $1}')
			[ -n "$_rec_rtsp_h" ] || _rec_rtsp_h="$_rec_rtsp_raw"
		fi
		_out_base=$(basename "$out_file")
		if [ "$MNT_ABORTED" -eq 0 ] && [ "$sz" -gt 10240 ] && finalize_pinned_segment "$use_mnt_pin" "$mnt_mp" "$mnt_mp_real" "$mnt_dev" "$parent_mnt_dev" "$rel_sub" "$part_file" "$out_file" "$cam_id" "$_rec_mac_lc" "${cas_uci_ip:-}" "$_rec_rtsp_h" 8>&-; then
			rm -f "$active_out_file" 2>/dev/null || true
			release_tmpfs_slot "$cam_id"
			local _disp_cnt=0
			_disp_cnt=$(pgrep -f "cctv_bot_daemon\.sh dispatch_video" 2>/dev/null | wc -l | tr -dc '0-9')
			[ -n "$_disp_cnt" ] || _disp_cnt=0
			if [ "$_disp_cnt" -lt "$MAX_CONCURRENT_UPLOADS" ]; then
				"${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" dispatch_video "$cam_id" "$out_file" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			fi
			sleep 2 8>&-
		else
			if [ "$use_mnt_pin" = "0" ] || verify_mnt_pinned "$mnt_mp" "$mnt_dev" "$parent_mnt_dev" "$cam_dir" "$part_file" 8>&-; then
				rm -f "$part_file" "$out_file" "$(dirname "$out_file")/.${_out_base}.id" "$(dirname "$out_file")/.${_out_base}.id.part."* 2>/dev/null || true
			fi
			rm -f "$active_out_file" 2>/dev/null || true
			release_tmpfs_slot "$cam_id"
			sleep 10 8>&-
		fi
	done
	cleanup_cam_loop
}

with_control_lock() {
	local mode="$1"; shift
	mkdir -p "$LOCK_DIR" "$RUN_DIR" 2>/dev/null || true
	(
		if [ "$mode" = "try" ]; then
			flock -x -n 6 2>/dev/null || exit 0
		else
			_cl_i=0
			while ! flock -x -n 6 2>/dev/null; do
				_cl_i=$((_cl_i + 1))
				[ "$_cl_i" -ge 30 ] && exit 1
				sleep 1
			done
		fi
		"$@"
	) 6>"${LOCK_DIR}/cctv_control.lock"
}

reconcile_workers_locked() {
	local _g_rec="" _g_rc=0 _cams=""
	_g_rec=$(cam_uci_get settings record_247) || _g_rc=$?
	[ "$_g_rc" -eq 1 ] && return 1
	[ "$_g_rec" = "1" ] || return 0
	_cams=$(cam_uci_list_cams) || return 1
	local s="" en="" rec="" en_rc=0 rec_rc=0
	for s in $_cams; do
		en_rc=0; rec_rc=0
		en=$(cam_uci_get "$s" enabled) || en_rc=$?
		rec=$(cam_uci_get "$s" record_247) || rec_rc=$?
		if [ "$en_rc" -eq 1 ] || [ "$rec_rc" -eq 1 ]; then
			logger -t cloud_cam_nvr "WARN reconcile_workers: transient UCI read error for ${s}; preserving worker state"
			continue
		fi
		[ "$en_rc" -ne 0 ] && en="0"
		[ "$rec_rc" -ne 0 ] && rec="1"
		if [ "$en" = "1" ] && [ "$rec" != "0" ]; then
			if ! is_worker_running "$s"; then
				logger -t cloud_cam_nvr "Respawning dead/missing camera loop for ${s}"
				"$SELF_BIN" loop "$s" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			fi
		elif is_worker_running "$s"; then
			stop_single_loop "$s"
		fi
	done
	return 0
}

reconcile_workers() {
	with_control_lock try reconcile_workers_locked
}

master_loop() {
	mkdir -p "$RUN_DIR" "$LOCK_DIR" 2>/dev/null || true
	exec 7>"${LOCK_DIR}/cctv_master.lock"
	if ! flock -x -n 7 2>/dev/null; then
		logger -t cloud_cam_nvr "Master NVR watchdog already active. Skipping."
		return 0
	fi
	write_pid_record "$PID_FILE" "$$"
	ensure_clip_lock_dir >/dev/null 2>&1 || true
	sweep_legacy_and_stale_clip_locks
	trap 'rm -f "$PID_FILE" 2>/dev/null; exit 0' TERM INT EXIT
	logger -t cloud_cam_nvr "Master NVR watchdog started [PID: $$]"
	local _rec_chk=""
	while :; do
		if _rec_chk=$(cam_uci_get settings record_247 2>/dev/null); then
			[ "$_rec_chk" = "1" ] || break
		else
			sleep 2
			continue
		fi
		CACHE_DIR=$(get_cache_dir)
		ensure_cache_dir_safe "$CACHE_DIR" || { CACHE_DIR="/tmp/cctv_cache"; mkdir -p "$CACHE_DIR"; }
		record_cache_root "$CACHE_DIR"
		reconcile_workers
		sweep_orphan_parts
		sweep_legacy_and_stale_clip_locks
		# Async non-blocking upload trigger across ALL known/mounted cache roots (incl. prior root after switch)
		trigger_pending_uploads "$MAX_CONCURRENT_UPLOADS"
		local root="" zf="" oldf="" max_age_min=1440 cap_mb=0 buf_mb=0 oldest="" cand="" roots_nl="" flist=""
		roots_nl=$(list_known_cache_roots)
		while IFS= read -r root; do
			[ -n "$root" ] && [ -d "$root" ] || continue
			flist=$(find "$root" -type f -name "Clip_*.mkv" -size 0 -mmin +5 2>/dev/null || true)
			if [ -n "$flist" ]; then
				while IFS= read -r zf; do
					[ -n "$zf" ] && [ -f "$zf" ] || continue
					delete_clip_if_unclaimed "$zf" >/dev/null 2>&1 || true
				done <<EOF_ZF
$flist
EOF_ZF
			fi
			case "$root" in
				/mnt/*) max_age_min=1440 ;;
				*) max_age_min=20 ;;
			esac
			flist=$(find "$root" -type f -name "Clip_*.mkv" -mmin "+${max_age_min}" 2>/dev/null || true)
			if [ -n "$flist" ]; then
				while IFS= read -r oldf; do
					[ -n "$oldf" ] && [ -f "$oldf" ] || continue
					if delete_clip_if_unclaimed "$oldf"; then
						logger -t cloud_cam_nvr "WARN Evicting aged UNDELIVERED clip (>${max_age_min}m): $oldf"
					fi
				done <<EOF_OF
$flist
EOF_OF
			fi
			cap_mb=$(get_cache_cap_mb "$root")
			# Enforce a dedicated bounded quarantine budget first (default 25% of cache cap) so deleted-camera footage cannot hoard cache (P2-08)!
			if [ -d "${root}/.quarantine" ]; then
				local q_cap_mb="${NVR_QUARANTINE_CAP_MB:-$(( cap_mb / 4 ))}" q_used_mb=0
				case "$q_cap_mb" in ''|*[!0-9]*) q_cap_mb=8 ;; esac
				[ "$q_cap_mb" -lt 8 ] && q_cap_mb=8
				q_used_mb=$(du -sm "${root}/.quarantine" 2>/dev/null | awk '{print $1}' || echo 0)
				while [ "${q_used_mb:-0}" -gt "$q_cap_mb" ]; do
					oldest=""
					flist=$(list_clips_oldest_first "${root}/.quarantine" 2 2)
					[ -n "$flist" ] || break
					while IFS= read -r cand; do
						[ -n "$cand" ] && [ -f "$cand" ] || continue
						if delete_clip_if_unclaimed "$cand"; then
							oldest="$cand"
							logger -t cloud_cam_nvr "WARN Evicting quarantined clip (>${q_cap_mb}MB quarantine cap): $oldest"
							break
						fi
					done <<EOF_QC
$flist
EOF_QC
					[ -z "$oldest" ] && break
					q_used_mb=$(du -sm "${root}/.quarantine" 2>/dev/null | awk '{print $1}' || echo 0)
				done
				find "${root}/.quarantine" -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; 2>/dev/null || true
			fi
			buf_mb=$(du -sm "$root" 2>/dev/null | awk '{print $1}' || echo 0)
			while [ "${buf_mb:-0}" -gt "$cap_mb" ]; do
				oldest=""
				flist=$(list_evictable_clips_oldest_first "$root")
				[ -n "$flist" ] || break
				while IFS= read -r cand; do
					[ -n "$cand" ] && [ -f "$cand" ] || continue
					if delete_clip_if_unclaimed "$cand"; then
						oldest="$cand"
						logger -t cloud_cam_nvr "WARN Evicting oldest UNDELIVERED cache clip (>${cap_mb}MB): $oldest"
						break
					fi
				done <<EOF_CD
$flist
EOF_CD
				[ -z "$oldest" ] && break
				buf_mb=$(du -sm "$root" 2>/dev/null | awk '{print $1}' || echo 0)
			done
		done <<EOF_MR
$roots_nl
EOF_MR
		sleep 60 7>&-
	done
	rm -f "$PID_FILE"
}

# N08: Serialize persistent camera.settings.record_247 writes under VAULT_LOCK + /var/lock/doanduy_uci_camera.lock
# via isolated doanduy_uci_tx_commit (100% isolated from /tmp/.uci/camera — NEVER call bare `uci commit camera`)!
set_camera_record_247_atomic() {
	local val="$1" paused="${2:-}" vlock="${CCTV_VAULT_LOCK:-${LOCK_DIR}/doanduy_vault.lock}" vjournal="${VAULT_COMMIT_JOURNAL:-/etc/config/.doanduy_vault_commit.json}" vbin="${CCTV_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}"
	local cur_rec="" cur_paused=""
	cur_rec=$(cam_uci_get settings record_247 2>/dev/null || true)
	cur_paused=$(cam_uci_get settings user_paused 2>/dev/null || true)
	if [ "$cur_rec" = "$val" ] && { [ -z "$paused" ] || [ "${cur_paused:-0}" = "$paused" ]; }; then
		return 0
	fi
	mkdir -p "$(dirname "$vlock")" 2>/dev/null || true
	(
		{ command exec 6>&- 7>&- 8>&-; } 2>/dev/null || true
		if command -v flock >/dev/null 2>&1; then
			_vl=0
			while ! flock -x -n 4 2>/dev/null; do
				_vl=$((_vl + 1))
				[ "$_vl" -ge 15 ] && exit 1
				sleep 1
			done
		fi
		if [ -f "$vjournal" ]; then
			if [ ! -x "$vbin" ] || ! VAULT_LOCK_HELD=1 "$vbin" recover_commit >/dev/null 2>&1; then
				logger -t cloud_cam_nvr "ERROR set_camera_record_247_atomic: pending Vault commit journal could not be replayed; refusing camera UCI mutation"
				exit 1
			fi
		fi
		if ! type doanduy_uci_tx_commit >/dev/null 2>&1; then
			logger -t cloud_cam_nvr "ERROR set_camera_record_247_atomic: doanduy_uci_tx_commit unavailable; refusing bare uci commit camera"
			exit 1
		fi
		_ops_f=$(mktemp /tmp/dd_nvr_ops.XXXXXX 2>/dev/null || true)
		[ -n "$_ops_f" ] || exit 1
		{
			printf 'set settings=settings\nset settings.record_247=%s\n' "$val"
			[ -n "$paused" ] && printf 'set settings.user_paused=%s\n' "$paused"
		} > "$_ops_f" || { rm -f "$_ops_f" 2>/dev/null || true; exit 1; }
		_tx_rc=0
		DOANDUY_UCI_ALLOW_CREATE=1 DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}" doanduy_uci_tx_commit camera "$_ops_f" || _tx_rc=$?
		rm -f "$_ops_f" 2>/dev/null || true
		[ "$_tx_rc" -eq 0 ] || [ "$_tx_rc" -eq 3 ] && exit 0
		exit "$_tx_rc"
	) 4>>"$vlock"
}

has_active_enabled_camera() {
	local _cams="" _s="" _en="" _rec="" _en_rc=0 _rec_rc=0
	_cams=$(cam_uci_list_cams 2>/dev/null || true)
	for _s in $_cams; do
		_en_rc=0; _rec_rc=0
		_en=$(cam_uci_get "$_s" enabled) || _en_rc=$?
		_rec=$(cam_uci_get "$_s" record_247) || _rec_rc=$?
		[ "$_en_rc" -ne 0 ] && _en="0"
		[ "$_rec_rc" -ne 0 ] && _rec="1"
		if [ "$_en" = "1" ] && [ "$_rec" != "0" ]; then
			return 0
		fi
	done
	return 1
}

should_run_nvr_auto() {
	local _up="" _gr=""
	_up=$(cam_uci_get settings user_paused 2>/dev/null || echo "0")
	[ "$_up" = "1" ] && return 1
	_gr=$(cam_uci_get settings record_247 2>/dev/null || true)
	[ "$_gr" = "1" ] && return 0
	if has_active_enabled_camera; then
		logger -t cloud_cam_nvr "Auto-healing camera.settings.record_247=1 (enabled cameras present and user_paused!=1)"
		return 0
	fi
	return 1
}

# Identify ANY process (including legacy r89 `ffmpeg -i pipe:0` or orphaned backoff sleep) currently holding the camera lockfile inode via /proc/<pid>/fd!
find_camera_lock_holders() {
	local cam_id="$1" target_rp="" pdir="" pid="" fdl="" lp="" cmd=""
	local lock_path="${LOCK_DIR}/cctv_loop_${cam_id}.lock"
	[ -e "$lock_path" ] || return 0
	target_rp=$(readlink -f "$lock_path" 2>/dev/null || printf '%s' "$lock_path")
	for pdir in /proc/[0-9]*; do
		pid="${pdir#/proc/}"
		[ "$pid" = "$$" ] && continue
		[ -d "${pdir}/fd" ] || continue
		for fdl in "${pdir}/fd"/*; do
			[ -L "$fdl" ] || continue
			lp=$(readlink -f "$fdl" 2>/dev/null || true)
			if [ "$lp" = "$target_rp" ]; then
				cmd=$(tr '\0' ' ' < "${pdir}/cmdline" 2>/dev/null || true)
				case "$cmd" in
					*cloud_cam_recorder_daemon*|*ffmpeg*|*timeout*|*nice*|*sleep*)
						printf '%s\n' "$pid"
						break
						;;
				esac
			fi
		done
	done
}

signal_camera_holders() {
	local cam_id="$1" sig="$2" lpid="" lst="" fpid="" fst="" hp="" _c=""
	if [ -f "${RUN_DIR}/cctv_loop_${cam_id}.pid" ]; then
		read -r lpid lst < "${RUN_DIR}/cctv_loop_${cam_id}.pid" 2>/dev/null || true
		if [ -n "$lpid" ] && pid_matches_identity "$lpid" "$lst" "cloud_cam_recorder_daemon\.sh.*loop ${cam_id}( |$)"; then
			kill "-${sig}" "$lpid" 2>/dev/null || true
		fi
	fi
	if [ -f "${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid" ]; then
		read -r fpid fst < "${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid" 2>/dev/null || true
		if [ -n "$fpid" ] && pid_matches_identity "$fpid" "$fst" ""; then
			kill "-${sig}" -- "-${fpid}" 2>/dev/null || true
			kill "-${sig}" "$fpid" 2>/dev/null || true
			for _c in $(pgrep -P "$fpid" 2>/dev/null || true); do
				kill "-${sig}" "$_c" 2>/dev/null || true
			done
		fi
	fi
	for hp in $(find_camera_lock_holders "$cam_id"); do
		kill "-${sig}" -- "-${hp}" 2>/dev/null || true
		kill "-${sig}" "$hp" 2>/dev/null || true
	done
	for hp in $(pgrep -f "cctv_ffconcat_${cam_id}\.txt" 2>/dev/null || true); do
		kill "-${sig}" "$hp" 2>/dev/null || true
	done
}

stop_single_loop() {
	local cam_id="$1" i=0
	signal_camera_holders "$cam_id" TERM
	# Bounded 8s drain while reaping both live workers and legacy r89 ffmpeg lock holders
	while [ "$i" -lt 8 ] && is_flock_held "${LOCK_DIR}/cctv_loop_${cam_id}.lock"; do
		[ "$i" -eq 2 ] && signal_camera_holders "$cam_id" TERM
		[ "$i" -eq 5 ] && signal_camera_holders "$cam_id" KILL
		sleep 1
		i=$((i + 1))
	done
	if is_flock_held "${LOCK_DIR}/cctv_loop_${cam_id}.lock"; then
		logger -t cloud_cam_nvr "WARN stop_single_loop(${cam_id}): camera slot lock still held; preserving trackers"
		return 1
	fi
	release_tmpfs_slot "$cam_id"
	# Preserve stable lockfile inodes; only remove pid, active tracker & hash sidecars AFTER lock release is confirmed
	rm -f "${RUN_DIR}/cctv_loop_${cam_id}.pid" "${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid" "${RUN_DIR}/cctv_ffconcat_${cam_id}.txt" "${RUN_DIR}/cctv_active_${cam_id}.out" "${RUN_DIR}/cctv_loop_url_${cam_id}" 2>/dev/null || true
	return 0
}

_is_valid_unicast_nonlocal_mac() {
	local m="" af="" lm=""
	m=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
	case "$m" in
		[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]) ;;
		*) return 1 ;;
	esac
	[ "$m" = "00:00:00:00:00:00" ] && return 1
	[ "$m" = "ff:ff:ff:ff:ff:ff" ] && return 1
	# Reject IEEE 802 multicast group bit (bit 0 of first octet = odd second hex nibble)
	case "$m" in
		[0-9a-f][13579bdf]:*) return 1 ;;
	esac
	for af in "${CCTV_SYS_NET_DIR:-/sys/class/net}"/*/address; do
		[ -r "$af" ] || continue
		read -r lm < "$af" 2>/dev/null || continue
		lm=$(printf '%s' "$lm" | tr 'A-Z' 'a-z')
		[ -n "$lm" ] && [ "$lm" != "00:00:00:00:00:00" ] && [ "$lm" = "$m" ] && return 1
	done
	return 0
}

_is_lan_camera_ipv4() {
	local cand_ip="${1:-}" lan_ip="${2:-}" lan_mask="${3:-}"
	awk -v cip="$cand_ip" -v lip="$lan_ip" -v lmask="$lan_mask" '
		function ip2u32(ip,    n, p, i, v, u) {
			n = split(ip, p, ".")
			if (n != 4) return -1
			u = 0
			for (i = 1; i <= 4; i++) {
				if (p[i] !~ /^[0-9]+$/) return -1
				v = p[i] + 0
				if (v < 0 || v > 255) return -1
				u = u * 256 + v
			}
			return u
		}
		function cidr2mask(bits,    i, u, b) {
			if (bits < 1 || bits > 32) return -1
			u = 0; b = 2147483648
			for (i = 1; i <= 32; i++) {
				if (i <= bits) u += b
				b = int(b / 2)
			}
			return u
		}
		BEGIN {
			cu = ip2u32(cip)
			if (cu < 0) exit 1
			if (lip != "") {
				slash = index(lip, "/")
				if (slash > 0) {
					if (lmask == "") lmask = substr(lip, slash + 1)
					lip = substr(lip, 1, slash - 1)
				}
				lu = ip2u32(lip)
				if (lu < 0) exit 1
				if (lmask == "") lmask = "255.255.255.0"
				if (lmask ~ /^[0-9]+$/) mu = cidr2mask(lmask + 0)
				else mu = ip2u32(lmask)
				if (mu < 0 || mu >= 4294967295) exit 1
				blk = 4294967296 - mu
				if (blk < 2) exit 1
				tb = blk
				while (tb > 1 && (tb % 2) == 0) tb = int(tb / 2)
				if (tb != 1) exit 1
				cnet = int(cu / blk) * blk
				lnet = int(lu / blk) * blk
				if (cnet != lnet || cu == lu) exit 1
				if (blk > 2 && (cu == lnet || cu == (lnet + blk - 1))) exit 1
				exit 0
			}
			split(cip, o, ".")
			o1 = o[1] + 0; o2 = o[2] + 0; o4 = o[4] + 0
			if (o4 == 0 || o4 == 255) exit 1
			if (o1 == 10) exit 0
			if (o1 == 172 && o2 >= 16 && o2 <= 31) exit 0
			if (o1 == 192 && o2 == 168 && cip != "192.168.1.1") exit 0
			exit 1
		}
	' >/dev/null 2>&1
}

lookup_learned_dhcp_mac_for_cam() {
	local cam_id="${1:-}" cam_ip="${2:-}" cfg_dir="${DOANDUY_UCI_CFG_DIR:-${CCTV_UCI_CONFDIR:-/etc/config}}"
	local snap_f="" rc=0 mac=""
	type doanduy_uci_read_committed >/dev/null 2>&1 || return 0
	snap_f=$(mktemp /tmp/dd_nvr_lmac.XXXXXX 2>/dev/null || true)
	[ -n "$snap_f" ] || return 0
	if [ -n "$cam_id" ]; then
		rc=0
		DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}" DOANDUY_UCI_CFG_DIR="$cfg_dir" doanduy_uci_read_committed cctv_bot "$snap_f" || rc=$?
		if [ "$rc" -eq 0 ]; then
			mac=$(_cam_uci_parse_file "$snap_f" get "${cam_id}.mac" 2>/dev/null | tr 'A-Z' 'a-z' || true)
			if [ -n "$mac" ] && _is_valid_unicast_nonlocal_mac "$mac"; then
				rm -f "$snap_f" 2>/dev/null || true
				printf '%s' "$mac"
				return 0
			fi
		fi
	fi
	if [ -n "$cam_ip" ]; then
		rc=0
		DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}" DOANDUY_UCI_CFG_DIR="$cfg_dir" doanduy_uci_read_committed dhcp "$snap_f" || rc=$?
		if [ "$rc" -eq 0 ]; then
			mac=$(_cam_uci_parse_file "$snap_f" dump 2>/dev/null | awk -F'\t' -v want_ip="$cam_ip" '
				$1 == "S" && $3 == "host" && $4 ~ /^dd_cam_/ { hsec[$2] = $4; next }
				$1 == "O" && ($2 in hsec) {
					if ($5 == "mac") hmac[$2] = tolower($6)
					else if ($5 == "ip") hip[$2] = $6
				}
				END {
					for (idx in hsec) {
						if (hip[idx] == want_ip && hmac[idx] != "") {
							print hmac[idx]
							exit
						}
					}
				}
			' 2>/dev/null || true)
			if [ -n "$mac" ] && _is_valid_unicast_nonlocal_mac "$mac"; then
				rm -f "$snap_f" 2>/dev/null || true
				printf '%s' "$mac"
				return 0
			fi
		fi
	fi
	rm -f "$snap_f" 2>/dev/null || true
	return 0
}

sync_camera_dhcp_leases() {
	local cfg_dir="${DOANDUY_UCI_CFG_DIR:-${CCTV_UCI_CONFDIR:-/etc/config}}"
	local lock_d="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}"
	local mesh_mode=""
	if [ -f "${DOANDUY_MESH_PAUSED_FLAG:-/tmp/doanduy_mesh_node_paused}" ]; then
		return 0
	fi
	mesh_mode=$(cat "${DOANDUY_MESH_SVC_MODE:-/tmp/doanduy_mesh_svc_mode}" 2>/dev/null || true)
	[ "$mesh_mode" = "l2_node" ] && return 0
	type doanduy_uci_tx_commit >/dev/null 2>&1 || return 0
	type doanduy_uci_read_committed >/dev/null 2>&1 || return 0

	local cam_snap="" dhcp_snap="" bot_snap="" net_snap="" dhcp_dump="" cam_dump="" bot_dump="" ops_f=""
	local cam_rc=0 dhcp_rc=0 bot_rc=0 net_rc=0
	cam_uci_snapshot_open || cam_rc=$?
	if [ "$cam_rc" -ne 0 ]; then
		return 0
	fi
	cam_snap="$CAM_UCI_SNAP_FILE"

	dhcp_snap=$(mktemp /tmp/dd_nvr_dhcp.XXXXXX 2>/dev/null || true)
	bot_snap=$(mktemp /tmp/dd_nvr_bot.XXXXXX 2>/dev/null || true)
	net_snap=$(mktemp /tmp/dd_nvr_net.XXXXXX 2>/dev/null || true)
	ops_f=$(mktemp /tmp/dd_nvr_dhcp_ops.XXXXXX 2>/dev/null || true)
	if [ -z "$dhcp_snap" ] || [ -z "$bot_snap" ] || [ -z "$net_snap" ] || [ -z "$ops_f" ]; then
		rm -f "$cam_snap" "$dhcp_snap" "$bot_snap" "$net_snap" "$ops_f" 2>/dev/null || true
		return 1
	fi

	DOANDUY_UCI_LOCK_DIR="$lock_d" DOANDUY_UCI_CFG_DIR="$cfg_dir" doanduy_uci_read_committed dhcp "$dhcp_snap" || dhcp_rc=$?
	if [ "$dhcp_rc" -eq 1 ]; then
		rm -f "$cam_snap" "$dhcp_snap" "$bot_snap" "$net_snap" "$ops_f" 2>/dev/null || true
		return 0
	fi
	[ "$dhcp_rc" -eq 2 ] && : > "$dhcp_snap"

	DOANDUY_UCI_LOCK_DIR="$lock_d" DOANDUY_UCI_CFG_DIR="$cfg_dir" doanduy_uci_read_committed cctv_bot "$bot_snap" || bot_rc=$?
	[ "$bot_rc" -eq 0 ] || : > "$bot_snap"

	local lan_ip="${CCTV_LAN_IP:-}" lan_mask="${CCTV_LAN_NETMASK:-}" dhcp_ignore=""
	DOANDUY_UCI_LOCK_DIR="$lock_d" DOANDUY_UCI_CFG_DIR="$cfg_dir" doanduy_uci_read_committed network "$net_snap" || net_rc=$?
	if [ "$net_rc" -eq 0 ]; then
		local net_dump=""
		net_dump=$(_cam_uci_parse_file "$net_snap" dump 2>/dev/null || true)
		if [ -z "$lan_ip" ]; then
			lan_ip=$(printf '%s\n' "$net_dump" | awk -F'\t' '$1=="O" && $4=="lan" && $5=="ipaddr" && $6 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/ {print $6; exit}')
		fi
		if [ -z "$lan_mask" ]; then
			lan_mask=$(printf '%s\n' "$net_dump" | awk -F'\t' '$1=="O" && $4=="lan" && $5=="netmask" {print $6; exit}')
		fi
	fi
	dhcp_dump=$(_cam_uci_parse_file "$dhcp_snap" dump 2>/dev/null || true)
	dhcp_ignore=$(printf '%s\n' "$dhcp_dump" | awk -F'\t' '$1=="O" && $3=="dhcp" && $4=="lan" && $5=="ignore" {print $6; exit}')
	if [ "$dhcp_ignore" = "1" ]; then
		rm -f "$cam_snap" "$dhcp_snap" "$bot_snap" "$net_snap" "$ops_f" 2>/dev/null || true
		return 0
	fi

	cam_dump=$(_cam_uci_parse_file "$cam_snap" dump 2>/dev/null || true)
	bot_dump=$(_cam_uci_parse_file "$bot_snap" dump 2>/dev/null || true)

	# Build fast index tables of existing foreign static hosts and managed dd_cam_* leases from committed dhcp
	local _us="" fmac_list="" fip_list="" m_recs=""
	_us=$(printf '\037')
	fmac_list=$(printf '%s\n' "$dhcp_dump" | awk -F'\t' '
		$1 == "S" && $3 == "host" { is_h[$2] = 1; is_m[$2] = ($4 ~ /^dd_cam_/) ? 1 : 0; next }
		$1 == "O" && ($2 in is_h) && !is_m[$2] && $5 == "mac" {
			n = split($6, arr, /[ \t]+/)
			for (i = 1; i <= n; i++) if (arr[i] != "") printf "%s\n", tolower(arr[i])
		}
	')
	fip_list=$(printf '%s\n' "$dhcp_dump" | awk -F'\t' '
		$1 == "S" && $3 == "host" { is_h[$2] = 1; is_m[$2] = ($4 ~ /^dd_cam_/) ? 1 : 0; next }
		$1 == "O" && ($2 in is_h) && !is_m[$2] && $5 == "ip" && $6 != "" { print $6 }
	')
	m_recs=$(printf '%s\n' "$dhcp_dump" | awk -F'\t' -v us="$_us" '
		$1 == "S" && $3 == "host" && $4 ~ /^dd_cam_/ { ord[++n] = $2; sec[$2] = $4; next }
		$1 == "O" && ($2 in sec) {
			if ($5 == "mac") hmac[$2] = tolower($6)
			else if ($5 == "ip") hip[$2] = $6
			else if ($5 == "name") hname[$2] = $6
			else if ($5 == "leasetime") hlease[$2] = $6
		}
		END {
			for (i = 1; i <= n; i++) {
				idx = ord[i]
				printf "%s%s%s%s%s%s%s%s%s\n", sec[idx], us, hmac[idx], us, hip[idx], us, hname[idx], us, hlease[idx]
			}
		}
	')

	local cam_rows="" cfg_macs="" cfg_ips="" want_recs="" seen_secs="" seen_ips=""
	cam_rows=$(printf '%s\n' "$cam_dump" | awk -F'\t' -v us="$_us" '
		$1 == "S" && $3 == "camera" && $4 != "" { ord[++n] = $4; en[$4] = "1"; next }
		$1 == "O" && $3 == "camera" && $4 != "" {
			if ($5 == "enabled") en[$4] = $6
			else if ($5 == "ip") cip[$4] = $6
			else if ($5 == "port") cport[$4] = $6
			else if ($5 == "mac") cmac[$4] = tolower($6)
			else if ($5 == "mac_cleared") cmc[$4] = $6
			else if ($5 == "rtsp_url") crtsp[$4] = $6
		}
		END {
			for (i = 1; i <= n; i++) {
				s = ord[i]
				printf "%s%s%s%s%s%s%s%s%s%s%s%s%s\n", s, us, en[s], us, cip[s], us, cport[s], us, cmac[s], us, cmc[s], us, crtsp[s]
			}
		}
	')

	local s="" c_en="" c_ip="" c_port="" c_mac="" c_mc="" c_rtsp="" ep="" ep_h="" ep_p="" mac12="" sec_id="" dns_slug="" dns_name="" b_mac=""
	while IFS="$_us" read -r s c_en c_ip c_port c_mac c_mc c_rtsp; do
		[ -n "$s" ] || continue
		ep=""
		if [ -n "$c_rtsp" ]; then
			ep=$(parse_rtsp_endpoint "$c_rtsp" 2>/dev/null || true)
		fi
		ep_h=$(printf '%s' "$ep" | awk '{print $1}')
		ep_p=$(printf '%s' "$ep" | awk '{print $2}')
		[ -z "$c_ip" ] && c_ip="$ep_h"
		c_ip="${c_ip#[}"; c_ip="${c_ip%]}"
		[ -z "$c_port" ] && c_port="$ep_p"
		case "$c_port" in ''|*[!0-9]*) c_port="554" ;; esac
		[ -n "$c_ip" ] && cfg_ips="${cfg_ips}${c_ip}
"
		[ -n "$c_mac" ] && cfg_macs="${cfg_macs}${c_mac}
"
		[ "$c_en" = "0" ] && continue
		[ -n "$c_ip" ] || continue
		_is_lan_camera_ipv4 "$c_ip" "$lan_ip" "$lan_mask" || continue

		if [ -z "$c_mac" ] && [ "$c_mc" != "1" ]; then
			b_mac=$(printf '%s\n' "$bot_dump" | awk -F'\t' -v cs="$s" '$1=="O" && $4==cs && $5=="mac" {print tolower($6); exit}')
			c_mac="$b_mac"
		fi
		if [ -z "$c_mac" ]; then
			# Require live RTSP TCP port acceptance before trusting ARP/lease MAC so non-camera hosts cannot be pinned!
			if probe_rtsp_tcp "$c_ip" "$c_port" >/dev/null 2>&1; then
				c_mac=$(lookup_mac_for_ip "$c_ip" | tr 'A-Z' 'a-z')
			fi
		fi
		if [ -z "$c_mac" ]; then
			c_mac=$(printf '%s\n' "$m_recs" | awk -F"$_us" -v wip="$c_ip" '$3==wip && $2!="" {print $2; exit}')
		fi
		c_mac=$(printf '%s' "$c_mac" | tr 'A-Z' 'a-z')
		_is_valid_unicast_nonlocal_mac "$c_mac" || continue
		cfg_macs="${cfg_macs}${c_mac}
"

		# Never overwrite user-defined static hosts matching either MAC or IP
		if printf '%s\n' "$fmac_list" | grep -Fqx "$c_mac" 2>/dev/null; then
			continue
		fi
		if printf '%s\n' "$fip_list" | grep -Fqx "$c_ip" 2>/dev/null; then
			logger -t cloud_cam_nvr "WARN sync_camera_dhcp_leases: skipping ${s} (${c_ip}) due to foreign static DHCP host conflict"
			continue
		fi

		mac12=$(printf '%s' "$c_mac" | tr -d ':')
		sec_id="dd_cam_${mac12}"
		case "$seen_secs" in
			*"|${sec_id}|"*) continue ;;
		esac
		case "$seen_ips" in
			*"|${c_ip}|"*)
				logger -t cloud_cam_nvr "WARN sync_camera_dhcp_leases: duplicate IP ${c_ip} on distinct MAC ${c_mac}; skipping ${s}"
				continue
				;;
		esac
		seen_secs="${seen_secs}|${sec_id}|"
		seen_ips="${seen_ips}|${c_ip}|"

		dns_slug=$(printf '%s' "$s" | tr 'A-Z_' 'a-z-' | tr -cd 'a-z0-9-' | sed 's/-\+/-/g; s/^-//; s/-$//' | cut -c1-40)
		[ -n "$dns_slug" ] || dns_slug="$mac12"
		dns_name="dd-cam-${dns_slug}"
		want_recs="${want_recs}${sec_id}${_us}${c_mac}${_us}${c_ip}${_us}${dns_name}${_us}infinite
"
	done <<EOF_CR
$cam_rows
EOF_CR

	: > "$ops_f"
	local w_sec="" w_mac="" w_ip="" w_name="" w_lease="" cur_line="" cur_mac="" cur_ip="" cur_name="" cur_lease=""
	while IFS="$_us" read -r w_sec w_mac w_ip w_name w_lease; do
		[ -n "$w_sec" ] || continue
		cur_line=$(printf '%s\n' "$m_recs" | awk -F"$_us" -v ws="$w_sec" '$1==ws {print; exit}')
		if [ -z "$cur_line" ]; then
			printf 'set %s=host\nset %s.name=%s\nset %s.mac=%s\nset %s.ip=%s\nset %s.leasetime=%s\n' \
				"$w_sec" "$w_sec" "$w_name" "$w_sec" "$w_mac" "$w_sec" "$w_ip" "$w_sec" "$w_lease" >> "$ops_f"
		else
			cur_mac=$(printf '%s' "$cur_line" | awk -F"$_us" '{print $2}')
			cur_ip=$(printf '%s' "$cur_line" | awk -F"$_us" '{print $3}')
			cur_name=$(printf '%s' "$cur_line" | awk -F"$_us" '{print $4}')
			cur_lease=$(printf '%s' "$cur_line" | awk -F"$_us" '{print $5}')
			if [ "$cur_mac" != "$w_mac" ] || [ "$cur_ip" != "$w_ip" ] || [ "$cur_name" != "$w_name" ] || [ "$cur_lease" != "$w_lease" ]; then
				[ "$cur_name" != "$w_name" ] && printf 'set %s.name=%s\n' "$w_sec" "$w_name" >> "$ops_f"
				[ "$cur_mac" != "$w_mac" ] && printf 'set %s.mac=%s\n' "$w_sec" "$w_mac" >> "$ops_f"
				[ "$cur_ip" != "$w_ip" ] && printf 'set %s.ip=%s\n' "$w_sec" "$w_ip" >> "$ops_f"
				[ "$cur_lease" != "$w_lease" ] && printf 'set %s.leasetime=%s\n' "$w_sec" "$w_lease" >> "$ops_f"
			fi
		fi
	done <<EOF_WR
$want_recs
EOF_WR

	# Prune stale dd_cam_* leases ONLY when deleted from /etc/config/camera OR overtaken by foreign host / new active hardware at that IP
	local e_sec="" e_mac="" e_ip="" e_name="" e_lease=""
	while IFS="$_us" read -r e_sec e_mac e_ip e_name e_lease; do
		[ -n "$e_sec" ] || continue
		case "$seen_secs" in
			*"|${e_sec}|"*) continue ;;
		esac
		if printf '%s\n' "$fmac_list" | grep -Fqx "$e_mac" 2>/dev/null; then
			printf 'delete %s\n' "$e_sec" >> "$ops_f"
			continue
		fi
		case "$seen_ips" in
			*"|${e_ip}|"*)
				printf 'delete %s\n' "$e_sec" >> "$ops_f"
				continue
				;;
		esac
		if { [ -n "$e_mac" ] && printf '%s\n' "$cfg_macs" | grep -Fqx "$e_mac" 2>/dev/null; } || \
		   { [ -n "$e_ip" ] && printf '%s\n' "$cfg_ips" | grep -Fqx "$e_ip" 2>/dev/null; }; then
			continue
		fi
		printf 'delete %s\n' "$e_sec" >> "$ops_f"
	done <<EOF_MR_DHCP
$m_recs
EOF_MR_DHCP

	# Zero-op fast path: zero flash writes, zero dnsmasq reloads!
	if [ ! -s "$ops_f" ]; then
		rm -f "$cam_snap" "$dhcp_snap" "$bot_snap" "$net_snap" "$ops_f" 2>/dev/null || true
		return 0
	fi

	local tx_rc=0
	DOANDUY_UCI_ALLOW_CREATE=1 DOANDUY_UCI_LOCK_DIR="$lock_d" doanduy_uci_tx_commit dhcp "$ops_f" || tx_rc=$?
	rm -f "$cam_snap" "$dhcp_snap" "$bot_snap" "$net_snap" "$ops_f" 2>/dev/null || true
	if [ "$tx_rc" -ne 0 ] && [ "$tx_rc" -ne 3 ]; then
		logger -t cloud_cam_nvr "WARN sync_camera_dhcp_leases: doanduy_uci_tx_commit dhcp failed (rc=${tx_rc})"
		return 1
	fi

	local dnsmasq_init="${CCTV_DNSMASQ_INIT:-/etc/init.d/dnsmasq}"
	local dm_lock="${lock_d}/doanduy_dnsmasq.lock"
	(
		{ command exec 6>&- 7>&- 8>&-; } 2>/dev/null || true
		if [ -f "${DOANDUY_MESH_PAUSED_FLAG:-/tmp/doanduy_mesh_node_paused}" ] || \
		   [ "$(cat "${DOANDUY_MESH_SVC_MODE:-/tmp/doanduy_mesh_svc_mode}" 2>/dev/null || true)" = "l2_node" ]; then
			exit 0
		fi
		if command -v flock >/dev/null 2>&1; then
			flock -x 9 2>/dev/null || true
		fi
		[ -x "$dnsmasq_init" ] && "$dnsmasq_init" reload >/dev/null 2>&1 || true
	) 9>"$dm_lock"
	logger -t cloud_cam_nvr "Synced static DHCP camera leases (infinite) and reloaded dnsmasq"
	return 0
}

start_daemon_locked() {
	local _fw_try=0
	if ! ensure_ffmpeg && [ -z "${CCTV_FFMPEG_BIN:-}" ]; then
		while [ "$_fw_try" -lt 12 ]; do
			sleep 2
			ensure_ffmpeg && break
			_fw_try=$((_fw_try + 1))
		done
	fi
	ensure_ffmpeg || {
		logger -t cloud_cam_nvr "ffmpeg not present; NVR daemon skipped."
		return 0
	}
	mkdir -p "$LOCK_DIR" "$RUN_DIR"
	ensure_clip_lock_dir >/dev/null 2>&1 || true
	sweep_legacy_and_stale_clip_locks
	ensure_cache_dir_safe "$CACHE_DIR" || { CACHE_DIR="/tmp/cctv_cache"; mkdir -p "$CACHE_DIR"; }
	record_cache_root "$CACHE_DIR"
	set_camera_record_247_atomic 1 0 || return 1
	sync_camera_dhcp_leases || true
	local started=0 s="" en="" rec=""
	for s in $(cam_uci_list_cams); do
		en=$(cam_uci_get "$s" enabled || echo "0")
		rec=$(cam_uci_get "$s" record_247 || echo "1")
		if [ "$en" = "1" ] && [ "$rec" != "0" ]; then
			is_worker_running "$s" || "$SELF_BIN" loop "$s" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			started=$((started + 1))
		fi
	done
	if [ "$started" -gt 0 ]; then
		is_master_running || "$SELF_BIN" master </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
		"${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" start >/dev/null 2>&1 6>&- 7>&- 8>&- || true
		logger -t cloud_cam_nvr "24/7 NVR Recording Engine activated (${started} cameras)"
	fi
	echo "{\"status\":\"ok\",\"record_247\":1,\"active\":${started}}"
}

start_daemon() {
	with_control_lock wait start_daemon_locked
}

reload_daemon_locked() {
	ensure_ffmpeg || return 0
	mkdir -p "$LOCK_DIR" "$RUN_DIR"
	ensure_clip_lock_dir >/dev/null 2>&1 || true
	sweep_legacy_and_stale_clip_locks
	ensure_cache_dir_safe "$CACHE_DIR" || { CACHE_DIR="/tmp/cctv_cache"; mkdir -p "$CACHE_DIR"; }
	record_cache_root "$CACHE_DIR"
	sync_camera_dhcp_leases || true
	local global_rec="" s="" en="" rec="" r_url="" old_url="" cid="" active_cnt=0 pidf="" reload_rc=0
	# Preserve explicit NVR stopped state AND unset record_247 (keep_uci=1!) so empty-camera reload NEVER stamps record_247=0 over an unset default!
	if ! global_rec=$(cam_uci_get settings record_247 2>/dev/null); then
		logger -t cloud_cam_nvr "WARN reload_daemon: failed reading camera.settings.record_247 — preserving workers"
		return 1
	fi
	if [ "$global_rec" != "1" ]; then
		stop_daemon_locked 1
		return $?
	fi

	# Stop loops that were removed, disabled, or changed RTSP URL (propagate any stop failure, and preserve worker on transient UCI read failure!)
	local _en_rc=0 _rec_rc=0 _url_rc=0 _cams=""
	for pidf in "${RUN_DIR}"/cctv_loop_*.pid; do
		[ -f "$pidf" ] || continue
		cid="${pidf#${RUN_DIR}/cctv_loop_}"
		cid="${cid%.pid}"
		_en_rc=0; _rec_rc=0; _url_rc=0
		en=$(cam_uci_get "$cid" enabled) || _en_rc=$?
		rec=$(cam_uci_get "$cid" record_247) || _rec_rc=$?
		r_url=$(cam_uci_get "$cid" rtsp_url) || _url_rc=$?
		if [ "$_en_rc" -eq 1 ] || [ "$_rec_rc" -eq 1 ] || [ "$_url_rc" -eq 1 ]; then
			logger -t cloud_cam_nvr "WARN reload_daemon: transient UCI read error for ${cid}; preserving running worker"
			reload_rc=1
			continue
		fi
		[ "$_en_rc" -ne 0 ] && en="0"
		[ "$_rec_rc" -ne 0 ] && rec="1"
		[ "$_url_rc" -ne 0 ] && r_url=""
		local new_hash=""
		[ -n "$r_url" ] && new_hash=$(printf '%s\n' "$r_url" | md5sum | awk '{print $1}')
		old_url=""
		[ -f "${RUN_DIR}/cctv_loop_url_${cid}" ] && [ ! -L "${RUN_DIR}/cctv_loop_url_${cid}" ] && old_url=$(cat "${RUN_DIR}/cctv_loop_url_${cid}" 2>/dev/null || echo "")
		if [ "$en" != "1" ] || [ "$rec" = "0" ] || [ -z "$r_url" ] || { [ -n "$old_url" ] && [ "$old_url" != "$new_hash" ]; }; then
			if ! stop_single_loop "$cid"; then
				reload_rc=1
			fi
		fi
	done

	# Start any newly enabled or crashed camera loops without disturbing unaffected cameras
	if _cams=$(cam_uci_list_cams); then
		for s in $_cams; do
			_en_rc=0; _rec_rc=0
			en=$(cam_uci_get "$s" enabled) || _en_rc=$?
			rec=$(cam_uci_get "$s" record_247) || _rec_rc=$?
			if [ "$_en_rc" -eq 1 ] || [ "$_rec_rc" -eq 1 ]; then
				reload_rc=1
				continue
			fi
			[ "$_en_rc" -ne 0 ] && en="0"
			[ "$_rec_rc" -ne 0 ] && rec="1"
			if [ "$en" = "1" ] && [ "$rec" != "0" ]; then
				active_cnt=$((active_cnt + 1))
				if ! is_worker_running "$s"; then
					"$SELF_BIN" loop "$s" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
				fi
			fi
		done
	else
		reload_rc=1
	fi

	if [ "$active_cnt" -gt 0 ]; then
		is_master_running || "$SELF_BIN" master </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
	fi
	logger -t cloud_cam_nvr "Non-disruptive NVR reload complete (active cameras: ${active_cnt}, rc=${reload_rc})"
	return "$reload_rc"
}

reload_daemon() {
	with_control_lock wait reload_daemon_locked
}

stop_daemon_locked() {
	local keep_uci="${1:-0}"
	local mpid="" mst="" pidf="" lk="" cid="" all_cids="" stop_rc=0 i=0 still_held=0
	if [ "$keep_uci" != "1" ]; then
		if ! set_camera_record_247_atomic 0 1; then
			logger -t cloud_cam_nvr "ERROR stop_daemon: failed to persist camera.settings.record_247=0"
			stop_rc=1
		fi
	fi
	if [ -f "$PID_FILE" ]; then
		read -r mpid mst < "$PID_FILE" 2>/dev/null || true
		[ -n "$mpid" ] && stop_verified_pid_graceful "$mpid" "$mst" "cloud_cam_recorder_daemon\.sh.*master" 3
	fi
	for pidf in "${RUN_DIR}"/cctv_loop_*.pid; do
		[ -f "$pidf" ] || continue
		cid="${pidf#${RUN_DIR}/cctv_loop_}"
		cid="${cid%.pid}"
		case " $all_cids " in *" $cid "*) ;; *) all_cids="${all_cids}${all_cids:+ }${cid}" ;; esac
	done
	for lk in "${LOCK_DIR}"/cctv_loop_*.lock; do
		[ -e "$lk" ] || continue
		cid="${lk#${LOCK_DIR}/cctv_loop_}"
		cid="${cid%.lock}"
		case " $all_cids " in *" $cid "*) ;; *) all_cids="${all_cids}${all_cids:+ }${cid}" ;; esac
	done
	# Parallel signal & ONE shared bounded 8s drain deadline across ALL cameras (incl. legacy r89 ffmpeg lock holders!)
	for cid in $all_cids; do
		signal_camera_holders "$cid" TERM
	done
	while [ "$i" -lt 8 ]; do
		still_held=0
		for cid in $all_cids; do
			if is_flock_held "${LOCK_DIR}/cctv_loop_${cid}.lock"; then
				still_held=1
				[ "$i" -eq 2 ] && signal_camera_holders "$cid" TERM
				[ "$i" -eq 5 ] && signal_camera_holders "$cid" KILL
			fi
		done
		[ "$still_held" -eq 0 ] && break
		sleep 1
		i=$((i + 1))
	done
	for cid in $all_cids; do
		if is_flock_held "${LOCK_DIR}/cctv_loop_${cid}.lock"; then
			logger -t cloud_cam_nvr "WARN stop_daemon(${cid}): camera slot lock still held; preserving trackers"
			stop_rc=1
		else
			release_tmpfs_slot "$cid"
			rm -f "${RUN_DIR}/cctv_loop_${cid}.pid" "${RUN_DIR}/cctv_ffmpeg_${cid}.pid" "${RUN_DIR}/cctv_ffconcat_${cid}.txt" "${RUN_DIR}/cctv_active_${cid}.out" "${RUN_DIR}/cctv_loop_url_${cid}" 2>/dev/null || true
		fi
	done
	if [ "$stop_rc" -eq 0 ]; then
		# Preserve stable lockfile inodes in $LOCK_DIR! Remove trackers ONLY when every worker lock released cleanly.
		rm -f "${RUN_DIR}"/cctv_tmpfs_res/*.res "$PID_FILE" 2>/dev/null || true
		sweep_orphan_parts
		logger -t cloud_cam_nvr "24/7 NVR Recording Engine stopped"
		return 0
	fi
	rm -f "$PID_FILE" 2>/dev/null || true
	logger -t cloud_cam_nvr "WARN 24/7 NVR stop incomplete (one or more camera slot locks still held; trackers preserved)"
	return 1
}

stop_daemon() {
	with_control_lock wait stop_daemon_locked
}

stop_service_daemon() {
	with_control_lock wait stop_daemon_locked 1
}

service_start_locked() {
	if should_run_nvr_auto; then
		start_daemon_locked
		return $?
	fi
	logger -t cloud_cam_nvr "service_start: user_paused or no active cameras; staying stopped"
	return 0
}

service_start_daemon() {
	with_control_lock wait service_start_locked
}

kill_stalled_ffmpeg_locked() {
	local stale_sec="${CCTV_STALE_PART_SEC:-120}" pidf="" cid="" fpid="" fst="" act_out="" act_p="" chk_f="" now_ts=0 mt=0 age=0 _c=""
	case "$stale_sec" in ''|*[!0-9]*) stale_sec=120 ;; esac
	[ "$stale_sec" -gt 0 ] || return 0
	now_ts=$(date +%s 2>/dev/null || echo 0)
	case "$now_ts" in ''|*[!0-9]*) now_ts=0 ;; esac
	[ "$now_ts" -gt 0 ] || return 0
	for pidf in "${RUN_DIR}"/cctv_ffmpeg_*.pid; do
		[ -f "$pidf" ] || continue
		cid="${pidf#${RUN_DIR}/cctv_ffmpeg_}"
		cid="${cid%.pid}"
		read -r fpid fst < "$pidf" 2>/dev/null || continue
		pid_matches_identity "$fpid" "$fst" "" || continue
		act_out="${RUN_DIR}/cctv_active_${cid}.out"
		act_p=""
		[ -f "$act_out" ] && [ ! -L "$act_out" ] && act_p=$(head -n 1 "$act_out" 2>/dev/null || true)
		chk_f=""
		if [ -n "$act_p" ] && [ -e "$act_p" ] && [ ! -L "$act_p" ]; then
			chk_f="$act_p"
		elif [ -f "$act_out" ]; then
			chk_f="$act_out"
		fi
		[ -n "$chk_f" ] || continue
		mt=$(stat -c '%Y' "$chk_f" 2>/dev/null || date -r "$chk_f" '+%s' 2>/dev/null || echo 0)
		case "$mt" in ''|*[!0-9]*) mt=0 ;; esac
		[ "$mt" -gt 0 ] || continue
		age=$(( now_ts - mt ))
		if [ "$age" -gt "$stale_sec" ]; then
			logger -t cloud_cam_nvr "⚠️ Stalled ffmpeg detected for ${cid} (no growth for ${age}s > ${stale_sec}s); restarting recorder PID ${fpid}"
			kill -TERM -- "-${fpid}" 2>/dev/null || true
			kill -TERM "$fpid" 2>/dev/null || true
			for _c in $(pgrep -P "$fpid" 2>/dev/null || true); do
				kill -TERM "$_c" 2>/dev/null || true
			done
		fi
	done
}

watchdog_tick_locked() {
	ensure_ffmpeg || return 0
	mkdir -p "$LOCK_DIR" "$RUN_DIR" 2>/dev/null || true
	sync_camera_dhcp_leases || true
	local _up="" _gr=""
	_up=$(cam_uci_get settings user_paused 2>/dev/null || echo "0")
	[ "$_up" = "1" ] && return 0
	_gr=$(cam_uci_get settings record_247 2>/dev/null || true)
	if [ "$_gr" != "1" ]; then
		if has_active_enabled_camera; then
			logger -t cloud_cam_nvr "Watchdog auto-healing camera.settings.record_247=1 after unpaused stop"
			start_daemon_locked
			return $?
		fi
		return 0
	fi
	CACHE_DIR=$(get_cache_dir)
	ensure_cache_dir_safe "$CACHE_DIR" || { CACHE_DIR="/tmp/cctv_cache"; mkdir -p "$CACHE_DIR"; }
	record_cache_root "$CACHE_DIR"
	kill_stalled_ffmpeg_locked
	reconcile_workers_locked || true
	if has_active_enabled_camera && ! is_master_running; then
		logger -t cloud_cam_nvr "⚠️ Watchdog respawning dead master NVR loop"
		"$SELF_BIN" master </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
	fi
	trigger_pending_uploads "$MAX_CONCURRENT_UPLOADS" || true
	return 0
}

watchdog_tick() {
	with_control_lock try watchdog_tick_locked
}

restart_daemon() {
	mkdir -p "$LOCK_DIR" "$RUN_DIR" 2>/dev/null || true
	(
		_rl_i=0
		while ! flock -x -n 6 2>/dev/null; do
			_rl_i=$((_rl_i + 1))
			[ "$_rl_i" -ge 30 ] && exit 1
			sleep 1
		done
		if ! stop_daemon_locked 1; then
			logger -t cloud_cam_nvr "ERR restart_daemon aborted: stop_daemon_locked failed (camera locks still held)"
			exit 1
		fi
		sleep 1
		if should_run_nvr_auto; then
			start_daemon_locked
		else
			logger -t cloud_cam_nvr "restart_daemon: user_paused=1 or no active cameras; staying stopped"
			exit 0
		fi
	) 6>"${LOCK_DIR}/cctv_control.lock"
}

status_daemon() {
	local running=0
	is_running && running=1
	echo "{\"status\":\"ok\",\"running\":$running}"
}

case "$1" in
	loop) run_camera_loop "$2" ;;
	master) master_loop ;;
	resolve_ip) resolve_cam_ip "$2" ;;
	sweep_orphans) sweep_orphan_parts ;;
	reconcile) reconcile_workers ;;
	start) start_daemon ;;
	service_start) service_start_daemon ;;
	sync_dhcp) with_control_lock wait sync_camera_dhcp_leases ;;
	watchdog_tick) watchdog_tick ;;
	reload) reload_daemon ;;
	stop) stop_daemon ;;
	stop_service) stop_service_daemon ;;
	restart) restart_daemon ;;
	status) status_daemon ;;
	*) echo "Usage: $0 {start|reload|stop|stop_service|restart|status|loop|master}"; exit 1 ;;
esac
