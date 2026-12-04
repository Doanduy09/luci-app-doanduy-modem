#!/bin/sh
# [VERIFIED-GOLDEN: part3-daily-vip-renew-engine | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
export TZ='<+07>-7'
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LANG=C.UTF-8
export LC_ALL=C.UTF-8

dec_num() {
    local n
    n=$(printf '%s' "$1" | tr -cd '0-9' | sed 's/^0*//')
    printf '%s' "${n:-0}"
}

log() {
    if [ -f /tmp/daily_vip_renew.log ] && [ "$(wc -c < /tmp/daily_vip_renew.log 2>/dev/null || echo 0)" -gt 51200 ]; then
        tail -n 100 /tmp/daily_vip_renew.log > /tmp/daily_vip_renew.log.tmp 2>/dev/null && mv -f /tmp/daily_vip_renew.log.tmp /tmp/daily_vip_renew.log 2>/dev/null
    fi
    echo "$(TZ='<+07>-7' date '+%Y-%m-%d %H:%M:%S') $1" >> /tmp/daily_vip_renew.log
}

parse_custom_time() {
    local ct r_h r_m r_s total_sec
    ct=$(cat /etc/config/sms_custom_time.dat 2>/dev/null | tr -d ' \r\n')
    [ -z "$ct" ] && ct="01:25:30"
    r_h=$(echo "$ct" | cut -d':' -f1)
    r_m=$(echo "$ct" | cut -d':' -f2)
    r_s=$(echo "$ct" | cut -d':' -f3)
    t_h=$(dec_num "$r_h")
    t_m=$(dec_num "$r_m")
    t_s=$(dec_num "${r_s:-0}")
    total_sec=$(( t_h*3600 + t_m*60 + t_s ))
    if [ "$total_sec" -lt 1200 ] || [ "$total_sec" -gt 20400 ]; then
        t_h=1; t_m=25; t_s=30
        custom_time="01:25:30"
    else
        custom_time=$(printf '%02d:%02d:%02d' "$t_h" "$t_m" "$t_s")
    fi
}

sync_renew_cron() {
    local cron_file="/etc/crontabs/root" verify_min v_h v_m
    parse_custom_time
    verify_min=$(( t_h*60 + t_m + ((t_s + 60) / 60) ))
    v_h=$(( verify_min / 60 ))
    v_m=$(( verify_min % 60 ))
    mkdir -p /etc/crontabs
    if [ -f "$cron_file" ]; then
        grep -v 'daily_vip_renew.sh' "$cron_file" > "${cron_file}.tmp" 2>/dev/null || : > "${cron_file}.tmp"
    else
        : > "${cron_file}.tmp"
    fi
    printf '%d %d * * * /usr/bin/daily_vip_renew.sh >/dev/null 2>&1\n' "$t_m" "$t_h" >> "${cron_file}.tmp"
    printf '%d %d * * * /usr/bin/daily_vip_renew.sh --verify-due >/dev/null 2>&1\n' "$v_m" "$v_h" >> "${cron_file}.tmp"
    mv -f "${cron_file}.tmp" "$cron_file" 2>/dev/null || true
    /etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1 || true
}

ACTION="${1:-}"
if [ "$ACTION" = "--sync-cron" ]; then
    sync_renew_cron
    exit 0
fi

LOCK_FILE="/tmp/daily_vip_renew.lock"
exec 8>"$LOCK_FILE"
if ! flock -n 8; then
    exit 0
fi

is_manual=0
is_verify=0
no_tg=0
for arg in "$@"; do
    case "$arg" in
        --manual|quick_send|user_intent|--force|renew|--now|1touch|one_touch|--status|status)
            is_manual=1
            ;;
        --verify-due)
            is_verify=1
            ;;
        --no-tg|--quiet)
            no_tg=1
            ;;
    esac
done

if [ "$is_manual" -eq 0 ] && { [ -f /tmp/doanduy_mesh_node_paused ] || [ -f /etc/config/doanduy_mesh_saved_svc ]; } && [ ! -f /tmp/duydoan5g_modem_meta ]; then
    if ! ls /dev/wwan* /dev/mhi* /dev/ttyUSB* /dev/ttyACM* /dev/ttyFMI* >/dev/null 2>&1; then
        exit 0
    fi
fi

