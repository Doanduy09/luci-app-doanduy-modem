#!/bin/sh
# [VERIFIED-GOLDEN: part3-supervised-5g-dialer | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Supervised Netifd Dialer (MBIM/QMI/DHCP)
. /lib/functions.sh
. /lib/netifd/netifd-proto.sh

interface="$1"
apn="${2:-v-internet}"
pdptype="${3:-ipv4v6}"
mtu="${4:-1460}"
metric="${5:-10}"
pincode="$6"
username="$7"
password="$8"
auth="$9"
shift 9 2>/dev/null || shift $#
delay="${1:-0}"
user_pdp_index="$2"
force_apn="${3:-0}"
user_device="$4"

[ -n "$interface" ] || exit 1
if [ -n "${DUYDOAN5G_CRED_FILE:-}" ] && [ -f "$DUYDOAN5G_CRED_FILE" ]; then
    _cf_val() { awk -F= -v k="$1" '$1==k{print substr($0,index($0,"=")+1); exit}' "$DUYDOAN5G_CRED_FILE" 2>/dev/null; }
    [ -z "$pincode" ] && pincode=$(_cf_val pincode)
    [ -z "$username" ] && username=$(_cf_val username)
    [ -z "$password" ] && password=$(_cf_val password)
    rm -f "$DUYDOAN5G_CRED_FILE" 2>/dev/null
    unset DUYDOAN5G_CRED_FILE
fi
[ -z "$pincode" ] && pincode=$(uci -q get "network.${interface}.pincode" 2>/dev/null)
[ -z "$username" ] && username=$(uci -q get "network.${interface}.username" 2>/dev/null)
[ -z "$password" ] && password=$(uci -q get "network.${interface}.password" 2>/dev/null)
[ -z "$user_device" ] && user_device=$(uci -q get "network.${interface}.device" 2>/dev/null)

sanitize_at_val() { printf '%s' "$1" | tr -d '"\r\n;\\'; }
apn=$(sanitize_at_val "$apn")
username=$(sanitize_at_val "$username")
password=$(sanitize_at_val "$password")
pincode=$(printf '%s' "$pincode" | tr -cd '0-9')
user_device=$(printf '%s' "$user_device" | tr -cd 'a-zA-Z0-9._:/-')

case "$mtu" in ''|*[!0-9]*) mtu=1460 ;; esac
[ "$mtu" -lt 1280 ] && mtu=1280
[ "$mtu" -gt 1500 ] && mtu=1500
case "$metric" in ''|*[!0-9]*) metric=10 ;; esac
case "$delay" in ''|*[!0-9]*) delay=0 ;; esac
case "$user_pdp_index" in ''|*[!0-9]*) user_pdp_index="" ;; esac
[ "$force_apn" = "1" ] || force_apn=0

WWAN_SYSFS=/sys
mkdir -p /var/lock /var/run
run_to() {
    local secs="$1"
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$secs" "$@"
        return $?
    fi
    "$@" 7>&- 8>&- &
    local cpid=$! w=0 rc=0
    while kill -0 "$cpid" 2>/dev/null; do
        if [ "$w" -ge "$secs" ]; then
            kill -TERM "$cpid" 2>/dev/null || true
            sleep 1
            kill -KILL "$cpid" 2>/dev/null || true
            wait "$cpid" 2>/dev/null || true
            return 124
        fi
        sleep 1
        w=$((w + 1))
    done
    wait "$cpid" 2>/dev/null
    rc=$?
    return "$rc"
}
acquire_fd_lock() {
    local fd="$1" secs="${2:-10}" w=0
    command -v flock >/dev/null 2>&1 || return 1
    while [ "$w" -lt "$secs" ]; do
        flock -x -n "$fd" 2>/dev/null && return 0
        sleep 1
        w=$((w + 1))
    done
    return 1
}
exec 8>"/var/lock/duydoan5g_${interface}.lock"
acquire_fd_lock 8 10 || {
    logger -t duydoan5g "A dialer already owns $interface"
    exit 1
}

PID_FILE="/var/run/duydoan5g_${interface}.pid"
UDHCPC_PID_FILE="/var/run/duydoan5g_udhcpc_${interface}.pid"
printf '%s\n' "$$" > "$PID_FILE" 2>/dev/null || true
DIALING_FLAG="/tmp/duydoan5g_dialing_${interface}"
PIN_FLAG="/var/run/duydoan5g_pin_${interface}"
STOP_REQ=0
QMI_CID4=""
QMI_HANDLE4=""
QMI_CID6=""
QMI_HANDLE6=""
UDHCPC_PID=""
UDHCPC_START=""
ODHCP6C_PID=""
ODHCP6C_START=""
UMBIM_ACTIVE=0
UMBIM_TID=""
UMBIM_LAST_V4=""
UMBIM_LAST_V6=""
MBIM_LAST_FAIL_STAGE=""
MBIM_LAST_FAIL_RC=""
AT_DIAL_ACTIVE=0
CTRL_DEV=""
IFNAME=""
NET_DRV=""
MODE=""
AT_PORT=""
ATI_INFO=""
USB_VID=""
USB_PID=""
MODEM_VENDOR="unknown"
MODEM_PLATFORM="qualcomm"
MODEM_PDP_IDX="1"

stop_pid_graceful() {
    local p="$1" exp="$2"
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null || return 0
    if [ -n "$exp" ] && [ -r "/proc/$p/stat" ]; then
        [ "$(awk '{print $22}' "/proc/$p/stat" 2>/dev/null)" = "$exp" ] || return 0
    fi
    kill -TERM "$p" 2>/dev/null || true
    local w=0
    while [ "$w" -lt 8 ]; do
        kill -0 "$p" 2>/dev/null || return 0
        sleep 1
        w=$((w + 1))
    done
    if [ -n "$exp" ] && [ -r "/proc/$p/stat" ]; then
        [ "$(awk '{print $22}' "/proc/$p/stat" 2>/dev/null)" = "$exp" ] || return 0
    fi
    kill -KILL "$p" 2>/dev/null || true
}

cleanup_and_exit() {
    trap '' TERM INT HUP
    STOP_REQ=1
    rm -f "$DIALING_FLAG"
    [ -z "$QMI_CID4$QMI_CID6" ] || stop_qmi_sessions
    stop_pid_graceful "$UDHCPC_PID" "$UDHCPC_START"
    stop_pid_graceful "$ODHCP6C_PID" "$ODHCP6C_START"
    if [ "$UMBIM_ACTIVE" = "1" ] && [ -n "$UMBIM_TID" ] && [ -c "$CTRL_DEV" ]; then
        timeout 4 umbim -t "$UMBIM_TID" -d "$CTRL_DEV" disconnect >/dev/null 2>&1 || true
    fi
    if [ "$AT_DIAL_ACTIVE" = "1" ]; then
        at_hangup
    fi
    rm -f "$UDHCPC_PID_FILE" "$PID_FILE"
    exec 7>&- 2>/dev/null || true
    exec 8>&- 2>/dev/null || true
    exit 0
}
trap 'cleanup_and_exit' TERM INT HUP

if [ "$delay" -gt 0 ]; then
    d=0
    while [ "$d" -lt "$delay" ] && [ "$STOP_REQ" = "0" ]; do
        sleep 1
        d=$((d + 1))
    done
fi

bind_usb_option_driver() {
    local opt_new_id="/sys/bus/usb-serial/drivers/option1/new_id"
    [ -w "$opt_new_id" ] || return 0
    local udev udev_real vid pid bound=0
    for udev in /sys/bus/usb/devices/*; do
        [ -r "$udev/idVendor" ] && [ -r "$udev/idProduct" ] || continue
        udev_real=$(readlink -f "$udev" 2>/dev/null)
        [ -d "$udev_real" ] || continue
        vid=$(tr 'A-F' 'a-f' < "$udev/idVendor" 2>/dev/null)
        pid=$(tr 'A-F' 'a-f' < "$udev/idProduct" 2>/dev/null)
        case "${vid}:${pid}" in
            305a:1421|2dee:4d23|2dee:4d38|3466:3301|2c7c:8101|2c7c:0457|3763:3c93|\
            1782:4038|1782:4039|1782:4040|1782:4056|1782:4057|1782:4058|05c6:90d5)
                # Guard: never hijack already-bound DM/GPS/flash serial ports
                if ! find "$udev_real" -maxdepth 3 -name 'ttyUSB*' 2>/dev/null | grep -q .; then
                    logger -t duydoan5g "Binding option1 serial driver for USB ${vid}:${pid}"
                    echo "$vid $pid" > "$opt_new_id" 2>/dev/null && bound=1 || true
                fi
                ;;
        esac
    done
    [ "$bound" = "1" ] && sleep 1
    return 0
}

wake_hardware() {
    local f
    for f in /sys/bus/pci/devices/*/power/control /sys/bus/mhi/devices/*/power/control; do
        [ -f "$f" ] && echo on > "$f" 2>/dev/null || true
    done
    for f in /sys/bus/usb/devices/*/bConfigurationValue; do
        [ -f "$f" ] && [ -z "$(cat "$f" 2>/dev/null)" ] && echo 1 > "$f" 2>/dev/null || true
    done
    bind_usb_option_driver
}

detach_bridge_master() {
    [ -L "/sys/class/net/$IFNAME/master" ] && ip link set dev "$IFNAME" nomaster 2>/dev/null || true
}

netdev_driver() {
    local drv_path
    drv_path=$(readlink -f "/sys/class/net/$1/device/driver" 2>/dev/null)
    [ -n "$drv_path" ] && echo "${drv_path##*/}"
}

is_real_wwan_netdev() {
    local name="$1" real_path drv
    [ -n "$name" ] && [ -d "/sys/class/net/$name" ] || return 1
    case "$name" in
        lo|br-*|lan*|wan*|wlan*|phy*|mhi_swip*|erspan*|gre*|miireg) return 1 ;;
    esac
    real_path=$(readlink -f "/sys/class/net/$name" 2>/dev/null)
    case "$real_path" in
        */mhi*_IP_SW/*) return 1 ;;
    esac
    case "$name" in
        eth*)
            drv=$(netdev_driver "$name")
            case "$drv" in
                qmi_wwan|qmi_wwan_q|cdc_mbim|cdc_ncm|huawei_cdc_ncm|cdc_ether|rndis_host|sierra_net|cdc_subset|ipheth|GobiNet|mhi_net|mtk_t7xx|rmnet_nss)
                    return 0 ;;
                r8152|ax88179_178a|asix|nss-dp|igc|r8169|e1000e|stmmac|mvneta|mvpp2|mtk_soc_eth)
                    return 1 ;;
            esac
            case "$name" in
                eth0|eth1) return 1 ;;
            esac
            ;;
    esac
    return 0
}

heal_pcie_mhi_id() {
    local dev slot sys_sv sys_sd hw_ids hw_sv hw_sd w selected_slot ctrl_path
    case "$user_device" in
        ''|auto) selected_slot='' ;;
        pci:*) selected_slot="$user_device" ;;
        /dev/*) ctrl_path=$(control_sysfs "$user_device") || return 0
                selected_slot=$(physical_slot "$ctrl_path") || return 0 ;;
        *) selected_slot=$(netdev_slot "$user_device") || return 0 ;;
    esac
    for dev in /sys/bus/pci/drivers/mhi-pci-generic/0000:*; do
        [ -d "$dev" ] && [ -r "$dev/config" ] || continue
        slot="${dev##*/}"
        [ -z "$selected_slot" ] || [ "$selected_slot" = "pci:$slot" ] || continue
        [ -f "/tmp/.mhi_pcie_healed_${slot}" ] && continue
        sys_sv=$(tr 'A-F' 'a-f' < "$dev/subsystem_vendor" 2>/dev/null)
        sys_sd=$(tr 'A-F' 'a-f' < "$dev/subsystem_device" 2>/dev/null)
        hw_ids=$(hexdump -C -s 44 -n 4 "$dev/config" 2>/dev/null | awk 'NR==1 && NF>=5 {printf "0x%s%s 0x%s%s", tolower($3), tolower($2), tolower($5), tolower($4)}')
        [ -n "$hw_ids" ] || continue
        hw_sv="${hw_ids% *}"
        hw_sd="${hw_ids#* }"
        case "$hw_sv" in 0x[0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) continue ;; esac
        case "$hw_sd" in 0x[0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) continue ;; esac
        [ "$hw_sv" = "0x0000" ] || [ "$hw_sv" = "0xffff" ] && continue
        [ "$hw_sd" = "0x0000" ] || [ "$hw_sd" = "0xffff" ] && continue
        [ "${hw_sv}:${hw_sd}" = "${sys_sv}:${sys_sd}" ] && continue

        touch "/tmp/.mhi_pcie_healed_${slot}"
        logger -t duydoan5g "PCIe MHI $slot Mission-Mode ID ($hw_sv:$hw_sd) differs from boot ID ($sys_sv:$sys_sd); rescanning"
        echo "$slot" > /sys/bus/pci/drivers/mhi-pci-generic/unbind 2>/dev/null || true
        echo 1 > "/sys/bus/pci/devices/$slot/remove" 2>/dev/null || true
        sleep 1
        echo 1 > /sys/bus/pci/rescan 2>/dev/null || true
        w=0
        while [ "$w" -lt 8 ] && [ "$STOP_REQ" = "0" ]; do
            if [ -d /sys/class/net/mhi_hwip0 ] || [ -d /sys/class/net/wwan0 ] || [ -d /sys/class/net/rmnet_mhi0 ]; then
                [ -e /dev/wwan0qmi0 ] || [ -e /dev/wwan0mbim0 ] || [ -e /dev/mhi_QMI0 ] && break
            fi
            sleep 1
            w=$((w + 1))
        done
    done
}

