#!/bin/sh
# [VERIFIED-GOLDEN: part3-daily-vip-renew-engine | 2026-12-04 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Golden-Window Auto-Roll SMS Renewal Engine (00:20:00 - 05:40:00 ICT)
export TZ='<+07>-7'
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LANG=C.UTF-8
export LC_ALL=C.UTF-8

STATE_FILE="${SMS_STATE_FILE:-/etc/config/sms_schedule_state.dat}"
HIST_FILE="${SMS_HIST_FILE:-/etc/config/sms_roll_history.dat}"
TIME_FILE="${SMS_TIME_FILE:-/etc/config/sms_custom_time.dat}"
PKG_FILE="${SMS_PKG_FILE:-/etc/config/sms_renew_package.dat}"
DEST_FILE="${SMS_DEST_FILE:-/etc/config/sms_renew_dest.dat}"
LAST_SENT_FILE="${SMS_LAST_SENT_FILE:-/etc/config/sim_last_sent.dat}"
LOCK_FILE="${SMS_LOCK_FILE:-/var/lock/daily_vip_renew.lock}"

MIN_SEC=1200    # 00:20:00 ICT
MAX_SEC=20400   # 05:40:00 ICT
SPAN=19201      # 20400 - 1200 + 1 (inclusive)
# Largest multiple of 19201 <= 16777216 (24-bit unsigned fits signed 32-bit ash on MIPS32/ARM)
REJ_LIMIT=16762473
MIN_GAP_PREV=900  # +-15 minutes from previous committed slot
MIN_GAP_HIST=300  # +-5 minutes from last 5 rolled days

dec_num() {
    local n
    n=$(printf '%s' "$1" | tr -cd '0-9' | sed 's/^0*//')
    printf '%s' "${n:-0}"
}

sec_to_hhmmss() {
    local s="$1" hh mm ss
    hh=$(( s / 3600 ))
    mm=$(( (s % 3600) / 60 ))
    ss=$(( s % 60 ))
    printf '%02d:%02d:%02d' "$hh" "$mm" "$ss"
}

hhmmss_to_sec() {
    local t="$1" rh rm rs th tm ts
    rh=$(printf '%s' "$t" | cut -d':' -f1)
    rm=$(printf '%s' "$t" | cut -d':' -f2)
    rs=$(printf '%s' "$t" | cut -d':' -f3)
    th=$(dec_num "$rh")
    tm=$(dec_num "$rm")
    ts=$(dec_num "${rs:-0}")
    [ "$th" -le 23 ] 2>/dev/null || return 1
    [ "$tm" -le 59 ] 2>/dev/null || return 1
    [ "$ts" -le 59 ] 2>/dev/null || return 1
    printf '%d' "$(( th * 3600 + tm * 60 + ts ))"
}

# Exact ICT (UTC+07, no DST) midnight epoch from current UTC epoch — never relies on GNU date -d
ict_midnight_epoch() {
    local now_e="$1" ict_sec
    ict_sec=$(( now_e + 25200 ))
    printf '%d' "$(( now_e - (ict_sec % 86400) ))"
}

ict_date_for_epoch() {
    local e="$1"
    TZ='<+07>-7' date -d "@${e}" '+%Y-%m-%d' 2>/dev/null || \
        awk -v e="$e" 'BEGIN{ print strftime("%Y-%m-%d", e + 25200, 1) }' 2>/dev/null || \
        TZ='<+07>-7' date '+%Y-%m-%d'
}

log() {
    if [ -f /tmp/daily_vip_renew.log ] && [ "$(wc -c < /tmp/daily_vip_renew.log 2>/dev/null || echo 0)" -gt 51200 ]; then
        tail -n 120 /tmp/daily_vip_renew.log > /tmp/daily_vip_renew.log.tmp 2>/dev/null && \
            mv -f /tmp/daily_vip_renew.log.tmp /tmp/daily_vip_renew.log 2>/dev/null
    fi
    echo "$(TZ='<+07>-7' date '+%Y-%m-%d %H:%M:%S') $1" >> /tmp/daily_vip_renew.log
}

write_atomic_600() {
    local dst="$1" tmp="${1}.tmp.$$" dir
    dir=$(dirname "$dst")
    mkdir -p "$dir" 2>/dev/null || return 1
    (
        umask 077
        cat > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$dst"
    ) || { rm -f "$tmp" 2>/dev/null; return 1; }
}

read_state_kv() {
    local key="$1"
    [ -f "$STATE_FILE" ] || return 0
    awk -F'=' -v k="$key" '$1==k { sub(/^[^=]*=/, ""); gsub(/\r/, ""); print; exit }' "$STATE_FILE" 2>/dev/null
}

