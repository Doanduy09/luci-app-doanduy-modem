#!/bin/sh
# DOANDUY eMMC/Cache-Backed 24/7 Segmented NVR Recorder Daemon v8.5 (45MB cap -> Telegram + NAS)
export PATH="${CCTV_PATH_PREFIX:+${CCTV_PATH_PREFIX}:}/usr/sbin:/usr/bin:/sbin:/bin"
RUN_DIR="${CCTV_RUN_DIR:-/var/run}"
LOCK_DIR="${CCTV_LOCK_DIR:-/var/lock}"
PID_FILE="${CCTV_PID_FILE:-${RUN_DIR}/cloud_cam_recorder.pid}"
VAULT_MULTI_FILE="${VAULT_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}"
DOANDUY_VAULT_BIN="${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}"
SELF_BIN="${CCTV_SELF_BIN:-/usr/bin/cloud_cam_recorder_daemon.sh}"
FFMPEG_BIN="${CCTV_FFMPEG_BIN:-/usr/bin/ffmpeg}"
DHCP_LEASES="${CCTV_DHCP_LEASES:-/tmp/dhcp.leases}"
ARP_FILE="${CCTV_ARP_FILE:-/proc/net/arp}"
MAX_CONCURRENT_UPLOADS="${CCTV_MAX_CONCURRENT:-2}"

read_vault_rev() {
	local rv="1"
	if [ -f "$VAULT_MULTI_FILE" ]; then
		rv=$(jsonfilter -i "$VAULT_MULTI_FILE" -e '$.revision' 2>/dev/null | tr -cd '0-9')
	fi
	printf '%s' "${rv:-1}"
}

# Route ALL recorder camera writebacks through ONE durable, 2-phase journaled Vault transaction!
commit_recorder_cam_update() {
	local cam_id="$1" orig_rev="$2" orig_ip="$3" orig_rtsp="$4" new_ip="$5" new_rtsp="$6" clear_auto="${7:-0}" orig_auto="${8:-}"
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
	if [ ! -x "$FFMPEG_BIN" ] && [ "$FFMPEG_BIN" = "/usr/bin/ffmpeg" ] && [ -x /mnt/mmcblk0p27/bin/ffmpeg ] && [ ! -L /mnt/mmcblk0p27/bin/ffmpeg ]; then
		local _ow _perm
		_ow=$(stat -c '%u' /mnt/mmcblk0p27/bin/ffmpeg 2>/dev/null || echo "")
		_perm=$(stat -c '%a' /mnt/mmcblk0p27/bin/ffmpeg 2>/dev/null || echo "")
		case "${_ow}:${_perm}" in
			0:755|0:750|0:700|0:555|0:500)
				ln -sf /mnt/mmcblk0p27/bin/ffmpeg /usr/bin/ffmpeg 2>/dev/null
				;;
		esac
	fi
	[ -x "$FFMPEG_BIN" ] || command -v ffmpeg >/dev/null 2>&1
}

