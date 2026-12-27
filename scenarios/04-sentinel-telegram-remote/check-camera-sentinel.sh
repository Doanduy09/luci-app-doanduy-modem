#!/bin/sh
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
VAULT="$REPO_ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.vault"
REMOTE="$REPO_ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.remote"
BOT="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/cctv_bot_daemon.sh"
REC="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/cloud_cam_recorder_daemon.sh"
INITF="$REPO_ROOT/luci-app-doanduy-modem/root/etc/init.d/cloud_cam_nvr"
UIJS="$REPO_ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_sentinel.js"

# 1. Syntax checks
for f in "$VAULT" "$REMOTE" "$BOT" "$REC" "$INITF"; do
	sh -n "$f"
done
if command -v node >/dev/null 2>&1; then
	node --check "$UIJS"
fi

# 2. Verify 45MB cap (47185920) in recorder daemon, no ICMP ping gate, & immediate rm -f after ok:true in bot daemon
grep -q 'seg_fs=47185920' "$REC"
grep -q -- '-fs "${max_fs:-47185920}"' "$REC"
{ _ng_rc=0; grep -qE '(^|[[:space:]|&;])ping[[:space:]]+-c' "$REC" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:23)" >&2; exit 1; }; }
grep -q 'rm -f "\$video_file"' "$BOT"

# 3. Functional test of cctv_bot_daemon.sh: archive to local NAS + immediate delete after Telegram ok:true
TMP_T="/tmp/cam_sentinel_test_$$"
trap 'rm -rf "$TMP_T"' EXIT INT TERM
mkdir -p "$TMP_T/bin" "$TMP_T/cache/cam1" "$TMP_T/nas" "$TMP_T/lock" "$TMP_T/run"

cat > "$TMP_T/bin/uci" << 'EOF'
#!/bin/sh
if [ "$1" = "-c" ]; then shift 2; fi
[ "$1" = "-q" ] && shift
[ "$1" = "get" ] || exit 0
case "$2" in
	camera.cam1) echo "camera" ;;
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
k_file=""
is_head=0
is_list=0
ftp_mkdirs=0
up_file=""
want_k=0
q_cmds=""
want_q=0
prev_k=""
for a in "$@"; do
	if [ "$want_k" -eq 1 ]; then
		k_file="$a"
		want_k=0
		continue
	fi
	if [ "$want_q" -eq 1 ]; then
		q_cmds="${q_cmds}
${a}"
		want_q=0
		continue
	fi
	case "$a" in
		-K) want_k=1 ;;
		-I) is_head=1 ;;
		-l|--list-only) is_list=1 ;;
		--ftp-create-dirs) ftp_mkdirs=1 ;;
		-Q) want_q=1 ;;
		-T) prev_k="T" ;;
		*)
			if [ "$prev_k" = "T" ]; then
				up_file="$a"
				prev_k=""
			fi
			;;
	esac
done
if [ "$k_file" = "-" ]; then
	cfg=$(cat)
elif [ -n "$k_file" ] && [ -f "$k_file" ]; then
	cfg=$(cat "$k_file")
fi
echo "ARGV:$* | STDIN:$cfg" >> "$TEST_LOG_CURL"
url_val=$(printf '%s\n' "$cfg" | sed -n 's/^url = "\(.*\)"$/\1/p' | head -n 1)
case "$url_val" in
	ftp://*|ftps://*)
		ftp_dir="${TEST_FTP_STORE:-${TMP_T:-/tmp}/ftp_store}"
		mkdir -p "$ftp_dir"
		rel_p=$(printf '%s' "$url_val" | sed 's#^ftps\?://[^/]*##')
		tgt_p="${ftp_dir}${rel_p}"
		if [ -n "$q_cmds" ]; then
			rnfr=""
			while IFS= read -r qc; do
				[ -n "$qc" ] || continue
				case "$qc" in
					MKD\ *)
						lk_d="${tgt_p%/}/${qc#MKD }"
						mkdir -p "$(dirname "$lk_d")"
						mkdir "$lk_d" 2>/dev/null || exit 55
						;;
					-RMD\ *|RMD\ *)
						lk_n="${qc#*RMD }"
						rmdir "${tgt_p%/}/${lk_n}" 2>/dev/null || true
						;;
					RNFR\ *) rnfr="${tgt_p%/}/${qc#RNFR }" ;;
					RNTO\ *)
						if [ -n "$rnfr" ] && [ -f "$rnfr" ]; then
							mv -f "$rnfr" "${tgt_p%/}/${qc#RNTO }"
						else
							exit 55
						fi
						;;
					-DELE\ *|DELE\ *)
						rm -f "${tgt_p%/}/${qc#*DELE }" 2>/dev/null || true
						;;
				esac
			done <<EOF_QC
$q_cmds
EOF_QC
			exit 0
		fi
		if [ -n "$up_file" ]; then
			mkdir -p "$(dirname "$tgt_p")"
			cp -f "$up_file" "$tgt_p"
			exit 0
		fi
		if [ "$is_head" -eq 1 ]; then
			[ -f "$tgt_p" ] && exit 0 || exit 19
		fi
		if [ "$up_file" = "" ] && [ "$is_head" -eq 0 ] && { [ "$is_list" -eq 1 ] || [ "$ftp_mkdirs" -eq 1 ]; }; then
			if [ "$ftp_mkdirs" -eq 1 ]; then
				mkdir -p "$tgt_p"
			fi
			if [ -d "$tgt_p" ]; then
				[ "$is_list" -eq 1 ] && ls -1 "$tgt_p" 2>/dev/null || true
				exit 0
			fi
			exit 19
		fi
		[ -f "$tgt_p" ] && { cat "$tgt_p"; exit 0; } || exit 19
		;;
esac
echo '{"ok":true,"result":{"message_id":42}}'
EOF
cat > "$TMP_T/bin/adb" << 'EOF'
#!/bin/sh
echo "$*" >> "$TEST_LOG_ADB"
exit 0
EOF
chmod +x "$TMP_T/bin/uci" "$TMP_T/bin/curl" "$TMP_T/bin/adb"

mk_test_clip() {
	local p="$1" cnt="${2:-8}" sec="${3:-cam1}"
	dd if=/dev/zero of="$p" bs=1024 count="$cnt" >/dev/null 2>&1
	printf 'REC_CAM_SEC=%s\nREC_CAM_MAC=\nREC_CAM_IP=\nREC_RTSP_HASH=EMPTY\n' "$sec" > "$(dirname "$p")/.$(basename "$p").id"
}

mk_test_clip "$TMP_T/cache/cam1/Clip_120000.mkv" 16 cam1
CCTV_LOCK_DIR="$TMP_T/lock" TEST_LOG_CURL="$TMP_T/curl.log" CCTV_ALLOW_UNMOUNTED_LOCAL=1 TEST_NAS_DIR="$TMP_T/nas" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_120000.mkv"

day_dir=$(date '+%Y-%m-%d')
ls "$TMP_T/nas/cam1/$day_dir"/Clip_120000*.mkv >/dev/null 2>&1
[ ! -e "$TMP_T/cache/cam1/Clip_120000.mkv" ]

# 3a-sec. Verify missing or symlinked .id sidecar fails closed and quarantines clip!
dd if=/dev/zero of="$TMP_T/cache/cam1/Clip_nosidecar.mkv" bs=1024 count=8 >/dev/null 2>&1
_ns_rc=0
CCTV_LOCK_DIR="$TMP_T/lock" TEST_LOG_CURL="$TMP_T/curl_ns.log" CCTV_ALLOW_UNMOUNTED_LOCAL=1 TEST_NAS_DIR="$TMP_T/nas" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_nosidecar.mkv" || _ns_rc=$?
[ "$_ns_rc" -eq 2 ]
[ ! -e "$TMP_T/cache/cam1/Clip_nosidecar.mkv" ]
[ ! -e "$TMP_T/curl_ns.log" ]

# 3b. N07: Verify unmounted /mnt/unmounted_usb/CCTV does NOT create dirs on root/overlay, returns non-zero, and PRESERVES clip!
mk_test_clip "$TMP_T/cache/cam1/Clip_120500.mkv" 8 cam1
! CCTV_LOCK_DIR="$TMP_T/lock" TEST_LOG_CURL="$TMP_T/curl.log" TEST_NAS_DIR="/mnt/nonexistent_usb_test_$$/CCTV" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_120500.mkv"
[ ! -d "/mnt/nonexistent_usb_test_$$" ]
[ -f "$TMP_T/cache/cam1/Clip_120500.mkv" ]

# 3c. Verify Wi-Fi Phone FTP NAS uses --ftp-create-dirs, -g, and -K - stdin (no URL/creds in argv) and deletes temp clip
mk_test_clip "$TMP_T/cache/cam1/Clip_121000.mkv" 8 cam1
TEST_FTP_STORE="$TMP_T/ftp_store" CCTV_LOCK_DIR="$TMP_T/lock" TEST_LOG_CURL="$TMP_T/curl_ftp.log" TEST_NAS_DIR="ftp://nasuser:nassecret@192.168.1.150:2121/CCTV" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_121000.mkv"
grep -q -- '--ftp-create-dirs' "$TMP_T/curl_ftp.log"
grep -q -- '-K -' "$TMP_T/curl_ftp.log"
grep -q 'STDIN:url = "ftp://nasuser:nassecret@192.168.1.150:2121/CCTV/cam1/' "$TMP_T/curl_ftp.log"
! awk -F' \\| STDIN:' '{print $1}' "$TMP_T/curl_ftp.log" | grep -q 'nassecret'
[ ! -e "$TMP_T/cache/cam1/Clip_121000.mkv" ]

# 3d. Verify ADB wired Android NAS runs adb push and deletes temp clip
mk_test_clip "$TMP_T/cache/cam1/Clip_121500.mkv" 8 cam1
CCTV_LOCK_DIR="$TMP_T/lock" TEST_LOG_CURL="$TMP_T/curl.log" TEST_LOG_ADB="$TMP_T/adb.log" TEST_NAS_DIR="adb://PHONE123/sdcard/CCTV" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_ADB_BIN="$TMP_T/bin/adb" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_121500.mkv"
grep -q -- '-s PHONE123 push' "$TMP_T/adb.log"
[ ! -e "$TMP_T/cache/cam1/Clip_121500.mkv" ]

# 4. Verify sendDocument fallback when sendVideo fails (and token is passed via -K <cfg> / stdin, NOT argv!), AND failed upload cap on /tmp
cat > "$TMP_T/bin/curl" << 'EOF'
#!/bin/sh
cfg=""
want_k=0
for a in "$@"; do
	if [ "$want_k" -eq 1 ]; then
		if [ "$a" = "-" ]; then
			cfg="${cfg}
$(cat)"
		elif [ -f "$a" ]; then
			cfg="${cfg}
$(cat "$a")"
		fi
		want_k=0
		continue
	fi
	case "$a" in
		-K) want_k=1 ;;
	esac
done
echo "$* $cfg" >> "$TEST_LOG_FALLBACK"
case "$* $cfg" in
	*/sendDocument*) echo '{"ok":true,"result":{"message_id":43}}' ;;
	*) echo '{"ok":false,"description":"Bad Request: wrong file"}' ;;