load_state() {
    ST_AUTO_ROLL=$(read_state_kv AUTO_ROLL)
    [ -z "$ST_AUTO_ROLL" ] && ST_AUTO_ROLL="1"
    ST_NEXT_DATE=$(read_state_kv NEXT_SEND_DATE)
    ST_NEXT_SEC=$(read_state_kv NEXT_SEND_SEC)
    ST_NEXT_HHMMSS=$(read_state_kv NEXT_SEND_HHMMSS)
    ST_NEXT_EPOCH=$(read_state_kv NEXT_SEND_EPOCH)
    ST_PREV_HHMMSS=$(read_state_kv PREV_SEND_HHMMSS)
    ST_LAST_TX_ICCID=$(read_state_kv LAST_TX_ICCID)
    ST_LAST_TX_DATE=$(read_state_kv LAST_TX_DATE)
    ST_LAST_TX_EPOCH=$(read_state_kv LAST_TX_EPOCH)
    ST_LAST_TX_PKG=$(read_state_kv LAST_TX_PKG)
    ST_LAST_TX_DEST=$(read_state_kv LAST_TX_DEST)
    ST_LAST_TX_PHASE=$(read_state_kv LAST_TX_PHASE)
    [ -z "$ST_LAST_TX_PHASE" ] && ST_LAST_TX_PHASE="idle"
    ST_LAST_TX_MSG=$(read_state_kv LAST_TX_MSG)
}

save_state() {
    local s_msg
    s_msg=$(printf '%s' "$ST_LAST_TX_MSG" | tr '\r\n' '  ')
    cat <<EOF | write_atomic_600 "$STATE_FILE"
AUTO_ROLL=${ST_AUTO_ROLL:-1}
NEXT_SEND_DATE=${ST_NEXT_DATE}
NEXT_SEND_SEC=${ST_NEXT_SEC}
NEXT_SEND_HHMMSS=${ST_NEXT_HHMMSS}
NEXT_SEND_EPOCH=${ST_NEXT_EPOCH}
PREV_SEND_HHMMSS=${ST_PREV_HHMMSS}
LAST_TX_ICCID=${ST_LAST_TX_ICCID}
LAST_TX_DATE=${ST_LAST_TX_DATE}
LAST_TX_EPOCH=${ST_LAST_TX_EPOCH}
LAST_TX_PKG=${ST_LAST_TX_PKG}
LAST_TX_DEST=${ST_LAST_TX_DEST}
LAST_TX_PHASE=${ST_LAST_TX_PHASE:-idle}
LAST_TX_MSG=${s_msg}
EOF
    local rc=$?
    [ "$rc" -eq 0 ] || return 1
    if [ -n "$ST_NEXT_HHMMSS" ]; then
        printf '%s\n' "$ST_NEXT_HHMMSS" | write_atomic_600 "$TIME_FILE" || true
    fi
    sync
    return 0
}

# Cryptographic 24-bit unsigned draw from /dev/urandom (fail closed if unavailable)
rand_u24() {
    local r=""
    if [ ! -r /dev/urandom ]; then
        return 1
    fi
    if command -v od >/dev/null 2>&1; then
        r=$(od -An -N3 -tu4 /dev/urandom 2>/dev/null | tr -cd '0-9')
    elif command -v hexdump >/dev/null 2>&1; then
        local hx
        hx=$(hexdump -n 3 -e '3/1 "%02x"' /dev/urandom 2>/dev/null | tr -cd '0-9a-fA-F')
        [ "${#hx}" -eq 6 ] && r=$(( 0x$hx ))
    fi
    case "$r" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$r" -ge 0 ] && [ "$r" -le 16777215 ] || return 1
    printf '%d' "$r"
}

# Rejection-sampled uniform draw in [1200..20400] with anti-collision (+-15m prev, +-5m last 5 days)
roll_golden_seconds() {
    local prev_sec="$1" hist_secs="" attempt=0 draw_tries=0 r cand conflict h diff fallback=""
    if [ -f "$HIST_FILE" ]; then
        hist_secs=$(tail -n 5 "$HIST_FILE" 2>/dev/null | tr -cd '0-9\n' | tr '\n' ' ')
    fi
    while [ "$attempt" -lt 80 ]; do
        attempt=$((attempt + 1))
        draw_tries=0
        r=""
        while [ "$draw_tries" -lt 16 ]; do
            draw_tries=$((draw_tries + 1))
            r=$(rand_u24) || return 1
            [ "$r" -lt "$REJ_LIMIT" ] && break
            r=""
        done
        [ -n "$r" ] || return 1
        cand=$(( MIN_SEC + (r % SPAN) ))
        conflict=0

        # Law 1: >= +-900s (+-15 min) from previous committed slot
        if [ -n "$prev_sec" ]; then
            case "$prev_sec" in
                ''|*[!0-9]*) ;;
                *)
                    diff=$(( cand - prev_sec ))
                    [ "$diff" -lt 0 ] && diff=$(( -diff ))
                    [ "$diff" -lt "$MIN_GAP_PREV" ] && conflict=1
                    ;;
            esac
        fi
        [ "$conflict" -eq 0 ] && [ -z "$fallback" ] && fallback="$cand"

        # Law 2: >= +-300s (+-5 min) from last 5 committed days
        if [ "$conflict" -eq 0 ] && [ -n "$hist_secs" ]; then
            for h in $hist_secs; do
                case "$h" in ''|*[!0-9]*) continue ;; esac
                diff=$(( cand - h ))
                [ "$diff" -lt 0 ] && diff=$(( -diff ))
                if [ "$diff" -lt "$MIN_GAP_HIST" ]; then
                    conflict=1
                    break
                fi
            done
        fi

        if [ "$conflict" -eq 0 ]; then
            printf '%d' "$cand"
            return 0
        fi
    done

    if [ -n "$fallback" ]; then
        printf '%d' "$fallback"
        return 0
    fi
    return 1
}

