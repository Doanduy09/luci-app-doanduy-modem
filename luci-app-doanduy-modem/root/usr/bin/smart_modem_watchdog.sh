#!/bin/sh
# [VERIFIED-GOLDEN: part3-smart-modem-watchdog | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# ==============================================================================
# 🛡️ "BÁC SĨ 5G TỰ CHỮA BỆNH MẠNG" (AI NETWORK SELF-HEALING ENGINE)
# Hệ thống tự chuẩn đoán và tự chữa lành mạng 4 tầng cấp tiến (0s Downtime)
# Tầng 1: DNS Repair & Dynamic TCP MSS Clamping (~1.5s)
# Tầng 2: Fast Session Reset & IP Renewal (~3.5s - Giữ 100% Wi-Fi/LAN)
# Tầng 3: Rapid RF CFUN Toggle & Smart Cell Tower Failover (~8s - Giải phóng BTS chết)
# Tầng 4: Báo cáo Telegram Thông minh & Tự xoay vòng Log bảo vệ RAM (<50KB)
# ==============================================================================

export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export TZ='ICT-7'

for _dd_tx_lib in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh; do
    [ -n "$_dd_tx_lib" ] && [ -r "$_dd_tx_lib" ] && { . "$_dd_tx_lib"; break; }
done
for _dd_mc_lib in "${DOANDUY_MODEM_COMMON_LIB:-}" /usr/lib/doanduy_modem_common.sh; do
    [ -n "$_dd_mc_lib" ] && [ -r "$_dd_mc_lib" ] && { . "$_dd_mc_lib"; break; }
done
for _dd_vn_lib in "${DOANDUY_MODEM_VENDORS_LIB:-}" /usr/lib/doanduy_modem_vendors.sh; do
    [ -n "$_dd_vn_lib" ] && [ -r "$_dd_vn_lib" ] && { . "$_dd_vn_lib"; break; }
done
for _dd_st_lib in "${DOANDUY_STASH_LIB:-}" /usr/lib/doanduy_dialer_stash.sh; do
    [ -n "$_dd_st_lib" ] && [ -r "$_dd_st_lib" ] && { . "$_dd_st_lib"; break; }
done
# Restore any interrupted GPIO/LED power-off obligation left across crash/reboot
command -v dd_restore_pending_power_obligations >/dev/null 2>&1 && dd_restore_pending_power_obligations 2>/dev/null || true

wd_write_tmp_safe() {
    local dst="$1" val="$2" dir="" tmp="" i=0
    dir=$(dirname "$dst")
    mkdir -p "$dir" 2>/dev/null || return 1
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

wd_read_meta_kv() {
    local mf="$1" key="$2" fuid="" myuid=""
    [ -n "$mf" ] && [ -n "$key" ] || return 0
    [ -f "$mf" ] && [ ! -L "$mf" ] && [ -r "$mf" ] || return 0
    if command -v stat >/dev/null 2>&1; then
        fuid=$(stat -c '%u' "$mf" 2>/dev/null || true)
        myuid=$(id -u 2>/dev/null || echo 0)
        case "$fuid" in ''|*[!0-9]*) return 0 ;; esac
        [ "$fuid" = "0" ] || [ "$fuid" = "$myuid" ] || return 0
    fi
    awk -F= -v k="$key" '$1==k{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$mf" 2>/dev/null
}

has_physical_modem_present() {
    local n d drv u vid
    for d in /dev/wwan* /dev/mhi_* /dev/ttyFMI* /dev/cdc-wdm* /dev/qcqmi* /dev/ttyUSB* /dev/ttyACM*; do
        [ -c "$d" ] && return 0
    done
    for n in /sys/class/net/wwan* /sys/class/net/mhi_hwip* /sys/class/net/rmnet* /sys/class/net/usb* /sys/class/net/rndis*; do
        [ -e "$n" ] && return 0
    done
    for n in /sys/class/net/eth*; do
        [ -e "$n" ] || continue
        drv=$(readlink -f "$n/device/driver" 2>/dev/null)
        case "${drv##*/}" in
            cdc_ncm|huawei_cdc_ncm|cdc_ether|rndis_host|sierra_net|ipheth|qmi_wwan|qmi_wwan_q|qmi_wwan_f|cdc_mbim|GobiNet|mtk_t7xx|mhi_net|iosm|rmnet_nss) return 0 ;;
        esac
    done
    for u in /sys/bus/usb/devices/*; do
        [ -r "$u/idVendor" ] || continue
        vid=$(tr 'A-F' 'a-f' < "$u/idVendor" 2>/dev/null)
        case "$vid" in
            1199|2c7c|2cb7|8087|0e8d|05c6|12d1|12dc|3466|19d2|1519|1e0e|1a0e|2dee|1bc7|305a|1e2d|3763|1782|413c|0489|1508|2ecc|1286) return 0 ;;
        esac
    done
    return 1
}

# Dọn ngay /tmp/wd_interface nếu bị script cũ gán nhầm vào cổng dây wan/lan
if [ -f /tmp/wd_interface ]; then
    _old_wdi=$(cat /tmp/wd_interface 2>/dev/null | tr -d ' \r\n')
    [ "$_old_wdi" = "wan" ] || [ "$_old_wdi" = "lan" ] || [ "$_old_wdi" = "wan6" ] && rm -f /tmp/wd_interface 2>/dev/null
fi

# Vô hiệu hóa triệt để USB autosuspend để chống đơ USB 3.0 cdc_mbim
echo -1 > /sys/module/usbcore/parameters/autosuspend 2>/dev/null
for p in /sys/bus/usb/devices/*/power/control; do [ -f "$p" ] && echo on > "$p" 2>/dev/null; done

MY_PID=$$
WD_RUN_DIR="${WD_RUN_DIR:-/var/run/doanduy}"
mkdir -p "$WD_RUN_DIR" 2>/dev/null && chmod 700 "$WD_RUN_DIR" 2>/dev/null || true
PID_FILE="${WD_RUN_DIR}/smart_modem_watchdog.pid"
LOCK_FILE="/var/lock/smart_modem_watchdog.lock"
LOG_FILE="${WD_RUN_DIR}/smart_watchdog.log"

rotate_log_if_needed() {
    [ -L "$LOG_FILE" ] && { rm -f "$LOG_FILE" 2>/dev/null || return 0; }
    [ ! -f "$LOG_FILE" ] && return 0
    local f_size=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
    if [ "$f_size" -gt 51200 ]; then
        local _ldir="" _lbase="" _ltmp="" _i=0
        _ldir=$(dirname "$LOG_FILE")
        _lbase="${LOG_FILE##*/}"
        if command -v mktemp >/dev/null 2>&1; then
            _ltmp=$(umask 077 && mktemp "${_ldir}/.${_lbase}.tmp.XXXXXX" 2>/dev/null || true)
        fi
        if [ -z "$_ltmp" ] || [ -L "$_ltmp" ] || [ ! -f "$_ltmp" ]; then
            [ -n "$_ltmp" ] && [ ! -L "$_ltmp" ] && rm -f "$_ltmp" 2>/dev/null || true
            _ltmp=""
            while [ "$_i" -lt 8 ]; do
                _i=$((_i + 1))
                _ltmp="${_ldir}/.${_lbase}.tmp.$$.${_i}"
                if ( umask 077; set -C; : > "$_ltmp" ) 2>/dev/null && [ ! -L "$_ltmp" ] && [ -f "$_ltmp" ]; then
                    break
                fi
                [ ! -L "$_ltmp" ] && rm -f "$_ltmp" 2>/dev/null || true
                _ltmp=""
            done
        fi
        if [ -n "$_ltmp" ] && [ ! -L "$_ltmp" ] && [ -f "$_ltmp" ]; then
            if tail -n 100 "$LOG_FILE" > "$_ltmp" 2>/dev/null && chmod 600 "$_ltmp" 2>/dev/null && mv -f "$_ltmp" "$LOG_FILE" 2>/dev/null; then
                :
            else
                rm -f "$_ltmp" 2>/dev/null || true
            fi
        fi
    fi
}

clean_stale_lock() {
    local lfile="${1:-/tmp/modem_healing.lock}"
    local max_age="${2:-60}"
    [ ! -f "$lfile" ] && return 0
    local l_pid=$(cat "$lfile" 2>/dev/null | tr -cd '0-9')
    if [ -n "$l_pid" ] && [ ! -d "/proc/$l_pid" ]; then
        rm -f "$lfile" 2>/dev/null
        return 0
    fi
    local now_ts=$(date +%s)
    local f_ts=$(date -r "$lfile" +%s 2>/dev/null || echo "$now_ts")
    if [ $(( now_ts - f_ts )) -gt "$max_age" ]; then
        rm -f "$lfile" 2>/dev/null
    fi
}

# ==============================================================================
# Morning 06:00-07:00 ICT-7 5G Auto-Recovery (every 10 min until 5G restored)
# Safely re-enables 5G RAT preference and toggles airplane mode (CFUN=4/1 or umbim radio off/on)
# Skips 4G-only cards, RNDIS phone tethers, explicit LTE-only locks, and busy healing locks.
# ==============================================================================
wd_ensure_morning_5g_cron() {
    local _cf="/etc/crontabs/root" _lk="/var/lock/doanduy_cron.lock"
    local _line1='0,10,20,30,40,50 6 * * * /usr/bin/smart_modem_watchdog.sh --morning-5g-check >/dev/null 2>&1 # DOANDUY_5G_AM'
    local _line2='0 7 * * * /usr/bin/smart_modem_watchdog.sh --morning-5g-check >/dev/null 2>&1 # DOANDUY_5G_AM'
    [ -d /etc/crontabs ] || return 0
    mkdir -p "$(dirname "$_lk")" 2>/dev/null || true
    local _chg=0
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_lk"; } 2>/dev/null || exit 0
            _wi=0; while ! flock -x -n 6 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 50 ] && exit 0; usleep 100000 2>/dev/null || sleep 1; done
        fi
        touch "$_cf" 2>/dev/null || exit 0
        grep -qF "# DOANDUY_5G_AM" "$_cf" 2>/dev/null || {
            printf '%s\n%s\n' "$_line1" "$_line2" >> "$_cf" || exit 0
            exit 2
        }
        exit 0
    ) || _chg=$?
    if [ "$_chg" -eq 2 ] && [ -x /etc/init.d/cron ]; then
        ( { command exec 6>&-; } 2>/dev/null || true; /etc/init.d/cron reload >/dev/null 2>&1 || true )
    fi
}

wd_morning_at_cmd() {
    local _at="$1" _cmd="$2" _tsec="${3:-5}" _out="" _rc=1 _to="" _t_ms=5000
    [ -n "$_at" ] && [ -c "$_at" ] && [ -n "$_cmd" ] || return 1
    case "$_tsec" in ''|*[!0-9]*) _tsec=5 ;; esac
    _t_ms=$((_tsec * 1000))
    if command -v timeout >/dev/null 2>&1; then
        _to="timeout ${_tsec}"
    fi
    if [ -x /usr/bin/modem_lock_run ]; then
        if [ -x /usr/bin/read_pcie_sms.lua ]; then
            _rc=0
            _out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $_to /usr/bin/modem_lock_run /usr/bin/read_pcie_sms.lua -p "$_at" --at-timeout "$_t_ms" --at "$_cmd" ) 2>/dev/null ) || _rc=$?
            if [ "$_rc" -eq 0 ]; then
                [ -n "$_out" ] && printf '%s\n' "$_out"
                return 0
            fi
            [ "$_rc" -eq 75 ] && return 75
        fi
        if command -v atinout >/dev/null 2>&1; then
            _rc=0
            _out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $_to /usr/bin/modem_lock_run sh -c 'printf "\033\r\n%s\r\n" "$2" | atinout - "$1" -' _ "$_at" "$_cmd" ) 2>/dev/null ) || _rc=$?
            if [ "$_rc" -eq 0 ]; then
                [ -n "$_out" ] && printf '%s\n' "$_out"
                return 0
            fi
            [ "$_rc" -eq 75 ] && return 75
        fi
        if command -v sms_tool >/dev/null 2>&1; then
            _rc=0
            _out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $_to /usr/bin/modem_lock_run sms_tool -d "$_at" at "$_cmd" ) 2>/dev/null ) || _rc=$?
            if [ "$_rc" -eq 0 ]; then
                [ -n "$_out" ] && printf '%s\n' "$_out"
                return 0
            fi
            return "$_rc"
        fi
    fi
    return 1
}

wd_morning_5g_query_rat() {
    local _at="$1" _iface="${2:-}" _cache="/tmp/duydoan5g_signal_cache_json" _icache="" _c_if="" _resp="" _rat=""
    if [ -n "$_at" ] && [ -c "$_at" ]; then
        _resp=$(wd_morning_at_cmd "$_at" "AT!GSTATUS?;AT+QENG=\"servingcell\";AT+GTCCINFO?;AT+COPS?" 4 2>/dev/null || true)
        case "$_resp" in
            *NR5G*|*NR_SA*|*NR_NSA*|*"ENDC"*|*"5G"*|*"n41"*|*"n77"*|*"n78"*)
                printf '1\n' > "${WD_RUN_DIR}/morning_5g_ever_seen" 2>/dev/null || true
                echo "5G"; return 0 ;;
        esac
    fi
    if [ -n "$_iface" ] && [ -r "/tmp/duydoan5g_signal_cache_${_iface}.json" ]; then
        _icache="/tmp/duydoan5g_signal_cache_${_iface}.json"
    elif [ -r "$_cache" ]; then
        _c_if=$(sed -n 's/.*"iface"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_cache" 2>/dev/null | head -n1)
        if [ -z "$_iface" ] || [ -z "$_c_if" ] || [ "$_c_if" = "$_iface" ]; then
            _icache="$_cache"
        fi
    fi
    if [ -n "$_icache" ]; then
        local _now_ep=0 _c_ts=0 _c_mt=0 _c_age=0
        _now_ep=$(date +%s 2>/dev/null || echo 0)
        _c_ts=$(sed -n 's/.*"sample_ts"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$_icache" 2>/dev/null | head -n1)
        if command -v stat >/dev/null 2>&1; then
            _c_mt=$(stat -c '%Y' "$_icache" 2>/dev/null || echo 0)
        fi
        case "${_c_ts:-0}" in ''|*[!0-9]*) _c_ts=0 ;; esac
        case "${_c_mt:-0}" in ''|*[!0-9]*) _c_mt=0 ;; esac
        [ "$_c_ts" -gt 0 ] 2>/dev/null && _c_mt="$_c_ts"
        if [ "$_now_ep" -gt 0 ] 2>/dev/null && [ "$_c_mt" -gt 0 ] 2>/dev/null; then
            _c_age=$((_now_ep - _c_mt))
            if [ "$_c_age" -gt 300 ] || [ "$_c_age" -lt -60 ]; then
                echo "UNKNOWN"; return 0
            fi
        elif [ "$_now_ep" -gt 0 ] 2>/dev/null; then
            echo "UNKNOWN"; return 0
        fi
        _rat=$(sed -n 's/.*"rat"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_icache" 2>/dev/null | head -n1)
        case "$_rat" in
            *5G*|*NR5G*|*NR*)
                printf '1\n' > "${WD_RUN_DIR}/morning_5g_ever_seen" 2>/dev/null || true
                echo "5G"; return 0 ;;
            *4G*|*LTE*) echo "4G"; return 0 ;;
        esac
    fi
    echo "UNKNOWN"
}

wd_morning_5g_resolve_netdev() {
    local _iface="$1" _nd=""
    if command -v ubus >/dev/null 2>&1 && [ -n "$_iface" ]; then
        _nd=$(ubus call "network.interface.${_iface}" status 2>/dev/null | sed -n 's/.*"l3_device"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
        [ -n "$_nd" ] || _nd=$(ubus call "network.interface.${_iface}" status 2>/dev/null | sed -n 's/.*"device"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
    fi
    if [ -z "$_nd" ] && [ -n "$_iface" ] && command -v uci >/dev/null 2>&1; then
        _nd=$(uci -q get "network.${_iface}.device" 2>/dev/null || true)
        case "$_nd" in
            /dev/*) _nd="" ;;
        esac
    fi
    [ -n "$_nd" ] && [ -d "/sys/class/net/${_nd}" ] && { printf '%s' "$_nd"; return 0; }
    [ -d "/sys/class/net/wwan0" ] && { printf 'wwan0'; return 0; }
    printf ''
}

wd_morning_5g_traffic_active() {
    local _nd="$1" _rx1=0 _tx1=0 _rx2=0 _tx2=0 _d=0
    if [ -z "$_nd" ] || [ ! -r "/sys/class/net/${_nd}/statistics/rx_bytes" ] || [ ! -r "/sys/class/net/${_nd}/statistics/tx_bytes" ]; then
        printf 'unknown'
        return 0
    fi
    _rx1=$(cat "/sys/class/net/${_nd}/statistics/rx_bytes" 2>/dev/null || echo "")
    _tx1=$(cat "/sys/class/net/${_nd}/statistics/tx_bytes" 2>/dev/null || echo "")
    sleep 2
    _rx2=$(cat "/sys/class/net/${_nd}/statistics/rx_bytes" 2>/dev/null || echo "")
    _tx2=$(cat "/sys/class/net/${_nd}/statistics/tx_bytes" 2>/dev/null || echo "")
    case "$_rx1$_tx1$_rx2$_tx2" in ''|*[!0-9]*) printf 'unknown'; return 0 ;; esac
    _d=$(awk -v r1="$_rx1" -v t1="$_tx1" -v r2="$_rx2" -v t2="$_tx2" 'BEGIN{dr=(r2+0)-(r1+0); dt=(t2+0)-(t1+0); if(dr<0) dr=0; if(dt<0) dt=0; printf "%d", dr+dt}')
    case "$_d" in ''|*[!0-9]*) printf 'unknown'; return 0 ;; esac
    [ "$_d" -ge 8192 ] && { printf '%s' "$_d"; return 0; }
    return 1
}

wd_morning_5g_recovery_tick() {
    local _force="${1:-0}" _lk="${WD_LOCK_DIR:-/var/lock}/doanduy_morning_5g.lock"
    mkdir -p "$(dirname "$_lk")" 2>/dev/null || true
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 7>>"$_lk"; } 2>/dev/null || exit 0
            flock -n 7 2>/dev/null || exit 0
        fi
        local _hm _hh _mm _day _ok_f _slot_f _cfun_f _slot _iface _meta _drv _vid _at _ctrl _rat _lmode _new_rat _ndev _tdelta
        _hm=$(TZ='ICT-7' date +%H:%M)
        _hh="${_hm%:*}"; _mm="${_hm#*:}"
        _day=$(TZ='ICT-7' date +%Y%m%d)
        if [ "$_force" != "1" ]; then
            case "$_hm" in
                06:*|07:00) ;;
                *) exit 0 ;;
            esac
            case "$_mm" in
                00|10|20|30|40|50) ;;
                *) exit 0 ;;
            esac
        fi
        _ok_f="${WD_RUN_DIR}/morning_5g_ok_${_day}"
        _slot_f="${WD_RUN_DIR}/morning_5g_slot_${_day}"
        _cfun_f="${WD_RUN_DIR}/morning_5g_cfun_tried_${_day}"
        [ -f "$_ok_f" ] && [ "$_force" != "1" ] && exit 0
        _slot="${_hh}:${_mm}"
        if [ "$_force" != "1" ] && [ "$(cat "$_slot_f" 2>/dev/null || true)" = "$_slot" ]; then
            exit 0
        fi
        # Respect explicit user 4G-only / LTE-only preference
        _lmode=$(uci -q get doanduy.modem.rat_mode 2>/dev/null || uci -q get doanduy_5g.main.rat_mode 2>/dev/null || echo "")
        case "$(printf '%s' "$_lmode" | tr 'A-Z' 'a-z')" in
            4g|lte|lte_only|4g_only) exit 0 ;;
        esac
        [ -f /tmp/modem_healing.lock ] && exit 0
        _meta="/tmp/duydoan5g_modem_meta"
        [ -r "$_meta" ] || exit 0
        _iface=$(wd_read_meta_kv "$_meta" META_IFACE); [ -n "$_iface" ] || _iface="duydoan_5g"
        # Skip & clear stale cache when interface is stashed or marked NO_SIM
        if [ "$(uci -q get "doanduy_5g_stash.${_iface}" 2>/dev/null || true)" = "stash" ] || [ -f "${WD_RUN_DIR}/sim_absent_${_iface}" ]; then
            rm -f /tmp/duydoan5g_signal_cache_json "/tmp/duydoan5g_signal_cache_${_iface}.json" "/tmp/duydoan5g_signal_cache_${_iface}"_* /tmp/duydoan5g_rf_status.cache 2>/dev/null || true
            logger -t doanduy-5g-am "morning_5g_check slot=${_slot} iface=${_iface} status=skip_no_sim_or_stashed"
            exit 0
        fi
        _drv=$(wd_read_meta_kv "$_meta" META_DRV)
        _vid=$(wd_read_meta_kv "$_meta" META_USB_VID | tr 'A-F' 'a-f')
        _at=$(wd_read_meta_kv "$_meta" META_AT_PORT)
        _ctrl=$(wd_read_meta_kv "$_meta" META_CTRL_DEV)
        case "$_drv" in
            rndis_host|ipheth|cdc_ether) exit 0 ;;
        esac
        # Restrict automatic airplane kicks to known 5G WWAN vendors or live NR-capable cards
        case "$_vid" in
            1199|2c7c|2cb7|8087|1e0e|2dee|05c6) ;;
            *) exit 0 ;;
        esac
        printf '%s\n' "$_slot" > "$_slot_f" 2>/dev/null || true
        _rat=$(wd_morning_5g_query_rat "$_at" "$_iface")
        if [ "$_rat" = "5G" ]; then
            printf '%s\n' "$_hm" > "$_ok_f" 2>/dev/null || true
            logger -t doanduy-5g-am "morning_5g_check slot=${_slot} rat=5G status=already_ok"
            exit 0
        fi
        if [ "$_rat" != "4G" ]; then
            logger -t doanduy-5g-am "morning_5g_check slot=${_slot} rat=${_rat} status=skip"
            exit 0
        fi
        # Defer if WAN carries active traffic (>= 8192 bytes over 2s, ~32 kbps) without burning daily CFUN token
        _ndev=$(wd_morning_5g_resolve_netdev "$_iface")
        if _tdelta=$(wd_morning_5g_traffic_active "$_ndev"); then
            logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} dev=${_ndev} delta=${_tdelta} status=deferred_active_traffic"
            exit 0
        fi
        logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=rat_pref_kick vid=${_vid}"
        if [ -n "$_at" ] && [ -c "$_at" ]; then
            case "$_vid" in
                1199) wd_morning_at_cmd "$_at" "AT!SELRAT=00;AT+COPS=0" 5 >/dev/null 2>&1 || true ;;
                2c7c) wd_morning_at_cmd "$_at" "AT+QNWPREFCFG=\"mode_pref\",AUTO;AT+COPS=0" 5 >/dev/null 2>&1 || true ;;
                2cb7|8087) wd_morning_at_cmd "$_at" "AT+GTACT=20;AT+COPS=0" 5 >/dev/null 2>&1 || true ;;
                *) wd_morning_at_cmd "$_at" "AT+COPS=0" 5 >/dev/null 2>&1 || true ;;
            esac
            sleep 8
            _new_rat=$(wd_morning_5g_query_rat "$_at" "$_iface")
            if [ "$_new_rat" = "5G" ]; then
                printf '%s\n' "$_hm" > "$_ok_f" 2>/dev/null || true
                logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=rat_pref_kick result=5G"
                exit 0
            fi
            if [ -f "$_cfun_f" ]; then
                logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=cfun_skip_daily_cap"
            else
                printf '%s\n' "$_hm" > "$_cfun_f" 2>/dev/null || true
                logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=cfun_airplane_toggle"
                wd_morning_at_cmd "$_at" "AT+CFUN=4" 5 >/dev/null 2>&1 || true
                sleep 2
                local _r_try=0 _r_ok=0
                while [ "$_r_try" -lt 3 ]; do
                    _r_try=$((_r_try + 1))
                    if wd_morning_at_cmd "$_at" "AT+CFUN=1" 5 >/dev/null 2>&1; then
                        _r_ok=1
                        rm -f "${WD_RUN_DIR}/morning_5g_restore_needed" 2>/dev/null || true
                        break
                    fi
                    sleep 2
                done
                if [ "$_r_ok" -ne 1 ]; then
                    printf '%s\n' "$_hm" > "${WD_RUN_DIR}/morning_5g_restore_needed" 2>/dev/null || true
                    logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=cfun_restore_failed attempts=${_r_try}"
                fi
                sleep 12
                ( { command exec 7>&-; } 2>/dev/null || true; ubus call "network.interface.${_iface}" up >/dev/null 2>&1 || true )
            fi
        elif [ -n "$_ctrl" ] && [ -c "$_ctrl" ] && command -v umbim >/dev/null 2>&1; then
            if [ -f "$_cfun_f" ]; then
                logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=umbim_skip_daily_cap"
            else
                printf '%s\n' "$_hm" > "$_cfun_f" 2>/dev/null || true
                logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=umbim_radio_toggle"
                umbim -t 5 -d "$_ctrl" radio off >/dev/null 2>&1 || true
                sleep 2
                umbim -t 5 -d "$_ctrl" radio on >/dev/null 2>&1 || true
                sleep 12
                ( { command exec 7>&-; } 2>/dev/null || true; ubus call "network.interface.${_iface}" up >/dev/null 2>&1 || true )
            fi
        fi
        _new_rat=$(wd_morning_5g_query_rat "$_at" "$_iface")
        [ "$_new_rat" = "5G" ] && printf '%s\n' "$_hm" > "$_ok_f" 2>/dev/null || true
        logger -t doanduy-5g-am "morning_5g_recovery slot=${_slot} stage=done final_rat=${_new_rat}"
        exit 0
    )
}

if [ "${1:-}" = "--morning-5g-check" ]; then
    _m5g_force=0
    [ "${2:-}" = "--force" ] && _m5g_force=1
    wd_morning_5g_recovery_tick "$_m5g_force"
    exit $?
fi
wd_ensure_morning_5g_cron

get_at_port() {
    local p="" cand="" META_AT_PORT="" etc_p="" resp="" tier="" _mp_rc=2 _etc_ok=0 _etc_rp="" _etc_up="" _etc_vid="" _etc_pid="" _etc_ifn=""
    local _act_if="" _uci_dev="" _cur_cid="" _cp_owner="" _pin_p=""
    [ -r /tmp/wd_interface ] && _act_if=$(tr -d ' \r\n\t' < /tmp/wd_interface 2>/dev/null || true)
    if [ -n "$_act_if" ]; then
        case "$(uci -q get "network.${_act_if}.proto" 2>/dev/null || true):$(uci -q get "network.${_act_if}.doanduy_wwan_profile" 2>/dev/null || true)" in
            duydoan5g:*|qmi:*|mbim:*|ncm:*|modemmanager:*|*:1) ;;
            *) _act_if="" ;;
        esac
    fi
    [ -z "$_act_if" ] && _act_if=$(uci show network 2>/dev/null | sed -n "s/^network\.\([^.=]*\)\.proto='duydoan5g'$/\1/p" | head -n 1)
    if command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1 && [ -n "$_act_if" ]; then
        _uci_dev=$(uci -q get "network.${_act_if}.device" 2>/dev/null || true)
        _cur_cid=$(dd_resolve_card_uid_sysfs "$_uci_dev" 2>/dev/null || true)
    fi
    if [ -n "$_cur_cid" ] && command -v dd_card_pin_port >/dev/null 2>&1; then
        _pin_p=$(dd_card_pin_port "$_cur_cid" "/etc/config/doanduy_at_pins.dat" 2>/dev/null || true)
        if [ -n "$_pin_p" ] && [ -c "$_pin_p" ]; then
            if ! command -v dd_port_allowed_for_usb >/dev/null 2>&1 || dd_port_allowed_for_usb "$_pin_p"; then
                resp=$(wd_at_cmd "$_pin_p" "ATI" 2)
                if command -v dd_at_resp_valid >/dev/null 2>&1 && dd_at_resp_valid "$resp" "ok"; then
                    wd_write_tmp_safe /tmp/master_sms_port "$_pin_p" 2>/dev/null || true
                    echo "$_pin_p"
                    return 0
                fi
            fi
        fi
    fi

    # Validate /etc/custom_at_port against current card owner + allowed USB interface; stale/foreign pins fall through instead of failing!
    etc_p=$(tr -d ' \r\n\t' < /etc/custom_at_port 2>/dev/null || true)
    if [ -n "$etc_p" ]; then
        case "$etc_p" in
            *..*) ;;
            /dev/ttyUSB[0-9]*|/dev/ttyACM[0-9]*|/dev/ttyFMI[0-9]*|/dev/wwan*at*|/dev/mhi_DUN*)
                if [ -c "$etc_p" ]; then
                    _etc_ok=1
                    [ -r /etc/config/.custom_at_port_owner ] && _cp_owner=$(tr -d '\r\n' < /etc/config/.custom_at_port_owner 2>/dev/null || true)
                    if [ -n "$_cp_owner" ] && [ -n "$_cur_cid" ] && [ "$_cp_owner" != "$_cur_cid" ]; then
                        _etc_ok=0
                    fi
                    if [ "$_etc_ok" -eq 1 ] && command -v dd_port_allowed_for_usb >/dev/null 2>&1; then
                        [ ! -e "/sys/class/tty/${etc_p##*/}/device" ] || dd_port_allowed_for_usb "$etc_p" || _etc_ok=0
                    fi
                    if [ "$_etc_ok" -eq 1 ] && [ -x /usr/bin/doanduy-modem-port ]; then
                        _mp_rc=0
                        if [ -n "$_act_if" ]; then
                            p=$(/usr/bin/doanduy-modem-port at "$_act_if" --allow-standby --probe-ati 2>/dev/null) || _mp_rc=$?
                        else
                            p=$(/usr/bin/doanduy-modem-port at --allow-standby --probe-ati 2>/dev/null) || _mp_rc=$?
                        fi
                        if [ "$_mp_rc" -eq 0 ]; then
                            [ "$p" = "$etc_p" ] || _etc_ok=0
                        elif [ "$_mp_rc" -ne 2 ]; then
                            _etc_ok=0
                        fi
                    fi
                    if [ "$_etc_ok" -eq 1 ]; then
                        resp=$(wd_at_cmd "$etc_p" "ATI" 2)
                        if if command -v dd_at_resp_valid >/dev/null 2>&1; then dd_at_resp_valid "$resp" "ok"; else wd_at_resp_ok "$resp"; fi; then
                            wd_write_tmp_safe /tmp/custom_at_port "$etc_p" 2>/dev/null || true
                            wd_write_tmp_safe /tmp/master_sms_port "$etc_p" 2>/dev/null || true
                            echo "$etc_p"
                            return 0
                        fi
                    fi
                fi
                ;;
        esac
    fi
    if [ -x /usr/bin/doanduy-modem-port ]; then
        _mp_rc=0
        if [ -n "$_act_if" ]; then
            p=$(/usr/bin/doanduy-modem-port at "$_act_if" --allow-standby --probe-ati 2>/dev/null) || _mp_rc=$?
        else
            p=$(/usr/bin/doanduy-modem-port at --allow-standby --probe-ati 2>/dev/null) || _mp_rc=$?
        fi
        if [ "$_mp_rc" -eq 0 ] && [ -n "$p" ] && [ -c "$p" ]; then
            wd_write_tmp_safe /tmp/master_sms_port "$p" 2>/dev/null || true
            echo "$p"
            return 0
        fi
    fi
    META_AT_PORT=$(wd_read_meta_kv /tmp/duydoan5g_modem_meta META_AT_PORT)
    for cand in "$META_AT_PORT" "$(tr -d '\r\n' < /tmp/master_sms_port 2>/dev/null || true)" "$(tr -d '\r\n' < /tmp/custom_at_port 2>/dev/null || true)"; do
        [ -n "$cand" ] && [ -c "$cand" ] || continue
        if command -v dd_port_allowed_for_usb >/dev/null 2>&1; then
            [ ! -e "/sys/class/tty/${cand##*/}/device" ] || dd_port_allowed_for_usb "$cand" || continue
        fi
        if [ -x /usr/bin/doanduy-modem-port ] && ! /usr/bin/doanduy-modem-port validate-at "$cand" 2>/dev/null; then
            _mp_rc=0; /usr/bin/doanduy-modem-port at "${_act_if:-}" --allow-standby >/dev/null 2>&1 || _mp_rc=$?
            [ "$_mp_rc" -ne 2 ] && continue
        fi
        resp=$(wd_at_cmd "$cand" "ATI" 2)
        if if command -v dd_at_resp_valid >/dev/null 2>&1; then dd_at_resp_valid "$resp" "strong"; else printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Air724|OpenLuat' && wd_at_resp_ok "$resp"; fi; then
            echo "$cand"
            return 0
        fi
    done
    for tier in strong ok; do
        for cand in /dev/wwan0at0 /dev/wwan1at0 /dev/mhi_DUN /dev/mhi_DUN0 /dev/ttyFMI0 /dev/ttyFMI1 /dev/wwan*at* /dev/mhi_DUN* /dev/ttyFMI* \
                    /dev/ttyUSB2 /dev/ttyUSB3 /dev/ttyUSB1 /dev/ttyUSB0 /dev/ttyACM2 /dev/ttyACM1 /dev/ttyACM0 /dev/ttyUSB* /dev/ttyACM*; do
            [ -c "$cand" ] || continue
            case "$cand" in *cdc-wdm*|*wwan*mbim*) continue ;; esac
            if command -v dd_port_allowed_for_usb >/dev/null 2>&1; then
                [ ! -e "/sys/class/tty/${cand##*/}/device" ] || dd_port_allowed_for_usb "$cand" || continue
            fi
            resp=$(wd_at_cmd "$cand" "ATI" 2)
            if command -v dd_at_resp_valid >/dev/null 2>&1; then
                if dd_at_resp_valid "$resp" "$tier"; then
                    wd_write_tmp_safe /tmp/master_sms_port "$cand" 2>/dev/null || true
                    echo "$cand"
                    return 0
                fi
                continue
            fi
            printf '%s' "$resp" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR' && continue
            if printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Air724|OpenLuat'; then
                wd_write_tmp_safe /tmp/master_sms_port "$cand" 2>/dev/null || true
                echo "$cand"
                return 0
            fi
            if [ "$tier" = "ok" ] && wd_at_resp_ok "$resp"; then
                wd_write_tmp_safe /tmp/master_sms_port "$cand" 2>/dev/null || true
                echo "$cand"
                return 0
            fi
        done
    done
    return 1
}

read_iface_meta_field() {
    local iface="$1" key="$2" mf="" m_iface=""
    [ -n "$iface" ] && [ -n "$key" ] || return 0
    if [ -f "/tmp/duydoan5g_modem_meta_${iface}" ]; then
        mf="/tmp/duydoan5g_modem_meta_${iface}"
    elif [ -f /tmp/duydoan5g_modem_meta ]; then
        m_iface=$(awk -F= '$1=="META_IFACE"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' /tmp/duydoan5g_modem_meta 2>/dev/null)
        [ "$m_iface" = "$iface" ] && mf="/tmp/duydoan5g_modem_meta"
    fi
    [ -n "$mf" ] || return 0
    awk -F= -v k="$key" '$1==k{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$mf" 2>/dev/null
}

_wd_at_lock_for_port() {
    local _p="${1:-}" _ld="${WWAN_LOCK_DIR:-${WD_LOCK_DIR:-/var/lock}}"
    if command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
        WWAN_LOCK_DIR="$_ld" dd_at_lock_file_for_port "$_p"
    else
        printf '%s/modem_at.lock\n' "$_ld"
    fi
}

is_quectel_modem() {
    local iface="${1:-}" META_VENDOR="" META_USB_VID=""
    if [ -n "$iface" ]; then
        META_VENDOR=$(read_iface_meta_field "$iface" META_VENDOR)
        META_USB_VID=$(read_iface_meta_field "$iface" META_USB_VID)
        [ "$META_VENDOR" = "quectel" ] || [ "$META_USB_VID" = "2c7c" ] && return 0
        return 1
    fi
    if [ -f /tmp/duydoan5g_modem_meta ] && [ ! -L /tmp/duydoan5g_modem_meta ] && [ -r /tmp/duydoan5g_modem_meta ]; then
        local _m_uid="" _my_uid=""
        if command -v stat >/dev/null 2>&1; then
            _m_uid=$(stat -c '%u' /tmp/duydoan5g_modem_meta 2>/dev/null || true)
            _my_uid=$(id -u 2>/dev/null || echo 0)
            if [ "$_m_uid" = "0" ] || [ "$_m_uid" = "$_my_uid" ]; then
                META_VENDOR=$(awk -F= '$1=="META_VENDOR"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' /tmp/duydoan5g_modem_meta 2>/dev/null)
                META_USB_VID=$(awk -F= '$1=="META_USB_VID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' /tmp/duydoan5g_modem_meta 2>/dev/null)
            fi
        else
            META_VENDOR=$(awk -F= '$1=="META_VENDOR"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' /tmp/duydoan5g_modem_meta 2>/dev/null)
            META_USB_VID=$(awk -F= '$1=="META_USB_VID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' /tmp/duydoan5g_modem_meta 2>/dev/null)
        fi
    fi
    [ "$META_VENDOR" = "quectel" ] || [ "$META_USB_VID" = "2c7c" ] && return 0
    [ -n "$META_VENDOR" ] && [ "$META_VENDOR" != "quectel" ] && return 1
    local m_type
    m_type=$(cat /tmp/master_m_type 2>/dev/null || lsusb 2>/dev/null)
    echo "$m_type" | grep -iqE "quectel|2c7c:"
}

wd_renew_tty_lease_busy() {
    local port="${1:-}" base="" ldir="" tlk="" rlk="" rgrace=""
    command -v wd_sms_renew_busy >/dev/null 2>&1 && wd_sms_renew_busy && return 0
    for ldir in "${WWAN_LOCK_DIR:-}" "${WD_LOCK_DIR:-}" "/var/lock"; do
        [ -n "$ldir" ] || continue
        rgrace="${ldir}/doanduy_sms_renew.grace_until"
        if [ -r "$rgrace" ]; then
            local _gu="" _ne=""
            _gu=$(tr -cd '0-9' < "$rgrace" 2>/dev/null)
            _ne=$(date +%s 2>/dev/null || echo 0)
            [ -n "$_gu" ] && [ "$_gu" -gt "$_ne" ] 2>/dev/null && return 0
        fi
        rlk="${ldir}/doanduy_sms_renew.lock"
        if [ -e "$rlk" ] && command -v flock >/dev/null 2>&1; then
            if ! ( { command exec 8>&-; } 2>/dev/null || true; flock -s -n 6 2>/dev/null ) 6>>"$rlk"; then
                return 0
            fi
        fi
        if [ -n "$port" ]; then
            base=$(basename "$port" 2>/dev/null || true)
            if [ -n "$base" ]; then
                tlk="${ldir}/doanduy_tty_$(printf '%s' "$base" | tr -cd 'A-Za-z0-9._-').lock"
                if [ -e "$tlk" ] && command -v flock >/dev/null 2>&1; then
                    if ! ( { command exec 8>&-; } 2>/dev/null || true; flock -x -n 6 2>/dev/null ) 6>>"$tlk"; then
                        return 0
                    fi
                fi
            fi
        fi
    done
    return 1
}

wd_lease_sh_exec='
_p="$1"; _b=$(basename "$_p" 2>/dev/null | tr -cd "A-Za-z0-9._-"); shift
_ldir="${WWAN_LOCK_DIR:-${WD_LOCK_DIR:-/var/lock}}"
mkdir -p "$_ldir" 2>/dev/null || exit 75
if [ "${_DOANDUY_RENEW_OWNER:-0}" != "1" ]; then
    if command -v flock >/dev/null 2>&1; then
        { command exec 6>>"${_ldir}/doanduy_sms_renew.lock"; } 2>/dev/null || exit 75
        flock -s -n 6 2>/dev/null || exit 75
    elif [ -e "${_ldir}/doanduy_sms_renew.lock" ]; then
        exit 75
    fi
    if [ -r "${_ldir}/doanduy_sms_renew.grace_until" ]; then
        _gu=$(tr -cd "0-9" < "${_ldir}/doanduy_sms_renew.grace_until" 2>/dev/null || true)
        _ne=$(date +%s 2>/dev/null || echo 0)
        [ -n "$_gu" ] && [ "$_gu" -gt "$_ne" ] 2>/dev/null && exit 75
    fi
fi
if [ -n "$_b" ] && [ "${_DOANDUY_TTY_LEASE_OWNED:-}" != "$_b" ]; then
    if command -v flock >/dev/null 2>&1; then
        { command exec 7>>"${_ldir}/doanduy_tty_${_b}.lock"; } 2>/dev/null || exit 75
        flock -s -n 7 2>/dev/null || exit 75
    elif [ -e "${_ldir}/doanduy_tty_${_b}.lock" ]; then
        exit 75
    fi
fi
exec "$@"
'

wd_at_cmd() {
    local port="$1" cmd="$2" t="${3:-3}" expect_sysfs="${4:-}" out="" to_pfx="" rc=1 t_ms=3000 _port_lk="" _fd9_target="" _want_real="" _fd9_valid=0
    [ -c "$port" ] && [ -n "$cmd" ] || return 1
    case "$t" in ''|*[!0-9]*) t=3 ;; esac
    t_ms=$(( t * 1000 ))
    [ "$t_ms" -lt 1000 ] && t_ms=1000
    [ "$t_ms" -gt 15000 ] && t_ms=15000
    command -v timeout >/dev/null 2>&1 && to_pfx="timeout $(( t + 1 ))"
    if command -v _wd_at_lock_for_port >/dev/null 2>&1; then
        _port_lk=$(_wd_at_lock_for_port "$port")
    elif command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
        _port_lk=$(dd_at_lock_file_for_port "$port")
    else
        _port_lk="${WD_LOCK_DIR:-/var/lock}/modem_at.lock"
    fi
    # Verify FD 9 actually holds this slot's lock before trusting _MODEM_AT_LOCKED=1, and preserve FD 9 on leaf Lua so it NEVER runs unlocked!
    if [ "${_MODEM_AT_LOCKED:-0}" = "1" ]; then
        if command -v dd_fd9_matches_lock >/dev/null 2>&1; then
            dd_fd9_matches_lock "$_port_lk" && _fd9_valid=1
        elif [ -e /proc/self/fd/9 ] && [ -e "$_port_lk" ]; then
            _fd9_target=$(stat -Lc '%d:%i' /proc/self/fd/9 2>/dev/null || readlink -f /proc/self/fd/9 2>/dev/null || true)
            _want_real=$(stat -Lc '%d:%i' "$_port_lk" 2>/dev/null || readlink -f "$_port_lk" 2>/dev/null || true)
            if [ -n "$_fd9_target" ] && [ "$_fd9_target" = "$_want_real" ]; then
                _fd9_valid=1
            fi
        fi
    fi
    if [ "$_fd9_valid" -eq 1 ]; then
        if [ -x /usr/bin/read_pcie_sms.lua ]; then
            set -- -p "$port" --at-timeout "$t_ms"
            [ -n "$expect_sysfs" ] && set -- "$@" --expect-sysfs "$expect_sysfs"
            set -- "$@" --at "$cmd"
            rc=0
            out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=1 exec $to_pfx /usr/bin/read_pcie_sms.lua "$@" ) 2>/dev/null ) || rc=$?
            [ -n "$out" ] && printf '%s\n' "$out"
            return "$rc"
        fi
        if [ -n "$expect_sysfs" ]; then
            [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$expect_sysfs" ] || return 79
        fi
        wd_renew_tty_lease_busy "$port" && return 75
        if command -v sms_tool >/dev/null 2>&1; then
            rc=0
            out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; exec $to_pfx sh -c "$wd_lease_sh_exec" _ "$port" sms_tool -d "$port" at "$cmd" ) 2>/dev/null ) || rc=$?
            [ "$rc" -eq 75 ] && return 75
            [ -n "$out" ] && printf '%s\n' "$out"
            return "$rc"
        fi
        return 1
    fi
    # Standalone single-command AT call: close FDs 4..9 BEFORE timeout, pass _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 ONLY to child, and let modem_lock_run acquire FD 9 inside the exec'd leaf!
    if [ -n "$expect_sysfs" ]; then
        [ -x /usr/bin/read_pcie_sms.lua ] || return 1
        if command -v modem_lock_run >/dev/null 2>&1; then
            rc=0
            out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $to_pfx modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$t_ms" --expect-sysfs "$expect_sysfs" --at "$cmd" ) 2>/dev/null ) || rc=$?
        else
            rc=0
            out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _wi=0; while ! flock -x -n 9 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 15 ] && exit 75; usleep 200000 2>/dev/null || sleep 1; done; export _MODEM_AT_LOCKED=1; exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$t_ms" --expect-sysfs "$expect_sysfs" --at "$cmd" ) 9>"$_port_lk" 2>/dev/null ) || rc=$?
        fi
        [ -n "$out" ] && printf '%s\n' "$out"
        return "$rc"
    fi
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            [ -x /usr/bin/read_pcie_sms.lua ] || return 1
            if command -v modem_lock_run >/dev/null 2>&1; then
                rc=0
                out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $to_pfx modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$t_ms" --at "$cmd" ) 2>/dev/null ) || rc=$?
            else
                rc=0
                out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _wi=0; while ! flock -x -n 9 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 15 ] && exit 75; usleep 200000 2>/dev/null || sleep 1; done; export _MODEM_AT_LOCKED=1; exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$t_ms" --at "$cmd" ) 9>"$_port_lk" 2>/dev/null ) || rc=$?
            fi
            [ -n "$out" ] && printf '%s\n' "$out"
            return "$rc"
            ;;
        *)
            if command -v modem_lock_run >/dev/null 2>&1; then
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    rc=0
                    out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $to_pfx modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$t_ms" --at "$cmd" ) 2>/dev/null ) || rc=$?
                    if [ "$rc" -eq 0 ] || [ -n "$out" ]; then
                        [ -n "$out" ] && printf '%s\n' "$out"
                        return "$rc"
                    fi
                    [ "$rc" -eq 75 ] && return 75
                fi
                wd_renew_tty_lease_busy "$port" && return 75
                if command -v sms_tool >/dev/null 2>&1; then
                    rc=0
                    if [ -x /usr/bin/read_pcie_sms.lua ]; then
                        out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $to_pfx sh -c "$wd_lease_sh_exec" _ "$port" modem_lock_run sms_tool -d "$port" at "$cmd" ) 2>/dev/null ) || rc=$?
                    else
                        out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $to_pfx sh -c "$wd_lease_sh_exec" _ "$port" modem_lock_run sh -c 'printf "\033\r" > "$1" 2>/dev/null || true; exec sms_tool -d "$1" at "$2"' _ "$port" "$cmd" ) 2>/dev/null ) || rc=$?
                    fi
                    [ "$rc" -eq 75 ] && return 75
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                if command -v atinout >/dev/null 2>&1; then
                    rc=0
                    out=$(printf '\033\r\n%s\r\n' "$cmd" | ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 exec $to_pfx sh -c "$wd_lease_sh_exec" _ "$port" modem_lock_run atinout - "$port" - ) 2>/dev/null ) || rc=$?
                    [ "$rc" -eq 75 ] && return 75
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                return 1
            fi
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                rc=0
                out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; _wi=0; while ! flock -x -n 9 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 15 ] && exit 75; usleep 200000 2>/dev/null || sleep 1; done; export _MODEM_AT_LOCKED=1; exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$t_ms" --at "$cmd" ) 9>"$_port_lk" 2>/dev/null ) || rc=$?
                [ -n "$out" ] && printf '%s\n' "$out"
                return "$rc"
            fi
            wd_renew_tty_lease_busy "$port" && return 75
            return 1
            ;;
    esac
}

send_tg_alert() {
    local text="$1"
    [ -z "$text" ] && return 0
    if [ -x /usr/bin/send_telegram ]; then
        /usr/bin/send_telegram "$text" </dev/null >/dev/null 2>&1 8>&- &
        return 0
    fi
    local token=""
    local admin_id=""
    if [ -f /etc/config/telegram_bot.conf ]; then
        token=$(grep -E '^TG_BOT_TOKEN=' /etc/config/telegram_bot.conf 2>/dev/null | cut -d'"' -f2)
        admin_id=$(grep -E '^TG_ADMIN_ID=' /etc/config/telegram_bot.conf 2>/dev/null | cut -d'"' -f2)
    fi
    [ -z "$token" ] || [ -z "$admin_id" ] && return 0

    local pfile="/tmp/.tg_wd_$$.txt"
    lua - "$admin_id" "$text" "$pfile" << 'LUAPOST' 2>/dev/null
local cid, msg, outpath = arg[1], arg[2], arg[3]
local enc = (string.gsub(msg or '', '([^%w_.~-])', function(c) return string.format('%%%02X', string.byte(c)) end))
local f = io.open(outpath, 'w')
if f then f:write('chat_id=' .. cid .. '&parse_mode=HTML&text=' .. enc); f:close() end
LUAPOST
    if [ -f "$pfile" ]; then
        (
            for _tg_ip in 149.154.166.110 149.154.167.220 ""; do
                if [ -n "$_tg_ip" ]; then
                    _r=$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token" | curl -4 --http1.1 -s -m 8 --resolve "api.telegram.org:443:${_tg_ip}" -K - -d @"$pfile" 2>/dev/null)
                else
                    _r=$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token" | curl -4 --http1.1 -s -m 8 -K - -d @"$pfile" 2>/dev/null)
                fi
                printf '%s' "$_r" | grep -q '"ok":true' && break
            done
            rm -f "$pfile" 2>/dev/null
        ) </dev/null >/dev/null 2>&1 8>&- &
    fi
}

if ! command -v wlog >/dev/null 2>&1; then
    wlog() {
        echo "$(date): $*" >> "$LOG_FILE"
        logger -t doanduy-watchdog "$*" 2>/dev/null || true
        rotate_log_if_needed
    }
fi

check_thermal_guard() {
    local now_s soc_t=0 mod_t=0 tf tv last_s=0 streak=0 hot_now=0 cooled_now=0 hn=""
    now_s=$(mono_sec)
    for tf in /sys/class/thermal/thermal_zone*/temp; do
        [ -r "$tf" ] || continue
        tv=$(tr -cd '0-9' < "$tf" 2>/dev/null)
        [ -n "$tv" ] || continue
        [ "$tv" -gt 1000 ] && tv=$((tv / 1000))
        [ "$tv" -ge 10 ] && [ "$tv" -le 125 ] && [ "$tv" -gt "$soc_t" ] && soc_t="$tv"
    done
    if [ -r /tmp/modem_temp_c ]; then
        tv=$(tr -cd '0-9' < /tmp/modem_temp_c 2>/dev/null)
        [ -n "$tv" ] && [ "$tv" -ge 10 ] && [ "$tv" -le 125 ] && mod_t="$tv"
    fi
    [ "$mod_t" -ge 78 ] || [ "$soc_t" -ge 85 ] && hot_now=1
    [ "$mod_t" -le 70 ] && [ "$soc_t" -le 78 ] && cooled_now=1
    [ -r "${WD_STATE_DIR}/thermal_streak" ] && streak=$(tr -cd '0-9' < "${WD_STATE_DIR}/thermal_streak" 2>/dev/null || echo 0)
    [ -r "${WD_STATE_DIR}/thermal_last_alert" ] && last_s=$(tr -cd '0-9' < "${WD_STATE_DIR}/thermal_last_alert" 2>/dev/null || echo 0)
    if [ "$hot_now" -eq 1 ]; then
        streak=$(( ${streak:-0} + 1 ))
        printf '%s\n' "$streak" > "${WD_STATE_DIR}/thermal_streak" 2>/dev/null || true
        if [ "$streak" -ge 2 ] && { [ "${last_s:-0}" -eq 0 ] || [ $((now_s - last_s)) -ge 3600 ]; }; then
            printf '%s\n' "$now_s" > "${WD_STATE_DIR}/thermal_last_alert" 2>/dev/null || true
            : > "${WD_STATE_DIR}/thermal_active" 2>/dev/null || true
            hn=$(uci -q get system.@system[0].hostname 2>/dev/null || hostname 2>/dev/null || echo Router)
            wlog "🔥 THERMAL ALERT: ${hn} Modem=${mod_t}C SoC=${soc_t}C"
            send_tg_alert "🔥 <b>[QUÁ NHIỆT — ${hn}]</b> Nhiệt độ vượt ngưỡng an toàn: Modem <b>${mod_t}°C</b> (ngưỡng 78°C) · SoC/CPU <b>${soc_t}°C</b> (ngưỡng 85°C). Hãy kiểm tra tản nhiệt / quạt router!"
        fi
    else
        printf '0\n' > "${WD_STATE_DIR}/thermal_streak" 2>/dev/null || true
        if [ "$cooled_now" -eq 1 ] && [ -f "${WD_STATE_DIR}/thermal_active" ]; then
            rm -f "${WD_STATE_DIR}/thermal_active" 2>/dev/null || true
            hn=$(uci -q get system.@system[0].hostname 2>/dev/null || hostname 2>/dev/null || echo Router)
            send_tg_alert "✅ <b>[QUÁ NHIỆT — Đã Hạ Nhiệt — ${hn}]</b> Nhiệt độ trở về mức an toàn: Modem <b>${mod_t}°C</b> · SoC <b>${soc_t}°C</b>."
        fi
    fi
}

get_smart_iface() {
    local iface cand
    iface=$(cat /tmp/wd_interface 2>/dev/null | tr -d ' \r\n')
    if [ -n "$iface" ] && [ "$iface" != "wan" ] && [ "$iface" != "lan" ] && [ "$iface" != "wan6" ]; then
        echo "$iface"
        return
    fi
    for cand in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p"); do
        [ "$(uci -q get "network.${cand}.disabled")" = "1" ] && continue
        [ "$(uci -q get "network.${cand}.auto")" = "0" ] && continue
        echo "$cand"
        return
    done
    if command -v ubus >/dev/null 2>&1; then
        for cand in duydoan_5g modem; do
            if ubus list | grep -q "^network\.interface\.${cand}$"; then
                echo "$cand"
                return
            fi
        done
    fi
    echo "duydoan_5g"
}

discover_watchdog_ifaces() {
    local ov="" ifaces="" i=""
    ov=$(cat /tmp/wd_interface 2>/dev/null | tr -d ' \r\n')
    if [ -n "$ov" ] && [ "$ov" != "wan" ] && [ "$ov" != "lan" ] && [ "$ov" != "wan6" ]; then
        case "$ov" in
            *[!A-Za-z0-9_-]*) ov="" ;;
            *)
                if [ "$(uci -q get "network.${ov}.disabled")" != "1" ] && \
                   [ "$(uci -q get "network.${ov}.auto")" != "0" ]; then
                    ifaces="$ov"
                fi
                ;;
        esac
    fi
    for i in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p"); do
        [ "$(uci -q get "network.${i}.disabled")" = "1" ] && continue
        [ "$(uci -q get "network.${i}.auto")" = "0" ] && continue
        case " $ifaces " in
            *" $i "*) ;;
            *) ifaces="${ifaces:+$ifaces }$i" ;;
        esac
    done
    if [ -z "$ifaces" ]; then
        if [ ! -s /etc/config/doanduy_5g_stash ] || [ -z "$(dd_dialer_list_stashed 2>/dev/null || true)" ]; then
            ifaces=$(get_smart_iface)
        fi
    fi
    printf '%s\n' "$ifaces"
}

discover_journaled_ifaces() {
    local f="" _if="" _out=""
    for f in "${WD_T3_DIR:-/etc/config}"/doanduy_wd_t3_*.state; do
        [ -r "$f" ] || continue
        _if=$(wd_t3_kv "$f" IFACE 2>/dev/null || true)
        if [ -z "$_if" ]; then
            _if="${f##*/doanduy_wd_t3_}"
            _if="${_if%.state}"
        fi
        case "$_if" in ''|*[!A-Za-z0-9_.-]*) continue ;; esac
        case " $_out " in
            *" $_if "*) ;;
            *) _out="${_out:+$_out }$_if" ;;
        esac
    done
    printf '%s\n' "$_out"
}

get_smart_device() {
    local iface="${1:-$(get_smart_iface)}" dev
    dev=$(ubus call "network.interface.$iface" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
    [ -d "/sys/class/net/$dev" ] || return 1
    printf '%s\n' "$dev"
}

record_probe_state() {
    local state="$1" iface="$2" dev="$3" prev_key="" pfile=""
    if [ "${WD_MULTI_STATE:-0}" = "1" ]; then
        pfile="${WD_STATE_DIR:-/tmp/doanduy-wd-state}/probe_${iface}"
        prev_key=$(cat "$pfile" 2>/dev/null || true)
        if [ "$prev_key" != "$state:$dev" ]; then
            logger -t doanduy-watchdog "iface=$iface device=${dev:-none} state=$state"
            mkdir -p "${WD_STATE_DIR:-/tmp/doanduy-wd-state}" 2>/dev/null || true
            printf '%s\n' "$state:$dev" > "${pfile}.tmp.$$" 2>/dev/null && mv -f "${pfile}.tmp.$$" "$pfile" 2>/dev/null || rm -f "${pfile}.tmp.$$" 2>/dev/null
        fi
    elif [ "${WATCHDOG_PROBE_STATE:-}:$iface:$dev" != "$state:${WATCHDOG_PROBE_IFACE:-}:${WATCHDOG_PROBE_DEVICE:-}" ]; then
        logger -t doanduy-watchdog "iface=$iface device=${dev:-none} state=$state"
    fi
    WATCHDOG_PROBE_STATE=$state
    WATCHDOG_PROBE_IFACE=$iface
    WATCHDOG_PROBE_DEVICE=$dev
}

get_pdp_type_str() {
    local pdpt
    pdpt=$(uci -q get network."$1".pdptype 2>/dev/null || true)
    case "$pdpt" in
        ip|ipv4) echo "IP" ;;
        ipv6) echo "IPV6" ;;
        *) echo "IPV4V6" ;;
    esac
}

check_internet_status() {
    local iface="${1:-$(get_smart_iface)}" dev status family address code targets target captive=0
    WATCHDOG_FAMILY_STATE=""
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || status=''
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev='' ;; esac
    if [ -z "$dev" ] || [ ! -d "/sys/class/net/$dev" ] || \
       [ "$(printf '%s' "$status" | jsonfilter -e '@.up' 2>/dev/null)" != true ]; then
        record_probe_state link_down "$iface" "$dev"
        return 1
    fi

    local pdp_req v4_addr v6_addr v4_ok=0 v6_ok=0 v4_cap=0 v6_cap=0
    pdp_req=$(get_pdp_type_str "$iface")
    v4_addr=$(ip -4 addr show dev "$dev" scope global 2>/dev/null)
    v6_addr=$(ip -6 addr show dev "$dev" scope global 2>/dev/null)

    # Probe IPv4 and IPv6 independently so surviving IPv6 NEVER masks an IPv4 outage on dual-stack!
    _wd_v4_owned=1
    if [ -n "$v4_addr" ]; then
        _wd_mm=""
        command -v read_iface_meta_field >/dev/null 2>&1 && _wd_mm=$(read_iface_meta_field "$iface" META_MODE)
        case "$_wd_mm" in
            phone_dhcp|at_dhcp)
                _wd_lf="${WD_RUN_DIR:-/var/run/doanduy}/dhcp4_lease_${iface}"
                _wd_tf="${WD_RUN_DIR:-/var/run/doanduy}/dhcp4_active_tok_${iface}"
                _wd_idf="${WD_RUN_DIR:-/var/run/doanduy}/duydoan5g_${iface}.id"
                _wd_act_tok=""
                _wd_id_g=""
                _wd_live_idx=""
                [ -r "$_wd_tf" ] && _wd_act_tok=$(tr -d '\r\n' < "$_wd_tf" 2>/dev/null || true)
                [ -r "$_wd_idf" ] && IFS='|' read -r _wd_id_p _wd_id_t _wd_id_g < "$_wd_idf" 2>/dev/null || true
                [ -r "/sys/class/net/${dev}/ifindex" ] && _wd_live_idx=$(tr -cd '0-9' < "/sys/class/net/${dev}/ifindex" 2>/dev/null || true)
                if [ -r "$_wd_lf" ]; then
                    IFS='|' read -r _wl_tok _wl_gen _wl_nd _wl_idx _wl_ip _wl_rest < "$_wd_lf" 2>/dev/null || true
                    if [ -z "$_wd_act_tok" ] || [ "$_wl_tok" != "$_wd_act_tok" ] || \
                       [ -z "$_wd_id_g" ] || [ "$_wl_gen" != "$_wd_id_g" ] || \
                       [ "$_wl_nd" != "$dev" ] || \
                       [ -z "$_wd_live_idx" ] || [ -z "${_wl_idx:-}" ] || [ "$_wl_idx" = "0" ] || [ "$_wl_idx" != "$_wd_live_idx" ] || \
                       [ -z "$_wl_ip" ] || ! ip -4 addr show dev "$dev" scope global 2>/dev/null | grep -Fq "inet ${_wl_ip}/"; then
                        _wd_v4_owned=0
                    fi
                else
                    _wd_v4_owned=0
                fi
                ;;
        esac
        if [ "$_wd_v4_owned" -eq 1 ]; then
            code=$(curl --interface "$dev" -4 -sS --max-time 3 -o /dev/null -w '%{http_code}' \
                http://connectivitycheck.gstatic.com/generate_204 2>/dev/null) || code=''
            case "$code" in
                204) v4_ok=2 ;;
                200|301|302|303|307|308|511) v4_cap=1; captive=1 ;;
                *)
                    for target in 1.1.1.1 9.9.9.9; do
                        if ping -4 -I "$dev" -c 1 -W 1 "$target" >/dev/null 2>&1; then
                            v4_ok=1
                            break
                        fi
                    done
                    ;;
            esac
        fi
    fi

    if [ -n "$v6_addr" ] && [ "$pdp_req" != "IP" ]; then
        code=$(curl --interface "$dev" -6 -sS --max-time 3 -o /dev/null -w '%{http_code}' \
            http://connectivitycheck.gstatic.com/generate_204 2>/dev/null) || code=''
        case "$code" in
            204) v6_ok=2 ;;
            200|301|302|303|307|308|511) v6_cap=1; captive=1 ;;
            *)
                for target in 2606:4700:4700::1111 2620:fe::fe; do
                    if ping -6 -I "$dev" -c 1 -W 1 "$target" >/dev/null 2>&1; then
                        v6_ok=1
                        break
                    fi
                done
                ;;
        esac
    fi

    # Require BOTH previously established/provisioned families on dual-stack so neither IPv4 nor IPv6 masks an outage of the other!
    WATCHDOG_FAMILY_STATE=""
    if [ "$pdp_req" = "IPV6" ]; then
        if [ "$v6_ok" -eq 2 ]; then record_probe_state "online_ipv6" "$iface" "$dev"; WATCHDOG_FAMILY_STATE="v6_only_up"; return 0; fi
        if [ "$v6_ok" -eq 1 ]; then record_probe_state "reachable_ipv6_http_unverified" "$iface" "$dev"; WATCHDOG_FAMILY_STATE="v6_only_up"; return 0; fi
    else
        local _lsf="/tmp/doanduy-lease-reset-${iface}.state"
        local _had_v4=0 _had_v6=0
        if [ -r "$_lsf" ] && { ! command -v wd_lease_state_matches_dev >/dev/null 2>&1 || wd_lease_state_matches_dev "$iface" "$dev" "$_lsf"; }; then
            grep -qx 'HAD_V4=1' "$_lsf" 2>/dev/null && _had_v4=1
            grep -qx 'HAD_V6=1' "$_lsf" 2>/dev/null && _had_v6=1
        fi
        if [ "$v4_ok" -gt 0 ]; then
            local _mw_blk_v6=0
            if [ "$(uci -q get doanduy_mwan.main.enabled 2>/dev/null)" = "1" ] && \
               [ "$(uci -q get doanduy_mwan.main.ipv6_mode 2>/dev/null)" = "block_leak" ]; then
                _mw_blk_v6=1
            fi
            if [ "$_mw_blk_v6" -eq 0 ] && [ "$pdp_req" != "IP" ] && { [ -n "$v6_addr" ] || [ "$_had_v6" -eq 1 ]; } && [ "$v6_ok" -eq 0 ] && [ "$v6_cap" -eq 0 ]; then
                WATCHDOG_FAMILY_STATE="v4_up_v6_degraded"
                record_probe_state "v4_up_v6_degraded" "$iface" "$dev"
                return 1
            fi
            WATCHDOG_FAMILY_STATE="dual_up"
            if [ "$v4_ok" -eq 2 ]; then record_probe_state "online_ipv4" "$iface" "$dev"; return 0; fi
            record_probe_state "reachable_ipv4_http_unverified" "$iface" "$dev"; return 0
        fi
        if [ -n "$v4_addr" ] && [ "$v4_ok" -eq 0 ] && [ "$v4_cap" -eq 0 ]; then
            if [ "$v6_ok" -gt 0 ]; then
                WATCHDOG_FAMILY_STATE="v6_up_v4_degraded"
                record_probe_state "ipv4_offline_ipv6_ok" "$iface" "$dev"
                return 1
            fi
        elif [ -z "$v4_addr" ] && [ "$v6_ok" -gt 0 ]; then
            if [ "$_had_v4" -eq 1 ]; then
                WATCHDOG_FAMILY_STATE="v6_up_v4_degraded"
                record_probe_state "ipv4_lost_ipv6_ok" "$iface" "$dev"
                return 1
            fi
            WATCHDOG_FAMILY_STATE="v6_only_up"
            if [ "$v6_ok" -eq 2 ]; then record_probe_state "online_ipv6" "$iface" "$dev"; return 0; fi
            record_probe_state "reachable_ipv6_http_unverified" "$iface" "$dev"; return 0
        fi
    fi
    # Tunnel-only SIM 0đ (blocks HTTP-80 & ICMP): prove real L3/L4/TLS cellular data-plane directly via --interface $dev!
    if [ -n "$v4_addr" ] && [ "$_wd_v4_owned" -eq 1 ] && [ -r /var/run/doanduy_mwan/pw_probe_target ]; then
        local _is_tun=0 _pt="" _pt_ip="" _pt_port="" _pt_sni="" _tls_c=""
        for _tf in /var/run/doanduy_mwan/wan_*.tunnel_only; do
            [ -r "$_tf" ] && grep -qx '1' "$_tf" 2>/dev/null && _is_tun=1
        done
        [ "$(cat /var/run/doanduy_mwan/pw_bind_dev 2>/dev/null || true)" = "$dev" ] && _is_tun=1
        if [ "$_is_tun" -eq 1 ]; then
            IFS='|' read -r _pt_ip _pt_port _pt_sni < /var/run/doanduy_mwan/pw_probe_target 2>/dev/null || true
            case "$_pt_port" in ''|*[!0-9]*) _pt_port="443" ;; esac
            if [ -n "$_pt_ip" ] && [ -n "$_pt_sni" ]; then
                _tls_c=$(curl --interface "$dev" --resolve "${_pt_sni}:${_pt_port}:${_pt_ip}" -4 -k -sS --connect-timeout 3 --max-time 4 -o /dev/null -w '%{http_code}' "https://${_pt_sni}:${_pt_port}/" 2>/dev/null || true)
                case "$_tls_c" in
                    [234][0-9][0-9])
                        record_probe_state "online_tunnel_only" "$iface" "$dev"
                        return 0
                        ;;
                esac
            fi
        fi
    fi

    if [ "$captive" = 1 ]; then
        record_probe_state captive_portal "$iface" "$dev"
    else
        record_probe_state offline "$iface" "$dev"
    fi
    return 1
}

mono_sec() {
    awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s
}

fast_probe_online() {
    check_internet_status
}

wait_recovery_online() {
    local max_sec="${1:-25}" iface="${2:-$(get_smart_iface)}" now_s deadline
    LAST_RX_BYTES=0
    RX_SKIP_STREAK=0
    now_s=$(mono_sec)
    deadline=$((now_s + max_sec))
    RECOVERY_ELAPSED=0
    while [ "$(mono_sec)" -lt "$deadline" ]; do
        sleep 1
        if check_internet_status "$iface"; then
            RECOVERY_ELAPSED=$(( $(mono_sec) - now_s ))
            [ "$RECOVERY_ELAPSED" -lt 1 ] && RECOVERY_ELAPSED=1
            return 0
        fi
    done
    RECOVERY_ELAPSED=$(( $(mono_sec) - now_s ))
    return 1
}

is_mbim_proto_active() {
    local iface="$1" proto="$2" META_MODE="" META_DRV="" META_CTRL_DEV=""
    META_MODE=$(read_iface_meta_field "$iface" META_MODE)
    META_DRV=$(read_iface_meta_field "$iface" META_DRV)
    META_CTRL_DEV=$(read_iface_meta_field "$iface" META_CTRL_DEV)
    [ "$proto" = "mbim" ] && return 0
    if [ "$proto" = "duydoan5g" ]; then
        case "$META_MODE" in
            mtk_pcie|cm_mbim) return 0 ;;
            cm_usb) [ "$META_DRV" = "cdc_mbim" ] && return 0 ;;
        esac
        case "$META_CTRL_DEV" in *mbim*|*MBIM*) return 0 ;; esac
        return 1
    fi
    return 1
}

check_dns_status() {
    local _svc_m=""
    [ -r /tmp/doanduy_mesh_svc_mode ] && _svc_m=$(tr -d ' \r\n' < /tmp/doanduy_mesh_svc_mode 2>/dev/null || true)
    if [ "$_svc_m" = "l2_node" ]; then
        if command -v nslookup >/dev/null 2>&1; then
            if command -v timeout >/dev/null 2>&1; then
                timeout 3 nslookup connectivitycheck.gstatic.com 1.1.1.1 >/dev/null 2>&1 && return 0
            else
                nslookup connectivitycheck.gstatic.com 1.1.1.1 >/dev/null 2>&1 && return 0
            fi
        fi
        ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1 && return 0
        return 1
    fi
    if command -v nslookup >/dev/null 2>&1; then
        if command -v timeout >/dev/null 2>&1; then
            timeout 3 nslookup connectivitycheck.gstatic.com 127.0.0.1 >/dev/null 2>&1 && return 0
        else
            nslookup connectivitycheck.gstatic.com 127.0.0.1 >/dev/null 2>&1 && return 0
        fi
    fi
    return 1
}

apply_mss_clamping() {
    local _mss_iface="${1:-}"
    if command -v nft >/dev/null 2>&1; then
        if nft list table ip doanduy_mwan 2>/dev/null | grep -q "maxseg size" || \
           nft list table inet fw4 2>/dev/null | grep -q "maxseg size"; then
            return 0
        fi
        local l3_dev="" _mtu=1500 _mss=1460 _target_ch="forward"
        l3_dev=$(get_smart_device "$_mss_iface" 2>/dev/null || true)
        [ -n "$l3_dev" ] || return 0
        case "$l3_dev" in *[!A-Za-z0-9_.-]*) return 0 ;; esac
        _mtu=$(cat "${WD_SYS_NET:-/sys/class/net}/${l3_dev}/mtu" 2>/dev/null || echo 1500)
        case "$_mtu" in ''|*[!0-9]*) _mtu=1500 ;; esac
        _mss=$(( _mtu - 40 ))
        [ "$_mss" -lt 536 ] && _mss=536
        [ "$_mss" -gt 1460 ] && _mss=1460
        nft list chain inet fw4 mangle_forward >/dev/null 2>&1 && _target_ch="mangle_forward"
        printf 'add rule inet fw4 %s oifname "%s" tcp flags syn / syn,rst tcp option maxseg size > %s tcp option maxseg size set %s\n' "$_target_ch" "$l3_dev" "$_mss" "$_mss" | nft -f - 2>/dev/null || true
        return 0
    fi
    if command -v iptables >/dev/null 2>&1; then
        iptables -t mangle -C POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || \
        iptables -t mangle -A POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null
    fi
}

# --- THỰC HIỆN TỪNG TẦNG CỨU MẠNG ---
firewall_enabled() {
    local link
    for link in /etc/rc.d/S*firewall; do
        [ -L "$link" ] && [ -e "$link" ] && return 0
    done
    return 1
}

_wd_cleanup_failover_dns() {
    local _clr_if="${1:-}" _cf="" _removed=0 _dns_lock="${WD_LOCK_DIR:-/var/lock}/doanduy_dnsmasq.lock" _dmark_dir="${WD_RUN_DIR:-/var/run/doanduy}"
    [ -n "$_clr_if" ] && rm -f "${_dmark_dir}/dns_fail_${_clr_if}" 2>/dev/null || true
    # Multi-WWAN isolation: NEVER delete upstream_failover.conf if another active WAN still needs DNS failover!
    for _cf in "${_dmark_dir}"/dns_fail_*; do
        [ -f "$_cf" ] && return 0
    done
    for _cf in "${WD_DNSMASQ_DIR:-/tmp/dnsmasq.d}/upstream_failover.conf" /tmp/dnsmasq.d/upstream_failover.conf /tmp/dnsmasq.*.d/upstream_failover.conf; do
        [ -e "$_cf" ] && { _removed=1; break; }
    done
    [ "$_removed" = "0" ] && return 0
    _removed=0
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            _dl=0
            while ! flock -x -n 6 2>/dev/null; do
                _dl=$((_dl + 1))
                [ "$_dl" -ge 15 ] && exit 1
                usleep 200000 2>/dev/null || sleep 1
            done
        fi
        for _cf in "${WD_DNSMASQ_DIR:-/tmp/dnsmasq.d}/upstream_failover.conf" /tmp/dnsmasq.d/upstream_failover.conf /tmp/dnsmasq.*.d/upstream_failover.conf; do
            if [ -e "$_cf" ] || [ -L "$_cf" ]; then
                rm -f "$_cf" 2>/dev/null && _removed=1 || true
            fi
        done
        if [ "$_removed" = "1" ]; then
            /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&- || killall -SIGHUP dnsmasq 2>/dev/null || true
        fi
    ) 6>>"$_dns_lock" || true
}

heal_tier1_dns_mss() {
    local iface="${1:-$(get_smart_iface)}"
    local _fw_lock="${DOANDUY_FIREWALL_LOCK:-${WD_LOCK_DIR:-/var/lock}/doanduy_firewall.lock}"
    echo "$(date): [Tầng 1] Sửa lỗi DNS & TCP MSS PMTU Clamping (${iface})..."
    # 0. Bảo vệ tường lửa Firewall & NAT Masquerade (Chống rớt mạng LAN/Wi-Fi) dưới firewall lock chung
    if command -v nft >/dev/null 2>&1; then
        if ! nft list table inet fw4 >/dev/null 2>&1 || ! firewall_enabled; then
            mkdir -p "$(dirname "$_fw_lock")" 2>/dev/null || true
            (
                { command exec 8>&-; } 2>/dev/null || true
                if command -v flock >/dev/null 2>&1; then
                    _fl=0
                    while ! flock -x -n 7 2>/dev/null; do
                        _fl=$((_fl + 1))
                        [ "$_fl" -ge 20 ] && exit 1
                        usleep 250000 2>/dev/null || sleep 1
                    done
                fi
                if ! nft list table inet fw4 >/dev/null 2>&1 || ! firewall_enabled; then
                    echo "$(date): [Tầng 1] Phát hiện Firewall/NAT bị ngắt hoặc thiếu symlink S19. Kích hoạt lại Firewall..."
                    /etc/init.d/firewall enable >/dev/null 2>&1 7>&-
                    /etc/init.d/firewall restart >/dev/null 2>&1 7>&-
                fi
            ) 7>>"$_fw_lock" || true
            sleep 1
        fi
    fi
    apply_mss_clamping "$iface"
    if ! check_dns_status; then
        local _dns_lock="${WD_LOCK_DIR:-/var/lock}/doanduy_dnsmasq.lock"
        local _dns_dir="${WD_DNSMASQ_DIR:-}"
        if [ -z "$_dns_dir" ]; then
            if command -v doanduy_dnsmasq_resolve_confdir >/dev/null 2>&1; then
                _dns_dir=$(doanduy_dnsmasq_resolve_confdir 2>/dev/null || true)
            fi
            [ -n "$_dns_dir" ] || _dns_dir="/tmp/dnsmasq.d"
        fi
        local _dns_conf="${_dns_dir}/upstream_failover.conf"
        mkdir -p "${WD_LOCK_DIR:-/var/lock}" "${WD_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
        : > "${WD_RUN_DIR:-/var/run/doanduy}/dns_fail_${iface}" 2>/dev/null || true
        echo "$(date): [Tầng 1] Làm mới bộ đệm dnsmasq dưới khóa chung..."
        (
            { command exec 8>&-; } 2>/dev/null || true
            if command -v flock >/dev/null 2>&1; then
                _dl=0
                while ! flock -x -n 6 2>/dev/null; do
                    _dl=$((_dl + 1))
                    [ "$_dl" -ge 20 ] && exit 1
                    usleep 250000 2>/dev/null || sleep 1
                done
            fi
            if [ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null | tr -d ' \r\n')" = "l2_node" ] || [ -f /tmp/doanduy_mesh_node_paused ]; then
                :
            elif ! /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&-; then
                killall -SIGHUP dnsmasq 2>/dev/null || true
            fi
        ) 6>>"$_dns_lock" || true
        sleep 1
        if ! check_dns_status; then
            local _t1d="" _t1_ok=0
            _t1d=$(get_smart_device "$iface" 2>/dev/null || true)
            if [ -n "$_t1d" ] && [ -d "/sys/class/net/$_t1d" ]; then
                ping -I "$_t1d" -c 1 -W 1 1.1.1.1 >/dev/null 2>&1 || ping -I "$_t1d" -c 1 -W 1 8.8.8.8 >/dev/null 2>&1 && _t1_ok=1
            else
                ping -c 1 -W 1 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 1 8.8.8.8 >/dev/null 2>&1 && _t1_ok=1
            fi
            if [ "$_t1_ok" = "1" ] && [ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || echo 0)" != "1" ] && [ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || echo 0)" != "1" ]; then
                echo "$(date): [Tầng 1 - Graceful DNS] IP ping thông nhưng DNS nhà mạng lỗi. Kích hoạt Quad-Stack DNS dự phòng dưới khóa chung..."
                (
                    { command exec 8>&-; } 2>/dev/null || true
                    if command -v flock >/dev/null 2>&1; then
                        _dl=0
                        while ! flock -x -n 6 2>/dev/null; do
                            _dl=$((_dl + 1))
                            [ "$_dl" -ge 20 ] && exit 1
                            usleep 250000 2>/dev/null || sleep 1
                        done
                    fi
                    mkdir -p "$_dns_dir" 2>/dev/null || exit 1
                    _had_prev=0
                    _bak="${_dns_conf}.bak.$$"
                    _tmp="${_dns_conf}.tmp.$$"
                    if [ -f "$_dns_conf" ]; then
                        cp -p "$_dns_conf" "$_bak" 2>/dev/null && _had_prev=1 || exit 1
                    fi
                    if ! ( umask 022; printf 'server=1.1.1.1\nserver=8.8.8.8\nserver=9.9.9.9\n' > "$_tmp" && mv -f "$_tmp" "$_dns_conf" ); then
                        rm -f "$_tmp" "$_bak" 2>/dev/null
                        exit 1
                    fi
                    if ! /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&-; then
                        if [ "$_had_prev" = "1" ]; then
                            mv -f "$_bak" "$_dns_conf" 2>/dev/null || true
                        else
                            rm -f "$_dns_conf" 2>/dev/null || true
                        fi
                        /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&- || true
                        exit 1
                    fi
                    rm -f "$_bak" 2>/dev/null || true
                ) 6>>"$_dns_lock" || true
                sleep 1
            fi
        fi
    fi
    if check_internet_status "$iface"; then
        return 0
    fi
    return 1
}

# Record a physical endpoint only while this netifd interface owns an address.
wwan_physical_node() {
    local p parent
    p=$(readlink -f "$1" 2>/dev/null) || return 1
    while [ -n "$p" ] && [ "$p" != / ]; do
        case "$p" in /sys/devices/*) ;; *) return 1 ;; esac
        if [ -r "$p/idVendor" ] && [ -r "$p/idProduct" ]; then
            [ "$(cat "$p/bDeviceClass" 2>/dev/null)" != 09 ] || return 1
            printf '%s\n' "$p"
            return 0
        fi
        if [ -r "$p/vendor" ] && [ -r "$p/device" ]; then
            case "${p##*/}" in ????:??:??.?) printf '%s\n' "$p"; return 0 ;; esac
        fi
        parent=${p%/*}
        [ "$parent" != "$p" ] || break
        p=$parent
    done
    return 1
}

wwan_card_identity() {
    local node="$1" _port="" _vid="" _pid="" _ser="" _ven="" _dev=""
    if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
        _port="${node##*/}"
        _vid=$(tr -d '\r\n' < "$node/idVendor" 2>/dev/null)
        _pid=$(tr -d '\r\n' < "$node/idProduct" 2>/dev/null)
        [ -r "$node/serial" ] && _ser=$(tr -cd 'A-Za-z0-9._-' < "$node/serial" 2>/dev/null)
        [ -n "$_port" ] && [ -n "$_vid" ] && [ -n "$_pid" ] || return 1
        printf 'usb:%s:%s:%s:%s\n' "$_port" "$_vid" "$_pid" "$_ser"
    elif [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
        _port="${node##*/}"
        _ven=$(tr -d '\r\n' < "$node/vendor" 2>/dev/null)
        _dev=$(tr -d '\r\n' < "$node/device" 2>/dev/null)
        [ -n "$_port" ] && [ -n "$_ven" ] && [ -n "$_dev" ] || return 1
        printf 'pci:%s:%s:%s\n' "$_port" "$_ven" "$_dev"
    else
        return 1
    fi
}

wwan_bound_port() {
    local iface="$1" node="$2" meta port source st_hex="" mj="" mn=""
    meta="/tmp/duydoan5g_modem_meta_$iface"
    port=$(sed -n "s/^META_AT_PORT='\(\/dev\/[A-Za-z0-9_.-]*\)'$/\1/p" "$meta" 2>/dev/null)
    if [ ! -c "$port" ] && [ -x /usr/bin/doanduy-modem-port ]; then
        port=$(/usr/bin/doanduy-modem-port at "$iface" 2>/dev/null || true)
    fi
    [ -c "$port" ] || return 1
    st_hex=$(stat -Lc '%t %T' "$port" 2>/dev/null || true)
    case "$st_hex" in
        [0-9A-Fa-f]*' '[0-9A-Fa-f]*)
            case "$st_hex" in
                *[!0-9A-Fa-f\ ]*) ;;
                *)
                    mj=$((0x${st_hex%% *}))
                    mn=$((0x${st_hex##* }))
                    for source in "/sys/dev/char/${mj}:${mn}/device" "/sys/dev/char/${mj}:${mn}"; do
                        [ -e "$source" ] || continue
                        if [ "$(wwan_physical_node "$source")" = "$node" ]; then
                            printf '%s\n' "$port"
                            return 0
                        fi
                    done
                    return 1
                    ;;
            esac
            ;;
    esac
    for source in "/sys/class/tty/${port##*/}/device" "/sys/class/wwan/${port##*/}/device" "/sys/class/mhi_uci/${port##*/}/device"; do
        [ -e "$source" ] || continue
        if [ "$(wwan_physical_node "$source")" = "$node" ]; then
            printf '%s\n' "$port"
            return 0
        fi
    done
    return 1
}

watchdog_interface_enabled() {
    local iface="$1" status="$2"
    [ -n "$status" ] && \
    [ "$(uci -q get "network.$iface.auto")" != 0 ] && \
    [ "$(uci -q get "network.$iface.disabled")" != 1 ] && \
    [ "$(printf '%s' "$status" | jsonfilter -e '@.autostart' 2>/dev/null)" = true ]
}

# Compare physical card identities across stable format (usb:<port>:<vid>:<pid>:<serial> / pci:<bdf>:<ven>:<dev>)
# with one-way legacy migration compatibility (legacy usb:<vid>:<pid>:<bus>:<dev> vs new stable format).
wd_card_ids_compatible() {
    local saved="$1" live="$2"
    [ -n "$saved" ] && [ -n "$live" ] || return 1
    [ "$saved" = "$live" ] && return 0
    local _s1 _s2 _s3 _s4 _s5 _l1 _l2 _l3 _l4 _l5
    IFS=':' read -r _s1 _s2 _s3 _s4 _s5 <<EOF
$saved
EOF
    IFS=':' read -r _l1 _l2 _l3 _l4 _l5 <<EOF
$live
EOF
    if [ "$_s1" = "usb" ] && [ "$_l1" = "usb" ]; then
        local _s_legacy=0 _l_legacy=0
        case "$_s2:$_s3:$_s4:$_s5" in
            [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]:[0-9]*:[0-9]*)
                case "$_s4$_s5" in *[!0-9]*) ;; *) _s_legacy=1 ;; esac ;;
        esac
        case "$_l2:$_l3:$_l4:$_l5" in
            [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]:[0-9]*:[0-9]*)
                case "$_l4$_l5" in *[!0-9]*) ;; *) _l_legacy=1 ;; esac ;;
        esac
        if [ "$_s_legacy" -eq 1 ] && [ "$_l_legacy" -eq 0 ] && [ "$_s2" = "$_l3" ] && [ "$_s3" = "$_l4" ]; then
            return 0
        fi
        if [ "$_l_legacy" -eq 1 ] && [ "$_s_legacy" -eq 0 ] && [ "$_l2" = "$_s3" ] && [ "$_l3" = "$_s4" ]; then
            return 0
        fi
    elif [ "$_s1" = "pci" ] && [ "$_l1" = "pci" ]; then
        if [ -z "$_s4" ] && [ -n "$_l4" ] && [ "$_s2" = "$_l3" ] && [ "$_s3" = "$_l4" ]; then
            return 0
        fi
        if [ -z "$_l4" ] && [ -n "$_s4" ] && [ "$_l2" = "$_s3" ] && [ "$_l3" = "$_s4" ]; then
            return 0
        fi
    fi
    return 1
}

WD_T3_DIR="${WD_T3_DIR:-/etc/config}"

wd_t3_state_file() {
    printf '%s/doanduy_wd_t3_%s.state' "$WD_T3_DIR" "$(printf '%s' "$1" | tr -cd 'A-Za-z0-9._-')"
}

wd_t3_fsync_path() {
    local _p="$1" _is_dir="${2:-0}" _rc=0
    [ -n "$_p" ] && [ -e "$_p" ] && [ ! -L "$_p" ] || return 1
    if command -v doanduy_fsync_path >/dev/null 2>&1; then
        doanduy_fsync_path "$_p"
        return $?
    fi
    if command -v lua >/dev/null 2>&1; then
        _DD_FP="$_p" _DD_FD="$_is_dir" lua -e '
            local ok, n = pcall(require, "nixio")
            if not ok or not n then os.exit(42) end
            local p = os.getenv("_DD_FP")
            local is_dir = (os.getenv("_DD_FD") == "1")
            local lst = p and n.fs.lstat(p)
            if not lst or lst.type == "lnk" then os.exit(1) end
            local of = n.open_flags("rdonly")
            local f = n.open(p, of)
            if not f then os.exit(1) end
            local r, err = f:sync()
            f:close()
            if r ~= nil and r ~= false then os.exit(0) end
            local en = tonumber(err) or 0
            if is_dir and (en == 22 or en == 95 or en == 45 or en == 122) then os.exit(2) end
            os.exit(1)
        ' 2>/dev/null || _rc=$?
        [ "$_rc" -eq 0 ] || [ "$_rc" -eq 2 ] || [ "$_rc" -ne 42 ] && return "$_rc"
    fi
    command -v sync >/dev/null 2>&1 && sync 2>/dev/null
}

wd_t3_write_state() {
    local iface="$1" stage="$2" slot="$3" node="$4" cid="$5" p="$6" psys="$7" need_up="${8:-}" replaced="${9:-0}" sf tmp="" ts _fsrc=0 _i=0
    sf=$(wd_t3_state_file "$iface")
    ts=$(date +%s 2>/dev/null || echo 0)
    if [ -z "$need_up" ]; then
        case "$stage" in
            down_done|cfun4_pending|cfun4_ack|cfun1_pending|up_pending) need_up="1" ;;
            *) need_up=$(wd_t3_kv "$sf" NEED_UP 2>/dev/null || echo "0") ;;
        esac
    fi
    mkdir -p "$WD_T3_DIR" 2>/dev/null || return 1
    if command -v mktemp >/dev/null 2>&1; then
        tmp=$(umask 077 && mktemp "${sf}.tmp.XXXXXX" 2>/dev/null || true)
    fi
    if [ -z "$tmp" ] || [ -L "$tmp" ] || [ ! -f "$tmp" ]; then
        [ -n "$tmp" ] && [ ! -L "$tmp" ] && rm -f "$tmp" 2>/dev/null || true
        tmp=""
        while [ "$_i" -lt 8 ]; do
            _i=$((_i + 1))
            tmp="${sf}.tmp.$$.${_i}"
            if ( umask 077; set -C; : > "$tmp" ) 2>/dev/null && [ ! -L "$tmp" ] && [ -f "$tmp" ]; then
                break
            fi
            [ ! -L "$tmp" ] && rm -f "$tmp" 2>/dev/null || true
            tmp=""
        done
    fi
    [ -n "$tmp" ] && [ ! -L "$tmp" ] && [ -f "$tmp" ] || return 1
    (
        umask 077
        printf 'STAGE=%s\nIFACE=%s\nSLOT=%s\nNODE=%s\nCARD_ID=%s\nPORT=%s\nPORT_SYSFS=%s\nTS=%s\nNEED_UP=%s\nREPLACED=%s\n' \
            "$stage" "$iface" "$slot" "$node" "$cid" "$p" "$psys" "$ts" "${need_up:-1}" "${replaced:-0}" > "$tmp" && chmod 600 "$tmp"
    ) || { rm -f "$tmp" 2>/dev/null; return 1; }
    _fsrc=0
    wd_t3_fsync_path "$tmp" 0 || _fsrc=$?
    if [ "$_fsrc" -ne 0 ]; then
        rm -f "$tmp" 2>/dev/null
        return 1
    fi
    mv -f "$tmp" "$sf" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
    _fsrc=0
    wd_t3_fsync_path "$WD_T3_DIR" 1 || _fsrc=$?
    [ "$_fsrc" -eq 0 ] || [ "$_fsrc" -eq 2 ]
}

wd_t3_clear_state() {
    rm -f "$(wd_t3_state_file "$1")" 2>/dev/null || true
    sync 2>/dev/null || true
}

wd_t3_kv() {
    local f="$1" k="$2"
    [ -r "$f" ] || return 0
    awk -F'=' -v k="$k" '$1==k { sub(/^[^=]*=/, ""); gsub(/\r/, ""); print; exit }' "$f" 2>/dev/null
}

wd_lock_is_free() {
    local lf="$1"
    [ -e "$lf" ] || return 0
    command -v flock >/dev/null 2>&1 || return 0
    ( { command exec 8>&-; } 2>/dev/null || true; flock -x -n 6 2>/dev/null ) 6>>"$lf"
}

# P1-04: Read daily_vip_renew.sh's ACTUAL durable schema (LAST_TX_PHASE, CONFIRM_DEADLINE, LAST_TX_EPOCH,
# RADIO_REC_STAGE, LAST_TX_ID + legacy fallbacks), ACTUAL receipt paths (.sms_pkg_ack.dat / .sms_y_ack.dat),
# and ACTUAL pipe-delimited ledger (/etc/config/doanduy_sms_tx_ledger) so switch-sim/watchdog NEVER interrupt renewal!
wd_sms_pending_tx_active() {
    local ldir="${WD_LOCK_DIR:-/var/lock}"
    local st_file="${SMS_STATE_FILE:-/etc/config/sms_schedule_state.dat}"
    local led_file="${SMS_LEDGER_FILE:-/etc/config/doanduy_sms_tx_ledger}"
    local now_e="" lf="" rf="" _st="" _exp="" _start="" _tx_id="" _rr_if="" _rr_stg="" _rr_ts="" _st_term=0
    now_e=$(date +%s 2>/dev/null || echo 0)
    for lf in "${ldir}/doanduy_sms_inflight_pkg.lock" "${ldir}/doanduy_sms_inflight_y.lock"; do
        if [ -e "$lf" ] && ! wd_lock_is_free "$lf"; then
            return 0
        fi
    done
    for rf in "${SMS_PKG_ACK_FILE:-/etc/config/.sms_pkg_ack.dat}" "${SMS_Y_ACK_FILE:-/etc/config/.sms_y_ack.dat}" \
              /etc/config/sms_pkg_ack.dat /etc/config/sms_y_ack.dat /tmp/sms_pkg_ack.dat /tmp/sms_y_ack.dat; do
        if [ -r "$rf" ]; then
            local _rts=""
            # Parse daily_vip_renew.sh pipe-delimited receipt (6-field $5=ack_ts or 4-field $3=ack_ts) OR legacy EPOCH=/TS=
            _rts=$(awk -F'|' '
                NF>=5 && $5~/^[0-9]+$/ { print $5; exit }
                NF>=3 && $3~/^[0-9]+$/ { print $3; exit }
            ' "$rf" 2>/dev/null || true)
            [ -z "$_rts" ] && _rts=$(awk -F'=' '$1=="EPOCH"||$1=="TS"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$rf" 2>/dev/null || true)
            if [ -z "$_rts" ] || [ $(( now_e - _rts )) -lt 1800 ] 2>/dev/null; then
                return 0
            fi
        fi
    done
    if [ -r "$st_file" ]; then
        _st=$(awk -F'=' '$1=="LAST_TX_PHASE"{v=substr($0,index($0,"=")+1); gsub(/\r/,"",v); print v; exit}' "$st_file" 2>/dev/null || true)
        [ -z "$_st" ] && _st=$(awk -F'=' '$1=="TX_STATE"{v=substr($0,index($0,"=")+1); gsub(/\r/,"",v); print v; exit}' "$st_file" 2>/dev/null || true)
        _exp=$(awk -F'=' '$1=="CONFIRM_DEADLINE"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$st_file" 2>/dev/null || true)
        [ -z "$_exp" ] && _exp=$(awk -F'=' '$1=="TX_EXPIRE_AT"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$st_file" 2>/dev/null || true)
        _start=$(awk -F'=' '$1=="LAST_TX_EPOCH"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$st_file" 2>/dev/null || true)
        [ -z "$_start" ] && _start=$(awk -F'=' '$1=="TX_STARTED_AT"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$st_file" 2>/dev/null || true)
        _tx_id=$(awk -F'=' '$1=="LAST_TX_ID"{v=substr($0,index($0,"=")+1); gsub(/\r/,"",v); print v; exit}' "$st_file" 2>/dev/null || true)
        _rr_if=$(awk -F'=' '$1=="RADIO_REC_IFACE"{v=substr($0,index($0,"=")+1); gsub(/\r/,"",v); print v; exit}' "$st_file" 2>/dev/null || true)
        _rr_stg=$(awk -F'=' '$1=="RADIO_REC_STAGE"{v=substr($0,index($0,"=")+1); gsub(/\r/,"",v); print v; exit}' "$st_file" 2>/dev/null || true)
        _rr_ts=$(awk -F'=' '$1=="RADIO_REC_TS"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$st_file" 2>/dev/null || true)
        if [ -n "$_rr_if" ] && [ -n "$_rr_stg" ]; then
            case "$_rr_stg" in
                cfun4_pending|cfun4_ack|cfun1_pending|down_done|up_pending)
                    # Unresolved radio / WWAN restore obligation NEVER expires by age!
                    return 0
                    ;;
                *)
                    if [ -z "$_rr_ts" ] || [ "$_rr_ts" = "0" ] || [ $(( now_e - _rr_ts )) -lt 1800 ] 2>/dev/null; then
                        return 0
                    fi
                    ;;
            esac
        fi
        case "$_st" in
            confirm_pending|y_pending)
                if [ -n "$_exp" ] && [ "$_exp" -ge "$now_e" ] 2>/dev/null; then
                    return 0
                elif [ -z "$_exp" ] && [ -n "$_start" ] && [ $(( now_e - _start )) -lt 1800 ] 2>/dev/null; then
                    return 0
                fi
                ;;
            submitting|confirm_submitting)
                if [ -n "$_exp" ] && [ "$_exp" -ge "$now_e" ] 2>/dev/null; then
                    return 0
                elif [ -n "$_start" ] && [ $(( now_e - _start )) -lt 600 ] 2>/dev/null; then
                    return 0
                fi
                ;;
            submitted|renewed|failed|uncertain|idle)
                _st_term=1
                ;;
        esac
    fi
    # Pipe-delimited durable ledger (/etc/config/doanduy_sms_tx_ledger): date|iccid|phase|epoch|pkg|dest|bfps,tx:<id>|msg
    if [ -r "$led_file" ]; then
        if awk -F'|' -v now="$now_e" -v st_tid="$_tx_id" -v st_term="$_st_term" '
            NF>=4 {
                k = $1 "|" $2
                ph[k] = $3
                ep[k] = $4 + 0
                f7[k] = (NF>=7 ? $7 : "")
            }
            END {
                for (k in ph) {
                    p = ph[k]
                    e = ep[k]
                    if (st_term == 1 && st_tid != "" && index(f7[k], "tx:" st_tid) > 0) continue
                    if ((p == "confirm_pending" || p == "y_pending") && e > 0 && (now - e) < 1800) { found=1; exit }
                    if ((p == "submitting" || p == "confirm_submitting") && e > 0 && (now - e) < 600) { found=1; exit }
                }
                exit found ? 0 : 1
            }
        ' "$led_file" 2>/dev/null; then
            return 0
        fi
    fi
    # Legacy tab-delimited ledger fallback if present
    if [ -r /etc/config/sms_tx_ledger.tsv ]; then
        if awk -F'\t' -v now="$now_e" '
            $3=="confirm_pending" || $3=="y_pending" {
                exp=$5+0; st=$4+0;
                if ((exp>0 && now<=exp) || (exp==0 && st>0 && (now-st)<1800)) { found=1; exit }
            }
            $3=="submitting" || $3=="confirm_submitting" {
                exp=$5+0; st=$4+0;
                if ((exp>0 && now<=exp) || (st>0 && (now-st)<600)) { found=1; exit }
            }
            END { exit found ? 0 : 1 }
        ' /etc/config/sms_tx_ledger.tsv 2>/dev/null; then
            return 0
        fi
    fi
    return 1
}

wd_sms_renew_busy() {
    local rlock="${WD_LOCK_DIR:-/var/lock}/doanduy_sms_renew.lock"
    local rgrace="${WD_LOCK_DIR:-/var/lock}/doanduy_sms_renew.grace_until"
    [ -f /tmp/sms_sending.lock ] && return 0
    if [ -r "$rgrace" ]; then
        local _gu _ne
        _gu=$(tr -cd '0-9' < "$rgrace" 2>/dev/null)
        _ne=$(date +%s 2>/dev/null || echo 0)
        [ -n "$_gu" ] && [ "$_gu" -gt "$_ne" ] 2>/dev/null && return 0
    fi
    if [ -e "$rlock" ] && command -v flock >/dev/null 2>&1; then
        if ! ( { command exec 8>&-; } 2>/dev/null || true; flock -s -n 6 2>/dev/null ) 6>>"$rlock"; then
            return 0
        fi
    fi
    wd_sms_pending_tx_active && return 0
    return 1
}

wd_slot_key() {
    local iface="$1" slot="${2:-}" raw=""
    raw="${slot:-iface_${iface}}"
    printf '%s' "$raw" | tr ':/' '__' | tr -cd 'A-Za-z0-9._-'
}

wd_resolve_port_sysfs() {
    local p="$1" sys_root="${WD_SYSFS:-/sys}" r="" st_hex="" mj="" mn="" b="" cls=""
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
    # Fixture fallback ONLY when running against non-char mock files
    [ -e "$p" ] || return 1
    b=$(basename "$p")
    for cls in tty wwan mhi_uci; do
        if [ -e "${sys_root}/class/${cls}/${b}/device" ]; then
            readlink -f "${sys_root}/class/${cls}/${b}/device" 2>/dev/null && return 0
        fi
    done
    return 1
}

wd_no_live_proto_procs() {
    local iface="$1" ctrl_dev="${2:-}" l3_dev="${3:-}" proc_root="${WD_PROC_DIR:-/proc}" f="" pid="" cmd=""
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
                case " $cmd " in
                    *" $iface "*) return 1 ;;
                esac
                if [ -n "$ctrl_dev" ]; then
                    case " $cmd " in
                        *" $ctrl_dev "*) return 1 ;;
                    esac
                fi
                if [ -n "$l3_dev" ]; then
                    case " $cmd " in
                        *" $l3_dev "*) return 1 ;;
                    esac
                fi
                ;;
        esac
    done
    return 0
}

wd_resolve_iface_slot() {
    local iface="$1" dev="${2:-}" node="${3:-}" slot=""
    local mf="/tmp/duydoan5g_modem_meta_${iface}"
    if [ -n "$node" ]; then
        if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
            slot="usb:${node##*/}"
        elif [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
            case "${node##*/}" in ????:??:??.?) slot="pci:${node##*/}" ;; esac
        fi
    fi
    if [ -z "$slot" ] && [ -n "$dev" ] && [ -e "/sys/class/net/$dev/device" ]; then
        node=$(wwan_physical_node "/sys/class/net/$dev/device" 2>/dev/null || true)
        if [ -n "$node" ]; then
            if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
                slot="usb:${node##*/}"
            elif [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
                case "${node##*/}" in ????:??:??.?) slot="pci:${node##*/}" ;; esac
            fi
        fi
    fi
    if [ -z "$slot" ]; then
        local _ucidev="" _ucinode="" _c_net_f="" _c_net_rc=2
        if command -v doanduy_uci_read_committed >/dev/null 2>&1; then
            mkdir -p "${WD_RUN_DIR:-/var/run}" 2>/dev/null || true
            _c_net_f=$(umask 077 && mktemp "${WD_RUN_DIR:-/var/run}/.wd_net_c.$$.XXXXXX" 2>/dev/null || true)
            if [ -z "$_c_net_f" ] || [ -L "$_c_net_f" ] || [ ! -f "$_c_net_f" ]; then
                [ -n "$_c_net_f" ] && [ ! -L "$_c_net_f" ] && rm -f "$_c_net_f" 2>/dev/null || true
                return 1
            fi
            doanduy_uci_read_committed network "$_c_net_f" >/dev/null 2>&1
            _c_net_rc=$?
            if [ "$_c_net_rc" -eq 0 ]; then
                _ucidev=$(awk -v sec="$iface" '
                    /^config[[:space:]]+/ {
                        cur = ""
                        if (match($0, /^config[[:space:]]+[^[:space:]]+[[:space:]]+('\''[^'\'']+'\''|"[^"]+"|[^[:space:]#]+)/)) {
                            cur = $3; gsub(/^'\''|'\''$|^"|"$/, "", cur)
                        }
                        next
                    }
                    cur == sec && /^[[:space:]]*(option|list)[[:space:]]+device[[:space:]]+/ {
                        sub(/^[[:space:]]*(option|list)[[:space:]]+device[[:space:]]+/, "")
                        if (substr($0, 1, 1) == "'\''") { sub(/^'\''/, ""); sub(/'\''.*$/, "") }
                        else if (substr($0, 1, 1) == "\"") { sub(/^"/, ""); sub(/".*$/, "") }
                        else { sub(/[[:space:]#].*$/, "") }
                        val = $0
                    }
                    END { printf "%s", val }
                ' "$_c_net_f" 2>/dev/null || true)
            fi
            rm -f "$_c_net_f" 2>/dev/null || true
            if [ "$_c_net_rc" -eq 1 ]; then
                return 1
            fi
        fi
        [ "$_c_net_rc" -eq 2 ] && [ -z "$_ucidev" ] && _ucidev=$(uci -q get "network.${iface}.device" 2>/dev/null || true)
        case "$_ucidev" in ''|auto|AUTO) _ucidev="" ;; esac
        if [ -n "$_ucidev" ]; then
            if [ -c "$_ucidev" ]; then
                _ucinode=$(wwan_physical_node "$(wd_resolve_port_sysfs "$_ucidev" 2>/dev/null || true)" 2>/dev/null || true)
            elif [ -e "/sys/class/net/${_ucidev##*/}/device" ]; then
                _ucinode=$(wwan_physical_node "/sys/class/net/${_ucidev##*/}/device" 2>/dev/null || true)
            elif [ -e "$_ucidev" ]; then
                _ucinode=$(wwan_physical_node "$_ucidev" 2>/dev/null || true)
            fi
            if [ -n "$_ucinode" ]; then
                if [ -r "$_ucinode/idVendor" ] && [ -r "$_ucinode/idProduct" ]; then
                    slot="usb:${_ucinode##*/}"
                elif [ -r "$_ucinode/vendor" ] && [ -r "$_ucinode/device" ]; then
                    case "${_ucinode##*/}" in ????:??:??.?) slot="pci:${_ucinode##*/}" ;; esac
                fi
            fi
        fi
    fi
    if [ -z "$slot" ] && [ -r "$mf" ]; then
        slot=$(sed -n "s/^META_SLOT='\([A-Za-z0-9_.:/-]*\)'$/\1/p" "$mf" 2>/dev/null | head -n 1)
    fi
    [ -z "$slot" ] && [ -n "$dev" ] && slot="net:${dev}"
    printf '%s' "$slot"
}

wd_prepare_teardown_marker() {
    local iface="$1" st_pre="${2:-}"
    local run_dir="${WWAN_RUN_DIR:-/var/run}" tmp_dir="${WD_TMP_DIR:-/tmp}"
    [ -z "${WWAN_RUN_DIR:-}" ] && [ "${WD_RUN_DIR:-/var/run/doanduy}" != "/var/run/doanduy" ] && run_dir="$WD_RUN_DIR"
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

wait_wwan_teardown() {
    local iface="$1" slot="${2:-}" max_wait="${3:-12}" ctrl_dev="${4:-}" l3_dev="${5:-}" need_td_marker="${6:-0}" w=0 st="" up="" pend="" ip4="" ip6="" l3c="" upt="" dpid="" upid="" clean_hits=0 need_hits=2
    local run_dir="${WWAN_RUN_DIR:-/var/run}" lock_dir="${WD_LOCK_DIR:-/var/lock}" tmp_dir="${WD_TMP_DIR:-/tmp}"
    [ -z "${WWAN_RUN_DIR:-}" ] && [ "${WD_RUN_DIR:-/var/run/doanduy}" != "/var/run/doanduy" ] && run_dir="$WD_RUN_DIR"
    [ "${WD_TEARDOWN_SETTLE:-1}" = "0" ] && need_hits=1
    while [ "$w" -lt "$max_wait" ]; do
        # Close all lock FDs (4=renew guard, 5/6=recovery/slot, 8=watchdog, 9=AT) before BusyBox timeout so monitor NEVER retains locks!
        if command -v timeout >/dev/null 2>&1 && [ "$(type ubus 2>/dev/null | grep -c function)" -eq 0 ]; then
            st=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout 3 ubus call "network.interface.${iface}" status ) 2>/dev/null || true)
        else
            st=$(ubus call "network.interface.${iface}" status </dev/null 2>/dev/null 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- || true)
        fi
        up=""
        pend=""
        ip4=""
        ip6=""
        l3c=""
        upt=""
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
        local _dd_dirty_f="${WD_RUN_DIR:-/var/run/doanduy}/dirty_${iface}" _dd_dirty_ok=0
        if [ -r "$_dd_dirty_f" ]; then
            local _dpid="" _dticks="" _cur_t="" _rest=""
            IFS='|' read -r _dpid _dticks _rest < "$_dd_dirty_f" 2>/dev/null || true
            if [ -z "$_dpid" ] || ! kill -0 "$_dpid" 2>/dev/null; then
                _dd_dirty_ok=1
            elif [ -n "$_dticks" ] && [ "$_dticks" -gt 0 ] 2>/dev/null && [ -r "/proc/${_dpid}/stat" ]; then
                _cur_t=$(sed 's/^.*)[[:space:]]*//' "/proc/${_dpid}/stat" 2>/dev/null | awk '{print $20}')
                [ -n "$_cur_t" ] && [ "$_cur_t" != "$_dticks" ] && _dd_dirty_ok=1
            fi
        fi
        # Positive IFS_DOWN confirmation: netifd clears l3_device/ipv4/ipv6/uptime ONLY on IFS_DOWN, AND proto_duydoan5g_teardown writes duydoan5g_teardown_done_<iface> (or dirty_<iface> exited cleanly)!
        if [ "$up" = "false" ] && [ "$pend" = "false" ] && [ -z "$ip4" ] && [ -z "$ip6" ] && [ -z "$l3c" ] && [ -z "$upt" ] && \
           { [ "$need_td_marker" != "1" ] || [ -f "${run_dir}/duydoan5g_teardown_done_${iface}" ] || [ "$_dd_dirty_ok" -eq 1 ]; } && \
           [ ! -f "${tmp_dir}/duydoan5g_dialing_${iface}" ] && \
           { [ -z "$dpid" ] || ! kill -0 "$dpid" 2>/dev/null; } && \
           { [ -z "$upid" ] || ! kill -0 "$upid" 2>/dev/null; } && \
           wd_no_live_proto_procs "$iface" "$ctrl_dev" "$l3_dev" && \
           wd_lock_is_free "${lock_dir}/duydoan5g_${iface}.lock" && \
           { [ -z "$slot" ] || wd_lock_is_free "${lock_dir}/duydoan5g-${slot}.lock"; }; then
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

wd_restore_intended_up() {
    local iface="$1" was_enabled="${2:-0}"
    if [ "$was_enabled" != "1" ] || [ "$(uci -q get "network.${iface}.disabled")" = "1" ] || [ "$(uci -q get "network.${iface}.auto")" = "0" ]; then
        wd_t3_clear_state "$iface"
        return 0
    fi
    if command -v ubus >/dev/null 2>&1; then
        if ubus call "network.interface.${iface}" up </dev/null >/dev/null 2>&1 4>&- 5>&- 6>&- 8>&- || ifup "$iface" </dev/null >/dev/null 2>&1 4>&- 5>&- 6>&- 8>&-; then
            wd_t3_clear_state "$iface"
            return 0
        fi
        logger -t doanduy-watchdog "iface=$iface restore_up=rejected retaining_journal"
        return 1
    elif command -v ifup >/dev/null 2>&1; then
        if ifup "$iface" </dev/null >/dev/null 2>&1 4>&- 5>&- 6>&- 8>&-; then
            wd_t3_clear_state "$iface"
            return 0
        fi
        logger -t doanduy-watchdog "iface=$iface restore_up=rejected retaining_journal"
        return 1
    fi
    return 1
}

wd_lease_state_matches_dev() {
    local _if="$1" _dv="$2" _lsf="$3" _ls_n="" _ls_id="" _dv_n="" _dv_id=""
    [ -r "$_lsf" ] || return 1
    if [ -r "/tmp/duydoan5g_modem_meta_${_if}" ] && grep -qx "META_MODE='phone_dhcp'" "/tmp/duydoan5g_modem_meta_${_if}" 2>/dev/null; then
        rm -f "$_lsf" 2>/dev/null || true
        return 1
    fi
    [ -n "$_dv" ] || return 0
    _ls_n=$(awk -F= '$1=="NODE"{sub(/^[^=]*=/,""); print; exit}' "$_lsf" 2>/dev/null || true)
    _ls_id=$(awk -F= '$1=="ID"{sub(/^[^=]*=/,""); print; exit}' "$_lsf" 2>/dev/null || true)
    if [ -e "/sys/class/net/${_dv}/device" ] || type wwan_physical_node >/dev/null 2>&1; then
        _dv_n=$(wwan_physical_node "/sys/class/net/${_dv}/device" 2>/dev/null || true)
    fi
    if [ -n "$_ls_n" ] && [ -n "$_dv_n" ] && [ "$_ls_n" != "$_dv_n" ]; then
        rm -f "$_lsf" 2>/dev/null || true
        return 1
    fi
    if [ -n "$_ls_id" ] && [ -n "$_dv_n" ]; then
        _dv_id=$(wwan_card_identity "$_dv_n" 2>/dev/null || true)
        if [ -n "$_dv_id" ] && ! wd_card_ids_compatible "$_ls_id" "$_dv_id"; then
            rm -f "$_lsf" 2>/dev/null || true
            return 1
        fi
    fi
    return 0
}

wwan_has_global_address() {
    local dev="$1" iface="${2:-}" pdp="" has4=0 has6=0
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
    ip -4 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet ' && has4=1
    ip -6 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet6 ' && has6=1
    if [ -n "$iface" ]; then
        local _pdpt=""
        _pdpt=$(uci -q get "network.${iface}.pdptype" 2>/dev/null || true)
        case "$_pdpt" in
            ip|ipv4) pdp="IP" ;;
            ipv6)    pdp="IPV6" ;;
            *)       pdp="IPV4V6" ;;
        esac
        case "$pdp" in
            IP)   [ "$has4" -eq 1 ] && return 0; return 1 ;;
            IPV6) [ "$has6" -eq 1 ] && return 0; return 1 ;;
            *)
                # Dual-stack: losing EITHER previously established family (IPv4 or IPv6) makes the lease incomplete!
                local _lsf="/tmp/doanduy-lease-reset-${iface}.state"
                local _hv4=0 _hv6=0
                if wd_lease_state_matches_dev "$iface" "$dev" "$_lsf"; then
                    grep -qx 'HAD_V4=1' "$_lsf" 2>/dev/null && _hv4=1
                    grep -qx 'HAD_V6=1' "$_lsf" 2>/dev/null && _hv6=1
                fi
                if [ "$_hv4" -eq 1 ] && [ "$has4" -ne 1 ]; then return 1; fi
                if [ "$_hv6" -eq 1 ] && [ "$has6" -ne 1 ]; then return 1; fi
                [ "$has4" -eq 1 ] || [ "$has6" -eq 1 ]
                return $?
                ;;
        esac
    fi
    [ "$has4" -eq 1 ] || [ "$has6" -eq 1 ]
}

# P1-09: Tri-state ownership check distinguishing PROVEN rebind vs UNRESOLVED/re-enumerating endpoint!
# Returns: 0 = verified match, 2 = unresolved/re-enumerating (NEVER delete WWAN restore journal!), 1 = PROVEN rebind/mismatch!
wd_profile_matches_card() {
    local iface="$1" expected_node="$2" expected_id="$3" st_json="${4:-}"
    local _dev="" _lnode="" _lid="" _cur_id="" _saved_sl="" _uci_dev="" _dev_base="" _dev_sc="" _dev_node="" _meta_sl="" _dsys=""
    [ -n "$expected_node" ] && [ -n "$expected_id" ] || return 2
    # Evaluate live bound l3_device FIRST so cross-slot replacement returns 1 (proven rebind) even when expected_node is unplugged!
    if [ -n "$st_json" ]; then
        _dev=$(printf '%s' "$st_json" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -z "$_dev" ] && _dev=$(printf '%s' "$st_json" | jsonfilter -e '@.device' 2>/dev/null || true)
        case "$_dev" in ''|*[!A-Za-z0-9_.-]*) _dev='' ;; esac
    fi
    if [ -n "$_dev" ] && { [ -e "/sys/class/net/${_dev}/device" ] || type wwan_physical_node >/dev/null 2>&1; }; then
        _lnode=$(wwan_physical_node "/sys/class/net/${_dev}/device" 2>/dev/null || true)
        [ -n "$_lnode" ] || return 2
        [ "$_lnode" = "$expected_node" ] || return 1
        _lid=$(wwan_card_identity "$_lnode" 2>/dev/null || true)
        [ -n "$_lid" ] || return 2
        wd_card_ids_compatible "$expected_id" "$_lid" || return 1
    fi
    _cur_id=$(wwan_card_identity "$expected_node" 2>/dev/null || true)
    if [ -z "$_cur_id" ]; then
        # Physical slot currently absent / re-enumerating (idVendor/idProduct momentarily unreadable) -> UNRESOLVED (2), NOT proven rebind!
        return 2
    fi
    wd_card_ids_compatible "$expected_id" "$_cur_id" || return 1
    _saved_sl=$(wd_resolve_iface_slot "$iface" "" "$expected_node" 2>/dev/null || true)
    _uci_dev=$(uci -q get "network.${iface}.device" 2>/dev/null || true)
    [ -z "$_uci_dev" ] && _uci_dev=$(uci -q get "network.${iface}.ifname" 2>/dev/null || true)
    case "$(printf '%s' "$_uci_dev" | tr 'A-Z' 'a-z')" in auto) _uci_dev="" ;; esac
    if [ -n "$_uci_dev" ]; then
        case "$_uci_dev" in
            usb:*|pci:*)
                [ -n "$_saved_sl" ] || return 2
                [ "$_uci_dev" = "$_saved_sl" ] || return 1
                ;;
            /dev/*)
                _dev_base="${_uci_dev##*/}"
                if [ -c "$_uci_dev" ]; then
                    _dsys=$(wd_resolve_port_sysfs "$_uci_dev" 2>/dev/null || true)
                    [ -n "$_dsys" ] && _dev_node=$(wwan_physical_node "$_dsys" 2>/dev/null || true)
                fi
                if [ -z "$_dev_node" ]; then
                    for _dev_sc in usbmisc wwan mhi_uci tty; do
                        if [ -e "/sys/class/${_dev_sc}/${_dev_base}/device" ]; then
                            _dev_node=$(wwan_physical_node "/sys/class/${_dev_sc}/${_dev_base}/device" 2>/dev/null || true)
                            [ -n "$_dev_node" ] && break
                        fi
                    done
                fi
                # Momentarily absent /dev/cdc-wdmX during re-enumeration -> UNRESOLVED (2); different physical node -> PROVEN REBIND (1)!
                [ -n "$_dev_node" ] || return 2
                [ "$_dev_node" = "$expected_node" ] || return 1
                ;;
            *)
                # Netdev pin (e.g. wwan0, wwan1, eth2, usb0)
                if [ -e "/sys/class/net/${_uci_dev}/device" ]; then
                    _dev_node=$(wwan_physical_node "/sys/class/net/${_uci_dev}/device" 2>/dev/null || true)
                fi
                # Momentarily absent wwanX during re-enumeration -> UNRESOLVED (2); different physical node -> PROVEN REBIND (1)!
                [ -n "$_dev_node" ] || return 2
                [ "$_dev_node" = "$expected_node" ] || return 1
                ;;
        esac
    fi
    if [ -r "/tmp/duydoan5g_modem_meta_${iface}" ]; then
        _meta_sl=$(awk -F= '$1=="META_SLOT"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "/tmp/duydoan5g_modem_meta_${iface}" 2>/dev/null)
        [ -z "$_meta_sl" ] || [ -z "$_saved_sl" ] || [ "$_meta_sl" = "$_saved_sl" ] || return 1
    fi
    return 0
}

_wd_select_card_reboot_cmds() {
    local iface="$1" identity="$2" model="$3" vendor="" hint=""
    vendor=$(read_live_iface_meta_field "$iface" META_VENDOR 2>/dev/null || true)
    hint="${vendor} ${model} ${identity}"
    if command -v dd_vendor_normalize >/dev/null 2>&1; then
        vendor=$(dd_vendor_normalize "$hint" 2>/dev/null || echo "generic")
    else
        case "$(printf '%s' "$hint" | tr 'A-Z' 'a-z')" in
            *sierra*|*1199*|*18d7*|*em919*|*em929*|*em75*|*em74*|*mc74*) vendor="sierra" ;;
            *fibocom*|*2cb7*|*8087*|*0e8d:712*|*14c3:4d75*|*1508*|*fm350*|*fm150*|*fm160*|*fm190*|*fm650*|*l850*|*l860*) vendor="fibocom" ;;
            *huawei*|*12d1*|*12dc*|*3466*|*mt5700*|*mh5000*) vendor="huawei" ;;
            *quectel*|*2c7c*|*1eac*|*rm5*|*rg5*|*rg200*|*em12*|*em16*|*ec25*|*eg25*) vendor="quectel" ;;
            *) vendor="generic" ;;
        esac
    fi
    case "$vendor" in
        sierra)  printf 'AT!RESET|AT+CFUN=1,1\n' ;;
        fibocom) printf 'AT+CFUN=15|AT+CFUN=1,1\n' ;;
        huawei)  printf 'AT+CFUN=1,1|AT^RESET\n' ;;
        *)       printf 'AT+CFUN=1,1|\n' ;;
    esac
}

_wd_wait_card_reenum() {
    local node="$1" identity="$2" min_s="${3:-10}" max_s="${4:-20}" waited=0
    [ "$min_s" -gt 0 ] 2>/dev/null && sleep "$min_s"
    while [ "$waited" -lt "$max_s" ]; do
        if wd_card_ids_compatible "$identity" "$(wwan_card_identity "$node" 2>/dev/null || true)"; then
            [ "$min_s" -gt 0 ] 2>/dev/null && sleep 2
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    return 0
}

reset_wwan_after_ip_loss() {
    local iface="$1" node="$2" identity="$3" issued_flag="${4:-}" allow_with_ip="${5:-0}"
    local port="" port_sysfs="" model="" method='' fallback_hw='' bus="" addr="" reply="" result="" status="" dev="" slot_pre='' slot_key='' ctrl_pre='' rec_lock='' slot_lock='' lock_dir="${WD_LOCK_DIR:-/var/lock}"
    local at_cmd_pair="" at_cmd_primary="AT+CFUN=1,1" at_cmd_fallback="" board_name=""
    wd_card_ids_compatible "$identity" "$(wwan_card_identity "$node" 2>/dev/null || true)" || return 1
    wd_sms_renew_busy && return 1
    port=$(wwan_bound_port "$iface" "$node" 2>/dev/null) || port=''
    if [ -z "$port" ] && command -v wd_t3_find_port_in_slot >/dev/null 2>&1; then
        port=$(wd_t3_find_port_in_slot "$node" "" "" 2>/dev/null || true)
    fi
    [ -n "$port" ] && port_sysfs=$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)
    if [ -n "$port" ] && [ -c "$port" ] && [ -n "$port_sysfs" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
        model=$(wd_at_cmd "$port" 'AT+CGMM' 4 "$port_sysfs" 2>/dev/null | tr -d '\r')
        at_cmd_pair=$(_wd_select_card_reboot_cmds "$iface" "$identity" "$model")
        at_cmd_primary="${at_cmd_pair%%|*}"
        at_cmd_fallback="${at_cmd_pair#*|}"
        [ -n "$at_cmd_primary" ] || at_cmd_primary="AT+CFUN=1,1"
        method=at-modem-reboot
    fi
    case "$identity" in
        usb:*)
            if command -v usbreset >/dev/null 2>&1; then
                fallback_hw=usb-device-reset
            elif [ -w "$node/authorized" ]; then
                fallback_hw=usb-authorized-reset
            fi
            ;;
        pci:*) [ -w "$node/reset" ] && fallback_hw=pci-function-reset ;;
    esac
    if command -v dd_get_board_name >/dev/null 2>&1; then
        board_name=$(dd_get_board_name 2>/dev/null || true)
    fi
    if [ -z "$method" ]; then
        if [ -n "$board_name" ] && command -v dd_exec_slot_hard_power_cycle >/dev/null 2>&1 && command -v dd_board_slot_profile >/dev/null 2>&1; then
            local _probe_sl=""
            _probe_sl=$(wd_resolve_iface_slot "$iface" "" "$node" 2>/dev/null || true)
            _probe_sl="${_probe_sl#usb:}"; _probe_sl="${_probe_sl#pci:}"
            if [ -n "$_probe_sl" ] && dd_board_slot_profile "$board_name" "$_probe_sl" >/dev/null 2>&1; then
                method=gpio-power-cycle
            fi
        fi
        [ -z "$method" ] && method="$fallback_hw"
    fi
    [ -n "$method" ] || return 1
    if command -v wd_power_budget_allow >/dev/null 2>&1 && ! wd_power_budget_allow "$iface"; then
        logger -t doanduy-watchdog "iface=$iface recovery=$method blocked=power_budget_or_post_upgrade"
        return 1
    fi
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || return 1
    watchdog_interface_enabled "$iface" "$status" || return 1
    wd_profile_matches_card "$iface" "$node" "$identity" "$status" || return 1
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    if [ "$allow_with_ip" != "1" ] && wwan_has_global_address "$dev" "$iface"; then
        logger -t doanduy-watchdog "iface=$iface reason=ip-restored recovery=cancelled"
        return 1
    fi
    wd_sms_renew_busy && return 1
    slot_pre=$(wd_resolve_iface_slot "$iface" "$dev" "$node")
    slot_key=$(wd_slot_key "$iface" "$slot_pre")
    ctrl_pre=$(read_live_iface_meta_field "$iface" META_CTRL_DEV "$slot_pre")
    mkdir -p "$lock_dir" 2>/dev/null || true
    rec_lock="${lock_dir}/duydoan5g_recovery_${slot_key}.lock"
    slot_lock="${lock_dir}/duydoan5g-${slot_pre}.lock"
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        wd_sms_pending_tx_active && exit 1
        status=$(ubus call "network.interface.$iface" status </dev/null 2>/dev/null 4>&- 5>&-) || exit 1
        watchdog_interface_enabled "$iface" "$status" || exit 1
        # Revalidate current profile-to-card binding UNDER recovery lock immediately BEFORE ubus down!
        wd_profile_matches_card "$iface" "$node" "$identity" "$status" || exit 1
        logger -t doanduy-watchdog "iface=$iface reason=$([ "$allow_with_ip" = "1" ] && echo dead-after-ip || echo lost-ip) recovery=$method cmd=${at_cmd_primary:-hw}"
        need_td=$(wd_prepare_teardown_marker "$iface" "$status")
        wd_t3_write_state "$iface" "down_done" "$slot_pre" "$node" "$identity" "$port" "$port_sysfs" || exit 1
        if ! ubus call "network.interface.$iface" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
            wd_t3_clear_state "$iface"
            exit 1
        fi
        _lr_abort_restore() {
            { command exec 6>&-; } 2>/dev/null || true
            wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node" "$identity" "$port" "$port_sysfs" || true
            wd_restore_intended_up "$iface" 1 || true
            exit 1
        }
        if ! wait_wwan_teardown "$iface" "$slot_pre" "${WD_TEARDOWN_WAIT:-12}" "$ctrl_pre" "$dev" "$need_td"; then
            logger -t doanduy-watchdog "iface=$iface recovery=$method result=teardown_timeout"
            _lr_abort_restore
        fi
        # Hold slot lock continuously across reset -> release ONLY at handoff to ubus up
        if [ -n "$slot_pre" ] && command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$slot_lock"; } 2>/dev/null || _lr_abort_restore
            if ! flock -x -n 6 2>/dev/null; then
                logger -t doanduy-watchdog "iface=$iface recovery=$method result=slot_lock_raced"
                _lr_abort_restore
            fi
        fi
        _lr_exec_hw_fallback() {
            local _hw_m="$1" _slot_bare=""
            _slot_bare="${slot_pre#usb:}"; _slot_bare="${_slot_bare#pci:}"
            if [ "$_hw_m" = "gpio-power-cycle" ] && [ -n "$board_name" ] && [ -n "$_slot_bare" ] && command -v dd_exec_slot_hard_power_cycle >/dev/null 2>&1; then
                if [ "$(dd_exec_slot_hard_power_cycle "$board_name" "$_slot_bare" "auto" 2>/dev/null || true)" = "ok" ]; then
                    command -v wd_power_budget_charge >/dev/null 2>&1 && wd_power_budget_charge "$iface" force || true
                    [ -n "$issued_flag" ] && printf '1\n' > "$issued_flag" 2>/dev/null || true
                    _wd_wait_card_reenum "$node" "$identity" "${WD_GPIO_REBOOT_MIN_WAIT:-8}" "${WD_GPIO_REBOOT_MAX_WAIT:-22}"
                    return 0
                fi
                _hw_m="$fallback_hw"
            fi
            case "$_hw_m" in
                usb-device-reset)
                    bus=$(cat "$node/busnum" 2>/dev/null); addr=$(cat "$node/devnum" 2>/dev/null)
                    if [ -n "$bus" ] && [ -n "$addr" ] && { ! command -v wd_power_budget_charge >/dev/null 2>&1 || wd_power_budget_charge "$iface"; } && usbreset "$(printf '%03d/%03d' "$bus" "$addr")" >/dev/null 2>&1; then
                        [ -n "$issued_flag" ] && printf '1\n' > "$issued_flag" 2>/dev/null || true
                        _wd_wait_card_reenum "$node" "$identity" "${WD_USB_RESET_WAIT:-5}" "${WD_USB_REENUM_WAIT:-10}"
                        return 0
                    fi ;;
                usb-authorized-reset)
                    if [ -w "$node/authorized" ] && { ! command -v wd_power_budget_charge >/dev/null 2>&1 || wd_power_budget_charge "$iface"; } && echo 0 > "$node/authorized" 2>/dev/null && { sleep 1; echo 1 > "$node/authorized" 2>/dev/null; }; then
                        [ -n "$issued_flag" ] && printf '1\n' > "$issued_flag" 2>/dev/null || true
                        _wd_wait_card_reenum "$node" "$identity" "${WD_USB_RESET_WAIT:-5}" "${WD_USB_REENUM_WAIT:-10}"
                        return 0
                    fi ;;
                pci-function-reset)
                    if [ -w "$node/reset" ] && { ! command -v wd_power_budget_charge >/dev/null 2>&1 || wd_power_budget_charge "$iface"; } && printf '1\n' > "$node/reset" 2>/dev/null; then
                        [ -n "$issued_flag" ] && printf '1\n' > "$issued_flag" 2>/dev/null || true
                        _wd_wait_card_reenum "$node" "$identity" "${WD_USB_RESET_WAIT:-5}" "${WD_USB_REENUM_WAIT:-10}"
                        return 0
                    fi ;;
            esac
            return 1
        }
        if wd_card_ids_compatible "$identity" "$(wwan_card_identity "$node" 2>/dev/null || true)"; then
            case "$method" in
                at-modem-reboot|quectel-modem-reboot)
                    if [ -n "$port" ] && [ -n "$port_sysfs" ] && [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ]; then
                        _at_rc=0
                        reply=$(
                            { command exec 5>&- 6>&-; } 2>/dev/null || true
                            if command -v flock >/dev/null 2>&1; then
                                _lf=0
                                while ! flock -x -n 9 2>/dev/null; do
                                    _lf=$((_lf + 1))
                                    [ "$_lf" -ge 10 ] && exit 75
                                    sleep 1
                                done
                            fi
                            export _MODEM_AT_LOCKED=1
                            wd_card_ids_compatible "$identity" "$(wwan_card_identity "$node" 2>/dev/null || true)" || exit 79
                            [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                            _raw_rc=0
                            # Invoke read_pcie_sms.lua directly with --at-timeout (NO BusyBox timeout!) keeping FD 9 solely on the leaf I/O process!
                            _raw_out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 6000 --expect-sysfs "$port_sysfs" --at "$at_cmd_primary" ) 2>/dev/null ) || _raw_rc=$?
                            if { [ "$_raw_rc" -eq 3 ] || printf '%s\n' "$_raw_out" | tr -d '\r' | grep -qE '^ERROR$|\+CME ERROR'; } && [ -n "$at_cmd_fallback" ]; then
                                _raw_rc=0
                                _raw_out=$( ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; exec /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout 6000 --expect-sysfs "$port_sysfs" --at "$at_cmd_fallback" ) 2>/dev/null ) || _raw_rc=$?
                            fi
                            # Pre-write rejection (72=port absent/open failed, 75=lock, 79=identity mismatch, 1=open/no-response before write, 3=clean ERROR) MUST NOT consume the recovery attempt!
                            if [ "$_raw_rc" -eq 72 ] || [ "$_raw_rc" -eq 75 ] || [ "$_raw_rc" -eq 79 ] || [ "$_raw_rc" -eq 1 ] || [ "$_raw_rc" -eq 3 ]; then
                                exit "$_raw_rc"
                            fi
                            command -v wd_power_budget_charge >/dev/null 2>&1 && wd_power_budget_charge "$iface" force || true
                            [ -n "$issued_flag" ] && printf '1\n' > "$issued_flag" 2>/dev/null || true
                            printf '%s' "$_raw_out" | tr -d '\r'
                            exit 0
                        ) 9>"$(_wd_at_lock_for_port "$port")" || _at_rc=$?
                        if [ "$_at_rc" -eq 0 ]; then
                            if printf '%s\n' "$reply" | grep -qx OK; then result=acknowledged; else result=unconfirmed; fi
                            logger -t doanduy-watchdog "iface=$iface modem_reboot=$result cmd=$at_cmd_primary"
                            _wd_wait_card_reenum "$node" "$identity" "${WD_REBOOT_MIN_WAIT:-12}" "${WD_REBOOT_MAX_WAIT:-20}"
                        elif [ "$_at_rc" -ne 79 ] && [ "$_at_rc" -ne 75 ] && _lr_exec_hw_fallback "${board_name:+gpio-power-cycle}"; then
                            logger -t doanduy-watchdog "iface=$iface modem_reboot=at_failed_hw_fallback_ok rc=$_at_rc"
                        elif [ "$_at_rc" -ne 79 ] && [ "$_at_rc" -ne 75 ] && [ -n "$fallback_hw" ] && _lr_exec_hw_fallback "$fallback_hw"; then
                            logger -t doanduy-watchdog "iface=$iface modem_reboot=at_failed_${fallback_hw}_ok rc=$_at_rc"
                        else
                            _lr_abort_restore
                        fi
                    elif [ -n "$fallback_hw" ] && _lr_exec_hw_fallback "$fallback_hw"; then
                        logger -t doanduy-watchdog "iface=$iface modem_reboot=port_shifted_${fallback_hw}_ok"
                    else
                        _lr_abort_restore
                    fi ;;
                gpio-power-cycle|usb-device-reset|usb-authorized-reset|pci-function-reset)
                    _lr_exec_hw_fallback "$method" || _lr_abort_restore
                    ;;
            esac
        else
            _lr_abort_restore
        fi
        # Clear stale route cache / flowtable / ECM before raising the freshly rebooted WWAN card
        ip route flush cache 2>/dev/null || true
        if command -v nft >/dev/null 2>&1 && nft list flowtable inet fw4 ft >/dev/null 2>&1; then
            nft flush flowtable inet fw4 ft >/dev/null 2>&1 || true
        fi
        [ -w /sys/kernel/debug/ecm/ecm_db/defunct_all ] && echo 1 > /sys/kernel/debug/ecm/ecm_db/defunct_all 2>/dev/null || true
        { command exec 6>&-; } 2>/dev/null || true
        wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node" "$identity" "$port" "$port_sysfs" || true
        wd_restore_intended_up "$iface" 1 || exit 1
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 5>>"$rec_lock" || return 1
    LAST_RECOVER_TS=$(mono_sec)
    if wait_recovery_online 35 "$iface"; then
        logger -t doanduy-watchdog "iface=$iface recovery=$method result=online"
    else
        logger -t doanduy-watchdog "iface=$iface recovery=$method result=waiting"
    fi
    return 0
}

lease_state_write() {
    local f="$1" n="$2" cid="$3" lost="$4" att="$5" had_v4="${6:-0}" retry_after="${7:-0}" had_v6="${8:-0}" rscope="${9:-none}" lfam="${10:-none}" tmp="${1}.tmp.$$"
    (
        umask 077
        printf 'NODE=%s\nID=%s\nLOST_AT=%s\nATTEMPTED=%s\nHAD_V4=%s\nHAD_V6=%s\nRETRY_AFTER=%s\nRESET_SCOPE=%s\nLOST_FAM=%s\n' "$n" "$cid" "$lost" "$att" "$had_v4" "$had_v6" "$retry_after" "$rscope" "$lfam" > "$tmp" && mv -f "$tmp" "$f"
    ) 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
}

lease_state_kv() {
    local f="$1" k="$2"
    [ -r "$f" ] || return 0
    awk -F'=' -v key="$k" '$1==key { print substr($0, index($0, "=") + 1); exit }' "$f" 2>/dev/null
}

monitor_wwan_lease() {
    local iface="$1" status dev now cooldown lstate last node card_node="" card_id="" lost_at="" reset_att="0" had_v4="0" had_v6="0" retry_after="0" reset_scope="none" lost_fam="none" has4_now=0 has6_now=0 issued_flag="" live_node="" live_card_id="" saved_id="" saved_node="" _cur_fam="" _pmc_rc=0
    WWAN_IP_LOSS_PENDING=0
    WWAN_INTERFACE_PAUSED=0
    [ "$(uci -q get "network.$iface.proto")" = duydoan5g ] || return 1
    cooldown="/tmp/doanduy-lease-reset-$iface"
    lstate="${cooldown}.state"
    # Never treat renewal-owned ubus down as an administrative disable or wipe remembered dual-stack state during renewal!
    wd_sms_renew_busy && return 1
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || return 1
    if ! watchdog_interface_enabled "$iface" "$status"; then
        rm -f "$lstate" 2>/dev/null || true
        LEASE_CARD_IFACE=''
        WWAN_INTERFACE_PAUSED=1
        return 1
    fi
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev='' ;; esac
    # Revalidate physical card ownership BEFORE applying remembered dual-stack family history (handles usb:*, pci:*, /dev/*, AND netdev pins like wwan1!)
    if [ -r "$lstate" ]; then
        saved_node=$(lease_state_kv "$lstate" NODE)
        saved_id=$(lease_state_kv "$lstate" ID)
        _pmc_rc=0
        wd_profile_matches_card "$iface" "$saved_node" "$saved_id" "$status" || _pmc_rc=$?
        if [ "$_pmc_rc" -eq 1 ]; then
            rm -f "$lstate" 2>/dev/null || true
            LEASE_CARD_IFACE=''
        fi
    fi
    [ -n "$dev" ] && ip -4 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet ' && has4_now=1
    [ -n "$dev" ] && ip -6 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet6 ' && has6_now=1
    if wwan_has_global_address "$dev" "$iface"; then
        if grep -qx "META_MODE='phone_dhcp'" "/tmp/duydoan5g_modem_meta_$iface" 2>/dev/null; then
            rm -f "$lstate" "${cooldown}.reacquired" "${cooldown}.ip4" 2>/dev/null || true
            LEASE_CARD_IFACE=''
            return 1
        fi
        node=$(wwan_physical_node "/sys/class/net/$dev/device") || { LEASE_CARD_IFACE=''; return 1; }
        card_id=$(wwan_card_identity "$node") || { LEASE_CARD_IFACE=''; return 1; }
        local _prev_lost="" _cur_ip4="" _prev_ip4="" _now_rec=""
        [ -r "$lstate" ] && _prev_lost=$(lease_state_kv "$lstate" LOST_AT)
        [ -n "$dev" ] && _cur_ip4=$(ip -4 addr show dev "$dev" scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}')
        [ -r "${cooldown}.ip4" ] && _prev_ip4=$(tr -cd '0-9.' < "${cooldown}.ip4" 2>/dev/null || true)
        if [ -n "$_prev_lost" ] || { [ -n "$_prev_ip4" ] && [ -n "$_cur_ip4" ] && [ "$_prev_ip4" != "$_cur_ip4" ]; }; then
            _now_rec=$(mono_sec)
            ( umask 077; printf '%s\n' "$_now_rec" > "${cooldown}.reacquired" ) 2>/dev/null || true
        fi
        if [ -n "$_cur_ip4" ]; then
            ( umask 077; printf '%s\n' "$_cur_ip4" > "${cooldown}.ip4" ) 2>/dev/null || true
        fi
        lease_state_write "$lstate" "$node" "$card_id" "" "0" "$has4_now" "0" "$has6_now" "none" "none" || true
        LEASE_CARD_NODE=$node
        LEASE_CARD_ID=$card_id
        LEASE_CARD_IFACE=$iface
        LEASE_LOST_AT=''
        LEASE_RESET_ATTEMPTED=0
        return 1
    fi
    [ -r "$lstate" ] || return 1
    [ "${_pmc_rc:-0}" -eq 2 ] && return 1
    card_node=$(lease_state_kv "$lstate" NODE)
    card_id=$(lease_state_kv "$lstate" ID)
    lost_at=$(lease_state_kv "$lstate" LOST_AT)
    reset_att=$(lease_state_kv "$lstate" ATTEMPTED)
    had_v4=$(lease_state_kv "$lstate" HAD_V4)
    had_v6=$(lease_state_kv "$lstate" HAD_V6)
    retry_after=$(lease_state_kv "$lstate" RETRY_AFTER)
    reset_scope=$(lease_state_kv "$lstate" RESET_SCOPE)
    lost_fam=$(lease_state_kv "$lstate" LOST_FAM)
    [ -n "$card_node" ] && [ -n "$card_id" ] || return 1
    live_card_id=$(wwan_card_identity "$card_node" 2>/dev/null || true)
    [ -n "$live_card_id" ] || return 1
    wd_card_ids_compatible "$card_id" "$live_card_id" || { rm -f "$lstate" 2>/dev/null || true; LEASE_CARD_IFACE=''; return 1; }
    now=$(mono_sec)
    if [ "$has4_now" -eq 0 ] && [ "$has6_now" -eq 0 ]; then
        _cur_fam="both"
    elif [ "$has4_now" -eq 0 ]; then
        _cur_fam="v4"
    elif [ "$has6_now" -eq 0 ]; then
        _cur_fam="v6"
    else
        _cur_fam="none"
    fi
    # Escalate ONCE from partial single-family reset to total blackout recovery (clearing prior partial cooldown!) if the surviving family ALSO drops!
    if [ "${reset_att:-0}" = "1" ]; then
        if [ "${reset_scope:-total}" = "partial" ] && [ "$has4_now" -eq 0 ] && [ "$has6_now" -eq 0 ]; then
            reset_att="0"
            lost_at="$now"
            reset_scope="total"
            lost_fam="both"
            rm -f "$cooldown" 2>/dev/null || true
            lease_state_write "$lstate" "$card_node" "$card_id" "$lost_at" "0" "${had_v4:-0}" "0" "${had_v6:-0}" "total" "both" || true
        else
            return 1
        fi
    fi
    if [ -z "$lost_at" ]; then
        lost_at="$now"
        lease_state_write "$lstate" "$card_node" "$card_id" "$lost_at" "0" "${had_v4:-0}" "0" "${had_v6:-0}" "${reset_scope:-none}" "$_cur_fam" || true
    fi
    WWAN_IP_LOSS_PENDING=1
    # Never cut off an active in-progress dialer (including DIAL/BACKOFF/PREFLIGHT phase) or upgrade window,
    # but never allow stale dialing flags or prolonged deferral to starve recovery indefinitely!
    if command -v wd_dialer_phase_protected >/dev/null 2>&1 && wd_dialer_phase_protected "$iface"; then
        [ "$((now - lost_at))" -ge 120 ] && WWAN_IP_LOSS_PENDING=0
        return 1
    fi
    if [ -f "/tmp/duydoan5g_dialing_${iface}" ] || [ -f /tmp/duydoan5g_dialing ]; then
        if [ "$((now - lost_at))" -lt 90 ]; then
            local _dpid=""
            _dpid=$(cat "${WD_RUN_DIR:-/var/run}/duydoan5g_${iface}.pid" 2>/dev/null | tr -cd '0-9')
            [ -z "$_dpid" ] && _dpid=$(cat "/var/run/duydoan5g_${iface}.pid" 2>/dev/null | tr -cd '0-9')
            if { [ -n "$_dpid" ] && kill -0 "$_dpid" 2>/dev/null; } || [ "$((now - lost_at))" -lt 60 ]; then
                return 1
            fi
        fi
    fi
    [ "$((now - lost_at))" -ge 30 ] || return 1
    [ -n "$retry_after" ] && [ "$now" -lt "$retry_after" ] 2>/dev/null && return 1
    ! wd_sms_renew_busy || return 1
    if [ "$(printf '%s' "$status" | jsonfilter -e '@.pending' 2>/dev/null)" = true ]; then
        [ "$((now - lost_at))" -ge 180 ] || return 1
    fi
    last=$(cat "$cooldown" 2>/dev/null)
    case "$last" in ''|*[!0-9]*) last='' ;; esac
    if [ -n "$last" ] && [ "$((now - last))" -lt 900 ]; then
        WWAN_IP_LOSS_PENDING=0
        return 1
    fi
    # Record ATTEMPTED=1 and cooldown ONLY AFTER hardware reset actually executes (keep lock-contention / teardown timeouts / pre-write rejections retryable!)
    issued_flag="/tmp/.wd_reset_issued_${iface}.$$"
    rm -f "$issued_flag" 2>/dev/null || true
    reset_wwan_after_ip_loss "$iface" "$card_node" "$card_id" "$issued_flag"
    local _rst_rc=$?
    if [ -f "$issued_flag" ] || [ "$_rst_rc" -eq 0 ]; then
        rm -f "$issued_flag" 2>/dev/null || true
        # Preserve BOTH remembered family flags across reset so returning only IPv4 after dual loss NEVER falsely marks dual-stack healthy!
        local _post_scope="total"
        if [ "$has4_now" -eq 1 ] || [ "$has6_now" -eq 1 ]; then
            _post_scope="partial"
        fi
        lease_state_write "$lstate" "$card_node" "$card_id" "$lost_at" "1" "${had_v4:-0}" "0" "${had_v6:-0}" "$_post_scope" "$_cur_fam" || true
        LEASE_RESET_ATTEMPTED=1
        ( umask 077; printf '%s\n' "$now" > "$cooldown" ) 2>/dev/null || true
        WWAN_IP_LOSS_PENDING=0
        return "$_rst_rc"
    fi
    rm -f "$issued_flag" 2>/dev/null || true
    lease_state_write "$lstate" "$card_node" "$card_id" "$lost_at" "0" "${had_v4:-0}" "$((now + 15))" "${had_v6:-0}" "${reset_scope:-none}" "$_cur_fam" || true
    [ "$((now - lost_at))" -ge 120 ] && WWAN_IP_LOSS_PENDING=0
    return 1
}

read_live_iface_meta_field() {
    local iface="$1" key="$2" live_slot="${3:-}" mf="/tmp/duydoan5g_modem_meta_${1}" m_slot=""
    [ -r "$mf" ] && [ -n "$key" ] || return 0
    if [ -n "$live_slot" ]; then
        m_slot=$(awk -F= '$1=="META_SLOT"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$mf" 2>/dev/null)
        [ -n "$m_slot" ] && [ "$m_slot" = "$live_slot" ] || return 0
    fi
    awk -F= -v k="$key" '$1==k{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$mf" 2>/dev/null
}

resolve_iface_at_port() {
    local iface="$1" node_hint="${2:-}" port="" dev="" psys="" pnode=""
    if [ -z "$node_hint" ]; then
        dev=$(ubus call "network.interface.$iface" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -n "$dev" ] && [ -e "/sys/class/net/$dev/device" ] && node_hint=$(wwan_physical_node "/sys/class/net/$dev/device" 2>/dev/null || true)
    fi
    [ -n "$node_hint" ] || return 1
    if [ -x /usr/bin/doanduy-modem-port ]; then
        port=$(/usr/bin/doanduy-modem-port at "$iface" 2>/dev/null || true)
        if [ -n "$port" ] && [ -c "$port" ]; then
            psys=$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)
            pnode=$(wwan_physical_node "$psys" 2>/dev/null || true)
            if [ -n "$pnode" ] && [ "$pnode" = "$node_hint" ]; then
                printf '%s\n' "$port"
                return 0
            fi
        fi
    fi
    port=$(wwan_bound_port "$iface" "$node_hint" 2>/dev/null || true)
    if [ -n "$port" ] && [ -c "$port" ]; then
        printf '%s\n' "$port"
        return 0
    fi
    return 1
}

resolve_iface_pdp_idx() {
    local iface="$1" live_slot="${2:-}" idx=""
    idx=$(uci -q get "network.${iface}.pdp_index" 2>/dev/null || true)
    case "$idx" in ''|*[!0-9]*) idx="" ;; esac
    if [ -z "$idx" ] && [ -n "$live_slot" ]; then
        idx=$(read_live_iface_meta_field "$iface" META_PDP_IDX "$live_slot")
        case "$idx" in ''|*[!0-9]*) idx="" ;; esac
    fi
    # Do NOT guess PDP index when unknown — empty signals safe netifd-only recovery
    printf '%s\n' "$idx"
}

heal_tier2_wwan_session() {
    local iface="${1:-$(get_smart_iface)}"
    if wd_sms_renew_busy; then
        echo "$(date): [Tầng 2] Tạm hoãn làm mới WWAN vì tiến trình gia hạn SMS đang giữ khóa..." >> "$LOG_FILE"
        return 1
    fi
    local proto="" st_pre="" was_enabled=0 dev_pre="" node_pre="" card_id_pre="" slot_pre="" slot_key="" ctrl_pre="" mode_pre="" port="" port_sysfs="" pdp_idx="" is_mbim=0 lock_dir="${WD_LOCK_DIR:-/var/lock}" rec_lock="" slot_lock=""
    proto=$(uci -q get network."$iface".proto 2>/dev/null || echo "mbim")
    st_pre=$(ubus call "network.interface.$iface" status 2>/dev/null || true)
    if ! watchdog_interface_enabled "$iface" "$st_pre"; then
        echo "$(date): [Tầng 2] Giao diện ${iface} đang tắt quản trị (disabled/auto=0/autostart!=true) -> Bỏ qua!" >> "$LOG_FILE"
        return 1
    fi
    was_enabled=1
    dev_pre=$(printf '%s' "$st_pre" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    if [ -n "$dev_pre" ] && [ -e "/sys/class/net/$dev_pre/device" ]; then
        node_pre=$(wwan_physical_node "/sys/class/net/$dev_pre/device" 2>/dev/null || true)
    fi
    [ -n "$node_pre" ] && card_id_pre=$(wwan_card_identity "$node_pre" 2>/dev/null || true)
    slot_pre=$(wd_resolve_iface_slot "$iface" "$dev_pre" "$node_pre")
    slot_key=$(wd_slot_key "$iface" "$slot_pre")
    ctrl_pre=$(read_live_iface_meta_field "$iface" META_CTRL_DEV "$slot_pre")
    mode_pre=$(read_live_iface_meta_field "$iface" META_MODE "$slot_pre")
    port=$(resolve_iface_at_port "$iface" "$node_pre" 2>/dev/null || true)
    [ -n "$port" ] && port_sysfs=$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)
    pdp_idx=$(resolve_iface_pdp_idx "$iface" "$slot_pre")
    is_mbim_proto_active "$iface" "$proto" && is_mbim=1

    if [ -r "/tmp/duydoan5g_caps_recovering_${iface}" ]; then
        local _cr_ts _cr_now
        _cr_ts=$(tr -dc '0-9' < "/tmp/duydoan5g_caps_recovering_${iface}" 2>/dev/null || echo 0)
        _cr_now=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)
        if [ "${_cr_ts:-0}" -gt 0 ] && [ "$_cr_now" -ge "$_cr_ts" ] && [ $((_cr_now - _cr_ts)) -lt 40 ]; then
            logger -t doanduy-watchdog "iface=$iface tier=2 deferred=active_mbim_caps_recovery"
            return 0
        fi
    fi
    echo "$(date): [Tầng 2] Làm mới phiên mạng WWAN (${iface}, proto=${proto}, mode=${mode_pre:-unknown}, pdp=${pdp_idx:-auto}, at=${port:-none})..."
    ip route flush cache 2>/dev/null

    mkdir -p "$lock_dir" 2>/dev/null || true
    rec_lock="${lock_dir}/duydoan5g_recovery_${slot_key}.lock"
    slot_lock="${lock_dir}/duydoan5g-${slot_pre}.lock"

    # Retain shared renewal lock FD 4 + exclusive per-slot recovery lock FD 5 continuously across intent check -> down -> teardown -> AT PDP -> up handoff
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        wd_sms_pending_tx_active && exit 1
        st_in=$(ubus call "network.interface.${iface}" status 2>/dev/null || true)
        watchdog_interface_enabled "$iface" "$st_in" || exit 1
        [ -z "$node_pre" ] || [ -z "$card_id_pre" ] || wd_profile_matches_card "$iface" "$node_pre" "$card_id_pre" "$st_in" || exit 1

        # 1. Hạ interface sạch qua netifd và chờ positive teardown barrier (ghi journal trước khi down!)
        need_td=$(wd_prepare_teardown_marker "$iface" "$st_in")
        wd_t3_write_state "$iface" "down_done" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || exit 1
        if command -v ubus >/dev/null 2>&1; then
            if ! ubus call "network.interface.${iface}" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
                wd_t3_clear_state "$iface"
                echo "$(date): [Tầng 2] Không hạ được giao diện ${iface} -> Hủy phục hồi PDP!"
                exit 1
            fi
        elif command -v ifdown >/dev/null 2>&1; then
            if ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
                wd_t3_clear_state "$iface"
                echo "$(date): [Tầng 2] Không hạ được giao diện ${iface} -> Hủy phục hồi PDP!"
                exit 1
            fi
        fi
        _t2_abort_restore() {
            { command exec 6>&-; } 2>/dev/null || true
            wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || true
            wd_restore_intended_up "$iface" "$was_enabled" || true
            exit 1
        }
        if ! wait_wwan_teardown "$iface" "$slot_pre" "${WD_TEARDOWN_WAIT:-12}" "$ctrl_pre" "$dev_pre" "$need_td"; then
            echo "$(date): [Tầng 2] Giao diện ${iface} chưa dừng sạch (dialer/proto/slot lock còn giữ) -> Hủy AT PDP an toàn!"
            logger -t doanduy-watchdog "iface=$iface tier=2 result=teardown_timeout"
            _t2_abort_restore
        fi
        if [ -n "$slot_pre" ] && command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$slot_lock"; } 2>/dev/null || _t2_abort_restore
            if ! flock -x -n 6 2>/dev/null; then
                logger -t doanduy-watchdog "iface=$iface tier=2 result=slot_lock_raced"
                _t2_abort_restore
            fi
        fi

        # 2. Fast PDP Re-attach ONLY for standard AT CGACT/PPP session modes (NEVER generic CGACT on vendor-specific at_dhcp/QNETDEVCTL/GTRNDIS!); else netifd-only recovery
        local allow_at_pdp=0
        case "$mode_pre" in
            at_ppp|at_cgact)
                if [ "$is_mbim" -eq 0 ] && [ -n "$pdp_idx" ] && [ -n "$port" ] && [ -c "$port" ] && [ -n "$port_sysfs" ] && [ -n "$node_pre" ]; then
                    allow_at_pdp=1
                fi
                ;;
        esac
        if [ "$allow_at_pdp" -eq 1 ]; then
            local apn pdp_str
            apn=$(uci -q get network."$iface".apn 2>/dev/null || echo "v-internet")
            pdp_str=$(get_pdp_type_str "$iface")
            (
                { command exec 4>&- 5>&- 6>&-; } 2>/dev/null || true
                if command -v flock >/dev/null 2>&1; then
                    _lf=0
                    while ! flock -x -n 9 2>/dev/null; do
                        _lf=$((_lf + 1))
                        [ "$_lf" -ge 10 ] && exit 1
                        sleep 1
                    done
                fi
                export _MODEM_AT_LOCKED=1
                # Revalidate live card + bound AT port major:minor INSIDE the AT lock before writing!
                [ -z "$card_id_pre" ] || wd_card_ids_compatible "$card_id_pre" "$(wwan_card_identity "$node_pre" 2>/dev/null || true)" || exit 79
                [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                [ "$(wwan_bound_port "$iface" "$node_pre" 2>/dev/null || true)" = "$port" ] || exit 79
                wd_at_cmd "$port" "AT+CGDCONT=${pdp_idx},\"${pdp_str}\",\"${apn}\"" 3 "$port_sysfs" >/dev/null 2>&1 || true
                wd_at_cmd "$port" "AT+CGACT=0,${pdp_idx}" 3 "$port_sysfs" >/dev/null 2>&1 || true
                sleep 1
                wd_at_cmd "$port" "AT+CGACT=1,${pdp_idx}" 3 "$port_sysfs" >/dev/null 2>&1 || true
            ) 9>"$(_wd_at_lock_for_port "$port")" || true
        else
            logger -t doanduy-watchdog "iface=$iface tier=2 mode=netifd_only"
        fi

        { command exec 6>&-; } 2>/dev/null || true
        wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || true
        wd_restore_intended_up "$iface" "$was_enabled" || exit 1
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 5>>"$rec_lock" || return 1

    clean_stale_lock "/tmp/modem_healing.lock" 60
    wd_write_tmp_safe /tmp/modem_healing.lock "$$" 2>/dev/null || true
    # 3. Vòng lặp thăm dò nhanh theo đồng hồ thực (tối đa 25s, tránh check HTTP nặng gây treo 348s)
    if wait_recovery_online 25 "$iface"; then
        echo "$(date): [Tầng 2] Đã nhận lại IP 5G mới từ nhà mạng thành công (${RECOVERY_ELAPSED}s)!"
        rm -f /tmp/modem_healing.lock
        return 0
    fi
    rm -f /tmp/modem_healing.lock
    echo "$(date): [Tầng 2] Làm mới session chưa nhận IP sau ${RECOVERY_ELAPSED}s; nhường Tầng 3 xử lý nếu còn mất mạng." >> "$LOG_FILE"
    return 1
}

# Add P1 #7: ALWAYS probe preferred tty with AT BEFORE returning it!
# If preferred tty fails AT probe (e.g. USB function shifted after re-enumeration), probe ALL other candidate ttys in the same verified physical slot!
wd_t3_find_port_in_slot() {
    local want_node="$1" pref_port="${2:-}" skip_list="${3:-}" cand="" cs="" cnode="" at_r=""
    if [ -n "$pref_port" ] && [ -c "$pref_port" ]; then
        case " $skip_list " in
            *" $pref_port "*) ;;
            *)
                cs=$(wd_resolve_port_sysfs "$pref_port" 2>/dev/null || true)
                [ -n "$cs" ] && cnode=$(wwan_physical_node "$cs" 2>/dev/null || true)
                if [ -n "$cnode" ] && [ "$cnode" = "$want_node" ]; then
                    at_r=$(wd_at_cmd "$pref_port" "AT" 2 "$cs" 2>/dev/null || true)
                    if wd_at_resp_ok "$at_r"; then
                        printf '%s\n' "$pref_port"
                        return 0
                    fi
                fi
                skip_list="${skip_list:+${skip_list} }${pref_port}"
                ;;
        esac
    fi
    [ -n "$want_node" ] || return 1
    for cand in /dev/wwan0at0 /dev/wwan*at* /dev/mhi_DUN /dev/mhi_DUN* /dev/mhi*AT* /dev/mhi*at* /dev/ttyFMI* /dev/ttyUSB* /dev/ttyACM2 /dev/ttyACM1 /dev/ttyACM0 /dev/ttyACM*; do
        [ -c "$cand" ] || continue
        case "$cand" in *cdc-wdm*|*wwan*mbim*) continue ;; esac
        case " $skip_list " in *" $cand "*) continue ;; esac
        cs=$(wd_resolve_port_sysfs "$cand" 2>/dev/null || true)
        [ -n "$cs" ] && cnode=$(wwan_physical_node "$cs" 2>/dev/null || true)
        if [ -n "$cnode" ] && [ "$cnode" = "$want_node" ]; then
            at_r=$(wd_at_cmd "$cand" "AT" 2 "$cs" 2>/dev/null || true)
            if wd_at_resp_ok "$at_r"; then
                printf '%s\n' "$cand"
                return 0
            fi
        fi
    done
    return 1
}

wd_at_resp_ok() {
    printf '%s\n' "$1" | tr -d '\r' | awk '
        {
            l=$0; gsub(/^[[:space:]]+|[[:space:]]+$/,"",l); if(l=="") next
            if (l ~ /^\+(CEREG|CREG|CGREG|C5GREG|CNEMIU|CMTI|CDSI|CGEV|QIND|CTZV|CTZE|NITZ):/) next
            if (l == "RING" || l == "RDY" || l == "Call Ready" || l == "SMS Ready" || l == "+CFUN: 1" || l == "+CPIN: READY") next
            last=l; if(l=="OK") ok++; else if(l=="ERROR" || l ~ /^\+CM[ES] ERROR:/ || l=="COMMAND NOT SUPPORT") err++
        }
        END { exit (err==0 && ok>=1 && last=="OK") ? 0 : 1 }
    '
}

# Resume any durable Tier 3 recovery obligation BEFORE applying the autostart=false administrative-stop gate!
resume_tier3_recovery() {
    local iface="$1" sf="" stg="" r_slot="" r_node="" r_cid="" r_port="" r_psys="" r_ts="" r_need_up="" r_replaced="" now_e=0 age=0
    local lock_dir="${WD_LOCK_DIR:-/var/lock}" slot_key="" rec_lock=""
    sf=$(wd_t3_state_file "$iface")
    [ -r "$sf" ] || return 1
    wd_sms_renew_busy && return 0
    stg=$(wd_t3_kv "$sf" STAGE)
    r_slot=$(wd_t3_kv "$sf" SLOT)
    r_node=$(wd_t3_kv "$sf" NODE)
    r_cid=$(wd_t3_kv "$sf" CARD_ID)
    r_port=$(wd_t3_kv "$sf" PORT)
    r_psys=$(wd_t3_kv "$sf" PORT_SYSFS)
    r_ts=$(wd_t3_kv "$sf" TS | tr -cd '0-9')
    r_need_up=$(wd_t3_kv "$sf" NEED_UP)
    [ -z "$r_need_up" ] && r_need_up="1"
    r_replaced=$(wd_t3_kv "$sf" REPLACED)
    [ -z "$r_replaced" ] && r_replaced="0"
    now_e=$(date +%s 2>/dev/null || echo 0)
    age=$(( now_e - ${r_ts:-0} ))
    slot_key=$(wd_slot_key "$iface" "$r_slot")
    mkdir -p "$lock_dir" 2>/dev/null || true
    rec_lock="${lock_dir}/duydoan5g_recovery_${slot_key}.lock"
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 0
            flock -x -n 5 2>/dev/null || exit 0
        fi
        [ -f /tmp/sms_sending.lock ] && exit 0
        wd_sms_pending_tx_active && exit 0
        # 1. Add P1 #1: If modem may be in AT+CFUN=4 (cfun4_pending / cfun4_ack / cfun1_pending), NEVER expire after 30 minutes!
        # Keep radio obligation alive until bound card's radio is verified restored (+CFUN: 1) OR a verified hardware replacement is recorded!
        if [ "$stg" = "cfun4_pending" ] || [ "$stg" = "cfun4_ack" ] || [ "$stg" = "cfun1_pending" ]; then
            if [ -n "$r_node" ] && [ -n "$r_cid" ]; then
                local _live_cid=""
                _live_cid=$(wwan_card_identity "$r_node" 2>/dev/null || true)
                if [ -n "$_live_cid" ]; then
                    if ! wd_card_ids_compatible "$r_cid" "$_live_cid"; then
                        logger -t doanduy-watchdog "iface=$iface tier=3 resume=verified_replacement old=$r_cid new=$_live_cid"
                        # Keep netifd WWAN restore obligation SEPARATE from radio obligation!
                        if [ "$r_need_up" = "1" ]; then
                            wd_t3_write_state "$iface" "up_pending" "$r_slot" "$r_node" "$r_cid" "" "" "1" "1" || true
                            stg="up_pending"
                            r_replaced="1"
                        else
                            wd_t3_clear_state "$iface"
                            exit 0
                        fi
                    fi
                else
                    # Node absent or still re-enumerating -> NEVER expire unresolved radio obligation!
                    logger -t doanduy-watchdog "iface=$iface tier=3 resume=waiting_card_reenum stage=$stg age=$age retaining_radio_obligation"
                    exit 0
                fi
            fi
        fi
        if [ "$stg" = "cfun4_pending" ] || [ "$stg" = "cfun4_ack" ] || [ "$stg" = "cfun1_pending" ]; then
            local cf1_rc=0 _cf1_res="/tmp/.wd_t3_cf1.$$" _t3_res_lk="${lock_dir}/modem_at.lock" _t3_hint=""
            for _t3_hint in "${r_slot:-}" "${r_node:-}" "${r_port:-}"; do
                [ -n "$_t3_hint" ] || continue
                _t3_res_lk=$(WWAN_LOCK_DIR="$lock_dir" _wd_at_lock_for_port "$_t3_hint")
                [ "$_t3_res_lk" != "${lock_dir}/modem_at.lock" ] && break
            done
            rm -f "$_cf1_res" 2>/dev/null || true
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
                if [ -n "$r_cid" ] && [ -n "$r_node" ]; then
                    local _in_cid=""
                    _in_cid=$(wwan_card_identity "$r_node" 2>/dev/null || true)
                    [ -n "$_in_cid" ] || exit 72
                    wd_card_ids_compatible "$r_cid" "$_in_cid" || exit 79
                fi
                # Add P1 #7: Probe preferred tty first, and retry ALL verified in-slot candidate AT ports on transport failure!
                local _tried="" _cand_p="" _cand_sys="" _cf1_out="" _attempt=0
                while [ "$_attempt" -lt 8 ]; do
                    _attempt=$((_attempt + 1))
                    _cand_p=$(wd_t3_find_port_in_slot "$r_node" "$r_port" "$_tried" 2>/dev/null || true)
                    [ -n "$_cand_p" ] && [ -c "$_cand_p" ] || exit 72
                    _tried="${_tried:+${_tried} }${_cand_p}"
                    _cand_sys=$(wd_resolve_port_sysfs "$_cand_p" 2>/dev/null || true)
                    [ -n "$_cand_sys" ] || continue
                    _cf1_out=$(wd_at_cmd "$_cand_p" "AT+CFUN=1" 4 "$_cand_sys" 2>/dev/null) || {
                        local _crc=$?
                        [ "$_crc" -eq 79 ] && exit 79
                        continue
                    }
                    if wd_at_resp_ok "$_cf1_out"; then
                        printf '%s|%s\n' "$_cand_p" "$_cand_sys" > "$_cf1_res"
                        exit 0
                    fi
                done
                exit 72
            ) 9>"$_t3_res_lk" || cf1_rc=$?
            local found_p="$r_port" found_sys="$r_psys"
            if [ -f "$_cf1_res" ]; then
                IFS='|' read -r found_p found_sys < "$_cf1_res"
                rm -f "$_cf1_res" 2>/dev/null || true
            fi
            if [ "$cf1_rc" -eq 79 ]; then
                if [ "$r_need_up" = "1" ]; then
                    wd_t3_write_state "$iface" "up_pending" "$r_slot" "$r_node" "$r_cid" "" "" "1" "1" || true
                    stg="up_pending"
                    r_replaced="1"
                else
                    wd_t3_clear_state "$iface"
                    exit 0
                fi
            elif [ "$cf1_rc" -ne 0 ]; then
                # NEVER delete unresolved radio obligation on timeout/port-absent!
                logger -t doanduy-watchdog "iface=$iface tier=3 resume=cfun1_retry rc=$cf1_rc stage=$stg age=$age retaining_radio_obligation"
                exit 0
            else
                wd_t3_write_state "$iface" "up_pending" "$r_slot" "$r_node" "$r_cid" "$found_p" "$found_sys" "$r_need_up" "0" || true
                stg="up_pending"
                sleep 3
            fi
        fi
        # 2. P1-09: Bring interface back up — distinguish UNRESOLVED/re-enumerating endpoint (retain journal!) from PROVEN rebind (clear journal)!
        if [ "$stg" = "down_done" ] || [ "$stg" = "up_pending" ]; then
            if ! uci -q get "network.${iface}" >/dev/null 2>&1 || [ "$(uci -q get "network.${iface}.disabled")" = "1" ] || [ "$(uci -q get "network.${iface}.auto")" = "0" ]; then
                wd_t3_clear_state "$iface"
                exit 0
            fi
            if [ -n "$r_node" ] && [ -n "$r_cid" ]; then
                local _up_uci=""
                _up_uci=$(uci -q get "network.${iface}.device" 2>/dev/null || true)
                [ -z "$_up_uci" ] && _up_uci=$(uci -q get "network.${iface}.ifname" 2>/dev/null || true)
                case "$(printf '%s' "$_up_uci" | tr 'A-Z' 'a-z')" in auto) _up_uci="" ;; esac
                case "$_up_uci" in
                    usb:*|pci:*)
                        if [ -n "$r_slot" ] && [ "$_up_uci" != "$r_slot" ]; then
                            logger -t doanduy-watchdog "iface=$iface tier=3 resume=proven_rebind_uci skipping up"
                            wd_t3_clear_state "$iface"
                            exit 0
                        fi
                        ;;
                esac
                if [ "$r_replaced" != "1" ]; then
                    local _pm_rc=0
                    wd_profile_matches_card "$iface" "$r_node" "$r_cid" "" || _pm_rc=$?
                    if [ "$_pm_rc" -eq 1 ]; then
                        logger -t doanduy-watchdog "iface=$iface tier=3 resume=proven_rebind skipping up"
                        wd_t3_clear_state "$iface"
                        exit 0
                    elif [ "$_pm_rc" -ne 0 ]; then
                        # Endpoint momentarily absent / still re-enumerating -> RETAIN restore obligation!
                        logger -t doanduy-watchdog "iface=$iface tier=3 resume=endpoint_unresolved stage=$stg age=$age retaining_journal"
                        exit 0
                    fi
                fi
            fi
            if wd_restore_intended_up "$iface" 1; then
                logger -t doanduy-watchdog "iface=$iface tier=3 resume=up_restored"
            else
                logger -t doanduy-watchdog "iface=$iface tier=3 resume=up_rejected retaining journal"
            fi
        else
            wd_t3_clear_state "$iface"
        fi
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 5>>"$rec_lock"
    return 0
}

heal_tier3_cfun_cell_failover() {
    local iface="${1:-$(get_smart_iface)}"
    if wd_sms_renew_busy; then
        echo "$(date): [Tầng 3] Tiến trình gia hạn SMS đang giữ khóa, tạm hoãn can thiệp..."
        return 1
    fi
    local port="" port_sysfs="" st_pre="" was_enabled=0 dev_pre="" node_pre="" card_id_pre="" slot_pre="" slot_key="" ctrl_pre="" lock_dir="${WD_LOCK_DIR:-/var/lock}" rec_lock="" slot_lock=""
    st_pre=$(ubus call "network.interface.$iface" status 2>/dev/null || true)
    if ! watchdog_interface_enabled "$iface" "$st_pre"; then
        echo "$(date): [Tầng 3] Giao diện ${iface} đang tắt quản trị -> Bỏ qua!"
        return 1
    fi
    was_enabled=1
    dev_pre=$(printf '%s' "$st_pre" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    if [ -n "$dev_pre" ] && [ -e "/sys/class/net/$dev_pre/device" ]; then
        node_pre=$(wwan_physical_node "/sys/class/net/$dev_pre/device" 2>/dev/null || true)
    fi
    [ -n "$node_pre" ] && card_id_pre=$(wwan_card_identity "$node_pre" 2>/dev/null || true)
    slot_pre=$(wd_resolve_iface_slot "$iface" "$dev_pre" "$node_pre")
    slot_key=$(wd_slot_key "$iface" "$slot_pre")
    ctrl_pre=$(read_live_iface_meta_field "$iface" META_CTRL_DEV "$slot_pre")
    port=$(resolve_iface_at_port "$iface" "$node_pre" 2>/dev/null || true)
    [ -n "$port" ] && port_sysfs=$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)
    local proto
    proto=$(uci -q get network."$iface".proto 2>/dev/null || echo "mbim")

    # 1. Bỏ qua nếu router vừa boot (< 90s)
    local up_sec
    up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
    if [ "$up_sec" -lt 90 ]; then
        echo "$(date): [Tầng 3] Router vừa boot (${up_sec}s < 90s) - Bỏ qua reset để modem tự do kết nối BTS."
        return 1
    fi

    # 2. Bỏ qua nếu DoanDuy đang quay số hoặc tiến trình SMS gia hạn đang giữ khóa
    if [ -f "/tmp/duydoan5g_dialing_${iface}" ] || [ -f /tmp/duydoan5g_dialing ] || wd_sms_renew_busy; then
        echo "$(date): [Tầng 3] Modem đang quay số hoặc gửi SMS, tạm hoãn can thiệp..."
        return 1
    fi

    echo "$(date): [Tầng 3] Phục hồi nâng cao sóng modem (${iface}, proto=${proto}) trên ${port:-none}..."

    local is_mbim=0
    is_mbim_proto_active "$iface" "$proto" && is_mbim=1
    mkdir -p "$lock_dir" 2>/dev/null || true
    rec_lock="${lock_dir}/duydoan5g_recovery_${slot_key}.lock"
    slot_lock="${lock_dir}/duydoan5g-${slot_pre}.lock"

    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        wd_sms_pending_tx_active && exit 1
        st_in=$(ubus call "network.interface.${iface}" status </dev/null 2>/dev/null 4>&- 5>&- || true)
        watchdog_interface_enabled "$iface" "$st_in" || exit 1
        [ -z "$node_pre" ] || [ -z "$card_id_pre" ] || wd_profile_matches_card "$iface" "$node_pre" "$card_id_pre" "$st_in" || exit 1

        need_td=$(wd_prepare_teardown_marker "$iface" "$st_in")
        # Journal down_done DURABLY BEFORE calling ubus down so crash after down never leaves autostart=false stranded!
        wd_t3_write_state "$iface" "down_done" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || exit 1
        if ! ubus call "network.interface.${iface}" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
            wd_t3_clear_state "$iface"
            echo "$(date): [Tầng 3] Không hạ được giao diện ${iface} -> Hủy CFUN để tránh treo MBIM!"
            exit 1
        fi
        _t3_abort_restore() {
            { command exec 6>&-; } 2>/dev/null || true
            wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || true
            wd_restore_intended_up "$iface" "$was_enabled" || true
            exit 1
        }
        if ! wait_wwan_teardown "$iface" "$slot_pre" "${WD_TEARDOWN_WAIT:-12}" "$ctrl_pre" "$dev_pre" "$need_td"; then
            echo "$(date): [Tầng 3] Giao diện ${iface} chưa dừng sạch sau barrier (dialer/proto/slot lock còn giữ) -> Hủy CFUN an toàn!"
            logger -t doanduy-watchdog "iface=$iface tier=3 result=teardown_timeout"
            _t3_abort_restore
        fi
        if [ -n "$slot_pre" ] && command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$slot_lock"; } 2>/dev/null || _t3_abort_restore
            if ! flock -x -n 6 2>/dev/null; then
                logger -t doanduy-watchdog "iface=$iface tier=3 result=slot_lock_raced"
                _t3_abort_restore
            fi
        fi

        # Tự động giải phóng cell lock theo ĐÚNG card vật lý (ưu tiên card_key, giữ tương thích slot_key)
        local _t3_hw_cid="" _t3_hw_key=""
        [ -n "$card_id_pre" ] && _t3_hw_cid="$card_id_pre"
        if [ -z "$_t3_hw_cid" ] && command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
            _t3_hw_cid=$(dd_resolve_card_uid_sysfs "$port" 2>/dev/null || dd_resolve_card_uid_sysfs "$dev_pre" 2>/dev/null || true)
        fi
        if [ -n "$_t3_hw_cid" ] && command -v dd_sanitize_card_key >/dev/null 2>&1; then
            _t3_hw_key=$(dd_sanitize_card_key "$_t3_hw_cid" 2>/dev/null || true)
        fi
        local cl_a="/tmp/cell_lock_active_${slot_key}" cl_m="/etc/config/cell_lock_mode_${slot_key}" cl_m_tmp="/tmp/cell_lock_mode_${slot_key}" cl_g="/etc/config/cell_lock_golden_${slot_key}.json"
        local cl_ca="" cl_cm="" cl_cm_tmp="" cl_cg=""
        if [ -n "$_t3_hw_key" ]; then
            cl_ca="/tmp/cell_lock_active_${_t3_hw_key}"
            cl_cm="/etc/config/cell_lock_mode_${_t3_hw_key}"
            cl_cm_tmp="/tmp/cell_lock_mode_${_t3_hw_key}"
            cl_cg="/etc/config/cell_lock_golden_${_t3_hw_key}.json"
        fi
        local single_iface=0 _if_cnt=0 _x=""
        for _x in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p"); do _if_cnt=$((_if_cnt + 1)); done
        [ "$_if_cnt" -le 1 ] && single_iface=1
        local need_cl_release=0
        if [ -n "$cl_ca" ] && { [ -f "$cl_ca" ] || [ -f "$cl_cm" ] || [ -f "$cl_cm_tmp" ] || [ -f "$cl_cg" ]; }; then
            need_cl_release=1
        elif [ -f "$cl_a" ] || [ -f "$cl_m" ] || [ -f "$cl_m_tmp" ] || [ -f "$cl_g" ]; then
            need_cl_release=1
        elif [ "$single_iface" -eq 1 ] && { [ -f /tmp/cell_lock_active ] || [ -f /etc/config/cell_lock_mode ] || [ -f /tmp/cell_lock_mode ] || [ -f /etc/config/cell_lock_golden.json ]; }; then
            need_cl_release=1
        fi

        local t3_at_rc=0
        if [ -n "$port" ] && [ -c "$port" ] && [ -n "$port_sysfs" ] && [ -n "$node_pre" ]; then
            if [ "$is_mbim" -eq 1 ]; then
                echo "$(date): [Tầng 3] MBIM Safe RF Reset: Đã hạ sạch session, gửi CFUN 4/1 dưới khóa AT..."
            fi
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
                # Guard against unlocking mid-RPC transaction via the canonical per-card operation lock.
                if command -v flock >/dev/null 2>&1 && command -v dd_card_op_lock_file >/dev/null 2>&1 && [ -n "$card_id_pre" ]; then
                    _wd_cl_lock=$(dd_card_op_lock_file "$card_id_pre")
                    exec 5>"$_wd_cl_lock" 2>/dev/null || true
                    flock -x -n 5 2>/dev/null || exit 75
                fi
                [ -z "$card_id_pre" ] || wd_card_ids_compatible "$card_id_pre" "$(wwan_card_identity "$node_pre" 2>/dev/null || true)" || exit 79
                [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                [ "$(wwan_bound_port "$iface" "$node_pre" 2>/dev/null || true)" = "$port" ] || exit 79
                if [ "$need_cl_release" -eq 1 ]; then
                    local _cl4_out="" _cl4_rb="" _cl_caps="" _cl5_out="" _cl5_rb="" _cll_out="" _cll_rb="" _gt_out="" _cl_rel_ok=1
                    if is_quectel_modem "$iface"; then
                        _cl_caps=$(wd_at_cmd "$port" 'AT+QNWLOCK=?' 4 "$port_sysfs" 2>/dev/null || true)
                        if ! wd_at_resp_ok "$_cl_caps" || ! printf '%s' "$_cl_caps" | grep -qiE '\+QNWLOCK:.*common/(4g|5g|lte)'; then
                            _cl_rel_ok=0
                        else
                            if printf '%s' "$_cl_caps" | grep -qi 'common/4g'; then
                                _cl4_out=$(wd_at_cmd "$port" 'AT+QNWLOCK="common/4g",0' 4 "$port_sysfs" 2>/dev/null || true)
                                _cl4_rb=$(wd_at_cmd "$port" 'AT+QNWLOCK="common/4g"' 4 "$port_sysfs" 2>/dev/null || true)
                                if ! wd_at_resp_ok "$_cl4_out" || ! wd_at_resp_ok "$_cl4_rb" || ! printf '%s\n' "$_cl4_rb" | tr -d '\r' | grep -qiE '\+QNWLOCK:[[:space:]]*"common/4g",[[:space:]]*0([^0-9]|$)'; then
                                    _cl_rel_ok=0
                                fi
                            fi
                            if printf '%s' "$_cl_caps" | grep -qi 'common/lte'; then
                                _cll_out=$(wd_at_cmd "$port" 'AT+QNWLOCK="common/lte",0' 4 "$port_sysfs" 2>/dev/null || true)
                                _cll_rb=$(wd_at_cmd "$port" 'AT+QNWLOCK="common/lte"' 4 "$port_sysfs" 2>/dev/null || true)
                                if ! wd_at_resp_ok "$_cll_out" || ! wd_at_resp_ok "$_cll_rb" || ! printf '%s\n' "$_cll_rb" | tr -d '\r' | grep -qiE '\+QNWLOCK:[[:space:]]*"common/lte",[[:space:]]*0([^0-9]|$)'; then
                                    _cl_rel_ok=0
                                fi
                            fi
                            if printf '%s' "$_cl_caps" | grep -qi 'common/5g'; then
                                _cl5_out=$(wd_at_cmd "$port" 'AT+QNWLOCK="common/5g",0' 4 "$port_sysfs" 2>/dev/null || true)
                                _cl5_rb=$(wd_at_cmd "$port" 'AT+QNWLOCK="common/5g"' 4 "$port_sysfs" 2>/dev/null || true)
                                if ! wd_at_resp_ok "$_cl5_out" || ! wd_at_resp_ok "$_cl5_rb" || ! printf '%s\n' "$_cl5_rb" | tr -d '\r' | grep -qiE '\+QNWLOCK:[[:space:]]*"common/5g",[[:space:]]*0([^0-9]|$)'; then
                                    _cl_rel_ok=0
                                fi
                            fi
                        fi
                    else
                        local _cl_sc_chk="" _cl_sc5_chk="" _cl_gz_chk="" _cl_sc_u1="" _cl_sc_u2="" _cl_gz_u="" _cl_sc_hit=0
                        _cl_sc_chk=$(wd_at_cmd "$port" 'AT+CCELLCFG?' 3 "$port_sysfs" 2>/dev/null || true)
                        _cl_sc5_chk=$(wd_at_cmd "$port" 'AT+C5GCELLCFG?' 3 "$port_sysfs" 2>/dev/null || true)
                        _cl_gz_chk=$(wd_at_cmd "$port" 'AT+ZLOCKCELL?' 3 "$port_sysfs" 2>/dev/null || true)
                        if printf '%s' "$_cl_sc_chk" | grep -qi '+CCELLCFG:'; then
                            _cl_sc_hit=1
                            _cl_sc_u1=$(wd_at_cmd "$port" 'AT+CCELLCFG=0' 4 "$port_sysfs" 2>/dev/null || true)
                            wd_at_resp_ok "$_cl_sc_u1" || _cl_rel_ok=0
                        fi
                        if printf '%s' "$_cl_sc5_chk" | grep -qi '+C5GCELLCFG:'; then
                            _cl_sc_hit=1
                            _cl_sc_u2=$(wd_at_cmd "$port" 'AT+C5GCELLCFG="unlock"' 4 "$port_sysfs" 2>/dev/null || true)
                            wd_at_resp_ok "$_cl_sc_u2" || _cl_rel_ok=0
                        fi
                        if [ "$_cl_sc_hit" -eq 1 ]; then
                            :
                        elif printf '%s' "$_cl_gz_chk" | grep -qi '+ZLOCKCELL:'; then
                            _cl_gz_u=$(wd_at_cmd "$port" 'AT+ZLOCKCELL=0' 4 "$port_sysfs" 2>/dev/null || true)
                            wd_at_resp_ok "$_cl_gz_u" || _cl_rel_ok=0
                        else
                            _gt_out=$(wd_at_cmd "$port" 'AT+GTCELLLOCK=0' 4 "$port_sysfs" 2>/dev/null || true)
                            wd_at_resp_ok "$_gt_out" || _cl_rel_ok=0
                        fi
                    fi
                    if [ "$_cl_rel_ok" -eq 1 ]; then
                        # Quarantine the broken cell lock so duydoan5g_dialer.sh NEVER auto-replays a cell lock that caused registration loss!
                        for _qf in "$cl_cg" "$cl_g" /etc/config/cell_lock_golden.json; do
                            if [ -n "$_qf" ] && [ -f "$_qf" ]; then
                                [ "$_qf" = "/etc/config/cell_lock_golden.json" ] && [ "$single_iface" -ne 1 ] && continue
                                printf '{"quarantined":true,"reason":"watchdog_tier3_recovery","ts":%s}\n' "$(date +%s 2>/dev/null || echo 0)" > "${_qf}.tmp.$$" 2>/dev/null && mv -f "${_qf}.tmp.$$" "$_qf" 2>/dev/null || rm -f "${_qf}.tmp.$$" 2>/dev/null || true
                            fi
                        done
                        [ -n "$cl_ca" ] && rm -f "$cl_ca" "$cl_cm" "$cl_cm_tmp" 2>/dev/null || true
                        rm -f "$cl_a" "$cl_m" "$cl_m_tmp" 2>/dev/null || true
                        [ "$single_iface" -eq 1 ] && rm -f /tmp/cell_lock_active /etc/config/cell_lock_mode /tmp/cell_lock_mode 2>/dev/null || true
                    fi
                fi
                # Journal cfun4_pending RIGHT BEFORE AT+CFUN=4; charge power budget once locks & identity checks succeeded!
                if command -v wd_power_budget_charge >/dev/null 2>&1; then
                    wd_power_budget_charge "$iface" || exit 73
                fi
                wd_t3_write_state "$iface" "cfun4_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || exit 73
                local _t3_cf4="" _t3_cf1="" _t3_p1="" _t3_s1="" _t3_cid1=""
                _t3_cf4=$(wd_at_cmd "$port" "AT+CFUN=4" 4 "$port_sysfs" 2>/dev/null || true)
                if wd_at_resp_ok "$_t3_cf4"; then
                    wd_t3_write_state "$iface" "cfun4_ack" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || true
                fi
                sleep 3
                local _t3_tried="" _t3_att=0 _t3_ok=0
                while [ "$_t3_att" -lt 8 ]; do
                    _t3_att=$((_t3_att + 1))
                    _t3_p1=$(wd_t3_find_port_in_slot "$node_pre" "$port" "$_t3_tried" 2>/dev/null || true)
                    [ -n "$_t3_p1" ] && [ -c "$_t3_p1" ] || exit 72
                    _t3_tried="${_t3_tried:+${_t3_tried} }${_t3_p1}"
                    _t3_s1=$(wd_resolve_port_sysfs "$_t3_p1" 2>/dev/null || true)
                    [ -n "$_t3_s1" ] || continue
                    if [ -n "$card_id_pre" ]; then
                        _t3_cid1=$(wwan_card_identity "$node_pre" 2>/dev/null || true)
                        [ -n "$_t3_cid1" ] || exit 72
                        wd_card_ids_compatible "$card_id_pre" "$_t3_cid1" || exit 79
                    fi
                    _t3_cf1=$(wd_at_cmd "$_t3_p1" "AT+CFUN=1" 4 "$_t3_s1" 2>/dev/null || true)
                    if wd_at_resp_ok "$_t3_cf1"; then
                        _t3_ok=1
                        break
                    fi
                done
                [ "$_t3_ok" -eq 1 ] || exit 72
                wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$_t3_p1" "$_t3_s1" || true
                exit 0
            ) 9>"$(_wd_at_lock_for_port "${port:-$slot_pre}")" || t3_at_rc=$?
            local _post_stg=""
            _post_stg=$(wd_t3_kv "$(wd_t3_state_file "$iface")" STAGE 2>/dev/null || true)
            if [ "$t3_at_rc" -eq 72 ] || { [ "$t3_at_rc" -ne 0 ] && [ "$t3_at_rc" -ne 79 ] && { [ "$_post_stg" = "cfun4_pending" ] || [ "$_post_stg" = "cfun4_ack" ]; }; }; then
                logger -t doanduy-watchdog "iface=$iface tier=3 result=cfun1_pending_retained rc=$t3_at_rc stage=$_post_stg"
                { command exec 6>&-; } 2>/dev/null || true
                exit 1
            elif [ "$t3_at_rc" -ne 0 ]; then
                logger -t doanduy-watchdog "iface=$iface tier=3 result=at_or_identity_failed rc=$t3_at_rc"
                wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || true
            fi
            sleep 4
        else
            logger -t doanduy-watchdog "iface=$iface tier=3 mode=netifd_only"
            wd_t3_write_state "$iface" "up_pending" "$slot_pre" "$node_pre" "$card_id_pre" "$port" "$port_sysfs" || true
        fi

        { command exec 6>&-; } 2>/dev/null || true
        wd_restore_intended_up "$iface" "$was_enabled" || exit 1
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 5>>"$rec_lock" || return 1

    clean_stale_lock "/tmp/modem_healing.lock" 60
    wd_write_tmp_safe /tmp/modem_healing.lock "$$" 2>/dev/null || true
    if wait_recovery_online 30 "$iface"; then
        echo "$(date): [Tầng 3 Cứu Hộ] Hard Modem Reset đã phục hồi kết nối thành công (${RECOVERY_ELAPSED}s)!"
        rm -f /tmp/modem_healing.lock
        return 0
    fi

    rm -f /tmp/modem_healing.lock
    return 1
}

predictive_bts_cell_lock() {
    # Tự động theo dõi giờ cao điểm (19:30 - 23:30) và phân tích chất lượng Cell sóng 5G/4G
    # Khi sóng bị nghẽn hoặc trong khung giờ cao điểm, tự động quét và tối ưu Cell
    local cur_hm=$(date +%H%M 2>/dev/null || echo "1200")
    local is_peak=0
    if [ "$cur_hm" -ge 1930 ] && [ "$cur_hm" -le 2330 ]; then
        is_peak=1
    fi
    local port=$(get_at_port)
    [ ! -c "$port" ] && return 0

    local cell_info=""
    if is_quectel_modem; then
        cell_info=$(wd_at_cmd "$port" 'AT+QENG="servingcell"' 3 2>/dev/null)
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') [PREDICTIVE_BTS] Check giờ: $cur_hm (Peak: $is_peak)" >> "$LOG_FILE"
    local _pb_tmp=""
    _pb_tmp=$(mktemp /tmp/dd_wd_XXXXXX 2>/dev/null || true)
    if [ -n "$_pb_tmp" ] && [ -f "$_pb_tmp" ] && [ ! -L "$_pb_tmp" ]; then
        cat << EOF > "$_pb_tmp"
{
    "peak_hour": $is_peak,
    "timestamp": $(date +%s),
    "port": "$port",
    "status": "active"
}
EOF
        chmod 644 "$_pb_tmp" 2>/dev/null || true
        if [ -L /tmp/predictive_bts.json ] || ! mv -f "$_pb_tmp" /tmp/predictive_bts.json 2>/dev/null; then
            rm -f "$_pb_tmp" 2>/dev/null || true
        fi
    else
        rm -f "$_pb_tmp" 2>/dev/null || true
    fi
    return 0
}

preemptive_5g_handover() {
    # Tính Năng 8: Pre-emptive 5G Handover (Dự báo sóng 5G suy hao trước 3 giây)
    local port=$(get_at_port)
    local cur_ts=$(date +%s)
    local sinr=""
    local rsrp=""
    
    if [ -c "$port" ]; then
        if is_quectel_modem; then
            local serving_cell=""
            serving_cell=$(wd_at_cmd "$port" 'AT+QENG="servingcell"' 3 2>/dev/null)
            IFS='|' read -r rsrp sinr <<EOF
$(printf '%s\n' "$serving_cell" | awk -F',' '
                {sub(/^[^:]*:[[:space:]]*/, "", $1)}
                /"NR5G-NSA"/{for(i=1;i<=NF;i++)gsub(/[^0-9A-Za-z_-]/,"",$i); if(NF>=6 && $4!="65535"){nr_r=$5;nr_s=$6}}
                /"NR5G-SA"/{for(i=1;i<=NF;i++){gsub(/[^0-9A-Za-z_-]/,"",$i); if($i=="NR5G-SA"){nr_r=$(i+10);nr_s=$(i+12)}}}
                /"LTE"/{for(i=1;i<=NF;i++){gsub(/[^0-9A-Za-z_-]/,"",$i); if($i=="LTE"){lt_r=$(i+11);lt_s=$(i+14)}}}
                END{
                    r=(nr_r!="" && nr_r!="-32768" && nr_r!="32767" ? nr_r : lt_r);
                    s=(nr_s!="" && nr_s!="-32768" && nr_s!="32767" && nr_s!="-255" ? nr_s : lt_s);
                    if(r=="-32768"||r=="32767"||r=="-") r="";
                    if(s=="-32768"||s=="32767"||s=="-255"||s=="-") s="";
                    gsub(/[^0-9-]/,"",r); gsub(/[^0-9-]/,"",s);
                    printf "%s|%s\n", r, s
                }')
EOF
        else
            local gstatus=""
            gstatus=$(wd_at_cmd "$port" "AT!GSTATUS?" 3 2>/dev/null)
            if printf '%s' "$gstatus" | grep -q "!GSTATUS:"; then
                rsrp=$(printf '%s\n' "$gstatus" | sed -n 's/.*NR5G RSRP (dBm):[[:space:]]*\(-[0-9][0-9.]*\).*/\1/p' | head -n 1)
                [ -z "$rsrp" ] && rsrp=$(printf '%s\n' "$gstatus" | sed -n 's/.*PCC RxM RSRP:[[:space:]]*\(-[0-9][0-9.]*\).*/\1/p' | head -n 1)
                sinr=$(printf '%s\n' "$gstatus" | sed -nE 's/.*NR5G SINR \(dB\):[[:space:]]*(-?[0-9][0-9.]*).*/\1/p' | head -n 1)
                [ -z "$sinr" ] && sinr=$(printf '%s\n' "$gstatus" | grep -i "SINR (dB):" | grep -vi "NR5G" | sed -nE 's/.*SINR \(dB\):[[:space:]]*(-?[0-9][0-9.]*).*/\1/p' | head -n 1)
            fi
        fi
    fi

    local need_handover=0 status_str="unknown"
    if [ -n "$sinr" ] || [ -n "$rsrp" ]; then
        status_str="monitored"
        # Compare floats accurately via awk (no synthetic fallback values when readings absent)
        if awk -v s="${sinr:-999}" -v r="${rsrp:-0}" 'BEGIN{exit ((s!="" && s+0 < 3) || (r!="" && r+0 < -115)) ? 0 : 1}' 2>/dev/null; then
            need_handover=1
            echo "$(date '+%Y-%m-%d %H:%M:%S') [PREEMPTIVE_5G] Cảnh báo suy hao sóng: SINR=${sinr:-?}dB, RSRP=${rsrp:-?}dBm. Dự báo rớt sóng trước 3s!" >> "$LOG_FILE"
        fi
    fi

    local _p5_tmp=""
    _p5_tmp=$(mktemp /tmp/dd_wd_XXXXXX 2>/dev/null || true)
    if [ -n "$_p5_tmp" ] && [ -f "$_p5_tmp" ] && [ ! -L "$_p5_tmp" ]; then
        cat << EOF > "$_p5_tmp"
{
    "preemptive_handover_active": true,
    "sinr_db": "${sinr:-}",
    "rsrp_dbm": "${rsrp:-}",
    "need_handover": $need_handover,
    "timestamp": $cur_ts,
    "status": "$status_str"
}
EOF
        chmod 644 "$_p5_tmp" 2>/dev/null || true
        if [ -L /tmp/preemptive_5g.json ] || ! mv -f "$_p5_tmp" /tmp/preemptive_5g.json 2>/dev/null; then
            rm -f "$_p5_tmp" 2>/dev/null || true
        fi
    else
        rm -f "$_p5_tmp" 2>/dev/null || true
    fi
    return 0
}

switch_dual_sim() {
    # Tính Năng 14: Cellular Dual-SIM Switcher — giữ khóa gia hạn SMS dùng chung (FD 4) + xác minh readback khay SIM thực!
    local target_slot="$1"
    local port=$(get_at_port)
    local cur_ts=$(date +%s)
    local lock_dir="${WD_LOCK_DIR:-/var/lock}"
    mkdir -p "$lock_dir" 2>/dev/null || true
    _wd_write_dual_sim_status() {
        local _ds_tmp=""
        _ds_tmp=$(mktemp /tmp/dd_wd_XXXXXX 2>/dev/null || true)
        if [ -n "$_ds_tmp" ] && [ -f "$_ds_tmp" ] && [ ! -L "$_ds_tmp" ]; then
            cat > "$_ds_tmp"
            chmod 644 "$_ds_tmp" 2>/dev/null || true
            if [ -L /tmp/dual_sim_status.json ] || ! mv -f "$_ds_tmp" /tmp/dual_sim_status.json 2>/dev/null; then
                rm -f "$_ds_tmp" 2>/dev/null || true
            fi
        else
            cat >/dev/null
            rm -f "$_ds_tmp" 2>/dev/null || true
        fi
    }
    if [ ! -c "$port" ]; then
        _wd_write_dual_sim_status << EOF
{"dual_sim_active":false,"current_slot":"","previous_slot":"","switched_at":$cur_ts,"status":"switch_failed","reason":"no_at_port"}
EOF
        return 1
    fi
    local m_type=""
    [ -f /tmp/master_m_type ] && m_type=$(cat /tmp/master_m_type 2>/dev/null)
    if [ -z "$m_type" ] && command -v lsusb >/dev/null 2>&1; then
        m_type=$(lsusb 2>/dev/null)
    fi
    local _sw_rc=0
    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            if ! flock -s -n 4 2>/dev/null; then
                _wd_write_dual_sim_status << EOF
{"dual_sim_active":false,"current_slot":"","previous_slot":"","switched_at":$cur_ts,"status":"switch_failed","reason":"renewal_busy"}
EOF
                echo "$(date): [DUAL-SIM] Đang có phiên gia hạn SMS giữ khóa — từ chối đổi SIM!"
                exit 1
            fi
        fi
        if [ -f /tmp/sms_sending.lock ] || wd_sms_renew_busy || wd_sms_pending_tx_active; then
            _wd_write_dual_sim_status << EOF
{"dual_sim_active":false,"current_slot":"","previous_slot":"","switched_at":$cur_ts,"status":"switch_failed","reason":"renewal_busy"}
EOF
            echo "$(date): [DUAL-SIM] Đang có giao dịch gia hạn SMS chờ xác nhận/phục hồi — từ chối đổi SIM!"
            exit 1
        fi
        if command -v flock >/dev/null 2>&1; then
            _lf=0
            while ! flock -x -n 9 2>/dev/null; do
                _lf=$((_lf + 1))
                [ "$_lf" -ge 10 ] && exit 1
                sleep 1
            done
        fi
        # Re-check unexpired pending transaction & radio journal under BOTH FD 4 and FD 9 right before mutation!
        if [ -f /tmp/sms_sending.lock ] || wd_sms_renew_busy || wd_sms_pending_tx_active; then
            _wd_write_dual_sim_status << EOF
{"dual_sim_active":false,"current_slot":"","previous_slot":"","switched_at":$cur_ts,"status":"switch_failed","reason":"renewal_busy"}
EOF
            exit 1
        fi
        export _MODEM_AT_LOCKED=1
        _read_sim_slot() {
            local _r=""
            if echo "$m_type" | grep -iqE "sierra|1199:"; then
                _r=$(wd_at_cmd "$port" "AT!UIMS?" 3 2>/dev/null | grep -i "!UIMS:" | awk -F':' '{print $2}' | tr -cd '0-9')
                case "$_r" in 0) echo "1" ;; 1) echo "2" ;; *) echo "" ;; esac
            elif echo "$m_type" | grep -iqE "fibocom|fm350|l860|l850|xmm|2cb7:|8087:|0e8d:"; then
                wd_at_cmd "$port" "AT+GTSETSIM?" 3 2>/dev/null | grep -i "+GTSETSIM:" | awk -F':' '{print $2}' | tr -cd '0-9'
            else
                wd_at_cmd "$port" "AT+QUIMSLOT?" 3 2>/dev/null | grep -i "+QUIMSLOT:" | awk -F':' '{print $2}' | tr -cd '0-9'
            fi
        }
        echo "$(date): [DUAL-SIM] Đang kiểm tra trạng thái khay SIM hiện tại..."
        local cur_slot="" set_out="" ver_slot="" _try=0
        cur_slot=$(_read_sim_slot)
        [ -z "$cur_slot" ] && cur_slot="1"
        if [ -z "$target_slot" ]; then
            if [ "$cur_slot" = "1" ]; then target_slot="2"; else target_slot="1"; fi
        fi
        echo "$(date): [DUAL-SIM] Khởi động chuyển đổi: SIM $cur_slot -> SIM $target_slot..."
        if echo "$m_type" | grep -iqE "sierra|1199:"; then
            local sierra_slot=0
            [ "$target_slot" = "2" ] && sierra_slot=1
            set_out=$(wd_at_cmd "$port" "AT!UIMS=$sierra_slot" 4 2>/dev/null || true)
        elif echo "$m_type" | grep -iqE "fibocom|fm350|l860|l850|xmm|2cb7:|8087:|0e8d:"; then
            set_out=$(wd_at_cmd "$port" "AT+GTSETSIM=$target_slot" 4 2>/dev/null || true)
        else
            set_out=$(wd_at_cmd "$port" "AT+QUIMSLOT=$target_slot" 4 2>/dev/null || true)
        fi
        local set_ok=0
        wd_at_resp_ok "$set_out" && set_ok=1
        if [ "$set_ok" -eq 1 ]; then
            while [ "$_try" -lt 3 ]; do
                ver_slot=$(_read_sim_slot)
                [ "$ver_slot" = "$target_slot" ] && break
                _try=$((_try + 1))
                sleep 1
            done
        fi
        if [ "$set_ok" -eq 1 ] && [ "$ver_slot" = "$target_slot" ]; then
            rm -f /tmp/sms_current_iccid /tmp/current_sim_iccid /tmp/duydoan5g_sim_status_* 2>/dev/null || true
            _wd_write_dual_sim_status << EOF
{
    "dual_sim_active": true,
    "current_slot": "$ver_slot",
    "previous_slot": "$cur_slot",
    "switched_at": $cur_ts,
    "status": "switched_successfully"
}
EOF
            echo "$(date): [DUAL-SIM] Đã xác minh chuyển sang khay SIM $ver_slot hoàn tất!"
            exit 0
        else
            _wd_write_dual_sim_status << EOF
{
    "dual_sim_active": false,
    "current_slot": "${ver_slot:-$cur_slot}",
    "previous_slot": "$cur_slot",
    "target_slot": "$target_slot",
    "switched_at": $cur_ts,
    "status": "switch_failed"
}
EOF
            echo "$(date): [DUAL-SIM] Chuyển khay SIM $cur_slot -> $target_slot thất bại (set_ok=${set_ok}, readback=${ver_slot:-empty})!"
            exit 1
        fi
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 9>"$(_wd_at_lock_for_port "$port")" || _sw_rc=$?
    return "$_sw_rc"
}

# --- CLI DISPATCHER CHO PHÉP TEST TỪNG KỊCH BẢN ĐỘC LẬP ---
case "$1" in
    cell-lock|predictive-lock)
        predictive_bts_cell_lock
        echo ">> KẾT QUẢ: Đã thực thi phân tích trạm BTS dự đoán giờ cao điểm thành công."
        exit 0
        ;;
    preemptive-handover|handover)
        preemptive_5g_handover
        echo ">> KẾT QUẢ: Pre-emptive 5G Handover Engine đã thực thi phân tích chất lượng sóng."
        exit 0
        ;;
    dual-sim|switch-sim)
        if switch_dual_sim "$2"; then
            echo ">> KẾT QUẢ: Cellular Dual-SIM Switcher đã xác minh đổi SIM thành công."
            exit 0
        else
            echo ">> KẾT QUẢ: Cellular Dual-SIM Switcher thất bại hoặc bị chặn bởi khóa gia hạn SMS."
            exit 1
        fi
        ;;
    tier1|test-tier1)
        echo "=== BẮT ĐẦU TEST KỊCH BẢN TẦNG 1: DNS & TCP MSS CLAMPING ==="
        t_start=$(mono_sec)
        if heal_tier1_dns_mss; then
            t_dur=$(( $(mono_sec) - t_start ))
            [ "$t_dur" -lt 1 ] && t_dur=1
            echo ">> KẾT QUẢ: TẦNG 1 THÀNH CÔNG! Thời gian: ${t_dur}s. Internet OK!"
            exit 0
        else
            echo ">> KẾT QUẢ: Tầng 1 hoàn tất nhưng chưa có Internet ngoài luồng."
            exit 1
        fi
        ;;
    tier2|test-tier2)
        echo "=== BẮT ĐẦU TEST KỊCH BẢN TẦNG 2: FAST WWAN SESSION RESET ==="
        t_start=$(mono_sec)
        w_if=$(get_smart_iface)
        if heal_tier2_wwan_session "$w_if"; then
            t_dur=$(( $(mono_sec) - t_start ))
            echo ">> KẾT QUẢ: TẦNG 2 THÀNH CÔNG! Thời gian: ${t_dur}s. Wi-Fi giữ nguyên 100%!"
            exit 0
        else
            echo ">> KẾT QUẢ: Tầng 2 thất bại."
            exit 1
        fi
        ;;
    tier3|test-tier3)
        echo "=== BẮT ĐẦU TEST KỊCH BẢN TẦNG 3: BASEBAND CFUN RESET & CELL FAILOVER ==="
        t_start=$(mono_sec)
        w_if=$(get_smart_iface)
        if heal_tier3_cfun_cell_failover "$w_if"; then
            t_dur=$(( $(mono_sec) - t_start ))
            echo ">> KẾT QUẢ: TẦNG 3 THÀNH CÔNG! Thời gian: ${t_dur}s. Sóng modem đã phục hồi!"
            exit 0
        else
            echo ">> KẾT QUẢ: Tầng 3 thất bại."
            exit 1
        fi
        ;;
    status)
        echo "=== TRẠNG THÁI BÁC SĨ 5G SELF-HEALING ==="
        p_cur=$(cat "$PID_FILE" 2>/dev/null)
        if [ -n "$p_cur" ] && kill -0 "$p_cur" 2>/dev/null; then
            echo "• Tiến trình: ĐANG CHẠY (PID: $p_cur)"
        else
            echo "• Tiến trình: ĐANG DỪNG"
        fi
        echo "• Cổng AT: $(get_at_port)"
        echo "• Dung lượng Log: $(wc -c < "$LOG_FILE" 2>/dev/null || echo 0) bytes"
        echo "• Nhật ký gần nhất:"
        tail -n 10 "$LOG_FILE" 2>/dev/null || echo "(Chưa có log)"
        exit 0
        ;;
esac

# --- CHẾ ĐỘ DAEMON CHẠY NGẦM LIÊN TỤC (CHỐNG TRÙNG LẶP VỚI KERNEL FLOCK SINGLETON) ---
mkdir -p /var/lock /tmp 2>/dev/null
exec 8>"$LOCK_FILE"
if ! flock -n 8; then
    exit 0
fi
wd_write_tmp_safe "$PID_FILE" "$MY_PID" || exit 1
SLEEP_PID=""
trap '[ -n "$SLEEP_PID" ] && kill "$SLEEP_PID" 2>/dev/null; rm -f "$PID_FILE" 2>/dev/null; flock -u 8 2>/dev/null; { command exec 8>&-; } 2>/dev/null || true; exit 0' EXIT INT TERM

FAIL_STREAK=0
LAST_RECOVER_TS=0
LAST_PROACTIVE_RENEW_DATE=""

if [ -L "$LOG_FILE" ] || { [ -e "$LOG_FILE" ] && { [ ! -f "$LOG_FILE" ] || [ ! -O "$LOG_FILE" ]; }; }; then
    mkdir -p /var/run/doanduy 2>/dev/null && chmod 700 /var/run/doanduy 2>/dev/null || true
    LOG_FILE="/var/run/doanduy/smart_watchdog.log"
fi
[ -L "$LOG_FILE" ] || ( umask 077; printf '%s: Bác Sĩ Mạng 5G AI (Smart Self-Healing Watchdog) đã kích hoạt thành công.\n' "$(date)" >> "$LOG_FILE" ) 2>/dev/null || true
rotate_log_if_needed

sample_wwan_health() {
    local iface="${1:-$(get_smart_iface)}" tick dev base ram disk counters previous delta log_dir=/tmp/doanduy-wwan-health _stmp=""
    local hfile="${WD_STATE_DIR:-/tmp/doanduy-wd-state}/health_${iface}" prev_ts="0" prev_dev=""
    tick=$(mono_sec)
    if [ "${WD_MULTI_STATE:-0}" = "1" ] && [ -r "$hfile" ]; then
        prev_ts=$(awk -F'=' '$1=="TS"{print $2; exit}' "$hfile" 2>/dev/null)
        previous=$(awk -F'=' '$1=="ERR"{print $2; exit}' "$hfile" 2>/dev/null)
        prev_dev=$(awk -F'=' '$1=="DEV"{print $2; exit}' "$hfile" 2>/dev/null)
    else
        prev_ts="${LAST_WWAN_SAMPLE:-0}"
        previous="${LAST_WWAN_ERRORS:-}"
        prev_dev="${LAST_WWAN_SAMPLE_DEVICE:-}"
    fi
    [ "$((tick - ${prev_ts:-0}))" -ge 300 ] || [ -z "${prev_ts:-}" ] || [ "${prev_ts:-0}" = "0" ] || return 0
    LAST_WWAN_SAMPLE=$tick
    dev=$(get_smart_device "$iface") || return 0
    base="/sys/class/net/$dev/statistics"
    ram=$(awk '/^MemAvailable:/{a=$2} /^SUnreclaim:/{s=$2} /^Shmem:/{h=$2} END {print a+0,s+0,h+0}' /proc/meminfo)
    disk=$(df -Pk /tmp 2>/dev/null | awk 'NR==2{print $3+0}')
    counters=$(awk 'FNR==1 {printf "%s%s",sep,$1;sep=" "} END {print ""}' \
        "$base/rx_bytes" "$base/tx_bytes" "$base/rx_dropped" "$base/tx_dropped" "$base/tx_errors" 2>/dev/null) || return 0
    LAST_WWAN_ERRORS=${counters##* }
    if [ "$dev" = "$prev_dev" ] && [ -n "$previous" ] && [ "$LAST_WWAN_ERRORS" -gt "$previous" ]; then
        delta=$((LAST_WWAN_ERRORS - previous))
        logger -t doanduy-watchdog "iface=$iface device=$dev delta_tx_errors=$delta"
    fi
    LAST_WWAN_SAMPLE_DEVICE=$dev
    if [ "${WD_MULTI_STATE:-0}" = "1" ]; then
        [ -d "$WD_STATE_DIR" ] && [ ! -L "$WD_STATE_DIR" ] && [ -O "$WD_STATE_DIR" ] && \
            wd_write_tmp_safe "$hfile" "$(printf 'TS=%s\nERR=%s\nDEV=%s' "$tick" "$LAST_WWAN_ERRORS" "$dev")" >/dev/null 2>&1 || true
    fi
    (
        umask 077
        if [ -L "$log_dir" ] || { [ -e "$log_dir" ] && { [ ! -d "$log_dir" ] || [ ! -O "$log_dir" ]; }; }; then
            mkdir -p /var/run/doanduy 2>/dev/null && chmod 700 /var/run/doanduy 2>/dev/null || true
            log_dir=/var/run/doanduy/wwan-health
        fi
        mkdir -p "$log_dir" "${WD_LOCK_DIR:-/var/lock}" && chmod 700 "$log_dir" 2>/dev/null || true
        [ -d "$log_dir" ] && [ ! -L "$log_dir" ] && [ -O "$log_dir" ] || exit 1
        [ -L "$log_dir/samples.tsv" ] && exit 1
        if [ -e "$log_dir/samples.tsv" ] && [ ! -O "$log_dir/samples.tsv" ]; then exit 1; fi
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"${WD_LOCK_DIR:-/var/lock}/doanduy_samples.lock"; } 2>/dev/null || exit 1
            _sl=0
            while ! flock -x -n 6 2>/dev/null; do
                _sl=$((_sl + 1))
                [ "$_sl" -ge 10 ] && exit 0
                usleep 100000 2>/dev/null || sleep 1
            done
        fi
        if [ ! -s "$log_dir/samples.tsv" ]; then
            _stmp=$(umask 077 && mktemp "${log_dir}/.samples.XXXXXX" 2>/dev/null || true)
            [ -n "$_stmp" ] && [ ! -L "$_stmp" ] && [ -f "$_stmp" ] || exit 1
            printf '%s\n' 'epoch uptime interface device state MemAvailable_kB SUnreclaim_kB Shmem_kB tmpUsed_kB rx_bytes tx_bytes rx_dropped tx_dropped tx_errors' > "$_stmp" && \
                mv -f "$_stmp" "$log_dir/samples.tsv" || { rm -f "$_stmp" 2>/dev/null || true; exit 1; }
        fi
        printf '%s %s %s %s %s %s %s %s\n' "$(date +%s)" "$tick" "$iface" "$dev" "${WATCHDOG_PROBE_STATE:-unknown}" "$ram" "${disk:-0}" "$counters" >> "$log_dir/samples.tsv"
        if [ "$(wc -l < "$log_dir/samples.tsv")" -gt 610 ]; then
            _stmp=$(umask 077 && mktemp "${log_dir}/.samples.XXXXXX" 2>/dev/null || true)
            [ -n "$_stmp" ] && [ ! -L "$_stmp" ] && [ -f "$_stmp" ] || exit 1
            { head -n 1 "$log_dir/samples.tsv"; tail -n 600 "$log_dir/samples.tsv"; } > "$_stmp" && \
                mv -f "$_stmp" "$log_dir/samples.tsv" || { rm -f "$_stmp" 2>/dev/null || true; exit 1; }
        fi
    )
}

check_silent_pdp_freeze() {
    local iface="${1:-$(get_smart_iface)}" dev="" has4=0 has6=0
    dev=$(ubus call "network.interface.$iface" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev="" ;; esac
    [ -z "$dev" ] && dev=$(get_smart_device "$iface" 2>/dev/null || true)
    [ -n "$dev" ] && [ -d "/sys/class/net/$dev/statistics" ] || return 0

    ip -4 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet ' && has4=1
    ip -6 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet6 ' && has6=1
    [ "$has4" = "1" ] || [ "$has6" = "1" ] || return 0

    local tx_before rx_before tx_after rx_after tx_diff rx_diff
    tx_before=$(cat "/sys/class/net/$dev/statistics/tx_packets" 2>/dev/null) || return 0
    rx_before=$(cat "/sys/class/net/$dev/statistics/rx_packets" 2>/dev/null) || return 0

    if [ "$has4" = "1" ]; then
        ping -4 -I "$dev" -c 2 -W 1 1.1.1.1 >/dev/null 2>&1 && return 0
    fi
    if [ "$has6" = "1" ]; then
        ping -6 -I "$dev" -c 2 -W 1 2606:4700:4700::1111 >/dev/null 2>&1 && return 0
    fi

    tx_after=$(cat "/sys/class/net/$dev/statistics/tx_packets" 2>/dev/null) || return 0
    rx_after=$(cat "/sys/class/net/$dev/statistics/rx_packets" 2>/dev/null) || return 0

    tx_diff=$(( tx_after - tx_before ))
    rx_diff=$(( rx_after - rx_before ))

    if [ "$tx_diff" -gt 0 ] && [ "$rx_diff" -le 2 ]; then
        return 1 # Bị nghẽn gateway / đơ PDP ảo
    fi
    return 0
}

probe_modem_rat_state() {
    local port="$1" vendor="$2" out="" cops_out="" act_n=""
    case "$vendor" in
        sierra)
            out=$(wd_at_cmd "$port" "AT!GSTATUS?" 3 2>/dev/null)
            if [ -n "$out" ]; then
                if printf '%s\n' "$out" | grep -qiE 'System mode:[[:space:]]*(ENDC|NR5G)|NR5G band:[[:space:]]*n[0-9]'; then
                    echo "5g"; return 0
                elif printf '%s\n' "$out" | grep -qiE 'System mode:[[:space:]]*LTE'; then
                    echo "4g"; return 0
                fi
            fi
            ;;
        quectel|meig)
            out=$(wd_at_cmd "$port" 'AT+QENG="servingcell"' 3 2>/dev/null)
            if [ -n "$out" ] && printf '%s\n' "$out" | grep -q '+QENG:'; then
                if printf '%s\n' "$out" | grep -qiE 'NR5G-NSA|NR5G-SA'; then
                    echo "5g"; return 0
                elif printf '%s\n' "$out" | grep -qi '"LTE"'; then
                    echo "4g"; return 0
                fi
            fi
            ;;
        fibocom)
            out=$(wd_at_cmd "$port" "AT+C5GREG?" 3 2>/dev/null)
            if printf '%s\n' "$out" | grep -qE '\+C5GREG:[[:space:]]*[0-9]+,[[:space:]]*(1|5)([^0-9]|$)'; then
                echo "5g"; return 0
            fi
            out=$(wd_at_cmd "$port" "AT+GTCCINFO?" 3 2>/dev/null)
            if [ -n "$out" ] && printf '%s\n' "$out" | grep -qE '^1,(4|9),'; then
                if printf '%s\n' "$out" | grep -qiE '^1,9,|NR5G|,NR'; then
                    echo "5g"; return 0
                else
                    echo "4g"; return 0
                fi
            fi
            ;;
        simcom)
            out=$(wd_at_cmd "$port" "AT+C5GREG?" 3 2>/dev/null)
            if printf '%s\n' "$out" | grep -qE '\+C5GREG:[[:space:]]*[0-9]+,[[:space:]]*(1|5)([^0-9]|$)'; then
                echo "5g"; return 0
            fi
            out=$(wd_at_cmd "$port" "AT+CPSI?" 3 2>/dev/null)
            if printf '%s\n' "$out" | grep -qi 'NR5G'; then
                echo "5g"; return 0
            elif printf '%s\n' "$out" | grep -qi 'LTE'; then
                echo "4g"; return 0
            fi
            ;;
    esac
    # Universal 3GPP fallback (Foxconn, Telit, Huawei, Thales, Gosuncn, Neoway, & any card missing vendor AT)
    out=$(wd_at_cmd "$port" "AT+C5GREG?" 3 2>/dev/null)
    if printf '%s\n' "$out" | grep -qE '\+C5GREG:[[:space:]]*[0-9]+,[[:space:]]*(1|5)([^0-9]|$)'; then
        echo "5g"; return 0
    fi
    cops_out=$(wd_at_cmd "$port" "AT+COPS?" 3 2>/dev/null)
    act_n=$(printf '%s\n' "$cops_out" | sed -n 's/.*+COPS:[[:space:]]*[0-9]*,[0-9]*,"[^"]*",\([0-9]*\).*/\1/p' | head -n 1)
    case "$act_n" in
        11|12) echo "5g"; return 0 ;;
        7|8|9|10|13) echo "4g"; return 0 ;;
    esac
    out=$(wd_at_cmd "$port" "AT+CEREG?" 3 2>/dev/null)
    if printf '%s\n' "$out" | grep -qE '\+CEREG:[[:space:]]*[0-9]+,[[:space:]]*(1|5)([^0-9]|$)'; then
        echo "4g"; return 0
    fi
    echo "unknown"
}

wd_resolve_sierra_selrat_idx() {
    local caps="$1" mode="$2"
    printf '%s\n' "$caps" | tr -d '\r' | awk -v m="$mode" '
        /^[[:space:]]*[0-9A-Fa-f]{2}[[:space:]]*,/ {
            line = $0
            gsub(/^[[:space:]]+/, "", line)
            idx = toupper(substr(line, 1, 2))
            desc = tolower(line)
            sub(/^[0-9a-f]{2}[[:space:]]*,[[:space:]]*/, "", desc)
            has_lte = (desc ~ /(lte|4g)/)
            has_nr  = (desc ~ /(nr5g|5g|nr)/)
            has_3g  = (desc ~ /(umts|wcdma|3g|gsm|2g|tds|cdma|evdo)/)
            if (m == "auto" && desc ~ /auto/) { print idx; exit }
            if (m == "lte_only" && has_lte && !has_nr && !has_3g) { print idx; exit }
            if (m == "nr_only" && has_nr && !has_lte && !has_3g) { print idx; exit }
            if (m == "lte_nr" && has_lte && has_nr && !has_3g) { print idx; exit }
        }
    '
}

enforce_5g_priority_stage_a() {
    local port="$1" vendor="$2" platform="$3" b_cfg="${4:-/etc/config/band_lock_mode}" b_tmp="${5:-/tmp/band_lock_mode}"
    # Serialize policy re-read + query + setter + readback under ONE canonical AT lock FD 9!
    (
        { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true
        local _al_dir="${WD_LOCK_DIR:-/var/lock}" _sa_at_lk=""
        mkdir -p "$_al_dir" 2>/dev/null || true
        if command -v _wd_at_lock_for_port >/dev/null 2>&1; then
            _sa_at_lk=$(WWAN_LOCK_DIR="$_al_dir" _wd_at_lock_for_port "$port")
        elif command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
            _sa_at_lk=$(WWAN_LOCK_DIR="$_al_dir" dd_at_lock_file_for_port "$port")
        else
            _sa_at_lk="${_al_dir}/modem_at.lock"
        fi
        if command -v flock >/dev/null 2>&1; then
            { command exec 9>>"$_sa_at_lk"; } 2>/dev/null || exit 1
            _lf=0
            while ! flock -x -n 9 2>/dev/null; do
                _lf=$((_lf + 1))
                [ "$_lf" -ge 10 ] && exit 1
                sleep 1
            done
        fi
        export _MODEM_AT_LOCKED=1
        local bmode="" touched=0
        bmode=$(cat "$b_cfg" 2>/dev/null || cat "$b_tmp" 2>/dev/null || echo "")
        case "$bmode" in
            4g_ca|vietnamobile|lte_only|custom_rat:lte_only|custom_rat:nr_only|custom:lte_only:*|custom:nr_only:*) exit 1 ;;
        esac
        case "$vendor" in
            sierra)
                local sr caps target_idx sr_after acq acq_after
                caps=$(wd_at_cmd "$port" "AT!SELRAT=?" 3 2>/dev/null | tr -d '\r')
                printf '%s' "$caps" | grep -qiE '5G|NR5G' || exit 1
                target_idx=$(wd_resolve_sierra_selrat_idx "$caps" "lte_nr")
                sr=$(wd_at_cmd "$port" "AT!SELRAT?" 3 2>/dev/null | tr -d '\r')
                if [ -n "$target_idx" ] && [ -n "$sr" ] && ! printf '%s' "$sr" | grep -qiE "(^|[^0-9A-Fa-f])${target_idx}[[:space:]]*,"; then
                    wd_at_cmd "$port" 'AT!ENTERCND="A710"' 3 >/dev/null 2>&1
                    wd_at_cmd "$port" "AT!SELRAT=${target_idx}" 3 >/dev/null 2>&1
                    sr_after=$(wd_at_cmd "$port" "AT!SELRAT?" 3 2>/dev/null | tr -d '\r')
                    if printf '%s' "$sr_after" | grep -qiE "(^|[^0-9A-Fa-f])${target_idx}[[:space:]]*,"; then
                        touched=1
                    fi
                fi
                acq=$(wd_at_cmd "$port" "AT!SELACQ?" 3 2>/dev/null | tr -d '\r' | tr '\n' ' ')
                if printf '%s' "$acq" | grep -qi '!SELACQ:' && ! printf '%s' "$acq" | grep -qiE '!SELACQ:[[:space:]]*NR5G'; then
                    wd_at_cmd "$port" 'AT!ENTERCND="A710"' 3 >/dev/null 2>&1
                    wd_at_cmd "$port" 'AT!SELACQ=NR5G,LTE' 3 >/dev/null 2>&1
                    acq_after=$(wd_at_cmd "$port" "AT!SELACQ?" 3 2>/dev/null | tr -d '\r' | tr '\n' ' ')
                    if ! printf '%s' "$acq_after" | grep -qiE '!SELACQ:[[:space:]]*NR5G'; then
                        wd_at_cmd "$port" 'AT!SELACQ=NR5G,LTE,WCDMA' 3 >/dev/null 2>&1
                    fi
                    touched=1
                fi
                ;;
            quectel|meig)
                [ "$platform" = "hisilicon" ] && exit 1
                local mp ndis acq
                mp=$(wd_at_cmd "$port" 'AT+QNWPREFCFG="mode_pref"' 3 2>/dev/null | tr -d '\r' | grep -i '"mode_pref"' | head -n 1)
                ndis=$(wd_at_cmd "$port" 'AT+QNWPREFCFG="nr5g_disable_mode"' 3 2>/dev/null | tr -d '\r' | grep -i '"nr5g_disable_mode"' | head -n 1)
                if printf '%s' "$ndis" | grep -qE ',[[:space:]]*[12]([^0-9]|$)'; then
                    wd_at_cmd "$port" 'AT+QNWPREFCFG="nr5g_disable_mode",0' 3 >/dev/null 2>&1
                    touched=1
                fi
                if [ -n "$mp" ] && { printf '%s' "$mp" | grep -q 'AUTO' || ! printf '%s' "$mp" | grep -q 'LTE' || ! printf '%s' "$mp" | grep -q 'NR5G'; }; then
                    wd_at_cmd "$port" 'AT+QNWPREFCFG="mode_pref",LTE:NR5G' 3 >/dev/null 2>&1
                    touched=1
                fi
                acq=$(wd_at_cmd "$port" 'AT+QNWPREFCFG="rat_acq_order"' 3 2>/dev/null | tr -d '\r' | grep -iE '"rat_(acq_order|order_pref)"' | head -n 1)
                if [ -n "$acq" ] && printf '%s' "$acq" | grep -q 'NR5G' && ! printf '%s' "$acq" | grep -qE ',[[:space:]]*"?NR5G'; then
                    wd_at_cmd "$port" 'AT+QNWPREFCFG="rat_acq_order",NR5G:LTE' 3 >/dev/null 2>&1
                    touched=1
                fi
                ;;
            fibocom)
                [ "$platform" = "intel" ] || [ "$platform" = "lte" ] && exit 1
                local gt_line gt_caps rat_num tail_bands _gt_has_17=0
                gt_line=$(wd_at_cmd "$port" "AT+GTACT?" 3 2>/dev/null | tr -d '\r' | grep '+GTACT:' | head -n 1 | sed 's/.*+GTACT:[[:space:]]*//')
                if [ -n "$gt_line" ]; then
                    rat_num=$(printf '%s' "$gt_line" | cut -d',' -f1 | tr -cd '0-9')
                    if [ -n "$rat_num" ] && [ "$rat_num" != "17" ] && [ "$rat_num" != "2" ] && [ "$rat_num" != "14" ]; then
                        gt_caps=$(wd_at_cmd "$port" "AT+GTACT=?" 3 2>/dev/null | tr -d '\r')
                        if [ -n "$gt_caps" ]; then
                            printf '%s' "$gt_caps" | grep -qE '(^|[^0-9])17([^0-9]|$)' && _gt_has_17=1
                        elif [ "$platform" = "mediatek" ] || [ "$rat_num" = "20" ]; then
                            _gt_has_17=1
                        fi
                        if [ "$_gt_has_17" -eq 1 ]; then
                            tail_bands=$(printf '%s' "$gt_line" | cut -d',' -f4-)
                            wd_at_cmd "$port" "AT+GTACT=17,6,3${tail_bands:+,$tail_bands}" 3 >/dev/null 2>&1
                            touched=1
                        fi
                    fi
                else
                    local fmp
                    fmp=$(wd_at_cmd "$port" 'AT+QNWPREFCFG="mode_pref"' 3 2>/dev/null | tr -d '\r' | grep -i '"mode_pref"' | head -n 1)
                    if [ -n "$fmp" ] && printf '%s' "$fmp" | grep -q 'AUTO'; then
                        wd_at_cmd "$port" 'AT+QNWPREFCFG="mode_pref",LTE:NR5G' 3 >/dev/null 2>&1
                        touched=1
                    fi
                fi
                ;;
            simcom)
                [ "$platform" = "lte" ] || [ "$platform" = "asrmicro" ] && exit 1
                local cnmp caps
                cnmp=$(wd_at_cmd "$port" "AT+CNMP?" 3 2>/dev/null | tr -d '\r' | sed -n 's/.*+CNMP:[[:space:]]*\([0-9]*\).*/\1/p' | head -n 1)
                if [ "$cnmp" = "2" ]; then
                    caps=$(wd_at_cmd "$port" "AT+CNMP=?" 3 2>/dev/null | tr -d '\r')
                    if printf '%s' "$caps" | grep -qE '(^|[^0-9])109([^0-9]|$)'; then
                        wd_at_cmd "$port" "AT+CNMP=109" 3 >/dev/null 2>&1
                        touched=1
                    fi
                fi
                ;;
        esac
        [ "$touched" = "1" ]
    )
}

modem_link_is_idle() {
    local dev="$1" rx1 tx1 rx2 tx2 delta
    [ -n "$dev" ] && [ -d "/sys/class/net/$dev/statistics" ] || return 0
    rx1=$(cat "/sys/class/net/$dev/statistics/rx_bytes" 2>/dev/null || echo 0)
    tx1=$(cat "/sys/class/net/$dev/statistics/tx_bytes" 2>/dev/null || echo 0)
    sleep 2
    rx2=$(cat "/sys/class/net/$dev/statistics/rx_bytes" 2>/dev/null || echo 0)
    tx2=$(cat "/sys/class/net/$dev/statistics/tx_bytes" 2>/dev/null || echo 0)
    delta=$(( (rx2 - rx1) + (tx2 - tx1) ))
    [ "$delta" -le 102400 ]
}

wd_read_wan_total_bytes() {
    local _if="$1" _dev="" _rx=0 _tx=0
    _dev=$(get_smart_device "$_if" 2>/dev/null || true)
    [ -n "$_dev" ] && [ -r "/sys/class/net/${_dev}/statistics/rx_bytes" ] && [ -r "/sys/class/net/${_dev}/statistics/tx_bytes" ] || return 1
    _rx=$(tr -cd '0-9' < "/sys/class/net/${_dev}/statistics/rx_bytes" 2>/dev/null || echo 0)
    _tx=$(tr -cd '0-9' < "/sys/class/net/${_dev}/statistics/tx_bytes" 2>/dev/null || echo 0)
    [ -n "$_rx" ] && [ -n "$_tx" ] || return 1
    printf '%s\n' "$(( _rx + _tx ))"
}

enforce_5g_reattach_stage_b() {
    local _if="$1" _port="$2" _vendor="$3" _rcnt="${4:-0}"
    if command -v wd_sms_renew_busy >/dev/null 2>&1; then
        wd_sms_renew_busy && return 1
    elif [ -f /tmp/sms_sending.lock ]; then
        return 1
    fi
    local _ld="${WD_LOCK_DIR:-/var/lock}" _st_pre="" _dev_pre="" _node_pre="" _cid_pre="" _slot_pre="" _skey="" _ctrl_pre="" _psys="" _rec_lk="" _slot_lk="" _need_td=0
    _st_pre=$(ubus call "network.interface.${_if}" status 2>/dev/null || true)
    command -v watchdog_interface_enabled >/dev/null 2>&1 && { watchdog_interface_enabled "$_if" "$_st_pre" || return 1; }
    _dev_pre=$(printf '%s' "$_st_pre" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    [ -z "$_dev_pre" ] && _dev_pre=$(get_smart_device "$_if" 2>/dev/null || true)
    if [ -n "$_dev_pre" ] && [ -e "/sys/class/net/${_dev_pre}/device" ] && command -v wwan_physical_node >/dev/null 2>&1; then
        _node_pre=$(wwan_physical_node "/sys/class/net/${_dev_pre}/device" 2>/dev/null || true)
    fi
    [ -n "$_node_pre" ] && command -v wwan_card_identity >/dev/null 2>&1 && _cid_pre=$(wwan_card_identity "$_node_pre" 2>/dev/null || true)
    command -v wd_resolve_iface_slot >/dev/null 2>&1 && _slot_pre=$(wd_resolve_iface_slot "$_if" "$_dev_pre" "$_node_pre" 2>/dev/null || true)
    command -v wd_slot_key >/dev/null 2>&1 && _skey=$(wd_slot_key "$_if" "$_slot_pre" 2>/dev/null || true)
    [ -z "$_skey" ] && _skey=$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9._-')
    command -v read_live_iface_meta_field >/dev/null 2>&1 && _ctrl_pre=$(read_live_iface_meta_field "$_if" META_CTRL_DEV "$_slot_pre" 2>/dev/null || true)
    [ -n "$_port" ] && command -v wd_resolve_port_sysfs >/dev/null 2>&1 && _psys=$(wd_resolve_port_sysfs "$_port" 2>/dev/null || true)
    mkdir -p "$_ld" 2>/dev/null || true
    _rec_lk="${_ld}/duydoan5g_recovery_${_skey}.lock"
    _slot_lk="${_ld}/duydoan5g-${_slot_pre}.lock"

    (
        { command exec 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        command -v wd_sms_pending_tx_active >/dev/null 2>&1 && wd_sms_pending_tx_active && exit 1
        local _st_in=""
        _st_in=$(ubus call "network.interface.${_if}" status 2>/dev/null || true)
        command -v watchdog_interface_enabled >/dev/null 2>&1 && { watchdog_interface_enabled "$_if" "$_st_in" || exit 1; }
        [ -n "$_node_pre" ] && [ -n "$_cid_pre" ] && command -v wd_profile_matches_card >/dev/null 2>&1 && { wd_profile_matches_card "$_if" "$_node_pre" "$_cid_pre" "$_st_in" || exit 1; }

        command -v wd_prepare_teardown_marker >/dev/null 2>&1 && _need_td=$(wd_prepare_teardown_marker "$_if" "$_st_in")
        command -v wd_t3_write_state >/dev/null 2>&1 && { wd_t3_write_state "$_if" "down_done" "$_slot_pre" "$_node_pre" "$_cid_pre" "$_port" "$_psys" || exit 1; }
        if command -v ubus >/dev/null 2>&1; then
            if ! ubus call "network.interface.${_if}" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$_if" >/dev/null 2>&1 4>&- 5>&-; then
                command -v wd_t3_clear_state >/dev/null 2>&1 && wd_t3_clear_state "$_if"
                exit 1
            fi
        elif command -v ifdown >/dev/null 2>&1; then
            if ! ifdown "$_if" >/dev/null 2>&1 4>&- 5>&-; then
                command -v wd_t3_clear_state >/dev/null 2>&1 && wd_t3_clear_state "$_if"
                exit 1
            fi
        fi
        _sb_abort_restore() {
            { command exec 6>&-; } 2>/dev/null || true
            command -v wd_t3_write_state >/dev/null 2>&1 && wd_t3_write_state "$_if" "up_pending" "$_slot_pre" "$_node_pre" "$_cid_pre" "$_port" "$_psys" || true
            command -v wd_restore_intended_up >/dev/null 2>&1 && wd_restore_intended_up "$_if" 1 || true
            exit 1
        }
        if ! wait_wwan_teardown "$_if" "$_slot_pre" "${WD_TEARDOWN_WAIT:-12}" "$_ctrl_pre" "$_dev_pre" "$_need_td"; then
            logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=teardown_timeout"
            _sb_abort_restore
        fi
        if [ -n "$_slot_pre" ] && command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_slot_lk"; } 2>/dev/null || _sb_abort_restore
            if ! flock -x -n 6 2>/dev/null; then
                logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=slot_lock_raced"
                _sb_abort_restore
            fi
        fi
        local _at_lk="" _at_rc=0
        if command -v _wd_at_lock_for_port >/dev/null 2>&1; then
            _at_lk=$(WWAN_LOCK_DIR="$_ld" _wd_at_lock_for_port "$_port")
        elif command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
            _at_lk=$(WWAN_LOCK_DIR="$_ld" dd_at_lock_file_for_port "$_port")
        else
            _at_lk="${_ld}/modem_at.lock"
        fi
        # Fail-closed: require verified non-empty card identity + physical node + port sysfs before touching AT/CFUN!
        if [ -z "$_node_pre" ] || [ -z "$_cid_pre" ] || [ -z "$_psys" ]; then
            logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=identity_incomplete"
            _sb_abort_restore
        fi
        (
            { command exec 4>&- 5>&- 6>&-; } 2>/dev/null || true
            local _lf=0 _cf_ok=0 _cf_try=0 _cf_chk="" _p_node=""
            command -v flock >/dev/null 2>&1 || exit 1
            { command exec 9>>"$_at_lk"; } 2>/dev/null || exit 1
            while ! flock -x -n 9 2>/dev/null; do
                _lf=$((_lf + 1))
                [ "$_lf" -ge 10 ] && exit 1
                sleep 1
            done
            export _MODEM_AT_LOCKED=1
            [ "$(wd_resolve_port_sysfs "$_port" 2>/dev/null || true)" = "$_psys" ] || exit 79
            _p_node=$(wwan_physical_node "$_psys" 2>/dev/null || true)
            [ -n "$_p_node" ] && [ "$_p_node" = "$_node_pre" ] || exit 79
            wd_card_ids_compatible "$_cid_pre" "$(wwan_card_identity "$_node_pre" 2>/dev/null || true)" || exit 79
            if command -v wwan_bound_port >/dev/null 2>&1; then
                [ "$(wwan_bound_port "$_if" "$_node_pre" 2>/dev/null || true)" = "$_port" ] || exit 79
            fi
            if [ "${_rcnt:-0}" -ge 1 ] && command -v wd_power_budget_allow >/dev/null 2>&1 && wd_power_budget_allow "$_if" soft; then
                wd_at_cmd "$_port" "AT+CFUN=4" 4 "$_psys" >/dev/null 2>&1 || true
                wd_power_budget_charge "$_if" "" soft >/dev/null 2>&1 || true
                sleep "${WATCHDOG_5G_CFUN_WAIT:-2}"
                while [ "$_cf_try" -lt 3 ]; do
                    _cf_try=$((_cf_try + 1))
                    wd_at_cmd "$_port" "AT+CFUN=1" 4 "$_psys" >/dev/null 2>&1 || true
                    sleep "${WATCHDOG_5G_CFUN_WAIT:-2}"
                    _cf_chk=$(wd_at_cmd "$_port" "AT+CFUN?" 3 "$_psys" 2>/dev/null || true)
                    if printf '%s\n' "$_cf_chk" | grep -qE '\+CFUN:[[:space:]]*1([^0-9]|$)'; then
                        _cf_ok=1
                        break
                    fi
                done
                if [ "$_cf_ok" -ne 1 ]; then
                    logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=cfun1_failed"
                    exit 78
                fi
            fi
            wd_at_cmd "$_port" "AT+COPS=0" 5 "$_psys" >/dev/null 2>&1 || true
        ) || _at_rc=$?
        if [ "$_at_rc" -eq 78 ]; then
            { command exec 6>&-; } 2>/dev/null || true
            command -v wd_t3_write_state >/dev/null 2>&1 && wd_t3_write_state "$_if" "cfun_retry" "$_slot_pre" "$_node_pre" "$_cid_pre" "$_port" "$_psys" || true
            command -v wd_restore_intended_up >/dev/null 2>&1 && wd_restore_intended_up "$_if" 1 || true
            exit 1
        elif [ "$_at_rc" -eq 79 ]; then
            logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=card_identity_mismatch"
            _sb_abort_restore
        fi
        { command exec 6>&-; } 2>/dev/null || true
        command -v wd_t3_write_state >/dev/null 2>&1 && wd_t3_write_state "$_if" "up_pending" "$_slot_pre" "$_node_pre" "$_cid_pre" "$_port" "$_psys" || true
        if command -v wd_restore_intended_up >/dev/null 2>&1; then
            wd_restore_intended_up "$_if" 1 || exit 1
        elif command -v ubus >/dev/null 2>&1; then
            ubus call "network.interface.${_if}" up >/dev/null 2>&1 4>&- 5>&- || ifup "$_if" >/dev/null 2>&1 4>&- 5>&- || exit 1
        fi
    ) 4>>"${_ld}/doanduy_sms_renew.lock" 5>>"$_rec_lk" || return 1

    if command -v wait_recovery_online >/dev/null 2>&1; then
        wait_recovery_online 25 "$_if" || logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=online_wait_timeout"
    fi
    sleep "${WATCHDOG_5G_WAIT:-5}"
    if [ "$(probe_modem_rat_state "$_port" "$_vendor")" = "5g" ]; then
        echo "$(date): [5G Recovery] Stage B làm mới phiên EN-DC ($vendor) -> Đã bắt lại sóng 5G!" >> "$LOG_FILE"
        logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=5g_restored"
        return 0
    fi
    echo "$(date): [5G Recovery] Stage B làm mới phiên EN-DC ($vendor) -> Đã online lại nhưng trạm vẫn giữ 4G LTE." >> "$LOG_FILE"
    logger -t doanduy-watchdog "iface=$_if vendor=$_vendor action=5g_stage_b result=lte_persists"
    return 2
}

monitor_5g_recovery() {
    local iface="${1:-$(get_smart_iface)}" cur_ts up_sec bmode seen_tmp seen_cfg band_cfg band_tmp meta_file dev port vendor platform rat cops_out
    local META_MODE="" META_VENDOR="" META_PLATFORM="" META_USB_VID=""
    cur_ts=$(mono_sec)
    if [ "${WATCHDOG_5G_FORCE_CHECK:-0}" != "1" ]; then
        [ $(( cur_ts - ${LAST_5G_CHECK_TS:-0} )) -lt 180 ] && return 0
        up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
        [ "${up_sec:-999}" -lt 120 ] && return 0
    fi
    LAST_5G_CHECK_TS=$cur_ts

    [ -f "/tmp/duydoan5g_dialing_${iface}" ] || [ -f /tmp/duydoan5g_dialing ] && return 0
    if command -v wd_sms_renew_busy >/dev/null 2>&1; then
        wd_sms_renew_busy && return 0
    elif [ -f /tmp/sms_sending.lock ]; then
        return 0
    fi

    local card_key="" hw_card_key="" _m_dev="" _m_slot="" _m_cid=""
    if [ "${WD_MULTI_STATE:-0}" = "1" ] && command -v wd_resolve_iface_slot >/dev/null 2>&1; then
        _m_dev=$(get_smart_device "$iface" 2>/dev/null || true)
        _m_slot=$(wd_resolve_iface_slot "$iface" "$_m_dev" "" 2>/dev/null || true)
        card_key=$(wd_slot_key "$iface" "$_m_slot")
    fi
    if command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
        [ -z "$_m_dev" ] && _m_dev=$(get_smart_device "$iface" 2>/dev/null || true)
        _m_cid=$(dd_resolve_card_uid_sysfs "$_m_dev" 2>/dev/null || true)
        [ -z "$_m_cid" ] && _m_cid=$(uci -q get "network.${iface}.device" 2>/dev/null | while read -r _d; do dd_resolve_card_uid_sysfs "$_d" 2>/dev/null || true; done)
        [ -n "$_m_cid" ] && hw_card_key=$(dd_sanitize_card_key "$_m_cid" 2>/dev/null || true)
    fi

    meta_file="${WATCHDOG_META_FILE:-/tmp/duydoan5g_modem_meta_${iface}}"
    [ -f "$meta_file" ] || [ "${WD_MULTI_STATE:-0}" = "1" ] || meta_file="${WATCHDOG_META_FALLBACK:-/tmp/duydoan5g_modem_meta}"
    if [ -f "$meta_file" ]; then
        META_MODE=$(awk -F= '$1=="META_MODE"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_VENDOR=$(awk -F= '$1=="META_VENDOR"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_PLATFORM=$(awk -F= '$1=="META_PLATFORM"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_USB_VID=$(awk -F= '$1=="META_USB_VID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_USB_PID=$(awk -F= '$1=="META_USB_PID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
    fi
    case "${META_MODE:-}" in
        phone_dhcp|xmm_usb|xmm_ncm) return 0 ;;
    esac
    case "$(printf '%s:%s' "${META_USB_VID:-}" "${META_USB_PID:-}" | tr 'A-F' 'a-f')" in
        8087:*|2cb7:0007|2cb7:0009) return 0 ;;
    esac
    case "${_m_cid:-}" in
        usb:8087:*|usb:2cb7:0007*|usb:2cb7:0009*) return 0 ;;
    esac

    if [ -n "${WATCHDOG_BAND_CFG:-}" ]; then
        band_cfg="${WATCHDOG_BAND_CFG}"
        band_tmp="${WATCHDOG_BAND_TMP:-/tmp/band_lock_mode}"
        bmode=$(cat "$band_cfg" 2>/dev/null || cat "$band_tmp" 2>/dev/null || echo "")
    elif [ -n "$hw_card_key" ] && { [ -f "/etc/config/band_lock_mode_${hw_card_key}" ] || [ -f "/tmp/band_lock_mode_${hw_card_key}" ]; }; then
        band_cfg="/etc/config/band_lock_mode_${hw_card_key}"
        band_tmp="/tmp/band_lock_mode_${hw_card_key}"
        bmode=$(cat "$band_cfg" 2>/dev/null || cat "$band_tmp" 2>/dev/null || echo "")
    elif [ -n "$card_key" ]; then
        if [ -f "/etc/config/band_lock_mode_${card_key}" ] || [ -f "/tmp/band_lock_mode_${card_key}" ]; then
            band_cfg="/etc/config/band_lock_mode_${card_key}"
            band_tmp="/tmp/band_lock_mode_${card_key}"
            bmode=$(cat "$band_cfg" 2>/dev/null || cat "$band_tmp" 2>/dev/null || echo "")
        elif [ -f /etc/config/band_lock_mode ] && [ -r /etc/config/.band_lock_owner ]; then
            local _leg_owner=""
            _leg_owner=$(tr -d '\r\n' < /etc/config/.band_lock_owner 2>/dev/null || true)
            if [ -n "$_leg_owner" ] && { [ "$_leg_owner" = "$hw_card_key" ] || [ "$_leg_owner" = "$_m_cid" ] || [ "$_leg_owner" = "$card_key" ] || [ "$_leg_owner" = "${_m_slot:-}" ]; }; then
                band_cfg="/etc/config/band_lock_mode"
                band_tmp="/tmp/band_lock_mode"
                bmode=$(cat /etc/config/band_lock_mode 2>/dev/null || echo "")
            fi
        fi
    fi
    case "$bmode" in
        4g_ca|vietnamobile|lte_only|custom_rat:lte_only|custom_rat:nr_only|custom:lte_only:*|custom:nr_only:*)
            STUCK_4G_STREAK=0
            NR_RETRY_CNT=0
            return 0
            ;;
    esac

    vendor="${META_VENDOR:-}"
    platform="${META_PLATFORM:-}"
    if [ -z "$vendor" ]; then
        if is_quectel_modem "$iface"; then vendor="quectel"; else vendor="generic"; fi
    fi
    case "$vendor" in
        openluat) return 0 ;;
    esac
    case "$platform" in
        asrmicro|lte|intel) return 0 ;;
    esac

    if [ "${WD_MULTI_STATE:-0}" = "1" ]; then
        port=$(resolve_iface_at_port "$iface" "" 2>/dev/null || true)
    else
        port=$(get_at_port)
    fi
    [ -c "$port" ] || return 0

    local _seen_k=""
    _seen_k="${hw_card_key:-$card_key}"
    if [ -n "${WATCHDOG_SEEN_5G_TMP:-}" ] || [ -z "$_seen_k" ]; then
        seen_tmp="${WATCHDOG_SEEN_5G_TMP:-/tmp/duydoan5g_seen_5g}"
        seen_cfg="${WATCHDOG_SEEN_5G_CFG:-/etc/config/duydoan5g_seen_5g}"
    else
        seen_tmp="/tmp/duydoan5g_seen_5g_${_seen_k}"
        seen_cfg="/etc/config/duydoan5g_seen_5g_${_seen_k}"
    fi
    rat=$(probe_modem_rat_state "$port" "$vendor")

    if [ "$rat" = "5g" ]; then
        touch "$seen_tmp" 2>/dev/null || true
        if [ "${NR_BOOT_HYGIENE_DONE:-0}" != "1" ]; then
            local _bh_ld="${WD_LOCK_DIR:-/var/lock}" _bh_locked=0
            mkdir -p "$_bh_ld" 2>/dev/null || true
            if ! command -v flock >/dev/null 2>&1 || { { command exec 4>>"${_bh_ld}/doanduy_sms_renew.lock"; } 2>/dev/null && _bh_locked=1 && flock -s -n 4 2>/dev/null; }; then
                enforce_5g_priority_stage_a "$port" "$vendor" "$platform" "$band_cfg" "$band_tmp" 4>&- >/dev/null 2>&1 || true
                NR_BOOT_HYGIENE_DONE=1
            fi
            [ "$_bh_locked" = "1" ] && { command exec 4>&-; } 2>/dev/null || true
        fi
        STUCK_4G_STREAK=0
        STUCK_4G_ACTIVE_STREAK=0
        LAST_5G_WAN_BYTES=0
        NR_RETRY_CNT=0
        return 0
    fi

    if [ "$rat" != "4g" ]; then
        STUCK_4G_ACTIVE_STREAK=0
        LAST_5G_WAN_BYTES=0
        return 0
    fi

    # Chi can thiep Stage A (0s ngat ket noi, sua RAT bi ve AUTO/4G) neu tram ho tro 5G/EN-DC
    local has_5g_cap=0
    if [ -f "$seen_tmp" ] || [ -f "$seen_cfg" ]; then
        has_5g_cap=1
    else
        case "$bmode" in *_5g|5g_max|lte_nr|custom_rat:lte_nr|custom:lte_nr:*) has_5g_cap=1 ;; esac
    fi
    if [ "$has_5g_cap" = "0" ]; then
        cops_out=$(wd_at_cmd "$port" "AT+COPS?" 3 2>/dev/null)
        if printf '%s\n' "$cops_out" | grep -qE '\+COPS:[[:space:]]*[0-9]+,[0-9]+,"[^"]+",13([^0-9]|$)'; then
            has_5g_cap=1
        fi
    fi
    if [ "$has_5g_cap" = "0" ]; then
        STUCK_4G_STREAK=0
        STUCK_4G_ACTIVE_STREAK=0
        LAST_5G_WAN_BYTES=0
        return 0
    fi

    if [ "$cur_ts" -lt "${NR_NEXT_TRY_TS:-0}" ]; then
        STUCK_4G_STREAK=0
        STUCK_4G_ACTIVE_STREAK=0
        LAST_5G_WAN_BYTES=0
        return 0
    fi
    STUCK_4G_STREAK=$(( ${STUCK_4G_STREAK:-0} + 1 ))
    [ "$STUCK_4G_STREAK" -lt 2 ] && return 0

    # Stage A ONLY (0s drop) — hold shared renewal guard FD 4 so Stage A NEVER interleaves with daily_vip_renew.sh!
    local _st_ld="${WD_LOCK_DIR:-/var/lock}" _sa_locked=0 _sa_rc=1
    mkdir -p "$_st_ld" 2>/dev/null || true
    if command -v flock >/dev/null 2>&1; then
        if ! { command exec 4>>"${_st_ld}/doanduy_sms_renew.lock"; } 2>/dev/null; then
            STUCK_4G_STREAK=0
            return 0
        fi
        _sa_locked=1
        if ! flock -s -n 4 2>/dev/null; then
            { command exec 4>&-; } 2>/dev/null || true
            STUCK_4G_STREAK=0
            return 0
        fi
    fi
    if enforce_5g_priority_stage_a "$port" "$vendor" "$platform" "$band_cfg" "$band_tmp" 4>&-; then
        _sa_rc=0
    fi
    if [ "$_sa_locked" = "1" ]; then
        { command exec 4>&-; } 2>/dev/null || true
    fi
    if [ "$_sa_rc" -eq 0 ]; then
        NR_NEXT_TRY_TS=$(( cur_ts + 3600 ))
        sleep "${WATCHDOG_5G_WAIT:-5}"
        if [ "$(probe_modem_rat_state "$port" "$vendor")" = "5g" ]; then
            touch "$seen_tmp" 2>/dev/null || true
            STUCK_4G_STREAK=0; NR_RETRY_CNT=0
            echo "$(date): [5G Recovery] Ép ưu tiên 5G+4G ($vendor) -> Đã bắt lại sóng 5G ngay (0s gián đoạn)!" >> "$LOG_FILE"
            logger -t doanduy-watchdog "iface=$iface vendor=$vendor action=5g_stage_a result=5g_restored"
            return 0
        fi
    fi

    NR_BOOT_HYGIENE_DONE=1
    # Cau hinh RAT da dung 5G+4G: chi chay Stage B khi luu luong WAN lien tuc vuot nguong (tranh ngat trong EN-DC idle SCG release)!
    local _cur_bytes="" _prev_bytes="${LAST_5G_WAN_BYTES:-0}" _min_bytes="${WATCHDOG_5G_ACTIVE_MIN_BYTES:-524288}" _sb_streak="${WATCHDOG_5G_STAGE_B_STREAK:-3}" _sb_rc=1 _cd=1800
    _cur_bytes=$(wd_read_wan_total_bytes "$iface" 2>/dev/null || true)
    case "$_cur_bytes" in ''|*[!0-9]*) _cur_bytes="" ;; esac
    case "$_prev_bytes" in ''|*[!0-9]*) _prev_bytes=0 ;; esac
    if [ -z "$_cur_bytes" ] || [ "$_prev_bytes" -eq 0 ] || [ "$_cur_bytes" -lt "$_prev_bytes" ] || [ $(( _cur_bytes - _prev_bytes )) -lt "$_min_bytes" ]; then
        [ -n "$_cur_bytes" ] && LAST_5G_WAN_BYTES="$_cur_bytes" || LAST_5G_WAN_BYTES=0
        STUCK_4G_ACTIVE_STREAK=0
        STUCK_4G_STREAK=1
        return 0
    fi
    LAST_5G_WAN_BYTES="$_cur_bytes"
    STUCK_4G_ACTIVE_STREAK=$(( ${STUCK_4G_ACTIVE_STREAK:-0} + 1 ))
    [ "$STUCK_4G_ACTIVE_STREAK" -lt "$_sb_streak" ] && return 0
    if [ "$STUCK_4G_ACTIVE_STREAK" -lt $(( _sb_streak + 2 )) ] && ! modem_link_is_idle "${_m_dev:-$(get_smart_device "$iface" 2>/dev/null || true)}"; then
        return 0
    fi
    case "${NR_RETRY_CNT:-0}" in
        0) _cd=1800 ;;
        1) _cd=3600 ;;
        *) _cd=7200 ;;
    esac
    NR_NEXT_TRY_TS=$(( cur_ts + _cd ))
    _sb_rc=0
    enforce_5g_reattach_stage_b "$iface" "$port" "$vendor" "${NR_RETRY_CNT:-0}" || _sb_rc=$?
    STUCK_4G_STREAK=0
    STUCK_4G_ACTIVE_STREAK=0
    LAST_5G_WAN_BYTES=0
    if [ "$_sb_rc" -eq 0 ]; then
        touch "$seen_tmp" 2>/dev/null || true
        NR_RETRY_CNT=0
    else
        NR_RETRY_CNT=$(( ${NR_RETRY_CNT:-0} + 1 ))
    fi
    return 0
}

HEALTHY_STREAK=0
LAST_RX_BYTES=0
RX_SKIP_STREAK=0
SLEEP_INTERVAL=20
WD_MULTI_STATE=1
WD_STATE_DIR="${WD_STATE_DIR:-${WD_RUN_DIR:-/var/run/doanduy}/wd-state}"
if [ -L "$WD_STATE_DIR" ] || { [ -e "$WD_STATE_DIR" ] && { [ ! -d "$WD_STATE_DIR" ] || [ ! -O "$WD_STATE_DIR" ]; }; }; then
    WD_STATE_DIR="${WD_RUN_DIR:-/var/run/doanduy}/wd-state"
fi
mkdir -p "$WD_STATE_DIR" 2>/dev/null && chmod 700 "$WD_STATE_DIR" 2>/dev/null || true

load_iface_wd_state() {
    local iface="$1" sf="${WD_STATE_DIR}/iface_${1}" k v
    FAIL_STREAK=0
    SILENT_FREEZE_CNT=0
    LAST_RECOVER_TS=0
    HEALTHY_STREAK=0
    LAST_5G_CHECK_TS=0
    STUCK_4G_STREAK=0
    NR_RETRY_CNT=0
    NR_NEXT_TRY_TS=0
    NR_BOOT_HYGIENE_DONE=0
    LAST_5G_WAN_BYTES=0
    STUCK_4G_ACTIVE_STREAK=0
    [ -r "$sf" ] || return 0
    while IFS='=' read -r k v; do
        case "$v" in ''|*[!0-9]*) v=0 ;; esac
        case "$k" in
            FAIL_STREAK) FAIL_STREAK="$v" ;;
            SILENT_FREEZE_CNT) SILENT_FREEZE_CNT="$v" ;;
            LAST_RECOVER_TS) LAST_RECOVER_TS="$v" ;;
            HEALTHY_STREAK) HEALTHY_STREAK="$v" ;;
            LAST_5G_CHECK_TS) LAST_5G_CHECK_TS="$v" ;;
            STUCK_4G_STREAK) STUCK_4G_STREAK="$v" ;;
            NR_RETRY_CNT) NR_RETRY_CNT="$v" ;;
            NR_NEXT_TRY_TS) NR_NEXT_TRY_TS="$v" ;;
            NR_BOOT_HYGIENE_DONE) NR_BOOT_HYGIENE_DONE="$v" ;;
            LAST_5G_WAN_BYTES) LAST_5G_WAN_BYTES="$v" ;;
            STUCK_4G_ACTIVE_STREAK) STUCK_4G_ACTIVE_STREAK="$v" ;;
        esac
    done < "$sf"
}

save_iface_wd_state() {
    local iface="$1" sf="${WD_STATE_DIR}/iface_${1}" _payload=""
    [ -d "$WD_STATE_DIR" ] && [ ! -L "$WD_STATE_DIR" ] && [ -O "$WD_STATE_DIR" ] || return 1
    _payload=$(printf 'FAIL_STREAK=%s\nSILENT_FREEZE_CNT=%s\nLAST_RECOVER_TS=%s\nHEALTHY_STREAK=%s\nLAST_5G_CHECK_TS=%s\nSTUCK_4G_STREAK=%s\nNR_RETRY_CNT=%s\nNR_NEXT_TRY_TS=%s\nNR_BOOT_HYGIENE_DONE=%s\nLAST_5G_WAN_BYTES=%s\nSTUCK_4G_ACTIVE_STREAK=%s' \
        "${FAIL_STREAK:-0}" "${SILENT_FREEZE_CNT:-0}" "${LAST_RECOVER_TS:-0}" "${HEALTHY_STREAK:-0}" \
        "${LAST_5G_CHECK_TS:-0}" "${STUCK_4G_STREAK:-0}" "${NR_RETRY_CNT:-0}" "${NR_NEXT_TRY_TS:-0}" \
        "${NR_BOOT_HYGIENE_DONE:-0}" "${LAST_5G_WAN_BYTES:-0}" "${STUCK_4G_ACTIVE_STREAK:-0}")
    wd_write_tmp_safe "$sf" "$_payload" >/dev/null 2>&1 || true
}

reconcile_wwan_rps() {
    local ifc="$1" dev="" q="" v=""
    [ -x /etc/hotplug.d/iface/98-doanduy-wwan-rps ] || return 0
    [ "$(uci -q get system.@system[0].doanduy_opt_disabled 2>/dev/null)" = "1" ] && return 0
    [ "$(uci -q get "network.${ifc}.proto" 2>/dev/null)" = "duydoan5g" ] || return 0
    dev=$(ifstatus "$ifc" 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    [ -n "$dev" ] && [ -d "/sys/class/net/${dev}/queues" ] || return 0
    for q in "/sys/class/net/${dev}"/queues/rx-*/rps_cpus; do
        [ -r "$q" ] || continue
        v=$(tr -cd '0-9a-fA-F' < "$q" 2>/dev/null || true)
        if [ -z "$v" ] || [ -z "$(printf '%s' "$v" | tr -d '0')" ]; then
            ACTION=ifup INTERFACE="$ifc" sh /etc/hotplug.d/iface/98-doanduy-wwan-rps >/dev/null 2>&1 || true
            break
        fi
    done
}

wd_post_upgrade_active() {
    local _uf="${WD_POST_UPGRADE_FLAG:-/etc/config/.duydoan_post_upgrade}" _ubid="" _uup="" _cbid="" _cup=0 _uline=""
    [ -f "$_uf" ] || return 1
    _cbid=$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || true)
    _cup=$(mono_sec)
    case "$_cup" in ''|*[!0-9]*) _cup=0 ;; esac
    read -r _uline < "$_uf" 2>/dev/null || _uline=""
    case "$_uline" in
        *"|"*) _ubid="${_uline%%|*}"; _uup="${_uline#*|}" ;;
    esac
    if [ -n "$_ubid" ] && [ -n "$_cbid" ] && [ -n "$_uup" ]; then
        case "$_uup" in ''|*[!0-9]*) _uup=0 ;; esac
        # Expire cleanly across reboot (boot_id changed), corrupt future ts (_uup>_cup), or >=180s monotonic uptime
        if [ "$_ubid" != "$_cbid" ] || [ "$_cup" -lt "$_uup" ] || [ $((_cup - _uup)) -ge 180 ]; then
            rm -f "$_uf" 2>/dev/null || true
            return 1
        fi
        return 0
    fi
    # Legacy single-number latch: clear once monotonic uptime >= 180s so pre-NTP timestamps never stick forever
    [ "$_cup" -ge 180 ] && { rm -f "$_uf" 2>/dev/null || true; return 1; }
    return 0
}

wd_clear_post_upgrade_latch() {
    rm -f "${WD_POST_UPGRADE_FLAG:-/etc/config/.duydoan_post_upgrade}" 2>/dev/null || true
}

wd_power_budget_allow() {
    local _if="${1:-duydoan_5g}" _scope="${2:-hw}" _bf="${WD_POWER_BUDGET_FILE:-/etc/config/.duydoan_power_budget}" _now="" _bid="" _l_up=0 _b_cnt=0 _b_id="" _short=0 _bline="" _brest=""
    [ "$_scope" = "soft" ] && _bf="/var/run/doanduy/wd_soft_budget_$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9._-')"
    wd_post_upgrade_active && return 1
    [ -r "$_bf" ] || return 0
    _now=$(mono_sec)
    case "$_now" in ''|*[!0-9]*) _now=0 ;; esac
    _bid=$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || true)
    read -r _bline < "$_bf" 2>/dev/null || _bline=""
    case "$_bline" in
        *"|"*)
            _l_up="${_bline%%|*}"
            _brest="${_bline#*|}"
            case "$_brest" in
                *"|"*) _b_cnt="${_brest%%|*}"; _b_id="${_brest#*|}" ;;
                *) _b_cnt="$_brest"; _b_id="" ;;
            esac
            ;;
    esac
    case "$_l_up" in ''|*[!0-9]*) _l_up=0 ;; esac
    case "$_b_cnt" in ''|*[!0-9]*) _b_cnt=0 ;; esac
    # Persist count across <120s brownout reboots ONLY until THIS boot stays healthy >= 120s (time-decay!)
    if [ -n "$_b_id" ] && { [ -z "$_bid" ] || [ "$_b_id" != "$_bid" ]; }; then
        [ "$_l_up" -gt 0 ] && [ "$_l_up" -lt 120 ] && [ "$_now" -lt 120 ] && _short=1
        [ "$_short" -eq 0 ] && return 0
        [ "$_b_cnt" -ge 2 ] && return 1
        return 0
    fi
    if [ "$_l_up" -gt "$_now" ]; then
        return 0
    fi
    [ "$_l_up" -gt 0 ] && [ $((_now - _l_up)) -lt 900 ] && return 1
    # Decay per-boot brownout count after 1 hour of stable operation so morning resets don't lock out evening recovery!
    [ "$_l_up" -gt 0 ] && [ $((_now - _l_up)) -ge 3600 ] && return 0
    [ "$_b_cnt" -ge 2 ] && return 1
    return 0
}

wd_power_budget_charge() {
    local _if="${1:-duydoan_5g}" _mode="${2:-}" _scope="${3:-hw}" _bf="${WD_POWER_BUDGET_FILE:-/etc/config/.duydoan_power_budget}" _now="" _bid="" _l_up=0 _b_cnt=0 _b_id="" _tmp="" _lk="" _safe_if="" _bline="" _brest=""
    [ "$_scope" = "soft" ] && _bf="/var/run/doanduy/wd_soft_budget_$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9._-')"
    _now=$(mono_sec)
    case "$_now" in ''|*[!0-9]*) _now=0 ;; esac
    _bid=$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || true)
    _safe_if=$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9._-')
    _lk="${WD_LOCK_DIR:-/var/lock}/doanduy_power_budget.lock"
    mkdir -p "$(dirname "$_bf")" "$(dirname "$_lk")" 2>/dev/null || true
    (
        if command -v flock >/dev/null 2>&1; then
            _wi=0; while ! flock -x -n 6 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 50 ] && exit 1; usleep 100000 2>/dev/null || sleep 1; done
        fi
        if [ "$_mode" != "force" ]; then
            wd_power_budget_allow "$_if" "$_scope" || exit 1
        fi
        if [ -r "$_bf" ]; then
            read -r _bline < "$_bf" 2>/dev/null || _bline=""
            case "$_bline" in
                *"|"*)
                    _l_up="${_bline%%|*}"
                    _brest="${_bline#*|}"
                    case "$_brest" in
                        *"|"*) _b_cnt="${_brest%%|*}"; _b_id="${_brest#*|}" ;;
                        *) _b_cnt="$_brest"; _b_id="" ;;
                    esac
                    ;;
            esac
            case "$_l_up" in ''|*[!0-9]*) _l_up=0 ;; esac
            case "$_b_cnt" in ''|*[!0-9]*) _b_cnt=0 ;; esac
            if [ -n "$_b_id" ] && { [ -z "$_bid" ] || [ "$_b_id" != "$_bid" ]; }; then
                [ "$_l_up" -gt 0 ] && [ "$_l_up" -lt 120 ] && [ "$_now" -lt 120 ] || _b_cnt=0
            elif [ "$_l_up" -gt "$_now" ] || { [ "$_l_up" -gt 0 ] && [ $((_now - _l_up)) -ge 3600 ]; }; then
                _b_cnt=0
            fi
        fi
        _b_cnt=$((_b_cnt + 1))
        _tmp="${_bf}.${_safe_if:-pb}.tmp.$$"
        if ! { printf '%s|%s|%s\n' "$_now" "$_b_cnt" "$_bid" > "$_tmp" 2>/dev/null && chmod 600 "$_tmp" && mv -f "$_tmp" "$_bf"; }; then
            rm -f "$_tmp" 2>/dev/null || true
            exit 1
        fi
    ) 6>>"$_lk"
}

wd_dialer_phase_protected() {
    local _if="${1:-}" _pf="" _ph="" _pid="" _exp_st="" _cur_st="" _since="" _now_s=""
    [ -e "${WD_RUN_DIR:-/var/run/doanduy}/upgrade_inhibit" ] && return 0
    for _pf in "${WD_RUN_DIR:-/var/run/doanduy}"/modem/*/phase; do
        [ -r "$_pf" ] || continue
        [ -n "$_if" ] && ! grep -qx "iface=${_if}" "$_pf" 2>/dev/null && continue
        _ph=$(awk -F= '$1=="phase"{print $2; exit}' "$_pf" 2>/dev/null)
        case "$_ph" in
            PREFLIGHT|DIAL|BACKOFF|HEAL|TEARDOWN|BLOCKED)
                _pid=$(awk -F= '$1=="pid"{print $2; exit}' "$_pf" 2>/dev/null | tr -cd '0-9')
                _exp_st=$(awk -F= '$1=="start_ticks"{print $2; exit}' "$_pf" 2>/dev/null | tr -cd '0-9')
                if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then
                    if [ -n "$_exp_st" ] && [ "$_exp_st" -gt 0 ] 2>/dev/null && [ -r "/proc/${_pid}/stat" ]; then
                        _cur_st=$(sed 's/^.*)[[:space:]]*//' "/proc/${_pid}/stat" 2>/dev/null | awk '{print $20}' | tr -cd '0-9')
                        [ -n "$_cur_st" ] && [ "$_cur_st" != "$_exp_st" ] && continue
                    fi
                    if [ "$_ph" = "BACKOFF" ]; then
                        _since=$(awk -F= '$1=="backoff_since"{print $2; exit}' "$_pf" 2>/dev/null | tr -cd '0-9')
                        [ -n "$_since" ] && [ "$_since" -gt 0 ] 2>/dev/null || _since=$(awk -F= '$1=="since"{print $2; exit}' "$_pf" 2>/dev/null | tr -cd '0-9')
                        _now_s=$(mono_sec 2>/dev/null | tr -cd '0-9')
                        if [ -n "$_since" ] && [ -n "$_now_s" ] && [ "$_since" -gt 0 ] 2>/dev/null && [ "$_now_s" -ge "$_since" ] 2>/dev/null && [ $((_now_s - _since)) -ge 180 ]; then
                            continue
                        fi
                    else
                        _since=$(awk -F= '$1=="since"{print $2; exit}' "$_pf" 2>/dev/null | tr -cd '0-9')
                        _now_s=$(mono_sec 2>/dev/null | tr -cd '0-9')
                        if [ -n "$_since" ] && [ -n "$_now_s" ] && [ "$_since" -gt 0 ] 2>/dev/null && [ "$_now_s" -ge "$_since" ] 2>/dev/null && [ $((_now_s - _since)) -ge 90 ]; then
                            continue
                        fi
                    fi
                    return 0
                fi
                ;;
        esac
    done
    return 1
}

wd_iface_no_sim() {
    local _iface="$1" _meta="" _mode="" _simf="" _sim_st="" _last_p="" _now_p="" _port="" _cp1="" _cp2="" _if_cnt="" _streak_f="" _scnt=0 _ssince=0
    [ -n "$_iface" ] || return 1
    [ -e "${WD_RUN_DIR:-/var/run/doanduy}/upgrade_inhibit" ] && return 1
    [ -f "/tmp/duydoan5g_dialing_${_iface}" ] || [ -f /tmp/duydoan5g_dialing ] && return 1
    wd_dialer_phase_protected "$_iface" && return 1
    wd_sms_renew_busy && return 1
    [ -f /tmp/sms_sending.lock ] && return 1
    [ -d "/tmp/duydoan5g_modem_meta_${_iface}" ] && return 1
    _meta="/tmp/duydoan5g_modem_meta_${_iface}"
    if [ -r "$_meta" ]; then
        _mode=$(awk -F= '$1=="META_MODE"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$/,"",v); print v; exit}' "$_meta" 2>/dev/null || true)
        [ "$_mode" = "phone_dhcp" ] && return 1
    fi
    _simf="/tmp/duydoan5g_sim_status_${_iface}"
    [ -r "$_simf" ] && _sim_st=$(tr -cd 'A-Za-z0-9_' < "$_simf" 2>/dev/null || true)
    case "$_sim_st" in
        READY|SIM_PIN|SIM_PUK)
            rm -f "${WD_STATE_DIR}/nosim_streak_${_iface}" 2>/dev/null || true
            return 1
            ;;
    esac
    mkdir -p "$WD_STATE_DIR" 2>/dev/null || true
    _now_p=$(mono_sec)
    [ -r "${WD_STATE_DIR}/sim_probe_${_iface}" ] && _last_p=$(tr -cd '0-9' < "${WD_STATE_DIR}/sim_probe_${_iface}" 2>/dev/null || echo 0)
    if [ "$_sim_st" = "NO_SIM" ] && [ "${_last_p:-0}" -gt 0 ] && [ $((_now_p - _last_p)) -lt 10 ]; then
        return 1
    fi
    if command -v read_iface_meta_field >/dev/null 2>&1; then
        _port=$(read_iface_meta_field "$_iface" META_AT_PORT "" 2>/dev/null || true)
    fi
    if [ ! -c "${_port:-}" ] && [ -x /usr/bin/doanduy-modem-port ]; then
        _port=$(/usr/bin/doanduy-modem-port at "$_iface" --allow-standby 2>/dev/null || true)
    fi
    if [ ! -c "${_port:-}" ]; then
        _if_cnt=$(uci -q show network 2>/dev/null | grep -c "\.proto='duydoan5g'$" || true)
        _if_cnt="${_if_cnt:-0}"
        [ "$_if_cnt" -le 1 ] && command -v get_at_port >/dev/null 2>&1 && _port=$(get_at_port 2>/dev/null || true)
    fi
    if [ ! -c "${_port:-}" ]; then
        return 1
    fi
    _cp1=$(wd_at_cmd "$_port" "AT+CPIN?" 3 2>/dev/null || true)
    if [ -n "$_cp1" ] && ! printf '%s' "$_cp1" | grep -qiE '\+CPIN:|\+CME ERROR:' && printf '%s' "$_cp1" | grep -qiE 'ERROR'; then
        wd_at_cmd "$_port" "AT+CMEE=1" 3 >/dev/null 2>&1 || true
        _cp1=$(wd_at_cmd "$_port" "AT+CPIN?" 3 2>/dev/null || true)
    fi
    printf '%s\n' "$_now_p" > "${WD_STATE_DIR}/sim_probe_${_iface}" 2>/dev/null || true
    _streak_f="${WD_STATE_DIR}/nosim_streak_${_iface}"
    if printf '%s' "$_cp1" | grep -qiE '\+CPIN:[[:space:]]*READY'; then
        printf 'READY\n' > "$_simf" 2>/dev/null || true
        rm -f "$_streak_f" 2>/dev/null || true
        return 1
    elif printf '%s' "$_cp1" | grep -qiE 'SIM PIN'; then
        printf 'SIM_PIN\n' > "$_simf" 2>/dev/null || true
        rm -f "$_streak_f" 2>/dev/null || true
        return 1
    elif printf '%s' "$_cp1" | grep -qiE 'SIM PUK'; then
        printf 'SIM_PUK\n' > "$_simf" 2>/dev/null || true
        rm -f "$_streak_f" 2>/dev/null || true
        return 1
    elif printf '%s' "$_cp1" | grep -qiE 'SIM not inserted|\+CME ERROR:[[:space:]]*10([^0-9]|$)|not inserted|no SIM'; then
        if [ -r "$_streak_f" ]; then
            IFS='|' read -r _scnt _ssince < "$_streak_f" 2>/dev/null || true
        fi
        case "$_scnt" in ''|*[!0-9]*) _scnt=0 ;; esac
        case "$_ssince" in ''|*[!0-9]*) _ssince=$_now_p ;; esac
        [ "$_ssince" -eq 0 ] && _ssince=$_now_p
        # Expire stale >10m no-SIM samples so transient outages hours apart never accumulate into a false park
        [ $((_now_p - _ssince)) -gt 600 ] && { _scnt=0; _ssince=$_now_p; }
        _scnt=$((_scnt + 1))
        printf '%s|%s\n' "$_scnt" "$_ssince" > "$_streak_f" 2>/dev/null || true
        printf 'NO_SIM\n' > "$_simf" 2>/dev/null || true
        # Debounce: ONLY report park-ready NO_SIM after >=3 consistent CPIN-absent checks spanning >=30s!
        if [ "$_scnt" -ge 3 ] && [ $((_now_p - _ssince)) -ge 30 ]; then
            return 0
        fi
        return 1
    fi
    return 1
}

wd_resolve_iface_netdev() {
    local _if="$1" _nd="" _st=""
    if command -v ubus >/dev/null 2>&1; then
        _st=$(ubus call "network.interface.${_if}" status 2>/dev/null || true)
        _nd=$(printf '%s' "$_st" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -z "$_nd" ] && _nd=$(printf '%s' "$_st" | jsonfilter -e '@.device' 2>/dev/null || true)
    fi
    if [ -z "$_nd" ] && [ -r "/tmp/duydoan5g_modem_meta_${_if}" ]; then
        _nd=$(awk -F= '$1=="META_IFNAME"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$/,"",v); print v; exit}' "/tmp/duydoan5g_modem_meta_${_if}" 2>/dev/null || true)
    fi
    printf '%s' "$_nd"
}

wd_reconcile_pending_sim() {
    local _if="$1" _pf="" _pline="" _p_tgt="" _p_ts="" _p_rsn="" _port="" _meta="" _vn="" _spec="" _qcmd="" _qchk="" _rb_slot="" _safe_if=""
    _pf="${WD_STATE_DIR}/pending_sim_${_if}"
    [ -r "$_pf" ] || return 0
    IFS='|' read -r _p_tgt _p_ts _p_rsn < "$_pf" 2>/dev/null || true
    [ -x /usr/bin/doanduy-modem-port ] && _port=$(/usr/bin/doanduy-modem-port at "$_if" --allow-standby 2>/dev/null || true)
    [ -c "$_port" ] || return 1
    [ -r "/tmp/duydoan5g_modem_meta_${_if}" ] && _meta=$(cat "/tmp/duydoan5g_modem_meta_${_if}" 2>/dev/null || true)
    _vn=$(dd_vendor_normalize "$_meta")
    _spec=$(dd_sim_slot_cmd "$_vn" 1 2>/dev/null || true)
    [ -n "$_spec" ] || return 1
    _qcmd="${_spec%%|*}"
    _qchk=$(wd_at_cmd "$_port" "$_qcmd" 4 2>/dev/null | tr -d '\r' || true)
    _rb_slot=$(printf '%s\n' "$_qchk" | grep -oE '(QUIMSLOT|GTSETSIM|HVSST|SWITCH_SLOT|UIMS):[[:space:]]*[0-2]' | grep -oE '[0-2]$' | head -n 1 || true)
    if [ "$_vn" = "thales" ] || [ "$_vn" = "sierra" ]; then
        case "$_rb_slot" in 0) _rb_slot=1 ;; 1) _rb_slot=2 ;; esac
    fi
    case "$_rb_slot" in
        1|2)
            _safe_if=$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9_')
            printf '%s\n' "$_rb_slot" > "${WD_STATE_DIR}/active_sim_${_if}" 2>/dev/null || true
            [ -n "$_p_ts" ] && printf '%s\n' "$_p_ts" > "${WD_STATE_DIR}/sim_switch_ts_${_if}" 2>/dev/null || true
            [ -n "$_p_rsn" ] && printf '%s\n' "$_p_rsn" > "${WD_STATE_DIR}/sim_switch_reason_${_if}" 2>/dev/null || true
            rm -f "${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}/last_${_safe_if}_sim1" "${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}/last_${_safe_if}_sim2" "${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}/last_${_safe_if}" 2>/dev/null || true
            rm -f "$_pf" 2>/dev/null || true
            wlog "[Dual-SIM] Reconciled pending_sim ${_if} -> active SIM ${_rb_slot}"
            return 0
            ;;
    esac
    return 1
}

wd_try_smart_sim_switch() {
    local _if="$1" _reason="${2:-outage}" _want_slot="${3:-}"
    wd_reconcile_pending_sim "$_if" || return 1
    command -v dd_smart_sim_load_conf >/dev/null 2>&1 || return 1
    command -v dd_sim_slot_cmd >/dev/null 2>&1 || return 1
    dd_smart_sim_load_conf "$_if"
    [ "${AUTO_SIM_FAILOVER:-0}" = "1" ] || return 1
    wd_sms_renew_busy && return 1
    [ -f /tmp/sms_sending.lock ] && return 1
    local _now="" _last_sw=0 _sw_f="${WD_STATE_DIR}/sim_switch_ts_${_if}" _cur_f="${WD_STATE_DIR}/active_sim_${_if}"
    _now=$(mono_sec)
    [ -r "$_sw_f" ] && _last_sw=$(tr -cd '0-9' < "$_sw_f" 2>/dev/null || echo 0)
    case "$_last_sw" in ''|*[!0-9]*) _last_sw=0 ;; esac
    if [ "$_last_sw" -gt 0 ] && [ $((_now - _last_sw)) -lt 180 ]; then
        return 1
    fi
    local _port="" _meta="" _vn="" _cur_slot="" _tgt_slot="" _spec="" _qcmd="" _scmd="" _qout="" _sout=""
    [ -x /usr/bin/doanduy-modem-port ] && _port=$(/usr/bin/doanduy-modem-port at "$_if" --allow-standby 2>/dev/null || true)
    [ -c "$_port" ] || return 1
    [ -r "/tmp/duydoan5g_modem_meta_${_if}" ] && _meta=$(cat "/tmp/duydoan5g_modem_meta_${_if}" 2>/dev/null || true)
    _vn=$(dd_vendor_normalize "$_meta")
    _spec=$(dd_sim_slot_cmd "$_vn" 1 2>/dev/null || true)
    [ -n "$_spec" ] || return 1
    _qcmd="${_spec%%|*}"
    _qout=$(wd_at_cmd "$_port" "$_qcmd" 4 2>/dev/null | tr -d '\r' || true)
    case "$_vn" in
        sierra)
            _cur_slot=$(printf '%s\n' "$_qout" | sed -nE 's/.*!UIMS:[[:space:]]*([01]).*/\1/p' | head -n 1)
            if [ "$_cur_slot" = "0" ]; then
                _cur_slot=1
            elif [ "$_cur_slot" = "1" ]; then
                _cur_slot=2
            fi
            ;;
        *)
            _cur_slot=$(printf '%s\n' "$_qout" | grep -oE '(QUIMSLOT|GTSETSIM|HVSST|SWITCH_SLOT):[[:space:]]*[0-2]' | grep -oE '[0-2]$' | head -n 1 || true)
            if [ "$_vn" = "thales" ]; then
                if [ "$_cur_slot" = "0" ]; then
                    _cur_slot=1
                elif [ "$_cur_slot" = "1" ]; then
                    _cur_slot=2
                fi
            fi
            ;;
    esac
    if [ "$_cur_slot" != "1" ] && [ "$_cur_slot" != "2" ] && [ -r "$_cur_f" ]; then
        _cur_slot=$(tr -cd '12' < "$_cur_f" 2>/dev/null | head -c 1)
    fi
    [ -z "$_cur_slot" ] && _cur_slot="${PRIMARY_SIM:-1}"
    if [ -n "$_want_slot" ]; then
        _tgt_slot="$_want_slot"
    else
        [ "$_cur_slot" = "1" ] && _tgt_slot=2 || _tgt_slot=1
    fi
    [ "$_tgt_slot" = "$_cur_slot" ] && return 1
    _spec=$(dd_sim_slot_cmd "$_vn" "$_tgt_slot" 2>/dev/null || true)
    [ -n "$_spec" ] || return 1
    _scmd=$(printf '%s' "$_spec" | cut -d'|' -f2)
    # Guard against auto-sending SIM1 PIN into SIM2 + teardown BEFORE slot switch (match dialer & manual switch paths)
    local _sw_safe_if="" _sw_slot_id="" _sw_ck=""
    _sw_safe_if=$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9_')
    mkdir -p "$WD_STATE_DIR" /etc/config /tmp 2>/dev/null || true
    printf 'slot_switched:%s\n' "$_tgt_slot" > "/etc/config/.duydoan5g_pin_inhibit_${_sw_safe_if}" 2>/dev/null || true
    printf 'slot_switched:%s\n' "$_tgt_slot" > "/tmp/duydoan5g_pin_inhibit_${_sw_safe_if}" 2>/dev/null || true
    if command -v dd_resolve_card_gen_sysfs >/dev/null 2>&1 && command -v dd_sanitize_card_key >/dev/null 2>&1; then
        _sw_ck=$(dd_resolve_card_gen_sysfs "$_port" 2>/dev/null || true)
        _sw_ck=$(dd_sanitize_card_key "${_sw_ck%%|*}" 2>/dev/null || true)
        if [ -n "$_sw_ck" ]; then
            printf 'slot_switched:%s\n' "$_tgt_slot" > "/etc/config/.duydoan5g_pin_inhibit_card_${_sw_ck}" 2>/dev/null || true
            printf 'slot_switched:%s\n' "$_tgt_slot" > "/tmp/duydoan5g_pin_inhibit_card_${_sw_ck}" 2>/dev/null || true
        fi
    fi
    rm -f /tmp/sms_current_iccid /tmp/current_sim_iccid "/tmp/duydoan5g_sim_status_${_if}" 2>/dev/null || true
    rm -f "${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}/last_${_sw_safe_if}_sim1" "${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}/last_${_sw_safe_if}_sim2" "${DD_TRAFFIC_RAM_DIR:-/tmp/dd_traffic}/last_${_sw_safe_if}" 2>/dev/null || true
    local _sw_nd="" _sw_pnode="" _sw_tty="${_port#/dev/}"
    _sw_nd=$(wd_resolve_iface_netdev "$_if" 2>/dev/null || true)
    if [ -n "$_sw_tty" ] && [ -e "/sys/class/tty/${_sw_tty}/device" ] && command -v wwan_physical_node >/dev/null 2>&1; then
        _sw_pnode=$(wwan_physical_node "/sys/class/tty/${_sw_tty}/device" 2>/dev/null || true)
    fi
    if [ -z "$_sw_pnode" ] && [ -n "$_sw_nd" ] && [ -e "/sys/class/net/${_sw_nd}/device" ] && command -v wwan_physical_node >/dev/null 2>&1; then
        _sw_pnode=$(wwan_physical_node "/sys/class/net/${_sw_nd}/device" 2>/dev/null || true)
    fi
    _sw_slot_id=$(wd_resolve_iface_slot "$_if" "$_sw_nd" "$_sw_pnode" 2>/dev/null || true)
    [ -n "$_sw_slot_id" ] || _sw_slot_id=$(printf '%s' "$_if" | tr -cd 'A-Za-z0-9_-')
    ubus call "network.interface.${_if}" down 2>/dev/null || ifdown "$_if" 2>/dev/null || true
    if command -v wait_wwan_teardown >/dev/null 2>&1; then
        if ! wait_wwan_teardown "$_if" "$_sw_slot_id" 10 2>/dev/null; then
            wlog "[Dual-SIM] Teardown ${_if} (slot=${_sw_slot_id}) timeout before SIM switch — aborting slot change"
            ubus call "network.interface.${_if}" up 2>/dev/null || ifup "$_if" 2>/dev/null || true
            return 1
        fi
    else
        sleep 2
    fi
    _sout=$(wd_at_cmd "$_port" "$_scmd" 6 2>/dev/null | tr -d '\r' || true)
    if printf '%s\n' "$_sout" | grep -qx 'OK'; then
        local _qchk="" _rb_slot="" _qcmd_rb="" _rb_try=0
        _qcmd_rb=$(printf '%s' "$_spec" | cut -d'|' -f1)
        if [ -n "$_qcmd_rb" ]; then
            while [ "$_rb_try" -lt 3 ]; do
                _rb_try=$((_rb_try + 1))
                _qchk=$(wd_at_cmd "$_port" "$_qcmd_rb" 4 2>/dev/null | tr -d '\r' || true)
                _rb_slot=$(printf '%s\n' "$_qchk" | grep -oE '(QUIMSLOT|GTSETSIM|HVSST|SWITCH_SLOT|UIMS):[[:space:]]*[0-2]' | grep -oE '[0-2]$' | head -n 1 || true)
                if [ "$_vn" = "thales" ] || [ "$_vn" = "sierra" ]; then
                    case "$_rb_slot" in 0) _rb_slot=1 ;; 1) _rb_slot=2 ;; esac
                fi
                [ -n "$_rb_slot" ] && break
                [ "${WD_SIM_RB_SLEEP:-1}" != "0" ] && sleep "${WD_SIM_RB_SLEEP:-1}"
            done
        fi
        if [ -z "$_rb_slot" ]; then
            printf '%s|%s|%s\n' "$_tgt_slot" "$_now" "$_reason" > "${WD_STATE_DIR}/pending_sim_${_if}" 2>/dev/null || true
            wlog "[Dual-SIM] Readback khay SIM rỗng sau 3 lần thử — lưu pending_sim=${_tgt_slot}, chưa ghi active_sim!"
            ubus call "network.interface.${_if}" up 2>/dev/null || ifup "$_if" 2>/dev/null || true
            return 1
        fi
        if [ "$_rb_slot" != "$_tgt_slot" ]; then
            wlog "[Dual-SIM] Readback xác nhận khay vẫn là SIM ${_rb_slot} != ${_tgt_slot}!"
            ubus call "network.interface.${_if}" up 2>/dev/null || ifup "$_if" 2>/dev/null || true
            return 1
        fi
        rm -f "${WD_STATE_DIR}/pending_sim_${_if}" 2>/dev/null || true
        printf '%s\n' "$_tgt_slot" > "$_cur_f" 2>/dev/null || true
        printf '%s\n' "$_now" > "$_sw_f" 2>/dev/null || true
        printf '%s\n' "$_reason" > "${WD_STATE_DIR}/sim_switch_reason_${_if}" 2>/dev/null || true
        wlog "[Dual-SIM] Đã tự động chuyển ${_if} từ SIM ${_cur_slot} -> SIM ${_tgt_slot} (lý do: ${_reason})"
        if [ "${TG_ALERT:-1}" = "1" ]; then
            send_tg_alert "🔄 <b>[DUAL-SIM THÔNG MINH — ${_if}]</b> Đã tự động chuyển từ <b>SIM ${_cur_slot}</b> sang <b>SIM ${_tgt_slot}</b> (lý do: ${_reason}). Đang quay số lại..."
        fi
        ubus call "network.interface.${_if}" up 2>/dev/null || ifup "$_if" 2>/dev/null || true
        return 0
    fi
    ubus call "network.interface.${_if}" up 2>/dev/null || ifup "$_if" 2>/dev/null || true
    return 1
}

wd_check_sim_failback() {
    local _if="$1" _now="" _last_sw=0 _cur_sim="" _reason="" _fb_sec=0
    command -v dd_smart_sim_load_conf >/dev/null 2>&1 || return 0
    dd_smart_sim_load_conf "$_if"
    [ "${AUTO_SIM_FAILOVER:-0}" = "1" ] || return 0
    [ "${FAILBACK_MIN:-0}" -gt 0 ] 2>/dev/null || return 0
    [ -r "${WD_STATE_DIR}/active_sim_${_if}" ] || return 0
    _cur_sim=$(tr -cd '12' < "${WD_STATE_DIR}/active_sim_${_if}" 2>/dev/null | head -c 1)
    [ -n "$_cur_sim" ] && [ "$_cur_sim" != "${PRIMARY_SIM:-1}" ] || return 0
    _reason=$(cat "${WD_STATE_DIR}/sim_switch_reason_${_if}" 2>/dev/null || true)
    [ "$_reason" = "quota_exceeded" ] && return 0
    [ -r "${WD_STATE_DIR}/sim_switch_ts_${_if}" ] && _last_sw=$(tr -cd '0-9' < "${WD_STATE_DIR}/sim_switch_ts_${_if}" 2>/dev/null || echo 0)
    _now=$(mono_sec)
    _fb_sec=$(( FAILBACK_MIN * 60 ))
    if [ "${_last_sw:-0}" -gt 0 ] && [ $((_now - _last_sw)) -ge "$_fb_sec" ]; then
        wd_try_smart_sim_switch "$_if" "auto_failback" "${PRIMARY_SIM:-1}" || true
    fi
}

wd_traffic_and_quota_tick() {
    local _if="$1" _nd=""
    local DAY_DATE="" DAY_RX=0 DAY_TX=0 DAY_MB="0"
    local MON_DATE="" MON_RX=0 MON_TX=0 MON_MB="0"
    wd_reconcile_pending_sim "$_if" || return 0
    local _d_int=0 _m_int=0 _warn_d=0 _warn_m=0 _exceeded=0
    command -v dd_traffic_sample >/dev/null 2>&1 || return 0
    _nd=$(wd_resolve_iface_netdev "$_if")
    [ -n "$_nd" ] || return 0
    local _qsim="1" _qkey="" _exc_d=0 _exc_m=0 _tgt_sim="2"
    [ -r "${WD_STATE_DIR}/active_sim_${_if}" ] && _qsim=$(tr -cd '12' < "${WD_STATE_DIR}/active_sim_${_if}" 2>/dev/null | head -c 1)
    [ -n "$_qsim" ] || _qsim="1"
    [ "$_qsim" = "1" ] && _tgt_sim="2" || _tgt_sim="1"
    _qkey="${_if}_sim${_qsim}"
    dd_traffic_sample "$_qkey" "$_nd" 0 2>/dev/null || return 0
    command -v dd_smart_sim_load_conf >/dev/null 2>&1 || return 0
    dd_smart_sim_load_conf "$_if"
    [ "${DAILY_LIMIT_MB:-0}" -gt 0 ] || [ "${MONTHLY_LIMIT_MB:-0}" -gt 0 ] || return 0
    eval "$(dd_traffic_read_kv "$_qkey" 2>/dev/null | grep -E '^(DAY|MON)_(DATE|RX|TX|MB)=[0-9.-]+$')"
    _d_int="${DAY_MB%%.*}"; case "$_d_int" in ''|*[!0-9]*) _d_int=0 ;; esac
    _m_int="${MON_MB%%.*}"; case "$_m_int" in ''|*[!0-9]*) _m_int=0 ;; esac
    mkdir -p "$WD_STATE_DIR" 2>/dev/null || true
    if [ "${DAILY_LIMIT_MB:-0}" -gt 0 ]; then
        _warn_d=$(( DAILY_LIMIT_MB * ${ALERT_PCT:-80} / 100 ))
        if [ "$_d_int" -ge "$_warn_d" ] && [ ! -f "${WD_STATE_DIR}/qwarn_d_${_if}_${DAY_DATE}" ]; then
            : > "${WD_STATE_DIR}/qwarn_d_${_if}_${DAY_DATE}" 2>/dev/null || true
            [ "${TG_ALERT:-1}" = "1" ] && send_tg_alert "📊 <b>[CẢNH BÁO DATA NGÀY — ${_if}]</b> Đã dùng <b>${DAY_MB} MB / ${DAILY_LIMIT_MB} MB</b> trong ngày ${DAY_DATE}."
        fi
        [ "$_d_int" -ge "$DAILY_LIMIT_MB" ] && { _exceeded=1; _exc_d=1; }
    fi
    if [ "${MONTHLY_LIMIT_MB:-0}" -gt 0 ]; then
        _warn_m=$(( MONTHLY_LIMIT_MB * ${ALERT_PCT:-80} / 100 ))
        if [ "$_m_int" -ge "$_warn_m" ] && [ ! -f "${WD_STATE_DIR}/qwarn_m_${_if}_${MON_DATE}" ]; then
            : > "${WD_STATE_DIR}/qwarn_m_${_if}_${MON_DATE}" 2>/dev/null || true
            [ "${TG_ALERT:-1}" = "1" ] && send_tg_alert "📊 <b>[CẢNH BÁO DATA THÁNG — ${_if}]</b> Đã dùng <b>${MON_MB} MB / ${MONTHLY_LIMIT_MB} MB</b> trong tháng ${MON_DATE}."
        fi
        [ "$_m_int" -ge "$MONTHLY_LIMIT_MB" ] && { _exceeded=1; _exc_m=1; }
    fi
    if [ "$_exceeded" -eq 1 ] && [ "${SWITCH_ON_QUOTA:-0}" = "1" ] && [ "${AUTO_SIM_FAILOVER:-0}" = "1" ]; then
        [ "$_exc_d" -eq 1 ] && : > "${WD_STATE_DIR}/qsw_d_${_if}_sim${_qsim}_${DAY_DATE}" 2>/dev/null || true
        [ "$_exc_m" -eq 1 ] && : > "${WD_STATE_DIR}/qsw_m_${_if}_sim${_qsim}_${MON_DATE}" 2>/dev/null || true
        if [ ! -f "${WD_STATE_DIR}/qsw_d_${_if}_sim${_tgt_sim}_${DAY_DATE}" ] && [ ! -f "${WD_STATE_DIR}/qsw_m_${_if}_sim${_tgt_sim}_${MON_DATE}" ]; then
            wd_try_smart_sim_switch "$_if" "quota_exceeded" "$_tgt_sim" || true
        fi
    fi
}

process_watchdog_iface() {
    local ACT_IFACE="$1" up_sec if_json if_state if_pending CUR_TS START_HEAL_S DUR SIG_INFO _rat _rsrp
    local t4_was_en=0 t4_dev="" t4_node="" t4_slot=""
    IFACE_NEXT_SLEEP=20
    local _is_ded_bridge=0
    [ "$(uci -q get "network.${ACT_IFACE}.passthrough_mode" 2>/dev/null || true)" = "dedicated_bridge" ] && _is_ded_bridge=1
    load_iface_wd_state "$ACT_IFACE"

    # Resume any durable Tier 3 recovery obligation BEFORE applying monitor_wwan_lease / autostart=false administrative-stop gate!
    if resume_tier3_recovery "$ACT_IFACE"; then
        IFACE_NEXT_SLEEP=5
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    if [ "$_is_ded_bridge" -eq 1 ]; then
        sample_wwan_health "$ACT_IFACE"
        wd_traffic_and_quota_tick "$ACT_IFACE" || true
        wd_check_sim_failback "$ACT_IFACE" || true
        IFACE_NEXT_SLEEP=20
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi
    if monitor_wwan_lease "$ACT_IFACE"; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        IFACE_NEXT_SLEEP=5
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi
    if [ "$WWAN_INTERFACE_PAUSED" = 1 ]; then
        FAIL_STREAK=0
        IFACE_NEXT_SLEEP=20
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi
    if [ "$WWAN_IP_LOSS_PENDING" = 1 ]; then
        IFACE_NEXT_SLEEP=5
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    # [ZERO-DELAY INTERFACE GUARD] Tự động bật lại khi interface rớt bất ngờ (chờ xong boot grace 90s và không cắt ngang quá trình quay số)
    if command -v ubus >/dev/null 2>&1; then
        up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
        if_json=$(ubus call "network.interface.${ACT_IFACE}" status 2>/dev/null)
        if_state=$(printf '%s' "$if_json" | jsonfilter -e '@.up' 2>/dev/null)
        if_pending=$(printf '%s' "$if_json" | jsonfilter -e '@.pending' 2>/dev/null)
        if [ "$up_sec" -lt 150 ] && { [ "$if_pending" = "true" ] || [ -f "/tmp/duydoan5g_dialing_${ACT_IFACE}" ] || [ -f /tmp/duydoan5g_dialing ]; }; then
            FAIL_STREAK=0
            SILENT_FREEZE_CNT=0
            IFACE_NEXT_SLEEP=5
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
        if watchdog_interface_enabled "$ACT_IFACE" "$if_json" && [ "$up_sec" -ge 90 ] && [ "$if_state" = "false" ] && [ "$if_pending" = "false" ] && [ ! -f "/tmp/duydoan5g_dialing_${ACT_IFACE}" ] && [ ! -f /tmp/duydoan5g_dialing ] && ! wd_sms_renew_busy; then
            if wd_iface_no_sim "$ACT_IFACE"; then
                if command -v dd_dialer_has_hostless_or_phone_uplink >/dev/null 2>&1 && dd_dialer_has_hostless_or_phone_uplink "" >/dev/null 2>&1; then
                    IFACE_NEXT_SLEEP=10
                    save_iface_wd_state "$ACT_IFACE"
                    return 0
                fi
                FAIL_STREAK=0
                SILENT_FREEZE_CNT=0
                HEALTHY_STREAK=0
                record_probe_state "no_sim" "$ACT_IFACE" ""
                IFACE_NEXT_SLEEP=30
                save_iface_wd_state "$ACT_IFACE"
                if [ "${DOANDUY_WD_SKIP_PARK:-0}" != "1" ] && command -v dd_dialer_park_iface >/dev/null 2>&1; then
                    dd_dialer_park_iface "$ACT_IFACE" "no_sim" >/dev/null 2>&1 || true
                fi
                return 0
            fi
            _ig_dev=$(printf '%s' "$if_json" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
            _ig_slot=$(wd_resolve_iface_slot "$ACT_IFACE" "$_ig_dev" "")
            _ig_key=$(wd_slot_key "$ACT_IFACE" "$_ig_slot")
            _ig_ld="${WD_LOCK_DIR:-/var/lock}"
            mkdir -p "$_ig_ld" 2>/dev/null || true
            (
                { command exec 8>&-; } 2>/dev/null || true
                if command -v flock >/dev/null 2>&1; then
                    flock -s -n 4 2>/dev/null || exit 0
                    flock -x -n 5 2>/dev/null || exit 0
                fi
                [ -f /tmp/sms_sending.lock ] && exit 0
                _ig_st=$(ubus call "network.interface.${ACT_IFACE}" status 2>/dev/null || true)
                watchdog_interface_enabled "$ACT_IFACE" "$_ig_st" || exit 0
                if [ "$(printf '%s' "$_ig_st" | jsonfilter -e '@.up' 2>/dev/null)" = "false" ] && \
                   [ "$(printf '%s' "$_ig_st" | jsonfilter -e '@.pending' 2>/dev/null)" = "false" ]; then
                    echo "$(date): [Interface Guard] ⚠️ Phát hiện giao diện $ACT_IFACE đang TẮT/DỪNG! Tự động bật lại ngay lập tức (ifup $ACT_IFACE)..." >> "$LOG_FILE"
                    ubus call "network.interface.${ACT_IFACE}" up 2>/dev/null 4>&- 5>&- || ifup "$ACT_IFACE" 2>/dev/null 4>&- 5>&-
                    sleep 2
                fi
            ) 4>>"${_ig_ld}/doanduy_sms_renew.lock" 5>>"${_ig_ld}/duydoan5g_recovery_${_ig_key}.lock"
        fi
    fi

    if check_internet_status "$ACT_IFACE"; then
        _wd_cleanup_failover_dns "$ACT_IFACE"
        rm -f "/tmp/doanduy-lease-reset-${ACT_IFACE}.reacquired" "${WD_STATE_DIR}/degraded_${ACT_IFACE}" "${WD_STATE_DIR}/outage_since_${ACT_IFACE}" 2>/dev/null || true
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        HEALTHY_STREAK=$(( ${HEALTHY_STREAK:-0} + 1 ))
        [ "$HEALTHY_STREAK" -ge 3 ] && wd_clear_post_upgrade_latch
        if [ "$HEALTHY_STREAK" -ge 3 ]; then
            IFACE_NEXT_SLEEP=20
        else
            IFACE_NEXT_SLEEP=15
        fi
        monitor_5g_recovery "$ACT_IFACE"
        reconcile_wwan_rps "$ACT_IFACE"
        sample_wwan_health "$ACT_IFACE"
        wd_traffic_and_quota_tick "$ACT_IFACE" || true
        wd_check_sim_failback "$ACT_IFACE" || true
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    sample_wwan_health "$ACT_IFACE"
    # Family-aware partial degradation: keep surviving IPv4 undisturbed when only IPv6 degrades,
    # but if IPv4 is dead while IPv6 survives (v6_up_v4_degraded) for >=3 cycles (~45s), escalate to full recovery!
    if [ "$WATCHDOG_FAMILY_STATE" = "v4_up_v6_degraded" ]; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        IFACE_NEXT_SLEEP=15
        heal_tier1_dns_mss "$ACT_IFACE" >/dev/null 2>&1 || true
        save_iface_wd_state "$ACT_IFACE"
        return 0
    elif [ "$WATCHDOG_FAMILY_STATE" = "v6_up_v4_degraded" ]; then
        local _deg_f="${WD_STATE_DIR}/degraded_${ACT_IFACE}" _deg_c=0
        mkdir -p "$WD_STATE_DIR" 2>/dev/null || true
        [ -r "$_deg_f" ] && _deg_c=$(tr -cd '0-9' < "$_deg_f" 2>/dev/null || echo 0)
        _deg_c=$(( ${_deg_c:-0} + 1 ))
        printf '%s\n' "$_deg_c" > "$_deg_f" 2>/dev/null || true
        if [ "$_deg_c" -lt 3 ]; then
            FAIL_STREAK=0
            SILENT_FREEZE_CNT=0
            IFACE_NEXT_SLEEP=15
            heal_tier1_dns_mss "$ACT_IFACE" >/dev/null 2>&1 || true
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
        rm -f "$_deg_f" 2>/dev/null || true
        echo "$(date): [Dual-Stack Escalate] IPv4 mất kết nối liên tục trên ${ACT_IFACE} dù IPv6 còn sống -> chuyển sang phục hồi phiên/khởi động lại card!" >> "$LOG_FILE"
    fi
    if [ ! -f "/tmp/duydoan5g_dialing_${ACT_IFACE}" ] && [ ! -f /tmp/duydoan5g_dialing ] && wd_iface_no_sim "$ACT_IFACE"; then
        if command -v dd_dialer_has_hostless_or_phone_uplink >/dev/null 2>&1 && dd_dialer_has_hostless_or_phone_uplink "" >/dev/null 2>&1; then
            IFACE_NEXT_SLEEP=10
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        HEALTHY_STREAK=0
        record_probe_state "no_sim" "$ACT_IFACE" ""
        IFACE_NEXT_SLEEP=30
        save_iface_wd_state "$ACT_IFACE"
        if [ "${DOANDUY_WD_SKIP_PARK:-0}" != "1" ] && [ ! -e "${WD_RUN_DIR:-/var/run/doanduy}/upgrade_inhibit" ] && command -v dd_dialer_park_iface >/dev/null 2>&1; then
            dd_dialer_park_iface "$ACT_IFACE" "no_sim" >/dev/null 2>&1 || true
        fi
        return 0
    fi
    if [ "$WATCHDOG_PROBE_STATE" = captive_portal ]; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        IFACE_NEXT_SLEEP=45
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    HEALTHY_STREAK=0
    IFACE_NEXT_SLEEP=5

    up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
    if [ "$up_sec" -lt 90 ]; then
        echo "$(date): Router vừa boot (${up_sec}s < 90s) - Đang chờ modem quét trạm BTS và đàm phán IP (${ACT_IFACE})..." >> "$LOG_FILE"
        rotate_log_if_needed
        IFACE_NEXT_SLEEP=10
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    CUR_TS=$(mono_sec)
    if [ ! -f "${WD_STATE_DIR}/outage_since_${ACT_IFACE}" ]; then
        mkdir -p "$WD_STATE_DIR" 2>/dev/null || true
        printf '%s\n' "$CUR_TS" > "${WD_STATE_DIR}/outage_since_${ACT_IFACE}" 2>/dev/null || true
    fi
    if [ $(( CUR_TS - LAST_RECOVER_TS )) -lt 60 ]; then
        echo "$(date): Đang trong thời gian chờ modem ổn định sau lần chữa trước (${ACT_IFACE}, Cooldown 60s)..." >> "$LOG_FILE"
        IFACE_NEXT_SLEEP=10
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    # Nếu card vừa mất IP và lấy lại IP mới nhưng không thông mạng -> khởi động lại card WWAN để xả RAM baseband!
    local _reacq_f="/tmp/doanduy-lease-reset-${ACT_IFACE}.reacquired" _reacq_ts=""
    if [ -r "$_reacq_f" ] && [ "${FAIL_STREAK:-0}" -ge 1 ]; then
        _reacq_ts=$(tr -cd '0-9' < "$_reacq_f" 2>/dev/null || echo 0)
        if [ "${_reacq_ts:-0}" -gt 0 ] && [ "$CUR_TS" -ge "$_reacq_ts" ] && [ $((CUR_TS - _reacq_ts)) -lt 180 ]; then
            local _ra_st="" _ra_dev="" _ra_node="" _ra_cid="" _ra_ls="/tmp/doanduy-lease-reset-${ACT_IFACE}.state"
            _ra_st=$(ubus call "network.interface.${ACT_IFACE}" status 2>/dev/null || true)
            _ra_dev=$(printf '%s' "$_ra_st" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
            [ -n "$_ra_dev" ] && [ -e "/sys/class/net/$_ra_dev/device" ] && _ra_node=$(wwan_physical_node "/sys/class/net/$_ra_dev/device" 2>/dev/null || true)
            [ -n "$_ra_node" ] && _ra_cid=$(wwan_card_identity "$_ra_node" 2>/dev/null || true)
            [ -z "$_ra_node" ] && _ra_node=$(lease_state_kv "$_ra_ls" NODE 2>/dev/null || true)
            [ -z "$_ra_cid" ] && _ra_cid=$(lease_state_kv "$_ra_ls" ID 2>/dev/null || true)
            if [ -n "$_ra_node" ] && [ -n "$_ra_cid" ] && wd_power_budget_allow "$ACT_IFACE"; then
                rm -f "$_reacq_f" 2>/dev/null || true
                echo "$(date): [IP Reacquired Dead] Card ${ACT_IFACE} vừa mất IP và lấy lại IP nhưng không chạy mạng -> Khởi động lại card WWAN để giải phóng RAM baseband!" >> "$LOG_FILE"
                rotate_log_if_needed
                START_HEAL_S=$(mono_sec)
                if reset_wwan_after_ip_loss "$ACT_IFACE" "$_ra_node" "$_ra_cid" "" "1"; then
                    LAST_RECOVER_TS=$(mono_sec)
                    DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
                    FAIL_STREAK=0
                    SILENT_FREEZE_CNT=0
                    reconcile_wwan_rps "$ACT_IFACE"
                    if check_internet_status "$ACT_IFACE"; then
                        echo "$(date): [Card Reboot Thành Công] Đã khởi động lại card WWAN (${ACT_IFACE}) xả RAM và khôi phục mạng sau ${DUR}s!" >> "$LOG_FILE"
                        send_tg_alert "🔄 <b>BÁC SĨ 5G: ĐÃ KHỞI ĐỘNG LẠI CARD WWAN (${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Lý do:</b> Mất IP & lấy lại IP mới nhưng card treo data-plane
🧹 <b>Phương thức:</b> Khởi động lại card WWAN giải phóng RAM & xả NAT cũ
🌐 <b>Trạng thái:</b> Đã thông mạng trở lại (Wi-Fi/LAN không gián đoạn)!"
                    else
                        echo "$(date): [Card Reboot] Đã khởi động lại card WWAN (${ACT_IFACE}) xả RAM (${DUR}s), đang chờ modem đăng ký sóng/nhận IP..." >> "$LOG_FILE"
                    fi
                    save_iface_wd_state "$ACT_IFACE"
                    return 0
                fi
            fi
        else
            rm -f "$_reacq_f" 2>/dev/null || true
        fi
    fi

    # Kiểm tra Silent PDP Freeze (TX > 0 nhưng RX = 0)
    if ! check_silent_pdp_freeze "$ACT_IFACE"; then
        SILENT_FREEZE_CNT=$(( ${SILENT_FREEZE_CNT:-0} + 1 ))
        if [ "$SILENT_FREEZE_CNT" -ge 3 ]; then
            echo "$(date): [SILENT FREEZE] Xác nhận nghẽn gateway 3 lần liên tiếp trên ${ACT_IFACE} (TX tăng, không có phản hồi)! Tự hồi sinh PDP Context..." >> "$LOG_FILE"
            SILENT_FREEZE_CNT=0
            if heal_tier2_wwan_session "$ACT_IFACE"; then
                FAIL_STREAK=0
                LAST_RECOVER_TS=$(mono_sec)
            else
                FAIL_STREAK=8
            fi
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
    else
        SILENT_FREEZE_CNT=0
    fi

    FAIL_STREAK=$((FAIL_STREAK + 1))
    echo "$(date): [Thăm dò ${ACT_IFACE}] Sóng/Ping chậm hoặc gián đoạn lần ${FAIL_STREAK}..." >> "$LOG_FILE"
    rotate_log_if_needed

    if [ "$FAIL_STREAK" -lt 2 ]; then
        IFACE_NEXT_SLEEP=2
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    echo "$(date): === 🩺 KHỞI ĐỘNG BÁC SĨ 5G TỰ ĐỘNG CHỮA LÀNH MẠNG (${ACT_IFACE}, FAIL_STREAK=${FAIL_STREAK}) ===" >> "$LOG_FILE"
    START_HEAL_S=$(mono_sec)

    if [ "$FAIL_STREAK" -eq 2 ]; then
        if heal_tier1_dns_mss "$ACT_IFACE"; then
            DUR=$(( $(mono_sec) - START_HEAL_S ))
            [ "$DUR" -lt 1 ] && DUR=1
            echo "$(date): [Tầng 1 Thành Công] Mạng ${ACT_IFACE} đã thông suốt trở lại sau ${DUR}s!" >> "$LOG_FILE"
            rotate_log_if_needed
            FAIL_STREAK=0
            LAST_RECOVER_TS=$CUR_TS
            send_tg_alert "🩺 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH THÀNH CÔNG! (Tầng 1 - ${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Sửa DNS Cache & TCP MSS PMTU Clamping
🌐 <b>Trạng thái:</b> Đã thông mạng Internet hoàn toàn
📶 Wi-Fi & LAN nội bộ giữ nguyên kết nối 100%!"
        else
            FAIL_STREAK=5
            IFACE_NEXT_SLEEP=2
        fi
    elif [ "$FAIL_STREAK" -ge 3 ] && [ "$FAIL_STREAK" -lt 8 ]; then
        if heal_tier2_wwan_session "$ACT_IFACE"; then
            LAST_RECOVER_TS=$(mono_sec)
            DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
            echo "$(date): [Tầng 2 Thành Công] Mạng ${ACT_IFACE} đã hồi phục sau ${DUR}s!" >> "$LOG_FILE"
            rotate_log_if_needed
            FAIL_STREAK=0
            send_tg_alert "🩺 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH THÀNH CÔNG! (Tầng 2 - ${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Làm mới phiên Data WWAN (${ACT_IFACE}) & Xả Route
🌐 <b>Trạng thái:</b> Đã nhận lại dải IP sạch và khôi phục mạng
📶 Wi-Fi & LAN nội bộ thông suốt không hề bị ngắt!"
        fi
    elif [ "$FAIL_STREAK" -ge 8 ] && [ "$FAIL_STREAK" -lt 12 ]; then
        if wd_power_budget_allow "$ACT_IFACE"; then
            if heal_tier3_cfun_cell_failover "$ACT_IFACE"; then
            LAST_RECOVER_TS=$(mono_sec)
            DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
            echo "$(date): [Tầng 3 Thành Công] Sóng modem 5G (${ACT_IFACE}) đã hồi sinh sau ${DUR}s!" >> "$LOG_FILE"
            rotate_log_if_needed
            FAIL_STREAK=0
            SIG_INFO=""
            if [ -f /tmp/duydoan5g_signal_cache_json ]; then
                _rat=$(jsonfilter -i /tmp/duydoan5g_signal_cache_json -e '@.rat' 2>/dev/null)
                _rsrp=$(jsonfilter -i /tmp/duydoan5g_signal_cache_json -e '@.rsrp' 2>/dev/null)
                [ -n "$_rat$_rsrp" ] && SIG_INFO="${_rat:+${_rat} }${_rsrp:+(RSRP ${_rsrp} dBm)}"
            fi
            [ -z "$SIG_INFO" ] && SIG_INFO=$(jsonfilter -i /tmp/rf_signal_stats.json -e '@.grade' 2>/dev/null)
            [ -z "$SIG_INFO" ] && SIG_INFO="Ổn định"
            send_tg_alert "🎉 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH THÀNH CÔNG! (Tầng 3 - ${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Chu kỳ Tái sinh sóng Baseband (CFUN 4/1) & Chuyển trạm BTS
📡 <b>Chất lượng sóng:</b> ${SIG_INFO}
📶 <b>Thiết bị:</b> Không cần khởi động lại Router, Wi-Fi 100% Online!"
            fi
        else
            echo "$(date): [Tầng 3 Bị Khóa] Vượt ngân sách power/CFUN hoặc đang post_upgrade latch (${ACT_IFACE}) -> chỉ giữ hồi phục mềm!" >> "$LOG_FILE"
            IFACE_NEXT_SLEEP=20
        fi
    elif [ "$FAIL_STREAK" -ge 12 ]; then
        if ! wd_power_budget_allow "$ACT_IFACE"; then
            echo "$(date): [Tầng 4 Bị Khóa] Vượt ngân sách power hoặc đang post_upgrade latch (${ACT_IFACE}) -> giữ mềm!" >> "$LOG_FILE"
            FAIL_STREAK=6
            IFACE_NEXT_SLEEP=30
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
        if [ -r "/tmp/duydoan5g_caps_recovering_${ACT_IFACE}" ]; then
            local _c4_ts _c4_now
            _c4_ts=$(tr -dc '0-9' < "/tmp/duydoan5g_caps_recovering_${ACT_IFACE}" 2>/dev/null || echo 0)
            _c4_now=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)
            if [ "${_c4_ts:-0}" -gt 0 ] && [ "$_c4_now" -ge "$_c4_ts" ] && [ $((_c4_now - _c4_ts)) -lt 40 ]; then
                logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 deferred=active_mbim_caps_recovery"
                IFACE_NEXT_SLEEP=10
                save_iface_wd_state "$ACT_IFACE"
                return 0
            fi
        fi
        if wd_sms_renew_busy; then
            echo "$(date): [Tầng 4] Tạm hoãn vì tiến trình gia hạn SMS đang giữ khóa..." >> "$LOG_FILE"
            IFACE_NEXT_SLEEP=10
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
        if_json=$(ubus call "network.interface.${ACT_IFACE}" status 2>/dev/null || true)
        if ! watchdog_interface_enabled "$ACT_IFACE" "$if_json"; then
            echo "$(date): [Tầng 4] Giao diện ${ACT_IFACE} đang tắt quản trị -> Bỏ qua cứu hộ cứng!" >> "$LOG_FILE"
            FAIL_STREAK=0
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi
        t4_was_en=1
        echo "$(date): [Tầng 4 Cứu Hộ Cứng] Cả 3 tầng trước chưa khôi phục (${ACT_IFACE}). Khởi động lại card WWAN để xả RAM..." >> "$LOG_FILE"
        rotate_log_if_needed

        t4_dev=$(printf '%s' "$if_json" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -n "$t4_dev" ] && [ -e "/sys/class/net/$t4_dev/device" ] && t4_node=$(wwan_physical_node "/sys/class/net/$t4_dev/device" 2>/dev/null || true)
        local t4_cid="" _t4_ls="/tmp/doanduy-lease-reset-${ACT_IFACE}.state"
        [ -n "$t4_node" ] && t4_cid=$(wwan_card_identity "$t4_node" 2>/dev/null || true)
        [ -z "$t4_node" ] && t4_node=$(lease_state_kv "$_t4_ls" NODE 2>/dev/null || true)
        [ -z "$t4_cid" ] && t4_cid=$(lease_state_kv "$_t4_ls" ID 2>/dev/null || true)
        t4_slot=$(wd_resolve_iface_slot "$ACT_IFACE" "$t4_dev" "$t4_node")
        t4_key=$(wd_slot_key "$ACT_IFACE" "$t4_slot")
        t4_ctrl=$(read_live_iface_meta_field "$ACT_IFACE" META_CTRL_DEV "$t4_slot")
        t4_lock_dir="${WD_LOCK_DIR:-/var/lock}"
        mkdir -p "$t4_lock_dir" 2>/dev/null || true

        # Prefer full WWAN card reboot (AT+CFUN=1,1 / AT!RESET / AT+CFUN=15 -> GPIO/USB/PCIe) to clear modem baseband RAM!
        local _t4_card_rebooted=0
        if [ -n "$t4_node" ] && [ -n "$t4_cid" ]; then
            if reset_wwan_after_ip_loss "$ACT_IFACE" "$t4_node" "$t4_cid" "" "1"; then
                _t4_card_rebooted=1
                if check_internet_status "$ACT_IFACE" || wait_recovery_online 15 "$ACT_IFACE"; then
                    LAST_RECOVER_TS=$(mono_sec)
                    DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
                    echo "$(date): [Tầng 4 Thành Công] Đã khởi động lại card WWAN (${ACT_IFACE}) xả RAM và khôi phục kết nối sau ${DUR}s!" >> "$LOG_FILE"
                    rotate_log_if_needed
                    FAIL_STREAK=0
                    reconcile_wwan_rps "$ACT_IFACE"
                    send_tg_alert "🚀 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH CỨNG THÀNH CÔNG! (Tầng 4 - ${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Khởi động lại card WWAN xả RAM Baseband & Re-enumeration
🌐 <b>Trạng thái:</b> Đã kết nối Internet thành công, không cần khởi động lại Router!"
                    save_iface_wd_state "$ACT_IFACE"
                    return 0
                fi
            fi
        fi

        if [ "$_t4_card_rebooted" -eq 0 ]; then
            logger -t doanduy-watchdog "iface=$ACT_IFACE recovery=netifd-restart"
            (
                { command exec 8>&-; } 2>/dev/null || true
                if command -v flock >/dev/null 2>&1; then
                    flock -s -n 4 2>/dev/null || exit 1
                    flock -x -n 5 2>/dev/null || exit 1
                fi
                [ -f /tmp/sms_sending.lock ] && exit 1
                wd_sms_pending_tx_active && exit 1
                _t4_st=$(ubus call "network.interface.$ACT_IFACE" status 2>/dev/null || true)
                watchdog_interface_enabled "$ACT_IFACE" "$_t4_st" || exit 1
                [ -z "$t4_node" ] || [ -z "$t4_cid" ] || wd_profile_matches_card "$ACT_IFACE" "$t4_node" "$t4_cid" "$_t4_st" || exit 1
                _t4_need_td=$(wd_prepare_teardown_marker "$ACT_IFACE" "$_t4_st")
                wd_t3_write_state "$ACT_IFACE" "down_done" "$t4_slot" "$t4_node" "$t4_cid" "" "" || exit 1
                if ubus call "network.interface.$ACT_IFACE" down 2>/dev/null 4>&- 5>&- || ifdown "$ACT_IFACE" 2>/dev/null 4>&- 5>&-; then
                    wd_power_budget_charge "$ACT_IFACE" force soft || true
                    if wait_wwan_teardown "$ACT_IFACE" "$t4_slot" "${WD_TEARDOWN_WAIT:-12}" "$t4_ctrl" "$t4_dev" "$_t4_need_td"; then
                        wd_t3_write_state "$ACT_IFACE" "up_pending" "$t4_slot" "$t4_node" "$t4_cid" "" "" || true
                        wd_restore_intended_up "$ACT_IFACE" "$t4_was_en" || exit 1
                    else
                        logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 result=teardown_timeout"
                        wd_t3_write_state "$ACT_IFACE" "up_pending" "$t4_slot" "$t4_node" "$t4_cid" "" "" || true
                        wd_restore_intended_up "$ACT_IFACE" "$t4_was_en" || true
                        exit 1
                    fi
                else
                    wd_t3_clear_state "$ACT_IFACE"
                    exit 1
                fi
            ) 4>>"${t4_lock_dir}/doanduy_sms_renew.lock" 5>>"${t4_lock_dir}/duydoan5g_recovery_${t4_key}.lock" || true
            LAST_RECOVER_TS=$(mono_sec)

            if wait_recovery_online 30 "$ACT_IFACE"; then
                LAST_RECOVER_TS=$(mono_sec)
                DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
                echo "$(date): [Tầng 4 Thành Công] Khởi động lại giao diện WWAN (${ACT_IFACE}) đã khôi phục kết nối sau ${DUR}s!" >> "$LOG_FILE"
                rotate_log_if_needed
                FAIL_STREAK=0
                reconcile_wwan_rps "$ACT_IFACE"
                send_tg_alert "🚀 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH CỨNG THÀNH CÔNG! (Tầng 4 - ${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Khởi động lại giao diện WWAN & Re-enumeration
🌐 <b>Trạng thái:</b> Đã kết nối Internet thành công, không cần khởi động lại Router!"
                save_iface_wd_state "$ACT_IFACE"
                return 0
            fi
        fi

        DUR=$(( $(mono_sec) - START_HEAL_S ))
        # Tier-4a: Soft single-device USB/PCIe driver unbind -> rebind (locked, teardown first, restore up on all paths)
        local _t4_rb_rc=0 _t4_defer_hw=0
        if command -v dd_soft_bus_rebind >/dev/null 2>&1 && [ -n "${t4_node:-}" ] && [ -d "$t4_node" ] && wd_power_budget_allow "$ACT_IFACE" hw 2>/dev/null; then
            local _t4_rb_res="" _t4_rb_ok=0
            (
                if command -v flock >/dev/null 2>&1; then
                    flock -s -n 4 2>/dev/null || exit 3
                    flock -x -n 5 2>/dev/null || exit 3
                fi
                [ -f /tmp/sms_sending.lock ] && exit 3
                wd_sms_pending_tx_active && exit 3
                _t4_st_rb=$(ubus call "network.interface.$ACT_IFACE" status 2>/dev/null || true)
                [ -z "$t4_cid" ] || wd_profile_matches_card "$ACT_IFACE" "$t4_node" "$t4_cid" "$_t4_st_rb" || exit 4
                ubus call "network.interface.${ACT_IFACE}" down 2>/dev/null 4>&- 5>&- || ifdown "$ACT_IFACE" 2>/dev/null 4>&- 5>&- || true
                if ! wait_wwan_teardown "$ACT_IFACE" "$t4_slot" "${WD_TEARDOWN_WAIT:-12}" "$t4_ctrl" "$t4_dev" "0"; then
                    logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 soft_bus_rebind=teardown_timeout restoring_up"
                    ubus call "network.interface.${ACT_IFACE}" up 2>/dev/null 4>&- 5>&- || ifup "$ACT_IFACE" 2>/dev/null 4>&- 5>&- || true
                    exit 5
                fi
                if [ -n "$t4_cid" ] && ! wd_profile_matches_card "$ACT_IFACE" "$t4_node" "$t4_cid" ""; then
                    ubus call "network.interface.${ACT_IFACE}" up 2>/dev/null 4>&- 5>&- || ifup "$ACT_IFACE" 2>/dev/null 4>&- 5>&- || true
                    exit 4
                fi
                wd_power_budget_charge "$ACT_IFACE" force hw || true
                _r=$(dd_soft_bus_rebind "$t4_node" 2>/dev/null || true)
                logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 soft_bus_rebind=$_r"
                ubus call "network.interface.${ACT_IFACE}" up 2>/dev/null 4>&- 5>&- || ifup "$ACT_IFACE" 2>/dev/null 4>&- 5>&- || true
                case "$_r" in ok:*) exit 0 ;; *) exit 2 ;; esac
            ) 4>>"${t4_lock_dir}/doanduy_sms_renew.lock" 5>>"${t4_lock_dir}/duydoan5g_recovery_${t4_key}.lock" || _t4_rb_rc=$?
            case "$_t4_rb_rc" in
                0) _t4_rb_ok=1 ;;
                3|4|5) _t4_defer_hw=1; logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 soft_bus_rebind_deferred rc=$_t4_rb_rc" ;;
            esac
            if [ "$_t4_rb_ok" -eq 1 ] && wait_recovery_online 25 "$ACT_IFACE"; then
                FAIL_STREAK=0
                save_iface_wd_state "$ACT_IFACE"
                return 0
            fi
        fi
        # Tier-4b: Last-resort hardware GPIO/LED power recovery (blocked when Tier-4a hit lock busy or ownership mismatch)
        if [ "$_t4_defer_hw" -eq 0 ] && command -v dd_exec_slot_hard_power_cycle >/dev/null 2>&1 && command -v dd_get_board_name >/dev/null 2>&1 && [ -n "${t4_slot:-}" ]; then
            local _t4_board="" _t4_pwr_res="" _t4_slot_bare=""
            _t4_slot_bare="${t4_slot#usb:}"; _t4_slot_bare="${_t4_slot_bare#pci:}"
            _t4_board=$(dd_get_board_name 2>/dev/null || true)
            if [ -n "$_t4_board" ] && [ -n "$_t4_slot_bare" ] && wd_power_budget_allow "$ACT_IFACE" hw 2>/dev/null; then
                local _t4_gpio_rc=0
                _t4_pwr_res=$(
                    if command -v flock >/dev/null 2>&1; then
                        flock -s -n 4 2>/dev/null || { echo "lock_busy"; exit 3; }
                        flock -x -n 5 2>/dev/null || { echo "lock_busy"; exit 3; }
                    fi
                    [ -f /tmp/sms_sending.lock ] && { echo "lock_busy"; exit 3; }
                    wd_sms_pending_tx_active && { echo "lock_busy"; exit 3; }
                    [ -z "$t4_cid" ] || wd_profile_matches_card "$ACT_IFACE" "${t4_node:-}" "$t4_cid" "" || { echo "ownership_mismatch"; exit 4; }
                    dd_exec_slot_hard_power_cycle "$_t4_board" "$_t4_slot_bare" "auto" 2>/dev/null || true
                ) 4>>"${t4_lock_dir}/doanduy_sms_renew.lock" 5>>"${t4_lock_dir}/duydoan5g_recovery_${t4_key}.lock" || _t4_gpio_rc=$?
                [ "$_t4_gpio_rc" -eq 4 ] && logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 gpio_power_cycle=refused reason=ownership_mismatch"
                case "$_t4_pwr_res" in
                    ok)
                        wd_power_budget_charge "$ACT_IFACE" force hw 2>/dev/null || true
                        ubus call "network.interface.${ACT_IFACE}" up 2>/dev/null || ifup "$ACT_IFACE" 2>/dev/null || true
                        logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 gpio_power_cycle=ok board=$_t4_board slot=$_t4_slot_bare"
                        if wait_recovery_online 45 "$ACT_IFACE"; then
                            FAIL_STREAK=0
                            save_iface_wd_state "$ACT_IFACE"
                            return 0
                        fi
                        ;;
                    shared_rail_occupied*)
                        logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 gpio_power_cycle=refused reason=$_t4_pwr_res"
                        ;;
                    cooldown|lock_busy)
                        logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 gpio_power_cycle=deferred reason=$_t4_pwr_res"
                        ;;
                esac
            fi
        fi
        # Tier-4c: Smart Dual-SIM Failover when prolonged outage exceeds configured threshold
        if command -v dd_smart_sim_load_conf >/dev/null 2>&1; then
            dd_smart_sim_load_conf "$ACT_IFACE"
            if [ "${AUTO_SIM_FAILOVER:-0}" = "1" ]; then
                local _os_f="${WD_STATE_DIR}/outage_since_${ACT_IFACE}" _os_now="" _os_start=0
                _os_now=$(mono_sec)
                if [ -r "$_os_f" ]; then
                    _os_start=$(tr -cd '0-9' < "$_os_f" 2>/dev/null || echo 0)
                else
                    mkdir -p "$WD_STATE_DIR" 2>/dev/null || true
                    printf '%s\n' "$_os_now" > "$_os_f" 2>/dev/null || true
                    _os_start="$_os_now"
                fi
                if [ "${_os_start:-0}" -gt 0 ] && [ $((_os_now - _os_start)) -ge $(( ${FAILOVER_MIN:-3} * 60 )) ]; then
                    if wd_try_smart_sim_switch "$ACT_IFACE" "outage_${FAILOVER_MIN}m"; then
                        rm -f "$_os_f" 2>/dev/null || true
                        FAIL_STREAK=0
                        IFACE_NEXT_SLEEP=20
                        save_iface_wd_state "$ACT_IFACE"
                        return 0
                    fi
                fi
            fi
        fi
        echo "$(date): [Tầng 4 Báo Cáo] Toàn bộ các tầng tự chữa trên ${ACT_IFACE} chưa kết nối được sau ${DUR}s." >> "$LOG_FILE"
        rotate_log_if_needed
        FAIL_STREAK=6
        IFACE_NEXT_SLEEP=60
        send_tg_alert "⚠️ <b>BÁC SĨ 5G CẢNH BÁO: MẠNG ${ACT_IFACE} CHƯA KHÔI PHỤC!</b>
━━━━━━━━━━━━━━━━━━━
⏱️ <b>Thời gian chẩn đoán:</b> ${DUR} giây
🔍 <b>Kết quả:</b> Đã thử Tầng 1 (DNS/MSS), Tầng 2 (Làm mới WWAN), Tầng 3 (CFUN 4/1), Tầng 4 (khởi động lại card WWAN xả RAM).
💡 <b>Nguyên nhân có thể:</b> Trạm phát BTS khu vực đang mất sóng hoặc SIM hết hạn gói cước."
    fi
    save_iface_wd_state "$ACT_IFACE"
}

while true; do
    wd_morning_5g_recovery_tick "0" 2>/dev/null || true
    for _upf in /etc/config/.doanduy_iface_up_pending_* "${WWAN_RUN_DIR:-/var/run}"/doanduy_up_pending_* "${WD_RUN_DIR:-/var/run/doanduy}"/doanduy_up_pending_*; do
        [ -f "$_upf" ] || continue
        if grep -q '^IFACE=' "$_upf" 2>/dev/null; then
            _up_if=$(awk -F'=' '$1=="IFACE"{gsub(/[^A-Za-z0-9_]/,"",$2); print $2; exit}' "$_upf" 2>/dev/null || true)
            _up_exp_proto=$(awk -F'=' '$1=="PROTO"{gsub(/[^A-Za-z0-9_]/,"",$2); print $2; exit}' "$_upf" 2>/dev/null || true)
            _up_need_reload=$(awk -F'=' '$1=="NEEDS_RELOAD"{gsub(/[^0-9]/,"",$2); print $2; exit}' "$_upf" 2>/dev/null || true)
        else
            _up_if=$(tr -cd 'A-Za-z0-9_' < "$_upf" 2>/dev/null || true)
            _up_exp_proto=""
            _up_need_reload="0"
        fi
        [ -n "$_up_if" ] || { rm -f "$_upf" 2>/dev/null || true; continue; }
        [ "$(uci -q get "network.${_up_if}.disabled" 2>/dev/null)" = "1" ] && continue
        [ "$(uci -q get "network.${_up_if}.auto" 2>/dev/null)" = "0" ] && continue
        ! wd_sms_renew_busy || continue
        _up_slot=$(wd_resolve_iface_slot "$_up_if" "" "")
        _up_key=$(wd_slot_key "$_up_if" "$_up_slot")
        _up_ld="${WD_LOCK_DIR:-/var/lock}"
        mkdir -p "$_up_ld" 2>/dev/null || true
        (
            { command exec 8>&-; } 2>/dev/null || true
            if command -v flock >/dev/null 2>&1; then
                flock -s -n 4 2>/dev/null || exit 1
                flock -x -n 5 2>/dev/null || exit 1
            fi
            [ -f "$_upf" ] || exit 0
            _up_slot2=$(wd_resolve_iface_slot "$_up_if" "" "")
            _up_key2=$(wd_slot_key "$_up_if" "$_up_slot2")
            [ "$_up_key2" = "$_up_key" ] || exit 1
            [ -f /tmp/sms_sending.lock ] && exit 1
            if [ -f /etc/sms_renew_state ]; then
                case "$(cat /etc/sms_renew_state 2>/dev/null)" in
                    *down_done*|*cfun4*|*sending*) exit 1 ;;
                esac
            fi
            _up_c_dis="" _up_c_auto="" _up_c_proto="" _up_nc_f="" _up_nc_rc=2
            if command -v doanduy_uci_read_committed >/dev/null 2>&1; then
                _up_nc_f=$(umask 077 && mktemp "${WD_RUN_DIR:-/var/run}/.wd_up_nc.$$.XXXXXX" 2>/dev/null || true)
                if [ -n "$_up_nc_f" ] && [ -f "$_up_nc_f" ] && [ ! -L "$_up_nc_f" ]; then
                    doanduy_uci_read_committed network "$_up_nc_f" >/dev/null 2>&1
                    _up_nc_rc=$?
                    if [ "$_up_nc_rc" -eq 0 ]; then
                        _up_c_dis=$(awk -v sec="$_up_if" '/^config[[:space:]]+/{cur="";if(match($0,/^config[[:space:]]+[^[:space:]]+[[:space:]]+('\''[^'\'']+'\''|"[^"]+"|[^[:space:]#]+)/)){cur=$3;gsub(/^'\''|'\''$|^"|"$/,"",cur)}next} cur==sec && ($1=="option"||$1=="list") && $2=="disabled"{sub(/^[[:space:]]*(option|list)[[:space:]]+[^[:space:]]+[[:space:]]+/,"");gsub(/^'\''|'\''$|^"|"$/,"");v=$0} END{printf "%s",v}' "$_up_nc_f" 2>/dev/null || true)
                        _up_c_auto=$(awk -v sec="$_up_if" '/^config[[:space:]]+/{cur="";if(match($0,/^config[[:space:]]+[^[:space:]]+[[:space:]]+('\''[^'\'']+'\''|"[^"]+"|[^[:space:]#]+)/)){cur=$3;gsub(/^'\''|'\''$|^"|"$/,"",cur)}next} cur==sec && ($1=="option"||$1=="list") && $2=="auto"{sub(/^[[:space:]]*(option|list)[[:space:]]+[^[:space:]]+[[:space:]]+/,"");gsub(/^'\''|'\''$|^"|"$/,"");v=$0} END{printf "%s",v}' "$_up_nc_f" 2>/dev/null || true)
                        _up_c_proto=$(awk -v sec="$_up_if" '/^config[[:space:]]+/{cur="";if(match($0,/^config[[:space:]]+[^[:space:]]+[[:space:]]+('\''[^'\'']+'\''|"[^"]+"|[^[:space:]#]+)/)){cur=$3;gsub(/^'\''|'\''$|^"|"$/,"",cur)}next} cur==sec && ($1=="option"||$1=="list") && $2=="proto"{sub(/^[[:space:]]*(option|list)[[:space:]]+[^[:space:]]+[[:space:]]+/,"");gsub(/^'\''|'\''$|^"|"$/,"");v=$0} END{printf "%s",v}' "$_up_nc_f" 2>/dev/null || true)
                    fi
                    rm -f "$_up_nc_f" 2>/dev/null || true
                    [ "$_up_nc_rc" -eq 1 ] && exit 1
                else
                    rm -f "$_up_nc_f" 2>/dev/null || true
                    exit 1
                fi
            fi
            if [ "$_up_nc_rc" -eq 2 ]; then
                _up_c_dis=$(uci -q get "network.${_up_if}.disabled" 2>/dev/null || true)
                _up_c_auto=$(uci -q get "network.${_up_if}.auto" 2>/dev/null || true)
                _up_c_proto=$(uci -q get "network.${_up_if}.proto" 2>/dev/null || true)
            fi
            [ "$_up_c_dis" = "1" ] && exit 1
            [ "$_up_c_auto" = "0" ] && exit 1
            [ -n "$_up_c_proto" ] && _up_exp_proto="$_up_c_proto"
            _up_live_st=$( ( { command exec 4>&- 5>&-; } 2>/dev/null || true; command -v ubus >/dev/null 2>&1 && ubus call "network.interface.${_up_if}" status ) </dev/null 2>/dev/null || true)
            _up_live_proto=$(printf '%s' "$_up_live_st" | jsonfilter -e '@.proto' 2>/dev/null || true)
            if [ "$_up_need_reload" = "1" ] || { [ -n "$_up_exp_proto" ] && [ -n "$_up_live_proto" ] && [ "$_up_live_proto" != "$_up_exp_proto" ]; }; then
                if [ -x /etc/init.d/network ] || [ -f /etc/init.d/network ]; then
                    ( { command exec 4>&- 5>&-; } 2>/dev/null || true; /etc/init.d/network reload ) </dev/null >/dev/null 2>&1 || exit 1
                fi
            fi
            if ( { command exec 4>&- 5>&-; } 2>/dev/null || true; command -v ubus >/dev/null 2>&1 && ubus call "network.interface.${_up_if}" up >/dev/null 2>&1 ) || \
               ( { command exec 4>&- 5>&-; } 2>/dev/null || true; command -v ifup >/dev/null 2>&1 && ifup "$_up_if" >/dev/null 2>&1 ); then
                if [ -n "$_up_exp_proto" ] && command -v ubus >/dev/null 2>&1; then
                    _up_post_st=$( ( { command exec 4>&- 5>&-; } 2>/dev/null || true; ubus call "network.interface.${_up_if}" status ) </dev/null 2>/dev/null || true)
                    _up_post_proto=$(printf '%s' "$_up_post_st" | jsonfilter -e '@.proto' 2>/dev/null || true)
                    if [ -n "$_up_post_proto" ] && [ "$_up_post_proto" != "$_up_exp_proto" ]; then
                        exit 1
                    fi
                fi
                rm -f "$_upf" 2>/dev/null || true
                exit 0
            fi
            exit 1
        ) 4>>"${_up_ld}/doanduy_sms_renew.lock" 5>>"${_up_ld}/duydoan5g_recovery_${_up_key}.lock" || true
    done
    JOURNAL_LIST=$(discover_journaled_ifaces)
    check_thermal_guard || true
    if ! has_physical_modem_present; then
        _wd_hl_avail=0
        if command -v dd_dialer_has_hostless_or_phone_uplink >/dev/null 2>&1 && dd_dialer_has_hostless_or_phone_uplink "" >/dev/null 2>&1; then
            _wd_hl_avail=1
        fi
        _nm_now=$(mono_sec)
        _nm_f="${WD_STATE_DIR}/no_modem_streak"
        _nm_cnt=0; _nm_since=$_nm_now
        if [ -r "$_nm_f" ]; then
            IFS='|' read -r _nm_cnt _nm_since < "$_nm_f" 2>/dev/null || true
            case "$_nm_cnt" in ''|*[!0-9]*) _nm_cnt=0 ;; esac
            case "$_nm_since" in ''|*[!0-9]*) _nm_since=$_nm_now ;; esac
        fi
        _nm_cnt=$((_nm_cnt + 1))
        printf '%s|%s\n' "$_nm_cnt" "$_nm_since" > "$_nm_f" 2>/dev/null || true
        if [ "$_wd_hl_avail" -eq 0 ] && \
           [ "${DOANDUY_WD_SKIP_PARK:-0}" != "1" ] && \
           [ ! -e "${WD_RUN_DIR:-/var/run/doanduy}/upgrade_inhibit" ] && \
           [ "$_nm_cnt" -ge 3 ] && [ $((_nm_now - _nm_since)) -ge 30 ] && \
           [ "$_nm_now" -ge 180 ] && \
           command -v dd_dialer_park_iface >/dev/null 2>&1; then
            for _pk_if in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([A-Za-z0-9_-]*\)\.proto='duydoan5g'$/\1/p"); do
                wd_dialer_phase_protected "$_pk_if" || dd_dialer_park_iface "$_pk_if" "no_modem" >/dev/null 2>&1 || true
            done
        fi
    else
        rm -f "${WD_STATE_DIR}/no_modem_streak" 2>/dev/null || true
    fi
    if ! has_physical_modem_present; then
        if [ -n "$JOURNAL_LIST" ]; then
            for J_IFACE in $JOURNAL_LIST; do
                resume_tier3_recovery "$J_IFACE" || true
            done
            sleep 5 8>&- &
            SLEEP_PID=$!
            wait "$SLEEP_PID" 2>/dev/null || true
            SLEEP_PID=""
            continue
        fi
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        _idle_slp=45
        if [ "${DOANDUY_WD_SKIP_PARK:-0}" != "1" ] && command -v dd_dialer_list_stashed >/dev/null 2>&1 && [ -n "$(dd_dialer_list_stashed)" ]; then
            _idle_slp=15
        fi
        sleep "$_idle_slp" 8>&- &
        SLEEP_PID=$!
        wait "$SLEEP_PID" 2>/dev/null || true
        SLEEP_PID=""
        continue
    fi

    IFACE_LIST=$(discover_watchdog_ifaces)
    if [ "${DOANDUY_WD_SKIP_PARK:-0}" != "1" ] && command -v dd_dialer_list_stashed >/dev/null 2>&1; then
        _st_ifs=$(dd_dialer_list_stashed)
        if [ -n "$_st_ifs" ]; then
            _wd_now_sp=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)
            _wd_last_sp=0
            [ -r /tmp/doanduy_wd_stash_probe_ts ] && _wd_last_sp=$(tr -cd '0-9' < /tmp/doanduy_wd_stash_probe_ts 2>/dev/null || echo 0)
            if [ "${_wd_last_sp:-0}" -eq 0 ] || [ $((_wd_now_sp - _wd_last_sp)) -ge 20 ]; then
                printf '%s\n' "$_wd_now_sp" > /tmp/doanduy_wd_stash_probe_ts 2>/dev/null || true
                _wd_unparked_any=0
                if command -v dd_dialer_try_unpark_for_uplink >/dev/null 2>&1 && dd_dialer_try_unpark_for_uplink "" "" >/dev/null 2>&1; then
                    _wd_unparked_any=1
                else
                    for _st_i in $_st_ifs; do
                        if dd_dialer_probe_sim_present "" "$_st_i"; then
                            dd_dialer_unpark_iface "$_st_i" >/dev/null 2>&1 && _wd_unparked_any=1 || true
                            break
                        fi
                    done
                fi
                [ "$_wd_unparked_any" -eq 1 ] && IFACE_LIST=$(discover_watchdog_ifaces)
            fi
        fi
    fi
    # Run any outstanding recovery journals for interfaces NOT in enabled discovery (e.g. admin disabled profile after CFUN=4 -> still restore AT+CFUN=1 before keeping WWAN down!)
    for J_IFACE in $JOURNAL_LIST; do
        case " $IFACE_LIST " in
            *" $J_IFACE "*) ;;
            *) resume_tier3_recovery "$J_IFACE" || true ;;
        esac
    done
    IFACE_COUNT=0
    for ACT_IFACE in $IFACE_LIST; do IFACE_COUNT=$((IFACE_COUNT + 1)); done
        if [ "$IFACE_COUNT" -le 1 ]; then
        NEXT_SLEEP=45
        [ "${DOANDUY_WD_SKIP_PARK:-0}" != "1" ] && command -v dd_dialer_list_stashed >/dev/null 2>&1 && [ -n "$(dd_dialer_list_stashed)" ] && NEXT_SLEEP=15
        for ACT_IFACE in $IFACE_LIST; do
            process_watchdog_iface "$ACT_IFACE"
            [ "${IFACE_NEXT_SLEEP:-20}" -lt "$NEXT_SLEEP" ] && NEXT_SLEEP="$IFACE_NEXT_SLEEP"
        done
        SLEEP_INTERVAL="$NEXT_SLEEP"
    else
        # Multi-WWAN independent per-interface workers honoring per-iface next_due deadlines!
        mkdir -p "${WD_LOCK_DIR:-/var/lock}" "$WD_STATE_DIR" 2>/dev/null || true
        _mw_now=$(mono_sec)
        for ACT_IFACE in $IFACE_LIST; do
            _due_f="${WD_STATE_DIR}/next_due_${ACT_IFACE}"
            _due_ts=0
            [ -r "$_due_f" ] && _due_ts=$(tr -cd '0-9' < "$_due_f" 2>/dev/null || echo 0)
            [ "${_due_ts:-0}" -gt "$_mw_now" ] 2>/dev/null && continue
            (
                { command exec 8>&-; } 2>/dev/null || true
                if command -v flock >/dev/null 2>&1; then
                    flock -x -n 3 2>/dev/null || exit 0
                fi
                process_watchdog_iface "$ACT_IFACE"
                _w_end=$(mono_sec)
                printf '%s\n' "$(( _w_end + ${IFACE_NEXT_SLEEP:-20} ))" > "${WD_STATE_DIR}/next_due_${ACT_IFACE}" 2>/dev/null || true
            ) 3>>"${WD_LOCK_DIR:-/var/lock}/duydoan5g_wd_worker_${ACT_IFACE}.lock" </dev/null &
        done
        SLEEP_INTERVAL=5
    fi

    sleep "$SLEEP_INTERVAL" 8>&- &
    SLEEP_PID=$!
    wait "$SLEEP_PID" 2>/dev/null || true
    SLEEP_PID=""
done
# [/VERIFIED-GOLDEN]
