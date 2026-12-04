#!/bin/sh
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
VAULT="$REPO_ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.vault"
BOT="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/cctv_bot_daemon.sh"
REC="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/cloud_cam_recorder_daemon.sh"
INITF="$REPO_ROOT/luci-app-doanduy-modem/root/etc/init.d/cloud_cam_nvr"
UIJS="$REPO_ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_sentinel.js"

# 1. Syntax checks
for f in "$VAULT" "$BOT" "$REC" "$INITF"; do
	sh -n "$f"
done
if command -v node >/dev/null 2>&1; then
	node --check "$UIJS"
fi

# 2. Verify 45MB cap (-fs 47185920) in recorder daemon & immediate rm -f after ok:true in bot daemon
grep -q -- '-fs 47185920' "$REC"
grep -q 'rm -f "\$video_file"' "$BOT"

# 3. Functional test of cctv_bot_daemon.sh: archive to local NAS + immediate delete after Telegram ok:true
TMP_T="/tmp/cam_sentinel_test_$$"
trap 'rm -rf "$TMP_T"' EXIT INT TERM
mkdir -p "$TMP_T/bin" "$TMP_T/cache/cam1" "$TMP_T/nas"

cat > "$TMP_T/bin/uci" << 'EOF'
#!/bin/sh
if [ "$1" = "-c" ]; then shift 2; fi
[ "$1" = "-q" ] && shift
[ "$1" = "get" ] || exit 0
case "$2" in
	camera.cam1.nas_path) echo "$TEST_NAS_DIR" ;;
	camera.cam1.name|cctv_bot.cam1.name) echo "Cam Cong Test" ;;
	cctv_bot.cam1.push_tg|cctv_bot.global.push_to_telegram) echo "1" ;;
	cctv_bot.cam1.bot_token) echo "999999:TEST_TOKEN" ;;
	cctv_bot.cam1.chat_id) echo "123456" ;;
esac
EOF
cat > "$TMP_T/bin/curl" << 'EOF'
#!/bin/sh
cfg=""
case " $* " in
	*" -K - "*) cfg=$(cat) ;;
esac
echo "ARGV:$* | STDIN:$cfg" >> "$TEST_LOG_CURL"
echo '{"ok":true,"result":{"message_id":42}}'
EOF
cat > "$TMP_T/bin/adb" << 'EOF'
#!/bin/sh
echo "$*" >> "$TEST_LOG_ADB"
exit 0
EOF
cat > "$TMP_T/bin/flock" << 'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TMP_T/bin/uci" "$TMP_T/bin/curl" "$TMP_T/bin/adb" "$TMP_T/bin/flock"

dd if=/dev/zero of="$TMP_T/cache/cam1/Clip_120000.mkv" bs=1024 count=16 >/dev/null 2>&1
TEST_LOG_CURL="$TMP_T/curl.log" CCTV_ALLOW_UNMOUNTED_LOCAL=1 TEST_NAS_DIR="$TMP_T/nas" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_120000.mkv"

day_dir=$(date '+%Y-%m-%d')
[ -f "$TMP_T/nas/cam1/$day_dir/Clip_120000.mkv" ]
[ ! -e "$TMP_T/cache/cam1/Clip_120000.mkv" ]

# 3b. Verify unmounted /mnt/unmounted_usb/CCTV does NOT create dirs on root/overlay
dd if=/dev/zero of="$TMP_T/cache/cam1/Clip_120500.mkv" bs=1024 count=8 >/dev/null 2>&1
TEST_LOG_CURL="$TMP_T/curl.log" TEST_NAS_DIR="/mnt/nonexistent_usb_test_$$/CCTV" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_120500.mkv"
[ ! -d "/mnt/nonexistent_usb_test_$$" ]
[ ! -e "$TMP_T/cache/cam1/Clip_120500.mkv" ]