physical_slot() {
    local node parent
    [ -e "$1" ] || return 1
    node=$(readlink -f "$1") || return 1
    while [ -n "$node" ] && [ "$node" != / ]; do
        if [ -r "$node/idVendor" ] && [ -r "$node/idProduct" ]; then
            printf 'usb:%s\n' "${node##*/}"
            return 0
        fi
        if [ -r "$node/vendor" ] && [ -r "$node/device" ]; then
            case "${node##*/}" in
                ????:??:??.?) printf 'pci:%s\n' "${node##*/}"; return 0 ;;
            esac
        fi
        parent=${node%/*}
        [ "$parent" != "$node" ] || break
        node=$parent
    done
    return 1
}

netdev_slot() {
    physical_slot "$WWAN_SYSFS/class/net/$1" && return 0
    physical_slot "$WWAN_SYSFS/class/net/$1/device"
}

control_sysfs() {
    local dev="$1" name="${1##*/}" class number major minor
    for class in usbmisc GobiQMI wwan mhi_uci mhi; do
        if [ -e "$WWAN_SYSFS/class/$class/$name" ]; then
            printf '%s\n' "$WWAN_SYSFS/class/$class/$name"
            return 0
        fi
    done
    number=$(stat -c '%t:%T' "$dev" 2>/dev/null) || return 1
    major=$(printf '%d' "0x${number%:*}" 2>/dev/null) || return 1
    minor=$(printf '%d' "0x${number#*:}" 2>/dev/null) || return 1
    [ -e "$WWAN_SYSFS/dev/char/$major:$minor" ] || return 1
    printf '%s\n' "$WWAN_SYSFS/dev/char/$major:$minor"
}

matches_user_device() {
    local requested="$user_device"
    case "$requested" in
        ''|auto) return 0 ;;
        usb:*|pci:*) [ "$requested" = "$3" ] ;;
        /dev/*) [ "$requested" = "$2" ] || {
            [ -c "$requested" ] && [ -n "$2" ] && [ "$(readlink -f "$requested")" = "$(readlink -f "$2")" ];
        } ;;
        *) [ "$requested" = "$1" ] ;;
    esac
}

resolve_netdev_from_ctrl() {
    local dev="$1" sys_base slot entry name sibling_drv candidate="" direct="" ambiguous=0
    sys_base=$(control_sysfs "$dev") || return 1
    slot=$(physical_slot "$sys_base") || slot=$(physical_slot "$sys_base/device") || return 1
    for entry in "$WWAN_SYSFS/class/net"/*; do
        name=${entry##*/}
        is_real_wwan_netdev "$name" || continue
        [ "$(netdev_slot "$name")" = "$slot" ] || continue
        matches_user_device "$name" "$dev" "$slot" || continue
        sibling_drv=$(netdev_driver "$name")
        case "$dev:$sibling_drv" in
            */cdc-wdm*:cdc_ncm|*/cdc-wdm*:huawei_cdc_ncm|*/cdc-wdm*:cdc_ether|*/cdc-wdm*:rndis_host) continue ;;
            *mbim*:qmi_wwan*|*MBIM*:qmi_wwan*|*qmi*:cdc_mbim|*QMI*:cdc_mbim) continue ;;
        esac
        if [ -e "$sys_base/device/net/$name" ]; then
            [ -z "$direct" ] || return 1
            direct=$name
        fi
        if [ -z "$candidate" ]; then
            candidate=$name
        else
            ambiguous=1
        fi
    done
    if [ -n "$direct" ]; then
        printf '%s\n' "$direct"
    elif [ "$ambiguous" = 0 ] && [ -n "$candidate" ]; then
        printf '%s\n' "$candidate"
    else
        return 1
    fi
}

detect_endpoint() {
    while [ "$STOP_REQ" = "0" ]; do
        IFNAME=""; CTRL_DEV=""; NET_DRV=""; MODE=""
        local entry d net drv

        # Resolve each control endpoint to a data link on the same physical card.
        for d in /dev/wwan*qmi* /dev/mhi_QMI* /dev/wwan*mbim* /dev/mhi_MBIM* /dev/cdc-wdm* /dev/qcqmi*; do
            [ -c "$d" ] || continue
            net=$(resolve_netdev_from_ctrl "$d") || continue
            drv=$(netdev_driver "$net")
            case "$drv:$d" in
                mtk_t7xx:*mbim*|mtk_t7xx:*MBIM*) MODE=mtk_pcie ;;
                cdc_mbim:*|*:*mbim*|*:*MBIM*) MODE=cm_mbim ;;
                *) MODE=cm_qmi ;;
            esac
            CTRL_DEV=$d; IFNAME=$net; NET_DRV=$drv
            return 0
        done

        # 5. USB ECM / NCM / RNDIS / SierraNet / HiLink / iPhone tether
        for entry in /sys/class/net/*; do
            [ -e "$entry" ] || continue
            net="${entry##*/}"
            is_real_wwan_netdev "$net" || continue
            matches_user_device "$net" "" "$(netdev_slot "$net")" || continue
            drv=$(netdev_driver "$net")
            case "$drv" in
                cdc_ncm|huawei_cdc_ncm|cdc_ether|rndis_host|sierra_net|cdc_subset|ipheth)
                    IFNAME="$net"; NET_DRV="$drv"; MODE="at_dhcp"
                    return 0
                    ;;
            esac
        done
        heal_pcie_mhi_id
        sleep 2
    done
    return 1
}

safe_at_once() {
    local port="$1" cmd="$2"
    [ -c "$port" ] && [ -n "$cmd" ] || return 1
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            (
                exec 7>&- 8>&-
                acquire_fd_lock 9 3 || exit 11
                export _MODEM_AT_LOCKED=1
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    run_to 3 /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null && exit 0
                fi
                if command -v sms_tool >/dev/null 2>&1; then
                    run_to 3 sms_tool -d "$port" at "$cmd" 2>/dev/null && exit 0
                fi
                exit 1
            ) 9>/var/lock/modem_at.lock 2>/dev/null
            return $?
            ;;
        *)
            (
                exec 7>&- 8>&-
                acquire_fd_lock 9 3 || exit 11
                export _MODEM_AT_LOCKED=1
                if command -v stty >/dev/null 2>&1; then
                    stty -F "$port" 115200 raw -echo -echoe -echok -echoctl -echoke -icrnl -onlcr 2>/dev/null || true
                elif command -v picocom >/dev/null 2>&1; then
                    local _tcache="/tmp/.tty_raw_${port##*/}" _tct=""
                    _tct=$(stat -c '%Z' "$port" 2>/dev/null || echo "1")
                    [ -n "$_tct" ] || _tct="1"
                    if [ "$(cat "$_tcache" 2>/dev/null)" != "$_tct" ]; then
                        if run_to 2 picocom --nolock --noreset --exit-after 100 -b 115200 -q "$port" </dev/null >/dev/null 2>&1; then
                            printf '%s\n' "$_tct" > "$_tcache" 2>/dev/null || true
                        fi
                    fi
                fi
                local out=""
                if command -v sms_tool >/dev/null 2>&1; then
                    out=$(run_to 2 sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    if [ -n "$out" ] && printf '%s\n' "$out" | tr -d '\r' | awk 'NF{last=$0} END{exit !(last ~ /^>[[:space:]]*$/)}' && ! printf '%s' "$out" | grep -qE '(^|[[:space:]])OK([[:space:]]|$)'; then
                        rm -f "/tmp/.tty_raw_${port##*/}" 2>/dev/null || true
                        command -v picocom >/dev/null 2>&1 && run_to 2 picocom --nolock --noreset --exit-after 100 -b 115200 -q "$port" </dev/null >/dev/null 2>&1 || true
                        printf '\033\r' > "$port" 2>/dev/null || true
                        run_to 1 socat -T0.2 "$port",raw,echo=0 /dev/null >/dev/null 2>&1 || sleep 1
                        out=$(run_to 2 sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    fi
                    [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                    # Fast-fail on silent non-AT USB ports (DM/NMEA) instead of stacking 3 tools per dead port
                    exit 1
                fi
                if command -v atinout >/dev/null 2>&1; then
                    out=$(printf '%s\r\n' "$cmd" | run_to 2 atinout - "$port" - 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                fi
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    out=$(run_to 2 /usr/bin/read_pcie_sms.lua -p "$port" --at "$cmd" 2>/dev/null)
                    [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
                fi
                exit 1
            ) 9>/var/lock/modem_at.lock 2>/dev/null
            return $?
            ;;
    esac
}

extract_cgpaddr_ipv4() {
    printf '%s\n' "$1" | tr -d '\r' | tr '," ' '\n' | awk '/^([0-9]{1,3}\.){3}[0-9]{1,3}$/ && $0 != "0.0.0.0" {print; exit}'
}

parse_global_ipv6_tokens() {
    printf '%s\n' "$1" | tr -d '\r' | tr '," ' '\n' | awk '
        /^[0-9A-Fa-f:]+:[0-9A-Fa-f:]+$/ && index($0, ":::") == 0 && $0 != "::" {
            low = tolower($0)
            if (low !~ /^fe[89ab]/ && low !~ /^ff/ && low !~ /^::/) { print; next }
        }
        /^([0-9]{1,3}\.){15}[0-9]{1,3}$/ {
            n = split($0, o, ".")
            if (n == 16) {
                valid = 1; nonzero_hi = 0
                for (i = 1; i <= 16; i++) {
                    if (o[i] + 0 > 255) { valid = 0; break }
                    if (i <= 8 && o[i] + 0 != 0) nonzero_hi = 1
                }
                if (valid && nonzero_hi && o[1] + 0 != 255 && !(o[1] + 0 == 254 && o[2] + 0 >= 128 && o[2] + 0 <= 191)) {
                    printf "%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x\n",
                        o[1],o[2],o[3],o[4],o[5],o[6],o[7],o[8],o[9],o[10],o[11],o[12],o[13],o[14],o[15],o[16]
                }
            }
        }
    '
}

extract_cgpaddr_ipv6() {
    parse_global_ipv6_tokens "$1" | head -n 1
}

extract_gtdns_ipv4() {
    printf '%s\n' "$1" | tr -d '\r' | tr '," ' '\n' | awk '/^([0-9]{1,3}\.){3}[0-9]{1,3}$/ && $0 != "0.0.0.0" {printf "%s ", $0}'
}

extract_gtdns_ipv6() {
    parse_global_ipv6_tokens "$1" | awk '{printf "%s ", $0}'
}

read_usb_ids_for_netdev() {
    USB_VID=""; USB_PID=""
    local base="" raw rel d
    for raw in "/sys/class/net/$IFNAME/device" "/sys/class/tty/${AT_PORT##*/}/device"; do
        base=$(readlink -f "$raw" 2>/dev/null)
        [ -d "$base" ] || continue
        for rel in "" "/.." "/../.." "/../../.."; do
            d="${base}${rel}"
            if [ -r "$d/idVendor" ] && [ -r "$d/idProduct" ]; then
                USB_VID=$(tr 'A-F' 'a-f' < "$d/idVendor" 2>/dev/null)
                USB_PID=$(tr 'A-F' 'a-f' < "$d/idProduct" 2>/dev/null)
                return 0
            fi
        done
    done
    return 1
}

find_usb_root_for_netdev() {
    local base rel d
    base=$(readlink -f "/sys/class/net/$IFNAME/device" 2>/dev/null)
    [ -d "$base" ] || return 1
    for rel in "" "/.." "/../.."; do
        d="${base}${rel}"
        if [ -r "$d/idVendor" ] && [ -r "$d/idProduct" ]; then
            readlink -f "$d" 2>/dev/null
            return 0
        fi
    done
    return 1
}

find_pci_root_for_netdev() {
    local base cur parent
    base=$(readlink -f "/sys/class/net/$IFNAME/device" 2>/dev/null)
    cur="$base"
    while [ -n "$cur" ] && [ "$cur" != "/" ]; do
        if [ -r "$cur/vendor" ] && [ -r "$cur/device" ]; then
            case "$cur" in
                */[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F].[0-9a-fA-F])
                    echo "$cur"; return 0 ;;
            esac
        fi
        parent="${cur%/*}"
        [ "$parent" = "$cur" ] && break
        cur="$parent"
    done
    return 1
}

append_unique_port() {
    local p="$1"
    [ -c "$p" ] || return 0
    case " $CAND_PORTS " in
        *" $p "*) ;;
        *) CAND_PORTS="$CAND_PORTS $p" ;;
    esac
}

find_working_at_port() {
    AT_PORT=""; ATI_INFO=""
    local CAND_PORTS=""
    read_usb_ids_for_netdev || true
    local usb_root pci_root prio_ifnums="" ifnum ifdir tpath p out cgmm ok_port="" ok_out=""
    usb_root=$(find_usb_root_for_netdev 2>/dev/null || true)

    case "${USB_VID}:${USB_PID}" in
        0e8d:7127) prio_ifnums="06 03" ;;
        0e8d:7126) prio_ifnums="06 03 04" ;;
        2c7c:0457) prio_ifnums="02 07" ;;
        2c7c:0800|2c7c:0900|2c7c:0125|2c7c:0121|2c7c:0306|2c7c:0512|2c7c:0620|2c7c:030b|2c7c:030e|2c7c:0316|2c7c:0435|2c7c:6005) prio_ifnums="02 03" ;;
        2c7c:0801) prio_ifnums="02 03 04" ;;
        1199:9071|1199:9079|1199:9091|1199:90b1|1199:90d2|1199:90d3) prio_ifnums="02 03" ;;
        2cb7:0104|2cb7:0105|2cb7:0106|2cb7:010a|2cb7:010d|2cb7:0112) prio_ifnums="02 03" ;;
        413c:81e0|413c:81e4|413c:81e6|413c:8213|413c:8215) prio_ifnums="02 03 04" ;;
        1e0e:9011) prio_ifnums="04 05" ;;
        1782:4e00) prio_ifnums="00 03" ;;
        305a:1421|305a:1404) prio_ifnums="01" ;;
        2dee:4d23) prio_ifnums="01" ;;
        2dee:4d38) prio_ifnums="03" ;;
        3763:3c93) prio_ifnums="01" ;;
        1782:4038|1782:4039|1782:4040|1782:4056|1782:4057|1782:4058) prio_ifnums="02" ;;
        05c6:90d5) prio_ifnums="02 03 05" ;;
    esac

    if [ -n "$usb_root" ] && [ -d "$usb_root" ]; then
        for ifnum in $prio_ifnums; do
            for ifdir in "$usb_root"/*; do
                [ -r "$ifdir/bInterfaceNumber" ] || continue
                [ "$(cat "$ifdir/bInterfaceNumber" 2>/dev/null)" = "$ifnum" ] || continue
                for tpath in $(find "$ifdir" -maxdepth 3 \( -name 'ttyUSB[0-9]*' -o -name 'ttyACM[0-9]*' \) 2>/dev/null | sort); do
                    append_unique_port "/dev/${tpath##*/}"
                done
            done
        done
        if [ "${USB_VID}:${USB_PID}" != "0e8d:7127" ]; then
            for tpath in $(find "$usb_root" -maxdepth 4 \( -name 'ttyUSB[0-9]*' -o -name 'ttyACM[0-9]*' \) 2>/dev/null | sort); do
                append_unique_port "/dev/${tpath##*/}"
            done
        fi
    else
        pci_root=$(find_pci_root_for_netdev 2>/dev/null || true)
        if [ -n "$pci_root" ] && [ -d "$pci_root" ]; then
            for wlink in /sys/class/wwan/* /sys/class/tty/ttyFMI*; do
                [ -e "$wlink" ] || continue
                case "$(readlink -f "$wlink/device" 2>/dev/null)" in
                    "$pci_root"|"$pci_root"/*)
                        case "${wlink##*/}" in
                            *at*|mhi_DUN*|ttyFMI*) append_unique_port "/dev/${wlink##*/}" ;;
                        esac
                        ;;
                esac
            done
            for tpath in $(find "$pci_root" -maxdepth 6 \( -name 'wwan*at*' -o -name 'mhi_DUN*' -o -name 'ttyFMI*' \) 2>/dev/null | sort); do
                append_unique_port "/dev/${tpath##*/}"
            done
        fi
    fi

    for p in $CAND_PORTS; do
        [ -c "$p" ] || continue
        out=$(safe_at_once "$p" "ATI" | head -c 512)
        printf '%s' "$out" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR' && continue
        if printf '%s' "$out" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Sierra|Quectel|Fibocom|FIBOCOM|FM350|Huawei|HUAWEI|Simcom|SIMCOM|Meig|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Air724|OpenLuat'; then
            AT_PORT="$p"; ATI_INFO="$out"
            echo "$AT_PORT" > /tmp/master_sms_port 2>/dev/null || true
            return 0
        fi
        if [ -z "$ok_port" ] && printf '%s' "$out" | grep -qE '(^|[[:space:]])OK([[:space:]]|$)'; then
            ok_port="$p"; ok_out="$out"
        fi
    done

    if [ -n "$ok_port" ]; then
        AT_PORT="$ok_port"; ATI_INFO="$ok_out"
        cgmm=$(safe_at_once "$AT_PORT" "AT+CGMM" | head -c 256)
        [ -n "$cgmm" ] && ATI_INFO=$(printf '%s\n%s\n' "$ATI_INFO" "$cgmm")
        echo "$AT_PORT" > /tmp/master_sms_port 2>/dev/null || true
        return 0
    fi
    return 1
}