append_roll_history() {
    local sec="$1"
    case "$sec" in ''|*[!0-9]*) return 1 ;; esac
    {
        [ -f "$HIST_FILE" ] && tail -n 4 "$HIST_FILE" 2>/dev/null
        printf '%d\n' "$sec"
    } | write_atomic_600 "$HIST_FILE"
}

parse_custom_time() {
    local ct sec
    ct=$(cat "$TIME_FILE" 2>/dev/null | tr -d ' \r\n')
    [ -z "$ct" ] && ct="01:25:30"
    sec=$(hhmmss_to_sec "$ct" 2>/dev/null || echo 5130)
    if [ "$sec" -lt "$MIN_SEC" ] || [ "$sec" -gt "$MAX_SEC" ]; then
        sec=5130
    fi
    custom_sec="$sec"
    custom_time=$(sec_to_hhmmss "$sec")
    t_h=$(( sec / 3600 ))
    t_m=$(( (sec % 3600) / 60 ))
    t_s=$(( sec % 60 ))
}

# One stable minute dispatcher in /etc/crontabs/root — zero daily crontab rewrites
sync_renew_cron() {
    local cron_file="/etc/crontabs/root" tmp_cron="/etc/crontabs/.root.tmp.$$"
    mkdir -p /etc/crontabs 2>/dev/null || return 1
    if [ -f "$cron_file" ]; then
        grep -v 'daily_vip_renew.sh' "$cron_file" > "$tmp_cron" 2>/dev/null || : > "$tmp_cron"
    else
        : > "$tmp_cron"
    fi
    printf '* * * * * /usr/bin/daily_vip_renew.sh --tick >/dev/null 2>&1 # DOANDUY_SMS_AUTO\n' >> "$tmp_cron"
    mv -f "$tmp_cron" "$cron_file" || { rm -f "$tmp_cron" 2>/dev/null; return 1; }
    /etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1 || true
    return 0
}

# Ensure next schedule slot is initialized (respecting AUTO_ROLL & ICT calendar)
ensure_schedule_initialized() {
    local now_e="$1" mid_e sec target_e
    mid_e=$(ict_midnight_epoch "$now_e")
    if [ -n "$ST_NEXT_SEC" ] && [ -n "$ST_NEXT_EPOCH" ] && [ "$ST_NEXT_SEC" -ge "$MIN_SEC" ] 2>/dev/null && [ "$ST_NEXT_SEC" -le "$MAX_SEC" ] 2>/dev/null; then
        # If stored slot is in the past beyond grace (>5m past or past window end 05:40:00), advance to next eligible day
        local slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        local slot_window_end=$(( slot_mid + MAX_SEC ))
        if [ "$now_e" -gt "$(( ST_NEXT_EPOCH + 300 ))" ] || [ "$now_e" -gt "$slot_window_end" ]; then
            if [ "$ST_AUTO_ROLL" = "1" ]; then
                sec=$(roll_golden_seconds "$ST_NEXT_SEC") || sec="$ST_NEXT_SEC"
                ST_PREV_HHMMSS="$ST_NEXT_HHMMSS"
            else
                parse_custom_time
                sec="$custom_sec"
            fi
            target_e=$(( mid_e + sec ))
            [ "$target_e" -le "$now_e" ] && target_e=$(( mid_e + 86400 + sec ))
            ST_NEXT_SEC="$sec"
            ST_NEXT_HHMMSS=$(sec_to_hhmmss "$sec")
            ST_NEXT_EPOCH="$target_e"
            ST_NEXT_DATE=$(ict_date_for_epoch "$target_e")
            save_state && [ "$ST_AUTO_ROLL" = "1" ] && append_roll_history "$sec"
        fi
        return 0
    fi
    parse_custom_time
    if [ "$ST_AUTO_ROLL" = "1" ]; then
        sec=$(roll_golden_seconds "$custom_sec") || sec="$custom_sec"
    else
        sec="$custom_sec"
    fi
    target_e=$(( mid_e + sec ))
    [ "$target_e" -le "$now_e" ] && target_e=$(( mid_e + 86400 + sec ))
    ST_NEXT_SEC="$sec"
    ST_NEXT_HHMMSS=$(sec_to_hhmmss "$sec")
    ST_NEXT_EPOCH="$target_e"
    ST_NEXT_DATE=$(ict_date_for_epoch "$target_e")
    save_state && [ "$ST_AUTO_ROLL" = "1" ] && append_roll_history "$sec"
}

commit_tomorrow_roll() {
    local now_e="$1" mid_e prev_s next_s next_e
    mid_e=$(ict_midnight_epoch "$now_e")
    prev_s="${ST_NEXT_SEC:-5130}"
    if [ "$ST_AUTO_ROLL" = "1" ]; then
        next_s=$(roll_golden_seconds "$prev_s") || {
            log "⚠️ Không quay được số ngẫu nhiên từ /dev/urandom — giữ nguyên giờ cũ (${ST_NEXT_HHMMSS})."
            next_s="$prev_s"
        }
    else
        parse_custom_time
        next_s="$custom_sec"
    fi
    next_e=$(( mid_e + 86400 + next_s ))
    ST_PREV_HHMMSS="${ST_NEXT_HHMMSS:-$(sec_to_hhmmss "$prev_s")}"
    ST_NEXT_SEC="$next_s"
    ST_NEXT_HHMMSS=$(sec_to_hhmmss "$next_s")
    ST_NEXT_EPOCH="$next_e"
    ST_NEXT_DATE=$(ict_date_for_epoch "$next_e")
    if save_state; then
        [ "$ST_AUTO_ROLL" = "1" ] && append_roll_history "$next_s"
        log "🎲 [Quay Số Ngày Mai] Đã chốt giờ gửi ngẫu nhiên ngày ${ST_NEXT_DATE}: ${ST_NEXT_HHMMSS} (Khung giờ vàng 00:20–05:40, cũ: ${ST_PREV_HHMMSS})."
        return 0
    fi
    return 1
}