esac
EOF
chmod +x "$TMP_T/bin/curl"
mk_test_clip "$TMP_T/cache/cam1/Clip_122000.mkv" 8 cam1
CCTV_LOCK_DIR="$TMP_T/lock" TEST_LOG_FALLBACK="$TMP_T/fallback.log" TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_122000.mkv"
grep -q '/sendVideo' "$TMP_T/fallback.log"
grep -q '/sendDocument' "$TMP_T/fallback.log"
grep -q -- ' -K ' "$TMP_T/fallback.log"
! grep -q '999999:TEST_TOKEN' "$TMP_T/fallback.log" || grep -q 'https://api.telegram.org/bot999999:TEST_TOKEN/send' "$TMP_T/fallback.log"
[ ! -e "$TMP_T/cache/cam1/Clip_122000.mkv" ]

# 5. Verify failed Telegram upload preserves file for retry up to /tmp max=1 cap
printf '#!/bin/sh\necho "{\"ok\":false,\"error_code\":500}"\n' > "$TMP_T/bin/curl"
chmod +x "$TMP_T/bin/curl"
mkdir -p "$TMP_T/tmp/cam1"
mk_test_clip "$TMP_T/tmp/cam1/Clip_010000.mkv" 8 cam1
sleep 1
mk_test_clip "$TMP_T/tmp/cam1/Clip_020000.mkv" 8 cam1
CCTV_LOCK_DIR="$TMP_T/lock" TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl" CCTV_UCI_CONFDIR="$TMP_T" \
	sh "$BOT" dispatch_video cam1 "$TMP_T/tmp/cam1/Clip_020000.mkv" && exit 1 || true
[ -f "$TMP_T/tmp/cam1/Clip_020000.mkv" ]

# 6. Verify busy uploader concurrency (real flock): slow clip #1 does NOT stall clip #2, duplicate clip #1 exits 75 immediately
if command -v flock >/dev/null 2>&1; then
	cat > "$TMP_T/bin/curl_slow" << 'EOF'
#!/bin/sh
case " $* " in
	*"Clip_slow.mkv"*) sleep 3 ;;
esac
echo '{"ok":true,"result":{"message_id":99}}'
EOF
	chmod +x "$TMP_T/bin/curl_slow"
	mk_test_clip "$TMP_T/cache/cam1/Clip_slow.mkv" 8 cam1
	mk_test_clip "$TMP_T/cache/cam1/Clip_fast.mkv" 8 cam1
	CCTV_LOCK_DIR="$TMP_T/lock" CCTV_MAX_CONCURRENT=2 TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl_slow" CCTV_UCI_CONFDIR="$TMP_T" \
		sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_slow.mkv" &
	_slow_pid=$!
	sleep 1
	# Duplicate claim of Clip_slow.mkv must fail fast with exit 75
	_dup_rc=0
	CCTV_LOCK_DIR="$TMP_T/lock" CCTV_MAX_CONCURRENT=2 TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl_slow" CCTV_UCI_CONFDIR="$TMP_T" \
		sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_slow.mkv" || _dup_rc=$?
	[ "$_dup_rc" -eq 75 ]
	# Independent Clip_fast.mkv must complete immediately while Clip_slow.mkv is still running
	CCTV_LOCK_DIR="$TMP_T/lock" CCTV_MAX_CONCURRENT=2 TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl_slow" CCTV_UCI_CONFDIR="$TMP_T" \
		sh "$BOT" dispatch_video cam1 "$TMP_T/cache/cam1/Clip_fast.mkv"
	[ ! -e "$TMP_T/cache/cam1/Clip_fast.mkv" ]
	wait "$_slow_pid"
	[ ! -e "$TMP_T/cache/cam1/Clip_slow.mkv" ]
fi

# 7. Verify orphan .part sweep across multiple known cache roots EXCLUDING active open writer (/proc/*/fd)
mkdir -p "$TMP_T/cache_old/cam1" "$TMP_T/cache_cur/cam1"
printf '%s\n' "$TMP_T/cache_old" "$TMP_T/cache_cur" > "$TMP_T/run/cctv_known_roots"
dd if=/dev/zero of="$TMP_T/cache_old/cam1/Clip_orphan.mkv.part" bs=1024 count=4 >/dev/null 2>&1
dd if=/dev/zero of="$TMP_T/cache_cur/cam1/Clip_active.mkv.part" bs=1024 count=4 >/dev/null 2>&1
# Keep Clip_active.mkv.part open in an active background process (no active tracker file — pure /proc/*/fd protection!)
( exec 3>>"$TMP_T/cache_cur/cam1/Clip_active.mkv.part"; sleep 5 ) &
_writer_pid=$!
sleep 1
CCTV_RUN_DIR="$TMP_T/run" CCTV_LOCK_DIR="$TMP_T/lock" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" \
	sh "$REC" sweep_orphans
[ ! -e "$TMP_T/cache_old/cam1/Clip_orphan.mkv.part" ]
[ -f "$TMP_T/cache_cur/cam1/Clip_active.mkv.part" ]
kill "$_writer_pid" 2>/dev/null || true
wait "$_writer_pid" 2>/dev/null || true

# 8. Verify ICMP-silent RTSP camera resolution, MAC-bound lease repair with implicit port, and NO patchCamera when unchanged
mkdir -p "$TMP_T/s04_icmp/bin" "$TMP_T/s04_icmp/cfg"
cat > "$TMP_T/s04_icmp/bin/ping" << 'EOF'
#!/bin/sh
exit 1
EOF
cat > "$TMP_T/s04_icmp/bin/ip" << 'EOF'
#!/bin/sh
exit 0
EOF
cat > "$TMP_T/s04_icmp/bin/uci" << 'EOF'
#!/bin/sh
[ "$1" = "-q" ] && shift
[ "$1" = "get" ] || exit 0
case "$2" in
	camera.cam1.ip) echo "${TEST_CAM_IP}" ;;
	camera.cam1.rtsp_url) echo "${TEST_CAM_RTSP}" ;;
	camera.cam1.mac) echo "a0:bd:1d:d5:2e:e6" ;;
	camera.cam1.port) echo "554" ;;
esac
EOF
cat > "$TMP_T/s04_icmp/bin/probe_tcp" << 'EOF'
#!/bin/sh
[ "$1" = "$TEST_LIVE_RTSP_IP" ] && [ "$2" = "554" ]
EOF
cat > "$TMP_T/s04_icmp/bin/jsonfilter" << 'EOF'
#!/bin/sh
[ -x /usr/bin/jsonfilter ] && exec /usr/bin/jsonfilter "$@"
[ -x /bin/jsonfilter ] && exec /bin/jsonfilter "$@"
if command -v python3 >/dev/null 2>&1; then
	python3 -c '
import json, re, sys
args = sys.argv[1:]
inp = open(args[args.index("-i") + 1], "r", encoding="utf-8").read() if "-i" in args else sys.stdin.read()
expr = args[args.index("-e") + 1] if "-e" in args else ""
obj = json.loads(inp or "{}")
key = re.sub(r"^[$@]\.", "", expr)
val = obj.get(key)
if val is not None:
    sys.stdout.write("true" if val is True else ("false" if val is False else str(val)))
' "$@"
elif command -v node >/dev/null 2>&1 || [ -x /usr/local/bin/node ]; then
	_nb=$(command -v node 2>/dev/null || echo /usr/local/bin/node)
	"$_nb" -e '
		const fs=require("fs");
		const args=process.argv.slice(1);
		const iIdx=args.indexOf("-i");
		const inp=(iIdx>=0 && args[iIdx+1])?fs.readFileSync(args[iIdx+1],"utf8"):fs.readFileSync(0,"utf8");
		const eIdx=args.indexOf("-e");
		const key=(eIdx>=0?args[eIdx+1]:"").replace(/^[\$@]\./,"");
		const obj=JSON.parse(inp||"{}");
		if (obj[key]!==undefined) process.stdout.write(String(obj[key]));
	' "$@"