is_mounted_rw_mnt() {
	local p="$1" rp="" best_m=""
	case "$p" in
		*..*|/mnt/mmcblk0p20|/mnt/mmcblk0p20/*) return 1 ;;
		/mnt/*)
			if [ -e "$p" ]; then
				rp=$(readlink -f "$p" 2>/dev/null || printf '%s' "$p")
			else
				local par
				par=$(dirname "$p")
				rp=$(readlink -f "$par" 2>/dev/null || printf '%s' "$p")
			fi
			case "$rp" in
				/mnt/*) ;;
				*) return 1 ;;
			esac
			# Longest matching mountpoint prefix in /proc/mounts must be /mnt/* and read-write
			awk -v target="$rp" '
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
					if (best_mp ~ /^\/mnt\// && best_mp != "/mnt/mmcblk0p20" && best_fs != "squashfs" && best_fs != "romfs" && best_opt !~ /(^|,)ro(,|$)/) exit 0
					exit 1
				}
			' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null
			return $?
			;;
		*) return 1 ;;
	esac
}

get_cache_dir() {
	local cfg_dir="" mnt_best="" mnt_p="" avail_kb=0 best_kb=0
	cfg_dir=$(uci -q get camera.settings.cache_dir 2>/dev/null || echo "")
	if [ -n "$cfg_dir" ]; then
		case "$cfg_dir" in
			/mnt/*)
				if is_mounted_rw_mnt "$cfg_dir"; then
					echo "$cfg_dir"
					return 0
				fi
				;;
			/tmp/*)
				echo "$cfg_dir"
				return 0
				;;
		esac
	fi
	if is_mounted_rw_mnt "/mnt/mmcblk0p27/cctv_cache"; then
		echo "/mnt/mmcblk0p27/cctv_cache"
		return 0
	fi
	for mnt_p in $(awk '$2 ~ /^\/mnt\/[^\/]+$/ && $2 != "/mnt/mmcblk0p20" && $3 != "squashfs" && $3 != "romfs" && $4 !~ /(^|,)ro(,|$)/ {print $2}' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null); do
		[ -d "$mnt_p" ] || continue
		avail_kb=$(df -Pk "$mnt_p" 2>/dev/null | awk 'NR==2{print $4}')
		case "$avail_kb" in ''|*[!0-9]*) avail_kb=0 ;; esac
		if [ "$avail_kb" -ge 102400 ] && [ "$avail_kb" -gt "$best_kb" ]; then
			best_kb="$avail_kb"
			mnt_best="$mnt_p"
		fi
	done
	if [ -n "$mnt_best" ]; then
		echo "${mnt_best}/cctv_cache"
	else
		echo "/tmp/cctv_cache"
	fi
}

get_cache_cap_mb() {
	local dir="$1" mem_mb=0 cap_mb=1024
	case "$dir" in
		/mnt/*)
			cap_mb=$(uci -q get camera.settings.cache_max_mb 2>/dev/null || echo "1024")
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
	active_cams=$(uci show camera 2>/dev/null | grep -c '=camera$' || true)
	active_cams=$(printf '%s' "$active_cams" | head -n 1 | tr -cd '0-9')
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

record_cache_root() {
	local root="$1" rf="${RUN_DIR}/cctv_known_roots"
	[ -n "$root" ] || return 0
	mkdir -p "$RUN_DIR" 2>/dev/null || true
	if [ ! -f "$rf" ] || ! grep -Fqx "$root" "$rf" 2>/dev/null; then
		printf '%s\n' "$root" >> "$rf" 2>/dev/null || true
	fi
}

list_known_cache_roots() {
	{
		[ -n "${CACHE_DIR:-}" ] && printf '%s\n' "$CACHE_DIR"
		printf '%s\n' "/tmp/cctv_cache"
		printf '%s\n' "/mnt/mmcblk0p27/cctv_cache"
		[ -f "${RUN_DIR}/cctv_known_roots" ] && cat "${RUN_DIR}/cctv_known_roots" 2>/dev/null || true
		awk '$2 ~ /^\/mnt\/[^\/]+$/ && $2 != "/mnt/mmcblk0p20" && $3 != "squashfs" && $3 != "romfs" && $4 !~ /(^|,)ro(,|$)/ {print $2 "/cctv_cache"}' "${CCTV_PROC_MOUNTS:-/proc/mounts}" 2>/dev/null || true
	} | awk 'NF && !seen[$0]++'
}

sweep_orphan_parts() {
	local part_list="" root="" open_list="" active_f="" cid="" lpid="" active_p="" pf="" rp=""
	for root in $(list_known_cache_roots); do
		[ -d "$root" ] || continue
		part_list="${part_list}$(find "$root" -type f -name "Clip_*.mkv.part" 2>/dev/null || true)
"
	done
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

clip_lock_for_key() {
	local k="$1" b=""
	b=$(printf '%s' "$k" | cut -c1-2 | tr 'A-F' 'a-f')
	case "$b" in [0-9a-f][0-9a-f]) ;; *) b="00" ;; esac
	printf '%s/cctv_clip_b_%s.lock' "$LOCK_DIR" "$b"
}

is_clip_claimed() {
	local clip="$1" ckey="" clock=""
	ckey=$(clip_key_for_path "$clip")
	[ -n "$ckey" ] || return 1
	clock=$(clip_lock_for_key "$ckey")
	[ -f "$clock" ] || return 1
	( flock -x -n 9 2>/dev/null ) 9>"$clock" && return 1 || return 0
}

delete_clip_if_unclaimed() {
	local clip="$1" ckey="" clock=""
	[ -e "$clip" ] || return 1
	mkdir -p "$LOCK_DIR" 2>/dev/null || true
	ckey=$(clip_key_for_path "$clip")
	[ -n "$ckey" ] || return 1
	clock=$(clip_lock_for_key "$ckey")
	(
		flock -x -n 9 2>/dev/null || exit 75
		[ -e "$clip" ] || exit 1
		rm -f "$clip" "/tmp/.cctv_nas_done_${ckey}" "/tmp/.cctv_tg_done_${ckey}" "/tmp/.nvr_retry_${ckey}" 2>/dev/null || true
		exit 0
	) 9>"$clock"
}

trigger_pending_uploads() {
	local max_spawn="${1:-$MAX_CONCURRENT_UPLOADS}" spawned=0 active_disp=0 root="" clip="" cid="" ckey="" rcnt=0
	active_disp=$(pgrep -f "cctv_bot_daemon\.sh dispatch_video" 2>/dev/null | wc -l | tr -dc '0-9')
	[ -n "$active_disp" ] || active_disp=0
	if [ "$active_disp" -ge "$max_spawn" ]; then
		return 0
	fi
	for root in $(list_known_cache_roots); do
		[ -d "$root" ] || continue
		for clip in $(find "$root" -mindepth 2 -maxdepth 2 -type f -name "Clip_*.mkv" -mmin +1 2>/dev/null | sort); do
			[ -f "$clip" ] || continue
			[ $(( active_disp + spawned )) -ge "$max_spawn" ] && return 0
			is_clip_claimed "$clip" && continue
			ckey=$(clip_key_for_path "$clip")
			rcnt=$(cat "/tmp/.nvr_retry_${ckey}" 2>/dev/null || echo 0)
			case "$rcnt" in ''|*[!0-9]*) rcnt=0 ;; esac
			[ "$rcnt" -ge 3 ] && continue
			cid=$(basename "$(dirname "$clip")")
			[ -n "$cid" ] || continue
			logger -t cloud_cam_nvr "🔁 Queuing async retry (${cid}, attempt $((rcnt + 1))/3): ${clip}"
			(
				_drc=0
				"${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" dispatch_video "$cid" "$clip" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- || _drc=$?
				if [ "$_drc" -eq 0 ]; then
					rm -f "/tmp/.nvr_retry_${ckey}" 2>/dev/null || true
				elif [ "$_drc" -ne 75 ]; then
					echo $((rcnt + 1)) > "/tmp/.nvr_retry_${ckey}"
				fi
			) </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			spawned=$((spawned + 1))
		done
	done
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
	local cam_id="$1" pidf="${RUN_DIR}/cctv_loop_${cam_id}.pid" p="" st=""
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

	local orig_rev orig_ip orig_rtsp orig_auto
	orig_rev=$(read_vault_rev)
	orig_ip=$(uci -q get "camera.${cam_id}.ip" || echo "")
	orig_rtsp=$(uci -q get "camera.${cam_id}.rtsp_url" || echo "")
	orig_auto=$(uci -q get "camera.${cam_id}.auto_rtsp" || echo "0")
	[ "$orig_auto" = "1" ] || orig_auto="0"
	[ -n "$orig_rtsp" ] || return 1

	local ep="" url_host="" rtsp_port=""
	ep=$(parse_rtsp_endpoint "$orig_rtsp" 2>/dev/null || true)
	url_host=$(printf '%s' "$ep" | awk '{print $1}')
	rtsp_port=$(printf '%s' "$ep" | awk '{print $2}')
	[ -z "$rtsp_port" ] && rtsp_port=$(uci -q get "camera.${cam_id}.port" || echo "554")
	case "$rtsp_port" in ''|*[!0-9]*) rtsp_port="554" ;; esac

	local cam_mac=""
	cam_mac=$(uci -q get "camera.${cam_id}.mac" || echo "")
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam1" ] && cam_mac="a0:bd:1d:d5:2e:e6"
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam_cong" ] && cam_mac="30:24:50:92:c7:2c"
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam_cong_fixed" ] && cam_mac="30:24:50:92:c7:2c"
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam_192_168_1_144" ] && cam_mac="1c:4d:89:68:75:db"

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
						if ! commit_recorder_cam_update "$cam_id" "$orig_rev" "$orig_ip" "$orig_rtsp" "$dyn_ip" "$new_rtsp" 0 "$orig_auto"; then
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
				RESOLVED_CAM_IP="$url_probe_ip"
				RESOLVED_CAM_URL="$orig_rtsp"
				RESOLVED_CAM_PORT="$rtsp_port"
				RESOLVED_ORIG_REV="$orig_rev"
				RESOLVED_UCI_IP="$orig_ip"
				RESOLVED_UCI_RTSP="$orig_rtsp"
				RESOLVED_UCI_AUTO="$orig_auto"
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
				local aligned_rtsp=""
				aligned_rtsp=$(replace_rtsp_host "$orig_rtsp" "$orig_ip")
				if [ "$aligned_rtsp" != "$orig_rtsp" ]; then
					if ! commit_recorder_cam_update "$cam_id" "$orig_rev" "$orig_ip" "$orig_rtsp" "$orig_ip" "$aligned_rtsp" 0 "$orig_auto"; then
						return 1
					fi
				fi
				RESOLVED_CAM_IP="$orig_probe_ip"
				RESOLVED_CAM_URL="$aligned_rtsp"
				RESOLVED_CAM_PORT="$rtsp_port"
				RESOLVED_ORIG_REV=$(read_vault_rev)
				RESOLVED_UCI_IP="$orig_ip"
				RESOLVED_UCI_RTSP="$aligned_rtsp"
				RESOLVED_UCI_AUTO="$orig_auto"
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
			# Signal both wrapper (timeout/nice) and any direct child ffmpeg
			if pid_matches_identity "$_wpid" "$_wst" ""; then
				kill -TERM "$_wpid" 2>/dev/null || true
			fi
			for _c in $(pgrep -P "$_wpid" 2>/dev/null || true); do
				kill -TERM "$_c" 2>/dev/null || true
			done
			while [ "$_i" -lt 5 ]; do
				if ! pid_matches_identity "$_wpid" "$_wst" ""; then
					break
				fi
				sleep 1
				_i=$((_i + 1))
			done
			if pid_matches_identity "$_wpid" "$_wst" ""; then
				for _c in $(pgrep -P "$_wpid" 2>/dev/null || true); do
					kill -KILL "$_c" 2>/dev/null || true
				done
				kill -KILL "$_wpid" 2>/dev/null || true
			fi
			wait "$_wpid" 2>/dev/null || true
		fi
		CHILD_FF_PID=""
		CHILD_FF_ST=""
		rm -f "$ff_pid_file" "$concat_file" 2>/dev/null || true
	}

	cleanup_cam_loop() {
		reap_cam_ffmpeg
		release_tmpfs_slot "$cam_id"
		rm -f "$active_out_file" "$pid_file_cam" "/tmp/.cam_loop_url_${cam_id}" 2>/dev/null || true
	}
	trap 'STOP_REQUESTED=1; cleanup_cam_loop; exit 0' TERM INT
	trap 'cleanup_cam_loop' EXIT

	write_pid_record "$pid_file_cam" "$$"
	logger -t cloud_cam_nvr "Starting 24/7 NVR loop for $cam_id"
	local fail_count=0
	while [ "$STOP_REQUESTED" -eq 0 ] && \
	      [ "$(uci -q get camera.settings.record_247)" = "1" ] && \
	      [ "$(uci -q get "camera.${cam_id}.enabled" || echo "1")" = "1" ] && \
	      [ "$(uci -q get "camera.${cam_id}.record_247" || echo "1")" != "0" ]; do
		ensure_ffmpeg || { sleep 30; continue; }
		CACHE_DIR=$(get_cache_dir)
		record_cache_root "$CACHE_DIR"
		if ! resolve_cam_endpoint "$cam_id"; then
			# Preserve resolver rejection (MAC mismatch, TCP unreachable, or CAS conflict) — NEVER fall back to stale URL!
			fail_count=$(( fail_count + 1 ))
			[ "$fail_count" -ge 6 ] && fail_count=6
			sleep $(( fail_count * 10 ))
			continue
		fi
		local cam_ip="$RESOLVED_CAM_IP"
		local r_url="$RESOLVED_CAM_URL"
		local loop_rev="$RESOLVED_ORIG_REV"
		local cas_uci_ip="$RESOLVED_UCI_IP"
		local cas_uci_rtsp="$RESOLVED_UCI_RTSP"
		local cas_uci_auto="$RESOLVED_UCI_AUTO"
		printf '%s\n' "$r_url" | md5sum | awk '{print $1}' > "/tmp/.cam_loop_url_${cam_id}" 2>/dev/null
		fail_count=0

		local dur_mins=$(uci -q get "camera.${cam_id}.duration" || uci -q get camera.settings.default_duration || echo "10")
		local dur_sec=$(( dur_mins * 60 ))
		[ "$dur_sec" -lt 60 ] && dur_sec=600

		local cam_dir="${CACHE_DIR}/${cam_id}"
		mkdir -p "$cam_dir"
		local seg_fs=47185920
		local seg_mb=45
		case "$CACHE_DIR" in
			/mnt/*) seg_fs=47185920; seg_mb=45 ;;
			*) seg_fs=12582912; seg_mb=12 ;;
		esac
		if ! has_enough_tmpfs_ram "$CACHE_DIR" || ! reserve_tmpfs_slot "$cam_id" "$CACHE_DIR" "$seg_mb"; then
			logger -t cloud_cam_nvr "⚠️ Low RAM/tmpfs budget while caching on ${CACHE_DIR}; pausing NVR segment for ${cam_id} to prevent OOM."
			sleep 30
			continue
		fi
		local out_file="${cam_dir}/Clip_$(date +%Y%m%d_%H%M%S).mkv"
		local part_file="${out_file}.part"
		local cname=$(uci -q get "camera.${cam_id}.name" || echo "$cam_id")

		run_ffmpeg_rtsp() {
			local rtsp_u="$1" dur_s="$2" max_fs="$3" out_p="$4" esc_u to_s _rc=0
			esc_u=$(printf '%s' "$rtsp_u" | tr -d '\r\n' | sed "s/'/'\\\\''/g")
			to_s=$((dur_s + 45))
			printf '%s\n' "$out_p" > "$active_out_file"
			(
				umask 077
				printf "ffconcat version 1.0\nfile '%s'\noption rtsp_transport tcp\noption timeout 10000000\n" "$esc_u" > "$concat_file"
			)
			# Keep FD 8 (per-camera slot flock) inherited by the recording child so the slot lock CANNOT release while FFmpeg is still alive!
			if timeout -s TERM -k 5 1 true >/dev/null 2>&1; then
				timeout -s TERM -k 5 "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
					-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
					-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -f matroska "$out_p" </dev/null >/dev/null 2>&1 6>&- 7>&- &
			else
				timeout -s TERM "$to_s" nice -n 10 "$FFMPEG_BIN" -hide_banner -loglevel error \
					-f concat -safe 0 -protocol_whitelist file,rtsp,tcp,udp,rtp,tls -i "$concat_file" \
					-t "$dur_s" -fs "${max_fs:-47185920}" -c copy -f matroska "$out_p" </dev/null >/dev/null 2>&1 6>&- 7>&- &
			fi
			CHILD_FF_PID=$!
			CHILD_FF_ST=$(get_pid_starttime "$CHILD_FF_PID" 2>/dev/null || true)
			write_pid_record "$ff_pid_file" "$CHILD_FF_PID"
			wait "$CHILD_FF_PID" 2>/dev/null || _rc=$?
			CHILD_FF_PID=""
			CHILD_FF_ST=""
			rm -f "$ff_pid_file" "$concat_file" 2>/dev/null || true
			return "$_rc"
		}
		logger -t cloud_cam "📹 Recording NVR (<= $((seg_fs/1048576))MB): ${cname} (${dur_mins}p) -> ${out_file}"
		run_ffmpeg_rtsp "$r_url" "$dur_sec" "$seg_fs" "$part_file"
		local ff_rc=$?
		[ "$STOP_REQUESTED" -eq 1 ] && break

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
					try_url="${base_cred}/${p_path}"
					[ "$try_url" = "$r_url" ] && continue
					out_file="${cam_dir}/Clip_$(date +%Y%m%d_%H%M%S).mkv"
					part_file="${out_file}.part"
					run_ffmpeg_rtsp "$try_url" "$dur_sec" "$seg_fs" "$part_file"
					sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
					if [ "$sz" -gt 10240 ]; then
						if commit_recorder_cam_update "$cam_id" "$loop_rev" "$cas_uci_ip" "$cas_uci_rtsp" "$cam_ip" "$try_url" 1 "$cas_uci_auto"; then
							logger -t cloud_cam "✅ Tự nhận đúng luồng RTSP cho ${cname}: ${p_path}"
						fi
						break
					fi
					rm -f "$part_file" 2>/dev/null
				done
			else
				local sub_url=$(echo "$r_url" | sed 's/subtype=0/subtype=1/g')
				if [ "$sub_url" != "$r_url" ] && [ "$STOP_REQUESTED" -eq 0 ]; then
					logger -t cloud_cam "⚡ Sub-stream fallback (subtype=1) for ${cname}"
					out_file="${cam_dir}/Clip_$(date +%Y%m%d_%H%M%S).mkv"
					part_file="${out_file}.part"
					run_ffmpeg_rtsp "$sub_url" "$dur_sec" "$seg_fs" "$part_file"
					sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
				fi
			fi
		fi

		if [ "$sz" -gt 10240 ] && mv -f "$part_file" "$out_file" 2>/dev/null; then
			rm -f "$active_out_file" 2>/dev/null || true
			release_tmpfs_slot "$cam_id"
			local _disp_cnt=0
			_disp_cnt=$(pgrep -f "cctv_bot_daemon\.sh dispatch_video" 2>/dev/null | wc -l | tr -dc '0-9')
			[ -n "$_disp_cnt" ] || _disp_cnt=0
			if [ "$_disp_cnt" -lt "$MAX_CONCURRENT_UPLOADS" ]; then
				"${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" dispatch_video "$cam_id" "$out_file" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			fi
			sleep 2
		else
			rm -f "$part_file" "$out_file" "$active_out_file" 2>/dev/null || true
			release_tmpfs_slot "$cam_id"
			sleep 10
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
	[ "$(uci -q get camera.settings.record_247)" = "1" ] || return 0
	local s="" en="" rec=""
	for s in $(uci show camera 2>/dev/null | grep "=camera$" | cut -d'.' -f2 | cut -d'=' -f1); do
		en=$(uci -q get "camera.${s}.enabled" || echo "0")
		rec=$(uci -q get "camera.${s}.record_247" || echo "1")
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
	trap 'rm -f "$PID_FILE" 2>/dev/null; exit 0' TERM INT EXIT
	logger -t cloud_cam_nvr "Master NVR watchdog started [PID: $$]"
	while [ "$(uci -q get camera.settings.record_247)" = "1" ]; do
		CACHE_DIR=$(get_cache_dir)
		mkdir -p "$CACHE_DIR"
		record_cache_root "$CACHE_DIR"
		reconcile_workers
		sweep_orphan_parts
		# Async non-blocking upload trigger across ALL known/mounted cache roots (incl. prior root after switch)
		trigger_pending_uploads "$MAX_CONCURRENT_UPLOADS"
		local root="" zf="" oldf="" max_age_min=1440 cap_mb=0 buf_mb=0 oldest="" cand=""
		for root in $(list_known_cache_roots); do
			[ -d "$root" ] || continue
			for zf in $(find "$root" -type f -name "Clip_*.mkv" -size 0 -mmin +5 2>/dev/null || true); do
				[ -f "$zf" ] || continue
				delete_clip_if_unclaimed "$zf" >/dev/null 2>&1 || true
			done
			case "$root" in
				/mnt/*) max_age_min=1440 ;;
				*) max_age_min=20 ;;
			esac
			for oldf in $(find "$root" -type f -name "Clip_*.mkv" -mmin "+${max_age_min}" 2>/dev/null || true); do
				[ -f "$oldf" ] || continue
				delete_clip_if_unclaimed "$oldf" >/dev/null 2>&1 || true
			done
			cap_mb=$(get_cache_cap_mb "$root")
			buf_mb=$(du -sm "$root" 2>/dev/null | awk '{print $1}' || echo 0)
			while [ "${buf_mb:-0}" -gt "$cap_mb" ]; do
				oldest=""
				for cand in $(ls -tr "$root"/*/Clip_*.mkv 2>/dev/null || true); do
					[ -f "$cand" ] || continue
					if delete_clip_if_unclaimed "$cand"; then
						oldest="$cand"
						logger -t cloud_cam_nvr "Evicting oldest cache clip (>${cap_mb}MB): $oldest"
						break
					fi
				done
				[ -z "$oldest" ] && break
				buf_mb=$(du -sm "$root" 2>/dev/null | awk '{print $1}' || echo 0)
			done
		done
		sleep 60
	done
	rm -f "$PID_FILE"
}

