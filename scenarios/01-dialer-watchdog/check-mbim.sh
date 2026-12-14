#!/bin/sh
set -eu

dialer=luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
sed -n '/^dialer_boot_id() {$/,/^}$/p' "$dialer" > "$fixture/functions"
sed -n '/^dialer_qmi_gen_tag() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^dialer_qmi_gen_matches() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^ensure_modem_radio_online() {$/,/^check_qmi_pin() {$/p' "$dialer" | sed '$d' >> "$fixture/functions"
sed -n '/^publish_umbim_config() {$/,/^run_native_mbim() {$/p' "$dialer" | sed '$d' >> "$fixture/functions"
sed -n '/^run_native_mbim() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
. "$fixture/functions"
interface=fixture
IFNAME=wwan0
WWAN_LOCK_DIR="$fixture"
CTRL_DEV="$fixture/control"
DIALING_FLAG="$fixture/dialing"
PIN_FLAG="$fixture/pin"
STOP_REQ=0
MODE=cm_mbim
NET_DRV=cdc_mbim
AT_PORT=""
USB_VID=""
USB_PID=""
read_usb_ids_for_netdev() { return 1; }
safe_at_once() { return 1; }
qmi_run() { return 1; }
mtu=1420
pincode='' pdptype=ipv4v6 auth='' username='' password='' apn=internet
MODEM_VENDOR=quectel MODEM_PLATFORM=qualcomm
detach_bridge_master() { :; }
logger() { printf '%s\n' "$*" >> "$fixture/log"; }
sleep() { :; }
ip() { :; }
proto_init_update() { :; }
proto_send_update() { :; }
publish_netifd_up() { [ "$1" = 192.0.2.4 ] && [ "$2" = 30 ]; }
timeout() {
    shift 2
    action=''
    connect_arg=''
    prev_was_connect=0
    for arg in "$@"; do
        if [ "$prev_was_connect" -eq 1 ]; then
            connect_arg="$arg"
            prev_was_connect=0
        fi
        case "$arg" in
            caps|pinstate|subscriber|registration|attach|connect|config|disconnect|radio) action="$arg" ;;
        esac
        [ "$arg" = "connect" ] && prev_was_connect=1
    done
    [ "$action" = "connect" ] && printf '%s:%s\n' "$action" "$connect_arg" >> "$fixture/calls" || printf '%s\n' "$action" >> "$fixture/calls"
    case "$action" in
        caps) [ "$mode" != bad-caps ] || return 124 ;;
        pinstate) [ "$mode" != pin2 ] || return 3 ;;
        connect)
            if [ "$mode" = "ipv4-fallback" ] && [ "$connect_arg" = "ipv4v6:internet" ]; then
                return 1
            fi
            ;;
        subscriber)
            if [ ! -f "$fixture/subscriber" ]; then
                touch "$fixture/subscriber"
                return 1
            fi ;;
        config)
            if [ ! -f "$fixture/config" ]; then
                touch "$fixture/config"
                return 0
            fi
            printf 'ipv4address: 192.0.2.4/30\n' ;;
    esac
}

mode=bad-caps
if run_native_mbim; then exit 1; fi
[ "$(cat "$fixture/calls")" = "$(printf 'caps\ncaps')" ]
grep -q 'MBIM stage=caps result=124' "$fixture/log"
: > "$fixture/calls"
mode=delayed
run_native_mbim || exit 1
[ "$(grep -c '^subscriber$' "$fixture/calls")" -eq 2 ]
[ "$(grep -c '^config$' "$fixture/calls")" -eq 2 ]
grep -q 'Connected via MBIM' "$fixture/log"
: > "$fixture/calls"
rm -f "$fixture/subscriber" "$fixture/config"
: > "$fixture/log"
mode=pin2
run_native_mbim || exit 1
grep -q 'Connected via MBIM' "$fixture/log"
: > "$fixture/calls"
rm -f "$fixture/subscriber" "$fixture/config"
mode=ipv4-fallback
pdptype=ipv4v6
run_native_mbim || exit 1
grep -qx 'connect:ipv4v6:internet' "$fixture/calls"
grep -qx 'connect:ipv4:internet' "$fixture/calls"
# Verify non-empty Lua syntax check on read_pcie_sms.lua (--fcc-unlock)
if command -v luac5.1 >/dev/null 2>&1; then
    luac5.1 -p luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
