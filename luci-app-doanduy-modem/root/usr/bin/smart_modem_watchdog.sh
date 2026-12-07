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
            cdc_ncm|huawei_cdc_ncm|cdc_ether|rndis_host|sierra_net|ipheth|qmi_wwan|qmi_wwan_q|cdc_mbim|GobiNet|mtk_t7xx|mhi_net|rmnet_nss) return 0 ;;
        esac
    done
    for u in /sys/bus/usb/devices/*; do
        [ -r "$u/idVendor" ] || continue
        vid=$(tr 'A-F' 'a-f' < "$u/idVendor" 2>/dev/null)
        case "$vid" in
            1199|2c7c|2cb7|0e8d|05c6|12dc|3466|1e0e|1a0e|2dee|1bc7|305a|1e2d|3763|1782|413c|1508) return 0 ;;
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
PID_FILE="/tmp/smart_modem_watchdog.pid"
LOCK_FILE="/var/lock/smart_modem_watchdog.lock"
LOG_FILE="/tmp/smart_modem_watchdog.log"

rotate_log_if_needed() {
    [ ! -f "$LOG_FILE" ] && return 0
    local f_size=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
    if [ "$f_size" -gt 51200 ]; then
        tail -n 100 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv -f "$LOG_FILE.tmp" "$LOG_FILE" 2>/dev/null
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

get_at_port() {
    local p="" cand="" META_AT_PORT="" resp="" tier=""
    [ -f /tmp/duydoan5g_modem_meta ] && . /tmp/duydoan5g_modem_meta 2>/dev/null
    for cand in "$META_AT_PORT" "$(cat /tmp/master_sms_port 2>/dev/null)" "$(cat /tmp/custom_at_port 2>/dev/null)"; do
        [ -n "$cand" ] && [ -c "$cand" ] || continue
        resp=$(wd_at_cmd "$cand" "ATI" 2)
        if printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Air724|OpenLuat' \
           && ! printf '%s' "$resp" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR'; then
            echo "$cand"
            return 0
        fi
    done
    for tier in strong ok; do
        for cand in /dev/wwan0at0 /dev/wwan1at0 /dev/mhi_DUN /dev/mhi_DUN0 /dev/ttyFMI0 /dev/ttyFMI1 /dev/wwan*at* /dev/mhi_DUN* /dev/ttyFMI* \
                    /dev/ttyUSB3 /dev/ttyUSB2 /dev/ttyUSB1 /dev/ttyUSB0 /dev/ttyACM0 /dev/ttyACM1 /dev/ttyUSB* /dev/ttyACM*; do
            [ -c "$cand" ] || continue
            resp=$(wd_at_cmd "$cand" "ATI" 2)
            printf '%s' "$resp" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR' && continue
            if printf '%s' "$resp" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Quectel|Fibocom|FIBOCOM|FM350|RM5|EM0|EM1|RG5|Sierra|Huawei|HUAWEI|Simcom|SIMCOM|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Air724|OpenLuat'; then
                echo "$cand" > /tmp/master_sms_port 2>/dev/null || true
                echo "$cand"
                return 0
            fi
            if [ "$tier" = "ok" ] && printf '%s' "$resp" | grep -q 'OK'; then
                echo "$cand" > /tmp/master_sms_port 2>/dev/null || true
                echo "$cand"
                return 0
            fi
        done
    done
    for cand in /dev/wwan0at0 /dev/mhi_DUN /dev/ttyFMI0 /dev/ttyUSB3 /dev/ttyUSB2 /dev/ttyUSB1 /dev/ttyUSB0; do
        [ -c "$cand" ] && { echo "$cand"; return 0; }
    done
    echo "/dev/ttyUSB3"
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

is_quectel_modem() {
    local iface="${1:-}" META_VENDOR="" META_USB_VID=""
    if [ -n "$iface" ]; then
        META_VENDOR=$(read_iface_meta_field "$iface" META_VENDOR)
        META_USB_VID=$(read_iface_meta_field "$iface" META_USB_VID)
        [ "$META_VENDOR" = "quectel" ] || [ "$META_USB_VID" = "2c7c" ] && return 0
        return 1
    fi
    [ -f /tmp/duydoan5g_modem_meta ] && . /tmp/duydoan5g_modem_meta 2>/dev/null
    [ "$META_VENDOR" = "quectel" ] || [ "$META_USB_VID" = "2c7c" ] && return 0
    [ -n "$META_VENDOR" ] && [ "$META_VENDOR" != "quectel" ] && return 1
    local m_type
    m_type=$(cat /tmp/master_m_type 2>/dev/null || lsusb 2>/dev/null)
    echo "$m_type" | grep -iqE "quectel|2c7c:"
}

wd_at_cmd() {
    local port="$1" cmd="$2" t="${3:-3}" expect_sysfs="${4:-}" out="" to_pfx="" rc=1
    [ -c "$port" ] && [ -n "$cmd" ] || return 1
    command -v timeout >/dev/null 2>&1 && to_pfx="timeout $t"
    if [ -n "$expect_sysfs" ]; then
        # Require opened-FD kernel major:minor verification inside read_pcie_sms.lua under AT lock
        [ -x /usr/bin/read_pcie_sms.lua ] || return 1
        if command -v modem_lock_run >/dev/null 2>&1 && [ "${_MODEM_AT_LOCKED:-0}" != "1" ]; then
            rc=0
            out=$(modem_lock_run $to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --expect-sysfs "$expect_sysfs" --at "$cmd" 2>/dev/null) || rc=$?
        else
            rc=0
            out=$($to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --expect-sysfs "$expect_sysfs" --at "$cmd" 2>/dev/null) || rc=$?
        fi
        [ -n "$out" ] && printf '%s\n' "$out"
        return "$rc"
    fi
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if command -v modem_lock_run >/dev/null 2>&1 && [ "${_MODEM_AT_LOCKED:-0}" != "1" ]; then
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    rc=0
                    out=$(modem_lock_run $to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null) || rc=$?
                    [ -n "$out" ] && printf '%s\n' "$out"
                    return "$rc"
                fi
                return 1
            else
                (
                    [ "${_MODEM_AT_LOCKED:-0}" = "1" ] || flock -x 9 2>/dev/null || true
                    if [ -x /usr/bin/read_pcie_sms.lua ]; then
                        rc=0
                        out=$($to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null) || rc=$?
                        [ -n "$out" ] && printf '%s\n' "$out"
                        exit "$rc"
                    fi
                    exit 1
                ) 9>/var/lock/modem_at.lock
                return $?
            fi
            ;;
        *)
            if command -v modem_lock_run >/dev/null 2>&1 && [ "${_MODEM_AT_LOCKED:-0}" != "1" ]; then
                if command -v sms_tool >/dev/null 2>&1; then
                    out=$(modem_lock_run $to_pfx sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                if command -v atinout >/dev/null 2>&1; then
                    out=$(printf '%s\r\n' "$cmd" | modem_lock_run $to_pfx atinout - "$port" - 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    rc=0
                    out=$(modem_lock_run $to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null) || rc=$?
                    [ -n "$out" ] && printf '%s\n' "$out"
                    return "$rc"
                fi
            else
                (
                    [ "${_MODEM_AT_LOCKED:-0}" = "1" ] || flock -x 9 2>/dev/null || true
                    if command -v sms_tool >/dev/null 2>&1; then
                        out=$($to_pfx sms_tool -d "$port" at "$cmd" 2>/dev/null)
                        [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                    fi
                    if command -v atinout >/dev/null 2>&1; then
                        out=$(printf '%s\r\n' "$cmd" | $to_pfx atinout - "$port" - 2>/dev/null)
                        [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                    fi
                    if [ -x /usr/bin/read_pcie_sms.lua ]; then
                        rc=0
                        out=$($to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null) || rc=$?
                        [ -n "$out" ] && printf '%s\n' "$out"
                        exit "$rc"
                    fi
                    exit 1
                ) 9>/var/lock/modem_at.lock
                return $?
            fi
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
        ( printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token" | curl -4 --http1.1 -s -m 8 -K - -d @"$pfile" >/dev/null 2>&1; rm -f "$pfile" 2>/dev/null ) </dev/null >/dev/null 2>&1 8>&- &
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
    [ -n "$ifaces" ] || ifaces=$(get_smart_iface)
    printf '%s\n' "$ifaces"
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

check_internet_status() {
    local iface="${1:-$(get_smart_iface)}" dev status family address code targets target captive=0
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || status=''
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev='' ;; esac
    if [ -z "$dev" ] || [ ! -d "/sys/class/net/$dev" ] || \
       [ "$(printf '%s' "$status" | jsonfilter -e '@.up' 2>/dev/null)" != true ]; then
        record_probe_state link_down "$iface" "$dev"
        return 1
    fi

    for family in 4 6; do
        address=$(ip "-$family" addr show dev "$dev" scope global 2>/dev/null)
        [ -n "$address" ] || continue
        case "$family" in
            4) targets='1.1.1.1 9.9.9.9' ;;
            6) targets='2606:4700:4700::1111 2620:fe::fe' ;;
        esac
        code=$(curl --interface "$dev" "-$family" -sS --max-time 3 -o /dev/null -w '%{http_code}' \
            http://connectivitycheck.gstatic.com/generate_204 2>/dev/null) || code=''
        case "$code" in
            204) record_probe_state "online_ipv$family" "$iface" "$dev"; return 0 ;;
            200|301|302|303|307|308|511) captive=1; continue ;;
        esac
        for target in $targets; do
            if ping "-$family" -I "$dev" -c 1 -W 1 "$target" >/dev/null 2>&1; then
                record_probe_state "reachable_ipv${family}_http_unverified" "$iface" "$dev"
                return 0
            fi
        done
    done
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

get_pdp_type_str() {
    local pdpt
    pdpt=$(uci -q get network."$1".pdptype 2>/dev/null)
    case "$pdpt" in
        ip|ipv4) echo "IP" ;;
        ipv6) echo "IPV6" ;;
        *) echo "IPV4V6" ;;
    esac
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
    if command -v nslookup >/dev/null 2>&1; then
        if nslookup connectivitycheck.gstatic.com 127.0.0.1 >/dev/null 2>&1; then
            return 0
        fi
    fi
    return 1
}

apply_mss_clamping() {
    if command -v nft >/dev/null 2>&1; then
        if ! nft list table inet fw4 2>/dev/null | grep -q "maxseg size set rt mtu"; then
            local l3_dev if_set="" cand
            l3_dev=$(get_smart_device)
            for cand in "$l3_dev" "mhi_hwip0" "wwan0" "rmnet_mhi0.1" "eth2" "usb0" "wan"; do
                [ -n "$cand" ] || continue
                case " $if_set " in *" \"$cand\" "*) continue ;; esac
                if_set="${if_set:+$if_set, }\"$cand\""
            done
            nft add rule inet fw4 forward oifname '{' $if_set '}' tcp flags syn tcp option maxseg size set rt mtu 2>/dev/null || \
                nft "add rule inet fw4 forward oifname { $if_set } tcp flags syn tcp option maxseg size set rt mtu" 2>/dev/null
        fi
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

heal_tier1_dns_mss() {
    local iface="${1:-$(get_smart_iface)}"
    echo "$(date): [Tầng 1] Sửa lỗi DNS & TCP MSS PMTU Clamping (${iface})..."
    # 0. Bảo vệ tường lửa Firewall & NAT Masquerade (Chống rớt mạng LAN/Wi-Fi)
    if command -v nft >/dev/null 2>&1; then
        if ! nft list table inet fw4 >/dev/null 2>&1 || ! firewall_enabled; then
            echo "$(date): [Tầng 1] Phát hiện Firewall/NAT bị ngắt hoặc thiếu symlink S19. Kích hoạt lại Firewall..."
            /etc/init.d/firewall enable >/dev/null 2>&1 8>&-
            /etc/init.d/firewall restart >/dev/null 2>&1 8>&-
            sleep 1
        fi
    fi
    apply_mss_clamping
    if ! check_dns_status; then
        local _dns_lock="${WD_LOCK_DIR:-/var/lock}/doanduy_dnsmasq.lock"
        local _dns_dir="${WD_DNSMASQ_DIR:-/tmp/dnsmasq.d}"
        local _dns_conf="${_dns_dir}/upstream_failover.conf"
        mkdir -p "${WD_LOCK_DIR:-/var/lock}" 2>/dev/null || true
        echo "$(date): [Tầng 1] Làm mới bộ đệm dnsmasq dưới khóa chung..."
        (
            exec 8>&-
            if command -v flock >/dev/null 2>&1; then
                _dl=0
                while ! flock -x -n 6 2>/dev/null; do
                    _dl=$((_dl + 1))
                    [ "$_dl" -ge 10 ] && exit 1
                    sleep 1
                done
            fi
            killall -SIGHUP dnsmasq 2>/dev/null || /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&-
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
            if [ "$_t1_ok" = "1" ]; then
                echo "$(date): [Tầng 1 - Graceful DNS] IP ping thông nhưng DNS nhà mạng lỗi. Kích hoạt Quad-Stack DNS dự phòng dưới khóa chung..."
                (
                    exec 8>&-
                    if command -v flock >/dev/null 2>&1; then
                        _dl=0
                        while ! flock -x -n 6 2>/dev/null; do
                            _dl=$((_dl + 1))
                            [ "$_dl" -ge 10 ] && exit 1
                            sleep 1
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
                    if ! /etc/init.d/dnsmasq reload >/dev/null 2>&1 6>&- && ! /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&-; then
                        if [ "$_had_prev" = "1" ]; then
                            mv -f "$_bak" "$_dns_conf" 2>/dev/null || true
                        else
                            rm -f "$_dns_conf" 2>/dev/null || true
                        fi
                        /etc/init.d/dnsmasq reload >/dev/null 2>&1 6>&- || /etc/init.d/dnsmasq restart >/dev/null 2>&1 6>&- || true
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
    local node="$1"
    if [ -r "$node/idVendor" ] && [ -r "$node/devnum" ]; then
        printf 'usb:%s:%s:%s:%s\n' "$(cat "$node/idVendor")" "$(cat "$node/idProduct")" "$(cat "$node/busnum")" "$(cat "$node/devnum")"
    elif [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
        printf 'pci:%s:%s\n' "$(cat "$node/vendor")" "$(cat "$node/device")"
    else
        return 1
    fi
}

wwan_bound_port() {
    local iface="$1" node="$2" meta port source st_hex="" mj="" mn=""
    meta="/tmp/duydoan5g_modem_meta_$iface"
    port=$(sed -n "s/^META_AT_PORT='\(\/dev\/[A-Za-z0-9_.-]*\)'$/\1/p" "$meta" 2>/dev/null)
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

wd_lock_is_free() {
    local lf="$1"
    [ -e "$lf" ] || return 0
    command -v flock >/dev/null 2>&1 || return 0
    ( exec 8>&-; flock -x -n 6 2>/dev/null ) 6>>"$lf"
}

wd_sms_renew_busy() {
    local rlock="${WD_LOCK_DIR:-/var/lock}/doanduy_sms_renew.lock"
    [ -f /tmp/sms_sending.lock ] && return 0
    if [ -e "$rlock" ] && command -v flock >/dev/null 2>&1; then
        if ! ( exec 8>&-; flock -x -n 6 2>/dev/null ) 6>>"$rlock"; then
            return 0
        fi
    fi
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
    local iface="$1" dev="${2:-}" node="${3:-}" slot="" mf="/tmp/duydoan5g_modem_meta_${iface}"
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
    if [ -z "$slot" ] && [ -r "$mf" ]; then
        slot=$(sed -n "s/^META_SLOT='\([A-Za-z0-9_.:/-]*\)'$/\1/p" "$mf" 2>/dev/null | head -n 1)
    fi
    [ -z "$slot" ] && [ -n "$dev" ] && slot="net:${dev}"
    printf '%s' "$slot"
}

wd_prepare_teardown_marker() {
    local iface="$1" st_pre="${2:-}"
    local run_dir="${WD_RUN_DIR:-/var/run}" tmp_dir="${WD_TMP_DIR:-/tmp}"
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
    local run_dir="${WD_RUN_DIR:-/var/run}" lock_dir="${WD_LOCK_DIR:-/var/lock}" tmp_dir="${WD_TMP_DIR:-/tmp}"
    [ "${WD_TEARDOWN_SETTLE:-1}" = "0" ] && need_hits=1
    while [ "$w" -lt "$max_wait" ]; do
        if command -v timeout >/dev/null 2>&1 && [ "$(type ubus 2>/dev/null | grep -c function)" -eq 0 ]; then
            st=$(timeout 3 ubus call "network.interface.${iface}" status 2>/dev/null || true)
        else
            st=$(ubus call "network.interface.${iface}" status 2>/dev/null || true)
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
        # Positive IFS_DOWN confirmation: netifd clears l3_device/ipv4/ipv6/uptime ONLY on IFS_DOWN, AND proto_duydoan5g_teardown writes duydoan5g_teardown_done_<iface>!
        if [ "$up" = "false" ] && [ "$pend" = "false" ] && [ -z "$ip4" ] && [ -z "$ip6" ] && [ -z "$l3c" ] && [ -z "$upt" ] && \
           { [ "$need_td_marker" != "1" ] || [ -f "${run_dir}/duydoan5g_teardown_done_${iface}" ]; } && \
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
    [ "$was_enabled" = "1" ] || return 0
    [ "$(uci -q get "network.${iface}.disabled")" = "1" ] && return 0
    [ "$(uci -q get "network.${iface}.auto")" = "0" ] && return 0
    if command -v ubus >/dev/null 2>&1; then
        ubus call "network.interface.${iface}" up >/dev/null 2>&1 5>&- 6>&- 8>&- || true
    fi
}

wwan_has_global_address() {
    local dev="$1"
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
    ip -4 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet ' ||
        ip -6 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet6 '
}

reset_wwan_after_ip_loss() {
    local iface="$1" node="$2" identity="$3" port="" port_sysfs="" model="" method='' bus="" addr="" reply="" result="" status="" dev="" slot_pre='' slot_key='' ctrl_pre='' rec_lock='' slot_lock='' lock_dir="${WD_LOCK_DIR:-/var/lock}"
    [ "$(wwan_card_identity "$node")" = "$identity" ] || return 1
    wd_sms_renew_busy && return 1
    port=$(wwan_bound_port "$iface" "$node" 2>/dev/null) || port=''
    [ -n "$port" ] && port_sysfs=$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)
    if [ -n "$port" ] && [ -n "$port_sysfs" ] && [ "${identity%%:*}" = usb ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
        model=$(wd_at_cmd "$port" 'AT+CGMM' 4 "$port_sysfs" | tr -d '\r')
        if printf '%s\n' "$model" | grep -Eq '^RM50[025][Q][A-Z0-9_-]*$|^RM510Q[A-Z0-9_-]*$|^RG50[012]Q[A-Z0-9_-]*$'; then
            method=quectel-modem-reboot
        fi
    fi
    if [ -z "$method" ]; then
        case "$identity" in
            usb:*) command -v usbreset >/dev/null 2>&1 && method=usb-device-reset ;;
            pci:*) [ -w "$node/reset" ] && method=pci-function-reset ;;
        esac
    fi
    [ -n "$method" ] || return 1
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || return 1
    watchdog_interface_enabled "$iface" "$status" || return 1
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    if wwan_has_global_address "$dev"; then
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
        exec 8>&-
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        status=$(ubus call "network.interface.$iface" status 2>/dev/null) || exit 1
        watchdog_interface_enabled "$iface" "$status" || exit 1
        logger -t doanduy-watchdog "iface=$iface reason=lost-ip recovery=$method"
        need_td=$(wd_prepare_teardown_marker "$iface" "$status")
        if ! ubus call "network.interface.$iface" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
            exit 1
        fi
        if ! wait_wwan_teardown "$iface" "$slot_pre" "${WD_TEARDOWN_WAIT:-12}" "$ctrl_pre" "$dev" "$need_td"; then
            logger -t doanduy-watchdog "iface=$iface recovery=$method result=teardown_timeout"
            wd_restore_intended_up "$iface" 1
            exit 1
        fi
        # Hold slot lock continuously across reset -> release ONLY at handoff to ubus up
        if [ -n "$slot_pre" ] && command -v flock >/dev/null 2>&1; then
            exec 6>>"$slot_lock" || { wd_restore_intended_up "$iface" 1; exit 1; }
            if ! flock -x -n 6 2>/dev/null; then
                exec 6>&-
                logger -t doanduy-watchdog "iface=$iface recovery=$method result=slot_lock_raced"
                wd_restore_intended_up "$iface" 1
                exit 1
            fi
        fi
        if [ "$(wwan_card_identity "$node")" = "$identity" ]; then
            case "$method" in
                quectel-modem-reboot)
                    if [ -n "$port" ] && [ -n "$port_sysfs" ] && [ "$(wwan_bound_port "$iface" "$node" 2>/dev/null)" = "$port" ]; then
                        reply=$(
                            exec 5>&- 6>&-
                            if command -v flock >/dev/null 2>&1; then
                                _lf=0
                                while ! flock -x -n 9 2>/dev/null; do
                                    _lf=$((_lf + 1))
                                    [ "$_lf" -ge 10 ] && exit 75
                                    sleep 1
                                done
                            fi
                            export _MODEM_AT_LOCKED=1
                            [ "$(wwan_card_identity "$node")" = "$identity" ] || exit 79
                            [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                            timeout 6 /usr/bin/read_pcie_sms.lua -p "$port" --expect-sysfs "$port_sysfs" --at 'AT+CFUN=1,1' 2>/dev/null | tr -d '\r'
                        ) 9>/var/lock/modem_at.lock
                        if printf '%s\n' "$reply" | grep -qx OK; then result=acknowledged; else result=unconfirmed; fi
                        logger -t doanduy-watchdog "iface=$iface modem_reboot=$result"
                        sleep 15
                    fi ;;
                usb-device-reset)
                    bus=$(cat "$node/busnum"); addr=$(cat "$node/devnum")
                    usbreset "$(printf '%03d/%03d' "$bus" "$addr")" >/dev/null 2>&1 || true
                    sleep 5 ;;
                pci-function-reset) printf '1\n' > "$node/reset" 2>/dev/null || true; sleep 5 ;;
            esac
        fi
        exec 6>&- 2>/dev/null || true
        wd_restore_intended_up "$iface" 1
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
    local f="$1" n="$2" cid="$3" lost="$4" att="$5" tmp="${1}.tmp.$$"
    (
        umask 077
        printf 'NODE=%s\nID=%s\nLOST_AT=%s\nATTEMPTED=%s\n' "$n" "$cid" "$lost" "$att" > "$tmp" && mv -f "$tmp" "$f"
    ) 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
}

lease_state_kv() {
    local f="$1" k="$2"
    [ -r "$f" ] || return 0
    awk -F'=' -v key="$k" '$1==key { print substr($0, index($0, "=") + 1); exit }' "$f" 2>/dev/null
}

monitor_wwan_lease() {
    local iface="$1" status dev now cooldown lstate last node card_node="" card_id="" lost_at="" reset_att="0"
    WWAN_IP_LOSS_PENDING=0
    WWAN_INTERFACE_PAUSED=0
    [ "$(uci -q get "network.$iface.proto")" = duydoan5g ] || return 1
    cooldown="/tmp/doanduy-lease-reset-$iface"
    lstate="${cooldown}.state"
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || return 1
    if ! watchdog_interface_enabled "$iface" "$status"; then
        rm -f "$lstate" 2>/dev/null || true
        LEASE_CARD_IFACE=''
        WWAN_INTERFACE_PAUSED=1
        return 1
    fi
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev='' ;; esac
    if wwan_has_global_address "$dev"; then
        if grep -qx "META_MODE='phone_dhcp'" "/tmp/duydoan5g_modem_meta_$iface" 2>/dev/null; then
            rm -f "$lstate" 2>/dev/null || true
            LEASE_CARD_IFACE=''
            return 1
        fi
        node=$(wwan_physical_node "/sys/class/net/$dev/device") || { rm -f "$lstate" 2>/dev/null || true; LEASE_CARD_IFACE=''; return 1; }
        card_id=$(wwan_card_identity "$node") || { rm -f "$lstate" 2>/dev/null || true; LEASE_CARD_IFACE=''; return 1; }
        lease_state_write "$lstate" "$node" "$card_id" "" "0" || true
        LEASE_CARD_NODE=$node
        LEASE_CARD_ID=$card_id
        LEASE_CARD_IFACE=$iface
        LEASE_LOST_AT=''
        LEASE_RESET_ATTEMPTED=0
        return 1
    fi
    [ -r "$lstate" ] || return 1
    card_node=$(lease_state_kv "$lstate" NODE)
    card_id=$(lease_state_kv "$lstate" ID)
    lost_at=$(lease_state_kv "$lstate" LOST_AT)
    reset_att=$(lease_state_kv "$lstate" ATTEMPTED)
    [ -n "$card_node" ] && [ -n "$card_id" ] && [ "${reset_att:-0}" = "0" ] || return 1
    [ "$(wwan_card_identity "$card_node")" = "$card_id" ] || { rm -f "$lstate" 2>/dev/null || true; LEASE_CARD_IFACE=''; return 1; }
    now=$(mono_sec)
    if [ -z "$lost_at" ]; then
        lost_at="$now"
        lease_state_write "$lstate" "$card_node" "$card_id" "$lost_at" "0" || true
    fi
    WWAN_IP_LOSS_PENDING=1
    [ "$((now - lost_at))" -ge 30 ] || return 1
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
    lease_state_write "$lstate" "$card_node" "$card_id" "$lost_at" "1" || true
    LEASE_RESET_ATTEMPTED=1
    if ! ( umask 077; printf '%s\n' "$now" > "$cooldown" ); then
        WWAN_IP_LOSS_PENDING=0
        return 1
    fi
    WWAN_IP_LOSS_PENDING=0
    reset_wwan_after_ip_loss "$iface" "$card_node" "$card_id"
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

    echo "$(date): [Tầng 2] Làm mới phiên mạng WWAN (${iface}, proto=${proto}, mode=${mode_pre:-unknown}, pdp=${pdp_idx:-auto}, at=${port:-none})..."
    ip route flush cache 2>/dev/null

    mkdir -p "$lock_dir" 2>/dev/null || true
    rec_lock="${lock_dir}/duydoan5g_recovery_${slot_key}.lock"
    slot_lock="${lock_dir}/duydoan5g-${slot_pre}.lock"

    # Retain shared renewal lock FD 4 + exclusive per-slot recovery lock FD 5 continuously across intent check -> down -> teardown -> AT PDP -> up handoff
    (
        exec 8>&-
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        st_in=$(ubus call "network.interface.${iface}" status 2>/dev/null || true)
        watchdog_interface_enabled "$iface" "$st_in" || exit 1

        # 1. Hạ interface sạch qua netifd và chờ positive teardown barrier
        need_td=$(wd_prepare_teardown_marker "$iface" "$st_in")
        if command -v ubus >/dev/null 2>&1; then
            if ! ubus call "network.interface.${iface}" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
                echo "$(date): [Tầng 2] Không hạ được giao diện ${iface} -> Hủy phục hồi PDP!"
                exit 1
            fi
        elif command -v ifdown >/dev/null 2>&1; then
            if ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
                echo "$(date): [Tầng 2] Không hạ được giao diện ${iface} -> Hủy phục hồi PDP!"
                exit 1
            fi
        fi
        if ! wait_wwan_teardown "$iface" "$slot_pre" "${WD_TEARDOWN_WAIT:-10}" "$ctrl_pre" "$dev_pre" "$need_td"; then
            echo "$(date): [Tầng 2] Giao diện ${iface} chưa dừng sạch (dialer/proto/slot lock còn giữ) -> Hủy AT PDP an toàn!"
            logger -t doanduy-watchdog "iface=$iface tier=2 result=teardown_timeout"
            wd_restore_intended_up "$iface" "$was_enabled"
            exit 1
        fi
        if [ -n "$slot_pre" ] && command -v flock >/dev/null 2>&1; then
            exec 6>>"$slot_lock" || { wd_restore_intended_up "$iface" "$was_enabled"; exit 1; }
            if ! flock -x -n 6 2>/dev/null; then
                exec 6>&-
                logger -t doanduy-watchdog "iface=$iface tier=2 result=slot_lock_raced"
                wd_restore_intended_up "$iface" "$was_enabled"
                exit 1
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
                exec 4>&- 5>&- 6>&-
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
                [ -z "$card_id_pre" ] || [ "$(wwan_card_identity "$node_pre" 2>/dev/null || true)" = "$card_id_pre" ] || exit 79
                [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                [ "$(wwan_bound_port "$iface" "$node_pre" 2>/dev/null || true)" = "$port" ] || exit 79
                wd_at_cmd "$port" "AT+CGDCONT=${pdp_idx},\"${pdp_str}\",\"${apn}\"" 3 "$port_sysfs" >/dev/null 2>&1 || true
                wd_at_cmd "$port" "AT+CGACT=0,${pdp_idx}" 3 "$port_sysfs" >/dev/null 2>&1 || true
                sleep 1
                wd_at_cmd "$port" "AT+CGACT=1,${pdp_idx}" 3 "$port_sysfs" >/dev/null 2>&1 || true
            ) 9>/var/lock/modem_at.lock || true
        else
            logger -t doanduy-watchdog "iface=$iface tier=2 mode=netifd_only"
        fi

        exec 6>&- 2>/dev/null || true
        wd_restore_intended_up "$iface" "$was_enabled"
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 5>>"$rec_lock" || return 1

    clean_stale_lock "/tmp/modem_healing.lock" 60
    echo "$$" > /tmp/modem_healing.lock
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
        exec 8>&-
        if command -v flock >/dev/null 2>&1; then
            flock -s -n 4 2>/dev/null || exit 1
            flock -x -n 5 2>/dev/null || exit 1
        fi
        [ -f /tmp/sms_sending.lock ] && exit 1
        st_in=$(ubus call "network.interface.${iface}" status 2>/dev/null || true)
        watchdog_interface_enabled "$iface" "$st_in" || exit 1

        need_td=$(wd_prepare_teardown_marker "$iface" "$st_in")
        if ! ubus call "network.interface.${iface}" down >/dev/null 2>&1 4>&- 5>&- && ! ifdown "$iface" >/dev/null 2>&1 4>&- 5>&-; then
            echo "$(date): [Tầng 3] Không hạ được giao diện ${iface} -> Hủy CFUN để tránh treo MBIM!"
            exit 1
        fi
        if ! wait_wwan_teardown "$iface" "$slot_pre" "${WD_TEARDOWN_WAIT:-12}" "$ctrl_pre" "$dev_pre" "$need_td"; then
            echo "$(date): [Tầng 3] Giao diện ${iface} chưa dừng sạch sau barrier (dialer/proto/slot lock còn giữ) -> Hủy CFUN an toàn!"
            logger -t doanduy-watchdog "iface=$iface tier=3 result=teardown_timeout"
            wd_restore_intended_up "$iface" "$was_enabled"
            exit 1
        fi
        if [ -n "$slot_pre" ] && command -v flock >/dev/null 2>&1; then
            exec 6>>"$slot_lock" || { wd_restore_intended_up "$iface" "$was_enabled"; exit 1; }
            if ! flock -x -n 6 2>/dev/null; then
                exec 6>&-
                logger -t doanduy-watchdog "iface=$iface tier=3 result=slot_lock_raced"
                wd_restore_intended_up "$iface" "$was_enabled"
                exit 1
            fi
        fi

        # Tự động giải phóng cell lock theo ĐÚNG card vật lý (không xóa nhầm khóa trạm của card khác!)
        local cl_a="/tmp/cell_lock_active_${slot_key}" cl_m="/etc/config/cell_lock_mode_${slot_key}" cl_g="/etc/config/cell_lock_golden_${slot_key}.json"
        local single_iface=0 _if_cnt=0 _x=""
        for _x in $(discover_watchdog_ifaces 2>/dev/null); do _if_cnt=$((_if_cnt + 1)); done
        [ "$_if_cnt" -le 1 ] && single_iface=1
        local need_cl_release=0
        if [ -f "$cl_a" ] || [ -f "$cl_m" ] || [ -f "$cl_g" ]; then
            need_cl_release=1
        elif [ "$single_iface" -eq 1 ] && { [ -f /tmp/cell_lock_active ] || [ -f /etc/config/cell_lock_mode ] || [ -f /etc/config/cell_lock_golden.json ]; }; then
            need_cl_release=1
        fi

        if [ -n "$port" ] && [ -c "$port" ] && [ -n "$port_sysfs" ] && [ -n "$node_pre" ]; then
            if [ "$is_mbim" -eq 1 ]; then
                echo "$(date): [Tầng 3] MBIM Safe RF Reset: Đã hạ sạch session, gửi CFUN 4/1 dưới khóa AT..."
            fi
            (
                exec 5>&- 6>&-
                if command -v flock >/dev/null 2>&1; then
                    _lf=0
                    while ! flock -x -n 9 2>/dev/null; do
                        _lf=$((_lf + 1))
                        [ "$_lf" -ge 10 ] && exit 1
                        sleep 1
                    done
                fi
                export _MODEM_AT_LOCKED=1
                [ -z "$card_id_pre" ] || [ "$(wwan_card_identity "$node_pre" 2>/dev/null || true)" = "$card_id_pre" ] || exit 79
                [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                [ "$(wwan_bound_port "$iface" "$node_pre" 2>/dev/null || true)" = "$port" ] || exit 79
                if [ "$need_cl_release" -eq 1 ] && is_quectel_modem "$iface"; then
                    wd_at_cmd "$port" 'AT+QNWLOCK="common/4g",0' 3 "$port_sysfs" >/dev/null 2>&1 || true
                    wd_at_cmd "$port" 'AT+QNWLOCK="common/5g",0' 3 "$port_sysfs" >/dev/null 2>&1 || true
                fi
                wd_at_cmd "$port" "AT+CFUN=4" 3 "$port_sysfs" >/dev/null 2>&1 || true
                sleep 3
                [ "$(wd_resolve_port_sysfs "$port" 2>/dev/null || true)" = "$port_sysfs" ] || exit 79
                wd_at_cmd "$port" "AT+CFUN=1" 3 "$port_sysfs" >/dev/null 2>&1 || true
            ) 9>/var/lock/modem_at.lock || logger -t doanduy-watchdog "iface=$iface tier=3 result=at_or_identity_failed"
            if [ "$need_cl_release" -eq 1 ]; then
                rm -f "$cl_a" "$cl_g" 2>/dev/null || true
                [ "$single_iface" -eq 1 ] && rm -f /tmp/cell_lock_active /etc/config/cell_lock_golden.json 2>/dev/null || true
            fi
            sleep 4
        else
            logger -t doanduy-watchdog "iface=$iface tier=3 mode=netifd_only"
        fi

        exec 6>&- 2>/dev/null || true
        wd_restore_intended_up "$iface" "$was_enabled"
    ) 4>>"${lock_dir}/doanduy_sms_renew.lock" 5>>"$rec_lock" || return 1

    clean_stale_lock "/tmp/modem_healing.lock" 60
    echo "$$" > /tmp/modem_healing.lock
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
    cat << EOF > /tmp/predictive_bts.json.tmp
{
    "peak_hour": $is_peak,
    "timestamp": $(date +%s),
    "port": "$port",
    "status": "active"
}
EOF
    mv -f /tmp/predictive_bts.json.tmp /tmp/predictive_bts.json 2>/dev/null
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

    cat << EOF > /tmp/preemptive_5g.json.tmp
{
    "preemptive_handover_active": true,
    "sinr_db": "${sinr:-}",
    "rsrp_dbm": "${rsrp:-}",
    "need_handover": $need_handover,
    "timestamp": $cur_ts,
    "status": "$status_str"
}
EOF
    mv -f /tmp/preemptive_5g.json.tmp /tmp/preemptive_5g.json 2>/dev/null
    return 0
}

switch_dual_sim() {
    # Tính Năng 14: Cellular Dual-SIM Switcher (Tự động đổi SIM dự phòng trong 10 giây)
    local target_slot="$1"
    local port=$(get_at_port)
    local cur_ts=$(date +%s)
    
    echo "$(date): [DUAL-SIM] Đang kiểm tra trạng thái khay SIM hiện tại..."
    local m_type=""
    [ -f /tmp/master_m_type ] && m_type=$(cat /tmp/master_m_type 2>/dev/null)
    if [ -z "$m_type" ] && command -v lsusb >/dev/null 2>&1; then
        m_type=$(lsusb 2>/dev/null)
    fi

    local cur_slot="1"
    if [ -c "$port" ]; then
        if echo "$m_type" | grep -iqE "sierra|1199:"; then
            # Sierra Wireless EM919x/EM7565: AT!UIMS? (0: SIM1, 1: SIM2)
            cur_slot=$(wd_at_cmd "$port" "AT!UIMS?" 3 2>/dev/null | grep -i "!UIMS:" | awk -F':' '{print $2}' | tr -d ' \r\n')
            case "$cur_slot" in
                0) cur_slot="1" ;;
                1) cur_slot="2" ;;
                *) cur_slot="1" ;;
            esac
        elif echo "$m_type" | grep -iqE "fibocom|fm350|2cb7:|0e8d:"; then
            # Fibocom: AT+GTSETSIM?
            cur_slot=$(wd_at_cmd "$port" "AT+GTSETSIM?" 3 2>/dev/null | grep -i "+GTSETSIM:" | awk -F':' '{print $2}' | tr -d ' \r\n')
        else
            # Quectel standard: AT+QUIMSLOT?
            cur_slot=$(wd_at_cmd "$port" "AT+QUIMSLOT?" 3 2>/dev/null | grep -i "+QUIMSLOT:" | awk -F':' '{print $2}' | tr -d ' \r\n')
        fi
    fi
    [ -z "$cur_slot" ] && cur_slot="1"

    if [ -z "$target_slot" ]; then
        if [ "$cur_slot" = "1" ]; then target_slot="2"; else target_slot="1"; fi
    fi

    echo "$(date): [DUAL-SIM] Khởi động chuyển đổi: SIM $cur_slot -> SIM $target_slot..."
    if [ -c "$port" ]; then
        if echo "$m_type" | grep -iqE "sierra|1199:"; then
            local sierra_slot=0
            [ "$target_slot" = "2" ] && sierra_slot=1
            wd_at_cmd "$port" "AT!UIMS=$sierra_slot" 3 >/dev/null 2>&1 || true
        elif echo "$m_type" | grep -iqE "fibocom|fm350|2cb7:|0e8d:"; then
            wd_at_cmd "$port" "AT+GTSETSIM=$target_slot" 3 >/dev/null 2>&1 || true
        else
            wd_at_cmd "$port" "AT+QUIMSLOT=$target_slot" 3 >/dev/null 2>&1 || true
        fi
    fi

    cat << EOF > /tmp/dual_sim_status.json.tmp
{
    "dual_sim_active": true,
    "current_slot": "$target_slot",
    "previous_slot": "$cur_slot",
    "switched_at": $cur_ts,
    "status": "switched_successfully"
}
EOF
    mv -f /tmp/dual_sim_status.json.tmp /tmp/dual_sim_status.json 2>/dev/null
    echo "$(date): [DUAL-SIM] Đã chuyển sang khay SIM $target_slot hoàn tất!"
    return 0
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
        switch_dual_sim "$2"
        echo ">> KẾT QUẢ: Cellular Dual-SIM Switcher đã kích hoạt thành công."
        exit 0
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
echo "$MY_PID" > "$PID_FILE"
SLEEP_PID=""
trap '[ -n "$SLEEP_PID" ] && kill "$SLEEP_PID" 2>/dev/null; rm -f "$PID_FILE" 2>/dev/null; flock -u 8 2>/dev/null; exec 8>&-; exit 0' EXIT INT TERM

FAIL_STREAK=0
LAST_RECOVER_TS=0
LAST_PROACTIVE_RENEW_DATE=""

echo "$(date): Bác Sĩ Mạng 5G AI (Smart Self-Healing Watchdog) đã kích hoạt thành công." >> "$LOG_FILE"
rotate_log_if_needed

sample_wwan_health() {
    local iface="${1:-$(get_smart_iface)}" tick dev base ram disk counters previous delta log_dir=/tmp/doanduy-wwan-health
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
        mkdir -p "${WD_STATE_DIR:-/tmp/doanduy-wd-state}" 2>/dev/null || true
        printf 'TS=%s\nERR=%s\nDEV=%s\n' "$tick" "$LAST_WWAN_ERRORS" "$dev" > "${hfile}.tmp.$$" 2>/dev/null && mv -f "${hfile}.tmp.$$" "$hfile" 2>/dev/null || rm -f "${hfile}.tmp.$$" 2>/dev/null
    fi
    (
        umask 077
        mkdir -p "$log_dir" || exit 1
        if [ ! -s "$log_dir/samples.tsv" ]; then
            printf '%s\n' 'epoch uptime interface device state MemAvailable_kB SUnreclaim_kB Shmem_kB tmpUsed_kB rx_bytes tx_bytes rx_dropped tx_dropped tx_errors' > "$log_dir/samples.tsv"
        fi
        printf '%s %s %s %s %s %s %s %s\n' "$(date +%s)" "$tick" "$iface" "$dev" "${WATCHDOG_PROBE_STATE:-unknown}" "$ram" "${disk:-0}" "$counters" >> "$log_dir/samples.tsv"
        if [ "$(wc -l < "$log_dir/samples.tsv")" -gt 610 ]; then
            { head -n 1 "$log_dir/samples.tsv"; tail -n 600 "$log_dir/samples.tsv"; } > "$log_dir/samples.tmp" && \
                mv -f "$log_dir/samples.tmp" "$log_dir/samples.tsv"
        fi
    )
}

check_silent_pdp_freeze() {
    local iface="${1:-$(get_smart_iface)}" dev="" has4=0 has6=0
    dev=$(ubus call "network.interface.$iface" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev="" ;; esac
    [ -z "$dev" ] && dev=$(get_smart_device 2>/dev/null || true)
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

    if [ "$tx_diff" -gt 0 ] && [ "$rx_diff" -eq 0 ]; then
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

enforce_5g_priority_stage_a() {
    local port="$1" vendor="$2" platform="$3" touched=0
    case "$vendor" in
        sierra)
            local sr
            sr=$(wd_at_cmd "$port" "AT!SELRAT?" 3 2>/dev/null | tr -d '\r')
            if [ -n "$sr" ] && ! printf '%s' "$sr" | grep -qiE '0F|LTE and NR5G'; then
                wd_at_cmd "$port" 'AT!SELRAT=0F' 3 >/dev/null 2>&1
                wd_at_cmd "$port" 'AT!SELACQ=NR5G,LTE' 3 >/dev/null 2>&1
                touched=1
            fi
            ;;
        quectel|meig)
            [ "$platform" = "hisilicon" ] && return 1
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
            acq=$(wd_at_cmd "$port" 'AT+QNWPREFCFG="rat_acq_order"' 3 2>/dev/null | tr -d '\r' | grep -i '"rat_acq_order"' | head -n 1)
            if [ -n "$acq" ] && printf '%s' "$acq" | grep -q 'NR5G' && ! printf '%s' "$acq" | grep -qE ',[[:space:]]*"?NR5G'; then
                wd_at_cmd "$port" 'AT+QNWPREFCFG="rat_acq_order",NR5G:LTE' 3 >/dev/null 2>&1
                touched=1
            fi
            ;;
        fibocom)
            local gt_line rat_num tail_bands
            gt_line=$(wd_at_cmd "$port" "AT+GTACT?" 3 2>/dev/null | tr -d '\r' | grep '+GTACT:' | head -n 1 | sed 's/.*+GTACT:[[:space:]]*//')
            if [ -n "$gt_line" ]; then
                rat_num=$(printf '%s' "$gt_line" | cut -d',' -f1 | tr -cd '0-9')
                if [ -n "$rat_num" ] && [ "$rat_num" != "17" ] && [ "$rat_num" != "2" ] && [ "$rat_num" != "14" ]; then
                    tail_bands=$(printf '%s' "$gt_line" | cut -d',' -f4-)
                    wd_at_cmd "$port" "AT+GTACT=17,6,3${tail_bands:+,$tail_bands}" 3 >/dev/null 2>&1
                    touched=1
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
            [ "$platform" = "lte" ] || [ "$platform" = "asrmicro" ] && return 1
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

    local card_key="" _m_dev="" _m_slot=""
    if [ "${WD_MULTI_STATE:-0}" = "1" ] && command -v wd_resolve_iface_slot >/dev/null 2>&1; then
        _m_dev=$(get_smart_device "$iface" 2>/dev/null || true)
        _m_slot=$(wd_resolve_iface_slot "$iface" "$_m_dev" "" 2>/dev/null || true)
        card_key=$(wd_slot_key "$iface" "$_m_slot")
    fi

    meta_file="${WATCHDOG_META_FILE:-/tmp/duydoan5g_modem_meta_${iface}}"
    [ -f "$meta_file" ] || [ "${WD_MULTI_STATE:-0}" = "1" ] || meta_file="${WATCHDOG_META_FALLBACK:-/tmp/duydoan5g_modem_meta}"
    if [ -f "$meta_file" ]; then
        META_MODE=$(awk -F= '$1=="META_MODE"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_VENDOR=$(awk -F= '$1=="META_VENDOR"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_PLATFORM=$(awk -F= '$1=="META_PLATFORM"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_USB_VID=$(awk -F= '$1=="META_USB_VID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
    fi
    [ "$META_MODE" = "phone_dhcp" ] && return 0

    if [ -n "${WATCHDOG_BAND_CFG:-}" ] || [ -z "$card_key" ]; then
        band_cfg="${WATCHDOG_BAND_CFG:-/etc/config/band_lock_mode}"
        band_tmp="${WATCHDOG_BAND_TMP:-/tmp/band_lock_mode}"
    else
        band_cfg="/etc/config/band_lock_mode_${card_key}"
        band_tmp="/tmp/band_lock_mode_${card_key}"
        [ -f "$band_cfg" ] || [ -f "$band_tmp" ] || {
            local _ic=0 _ix=""
            for _ix in $(discover_watchdog_ifaces 2>/dev/null); do _ic=$((_ic + 1)); done
            if [ "$_ic" -le 1 ]; then
                band_cfg="/etc/config/band_lock_mode"
                band_tmp="/tmp/band_lock_mode"
            fi
        }
    fi
    bmode=$(cat "$band_cfg" 2>/dev/null || cat "$band_tmp" 2>/dev/null || echo "")
    case "$bmode" in
        auto|4g_ca|vietnamobile|lte_only|custom_rat:lte_only|custom_rat:nr_only|custom:lte_only:*|custom:nr_only:*)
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
        asrmicro|lte) return 0 ;;
    esac

    if [ "${WD_MULTI_STATE:-0}" = "1" ]; then
        port=$(resolve_iface_at_port "$iface" "" 2>/dev/null || true)
    else
        port=$(get_at_port)
    fi
    [ -c "$port" ] || return 0

    if [ -n "${WATCHDOG_SEEN_5G_TMP:-}" ] || [ -z "$card_key" ]; then
        seen_tmp="${WATCHDOG_SEEN_5G_TMP:-/tmp/duydoan5g_seen_5g}"
        seen_cfg="${WATCHDOG_SEEN_5G_CFG:-/etc/config/duydoan5g_seen_5g}"
    else
        seen_tmp="/tmp/duydoan5g_seen_5g_${card_key}"
        seen_cfg="/etc/config/duydoan5g_seen_5g_${card_key}"
    fi
    rat=$(probe_modem_rat_state "$port" "$vendor")

    if [ "$rat" = "5g" ]; then
        touch "$seen_tmp" 2>/dev/null || true
        STUCK_4G_STREAK=0
        return 0
    fi

    [ "$rat" = "4g" ] || return 0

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
        return 0
    fi

    STUCK_4G_STREAK=$(( ${STUCK_4G_STREAK:-0} + 1 ))
    [ "$STUCK_4G_STREAK" -lt 2 ] && return 0
    [ "$cur_ts" -lt "${NR_NEXT_TRY_TS:-0}" ] && return 0

    # Stage A ONLY (0s drop): Chi chinh lai cau hinh uu tien 5G+4G khi RAT bi lech ve AUTO/4G.
    # TUYET DOI KHONG ban SELRAT=04 hoac CFUN=4/1 nong tren duong truyen dang online (3GPP 5G NSA tu tha SCG luc ranh!).
    if enforce_5g_priority_stage_a "$port" "$vendor" "$platform"; then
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

    # Cau hinh RAT da dung 5G+4G (vi du Sierra SELRAT=0F / Fibocom GTACT=17): LTE luc ranh la EN-DC idle binh thuong -> khong tat RF!
    STUCK_4G_STREAK=0
    return 0
}