stop_single_loop() {
	local cam_id="$1"
	local lpid="" lst="" fpid="" fst="" i=0
	if [ -f "${RUN_DIR}/cctv_loop_${cam_id}.pid" ]; then
		read -r lpid lst < "${RUN_DIR}/cctv_loop_${cam_id}.pid" 2>/dev/null || true
	fi
	if [ -f "${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid" ]; then
		read -r fpid fst < "${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid" 2>/dev/null || true
	fi
	# Signal verified worker first so it supervises & reaps its FFmpeg child before releasing camera lock
	if [ -n "$lpid" ]; then
		stop_verified_pid_graceful "$lpid" "$lst" "cloud_cam_recorder_daemon\.sh.*loop ${cam_id}( |$)" 6
	fi
	if [ -n "$fpid" ]; then
		stop_verified_pid_graceful "$fpid" "$fst" "" 3
	fi
	# Wait until per-camera slot flock is genuinely released (reaping any orphan ffmpeg matching concat_file if worker died mid-spawn)
	while [ "$i" -lt 8 ] && is_flock_held "${LOCK_DIR}/cctv_loop_${cam_id}.lock"; do
		if [ "$i" -eq 3 ]; then
			for _op in $(pgrep -f "cctv_ffconcat_${cam_id}\.txt" 2>/dev/null || true); do
				kill -TERM "$_op" 2>/dev/null || true
			done
		elif [ "$i" -eq 6 ]; then
			for _op in $(pgrep -f "cctv_ffconcat_${cam_id}\.txt" 2>/dev/null || true); do
				kill -KILL "$_op" 2>/dev/null || true
			done
		fi
		sleep 1
		i=$((i + 1))
	done
	if is_flock_held "${LOCK_DIR}/cctv_loop_${cam_id}.lock"; then
		logger -t cloud_cam_nvr "WARN stop_single_loop(${cam_id}): camera slot lock still held; preserving trackers"
		return 1
	fi
	release_tmpfs_slot "$cam_id"
	# Preserve stable lockfile inodes; only remove pid, active tracker & hash sidecars AFTER lock release is confirmed
	rm -f "${RUN_DIR}/cctv_loop_${cam_id}.pid" "${RUN_DIR}/cctv_ffmpeg_${cam_id}.pid" "${RUN_DIR}/cctv_ffconcat_${cam_id}.txt" "${RUN_DIR}/cctv_active_${cam_id}.out" "/tmp/.cam_loop_url_${cam_id}" 2>/dev/null || true
}