ACTION="${1:-}"
mkdir -p /var/lock /etc/config /tmp 2>/dev/null

# Fast non-locking dry-run roll for verification & stress tests (ZERO flash write, ZERO SMS)
if [ "$ACTION" = "--dry-run-roll" ]; then
    load_state
    now_e=$(date +%s)
    prev_s="${2:-${ST_NEXT_SEC:-5130}}"
    cand_s=$(roll_golden_seconds "$prev_s") || { echo '{"success":false,"error":"urandom_failed"}'; exit 1; }
    mid_e=$(ict_midnight_epoch "$now_e")
    next_e=$(( mid_e + 86400 + cand_s ))
    hhmmss=$(sec_to_hhmmss "$cand_s")
    ndate=$(ict_date_for_epoch "$next_e")
    printf '{"success":true,"sec":%d,"hh":%d,"mm":%d,"ss":%d,"hhmmss":"%s","prev_sec":%d,"next_date":"%s","next_epoch":%d}\n' \
        "$cand_s" "$((cand_s/3600))" "$(((cand_s%3600)/60))" "$((cand_s%60))" "$hhmmss" "${prev_s:-0}" "$ndate" "$next_e"
    exit 0
fi

# Stable flock inode — NEVER unlink $LOCK_FILE!
exec 8>"$LOCK_FILE"
if ! flock -n 8; then
    [ "$ACTION" = "--tick" ] && exit 0
    exit 11
fi

if [ "$ACTION" = "--sync-cron" ]; then
    load_state
    now_e=$(date +%s)
    [ "$now_e" -ge 1700000000 ] 2>/dev/null && ensure_schedule_initialized "$now_e"
    sync_renew_cron
    exit $?
fi

if [ "$ACTION" = "--roll-next" ]; then
    load_state
    now_e=$(date +%s)
    if [ "$now_e" -lt 1700000000 ] 2>/dev/null; then
        echo '{"success":false,"message":"Đồng hồ hệ thống chưa đồng bộ NTP!"}'
        exit 1
    fi
    prev_s="${ST_NEXT_SEC:-5130}"
    next_s=$(roll_golden_seconds "$prev_s") || { echo '{"success":false,"message":"Lỗi đọc /dev/urandom"}'; exit 1; }
    mid_e=$(ict_midnight_epoch "$now_e")
    today_str=$(ict_date_for_epoch "$now_e")
    # If today already sent or candidate already passed today, schedule for tomorrow
    if [ "$ST_LAST_TX_DATE" = "$today_str" ] && case "$ST_LAST_TX_PHASE" in submitting|submitted|awaiting_confirmation|renewed|uncertain) true ;; *) false ;; esac; then
        next_e=$(( mid_e + 86400 + next_s ))
    else
        next_e=$(( mid_e + next_s ))
        [ "$next_e" -le "$(( now_e + 15 ))" ] && next_e=$(( mid_e + 86400 + next_s ))
    fi
    ST_PREV_HHMMSS="${ST_NEXT_HHMMSS:-$(sec_to_hhmmss "$prev_s")}"
    ST_NEXT_SEC="$next_s"
    ST_NEXT_HHMMSS=$(sec_to_hhmmss "$next_s")
    ST_NEXT_EPOCH="$next_e"
    ST_NEXT_DATE=$(ict_date_for_epoch "$next_e")
    if save_state; then
        append_roll_history "$next_s"
        sync_renew_cron >/dev/null 2>&1 || true
        printf '{"success":true,"schedule_time":"%s","next_send_date":"%s","next_send_epoch":%d,"prev_time":"%s"}\n' \
            "$ST_NEXT_HHMMSS" "$ST_NEXT_DATE" "$ST_NEXT_EPOCH" "$ST_PREV_HHMMSS"
        exit 0
    fi
    echo '{"success":false,"message":"Không ghi được trạng thái lịch gửi mới!"}'
    exit 1
fi

is_manual=0
is_force_override=0
is_verify=0
is_tick=0
roll_after_manual=0
no_tg=0
for arg in "$@"; do
    case "$arg" in
        --manual|quick_send|user_intent|--force|renew|--now|1touch|one_touch)
            is_manual=1
            ;;
        --force-override)
            is_manual=1
            is_force_override=1
            ;;
        --roll-after)
            roll_after_manual=1
            ;;
        --verify-due)
            is_verify=1
            ;;
        --tick)
            is_tick=1
            ;;
        --no-tg|--quiet)
            no_tg=1
            ;;
    esac
done

load_state