fi
EOF
cat > "$TMP_T/s04_icmp/jshn.sh" << 'EOF'
json_init() { _J="{"; _JC=0; }
_jsep() { [ "$_JC" -gt 0 ] && _J="${_J},"; _JC=$((_JC + 1)); }
json_add_int() { _jsep; _J="${_J}\"$1\":$2"; }
json_add_boolean() { _jsep; if [ "$2" = "1" ] || [ "$2" = "true" ]; then _J="${_J}\"$1\":true"; else _J="${_J}\"$1\":false"; fi; }
json_add_string() { _jsep; _v=$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g'); _J="${_J}\"$1\":\"${_v}\""; }
json_dump() { printf '%s}\n' "$_J"; }
EOF
cat > "$TMP_T/s04_icmp/bin/mock_vault" << 'EOF'
#!/bin/sh
cat > "$TEST_PATCH_PAYLOAD"
echo '{"success":true,"revision":2}'
EOF
chmod +x "$TMP_T/s04_icmp/bin/ping" "$TMP_T/s04_icmp/bin/ip" "$TMP_T/s04_icmp/bin/uci" "$TMP_T/s04_icmp/bin/probe_tcp" "$TMP_T/s04_icmp/bin/jsonfilter" "$TMP_T/s04_icmp/bin/mock_vault"

# 8a. ICMP-silent camera at unchanged IP .229 -> succeeds WITHOUT calling patchCamera!
rm -f "$TMP_T/s04_icmp/patch.json"
: > "$TMP_T/s04_icmp/leases"
_got_ip=$(TEST_CAM_IP="192.168.1.229" TEST_CAM_RTSP="rtsp://admin:pass@192.168.1.229/cam/realmonitor?channel=1" \
	TEST_LIVE_RTSP_IP="192.168.1.229" TEST_PATCH_PAYLOAD="$TMP_T/s04_icmp/patch.json" \
	DOANDUY_UCI_CFG_DIR="$TMP_T/s04_icmp/cfg" CCTV_UCI_CONFDIR="$TMP_T/s04_icmp/cfg" VAULT_MULTI_FILE="$TMP_T/s04_icmp/vault.json" \
	DOANDUY_JSHN_SH="$TMP_T/s04_icmp/jshn.sh" DOANDUY_VAULT_BIN="$TMP_T/s04_icmp/bin/mock_vault" \
	CCTV_TCP_PROBE_CMD="$TMP_T/s04_icmp/bin/probe_tcp" CCTV_DHCP_LEASES="$TMP_T/s04_icmp/leases" \
	CCTV_ARP_FILE="$TMP_T/s04_icmp/leases" CCTV_PATH_PREFIX="$TMP_T/s04_icmp/bin" PATH="$TMP_T/s04_icmp/bin:$PATH" \
	sh "$REC" resolve_ip cam1)
[ "$_got_ip" = "192.168.1.229" ]
[ ! -f "$TMP_T/s04_icmp/patch.json" ]

# 8b. MAC moved to .235 (implicit port RTSP URL preserved!) even if old IP .229 was reassigned to another MAC
printf '9999 a0:bd:1d:d5:2e:e6 192.168.1.235 cam1 *\n9999 11:22:33:44:55:66 192.168.1.229 phone *\n' > "$TMP_T/s04_icmp/leases"
_got_ip=$(TEST_CAM_IP="192.168.1.229" TEST_CAM_RTSP="rtsp://admin:pass@192.168.1.229/cam/realmonitor?channel=1" \
	TEST_LIVE_RTSP_IP="192.168.1.235" TEST_PATCH_PAYLOAD="$TMP_T/s04_icmp/patch.json" \
	DOANDUY_UCI_CFG_DIR="$TMP_T/s04_icmp/cfg" CCTV_UCI_CONFDIR="$TMP_T/s04_icmp/cfg" VAULT_MULTI_FILE="$TMP_T/s04_icmp/vault.json" \
	DOANDUY_JSHN_SH="$TMP_T/s04_icmp/jshn.sh" DOANDUY_VAULT_BIN="$TMP_T/s04_icmp/bin/mock_vault" \
	CCTV_TCP_PROBE_CMD="$TMP_T/s04_icmp/bin/probe_tcp" CCTV_DHCP_LEASES="$TMP_T/s04_icmp/leases" \
	CCTV_ARP_FILE="$TMP_T/s04_icmp/leases" CCTV_PATH_PREFIX="$TMP_T/s04_icmp/bin" PATH="$TMP_T/s04_icmp/bin:$PATH" \
	sh "$REC" resolve_ip cam1)
[ "$_got_ip" = "192.168.1.235" ]
grep -q '"new_ip":"192.168.1.235"' "$TMP_T/s04_icmp/patch.json"
grep -q '"new_rtsp":"rtsp://admin:pass@192.168.1.235/cam/realmonitor?channel=1"' "$TMP_T/s04_icmp/patch.json"

# 9. Verify Vault patchCamera UCI-only hydration, no-op revision preservation, and malformed Vault refusal
if command -v ucode >/dev/null 2>&1 || command -v node >/dev/null 2>&1; then
	mkdir -p "$TMP_T/vtest/bin" "$TMP_T/vtest/etc" "$TMP_T/vtest/lock"
	cp "$TMP_T/s04_icmp/bin/jsonfilter" "$TMP_T/vtest/bin/jsonfilter"
	cat > "$TMP_T/vtest/bin/fsync" << 'EOF'
#!/bin/sh
exit 0
EOF
	chmod +x "$TMP_T/vtest/bin/fsync"
	if ! command -v ucode >/dev/null 2>&1; then
		# Lightweight Node-backed ucode shim ONLY when host lacks OpenWrt ucode binary
		cat > "$TMP_T/vtest/bin/ucode" << 'EOF'
#!/usr/bin/env node
const fs = require('fs');
const path = require('path');
const cp = require('child_process');
const rawArgs = process.argv.slice(2);
let code = '', scriptArgs = [];
if (rawArgs[0] === '-e') {
	code = rawArgs[1] || '';
	scriptArgs = rawArgs.slice(2);
} else if (rawArgs[0] === '-') {
	code = fs.readFileSync(0, 'utf8');
	scriptArgs = rawArgs.slice(1);
} else {
	code = fs.readFileSync(rawArgs[0], 'utf8');
	scriptArgs = rawArgs.slice(1);
}
// Transpile ucode idioms used in doanduy.vault to JS
code = code
	.replace(/^\s*import\s*\{[^}]*\}\s*from\s*['"]fs['"];\s*$/gm, '')
	.replace(/for\s*\(\s*let\s+([A-Za-z0-9_]+)\s+in\s+/g, 'for (let $1 of ')
	.replace(/\[\^\[:space:\]\]/g, '\\S')
	.replace(/\[\[:space:\]\]/g, '\\s')
	.replace(/\b0600\b/g, '0o600')
	.replace(/\b0700\b/g, '0o700');
let _lastErr = null;
const uciShim = {
	cursor: (confDir) => {
		const loaded = {};
		const pending = {};
		const deleted = {};
		const parsePkg = (txt) => {
			const out = {};
			let cur = null, idx = 0;
			for (const raw of String(txt || '').split(/\r?\n/)) {
				const l = raw.trim();
				if (!l || l.startsWith('#') || /^package\s+\S+/.test(l)) continue;
				let m;
				if ((m = l.match(/^config\s+([A-Za-z0-9_]+)(?:\s+(?:'([^']*)'|"([^"]*)"|([^\s'"]+)))?$/))) {
					const nm = m[2] || m[3] || m[4] || '';
					const name = nm || ('cfg' + String(idx).padStart(4, '0'));
					cur = { '.type': m[1], '.name': name, '.anonymous': !nm, '.index': idx++ };
					out[name] = cur;
				} else if (cur && (m = l.match(/^option\s+([A-Za-z0-9_]+)\s+(.*)$/))) {
					let v = m[2].trim();
					if (v.startsWith("'")) {
						if (!v.endsWith("'") || v.length < 2) return null;
						v = v.slice(1, -1).replace(/'\\''/g, "'");
					} else if (v.startsWith('"')) {
						if (!v.endsWith('"') || v.length < 2) return null;
						v = v.slice(1, -1);
					}
					cur[m[1]] = v;
				} else if (cur && (m = l.match(/^list\s+([A-Za-z0-9_]+)\s+(.*)$/))) {
					let v = m[2].trim();
					if (v.startsWith("'")) {
						if (!v.endsWith("'") || v.length < 2) return null;
						v = v.slice(1, -1).replace(/'\\''/g, "'");
					} else if (v.startsWith('"')) {
						if (!v.endsWith('"') || v.length < 2) return null;
						v = v.slice(1, -1);
					}
					if (!Array.isArray(cur[m[1]])) cur[m[1]] = [];
					cur[m[1]].push(v);
				} else {
					return null;
				}
			}
			return out;
		};
		return {
			load: (pkg) => {
				try {
					const txt = fs.readFileSync(path.join(confDir, pkg), 'utf8');
					const parsed = parsePkg(txt);
					if (!parsed) return false;
					loaded[pkg] = { txt, map: parsed };
					pending[pkg] = {};
					deleted[pkg] = { secs: {}, opts: {} };
					return true;
				} catch (e) { return false; }
			},
			get_all: (pkg) => (loaded[pkg] ? loaded[pkg].map : null),
			set: (pkg, sec, optOrType, val) => {
				if (!loaded[pkg]) return false;
				if (val === undefined) {
					if (!loaded[pkg].map[sec]) {
						loaded[pkg].map[sec] = { '.type': String(optOrType), '.name': sec, '.anonymous': false, '.index': Object.keys(loaded[pkg].map).length };
						if (!pending[pkg][sec]) pending[pkg][sec] = {};
						pending[pkg][sec]['.type'] = String(optOrType);
					}
					delete deleted[pkg].secs[sec];
					return true;
				}
				if (!pending[pkg][sec]) pending[pkg][sec] = {};
				pending[pkg][sec][optOrType] = String(val);
				if (deleted[pkg].opts[sec]) delete deleted[pkg].opts[sec][optOrType];
				if (loaded[pkg].map[sec]) loaded[pkg].map[sec][optOrType] = String(val);
				return true;
			},
			delete: (pkg, sec, opt) => {
				if (!loaded[pkg]) return false;
				if (opt === undefined || opt === null) {
					deleted[pkg].secs[sec] = true;
					delete loaded[pkg].map[sec];
					delete pending[pkg][sec];
					return true;
				}
				if (!deleted[pkg].opts[sec]) deleted[pkg].opts[sec] = {};
				deleted[pkg].opts[sec][opt] = true;
				if (pending[pkg][sec]) delete pending[pkg][sec][opt];
				if (loaded[pkg].map[sec]) delete loaded[pkg].map[sec][opt];
				return true;
			},
			commit: (pkg) => {
				if (!loaded[pkg]) return false;
				const edits = pending[pkg] || {};
				const dels = deleted[pkg] || { secs: {}, opts: {} };
				const lines = loaded[pkg].txt.split(/\r?\n/);
				const out = [];
				let curSec = null, skipSec = false;
				const seen = {};
				const seenSecs = {};
				const flushMissing = () => {
					if (!curSec || skipSec || !edits[curSec]) return;
					for (const [k, v] of Object.entries(edits[curSec])) {
						if (k === '.type') continue;
						if (!seen[k]) out.push(`\toption ${k} '${String(v).replace(/'/g, "'\\''")}'`);
					}
				};
				for (const raw of lines) {
					const m = raw.trim().match(/^config\s+(\S+)(?:\s+['"]?([^'"\s]+)['"]?)?/);
					if (m) {
						flushMissing();
						curSec = m[2] || null;
						skipSec = !!(curSec && dels.secs[curSec]);
						if (curSec) seenSecs[curSec] = true;
						for (const k of Object.keys(seen)) delete seen[k];
						if (!skipSec) out.push(raw);
						continue;
					}
					if (skipSec) continue;
					const om = curSec && raw.match(/^(\s*option\s+)(\S+)\s+.*$/);
					if (om && dels.opts[curSec] && dels.opts[curSec][om[2]]) continue;
					if (om && edits[curSec] && Object.prototype.hasOwnProperty.call(edits[curSec], om[2])) {
						seen[om[2]] = true;
						out.push(`${om[1]}${om[2]} '${String(edits[curSec][om[2]]).replace(/'/g, "'\\''")}'`);
						continue;
					}
					out.push(raw);
				}
				flushMissing();
				for (const [sec, kv] of Object.entries(edits)) {
					if (seenSecs[sec] || dels.secs[sec]) continue;
					out.push('');
					out.push(`config ${kv['.type'] || 'section'} '${sec}'`);
					for (const [k, v] of Object.entries(kv)) {
						if (k === '.type') continue;
						out.push(`\toption ${k} '${String(v).replace(/'/g, "'\\''")}'`);
					}
				}
				fs.writeFileSync(path.join(confDir, pkg), out.join('\n') + '\n', 'utf8');
				return true;
			}
		};
	}
};
const api = {
	ARGV: scriptArgs,
	getenv: (k) => (Object.prototype.hasOwnProperty.call(process.env, k) ? process.env[k] : null),
	time: () => Math.floor(Date.now() / 1000),
	require: (m) => { if (m === 'uci') return uciShim; throw new Error('unsupported module: ' + m); },
	keys: (o) => Object.keys(o || {}),
	sort: (a, fn) => [...a].sort(fn),
	exit: (n) => process.exit(n || 0),
	stdin: { read: () => fs.readFileSync(0, 'utf8') },
	readfile: (p) => { _lastErr = null; try { return fs.readFileSync(p, 'utf8'); } catch (e) { _lastErr = e.message; return null; } },
	writefile: (p, d) => { _lastErr = null; try { fs.writeFileSync(p, d, 'utf8'); return d.length; } catch (e) { _lastErr = e.message; return null; } },
	mkdir: (p, m) => { _lastErr = null; try { fs.mkdirSync(p, { mode: m }); return true; } catch (e) { _lastErr = e.message; return false; } },
	stat: (p) => { _lastErr = null; if (p === '/usr/bin/fsync') return { size: 1, type: 'file', mtime: 0 }; try { const s = fs.statSync(p); s.type = s.isSymbolicLink() ? 'link' : (s.isDirectory() ? 'directory' : (s.isFile() ? 'file' : 'other')); s.mtime = Math.floor((s.mtimeMs || 0) / 1000); return s; } catch (e) { _lastErr = e.code === 'ENOENT' ? 'No such file or directory' : e.message; return null; } },
	lstat: (p) => { _lastErr = null; try { const s = fs.lstatSync(p); s.type = s.isSymbolicLink() ? 'link' : (s.isDirectory() ? 'directory' : (s.isFile() ? 'file' : 'other')); s.mtime = Math.floor((s.mtimeMs || 0) / 1000); return s; } catch (e) { _lastErr = e.code === 'ENOENT' ? 'No such file or directory' : e.message; return null; } },
	fdopen: (fd, _mode) => {
		const n = Number(fd);
		if (!Number.isInteger(n) || n < 0) return null;
		let pos = 0;
		return {
			seek: (p) => { pos = Number(p) || 0; return true; },
			truncate: (len) => { try { fs.ftruncateSync(n, Number(len) || 0); return true; } catch (e) { _lastErr = e.message; return false; } },
			write: (s) => { try { const b = Buffer.from(String(s), 'utf8'); const w = fs.writeSync(n, b, 0, b.length, pos); pos += w; return w; } catch (e) { _lastErr = e.message; return null; } },
			flush: () => { try { fs.fsyncSync(n); return true; } catch (e) { _lastErr = e.message; return false; } },
			close: () => true
		};
	},
	realpath: (p) => { _lastErr = null; try { return fs.realpathSync(p); } catch (e) { _lastErr = e.message; return null; } },
	lsdir: (p) => { _lastErr = null; try { return fs.readdirSync(p); } catch (e) { _lastErr = e.message; return null; } },
	error: () => _lastErr,
	chmod: (p, m) => { try { fs.chmodSync(p, m); return true; } catch (e) { _lastErr = e.message; return false; } },
	rename: (a, b) => { try { fs.renameSync(a, b); return true; } catch (e) { _lastErr = e.message; return false; } },
	unlink: (p) => { try { fs.unlinkSync(p); return true; } catch (e) { _lastErr = e.message; return false; } },
	dirname: (p) => path.dirname(p),
	system: (argv) => {
		if (!Array.isArray(argv) || !argv.length) return 1;
		if (argv[0] === 'fsync') return 0;
		const r = cp.spawnSync(argv[0], argv.slice(1), { stdio: 'ignore' });
		return r.status === null ? 1 : r.status;
	},
	json: (s) => JSON.parse(s),
	type: (v) => {
		if (v === null || v === undefined) return 'null';
		if (Array.isArray(v)) return 'array';
		if (typeof v === 'number') return Number.isInteger(v) ? 'int' : 'double';
		if (typeof v === 'boolean') return 'bool';
		return typeof v;
	},
	length: (x) => (x == null ? 0 : (x.length !== undefined ? x.length : Object.keys(x).length)),
	substr: (s, i, l) => (l === undefined ? String(s).substr(i) : String(s).substr(i, l)),
	split: (s, d) => String(s).split(d),
	join: (d, a) => a.join(d),
	slice: (a, i, j) => a.slice(i, j),
	splice: (a, i, n) => a.splice(i, n),
	unshift: (a, v) => a.unshift(v),
	push: (a, v) => a.push(v),
	match: (s, re) => String(s).match(re),
	replace: (s, re, r) => String(s).replace(re, r),
	trim: (s) => String(s || '').trim(),
	lc: (s) => String(s || '').toLowerCase(),
	ord: (s, i) => String(s).charCodeAt(i || 0),
	chr: (c) => String.fromCharCode(c),
	hex: (s) => parseInt(s, 16),
	index: (s, sub) => String(s).indexOf(sub),
	sprintf: (fmt, ...a) => {
		let idx = 0;
		return fmt.replace(/%([0-9]*[A-Za-z])/g, (_, t) => {
			const v = a[idx++];
			if (t === 'J') return JSON.stringify(v);
			if (t === '02X') return Number(v).toString(16).toUpperCase().padStart(2, '0');
			return String(v === undefined ? '' : v);
		});
	},
	printf: (fmt, ...a) => process.stdout.write(api.sprintf(fmt, ...a))
};
const fn = new Function(...Object.keys(api), code);
fn(...Object.values(api));
EOF
		chmod +x "$TMP_T/vtest/bin/ucode"
	fi

	# Setup UCI-only camera (like AX6600) while multi.json has NO cameras array
	cat > "$TMP_T/vtest/etc/camera" << 'EOF'
config settings 'settings'
	option enabled '1'
	option record_247 '1'

config camera 'cam1'
	option name 'Cam AX6600'
	option ip '192.168.1.229'
	option port '554'
	option username 'admin'
	option password 'secret'
	option rtsp_url 'rtsp://admin:secret@192.168.1.229:554/stream1'
	option enabled '1'
	option record_247 '1'

config camera 'cam2'
	option name 'Cam Gate'
	option ip '192.168.1.240'
	option port '554'
	option rtsp_url 'rtsp://admin:secret@192.168.1.240:554/stream1'
	option enabled '1'
	option record_247 '1'
EOF
	cat > "$TMP_T/vtest/etc/cctv_bot" << 'EOF'
config global 'global'
	option enabled '1'
EOF
	printf '{"revision":5,"tg_owner_name":"Anh Duy"}\n' > "$TMP_T/vtest/etc/multi.json"

	run_vault() {
		DOANDUY_JSHN_SH="$TMP_T/s04_icmp/jshn.sh" \
		VAULT_FILE="$TMP_T/vtest/etc/doanduy_vault" \
		MULTI_FILE="$TMP_T/vtest/etc/multi.json" \
		TG_CONF="$TMP_T/vtest/etc/tg.conf" \
		SECRETS_CONF="$TMP_T/vtest/etc/sec.conf" \
		PERS_CONF="$TMP_T/vtest/etc/pers.conf" \
		LEGACY_VAULT="$TMP_T/vtest/etc/leg.conf" \
		BOTS_JSON="$TMP_T/vtest/etc/bots.json" \
		CAMS_CONF="$TMP_T/vtest/etc/sentinel_cameras.conf" \
		VAULT_CAMERA_UCI="$TMP_T/vtest/etc/camera" \
		VAULT_CCTV_BOT_UCI="$TMP_T/vtest/etc/cctv_bot" \
		VAULT_GEMINI_KEY_FILE="$TMP_T/vtest/etc/gem.key" \
		VAULT_TS_KEY_FILE="$TMP_T/vtest/etc/ts.key" \
		VAULT_EMG_PHONE_FILE="$TMP_T/vtest/etc/emg.txt" \
		VAULT_LOCK="$TMP_T/vtest/lock/vault.lock" \
		DOANDUY_UCI_LOCK_DIR="$TMP_T/vtest/lock" \
		DOANDUY_UCI_CFG_DIR="$TMP_T/vtest/etc" \
		VAULT_COMMIT_JOURNAL="$TMP_T/vtest/etc/.commit.json" \
		VAULT_TEST_NO_DAEMON=1 \
		PATH="$TMP_T/vtest/bin:$PATH" \
		sh "$VAULT" call "$1"
	}

	# 9a. patchCamera on UCI-only camera hydrates multi.cameras and writes non-empty sentinel_cameras.conf (both cam1 & cam2!)
	_p1=$(printf '{"expected_revision":5,"cam_id":"cam1","expected_ip":"192.168.1.229","expected_rtsp":"rtsp://admin:secret@192.168.1.229:554/stream1","new_ip":"192.168.1.230","new_rtsp":"rtsp://admin:secret@192.168.1.230:554/stream1","clear_auto":0}\n' | run_vault patchCamera)
	echo "$_p1" | grep -Eq '"success":[[:space:]]*true'
	echo "$_p1" | grep -Eq '"revision":[[:space:]]*6'
	grep -q '192.168.1.230' "$TMP_T/vtest/etc/sentinel_cameras.conf"
	grep -q '192.168.1.240' "$TMP_T/vtest/etc/sentinel_cameras.conf"
	grep -Eq '"id":[[:space:]]*"cam1"' "$TMP_T/vtest/etc/multi.json"

	# 9b. Identical no-op patchCamera does NOT increment revision (stays 6)
	_p2=$(printf '{"expected_revision":6,"cam_id":"cam1","expected_ip":"192.168.1.230","expected_rtsp":"rtsp://admin:secret@192.168.1.230:554/stream1","new_ip":"192.168.1.230","new_rtsp":"rtsp://admin:secret@192.168.1.230:554/stream1","clear_auto":0}\n' | run_vault patchCamera)
	echo "$_p2" | grep -Eq '"unchanged":[[:space:]]*true'
	echo "$_p2" | grep -Eq '"revision":[[:space:]]*6'

	# 9c. Stale rev=5 WITHOUT expected_mac MUST be rejected (even when current MAC is empty); explicit expected_mac="" allows independent cam2 patch!
	_p3_stale=$(printf '{"expected_revision":5,"cam_id":"cam2","expected_ip":"192.168.1.240","expected_rtsp":"rtsp://admin:secret@192.168.1.240:554/stream1","new_ip":"192.168.1.241","new_rtsp":"rtsp://admin:secret@192.168.1.241:554/stream1","clear_auto":0}\n' | run_vault patchCamera)
	echo "$_p3_stale" | grep -Eq '"code":[[:space:]]*"revision_conflict"'
	_p3=$(printf '{"expected_revision":5,"cam_id":"cam2","expected_ip":"192.168.1.240","expected_rtsp":"rtsp://admin:secret@192.168.1.240:554/stream1","expected_mac":"","new_ip":"192.168.1.241","new_rtsp":"rtsp://admin:secret@192.168.1.241:554/stream1","clear_auto":0}\n' | run_vault patchCamera)
	echo "$_p3" | grep -Eq '"success":[[:space:]]*true'
	echo "$_p3" | grep -Eq '"revision":[[:space:]]*7'
	grep -q '192.168.1.241' "$TMP_T/vtest/etc/sentinel_cameras.conf"

	# 9d. Malformed Vault refusal: get, save, and patchCamera ALL return vault_corrupt and preserve exact original bytes!
	printf '{BROKEN_JSON_DO_NOT_OVERWRITE' > "$TMP_T/vtest/etc/multi.json"
	_gbad=$(printf '{}\n' | run_vault get)
	echo "$_gbad" | grep -q '"vault_corrupt"'
	_sbad=$(printf '{"expected_revision":1,"tg_owner_name":"Evil"}\n' | run_vault save)
	echo "$_sbad" | grep -q '"vault_corrupt"'
	_pbad=$(printf '{"expected_revision":1,"cam_id":"cam1","expected_ip":"192.168.1.230","expected_rtsp":"rtsp://admin:secret@192.168.1.230:554/stream1","new_ip":"192.168.1.231","new_rtsp":"rtsp://admin:secret@192.168.1.231:554/stream1","clear_auto":0}\n' | run_vault patchCamera)
	echo "$_pbad" | grep -q '"vault_corrupt"'
	[ "$(cat "$TMP_T/vtest/etc/multi.json")" = '{BROKEN_JSON_DO_NOT_OVERWRITE' ]
fi

# 10. Verify doanduy.remote toggleWanPort restores committed rule on firewall reload failure
mkdir -p "$TMP_T/rtest/bin"
cp "$TMP_T/s04_icmp/bin/jsonfilter" "$TMP_T/rtest/bin/jsonfilter"
cat > "$TMP_T/rtest/bin/uci" << 'EOF'
#!/bin/sh
[ "$1" = "-q" ] && shift
cmd="$1"; shift
state="$TEST_FW_STATE"
case "$cmd" in
	get)
		[ -f "$state" ] || exit 1
		if [ "$1" = "network.wan.device" ]; then echo "eth1"; exit 0; fi
		awk -v k="$1" 'BEGIN{FS="="} $1==k{print substr($0,index($0,"=")+1); f=1; exit} END{exit (f?0:1)}' "$state"
		;;
	show)
		if [ "$1" = "firewall" ]; then
			printf "firewall.@zone[0]=zone\nfirewall.@zone[0].name='wan'\nfirewall.@zone[0].network='wan'\n"
			exit 0
		elif [ "$1" = "network" ]; then
			printf "network.wan=interface\nnetwork.wan.device='eth1'\n"
			exit 0
		fi
		exit 1
		;;
	set)
		k="${1%%=*}"; v="${1#*=}"
		touch "${state}.stage"
		grep -v "^${k}=" "${state}.stage" > "${state}.stage.tmp" 2>/dev/null || true
		printf '%s=%s\n' "$k" "$v" >> "${state}.stage.tmp"
		mv "${state}.stage.tmp" "${state}.stage"
		;;
	delete)
		touch "${state}.stage"
		grep -v "^${1}\(\.\|=\)" "${state}.stage" > "${state}.stage.tmp" 2>/dev/null || true
		mv "${state}.stage.tmp" "${state}.stage"
		;;
	commit)
		[ -f "${state}.stage" ] && cp "${state}.stage" "$state"
		;;
	revert)
		[ -f "$state" ] && cp "$state" "${state}.stage" || rm -f "${state}.stage"
		;;
esac
EOF
cat > "$TMP_T/rtest/bin/fw_init" << 'EOF'
#!/bin/sh
cnt=$(cat "$TEST_FW_CALLS" 2>/dev/null || echo 0)
cnt=$((cnt + 1))
echo "$cnt" > "$TEST_FW_CALLS"
# Fail first reload (enable), succeed second reload (rollback)
[ "$cnt" -eq 1 ] && exit 1
exit 0
EOF
chmod +x "$TMP_T/rtest/bin/uci" "$TMP_T/rtest/bin/fw_init"
: > "$TMP_T/rtest/fw.state"
cp "$TMP_T/rtest/fw.state" "$TMP_T/rtest/fw.state.stage"
printf 'root:$6$testhash:19000:0:99999:7:::\n' > "$TMP_T/rtest/shadow"
_rem_out=$(printf '{"service":"luci","enable":true,"port":8080}\n' | \
	DOANDUY_SHADOW_FILE="$TMP_T/rtest/shadow" \
	DOANDUY_FIREWALL_LOCK="$TMP_T/rtest/fw.lock" \
	DOANDUY_UCI_LOCK_DIR="$TMP_T/rtest/lock" \
	DOANDUY_NFT_PRE_DIR="$TMP_T/rtest/nft.d" \
	DOANDUY_RUN_DIR="$TMP_T/rtest/run" \
	DOANDUY_JSHN_SH="$TMP_T/s04_icmp/jshn.sh" DOANDUY_FIREWALL_INIT="$TMP_T/rtest/bin/fw_init" \
	TEST_FW_STATE="$TMP_T/rtest/fw.state" TEST_FW_CALLS="$TMP_T/rtest/fw.calls" \
	PATH="$TMP_T/rtest/bin:$PATH" sh "$REMOTE" call toggleWanPort)
echo "$_rem_out" | grep -q '"success":false'
echo "$_rem_out" | grep -q '"rollback_applied":true'
{ _ng_rc=0; grep -q 'firewall.doanduy_wan_luci' "$TMP_T/rtest/fw.state" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:806)" >&2; exit 1; }; }
[ ! -e "$TMP_T/rtest/nft.d/input_wan/95-doanduy-wan-luci.nft" ]
[ ! -e "$TMP_T/rtest/nft.d/dstnat_wan/95-doanduy-wan-luci.nft" ]

# 4f. Verify lookup_ip_for_mac falls back to Mesh peer mesh_lan_hosts.json when camera sits behind a leaf node
grep -q 'mesh_lan_hosts\.json' "$REC"
if command -v lua >/dev/null 2>&1 && lua -e 'require("cjson.safe")' >/dev/null 2>&1; then
	mkdir -p "$TMP_T/mtest/bin"
	cat > "$TMP_T/mtest/mesh_status.json" << 'EOF'
{"peers":[{"ip":"192.168.1.11"}]}
EOF
	cat > "$TMP_T/mtest/bin/uclient-fetch" << 'EOF'
#!/bin/sh
echo '{"lan_subnet":"192.168.11.0/24","hosts":[{"mac":"a0:bd:1d:d5:2e:e6","ip":"192.168.11.227","online":true}]}'
EOF
	cat > "$TMP_T/mtest/bin/ip" << 'EOF'
#!/bin/sh
exit 0
EOF
	chmod +x "$TMP_T/mtest/bin/uclient-fetch" "$TMP_T/mtest/bin/ip"
	_mip=$(PATH="$TMP_T/mtest/bin:$PATH" CCTV_MESH_STATUS="$TMP_T/mtest/mesh_status.json" ARP_FILE="$TMP_T/mtest/noarp" DHCP_LEASES="$TMP_T/mtest/nolease" \
		sh -c 'sed -n "/^lookup_live_neigh_mac_for_ip() {/,/^lookup_mac_for_ip() {/p" "$1" | sed "\$d" > "$2"; . "$2"; lookup_ip_for_mac "a0:bd:1d:d5:2e:e6"' _ "$REC" "$TMP_T/mtest/fn.sh")
	[ "$_mip" = "192.168.11.227" ]
fi

# 11. Verify init.d stop preserves camera.settings.record_247=1 via stop_service and cron watchdog lifecycle
grep -q 'stop_service' "$INITF"
grep -q 'watchdog_tick' "$INITF"
grep -q 'service_start' "$INITF"
mkdir -p "$TMP_T/stop_svc/etc" "$TMP_T/stop_svc/lock" "$TMP_T/stop_svc/run"
cat > "$TMP_T/stop_svc/etc/camera" << 'EOF'
config settings 'settings'
	option enabled '1'
	option record_247 '1'
EOF
DOANDUY_UCI_CFG_DIR="$TMP_T/stop_svc/etc" CCTV_UCI_CONFDIR="$TMP_T/stop_svc/etc" \
CCTV_LOCK_DIR="$TMP_T/stop_svc/lock" CCTV_RUN_DIR="$TMP_T/stop_svc/run" \
sh "$REC" stop_service
grep -q "option record_247 '1'" "$TMP_T/stop_svc/etc/camera"

# 12. Verify Old-prerm immunity (record_247=0 without user_paused=1 self-heals), explicit stop honors user_paused=1, and stalled ffmpeg reaper
mkdir -p "$TMP_T/wd_test/etc" "$TMP_T/wd_test/lock" "$TMP_T/wd_test/run" "$TMP_T/wd_test/bin" "$TMP_T/wd_test/cache"
cat > "$TMP_T/wd_test/bin/uci" << 'EOF'
#!/bin/sh
if ! command -v python3 >/dev/null 2>&1 && [ -x /sbin/uci ]; then
	case " $* " in
		*" -c "*) exec /sbin/uci "$@" ;;
		*) exec /sbin/uci -c "${DOANDUY_UCI_CFG_DIR:-/etc/config}" "$@" ;;
	esac