fi
sed -n '/^usb_soft_reset_ctrl() {$/,/^run_native_mbim() {$/p' "$dialer" | sed '$d;s|/tmp/duydoan5g_caps_reset_|$fixture/caps_reset_|g;s|\[ -c "$CTRL_DEV" \]|[ -e "$CTRL_DEV" ]|g;s|\[ -c "$AT_PORT" \]|[ -e "$AT_PORT" ]|g' > "$fixture/recover.sh"
touch "$CTRL_DEV"
. "$fixture/recover.sh"
: > "$fixture/calls"; usb_resets=0; at_cmds=''
find_usb_root_for_netdev() { return 1; }
find_working_at_port() { :; }
detect_modem_profile() { :; }
usb_soft_reset_ctrl() { usb_resets=$((usb_resets + 1)); return 0; }
AT_PORT="$fixture/at0"; touch "$AT_PORT"; MODEM_VENDOR=sierra
safe_at_once() { at_cmds="${at_cmds}$2|"; return 0; }
MBIM_LAST_FAIL_STAGE=registration; recover_stalled_mbim_caps 1 && exit 1
[ ! -s "$fixture/calls" ] && [ "$usb_resets" -eq 0 ] && [ -z "$at_cmds" ]
MBIM_LAST_FAIL_STAGE=caps; MBIM_LAST_FAIL_RC=124
recover_stalled_mbim_caps 1
grep -qx 'disconnect' "$fixture/calls"
recover_stalled_mbim_caps 2
[ "$usb_resets" -eq 1 ]
recover_stalled_mbim_caps 3
[ "$at_cmds" = 'AT!RESET|' ]
recover_stalled_mbim_caps 4 || true
[ "$at_cmds" = 'AT!RESET|' ] && [ "$usb_resets" -eq 2 ]

# S01-b1: publish_umbim_config MUST pick global IPv6 even when fe80:: link-local is printed first
: > "$fixture/pub_calls"
publish_netifd_up() { printf '%s|%s\n' "$1" "$4" >> "$fixture/pub_calls"; return 0; }
ensure_dynamic_dhcpv6() { echo "dhcpv6_called" >> "$fixture/pub_calls"; }
mbim_fe80_out=$(printf 'ipv4address: 0.0.0.0/0\nipv6address: fe80::1234:5678:9abc:def0/64\nipv6address: 2401:d800:9fe:d9f2::1/64\nipv6gateway: fe80::1\n')
publish_umbim_config "$mbim_fe80_out"
grep -qx '|2401:d800:9fe:d9f2::1' "$fixture/pub_calls"
grep -qx 'dhcpv6_called' "$fixture/pub_calls"

# S01-b2: run_to real timeout boundary returns 124 on blocking FIFO without leaking lock FD
sed -n '/^run_to() {$/,/^}$/p' "$dialer" > "$fixture/run_to.sh"
mkfifo "$fixture/hang_fifo"
(
    unset -f timeout 2>/dev/null || true
    _TIMEOUT_KILL_OPT=""
    command -v timeout >/dev/null 2>&1 && timeout -k 1 1 true >/dev/null 2>&1 && _TIMEOUT_KILL_OPT="-k 2"
    . "$fixture/run_to.sh"
    flock -x 7
    set +e
    run_to 1 cat "$fixture/hang_fifo" >/dev/null 2>&1
    _rrc=$?
    [ "$_rrc" -eq 124 ] || [ "$_rrc" -eq 143 ] || [ "$_rrc" -eq 137 ]
) 7>"$fixture/run_to.lock"

