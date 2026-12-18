#!/bin/sh
# [VERIFIED-GOLDEN: part3-daily-vip-renew-engine | 2026-12-04 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Golden-Window Auto-Roll SMS Renewal Engine (00:20:00 - 05:40:00 ICT)
export TZ='<+07>-7'
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LANG=C.UTF-8
export LC_ALL=C.UTF-8

[ -r "${DOANDUY_UCI_TX_LIB:-/usr/lib/doanduy_uci_tx.sh}" ] && . "${DOANDUY_UCI_TX_LIB:-/usr/lib/doanduy_uci_tx.sh}"
[ -r "${DOANDUY_MODEM_COMMON_LIB:-/usr/lib/doanduy_modem_common.sh}" ] && . "${DOANDUY_MODEM_COMMON_LIB:-/usr/lib/doanduy_modem_common.sh}"

STATE_FILE="${SMS_STATE_FILE:-/etc/config/sms_schedule_state.dat}"
LEDGER_FILE="${SMS_LEDGER_FILE:-/etc/config/doanduy_sms_tx_ledger}"
HIST_FILE="${SMS_HIST_FILE:-/etc/config/sms_roll_history.dat}"
TIME_FILE="${SMS_TIME_FILE:-/etc/config/sms_custom_time.dat}"
PKG_FILE="${SMS_PKG_FILE:-/etc/config/sms_renew_package.dat}"
DEST_FILE="${SMS_DEST_FILE:-/etc/config/sms_renew_dest.dat}"
LAST_SENT_FILE="${SMS_LAST_SENT_FILE:-/etc/config/sim_last_sent.dat}"
LOCK_FILE="${SMS_LOCK_FILE:-/var/lock/daily_vip_renew.lock}"
PKG_ACK_FILE="${SMS_PKG_ACK_FILE:-/etc/config/.sms_pkg_ack.dat}"
Y_ACK_FILE="${SMS_Y_ACK_FILE:-/etc/config/.sms_y_ack.dat}"
INFLIGHT_PKG_LOCK="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_inflight_pkg.lock"
INFLIGHT_Y_LOCK="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_inflight_y.lock"

MIN_CONFIRM_DELAY=4
MIN_POST_Y_DELAY=10

# P1-15: Pure base-10 unsigned integer parser with overflow/max bound (strips leading zeros so "010" is decimal 10, NEVER octal 8!)
_parse_dec_uint() {
    local raw="$1" def="${2:-0}" max_v="${3:-}" v=""
    case "$raw" in
        ''|*[!0-9]*) printf '%s' "$def"; return 1 ;;
    esac
    v="${raw#"${raw%%[!0]*}"}"
    [ -n "$v" ] || v="0"
    if [ "${#v}" -gt 18 ]; then
        printf '%s' "$def"
        return 1
    fi
    if [ -n "$max_v" ]; then
        if [ "${#v}" -gt "${#max_v}" ] || [ "$v" -gt "$max_v" ]; then
            printf '%s' "$def"
            return 1
        fi
    fi
    printf '%s' "$v"
    return 0
}

MAX_RENEW_DELAY=3600

effective_confirm_delay() {
    local d
    d=$(_parse_dec_uint "${SMS_CONFIRM_DELAY:-$MIN_CONFIRM_DELAY}" "$MIN_CONFIRM_DELAY" "$MAX_RENEW_DELAY") || d="$MIN_CONFIRM_DELAY"
    [ "$d" -lt "$MIN_CONFIRM_DELAY" ] && d="$MIN_CONFIRM_DELAY"
    printf '%s' "$d"
}

effective_post_y_delay() {
    local d
    d=$(_parse_dec_uint "${SMS_POST_Y_DELAY:-$MIN_POST_Y_DELAY}" "$MIN_POST_Y_DELAY" "$MAX_RENEW_DELAY") || d="$MIN_POST_Y_DELAY"
    [ "$d" -lt "$MIN_POST_Y_DELAY" ] && d="$MIN_POST_Y_DELAY"
    printf '%s' "$d"
}

# P1-03: Checked path-specific file & directory fsync (fails closed when lua/python3/perl fsync fails!)
renew_fsync_path() {
    local _p="$1"
    [ -n "$_p" ] && [ -e "$_p" ] || return 1
    if command -v doanduy_fsync_path >/dev/null 2>&1; then
        if doanduy_fsync_path "$_p"; then
            return 0
        fi
        # Only fall back to global sync when NO path-fsync interpreter exists in a stripped test environment
        if [ "${DOANDUY_STRICT_FSYNC:-0}" != "1" ] && ! command -v lua >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1 && ! command -v perl >/dev/null 2>&1 && command -v sync >/dev/null 2>&1; then
            sync 2>/dev/null
            return $?
        fi
        return 1
    fi
    if command -v lua >/dev/null 2>&1; then
        if _DD_FSYNC_P="$_p" lua -e '
            local ok, nixio = pcall(require, "nixio")
            if not ok or not nixio then os.exit(42) end
            local p = os.getenv("_DD_FSYNC_P")
            if not p or p == "" then os.exit(1) end
            local f = nixio.open(p, "r")
            if not f then os.exit(1) end
            local s = f:sync()
            f:close()
            os.exit((s ~= nil and s ~= false) and 0 or 1)
        ' 2>/dev/null; then
            return 0
        else
            local _lrc=$?
            [ "$_lrc" -ne 42 ] && return 1
        fi
    fi
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '
import os, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
try:
    os.fsync(fd)
finally:
    os.close(fd)
' "$_p" 2>/dev/null
        return $?
    fi
    if command -v perl >/dev/null 2>&1; then
        perl -MPOSIX -e '
            my $fd = POSIX::open($ARGV[0], &POSIX::O_RDONLY);
            exit(1) unless defined $fd;
            my $r = POSIX::fsync($fd);
            POSIX::close($fd);
            exit(defined($r) ? 0 : 1);
        ' "$_p" 2>/dev/null
        return $?
    fi
    if [ "${DOANDUY_STRICT_FSYNC:-0}" != "1" ] && command -v sync >/dev/null 2>&1; then
        sync 2>/dev/null
        return $?
    fi
    return 1
}

renew_fsync_file_and_dir() {
    local _f="$1" _d=""
    [ -n "$_f" ] && [ -e "$_f" ] || return 1
    _d=$(dirname "$_f")
    renew_fsync_path "$_f" || return 1
    renew_fsync_path "$_d" || return 1
    return 0
}

MIN_SEC=1200       # 00:20:00 ICT
MAX_SEC=20400      # 05:40:00 ICT (strict hard cutoff — NEVER start a new renewal past MAX_START_SEC!)
MAX_START_SEC=20310 # 05:38:30 ICT (reserves 90s = 1 full 60s cron tick + 30s AT prep & Y recovery margin before 05:40:00!)
MAX_ROLL_SEC=20280 # 05:38:00 ICT (rolled slots always leave >=120s headroom before 05:40:00)
SPAN=19081         # 20280 - 1200 + 1 (inclusive)
# Largest multiple of 19081 <= 16777216 (879 * 19081 = 16772199; 24-bit unsigned fits signed 32-bit ash on MIPS32/ARM)
REJ_LIMIT=16772199
MIN_GAP_PREV=900   # +-15 minutes from previous committed slot
MIN_GAP_HIST=300   # +-5 minutes from last 5 rolled days

mono_now_cs() {
    local uf="${DOANDUY_UPTIME_FILE:-/proc/uptime}" raw="" _rest="" sec_s="" frac_s="" sec_i=0 cs_i=0
    [ -r "$uf" ] || return 1
    IFS=' ' read -r raw _rest < "$uf" 2>/dev/null || return 1
    case "$raw" in
        ''|*[!0-9.]*) return 1 ;;
    esac
    sec_s="${raw%%.*}"
    [ -n "$sec_s" ] || sec_s="0"
    case "$sec_s" in *[!0-9]*) return 1 ;; esac
    if [ "$sec_s" != "$raw" ]; then
        frac_s="${raw#*.}00"
        frac_s="${frac_s%"${frac_s#??}"}"
    else
        frac_s="00"
    fi
    case "$frac_s" in ''|*[!0-9]*) return 1 ;; esac
    sec_i=$(_parse_dec_uint "$sec_s" 0 9999999999999) || return 1
    cs_i=$(_parse_dec_uint "$frac_s" 0 99) || return 1
    printf '%d\n' "$(( sec_i * 100 + cs_i ))"
    return 0
}

mono_now_ms() {
    local cs=0
    cs=$(mono_now_cs) || return 1
    [ "${#cs}" -le 16 ] || return 1
    printf '%d\n' "$(( cs * 10 ))"
    return 0
}

mono_add_sec_cs() {
    local base_cs="" sec_i="" delta=0 sum=0
    base_cs=$(_parse_dec_uint "${1:-0}" 0 999999999999999) || return 1
    sec_i=$(_parse_dec_uint "${2:-0}" 0 999999999) || return 1
    delta=$(( sec_i * 100 ))
    [ "$delta" -ge 0 ] && [ "$(( delta / 100 ))" -eq "$sec_i" ] || return 1
    sum=$(( base_cs + delta ))
    [ "$sum" -ge "$base_cs" ] && [ "$(( sum - base_cs ))" -eq "$delta" ] || return 1
    printf '%d\n' "$sum"
    return 0
}

mono_add_sec_ms() {
    local base_ms="" sec_i="" delta=0 sum=0
    base_ms=$(_parse_dec_uint "${1:-0}" 0 999999999999999) || return 1
    sec_i=$(_parse_dec_uint "${2:-0}" 0 99999999) || return 1
    delta=$(( sec_i * 1000 ))
    [ "$delta" -ge 0 ] && [ "$(( delta / 1000 ))" -eq "$sec_i" ] || return 1
    sum=$(( base_ms + delta ))
    [ "$sum" -ge "$base_ms" ] && [ "$(( sum - base_ms ))" -eq "$delta" ] || return 1
    printf '%d\n' "$sum"
    return 0
}

mono_max_cs() {
    local a=0 b=0
    a=$(_parse_dec_uint "${1:-0}" 0) || a=0
    b=$(_parse_dec_uint "${2:-0}" 0) || b=0
    if [ "$a" -ge "$b" ]; then
        printf '%d\n' "$a"
    else
        printf '%d\n' "$b"
    fi
}

boot_id_now() {
    local bf="${DOANDUY_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}"
    [ -r "$bf" ] && tr -d ' \r\n' < "$bf" 2>/dev/null || true
}

# P1-15: Pure integer centisecond /proc/uptime wait; fails closed (returns 1) on clock/sleep/overflow error or unmet floor!
mono_wait_until() {
    local target_cs=0 wall_not_before="${2:-0}" max_wait_s=15 saved_boot_id="${4:-}" fallback_full_wait_s=0
    local _iter=0 _rem_cs=0 _rem_s=0 _rem_sub_cs=0 _nc=0 _cur_bid="" _use_fresh=0 _max_cs=0 _fb_cs=0
    target_cs=$(_parse_dec_uint "${1:-0}" 0) || target_cs=0
    max_wait_s=$(_parse_dec_uint "${3:-15}" 15 "$((MAX_RENEW_DELAY + 60))") || return 1
    fallback_full_wait_s=$(_parse_dec_uint "${5:-0}" 0 "$MAX_RENEW_DELAY") || return 1
    _cur_bid=$(boot_id_now)
    if [ -z "$saved_boot_id" ] || [ -z "$_cur_bid" ] || [ "$_cur_bid" != "$saved_boot_id" ] || [ "$target_cs" -le 0 ]; then
        _use_fresh=1
    fi
    if [ "$_use_fresh" -eq 1 ]; then
        if [ "$fallback_full_wait_s" -gt 0 ]; then
            _nc=$(mono_now_cs) || return 1
            _fb_cs=$(mono_add_sec_cs "$_nc" "$fallback_full_wait_s") || return 1
            target_cs=$(( _fb_cs + 2 ))
        else
            return 0
        fi
    fi
    _max_cs=$(( (max_wait_s + 5) * 100 ))
    while [ "$_iter" -lt 12 ]; do
        _iter=$((_iter + 1))
        _nc=$(mono_now_cs) || return 1
        [ "$_nc" -ge "$target_cs" ] && return 0
        _rem_cs=$(( target_cs - _nc ))
        if [ "$_rem_cs" -gt "$_max_cs" ]; then
            if [ "$fallback_full_wait_s" -gt 0 ]; then
                _fb_cs=$(mono_add_sec_cs "$_nc" "$fallback_full_wait_s") || return 1
                target_cs=$(( _fb_cs + 2 ))
                _rem_cs=$(( fallback_full_wait_s * 100 + 2 ))
            else
                return 1
            fi
        fi
        _rem_s=$(( _rem_cs / 100 ))
        _rem_sub_cs=$(( _rem_cs % 100 ))
        if [ "$_rem_s" -gt 0 ]; then
            sleep "$_rem_s" 2>/dev/null || return 1
        fi
        if [ "$_rem_sub_cs" -gt 0 ]; then
            if command -v usleep >/dev/null 2>&1; then
                usleep "$(( _rem_sub_cs * 10000 ))" 2>/dev/null || sleep 1 2>/dev/null || return 1
            else
                sleep 1 2>/dev/null || return 1
            fi
        fi
    done
    _nc=$(mono_now_cs) || return 1
    [ "$_nc" -ge "$target_cs" ] || return 1
    return 0
}

gen_tx_id() {
    local r=""
    r=$(rand_u24 2>/dev/null || mono_now_cs 2>/dev/null || echo 0)
    printf '%s_%s_%s' "$(date +%s 2>/dev/null || echo 0)" "$$" "${r:-0}"
}

parse_ack_receipt() {
    local f="$1" line="" f1="" f2="" f3="" f4="" f5="" f6="" f7=""
    ACK_ICCID=""
    ACK_TX_ID=""
    ACK_BOOT_ID=""
    ACK_SUB_TS=""
    ACK_TS=""
    ACK_MONO_MS=""
    ACK_ANCHOR_CS=""
    [ -r "$f" ] || return 1
    IFS= read -r line < "$f" 2>/dev/null || [ -n "$line" ] || return 1
    line=$(printf '%s' "$line" | tr -d '\r\n')
    IFS='|' read -r f1 f2 f3 f4 f5 f6 f7 <<EOF
$line
EOF
    if [ -n "$f5" ]; then
        # 6/7-field durable receipt: iccid|tx_id|boot_id|sub_ts|ack_ts|ack_mono_ms[|anchor_cs]
        ACK_ICCID="$f1"
        ACK_TX_ID="$f2"
        ACK_BOOT_ID="$f3"
        ACK_SUB_TS="$f4"
        ACK_TS="$f5"
        ACK_MONO_MS=$(_parse_dec_uint "${f6:-0}" 0) || ACK_MONO_MS="0"
        if [ -n "$f7" ]; then
            ACK_ANCHOR_CS=$(_parse_dec_uint "$f7" 0) || ACK_ANCHOR_CS="0"
        elif [ "$ACK_MONO_MS" -gt 0 ]; then
            ACK_ANCHOR_CS=$(( (ACK_MONO_MS / 10) + 2 ))
        else
            ACK_ANCHOR_CS="0"
        fi
    else
        # Legacy 4-field receipt: iccid|sub_ts|ack_ts|ack_mono_ms (no tx_id/boot_id)
        ACK_ICCID="$f1"
        ACK_SUB_TS="$f2"
        ACK_TS="$f3"
        ACK_MONO_MS=$(_parse_dec_uint "${f4:-0}" 0) || ACK_MONO_MS="0"
        ACK_ANCHOR_CS="0"
    fi
    [ -n "$ACK_ICCID" ] && [ "${ACK_TS:-0}" -ge 1700000000 ] 2>/dev/null || return 1
    return 0
}

ack_matches_tx() {
    local exp_iccid="$1" exp_tx_id="${2:-}"
    [ -n "$ACK_ICCID" ] && [ -n "$exp_iccid" ] && [ "$ACK_ICCID" = "$exp_iccid" ] || return 1
    if [ -n "$exp_tx_id" ] || [ -n "$ACK_TX_ID" ]; then
        [ "$ACK_TX_ID" = "$exp_tx_id" ] || return 1
    fi
    return 0
}

inflight_lock_is_running() {
    local lf="$1"
    [ -n "$lf" ] && [ -e "$lf" ] || return 1
    command -v flock >/dev/null 2>&1 || return 1
    ! ( { command exec 4>&- 5>&- 6>&- 8>&-; } 2>/dev/null || true; flock -x -n 7 2>/dev/null ) 7>>"$lf"
}

inflight_pkg_is_running() {
    inflight_lock_is_running "$INFLIGHT_PKG_LOCK"
}

inflight_y_is_running() {
    inflight_lock_is_running "$INFLIGHT_Y_LOCK"
}

# P1-03: Atomic receipt handoff probe:
# ALWAYS acquires FD 7 (flock -x wait) FIRST BEFORE inspecting/accepting any receipt file!
# Verifies file + parent directory fsync under FD 7 before returning 0!
# Returns: 0 = matching receipt verified durable under FD 7, 2 = sender still holds FD 7,
#          3 = matching receipt visible but file/dir fsync FAILED (fail closed — NEVER promote!),
#          1 = sender proven exited (FD 7 acquired) AND no matching receipt!
probe_inflight_and_receipt() {
    local lf="$1" rf="$2" exp_iccid="$3" exp_tx_id="${4:-}" wait_s="${5:-0}" _w=0 _fd_open=0 _rc=1
    mkdir -p "$(dirname "$lf")" 2>/dev/null || true
    if command -v flock >/dev/null 2>&1; then
        if { command exec 7>>"$lf"; } 2>/dev/null; then
            _fd_open=1
            while ! flock -x -n 7 2>/dev/null; do
                if [ "$_w" -ge "$wait_s" ]; then
                    { command exec 7>&-; } 2>/dev/null || true
                    return 2
                fi
                sleep 1
                _w=$((_w + 1))
            done
        else
            return 2
        fi
    fi
    # Sender is now proven exited and we hold FD 7 exclusively!
    if parse_ack_receipt "$rf" && ack_matches_tx "$exp_iccid" "$exp_tx_id"; then
        if renew_fsync_file_and_dir "$rf"; then
            _rc=0
        else
            _rc=3
        fi
    else
        _rc=1
    fi
    [ "$_fd_open" -eq 1 ] && { command exec 7>&-; } 2>/dev/null || true
    return "$_rc"
}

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
    local d="$1" ic="$2" ph="$3" ep="$4" pk="$5" ds="$6" bfps="$7" msg="$8" tid="${9:-${TX_ID:-${ST_LAST_TX_ID:-}}}"
    [ -n "$d" ] && [ -n "$ic" ] || return 1
    local safe_msg safe_bfps safe_tid f7 existing=""
    safe_msg=$(printf '%s' "$msg" | tr '|\r\n' '   ')
    safe_bfps=$(printf '%s' "$bfps" | tr -cd '0-9a-fA-F,')
    safe_tid=$(printf '%s' "$tid" | tr -cd '0-9A-Za-z_.-')
    if [ -n "$safe_tid" ]; then
        f7="${safe_bfps:+${safe_bfps},}tx:${safe_tid}"
    else
        f7="$safe_bfps"
    fi
    # Abort BEFORE rewriting if an existing ledger file cannot be read cleanly!
    if [ -f "$LEDGER_FILE" ]; then
        [ -r "$LEDGER_FILE" ] || return 1
        existing=$(awk -F'|' -v dt="$d" -v id="$ic" '!(("x"$1)==("x"dt) && ("x"$2)==("x"id))' "$LEDGER_FILE") || return 1
    fi
    {
        [ -n "$existing" ] && printf '%s\n' "$existing" | tail -n 63
        printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$d" "$ic" "$ph" "$ep" "$pk" "$ds" "$f7" "$safe_msg"
    } | write_atomic_600 "$LEDGER_FILE" || return 1
    sync
    return 0
}

log() {
    local _lf="/tmp/daily_vip_renew.log" _ltmp="" _i=0
    if [ -L "$_lf" ]; then
        rm -f "$_lf" 2>/dev/null || return 0
        [ -L "$_lf" ] && return 0
    fi
    if [ -f "$_lf" ] && [ ! -L "$_lf" ] && [ "$(wc -c < "$_lf" 2>/dev/null || echo 0)" -gt 51200 ]; then
        if command -v mktemp >/dev/null 2>&1; then
            _ltmp=$(umask 077 && mktemp "/tmp/.daily_vip_renew.log.XXXXXX" 2>/dev/null || true)
        fi
        if [ -z "$_ltmp" ] || [ -L "$_ltmp" ] || [ ! -f "$_ltmp" ]; then
            [ -n "$_ltmp" ] && [ ! -L "$_ltmp" ] && rm -f "$_ltmp" 2>/dev/null || true
            _ltmp=""
            while [ "$_i" -lt 8 ]; do
                _i=$((_i + 1))
                _ltmp="/tmp/.daily_vip_renew.log.$$.${_i}"
                if ( umask 077; set -C; : > "$_ltmp" ) 2>/dev/null && [ ! -L "$_ltmp" ] && [ -f "$_ltmp" ]; then
                    break
                fi
                [ ! -L "$_ltmp" ] && rm -f "$_ltmp" 2>/dev/null || true
                _ltmp=""
            done
        fi
        if [ -n "$_ltmp" ] && [ ! -L "$_ltmp" ] && [ -f "$_ltmp" ]; then
            if tail -n 120 "$_lf" > "$_ltmp" 2>/dev/null && chmod 600 "$_ltmp" 2>/dev/null && mv -f "$_ltmp" "$_lf" 2>/dev/null; then
                :
            else
                rm -f "$_ltmp" 2>/dev/null || true
            fi
        fi
    fi
    if [ -L "$_lf" ]; then
        rm -f "$_lf" 2>/dev/null || return 0
        [ -L "$_lf" ] && return 0
    fi
    [ -e "$_lf" ] || ( umask 077; set -C; : > "$_lf" ) 2>/dev/null || true
    [ -f "$_lf" ] && [ ! -L "$_lf" ] || return 0
    if command -v lua >/dev/null 2>&1; then
        local _lrc=0
        _DD_LOG_F="$_lf" _DD_LOG_M="$(TZ='<+07>-7' date '+%Y-%m-%d %H:%M:%S') $1" lua -e '
            local ok, n = pcall(require, "nixio")
            if not ok or not n then os.exit(42) end
            local p, msg = os.getenv("_DD_LOG_F"), os.getenv("_DD_LOG_M")
            local ok_nf, fl = pcall(n.open_flags, "wronly", "creat", "append", "nofollow")
            if not ok_nf then fl = n.open_flags("wronly", "creat", "append") end
            local f = p and n.open(p, fl, "0600")
            if not f then os.exit(1) end
            local st = f:stat()
            local uid = (n.getuid and n.getuid()) or 0
            if not st or st.type ~= "reg" or (st.uid ~= 0 and st.uid ~= uid) then
                f:close(); os.exit(1)
            end
            f:write((msg or "") .. "\n")
            f:close()
        ' 2>/dev/null || _lrc=$?
        [ "$_lrc" -ne 42 ] && return 0
    fi
    (
        if command -v stat >/dev/null 2>&1; then
            local _uid="" _myuid="" _p_id="" _fd_id=""
            _uid=$(stat -c '%u' "$_lf" 2>/dev/null || true)
            _myuid=$(id -u 2>/dev/null || echo 0)
            [ "$_uid" = "0" ] || [ "$_uid" = "$_myuid" ] || exit 1
            _p_id=$(stat -c '%d:%i' "$_lf" 2>/dev/null || true)
            exec 8>>"$_lf" 2>/dev/null || exit 1
            [ ! -L "$_lf" ] && [ -f "$_lf" ] || exit 1
            _fd_id=$(stat -L -c '%d:%i' /proc/self/fd/8 2>/dev/null || true)
            [ -n "$_p_id" ] && [ "$_p_id" = "$_fd_id" ] || exit 1
            printf '%s %s\n' "$(TZ='<+07>-7' date '+%Y-%m-%d %H:%M:%S')" "$1" >&8 2>/dev/null
        else
            [ ! -L "$_lf" ] && [ -f "$_lf" ] && printf '%s %s\n' "$(TZ='<+07>-7' date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$_lf" 2>/dev/null
        fi
    ) || true
}

write_atomic_600() {
    local dst="$1" tmp="" dir="" _i=0 _created=0
    dir=$(dirname "$dst")
    mkdir -p "$dir" 2>/dev/null || return 1
    if command -v mktemp >/dev/null 2>&1; then
        tmp=$(umask 077 && mktemp "${dst}.tmp.XXXXXX" 2>/dev/null || true)
        if [ -n "$tmp" ] && [ ! -L "$tmp" ] && [ -f "$tmp" ]; then
            _created=1
        else
            [ -n "$tmp" ] && [ ! -L "$tmp" ] && rm -f "$tmp" 2>/dev/null || true
            tmp=""
        fi
    fi
    while [ "$_created" -eq 0 ] && [ "$_i" -lt 16 ]; do
        _i=$((_i + 1))
        tmp="${dst}.tmp.$$.${_i}"
        if ( umask 077; set -C; : > "$tmp" ) 2>/dev/null; then
            if [ ! -L "$tmp" ] && [ -f "$tmp" ]; then
                _created=1
                break
            fi
            rm -f "$tmp" 2>/dev/null || true
        fi
    done
    [ "$_created" -eq 1 ] || return 1
    (
        umask 077
        [ ! -L "$tmp" ] && [ -f "$tmp" ] && cat > "$tmp" && chmod 600 "$tmp"
    ) || { rm -f "$tmp" 2>/dev/null; return 1; }
    if ! renew_fsync_path "$tmp"; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    if ! mv -f "$tmp" "$dst" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    renew_fsync_path "$dir" || return 1
    return 0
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
    ST_LAST_TX_ID=$(read_state_kv LAST_TX_ID)
    ST_LAST_TX_DATE=$(read_state_kv LAST_TX_DATE)
    ST_LAST_TX_EPOCH=$(read_state_kv LAST_TX_EPOCH)
    ST_LAST_TX_PKG=$(read_state_kv LAST_TX_PKG)
    ST_LAST_TX_DEST=$(read_state_kv LAST_TX_DEST)
    ST_LAST_TX_PHASE=$(read_state_kv LAST_TX_PHASE)
    [ -z "$ST_LAST_TX_PHASE" ] && ST_LAST_TX_PHASE="idle"
    ST_LAST_TX_MSG=$(read_state_kv LAST_TX_MSG)
    ST_LAST_TX_BEFORE_FP=$(read_state_kv LAST_TX_BEFORE_FP)
    ST_RENEW_PKG=$(read_state_kv RENEW_PKG)
    ST_RENEW_DEST=$(read_state_kv RENEW_DEST)
    ST_LAST_TX_MANUAL=$(read_state_kv LAST_TX_MANUAL)
    ST_CONFIRM_DEADLINE=$(read_state_kv CONFIRM_DEADLINE)
    ST_CONFIRM_NOT_BEFORE=$(read_state_kv CONFIRM_NOT_BEFORE)
    ST_CONFIRM_NOT_BEFORE_CS=$(read_state_kv CONFIRM_NOT_BEFORE_CS)
    ST_CONFIRM_ANCHOR_CS=$(read_state_kv CONFIRM_ANCHOR_CS)
    ST_CONFIRM_NOT_BEFORE_MONO_MS=$(read_state_kv CONFIRM_NOT_BEFORE_MONO_MS)
    ST_CONFIRM_ACK_MONO_MS=$(read_state_kv CONFIRM_ACK_MONO_MS)
    ST_CONFIRM_FLOOR_VER=$(read_state_kv CONFIRM_FLOOR_VER)
    ST_CONFIRM_BOOT_ID=$(read_state_kv CONFIRM_BOOT_ID)
    ST_RADIO_REC_IFACE=$(read_state_kv RADIO_REC_IFACE)
    ST_RADIO_REC_SLOT=$(read_state_kv RADIO_REC_SLOT)
    ST_RADIO_REC_CARD=$(read_state_kv RADIO_REC_CARD)
    ST_RADIO_REC_PORT=$(read_state_kv RADIO_REC_PORT)
    ST_RADIO_REC_TS=$(read_state_kv RADIO_REC_TS)
    ST_RADIO_REC_ICCID=$(read_state_kv RADIO_REC_ICCID)
    ST_RADIO_REC_IMEI=$(read_state_kv RADIO_REC_IMEI)
    ST_RADIO_REC_NOT_BEFORE=$(read_state_kv RADIO_REC_NOT_BEFORE)
    ST_RADIO_REC_NOT_BEFORE_CS=$(read_state_kv RADIO_REC_NOT_BEFORE_CS)
    ST_RADIO_REC_ANCHOR_CS=$(read_state_kv RADIO_REC_ANCHOR_CS)
    ST_RADIO_REC_NOT_BEFORE_MONO_MS=$(read_state_kv RADIO_REC_NOT_BEFORE_MONO_MS)
    ST_RADIO_REC_ACK_MONO_MS=$(read_state_kv RADIO_REC_ACK_MONO_MS)
    ST_RADIO_REC_FLOOR_VER=$(read_state_kv RADIO_REC_FLOOR_VER)
    ST_RADIO_REC_BOOT_ID=$(read_state_kv RADIO_REC_BOOT_ID)
    ST_RADIO_REC_STAGE=$(read_state_kv RADIO_REC_STAGE)
    ST_RADIO_REC_CFUN_ACK=$(read_state_kv RADIO_REC_CFUN_ACK)
    ST_RADIO_REC_OBSERVED=$(read_state_kv RADIO_REC_OBSERVED)
    ST_RADIO_REC_UP_REASON=$(read_state_kv RADIO_REC_UP_REASON)
    ST_RADIO_REC_PROTO_ENABLED=$(read_state_kv RADIO_REC_PROTO_ENABLED)
    ST_RADIO_REC_WWAN_RESTORE=$(read_state_kv RADIO_REC_WWAN_RESTORE)
    ST_LAST_RADIO_TX_ID=$(read_state_kv LAST_RADIO_TX_ID)
    ST_LAST_RADIO_ICCID=$(read_state_kv LAST_RADIO_ICCID)
    ST_LAST_RADIO_EPOCH=$(read_state_kv LAST_RADIO_EPOCH)
    ST_LAST_RADIO_STATUS=$(read_state_kv LAST_RADIO_STATUS)
    ST_LAST_RADIO_IFACE=$(read_state_kv LAST_RADIO_IFACE)
    ST_LAST_RADIO_CFUN_ACK=$(read_state_kv LAST_RADIO_CFUN_ACK)
    ST_LAST_RADIO_CFUN_OK=$(read_state_kv LAST_RADIO_CFUN_OK)
    ST_LAST_RADIO_IP_REC=$(read_state_kv LAST_RADIO_IP_REC)
    ST_LAST_RADIO_IP_CHG=$(read_state_kv LAST_RADIO_IP_CHG)
    ST_LAST_RADIO_NEW_IP=$(read_state_kv LAST_RADIO_NEW_IP)
}

clear_radio_rec_state() {
    ST_RADIO_REC_IFACE=""
    ST_RADIO_REC_SLOT=""
    ST_RADIO_REC_CARD=""
    ST_RADIO_REC_PORT=""
    ST_RADIO_REC_TS=""
    ST_RADIO_REC_ICCID=""
    ST_RADIO_REC_IMEI=""
    ST_RADIO_REC_NOT_BEFORE=""
    ST_RADIO_REC_NOT_BEFORE_CS=""
    ST_RADIO_REC_ANCHOR_CS=""
    ST_RADIO_REC_NOT_BEFORE_MONO_MS=""
    ST_RADIO_REC_ACK_MONO_MS=""
    ST_RADIO_REC_FLOOR_VER=""
    ST_RADIO_REC_BOOT_ID=""
    ST_RADIO_REC_STAGE=""
    ST_RADIO_REC_CFUN_ACK=""
    ST_RADIO_REC_OBSERVED=""
    ST_RADIO_REC_UP_REASON=""
    ST_RADIO_REC_PROTO_ENABLED=""
    ST_RADIO_REC_WWAN_RESTORE=""
}

