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
    local d="$1" now_e="$2"
    [ -f "$LEDGER_FILE" ] || return 1
    awk -F'|' -v dt="$d" -v ne="$now_e" '
        ("x"$1)==("x"dt) && ($3=="awaiting_confirmation" || $3=="submitted") {
            ep = $4 + 0
            if (ep > 0 && ne >= ep + 60 && ne <= ep + 900) { found=1; exit }
        }
        END { exit (found ? 0 : 1) }
    ' "$LEDGER_FILE" 2>/dev/null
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
    # Publish companion TIME_FILE BEFORE committing STATE_FILE and never ignore write failure!
    if [ -n "$ST_NEXT_HHMMSS" ]; then
        printf '%s\n' "$ST_NEXT_HHMMSS" | write_atomic_600 "$TIME_FILE" || return 1
    fi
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

    # Check per-ICCID ledger for ANY pending verification today (after +60s, up to +900s)
    # Exact SIM ICCID matching happens after probing the live modem!
    if ledger_has_pending_today "$today_now" "$now_e"; then
        is_verify=1
    elif [ "$ST_LAST_TX_DATE" = "$today_now" ] && { [ "$ST_LAST_TX_PHASE" = "awaiting_confirmation" ] || [ "$ST_LAST_TX_PHASE" = "submitted" ]; }; then
        if [ -n "$ST_LAST_TX_EPOCH" ] && [ "$now_e" -ge "$(( ST_LAST_TX_EPOCH + 60 ))" ] && [ "$now_e" -le "$(( ST_LAST_TX_EPOCH + 900 ))" ]; then
            is_verify=1
        fi
    fi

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
    cur_led=$(ledger_get "$today" "$cur_iccid" || true)
    if [ -n "$cur_led" ]; then
        l_ph=$(printf '%s' "$cur_led" | cut -d'|' -f3)
        l_ep=$(printf '%s' "$cur_led" | cut -d'|' -f4)
        l_pk=$(printf '%s' "$cur_led" | cut -d'|' -f5)
        l_ds=$(printf '%s' "$cur_led" | cut -d'|' -f6)
        l_bf=$(printf '%s' "$cur_led" | cut -d'|' -f7)
        if { [ "$l_ph" = "awaiting_confirmation" ] || [ "$l_ph" = "submitted" ]; } && [ -n "$l_ep" ] && [ "$now_epoch" -ge "$(( l_ep + 60 ))" ] && [ "$now_epoch" -le "$(( l_ep + 900 ))" ]; then
            TX_PHASE="$l_ph"
            TX_EPOCH="$l_ep"
            TX_PKG="${l_pk:-$renew_pkg}"
            TX_DEST="${l_ds:-$renew_dest}"
            TX_BASE_FPS="$l_bf"
        else
            is_verify=0
        fi
    elif [ "$ST_LAST_TX_DATE" = "$today" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ] && { [ "$ST_LAST_TX_PHASE" = "awaiting_confirmation" ] || [ "$ST_LAST_TX_PHASE" = "submitted" ]; }; then
        TX_PHASE="$ST_LAST_TX_PHASE"
        TX_EPOCH="${ST_LAST_TX_EPOCH:-$now_epoch}"
        TX_PKG="${ST_LAST_TX_PKG:-$renew_pkg}"
        TX_DEST="${ST_LAST_TX_DEST:-$renew_dest}"
        TX_BASE_FPS="${ST_LAST_TX_BEFORE_FP:-}"
    else
        # Saved pending transaction belonged to a DIFFERENT SIM -> never apply it to cur_iccid!
        is_verify=0
    fi
    # If not verifying cur_iccid and not due to send on scheduled tick, exit cleanly!
    if [ "$is_verify" -eq 0 ] && [ "$is_manual" -eq 0 ]; then
        if [ -z "$ST_NEXT_EPOCH" ] || [ "$now_epoch" -lt "$(( ST_NEXT_EPOCH - 60 ))" ]; then
            exit 0
        fi
    fi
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