start_daemon_locked() {
	ensure_ffmpeg || {
		logger -t cloud_cam_nvr "ffmpeg not present; NVR daemon skipped."
		return 0
	}
	mkdir -p "$CACHE_DIR" "$LOCK_DIR" "$RUN_DIR"
	record_cache_root "$CACHE_DIR"
	uci set camera.settings=settings
	uci set camera.settings.record_247='1'
	uci commit camera
	local started=0 s="" en="" rec=""
	for s in $(uci show camera 2>/dev/null | grep "=camera$" | cut -d'.' -f2 | cut -d'=' -f1); do
		en=$(uci -q get "camera.${s}.enabled" || echo "0")
		rec=$(uci -q get "camera.${s}.record_247" || echo "1")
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
	mkdir -p "$CACHE_DIR" "$LOCK_DIR" "$RUN_DIR"
	record_cache_root "$CACHE_DIR"
	local s="" en="" rec="" r_url="" old_url="" cid="" active_cnt=0 pidf=""

	# Stop loops that were removed, disabled, or changed RTSP URL (serialized under control lock)
	for pidf in "${RUN_DIR}"/cctv_loop_*.pid; do
		[ -f "$pidf" ] || continue
		cid="${pidf#${RUN_DIR}/cctv_loop_}"
		cid="${cid%.pid}"
		en=$(uci -q get "camera.${cid}.enabled" || echo "0")
		rec=$(uci -q get "camera.${cid}.record_247" || echo "1")
		r_url=$(uci -q get "camera.${cid}.rtsp_url" || echo "")
		local new_hash=""
		[ -n "$r_url" ] && new_hash=$(printf '%s\n' "$r_url" | md5sum | awk '{print $1}')
		old_url=$(cat "/tmp/.cam_loop_url_${cid}" 2>/dev/null || echo "")
		if [ "$en" != "1" ] || [ "$rec" = "0" ] || [ -z "$r_url" ] || { [ -n "$old_url" ] && [ "$old_url" != "$new_hash" ]; }; then
			stop_single_loop "$cid"
		fi
	done

	uci set camera.settings=settings
	uci set camera.settings.record_247='1'
	uci commit camera

	# Start any newly enabled or crashed camera loops without disturbing unaffected cameras
	for s in $(uci show camera 2>/dev/null | grep "=camera$" | cut -d'.' -f2 | cut -d'=' -f1); do
		en=$(uci -q get "camera.${s}.enabled" || echo "0")
		rec=$(uci -q get "camera.${s}.record_247" || echo "1")
		if [ "$en" = "1" ] && [ "$rec" != "0" ]; then
			active_cnt=$((active_cnt + 1))
			if ! is_worker_running "$s"; then
				"$SELF_BIN" loop "$s" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
			fi
		fi
	done

	if [ "$active_cnt" -gt 0 ]; then
		is_master_running || "$SELF_BIN" master </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- &
	fi
	logger -t cloud_cam_nvr "Non-disruptive NVR reload complete (active cameras: ${active_cnt})"
}

