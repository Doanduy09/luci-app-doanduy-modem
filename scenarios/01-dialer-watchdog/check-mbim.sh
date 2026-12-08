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
printf 'MBIM checks passed. Startup caps failure, disconnect/USB/baseband recovery, pin2 tolerance, subscriber retry and delayed IP.\n'