# Private structured TSV inbox reader (ID:ST \t YYYYMMDDHHMMSS \t SENDER \t SINGLE_LINE_BODY)
# Fails closed (returns non-zero) on modem/read error so baseline failure is NEVER mistaken for empty inbox!
read_carrier_inbox_tsv() {
    local p="$1" out_tsv="$2"
    : > "$out_tsv" || return 1
    case "$p" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            [ -x /usr/bin/read_pcie_sms.lua ] || return 1
            if command -v modem_lock_run >/dev/null 2>&1; then
                modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --read-tsv > "$out_tsv" 2>/dev/null
            else
                /usr/bin/read_pcie_sms.lua -p "$p" --read-tsv > "$out_tsv" 2>/dev/null
            fi
            return $?
            ;;
        *)
            command -v sms_tool >/dev/null 2>&1 || return 1
            # Discover supported stores via AT+CPMS=? (fallback ME SM) and require 100% of supported stores to succeed!
            local cpms_q="" stores_list="" st_name="" raw_st=""
            if command -v modem_lock_run >/dev/null 2>&1; then
                cpms_q=$(modem_lock_run timeout 5 sms_tool -d "$p" at 'AT+CPMS=?' 2>/dev/null || true)
            else
                cpms_q=$(timeout 5 sms_tool -d "$p" at 'AT+CPMS=?' 2>/dev/null || true)
            fi
            if printf '%s' "$cpms_q" | grep -q '+CPMS:'; then
                local first_g
                first_g=$(printf '%s' "$cpms_q" | sed -n 's/.*+CPMS:[[:space:]]*(\([^)]*\)).*/\1/p' | head -n 1)
                printf '%s' "$first_g" | grep -q '"ME"' && stores_list="${stores_list} ME"
                printf '%s' "$first_g" | grep -q '"SM"' && stores_list="${stores_list} SM"
            fi
            [ -z "$stores_list" ] && stores_list="ME SM"
            for st_name in $stores_list; do
                if command -v modem_lock_run >/dev/null 2>&1; then
                    raw_st=$(modem_lock_run timeout 12 sms_tool -s "$st_name" -d "$p" recv 2>/dev/null)
                else
                    raw_st=$(timeout 12 sms_tool -s "$st_name" -d "$p" recv 2>/dev/null)
                fi
                # Fail closed if ANY supported storage read fails!
                [ $? -eq 0 ] || return 1
                # Strict 3-line lookahead header validation (MSG: N + From: + Date/Time:) so body text NEVER spoofs a boundary!
                printf '%s\n' "$raw_st" | tr -d '\r' | awk -v st="$st_name" '
                    function norm_usb_ts(s,   a, d, t, yy, mm, dd) {
                        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
                        if (match(s, /^[0-9]{2}\/[0-9]{2}\/[0-9]{2}[[:space:]]+[0-9]{2}:[0-9]{2}:[0-9]{2}/)) {
                            split(s, a, /[[:space:]]+/)
                            split(a[1], d, /\//)
                            split(a[2], t, /:/)
                            mm=d[1]; dd=d[2]; yy=d[3]
                            return "20" yy mm dd t[1] t[2] t[3]
                        }
                        if (match(s, /^[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]+[0-9]{2}:[0-9]{2}:[0-9]{2}/)) {
                            gsub(/[^0-9]/, "", s)
                            return substr(s, 1, 14)
                        }
                        return ""
                    }
                    { lines[++n] = $0 }
                    END {
                        in_msg=0; cur_id=""; cur_sender=""; cur_ts=""; cur_body=""
                        for (i = 1; i <= n; i++) {
                            if (i + 2 <= n && lines[i] ~ /^MSG:[[:space:]]*[0-9]+[[:space:]]*$/ && lines[i+1] ~ /^From:[[:space:]]*/ && lines[i+2] ~ /^Date\/Time:[[:space:]]*/) {
                                if (in_msg == 1 && cur_id != "") {
                                    gsub(/[\t\r\n]+/, " ", cur_sender); gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_sender)
                                    gsub(/[\t\r\n]+/, " ", cur_body); gsub(/[[:space:]]+/, " ", cur_body); gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_body)
                                    printf "%s:%s\t%s\t%s\t%s\n", cur_id, st, cur_ts, cur_sender, cur_body
                                }
                                in_msg = 1
                                cur_id = lines[i]; sub(/^MSG:[[:space:]]*/, "", cur_id); gsub(/[[:space:]]+$/, "", cur_id)
                                cur_sender = lines[i+1]; sub(/^From:[[:space:]]*/, "", cur_sender)
                                raw_dt = lines[i+2]; sub(/^Date\/Time:[[:space:]]*/, "", raw_dt)
                                cur_ts = norm_usb_ts(raw_dt)
                                cur_body = ""
                                i += 2
                                continue
                            }
                            if (in_msg == 1 && lines[i] != "") {
                                cur_body = (cur_body != "" ? cur_body " " : "") lines[i]
                            }
                        }
                        if (in_msg == 1 && cur_id != "") {
                            gsub(/[\t\r\n]+/, " ", cur_sender); gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_sender)
                            gsub(/[\t\r\n]+/, " ", cur_body); gsub(/[[:space:]]+/, " ", cur_body); gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_body)
                            printf "%s:%s\t%s\t%s\t%s\n", cur_id, st, cur_ts, cur_sender, cur_body
                        }
                    }
                ' >> "$out_tsv"
            done
            return 0
            ;;
    esac
}