detect_modem_profile() {
    read_usb_ids_for_netdev || true
    MODEM_VENDOR="unknown"
    MODEM_PLATFORM="qualcomm"
    MODEM_PDP_IDX="1"

    local vinfo="${USB_VID}:${USB_PID}|${NET_DRV}|${ATI_INFO}"
    case "$vinfo" in
        *mtk_t7xx*|0e8d:*|*FM350*|*T700*)
            MODEM_VENDOR="fibocom"
            MODEM_PLATFORM="mediatek"
            [ "$NET_DRV" = "mtk_t7xx" ] && MODEM_PDP_IDX="0" || MODEM_PDP_IDX="1"
            ;;
        2c7c:*|*Quectel*)
            MODEM_VENDOR="quectel"
            case "$ATI_INFO" in
                *RG801*|*RG500H*|*HiSilicon*|*Hisilicon*) MODEM_PLATFORM="hisilicon" ;;
                *RM500U*|*RG500U*|*RG200U*|*EC200U*|*Unisoc*) MODEM_PLATFORM="unisoc" ;;
                *) MODEM_PLATFORM="qualcomm" ;;
            esac
            ;;
        2cb7:*|1508:*|*Fibocom*|*FIBOCOM*)
            MODEM_VENDOR="fibocom"
            case "$ATI_INFO" in
                *FM350*|*T700*|*MTK*)
                    MODEM_PLATFORM="mediatek"
                    [ "$NET_DRV" = "mtk_t7xx" ] && MODEM_PDP_IDX="0" || MODEM_PDP_IDX="1"
                    ;;
                *FG650*|*FM650*|*NL668*|*L610*|*Unisoc*) MODEM_PLATFORM="unisoc" ;;
                *) MODEM_PLATFORM="qualcomm" ;;
            esac
            ;;
        1199:*|*Sierra*)
            MODEM_VENDOR="sierra"
            MODEM_PLATFORM="qualcomm"
            ;;
        0489:*|413c:*|05c6:*|*Foxconn*|*T99W*|*DW593*)
            MODEM_VENDOR="foxconn"
            MODEM_PLATFORM="qualcomm"
            ;;
        1782:*)
            case "${USB_PID}|${ATI_INFO}" in
                4e00*|*Air724*|*OpenLuat*)
                    MODEM_VENDOR="openluat"
                    MODEM_PLATFORM="unisoc"
                    MODEM_PDP_IDX="5"
                    ;;
                *Fibocom*|*FIBOCOM*|*FM650*|*FG650*|*L610*)
                    MODEM_VENDOR="fibocom"
                    MODEM_PLATFORM="unisoc"
                    ;;
                *MeiG*|*Meig*|*MEIG*|*SRM821*)
                    MODEM_VENDOR="meig"
                    MODEM_PLATFORM="unisoc"
                    ;;
                4038*|4039*|4040*|*Neoway*|*NU313*|*N510*)
                    MODEM_VENDOR="neoway"
                    MODEM_PLATFORM="unisoc"
                    ;;
                *)
                    MODEM_VENDOR="huawei"
                    MODEM_PLATFORM="unisoc"
                    ;;
            esac
            ;;
        12d1:*|12dc:*|3466:*|*Huawei*|*HUAWEI*|*MT5700*|*MH5000*)
            MODEM_VENDOR="huawei"
            MODEM_PLATFORM="hisilicon"
            ;;
        1e0e:*|1a0e:*|*Simcom*|*SIMCOM*)
            MODEM_VENDOR="simcom"
            case "$ATI_INFO" in
                *A7600*|*A7670*|*ASR*) MODEM_PLATFORM="asrmicro" ;;
                *SIM7600*|*SIM7100*) MODEM_PLATFORM="lte" ;;
                *) MODEM_PLATFORM="qualcomm" ;;
            esac
            ;;
        2dee:*|*Meig*|*MeiG*|*SRM8*)
            MODEM_VENDOR="meig"
            MODEM_PLATFORM="qualcomm"
            ;;
        1bc7:*|*Telit*|*FN980*|*FN990*|*LM960*)
            MODEM_VENDOR="telit"
            MODEM_PLATFORM="qualcomm"
            ;;
        305a:*|*Gosuncn*|*GM800*|*GM500*)
            MODEM_VENDOR="gosuncn"
            MODEM_PLATFORM="lte"
            ;;
        1e2d:*|*Thales*|*Cinterion*|*MV31*|*MV32*)
            MODEM_VENDOR="thales"
            MODEM_PLATFORM="qualcomm"
            ;;
        3763:*|*Neoway*)
            MODEM_VENDOR="neoway"
            MODEM_PLATFORM="unisoc"
            ;;
        *Air724*|*OpenLuat*)
            MODEM_VENDOR="openluat"
            MODEM_PLATFORM="unisoc"
            MODEM_PDP_IDX="5"
            ;;
    esac

    [ -n "$user_pdp_index" ] && MODEM_PDP_IDX="$user_pdp_index"
    if [ "$MODE" = "at_dhcp" ] && [ "$MODEM_VENDOR" = "fibocom" ] && [ "$MODEM_PLATFORM" = "mediatek" ]; then
        MODE="fm350_usb"
    fi
}

sync_sim_status() {
    [ -c "$AT_PORT" ] || return 0
    local iccid="" cmd out crsm_hex=""
    for cmd in "AT+ICCID" "AT+CCID" "AT+QCCID"; do
        out=$(safe_at_once "$AT_PORT" "$cmd" | head -c 256)
        iccid=$(echo "$out" | grep -oE '[0-9]{18,22}' | head -n 1)
        [ -n "$iccid" ] && break
    done
    if [ -z "$iccid" ]; then
        out=$(safe_at_once "$AT_PORT" "AT+CRSM=176,12258,0,0,10" | head -c 256)
        crsm_hex=$(echo "$out" | sed -nE 's/.*\+CRSM:[[:space:]]*[0-9]*,[0-9]*,"?([0-9A-Fa-f]{18,22})"?.*$/\1/p' | head -n 1)
        if [ -n "$crsm_hex" ]; then
            iccid=$(printf '%s' "$crsm_hex" | awk '{ s=""; for(i=1;i<=length($0);i+=2){ s=s substr($0,i+1,1) substr($0,i,1) } gsub(/[Ff]+$/,"",s); print s }' | grep -oE '^[0-9]{18,22}$' || true)
        fi
    fi
    [ -n "$iccid" ] || return 0
    echo "$iccid" > /tmp/sms_current_iccid 2>/dev/null || true
    echo "$iccid" > /tmp/current_sim_iccid 2>/dev/null || true
    if [ -x /usr/bin/sms_security_guardian ]; then
        /usr/bin/sms_security_guardian check >/dev/null 2>&1 || true
    elif [ -f /etc/config/allowed_iccids.dat ]; then
        if grep -qx "$iccid" /etc/config/allowed_iccids.dat 2>/dev/null; then
            echo "VALID" > /tmp/master_sim_status 2>/dev/null || true
        else
            echo "LOCKED" > /tmp/master_sim_status 2>/dev/null || true
        fi
    fi
}