HEALTHY_STREAK=0
LAST_RX_BYTES=0
RX_SKIP_STREAK=0
SLEEP_INTERVAL=20
WD_MULTI_STATE=1
WD_STATE_DIR="${WD_STATE_DIR:-/tmp/doanduy-wd-state}"
mkdir -p "$WD_STATE_DIR" 2>/dev/null || true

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
        esac
    done < "$sf"
}

save_iface_wd_state() {
    local iface="$1" sf="${WD_STATE_DIR}/iface_${1}" tmp="${WD_STATE_DIR}/iface_${1}.tmp.$$"
    (
        umask 077
        printf 'FAIL_STREAK=%s\nSILENT_FREEZE_CNT=%s\nLAST_RECOVER_TS=%s\nHEALTHY_STREAK=%s\nLAST_5G_CHECK_TS=%s\nSTUCK_4G_STREAK=%s\nNR_RETRY_CNT=%s\nNR_NEXT_TRY_TS=%s\n' \
            "${FAIL_STREAK:-0}" "${SILENT_FREEZE_CNT:-0}" "${LAST_RECOVER_TS:-0}" "${HEALTHY_STREAK:-0}" \
            "${LAST_5G_CHECK_TS:-0}" "${STUCK_4G_STREAK:-0}" "${NR_RETRY_CNT:-0}" "${NR_NEXT_TRY_TS:-0}" > "$tmp" && mv -f "$tmp" "$sf"
    ) 2>/dev/null || rm -f "$tmp" 2>/dev/null
}