set_last_radio_result_state() {
    ST_LAST_RADIO_TX_ID="${1:-}"
    ST_LAST_RADIO_ICCID="${2:-}"
    ST_LAST_RADIO_EPOCH="${3:-0}"
    ST_LAST_RADIO_STATUS="${4:-}"
    ST_LAST_RADIO_IFACE="${5:-}"
    ST_LAST_RADIO_CFUN_ACK="${6:-}"
    [ "${7:-false}" = "true" ] || [ "${7:-0}" = "1" ] && ST_LAST_RADIO_CFUN_OK="1" || ST_LAST_RADIO_CFUN_OK="0"
    [ "${8:-false}" = "true" ] || [ "${8:-0}" = "1" ] && ST_LAST_RADIO_IP_REC="1" || ST_LAST_RADIO_IP_REC="0"
    [ "${9:-false}" = "true" ] || [ "${9:-0}" = "1" ] && ST_LAST_RADIO_IP_CHG="1" || ST_LAST_RADIO_IP_CHG="0"
    ST_LAST_RADIO_NEW_IP="${10:-}"
}

clear_last_radio_result_state() {
    ST_LAST_RADIO_TX_ID=""
    ST_LAST_RADIO_ICCID=""
    ST_LAST_RADIO_EPOCH=""
    ST_LAST_RADIO_STATUS=""
    ST_LAST_RADIO_IFACE=""
    ST_LAST_RADIO_CFUN_ACK=""
    ST_LAST_RADIO_CFUN_OK="0"
    ST_LAST_RADIO_IP_REC="0"
    ST_LAST_RADIO_IP_CHG="0"
    ST_LAST_RADIO_NEW_IP=""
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
LAST_TX_ID=${ST_LAST_TX_ID}
LAST_TX_DATE=${ST_LAST_TX_DATE}
LAST_TX_EPOCH=${ST_LAST_TX_EPOCH}
LAST_TX_PKG=${ST_LAST_TX_PKG}
LAST_TX_DEST=${ST_LAST_TX_DEST}
LAST_TX_PHASE=${ST_LAST_TX_PHASE:-idle}
LAST_TX_MSG=${s_msg}
LAST_TX_BEFORE_FP=${ST_LAST_TX_BEFORE_FP}
RENEW_PKG=${ST_RENEW_PKG}
RENEW_DEST=${ST_RENEW_DEST}
LAST_TX_MANUAL=${ST_LAST_TX_MANUAL:-0}
CONFIRM_DEADLINE=${ST_CONFIRM_DEADLINE}
CONFIRM_NOT_BEFORE=${ST_CONFIRM_NOT_BEFORE}
CONFIRM_NOT_BEFORE_CS=${ST_CONFIRM_NOT_BEFORE_CS}
CONFIRM_ANCHOR_CS=${ST_CONFIRM_ANCHOR_CS}
CONFIRM_NOT_BEFORE_MONO_MS=${ST_CONFIRM_NOT_BEFORE_MONO_MS}
CONFIRM_ACK_MONO_MS=${ST_CONFIRM_ACK_MONO_MS}
CONFIRM_FLOOR_VER=${ST_CONFIRM_FLOOR_VER}
CONFIRM_BOOT_ID=${ST_CONFIRM_BOOT_ID}
RADIO_REC_IFACE=${ST_RADIO_REC_IFACE}
RADIO_REC_SLOT=${ST_RADIO_REC_SLOT}
RADIO_REC_CARD=${ST_RADIO_REC_CARD}
RADIO_REC_PORT=${ST_RADIO_REC_PORT}
RADIO_REC_TS=${ST_RADIO_REC_TS}
RADIO_REC_ICCID=${ST_RADIO_REC_ICCID}
RADIO_REC_IMEI=${ST_RADIO_REC_IMEI}
RADIO_REC_NOT_BEFORE=${ST_RADIO_REC_NOT_BEFORE}
RADIO_REC_NOT_BEFORE_CS=${ST_RADIO_REC_NOT_BEFORE_CS}
RADIO_REC_ANCHOR_CS=${ST_RADIO_REC_ANCHOR_CS}
RADIO_REC_NOT_BEFORE_MONO_MS=${ST_RADIO_REC_NOT_BEFORE_MONO_MS}
RADIO_REC_ACK_MONO_MS=${ST_RADIO_REC_ACK_MONO_MS}
RADIO_REC_FLOOR_VER=${ST_RADIO_REC_FLOOR_VER}
RADIO_REC_BOOT_ID=${ST_RADIO_REC_BOOT_ID}
RADIO_REC_STAGE=${ST_RADIO_REC_STAGE}
RADIO_REC_CFUN_ACK=${ST_RADIO_REC_CFUN_ACK}
RADIO_REC_OBSERVED=${ST_RADIO_REC_OBSERVED}
RADIO_REC_UP_REASON=${ST_RADIO_REC_UP_REASON}
RADIO_REC_PROTO_ENABLED=${ST_RADIO_REC_PROTO_ENABLED}
RADIO_REC_WWAN_RESTORE=${ST_RADIO_REC_WWAN_RESTORE}
LAST_RADIO_TX_ID=${ST_LAST_RADIO_TX_ID}
LAST_RADIO_ICCID=${ST_LAST_RADIO_ICCID}
LAST_RADIO_EPOCH=${ST_LAST_RADIO_EPOCH}
LAST_RADIO_STATUS=${ST_LAST_RADIO_STATUS}
LAST_RADIO_IFACE=${ST_LAST_RADIO_IFACE}
LAST_RADIO_CFUN_ACK=${ST_LAST_RADIO_CFUN_ACK}
LAST_RADIO_CFUN_OK=${ST_LAST_RADIO_CFUN_OK:-0}
LAST_RADIO_IP_REC=${ST_LAST_RADIO_IP_REC:-0}
LAST_RADIO_IP_CHG=${ST_LAST_RADIO_IP_CHG:-0}
LAST_RADIO_NEW_IP=${ST_LAST_RADIO_NEW_IP}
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
    if [ "$sec" -gt "$MAX_START_SEC" ] && [ "$sec" -le "$MAX_SEC" ]; then
        # Migrate previously valid 05:39:31..05:40:00 fixed schedules seamlessly to 05:39:30 (never resetting to 01:25:30!)
        sec="$MAX_START_SEC"
    elif [ "$sec" -lt "$MIN_SEC" ] || [ "$sec" -gt "$MAX_SEC" ]; then
        sec=5130
    fi
    custom_sec="$sec"
    custom_time=$(sec_to_hhmmss "$sec")
    t_h=$(( sec / 3600 ))
    t_m=$(( (sec % 3600) / 60 ))
    t_s=$(( sec % 60 ))
}

# One stable minute dispatcher in /etc/crontabs/root — routed through /var/lock/doanduy_crontab.lock!
sync_renew_cron() {
    local _crc=0
    if command -v doanduy_crontab_update >/dev/null 2>&1; then
        doanduy_crontab_update "daily_vip_renew.sh" add '* * * * * /usr/bin/daily_vip_renew.sh --tick >/dev/null 2>&1 # DOANDUY_SMS_AUTO' || _crc=$?
        [ "$_crc" -eq 0 ] || [ "$_crc" -eq 3 ] && return 0
        return 1
    fi
    return 1
}

# Ensure next schedule slot is initialized (respecting AUTO_ROLL & ICT calendar)
ensure_schedule_initialized() {
    local now_e="$1" mid_e sec target_e
    mid_e=$(ict_midnight_epoch "$now_e")
    if [ -n "$ST_NEXT_SEC" ] && [ -n "$ST_NEXT_EPOCH" ] && [ "$ST_NEXT_SEC" -ge "$MIN_SEC" ] 2>/dev/null && [ "$ST_NEXT_SEC" -le "$MAX_SEC" ] 2>/dev/null; then
        local slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        # Clamp upgraded legacy slots in (05:39:30, 05:40:00] to MAX_START_SEC so today's renewal still fires instead of rolling past cutoff!
        if [ "$ST_NEXT_SEC" -gt "$MAX_START_SEC" ]; then
            ST_NEXT_SEC="$MAX_START_SEC"
            ST_NEXT_HHMMSS=$(sec_to_hhmmss "$MAX_START_SEC")
            ST_NEXT_EPOCH=$(( slot_mid + MAX_START_SEC ))
            ST_NEXT_DATE=$(ict_date_for_epoch "$ST_NEXT_EPOCH")
            save_state || true
        fi
        # If stored slot is in the past beyond min(slot + 300, 05:39:30), advance
        local slot_window_end=$(( slot_mid + MAX_START_SEC ))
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
        log "🎲 [Quay Số Ngày Mai] Đã chốt giờ gửi ngẫu nhiên ngày ${ST_NEXT_DATE}: ${ST_NEXT_HHMMSS} (Khung giờ vàng 00:20:00–05:38:00, cũ: ${ST_PREV_HHMMSS})."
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
if [ -n "${SMS_ADMIT_ACK:-}" ]; then
    (
        if command -v flock >/dev/null 2>&1; then flock -x 7 2>/dev/null || exit 1; fi
        [ ! -L "$SMS_ADMIT_ACK" ] && [ -f "$SMS_ADMIT_ACK" ] && [ -w "$SMS_ADMIT_ACK" ] || exit 1
        [ "$(cat "$SMS_ADMIT_ACK" 2>/dev/null)" = "waiting" ] || exit 1
        printf 'admitted\n' > "$SMS_ADMIT_ACK" 2>/dev/null || exit 1
    ) 7<"$SMS_ADMIT_ACK" || exit 12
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
    old_prev_hhmmss="$ST_PREV_HHMMSS"
    old_next_sec="$ST_NEXT_SEC"
    old_next_hhmmss="$ST_NEXT_HHMMSS"
    old_next_epoch="$ST_NEXT_EPOCH"
    old_next_date="$ST_NEXT_DATE"
    ST_PREV_HHMMSS="${ST_NEXT_HHMMSS:-$(sec_to_hhmmss "$prev_s")}"
    ST_NEXT_SEC="$next_s"
    ST_NEXT_HHMMSS=$(sec_to_hhmmss "$next_s")
    ST_NEXT_EPOCH="$next_e"
    ST_NEXT_DATE=$(ict_date_for_epoch "$next_e")
    if save_state; then
        if ! sync_renew_cron >/dev/null 2>&1; then
            ST_PREV_HHMMSS="$old_prev_hhmmss"
            ST_NEXT_SEC="$old_next_sec"
            ST_NEXT_HHMMSS="$old_next_hhmmss"
            ST_NEXT_EPOCH="$old_next_epoch"
            ST_NEXT_DATE="$old_next_date"
            save_state >/dev/null 2>&1 || true
            echo '{"success":false,"message":"Không cập nhật được lịch cron — đã khôi phục giờ hẹn trước đó!"}'
            exit 1
        fi
        append_roll_history "$next_s"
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
expect_pkg_arg=""
expect_dest_arg=""
expect_iccid_arg=""
while [ "$#" -gt 0 ]; do
    case "$1" in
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
        --expect-pkg)
            shift
            expect_pkg_arg=$(printf '%s' "${1:-}" | tr -cd 'a-zA-Z0-9 _-' | sed 's/^[ \t]*//;s/[ \t]*$//')
            ;;
        --expect-dest)
            shift
            expect_dest_arg=$(printf '%s' "${1:-}" | tr -cd '0-9+')
            ;;
        --expect-iccid)
            shift
            expect_iccid_arg=$(printf '%s' "${1:-}" | tr -cd '0-9')
            ;;
    esac
    shift
done

load_state

# Fast-path zero-modem-IO check for minute dispatcher (--tick)
if [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ]; then
    now_e=$(date +%s 2>/dev/null || echo 0)
    # Gate on sane synchronized NTP clock
    [ "$now_e" -ge 1700000000 ] 2>/dev/null || exit 0
    ensure_schedule_initialized "$now_e"
    today_now=$(ict_date_for_epoch "$now_e")

    # Direct-send Multi-SIM mode: atomic PKG_ACK_FILE handoff (R6 P1-03: unlink receipt ONLY on explicit rc=0 + durable save_state!)
    if { [ "$ST_LAST_TX_PHASE" = "submitting" ] || [ "$ST_LAST_TX_PHASE" = "pkg_armed" ]; } && [ -n "$ST_LAST_TX_ICCID" ] && { [ "$ST_LAST_TX_DATE" = "$today_now" ] || [ "${ST_LAST_TX_MANUAL:-0}" = "1" ]; }; then
        _pk_pr=0
        probe_inflight_and_receipt "$INFLIGHT_PKG_LOCK" "$PKG_ACK_FILE" "$ST_LAST_TX_ICCID" "$ST_LAST_TX_ID" 0 || _pk_pr=$?
        if [ "$_pk_pr" -eq 0 ]; then
            _pk_cd=$(effective_confirm_delay)
            _pk_dl=$(( ACK_TS + 90 ))
            if [ "${ST_LAST_TX_MANUAL:-0}" != "1" ]; then
                _pk_mid=$(ict_midnight_epoch "$ACK_TS")
                _pk_hard=$(( _pk_mid + MAX_SEC ))
                [ "$_pk_dl" -gt "$_pk_hard" ] && _pk_dl="$_pk_hard"
            fi
            _pk_cur_bid=$(boot_id_now)
            ST_LAST_TX_PHASE="confirm_pending"
            ST_LAST_TX_EPOCH="${ACK_SUB_TS:-$ACK_TS}"
            ST_CONFIRM_DEADLINE="$_pk_dl"
            ST_CONFIRM_NOT_BEFORE=$(( ACK_TS + _pk_cd + 1 ))
            if [ -n "$ACK_BOOT_ID" ] && [ "$ACK_BOOT_ID" = "$_pk_cur_bid" ] && [ "${ACK_ANCHOR_CS:-0}" -gt 0 ] 2>/dev/null; then
                ST_CONFIRM_ANCHOR_CS="$ACK_ANCHOR_CS"
                ST_CONFIRM_NOT_BEFORE_CS=$(mono_add_sec_cs "$ACK_ANCHOR_CS" "$_pk_cd")
                ST_CONFIRM_ACK_MONO_MS="${ACK_MONO_MS:-$(( ACK_ANCHOR_CS * 10 ))}"
                ST_CONFIRM_NOT_BEFORE_MONO_MS="$(( ST_CONFIRM_NOT_BEFORE_CS * 10 ))"
                ST_CONFIRM_FLOOR_VER="2"
                ST_CONFIRM_BOOT_ID="$ACK_BOOT_ID"
            else
                ST_CONFIRM_ANCHOR_CS="0"
                ST_CONFIRM_NOT_BEFORE_CS="0"
                ST_CONFIRM_ACK_MONO_MS="0"
                ST_CONFIRM_NOT_BEFORE_MONO_MS="0"
                ST_CONFIRM_FLOOR_VER=""
                ST_CONFIRM_BOOT_ID="$ACK_BOOT_ID"
            fi
            if save_state; then
                rm -f "$PKG_ACK_FILE" 2>/dev/null || true
            fi
        elif [ "$_pk_pr" -eq 2 ] || [ "$_pk_pr" -eq 3 ]; then
            # FD 7 held OR fsync error: NEVER unlink receipt or transition away from submitting/pkg_armed; retry import next tick!
            :
        elif [ -e "$PKG_ACK_FILE" ]; then
            # R6 P1-03: NEVER catch-all unlink an existing receipt outside explicit rc=0! Retain receipt & state for retry.
            :
        else
            _lchk=$(ledger_get "${ST_LAST_TX_DATE:-$today_now}" "$ST_LAST_TX_ICCID" || true)
            if [ -n "$_lchk" ] && [ "$(printf '%s' "$_lchk" | cut -d'|' -f3)" = "confirm_pending" ]; then
                _lchk_ep=$(printf '%s' "$_lchk" | cut -d'|' -f4 | tr -cd '0-9')
                [ -n "$_lchk_ep" ] || _lchk_ep="$now_e"
                _lchk_cd=$(effective_confirm_delay)
                _lchk_dl=$(( _lchk_ep + 90 ))
                if [ "${ST_LAST_TX_MANUAL:-0}" != "1" ]; then
                    _lchk_mid=$(ict_midnight_epoch "$_lchk_ep")
                    _lchk_hard=$(( _lchk_mid + MAX_SEC ))
                    [ "$_lchk_dl" -gt "$_lchk_hard" ] && _lchk_dl="$_lchk_hard"
                fi
                ST_LAST_TX_PHASE="confirm_pending"
                ST_CONFIRM_DEADLINE="$_lchk_dl"
                ST_CONFIRM_NOT_BEFORE=$(( _lchk_ep + _lchk_cd + 1 ))
                # Ledger-only evidence lacks ACK clock: force fresh full monotonic wait!
                ST_CONFIRM_ANCHOR_CS="0"
                ST_CONFIRM_NOT_BEFORE_CS="0"
                ST_CONFIRM_NOT_BEFORE_MONO_MS="0"
                ST_CONFIRM_BOOT_ID=""
                save_state || true
            fi
        fi
    elif [ -f "$PKG_ACK_FILE" ]; then
        case "$ST_LAST_TX_PHASE" in
            confirm_pending|submitted|renewed|idle)
                inflight_pkg_is_running || rm -f "$PKG_ACK_FILE" 2>/dev/null || true
                ;;
        esac
    fi
    _has_pending_resume=0
    if [ "$ST_LAST_TX_PHASE" = "confirm_pending" ]; then
        _tick_dl="${ST_CONFIRM_DEADLINE:-0}"
        if [ "${ST_LAST_TX_MANUAL:-0}" != "1" ] && [ -n "$ST_LAST_TX_EPOCH" ] && [ "$ST_LAST_TX_EPOCH" -ge 1700000000 ] 2>/dev/null; then
            _tick_tx_mid=$(ict_midnight_epoch "$ST_LAST_TX_EPOCH")
            _tick_tx_hard=$(( _tick_tx_mid + MAX_SEC ))
            [ "$_tick_dl" -gt "$_tick_tx_hard" ] 2>/dev/null && _tick_dl="$_tick_tx_hard"
        fi
        if [ -z "$_tick_dl" ] || [ "$_tick_dl" -le 0 ] 2>/dev/null || [ "$now_e" -gt "$(( _tick_dl - 2 ))" ] 2>/dev/null; then
            # Expire stale/removed-SIM confirm_pending immediately so minute dispatcher NEVER keeps probing modem forever!
            ST_LAST_TX_PHASE="uncertain"
            ST_CONFIRM_DEADLINE=""
            ST_CONFIRM_NOT_BEFORE=""
            ST_CONFIRM_NOT_BEFORE_CS=""
            ST_CONFIRM_ANCHOR_CS=""
            ST_CONFIRM_NOT_BEFORE_MONO_MS=""
            ST_CONFIRM_BOOT_ID=""
            ST_LAST_TX_MSG="Phiên trước bị ngắt sau khi gửi ${ST_LAST_TX_PKG:-SMS} và đã quá hạn gửi Y — dừng chống gửi đúp"
            [ -n "$ST_LAST_TX_DATE" ] && [ -n "$ST_LAST_TX_ICCID" ] && ledger_upsert "$ST_LAST_TX_DATE" "$ST_LAST_TX_ICCID" "uncertain" "${ST_LAST_TX_EPOCH:-$now_e}" "${ST_LAST_TX_PKG:-5G150N}" "${ST_LAST_TX_DEST:-191}" "" "$ST_LAST_TX_MSG" || true
            save_state || true
        else
            _has_pending_resume=1
        fi
    fi
    if [ -n "$ST_RADIO_REC_IFACE" ] || [ -f "$Y_ACK_FILE" ] || inflight_y_is_running || inflight_pkg_is_running || { { [ "$ST_LAST_TX_PHASE" = "submitting" ] || [ "$ST_LAST_TX_PHASE" = "pkg_armed" ]; } && [ -f "$PKG_ACK_FILE" ]; }; then
        _has_pending_resume=1
    fi
    if [ "$is_verify" -eq 0 ] && [ "$_has_pending_resume" -eq 0 ]; then
        # Exit in <3ms if not yet within 60s of scheduled epoch (prepares before final slot!)
        if [ -z "$ST_NEXT_EPOCH" ] || [ "$now_e" -lt "$(( ST_NEXT_EPOCH - 60 ))" ]; then
            exit 0
        fi
        # Past min(slot + 300, 05:38:30) -> roll tomorrow, NEVER start a new renewal without 90s prep+recovery margin before 05:40:00!
        slot_mid=$(( ST_NEXT_EPOCH - ST_NEXT_SEC ))
        slot_win_end=$(( slot_mid + MAX_START_SEC ))
        slot_deadline=$(( ST_NEXT_EPOCH + 300 ))
        [ "$slot_win_end" -lt "$slot_deadline" ] && slot_deadline="$slot_win_end"
        if [ "$now_e" -gt "$slot_deadline" ]; then
            log "⏭️ Quá hạn khung giờ vàng 00:20:00–05:38:30 cho lịch ${ST_NEXT_HHMMSS} (${ST_NEXT_DATE}) -> Không gửi trễ, quay số cho ngày mai."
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
                    resp=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$dev" --at-timeout 3000 --at "ATI" ) 2>/dev/null )
                else
                    resp=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$dev" --at-timeout 3000 --at "ATI" ) 2>/dev/null )
                fi
            fi
            ;;
        *)
            if command -v atinout >/dev/null 2>&1; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    resp=$(printf 'ATI\r' | ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 modem_lock_run atinout - "$dev" - ) 2>/dev/null)
                else
                    resp=$(printf 'ATI\r' | ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 atinout - "$dev" - ) 2>/dev/null)
                fi
            fi
            if [ -z "$resp" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    resp=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$dev" --at-timeout 3000 --at "ATI" ) 2>/dev/null )
                else
                    resp=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$dev" --at-timeout 3000 --at "ATI" ) 2>/dev/null )
                fi
            fi
            ;;
    esac
    printf '%s' "$resp" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR' && return 1
    if printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5[02]|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Dell|DW58|DW59|T77W|T99W|Air724|OpenLuat'; then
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

json_safe() { printf '%s' "$1" | tr '\r\n' '  ' | sed 's/\\/\\\\/g; s/"/\\"/g'; }

publish_renew_result_json() {
    local p_iccid="$1" p_ep="$2" p_phase="$3" p_cfun_ok="$4" p_cfun_ack="$5" p_ip_rec="$6" p_ip_chg="$7" p_pre_ip="$8" p_rstat="$9"
    shift 9
    local p_riface="$1" p_rmsg="$2" p_pkg="$3" p_dest="$4" p_target_t="$5" p_new_ip="$6" p_txid="${7:-${ST_LAST_TX_ID:-${TX_ID:-}}}"
    # Strictly normalize JSON booleans and numeric epoch so malformed/early records can NEVER emit invalid JSON!
    case "$p_ep" in ''|*[!0-9]*) p_ep=0 ;; esac
    [ "$p_cfun_ok" = "true" ] || p_cfun_ok="false"
    [ "$p_ip_rec" = "true" ] || p_ip_rec="false"
    [ "$p_ip_chg" = "true" ] || p_ip_chg="false"
    local _tmp="" _pj_i=0 _pj_ok=0
    if command -v mktemp >/dev/null 2>&1; then
        _tmp=$(umask 022 && mktemp "/tmp/.last_renew_success.json.tmp.XXXXXX" 2>/dev/null || true)
        [ -n "$_tmp" ] && [ ! -L "$_tmp" ] && [ -f "$_tmp" ] && _pj_ok=1 || _tmp=""
    fi
    while [ "$_pj_ok" -eq 0 ] && [ "$_pj_i" -lt 16 ]; do
        _pj_i=$((_pj_i + 1))
        _tmp="/tmp/.last_renew_success.json.tmp.$$.${_pj_i}"
        if ( umask 022; set -C; : > "$_tmp" ) 2>/dev/null && [ ! -L "$_tmp" ] && [ -f "$_tmp" ]; then
            _pj_ok=1; break
        fi
    done
    [ "$_pj_ok" -eq 1 ] || return 1
    if ! { [ ! -L "$_tmp" ] && [ -f "$_tmp" ] && cat <<EOF > "$_tmp" && chmod 644 "$_tmp" 2>/dev/null; }
{"iccid":"$(json_safe "$p_iccid")","tx_id":"$(json_safe "$p_txid")","tx_epoch":${p_ep},"status":"$(json_safe "${p_phase:-submitted}")","sms_status":"submitted","sms_submitted":true,"cfun_ok":${p_cfun_ok},"cfun_ack":"$(json_safe "$p_cfun_ack")","ip_recovered":${p_ip_rec},"ip_changed":${p_ip_chg},"pre_ip":"$(json_safe "$p_pre_ip")","radio_status":"$(json_safe "$p_rstat")","radio_iface":"$(json_safe "$p_riface")","radio_message":"$(json_safe "$p_rmsg")","package":"$(json_safe "$p_pkg")","dest":"$(json_safe "$p_dest")","time":"$(TZ='<+07>-7' date '+%H:%M:%S %d/%m/%Y')","target_time":"$(json_safe "$p_target_t")","next_time":"$(json_safe "$ST_NEXT_HHMMSS")","next_date":"$(json_safe "$ST_NEXT_DATE")","new_ip":"$(json_safe "$p_new_ip")"}
EOF
    then
        rm -f "$_tmp" 2>/dev/null || true
        return 1
    fi
    if ! mv -f "$_tmp" /tmp/last_renew_success.json 2>/dev/null; then
        rm -f "$_tmp" 2>/dev/null || true
        return 1
    fi
    sync
    return 0
}

# Pin physical sysfs device identity of $port so hot-unplug/node-reuse can NEVER redirect reads or sends!
resolve_port_sysfs() {
    local p="$1" sys_root="${WWAN_SYSFS:-/sys}" b="" r="" st_hex="" mj="" mn="" cls=""
    [ -n "$p" ] || return 1
    if [ -c "$p" ]; then
        if command -v lua >/dev/null 2>&1; then
            r=$(lua - "$p" "$sys_root" << 'EOF' 2>/dev/null
local ok, n = pcall(require, "nixio")
if not ok then os.exit(2) end
local st = n.fs.stat(arg[1])
if not st or st.type ~= "chr" or type(st.rdev) ~= "number" then os.exit(1) end
local b = n.bit
local hi = math.floor(st.rdev / 4294967296)
local maj = b.bor(b.band(b.rshift(st.rdev, 8), 0xFFF), b.band(hi, 0xFFFFF000))
local min = b.bor(b.band(st.rdev, 0xFF), b.band(b.rshift(st.rdev, 12), 0xFFF00))
local res = n.fs.realpath(string.format("%s/dev/char/%d:%d/device", arg[2], maj, min))
if not res or #res == 0 then res = n.fs.realpath(string.format("%s/dev/char/%d:%d", arg[2], maj, min)) end
if res and #res > 0 then io.write(res) else os.exit(1) end
EOF
            )
            [ -n "$r" ] && { printf '%s\n' "$r"; return 0; }
        fi
        st_hex=$(stat -Lc '%t %T' "$p" 2>/dev/null || true)
        case "$st_hex" in
            [0-9A-Fa-f]*' '[0-9A-Fa-f]*)
                case "$st_hex" in
                    *[!0-9A-Fa-f\ ]*) ;;
                    *)
                        mj=$((0x${st_hex%% *}))
                        mn=$((0x${st_hex##* }))
                        if [ -e "${sys_root}/dev/char/${mj}:${mn}/device" ]; then
                            readlink -f "${sys_root}/dev/char/${mj}:${mn}/device" 2>/dev/null && return 0
                        elif [ -e "${sys_root}/dev/char/${mj}:${mn}" ]; then
                            readlink -f "${sys_root}/dev/char/${mj}:${mn}" 2>/dev/null && return 0
                        fi
                        return 1
                        ;;
                esac
                ;;
        esac
        return 1
    fi
    # Non-char test fixture fallback ONLY
    [ -e "$p" ] || return 1
    b=$(basename "$p")
    for cls in tty wwan mhi_uci; do
        if [ -e "${sys_root}/class/${cls}/${b}/device" ]; then
            readlink -f "${sys_root}/class/${cls}/${b}/device" 2>/dev/null && return 0
        fi
    done
    return 1
}

physical_node_of() {
    local p parent
    [ -n "$1" ] && [ -e "$1" ] || return 1
    p=$(readlink -f "$1" 2>/dev/null) || return 1
    while [ -n "$p" ] && [ "$p" != "/" ]; do
        if [ -r "$p/idVendor" ] && [ -r "$p/idProduct" ]; then
            [ "$(cat "$p/bDeviceClass" 2>/dev/null)" != "09" ] || return 1
            printf '%s\n' "$p"
            return 0
        fi
        if [ -r "$p/vendor" ] && [ -r "$p/device" ]; then
            case "${p##*/}" in ????:??:??.?) printf '%s\n' "$p"; return 0 ;; esac
        fi
        parent="${p%/*}"
        [ "$parent" != "$p" ] || break
        p="$parent"
    done
    return 1
}

physical_slot_of() {
    local node
    node=$(physical_node_of "$1" 2>/dev/null || true)
    [ -n "$node" ] || return 1
    if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
        printf 'usb:%s\n' "${node##*/}"
        return 0
    fi
    if [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
        printf 'pci:%s\n' "${node##*/}"
        return 0
    fi
    return 1
}

physical_card_id_of() {
    local node _ser=""
    node=$(physical_node_of "$1" 2>/dev/null || true)
    [ -n "$node" ] || return 1
    if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
        # Use stable USB port path + VID + PID + optional USB serial (NEVER volatile devnum which increments on USB re-enumeration!)
        [ -r "$node/serial" ] && _ser=$(tr -d '\r\n ' < "$node/serial" 2>/dev/null || true)
        printf 'usb:%s:%s:%s:%s\n' \
            "${node##*/}" \
            "$(cat "$node/idVendor" 2>/dev/null)" \
            "$(cat "$node/idProduct" 2>/dev/null)" \
            "$_ser"
        return 0
    fi
    if [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
        printf 'pci:%s:%s:%s\n' "${node##*/}" "$(cat "$node/vendor" 2>/dev/null)" "$(cat "$node/device" 2>/dev/null)"
        return 0
    fi
    return 1
}

# Support seamless upgrade from legacy devnum-bearing USB card IDs (usb:<port>:<devnum>:<vid>:<pid> or usb:<port>:<vid>:<pid>:<devnum>)
card_ids_compatible() {
    local saved="$1" live="$2"
    [ -z "$saved" ] && return 0
    [ -n "$live" ] || return 1
    [ "$saved" = "$live" ] && return 0
    case "$saved" in
        usb:*)
            case "$live" in
                usb:*)
                    local s1="" s2="" s3="" s4="" s5="" l1="" l2="" l3="" l4="" l5=""
                    IFS=':' read -r s1 s2 s3 s4 s5 <<EOF
$saved
EOF
                    IFS=':' read -r l1 l2 l3 l4 l5 <<EOF
$live
EOF
                    [ -n "$s2" ] && [ "$s2" = "$l2" ] || return 1
                    # Legacy usb:<port>:<vid>:<pid>:<devnum> or 4-field usb:<port>:<vid>:<pid>
                    if [ "$s3" = "$l3" ] && [ "$s4" = "$l4" ]; then
                        case "$s5" in
                            ''|*[!0-9]*) [ -z "$s5" ] && return 0 ;;
                            *) return 0 ;;
                        esac
                    fi
                    # Legacy usb:<port>:<devnum>:<vid>:<pid>
                    if [ "$s4" = "$l3" ] && [ "$s5" = "$l4" ]; then
                        case "$s3" in
                            ''|*[!0-9]*) ;;
                            *) return 0 ;;
                        esac
                    fi
                    ;;
            esac
            ;;
    esac
    return 1
}