wait_modem_ready() {
    [ -c "$AT_PORT" ] || return 0
    local w=0 cpin_out reg_out cmd
    while [ "$w" -lt 6 ] && [ "$STOP_REQ" = "0" ]; do
        cpin_out=$(safe_at_once "$AT_PORT" "AT+CPIN?")
        echo "$cpin_out" | grep -qiE '\+CPIN:[[:space:]]*READY' && break
        if echo "$cpin_out" | grep -qiE 'SIM not inserted|\+CME ERROR:[[:space:]]*10'; then
            logger -t duydoan5g "SIM missing on $AT_PORT ($cpin_out)"
            return 0
        fi
        w=$((w + 1))
        [ "$w" -lt 6 ] && sleep 2
    done

    w=0
    while [ "$w" -lt 5 ] && [ "$STOP_REQ" = "0" ]; do
        for cmd in "AT+C5GREG?" "AT+CEREG?" "AT+CREG?"; do
            reg_out=$(safe_at_once "$AT_PORT" "$cmd")
            if echo "$reg_out" | grep -qE '\+(C5GREG|CEREG|CREG):[[:space:]]*[0-9]+,[[:space:]]*(1|5)([^0-9]|$)'; then
                return 0
            fi
        done
        w=$((w + 1))
        [ "$w" -lt 5 ] && sleep 2
    done
    return 0
}

write_modem_meta() {
    local usb_root="" usb_mfg="" usb_prod="" m_model="" m_rev="" m_imei=""
    usb_root=$(find_usb_root_for_netdev 2>/dev/null || true)
    if [ -n "$usb_root" ] && [ -d "$usb_root" ]; then
        [ -r "$usb_root/manufacturer" ] && usb_mfg=$(cat "$usb_root/manufacturer" 2>/dev/null)
        [ -r "$usb_root/product" ] && usb_prod=$(cat "$usb_root/product" 2>/dev/null)
    fi
    if [ -n "$ATI_INFO" ]; then
        m_rev=$(printf '%s\n' "$ATI_INFO" | tr -d '\r' | sed -n 's/.*Revision:[[:space:]]*\([^[:space:]]*\).*/\1/p' | head -n 1)
        m_model=$(printf '%s\n' "$ATI_INFO" | tr -d '\r' | awk '
            { line=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", line) }
            line=="" { next }
            line~/^[Mm]odel:[[:space:]]*/ { sub(/^[Mm]odel:[[:space:]]*/, "", line); gsub(/^"|"$/, "", line); if (line != "") { print line; exit } }
            line~/^\+CGMM:[[:space:]]*/ { sub(/^\+CGMM:[[:space:]]*/, "", line); gsub(/^"|"$/, "", line); if (line != "") { print line; exit } }
            line~/^(AT([+!^#$].*)?|ATI[0-9]*|OK|ERROR|NO CARRIER|BUSY|RING)$/ { next }
            line~/^([Rr]evision|[Mm]anufacturer|IMEI|GCAP|\+GCAP):/ { next }
            line~/^(\+[A-Za-z0-9_-]+:|\^|\$G[PNLB]|Unknown error|No such|timeout)/ { next }
            tolower(line) ~ /^(quectel|fibocom|fibocom wireless inc\.?|huawei|sierra|sierra wireless|simcom|meig|neoway|gosuncn|telit|thales|cinterion|openluat)$/ { next }
            { gsub(/^"|"$/, "", line); if (line != "") { print line; exit } }
        ')
    fi
    [ -z "$m_model" ] && m_model="$usb_prod"
    if [ "$MODE" != "phone_dhcp" ] && [ -c "$AT_PORT" ]; then
        m_imei=$(safe_at_once "$AT_PORT" "AT+CGSN" | grep -oE '[0-9]{15}' | head -n 1)
    fi
    san_meta() { printf '%s' "$1" | tr -d '\047\042\015\012\073\134\140\044'; }
    local meta_tmp="/tmp/.duydoan5g_modem_meta_${interface}.$$"
    cat <<EOF > "$meta_tmp"
META_IFACE='$(san_meta "$interface")'
META_IFNAME='$(san_meta "$IFNAME")'
META_DRV='$(san_meta "$NET_DRV")'
META_MODE='$(san_meta "$MODE")'
META_VENDOR='$(san_meta "$MODEM_VENDOR")'
META_PLATFORM='$(san_meta "$MODEM_PLATFORM")'
META_AT_PORT='$(san_meta "$AT_PORT")'
META_CTRL_DEV='$(san_meta "$CTRL_DEV")'
META_USB_VID='$(san_meta "$USB_VID")'
META_USB_PID='$(san_meta "$USB_PID")'
META_MODEL='$(san_meta "${m_model:-$usb_mfg}")'
META_REV='$(san_meta "$m_rev")'
META_IMEI='$(san_meta "$m_imei")'
META_SLOT='$(san_meta "${slot:-}")'
META_PDP_IDX='$(san_meta "${MODEM_PDP_IDX:-1}")'
EOF
    if mv -f "$meta_tmp" "/tmp/duydoan5g_modem_meta_${interface}" 2>/dev/null; then
        if cp -f "/tmp/duydoan5g_modem_meta_${interface}" "/tmp/.duydoan5g_modem_meta.$$" 2>/dev/null; then
            mv -f "/tmp/.duydoan5g_modem_meta.$$" /tmp/duydoan5g_modem_meta 2>/dev/null || rm -f "/tmp/.duydoan5g_modem_meta.$$" 2>/dev/null
        fi
    else
        rm -f "$meta_tmp" 2>/dev/null
        logger -t duydoan5g "Warning: failed to publish modem metadata for $interface"
    fi
}

log_ca_aggregation_status() {
    [ -c "$AT_PORT" ] || return 0
    local ca_out="" summary=""
    case "$MODEM_VENDOR" in
        quectel) ca_out=$(safe_at_once "$AT_PORT" "AT+QCAINFO" | tr -d '\r' | grep '+QCAINFO:') ;;
        fibocom) ca_out=$(safe_at_once "$AT_PORT" "AT+GTCAINFO?" | tr -d '\r' | grep '+GTCAINFO:') ;;
        telit)   ca_out=$(safe_at_once "$AT_PORT" "AT#CAINFOEXT?" | tr -d '\r' | grep '#CAINFOEXT:') ;;
    esac
    [ -n "$ca_out" ] || return 0
    summary=$(printf '%s\n' "$ca_out" | tr '\n' ';' | sed 's/;*$//')
    logger -t duydoan5g "CA status ($MODEM_VENDOR/$IFNAME): $summary"
}

ensure_5g_priority_rat() {
    [ -c "$AT_PORT" ] || return 0
    local bmode
    bmode=$(cat /etc/config/band_lock_mode 2>/dev/null || cat /tmp/band_lock_mode 2>/dev/null || echo "")
    case "$bmode" in
        auto|4g_ca|vietnamobile|lte_only|custom_rat:lte_only|custom_rat:nr_only|custom:lte_only:*|custom:nr_only:*) return 0 ;;
    esac
    case "$MODEM_VENDOR" in
        sierra)
            local sr
            sr=$(safe_at_once "$AT_PORT" "AT!SELRAT?" | tr -d '\r')
            if printf '%s' "$sr" | grep -qiE '00,[[:space:]]*Automatic'; then
                safe_at_once "$AT_PORT" 'AT!SELRAT=0F' >/dev/null
                safe_at_once "$AT_PORT" 'AT!SELACQ=NR5G,LTE' >/dev/null
                logger -t duydoan5g "Sierra 5G+4G priority enforced (AT!SELRAT=0F on $AT_PORT)"
            fi
            ;;
        quectel|meig)
            [ "$MODEM_PLATFORM" = "hisilicon" ] && return 0
            local mp acq ndis
            mp=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="mode_pref"' | tr -d '\r' | grep -i '"mode_pref"' | head -n 1)
            [ -n "$mp" ] || return 0
            ndis=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="nr5g_disable_mode"' | tr -d '\r' | grep -i '"nr5g_disable_mode"' | head -n 1)
            printf '%s' "$ndis" | grep -qE ',[[:space:]]*[12]([^0-9]|$)' &&                 safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="nr5g_disable_mode",0' >/dev/null
            if printf '%s' "$mp" | grep -q 'AUTO' || ! printf '%s' "$mp" | grep -q 'LTE' || ! printf '%s' "$mp" | grep -q 'NR5G'; then
                safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="mode_pref",LTE:NR5G' >/dev/null
                logger -t duydoan5g "$MODEM_VENDOR mode_pref -> LTE:NR5G on $AT_PORT"
            fi
            acq=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="rat_acq_order"' | tr -d '\r' | grep -i '"rat_acq_order"' | head -n 1)
            if [ -n "$acq" ] && printf '%s' "$acq" | grep -q 'NR5G' && ! printf '%s' "$acq" | grep -qE ',[[:space:]]*"?NR5G'; then
                safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="rat_acq_order",NR5G:LTE' >/dev/null
            fi
            ;;
        fibocom)
            local gt_line rat_num tail_bands
            gt_line=$(safe_at_once "$AT_PORT" "AT+GTACT?" | tr -d '\r' | grep '+GTACT:' | head -n 1 | sed 's/.*+GTACT:[[:space:]]*//')
            if [ -n "$gt_line" ]; then
                rat_num=$(printf '%s' "$gt_line" | cut -d',' -f1 | tr -cd '0-9')
                if [ -n "$rat_num" ] && [ "$rat_num" != "17" ] && [ "$rat_num" != "2" ] && [ "$rat_num" != "14" ]; then
                    tail_bands=$(printf '%s' "$gt_line" | cut -d',' -f4-)
                    safe_at_once "$AT_PORT" "AT+GTACT=17,6,3${tail_bands:+,$tail_bands}" >/dev/null
                    logger -t duydoan5g "Fibocom GTACT -> 17,6,3 on $AT_PORT"
                fi
            else
                local fmp
                fmp=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="mode_pref"' | tr -d '\r' | grep -i '"mode_pref"' | head -n 1)
                if [ -n "$fmp" ] && printf '%s' "$fmp" | grep -q 'AUTO'; then
                    safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="mode_pref",LTE:NR5G' >/dev/null
                fi
            fi
            ;;
        simcom)
            [ "$MODEM_PLATFORM" = "lte" ] || [ "$MODEM_PLATFORM" = "asrmicro" ] && return 0
            local cnmp caps
            cnmp=$(safe_at_once "$AT_PORT" "AT+CNMP?" | tr -d '\r' | sed -n 's/.*+CNMP:[[:space:]]*\([0-9]*\).*/\1/p' | head -n 1)
            if [ "$cnmp" = "2" ]; then
                caps=$(safe_at_once "$AT_PORT" "AT+CNMP=?" | tr -d '\r')
                if printf '%s' "$caps" | grep -qE '(^|[^0-9])109([^0-9]|$)'; then
                    safe_at_once "$AT_PORT" "AT+CNMP=109" >/dev/null
                    logger -t duydoan5g "SIMCom 5G+4G priority enforced (AT+CNMP=109 on $AT_PORT)"
                fi
            fi
            ;;
    esac
}

async_populate_modem_meta() {
    local _owner_pid="$$"
    (
        exec 7>&- 8>&-
        local _try=0
        sleep 2
        while [ "$_try" -lt 3 ]; do
            kill -0 "$_owner_pid" 2>/dev/null || exit 0
            find_working_at_port && break
            _try=$((_try + 1))
            [ "$_try" -lt 3 ] && sleep 3
        done
        kill -0 "$_owner_pid" 2>/dev/null || exit 0
        detect_modem_profile
        [ -c "$AT_PORT" ] && { wait_modem_ready; sync_sim_status; }
        kill -0 "$_owner_pid" 2>/dev/null || exit 0
        write_modem_meta
        log_ca_aggregation_status
    ) >/dev/null 2>&1 7>&- 8>&- &
}