fi
exec python3 - "$@" << 'PY_EOF'
import os, re, sys

args = sys.argv[1:]
cfg_dir = os.environ.get("DOANDUY_UCI_CFG_DIR", "/etc/config")
delta_dir = None
i = 0
while i < len(args):
    a = args[i]
    if a == "-c" and i + 1 < len(args):
        cfg_dir = args[i + 1]; i += 2
    elif a == "-t" and i + 1 < len(args):
        delta_dir = args[i + 1]; i += 2
    elif a.startswith("-"):
        i += 1
    else:
        break

if i >= len(args):
    sys.exit(0)
cmd = args[i]
rest = args[i + 1:]

def parse_file(p):
    secs = []
    cur = None
    if os.path.exists(p):
        with open(p, "r", encoding="utf-8") as f:
            for line in f:
                s = line.strip()
                if not s or s.startswith("#"):
                    continue
                m = re.match(r"^config\s+(\S+)(?:\s+['\"]?([^'\"\s]+)['\"]?)?", s)
                if m:
                    cur = {"type": m.group(1), "name": m.group(2) or "", "opts": {}}
                    secs.append(cur)
                    continue
                m = re.match(r"^option\s+(\S+)\s+(.*)$", s)
                if m and cur is not None:
                    v = m.group(2).strip()
                    if len(v) >= 2 and v[0] in ("'", '"') and v[-1] == v[0]:
                        v = v[1:-1]
                    cur["opts"][m.group(1)] = v
    return secs