find_at_port_in_slot() {
    local want_slot="$1" pref_port="${2:-}" want_card="${3:-}" cand="" cs="" csl="" ccid="" auth_p=""
    if [ -n "$pref_port" ] && [ -c "$pref_port" ]; then
        cs=$(resolve_port_sysfs "$pref_port" 2>/dev/null || true)
        csl=$(physical_slot_of "$cs" 2>/dev/null || true)
        ccid=$(physical_card_id_of "$cs" 2>/dev/null || true)
        if [ -n "$cs" ] && { [ -z "$want_slot" ] || [ "$csl" = "$want_slot" ]; } && card_ids_compatible "$want_card" "$ccid"; then
            printf '%s\n' "$pref_port"
            return 0
        fi
    fi
    [ -n "$want_slot" ] || return 1
    # Check card-scoped /etc/config/doanduy_at_pins.dat FIRST if live card in saved slot resolves
    if [ -n "$want_card" ] && command -v dd_card_pin_port >/dev/null 2>&1; then
        local _pin_c=""
        _pin_c=$(dd_card_pin_port "$want_card" "/etc/config/doanduy_at_pins.dat" 2>/dev/null || true)
        if [ -n "$_pin_c" ] && [ -c "$_pin_c" ]; then
            cs=$(resolve_port_sysfs "$_pin_c" 2>/dev/null || true)
            csl=$(physical_slot_of "$cs" 2>/dev/null || true)
            ccid=$(physical_card_id_of "$cs" 2>/dev/null || true)
            if [ -n "$cs" ] && [ "$csl" = "$want_slot" ] && card_ids_compatible "$want_card" "$ccid" && { ! command -v dd_port_allowed_for_usb >/dev/null 2>&1 || dd_port_allowed_for_usb "$_pin_c"; }; then
                if probe_at_tier "$_pin_c" "ok"; then
                    printf '%s\n' "$_pin_c"
                    return 0
                fi
            fi
        fi
    fi
    # Check /etc/custom_at_port (if not owned by another card), then probe_renew_port / /tmp mirror if in the saved slot
    local _cp_owner=""
    [ -r /etc/config/.custom_at_port_owner ] && _cp_owner=$(tr -d '\r\n' < /etc/config/.custom_at_port_owner 2>/dev/null || true)
    for auth_p in "$(tr -d '\r\n' < /etc/custom_at_port 2>/dev/null || true)" "$(probe_renew_port 2>/dev/null || true)" "$(tr -d '\r\n' < /tmp/custom_at_port 2>/dev/null || true)"; do
        [ -n "$auth_p" ] && [ -c "$auth_p" ] || continue
        if [ "$auth_p" = "$(tr -d '\r\n' < /etc/custom_at_port 2>/dev/null || true)" ] && [ -n "$_cp_owner" ] && [ -n "$want_card" ] && ! card_ids_compatible "$_cp_owner" "$want_card"; then
            continue
        fi
        cs=$(resolve_port_sysfs "$auth_p" 2>/dev/null || true)
        csl=$(physical_slot_of "$cs" 2>/dev/null || true)
        ccid=$(physical_card_id_of "$cs" 2>/dev/null || true)
        if [ -n "$cs" ] && [ "$csl" = "$want_slot" ] && card_ids_compatible "$want_card" "$ccid"; then
            if command -v dd_port_allowed_for_usb >/dev/null 2>&1 && [ -e "/sys/class/tty/${auth_p##*/}/device" ]; then
                dd_port_allowed_for_usb "$auth_p" || continue
            fi
            if probe_at_tier "$auth_p" "ok"; then
                printf '%s\n' "$auth_p"
                return 0
            fi
        fi
    done
    # Scan returning AT nodes strictly inside the saved physical slot (ttyUSB2 before ttyUSB3 for Quectel)
    for cand in /dev/wwan*at* /dev/mhi*AT* /dev/mhi*at* /dev/mhi_DUN /dev/mhi_DUN* /dev/ttyFMI* /dev/ttyUSB2 /dev/ttyUSB3 /dev/ttyUSB1 /dev/ttyUSB0 /dev/ttyUSB* /dev/ttyACM*; do
        [ -c "$cand" ] || continue
        [ "$cand" = "$pref_port" ] && continue
        cs=$(resolve_port_sysfs "$cand" 2>/dev/null || true)
        csl=$(physical_slot_of "$cs" 2>/dev/null || true)
        ccid=$(physical_card_id_of "$cs" 2>/dev/null || true)
        if [ -n "$cs" ] && [ "$csl" = "$want_slot" ] && card_ids_compatible "$want_card" "$ccid"; then
            if command -v dd_port_allowed_for_usb >/dev/null 2>&1 && [ -e "/sys/class/tty/${cand##*/}/device" ]; then
                dd_port_allowed_for_usb "$cand" || continue
            fi
            if probe_at_tier "$cand" "ok"; then
                printf '%s\n' "$cand"
                return 0
            fi
        fi
    done
    return 1
}

# Probe live physical card identity strictly IN THE SAVED PHYSICAL SLOT (returns empty if slot is empty/absent — NEVER touches another card's slot!)
probe_saved_slot_card_id() {
    local want_slot="$1" sys_root="${WWAN_SYSFS:-/sys}" sid="" node="" cid="" entry=""
    [ -n "$want_slot" ] || return 1
    case "$want_slot" in
        usb:*)
            sid="${want_slot#usb:}"
            if [ -e "${sys_root}/bus/usb/devices/${sid}" ]; then
                cid=$(physical_card_id_of "${sys_root}/bus/usb/devices/${sid}" 2>/dev/null || true)
                [ -n "$cid" ] && { printf '%s\n' "$cid"; return 0; }
            fi
            for entry in "${sys_root}/devices"/usb*/"${sid}" "${sys_root}/devices"/usb*/*/"${sid}" "${sys_root}/class/tty"/*/device "${sys_root}/class/net"/*/device; do
                [ -e "$entry" ] || continue
                if [ "$(physical_slot_of "$entry" 2>/dev/null || true)" = "$want_slot" ]; then
                    cid=$(physical_card_id_of "$entry" 2>/dev/null || true)
                    [ -n "$cid" ] && { printf '%s\n' "$cid"; return 0; }
                fi
            done
            ;;
        pci:*)
            sid="${want_slot#pci:}"
            if [ -e "${sys_root}/bus/pci/devices/${sid}" ]; then
                cid=$(physical_card_id_of "${sys_root}/bus/pci/devices/${sid}" 2>/dev/null || true)
                [ -n "$cid" ] && { printf '%s\n' "$cid"; return 0; }
            fi
            for entry in "${sys_root}/class/wwan"/*/device "${sys_root}/class/mhi_uci"/*/device "${sys_root}/class/net"/*/device; do
                [ -e "$entry" ] || continue
                if [ "$(physical_slot_of "$entry" 2>/dev/null || true)" = "$want_slot" ]; then
                    cid=$(physical_card_id_of "$entry" 2>/dev/null || true)
                    [ -n "$cid" ] && { printf '%s\n' "$cid"; return 0; }
                fi
            done
            ;;
    esac
    return 1
}

is_unpinned_uci_dev() {
    local v=""
    v=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
    [ -z "$v" ] || [ "$v" = "auto" ]
}

resolve_uci_pin_to_slot() {
    local pin="$1" sys_root="${WWAN_SYSFS:-/sys}" psys=""
    is_unpinned_uci_dev "$pin" && return 1
    case "$pin" in
        usb:*|pci:*)
            printf '%s\n' "$pin"
            return 0
            ;;
        /dev/*)
            psys=$(resolve_port_sysfs "$pin" 2>/dev/null || true)
            [ -n "$psys" ] && physical_slot_of "$psys" 2>/dev/null && return 0
            return 1
            ;;
        *)
            if [ -e "${sys_root}/class/net/${pin}/device" ]; then
                physical_slot_of "${sys_root}/class/net/${pin}/device" 2>/dev/null && return 0
            fi
            return 1
            ;;
    esac
}

# Committed-only network UCI reader (NEVER reads unapplied /tmp/.uci/network edits!)
_renew_net_uci() {
    local _op="$1" _key="${2:-}" _tx="" _rc=0 _tx_is_tmp=0
    # Parse committed UCI config purely with awk so pending /tmp/.uci/network deltas NEVER bleed in; fall back to uci CLI ONLY in fileless mock harnesses!
    _tx=$(mktemp /tmp/.renew_ucic.XXXXXX 2>/dev/null || true)
    _tx_is_tmp=0
    if [ -n "$_tx" ] && [ ! -L "$_tx" ] && [ -f "$_tx" ]; then
        if command -v doanduy_uci_read_committed >/dev/null 2>&1 && doanduy_uci_read_committed network "$_tx" >/dev/null 2>&1; then
            _tx_is_tmp=1
        else
            rm -f "$_tx" 2>/dev/null || true
            _tx="${DOANDUY_UCI_CFG_DIR:-/etc/config}/network"
        fi
    else
        _tx="${DOANDUY_UCI_CFG_DIR:-/etc/config}/network"
    fi
    if [ "$_tx_is_tmp" -eq 0 ] && [ ! -r "$_tx" ]; then
        if [ "$_op" = "show" ]; then
            uci -c "${DOANDUY_UCI_CFG_DIR:-/etc/config}" -t /tmp/.renew_nodelta.$$ -q show network 2>/dev/null
        else
            uci -c "${DOANDUY_UCI_CFG_DIR:-/etc/config}" -t /tmp/.renew_nodelta.$$ -q get "network.${_key}" 2>/dev/null
        fi
        return $?
    fi
    [ -r "$_tx" ] || { [ "$_tx_is_tmp" -eq 1 ] && rm -f "$_tx" 2>/dev/null || true; return 1; }
    awk -v op="$_op" -v key="$_key" '
    function unq(s,   n, c) {
        gsub(/^[ \t]+|[ \t]+$/, "", s)
        n = length(s)
        if (n >= 2) {
            c = substr(s, 1, 1)
            if ((c == "'"'"'" || c == "\"") && substr(s, n, 1) == c) s = substr(s, 2, n - 2)
        }
        return s
    }
    BEGIN { sec = ""; idx = 0; found = 0; is_list = 0; out_list = "" }
    {
        line = $0
        sub(/^[ \t]+/, "", line)
        if (line == "" || substr(line, 1, 1) == "#") next
        if (match(line, /^config[ \t]+/)) {
            rest = substr(line, RLENGTH + 1)
            if (match(rest, /^[^ \t]+/)) {
                stype = substr(rest, RSTART, RLENGTH)
                rest = substr(rest, RLENGTH + 1)
                sub(/^[ \t]+/, "", rest)
                if (match(rest, /^'\''[^'\'']*'\''|^"[^"]*"|^[^ \t#]+/)) {
                    sname = unq(substr(rest, RSTART, RLENGTH))
                } else {
                    sname = ""
                }
                if (sname == "") { sname = "cfg" sprintf("%02x%04x", ++idx, 0) }
                sec = sname
                secs[sec] = stype
                order[++nord] = sec
                if (op == "get" && key == sec) { print stype; found = 1; exit 0 }
            }
            next
        }
        if (sec != "" && match(line, /^(option|list)[ \t]+/)) {
            kind = substr(line, 1, RLENGTH - 1)
            gsub(/[ \t]+$/, "", kind)
            rest = substr(line, RLENGTH + 1)
            if (match(rest, /^'\''[^'\'']*'\''|^"[^"]*"|^[^ \t]+/)) {
                oname = unq(substr(rest, RSTART, RLENGTH))
                val = substr(rest, RSTART + RLENGTH)
                sub(/^[ \t]+/, "", val)
                if (substr(val, 1, 1) == "'"'"'") {
                    if (match(val, /^'"'"'[^'"'"']*'"'"'/)) val = substr(val, 2, RLENGTH - 2)
                    else val = unq(val)
                } else if (substr(val, 1, 1) == "\"") {
                    if (match(val, /^"([^"\\]|\\.)*"/)) val = substr(val, 2, RLENGTH - 2)
                    else val = unq(val)
                } else {
                    sub(/[ \t]+#.*$/, "", val)
                    val = unq(val)
                }
                k = sec "." oname
                if (kind == "list") {
                    if (!(k in vals)) vals[k] = val
                    else vals[k] = vals[k] " " val
                    list_k[k] = 1
                } else {
                    vals[k] = val
                    delete list_k[k]
                }
                if (!(k in key_seen)) { key_seen[k] = 1; sec_keys[sec, ++sec_nk[sec]] = oname }
            }
        }
    }
    END {
        if (op == "get") {
            if (key in vals) { print vals[key]; exit 0 }
            if (key in secs) { print secs[key]; exit 0 }
            exit 1
        }
        if (op == "show") {
            for (i = 1; i <= nord; i++) {
                s = order[i]
                printf "network.%s=%s\n", s, secs[s]
                for (j = 1; j <= sec_nk[s]; j++) {
                    o = sec_keys[s, j]; k = s "." o
                    printf "network.%s.%s='"'"'%s'"'"'\n", s, o, vals[k]
                }
            }
        }
    }' "$_tx" 2>/dev/null
    _rc=$?
    [ "$_tx" != "${DOANDUY_UCI_CFG_DIR:-/etc/config}/network" ] && rm -f "$_tx" 2>/dev/null || true
    return "$_rc"
}

_renew_write_tmp_safe() {
    local dst="$1" val="$2" dir="" tmp="" i=0
    dir=$(dirname "$dst")
    mkdir -p "$dir" 2>/dev/null || return 1
    [ ! -L "$dst" ] || rm -f "$dst" 2>/dev/null || return 1
    if command -v mktemp >/dev/null 2>&1; then
        tmp=$(umask 077 && mktemp "${dir}/.${dst##*/}.tmp.XXXXXX" 2>/dev/null || true)
    fi
    if [ -z "$tmp" ] || [ -L "$tmp" ] || [ ! -f "$tmp" ]; then
        [ -n "$tmp" ] && [ ! -L "$tmp" ] && rm -f "$tmp" 2>/dev/null || true
        tmp=""
        while [ "$i" -lt 8 ]; do
            i=$((i + 1))
            tmp="${dir}/.${dst##*/}.tmp.$$.${i}"
            if ( umask 077; set -C; : > "$tmp" ) 2>/dev/null && [ ! -L "$tmp" ] && [ -f "$tmp" ]; then
                break
            fi
            [ ! -L "$tmp" ] && rm -f "$tmp" 2>/dev/null || true
            tmp=""
        done
    fi
    [ -n "$tmp" ] && [ ! -L "$tmp" ] && [ -f "$tmp" ] || return 1
    printf '%s\n' "$val" > "$tmp" 2>/dev/null && mv -f "$tmp" "$dst" 2>/dev/null && return 0
    rm -f "$tmp" 2>/dev/null || true
    return 1
}

# Add P1 #4: Resolve unique explicitly pinned duydoan5g profile + physical slot when offline without live dialer metadata
resolve_unique_configured_pin_slot() {
    local ifaces="" cand="" u_dev="" p_slot="" match_cnt=0 match_slot=""
    ifaces=$(_renew_net_uci show | sed -n -e "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p" -e "s/^network\.\([A-Za-z0-9_-]*\)\.doanduy_wwan_profile='1'$/\1/p" | sort -u)
    for cand in $ifaces; do
        u_dev=$(_renew_net_uci get "${cand}.device" 2>/dev/null || true)
        [ -z "$u_dev" ] && u_dev=$(_renew_net_uci get "${cand}.ifname" 2>/dev/null || true)
        if ! is_unpinned_uci_dev "$u_dev"; then
            p_slot=$(resolve_uci_pin_to_slot "$u_dev" 2>/dev/null || true)
            if [ -n "$p_slot" ]; then
                match_cnt=$((match_cnt + 1))
                match_slot="$p_slot"
            fi
        fi
    done
    [ "$match_cnt" -eq 1 ] && [ -n "$match_slot" ] && { printf '%s\n' "$match_slot"; return 0; }
    return 1
}

# R8 Add P1 #1: 3-way physical-slot ownership check matching watchdog:
# Returns: 0 = same device / verified slot match, 2 = unresolved / re-enumerating (retain WWAN restore journal, NO up!), 1 = proven different device / rebind
_p3_profile_owns_slot() {
    local iface="$1" expected_slot="$2" require_live="${3:-0}" expected_card="${4:-}" sys_root="${WWAN_SYSFS:-/sys}"
    local _u_pr="" _u_mk="" _u_dev="" _pin_slot="" _live_l3="" _live_slot="" _other="" _ol3="" _oslot="" _odev="" _opslot="" _ifaces="" _has_verified_pin=0 _slot_cid="" _unresolved=0
    [ -n "$iface" ] || return 1
    _u_pr=$(_renew_net_uci get "${iface}.proto" 2>/dev/null || true)
    _u_mk=$(_renew_net_uci get "${iface}.doanduy_wwan_profile" 2>/dev/null || true)
    [ "$_u_pr" = "duydoan5g" ] || [ "$_u_mk" = "1" ] || return 1
    if [ -n "$expected_slot" ]; then
        _ifaces=$(_renew_net_uci show | sed -n -e "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p" -e "s/^network\.\([A-Za-z0-9_-]*\)\.doanduy_wwan_profile='1'$/\1/p" | sort -u)
        for _other in $_ifaces; do
            [ "$_other" = "$iface" ] && continue
            _ol3=$(ubus call "network.interface.${_other}" status </dev/null 2>/dev/null 3>&- 4>&- 5>&- 6>&- 8>&- | jsonfilter -e '@.l3_device' 2>/dev/null || true)
            [ -z "$_ol3" ] && _ol3=$(ubus call "network.interface.${_other}" status </dev/null 2>/dev/null 3>&- 4>&- 5>&- 6>&- 8>&- | jsonfilter -e '@.device' 2>/dev/null || true)
            if [ -n "$_ol3" ] && [ -e "${sys_root}/class/net/${_ol3}/device" ]; then
                _oslot=$(physical_slot_of "${sys_root}/class/net/${_ol3}/device" 2>/dev/null || true)
                if [ "$_oslot" = "$expected_slot" ]; then
                    [ "$require_live" = "1" ] && return 1 || _unresolved=1
                fi
            fi
            _odev=$(_renew_net_uci get "${_other}.device" 2>/dev/null || true)
            [ -z "$_odev" ] && _odev=$(_renew_net_uci get "${_other}.ifname" 2>/dev/null || true)
            if ! is_unpinned_uci_dev "$_odev"; then
                _opslot=$(resolve_uci_pin_to_slot "$_odev" 2>/dev/null || true)
                if [ "$_opslot" = "$expected_slot" ]; then
                    case "$_odev" in
                        usb:*|pci:*) return 1 ;;
                        *) [ "$require_live" = "1" ] && return 1 || _unresolved=1 ;;
                    esac
                fi
            fi
        done
    fi
    _u_dev=$(_renew_net_uci get "${iface}.device" 2>/dev/null || true)
    [ -z "$_u_dev" ] && _u_dev=$(_renew_net_uci get "${iface}.ifname" 2>/dev/null || true)
    if ! is_unpinned_uci_dev "$_u_dev" && [ -n "$expected_slot" ]; then
        case "$_u_dev" in
            usb:*|pci:*)
                _pin_slot=$(resolve_uci_pin_to_slot "$_u_dev" 2>/dev/null || true)
                [ -n "$_pin_slot" ] && [ "$_pin_slot" = "$expected_slot" ] || return 1
                _has_verified_pin=1
                ;;
            *)
                _pin_slot=$(resolve_uci_pin_to_slot "$_u_dev" 2>/dev/null || true)
                if [ -n "$_pin_slot" ]; then
                    if [ "$_pin_slot" = "$expected_slot" ]; then
                        _has_verified_pin=1
                    elif [ "$require_live" = "1" ]; then
                        return 1
                    else
                        # Endpoint name (/dev/* or netdev) temporarily resolved to another card during re-enumeration!
                        _unresolved=1
                    fi
                else
                    # Pinned /dev/* or netdev (e.g. wwan0, /dev/cdc-wdm0) temporarily absent during re-enumeration!
                    _unresolved=1
                fi
                ;;
        esac
    fi
    _live_l3=$(ubus call "network.interface.${iface}" status </dev/null 2>/dev/null 3>&- 4>&- 5>&- 6>&- 8>&- | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    [ -z "$_live_l3" ] && _live_l3=$(ubus call "network.interface.${iface}" status </dev/null 2>/dev/null 3>&- 4>&- 5>&- 6>&- 8>&- | jsonfilter -e '@.device' 2>/dev/null || true)
    if [ -n "$_live_l3" ]; then
        if [ -e "${sys_root}/class/net/${_live_l3}/device" ]; then
            _live_slot=$(physical_slot_of "${sys_root}/class/net/${_live_l3}/device" 2>/dev/null || true)
            if [ -n "$expected_slot" ]; then
                if [ -n "$_live_slot" ]; then
                    if [ "$_live_slot" != "$expected_slot" ]; then
                        if [ "$require_live" = "1" ]; then
                            return 1
                        else
                            _unresolved=1
                        fi
                    fi
                else
                    _unresolved=1
                fi
            fi
        else
            [ "$require_live" = "1" ] || _unresolved=1
        fi
    elif [ "$require_live" = "1" ] && [ "$_has_verified_pin" -ne 1 ]; then
        # Add P1 #4: Offline profile with NO live L3 device is accepted ONLY when explicitly pinned to expected_slot (NEVER auto/unpinned!)
        return 1
    fi
    if [ -n "$expected_slot" ] && [ "$require_live" != "1" ]; then
        _slot_cid=$(probe_saved_slot_card_id "$expected_slot" 2>/dev/null || true)
        if [ -n "$_slot_cid" ]; then
            if [ -n "$expected_card" ] && ! card_ids_compatible "$expected_card" "$_slot_cid"; then
                return 1
            fi
        else
            # Physical slot itself is absent / re-enumerating -> UNRESOLVED (2)
            return 2
        fi
    fi
    [ "$_unresolved" -eq 1 ] && return 2
    return 0
}

# Check usable IPv4/IPv6 address on bound interface according to configured PDP family (ipv4 / ipv6 / ipv4v6)
renew_check_iface_ip() {
    local iface="$1" fallback_dev="${2:-}" pdp="" want_v4=1 want_v6=1 st="" l3="" ip4="" ip6="" dev=""
    [ -n "$iface" ] || return 1
    pdp=$(uci -q get "network.${iface}.pdptype" 2>/dev/null | tr 'A-Z' 'a-z')
    case "$pdp" in
        ipv6) want_v4=0; want_v6=1 ;;
        ip|ipv4) want_v4=1; want_v6=0 ;;
        *) want_v4=1; want_v6=1 ;;
    esac
    if command -v ubus >/dev/null 2>&1; then
        st=$(ubus call "network.interface.${iface}" status </dev/null 2>/dev/null 4>&- 5>&- 6>&- 8>&- || true)
    elif command -v ifstatus >/dev/null 2>&1; then
        st=$(ifstatus "$iface" </dev/null 2>/dev/null 4>&- 5>&- 6>&- 8>&- || true)
    fi
    if [ -n "$st" ]; then
        l3=$(printf '%s' "$st" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -z "$l3" ] && l3=$(printf '%s' "$st" | jsonfilter -e '@.device' 2>/dev/null || true)
        if [ "$want_v4" -eq 1 ]; then
            ip4=$(printf '%s' "$st" | jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null || true)
        fi
        if [ "$want_v6" -eq 1 ]; then
            ip6=$(printf '%s' "$st" | jsonfilter -e '@["ipv6-address"][0].address' 2>/dev/null || true)
            [ -z "$ip6" ] && ip6=$(printf '%s' "$st" | jsonfilter -e '@["ipv6-prefix-assignment"][0].address' 2>/dev/null || true)
            case "$ip6" in fe80:*|FE80:*|::1) ip6="" ;; esac
        fi
    fi
    if [ "$want_v4" -eq 1 ] && [ -z "$ip4" ]; then
        for dev in "$l3" "$fallback_dev"; do
            [ -n "$dev" ] || continue
            ip4=$(ip -4 addr show "$dev" 2>/dev/null | grep -oE 'inet [0-9.]+' | head -1 | cut -d' ' -f2)
            [ -n "$ip4" ] && break
        done
    fi
    if [ "$want_v6" -eq 1 ] && [ -z "$ip6" ]; then
        for dev in "$l3" "$fallback_dev"; do
            [ -n "$dev" ] || continue
            ip6=$(ip -6 addr show dev "$dev" scope global 2>/dev/null | awk '/inet6 /{ sub(/\/.*/, "", $2); if ($2 !~ /^[Ff][Ee]80:/ && $2 != "::1") { print $2; exit } }')
            [ -n "$ip6" ] && break
        done
    fi
    if [ "$want_v4" -eq 1 ] && [ -n "$ip4" ]; then
        printf '%s' "$ip4"
        return 0
    fi
    if [ "$want_v6" -eq 1 ] && [ -n "$ip6" ]; then
        printf '%s' "$ip6"
        return 0
    fi
    return 1
}

bind_target_wwan_for_port() {
    local p="$1" psys="$2" sys_root="${WWAN_SYSFS:-/sys}" pslot="" pcard="" ifaces="" cand="" l3="" cslot="" match_cnt=0 pin_cand="" pin_cnt=0 u_dev="" p_slot=""
    BOUND_IFACE=""
    BOUND_IFNAME=""
    BOUND_SLOT=""
    BOUND_CARD_ID=""
    pslot=$(physical_slot_of "$psys" 2>/dev/null || true)
    pcard=$(physical_card_id_of "$psys" 2>/dev/null || true)
    BOUND_SLOT="$pslot"
    BOUND_CARD_ID="$pcard"
    ifaces=$(uci -q show network 2>/dev/null | sed -n -e "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p" -e "s/^network\.\([A-Za-z0-9_-]*\)\.doanduy_wwan_profile='1'$/\1/p" | sort -u)
    for cand in $ifaces; do
        l3=""; cslot=""; u_dev=""; p_slot=""
        l3=$(ubus call "network.interface.${cand}" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -z "$l3" ] && l3=$(ubus call "network.interface.${cand}" status 2>/dev/null | jsonfilter -e '@.device' 2>/dev/null || true)
        if [ -n "$l3" ] && [ -e "${sys_root}/class/net/${l3}/device" ]; then
            cslot=$(physical_slot_of "${sys_root}/class/net/${l3}/device" 2>/dev/null || true)
        fi
        if [ -n "$pslot" ] && [ -n "$cslot" ] && [ "$cslot" = "$pslot" ]; then
            BOUND_IFACE="$cand"
            BOUND_IFNAME="$l3"
            match_cnt=$((match_cnt + 1))
        fi
        # Add P1 #4: Also track unique, verified explicit UCI slot pins for offline modems needing renewal to restore data!
        if [ -n "$pslot" ]; then
            u_dev=$(uci -q get "network.${cand}.device" 2>/dev/null || true)
            [ -z "$u_dev" ] && u_dev=$(uci -q get "network.${cand}.ifname" 2>/dev/null || true)
            if ! is_unpinned_uci_dev "$u_dev"; then
                p_slot=$(resolve_uci_pin_to_slot "$u_dev" 2>/dev/null || true)
                if [ -n "$p_slot" ] && [ "$p_slot" = "$pslot" ]; then
                    pin_cand="$cand"
                    pin_cnt=$((pin_cnt + 1))
                fi
            fi
        fi
    done
    if [ "$match_cnt" -eq 1 ]; then
        return 0
    fi
    if [ "$match_cnt" -eq 0 ] && [ "$pin_cnt" -eq 1 ] && [ -n "$pin_cand" ]; then
        BOUND_IFACE="$pin_cand"
        BOUND_IFNAME=""
        return 0
    fi
    BOUND_IFACE=""
    BOUND_IFNAME=""
    return 1
}

renew_lock_is_free() {
    local lf="$1"
    [ -e "$lf" ] || return 0
    command -v flock >/dev/null 2>&1 || return 0
    ( { command exec 4>&- 8>&-; } 2>/dev/null || true; flock -x -n 6 2>/dev/null ) 6>>"$lf"
}

renew_slot_key() {
    local iface="$1" slot="${2:-}" raw=""
    raw="${slot:-iface_${iface}}"
    printf '%s' "$raw" | tr ':/' '__' | tr -cd 'A-Za-z0-9._-'
}