pre_dial_prepare() {
    if [ "$MODE" = "phone_dhcp" ]; then
        MODEM_VENDOR="phone"
        [ "$NET_DRV" = "ipheth" ] && MODEM_PLATFORM="apple_ios" || MODEM_PLATFORM="${NET_DRV:-tether}"
        write_modem_meta
        return 0
    fi
    # Start the binary control channel without waiting for the AT metadata probe.
    if [ -z "$pincode" ] && [ "$force_apn" = "0" ] && [ ! -f /etc/config/cell_lock_golden.json ]; then
        case "$MODE" in
            cm_usb|cm_qmi|cm_mbim|mtk_pcie)
                detect_modem_profile
                write_modem_meta
                async_populate_modem_meta
                return 0
                ;;
        esac
    fi
    find_working_at_port || { detect_modem_profile; write_modem_meta; return 0; }
    detect_modem_profile
    local cfun_res cpin_res lte_f lte_p nr_f nr_p nr_scs nr_b
    cfun_res=$(safe_at_once "$AT_PORT" "AT+CFUN?")
    if echo "$cfun_res" | grep -qE '\+CFUN:[[:space:]]*[04]'; then
        logger -t duydoan5g "Waking modem radio (AT+CFUN=1 on $AT_PORT)"
        safe_at_once "$AT_PORT" "AT+CFUN=1" >/dev/null
        sleep 3
    fi

    if [ -n "$pincode" ]; then
        local pin_hash
        pin_hash=$(printf '%s' "$pincode" | sha256sum 2>/dev/null | awk '{print $1}')
        if [ ! -f "$PIN_FLAG" ] || [ "$(cat "$PIN_FLAG" 2>/dev/null)" != "$pin_hash" ]; then
            cpin_res=$(safe_at_once "$AT_PORT" "AT+CPIN?")
            if echo "$cpin_res" | grep -qi "SIM PIN"; then
                printf '%s\n' "$pin_hash" > "$PIN_FLAG"
                if safe_at_once "$AT_PORT" "AT+CPIN=\"$pincode\"" | grep -q "OK"; then
                    rm -f "$PIN_FLAG"
                fi
                sleep 2
            fi
        fi
    fi

    wait_modem_ready
    sync_sim_status

    if [ "$MODEM_VENDOR" = "quectel" ] && [ -f /etc/config/cell_lock_golden.json ] && command -v jsonfilter >/dev/null 2>&1; then
        lte_f=$(jsonfilter -i /etc/config/cell_lock_golden.json -e '@.lte_freq' 2>/dev/null)
        lte_p=$(jsonfilter -i /etc/config/cell_lock_golden.json -e '@.lte_pci' 2>/dev/null)
        nr_f=$(jsonfilter -i /etc/config/cell_lock_golden.json -e '@.nr_freq' 2>/dev/null)
        nr_p=$(jsonfilter -i /etc/config/cell_lock_golden.json -e '@.nr_pci' 2>/dev/null)
        nr_scs=$(jsonfilter -i /etc/config/cell_lock_golden.json -e '@.nr_scs' 2>/dev/null)
        nr_b=$(jsonfilter -i /etc/config/cell_lock_golden.json -e '@.nr_band' 2>/dev/null)
        [ -n "$lte_f" ] && [ -n "$lte_p" ] && safe_at_once "$AT_PORT" "AT+QNWLOCK=\"common/4g\",1,${lte_f},${lte_p}" >/dev/null
        [ -n "$nr_p" ] && [ -n "$nr_f" ] && safe_at_once "$AT_PORT" "AT+QNWLOCK=\"common/5g\",${nr_p},${nr_f},${nr_scs:-1},${nr_b:-41}" >/dev/null
    fi
    ensure_5g_priority_rat
    write_modem_meta
}

at_auth_num() {
    case "$auth" in
        pap|1) echo 1 ;;
        chap|2) echo 2 ;;
        mschapv2|both|auto|3) echo 3 ;;
        *) echo 0 ;;
    esac
}

at_dial_activate() {
    if [ ! -c "$AT_PORT" ]; then
        find_working_at_port || return 0
        detect_modem_profile
        sync_sim_status
        write_modem_meta
    fi
    local cid="$MODEM_PDP_IDX" pdp_str="IPV4V6" cgdcont_cmd="" auth_cmd="" nat_cmd="" act_cmd="" auth_num plmn cnmp
    case "$pdptype" in
        ip|ipv4) pdp_str="IP" ;;
        ipv6) pdp_str="IPV6" ;;
    esac
    auth_num=$(at_auth_num)

    if [ "$MODEM_VENDOR" != "openluat" ]; then
        if ! safe_at_once "$AT_PORT" "AT+COPS?" | grep -qE '\+COPS:[[:space:]]*[0-9]+,[0-9]+,"[^"]+"'; then
            safe_at_once "$AT_PORT" "AT+COPS=0" >/dev/null
        fi
    fi

    case "$MODEM_VENDOR" in
        quectel)
            case "$MODEM_PLATFORM" in
                hisilicon)
                    act_cmd="AT+QNETDEVCTL=1,1,1"
                    ;;
                unisoc)
                    cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
                    act_cmd="AT+QNETDEVCTL=1,$cid,1"
                    ;;
                *)
                    cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
                    if ! safe_at_once "$AT_PORT" 'AT+QCFG="nat"' | grep -qE '\+QCFG:[[:space:]]*"nat",1'; then
                        nat_cmd='AT+QCFG="nat",1'
                    fi
                    act_cmd="AT+QNETDEVCTL=3,$cid,1"
                    ;;
            esac
            ;;
        fibocom)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            if [ "$MODEM_PLATFORM" = "mediatek" ]; then
                act_cmd="AT+CGACT=1,$cid"
                if [ -n "$username$password" ] && [ "$auth_num" != "0" ]; then
                    auth_cmd="AT+CGAUTH=$cid,$auth_num,\"$username\",\"$password\""
                fi
            else
                act_cmd="AT+GTRNDIS=1,$cid"
                if [ -n "$username$password" ] && [ "$auth_num" != "0" ]; then
                    auth_cmd="AT+MGAUTH=$cid,$auth_num,\"$username\",\"$password\""
                fi
            fi
            ;;
        huawei)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            if [ "$MODEM_PLATFORM" = "unisoc" ]; then
                if ! safe_at_once "$AT_PORT" 'AT^SETAUTODIAL?' | grep -qE 'SETAUTODIAL:[[:space:]]*1,'; then
                    act_cmd="AT^SETAUTODIAL=1,4"
                fi
            else
                act_cmd="AT^NDISDUP=1,$cid"
                if [ -n "$username$password" ] && [ "$auth_num" != "0" ]; then
                    plmn=$(safe_at_once "$AT_PORT" "AT+COPS=3,2;+COPS?" | sed -n 's/.*"\([0-9][0-9][0-9][0-9][0-9][0-9]*\)".*/\1/p' | head -n1 | cut -c1-5)
                    [ -n "$plmn" ] || plmn="00000"
                    auth_cmd="AT^AUTHDATA=$cid,$auth_num,$plmn,\"$username\",\"$password\""
                fi
            fi
            ;;
        openluat)
            act_cmd="AT+RNDISCALL=1"
            ;;
        simcom)
            if [ "$MODEM_PLATFORM" = "qualcomm" ]; then
                cgdcont_cmd="AT+CGDCONT=1,\"$pdp_str\",\"$apn\""
                cnmp=$(safe_at_once "$AT_PORT" "AT+CNMP?" | sed -n 's/.*+CNMP:[[:space:]]*\([0-9]*\).*/\1/p' | head -n1)
                act_cmd="AT+CNMP=${cnmp:-2};+CNWINFO=1"
            else
                cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
                act_cmd="AT+CGACT=1,$cid"
            fi
            ;;
        sierra)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            act_cmd="AT!SCACT=1,$cid"
            ;;
        meig)
            cgdcont_cmd="AT+CGDCONT=1,\"$pdp_str\",\"$apn\""
            act_cmd="AT\$QCRMCALL=1,0,3,2,$cid"
            ;;
        neoway)
            cgdcont_cmd="AT+CGDCONT=1,\"$pdp_str\",\"$apn\""
            act_cmd='AT$MYUSBNETACT=0,1'
            ;;
        telit)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            act_cmd="AT#ICMAUTOCONN=1,$cid"
            ;;
        gosuncn)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            act_cmd="AT+ZECMCALL=1"
            ;;
        thales)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            act_cmd="AT^SWWAN=1,$cid"
            ;;
        *)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\""
            act_cmd="AT+CGACT=1,$cid"
            ;;
    esac

    [ -n "$cgdcont_cmd" ] && safe_at_once "$AT_PORT" "$cgdcont_cmd" >/dev/null
    [ -n "$auth_cmd" ] && safe_at_once "$AT_PORT" "$auth_cmd" >/dev/null
    [ -n "$nat_cmd" ] && safe_at_once "$AT_PORT" "$nat_cmd" >/dev/null
    if [ -n "$act_cmd" ]; then
        logger -t duydoan5g "AT dial ($MODEM_VENDOR/$MODEM_PLATFORM, pdp=$cid): $act_cmd on $AT_PORT"
        safe_at_once "$AT_PORT" "$act_cmd" >/dev/null
    fi
    AT_DIAL_ACTIVE=1
    sleep 2
}

at_hangup() {
    [ -c "$AT_PORT" ] || return 0
    local cid="$MODEM_PDP_IDX" hcmd=""
    case "$MODEM_VENDOR" in
        openluat) return 0 ;;
        huawei)
            [ "$MODEM_PLATFORM" = "unisoc" ] && hcmd="AT^SETAUTODIAL=0" || hcmd="AT^NDISDUP=0,0"
            ;;
        quectel) hcmd="AT+QNETDEVCTL=0,$cid,1" ;;
        fibocom) [ "$MODEM_PLATFORM" = "mediatek" ] && hcmd="AT+CGACT=0,$cid" || hcmd="AT+GTRNDIS=0,$cid" ;;
        meig) hcmd="AT\$QCRMCALL=0,0,3,2,$cid" ;;
        neoway) hcmd='AT$MYUSBNETACT=0,0' ;;
        gosuncn) hcmd="AT+ZECMCALL=0" ;;
        sierra) hcmd="AT!SCACT=0,$cid" ;;
        thales) hcmd="AT^SWWAN=0,$cid" ;;
        *) return 0 ;;
    esac
    safe_at_once "$AT_PORT" "$hcmd" >/dev/null || true
    AT_DIAL_ACTIVE=0
}

clamp_mtu() {
    local cur_mtu
    cur_mtu=$(cat "/sys/class/net/$IFNAME/mtu" 2>/dev/null)
    if [ "$cur_mtu" != "$mtu" ]; then
        ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    fi
}

apply_carrier_ipv6_route_mtu() {
    local gw6="${1:-}" v6_mtu="${2:-}" cur_rt="" has_g6=""
    has_g6=$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | head -n 1)
    [ -n "$has_g6" ] || return 0

    case "$v6_mtu" in ''|*[!0-9]*) v6_mtu="" ;; esac
    if [ -n "$v6_mtu" ]; then
        [ "$v6_mtu" -lt 1280 ] && v6_mtu=1280
        [ "$v6_mtu" -gt "$mtu" ] && v6_mtu="$mtu"
    else
        v6_mtu=1360
        [ "$v6_mtu" -gt "$mtu" ] && v6_mtu="$mtu"
    fi

    local cur_if_v6_mtu=""
    if [ -w "/proc/sys/net/ipv6/conf/${IFNAME}/mtu" ]; then
        cur_if_v6_mtu=$(cat "/proc/sys/net/ipv6/conf/${IFNAME}/mtu" 2>/dev/null)
        case "$cur_if_v6_mtu" in
            ''|*[!0-9]*) ;;
            *)
                if [ "$cur_if_v6_mtu" -gt "$v6_mtu" ]; then
                    printf '%s\n' "$v6_mtu" > "/proc/sys/net/ipv6/conf/${IFNAME}/mtu" 2>/dev/null || true
                fi
                ;;
        esac
    fi

    if [ -z "$gw6" ]; then
        gw6=$(ip -6 route show dev "$IFNAME" 2>/dev/null | awk '/via /{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}' | head -n 1)
        [ -n "$gw6" ] || return 0
        ip -6 route show dev "$IFNAME" 2>/dev/null | grep -q '^default .* proto static' && return 0
    fi

    cur_rt=$(ip -6 route show dev "$IFNAME" default 2>/dev/null | head -n 1)
    if [ -z "$cur_rt" ] || ! printf '%s' "$cur_rt" | grep -q "mtu ${v6_mtu}"; then
        ip -6 route replace default via "$gw6" dev "$IFNAME" metric "$metric" mtu "$v6_mtu" 2>/dev/null || true
    fi
}

tune_wwan_datapath() {
    command -v ethtool >/dev/null 2>&1 || return 0
    ethtool -K "$IFNAME" gro on 2>/dev/null || true
    ethtool -K "$IFNAME" gso on 2>/dev/null || true
}

publish_netifd_up() {
    local v4="$1" m4="$2" gw4="$3" v6="$4" m6="$5" gw6="$6" extra_dns="$7" v6_mtu="${8:-}"
    local d added_dns="" has_v4_dns=0 has_v6_dns=0
    clamp_mtu
    tune_wwan_datapath
    proto_init_update "$IFNAME" 1
    if [ -n "$v4" ]; then
        proto_add_ipv4_address "$v4" "${m4:-30}"
        if [ -n "$gw4" ]; then
            proto_add_ipv4_route 0.0.0.0 0 "$gw4" "" "$metric"
        else
            proto_add_ipv4_route 0.0.0.0 0 "" "" "$metric"
        fi
    fi
    for d in $extra_dns; do
        case " $added_dns " in *" $d "*) continue ;; esac
        case "$d" in
            ::|0.0.0.0) continue ;;
            *:*) [ -n "$v6" ] || continue; has_v6_dns=1 ;;
            *.*) [ -n "$v4" ] || continue; has_v4_dns=1 ;;
            *) continue ;;
        esac
        proto_add_dns_server "$d"
        added_dns="$added_dns $d"
    done
    if [ -n "$v4" ] && [ "$has_v4_dns" = 0 ]; then
        proto_add_dns_server 8.8.8.8
        proto_add_dns_server 1.1.1.1
    fi
    if [ -n "$v6" ]; then
        proto_add_ipv6_address "$v6" "${m6:-64}"
        proto_add_ipv6_route "::" 0 "$gw6" "$metric"
        [ "$has_v6_dns" = 1 ] || proto_add_dns_server "2001:4860:4860::8888"
    fi
    proto_send_update "$interface" || return 1
    if [ -n "$v6" ] || [ -n "$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | head -n 1)" ]; then
        apply_carrier_ipv6_route_mtu "$gw6" "$v6_mtu"
    fi
    return 0
}