def dump_file(p, secs):
    out = []
    for sec in secs:
        hdr = f"config {sec['type']} '{sec['name']}'" if sec["name"] else f"config {sec['type']}"
        out.append(hdr)
        for k, v in sec["opts"].items():
            out.append(f"\toption {k} '{v}'")
        out.append("")
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out))

if cmd == "show" and rest:
    parts = rest[0].split(".", 2)
    pkg = parts[0]
    sec = parts[1] if len(parts) >= 2 else None
    opt = parts[2] if len(parts) == 3 else None
    stage_p = os.path.join(delta_dir or cfg_dir, pkg)
    src_p = stage_p if os.path.exists(stage_p) else os.path.join(cfg_dir, pkg)
    if not os.path.exists(src_p):
        sys.exit(1)
    secs = parse_file(src_p)
    if sec is None:
        for s in secs:
            print(f"{pkg}.{s['name']}={s['type']}")
        sys.exit(0)
    found = next((x for x in secs if x["name"] == sec), None)
    if found is None:
        sys.exit(1)
    if opt is None:
        print(f"{pkg}.{sec}={found['type']}")
        sys.exit(0)
    if opt not in found["opts"]:
        sys.exit(1)
    print(f"{pkg}.{sec}.{opt}='{found['opts'][opt]}'")
    sys.exit(0)
elif cmd == "get" and rest:
    parts = rest[0].split(".", 2)
    if len(parts) < 2:
        sys.exit(1)
    pkg, sec = parts[0], parts[1]
    opt = parts[2] if len(parts) == 3 else None
    stage_p = os.path.join(delta_dir or cfg_dir, pkg)
    src_p = stage_p if os.path.exists(stage_p) else os.path.join(cfg_dir, pkg)
    if not os.path.exists(src_p):
        sys.exit(1)
    secs = parse_file(src_p)
    found = next((x for x in secs if x["name"] == sec), None)
    if found is None:
        sys.exit(1)
    if opt is None:
        print(found["type"])
        sys.exit(0)
    if opt not in found["opts"]:
        sys.exit(1)
    print(found["opts"][opt])
    sys.exit(0)
elif cmd == "delete" and rest:
    parts = rest[0].split(".", 2)
    if len(parts) < 2:
        sys.exit(1)
    pkg, sec = parts[0], parts[1]
    opt = parts[2] if len(parts) == 3 else None
    stage_p = os.path.join(delta_dir or cfg_dir, pkg)
    src_p = stage_p if os.path.exists(stage_p) else os.path.join(cfg_dir, pkg)
    secs = parse_file(src_p)
    if opt is None:
        new_secs = [x for x in secs if x["name"] != sec]
        if len(new_secs) == len(secs):
            sys.stderr.write("Entry not found\n")
            sys.exit(1)
        dump_file(stage_p, new_secs)
    else:
        found = next((x for x in secs if x["name"] == sec), None)
        if found is None or opt not in found["opts"]:
            sys.stderr.write("Entry not found\n")
            sys.exit(1)
        del found["opts"][opt]
        dump_file(stage_p, secs)
    sys.exit(0)