renew_no_live_proto_procs() {
    local iface="$1" ctrl_dev="${2:-}" l3_dev="${3:-}" proc_root="${WWAN_PROC_DIR:-/proc}" f="" pid="" cmd=""
    [ -d "$proc_root" ] || return 0
    for f in "${proc_root}"/[0-9]*/cmdline; do
        [ -r "$f" ] || continue
        pid="${f#${proc_root}/}"
        pid="${pid%/cmdline}"
        [ "$pid" = "$$" ] && continue
        cmd=$(tr '\000' ' ' < "$f" 2>/dev/null || true)
        [ -n "$cmd" ] || continue
        case "$cmd" in
            *duydoan5g_dialer.sh*|*/lib/netifd/proto/*|*umbim*|*uqmi*|*udhcpc*|*odhcp6c*)
                case " $cmd " in *" $iface "*) return 1 ;; esac
                [ -n "$ctrl_dev" ] && case " $cmd " in *" $ctrl_dev "*) return 1 ;; esac
                [ -n "$l3_dev" ] && case " $cmd " in *" $l3_dev "*) return 1 ;; esac
                ;;
        esac
    done
    return 0
}

renew_at_resp_is_ok() {
    printf '%s\n' "$1" | tr -d '\r' | awk '
        {
            line = $0
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
            if (line == "") next
            # Ignore unsolicited modem URCs (e.g. OK followed by +CEREG: 1) matching read_pcie_sms.lua:is_urc_line!
            if (line ~ /^\+(CEREG|CREG|CGREG|C5GREG|CNEMIU|CMTI|CDSI|CGEV|QIND|CTZV|CTZE|NITZ):/) next
            if (line == "RING" || line == "RDY" || line == "Call Ready" || line == "SMS Ready" || line == "+CFUN: 1" || line == "+CPIN: READY") next
            last = line
            if (line == "OK") ok_cnt++
            else if (line == "ERROR" || line ~ /^\+CM[ES] ERROR:/ || line == "NO CARRIER" || line == "COMMAND NOT SUPPORT") err_cnt++
        }
        END { exit (err_cnt == 0 && ok_cnt == 1 && last == "OK") ? 0 : 1 }
    '
}

renew_at_resp_is_err() {
    printf '%s\n' "$1" | tr -d '\r' | awk '
        {
            line = $0
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
            if (line == "") next
            if (line == "ERROR" || line ~ /^\+CM[ES] ERROR:/ || line == "NO CARRIER" || line == "COMMAND NOT SUPPORT") err_cnt++
        }
        END { exit (err_cnt > 0) ? 0 : 1 }
    '
}

renew_prepare_teardown_marker() {
    local iface="$1" st_pre="${2:-}"
    local run_dir="${WWAN_RUN_DIR:-/var/run}" tmp_dir="${WWAN_TMP_DIR:-/tmp}"
    local pre_up="" pre_pend="" pre_l3="" pre_dpid="" need=0
    if [ "$(uci -q get "network.${iface}.proto")" = "duydoan5g" ]; then
        pre_up=$(printf '%s' "$st_pre" | jsonfilter -e '@.up' 2>/dev/null || true)
        pre_pend=$(printf '%s' "$st_pre" | jsonfilter -e '@.pending' 2>/dev/null || true)
        pre_l3=$(printf '%s' "$st_pre" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        pre_dpid=$(cat "${run_dir}/duydoan5g_${iface}.pid" 2>/dev/null | tr -cd '0-9')
        if [ "$pre_up" != "false" ] || [ "$pre_pend" != "false" ] || \
           ! printf '%s' "$st_pre" | grep -qE '"up"[[:space:]]*:[[:space:]]*false([^"A-Za-z0-9_]|$)' || \
           ! printf '%s' "$st_pre" | grep -qE '"pending"[[:space:]]*:[[:space:]]*false([^"A-Za-z0-9_]|$)' || \
           [ -n "$pre_l3" ] || [ -f "${tmp_dir}/duydoan5g_dialing_${iface}" ] || { [ -n "$pre_dpid" ] && kill -0 "$pre_dpid" 2>/dev/null; }; then
            need=1
        fi
    fi
    rm -f "${run_dir}/duydoan5g_teardown_done_${iface}" 2>/dev/null || true
    printf '%s' "$need"
}

renew_wait_teardown() {
    local iface="$1" slot="${2:-}" max_wait="${3:-12}" ctrl_dev="${4:-}" l3_dev="${5:-}" need_td_marker="${6:-0}" w=0 st="" up="" pend="" ip4="" ip6="" l3c="" upt="" dpid="" upid="" clean_hits=0 need_hits=2
    local run_dir="${WWAN_RUN_DIR:-/var/run}" lock_dir="${WWAN_LOCK_DIR:-/var/lock}" tmp_dir="${WWAN_TMP_DIR:-/tmp}"
    [ "${SMS_TEARDOWN_SETTLE:-1}" = "0" ] && need_hits=1
    while [ "$w" -lt "$max_wait" ]; do
        st=$(ubus call "network.interface.${iface}" status </dev/null 2>/dev/null 4>&- 5>&- 6>&- 8>&- || true)
        up=""; pend=""; ip4=""; ip6=""; l3c=""; upt=""
        if [ -n "$st" ]; then
            up=$(printf '%s' "$st" | jsonfilter -e '@.up' 2>/dev/null || true)
            pend=$(printf '%s' "$st" | jsonfilter -e '@.pending' 2>/dev/null || true)
            ip4=$(printf '%s' "$st" | jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null || true)
            ip6=$(printf '%s' "$st" | jsonfilter -e '@["ipv6-address"][0].address' 2>/dev/null || true)
            l3c=$(printf '%s' "$st" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
            upt=$(printf '%s' "$st" | jsonfilter -e '@.uptime' 2>/dev/null || true)
        fi
        dpid=$(cat "${run_dir}/duydoan5g_${iface}.pid" 2>/dev/null | tr -cd '0-9')
        upid=$(cat "${run_dir}/duydoan5g_udhcpc_${iface}.pid" 2>/dev/null | tr -cd '0-9')
        if [ "$up" = "false" ] && [ "$pend" = "false" ] && [ -z "$ip4" ] && [ -z "$ip6" ] && [ -z "$l3c" ] && [ -z "$upt" ] && \
           { [ "$need_td_marker" != "1" ] || [ -f "${run_dir}/duydoan5g_teardown_done_${iface}" ]; } && \
           [ ! -f "${tmp_dir}/duydoan5g_dialing_${iface}" ] && \
           { [ -z "$dpid" ] || ! kill -0 "$dpid" 2>/dev/null; } && \
           { [ -z "$upid" ] || ! kill -0 "$upid" 2>/dev/null; } && \
           renew_no_live_proto_procs "$iface" "$ctrl_dev" "$l3_dev" && \
           renew_lock_is_free "${lock_dir}/duydoan5g_${iface}.lock" && \
           { [ -z "$slot" ] || renew_lock_is_free "${lock_dir}/duydoan5g-${slot}.lock"; }; then
            clean_hits=$((clean_hits + 1))
            [ "$clean_hits" -ge "$need_hits" ] && return 0
        else
            clean_hits=0
        fi
        sleep 1
        w=$((w + 1))
    done
    return 1
}

renew_iface_uci_enabled() {
    local _if="$1"
    [ -n "$_if" ] || return 1
    [ "$(_renew_net_uci get "${_if}.disabled")" != "1" ] && \
        [ "$(_renew_net_uci get "${_if}.auto")" != "0" ]
}

renew_iface_admin_enabled() {
    local _if="$1" _st=""
    [ -n "$_if" ] || return 1
    _st=$(ubus call "network.interface.${_if}" status 2>/dev/null || true)
    [ -n "$_st" ] && \
        renew_iface_uci_enabled "$_if" && \
        [ "$(printf '%s' "$_st" | jsonfilter -e '@.autostart' 2>/dev/null)" = "true" ]
}

SMS_RENEW_GUARD_LOCK="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_renew.lock"
SMS_RENEW_GRACE_FILE="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_renew.grace_until"
GUARD_LOCK_HELD=0
TTY_LEASE_BASE=""
TTY_LEASE_HELD=0
acquire_renew_guard_lock() {
    [ "$GUARD_LOCK_HELD" -eq 1 ] && return 0
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
    exec 4>>"$SMS_RENEW_GUARD_LOCK" || { log "❌ Không mở được khóa gia hạn ${SMS_RENEW_GUARD_LOCK}!"; exit 1; }
    if command -v flock >/dev/null 2>&1; then
        local _gl=0
        while ! flock -x -n 4 2>/dev/null; do
            _gl=$((_gl + 1))
            if [ "$_gl" -ge 10 ]; then
                log "⏳ Khóa gia hạn ${SMS_RENEW_GUARD_LOCK} đang được giữ bởi phiên khác!"
                exit 75
            fi
            sleep 1
        done
    fi
    GUARD_LOCK_HELD=1
    export _DOANDUY_RENEW_OWNER=1
    trap '{ command exec 3>&- 4>&-; } 2>/dev/null || true' EXIT
    trap 'exit 1' INT TERM
}

# Grok M4: Hold exclusive per-tty lease lock on FD 3 across blind sequence (PKG -> 4s -> Y -> 10s -> CFUN -> WWAN journal)
acquire_tty_lease_lock() {
    local p="${1:-$port}" base="" lf="" _tl=0
    [ -n "$p" ] && [ -c "$p" ] || return 0
    base=$(basename "$p")
    [ -n "$base" ] || return 0
    if [ "$TTY_LEASE_HELD" -eq 1 ] && [ "$TTY_LEASE_BASE" = "$base" ]; then
        return 0
    fi
    if [ "$TTY_LEASE_HELD" -eq 1 ]; then
        { command exec 3>&-; } 2>/dev/null || true
        TTY_LEASE_HELD=0
        TTY_LEASE_BASE=""
        unset _DOANDUY_TTY_LEASE_OWNED
    fi
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
    lf="${WWAN_LOCK_DIR:-/var/lock}/doanduy_tty_${base}.lock"
    { command exec 3>>"$lf"; } 2>/dev/null || { log "❌ Không mở được khóa cổng ${lf}!"; return 1; }
    if command -v flock >/dev/null 2>&1; then
        while ! flock -x -n 3 2>/dev/null; do
            _tl=$((_tl + 1))
            if [ "$_tl" -ge 10 ]; then
                { command exec 3>&-; } 2>/dev/null || true
                log "⏳ Cổng AT ${p} đang bị tiến trình khác khóa (${lf})!"
                return 75
            fi
            sleep 1
        done
    fi
    TTY_LEASE_BASE="$base"
    TTY_LEASE_HELD=1
    export _DOANDUY_TTY_LEASE_OWNED="$base"
    return 0
}

release_tty_lease_lock() {
    { command exec 3>&-; } 2>/dev/null || true
    TTY_LEASE_HELD=0
    TTY_LEASE_BASE=""
    unset _DOANDUY_TTY_LEASE_OWNED
}

run_phase3_radio_cycle() {
    local _p3_start_stage="${1:-pre_cfun4}"
    orig_bound_iface="$BOUND_IFACE"
    orig_bound_ifname="$BOUND_IFNAME"
    orig_bound_slot="$BOUND_SLOT"
    orig_bound_card_id="$BOUND_CARD_ID"
    target_iface="$orig_bound_iface"
    meta_ifname="$orig_bound_ifname"
    radio_status="pending"
    radio_message=""
    cfun_ack="skipped"
    cfun_ok="false"
    ip_recovered="false"
    ip_changed="false"
    pre_ip=""
    new_ip=""

    if [ -z "$orig_bound_iface" ]; then
        radio_status="skipped_unbound_iface"
        radio_message="SMS đã gửi thành công nhưng không xác định duy nhất interface WWAN gắn với card ${port} — bỏ qua bật tắt máy bay để tránh đụng nhầm card khác"
        set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$TX_ICCID" "$TX_EPOCH" "$radio_status" "$target_iface" "$cfun_ack" "$cfun_ok" "$ip_recovered" "$ip_changed" "$new_ip"
        if publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "$cfun_ok" "$cfun_ack" "$ip_recovered" "$ip_changed" "$pre_ip" "$radio_status" "$target_iface" "$radio_message" "$renew_pkg" "$renew_dest" "$target_hhmmss" "$new_ip"; then
            clear_radio_rec_state; save_state || true
        else
            radio_status="failed_publish"
        fi
        log "⚠️ [Pha 3/3] ${radio_message}"
        return 0
    fi
    # Helper: validate port sysfs + card identity (migrating legacy devnum USB IDs) + profile-to-slot ownership (resolving usb:/pci:/dev/netdev pins!)
    # Returns: 0 = valid, 2 = unresolved/re-enumerating (keep journal!), 1 = proven binding change
    _p3_binding_valid() {
        local _chk_sys="$1" _chk_slot="$2" _chk_cid="$3" _own_rc=0 _req_live=1
        [ "$_p3_start_stage" = "down_done" ] && _req_live=0
        if [ ! -c "$port" ] || [ -z "$_chk_sys" ] || [ -z "$_chk_slot" ]; then
            [ "$_req_live" -eq 0 ] && return 2
            return 1
        fi
        if [ "$_chk_sys" != "$port_sysfs" ]; then
            if [ "$_req_live" -eq 0 ] && [ -n "$orig_bound_slot" ] && [ "$_chk_slot" = "$orig_bound_slot" ] && { [ -z "$orig_bound_card_id" ] || card_ids_compatible "$orig_bound_card_id" "$_chk_cid"; }; then
                port_sysfs="$_chk_sys"
            else
                [ "$_req_live" -eq 0 ] && [ -z "$_chk_cid" ] && return 2
                return 1
            fi
        fi
        [ -z "$orig_bound_slot" ] || [ "$_chk_slot" = "$orig_bound_slot" ] || return 1
        if [ -n "$orig_bound_card_id" ]; then
            if [ -z "$_chk_cid" ]; then
                [ "$_req_live" -eq 0 ] && return 2
                return 1
            fi
            card_ids_compatible "$orig_bound_card_id" "$_chk_cid" || return 1
            if [ "$_chk_cid" != "$orig_bound_card_id" ] && [ -n "$_chk_cid" ]; then
                orig_bound_card_id="$_chk_cid"
                BOUND_CARD_ID="$_chk_cid"
                ST_RADIO_REC_CARD="$_chk_cid"
            fi
        fi
        bind_target_wwan_for_port "$port" "$_chk_sys" || true
        if [ "$BOUND_IFACE" = "$orig_bound_iface" ]; then
            _p3_profile_owns_slot "$orig_bound_iface" "$orig_bound_slot" "$_req_live" "$orig_bound_card_id" || _own_rc=$?
            return "$_own_rc"
        fi
        if [ "$_p3_start_stage" = "down_done" ] && [ -z "$BOUND_IFACE" ]; then
            _p3_profile_owns_slot "$orig_bound_iface" "$orig_bound_slot" 0 "$orig_bound_card_id" || _own_rc=$?
            return "$_own_rc"
        fi
        return 1
    }
    # Re-validate live card identity AND live interface-to-card binding IMMEDIATELY before ubus down!
    p3_port_sysfs=$(resolve_port_sysfs "$port" || true)
    p3_card_id=$(physical_card_id_of "$p3_port_sysfs" || true)
    p3_slot=$(physical_slot_of "$p3_port_sysfs" || true)
    _p3_bv_rc=0
    _p3_binding_valid "$p3_port_sysfs" "$p3_slot" "$p3_card_id" || _p3_bv_rc=$?
    if [ "$_p3_bv_rc" -eq 2 ]; then
        radio_status="waiting_reenumeration"
        cfun_ack="reenumerating"
        _p3_keep_rec="1"
        radio_message="Thiết bị hoặc pin WWAN của ${target_iface} đang tái liệt kê trước Pha 3 — giữ nhật ký phục hồi!"
        set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$TX_ICCID" "$TX_EPOCH" "$radio_status" "$target_iface" "$cfun_ack" "$cfun_ok" "$ip_recovered" "$ip_changed" "$new_ip"
        publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "$cfun_ok" "$cfun_ack" "$ip_recovered" "$ip_changed" "$pre_ip" "$radio_status" "$target_iface" "$radio_message" "$renew_pkg" "$renew_dest" "$target_hhmmss" "$new_ip" || true
        log "⏳ [Pha 3/3] ${radio_message}"
        return 0
    elif [ "$_p3_bv_rc" -ne 0 ]; then
        if [ "$_p3_start_stage" = "down_done" ] || [ "${ST_RADIO_REC_WWAN_RESTORE:-0}" = "1" ]; then
            # Interface was ALREADY downed in down_done -> NEVER discard WWAN restore obligation; hand off to up_pending restore!
            ST_RADIO_REC_STAGE="up_pending"
            ST_RADIO_REC_WWAN_RESTORE="1"
            ST_RADIO_REC_CFUN_ACK="identity_mismatch"
            ST_RADIO_REC_UP_REASON="aborted_binding_changed"
            save_state || true
            if _hook1_run_up_pending; then
                radio_status="${_rec_rstat:-aborted_binding_changed}"
                cfun_ack="${_up_cack:-identity_mismatch}"
                cfun_ok="false"
                ip_recovered="${_rec_ip_rec:-false}"
                new_ip="${_rec_got_ip:-}"
                radio_message="${_rec_rmsg:-Đã hoàn tất nghĩa vụ khôi phục WWAN sau khi thay đổi liên kết}"
            else
                _p3_keep_rec="1"
                radio_status="${_rec_rstat:-waiting_reenumeration}"
                cfun_ack="${_up_cack:-identity_mismatch}"
                radio_message="${_rec_rmsg:-Giữ nhật ký phục hồi WWAN sau thay đổi liên kết}"
            fi
            return 0
        fi
        radio_status="aborted_binding_changed"
        cfun_ack="identity_mismatch"
        radio_message="Liên kết vật lý hoặc profile WWAN của ${port} thay đổi trước Pha 3 (${orig_bound_iface} -> ${BOUND_IFACE:-none}) — hủy hạ mạng và CFUN!"
        set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$TX_ICCID" "$TX_EPOCH" "$radio_status" "$target_iface" "$cfun_ack" "$cfun_ok" "$ip_recovered" "$ip_changed" "$new_ip"
        if publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "$cfun_ok" "$cfun_ack" "$ip_recovered" "$ip_changed" "$pre_ip" "$radio_status" "$target_iface" "$radio_message" "$renew_pkg" "$renew_dest" "$target_hhmmss" "$new_ip"; then
            clear_radio_rec_state; save_state || true
        else
            radio_status="failed_publish"
        fi
        log "🔒 [Pha 3/3] ${radio_message}"
        return 0
    fi
    st_p3=$(ubus call "network.interface.${target_iface}" status 2>/dev/null || true)
    # Add P1 #4: Honor journaled proto_enabled state (0 = administratively disabled before Phase 3 -> never bounce!)
    _p3_admin_ok=0
    if [ "$_p3_start_stage" = "down_done" ]; then
        if [ "${ST_RADIO_REC_PROTO_ENABLED:-1}" != "0" ] && renew_iface_uci_enabled "$target_iface"; then
            _p3_admin_ok=1
        fi
    else
        if [ "${ST_RADIO_REC_PROTO_ENABLED:-1}" != "0" ] && renew_iface_admin_enabled "$target_iface"; then
            _p3_admin_ok=1
        fi
    fi
    if [ "$_p3_admin_ok" -ne 1 ]; then
        radio_status="skipped_disabled_iface"
        cfun_ack="skipped"
        radio_message="Interface ${target_iface} đang bị tắt quản trị (proto_enabled=${ST_RADIO_REC_PROTO_ENABLED:-0}, disabled/auto=0/autostart!=true) — giữ nguyên không bật lại"
        set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$TX_ICCID" "$TX_EPOCH" "$radio_status" "$target_iface" "$cfun_ack" "$cfun_ok" "$ip_recovered" "$ip_changed" "$new_ip"
        if publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "$cfun_ok" "$cfun_ack" "$ip_recovered" "$ip_changed" "$pre_ip" "$radio_status" "$target_iface" "$radio_message" "$renew_pkg" "$renew_dest" "$target_hhmmss" "$new_ip"; then
            clear_radio_rec_state; save_state || true
        else
            radio_status="failed_publish"
        fi
        log "ℹ️ [Pha 3/3] ${radio_message}"
        return 0
    fi
    p3_l3=$(printf '%s' "$st_p3" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    pre_ip=$(renew_check_iface_ip "$target_iface" "$meta_ifname" || true)
    p3_ctrl=$(read_meta_val "/tmp/duydoan5g_modem_meta_${target_iface}" META_CTRL_DEV)
    p3_slot_key=$(renew_slot_key "$target_iface" "$orig_bound_slot")
    p3_lock_dir="${WWAN_LOCK_DIR:-/var/lock}"
    p3_rec_lock="${p3_lock_dir}/duydoan5g_recovery_${p3_slot_key}.lock"
    p3_slot_lock="${p3_lock_dir}/duydoan5g-${orig_bound_slot}.lock"
    p3_res_file="/tmp/.renew_p3_res.$$"
    rm -f "$p3_res_file" 2>/dev/null || true
    # Keep recovery stage at pre_cfun4 (or down_done if resuming) BEFORE ubus down — NEVER mark cfun4_pending until right before AT+CFUN=4 with verified IMEI!
    ST_RADIO_REC_IFACE="$target_iface"
    ST_RADIO_REC_SLOT="$orig_bound_slot"
    ST_RADIO_REC_CARD="$orig_bound_card_id"
    ST_RADIO_REC_PORT="$port"
    ST_RADIO_REC_TS="$(date +%s 2>/dev/null || echo 0)"
    ST_RADIO_REC_ICCID="$TX_ICCID"
    ST_RADIO_REC_IMEI="$BOUND_IMEI"
    ST_RADIO_REC_NOT_BEFORE="0"
    ST_RADIO_REC_NOT_BEFORE_MONO_MS="0"
    ST_RADIO_REC_STAGE="$_p3_start_stage"
    ST_RADIO_REC_CFUN_ACK=""
    ST_RADIO_REC_UP_REASON=""
    ST_RADIO_REC_PROTO_ENABLED="${ST_RADIO_REC_PROTO_ENABLED:-1}"
    [ "$_p3_start_stage" = "down_done" ] && ST_RADIO_REC_WWAN_RESTORE="1"
    if ! save_state; then
        radio_status="failed_state_persist"
        cfun_ack="skipped"
        radio_message="Không thể lưu trạng thái phục hồi radio trước khi hạ ${target_iface} — hủy an toàn!"
        log "❌ [Pha 3/3] ${radio_message}"
        return 0
    fi
    printf '%d\n' "$(( $(date +%s 2>/dev/null || echo 0) + 45 ))" > "$SMS_RENEW_GRACE_FILE" 2>/dev/null || true
    log "✈️ [Pha 3/3] Bật tắt chế độ máy bay (AT+CFUN=4 → 1) & khởi động lại card WWAN (${target_iface}, slot=${orig_bound_slot:-unknown}, pre_ip=${pre_ip:-none})..."

    # Hold shared per-slot recovery lock FD 5 FIRST, then revalidate live binding & intent INSIDE the lock before ubus down!
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            _rl=0
            while ! flock -x -n 5 2>/dev/null; do
                _rl=$((_rl + 1))
                if [ "$_rl" -ge 10 ]; then
                    _rl_keep=0
                    { [ "$_p3_start_stage" = "down_done" ] || [ "${ST_RADIO_REC_WWAN_RESTORE:-0}" = "1" ]; } && _rl_keep=1
                    printf 'failed_recovery_lock|lock_busy|false|false|false||%s|Không lấy được khóa phục hồi khe %s\n' "$_rl_keep" "$p3_slot_key" > "$p3_res_file"
                    exit 0
                fi
                sleep 1
            done
        fi
        _lk_sys=$(resolve_port_sysfs "$port" || true)
        _lk_cid=$(physical_card_id_of "$_lk_sys" || true)
        _lk_slot=$(physical_slot_of "$_lk_sys" || true)
        _lk_bv_rc=0
        _p3_binding_valid "$_lk_sys" "$_lk_slot" "$_lk_cid" || _lk_bv_rc=$?
        if [ "$_lk_bv_rc" -eq 2 ]; then
            printf 'waiting_reenumeration|reenumerating|false|false|false||1|Thiết bị hoặc pin WWAN đang tái liệt kê trong khóa phục hồi — giữ nhật ký!\n' > "$p3_res_file"
            exit 0
        elif [ "$_lk_bv_rc" -ne 0 ]; then
            if [ "$_p3_start_stage" = "down_done" ] || [ "${ST_RADIO_REC_WWAN_RESTORE:-0}" = "1" ]; then
                printf 'aborted_binding_changed|identity_mismatch|false|false|false||1|Liên kết vật lý hoặc profile WWAN thay đổi ở down_done (%s -> %s) — giữ nghĩa vụ khôi phục!\n' "$orig_bound_iface" "${BOUND_IFACE:-none}" > "$p3_res_file"
            else
                printf 'aborted_binding_changed|identity_mismatch|false|false|false||0|Liên kết vật lý hoặc profile WWAN thay đổi trong khóa phục hồi (%s -> %s) — hủy hạ mạng!\n' "$orig_bound_iface" "${BOUND_IFACE:-none}" > "$p3_res_file"
            fi
            exit 0
        fi
        _lk_st=$(ubus call "network.interface.${target_iface}" status </dev/null 2>/dev/null 4>&- 5>&- || true)
        if [ "$_p3_start_stage" = "down_done" ]; then
            if ! renew_iface_uci_enabled "$target_iface"; then
                printf 'skipped_disabled_iface|skipped|false|false|false||0|Interface %s vừa bị tắt trong UCI trước khi hạ mạng — giữ nguyên!\n' "$target_iface" > "$p3_res_file"
                exit 0
            fi
        else
            if ! renew_iface_admin_enabled "$target_iface"; then
                printf 'skipped_disabled_iface|skipped|false|false|false||0|Interface %s vừa bị tắt quản trị trước khi hạ mạng — giữ nguyên!\n' "$target_iface" > "$p3_res_file"
                exit 0
            fi
        fi
        p3_need_td=$(renew_prepare_teardown_marker "$target_iface" "$_lk_st")
        # Persist down_done + WWAN_RESTORE=1 DURABLY IMMEDIATELY BEFORE calling ubus down (so crash during/right after ubus down ALWAYS knows WE caused autostart=false!)
        ST_RADIO_REC_STAGE="down_done"
        ST_RADIO_REC_WWAN_RESTORE="1"
        if ! save_state; then
            printf 'failed_state_persist|skipped|false|false|false||0|Không thể lưu cờ down_done trước khi hạ %s — hủy an toàn!\n' "$target_iface" > "$p3_res_file"
            exit 0
        fi
        down_ok=0
        if command -v ubus >/dev/null 2>&1; then
            ubus call "network.interface.${target_iface}" down </dev/null >/dev/null 2>&1 4>&- 5>&- && down_ok=1
        fi
        if [ "$down_ok" -eq 0 ] && command -v ifdown >/dev/null 2>&1; then
            ifdown "$target_iface" </dev/null >/dev/null 2>&1 4>&- 5>&- && down_ok=1
        fi
        if [ "$down_ok" -ne 1 ]; then
            _fd_keep=0
            { [ "$_p3_start_stage" = "down_done" ] || [ "${ST_RADIO_REC_WWAN_RESTORE:-0}" = "1" ]; } && _fd_keep=1
            printf 'failed_down|skipped|false|false|false||%s|Không hạ được interface %s — hủy AT+CFUN\n' "$_fd_keep" "$target_iface" > "$p3_res_file"
            exit 0
        fi
        # Helper for durable emergency restore when teardown or slot-lock fails AFTER ubus down succeeded!
        _p3_emergency_restore() {
            local _er_reason="$1" _er_ack="$2" _er_msg="$3" _er_up=0 _er_own=0
            _p3_profile_owns_slot "$target_iface" "$orig_bound_slot" 0 "$orig_bound_card_id" || _er_own=$?
            if [ "$_er_own" -eq 2 ]; then
                ST_RADIO_REC_STAGE="up_pending"
                ST_RADIO_REC_CFUN_ACK="$_er_ack"
                ST_RADIO_REC_UP_REASON="waiting_reenumeration"
                save_state || true
                printf 'waiting_reenumeration|%s|false|false|false||1|%s (đang chờ thiết bị tái liệt kê để bật lại %s)\n' "$_er_ack" "$_er_msg" "$target_iface" > "$p3_res_file"
                exit 0
            elif [ "$_er_own" -eq 0 ] && renew_iface_uci_enabled "$target_iface"; then
                ST_RADIO_REC_STAGE="up_pending"
                ST_RADIO_REC_CFUN_ACK="$_er_ack"
                ST_RADIO_REC_UP_REASON="$_er_reason"
                save_state || true
                if command -v ubus >/dev/null 2>&1; then
                    ubus call "network.interface.${target_iface}" up </dev/null >/dev/null 2>&1 4>&- 5>&- && _er_up=1
                fi
                if [ "$_er_up" -eq 0 ] && command -v ifup >/dev/null 2>&1; then
                    ifup "$target_iface" </dev/null >/dev/null 2>&1 4>&- 5>&- && _er_up=1
                fi
                if [ "$_er_up" -ne 1 ]; then
                    printf 'failed_up|%s|false|false|false||1|%s (khôi phục ubus up bị từ chối — giữ cờ up_pending để thử lại)\n' "$_er_ack" "$_er_msg" > "$p3_res_file"
                    exit 0
                fi
            fi
            printf '%s|%s|false|false|false||0|%s\n' "$_er_reason" "$_er_ack" "$_er_msg" > "$p3_res_file"
            exit 0
        }
        if ! renew_wait_teardown "$target_iface" "$orig_bound_slot" "${SMS_TEARDOWN_WAIT:-12}" "$p3_ctrl" "${p3_l3:-$meta_ifname}" "$p3_need_td"; then
            _p3_emergency_restore "failed_teardown_timeout" "skipped" "Teardown ${target_iface} quá hạn (dialer/proto/slot lock còn giữ) — hủy AT+CFUN"
        fi
        if [ -n "$orig_bound_slot" ] && command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$p3_slot_lock"; } 2>/dev/null || _p3_emergency_restore "failed_slot_lock" "lock_busy" "Không mở được khóa khe ${orig_bound_slot}"
            if ! flock -x -n 6 2>/dev/null; then
                { command exec 6>&-; } 2>/dev/null || true
                _p3_emergency_restore "failed_slot_lock" "lock_busy" "Khóa khe ${orig_bound_slot} bị tiến trình khác chiếm sau teardown — hủy AT+CFUN"
            fi
        fi

        cfun_rc=0
        _cfun_def_lk="${WWAN_LOCK_DIR:-${WD_LOCK_DIR:-/var/lock}}/modem_at.lock"
        _cfun_at_lk="$_cfun_def_lk"
        if command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
            if [ -n "${orig_bound_slot:-}" ]; then
                _cfun_at_lk=$(dd_at_lock_file_for_port "$orig_bound_slot")
            fi
            if [ "$_cfun_at_lk" = "$_cfun_def_lk" ] && [ -n "${port:-}" ]; then
                _cfun_at_lk=$(dd_at_lock_file_for_port "$port")
            fi
        fi
        mkdir -p "$(dirname "$_cfun_at_lk")" 2>/dev/null || true
        (
            { command exec 4>&- 5>&- 6>&-; } 2>/dev/null || true
            if command -v flock >/dev/null 2>&1; then
                _lf=0
                while ! flock -x -n 9 2>/dev/null; do
                    _lf=$((_lf + 1))
                    [ "$_lf" -ge 10 ] && exit 75
                    sleep 1
                done
            fi
            export _MODEM_AT_LOCKED=1
            _chk4_sys=$(resolve_port_sysfs "$port" || true)
            _chk4_slot=$(physical_slot_of "$_chk4_sys" || true)
            if [ ! -c "$port" ] || [ -z "$_chk4_sys" ] || { [ -n "$orig_bound_slot" ] && [ "$_chk4_slot" != "$orig_bound_slot" ]; }; then
                _rp4=$(find_at_port_in_slot "$orig_bound_slot" "$port" "$orig_bound_card_id" || true)
                if [ -n "$_rp4" ]; then
                    port="$_rp4"
                    _chk4_sys=$(resolve_port_sysfs "$port" || true)
                    port_sysfs="$_chk4_sys"
                    ST_RADIO_REC_PORT="$port"
                elif [ ! -c "$port" ] || [ -z "$_chk4_sys" ] || { [ -n "$orig_bound_slot" ] && [ "$_chk4_slot" != "$orig_bound_slot" ]; }; then
                    exit 72
                fi
            fi
            _chk4_cid=$(physical_card_id_of "$_chk4_sys" || true)
            [ -n "$_chk4_sys" ] || exit 72
            card_ids_compatible "$orig_bound_card_id" "$_chk4_cid" || exit 79
            [ "$_chk4_sys" = "$port_sysfs" ] || port_sysfs="$_chk4_sys"
            if [ -n "$_chk4_cid" ] && [ "$_chk4_cid" != "$orig_bound_card_id" ]; then
                orig_bound_card_id="$_chk4_cid"
                ST_RADIO_REC_CARD="$_chk4_cid"
            fi
            [ -x /usr/bin/read_pcie_sms.lua ] || exit 76
            # On PCIe (same BDF/vendor/device on identical model swap), REQUIRE a verified 15-digit IMEI AND persist it BEFORE entering CFUN=4!
            # Invoke read_pcie_sms.lua directly with --at-timeout (NO BusyBox timeout!) keeping FD 9 solely on the leaf I/O process!
            if [ -z "$BOUND_IMEI" ]; then
                case "$orig_bound_card_id" in
                    pci:*)
                        _retry_im=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 4000 --expect-sysfs "$port_sysfs" --at "AT+CGSN" ) 2>/dev/null | grep -oE '[0-9]{15}' | head -n 1 || true)
                        [ -n "$_retry_im" ] && BOUND_IMEI="$_retry_im"
                        [ -n "$BOUND_IMEI" ] || exit 79
                        ;;
                esac
            fi
            # Persist explicit cfun4_pending + verified IMEI/port/card DURABLY RIGHT BEFORE sending AT+CFUN=4 (pre-CFUN failure exits 76)!
            ST_RADIO_REC_IMEI="$BOUND_IMEI"
            ST_RADIO_REC_PORT="$port"
            ST_RADIO_REC_CARD="$orig_bound_card_id"
            ST_RADIO_REC_STAGE="cfun4_pending"
            ST_RADIO_REC_CFUN_ACK="pending"
            ST_RADIO_REC_OBSERVED=""
            ST_RADIO_REC_UP_REASON=""
            ST_RADIO_REC_TS="$(date +%s 2>/dev/null || echo 0)"
            save_state || exit 76
            _id4_args=""
            [ -n "$BOUND_IMEI" ] && _id4_args="--expect-imei $BOUND_IMEI"
            [ -n "$TX_ICCID" ] && _id4_args="${_id4_args} --expect-iccid ${TX_ICCID}"
            cf4_rc=0
            cf4_ambig=0
            # shellcheck disable=SC2086
            cf4_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 4000 --expect-sysfs "$port_sysfs" $_id4_args --at "AT+CFUN=4" ) 2>/dev/null ) || cf4_rc=$?
            [ "$cf4_rc" -eq 77 ] || [ "$cf4_rc" -eq 79 ] && exit 79
            [ "$cf4_rc" -eq 72 ] && exit 72
            if [ "$cf4_rc" -eq 0 ] && renew_at_resp_is_ok "$cf4_out"; then
                ST_RADIO_REC_STAGE="cfun4_ack"
                ST_RADIO_REC_CFUN_ACK="cfun4_ack"
                # NEVER abort before AT+CFUN=1 if saving cfun4_ack fails once! Durable cfun4_pending is already on disk — proceed to restore radio!
                save_state || true
            elif [ "$cf4_rc" -eq 3 ]; then
                exit 71
            else
                cf4_ambig=1
            fi
            sleep "${SMS_CFUN_GAP:-2}"
            _chk1_sys=$(resolve_port_sysfs "$port" || true)
            _chk1_slot=$(physical_slot_of "$_chk1_sys" || true)
            # If AT node vanished OR old path now points to another slot while saved slot re-enumerates, re-resolve within saved slot; absent -> 72 (NEVER 79)!
            if [ ! -c "$port" ] || [ -z "$_chk1_sys" ] || { [ -n "$orig_bound_slot" ] && [ "$_chk1_slot" != "$orig_bound_slot" ]; }; then
                _rp1=$(find_at_port_in_slot "$orig_bound_slot" "$port" "$orig_bound_card_id" || true)
                if [ -n "$_rp1" ]; then
                    port="$_rp1"
                    _chk1_sys=$(resolve_port_sysfs "$port" || true)
                    port_sysfs="$_chk1_sys"
                    ST_RADIO_REC_PORT="$port"
                    save_state || true
                else
                    exit 72
                fi
            fi
            _chk1_cid=$(physical_card_id_of "$_chk1_sys" || true)
            [ -n "$_chk1_sys" ] || exit 72
            card_ids_compatible "$orig_bound_card_id" "$_chk1_cid" || exit 79
            [ "$_chk1_sys" = "$port_sysfs" ] || port_sysfs="$_chk1_sys"
            _id1_args=""
            [ -n "$BOUND_IMEI" ] && _id1_args="--expect-imei $BOUND_IMEI"
            # Add P1 #2: Persist + fsync distinct cfun1_pending stage RIGHT BEFORE normal AT+CFUN=1!
            # Persist failure -> do NOT run normal AT+CFUN=1; only execute emergency AT+CFUN=1 (marked AMBIGUOUS_RESTORED) if CFUN=4 was already sent!
            ST_RADIO_REC_STAGE="cfun1_pending"
            ST_RADIO_REC_PORT="$port"
            if ! save_state; then
                _em1_rc=0
                _em1_out=""
                # shellcheck disable=SC2086
                _em1_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 4000 --expect-sysfs "$port_sysfs" $_id1_args --at "AT+CFUN=1" ) 2>/dev/null ) || _em1_rc=$?
                [ "$_em1_rc" -eq 79 ] && exit 79
                if [ "$_em1_rc" -eq 0 ] && renew_at_resp_is_ok "$_em1_out"; then
                    ST_RADIO_REC_STAGE="AMBIGUOUS_RESTORED"
                    ST_RADIO_REC_CFUN_ACK="ambiguous_restored"
                    ST_RADIO_REC_UP_REASON="ambiguous_restored"
                    save_state || true
                    exit 73
                fi
                exit 72
            fi
            cf1_rc=0
            # shellcheck disable=SC2086
            cf1_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 4000 --expect-sysfs "$port_sysfs" $_id1_args --at "AT+CFUN=1" ) 2>/dev/null ) || cf1_rc=$?
            [ "$cf1_rc" -eq 79 ] && exit 79
            if [ "$cf1_rc" -ne 0 ] || ! renew_at_resp_is_ok "$cf1_out"; then
                exit 72
            fi
            # Persist up_pending IMMEDIATELY AFTER verified AT+CFUN=1 OK so any later crash NEVER replays CFUN=4!
            ST_RADIO_REC_STAGE="up_pending"
            if [ "$cf4_ambig" -eq 1 ]; then
                ST_RADIO_REC_CFUN_ACK="cfun4_ambiguous_cfun1_ok"
                ST_RADIO_REC_UP_REASON="cfun4_ambiguous_recovered"
                save_state || true
                exit 74
            fi
            ST_RADIO_REC_CFUN_ACK="both_ok"
            ST_RADIO_REC_UP_REASON="cfun_ok"
            save_state || true
            exit 0
        ) 9>"$_cfun_at_lk" || cfun_rc=$?

        # Reload durable on-disk stage to enforce invariant: NEVER erase cfun4_pending/cfun4_ack/cfun1_pending unless AT+CFUN=1 was verified (0/74) or CFUN=4 was explicitly rejected (71)!
        load_state
        _disk_cfun_active=0
        if [ "$ST_RADIO_REC_STAGE" = "cfun4_pending" ] || [ "$ST_RADIO_REC_STAGE" = "cfun4_ack" ] || [ "$ST_RADIO_REC_STAGE" = "cfun1_pending" ]; then
            _disk_cfun_active=1
        fi
        _cfun_ack="both_ok"
        _r_status="pending"
        _r_msg=""
        _keep_rec=0
        case "$cfun_rc" in
            0)
                _cfun_ack="both_ok"
                if [ "$_disk_cfun_active" -eq 1 ]; then
                    ST_RADIO_REC_STAGE="up_pending"
                    ST_RADIO_REC_CFUN_ACK="both_ok"
                    ST_RADIO_REC_UP_REASON="cfun_ok"
                    save_state || true
                fi
                sleep "${SMS_POST_CFUN_DELAY:-3}"
                ;;
            73)
                _cfun_ack="ambiguous_restored"
                _r_status="ambiguous_restored"
                _r_msg="Lưu cfun1_pending thất bại trước AT+CFUN=1 nhưng khôi phục khẩn cấp AT+CFUN=1 OK (AMBIGUOUS_RESTORED, không lặp CFUN=4, rc=73)"
                sleep "${SMS_POST_CFUN_DELAY:-3}"
                ;;
            74)
                _cfun_ack="cfun4_ambiguous_cfun1_ok"
                _r_status="cfun4_ambiguous_recovered"
                _r_msg="AT+CFUN=4 không nhận đủ OK (timeout/mơ hồ) nhưng đã buộc gửi AT+CFUN=1 OK để tránh kẹt chế độ máy bay (rc=74)"
                if [ "$_disk_cfun_active" -eq 1 ]; then
                    ST_RADIO_REC_STAGE="up_pending"
                    ST_RADIO_REC_CFUN_ACK="cfun4_ambiguous_cfun1_ok"
                    ST_RADIO_REC_UP_REASON="cfun4_ambiguous_recovered"
                    save_state || true
                fi
                sleep "${SMS_POST_CFUN_DELAY:-3}"
                ;;
            79)
                _cfun_ack="identity_mismatch"
                _r_status="aborted_identity_mismatch"
                _r_msg="Thiết bị đổi danh tính hoặc thiếu IMEI PCIe ngay trong khóa AT (rc=79) — hủy CFUN"
                ;;
            75)
                _cfun_ack="lock_busy"
                _r_status="failed_cfun_lock"
                _r_msg="Không lấy được khóa AT để gửi CFUN 4/1 (rc=75)"
                ;;
            76)
                _cfun_ack="pre_cfun_state_error"
                _r_status="failed_state_persist"
                _r_msg="Lỗi ghi trạng thái hoặc thiếu engine trước khi gửi AT+CFUN=4 (rc=76) — radio giữ nguyên"
                ;;
            71)
                _cfun_ack="cfun4_failed"
                _r_status="cfun4_failed"
                _r_msg="Modem từ chối AT+CFUN=4 (ERROR rõ ràng, không vào chế độ máy bay, rc=71)"
                ;;
            72)
                _cfun_ack="cfun1_failed"
                _r_status="cfun1_failed"
                _r_msg="Cổng AT vắng mặt hoặc modem chưa xác nhận OK cho AT+CFUN=1 (rc=72) — giữ cờ phục hồi"
                _keep_rec=1
                ;;
            *)
                if [ "$_disk_cfun_active" -eq 1 ]; then
                    _cfun_ack="cfun1_failed"
                    _r_status="cfun1_failed"
                    _r_msg="Lỗi bất ngờ sau khi AT+CFUN=4 có thể đã tới modem (rc=${cfun_rc}, stage=${ST_RADIO_REC_STAGE}) — giữ cờ phục hồi chờ xác minh AT+CFUN=1"
                    _keep_rec=1
                else
                    _cfun_ack="cfun_error"
                    _r_status="cfun_failed"
                    _r_msg="Lỗi thực thi AT+CFUN=4/1 (rc=${cfun_rc})"
                fi
                ;;
        esac

        { command exec 6>&-; } 2>/dev/null || true
        up_ok=0
        _ip_rec="false"
        _got_ip=""
        if [ "$_keep_rec" -eq 1 ] || [ "$cfun_rc" -eq 72 ]; then
            # Keep radio recovery active (cfun4_pending/cfun4_ack/cfun1_pending) so next tick restores AT+CFUN=1 BEFORE bringing up WWAN!
            up_ok=0
        else
            _p3_own_rc=0
            _p3_profile_owns_slot "$target_iface" "$orig_bound_slot" 0 "$orig_bound_card_id" || _p3_own_rc=$?
            if [ "$_p3_own_rc" -eq 2 ]; then
                # R8 Add P1 #1: Re-enumerating / unresolved pin -> retain WWAN restore journal, NEVER call up, NEVER clear journal!
                up_ok=0
                _keep_rec=1
                _r_status="waiting_reenumeration"
                _r_msg="Thiết bị WWAN hoặc khe ${orig_bound_slot:-unknown} đang tái liệt kê (chưa giải quyết) — giữ nhật ký phục hồi để bật lại ${target_iface}"
                ST_RADIO_REC_STAGE="up_pending"
                ST_RADIO_REC_WWAN_RESTORE="1"
                ST_RADIO_REC_CFUN_ACK="$_cfun_ack"
                ST_RADIO_REC_UP_REASON="waiting_reenumeration"
                save_state || true
            elif [ "$_p3_own_rc" -ne 0 ]; then
                up_ok=1
                _r_status="aborted_binding_changed"
                _r_msg="Profile ${target_iface} đã được gán sang thiết bị khác trước khi bật lại — bỏ qua ubus up để tránh đụng nhầm card!"
            elif ! renew_iface_uci_enabled "$target_iface"; then
                up_ok=1
                if [ "$_r_status" = "pending" ]; then
                    _r_status="skipped_disabled_iface"
                    _r_msg="Interface ${target_iface} vừa bị tắt trong UCI (disabled=1 hoặc auto=0) trong lúc CFUN — đã khôi phục AT+CFUN và giữ nguyên trạng thái tắt"
                fi
            else
                # Persist up_pending before calling ubus up ONLY when CFUN=4 never left radio off (71/75/76/79/pre-CFUN)
                if [ "$cfun_rc" -ne 0 ] && [ "$cfun_rc" -ne 73 ] && [ "$cfun_rc" -ne 74 ]; then
                    ST_RADIO_REC_STAGE="up_pending"
                    ST_RADIO_REC_CFUN_ACK="$_cfun_ack"
                    ST_RADIO_REC_UP_REASON="$_r_status"
                    save_state || true
                fi
                if command -v ubus >/dev/null 2>&1; then
                    ubus call "network.interface.${target_iface}" up </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- && up_ok=1
                fi
                if [ "$up_ok" -eq 0 ] && command -v ifup >/dev/null 2>&1; then
                    ifup "$target_iface" </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- && up_ok=1
                fi
                if [ "$up_ok" -eq 1 ]; then
                    _iw=0
                    while [ "$_iw" -lt "${SMS_IP_WAIT:-45}" ]; do
                        sleep 1
                        _iw=$((_iw + 1))
                        _got_ip=$(renew_check_iface_ip "$target_iface" "$meta_ifname" || true)
                        [ -n "$_got_ip" ] && { _ip_rec="true"; break; }
                    done
                else
                    _keep_rec=1
                    _r_status="failed_up"
                    _r_msg="Không bật lại được interface ${target_iface} sau CFUN (cfun_ack=${_cfun_ack}) — giữ cờ up_pending"
                fi
            fi
        fi

        _cfun_ok="false"
        [ "$_cfun_ack" = "both_ok" ] && _cfun_ok="true"
        _ip_chg="false"
        if [ "$_ip_rec" = "true" ] && [ -n "$_got_ip" ]; then
            if [ -z "$pre_ip" ] || [ "$_got_ip" != "$pre_ip" ]; then
                _ip_chg="true"
            fi
        fi
        if [ "$_r_status" = "pending" ]; then
            if [ "$_cfun_ack" = "both_ok" ] && [ "$_ip_rec" = "true" ]; then
                _r_status="recovered"
                if [ "$_ip_chg" = "true" ]; then
                    _r_msg="Đã xác nhận OK AT+CFUN=4/1 & nhận IP WAN mới (${_got_ip}, cũ: ${pre_ip:-none}) trên ${target_iface}"
                else
                    _r_msg="Đã xác nhận OK AT+CFUN=4/1 & bật lại ${target_iface} (IP giữ nguyên ${_got_ip})"
                fi
            elif [ "$_cfun_ack" = "both_ok" ]; then
                _r_status="waiting_ip"
                _r_msg="Đã xác nhận OK AT+CFUN=4/1 & bật lại ${target_iface}, đang chờ nhà mạng cấp IP"
            fi
        fi
        printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$_r_status" "$_cfun_ack" "$_cfun_ok" "$_ip_rec" "$_ip_chg" "$_got_ip" "$_keep_rec" "$_r_msg" > "$p3_res_file"
    ) 5>>"$p3_rec_lock"

    _p3_keep_rec="0"
    if [ -f "$p3_res_file" ]; then
        IFS='|' read -r radio_status cfun_ack cfun_ok ip_recovered ip_changed new_ip _p3_keep_rec radio_message < "$p3_res_file"
        rm -f "$p3_res_file" 2>/dev/null || true
    else
        radio_status="failed_phase3"
        cfun_ack="unknown"
        cfun_ok="false"
        ip_recovered="false"
        ip_changed="false"
        _p3_keep_rec="1"
        radio_message="Pha 3 dừng bất thường trên ${target_iface}"
    fi
    load_state
    # Hard invariant: NEVER clear durable journal if on-disk stage is still active!
    if [ "$ST_RADIO_REC_STAGE" = "cfun4_pending" ] || [ "$ST_RADIO_REC_STAGE" = "cfun4_ack" ] || [ "$ST_RADIO_REC_STAGE" = "cfun1_pending" ] || [ "$ST_RADIO_REC_STAGE" = "AMBIGUOUS_RESTORED" ]; then
        _p3_keep_rec="1"
    elif [ "$ST_RADIO_REC_STAGE" = "down_done" ] && [ "$radio_status" != "skipped_disabled_iface" ] && [ "$radio_status" != "aborted_binding_changed" ]; then
        _p3_keep_rec="1"
    fi
    set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$TX_ICCID" "$TX_EPOCH" "$radio_status" "$target_iface" "$cfun_ack" "${cfun_ok:-false}" "${ip_recovered:-false}" "${ip_changed:-false}" "${new_ip:-}"
    # Publish final result JSON BEFORE clearing recovery state, and ONLY clear recovery marker if publication succeeded AND no retry is pending!
    _pub_ok=0
    if publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "${cfun_ok:-false}" "$cfun_ack" "${ip_recovered:-false}" "${ip_changed:-false}" "${pre_ip:-}" "$radio_status" "$target_iface" "$radio_message" "$renew_pkg" "$renew_dest" "$target_hhmmss" "${new_ip:-}"; then
        _pub_ok=1
    else
        radio_status="failed_publish"
    fi
    # Clear journal ONLY if publication succeeded, no retry is pending, AND any WWAN restore obligation was resolved!
    if [ "$_pub_ok" -eq 1 ] && [ "${_p3_keep_rec:-0}" != "1" ] && [ "$radio_status" != "failed_up" ] && [ "$radio_status" != "waiting_reenumeration" ] && [ "$radio_status" != "cfun1_failed" ] && [ "$radio_status" != "failed_down" ]; then
        clear_radio_rec_state
    fi
    save_state || true
    if [ "$ST_LAST_TX_PHASE" = "submitted" ] && [ -n "$ST_LAST_TX_DATE" ] && [ -n "$TX_ICCID" ]; then
        ledger_upsert "$ST_LAST_TX_DATE" "$TX_ICCID" "submitted" "${TX_EPOCH:-$ST_LAST_TX_EPOCH}" "$renew_pkg" "$renew_dest" "" "${ST_LAST_TX_MSG:-SMS submitted}" "${TX_ID:-$ST_LAST_TX_ID}" || true
    fi
    [ "$ip_recovered" = "true" ] && rm -f "$SMS_RENEW_GRACE_FILE" 2>/dev/null || true
    log "🎯 [Pha 3/3] radio_status=${radio_status} | cfun_ok=${cfun_ok} (${cfun_ack}) | ip_recovered=${ip_recovered} | ip_changed=${ip_changed} (pre=${pre_ip:-none} -> new=${new_ip:-none}) | ${radio_message}"
}

probe_renew_port() {
    local p="" custom_p="" meta_port="" pin_slot="" c_sys="" c_slot="" c_node="" c_vid="" c_pid="" c_ifn="" mp_rc=2 cand="" cs="" csl="" m_slot="" _pr_cid="" _pr_pin="" _cp_owner=""
    pin_slot=$(resolve_unique_configured_pin_slot 2>/dev/null || true)
    if [ -n "$pin_slot" ] && command -v dd_card_pin_port >/dev/null 2>&1; then
        _pr_cid=$(probe_saved_slot_card_id "$pin_slot" 2>/dev/null || true)
        if [ -n "$_pr_cid" ]; then
            _pr_pin=$(dd_card_pin_port "$_pr_cid" "/etc/config/doanduy_at_pins.dat" 2>/dev/null || true)
            if [ -n "$_pr_pin" ] && [ -c "$_pr_pin" ]; then
                c_sys=$(resolve_port_sysfs "$_pr_pin" 2>/dev/null || true)
                c_slot=$(physical_slot_of "$c_sys" 2>/dev/null || true)
                if [ -n "$c_sys" ] && [ "$c_slot" = "$pin_slot" ] && { ! command -v dd_port_allowed_for_usb >/dev/null 2>&1 || [ ! -e "/sys/class/tty/${_pr_pin##*/}/device" ] || dd_port_allowed_for_usb "$_pr_pin"; }; then
                    printf '%s\n' "$_pr_pin"
                    return 0
                fi
            fi
        fi
    fi
    # P2-07: /etc/custom_at_port is checked if not owned by a different card; stale/broken pins still fail closed unless foreign-card owned!
    [ -r /etc/config/.custom_at_port_owner ] && _cp_owner=$(tr -d '\r\n' < /etc/config/.custom_at_port_owner 2>/dev/null || true)
    if [ -n "$_cp_owner" ] && [ -n "$_pr_cid" ] && ! card_ids_compatible "$_cp_owner" "$_pr_cid"; then
        custom_p=""
    elif [ -r /etc/custom_at_port ]; then
        custom_p=$(tr -d '\r\n' < /etc/custom_at_port 2>/dev/null || true)
    fi
    if [ -n "$custom_p" ]; then
            case "$custom_p" in
                *..*) return 1 ;;
                /dev/ttyUSB[0-9]*|/dev/ttyACM[0-9]*|/dev/ttyFMI[0-9]*|/dev/wwan*at*|/dev/mhi_DUN*) ;;
                *)
                    if [ -n "${WWAN_SYSFS:-}" ] && [ "${WWAN_SYSFS:-}" != "/sys" ]; then
                        case "${custom_p##*/}" in
                            ttyUSB[0-9]*|ttyACM[0-9]*|ttyFMI[0-9]*|wwan*at*|mhi_DUN*|tty*) ;;
                            *) return 1 ;;
                        esac
                    else
                        return 1
                    fi
                    ;;
            esac
            if [ -c "$custom_p" ]; then
                c_sys=$(resolve_port_sysfs "$custom_p" 2>/dev/null || true)
                c_slot=$(physical_slot_of "$c_sys" 2>/dev/null || true)
                [ -n "$c_sys" ] && [ -n "$c_slot" ] || return 1
                c_node=$(physical_node_of "$c_sys" 2>/dev/null || true)
                if [ -n "$c_node" ] && [ -r "${c_node}/idVendor" ] && [ -r "${c_node}/idProduct" ]; then
                    c_vid=$(tr 'A-F' 'a-f' < "${c_node}/idVendor" 2>/dev/null || true)
                    c_pid=$(tr 'A-F' 'a-f' < "${c_node}/idProduct" 2>/dev/null || true)
                    if [ "${c_vid}:${c_pid}" = "0e8d:7127" ]; then
                        c_ifn=$(cat "${c_sys}/bInterfaceNumber" 2>/dev/null || cat "${c_sys}/../bInterfaceNumber" 2>/dev/null || true)
                        if [ -n "$c_ifn" ]; then
                            case "$c_ifn" in 06|03) ;; *) return 1 ;; esac
                        fi
                    fi
                fi
                if [ -n "$pin_slot" ]; then
                    [ "$c_slot" = "$pin_slot" ] || return 1
                fi
                if [ -x /usr/bin/doanduy-modem-port ]; then
                    mp_rc=0
                    p=$(/usr/bin/doanduy-modem-port at 2>/dev/null) || mp_rc=$?
                    if [ "$mp_rc" -eq 0 ]; then
                        [ "$p" = "$custom_p" ] || return 1
                    elif [ "$mp_rc" -eq 1 ]; then
                        return 1
                    elif [ -z "$pin_slot" ]; then
                        return 1
                    fi
                elif [ -z "$pin_slot" ] && { [ -z "${WWAN_SYSFS:-}" ] || [ "${WWAN_SYSFS:-}" = "/sys" ]; }; then
                    return 1
                fi
                printf '%s\n' "$custom_p" | write_atomic_600 /tmp/custom_at_port 2>/dev/null || true
                printf '%s\n' "$custom_p" | write_atomic_600 /tmp/master_sms_port 2>/dev/null || true
                echo "$custom_p"
                return 0
            fi
            # Non-empty stale /etc/custom_at_port after renumbering MUST NOT silently fall back to old /tmp mirror or metadata!
            return 1
        fi
    if [ -x /usr/bin/doanduy-modem-port ]; then
        p=$(/usr/bin/doanduy-modem-port at 2>/dev/null || true)
        if [ -n "$p" ] && [ -c "$p" ]; then
            if [ -n "$pin_slot" ]; then
                c_sys=$(resolve_port_sysfs "$p" 2>/dev/null || true)
                c_slot=$(physical_slot_of "$c_sys" 2>/dev/null || true)
                if [ -n "$c_sys" ] && [ "$c_slot" = "$pin_slot" ]; then
                    echo "$p"
                    return 0
                fi
            else
                echo "$p"
                return 0
            fi
        fi
    fi
    meta_port=$(read_meta_val /tmp/duydoan5g_modem_meta_duydoan_5g META_AT_PORT)
    [ -z "$meta_port" ] && meta_port=$(read_meta_val /tmp/duydoan5g_modem_meta META_AT_PORT)
    if [ -n "$meta_port" ] && [ -c "$meta_port" ]; then
        if [ -n "$pin_slot" ]; then
            c_sys=$(resolve_port_sysfs "$meta_port" 2>/dev/null || true)
            c_slot=$(physical_slot_of "$c_sys" 2>/dev/null || true)
            if [ -n "$c_sys" ] && [ "$c_slot" = "$pin_slot" ]; then
                echo "$meta_port"
                return 0
            fi
        else
            echo "$meta_port"
            return 0
        fi
    fi
    # Add P1 #4: Offline pinned profile with no dialer metadata and no /etc/custom_at_port:
    # Probe AT candidates STRICTLY inside the unique configured pin's physical slot!
    if [ -n "$pin_slot" ]; then
        for cand in /dev/wwan*at* /dev/mhi*AT* /dev/mhi*at* /dev/mhi_DUN /dev/mhi_DUN* /dev/ttyFMI* /dev/ttyUSB2 /dev/ttyUSB3 /dev/ttyUSB1 /dev/ttyUSB0 /dev/ttyUSB* /dev/ttyACM*; do
            [ -c "$cand" ] || continue
            cs=$(resolve_port_sysfs "$cand" 2>/dev/null || true)
            csl=$(physical_slot_of "$cs" 2>/dev/null || true)
            if [ -n "$cs" ] && [ "$csl" = "$pin_slot" ] && { ! command -v dd_port_allowed_for_usb >/dev/null 2>&1 || [ ! -e "/sys/class/tty/${cand##*/}/device" ] || dd_port_allowed_for_usb "$cand"; } && probe_at_tier "$cand" "ok"; then
                echo "$cand"
                return 0
            fi
        done
        return 1
    fi
    # Authoritative port only — NEVER sweep arbitrary unrelated USB/PCIe ports that may belong to another modem!
    return 1
}

