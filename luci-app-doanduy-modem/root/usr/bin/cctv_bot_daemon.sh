#!/bin/sh
# DOANDUY CCTV Bot Dispatcher v8.5: Archive to Wired/Wi-Fi/ADB/Cloud NAS + 45MB Telegram Upload + Immediate Cache Cleanup
export PATH="${CCTV_PATH_PREFIX:+${CCTV_PATH_PREFIX}:}/usr/sbin:/usr/bin:/sbin:/bin"
export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"
LOCK_DIR="${CCTV_LOCK_DIR:-/var/lock}"
MAX_CONCURRENT_UPLOADS="${CCTV_MAX_CONCURRENT:-2}"
SLOT_WAIT_SEC="${CCTV_SLOT_WAIT:-30}"
CURL_BIN="${CCTV_CURL_BIN:-curl}"
ADB_BIN="${CCTV_ADB_BIN:-adb}"

uci_q() {
	if [ -n "${CCTV_UCI_CONFDIR:-}" ]; then
		uci -c "$CCTV_UCI_CONFDIR" -q "$@"
	else
		uci -q "$@"
	fi
}

read_vault_kv() {
	local key="$1" val="" cf=""
	for cf in /etc/config/doanduy_vault /etc/config/telegram_bot.conf /etc/config/router_secrets.conf /etc/config/personal_vault.conf; do
		[ -f "$cf" ] || continue
		val=$(awk -v k="$key" 'BEGIN{FS="="} {k0=$1; gsub(/^[ \t]+|[ \t]+$/,"",k0); if(k0==k){v=substr($0,index($0,"=")+1); gsub(/\r/,"",v)}} END{printf "%s", v}' "$cf" 2>/dev/null)
		case "$val" in \"*\") val="${val#\"}"; val="${val%\"}" ;; \'*\') val="${val#\'}"; val="${val%\'}" ;; esac
		[ -n "$val" ] && { printf '%s' "$val"; return 0; }
	done
}

redact_nas_uri() {
	printf '%s' "$1" | sed -E 's#(://)[^/@?#]+@#\1***@#; s#[?#].*$##'
}

curl_cfg_escape() {
	printf '%s' "$1" | tr -d '\r\n' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

is_mounted_mnt_path() {
	local p="$1" mnt_root=""
	case "$p" in
		*..*) return 1 ;;
	esac
	[ -n "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ] && return 0
	case "$p" in
		/mnt/*)
			mnt_root=$(printf '%s' "$p" | awk -F/ '{print "/"$2"/"$3}')
			awk -v m="$mnt_root" '$2==m {found=1; exit} END{exit (found?0:1)}' /proc/mounts 2>/dev/null && return 0
			mountpoint -q "$mnt_root" 2>/dev/null && return 0
			return 1
			;;
		*)
			return 1
			;;
	esac
}

lookup_nas_auth() {
	local target_uri="$1" mf="${CCTV_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}"
	[ -f "$mf" ] || return 0
	command -v ucode >/dev/null 2>&1 || return 0
	ucode - "$mf" "$target_uri" << 'UCODE_NAS_AUTH' 2>/dev/null || true
import { readfile } from 'fs';
try {
	let d = json(readfile(ARGV[0]) || '{}');
	let tgt = replace(ARGV[1] || '', /\/+$/, '');
	let arr = d.nas_targets || [];
	for (let i = 0; i < length(arr); i++) {
		let n = arr[i] || {};
		if (replace(n.uri || '', /\/+$/, '') == tgt && (n.auth || '') != '') {
			printf('%s', n.auth);
			break;
		}
	}
} catch(e) {}
UCODE_NAS_AUTH
}

archive_to_nas() {
	local cam_id="$1" video_file="$2" nas_path="$3" nas_auth="${4:-}"
	[ -n "$nas_path" ] || return 1
	local day_dir base_fn rc_bin="" safe_cam=""
	day_dir=$(date '+%Y-%m-%d' 2>/dev/null || echo "archive")
	base_fn=$(basename "$video_file")
	safe_cam=$(printf '%s' "$cam_id" | tr -cd 'A-Za-z0-9_-')
	[ -z "$safe_cam" ] && safe_cam="cam"
	[ -z "$nas_auth" ] && nas_auth=$(lookup_nas_auth "$nas_path")
	local nas_disp=$(redact_nas_uri "$nas_path")

	case "$nas_path" in
		/*)
			if ! is_mounted_mnt_path "$nas_path"; then
				logger -t cctv_bot "⚠️ NAS chưa mount tại ${nas_disp} (bỏ qua ghi để tránh tràn bộ nhớ flash/RAM)"
				return 1
			fi
			local dst_dir="${nas_path%/}/${safe_cam}/${day_dir}"
			local mnt_root="" real_dst=""
			mnt_root=$(printf '%s' "$nas_path" | awk -F/ '{print "/"$2"/"$3}')
			if mkdir -p "$dst_dir" 2>/dev/null; then
				real_dst=$(readlink -f "$dst_dir" 2>/dev/null || echo "$dst_dir")
				if [ -z "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ]; then
					case "$real_dst" in
						"${mnt_root}"|"${mnt_root}"/*) ;;
						*) logger -t cctv_bot "⚠️ Đường dẫn NAS vượt ngoài mount (${mnt_root})"; return 1 ;;
					esac
				fi
				if cp -f "$video_file" "${dst_dir}/${base_fn}" 2>/dev/null; then
					logger -t cctv_bot "✅ Đã lưu NAS có dây (${safe_cam}): ${dst_dir}/${base_fn}"
					return 0
				fi
			fi
			logger -t cctv_bot "⚠️ Lỗi ghi file vào NAS (${dst_dir}) cho ${safe_cam}"
			return 1
			;;
		adb://*)
			local rest="${nas_path#adb://}"
			local serial="${rest%%/*}"
			local rpath=""
			if [ "$rest" != "$serial" ]; then
				rpath="/${rest#*/}"
			else
				rpath="/sdcard/CCTV"
			fi
			serial=$(printf '%s' "$serial" | tr -cd 'A-Za-z0-9._:-')
			rpath=$(printf '%s' "$rpath" | tr -cd 'A-Za-z0-9_./-')
			case "$rpath" in
				/sdcard/*|/storage/*) ;;
				*) rpath="/sdcard/CCTV" ;;
			esac
			local dst_adb="${rpath%/}/${safe_cam}/${day_dir}/${base_fn}"
			local adb_opts=""
			[ -n "$serial" ] && [ "$serial" != "auto" ] && adb_opts="-s $serial"
			if command -v "$ADB_BIN" >/dev/null 2>&1 && \
			   timeout -k 5 60 "$ADB_BIN" $adb_opts shell mkdir -p "${rpath%/}/${safe_cam}/${day_dir}" >/dev/null 2>&1 8>&- 9>&- && \
			   timeout -k 5 120 "$ADB_BIN" $adb_opts push "$video_file" "$dst_adb" >/dev/null 2>&1 8>&- 9>&-; then
				logger -t cctv_bot "✅ Đã lưu NAS điện thoại ADB (${safe_cam}): ${dst_adb}"
				return 0
			fi
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS điện thoại ADB (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
		ftp://*|ftps://*)
			local ftp_url="${nas_path%/}/${safe_cam}/${day_dir}/${base_fn}"
			local cfg_url cfg_auth
			cfg_url=$(curl_cfg_escape "$ftp_url")
			if [ -n "$nas_auth" ]; then
				cfg_auth=$(curl_cfg_escape "$nas_auth")
				if printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -fsS --ftp-create-dirs --connect-timeout 10 -m 120 -K - -T "$video_file" >/dev/null 2>&1; then
					logger -t cctv_bot "✅ Đã lưu NAS Wi-Fi/FTP (${safe_cam}): $(redact_nas_uri "$ftp_url")"
					return 0
				fi
			else
				if printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -fsS --ftp-create-dirs --connect-timeout 10 -m 120 -K - -T "$video_file" >/dev/null 2>&1; then
					logger -t cctv_bot "✅ Đã lưu NAS Wi-Fi/FTP (${safe_cam}): $(redact_nas_uri "$ftp_url")"
					return 0
				fi
			fi
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS FTP (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
		http://*|https://*)
			local dav_url="${nas_path%/}/${safe_cam}_${day_dir}_${base_fn}"
			local cfg_url cfg_auth
			cfg_url=$(curl_cfg_escape "$dav_url")
			if [ -n "$nas_auth" ]; then
				cfg_auth=$(curl_cfg_escape "$nas_auth")
				if printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -fsS --connect-timeout 10 -m 120 -K - -T "$video_file" >/dev/null 2>&1; then
					logger -t cctv_bot "✅ Đã lưu NAS WebDAV (${safe_cam}): $(redact_nas_uri "$dav_url")"
					return 0
				fi
			else
				if printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -fsS --connect-timeout 10 -m 120 -K - -T "$video_file" >/dev/null 2>&1; then
					logger -t cctv_bot "✅ Đã lưu NAS WebDAV (${safe_cam}): $(redact_nas_uri "$dav_url")"
					return 0
				fi
			fi
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS WebDAV (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
		*:*)
			for rc_bin in "$(command -v rclone 2>/dev/null)" /usr/bin/rclone /mnt/mmcblk0p27/rclone; do
				[ -n "$rc_bin" ] && [ -x "$rc_bin" ] && break
				rc_bin=""
			done
			if [ -n "$rc_bin" ] && timeout -k 5 180 "$rc_bin" copyto "$video_file" "${nas_path%/}/${safe_cam}/${day_dir}/${base_fn}" --transfers 1 >/dev/null 2>&1 8>&- 9>&-; then
				logger -t cctv_bot "✅ Đã đồng bộ NAS rclone (${safe_cam}): ${nas_disp}/${safe_cam}/${day_dir}/${base_fn}"
				return 0
			fi
			logger -t cctv_bot "⚠️ Lỗi rclone NAS (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
	esac
	return 1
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

enforce_failed_cache_cap() {
	local video_dir="$1" active_clip="$2" max_files=3 cnt=0 cand="" active_rp="" cand_rp="" ckey="" clock="" deleted=0
	case "$video_dir" in
		/mnt/*) max_files=24 ;;
		/tmp/*) max_files=1 ;;
	esac
	[ -n "$active_clip" ] && active_rp=$(readlink -f "$active_clip" 2>/dev/null || printf '%s' "$active_clip")
	cnt=$(ls -1 "$video_dir"/Clip_*.mkv 2>/dev/null | wc -l | tr -dc '0-9')
	while [ "${cnt:-0}" -gt "$max_files" ]; do
		deleted=0
		for cand in $(ls -1tr "$video_dir"/Clip_*.mkv 2>/dev/null || true); do
			[ -f "$cand" ] || continue
			cand_rp=$(readlink -f "$cand" 2>/dev/null || printf '%s' "$cand")
			[ -n "$active_rp" ] && [ "$cand_rp" = "$active_rp" ] && continue
			ckey=$(clip_key_for_path "$cand")
			clock=$(clip_lock_for_key "$ckey")
			if (
				flock -x -n 7 2>/dev/null || exit 75
				[ -f "$cand" ] || exit 1
				rm -f "$cand" "/tmp/.cctv_nas_done_${ckey}" "/tmp/.cctv_tg_done_${ckey}" "/tmp/.nvr_retry_${ckey}" 2>/dev/null || true
				exit 0
			) 7>"$clock"; then
				logger -t cctv_bot "🧹 Giới hạn cache lỗi: xóa clip cũ nhất $cand"
				deleted=1
				break
			fi
		done
		[ "$deleted" -eq 1 ] || break
		cnt=$(ls -1 "$video_dir"/Clip_*.mkv 2>/dev/null | wc -l | tr -dc '0-9')
	done
}

dispatch_video_internal() {
	local cam_id="$1"
	local video_file="$2"
	local custom_caption="$3"

	[ ! -f "$video_file" ] && return 1
	local f_size_bytes=$(wc -c < "$video_file" 2>/dev/null || echo "0")
	if [ "$f_size_bytes" -le 4096 ]; then
		logger -t cctv_bot "Video file $video_file is too small (${f_size_bytes}B). Removing."
		rm -f "$video_file" 2>/dev/null
		return 1
	fi

	local clip_key
	clip_key=$(clip_key_for_path "$video_file")
	local nas_done_flag="/tmp/.cctv_nas_done_${clip_key}"
	local tg_done_flag="/tmp/.cctv_tg_done_${clip_key}"
	local nas_path=$(uci_q get "camera.${cam_id}.nas_path")
	[ -z "$nas_path" ] && nas_path=$(uci_q get "cctv_bot.${cam_id}.nas_path")
	local nas_ok=0
	if [ -n "$nas_path" ]; then
		if [ -f "$nas_done_flag" ]; then
			nas_ok=1
		else
			archive_to_nas "$cam_id" "$video_file" "$nas_path" && nas_ok=1
			if [ "$nas_ok" != "1" ]; then
				sleep 2
				archive_to_nas "$cam_id" "$video_file" "$nas_path" && nas_ok=1
			fi
			[ "$nas_ok" = "1" ] && touch "$nas_done_flag"
		fi
	fi

	local push_tg=$(uci_q get "cctv_bot.${cam_id}.push_tg")
	[ -z "$push_tg" ] && push_tg=$(uci_q get cctv_bot.global.push_to_telegram || echo "1")

	local b_token=$(uci_q get "cctv_bot.${cam_id}.bot_token")
	local c_id=$(uci_q get "cctv_bot.${cam_id}.chat_id")
	[ -z "$b_token" ] && b_token=$(uci_q get cctv_bot.global.bot_token)
	[ -z "$c_id" ] && c_id=$(uci_q get cctv_bot.global.chat_id)
	[ -z "$b_token" ] && b_token=$(read_vault_kv TG_BOT_TOKEN)
	[ -z "$c_id" ] && c_id=$(read_vault_kv TG_ADMIN_ID)

	case "$b_token" in
		*\|*)
			c_id="${b_token#*|}"
			b_token="${b_token%%|*}"
			;;
	esac

	if [ "$push_tg" = "0" ] || [ -z "$b_token" ] || [ -z "$c_id" ]; then
		if [ -n "$nas_path" ] && [ "$nas_ok" = "1" ]; then
			rm -f "$video_file" "$nas_done_flag" "$tg_done_flag" 2>/dev/null
			logger -t cctv_bot "💾 Camera ${cam_id} chỉ lưu NAS xong, đã dọn cache tạm."
			return 0
		fi
		logger -t cctv_bot "No Telegram bot token/chat ID or NAS configured for $cam_id."
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		return 1
	fi

	local cam_name=$(uci_q get "cctv_bot.${cam_id}.name" || uci_q get "camera.${cam_id}.name" || echo "$cam_id")
	local mb=$(( f_size_bytes / 1048576 ))
	local rem=$(( (f_size_bytes % 1048576) * 10 / 1048576 ))
	local f_size_disp="${mb}.${rem} MB"
	[ "$f_size_bytes" -lt 1048576 ] && f_size_disp="$(( f_size_bytes / 1024 )) KB"
	local time_str=$(date '+%H:%M:%S %d/%m/%Y')

	local cap="🎥 [${cam_name}] Clip 45MB / NVR Hoàn Tất
🕒 Thời gian: ${time_str}
📦 Dung lượng: ${f_size_disp}"
	[ "$nas_ok" = "1" ] && cap="${cap}
💾 NAS: Đã sao lưu ($(redact_nas_uri "$nas_path"))"
	[ -n "$custom_caption" ] && cap="$custom_caption"

	local tg_ok=0
	if [ -f "$tg_done_flag" ]; then
		tg_ok=1
	else
		logger -t cctv_bot "Uploading ${video_file} (${f_size_disp}) for ${cam_name} -> Telegram..."
		local safe_btok=$(curl_cfg_escape "$b_token")
		local _mbim_pace="" _def_dev=""
		_def_dev=$(ip -4 route get 149.154.167.220 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')
		case "$_def_dev" in wwan*|usb*|rmnet*) _mbim_pace="--limit-rate 2500k" ;; esac
		local res=$(printf 'url = "https://api.telegram.org/bot%s/sendVideo"\n' "$safe_btok" | "$CURL_BIN" -4 -sS --connect-timeout 15 -m 180 --retry 1 $_mbim_pace -K - \
			-F chat_id="$c_id" \
			-F video=@"$video_file" \
			-F "caption=$cap;type=text/plain;charset=utf-8" \
			-F supports_streaming="true" 2>&1)

		if ! echo "$res" | grep -q '"ok":true'; then
			logger -t cctv_bot "⚠️ sendVideo chưa nhận ok=true cho ${cam_name}, thử lại bằng sendDocument..."
			res=$(printf 'url = "https://api.telegram.org/bot%s/sendDocument"\n' "$safe_btok" | "$CURL_BIN" -4 -sS --connect-timeout 15 -m 180 --retry 1 $_mbim_pace -K - \
				-F chat_id="$c_id" \
				-F document=@"$video_file" \
				-F "caption=$cap;type=text/plain;charset=utf-8" 2>&1)
		fi
		if echo "$res" | grep -q '"ok":true'; then
			tg_ok=1
			touch "$tg_done_flag"
		fi
	fi

	if [ "$tg_ok" = "1" ]; then
		if [ -n "$nas_path" ] && [ "$nas_ok" != "1" ]; then
			case "$video_file" in
				/mnt/*)
					logger -t cctv_bot "⚠️ Đã gửi Telegram xong nhưng lưu NAS thất bại — giữ clip trên /mnt/* để thử lại NAS!"
					enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
					return 1
					;;
				*)
					logger -t cctv_bot "⚠️ Đã gửi Telegram xong nhưng lưu NAS thất bại — xóa clip tạm tmpfs để chống OOM."
					;;
			esac
		else
			logger -t cctv_bot "✅ Đã tải clip ${cam_name} hoàn tất! Xóa file tạm ngay."
		fi
		rm -f "$video_file" "$nas_done_flag" "$tg_done_flag" 2>/dev/null
		return 0
	else
		local err_preview=$(echo "$res" | head -c 200)
		logger -t cctv_bot "⚠️ Lỗi tải video ${cam_name} lên Telegram: $err_preview"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		return 1
	fi
}

dispatch_video() {
	local cam_id="$1" video_file="$2" custom_caption="$3"
	[ -f "$video_file" ] || return 1
	mkdir -p "$LOCK_DIR" 2>/dev/null || true
	local clip_key
	clip_key=$(clip_key_for_path "$video_file")
	local clip_lock
	clip_lock=$(clip_lock_for_key "$clip_key")
	local max_slots="$MAX_CONCURRENT_UPLOADS"
	case "$max_slots" in ''|*[!0-9]*) max_slots=2 ;; esac
	[ "$max_slots" -lt 1 ] && max_slots=1
	local wait_lim="$SLOT_WAIT_SEC"
	case "$wait_lim" in ''|*[!0-9]*) wait_lim=30 ;; esac
	(
		# Per-clip atomic non-blocking claim on stable lock inode so duplicate dispatchers exit immediately
		flock -x -n 8 2>/dev/null || exit 75
		# Acquire any free bounded concurrency slot so one slow destination never stalls other clips
		_waited=0
		_got_slot=0
		while [ "$_got_slot" -eq 0 ]; do
			_s=1
			while [ "$_s" -le "$max_slots" ]; do
				exec 9>"${LOCK_DIR}/cctv_upload_slot_${_s}.lock"
				if flock -x -n 9 2>/dev/null; then
					_got_slot=1
					break
				fi
				exec 9>&-
				_s=$((_s + 1))
			done
			[ "$_got_slot" -eq 1 ] && break
			_waited=$((_waited + 1))
			[ "$_waited" -ge "$wait_lim" ] && exit 75
			sleep 1
		done
		dispatch_video_internal "$cam_id" "$video_file" "$custom_caption"
	) 8>"$clip_lock"
	return $?
}

case "$1" in
	dispatch_video) dispatch_video "$2" "$3" "$4" ;;
	start|restart|master) logger -t cctv_bot "CCTV Bot Dispatcher v8.5 is ready." ;;
	*) [ -n "$1" ] && [ -f "$2" ] && dispatch_video "$1" "$2" "$3" ;;
esac