elif cmd == "set" and rest:
    spec = rest[0]
    lhs, _, val = spec.partition("=")
    parts = lhs.split(".", 2)
    if len(parts) >= 2:
        pkg, sec = parts[0], parts[1]
        opt = parts[2] if len(parts) == 3 else None
        stage_p = os.path.join(delta_dir or cfg_dir, pkg)
        src_p = stage_p if os.path.exists(stage_p) else os.path.join(cfg_dir, pkg)
        secs = parse_file(src_p)
        found = next((x for x in secs if x["name"] == sec), None)
        if opt is None:
            if found is None:
                secs.append({"type": val or sec, "name": sec, "opts": {}})
        else:
            if found is None:
                found = {"type": sec, "name": sec, "opts": {}}
                secs.append(found)
            found["opts"][opt] = val
        dump_file(stage_p, secs)
elif cmd == "commit" and rest:
    pkg = rest[0]
    if delta_dir:
        sp = os.path.join(delta_dir, pkg)
        dp = os.path.join(cfg_dir, pkg)
        if os.path.exists(sp):
            os.replace(sp, dp)
sys.exit(0)
PY_EOF
EOF
cat > "$TMP_T/wd_test/etc/camera" << 'EOF'
config settings 'settings'
	option enabled '1'
	option record_247 '0'
	option cache_dir '/tmp/wd_cache_unused'

config camera 'cam1'
	option name 'Cam Watchdog'
	option ip '192.168.1.237'
	option rtsp_url 'rtsp://admin:pass@192.168.1.237:554/stream1'
	option enabled '1'
	option record_247 '1'
EOF
cat > "$TMP_T/wd_test/bin/mock_ffmpeg" << 'EOF'
#!/bin/sh
sleep 10
exit 0
EOF
cat > "$TMP_T/wd_test/bin/mock_bot" << 'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TMP_T/wd_test/bin/uci" "$TMP_T/wd_test/bin/mock_ffmpeg" "$TMP_T/wd_test/bin/mock_bot"

DOANDUY_UCI_CFG_DIR="$TMP_T/wd_test/etc" CCTV_UCI_CONFDIR="$TMP_T/wd_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/wd_test/lock" DOANDUY_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_LOCK_DIR="$TMP_T/wd_test/lock" CCTV_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_VAULT_LOCK="$TMP_T/wd_test/lock/vault.lock" VAULT_COMMIT_JOURNAL="$TMP_T/wd_test/etc/.commit.json" \
CCTV_PATH_PREFIX="$TMP_T/wd_test/bin" PATH="$TMP_T/wd_test/bin:$PATH" \
CCTV_SELF_BIN="$REC" CCTV_BOT_BIN="$TMP_T/wd_test/bin/mock_bot" CCTV_FFMPEG_BIN="$TMP_T/wd_test/bin/mock_ffmpeg" \
CCTV_ALLOW_UNMOUNTED_LOCAL=1 sh "$REC" watchdog_tick >/dev/null 2>&1
sed -n "/^config settings /,/^config /p" "$TMP_T/wd_test/etc/camera" | grep -q "option record_247 '1'"
sed -n "/^config settings /,/^config /p" "$TMP_T/wd_test/etc/camera" | grep -q "option user_paused '0'"

# Explicit stop sets record_247=0 and user_paused=1; subsequent watchdog_tick MUST stay stopped!
DOANDUY_UCI_CFG_DIR="$TMP_T/wd_test/etc" CCTV_UCI_CONFDIR="$TMP_T/wd_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/wd_test/lock" DOANDUY_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_LOCK_DIR="$TMP_T/wd_test/lock" CCTV_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_VAULT_LOCK="$TMP_T/wd_test/lock/vault.lock" VAULT_COMMIT_JOURNAL="$TMP_T/wd_test/etc/.commit.json" \
CCTV_PATH_PREFIX="$TMP_T/wd_test/bin" PATH="$TMP_T/wd_test/bin:$PATH" \
CCTV_SELF_BIN="$REC" CCTV_BOT_BIN="$TMP_T/wd_test/bin/mock_bot" CCTV_FFMPEG_BIN="$TMP_T/wd_test/bin/mock_ffmpeg" \
CCTV_ALLOW_UNMOUNTED_LOCAL=1 sh "$REC" stop >/dev/null 2>&1
sed -n "/^config settings /,/^config /p" "$TMP_T/wd_test/etc/camera" | grep -q "option record_247 '0'"
sed -n "/^config settings /,/^config /p" "$TMP_T/wd_test/etc/camera" | grep -q "option user_paused '1'"

DOANDUY_UCI_CFG_DIR="$TMP_T/wd_test/etc" CCTV_UCI_CONFDIR="$TMP_T/wd_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/wd_test/lock" DOANDUY_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_LOCK_DIR="$TMP_T/wd_test/lock" CCTV_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_VAULT_LOCK="$TMP_T/wd_test/lock/vault.lock" VAULT_COMMIT_JOURNAL="$TMP_T/wd_test/etc/.commit.json" \
CCTV_PATH_PREFIX="$TMP_T/wd_test/bin" PATH="$TMP_T/wd_test/bin:$PATH" \
CCTV_SELF_BIN="$REC" CCTV_BOT_BIN="$TMP_T/wd_test/bin/mock_bot" CCTV_FFMPEG_BIN="$TMP_T/wd_test/bin/mock_ffmpeg" \
CCTV_ALLOW_UNMOUNTED_LOCAL=1 sh "$REC" watchdog_tick >/dev/null 2>&1
sed -n "/^config settings /,/^config /p" "$TMP_T/wd_test/etc/camera" | grep -q "option record_247 '0'"

# Stalled ffmpeg detection terminates only the frozen recorder process
cat > "$TMP_T/wd_test/etc/camera" << 'EOF'
config settings 'settings'
	option enabled '1'
	option record_247 '1'
	option user_paused '0'
EOF
: > "$TMP_T/wd_test/cache/Clip_stalled.mkv.part"
printf '%s\n' "$TMP_T/wd_test/cache/Clip_stalled.mkv.part" > "$TMP_T/wd_test/run/cctv_active_cam99.out"
sleep 2
sleep 20 &
_stall_pid=$!
_stall_st=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/${_stall_pid}/stat" 2>/dev/null || true)
printf '%s %s\n' "$_stall_pid" "$_stall_st" > "$TMP_T/wd_test/run/cctv_ffmpeg_cam99.pid"
DOANDUY_UCI_CFG_DIR="$TMP_T/wd_test/etc" CCTV_UCI_CONFDIR="$TMP_T/wd_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/wd_test/lock" DOANDUY_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_LOCK_DIR="$TMP_T/wd_test/lock" CCTV_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_VAULT_LOCK="$TMP_T/wd_test/lock/vault.lock" VAULT_COMMIT_JOURNAL="$TMP_T/wd_test/etc/.commit.json" \
CCTV_PATH_PREFIX="$TMP_T/wd_test/bin" PATH="$TMP_T/wd_test/bin:$PATH" \
CCTV_SELF_BIN="$REC" CCTV_BOT_BIN="$TMP_T/wd_test/bin/mock_bot" CCTV_FFMPEG_BIN="$TMP_T/wd_test/bin/mock_ffmpeg" \
CCTV_ALLOW_UNMOUNTED_LOCAL=1 CCTV_STALE_PART_SEC=1 sh "$REC" watchdog_tick >/dev/null 2>&1
sleep 1
! kill -0 "$_stall_pid" 2>/dev/null
rm -f "$TMP_T/wd_test/run/cctv_ffmpeg_cam99.pid" "$TMP_T/wd_test/run/cctv_active_cam99.out"

# Clean stop of wd_test workers before exit
DOANDUY_UCI_CFG_DIR="$TMP_T/wd_test/etc" CCTV_UCI_CONFDIR="$TMP_T/wd_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/wd_test/lock" DOANDUY_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_LOCK_DIR="$TMP_T/wd_test/lock" CCTV_RUN_DIR="$TMP_T/wd_test/run" \
CCTV_VAULT_LOCK="$TMP_T/wd_test/lock/vault.lock" VAULT_COMMIT_JOURNAL="$TMP_T/wd_test/etc/.commit.json" \
CCTV_PATH_PREFIX="$TMP_T/wd_test/bin" PATH="$TMP_T/wd_test/bin:$PATH" \
sh "$REC" stop_service >/dev/null 2>&1 || true

# Verify curl OOM & socket stall hardening flags in cctv_bot_daemon.sh
grep -q -- '--http1\.1' "$BOT"
grep -q -- '--speed-limit 10240' "$BOT"
grep -q -- '--speed-time 30' "$BOT"

# 13. Verify automatic unlimited-camera static DHCP lease pinning (MAC discovery, RTSP guard, dual-lens dedup, foreign conflict safety, idempotency, orphan pruning)
mkdir -p "$TMP_T/dhcp_test/etc" "$TMP_T/dhcp_test/lock" "$TMP_T/dhcp_test/run" "$TMP_T/dhcp_test/bin" "$TMP_T/dhcp_test/sysnet/eth0"
cp "$TMP_T/wd_test/bin/uci" "$TMP_T/dhcp_test/bin/uci"
printf 'dc:d8:7b:54:8c:d4\n' > "$TMP_T/dhcp_test/sysnet/eth0/address"
cat > "$TMP_T/dhcp_test/bin/ip" << 'EOF'
#!/bin/sh
if [ "$1" = "neigh" ] && [ "$2" = "show" ]; then
	if [ "$3" = "to" ] && [ "$4" = "192.168.1.188" ]; then
		echo "192.168.1.188 dev br-lan lladdr 54:ef:44:aa:bb:cc REACHABLE"
	elif [ "$3" = "to" ] && [ "$4" = "192.168.1.199" ]; then
		echo "192.168.1.199 dev br-lan lladdr 66:77:88:99:aa:bb REACHABLE"
	elif [ "$3" = "to" ] && [ "$4" = "192.168.1.219" ]; then
		echo "192.168.1.219 dev br-lan lladdr 30:24:50:92:c7:2c REACHABLE"
	fi
fi
exit 0
EOF
cat > "$TMP_T/dhcp_test/bin/probe_tcp" << 'EOF'
#!/bin/sh
[ "$1" = "192.168.1.188" ] && [ "$2" = "554" ] && exit 0
[ "$1" = "192.168.1.219" ] && [ "$2" = "554" ] && exit 0
exit 1
EOF
cat > "$TMP_T/dhcp_test/bin/mock_dnsmasq" << 'EOF'
#!/bin/sh
[ "$1" = "reload" ] || exit 0
echo "reload" >> "$TMP_T/dhcp_test/dnsmasq_reload.count"
exit 0
EOF
chmod +x "$TMP_T/dhcp_test/bin/ip" "$TMP_T/dhcp_test/bin/probe_tcp" "$TMP_T/dhcp_test/bin/mock_dnsmasq"
: > "$TMP_T/dhcp_test/dnsmasq_reload.count"
: > "$TMP_T/dhcp_test/leases"
: > "$TMP_T/dhcp_test/arp"
cat > "$TMP_T/dhcp_test/etc/network" << 'EOF'
config interface 'lan'
	option proto 'static'
	option ipaddr '192.168.1.1'
	option netmask '255.255.255.0'