port=$(probe_renew_port)

# Shared helper for Hook #1 durable up_pending bring-up (NEVER runs CFUN=4 or CFUN=1; holds per-slot recovery lock FD 5 across ownership check + ubus up!)
_hook1_run_up_pending() {
    local _rec_if="$ST_RADIO_REC_IFACE" _rec_slot="$ST_RADIO_REC_SLOT"
    local _rec_iccid="${ST_RADIO_REC_ICCID:-$ST_LAST_TX_ICCID}" _rec_tx_ep="${ST_LAST_TX_EPOCH:-$ST_RADIO_REC_TS}"
    local _rec_pkg="${ST_LAST_TX_PKG:-${ST_RENEW_PKG:-5G150N}}" _rec_dest="${ST_LAST_TX_DEST:-${ST_RENEW_DEST:-191}}"
    local _up_reason="${ST_RADIO_REC_UP_REASON:-cfun_ok}" _up_cack="${ST_RADIO_REC_CFUN_ACK:-both_ok}"
    local _rec_up_ok=0 _rec_rstat="failed_up" _rec_rmsg="" _rec_ip_rec="false" _rec_got_ip="" _rec_cf_b="false" _riw=0
    local _h1_skey="" _h1_lock_dir="${WWAN_LOCK_DIR:-/var/lock}" _h1_rec_lock="" _h1_run_dir="${WWAN_RUN_DIR:-/var/run/doanduy}" _h1_res=""
    _h1_skey=$(renew_slot_key "$_rec_if" "$_rec_slot")
    mkdir -p "$_h1_lock_dir" "$_h1_run_dir" 2>/dev/null || true
    chmod 700 "$_h1_run_dir" 2>/dev/null || true
    _h1_rec_lock="${_h1_lock_dir}/duydoan5g_recovery_${_h1_skey}.lock"
    _h1_res=$(umask 077 && mktemp "${_h1_run_dir}/.renew_h1_up.XXXXXX" 2>/dev/null || true)
    if [ -z "$_h1_res" ] || [ ! -f "$_h1_res" ] || [ -L "$_h1_res" ] || [ ! -O "$_h1_res" ]; then
        [ -n "$_h1_res" ] && [ ! -L "$_h1_res" ] && rm -f "$_h1_res" 2>/dev/null || true
        return 1
    fi
    [ "$_up_cack" = "both_ok" ] && _rec_cf_b="true"
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            _hrl=0
            while ! flock -x -n 5 2>/dev/null; do
                _hrl=$((_hrl + 1))
                [ "$_hrl" -ge 10 ] && { printf '0|failed_up|%s|%s|false||Không lấy được khóa phục hồi khe %s ở up_pending\n' "$_rec_cf_b" "$_up_cack" "$_h1_skey" > "$_h1_res"; exit 0; }
                sleep 1
            done
        fi
        _h1_own_rc=0
        _p3_profile_owns_slot "$_rec_if" "$_rec_slot" 0 "$ST_RADIO_REC_CARD" || _h1_own_rc=$?
        if [ "$_h1_own_rc" -eq 2 ]; then
            printf '0|waiting_reenumeration|false|%s|false||Đang chờ thiết bị/khe %s tái liệt kê trước khi bật lại %s (giữ nhật ký phục hồi)\n' "$_up_cack" "${_rec_slot:-unknown}" "$_rec_if" > "$_h1_res"
            exit 0
        elif [ "$_h1_own_rc" -ne 0 ]; then
            printf '1|aborted_binding_changed|false|identity_mismatch|false||Profile %s đã đổi khe vật lý khi khôi phục up_pending — bỏ qua ubus up!\n' "$_rec_if" > "$_h1_res"
            exit 0
        elif [ "${ST_RADIO_REC_PROTO_ENABLED:-1}" = "0" ] || ! renew_iface_uci_enabled "$_rec_if"; then
            printf '1|skipped_disabled_iface|%s|%s|false||Interface %s đang bị tắt quản trị/UCI (proto_enabled=%s, disabled=1 hoặc auto=0) — giữ nguyên trạng thái tắt\n' "$_rec_cf_b" "$_up_cack" "$_rec_if" "${ST_RADIO_REC_PROTO_ENABLED:-1}" > "$_h1_res"
            exit 0
        elif ubus call "network.interface.${_rec_if}" up </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 8>&- || ifup "$_rec_if" </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 8>&-; then
            _rec_up_ok=1
            while [ "$_riw" -lt "${SMS_IP_WAIT:-45}" ]; do
                sleep 1
                _riw=$((_riw + 1))
                _rec_got_ip=$(renew_check_iface_ip "$_rec_if" "" || true)
                [ -n "$_rec_got_ip" ] && { _rec_ip_rec="true"; break; }
            done
            if [ "$_up_reason" = "cfun_ok" ]; then
                if [ "$_rec_ip_rec" = "true" ]; then
                    _rec_rstat="recovered"
                    _rec_rmsg="Đã khôi phục bật lại ${_rec_if} & nhận IP WAN (${_rec_got_ip}) sau gián đoạn (không chạy lại CFUN)"
                else
                    _rec_rstat="waiting_ip"
                    _rec_rmsg="Đã khôi phục bật lại ${_rec_if}, đang chờ nhà mạng cấp IP"
                fi
            elif [ "$_up_reason" = "cfun4_ambiguous_recovered" ] || [ "$_up_reason" = "ambiguous_restored" ]; then
                _rec_cf_b="false"
                _rec_rstat="$_up_reason"
                _rec_rmsg="Đã bật lại ${_rec_if} sau khôi phục AT+CFUN=1 (trạng thái CFUN=${_up_reason}, không lặp CFUN=4)"
            else
                _rec_cf_b="false"
                _rec_rstat="$_up_reason"
                _rec_rmsg="Đã khôi phục bật lại ${_rec_if} sau lỗi/thay đổi trước đó (${_up_reason})"
            fi
            printf '1|%s|%s|%s|%s|%s|%s\n' "$_rec_rstat" "$_rec_cf_b" "$_up_cack" "$_rec_ip_rec" "$_rec_got_ip" "$_rec_rmsg" > "$_h1_res"
        else
            printf '0|failed_up|%s|%s|false||Không bật lại được interface %s ở giai đoạn up_pending — giữ cờ thử lại\n' "$_rec_cf_b" "$_up_cack" "$_rec_if" > "$_h1_res"
        fi
    ) 5>>"$_h1_rec_lock"
    if [ -n "$_h1_res" ] && [ -f "$_h1_res" ] && [ ! -L "$_h1_res" ] && [ -O "$_h1_res" ]; then
        IFS='|' read -r _rec_up_ok _rec_rstat _rec_cf_b _up_cack _rec_ip_rec _rec_got_ip _rec_rmsg < "$_h1_res"
        rm -f "$_h1_res" 2>/dev/null || true
    fi
    set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$_rec_iccid" "$_rec_tx_ep" "$_rec_rstat" "$_rec_if" "$_up_cack" "$_rec_cf_b" "$_rec_ip_rec" "false" "$_rec_got_ip"
    if [ "$_rec_up_ok" = "1" ]; then
        if publish_renew_result_json "$_rec_iccid" "$_rec_tx_ep" "$ST_LAST_TX_PHASE" "$_rec_cf_b" "$_up_cack" "$_rec_ip_rec" "false" "" "$_rec_rstat" "$_rec_if" "$_rec_rmsg" "$_rec_pkg" "$_rec_dest" "$ST_NEXT_HHMMSS" "$_rec_got_ip"; then
            clear_radio_rec_state
            rm -f "$SMS_RENEW_GRACE_FILE" 2>/dev/null || true
            save_state || true
            if [ "$ST_LAST_TX_PHASE" = "submitted" ] && [ -n "$ST_LAST_TX_DATE" ] && [ -n "$_rec_iccid" ]; then
                ledger_upsert "$ST_LAST_TX_DATE" "$_rec_iccid" "submitted" "$_rec_tx_ep" "$_rec_pkg" "$_rec_dest" "" "${ST_LAST_TX_MSG:-SMS submitted}" "${TX_ID:-$ST_LAST_TX_ID}" || true
            fi
            return 0
        else
            log "⚠️ [Recovery] Ghi JSON kết quả up_pending thất bại — giữ cờ up_pending để thử lại!"
            return 1
        fi
    else
        save_state || true
        publish_renew_result_json "$_rec_iccid" "$_rec_tx_ep" "$ST_LAST_TX_PHASE" "$_rec_cf_b" "$_up_cack" "false" "false" "" "$_rec_rstat" "$_rec_if" "$_rec_rmsg" "$_rec_pkg" "$_rec_dest" "$ST_NEXT_HHMMSS" "" || true
        log "⚠️ [Recovery] ${_rec_rmsg}"
        return 1
    fi
}

