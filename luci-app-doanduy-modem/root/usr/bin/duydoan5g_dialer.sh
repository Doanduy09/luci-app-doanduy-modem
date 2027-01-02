#!/bin/sh
# [VERIFIED-GOLDEN: part3-supervised-5g-dialer | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Supervised Netifd Dialer (MBIM/QMI/DHCP)
. /lib/functions.sh
. /lib/netifd/netifd-proto.sh
# Embedded udhcpc callback for proto=duydoan5g (no_device=1 requires explicit netdev in proto_init_update, never "*").
# Runs BEFORE any dialer lock/PID initialization so udhcpc's overwritten $interface (=netdev) never creates bogus state.
if [ "${DUYDOAN5G_UDHCPC_HOOK:-0}" = "1" ]; then
    _dh_act="${1:-}"
    _dh_if="${DUYDOAN5G_IFACE:-}"
    _dh_nd="${DUYDOAN5G_NETDEV:-${interface:-}}"
    _dh_gen="${DUYDOAN5G_GEN:-}"
    _dh_tok="${DUYDOAN5G_DHCP_TOKEN:-}"
    _dh_idx="${DUYDOAN5G_IFINDEX:-}"
    _dh_met="${DUYDOAN5G_METRIC:-10}"
    _dh_run="${WWAN_RUN_DIR:-/var/run/doanduy}"
    _dh_ld="${WWAN_LOCK_DIR:-/var/lock}"
    _dh_sys="${WWAN_SYSFS:-/sys}"
    case "$_dh_act" in deconfig|bound|renew) ;; *) exit 0 ;; esac
    case "$_dh_if" in ''|*[!A-Za-z0-9_.-]*) exit 0 ;; esac
    case "$_dh_nd" in ''|'*'|*[!A-Za-z0-9_.-]*) exit 0 ;; esac
    _dh_safe_if=$(printf '%s' "$_dh_if" | tr -cd 'A-Za-z0-9_.-')
    _dh_safe_nd=$(printf '%s' "$_dh_nd" | tr -cd 'A-Za-z0-9_.-')
    mkdir -p "$_dh_run" "$_dh_ld" 2>/dev/null || true
    _dh_cb_lk="${_dh_ld}/duydoan5g_dhcp_cb_${_dh_safe_if}.lock"
    _dh_tok_f="${_dh_run}/dhcp4_active_tok_${_dh_safe_if}"
    _dh_lease_f="${_dh_run}/dhcp4_lease_${_dh_safe_if}"
    _dh_retry_f="${_dh_run}/dhcp4_withdraw_retry_${_dh_safe_if}"
    _dh_id_f="${_dh_run}/duydoan5g_${_dh_safe_if}.id"
    _dh_cl_f="${_dh_run}/claimed_netdev_${_dh_safe_nd}"
    _dh_valid_ipv4() {
        case "${1:-}" in *[!0-9.]*|.*|*.|*..*|"") return 1 ;; esac
        printf '%s' "$1" | awk -F. 'NF==4{ok=1;for(i=1;i<=4;i++){if($i+0>255||length($i)>3)ok=0}exit !ok} {exit 1}'
    }
    _dh_parse_rfc3442() {
        # Emit "target/mask|gw" per valid tuple; reject malformed entries.
        set -- $1
        local _max=128 _dst="" _gw="" _t="" _m=""
        while [ $# -ge 2 ] && [ "$_max" -gt 0 ]; do
            _dst="$1"; _gw="$2"; shift 2
            case "$_dst" in */*) _t="${_dst%%/*}"; _m="${_dst##*/}" ;; *) continue ;; esac
            case "$_m" in ''|*[!0-9]*) continue ;; esac
            [ "$_m" -ge 0 ] && [ "$_m" -le 32 ] 2>/dev/null || continue
            _dh_valid_ipv4 "$_t" || continue
            _dh_valid_ipv4 "$_gw" || continue
            printf '%s|%s|%s\n' "$_t" "$_m" "$_gw"
            _max=$((_max - 1))
        done
    }
    _dh_rc=0
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_dh_cb_lk"; } 2>/dev/null || exit 0
            _wi=0
            while ! flock -x -n 6 2>/dev/null; do
                _wi=$((_wi + 1))
                [ "$_wi" -ge 30 ] && exit 0
                usleep 100000 2>/dev/null || sleep 1
            done
        fi
        # Revalidate active token, live owner PID+start_ticks+gen, claimed netdev, and ifindex under cb lock.
        [ -r "$_dh_tok_f" ] || exit 0
        _live_tok=$(tr -d '\r\n' < "$_dh_tok_f" 2>/dev/null || true)
        [ -n "$_dh_tok" ] && [ "$_live_tok" = "$_dh_tok" ] || exit 0
        if [ -r "$_dh_id_f" ]; then
            IFS='|' read -r _id_p _id_t _id_g < "$_dh_id_f" 2>/dev/null || exit 0
            [ -n "$_dh_gen" ] && [ "$_id_g" = "$_dh_gen" ] || exit 0
            case "$_id_p" in ''|*[!0-9]*) exit 0 ;; esac
            kill -0 "$_id_p" 2>/dev/null || exit 0
            if [ -n "$_id_t" ] && [ "$_id_t" != "0" ] && [ -r "/proc/${_id_p}/stat" ]; then
                _cur_t=$(sed 's/^.*)[[:space:]]*//' "/proc/${_id_p}/stat" 2>/dev/null | awk '{print $20}')
                [ -n "$_cur_t" ] && [ "$_cur_t" = "$_id_t" ] || exit 0
            fi
        else
            exit 0
        fi
        if [ -r "$_dh_cl_f" ]; then
            IFS='|' read -r _cl_i _cl_p _cl_t _cl_g < "$_dh_cl_f" 2>/dev/null || exit 0
            [ "$_cl_i" = "$_dh_if" ] && [ "$_cl_g" = "$_dh_gen" ] || exit 0
        fi
        if [ -n "$_dh_idx" ]; then
            _cur_idx=$(tr -cd '0-9' < "${_dh_sys}/class/net/${_dh_nd}/ifindex" 2>/dev/null || true)
            [ -n "$_cur_idx" ] && [ "$_cur_idx" = "$_dh_idx" ] || exit 0
        fi
        _dh_def_rt=$(uci -q get "network.${_dh_if}.defaultroute" 2>/dev/null || echo 1)
        _dh_peerdns=$(uci -q get "network.${_dh_if}.peerdns" 2>/dev/null || echo 1)
        _dh_uci_met=$(uci -q get "network.${_dh_if}.metric" 2>/dev/null || true)
        _dh_use_met=""
        [ -z "$_dh_uci_met" ] && _dh_use_met="$_dh_met"
        case "$_dh_act" in
            bound|renew)
                _dh_valid_ipv4 "${ip:-}" || exit 0
                _sub="${subnet:-255.255.255.0}"
                _dh_valid_ipv4 "$_sub" || _sub="255.255.255.0"
                proto_init_update "$_dh_nd" 1
                proto_add_ipv4_address "$ip" "$_sub"
                _ip_net=""; _gw_net=""; _NETWORK=""
                if command -v ipcalc.sh >/dev/null 2>&1; then
                    eval "$(ipcalc.sh "${ip}/${_sub}" 2>/dev/null | grep -E '^NETWORK=')"
                    _ip_net="${NETWORK:-}"
                elif command -v ipcalc >/dev/null 2>&1; then
                    _NETWORK=""
                    ipcalc "${ip}/${_sub}" >/dev/null 2>&1 && _ip_net="${NETWORK:-}"
                fi
                # RFC 3442 precedence: option 121 (staticroutes) > option 249 (msstaticroutes) > router; suppress $router when classless routes exist.
                _cl_src=""
                [ -n "${staticroutes:-}" ] && _cl_src="$staticroutes"
                [ -z "$_cl_src" ] && [ -n "${msstaticroutes:-}" ] && _cl_src="$msstaticroutes"
                _added_cl=0
                if [ -n "$_cl_src" ]; then
                    _cl_tuples=$(_dh_parse_rfc3442 "$_cl_src")
                    while IFS='|' read -r _rt _rm _rg; do
                        [ -n "$_rt" ] || continue
                        if [ "$_rt" = "0.0.0.0" ] && [ "$_rm" = "0" ] && [ "$_dh_def_rt" = "0" ]; then
                            _added_cl=1
                            continue
                        fi
                        if [ -n "$_dh_use_met" ]; then
                            proto_add_ipv4_route "$_rt" "$_rm" "$_rg" "$ip" "$_dh_use_met"
                        else
                            proto_add_ipv4_route "$_rt" "$_rm" "$_rg" "$ip"
                        fi
                        _added_cl=1
                    done <<EOF_DD_CL
$_cl_tuples
EOF_DD_CL
                fi
                if [ "$_added_cl" -eq 0 ] && [ "$_dh_def_rt" != "0" ]; then
                    for _rg in ${router:-}; do
                        _dh_valid_ipv4 "$_rg" || continue
                        _gw_net=""
                        if command -v ipcalc.sh >/dev/null 2>&1; then
                            eval "$(ipcalc.sh "${_rg}/${_sub}" 2>/dev/null | grep -E '^NETWORK=')"
                            _gw_net="${NETWORK:-}"
                        fi
                        if [ -n "$_ip_net" ] && [ -n "$_gw_net" ] && [ "$_ip_net" != "$_gw_net" ]; then
                            proto_add_ipv4_route "$_rg" 32 "" "$ip"
                        fi
                        if [ -n "$_dh_use_met" ]; then
                            proto_add_ipv4_route 0.0.0.0 0 "$_rg" "$ip" "$_dh_use_met"
                        else
                            proto_add_ipv4_route 0.0.0.0 0 "$_rg" "$ip"
                        fi
                    done
                fi
                _has_dns=0
                if [ "$_dh_peerdns" != "0" ]; then
                    for _d in ${dns:-}; do
                        _dh_valid_ipv4 "$_d" || continue
                        proto_add_dns_server "$_d"
                        _has_dns=1
                    done
                    if [ "$_has_dns" -eq 0 ]; then
                        proto_add_dns_server 8.8.8.8
                        proto_add_dns_server 1.1.1.1
                    fi
                    for _dom in ${domain:-}; do
                        proto_add_dns_search "$_dom"
                    done
                fi
                proto_add_data
                [ -n "${lease:-}" ] && json_add_int leasetime "$lease"
                [ -n "${serverid:-}" ] && json_add_string dhcpserver "$serverid"
                proto_close_data
                if proto_send_update "$_dh_if"; then
                    rm -f "$_dh_retry_f" 2>/dev/null || true
                    _lt="${_dh_lease_f}.tmp.$$"
                    if printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$_dh_tok" "$_dh_gen" "$_dh_nd" "${_dh_idx:-0}" "$ip" "$_sub" "${router:-}" "${dns:-}" > "$_lt" 2>/dev/null; then
                        mv -f "$_lt" "$_dh_lease_f" 2>/dev/null || rm -f "$_lt" 2>/dev/null || true
                    else
                        rm -f "$_lt" 2>/dev/null || true
                    fi
                else
                    exit 1
                fi
                ;;
            deconfig)
                # Ignore initial startup deconfig before this launch has bound a lease.
                [ -r "$_dh_lease_f" ] || exit 0
                IFS='|' read -r _lf_tok _lf_gen _lf_nd _lf_rest < "$_dh_lease_f" 2>/dev/null || exit 0
                [ "$_lf_tok" = "$_dh_tok" ] && [ "$_lf_gen" = "$_dh_gen" ] || exit 0
                _keep_up=0
                if ip -6 addr show dev "$_dh_nd" scope global 2>/dev/null | grep -q 'inet6 '; then
                    _keep_up=1
                elif command -v ubus >/dev/null 2>&1; then
                    _v6a=$(ubus call "network.interface.${_dh_if}_6" status 2>/dev/null | jsonfilter -e '@["ipv6-address"][0].address' 2>/dev/null || true)
                    [ -n "$_v6a" ] && _keep_up=1
                fi
                proto_init_update "$_dh_nd" "$_keep_up"
                rm -f "$_dh_lease_f" 2>/dev/null || true
                if proto_send_update "$_dh_if"; then
                    rm -f "$_dh_retry_f" 2>/dev/null || true
                else
                    printf '%s|%s\n' "$_dh_tok" "$(date +%s 2>/dev/null || echo 0)" > "$_dh_retry_f" 2>/dev/null || true
                    exit 1
                fi
                ;;
        esac
        exit 0
    ) || _dh_rc=$?
    exit "$_dh_rc"
fi
for _dd_tx_lib in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh "$(dirname "$0")/../lib/doanduy_uci_tx.sh"; do
    [ -n "$_dd_tx_lib" ] && [ -r "$_dd_tx_lib" ] && { . "$_dd_tx_lib"; break; }
done
for _dd_mc_lib in "${DOANDUY_MODEM_COMMON_LIB:-}" /usr/lib/doanduy_modem_common.sh "$(dirname "$0")/../lib/doanduy_modem_common.sh"; do
    [ -n "$_dd_mc_lib" ] && [ -r "$_dd_mc_lib" ] && { . "$_dd_mc_lib"; break; }
done
for _dd_vn_lib in "${DOANDUY_MODEM_VENDORS_LIB:-}" /usr/lib/doanduy_modem_vendors.sh "$(dirname "$0")/../lib/doanduy_modem_vendors.sh"; do
    [ -n "$_dd_vn_lib" ] && [ -r "$_dd_vn_lib" ] && { . "$_dd_vn_lib"; break; }
done

interface="$1"
apn_raw="${2:-}"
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
wwan_proto="${5:-}"
qmap_mux="${6:-}"
auto_apn="${7:-}"
passthrough_mode="${8:-}"
passthrough_port="${9:-}"
passthrough_mgmt_ip="${10:-}"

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
[ -z "$wwan_proto" ] && wwan_proto=$(uci -q get "network.${interface}.wwan_proto" 2>/dev/null)
[ -z "$qmap_mux" ] && qmap_mux=$(uci -q get "network.${interface}.qmap_mux" 2>/dev/null)
[ -z "$auto_apn" ] && auto_apn=$(uci -q get "network.${interface}.auto_apn" 2>/dev/null)
[ -z "$passthrough_mode" ] && passthrough_mode=$(uci -q get "network.${interface}.passthrough_mode" 2>/dev/null)
[ -z "$passthrough_port" ] && passthrough_port=$(uci -q get "network.${interface}.passthrough_port" 2>/dev/null)
[ -z "$passthrough_mgmt_ip" ] && passthrough_mgmt_ip=$(uci -q get "network.${interface}.passthrough_mgmt_ip" 2>/dev/null)
case "$passthrough_mode" in dedicated_bridge) ;; *) passthrough_mode="off" ;; esac
passthrough_port=$(printf '%s' "$passthrough_port" | tr -cd 'A-Za-z0-9._-')
passthrough_mgmt_ip=$(printf '%s' "$passthrough_mgmt_ip" | tr -cd '0-9./')
case "$qmap_mux" in ''|0|*[!0-9]*) qmap_mux="" ;; esac
if [ -n "$qmap_mux" ] && { [ "$qmap_mux" -lt 1 ] || [ "$qmap_mux" -gt 16 ]; }; then
    logger -t duydoan5g "Invalid qmap_mux='$qmap_mux' on $interface (allowed 1..16); ignoring"
    qmap_mux=""
fi
# Respect explicit enterprise/private APNs: enable auto_apn only when explicitly set to 1 or APN is blank/auto.
if [ -z "$auto_apn" ]; then
    case "$(printf '%s' "$apn_raw" | tr 'A-Z' 'a-z')" in
        ''|auto) auto_apn="1" ;;
        *) auto_apn="0" ;;
    esac
fi
[ "$auto_apn" = "1" ] || auto_apn="0"
FACTORY_CID1_APN=""
QMAP_MASTER_IF=""
QMAP_SUB_IF=""
QMAP_BACKEND=""
QMAP_EP_TYPE=""
QMAP_EP_IFACE=""
PROTO_FALLBACK_COUNT=0
PROTO_FALLBACK_WINDOW_START=0
PROTO_FALLBACK_COOLDOWN_UNTIL=0
wwan_proto=$(printf '%s' "$wwan_proto" | tr 'A-Z' 'a-z' | tr -cd 'a-z')
case "$wwan_proto" in mbim|xmm|dhcp|qmi) ;; *) wwan_proto="auto" ;; esac
LSUSB_REC_PROTO=""; LSUSB_VIDPID=""; LSUSB_DESC=""; LSUSB_HOSTLESS_DHCP=0

sanitize_at_val() { printf '%s' "$1" | tr -d '"\r\n;\\'; }
apn=$(sanitize_at_val "$apn")
configured_apn="$apn"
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

WWAN_SYSFS="${WWAN_SYSFS:-/sys}"
WWAN_RUN_DIR="${WWAN_RUN_DIR:-/var/run/doanduy}"
mkdir -p /var/lock /var/run "$WWAN_RUN_DIR" 2>/dev/null
chmod 700 "$WWAN_RUN_DIR" 2>/dev/null || true

_TIMEOUT_KILL_OPT=""
if command -v timeout >/dev/null 2>&1; then
    timeout -k 1 1 true >/dev/null 2>&1 && _TIMEOUT_KILL_OPT="-k 2"
fi

run_to() {
    local secs="$1" close_to=9
    shift
    # Keep FD 9 open when caller genuinely holds the expected per-slot modem_at*.lock (prevents self-deadlock inside read_pcie_sms.lua)
    if [ "${_MODEM_AT_LOCKED:-0}" = "1" ]; then
        if [ -n "${MODEM_EXPECTED_FD9_LOCK:-}" ]; then
            if command -v dd_fd9_matches_lock >/dev/null 2>&1; then
                dd_fd9_matches_lock "$MODEM_EXPECTED_FD9_LOCK" && close_to=8
            elif [ -e /proc/self/fd/9 ] && [ -e "$MODEM_EXPECTED_FD9_LOCK" ]; then
                [ "$(stat -Lc '%d:%i' /proc/self/fd/9 2>/dev/null || readlink -f /proc/self/fd/9 2>/dev/null || echo a)" = "$(stat -Lc '%d:%i' "$MODEM_EXPECTED_FD9_LOCK" 2>/dev/null || readlink -f "$MODEM_EXPECTED_FD9_LOCK" 2>/dev/null || echo b)" ] && close_to=8
            fi
        else
            case "$(readlink -f /proc/self/fd/9 2>/dev/null || readlink /proc/self/fd/9 2>/dev/null || true)" in
                /var/lock/modem_at.lock|*/modem_at.lock|*/modem_at_*.lock) close_to=8 ;;
            esac
        fi
    fi
    if command -v timeout >/dev/null 2>&1; then
        if [ "$close_to" -eq 8 ]; then
            if [ "$(type timeout 2>/dev/null | grep -c function)" -gt 0 ]; then
                ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; timeout $_TIMEOUT_KILL_OPT "$secs" "$@" )
            else
                ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; exec timeout $_TIMEOUT_KILL_OPT "$secs" "$@" )
            fi
        else
            if [ "$(type timeout 2>/dev/null | grep -c function)" -gt 0 ]; then
                ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; timeout $_TIMEOUT_KILL_OPT "$secs" "$@" )
            else
                ( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; exec timeout $_TIMEOUT_KILL_OPT "$secs" "$@" )
            fi
        fi
        return $?
    fi
    if [ "$close_to" -eq 8 ]; then
        "$@" 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- &
    else
        "$@" 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
    fi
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

proc_start_ticks() {
    local _p="${1:-}"
    [ -n "$_p" ] && [ -r "/proc/${_p}/stat" ] || return 0
    # Strip through last ") " so process comm containing spaces/parens NEVER shifts field 20 (starttime)
    sed 's/^.*)[[:space:]]*//' "/proc/${_p}/stat" 2>/dev/null | awk '{print $20}'
}

mono_uptime_s() {
    awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s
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
ID_FILE="${WWAN_RUN_DIR}/duydoan5g_${interface}.id"
UDHCPC_PID_FILE="/var/run/duydoan5g_udhcpc_${interface}.pid"
printf '%s\n' "$$" > "$PID_FILE" 2>/dev/null || true
MY_START_TICKS=$(proc_start_ticks "$$")
DIALER_GEN="$(mono_uptime_s)_$$"
printf '%s|%s|%s\n' "$$" "${MY_START_TICKS:-0}" "$DIALER_GEN" > "$ID_FILE" 2>/dev/null || true
chmod 600 "$ID_FILE" 2>/dev/null || true
DIALING_FLAG="/tmp/duydoan5g_dialing_${interface}"
PIN_FLAG="/var/run/duydoan5g_pin_${interface}"
PHASE_STATE_DIR="${WWAN_RUN_DIR}/modem"
PHASE_CUR="IDLE"
PHASE_REASON="none"
LAST_FAIL_CAUSE="none"

dd_slot_sane_key() {
    printf '%s' "${1:-iface_${interface}}" | tr ':/' '__' | tr -cd 'A-Za-z0-9._-'
}

dd_phase_set() {
    local ph="${1:-IDLE}" rsn="${2:-none}" v4st="${3:-unknown}" v6st="${4:-unknown}" simst="${5:-unknown}"
    local sk="" pd="" pf="" tmpf=""
    PHASE_CUR="$ph"
    PHASE_REASON="$rsn"
    sk=$(dd_slot_sane_key "${slot:-iface_${interface}}")
    pd="${PHASE_STATE_DIR}/${sk}"
    pf="${pd}/phase"
    (
        umask 077
        mkdir -p "$pd" 2>/dev/null && chmod 700 "$pd" 2>/dev/null || exit 0
        tmpf=$(mktemp "${pd}/.phase.XXXXXX" 2>/dev/null || true)
        [ -n "$tmpf" ] && [ ! -L "$tmpf" ] && [ -f "$tmpf" ] || exit 0
        printf 'schema=1\niface=%s\ngen=%s\nphase=%s\npid=%s\nstart_ticks=%s\nsince=%s\nbackoff_since=%s\ntransport=%s\nslot=%s\ndev=%s\nv4=%s\nv6=%s\nsim=%s\nreason=%s\n' \
            "$(printf '%s' "$interface" | tr -cd 'A-Za-z0-9_.-')" \
            "$(printf '%s' "${DIALER_GEN:-0}" | tr -cd 'A-Za-z0-9_.|-')" \
            "$(printf '%s' "$ph" | tr -cd 'A-Za-z0-9_')" \
            "$$" "${MY_START_TICKS:-0}" "$(mono_uptime_s)" "${BACKOFF_FIRST_SINCE:-0}" \
            "$(printf '%s' "${MODE:-unknown}" | tr -cd 'A-Za-z0-9_')" \
            "$(printf '%s' "${slot:-unknown}" | tr -cd 'A-Za-z0-9_.:/-')" \
            "$(printf '%s' "${IFNAME:-none}" | tr -cd 'A-Za-z0-9_.-')" \
            "$(printf '%s' "$v4st" | tr -cd 'A-Za-z0-9_')" \
            "$(printf '%s' "$v6st" | tr -cd 'A-Za-z0-9_')" \
            "$(printf '%s' "$simst" | tr -cd 'A-Za-z0-9_')" \
            "$(printf '%s' "$rsn" | tr -cd 'A-Za-z0-9_.-')" > "$tmpf" && chmod 600 "$tmpf" && mv -f "$tmpf" "$pf"
        # Sanitized atomic UI telemetry (NEVER contains PIN, password, username, IMSI, or raw ICCID!)
        _jt=$(mktemp "${WWAN_TMP_DIR:-/tmp}/.dd_dstate_${interface}.XXXXXX" 2>/dev/null || true)
        if [ -n "$_jt" ] && [ ! -L "$_jt" ] && [ -f "$_jt" ]; then
            printf '{"iface":"%s","phase":"%s","reason":"%s","mode":"%s","vendor":"%s","platform":"%s","slot":"%s","netdev":"%s","qmap_mux":"%s","auto_apn":%s,"pdptype":"%s","fallback_switches":%d,"updated_ts":%s}\n' \
                "$(printf '%s' "$interface" | tr -cd 'A-Za-z0-9_.-')" \
                "$(printf '%s' "$ph" | tr -cd 'A-Za-z0-9_')" \
                "$(printf '%s' "$rsn" | tr -cd 'A-Za-z0-9_.-')" \
                "$(printf '%s' "${MODE:-unknown}" | tr -cd 'A-Za-z0-9_')" \
                "$(printf '%s' "${MODEM_VENDOR:-unknown}" | tr -cd 'A-Za-z0-9_')" \
                "$(printf '%s' "${MODEM_PLATFORM:-unknown}" | tr -cd 'A-Za-z0-9_')" \
                "$(printf '%s' "${slot:-unknown}" | tr -cd 'A-Za-z0-9_.:/-')" \
                "$(printf '%s' "${IFNAME:-none}" | tr -cd 'A-Za-z0-9_.-')" \
                "$(printf '%s' "${qmap_mux:-}" | tr -cd '0-9')" \
                "$([ "${auto_apn:-0}" = "1" ] && printf 'true' || printf 'false')" \
                "$(printf '%s' "${pdptype:-ipv4v6}" | tr -cd 'A-Za-z0-9')" \
                "${PROTO_FALLBACK_COUNT:-0}" \
                "$(date +%s 2>/dev/null || echo 0)" > "$_jt" && chmod 644 "$_jt" && mv -f "$_jt" "${WWAN_TMP_DIR:-/tmp}/duydoan5g_dial_state_${interface}.json" || rm -f "$_jt" 2>/dev/null || true
        fi
    ) 2>/dev/null || true
}

dd_other_slot_active_fd_owner() {
    local sk="" pf="" p_phase="" p_pid="" p_ticks="" cur_ticks="" p_gen="" p_if=""
    sk=$(dd_slot_sane_key "${slot:-}")
    pf="${PHASE_STATE_DIR}/${sk}/phase"
    [ -r "$pf" ] || return 1
    p_if=$(awk -F= '$1=="iface"{print $2; exit}' "$pf" 2>/dev/null)
    [ "$p_if" = "$interface" ] && return 1
    p_phase=$(awk -F= '$1=="phase"{print $2; exit}' "$pf" 2>/dev/null)
    case "$p_phase" in
        DIAL|ONLINE|PREFLIGHT) ;;
        *) return 1 ;;
    esac
    p_pid=$(awk -F= '$1=="pid"{print $2; exit}' "$pf" 2>/dev/null | tr -cd '0-9')
    p_ticks=$(awk -F= '$1=="start_ticks"{print $2; exit}' "$pf" 2>/dev/null | tr -cd '0-9')
    [ -n "$p_pid" ] && [ "$p_pid" != "$$" ] && kill -0 "$p_pid" 2>/dev/null || return 1
    if [ -n "$p_ticks" ] && [ "$p_ticks" != "0" ]; then
        cur_ticks=$(proc_start_ticks "$p_pid")
        [ -n "$cur_ticks" ] && [ "$cur_ticks" != "$p_ticks" ] && return 1
    fi
    return 0
}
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
MBIM_SESSION_GEN=""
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
XMM_DIAL_PORT=""
XMM_CTRL_PORT=""
XMM_NCM_IDX="0"
_DD_SLEEP_PID=""

interruptible_sleep() {
    local _s="${1:-1}"
    [ "$STOP_REQ" = "0" ] || return 0
    sleep "$_s" &
    _DD_SLEEP_PID=$!
    wait "$_DD_SLEEP_PID" 2>/dev/null || true
    _DD_SLEEP_PID=""
}

stop_pid_graceful() {
    local p="$1" exp="$2" max_w="${3:-4}" cur_st="" w=0
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null || return 0
    if [ -n "$exp" ] && [ -r "/proc/$p/stat" ]; then
        cur_st=$(proc_start_ticks "$p")
        [ -n "$cur_st" ] && [ "$cur_st" != "$exp" ] && return 0
    fi
    kill -TERM "$p" 2>/dev/null || true
    while [ "$w" -lt "$max_w" ]; do
        kill -0 "$p" 2>/dev/null || return 0
        usleep 250000 2>/dev/null || { sleep 1; w=$((w + 3)); }
        w=$((w + 1))
    done
    if [ -n "$exp" ] && [ -r "/proc/$p/stat" ]; then
        cur_st=$(proc_start_ticks "$p")
        [ -n "$cur_st" ] && [ "$cur_st" != "$exp" ] && return 0
    fi
    kill -KILL "$p" 2>/dev/null || true
}

dd_retry_dhcp4_withdraw() {
    local _safe_if="" _cb_lk="" _lf="" _rf="" _keep_up=0 _v6a=""
    _safe_if=$(printf '%s' "${interface:-}" | tr -cd 'A-Za-z0-9_.-')
    _cb_lk="${WWAN_LOCK_DIR:-/var/lock}/duydoan5g_dhcp_cb_${_safe_if}.lock"
    _lf="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_lease_${_safe_if}"
    _rf="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_withdraw_retry_${_safe_if}"
    [ -r "$_rf" ] && [ ! -r "$_lf" ] || return 0
    _keep_up=0
    if ip -6 addr show dev "${IFNAME:-}" scope global 2>/dev/null | grep -q 'inet6 '; then
        _keep_up=1
    elif command -v ubus >/dev/null 2>&1; then
        _v6a=$(ubus call "network.interface.${_safe_if}_6" status 2>/dev/null | jsonfilter -e '@["ipv6-address"][0].address' 2>/dev/null || true)
        [ -n "$_v6a" ] && _keep_up=1
    fi
    proto_init_update "${IFNAME:-}" "$_keep_up"
    proto_send_update "$interface" && rm -f "$_rf" 2>/dev/null || return 1
    return 0
}

dd_revoke_dhcp4_client() {
    local _safe_if="" _cb_lk="" _tok_f="" _lf="" _rf="" _rev_rc=0
    _safe_if=$(printf '%s' "${interface:-}" | tr -cd 'A-Za-z0-9_.-')
    _cb_lk="${WWAN_LOCK_DIR:-/var/lock}/duydoan5g_dhcp_cb_${_safe_if}.lock"
    _tok_f="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_active_tok_${_safe_if}"
    _lf="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_lease_${_safe_if}"
    _rf="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_withdraw_retry_${_safe_if}"
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" "${WWAN_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_cb_lk"; } 2>/dev/null || exit 1
            _wi=0
            while ! flock -x -n 6 2>/dev/null; do
                _wi=$((_wi + 1))
                [ "$_wi" -ge 50 ] && exit 1
                usleep 100000 2>/dev/null || sleep 1
            done
        fi
        # Preserve and flush any pending failed-withdrawal retry under cb lock before revoking state.
        if [ -r "$_rf" ] && [ ! -r "$_lf" ]; then
            if command -v dd_retry_dhcp4_withdraw >/dev/null 2>&1 && dd_retry_dhcp4_withdraw; then
                rm -f "$_tok_f" "$_lf" "$_rf" 2>/dev/null || true
                exit 0
            else
                rm -f "$_tok_f" "$_lf" 2>/dev/null || true
                exit 0
            fi
        fi
        rm -f "$_tok_f" "$_lf" "$_rf" 2>/dev/null || true
        exit 0
    ) || _rev_rc=$?
    stop_pid_graceful "$UDHCPC_PID" "$UDHCPC_START" 4
    UDHCPC_PID=""; UDHCPC_START=""
    return "$_rev_rc"
}

dd_teardown_dynamic_dhcpv6() {
    local _v6_if="${interface}_6"
    if command -v ubus >/dev/null 2>&1 && ubus list 2>/dev/null | grep -qx "network.interface.${_v6_if}"; then
        ubus call "network.interface.${_v6_if}" down >/dev/null 2>&1 || true
        ubus call "network.interface.${_v6_if}" remove >/dev/null 2>&1 || true
    fi
    rm -f "/tmp/doanduy_dynv6_${_v6_if}.cfg" 2>/dev/null || true
}

dd_release_claimed_netdev() {
    local _nd="${1:-${IFNAME:-}}" _safe_nd="" _cf="" _lk="" _ci="" _cp="" _ct="" _cg=""
    [ -n "$_nd" ] || return 0
    _safe_nd=$(printf '%s' "$_nd" | tr -cd 'A-Za-z0-9_.-')
    _cf="${WWAN_RUN_DIR:-/var/run/doanduy}/claimed_netdev_${_safe_nd}"
    _lk="${WWAN_LOCK_DIR:-/var/lock}/doanduy_netdev_${_safe_nd}.lock"
    [ -e "$_cf" ] || return 0
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_lk"; } 2>/dev/null || exit 0
            _wi=0
            while ! flock -x -n 6 2>/dev/null; do
                _wi=$((_wi + 1))
                [ "$_wi" -ge 15 ] && exit 0
                usleep 100000 2>/dev/null || sleep 1
            done
        fi
        if [ -r "$_cf" ]; then
            IFS='|' read -r _ci _cp _ct _cg < "$_cf" 2>/dev/null || true
            if [ "$_ci" = "$interface" ] && [ "$_cp" = "$$" ] && [ "$_cg" = "${DIALER_GEN:-}" ]; then
                rm -f "$_cf" 2>/dev/null || true
            fi
        fi
    ) 2>/dev/null || true
}

# Lock-free wait arbitration: claim under leaf lock -> RELEASE lock -> tear down mwan_auto & wait <=2s -> REACQUIRE & revalidate!
dd_claim_netdev_and_evict_mwan() {
    local _nd="${1:-${IFNAME:-}}" _safe_nd="" _cf="" _lk="" _mwan_name="" _w=0 _cl_rc=0
    [ -n "$_nd" ] || return 0
    _safe_nd=$(printf '%s' "$_nd" | tr -cd 'A-Za-z0-9_.-')
    _cf="${WWAN_RUN_DIR:-/var/run/doanduy}/claimed_netdev_${_safe_nd}"
    _lk="${WWAN_LOCK_DIR:-/var/lock}/doanduy_netdev_${_safe_nd}.lock"
    _mwan_name="mwan_auto_$(printf '%s' "$_nd" | sed 's/[^A-Za-z0-9_]/_/g')"
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" "${WWAN_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_lk"; } 2>/dev/null || exit 1
            _wi=0
            while ! flock -x -n 6 2>/dev/null; do
                _wi=$((_wi + 1))
                [ "$_wi" -ge 15 ] && exit 1
                usleep 100000 2>/dev/null || sleep 1
            done
        fi
        if command -v dd_netdev_owned_by_other_uci >/dev/null 2>&1 && dd_netdev_owned_by_other_uci "$_nd" "$interface"; then
            exit 2
        fi
        _ct="${_cf}.tmp.$$"
        printf '%s|%s|%s|%s\n' "$interface" "$$" "${MY_START_TICKS:-0}" "${DIALER_GEN:-0}" > "$_ct" 2>/dev/null && mv -f "$_ct" "$_cf" 2>/dev/null || { rm -f "$_ct" 2>/dev/null || true; exit 1; }
        exit 0
    ) || _cl_rc=$?
    [ "$_cl_rc" -eq 0 ] || return "$_cl_rc"
    # Outside leaf lock: remove transient mwan_auto_* if active AND wait up to 2s even if only its udhcpc PID survives.
    _mp=$(cat "/var/run/udhcpc-${_mwan_name}.pid" 2>/dev/null | tr -cd '0-9' || true)
    _mwan_has_ubus=0
    command -v ubus >/dev/null 2>&1 && ubus list 2>/dev/null | grep -qx "network.interface.${_mwan_name}" && _mwan_has_ubus=1
    if [ "$_mwan_has_ubus" -eq 1 ] || { [ -n "$_mp" ] && kill -0 "$_mp" 2>/dev/null; }; then
        if [ "$_mwan_has_ubus" -eq 1 ]; then
            ubus call "network.interface.${_mwan_name}" down >/dev/null 2>&1 || true
            ubus call "network.interface.${_mwan_name}" remove >/dev/null 2>&1 || true
        fi
        _w=0
        while [ "$_w" -lt 20 ]; do
            _mp=$(cat "/var/run/udhcpc-${_mwan_name}.pid" 2>/dev/null | tr -cd '0-9' || true)
            _mwan_has_ubus=0
            command -v ubus >/dev/null 2>&1 && ubus list 2>/dev/null | grep -qx "network.interface.${_mwan_name}" && _mwan_has_ubus=1
            if [ "$_mwan_has_ubus" -eq 0 ] && { [ -z "$_mp" ] || ! kill -0 "$_mp" 2>/dev/null; }; then
                break
            fi
            usleep 100000 2>/dev/null || { sleep 1; _w=$((_w + 9)); }
            _w=$((_w + 1))
        done
        _mp=$(cat "/var/run/udhcpc-${_mwan_name}.pid" 2>/dev/null | tr -cd '0-9' || true)
        _mwan_has_ubus=0
        command -v ubus >/dev/null 2>&1 && ubus list 2>/dev/null | grep -qx "network.interface.${_mwan_name}" && _mwan_has_ubus=1
        if [ "$_mwan_has_ubus" -eq 1 ] || { [ -n "$_mp" ] && kill -0 "$_mp" 2>/dev/null; }; then
            logger -t duydoan5g "Failed to evict transient $_mwan_name (pid=${_mp:-none}) from $_nd within 2s; aborting claim" 2>/dev/null || true
            dd_release_claimed_netdev "$_nd"
            return 1
        fi
    fi
    # Reacquire leaf lock and revalidate ownership before proceeding.
    _cl_rc=0
    (
        if command -v flock >/dev/null 2>&1; then
            { command exec 6>>"$_lk"; } 2>/dev/null || exit 1
            _wi=0
            while ! flock -x -n 6 2>/dev/null; do
                _wi=$((_wi + 1))
                [ "$_wi" -ge 15 ] && exit 1
                usleep 100000 2>/dev/null || sleep 1
            done
        fi
        IFS='|' read -r _ci _cp _ct _cg < "$_cf" 2>/dev/null || exit 2
        [ "$_ci" = "$interface" ] && [ "$_cp" = "$$" ] && [ "$_cg" = "${DIALER_GEN:-0}" ] || exit 2
        if command -v dd_netdev_owned_by_other_uci >/dev/null 2>&1 && dd_netdev_owned_by_other_uci "$_nd" "$interface"; then
            rm -f "$_cf" 2>/dev/null || true
            exit 2
        fi
        exit 0
    ) || _cl_rc=$?
    return "$_cl_rc"
}

cleanup_and_exit() {
    trap '' TERM INT HUP
    STOP_REQ=1
    [ -n "${_DD_SLEEP_PID:-}" ] && kill "$_DD_SLEEP_PID" 2>/dev/null || true
    mark_last_ip_dropped 2>/dev/null || true
    dd_phase_set "TEARDOWN" "signal_stop" 2>/dev/null || true
    rm -f "$DIALING_FLAG"
    if [ -n "$QMI_CID4$QMI_CID6$QMI_HANDLE4$QMI_HANDLE6" ]; then
        stop_qmi_sessions || logger -t duydoan5g "Failed to stop QMI session(s) cleanly on $IFNAME — CIDs preserved in ledger"
    fi
    [ -n "${qmap_mux:-}" ] && qmap_teardown_subif 2>/dev/null || true
    [ "${PASSTHROUGH_ACTIVE:-0}" = "1" ] && dd_passthrough_teardown "$interface" 2>/dev/null || true
    dd_revoke_dhcp4_client
    stop_pid_graceful "$ODHCP6C_PID" "$ODHCP6C_START" 4
    dd_release_claimed_netdev "$IFNAME"
    if [ "$UMBIM_ACTIVE" = "1" ] && [ -n "$UMBIM_TID" ] && [ -c "$CTRL_DEV" ]; then
        mbim_close_session "$UMBIM_TID" || logger -t duydoan5g "Failed to close MBIM session cleanly on $IFNAME"
    fi
    if [ "$AT_DIAL_ACTIVE" = "1" ]; then
        SAFE_AT_TIMEOUT=2 at_hangup >/dev/null 2>&1 || true
    fi
    dd_phase_set "IDLE" "stopped" 2>/dev/null || true
    rm -f "$UDHCPC_PID_FILE" "$PID_FILE" "$ID_FILE" "${WWAN_RUN_DIR}/dirty_${interface}"
    { command exec 7>&-; } 2>/dev/null || true
    { command exec 8>&-; } 2>/dev/null || true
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

# [WS-D] Restricted D2 Dedicated Bridge Passthrough (strictly non-br-lan, non-Mesh, non-MultiWAN, Ethernet-only!)
dd_passthrough_check_eligible() {
    local modem_dev="$1" pt_port="$2"
    local sys_root="${WWAN_SYSFS:-/sys}" cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
    local arphrd="" drv_name=""
    [ -n "$modem_dev" ] && [ -n "$pt_port" ] || { printf 'error|missing_args\n'; return 1; }
    # Reject raw-IP QMI / QMAP mux / unframed cellular L3 devices!
    if [ -n "${qmap_mux:-}" ]; then
        printf 'error|passthrough_unsupported:qmap_mux_active\n'; return 1
    fi
    if [ -r "${sys_root}/class/net/${modem_dev}/qmi/raw_ip" ] && [ "$(tr -d ' \r\n' < "${sys_root}/class/net/${modem_dev}/qmi/raw_ip" 2>/dev/null)" = "Y" ]; then
        printf 'error|passthrough_unsupported:raw_ip_qmi\n'; return 1
    fi
    if [ -r "${sys_root}/class/net/${modem_dev}/type" ]; then
        arphrd=$(tr -cd '0-9' < "${sys_root}/class/net/${modem_dev}/type" 2>/dev/null || true)
        [ "$arphrd" = "1" ] || { printf 'error|passthrough_unsupported:non_ethernet_arphrd_%s\n' "${arphrd:-none}"; return 1; }
    fi
    if [ -e "${sys_root}/class/net/${modem_dev}/device/driver" ]; then
        drv_name=$(basename "$(readlink -f "${sys_root}/class/net/${modem_dev}/device/driver" 2>/dev/null)" 2>/dev/null || true)
        case "$drv_name" in
            cdc_ether|cdc_ncm|rndis_host|asix|r8152|dummy|veth|"") ;;
            qmi_wwan|qmi_wwan_q|qmi_wwan_f|cdc_mbim|mhi_net|rmnet|rmnet_nss|iosm|mtk_t7xx)
                printf 'error|passthrough_unsupported:driver_%s\n' "$drv_name"; return 1 ;;
        esac
    fi
    # Downstream port must exist, not be br-lan/bridge/bond member, not belong to Mesh or Multi-WAN!
    [ -e "${sys_root}/class/net/${pt_port}" ] || { printf 'error|passthrough_unsupported:port_missing\n'; return 1; }
    case "$pt_port" in
        br-*|lo|wwan*|rmnet*) printf 'error|passthrough_unsupported:forbidden_port_name\n'; return 1 ;;
    esac
    if [ -e "${sys_root}/class/net/${pt_port}/master" ]; then
        local _mname=""
        _mname=$(basename "$(readlink -f "${sys_root}/class/net/${pt_port}/master" 2>/dev/null)" 2>/dev/null || true)
        printf 'error|passthrough_unsupported:port_in_bridge_%s\n' "${_mname:-master}"; return 1
    fi
    if [ -f "${cfg_dir}/network" ]; then
        if awk -v p="$pt_port" '
            function flush_sec() {
                if (indev && isbr && hasp) matched = 1
                if (inif && hasifp) matched = 1
            }
            /^config[[:space:]]+device/ { flush_sec(); indev=1; inif=0; isbr=0; hasp=0; hasifp=0; next }
            /^config[[:space:]]+interface/ { flush_sec(); indev=0; inif=1; isbr=0; hasp=0; hasifp=0; next }
            /^config[[:space:]]+/ { flush_sec(); indev=0; inif=0; isbr=0; hasp=0; hasifp=0; next }
            indev && /option[[:space:]]+type[[:space:]]+.?bridge.?/ { isbr=1 }
            indev && /list[[:space:]]+ports[[:space:]]+/ && $0 ~ ("(^|[[:space:]'\''\"])" p "([[:space:]'\''\"]|$)") { hasp=1 }
            inif && /option[[:space:]]+(device|ifname)[[:space:]]+/ && $0 ~ ("(^|[[:space:]'\''\"])" p "([[:space:]'\''\"]|$)") { hasifp=1 }
            END { flush_sec(); exit matched ? 0 : 1 }
        ' "${cfg_dir}/network" 2>/dev/null; then
            printf 'error|passthrough_unsupported:port_in_uci_bridge\n'; return 1
        fi
    fi
    if [ -f "${cfg_dir}/doanduy_mesh" ] && grep -qE "(^|[[:space:]'\''\"])${pt_port}([[:space:]'\''\"]|$)" "${cfg_dir}/doanduy_mesh" 2>/dev/null; then
        printf 'error|passthrough_unsupported:owned_by_auto_mesh\n'; return 1
    fi
    if [ -f "${cfg_dir}/doanduy_mesh_wired_wan" ] && grep -qE "(^|=)${pt_port}$" "${cfg_dir}/doanduy_mesh_wired_wan" 2>/dev/null; then
        printf 'error|passthrough_unsupported:owned_by_auto_mesh\n'; return 1
    fi
    if [ -f "${cfg_dir}/doanduy_mwan" ] && grep -qE "(^|[[:space:]'\''\"])${pt_port}([[:space:]'\''\"]|$)" "${cfg_dir}/doanduy_mwan" 2>/dev/null; then
        printf 'error|passthrough_unsupported:owned_by_multiwan\n'; return 1
    fi
    printf 'ok|%s|%s\n' "$modem_dev" "$pt_port"
    return 0
}

_dd_valid_ipv4_cidr() {
    local _cidr="$1" _ip="" _pfx="" _o1="" _o2="" _o3="" _o4="" _o=""
    case "$_cidr" in */*) ;; *) return 1 ;; esac
    _ip="${_cidr%/*}"; _pfx="${_cidr#*/}"
    case "$_pfx" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_pfx" -ge 8 ] && [ "$_pfx" -le 30 ] 2>/dev/null || return 1
    case "$_ip" in *[!0-9.]*|.*|*.|*..*) return 1 ;; esac
    IFS='.' read -r _o1 _o2 _o3 _o4 <<EOF_CIDR
$_ip
EOF_CIDR
    [ -n "$_o1" ] && [ -n "$_o2" ] && [ -n "$_o3" ] && [ -n "$_o4" ] || return 1
    for _o in "$_o1" "$_o2" "$_o3" "$_o4"; do
        [ "$_o" -ge 0 ] && [ "$_o" -le 255 ] 2>/dev/null || return 1
    done
    [ "$_o1" -gt 0 ] 2>/dev/null || return 1
    return 0
}

_dd_pt_section_owner() {
    local _cfg="$1" _sec="$2"
    [ -f "$_cfg" ] || return 1
    awk -v s="$_sec" '
        $1 == "config" {
            in_s = 0
            nm = $3; gsub(/['\''"]/, "", nm)
            if (nm == s) { found = 1; in_s = 1 }
            next
        }
        in_s && $1 == "option" && $2 == "doanduy_pt_owner" {
            val = $3; gsub(/['\''"]/, "", val)
            owner = val
        }
        END {
            if (!found) exit 2
            print owner
            exit 0
        }
    ' "$_cfg" 2>/dev/null
}

dd_passthrough_teardown() {
    local iface="$1" force_rb="${2:-}" sys_root="${WWAN_SYSFS:-/sys}" cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
    local nft_tbl="doanduy_pt_$(printf '%s' "$1" | tr -cd 'A-Za-z0-9_')"
    local br_sec="dd_ptbr_$(printf '%s' "$1" | tr -cd 'A-Za-z0-9_')"
    local br_dev="pt$(printf '%s' "$1" | tr -cd 'A-Za-z0-9_' | cut -c1-12)"
    local _own="" _orc=0 _owned=0 _ops_f="" _w=0 _reload_cmd="${DD_PT_NETIFD_RELOAD:-ubus call network reload}"
    # Step A: Delete UCI section ONLY if owned by this exact interface (transactional commit, never collide!)
    if [ -f "${cfg_dir}/network" ]; then
        _own=$(_dd_pt_section_owner "${cfg_dir}/network" "$br_sec") || _orc=$?
        if [ "$_orc" -eq 0 ] && [ "$_own" = "$iface" ]; then
            _owned=1
            if command -v doanduy_uci_tx_commit >/dev/null 2>&1; then
                _ops_f=$(mktemp /tmp/dd_pt_del.XXXXXX 2>/dev/null || true)
                if [ -n "$_ops_f" ]; then
                    printf 'delete %s\n' "$br_sec" > "$_ops_f"
                    doanduy_uci_tx_commit network "$_ops_f" >/dev/null 2>&1 || true
                    rm -f "$_ops_f" 2>/dev/null || true
                fi
            fi
        fi
    fi
    if [ "$_owned" -ne 1 ] && [ "$force_rb" != "--force-rollback" ]; then
        return 0
    fi
    if command -v ubus >/dev/null 2>&1 || [ -n "${DD_PT_NETIFD_RELOAD:-}" ]; then
        $_reload_cmd >/dev/null 2>&1 || true
    fi
    # Step B: Tear down bridge netdev
    ip link set "$br_dev" down >/dev/null 2>&1 || true
    ip link delete "$br_dev" >/dev/null 2>&1 || true
    # Step C: Poll until bridge is positively absent from sysfs
    while [ -e "${sys_root}/class/net/${br_dev}" ] && [ "$_w" -lt "${DD_PT_TEARDOWN_TRIES:-15}" ]; do
        usleep 200000 2>/dev/null || sleep 1
        _w=$((_w + 1))
    done
    # Step D: KEEP nft isolation table active if bridge removal failed!
    if [ -e "${sys_root}/class/net/${br_dev}" ]; then
        logger -t duydoan5g "D2 passthrough teardown kept nft table $nft_tbl active because $br_dev still exists" 2>/dev/null || true
        return 1
    fi
    if command -v nft >/dev/null 2>&1; then
        nft delete table bridge "$nft_tbl" >/dev/null 2>&1 || true
    fi
    return 0
}

dd_passthrough_setup() {
    local iface="$1" modem_dev="$2" pt_port="$3" mgmt_ip="${4:-}"
    local sys_root="${WWAN_SYSFS:-/sys}" cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
    local elig="" nft_tbl="doanduy_pt_$(printf '%s' "$iface" | tr -cd 'A-Za-z0-9_')"
    local br_sec="dd_ptbr_$(printf '%s' "$iface" | tr -cd 'A-Za-z0-9_')"
    local br_dev="pt$(printf '%s' "$iface" | tr -cd 'A-Za-z0-9_' | cut -c1-12)"
    local _own="" _orc=0 _ops_f="" _tx_rc=0 _w=0 _reload_cmd="${DD_PT_NETIFD_RELOAD:-ubus call network reload}"
    elig=$(dd_passthrough_check_eligible "$modem_dev" "$pt_port") || { printf '%s\n' "$elig"; return 1; }
    if [ -n "$mgmt_ip" ] && ! _dd_valid_ipv4_cidr "$mgmt_ip"; then
        printf 'error|passthrough_invalid_mgmt_ip\n'; return 1
    fi
    if ! command -v nft >/dev/null 2>&1; then
        printf 'error|passthrough_unsupported:nft_missing\n'; return 1
    fi
    if ! command -v doanduy_uci_tx_commit >/dev/null 2>&1 || [ ! -f "${cfg_dir}/network" ]; then
        printf 'error|passthrough_unsupported:uci_tx_missing\n'; return 1
    fi
    if ! command -v ubus >/dev/null 2>&1 && [ -z "${DD_PT_NETIFD_RELOAD:-}" ]; then
        printf 'error|passthrough_unsupported:ubus_missing\n'; return 1
    fi
    # Reject collisions with existing unowned UCI section or pre-existing bridge netdev
    _own=$(_dd_pt_section_owner "${cfg_dir}/network" "$br_sec") || _orc=$?
    if [ "$_orc" -eq 0 ] && [ "$_own" != "$iface" ]; then
        printf 'error|passthrough_section_collision\n'; return 1
    fi
    if [ -e "${sys_root}/class/net/${br_dev}" ] && { [ "$_orc" -ne 0 ] || [ "$_own" != "$iface" ]; }; then
        printf 'error|passthrough_bridge_collision\n'; return 1
    fi
    # Scope every rule strictly to ibrname "${br_dev}" with policy accept so br-lan is untouched.
    # Modem-facing ingress is unconditionally dropped from host input; management accepts ONLY iifname "${pt_port}"!
    local mgmt_host="${mgmt_ip%%/*}" mgmt_rules=""
    if [ -n "$mgmt_host" ]; then
        mgmt_rules="ibrname \"${br_dev}\" iifname \"${modem_dev}\" drop
        ibrname \"${br_dev}\" ether type ip udp dport { 67, 68 } drop
        ibrname \"${br_dev}\" ether type ip6 udp dport { 546, 547 } drop
        ibrname \"${br_dev}\" iifname \"${pt_port}\" ether type arp arp daddr ip ${mgmt_host} accept
        ibrname \"${br_dev}\" iifname \"${pt_port}\" ip daddr ${mgmt_host} icmp type echo-request accept
        ibrname \"${br_dev}\" iifname \"${pt_port}\" ip daddr ${mgmt_host} tcp dport { 22, 80, 443 } accept"
    else
        mgmt_rules="ibrname \"${br_dev}\" iifname \"${modem_dev}\" drop
        ibrname \"${br_dev}\" ether type ip udp dport { 67, 68 } drop
        ibrname \"${br_dev}\" ether type ip6 udp dport { 546, 547 } drop"
    fi
    if ! nft -f - >/dev/null 2>&1 <<EOF_NFT_PT
table bridge ${nft_tbl}
flush table bridge ${nft_tbl}
table bridge ${nft_tbl} {
    chain forward {
        type filter hook forward priority 0; policy accept;
        ibrname "${br_dev}" iifname "${modem_dev}" oifname "${pt_port}" accept
        ibrname "${br_dev}" iifname "${pt_port}" oifname "${modem_dev}" accept
        ibrname "${br_dev}" drop
    }
    chain input {
        type filter hook input priority 0; policy accept;
        ${mgmt_rules}
        ibrname "${br_dev}" drop
    }
}
EOF_NFT_PT
    then
        printf 'error|passthrough_unsupported:nft_bridge_failed\n'; return 1
    fi
    # Transactional single-section UCI commit (NEVER bare uci commit network!)
    _ops_f=$(mktemp /tmp/dd_pt_add.XXXXXX 2>/dev/null || true)
    if [ -z "$_ops_f" ]; then
        nft delete table bridge "$nft_tbl" >/dev/null 2>&1 || true
        printf 'error|passthrough_uci_tx_failed\n'; return 1
    fi
    cat > "$_ops_f" <<EOF_PT_OPS
delete ${br_sec}
set ${br_sec}=device
set ${br_sec}.name=${br_dev}
set ${br_sec}.type=bridge
set ${br_sec}.doanduy_pt_owner=${iface}
add_list ${br_sec}.ports=${modem_dev}
add_list ${br_sec}.ports=${pt_port}
EOF_PT_OPS
    doanduy_uci_tx_commit network "$_ops_f" >/dev/null 2>&1 || _tx_rc=$?
    rm -f "$_ops_f" 2>/dev/null || true
    if [ "$_tx_rc" -ne 0 ] && [ "$_tx_rc" -ne 3 ]; then
        if [ "$_tx_rc" -eq 4 ]; then
            dd_passthrough_teardown "$iface" --force-rollback >/dev/null 2>&1 || true
        else
            nft delete table bridge "$nft_tbl" >/dev/null 2>&1 || true
        fi
        printf 'error|passthrough_uci_tx_failed\n'; return 1
    fi
    if ! $_reload_cmd >/dev/null 2>&1; then
        dd_passthrough_teardown "$iface" >/dev/null 2>&1 || true
        printf 'error|passthrough_netifd_reload_failed\n'; return 1
    fi
    # Verify netifd actually created bridge and attached BOTH members
    while [ "$_w" -lt "${DD_PT_VERIFY_TRIES:-25}" ]; do
        if [ -d "${sys_root}/class/net/${br_dev}" ] && \
           [ -e "${sys_root}/class/net/${br_dev}/brif/${modem_dev}" ] && \
           [ -e "${sys_root}/class/net/${br_dev}/brif/${pt_port}" ]; then
            break
        fi
        usleep 200000 2>/dev/null || sleep 1
        _w=$((_w + 1))
    done
    if [ ! -d "${sys_root}/class/net/${br_dev}" ] || \
       [ ! -e "${sys_root}/class/net/${br_dev}/brif/${modem_dev}" ] || \
       [ ! -e "${sys_root}/class/net/${br_dev}/brif/${pt_port}" ]; then
        dd_passthrough_teardown "$iface" >/dev/null 2>&1 || true
        printf 'error|passthrough_bridge_not_applied\n'; return 1
    fi
    if ! ip link set "$modem_dev" up >/dev/null 2>&1 || \
       ! ip link set "$pt_port" up >/dev/null 2>&1 || \
       ! ip link set "$br_dev" up >/dev/null 2>&1; then
        dd_passthrough_teardown "$iface" >/dev/null 2>&1 || true
        printf 'error|passthrough_link_up_failed\n'; return 1
    fi
    if [ -n "$mgmt_ip" ] && ! ip addr replace "$mgmt_ip" dev "$br_dev" >/dev/null 2>&1; then
        dd_passthrough_teardown "$iface" >/dev/null 2>&1 || true
        printf 'error|passthrough_mgmt_ip_failed\n'; return 1
    fi
    logger -t duydoan5g "D2 passthrough bridge $br_dev isolated on $iface (modem=$modem_dev port=$pt_port)" 2>/dev/null || true
    printf 'ok|%s|%s\n' "$br_dev" "$nft_tbl"
    return 0
}

bind_usb_option_driver() {
    local opt_new_id="/sys/bus/usb-serial/drivers/option1/new_id"
    local opt_lock="/var/lock/duydoan5g_usb_newid.lock"
    local opt_mark_dir="/var/run/duydoan5g_opt_bound"
    [ -w "$opt_new_id" ] || return 0
    command -v flock >/dev/null 2>&1 || return 0
    mkdir -p /var/lock "$opt_mark_dir" 2>/dev/null || true
    (
        flock -x -n 7 2>/dev/null || exit 0
        local udev udev_real vid pid vp bound=0
        for udev in /sys/bus/usb/devices/*; do
            [ -r "$udev/idVendor" ] && [ -r "$udev/idProduct" ] || continue
            udev_real=$(readlink -f "$udev" 2>/dev/null)
            [ -d "$udev_real" ] || continue
            vid=$(tr 'A-F' 'a-f' < "$udev/idVendor" 2>/dev/null | tr -cd '0-9a-f')
            pid=$(tr 'A-F' 'a-f' < "$udev/idProduct" 2>/dev/null | tr -cd '0-9a-f')
            vp="${vid}:${pid}"
            # Strictly keep ONLY the 14 approved option_driver=1 VID:PIDs.
            # EXCLUDE option_driver=0 IDs (2c7c:0801, 1782:4e00, 305a:1404, 1e0e:9011) so native MBIM/QMI/RNDIS devices are NEVER hijacked!
            case "$vp" in
                2c7c:0801|1782:4e00|305a:1404|1e0e:9011)
                    continue ;;
                305a:1421|2dee:4d23|2dee:4d38|3466:3301|2c7c:8101|2c7c:0457|3763:3c93|\
                1782:4038|1782:4039|1782:4040|1782:4056|1782:4057|1782:4058|05c6:90d5)
                    # Per-boot dedup: avoid hammering global driver new_id on every dial/watchdog retry
                    [ -f "${opt_mark_dir}/${vid}_${pid}" ] && continue
                    # Guard: never hijack already-bound DM/GPS/flash serial ports
                    if ! find "$udev_real" -maxdepth 3 -name 'ttyUSB*' 2>/dev/null | grep -q .; then
                        logger -t duydoan5g "Binding option1 serial driver for USB ${vp}"
                        if echo "$vid $pid" > "$opt_new_id" 2>/dev/null; then
                            : > "${opt_mark_dir}/${vid}_${pid}" 2>/dev/null || true
                            bound=1
                        fi
                    fi
                    ;;
            esac
        done
        [ "$bound" = "1" ] && sleep 1
        exit 0
    ) 7>"$opt_lock"
    return 0
}

wake_hardware() {
    local f udev_d bcls _cur_usb=""
    echo -1 > /sys/module/usbcore/parameters/autosuspend 2>/dev/null || true
    # Scope USB power optimizations strictly to THIS modem's physical USB parent (never alter unrelated devices or bConfigurationValue)
    for _cand in "/sys/class/net/$IFNAME/device" "/sys/class/usbmisc/${CTRL_DEV##*/}/device" "/sys/class/tty/${AT_PORT##*/}/device"; do
        [ -e "$_cand" ] || continue
        _cur_usb=$(readlink -f "$_cand" 2>/dev/null || true)
        while [ -n "$_cur_usb" ] && [ "$_cur_usb" != "/" ]; do
            [ -r "$_cur_usb/idVendor" ] && { udev_d="$_cur_usb"; break; }
            _cur_usb="${_cur_usb%/*}"
        done
        [ -n "${udev_d:-}" ] && break
    done
    if [ -n "${udev_d:-}" ]; then
        bcls=$(cat "$udev_d/bDeviceClass" 2>/dev/null || true)
        if [ "$bcls" != "09" ]; then
            [ -f "$udev_d/power/control" ] && echo on > "$udev_d/power/control" 2>/dev/null || true
            [ -f "$udev_d/power/autosuspend_delay_ms" ] && echo -1 > "$udev_d/power/autosuspend_delay_ms" 2>/dev/null || true
        fi
    fi
    for f in /sys/bus/mhi/devices/*/power/control; do
        [ -f "$f" ] && echo on > "$f" 2>/dev/null || true
    done
    for f in /sys/bus/pci/devices/*/power/control; do
        [ -r "${f%/power/control}/driver" ] || continue
        case "$(readlink -f "${f%/power/control}/driver" 2>/dev/null || true)" in
            *mhi*|*mtk_t7xx*|*iosm*) echo on > "$f" 2>/dev/null || true ;;
        esac
    done
    bind_usb_option_driver
}

detach_bridge_master() {
    [ -L "/sys/class/net/$IFNAME/master" ] && ip link set dev "$IFNAME" nomaster 2>/dev/null || true
}

netdev_driver() {
    local drv_path
    drv_path=$(readlink "/sys/class/net/$1/device/driver" 2>/dev/null) || return 1
    [ -n "$drv_path" ] && printf '%s\n' "${drv_path##*/}"
}

is_real_wwan_netdev() {
    local name="$1" real_path drv
    [ -n "$name" ] && [ -d "/sys/class/net/$name" ] || return 1
    case "$name" in
        lo|br-*|wlan*|phy*|mhi_swip*|erspan*|gre*|miireg) return 1 ;;
    esac
    real_path=$(readlink -f "/sys/class/net/$name" 2>/dev/null)
    case "$real_path" in
        */mhi*_IP_SW/*) return 1 ;;
    esac
    # Validate known cellular kernel drivers BEFORE excluding conventional Ethernet names (e.g. wan0/eth2 on ECM/RNDIS)!
    drv=$(netdev_driver "$name")
    case "$drv" in
        qmi_wwan|qmi_wwan_q|qmi_wwan_f|cdc_mbim|cdc_ncm|huawei_cdc_ncm|cdc_ether|rndis_host|sierra_net|cdc_subset|ipheth|GobiNet|mhi_net|mtk_t7xx|iosm|rmnet_nss)
            return 0 ;;
        r8152|ax88179_178a|asix|nss-dp|igc|r8169|e1000e|stmmac|mvneta|mvpp2|mtk_soc_eth)
            return 1 ;;
    esac
    case "$name" in
        lan*|wan*|eth0|eth1) return 1 ;;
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
    number=$(stat -Lc '%t:%T' "$dev" 2>/dev/null) || return 1
    major=$(printf '%d' "0x${number%:*}" 2>/dev/null) || return 1
    minor=$(printf '%d' "0x${number#*:}" 2>/dev/null) || return 1
    [ -e "$WWAN_SYSFS/dev/char/$major:$minor" ] || return 1
    printf '%s\n' "$WWAN_SYSFS/dev/char/$major:$minor"
}

matches_user_device() {
    local requested="$user_device" req_lo=""
    req_lo=$(printf '%s' "$requested" | tr 'A-Z' 'a-z')
    case "$req_lo" in
        ''|auto) return 0 ;;
    esac
    case "$requested" in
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

dialer_stat_devino() {
    local follow="$1" path="$2"
    [ -n "$path" ] || return 1
    if command -v stat >/dev/null 2>&1; then
        if [ "$follow" = "L" ]; then
            stat -L -c '%d:%i' "$path" 2>/dev/null
        else
            stat -c '%d:%i' "$path" 2>/dev/null
        fi
        return $?
    fi
    if command -v lua >/dev/null 2>&1; then
        lua -e '
            local ok, fs = pcall(require, "nixio.fs")
            if not ok then os.exit(1) end
            local fn = arg[1] == "L" and fs.stat or fs.lstat
            local st = fn(arg[2])
            if not st or not st.dev or not st.ino then os.exit(1) end
            io.write(tostring(st.dev) .. ":" .. tostring(st.ino) .. "\n")
        ' "$follow" "$path" 2>/dev/null
        return $?
    fi
    return 1
}

_slot_already_claimed_by_other() {
    local _cand_slot="$1"
    [ -n "$_cand_slot" ] || return 1
    if command -v flock >/dev/null 2>&1 && [ -f "/var/lock/duydoan5g-${_cand_slot}.lock" ]; then
        if ! ( exec 8>"/var/lock/duydoan5g-${_cand_slot}.lock" && flock -x -n 8 ) 2>/dev/null; then
            return 0
        fi
    fi
    return 1
}

detect_endpoint() {
    local det_tries=0 _mm_warned=0
    while [ "$STOP_REQ" = "0" ]; do
        _mbim_retry_pending_usb_reauth
        _mbim_retry_pending_pci_rescan
        IFNAME=""; CTRL_DEV=""; NET_DRV=""; MODE=""
        local entry d net drv has_dhcp_modem=0
        local _best_cm_ctrl="" _best_cm_net="" _best_cm_drv="" _best_cm_mode="" _best_cm_auth="" _best_cm_pri=999 _best_cm_sim_absent=0 _cm_mode="" _cm_pri=50 _cand_sim_absent=0

        # Resolve each control endpoint to a data link on the same physical card (honoring lsusb/wwan_proto preference).
        for d in /dev/wwan*qmi* /dev/mhi_QMI* /dev/wwan*mbim* /dev/mhi_MBIM* /dev/cdc-wdm* /dev/qcqmi*; do
            [ -c "$d" ] || continue
            net=$(resolve_netdev_from_ctrl "$d") || continue
            local _du_slot="" _du_root="" _du_if="" _du_net2="" _du_auth_id="" _du_csys="" _du_csys2="" _du_c_id="" _du_n_id="" _du_drv2=""
            _du_slot=$(netdev_slot "$net" 2>/dev/null || true)
            if command -v dd_netdev_owned_by_other_uci >/dev/null 2>&1 && dd_netdev_owned_by_other_uci "$net" "$interface"; then
                continue
            fi
            case "$user_device" in ""|auto|AUTO) _slot_already_claimed_by_other "$_du_slot" && continue ;; esac
            _du_csys=$(control_sysfs "$d" 2>/dev/null || true)
            [ -n "$_du_csys" ] && _du_c_id=$(dialer_stat_devino L "$_du_csys" 2>/dev/null || true)
            _du_n_id=$(dialer_stat_devino L "$WWAN_SYSFS/class/net/${net}/device" 2>/dev/null || true)
            [ -n "$_du_c_id" ] && [ -n "$_du_n_id" ] || continue
            case "$_du_slot" in
                usb:*)
                    _du_root=$(IFNAME="$net" find_usb_root_for_netdev 2>/dev/null || true)
                    [ -n "$_du_root" ] && [ ! -L "$_du_root/authorized" ] && [ -f "$_du_root/authorized" ] || continue
                    _du_auth_id=$(dialer_stat_devino P "$_du_root/authorized" 2>/dev/null || true)
                    [ -n "$_du_auth_id" ] || continue
                    drv=$(netdev_driver "$net" 2>/dev/null) || continue
                    [ -n "$drv" ] || continue
                    _du_if=$(readlink -f "$WWAN_SYSFS/class/net/${net}/device" 2>/dev/null || true)
                    _du_net2=$(resolve_netdev_from_ctrl "$d" 2>/dev/null || true)
                    _du_drv2=$(netdev_driver "$net" 2>/dev/null || true)
                    _du_csys2=$(control_sysfs "$d" 2>/dev/null || true)
                    case "${_du_if}/" in
                        "${_du_root}/"*)
                            if [ "$_du_net2" != "$net" ] || [ "$_du_drv2" != "$drv" ] || [ -z "$_du_csys2" ] || \
                               [ "$(netdev_slot "$net" 2>/dev/null || true)" != "$_du_slot" ] || \
                               [ "$(dialer_stat_devino P "$_du_root/authorized" 2>/dev/null || true)" != "$_du_auth_id" ] || \
                               [ "$(dialer_stat_devino L "$_du_csys2" 2>/dev/null || true)" != "$_du_c_id" ] || \
                               [ "$(dialer_stat_devino L "$WWAN_SYSFS/class/net/${net}/device" 2>/dev/null || true)" != "$_du_n_id" ]; then
                                continue
                            fi
                            ;;
                        *) continue ;;
                    esac
                    ;;
                pci:*)
                    drv=$(netdev_driver "$net" 2>/dev/null) || continue
                    [ -n "$drv" ] || continue
                    _du_csys2=$(control_sysfs "$d" 2>/dev/null || true)
                    [ -n "$_du_csys2" ] || continue
                    [ "$(resolve_netdev_from_ctrl "$d" 2>/dev/null || true)" = "$net" ] || continue
                    [ "$(netdev_slot "$net" 2>/dev/null || true)" = "$_du_slot" ] || continue
                    [ "$(netdev_driver "$net" 2>/dev/null || true)" = "$drv" ] || continue
                    [ "$(dialer_stat_devino L "$_du_csys2" 2>/dev/null || true)" = "$_du_c_id" ] || continue
                    [ "$(dialer_stat_devino L "$WWAN_SYSFS/class/net/${net}/device" 2>/dev/null || true)" = "$_du_n_id" ] || continue
                    ;;
                *)
                    continue
                    ;;
            esac
            case "$drv:$d" in
                mtk_t7xx:*mbim*|mtk_t7xx:*MBIM*) _cm_mode=mtk_pcie ;;
                cdc_mbim:*|*:*mbim*|*:*MBIM*) _cm_mode=cm_mbim ;;
                *) _cm_mode=cm_qmi ;;
            esac
            _cm_pri=25
            if [ "$user_device" = "$d" ] || [ "$user_device" = "$net" ]; then
                _cm_pri=0
            elif [ "$wwan_proto" = "mbim" ]; then
                case "$_cm_mode" in cm_mbim|mtk_pcie) _cm_pri=5 ;; *) _cm_pri=40 ;; esac
            elif [ "$wwan_proto" = "qmi" ]; then
                case "$_cm_mode" in cm_qmi) _cm_pri=5 ;; *) _cm_pri=40 ;; esac
            else
                case "$_du_slot:$_cm_mode" in
                    usb:*:cm_mbim) _cm_pri=12 ;;
                    usb:*:cm_qmi)  _cm_pri=18 ;;
                    pci:*:mtk_pcie) _cm_pri=10 ;;
                    pci:*:cm_qmi)  _cm_pri=14 ;;
                    pci:*:cm_mbim) _cm_pri=18 ;;
                esac
            fi
            _cand_sim_absent=0
            if [ "$_cm_pri" -lt "$_best_cm_pri" ]; then
                if [ -n "${_du_slot:-}" ]; then
                    _sa_f="${WWAN_RUN_DIR:-/var/run/doanduy}/sim_absent_slot_$(dd_slot_sane_key "$_du_slot")"
                    if [ -r "$_sa_f" ]; then
                        IFS='|' read -r _sa_ts _sa_gen < "$_sa_f" 2>/dev/null || true
                        _live_cgen=""
                        command -v dd_netdev_card_gen >/dev/null 2>&1 && _live_cgen=$(dd_netdev_card_gen "$net" 2>/dev/null || true)
                        if [ -n "$_sa_gen" ] && [ -n "$_live_cgen" ] && [ "$_sa_gen" != "$_live_cgen" ]; then
                            rm -f "$_sa_f" 2>/dev/null || true
                        else
                            case "$user_device" in ""|auto|AUTO) _cand_sim_absent=1; _cm_pri=$((_cm_pri + 70)) ;; esac
                        fi
                    fi
                fi
                if [ "$_cm_pri" -lt "$_best_cm_pri" ]; then
                    _best_cm_pri="$_cm_pri"; _best_cm_ctrl="$d"; _best_cm_net="$net"
                    _best_cm_drv="$drv"; _best_cm_mode="$_cm_mode"; _best_cm_auth="$_du_auth_id"; _best_cm_sim_absent="$_cand_sim_absent"
                fi
            fi
        done
        if [ -n "$_best_cm_ctrl" ] && [ "$wwan_proto" != "xmm" ] && [ "$wwan_proto" != "dhcp" ] && [ "$_best_cm_sim_absent" -eq 0 ]; then
            MODE="$_best_cm_mode"; CTRL_DEV="$_best_cm_ctrl"; IFNAME="$_best_cm_net"; NET_DRV="$_best_cm_drv"; USB_AUTH_ID="$_best_cm_auth"
            return 0
        fi

        # 5. USB ECM / NCM (incl. Intel XMM L860-GL/L850-GL) / PCIe iosm / RNDIS / SierraNet / HiLink / iPhone tether
        local dhcp_slots="" _tty_sel_slot="" _best_net="" _best_drv="" _best_ctrl="" _best_pri=999 _cur_pri=50 _mac_l=""
        case "$user_device" in
            /dev/ttyACM*|/dev/ttyUSB*|/dev/ttyFMI*)
                if [ -e "/sys/class/tty/${user_device##*/}/device" ]; then
                    _tty_sel_slot=$(physical_slot "/sys/class/tty/${user_device##*/}/device" 2>/dev/null || true)
                fi
                ;;
            /dev/wwan*at*)
                if [ -e "$WWAN_SYSFS/class/wwan/${user_device##*/}/device" ]; then
                    _tty_sel_slot=$(physical_slot "$WWAN_SYSFS/class/wwan/${user_device##*/}/device" 2>/dev/null || true)
                fi
                ;;
        esac
        for entry in /sys/class/net/*; do
            [ -e "$entry" ] || continue
            net="${entry##*/}"
            is_real_wwan_netdev "$net" || continue
            drv=$(netdev_driver "$net")
            case "$drv" in
                iosm)
                    _ds=$(netdev_slot "$net" 2>/dev/null || true)
                    if command -v dd_netdev_owned_by_other_uci >/dev/null 2>&1 && dd_netdev_owned_by_other_uci "$net" "$interface"; then
                        continue
                    fi
                    case "$user_device" in ""|auto|AUTO) _slot_already_claimed_by_other "$_ds" && continue ;; esac
                    local _iosm_ctrl="" _iosm_cand="" _iosm_csys="" _iosm_cslot=""
                    for _iosm_cand in "${DOANDUY_DEV_ROOT:-/dev}/${net}at"* "${DOANDUY_DEV_ROOT:-/dev}"/wwan*at*; do
                        [ -c "$_iosm_cand" ] || continue
                        _iosm_csys=$(control_sysfs "$_iosm_cand" 2>/dev/null || true)
                        _iosm_cslot=""
                        [ -n "$_iosm_csys" ] && _iosm_cslot=$(physical_slot "$_iosm_csys" 2>/dev/null || physical_slot "$_iosm_csys/device" 2>/dev/null || true)
                        if [ -z "$_ds" ] || [ -z "$_iosm_csys" ] || [ "$_iosm_cslot" = "$_ds" ]; then
                            if [ "$user_device" = "$_iosm_cand" ]; then
                                _iosm_ctrl="$_iosm_cand"
                                break
                            fi
                            [ -n "$_iosm_ctrl" ] || _iosm_ctrl="$_iosm_cand"
                        fi
                    done
                    [ -c "$_iosm_ctrl" ] || continue
                    if matches_user_device "$net" "$_iosm_ctrl" "$_ds" || { [ -n "$_tty_sel_slot" ] && [ "$_tty_sel_slot" = "$_ds" ]; }; then
                        _cur_pri=10
                        [ "$wwan_proto" = "xmm" ] && _cur_pri=2
                        [ "$wwan_proto" = "dhcp" ] && _cur_pri=40
                        { [ "$user_device" = "$net" ] || [ "$user_device" = "$_iosm_ctrl" ]; } && _cur_pri=0
                        if [ "$_cur_pri" -lt "$_best_pri" ]; then
                            _best_pri="$_cur_pri"; _best_net="$net"; _best_drv="$drv"; _best_ctrl="$_iosm_ctrl"
                        fi
                    fi
                    ;;
                cdc_ncm|huawei_cdc_ncm|cdc_ether|rndis_host|sierra_net|cdc_subset|ipheth)
                    _ds=$(netdev_slot "$net" 2>/dev/null || true)
                    if command -v dd_netdev_owned_by_other_uci >/dev/null 2>&1 && dd_netdev_owned_by_other_uci "$net" "$interface"; then
                        continue
                    fi
                    [ -n "$_ds" ] && dhcp_slots="${dhcp_slots} ${_ds}"
                    case "$user_device" in ""|auto|AUTO) _slot_already_claimed_by_other "$_ds" && continue ;; esac
                    if matches_user_device "$net" "" "$_ds" || { [ -n "$_tty_sel_slot" ] && [ "$_tty_sel_slot" = "$_ds" ]; }; then
                        _cur_pri=50
                        _mac_l=$(tr "A-Z" "a-z" < "/sys/class/net/${net}/address" 2>/dev/null || true)
                        if [ "$wwan_proto" = "xmm" ]; then
                            [ "$drv" = "cdc_ncm" ] && _cur_pri=5 || _cur_pri=60
                            [ "$_mac_l" = "00:00:11:12:13:14" ] && _cur_pri=1
                        elif [ "$wwan_proto" = "dhcp" ]; then
                            [ "$_mac_l" = "00:00:11:12:13:14" ] && _cur_pri=40 || _cur_pri=5
                        else
                            [ "$_mac_l" = "00:00:11:12:13:14" ] && _cur_pri=1
                        fi
                        [ "$user_device" = "$net" ] && _cur_pri=0
                        if [ "$_cur_pri" -lt "$_best_pri" ]; then
                            _best_pri="$_cur_pri"; _best_net="$net"; _best_drv="$drv"; _best_ctrl=""
                        fi
                    fi
                    ;;
            esac
        done
        if [ -n "$_best_net" ]; then
            IFNAME="$_best_net"; NET_DRV="$_best_drv"
            local _bn_slot=""
            _bn_slot=$(netdev_slot "$_best_net" 2>/dev/null || true)
            if command -v dd_lsusb_eval_slot >/dev/null 2>&1 && dd_lsusb_eval_slot "${_bn_slot:-$_best_net}"; then
                LSUSB_REC_PROTO="$DD_WWAN_PROTO"; LSUSB_VIDPID="$DD_WWAN_VIDPID"; LSUSB_DESC="$DD_WWAN_DESC"
                [ "$DD_WWAN_MODE" = "hostless_dhcp" ] && LSUSB_HOSTLESS_DHCP=1
            fi
            if [ "$_best_drv" = "iosm" ]; then
                CTRL_DEV="$_best_ctrl"; AT_PORT="$_best_ctrl"; PROTO="xmm"; MODE="xmm_pcie"
            elif [ "$_best_drv" = "cdc_ncm" ] && [ "${LSUSB_REC_PROTO:-}" = "xmm" ]; then
                PROTO="xmm"; MODE="xmm_ncm"
                [ -n "${DD_WWAN_AT:-}" ] && [ -c "${DD_WWAN_AT}" ] && AT_PORT="$DD_WWAN_AT"
            else
                MODE="at_dhcp"
            fi
            return 0
        fi
        if [ -n "$_best_cm_ctrl" ]; then
            MODE="$_best_cm_mode"; CTRL_DEV="$_best_cm_ctrl"; IFNAME="$_best_cm_net"; NET_DRV="$_best_cm_drv"; USB_AUTH_ID="$_best_cm_auth"
            return 0
        fi

        det_tries=$((det_tries + 1))
        if command -v dd_lsusb_detect_wwan >/dev/null 2>&1 && { [ "$det_tries" -eq 1 ] || [ "$det_tries" -eq 3 ] || [ $((det_tries % 15)) -eq 0 ]; }; then
            local _ls_row="" _ls_slot="" _ls_bus="" _ls_vp="" _ls_proto="" _ls_mode="" _ls_net="" _ls_ctrl="" _ls_at="" _ls_drv="" _ls_ven="" _ls_gen="" _ls_sys="" _ls_desc=""
            _ls_row=$(dd_lsusb_detect_wwan "${user_device:-}" 2>/dev/null | head -n 1 || true)
            if [ -n "$_ls_row" ]; then
                IFS='|' read -r _ls_slot _ls_bus _ls_vp _ls_proto _ls_mode _ls_net _ls_ctrl _ls_at _ls_drv _ls_ven _ls_gen _ls_sys _ls_desc <<EOF_LS_WAIT
$_ls_row
EOF_LS_WAIT
                if [ "$_ls_proto" = "usbmode_switch" ] && [ -x /sbin/usbmode ]; then
                    local _um_stamp="/tmp/dd_usbmode_$(printf '%s' "$_ls_vp" | tr -cd '0-9a-fA-F').stamp" _um_now=0 _um_prev=0
                    _um_now=$(mono_uptime_s)
                    [ -r "$_um_stamp" ] && _um_prev=$(tr -cd '0-9' < "$_um_stamp" 2>/dev/null || echo 0)
                    if [ $((_um_now - ${_um_prev:-0})) -ge 60 ] || [ "${_um_prev:-0}" -eq 0 ]; then
                        printf '%s\n' "$_um_now" > "$_um_stamp" 2>/dev/null || true
                        logger -t duydoan5g "[LSUSB] Phát hiện USB WWAN 4G chưa chuyển mode CD-ROM (${_ls_vp} ${_ls_desc}) -> chạy usbmode -s"
                        run_to 5 /sbin/usbmode -s >/dev/null 2>&1 || true
                        sleep 3
                        continue
                    fi
                elif [ "$_ls_proto" = "modemmanager" ] && [ "$det_tries" -ge 3 ] && [ "$_mm_warned" -eq 0 ]; then
                    _mm_warned=1
                    logger -t duydoan5g "[LSUSB] Card WWAN 4G (${_ls_vp} ${_ls_desc}) chỉ lộ cổng Serial (${_ls_at:-tty}) không có netdev -> khuyến nghị dùng proto modemmanager hoặc đổi USB composition"
                fi
            fi
        fi
        # Reject /dev/... selector ONLY when it positively resolves to an attached DHCP-only ECM/RNDIS device (NEVER blocking an absent/enumerating pinned QMI/MBIM modem!)
        case "$user_device" in
            /dev/*)
                if [ -e "$user_device" ] && [ -n "$dhcp_slots" ] && [ "$det_tries" -ge 5 ]; then
                    _sel_slot=""
                    _sel_base="${user_device##*/}"
                    for _scls in tty usbmisc wwan mhi_uci; do
                        if [ -e "/sys/class/${_scls}/${_sel_base}/device" ]; then
                            _sel_slot=$(physical_slot "/sys/class/${_scls}/${_sel_base}/device" 2>/dev/null || true)
                            [ -n "$_sel_slot" ] && break
                        fi
                    done
                    case " $dhcp_slots " in
                        *" $_sel_slot "*)
                            if [ -n "$_sel_slot" ]; then
                                logger -t duydoan5g "Selector '$user_device' belongs to DHCP-only ECM/RNDIS modem ($_sel_slot) — use netdev name or usb:/pci: slot"
                                proto_notify_error "$interface" "INVALID_DEVICE_SELECTOR"
                                proto_block_restart "$interface"
                                return 1
                            fi
                            ;;
                    esac
                fi
                ;;
        esac
        heal_pcie_mhi_id
        sleep 2
    done
    return 1
}

strip_at_urcs() {
    local _keep=""
    case "${1:-}" in
        AT+C5GREG*|at+c5greg*) _keep="C5GREG" ;;
        AT+CEREG*|at+cereg*)   _keep="CEREG" ;;
        AT+CREG*|at+creg*)     _keep="CREG" ;;
        AT+CGREG*|at+cgreg*)   _keep="CGREG" ;;
    esac
    awk -v keep="$_keep" '
        {
            l = $0; gsub(/\r/, "", l)
            t = l; gsub(/^[[:space:]]+|[[:space:]]+$/, "", t)
            if (keep != "" && index(t, "+" keep ":") == 1) { print l; next }
            if (t ~ /^\+(CNEMIU|CEREG|CREG|CGREG|C5GREG|CMTI|CDSI|CGEV|QIND|CTZV|CTZE|NITZ):/) next
            if (t == "RING" || t == "RDY" || t == "Call Ready" || t == "SMS Ready") next
            print l
        }
    '
}

dialer_renew_lease_busy() {
    local port="${1:-}" ld="" b="" gu="" now="" lf=""
    for ld in "${WWAN_LOCK_DIR:-/var/lock}" /var/lock; do
        [ -d "$ld" ] || continue
        if [ -r "$ld/doanduy_sms_renew.grace_until" ]; then
            gu=$(tr -cd '0-9' < "$ld/doanduy_sms_renew.grace_until" 2>/dev/null || true)
            if [ -n "$gu" ]; then
                now=$(date +%s 2>/dev/null || echo 0)
                case "$now" in ''|*[!0-9]*) now=0 ;; esac
                [ "$gu" -gt "$now" ] 2>/dev/null && return 0
            fi
        fi
        if command -v flock >/dev/null 2>&1; then
            if [ -e "$ld/doanduy_sms_renew.lock" ]; then
                ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; flock -s -n 9 2>/dev/null ) 9>>"$ld/doanduy_sms_renew.lock" || return 0
            fi
            if [ -n "$port" ]; then
                b=$(printf '%s' "${port##*/}" | tr -cd 'A-Za-z0-9._-')
                lf="$ld/doanduy_tty_${b}.lock"
                if [ -n "$b" ] && [ -e "$lf" ]; then
                    ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true; flock -s -n 9 2>/dev/null ) 9>>"$lf" || return 0
                fi
            fi
        fi
    done
    return 1
}

dialer_lease_sh_exec='
_p="$1"; _b=$(printf "%s" "${_p##*/}" | tr -cd "A-Za-z0-9._-"); shift
_ldir="${WWAN_LOCK_DIR:-/var/lock}"
mkdir -p "$_ldir" 2>/dev/null || exit 75
if [ "${_DOANDUY_RENEW_OWNER:-0}" != "1" ]; then
    if command -v flock >/dev/null 2>&1; then
        { command exec 6>>"${_ldir}/doanduy_sms_renew.lock"; } 2>/dev/null || exit 75
        flock -s -n 6 2>/dev/null || exit 75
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

safe_at_once() {
    local port="$1" cmd="$2" out="" rc=1 _at_to="" _lua_ms=3000 _lk_ticks=15 _port_lk=""
    [ -c "$port" ] && [ -n "$cmd" ] || return 1
    if command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
        _port_lk=$(dd_at_lock_file_for_port "$port")
    else
        _port_lk="${WWAN_LOCK_DIR:-/var/lock}/modem_at.lock"
    fi
    local _fd9_sh='_lf="$1"; _lk="${2:-15}"; _set="${3:-0}"; shift 3; exec 9>"$_lf" || exit 11; _w=0; while command -v flock >/dev/null 2>&1 && ! flock -x -n 9 2>/dev/null; do _w=$((_w+1)); [ "$_w" -ge "$_lk" ] && exit 11; usleep 200000 2>/dev/null || sleep 1; done; [ "$_set" = "1" ] && export _MODEM_AT_LOCKED=1; exec "$@"'
    case "${SAFE_AT_TIMEOUT:-}" in
        ""|*[!0-9]*) ;;
        *)
            _at_to="$SAFE_AT_TIMEOUT"
            _lk_ticks=5
            [ "$_at_to" -gt 1 ] && _lua_ms=$(( (_at_to - 1) * 1000 )) || _lua_ms=800
            ;;
    esac
    dialer_renew_lease_busy "$port" && return 75
    # Even when caller holds canonical AT lock FD 9 (_MODEM_AT_LOCKED=1), ALWAYS wrap leaf I/O in bounded timeout
    # while parent subshell retains FD 9; verify FD 9 is actually open on this slot's lock file before trusting _MODEM_AT_LOCKED=1!
    local _fd9_locked=0 _fd9_lkp="" _want_lkp=""
    if [ "${_MODEM_AT_LOCKED:-0}" = "1" ]; then
        if command -v dd_fd9_matches_lock >/dev/null 2>&1; then
            dd_fd9_matches_lock "$_port_lk" && _fd9_locked=1
        elif [ -e /proc/self/fd/9 ] && [ -e "$_port_lk" ]; then
            _fd9_lkp=$(stat -Lc '%d:%i' /proc/self/fd/9 2>/dev/null || readlink -f /proc/self/fd/9 2>/dev/null || true)
            _want_lkp=$(stat -Lc '%d:%i' "$_port_lk" 2>/dev/null || readlink -f "$_port_lk" 2>/dev/null || true)
            if [ -n "$_fd9_lkp" ] && [ "$_fd9_lkp" = "$_want_lkp" ]; then
                _fd9_locked=1
            fi
        fi
    fi
    if [ "$_fd9_locked" -eq 1 ]; then
        if [ -x /usr/bin/read_pcie_sms.lua ]; then
            out=$(MODEM_EXPECTED_FD9_LOCK="$_port_lk" _MODEM_AT_LOCKED=1 run_to "${_at_to:-5}" /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$_lua_ms" --at "$cmd" 2>/dev/null)
            rc=$?
            [ "$rc" -eq 75 ] && return 75
            [ -n "$out" ] && printf '%s\n' "$out" | strip_at_urcs "$cmd"
            return "$rc"
        fi
        dialer_renew_lease_busy "$port" && return 75
        if command -v sms_tool >/dev/null 2>&1; then
            out=$(MODEM_EXPECTED_FD9_LOCK="$_port_lk" _MODEM_AT_LOCKED=1 run_to "${_at_to:-4}" sh -c "$dialer_lease_sh_exec" _ "$port" sms_tool -d "$port" at "$cmd" 2>/dev/null)
            rc=$?
            [ "$rc" -eq 75 ] && return 75
            [ -n "$out" ] && printf '%s\n' "$out" | strip_at_urcs "$cmd"
            return "$rc"
        fi
        return 1
    fi
    # Standalone single-command AT call: NEVER open FD 9 in an outer shell! Pass _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 ONLY to run_to child
    # so run_to closes FDs 4..9 before exec timeout, parent _MODEM_AT_LOCKED is preserved, and modem_lock_run acquires FD 9 inside the exec'd leaf!
    case "$port" in
        /dev/wwan*|/dev/mhi*|/dev/ttyFMI*)
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-11}" modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$_lua_ms" --at "$cmd" 2>/dev/null)
                    rc=$?
                else
                    out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-11}" sh -c "$_fd9_sh" _ "$_port_lk" "$_lk_ticks" 1 /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$_lua_ms" --at "$cmd" 2>/dev/null)
                    rc=$?
                fi
                [ "$rc" -eq 75 ] && return 75
                [ -n "$out" ] && printf '%s\n' "$out" | strip_at_urcs "$cmd"
                return "$rc"
            fi
            dialer_renew_lease_busy "$port" && return 75
            if command -v sms_tool >/dev/null 2>&1; then
                if command -v modem_lock_run >/dev/null 2>&1; then
                    out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-3}" sh -c "$dialer_lease_sh_exec" _ "$port" modem_lock_run sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    rc=$?
                else
                    out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-3}" sh -c "$_fd9_sh" _ "$_port_lk" "$_lk_ticks" 0 sh -c "$dialer_lease_sh_exec" _ "$port" sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    rc=$?
                fi
                [ "$rc" -eq 75 ] && return 75
                [ -n "$out" ] && printf '%s\n' "$out" | strip_at_urcs "$cmd"
                return "$rc"
            fi
            return 1
            ;;
        *)
            if command -v modem_lock_run >/dev/null 2>&1; then
                if [ -x /usr/bin/read_pcie_sms.lua ]; then
                    out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-4}" modem_lock_run /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$_lua_ms" --at "$cmd" 2>/dev/null)
                    rc=$?
                    [ "$rc" -eq 75 ] && return 75
                    if [ "$rc" -eq 0 ] || [ -n "$out" ] || [ -n "$_at_to" ]; then
                        [ -n "$out" ] && printf '%s\n' "$out" | strip_at_urcs "$cmd"
                        return "$rc"
                    fi
                fi
                dialer_renew_lease_busy "$port" && return 75
                if command -v sms_tool >/dev/null 2>&1; then
                    out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-3}" sh -c "$dialer_lease_sh_exec" _ "$port" modem_lock_run sms_tool -d "$port" at "$cmd" 2>/dev/null)
                    rc=$?
                    [ "$rc" -eq 75 ] && return 75
                    [ -n "$out" ] && { printf '%s\n' "$out" | strip_at_urcs "$cmd"; return "$rc"; }
                    return 1
                fi
                if command -v atinout >/dev/null 2>&1; then
                    out=$(printf '%s\r\n' "$cmd" | _MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-3}" sh -c "$dialer_lease_sh_exec" _ "$port" modem_lock_run atinout - "$port" - 2>/dev/null)
                    rc=$?
                    [ "$rc" -eq 75 ] && return 75
                    [ -n "$out" ] && { printf '%s\n' "$out" | strip_at_urcs "$cmd"; return "$rc"; }
                fi
                return 1
            fi
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                out=$(_MODEM_AT_LOCKED=0 _AT_FLOCKED=0 run_to "${_at_to:-4}" sh -c "$_fd9_sh" _ "$_port_lk" "$_lk_ticks" 1 /usr/bin/read_pcie_sms.lua -p "$port" --at-timeout "$_lua_ms" --at "$cmd" 2>/dev/null)
                rc=$?
                [ "$rc" -eq 75 ] && return 75
                [ -n "$out" ] && printf '%s\n' "$out" | strip_at_urcs "$cmd"
                return "$rc"
            fi
            return 1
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
            if (low !~ /^fe[89ab]/ && low !~ /^ff/ && low !~ /^::/ && low !~ /^[0:]+$/) { print; next }
        }
        /^[0-9.]+$/ {
            n = split($0, o, ".")
            if (n == 16) {
                valid = 1; nonzero_hi = 0
                for (i = 1; i <= 16; i++) {
                    if (o[i] !~ /^[0-9]+$/ || length(o[i]) > 3 || o[i] + 0 > 255) { valid = 0; break }
                    if (i <= 8 && o[i] + 0 != 0) nonzero_hi = 1
                }
                if (valid && nonzero_hi && o[1] + 0 != 255 && !(o[1] + 0 == 254 && o[2] + 0 >= 128 && o[2] + 0 <= 191)) {
                    printf "%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x\n",
                        o[1]+0,o[2]+0,o[3]+0,o[4]+0,o[5]+0,o[6]+0,o[7]+0,o[8]+0,o[9]+0,o[10]+0,o[11]+0,o[12]+0,o[13]+0,o[14]+0,o[15]+0,o[16]+0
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

    if command -v dd_allowed_usb_at_ifnums >/dev/null 2>&1; then
        prio_ifnums=$(dd_allowed_usb_at_ifnums "$USB_VID" "$USB_PID" 2>/dev/null || true)
    else
        case "${USB_VID}:${USB_PID}" in
            0e8d:7127) prio_ifnums="06 03" ;;
            0e8d:7126) prio_ifnums="06 03 04" ;;
            2c7c:0457) prio_ifnums="02 07" ;;
            2c7c:0900|2c7c:7001) prio_ifnums="04 05" ;;
            2c7c:0801|2c7c:0901|2c7c:6001|2c7c:6002|2c7c:6005|2c7c:6026) prio_ifnums="02 03 04" ;;
            2c7c:*|1e0e:9001) prio_ifnums="02 03" ;;
            1bc7:105*|1bc7:106*|1bc7:107*|1bc7:108*|1bc7:1201) prio_ifnums="04 05 03" ;;
            1bc7:*) prio_ifnums="02 03 04 05" ;;
            8087:*|2cb7:0007|2cb7:0009|2cb7:000a|2cb7:0210|1199:a001|1519:0452) prio_ifnums="06 04 08 02 00" ;;
            1199:*|2cb7:*|1508:*) prio_ifnums="02 03 04 05" ;;
            413c:*|0489:*) prio_ifnums="02 03 04" ;;
            1e0e:9011) prio_ifnums="04 05" ;;
            1782:4e00) prio_ifnums="00 03" ;;
            305a:1421|305a:1404|2dee:4d23|3763:3c93) prio_ifnums="01" ;;
            2dee:4d38) prio_ifnums="03" ;;
            1782:4038|1782:4039|1782:4040|1782:4056|1782:4057|1782:4058) prio_ifnums="02" ;;
            05c6:90d5) prio_ifnums="02 03 05" ;;
            05c6:*) prio_ifnums="02 03 04" ;;
        esac
    fi

    if [ -n "$usb_root" ] && [ -d "$usb_root" ]; then
        for ifdir in "$usb_root"/*; do
            [ -r "$ifdir/interface" ] || continue
            case " $(tr 'A-Z' 'a-z' < "$ifdir/interface" 2>/dev/null | tr -cs 'a-z0-9' ' ') " in
                *" at "*)
                    for tpath in $(find "$ifdir" -maxdepth 3 \( -name 'ttyUSB[0-9]*' -o -name 'ttyACM[0-9]*' \) 2>/dev/null | sort); do
                        if ! command -v dd_port_allowed_for_usb >/dev/null 2>&1 || dd_port_allowed_for_usb "$ifdir" "$USB_VID" "$USB_PID"; then
                            append_unique_port "/dev/${tpath##*/}"
                        fi
                    done
                    ;;
            esac
        done
        for ifnum in $prio_ifnums; do
            for ifdir in "$usb_root"/*; do
                [ -r "$ifdir/bInterfaceNumber" ] || continue
                [ "$(tr 'A-F' 'a-f' < "$ifdir/bInterfaceNumber" 2>/dev/null | tr -cd '0-9a-f')" = "$ifnum" ] || continue
                if command -v dd_port_allowed_for_usb >/dev/null 2>&1 && ! dd_port_allowed_for_usb "$ifdir" "$USB_VID" "$USB_PID"; then
                    continue
                fi
                for tpath in $(find "$ifdir" -maxdepth 3 \( -name 'ttyUSB[0-9]*' -o -name 'ttyACM[0-9]*' \) 2>/dev/null | sort); do
                    append_unique_port "/dev/${tpath##*/}"
                done
            done
        done
        if [ "${USB_VID}:${USB_PID}" != "0e8d:7127" ]; then
            for tpath in $(find "$usb_root" -maxdepth 4 \( -name 'ttyUSB[0-9]*' -o -name 'ttyACM[0-9]*' \) 2>/dev/null | sort); do
                if command -v dd_port_allowed_for_usb >/dev/null 2>&1 && ! dd_port_allowed_for_usb "$tpath" "$USB_VID" "$USB_PID"; then
                    continue
                fi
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

    local custom_port="" if_slot="" cp_slot="" cp_base="" cp_cls="" cp_sys="" cp_vid="" cp_pid="" cp_ifn="" _new_cands="" _c="" _cp_owner="" _live_uid="" _live_ck="" _pin_row="" _pin_ifn="" _pin_port=""
    if [ -n "$usb_root" ] && [ -d "$usb_root" ] && command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
        _live_uid=$(dd_resolve_card_uid_sysfs "$usb_root" 2>/dev/null || true)
        _live_ck=$(dd_sanitize_card_key "$_live_uid")
    elif [ -n "$pci_root" ] && [ -d "$pci_root" ] && command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
        _live_uid=$(dd_resolve_card_uid_sysfs "$pci_root" 2>/dev/null || true)
        _live_ck=$(dd_sanitize_card_key "$_live_uid")
    fi
    if [ -n "$_live_ck" ] && command -v dd_card_pin_read >/dev/null 2>&1; then
        _pin_row=$(dd_card_pin_read "$_live_ck" 2>/dev/null || true)
        if [ -n "$_pin_row" ]; then
            _pin_ifn="${_pin_row%%|*}"; _pin_port="${_pin_row#*|}"; _pin_port="${_pin_port%%|*}"
            if [ -n "$_pin_port" ] && [ -c "$_pin_port" ]; then
                _new_cands="$_pin_port"
                for _c in $CAND_PORTS; do
                    [ "$_c" = "$_pin_port" ] || _new_cands="${_new_cands} $_c"
                done
                CAND_PORTS="$_new_cands"
            fi
        fi
    fi
    if [ -r /etc/custom_at_port ]; then
        custom_port=$(tr -d ' \r\n\t' < /etc/custom_at_port 2>/dev/null || true)
        [ -r /etc/config/.custom_at_port_owner ] && _cp_owner=$(tr -d ' \r\n\t' < /etc/config/.custom_at_port_owner 2>/dev/null || true)
        case "$custom_port" in
            *..*) ;;
            /dev/ttyUSB[0-9]*|/dev/ttyACM[0-9]*|/dev/ttyFMI[0-9]*|/dev/wwan*at*|/dev/mhi_DUN*)
                if [ -c "$custom_port" ] && { [ -z "$_cp_owner" ] || [ -z "$_live_ck" ] || [ "$_cp_owner" = "$_live_ck" ]; }; then
                    if_slot=$(netdev_slot "$IFNAME" 2>/dev/null || true)
                    cp_base="${custom_port##*/}"
                    for cp_cls in tty usbmisc wwan mhi_uci; do
                        if [ -e "/sys/class/${cp_cls}/${cp_base}/device" ]; then
                            cp_sys=$(readlink -f "/sys/class/${cp_cls}/${cp_base}/device" 2>/dev/null || true)
                            cp_slot=$(physical_slot "/sys/class/${cp_cls}/${cp_base}/device" 2>/dev/null || true)
                            [ -n "$cp_slot" ] && break
                        fi
                    done
                    if [ -n "$if_slot" ] && [ -n "$cp_slot" ] && [ "$cp_slot" = "$if_slot" ]; then
                        local _cp_ok=1
                        if [ -n "$cp_sys" ] && command -v dd_port_allowed_for_usb >/dev/null 2>&1; then
                            dd_port_allowed_for_usb "$cp_sys" || _cp_ok=0
                        fi
                        if [ "$_cp_ok" -eq 1 ]; then
                            _new_cands="$custom_port"
                            for _c in $CAND_PORTS; do
                                [ "$_c" = "$custom_port" ] || _new_cands="${_new_cands} $_c"
                            done
                            CAND_PORTS="$_new_cands"
                        fi
                    fi
                fi
                ;;
        esac
    fi

    for p in $CAND_PORTS; do
        [ -c "$p" ] || continue
        out=$(safe_at_once "$p" "ATI" | head -c 512)
        printf '%s' "$out" | grep -qiE '\$GP|\$GN|\$GL|\$BD|Unknown error|\+CGPADDR|ERROR' && continue
        if printf '%s' "$out" | grep -qiE 'Manufacturer:|Model:|Revision:|IMEI:|Sierra|Quectel|Fibocom|FIBOCOM|FM350|Intel|INTEL|L850|L860|XMM7|Huawei|HUAWEI|Simcom|SIMCOM|Meig|MeiG|Neoway|Gosuncn|Telit|Thales|Cinterion|Foxconn|Dell|DW58|DW59|T77W|T99W|Air724|OpenLuat'; then
            AT_PORT="$p"; ATI_INFO="$out"
            dialer_write_synced "/tmp/duydoan5g_at_port_${interface}" "${AT_PORT}
" 2>/dev/null || true
            [ -n "$custom_port" ] || dialer_write_synced /tmp/master_sms_port "${AT_PORT}
" 2>/dev/null || true
            return 0
        fi
        if [ -z "$ok_port" ] && printf '%s' "$out" | tr -d '\r' | grep -qE '^OK$'; then
            ok_port="$p"; ok_out="$out"
        fi
    done

    if [ -n "$ok_port" ]; then
        AT_PORT="$ok_port"; ATI_INFO="$ok_out"
        cgmm=$(safe_at_once "$AT_PORT" "AT+CGMM" | head -c 256)
        [ -n "$cgmm" ] && ATI_INFO=$(printf '%s\n%s\n' "$ATI_INFO" "$cgmm")
        [ -n "$custom_port" ] || dialer_write_synced /tmp/master_sms_port "${AT_PORT}
" 2>/dev/null || true
        return 0
    fi
    return 1
}

read_pci_ids_for_netdev() {
    PCI_VID=""; PCI_DID=""; PCI_SVID=""; PCI_SDID=""; PCI_ROOT_DIR=""
    local pci_root=""
    pci_root=$(find_pci_root_for_netdev 2>/dev/null || true)
    if [ -z "$pci_root" ] && [ -n "${CTRL_DEV:-}" ]; then
        local _cs=""
        _cs=$(control_sysfs "$CTRL_DEV" 2>/dev/null || true)
        if [ -n "$_cs" ]; then
            local _cur=""
            _cur=$(readlink -f "$_cs" 2>/dev/null || true)
            while [ -n "$_cur" ] && [ "$_cur" != "/" ]; do
                if [ -r "$_cur/vendor" ] && [ -r "$_cur/device" ]; then
                    case "${_cur##*/}" in ????:??:??.?) pci_root="$_cur"; break ;; esac
                fi
                _cur="${_cur%/*}"
            done
        fi
    fi
    if [ -n "$pci_root" ] && [ -r "$pci_root/vendor" ] && [ -r "$pci_root/device" ]; then
        PCI_ROOT_DIR="$pci_root"
        PCI_VID=$(sed 's/^0x//' "$pci_root/vendor" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
        PCI_DID=$(sed 's/^0x//' "$pci_root/device" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
        [ -r "$pci_root/subsystem_vendor" ] && PCI_SVID=$(sed 's/^0x//' "$pci_root/subsystem_vendor" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
        [ -r "$pci_root/subsystem_device" ] && PCI_SDID=$(sed 's/^0x//' "$pci_root/subsystem_device" 2>/dev/null | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
        return 0
    fi
    return 1
}

detect_modem_profile() {
    read_usb_ids_for_netdev || true
    PCI_VID=""; PCI_DID=""; PCI_SVID=""; PCI_SDID=""; PCI_ROOT_DIR=""
    [ -z "${USB_VID:-}" ] && { read_pci_ids_for_netdev || true; }
    MODEM_VENDOR="unknown"
    MODEM_PLATFORM="qualcomm"
    MODEM_PDP_IDX="1"

    local vinfo="#${USB_VID:-}:${USB_PID:-}#${PCI_VID:-}:${PCI_DID:-}#${NET_DRV}#${ATI_INFO}"
    case "$vinfo" in
        *mtk_t7xx*|*#0e8d:*|*#14c3:*|*FM350*|*T700*)
            MODEM_VENDOR="fibocom"
            MODEM_PLATFORM="mediatek"
            [ "$NET_DRV" = "mtk_t7xx" ] && MODEM_PDP_IDX="0" || MODEM_PDP_IDX="1"
            ;;
        *#2c7c:*|*#1eac:*|*Quectel*)
            MODEM_VENDOR="quectel"
            case "${USB_PID:-}|${ATI_INFO}" in
                *RG801*|*RG500H*|*HiSilicon*|*Hisilicon*) MODEM_PLATFORM="hisilicon" ;;
                0901*|6001*|6002*|6005*|6026*|*RM500U*|*RG500U*|*RG200U*|*EC200*|*EG915U*|*Unisoc*) MODEM_PLATFORM="unisoc" ;;
                *) MODEM_PLATFORM="qualcomm" ;;
            esac
            ;;
        *#8087:*|*#8086:7560*|*#8086:7360*|*#1519:0452*|*#1199:a001*|*#iosm#*|*XMM7560*|*XMM7360*|*XMM7*|*EM7345*)
            MODEM_VENDOR="fibocom"
            MODEM_PLATFORM="intel"
            ;;
        *#2cb7:*|*#1508:*|*Fibocom*|*FIBOCOM*|*L860*|*L850*|*L830*)
            MODEM_VENDOR="fibocom"
            case "${USB_PID:-}|${ATI_INFO}" in
                0007*|0009*|000a*|0210*|095a*|*L850*|*L860*|*L830*|*XMM*) MODEM_PLATFORM="intel" ;;
                *FM350*|*T700*|*MTK*)
                    MODEM_PLATFORM="mediatek"
                    [ "$NET_DRV" = "mtk_t7xx" ] && MODEM_PDP_IDX="0" || MODEM_PDP_IDX="1"
                    ;;
                *FG650*|*FM650*|*NL668*|*L610*|*Unisoc*) MODEM_PLATFORM="unisoc" ;;
                *) MODEM_PLATFORM="qualcomm" ;;
            esac
            ;;
        *#1199:*|*#18d7:*|*Sierra*)
            MODEM_VENDOR="sierra"
            MODEM_PLATFORM="qualcomm"
            ;;
        *#1bc7:*|*#1c5d:*|*Telit*|*FN980*|*FN990*|*LM960*)
            MODEM_VENDOR="telit"
            MODEM_PLATFORM="qualcomm"
            ;;
        *#0489:*|*#413c:*|*#105b:*|*Foxconn*|*T99W*|*T77W*|*DW5821*|*DW593*|*Dell*)
            MODEM_VENDOR="foxconn"
            MODEM_PLATFORM="qualcomm"
            ;;
        *#17cb:*)
            MODEM_PLATFORM="qualcomm"
            if command -v dd_pci_mhi_vendor >/dev/null 2>&1 && [ -n "${PCI_ROOT_DIR:-}" ]; then
                MODEM_VENDOR=$(dd_pci_mhi_vendor "$PCI_ROOT_DIR")
            else
                case "${PCI_SVID:-}" in
                    17cb|1eac) MODEM_VENDOR="quectel" ;;
                    18d7|1199) MODEM_VENDOR="sierra" ;;
                    1c5d|1bc7) MODEM_VENDOR="telit" ;;
                    105b|0489|413c) MODEM_VENDOR="foxconn" ;;
                    2cb7) MODEM_VENDOR="fibocom" ;;
                    *) MODEM_VENDOR="qualcomm" ;;
                esac
            fi
            ;;
        *#05c6:*)
            MODEM_VENDOR="qualcomm"
            MODEM_PLATFORM="qualcomm"
            ;;
        *#1782:*)
            case "${USB_PID:-}|${ATI_INFO}" in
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
        *#12d1:*|*#12dc:*|*#3466:*|*Huawei*|*HUAWEI*|*MT5700*|*MH5000*)
            MODEM_VENDOR="huawei"
            MODEM_PLATFORM="hisilicon"
            ;;
        *#1e0e:*|*#1a0e:*|*Simcom*|*SIMCOM*)
            MODEM_VENDOR="simcom"
            case "$ATI_INFO" in
                *A7600*|*A7670*|*ASR*) MODEM_PLATFORM="asrmicro" ;;
                *SIM7600*|*SIM7100*) MODEM_PLATFORM="lte" ;;
                *) MODEM_PLATFORM="qualcomm" ;;
            esac
            ;;
        *#2dee:*|*Meig*|*MeiG*|*SRM8*)
            MODEM_VENDOR="meig"
            MODEM_PLATFORM="qualcomm"
            ;;
        *#2ecc:*|*#1286:4e3c*|*#1286:*|*ASR180*|*ASR360*)
            MODEM_VENDOR="asr"
            MODEM_PLATFORM="asrmicro"
            ;;
        *#305a:*|*Gosuncn*|*GM800*|*GM500*)
            MODEM_VENDOR="gosuncn"
            MODEM_PLATFORM="lte"
            ;;
        *#1e2d:*|*Thales*|*Cinterion*|*MV31*|*MV32*)
            MODEM_VENDOR="thales"
            MODEM_PLATFORM="qualcomm"
            ;;
        *#3763:*|*Neoway*)
            MODEM_VENDOR="neoway"
            MODEM_PLATFORM="unisoc"
            ;;
        *#19d2:*|*ZTE*|*MF286*|*MF79*|*ME3630*|*ZM8620*)
            MODEM_VENDOR="zte"
            MODEM_PLATFORM="lte"
            ;;
        *#1bbb:*|*Alcatel*|*TCL*)
            MODEM_VENDOR="alcatel"
            MODEM_PLATFORM="lte"
            ;;
        *#2001:*|*D-Link*|*DWM-*)
            MODEM_VENDOR="dlink"
            MODEM_PLATFORM="lte"
            ;;
        *#2357:*|*TP-Link*)
            MODEM_VENDOR="tplink"
            MODEM_PLATFORM="lte"
            ;;
        *#2cd2:*|*MikroTik*|*R11e*)
            MODEM_VENDOR="mikrotik"
            MODEM_PLATFORM="lte"
            ;;
        *#1546:*|*u-blox*|*TOBY*|*LARA*)
            MODEM_VENDOR="ublox"
            MODEM_PLATFORM="lte"
            ;;
        *Air724*|*OpenLuat*)
            MODEM_VENDOR="openluat"
            MODEM_PLATFORM="unisoc"
            MODEM_PDP_IDX="5"
            ;;
    esac

    [ -n "$user_pdp_index" ] && MODEM_PDP_IDX="$user_pdp_index"
    if [ "${MODE:-}" = "at_dhcp" ] && [ "$MODEM_VENDOR" = "fibocom" ] && [ "$MODEM_PLATFORM" = "mediatek" ]; then
        MODE="fm350_usb"
    elif { [ "${MODE:-}" = "at_dhcp" ] || [ "${MODE:-}" = "xmm_usb" ] || [ "${MODE:-}" = "xmm_ncm" ] || [ "${MODE:-}" = "xmm_pcie" ] || [ "${PROTO:-}" = "xmm" ]; } && { [ "$NET_DRV" = "cdc_ncm" ] || [ "$NET_DRV" = "iosm" ]; } && { [ "$MODEM_PLATFORM" = "intel" ] || [ "$NET_DRV" = "iosm" ] || { command -v dd_is_xmm_vidpid >/dev/null 2>&1 && dd_is_xmm_vidpid "${USB_VID:-$PCI_VID}" "${USB_PID:-$PCI_DID}"; } }; then
        MODEM_VENDOR="fibocom"
        MODEM_PLATFORM="intel"
        [ "$NET_DRV" = "iosm" ] && MODE="xmm_pcie" || MODE="xmm_ncm"
    fi
}

probe_cpin_cmee() {
    [ -c "$AT_PORT" ] || return 1
    local out=""
    out=$(safe_at_once "$AT_PORT" "AT+CPIN?" 2>/dev/null || true)
    if [ -n "$out" ] && ! printf '%s' "$out" | grep -qiE '\+CPIN:|\+CME ERROR:' && printf '%s' "$out" | grep -qiE 'ERROR'; then
        safe_at_once "$AT_PORT" "AT+CMEE=1" >/dev/null 2>&1 || true
        out=$(safe_at_once "$AT_PORT" "AT+CPIN?" 2>/dev/null || true)
    fi
    printf '%s' "$out"
}

is_cpin_no_sim() {
    printf '%s' "$1" | grep -qiE 'SIM not inserted|\+CME ERROR:[[:space:]]*10([^0-9]|$)|not inserted|no SIM'
}

other_iface_has_sim() {
    local _m="" _ic="" _sf="" _st=""
    for _m in /tmp/duydoan5g_modem_meta_*; do
        [ -r "$_m" ] || continue
        [ "$_m" = "/tmp/duydoan5g_modem_meta_${interface}" ] && continue
        _ic=$(awk -F= '$1=="META_ICCID"{v=substr($0,index($0,"=")+1); gsub(/^'\''|'\''$/,"",v); print v; exit}' "$_m" 2>/dev/null || true)
        [ -n "$_ic" ] && return 0
    done
    for _sf in /tmp/duydoan5g_sim_status_*; do
        [ -r "$_sf" ] || continue
        [ "$_sf" = "/tmp/duydoan5g_sim_status_${interface}" ] && continue
        _st=$(tr -cd 'A-Za-z0-9_' < "$_sf" 2>/dev/null || true)
        case "$_st" in READY|SIM_PIN|SIM_PUK) return 0 ;; esac
    done
    return 1
}

write_iface_sim_status() {
    local _st="$1"
    [ -n "${interface:-}" ] || return 0
    dialer_write_synced "/tmp/duydoan5g_sim_status_${interface}" "${_st}
" 2>/dev/null || printf '%s\n' "$_st" > "/tmp/duydoan5g_sim_status_${interface}" 2>/dev/null || true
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
    if [ -z "$iccid" ]; then
        local _cp_chk=""
        _cp_chk=$(probe_cpin_cmee)
        if is_cpin_no_sim "$_cp_chk"; then
            MODEM_ICCID=""
            write_iface_sim_status "NO_SIM"
            if ! other_iface_has_sim; then
                rm -f /tmp/sms_current_iccid /tmp/current_sim_iccid 2>/dev/null || true
                echo "NO_SIM" > /tmp/master_sim_status 2>/dev/null || true
            fi
        elif printf '%s' "$_cp_chk" | grep -qiE 'SIM PIN'; then
            write_iface_sim_status "SIM_PIN"
            [ "$(cat /tmp/master_sim_status 2>/dev/null || true)" = "NO_SIM" ] && echo "LOCKED" > /tmp/master_sim_status 2>/dev/null || true
        elif printf '%s' "$_cp_chk" | grep -qiE 'SIM PUK'; then
            write_iface_sim_status "SIM_PUK"
            [ "$(cat /tmp/master_sim_status 2>/dev/null || true)" = "NO_SIM" ] && echo "LOCKED" > /tmp/master_sim_status 2>/dev/null || true
        elif printf '%s' "$_cp_chk" | grep -qiE '\+CPIN:[[:space:]]*READY'; then
            write_iface_sim_status "READY"
            [ "$(cat /tmp/master_sim_status 2>/dev/null || true)" = "NO_SIM" ] && echo "LOCKED" > /tmp/master_sim_status 2>/dev/null || true
        fi
        return 0
    fi
    MODEM_ICCID="$iccid"
    write_iface_sim_status "READY"
    echo "$iccid" > /tmp/sms_current_iccid 2>/dev/null || true
    echo "$iccid" > /tmp/current_sim_iccid 2>/dev/null || true
    echo "$iccid" > "/tmp/current_sim_iccid_${interface}" 2>/dev/null || true
    if [ -s /etc/config/allowed_iccids.dat ] && grep -qE "[0-9]{10,}" /etc/config/allowed_iccids.dat 2>/dev/null; then
        if awk -v t="$iccid" '{gsub(/[[:space:]\r]/,""); if($0!="" && $0!~/^#/ && $0==t){f=1; exit}} END{exit !f}' /etc/config/allowed_iccids.dat 2>/dev/null; then
            echo "VALID" > /tmp/master_sim_status 2>/dev/null || true
        else
            echo "LOCKED" > /tmp/master_sim_status 2>/dev/null || true
            write_iface_sim_status "SIM_ICCID_LOCKED"
            logger -t duydoan5g "SECURITY: Unauthorized SIM ICCID ($iccid) on $interface — blocking 5G/LTE data connection!"
            [ -x /usr/bin/send_telegram ] && /usr/bin/send_telegram "🚨 [CẢNH BÁO BẢO MẬT SIM] Phát hiện lắp SIM lạ (ICCID: ${iccid}) trên giao diện ${interface} — Router đã CHẶN cứng kết nối dữ liệu!" >/dev/null 2>&1 &
            dd_phase_set "BLOCKED" "sim_iccid_locked"
            proto_notify_error "$interface" "SIM_ICCID_LOCKED"
            proto_block_restart "$interface"
            cleanup_and_exit
        fi
    elif [ "$(cat /tmp/master_sim_status 2>/dev/null || true)" = "NO_SIM" ]; then
        echo "LOCKED" > /tmp/master_sim_status 2>/dev/null || true
    fi
}

wait_modem_ready() {
    [ -c "$AT_PORT" ] || return 0
    local w=0 cpin_out reg_out cmd
    while [ "$w" -lt 6 ] && [ "$STOP_REQ" = "0" ]; do
        cpin_out=$(probe_cpin_cmee)
        echo "$cpin_out" | grep -qiE '\+CPIN:[[:space:]]*READY' && break
        if is_cpin_no_sim "$cpin_out"; then
            write_iface_sim_status "NO_SIM"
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
    local usb_root="" usb_mfg="" usb_prod="" usb_spd="" usb_bcd="" m_model="" m_rev="" m_imei=""
    usb_root=$(find_usb_root_for_netdev 2>/dev/null || true)
    if [ -n "$usb_root" ] && [ -d "$usb_root" ]; then
        [ -r "$usb_root/manufacturer" ] && usb_mfg=$(cat "$usb_root/manufacturer" 2>/dev/null)
        [ -r "$usb_root/product" ] && usb_prod=$(cat "$usb_root/product" 2>/dev/null)
        [ -r "$usb_root/speed" ] && usb_spd=$(tr -cd '0-9' < "$usb_root/speed" 2>/dev/null)
        [ -r "$usb_root/bcdUSB" ] && usb_bcd=$(tr -cd '0-9a-fA-F.' < "$usb_root/bcdUSB" 2>/dev/null)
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
    local m_card_id="" m_card_key="" _id_src=""
    _id_src="${usb_root:-$(find_pci_root_for_netdev 2>/dev/null || true)}"
    if [ -n "$_id_src" ] && command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
        m_card_id=$(dd_resolve_card_uid_sysfs "$_id_src" 2>/dev/null || true)
        [ -n "$m_card_id" ] && m_card_key=$(dd_sanitize_card_key "$m_card_id")
    fi
    [ -n "$m_card_key" ] || m_card_key=$(printf '%s' "${slot:-}" | tr ':/' '__' | tr -cd 'A-Za-z0-9._-')
    MODEM_CARD_ID="$m_card_id"
    MODEM_CARD_KEY="$m_card_key"
    san_meta() { printf '%s' "$1" | tr -d '\047\042\015\012\073\134\140\044'; }
    local meta_tmp="" meta_tmp2=""
    if command -v mktemp >/dev/null 2>&1; then
        meta_tmp=$(umask 077 && mktemp "/tmp/.duydoan5g_modem_meta_${interface}.XXXXXX" 2>/dev/null || true)
    else
        meta_tmp="/tmp/.duydoan5g_modem_meta_${interface}.$$"
        [ ! -L "$meta_tmp" ] && ( umask 077; set -C; : > "$meta_tmp" ) 2>/dev/null || meta_tmp=""
    fi
    [ -n "$meta_tmp" ] && [ ! -L "$meta_tmp" ] && [ -f "$meta_tmp" ] || { logger -t duydoan5g "Warning: failed to create temp modem metadata for $interface"; return 0; }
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
META_USB_SPEED='$(san_meta "$usb_spd")'
META_USB_BCD='$(san_meta "$usb_bcd")'
META_MODEL='$(san_meta "${m_model:-$usb_mfg}")'
META_REV='$(san_meta "$m_rev")'
META_IMEI='$(san_meta "$m_imei")'
META_ICCID='$(san_meta "$MODEM_ICCID")'
META_SLOT='$(san_meta "${slot:-}")'
META_CARD_ID='$(san_meta "$m_card_id")'
META_CARD_KEY='$(san_meta "$m_card_key")'
META_PDP_IDX='$(san_meta "${MODEM_PDP_IDX:-1}")'
META_REC_PROTO='$(san_meta "${LSUSB_REC_PROTO:-}")'
META_LSUSB_DESC='$(san_meta "${LSUSB_DESC:-}")'
EOF
    chmod 644 "$meta_tmp" 2>/dev/null || true
    if mv -f "$meta_tmp" "/tmp/duydoan5g_modem_meta_${interface}" 2>/dev/null; then
        local _dd_if_cnt=1
        _dd_if_cnt=$(uci -q show network 2>/dev/null | grep -c "\.proto='duydoan5g'$" || true)
        [ -z "$_dd_if_cnt" ] && _dd_if_cnt=1
        if [ "$_dd_if_cnt" -le 1 ] 2>/dev/null; then
            if command -v mktemp >/dev/null 2>&1; then
                meta_tmp2=$(umask 077 && mktemp "/tmp/.duydoan5g_modem_meta.XXXXXX" 2>/dev/null || true)
            else
                meta_tmp2="/tmp/.duydoan5g_modem_meta.$$"
                [ ! -L "$meta_tmp2" ] && ( umask 077; set -C; : > "$meta_tmp2" ) 2>/dev/null || meta_tmp2=""
            fi
            if [ -n "$meta_tmp2" ] && [ ! -L "$meta_tmp2" ] && [ -f "$meta_tmp2" ] && cp -f "/tmp/duydoan5g_modem_meta_${interface}" "$meta_tmp2" 2>/dev/null; then
                chmod 644 "$meta_tmp2" 2>/dev/null || true
                mv -f "$meta_tmp2" /tmp/duydoan5g_modem_meta 2>/dev/null || rm -f "$meta_tmp2" 2>/dev/null
            else
                [ -n "$meta_tmp2" ] && [ ! -L "$meta_tmp2" ] && rm -f "$meta_tmp2" 2>/dev/null || true
            fi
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
        fibocom)
            ca_out=$(safe_at_once "$AT_PORT" "AT+GTCAINFO?" | tr -d '\r' | grep '+GTCAINFO:')
            if [ -z "$ca_out" ]; then
                local _xlec_raw=""
                _xlec_raw=$(safe_at_once "$AT_PORT" "AT+XLEC?" | tr -d '\r' | grep '+XLEC:')
                if [ -n "$_xlec_raw" ]; then
                    ca_out=$(printf '%s\n' "$_xlec_raw" | awk -F'[:,]' '
                        function xbw(c) {
                            c += 0;
                            if (c == 0) return "1.4MHz"; if (c == 1) return "3MHz"; if (c == 2) return "5MHz";
                            if (c == 3) return "10MHz"; if (c == 4) return "15MHz"; if (c == 5) return "20MHz";
                            return "";
                        }
                        /\+XLEC:/ {
                            nc = int($3); if (nc < 1) next;
                            bws = ""; bands = "";
                            for (i = 4; i < 4 + nc && i <= NF; i++) {
                                g = $i; gsub(/[[:space:]]+/, "", g);
                                if (g ~ /^[0-9]+$/ && int(g) != 255) { w = xbw(g); if (w != "") bws = (bws == "" ? w : bws "+" w); }
                            }
                            for (i = 4 + nc; i <= NF; i++) {
                                g = $i; gsub(/[[:space:]"]+/, "", g);
                                if (g ~ /^BAND_LTE_[0-9]+$/) { sub(/^BAND_LTE_/, "B", g); bands = (bands == "" ? g : bands "+" g); }
                            }
                            printf "+XLEC: %dCA%s%s\n", nc, (bands != "" ? " " bands : ""), (bws != "" ? " (" bws ")" : "");
                            exit;
                        }
                    ')
                fi
            fi
            ;;
        telit)   ca_out=$(safe_at_once "$AT_PORT" "AT#CAINFOEXT?" | tr -d '\r' | grep '#CAINFOEXT:') ;;
    esac
    [ -n "$ca_out" ] || return 0
    summary=$(printf '%s\n' "$ca_out" | tr '\n' ';' | sed 's/;*$//')
    logger -t duydoan5g "CA status ($MODEM_VENDOR/$IFNAME): $summary"
}

resolve_sierra_selrat_idx() {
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

ensure_5g_priority_rat() {
    [ -c "$AT_PORT" ] || return 0
    local card_key="" slot_key="" _slot_raw="${MODEM_SLOT:-${slot:-}}" _cid_raw=""
    [ -z "$_slot_raw" ] && [ -n "${IFNAME:-}" ] && _slot_raw=$(netdev_slot "$IFNAME" 2>/dev/null || true)
    if [ -n "$_slot_raw" ]; then
        slot_key=$(printf '%s' "$_slot_raw" | tr ':/' '__' | tr -cd 'A-Za-z0-9._-')
    fi
    _cid_raw="${MODEM_CARD_ID:-}"
    if [ -z "$_cid_raw" ] && command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
        _cid_raw=$(dd_resolve_card_uid_sysfs "${usb_root:-/sys/class/net/${IFNAME}/device}" 2>/dev/null || true)
    fi
    if [ -n "${MODEM_CARD_KEY:-}" ]; then
        card_key="$MODEM_CARD_KEY"
    elif [ -n "$_cid_raw" ] && command -v dd_sanitize_card_key >/dev/null 2>&1; then
        card_key=$(dd_sanitize_card_key "$_cid_raw")
    else
        card_key="$slot_key"
    fi
    # Serialize policy re-read + query + setter + readback under ONE canonical AT lock FD 9 (prevents policy/snapshot races!)
    (
        { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true
        acquire_fd_lock 9 10 || exit 0
        export _MODEM_AT_LOCKED=1
        local bmode="" _leg_owner=""
        # Resolve band policy strictly by card_key first (follows WWAN card across slots!), then slot_key legacy fallback!
        if [ -n "$card_key" ] && { [ -f "/etc/config/band_lock_mode_${card_key}" ] || [ -f "/tmp/band_lock_mode_${card_key}" ]; }; then
            bmode=$(cat "/etc/config/band_lock_mode_${card_key}" 2>/dev/null || cat "/tmp/band_lock_mode_${card_key}" 2>/dev/null || echo "")
        elif [ -n "$slot_key" ] && { [ -f "/etc/config/band_lock_mode_${slot_key}" ] || [ -f "/tmp/band_lock_mode_${slot_key}" ]; }; then
            bmode=$(cat "/etc/config/band_lock_mode_${slot_key}" 2>/dev/null || cat "/tmp/band_lock_mode_${slot_key}" 2>/dev/null || echo "")
        elif [ -f /etc/config/band_lock_mode ] && [ -r /etc/config/.band_lock_owner ]; then
            _leg_owner=$(tr -d '\r\n' < /etc/config/.band_lock_owner 2>/dev/null || true)
            if [ -n "$_leg_owner" ] && { { [ -n "$card_key" ] && [ "$_leg_owner" = "$card_key" ]; } || { [ -n "$slot_key" ] && [ "$_leg_owner" = "$slot_key" ]; } || { [ -n "$_slot_raw" ] && [ "$_leg_owner" = "$_slot_raw" ]; }; }; then
                bmode=$(cat /etc/config/band_lock_mode 2>/dev/null || echo "")
            fi
        fi
        case "$bmode" in
            4g_ca|vietnamobile|lte_only|custom_rat:lte_only|custom_rat:nr_only|custom:lte_only:*|custom:nr_only:*) exit 0 ;;
        esac
        case "$MODEM_VENDOR" in
            sierra)
                local sr caps target_idx sr_after acq acq_after
                sr=$(safe_at_once "$AT_PORT" "AT!SELRAT?" | tr -d '\r')
                caps=$(safe_at_once "$AT_PORT" "AT!SELRAT=?" | tr -d '\r')
                printf '%s' "$caps" | grep -qiE '5G|NR5G' || exit 0
                if printf '%s' "$sr" | grep -qiE '00,[[:space:]]*Automatic'; then
                    target_idx=$(resolve_sierra_selrat_idx "$caps" "lte_nr")
                    if [ -n "$target_idx" ]; then
                        safe_at_once "$AT_PORT" 'AT!ENTERCND="A710"' >/dev/null
                        safe_at_once "$AT_PORT" "AT!SELRAT=${target_idx}" >/dev/null
                        sr_after=$(safe_at_once "$AT_PORT" "AT!SELRAT?" | tr -d '\r')
                        if printf '%s' "$sr_after" | grep -qiE "(^|[^0-9A-Fa-f])${target_idx}[[:space:]]*,"; then
                            logger -t duydoan5g "Sierra 5G+4G priority enforced (AT!SELRAT=${target_idx} verified on $AT_PORT)"
                        fi
                    fi
                fi
                acq=$(safe_at_once "$AT_PORT" "AT!SELACQ?" | tr -d '\r' | tr '\n' ' ')
                if printf '%s' "$acq" | grep -qi '!SELACQ:' && ! printf '%s' "$acq" | grep -qiE '!SELACQ:[[:space:]]*NR5G'; then
                    safe_at_once "$AT_PORT" 'AT!ENTERCND="A710"' >/dev/null
                    safe_at_once "$AT_PORT" 'AT!SELACQ=NR5G,LTE' >/dev/null
                    acq_after=$(safe_at_once "$AT_PORT" "AT!SELACQ?" | tr -d '\r' | tr '\n' ' ')
                    if ! printf '%s' "$acq_after" | grep -qiE '!SELACQ:[[:space:]]*NR5G'; then
                        safe_at_once "$AT_PORT" 'AT!SELACQ=NR5G,LTE,WCDMA' >/dev/null
                    fi
                    logger -t duydoan5g "Sierra 5G acquisition priority enforced on $AT_PORT"
                fi
                ;;
            quectel|meig)
                [ "$MODEM_PLATFORM" = "hisilicon" ] && exit 0
                local mp acq ndis
                mp=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="mode_pref"' | tr -d '\r' | grep -i '"mode_pref"' | head -n 1)
                [ -n "$mp" ] || exit 0
                ndis=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="nr5g_disable_mode"' | tr -d '\r' | grep -i '"nr5g_disable_mode"' | head -n 1)
                printf '%s' "$ndis" | grep -qE ',[[:space:]]*[12]([^0-9]|$)' && safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="nr5g_disable_mode",0' >/dev/null
                if printf '%s' "$mp" | grep -q 'AUTO' || ! printf '%s' "$mp" | grep -q 'LTE' || ! printf '%s' "$mp" | grep -q 'NR5G'; then
                    safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="mode_pref",LTE:NR5G' >/dev/null
                    logger -t duydoan5g "$MODEM_VENDOR mode_pref -> LTE:NR5G on $AT_PORT"
                fi
                acq=$(safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="rat_acq_order"' | tr -d '\r' | grep -iE '"rat_(acq_order|order_pref)"' | head -n 1)
                if [ -n "$acq" ] && printf '%s' "$acq" | grep -q 'NR5G' && ! printf '%s' "$acq" | grep -qE ',[[:space:]]*"?NR5G'; then
                    safe_at_once "$AT_PORT" 'AT+QNWPREFCFG="rat_acq_order",NR5G:LTE' >/dev/null
                fi
                ;;
            fibocom)
                [ "$MODEM_PLATFORM" = "intel" ] || [ "$MODEM_PLATFORM" = "lte" ] && exit 0
                local gt_line gt_caps rat_num tail_bands _gt_has_17=0
                gt_line=$(safe_at_once "$AT_PORT" "AT+GTACT?" | tr -d '\r' | grep '+GTACT:' | head -n 1 | sed 's/.*+GTACT:[[:space:]]*//')
                if [ -n "$gt_line" ]; then
                    rat_num=$(printf '%s' "$gt_line" | cut -d',' -f1 | tr -cd '0-9')
                    if [ -n "$rat_num" ] && [ "$rat_num" != "17" ] && [ "$rat_num" != "2" ] && [ "$rat_num" != "14" ]; then
                        gt_caps=$(safe_at_once "$AT_PORT" "AT+GTACT=?" | tr -d '\r')
                        if [ -n "$gt_caps" ]; then
                            printf '%s' "$gt_caps" | grep -qE '(^|[^0-9])17([^0-9]|$)' && _gt_has_17=1
                        elif [ "$MODEM_PLATFORM" = "mediatek" ] || [ "$rat_num" = "20" ]; then
                            _gt_has_17=1
                        fi
                        if [ "$_gt_has_17" -eq 1 ]; then
                            tail_bands=$(printf '%s' "$gt_line" | cut -d',' -f4-)
                            safe_at_once "$AT_PORT" "AT+GTACT=17,6,3${tail_bands:+,$tail_bands}" >/dev/null
                            logger -t duydoan5g "Fibocom GTACT -> 17,6,3 on $AT_PORT"
                        fi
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
                [ "$MODEM_PLATFORM" = "lte" ] || [ "$MODEM_PLATFORM" = "asrmicro" ] && exit 0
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
    ) 9>"$(dd_at_lock_file_for_port "$AT_PORT")"
}

async_populate_modem_meta() {
    # Single-shot synchronous fast identity check inside owner process (eliminates orphaned background fork race after exec!)
    if [ ! -c "${AT_PORT:-}" ]; then
        find_working_at_port >/dev/null 2>&1 || true
    elif [ -z "${ATI_INFO:-}" ]; then
        ATI_INFO=$(safe_at_once "$AT_PORT" "ATI" 2>/dev/null || true)
    fi
    detect_modem_profile
    if [ -c "${AT_PORT:-}" ]; then
        sync_sim_status
    fi
    write_modem_meta
    [ -c "${AT_PORT:-}" ] && log_ca_aggregation_status
}

# P1-14: Slot-scoped Quectel cell-lock golden file resolver.
# NEVER migrate/replay untagged legacy records solely based on profile/slot count; REQUIRE saved hardware owner evidence (slot/IMEI/ICCID/card_id)!
resolve_slot_cell_lock_golden() {
    local probe_at="${1:-0}" cl_slot="${MODEM_SLOT:-${slot:-}}" cl_key="" card_key="" scoped="" c_scoped="" legacy="/etc/config/cell_lock_golden.json"
    [ -z "$cl_slot" ] && [ -n "${IFNAME:-}" ] && cl_slot=$(netdev_slot "$IFNAME" 2>/dev/null || true)
    if [ -n "${MODEM_CARD_KEY:-}" ]; then
        card_key="$MODEM_CARD_KEY"
    elif command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1; then
        local _ck_uid=""
        _ck_uid=$(dd_resolve_card_uid_sysfs "/sys/class/net/${IFNAME:-none}/device" 2>/dev/null || true)
        [ -n "$_ck_uid" ] && card_key=$(dd_sanitize_card_key "$_ck_uid")
    fi
    if [ -n "$card_key" ]; then
        c_scoped="/etc/config/cell_lock_golden_${card_key}.json"
        if [ -f "$c_scoped" ]; then
            printf '%s\n' "$c_scoped"
            return 0
        fi
    fi
    [ -n "$cl_slot" ] || return 1
    cl_key=$(printf '%s' "$cl_slot" | tr ':/' '__' | tr -cd 'A-Za-z0-9._-')
    [ -n "$cl_key" ] || return 1
    scoped="/etc/config/cell_lock_golden_${cl_key}.json"
    if [ -f "$scoped" ]; then
        printf '%s\n' "$scoped"
        return 0
    fi
    if [ -f "$legacy" ] && command -v jsonfilter >/dev/null 2>&1; then
        local leg_slot="" leg_imei="" leg_iccid="" leg_cid="" has_owner=0 owner_ok=1 live_imei="" live_cid=""
        leg_slot=$(jsonfilter -i "$legacy" -e '@.slot' 2>/dev/null || true)
        leg_imei=$(jsonfilter -i "$legacy" -e '@.imei' 2>/dev/null | tr -cd '0-9')
        leg_iccid=$(jsonfilter -i "$legacy" -e '@.iccid' 2>/dev/null | tr -cd '0-9')
        leg_cid=$(jsonfilter -i "$legacy" -e '@.card_id' 2>/dev/null || true)
        if [ -n "$leg_slot" ]; then
            has_owner=1
            [ "$leg_slot" = "$cl_slot" ] || [ "$leg_slot" = "$cl_key" ] || owner_ok=0
        fi
        if [ -n "$leg_cid" ]; then
            has_owner=1
            live_cid=""
            local _uroot="" _ser=""
            _uroot=$(find_usb_root_for_netdev 2>/dev/null || true)
            if [ -n "$_uroot" ] && [ -r "$_uroot/idVendor" ] && [ -r "$_uroot/idProduct" ]; then
                [ -r "$_uroot/serial" ] && _ser=$(tr -cd 'A-Za-z0-9._-' < "$_uroot/serial" 2>/dev/null)
                live_cid="usb:${_uroot##*/}:$(tr -d '\r\n' < "$_uroot/idVendor" 2>/dev/null):$(tr -d '\r\n' < "$_uroot/idProduct" 2>/dev/null):${_ser}"
            fi
            [ -n "$live_cid" ] && [ "$leg_cid" = "$live_cid" ] || owner_ok=0
        fi
        if [ -n "$leg_imei" ]; then
            has_owner=1
            if [ "$probe_at" = "1" ] && [ -c "$AT_PORT" ]; then
                live_imei=$(safe_at_once "$AT_PORT" "AT+CGSN" | grep -oE '[0-9]{15}' | head -n 1)
                [ -n "$live_imei" ] && [ "$leg_imei" = "$live_imei" ] || owner_ok=0
            else
                # Defer exact IMEI check until AT port is opened in pre_dial_prepare
                printf '%s\n' "$legacy"
                return 0
            fi
        fi
        if [ -n "$leg_iccid" ]; then
            has_owner=1
            if [ "$probe_at" = "1" ]; then
                [ -n "${MODEM_ICCID:-}" ] && [ "$leg_iccid" = "$MODEM_ICCID" ] || owner_ok=0
            else
                printf '%s\n' "$legacy"
                return 0
            fi
        fi
        if [ "$has_owner" -eq 0 ]; then
            logger -t duydoan5g "Quarantining untagged legacy $legacy (missing slot/IMEI/ICCID/card_id owner evidence — re-lock explicitly on $cl_slot)"
            return 1
        fi
        if [ "$owner_ok" -eq 1 ]; then
            if cp -f "$legacy" "${scoped}.tmp.$$" 2>/dev/null && mv -f "${scoped}.tmp.$$" "$scoped" 2>/dev/null; then
                rm -f "$legacy" 2>/dev/null || true
                printf '%s\n' "$scoped"
                return 0
            fi
            printf '%s\n' "$legacy"
            return 0
        fi
    fi
    return 1
}

pre_dial_prepare() {
    if [ "$MODE" = "phone_dhcp" ]; then
        MODEM_VENDOR="phone"
        [ "$NET_DRV" = "ipheth" ] && MODEM_PLATFORM="apple_ios" || MODEM_PLATFORM="${NET_DRV:-tether}"
        write_modem_meta
        return 0
    fi
    local cl_golden=""
    cl_golden=$(resolve_slot_cell_lock_golden 2>/dev/null || true)
    # Populate non-blocking sysfs AT_PORT before writing initial metadata so Watchdog/UI never see META_AT_PORT=''!
    if [ -z "$AT_PORT" ] && [ -x /usr/bin/doanduy-modem-port ]; then
        AT_PORT=$(/usr/bin/doanduy-modem-port at "$interface" --allow-standby 2>/dev/null || true)
    fi
    # Start the binary control channel without waiting for full AT metadata probe.
    if [ -z "$pincode" ] && [ "$force_apn" = "0" ] && [ -z "$cl_golden" ]; then
        case "$MODE" in
            cm_usb|cm_qmi|cm_mbim|mtk_pcie)
                detect_modem_profile
                write_modem_meta
                async_populate_modem_meta
                [ -c "${AT_PORT:-}" ] && ensure_5g_priority_rat
                return 0
                ;;
        esac
    fi
    if [ "$MODE" = "xmm_usb" ] || [ "$MODE" = "xmm_ncm" ] || [ "$MODE" = "xmm_pcie" ]; then
        _xmm_pre_dial_teardown
    fi
    if [ "$MODE" = "xmm_usb" ] || [ "$MODE" = "xmm_ncm" ] || [ "$MODE" = "xmm_pcie" ]; then
        if [ -c "${XMM_CTRL_PORT:-}" ]; then
            AT_PORT="$XMM_CTRL_PORT"
            ATI_INFO=$(safe_at_once "$AT_PORT" "ATI" 2>/dev/null | head -c 512 || true)
            if [ -n "$ATI_INFO" ]; then
                dialer_write_synced "/tmp/duydoan5g_at_port_${interface}" "${AT_PORT}
" 2>/dev/null || true
                [ -r /etc/custom_at_port ] || dialer_write_synced /tmp/master_sms_port "${AT_PORT}
" 2>/dev/null || true
            else
                find_working_at_port || { detect_modem_profile; write_modem_meta; return 0; }
            fi
        else
            find_working_at_port || { detect_modem_profile; write_modem_meta; return 0; }
        fi
    else
        find_working_at_port || { detect_modem_profile; write_modem_meta; return 0; }
    fi
    detect_modem_profile
    local cfun_res cpin_res lte_f lte_p nr_f nr_p nr_scs nr_b
    cfun_res=$(safe_at_once "$AT_PORT" "AT+CFUN?")
    if echo "$cfun_res" | grep -qE '\+CFUN:[[:space:]]*[04]'; then
        logger -t duydoan5g "Waking modem radio (AT+CFUN=1 on $AT_PORT)"
        safe_at_once "$AT_PORT" "AT+CFUN=1" >/dev/null
        sleep 3
    fi

    if [ -n "$pincode" ]; then
        local pin_hash safe_if_pin pin_halt_run pin_halt_cfg pin_out=""
        pin_hash=$(printf '%s' "$pincode" | sha256sum 2>/dev/null | awk '{print $1}')
        safe_if_pin=$(printf '%s' "$interface" | tr -cd 'A-Za-z0-9_')
        pin_halt_run="/tmp/duydoan5g_pin_halt_${safe_if_pin}"
        pin_halt_cfg="/etc/config/.duydoan5g_pin_halt_${safe_if_pin}"
        if dd_sim_pin_slot_inhibited; then
            logger -t duydoan5g "SIM PIN auto-unlock INHIBITED on $interface (SIM slot switched — confirm/unlock via LuCI SIM PIN wizard)"
        elif { [ -f "$PIN_FLAG" ] && [ "$(cat "$PIN_FLAG" 2>/dev/null)" = "$pin_hash" ]; } || \
           { [ -f "$pin_halt_cfg" ] && [ "$(cat "$pin_halt_cfg" 2>/dev/null)" = "$pin_hash" ]; }; then
            logger -t duydoan5g "SIM PIN auto-unlock HALTED on $interface (previous PIN failed; unlock safely via LuCI SIM PIN/PUK wizard)"
        else
            cpin_res=$(probe_cpin_cmee)
            if echo "$cpin_res" | grep -qi "SIM PIN"; then
                printf '%s\n' "$pin_hash" > "$PIN_FLAG" 2>/dev/null || true
                pin_out=$(safe_at_once "$AT_PORT" "AT+CPIN=\"$pincode\"")
                if printf '%s' "$pin_out" | grep -q "OK"; then
                    rm -f "$PIN_FLAG" "$pin_halt_run" "$pin_halt_cfg" 2>/dev/null || true
                else
                    printf '%s\n' "$pin_hash" > "$pin_halt_run" 2>/dev/null || true
                    printf '%s\n' "$pin_hash" > "$pin_halt_cfg" 2>/dev/null || true
                    logger -t duydoan5g "CRITICAL: SIM PIN unlock FAILED on $interface ($AT_PORT) — halted auto-retry to protect against PUK lock!"
                fi
                sleep 2
            elif echo "$cpin_res" | grep -qiE '\+CPIN:[[:space:]]*READY'; then
                rm -f "$PIN_FLAG" "$pin_halt_run" "$pin_halt_cfg" 2>/dev/null || true
            fi
        fi
    fi

    wait_modem_ready
    sync_sim_status
    [ -n "${MODEM_ICCID:-}" ] && write_modem_meta

    # R8 Add P2 #4: Hold FD 9 across record resolution, canonical JSON re-read, and AT+QNWLOCK replay (discard pre-lock cache; skip AT if absent!)
    (
        { command exec 4>&- 5>&- 6>&- 7>&- 8>&-; } 2>/dev/null || true
        if command -v flock >/dev/null 2>&1; then
            acquire_fd_lock 9 5 || exit 0
        fi
        export _MODEM_AT_LOCKED=1
        cl_golden=""
        lte_f=""; lte_p=""; nr_f=""; nr_p=""; nr_scs=""; nr_b=""
        cl_golden=$(resolve_slot_cell_lock_golden 1 2>/dev/null || true)
        if [ -n "$cl_golden" ] && [ -f "$cl_golden" ] && command -v jsonfilter >/dev/null 2>&1; then
            local _cl_quar="" _cl_cmd="" _q_sub="qualcomm5g"
            _cl_quar=$(jsonfilter -i "$cl_golden" -e '@.quarantined' 2>/dev/null || true)
            if [ "$_cl_quar" = "true" ] || [ "$_cl_quar" = "1" ]; then
                logger -t duydoan5g "Skipping quarantined cell lock on $interface (previously triggered Watchdog recovery)"
            else
                lte_f=$(jsonfilter -i "$cl_golden" -e '@.lte_freq' 2>/dev/null)
                [ -z "$lte_f" ] && lte_f=$(jsonfilter -i "$cl_golden" -e '@.earfcn' 2>/dev/null)
                lte_p=$(jsonfilter -i "$cl_golden" -e '@.lte_pci' 2>/dev/null)
                [ -z "$lte_p" ] && lte_p=$(jsonfilter -i "$cl_golden" -e '@.pci' 2>/dev/null)
                nr_f=$(jsonfilter -i "$cl_golden" -e '@.nr_freq' 2>/dev/null)
                nr_p=$(jsonfilter -i "$cl_golden" -e '@.nr_pci' 2>/dev/null)
                nr_scs=$(jsonfilter -i "$cl_golden" -e '@.nr_scs' 2>/dev/null)
                nr_b=$(jsonfilter -i "$cl_golden" -e '@.nr_band' 2>/dev/null)
                command -v dd_quectel_subfamily >/dev/null 2>&1 && _q_sub=$(dd_quectel_subfamily "${ATI_INFO:-}")
                if [ -n "$lte_f" ] && [ -n "$lte_p" ]; then
                    if command -v dd_cell_lock_encode >/dev/null 2>&1; then
                        _cl_cmd=$(dd_cell_lock_encode "$MODEM_VENDOR" "$_q_sub" "lte" "$lte_p" "$lte_f" 2>/dev/null || true)
                    elif [ "$MODEM_VENDOR" = "quectel" ]; then
                        _cl_cmd="AT+QNWLOCK=\"common/4g\",1,${lte_f},${lte_p}"
                    fi
                    [ -n "$_cl_cmd" ] && safe_at_once "$AT_PORT" "$_cl_cmd" >/dev/null
                fi
                # NEVER silently fabricate NR SCS=1 or Band=n41! Require all 4 NR fields.
                if [ -n "$nr_p" ] && [ -n "$nr_f" ] && [ -n "$nr_scs" ] && [ -n "$nr_b" ]; then
                    _cl_cmd=""
                    if command -v dd_cell_lock_encode >/dev/null 2>&1; then
                        _cl_cmd=$(dd_cell_lock_encode "$MODEM_VENDOR" "$_q_sub" "nr" "$nr_p" "$nr_f" "$nr_scs" "$nr_b" 2>/dev/null || true)
                    elif [ "$MODEM_VENDOR" = "quectel" ]; then
                        _cl_cmd="AT+QNWLOCK=\"common/5g\",${nr_p},${nr_f},${nr_scs},${nr_b}"
                    fi
                    [ -n "$_cl_cmd" ] && safe_at_once "$AT_PORT" "$_cl_cmd" >/dev/null
                fi
            fi
        fi
    ) 9>"$(dd_at_lock_file_for_port "$AT_PORT")"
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

dial_at_checked() {
    local _p="$1" _cmd="$2" _req="${3:-1}" _resp="" _st=""
    [ -c "$_p" ] && [ -n "$_cmd" ] || return 1
    _resp=$(safe_at_once "$_p" "$_cmd" 2>/dev/null || true)
    if command -v classify_at_terminal >/dev/null 2>&1; then
        _st=$(classify_at_terminal "$_resp" "$_cmd")
        case "$_st" in
            ok\|*) return 0 ;;
            *)
                if [ "$_req" -eq 1 ]; then
                    logger -t duydoan5g "AT command rejected/incomplete on $_p: $_cmd (status=$_st)"
                    return 1
                fi
                logger -t duydoan5g "Optional AT command skipped on $_p: $_cmd (status=$_st)"
                return 0
                ;;
        esac
    fi
    printf '%s\n' "$_resp" | tr -d '\r' | grep -qx 'OK' && return 0
    [ "$_req" -eq 1 ] && return 1 || return 0
}

snapshot_factory_cid1_apn() {
    [ -c "${AT_PORT:-}" ] || return 0
    [ -n "${FACTORY_CID1_APN:-}" ] && return 0
    local _cg="" _fapn=""
    _cg=$(safe_at_once "$AT_PORT" "AT+CGDCONT?" 2>/dev/null || true)
    _fapn=$(printf '%s\n' "$_cg" | tr -d '\r' | sed -nE 's/.*\+CGDCONT:[[:space:]]*1,"[^"]*","([^"]*)".*/\1/p' | head -n 1)
    [ -n "$_fapn" ] && FACTORY_CID1_APN=$(sanitize_at_val "$_fapn")
}

at_dial_activate() {
    if [ ! -c "$AT_PORT" ]; then
        find_working_at_port || return 1
        detect_modem_profile
        sync_sim_status
        write_modem_meta
    fi
    snapshot_factory_cid1_apn
    local cid="$MODEM_PDP_IDX" pdp_str="IPV4V6" cgdcont_cmd="" auth_cmd="" nat_cmd="" act_cmd="" act_fallback_cmd="" auth_num plmn cnmp
    local _dial_apn="$apn"
    [ "$_dial_apn" = "__OMIT_APN__" ] && _dial_apn=""
    AT_DIAL_ACTIVE=0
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
            if [ "$MODEM_PLATFORM" = "intel" ]; then
                act_cmd="AT+CGACT=1,$cid"
                if [ -n "$username$password" ] && [ "$auth_num" != "0" ]; then
                    auth_cmd="AT+XGAUTH=$cid,$auth_num,\"$username\",\"$password\""
                fi
            elif [ "$MODEM_PLATFORM" = "mediatek" ]; then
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
        foxconn)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$_dial_apn\""
            act_cmd="AT\$QCRMCALL=1,1"
            act_fallback_cmd="AT+CGACT=1,$cid"
            ;;
        telit)
            cgdcont_cmd="AT+CGDCONT=$cid,\"$pdp_str\",\"$_dial_apn\""
            act_cmd="AT#ICMAUTOCONN=1,$cid"
            act_fallback_cmd="AT#ECM=1,0"
            ;;
        gosuncn|zte)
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

    if [ -n "$cgdcont_cmd" ]; then
        cgdcont_cmd=$(printf '%s' "$cgdcont_cmd" | sed "s,\"__OMIT_APN__\",\"\",g")
        if ! dial_at_checked "$AT_PORT" "$cgdcont_cmd" 1; then
            LAST_FAIL_CAUSE="apn_rejected"
            return 1
        fi
    fi
    if [ -n "$auth_cmd" ] && ! dial_at_checked "$AT_PORT" "$auth_cmd" 1; then
        LAST_FAIL_CAUSE="auth_failed"
        return 1
    fi
    [ -n "$nat_cmd" ] && dial_at_checked "$AT_PORT" "$nat_cmd" 0 || true
    if [ -n "$act_cmd" ]; then
        logger -t duydoan5g "AT dial ($MODEM_VENDOR/$MODEM_PLATFORM, pdp=$cid): $act_cmd on $AT_PORT"
        if ! dial_at_checked "$AT_PORT" "$act_cmd" 1; then
            if [ -n "$act_fallback_cmd" ] && dial_at_checked "$AT_PORT" "$act_fallback_cmd" 1; then
                logger -t duydoan5g "AT dial fallback succeeded ($act_fallback_cmd) on $AT_PORT"
            else
                LAST_FAIL_CAUSE="at_activate_rejected"
                return 1
            fi
        fi
    fi
    AT_DIAL_ACTIVE=1
    sleep 2
    return 0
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
        fibocom)
            if [ "$MODEM_PLATFORM" = "intel" ]; then
                local _xh_port="${XMM_CTRL_PORT:-$AT_PORT}"
                [ -c "$_xh_port" ] && safe_at_once "$_xh_port" "AT+CGACT=0,$cid" >/dev/null 2>&1 || true
                [ "$cid" != "1" ] && [ -c "$_xh_port" ] && safe_at_once "$_xh_port" "AT+CGACT=0,1" >/dev/null 2>&1 || true
                AT_DIAL_ACTIVE=0
                return 0
            elif [ "$MODEM_PLATFORM" = "mediatek" ]; then
                hcmd="AT+CGACT=0,$cid"
            else
                hcmd="AT+GTRNDIS=0,$cid"
            fi
            ;;
        meig) hcmd="AT\$QCRMCALL=0,0,3,2,$cid" ;;
        neoway) hcmd='AT$MYUSBNETACT=0,0' ;;
        foxconn) safe_at_once "$AT_PORT" "AT\$QCRMCALL=0,1" >/dev/null 2>&1 || true; hcmd="AT+CGACT=0,$cid" ;;
        telit) safe_at_once "$AT_PORT" "AT#ECM=0" >/dev/null 2>&1 || true; hcmd="AT#ICMAUTOCONN=0,$cid" ;;
        gosuncn|zte) hcmd="AT+ZECMCALL=0" ;;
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
        ip -6 route show dev "$IFNAME" 2>/dev/null | grep -q '^default .* proto static' && return 0
    fi

    cur_rt=$(ip -6 route show dev "$IFNAME" default 2>/dev/null | head -n 1)
    if [ -z "$cur_rt" ] || ! printf '%s' "$cur_rt" | grep -q "mtu ${v6_mtu}"; then
        if [ -n "$gw6" ]; then
            ip -6 route replace default via "$gw6" dev "$IFNAME" metric "$metric" mtu "$v6_mtu" 2>/dev/null || true
        elif [ -n "$cur_rt" ]; then
            ip -6 route replace default dev "$IFNAME" metric "$metric" mtu "$v6_mtu" 2>/dev/null || true
        fi
    fi
}

tune_wwan_datapath() {
    # Opt-in only: avoid ethtool offload mutations on cellular/NSS/WED datapaths by default
    [ "${DOANDUY_DATAPATH_ETHTOOL:-0}" = "1" ] || return 0
    command -v ethtool >/dev/null 2>&1 || return 0
    ethtool -K "$IFNAME" gro on 2>/dev/null || true
    ethtool -K "$IFNAME" gso on 2>/dev/null || true
}

mark_last_ip_dropped() {
    local _lip_f="${WWAN_RUN_DIR:-/var/run/doanduy}/last_ip_${interface}" _ov4="" _ov6="" _od="" _ogen=""
    [ -r "$_lip_f" ] || return 0
    IFS='|' read -r _ov4 _ov6 _od _ogen < "$_lip_f" 2>/dev/null || true
    [ -n "${_ov4}${_ov6}${_ogen}" ] || return 0
    mkdir -p "${WWAN_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
    printf '%s|%s|1|%s\n' "$_ov4" "$_ov6" "$_ogen" > "${_lip_f}.tmp.$$" 2>/dev/null && mv -f "${_lip_f}.tmp.$$" "$_lip_f" 2>/dev/null || rm -f "${_lip_f}.tmp.$$" 2>/dev/null || true
}

flush_stale_datapath_on_ip_change() {
    local old_v4="${1:-}" old_v6="${2:-}" new_v4="${3:-}" new_v6="${4:-}" was_drop="${5:-0}" old_gen="${6:-}" new_gen="${7:-}"
    local v4_chg=0 v6_chg=0 gen_chg=0
    [ -n "$old_v4" ] && [ "$old_v4" != "$new_v4" ] && v4_chg=1
    [ -n "$old_v6" ] && [ "$old_v6" != "$new_v6" ] && v6_chg=1
    if [ -n "$old_gen" ] && [ -n "$new_gen" ] && [ "$old_gen" != "$new_gen" ]; then
        gen_chg=1
    elif [ -z "$old_gen" ] && [ -z "$new_gen" ] && [ "$was_drop" = "1" ] && [ -n "${old_v4}${old_v6}${new_v4}${new_v6}" ]; then
        [ -n "${old_v4}${new_v4}" ] && v4_chg=1
        [ -n "${old_v6}${new_v6}" ] && v6_chg=1
    fi
    # Strict NO-OP when neither IP nor hardware generation changed (eliminates spurious 35s conntrack/flowtable resets!).
    [ "$v4_chg" -eq 1 ] || [ "$v6_chg" -eq 1 ] || [ "$gen_chg" -eq 1 ] || return 0
    ip route flush cache 2>/dev/null || true
    if command -v conntrack >/dev/null 2>&1; then
        if [ "$v4_chg" -eq 1 ] || [ "$gen_chg" -eq 1 ]; then
            if [ -n "$old_v4" ]; then
                conntrack -D -f ipv4 -s "$old_v4" >/dev/null 2>&1 || true
                conntrack -D -f ipv4 -q "$old_v4" >/dev/null 2>&1 || true
            fi
            if [ "$gen_chg" -eq 1 ] && [ -n "$new_v4" ] && [ "$new_v4" != "$old_v4" ]; then
                conntrack -D -f ipv4 -s "$new_v4" >/dev/null 2>&1 || true
                conntrack -D -f ipv4 -q "$new_v4" >/dev/null 2>&1 || true
            fi
        fi
        if [ "$v6_chg" -eq 1 ] || [ "$gen_chg" -eq 1 ]; then
            if [ -n "$old_v6" ]; then
                conntrack -D -f ipv6 -s "$old_v6" >/dev/null 2>&1 || true
                conntrack -D -f ipv6 -q "$old_v6" >/dev/null 2>&1 || true
            fi
        fi
    fi
    if [ "$v4_chg" -eq 1 ] || [ "$v6_chg" -eq 1 ] || [ "$gen_chg" -eq 1 ]; then
        if command -v nft >/dev/null 2>&1 && nft list flowtable inet fw4 ft >/dev/null 2>&1; then
            nft flush flowtable inet fw4 ft >/dev/null 2>&1 || true
        fi
        if [ -w /sys/kernel/debug/ecm/ecm_db/defunct_all ]; then
            echo 1 > /sys/kernel/debug/ecm/ecm_db/defunct_all 2>/dev/null || true
        fi
    fi
    logger -t duydoan5g "Flushed stale conntrack/flowtable on $interface ($IFNAME) after IP/card change (${old_v4:-none} -> ${new_v4:-none}, gen_chg=$gen_chg)"
}

publish_netifd_up() {
    local v4="$1" m4="$2" gw4="$3" v6="$4" m6="$5" gw6="$6" extra_dns="$7" v6_mtu="${8:-}"
    local d added_dns="" has_v4_dns=0 has_v6_dns=0 pre_v6_mtu=""
    local _lip_f="${WWAN_RUN_DIR:-/var/run/doanduy}/last_ip_${interface}" _prev_v4="" _prev_v6="" _prev_drop="0" _prev_gen="" _cur_gen="" _live_v4="" _live_v6=""
    if [ -r "$_lip_f" ]; then
        IFS='|' read -r _prev_v4 _prev_v6 _prev_drop _prev_gen < "$_lip_f" 2>/dev/null || true
    fi
    command -v dd_netdev_card_gen >/dev/null 2>&1 && _cur_gen=$(dd_netdev_card_gen "$IFNAME" 2>/dev/null || true)
    _live_v4=$(ip -4 addr show dev "$IFNAME" scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}')
    _live_v6=$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | awk '/inet6 /{sub(/\/.*/,"",$2); print $2; exit}')
    [ -n "$_live_v4" ] && _prev_v4="$_live_v4"
    [ -n "$_live_v6" ] && _prev_v6="$_live_v6"
    clamp_mtu
    tune_wwan_datapath
    if [ -n "$v6" ]; then
        pre_v6_mtu="${v6_mtu:-1360}"
        case "$pre_v6_mtu" in ''|*[!0-9]*) pre_v6_mtu=1360 ;; esac
        [ "$pre_v6_mtu" -lt 1280 ] && pre_v6_mtu=1280
        [ "$pre_v6_mtu" -gt "$mtu" ] && pre_v6_mtu="$mtu"
        [ -w "/proc/sys/net/ipv6/conf/${IFNAME}/mtu" ] && printf '%s\n' "$pre_v6_mtu" > "/proc/sys/net/ipv6/conf/${IFNAME}/mtu" 2>/dev/null || true
    fi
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
    flush_stale_datapath_on_ip_change "$_prev_v4" "$_prev_v6" "$v4" "$v6" "${_prev_drop:-0}" "$_prev_gen" "$_cur_gen"
    mkdir -p "${WWAN_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
    printf '%s|%s|0|%s\n' "$v4" "$v6" "$_cur_gen" > "${_lip_f}.tmp.$$" 2>/dev/null && mv -f "${_lip_f}.tmp.$$" "$_lip_f" 2>/dev/null || rm -f "${_lip_f}.tmp.$$" 2>/dev/null || true
    if [ -e /sys/kernel/debug/hnat/hook_toggle ] && grep -qE "^DRIVER=(cdc_mbim|qmi_wwan)$" "/sys/class/net/${IFNAME}/device/uevent" 2>/dev/null; then
        if [ ! -r /sys/kernel/debug/hnat/external_interface ] || ! awk -v n="$IFNAME" '$1=="ext" && $4==n{f=1} END{exit !f}' /sys/kernel/debug/hnat/external_interface 2>/dev/null; then
            if [ -r /usr/lib/doanduy_offload.sh ]; then
                ( . /usr/lib/doanduy_offload.sh; doanduy_reconcile_mtk_hnat usb_wwan 1 ) >/dev/null 2>&1 && \
                    logger -t duydoan5g "Inhibited mtk_hnat for ${IFNAME} (unregistered cdc_mbim/qmi_wwan)" || true
            elif [ -w /sys/kernel/debug/hnat/hook_toggle ] && grep -q "enabled" /sys/kernel/debug/hnat/hook_toggle 2>/dev/null; then
                echo 0 > /sys/kernel/debug/hnat/hook_toggle 2>/dev/null && \
                    logger -t duydoan5g "Disabled mtk_hnat hook_toggle for ${IFNAME} (unpatched kernel cdc_mbim/qmi_wwan)" || true
            fi
        elif [ -r /usr/lib/doanduy_offload.sh ]; then
            ( . /usr/lib/doanduy_offload.sh; doanduy_reconcile_mtk_hnat usb_wwan 0 ) >/dev/null 2>&1 || true
        fi
    fi
    dd_phase_set "ONLINE" "connected" 2>/dev/null || true
    if [ -n "$v6" ] || [ -n "$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | head -n 1)" ]; then
        apply_carrier_ipv6_route_mtu "$gw6" "$v6_mtu"
    fi
    return 0
}

qmi_lock_file() {
    local base="${1##*/}"
    printf '%s/doanduy_qmi_%s.lock' "${WWAN_LOCK_DIR:-/var/lock}" "$(printf '%s' "$base" | tr -cd 'A-Za-z0-9._-')"
}

dialer_fsync_path() {
    local p="$1" _rc=0
    [ -n "$p" ] && [ -e "$p" ] || return 1
    if command -v lua >/dev/null 2>&1; then
        _DD_FP="$p" lua -e '
            local ok, n = pcall(require, "nixio")
            if not ok or not n then os.exit(42) end
            local p = os.getenv("_DD_FP")
            local f = p and n.open(p, "r")
            if not f then os.exit(1) end
            local r = f:sync()
            f:close()
            os.exit((r ~= nil and r ~= false) and 0 or 1)
        ' 2>/dev/null || _rc=$?
        [ "$_rc" -eq 0 ] && return 0
        [ "$_rc" -ne 42 ] && return 1
    fi
    sync 2>/dev/null || return 1
    return 0
}

dialer_write_synced() {
    local dst="$1" content="$2" dir="" tmp=""
    dir=$(dirname "$dst")
    mkdir -p "$dir" 2>/dev/null || return 1
    if command -v mktemp >/dev/null 2>&1; then
        tmp=$(mktemp "${dir}/.${dst##*/}.tmp.XXXXXX" 2>/dev/null) || return 1
    else
        tmp="${dir}/.${dst##*/}.tmp.$$"
        [ ! -L "$tmp" ] || return 1
        if ! ( set -C; : > "$tmp" ) 2>/dev/null; then
            return 1
        fi
    fi
    if [ -L "$tmp" ] || [ ! -f "$tmp" ]; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    if ! printf '%s' "$content" > "$tmp" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    dialer_fsync_path "$tmp" || { rm -f "$tmp" 2>/dev/null || true; return 1; }
    mv -f "$tmp" "$dst" 2>/dev/null || { rm -f "$tmp" 2>/dev/null || true; return 1; }
    dialer_fsync_path "$dir" || return 1
    return 0
}

dialer_boot_id() {
    [ -r /proc/sys/kernel/random/boot_id ] && tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || true
}

dialer_qmi_gen_tag() {
    local qdev="${1:-${CTRL_DEV:-}}" bid="" qbase="" sys_r="" dev_id="" lua_gen="" _lua_probe=0
    if [ -n "$qdev" ] && [ -c "$qdev" ] && [ -x /usr/bin/read_pcie_sms.lua ]; then
        _lua_probe=1
        lua_gen=$(run_to 4 /usr/bin/read_pcie_sms.lua --qmi-gen "$qdev" 2>/dev/null | tr -d '\r\n')
        case "$lua_gen" in
            v3:b=*|v2:b=*) printf '%s' "$lua_gen"; return 0 ;;
        esac
    fi
    bid=$(dialer_boot_id)
    qbase="${qdev##*/}"
    if [ -n "$qbase" ]; then
        if [ -e "/sys/class/usbmisc/${qbase}/device" ]; then
            sys_r=$(readlink -f "/sys/class/usbmisc/${qbase}/device" 2>/dev/null || true)
        elif [ -e "/sys/class/wwan/${qbase}/device" ]; then
            sys_r=$(readlink -f "/sys/class/wwan/${qbase}/device" 2>/dev/null || true)
        fi
    fi
    if [ "$_lua_probe" -eq 0 ] && [ -n "$bid" ] && [ -n "$sys_r" ] && [ -c "$qdev" ] && command -v stat >/dev/null 2>&1; then
        local _sp="$sys_r" _hw="" _st="" _maj="" _min="" _ino="" _ct="" _rdev="" _csys=""
        while [ -n "$_sp" ] && [ "$_sp" != "/" ]; do
            if [ -r "$_sp/idVendor" ] && [ -r "$_sp/idProduct" ]; then
                local _pid_p="" _vid="" _pid="" _ser="" _busn="" _devn="" _ser_ok=1
                _pid_p=$(printf '%s' "${_sp##*/}" | tr -d '|;\r\n \t')
                _vid=$(tr -d '|;\r\n \t' < "$_sp/idVendor" 2>/dev/null || true)
                _pid=$(tr -d '|;\r\n \t' < "$_sp/idProduct" 2>/dev/null || true)
                _busn=$(tr -d '|;\r\n \t' < "$_sp/busnum" 2>/dev/null || true)
                _devn=$(tr -d '|;\r\n \t' < "$_sp/devnum" 2>/dev/null || true)
                if [ -r "$_sp/serial" ]; then
                    if command -v hexdump >/dev/null 2>&1 && command -v awk >/dev/null 2>&1; then
                        local _hd_s=""
                        if _hd_s=$(hexdump -v -e '1/1 "%02X\n"' "$_sp/serial" 2>/dev/null); then
                            _ser=$(printf '%s\n' "$_hd_s" | awk '
                                BEGIN { s="0123456789ABCDEF"; for (i=0; i<16; i++) h[substr(s,i+1,1)]=i }
                                /^[0-9A-F][0-9A-F]$/ { a[++n]=$1 }
                                END {
                                    if (n > 0 && a[n] == "0A") n--;
                                    out = "";
                                    for (i = 1; i <= n; i++) {
                                        v = h[substr(a[i],1,1)] * 16 + h[substr(a[i],2,1)];
                                        if ((v>=48&&v<=57)||(v>=65&&v<=90)||(v>=97&&v<=122)||v==46||v==95||v==45) out = out sprintf("%c", v);
                                        else out = out "%" a[i];
                                    }
                                    printf "%s", out;
                                }')
                        else
                            _ser_ok=0
                        fi
                    else
                        _ser_ok=0
                    fi
                fi
                [ "$_ser_ok" = "1" ] && [ -n "$_pid_p" ] && [ -n "$_vid" ] && [ -n "$_pid" ] && [ -n "$_busn" ] && [ -n "$_devn" ] && _hw="usb:${_pid_p}:${_vid}:${_pid}:${_ser}:${_busn}:${_devn}"
                break
            elif [ -r "$_sp/vendor" ] && [ -r "$_sp/device" ]; then
                local _bdf="" _ven="" _dev=""
                _bdf=$(printf '%s' "${_sp##*/}" | tr -d '|;\r\n \t')
                if printf '%s' "$_bdf" | grep -qE '^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9a-fA-F]$'; then
                    _ven=$(tr -d '|;\r\n \t' < "$_sp/vendor" 2>/dev/null || true)
                    _dev=$(tr -d '|;\r\n \t' < "$_sp/device" 2>/dev/null || true)
                    [ -n "$_ven" ] && [ -n "$_dev" ] && _hw="pci:${_bdf}:${_ven}:${_dev}"
                    break
                fi
            fi
            _sp="${_sp%/*}"
        done
        _st=$(stat -c '%t %T %i %Z' "$qdev" 2>/dev/null || true)
        if [ -n "$_hw" ] && [ -n "$_st" ]; then
            read -r _maj _min _ino _ct <<EOF_ST
$_st
EOF_ST
            if printf '%s|%s|%s|%s' "$_maj" "$_min" "$_ino" "$_ct" | grep -qE '^[0-9a-fA-F]+\|[0-9a-fA-F]+\|[0-9]+\|[0-9]+$'; then
                local _mj_d=$((0x$_maj)) _mn_d=$((0x$_min))
                _rdev=$(( ((_mj_d & 4095) << 8) | (_mn_d & 255) | ((_mn_d & ~255) << 12) ))
                _csys=$(printf '%s' "$sys_r" | tr -d '|;\r\n \t')
                if [ -n "$_csys" ]; then
                    printf 'v3:b=%s;s=%s;h=%s;r=%s;i=%s;c=%s' "$bid" "$_csys" "$_hw" "$_rdev" "$_ino" "$_ct"
                    return 0
                fi
            fi
        fi
    fi
    if [ -n "$sys_r" ]; then
        if [ -r "$sys_r/../busnum" ] && [ -r "$sys_r/../devnum" ]; then
            dev_id="$(cat "$sys_r/../busnum" 2>/dev/null):$(cat "$sys_r/../devnum" 2>/dev/null)"
        fi
        [ -n "$dev_id" ] || dev_id="${sys_r##*/}"
    fi
    [ -n "$dev_id" ] || dev_id="${qbase:-unknown}"
    if [ "$_lua_probe" -eq 1 ]; then
        printf 'v2:weak:%s:%s' "${bid:-0}" "$dev_id"
    elif [ -n "$bid" ]; then
        printf 'v2:%s:%s' "$bid" "$dev_id"
    else
        printf '%s' "$dev_id"
    fi
}

_mbim_v2_v3_nonserial_sig() {
    local _t="${1:-}" _b=""
    case "$_t" in
        v2:*|v3:*) _b="${_t#*:}" ;;
        *) return 1 ;;
    esac
    printf '%s\n' "$_b" | sed -nE 's/^(b=[^;|[:space:]]+;s=\/sys\/[^;|[:space:]]+;h=usb:[0-9]+-[0-9]+(\.[0-9]+)*:[0-9a-fA-F]{4}:[0-9a-fA-F]{4}:)[^;|[:space:]]*(:[0-9]+:[0-9]+;r=[0-9]+;i=[0-9]+;c=[0-9]+)$/\1*\3/p'
}

dialer_qmi_gen_matches() {
    local g="${1:-}" cur_gen="${2:-}" _gb="" _cb="" _gbid="" _cbid="" _v2s="" _v3s="" _n2="" _n3=""
    [ -n "$g" ] && [ -n "$cur_gen" ] || return 2
    case "$g" in
        v3:b=*|v2:b=*)
            case "$cur_gen" in
                v3:b=*|v2:b=*)
                    if [ "${g%%:*}" = "${cur_gen%%:*}" ]; then
                        [ "$g" = "$cur_gen" ] && return 0 || return 1
                    fi
                    _gb="${g#v?:b=}"; _gb="${_gb%%;*}"
                    _cb="${cur_gen#v?:b=}"; _cb="${_cb%%;*}"
                    [ -n "$_gb" ] && [ -n "$_cb" ] && [ "$_gb" != "$_cb" ] && return 1
                    if [ "${g%%:*}" = "v3" ]; then
                        _v3s="$g"; _v2s="$cur_gen"
                    else
                        _v2s="$g"; _v3s="$cur_gen"
                    fi
                    case "$_v2s|$_v3s" in
                        *';h=pci:'*) [ "${_v3s#v3:}" = "${_v2s#v2:}" ] && return 0 || return 1 ;;
                    esac
                    case "$_v3s" in
                        *%*)
                            _n2=$(_mbim_v2_v3_nonserial_sig "$_v2s")
                            _n3=$(_mbim_v2_v3_nonserial_sig "$_v3s")
                            [ -n "$_n2" ] && [ "$_n2" = "$_n3" ] && return 2 || return 1
                            ;;
                        *) [ "${_v3s#v3:}" = "${_v2s#v2:}" ] && return 0 || return 1 ;;
                    esac
                    ;;
                v2:weak:*)
                    _gb="${g#v?:b=}"; _gb="${_gb%%;*}"
                    _cb="${cur_gen#v2:weak:}"; _cb="${_cb%%:*}"
                    [ -n "$_gb" ] && [ -n "$_cb" ] && [ "$_cb" != "0" ] && [ "$_gb" != "$_cb" ] && return 1
                    return 2
                    ;;
                *) return 2 ;;
            esac
            ;;
        v2:weak:*)
            case "$cur_gen" in
                v2:weak:*)
                    [ "$g" = "$cur_gen" ] && return 0
                    _gbid="${g#v2:weak:}"; _gbid="${_gbid%%:*}"
                    _cbid="${cur_gen#v2:weak:}"; _cbid="${_cbid%%:*}"
                    [ -n "$_gbid" ] && [ -n "$_cbid" ] && [ "$_gbid" != "0" ] && [ "$_cbid" != "0" ] && [ "$_gbid" != "$_cbid" ] && return 1
                    return 2
                    ;;
                v3:b=*|v2:b=*)
                    _gbid="${g#v2:weak:}"; _gbid="${_gbid%%:*}"
                    _cbid="${cur_gen#v?:b=}"; _cbid="${_cbid%%;*}"
                    [ -n "$_gbid" ] && [ -n "$_cbid" ] && [ "$_gbid" != "0" ] && [ "$_gbid" != "$_cbid" ] && return 1
                    return 2
                    ;;
                *) return 2 ;;
            esac
            ;;
        v2:*)
            [ "$g" = "$cur_gen" ] && return 0
            case "$cur_gen" in
                v2:weak:*) return 2 ;;
                v3:b=*)
                    _gbid="${g#v2:}"; _gbid="${_gbid%%:*}"
                    _cbid="${cur_gen#v3:b=}"; _cbid="${_cbid%%;*}"
                    [ -n "$_gbid" ] && [ -n "$_cbid" ] && [ "$_gbid" != "$_cbid" ] && return 1
                    return 2
                    ;;
                v2:*)
                    _gbid="${g#v2:}"; _gbid="${_gbid%%:*}"
                    _cbid="${cur_gen#v2:}"
                    case "$_cbid" in b=*) _cbid="${_cbid#b=}"; _cbid="${_cbid%%;*}" ;; *) _cbid="${_cbid%%:*}" ;; esac
                    [ -n "$_gbid" ] && [ -n "$_cbid" ] && [ "$_gbid" != "$_cbid" ] && return 1
                    [ "${cur_gen#v2:b=}" != "$cur_gen" ] && return 2
                    return 1
                    ;;
            esac
            ;;
        *) return 1 ;;
    esac
}

qmi_wds_ledger_file() {
    local base="${1##*/}"
    printf '%s/doanduy_wds_cids_%s.dat' "${WWAN_TMP_DIR:-/tmp}" "$(printf '%s' "$base" | tr -cd 'A-Za-z0-9._-')"
}

qmi_owner_pid_alive() {
    local _pid="$1" _ticks="$2" _cur=""
    case "$_pid" in ''|*[!0-9]*|0|1) return 1 ;; esac
    kill -0 "$_pid" 2>/dev/null || return 1
    if [ -n "$_ticks" ] && [ "$_ticks" != "0" ] && [ -r "/proc/${_pid}/stat" ]; then
        _cur=$(sed 's/^.*)[[:space:]]*//' "/proc/${_pid}/stat" 2>/dev/null | awk '{print $20}')
        [ -n "$_cur" ] && [ "$_cur" = "$_ticks" ] || return 1
    fi
    return 0
}

qmi_wds_ledger_set() {
    local cid="$1" st="${2:-active}" explicit_gen="${3:-}" match_gen="${4:-}" wf="" gen="" tmp_out="" s="" c="" g="" cur_st="" cur_tx="" o_if="" o_mux="" o_pid="" o_ticks="" found=0
    [ -n "${CTRL_DEV:-}" ] && [ -n "$cid" ] || return 0
    wf=$(qmi_wds_ledger_file "$CTRL_DEV")
    if [ "$st" != "remove" ]; then
        gen="${explicit_gen:-$(dialer_qmi_gen_tag "$CTRL_DEV")}"
    fi
    if [ -r "$wf" ]; then
        while IFS='|' read -r s c g cur_st cur_tx o_if o_mux o_pid o_ticks; do
            [ -n "$s" ] && [ -n "$c" ] || continue
            if [ "$s" = "1" ] && [ "$c" = "$cid" ] && { [ -z "$match_gen" ] || [ "$g" = "$match_gen" ]; }; then
                if [ "$st" != "remove" ]; then
                    tmp_out="${tmp_out}1|${cid}|${gen}|${st}|${cur_tx:-0}|${interface}|${qmap_mux:-}|$$|${MY_START_TICKS:-0}
"
                    found=1
                fi
            else
                if [ -n "$o_if$o_mux$o_pid" ]; then
                    tmp_out="${tmp_out}${s}|${c}|${g}|${cur_st}|${cur_tx:-0}|${o_if}|${o_mux}|${o_pid}|${o_ticks}
"
                elif [ -n "$cur_tx" ]; then
                    tmp_out="${tmp_out}${s}|${c}|${g}|${cur_st}|${cur_tx}
"
                else
                    tmp_out="${tmp_out}${s}|${c}|${g}|${cur_st}
"
                fi
            fi
        done < "$wf"
    fi
    if [ "$st" != "remove" ] && [ "$found" -eq 0 ]; then
        tmp_out="${tmp_out}1|${cid}|${gen}|${st}|0|${interface}|${qmap_mux:-}|$$|${MY_START_TICKS:-0}
"
    fi
    if [ -z "$tmp_out" ]; then
        rm -f "$wf" 2>/dev/null || true
        dialer_fsync_path "$(dirname "$wf")" || return 1
        return 0
    fi
    dialer_write_synced "$wf" "$tmp_out"
}

qmi_wds_ledger_gen_for_cid() {
    local cid="$1" wf="" s="" c="" g="" cur_st=""
    [ -n "${CTRL_DEV:-}" ] && [ -n "$cid" ] || return 0
    wf=$(qmi_wds_ledger_file "$CTRL_DEV")
    [ -r "$wf" ] || return 0
    while IFS='|' read -r s c g cur_st; do
        if [ "$s" = "1" ] && [ "$c" = "$cid" ] && [ -n "$g" ]; then
            printf '%s' "$g"
            return 0
        fi
    done < "$wf"
}

qmi_reconcile_pending_cids() {
    local wf="" s="" c="" g="" st="" cur_gen="" rec_rc=0 lf="" _ql=0
    [ -n "${CTRL_DEV:-}" ] || return 0
    wf=$(qmi_wds_ledger_file "$CTRL_DEV")
    [ -r "$wf" ] || return 0
    if command -v flock >/dev/null 2>&1; then
        lf=$(qmi_lock_file "$CTRL_DEV")
        mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
        (
            { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
            while ! flock -x -n 3 2>/dev/null; do
                _ql=$((_ql + 1))
                [ "$_ql" -ge 40 ] && exit 75
                usleep 200000 2>/dev/null || sleep 1
            done
            export _QMI_FLOCKED_DEV="$CTRL_DEV"
            cur_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
            while IFS='|' read -r s c g st _tx o_if _o_mux o_pid o_ticks; do
                [ "$s" = "1" ] && [ -n "$c" ] || continue
                [ "$c" = "${QMI_CID4:-}" ] || [ "$c" = "${QMI_CID6:-}" ] && continue
                # Per-instance ownership: NEVER release a CID owned by another live interface/mux!
                if [ -n "$o_if" ] && [ "$o_if" != "$interface" ] && qmi_owner_pid_alive "$o_pid" "$o_ticks"; then
                    continue
                fi
                _gm_rc=0
                dialer_qmi_gen_matches "$g" "$cur_gen" || _gm_rc=$?
                if [ "$_gm_rc" -eq 1 ]; then
                    qmi_wds_ledger_set "$c" "remove" "$g" "$g" || rec_rc=1
                    continue
                elif [ "$_gm_rc" -ne 0 ]; then
                    rec_rc=1
                    continue
                fi
                case "$st" in
                    active|release_pending|unresolved)
                        [ "$c" = "0" ] && continue
                        native_qmi_release_cid "$c" "$g" || rec_rc=1
                        ;;
                    INTENT|SENT|alloc_pending)
                        # Zero-CID unresolved alloc intents belong to read_pcie_sms.lua --wds-alloc/CTL_SYNC recovery or block raw uqmi reuse
                        if [ "$c" = "0" ] && [ -x /usr/bin/read_pcie_sms.lua ] && [ -c "$CTRL_DEV" ]; then
                            :
                        fi
                        ;;
                esac
            done < "$wf"
            exit "$rec_rc"
        ) 3>>"$lf"
        return $?
    fi
    cur_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
    while IFS='|' read -r s c g st _tx o_if _o_mux o_pid o_ticks; do
        [ "$s" = "1" ] && [ -n "$c" ] || continue
        [ "$c" = "${QMI_CID4:-}" ] || [ "$c" = "${QMI_CID6:-}" ] && continue
        if [ -n "$o_if" ] && [ "$o_if" != "$interface" ] && qmi_owner_pid_alive "$o_pid" "$o_ticks"; then
            continue
        fi
        _gm_rc=0
        dialer_qmi_gen_matches "$g" "$cur_gen" || _gm_rc=$?
        if [ "$_gm_rc" -eq 1 ]; then
            qmi_wds_ledger_set "$c" "remove" "$g" "$g" || rec_rc=1
            continue
        elif [ "$_gm_rc" -ne 0 ]; then
            rec_rc=1
            continue
        fi
        case "$st" in
            active|release_pending|unresolved)
                [ "$c" = "0" ] && continue
                native_qmi_release_cid "$c" "$g" || rec_rc=1
                ;;
        esac
    done < "$wf"
    return "$rec_rc"
}

# P1-10: Detect whether an enabled uncoordinated stock OpenWrt proto=qmi interface owns CTRL_DEV!
has_uncoordinated_stock_qmi_owner() {
    local qdev="$1" qbase="" _if="" _dis="" _d="" _qsl="" _dsl="" _pf="" _cmd="" _hf="" _hp="" _ho="" _ht="" _hst="" _live_st=""
    [ -n "$qdev" ] || return 1
    qbase="${qdev##*/}"
    _qsl="${slot:-}"
    _hf="${WWAN_TMP_DIR:-/tmp}/doanduy_qmi_handoff_$(printf '%s' "$qbase" | tr -cd 'A-Za-z0-9._-')"
    if [ -e "$_hf" ]; then
        if [ -s "$_hf" ]; then
            IFS='|' read -r _hp _ho _ht _hst < "$_hf" 2>/dev/null || true
            case "$_hp" in
                ''|*[!0-9]*) return 0 ;;
                *)
                    if kill -0 "$_hp" 2>/dev/null; then
                        if [ -n "$_hst" ] && [ -r "/proc/${_hp}/stat" ]; then
                            _live_st=$(awk '{print $22}' "/proc/${_hp}/stat" 2>/dev/null || true)
                            [ "$_live_st" = "$_hst" ] && return 0
                        else
                            return 0
                        fi
                    fi
                    # Stale handoff marker from dead/recycled changeMode RPC: fall through without unlocked unlink
                    ;;
            esac
        else
            return 0
        fi
    fi
    for _if in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([A-Za-z0-9_-]*\)\.proto='qmi'$/\1/p"); do
        [ "$_if" = "$interface" ] && continue
        _dis=$(uci -q get "network.${_if}.disabled" 2>/dev/null || true)
        [ "$_dis" = "1" ] && continue
        _d=$(uci -q get "network.${_if}.device" 2>/dev/null || true)
        [ -z "$_d" ] && return 0
        [ "$_d" = "$qdev" ] && return 0
        [ "${_d##*/}" = "$qbase" ] && return 0
        if [ -n "$_qsl" ] && [ -e "/sys/class/usbmisc/${_d##*/}/device" ]; then
            _dsl=$(physical_slot "/sys/class/usbmisc/${_d##*/}/device" 2>/dev/null || true)
            [ -n "$_dsl" ] && [ "$_dsl" = "$_qsl" ] && return 0
        fi
    done
    for _pf in /proc/[0-9]*/cmdline; do
        [ -r "$_pf" ] || continue
        _cmd=$(tr '\0' ' ' < "$_pf" 2>/dev/null || true)
        case "$_cmd" in
            *"/lib/netifd/proto/qmi.sh"*|*"proto/qmi.sh"*|*"uqmi "*)
                case "$_cmd" in
                    *"$qdev"*|*"$qbase"*) return 0 ;;
                esac
                ;;
        esac
    done
    return 1
}

# Serialize EVERY same-device QMI caller (dialer uqmi WDS + Lua WMS/UIM) under one shared per-endpoint BSD flock!
qmi_run() {
    local lf="" rc=0
    [ -n "${CTRL_DEV:-}" ] || { run_to 8 uqmi "$@"; return $?; }
    if command -v flock >/dev/null 2>&1; then
        lf=$(qmi_lock_file "$CTRL_DEV")
        mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
        (
            { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
            _ql=0
            while ! flock -x -n 3 2>/dev/null; do
                _ql=$((_ql + 1))
                [ "$_ql" -ge 40 ] && exit 75
                usleep 200000 2>/dev/null || sleep 1
            done
            if [ "${_QMI_ALLOW_TEARDOWN:-0}" != "1" ] && has_uncoordinated_stock_qmi_owner "$CTRL_DEV"; then
                exit 76
            fi
            if [ -n "${_QMI_EXPECT_GEN:-}" ]; then
                _cur_qmi_gen=$(_QMI_FLOCKED_DEV="$CTRL_DEV" dialer_qmi_gen_tag "$CTRL_DEV")
                _gm_rc=0
                dialer_qmi_gen_matches "$_QMI_EXPECT_GEN" "$_cur_qmi_gen" || _gm_rc=$?
                if [ "$_gm_rc" -eq 1 ]; then
                    exit 79
                elif [ "$_gm_rc" -ne 0 ]; then
                    exit 1
                fi
                _uq_rc=0
                run_to 8 uqmi "$@" || _uq_rc=$?
                _post_qmi_gen=$(_QMI_FLOCKED_DEV="$CTRL_DEV" dialer_qmi_gen_tag "$CTRL_DEV")
                _gm_rc=0
                dialer_qmi_gen_matches "$_QMI_EXPECT_GEN" "$_post_qmi_gen" || _gm_rc=$?
                if [ "$_gm_rc" -eq 1 ]; then
                    exit 79
                elif [ "$_gm_rc" -ne 0 ]; then
                    exit 1
                fi
                exit "$_uq_rc"
            fi
            run_to 8 uqmi "$@"
            exit $?
        ) 3>>"$lf" || rc=$?
        return "$rc"
    fi
    if [ -n "${_QMI_EXPECT_GEN:-}" ]; then
        _cur_qmi_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
        _gm_rc=0
        dialer_qmi_gen_matches "$_QMI_EXPECT_GEN" "$_cur_qmi_gen" || _gm_rc=$?
        [ "$_gm_rc" -eq 1 ] && return 79
        [ "$_gm_rc" -ne 0 ] && return 1
    fi
    run_to 8 uqmi "$@"
}

# Stage 1: Stop WDS network call while explicitly keeping the CID (--keep-client-id wds); reconcile already-gone calls / invalid CIDs!
native_qmi_stop_call() {
    local cid="$1" handle="$2" saved_gen="${3:-}" out="" rc=0 st="" _QMI_ALLOW_TEARDOWN=1 _QMI_EXPECT_GEN=""
    [ -n "$cid" ] && [ -n "$handle" ] || return 0
    [ -n "$saved_gen" ] || saved_gen=$(qmi_wds_ledger_gen_for_cid "$cid")
    [ -n "$saved_gen" ] || return 79
    if [ -x /usr/bin/read_pcie_sms.lua ]; then
        _QMI_ALLOW_TEARDOWN=1 run_to 5 /usr/bin/read_pcie_sms.lua --wds-stop "$CTRL_DEV" "$cid" "$handle" "$saved_gen" >/dev/null 2>&1 || rc=$?
        [ "$rc" -eq 0 ] && return 0
        [ "$rc" -eq 79 ] && return 79
        return 1
    fi
    [ -n "$CTRL_DEV" ] && [ -c "$CTRL_DEV" ] || return 79
    _QMI_EXPECT_GEN="$saved_gen"
    out=$(qmi_run -s -d "$CTRL_DEV" -t 1500 --set-client-id "wds,$cid" --stop-network "$handle" --keep-client-id wds 2>&1) || rc=$?
    [ "$rc" -eq 0 ] && return 0
    [ "$rc" -eq 79 ] && return 79
    case "$(printf '%s' "$out" | tr 'A-Z' 'a-z')" in
        *"no effect"*|*"call already"*|*"invalid handle"*|*"not started"*|*"invalid client"*|*"invalid id"*)
            return 0 ;;
    esac
    rc=0
    st=$(qmi_run -s -d "$CTRL_DEV" -t 1500 --set-client-id "wds,$cid" --keep-client-id wds --get-data-status 2>&1) || rc=$?
    [ "$rc" -eq 79 ] && return 79
    case "$(printf '%s' "$st" | tr 'A-Z' 'a-z')" in
        '"disconnected"'|*"invalid client"*|*"invalid id"*)
            return 0 ;;
    esac
    return 1
}

# P1-11: Stage 2: Observable CTL Release CID (0x0023) via read_pcie_sms.lua --ctl-release!
# Persists+fsyncs release_pending BEFORE sending CTL release, and removes CID from ledger ONLY on verified release rc=0!
native_qmi_release_cid() {
    local cid="$1" saved_gen="${2:-}" lf="" rc=0 probe="" _QMI_ALLOW_TEARDOWN=1
    [ -n "$cid" ] || return 0
    [ -n "$saved_gen" ] || saved_gen=$(qmi_wds_ledger_gen_for_cid "$cid")
    _release_cid_locked_body() {
        qmi_wds_ledger_set "$cid" "release_pending" "$saved_gen" "$saved_gen" || return 1
        if [ -x /usr/bin/read_pcie_sms.lua ]; then
            [ -n "$saved_gen" ] || { qmi_wds_ledger_set "$cid" "remove" "" "$saved_gen" || return 1; return 0; }
            run_to 4 /usr/bin/read_pcie_sms.lua --ctl-release "$CTRL_DEV" 1 "$cid" "$saved_gen" >/dev/null 2>&1 || rc=$?
            if [ "$rc" -eq 0 ] || [ "$rc" -eq 79 ]; then
                qmi_wds_ledger_set "$cid" "remove" "$saved_gen" "$saved_gen" || return 1
                return 0
            fi
            return "$rc"
        fi
        # Fallback only if Lua helper is absent: revalidate generation before release, then REQUIRE positive invalid-client probe!
        if [ -z "$saved_gen" ]; then
            qmi_wds_ledger_set "$cid" "remove" "" "$saved_gen" || return 1
            return 0
        fi
        local _gm_rc=0 _cur_qmi_gen=""
        _cur_qmi_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
        dialer_qmi_gen_matches "$saved_gen" "$_cur_qmi_gen" || _gm_rc=$?
        if [ "$_gm_rc" -eq 1 ]; then
            qmi_wds_ledger_set "$cid" "remove" "$saved_gen" "$saved_gen" || return 1
            return 0
        elif [ "$_gm_rc" -ne 0 ]; then
            return 1
        fi
        local _QMI_EXPECT_GEN="$saved_gen"
        qmi_run -s -d "$CTRL_DEV" -t 1500 --set-client-id "wds,$cid" --release-client-id wds >/dev/null 2>&1 || true
        probe=$(qmi_run -s -d "$CTRL_DEV" -t 1000 --set-client-id "wds,$cid" --keep-client-id wds --get-data-status 2>&1) || rc=$?
        [ "$rc" -eq 79 ] && { qmi_wds_ledger_set "$cid" "remove" "$saved_gen" "$saved_gen" || return 1; return 0; }
        case "$(printf '%s' "$probe" | tr 'A-Z' 'a-z')" in
            *"invalid client"*|*"invalid id"*|*"client id not"*|*"no effect"*)
                qmi_wds_ledger_set "$cid" "remove" "$saved_gen" "$saved_gen" || return 1
                return 0 ;;
        esac
        return 1
    }
    if [ "${_QMI_FLOCKED_DEV:-}" = "$CTRL_DEV" ] || ! command -v flock >/dev/null 2>&1; then
        _release_cid_locked_body
        return $?
    fi
    lf=$(qmi_lock_file "$CTRL_DEV")
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
    (
        { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
        local _ql=0
        while ! flock -x -n 3 2>/dev/null; do
            _ql=$((_ql + 1))
            [ "$_ql" -ge 40 ] && exit 75
            usleep 200000 2>/dev/null || sleep 1
        done
        export _QMI_FLOCKED_DEV="$CTRL_DEV"
        _release_cid_locked_body
    ) 3>>"$lf"
    return $?
}

stop_qmi_family() {
    local fam="$1" _sc_rc=0
    [ -c "$CTRL_DEV" ] || return 0
    if [ "$fam" = "ipv4" ] || [ "$fam" = "4" ]; then
        if [ -n "$QMI_HANDLE4" ]; then
            _sc_rc=0
            native_qmi_stop_call "$QMI_CID4" "$QMI_HANDLE4" "${QMI_GEN4:-}" || _sc_rc=$?
            if [ "$_sc_rc" -eq 79 ]; then
                [ -n "$QMI_CID4" ] && { qmi_wds_ledger_set "$QMI_CID4" "remove" "${QMI_GEN4:-}" "${QMI_GEN4:-}" || return 1; }
                QMI_HANDLE4=""; QMI_CID4=""; QMI_GEN4=""
                return 0
            elif [ "$_sc_rc" -ne 0 ]; then
                return 1
            fi
            QMI_HANDLE4=""
        fi
        if [ -n "$QMI_CID4" ]; then
            native_qmi_release_cid "$QMI_CID4" "${QMI_GEN4:-}" || return 1
            QMI_CID4=""; QMI_GEN4=""
        fi
        return 0
    fi
    if [ -n "$QMI_HANDLE6" ]; then
        _sc_rc=0
        native_qmi_stop_call "$QMI_CID6" "$QMI_HANDLE6" "${QMI_GEN6:-}" || _sc_rc=$?
        if [ "$_sc_rc" -eq 79 ]; then
            [ -n "$QMI_CID6" ] && { qmi_wds_ledger_set "$QMI_CID6" "remove" "${QMI_GEN6:-}" "${QMI_GEN6:-}" || return 1; }
            QMI_HANDLE6=""; QMI_CID6=""; QMI_GEN6=""
            return 0
        elif [ "$_sc_rc" -ne 0 ]; then
            return 1
        fi
        QMI_HANDLE6=""
    fi
    if [ -n "$QMI_CID6" ]; then
        native_qmi_release_cid "$QMI_CID6" "${QMI_GEN6:-}" || return 1
        QMI_CID6=""; QMI_GEN6=""
    fi
    return 0
}

stop_qmi_sessions() {
    local _rc=0
    [ -c "$CTRL_DEV" ] || return 0
    if [ -n "$QMI_CID4" ] || [ -n "$QMI_HANDLE4" ]; then
        stop_qmi_family ipv4 || _rc=1
    fi
    if [ -n "$QMI_CID6" ] || [ -n "$QMI_HANDLE6" ]; then
        stop_qmi_family ipv6 || _rc=1
    fi
    return "$_rc"
}

qmap_detect_ep() {
    QMAP_EP_TYPE=""
    QMAP_EP_IFACE=""
    local _cs="" _par="" _ifn=""
    _cs=$(control_sysfs "$CTRL_DEV" 2>/dev/null || dd_to_sysfs "$CTRL_DEV" 2>/dev/null || true)
    _par=$(dd_physical_parent "${_cs:-$CTRL_DEV}" 2>/dev/null || true)
    if [ -n "$_par" ] && [ -r "$_par/idVendor" ]; then
        QMAP_EP_TYPE="2" # QMI_DATA_EP_TYPE_HSUSB
        _ifn=$(dd_port_ifnum "${_cs:-$CTRL_DEV}" 2>/dev/null || true)
        [ -n "$_ifn" ] && QMAP_EP_IFACE=$((0x$_ifn)) || QMAP_EP_IFACE="0"
    elif [ -n "$_par" ] && [ -r "$_par/vendor" ]; then
        QMAP_EP_TYPE="3" # QMI_DATA_EP_TYPE_PCIE
        QMAP_EP_IFACE="4"
    else
        return 1
    fi
    return 0
}

dd_sim_pin_slot_inhibited() {
    local _safe_if="" _cfg_d="${DOANDUY_UCI_CFG_DIR:-/etc/config}" _tmp_d="${WWAN_TMP_DIR:-/tmp}" _ck="" _node=""
    _safe_if=$(printf '%s' "${interface:-}" | tr -cd 'A-Za-z0-9_')
    if [ -n "$_safe_if" ]; then
        [ -f "${_cfg_d}/.duydoan5g_pin_inhibit_${_safe_if}" ] && return 0
        [ -f "${_tmp_d}/duydoan5g_pin_inhibit_${_safe_if}" ] && return 0
    fi
    for _node in "${slot:-}" "${AT_PORT:-}" "${CTRL_DEV:-}"; do
        [ -n "$_node" ] || continue
        if command -v dd_resolve_card_gen_sysfs >/dev/null 2>&1; then
            _ck=$(dd_resolve_card_gen_sysfs "$_node" 2>/dev/null || true)
            _ck="${_ck%%|*}"
        fi
        [ -n "$_ck" ] || { command -v dd_resolve_card_uid_sysfs >/dev/null 2>&1 && _ck=$(dd_resolve_card_uid_sysfs "$_node" 2>/dev/null || true); }
        if [ -n "$_ck" ] && command -v dd_sanitize_card_key >/dev/null 2>&1; then
            _ck=$(dd_sanitize_card_key "$_ck")
            [ -f "${_cfg_d}/.duydoan5g_pin_inhibit_card_${_ck}" ] && return 0
            [ -f "${_tmp_d}/duydoan5g_pin_inhibit_card_${_ck}" ] && return 0
        fi
    done
    return 1
}

qmap_setup_subif() {
    [ -n "${qmap_mux:-}" ] || return 0
    local _master="$IFNAME" _sub="" _own_f="${WWAN_RUN_DIR}/mux_owner_${interface}" _wda_fmt="" _wda_ul="" _wda_dl="" _gen="" _q_rc=0
    local _sys_r="${WWAN_SYSFS:-/sys}" _m_ifidx="" _m_devp="" _c_iflink="" _c_ifidx="" _c_devp=""
    QMAP_MASTER_IF="$_master"
    qmap_detect_ep || { logger -t duydoan5g "QMAP: cannot resolve endpoint type/iface for $CTRL_DEV"; return 1; }
    if [ -x /usr/bin/read_pcie_sms.lua ] && [ -c "$CTRL_DEV" ]; then
        _gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
        _wda_fmt=$(run_to 10 /usr/bin/read_pcie_sms.lua --wda-check "$CTRL_DEV" --expect-tgen "$_gen" 2>/dev/null || true)
        _wda_ul=$(printf '%s' "$_wda_fmt" | cut -d'|' -f2)
        _wda_dl=$(printf '%s' "$_wda_fmt" | cut -d'|' -f3)
        if [ "${_wda_dl:-0}" != "5" ] && [ "${_wda_dl:-0}" != "9" ]; then
            run_to 12 /usr/bin/read_pcie_sms.lua --wda-set-qmap "$CTRL_DEV" 5 5 --expect-tgen "$_gen" --qmi-owner "$interface" "$qmap_mux" "$$" "${MY_START_TICKS:-0}" >/dev/null 2>&1 || _q_rc=$?
            if [ "$_q_rc" -eq 76 ]; then
                logger -t duydoan5g "QMAP: refusing WDA renegotiation on $CTRL_DEV — another live mux session is active"
                return 1
            elif [ "$_q_rc" -ne 0 ]; then
                logger -t duydoan5g "QMAP: WDA_SET_DATA_FORMAT failed on $CTRL_DEV (rc=$_q_rc)"
                return 1
            fi
        fi
    fi
    if [ -w "${_sys_r}/class/net/${_master}/qmi/add_mux" ]; then
        QMAP_BACKEND="qmi_mux"
        if ! grep -qx "$qmap_mux" "${_sys_r}/class/net/${_master}/qmi/add_mux" 2>/dev/null; then
            printf '%s\n' "$qmap_mux" > "${_sys_r}/class/net/${_master}/qmi/add_mux" 2>/dev/null || return 1
        fi
        _m_ifidx=$(cat "${_sys_r}/class/net/${_master}/ifindex" 2>/dev/null || true)
        _m_devp=$(readlink -f "${_sys_r}/class/net/${_master}/device" 2>/dev/null || true)
        for _cand in "${_sys_r}"/class/net/qmimux*; do
            [ -e "$_cand" ] || continue
            [ "$(cat "$_cand/qmap/mux_id" 2>/dev/null || true)" = "$qmap_mux" ] || continue
            _c_iflink=$(cat "$_cand/iflink" 2>/dev/null || true)
            _c_ifidx=$(cat "$_cand/ifindex" 2>/dev/null || true)
            _c_devp=$(readlink -f "$_cand/device" 2>/dev/null || true)
            if [ -n "$_m_ifidx" ] && [ -n "$_c_iflink" ] && [ "$_c_iflink" != "$_c_ifidx" ]; then
                [ "$_c_iflink" = "$_m_ifidx" ] || continue
            elif [ -n "$_m_devp" ]; then
                [ "$_c_devp" = "$_m_devp" ] || continue
            else
                continue
            fi
            _sub="${_cand##*/}"
            break
        done
    else
        QMAP_BACKEND="rmnet"
        _sub=$(printf 'rmnet_%s' "$interface" | cut -c1-15)
        if ! [ -d "${_sys_r}/class/net/${_sub}" ]; then
            ip link add link "$_master" name "$_sub" type rmnet mux_id "$qmap_mux" 2>/dev/null || return 1
        fi
    fi
    [ -n "$_sub" ] && [ -d "${_sys_r}/class/net/${_sub}" ] || return 1
    QMAP_SUB_IF="$_sub"
    printf '%s|%s|%s|%s\n' "$interface" "$QMAP_BACKEND" "$_master" "$qmap_mux" > "$_own_f" 2>/dev/null || true
    ip link set dev "$_master" up 2>/dev/null || true
    ip link set dev "$_sub" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$_sub" up 2>/dev/null || true
    IFNAME="$_sub"
    logger -t duydoan5g "QMAP ready: backend=$QMAP_BACKEND master=$_master subif=$_sub mux_id=$qmap_mux ep=${QMAP_EP_TYPE}:${QMAP_EP_IFACE}"
    return 0
}

qmap_teardown_subif() {
    local _own_f="${WWAN_RUN_DIR}/mux_owner_${interface}" _o_if="" _o_be="" _o_m="" _o_id=""
    [ -r "$_own_f" ] || return 0
    IFS='|' read -r _o_if _o_be _o_m _o_id < "$_own_f" 2>/dev/null || true
    [ "$_o_if" = "$interface" ] || return 0
    if [ "$_o_be" = "rmnet" ] && [ -n "${QMAP_SUB_IF:-}" ]; then
        ip link del dev "$QMAP_SUB_IF" 2>/dev/null || true
    elif [ "$_o_be" = "qmi_mux" ] && [ -n "$_o_m" ] && [ -w "/sys/class/net/${_o_m}/qmi/del_mux" ] && [ -n "$_o_id" ]; then
        printf '%s\n' "$_o_id" > "/sys/class/net/${_o_m}/qmi/del_mux" 2>/dev/null || true
    fi
    rm -f "$_own_f" 2>/dev/null || true
    [ -n "$_o_m" ] && IFNAME="$_o_m"
    QMAP_SUB_IF=""
}

native_qmi_start() {
    local family="$1" cid="" cid_gen="" handle="" u_auth="" alloc_out="" _ws_rc=0 _ws_err=""
    QMI_START_CID=""
    QMI_START_HANDLE=""
    QMI_LAST_START_CER=""
    qmi_reconcile_pending_cids || return 1
    if [ -x /usr/bin/read_pcie_sms.lua ] && [ -c "$CTRL_DEV" ]; then
        alloc_out=$(run_to 5 /usr/bin/read_pcie_sms.lua --wds-alloc "$CTRL_DEV" --qmi-owner "$interface" "${qmap_mux:-0}" "$$" "${MY_START_TICKS:-0}" 2>/dev/null | tr -d '\r\n') || return 1
        cid="${alloc_out%%|*}"
        cid_gen="${alloc_out#*|}"
        case "$cid" in ''|*[!0-9]*) return 1 ;; esac
        [ -n "$cid_gen" ] || return 1
    else
        [ -n "${qmap_mux:-}" ] && { logger -t duydoan5g "QMAP requires read_pcie_sms.lua for WDS_BIND_MUX_DATA_PORT; refusing un-muxed uqmi fallback"; return 1; }
        cid_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
        qmi_wds_ledger_set "0" "alloc_pending" "$cid_gen" || return 1
        cid=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --get-client-id wds 2>/dev/null)
        case "$cid" in
            ''|*[!0-9]*)
                qmi_wds_ledger_set "0" "remove" || true
                return 1
                ;;
        esac
        qmi_wds_ledger_set "0" "remove" || true
        if ! qmi_wds_ledger_set "$cid" "active" "$cid_gen" "$cid_gen"; then
            _QMI_EXPECT_GEN="$cid_gen" qmi_run -s -d "$CTRL_DEV" -t 1500 --set-client-id "wds,$cid" --release-client-id wds >/dev/null 2>&1 || true
            return 1
        fi
    fi
    local _QMI_EXPECT_GEN="$cid_gen"
    if [ "$family" = "ipv4" ]; then QMI_CID4="$cid"; QMI_GEN4="$cid_gen"; QMI_HANDLE4=""; else QMI_CID6="$cid"; QMI_GEN6="$cid_gen"; QMI_HANDLE6=""; fi
    if [ -x /usr/bin/read_pcie_sms.lua ] && [ -c "$CTRL_DEV" ]; then
        _ws_err="${WWAN_TMP_DIR:-/tmp}/.wds_err_$$"
        if [ -n "${qmap_mux:-}" ]; then
            handle=$(run_to 14 /usr/bin/read_pcie_sms.lua --wds-start "$CTRL_DEV" "$cid" "$family" "$apn" "${user_pdp_index:-}" "${auth:-none}" "${username:-}" "${password:-}" --expect-tgen "$cid_gen" --mux-id "$qmap_mux" --ep-type "${QMAP_EP_TYPE:-2}" --ep-iface "${QMAP_EP_IFACE:-0}" 2>"$_ws_err" | tr -d '\r\n') || _ws_rc=$?
        else
            handle=$(run_to 12 /usr/bin/read_pcie_sms.lua --wds-start "$CTRL_DEV" "$cid" "$family" "$apn" "${user_pdp_index:-}" "${auth:-none}" "${username:-}" "${password:-}" --expect-tgen "$cid_gen" 2>"$_ws_err" | tr -d '\r\n') || _ws_rc=$?
        fi
        [ -r "$_ws_err" ] && QMI_LAST_START_CER=$(grep -oE 'WDS_VERBOSE_CER:[0-9]+:[0-9]+' "$_ws_err" 2>/dev/null | head -n 1 || true)
        rm -f "$_ws_err" 2>/dev/null || true
        if [ "$_ws_rc" -ne 0 ]; then
            [ "$_ws_rc" -eq 78 ] && logger -t duydoan5g "QMAP WDS_BIND_MUX_DATA_PORT failed for mux_id=$qmap_mux on cid=$cid; aborting cleanly without starting on master"
            stop_qmi_family "$family" || true
            return 1
        fi
        case "$handle" in
            ''|*[!0-9]*)
                stop_qmi_family "$family" || true
                return 1
                ;;
        esac
    else
        [ -n "${qmap_mux:-}" ] && { stop_qmi_family "$family" || true; return 1; }
        if ! qmi_run -s -d "$CTRL_DEV" -t 5000 --set-client-id "wds,$cid" --keep-client-id wds --set-ip-family "$family" >/dev/null 2>&1; then
            stop_qmi_family "$family" || true
            return 1
        fi
        set -- -s -d "$CTRL_DEV" -t 5000 --set-client-id "wds,$cid" --start-network
        [ -z "$user_pdp_index" ] || set -- "$@" --profile "$user_pdp_index"
        [ -z "$apn" ] || [ "$apn" = "__OMIT_APN__" ] || set -- "$@" --apn "$apn"
        if [ -n "$username" ] && [ -n "$password" ] && [ "$auth" != "none" ]; then
            case "$auth" in
                pap|chap|both) u_auth="$auth" ;;
                1) u_auth=pap ;;
                2) u_auth=chap ;;
                *) u_auth="both" ;;
            esac
            set -- "$@" --auth-type "$u_auth" --username "$username" --password "$password"
        fi
        handle=$(qmi_run "$@" --keep-client-id wds 2>/dev/null)
        case "$handle" in
            ''|*[!0-9]*)
                stop_qmi_family "$family" || true
                return 1
                ;;
        esac
    fi
    if [ "$family" = "ipv4" ]; then QMI_HANDLE4="$handle"; else QMI_HANDLE6="$handle"; fi
    QMI_START_CID="$cid"
    QMI_START_HANDLE="$handle"
    return 0
}

ensure_modem_radio_online() {
    local tmode="${1:-qmi}" is_qcom_fcc=0 rf_state="" op_mode="" woke=0 _fcc_rc=0
    [ -c "$CTRL_DEV" ] || return 0
    read_usb_ids_for_netdev >/dev/null 2>&1 || true
    [ -z "$USB_VID" ] && { read_pci_ids_for_netdev >/dev/null 2>&1 || true; }
    case "${USB_VID}:${USB_PID}|${PCI_VID:-}:${PCI_DID:-}|${NET_DRV}" in
        *413c:*|*0489:*|*05c6:*|*1199:*|*18d7:*|*2c7c:*|*1eac:*|*1bc7:*|*1e0e:*|*2dee:*|*1e2d:*|*17cb:*) is_qcom_fcc=1 ;;
        *2cb7:010*|*2cb7:011*|*1508:*) is_qcom_fcc=1 ;;
    esac
    if [ "$tmode" = "mbim" ]; then
        local _rf_out="" _rf_rc=0
        _rf_out=$(mbim_run_to 4 umbim -d "$CTRL_DEV" radio 2>/dev/null) || _rf_rc=$?
        if [ "$_rf_rc" -eq 124 ]; then
            MBIM_CTRL_STALLED=1
            return 0
        fi
        rf_state=$(printf '%s
' "$_rf_out" | sed -n 's/.*swradiostate: *//p')
        if [ "$rf_state" = "off" ]; then
            logger -t duydoan5g "Waking MBIM radio (swradiostate=off on $CTRL_DEV)"
            mbim_run_to 4 umbim -d "$CTRL_DEV" radio on >/dev/null 2>&1 || true
            woke=1
        fi
        if [ "$is_qcom_fcc" -eq 1 ] && [ "$MODE" != "mtk_pcie" ]; then
            if [ -x /usr/bin/read_pcie_sms.lua ]; then
                mbim_run_to 8 /usr/bin/read_pcie_sms.lua --fcc-unlock "$CTRL_DEV" mbim >/dev/null 2>&1 || _fcc_rc=$?
            else
                _fcc_rc=1
            fi
            rf_state=$(mbim_run_to 4 umbim -d "$CTRL_DEV" radio 2>/dev/null | sed -n 's/.*swradiostate: *//p')
            if [ "$rf_state" = "off" ] || [ "$_fcc_rc" -ne 0 ]; then
                op_mode=$(qmi_run -s -m -d "$CTRL_DEV" -t 2000 --get-device-operating-mode 2>/dev/null || true)
                case "$op_mode" in
                    *low_power*|*offline*)
                        logger -t duydoan5g "Unlocking FCC / waking MBIM QMUX ($op_mode -> online on $CTRL_DEV)"
                        qmi_run -s -m -d "$CTRL_DEV" -t 2500 --fcc-auth >/dev/null 2>&1 || true
                        qmi_run -s -m -d "$CTRL_DEV" -t 2500 --set-device-operating-mode online >/dev/null 2>&1 || true
                        mbim_run_to 4 umbim -d "$CTRL_DEV" radio on >/dev/null 2>&1 || true
                        woke=1
                        ;;
                esac
            fi
        fi
        if [ "$rf_state" = "off" ] && [ -c "$AT_PORT" ]; then
            safe_at_once "$AT_PORT" "AT+CFUN=1" >/dev/null 2>&1 || true
            woke=1
        fi
        [ "$woke" -eq 1 ] && sleep 2
        return 0
    fi
    op_mode=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --get-device-operating-mode 2>/dev/null || true)
    case "$op_mode" in
        '"online"'|"") return 0 ;;
        *)
            logger -t duydoan5g "Waking QMI radio ($op_mode -> online on $CTRL_DEV)"
            [ -x /usr/bin/read_pcie_sms.lua ] && run_to 8 /usr/bin/read_pcie_sms.lua --fcc-unlock "$CTRL_DEV" qmi >/dev/null 2>&1 || true
            qmi_run -s -d "$CTRL_DEV" -t 2500 --fcc-auth >/dev/null 2>&1 || true
            qmi_run -s -d "$CTRL_DEV" -t 2500 --set-device-operating-mode online >/dev/null 2>&1 || true
            [ -c "$AT_PORT" ] && safe_at_once "$AT_PORT" "AT+CFUN=1" >/dev/null 2>&1 || true
            sleep 2
            ;;
    esac
    return 0
}

check_qmi_pin() {
    [ -n "$pincode" ] || return 0
    local state="" status="" tries="" method=--verify-pin1 _pw=0
    while [ "$_pw" -lt 3 ]; do
        method=--verify-pin1
        state=$(qmi_run -s -d "$CTRL_DEV" -t 1500 --get-pin-status 2>/dev/null)
        status=$(printf '%s' "$state" | jsonfilter -e '@.pin1_status' 2>/dev/null)
        if [ -z "$status" ]; then
            state=$(qmi_run -s -d "$CTRL_DEV" -t 1500 --uim-get-sim-state 2>/dev/null)
            status=$(printf '%s' "$state" | jsonfilter -e '@.pin1_status' 2>/dev/null)
            method=--uim-verify-pin1
        fi
        [ -n "$status" ] && break
        _pw=$((_pw + 1))
        sleep 1
    done
    case "$status" in
        disabled|verified) return 0 ;;
        not_verified)
            local _safe_pin_if _pin_halt_cfg _pin_halt_run _qpin_sig _saved_qpin_sig
            _safe_pin_if=$(printf '%s' "$interface" | tr -cd 'A-Za-z0-9_')
            _pin_halt_cfg="/etc/config/.duydoan5g_pin_halt_${_safe_pin_if}"
            _pin_halt_run="/tmp/duydoan5g_pin_halt_${_safe_pin_if}"
            _qpin_sig=$(printf '%s|%s' "${MODEM_ICCID:-}" "$pincode" | sha256sum 2>/dev/null | awk '{print $1}')
            if [ -f "$_pin_halt_cfg" ]; then
                _saved_qpin_sig=$(cat "$_pin_halt_cfg" 2>/dev/null || true)
                if [ -n "$_qpin_sig" ] && [ -n "$_saved_qpin_sig" ] && [ "$_saved_qpin_sig" != "$_qpin_sig" ]; then
                    rm -f "$PIN_FLAG" "$_pin_halt_run" "$_pin_halt_cfg" 2>/dev/null || true
                fi
            fi
            if dd_sim_pin_slot_inhibited; then
                logger -t duydoan5g "QMI SIM PIN auto-unlock INHIBITED on $interface (SIM slot switched)"
                return 1
            fi
            [ ! -f "$PIN_FLAG" ] && [ ! -f "$_pin_halt_cfg" ] || return 1
            tries=$(printf '%s' "$state" | jsonfilter -e '@.pin1_verify_tries' 2>/dev/null)
            case "$tries" in ''|*[!0-9]*) return 1 ;; esac
            [ "$tries" -ge 2 ] || return 1
            touch "$PIN_FLAG" || return 1
            if qmi_run -s -d "$CTRL_DEV" -t 2500 "$method" "$pincode" >/dev/null 2>&1; then
                rm -f "$PIN_FLAG" "$_pin_halt_run" "$_pin_halt_cfg" 2>/dev/null || true
                return 0
            fi
            printf '%s\n' "${_qpin_sig:-halted}" > "$_pin_halt_run" 2>/dev/null || true
            printf '%s\n' "${_qpin_sig:-halted}" > "$_pin_halt_cfg" 2>/dev/null || true
            return 1
            ;;
        *) return 1 ;;
    esac
}

run_native_qmi() {
    if has_uncoordinated_stock_qmi_owner "$CTRL_DEV"; then
        logger -t duydoan5g "Refusing QMI session on $CTRL_DEV ($IFNAME): owned by an uncoordinated stock proto=qmi interface"
        return 1
    fi
    logger -t duydoan5g "Opening QMI session on $CTRL_DEV ($IFNAME)"
    # Retry cleanup of any previously failed WDS stop/release stage BEFORE allocating new WDS client IDs!
    if [ -n "$QMI_CID4" ] || [ -n "$QMI_HANDLE4" ] || [ -n "$QMI_CID6" ] || [ -n "$QMI_HANDLE6" ]; then
        stop_qmi_sessions || return 1
    fi
    detach_bridge_master
    local raw_ip="/sys/class/net/$IFNAME/qmi/raw_ip"
    if [ -f "$raw_ip" ] && [ "$(cat "$raw_ip")" != "Y" ]; then
        ip link set dev "$IFNAME" down || return 1
        printf 'Y\n' > "$raw_ip" || return 1
    fi
    qmi_run -s -d "$CTRL_DEV" -t 1000 --wda-set-data-format raw-ip >/dev/null 2>&1 || true
    ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$IFNAME" up || return 1
    ensure_modem_radio_online qmi
    check_qmi_pin || return 1
    if [ -n "${qmap_mux:-}" ]; then
        qmap_setup_subif || { logger -t duydoan5g "QMAP sub-interface setup failed on $IFNAME (mux=$qmap_mux)"; return 1; }
    fi
    if [ "$force_apn" = "1" ]; then
        local family="$pdptype"
        [ "$family" = "ip" ] && family=ipv4
        qmi_run -s -d "$CTRL_DEV" -t 2000 --modify-profile "3gpp,${user_pdp_index:-1}" \
            --apn "$apn" --pdp-type "$family" >/dev/null 2>&1 || return 1
    fi

    local session cid4="" cid6="" handle4="" handle6="" settings4="" settings6=""
    local v4="" v6="" m4="" m6="" gw4="" gw6="" dns=""
    local cand_cid="" cand_handle="" cand_v4="" cand_m4="" cand_gw4="" cand_dns4="" cand_v6="" cand_m6="" cand_gw6="" cand_dns6=""
    if [ "$pdptype" != "ipv6" ] && native_qmi_start ipv4; then
        cand_cid="$QMI_START_CID"; cand_handle="$QMI_START_HANDLE"
        settings4=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$cand_cid" --keep-client-id wds --get-current-settings 2>/dev/null)
        cand_v4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.ip' 2>/dev/null)
        cand_m4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.subnet' 2>/dev/null)
        cand_gw4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.gateway' 2>/dev/null)
        cand_dns4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.dns1' -e '@.ipv4.dns2' 2>/dev/null)
        if [ -n "$cand_v4" ]; then
            cid4="$cand_cid"; handle4="$cand_handle"; v4="$cand_v4"; m4="$cand_m4"; gw4="$cand_gw4"; dns="$cand_dns4"
        else
            stop_qmi_family ipv4 || true
        fi
    fi
    case "$pdptype" in
        ip|ipv4) ;;
        *)
            if native_qmi_start ipv6; then
                cand_cid="$QMI_START_CID"; cand_handle="$QMI_START_HANDLE"
                settings6=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$cand_cid" --keep-client-id wds --get-current-settings 2>/dev/null)
                cand_v6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.ip' 2>/dev/null)
                cand_m6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6["ip-prefix-length"]' 2>/dev/null)
                cand_gw6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.gateway' 2>/dev/null)
                cand_dns6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.dns1' -e '@.ipv6.dns2' 2>/dev/null)
                if [ -n "$cand_v6" ]; then
                    cid6="$cand_cid"; handle6="$cand_handle"; v6="$cand_v6"; m6="$cand_m6"; gw6="$cand_gw6"
                    dns="$dns $cand_dns6"
                else
                    stop_qmi_family ipv6 || true
                fi
            fi
            ;;
    esac
    if [ -z "$v4$v6" ]; then
        stop_qmi_sessions || true
        return 1
    fi

    if ! publish_netifd_up "$v4" "${m4:-255.255.255.252}" "$gw4" "$v6" "${m6:-64}" "$gw6" "$dns"; then
        v4=""; m4=""; gw4=""; v6=""; m6=""; gw6=""; dns=""
        stop_qmi_sessions || true
        return 1
    fi
    rm -f "$DIALING_FLAG"
    smart_record_golden_apn 2>/dev/null || true
    [ -z "$v4" ] && [ -n "$v6" ] && ensure_dynamic_dhcpv6
    logger -t duydoan5g "Connected via QMI. IPv4: $v4, IPv6: $v6"

    local failed_checks=0 healthy missing_v4_ticks=0 missing_v6_ticks=0 v6_retry_fails=0 want_v4=1 want_v6=1 v4_needs_stop=0 v6_needs_stop=0
    case "$pdptype" in
        ip|ipv4) want_v6=0 ;;
        ipv6)    want_v4=0 ;;
    esac
    # Initialize cleanup-pending flags from any WDS handles/CIDs retained after a timed-out startup stop/release!
    [ -z "$cid4" ] && { [ -n "$QMI_CID4" ] || [ -n "$QMI_HANDLE4" ]; } && v4_needs_stop=1
    [ -z "$cid6" ] && { [ -n "$QMI_CID6" ] || [ -n "$QMI_HANDLE6" ]; } && v6_needs_stop=1
    while [ "$STOP_REQ" = "0" ] && [ -c "$CTRL_DEV" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        # Retry cleanup of any orphaned WDS IPv4/IPv6 calls/CIDs BEFORE allocating replacement sessions!
        if [ "$v4_needs_stop" -eq 1 ] && { [ -n "$QMI_CID4" ] || [ -n "$QMI_HANDLE4" ]; }; then
            if stop_qmi_family ipv4; then
                cid4=""; handle4=""; v4=""; m4=""; gw4=""; v4_needs_stop=0
            fi
        fi
        if [ "$v6_needs_stop" -eq 1 ] && { [ -n "$QMI_CID6" ] || [ -n "$QMI_HANDLE6" ]; }; then
            if stop_qmi_family ipv6; then
                cid6=""; handle6=""; v6=""; m6=""; gw6=""; v6_needs_stop=0
            fi
        fi
        # Dual-stack IPv4 recovery: keep candidate IPv4 local until publish_netifd_up succeeds (NEVER leak stopped v4 into later IPv6 publish!)
        if [ "$want_v4" -eq 1 ] && [ "$v4_needs_stop" -eq 0 ] && [ -z "$cid4" ]; then
            missing_v4_ticks=$((missing_v4_ticks + 1))
            if [ "$missing_v4_ticks" -ge 3 ]; then
                missing_v4_ticks=0
                if native_qmi_start ipv4; then
                    cand_cid="$QMI_START_CID"; cand_handle="$QMI_START_HANDLE"
                    settings4=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$cand_cid" --keep-client-id wds --get-current-settings 2>/dev/null)
                    cand_v4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.ip' 2>/dev/null)
                    cand_m4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.subnet' 2>/dev/null)
                    cand_gw4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.gateway' 2>/dev/null)
                    cand_dns4=$(printf '%s' "$settings4" | jsonfilter -e '@.ipv4.dns1' -e '@.ipv4.dns2' 2>/dev/null)
                    if [ -n "$cand_v4" ] && publish_netifd_up "$cand_v4" "${cand_m4:-255.255.255.252}" "$cand_gw4" "$v6" "${m6:-64}" "$gw6" "$cand_dns4 $dns"; then
                        cid4="$cand_cid"; handle4="$cand_handle"; v4="$cand_v4"; m4="$cand_m4"; gw4="$cand_gw4"
                        dns="$cand_dns4 $dns"
                        logger -t duydoan5g "QMI recovered missing IPv4 ($v4) on $IFNAME while preserving IPv6"
                    else
                        [ -n "$cand_v4" ] && logger -t duydoan5g "QMI recovered IPv4 ($cand_v4) on $IFNAME but netifd publish failed — releasing IPv4 session cleanly without keeping stale v4"
                        cid4=""; handle4=""; v4=""; m4=""; gw4=""
                        if ! stop_qmi_family ipv4; then
                            logger -t duydoan5g "QMI IPv4 stop/release incomplete (cid=$QMI_CID4, handle=$QMI_HANDLE4) — retaining for retry cleanup"
                            v4_needs_stop=1
                        fi
                    fi
                elif [ -n "$QMI_CID4" ] || [ -n "$QMI_HANDLE4" ]; then
                    v4_needs_stop=1
                fi
            fi
        fi
        # Symmetric dual-stack IPv6 recovery: keep candidate IPv6 local until publish_netifd_up succeeds!
        if [ "$want_v6" -eq 1 ] && [ "$v6_needs_stop" -eq 0 ] && [ -z "$cid6" ]; then
            local v6_thresh=3
            [ "$v6_retry_fails" -ge 3 ] && v6_thresh=12
            missing_v6_ticks=$((missing_v6_ticks + 1))
            if [ "$missing_v6_ticks" -ge "$v6_thresh" ]; then
                missing_v6_ticks=0
                if native_qmi_start ipv6; then
                    cand_cid="$QMI_START_CID"; cand_handle="$QMI_START_HANDLE"
                    settings6=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$cand_cid" --keep-client-id wds --get-current-settings 2>/dev/null)
                    cand_v6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.ip' 2>/dev/null)
                    cand_m6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6["ip-prefix-length"]' 2>/dev/null)
                    cand_gw6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.gateway' 2>/dev/null)
                    cand_dns6=$(printf '%s' "$settings6" | jsonfilter -e '@.ipv6.dns1' -e '@.ipv6.dns2' 2>/dev/null)
                    if [ -n "$cand_v6" ] && publish_netifd_up "$v4" "${m4:-255.255.255.252}" "$gw4" "$cand_v6" "${cand_m6:-64}" "$cand_gw6" "$dns $cand_dns6"; then
                        cid6="$cand_cid"; handle6="$cand_handle"; v6="$cand_v6"; m6="$cand_m6"; gw6="$cand_gw6"
                        dns="$dns $cand_dns6"
                        v6_retry_fails=0
                        logger -t duydoan5g "QMI recovered missing IPv6 ($v6) on $IFNAME while preserving IPv4"
                    else
                        [ -z "$cand_v6" ] && v6_retry_fails=$((v6_retry_fails + 1))
                        [ -n "$cand_v6" ] && logger -t duydoan5g "QMI recovered IPv6 ($cand_v6) on $IFNAME but netifd publish failed — releasing IPv6 session cleanly"
                        cid6=""; handle6=""; v6=""; m6=""; gw6=""
                        if ! stop_qmi_family ipv6; then
                            v6_needs_stop=1
                        fi
                    fi
                else
                    v6_retry_fails=$((v6_retry_fails + 1))
                    [ -n "$QMI_CID6" ] || [ -n "$QMI_HANDLE6" ] && v6_needs_stop=1
                fi
            fi
        fi
        healthy=1
        deferred=0
        for session in "$cid4" "$cid6"; do
            [ -n "$session" ] || continue
            _qst_rc=0
            _qst_out=$(qmi_run -s -d "$CTRL_DEV" -t 2000 --set-client-id "wds,$session" --keep-client-id wds --get-data-status 2>/dev/null) || _qst_rc=$?
            # Add P1 #6: Distinguish endpoint flock contention (rc=75) as a deferred observation (NEVER count as bearer failure!)
            if [ "$_qst_rc" -eq 75 ]; then
                deferred=1
                continue
            fi
            if [ "$_qst_rc" -ne 0 ] || [ "$_qst_out" != '"connected"' ]; then
                healthy=0
            fi
        done
        if [ "$healthy" = 0 ]; then
            failed_checks=$((failed_checks + 1))
            if [ "$failed_checks" -ge 3 ]; then
                logger -t duydoan5g "QMI data session on $IFNAME failed three consecutive checks; reconnecting"
                break
            fi
        elif [ "$deferred" = 0 ]; then
            failed_checks=0
        else
            logger -t duydoan5g "QMI health check deferred on $IFNAME (endpoint lock busy, rc=75)"
        fi
        sleep 5
    done
    stop_qmi_sessions || true
    [ -n "${qmap_mux:-}" ] && qmap_teardown_subif || true
    if [ "$STOP_REQ" = "0" ]; then
        mark_last_ip_dropped 2>/dev/null || true
        proto_init_update "$IFNAME" 0
        proto_send_update "$interface"
    fi
    return 0
}

publish_umbim_config() {
    local mbimconfig="$1" cidr4 m4="" v4 gw4 dns cidr6="" v6="" m6="" gw6 v6_mtu=""
    cidr4=$(echo "$mbimconfig" | awk '/ipv4address:/{print $2; exit}')
    v4="${cidr4%/*}"
    [ "$v4" = "0.0.0.0" ] && v4=""
    if [ -n "$v4" ]; then
        m4="${cidr4#*/}"; [ "$m4" = "$cidr4" ] && m4=30
    fi
    gw4=$(echo "$mbimconfig" | awk '/ipv4gateway:/{print $2; exit}')
    [ "$gw4" = "0.0.0.0" ] && gw4=""
    dns=$(printf '%s\n' "$mbimconfig" | awk '/ipv[46]dnsserver:/{print $2}')
    cidr6=$(printf '%s\n' "$mbimconfig" | awk '/ipv6address:/{
        a=$2; split(a, p, "/"); low=tolower(p[1]);
        if (low != "" && low != "::" && low !~ /^fe[89ab]/ && low !~ /^ff/ && low !~ /^0:0:0:0:0:0:0:0$/) { print a; exit }
    }')
    if [ -n "$cidr6" ]; then
        v6="${cidr6%/*}"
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
    [ -z "$v4" ] && [ -n "$v6" ] && ensure_dynamic_dhcpv6
    return 0
}

mbim_setup_failed() {
    MBIM_LAST_FAIL_STAGE="$1"
    MBIM_LAST_FAIL_RC="${2:-failed}"
    [ "$STOP_REQ" = "0" ] && logger -t duydoan5g "iface=$interface device=$IFNAME MBIM stage=$1 result=${2:-failed}"
    return 1
}

# Add P2 #2: Route every MBIM timeout call through FD-closing run_to so detached BusyBox timeout monitors NEVER inherit FD 7/8!
mbim_run_to() {
    local _m_lf="" _m_w=0 _m_rc=0
    if [ -n "${CTRL_DEV:-}" ] && [ "${_QMI_FLOCKED_DEV:-}" != "$CTRL_DEV" ] && command -v flock >/dev/null 2>&1 && command -v qmi_lock_file >/dev/null 2>&1; then
        _m_lf=$(qmi_lock_file "$CTRL_DEV")
        mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
        (
            { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true
            while ! flock -x -n 3 2>/dev/null; do
                _m_w=$((_m_w + 1))
                [ "$_m_w" -ge 25 ] && exit 75
                usleep 200000 2>/dev/null || sleep 1
            done
            export _QMI_FLOCKED_DEV="$CTRL_DEV"
            if command -v run_to >/dev/null 2>&1; then
                run_to "$@"
                exit $?
            fi
            local secs="$1"
            shift
            ( { command exec 3>&-; } 2>/dev/null || true; timeout "$secs" "$@" )
            exit $?
        ) 3>>"$_m_lf" || _m_rc=$?
        return "$_m_rc"
    fi
    if command -v run_to >/dev/null 2>&1; then
        run_to "$@"
        return $?
    fi
    local secs="$1"
    shift
    ( { command exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; timeout "$secs" "$@" )
}

_usb_reauth_dir_trusted() {
    # Verify canonical absolute directory has non-replaceable ancestors:
    # depth 0 (target) & depth 1 (immediate parent) must be owned by 0 or _uid_ok and NOT group/world-writable;
    # higher ancestors (>=2, e.g. /tmp above /tmp/run) may also be sticky root-owned (0:1???);
    # OpenWrt overlayfs root '/' may be 0:777 once >= _min_sticky ancestors are verified AND root-owned.
    local _cur="$1" _uid_ok="$2" _min_sticky="${3:-2}" _depth=0 _st="" _u="" _m=""
    case "$_cur" in
        /*) ;;
        *) return 1 ;;
    esac
    case "$_cur" in
        *//*|*/.|*/..|*/./*|*/../*) return 1 ;;
    esac
    [ "$_cur" != "/" ] && case "$_cur" in */) return 1 ;; esac
    while :; do
        [ -d "$_cur" ] && [ ! -L "$_cur" ] || return 1
        _st=$(stat -c '%u:%a' "$_cur" 2>/dev/null || true)
        _u="${_st%%:*}"; _m="${_st#*:}"
        [ "$_u" = "0" ] || [ "$_u" = "$_uid_ok" ] || return 1
        if [ "$_cur" = "/" ] && [ "$_u" = "0" ] && [ "$_depth" -ge "$_min_sticky" ]; then
            case "$_m" in
                *[0145][0145]|1[0-7][0-7][0-7]|777) break ;;
                *) return 1 ;;
            esac
        fi
        case "$_m" in
            *[0145][0145]) ;;
            1[0-7][0-7][0-7]) [ "$_u" = "0" ] && [ "$_depth" -ge "$_min_sticky" ] || return 1 ;;
            *) return 1 ;;
        esac
        [ "$_cur" = "/" ] && break
        _cur="${_cur%/*}"
        [ -n "$_cur" ] || _cur="/"
        _depth=$((_depth + 1))
    done
    return 0
}

_mbim_retry_pending_usb_reauth() {
    local _ustate="${WWAN_USB_REAUTH_DIR:-/var/run/doanduy_usb_reauth}" _uf="" _has_any=0 _me_uid=""
    _me_uid=$(id -u 2>/dev/null || true)
    [ -n "$_me_uid" ] && [ -d "$_ustate" ] && [ ! -L "$_ustate" ] || return 0
    _ustate=$(readlink -f "$_ustate" 2>/dev/null || true)
    [ -n "$_ustate" ] && [ "$(stat -c '%u:%a' "$_ustate" 2>/dev/null || true)" = "${_me_uid}:700" ] || return 0
    _usb_reauth_dir_trusted "$_ustate" "$_me_uid" || return 0
    for _uf in "$_ustate"/doanduy_usb_reauth_*; do
        if [ -f "$_uf" ] || [ -L "$_uf" ]; then
            _has_any=1; break
        fi
    done
    [ "$_has_any" = "1" ] || return 0
    command -v flock >/dev/null 2>&1 || return 0
    # Pin state dir via cd -P + ancestor/mode verification BEFORE opening internal .lock; all lock & marker ops stay relative to '.'
    (
        cd -P "$_ustate" 2>/dev/null || exit 0
        _ustate_real=$(pwd -P 2>/dev/null || true)
        [ -n "$_ustate_real" ] && [ "$(stat -c '%u:%a' . 2>/dev/null || true)" = "${_me_uid}:700" ] || exit 0
        _usb_reauth_dir_trusted "$_ustate_real" "$_me_uid" || exit 0
        [ ! -L .lock ] && [ ! -p .lock ] || exit 0
        { command exec 5>>.lock; } 2>/dev/null || exit 0
        _uw=0
        while ! flock -x -n 5 2>/dev/null; do
            _uw=$((_uw + 1))
            [ "$_uw" -ge 5 ] && exit 0
            sleep 1
        done
        [ "$(stat -c '%u:%a' . 2>/dev/null || true)" = "${_me_uid}:700" ] || exit 0
        _cbid=$(_mbim_boot_id)
        [ -n "$_cbid" ] || exit 0
        for _uf in ./doanduy_usb_reauth_*; do
            if [ -L "$_uf" ]; then
                rm -f "$_uf" 2>/dev/null || true
                continue
            fi
            [ -f "$_uf" ] || continue
            # Bounded 3s SIGKILL-pgrp read in isolated child (closes fd 5) using O_RDWR (<>) + /proc/self/fd/6 regular-file & exact byte-size validation
            _mres=""
            _mres=$(
                { command exec 5>&-; } 2>/dev/null || true
                timeout -s KILL 3 sh -c '
                    _p="$1"; _d="$2"; _uid_me="$3"
                    if _pst=$(stat -c "%u:%a" "$_p" 2>/dev/null) && [ "$_pst" != "${_uid_me}:600" ]; then
                        printf "BAD\n"; exit 0
                    fi
                    if ! { command exec 6<>"$_p"; } 2>/dev/null; then
                        if _pst=$(stat -c "%u:%a" "$_p" 2>/dev/null) && [ "$_pst" != "${_uid_me}:600" ]; then
                            printf "BAD\n"; exit 0
                        fi
                        printf "ERR\n"; exit 0
                    fi
                    if ! _rl=$(readlink /proc/self/fd/6 2>/dev/null) || [ -z "$_rl" ]; then
                        printf "ERR\n"; exit 0
                    fi
                    case "$_rl" in
                        "${_d}/doanduy_usb_reauth_"*)
                            if ! _fmeta=$(LC_ALL=C stat -L -c "%F|%u:%a|%s" /proc/self/fd/6 2>/dev/null) || [ -z "$_fmeta" ]; then
                                printf "ERR\n"; exit 0
                            fi
                            case "$_fmeta" in
                                "regular file|${_uid_me}:600|"*) _fs="${_fmeta##*|}" ;;
                                "regular empty file|${_uid_me}:600|"*) printf "BAD\n"; exit 0 ;;
                                *) printf "BAD\n"; exit 0 ;;
                            esac
                            if IFS= read -r _line <&6 2>/dev/null; then
                                [ -n "$_fs" ] || { printf "ERR\n"; exit 0; }
                                _es=$(printf "%s\n" "$_line" | wc -c 2>/dev/null | tr -cd "0-9")
                                [ -n "$_es" ] || { printf "ERR\n"; exit 0; }
                                if [ "$_fs" != "$_es" ]; then
                                    printf "BAD\n"; exit 0
                                fi
                                printf "OK|%s\n" "$_line"; exit 0
                            elif _nl=$(wc -l < /proc/self/fd/6 2>/dev/null); then
                                _nl=$(printf "%s" "$_nl" | tr -cd "0-9")
                                if [ "$_nl" = "0" ]; then
                                    printf "BAD\n"; exit 0
                                fi
                            fi
                            printf "ERR\n"; exit 0
                            ;;
                        *) printf "BAD\n"; exit 0 ;;
                    esac
                ' _ "$_uf" "$_ustate_real" "$_me_uid" 2>/dev/null
            ) || _mres="ERR"
            case "$_mres" in
                BAD) rm -f "$_uf" 2>/dev/null || true; continue ;;
                OK\|*) _raw_line="${_mres#OK|}" ;;
                *) continue ;;
            esac
            case "$_raw_line" in
                *'|'*'|'*'|'*'|'*) rm -f "$_uf" 2>/dev/null || true; continue ;;
                *'|'*'|'*'|'*) ;;
                *) rm -f "$_uf" 2>/dev/null || true; continue ;;
            esac
            _ubid="${_raw_line%%|*}"; _rest="${_raw_line#*|}"
            _utries="${_rest%%|*}"; _rest="${_rest#*|}"
            _uid="${_rest%%|*}"; _upath="${_rest#*|}"
            # Require strict 4-field marker (boot_id|tries|dev:ino|path); reject empty/mismatched boot_id, extra pipe fields, octal/overflow tries, or legacy empty-inode markers
            if [ -z "$_ubid" ] || [ "$_ubid" != "$_cbid" ]; then
                rm -f "$_uf" 2>/dev/null || true
                continue
            fi
            case "$_utries" in
                0|1|2|3|4|5) ;;
                *) rm -f "$_uf" 2>/dev/null || true; continue ;;
            esac
            case "$_uid" in
                *[!0-9:]*|''|*:*:*) rm -f "$_uf" 2>/dev/null || true; continue ;;
                [0-9]*:[0-9]*) ;;
                *) rm -f "$_uf" 2>/dev/null || true; continue ;;
            esac
            # Strictly kernel sysfs /sys/devices/*/authorized ONLY (zero writable tmp allowlist!)
            case "$_upath" in
                *'|'*|*..*|'') rm -f "$_uf" 2>/dev/null || true; continue ;;
                /sys/devices/*/authorized) ;;
                *) rm -f "$_uf" 2>/dev/null || true; continue ;;
            esac
            if [ -L "$_upath" ]; then
                rm -f "$_uf" 2>/dev/null || true
                continue
            fi
            _s_rc=3
            _real_u=$(readlink -f "$_upath" 2>/dev/null || true)
            if [ -n "$_real_u" ] && [ -e "$_real_u" ]; then
                case "$_real_u" in
                    /sys/devices/*/authorized)
                        _udir="${_real_u%/authorized}"
                        # Pin opened sysfs authorized (fd 3) AND bConfigurationValue (fd 4) inside bounded 4s SIGKILL-pgrp timeout;
                        # Linux returns zero bytes when unconfigured and "<decimal>\n" (incl. "0\n") when configured.
                        # At saturated _tries=5, suppress 1->0 toggles and allow only bounded authorized=0 -> 1 restoration.
                        # Keep fd 5 (.lock) inherited by the write-capable worker so a D-state USB write cannot release .lock before exiting!
                        _s_rc=0
                        (
                            timeout -s KILL 4 sh -c '
                                _d="$1"; _want_id="$2"; _tries="$3"
                                cd -P "$_d" 2>/dev/null || exit 3
                                if _ast=$(LC_ALL=C stat -c "%F" authorized 2>/dev/null); then
                                    case "$_ast" in
                                        "regular file"|"regular empty file") ;;
                                        *) exit 2 ;;
                                    esac
                                else
                                    exit 3
                                fi
                                { command exec 3<>authorized; } 2>/dev/null || exit 1
                                if ! _fd_path=$(readlink /proc/self/fd/3 2>/dev/null) || [ -z "$_fd_path" ]; then
                                    exit 1
                                fi
                                case "$_fd_path" in
                                    /sys/devices/*/authorized) ;;
                                    *) exit 2 ;;
                                esac
                                if ! _f3m=$(LC_ALL=C stat -L -c "%F|%d:%i" /proc/self/fd/3 2>/dev/null) || [ -z "$_f3m" ]; then
                                    exit 1
                                fi
                                case "$_f3m" in
                                    "regular file|${_want_id}"|"regular empty file|${_want_id}") ;;
                                    *) exit 2 ;;
                                esac
                                _fd_dir="${_fd_path%/authorized}"
                                [ ! -L bConfigurationValue ] && [ -f bConfigurationValue ] || exit 1
                                { command exec 4<bConfigurationValue; } 2>/dev/null || exit 1
                                if ! _b4p=$(readlink /proc/self/fd/4 2>/dev/null) || [ "$_b4p" != "${_fd_dir}/bConfigurationValue" ]; then
                                    exit 1
                                fi
                                _b4m=$(LC_ALL=C stat -L -c "%F" /proc/self/fd/4 2>/dev/null || true)
                                case "$_b4m" in
                                    "regular file"|"regular empty file") ;;
                                    *) exit 1 ;;
                                esac
                                _nl_x=$(printf "\nX")
                                _cfg_state() {
                                    # Sentinel X preserves trailing newlines: "X" = confirmed 0-byte empty (2), "<digits>\nX" = active config incl. 0 (0), else malformed/err (1)
                                    _bcv_raw=$(cat /proc/self/fd/4 2>/dev/null && printf "X") || return 1
                                    case "$_bcv_raw" in
                                        X) return 2 ;;
                                        *"$_nl_x")
                                            _bcv="${_bcv_raw%"$_nl_x"}"
                                            case "$_bcv" in
                                                ""|*[!0-9]*) return 1 ;;
                                                *) return 0 ;;
                                            esac
                                            ;;
                                        *) return 1 ;;
                                    esac
                                }
                                if _cur_auth=$(cat /proc/self/fd/3 2>/dev/null); then
                                    if [ "$_cur_auth" = "1" ]; then
                                        [ "$_tries" -ge 5 ] && exit 2
                                        _cs=0; _cfg_state || _cs=$?
                                        if [ "$_cs" -eq 0 ]; then
                                            exit 2
                                        elif [ "$_cs" -eq 2 ]; then
                                            # Confirmed authorized=1 with 0-byte bConfigurationValue: reset 0->1 through pinned fd 3!
                                            logger -t duydoan5g "Recovering authorized-but-unconfigured USB modem: $_fd_path" 2>/dev/null || true
                                            if printf "0\n" > /proc/self/fd/3 2>/dev/null; then
                                                sleep 1
                                                if printf "1\n" > /proc/self/fd/3 2>/dev/null && _cfg_state; then
                                                    exit 0
                                                fi
                                            fi
                                        fi
                                        # Read error/malformed (_cs=1) or failed fallback: exit 1 to retain marker & retry without resetting healthy modem
                                    elif [ "$_cur_auth" = "0" ]; then
                                        logger -t duydoan5g "Recovering stranded USB modem authorization: $_fd_path" 2>/dev/null || true
                                        if printf "1\n" > /proc/self/fd/3 2>/dev/null; then
                                            if _cfg_state; then
                                                exit 0
                                            elif [ "$_tries" -ge 5 ]; then
                                                # Saturated rescue restored authorized=1; retire marker instead of looping on unconfigured
                                                exit 2
                                            fi
                                        fi
                                    fi
                                fi
                                exit 1
                            ' _ "$_udir" "$_uid" "$_utries" 2>/dev/null
                        ) || _s_rc=$?
                        ;;
                    *)
                        rm -f "$_uf" 2>/dev/null || true
                        continue
                        ;;
                esac
            fi
            if [ "$_s_rc" -eq 0 ]; then
                rm -f "$_uf" 2>/dev/null || true
                sleep 2
            elif [ "$_s_rc" -eq 2 ]; then
                rm -f "$_uf" 2>/dev/null || true
            elif [ "$_s_rc" -eq 3 ]; then
                _nt=$((_utries + 1))
                if [ "$_nt" -ge 5 ]; then
                    logger -t duydoan5g "USB re-authorization retry cap reached for absent $_upath; clearing marker"
                    rm -f "$_uf" 2>/dev/null || true
                else
                    _utmp=$(mktemp ./.dd_usb_ra.XXXXXX 2>/dev/null || true)
                    if [ -n "$_utmp" ] && [ -f "$_utmp" ] && [ ! -d "$_uf" ] && printf '%s|%s|%s|%s\n' "$_ubid" "$_nt" "$_uid" "$_upath" > "$_utmp" 2>/dev/null && mv -f "$_utmp" "$_uf" 2>/dev/null && [ ! -L "$_uf" ] && [ -f "$_uf" ]; then
                        :
                    else
                        rm -f "$_utmp" 2>/dev/null || true
                    fi
                fi
            else
                # Live device may still need authorized=0 restoration (e.g. worker timed out after writing 0 on tries=4):
                # saturate marker at 5 (suppresses further 1->0 toggles while preserving authorized=0 rescue!).
                _nt=$((_utries + 1))
                [ "$_nt" -gt 5 ] && _nt=5
                if [ "$_nt" != "$_utries" ]; then
                    _utmp=$(mktemp ./.dd_usb_ra.XXXXXX 2>/dev/null || true)
                    if [ -n "$_utmp" ] && [ -f "$_utmp" ] && [ ! -d "$_uf" ] && printf '%s|%s|%s|%s\n' "$_ubid" "$_nt" "$_uid" "$_upath" > "$_utmp" 2>/dev/null && mv -f "$_utmp" "$_uf" 2>/dev/null && [ ! -L "$_uf" ] && [ -f "$_uf" ]; then
                        :
                    else
                        rm -f "$_utmp" 2>/dev/null || true
                    fi
                fi
            fi
        done
        exit 0
    ) 2>/dev/null || true
    return 0
}

usb_soft_reset_ctrl() {
    local udev="" p="" real_dev="" _usafe="" _ustate="${WWAN_USB_REAUTH_DIR:-/var/run/doanduy_usb_reauth}" _uparent="" _ubase="" _ureauth_base="" _ubid="" _rc=1 _me_uid=""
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
    _me_uid=$(id -u 2>/dev/null || true)
    [ -n "$_me_uid" ] || return 1
    [ -n "$udev" ] && udev=$(readlink -f "$udev" 2>/dev/null || true)
    # Strictly kernel sysfs /sys/devices/*/authorized ONLY (zero writable tmp/test-root allowlist!)
    case "${udev}/authorized" in
        /sys/devices/*/authorized) ;;
        *) return 1 ;;
    esac
    [ ! -L "$udev/authorized" ] && [ -f "$udev/authorized" ] && [ -w "$udev/authorized" ] || return 1
    [ ! -L "$udev/bConfigurationValue" ] && [ -f "$udev/bConfigurationValue" ] || return 1
    if [ ! -e "$_ustate" ]; then
        _ubase=$(basename "$_ustate" 2>/dev/null || true)
        _uparent=$(readlink -f "$(dirname "$_ustate")" 2>/dev/null || true)
        case "$_ubase" in ''|.|..|*/*) return 1 ;; esac
        # Immediate parent must be non-group/world-writable (not even sticky /tmp!) before creating state dir
        _usb_reauth_dir_trusted "$_uparent" "$_me_uid" 1 || return 1
        case "$(stat -c '%a' "$_uparent" 2>/dev/null || true)" in *[0145][0145]) ;; *) return 1 ;; esac
        mkdir -m 0700 "${_uparent}/${_ubase}" 2>/dev/null || true
        _ustate="${_uparent}/${_ubase}"
    fi
    [ ! -L "$_ustate" ] && [ -d "$_ustate" ] || return 1
    _ustate=$(readlink -f "$_ustate" 2>/dev/null || true)
    [ -n "$_ustate" ] && [ "$(stat -c '%u:%a' "$_ustate" 2>/dev/null || true)" = "${_me_uid}:700" ] || return 1
    _usb_reauth_dir_trusted "$_ustate" "$_me_uid" || return 1
    command -v flock >/dev/null 2>&1 || return 1
    _usafe=$(printf '%s' "${udev##*/}" | tr -cd 'A-Za-z0-9._-')
    _ureauth_base="doanduy_usb_reauth_${_usafe:-usb}"
    _ubid=$(_mbim_boot_id)
    [ -n "$_ubid" ] || return 1
    local _pbf="${WD_POWER_BUDGET_FILE:-/etc/config/.duydoan_power_budget}" _pblk="${WD_LOCK_DIR:-${WWAN_LOCK_DIR:-/var/lock}}/doanduy_power_budget.lock" _pupg="${WD_POST_UPGRADE_FLAG:-/etc/config/.duydoan_post_upgrade}" _use_pbf=1
    if [ -n "${WWAN_USB_REAUTH_DIR:-}" ] && [ -z "${WD_POWER_BUDGET_FILE:-}" ]; then
        _use_pbf=0
    fi
    # Synchronous foreground subshell: shields SIGTERM/SIGHUP/SIGINT, pins kernel sysfs authorized (fd 3) & bConfigurationValue (fd 4) BEFORE flock,
    # pins verified 0700 state dir via cd -P BEFORE opening internal .lock (fd 5), and keeps all lock/marker ops strictly relative to '.'.
    (
        trap '' TERM HUP INT
        { command exec 4>&-; } 2>/dev/null || true
        { command exec 5>&-; } 2>/dev/null || true
        { command exec 6>&-; } 2>/dev/null || true
        { command exec 7>&-; } 2>/dev/null || true
        { command exec 8>&-; } 2>/dev/null || true
        { command exec 9>&-; } 2>/dev/null || true
        cd -P "$udev" 2>/dev/null || exit 1
        [ ! -L authorized ] && [ -f authorized ] || exit 1
        { command exec 3<>authorized; } 2>/dev/null || exit 1
        _f3m=$(LC_ALL=C stat -L -c '%F|%d:%i' /proc/self/fd/3 2>/dev/null || true)
        case "$_f3m" in
            "regular file|"*) _pre_id="${_f3m#regular file|}" ;;
            "regular empty file|"*) _pre_id="${_f3m#regular empty file|}" ;;
            *) exit 1 ;;
        esac
        [ -n "$_pre_id" ] || exit 1
        _fd_path=$(readlink /proc/self/fd/3 2>/dev/null || true)
        case "$_fd_path" in
            /sys/devices/*/authorized) ;;
            *) exit 1 ;;
        esac
        _fd_dir="${_fd_path%/authorized}"
        [ ! -L bConfigurationValue ] && [ -f bConfigurationValue ] || exit 1
        { command exec 4<bConfigurationValue; } 2>/dev/null || exit 1
        _b4p=$(readlink /proc/self/fd/4 2>/dev/null || true)
        [ "$_b4p" = "${_fd_dir}/bConfigurationValue" ] || exit 1
        _b4m=$(LC_ALL=C stat -L -c '%F' /proc/self/fd/4 2>/dev/null || true)
        case "$_b4m" in "regular file"|"regular empty file") ;; *) exit 1 ;; esac
        cd -P "$_ustate" 2>/dev/null || exit 1
        _ustate_real=$(pwd -P 2>/dev/null || true)
        [ -n "$_ustate_real" ] && [ "$(stat -c '%u:%a' . 2>/dev/null || true)" = "${_me_uid}:700" ] || exit 1
        _usb_reauth_dir_trusted "$_ustate_real" "$_me_uid" || exit 1
        [ ! -L .lock ] && [ ! -p .lock ] || exit 1
        { command exec 5>>.lock; } 2>/dev/null || exit 1
        flock -x -n 5 2>/dev/null || exit 1
        [ "$(stat -c '%u:%a' . 2>/dev/null || true)" = "${_me_uid}:700" ] || exit 1
        # Fail closed: require exact dev:ino match against USB_AUTH_ID captured by detect_endpoint() AND live sysfs endpoint ownership
        [ -n "${USB_AUTH_ID:-}" ] && [ "$_pre_id" = "$USB_AUTH_ID" ] || exit 1
        _live_ok=0
        if [ -n "${IFNAME:-}" ] && _live_if=$(readlink -f "/sys/class/net/${IFNAME}/device" 2>/dev/null); then
            case "${_live_if}/" in "${_fd_dir}/"*) _live_ok=1 ;; esac
        fi
        if [ "$_live_ok" = "0" ] && [ -n "${CTRL_DEV:-}" ] && _live_c=$(readlink -f "/sys/class/usbmisc/${CTRL_DEV##*/}/device" 2>/dev/null); then
            case "${_live_c}/" in "${_fd_dir}/"*) _live_ok=1 ;; esac
        fi
        [ "$_live_ok" = "1" ] || exit 1
        [ "$(stat -L -c '%d:%i' "${_fd_dir}/authorized" 2>/dev/null || true)" = "$_pre_id" ] || exit 1
        [ ! -d "./$_ureauth_base" ] || exit 1
        # Enforce shared /etc/config/.duydoan_power_budget cooldown (900s, max 2/hr) ONLY after all preflight checks pass!
        if [ "$_use_pbf" -eq 1 ]; then
            _pb_now=$(awk '{print int($1)}' "${DOANDUY_PROC_UPTIME:-/proc/uptime}" 2>/dev/null || echo 0)
            case "$_pb_now" in ''|*[!0-9]*) _pb_now=0 ;; esac
            if { [ -n "${WD_POST_UPGRADE_FLAG:-}" ] || [ -z "${WWAN_USB_REAUTH_DIR:-}" ]; } && [ -r "$_pupg" ]; then
                _ul=""; read -r _ul < "$_pupg" 2>/dev/null || _ul=""
                _ub="${_ul%%|*}"; _ut="${_ul#*|}"
                case "$_ut" in ''|*[!0-9]*) _ut=0 ;; esac
                if [ "$_ub" = "$_ubid" ] && [ $((_pb_now - _ut)) -lt 180 ] 2>/dev/null; then
                    logger -t duydoan5g "USB soft-reset blocked by post-upgrade latch on ${interface:-wwan}"
                    exit 1
                fi
            fi
            _pbf_dir=$(dirname "$_pbf" 2>/dev/null || echo /etc/config)
            _pblk_dir=$(dirname "$_pblk" 2>/dev/null || echo /var/lock)
            if [ -r "$_pbf" ] || [ -n "${WD_POWER_BUDGET_FILE:-}" ] || [ "$_me_uid" = "0" ] || [ -w "$_pbf_dir" ]; then
                [ -d "$_pbf_dir" ] || mkdir -p "$_pbf_dir" 2>/dev/null || true
                [ -d "$_pblk_dir" ] || mkdir -p "$_pblk_dir" 2>/dev/null || true
                _pb_rc=0
                (
                    if [ -w "$_pblk_dir" ] || { [ -f "$_pblk" ] && [ -w "$_pblk" ]; }; then
                        if { command exec 6>>"$_pblk"; } 2>/dev/null; then
                            _pwi=0
                            while ! flock -x -n 6 2>/dev/null; do
                                _pwi=$((_pwi + 1))
                                [ "$_pwi" -ge 50 ] && exit 1
                                usleep 100000 2>/dev/null || sleep 1
                            done
                        fi
                    fi
                    _bl=""; _lu=0; _bc=0; _bi=""
                    if [ -r "$_pbf" ]; then
                        read -r _bl < "$_pbf" 2>/dev/null || _bl=""
                        case "$_bl" in
                            *"|"*)
                                _lu="${_bl%%|*}"; _br="${_bl#*|}"
                                case "$_br" in *"|"*) _bc="${_br%%|*}"; _bi="${_br#*|}" ;; *) _bc="$_br" ;; esac
                                ;;
                        esac
                        case "$_lu" in ''|*[!0-9]*) _lu=0 ;; esac
                        case "$_bc" in ''|*[!0-9]*) _bc=0 ;; esac
                        if [ -n "$_bi" ] && [ "$_bi" != "$_ubid" ]; then
                            if [ "$_lu" -gt 0 ] && [ "$_lu" -lt 120 ] && [ "$_pb_now" -lt 120 ]; then
                                [ "$_bc" -ge 2 ] && exit 2
                            else
                                _bc=0
                            fi
                        elif [ "$_lu" -le "$_pb_now" ] && [ "$_lu" -gt 0 ]; then
                            [ $((_pb_now - _lu)) -lt 900 ] && exit 2
                            if [ $((_pb_now - _lu)) -ge 3600 ]; then
                                _bc=0
                            elif [ "$_bc" -ge 2 ]; then
                                exit 2
                            fi
                        else
                            _bc=0
                        fi
                    fi
                    if [ -n "${WD_POWER_BUDGET_FILE:-}" ] || [ "$_me_uid" = "0" ] || [ -w "$_pbf_dir" ] || { [ -f "$_pbf" ] && [ -w "$_pbf" ]; }; then
                        _bc=$((_bc + 1))
                        _ptmp="${_pbf}.dialer.tmp.$$"
                        rm -f "$_ptmp" 2>/dev/null || true
                        if ! { [ ! -L "$_ptmp" ] && [ ! -L "$_pbf" ] && ( umask 077; set -C; printf '%s|%s|%s\n' "$_pb_now" "$_bc" "$_ubid" > "$_ptmp" ) 2>/dev/null && mv -f "$_ptmp" "$_pbf" 2>/dev/null; }; then
                            rm -f "$_ptmp" 2>/dev/null || true
                            exit 1
                        fi
                    fi
                    exit 0
                ) || _pb_rc=$?
                if [ "$_pb_rc" -ne 0 ]; then
                    logger -t duydoan5g "USB soft-reset deferred by shared power budget (900s cooldown / max 2/hr) on ${interface:-wwan}"
                    exit 1
                fi
            fi
        fi
        _utmp=$(mktemp ./.dd_usb_ra.XXXXXX 2>/dev/null || true)
        if [ -n "$_utmp" ] && [ -f "$_utmp" ] && printf '%s|0|%s|%s\n' "$_ubid" "$_pre_id" "$_fd_path" > "$_utmp" 2>/dev/null && mv -f "$_utmp" "./$_ureauth_base" 2>/dev/null && [ ! -L "./$_ureauth_base" ] && [ -f "./$_ureauth_base" ]; then
            logger -t duydoan5g "USB MBIM stalled; toggling $_fd_path for fast recovery"
            # Run post-marker USB I/O in a bounded worker inheriting fd 3/4/5 (and SIGTERM=SIG_IGN);
            # keeps marker & .lock on kernel stall/timeout so recovery can resume once the worker exits.
            _io_rc=0
            timeout -s KILL 6 sh -c '
                trap "" TERM HUP INT
                if printf "0\n" > /proc/self/fd/3 2>/dev/null; then
                    sleep 1
                    if printf "1\n" > /proc/self/fd/3 2>/dev/null; then
                        _nl_x=$(printf "\nX")
                        if _bcv_raw=$(cat /proc/self/fd/4 2>/dev/null && printf "X"); then
                            case "$_bcv_raw" in
                                *"$_nl_x")
                                    _bcv="${_bcv_raw%"$_nl_x"}"
                                    case "$_bcv" in
                                        ""|*[!0-9]*) ;;
                                        *) exit 0 ;;
                                    esac
                                    ;;
                            esac
                        fi
                    fi
                    exit 1
                fi
                exit 2
            ' 2>/dev/null || _io_rc=$?
            if [ "$_io_rc" -eq 0 ]; then
                rm -f "./$_ureauth_base" 2>/dev/null || true
                exit 0
            elif [ "$_io_rc" -eq 2 ]; then
                rm -f "./$_ureauth_base" 2>/dev/null || true
            fi
        else
            rm -f "$_utmp" 2>/dev/null || true
        fi
        exit 1
    ) && _rc=0
    [ "$_rc" -eq 0 ] || return 1
    sleep 2
    return 0
}

dialer_sms_renew_busy() {
    local rlock="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_renew.lock"
    local rgrace="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_renew.grace_until"
    if [ -r "$rgrace" ]; then
        local _gu _ne
        _gu=$(tr -cd '0-9' < "$rgrace" 2>/dev/null)
        _ne=$(date +%s 2>/dev/null || echo 0)
        [ -n "$_gu" ] && [ "$_gu" -gt "$_ne" ] 2>/dev/null && return 0
    fi
    if [ -e "$rlock" ] && command -v flock >/dev/null 2>&1; then
        ! ( { command exec 7>&- 8>&-; } 2>/dev/null || true; flock -s -n 4 2>/dev/null ) 4>>"$rlock" && return 0
    fi
    return 1
}

recover_stalled_mbim_caps() {
    local caps_streak="${1:-0}"
    [ "$STOP_REQ" = "0" ] && [ "$MBIM_LAST_FAIL_STAGE" = "caps" ] || return 1
    dialer_sms_renew_busy && { logger -t duydoan5g "SMS renewal active — deferring MBIM reset on $IFNAME"; return 1; }
    local rlock="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_renew.lock"
    local _rc=1 _locked=0 stamp="" now="" last="" reset_cmd="AT+CFUN=1,1"
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
    if command -v flock >/dev/null 2>&1; then
        if { command exec 4>>"$rlock"; } 2>/dev/null; then
            _locked=1
            if ! flock -s -n 4 2>/dev/null; then
                { command exec 4>&-; } 2>/dev/null || true
                return 75
            fi
        fi
    fi
    now=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)
    printf '%s\n' "$now" > "/tmp/duydoan5g_caps_recovering_${interface}" 2>/dev/null || true
    if [ "$caps_streak" -eq 1 ]; then
        if [ -c "$CTRL_DEV" ]; then
            _rc=0
            mbim_run_to 2 umbim -d "$CTRL_DEV" disconnect >/dev/null 2>&1 || _rc=$?
            if [ "$_rc" -ne 0 ]; then
                usb_soft_reset_ctrl >/dev/null 2>&1 && _rc=0
            else
                sleep 1
            fi
        else
            _rc=1
        fi
    elif [ "$caps_streak" -eq 2 ] && usb_soft_reset_ctrl; then
        _rc=0
    else
        stamp="/tmp/duydoan5g_caps_reset_${interface}"
        last=$(cat "$stamp" 2>/dev/null || echo "")
        case "$last" in ""|*[!0-9]*) last="" ;; esac
        if [ -n "$last" ] && [ $((now - last)) -lt 180 ]; then
            usb_soft_reset_ctrl >/dev/null 2>&1 || true
            _rc=1
        else
            [ -c "$AT_PORT" ] || find_working_at_port >/dev/null 2>&1 || true
            if [ -c "$AT_PORT" ]; then
                detect_modem_profile >/dev/null 2>&1 || true
                [ "$MODEM_VENDOR" = "sierra" ] && reset_cmd="AT!RESET"
                logger -t duydoan5g "MBIM stalled at caps (${MBIM_LAST_FAIL_RC:-timeout}); resetting baseband via $AT_PORT ($reset_cmd)"
                local _at_rc=0
                safe_at_once "$AT_PORT" "$reset_cmd" >/dev/null 2>&1 || _at_rc=$?
                if [ "$_at_rc" -eq 0 ]; then
                    printf '%s\n' "$now" > "$stamp" 2>/dev/null || true
                    rm -f "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || true
                    sleep 15
                    _rc=0
                else
                    _rc="$_at_rc"
                fi
            else
                usb_soft_reset_ctrl >/dev/null 2>&1 || true
                _rc=1
            fi
        fi
    fi
    [ "$_locked" = "1" ] && { command exec 4>&-; } 2>/dev/null || true
    return "$_rc"
}

mbim_session_file() {
    local base="${1##*/}"
    printf '%s/doanduy_mbim_session_%s.dat' "${WWAN_TMP_DIR:-/tmp}" "$(printf '%s' "$base" | tr -cd 'A-Za-z0-9._-')"
}

_mbim_boot_id() {
    if command -v dialer_boot_id >/dev/null 2>&1; then
        dialer_boot_id
    elif [ -r /proc/sys/kernel/random/boot_id ]; then
        tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || true
    fi
}

_mbim_write_synced() {
    local dst="$1" content="$2" dir="" tmp=""
    if command -v dialer_write_synced >/dev/null 2>&1; then
        dialer_write_synced "$dst" "$content"
        return $?
    fi
    dir=$(dirname "$dst")
    mkdir -p "$dir" 2>/dev/null || return 1
    if command -v mktemp >/dev/null 2>&1; then
        tmp=$(mktemp "${dir}/.${dst##*/}.tmp.XXXXXX" 2>/dev/null) || return 1
    else
        tmp="${dir}/.${dst##*/}.tmp.$$"
        [ ! -L "$tmp" ] || return 1
        if ! ( set -C; : > "$tmp" ) 2>/dev/null; then
            return 1
        fi
    fi
    if [ -L "$tmp" ] || [ ! -f "$tmp" ]; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    if ! printf '%s' "$content" > "$tmp" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    mv -f "$tmp" "$dst" 2>/dev/null || { rm -f "$tmp" 2>/dev/null || true; return 1; }
    return 0
}

mbim_persist_session() {
    local st="$1" tid="$2" explicit_gen="${3:-${MBIM_SESSION_GEN:-}}" sf="" gen=""
    [ -n "${CTRL_DEV:-}" ] && [ -n "$tid" ] || return 0
    gen="${explicit_gen:-$(dialer_qmi_gen_tag "$CTRL_DEV")}"
    [ -n "$gen" ] || return 1
    sf=$(mbim_session_file "$CTRL_DEV")
    _mbim_write_synced "$sf" "${st}|${tid}|${CTRL_DEV}|$(_mbim_boot_id)|${gen}
"
}

mbim_tx_file() {
    local base="${1##*/}"
    printf '%s/doanduy_mbim_tx_%s.dat' "${WWAN_TMP_DIR:-/tmp}" "$(printf '%s' "$base" | tr -cd 'A-Za-z0-9._-')"
}

mbim_next_close_tid() {
    local min_tid="${1:-2}" tf="" cur=0 nxt=0
    case "$min_tid" in ''|*[!0-9]*) min_tid=2 ;; esac
    tf=$(mbim_tx_file "$CTRL_DEV")
    if [ -r "$tf" ]; then
        cur=$(tr -cd '0-9' < "$tf" 2>/dev/null || echo 0)
        case "$cur" in ''|*[!0-9]*) cur=0 ;; esac
    fi
    nxt=$(( cur + 2 ))
    [ "$nxt" -lt $(( min_tid + 100 )) ] && nxt=$(( min_tid + 100 ))
    [ "$nxt" -gt 2000000000 ] && nxt=$(( min_tid + 100 ))
    _mbim_write_synced "$tf" "${nxt}
" || return 1
    printf '%s' "$nxt"
}

_mbim_tag_is_strong() {
    local _t="${1:-}"
    case "$_t" in
        ''|*'
'*) return 1 ;;
    esac
    printf '%s\n' "$_t" | grep -qE '^v3:b=[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12};s=/sys/[^;|[:space:]]+;h=(usb:[0-9]+-[0-9]+(\.[0-9]+)*:[0-9a-fA-F]{4}:[0-9a-fA-F]{4}:([A-Za-z0-9._-]|%[0-9A-F]{2})*:[0-9]+:[0-9]+|pci:[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9a-fA-F]:0x[0-9a-fA-F]{4}:0x[0-9a-fA-F]{4});r=[0-9]+;i=[0-9]+;c=[0-9]+$'
}

_mbim_tag_is_legacy_v2_strong() {
    local _t="${1:-}"
    case "$_t" in
        ''|*'
'*) return 1 ;;
    esac
    printf '%s\n' "$_t" | grep -qE '^v2:b=[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12};s=/sys/[^;|[:space:]]+;h=(usb:[0-9]+-[0-9]+(\.[0-9]+)*:[0-9a-fA-F]{4}:[0-9a-fA-F]{4}:[^;|[:space:]]*:[0-9]+:[0-9]+|pci:[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9a-fA-F]:0x[0-9a-fA-F]{4}:0x[0-9a-fA-F]{4});r=[0-9]+;i=[0-9]+;c=[0-9]+$'
}

_mbim_tag_is_recognized_weak() {
    local _t="${1:-}"
    case "$_t" in
        ''|*'
'*) return 1 ;;
    esac
    _mbim_tag_is_legacy_v2_strong "$_t" && return 0
    printf '%s\n' "$_t" | grep -qE '^v2:(weak:)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}:[A-Za-z0-9._:/-]+$'
}

_mbim_extract_boot_id() {
    local _t="${1:-}" _b=""
    case "$_t" in
        ''|*'
'*) return 0 ;;
    esac
    if _mbim_tag_is_strong "$_t"; then
        _b="${_t#v3:b=}"; _b="${_b%%;*}"
    elif _mbim_tag_is_legacy_v2_strong "$_t"; then
        _b="${_t#v2:b=}"; _b="${_b%%;*}"
    elif _mbim_tag_is_recognized_weak "$_t"; then
        case "$_t" in
            v2:weak:*) _b="${_t#v2:weak:}"; _b="${_b%%:*}" ;;
            v2:*) _b="${_t#v2:}"; _b="${_b%%:*}" ;;
        esac
    fi
    [ -n "$_b" ] && printf '%s' "$_b"
}

_mbim_gen_matches_strong() {
    local _g="${1:-}" _c="${2:-}" _gb="" _cb="" _v2s="" _v3s="" _n2="" _n3=""
    [ -n "$_g" ] && [ -n "$_c" ] || return 2
    if _mbim_tag_is_strong "$_g" && _mbim_tag_is_strong "$_c"; then
        [ "$_g" = "$_c" ] && return 0 || return 1
    fi
    if { _mbim_tag_is_legacy_v2_strong "$_g" && _mbim_tag_is_strong "$_c"; } || { _mbim_tag_is_strong "$_g" && _mbim_tag_is_legacy_v2_strong "$_c"; }; then
        _gb=$(_mbim_extract_boot_id "$_g")
        _cb=$(_mbim_extract_boot_id "$_c")
        if [ -n "$_gb" ] && [ -n "$_cb" ] && [ "$_gb" != "0" ] && [ "$_cb" != "0" ] && [ "$_gb" != "$_cb" ]; then
            return 1
        fi
        if _mbim_tag_is_legacy_v2_strong "$_g"; then
            _v2s="$_g"; _v3s="$_c"
        else
            _v2s="$_c"; _v3s="$_g"
        fi
        case "$_v2s|$_v3s" in
            *';h=pci:'*) [ "${_v3s#v3:}" = "${_v2s#v2:}" ] && return 0 || return 1 ;;
        esac
        case "$_v3s" in
            *%*)
                _n2=$(_mbim_v2_v3_nonserial_sig "$_v2s")
                _n3=$(_mbim_v2_v3_nonserial_sig "$_v3s")
                [ -n "$_n2" ] && [ "$_n2" = "$_n3" ] && return 2 || return 1
                ;;
            *) [ "${_v3s#v3:}" = "${_v2s#v2:}" ] && return 0 || return 1 ;;
        esac
    fi
    _gb=$(_mbim_extract_boot_id "$_g")
    _cb=$(_mbim_extract_boot_id "$_c")
    if [ -n "$_gb" ] && [ -n "$_cb" ] && [ "$_gb" != "0" ] && [ "$_cb" != "0" ] && [ "$_gb" != "$_cb" ]; then
        return 1
    fi
    return 2
}

_mbim_disconnect_once() {
    local close_tid="$1" expect_gen="${2:-}" _mc_rc=0 _qlock="" _lran=""
    [ -n "$close_tid" ] && [ -n "${CTRL_DEV:-}" ] && [ -n "$expect_gen" ] || return 1
    [ -e "$CTRL_DEV" ] || return 76
    command -v flock >/dev/null 2>&1 || return 75
    _qlock=$(qmi_lock_file "$CTRL_DEV")
    mkdir -p "$(dirname "$_qlock")" 2>/dev/null || return 75
    ( : >> "$_qlock" ) 2>/dev/null || return 75
    _lran=$(mktemp "${WWAN_TMP_DIR:-/tmp}/.dd_mbim_lk.XXXXXX" 2>/dev/null || true)
    [ -n "$_lran" ] && [ -f "$_lran" ] || return 75
    (
        local _w=0 _cur_g="" _mgo_rc=0
        while ! flock -x -n 6 2>/dev/null; do
            _w=$((_w + 1))
            [ "$_w" -ge 30 ] && exit 75
            usleep 200000 2>/dev/null || sleep 1
        done
        printf '1' > "$_lran" 2>/dev/null || exit 75
        export _QMI_FLOCKED_DEV="$CTRL_DEV"
        [ -e "$CTRL_DEV" ] || exit 76
        if [ -x /usr/bin/read_pcie_sms.lua ] && [ -c "$CTRL_DEV" ]; then
            mbim_run_to 6 /usr/bin/read_pcie_sms.lua --mbim-close "$CTRL_DEV" "$close_tid" "$expect_gen" >/dev/null 2>&1
            exit $?
        fi
        _cur_g=$(dialer_qmi_gen_tag "$CTRL_DEV")
        _mbim_gen_matches_strong "$expect_gen" "$_cur_g" || _mgo_rc=$?
        if [ "$_mgo_rc" -eq 1 ]; then
            exit 79
        elif [ "$_mgo_rc" -ne 0 ]; then
            exit 76
        fi
        mbim_run_to 6 umbim -t "$close_tid" -d "$CTRL_DEV" disconnect >/dev/null 2>&1
    ) 6>>"$_qlock" || _mc_rc=$?
    if [ ! -s "$_lran" ]; then
        rm -f "$_lran" 2>/dev/null || true
        return 75
    fi
    rm -f "$_lran" 2>/dev/null || true
    return "$_mc_rc"
}

_mbim_retry_pending_pci_rescan() {
    local _rf="" _rbid="" _rbdf="" _rpic="" _rtry=0 _cbid="" _cic="" _did_scan=0 _has_any=0 _rtmp=""
    for _rf in "${WWAN_TMP_DIR:-/tmp}"/doanduy_mbim_pci_rescan_*; do
        [ -f "$_rf" ] && { _has_any=1; break; }
    done
    [ "$_has_any" = "1" ] || return 0
    mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || return 0
    command -v flock >/dev/null 2>&1 || return 0
    if ! { command exec 5>>"${WWAN_LOCK_DIR:-/var/lock}/doanduy_pci_rescan.lock"; } 2>/dev/null; then
        return 0
    fi
    if ! flock -x -n 5 2>/dev/null; then
        { command exec 5>&-; } 2>/dev/null || true
        return 0
    fi
    _cbid=$(_mbim_boot_id)
    for _rf in "${WWAN_TMP_DIR:-/tmp}"/doanduy_mbim_pci_rescan_*; do
        [ -f "$_rf" ] || continue
        IFS='|' read -r _rbid _rbdf _rpic _rtry < "$_rf" 2>/dev/null || { _rbid=""; _rbdf=""; _rpic=""; _rtry=0; }
        _rtry=$(printf '%s' "${_rtry:-0}" | tr -cd '0-9')
        [ -n "$_rtry" ] || _rtry=0
        if [ -n "$_rbid" ] && [ -n "$_cbid" ] && [ "$_rbid" != "$_cbid" ]; then
            rm -f "$_rf" 2>/dev/null || true
            continue
        fi
        case "$_rbdf" in
            [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F].[0-9a-fA-F]) ;;
            *) rm -f "$_rf" 2>/dev/null || true; continue ;;
        esac
        if [ -d "/sys/bus/pci/devices/${_rbdf}" ]; then
            _cic=$(stat -c '%i:%Z' "/sys/bus/pci/devices/${_rbdf}" 2>/dev/null || true)
            if [ -n "$_cic" ] && [ -n "$_rpic" ] && [ "$_cic" != "$_rpic" ]; then
                rm -f "$_rf" 2>/dev/null || true
            fi
            continue
        fi
        if [ "$_rtry" -ge 5 ]; then
            rm -f "$_rf" 2>/dev/null || true
            continue
        fi
        if [ "$_did_scan" = "0" ] && [ -w /sys/bus/pci/rescan ]; then
            if printf '1\n' > /sys/bus/pci/rescan 2>/dev/null; then
                _did_scan=1
                _rtry=$((_rtry + 1))
                sleep 2
            fi
        fi
        if [ -d "/sys/bus/pci/devices/${_rbdf}" ]; then
            _cic=$(stat -c '%i:%Z' "/sys/bus/pci/devices/${_rbdf}" 2>/dev/null || true)
            if [ -n "$_cic" ] && [ -n "$_rpic" ] && [ "$_cic" != "$_rpic" ]; then
                rm -f "$_rf" 2>/dev/null || true
                continue
            fi
        fi
        if [ "$_rtry" -ge 5 ]; then
            rm -f "$_rf" 2>/dev/null || true
        else
            _rtmp=$(mktemp "${WWAN_TMP_DIR:-/tmp}/.dd_mbim_rs.XXXXXX" 2>/dev/null || true)
            if [ -n "$_rtmp" ] && [ -f "$_rtmp" ] && printf '%s|%s|%s|%s\n' "$_rbid" "$_rbdf" "$_rpic" "$_rtry" > "$_rtmp" 2>/dev/null; then
                mv -f "$_rtmp" "$_rf" 2>/dev/null || rm -f "$_rtmp" 2>/dev/null || true
            else
                rm -f "$_rtmp" 2>/dev/null || true
            fi
        fi
    done
    { command exec 5>&-; } 2>/dev/null || true
    return 0
}

mbim_reconcile_unresolved_session() {
    local sf="" st="" tid="" dev="" bid="" gen="" cur_bid="" cur_gen="" deact_tid="" _d_rc=0 _rt_f="" _rt_n=0 _has_l3="" _caps_ok=0 _disc_ok=0 _car=""
    [ -n "${CTRL_DEV:-}" ] || return 0
    sf=$(mbim_session_file "$CTRL_DEV")
    [ -r "$sf" ] || return 0
    local _dev_safe=""
    _dev_safe=$(printf '%s' "${CTRL_DEV##*/}" | tr -cd 'A-Za-z0-9._-')
    _rt_f="${WWAN_TMP_DIR:-/tmp}/doanduy_mbim_rec_tries_${_dev_safe}"
    local _id_f="${WWAN_TMP_DIR:-/tmp}/doanduy_mbim_id_tries_${_dev_safe}"
    local _pre_f="${WWAN_TMP_DIR:-/tmp}/doanduy_mbim_pre_gen_${_dev_safe}"
    local _rescan_f="${WWAN_TMP_DIR:-/tmp}/doanduy_mbim_pci_rescan_${_dev_safe}"
    IFS='|' read -r st tid dev bid gen < "$sf" 2>/dev/null || return 1
    cur_bid=$(_mbim_boot_id)
    if [ -n "$bid" ] && [ -n "$cur_bid" ] && [ "$bid" != "$cur_bid" ]; then
        rm -f "$sf" "$_rt_f" "$_id_f" "$_pre_f" "$_rescan_f" 2>/dev/null || true
        return 0
    fi
    if [ "$dev" = "$CTRL_DEV" ] && [ ! -e "$CTRL_DEV" ]; then
        _mbim_retry_pending_pci_rescan
        # Retain same-boot ledger across temporary USB/PCIe disappearance so a reset/re-enumeration must prove a new strong generation!
        [ -e "$CTRL_DEV" ] || return 1
    fi
    cur_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
    if [ -r "$_pre_f" ] && _mbim_tag_is_recognized_weak "$gen"; then
        local _saved_pre=""
        _saved_pre=$(cat "$_pre_f" 2>/dev/null || true)
        if _mbim_tag_is_strong "$_saved_pre" && _mbim_tag_is_strong "$cur_gen" && [ "$cur_gen" != "$_saved_pre" ]; then
            rm -f "$sf" "$_rt_f" "$_id_f" "$_pre_f" "$_rescan_f" 2>/dev/null || true
            logger -t duydoan5g "iface=${interface:-duydoan} Retired legacy MBIM ledger on $CTRL_DEV after verified new transport generation"
            return 0
        fi
    fi
    local _mg_rc=0 _id_n=0
    _mbim_gen_matches_strong "$gen" "$cur_gen" || _mg_rc=$?
    if [ "$_mg_rc" -eq 1 ]; then
        rm -f "$sf" "$_rt_f" "$_id_f" "$_pre_f" "$_rescan_f" 2>/dev/null || true
        return 0
    elif [ "$_mg_rc" -ne 0 ]; then
        [ -r "$_id_f" ] && _id_n=$(tr -cd '0-9' < "$_id_f" 2>/dev/null || echo 0) || _id_n=0
        _id_n=$(( ${_id_n:-0} + 1 ))
        printf '%s\n' "$_id_n" > "$_id_f" 2>/dev/null || true
        if [ "$_id_n" -ge 5 ] && _mbim_tag_is_recognized_weak "$gen" && _mbim_tag_is_strong "$cur_gen" && [ -c "$CTRL_DEV" ]; then
            local _pre_g="" _post_g="" _pre_tmp=""
            [ -r "$_pre_f" ] && _pre_g=$(cat "$_pre_f" 2>/dev/null || true)
            if ! _mbim_tag_is_strong "$_pre_g"; then
                _pre_tmp=$(mktemp "${WWAN_TMP_DIR:-/tmp}/.dd_mbim_pre.XXXXXX" 2>/dev/null || true)
                [ -n "$_pre_tmp" ] && [ -f "$_pre_tmp" ] || return 1
                printf '%s\n' "$cur_gen" > "$_pre_tmp" 2>/dev/null && mv -f "$_pre_tmp" "$_pre_f" 2>/dev/null || { rm -f "$_pre_tmp" 2>/dev/null || true; return 1; }
                _pre_g=$(cat "$_pre_f" 2>/dev/null || true)
            fi
            _mbim_tag_is_strong "$_pre_g" || return 1
            if command -v dialer_sms_renew_busy >/dev/null 2>&1 && dialer_sms_renew_busy; then
                logger -t duydoan5g "iface=${interface:-duydoan} SMS renewal active — deferring legacy MBIM transport reset on $CTRL_DEV"
                return 1
            fi
            local _rlock="${WWAN_LOCK_DIR:-/var/lock}/doanduy_sms_renew.lock" _r_rc=1
            mkdir -p "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || return 1
            command -v flock >/dev/null 2>&1 || return 1
            if ! { command exec 4>>"$_rlock"; } 2>/dev/null; then
                return 1
            fi
            if ! flock -s -n 4 2>/dev/null; then
                { command exec 4>&-; } 2>/dev/null || true
                return 1
            fi
            case "$cur_gen" in
                *';h=pci:'*)
                    local _pci_bdf=""
                    _pci_bdf=$(printf '%s' "${cur_gen#*;h=pci:}" | sed -nE 's/^([0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9a-fA-F]):.*/\1/p')
                    [ -c "$AT_PORT" ] || { command -v find_working_at_port >/dev/null 2>&1 && find_working_at_port >/dev/null 2>&1; } || true
                    if [ "$_id_n" -eq 5 ] && [ -c "$AT_PORT" ] && command -v safe_at_once >/dev/null 2>&1 && safe_at_once "$AT_PORT" "AT+CFUN=1,1" >/dev/null 2>&1; then
                        _r_rc=0
                    elif [ -n "$_pci_bdf" ] && [ -w "/sys/bus/pci/devices/${_pci_bdf}/remove" ] && [ -w /sys/bus/pci/rescan ]; then
                        if { command exec 5>>"${WWAN_LOCK_DIR:-/var/lock}/doanduy_pci_rescan.lock"; } 2>/dev/null; then
                            if flock -x -n 5 2>/dev/null; then
                                local _chk_g="" _rs_tmp=""
                                if { command exec 3>"/sys/bus/pci/devices/${_pci_bdf}/remove"; } 2>/dev/null; then
                                    _chk_g=$(dialer_qmi_gen_tag "$CTRL_DEV")
                                    if _mbim_tag_is_strong "$_chk_g" && [ "$_chk_g" != "$_pre_g" ]; then
                                        _r_rc=0
                                    elif _mbim_tag_is_strong "$_chk_g" && [ "$_chk_g" = "$_pre_g" ]; then
                                        local _pci_ic=""
                                        _pci_ic=$(stat -c '%i:%Z' "/sys/bus/pci/devices/${_pci_bdf}" 2>/dev/null || true)
                                        logger -t duydoan5g "iface=${interface:-duydoan} Re-enumerating PCIe MBIM device $_pci_bdf for legacy ledger recovery"
                                        _rs_tmp=$(mktemp "${WWAN_TMP_DIR:-/tmp}/.dd_mbim_rs.XXXXXX" 2>/dev/null || true)
                                        if [ -n "$_pci_ic" ] && [ -n "$_rs_tmp" ] && [ -f "$_rs_tmp" ] && printf '%s|%s|%s|0\n' "$cur_bid" "$_pci_bdf" "$_pci_ic" > "$_rs_tmp" 2>/dev/null && mv -f "$_rs_tmp" "$_rescan_f" 2>/dev/null; then
                                            if printf '1\n' >&3 2>/dev/null; then
                                                { command exec 3>&-; } 2>/dev/null || true
                                                sleep 1
                                                printf '1\n' > /sys/bus/pci/rescan 2>/dev/null && _r_rc=0
                                            else
                                                rm -f "$_rescan_f" 2>/dev/null || true
                                            fi
                                        else
                                            rm -f "$_rs_tmp" 2>/dev/null || true
                                        fi
                                    fi
                                    { command exec 3>&-; } 2>/dev/null || true
                                fi
                            fi
                            { command exec 5>&-; } 2>/dev/null || true
                        fi
                    fi
                    ;;
                *)
                    if command -v usb_soft_reset_ctrl >/dev/null 2>&1; then
                        _r_rc=0
                        usb_soft_reset_ctrl >/dev/null 2>&1 || _r_rc=$?
                    fi
                    ;;
            esac
            { command exec 4>&-; } 2>/dev/null || true
            if [ "$_r_rc" -eq 0 ]; then
                sleep 2
                [ -e "$CTRL_DEV" ] || return 1
                _post_g=$(dialer_qmi_gen_tag "$CTRL_DEV")
                if _mbim_tag_is_strong "$_pre_g" && _mbim_tag_is_strong "$_post_g" && [ "$_post_g" != "$_pre_g" ]; then
                    rm -f "$sf" "$_rt_f" "$_id_f" "$_pre_f" "$_rescan_f" 2>/dev/null || true
                    logger -t duydoan5g "iface=${interface:-duydoan} Retired legacy MBIM ledger on $CTRL_DEV after verified new transport generation"
                    return 0
                fi
            fi
        fi
        return 1
    fi
    rm -f "$_id_f" "$_pre_f" "$_rescan_f" 2>/dev/null || true
    case "$st" in
        active|connecting|release_pending|session_unresolved)
            if [ -n "$tid" ] && [ "$dev" = "$CTRL_DEV" ]; then
                [ -e "$CTRL_DEV" ] || return 1
                deact_tid=$(mbim_next_close_tid "$tid") || return 1
                mbim_persist_session "release_pending" "$deact_tid" "$gen" || return 1
                _mbim_disconnect_once "$deact_tid" "$gen" || _d_rc=$?
                if [ "$_d_rc" -eq 0 ] || [ "$_d_rc" -eq 79 ]; then
                    rm -f "$sf" "$_rt_f" 2>/dev/null || true
                    return 0
                elif [ "$_d_rc" -eq 75 ] || [ "$_d_rc" -eq 76 ]; then
                    return 1
                else
                    [ -r "$_rt_f" ] && _rt_n=$(tr -cd '0-9' < "$_rt_f" 2>/dev/null || echo 0) || _rt_n=0
                    _rt_n=$(( ${_rt_n:-0} + 1 ))
                    if [ "$_rt_n" -ge 3 ]; then
                        _has_l3="$(ip -4 addr show dev "$IFNAME" scope global 2>/dev/null | head -n 1)$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | head -n 1)"
                        _car=$(cat "/sys/class/net/${IFNAME}/carrier" 2>/dev/null || true)
                        # Acquire exclusive flock on qmi_lock_file BEFORE committing retry count, _cur_g2, caps probe, disconnect, _cur_g3, and L3 flush!
                        local _qlock="" _sub_rc=0 _sran=""
                        command -v flock >/dev/null 2>&1 || return 1
                        _qlock=$(qmi_lock_file "$CTRL_DEV")
                        mkdir -p "$(dirname "$_qlock")" 2>/dev/null || return 1
                        ( : >> "$_qlock" ) 2>/dev/null || return 1
                        _sran=$(mktemp "${WWAN_TMP_DIR:-/tmp}/.dd_mbim_rlk.XXXXXX" 2>/dev/null || true)
                        [ -n "$_sran" ] && [ -f "$_sran" ] || return 1
                        (
                            local _disc_ok=0 _cur_g2="" _mg2_rc=0 _cur_g3="" _mg3_rc=0 _w=0 _sl="" _l_caps_ok=0
                            while ! flock -x -n 6 2>/dev/null; do
                                _w=$((_w + 1))
                                [ "$_w" -ge 30 ] && exit 75
                                usleep 200000 2>/dev/null || sleep 1
                            done
                            printf '1' > "$_sran" 2>/dev/null || exit 75
                            export _QMI_FLOCKED_DEV="$CTRL_DEV"
                            [ -r "$sf" ] || exit 79
                            IFS='|' read -r _ls_st _ls_tid _ls_dev _ls_bid _ls_gen < "$sf" 2>/dev/null || exit 76
                            [ "$_ls_st" = "release_pending" ] && [ "$_ls_tid" = "$deact_tid" ] && [ "$_ls_dev" = "$CTRL_DEV" ] && [ "$_ls_bid" = "$cur_bid" ] && [ "$_ls_gen" = "$gen" ] || exit 76
                            _cur_g2=$(dialer_qmi_gen_tag "$CTRL_DEV")
                            _mbim_gen_matches_strong "$gen" "$_cur_g2" || _mg2_rc=$?
                            if [ "$_mg2_rc" -eq 1 ]; then
                                if [ -r "$sf" ]; then read -r _sl < "$sf" 2>/dev/null || _sl=""; [ "${_sl##*|}" = "$gen" ] && rm -f "$sf" "$_rt_f" 2>/dev/null || true; fi
                                exit 79
                            elif [ "$_mg2_rc" -ne 0 ]; then
                                exit 76
                            fi
                            printf '%s\n' "$_rt_n" > "$_rt_f" 2>/dev/null || true
                            if [ -n "$_has_l3" ] && [ "$_car" != "0" ] && [ "$_rt_n" -lt 5 ]; then
                                command -v umbim >/dev/null 2>&1 && mbim_run_to 6 umbim -d "$CTRL_DEV" caps >/dev/null 2>&1 && _l_caps_ok=1
                                [ "$_l_caps_ok" -eq 1 ] || exit 1
                            fi
                            if command -v umbim >/dev/null 2>&1; then
                                mbim_run_to 6 umbim -d "$CTRL_DEV" disconnect >/dev/null 2>&1 && _disc_ok=1
                            fi
                            _cur_g3=$(dialer_qmi_gen_tag "$CTRL_DEV")
                            _mbim_gen_matches_strong "$gen" "$_cur_g3" || _mg3_rc=$?
                            if [ "$_mg3_rc" -eq 1 ]; then
                                if [ -r "$sf" ]; then read -r _sl < "$sf" 2>/dev/null || _sl=""; [ "${_sl##*|}" = "$gen" ] && rm -f "$sf" "$_rt_f" 2>/dev/null || true; fi
                                exit 79
                            elif [ "$_mg3_rc" -ne 0 ]; then
                                mbim_persist_session "session_unresolved" "$deact_tid" "$gen" || true
                                exit 76
                            fi
                            if [ -n "${IFNAME:-}" ] && [ -d "/sys/class/net/${IFNAME}" ]; then
                                ip -4 addr flush dev "$IFNAME" scope global 2>/dev/null || true
                                ip -6 addr flush dev "$IFNAME" scope global 2>/dev/null || true
                            fi
                            proto_init_update "$IFNAME" 0
                            proto_send_update "$interface"
                            if [ "$_disc_ok" -eq 1 ]; then
                                rm -f "$sf" "$_rt_f" 2>/dev/null || true
                                exit 0
                            fi
                            mbim_persist_session "session_unresolved" "$deact_tid" "$gen" || true
                            exit 80
                        ) 6>>"$_qlock" || _sub_rc=$?
                        if [ ! -s "$_sran" ]; then
                            rm -f "$_sran" 2>/dev/null || true
                            return 1
                        fi
                        rm -f "$_sran" 2>/dev/null || true
                        if [ "$_sub_rc" -eq 0 ] || [ "$_sub_rc" -eq 79 ]; then
                            logger -t duydoan5g "iface=${interface:-duydoan} MBIM reconcile closed session on $CTRL_DEV (tries=${_rt_n} rc=${_sub_rc})"
                            return 0
                        elif [ "$_sub_rc" -eq 80 ]; then
                            # Close still failed after verified under-lock gen match: escalate to caps reset so USB/modem reset can clear wedge!
                            MBIM_LAST_FAIL_STAGE="caps"
                            return 1
                        fi
                        return 1
                    fi
                    printf '%s\n' "$_rt_n" > "$_rt_f" 2>/dev/null || true
                    mbim_persist_session "session_unresolved" "$deact_tid" "$gen" || true
                    return 1
                fi
            fi
            rm -f "$sf" "$_rt_f" 2>/dev/null || true
            ;;
    esac
    return 0
}

mbim_close_session() {
    local close_tid="$1" sf="" st="" st_tid="" st_dev="" st_bid="" st_gen="" rc=0 deact_tid="" sess_gen="" cur_gen=""
    [ -n "$close_tid" ] && [ -e "$CTRL_DEV" ] || return 0
    sf=$(mbim_session_file "$CTRL_DEV")
    cur_gen=$(dialer_qmi_gen_tag "$CTRL_DEV")
    if [ -r "$sf" ]; then
        IFS='|' read -r st st_tid st_dev st_bid st_gen < "$sf" 2>/dev/null || true
        if [ "$st" = "session_unresolved" ] && [ -n "$st_tid" ] && [ "$st_dev" = "$CTRL_DEV" ] && [ "$st_tid" != "$close_tid" ]; then
            local _urg_rc=0
            if [ -n "$st_gen" ]; then
                dialer_qmi_gen_matches "$st_gen" "$cur_gen" || _urg_rc=$?
            else
                _urg_rc=2
            fi
            if [ "$_urg_rc" -eq 0 ]; then
                local _ur_tid="" _ur_rc=0
                _ur_tid=$(mbim_next_close_tid "$st_tid") || return 1
                _mbim_disconnect_once "$_ur_tid" "$st_gen" || _ur_rc=$?
                [ "$_ur_rc" -eq 0 ] || [ "$_ur_rc" -eq 79 ] || return 1
            elif [ "$_urg_rc" -ne 1 ]; then
                return 1
            fi
        fi
    fi
    sess_gen="${MBIM_SESSION_GEN:-${st_gen:-}}"
    local _mg2_rc=0
    dialer_qmi_gen_matches "$sess_gen" "$cur_gen" || _mg2_rc=$?
    if [ "$_mg2_rc" -eq 1 ]; then
        rm -f "$sf" 2>/dev/null || true
        return 0
    elif [ "$_mg2_rc" -ne 0 ]; then
        mbim_persist_session "session_unresolved" "$close_tid" "${sess_gen:-$cur_gen}" || true
        return 1
    fi
    deact_tid=$(mbim_next_close_tid "$close_tid") || return 1
    if ! mbim_persist_session "release_pending" "$deact_tid" "$sess_gen"; then
        return 1
    fi
    _mbim_disconnect_once "$deact_tid" "$sess_gen" || rc=$?
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 79 ]; then
        rm -f "$sf" 2>/dev/null || true
        return 0
    fi
    mbim_persist_session "session_unresolved" "$deact_tid" "$sess_gen" || true
    return "$rc"
}

run_native_mbim() {
    MBIM_LAST_FAIL_STAGE=""
    MBIM_LAST_FAIL_RC=""
    detach_bridge_master
    logger -t duydoan5g "Opening MBIM session on $CTRL_DEV ($IFNAME)"
    ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$IFNAME" up 2>/dev/null || true
    MBIM_CTRL_STALLED=0
    if command -v ensure_modem_radio_online >/dev/null 2>&1; then
        ensure_modem_radio_online mbim
    fi
    mbim_reconcile_unresolved_session || { [ "$MBIM_LAST_FAIL_STAGE" = "caps" ] || mbim_setup_failed reconcile 1; return 1; }

    local tid=2 tries=0 ok=0 pdp_req="ipv4v6:" mbimconfig auth_modes m_auth rc=1
    UMBIM_ACTIVE=0
    while [ "$tries" -lt 2 ] && [ "$STOP_REQ" = "0" ]; do
        # First command MUST NOT pass -t so umbim sends MBIM_OPEN_MSG (tid=1) then caps (tid=2)
        if mbim_run_to 6 umbim -n -d "$CTRL_DEV" caps >/dev/null 2>&1; then
            ok=1; tid=3; break
        else
            rc=$?
        fi
        if [ "${MBIM_CTRL_STALLED:-0}" = "1" ] && [ "$rc" -eq 124 ]; then
            break
        fi
        tries=$((tries + 1))
        [ "$tries" -eq 1 ] && sleep 1
    done
    [ "$ok" = "1" ] || { mbim_setup_failed caps "$rc"; return 1; }

    local pin_info pin_rc pin_tries
    pin_info=$(mbim_run_to 4 umbim -n -t "$tid" -d "$CTRL_DEV" pinstate 2>&1)
    pin_rc=$?
    tid=$((tid + 1))
    local _safe_mbim_pin_if _mbim_halt_cfg _mbim_halt_run
    _safe_mbim_pin_if=$(printf '%s' "$interface" | tr -cd 'A-Za-z0-9_')
    _mbim_halt_cfg="/etc/config/.duydoan5g_pin_halt_${_safe_mbim_pin_if}"
    _mbim_halt_run="/tmp/duydoan5g_pin_halt_${_safe_mbim_pin_if}"
    if [ "$pin_rc" -eq 2 ] && [ -n "$pincode" ] && [ ! -f "$PIN_FLAG" ] && [ ! -f "$_mbim_halt_cfg" ]; then
        if dd_sim_pin_slot_inhibited; then
            logger -t duydoan5g "MBIM SIM PIN auto-unlock INHIBITED on $interface (SIM slot switched)"
            mbim_setup_failed pin "$pin_rc"; return 1
        fi
        pin_tries=$(printf '%s\n' "$pin_info" | sed -n 's/.*remaining attempts: \([0-9][0-9]*\).*/\1/p')
        if [ "${pin_tries:-0}" -ge 2 ] && touch "$PIN_FLAG"; then
            mbim_run_to 4 umbim -n -t "$tid" -d "$CTRL_DEV" unlock "$pincode" >/dev/null 2>&1
            pin_rc=$?
            if [ "$pin_rc" -eq 0 ]; then
                rm -f "$PIN_FLAG" "$_mbim_halt_run" "$_mbim_halt_cfg" 2>/dev/null || true
            else
                touch "$_mbim_halt_run" "$_mbim_halt_cfg" 2>/dev/null || true
            fi
            tid=$((tid + 1))
        fi
    fi
    # MBIM exit code 3 = PIN2 (FDN only) — SIM is unlocked for cellular data
    [ "$pin_rc" -eq 0 ] || [ "$pin_rc" -eq 3 ] || { mbim_setup_failed pin "$pin_rc"; return 1; }
    tries=0; ok=0
    while [ "$tries" -lt 3 ] && [ "$STOP_REQ" = "0" ]; do
        mbim_run_to 4 umbim -n -t "$tid" -d "$CTRL_DEV" subscriber >/dev/null 2>&1
        rc=$?
        tid=$((tid + 1))
        [ "$rc" -ne 0 ] || { ok=1; break; }
        tries=$((tries + 1)); sleep 1
    done
    [ "$ok" = "1" ] || { mbim_setup_failed subscriber "$rc"; return 1; }
    tries=0; ok=0
    while [ "$tries" -lt 20 ] && [ "$STOP_REQ" = "0" ]; do
        mbim_run_to 4 umbim -n -t "$tid" -d "$CTRL_DEV" registration >/dev/null 2>&1
        rc=$?
        tid=$((tid + 1))
        [ "$rc" = "0" ] || [ "$rc" = "4" ] || [ "$rc" = "5" ] && { ok=1; break; }
        tries=$((tries + 1)); sleep 1
    done
    [ "$ok" = "1" ] || { mbim_setup_failed registration "$rc"; return 1; }
    mbim_run_to 4 umbim -n -t "$tid" -d "$CTRL_DEV" attach >/dev/null 2>&1 || true
    tid=$((tid + 1))

    local pdp_candidates="" _cand_pdp=""
    case "$pdptype" in
        ip|ipv4) pdp_candidates="ipv4:" ;;
        ipv6) pdp_candidates="ipv6:" ;;
        *) pdp_candidates="ipv4v6: ipv4:" ;;
    esac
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
    local _init_ifidx="" _cur_ifidx="" _cur_mgen="" _force_redetect=0 _ctrl_gen_replaced=0 _gen_unk_ticks=0
    _init_ifidx=$(cat "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME/ifindex" 2>/dev/null | tr -cd '0-9' || true)
    MBIM_SESSION_GEN=$(dialer_qmi_gen_tag "$CTRL_DEV")
    _mbim_tag_is_strong "$MBIM_SESSION_GEN" || { mbim_setup_failed gen_tag 1; return 1; }
    for _cand_pdp in $pdp_candidates; do
        for m_auth in $auth_modes; do
            [ "$STOP_REQ" = "0" ] || break
            UMBIM_TID="$tid"
            if ! mbim_persist_session "connecting" "$tid" "$MBIM_SESSION_GEN"; then
                mbim_setup_failed persist 1
                return 1
            fi
            set -- -n -t "$tid" -d "$CTRL_DEV" connect "${_cand_pdp}${apn}"
            [ "$m_auth" = "none" ] || set -- "$@" "$m_auth" "$username" "$password"
            mbim_run_to 8 umbim "$@" >/dev/null 2>&1
            rc=$?
            [ "$rc" -ne 0 ] || ok=1
            tid=$((tid + 1))
            # Post-connect generation re-check so re-enumeration during umbim connect never binds active session to replacement hardware!
            local _post_mgen="" _mg_conn_rc=0
            _post_mgen=$(dialer_qmi_gen_tag "$CTRL_DEV")
            dialer_qmi_gen_matches "$MBIM_SESSION_GEN" "$_post_mgen" || _mg_conn_rc=$?
            if [ "$ok" = "1" ] && [ "$_mg_conn_rc" -ne 0 ]; then
                mbim_setup_failed gen_mismatch 79
                return 1
            fi
            [ "$ok" = "0" ] || break
        done
        [ "$ok" = "0" ] || break
    done
    [ "$ok" = "1" ] || { mbim_setup_failed connect "$rc"; return 1; }
    UMBIM_ACTIVE=1
    UMBIM_TID="$tid"
    local _post_mgen2="" _mg_act_rc=0
    _post_mgen2=$(dialer_qmi_gen_tag "$CTRL_DEV")
    dialer_qmi_gen_matches "$MBIM_SESSION_GEN" "$_post_mgen2" || _mg_act_rc=$?
    if [ "$_mg_act_rc" -ne 0 ]; then
        UMBIM_ACTIVE=0
        mbim_setup_failed gen_mismatch 79
        return 1
    fi
    if ! mbim_persist_session "active" "$UMBIM_TID" "$MBIM_SESSION_GEN"; then
        mbim_close_session "$UMBIM_TID" || true
        UMBIM_ACTIVE=0
        mbim_setup_failed persist 1
        return 1
    fi
    tries=0; ok=0
    while [ "$tries" -lt 3 ] && [ "$STOP_REQ" = "0" ]; do
        mbimconfig=$(mbim_run_to 5 umbim -n -t "$tid" -d "$CTRL_DEV" config 2>/dev/null)
        rc=$?
        tid=$((tid + 1))
        UMBIM_TID="$tid"
        if [ "$rc" -eq 0 ] && publish_umbim_config "$mbimconfig"; then
            ok=1; break
        fi
        tries=$((tries + 1)); sleep 1
    done
    if [ "$ok" = "1" ]; then
        if ! mbim_persist_session "active" "$UMBIM_TID" "$MBIM_SESSION_GEN"; then
            mbim_close_session "$UMBIM_TID" || true
            UMBIM_ACTIVE=0
            mbim_setup_failed persist 1
            return 1
        fi
        smart_record_golden_apn 2>/dev/null || true
    else
        mbim_close_session "$UMBIM_TID" || true
        UMBIM_ACTIVE=0
        [ "$rc" -ne 0 ] || rc=no-usable-address
        mbim_setup_failed ip-config "$rc"
        return 1
    fi
    logger -t duydoan5g "Connected via MBIM ($MODEM_VENDOR/$MODEM_PLATFORM) on $IFNAME"
    [ -n "$UMBIM_LAST_V4" ] && MBIM_V4_RECON_ATTEMPTS=0
    MBIM_RECON_MISSING_FAM=0

    local missed_addresses=0 missed_v4=0 missed_v6=0 missing_v4_ticks=0 missing_v4_req=0 missing_v6_ticks=0 missing_v6_req=0 want_v4=1 want_v6=1
    local _ka_ticks=0 _ka_prev_rx=0 _ka_cur_rx=0
    case "$pdptype" in
        ip|ipv4) want_v6=0 ;;
        ipv6)    want_v4=0 ;;
    esac
    _ka_prev_rx=$(cat "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME/statistics/rx_bytes" 2>/dev/null || echo 0)
    while [ "$STOP_REQ" = "0" ] && [ -c "$CTRL_DEV" ] && [ -d "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME" ]; do
        if [ -n "${MBIM_SESSION_GEN:-}" ]; then
            local _mgen_rc=0
            _cur_mgen=$(dialer_qmi_gen_tag "$CTRL_DEV")
            dialer_qmi_gen_matches "$MBIM_SESSION_GEN" "$_cur_mgen" || _mgen_rc=$?
            if [ "$_mgen_rc" -eq 1 ]; then
                _ctrl_gen_replaced=1
                _force_redetect=1
                logger -t duydoan5g "MBIM control device $CTRL_DEV generation changed; redetecting modem"
                break
            elif [ "$_mgen_rc" -ne 0 ]; then
                _gen_unk_ticks=$((_gen_unk_ticks + 1))
                if [ "$_gen_unk_ticks" -ge 3 ]; then
                    _force_redetect=1
                    logger -t duydoan5g "MBIM control device $CTRL_DEV generation unreadable (${_gen_unk_ticks} ticks); persisting unresolved session and redetecting"
                    break
                fi
                sleep 1
                continue
            else
                _gen_unk_ticks=0
            fi
        fi
        if [ -n "$_init_ifidx" ]; then
            _cur_ifidx=$(cat "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME/ifindex" 2>/dev/null | tr -cd '0-9' || true)
            if [ -z "$_cur_ifidx" ]; then
                sleep 1
                [ "$STOP_REQ" = "0" ] && [ -d "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME" ] || break
                _cur_ifidx=$(cat "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME/ifindex" 2>/dev/null | tr -cd '0-9' || true)
            fi
            if [ -n "$_cur_ifidx" ] && [ "$_cur_ifidx" != "$_init_ifidx" ]; then
                if [ -n "${MBIM_SESSION_GEN:-}" ]; then
                    local _if_mgen_rc=0
                    _cur_mgen=$(dialer_qmi_gen_tag "$CTRL_DEV")
                    dialer_qmi_gen_matches "$MBIM_SESSION_GEN" "$_cur_mgen" || _if_mgen_rc=$?
                    [ "$_if_mgen_rc" -eq 1 ] && _ctrl_gen_replaced=1
                fi
                _force_redetect=1
                logger -t duydoan5g "MBIM netdev $IFNAME re-enumerated (ifindex $_init_ifidx -> $_cur_ifidx); redetecting modem"
                break
            fi
        fi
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
            # Never let surviving IPv6 mask an IPv4 drop on dual-stack, and never let surviving IPv4 mask an IPv6 drop!
            if [ "$want_v4" -eq 1 ] && [ -n "$UMBIM_LAST_V4" ] && [ -z "$live4" ]; then
                missed_v4=$((missed_v4 + 1))
                if [ "$missed_v4" -ge 3 ]; then
                    logger -t duydoan5g "MBIM lost IPv4 on dual-stack $IFNAME while IPv6 stayed up; reconnecting to restore IPv4"
                    break
                fi
            else
                missed_v4=0
            fi
            if [ "$want_v6" -eq 1 ] && [ -n "$UMBIM_LAST_V6" ] && [ -z "$live6" ]; then
                missed_v6=$((missed_v6 + 1))
                if [ "$missed_v6" -ge 3 ]; then
                    logger -t duydoan5g "MBIM lost IPv6 on dual-stack $IFNAME while IPv4 stayed up; reconnecting to restore IPv6"
                    break
                fi
            else
                missed_v6=0
            fi
            # Keep working IPv6 online during IPv4 re-queries; enforce a bounded cross-session reconnect budget (max 2) so an IPv6-only bearer NEVER enters a drop loop!
            if [ "$want_v4" -eq 1 ] && [ -z "$live4" ] && [ -z "$UMBIM_LAST_V4" ]; then
                local _v4t=3 _now_m=0
                [ "${MBIM_V4_RECON_ATTEMPTS:-0}" -ge 2 ] && _v4t=36 || { [ "$missing_v4_req" -ge 2 ] && _v4t=12; }
                missing_v4_ticks=$((missing_v4_ticks + 1))
                if [ "$missing_v4_ticks" -ge "$_v4t" ]; then
                    missing_v4_ticks=0
                    mbimconfig=$(mbim_run_to 5 umbim -n -t "$UMBIM_TID" -d "$CTRL_DEV" config 2>/dev/null || true)
                    UMBIM_TID=$((UMBIM_TID + 1))
                    mbim_persist_session "active" "$UMBIM_TID" || true
                    if [ -n "$mbimconfig" ] && printf '%s\n' "$mbimconfig" | grep -q 'ipv4address:' && publish_umbim_config "$mbimconfig" && [ -n "$UMBIM_LAST_V4" ]; then
                        missing_v4_req=0
                        MBIM_V4_RECON_ATTEMPTS=0
                        logger -t duydoan5g "MBIM recovered missing IPv4 ($UMBIM_LAST_V4) via config re-query on $IFNAME"
                    else
                        missing_v4_req=$((missing_v4_req + 1))
                        _now_m=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)
                        if [ "$missing_v4_req" -ge 2 ] && [ "${MBIM_V4_RECON_ATTEMPTS:-0}" -lt 2 ] && [ "${_now_m:-0}" -ge "${MBIM_V4_RECON_COOLDOWN_UNTIL:-0}" ]; then
                            MBIM_V4_RECON_ATTEMPTS=$(( ${MBIM_V4_RECON_ATTEMPTS:-0} + 1 ))
                            MBIM_V4_RECON_COOLDOWN_UNTIL=$(( ${_now_m:-0} + 300 ))
                            MBIM_RECON_MISSING_FAM=1
                            logger -t duydoan5g "MBIM dual-stack $IFNAME has no IPv4 (reconnect attempt ${MBIM_V4_RECON_ATTEMPTS}/2); trying bounded reconnect"
                            break
                        fi
                    fi
                fi
            else
                missing_v4_ticks=0
                missing_v4_req=0
                [ -n "$UMBIM_LAST_V4" ] && MBIM_V4_RECON_ATTEMPTS=0
            fi
            if [ "$want_v6" -eq 1 ] && [ -z "$live6" ] && [ -z "$UMBIM_LAST_V6" ]; then
                local _v6t=3
                [ "$missing_v6_req" -ge 3 ] && _v6t=12
                missing_v6_ticks=$((missing_v6_ticks + 1))
                if [ "$missing_v6_ticks" -ge "$_v6t" ]; then
                    missing_v6_ticks=0
                    mbimconfig=$(mbim_run_to 5 umbim -n -t "$UMBIM_TID" -d "$CTRL_DEV" config 2>/dev/null || true)
                    UMBIM_TID=$((UMBIM_TID + 1))
                    mbim_persist_session "active" "$UMBIM_TID" || true
                    if [ -n "$mbimconfig" ] && printf '%s\n' "$mbimconfig" | grep -q 'ipv6address:' && publish_umbim_config "$mbimconfig" && [ -n "$UMBIM_LAST_V6" ]; then
                        missing_v6_req=0
                        logger -t duydoan5g "MBIM recovered missing IPv6 ($UMBIM_LAST_V6) via config re-query on $IFNAME"
                    else
                        missing_v6_req=$((missing_v6_req + 1))
                    fi
                fi
            else
                missing_v6_ticks=0
                missing_v6_req=0
            fi
        fi
        # Lightweight idle keepalive every 20s prevents 60m carrier/MBIM bearer sleep and detects silent bearer drop / IP change
        _ka_ticks=$((_ka_ticks + 1))
        if [ "$_ka_ticks" -ge 4 ]; then
            _ka_ticks=0
            _ka_cur_rx=$(cat "/sys/class/net/$IFNAME/statistics/rx_bytes" 2>/dev/null || echo 0)
            if [ $(( _ka_cur_rx - _ka_prev_rx )) -lt 2048 ] 2>/dev/null; then
                local _ka_ok=0
                if [ -n "$live4" ]; then
                    ping -4 -I "$IFNAME" -c 1 -W 1 1.1.1.1 >/dev/null 2>&1 && _ka_ok=1
                elif [ -n "$live6" ]; then
                    ping -6 -I "$IFNAME" -c 1 -W 1 2606:4700:4700::1111 >/dev/null 2>&1 && _ka_ok=1
                fi
                if [ "$_ka_ok" -eq 0 ]; then
                    local _ka_cfg="" _ka_v4="" _ka_v6=""
                    _ka_cfg=$(mbim_run_to 5 umbim -n -t "$UMBIM_TID" -d "$CTRL_DEV" config 2>/dev/null || true)
                    UMBIM_TID=$((UMBIM_TID + 1))
                    mbim_persist_session "active" "$UMBIM_TID" || true
                    if [ -n "$_ka_cfg" ]; then
                        _ka_v4=$(printf '%s\n' "$_ka_cfg" | awk '/ipv4address:/{a=$2; sub(/\/.*/,"",a); if(a!="0.0.0.0") print a; exit}')
                        _ka_v6=$(printf '%s\n' "$_ka_cfg" | awk '/ipv6address:/{a=$2; split(a,p,"/"); low=tolower(p[1]); if(low!="" && low!="::" && low!~/^fe[89ab]/ && low!~/^ff/ && low!~/^0:0:0:0:0:0:0:0$/){print p[1]; exit}}')
                    fi
                    if [ -z "$_ka_v4" ] && [ -z "$_ka_v6" ]; then
                        missed_addresses=$((missed_addresses + 1))
                        if [ "$missed_addresses" -ge 3 ]; then
                            logger -t duydoan5g "MBIM bearer lost IP during keepalive on $IFNAME; reconnecting"
                            break
                        fi
                    elif { [ -n "$_ka_v4" ] && [ "$_ka_v4" != "$UMBIM_LAST_V4" ]; } || \
                         { [ -n "$_ka_v6" ] && [ "$_ka_v6" != "$UMBIM_LAST_V6" ]; }; then
                        logger -t duydoan5g "MBIM IP changed on $IFNAME (${UMBIM_LAST_V4:-none} -> ${_ka_v4:-none}); refreshing netifd"
                        publish_umbim_config "$_ka_cfg" || true
                    fi
                fi
            fi
            _ka_prev_rx="$_ka_cur_rx"
        fi
        sleep 5
    done
    UMBIM_ACTIVE=0
    if [ "$STOP_REQ" = "0" ]; then
        local _sf="" _st="" _st_tid="" _st_dev="" _st_bid="" _st_gen="" _sf_own_rc=0
        _sf=$(mbim_session_file "$CTRL_DEV")
        if [ -r "$_sf" ]; then
            IFS='|' read -r _st _st_tid _st_dev _st_bid _st_gen < "$_sf" 2>/dev/null || true
            if [ -n "${MBIM_SESSION_GEN:-}" ] && [ -n "$_st_gen" ]; then
                dialer_qmi_gen_matches "$MBIM_SESSION_GEN" "$_st_gen" || _sf_own_rc=$?
            else
                _sf_own_rc=2
            fi
        fi
        if [ "$_sf_own_rc" -eq 1 ]; then
            : # Newer generation already owns session record; never close or delete it
        elif [ "$_ctrl_gen_replaced" -eq 1 ]; then
            [ "$_sf_own_rc" -eq 0 ] && [ -r "$_sf" ] && rm -f "$_sf" 2>/dev/null || true
        else
            mbim_close_session "$UMBIM_TID" || true
        fi
        if [ "$_force_redetect" -eq 1 ]; then
            reexec_on_vanish "force_redetect"
        else
            mark_last_ip_dropped 2>/dev/null || true
            proto_init_update "$IFNAME" 0
            proto_send_update "$interface"
        fi
    fi
    return 0
}

reexec_on_vanish() {
    [ "$STOP_REQ" = "0" ] || return 0
    if [ "${1:-}" != "force_redetect" ] && [ -d "${DOANDUY_SYS_NET:-/sys/class/net}/$IFNAME" ] && { [ -z "$CTRL_DEV" ] || [ -c "$CTRL_DEV" ]; }; then
        return 0
    fi
    mark_last_ip_dropped 2>/dev/null || true
    command -v dd_revoke_dhcp4_client >/dev/null 2>&1 && dd_revoke_dhcp4_client || stop_pid_graceful "${UDHCPC_PID:-}" "${UDHCPC_START:-}" 4
    stop_pid_graceful "${ODHCP6C_PID:-}" "${ODHCP6C_START:-}" 4
    UDHCPC_PID=""; UDHCPC_START=""
    ODHCP6C_PID=""; ODHCP6C_START=""
    proto_init_update "$IFNAME" 0
    proto_send_update "$interface"
    if [ ! -s /etc/custom_at_port ] && [ -n "${AT_PORT:-}" ] && [ -r /tmp/master_sms_port ] && [ "$(tr -d ' \r\n\t' < /tmp/master_sms_port 2>/dev/null)" = "$AT_PORT" ]; then
        rm -f /tmp/master_sms_port
    fi
    logger -t duydoan5g "Interface $IFNAME or control device disappeared; detecting modem again"
    command -v dd_release_claimed_netdev >/dev/null 2>&1 && dd_release_claimed_netdev "$IFNAME"
    sleep 2
    [ "$STOP_REQ" = "0" ] || exit 0
    rm -f "$UDHCPC_PID_FILE" "$ID_FILE" 2>/dev/null || true
    { command exec 7>&-; } 2>/dev/null || true
    # The replacement opens a fresh descriptor for this same lock file.
    { command exec 8>&-; } 2>/dev/null || true
    if [ -n "$pincode" ] || [ -n "$username" ] || [ -n "$password" ]; then
        local cred_f="" _cdir="${WWAN_RUN_DIR:-/var/run/doanduy}"
        mkdir -p "$_cdir" 2>/dev/null && chmod 700 "$_cdir" 2>/dev/null || true
        cred_f=$(umask 077 && mktemp "${_cdir}/.duydoan5g_cred_${interface}.XXXXXX" 2>/dev/null || true)
        if [ -n "$cred_f" ] && [ ! -L "$cred_f" ] && [ -f "$cred_f" ]; then
            printf 'pincode=%s\nusername=%s\npassword=%s\n' "$pincode" "$username" "$password" > "$cred_f"
            chmod 600 "$cred_f"
            export DUYDOAN5G_CRED_FILE="$cred_f"
        fi
    fi
    exec /usr/bin/duydoan5g_dialer.sh "$interface" "$configured_apn" "$pdptype" "$mtu" "$metric" "" "" "" "$auth" "0" "${user_pdp_index:-}" "${force_apn:-0}" "${user_device:-}" "${wwan_proto:-}" "${qmap_mux:-}" "${auto_apn:-}" "${passthrough_mode:-}" "${passthrough_port:-}" "${passthrough_mgmt_ip:-}"
}

run_mtk_pcie_dial() {
    if [ ! -c "$CTRL_DEV" ] || ! command -v umbim >/dev/null 2>&1; then
        logger -t duydoan5g "mtk_pcie missing CTRL_DEV=$CTRL_DEV or umbim; falling back to AT+DHCP"
        return 1
    fi
    logger -t duydoan5g "Starting MTK PCIe MBIM dialer on $IFNAME (Ctrl: $CTRL_DEV, APN: $apn)"
    local rf_state mtk_caps_streak=0
    while [ "$STOP_REQ" = "0" ] && [ -c "$CTRL_DEV" ] && [ -d "/sys/class/net/$IFNAME" ]; do
        [ -c "$AT_PORT" ] && wait_for_sim_if_missing && continue
        detach_bridge_master
        rf_state=$(mbim_run_to 5 umbim -d "$CTRL_DEV" radio 2>/dev/null | sed -n 's/.*swradiostate: *//p')
        [ "$rf_state" = "off" ] && mbim_run_to 5 umbim -d "$CTRL_DEV" radio on >/dev/null 2>&1 || true
        touch "$DIALING_FLAG"
        if run_native_mbim; then
            mtk_caps_streak=0
            rm -f "/tmp/duydoan5g_caps_streak_${interface}" "/tmp/duydoan5g_caps_recovering_${interface}" 2>/dev/null || true
        elif [ "$MBIM_LAST_FAIL_STAGE" = "caps" ]; then
            [ -r "/tmp/duydoan5g_caps_streak_${interface}" ] && mtk_caps_streak=$(tr -dc '0-9' < "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || echo 0)
            mtk_caps_streak=$(( ${mtk_caps_streak:-0} + 1 ))
            printf '%d
' "$mtk_caps_streak" > "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || true
            recover_stalled_mbim_caps "$mtk_caps_streak" || true
        else
            mtk_caps_streak=0
            rm -f "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || true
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
    local xlat_iface="0" _p_ip6t="" _p_del="" _want_del="true" _v6_st="" _live_del="" _v6_addr="" _stamp_f="" _want_sig="" _t6_ok=1 _w=0
    _p_ip6t=$(uci -q get "network.${interface}.ip6table" 2>/dev/null || true)
    _p_del=$(uci -q get "network.${interface}.delegate" 2>/dev/null || true)
    [ "$_p_del" = "0" ] && _want_del="false"
    _stamp_f="/tmp/doanduy_dynv6_${v6_iface}.cfg"
    _want_sig="ip6table=${_p_ip6t}|delegate=${_want_del}"
    case "$(printf '%s' "$pdptype" | tr 'A-Z' 'a-z')" in
        ipv6)
            xlat_iface="c4_$(printf '%s' "$interface" | tr -cd '0-9a-zA-Z' | awk '{print substr($0, (length($0)>6?length($0)-5:1))}')"
            ;;
    esac
    if ubus list 2>/dev/null | grep -qx "network.interface.${v6_iface}"; then
        _v6_st=$(ubus call "network.interface.${v6_iface}" status 2>/dev/null || true)
        if [ "$(printf '%s' "$_v6_st" | jsonfilter -e '@.pending' 2>/dev/null || true)" = "true" ] && [ "$(cat "$_stamp_f" 2>/dev/null || true)" = "$_want_sig" ]; then
            return 0
        fi
        _live_del=$(printf '%s' "$_v6_st" | jsonfilter -e '@.delegation' 2>/dev/null || true)
        _v6_addr=$(printf '%s' "$_v6_st" | jsonfilter -e '@["ipv6-address"][0].address' 2>/dev/null || true)
        if [ -n "$_v6_addr" ]; then
            if [ -n "$_p_ip6t" ]; then
                ip -6 rule show 2>/dev/null | grep -Fq "from ${_v6_addr} lookup ${_p_ip6t}" || _t6_ok=0
            else
                ip -6 rule show 2>/dev/null | grep -Fq "from ${_v6_addr} lookup " && _t6_ok=0
            fi
        elif [ "$(cat "$_stamp_f" 2>/dev/null || true)" != "$_want_sig" ]; then
            _t6_ok=0
        fi
        if [ "$_t6_ok" = "1" ] && [ "${_live_del:-true}" = "$_want_del" ]; then
            printf '%s\n' "$_want_sig" > "$_stamp_f" 2>/dev/null || true
            return 0
        fi
        local _old_pfxs="" _op=""
        _old_pfxs=$(printf '%s' "$_v6_st" | jsonfilter -e '@["ipv6-prefix"][*]' 2>/dev/null | awk '{a=""; m=""; if (match($0, /"address":"[^"]+"/)) {s=substr($0,RSTART+11,RLENGTH-12); a=s}; if (match($0, /"mask":[0-9]+/)) {s=substr($0,RSTART+7,RLENGTH-7); m=s}; if (a!="" && m!="") print a "/" m}' || true)
        ubus call "network.interface.${v6_iface}" down >/dev/null 2>&1 || true
        ubus call "network.interface.${v6_iface}" remove >/dev/null 2>&1 || true
        while [ "$_w" -lt 15 ] && ubus list 2>/dev/null | grep -qx "network.interface.${v6_iface}"; do
            usleep 200000 2>/dev/null || sleep 1
            _w=$((_w + 1))
        done
        if [ "$_p_del" = "0" ] && [ -n "$_old_pfxs" ]; then
            for _op in $_old_pfxs; do
                ip -6 route del unreachable "$_op" dev lo metric 2147483647 table main 2>/dev/null || true
            done
        fi
    fi
    printf '%s\n' "$_want_sig" > "$_stamp_f" 2>/dev/null || true
    json_init
    json_add_string name "$v6_iface"
    json_add_string ifname "@${interface}"
    json_add_string proto "dhcpv6"
    json_add_string iface_464xlat "$xlat_iface"
    if [ "$_p_del" = "0" ]; then
        json_add_boolean delegate 0
    else
        json_add_string extendprefix "1"
    fi
    [ -n "$_p_ip6t" ] && json_add_string ip6table "$_p_ip6t"
    json_add_string zone "wan"
    json_add_int metric "$metric"
    json_close_object
    ubus call network add_dynamic "$(json_dump)" >/dev/null 2>&1 || true
}

smart_mccmnc_default_apn() {
    local imsi="${1:-}" spn="${2:-}"
    if command -v dd_smart_apn_lookup >/dev/null 2>&1; then
        dd_smart_apn_lookup "$imsi" "$spn"
        return 0
    fi
    case "${imsi}" in
        45204*) printf 'v-internet' ;;
        45201*) printf 'm-wap' ;;
        45202*) printf 'm3-world' ;;
        45205*|45209*) printf 'internet' ;;
        45207*) printf 'm9-wintel' ;;
        45208*) printf 'e-internet' ;;
        *) printf '' ;;
    esac
}

smart_apn_resolve() {
    local iccid="${MODEM_ICCID:-}" imsi="" cimi="" spn="" cache="/etc/config/doanduy_apn_cache.dat" cached_apn="" mccmnc_apn=""
    # Respect explicit enterprise/private APN whenever auto_apn=0 (still resolve legacy default 'v-internet' and 'auto')
    [ -n "$apn" ] && [ "$apn" != "v-internet" ] && [ "$apn" != "auto" ] && [ "${auto_apn:-0}" != "1" ] && return 0
    command -v snapshot_factory_cid1_apn >/dev/null 2>&1 && snapshot_factory_cid1_apn
    if [ -n "$iccid" ] && [ -r "$cache" ]; then
        cached_apn=$(awk -F'|' -v ic="$iccid" '($1 "~") == (ic "~") && ($3+0)>=3 {print $2; exit}' "$cache" 2>/dev/null || true)
        if [ -n "$cached_apn" ]; then
            apn="$cached_apn"
            logger -t duydoan5g "Smart APN: using verified cached profile '$apn' for active SIM"
            return 0
        fi
    fi
    if [ -c "${AT_PORT:-}" ]; then
        cimi=$(safe_at_once "$AT_PORT" "AT+CIMI" 2>/dev/null) || return 0
        imsi=$(printf '%s\n' "$cimi" | awk '
            {
                gsub(/^[[:space:]]+|[[:space:]]+$/, "")
                if (/^(ERROR|\+CM[ES] ERROR)(:|[[:space:]]|$)/) bad=1
                sub(/^\+CIMI:[[:space:]]*/, "")
                if (/^[0-9]+$/ && length($0) >= 14 && length($0) <= 15) {
                    if (id != "" && (id "~") != ($0 "~")) bad=1
                    id=$0
                }
            }
            END { if (!bad && id != "") print id }
        ') || return 0
        [ -n "$imsi" ] || return 0
        # Query SPN for MVNO disambiguation only when auto_apn=1 (keeps legacy auto-lookup strictly 1 AT+CIMI call).
        [ "${auto_apn:-0}" = "1" ] && spn=$(safe_at_once "$AT_PORT" "AT+CSPN?" 2>/dev/null | sed -nE 's/.*\+CSPN:[[:space:]]*"([^"]+)".*/\1/p' | head -n 1 || true)
        mccmnc_apn=$(smart_mccmnc_default_apn "$imsi" "$spn")
        if [ -n "$mccmnc_apn" ] && [ "$mccmnc_apn" != "$apn" ]; then
            apn="$mccmnc_apn"
            logger -t duydoan5g "Smart APN: matched carrier MCC/MNC/SPN -> '$apn'"
        elif [ -n "${FACTORY_CID1_APN:-}" ] && { [ -z "$apn_raw" ] || [ "$apn_raw" = "auto" ]; }; then
            apn="$FACTORY_CID1_APN"
            logger -t duydoan5g "Smart APN: using factory CID1 APN -> '$apn'"
        fi
    fi
}

smart_record_golden_apn() {
    local iccid="${MODEM_ICCID:-}" cur_apn="${apn:-}" cache="/etc/config/doanduy_apn_cache.dat" tmp="" cnt=0
    [ -n "$iccid" ] && [ ${#iccid} -ge 15 ] && [ -n "$cur_apn" ] || return 0
    mkdir -p /etc/config "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
    (
        if command -v flock >/dev/null 2>&1; then
            _al=0; while ! flock -x -n 6 2>/dev/null; do _al=$((_al + 1)); [ "$_al" -ge 10 ] && exit 0; usleep 100000 2>/dev/null || sleep 1; done
        fi
        cnt=$(awk -F'|' -v ic="$iccid" -v a="$cur_apn" '($1 "~") == (ic "~") && ($2 "~") == (a "~") {print $3; exit}' "$cache" 2>/dev/null || echo 0)
        case "$cnt" in ''|*[!0-9]*) cnt=0 ;; esac
        [ "$cnt" -ge 10 ] && exit 0
        cnt=$((cnt + 1))
        tmp=$(umask 077 && mktemp /etc/config/.apn_cache.XXXXXX 2>/dev/null || true)
        [ -n "$tmp" ] || exit 0
        {
            [ -r "$cache" ] && awk -F'|' -v ic="$iccid" '($1 "~") != (ic "~")' "$cache" 2>/dev/null || true
            printf '%s|%s|%s\n' "$iccid" "$cur_apn" "$cnt"
        } > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$cache" || rm -f "$tmp" 2>/dev/null
    ) 6>"${WWAN_LOCK_DIR:-/var/lock}/doanduy_apn_cache.lock"
}

smart_classify_fail_cause() {
    LAST_FAIL_CAUSE="bearer_timeout"
    [ -c "${AT_PORT:-}" ] || return 0
    local _cp="" _ce=""
    _cp=$(probe_cpin_cmee)
    if is_cpin_no_sim "$_cp"; then
        LAST_FAIL_CAUSE="no_sim"
        return 0
    elif printf '%s' "$_cp" | grep -qi 'SIM PIN'; then
        LAST_FAIL_CAUSE="sim_pin"
        return 0
    elif printf '%s' "$_cp" | grep -qi 'SIM PUK'; then
        LAST_FAIL_CAUSE="sim_puk"
        return 0
    fi
    _ce=$(safe_at_once "$AT_PORT" "AT+CEER" 2>/dev/null || true)
    case "$(printf '%s' "$_ce" | tr 'A-Z' 'a-z')" in
        *unknown\ apn*|*missing\ or\ unknown\ apn*|*service\ option\ not\ subscribed*|*user\ authentication\ failed*)
            LAST_FAIL_CAUSE="apn_rejected" ;;
        *pdp\ type\ ipv4\ only*|*only\ ipv4*|*single\ address\ bearers*|*unknown\ pdp\ address*)
            LAST_FAIL_CAUSE="pdp_type_ipv4_only" ;;
        *illegal\ ms*|*illegal\ me*|*gprs\ services\ not\ allowed*|*eps\ services\ not\ allowed*)
            LAST_FAIL_CAUSE="reg_denied" ;;
        *no\ cell*|*insufficient\ resources*)
            LAST_FAIL_CAUSE="low_signal" ;;
    esac
    case "${QMI_LAST_START_CER:-}" in
        WDS_VERBOSE_CER:6:50|WDS_VERBOSE_CER:6:51) LAST_FAIL_CAUSE="pdp_type_ipv4_only" ;;
        WDS_VERBOSE_CER:6:27|WDS_VERBOSE_CER:6:28|WDS_VERBOSE_CER:6:33) LAST_FAIL_CAUSE="apn_rejected" ;;
    esac
}

dialer_disconnect_storm_check() {
    local sf="${WWAN_TMP_DIR:-/tmp}/doanduy_storm_${interface}.log" now="" recent="" cnt=0 tmp=""
    now=$(mono_uptime_s)
    tmp="${sf}.tmp.$$"
    (
        umask 077
        if [ -r "$sf" ]; then
            awk -v cut="$((now - 60))" '$1+0 >= cut' "$sf" 2>/dev/null
        fi
        printf '%s\n' "$now"
    ) > "$tmp" 2>/dev/null && mv -f "$tmp" "$sf" || rm -f "$tmp" 2>/dev/null
    cnt=$(wc -l < "$sf" 2>/dev/null || echo 0)
    [ "${cnt:-0}" -ge 3 ]
}

wait_for_sim_if_missing() {
    [ "$MODE" = "phone_dhcp" ] && return 1
    [ -c "${AT_PORT:-}" ] || return 1
    local _cp1="" _cp2="" _logged=0 _ticks=0 _sim_back=0 _streak_f="" _s_cnt=0 _s_since=0 _now_u=0
    _cp1=$(probe_cpin_cmee)
    if ! is_cpin_no_sim "$_cp1"; then
        rm -f "${WWAN_RUN_DIR}/sim_absent_${interface}" 2>/dev/null || true
        return 1
    fi
    _now_u=$(mono_uptime_s)
    _streak_f="${WWAN_RUN_DIR}/sim_absent_${interface}"
    if [ -r "$_streak_f" ]; then
        IFS='|' read -r _s_cnt _s_since < "$_streak_f" 2>/dev/null || true
    fi
    case "$_s_cnt" in ''|*[!0-9]*) _s_cnt=0 ;; esac
    case "$_s_since" in ''|*[!0-9]*) _s_since=$_now_u ;; esac
    [ "$_s_since" -eq 0 ] && _s_since=$_now_u
    _s_cnt=$((_s_cnt + 1))
    printf '%s|%s\n' "$_s_cnt" "$_s_since" > "$_streak_f" 2>/dev/null || true
    sleep 2
    [ "$STOP_REQ" = "0" ] || return 0
    _cp2=$(probe_cpin_cmee)
    if ! is_cpin_no_sim "$_cp2"; then
        rm -f "$_streak_f" 2>/dev/null || true
        return 1
    fi

    rm -f "$DIALING_FLAG" 2>/dev/null || true
    dd_phase_set "WAIT_SIM" "cme10_absent" "down" "down" "absent"
    sync_sim_status
    write_modem_meta
    proto_init_update "$IFNAME" 0
    proto_send_update "$interface"

    # Debounce park: REQUIRE >=3 consecutive NO_SIM observations over >=30s monotonic uptime (and NO upgrade_inhibit)!
    # If an auto profile has a live USB phone/hostless uplink waiting, yield to it instead of parking!
    if [ -n "${slot:-}" ]; then
        _sa_cgen=""
        command -v dd_netdev_card_gen >/dev/null 2>&1 && _sa_cgen=$(dd_netdev_card_gen "$IFNAME" 2>/dev/null || true)
        printf '%s|%s\n' "$(mono_uptime_s)" "$_sa_cgen" > "${WWAN_RUN_DIR}/sim_absent_slot_$(dd_slot_sane_key "$slot")" 2>/dev/null || true
    fi
    case "${user_device:-}" in
        ''|auto|AUTO)
            if command -v dd_lsusb_detect_wwan >/dev/null 2>&1 && dd_lsusb_detect_wwan 2>/dev/null | awk -F'|' -v s="${slot:-}" '$1!=s && ($5=="phone_dhcp" || $5=="hostless_dhcp") {found=1} END{exit !found}'; then
                logger -t duydoan5g "SIM absent on $slot ($interface); yielding auto profile to live USB phone/hostless uplink"
                reexec_on_vanish "force_redetect"
                return 0
            fi
            ;;
    esac
    _now_u=$(mono_uptime_s)
    if [ "${DOANDUY_DIALER_SKIP_PARK:-0}" != "1" ] && \
       [ ! -e "${WWAN_RUN_DIR}/upgrade_inhibit" ] && \
       [ "$_s_cnt" -ge 3 ] && [ $((_now_u - _s_since)) -ge 30 ] && \
       [ -r "${DOANDUY_STASH_LIB:-/usr/lib/doanduy_dialer_stash.sh}" ]; then
        . "${DOANDUY_STASH_LIB:-/usr/lib/doanduy_dialer_stash.sh}"
        dd_phase_set "PARKED" "no_sim" "down" "down" "absent"
        if dd_dialer_park_iface "$interface" "no_sim"; then
            sleep 5
            return 0
        fi
    fi

    while [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ] && [ -c "$AT_PORT" ]; do
        if [ "$_logged" -eq 0 ]; then
            logger -t duydoan5g "No SIM inserted on $IFNAME ($AT_PORT); idling dialer until SIM hot-insert"
            _logged=1
        fi
        _ticks=0
        while [ "$_ticks" -lt 15 ] && [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ]; do
            sleep 1
            _ticks=$((_ticks + 1))
        done
        [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ] && [ -c "$AT_PORT" ] || break
        case "${user_device:-}" in
            ''|auto|AUTO)
                if command -v dd_lsusb_detect_wwan >/dev/null 2>&1 && dd_lsusb_detect_wwan 2>/dev/null | awk -F'|' -v s="${slot:-}" '$1!=s && ($5=="phone_dhcp" || $5=="hostless_dhcp") {found=1} END{exit !found}'; then
                    logger -t duydoan5g "SIM absent on $slot ($interface); yielding auto profile to newly attached USB phone/hostless uplink"
                    reexec_on_vanish "force_redetect"
                    return 0
                fi
                ;;
        esac
        _cp2=$(probe_cpin_cmee)
        if printf '%s' "$_cp2" | grep -qiE '\+CPIN:[[:space:]]*(READY|SIM PIN|SIM PUK)'; then
            rm -f "$_streak_f" 2>/dev/null || true
            [ -n "${slot:-}" ] && rm -f "${WWAN_RUN_DIR}/sim_absent_slot_$(dd_slot_sane_key "$slot")" 2>/dev/null || true
            _sim_back=1
            break
        fi
        if is_cpin_no_sim "$_cp2"; then
            _now_u=$(mono_uptime_s)
            _s_cnt=$((_s_cnt + 1))
            printf '%s|%s\n' "$_s_cnt" "$_s_since" > "$_streak_f" 2>/dev/null || true
            sync_sim_status
            if [ "${DOANDUY_DIALER_SKIP_PARK:-0}" != "1" ] && \
               [ ! -e "${WWAN_RUN_DIR}/upgrade_inhibit" ] && \
               [ "$_s_cnt" -ge 3 ] && [ $((_now_u - _s_since)) -ge 30 ] && \
               [ -r "${DOANDUY_STASH_LIB:-/usr/lib/doanduy_dialer_stash.sh}" ]; then
                . "${DOANDUY_STASH_LIB:-/usr/lib/doanduy_dialer_stash.sh}"
                dd_phase_set "PARKED" "no_sim" "down" "down" "absent"
                if dd_dialer_park_iface "$interface" "no_sim"; then
                    sleep 5
                    return 0
                fi
            fi
        fi
    done
    if [ "$_sim_back" -eq 1 ] && [ "$STOP_REQ" = "0" ]; then
        logger -t duydoan5g "SIM detected on $IFNAME ($AT_PORT); resuming 5G dialer"
        # A newly inserted SIM must not inherit the previous SIM profile.
        apn="$configured_apn"
        MODEM_ICCID=""
        pre_dial_prepare
        smart_apn_resolve
    fi
    return 0
}

run_fm350_usb_dial() {
    local cid="$MODEM_PDP_IDX" active_cid="$MODEM_PDP_IDX" cgp v4 v6 gw4 gtdns_out dns4 dns6 dns_all sig last_sig=""
    logger -t duydoan5g "Starting FM350 USB static IP dialer on $IFNAME (pdp=$cid, APN=$apn)"
    while [ "$STOP_REQ" = "0" ] && [ -d "${WWAN_SYSFS:-/sys}/class/net/$IFNAME" ]; do
        wait_for_sim_if_missing && continue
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
            rm -f "$DIALING_FLAG" 2>/dev/null || true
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
            rm -f "$DIALING_FLAG" 2>/dev/null || true
            sleep 3
            continue
        fi
        [ -z "$v6" ] && ensure_dynamic_dhcpv6
        apply_carrier_ipv6_route_mtu ""
        logger -t duydoan5g "FM350 USB connected! IP: $v4, GW: $gw4, DNS: ${dns4:-fallback}, IPv6: ${v6:-dhcpv6}"

        local miss=0 miss4=0 had_v4=0 want_v4=1
        [ "$pdptype" = "ipv6" ] && want_v4=0
        [ -n "$v4" ] && had_v4=1
        while [ "$STOP_REQ" = "0" ] && [ -d "/sys/class/net/$IFNAME" ] && [ -c "${AT_PORT:-}" ]; do
            interruptible_sleep 15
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
            if [ "$want_v4" -eq 1 ] && [ "$had_v4" -eq 1 ] && [ -z "$v4" ]; then
                miss4=$((miss4 + 1))
                if [ "$miss4" -ge 3 ]; then
                    logger -t duydoan5g "FM350 USB lost IPv4 while IPv6 remained active on $IFNAME; reconnecting PDP"
                    break
                fi
            else
                miss4=0
                [ -n "$v4" ] && had_v4=1
            fi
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
                    smart_record_golden_apn 2>/dev/null || true
                    [ -z "$v6" ] && ensure_dynamic_dhcpv6
                    last_sig="$sig"
                fi
            fi
        done
        if [ "$STOP_REQ" = "0" ]; then
            mark_last_ip_dropped 2>/dev/null || true
            proto_init_update "$IFNAME" 0
            proto_send_update "$interface"
            sleep 3
        fi
    done
    reexec_on_vanish
}

# [VERIFIED-GOLDEN: r201-intel-xmm-l860-l850-dialer | 2026-12-18 | DO NOT MODIFY UNLESS TARGETED]
_resolve_xmm_usb_channels() {
    local _uroot="" _ifd="" _ifn_hex="" _bcls="" _bsub="" _t="" _p="" _acm_pairs="" _ncm_idx=0
    local _p06="" _p04="" _p08="" _p00="" _pother="" _alt="" _idx=0 _pair="" _pif=""
    XMM_DIAL_PORT=""; XMM_CTRL_PORT=""; XMM_NCM_IDX="0"
    if [ "$NET_DRV" = "iosm" ]; then
        local _is_slot="" _is_cands="" _is_csys="" _is_cslot="" _is_first=""
        _is_slot=$(netdev_slot "$IFNAME" 2>/dev/null || true)
        for _p in "${DOANDUY_DEV_ROOT:-/dev}/${IFNAME}at"* "${DOANDUY_DEV_ROOT:-/dev}"/wwan*at* "${CTRL_DEV:-}" "${AT_PORT:-}"; do
            [ -n "$_p" ] && [ -c "$_p" ] || continue
            case " $_is_cands " in *" $_p "*) continue ;; esac
            _is_csys=$(control_sysfs "$_p" 2>/dev/null || true)
            _is_cslot=""
            [ -n "$_is_csys" ] && _is_cslot=$(physical_slot "$_is_csys" 2>/dev/null || physical_slot "$_is_csys/device" 2>/dev/null || true)
            if [ -z "$_is_slot" ] || [ -z "$_is_csys" ] || [ "$_is_cslot" = "$_is_slot" ]; then
                _is_cands="${_is_cands} $_p"
                [ -n "$_is_first" ] || _is_first="$_p"
            fi
        done
        for _p in $_is_cands; do
            if SAFE_AT_TIMEOUT=2 safe_at_once "$_p" "AT" 2>/dev/null | grep -q "OK"; then
                XMM_CTRL_PORT="$_p"
                break
            fi
        done
        [ -c "${XMM_CTRL_PORT:-}" ] || XMM_CTRL_PORT="$_is_first"
        XMM_DIAL_PORT="$XMM_CTRL_PORT"
        AT_PORT="$XMM_CTRL_PORT"
        [ -c "${CTRL_DEV:-}" ] || CTRL_DEV="$XMM_CTRL_PORT"
        write_modem_meta
        return 0
    fi
    _uroot=$(find_usb_root_for_netdev 2>/dev/null || true)
    if [ -n "$_uroot" ] && [ -d "$_uroot" ]; then
        for _ifd in $(for _cand in "$_uroot"/*:*; do [ -d "$_cand" ] && printf "%s %s\n" "${_cand##*.}" "$_cand"; done 2>/dev/null | sort -n | awk '{print $2}'); do
            [ -d "$_ifd" ] && [ -r "$_ifd/bInterfaceClass" ] || continue
            _bcls=$(tr "A-F" "a-f" < "$_ifd/bInterfaceClass" 2>/dev/null | tr -d " \r\n" || true)
            _bsub=$(tr "A-F" "a-f" < "$_ifd/bInterfaceSubClass" 2>/dev/null | tr -d " \r\n" || true)
            _ifn_hex=$(tr "A-F" "a-f" < "$_ifd/bInterfaceNumber" 2>/dev/null | tr -d " \r\n" || true)
            if [ "$_bcls" = "02" ] && [ "$_bsub" = "02" ]; then
                for _t in $(find "$_ifd" -maxdepth 3 \( -name "ttyACM[0-9]*" -o -name "ttyUSB[0-9]*" \) 2>/dev/null | sort); do
                    if [ -e "${DOANDUY_DEV_ROOT:-/dev}/${_t##*/}" ]; then
                        _acm_pairs="${_acm_pairs} ${_ifn_hex:-ff}:${DOANDUY_DEV_ROOT:-/dev}/${_t##*/}"
                    fi
                done
            elif [ "$_bcls" = "02" ] && [ "$_bsub" = "0d" ]; then
                if [ -n "${IFNAME:-}" ] && [ -d "$_ifd/net/$IFNAME" ]; then
                    XMM_NCM_IDX="$_ncm_idx"
                fi
                _ncm_idx=$((_ncm_idx + 1))
            fi
        done
    fi
    for _pair in $_acm_pairs; do
        _pif="${_pair%%:*}"
        _p="${_pair#*:}"
        if [ "$_idx" -eq 0 ]; then
            XMM_DIAL_PORT="$_p"
        else
            case "$_pif" in
                06) _p06="${_p06} ${_p}" ;;
                04) _p04="${_p04} ${_p}" ;;
                08) _p08="${_p08} ${_p}" ;;
                00) _p00="${_p00} ${_p}" ;;
                *)  _pother="${_pother} ${_p}" ;;
            esac
        fi
        _idx=$((_idx + 1))
    done
    _alt="${_p06} ${_p04} ${_p08} ${_p00} ${_pother}"
    [ -c "${XMM_DIAL_PORT:-}" ] || XMM_DIAL_PORT="$AT_PORT"
    for _p in $_alt; do
        if [ -c "$_p" ] && [ "$_p" != "$XMM_DIAL_PORT" ]; then
            if SAFE_AT_TIMEOUT=2 safe_at_once "$_p" "AT" 2>/dev/null | grep -q "OK"; then
                XMM_CTRL_PORT="$_p"
                break
            fi
        fi
    done
    [ -c "${XMM_CTRL_PORT:-}" ] || XMM_CTRL_PORT="$XMM_DIAL_PORT"
    AT_PORT="$XMM_CTRL_PORT"
    write_modem_meta
}

_xmm_pre_dial_teardown() {
    local _cid="${user_pdp_index:-${MODEM_PDP_IDX:-1}}" _lk=""
    case "$_cid" in ''|*[!0-9]*) _cid=1 ;; esac
    _resolve_xmm_usb_channels
    if [ "$NET_DRV" != "iosm" ] && [ -c "${XMM_DIAL_PORT:-}" ]; then
        if command -v dd_at_lock_file_for_port >/dev/null 2>&1; then
            _lk=$(dd_at_lock_file_for_port "$XMM_DIAL_PORT")
        else
            _lk="${WWAN_LOCK_DIR:-/var/lock}/modem_at.lock"
        fi
        (
            if command -v flock >/dev/null 2>&1; then
                _wi=0; while ! flock -x -n 9 2>/dev/null; do _wi=$((_wi + 1)); [ "$_wi" -ge 15 ] && exit 1; usleep 200000 2>/dev/null || sleep 1; done
            fi
            _MODEM_AT_LOCKED=1 MODEM_EXPECTED_FD9_LOCK="$_lk" run_to 6 sh -c '
                stty -F "$1" 115200 raw -hupcl -echo 2>/dev/null || true
                sleep 1
                printf "+++" > "$1" 2>/dev/null || true
                sleep 1
                printf "ATH\r" > "$1" 2>/dev/null || true
            ' _ "$XMM_DIAL_PORT" >/dev/null 2>&1 || true
        ) 9>"$_lk" 2>/dev/null || true
    fi
    [ -c "${XMM_CTRL_PORT:-}" ] || return 0
    SAFE_AT_TIMEOUT=3 safe_at_once "$XMM_CTRL_PORT" "AT+CGACT=0,$_cid" >/dev/null 2>&1 || true
    [ "$_cid" != "1" ] && SAFE_AT_TIMEOUT=3 safe_at_once "$XMM_CTRL_PORT" "AT+CGACT=0,1" >/dev/null 2>&1 || true
}

parse_cgcontrdp_info() {
    printf '%s\n' "$1" | tr -d '\r' | awk '
        function valid_o4(a, b, c, d) {
            return (a ~ /^[0-9]+$/ && b ~ /^[0-9]+$/ && c ~ /^[0-9]+$/ && d ~ /^[0-9]+$/ &&
                    a+0 <= 255 && b+0 <= 255 && c+0 <= 255 && d+0 <= 255)
        }
        function byte_bits(x,   k, cnt, p) {
            cnt = 0; p = 128
            while (p >= 1) {
                if (x >= p) { cnt++; x -= p } else break
                p = int(p / 2)
            }
            return cnt
        }
        function mask4_to_plen(m1, m2, m3, m4,   b1, b2, b3, b4) {
            b1 = byte_bits(m1+0); if (b1 < 8 && (m2+0 != 0 || m3+0 != 0 || m4+0 != 0)) return 24
            b2 = byte_bits(m2+0); if (b2 < 8 && (m3+0 != 0 || m4+0 != 0)) return 24
            b3 = byte_bits(m3+0); if (b3 < 8 && m4+0 != 0) return 24
            b4 = byte_bits(m4+0)
            return b1 + b2 + b3 + b4
        }
        function is_global_v6(s,   low) {
            low = tolower(s)
            return (s ~ /^[0-9A-Fa-f:]+:[0-9A-Fa-f:]+$/ && index(s, ":::") == 0 &&
                    low != "::" && low !~ /^fe[89ab]/ && low !~ /^ff/ && low !~ /^[0:]+$/)
        }
        function dot16_to_v6(arr, off, allow_ll,   i, ok, nz) {
            ok = 1; nz = 0
            for (i = 1; i <= 16; i++) {
                if (arr[off+i] !~ /^[0-9]+$/ || arr[off+i]+0 > 255) { ok = 0; break }
                if ((allow_ll || i <= 8) && arr[off+i]+0 != 0) nz = 1
            }
            if (!ok || !nz || arr[off+1]+0 == 255) return ""
            if (!allow_ll && arr[off+1]+0 == 254 && arr[off+2]+0 >= 128 && arr[off+2]+0 <= 191) return ""
            return sprintf("%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x:%02x%02x",
                arr[off+1]+0,arr[off+2]+0,arr[off+3]+0,arr[off+4]+0,arr[off+5]+0,arr[off+6]+0,arr[off+7]+0,arr[off+8]+0,
                arr[off+9]+0,arr[off+10]+0,arr[off+11]+0,arr[off+12]+0,arr[off+13]+0,arr[off+14]+0,arr[off+15]+0,arr[off+16]+0)
        }
        function add_dns_tok(t,   n, o, cand6) {
            gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", t)
            if (t == "" || t == "0.0.0.0" || t == "::") return
            n = split(t, o, ".")
            if (n == 4 && valid_o4(o[1], o[2], o[3], o[4])) {
                dns = (dns == "" ? t : dns " " t)
                return
            }
            if (n == 16) {
                cand6 = dot16_to_v6(o, 0)
                if (cand6 != "") dns = (dns == "" ? cand6 : dns " " cand6)
                return
            }
            if (is_global_v6(t)) dns = (dns == "" ? t : dns " " t)
        }
        /\+CGCONTRDP:/ {
            line = $0
            sub(/^.*\+CGCONTRDP:[[:space:]]*/, "", line)
            nf = 0; cur = ""; inq = 0
            for (i = 1; i <= length(line); i++) {
                c = substr(line, i, 1)
                if (c == "\"") { inq = !inq }
                else if (c == "," && !inq) { f[++nf] = cur; cur = "" }
                else { cur = cur c }
            }
            f[++nf] = cur
            for (i = 1; i <= nf; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", f[i])
            loc = f[4]
            if (loc != "") {
                split(loc, sp, /[[:space:]]+/)
                addr_part = sp[1]
                cidr_p = ""
                if (index(addr_part, "/") > 0) {
                    cidr_p = substr(addr_part, index(addr_part, "/") + 1)
                    addr_part = substr(addr_part, 1, index(addr_part, "/") - 1)
                }
                nd = split(addr_part, o, ".")
                if (nd == 8 && valid_o4(o[1], o[2], o[3], o[4]) && valid_o4(o[5], o[6], o[7], o[8])) {
                    cand4 = o[1] "." o[2] "." o[3] "." o[4]
                    if (cand4 != "0.0.0.0" && v4 == "") {
                        v4 = cand4
                        pl = mask4_to_plen(o[5], o[6], o[7], o[8])
                        m4 = (pl >= 1 && pl <= 32) ? pl : 24
                    }
                } else if (nd == 4 && valid_o4(o[1], o[2], o[3], o[4])) {
                    cand4 = o[1] "." o[2] "." o[3] "." o[4]
                    if (cand4 != "0.0.0.0" && v4 == "") {
                        v4 = cand4
                        m4 = (cidr_p ~ /^[0-9]+$/ && cidr_p+0 >= 1 && cidr_p+0 <= 32) ? (cidr_p+0) : 24
                    }
                } else if (nd == 32 || nd == 16) {
                    cand6 = dot16_to_v6(o, 0)
                    if (cand6 != "" && v6 == "") { v6 = cand6; m6 = 64 }
                } else if (is_global_v6(addr_part) && v6 == "") {
                    v6 = addr_part
                    m6 = (cidr_p ~ /^[0-9]+$/ && cidr_p+0 >= 1 && cidr_p+0 <= 128) ? (cidr_p+0) : 64
                }
            }
            gw = (nf >= 5) ? f[5] : ""
            if (gw != "") {
                nd = split(gw, gwo, ".")
                if (nd == 4 && valid_o4(gwo[1], gwo[2], gwo[3], gwo[4]) && gw != "0.0.0.0") {
                    if (gw4 == "") gw4 = gw
                } else if (nd == 16) {
                    candgw6 = dot16_to_v6(gwo, 0, 1)
                    if (candgw6 != "" && gw6 == "") gw6 = candgw6
                } else if (gw ~ /^[0-9A-Fa-f:]+:[0-9A-Fa-f:]+$/ && gw != "::" && gw !~ /^[0:]+$/) {
                    if (gw6 == "") gw6 = gw
                }
            }
            if (nf >= 6) add_dns_tok(f[6])
            if (nf >= 7) add_dns_tok(f[7])
            for (i = 10; i <= nf; i++) {
                if (f[i] ~ /^[0-9]+$/ && f[i]+0 >= 1280 && f[i]+0 <= 1500) mtu = f[i]+0
            }
        }
        END {
            if (v4 != "" && gw4 == v4) gw4 = ""
            if (v4 != "" && m4 == 32 && gw4 != "") {
                split(v4, a4, "."); split(gw4, g4, ".")
                if (a4[1] == g4[1] && a4[2] == g4[2] && a4[3] == g4[3]) m4 = 24
                else gw4 = ""
            }
            printf "%s|%s|%s|%s|%s|%s|%s|%s\n", v4, m4, gw4, v6, m6, gw6, dns, mtu
        }
    '
}

extract_xdns_servers() {
    local _xd_lines="" _xd_v4="" _xd_v6="" _xd_out=""
    _xd_lines=$(printf '%s\n' "$1" | tr -d '\r' | awk '/\+XDNS:/ { sub(/^.*\+XDNS:[[:space:]]*/, ""); print }')
    [ -n "$_xd_lines" ] || return 0
    _xd_v4=$(printf '%s\n' "$_xd_lines" | tr '," \t' '\n' | awk '
        /^[0-9.]+$/ && $0 != "0.0.0.0" {
            n = split($0, o, "."); ok = (n == 4)
            for (i = 1; i <= 4; i++) if (o[i] !~ /^[0-9]+$/ || length(o[i]) > 3 || o[i] + 0 > 255) ok = 0
            if (ok) printf "%s ", $0
        }
    ')
    _xd_v6=$(parse_global_ipv6_tokens "$_xd_lines" | tr -d '\r' | awk '{printf "%s ", $0}')
    _xd_out="${_xd_v4}${_xd_v6}"
    printf '%s' "${_xd_out% }"
}

run_xmm_usb_dial() {
    local cid="${MODEM_PDP_IDX:-1}" pdp_str="IPV4V6" auth_num="0" cgp rdp v4 m4 gw4 v6 m6 gw6 rdp_dns rdp_mtu xdns_out dns_all sig last_sig="" _cgdata_out=""
    case "$pdptype" in
        ip|ipv4) pdp_str="IP" ;;
        ipv6)    pdp_str="IPV6" ;;
    esac
    auth_num=$(at_auth_num)
    _resolve_xmm_usb_channels
    if [ "$NET_DRV" = "iosm" ]; then
        logger -t duydoan5g "Starting Intel XMM PCIe (iosm) dialer on $IFNAME (ctrl=${XMM_CTRL_PORT}, pdp=$cid/$pdp_str, APN=$apn)"
    else
        logger -t duydoan5g "Starting Intel XMM NCM dialer on $IFNAME (dial=${XMM_DIAL_PORT}, ctrl=${XMM_CTRL_PORT}, ncm=/USBHS/NCM/${XMM_NCM_IDX}, pdp=$cid/$pdp_str, APN=$apn)"
    fi
    while [ "$STOP_REQ" = "0" ] && [ -d "${WWAN_SYSFS:-/sys}/class/net/$IFNAME" ]; do
        wait_for_sim_if_missing && continue
        _resolve_xmm_usb_channels
        [ -c "${XMM_DIAL_PORT:-}" ] || { interruptible_sleep 3; continue; }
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
        if [ "$NET_DRV" = "iosm" ]; then
            dd_phase_set "DIAL" "xmm_pcie_connect"
            safe_at_once "$XMM_CTRL_PORT" "AT+CGACT=0,$cid" >/dev/null 2>&1 || true
        else
            dd_phase_set "DIAL" "xmm_ncm_connect"
            # Reset any previous session cleanly (including wedged raw-data XMM_DIAL_PORT when distinct from XMM_CTRL_PORT)
            if ! SAFE_AT_TIMEOUT=2 safe_at_once "$XMM_DIAL_PORT" "AT" 2>/dev/null | grep -q "OK"; then
                _xmm_pre_dial_teardown
            else
                safe_at_once "$XMM_CTRL_PORT" "AT+CGACT=0,$cid" >/dev/null 2>&1 || true
                [ "$cid" != "1" ] && safe_at_once "$XMM_CTRL_PORT" "AT+CGACT=0,1" >/dev/null 2>&1 || true
            fi
        fi
        safe_at_once "$XMM_CTRL_PORT" "AT+CMEE=2" >/dev/null 2>&1 || true
        if ! safe_at_once "$XMM_CTRL_PORT" "AT+COPS?" | grep -qE "\+COPS:[[:space:]]*[0-9]+,[0-9]+,\"[^\"]+\""; then
            safe_at_once "$XMM_CTRL_PORT" "AT+COPS=0" >/dev/null 2>&1 || true
        fi
        safe_at_once "$XMM_CTRL_PORT" "AT+CGPIAF=1,0,0,0" >/dev/null 2>&1 || true
        safe_at_once "$XMM_CTRL_PORT" "AT+CGDCONT=$cid,\"$pdp_str\",\"$apn\"" >/dev/null 2>&1 || true
        if [ -n "$username$password" ]; then
            safe_at_once "$XMM_CTRL_PORT" "AT+XGAUTH=$cid,$auth_num,\"$username\",\"$password\"" >/dev/null 2>&1 || true
        else
            safe_at_once "$XMM_CTRL_PORT" "AT+XGAUTH=$cid,0,\"\",\"\"" >/dev/null 2>&1 || true
        fi
        case "$pdp_str" in
            IP)     safe_at_once "$XMM_CTRL_PORT" "AT+XDNS=$cid,1" >/dev/null 2>&1 || true ;;
            IPV6)   safe_at_once "$XMM_CTRL_PORT" "AT+XDNS=$cid,2" >/dev/null 2>&1 || true ;;
            *)
                if ! safe_at_once "$XMM_CTRL_PORT" "AT+XDNS=$cid,3" 2>/dev/null | grep -q "OK"; then
                    safe_at_once "$XMM_CTRL_PORT" "AT+XDNS=$cid,1" >/dev/null 2>&1 || true
                    safe_at_once "$XMM_CTRL_PORT" "AT+XDNS=$cid,2" >/dev/null 2>&1 || true
                fi
                ;;
        esac
        safe_at_once "$XMM_CTRL_PORT" "AT+CGACT=1,$cid" >/dev/null 2>&1 || true
        AT_DIAL_ACTIVE=1
        # MUST query AT+CGCONTRDP / AT+CGPADDR and AT+XDNS? BEFORE AT+CGDATA="M-RAW_IP" puts /USBCDC/0 into CONNECT data state!
        v4=""; m4="24"; gw4=""; v6=""; m6="64"; gw6=""; rdp_dns=""; rdp_mtu=""
        local _xt=0
        while [ "$_xt" -lt 5 ] && [ "$STOP_REQ" = "0" ]; do
            if [ "$NET_DRV" = "iosm" ]; then
                rdp=$(safe_at_once "$XMM_CTRL_PORT" "AT+CGCONTRDP=$cid")
                if [ -n "$rdp" ]; then
                    IFS='|' read -r v4 m4 gw4 v6 m6 gw6 rdp_dns rdp_mtu <<EOF_XMM_RDP
$(parse_cgcontrdp_info "$rdp")
EOF_XMM_RDP
                fi
            fi
            if [ -z "$v4" ] || { [ "$pdp_str" != "IP" ] && [ -z "$v6" ]; }; then
                cgp=$(safe_at_once "$XMM_CTRL_PORT" "AT+CGPADDR=$cid")
                [ -n "$v4" ] || v4=$(extract_cgpaddr_ipv4 "$cgp")
                [ -n "$v6" ] || v6=$(extract_cgpaddr_ipv6 "$cgp")
            fi
            case "$v4" in 0.0.0.0) v4="" ;; esac
            case "$v6" in [Ff][Ee]80*) v6="" ;; esac
            { [ -n "$v4" ] || [ -n "$v6" ]; } && break
            _xt=$((_xt + 1)); interruptible_sleep 2
        done
        if [ -z "$v4" ] && [ -z "$v6" ]; then
            logger -t duydoan5g "Intel XMM PDP $cid did not yield IPv4/IPv6 address yet on $IFNAME; retrying"
            rm -f "$DIALING_FLAG" 2>/dev/null || true
            interruptible_sleep 4
            continue
        fi
        [ -n "$m4" ] || m4="24"
        [ -n "$m6" ] || m6="64"
        xdns_out=$(safe_at_once "$XMM_CTRL_PORT" "AT+XDNS?")
        dns_all=$(extract_xdns_servers "$xdns_out")
        [ -n "$rdp_dns" ] && dns_all="${rdp_dns}${dns_all:+ $dns_all}"
        if [ "$NET_DRV" != "iosm" ]; then
            safe_at_once "$XMM_DIAL_PORT" "AT+XDATACHANNEL=1,1,\"/USBCDC/0\",\"/USBHS/NCM/${XMM_NCM_IDX}\",2,$cid" >/dev/null 2>&1 || true
            _cgdata_out=$(SAFE_AT_TIMEOUT=8 safe_at_once "$XMM_DIAL_PORT" "AT+CGDATA=\"M-RAW_IP\",$cid" 2>/dev/null || true)
            if ! printf '%s' "$_cgdata_out" | grep -qiE 'CONNECT|OK' || printf '%s' "$_cgdata_out" | grep -qiE '(^|[^A-Z])(ERROR|\+CME ERROR)'; then
                logger -t duydoan5g "Intel XMM AT+CGDATA M-RAW_IP failed/rejected on $XMM_DIAL_PORT; recovering and retrying"
                _xmm_pre_dial_teardown
                rm -f "$DIALING_FLAG" 2>/dev/null || true
                interruptible_sleep 3
                continue
            fi
        elif [ -n "$rdp_mtu" ] && [ "$rdp_mtu" -ge 1280 ] 2>/dev/null && [ "$rdp_mtu" -le "$mtu" ] 2>/dev/null; then
            ip link set dev "$IFNAME" mtu "$rdp_mtu" 2>/dev/null || true
        fi
        ip link set dev "$IFNAME" arp off up 2>/dev/null || true
        if [ -n "$v4" ] && [ -z "$gw4" ] && [ "$m4" != "32" ]; then
            gw4="${v4%.*}.1"; [ "$gw4" = "$v4" ] && gw4="${v4%.*}.2"
        fi
        if publish_netifd_up "$v4" "$m4" "$gw4" "$v6" "$m6" "$gw6" "$dns_all" "$rdp_mtu"; then
            last_sig="${v4}/${m4}|${gw4}|${v6}/${m6}"
            smart_record_golden_apn 2>/dev/null || true
            rm -f "$DIALING_FLAG" 2>/dev/null || true
        else
            rm -f "$DIALING_FLAG" 2>/dev/null || true
            interruptible_sleep 3
            continue
        fi
        if [ "$pdp_str" != "IP" ]; then
            ensure_dynamic_dhcpv6
            command -v rdisc6 >/dev/null 2>&1 && { rdisc6 -1 -w 2000 -r 1 "$IFNAME" >/dev/null 2>&1 || true; }
        fi
        apply_carrier_ipv6_route_mtu "$gw6" "$rdp_mtu"
        logger -t duydoan5g "Intel XMM ($MODEM_VENDOR/$MODEM_PLATFORM/$NET_DRV) connected on $IFNAME! IP: ${v4:-none}/${m4}, IPv6: ${v6:-dhcpv6}, GW: ${gw4:-none}, DNS: ${dns_all:-fallback}, Ctrl: ${XMM_CTRL_PORT}"
        local _xmiss=0
        while [ "$STOP_REQ" = "0" ] && [ -d "${WWAN_SYSFS:-/sys}/class/net/$IFNAME" ]; do
            interruptible_sleep 15
            [ "$STOP_REQ" = "0" ] || break
            detach_bridge_master
            ip link set dev "$IFNAME" arp off 2>/dev/null || true
            clamp_mtu
            # Poll AT+CGPADDR on PCIe iosm (packetized WWAN AT port) or when USB has a dedicated secondary control port distinct from XMM_DIAL_PORT!
            if [ -c "${XMM_CTRL_PORT:-}" ] && { [ "$NET_DRV" = "iosm" ] || [ "$XMM_CTRL_PORT" != "$XMM_DIAL_PORT" ]; }; then
                cgp=$(safe_at_once "$XMM_CTRL_PORT" "AT+CGPADDR=$cid")
                [ -n "$cgp" ] || continue
                v4=""; m4="24"; gw4=""; v6=""; m6="64"; gw6=""; rdp_dns=""; rdp_mtu=""
                if [ "$NET_DRV" = "iosm" ]; then
                    rdp=$(safe_at_once "$XMM_CTRL_PORT" "AT+CGCONTRDP=$cid")
                    if [ -n "$rdp" ]; then
                        IFS='|' read -r v4 m4 gw4 v6 m6 gw6 rdp_dns rdp_mtu <<EOF_XMM_RDP2
$(parse_cgcontrdp_info "$rdp")
EOF_XMM_RDP2
                    fi
                fi
                [ -n "$v4" ] || v4=$(extract_cgpaddr_ipv4 "$cgp")
                [ -n "$v6" ] || v6=$(extract_cgpaddr_ipv6 "$cgp")
                case "$v4" in 0.0.0.0) v4="" ;; esac
                case "$v6" in [Ff][Ee]80*) v6="" ;; esac
                if [ -z "$v4" ] && [ -z "$v6" ]; then
                    _xmiss=$((_xmiss + 1))
                    if [ "$_xmiss" -ge 3 ]; then
                        logger -t duydoan5g "Intel XMM PDP $cid lost IP on $IFNAME; reconnecting"
                        break
                    fi
                    continue
                fi
                _xmiss=0
                [ -n "$m4" ] || m4="24"
                [ -n "$m6" ] || m6="64"
                if [ -n "$v4" ] && [ -z "$gw4" ] && [ "$m4" != "32" ]; then
                    gw4="${v4%.*}.1"; [ "$gw4" = "$v4" ] && gw4="${v4%.*}.2"
                elif [ -z "$v4" ]; then
                    gw4=""
                fi
                sig="${v4}/${m4}|${gw4}|${v6}/${m6}"
                if [ -n "${v4}${v6}" ] && [ "$sig" != "$last_sig" ]; then
                    xdns_out=$(safe_at_once "$XMM_CTRL_PORT" "AT+XDNS?")
                    dns_all=$(extract_xdns_servers "$xdns_out")
                    [ -n "$rdp_dns" ] && dns_all="${rdp_dns}${dns_all:+ $dns_all}"
                    publish_netifd_up "$v4" "$m4" "$gw4" "$v6" "$m6" "$gw6" "$dns_all" "$rdp_mtu" && last_sig="$sig"
                fi
            elif [ ! -c "${XMM_DIAL_PORT:-}" ]; then
                break
            fi
        done
        if [ "$STOP_REQ" = "0" ]; then
            mark_last_ip_dropped 2>/dev/null || true
            proto_init_update "$IFNAME" 0
            proto_send_update "$interface"
            interruptible_sleep 3
        fi
    done
    reexec_on_vanish
}
# [/VERIFIED-GOLDEN]

run_at_dhcp_monitor() {
    if [ "$MODE" != "phone_dhcp" ] && { [ "${LSUSB_HOSTLESS_DHCP:-0}" != "1" ] || [ -c "${AT_PORT:-}" ]; }; then
        wait_for_sim_if_missing || true
        [ "$STOP_REQ" = "0" ] && [ -n "$(uci -q get "network.${interface}" 2>/dev/null || true)" ] || return 0
        at_dial_activate
    fi
    [ "$STOP_REQ" = "0" ] && [ -n "$(uci -q get "network.${interface}" 2>/dev/null || true)" ] || return 0
    detach_bridge_master
    ip link set dev "$IFNAME" mtu "$mtu" 2>/dev/null || true
    ip link set dev "$IFNAME" up 2>/dev/null || true
    touch "$DIALING_FLAG" 2>/dev/null || true
    dd_phase_set "DIAL" "dhcp_monitor"

    local check_cid="$MODEM_PDP_IDX" is_auto=0 had_initial_at=0 at_boot_retries=0 want_v4=1 want_v6=0 pdp_miss=0 dhcp_no_ip_ticks=0 cgp v4 v6 cur_sig last_sig="" prev_carrier="" cur_carrier=""
    local _init_ifidx="" _cur_ifidx="" _init_cgen="" _cur_cgen="" _udhcpc_seq=0 _cur_dh_tok="" _safe_if="" _tok_f="" _lease_f="" _swapped=0
    _safe_if=$(printf '%s' "$interface" | tr -cd 'A-Za-z0-9_.-')
    _tok_f="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_active_tok_${_safe_if}"
    _lease_f="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_lease_${_safe_if}"
    [ -r "${WWAN_SYSFS:-/sys}/class/net/${IFNAME}/ifindex" ] && _init_ifidx=$(tr -cd '0-9' < "${WWAN_SYSFS:-/sys}/class/net/${IFNAME}/ifindex" 2>/dev/null || true)
    command -v dd_netdev_card_gen >/dev/null 2>&1 && _init_cgen=$(dd_netdev_card_gen "$IFNAME" 2>/dev/null || true)
    [ -c "${AT_PORT:-}" ] && had_initial_at=1
    case "$pdptype" in
        ip|ipv4) want_v6=0 ;;
        ipv6)    want_v4=0; want_v6=1 ;;
        *)       want_v6=1 ;;
    esac
    if [ "$want_v6" = "1" ] && command -v rdisc6 >/dev/null 2>&1; then
        rdisc6 -1 -w 2000 -r 1 "$IFNAME" >/dev/null 2>&1 || true
    fi
    [ "$MODEM_VENDOR" = "simcom" ] && [ "$MODEM_PLATFORM" = "qualcomm" ] && check_cid="6"
    [ "$MODEM_VENDOR" = "neoway" ] && check_cid="1"
    if [ "$MODE" = "phone_dhcp" ] || [ "${LSUSB_HOSTLESS_DHCP:-0}" = "1" ] || [ "$MODEM_VENDOR" = "openluat" ] || { [ "$MODEM_VENDOR" = "huawei" ] && { [ "$MODEM_PLATFORM" = "unisoc" ] || [ "${USB_PID:-}" = "14db" ] || [ "${USB_PID:-}" = "14dc" ]; }; }; then
        if [ "$MODE" != "phone_dhcp" ] && [ "${LSUSB_HOSTLESS_DHCP:-0}" = "1" ]; then
            logger -t duydoan5g "[LSUSB] Card DHCP 4G trên $IFNAME (${USB_VID:-}:${USB_PID:-}) chạy chế độ Hostless Auto-DHCP (không dùng cổng AT)"
        fi
        is_auto=1
    fi

    if [ "$want_v4" = "0" ] && [ "$want_v6" = "1" ]; then
        proto_init_update "$IFNAME" 1
        proto_send_update "$interface" || true
        dd_phase_set "ONLINE" "connected"
        rm -f "$DIALING_FLAG" 2>/dev/null || true
    fi

    # Spawn separate dynamic ${interface}_6 dhcpv6 child instead of running odhcp6c on the same INTERFACE (prevents IPv4/IPv6 wipeout!)
    [ "$want_v6" = "1" ] && ensure_dynamic_dhcpv6

    while [ "$STOP_REQ" = "0" ] && [ -d "${WWAN_SYSFS:-/sys}/class/net/$IFNAME" ]; do
        if [ "$is_auto" != "1" ] && [ "$had_initial_at" = "1" ] && [ ! -c "${AT_PORT:-}" ]; then
            break
        fi
        if command -v dd_netdev_owned_by_other_uci >/dev/null 2>&1 && dd_netdev_owned_by_other_uci "$IFNAME" "$interface"; then
            logger -t duydoan5g "Yielding $IFNAME on $interface — another UCI interface or dialer now owns it"
            _swapped=1
            break
        fi
        if [ "$want_v4" = "1" ] && { [ -z "$UDHCPC_PID" ] || ! kill -0 "$UDHCPC_PID" 2>/dev/null; }; then
            if [ -n "$UDHCPC_PID" ] && command -v dd_revoke_dhcp4_client >/dev/null 2>&1; then
                if ! dd_revoke_dhcp4_client; then
                    interruptible_sleep 1
                    continue
                fi
            fi
            _udhcpc_seq=$((_udhcpc_seq + 1))
            _cur_dh_tok="${DIALER_GEN:-0}_u${_udhcpc_seq}"
            _cb_lk="${WWAN_LOCK_DIR:-/var/lock}/duydoan5g_dhcp_cb_${_safe_if}.lock"
            mkdir -p "${WWAN_RUN_DIR:-/var/run/doanduy}" "${WWAN_LOCK_DIR:-/var/lock}" 2>/dev/null || true
            if ! (
                if command -v flock >/dev/null 2>&1; then
                    { command exec 6>>"$_cb_lk"; } 2>/dev/null || exit 1
                    _wi=0
                    while ! flock -x -n 6 2>/dev/null; do
                        _wi=$((_wi + 1))
                        [ "$_wi" -ge 30 ] && exit 1
                        usleep 100000 2>/dev/null || sleep 1
                    done
                fi
                rm -f "$_lease_f" 2>/dev/null || true
                printf '%s\n' "$_cur_dh_tok" > "${_tok_f}.tmp.$$" 2>/dev/null && mv -f "${_tok_f}.tmp.$$" "$_tok_f" 2>/dev/null || { rm -f "${_tok_f}.tmp.$$" 2>/dev/null || true; exit 1; }
                exit 0
            ); then
                interruptible_sleep 1
                continue
            fi
            DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE="$interface" DUYDOAN5G_NETDEV="$IFNAME" DUYDOAN5G_GEN="${DIALER_GEN:-0}" DUYDOAN5G_DHCP_TOKEN="$_cur_dh_tok" DUYDOAN5G_IFINDEX="$_init_ifidx" DUYDOAN5G_METRIC="${metric:-10}" INTERFACE="$interface" /sbin/udhcpc -f -p "$UDHCPC_PID_FILE" -i "$IFNAME" -s /usr/bin/duydoan5g_dialer.sh -O 121 -O 249 >/dev/null 2>&1 6>&- 7>&- 8>&- &
            UDHCPC_PID=$!
            UDHCPC_START=$(proc_start_ticks "$UDHCPC_PID")
        fi
        # Poll in 5x3s sub-steps (keeps 15s AT cadence while catching same-name usb0 hot-swap in <=3s!)
        local _sp=0
        while [ "$_sp" -lt 5 ] && [ "$STOP_REQ" = "0" ]; do
            interruptible_sleep 3
            [ "$STOP_REQ" = "0" ] || break
            [ -d "${WWAN_SYSFS:-/sys}/class/net/$IFNAME" ] || break
            if [ -n "$_init_ifidx" ]; then
                [ -r "${WWAN_SYSFS:-/sys}/class/net/${IFNAME}/ifindex" ] && _cur_ifidx=$(tr -cd '0-9' < "${WWAN_SYSFS:-/sys}/class/net/${IFNAME}/ifindex" 2>/dev/null || true) || _cur_ifidx=""
                if [ -n "$_cur_ifidx" ] && [ "$_cur_ifidx" != "$_init_ifidx" ]; then
                    logger -t duydoan5g "DHCP netdev $IFNAME re-enumerated (ifindex $_init_ifidx -> $_cur_ifidx); redetecting"
                    _swapped=1; break
                fi
            fi
            if [ -n "$_init_cgen" ] && command -v dd_netdev_card_gen >/dev/null 2>&1; then
                _cur_cgen=$(dd_netdev_card_gen "$IFNAME" 2>/dev/null || true)
                if [ -n "$_cur_cgen" ] && [ "$_cur_cgen" != "$_init_cgen" ]; then
                    logger -t duydoan5g "DHCP netdev $IFNAME device identity changed ($_init_cgen -> $_cur_cgen); redetecting"
                    _swapped=1; break
                fi
            fi
            if [ "$_sp" -eq 0 ] && [ "$want_v4" = "1" ] && [ -r "$_lease_f" ]; then
                break
            fi
            _sp=$((_sp + 1))
        done
        [ "$_swapped" -eq 1 ] && break
        [ "$STOP_REQ" = "0" ] || break
        _retry_f="${WWAN_RUN_DIR:-/var/run/doanduy}/dhcp4_withdraw_retry_${_safe_if}"
        if [ "$want_v4" = "1" ] && [ -r "$_retry_f" ] && [ ! -r "$_lease_f" ]; then
            _cb_lk="${WWAN_LOCK_DIR:-/var/lock}/duydoan5g_dhcp_cb_${_safe_if}.lock"
            (
                if command -v flock >/dev/null 2>&1; then
                    { command exec 6>>"$_cb_lk"; } 2>/dev/null || exit 0
                    _wi=0
                    while ! flock -x -n 6 2>/dev/null; do
                        _wi=$((_wi + 1))
                        [ "$_wi" -ge 15 ] && exit 0
                        usleep 100000 2>/dev/null || sleep 1
                    done
                fi
                command -v dd_retry_dhcp4_withdraw >/dev/null 2>&1 && dd_retry_dhcp4_withdraw || true
            ) 2>/dev/null || true
        fi
        local _dh_v4="" _dh_v6="" _dh_owned=0 _lip_f="${WWAN_RUN_DIR:-/var/run/doanduy}/last_ip_${interface}" _pv4="" _pv6="" _pdrop="0" _pgen="" _lf_tok="" _lf_gen="" _lf_nd="" _lf_idx="" _lf_ip="" _lf_rest="" _ub_l3=""
        if [ "$want_v4" = "1" ] && [ -r "$_lease_f" ]; then
            IFS='|' read -r _lf_tok _lf_gen _lf_nd _lf_idx _lf_ip _lf_rest < "$_lease_f" 2>/dev/null || true
            if [ "$_lf_tok" = "$_cur_dh_tok" ] && [ "$_lf_nd" = "$IFNAME" ] && [ -n "$_lf_ip" ]; then
                if ip -4 addr show dev "$IFNAME" scope global 2>/dev/null | grep -Fq "inet ${_lf_ip}/"; then
                    _dh_v4="$_lf_ip"
                    _dh_owned=1
                    if command -v ubus >/dev/null 2>&1; then
                        _ub_l3=$(ubus call "network.interface.${interface}" status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
                        [ -n "$_ub_l3" ] && [ "$_ub_l3" != "$IFNAME" ] && _dh_owned=0
                    fi
                fi
            fi
        fi
        _dh_v6=$(ip -6 addr show dev "$IFNAME" scope global 2>/dev/null | awk '/inet6 /{sub(/\/.*/,"",$2); print $2; exit}')
        if { [ "$want_v4" = "1" ] && [ "$_dh_owned" -eq 1 ] && [ -n "$_dh_v4" ]; } || { [ "$want_v4" = "0" ] && [ -n "$_dh_v6" ]; }; then
            dhcp_no_ip_ticks=0
            if [ -r "$_lip_f" ]; then
                IFS='|' read -r _pv4 _pv6 _pdrop _pgen < "$_lip_f" 2>/dev/null || true
            fi
            [ -z "$_pgen" ] && [ -n "$_init_cgen" ] && _pgen="$_init_cgen"
            flush_stale_datapath_on_ip_change "$_pv4" "$_pv6" "$_dh_v4" "$_dh_v6" "${_pdrop:-0}" "$_pgen" "$_init_cgen"
            mkdir -p "${WWAN_RUN_DIR:-/var/run/doanduy}" 2>/dev/null || true
            printf '%s|%s|0|%s\n' "$_dh_v4" "$_dh_v6" "$_init_cgen" > "${_lip_f}.tmp.$$" 2>/dev/null && mv -f "${_lip_f}.tmp.$$" "$_lip_f" 2>/dev/null || rm -f "${_lip_f}.tmp.$$" 2>/dev/null || true
            dd_phase_set "ONLINE" "connected"
            smart_record_golden_apn
            rm -f "$DIALING_FLAG" 2>/dev/null || true
        else
            mark_last_ip_dropped 2>/dev/null || true
            dhcp_no_ip_ticks=$((dhcp_no_ip_ticks + 1))
            if [ "$dhcp_no_ip_ticks" -ge 2 ]; then
                rm -f "$DIALING_FLAG" 2>/dev/null || true
                [ "$PHASE_CUR" = "DIAL" ] && dd_phase_set "BACKOFF" "dhcp_no_ip"
            fi
        fi
        detach_bridge_master
        clamp_mtu
        cur_carrier=$(cat "${WWAN_SYSFS:-/sys}/class/net/$IFNAME/carrier" 2>/dev/null || true)
        if [ "$prev_carrier" = "0" ] && [ "$cur_carrier" = "1" ]; then
            logger -t duydoan5g "Carrier recovered on $IFNAME; renewing DHCP"
            [ -n "$UDHCPC_PID" ] && kill -USR1 "$UDHCPC_PID" 2>/dev/null || true
            [ "$want_v6" = "1" ] && command -v rdisc6 >/dev/null 2>&1 && { rdisc6 -1 -w 2000 -r 1 "$IFNAME" >/dev/null 2>&1 || true; }
        fi
        [ -n "$cur_carrier" ] && prev_carrier="$cur_carrier"
        [ "$is_auto" = "1" ] && continue
        if [ ! -c "${AT_PORT:-}" ]; then
            [ "$had_initial_at" = "1" ] && break
            at_boot_retries=$((at_boot_retries + 1))
            at_dial_activate
            if [ -c "${AT_PORT:-}" ]; then
                had_initial_at=1
                [ -n "$UDHCPC_PID" ] && kill -USR1 "$UDHCPC_PID" 2>/dev/null || true
            elif [ "$at_boot_retries" -ge 4 ]; then
                logger -t duydoan5g "[LSUSB] Card DHCP 4G trên $IFNAME (${USB_VID:-}:${USB_PID:-}) không phản hồi AT sau 4 lượt dò -> chuyển sang Hostless Auto-DHCP"
                is_auto=1
                continue
            else
                continue
            fi
        fi

        cgp=$(safe_at_once "$AT_PORT" "AT+CGPADDR=$check_cid")
        [ -n "$cgp" ] || continue
        v4=$(extract_cgpaddr_ipv4 "$cgp")
        v6=$(extract_cgpaddr_ipv6 "$cgp")
        cur_sig="${v4}|${v6}"
        if [ -z "$v4" ] && [ -z "$v6" ]; then
            pdp_miss=$((pdp_miss + 1))
            [ "$pdp_miss" -lt 3 ] && continue
            pdp_miss=0
            if wait_for_sim_if_missing; then
                command -v dd_revoke_dhcp4_client >/dev/null 2>&1 && dd_revoke_dhcp4_client || stop_pid_graceful "$UDHCPC_PID" "$UDHCPC_START"
                stop_pid_graceful "$ODHCP6C_PID" "$ODHCP6C_START"
                UDHCPC_PID=""; UDHCPC_START=""
                ODHCP6C_PID=""; ODHCP6C_START=""
                [ "$STOP_REQ" = "0" ] || break
            fi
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
    command -v dd_revoke_dhcp4_client >/dev/null 2>&1 && dd_revoke_dhcp4_client || stop_pid_graceful "$UDHCPC_PID" "$UDHCPC_START"
    stop_pid_graceful "$ODHCP6C_PID" "$ODHCP6C_START"
    UDHCPC_PID=""; UDHCPC_START=""
    ODHCP6C_PID=""; ODHCP6C_START=""
    if [ "$_swapped" -eq 1 ]; then
        command -v dd_teardown_dynamic_dhcpv6 >/dev/null 2>&1 && dd_teardown_dynamic_dhcpv6
        command -v dd_release_claimed_netdev >/dev/null 2>&1 && dd_release_claimed_netdev "$IFNAME"
        reexec_on_vanish "force_redetect"
    else
        reexec_on_vanish
    fi
}

is_usb_phone_tether() {
    [ "$NET_DRV" = "ipheth" ] && return 0
    [ "$MODE" = "at_dhcp" ] || return 1
    read_usb_ids_for_netdev || true
    local usb_root
    usb_root=$(find_usb_root_for_netdev 2>/dev/null || true)
    [ -n "$usb_root" ] && [ -d "$usb_root" ] || return 1
    if command -v dd_is_usb_phone_sysfs >/dev/null 2>&1; then
        dd_is_usb_phone_sysfs "$usb_root" "$NET_DRV" "$USB_VID" "$USB_PID"
        return $?
    fi
    if find "$usb_root" -maxdepth 4 \( -name 'cdc-wdm*' -o -name 'wwan*mbim*' -o -name 'wwan*qmi*' \) 2>/dev/null | grep -q .; then
        return 1
    fi
    case "$USB_VID" in
        0e8d|2c7c|2cb7|8087|1508|1519|1199|12dc|3466|1e0e|1a0e|2dee|1bc7|305a|1e2d|3763|1782|413c|0489|05c6|12d1|19d2|1bbb|2001|2357|2cd2|1546|2ecc|1286)
            return 1 ;;
        04e8|18d1|2717|22d9|2d95|2a70|0fce|22b8|0bb4|1004|29a9)
            return 0 ;;
    esac
    if find "$usb_root" -maxdepth 4 \( -name 'ttyUSB*' -o -name 'ttyACM*' \) 2>/dev/null | grep -q .; then
        return 1
    fi
    return 0
}

run_phone_dhcp_monitor() {
    MODE="phone_dhcp"
    run_at_dhcp_monitor
}

detect_endpoint || { rm -f "$UDHCPC_PID_FILE" "$PID_FILE" "$ID_FILE"; exit 1; }
# All profiles for this card share one lock, even when it exposes QMI and MBIM.
slot=$(netdev_slot "$IFNAME") || slot="net:$IFNAME"
if [ -z "${LSUSB_REC_PROTO:-}" ] && command -v dd_lsusb_eval_slot >/dev/null 2>&1 && dd_lsusb_eval_slot "$slot"; then
    LSUSB_REC_PROTO="$DD_WWAN_PROTO"; LSUSB_VIDPID="$DD_WWAN_VIDPID"; LSUSB_DESC="$DD_WWAN_DESC"
    [ "$DD_WWAN_MODE" = "hostless_dhcp" ] && LSUSB_HOSTLESS_DHCP=1
    [ "$DD_WWAN_MODE" = "phone_dhcp" ] && MODE="phone_dhcp"
fi
logger -t duydoan5g "[LSUSB] Xác định card WWAN slot=${slot} id=${LSUSB_VIDPID:-auto} (${LSUSB_DESC:-WWAN}) -> proto=${LSUSB_REC_PROTO:-auto} (pref=${wwan_proto}), mode=${MODE}, net=${IFNAME}, drv=${NET_DRV}"
if dd_other_slot_active_fd_owner; then
    logger -t duydoan5g "Refusing duplicate control-FD open on $slot ($interface): another interface owns active session"
    rm -f "$UDHCPC_PID_FILE" "$PID_FILE" "$ID_FILE"
    exit 0
fi
exec 7>"/var/lock/duydoan5g-${slot}.lock"
if ! flock -x -n 7; then
    logger -t duydoan5g "Modem slot $slot is already in use"
    rm -f "$UDHCPC_PID_FILE" "$PID_FILE" "$ID_FILE"
    exit 1
fi
# Lock-free wait netdev arbitration BEFORE wake_hardware
if ! dd_claim_netdev_and_evict_mwan "$IFNAME"; then
    logger -t duydoan5g "Netdev $IFNAME on $interface is owned by another UCI interface or dialer; exiting cleanly"
    rm -f "$UDHCPC_PID_FILE" "$PID_FILE" "$ID_FILE"
    exit 0
fi
wake_hardware
if is_usb_phone_tether; then
    MODE="phone_dhcp"
fi
if [ -r "${WWAN_RUN_DIR}/dirty_${interface}" ]; then
    logger -t duydoan5g "Slot $slot ($interface) marked dirty from interrupted teardown — settling briefly before dial"
    sleep 2
    rm -f "${WWAN_RUN_DIR}/dirty_${interface}" 2>/dev/null || true
fi
if dialer_disconnect_storm_check; then
    logger -t duydoan5g "Power/USB brownout fuse tripped on $slot ($interface): >=3 reconnects in 60s; pausing 30s to stabilize bus"
    dd_phase_set "BLOCKED" "power_brownout_guard"
    sleep 30
fi
dd_phase_set "PREFLIGHT" "prepare"
if { [ "$NET_DRV" = "cdc_ncm" ] || [ "$NET_DRV" = "iosm" ]; } && [ "$MODE" != "phone_dhcp" ]; then
    [ -n "${USB_VID:-}" ] || read_usb_ids_for_netdev || true
    detect_modem_profile
fi
if [ "$MODE" = "xmm_usb" ] || [ "$MODE" = "xmm_ncm" ] || [ "$MODE" = "xmm_pcie" ]; then
    _resolve_xmm_usb_channels
fi
pre_dial_prepare
smart_apn_resolve
logger -t duydoan5g "Starting 5G supervised dialer on $IFNAME (Mode: $MODE, Vendor: $MODEM_VENDOR/$MODEM_PLATFORM, PDP: $MODEM_PDP_IDX, AT: ${AT_PORT:-async}, Driver: ${NET_DRV:-unknown}, Ctrl: ${CTRL_DEV:-none}, APN: $apn)"

if command -v dd_reconcile_usbmode_intent >/dev/null 2>&1; then
    _rec_sk=$(printf '%s' "${slot:-$interface}" | tr -cd 'A-Za-z0-9_.-')
    _rec_cid="${USB_VID:+${USB_VID}:${USB_PID}}"
    _rec_out=$(dd_reconcile_usbmode_intent "$_rec_sk" "$_rec_cid" "${NET_DRV:-}" 2>/dev/null || true)
    case "$_rec_out" in
        reconciled\|*) logger -t duydoan5g "USB mode intent reconciled on $slot: $_rec_out" ;;
        mismatch\|*)   logger -t duydoan5g "USB mode intent mismatch on $slot: $_rec_out" ;;
    esac
fi

if [ "${passthrough_mode:-off}" = "dedicated_bridge" ]; then
    _pt_out=$(dd_passthrough_setup "$interface" "$IFNAME" "$passthrough_port" "$passthrough_mgmt_ip" 2>/dev/null) || {
        _pt_reason="${_pt_out#error|}"
        [ -z "$_pt_reason" ] && _pt_reason="passthrough_setup_failed"
        logger -t duydoan5g "D2 passthrough rejected on $interface ($IFNAME -> ${passthrough_port:-none}): $_pt_reason"
        dd_phase_set "ERROR" "$_pt_reason"
        while [ "$STOP_REQ" = "0" ]; do
            interruptible_sleep 30
        done
        cleanup_and_exit
    }
    PASSTHROUGH_ACTIVE=1
    _pt_br=$(printf '%s' "$_pt_out" | cut -d'|' -f2)
    dd_phase_set "ONLINE" "passthrough_bridge"
    while [ "$STOP_REQ" = "0" ]; do
        reexec_on_vanish
        if [ ! -e "${WWAN_SYSFS:-/sys}/class/net/${_pt_br}/brif/${IFNAME}" ] || \
           [ ! -e "${WWAN_SYSFS:-/sys}/class/net/${_pt_br}/brif/${passthrough_port}" ]; then
            logger -t duydoan5g "D2 passthrough bridge $_pt_br lost member on $interface — tearing down"
            dd_phase_set "ERROR" "passthrough_bridge_member_lost"
            cleanup_and_exit
        fi
        interruptible_sleep 10
    done
    cleanup_and_exit
fi

if [ "$MODE" = "mtk_pcie" ]; then
    run_mtk_pcie_dial && exit 0
    MODE="at_dhcp"
fi

if [ "$MODE" = "fm350_usb" ]; then
    run_fm350_usb_dial
    exit 0
fi

if [ "$MODE" = "xmm_ncm" ] || [ "$MODE" = "xmm_usb" ] || [ "$MODE" = "xmm_pcie" ]; then
    run_xmm_usb_dial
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
BACKOFF_FIRST_SINCE=0
caps_fail_streak=0
MBIM_V4_RECON_ATTEMPTS=0
MBIM_V4_RECON_COOLDOWN_UNTIL=0
MBIM_RECON_MISSING_FAM=0
while [ "$STOP_REQ" = "0" ]; do
    reexec_on_vanish
    if [ -c "${AT_PORT:-}" ] && wait_for_sim_if_missing; then
        continue
    fi
    touch "$DIALING_FLAG"
    dd_phase_set "DIAL" "dialing"
    connected=1
    MBIM_RECON_MISSING_FAM=0
    if [ -c "$CTRL_DEV" ]; then
        if [ "$MODE" = "cm_mbim" ] || { [ "$MODE" != "cm_qmi" ] && [ "$NET_DRV" = "cdc_mbim" ]; }; then
            run_native_mbim && connected=0
        else
            run_native_qmi && connected=0
        fi
    fi
    if [ "$connected" = "0" ] && [ "$MBIM_RECON_MISSING_FAM" = "0" ]; then
        rm -f "$DIALING_FLAG"
        [ -n "${slot:-}" ] && rm -f "${WWAN_RUN_DIR}/sim_absent_slot_$(dd_slot_sane_key "$slot")" 2>/dev/null || true
        dd_phase_set "ONLINE" "connected"
        smart_record_golden_apn
        fail_streak=0
        BACKOFF_FIRST_SINCE=0
        caps_fail_streak=0
        rm -f "/tmp/duydoan5g_caps_streak_${interface}" "/tmp/duydoan5g_caps_recovering_${interface}" 2>/dev/null || true
    else
        [ "${BACKOFF_FIRST_SINCE:-0}" -eq 0 ] 2>/dev/null && BACKOFF_FIRST_SINCE=$(mono_uptime_s)
        smart_classify_fail_cause
        if [ "$MBIM_LAST_FAIL_STAGE" = "caps" ]; then
            [ -r "/tmp/duydoan5g_caps_streak_${interface}" ] && caps_fail_streak=$(tr -dc '0-9' < "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || echo 0)
            caps_fail_streak=$(( ${caps_fail_streak:-0} + 1 ))
            # [VERIFIED-GOLDEN: r199-sierra-coldboot-oneshot-fastreset | 2026-12-18 | DO NOT MODIFY UNLESS TARGETED]
            # One-shot cold-boot fast-track AT!RESET for VBUS-powered Sierra USB modems (VID 1199, uptime < 120s): cuts 138s warm-reboot wait to ~60s while strictly forbidding reset loops!
            _b_up=$(awk '{print int($1)}' "${DOANDUY_PROC_UPTIME:-/proc/uptime}" 2>/dev/null || echo 999)
            if [ "${_b_up:-999}" -lt 120 ] 2>/dev/null && [ "${MBIM_CTRL_STALLED:-0}" = "1" ] && [ "${MBIM_LAST_FAIL_RC:-0}" = "124" ] && \
               { [ "${USB_VID:-}" = "1199" ] || [ "${MODEM_VENDOR:-}" = "sierra" ]; } && [ ! -e "/tmp/duydoan5g_boot_fastreset_${interface}" ]; then
                : > "/tmp/duydoan5g_boot_fastreset_${interface}" 2>/dev/null || true
                caps_fail_streak=3
                logger -t duydoan5g "Cold-boot VBUS MBIM wedge detected on Sierra ($IFNAME, T+${_b_up}s) -> one-shot fast-track AT!RESET"
            fi
            # [/VERIFIED-GOLDEN]
            printf '%d\n' "$caps_fail_streak" > "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || true
            recover_stalled_mbim_caps "$caps_fail_streak" || true
        else
            caps_fail_streak=0
            rm -f "/tmp/duydoan5g_caps_streak_${interface}" 2>/dev/null || true
        fi
        # Evidence-gated IPV4V6 -> IP downgrade ONLY on explicit single-address bearer rejection!
        if [ "$LAST_FAIL_CAUSE" = "pdp_type_ipv4_only" ] && [ "$pdptype" = "ipv4v6" ]; then
            pdptype="ip"
            logger -t duydoan5g "Smart Dialer: network explicitly requires IPv4-only PDP on $interface; downgrading ipv4v6 -> ip"
        fi
        # Smart bounded fallback APN on apn_rejected ONLY when auto_apn=1 (never override explicit private APN!)
        if [ "$LAST_FAIL_CAUSE" = "apn_rejected" ] && [ "${auto_apn:-0}" = "1" ]; then
            case "$apn" in
                v-internet) apn="internet" ;;
                internet) apn="m-wap" ;;
                m-wap) apn="m3-world" ;;
                m3-world) [ -n "${FACTORY_CID1_APN:-}" ] && [ "$FACTORY_CID1_APN" != "m3-world" ] && apn="$FACTORY_CID1_APN" || apn="__OMIT_APN__" ;;
                "$FACTORY_CID1_APN") apn="__OMIT_APN__" ;;
            esac
        fi
        # Bounded same-card protocol fallback for wwan_proto=auto (max 2 switches / 15min, cooldown 15s->45s->120s)
        case "$LAST_FAIL_CAUSE" in
            no_sim)
                if [ -n "${slot:-}" ]; then
                    _sa_cgen=""
                    command -v dd_netdev_card_gen >/dev/null 2>&1 && _sa_cgen=$(dd_netdev_card_gen "$IFNAME" 2>/dev/null || true)
                    printf '%s|%s\n' "$(mono_uptime_s)" "$_sa_cgen" > "${WWAN_RUN_DIR}/sim_absent_slot_$(dd_slot_sane_key "$slot")" 2>/dev/null || true
                fi
                case "${user_device:-}" in
                    ''|auto|AUTO)
                        if command -v dd_lsusb_detect_wwan >/dev/null 2>&1 && dd_lsusb_detect_wwan 2>/dev/null | awk -F'|' -v s="${slot:-}" '$1!=s && ($5=="phone_dhcp" || $5=="hostless_dhcp") {found=1} END{exit !found}'; then
                            logger -t duydoan5g "Native modem reports no_sim on $slot ($interface); yielding auto profile to live USB phone/hostless uplink"
                            reexec_on_vanish "force_redetect"
                        fi
                        ;;
                esac
                ;;
            sim_pin|sim_puk|reg_denied|low_signal) ;;
            *)
                if [ "$wwan_proto" = "auto" ] && [ -z "${qmap_mux:-}" ] && [ "$fail_streak" -ge 2 ]; then
                    _now_fb=$(mono_uptime_s)
                    [ "$PROTO_FALLBACK_WINDOW_START" -eq 0 ] || [ $((_now_fb - PROTO_FALLBACK_WINDOW_START)) -gt 900 ] && { PROTO_FALLBACK_WINDOW_START="$_now_fb"; PROTO_FALLBACK_COUNT=0; }
                    if [ "$PROTO_FALLBACK_COUNT" -lt 2 ] && [ "$_now_fb" -ge "$PROTO_FALLBACK_COOLDOWN_UNTIL" ]; then
                        _alt_mode=""
                        if [ "$MODE" = "cm_mbim" ] && { [ -e "/sys/class/net/$IFNAME/qmi" ] || [ -c "${CTRL_DEV%mbim*}qmi0" ]; }; then
                            _alt_mode="cm_qmi"
                            [ -c "${CTRL_DEV%mbim*}qmi0" ] && CTRL_DEV="${CTRL_DEV%mbim*}qmi0"
                        elif [ "$MODE" = "cm_qmi" ] && [ -c "${AT_PORT:-}" ] && [ "$NET_DRV" != "qmi_wwan" ]; then
                            _alt_mode="at_dhcp"
                        fi
                        if [ -n "$_alt_mode" ]; then
                            PROTO_FALLBACK_COUNT=$((PROTO_FALLBACK_COUNT + 1))
                            case "$PROTO_FALLBACK_COUNT" in
                                1) PROTO_FALLBACK_COOLDOWN_UNTIL=$((_now_fb + 15)) ;;
                                2) PROTO_FALLBACK_COOLDOWN_UNTIL=$((_now_fb + 45)) ;;
                                *) PROTO_FALLBACK_COOLDOWN_UNTIL=$((_now_fb + 120)) ;;
                            esac
                            logger -t duydoan5g "Smart Dialer: bounded protocol fallback $MODE -> $_alt_mode on $interface ($PROTO_FALLBACK_COUNT/2)"
                            MODE="$_alt_mode"
                            fail_streak=0
                        fi
                    fi
                fi
                ;;
        esac
        [ "$fail_streak" -lt 4 ] && fail_streak=$((fail_streak + 1))
        rm -f "$DIALING_FLAG" 2>/dev/null || true
        dd_phase_set "BACKOFF" "$LAST_FAIL_CAUSE"
    fi
    if [ "$MODE" = "at_dhcp" ]; then
        run_at_dhcp_monitor && continue
    fi
    interruptible_sleep "$((2 << fail_streak))"
done
# [/VERIFIED-GOLDEN]