EOF
cat > "$TMP_T/dhcp_test/etc/dhcp" << 'EOF'
config dhcp 'lan'
	option interface 'lan'
	option ignore '0'

config host 'r1_d751'
	option name 'phicomm-r1-d751'
	option mac 'FC:7C:02:C7:D7:51'
	option ip '192.168.1.227'
EOF
cat > "$TMP_T/dhcp_test/etc/camera" << 'EOF'
config settings 'settings'
	option enabled '1'
	option record_247 '1'

config camera 'cam_new'
	option name 'Cam Moi Khong Can Nhap MAC'
	option ip '192.168.1.188'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@192.168.1.188:554/s1'
	option enabled '1'

config camera 'cam_phone_collision'
	option name 'IP Khong Phai Camera'
	option ip '192.168.1.199'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@192.168.1.199:554/s1'
	option enabled '1'

config camera 'cam_dual_1'
	option name 'Cong Dual 1'
	option ip '192.168.1.219'
	option mac '30:24:50:92:c7:2c'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@192.168.1.219:554/ch1'
	option enabled '1'

config camera 'cam_dual_2'
	option name 'Cong Dual 2'
	option ip '192.168.1.219'
	option mac '30:24:50:92:c7:2c'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@192.168.1.219:554/ch2'
	option enabled '1'

config camera 'cam_conflict_foreign'
	option name 'Trung IP Loa'
	option ip '192.168.1.227'
	option mac 'aa:bb:cc:11:22:33'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@192.168.1.227:554/s1'
	option enabled '1'

config camera 'cam_wan_outside'
	option name 'Cam Ngoai Subnet'
	option ip '10.99.99.50'
	option mac '44:55:66:77:88:99'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@10.99.99.50:554/s1'
	option enabled '1'
EOF

# 13a. Auto-discover MAC for cam_new, dedup dual-lens, reject phone on .199, reject foreign IP conflict on .227 and outside-subnet IP
DOANDUY_UCI_CFG_DIR="$TMP_T/dhcp_test/etc" CCTV_UCI_CONFDIR="$TMP_T/dhcp_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/dhcp_test/lock" DOANDUY_RUN_DIR="$TMP_T/dhcp_test/run" \
CCTV_LOCK_DIR="$TMP_T/dhcp_test/lock" CCTV_RUN_DIR="$TMP_T/dhcp_test/run" \
CCTV_PATH_PREFIX="$TMP_T/dhcp_test/bin" PATH="$TMP_T/dhcp_test/bin:$PATH" \
CCTV_TCP_PROBE_CMD="$TMP_T/dhcp_test/bin/probe_tcp" CCTV_DNSMASQ_INIT="$TMP_T/dhcp_test/bin/mock_dnsmasq" \
CCTV_DHCP_LEASES="$TMP_T/dhcp_test/leases" CCTV_ARP_FILE="$TMP_T/dhcp_test/arp" \
CCTV_SYS_NET_DIR="$TMP_T/dhcp_test/sysnet" TMP_T="$TMP_T" \
sh "$REC" sync_dhcp
grep -q "^config host 'dd_cam_54ef44aabbcc'" "$TMP_T/dhcp_test/etc/dhcp"
sed -n "/^config host 'dd_cam_54ef44aabbcc'/,/^config /p" "$TMP_T/dhcp_test/etc/dhcp" | grep -q "option ip '192.168.1.188'"
sed -n "/^config host 'dd_cam_54ef44aabbcc'/,/^config /p" "$TMP_T/dhcp_test/etc/dhcp" | grep -q "option mac '54:ef:44:aa:bb:cc'"
sed -n "/^config host 'dd_cam_54ef44aabbcc'/,/^config /p" "$TMP_T/dhcp_test/etc/dhcp" | grep -q "option leasetime 'infinite'"
[ "$(grep -c "^config host 'dd_cam_30245092c72c'" "$TMP_T/dhcp_test/etc/dhcp")" -eq 1 ]
{ _ng_rc=0; grep -q "dd_cam_66778899aabb" "$TMP_T/dhcp_test/etc/dhcp" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:1217)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q "dd_cam_aabbcc112233" "$TMP_T/dhcp_test/etc/dhcp" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:1218)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q "dd_cam_445566778899" "$TMP_T/dhcp_test/etc/dhcp" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:1219)" >&2; exit 1; }; }
grep -q "^config host 'r1_d751'" "$TMP_T/dhcp_test/etc/dhcp"
[ "$(wc -l < "$TMP_T/dhcp_test/dnsmasq_reload.count" | tr -dc '0-9')" -eq 1 ]

# 13b. Zero-write idempotency + offline camera preservation when ARP/TCP temporarily unreachable
cat > "$TMP_T/dhcp_test/bin/ip" << 'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TMP_T/dhcp_test/bin/ip"
DOANDUY_UCI_CFG_DIR="$TMP_T/dhcp_test/etc" CCTV_UCI_CONFDIR="$TMP_T/dhcp_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/dhcp_test/lock" DOANDUY_RUN_DIR="$TMP_T/dhcp_test/run" \
CCTV_LOCK_DIR="$TMP_T/dhcp_test/lock" CCTV_RUN_DIR="$TMP_T/dhcp_test/run" \
CCTV_PATH_PREFIX="$TMP_T/dhcp_test/bin" PATH="$TMP_T/dhcp_test/bin:$PATH" \
CCTV_TCP_PROBE_CMD="$TMP_T/dhcp_test/bin/probe_tcp" CCTV_DNSMASQ_INIT="$TMP_T/dhcp_test/bin/mock_dnsmasq" \
CCTV_DHCP_LEASES="$TMP_T/dhcp_test/leases" CCTV_ARP_FILE="$TMP_T/dhcp_test/arp" \
CCTV_SYS_NET_DIR="$TMP_T/dhcp_test/sysnet" TMP_T="$TMP_T" \
sh "$REC" sync_dhcp
grep -q "^config host 'dd_cam_54ef44aabbcc'" "$TMP_T/dhcp_test/etc/dhcp"
[ "$(wc -l < "$TMP_T/dhcp_test/dnsmasq_reload.count" | tr -dc '0-9')" -eq 1 ]

# 13c. Automatic orphan cleanup when cam_new is deleted from /etc/config/camera
cat > "$TMP_T/dhcp_test/etc/camera" << 'EOF'
config settings 'settings'
	option enabled '1'
	option record_247 '1'

config camera 'cam_dual_1'
	option name 'Cong Dual 1'
	option ip '192.168.1.219'
	option mac '30:24:50:92:c7:2c'
	option port '554'
	option rtsp_url 'rtsp://admin:pass@192.168.1.219:554/ch1'
	option enabled '1'
EOF
DOANDUY_UCI_CFG_DIR="$TMP_T/dhcp_test/etc" CCTV_UCI_CONFDIR="$TMP_T/dhcp_test/etc" \
DOANDUY_UCI_LOCK_DIR="$TMP_T/dhcp_test/lock" DOANDUY_RUN_DIR="$TMP_T/dhcp_test/run" \
CCTV_LOCK_DIR="$TMP_T/dhcp_test/lock" CCTV_RUN_DIR="$TMP_T/dhcp_test/run" \
CCTV_PATH_PREFIX="$TMP_T/dhcp_test/bin" PATH="$TMP_T/dhcp_test/bin:$PATH" \
CCTV_TCP_PROBE_CMD="$TMP_T/dhcp_test/bin/probe_tcp" CCTV_DNSMASQ_INIT="$TMP_T/dhcp_test/bin/mock_dnsmasq" \
CCTV_DHCP_LEASES="$TMP_T/dhcp_test/leases" CCTV_ARP_FILE="$TMP_T/dhcp_test/arp" \
CCTV_SYS_NET_DIR="$TMP_T/dhcp_test/sysnet" TMP_T="$TMP_T" \
sh "$REC" sync_dhcp
{ _ng_rc=0; grep -q "dd_cam_54ef44aabbcc" "$TMP_T/dhcp_test/etc/dhcp" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:1262)" >&2; exit 1; }; }
grep -q "^config host 'dd_cam_30245092c72c'" "$TMP_T/dhcp_test/etc/dhcp"
grep -q "^config host 'r1_d751'" "$TMP_T/dhcp_test/etc/dhcp"
[ "$(wc -l < "$TMP_T/dhcp_test/dnsmasq_reload.count" | tr -dc '0-9')" -eq 2 ]

# 14. r202 Security & CCTV Lock Isolation Regressions:
# 14a. cctv_clips 0700 subdir isolation, legacy cctv_clip_b_*.lock sweep, and 0-drop on 8-bit stripe collision
sh -n "$REPO_ROOT/luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel"
sh -n "$REPO_ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_cgi_guard.sh"
grep -q 'ExitOnForwardFailure=yes' "$REPO_ROOT/luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel"
grep -q 'pkill -TERM -P' "$REPO_ROOT/luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel"

[ -d "$TMP_T/lock/cctv_clips" ] && [ ! -L "$TMP_T/lock/cctv_clips" ]
_cdir_mode=$(stat -c '%a' "$TMP_T/lock/cctv_clips" 2>/dev/null || echo "")
[ "$_cdir_mode" = "700" ]
! ls "$TMP_T/lock"/cctv_clip_b_*.lock >/dev/null 2>&1
: > "$TMP_T/lock/cctv_clip_b_aa.lock"
CCTV_LOCK_DIR="$TMP_T/lock" sh "$BOT" start >/dev/null 2>&1
[ ! -e "$TMP_T/lock/cctv_clip_b_aa.lock" ]

if command -v flock >/dev/null 2>&1; then
	# Find two distinct clip filenames that collide on the exact same 2-hex-char MD5 stripe bucket!
	mkdir -p "$TMP_T/col_cache/cam1" "$TMP_T/col_cache/cam2"
	_c1="$TMP_T/col_cache/cam1/Clip_col_base.mkv"
	_rp1=$(readlink -f "$_c1" 2>/dev/null || printf '%s' "$_c1")
	_b1=$(printf '%s' "$_rp1" | md5sum | cut -c1-2)
	_c2=""
	_i=1
	while [ "$_i" -le 2048 ]; do
		_cand="$TMP_T/col_cache/cam2/Clip_col_${_i}.mkv"
		_rp2=$(readlink -f "$_cand" 2>/dev/null || printf '%s' "$_cand")
		_b2=$(printf '%s' "$_rp2" | md5sum | cut -c1-2)
		if [ "$_b2" = "$_b1" ]; then
			_c2="$_cand"
			break
		fi
		_i=$((_i + 1))
	done
	[ -n "$_c2" ]
	cat > "$TMP_T/bin/curl_col" << 'EOF'
#!/bin/sh
case " $* " in
	*"Clip_col_base.mkv"*) sleep 2 ;;