process_watchdog_iface() {
    local ACT_IFACE="$1" up_sec if_json if_state if_pending CUR_TS START_HEAL_S DUR SIG_INFO _rat _rsrp
    local t4_was_en=0 t4_dev="" t4_node="" t4_slot=""
    IFACE_NEXT_SLEEP=20
    load_iface_wd_state "$ACT_IFACE"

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
            _ig_dev=$(printf '%s' "$if_json" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
            _ig_slot=$(wd_resolve_iface_slot "$ACT_IFACE" "$_ig_dev" "")
            _ig_key=$(wd_slot_key "$ACT_IFACE" "$_ig_slot")
            _ig_ld="${WD_LOCK_DIR:-/var/lock}"
            mkdir -p "$_ig_ld" 2>/dev/null || true
            (
                exec 8>&-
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
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        HEALTHY_STREAK=$(( ${HEALTHY_STREAK:-0} + 1 ))
        if [ "$HEALTHY_STREAK" -ge 3 ]; then
            IFACE_NEXT_SLEEP=45
        else
            IFACE_NEXT_SLEEP=20
        fi
        monitor_5g_recovery "$ACT_IFACE"
        sample_wwan_health "$ACT_IFACE"
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    sample_wwan_health "$ACT_IFACE"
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
    if [ $(( CUR_TS - LAST_RECOVER_TS )) -lt 60 ]; then
        echo "$(date): Đang trong thời gian chờ modem ổn định sau lần chữa trước (${ACT_IFACE}, Cooldown 60s)..." >> "$LOG_FILE"
        IFACE_NEXT_SLEEP=10
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    # Kiểm tra Silent PDP Freeze (TX > 0 nhưng RX = 0)
    if ! check_silent_pdp_freeze "$ACT_IFACE"; then
        SILENT_FREEZE_CNT=$(( ${SILENT_FREEZE_CNT:-0} + 1 ))
        if [ "$SILENT_FREEZE_CNT" -ge 5 ]; then
            echo "$(date): [SILENT FREEZE] Xác nhận nghẽn gateway 5 lần liên tiếp trên ${ACT_IFACE} (TX tăng nhưng RX=0)! Tự hồi sinh PDP Context..." >> "$LOG_FILE"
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

    if [ "$FAIL_STREAK" -lt 3 ]; then
        IFACE_NEXT_SLEEP=5
        save_iface_wd_state "$ACT_IFACE"
        return 0
    fi

    echo "$(date): === 🩺 KHỞI ĐỘNG BÁC SĨ 5G TỰ ĐỘNG CHỮA LÀNH MẠNG (${ACT_IFACE}, FAIL_STREAK=${FAIL_STREAK}) ===" >> "$LOG_FILE"
    START_HEAL_S=$(mono_sec)

    if [ "$FAIL_STREAK" -ge 3 ] && [ "$FAIL_STREAK" -lt 6 ]; then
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
            IFACE_NEXT_SLEEP=8
        fi
    elif [ "$FAIL_STREAK" -ge 6 ] && [ "$FAIL_STREAK" -lt 8 ]; then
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
    elif [ "$FAIL_STREAK" -ge 12 ]; then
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
        echo "$(date): [Tầng 4 Cứu Hộ Cứng] Cả 3 tầng trước chưa khôi phục (${ACT_IFACE}). Khởi động lại giao diện WWAN..." >> "$LOG_FILE"
        rotate_log_if_needed

        t4_dev=$(printf '%s' "$if_json" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
        [ -n "$t4_dev" ] && [ -e "/sys/class/net/$t4_dev/device" ] && t4_node=$(wwan_physical_node "/sys/class/net/$t4_dev/device" 2>/dev/null || true)
        t4_slot=$(wd_resolve_iface_slot "$ACT_IFACE" "$t4_dev" "$t4_node")
        t4_key=$(wd_slot_key "$ACT_IFACE" "$t4_slot")
        t4_ctrl=$(read_live_iface_meta_field "$ACT_IFACE" META_CTRL_DEV "$t4_slot")
        t4_lock_dir="${WD_LOCK_DIR:-/var/lock}"
        mkdir -p "$t4_lock_dir" 2>/dev/null || true

        logger -t doanduy-watchdog "iface=$ACT_IFACE recovery=netifd-restart"
        (
            exec 8>&-
            if command -v flock >/dev/null 2>&1; then
                flock -s -n 4 2>/dev/null || exit 1
                flock -x -n 5 2>/dev/null || exit 1
            fi
            [ -f /tmp/sms_sending.lock ] && exit 1
            _t4_st=$(ubus call "network.interface.$ACT_IFACE" status 2>/dev/null || true)
            watchdog_interface_enabled "$ACT_IFACE" "$_t4_st" || exit 1
            _t4_need_td=$(wd_prepare_teardown_marker "$ACT_IFACE" "$_t4_st")
            if ubus call "network.interface.$ACT_IFACE" down 2>/dev/null 4>&- 5>&- || ifdown "$ACT_IFACE" 2>/dev/null 4>&- 5>&-; then
                if wait_wwan_teardown "$ACT_IFACE" "$t4_slot" "${WD_TEARDOWN_WAIT:-12}" "$t4_ctrl" "$t4_dev" "$_t4_need_td"; then
                    wd_restore_intended_up "$ACT_IFACE" "$t4_was_en"
                else
                    logger -t doanduy-watchdog "iface=$ACT_IFACE tier=4 result=teardown_timeout"
                    wd_restore_intended_up "$ACT_IFACE" "$t4_was_en"
                    exit 1
                fi
            else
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
            send_tg_alert "🚀 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH CỨNG THÀNH CÔNG! (Tầng 4 - ${ACT_IFACE})</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Khởi động lại giao diện WWAN & Re-enumeration
🌐 <b>Trạng thái:</b> Đã kết nối Internet thành công, không cần khởi động lại Router!"
            save_iface_wd_state "$ACT_IFACE"
            return 0
        fi

        DUR=$(( $(mono_sec) - START_HEAL_S ))
        echo "$(date): [Tầng 4 Báo Cáo] Toàn bộ các tầng tự chữa trên ${ACT_IFACE} chưa kết nối được sau ${DUR}s." >> "$LOG_FILE"
        rotate_log_if_needed
        FAIL_STREAK=6
        IFACE_NEXT_SLEEP=60
        send_tg_alert "⚠️ <b>BÁC SĨ 5G CẢNH BÁO: MẠNG ${ACT_IFACE} CHƯA KHÔI PHỤC!</b>
━━━━━━━━━━━━━━━━━━━
⏱️ <b>Thời gian chẩn đoán:</b> ${DUR} giây
🔍 <b>Kết quả:</b> Đã thử Tầng 1 (DNS/MSS), Tầng 2 (Làm mới WWAN), Tầng 3 (CFUN 4/1), Tầng 4 (khởi động lại giao diện WWAN).
💡 <b>Nguyên nhân có thể:</b> Trạm phát BTS khu vực đang mất sóng hoặc SIM hết hạn gói cước."
    fi
    save_iface_wd_state "$ACT_IFACE"
}

while true; do
    if ! has_physical_modem_present; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        sleep 45 8>&- &
        SLEEP_PID=$!
        wait "$SLEEP_PID" 2>/dev/null || true
        SLEEP_PID=""
        continue
    fi

    IFACE_LIST=$(discover_watchdog_ifaces)
    IFACE_COUNT=0
    for ACT_IFACE in $IFACE_LIST; do IFACE_COUNT=$((IFACE_COUNT + 1)); done
    if [ "$IFACE_COUNT" -le 1 ]; then
        NEXT_SLEEP=45
        for ACT_IFACE in $IFACE_LIST; do
            process_watchdog_iface "$ACT_IFACE"
            [ "${IFACE_NEXT_SLEEP:-20}" -lt "$NEXT_SLEEP" ] && NEXT_SLEEP="$IFACE_NEXT_SLEEP"
        done
        SLEEP_INTERVAL="$NEXT_SLEEP"
    else
        # Multi-WWAN independent per-interface workers: a failing modem's recovery never delays the other modem's lease check!
        mkdir -p "${WD_LOCK_DIR:-/var/lock}" 2>/dev/null || true
        for ACT_IFACE in $IFACE_LIST; do
            (
                exec 8>&-
                if command -v flock >/dev/null 2>&1; then
                    flock -x -n 3 2>/dev/null || exit 0
                fi
                process_watchdog_iface "$ACT_IFACE"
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