probe_at_tier() {
    local dev="$1" tier="${2:-strong}" resp=""
    [ -n "$dev" ] && [ -c "$dev" ] || return 1
    case "$dev" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    resp=$(modem_lock_run /usr/bin/read_pcie_sms.lua -p "$dev" --at "ATI" 2>/dev/null)
                else
                    resp=$(/usr/bin/read_pcie_sms.lua -p "$dev" --at "ATI" 2>/dev/null)
                fi
            fi
            ;;
        *)
            if command -v atinout >/dev/null 2>&1; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    resp=$(modem_lock_run timeout 3 sh -c 'printf "ATI\r" | atinout - "$1" -' _ "$dev" 2>/dev/null)
                else
                    resp=$(timeout 3 sh -c 'printf "ATI\r" | atinout - "$1" -' _ "$dev" 2>/dev/null)
                fi
            fi
            if [ -z "$resp" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    resp=$(modem_lock_run /usr/bin/read_pcie_sms.lua -p "$dev" --at "ATI" 2>/dev/null)
                else
                    resp=$(/usr/bin/read_pcie_sms.lua -p "$dev" --at "ATI" 2>/dev/null)
                fi
            fi
            ;;
    esac
    printf '%s' "$resp" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR' && return 1
    if printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5[02]|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|T99W|DW593|Air724|OpenLuat'; then
        return 0
    fi
    [ "$tier" = "ok" ] && printf '%s' "$resp" | grep -q 'OK' && return 0
    return 1
}

probe_renew_port() {
    local p="" custom_p="" tier=""
    if [ -x /usr/bin/doanduy-modem-port ]; then
        p=$(/usr/bin/doanduy-modem-port at 2>/dev/null || true)
        if [ -n "$p" ] && [ -c "$p" ]; then
            echo "$p"
            return 0
        fi
    fi
    META_AT_PORT=""
    [ -f /tmp/duydoan5g_modem_meta ] && . /tmp/duydoan5g_modem_meta 2>/dev/null
    custom_p=$(cat /tmp/custom_at_port 2>/dev/null || cat /etc/custom_at_port 2>/dev/null)
    if [ -n "$custom_p" ] && [ -c "$custom_p" ]; then
        echo "$custom_p"
        return 0
    fi
    for p in "$META_AT_PORT" "$(cat /tmp/master_sms_port 2>/dev/null)"; do
        if probe_at_tier "$p" "strong"; then
            echo "$p"
            return 0
        fi
    done
    for tier in strong ok; do
        for p in /dev/wwan0at0 /dev/wwan1at0 /dev/mhi_DUN /dev/mhi_DUN0 /dev/ttyFMI0 /dev/ttyFMI1 /dev/wwan*at* /dev/mhi_DUN* /dev/ttyFMI* \
                 /dev/ttyUSB3 /dev/ttyUSB2 /dev/ttyUSB1 /dev/ttyUSB0 /dev/ttyACM0 /dev/ttyACM1 /dev/ttyUSB* /dev/ttyACM*; do
            if probe_at_tier "$p" "$tier"; then
                echo "$p" > /tmp/master_sms_port
                echo "$p"
                return 0
            fi
        done
    done
    for p in /dev/wwan0at0 /dev/mhi_DUN /dev/ttyFMI0 /dev/ttyUSB3 /dev/ttyUSB2 /dev/ttyUSB1 /dev/ttyUSB0; do
        [ -c "$p" ] && { echo "$p"; return 0; }
    done
    echo "/dev/ttyUSB3"
}

port=$(probe_renew_port)

