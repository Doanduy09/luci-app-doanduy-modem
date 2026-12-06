#!/bin/sh
# [VERIFIED-GOLDEN: part3-daily-vip-renew-engine | 2026-12-04 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Golden-Window Auto-Roll SMS Renewal Engine (00:20:00 - 05:40:00 ICT)
export TZ='<+07>-7'
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LANG=C.UTF-8
export LC_ALL=C.UTF-8

STATE_FILE="${SMS_STATE_FILE:-/etc/config/sms_schedule_state.dat}"
LEDGER_FILE="${SMS_LEDGER_FILE:-/etc/config/doanduy_sms_tx_ledger}"
HIST_FILE="${SMS_HIST_FILE:-/etc/config/sms_roll_history.dat}"
TIME_FILE="${SMS_TIME_FILE:-/etc/config/sms_custom_time.dat}"
PKG_FILE="${SMS_PKG_FILE:-/etc/config/sms_renew_package.dat}"
DEST_FILE="${SMS_DEST_FILE:-/etc/config/sms_renew_dest.dat}"
LAST_SENT_FILE="${SMS_LAST_SENT_FILE:-/etc/config/sim_last_sent.dat}"
LOCK_FILE="${SMS_LOCK_FILE:-/var/lock/daily_vip_renew.lock}"

MIN_SEC=1200       # 00:20:00 ICT
MAX_SEC=20400      # 05:40:00 ICT (strict hard cutoff — NEVER transmit past 05:40:00!)
MAX_ROLL_SEC=20340 # 05:39:00 ICT (rolled slots always leave >=60s headroom before 05:40:00)
SPAN=19141         # 20340 - 1200 + 1 (inclusive)
# Largest multiple of 19141 <= 16777216 (24-bit unsigned fits signed 32-bit ash on MIPS32/ARM)
REJ_LIMIT=16767516
MIN_GAP_PREV=900   # +-15 minutes from previous committed slot
MIN_GAP_HIST=300   # +-5 minutes from last 5 rolled days

dec_num() {
    local n
    n=$(printf '%s' "$1" | tr -cd '0-9' | sed 's/^0*//')
    printf '%s' "${n:-0}"
}