# Build comma-separated SHA-256 prefix set of all existing messages from exact normalized dest
collect_dest_baseline_fps() {
    local tsv_file="$1" dest="$2" fps="" line id ts snd body fp
    while IFS="$(printf '\t')" read -r id ts snd body; do
        [ -n "$id" ] || continue
        if awk -v s="$snd" -v d="$dest" 'BEGIN{
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); sub(/^\+/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", d); sub(/^\+/, "", d)
            exit (s == d ? 0 : 1)
        }'; then
            fp=$(printf '%s|%s|%s|%s' "$id" "$ts" "$snd" "$body" | sha256sum 2>/dev/null | cut -c1-12)
            [ -n "$fp" ] && fps="${fps:+${fps},}${fp}"
        fi
    done < "$tsv_file"
    printf '%s' "$fps"
}

# Select the newest genuinely FRESH reply from exact sender (not in baseline set, ts >= min_ts14 if ts present)
find_fresh_carrier_reply() {
    local tsv_file="$1" dest="$2" base_fps="$3" min_ts14="$4"
    local best_ts="" best_id=0 best_fp="" best_body="" line id ts snd body fp id_num
    while IFS="$(printf '\t')" read -r id ts snd body; do
        [ -n "$id" ] && [ -n "$body" ] || continue
        if ! awk -v s="$snd" -v d="$dest" 'BEGIN{
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); sub(/^\+/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", d); sub(/^\+/, "", d)
            exit (s == d ? 0 : 1)
        }'; then
            continue
        fi
        fp=$(printf '%s|%s|%s|%s' "$id" "$ts" "$snd" "$body" | sha256sum 2>/dev/null | cut -c1-12)
        case ",${base_fps}," in
            *",${fp},"*) continue ;;
        esac
        # Require a valid 14-digit normalized timestamp >= min_ts14 (never accept unparsed or pre-submission timestamps!)
        case "$ts" in
            [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
            *) continue ;;
        esac
        if [ -n "$min_ts14" ]; then
            awk -v a="$ts" -v b="$min_ts14" 'BEGIN{ exit (("x"a) >= ("x"b) ? 0 : 1) }' || continue
        fi
        id_num=$(printf '%s' "${id%%:*}" | tr -cd '0-9')
        [ -z "$id_num" ] && id_num=0
        if [ -z "$best_fp" ] || awk -v t1="$ts" -v t2="$best_ts" -v i1="$id_num" -v i2="$best_id" 'BEGIN{
            if (t1 != t2) exit (t1 > t2 ? 0 : 1)
            exit (i1 >= i2 ? 0 : 1)
        }'; then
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