# 3c. Verify Wi-Fi Phone FTP NAS uses --ftp-create-dirs, -g, and -K - stdin (no URL/creds in argv) and deletes temp clip
dd if=/dev/zero of="$TMP_T/cache/cam1/Clip_121000.mkv" bs=1024 count=8 >/dev/null 2>&1
TEST_LOG_CURL="$TMP_T/curl_ftp.log" TEST_NAS_DIR="ftp://nasuser:nassecret@192.168.1.150:2121/CCTV" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_121000.mkv"
grep -q -- '--ftp-create-dirs' "$TMP_T/curl_ftp.log"
grep -q -- '-K -' "$TMP_T/curl_ftp.log"
grep -q 'STDIN:url = "ftp://nasuser:nassecret@192.168.1.150:2121/CCTV/cam1/' "$TMP_T/curl_ftp.log"
! awk -F' \\| STDIN:' '{print $1}' "$TMP_T/curl_ftp.log" | grep -q 'nassecret'
[ ! -e "$TMP_T/cache/cam1/Clip_121000.mkv" ]

# 3d. Verify ADB wired Android NAS runs adb push and deletes temp clip
dd if=/dev/zero of="$TMP_T/cache/cam1/Clip_121500.mkv" bs=1024 count=8 >/dev/null 2>&1
TEST_LOG_CURL="$TMP_T/curl.log" TEST_LOG_ADB="$TMP_T/adb.log" TEST_NAS_DIR="adb://PHONE123/sdcard/CCTV" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_ADB_BIN="$TMP_T/bin/adb" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_121500.mkv"
grep -q -- '-s PHONE123 push' "$TMP_T/adb.log"
[ ! -e "$TMP_T/cache/cam1/Clip_121500.mkv" ]

# 4. Verify sendDocument fallback when sendVideo fails (and token is passed via -K - stdin, NOT argv!), AND failed upload cap on /tmp
cat > "$TMP_T/bin/curl" << 'EOF'
#!/bin/sh
cfg=""
case " $* " in
	*" -K - "*) cfg=$(cat) ;;
esac
echo "$* $cfg" >> "$TEST_LOG_FALLBACK"
case "$* $cfg" in
	*/sendDocument*) echo '{"ok":true,"result":{"message_id":43}}' ;;
	*) echo '{"ok":false,"description":"Bad Request: wrong file"}' ;;
esac
EOF
chmod +x "$TMP_T/bin/curl"
dd if=/dev/zero of="$TMP_T/cache/cam1/Clip_122000.mkv" bs=1024 count=8 >/dev/null 2>&1
TEST_LOG_FALLBACK="$TMP_T/fallback.log" TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_122000.mkv"
grep -q '/sendVideo' "$TMP_T/fallback.log"
grep -q '/sendDocument' "$TMP_T/fallback.log"
grep -q -- '-K -' "$TMP_T/fallback.log"
[ ! -e "$TMP_T/cache/cam1/Clip_122000.mkv" ]

# 5. Verify failed Telegram upload preserves file for retry up to /tmp max=1 cap
printf '#!/bin/sh\necho "{\"ok\":false,\"error_code\":500}"\n' > "$TMP_T/bin/curl"
chmod +x "$TMP_T/bin/curl"
mkdir -p "$TMP_T/tmp/cam1"
dd if=/dev/zero of="$TMP_T/tmp/cam1/Clip_010000.mkv" bs=1024 count=8 >/dev/null 2>&1
sleep 1
dd if=/dev/zero of="$TMP_T/tmp/cam1/Clip_020000.mkv" bs=1024 count=8 >/dev/null 2>&1
TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/tmp/cam1/Clip_020000.mkv" && exit 1 || true
[ -f "$TMP_T/tmp/cam1/Clip_020000.mkv" ]

echo "Scenario 04 Camera Sentinel checks passed (Wired + Wi-Fi FTP + ADB NAS + Anti-Overlay + 45MB Telegram delete-after-send)."
