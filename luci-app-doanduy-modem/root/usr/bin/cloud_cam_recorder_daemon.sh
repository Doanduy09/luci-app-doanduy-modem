#!/bin/sh
# DOANDUY eMMC/Cache-Backed 24/7 Segmented NVR Recorder Daemon v8.4 (45MB cap -> Telegram + NAS)
export PATH="${CCTV_PATH_PREFIX:+${CCTV_PATH_PREFIX}:}/usr/sbin:/usr/bin:/sbin:/bin"
PID_FILE="/var/run/cloud_cam_recorder.pid"
VAULT_LOCK="${VAULT_LOCK:-/var/lock/doanduy_vault.lock}"
VAULT_MULTI_FILE="${VAULT_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}"
VAULT_COMMIT_JOURNAL="${VAULT_COMMIT_JOURNAL:-/etc/config/.doanduy_vault_commit.json}"

read_vault_rev() {
	local rv="0"
	if [ -f "$VAULT_MULTI_FILE" ]; then
		rv=$(jsonfilter -i "$VAULT_MULTI_FILE" -e '$.revision' 2>/dev/null | tr -cd '0-9')
	fi
	printf '%s' "${rv:-0}"
}

commit_recorder_cam_update() {
	local cam_id="$1" orig_rev="$2" orig_ip="$3" orig_rtsp="$4" new_ip="$5" new_rtsp="$6" clear_auto="${7:-0}"
	mkdir -p /var/lock /etc/config 2>/dev/null || return 1
	(
		local _t=0
		while ! flock -n 7 2>/dev/null; do
			_t=$((_t + 1))
			[ "$_t" -ge 5 ] && exit 11
			sleep 1
		done
		[ -f "$VAULT_COMMIT_JOURNAL" ] && exit 12
		local cur_rev cur_ip cur_rtsp
		cur_rev=$(read_vault_rev)
		cur_ip=$(uci -q get "camera.${cam_id}.ip" 2>/dev/null || true)
		cur_rtsp=$(uci -q get "camera.${cam_id}.rtsp_url" 2>/dev/null || true)
		if [ "$cur_rev" != "$orig_rev" ] || [ "$cur_ip" != "$orig_ip" ] || [ "$cur_rtsp" != "$orig_rtsp" ]; then
			logger -t cloud_cam_nvr "Skipping stale recorder writeback for ${cam_id} (Vault rev ${orig_rev}->${cur_rev} or camera config changed)"
			exit 13
		fi
		local stage_multi=""
		if [ -f "$VAULT_MULTI_FILE" ] && command -v ucode >/dev/null 2>&1; then
			stage_multi="${VAULT_MULTI_FILE}.stage.$$"
			if ! (umask 077; printf '%s' "$new_rtsp" | ucode -e '
import { readfile, writefile, chmod, stdin } from "fs";
let mp = ARGV[0], sp = ARGV[1], cid = ARGV[2], nip = ARGV[3], ca = ARGV[4];
let nrtsp = replace(stdin.read("all") || "", /[\r\n]/g, "");
let raw = readfile(mp);
if (!raw) exit(1);
let d = json(raw);
if (type(d) != "object") exit(1);
if (type(d.cameras) == "array") {
	for (let i = 0; i < length(d.cameras); i++) {
		let c = d.cameras[i];
		if (type(c) == "object" && c.id == cid) {
			if (nip != "") c.ip = nip;
			if (nrtsp != "") c.rtsp_url = nrtsp;
			if (ca == "1") c.auto_rtsp = "0";
		}
	}
}
d.revision = ((type(d.revision) == "int" && d.revision > 0) ? d.revision : 1) + 1;
if (writefile(sp, sprintf("%J\n", d)) == null || !chmod(sp, 0600)) exit(1);
' "$VAULT_MULTI_FILE" "$stage_multi" "$cam_id" "$new_ip" "$clear_auto"); then
				rm -f "$stage_multi" 2>/dev/null
				exit 14
			fi
		fi
		local esc_rtsp
		esc_rtsp=$(printf '%s' "$new_rtsp" | tr -d '\r\n' | sed "s/'/'\\\\''/g")
		if [ "$clear_auto" = "1" ]; then
			printf "set camera.%s.rtsp_url='%s'\nset camera.%s.auto_rtsp='0'\ncommit camera\nset cctv_bot.%s.rtsp_url='%s'\ncommit cctv_bot\n" \
				"$cam_id" "$esc_rtsp" "$cam_id" "$cam_id" "$esc_rtsp" | uci -q batch || { rm -f "$stage_multi" 2>/dev/null; exit 15; }
		else
			printf "set camera.%s.ip='%s'\nset camera.%s.rtsp_url='%s'\ncommit camera\nset cctv_bot.%s.ip='%s'\nset cctv_bot.%s.rtsp_url='%s'\ncommit cctv_bot\n" \
				"$cam_id" "$new_ip" "$cam_id" "$esc_rtsp" "$cam_id" "$new_ip" "$cam_id" "$esc_rtsp" | uci -q batch || { rm -f "$stage_multi" 2>/dev/null; exit 15; }
		fi
		if [ -n "$stage_multi" ] && [ -f "$stage_multi" ]; then
			mv -f "$stage_multi" "$VAULT_MULTI_FILE" || { rm -f "$stage_multi" 2>/dev/null; exit 16; }
		fi
		sync
	) 7>"$VAULT_LOCK"
}

ensure_ffmpeg() {
	if [ ! -x /usr/bin/ffmpeg ] && [ -x /mnt/mmcblk0p27/bin/ffmpeg ]; then
		ln -sf /mnt/mmcblk0p27/bin/ffmpeg /usr/bin/ffmpeg 2>/dev/null
	fi
	command -v ffmpeg >/dev/null 2>&1 || [ -x /usr/bin/ffmpeg ]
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

retry_failed_clips() {
	local cache_root="$1" max_retries="${2:-2}" tried=0 clip="" cid="" ckey="" rcnt=0
	[ -d "$cache_root" ] || return 0
	find "$cache_root" -mindepth 2 -maxdepth 2 -type f -name "Clip_*.mkv" -mmin +2 2>/dev/null | sort | while IFS= read -r clip; do
		[ -f "$clip" ] || continue
		[ "$tried" -ge "$max_retries" ] && break
		ckey=$(printf '%s' "$clip" | md5sum 2>/dev/null | awk '{print $1}')
		rcnt=$(cat "/tmp/.nvr_retry_${ckey}" 2>/dev/null || echo 0)
		case "$rcnt" in ''|*[!0-9]*) rcnt=0 ;; esac
		if [ "$rcnt" -ge 3 ]; then
			continue
		fi
		cid=$(basename "$(dirname "$clip")")
		[ -n "$cid" ] || continue
		echo $((rcnt + 1)) > "/tmp/.nvr_retry_${ckey}"
		logger -t cloud_cam_nvr "🔁 Retrying queued failed clip (${cid}, attempt $((rcnt + 1))/3): ${clip}"
		if "${CCTV_BOT_BIN:-/usr/bin/cctv_bot_daemon.sh}" dispatch_video "$cid" "$clip" </dev/null >/dev/null 2>&1; then
			rm -f "/tmp/.nvr_retry_${ckey}" 2>/dev/null
		fi
		tried=$((tried + 1))
	done
	return 0
}

CACHE_DIR=$(get_cache_dir)

is_running() {
	if [ -f "$PID_FILE" ]; then
		local p=$(cat "$PID_FILE" 2>/dev/null)
		[ -n "$p" ] && kill -0 "$p" 2>/dev/null && return 0
	fi
	pgrep -f "cloud_cam_recorder_daemon\.sh (master|loop)" >/dev/null 2>&1
}

resolve_cam_ip() {
	local cam_id="$1"
	local orig_rev=$(read_vault_rev)
	local cam_ip=$(uci -q get "camera.${cam_id}.ip")
	local orig_rtsp=$(uci -q get "camera.${cam_id}.rtsp_url")
	if [ -n "$cam_ip" ] && ping -c 1 -W 1 "$cam_ip" >/dev/null 2>&1; then
		echo "$cam_ip"
		return 0
	fi
	local cam_mac=$(uci -q get "camera.${cam_id}.mac")
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam1" ] && cam_mac="a0:bd:1d:d5:2e:e6"
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam_cong" ] && cam_mac="30:24:50:92:c7:2c"
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam_cong_fixed" ] && cam_mac="30:24:50:92:c7:2c"
	[ -z "$cam_mac" ] && [ "$cam_id" = "cam_192_168_1_144" ] && cam_mac="1c:4d:89:68:75:db"
	if [ -n "$cam_mac" ]; then
		local dyn_ip=$(awk -v m="$cam_mac" 'tolower($2) == tolower(m) {print $3}' /tmp/dhcp.leases 2>/dev/null | tail -n 1)
		[ -z "$dyn_ip" ] && dyn_ip=$(ip neigh show 2>/dev/null | grep -i "$cam_mac" | awk '{print $1}' | tail -n 1)
		if [ -n "$dyn_ip" ] && ping -c 1 -W 1 "$dyn_ip" >/dev/null 2>&1; then
			local new_rtsp=$(printf '%s' "$orig_rtsp" | sed -E "s|@[0-9\.]+:|@${dyn_ip}:|; s|(rtsps?://)[0-9\.]+:|\1${dyn_ip}:|")
			if commit_recorder_cam_update "$cam_id" "$orig_rev" "$cam_ip" "$orig_rtsp" "$dyn_ip" "$new_rtsp" 0; then
				logger -t cloud_cam_nvr "Updated dynamic IP for $cam_id -> $dyn_ip"
				echo "$dyn_ip"
				return 0
			fi
		fi
	fi
	echo "$cam_ip"
}

run_camera_loop() {
	local cam_id="$1"
	mkdir -p /var/lock /var/run 2>/dev/null || true
	local cam_lock="/var/lock/cctv_loop_${cam_id}.lock"
	exec 8>"$cam_lock"
	if ! flock -n 8 2>/dev/null; then
		logger -t cloud_cam_nvr "Loop for $cam_id already active. Skipping."
		return 0
	fi

	echo "$$" > "/var/run/cctv_loop_${cam_id}.pid"
	logger -t cloud_cam_nvr "Starting 24/7 NVR loop for $cam_id"
	local fail_count=0
	while [ "$(uci -q get camera.settings.record_247)" = "1" ] && \
	      [ "$(uci -q get "camera.${cam_id}.enabled" || echo "1")" = "1" ] && \
	      [ "$(uci -q get "camera.${cam_id}.record_247" || echo "1")" != "0" ]; do
		ensure_ffmpeg || { sleep 30; continue; }
		CACHE_DIR=$(get_cache_dir)
		local cam_ip=$(resolve_cam_ip "$cam_id")
		local loop_rev=$(read_vault_rev)
		local r_url=$(uci -q get "camera.${cam_id}.rtsp_url")
		printf '%s\n' "$r_url" | md5sum | awk '{print $1}' > "/tmp/.cam_loop_url_${cam_id}" 2>/dev/null
		if [ -z "$cam_ip" ] || [ -z "$r_url" ] || ! ping -c 1 -W 1 "$cam_ip" >/dev/null 2>&1; then
			fail_count=$(( fail_count + 1 ))
			[ "$fail_count" -ge 6 ] && fail_count=6
			sleep $(( fail_count * 10 ))
			continue
		fi
		fail_count=0

		local dur_mins=$(uci -q get "camera.${cam_id}.duration" || uci -q get camera.settings.default_duration || echo "10")
		local dur_sec=$(( dur_mins * 60 ))
		[ "$dur_sec" -lt 60 ] && dur_sec=600

		local cam_dir="${CACHE_DIR}/${cam_id}"
		mkdir -p "$cam_dir"
		if ! has_enough_tmpfs_ram "$CACHE_DIR"; then
			logger -t cloud_cam_nvr "⚠️ Low RAM (<32MB) while caching on ${CACHE_DIR}; pausing NVR segment for ${cam_id} to prevent OOM."
			sleep 30
			continue
		fi
		local out_file="${cam_dir}/Clip_$(date +%H%M%S).mkv"
		local part_file="${out_file}.part"
		local cname=$(uci -q get "camera.${cam_id}.name" || echo "$cam_id")

		local seg_fs=47185920
		case "$CACHE_DIR" in
			/mnt/*) seg_fs=47185920 ;;
			*) seg_fs=12582912 ;;
		esac
		run_ffmpeg_rtsp() {
			local rtsp_u="$1" dur_s="$2" max_fs="$3" out_p="$4" esc_u
			esc_u=$(printf '%s' "$rtsp_u" | tr -d '\r\n' | sed "s/'/'\\\\''/g")
			if [ "${max_fs:-47185920}" = "47185920" ]; then
				printf "ffconcat version 1.0\nfile '%s'\noption rtsp_transport tcp\noption timeout 10000000\n" "$esc_u" | \
					timeout -s 9 $((dur_s + 45)) nice -n 10 /usr/bin/ffmpeg -hide_banner -loglevel error \
					-f concat -safe 0 -protocol_whitelist pipe,rtsp,tcp,udp,rtp,tls -i pipe:0 \
					-t "$dur_s" -fs 47185920 -c copy -f matroska "$out_p" >/dev/null 2>&1
			else
				printf "ffconcat version 1.0\nfile '%s'\noption rtsp_transport tcp\noption timeout 10000000\n" "$esc_u" | \
					timeout -s 9 $((dur_s + 45)) nice -n 10 /usr/bin/ffmpeg -hide_banner -loglevel error \
					-f concat -safe 0 -protocol_whitelist pipe,rtsp,tcp,udp,rtp,tls -i pipe:0 \
					-t "$dur_s" -fs "$max_fs" -c copy -f matroska "$out_p" >/dev/null 2>&1
			fi
		}
		logger -t cloud_cam "📹 Recording NVR (<= $((seg_fs/1048576))MB): ${cname} (${dur_mins}p) -> ${out_file}"
		run_ffmpeg_rtsp "$r_url" "$dur_sec" "$seg_fs" "$part_file"
		local ff_rc=$?

		local sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
		if [ "$ff_rc" -ne 0 ] && [ "$ff_rc" -ne 124 ] && [ "$ff_rc" -ne 137 ] && [ "$sz" -le 524288 ]; then
			sz=0
		fi
		if [ "$sz" -le 10240 ]; then
			rm -f "$part_file" 2>/dev/null
			local auto_rtsp=$(uci -q get "camera.${cam_id}.auto_rtsp" || echo "0")
			if [ "$auto_rtsp" = "1" ]; then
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
					try_url="${base_cred}/${p_path}"
					[ "$try_url" = "$r_url" ] && continue
					out_file="${cam_dir}/Clip_$(date +%H%M%S).mkv"
					part_file="${out_file}.part"
					run_ffmpeg_rtsp "$try_url" "$dur_sec" 47185920 "$part_file"
					sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
					if [ "$sz" -gt 10240 ]; then
						if commit_recorder_cam_update "$cam_id" "$loop_rev" "$cam_ip" "$r_url" "$cam_ip" "$try_url" 1; then
							logger -t cloud_cam "✅ Tự nhận đúng luồng RTSP cho ${cname}: ${p_path}"
						fi
						break
					fi
					rm -f "$part_file" 2>/dev/null
				done
			else
				local sub_url=$(echo "$r_url" | sed 's/subtype=0/subtype=1/g')
				if [ "$sub_url" != "$r_url" ]; then
					logger -t cloud_cam "⚡ Sub-stream fallback (subtype=1) for ${cname}"
					out_file="${cam_dir}/Clip_$(date +%H%M%S).mkv"
					part_file="${out_file}.part"
					run_ffmpeg_rtsp "$sub_url" "$dur_sec" 47185920 "$part_file"
					sz=$(wc -c < "$part_file" 2>/dev/null || echo 0)
				fi
			fi
		fi

		if [ "$sz" -gt 10240 ] && mv -f "$part_file" "$out_file" 2>/dev/null; then
			/usr/bin/cctv_bot_daemon.sh dispatch_video "$cam_id" "$out_file" </dev/null >/dev/null 2>&1 8>&- &
			sleep 2
		else
			rm -f "$part_file" "$out_file" 2>/dev/null
			sleep 10
		fi
	done
	rm -f "/var/run/cctv_loop_${cam_id}.pid" "/tmp/.cam_loop_url_${cam_id}" 2>/dev/null
}

master_loop() {
	echo "$$" > "$PID_FILE"
	logger -t cloud_cam_nvr "Master NVR watchdog started [PID: $$]"
	while [ "$(uci -q get camera.settings.record_247)" = "1" ]; do
		CACHE_DIR=$(get_cache_dir)
		mkdir -p "$CACHE_DIR"
		find "$CACHE_DIR" -type f -size 0 -mmin +5 -exec rm -f {} \; 2>/dev/null
		find "$CACHE_DIR" -type f -name "Clip_*.mkv.part" -mmin +25 -exec rm -f {} \; 2>/dev/null
		retry_failed_clips "$CACHE_DIR" 2
		local max_age_min=1440
		case "$CACHE_DIR" in
			/mnt/*) max_age_min=1440 ;;
			*) max_age_min=20 ;;
		esac
		find "$CACHE_DIR" -type f -name "Clip_*.mkv" -mmin "+${max_age_min}" -exec rm -f {} \; 2>/dev/null
		local cap_mb=$(get_cache_cap_mb "$CACHE_DIR")
		local buf_mb=$(du -sm "$CACHE_DIR" 2>/dev/null | awk '{print $1}' || echo 0)
		while [ "${buf_mb:-0}" -gt "$cap_mb" ]; do
			local oldest=$(ls -tr "$CACHE_DIR"/*/Clip_*.mkv 2>/dev/null | head -n 1)
			[ -z "$oldest" ] && break
			logger -t cloud_cam_nvr "Evicting oldest cache clip (>${cap_mb}MB): $oldest"
			rm -f "$oldest" 2>/dev/null
			buf_mb=$(du -sm "$CACHE_DIR" 2>/dev/null | awk '{print $1}' || echo 0)
		done
		sleep 60
	done
	rm -f "$PID_FILE"
}