esac
echo '{"ok":true,"result":{"message_id":101}}'
EOF
	chmod +x "$TMP_T/bin/curl_col"
	mk_test_clip "$_c1" 8 cam1
	mk_test_clip "$_c2" 8 cam1
	CCTV_LOCK_DIR="$TMP_T/lock" CCTV_MAX_CONCURRENT=2 TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl_col" CCTV_UCI_CONFDIR="$TMP_T" \
		sh "$BOT" dispatch_video cam1 "$_c1" &
	_col_pid=$!
	sleep 1
	# Colliding 8-bit bucket clip _c2 MUST upload concurrently (rc=0, NOT exit 75!) while _c1 is mid-upload
	CCTV_LOCK_DIR="$TMP_T/lock" CCTV_MAX_CONCURRENT=2 TEST_NAS_DIR="" CCTV_PATH_PREFIX="$TMP_T/bin" PATH="$TMP_T/bin:$PATH" CCTV_CURL_BIN="$TMP_T/bin/curl_col" CCTV_UCI_CONFDIR="$TMP_T" \
		sh "$BOT" dispatch_video cam1 "$_c2"
	[ ! -e "$_c2" ]
	wait "$_col_pid"
	[ ! -e "$_c1" ]
	# Per-clip claim files must be unlinked immediately on upload exit
	! ls "$TMP_T/lock/cctv_clips"/claim_*.lock >/dev/null 2>&1
fi

# 14b. doanduy.vault testTelegram token/chat_id validation, HTML escape, --data-urlencode, & multiline stdin
mkdir -p "$TMP_T/vtg/bin" "$TMP_T/vtg/etc" "$TMP_T/vtg/lock" "$TMP_T/vtg/run"
cp "$TMP_T/s04_icmp/bin/jsonfilter" "$TMP_T/vtg/bin/jsonfilter"
cat > "$TMP_T/vtg/bin/curl" << 'EOF'
#!/bin/sh
echo "ARGV:$*" >> "$TEST_TG_CURL_LOG"
cat >> "$TEST_TG_CURL_STDIN"
echo '{"ok":true}'
EOF
chmod +x "$TMP_T/vtg/bin/curl"

_run_vault_tg() {
	DOANDUY_UCI_CFG_DIR="$TMP_T/vtg/etc" \
	DOANDUY_UCI_LOCK_DIR="$TMP_T/vtg/lock" \
	DOANDUY_RUN_DIR="$TMP_T/vtg/run" \
	VAULT_LOCK="$TMP_T/vtg/lock/vault.lock" \
	VAULT_MULTI_FILE="$TMP_T/vtg/etc/vault_multi.json" \
	DOANDUY_JSHN_SH="$TMP_T/s04_icmp/jshn.sh" \
	TEST_TG_CURL_LOG="$TMP_T/vtg/curl.argv" \
	TEST_TG_CURL_STDIN="$TMP_T/vtg/curl.stdin" \
	PATH="$TMP_T/vtg/bin:$PATH" \
	sh "$VAULT" call "$1"
}

rm -f "$TMP_T/vtg/curl.argv" "$TMP_T/vtg/curl.stdin"
_bad_tok_out=$(printf '{\n  "token": "123:too_short",\n  "chat_id": "123456"\n}\n' | _run_vault_tg testTelegram)
printf '%s' "$_bad_tok_out" | grep -q '"invalid_token"'
[ ! -e "$TMP_T/vtg/curl.argv" ]

_bad_cid_out=$(printf '{"token":"123456789:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghi","chat_id":"12345&text=inject"}\n' | _run_vault_tg testTelegram)
printf '%s' "$_bad_cid_out" | grep -q '"invalid_chat_id"'
[ ! -e "$TMP_T/vtg/curl.argv" ]

_ok_tg_out=$(printf '{\n  "token": "123456789:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghi",\n  "chat_id": "-100987654321",\n  "name": "Bot <Main> & Alert"\n}\n' | _run_vault_tg testTelegram)
printf '%s' "$_ok_tg_out" | grep -q '"success":true'
grep -q -- '--data-urlencode chat_id=-100987654321' "$TMP_T/vtg/curl.argv"
grep -q 'Bot &lt;Main&gt; &amp; Alert' "$TMP_T/vtg/curl.argv"
{ _ng_rc=0; grep -q 'Bot <Main>' "$TMP_T/vtg/curl.argv" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-camera-sentinel.sh:1362)" >&2; exit 1; }; }

# 14c. doanduy.vault testNas rejects local router IPs and WAN-routed double-NAT IPs, accepts LAN br-lan IP
cat > "$TMP_T/vtg/bin/ip" << 'EOF'
#!/bin/sh
if [ "$1" = "-4" ] && [ "$2" = "-o" ] && [ "$3" = "addr" ]; then
	echo "2: br-lan    inet 192.168.1.1/24 brd 192.168.1.255 scope global br-lan"
	echo "5: wwan0    inet 10.88.0.1/24 brd 10.88.0.255 scope global wwan0"
	exit 0
fi
if [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "get" ]; then
	case "$4" in
		192.168.1.1|10.88.0.1) echo "local $4 dev lo src $4" ;;
		192.168.0.50) echo "192.168.0.50 dev wan src 192.168.0.100" ;;
		192.168.1.150) echo "192.168.1.150 dev br-lan src 192.168.1.1" ;;
	esac
	exit 0
fi
exit 0
EOF
chmod +x "$TMP_T/vtg/bin/ip"

rm -f "$TMP_T/vtg/curl.argv"
_nas_self=$(printf '{"uri":"ftp://10.88.0.1:2121/CCTV"}\n' | DOANDUY_NAS_FORCE_ROUTE_CHECK=1 _run_vault_tg testNas)
printf '%s' "$_nas_self" | grep -q '"success":false'
[ ! -e "$TMP_T/vtg/curl.argv" ]

_nas_wan=$(printf '{"uri":"ftp://192.168.0.50:2121/CCTV"}\n' | DOANDUY_NAS_FORCE_ROUTE_CHECK=1 _run_vault_tg testNas)
printf '%s' "$_nas_wan" | grep -q '"success":false'
[ ! -e "$TMP_T/vtg/curl.argv" ]

_nas_lan=$(printf '{"uri":"ftp://192.168.1.150:2121/CCTV"}\n' | DOANDUY_NAS_FORCE_ROUTE_CHECK=1 _run_vault_tg testNas)
printf '%s' "$_nas_lan" | grep -q '"success":true'
[ -f "$TMP_T/vtg/curl.argv" ]

# 14d. Round-2: testNas WITHOUT ucode (Debian/Ubuntu CI fallback), smb:// & sftp://, @/path-injection/ctrl rejection, & Wired L3 Mesh dev eth0 via doanduy_mesh_wired_wan
mkdir -p "$TMP_T/vtg_nouc/bin"
for _cmd in sh awk sed grep cut tr head wc od stat mkdir rmdir cp rm mv mktemp basename dirname readlink sha256sum flock cat; do
	_cp=$(command -v "$_cmd" 2>/dev/null || true)
	[ -n "$_cp" ] && ln -sf "$_cp" "$TMP_T/vtg_nouc/bin/$_cmd"
done
cp "$TMP_T/vtg/bin/curl" "$TMP_T/vtg_nouc/bin/curl"
cat > "$TMP_T/vtg_nouc/bin/ip" << 'EOF'
#!/bin/sh
if [ "$1" = "-4" ] && [ "$2" = "-o" ] && [ "$3" = "addr" ]; then
	echo "2: br-lan    inet 192.168.1.2/24 scope global br-lan"
	echo "7: pppoe-wan    inet 10.99.0.2 peer 10.99.0.1/32 scope global pppoe-wan"
	exit 0
fi
if [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "get" ]; then
	case "$4" in
		10.99.0.2) echo "local 10.99.0.2 dev lo src 10.99.0.2" ;;
		192.168.0.50) echo "192.168.0.50 dev pppoe-wan src 10.99.0.2" ;;
		192.168.1.1) echo "192.168.1.1 dev eth0 src 192.168.1.2" ;;
		192.168.1.150) echo "192.168.1.150 dev br-lan.10 src 192.168.1.2" ;;
	esac
	exit 0
fi
exit 0
EOF
chmod +x "$TMP_T/vtg_nouc/bin/ip" "$TMP_T/vtg_nouc/bin/curl"
printf 'dev=eth0\nprev_wan_dis=0\n' > "$TMP_T/vtg/etc/doanduy_mesh_wired_wan"

_run_vault_nouc() {
	DOANDUY_UCI_CFG_DIR="$TMP_T/vtg/etc" \
	DOANDUY_UCI_LOCK_DIR="$TMP_T/vtg/lock" \
	DOANDUY_RUN_DIR="$TMP_T/vtg/run" \
	VAULT_LOCK="$TMP_T/vtg/lock/vault.lock" \
	VAULT_MULTI_FILE="$TMP_T/vtg/etc/vault_multi.json" \
	DOANDUY_JSHN_SH="$TMP_T/s04_icmp/jshn.sh" \
	DOANDUY_CGI_DISABLE_UBUS=1 \
	DOANDUY_NAS_FORCE_ROUTE_CHECK=1 \
	TEST_TG_CURL_LOG="$TMP_T/vtg/curl.argv" \
	TEST_TG_CURL_STDIN="$TMP_T/vtg/curl.stdin" \
	PATH="$TMP_T/vtg_nouc/bin" \
	"$TMP_T/vtg_nouc/bin/sh" "$VAULT" call "$1"
}

rm -f "$TMP_T/vtg/curl.argv"
# Reject @ userinfo, .. traversal, and control char \n when ucode is absent
printf '{"uri":"smb://evil@192.168.1.150/CCTV"}\n' | _run_vault_nouc testNas | grep -q '"success":false'
printf '{"uri":"sftp://192.168.1.150:22/../../etc"}\n' | _run_vault_nouc testNas | grep -q '"success":false'
printf '{"uri":"ftp://192.168.1.150/CCTV\\ninject"}\n' | _run_vault_nouc testNas | grep -q '"success":false'
printf '{"uri":"smb://10.99.0.2/CCTV"}\n' | _run_vault_nouc testNas | grep -q '"success":false'
printf '{"uri":"sftp://192.168.0.50/CCTV"}\n' | _run_vault_nouc testNas | grep -q '"success":false'
[ ! -e "$TMP_T/vtg/curl.argv" ]

# Accept smb:// via br-lan.10 and sftp:// via Wired L3 Mesh dev=eth0 without ucode!
_smb_ok=$(printf '{\n  "uri": "smb://192.168.1.150/CCTV",\n  "auth": "nasuser:naspass"\n}\n' | _run_vault_nouc testNas)
printf '%s' "$_smb_ok" | grep -q '"success":true'
_sftp_ok=$(printf '{"uri":"sftp://192.168.1.1:2222/CCTV"}\n' | _run_vault_nouc testNas)
printf '%s' "$_sftp_ok" | grep -q '"success":true'

# r235 Table C: explicit empty vault token + chat_id_mismatch + connect-timeout
grep -q 'connect-timeout 3' luci-app-doanduy-modem/root/usr/bin/send_telegram
grep -q 'chat_id_mismatch' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.vault
grep -q 'if \[ -z "\$_t_saved_cid" \]; then' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.vault
grep -q 'connect-timeout 3' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.vault

echo "Scenario 04 Camera Sentinel checks passed (ICMP-silent RTSP, Vault Hydration/Corrupt Guard, Orphan .part, Concurrent Upload, Remote Rollback, NVR Watchdog, Auto DHCP Pinning, r202 cctv_clips & Vault Hardening)."