mask_iccid() {
    local ic="$1" pfx sfx
    if [ "${#ic}" -lt 10 ]; then
        printf 'Khong xac dinh'
        return 0
    fi
    pfx=$(printf '%s' "$ic" | cut -c1-6)
    sfx=$(printf '%s' "$ic" | awk '{n=length($0); if(n>=4) print substr($0, n-3, 4)}')
    printf '%s******%s' "$pfx" "$sfx"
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

ict_ts14_for_epoch() {
    local e="$1"
    TZ='<+07>-7' date -d "@${e}" '+%Y%m%d%H%M%S' 2>/dev/null || \
        awk -v e="$e" 'BEGIN{ print strftime("%Y%m%d%H%M%S", e + 25200, 1) }' 2>/dev/null || \
        TZ='<+07>-7' date '+%Y%m%d%H%M%S'
}

# Per-(ICCID, ICT Date) durable transaction ledger — force STRING comparison in BusyBox awk (19-digit ICCIDs alias as float!)
ledger_get() {
    local d="$1" ic="$2" row="" row_ic=""
    [ -f "$LEDGER_FILE" ] && [ -n "$d" ] && [ -n "$ic" ] || return 1
    row=$(awk -F'|' -v dt="$d" -v id="$ic" '("x"$1)==("x"dt) && ("x"$2)==("x"id) { line=$0 } END { if (line != "") print line }' "$LEDGER_FILE" 2>/dev/null)
    [ -n "$row" ] || return 1
    row_ic=$(printf '%s' "$row" | cut -d'|' -f2)
    [ "$row_ic" = "$ic" ] || return 1
    printf '%s' "$row"
}

ledger_has_pending_today() {
    # Direct-send mode (Multi-SIM compatible): never polls SMS inbox after scheduled submission
    return 1
}

ledger_upsert() {
    local d="$1" ic="$2" ph="$3" ep="$4" pk="$5" ds="$6" bfps="$7" msg="$8"
    [ -n "$d" ] && [ -n "$ic" ] || return 1
    local safe_msg safe_bfps existing=""
    safe_msg=$(printf '%s' "$msg" | tr '|\r\n' '   ')
    safe_bfps=$(printf '%s' "$bfps" | tr -cd '0-9a-fA-F,')
    # Abort BEFORE rewriting if an existing ledger file cannot be read cleanly!
    if [ -f "$LEDGER_FILE" ]; then
        [ -r "$LEDGER_FILE" ] || return 1
        existing=$(awk -F'|' -v dt="$d" -v id="$ic" '!(("x"$1)==("x"dt) && ("x"$2)==("x"id))' "$LEDGER_FILE") || return 1
    fi
    {
        [ -n "$existing" ] && printf '%s\n' "$existing" | tail -n 63
        printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$d" "$ic" "$ph" "$ep" "$pk" "$ds" "$safe_bfps" "$safe_msg"
    } | write_atomic_600 "$LEDGER_FILE" || return 1
    sync
    return 0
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
    ST_LAST_TX_BEFORE_FP=$(read_state_kv LAST_TX_BEFORE_FP)
}

save_state() {
    local s_msg
    s_msg=$(printf '%s' "$ST_LAST_TX_MSG" | tr '\r\n' '  ')
    # Canonical STATE_FILE is the sole authoritative schedule store (no split mirror writes!)
    cat <<EOF | write_atomic_600 "$STATE_FILE" || return 1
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
LAST_TX_BEFORE_FP=${ST_LAST_TX_BEFORE_FP}
EOF
    sync
    return 0
}

# Cryptographic 24-bit unsigned draw from /dev/urandom (fail closed if unavailable)
rand_u24() {
    local r=""
    if [ ! -r /dev/urandom ]; then
        return 1
    fi
    if command -v hexdump >/dev/null 2>&1; then
        local hx
        hx=$(hexdump -n 3 -e '3/1 "%02x"' /dev/urandom 2>/dev/null | tr -cd '0-9a-fA-F')
        [ "${#hx}" -eq 6 ] && r=$(( 0x$hx ))
    elif command -v od >/dev/null 2>&1; then
        local hx
        hx=$(od -An -N3 -tx1 /dev/urandom 2>/dev/null | tr -cd '0-9a-fA-F')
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
    local ct="" sec
    # Canonical STATE_FILE is sole schedule input after migration; read legacy TIME_FILE only if STATE_FILE absent
    if [ -f "$STATE_FILE" ]; then
        ct=$(read_state_kv NEXT_SEND_HHMMSS | tr -d ' \r\n')
    elif [ -f "$TIME_FILE" ]; then
        ct=$(cat "$TIME_FILE" 2>/dev/null | tr -d ' \r\n')
    fi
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
        # If stored slot is in the past beyond min(slot + 300, 05:40:00), advance
        local slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        local slot_window_end=$(( slot_mid + MAX_SEC ))
        local slot_deadline=$(( ST_NEXT_EPOCH + 300 ))
        [ "$slot_window_end" -lt "$slot_deadline" ] && slot_deadline="$slot_window_end"
        if [ "$now_e" -gt "$slot_deadline" ]; then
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

    # Direct-send Multi-SIM mode: never wake up to poll SMS inbox; only trigger on scheduled window
    if [ "$is_verify" -eq 0 ]; then
        # Exit in <3ms if not yet within 60s of scheduled epoch (prepares before final slot!)
        if [ -z "$ST_NEXT_EPOCH" ] || [ "$now_e" -lt "$(( ST_NEXT_EPOCH - 60 ))" ]; then
            exit 0
        fi
        # Past min(slot + 300, 05:40:00) -> roll tomorrow, NEVER transmit past 05:40:00!
        slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        slot_win_end=$(( slot_mid + MAX_SEC ))
        slot_deadline=$(( ST_NEXT_EPOCH + 300 ))
        [ "$slot_win_end" -lt "$slot_deadline" ] && slot_deadline="$slot_win_end"
        if [ "$now_e" -gt "$slot_deadline" ]; then
            log "⏭️ Quá hạn khung giờ vàng 00:20–05:40 cho lịch ${ST_NEXT_HHMMSS} (${ST_NEXT_DATE}) -> Không gửi trễ, quay số cho ngày mai."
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
                iccid=$(modem_lock_run timeout 3 sms_tool -d "$p" -D at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$(modem_lock_run timeout 3 sms_tool -d "$p" -D at 'AT+CCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$(modem_lock_run timeout 3 sms_tool -d "$p" -D at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
            fi
            if [ -z "$iccid" ] && command -v atinout >/dev/null 2>&1; then
                iccid=$(printf 'AT+ICCID\r\n' | modem_lock_run timeout 3 atinout - "$p" - 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$(printf 'AT+CCID\r\n' | modem_lock_run timeout 3 atinout - "$p" - 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
            fi
            if [ -z "$iccid" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    iccid=$(modem_lock_run timeout 3 /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(modem_lock_run timeout 3 /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+CCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(modem_lock_run timeout 3 /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                else
                    iccid=$(timeout 3 /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+ICCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(timeout 3 /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+CCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$(timeout 3 /usr/bin/read_pcie_sms.lua -p "$p" --at 'AT+QCCID' 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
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

# 3. Durable Per-(ICCID, ICT Date) Anti-Double-Send Circuit Breaker
is_tx_consumed_today() {
    [ -f "/tmp/sms_scheduled_sent_${today}_${cur_iccid}" ] && return 0
    local lrow lph
    lrow=$(ledger_get "$today" "$cur_iccid" || true)
    if [ -n "$lrow" ]; then
        lph=$(printf '%s' "$lrow" | cut -d'|' -f3)
        case "$lph" in
            submitting|awaiting_confirmation|confirm_submitting|submitted|renewed|uncertain) return 0 ;;
        esac
    fi
    if [ "$ST_LAST_TX_DATE" = "$today" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ]; then
        case "$ST_LAST_TX_PHASE" in
            submitting|awaiting_confirmation|confirm_submitting|submitted|renewed|uncertain) return 0 ;;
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

# Bind verify mode strictly to the CURRENT LIVE SIM's own (today, cur_iccid) ledger record!
TX_ICCID="$cur_iccid"
TX_PHASE="idle"
TX_EPOCH="$now_epoch"
TX_PKG="$renew_pkg"
TX_DEST="$renew_dest"
TX_BASE_FPS=""
if [ "$is_verify" -eq 1 ]; then
    # Direct-send mode (Multi-SIM): inbox verification disabled — exit cleanly if invoked manually
    exit 0
fi

# Scheduled run early circuit-breaker check (before touching inbox)
if [ "$is_manual" -ne 1 ] && [ "$is_verify" -ne 1 ]; then
    if is_tx_consumed_today; then
        touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
        exit 0
    fi
    locked_slot_epoch="$ST_NEXT_EPOCH"
    locked_slot_sec="$ST_NEXT_SEC"
fi

# Pin physical sysfs device identity of $port so hot-unplug/node-reuse can NEVER redirect reads or sends!
resolve_port_sysfs() {
    local p="$1" b=""
    [ -n "$p" ] && [ -c "$p" ] || return 1
    b=$(basename "$p")
    if [ -e "/sys/class/tty/${b}/device" ]; then
        readlink -f "/sys/class/tty/${b}/device" 2>/dev/null && return 0
    fi
    if [ -e "/sys/class/wwan/${b}/device" ]; then
        readlink -f "/sys/class/wwan/${b}/device" 2>/dev/null && return 0
    fi
    return 1
}
port_sysfs=$(resolve_port_sysfs "$port" || true)

# Private structured PDU TSV inbox reader for BOTH PCIe & USB (ID:ST \t UTC_EPOCH \t SENDER \t SINGLE_LINE_BODY)
# Validates SIM ICCID + sysfs identity on the SAME open AT FD under ONE lock; fails closed on any undecodable/unread store!
read_carrier_inbox_tsv() {
    local p="$1" out_tsv="$2" exp_iccid="$3"
    : > "$out_tsv" || return 1
    [ -n "$p" ] && [ -c "$p" ] && [ -x /usr/bin/read_pcie_sms.lua ] || return 1
    set -- -p "$p" --read-tsv
    [ -n "$exp_iccid" ] && set -- "$@" --expect-iccid "$exp_iccid"
    [ -n "$port_sysfs" ] && set -- "$@" --expect-sysfs "$port_sysfs"
    if command -v modem_lock_run >/dev/null 2>&1; then
        modem_lock_run /usr/bin/read_pcie_sms.lua "$@" > "$out_tsv" 2>/dev/null
    else
        /usr/bin/read_pcie_sms.lua "$@" > "$out_tsv" 2>/dev/null
    fi
    return $?
}

# Build comma-separated SHA-256 prefix set of all existing messages from exact normalized dest
collect_dest_baseline_fps() {
    local tsv_file="$1" dest="$2" fps="" line id ts snd body fp
    while IFS="$(printf '\t')" read -r id ts snd body; do
        [ -n "$id" ] || continue
        if awk -v s="$snd" -v d="$dest" 'BEGIN{
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); sub(/^\+/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", d); sub(/^\+/, "", d)
            exit (("x"s) == ("x"d) ? 0 : 1)
        }'; then
            fp=$(printf '%s|%s|%s|%s' "$id" "$ts" "$snd" "$body" | sha256sum 2>/dev/null | cut -c1-12)
            [ -n "$fp" ] && fps="${fps:+${fps},}${fp}"
        fi
    done < "$tsv_file"
    printf '%s' "$fps"
}

# Select the newest genuinely FRESH reply from exact sender (not in baseline set, valid UTC epoch >= min_utc_ep)
find_fresh_carrier_reply() {
    local tsv_file="$1" dest="$2" base_fps="$3" min_utc_ep="$4"
    local best_ts=0 best_id=0 best_fp="" best_body="" line id ts snd body fp id_num
    while IFS="$(printf '\t')" read -r id ts snd body; do
        [ -n "$id" ] && [ -n "$body" ] || continue
        if ! awk -v s="$snd" -v d="$dest" 'BEGIN{
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); sub(/^\+/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", d); sub(/^\+/, "", d)
            exit (("x"s) == ("x"d) ? 0 : 1)
        }'; then
            continue
        fi
        fp=$(printf '%s|%s|%s|%s' "$id" "$ts" "$snd" "$body" | sha256sum 2>/dev/null | cut -c1-12)
        case ",${base_fps}," in
            *",${fp},"*) continue ;;
        esac
        # Require a valid UTC Unix epoch >= min_utc_ep (never accept unparsed or pre-submission timestamps!)
        case "$ts" in
            ''|*[!0-9]*) continue ;;
        esac
        [ "$ts" -ge 1700000000 ] 2>/dev/null || continue
        if [ -n "$min_utc_ep" ] && [ "$min_utc_ep" -gt 0 ] 2>/dev/null; then
            # Allow up to 60s carrier SMSC clock skew (base_fps already excludes all pre-existing messages!)
            [ "$ts" -ge $((min_utc_ep - 60)) ] 2>/dev/null || continue
        fi
        id_num=$(printf '%s' "${id%%:*}" | tr -cd '0-9')
        [ -z "$id_num" ] && id_num=0
        if [ -z "$best_fp" ] || [ "$ts" -gt "$best_ts" ] || { [ "$ts" -eq "$best_ts" ] && [ "$id_num" -ge "$best_id" ]; }; then
            best_ts="$ts"
            best_id="$id_num"
            best_fp="$fp"
            best_body="$body"
        fi
    done < "$tsv_file"
    [ -n "$best_fp" ] && printf '%s\t%s\t%s\n' "$best_fp" "$best_ts" "$best_body"
}

# Require configured package token match (case-insensitive alphanumeric boundary) so unrelated carrier promos never match!
body_mentions_pkg() {
    local body="$1" pkg="$2"
    local clean_pkg
    clean_pkg=$(printf '%s' "$pkg" | tr -cd 'A-Za-z0-9_-')
    [ -n "$clean_pkg" ] || return 1
    printf '%s' "$body" | grep -qiE "(^|[^A-Za-z0-9])${clean_pkg}([^A-Za-z0-9]|$)"
}

# Unified AT-locked submission for BOTH PCIe & USB on ONE open FD (checks ICCID + sysfs + deadline right before Ctrl-Z!)
LAST_SUBMIT_EPOCH=0
locked_verify_and_send() {
    local dest="$1" text="$2" exp_iccid="$3" deadline_ep="${4:-0}" out="" rc=1 sub_ts=""
    LAST_SUBMIT_EPOCH=0
    [ -n "$port" ] && [ -c "$port" ] && [ -x /usr/bin/read_pcie_sms.lua ] || return 1
    set -- -p "$port" --expect-iccid "$exp_iccid" --deadline "$deadline_ep" --send "$dest" "$text"
    [ -n "$port_sysfs" ] && set -- "$@" --expect-sysfs "$port_sysfs"
    if command -v modem_lock_run >/dev/null 2>&1; then
        out=$(modem_lock_run /usr/bin/read_pcie_sms.lua "$@" 2>&1)
        rc=$?
    else
        out=$(/usr/bin/read_pcie_sms.lua "$@" 2>&1)
        rc=$?
    fi
    if [ "$rc" -eq 0 ]; then
        sub_ts=$(printf '%s' "$out" | sed -n 's/.*ts=\([0-9][0-9]*\).*/\1/p' | head -n 1)
        if [ -z "$sub_ts" ] || [ "$sub_ts" -lt 1700000000 ] 2>/dev/null; then
            # Never silently substitute post-return wall time if sender omitted its submission epoch!
            LAST_SUBMIT_EPOCH=0
            return 124
        fi
        LAST_SUBMIT_EPOCH="$sub_ts"
    fi
    return "$rc"
}

# ==============================================================================
# 4. DIRECT MULTI-SIM RENEWAL FLOW (NO INBOX CHECK: PKG -> SLEEP 5 -> Y -> IFUP)
# ==============================================================================
touch /tmp/sms_sending.lock
trap 'rm -f /tmp/sms_sending.lock' EXIT
trap 'exit 1' INT TERM

rm -f /tmp/sms_insufficient_funds /tmp/sms_renew_success 2>/dev/null
before_fps=""
confirm_fps=""

# Wait up to scheduled second if we woke up early during the 60s preparation margin
if [ "$is_manual" -ne 1 ]; then
    now_epoch=$(date +%s 2>/dev/null || echo 0)
    if [ "$now_epoch" -lt "$locked_slot_epoch" ]; then
        wait_sec=$(( locked_slot_epoch - now_epoch ))
        if [ "$wait_sec" -le 65 ]; then
            log "⏳ Đã chuẩn bị sẵn sàng — chờ ${wait_sec}s tới đúng giây ngẫu nhiên (${target_hhmmss})..."
            sleep "$wait_sec"
        else
            exit 0
        fi
    fi
fi

# SUBMISSION-BOUNDARY VALIDATION (no inbox I/O, supports Multi-SIM that cannot receive SMS)
load_state
now_epoch=$(date +%s 2>/dev/null || echo 0)
today=$(ict_date_for_epoch "$now_epoch")
if [ "$now_epoch" -lt 1700000000 ] 2>/dev/null; then
    log "⏭️ Dừng ngay sát biên gửi: đồng hồ NTP không hợp lệ ($now_epoch)."
    exit 0
fi
if [ "$is_manual" -ne 1 ]; then
    if [ "$ST_NEXT_EPOCH" != "$locked_slot_epoch" ]; then
        log "⏭️ Dừng ngay sát biên gửi: lịch đã thay đổi (${locked_slot_epoch} -> ${ST_NEXT_EPOCH})."
        exit 0
    fi
    slot_mid=$(( locked_slot_epoch - locked_slot_sec ))
    slot_win_end=$(( slot_mid + MAX_SEC ))
    slot_deadline=$(( locked_slot_epoch + 300 ))
    [ "$slot_win_end" -lt "$slot_deadline" ] && slot_deadline="$slot_win_end"
    if [ "$now_epoch" -lt "$locked_slot_epoch" ] || [ "$now_epoch" -gt "$slot_deadline" ]; then
        log "⏭️ Dừng ngay sát biên gửi: đồng hồ ($now_epoch) vượt cửa sổ [${locked_slot_epoch}..${slot_deadline}] (cutoff 05:40:00)."
        [ "$now_epoch" -gt "$slot_deadline" ] && commit_tomorrow_roll "$now_epoch"
        exit 0
    fi
    if is_tx_consumed_today; then
        touch "/tmp/sms_scheduled_sent_${today}_${cur_iccid}"
        exit 0
    fi
fi
verify_iccid=$(read_live_iccid "$port")
if [ -z "$verify_iccid" ] || [ "$verify_iccid" != "$cur_iccid" ]; then
    log "🔒 DỪNG GỬI SMS: ICCID tại biên gửi ($(mask_iccid "$verify_iccid")) không khớp SIM đã xác thực (${masked_cur_iccid})!"
    exit 1
fi

# Durability barrier BEFORE handing SMS to modem (persisted to BOTH per-ICCID ledger and state!)
send_deadline=0
if [ "$is_manual" -ne 1 ]; then
    send_deadline="$slot_deadline"
fi
TX_ICCID="$cur_iccid"
TX_EPOCH="$now_epoch"
TX_PKG="$renew_pkg"
TX_DEST="$renew_dest"
TX_BASE_FPS=""
TX_PHASE="submitting"
ST_LAST_TX_ICCID="$cur_iccid"
ST_LAST_TX_DATE="$today"
ST_LAST_TX_EPOCH="$now_epoch"
ST_LAST_TX_PKG="$renew_pkg"
ST_LAST_TX_DEST="$renew_dest"
ST_LAST_TX_PHASE="submitting"
ST_LAST_TX_MSG="Đang gửi ${renew_pkg} tới ${renew_dest} qua ${port}"
ST_LAST_TX_BEFORE_FP=""
ledger_upsert "$today" "$cur_iccid" "submitting" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG" && save_state || {
    log "❌ Không thể ghi bền vững trạng thái trước khi gửi — dừng an toàn!"
    exit 1
}

log "⚡ [Pha 1/3] Gửi trực tiếp SMS [${renew_pkg}] tới [${renew_dest}] qua cổng [${port}] (SIM mặc định ${masked_cur_iccid}, không cần đọc hộp thư)..."
locked_verify_and_send "$renew_dest" "$renew_pkg" "$cur_iccid" "$send_deadline"
send_rc=$?
if [ "$send_rc" -eq 77 ] || [ "$send_rc" -eq 79 ]; then
    ST_LAST_TX_PHASE="failed"
    ST_LAST_TX_MSG="SIM/thiết bị thay đổi ngay trong khóa AT trước khi gửi — đã hủy an toàn (0 SMS)"
    ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
    save_state
    log "🔒 [ABORT-${send_rc}] SIM/thiết bị thay đổi ngay trước khi gửi — chưa gửi SMS!"
    exit 1
elif [ "$send_rc" -eq 78 ]; then
    ST_LAST_TX_PHASE="failed"
    ST_LAST_TX_MSG="Quá hạn khung giờ vàng 05:40 ngay tại biên gửi — đã hủy an toàn (0 SMS)"
    ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
    save_state
    [ "$is_manual" -ne 1 ] && commit_tomorrow_roll "$(date +%s)"
    log "⏭️ [ABORT-78] Đồng hồ vượt hạn 05:40:00 ngay tại biên gửi — chưa gửi SMS!"
    exit 0
elif [ "$send_rc" -eq 2 ]; then
    ST_LAST_TX_PHASE="failed"
    ST_LAST_TX_MSG="Modem từ chối gửi ${renew_pkg} tới ${renew_dest} (safe-to-retry)"
    ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
    save_state
    log "❌ [Pha 1/3] Gửi [${renew_pkg}] bị modem từ chối rõ ràng qua [${port}] (0 SMS)!"
    exit 1
elif [ "$send_rc" -ne 0 ]; then
    ST_LAST_TX_PHASE="uncertain"
    ST_LAST_TX_MSG="Timeout/lỗi không xác định (rc=${send_rc}) sau khi gửi ${renew_pkg} tới ${renew_dest} — dừng chống gửi đúp"
    ledger_upsert "$today" "$cur_iccid" "uncertain" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
    save_state
    log "⚠️ [UNCERTAIN rc=${send_rc}] Không nhận xác nhận rõ ràng sau khi gửi [${renew_pkg}] -> Đánh dấu uncertain, KHÔNG tự gửi đúp."
    exit 1
fi

[ "${LAST_SUBMIT_EPOCH:-0}" -ge 1700000000 ] 2>/dev/null && TX_EPOCH="$LAST_SUBMIT_EPOCH"
ST_LAST_TX_EPOCH="$TX_EPOCH"
TX_PHASE="confirm_submitting"
ST_LAST_TX_PHASE="confirm_submitting"
ST_LAST_TX_MSG="Đã gửi ${renew_pkg} tới ${renew_dest}, chờ 4s gửi trực tiếp xác nhận Y"
ledger_upsert "$today" "$cur_iccid" "confirm_submitting" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
save_state
# Roll tomorrow's random slot immediately after durable package submission
if [ "$is_manual" -eq 0 ] || [ "$roll_after_manual" -eq 1 ]; then
    commit_tomorrow_roll "$(date +%s)"
fi
log "✔️ [Pha 1/3] Đã gửi [${renew_pkg}] tới [${renew_dest}]. Chờ 4s rồi gửi trực tiếp [Y]..."
sleep 4

# Pha 2/3: Send confirmation Y directly without reading inbox (works identically for Multi-SIM & normal SIM!)
y_deadline=0
if [ "$is_manual" -ne 1 ]; then
    tx_mid=$(ict_midnight_epoch "$TX_EPOCH")
    y_deadline=$(( tx_mid + MAX_SEC ))
    if [ -n "${slot_deadline:-}" ] && [ "$slot_deadline" -lt "$y_deadline" ] 2>/dev/null; then
        y_deadline="$slot_deadline"
    fi
fi
log "⚡ [Pha 2/3] Gửi trực tiếp xác nhận [Y] tới [${renew_dest}] qua cổng [${port}]..."
locked_verify_and_send "$renew_dest" "Y" "$TX_ICCID" "$y_deadline"
y_rc=$?
if [ "$y_rc" -eq 0 ]; then
    [ "${LAST_SUBMIT_EPOCH:-0}" -ge 1700000000 ] 2>/dev/null && TX_EPOCH="$LAST_SUBMIT_EPOCH"
    TX_PHASE="submitted"
    ST_LAST_TX_EPOCH="$TX_EPOCH"
    ST_LAST_TX_PHASE="submitted"
    ST_LAST_TX_MSG="Đã gửi trọn bộ [${renew_pkg}] → 4s → [Y] tới [${renew_dest}] qua ${port} (không cần đọc hộp thư)"
    echo "1" > /tmp/sms_renew_success
    log "✔️ [Pha 2/3] Đã gửi trực tiếp xác nhận [Y] tới [${renew_dest}] thành công (ts=${TX_EPOCH}). Chờ 10s rồi bật tắt chế độ máy bay lấy IP mới..."
elif [ "$y_rc" -eq 78 ]; then
    ST_LAST_TX_PHASE="uncertain"
    ST_LAST_TX_MSG="Đã gửi ${renew_pkg}, quá hạn 05:40:00 ngay trước khi gửi Y — dừng an toàn"
    ledger_upsert "$today" "$TX_ICCID" "uncertain" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
    save_state
    log "⏭️ [ABORT-78] Quá hạn 05:40:00 trước khi gửi [Y]."
    exit 0
else
    ST_LAST_TX_PHASE="uncertain"
    ST_LAST_TX_MSG="Đã gửi ${renew_pkg}, nhưng gửi xác nhận Y lỗi (rc=${y_rc}) — dừng chống gửi đúp"
    ledger_upsert "$today" "$TX_ICCID" "uncertain" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
    save_state
    log "⚠️ [Pha 2/3] Gửi xác nhận [Y] gặp lỗi (rc=${y_rc}) — giữ trạng thái uncertain, không gửi đúp."
    exit 1
fi

rm -f /tmp/sms_sending.lock

# Persist unified per-ICCID ledger + circuit breaker + state
ledger_upsert "$today" "$TX_ICCID" "$TX_PHASE" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "${confirm_fps:-$before_fps}" "$ST_LAST_TX_MSG"
printf '%s|%s|%s|%s\n' "$today" "$now_epoch" "$renew_pkg" "$TX_ICCID" | write_atomic_600 "$LAST_SENT_FILE"
touch "/tmp/sms_scheduled_sent_${today}_${TX_ICCID}"
save_state

sleep 10

# Pha 3/3: Bật tắt chế độ máy bay an toàn (down -> AT+CFUN=4/1 -> up) để card WWAN nhận lại IP WAN mới
target_iface=$(read_meta_val /tmp/duydoan5g_modem_meta_duydoan_5g META_IFACE)
[ -z "$target_iface" ] && target_iface=$(read_meta_val /tmp/duydoan5g_modem_meta META_IFACE)
[ -z "$target_iface" ] && target_iface="duydoan_5g"
meta_ifname=$(read_meta_val "/tmp/duydoan5g_modem_meta_${target_iface}" META_IFNAME)
[ -z "$meta_ifname" ] && meta_ifname=$(read_meta_val /tmp/duydoan5g_modem_meta META_IFNAME)

log "✈️ [Pha 3/3] Bật tắt chế độ máy bay (AT+CFUN=4 → 1) & khởi động lại card WWAN (${target_iface}) để nhận IP WAN mới..."
ubus call "network.interface.${target_iface}" down </dev/null >/dev/null 2>&1 8>&- || ifdown "$target_iface" </dev/null >/dev/null 2>&1 8>&- || true
_dw=0
while [ "$_dw" -lt 6 ]; do
    [ "$(ubus call "network.interface.${target_iface}" status 2>/dev/null | jsonfilter -e '@.up' 2>/dev/null)" != "true" ] && break
    sleep 1
    _dw=$((_dw + 1))
done
if [ -n "$port" ] && [ -c "$port" ]; then
    (
        exec 8>&-
        if command -v flock >/dev/null 2>&1; then
            _lf=0
            while ! flock -x -n 9 2>/dev/null; do
                _lf=$((_lf + 1))
                [ "$_lf" -ge 10 ] && exit 1
                sleep 1
            done
        fi
        export _MODEM_AT_LOCKED=1
        if [ -x /usr/bin/read_pcie_sms.lua ]; then
            timeout 4 /usr/bin/read_pcie_sms.lua -p "$port" --at "AT+CFUN=4" >/dev/null 2>&1 || true
            sleep 2
            timeout 4 /usr/bin/read_pcie_sms.lua -p "$port" --at "AT+CFUN=1" >/dev/null 2>&1 || true
        elif command -v sms_tool >/dev/null 2>&1; then
            timeout 4 sms_tool -d "$port" at "AT+CFUN=4" >/dev/null 2>&1 || true
            sleep 2
            timeout 4 sms_tool -d "$port" at "AT+CFUN=1" >/dev/null 2>&1 || true
        fi
    ) 9>/var/lock/modem_at.lock
    sleep 3
fi
ubus call "network.interface.${target_iface}" up </dev/null >/dev/null 2>&1 8>&- || ifup "$target_iface" </dev/null >/dev/null 2>&1 8>&- || true

new_ip=""
_iw=0
while [ "$_iw" -lt 15 ]; do
    sleep 1
    _iw=$((_iw + 1))
    l3_dev=""
    if command -v ifstatus >/dev/null 2>&1; then
        l3_dev=$(ifstatus "$target_iface" 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    fi
    for _if in "$l3_dev" "$meta_ifname"; do
        [ -n "$_if" ] || continue
        new_ip=$(ip -4 addr show "$_if" 2>/dev/null | grep -oE 'inet [0-9.]+' | head -1 | cut -d' ' -f2)
        [ -n "$new_ip" ] && break
    done
    [ -n "$new_ip" ] && break
done
log "🎯 [Hoàn tất] Bật tắt máy bay & tái kết nối card WWAN thành công! IP WAN mới: ${new_ip:-Đang đàm phán DHCP...}"

cat <<EOF > /tmp/last_renew_success.json.tmp.$$
{"status":"${ST_LAST_TX_PHASE}","package":"${renew_pkg}","dest":"${renew_dest}","time":"$(TZ='<+07>-7' date '+%H:%M:%S %d/%m/%Y')","target_time":"${target_hhmmss}","next_time":"${ST_NEXT_HHMMSS}","next_date":"${ST_NEXT_DATE}","new_ip":"${new_ip:-Mới}"}
EOF
mv -f /tmp/last_renew_success.json.tmp.$$ /tmp/last_renew_success.json 2>/dev/null || rm -f /tmp/last_renew_success.json.tmp.$$
sync
log "🎯 Chu kỳ gia hạn ngày ${today} hoàn tất (${ST_LAST_TX_PHASE}) — Lịch tiếp theo: ${ST_NEXT_HHMMSS} (${ST_NEXT_DATE})."
exit 0
# [/VERIFIED-GOLDEN]