# Crash/restart recovery hook #1: RUN BEFORE ICCID whitelist exit so a modem stuck in AT+CFUN=4 (which cannot answer AT+ICCID!) ALWAYS recovers!
if [ "$ACTION" != "--status" ] && [ "$ACTION" != "status" ] && { [ -n "$ST_RADIO_REC_IFACE" ] || [ -f "$Y_ACK_FILE" ] || inflight_y_is_running; }; then
    acquire_renew_guard_lock
    load_state
    if [ -n "$ST_RADIO_REC_IFACE" ]; then
        _rec_stage="${ST_RADIO_REC_STAGE:-cfun4_pending}"
        _rec_now=$(date +%s 2>/dev/null || echo 0)
        _rec_completed_tx=0
        # Stage armed_y / y_armed (OR legacy confirm_submitting + pre_cfun4): atomic FD 7 check -> post-exit receipt re-read!
        if [ "$_rec_stage" = "armed_y" ] || [ "$ST_LAST_TX_PHASE" = "y_armed" ] || { [ "$_rec_stage" = "pre_cfun4" ] && [ "$ST_LAST_TX_PHASE" = "confirm_submitting" ]; }; then
            _ya_exp_iccid="${ST_RADIO_REC_ICCID:-$ST_LAST_TX_ICCID}"
            _ya_pr=0
            probe_inflight_and_receipt "$INFLIGHT_Y_LOCK" "$Y_ACK_FILE" "$_ya_exp_iccid" "$ST_LAST_TX_ID" 18 || _ya_pr=$?
            if [ "$_ya_pr" -eq 2 ]; then
                log "⏳ [Recovery] Tiến trình gửi Y vẫn đang chạy (giữ khóa in-flight FD 7) — giữ nguyên cờ armed_y!"
                { command exec 3>&- 4>&-; } 2>/dev/null || true
                exit 1
            elif [ "$_ya_pr" -eq 3 ]; then
                log "❌ [Recovery] Biên nhận Y có trên đĩa nhưng fsync tệp/thư mục dưới FD 7 thất bại — giữ nguyên cờ armed_y (fail closed)!"
                { command exec 3>&- 4>&-; } 2>/dev/null || true
                exit 1
            elif [ "$_ya_pr" -eq 0 ]; then
                _post_yd=$(effective_post_y_delay)
                _ya_cur_bid=$(boot_id_now)
                ST_LAST_TX_PHASE="submitted"
                ST_LAST_TX_EPOCH="${ACK_SUB_TS:-$ACK_TS}"
                ST_CONFIRM_DEADLINE=""
                ST_CONFIRM_NOT_BEFORE=""
                ST_CONFIRM_NOT_BEFORE_CS=""
                ST_CONFIRM_ANCHOR_CS=""
                ST_CONFIRM_NOT_BEFORE_MONO_MS=""
                ST_CONFIRM_ACK_MONO_MS=""
                ST_CONFIRM_FLOOR_VER=""
                ST_CONFIRM_BOOT_ID=""
                ST_RADIO_REC_STAGE="pre_cfun4"
                ST_RADIO_REC_TS="$ACK_TS"
                ST_RADIO_REC_NOT_BEFORE=$(( ACK_TS + _post_yd + 1 ))
                if [ -n "$ACK_BOOT_ID" ] && [ "$ACK_BOOT_ID" = "$_ya_cur_bid" ] && [ "${ACK_ANCHOR_CS:-0}" -gt 0 ] 2>/dev/null; then
                    ST_RADIO_REC_ANCHOR_CS="$ACK_ANCHOR_CS"
                    ST_RADIO_REC_NOT_BEFORE_CS=$(mono_add_sec_cs "$ACK_ANCHOR_CS" "$_post_yd")
                    ST_RADIO_REC_ACK_MONO_MS="${ACK_MONO_MS:-$(( ACK_ANCHOR_CS * 10 ))}"
                    ST_RADIO_REC_NOT_BEFORE_MONO_MS="$(( ST_RADIO_REC_NOT_BEFORE_CS * 10 ))"
                    ST_RADIO_REC_FLOOR_VER="2"
                    ST_RADIO_REC_BOOT_ID="$ACK_BOOT_ID"
                else
                    ST_RADIO_REC_ANCHOR_CS="0"
                    ST_RADIO_REC_NOT_BEFORE_CS="0"
                    ST_RADIO_REC_NOT_BEFORE_MONO_MS="0"
                    ST_RADIO_REC_ACK_MONO_MS="0"
                    ST_RADIO_REC_FLOOR_VER=""
                    ST_RADIO_REC_BOOT_ID="$ACK_BOOT_ID"
                fi
                if save_state; then
                    rm -f "$Y_ACK_FILE" "$PKG_ACK_FILE" 2>/dev/null || true
                else
                    log "❌ [Recovery] Lưu bền vững trạng thái pre_cfun4 thất bại — giữ lại biên nhận Y để thử lại!"
                    { command exec 3>&- 4>&-; } 2>/dev/null || true
                    exit 1
                fi
                [ -n "$ST_LAST_TX_DATE" ] && [ -n "$ACK_ICCID" ] && ledger_upsert "$ST_LAST_TX_DATE" "$ACK_ICCID" "submitted" "$ST_LAST_TX_EPOCH" "${ST_LAST_TX_PKG:-5G150N}" "${ST_LAST_TX_DEST:-191}" "" "Đã xác nhận +CMGS Y từ marker khôi phục" "$ST_LAST_TX_ID" || true
                _rec_stage="pre_cfun4"
            elif [ -e "$Y_ACK_FILE" ]; then
                log "⏳ [Recovery] Biên nhận Y còn trên đĩa nhưng chưa xác nhận hoàn tất (pr=${_ya_pr}) — giữ nguyên để thử lại!"
                { command exec 3>&- 4>&-; } 2>/dev/null || true
                exit 1
            else
                # Sender is proven gone (FD 7 free) AND post-exit re-read found NO Y ACK -> AMBIGUOUS_HOLD (NEVER second Y, NEVER bounce radio/WWAN!)
                if [ "$ST_LAST_TX_PHASE" = "confirm_submitting" ] || [ "$ST_LAST_TX_PHASE" = "y_armed" ]; then
                    ST_LAST_TX_PHASE="AMBIGUOUS_HOLD"
                    ST_CONFIRM_DEADLINE=""
                    ST_CONFIRM_NOT_BEFORE=""
                    ST_CONFIRM_NOT_BEFORE_CS=""
                    ST_CONFIRM_ANCHOR_CS=""
                    ST_CONFIRM_NOT_BEFORE_MONO_MS=""
                    ST_CONFIRM_BOOT_ID=""
                    ST_LAST_TX_MSG="Phiên trước bị ngắt trong khi gửi Y chưa có +CMGS ACK — khóa AMBIGUOUS_HOLD chống gửi đúp"
                    [ -n "$ST_LAST_TX_DATE" ] && [ -n "$ST_LAST_TX_ICCID" ] && ledger_upsert "$ST_LAST_TX_DATE" "$ST_LAST_TX_ICCID" "AMBIGUOUS_HOLD" "${ST_LAST_TX_EPOCH:-$_rec_now}" "${ST_LAST_TX_PKG:-5G150N}" "${ST_LAST_TX_DEST:-191}" "" "$ST_LAST_TX_MSG" "$ST_LAST_TX_ID" || true
                fi
                clear_radio_rec_state
                save_state || true
                log "🛡️ [Recovery] Phiên trước dừng ở armed_y/y_armed chưa có +CMGS ACK của Y — chuyển AMBIGUOUS_HOLD, giữ nguyên radio/WWAN."
                if [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ] && [ "$ST_LAST_TX_PHASE" != "confirm_pending" ]; then
                    { command exec 3>&- 4>&-; } 2>/dev/null || true
                    exit 0
                fi
                _rec_stage="aborted_unacked"
            fi
        fi

        # Durable up_pending stage: ONLY bring up WWAN (NEVER re-run AT+CFUN=4 or AT+CFUN=1!)
        if [ "$_rec_stage" = "up_pending" ] && [ -n "$ST_RADIO_REC_IFACE" ]; then
            log "🩺 [Recovery] Phiên trước đã xong AT+CFUN (giai đoạn up_pending trên ${ST_RADIO_REC_IFACE}) -> Chỉ bật lại WWAN không lặp CFUN!"
            if ! _hook1_run_up_pending; then
                { command exec 3>&- 4>&-; } 2>/dev/null || true
                exit 1
            fi
            _rec_completed_tx=1
            if { [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ] && [ "$ST_LAST_TX_PHASE" != "confirm_pending" ]; } || { [ "$is_manual" -eq 1 ] && [ "$is_force_override" -ne 1 ]; }; then
                { command exec 3>&- 4>&-; } 2>/dev/null || true
                exit 0
            fi
        elif [ "$_rec_stage" != "aborted_unacked" ] && [ -n "$ST_RADIO_REC_IFACE" ]; then
            if [ "$_rec_stage" = "pre_cfun4" ]; then
                _h1_pyd=$(effective_post_y_delay)
                # P1-15: Only trust saved monotonic floor if FLOOR_VER=2 with validated ACK anchor; legacy journals wait fresh full floor!
                _h1_target_cs="0"
                _h1_bid=""
                if [ "${ST_RADIO_REC_FLOOR_VER:-}" = "2" ]; then
                    if [ "${ST_RADIO_REC_ANCHOR_CS:-0}" -gt 0 ] 2>/dev/null; then
                        _h1_floor_cs=$(mono_add_sec_cs "$ST_RADIO_REC_ANCHOR_CS" "$_h1_pyd") || _h1_floor_cs="0"
                        _h1_target_cs=$(mono_max_cs "${ST_RADIO_REC_NOT_BEFORE_CS:-0}" "$_h1_floor_cs")
                        _h1_bid="${ST_RADIO_REC_BOOT_ID:-}"
                    elif [ "${ST_RADIO_REC_ACK_MONO_MS:-0}" -gt 0 ] 2>/dev/null; then
                        _h1_ack_cs=$(( (ST_RADIO_REC_ACK_MONO_MS / 10) + 2 ))
                        _h1_floor_cs=$(mono_add_sec_cs "$_h1_ack_cs" "$_h1_pyd") || _h1_floor_cs="0"
                        _h1_target_cs="$_h1_floor_cs"
                        _h1_bid="${ST_RADIO_REC_BOOT_ID:-}"
                    fi
                fi
                mono_wait_until "$_h1_target_cs" "${ST_RADIO_REC_NOT_BEFORE:-0}" "$(( _h1_pyd + 2 ))" "$_h1_bid" "$_h1_pyd" || {
                    log "❌ [Recovery] Đồng hồ/chờ đơn điệu (>=${_h1_pyd}s) thất bại — dừng an toàn không chạy CFUN!"
                    { command exec 3>&- 4>&-; } 2>/dev/null || true
                    exit 1
                }
            fi
            _rec_iccid="${ST_RADIO_REC_ICCID:-$ST_LAST_TX_ICCID}"
            _rec_tx_ep="${ST_LAST_TX_EPOCH:-$ST_RADIO_REC_TS}"
            _rec_pkg="${ST_LAST_TX_PKG:-${ST_RENEW_PKG:-5G150N}}"
            _rec_dest="${ST_LAST_TX_DEST:-${ST_RENEW_DEST:-191}}"
            _rec_age=$(( _rec_now - ${ST_RADIO_REC_TS:-0} ))
            _rec_need_up_restore=0
            [ "${ST_RADIO_REC_WWAN_RESTORE:-0}" = "1" ] && _rec_need_up_restore=1
            case "$_rec_stage" in down_done|cfun4_pending|cfun4_ack|cfun1_pending) _rec_need_up_restore=1 ;; esac

            # Resolve AT endpoint STRICTLY within the saved physical slot (NEVER fall back to a reused tty path now belonging to another card!)
            _rec_expect_slot="$ST_RADIO_REC_SLOT"
            if [ -z "$_rec_expect_slot" ] && [ -n "$ST_RADIO_REC_CARD" ]; then
                case "$ST_RADIO_REC_CARD" in
                    usb:*:*) _rec_expect_slot="usb:$(printf '%s' "$ST_RADIO_REC_CARD" | cut -d':' -f2)" ;;
                    pci:*:*) _rec_expect_slot="pci:$(printf '%s' "$ST_RADIO_REC_CARD" | cut -d':' -f2)" ;;
                esac
            fi
            _rec_port=$(find_at_port_in_slot "$_rec_expect_slot" "${ST_RADIO_REC_PORT:-$port}" "$ST_RADIO_REC_CARD" 2>/dev/null || true)
            _rec_sys=""
            _rec_slot=""
            _rec_card=""
            _rec_slot_replaced=0
            if [ -n "$_rec_port" ]; then
                _rec_sys=$(resolve_port_sysfs "$_rec_port" || true)
                _rec_slot=$(physical_slot_of "$_rec_sys" || true)
                _rec_card=$(physical_card_id_of "$_rec_sys" || true)
            elif [ -n "$_rec_expect_slot" ]; then
                # Check if a DIFFERENT card is positively verified IN THE SAME SAVED SLOT; if not, treat as transient absent (keep journal!)
                _slot_live_cid=$(probe_saved_slot_card_id "$_rec_expect_slot" 2>/dev/null || true)
                if [ -n "$_slot_live_cid" ] && [ -n "$ST_RADIO_REC_CARD" ] && ! card_ids_compatible "$ST_RADIO_REC_CARD" "$_slot_live_cid"; then
                    _rec_slot_replaced=1
                fi
            fi

            if [ "$_rec_slot_replaced" -eq 1 ] || { [ -n "$_rec_sys" ] && [ -n "$_rec_expect_slot" ] && [ "$_rec_slot" = "$_rec_expect_slot" ] && ! card_ids_compatible "$ST_RADIO_REC_CARD" "$_rec_card"; }; then
                log "⚠️ [Recovery] Xác minh card khác đã thay thế trong đúng khe ${_rec_expect_slot:-unknown} cho ${ST_RADIO_REC_IFACE} — hủy AT+CFUN (giữ nghĩa vụ bật lại interface nếu đã hạ)."
                if [ "$_rec_need_up_restore" -eq 1 ]; then
                    ST_RADIO_REC_STAGE="up_pending"
                    ST_RADIO_REC_CFUN_ACK="identity_mismatch"
                    ST_RADIO_REC_UP_REASON="aborted_identity_mismatch"
                    save_state || true
                    if ! _hook1_run_up_pending; then
                        { command exec 4>&-; } 2>/dev/null || true
                        exit 1
                    fi
                else
                    _rec_if="$ST_RADIO_REC_IFACE"
                    set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$_rec_iccid" "$_rec_tx_ep" "aborted_identity_mismatch" "$_rec_if" "identity_mismatch" "false" "false" "false" ""
                    if publish_renew_result_json "$_rec_iccid" "$_rec_tx_ep" "$ST_LAST_TX_PHASE" "false" "identity_mismatch" "false" "false" "" "aborted_identity_mismatch" "$_rec_if" "Card khác đã thay thế trong đúng khe vật lý khi khôi phục Pha 3" "$_rec_pkg" "$_rec_dest" "$ST_NEXT_HHMMSS" ""; then
                        clear_radio_rec_state
                        save_state || true
                    else
                        { command exec 4>&-; } 2>/dev/null || true
                        exit 1
                    fi
                fi
                if [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ] && [ "$ST_LAST_TX_PHASE" != "confirm_pending" ]; then
                    { command exec 4>&-; } 2>/dev/null || true
                    exit 0
                fi
            elif [ -z "$_rec_port" ] || [ ! -c "$_rec_port" ] || [ -z "$_rec_sys" ] || { [ -n "$_rec_expect_slot" ] && [ "$_rec_slot" != "$_rec_expect_slot" ]; }; then
                # Add P1 #1: NEVER expire unresolved radio obligations (cfun4_pending/cfun4_ack/cfun1_pending) or down_done WWAN restore obligations after 30 minutes!
                # Keep them alive until the bound card's AT endpoint returns and radio is verified restored (+CFUN: 1) OR a verified hardware replacement is recorded!
                case "$_rec_stage" in
                    cfun4_pending|cfun4_ack|cfun1_pending|down_done)
                        log "⏳ [Recovery] Chưa tìm thấy cổng AT trong khe ${_rec_expect_slot:-unknown} (${_rec_age}s) — GIỮ NGUYÊN nghĩa vụ phục hồi [${_rec_stage}] không hết hạn cho tới khi card quay lại hoặc thay phần cứng!"
                        { command exec 4>&-; } 2>/dev/null || true
                        exit 1
                        ;;
                esac
                # Only pre_cfun4 (radio was NEVER turned off & WWAN was NEVER downed) may expire after 30 minutes!
                if [ "$_rec_age" -lt 1800 ] 2>/dev/null; then
                    log "⏳ [Recovery] Chưa tìm thấy cổng AT trong khe ${_rec_expect_slot:-unknown} (${_rec_age}s) — giữ cờ phục hồi [${_rec_stage}] chờ modem quay lại!"
                    { command exec 4>&-; } 2>/dev/null || true
                    exit 1
                else
                    log "⚠️ [Recovery] Khe ${_rec_expect_slot:-unknown} vắng cổng AT quá 30 phút ở giai đoạn pre_cfun4 (chưa hạ mạng/CFUN) — đóng cờ phục hồi cũ."
                    _rec_if="$ST_RADIO_REC_IFACE"
                    set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$_rec_iccid" "$_rec_tx_ep" "aborted_port_absent" "$_rec_if" "port_absent_expired" "false" "false" "false" ""
                    if publish_renew_result_json "$_rec_iccid" "$_rec_tx_ep" "$ST_LAST_TX_PHASE" "false" "port_absent_expired" "false" "false" "" "aborted_port_absent" "$_rec_if" "Cổng AT trong khe đã lưu vắng mặt quá hạn trước khi chạy Pha 3" "$_rec_pkg" "$_rec_dest" "$ST_NEXT_HHMMSS" ""; then
                        clear_radio_rec_state
                        save_state || true
                    else
                        { command exec 4>&-; } 2>/dev/null || true
                        exit 1
                    fi
                    if [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ] && [ "$ST_LAST_TX_PHASE" != "confirm_pending" ]; then
                        { command exec 4>&-; } 2>/dev/null || true
                        exit 0
                    fi
                fi
            elif { [ -z "$_rec_expect_slot" ] || [ "$_rec_slot" = "$_rec_expect_slot" ]; } && card_ids_compatible "$ST_RADIO_REC_CARD" "$_rec_card"; then
                # Migrate legacy USB card ID or renumbered AT port cleanly into durable recovery state
                _rec_migrated=0
                if [ -n "$_rec_card" ] && [ -n "$ST_RADIO_REC_CARD" ] && [ "$_rec_card" != "$ST_RADIO_REC_CARD" ]; then
                    ST_RADIO_REC_CARD="$_rec_card"
                    _rec_migrated=1
                fi
                if [ -n "$_rec_port" ] && [ "$_rec_port" != "$ST_RADIO_REC_PORT" ]; then
                    ST_RADIO_REC_PORT="$_rec_port"
                    _rec_migrated=1
                fi
                [ "$_rec_migrated" -eq 1 ] && save_state || true
                if [ "$_rec_stage" = "pre_cfun4" ] || [ "$_rec_stage" = "down_done" ]; then
                    log "🩺 [Recovery] Phiên trước bị ngắt ở giai đoạn [${_rec_stage}] (${ST_RADIO_REC_IFACE}) -> Thực hiện đầy đủ Pha 3 (CFUN 4→1 + WWAN bounce)..."
                    port="$_rec_port"
                    port_sysfs="$_rec_sys"
                    BOUND_IFACE="$ST_RADIO_REC_IFACE"
                    BOUND_IFNAME=""
                    BOUND_SLOT="$ST_RADIO_REC_SLOT"
                    BOUND_CARD_ID="$ST_RADIO_REC_CARD"
                    BOUND_IMEI="$ST_RADIO_REC_IMEI"
                    TX_ICCID="$_rec_iccid"
                    TX_ID="$ST_LAST_TX_ID"
                    TX_EPOCH="$_rec_tx_ep"
                    renew_pkg="$_rec_pkg"
                    renew_dest="$_rec_dest"
                    target_hhmmss="$ST_NEXT_HHMMSS"
                    acquire_tty_lease_lock "$port" || { { command exec 4>&-; } 2>/dev/null || true; exit 1; }
                    run_phase3_radio_cycle "$_rec_stage"
                    if [ "${_p3_keep_rec:-0}" = "1" ] || [ "$radio_status" = "waiting_reenumeration" ] || [ "$radio_status" = "failed_up" ] || [ "$radio_status" = "failed_down" ] || [ "$radio_status" = "cfun1_failed" ] || [ "$radio_status" = "failed_publish" ]; then
                        { command exec 3>&- 4>&-; } 2>/dev/null || true
                        exit 1
                    fi
                    _rec_completed_tx=1
                else
                    # Stages: cfun4_pending (or legacy cfun4_done) vs verified cfun4_ack
                    log "🩺 [Recovery] Phát hiện phiên gia hạn trước bị ngắt ở giai đoạn [${_rec_stage}] (${ST_RADIO_REC_IFACE}) -> Xác minh & khôi phục radio..."
                    _rec_action=""
                    _rec_skip_pcie=0
                    case "$_rec_card" in pci:*) [ -n "$ST_RADIO_REC_IMEI" ] || _rec_skip_pcie=1 ;; esac
                    if [ ! -x /usr/bin/read_pcie_sms.lua ]; then
                        { command exec 4>&-; } 2>/dev/null || true
                        exit 1
                    fi
                    if [ "$_rec_skip_pcie" -eq 1 ]; then
                        log "⚠️ [Recovery] Thiếu IMEI đã gắn kết trên card PCIe ${_rec_port} — từ chối gửi CFUN mù."
                        _rec_action="mismatch"
                    else
                        _rec_cf1_args="-p $_rec_port --at-timeout 4000 --expect-sysfs $_rec_sys"
                        [ -n "$ST_RADIO_REC_IMEI" ] && _rec_cf1_args="$_rec_cf1_args --expect-imei $ST_RADIO_REC_IMEI"
                        acquire_tty_lease_lock "$_rec_port" || { { command exec 3>&- 4>&-; } 2>/dev/null || true; exit 1; }
                        if [ "$_rec_stage" = "cfun4_ack" ]; then
                            _rec_action="run_cfun1"
                        else
                            # cfun4_pending / cfun1_pending / AMBIGUOUS_RESTORED: observe radio state without auto-replaying CFUN=4 on +CFUN: 1!
                            _rec_q_rc=0
                            _rec_q_out=""
                            if command -v modem_lock_run >/dev/null 2>&1; then
                                # shellcheck disable=SC2086
                                _rec_q_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec timeout 5 modem_lock_run /usr/bin/read_pcie_sms.lua $_rec_cf1_args --at "AT+CFUN?" ) 2>/dev/null ) || _rec_q_rc=$?
                            else
                                # shellcheck disable=SC2086
                                _rec_q_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec timeout 5 /usr/bin/read_pcie_sms.lua $_rec_cf1_args --at "AT+CFUN?" ) 2>/dev/null ) || _rec_q_rc=$?
                            fi
                            if [ "$_rec_q_rc" -eq 77 ] || [ "$_rec_q_rc" -eq 79 ]; then
                                log "⚠️ [Recovery] IMEI/phần cứng đã đổi trên ${_rec_port} (rc=${_rec_q_rc}) — bỏ qua CFUN và chuyển sang hoàn tất nghĩa vụ interface."
                                _rec_action="mismatch"
                            elif [ "$_rec_q_rc" -eq 72 ]; then
                                log "⏳ [Recovery] Cổng AT/IMEI tạm không đọc được khi hỏi AT+CFUN? (rc=72) — giữ cờ [${_rec_stage}] thử lại!"
                                _rec_action="retry_later"
                            elif [ "$_rec_q_rc" -eq 0 ] && renew_at_resp_is_ok "$_rec_q_out" && printf '%s\n' "$_rec_q_out" | tr -d '\r' | grep -qE '^\+CFUN:[[:space:]]*1([^0-9]|$)'; then
                                ST_RADIO_REC_OBSERVED="cfun_1"
                                # Add P1 #2: Whether cfun1_pending, AMBIGUOUS_RESTORED, or cfun4_pending, +CFUN: 1 means NEVER replay CFUN=4 automatically!
                                _rec_action="advance_up"
                            elif [ "$_rec_q_rc" -eq 0 ] && renew_at_resp_is_ok "$_rec_q_out" && printf '%s\n' "$_rec_q_out" | tr -d '\r' | grep -qE '^\+CFUN:[[:space:]]*4([^0-9]|$)'; then
                                ST_RADIO_REC_OBSERVED="cfun_4"
                                save_state || true
                                _rec_action="run_cfun1"
                            elif [ "$_rec_q_rc" -eq 0 ] && renew_at_resp_is_ok "$_rec_q_out" && printf '%s\n' "$_rec_q_out" | tr -d '\r' | grep -qE '^\+CFUN:[[:space:]]*0([^0-9]|$)'; then
                                # Observed +CFUN: 0 is recorded separately — NEVER promoted to verified cfun4_ack! Still send AT+CFUN=1 to restore radio!
                                ST_RADIO_REC_OBSERVED="cfun_0"
                                save_state || true
                                _rec_action="run_cfun1"
                            else
                                log "⏳ [Recovery] Phản hồi AT+CFUN? mơ hồ/timeout/thiếu +CFUN (rc=${_rec_q_rc}) — KHÔNG gửi CFUN=1 mù, giữ cờ ${_rec_stage} thử lại!"
                                publish_renew_result_json "$_rec_iccid" "$_rec_tx_ep" "$ST_LAST_TX_PHASE" "false" "cfun_query_inconclusive" "false" "false" "" "cfun_query_inconclusive" "$ST_RADIO_REC_IFACE" "AT+CFUN? mơ hồ khi khôi phục — giữ cờ ${_rec_stage} thử lại" "$_rec_pkg" "$_rec_dest" "$ST_NEXT_HHMMSS" "" || true
                                _rec_action="retry_later"
                            fi
                        fi
                    fi

                    if [ "$_rec_action" = "retry_later" ]; then
                        { command exec 3>&- 4>&-; } 2>/dev/null || true
                        exit 1
                    elif [ "$_rec_action" = "mismatch" ]; then
                        ST_RADIO_REC_STAGE="up_pending"
                        ST_RADIO_REC_CFUN_ACK="identity_mismatch"
                        ST_RADIO_REC_UP_REASON="aborted_identity_mismatch"
                        save_state || true
                        if ! _hook1_run_up_pending; then
                            { command exec 3>&- 4>&-; } 2>/dev/null || true
                            exit 1
                        fi
                    elif [ "$_rec_action" = "advance_up" ]; then
                        log "🩺 [Recovery] Giai đoạn ${_rec_stage} đọc thấy +CFUN: 1 -> Radio đã bật (+CFUN: 1), chuyển thẳng sang up_pending (KHÔNG lặp CFUN=4)!"
                        ST_RADIO_REC_STAGE="up_pending"
                        if [ "$_rec_stage" = "cfun1_pending" ] && [ "$ST_RADIO_REC_CFUN_ACK" = "cfun4_ack" ]; then
                            ST_RADIO_REC_CFUN_ACK="both_ok"
                            ST_RADIO_REC_UP_REASON="cfun_ok"
                        else
                            ST_RADIO_REC_CFUN_ACK="ambiguous_restored"
                            ST_RADIO_REC_UP_REASON="ambiguous_restored"
                        fi
                        save_state || true
                        if ! _hook1_run_up_pending; then
                            { command exec 3>&- 4>&-; } 2>/dev/null || true
                            exit 1
                        fi
                        _rec_completed_tx=1
                    elif [ "$_rec_action" = "full_cycle" ]; then
                        log "🩺 [Recovery] AT+CFUN? trả +CFUN: 1 (phiên trước ngắt trước khi hoàn tất AT+CFUN=4) -> Chạy đủ chu kỳ CFUN 4→1 + WWAN bounce!"
                        port="$_rec_port"
                        port_sysfs="$_rec_sys"
                        BOUND_IFACE="$ST_RADIO_REC_IFACE"
                        BOUND_IFNAME=""
                        BOUND_SLOT="$ST_RADIO_REC_SLOT"
                        BOUND_CARD_ID="$ST_RADIO_REC_CARD"
                        BOUND_IMEI="$ST_RADIO_REC_IMEI"
                        TX_ICCID="$_rec_iccid"
                        TX_ID="$ST_LAST_TX_ID"
                        TX_EPOCH="$_rec_tx_ep"
                        renew_pkg="$_rec_pkg"
                        renew_dest="$_rec_dest"
                        target_hhmmss="$ST_NEXT_HHMMSS"
                        run_phase3_radio_cycle "down_done"
                        if [ "${_p3_keep_rec:-0}" = "1" ] || [ "$radio_status" = "failed_up" ] || [ "$radio_status" = "cfun1_failed" ] || [ "$radio_status" = "failed_publish" ]; then
                            { command exec 4>&-; } 2>/dev/null || true
                            exit 1
                        fi
                        _rec_completed_tx=1
                    elif [ "$_rec_action" = "run_cfun1" ]; then
                        # Add P1 #2: Persist cfun1_pending durably BEFORE normal AT+CFUN=1; emergency restore -> AMBIGUOUS_RESTORED on save failure!
                        _rec_had_cfun4_ack=0
                        if [ "$_rec_stage" = "cfun4_ack" ] || [ "$ST_RADIO_REC_CFUN_ACK" = "cfun4_ack" ]; then
                            _rec_had_cfun4_ack=1
                            ST_RADIO_REC_CFUN_ACK="cfun4_ack"
                        fi
                        _rec_cf1_persist_ok=1
                        ST_RADIO_REC_STAGE="cfun1_pending"
                        save_state || _rec_cf1_persist_ok=0
                        _rec_cf1_rc=0
                        _rec_cf1_out=""
                        if command -v modem_lock_run >/dev/null 2>&1; then
                            # shellcheck disable=SC2086
                            _rec_cf1_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec timeout 5 modem_lock_run /usr/bin/read_pcie_sms.lua $_rec_cf1_args --at "AT+CFUN=1" ) 2>/dev/null ) || _rec_cf1_rc=$?
                        else
                            # shellcheck disable=SC2086
                            _rec_cf1_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE" exec timeout 5 /usr/bin/read_pcie_sms.lua $_rec_cf1_args --at "AT+CFUN=1" ) 2>/dev/null ) || _rec_cf1_rc=$?
                        fi
                        if [ "$_rec_cf1_rc" -eq 77 ] || [ "$_rec_cf1_rc" -eq 79 ]; then
                            log "⚠️ [Recovery] IMEI/phần cứng đã đổi trên ${_rec_port} (rc=${_rec_cf1_rc}) — bỏ qua CFUN=1 và giữ nghĩa vụ khôi phục interface."
                            ST_RADIO_REC_STAGE="up_pending"
                            ST_RADIO_REC_CFUN_ACK="identity_mismatch"
                            ST_RADIO_REC_UP_REASON="aborted_identity_mismatch"
                            save_state || true
                            if ! _hook1_run_up_pending; then
                                { command exec 3>&- 4>&-; } 2>/dev/null || true
                                exit 1
                            fi
                        elif [ "$_rec_cf1_rc" -ne 0 ] || ! renew_at_resp_is_ok "$_rec_cf1_out"; then
                            publish_renew_result_json "$_rec_iccid" "$_rec_tx_ep" "$ST_LAST_TX_PHASE" "false" "cfun1_failed" "false" "false" "" "cfun1_failed" "$ST_RADIO_REC_IFACE" "Khôi phục AT+CFUN=1 thất bại trên ${_rec_port} (rc=${_rec_cf1_rc}) — giữ cờ thử lại" "$_rec_pkg" "$_rec_dest" "$ST_NEXT_HHMMSS" "" || true
                            log "⚠️ [Recovery] Khôi phục AT+CFUN=1 thất bại (rc=${_rec_cf1_rc}) — giữ cờ [cfun1_pending] thử lại!"
                            { command exec 3>&- 4>&-; } 2>/dev/null || true
                            exit 1
                        elif [ "$_rec_cf1_persist_ok" -ne 1 ]; then
                            ST_RADIO_REC_STAGE="AMBIGUOUS_RESTORED"
                            ST_RADIO_REC_CFUN_ACK="ambiguous_restored"
                            ST_RADIO_REC_UP_REASON="ambiguous_restored"
                            save_state || true
                            sleep "${SMS_POST_CFUN_DELAY:-3}"
                            if ! _hook1_run_up_pending; then
                                { command exec 3>&- 4>&-; } 2>/dev/null || true
                                exit 1
                            fi
                            _rec_completed_tx=1
                        else
                            # Verified AT+CFUN=1 OK -> distinguish verified cfun4_ack vs observed +CFUN: 4 / +CFUN: 0!
                            ST_RADIO_REC_STAGE="up_pending"
                            if [ "$_rec_had_cfun4_ack" -eq 1 ]; then
                                ST_RADIO_REC_CFUN_ACK="both_ok"
                                ST_RADIO_REC_UP_REASON="cfun_ok"
                            elif [ "$ST_RADIO_REC_OBSERVED" = "cfun_4" ]; then
                                ST_RADIO_REC_CFUN_ACK="cfun4_observed_cfun1_ok"
                                ST_RADIO_REC_UP_REASON="cfun4_ambiguous_recovered"
                            else
                                ST_RADIO_REC_CFUN_ACK="cfun0_observed_cfun1_ok"
                                ST_RADIO_REC_UP_REASON="cfun4_ambiguous_recovered"
                            fi
                            save_state || true
                            sleep "${SMS_POST_CFUN_DELAY:-3}"
                            if ! _hook1_run_up_pending; then
                                { command exec 3>&- 4>&-; } 2>/dev/null || true
                                exit 1
                            fi
                            _rec_completed_tx=1
                        fi
                    fi
                fi
                if { [ "$is_tick" -eq 1 ] && [ "$is_manual" -eq 0 ] && [ "$ST_LAST_TX_PHASE" != "confirm_pending" ]; } || { [ "$_rec_completed_tx" -eq 1 ] && [ "$is_manual" -eq 1 ] && [ "$is_force_override" -ne 1 ]; }; then
                    { command exec 3>&- 4>&-; } 2>/dev/null || true
                    exit 0
                fi
            fi
        fi
    else
        # Never remove Y_ACK_FILE unless previous transaction is already cleanly finalized!
        case "$ST_LAST_TX_PHASE" in
            submitted|renewed|idle)
                inflight_y_is_running || rm -f "$Y_ACK_FILE" 2>/dev/null || true
                ;;
        esac
    fi