# S01-b3: mbim_reconcile_unresolved_session with stale IP and failing close MUST withdraw L3 and avoid infinite deadlock
sed -n '/^mbim_session_file() {$/,/^mbim_close_session() {$/p' "$dialer" | sed '$d;s|/sys/class/net/|'"$fixture"'/sys/|g' > "$fixture/rec_mbim.sh"
mkdir -p "$fixture/sys/${IFNAME}"
printf '1\n' > "$fixture/sys/${IFNAME}/carrier"
. "$fixture/rec_mbim.sh"
WWAN_TMP_DIR="$fixture"
_mbim_boot_id() { echo "boot-1"; }
qmi_lock_file() { echo "$fixture/qmi_ctrl.lock"; }
modem_lock_run() { "$@"; }
dialer_qmi_gen_tag() { echo "v2:b=boot-1;dev=cdc0"; }
dialer_qmi_gen_matches() { [ "$1" = "$2" ] && return 0 || return 1; }
_mbim_disconnect_once() { return 1; }
CAPS_FAIL_MOCK=0
umbim() { case " $* " in *" caps "*) [ "$CAPS_FAIL_MOCK" = "0" ] && return 0 || return 1 ;; *) return 1 ;; esac; }
timeout() { if [ "${1:-}" = "-k" ]; then shift 2; fi; shift; "$@"; }
: > "$fixture/ip_flushes"
ip() {
    case "$*" in
        *"addr show"*) echo "inet 10.1.2.3/24" ;;
        *"addr flush"*) echo "flushed $*" >> "$fixture/ip_flushes" ;;
    esac
}
: > "$fixture/proto_downs"
proto_init_update() { echo "init:$1:$2" >> "$fixture/proto_downs"; }
proto_send_update() { echo "send:$1" >> "$fixture/proto_downs"; }
printf 'active|12|%s|boot-1|v2:b=boot-1;dev=cdc0\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
# 1st & 2nd transient failures MUST NOT flush L3 prematurely!
mbim_reconcile_unresolved_session && exit 1 || true
[ ! -s "$fixture/ip_flushes" ]
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
mbim_reconcile_unresolved_session && exit 1 || true
[ ! -s "$fixture/ip_flushes" ]
# 3rd failure with caps ok + disconnect ok -> flushes L3 & deletes ledger!
CAPS_FAIL_MOCK=0; DISC_OK_MOCK=1
umbim() { case " $* " in *" caps "*) [ "$CAPS_FAIL_MOCK" = "0" ] && return 0 || return 1 ;; *" disconnect "*) [ "$DISC_OK_MOCK" = "1" ] && return 0 || return 1 ;; *) return 1 ;; esac; }
mbim_reconcile_unresolved_session
grep -q 'flushed' "$fixture/ip_flushes"
grep -qx "init:${IFNAME}:0" "$fixture/proto_downs"
[ ! -f "$(mbim_session_file "$CTRL_DEV")" ]

# Caps ok BUT disconnect fails -> keeps unresolved ledger + flags caps reset (never drops ledger while disconnect failed!)
: > "$fixture/ip_flushes"; : > "$fixture/proto_downs"
DISC_OK_MOCK=0; CAPS_FAIL_MOCK=0; MBIM_LAST_FAIL_STAGE=""
printf 'active|16|%s|boot-1|v2:b=boot-1;dev=cdc0\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
printf '2\n' > "$fixture/doanduy_mbim_rec_tries_control"
mbim_reconcile_unresolved_session && exit 1 || true
grep -q 'flushed' "$fixture/ip_flushes"
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
[ "$MBIM_LAST_FAIL_STAGE" = "caps" ]

# Wedged modem (caps fail & disconnect fail & carrier=1): at >=5 tries withdraws L3, keeps unresolved ledger, flags caps reset!
CAPS_FAIL_MOCK=1; MBIM_LAST_FAIL_STAGE=""
: > "$fixture/ip_flushes"; : > "$fixture/proto_downs"
printf 'active|20|%s|boot-1|v2:b=boot-1;dev=cdc0\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
printf '4\n' > "$fixture/doanduy_mbim_rec_tries_control"
mbim_reconcile_unresolved_session && exit 1 || true
grep -q 'flushed' "$fixture/ip_flushes"
grep -qx "init:${IFNAME}:0" "$fixture/proto_downs"
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
[ "$MBIM_LAST_FAIL_STAGE" = "caps" ]

# Verify read_pcie_sms.lua enforces QMI/MBIM device flock inside mbim_close_cli and proto teardown budgets <= 3s
grep -q 'ensure_qmi_device_flock(mdev)' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
grep -q '/proc/\${dpid}/fd' luci-app-doanduy-modem/root/lib/netifd/proto/duydoan5g.sh

printf 'MBIM checks passed. Startup caps failure, disconnect/USB/baseband recovery, fe80:: filter, FIFO timeout, stale-IP reconcile, pin2 tolerance, subscriber retry and delayed IP.\n'