# Fast-path zero-modem-IO check for minute dispatcher (--tick)
if [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ]; then
    now_e=$(date +%s 2>/dev/null || echo 0)
    # Gate on sane synchronized NTP clock
    [ "$now_e" -ge 1700000000 ] 2>/dev/null || exit 0
    ensure_schedule_initialized "$now_e"
    today_now=$(ict_date_for_epoch "$now_e")

    # Handle pending verification check for today's original transaction (after +60s)
    if [ "$ST_LAST_TX_DATE" = "$today_now" ] && [ "$ST_LAST_TX_PHASE" = "awaiting_confirmation" ]; then
        if [ -n "$ST_LAST_TX_EPOCH" ] && [ "$now_e" -ge "$(( ST_LAST_TX_EPOCH + 60 ))" ] && [ "$now_e" -le "$(( ST_LAST_TX_EPOCH + 900 ))" ]; then
            is_verify=1
        fi
    fi

    if [ "$is_verify" -eq 0 ]; then
        # Exit in <3ms if not yet within 60s of scheduled epoch
        if [ -z "$ST_NEXT_EPOCH" ] || [ "$now_e" -lt "$(( ST_NEXT_EPOCH - 60 ))" ]; then
            exit 0
        fi
        # Past golden window end (05:40:00 ICT) -> roll tomorrow, NEVER fire paid SMS outside window
        slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        slot_win_end=$(( slot_mid + MAX_SEC ))
        if [ "$now_e" -gt "$slot_win_end" ] || [ "$now_e" -gt "$(( ST_NEXT_EPOCH + 300 ))" ]; then
            log "⏭️ Quá khung giờ vàng 00:20–05:40 cho lịch ${ST_NEXT_HHMMSS} (${ST_NEXT_DATE}) -> Không gửi trễ, quay số cho ngày mai."
            commit_tomorrow_roll "$now_e"
            exit 0
        fi
    fi
fi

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

read_meta_val() {
    local f="$1" k="$2"
    [ -f "$f" ] || return 0
    awk -F'=' -v k="$k" '$1==k { v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); gsub(/\r/,"",v); print v; exit }' "$f" 2>/dev/null
}

probe_renew_port() {
    local p="" custom_p="" tier="" meta_port=""
    if [ -x /usr/bin/doanduy-modem-port ]; then
        p=$(/usr/bin/doanduy-modem-port at 2>/dev/null || true)
        if [ -n "$p" ] && [ -c "$p" ]; then
            echo "$p"
            return 0
        fi
    fi
    meta_port=$(read_meta_val /tmp/duydoan5g_modem_meta_duydoan_5g META_AT_PORT)
    [ -z "$meta_port" ] && meta_port=$(read_meta_val /tmp/duydoan5g_modem_meta META_AT_PORT)
    custom_p=$(cat /tmp/custom_at_port 2>/dev/null || cat /etc/custom_at_port 2>/dev/null)
    if [ -n "$custom_p" ] && [ -c "$custom_p" ]; then
        echo "$custom_p"
        return 0
    fi
    for p in "$meta_port" "$(cat /tmp/master_sms_port 2>/dev/null)"; do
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

# 1. Xac dinh SIM hien tai TRUC TIEP tu dung cong AT dang gui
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

# 2. Whitelist check (Zero-Leak SHA-256)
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
    sfx=$(echo "$cur_iccid" | awk '{n=length($0); if(n>=4) print substr($0, n-3, 4)}')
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

now_epoch=$(date +%s 2>/dev/null || echo 0)
if [ "$now_epoch" -lt 1700000000 ] 2>/dev/null; then
    log "⏳ Đồng hồ chưa đồng bộ NTP (epoch=$now_epoch) -> Tạm hoãn gửi SMS để tránh sai khung giờ vàng."
    exit 0
fi

ensure_schedule_initialized "$now_epoch"
today=$(ict_date_for_epoch "$now_epoch")

# 3. 2-Layer Anti-Double-Send Circuit Breaker (ICCID + ICT Date + Transaction Phase)
is_tx_consumed_today() {
    [ -f "/tmp/sms_scheduled_sent_${today}_${cur_iccid}" ] && return 0
    if [ "$ST_LAST_TX_DATE" = "$today" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ]; then
        case "$ST_LAST_TX_PHASE" in
            submitting|submitted|renewed|uncertain) return 0 ;;
        esac
    fi
    if [ -f "$LAST_SENT_FILE" ]; then
        local l_date l_iccid
        l_date=$(cut -d'|' -f1 "$LAST_SENT_FILE" 2>/dev/null | tr -d ' \r\n')
        l_iccid=$(cut -d'|' -f4 "$LAST_SENT_FILE" 2>/dev/null | tr -d ' \r\n')
        if [ "$l_date" = "$today" ] && [ -n "$l_iccid" ] && [ "$l_iccid" = "$cur_iccid" ]; then
            return 0
        fi
    fi
    return 1
}

renew_pkg=$(cat "$PKG_FILE" 2>/dev/null | tr -d ' \r\n')
[ -z "$renew_pkg" ] && renew_pkg="5G150N"
renew_dest=$(cat "$DEST_FILE" 2>/dev/null | tr -d ' \r\n')
[ -z "$renew_dest" ] && renew_dest="191"

target_epoch="$ST_NEXT_EPOCH"
target_hhmmss="$ST_NEXT_HHMMSS"
echo "${ST_NEXT_DATE}|${target_epoch}|${target_hhmmss}" > /tmp/daily_renew_schedule.dat
echo "${target_hhmmss} ngày ${ST_NEXT_DATE}" > /tmp/next_vip_renew_schedule.txt
echo "$target_epoch" > /tmp/sms_next_send_epoch
echo "$(( target_epoch - 120 ))" > /tmp/sms_next_wake_epoch