fi

# 1. Xac dinh SIM hien tai TRUC TIEP tu dung cong AT dang gui
read_live_iccid() {
    local p="${1:-$port}" iccid=""
    [ -n "$p" ] && [ -c "$p" ] || return 0
    case "$p" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+ICCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+QCCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                else
                    iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+ICCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+QCCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                fi
            fi
            ;;
        /dev/tty*)
            if command -v sms_tool >/dev/null 2>&1; then
                iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 modem_lock_run sms_tool -d "$p" -D at 'AT+ICCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 modem_lock_run sms_tool -d "$p" -D at 'AT+CCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 modem_lock_run sms_tool -d "$p" -D at 'AT+QCCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
            fi
            if [ -z "$iccid" ] && command -v atinout >/dev/null 2>&1; then
                iccid=$( printf 'AT+ICCID\r\n' | ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 modem_lock_run atinout - "$p" - ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                [ -z "$iccid" ] && iccid=$( printf 'AT+CCID\r\n' | ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 modem_lock_run atinout - "$p" - ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
            fi
            if [ -z "$iccid" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+ICCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+CCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+QCCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                else
                    iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+ICCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+CCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
                    [ -z "$iccid" ] && iccid=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$p" --at-timeout 3000 --at 'AT+QCCID' ) 2>/dev/null | grep -oE '[0-9]{18,22}' | head -1)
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
    printf '%s\n' "$cur_iccid" | write_atomic_600 /tmp/sms_current_iccid 2>/dev/null || true
    printf '%s\n' "$cur_iccid" | write_atomic_600 /tmp/current_sim_iccid 2>/dev/null || true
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
    _renew_write_tmp_safe /tmp/master_sim_status "LOCKED" 2>/dev/null || true
    _renew_write_tmp_safe /tmp/sms_next_send_epoch "0" 2>/dev/null || true
    _renew_write_tmp_safe /tmp/sms_next_wake_epoch "0" 2>/dev/null || true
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

_renew_write_tmp_safe /tmp/master_sim_status "VALID" 2>/dev/null || true

now_epoch=$(date +%s 2>/dev/null || echo 0)
if [ "$now_epoch" -lt 1700000000 ] 2>/dev/null; then
    log "⏳ Đồng hồ chưa đồng bộ NTP (epoch=$now_epoch) -> Tạm hoãn gửi SMS để tránh sai khung giờ vàng."
    exit 0
fi

ensure_schedule_initialized "$now_epoch"
today=$(ict_date_for_epoch "$now_epoch")

# 3. Durable Per-(ICCID, ICT Date) Anti-Double-Send Circuit Breaker
is_tx_consumed_today() {
    [ -f "${DOANDUY_RUN_DIR:-/var/run/doanduy}/sms_scheduled_sent_${today}_${cur_iccid}" ] && return 0
    local lrow lph
    lrow=$(ledger_get "$today" "$cur_iccid" || true)
    if [ -n "$lrow" ]; then
        lph=$(printf '%s' "$lrow" | cut -d'|' -f3)
        case "$lph" in
            submitting|pkg_armed|awaiting_confirmation|confirm_pending|confirm_submitting|y_armed|submitted|renewed|uncertain|AMBIGUOUS_HOLD) return 0 ;;
        esac
    fi
    if [ "$ST_LAST_TX_DATE" = "$today" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ]; then
        case "$ST_LAST_TX_PHASE" in
            submitting|pkg_armed|awaiting_confirmation|confirm_pending|confirm_submitting|y_armed|submitted|renewed|uncertain|AMBIGUOUS_HOLD) return 0 ;;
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

load_renew_pair() {
    local p="" d=""
    p=$(printf '%s' "$ST_RENEW_PKG" | tr -cd 'a-zA-Z0-9 _-' | sed 's/^[ \t]*//;s/[ \t]*$//')
    d=$(printf '%s' "$ST_RENEW_DEST" | tr -cd '0-9+')
    if [ -n "$p" ] && [ -n "$d" ]; then
        renew_pkg="$p"
        renew_dest="$d"
        return 0
    fi
    # Backward-compatible fallback reader for existing installs prior to atomic pair publication
    p=""
    d=""
    [ -f "$PKG_FILE" ] && p=$(cat "$PKG_FILE" 2>/dev/null | tr -cd 'a-zA-Z0-9 _-' | sed 's/^[ \t]*//;s/[ \t]*$//')
    [ -f "$DEST_FILE" ] && d=$(cat "$DEST_FILE" 2>/dev/null | tr -cd '0-9+')
    renew_pkg="${p:-5G150N}"
    renew_dest="${d:-191}"
}
load_renew_pair

target_epoch="$ST_NEXT_EPOCH"
target_hhmmss="$ST_NEXT_HHMMSS"
_renew_write_tmp_safe /tmp/daily_renew_schedule.dat "${ST_NEXT_DATE}|${target_epoch}|${target_hhmmss}" 2>/dev/null || true
_renew_write_tmp_safe /tmp/next_vip_renew_schedule.txt "${target_hhmmss} ngày ${ST_NEXT_DATE}" 2>/dev/null || true
_renew_write_tmp_safe /tmp/sms_next_send_epoch "$target_epoch" 2>/dev/null || true
_renew_write_tmp_safe /tmp/sms_next_wake_epoch "$(( target_epoch - 120 ))" 2>/dev/null || true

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

# Scheduled run early circuit-breaker check (NEVER short-circuit pending crash recovery hooks — including submitting+PKG_ACK_FILE, manual cross-midnight, & ledger-only confirm_pending!)
if [ "$is_manual" -ne 1 ] && [ "$is_verify" -ne 1 ]; then
    _pending_rec=0
    [ -n "$ST_RADIO_REC_IFACE" ] && _pending_rec=1
    { { [ "$ST_LAST_TX_PHASE" = "submitting" ] || [ "$ST_LAST_TX_PHASE" = "pkg_armed" ]; } && [ -f "$PKG_ACK_FILE" ]; } && _pending_rec=1
    inflight_y_is_running && _pending_rec=1
    [ "$ST_LAST_TX_PHASE" = "y_armed" ] && _pending_rec=1
    [ "$ST_LAST_TX_PHASE" = "confirm_pending" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ] && { [ "$ST_LAST_TX_DATE" = "$today" ] || [ "${ST_LAST_TX_MANUAL:-0}" = "1" ]; } && _pending_rec=1
    if [ "$_pending_rec" -eq 0 ] && { inflight_pkg_is_running || inflight_y_is_running; }; then
        _pending_rec=1
    fi
    if [ "$_pending_rec" -eq 0 ]; then
        _lrow_pre=$(ledger_get "${ST_LAST_TX_DATE:-$today}" "$cur_iccid" || true)
        [ -n "$_lrow_pre" ] && [ "$(printf '%s' "$_lrow_pre" | cut -d'|' -f3)" = "confirm_pending" ] && _pending_rec=1
    fi
    if [ "$_pending_rec" -eq 0 ] && is_tx_consumed_today; then
        mkdir -p "${DOANDUY_RUN_DIR:-/var/run/doanduy}" 2>/dev/null && chmod 700 "${DOANDUY_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
        _renew_write_tmp_safe "${DOANDUY_RUN_DIR:-/var/run/doanduy}/sms_scheduled_sent_${today}_${cur_iccid}" "$today" 2>/dev/null || true
        exit 0
    fi
    locked_slot_epoch="$ST_NEXT_EPOCH"
    locked_slot_sec="$ST_NEXT_SEC"
fi

port_sysfs=$(resolve_port_sysfs "$port" || true)

# Unified AT-locked submission for BOTH PCIe & USB on ONE open FD (checks ICCID + sysfs + deadline right before Ctrl-Z!)
LAST_SUBMIT_EPOCH=0
LAST_ACK_EPOCH=0
LAST_ACK_MSEC=0
LAST_ACK_MONO_MS=0
LAST_ACK_ANCHOR_CS=0
LAST_ACK_BOOT_ID=""
locked_verify_and_send() {
    local dest="$1" text="$2" exp_iccid="$3" deadline_ep="${4:-0}" ack_marker="${5:-}" ack_tx_id="${6:-}" inflight_lock="${7:-}"
    local out="" rc=0 sub_ts="" ack_ts="" ack_ms="" ack_mono="" ack_cs="" anchor_cs="" ack_bid=""
    LAST_SUBMIT_EPOCH=0
    LAST_ACK_EPOCH=0
    LAST_ACK_MSEC=0
    LAST_ACK_MONO_MS=0
    LAST_ACK_ANCHOR_CS=0
    LAST_ACK_BOOT_ID=""
    [ -n "$port" ] && [ -c "$port" ] && [ -x /usr/bin/read_pcie_sms.lua ] || return 1
    set -- -p "$port" --expect-iccid "$exp_iccid" --deadline "$deadline_ep" --send "$dest" "$text"
    [ -n "$port_sysfs" ] && set -- "$@" --expect-sysfs "$port_sysfs"
    [ -n "$ack_marker" ] && set -- "$@" --on-ack-marker "$ack_marker"
    [ -n "$ack_tx_id" ] && set -- "$@" --ack-tx-id "$ack_tx_id"
    if [ -n "$inflight_lock" ] && command -v flock >/dev/null 2>&1; then
        rc=0
        # Acquire sender ownership FD 7 BEFORE closing worker lock FD 8 (eliminates crash handoff gap!)
        out=$( (
            { command exec 7>>"$inflight_lock"; } 2>/dev/null || exit 75
            flock -x -n 7 2>/dev/null || exit 75
            { command exec 3>&- 4>&- 5>&- 6>&- 8>&- 9>&-; } 2>/dev/null || true
            _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE"
            export _DOANDUY_TTY_LEASE_OWNED
            if command -v modem_lock_run >/dev/null 2>&1; then
                exec modem_lock_run /usr/bin/read_pcie_sms.lua "$@"
            else
                exec /usr/bin/read_pcie_sms.lua "$@"
            fi
        ) 2>&1 ) || rc=$?
    elif command -v modem_lock_run >/dev/null 2>&1; then
        rc=0
        out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE"; export _DOANDUY_TTY_LEASE_OWNED; exec modem_lock_run /usr/bin/read_pcie_sms.lua "$@" ) 2>&1 ) || rc=$?
    else
        rc=0
        out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE"; export _DOANDUY_TTY_LEASE_OWNED; exec /usr/bin/read_pcie_sms.lua "$@" ) 2>&1 ) || rc=$?
    fi
    if [ "$rc" -eq 0 ]; then
        sub_ts=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^ts=[0-9]+$/){sub(/^ts=/,"",$i); print $i; exit}}')
        ack_ts=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^ack_ts=[0-9]+$/){sub(/^ack_ts=/,"",$i); print $i; exit}}')
        ack_ms=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^ack_msec=[0-9]+$/){sub(/^ack_msec=/,"",$i); print $i; exit}}')
        ack_mono=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^ack_mono_ms=[0-9]+$/){sub(/^ack_mono_ms=/,"",$i); print $i; exit}}')
        ack_cs=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^ack_mono_cs=[0-9]+$/){sub(/^ack_mono_cs=/,"",$i); print $i; exit}}')
        anchor_cs=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^anchor_cs=[0-9]+$/){sub(/^anchor_cs=/,"",$i); print $i; exit}}')
        ack_bid=$(printf '%s\n' "$out" | awk '{for(i=1;i<=NF;i++) if($i~/^boot_id=[A-Za-z0-9._-]+$/){sub(/^boot_id=/,"",$i); print $i; exit}}')
        if [ -z "$anchor_cs" ] && [ -n "$ack_cs" ]; then
            ack_cs=$(_parse_dec_uint "$ack_cs" 0) || ack_cs=0
            [ "$ack_cs" -gt 0 ] && anchor_cs=$(( ack_cs + 2 ))
        fi
        if [ -z "$anchor_cs" ] && [ -n "$ack_mono" ]; then
            ack_mono=$(_parse_dec_uint "$ack_mono" 0) || ack_mono=0
            [ "$ack_mono" -gt 0 ] && anchor_cs=$(( (ack_mono / 10) + 2 ))
        fi
        anchor_cs=$(_parse_dec_uint "${anchor_cs:-0}" 0) || anchor_cs=0
        if [ -z "$sub_ts" ] || [ "$sub_ts" -lt 1700000000 ] 2>/dev/null || [ "$anchor_cs" -le 0 ] 2>/dev/null; then
            # Fail closed if sender omitted submission epoch or monotonic centisecond ACK anchor!
            LAST_SUBMIT_EPOCH=0
            LAST_ACK_EPOCH=0
            LAST_ACK_MSEC=0
            LAST_ACK_MONO_MS=0
            LAST_ACK_ANCHOR_CS=0
            LAST_ACK_BOOT_ID=""
            return 124
        fi
        LAST_SUBMIT_EPOCH="$sub_ts"
        if [ -n "$ack_ts" ] && [ "$ack_ts" -ge "$sub_ts" ] 2>/dev/null; then
            LAST_ACK_EPOCH="$ack_ts"
            LAST_ACK_MSEC="${ack_ms:-999}"
        else
            LAST_ACK_EPOCH="$sub_ts"
            LAST_ACK_MSEC="999"
        fi
        LAST_ACK_ANCHOR_CS="$anchor_cs"
        LAST_ACK_MONO_MS="${ack_mono:-$(( anchor_cs * 10 ))}"
        LAST_ACK_BOOT_ID="${ack_bid:-$(boot_id_now)}"
    fi
    return "$rc"
}

# Retry ONLY pre-execution AT lock contention (exit 75, command never ran) within the original deadline
submit_with_lock_retry() {
    local dest="$1" text="$2" exp_iccid="$3" deadline_ep="${4:-0}" ack_marker="${5:-}" ack_tx_id="${6:-}" inflight_lock="${7:-}"
    local rc=75 attempt=0 max_att="${SMS_LOCK_RETRY_MAX:-6}" delay_s="${SMS_LOCK_RETRY_DELAY:-2}" now_r=0
    [ "$deadline_ep" -gt 0 ] 2>/dev/null && max_att="${SMS_LOCK_RETRY_MAX:-20}"
    while [ "$attempt" -lt "$max_att" ]; do
        attempt=$((attempt + 1))
        if [ "$deadline_ep" -gt 0 ] 2>/dev/null; then
            now_r=$(date +%s 2>/dev/null || echo 0)
            [ "$now_r" -ge "$((deadline_ep - 2))" ] && return 78
        fi
        rc=0
        locked_verify_and_send "$dest" "$text" "$exp_iccid" "$deadline_ep" "$ack_marker" "$ack_tx_id" "$inflight_lock" || rc=$?
        [ "$rc" -ne 75 ] && return "$rc"
        if [ "$attempt" -lt "$max_att" ]; then
            if [ "$deadline_ep" -gt 0 ] 2>/dev/null; then
                now_r=$(date +%s 2>/dev/null || echo 0)
                [ "$((now_r + delay_s))" -ge "$((deadline_ep - 2))" ] && return 78
            fi
            log "⏳ Khóa AT đang bận trước khi gửi [${text}] (rc=75, chưa phát SMS) — thử lại lần ${attempt}/${max_att}..."
            sleep "$delay_s"
        fi
    done
    return 75
}

# ==============================================================================
# 4. DIRECT MULTI-SIM RENEWAL FLOW (NO INBOX CHECK: PKG -> SLEEP 4 -> Y -> SLEEP 10 -> CFUN 4/1 + IFUP)
# ==============================================================================
# Acquire owned exclusive kernel flock guard (bounded wait up to 10s for quick shared readers; blocks dialer/watchdog/RPC interleaving!)
acquire_renew_guard_lock
acquire_tty_lease_lock "$port" || exit 75

# Crash/restart recovery hook #2: RUNS FOR BOTH SCHEDULED AND MANUAL INVOCATIONS (even across ICT midnight!)
# Strictly binds PKG_ACK_FILE to (submitting/pkg_armed, ICCID, TX_ID); R6 P1-03 unlinks receipt ONLY on explicit rc=0 + save_state!
load_state
if [ "$ST_LAST_TX_PHASE" = "submitting" ] || [ "$ST_LAST_TX_PHASE" = "pkg_armed" ]; then
    _h2_pr=0
    probe_inflight_and_receipt "$INFLIGHT_PKG_LOCK" "$PKG_ACK_FILE" "$ST_LAST_TX_ICCID" "$ST_LAST_TX_ID" 18 || _h2_pr=$?
    if [ "$_h2_pr" -eq 2 ]; then
        log "⏳ [Recovery] Tiến trình gửi gói tin vẫn đang chạy (giữ khóa in-flight FD 7) — giữ nguyên trạng thái ${ST_LAST_TX_PHASE}!"
        { command exec 3>&- 4>&-; } 2>/dev/null || true
        exit 2
    elif [ "$_h2_pr" -eq 3 ]; then
        log "❌ [Recovery] Biên nhận gói tin có trên đĩa nhưng fsync tệp/thư mục dưới FD 7 thất bại — giữ nguyên ${ST_LAST_TX_PHASE} (fail closed)!"
        { command exec 3>&- 4>&-; } 2>/dev/null || true
        exit 2
    elif [ "$_h2_pr" -eq 0 ]; then
        _h2_cd=$(effective_confirm_delay)
        _h2_cur_bid=$(boot_id_now)
        ST_LAST_TX_PHASE="confirm_pending"
        [ -n "$ST_LAST_TX_DATE" ] || ST_LAST_TX_DATE="$today"
        ST_LAST_TX_EPOCH="${ACK_SUB_TS:-$ACK_TS}"
        ST_CONFIRM_DEADLINE=$(( ACK_TS + 90 ))
        ST_CONFIRM_NOT_BEFORE=$(( ACK_TS + _h2_cd + 1 ))
        if [ -n "$ACK_BOOT_ID" ] && [ "$ACK_BOOT_ID" = "$_h2_cur_bid" ] && [ "${ACK_ANCHOR_CS:-0}" -gt 0 ] 2>/dev/null; then
            ST_CONFIRM_ANCHOR_CS="$ACK_ANCHOR_CS"
            ST_CONFIRM_NOT_BEFORE_CS=$(mono_add_sec_cs "$ACK_ANCHOR_CS" "$_h2_cd")
            ST_CONFIRM_ACK_MONO_MS="${ACK_MONO_MS:-$(( ACK_ANCHOR_CS * 10 ))}"
            ST_CONFIRM_NOT_BEFORE_MONO_MS="$(( ST_CONFIRM_NOT_BEFORE_CS * 10 ))"
            ST_CONFIRM_FLOOR_VER="2"
            ST_CONFIRM_BOOT_ID="$ACK_BOOT_ID"
        else
            ST_CONFIRM_ANCHOR_CS="0"
            ST_CONFIRM_NOT_BEFORE_CS="0"
            ST_CONFIRM_NOT_BEFORE_MONO_MS="0"
            ST_CONFIRM_ACK_MONO_MS="0"
            ST_CONFIRM_FLOOR_VER=""
            ST_CONFIRM_BOOT_ID="$ACK_BOOT_ID"
        fi
        if save_state; then
            rm -f "$PKG_ACK_FILE" 2>/dev/null || true
        else
            log "❌ [Recovery] Lưu bền vững confirm_pending thất bại — giữ lại biên nhận gói tin để thử lại!"
            { command exec 3>&- 4>&-; } 2>/dev/null || true
            exit 2
        fi
    elif [ -e "$PKG_ACK_FILE" ]; then
        log "⏳ [Recovery] Biên nhận gói tin còn trên đĩa nhưng chưa khớp/xác nhận (pr=${_h2_pr}) — giữ nguyên biên nhận & ${ST_LAST_TX_PHASE}!"
        { command exec 3>&- 4>&-; } 2>/dev/null || true
        exit 2
    else
        _h2_ldate="${ST_LAST_TX_DATE:-$today}"
        _h2_lrow=$(ledger_get "$_h2_ldate" "${ST_LAST_TX_ICCID:-$cur_iccid}" || true)
        if [ -n "$_h2_lrow" ] && [ "$(printf '%s' "$_h2_lrow" | cut -d'|' -f3)" = "confirm_pending" ]; then
            _h2_ep=$(printf '%s' "$_h2_lrow" | cut -d'|' -f4 | tr -cd '0-9')
            _h2_pk=$(printf '%s' "$_h2_lrow" | cut -d'|' -f5)
            _h2_ds=$(printf '%s' "$_h2_lrow" | cut -d'|' -f6)
            _h2_cd=$(effective_confirm_delay)
            [ -n "$_h2_ep" ] || _h2_ep="$(date +%s 2>/dev/null || echo 0)"
            ST_LAST_TX_PHASE="confirm_pending"
            [ -n "$ST_LAST_TX_ICCID" ] || ST_LAST_TX_ICCID="$cur_iccid"
            ST_LAST_TX_DATE="$_h2_ldate"
            ST_LAST_TX_EPOCH="$_h2_ep"
            [ -n "$_h2_pk" ] && ST_LAST_TX_PKG="$_h2_pk"
            [ -n "$_h2_ds" ] && ST_LAST_TX_DEST="$_h2_ds"
            ST_CONFIRM_DEADLINE=$(( _h2_ep + 90 ))
            ST_CONFIRM_NOT_BEFORE=$(( _h2_ep + _h2_cd + 1 ))
            # Ledger-only evidence lacks ACK clock: force fresh full monotonic wait!
            ST_CONFIRM_ANCHOR_CS="0"
            ST_CONFIRM_NOT_BEFORE_CS="0"
            ST_CONFIRM_NOT_BEFORE_MONO_MS="0"
            ST_CONFIRM_BOOT_ID=""
            save_state || true
        else
            # Grok M5: Post-exit FD 7 free and NO receipt after PKG_ARMED/submitting -> AMBIGUOUS_HOLD (zero double-send!)
            ST_LAST_TX_PHASE="AMBIGUOUS_HOLD"
            ST_LAST_TX_MSG="Phiên trước ngắt sau khi vũ trang gửi ${ST_LAST_TX_PKG:-SMS} chưa có +CMGS ACK — khóa AMBIGUOUS_HOLD"
            [ -n "$ST_LAST_TX_ICCID" ] && ledger_upsert "$_h2_ldate" "$ST_LAST_TX_ICCID" "AMBIGUOUS_HOLD" "${ST_LAST_TX_EPOCH:-$(date +%s 2>/dev/null || echo 0)}" "${ST_LAST_TX_PKG:-$renew_pkg}" "${ST_LAST_TX_DEST:-191}" "" "$ST_LAST_TX_MSG" "$ST_LAST_TX_ID" || true
            save_state || true
            log "🛡️ [Recovery] Không có biên nhận ACK sau khi thoát PKG_ARMED -> chuyển AMBIGUOUS_HOLD, chặn gửi đúp!"
            { command exec 3>&- 4>&-; } 2>/dev/null || true
            exit 2
        fi
    fi
elif [ -f "$PKG_ACK_FILE" ]; then
    case "$ST_LAST_TX_PHASE" in
        confirm_pending|submitted|renewed|idle)
            inflight_pkg_is_running || rm -f "$PKG_ACK_FILE" 2>/dev/null || true
            ;;
    esac
fi

# Block any new send if an unexpired radio recovery or in-flight/ambiguous transaction is active!
now_h2=$(date +%s 2>/dev/null || echo 0)
if [ -n "$ST_RADIO_REC_IFACE" ] || inflight_y_is_running || inflight_pkg_is_running; then
    log "🛡️ [Pending Guard] Đang có phiên phục hồi radio/SMS in-flight chưa hoàn tất — chặn gửi mới để tránh ghi đè!"
    exit 2
fi
if [ "$ST_LAST_TX_PHASE" = "submitting" ] || [ "$ST_LAST_TX_PHASE" = "pkg_armed" ] || [ "$ST_LAST_TX_PHASE" = "confirm_submitting" ] || [ "$ST_LAST_TX_PHASE" = "y_armed" ] || [ "$ST_LAST_TX_PHASE" = "AMBIGUOUS_HOLD" ]; then
    _h2_age=$(( now_h2 - ${ST_LAST_TX_EPOCH:-0} ))
    if [ "$ST_LAST_TX_PHASE" = "AMBIGUOUS_HOLD" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ] && [ "$is_force_override" -ne 1 ]; then
        log "🛡️ [Pending Guard] Đang ở trạng thái AMBIGUOUS_HOLD (chống gửi đúp) — chặn gửi gói mới!"
        exit 2
    elif [ "${ST_LAST_TX_EPOCH:-0}" -ge 1700000000 ] 2>/dev/null && [ "$_h2_age" -ge 0 ] && [ "$_h2_age" -lt 120 ]; then
        log "🛡️ [Pending Guard] Đang có giao dịch [${ST_LAST_TX_PHASE}] chưa hết hạn (${_h2_age}s, tx_date=${ST_LAST_TX_DATE}) — chặn gửi gói mới!"
        exit 2
    fi
fi

resume_y_only=0
TX_DATE="$today"
TX_ID=""
if [ "$ST_LAST_TX_PHASE" = "confirm_pending" ]; then
    now_r_chk=$(date +%s 2>/dev/null || echo 0)
    _eff_y_dl="${ST_CONFIRM_DEADLINE:-0}"
    # Only clamp to the 05:40:00 golden-window hard cutoff for SCHEDULED renewals — NEVER clamp interrupted MANUAL renewals (even across ICT midnight)!
    if [ "${ST_LAST_TX_MANUAL:-0}" != "1" ]; then
        _rec_mid=$(ict_midnight_epoch "${ST_LAST_TX_EPOCH:-$now_r_chk}")
        _rec_hard_end=$(( _rec_mid + MAX_SEC ))
        [ "$_eff_y_dl" -gt "$_rec_hard_end" ] 2>/dev/null && _eff_y_dl="$_rec_hard_end"
    fi
    if [ "$_eff_y_dl" -gt 0 ] 2>/dev/null && [ "$now_r_chk" -le "$(( _eff_y_dl - 2 ))" ] 2>/dev/null; then
        # Unexpired confirm_pending transaction (today OR across midnight!): resolve for matching SIM+pkg, or BLOCK fresh package!
        if [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ] && \
           { [ "$is_manual" -eq 0 ] || { [ "$is_force_override" -ne 1 ] && { [ -z "$expect_pkg_arg" ] || [ "$expect_pkg_arg" = "${ST_LAST_TX_PKG:-$renew_pkg}" ]; }; }; }; then
            resume_y_only=1
            TX_DATE="${ST_LAST_TX_DATE:-$today}"
            TX_ID="$ST_LAST_TX_ID"
            ST_CONFIRM_DEADLINE="$_eff_y_dl"
            _eff_nb="${ST_CONFIRM_NOT_BEFORE:-0}"
            _res_cd=$(effective_confirm_delay)
            # P1-15: Only trust saved monotonic floor if FLOOR_VER=2 with validated ACK anchor; legacy journals wait fresh full floor!
            _eff_nb_cs="0"
            _eff_bid=""
            if [ "${ST_CONFIRM_FLOOR_VER:-}" = "2" ]; then
                if [ "${ST_CONFIRM_ANCHOR_CS:-0}" -gt 0 ] 2>/dev/null; then
                    _res_floor_cs=$(mono_add_sec_cs "$ST_CONFIRM_ANCHOR_CS" "$_res_cd") || _res_floor_cs="0"
                    _eff_nb_cs=$(mono_max_cs "${ST_CONFIRM_NOT_BEFORE_CS:-0}" "$_res_floor_cs")
                    _eff_bid="${ST_CONFIRM_BOOT_ID:-}"
                elif [ "${ST_CONFIRM_ACK_MONO_MS:-0}" -gt 0 ] 2>/dev/null; then
                    _res_ack_cs=$(( (ST_CONFIRM_ACK_MONO_MS / 10) + 2 ))
                    _eff_nb_cs=$(mono_add_sec_cs "$_res_ack_cs" "$_res_cd") || _eff_nb_cs="0"
                    _eff_bid="${ST_CONFIRM_BOOT_ID:-}"
                fi
            fi
            mono_wait_until "$_eff_nb_cs" "$_eff_nb" "$(( _res_cd + 2 ))" "$_eff_bid" "$_res_cd" || {
                log "❌ [Recovery] Đồng hồ/chờ đơn điệu (>=${_res_cd}s) thất bại trước khi gửi bù Y — dừng an toàn!"
                exit 1
            }
            log "🔁 [Recovery] Phục hồi Pha 2 (gửi xác nhận Y) trong hạn (${_eff_y_dl}, manual=${ST_LAST_TX_MANUAL:-0}, tx_date=${TX_DATE}) sau khi tiến trình trước bị ngắt!"
        else
            log "🛡️ [Pending Guard] Đang có phiên confirm_pending chưa hết hạn (ICCID=${ST_LAST_TX_ICCID}, pkg=${ST_LAST_TX_PKG}, deadline=${_eff_y_dl}) — chặn gửi gói mới!"
            exit 2
        fi
    else
        ST_LAST_TX_PHASE="uncertain"
        ST_CONFIRM_DEADLINE=""
        ST_CONFIRM_NOT_BEFORE=""
        ST_CONFIRM_NOT_BEFORE_CS=""
        ST_CONFIRM_ANCHOR_CS=""
        ST_CONFIRM_NOT_BEFORE_MONO_MS=""
        ST_CONFIRM_BOOT_ID=""
        ST_LAST_TX_MSG="Phiên trước bị ngắt sau khi gửi ${ST_LAST_TX_PKG} và đã quá hạn gửi Y — dừng chống gửi đúp"
        save_state
        [ -n "$ST_LAST_TX_ICCID" ] && ledger_upsert "${ST_LAST_TX_DATE:-$today}" "$ST_LAST_TX_ICCID" "uncertain" "${ST_LAST_TX_EPOCH:-$now_r_chk}" "${ST_LAST_TX_PKG:-$renew_pkg}" "${ST_LAST_TX_DEST:-191}" "" "$ST_LAST_TX_MSG" || true
        log "⚠️ [Recovery] Quá hạn gửi bù Y sau gián đoạn -> Đánh dấu uncertain."
        if [ "$is_manual" -eq 0 ]; then
            exit 0
        elif [ "$is_force_override" -ne 1 ] && [ "$ST_LAST_TX_DATE" = "$today" ] && [ "$ST_LAST_TX_ICCID" = "$cur_iccid" ]; then
            exit 2
        fi
    fi