# Hold AT lock continuously across SIM ICCID verification, deadline check, and payload submission!
locked_verify_and_send() {
    local dest="$1" text="$2" exp_iccid="$3" deadline_ep="${4:-0}" out="" rc=1
    [ -n "$port" ] && [ -c "$port" ] || return 1
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            [ -x /usr/bin/read_pcie_sms.lua ] || return 1
            if command -v modem_lock_run >/dev/null 2>&1; then
                modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --expect-iccid "$exp_iccid" --deadline "$deadline_ep" --send "$dest" "$text" >/dev/null 2>&1
            else
                /usr/bin/read_pcie_sms.lua -p "$port" --expect-iccid "$exp_iccid" --deadline "$deadline_ep" --send "$dest" "$text" >/dev/null 2>&1
            fi
            rc=$?
            return "$rc"
            ;;
        *)
            command -v sms_tool >/dev/null 2>&1 || return 1
            local lock_cmd=""
            command -v modem_lock_run >/dev/null 2>&1 && lock_cmd="modem_lock_run"
            out=$($lock_cmd sh -c '
                p="$1"; dst="$2"; txt="$3"; exp_ic="$4"; dl="$5"
                [ -c "$p" ] || { echo "cannot open $p"; exit 1; }
                ic=""
                for cmd in "AT+QCCID" "AT+ICCID" "AT+CCID"; do
                    r=$(timeout 3 sms_tool -d "$p" at "$cmd" 2>/dev/null || true)
                    ic=$(printf "%s\n" "$r" | grep -oE "[0-9]{18,22}" | head -n 1)
                    [ "${#ic}" -ge 18 ] && break
                done
                [ "$ic" = "$exp_ic" ] || exit 77
                if [ "$dl" -gt 0 ] 2>/dev/null; then
                    now_s=$(date +%s 2>/dev/null || echo 0)
                    [ "$now_s" -ge 1700000000 ] && [ "$now_s" -le "$dl" ] || exit 78
                fi
                exec timeout 20 sms_tool -d "$p" send "$dst" "$txt"
            ' _ "$port" "$dest" "$text" "$exp_iccid" "$deadline_ep" 2>&1)
            rc=$?
            [ "$rc" -eq 77 ] && return 77
            [ "$rc" -eq 78 ] && return 78
            # Timeout (124) is ALWAYS uncertain — NEVER downgrade a timeout to retryable failed!
            [ "$rc" -eq 124 ] && return 124
            if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qiE 'sucessfully|successfully|\+CMGS:' && ! printf '%s' "$out" | grep -qiE 'not sent|\+CMS ERROR|\+CME ERROR|(^|[[:space:]])ERROR($|[[:space:]])'; then
                return 0
            fi
            # Mixed (+CMGS: observed) -> NEVER retryable -> uncertain (124)
            if printf '%s' "$out" | grep -q '+CMGS:'; then
                log "⚠️ USB SMS ($port) có +CMGS kèm lỗi (rc=$rc) -> đánh dấu uncertain!"
                return 124
            fi
            # Only proven pre-submit or explicit modem rejection without +CMGS is retryable failed (1)
            if printf '%s' "$out" | grep -qiE 'cannot open|no such file|permission denied|\+CMS ERROR|\+CME ERROR|(^|[[:space:]])ERROR($|[[:space:]])'; then
                log "❌ USB SMS ($port) từ chối rõ ràng (rc=$rc): $out"
                return 1
            fi
            log "⚠️ USB SMS ($port) không rõ kết quả sau khi gửi (rc=$rc): ${out:-timeout/eof} -> đánh dấu uncertain!"
            return 124
            ;;
    esac
}