native_qmi_stop() {
    local cid="$1" handle="$2"
    [ -n "$cid" ] || return 0
    set -- -s -d "$CTRL_DEV" -t 1000 --set-client-id "wds,$cid"
    [ -z "$handle" ] || set -- "$@" --stop-network "$handle"
    uqmi "$@" --release-client-id wds >/dev/null 2>&1 || true
}

stop_qmi_sessions() {
    [ -c "$CTRL_DEV" ] || return 0
    native_qmi_stop "$QMI_CID4" "$QMI_HANDLE4"
    native_qmi_stop "$QMI_CID6" "$QMI_HANDLE6"
    QMI_CID4=""; QMI_HANDLE4=""
    QMI_CID6=""; QMI_HANDLE6=""
}

native_qmi_start() {
    local family="$1" cid handle u_auth
    cid=$(uqmi -s -d "$CTRL_DEV" -t 2000 --get-client-id wds 2>/dev/null)
    case "$cid" in ''|*[!0-9]*) return 1 ;; esac
    set -- -s -d "$CTRL_DEV" -t 5000 --set-client-id "wds,$cid"
    uqmi "$@" --set-ip-family "$family" >/dev/null 2>&1 || {
        native_qmi_stop "$cid" ""
        return 1
    }
    set -- "$@" --start-network
    [ -z "$user_pdp_index" ] || set -- "$@" --profile "$user_pdp_index"
    [ -z "$apn" ] || set -- "$@" --apn "$apn"
    if [ -n "$username" ] && [ -n "$password" ] && [ "$auth" != "none" ]; then
        case "$auth" in
            pap|chap|both) u_auth="$auth" ;;
            1) u_auth=pap ;;
            2) u_auth=chap ;;
            *) u_auth="both" ;;
        esac
        set -- "$@" --auth-type "$u_auth" --username "$username" --password "$password"
    fi
    handle=$(uqmi "$@" --keep-client-id wds 2>/dev/null)
    case "$handle" in
        ''|*[!0-9]*) native_qmi_stop "$cid" ""; return 1 ;;
    esac
    printf '%s %s\n' "$cid" "$handle"
}

check_qmi_pin() {
    [ -n "$pincode" ] || return 0
    local state status tries method=--verify-pin1
    state=$(uqmi -s -d "$CTRL_DEV" -t 1500 --get-pin-status 2>/dev/null)
    status=$(printf '%s' "$state" | jsonfilter -e '@.pin1_status' 2>/dev/null)
    if [ -z "$status" ]; then
        state=$(uqmi -s -d "$CTRL_DEV" -t 1500 --uim-get-sim-state 2>/dev/null)
        status=$(printf '%s' "$state" | jsonfilter -e '@.pin1_status' 2>/dev/null)
        method=--uim-verify-pin1
    fi
    case "$status" in
        disabled|verified) return 0 ;;
        not_verified)
            [ ! -f "$PIN_FLAG" ] || return 1
            tries=$(printf '%s' "$state" | jsonfilter -e '@.pin1_verify_tries' 2>/dev/null)
            case "$tries" in ''|*[!0-9]*) return 1 ;; esac
            [ "$tries" -ge 2 ] || return 1
            touch "$PIN_FLAG" || return 1
            if uqmi -s -d "$CTRL_DEV" -t 2500 "$method" "$pincode" >/dev/null 2>&1; then
                rm -f "$PIN_FLAG"
                return 0
            fi
            return 1
            ;;
        *) return 1 ;;
    esac
}

run_native_qmi() {
    logger -t duydoan5g "Opening QMI session on $CTRL_DEV ($IFNAME)"
    detach_bridge_master
    local raw_ip="/sys/class/net/$IFNAME/qmi/raw_ip"
    if [ -f "$raw_ip" ] && [ "$(cat "$raw_ip")" != "Y" ]; then
        ip link set dev "$IFNAME" down || return 1
        printf 'Y\n' > "$raw_ip" || return 1
    fi
    uqmi -s -d "$CTRL_DEV" -t 1000 --wda-set-data-format raw-ip >/dev/null 2>&1 || true
    ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$IFNAME" up || return 1
    check_qmi_pin || return 1
    if [ "$force_apn" = "1" ]; then
        local family="$pdptype"
        [ "$family" = "ip" ] && family=ipv4
        uqmi -s -d "$CTRL_DEV" -t 2000 --modify-profile "3gpp,${user_pdp_index:-1}" \
            --apn "$apn" --pdp-type "$family" >/dev/null 2>&1 || return 1
    fi

    local session cid4="" cid6="" handle4="" handle6="" settings4 settings6
    local v4="" v6="" m4="" m6="" gw4="" gw6="" dns=""
    if [ "$pdptype" != "ipv6" ] && session=$(native_qmi_start ipv4); then
        cid4=${session% *}
        handle4=${session#* }
        QMI_CID4="$cid4"; QMI_HANDLE4="$handle4"
        settings4=$(uqmi -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$cid4" --get-current-settings 2>/dev/null)
        v4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.ip' 2>/dev/null)
        m4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.subnet' 2>/dev/null)
        gw4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.gateway' 2>/dev/null)
        dns=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.dns1' -e '@.ipv4.dns2' 2>/dev/null)
        if [ -z "$v4" ]; then
            native_qmi_stop "$cid4" "$handle4"
            QMI_CID4=""; QMI_HANDLE4=""
            cid4=""; m4=""; gw4=""; dns=""
        fi
    fi
    case "$pdptype" in
        ip|ipv4) ;;
        *)
            if session=$(native_qmi_start ipv6); then
                cid6=${session% *}
                handle6=${session#* }
                QMI_CID6="$cid6"; QMI_HANDLE6="$handle6"
                settings6=$(uqmi -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$cid6" --get-current-settings 2>/dev/null)
                v6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.ip' 2>/dev/null)
                m6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6["ip-prefix-length"]' 2>/dev/null)
                gw6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.gateway' 2>/dev/null)
                if [ -n "$v6" ]; then
                    dns="$dns $(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.dns1' -e '@.ipv6.dns2' 2>/dev/null)"
                else
                    native_qmi_stop "$cid6" "$handle6"
                    QMI_CID6=""; QMI_HANDLE6=""
                    cid6=""; m6=""; gw6=""
                fi
            fi
            ;;
    esac
    [ -n "$v4$v6" ] || return 1

    if ! publish_netifd_up "$v4" "${m4:-255.255.255.252}" "$gw4" "$v6" "${m6:-64}" "$gw6" "$dns"; then
        stop_qmi_sessions
        return 1
    fi
    rm -f "$DIALING_FLAG"
    logger -t duydoan5g "Connected via QMI. IPv4: $v4, IPv6: $v6"

    local failed_checks=0 healthy
    while [ "$STOP_REQ" = "0" ] && [ -c "$CTRL_DEV" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        healthy=1
        for session in "$cid4" "$cid6"; do
            [ -n "$session" ] || continue
            if [ "$(uqmi -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$session" --get-data-status 2>/dev/null)" != '"connected"' ]; then
                healthy=0
            fi
        done
        if [ "$healthy" = 1 ]; then
            failed_checks=0
        else
            failed_checks=$((failed_checks + 1))
            if [ "$failed_checks" -ge 3 ]; then
                logger -t duydoan5g "QMI data session on $IFNAME failed three consecutive checks; reconnecting"
                break
            fi
        fi
        sleep 5
    done
    stop_qmi_sessions
    if [ "$STOP_REQ" = "0" ]; then
        proto_init_update "$IFNAME" 0
        proto_send_update "$interface"
    fi
    return 0
}

publish_umbim_config() {
    local mbimconfig="$1" cidr4 m4="" v4 gw4 dns cidr6 v6 m6="" gw6 v6_mtu=""
    cidr4=$(echo "$mbimconfig" | awk '/ipv4address:/{print $2; exit}')
    v4="${cidr4%/*}"
    [ "$v4" = "0.0.0.0" ] && v4=""
    if [ -n "$v4" ]; then
        m4="${cidr4#*/}"; [ "$m4" = "$cidr4" ] && m4=30
    fi
    gw4=$(echo "$mbimconfig" | awk '/ipv4gateway:/{print $2; exit}')
    [ "$gw4" = "0.0.0.0" ] && gw4=""
    dns=$(printf '%s\n' "$mbimconfig" | awk '/ipv[46]dnsserver:/{print $2}')
    cidr6=$(echo "$mbimconfig" | awk '/ipv6address:/{print $2; exit}')
    v6="${cidr6%/*}"
    case "$(printf '%s' "$v6" | tr 'A-F' 'a-f')" in ::|fe8*|fe9*|fea*|feb*|0:0:0:0:0:0:0:0) v6="" ;; esac
    if [ -n "$v6" ]; then
        m6="${cidr6#*/}"; [ "$m6" = "$cidr6" ] && m6=64
    fi
    gw6=$(echo "$mbimconfig" | awk '/ipv6gateway:/{print $2; exit}')
    [ "$gw6" = "::" ] && gw6=""
    v6_mtu=$(echo "$mbimconfig" | awk '/ipv6mtu:/{print $2; exit}')
    [ -n "$v4" ] || [ -n "$v6" ] || return 1
    publish_netifd_up "$v4" "$m4" "$gw4" "$v6" "$m6" "$gw6" "$dns" "$v6_mtu" || return 1
    rm -f "$DIALING_FLAG"
    UMBIM_LAST_V4="$v4"
    UMBIM_LAST_V6="$v6"
    return 0
}

mbim_setup_failed() {
    MBIM_LAST_FAIL_STAGE="$1"
    MBIM_LAST_FAIL_RC="${2:-failed}"
    [ "$STOP_REQ" = "0" ] && logger -t duydoan5g "iface=$interface device=$IFNAME MBIM stage=$1 result=${2:-failed}"
    return 1
}

usb_soft_reset_ctrl() {
    local udev="" p="" real_dev=""
    udev=$(find_usb_root_for_netdev 2>/dev/null || true)
    if [ -z "$udev" ] && [ -n "$CTRL_DEV" ]; then
        real_dev=$(readlink -f "/sys/class/usbmisc/${CTRL_DEV##*/}/device" 2>/dev/null || true)
        p="$real_dev"
        while [ -n "$p" ] && [ "$p" != "/" ]; do
            if [ -f "$p/authorized" ] && [ -f "$p/idVendor" ]; then
                udev="$p"; break
            fi
            p="${p%/*}"
        done
    fi
    [ -n "$udev" ] && [ -w "$udev/authorized" ] || return 1
    logger -t duydoan5g "USB MBIM stalled; toggling $udev/authorized for fast recovery"
    echo 0 > "$udev/authorized" 2>/dev/null || return 1
    sleep 1
    echo 1 > "$udev/authorized" 2>/dev/null || return 1
    sleep 2
    return 0
}

recover_stalled_mbim_caps() {
    local caps_streak="${1:-0}"
    [ "$STOP_REQ" = "0" ] && [ "$MBIM_LAST_FAIL_STAGE" = "caps" ] || return 1
    if [ "$caps_streak" -eq 1 ]; then
        [ -c "$CTRL_DEV" ] && timeout 2 umbim -d "$CTRL_DEV" disconnect >/dev/null 2>&1 || true
        return 0
    fi
    if [ "$caps_streak" -eq 2 ]; then
        usb_soft_reset_ctrl && return 0
    fi
    local stamp="/tmp/duydoan5g_caps_reset_${interface}" now last reset_cmd="AT+CFUN=1,1"
    now=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)
    last=$(cat "$stamp" 2>/dev/null || echo "")
    case "$last" in ""|*[!0-9]*) last="" ;; esac
    if [ -n "$last" ] && [ $((now - last)) -lt 180 ]; then
        usb_soft_reset_ctrl >/dev/null 2>&1 || true
        return 1
    fi
    [ -c "$AT_PORT" ] || find_working_at_port >/dev/null 2>&1 || true
    if [ -c "$AT_PORT" ]; then
        detect_modem_profile >/dev/null 2>&1 || true
        [ "$MODEM_VENDOR" = "sierra" ] && reset_cmd="AT!RESET"
        printf '%s\n' "$now" > "$stamp" 2>/dev/null || true
        logger -t duydoan5g "MBIM stalled at caps (${MBIM_LAST_FAIL_RC:-timeout}); resetting baseband via $AT_PORT ($reset_cmd)"
        safe_at_once "$AT_PORT" "$reset_cmd" >/dev/null 2>&1 || true
        sleep 15
        return 0
    fi
    usb_soft_reset_ctrl >/dev/null 2>&1 || true
    return 1
}

