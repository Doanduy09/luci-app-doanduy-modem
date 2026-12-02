#!/bin/sh
# DOANDUY CCTV Bot Dispatcher v8.4: Archive to NAS (optional) + 45MB Telegram Upload + Immediate Cache Cleanup
export PATH="${CCTV_PATH_PREFIX:+${CCTV_PATH_PREFIX}:}/usr/sbin:/usr/bin:/sbin:/bin"
export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"
UPLOAD_LOCK="/var/lock/cctv_bot_upload.lock"
CURL_BIN="${CCTV_CURL_BIN:-curl}"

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

archive_to_nas() {
	local cam_id="$1" video_file="$2" nas_path="$3"
	[ -n "$nas_path" ] || return 1
	local day_dir base_fn rc_bin=""
	day_dir=$(date '+%Y-%m-%d' 2>/dev/null || echo "archive")
	base_fn=$(basename "$video_file")

	case "$nas_path" in
		/*)
			local dst_dir="${nas_path%/}/${cam_id}/${day_dir}"
			if mkdir -p "$dst_dir" 2>/dev/null && cp -f "$video_file" "${dst_dir}/${base_fn}" 2>/dev/null; then
				logger -t cctv_bot "✅ Đã lưu NAS (${cam_id}): ${dst_dir}/${base_fn}"
				return 0
			fi
			logger -t cctv_bot "⚠️ Lỗi ghi file vào NAS (${dst_dir}) cho ${cam_id}"
			return 1
			;;
		http://*|https://*|ftp://*|ftps://*)
			if "$CURL_BIN" -4 -fsS -m 120 -T "$video_file" "${nas_path%/}/${cam_id}_${day_dir}_${base_fn}" >/dev/null 2>&1; then
				logger -t cctv_bot "✅ Đã đẩy NAS qua URL (${cam_id}): ${nas_path%/}"
				return 0
			fi
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS qua URL (${nas_path%/}) cho ${cam_id}"
			return 1
			;;
		*:*)
			for rc_bin in "$(command -v rclone 2>/dev/null)" /usr/bin/rclone /mnt/mmcblk0p27/rclone; do
				[ -n "$rc_bin" ] && [ -x "$rc_bin" ] && break
				rc_bin=""
			done
			if [ -n "$rc_bin" ] && "$rc_bin" copyto "$video_file" "${nas_path%/}/${cam_id}/${day_dir}/${base_fn}" --transfers 1 >/dev/null 2>&1; then
				logger -t cctv_bot "✅ Đã đồng bộ NAS rclone (${cam_id}): ${nas_path%/}/${cam_id}/${day_dir}/${base_fn}"
				return 0
			fi
			logger -t cctv_bot "⚠️ Lỗi rclone NAS (${nas_path}) cho ${cam_id}"
			return 1
			;;
	esac
	return 1
}

enforce_failed_cache_cap() {
	local video_dir="$1" max_files=3 cnt=0 oldest=""
	case "$video_dir" in
		/tmp/*) max_files=1 ;;
	esac
	cnt=$(ls -1 "$video_dir"/Clip_* 2>/dev/null | wc -l | tr -dc '0-9')
	while [ "${cnt:-0}" -gt "$max_files" ]; do
		oldest=$(ls -1tr "$video_dir"/Clip_* 2>/dev/null | head -n 1)
		[ -z "$oldest" ] && break
		rm -f "$oldest" 2>/dev/null
		logger -t cctv_bot "🧹 Giới hạn cache lỗi: xóa clip cũ nhất $oldest"
		cnt=$((cnt - 1))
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

	local nas_path=$(uci_q get "camera.${cam_id}.nas_path")
	[ -z "$nas_path" ] && nas_path=$(uci_q get "cctv_bot.${cam_id}.nas_path")
	local nas_ok=0
	if [ -n "$nas_path" ]; then
		archive_to_nas "$cam_id" "$video_file" "$nas_path" && nas_ok=1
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
			rm -f "$video_file" 2>/dev/null
			logger -t cctv_bot "💾 Camera ${cam_id} chỉ lưu NAS xong, đã dọn cache tạm."
			return 0
		fi
		logger -t cctv_bot "No Telegram bot token/chat ID or NAS configured for $cam_id."
		enforce_failed_cache_cap "$(dirname "$video_file")"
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
💾 NAS: Đã sao lưu (${nas_path})"
	[ -n "$custom_caption" ] && cap="$custom_caption"

	logger -t cctv_bot "Uploading ${video_file} (${f_size_disp}) for ${cam_name} -> Telegram..."
	local res=$("$CURL_BIN" -4 -sS -m 180 --retry 1 \
		-F chat_id="$c_id" \
		-F video=@"$video_file" \
		-F "caption=$cap;type=text/plain;charset=utf-8" \
		-F supports_streaming="true" \
		"https://api.telegram.org/bot${b_token}/sendVideo" 2>&1)

	if echo "$res" | grep -q '"ok":true'; then
		logger -t cctv_bot "✅ Đã tải clip ${cam_name} lên Telegram thành công! Xóa file tạm ngay."
		rm -f "$video_file" 2>/dev/null
		return 0
	else
		local err_preview=$(echo "$res" | head -c 200)
		logger -t cctv_bot "⚠️ Lỗi tải video ${cam_name} lên Telegram: $err_preview"
		enforce_failed_cache_cap "$(dirname "$video_file")"
		return 1
	fi
}

dispatch_video() {
	{
		(
			flock -x 9 || exit 1
			dispatch_video_internal "$1" "$2" "$3"
		) 9>"$UPLOAD_LOCK"
	}
}

case "$1" in
	dispatch_video) dispatch_video "$2" "$3" "$4" ;;
	start|restart|master) logger -t cctv_bot "CCTV Bot Dispatcher v8.4 is ready." ;;
	*) [ -n "$1" ] && [ -f "$2" ] && dispatch_video "$1" "$2" "$3" ;;
esac