# ==============================================================================
# 4. SAFE CARRIER-CORRELATED RENEWAL FLOW (PRIVATE TSV, FAIL-CLOSED BASELINE, BOUNDARY-VALIDATED)
# ==============================================================================
TMP_INBOX_DIR=$(mktemp -d /tmp/sms_renew_priv.XXXXXX) || exit 1
chmod 700 "$TMP_INBOX_DIR" 2>/dev/null || true
touch /tmp/sms_sending.lock
trap 'rm -rf "$TMP_INBOX_DIR" /tmp/sms_sending.lock' EXIT
trap 'exit 1' INT TERM

rm -f /tmp/sms_insufficient_funds /tmp/sms_renew_success 2>/dev/null

if [ "$is_verify" -ne 1 ]; then
    # Prepare baseline inbox BEFORE the final wait/submission boundary (FAIL CLOSED on read error!)
    base_tsv="${TMP_INBOX_DIR}/baseline.tsv"
    if ! read_carrier_inbox_tsv "$port" "$base_tsv"; then
        log "❌ Không đọc được hộp thư baseline từ cổng [${port}] — dừng an toàn (fail-closed, không gửi SMS)!"
        exit 1
    fi
    before_fps=$(collect_dest_baseline_fps "$base_tsv" "$renew_dest")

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

    # SUBMISSION-BOUNDARY VALIDATION (ZERO blocking inbox I/O between this check and run_send_sms!)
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
        log "🔒 DỪNG GỬI SMS: ICCID tại biên gửi (${verify_iccid:-trống}) không khớp SIM đã xác thực (${masked_cur_iccid})!"
        exit 1
    fi

    # Durability barrier BEFORE handing paid SMS to modem (persisted to BOTH per-ICCID ledger and state!)
    send_deadline=0
    if [ "$is_manual" -ne 1 ]; then
        send_deadline="$slot_deadline"
    fi
    TX_ICCID="$cur_iccid"
    TX_EPOCH="$now_epoch"
    TX_PKG="$renew_pkg"
    TX_DEST="$renew_dest"
    TX_BASE_FPS="$before_fps"
    TX_PHASE="submitting"
    ST_LAST_TX_ICCID="$cur_iccid"
    ST_LAST_TX_DATE="$today"
    ST_LAST_TX_EPOCH="$now_epoch"
    ST_LAST_TX_PKG="$renew_pkg"
    ST_LAST_TX_DEST="$renew_dest"
    ST_LAST_TX_PHASE="submitting"
    ST_LAST_TX_MSG="Đang gửi ${renew_pkg} tới ${renew_dest} qua ${port}"
    ST_LAST_TX_BEFORE_FP="$before_fps"
    ledger_upsert "$today" "$cur_iccid" "submitting" "$now_epoch" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG" && save_state || {
        log "❌ Không thể ghi bền vững trạng thái trước khi gửi — dừng an toàn!"
        exit 1
    }

    log "⚡ [Pha 1/4] Bắt đầu gửi SMS gia hạn [${renew_pkg}] tới [${renew_dest}] qua cổng [${port}] (AT-locked boundary verify)..."
    locked_verify_and_send "$renew_dest" "$renew_pkg" "$cur_iccid" "$send_deadline"
    send_rc=$?
    if [ "$send_rc" -eq 77 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="SIM thay đổi ngay trong khóa AT trước khi gửi — đã hủy an toàn (0 SMS)"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
        save_state
        log "🔒 [ABORT-77] ICCID thay đổi ngay trước khi gửi — chưa gửi SMS!"
        exit 1
    elif [ "$send_rc" -eq 78 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="Quá hạn khung giờ vàng 05:40 ngay tại biên gửi — đã hủy an toàn (0 SMS)"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
        save_state
        [ "$is_manual" -ne 1 ] && commit_tomorrow_roll "$(date +%s)"
        log "⏭️ [ABORT-78] Đồng hồ vượt hạn 05:40:00 ngay tại biên gửi — chưa gửi SMS!"
        exit 0
    elif [ "$send_rc" -eq 124 ]; then
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="Timeout/không rõ phản hồi sau khi gửi ${renew_pkg} tới ${renew_dest} — dừng chống trừ tiền đúp"
        ledger_upsert "$today" "$cur_iccid" "uncertain" "$now_epoch" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
        save_state
        log "⚠️ [UNCERTAIN] Không nhận xác nhận rõ ràng sau khi gửi [${renew_pkg}] -> Đánh dấu uncertain, KHÔNG tự gửi đúp."
        exit 1
    elif [ "$send_rc" -ne 0 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="Modem từ chối gửi ${renew_pkg} tới ${renew_dest}"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
        save_state
        log "❌ [Pha 1/4] Gửi [${renew_pkg}] thất bại qua [${port}]!"
        exit 1
    fi

    TX_PHASE="awaiting_confirmation"
    ST_LAST_TX_PHASE="awaiting_confirmation"
    ST_LAST_TX_MSG="Đã gửi ${renew_pkg} tới ${renew_dest}, đang chờ tổng đài phản hồi"
    ledger_upsert "$today" "$cur_iccid" "awaiting_confirmation" "$now_epoch" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
    save_state
    # Roll tomorrow's random slot immediately after durable package submission
    if [ "$is_manual" -eq 0 ] || [ "$roll_after_manual" -eq 1 ]; then
        commit_tomorrow_roll "$(date +%s)"
    fi
    log "✔️ [Pha 1/4] Đã gửi [${renew_pkg}] tới [${renew_dest}]. Đang đọc phản hồi tổng đài..."
else
    renew_pkg="$TX_PKG"
    renew_dest="$TX_DEST"
    before_fps="$TX_BASE_FPS"
    log "🔎 [Verify] Kiểm tra phản hồi tổng đài cho giao dịch [${renew_pkg} -> ${renew_dest}] của SIM ${masked_cur_iccid} (phase=${TX_PHASE})..."
fi

min_reply_ts14=$(ict_ts14_for_epoch "$TX_EPOCH")

# Poll carrier reply up to 18s (3 x 6s) from private TSV and correlate exact sender + fresh ID + timestamp + package
carrier_fp=""
carrier_body=""
need_confirm_y=0
already_renewed=0
low_balance=0
poll_i=0
while [ "$poll_i" -lt 3 ]; do
    poll_i=$((poll_i + 1))
    sleep 6
    poll_tsv="${TMP_INBOX_DIR}/poll_${poll_i}.tsv"
    if read_carrier_inbox_tsv "$port" "$poll_tsv"; then
        cand_line=$(find_fresh_carrier_reply "$poll_tsv" "$renew_dest" "$before_fps" "$min_reply_ts14" || true)
        if [ -n "$cand_line" ]; then
            carrier_fp=$(printf '%s' "$cand_line" | cut -f1)
            carrier_body=$(printf '%s' "$cand_line" | cut -f3-)
            break
        fi
    fi
done

if [ -n "$carrier_body" ]; then
    printf '%s\n' "$carrier_body" > /tmp/sms_last_response.txt
    if printf '%s' "$carrier_body" | grep -qiE 'khong du|so du khong|tai khoan goc|nap them|insufficient'; then
        low_balance=1
    elif printf '%s' "$carrier_body" | grep -qiE 'thanh cong|da dang ky|da gia han|successfully' && body_mentions_pkg "$carrier_body" "$renew_pkg"; then
        already_renewed=1
    elif printf '%s' "$carrier_body" | grep -qiE '(soan|gui|nhan|tra loi|reply)[[:space:]]+Y([^A-Za-z0-9]|$)|xac nhan.*[[:space:]]Y([^A-Za-z0-9]|$)' && body_mentions_pkg "$carrier_body" "$renew_pkg"; then
        need_confirm_y=1
    fi
fi

if [ "$low_balance" -eq 1 ]; then
    echo "1" > /tmp/sms_insufficient_funds
    ST_LAST_TX_PHASE="failed"
    ST_LAST_TX_MSG="Tài khoản gốc không đủ để gia hạn ${renew_pkg}"
    ledger_upsert "$today" "$TX_ICCID" "failed" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
    save_state
    log "💸 [Cảnh Báo] Tổng đài báo tài khoản không đủ -> KHÔNG gửi Y!"
    exit 1
fi

if [ "$already_renewed" -eq 1 ]; then
    TX_PHASE="renewed"
    ST_LAST_TX_PHASE="renewed"
    ST_LAST_TX_MSG="Tổng đài ${renew_dest} đã xác nhận gia hạn ${renew_pkg} thành công"
    echo "1" > /tmp/sms_renew_success
    log "✔️ [Pha 2/4] Tổng đài đã xác nhận gia hạn [${renew_pkg}] thành công!"
elif [ "$need_confirm_y" -eq 1 ] && [ "$TX_PHASE" = "awaiting_confirmation" ]; then
    # Enforce scheduled cutoff (05:40:00 ICT) for scheduled Y confirmation too!
    y_deadline=0
    if [ "$is_manual" -ne 1 ]; then
        tx_mid=$(ict_midnight_epoch "$TX_EPOCH")
        y_deadline=$(( tx_mid + MAX_SEC ))
        if [ -n "${slot_deadline:-}" ] && [ "$slot_deadline" -lt "$y_deadline" ] 2>/dev/null; then
            y_deadline="$slot_deadline"
        fi
    fi
    # Establish a FRESH full inbox baseline immediately BEFORE sending Y (fail closed!)
    pre_y_tsv="${TMP_INBOX_DIR}/pre_y_baseline.tsv"
    if ! read_carrier_inbox_tsv "$port" "$pre_y_tsv"; then
        log "❌ Không đọc được hộp thư baseline trước khi gửi Y — giữ awaiting_confirmation (fail-closed)!"
        exit 1
    fi
    fresh_pre_y_fps=$(collect_dest_baseline_fps "$pre_y_tsv" "$renew_dest")
    confirm_fps="${before_fps:+${before_fps},}${carrier_fp}${fresh_pre_y_fps:+,${fresh_pre_y_fps}}"
    confirm_epoch=$(date +%s 2>/dev/null || echo "$now_epoch")
    # Durability barrier BEFORE sending confirmation Y (prevents replay on power cut!)
    TX_PHASE="confirm_submitting"
    ST_LAST_TX_ICCID="$TX_ICCID"
    ST_LAST_TX_DATE="$today"
    ST_LAST_TX_PHASE="confirm_submitting"
    ST_LAST_TX_MSG="Tổng đài yêu cầu soạn Y cho ${renew_pkg} — đang gửi xác nhận Y tới ${renew_dest}"
    ST_LAST_TX_BEFORE_FP="$confirm_fps"
    ledger_upsert "$today" "$TX_ICCID" "confirm_submitting" "$confirm_epoch" "$renew_pkg" "$renew_dest" "$confirm_fps" "$ST_LAST_TX_MSG" && save_state || exit 1
    log "✔️ [Pha 2/4] Tổng đài yêu cầu xác nhận Y cho [${renew_pkg}] -> Đang gửi [Y] tới [${renew_dest}] (AT-locked boundary verify)..."
    locked_verify_and_send "$renew_dest" "Y" "$TX_ICCID" "$y_deadline"
    y_rc=$?
    if [ "$y_rc" -eq 77 ]; then
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="SIM thay đổi trong khóa AT ngay trước khi gửi Y — đã dừng an toàn"
        ledger_upsert "$today" "$TX_ICCID" "uncertain" "$confirm_epoch" "$renew_pkg" "$renew_dest" "$confirm_fps" "$ST_LAST_TX_MSG"
        save_state
        exit 1
    elif [ "$y_rc" -eq 78 ]; then
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="Quá hạn 05:40:00 ngay trước khi gửi xác nhận Y — đã dừng an toàn"
        ledger_upsert "$today" "$TX_ICCID" "uncertain" "$confirm_epoch" "$renew_pkg" "$renew_dest" "$confirm_fps" "$ST_LAST_TX_MSG"
        save_state
        exit 0
    elif [ "$y_rc" -eq 0 ]; then
        # Require a genuinely FRESH post-Y package-specific confirmation with timestamp >= confirm_epoch!
        sleep 6
        post_tsv="${TMP_INBOX_DIR}/post_y.tsv"
        post_body=""
        post_min_ts14=$(ict_ts14_for_epoch "$confirm_epoch")
        if read_carrier_inbox_tsv "$port" "$post_tsv"; then
            post_line=$(find_fresh_carrier_reply "$post_tsv" "$renew_dest" "$confirm_fps" "$post_min_ts14" || true)
            [ -n "$post_line" ] && post_body=$(printf '%s' "$post_line" | cut -f3-)
        fi
        [ -n "$post_body" ] && printf '%s\n' "$post_body" > /tmp/sms_last_response.txt
        if [ -n "$post_body" ] && printf '%s' "$post_body" | grep -qiE 'thanh cong|da dang ky|da gia han|successfully' && body_mentions_pkg "$post_body" "$renew_pkg"; then
            TX_PHASE="renewed"
            ST_LAST_TX_PHASE="renewed"
            ST_LAST_TX_MSG="Tổng đài ${renew_dest} đã xác nhận gia hạn ${renew_pkg} thành công sau khi gửi Y"
            echo "1" > /tmp/sms_renew_success
        else
            TX_PHASE="submitted"
            ST_LAST_TX_PHASE="submitted"
            ST_LAST_TX_MSG="Đã gửi xác nhận Y tới ${renew_dest}, đang chờ tin nhắn xác nhận cuối cho ${renew_pkg}"
        fi
        ledger_upsert "$today" "$TX_ICCID" "$TX_PHASE" "$confirm_epoch" "$renew_pkg" "$renew_dest" "$confirm_fps" "$ST_LAST_TX_MSG"
        log "✔️ [Pha 2/4] Đã gửi xác nhận [Y] thành công (phase=${TX_PHASE})!"
    else
        ST_LAST_TX_PHASE="uncertain"
        ST_LAST_TX_MSG="Gửi xác nhận Y gặp lỗi/timeout (rc=${y_rc}) — dừng chống gửi đúp"
        ledger_upsert "$today" "$TX_ICCID" "uncertain" "$confirm_epoch" "$renew_pkg" "$renew_dest" "$confirm_fps" "$ST_LAST_TX_MSG"
        save_state
        exit 1
    fi
else
    # Keep awaiting_confirmation / submitted so --tick verifier keeps polling up to +15m without resending package!
    if [ "$TX_PHASE" = "awaiting_confirmation" ]; then
        ST_LAST_TX_MSG="Đã gửi ${renew_pkg} tới ${renew_dest}; chưa thấy yêu cầu soạn Y cho ${renew_pkg} — sẽ tự kiểm tra lại trong 15 phút"
        log "⏳ [Pha 2/4] Chưa thấy tin yêu cầu soạn Y đúng gói [${renew_pkg}] từ [${renew_dest}] — giữ trạng thái awaiting_confirmation."
        ledger_upsert "$today" "$TX_ICCID" "awaiting_confirmation" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
        save_state
        exit 0
    fi
    if [ "$TX_PHASE" = "submitted" ]; then
        ledger_upsert "$today" "$TX_ICCID" "submitted" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "$before_fps" "$ST_LAST_TX_MSG"
        save_state
        exit 0
    fi
fi

rm -rf "$TMP_INBOX_DIR" /tmp/sms_sending.lock

# Persist unified per-ICCID ledger + circuit breaker + state
ledger_upsert "$today" "$TX_ICCID" "$TX_PHASE" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "${confirm_fps:-$before_fps}" "$ST_LAST_TX_MSG"
printf '%s|%s|%s|%s\n' "$today" "$now_epoch" "$renew_pkg" "$TX_ICCID" | write_atomic_600 "$LAST_SENT_FILE"
touch "/tmp/sms_scheduled_sent_${today}_${TX_ICCID}"
save_state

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