run_native_mbim() {
    MBIM_LAST_FAIL_STAGE=""
    MBIM_LAST_FAIL_RC=""
    detach_bridge_master
    logger -t duydoan5g "Opening MBIM session on $CTRL_DEV ($IFNAME)"
    ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$IFNAME" up 2>/dev/null || true

    local tid=2 tries=0 ok=0 pdp_req="ipv4v6:" mbimconfig auth_modes m_auth rc=1
    UMBIM_ACTIVE=0
    while [ "$tries" -lt 2 ] && [ "$STOP_REQ" = "0" ]; do
        # First command MUST NOT pass -t so umbim sends MBIM_OPEN_MSG (tid=1) then caps (tid=2)
        if timeout 8 umbim -n -d "$CTRL_DEV" caps >/dev/null 2>&1; then
            ok=1; tid=3; break
        else
            rc=$?
        fi
        tries=$((tries + 1))
        [ "$tries" -eq 1 ] && sleep 1
    done
    [ "$ok" = "1" ] || { mbim_setup_failed caps "$rc"; return 1; }

    local pin_info pin_rc pin_tries
    pin_info=$(timeout 4 umbim -n -t "$tid" -d "$CTRL_DEV" pinstate 2>&1)
    pin_rc=$?
    tid=$((tid + 1))
    if [ "$pin_rc" -eq 2 ] && [ -n "$pincode" ] && [ ! -f "$PIN_FLAG" ]; then
        pin_tries=$(printf '%s\n' "$pin_info" | sed -n 's/.*remaining attempts: \([0-9][0-9]*\).*/\1/p')
        if [ "${pin_tries:-0}" -ge 2 ] && touch "$PIN_FLAG"; then
            timeout 4 umbim -n -t "$tid" -d "$CTRL_DEV" unlock "$pincode" >/dev/null 2>&1
            pin_rc=$?
            [ "$pin_rc" -eq 0 ] && rm -f "$PIN_FLAG"
            tid=$((tid + 1))
        fi
    fi
    # MBIM exit code 3 = PIN2 (FDN only) — SIM is unlocked for cellular data
    [ "$pin_rc" -eq 0 ] || [ "$pin_rc" -eq 3 ] || { mbim_setup_failed pin "$pin_rc"; return 1; }
    tries=0; ok=0
    while [ "$tries" -lt 3 ] && [ "$STOP_REQ" = "0" ]; do
        timeout 4 umbim -n -t "$tid" -d "$CTRL_DEV" subscriber >/dev/null 2>&1
        rc=$?
        tid=$((tid + 1))
        [ "$rc" -ne 0 ] || { ok=1; break; }
        tries=$((tries + 1)); sleep 1
    done
    [ "$ok" = "1" ] || { mbim_setup_failed subscriber "$rc"; return 1; }
    tries=0; ok=0
    while [ "$tries" -lt 10 ] && [ "$STOP_REQ" = "0" ]; do
        timeout 4 umbim -n -t "$tid" -d "$CTRL_DEV" registration >/dev/null 2>&1
        rc=$?
        tid=$((tid + 1))
        [ "$rc" = "0" ] || [ "$rc" = "4" ] || [ "$rc" = "5" ] && { ok=1; break; }
        tries=$((tries + 1)); sleep 1
    done
    [ "$ok" = "1" ] || { mbim_setup_failed registration "$rc"; return 1; }
    timeout 4 umbim -n -t "$tid" -d "$CTRL_DEV" attach >/dev/null 2>&1 || true
    tid=$((tid + 1))

    case "$pdptype" in ip|ipv4) pdp_req="ipv4:" ;; ipv6) pdp_req="ipv6:" ;; *) pdp_req="ipv4v6:" ;; esac
    auth_modes="none"
    if [ -n "$username$password" ]; then
        case "$auth" in
            pap|chap|mschapv2|none) auth_modes="$auth" ;;
            1) auth_modes=pap ;;
            2) auth_modes=chap ;;
            *) auth_modes="pap chap" ;;
        esac
    fi
    ok=0
    for m_auth in $auth_modes; do
        [ "$STOP_REQ" = "0" ] || break
        set -- -n -t "$tid" -d "$CTRL_DEV" connect "$pdp_req$apn"
        [ "$m_auth" = "none" ] || set -- "$@" "$m_auth" "$username" "$password"
        timeout 8 umbim "$@" >/dev/null 2>&1
        rc=$?
        [ "$rc" -ne 0 ] || ok=1
        tid=$((tid + 1))
        [ "$ok" = "0" ] || break
    done
    [ "$ok" = "1" ] || { mbim_setup_failed connect "$rc"; return 1; }
    UMBIM_ACTIVE=1
    UMBIM_TID="$tid"
    tries=0; ok=0
    while [ "$tries" -lt 3 ] && [ "$STOP_REQ" = "0" ]; do
        mbimconfig=$(timeout 5 umbim -n -t "$tid" -d "$CTRL_DEV" config 2>/dev/null)
        rc=$?
        tid=$((tid + 1))
        UMBIM_TID="$tid"
        if [ "$rc" -eq 0 ] && publish_umbim_config "$mbimconfig"; then
            ok=1; break
        fi
        tries=$((tries + 1)); sleep 1
    done
    [ "$ok" = "1" ] || {
        timeout 4 umbim -t "$UMBIM_TID" -d "$CTRL_DEV" disconnect >/dev/null 2>&1 || true
        UMBIM_ACTIVE=0
        [ "$rc" -ne 0 ] || rc=no-usable-address
        mbim_setup_failed ip-config "$rc"
        return 1
    }
    logger -t duydoan5g "Connected via MBIM ($MODEM_VENDOR/$MODEM_PLATFORM) on $IFNAME"

    local missed_addresses=0
    while [ "$STOP_REQ" = "0" ] && [ -c "$CTRL_DEV" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        clamp_mtu
        local live4 live6 has_any=0
        live4=$(ip -4 addr show dev "$IFNAME" 2>/dev/null | awk '/inet /{print $2; exit}')
        live6=$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | awk '/inet6 /{print $2; exit}')
        [ -n "$UMBIM_LAST_V4" ] && [ -n "$live4" ] && has_any=1
        [ -n "$UMBIM_LAST_V6" ] && [ -n "$live6" ] && has_any=1
        if [ "$has_any" -eq 0 ]; then
            missed_addresses=$((missed_addresses + 1))
            [ "$missed_addresses" -lt 3 ] || break
        else
            missed_addresses=0
        fi
        sleep 5
    done
    if [ "$STOP_REQ" = "0" ]; then
        timeout 4 umbim -t "$UMBIM_TID" -d "$CTRL_DEV" disconnect >/dev/null 2>&1 || true
        proto_init_update "$IFNAME" 0
        proto_send_update "$interface"
    fi
    UMBIM_ACTIVE=0
    return 0
}

reexec_on_vanish() {
    [ "$STOP_REQ" = "0" ] || return 0
    if [ -d "/sys/class/net/$IFNAME" ] && { [ -z "$CTRL_DEV" ] || [ -c "$CTRL_DEV" ]; }; then
        return 0
    fi
    proto_init_update "$IFNAME" 0
    proto_send_update "$interface"
    rm -f /tmp/master_sms_port
    logger -t duydoan5g "Interface $IFNAME or control device disappeared; detecting modem again"
    sleep 2
    [ "$STOP_REQ" = "0" ] || exit 0
    rm -f "$UDHCPC_PID_FILE" 2>/dev/null || true
    exec 7>&-
    # The replacement opens a fresh descriptor for this same lock file.
    exec 8>&-
    if [ -n "$pincode" ] || [ -n "$username" ] || [ -n "$password" ]; then
        local cred_f="/tmp/.duydoan5g_cred_${interface}.$$"
        (
            umask 077
            printf 'pincode=%s\nusername=%s\npassword=%s\n' "$pincode" "$username" "$password" > "$cred_f"
            chmod 600 "$cred_f"
        )
        export DUYDOAN5G_CRED_FILE="$cred_f"
    fi
    exec /usr/bin/duydoan5g_dialer.sh "$interface" "$apn" "$pdptype" "$mtu" "$metric" "" "" "" "$auth" "0" "$user_pdp_index" "$force_apn" "$user_device"
}

run_mtk_pcie_dial() {
    if [ ! -c "$CTRL_DEV" ] || ! command -v umbim >/dev/null 2>&1; then
        logger -t duydoan5g "mtk_pcie missing CTRL_DEV=$CTRL_DEV or umbim; falling back to AT+DHCP"
        return 1
    fi
    logger -t duydoan5g "Starting MTK PCIe MBIM dialer on $IFNAME (Ctrl: $CTRL_DEV, APN: $apn)"
    local rf_state mtk_caps_streak=0
    while [ "$STOP_REQ" = "0" ] && [ -c "$CTRL_DEV" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        detach_bridge_master
        rf_state=$(timeout 5 umbim -d "$CTRL_DEV" radio 2>/dev/null | sed -n 's/.*swradiostate: *//p')
        [ "$rf_state" = "off" ] && timeout 5 umbim -d "$CTRL_DEV" radio on >/dev/null 2>&1 || true
        touch "$DIALING_FLAG"
        if run_native_mbim; then
            mtk_caps_streak=0
        elif [ "$MBIM_LAST_FAIL_STAGE" = "caps" ]; then
            mtk_caps_streak=$((mtk_caps_streak + 1))
            recover_stalled_mbim_caps "$mtk_caps_streak" || true
        else
            mtk_caps_streak=0
        fi
        rm -f "$DIALING_FLAG"
        sleep 2
    done
    reexec_on_vanish
}

ensure_dynamic_dhcpv6() {
    case "$pdptype" in ip|ipv4) return 0 ;; esac
    [ -w "/proc/sys/net/ipv6/conf/${IFNAME}/accept_ra" ] && echo 2 > "/proc/sys/net/ipv6/conf/${IFNAME}/accept_ra" 2>/dev/null || true
    [ -w "/proc/sys/net/ipv6/conf/${IFNAME}/autoconf" ] && echo 1 > "/proc/sys/net/ipv6/conf/${IFNAME}/autoconf" 2>/dev/null || true
    local v6_iface="${interface}_6"
    local xlat_iface="0"
    case "$(printf '%s' "$pdptype" | tr 'A-Z' 'a-z')" in
        ipv6) xlat_iface="c4_$(printf '%s' "$interface" | tr -cd '0-9a-zA-Z' | awk '{print substr($0, (length($0)>6?length($0)-5:1))}')" ;;
    esac
    ubus list 2>/dev/null | grep -qx "network.interface.${v6_iface}" && return 0
    json_init
    json_add_string name "$v6_iface"
    json_add_string ifname "@${interface}"
    json_add_string proto "dhcpv6"
    json_add_string iface_464xlat "$xlat_iface"
    json_add_string extendprefix "1"
    json_add_string zone "wan"
    json_add_int metric "$metric"
    json_close_object
    ubus call network add_dynamic "$(json_dump)" >/dev/null 2>&1 || true
}