if [ "$ACTION" = "--status" ] || [ "$ACTION" = "status" ]; then
    echo "🟢 LỊCH GIA HẠN SIM VIP (${masked_cur_iccid}):"
    echo "Lịch kế tiếp: ${target_hhmmss} ngày ${ST_NEXT_DATE} | Auto-Roll: ${ST_AUTO_ROLL} | Cú pháp: ${renew_pkg} gửi ${renew_dest}"
    echo "Giao dịch gần nhất: ${ST_LAST_TX_PHASE} (${ST_LAST_TX_DATE:-chưa có})"
    exit 0
fi

# Block duplicate paid send on manual unless explicit --force-override
if [ "$is_manual" -eq 1 ] && [ "$is_force_override" -ne 1 ]; then
    if is_tx_consumed_today; then
        log "🛡️ Chặn gửi trùng thủ công: SIM ${masked_cur_iccid} đã có giao dịch trạng thái [${ST_LAST_TX_PHASE}] hôm nay (${today}). Dùng --force-override nếu cố ý gửi lại."
        exit 2
    fi
fi

# Scheduled run / verify timing gate
if [ "$is_manual" -ne 1 ]; then
    if is_tx_consumed_today && [ "$is_verify" -ne 1 ]; then
        touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
        exit 0
    fi
    if [ "$is_verify" -ne 1 ]; then
        now_epoch=$(date +%s)
        if [ "$now_epoch" -lt "$target_epoch" ]; then
            wait_sec=$(( target_epoch - now_epoch ))
            if [ "$wait_sec" -le 65 ]; then
                log "⏳ Đúng phút hẹn (${target_hhmmss}), chờ thêm ${wait_sec}s tới đúng giây ngẫu nhiên..."
                sleep "$wait_sec"
            else
                exit 0
            fi
        fi
        # Re-read time & state after sleep (guards against clock step or concurrent manual send)
        load_state
        now_epoch=$(date +%s)
        today=$(ict_date_for_epoch "$now_epoch")
        if is_tx_consumed_today; then
            touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
            exit 0
        fi
        slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        slot_win_end=$(( slot_mid + MAX_SEC ))
        if [ "$now_epoch" -lt "$(( ST_NEXT_EPOCH - 2 ))" ] || [ "$now_epoch" -gt "$slot_win_end" ]; then
            exit 0
        fi
    fi
fi

# Re-verify live ICCID immediately before paid modem I/O
verify_iccid=$(read_live_iccid "$port")
if [ -z "$verify_iccid" ] || [ "$verify_iccid" != "$cur_iccid" ]; then
    log "🔒 DỪNG GỬI SMS: ICCID trước khi gửi (${verify_iccid:-trống}) không khớp SIM đã xác thực (${masked_cur_iccid})!"
    exit 1
fi

# Helper: read recent carrier SMS without wiping inbox!
read_carrier_inbox_tail() {
    local p="$1" dest="$2" raw=""
    case "$p" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" >/dev/null 2>&1 || true
                [ -f /tmp/sms_inbox.json ] && raw=$(cat /tmp/sms_inbox.json 2>/dev/null)
            fi
            ;;
        *)
            if command -v sms_tool >/dev/null 2>&1; then
                raw=$(modem_lock_run sms_tool -s ME -d "$p" recv 2>/dev/null || true)
                raw="${raw}
$(modem_lock_run sms_tool -s SM -d "$p" recv 2>/dev/null || true)"
            fi
            ;;
    esac
    printf '%s' "$raw"
}

extract_latest_reply_from() {
    local raw="$1" dest="$2"
    printf '%s\n' "$raw" | tr -d '\r' | sed 's/\\n/\n/g' | awk -v d="$dest" '
        BEGIN { cur=""; buf="" }
        /^From:/ || /Tin nhắn .* từ / {
            if (cur == d && buf != "") last = buf;
            cur=""; buf="";
            if (index($0, d) > 0) cur = d;
            next;
        }
        /^MSG:/ || /^\[ (THẺ SIM|ROUTER)/ {
            if (cur == d && buf != "") last = buf;
            cur=""; buf="";
            next;
        }
        { if (cur == d) buf = (buf ? buf " " : "") $0 }
        END {
            if (cur == d && buf != "") last = buf;
            print last;
        }
    '
}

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
    local dest="$1" text="$2" out="" rc=1
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            send_pcie_at_sms "$port" "$dest" "$text" 2>/dev/null && return 0
            log "❌ PCIe SMS ($port) lỗi khi gửi tới $dest"
            return 1
            ;;
        *)
            if command -v sms_tool >/dev/null 2>&1; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    out=$(modem_lock_run timeout 20 sms_tool -d "$port" send "$dest" "$text" 2>&1)
                else
                    out=$(timeout 20 sms_tool -d "$port" send "$dest" "$text" 2>&1)
                fi
                rc=$?
                if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qiE 'sucessfully|successfully|\+CMGS:' && ! printf '%s' "$out" | grep -qiE 'not sent|error'; then
                    return 0
                fi
                [ "$rc" -eq 124 ] && return 124
            fi
            log "❌ USB SMS ($port) lỗi (rc=$rc): $out"
            return 1
            ;;
    esac
}