fi

rm -f /tmp/sms_insufficient_funds /tmp/sms_renew_success 2>/dev/null
before_fps=""
confirm_fps=""

# Wait up to scheduled second if we woke up early during the 60s preparation margin
if [ "$is_manual" -ne 1 ] && [ "$resume_y_only" -ne 1 ]; then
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
load_renew_pair
now_epoch=$(date +%s 2>/dev/null || echo 0)
today=$(ict_date_for_epoch "$now_epoch")
if [ "$now_epoch" -lt 1700000000 ] 2>/dev/null; then
    log "⏭️ Dừng ngay sát biên gửi: đồng hồ NTP không hợp lệ ($now_epoch)."
    exit 0
fi
if [ "$renew_dest" != "191" ]; then
    log "🔒 DỪNG GỬI SMS: Số nhận tự động phải là 191 (hiện tại: ${renew_dest})!"
    exit 1
fi
if [ -n "$expect_pkg_arg" ] && [ "$renew_pkg" != "$expect_pkg_arg" ]; then
    log "🔒 DỪNG GỬI SMS: Cú pháp đã thay đổi trước khi vào khóa (${expect_pkg_arg} -> ${renew_pkg})!"
    exit 1
fi
if [ -n "$expect_dest_arg" ] && [ "$renew_dest" != "$expect_dest_arg" ]; then
    log "🔒 DỪNG GỬI SMS: Số nhận đã thay đổi trước khi vào khóa (${expect_dest_arg} -> ${renew_dest})!"
    exit 1
fi
if [ "$is_manual" -ne 1 ] && [ "$resume_y_only" -ne 1 ]; then
    if [ "$ST_NEXT_EPOCH" != "$locked_slot_epoch" ]; then
        log "⏭️ Dừng ngay sát biên gửi: lịch đã thay đổi (${locked_slot_epoch} -> ${ST_NEXT_EPOCH})."
        exit 0
    fi
    slot_mid=$(( locked_slot_epoch - locked_slot_sec ))
    slot_win_end=$(( slot_mid + MAX_START_SEC ))
    slot_deadline=$(( locked_slot_epoch + 300 ))
    [ "$slot_win_end" -lt "$slot_deadline" ] && slot_deadline="$slot_win_end"
    if [ "$now_epoch" -lt "$locked_slot_epoch" ] || [ "$now_epoch" -gt "$slot_deadline" ]; then
        log "⏭️ Dừng ngay sát biên gửi: đồng hồ ($now_epoch) vượt cửa sổ [${locked_slot_epoch}..${slot_deadline}] (cutoff 05:38:30)."
        [ "$now_epoch" -gt "$slot_deadline" ] && commit_tomorrow_roll "$now_epoch"
        exit 0
    fi
    if is_tx_consumed_today; then
        mkdir -p "${DOANDUY_RUN_DIR:-/var/run/doanduy}" 2>/dev/null && chmod 700 "${DOANDUY_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
        _renew_write_tmp_safe "${DOANDUY_RUN_DIR:-/var/run/doanduy}/sms_scheduled_sent_${today}_${cur_iccid}" "$today" 2>/dev/null || true
        exit 0
    fi
fi
verify_iccid=$(read_live_iccid "$port")
if [ -z "$verify_iccid" ] || [ "$verify_iccid" != "$cur_iccid" ] || { [ -n "$expect_iccid_arg" ] && [ "$verify_iccid" != "$expect_iccid_arg" ]; }; then
    log "🔒 DỪNG GỬI SMS: ICCID tại biên gửi ($(mask_iccid "$verify_iccid")) không khớp SIM đã xác thực (${masked_cur_iccid})!"
    exit 1
fi
# Bind target WWAN interface, physical card identity & unique modem IMEI AT SUBMISSION TIME before Phase 1!
port_sysfs=$(resolve_port_sysfs "$port" || true)
BOUND_IMEI=""
if [ -x /usr/bin/read_pcie_sms.lua ] && [ -c "$port" ]; then
    for _im_try in 1 2; do
        _bi_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE"; export _DOANDUY_TTY_LEASE_OWNED; if command -v modem_lock_run >/dev/null 2>&1; then exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 3000 --at "AT+CGSN"; else exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 3000 --at "AT+CGSN"; fi ) 2>/dev/null || true )
        BOUND_IMEI=$(printf '%s' "$_bi_out" | grep -oE '[0-9]{15}' | head -n 1)
        [ -n "$BOUND_IMEI" ] && break
        _bi_out=$( ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _DOANDUY_TTY_LEASE_OWNED="$TTY_LEASE_BASE"; export _DOANDUY_TTY_LEASE_OWNED; if command -v modem_lock_run >/dev/null 2>&1; then exec timeout 4 modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 3000 --at "ATI"; else exec timeout 4 /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 3000 --at "ATI"; fi ) 2>/dev/null || true )
        BOUND_IMEI=$(printf '%s' "$_bi_out" | grep -oE '[0-9]{15}' | head -n 1)
        [ -n "$BOUND_IMEI" ] && break
    done
fi
bind_target_wwan_for_port "$port" "$port_sysfs" || true
_sub_own_rc=0
[ -n "$BOUND_IFACE" ] && _p3_profile_owns_slot "$BOUND_IFACE" "$BOUND_SLOT" 1 "$BOUND_CARD_ID" || _sub_own_rc=$?
if [ -z "$BOUND_IFACE" ] || [ "$_sub_own_rc" -ne 0 ]; then
    log "🔒 DỪNG GỬI SMS (manual=${is_manual}, resume=${resume_y_only}): Không xác nhận được quyền sở hữu duy nhất của profile WWAN (${BOUND_IFACE:-none}) với khe ${BOUND_SLOT:-unknown} của cổng AT ${port} — từ chối gửi SMS!"
    exit 1
fi
# Add P1 #4: Journal whether bound profile is administratively enabled BEFORE Phase 3 so bounce honors administrative state!
BOUND_PROTO_ENABLED="0"
if renew_iface_admin_enabled "$BOUND_IFACE"; then
    BOUND_PROTO_ENABLED="1"
fi

if [ "$resume_y_only" -eq 1 ]; then
    TX_ICCID="$cur_iccid"
    TX_ID="$ST_LAST_TX_ID"
    TX_EPOCH="${ST_LAST_TX_EPOCH:-$now_epoch}"
    TX_PKG="${ST_LAST_TX_PKG:-$renew_pkg}"
    TX_DEST="191"
    TX_BASE_FPS=""
    y_deadline="$ST_CONFIRM_DEADLINE"
else
    # Durability barrier BEFORE handing SMS to modem (persisted to BOTH per-ICCID ledger and state!)
    # Grant 10s AT prep+submit budget from slot_deadline (strictly <= 05:38:40, reserving 80s = >1 full cron tick before 05:40:00!)
    send_deadline=0
    if [ "$is_manual" -ne 1 ]; then
        send_deadline="$(( slot_deadline + 10 ))"
    fi
    TX_ICCID="$cur_iccid"
    TX_ID=$(gen_tx_id)
    TX_DATE="$today"
    TX_EPOCH="$now_epoch"
    TX_PKG="$renew_pkg"
    TX_DEST="$renew_dest"
    TX_BASE_FPS=""
    TX_PHASE="pkg_armed"
    clear_last_radio_result_state
    ST_LAST_TX_ICCID="$cur_iccid"
    ST_LAST_TX_ID="$TX_ID"
    ST_LAST_TX_DATE="$today"
    ST_LAST_TX_EPOCH="$now_epoch"
    ST_LAST_TX_PKG="$renew_pkg"
    ST_LAST_TX_DEST="$renew_dest"
    ST_LAST_TX_PHASE="pkg_armed"
    ST_LAST_TX_MANUAL="$is_manual"
    ST_CONFIRM_DEADLINE=""
    ST_CONFIRM_NOT_BEFORE=""
    ST_CONFIRM_NOT_BEFORE_CS=""
    ST_CONFIRM_ANCHOR_CS=""
    ST_CONFIRM_NOT_BEFORE_MONO_MS=""
    ST_CONFIRM_BOOT_ID=""
    ST_LAST_TX_MSG="Đang vũ trang gửi ${renew_pkg} tới ${renew_dest} qua ${port}"
    ST_LAST_TX_BEFORE_FP=""
    ledger_upsert "$today" "$cur_iccid" "pkg_armed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG" "$TX_ID" && save_state || {
        log "❌ Không thể ghi bền vững trạng thái pkg_armed trước khi gửi — dừng an toàn!"
        exit 1
    }

    log "⚡ [Pha 1/3] Gửi trực tiếp SMS [${renew_pkg}] tới [${renew_dest}] qua cổng [${port}] (SIM mặc định ${masked_cur_iccid}, WWAN gắn kết: ${BOUND_IFACE:-unbound}, không cần đọc hộp thư)..."
    send_rc=0
    submit_with_lock_retry "$renew_dest" "$renew_pkg" "$cur_iccid" "$send_deadline" "$PKG_ACK_FILE" "$TX_ID" "$INFLIGHT_PKG_LOCK" || send_rc=$?
    # P1-03: NEVER inspect/promote receipt without acquiring FD 7 AND completing verified file+dir fsync under FD 7!
    _pkg_pr=1
    if [ "$send_rc" -ne 0 ]; then
        _pkg_pr=0
        probe_inflight_and_receipt "$INFLIGHT_PKG_LOCK" "$PKG_ACK_FILE" "$cur_iccid" "$TX_ID" 5 || _pkg_pr=$?
        if [ "$_pkg_pr" -eq 0 ]; then
            LAST_SUBMIT_EPOCH="${ACK_SUB_TS:-$ACK_TS}"
            LAST_ACK_EPOCH="$ACK_TS"
            LAST_ACK_MSEC="999"
            LAST_ACK_ANCHOR_CS="${ACK_ANCHOR_CS:-0}"
            [ "${LAST_ACK_ANCHOR_CS:-0}" -le 0 ] 2>/dev/null && [ "${ACK_MONO_MS:-0}" -gt 0 ] 2>/dev/null && LAST_ACK_ANCHOR_CS=$(( (ACK_MONO_MS / 10) + 2 ))
            LAST_ACK_MONO_MS="${ACK_MONO_MS:-$(( LAST_ACK_ANCHOR_CS * 10 ))}"
            LAST_ACK_BOOT_ID="$ACK_BOOT_ID"
            send_rc=0
        fi
    fi
    if [ "$send_rc" -ne 0 ] && { [ "$_pkg_pr" -eq 2 ] || [ "$_pkg_pr" -eq 3 ] || [ -e "$PKG_ACK_FILE" ]; }; then
        # R6 P1-03: Retain receipt & pkg_armed state so next tick retries import — NEVER unlink receipt or send Y!
        ST_LAST_TX_PHASE="pkg_armed"
        ST_LAST_TX_MSG="Biên nhận gói ${renew_pkg} đang chờ nhập (rc=${send_rc}, pr=${_pkg_pr}) — giữ nguyên biên nhận"
        ledger_upsert "$today" "$cur_iccid" "pkg_armed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG" "$TX_ID" || true
        save_state || true
        log "⏳ [P1-03] Giữ nguyên biên nhận gói tin và trạng thái pkg_armed (rc=${send_rc}, pr=${_pkg_pr}) — không xóa biên nhận, không gửi Y!"
        exit 1
    elif [ "$send_rc" -eq 77 ] || [ "$send_rc" -eq 79 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="SIM/thiết bị thay đổi ngay trong khóa AT trước khi gửi — đã hủy an toàn (0 SMS)"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
        save_state
        log "🔒 [ABORT-${send_rc}] SIM/thiết bị thay đổi ngay trước khi gửi — chưa gửi SMS!"
        exit 1
    elif [ "$send_rc" -eq 78 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="Quá hạn khung giờ vàng 05:38:30 ngay tại biên gửi — đã hủy an toàn (0 SMS)"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
        save_state
        [ "$is_manual" -ne 1 ] && commit_tomorrow_roll "$(date +%s)"
        log "⏭️ [ABORT-78] Đồng hồ vượt hạn 05:38:30 ngay tại biên gửi — chưa gửi SMS!"
        exit 0
    elif [ "$send_rc" -eq 75 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="Khóa AT bận trước khi gửi ${renew_pkg} tới ${renew_dest} (rc=75, chưa phát SMS, có thể thử lại)"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
        save_state
        log "⏳ [LOCK-75] Cổng AT bận quá hạn trước khi gửi [${renew_pkg}] — 0 SMS đã phát, không khóa hạn mức ngày."
        exit 75
    elif [ "$send_rc" -eq 2 ]; then
        ST_LAST_TX_PHASE="failed"
        ST_LAST_TX_MSG="Modem từ chối gửi ${renew_pkg} tới ${renew_dest} (safe-to-retry)"
        ledger_upsert "$today" "$cur_iccid" "failed" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG"
        save_state
        log "❌ [Pha 1/3] Gửi [${renew_pkg}] bị modem từ chối rõ ràng qua [${port}] (0 SMS)!"
        exit 1
    elif [ "$send_rc" -ne 0 ]; then
        ST_LAST_TX_PHASE="AMBIGUOUS_HOLD"
        ST_LAST_TX_MSG="Timeout/lỗi không xác định (rc=${send_rc}, pr=${_pkg_pr}) sau khi gửi ${renew_pkg} tới ${renew_dest} — khóa AMBIGUOUS_HOLD"
        ledger_upsert "$today" "$cur_iccid" "AMBIGUOUS_HOLD" "$now_epoch" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG" "$TX_ID"
        save_state
        log "⚠️ [AMBIGUOUS_HOLD rc=${send_rc}] Không nhận xác nhận rõ ràng (pr=${_pkg_pr}) sau khi gửi [${renew_pkg}] -> AMBIGUOUS_HOLD, KHÔNG tự gửi đúp."
        exit 1
    fi

    [ "${LAST_SUBMIT_EPOCH:-0}" -ge 1700000000 ] 2>/dev/null && TX_EPOCH="$LAST_SUBMIT_EPOCH"
    _ack_epoch="${LAST_ACK_EPOCH:-$TX_EPOCH}"
    _ack_msec="${LAST_ACK_MSEC:-999}"
    _ack_anchor_cs="${LAST_ACK_ANCHOR_CS:-0}"
    _ack_mono_ms="${LAST_ACK_MONO_MS:-0}"
    [ "${_ack_epoch:-0}" -ge 1700000000 ] 2>/dev/null || _ack_epoch="$TX_EPOCH"
    ST_LAST_TX_EPOCH="$TX_EPOCH"
    _conf_delay=$(effective_confirm_delay)
    _conf_not_before=$(( _ack_epoch + _conf_delay ))
    [ "${_ack_msec:-0}" -gt 0 ] && _conf_not_before=$(( _conf_not_before + 1 ))
    _conf_not_before_cs=$(mono_add_sec_cs "$_ack_anchor_cs" "$_conf_delay") || {
        log "❌ Không tính được mốc chờ centisecond cho Y — dừng an toàn!"
        exit 1
    }
    _conf_not_before_mono="$(( _conf_not_before_cs * 10 ))"
    _conf_boot_id="${LAST_ACK_BOOT_ID:-$(boot_id_now)}"
    # Bounded completion deadline for Y: +90s (survives next 60s cron tick on crash!), STRICTLY capped at hard 05:40:00 cutoff for scheduled runs!
    y_deadline=$(( _ack_epoch + 90 ))
    if [ "$is_manual" -ne 1 ]; then
        _hard_y_end=$(( slot_mid + MAX_SEC ))
        [ "$y_deadline" -gt "$_hard_y_end" ] && y_deadline="$_hard_y_end"
    fi
    TX_PHASE="confirm_pending"
    ST_LAST_TX_PHASE="confirm_pending"
    ST_LAST_TX_MANUAL="$is_manual"
    ST_CONFIRM_DEADLINE="$y_deadline"
    ST_CONFIRM_NOT_BEFORE="$_conf_not_before"
    ST_CONFIRM_ANCHOR_CS="$_ack_anchor_cs"
    ST_CONFIRM_NOT_BEFORE_CS="$_conf_not_before_cs"
    ST_CONFIRM_NOT_BEFORE_MONO_MS="$_conf_not_before_mono"
    ST_CONFIRM_ACK_MONO_MS="$_ack_mono_ms"
    ST_CONFIRM_FLOOR_VER="2"
    ST_CONFIRM_BOOT_ID="$_conf_boot_id"
    ST_LAST_TX_MSG="Đã gửi ${renew_pkg} tới ${renew_dest}, chờ ${_conf_delay}s sau +CMGS ACK gửi trực tiếp xác nhận Y"
    # P1-03: Persist + fsync STATE_FILE FIRST and unlink PKG_ACK_FILE ONLY if save_state returns 0; otherwise fail closed!
    if save_state; then
        rm -f "$PKG_ACK_FILE" 2>/dev/null || true
    else
        log "❌ [P1-03] Lưu bền vững confirm_pending thất bại — giữ lại biên nhận và dừng an toàn trước khi gửi Y!"
        exit 1
    fi
    ledger_upsert "$TX_DATE" "$cur_iccid" "confirm_pending" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "" "$ST_LAST_TX_MSG" "$TX_ID"
    # Roll tomorrow's random slot immediately after durable package submission
    if [ "$is_manual" -eq 0 ] || [ "$roll_after_manual" -eq 1 ]; then
        commit_tomorrow_roll "$(date +%s)"
    fi
    # Monotonic centisecond wait from exact +CMGS ACK (+2 ticks) — fail closed on clock/sleep failure!
    log "✔️ [Pha 1/3] Đã gửi [${renew_pkg}] tới [${renew_dest}]. Chờ đủ >=${_conf_delay}.0s theo đồng hồ đơn điệu từ +CMGS ACK rồi gửi trực tiếp [Y]..."
    mono_wait_until "$_conf_not_before_cs" "$_conf_not_before" "$(( _conf_delay + 2 ))" "$_conf_boot_id" "$_conf_delay" || {
        log "❌ [P1-15] Đồng hồ/chờ đơn điệu (>=${_conf_delay}s) thất bại — dừng an toàn không gửi Y!"
        exit 1
    }
fi

# Transition confirm_pending -> y_armed + armed_y (NEVER pre_cfun4!) DURABLY BEFORE handing Y to modem!
_post_y_delay=$(effective_post_y_delay)
TX_PHASE="y_armed"
ST_LAST_TX_PHASE="y_armed"
ST_CONFIRM_NOT_BEFORE=""
ST_CONFIRM_NOT_BEFORE_CS=""
ST_CONFIRM_ANCHOR_CS=""
ST_CONFIRM_NOT_BEFORE_MONO_MS=""
ST_CONFIRM_BOOT_ID=""
ST_LAST_TX_MSG="Đang vũ trang gửi xác nhận Y tới ${TX_DEST} qua ${port}"
if [ -n "$BOUND_IFACE" ]; then
    ST_RADIO_REC_IFACE="$BOUND_IFACE"
    ST_RADIO_REC_SLOT="$BOUND_SLOT"
    ST_RADIO_REC_CARD="$BOUND_CARD_ID"
    ST_RADIO_REC_PORT="$port"
    ST_RADIO_REC_TS="$(date +%s 2>/dev/null || echo 0)"
    ST_RADIO_REC_ICCID="$TX_ICCID"
    ST_RADIO_REC_IMEI="$BOUND_IMEI"
    ST_RADIO_REC_NOT_BEFORE=""
    ST_RADIO_REC_NOT_BEFORE_CS=""
    ST_RADIO_REC_ANCHOR_CS=""
    ST_RADIO_REC_NOT_BEFORE_MONO_MS=""
    ST_RADIO_REC_ACK_MONO_MS=""
    ST_RADIO_REC_FLOOR_VER=""
    ST_RADIO_REC_BOOT_ID=""
    ST_RADIO_REC_STAGE="armed_y"
    ST_RADIO_REC_CFUN_ACK=""
    ST_RADIO_REC_UP_REASON=""
    ST_RADIO_REC_PROTO_ENABLED="${BOUND_PROTO_ENABLED:-1}"
    ST_RADIO_REC_WWAN_RESTORE="0"
fi
if ! { ledger_upsert "$TX_DATE" "$TX_ICCID" "y_armed" "$TX_EPOCH" "$TX_PKG" "$TX_DEST" "" "$ST_LAST_TX_MSG" && save_state; }; then
    log "❌ Không thể ghi bền vững trạng thái y_armed trước khi gửi Y — dừng an toàn để tránh gửi đúp Y!"
    exit 1
fi

# Pha 2/3: Send confirmation Y directly without reading inbox (works identically for Multi-SIM & normal SIM!)
log "⚡ [Pha 2/3] Gửi trực tiếp xác nhận [Y] tới [${TX_DEST}] qua cổng [${port}]..."
y_rc=0
submit_with_lock_retry "$TX_DEST" "Y" "$TX_ICCID" "${y_deadline:-0}" "$Y_ACK_FILE" "$TX_ID" "$INFLIGHT_Y_LOCK" || y_rc=$?
# P1-03: NEVER inspect/promote Y receipt without acquiring FD 7 AND completing verified file+dir fsync under FD 7!
_y_pr=1
if [ "$y_rc" -ne 0 ]; then
    _y_pr=0
    probe_inflight_and_receipt "$INFLIGHT_Y_LOCK" "$Y_ACK_FILE" "$TX_ICCID" "$TX_ID" 5 || _y_pr=$?
    if [ "$_y_pr" -eq 0 ]; then
        LAST_SUBMIT_EPOCH="${ACK_SUB_TS:-$ACK_TS}"
        LAST_ACK_EPOCH="$ACK_TS"
        LAST_ACK_MSEC="999"
        LAST_ACK_ANCHOR_CS="${ACK_ANCHOR_CS:-0}"
        [ "${LAST_ACK_ANCHOR_CS:-0}" -le 0 ] 2>/dev/null && [ "${ACK_MONO_MS:-0}" -gt 0 ] 2>/dev/null && LAST_ACK_ANCHOR_CS=$(( (ACK_MONO_MS / 10) + 2 ))
        LAST_ACK_MONO_MS="${ACK_MONO_MS:-$(( LAST_ACK_ANCHOR_CS * 10 ))}"
        LAST_ACK_BOOT_ID="$ACK_BOOT_ID"
        y_rc=0
    fi
fi
if [ "$y_rc" -eq 0 ]; then
    [ "${LAST_SUBMIT_EPOCH:-0}" -ge 1700000000 ] 2>/dev/null && TX_EPOCH="$LAST_SUBMIT_EPOCH"
    _y_ack_ep="${LAST_ACK_EPOCH:-$TX_EPOCH}"
    _y_ack_msec="${LAST_ACK_MSEC:-999}"
    _y_ack_anchor_cs="${LAST_ACK_ANCHOR_CS:-0}"
    _y_ack_mono_ms="${LAST_ACK_MONO_MS:-0}"
    _p3_not_before=$(( _y_ack_ep + _post_y_delay ))
    [ "$_post_y_delay" -gt 0 ] && [ "${_y_ack_msec:-0}" -gt 0 ] && _p3_not_before=$(( _p3_not_before + 1 ))
    _p3_not_before_cs=$(mono_add_sec_cs "$_y_ack_anchor_cs" "$_post_y_delay") || {
        log "❌ Không tính được mốc chờ centisecond sau Y — dừng an toàn!"
        exit 1
    }
    _p3_not_before_mono="$(( _p3_not_before_cs * 10 ))"
    _p3_boot_id="${LAST_ACK_BOOT_ID:-$(boot_id_now)}"
    TX_PHASE="submitted"
    ST_LAST_TX_EPOCH="$TX_EPOCH"
    ST_LAST_TX_PHASE="submitted"
    ST_CONFIRM_DEADLINE=""
    ST_LAST_TX_MSG="Đã gửi trọn bộ [${TX_PKG}] → 4s → [Y] tới [${TX_DEST}] qua ${port} (không cần đọc hộp thư)"
    # P1-03 & P1-15: Persist + fsync pre_cfun4 with FLOOR_VER=2 & exact post-Y ACK anchor, and ONLY unlink Y_ACK_FILE if save_state returns 0!
    if [ -n "$BOUND_IFACE" ]; then
        ST_RADIO_REC_IFACE="$BOUND_IFACE"
        ST_RADIO_REC_SLOT="$BOUND_SLOT"
        ST_RADIO_REC_CARD="$BOUND_CARD_ID"
        ST_RADIO_REC_PORT="$port"
        ST_RADIO_REC_TS="$_y_ack_ep"
        ST_RADIO_REC_ICCID="$TX_ICCID"
        ST_RADIO_REC_IMEI="$BOUND_IMEI"
        ST_RADIO_REC_NOT_BEFORE="$_p3_not_before"
        ST_RADIO_REC_ANCHOR_CS="$_y_ack_anchor_cs"
        ST_RADIO_REC_NOT_BEFORE_CS="$_p3_not_before_cs"
        ST_RADIO_REC_NOT_BEFORE_MONO_MS="$_p3_not_before_mono"
        ST_RADIO_REC_ACK_MONO_MS="$_y_ack_mono_ms"
        ST_RADIO_REC_FLOOR_VER="2"
        ST_RADIO_REC_BOOT_ID="$_p3_boot_id"
        ST_RADIO_REC_STAGE="pre_cfun4"
        ST_RADIO_REC_CFUN_ACK=""
        ST_RADIO_REC_UP_REASON=""
        ST_RADIO_REC_PROTO_ENABLED="${BOUND_PROTO_ENABLED:-1}"
        ST_RADIO_REC_WWAN_RESTORE="0"
    fi
    if save_state; then
        rm -f "$Y_ACK_FILE" "$PKG_ACK_FILE" 2>/dev/null || true
    else
        log "❌ [P1-03] Lưu bền vững pre_cfun4 thất bại — giữ lại biên nhận Y và dừng an toàn trước khi đợi CFUN!"
        exit 1
    fi
    _renew_write_tmp_safe /tmp/sms_renew_success "1" >/dev/null 2>&1 || true
    log "✔️ [Pha 2/3] Đã gửi trực tiếp xác nhận [Y] tới [${TX_DEST}] thành công (ts=${TX_EPOCH}). Giữ khóa bảo vệ Watchdog, chờ ${_post_y_delay}s (đơn điệu) rồi bật tắt chế độ máy bay..."
elif [ "$_y_pr" -eq 2 ] || [ "$_y_pr" -eq 3 ] || [ -e "$Y_ACK_FILE" ]; then
    ST_LAST_TX_PHASE="y_armed"
    ST_LAST_TX_MSG="Biên nhận Y đang chờ nhập (rc=${y_rc}, pr=${_y_pr}) — giữ nguyên biên nhận"
    ledger_upsert "$TX_DATE" "$TX_ICCID" "y_armed" "$TX_EPOCH" "$TX_PKG" "$TX_DEST" "" "$ST_LAST_TX_MSG"
    save_state || true
    log "⏳ [P1-03] Giữ nguyên biên nhận Y và trạng thái y_armed (rc=${y_rc}, pr=${_y_pr}) — không xóa biên nhận, không chạy CFUN!"
    exit 1
elif [ "$y_rc" -eq 78 ]; then
    clear_radio_rec_state
    ST_LAST_TX_PHASE="uncertain"
    ST_CONFIRM_DEADLINE=""
    ST_LAST_TX_MSG="Đã gửi ${TX_PKG}, quá hạn hoàn tất gửi Y — dừng an toàn"
    ledger_upsert "$TX_DATE" "$TX_ICCID" "uncertain" "$TX_EPOCH" "$TX_PKG" "$TX_DEST" "" "$ST_LAST_TX_MSG"
    save_state
    log "⏭️ [ABORT-78] Quá hạn hoàn tất trước khi gửi [Y]."
    exit 0
else
    clear_radio_rec_state
    ST_LAST_TX_PHASE="AMBIGUOUS_HOLD"
    ST_CONFIRM_DEADLINE=""
    ST_LAST_TX_MSG="Đã gửi ${TX_PKG}, nhưng gửi xác nhận Y lỗi (rc=${y_rc}, pr=${_y_pr}) — khóa AMBIGUOUS_HOLD chống gửi đúp"
    ledger_upsert "$TX_DATE" "$TX_ICCID" "AMBIGUOUS_HOLD" "$TX_EPOCH" "$TX_PKG" "$TX_DEST" "" "$ST_LAST_TX_MSG"
    save_state
    log "⚠️ [Pha 2/3] Gửi xác nhận [Y] gặp lỗi (rc=${y_rc}, pr=${_y_pr}) — chuyển AMBIGUOUS_HOLD, không gửi đúp."
    exit 1
fi

# Persist unified per-ICCID ledger + circuit breaker BEFORE waiting post-Y delay!
ledger_upsert "$TX_DATE" "$TX_ICCID" "$TX_PHASE" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "${confirm_fps:-$before_fps}" "$ST_LAST_TX_MSG"
printf '%s|%s|%s|%s\n' "$TX_DATE" "$now_epoch" "$renew_pkg" "$TX_ICCID" | write_atomic_600 "$LAST_SENT_FILE"
mkdir -p "${DOANDUY_RUN_DIR:-/var/run/doanduy}" 2>/dev/null && chmod 700 "${DOANDUY_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
_renew_write_tmp_safe "${DOANDUY_RUN_DIR:-/var/run/doanduy}/sms_scheduled_sent_${TX_DATE}_${TX_ICCID}" "$TX_DATE" 2>/dev/null || true
# Publish keyed pending radio result immediately so UI shows radio pending (never inheriting prior SIM's new_ip!)
publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "false" "pending" "false" "false" "" "pending" "$BOUND_IFACE" "Đang chờ ${_post_y_delay}s trước khi bật tắt chế độ máy bay..." "$renew_pkg" "$renew_dest" "$target_hhmmss" "" || true

mono_wait_until "$_p3_not_before_cs" "$_p3_not_before" "$(( _post_y_delay + 2 ))" "$_p3_boot_id" "$_post_y_delay" || {
    log "❌ [P1-15] Đồng hồ/chờ đơn điệu (>=${_post_y_delay}s) sau Y thất bại — dừng an toàn không chạy CFUN!"
    exit 1
}

# Pha 3/3: Re-validate live binding IMMEDIATELY before down -> shared recovery lock -> positive teardown -> FD-verified CFUN 4/1 with explicit OK -> up
run_phase3_radio_cycle "pre_cfun4"

# Release owned tty lease FD 3 + watchdog guard FD 4 ONLY after Phase 3 completes!
release_tty_lease_lock
{ command exec 4>&-; } 2>/dev/null || true

set_last_radio_result_state "${TX_ID:-$ST_LAST_TX_ID}" "$TX_ICCID" "$TX_EPOCH" "$radio_status" "$target_iface" "$cfun_ack" "${cfun_ok:-false}" "${ip_recovered:-false}" "${ip_changed:-false}" "${new_ip:-}"
if [ "$radio_status" != "recovered" ] && [ "$radio_status" != "waiting_ip" ]; then
    ST_LAST_TX_MSG="SMS [${renew_pkg} -> Y] đã gửi OK qua ${port} | Radio (${target_iface:-none}): ${radio_status} (cfun_ack=${cfun_ack}, ip_recovered=${ip_recovered})"
    ledger_upsert "$TX_DATE" "$TX_ICCID" "$TX_PHASE" "$TX_EPOCH" "$renew_pkg" "$renew_dest" "${confirm_fps:-$before_fps}" "$ST_LAST_TX_MSG" "$TX_ID"
fi
save_state || true

publish_renew_result_json "$TX_ICCID" "$TX_EPOCH" "$ST_LAST_TX_PHASE" "${cfun_ok:-false}" "$cfun_ack" "${ip_recovered:-false}" "${ip_changed:-false}" "${pre_ip:-}" "$radio_status" "$target_iface" "$radio_message" "$renew_pkg" "$renew_dest" "$target_hhmmss" "${new_ip:-}"
log "🎯 Chu kỳ gia hạn ngày ${today} hoàn tất | SMS: submitted (${renew_pkg} -> Y -> ${renew_dest}) | Radio (${target_iface:-none}): ${radio_status} (cfun_ack=${cfun_ack}, ip_recovered=${ip_recovered}) | Lịch kế tiếp: ${ST_NEXT_HHMMSS} (${ST_NEXT_DATE})."
exit 0
# [/VERIFIED-GOLDEN]