reload_daemon() {
	with_control_lock wait reload_daemon_locked
}

stop_daemon_locked() {
	uci -q set camera.settings.record_247='0'
	uci -q commit camera
	local mpid="" mst="" pidf="" lk="" cid="" seen_cids=" " stop_rc=0
	if [ -f "$PID_FILE" ]; then
		read -r mpid mst < "$PID_FILE" 2>/dev/null || true
		[ -n "$mpid" ] && stop_verified_pid_graceful "$mpid" "$mst" "cloud_cam_recorder_daemon\.sh.*master" 5
	fi
	for pidf in "${RUN_DIR}"/cctv_loop_*.pid; do
		[ -f "$pidf" ] || continue
		cid="${pidf#${RUN_DIR}/cctv_loop_}"
		cid="${cid%.pid}"
		seen_cids="${seen_cids}${cid} "
		if ! stop_single_loop "$cid"; then
			stop_rc=1
		fi
	done
	# Also scan every camera lockfile so a held worker lock without a PID file is NEVER skipped or falsely reported as stopped!
	for lk in "${LOCK_DIR}"/cctv_loop_*.lock; do
		[ -e "$lk" ] || continue
		cid="${lk#${LOCK_DIR}/cctv_loop_}"
		cid="${cid%.lock}"
		case "$seen_cids" in *" ${cid} "*) continue ;; esac
		if is_flock_held "$lk"; then
			if ! stop_single_loop "$cid"; then
				stop_rc=1
			fi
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

restart_daemon() {
	mkdir -p "$LOCK_DIR" "$RUN_DIR" 2>/dev/null || true
	(
		_rl_i=0
		while ! flock -x -n 6 2>/dev/null; do
			_rl_i=$((_rl_i + 1))
			[ "$_rl_i" -ge 30 ] && exit 1
			sleep 1
		done
		stop_daemon_locked
		sleep 2
		start_daemon_locked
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
	reload) reload_daemon ;;
	stop) stop_daemon ;;
	restart) restart_daemon ;;
	status) status_daemon ;;
	*) echo "Usage: $0 {start|reload|stop|restart|status|loop|master}"; exit 1 ;;
esac