stop_single_loop() {
	local cam_id="$1"
	local p=""
	for p in $(pgrep -f "ffmpeg.*/${cam_id}/Clip_" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
	for p in $(pgrep -f "cloud_cam_recorder_daemon\.sh loop ${cam_id}$" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
	# Preserve stable lockfile inode; only remove pid & hash sidecars
	rm -f "/var/run/cctv_loop_${cam_id}.pid" "/tmp/.cam_loop_url_${cam_id}" 2>/dev/null
}

start_daemon() {
	ensure_ffmpeg || {
		logger -t cloud_cam_nvr "ffmpeg not present; NVR daemon skipped."
		return 0
	}
	mkdir -p "$CACHE_DIR" /var/lock
	if is_running; then
		echo '{"status":"ok","message":"Recorder already running"}'
		return 0
	fi
	uci set camera.settings=settings
	uci set camera.settings.record_247='1'
	uci commit camera
	local started=0
	for s in $(uci show camera 2>/dev/null | grep "=camera$" | cut -d'.' -f2 | cut -d'=' -f1); do
		local en=$(uci -q get "camera.${s}.enabled" || echo "0")
		local rec=$(uci -q get "camera.${s}.record_247" || echo "1")
		if [ "$en" = "1" ] && [ "$rec" = "1" ]; then
			pgrep -f "cloud_cam_recorder_daemon\.sh loop ${s}$" >/dev/null 2>&1 || \
				/usr/bin/cloud_cam_recorder_daemon.sh loop "$s" </dev/null >/dev/null 2>&1 &
			started=$((started + 1))
		fi
	done
	if [ "$started" -gt 0 ]; then
		/usr/bin/cloud_cam_recorder_daemon.sh master </dev/null >/dev/null 2>&1 &
		/usr/bin/cctv_bot_daemon.sh start >/dev/null 2>&1
		logger -t cloud_cam_nvr "24/7 NVR Recording Engine activated (${started} cameras)"
	fi
	echo "{\"status\":\"ok\",\"record_247\":1,\"active\":${started}}"
}

reload_daemon() {
	ensure_ffmpeg || return 0
	mkdir -p "$CACHE_DIR" /var/lock
	local s="" en="" rec="" r_url="" old_url="" cid="" active_cnt=0

	# Stop loops that were removed, disabled, or changed RTSP URL
	for pidf in /var/run/cctv_loop_*.pid; do
		[ -f "$pidf" ] || continue
		cid="${pidf#/var/run/cctv_loop_}"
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

	# Start any newly enabled camera loops without disturbing unaffected cameras
	for s in $(uci show camera 2>/dev/null | grep "=camera$" | cut -d'.' -f2 | cut -d'=' -f1); do
		en=$(uci -q get "camera.${s}.enabled" || echo "0")
		rec=$(uci -q get "camera.${s}.record_247" || echo "1")
		if [ "$en" = "1" ] && [ "$rec" != "0" ]; then
			active_cnt=$((active_cnt + 1))
			if ! pgrep -f "cloud_cam_recorder_daemon\.sh loop ${s}$" >/dev/null 2>&1; then
				/usr/bin/cloud_cam_recorder_daemon.sh loop "$s" </dev/null >/dev/null 2>&1 &
			fi
		fi
	done

	if [ "$active_cnt" -gt 0 ]; then
		pgrep -f "cloud_cam_recorder_daemon\.sh master" >/dev/null 2>&1 || \
			/usr/bin/cloud_cam_recorder_daemon.sh master </dev/null >/dev/null 2>&1 &
	fi
	logger -t cloud_cam_nvr "Non-disruptive NVR reload complete (active cameras: ${active_cnt})"
}

stop_daemon() {
	uci -q set camera.settings.record_247='0'
	uci -q commit camera
	for p in $(pgrep -f "ffmpeg.*cctv_cache" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
	for p in $(pgrep -f "cloud_cam_recorder_daemon\.sh (loop|master)" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
	rm -f /var/lock/cctv_loop_*.lock /var/run/cctv_loop_*.pid /tmp/.cam_loop_url_* "$PID_FILE"
	logger -t cloud_cam_nvr "24/7 NVR Recording Engine stopped"
}

status_daemon() {
	local running=0
	is_running && running=1
	echo "{\"status\":\"ok\",\"running\":$running}"
}

case "$1" in
	loop) run_camera_loop "$2" ;;
	master) master_loop ;;
	start) start_daemon ;;
	reload) reload_daemon ;;
	stop) stop_daemon ;;
	restart) stop_daemon; sleep 2; start_daemon ;;
	status) status_daemon ;;
	*) echo "Usage: $0 {start|reload|stop|restart|status|loop|master}"; exit 1 ;;
esac