run_fm350_usb_dial() {
    local cid="$MODEM_PDP_IDX" active_cid="$MODEM_PDP_IDX" cgp v4 v6 gw4 gtdns_out dns4 dns6 dns_all sig last_sig=""
    logger -t duydoan5g "Starting FM350 USB static IP dialer on $IFNAME (pdp=$cid, APN=$apn)"
    while [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        detach_bridge_master
        ip link set dev "$IFNAME" arp off 2>/dev/null || true
        ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
        case "$pdptype" in
            ip|ipv4) ;;
            *)
                [ -w "/proc/sys/net/ipv6/conf/${IFNAME}/accept_ra" ] && echo 2 > "/proc/sys/net/ipv6/conf/${IFNAME}/accept_ra" 2>/dev/null || true
                [ -w "/proc/sys/net/ipv6/conf/${IFNAME}/autoconf" ] && echo 1 > "/proc/sys/net/ipv6/conf/${IFNAME}/autoconf" 2>/dev/null || true
                ;;
        esac
        ip link set dev "$IFNAME" up 2>/dev/null || true
        touch "$DIALING_FLAG" 2>/dev/null || true
        at_dial_activate
        v4=""; v6=""; active_cid="$cid"
        local t=0
        while [ "$t" -lt 4 ] && [ "$STOP_REQ" = "0" ]; do
            cgp=$(safe_at_once "$AT_PORT" "AT+CGPADDR=$cid")
            v4=$(extract_cgpaddr_ipv4 "$cgp")
            v6=$(extract_cgpaddr_ipv6 "$cgp")
            active_cid="$cid"
            if [ -z "$v4" ] && [ -z "$v6" ] && [ "$cid" != "0" ]; then
                cgp=$(safe_at_once "$AT_PORT" "AT+CGPADDR=0")
                v4=$(extract_cgpaddr_ipv4 "$cgp")
                v6=$(extract_cgpaddr_ipv6 "$cgp")
                [ -n "$v4" ] || [ -n "$v6" ] && active_cid="0"
            fi
            [ -n "$v4" ] || [ -n "$v6" ] && break
            t=$((t + 1)); sleep 2
        done
        if [ -z "$v4" ] && [ -z "$v6" ]; then
            sleep 5
            continue
        fi
        gw4=""; [ -n "$v4" ] && { gw4="${v4%.*}.1"; [ "$gw4" = "$v4" ] && gw4="${v4%.*}.2"; }
        gtdns_out=$(safe_at_once "$AT_PORT" "AT+GTDNS=$active_cid")
        if [ -z "$gtdns_out" ]; then
            sleep 1
            gtdns_out=$(safe_at_once "$AT_PORT" "AT+GTDNS=$active_cid")
        fi
        dns4=$(extract_gtdns_ipv4 "$gtdns_out")
        dns_all="$dns4"
        if [ -n "$v6" ]; then
            dns6=$(extract_gtdns_ipv6 "$gtdns_out")
            dns_all="$dns4 $dns6"
        fi
        if publish_netifd_up "$v4" "24" "$gw4" "$v6" "64" "" "$dns_all"; then
            last_sig="${v4}|${gw4}|${v6}"
            rm -f "$DIALING_FLAG" 2>/dev/null || true
        else
            sleep 3
            continue
        fi
        [ -z "$v6" ] && ensure_dynamic_dhcpv6
        apply_carrier_ipv6_route_mtu ""
        logger -t duydoan5g "FM350 USB connected! IP: $v4, GW: $gw4, DNS: ${dns4:-fallback}, IPv6: ${v6:-dhcpv6}"

        local miss=0
        while [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ]; do
            sleep 15
            [ "$STOP_REQ" = "0" ] || break
            detach_bridge_master
            ip link set dev "$IFNAME" arp off 2>/dev/null || true
            clamp_mtu
            if [ "$pdptype" != "ip" ] && [ "$pdptype" != "ipv4" ] && [ -z "$v6" ] && [ -z "$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | head -n 1)" ]; then
                command -v rdisc6 >/dev/null 2>&1 && { rdisc6 -1 "$IFNAME" >/dev/null 2>&1 || true; }
                apply_carrier_ipv6_route_mtu ""
            fi
            cgp=$(safe_at_once "$AT_PORT" "AT+CGPADDR=$active_cid")
            [ -n "$cgp" ] || continue
            v4=$(extract_cgpaddr_ipv4 "$cgp")
            v6=$(extract_cgpaddr_ipv6 "$cgp")
            if [ -z "$v4" ] && [ -z "$v6" ]; then
                miss=$((miss + 1))
                [ "$miss" -ge 3 ] && break
                continue
            fi
            miss=0
            gw4=""; [ -n "$v4" ] && { gw4="${v4%.*}.1"; [ "$gw4" = "$v4" ] && gw4="${v4%.*}.2"; }
            sig="${v4}|${gw4}|${v6}"
            if [ "$sig" != "$last_sig" ]; then
                gtdns_out=$(safe_at_once "$AT_PORT" "AT+GTDNS=$active_cid")
                dns4=$(extract_gtdns_ipv4 "$gtdns_out")
                dns_all="$dns4"
                if [ -n "$v6" ]; then
                    dns6=$(extract_gtdns_ipv6 "$gtdns_out")
                    dns_all="$dns4 $dns6"
                fi
                if publish_netifd_up "$v4" "24" "$gw4" "$v6" "64" "" "$dns_all"; then
                    [ -z "$v6" ] && ensure_dynamic_dhcpv6
                    last_sig="$sig"
                fi
            fi
        done
        if [ "$STOP_REQ" = "0" ]; then
            proto_init_update "$IFNAME" 0
            proto_send_update "$interface"
            sleep 3
        fi
    done
    reexec_on_vanish
}

run_at_dhcp_monitor() {
    [ "$MODE" = "phone_dhcp" ] || at_dial_activate
    detach_bridge_master
    ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$IFNAME" up 2>/dev/null || true

    local check_cid="$MODEM_PDP_IDX" is_auto=0 want_v6=0 pdp_miss=0 cgp v4 v6 cur_sig last_sig="" prev_carrier="" cur_carrier=""
    case "$pdptype" in ip|ipv4) want_v6=0 ;; *) want_v6=1 ;; esac
    if [ "$want_v6" = "1" ] && command -v rdisc6 >/dev/null 2>&1; then
        rdisc6 -1 -w 2000 -r 1 "$IFNAME" >/dev/null 2>&1 || true
    fi
    [ "$MODEM_VENDOR" = "simcom" ] && [ "$MODEM_PLATFORM" = "qualcomm" ] && check_cid="6"
    [ "$MODEM_VENDOR" = "neoway" ] && check_cid="1"
    if [ "$MODE" = "phone_dhcp" ] || [ "$MODEM_VENDOR" = "openluat" ] || { [ "$MODEM_VENDOR" = "huawei" ] && [ "$MODEM_PLATFORM" = "unisoc" ]; }; then
        is_auto=1
    fi

    # Spawn separate dynamic ${interface}_6 dhcpv6 child instead of running odhcp6c on the same INTERFACE (prevents IPv4/IPv6 wipeout!)
    [ "$want_v6" = "1" ] && ensure_dynamic_dhcpv6

    while [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        if [ -z "$UDHCPC_PID" ] || ! kill -0 "$UDHCPC_PID" 2>/dev/null; then
            INTERFACE="$interface" /sbin/udhcpc -f -p "$UDHCPC_PID_FILE" -i "$IFNAME" -s /lib/netifd/dhcp.script >/dev/null 2>&1 7>&- 8>&- &
            UDHCPC_PID=$!
            UDHCPC_START=$(awk '{print $22}' "/proc/$UDHCPC_PID/stat" 2>/dev/null)
        fi
        sleep 15
        [ "$STOP_REQ" = "0" ] || break
        detach_bridge_master
        clamp_mtu
        cur_carrier=$(cat "/sys/class/net/$IFNAME/carrier" 2>/dev/null || true)
        if [ "$prev_carrier" = "0" ] && [ "$cur_carrier" = "1" ]; then
            logger -t duydoan5g "Carrier recovered on $IFNAME; renewing DHCP"
            [ -n "$UDHCPC_PID" ] && kill -USR1 "$UDHCPC_PID" 2>/dev/null || true
            [ "$want_v6" = "1" ] && command -v rdisc6 >/dev/null 2>&1 && { rdisc6 -1 -w 2000 -r 1 "$IFNAME" >/dev/null 2>&1 || true; }
        fi
        [ -n "$cur_carrier" ] && prev_carrier="$cur_carrier"
        [ "$is_auto" = "1" ] && continue
        [ -c "$AT_PORT" ] || continue

        cgp=$(safe_at_once "$AT_PORT" "AT+CGPADDR=$check_cid")
        [ -n "$cgp" ] || continue
        v4=$(extract_cgpaddr_ipv4 "$cgp")
        v6=$(extract_cgpaddr_ipv6 "$cgp")
        cur_sig="${v4}|${v6}"
        if [ -z "$v4" ] && [ -z "$v6" ]; then
            pdp_miss=$((pdp_miss + 1))
            [ "$pdp_miss" -lt 3 ] && continue
            pdp_miss=0
            logger -t duydoan5g "PDP $check_cid dropped on $IFNAME; re-dialing AT"
            at_dial_activate
            [ -n "$UDHCPC_PID" ] && kill -USR1 "$UDHCPC_PID" 2>/dev/null || true
            [ "$want_v6" = "1" ] && command -v rdisc6 >/dev/null 2>&1 && { rdisc6 -1 "$IFNAME" >/dev/null 2>&1 || true; }
            last_sig=""
        elif [ -n "$last_sig" ] && [ "$cur_sig" != "$last_sig" ]; then
            pdp_miss=0
            [ -n "$UDHCPC_PID" ] && kill -USR1 "$UDHCPC_PID" 2>/dev/null || true
            [ "$want_v6" = "1" ] && command -v rdisc6 >/dev/null 2>&1 && { rdisc6 -1 "$IFNAME" >/dev/null 2>&1 || true; }
            last_sig="$cur_sig"
        else
            pdp_miss=0
            last_sig="$cur_sig"
        fi
    done
    stop_pid_graceful "$UDHCPC_PID" "$UDHCPC_START"
    stop_pid_graceful "$ODHCP6C_PID" "$ODHCP6C_START"
    UDHCPC_PID=""; UDHCPC_START=""
    ODHCP6C_PID=""; ODHCP6C_START=""
    reexec_on_vanish
}

is_usb_phone_tether() {
    [ "$NET_DRV" = "ipheth" ] && return 0
    [ "$MODE" = "at_dhcp" ] || return 1
    read_usb_ids_for_netdev || true
    local usb_root
    usb_root=$(find_usb_root_for_netdev 2>/dev/null || true)
    [ -n "$usb_root" ] && [ -d "$usb_root" ] || return 1
    if find "$usb_root" -maxdepth 4 \( -name 'ttyUSB*' -o -name 'ttyACM*' -o -name 'cdc-wdm*' \) 2>/dev/null | grep -q .; then
        return 1
    fi
    case "${USB_VID}:${USB_PID}" in
        12d1:14db|12d1:14dc) return 0 ;;
    esac
    case "$USB_VID" in
        0e8d|2c7c|2cb7|1508|1199|12dc|3466|1e0e|1a0e|2dee|1bc7|305a|1e2d|3763|1782|413c|05c6|12d1)
            return 1 ;;
    esac
    return 0
}

run_phone_dhcp_monitor() {
    MODE="phone_dhcp"
    run_at_dhcp_monitor
}

wake_hardware
detect_endpoint || { rm -f "$UDHCPC_PID_FILE" "$PID_FILE"; exit 1; }
if is_usb_phone_tether; then
    MODE="phone_dhcp"
fi
# All profiles for this card share one lock, even when it exposes QMI and MBIM.
slot=$(netdev_slot "$IFNAME") || slot="net:$IFNAME"
exec 7>"/var/lock/duydoan5g-${slot}.lock"
if ! flock -x -n 7; then
    logger -t duydoan5g "Modem slot $slot is already in use"
    rm -f "$UDHCPC_PID_FILE" "$PID_FILE"
    exit 1
fi
pre_dial_prepare
logger -t duydoan5g "Starting 5G supervised dialer on $IFNAME (Mode: $MODE, Vendor: $MODEM_VENDOR/$MODEM_PLATFORM, PDP: $MODEM_PDP_IDX, AT: ${AT_PORT:-async}, Driver: ${NET_DRV:-unknown}, Ctrl: ${CTRL_DEV:-none}, APN: $apn)"

if [ "$MODE" = "mtk_pcie" ]; then
    run_mtk_pcie_dial && exit 0
    MODE="at_dhcp"
fi

if [ "$MODE" = "fm350_usb" ]; then
    run_fm350_usb_dial
    exit 0
fi

if [ "$MODE" = "phone_dhcp" ]; then
    run_phone_dhcp_monitor
    exit 0
fi

if [ "$MODE" = "at_dhcp" ]; then
    run_at_dhcp_monitor
    exit 0
fi

fail_streak=0
caps_fail_streak=0
while [ "$STOP_REQ" = "0" ]; do
    reexec_on_vanish
    touch "$DIALING_FLAG"
    connected=1
    if [ -c "$CTRL_DEV" ]; then
        if [ "$MODE" = "cm_mbim" ] || [ "$NET_DRV" = "cdc_mbim" ]; then
            run_native_mbim && connected=0
        else
            run_native_qmi && connected=0
        fi
    fi
    rm -f "$DIALING_FLAG"
    if [ "$connected" = "0" ]; then
        fail_streak=0
        caps_fail_streak=0
    else
        if [ "$MBIM_LAST_FAIL_STAGE" = "caps" ]; then
            caps_fail_streak=$((caps_fail_streak + 1))
            recover_stalled_mbim_caps "$caps_fail_streak" || true
        else
            caps_fail_streak=0
        fi
        [ "$fail_streak" -lt 4 ] && fail_streak=$((fail_streak + 1))
    fi
    sleep "$((2 << fail_streak))"
done
# [/VERIFIED-GOLDEN]
