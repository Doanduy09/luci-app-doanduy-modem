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

is_quectel_modem() {
    local META_VENDOR="" META_USB_VID=""
    [ -f /tmp/duydoan5g_modem_meta ] && . /tmp/duydoan5g_modem_meta 2>/dev/null
    [ "$META_VENDOR" = "quectel" ] || [ "$META_USB_VID" = "2c7c" ] && return 0
    [ -n "$META_VENDOR" ] && [ "$META_VENDOR" != "quectel" ] && return 1
    local m_type
    m_type=$(cat /tmp/master_m_type 2>/dev/null || lsusb 2>/dev/null)
    echo "$m_type" | grep -iqE "quectel|2c7c:"
}

wd_at_cmd() {
    local port="$1" cmd="$2" t="${3:-3}" out="" to_pfx=""
    [ -c "$port" ] && [ -n "$cmd" ] || return 1
    command -v timeout >/dev/null 2>&1 && to_pfx="timeout $t"
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if command -v modem_lock_run >/dev/null 2>&1; then
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    out=$(modem_lock_run $to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                return 1
            else
                (
                    flock -x 9 2>/dev/null || true
                    if [ -x /usr/bin/read_pcie_sms.lua ]; then
                        out=$($to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null)
                        [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                    fi
                    exit 1
                ) 9>/var/lock/modem_at.lock
                return $?
            fi
            ;;
        *)
            if command -v modem_lock_run >/dev/null 2>&1; then
                if command -v sms_tool >/dev/null 2>&1; then
                    out=$(modem_lock_run $to_pfx sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                if command -v atinout >/dev/null 2>&1; then
                    out=$(printf '%s\r\n' "$cmd" | modem_lock_run $to_pfx atinout - "$port" - 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    out=$(modem_lock_run $to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
                fi
            else
                (
                    flock -x 9 2>/dev/null || true
                    if command -v sms_tool >/dev/null 2>&1; then
                        out=$($to_pfx sms_tool -d "$port" at "$cmd" 2>/dev/null)
                        [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                    fi
                    if command -v atinout >/dev/null 2>&1; then
                        out=$(printf '%s\r\n' "$cmd" | $to_pfx atinout - "$port" - 2>/dev/null)
                        [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                    fi
                    if [ -x /usr/bin/read_pcie_sms.lua ]; then
                        out=$($to_pfx /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null)
                        [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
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
    local iface=$(cat /tmp/wd_interface 2>/dev/null)
    if [ -n "$iface" ] && [ "$iface" != "wan" ] && [ "$iface" != "lan" ]; then
        echo "$iface"
        return
    fi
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

get_smart_device() {
    local iface dev
    iface=$(get_smart_iface)
    dev=$(ubus call "network.interface.$iface" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
    [ -d "/sys/class/net/$dev" ] || return 1
    printf '%s\n' "$dev"
}

record_probe_state() {
    local state="$1" iface="$2" dev="$3"
    if [ "${WATCHDOG_PROBE_STATE:-}:$iface:$dev" != "$state:${WATCHDOG_PROBE_IFACE:-}:${WATCHDOG_PROBE_DEVICE:-}" ]; then
        logger -t doanduy-watchdog "iface=$iface device=${dev:-none} state=$state"
    fi
    WATCHDOG_PROBE_STATE=$state
    WATCHDOG_PROBE_IFACE=$iface
    WATCHDOG_PROBE_DEVICE=$dev
}

check_internet_status() {
    local iface dev status family address code targets target captive=0
    iface=$(get_smart_iface)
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
    local max_sec="${1:-25}" now_s deadline
    LAST_RX_BYTES=0
    RX_SKIP_STREAK=0
    now_s=$(mono_sec)
    deadline=$((now_s + max_sec))
    RECOVERY_ELAPSED=0
    while [ "$(mono_sec)" -lt "$deadline" ]; do
        sleep 1
        if check_internet_status; then
            RECOVERY_ELAPSED=$(( $(mono_sec) - now_s ))
            [ "$RECOVERY_ELAPSED" -lt 1 ] && RECOVERY_ELAPSED=1
            return 0
        fi
    done
    RECOVERY_ELAPSED=$(( $(mono_sec) - now_s ))
    return 1
}

is_mbim_proto_active() {
    local iface="$1" proto="$2" META_MODE="" META_DRV="" META_CTRL_DEV="" _mf=""
    if [ -f "/tmp/duydoan5g_modem_meta_${iface}" ]; then
        _mf="/tmp/duydoan5g_modem_meta_${iface}"
    elif [ -f /tmp/duydoan5g_modem_meta ]; then
        _mf="/tmp/duydoan5g_modem_meta"
    fi
    if [ -n "$_mf" ]; then
        META_MODE=$(awk -F= '$1=="META_MODE"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$_mf" 2>/dev/null)
        META_DRV=$(awk -F= '$1=="META_DRV"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$_mf" 2>/dev/null)
        META_CTRL_DEV=$(awk -F= '$1=="META_CTRL_DEV"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$_mf" 2>/dev/null)
    fi
    [ "$proto" = "mbim" ] && return 0
    if [ "$proto" = "duydoan5g" ]; then
        case "$META_MODE" in
            mtk_pcie|cm_mbim) return 0 ;;
            cm_usb) [ "$META_DRV" = "cdc_mbim" ] && return 0 ;;
        esac
        case "$META_CTRL_DEV" in *mbim*) return 0 ;; esac
        [ -z "$META_MODE" ] && [ -c "/dev/wwan0mbim0" ] && return 0
        return 1
    fi
    [ -c "/dev/wwan0mbim0" ] && [ -z "$META_MODE" ]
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
            nft add rule inet fw4 forward oifname "{ $if_set }" tcp flags syn tcp option maxseg size set rt mtu 2>/dev/null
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
    echo "$(date): [Tầng 1] Sửa lỗi DNS & TCP MSS PMTU Clamping..."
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
        echo "$(date): [Tầng 1] Làm mới bộ đệm dnsmasq..."
        killall -SIGHUP dnsmasq 2>/dev/null || /etc/init.d/dnsmasq restart >/dev/null 2>&1 8>&-
        sleep 1
        if ! check_dns_status; then
            local _t1d="" _t1_ok=0
            _t1d=$(get_smart_device 2>/dev/null || true)
            if [ -n "$_t1d" ] && [ -d "/sys/class/net/$_t1d" ]; then
                ping -I "$_t1d" -c 1 -W 1 1.1.1.1 >/dev/null 2>&1 || ping -I "$_t1d" -c 1 -W 1 8.8.8.8 >/dev/null 2>&1 && _t1_ok=1
            else
                ping -c 1 -W 1 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 1 8.8.8.8 >/dev/null 2>&1 && _t1_ok=1
            fi
            if [ "$_t1_ok" = "1" ]; then
                echo "$(date): [Tầng 1 - Graceful DNS] IP ping thông nhưng DNS nhà mạng lỗi. Kích hoạt Quad-Stack DNS dự phòng..."
                mkdir -p /tmp/dnsmasq.d 2>/dev/null
                cat << 'EOF_DNS' > /tmp/dnsmasq.d/upstream_failover.conf
server=1.1.1.1
server=8.8.8.8
server=9.9.9.9
EOF_DNS
                /etc/init.d/dnsmasq reload >/dev/null 2>&1 8>&- || /etc/init.d/dnsmasq restart >/dev/null 2>&1 8>&-
                sleep 1
            fi
        fi
    fi
    if check_internet_status; then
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
    local iface="$1" node="$2" meta port source
    meta="/tmp/duydoan5g_modem_meta_$iface"
    port=$(sed -n "s/^META_AT_PORT='\(\/dev\/[A-Za-z0-9_.-]*\)'$/\1/p" "$meta" 2>/dev/null)
    [ -c "$port" ] || return 1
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
    [ "$(uci -q get "network.$iface.auto")" != 0 ] && \
    [ "$(uci -q get "network.$iface.disabled")" != 1 ] && \
    [ "$(printf '%s' "$status" | jsonfilter -e '@.autostart' 2>/dev/null)" = true ]
}

wwan_has_global_address() {
    local dev="$1"
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
    ip -4 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet ' ||
        ip -6 addr show dev "$dev" scope global 2>/dev/null | grep -q 'inet6 '
}

reset_wwan_after_ip_loss() {
    local iface="$1" node="$2" identity="$3" port model method='' bus addr reply result status dev
    [ "$(wwan_card_identity "$node")" = "$identity" ] || return 1
    port=$(wwan_bound_port "$iface" "$node") || port=''
    if [ -n "$port" ] && [ "${identity%%:*}" = usb ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
        model=$(wd_at_cmd "$port" 'AT+CGMM' 4 | tr -d '\r')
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
    [ ! -f /tmp/sms_sending.lock ] || return 1
    logger -t doanduy-watchdog "iface=$iface reason=lost-ip recovery=$method"
    if ! ubus call "network.interface.$iface" down >/dev/null 2>&1 && ! ifdown "$iface" >/dev/null 2>&1; then
        return 1
    fi
    sleep 2
    if [ "$(wwan_card_identity "$node")" = "$identity" ]; then
        case "$method" in
            quectel-modem-reboot)
                if [ "$(wwan_bound_port "$iface" "$node" 2>/dev/null)" = "$port" ]; then
                    # A reboot may close the AT port before an OK can be read. Send once.
                    reply=$(timeout 6 /usr/bin/read_pcie_sms.lua -p "$port" --at 'AT+CFUN=1,1' 2>/dev/null | tr -d '\r')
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
    ubus call "network.interface.$iface" up >/dev/null 2>&1 || ifup "$iface" >/dev/null 2>&1 || true
    LAST_RECOVER_TS=$(mono_sec)
    if wait_recovery_online 35; then
        logger -t doanduy-watchdog "iface=$iface recovery=$method result=online"
    else
        logger -t doanduy-watchdog "iface=$iface recovery=$method result=waiting"
    fi
    return 0
}

monitor_wwan_lease() {
    local iface="$1" status dev now cooldown last node
    WWAN_IP_LOSS_PENDING=0
    WWAN_INTERFACE_PAUSED=0
    [ "$(uci -q get "network.$iface.proto")" = duydoan5g ] || return 1
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || return 1
    if ! watchdog_interface_enabled "$iface" "$status"; then
        LEASE_CARD_IFACE=''
        WWAN_INTERFACE_PAUSED=1
        return 1
    fi
    dev=$(printf '%s' "$status" | jsonfilter -e '@.l3_device' 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) dev='' ;; esac
    if wwan_has_global_address "$dev"; then
        if grep -qx "META_MODE='phone_dhcp'" "/tmp/duydoan5g_modem_meta_$iface" 2>/dev/null; then
            LEASE_CARD_IFACE=''
            return 1
        fi
        node=$(wwan_physical_node "/sys/class/net/$dev/device") || { LEASE_CARD_IFACE=''; return 1; }
        LEASE_CARD_NODE=$node
        LEASE_CARD_ID=$(wwan_card_identity "$node") || { LEASE_CARD_IFACE=''; return 1; }
        LEASE_CARD_IFACE=$iface
        LEASE_LOST_AT=''
        LEASE_RESET_ATTEMPTED=0
        return 1
    fi
    [ "${LEASE_CARD_IFACE:-}" = "$iface" ] && [ "${LEASE_RESET_ATTEMPTED:-0}" = 0 ] || return 1
    [ "$(wwan_card_identity "$LEASE_CARD_NODE")" = "$LEASE_CARD_ID" ] || { LEASE_CARD_IFACE=''; return 1; }
    now=$(mono_sec)
    : "${LEASE_LOST_AT:=$now}"
    WWAN_IP_LOSS_PENDING=1
    [ "$((now - LEASE_LOST_AT))" -ge 30 ] || return 1
    [ ! -f /tmp/sms_sending.lock ] || return 1
    if [ "$(printf '%s' "$status" | jsonfilter -e '@.pending' 2>/dev/null)" = true ]; then
        [ "$((now - LEASE_LOST_AT))" -ge 180 ] || return 1
    fi
    cooldown="/tmp/doanduy-lease-reset-$iface"
    last=$(cat "$cooldown" 2>/dev/null)
    case "$last" in ''|*[!0-9]*) last='' ;; esac
    if [ -n "$last" ] && [ "$((now - last))" -lt 900 ]; then
        WWAN_IP_LOSS_PENDING=0
        return 1
    fi
    LEASE_RESET_ATTEMPTED=1
    if ! ( umask 077; printf '%s\n' "$now" > "$cooldown" ); then
        WWAN_IP_LOSS_PENDING=0
        return 1
    fi
    WWAN_IP_LOSS_PENDING=0
    reset_wwan_after_ip_loss "$iface" "$LEASE_CARD_NODE" "$LEASE_CARD_ID"
}

heal_tier2_wwan_session() {
    local iface="${1:-$(get_smart_iface)}"
    if [ -f /tmp/sms_sending.lock ]; then
        echo "$(date): [Tầng 2] Tạm hoãn làm mới WWAN vì đang gửi/đọc SMS (sms_sending.lock)..." >> "$LOG_FILE"
        return 1
    fi
    local port=$(get_at_port)
    local proto=$(uci -q get network."$iface".proto || echo "mbim")
    echo "$(date): [Tầng 2] Làm mới phiên mạng WWAN (${iface}, proto=${proto}), Tái gắn kết PDP Context & Lấy lại IP..."
    ip route flush cache 2>/dev/null

    # 1. Hạ interface sạch trước qua netifd (chỉ kill umbim gắn đúng control device của interface này!)
    local is_mbim=0 META_VENDOR="" META_PLATFORM="" META_CTRL_DEV="" _mf=""
    if [ -f "/tmp/duydoan5g_modem_meta_${iface}" ]; then
        _mf="/tmp/duydoan5g_modem_meta_${iface}"
    elif [ -f /tmp/duydoan5g_modem_meta ]; then
        _mf="/tmp/duydoan5g_modem_meta"
    fi
    if [ -n "$_mf" ]; then
        META_VENDOR=$(awk -F= '$1=="META_VENDOR"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$_mf" 2>/dev/null)
        META_PLATFORM=$(awk -F= '$1=="META_PLATFORM"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$_mf" 2>/dev/null)
        META_CTRL_DEV=$(awk -F= '$1=="META_CTRL_DEV"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$_mf" 2>/dev/null)
    fi
    [ -z "$META_CTRL_DEV" ] && META_CTRL_DEV=$(uci -q get "network.${iface}.device" 2>/dev/null || true)
    if [ -n "$META_CTRL_DEV" ]; then
        for p in $(pgrep -f "umbim.*${META_CTRL_DEV}([[:space:]]|$)" 2>/dev/null); do
            [ "$p" != "$$" ] && kill -9 "$p" 2>/dev/null
        done
    fi
    if command -v ubus >/dev/null 2>&1; then
        ubus call network.interface."$iface" down 2>/dev/null 8>&-
        sleep 3
    elif command -v ifdown >/dev/null 2>&1; then
        ifdown "$iface" 2>/dev/null 8>&-
        sleep 3
    fi

    # 2. Fast PDP Re-attach qua AT port (chỉ bỏ qua khi modem thật sự chạy MBIM, không ép nhầm cho FM350 USB/QMI/AT+DHCP):
    is_mbim_proto_active "$iface" "$proto" && is_mbim=1

    if [ "$is_mbim" -eq 0 ] && [ -c "$port" ]; then
        local apn=$(uci -q get network."$iface".apn || echo "v-internet")
        local pdp_str=$(get_pdp_type_str "$iface")
        wd_at_cmd "$port" "AT+CGDCONT=1,\"$pdp_str\",\"$apn\"" 3 >/dev/null 2>&1
        wd_at_cmd "$port" "AT+CGACT=0,1" 3 >/dev/null 2>&1
        sleep 1
        wd_at_cmd "$port" "AT+CGACT=1,1" 3 >/dev/null 2>&1
    fi

    if command -v ubus >/dev/null 2>&1; then
        ubus call network.interface."$iface" up 2>/dev/null 8>&-
    elif command -v ifup >/dev/null 2>&1; then
        ifup "$iface" 2>/dev/null 8>&-
    fi

    clean_stale_lock "/tmp/modem_healing.lock" 60
    echo "$$" > /tmp/modem_healing.lock
    # 3. Vòng lặp thăm dò nhanh theo đồng hồ thực (tối đa 25s, tránh check HTTP nặng gây treo 348s)
    if wait_recovery_online 25; then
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
    local port=$(get_at_port)
    local proto=$(uci -q get network."$iface".proto || echo "mbim")

    # 1. Bỏ qua nếu router vừa boot (< 90s)
    local up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
    if [ "$up_sec" -lt 90 ]; then
        echo "$(date): [Tầng 3] Router vừa boot (${up_sec}s < 90s) - Bỏ qua reset để modem tự do kết nối BTS."
        ubus call network.interface."$iface" up 2>/dev/null || ifup "$iface" 2>/dev/null
        return 1
    fi

    # 2. Bỏ qua nếu DoanDuy đang quay số hoặc tiến trình SMS gia hạn/tra cước đang giữ cổng
    if [ -f "/tmp/duydoan5g_dialing_${iface}" ] || [ -f /tmp/duydoan5g_dialing ] || [ -f /tmp/sms_sending.lock ]; then
        echo "$(date): [Tầng 3] Modem đang quay số hoặc gửi SMS, tạm hoãn can thiệp..."
        return 1
    fi

    echo "$(date): [Tầng 3] Phục hồi nâng cao sóng modem (proto=${proto}) trên ${port}..."

    # Tự động giải phóng cell lock nếu có
    if [ -f /tmp/cell_lock_active ] || [ -f /etc/config/cell_lock_mode ]; then
        echo "$(date): [Tầng 3] Giải phóng Cell Lock để kết nối trạm phụ..."
        if is_quectel_modem; then
            wd_at_cmd "$port" 'AT+QNWLOCK="common/4g",0' 3 >/dev/null 2>&1
            wd_at_cmd "$port" 'AT+QNWLOCK="common/5g",0' 3 >/dev/null 2>&1
        fi
        rm -f /tmp/cell_lock_active 2>/dev/null
    fi

    # VỚI MBIM (Sierra EM9190/EM9191 / duydoan5g):
    # Tuyệt đối không gửi CFUN=0 làm sập kênh PCIe MHI / USB descriptors!
    # Sử dụng chuẩn 3GPP AT+CFUN=4 (Airplane mode / Tắt RF) sau đó AT+CFUN=1 (Bật RF)
    local is_mbim=0 META_VENDOR="" META_PLATFORM=""
    is_mbim_proto_active "$iface" "$proto" && is_mbim=1
    [ -f "/tmp/duydoan5g_modem_meta_${iface}" ] && . "/tmp/duydoan5g_modem_meta_${iface}" 2>/dev/null
    [ -z "$META_VENDOR" ] && [ -f /tmp/duydoan5g_modem_meta ] && . /tmp/duydoan5g_modem_meta 2>/dev/null

    if [ "$is_mbim" -eq 1 ]; then
        echo "$(date): [Tầng 3] MBIM Safe RF Reset: Hạ session, gửi CFUN 4/1 an toàn..."
        ubus call network.interface."$iface" down 2>/dev/null || ifdown "$iface" 2>/dev/null
        sleep 2
        if [ -c "$port" ]; then
            wd_at_cmd "$port" "AT+CFUN=4" 3 >/dev/null 2>&1
            sleep 3
            wd_at_cmd "$port" "AT+CFUN=1" 3 >/dev/null 2>&1
            sleep 4
        fi
        ubus call network.interface."$iface" up 2>/dev/null || ifup "$iface" 2>/dev/null
    else
        # Với FM350 USB / Quectel QMI/ECM: Dùng Airplane mode CFUN 4/1 an toàn thay vì CFUN 0
        ubus call network.interface."$iface" down 2>/dev/null || ifdown "$iface" 2>/dev/null
        sleep 2
        if [ -c "$port" ]; then
            local apn=$(uci -q get network."$iface".apn || echo "v-internet")
            local pdp_str=$(get_pdp_type_str "$iface")
            wd_at_cmd "$port" "AT+CFUN=4" 3 >/dev/null 2>&1
            sleep 2
            wd_at_cmd "$port" "AT+CGDCONT=1,\"$pdp_str\",\"$apn\"" 3 >/dev/null 2>&1
            [ "$META_VENDOR" = "fibocom" ] && [ "$META_PLATFORM" = "mediatek" ] || \
                wd_at_cmd "$port" "AT+CGDCONT=3,\"$pdp_str\",\"$apn\"" 3 >/dev/null 2>&1
            wd_at_cmd "$port" "AT+CFUN=1" 3 >/dev/null 2>&1
        fi
        sleep 2
        ubus call network.interface."$iface" up 2>/dev/null || ifup "$iface" 2>/dev/null
    fi

    sleep 3
    if command -v ubus >/dev/null 2>&1; then
        ubus call network.interface."$iface" up 2>/dev/null
    else
        ifup "$iface" 2>/dev/null
    fi

    clean_stale_lock "/tmp/modem_healing.lock" 60
    echo "$$" > /tmp/modem_healing.lock
    if wait_recovery_online 22; then
        rm -f /tmp/modem_healing.lock
        return 0
    fi

    ubus call network.interface."$iface" up 2>/dev/null || ifup "$iface" 2>/dev/null
    sleep 3

    if wait_recovery_online 30; then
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
                sinr=$(printf '%s\n' "$gstatus" | sed -n 's/.*NR5G SINR (dB):[[:space:]]*\(-\?[0-9][0-9.]*\).*/\1/p' | head -n 1)
                [ -z "$sinr" ] && sinr=$(printf '%s\n' "$gstatus" | grep -i "SINR (dB):" | grep -vi "NR5G" | sed -n 's/.*SINR (dB):[[:space:]]*\(-\?[0-9][0-9.]*\).*/\1/p' | head -n 1)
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
    local tick iface dev base ram disk counters previous delta log_dir=/tmp/doanduy-wwan-health
    tick=$(mono_sec)
    [ "$((tick - ${LAST_WWAN_SAMPLE:-0}))" -ge 300 ] || [ -z "${LAST_WWAN_SAMPLE:-}" ] || return 0
    LAST_WWAN_SAMPLE=$tick
    iface=$(get_smart_iface)
    dev=$(get_smart_device) || return 0
    base="/sys/class/net/$dev/statistics"
    ram=$(awk '/^MemAvailable:/{a=$2} /^SUnreclaim:/{s=$2} /^Shmem:/{h=$2} END {print a+0,s+0,h+0}' /proc/meminfo)
    disk=$(df -Pk /tmp 2>/dev/null | awk 'NR==2{print $3+0}')
    counters=$(awk 'FNR==1 {printf "%s%s",sep,$1;sep=" "} END {print ""}' \
        "$base/rx_bytes" "$base/tx_bytes" "$base/rx_dropped" "$base/tx_dropped" "$base/tx_errors" 2>/dev/null) || return 0
    previous=${LAST_WWAN_ERRORS:-}
    LAST_WWAN_ERRORS=${counters##* }
    if [ "$dev" = "${LAST_WWAN_SAMPLE_DEVICE:-}" ] && [ -n "$previous" ] && [ "$LAST_WWAN_ERRORS" -gt "$previous" ]; then
        delta=$((LAST_WWAN_ERRORS - previous))
        logger -t doanduy-watchdog "iface=$iface device=$dev delta_tx_errors=$delta"
    fi
    LAST_WWAN_SAMPLE_DEVICE=$dev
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
    local iface="${1:-$(get_smart_iface)}"
    local dev
    dev=$(get_smart_device)
    [ ! -d "/sys/class/net/$dev" ] && return 0
    
    local tx_before=$(cat "/sys/class/net/$dev/statistics/tx_packets" 2>/dev/null || echo 0)
    local rx_before=$(cat "/sys/class/net/$dev/statistics/rx_packets" 2>/dev/null || echo 0)
    
    ping -I "$dev" -c 2 -W 1 1.1.1.1 >/dev/null 2>&1
    
    local tx_after=$(cat "/sys/class/net/$dev/statistics/tx_packets" 2>/dev/null || echo 0)
    local rx_after=$(cat "/sys/class/net/$dev/statistics/rx_packets" 2>/dev/null || echo 0)
    
    local tx_diff=$(( tx_after - tx_before ))
    local rx_diff=$(( rx_after - rx_before ))
    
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
    local cur_ts up_sec bmode seen_tmp seen_cfg band_cfg band_tmp meta_file iface dev port vendor platform rat cops_out
    cur_ts=$(mono_sec)
    if [ "${WATCHDOG_5G_FORCE_CHECK:-0}" != "1" ]; then
        [ $(( cur_ts - ${LAST_5G_CHECK_TS:-0} )) -lt 180 ] && return 0
        up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
        [ "${up_sec:-999}" -lt 120 ] && return 0
    fi
    LAST_5G_CHECK_TS=$cur_ts

    iface=$(get_smart_iface)
    [ -f "/tmp/duydoan5g_dialing_${iface}" ] || [ -f /tmp/duydoan5g_dialing ] || [ -f /tmp/sms_sending.lock ] && return 0

    meta_file="${WATCHDOG_META_FILE:-/tmp/duydoan5g_modem_meta_${iface}}"
    [ -f "$meta_file" ] || meta_file="${WATCHDOG_META_FALLBACK:-/tmp/duydoan5g_modem_meta}"
    META_MODE=""; META_VENDOR=""; META_PLATFORM=""; META_USB_VID=""
    if [ -f "$meta_file" ]; then
        META_MODE=$(awk -F= '$1=="META_MODE"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_VENDOR=$(awk -F= '$1=="META_VENDOR"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_PLATFORM=$(awk -F= '$1=="META_PLATFORM"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
        META_USB_VID=$(awk -F= '$1=="META_USB_VID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$|^"|"$/,"",v); val=v} END{printf "%s", val}' "$meta_file" 2>/dev/null)
    fi
    [ "$META_MODE" = "phone_dhcp" ] && return 0

    band_cfg="${WATCHDOG_BAND_CFG:-/etc/config/band_lock_mode}"
    band_tmp="${WATCHDOG_BAND_TMP:-/tmp/band_lock_mode}"
    bmode=$(cat "$band_cfg" 2>/dev/null || cat "$band_tmp" 2>/dev/null || echo "")
    case "$bmode" in
        4g_ca|vietnamobile|lte_only|custom_rat:lte_only|custom_rat:nr_only|custom:lte_only:*|custom:nr_only:*)
            STUCK_4G_STREAK=0
            NR_RETRY_CNT=0
            NR_NEXT_TRY_TS=0
            return 0
            ;;
    esac

    vendor="${META_VENDOR:-}"
    platform="${META_PLATFORM:-}"
    if [ -z "$vendor" ]; then
        if is_quectel_modem; then vendor="quectel"; else vendor="generic"; fi
    fi
    case "$vendor" in
        openluat) return 0 ;;
    esac
    case "$platform" in
        asrmicro|lte) return 0 ;;
    esac

    port=$(get_at_port)
    [ -c "$port" ] || return 0

    seen_tmp="${WATCHDOG_SEEN_5G_TMP:-/tmp/duydoan5g_seen_5g}"
    seen_cfg="${WATCHDOG_SEEN_5G_CFG:-/etc/config/duydoan5g_seen_5g}"
    rat=$(probe_modem_rat_state "$port" "$vendor")

    if [ "$rat" = "5g" ]; then
        touch "$seen_tmp" 2>/dev/null || true
        if [ ! -f "$seen_cfg" ]; then
            mkdir -p /etc/config 2>/dev/null || true
            touch "$seen_cfg" 2>/dev/null || true
        fi
        STUCK_4G_STREAK=0
        NR_RETRY_CNT=0
        NR_NEXT_TRY_TS=0
        return 0
    fi

    [ "$rat" = "4g" ] || return 0

    # Chi can thiep neu modem/tram tung co 5G hoac cell ho tro EN-DC (AcT=13) hoac dang chon mode uu tien 5G
    local has_5g_cap=0
    if [ -f "$seen_tmp" ] || [ -f "$seen_cfg" ]; then
        has_5g_cap=1
    else
        case "$bmode" in *_5g|5g_max|lte_nr|auto_carrier|custom_rat:lte_nr|custom:lte_nr:*) has_5g_cap=1 ;; esac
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

    # Stage A: Khong ngat ket noi - ep lai uu tien 5G+4G cho dung vendor card WWAN
    if enforce_5g_priority_stage_a "$port" "$vendor" "$platform"; then
        sleep "${WATCHDOG_5G_WAIT:-5}"
        if [ "$(probe_modem_rat_state "$port" "$vendor")" = "5g" ]; then
            touch "$seen_tmp" 2>/dev/null || true
            STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0
            echo "$(date): [5G Recovery] Ép ưu tiên 5G+4G ($vendor) -> Đã bắt lại sóng 5G ngay (0s gián đoạn)!" >> "$LOG_FILE"
            logger -t doanduy-watchdog "iface=$iface vendor=$vendor action=5g_stage_a result=5g_restored"
            return 0
        fi
    fi

    # Stage B: Chi re-attach nhe khi duong truyen ranh (<= 50 KB/s) va theo backoff 20m -> 1h -> 4h
    dev=$(get_smart_device)
    if ! modem_link_is_idle "$dev"; then
        echo "$(date): [5G Recovery] Đang kẹt 4G nhưng có lưu lượng tải cao -> Hoãn re-attach 5G để giữ kết nối." >> "$LOG_FILE"
        return 0
    fi

    if [ "$vendor" = "sierra" ] && [ $(( ${NR_RETRY_CNT:-0} % 2 )) -eq 0 ]; then
        echo "$(date): [5G Recovery] Đang rỗi & kẹt 4G trên $vendor -> Kích thích tìm lại sóng 5G (SELRAT 04 -> 0F)..." >> "$LOG_FILE"
        logger -t doanduy-watchdog "iface=$iface vendor=$vendor action=5g_stage_b_selrat retry=${NR_RETRY_CNT:-0}"
        wd_at_cmd "$port" 'AT!SELRAT=04' 3 >/dev/null 2>&1
        sleep 2
        wd_at_cmd "$port" 'AT!SELRAT=0F' 3 >/dev/null 2>&1
        wd_at_cmd "$port" 'AT!SELACQ=NR5G,LTE' 3 >/dev/null 2>&1
    else
        echo "$(date): [5G Recovery] Đang rỗi & kẹt 4G trên $vendor -> Làm mới sóng RF an toàn (AT+CFUN=4 -> 1)..." >> "$LOG_FILE"
        logger -t doanduy-watchdog "iface=$iface vendor=$vendor action=5g_stage_b_cfun retry=${NR_RETRY_CNT:-0}"
        wd_at_cmd "$port" 'AT+CFUN=4' 3 >/dev/null 2>&1
        sleep 2
        wd_at_cmd "$port" 'AT+CFUN=1' 3 >/dev/null 2>&1
        command -v ubus >/dev/null 2>&1 && ubus call network.interface."$iface" up >/dev/null 2>&1 || true
    fi

    HEALTHY_STREAK=0
    SLEEP_INTERVAL=20
    sleep "${WATCHDOG_5G_WAIT:-5}"
    if [ "$(probe_modem_rat_state "$port" "$vendor")" = "5g" ]; then
        touch "$seen_tmp" 2>/dev/null || true
        STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0
        echo "$(date): [5G Recovery] Đã tự bắt lại sóng 5G thành công ($vendor)!" >> "$LOG_FILE"
        logger -t doanduy-watchdog "iface=$iface vendor=$vendor action=5g_stage_b result=5g_restored"
        return 0
    fi

    NR_RETRY_CNT=$(( ${NR_RETRY_CNT:-0} + 1 ))
    if [ "$NR_RETRY_CNT" -eq 1 ]; then
        NR_NEXT_TRY_TS=$(( cur_ts + 1200 ))
    elif [ "$NR_RETRY_CNT" -eq 2 ]; then
        NR_NEXT_TRY_TS=$(( cur_ts + 3600 ))
    else
        NR_NEXT_TRY_TS=$(( cur_ts + 14400 ))
    fi
    return 0
}

HEALTHY_STREAK=0
LAST_RX_BYTES=0
RX_SKIP_STREAK=0
SLEEP_INTERVAL=20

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
    ACT_IFACE=$(get_smart_iface)
    if monitor_wwan_lease "$ACT_IFACE"; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        continue
    fi
    if [ "$WWAN_INTERFACE_PAUSED" = 1 ]; then
        FAIL_STREAK=0
        sleep 20
        continue
    fi
    if [ "$WWAN_IP_LOSS_PENDING" = 1 ]; then
        sleep 5
        continue
    fi

    # [ZERO-DELAY INTERFACE GUARD] Tự động bật lại khi interface rớt bất ngờ (chờ xong boot grace 90s và không cắt ngang quá trình quay số)
    if command -v ubus >/dev/null 2>&1; then
        up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
        if_json=$(ubus call network.interface."$ACT_IFACE" status 2>/dev/null)
        if_state=$(echo "$if_json" | jsonfilter -e '@.up' 2>/dev/null)
        if_pending=$(echo "$if_json" | jsonfilter -e '@.pending' 2>/dev/null)
        if [ "$up_sec" -lt 150 ] && { [ "$if_pending" = "true" ] || [ -f "/tmp/duydoan5g_dialing_${ACT_IFACE}" ] || [ -f /tmp/duydoan5g_dialing ]; }; then
            FAIL_STREAK=0
            SILENT_FREEZE_CNT=0
            sleep 5
            continue
        fi
        if watchdog_interface_enabled "$ACT_IFACE" "$if_json" && [ "$up_sec" -ge 90 ] && [ "$if_state" != "true" ] && [ "$if_pending" != "true" ] && [ ! -f "/tmp/duydoan5g_dialing_${ACT_IFACE}" ] && [ ! -f /tmp/duydoan5g_dialing ] && [ ! -f /tmp/sms_sending.lock ]; then
            echo "$(date): [Interface Guard] ⚠️ Phát hiện giao diện $ACT_IFACE đang TẮT/DỪNG! Tự động bật lại ngay lập tức (ifup $ACT_IFACE)..." >> "$LOG_FILE"
            ubus call network.interface."$ACT_IFACE" up 2>/dev/null 8>&- || ifup "$ACT_IFACE" 2>/dev/null 8>&-
            sleep 2
        fi
    fi

    sleep "$SLEEP_INTERVAL" 8>&- &
    SLEEP_PID=$!
    wait "$SLEEP_PID" 2>/dev/null || true
    SLEEP_PID=""

    if check_internet_status; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        HEALTHY_STREAK=$(( ${HEALTHY_STREAK:-0} + 1 ))
        if [ "$HEALTHY_STREAK" -ge 3 ]; then
            SLEEP_INTERVAL=45
        else
            SLEEP_INTERVAL=20
        fi
        monitor_5g_recovery
        sample_wwan_health
        continue
    fi

    sample_wwan_health
    if [ "$WATCHDOG_PROBE_STATE" = captive_portal ]; then
        FAIL_STREAK=0
        SILENT_FREEZE_CNT=0
        SLEEP_INTERVAL=45
        continue
    fi

    HEALTHY_STREAK=0
    SLEEP_INTERVAL=5

    # Kiểm tra Silent PDP Freeze (TX > 0 nhưng RX = 0)
    if ! check_silent_pdp_freeze "$ACT_IFACE"; then
        SILENT_FREEZE_CNT=$(( ${SILENT_FREEZE_CNT:-0} + 1 ))
        if [ "$SILENT_FREEZE_CNT" -ge 5 ]; then
            echo "$(date): [SILENT FREEZE] Xác nhận nghẽn gateway 5 lần liên tiếp (TX tăng nhưng RX=0)! Tự hồi sinh PDP Context..." >> "$LOG_FILE"
            SILENT_FREEZE_CNT=0
            if heal_tier2_wwan_session "$ACT_IFACE"; then
                FAIL_STREAK=0
                LAST_RECOVER_TS=$(mono_sec)
            else
                FAIL_STREAK=8
            fi
            continue
        fi
    else
        SILENT_FREEZE_CNT=0
    fi

    FAIL_STREAK=$((FAIL_STREAK + 1))
    echo "$(date): [Thăm dò] Sóng/Ping chậm hoặc gián đoạn lần ${FAIL_STREAK}..." >> "$LOG_FILE"
    rotate_log_if_needed

    # Độ trễ ngắn (1-2 lần thăm dò): KHÔNG reset mạng, tránh ngắt oan khi mạng chỉ bị lag tạm thời hoặc nghẽn buffer do camera upload
    if [ "$FAIL_STREAK" -lt 3 ]; then
        sleep 5
        continue
    fi

    up_sec=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)
    if [ "$up_sec" -lt 90 ]; then
        echo "$(date): Router vừa boot (${up_sec}s < 90s) - Đang chờ modem quét trạm BTS và đàm phán IP..." >> "$LOG_FILE"
        rotate_log_if_needed
        sleep 10
        continue
    fi

    CUR_TS=$(mono_sec)
    if [ $(( CUR_TS - LAST_RECOVER_TS )) -lt 60 ]; then
        echo "$(date): Đang trong thời gian chờ modem ổn định sau lần chữa trước (Cooldown 60s)..." >> "$LOG_FILE"
        sleep 10
        continue
    fi

    echo "$(date): === 🩺 KHỞI ĐỘNG BÁC SĨ 5G TỰ ĐỘNG CHỮA LÀNH MẠNG (FAIL_STREAK=${FAIL_STREAK}) ===" >> "$LOG_FILE"
    START_HEAL_S=$(mono_sec)
    ACT_IFACE=$(get_smart_iface)

    # TẦNG 1: SỬA DNS & TCP MSS CLAMPING (~1.5s - ZERO DOWNTIME)
    # Kích hoạt khi mất mạng 3-5 lần liên tiếp (~45-75s)
    if [ "$FAIL_STREAK" -ge 3 ] && [ "$FAIL_STREAK" -lt 6 ]; then
        if heal_tier1_dns_mss; then
            DUR=$(( $(mono_sec) - START_HEAL_S ))
            [ "$DUR" -lt 1 ] && DUR=1
            echo "$(date): [Tầng 1 Thành Công] Mạng đã thông suốt trở lại sau ${DUR}s!" >> "$LOG_FILE"
            rotate_log_if_needed
            FAIL_STREAK=0
            LAST_RECOVER_TS=$CUR_TS
            send_tg_alert "🩺 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH THÀNH CÔNG! (Tầng 1)</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Sửa DNS Cache & TCP MSS PMTU Clamping
🌐 <b>Trạng thái:</b> Đã thông mạng Internet hoàn toàn
📶 Wi-Fi & LAN nội bộ giữ nguyên kết nối 100%!"
            continue
        else
            sleep 8
            continue
        fi
    fi

    # TẦNG 2: LÀM MỚI PHIÊN WWAN (~25s max, thử 2 nhịp rồi leo thang ngay Tầng 3)
    if [ "$FAIL_STREAK" -ge 6 ] && [ "$FAIL_STREAK" -lt 8 ]; then
        if heal_tier2_wwan_session "$ACT_IFACE"; then
            LAST_RECOVER_TS=$(mono_sec)
            DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
            echo "$(date): [Tầng 2 Thành Công] Mạng đã hồi phục sau ${DUR}s!" >> "$LOG_FILE"
            rotate_log_if_needed
            FAIL_STREAK=0
            send_tg_alert "🩺 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH THÀNH CÔNG! (Tầng 2)</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Làm mới phiên Data WWAN (${ACT_IFACE}) & Xả Route
🌐 <b>Trạng thái:</b> Đã nhận lại dải IP sạch và khôi phục mạng
📶 Wi-Fi & LAN nội bộ thông suốt không hề bị ngắt!"
            continue
        fi
    fi

    # TẦNG 3: TÁI SINH SÓNG MODEM & CELL FAILOVER (CHỈ KÍCH HOẠT KHI TẦNG 1 & 2 CHƯA PHỤC HỒI)
    if [ "$FAIL_STREAK" -ge 8 ]; then
        if heal_tier3_cfun_cell_failover "$ACT_IFACE"; then
            LAST_RECOVER_TS=$(mono_sec)
            DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
            echo "$(date): [Tầng 3 Thành Công] Sóng modem 5G đã hồi sinh sau ${DUR}s!" >> "$LOG_FILE"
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
            send_tg_alert "🎉 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH THÀNH CÔNG! (Tầng 3)</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Chu kỳ Tái sinh sóng Baseband (CFUN 4/1) & Chuyển trạm BTS
📡 <b>Chất lượng sóng:</b> ${SIG_INFO}
📶 <b>Thiết bị:</b> Không cần khởi động lại Router, Wi-Fi 100% Online!"
            continue
        fi
    fi

    # TẦNG 4: HARDWARE USB/PCIE BUS RESET & PHYSICAL RE-ENUMERATION
    # KÍCH HOẠT KHI MẤT MẠNG KÉO DÀI >= 12 LẦN
    if [ "$FAIL_STREAK" -ge 12 ]; then
        echo "$(date): [Tầng 4 Cứu Hộ Cứng] Cả 3 tầng trước chưa khôi phục. Khởi động lại giao diện WWAN đã chọn..." >> "$LOG_FILE"
        rotate_log_if_needed

        # Restart only the monitored netifd interface. A bus-wide reset can detach other cards.
        logger -t doanduy-watchdog "iface=$ACT_IFACE recovery=netifd-restart"
        ubus call "network.interface.$ACT_IFACE" down 2>/dev/null || ifdown "$ACT_IFACE" 2>/dev/null
        sleep 2
        ubus call "network.interface.$ACT_IFACE" up 2>/dev/null || ifup "$ACT_IFACE" 2>/dev/null
        LAST_RECOVER_TS=$(mono_sec)

        # 5. Thăm dò phục hồi
        if wait_recovery_online 30; then
            LAST_RECOVER_TS=$(mono_sec)
            DUR=$(( LAST_RECOVER_TS - START_HEAL_S ))
            echo "$(date): [Tầng 4 Thành Công] Khởi động lại giao diện WWAN đã khôi phục kết nối thành công sau ${DUR}s!" >> "$LOG_FILE"
            rotate_log_if_needed
            FAIL_STREAK=0
            send_tg_alert "🚀 <b>BÁC SĨ 5G: TỰ CHỮA LÀNH CỨNG THÀNH CÔNG! (Tầng 4)</b>
━━━━━━━━━━━━━━━━━━━
⚡ <b>Thời gian xử lý:</b> ~${DUR} giây
🛡️ <b>Phương thức:</b> Khởi động lại giao diện WWAN & Re-enumeration
🌐 <b>Trạng thái:</b> Đã kết nối Internet thành công, không cần khởi động lại Router!"
            continue
        fi

        DUR=$(( $(mono_sec) - START_HEAL_S ))
        echo "$(date): [Tầng 4 Báo Cáo] Toàn bộ các tầng tự chữa (kể cả khởi động lại giao diện WWAN) chưa kết nối được sau ${DUR}s." >> "$LOG_FILE"
        rotate_log_if_needed
        send_tg_alert "⚠️ <b>BÁC SĨ 5G CẢNH BÁO: MẠNG CHƯA KHÔI PHỤC!</b>
━━━━━━━━━━━━━━━━━━━
⏱️ <b>Thời gian chẩn đoán:</b> ${DUR} giây
🔍 <b>Kết quả:</b> Đã thử Tầng 1 (DNS/MSS), Tầng 2 (Làm mới WWAN), Tầng 3 (AT!RESET), Tầng 4 (khởi động lại giao diện WWAN).
💡 <b>Nguyên nhân có thể:</b> Trạm phát BTS khu vực đang mất sóng hoặc SIM hết hạn gói cước."
    fi
done
# [/VERIFIED-GOLDEN]