# 1. Xac dinh SIM hien tai TRUC TIEP tu dung cong AT dang gui (tranh doc nham ICCID modem khac/cache cu)
read_live_iccid() {
    local p="${1:-$port}" iccid=""
    [ -n "$p" ] && [ -c "$p" ] || return 0
    case "$p" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    iccid=$(modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                else
                    iccid=$(/usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(/usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                fi
            fi
            ;;
        /dev/tty*)
            if command -v sms_tool >/dev/null 2>&1; then
                iccid=$(modem_lock_run sms_tool -d "$p" -D at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$(modem_lock_run sms_tool -d "$p" -D at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
            fi
            if [ -z "$iccid" ] && command -v atinout >/dev/null 2>&1; then
                iccid=$(printf 'AT+ICCID\r\n' | modem_lock_run timeout 3 atinout - "$p" - 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
            fi
            if [ -z "$iccid" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    iccid=$(modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                else
                    iccid=$(/usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(/usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                fi
            fi
            ;;
    esac
    printf '%s' "$iccid"
}

cur_iccid=$(read_live_iccid "$port")

if [ -z "$cur_iccid" ] && { [ "$ACTION" = "--status" ] || [ "$ACTION" = "status" ]; }; then
    for p in /tmp/sms_current_iccid /tmp/current_sim_iccid; do
        if [ -f "$p" ]; then
            match=$(grep -oE '[0-9]{18,22}' "$p" 2>/dev/null | head -1)
            if [ -n "$match" ]; then
                cur_iccid="$match"
                break
            fi
        fi
    done
fi

if [ -n "$cur_iccid" ]; then
    echo "$cur_iccid" > /tmp/sms_current_iccid
    echo "$cur_iccid" > /tmp/current_sim_iccid
else
    rm -f /tmp/sms_current_iccid /tmp/current_sim_iccid 2>/dev/null
fi

# 2. Kiem tra Whitelist: CHI CAC SIM VIP MAC DINH MOI DUOC PHEP GIA HAN GOI CUOC (Zero-Leak SHA-256)
DEFAULT_HASHES="a7a16520a4144e79d6b262ce4265a5d585154221b52803d8e8e6b62213e49865 c317b0ec0ee235c2bae6baf0efde7b03a05e35ad84cf794fc71a809802d47df9 e972c309ace289c3037d4479d79b983d02151f3868f003073085abf4bf508575"
ALLOWED_ICCIDS=$(cat /etc/config/allowed_iccids.dat 2>/dev/null | tr '\r\n' ' ')

is_sim_allowed=0
if [ -n "$cur_iccid" ]; then
    cur_hash=$(printf '%s' "$cur_iccid" | sha256sum 2>/dev/null | awk '{print $1}')
    for d_h in $DEFAULT_HASHES; do
        if [ -n "$cur_hash" ] && [ "$cur_hash" = "$d_h" ]; then
            is_sim_allowed=1
            break
        fi
    done
    if [ "$is_sim_allowed" -ne 1 ] && [ -n "$ALLOWED_ICCIDS" ]; then
        for a in $ALLOWED_ICCIDS; do
            clean_a=$(echo "$a" | tr -d '\r\n[:space:]')
            [ -z "$clean_a" ] && continue
            if [ "$cur_iccid" = "$clean_a" ] || { [ -n "$cur_hash" ] && [ "$cur_hash" = "$clean_a" ]; }; then
                is_sim_allowed=1
                break
            fi
        done
    fi
fi

masked_cur_iccid="898404******"
if [ -n "$cur_iccid" ] && [ ${#cur_iccid} -ge 10 ]; then
    pfx=$(echo "$cur_iccid" | cut -c1-6)
    sfx=$(echo "$cur_iccid" | cut -c17-20)
    [ -z "$sfx" ] && sfx=$(echo "$cur_iccid" | cut -c15-18)
    masked_cur_iccid="${pfx}******${sfx}"
fi

if [ "$is_sim_allowed" -ne 1 ]; then
    rm -f /tmp/daily_renew_schedule.dat /tmp/next_vip_renew_schedule.txt /tmp/daily_renew_target_time.txt /tmp/sms_custom_send_epoch 2>/dev/null
    echo "LOCKED" > /tmp/master_sim_status
    echo "0" > /tmp/sms_next_send_epoch
    echo "0" > /tmp/sms_next_wake_epoch
    
    if [ "$ACTION" = "--status" ] || [ "$ACTION" = "status" ]; then
        echo "🔒 LỊCH GIA HẠN SMS: ĐÃ KHÓA CHẶT 100% (SIM ngoài danh mục mặc định)"
        echo "Mã SIM: ${masked_cur_iccid} | Không lên lịch gửi bất kỳ tin nhắn nào."
        exit 0
    fi
    if [ "$is_manual" -eq 1 ]; then
        echo "🔒 BẢO VỆ AN TOÀN: PHÁT HIỆN SIM NGOÀI DANH SÁCH (${masked_cur_iccid})!"
        echo "HỆ THỐNG ĐÃ KHÓA TOÀN BỘ TÁC VỤ GỬI SMS ĐỂ TRÁNH MẤT TIỀN NGOÀI Ý MUỐN!"
        exit 1
    fi
    exit 0
fi

echo "VALID" > /tmp/master_sim_status

# 3. Kiem tra Circuit Breaker (CHỈ ÁP DỤNG KHI CHẠY TỰ ĐỘNG, BỎ QUA KHI THỰC THI THỦ CÔNG)
today=$(TZ='<+07>-7' date '+%Y-%m-%d')
LAST_SENT_FILE="/etc/config/sim_last_sent.dat"
is_sent_today() {
    [ -f "/tmp/sms_scheduled_sent_${today}_${cur_iccid}" ] && return 0
    if [ -f "$LAST_SENT_FILE" ]; then
        last_sent_date=$(cut -d'|' -f1 "$LAST_SENT_FILE" 2>/dev/null | tr -d ' \r\n')
        last_sent_iccid=$(cut -d'|' -f4 "$LAST_SENT_FILE" 2>/dev/null | tr -d ' \r\n')
        if [ "$last_sent_date" = "$today" ] && { [ -z "$last_sent_iccid" ] || [ "$last_sent_iccid" = "$cur_iccid" ]; }; then
            return 0
        fi
    fi
    return 1
}

if [ "$is_manual" -ne 1 ]; then
    if is_sent_today; then
        touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
        exit 0
    fi
fi

# 4. Tinh toan lich gui cho SIM VIP (POSIX decimal-safe: khong bao gio loi bat phan 08/09 trong BusyBox ash)
parse_custom_time

today_midnight=$(TZ='<+07>-7' date -d "${today} 00:00:00" +%s 2>/dev/null || date +%s)
target_epoch=$(( today_midnight + t_h*3600 + t_m*60 + t_s ))
target_hhmmss="$custom_time"
echo "${today}|${target_epoch}|${target_hhmmss}" > /tmp/daily_renew_schedule.dat
echo "${target_hhmmss} ngày ${today}" > /tmp/next_vip_renew_schedule.txt

# Cu phap goi cuoc tuy chinh tu nguoi dung hoac mac dinh 5G150N
renew_pkg=$(cat /etc/config/sms_renew_package.dat 2>/dev/null | tr -d ' \r\n')
[ -z "$renew_pkg" ] && renew_pkg="5G150N"
renew_dest=$(cat /etc/config/sms_renew_dest.dat 2>/dev/null | tr -d ' \r\n')
[ -z "$renew_dest" ] && renew_dest="191"

if [ "$ACTION" = "--status" ] || [ "$ACTION" = "status" ]; then
    echo "🟢 LỊCH GIA HẠN SIM VIP (${masked_cur_iccid}):"
    echo "Giờ gửi: ${target_hhmmss} | Cú pháp: ${renew_pkg} gửi ${renew_dest}"
    exit 0
fi

if [ "$is_manual" -ne 1 ]; then
    check_epoch="$target_epoch"
    [ "$is_verify" -eq 1 ] && check_epoch=$((target_epoch + 60))
    now_epoch=$(date +%s)
    if [ "$now_epoch" -lt "$check_epoch" ]; then
        wait_sec=$((check_epoch - now_epoch))
        if [ "$wait_sec" -le 120 ]; then
            if [ "$is_verify" -eq 1 ]; then
                sleep "$wait_sec"
            else
                log "⏳ Đúng lịch cron (${target_hhmmss}), chờ thêm ${wait_sec}s tới đúng giây hẹn..."
                sleep "$wait_sec"
            fi
        else
            log "⏭️ Chưa tới giờ hẹn (${target_hhmmss}, còn ${wait_sec}s) -> Bỏ qua."
            exit 0
        fi
    fi
    if is_sent_today; then
        touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
        exit 0
    fi
    [ "$is_verify" -eq 1 ] && log "⏰ [+60s Check] Quá ${target_hhmmss} 60s mà chưa ghi nhận gửi -> Gửi bù đúng 1 bộ SMS [${renew_pkg}]..."
fi

# Xác thực lại ICCID trực tiếp trên cổng AT ngay trước khi gửi (chống SIM bị tháo/đổi trong lúc chờ)
verify_iccid=$(read_live_iccid "$port")
if [ -z "$verify_iccid" ] || [ "$verify_iccid" != "$cur_iccid" ]; then
    log "🔒 DỪNG GỬI SMS: ICCID trước khi gửi (${verify_iccid:-trống}) không khớp SIM đã xác thực (${cur_iccid})!"
    exit 1
fi

# ==============================================================================
# 5. QUY TRÌNH GIA HẠN & ĐỔI IP THEO LỆNH CHUẨN CỦA ANH DUY (USB & PCIe):
# - USB (/dev/ttyUSB* /dev/ttyACM*): AT+CMGD=1,4 -> sleep 3 -> sms_tool send PKG -> sleep 2 -> sms_tool send Y
# - PCIe (/dev/mhi_DUN* /dev/wwan*at* /dev/ttyFMI*): AT+CMGD=1,4 -> AT+CMGF=1 + AT+CMGS + \x1A -> sleep 5 -> Y\x1A
# ==============================================================================
log "⚡ [Pha 1/4] Bắt đầu gửi SMS gia hạn [${renew_pkg}] tới [${renew_dest}] qua cổng [${port}]..."
touch /tmp/sms_sending.lock
trap 'rm -f /tmp/sms_sending.lock' EXIT
trap 'exit 1' INT TERM

send_pcie_at_sms() {
    local dev="$1" dest="$2" text="$3"
    if [ -x /usr/bin/read_pcie_sms.lua ]; then
        if command -v modem_lock_run >/dev/null 2>&1; then
            modem_lock_run /usr/bin/read_pcie_sms.lua -p "$dev" --send "$dest" "$text" >/dev/null 2>&1
            return $?
        else
            /usr/bin/read_pcie_sms.lua -p "$dev" --send "$dest" "$text" >/dev/null 2>&1
            return $?
        fi
    fi
    return 1
}

run_send_sms() {
    local dest="$1"
    local text="$2"
    local out="" rc=1
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if send_pcie_at_sms "$port" "$dest" "$text" 2>/dev/null; then
                return 0
            fi
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                out=$(/usr/bin/read_pcie_sms.lua -p "$port" --send "$dest" "$text" 2>&1)
                rc=$?
                [ "$rc" -eq 0 ] && return 0
            fi
            log "❌ PCIe SMS ($port) lỗi: $out"
            return 1
            ;;
        *)
            if command -v sms_tool >/dev/null 2>&1; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    out=$(modem_lock_run sms_tool -d "$port" send "$dest" "$text" 2>&1)
                else
                    out=$(sms_tool -d "$port" send "$dest" "$text" 2>&1)
                fi
                rc=$?
                if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qiE 'sucessfully|successfully|\+CMGS:' && ! printf '%s' "$out" | grep -qiE 'not sent|error'; then
                    return 0
                fi
            fi
            log "❌ USB SMS ($port) lỗi: $out"
            return 1
            ;;
    esac
}

pkg_sent=0
y_sent=0
pkg_state="/tmp/sms_pkg_sent_$today"
[ "$is_verify" -eq 1 ] && [ "$(cat "$pkg_state" 2>/dev/null)" = "${renew_dest}|${renew_pkg}|${cur_iccid}" ] && pkg_sent=1

case "$port" in
    /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
        if [ "$pkg_sent" -eq 0 ]; then
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at "AT+CMGD=1,4" >/dev/null 2>&1 || true
            fi
            if send_pcie_at_sms "$port" "$renew_dest" "$renew_pkg" 2>/dev/null; then
                pkg_sent=1
                printf '%s\n' "${renew_dest}|${renew_pkg}|${cur_iccid}" > "$pkg_state"
                log "✔️ [Pha 1/4] Đã gửi PCIe AT [${renew_pkg}] tới [${renew_dest}] qua [$port]. Chờ 5 giây..."
            else
                log "⚠️ [Pha 1/4] Gửi PCIe AT [${renew_pkg}] thất bại qua [$port]!"
            fi
            sleep 5
        fi
        if [ "$pkg_sent" -eq 1 ]; then
            if send_pcie_at_sms "$port" "$renew_dest" "Y" 2>/dev/null; then
                y_sent=1
                log "✔️ [Pha 2/4] Đã gửi PCIe AT xác nhận [Y] tới [${renew_dest}] qua [$port]. Chờ 5 giây..."
            else
                log "⚠️ [Pha 2/4] Gửi PCIe AT xác nhận [Y] thất bại qua [$port]!"
            fi
        fi
        ;;
    *)
        if [ "$pkg_sent" -eq 0 ]; then
            if command -v atinout >/dev/null 2>&1; then
                printf 'AT+CMGD=1,4\r' | timeout 3 atinout - "$port" - >/dev/null 2>&1 || true
            elif command -v sms_tool >/dev/null 2>&1; then
                timeout 3 sms_tool -d "$port" at "AT+CMGD=1,4" >/dev/null 2>&1 || true
            fi
            sleep 3
            if run_send_sms "$renew_dest" "$renew_pkg"; then
                pkg_sent=1
                printf '%s\n' "${renew_dest}|${renew_pkg}|${cur_iccid}" > "$pkg_state"
                log "✔️ [Pha 1/4] Đã gửi [${renew_pkg}] tới [${renew_dest}] qua [$port]. Chờ 2 giây..."
            else
                log "⚠️ [Pha 1/4] Gửi [${renew_pkg}] tới [${renew_dest}] thất bại qua [$port]!"
            fi
            sleep 2
        fi
        if [ "$pkg_sent" -eq 1 ]; then
            if run_send_sms "$renew_dest" "Y"; then
                y_sent=1
                log "✔️ [Pha 2/4] Đã gửi xác nhận [Y] tới [${renew_dest}] qua [$port]. Chờ 5 giây..."
            else
                log "⚠️ [Pha 2/4] Gửi xác nhận [Y] thất bại qua [$port]!"
            fi
        fi
        ;;
esac
rm -f /tmp/sms_sending.lock

if [ "$pkg_sent" -ne 1 ] || [ "$y_sent" -ne 1 ]; then
    log "⚠️ Gửi [${renew_pkg}] hoặc xác nhận [Y] chưa hoàn tất (pkg=$pkg_sent, y=$y_sent) -> Giữ trạng thái cho kiểm tra +60s gửi bù."
    exit 1
fi
rm -f "$pkg_state"

# Ghi nhớ Circuit Breaker ngay sau khi gửi 1 bộ SMS thành công (kèm ICCID tránh nhầm SIM khi hot-swap)
echo "${today}|${target_epoch}|${renew_pkg}|${cur_iccid}" > "$LAST_SENT_FILE"
touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
sync

sleep 5

# Pha 3: Tái kích hoạt interface 5G để đổi IP WAN (đọc đúng l3_device của interface mục tiêu)
META_IFACE=""; META_IFNAME=""
[ -f /tmp/duydoan5g_modem_meta ] && . /tmp/duydoan5g_modem_meta 2>/dev/null || true
target_iface="${META_IFACE:-duydoan_5g}"
log "📶 [Pha 3/4] Tái kích hoạt interface 5G (${target_iface}) để nhận IP WAN mới sạch sẽ..."
if [ -n "$META_IFACE" ]; then
    ( ifup "$META_IFACE" 2>/dev/null || ifup duydoan_5g 2>/dev/null || ifup wwan 2>/dev/null ) </dev/null >/dev/null 2>&1 8>&- &
else
    ( ifup duydoan_5g 2>/dev/null || ifup wwan 2>/dev/null || ifup wan 2>/dev/null ) </dev/null >/dev/null 2>&1 8>&- &
fi
sleep 5

l3_dev=""
if command -v ifstatus >/dev/null 2>&1; then
    l3_dev=$(ifstatus "$target_iface" 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
fi
new_ip=""
for _if in "$l3_dev" "$META_IFNAME"; do
    [ -n "$_if" ] || continue
    new_ip=$(ip -4 addr show "$_if" 2>/dev/null | grep -oE 'inet [0-9.]+' | head -1 | cut -d' ' -f2)
    [ -n "$new_ip" ] && break
done
log "🎯 [Hoàn tất] Modem đã tái kết nối sóng thành công! IP WAN mới: ${new_ip:-Đang đàm phán DHCP...}"

echo "{\"status\":\"sent\",\"package\":\"$renew_pkg\",\"dest\":\"$renew_dest\",\"time\":\"$(TZ='<+07>-7' date '+%H:%M:%S %d/%m/%Y')\",\"target_time\":\"$target_hhmmss\",\"new_ip\":\"${new_ip:-Mới}\"}" > /tmp/last_renew_success.json
sync
log "🎯 Chu kỳ gia hạn và đổi IP ngày $today đã hoàn tất xuất sắc."
exit 0
# [/VERIFIED-GOLDEN]