# ==============================================================================
# 4. SAFE CARRIER-CORRELATED RENEWAL FLOW (NO BLIND INBOX WIPE, NO BLIND DOUBLE-CHARGE)
# ==============================================================================
touch /tmp/sms_sending.lock
trap 'rm -f /tmp/sms_sending.lock' EXIT
trap 'exit 1' INT TERM

rm -f /tmp/sms_insufficient_funds /tmp/sms_renew_success 2>/dev/null

# Snapshot inbox BEFORE sending package so we only match NEW carrier replies
inbox_before=$(read_carrier_inbox_tail "$port" "$renew_dest")
reply_before=$(extract_latest_reply_from "$inbox_before" "$renew_dest")
before_fp=$(printf '%s' "$reply_before" | sha256sum 2>/dev/null | awk '{print $1}')

if [ "$is_verify" -ne 1 ]; then
    # Durability barrier BEFORE handing paid SMS to modem
    ST_LAST_TX_ICCID="$cur_iccid"
    ST_LAST_TX_DATE="$today"
    ST_LAST_TX_EPOCH="$now_epoch"
    ST_LAST_TX_PKG="$renew_pkg"
    ST_LAST_TX_DEST="$renew_dest"
    ST_LAST_TX_PHASE="submitting"
    ST_LAST_TX_MSG="Đang gửi ${renew_pkg} tới ${renew_dest} qua ${port}"
    save_state || { log "❌ Không thể lưu trạng thái trước khi gửi — dừng an toàn!"; exit 1; }

    log "⚡ [Pha 1/4] Bắt đầu gửi SMS gia hạn [${renew_pkg}] tới [${renew_dest}] qua cổng [${port}] (bảo toàn hộp thư SMS)..."
    run_send_sms "$renew_dest" "$renew_pkg"
    send_rc=$?
    if [ "$send_rc" -eq 124 ]; then
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="Timeout sau khi gửi ${renew_pkg} tới ${renew_dest} — dừng để chống trừ tiền đúp"
        save_state
        log "⚠️ [UNCERTAIN] Timeout gửi [${renew_pkg}] -> Đánh dấu uncertain, KHÔNG tự gửi đúp."
        exit 1
    elif [ "$send_rc" -ne 0 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="Modem từ chối gửi ${renew_pkg} tới ${renew_dest}"
        save_state
        log "❌ [Pha 1/4] Gửi [${renew_pkg}] thất bại qua [${port}]!"
        exit 1
    fi

    ST_LAST_TX_PHASE="awaiting_confirmation"
    ST_LAST_TX_MSG="Đã gửi ${renew_pkg} tới ${renew_dest}, đang chờ tổng đài phản hồi"
    save_state
    log "✔️ [Pha 1/4] Đã gửi [${renew_pkg}] tới [${renew_dest}]. Đang đọc phản hồi tổng đài..."
else
    # Verify mode operates strictly on today's pending transaction snapshot
    renew_pkg="${ST_LAST_TX_PKG:-$renew_pkg}"
    renew_dest="${ST_LAST_TX_DEST:-$renew_dest}"
    log "🔎 [Verify] Kiểm tra phản hồi tổng đài cho giao dịch [${renew_pkg} -> ${renew_dest}]..."
fi

# Poll carrier reply up to 18s (3 x 6s) and correlate BEFORE sending Y
carrier_reply=""
need_confirm_y=0
already_renewed=0
low_balance=0
poll_i=0
while [ "$poll_i" -lt 3 ]; do
    poll_i=$((poll_i + 1))
    sleep 6
    inbox_now=$(read_carrier_inbox_tail "$port" "$renew_dest")
    cand_reply=$(extract_latest_reply_from "$inbox_now" "$renew_dest")
    cand_fp=$(printf '%s' "$cand_reply" | sha256sum 2>/dev/null | awk '{print $1}')
    if [ -n "$cand_reply" ] && [ "$cand_fp" != "$before_fp" ]; then
        carrier_reply="$cand_reply"
        break
    fi
done

if [ -n "$carrier_reply" ]; then
    printf '%s\n' "$carrier_reply" > /tmp/sms_last_response.txt
    if printf '%s' "$carrier_reply" | grep -qiE 'khong du|so du khong|tai khoan goc|nap them|insufficient'; then
        low_balance=1
    elif printf '%s' "$carrier_reply" | grep -qiE 'thanh cong|da dang ky|da gia han|successfully|active'; then
        already_renewed=1
    elif printf '%s' "$carrier_reply" | grep -qiE 'soan[[:space:]]+Y|gui[[:space:]]+Y|xac nhan|reply[[:space:]]+Y|confirm'; then
        need_confirm_y=1
    fi
fi

if [ "$low_balance" -eq 1 ]; then
    echo "1" > /tmp/sms_insufficient_funds
    ST_LAST_TX_PHASE="failed"
    ST_LAST_TX_MSG="Tài khoản gốc không đủ để gia hạn ${renew_pkg}"
    save_state
    log "💸 [Cảnh Báo] Tổng đài báo tài khoản không đủ -> KHÔNG gửi Y!"
    # Roll tomorrow on scheduled run so scheduler keeps rotating
    [ "$is_manual" -eq 0 ] && commit_tomorrow_roll "$(date +%s)"
    exit 1
fi

if [ "$need_confirm_y" -eq 1 ]; then
    # Recheck ICCID before sending confirmation Y
    verify_iccid2=$(read_live_iccid "$port")
    if [ -z "$verify_iccid2" ] || [ "$verify_iccid2" != "$cur_iccid" ]; then
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="SIM thay đổi trước khi gửi xác nhận Y — đã dừng an toàn"
        save_state
        exit 1
    fi
    log "✔️ [Pha 2/4] Tổng đài yêu cầu xác nhận -> Đang gửi [Y] tới [${renew_dest}]..."
    if run_send_sms "$renew_dest" "Y"; then
        ST_LAST_TX_PHASE="renewed"
        ST_LAST_TX_MSG="Đã gửi ${renew_pkg} & xác nhận Y theo yêu cầu tổng đài ${renew_dest}"
        echo "1" > /tmp/sms_renew_success
        log "✔️ [Pha 2/4] Đã gửi xác nhận [Y] thành công!"
    else
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="Đã gửi ${renew_pkg} nhưng gửi xác nhận Y không nhận được xác nhận từ modem"
        save_state
        [ "$is_manual" -eq 0 ] && commit_tomorrow_roll "$(date +%s)"
        exit 1
    fi
elif [ "$already_renewed" -eq 1 ]; then
    ST_LAST_TX_PHASE="renewed"
    ST_LAST_TX_MSG="Tổng đài ${renew_dest} đã xác nhận gia hạn ${renew_pkg} thành công"
    echo "1" > /tmp/sms_renew_success
    log "✔️ [Pha 2/4] Tổng đài đã xác nhận gia hạn thành công (không cần gửi Y)!"
else
    # Package was submitted, carrier prompt not yet visible in inbox
    ST_LAST_TX_PHASE="submitted"
    ST_LAST_TX_MSG="Đã gửi ${renew_pkg} tới ${renew_dest}; chưa thấy tin yêu cầu Y trong hộp thư"
    echo "1" > /tmp/sms_renew_success
    log "ℹ️ [Pha 2/4] Đã gửi [${renew_pkg}] nhưng chưa thấy tin nhắc soạn Y từ [${renew_dest}] — bỏ qua gửi Y mù để tránh tốn phí."
fi

rm -f /tmp/sms_sending.lock

# Persist unified circuit breaker + transaction record (ICCID-keyed!)
printf '%s|%s|%s|%s\n' "$today" "$now_epoch" "$renew_pkg" "$cur_iccid" | write_atomic_600 "$LAST_SENT_FILE"
touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
save_state

# Roll TOMORROW's random Golden-Window HH:MM:SS after recording today's submission
if [ "$is_manual" -eq 0 ] || [ "$roll_after_manual" -eq 1 ]; then
    commit_tomorrow_roll "$(date +%s)"
fi

sleep 5

# Pha 3: Refresh 5G interface to obtain clean WAN IP (per-interface metadata parsed as data)
target_iface=$(read_meta_val /tmp/duydoan5g_modem_meta_duydoan_5g META_IFACE)
[ -z "$target_iface" ] && target_iface=$(read_meta_val /tmp/duydoan5g_modem_meta META_IFACE)
[ -z "$target_iface" ] && target_iface="duydoan_5g"
meta_ifname=$(read_meta_val "/tmp/duydoan5g_modem_meta_${target_iface}" META_IFNAME)
[ -z "$meta_ifname" ] && meta_ifname=$(read_meta_val /tmp/duydoan5g_modem_meta META_IFNAME)

log "📶 [Pha 3/4] Tái kích hoạt interface 5G (${target_iface}) để nhận IP WAN mới sạch sẽ..."
( ifup "$target_iface" 2>/dev/null || ifup duydoan_5g 2>/dev/null || ifup wwan 2>/dev/null ) </dev/null >/dev/null 2>&1 8>&- &
sleep 5

l3_dev=""
if command -v ifstatus >/dev/null 2>&1; then
    l3_dev=$(ifstatus "$target_iface" 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
fi
new_ip=""
for _if in "$l3_dev" "$meta_ifname"; do
    [ -n "$_if" ] || continue
    new_ip=$(ip -4 addr show "$_if" 2>/dev/null | grep -oE 'inet [0-9.]+' | head -1 | cut -d' ' -f2)
    [ -n "$new_ip" ] && break
done
log "🎯 [Hoàn tất] Modem tái kết nối sóng thành công! IP WAN mới: ${new_ip:-Đang đàm phán DHCP...}"

cat <<EOF > /tmp/last_renew_success.json.tmp.$$
{"status":"${ST_LAST_TX_PHASE}","package":"${renew_pkg}","dest":"${renew_dest}","time":"$(TZ='<+07>-7' date '+%H:%M:%S %d/%m/%Y')","target_time":"${target_hhmmss}","next_time":"${ST_NEXT_HHMMSS}","next_date":"${ST_NEXT_DATE}","new_ip":"${new_ip:-Mới}"}
EOF
mv -f /tmp/last_renew_success.json.tmp.$$ /tmp/last_renew_success.json 2>/dev/null || rm -f /tmp/last_renew_success.json.tmp.$$
sync
log "🎯 Chu kỳ gia hạn ngày ${today} hoàn tất (${ST_LAST_TX_PHASE}) — Lịch tiếp theo: ${ST_NEXT_HHMMSS} (${ST_NEXT_DATE})."
exit 0
# [/VERIFIED-GOLDEN]
