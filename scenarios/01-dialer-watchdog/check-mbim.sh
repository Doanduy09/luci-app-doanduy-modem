#!/bin/sh
set -eu
_diag_stage="init"
_diag_t0=$(date +%s)
echo "DIAG_ENV: bb=$(busybox --help 2>&1 | head -n 1) | timeout=$(command -v timeout) | stat=$(command -v stat) | flock=$(command -v flock) | umask=$(umask) | uid=$(id -u) | tmpdir=${TMPDIR:-unset}" >&2
trap '_rc=$?; if [ "#!/bin/sh
set -eu

dialer=luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
sed -n '/^dialer_boot_id() {$/,/^}$/p' "$dialer" > "$fixture/functions"
sed -n '/^dialer_qmi_gen_tag() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^_mbim_v2_v3_nonserial_sig() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^dialer_qmi_gen_matches() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^ensure_modem_radio_online() {$/,/^check_qmi_pin() {$/p' "$dialer" | sed '$d' >> "$fixture/functions"
sed -n '/^publish_umbim_config() {$/,/^run_native_mbim() {$/p' "$dialer" | sed '$d' >> "$fixture/functions"
sed -n '/^run_native_mbim() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
. "$fixture/functions"
interface=fixture
IFNAME=wwan0
WWAN_LOCK_DIR="$fixture"
WWAN_TMP_DIR="$fixture"
CTRL_DEV="$fixture/control"
touch "$CTRL_DEV"
dialer_qmi_gen_tag() { echo "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"; }
qmi_lock_file() { echo "$fixture/qmi_ctrl.lock"; }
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

_diag_stage="S01-b2"; # S01-b2: run_to real timeout boundary returns 124 on blocking FIFO without leaking lock FD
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
_mbim_boot_id() { echo "00000001-0000-4000-8000-000000000001"; }
qmi_lock_file() { echo "$fixture/qmi_ctrl.lock"; }
modem_lock_run() { "$@"; }
dialer_qmi_gen_tag() { echo "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"; }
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
printf 'active|12|%s|00000001-0000-4000-8000-000000000001|v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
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
printf 'active|16|%s|00000001-0000-4000-8000-000000000001|v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
printf '2\n' > "$fixture/doanduy_mbim_rec_tries_control"
mbim_reconcile_unresolved_session && exit 1 || true
grep -q 'flushed' "$fixture/ip_flushes"
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
[ "$MBIM_LAST_FAIL_STAGE" = "caps" ]

# Wedged modem (caps fail & disconnect fail & carrier=1): at >=5 tries withdraws L3, keeps unresolved ledger, flags caps reset!
CAPS_FAIL_MOCK=1; MBIM_LAST_FAIL_STAGE=""
: > "$fixture/ip_flushes"; : > "$fixture/proto_downs"
printf 'active|20|%s|00000001-0000-4000-8000-000000000001|v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
printf '4\n' > "$fixture/doanduy_mbim_rec_tries_control"
mbim_reconcile_unresolved_session && exit 1 || true
grep -q 'flushed' "$fixture/ip_flushes"
grep -qx "init:${IFNAME}:0" "$fixture/proto_downs"
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
[ "$MBIM_LAST_FAIL_STAGE" = "caps" ]

# Malformed same-boot MBIM ledger MUST survive both saved pre-reset baseline and >=5 retry recovery on a real char device (/dev/null) without resetting or deleting ledger; recognized-weak and same-boot v2->v3 upgrade controls MUST reset & retire after new strong v3 gen!
(
    CTRL_DEV="/dev/null"
    _m_resets=0
    _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"
    dialer_qmi_gen_tag() { printf '%s\n' "$_m_gen_cur"; }
    usb_soft_reset_ctrl() {
        _m_resets=$((_m_resets + 1))
        _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:3;r=46256;i=72;c=1797366699"
        return 0
    }
    # Negative test: malformed ledger survives both pre-gen retirement and >=5 reset gate even with [ -c /dev/null ]
    printf 'active|24|%s|00000001-0000-4000-8000-000000000001|v2:b=00000001-0000-4000-8000-000000000001 ;s=malformed\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
    printf 'v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:oldser:1:1;r=46256;i=70;c=1797366600\n' > "$fixture/doanduy_mbim_pre_gen_null"
    printf '5\n' > "$fixture/doanduy_mbim_id_tries_null"
    mbim_reconcile_unresolved_session && exit 1 || true
    [ -f "$(mbim_session_file "$CTRL_DEV")" ]
    [ "$_m_resets" -eq 0 ]

    # Positive control: recognized weak tag triggers usb_soft_reset_ctrl on 5th try & retires ledger once new strong v3 gen appears
    # First verify active SMS renewal exclusive lock DEFERS the legacy USB reset (0 resets, ledger preserved)!
    rm -f "$fixture/doanduy_mbim_pre_gen_null"
    printf 'active|26|%s|00000001-0000-4000-8000-000000000001|v2:weak:00000001-0000-4000-8000-000000000001:46256\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
    printf '4\n' > "$fixture/doanduy_mbim_id_tries_null"
    (
        flock -x 9
        mbim_reconcile_unresolved_session && exit 1 || true
    ) 9>>"$fixture/doanduy_sms_renew.lock"
    [ -f "$(mbim_session_file "$CTRL_DEV")" ]
    [ "$_m_resets" -eq 0 ]
    # Once SMS renewal lock is released, legacy reset proceeds and retires ledger after new strong v3 gen!
    _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"
    printf '4\n' > "$fixture/doanduy_mbim_id_tries_null"
    mbim_reconcile_unresolved_session
    [ "$_m_resets" -eq 1 ]
    [ ! -f "$(mbim_session_file "$CTRL_DEV")" ]

    # Same-boot v2->v3 upgrade with delimited serial (old v2 stored 'AB' vs new v3 'A%7CB'): MUST NOT falsely mismatch/discard ledger on try 1; MUST reset & retire only on 5th try with new v3 gen!
    _m_resets=0
    _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:A%7CB:1:2;r=46256;i=71;c=1797366606"
    rm -f "$fixture/doanduy_mbim_pre_gen_null" "$fixture/doanduy_mbim_id_tries_null"
    printf 'active|28|%s|00000001-0000-4000-8000-000000000001|v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:AB:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
    _upg_rc=0
    _mbim_gen_matches_strong "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:AB:1:2;r=46256;i=71;c=1797366606" "$_m_gen_cur" || _upg_rc=$?
    [ "$_upg_rc" -eq 2 ]
    mbim_reconcile_unresolved_session && exit 1 || true
    [ -f "$(mbim_session_file "$CTRL_DEV")" ]
    [ "$_m_resets" -eq 0 ]
    printf '4\n' > "$fixture/doanduy_mbim_id_tries_null"
    mbim_reconcile_unresolved_session
    [ "$_m_resets" -eq 1 ]
    [ ! -f "$(mbim_session_file "$CTRL_DEV")" ]

    # Same-boot v2->v3 upgrade with clean alphanumeric serial (no '%' in v3, e.g. '6ae59394'): MUST verify as exact match (rc=0)!
    _mbim_gen_matches_strong \
        "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:6ae59394:2:2;r=46256;i=71;c=1797366606" \
        "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:6ae59394:2:2;r=46256;i=71;c=1797366606"

    # Same-boot PCIe v2->v3 upgrade: matching PCIe body -> rc=0; recreated PCIe node (different inode/ctime) -> rc=1 (mismatch, NEVER stranded!)
    _mbim_gen_matches_strong \
        "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=71;c=1797366606" \
        "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=71;c=1797366606"
    _pci_rc=0
    _mbim_gen_matches_strong \
        "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=71;c=1797366606" \
        "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=72;c=1797366699" || _pci_rc=$?
    [ "$_pci_rc" -eq 1 ]

    # Verify dialer_qmi_gen_matches handles v2:weak <-> v3:b= symmetrically (same boot -> 2, diff boot -> 1)
    unset -f dialer_qmi_gen_matches 2>/dev/null || true
    sed -n '/^dialer_qmi_gen_matches() {$/,/^}$/p' "$dialer" > "$fixture/fn_dqm.sh"
    . "$fixture/fn_dqm.sh"
    _w1=0; dialer_qmi_gen_matches "v2:weak:00000001-0000-4000-8000-000000000001:46256" "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606" || _w1=$?
    [ "$_w1" -eq 2 ]
    _w2=0; dialer_qmi_gen_matches "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606" "v2:weak:00000001-0000-4000-8000-000000000001:46256" || _w2=$?
    [ "$_w2" -eq 2 ]
    _w3=0; dialer_qmi_gen_matches "v2:weak:00000001-0000-4000-8000-000000000001:46256" "v3:b=00000002-0000-4000-8000-000000000002;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606" || _w3=$?
    [ "$_w3" -eq 1 ]
)
# Raw USB serial lossless encoding (A:B|C;D E vs ABCDE + same-boot v2->v3 Lua check) verified through BOTH Lua producer/validator and shell _mbim_tag_is_strong!
if command -v lua >/dev/null 2>&1; then
    printf 'A:B|C;D E\n' > "$fixture/ser_raw1"
    printf 'ABCDE\n' > "$fixture/ser_raw2"
    sed -n '/^local function qmi_read_usb_serial_encoded(p)$/,/^end$/p' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua > "$fixture/ser_check.lua"
    sed -n '/^    local UUID_PAT =/,/^    if gcmp ~= "match" then$/p' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua | sed '$d' | awk '/^    local gcmp$/{exit} {print}' >> "$fixture/ser_check.lua"
    cat >> "$fixture/ser_check.lua" <<'LUA_SER_EOF'
local s1 = qmi_read_usb_serial_encoded(arg[1])
local s2 = qmi_read_usb_serial_encoded(arg[2])
assert(s1 == "A%3AB%7CC%3BD%20E", "bad s1=" .. tostring(s1))
assert(s2 == "ABCDE", "bad s2=" .. tostring(s2))
assert(s1 ~= s2, "serial collision")
local t1 = string.format("v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:%s:1:2;r=46256;i=71;c=1797366606", s1)
local t2 = string.format("v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:%s:1:2;r=46256;i=71;c=1797366606", s2)
local v2_old = "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:AB:1:2;r=46256;i=71;c=1797366606"
assert(is_strong_v3_gen(t1), "Lua rejected t1")
assert(is_strong_v3_gen(t2), "Lua rejected t2")
assert(not is_strong_v3_gen(v2_old), "Lua accepted legacy v2 as v3")
assert(is_legacy_v2_strong(v2_old), "Lua rejected legacy v2")
io.write(t1 .. "\n" .. t2 .. "\n")
LUA_SER_EOF
    _lua_tags=$(lua "$fixture/ser_check.lua" "$fixture/ser_raw1" "$fixture/ser_raw2")
    _t1=$(printf '%s\n' "$_lua_tags" | sed -n '1p')
    _t2=$(printf '%s\n' "$_lua_tags" | sed -n '2p')
    [ "$_t1" != "$_t2" ]
    _mbim_tag_is_strong "$_t1"
    _mbim_tag_is_strong "$_t2"
fi

# Verify read_pcie_sms.lua enforces QMI/MBIM device flock inside mbim_close_cli and proto teardown budgets <= 3s
grep -q 'ensure_qmi_device_flock(mdev)' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
grep -q '/proc/\${dpid}/fd' luci-app-doanduy-modem/root/lib/netifd/proto/duydoan5g.sh

# Verify USB authorized=0 anti-stranding: _mbim_retry_pending_usb_reauth recovers stranded file, preserves bounded retry budget on transient read/absent failures, ignores stale boot_id, rejects symlinked markers & symlinked parent targets, and usb_soft_reset_ctrl survives SIGTERM delivered directly to the toggle process group
(
    set -eu
    _sub_stage="sub_start"
    trap '_src=$?; if [ "$_src" -ne 0 ]; then echo "DIAG_SUB_FAIL: sub_stage=${_sub_stage} rc=${_src} dt=$(($(date +%s)-_diag_t0))s" >&2; fi' EXIT
    unset -f timeout 2>/dev/null || true
    _utmp_dir="$fixture/usb_reauth_test"
    _uout_dir="$fixture/usb_outside"
    mkdir -m 0700 -p "$_utmp_dir"
    mkdir -m 0700 -p "$_utmp_dir/reauth_state"
    mkdir -p "$_utmp_dir/sysdev/usb2-1/if0" "$_utmp_dir/sysdev/usb2-2" "$_utmp_dir/sysdev/usb2-3" "$_utmp_dir/sysdev/usb2-4" "$_utmp_dir/sysclass/net/wwan0" "$_uout_dir"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-1/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-1/bConfigurationValue"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-2/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-2/bConfigurationValue"
    ln -s "$_utmp_dir/sysdev/usb2-2/authorized" "$_utmp_dir/sysdev/usb2-3/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-3/bConfigurationValue"
    ln -s "$_utmp_dir/sysdev/usb2-1/if0" "$_utmp_dir/sysclass/net/wwan0/device"
    printf '0\n' > "$_uout_dir/authorized"
    printf '1\n' > "$_uout_dir/bConfigurationValue"
    ln -s "$_uout_dir" "$_utmp_dir/sysdev/usb2-4/linkdir"
    WWAN_USB_REAUTH_DIR="$_utmp_dir/reauth_state"
    _assert_absent() { [ ! -e "$1" ] || return 1; [ ! -L "$1" ] || return 1; }
    _assert_marker() { [ ! -L "$1" ] || return 1; [ -f "$1" ] || return 1; printf '%s\n' "$2" | cmp - "$1"; }
    logger() { :; }
    sleep() { :; }
    eval "$(awk '
        /^_mbim_boot_id\(\)/,/^}/ { print }
        /^_usb_reauth_dir_trusted\(\)/,/^}/ { print }
        /^_mbim_retry_pending_usb_reauth\(\)/,/^}/ { print }
        /^usb_soft_reset_ctrl\(\)/,/^}/ { print }
    ' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh | sed "s|/sys/devices/|$_utmp_dir/sysdev/|g; s|/sys/class/|$_utmp_dir/sysclass/|g")"
    _cbid=$(_mbim_boot_id)
    _sub_stage="3.1_symonly"; # 1) Live-target symlink-only fixture: precheck enters, deletes symlink, and leaves target untouched at 0
    _usym_dir="$fixture/usb_reauth_symonly"
    mkdir -m 0700 -p "$_usym_dir" "$_usym_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb_tgt"
    printf '0\n' > "$_utmp_dir/sysdev/usb_tgt/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb_tgt/bConfigurationValue"
    _tgt_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb_tgt/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_tgt_id" "$_utmp_dir/sysdev/usb_tgt/authorized" > "$_uout_dir/valid_external_marker"
    chmod 0600 "$_uout_dir/valid_external_marker"
    ln -s "$_uout_dir/valid_external_marker" "$_usym_dir/state/doanduy_usb_reauth_onlysym"
    WWAN_USB_REAUTH_DIR="$_usym_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_usym_dir/state/doanduy_usb_reauth_onlysym"
    _assert_marker "$_uout_dir/valid_external_marker" "${_cbid}|0|${_tgt_id}|${_utmp_dir}/sysdev/usb_tgt/authorized"
    [ "$(cat "$_utmp_dir/sysdev/usb_tgt/authorized")" = "0" ]

    _sub_stage="3.2_dangling"; # 2) Dangling-symlink-ONLY fixture: [ -f "$_uf" ] is false so ONLY `|| [ -L "$_uf" ]` in precheck lets retry enter and delete it!
    _udang_dir="$fixture/usb_reauth_dangling"
    mkdir -m 0700 -p "$_udang_dir" "$_udang_dir/state"
    ln -s "$_uout_dir/does_not_exist_target" "$_udang_dir/state/doanduy_usb_reauth_dangling"
    [ ! -f "$_udang_dir/state/doanduy_usb_reauth_dangling" ]
    [ -L "$_udang_dir/state/doanduy_usb_reauth_dangling" ]
    WWAN_USB_REAUTH_DIR="$_udang_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_udang_dir/state/doanduy_usb_reauth_dangling"

    _sub_stage="3.3_unconfigured"; # 3) Authorized=1 but unconfigured (empty bConfigurationValue): MUST NOT clear marker early;
    # PATH sleep shim proves fallback ACTUALLY wrote 0 -> slept -> wrote 1 while retaining marker at retry=1!
    # Also verify Linux active config '0' (bConfigurationValue=0) is accepted as configured (clears marker without reset)!
    _uuncfg_dir="$fixture/usb_reauth_unconfigured"
    mkdir -m 0700 -p "$_uuncfg_dir" "$_uuncfg_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-uncfg" "$_uuncfg_dir/bin"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    : > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    _uid_u=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-uncfg/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_uid_u" "$_utmp_dir/sysdev/usb2-uncfg/authorized" > "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg"
    chmod 0600 "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg"
    cat > "$_uuncfg_dir/bin/sleep" <<EOF_USLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-uncfg/authorized" >> "$_uuncfg_dir/fallback_trace"
EOF_USLP
    chmod +x "$_uuncfg_dir/bin/sleep"
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    grep -qx '0' "$_uuncfg_dir/fallback_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_marker "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg" "${_cbid}|1|${_uid_u}|${_utmp_dir}/sysdev/usb2-uncfg/authorized"
    # Active configuration numbered '0' (valid in Linux sysfs) must clear marker cleanly WITHOUT writing authorized!
    : > "$_uuncfg_dir/fallback_trace"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    _mu_base=$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_uuncfg_dir/fallback_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "$_mu_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_absent "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg"

    _sub_stage="3b_nl_fd4"; # 3b) Newline-only bConfigurationValue ("\n") and fd-4 read error on authorized=1 MUST NOT reset healthy modem!
    # Both must leave authorized=1 (and mtime unchanged), keep fallback_trace empty, and increment retry counter.
    _real_cat=$(PATH=/usr/bin:/bin command -v cat)
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '\n' > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '%s|0|%s|%s\n' "$_cbid" "$_uid_u" "$_utmp_dir/sysdev/usb2-uncfg/authorized" > "$_uuncfg_dir/state/doanduy_usb_reauth_nl"
    chmod 0600 "$_uuncfg_dir/state/doanduy_usb_reauth_nl"
    : > "$_uuncfg_dir/fallback_trace"
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_uuncfg_dir/fallback_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "$_mu_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_marker "$_uuncfg_dir/state/doanduy_usb_reauth_nl" "${_cbid}|1|${_uid_u}|${_utmp_dir}/sysdev/usb2-uncfg/authorized"
    rm -f "$_uuncfg_dir/state/doanduy_usb_reauth_nl"

    # fd-4 read error while authorized=1: delegate fd 3 to real cat, fail ONLY fd 4!
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '%s|0|%s|%s\n' "$_cbid" "$_uid_u" "$_utmp_dir/sysdev/usb2-uncfg/authorized" > "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err"
    chmod 0600 "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err"
    cat > "$_uuncfg_dir/bin/cat" <<EOF_FD4CAT
#!/bin/sh
if [ "\${1:-}" = "/proc/self/fd/4" ]; then
    exit 1
fi
exec "$_real_cat" "\$@"
EOF_FD4CAT
    chmod +x "$_uuncfg_dir/bin/cat"
    : > "$_uuncfg_dir/fallback_trace"
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_uuncfg_dir/fallback_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "$_mu_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_marker "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err" "${_cbid}|1|${_uid_u}|${_utmp_dir}/sysdev/usb2-uncfg/authorized"
    rm -f "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err" "$_uuncfg_dir/bin/cat"

    _sub_stage="3c_sat_tries4"; # 3c) tries=4 worker killed by timeout AFTER writing authorized=0 MUST saturate marker at tries=5 (NOT delete it!),
    # and the next retry pass MUST restore authorized=1 and clear the saturated marker without any 1->0 toggle!
    _usat_dir="$fixture/usb_reauth_sat"
    mkdir -m 0700 -p "$_usat_dir" "$_usat_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-sat" "$_usat_dir/bin"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-sat/authorized"
    : > "$_utmp_dir/sysdev/usb2-sat/bConfigurationValue"
    _sat_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-sat/authorized")
    printf '%s|4|%s|%s\n' "$_cbid" "$_sat_id" "$_utmp_dir/sysdev/usb2-sat/authorized" > "$_usat_dir/state/doanduy_usb_reauth_sat"
    chmod 0600 "$_usat_dir/state/doanduy_usb_reauth_sat"
    _real_sleep=$(unset -f sleep 2>/dev/null || true; command -v sleep)
    cat > "$_usat_dir/bin/sleep" <<EOF_SATSLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-sat/authorized" >> "$_usat_dir/sat_trace"
exec "$_real_sleep" 30
EOF_SATSLP
    chmod +x "$_usat_dir/bin/sleep"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    grep -qx '0' "$_usat_dir/sat_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-sat/authorized")" = "0" ]
    _assert_marker "$_usat_dir/state/doanduy_usb_reauth_sat" "${_cbid}|5|${_sat_id}|${_utmp_dir}/sysdev/usb2-sat/authorized"
    # Saturated rescue pass restores authorized=1 (and retires marker cleanly without any extra 1->0->1 reset!)
    printf '1\n' > "$_utmp_dir/sysdev/usb2-sat/bConfigurationValue"
    : > "$_usat_dir/sat_trace"
    cat > "$_usat_dir/bin/sleep" <<EOF_SATRESC
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-sat/authorized" >> "$_usat_dir/sat_trace"
EOF_SATRESC
    chmod +x "$_usat_dir/bin/sleep"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_usat_dir/sat_trace" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-sat/authorized")" = "1" ]
    _assert_absent "$_usat_dir/state/doanduy_usb_reauth_sat"

    _sub_stage="3d_fd5_inherit"; # 3d) Real fd 5 inheritance regression test: run the real retry worker whose PATH sleep spawns a setsid descendant
    # that escapes timeout's process group while inheriting fd 5 (.lock). While that descendant lives, a second retry pass
    # on a healthy authorized=1/cfg=1 device MUST leave the marker intact; once released, the next retry retires the marker!
    _udesc_dir="$fixture/usb_reauth_fd5"
    mkdir -m 0700 -p "$_udesc_dir" "$_udesc_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-fd5" "$_udesc_dir/bin"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-fd5/authorized"
    : > "$_utmp_dir/sysdev/usb2-fd5/bConfigurationValue"
    _fd5_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-fd5/authorized")
    printf '%s|4|%s|%s\n' "$_cbid" "$_fd5_id" "$_utmp_dir/sysdev/usb2-fd5/authorized" > "$_udesc_dir/state/doanduy_usb_reauth_fd5"
    chmod 0600 "$_udesc_dir/state/doanduy_usb_reauth_fd5"
    cat > "$_udesc_dir/bin/sleep" <<EOF_FD5SLP
#!/bin/sh
setsid sh -c '
    printf "%s\n" "\$\$" > "$_udesc_dir/desc.pid"
    _dw=0
    while [ "\$_dw" -lt 300 ] && [ ! -e "$_udesc_dir/release_desc" ]; do
        "$_real_sleep" 0.05 2>/dev/null || "$_real_sleep" 1
        _dw=\$((_dw + 1))
    done
' >/dev/null 2>&1 &
exec "$_real_sleep" 30
EOF_FD5SLP
    chmod +x "$_udesc_dir/bin/sleep"
    (
        PATH="$_udesc_dir/bin:$PATH"
        _sub_stage="3d_retry_while_locked"; WWAN_USB_REAUTH_DIR="$_udesc_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ -s "$_udesc_dir/desc.pid" ]
    _desc_pid=$(cat "$_udesc_dir/desc.pid")
    _sub_stage="3d_kill0_desc"; kill -0 "$_desc_pid" 2>/dev/null
    _assert_marker "$_udesc_dir/state/doanduy_usb_reauth_fd5" "${_cbid}|5|${_fd5_id}|${_utmp_dir}/sysdev/usb2-fd5/authorized"
    # Even if device now reads authorized=1 + bConfigurationValue=1, concurrent retry MUST NOT acquire .lock or delete marker while descendant holds inherited fd 5!
    printf '1\n' > "$_utmp_dir/sysdev/usb2-fd5/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-fd5/bConfigurationValue"
    _sub_stage="3d_retry_while_locked"; WWAN_USB_REAUTH_DIR="$_udesc_dir/state" _mbim_retry_pending_usb_reauth
    _assert_marker "$_udesc_dir/state/doanduy_usb_reauth_fd5" "${_cbid}|5|${_fd5_id}|${_utmp_dir}/sysdev/usb2-fd5/authorized"
    # Release descendant holding fd 5, poll until .lock is actually acquirable via a short-lived flock -x -n probe, then verify third retry retires marker!
    : > "$_udesc_dir/release_desc"
    _dw=0; _lock_free=0
    while [ "$_dw" -lt 60 ]; do
        if flock -x -n 9 2>/dev/null 9>>"$_udesc_dir/state/.lock"; then
            _lock_free=1; break
        fi
        command sleep 0.05 2>/dev/null || command sleep 1
        _dw=$((_dw + 1))
    done
    _sub_stage="3d_lock_free"; [ "$_lock_free" -eq 1 ]
    _sub_stage="3d_retry_while_locked"; WWAN_USB_REAUTH_DIR="$_udesc_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_udesc_dir/state/doanduy_usb_reauth_fd5"

    _sub_stage="3e_saturated"; # 3e) Saturated tries=5 with authorized=1 and empty bConfigurationValue MUST suppress ALL writes to authorized (proved via mtime write-detector with unsaturated positive control!)
    printf '1\n' > "$_utmp_dir/sysdev/usb2-sat/authorized"
    : > "$_utmp_dir/sysdev/usb2-sat/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-sat/authorized"
    _m_base=$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-sat/authorized")
    # Positive control for write-detector: unsaturated tries=0 toggles 0->1 and MUST advance mtime!
    printf '%s|0|%s|%s\n' "$_cbid" "$_sat_id" "$_utmp_dir/sysdev/usb2-sat/authorized" > "$_usat_dir/state/doanduy_usb_reauth_posw"
    chmod 0600 "$_usat_dir/state/doanduy_usb_reauth_posw"
    cat > "$_usat_dir/bin/sleep" <<EOF_SATNOSLP
#!/bin/sh
:
EOF_SATNOSLP
    chmod +x "$_usat_dir/bin/sleep"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-sat/authorized")" != "$_m_base" ]
    rm -f "$_usat_dir/state/doanduy_usb_reauth_posw"
    # Now saturated tries=5: MUST leave mtime IDENTICAL to _m_base (zero writes to authorized!) and retire marker cleanly!
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-sat/authorized"
    printf '%s|5|%s|%s\n' "$_cbid" "$_sat_id" "$_utmp_dir/sysdev/usb2-sat/authorized" > "$_usat_dir/state/doanduy_usb_reauth_sat1"
    chmod 0600 "$_usat_dir/state/doanduy_usb_reauth_sat1"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-sat/authorized")" = "$_m_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-sat/authorized")" = "1" ]
    _assert_absent "$_usat_dir/state/doanduy_usb_reauth_sat1"

    _sub_stage="4_real_timeout"; # 4) Real timeout -s KILL expiry test: PATH-shimmed cat traps TERM and spawns a TERM-ignoring exec sleep 30 child;
    # worker must return well before 30s (<15s) AND the spawned child must be SIGKILLed (checked explicitly without set -e exemption)!
    _utmo_dir="$fixture/usb_reauth_tmo"
    mkdir -m 0700 -p "$_utmo_dir" "$_utmo_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-tmo" "$_utmo_dir/bin"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-tmo/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-tmo/bConfigurationValue"
    _tmo_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-tmo/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_tmo_id" "$_utmp_dir/sysdev/usb2-tmo/authorized" > "$_utmo_dir/state/doanduy_usb_reauth_tmo"
    chmod 0600 "$_utmo_dir/state/doanduy_usb_reauth_tmo"
    _real_timeout=$(unset -f timeout 2>/dev/null || true; command -v timeout)
    cat > "$_utmo_dir/bin/timeout" <<EOF_TMOWRAP
#!/bin/sh
printf '%s %s\n' "\${1:-}" "\${2:-}" >> "$_utmo_dir/tmo_sig"
exec "$_real_timeout" "\$@"
EOF_TMOWRAP
    chmod +x "$_utmo_dir/bin/timeout"
    cat > "$_utmo_dir/bin/cat" <<EOF_TMOCAT
#!/bin/sh
trap '' TERM HUP INT
sh -c 'trap "" TERM HUP INT; exec sleep 30' &
printf '%s\n' "\$!" > "$_utmo_dir/child.pid"
wait
EOF_TMOCAT
    chmod +x "$_utmo_dir/bin/cat"
    : > "$_utmo_dir/tmo_sig"
    _tmo_t0=$(date +%s)
    (
        PATH="$_utmo_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_utmo_dir/state" _mbim_retry_pending_usb_reauth
    )
    _tmo_dt=$(( $(date +%s) - _tmo_t0 ))
    [ "$_tmo_dt" -lt 15 ]
    _sub_stage="4_tmo_sig"; grep -qx -- '-s KILL' "$_utmo_dir/tmo_sig"
    [ -s "$_utmo_dir/child.pid" ]
    _tmo_cpid=$(cat "$_utmo_dir/child.pid")
    _tmo_dead=0; _tmo_w=0
    while [ "$_tmo_w" -lt 20 ]; do
        if ! kill -0 "$_tmo_cpid" 2>/dev/null; then
            _tmo_dead=1; break
        fi
        _pst=$(sed 's/^.*)[[:space:]]*//' "/proc/$_tmo_cpid/stat" 2>/dev/null | awk '{print $1}' || true)
        if [ "$_pst" = "Z" ]; then
            _tmo_dead=1; break
        elif [ -z "$_pst" ] && ! kill -0 "$_tmo_cpid" 2>/dev/null; then
            _tmo_dead=1; break
        fi
        command sleep 0.05 2>/dev/null || command sleep 1
        _tmo_w=$((_tmo_w + 1))
    done
    _sub_stage="4_tmo_dead"; [ "$_tmo_dead" -eq 1 ]
    _assert_marker "$_utmo_dir/state/doanduy_usb_reauth_tmo" "${_cbid}|1|${_tmo_id}|${_utmp_dir}/sysdev/usb2-tmo/authorized"

    _sub_stage="5_readerr"; # Failed cat returning partial '1' + exit 1 must NOT delete marker (test via PATH shim since timeout sh -c spawns subshell)
    _uread_dir="$fixture/usb_reauth_readerr"
    mkdir -m 0700 -p "$_uread_dir" "$_uread_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-r/if0" "$_uread_dir/bin"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-r/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    _rid=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-r/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_rid" "$_utmp_dir/sysdev/usb2-r/authorized" > "$_uread_dir/state/doanduy_usb_reauth_rerr"
    chmod 0600 "$_uread_dir/state/doanduy_usb_reauth_rerr"
    printf '#!/bin/sh\nprintf "1\\n"\nexit 1\n' > "$_uread_dir/bin/cat"
    chmod +x "$_uread_dir/bin/cat"
    (
        PATH="$_uread_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state" _mbim_retry_pending_usb_reauth
    )
    _assert_marker "$_uread_dir/state/doanduy_usb_reauth_rerr" "${_cbid}|1|${_rid}|${_utmp_dir}/sysdev/usb2-r/authorized"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "0" ]

    # Inode mismatch (dev:ino changed) must clear stale marker without touching the replacement file
    _id_old="99999:99999"
    printf '%s|0|%s|%s\n' "$_cbid" "$_id_old" "$_utmp_dir/sysdev/usb2-r/authorized" > "$_uread_dir/state/doanduy_usb_reauth_rerr"
    chmod 0600 "$_uread_dir/state/doanduy_usb_reauth_rerr"
    WWAN_USB_REAUTH_DIR="$_uread_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_rerr"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "0" ]

    # Legacy 3-field marker (empty dev:ino) must be deleted WITHOUT reauthorizing authorized=0!
    printf '%s|0|%s\n' "$_cbid" "$_utmp_dir/sysdev/usb2-r/authorized" > "$_uread_dir/state/doanduy_usb_reauth_legacy"
    chmod 0600 "$_uread_dir/state/doanduy_usb_reauth_legacy"
    WWAN_USB_REAUTH_DIR="$_uread_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_legacy"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "0" ]

    # USB_AUTH_ID mismatch OR empty USB_AUTH_ID in usb_soft_reset_ctrl must fail closed even when IFNAME has a matching live sysfs endpoint;
    # positive control differing ONLY in USB_AUTH_ID must actually toggle 1 -> 0 (observed during sleep 1) -> 1!
    mkdir -p "$_utmp_dir/sysclass/net/wwan_r" "$_uread_dir/pos_bin"
    ln -s "$_utmp_dir/sysdev/usb2-r/if0" "$_utmp_dir/sysclass/net/wwan_r/device"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    cat > "$_uread_dir/pos_bin/sleep" <<EOF_POSSLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-r/authorized" >> "$_uread_dir/pos_trace"
EOF_POSSLP
    chmod +x "$_uread_dir/pos_bin/sleep"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-r/authorized"
    _mr_base=$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")
    : > "$_uread_dir/pos_trace"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID="88888:88888"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        ! usb_soft_reset_ctrl
    )
    [ ! -s "$_uread_dir/pos_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")" = "$_mr_base" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID=""
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        ! usb_soft_reset_ctrl
    )
    [ ! -s "$_uread_dir/pos_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")" = "$_mr_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID="$_rid"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        usb_soft_reset_ctrl
    )
    grep -qx '0' "$_uread_dir/pos_trace"
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")" != "$_mr_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    # Direct reset leaving bConfigurationValue empty after write MUST complete 0->1 toggle, fail, leave authorized=1, AND retain marker!
    : > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    : > "$_uread_dir/empty_cfg_trace"
    cat > "$_uread_dir/pos_bin/sleep" <<EOF_EMPSLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-r/authorized" >> "$_uread_dir/empty_cfg_trace"
EOF_EMPSLP
    chmod +x "$_uread_dir/pos_bin/sleep"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID="$_rid"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        ! usb_soft_reset_ctrl
    )
    grep -qx '0' "$_uread_dir/empty_cfg_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_marker "$_uread_dir/state/doanduy_usb_reauth_usb2-r" "${_cbid}|0|${_rid}|${_utmp_dir}/sysdev/usb2-r/authorized"
    rm -f "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    # Relative WWAN_USB_REAUTH_DIR must create marker in expected absolute state dir and clean it up across cd -P "$udev"!
    : > "$_uread_dir/rel_trace"
    cat > "$_uread_dir/pos_bin/sleep" <<EOF_RELSLP
#!/bin/sh
_rm="$_uread_dir/state/doanduy_usb_reauth_usb2-r"
if [ ! -L "\$_rm" ] && [ -f "\$_rm" ] && printf '%s\n' "${_cbid}|0|${_rid}|${_utmp_dir}/sysdev/usb2-r/authorized" | cmp - "\$_rm" >/dev/null 2>&1; then
    cat "$_utmp_dir/sysdev/usb2-r/authorized" >> "$_uread_dir/rel_trace"
fi
EOF_RELSLP
    chmod +x "$_uread_dir/pos_bin/sleep"
    (
        cd "$_uread_dir"
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="state"
        IFNAME="wwan_r"
        USB_AUTH_ID="$_rid"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        usb_soft_reset_ctrl
    )
    grep -qx '0' "$_uread_dir/rel_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"

    _id1=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-1/authorized")
    _id2=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-2/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_id1" "$_utmp_dir/sysdev/usb2-1/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-1"
    printf 'stale-boot-id|0|%s|%s\n' "$_id2" "$_utmp_dir/sysdev/usb2-2/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-2"
    printf '%s|0|%s|%s\n' "$_cbid" "$_id2" "$_utmp_dir/sysdev/usb2-3/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-3"
    # Symlinked parent directory escaping /sys/devices/ must be rejected without modifying outside target
    _idout=$(stat -c '%d:%i' "$_uout_dir/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_idout" "$_utmp_dir/sysdev/usb2-4/linkdir/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-4"
    # Transiently absent path must increment retry counter and preserve marker (<5)
    printf '%s|0|11111:22222|%s\n' "$_cbid" "$_utmp_dir/sysdev/usb2-absent/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"
    # Transiently absent path at retry=4 must clear marker on 5th attempt
    printf '%s|4|11111:22222|%s\n' "$_cbid" "$_utmp_dir/sysdev/usb2-absent2/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent2"
    chmod 0600 "$_utmp_dir"/reauth_state/doanduy_usb_reauth_*
    _mbim_retry_pending_usb_reauth
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "1" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-1"
    [ "$(cat "$_utmp_dir/sysdev/usb2-2/authorized")" = "0" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-2"
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-3"
    [ "$(cat "$_uout_dir/authorized")" = "0" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-4"
    _assert_marker "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent" "${_cbid}|1|11111:22222|${_utmp_dir}/sysdev/usb2-absent/authorized"
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent2"
    # Now make usb2-absent appear with authorized=0 and active bConfigurationValue=1 and matching dev:ino and verify recovery completes
    mkdir -p "$_utmp_dir/sysdev/usb2-absent"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-absent/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-absent/bConfigurationValue"
    _idabs=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-absent/authorized")
    printf '%s|1|%s|%s\n' "$_cbid" "$_idabs" "$_utmp_dir/sysdev/usb2-absent/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"
    chmod 0600 "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"
    _mbim_retry_pending_usb_reauth
    [ "$(cat "$_utmp_dir/sysdev/usb2-absent/authorized")" = "1" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"

    _sub_stage="6_sigterm"; # SIGTERM survival test on usb_soft_reset_ctrl: hold the inter-write sleep at a deterministic barrier while authorized=0,
    # include an unshielded witness in the SAME process group to prove kill -TERM -$_up actually delivered SIGTERM to the pgrp
    # BEFORE releasing the barrier, then verify shielded subshell restores 1 + clears marker AND wrapper exits 143!
    unset -f sleep
    printf '1\n' > "$_utmp_dir/sysdev/usb2-1/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-1/bConfigurationValue"
    mkdir -p "$_utmp_dir/sig_bin"
    cat > "$_utmp_dir/sig_bin/sleep" <<EOF_SIGSLP
#!/bin/sh
if [ "\${1:-}" = "1" ]; then
    sed 's/^.*)[[:space:]]*//' /proc/\$\$/stat 2>/dev/null | awk '{print \$3}' > "$_utmp_dir/worker_pgid"
    : > "$_utmp_dir/in_sleep"
    while [ ! -e "$_utmp_dir/release_sleep" ]; do
        "$_real_sleep" 0.05 2>/dev/null || "$_real_sleep" 1
    done
fi
EOF_SIGSLP
    chmod +x "$_utmp_dir/sig_bin/sleep"
    cat > "$_utmp_dir/run_sigterm.sh" <<'EOF_USBSIG'
#!/bin/sh
_ut="$1"; WWAN_USB_REAUTH_DIR="$2"; script="$3"; _rs="$4"
logger() { :; }
(
    trap ': > "$_ut/witness_got_term"; exit 0' TERM
    : > "$_ut/witness_ready"
    _ww=0
    while [ "$_ww" -lt 200 ] && [ ! -e "$_ut/witness_got_term" ]; do
        "$_rs" 0.05 2>/dev/null || "$_rs" 1
        _ww=$((_ww + 1))
    done
) &
eval "$(awk '
    /^_mbim_boot_id\(\)/,/^}/ { print }
    /^_usb_reauth_dir_trusted\(\)/,/^}/ { print }
    /^usb_soft_reset_ctrl\(\)/,/^}/ { print }
' "$script" | sed "s|/sys/devices/|$_ut/sysdev/|g; s|/sys/class/|$_ut/sysclass/|g")"
trap 'exit 143' TERM
PATH="$_ut/sig_bin:$PATH"
IFNAME="wwan0"
USB_AUTH_ID=$(stat -c '%d:%i' "$_ut/sysdev/usb2-1/authorized")
find_usb_root_for_netdev() { printf '%s\n' "$_ut/sysdev/usb2-1"; }
usb_soft_reset_ctrl
EOF_USBSIG
    chmod +x "$_utmp_dir/run_sigterm.sh"
    setsid sh "$_utmp_dir/run_sigterm.sh" "$_utmp_dir" "$_utmp_dir/reauth_state" "luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh" "$_real_sleep" &
    _up=$!
    _t0=0
    while [ "$_t0" -lt 60 ] && { [ ! -e "$_utmp_dir/in_sleep" ] || [ ! -e "$_utmp_dir/witness_ready" ]; }; do
        command sleep 0.05 2>/dev/null || command sleep 1
        _t0=$((_t0 + 1))
    done
    # Separate statements so set -e ALWAYS aborts if either barrier file is missing!
    [ -e "$_utmp_dir/in_sleep" ]
    [ -e "$_utmp_dir/witness_ready" ]
    [ -s "$_utmp_dir/worker_pgid" ]
    _wpgid=$(cat "$_utmp_dir/worker_pgid" | tr -cd '0-9')
    [ -n "$_wpgid" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "0" ]
    # Deliver SIGTERM to BOTH the outer wrapper process group (-$_up) AND timeout's worker process group (-$_wpgid) WHILE held at the barrier!
    kill -TERM -"$_up"
    kill -TERM -"$_wpgid"
    _t0=0
    while [ "$_t0" -lt 40 ] && [ ! -e "$_utmp_dir/witness_got_term" ]; do
        command sleep 0.05 2>/dev/null || command sleep 1
        _t0=$((_t0 + 1))
    done
    [ -e "$_utmp_dir/witness_got_term" ]
    command sleep 0.15 2>/dev/null || command sleep 1
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "0" ]
    _assert_marker "$_utmp_dir/reauth_state/doanduy_usb_reauth_usb2-1" "${_cbid}|0|${_id1}|${_utmp_dir}/sysdev/usb2-1/authorized"
    # Release barrier and verify shielded worker inside timeout finishes restoring 1, removes marker, and outer wrapper exits 143
    : > "$_utmp_dir/release_sleep"
    _sig_rc=0
    wait "$_up" || _sig_rc=$?
    [ "$_sig_rc" -eq 143 ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "1" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_usb2-1"
    _sub_stage="7_overlayfs"; # Regression (real OpenWrt overlayfs '/'=0:777 + non-canonical path rejection in _usb_reauth_dir_trusted)
    _ov_dir=$(mktemp -d)
    mkdir -p -m 0755 "$_ov_dir/run"
    mkdir -p -m 0700 "$_ov_dir/run/doanduy_usb_reauth"
    _ov_stat() {
        _ov_p="${3:-}"
        if [ "$_ov_p" = "/" ]; then echo "0:777"
        elif [ "$_ov_p" = "$_ov_dir/run/doanduy_usb_reauth" ]; then echo "0:700"
        elif [ "$_ov_p" = "$_ov_dir/run" ]; then echo "0:755"
        else echo "0:1777"; fi
    }
    (
        stat() { _ov_stat "$@"; }
        _usb_reauth_dir_trusted "$_ov_dir/run/doanduy_usb_reauth" 0 2
        ! _usb_reauth_dir_trusted "$_ov_dir/run/doanduy_usb_reauth/" 0 2
        ! _usb_reauth_dir_trusted "${_ov_dir}//run/doanduy_usb_reauth" 0 2
        ! _usb_reauth_dir_trusted "$_ov_dir/run/.." 0 2
        # Verify non-root owner on '/' with 777 is strictly rejected!
        _ov_stat_bad() { [ "${3:-}" = "/" ] && echo "1001:777" || _ov_stat "$@"; }
        stat() { _ov_stat_bad "$@"; }
        ! _usb_reauth_dir_trusted "$_ov_dir/run/doanduy_usb_reauth" 0 2
    )
    rm -rf "$_ov_dir"
)

printf 'MBIM checks passed. Startup caps failure, disconnect/USB/baseband recovery, fe80:: filter, FIFO timeout, stale-IP reconcile, pin2 tolerance, subscriber retry and delayed IP.\n'
rc" -ne 0 ]; then echo "DIAG_FAIL: stage=${_diag_stage} rc=${_rc} dt=$(($(date +%s)-_diag_t0))s" >&2; fi; rm -rf "${fixture:-}"' EXIT

dialer=luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
sed -n '/^dialer_boot_id() {$/,/^}$/p' "$dialer" > "$fixture/functions"
sed -n '/^dialer_qmi_gen_tag() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^_mbim_v2_v3_nonserial_sig() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^dialer_qmi_gen_matches() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
sed -n '/^ensure_modem_radio_online() {$/,/^check_qmi_pin() {$/p' "$dialer" | sed '$d' >> "$fixture/functions"
sed -n '/^publish_umbim_config() {$/,/^run_native_mbim() {$/p' "$dialer" | sed '$d' >> "$fixture/functions"
sed -n '/^run_native_mbim() {$/,/^}$/p' "$dialer" >> "$fixture/functions"
. "$fixture/functions"
interface=fixture
IFNAME=wwan0
WWAN_LOCK_DIR="$fixture"
WWAN_TMP_DIR="$fixture"
CTRL_DEV="$fixture/control"
touch "$CTRL_DEV"
dialer_qmi_gen_tag() { echo "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"; }
qmi_lock_file() { echo "$fixture/qmi_ctrl.lock"; }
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

_diag_stage="S01-b2"; # S01-b2: run_to real timeout boundary returns 124 on blocking FIFO without leaking lock FD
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
_mbim_boot_id() { echo "00000001-0000-4000-8000-000000000001"; }
qmi_lock_file() { echo "$fixture/qmi_ctrl.lock"; }
modem_lock_run() { "$@"; }
dialer_qmi_gen_tag() { echo "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"; }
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
printf 'active|12|%s|00000001-0000-4000-8000-000000000001|v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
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
printf 'active|16|%s|00000001-0000-4000-8000-000000000001|v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
printf '2\n' > "$fixture/doanduy_mbim_rec_tries_control"
mbim_reconcile_unresolved_session && exit 1 || true
grep -q 'flushed' "$fixture/ip_flushes"
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
[ "$MBIM_LAST_FAIL_STAGE" = "caps" ]

# Wedged modem (caps fail & disconnect fail & carrier=1): at >=5 tries withdraws L3, keeps unresolved ledger, flags caps reset!
CAPS_FAIL_MOCK=1; MBIM_LAST_FAIL_STAGE=""
: > "$fixture/ip_flushes"; : > "$fixture/proto_downs"
printf 'active|20|%s|00000001-0000-4000-8000-000000000001|v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
printf '4\n' > "$fixture/doanduy_mbim_rec_tries_control"
mbim_reconcile_unresolved_session && exit 1 || true
grep -q 'flushed' "$fixture/ip_flushes"
grep -qx "init:${IFNAME}:0" "$fixture/proto_downs"
[ -f "$(mbim_session_file "$CTRL_DEV")" ]
[ "$MBIM_LAST_FAIL_STAGE" = "caps" ]

# Malformed same-boot MBIM ledger MUST survive both saved pre-reset baseline and >=5 retry recovery on a real char device (/dev/null) without resetting or deleting ledger; recognized-weak and same-boot v2->v3 upgrade controls MUST reset & retire after new strong v3 gen!
(
    CTRL_DEV="/dev/null"
    _m_resets=0
    _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"
    dialer_qmi_gen_tag() { printf '%s\n' "$_m_gen_cur"; }
    usb_soft_reset_ctrl() {
        _m_resets=$((_m_resets + 1))
        _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:3;r=46256;i=72;c=1797366699"
        return 0
    }
    # Negative test: malformed ledger survives both pre-gen retirement and >=5 reset gate even with [ -c /dev/null ]
    printf 'active|24|%s|00000001-0000-4000-8000-000000000001|v2:b=00000001-0000-4000-8000-000000000001 ;s=malformed\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
    printf 'v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:oldser:1:1;r=46256;i=70;c=1797366600\n' > "$fixture/doanduy_mbim_pre_gen_null"
    printf '5\n' > "$fixture/doanduy_mbim_id_tries_null"
    mbim_reconcile_unresolved_session && exit 1 || true
    [ -f "$(mbim_session_file "$CTRL_DEV")" ]
    [ "$_m_resets" -eq 0 ]

    # Positive control: recognized weak tag triggers usb_soft_reset_ctrl on 5th try & retires ledger once new strong v3 gen appears
    # First verify active SMS renewal exclusive lock DEFERS the legacy USB reset (0 resets, ledger preserved)!
    rm -f "$fixture/doanduy_mbim_pre_gen_null"
    printf 'active|26|%s|00000001-0000-4000-8000-000000000001|v2:weak:00000001-0000-4000-8000-000000000001:46256\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
    printf '4\n' > "$fixture/doanduy_mbim_id_tries_null"
    (
        flock -x 9
        mbim_reconcile_unresolved_session && exit 1 || true
    ) 9>>"$fixture/doanduy_sms_renew.lock"
    [ -f "$(mbim_session_file "$CTRL_DEV")" ]
    [ "$_m_resets" -eq 0 ]
    # Once SMS renewal lock is released, legacy reset proceeds and retires ledger after new strong v3 gen!
    _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606"
    printf '4\n' > "$fixture/doanduy_mbim_id_tries_null"
    mbim_reconcile_unresolved_session
    [ "$_m_resets" -eq 1 ]
    [ ! -f "$(mbim_session_file "$CTRL_DEV")" ]

    # Same-boot v2->v3 upgrade with delimited serial (old v2 stored 'AB' vs new v3 'A%7CB'): MUST NOT falsely mismatch/discard ledger on try 1; MUST reset & retire only on 5th try with new v3 gen!
    _m_resets=0
    _m_gen_cur="v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:A%7CB:1:2;r=46256;i=71;c=1797366606"
    rm -f "$fixture/doanduy_mbim_pre_gen_null" "$fixture/doanduy_mbim_id_tries_null"
    printf 'active|28|%s|00000001-0000-4000-8000-000000000001|v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:AB:1:2;r=46256;i=71;c=1797366606\n' "$CTRL_DEV" > "$(mbim_session_file "$CTRL_DEV")"
    _upg_rc=0
    _mbim_gen_matches_strong "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:AB:1:2;r=46256;i=71;c=1797366606" "$_m_gen_cur" || _upg_rc=$?
    [ "$_upg_rc" -eq 2 ]
    mbim_reconcile_unresolved_session && exit 1 || true
    [ -f "$(mbim_session_file "$CTRL_DEV")" ]
    [ "$_m_resets" -eq 0 ]
    printf '4\n' > "$fixture/doanduy_mbim_id_tries_null"
    mbim_reconcile_unresolved_session
    [ "$_m_resets" -eq 1 ]
    [ ! -f "$(mbim_session_file "$CTRL_DEV")" ]

    # Same-boot v2->v3 upgrade with clean alphanumeric serial (no '%' in v3, e.g. '6ae59394'): MUST verify as exact match (rc=0)!
    _mbim_gen_matches_strong \
        "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:6ae59394:2:2;r=46256;i=71;c=1797366606" \
        "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:6ae59394:2:2;r=46256;i=71;c=1797366606"

    # Same-boot PCIe v2->v3 upgrade: matching PCIe body -> rc=0; recreated PCIe node (different inode/ctime) -> rc=1 (mismatch, NEVER stranded!)
    _mbim_gen_matches_strong \
        "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=71;c=1797366606" \
        "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=71;c=1797366606"
    _pci_rc=0
    _mbim_gen_matches_strong \
        "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=71;c=1797366606" \
        "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/pci0/0000:01:00.0;h=pci:0000:01:00.0:0x14c3:0x4d75;r=46256;i=72;c=1797366699" || _pci_rc=$?
    [ "$_pci_rc" -eq 1 ]

    # Verify dialer_qmi_gen_matches handles v2:weak <-> v3:b= symmetrically (same boot -> 2, diff boot -> 1)
    unset -f dialer_qmi_gen_matches 2>/dev/null || true
    sed -n '/^dialer_qmi_gen_matches() {$/,/^}$/p' "$dialer" > "$fixture/fn_dqm.sh"
    . "$fixture/fn_dqm.sh"
    _w1=0; dialer_qmi_gen_matches "v2:weak:00000001-0000-4000-8000-000000000001:46256" "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606" || _w1=$?
    [ "$_w1" -eq 2 ]
    _w2=0; dialer_qmi_gen_matches "v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606" "v2:weak:00000001-0000-4000-8000-000000000001:46256" || _w2=$?
    [ "$_w2" -eq 2 ]
    _w3=0; dialer_qmi_gen_matches "v2:weak:00000001-0000-4000-8000-000000000001:46256" "v3:b=00000002-0000-4000-8000-000000000002;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:ser1:1:2;r=46256;i=71;c=1797366606" || _w3=$?
    [ "$_w3" -eq 1 ]
)
# Raw USB serial lossless encoding (A:B|C;D E vs ABCDE + same-boot v2->v3 Lua check) verified through BOTH Lua producer/validator and shell _mbim_tag_is_strong!
if command -v lua >/dev/null 2>&1; then
    printf 'A:B|C;D E\n' > "$fixture/ser_raw1"
    printf 'ABCDE\n' > "$fixture/ser_raw2"
    sed -n '/^local function qmi_read_usb_serial_encoded(p)$/,/^end$/p' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua > "$fixture/ser_check.lua"
    sed -n '/^    local UUID_PAT =/,/^    if gcmp ~= "match" then$/p' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua | sed '$d' | awk '/^    local gcmp$/{exit} {print}' >> "$fixture/ser_check.lua"
    cat >> "$fixture/ser_check.lua" <<'LUA_SER_EOF'
local s1 = qmi_read_usb_serial_encoded(arg[1])
local s2 = qmi_read_usb_serial_encoded(arg[2])
assert(s1 == "A%3AB%7CC%3BD%20E", "bad s1=" .. tostring(s1))
assert(s2 == "ABCDE", "bad s2=" .. tostring(s2))
assert(s1 ~= s2, "serial collision")
local t1 = string.format("v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:%s:1:2;r=46256;i=71;c=1797366606", s1)
local t2 = string.format("v3:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:%s:1:2;r=46256;i=71;c=1797366606", s2)
local v2_old = "v2:b=00000001-0000-4000-8000-000000000001;s=/sys/devices/usb1/1-1;h=usb:1-1:2c7c:0800:AB:1:2;r=46256;i=71;c=1797366606"
assert(is_strong_v3_gen(t1), "Lua rejected t1")
assert(is_strong_v3_gen(t2), "Lua rejected t2")
assert(not is_strong_v3_gen(v2_old), "Lua accepted legacy v2 as v3")
assert(is_legacy_v2_strong(v2_old), "Lua rejected legacy v2")
io.write(t1 .. "\n" .. t2 .. "\n")
LUA_SER_EOF
    _lua_tags=$(lua "$fixture/ser_check.lua" "$fixture/ser_raw1" "$fixture/ser_raw2")
    _t1=$(printf '%s\n' "$_lua_tags" | sed -n '1p')
    _t2=$(printf '%s\n' "$_lua_tags" | sed -n '2p')
    [ "$_t1" != "$_t2" ]
    _mbim_tag_is_strong "$_t1"
    _mbim_tag_is_strong "$_t2"
fi

# Verify read_pcie_sms.lua enforces QMI/MBIM device flock inside mbim_close_cli and proto teardown budgets <= 3s
grep -q 'ensure_qmi_device_flock(mdev)' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
grep -q '/proc/\${dpid}/fd' luci-app-doanduy-modem/root/lib/netifd/proto/duydoan5g.sh

# Verify USB authorized=0 anti-stranding: _mbim_retry_pending_usb_reauth recovers stranded file, preserves bounded retry budget on transient read/absent failures, ignores stale boot_id, rejects symlinked markers & symlinked parent targets, and usb_soft_reset_ctrl survives SIGTERM delivered directly to the toggle process group
(
    set -eu
    _sub_stage="sub_start"
    trap '_src=$?; if [ "$_src" -ne 0 ]; then echo "DIAG_SUB_FAIL: sub_stage=${_sub_stage} rc=${_src} dt=$(($(date +%s)-_diag_t0))s" >&2; fi' EXIT
    unset -f timeout 2>/dev/null || true
    _utmp_dir="$fixture/usb_reauth_test"
    _uout_dir="$fixture/usb_outside"
    mkdir -m 0700 -p "$_utmp_dir"
    mkdir -m 0700 -p "$_utmp_dir/reauth_state"
    mkdir -p "$_utmp_dir/sysdev/usb2-1/if0" "$_utmp_dir/sysdev/usb2-2" "$_utmp_dir/sysdev/usb2-3" "$_utmp_dir/sysdev/usb2-4" "$_utmp_dir/sysclass/net/wwan0" "$_uout_dir"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-1/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-1/bConfigurationValue"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-2/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-2/bConfigurationValue"
    ln -s "$_utmp_dir/sysdev/usb2-2/authorized" "$_utmp_dir/sysdev/usb2-3/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-3/bConfigurationValue"
    ln -s "$_utmp_dir/sysdev/usb2-1/if0" "$_utmp_dir/sysclass/net/wwan0/device"
    printf '0\n' > "$_uout_dir/authorized"
    printf '1\n' > "$_uout_dir/bConfigurationValue"
    ln -s "$_uout_dir" "$_utmp_dir/sysdev/usb2-4/linkdir"
    WWAN_USB_REAUTH_DIR="$_utmp_dir/reauth_state"
    _assert_absent() { [ ! -e "$1" ] || return 1; [ ! -L "$1" ] || return 1; }
    _assert_marker() { [ ! -L "$1" ] || return 1; [ -f "$1" ] || return 1; printf '%s\n' "$2" | cmp - "$1"; }
    logger() { :; }
    sleep() { :; }
    eval "$(awk '
        /^_mbim_boot_id\(\)/,/^}/ { print }
        /^_usb_reauth_dir_trusted\(\)/,/^}/ { print }
        /^_mbim_retry_pending_usb_reauth\(\)/,/^}/ { print }
        /^usb_soft_reset_ctrl\(\)/,/^}/ { print }
    ' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh | sed "s|/sys/devices/|$_utmp_dir/sysdev/|g; s|/sys/class/|$_utmp_dir/sysclass/|g")"
    _cbid=$(_mbim_boot_id)
    _sub_stage="3.1_symonly"; # 1) Live-target symlink-only fixture: precheck enters, deletes symlink, and leaves target untouched at 0
    _usym_dir="$fixture/usb_reauth_symonly"
    mkdir -m 0700 -p "$_usym_dir" "$_usym_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb_tgt"
    printf '0\n' > "$_utmp_dir/sysdev/usb_tgt/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb_tgt/bConfigurationValue"
    _tgt_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb_tgt/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_tgt_id" "$_utmp_dir/sysdev/usb_tgt/authorized" > "$_uout_dir/valid_external_marker"
    chmod 0600 "$_uout_dir/valid_external_marker"
    ln -s "$_uout_dir/valid_external_marker" "$_usym_dir/state/doanduy_usb_reauth_onlysym"
    WWAN_USB_REAUTH_DIR="$_usym_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_usym_dir/state/doanduy_usb_reauth_onlysym"
    _assert_marker "$_uout_dir/valid_external_marker" "${_cbid}|0|${_tgt_id}|${_utmp_dir}/sysdev/usb_tgt/authorized"
    [ "$(cat "$_utmp_dir/sysdev/usb_tgt/authorized")" = "0" ]

    _sub_stage="3.2_dangling"; # 2) Dangling-symlink-ONLY fixture: [ -f "$_uf" ] is false so ONLY `|| [ -L "$_uf" ]` in precheck lets retry enter and delete it!
    _udang_dir="$fixture/usb_reauth_dangling"
    mkdir -m 0700 -p "$_udang_dir" "$_udang_dir/state"
    ln -s "$_uout_dir/does_not_exist_target" "$_udang_dir/state/doanduy_usb_reauth_dangling"
    [ ! -f "$_udang_dir/state/doanduy_usb_reauth_dangling" ]
    [ -L "$_udang_dir/state/doanduy_usb_reauth_dangling" ]
    WWAN_USB_REAUTH_DIR="$_udang_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_udang_dir/state/doanduy_usb_reauth_dangling"

    _sub_stage="3.3_unconfigured"; # 3) Authorized=1 but unconfigured (empty bConfigurationValue): MUST NOT clear marker early;
    # PATH sleep shim proves fallback ACTUALLY wrote 0 -> slept -> wrote 1 while retaining marker at retry=1!
    # Also verify Linux active config '0' (bConfigurationValue=0) is accepted as configured (clears marker without reset)!
    _uuncfg_dir="$fixture/usb_reauth_unconfigured"
    mkdir -m 0700 -p "$_uuncfg_dir" "$_uuncfg_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-uncfg" "$_uuncfg_dir/bin"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    : > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    _uid_u=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-uncfg/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_uid_u" "$_utmp_dir/sysdev/usb2-uncfg/authorized" > "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg"
    chmod 0600 "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg"
    cat > "$_uuncfg_dir/bin/sleep" <<EOF_USLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-uncfg/authorized" >> "$_uuncfg_dir/fallback_trace"
EOF_USLP
    chmod +x "$_uuncfg_dir/bin/sleep"
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    grep -qx '0' "$_uuncfg_dir/fallback_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_marker "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg" "${_cbid}|1|${_uid_u}|${_utmp_dir}/sysdev/usb2-uncfg/authorized"
    # Active configuration numbered '0' (valid in Linux sysfs) must clear marker cleanly WITHOUT writing authorized!
    : > "$_uuncfg_dir/fallback_trace"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    _mu_base=$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_uuncfg_dir/fallback_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "$_mu_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_absent "$_uuncfg_dir/state/doanduy_usb_reauth_uncfg"

    _sub_stage="3b_nl_fd4"; # 3b) Newline-only bConfigurationValue ("\n") and fd-4 read error on authorized=1 MUST NOT reset healthy modem!
    # Both must leave authorized=1 (and mtime unchanged), keep fallback_trace empty, and increment retry counter.
    _real_cat=$(PATH=/usr/bin:/bin command -v cat)
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '\n' > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '%s|0|%s|%s\n' "$_cbid" "$_uid_u" "$_utmp_dir/sysdev/usb2-uncfg/authorized" > "$_uuncfg_dir/state/doanduy_usb_reauth_nl"
    chmod 0600 "$_uuncfg_dir/state/doanduy_usb_reauth_nl"
    : > "$_uuncfg_dir/fallback_trace"
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_uuncfg_dir/fallback_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "$_mu_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_marker "$_uuncfg_dir/state/doanduy_usb_reauth_nl" "${_cbid}|1|${_uid_u}|${_utmp_dir}/sysdev/usb2-uncfg/authorized"
    rm -f "$_uuncfg_dir/state/doanduy_usb_reauth_nl"

    # fd-4 read error while authorized=1: delegate fd 3 to real cat, fail ONLY fd 4!
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-uncfg/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-uncfg/authorized"
    printf '%s|0|%s|%s\n' "$_cbid" "$_uid_u" "$_utmp_dir/sysdev/usb2-uncfg/authorized" > "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err"
    chmod 0600 "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err"
    cat > "$_uuncfg_dir/bin/cat" <<EOF_FD4CAT
#!/bin/sh
if [ "\${1:-}" = "/proc/self/fd/4" ]; then
    exit 1
fi
exec "$_real_cat" "\$@"
EOF_FD4CAT
    chmod +x "$_uuncfg_dir/bin/cat"
    : > "$_uuncfg_dir/fallback_trace"
    (
        PATH="$_uuncfg_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uuncfg_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_uuncfg_dir/fallback_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "$_mu_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-uncfg/authorized")" = "1" ]
    _assert_marker "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err" "${_cbid}|1|${_uid_u}|${_utmp_dir}/sysdev/usb2-uncfg/authorized"
    rm -f "$_uuncfg_dir/state/doanduy_usb_reauth_fd4err" "$_uuncfg_dir/bin/cat"

    _sub_stage="3c_sat_tries4"; # 3c) tries=4 worker killed by timeout AFTER writing authorized=0 MUST saturate marker at tries=5 (NOT delete it!),
    # and the next retry pass MUST restore authorized=1 and clear the saturated marker without any 1->0 toggle!
    _usat_dir="$fixture/usb_reauth_sat"
    mkdir -m 0700 -p "$_usat_dir" "$_usat_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-sat" "$_usat_dir/bin"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-sat/authorized"
    : > "$_utmp_dir/sysdev/usb2-sat/bConfigurationValue"
    _sat_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-sat/authorized")
    printf '%s|4|%s|%s\n' "$_cbid" "$_sat_id" "$_utmp_dir/sysdev/usb2-sat/authorized" > "$_usat_dir/state/doanduy_usb_reauth_sat"
    chmod 0600 "$_usat_dir/state/doanduy_usb_reauth_sat"
    _real_sleep=$(unset -f sleep 2>/dev/null || true; command -v sleep)
    cat > "$_usat_dir/bin/sleep" <<EOF_SATSLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-sat/authorized" >> "$_usat_dir/sat_trace"
exec "$_real_sleep" 30
EOF_SATSLP
    chmod +x "$_usat_dir/bin/sleep"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    grep -qx '0' "$_usat_dir/sat_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-sat/authorized")" = "0" ]
    _assert_marker "$_usat_dir/state/doanduy_usb_reauth_sat" "${_cbid}|5|${_sat_id}|${_utmp_dir}/sysdev/usb2-sat/authorized"
    # Saturated rescue pass restores authorized=1 (and retires marker cleanly without any extra 1->0->1 reset!)
    printf '1\n' > "$_utmp_dir/sysdev/usb2-sat/bConfigurationValue"
    : > "$_usat_dir/sat_trace"
    cat > "$_usat_dir/bin/sleep" <<EOF_SATRESC
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-sat/authorized" >> "$_usat_dir/sat_trace"
EOF_SATRESC
    chmod +x "$_usat_dir/bin/sleep"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ ! -s "$_usat_dir/sat_trace" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-sat/authorized")" = "1" ]
    _assert_absent "$_usat_dir/state/doanduy_usb_reauth_sat"

    _sub_stage="3d_fd5_inherit"; # 3d) Real fd 5 inheritance regression test: run the real retry worker whose PATH sleep spawns a setsid descendant
    # that escapes timeout's process group while inheriting fd 5 (.lock). While that descendant lives, a second retry pass
    # on a healthy authorized=1/cfg=1 device MUST leave the marker intact; once released, the next retry retires the marker!
    _udesc_dir="$fixture/usb_reauth_fd5"
    mkdir -m 0700 -p "$_udesc_dir" "$_udesc_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-fd5" "$_udesc_dir/bin"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-fd5/authorized"
    : > "$_utmp_dir/sysdev/usb2-fd5/bConfigurationValue"
    _fd5_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-fd5/authorized")
    printf '%s|4|%s|%s\n' "$_cbid" "$_fd5_id" "$_utmp_dir/sysdev/usb2-fd5/authorized" > "$_udesc_dir/state/doanduy_usb_reauth_fd5"
    chmod 0600 "$_udesc_dir/state/doanduy_usb_reauth_fd5"
    cat > "$_udesc_dir/bin/sleep" <<EOF_FD5SLP
#!/bin/sh
setsid sh -c '
    printf "%s\n" "\$\$" > "$_udesc_dir/desc.pid"
    _dw=0
    while [ "\$_dw" -lt 300 ] && [ ! -e "$_udesc_dir/release_desc" ]; do
        "$_real_sleep" 0.05 2>/dev/null || "$_real_sleep" 1
        _dw=\$((_dw + 1))
    done
' >/dev/null 2>&1 &
exec "$_real_sleep" 30
EOF_FD5SLP
    chmod +x "$_udesc_dir/bin/sleep"
    (
        PATH="$_udesc_dir/bin:$PATH"
        _sub_stage="3d_retry_while_locked"; WWAN_USB_REAUTH_DIR="$_udesc_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ -s "$_udesc_dir/desc.pid" ]
    _desc_pid=$(cat "$_udesc_dir/desc.pid")
    _sub_stage="3d_kill0_desc"; kill -0 "$_desc_pid" 2>/dev/null
    _assert_marker "$_udesc_dir/state/doanduy_usb_reauth_fd5" "${_cbid}|5|${_fd5_id}|${_utmp_dir}/sysdev/usb2-fd5/authorized"
    # Even if device now reads authorized=1 + bConfigurationValue=1, concurrent retry MUST NOT acquire .lock or delete marker while descendant holds inherited fd 5!
    printf '1\n' > "$_utmp_dir/sysdev/usb2-fd5/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-fd5/bConfigurationValue"
    _sub_stage="3d_retry_while_locked"; WWAN_USB_REAUTH_DIR="$_udesc_dir/state" _mbim_retry_pending_usb_reauth
    _assert_marker "$_udesc_dir/state/doanduy_usb_reauth_fd5" "${_cbid}|5|${_fd5_id}|${_utmp_dir}/sysdev/usb2-fd5/authorized"
    # Release descendant holding fd 5, poll until .lock is actually acquirable via a short-lived flock -x -n probe, then verify third retry retires marker!
    : > "$_udesc_dir/release_desc"
    _dw=0; _lock_free=0
    while [ "$_dw" -lt 60 ]; do
        if flock -x -n 9 2>/dev/null 9>>"$_udesc_dir/state/.lock"; then
            _lock_free=1; break
        fi
        command sleep 0.05 2>/dev/null || command sleep 1
        _dw=$((_dw + 1))
    done
    _sub_stage="3d_lock_free"; [ "$_lock_free" -eq 1 ]
    _sub_stage="3d_retry_while_locked"; WWAN_USB_REAUTH_DIR="$_udesc_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_udesc_dir/state/doanduy_usb_reauth_fd5"

    _sub_stage="3e_saturated"; # 3e) Saturated tries=5 with authorized=1 and empty bConfigurationValue MUST suppress ALL writes to authorized (proved via mtime write-detector with unsaturated positive control!)
    printf '1\n' > "$_utmp_dir/sysdev/usb2-sat/authorized"
    : > "$_utmp_dir/sysdev/usb2-sat/bConfigurationValue"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-sat/authorized"
    _m_base=$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-sat/authorized")
    # Positive control for write-detector: unsaturated tries=0 toggles 0->1 and MUST advance mtime!
    printf '%s|0|%s|%s\n' "$_cbid" "$_sat_id" "$_utmp_dir/sysdev/usb2-sat/authorized" > "$_usat_dir/state/doanduy_usb_reauth_posw"
    chmod 0600 "$_usat_dir/state/doanduy_usb_reauth_posw"
    cat > "$_usat_dir/bin/sleep" <<EOF_SATNOSLP
#!/bin/sh
:
EOF_SATNOSLP
    chmod +x "$_usat_dir/bin/sleep"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-sat/authorized")" != "$_m_base" ]
    rm -f "$_usat_dir/state/doanduy_usb_reauth_posw"
    # Now saturated tries=5: MUST leave mtime IDENTICAL to _m_base (zero writes to authorized!) and retire marker cleanly!
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-sat/authorized"
    printf '%s|5|%s|%s\n' "$_cbid" "$_sat_id" "$_utmp_dir/sysdev/usb2-sat/authorized" > "$_usat_dir/state/doanduy_usb_reauth_sat1"
    chmod 0600 "$_usat_dir/state/doanduy_usb_reauth_sat1"
    (
        PATH="$_usat_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_usat_dir/state" _mbim_retry_pending_usb_reauth
    )
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-sat/authorized")" = "$_m_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-sat/authorized")" = "1" ]
    _assert_absent "$_usat_dir/state/doanduy_usb_reauth_sat1"

    _sub_stage="4_real_timeout"; # 4) Real timeout -s KILL expiry test: PATH-shimmed cat traps TERM and spawns a TERM-ignoring exec sleep 30 child;
    # worker must return well before 30s (<15s) AND the spawned child must be SIGKILLed (checked explicitly without set -e exemption)!
    _utmo_dir="$fixture/usb_reauth_tmo"
    mkdir -m 0700 -p "$_utmo_dir" "$_utmo_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-tmo" "$_utmo_dir/bin"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-tmo/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-tmo/bConfigurationValue"
    _tmo_id=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-tmo/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_tmo_id" "$_utmp_dir/sysdev/usb2-tmo/authorized" > "$_utmo_dir/state/doanduy_usb_reauth_tmo"
    chmod 0600 "$_utmo_dir/state/doanduy_usb_reauth_tmo"
    _real_timeout=$(unset -f timeout 2>/dev/null || true; command -v timeout)
    cat > "$_utmo_dir/bin/timeout" <<EOF_TMOWRAP
#!/bin/sh
printf '%s %s\n' "\${1:-}" "\${2:-}" >> "$_utmo_dir/tmo_sig"
exec "$_real_timeout" "\$@"
EOF_TMOWRAP
    chmod +x "$_utmo_dir/bin/timeout"
    cat > "$_utmo_dir/bin/cat" <<EOF_TMOCAT
#!/bin/sh
trap '' TERM HUP INT
sh -c 'trap "" TERM HUP INT; exec sleep 30' &
printf '%s\n' "\$!" > "$_utmo_dir/child.pid"
wait
EOF_TMOCAT
    chmod +x "$_utmo_dir/bin/cat"
    : > "$_utmo_dir/tmo_sig"
    _tmo_t0=$(date +%s)
    (
        PATH="$_utmo_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_utmo_dir/state" _mbim_retry_pending_usb_reauth
    )
    _tmo_dt=$(( $(date +%s) - _tmo_t0 ))
    [ "$_tmo_dt" -lt 15 ]
    _sub_stage="4_tmo_sig"; grep -qx -- '-s KILL' "$_utmo_dir/tmo_sig"
    [ -s "$_utmo_dir/child.pid" ]
    _tmo_cpid=$(cat "$_utmo_dir/child.pid")
    _tmo_dead=0; _tmo_w=0
    while [ "$_tmo_w" -lt 20 ]; do
        if ! kill -0 "$_tmo_cpid" 2>/dev/null; then
            _tmo_dead=1; break
        fi
        _pst=$(sed 's/^.*)[[:space:]]*//' "/proc/$_tmo_cpid/stat" 2>/dev/null | awk '{print $1}' || true)
        if [ "$_pst" = "Z" ]; then
            _tmo_dead=1; break
        elif [ -z "$_pst" ] && ! kill -0 "$_tmo_cpid" 2>/dev/null; then
            _tmo_dead=1; break
        fi
        command sleep 0.05 2>/dev/null || command sleep 1
        _tmo_w=$((_tmo_w + 1))
    done
    _sub_stage="4_tmo_dead"; [ "$_tmo_dead" -eq 1 ]
    _assert_marker "$_utmo_dir/state/doanduy_usb_reauth_tmo" "${_cbid}|1|${_tmo_id}|${_utmp_dir}/sysdev/usb2-tmo/authorized"

    _sub_stage="5_readerr"; # Failed cat returning partial '1' + exit 1 must NOT delete marker (test via PATH shim since timeout sh -c spawns subshell)
    _uread_dir="$fixture/usb_reauth_readerr"
    mkdir -m 0700 -p "$_uread_dir" "$_uread_dir/state"
    mkdir -p "$_utmp_dir/sysdev/usb2-r/if0" "$_uread_dir/bin"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-r/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    _rid=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-r/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_rid" "$_utmp_dir/sysdev/usb2-r/authorized" > "$_uread_dir/state/doanduy_usb_reauth_rerr"
    chmod 0600 "$_uread_dir/state/doanduy_usb_reauth_rerr"
    printf '#!/bin/sh\nprintf "1\\n"\nexit 1\n' > "$_uread_dir/bin/cat"
    chmod +x "$_uread_dir/bin/cat"
    (
        PATH="$_uread_dir/bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state" _mbim_retry_pending_usb_reauth
    )
    _assert_marker "$_uread_dir/state/doanduy_usb_reauth_rerr" "${_cbid}|1|${_rid}|${_utmp_dir}/sysdev/usb2-r/authorized"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "0" ]

    # Inode mismatch (dev:ino changed) must clear stale marker without touching the replacement file
    _id_old="99999:99999"
    printf '%s|0|%s|%s\n' "$_cbid" "$_id_old" "$_utmp_dir/sysdev/usb2-r/authorized" > "$_uread_dir/state/doanduy_usb_reauth_rerr"
    chmod 0600 "$_uread_dir/state/doanduy_usb_reauth_rerr"
    WWAN_USB_REAUTH_DIR="$_uread_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_rerr"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "0" ]

    # Legacy 3-field marker (empty dev:ino) must be deleted WITHOUT reauthorizing authorized=0!
    printf '%s|0|%s\n' "$_cbid" "$_utmp_dir/sysdev/usb2-r/authorized" > "$_uread_dir/state/doanduy_usb_reauth_legacy"
    chmod 0600 "$_uread_dir/state/doanduy_usb_reauth_legacy"
    WWAN_USB_REAUTH_DIR="$_uread_dir/state" _mbim_retry_pending_usb_reauth
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_legacy"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "0" ]

    # USB_AUTH_ID mismatch OR empty USB_AUTH_ID in usb_soft_reset_ctrl must fail closed even when IFNAME has a matching live sysfs endpoint;
    # positive control differing ONLY in USB_AUTH_ID must actually toggle 1 -> 0 (observed during sleep 1) -> 1!
    mkdir -p "$_utmp_dir/sysclass/net/wwan_r" "$_uread_dir/pos_bin"
    ln -s "$_utmp_dir/sysdev/usb2-r/if0" "$_utmp_dir/sysclass/net/wwan_r/device"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    cat > "$_uread_dir/pos_bin/sleep" <<EOF_POSSLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-r/authorized" >> "$_uread_dir/pos_trace"
EOF_POSSLP
    chmod +x "$_uread_dir/pos_bin/sleep"
    TZ=UTC0 touch -t 202001010000.00 "$_utmp_dir/sysdev/usb2-r/authorized"
    _mr_base=$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")
    : > "$_uread_dir/pos_trace"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID="88888:88888"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        ! usb_soft_reset_ctrl
    )
    [ ! -s "$_uread_dir/pos_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")" = "$_mr_base" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID=""
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        ! usb_soft_reset_ctrl
    )
    [ ! -s "$_uread_dir/pos_trace" ]
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")" = "$_mr_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID="$_rid"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        usb_soft_reset_ctrl
    )
    grep -qx '0' "$_uread_dir/pos_trace"
    [ "$(stat -c '%Y' "$_utmp_dir/sysdev/usb2-r/authorized")" != "$_mr_base" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    # Direct reset leaving bConfigurationValue empty after write MUST complete 0->1 toggle, fail, leave authorized=1, AND retain marker!
    : > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    : > "$_uread_dir/empty_cfg_trace"
    cat > "$_uread_dir/pos_bin/sleep" <<EOF_EMPSLP
#!/bin/sh
cat "$_utmp_dir/sysdev/usb2-r/authorized" >> "$_uread_dir/empty_cfg_trace"
EOF_EMPSLP
    chmod +x "$_uread_dir/pos_bin/sleep"
    (
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="$_uread_dir/state"
        IFNAME="wwan_r"
        USB_AUTH_ID="$_rid"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        ! usb_soft_reset_ctrl
    )
    grep -qx '0' "$_uread_dir/empty_cfg_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_marker "$_uread_dir/state/doanduy_usb_reauth_usb2-r" "${_cbid}|0|${_rid}|${_utmp_dir}/sysdev/usb2-r/authorized"
    rm -f "$_uread_dir/state/doanduy_usb_reauth_usb2-r"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-r/bConfigurationValue"
    # Relative WWAN_USB_REAUTH_DIR must create marker in expected absolute state dir and clean it up across cd -P "$udev"!
    : > "$_uread_dir/rel_trace"
    cat > "$_uread_dir/pos_bin/sleep" <<EOF_RELSLP
#!/bin/sh
_rm="$_uread_dir/state/doanduy_usb_reauth_usb2-r"
if [ ! -L "\$_rm" ] && [ -f "\$_rm" ] && printf '%s\n' "${_cbid}|0|${_rid}|${_utmp_dir}/sysdev/usb2-r/authorized" | cmp - "\$_rm" >/dev/null 2>&1; then
    cat "$_utmp_dir/sysdev/usb2-r/authorized" >> "$_uread_dir/rel_trace"
fi
EOF_RELSLP
    chmod +x "$_uread_dir/pos_bin/sleep"
    (
        cd "$_uread_dir"
        PATH="$_uread_dir/pos_bin:$PATH"
        WWAN_USB_REAUTH_DIR="state"
        IFNAME="wwan_r"
        USB_AUTH_ID="$_rid"
        find_usb_root_for_netdev() { printf '%s\n' "$_utmp_dir/sysdev/usb2-r"; }
        usb_soft_reset_ctrl
    )
    grep -qx '0' "$_uread_dir/rel_trace"
    [ "$(cat "$_utmp_dir/sysdev/usb2-r/authorized")" = "1" ]
    _assert_absent "$_uread_dir/state/doanduy_usb_reauth_usb2-r"

    _id1=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-1/authorized")
    _id2=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-2/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_id1" "$_utmp_dir/sysdev/usb2-1/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-1"
    printf 'stale-boot-id|0|%s|%s\n' "$_id2" "$_utmp_dir/sysdev/usb2-2/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-2"
    printf '%s|0|%s|%s\n' "$_cbid" "$_id2" "$_utmp_dir/sysdev/usb2-3/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-3"
    # Symlinked parent directory escaping /sys/devices/ must be rejected without modifying outside target
    _idout=$(stat -c '%d:%i' "$_uout_dir/authorized")
    printf '%s|0|%s|%s\n' "$_cbid" "$_idout" "$_utmp_dir/sysdev/usb2-4/linkdir/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-4"
    # Transiently absent path must increment retry counter and preserve marker (<5)
    printf '%s|0|11111:22222|%s\n' "$_cbid" "$_utmp_dir/sysdev/usb2-absent/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"
    # Transiently absent path at retry=4 must clear marker on 5th attempt
    printf '%s|4|11111:22222|%s\n' "$_cbid" "$_utmp_dir/sysdev/usb2-absent2/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent2"
    chmod 0600 "$_utmp_dir"/reauth_state/doanduy_usb_reauth_*
    _mbim_retry_pending_usb_reauth
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "1" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-1"
    [ "$(cat "$_utmp_dir/sysdev/usb2-2/authorized")" = "0" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-2"
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-3"
    [ "$(cat "$_uout_dir/authorized")" = "0" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_2-4"
    _assert_marker "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent" "${_cbid}|1|11111:22222|${_utmp_dir}/sysdev/usb2-absent/authorized"
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent2"
    # Now make usb2-absent appear with authorized=0 and active bConfigurationValue=1 and matching dev:ino and verify recovery completes
    mkdir -p "$_utmp_dir/sysdev/usb2-absent"
    printf '0\n' > "$_utmp_dir/sysdev/usb2-absent/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-absent/bConfigurationValue"
    _idabs=$(stat -c '%d:%i' "$_utmp_dir/sysdev/usb2-absent/authorized")
    printf '%s|1|%s|%s\n' "$_cbid" "$_idabs" "$_utmp_dir/sysdev/usb2-absent/authorized" > "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"
    chmod 0600 "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"
    _mbim_retry_pending_usb_reauth
    [ "$(cat "$_utmp_dir/sysdev/usb2-absent/authorized")" = "1" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_absent"

    _sub_stage="6_sigterm"; # SIGTERM survival test on usb_soft_reset_ctrl: hold the inter-write sleep at a deterministic barrier while authorized=0,
    # include an unshielded witness in the SAME process group to prove kill -TERM -$_up actually delivered SIGTERM to the pgrp
    # BEFORE releasing the barrier, then verify shielded subshell restores 1 + clears marker AND wrapper exits 143!
    unset -f sleep
    printf '1\n' > "$_utmp_dir/sysdev/usb2-1/authorized"
    printf '1\n' > "$_utmp_dir/sysdev/usb2-1/bConfigurationValue"
    mkdir -p "$_utmp_dir/sig_bin"
    cat > "$_utmp_dir/sig_bin/sleep" <<EOF_SIGSLP
#!/bin/sh
if [ "\${1:-}" = "1" ]; then
    sed 's/^.*)[[:space:]]*//' /proc/\$\$/stat 2>/dev/null | awk '{print \$3}' > "$_utmp_dir/worker_pgid"
    : > "$_utmp_dir/in_sleep"
    while [ ! -e "$_utmp_dir/release_sleep" ]; do
        "$_real_sleep" 0.05 2>/dev/null || "$_real_sleep" 1
    done
fi
EOF_SIGSLP
    chmod +x "$_utmp_dir/sig_bin/sleep"
    cat > "$_utmp_dir/run_sigterm.sh" <<'EOF_USBSIG'
#!/bin/sh
_ut="$1"; WWAN_USB_REAUTH_DIR="$2"; script="$3"; _rs="$4"
logger() { :; }
(
    trap ': > "$_ut/witness_got_term"; exit 0' TERM
    : > "$_ut/witness_ready"
    _ww=0
    while [ "$_ww" -lt 200 ] && [ ! -e "$_ut/witness_got_term" ]; do
        "$_rs" 0.05 2>/dev/null || "$_rs" 1
        _ww=$((_ww + 1))
    done
) &
eval "$(awk '
    /^_mbim_boot_id\(\)/,/^}/ { print }
    /^_usb_reauth_dir_trusted\(\)/,/^}/ { print }
    /^usb_soft_reset_ctrl\(\)/,/^}/ { print }
' "$script" | sed "s|/sys/devices/|$_ut/sysdev/|g; s|/sys/class/|$_ut/sysclass/|g")"
trap 'exit 143' TERM
PATH="$_ut/sig_bin:$PATH"
IFNAME="wwan0"
USB_AUTH_ID=$(stat -c '%d:%i' "$_ut/sysdev/usb2-1/authorized")
find_usb_root_for_netdev() { printf '%s\n' "$_ut/sysdev/usb2-1"; }
usb_soft_reset_ctrl
EOF_USBSIG
    chmod +x "$_utmp_dir/run_sigterm.sh"
    setsid sh "$_utmp_dir/run_sigterm.sh" "$_utmp_dir" "$_utmp_dir/reauth_state" "luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh" "$_real_sleep" &
    _up=$!
    _t0=0
    while [ "$_t0" -lt 60 ] && { [ ! -e "$_utmp_dir/in_sleep" ] || [ ! -e "$_utmp_dir/witness_ready" ]; }; do
        command sleep 0.05 2>/dev/null || command sleep 1
        _t0=$((_t0 + 1))
    done
    # Separate statements so set -e ALWAYS aborts if either barrier file is missing!
    [ -e "$_utmp_dir/in_sleep" ]
    [ -e "$_utmp_dir/witness_ready" ]
    [ -s "$_utmp_dir/worker_pgid" ]
    _wpgid=$(cat "$_utmp_dir/worker_pgid" | tr -cd '0-9')
    [ -n "$_wpgid" ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "0" ]
    # Deliver SIGTERM to BOTH the outer wrapper process group (-$_up) AND timeout's worker process group (-$_wpgid) WHILE held at the barrier!
    kill -TERM -"$_up"
    kill -TERM -"$_wpgid"
    _t0=0
    while [ "$_t0" -lt 40 ] && [ ! -e "$_utmp_dir/witness_got_term" ]; do
        command sleep 0.05 2>/dev/null || command sleep 1
        _t0=$((_t0 + 1))
    done
    [ -e "$_utmp_dir/witness_got_term" ]
    command sleep 0.15 2>/dev/null || command sleep 1
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "0" ]
    _assert_marker "$_utmp_dir/reauth_state/doanduy_usb_reauth_usb2-1" "${_cbid}|0|${_id1}|${_utmp_dir}/sysdev/usb2-1/authorized"
    # Release barrier and verify shielded worker inside timeout finishes restoring 1, removes marker, and outer wrapper exits 143
    : > "$_utmp_dir/release_sleep"
    _sig_rc=0
    wait "$_up" || _sig_rc=$?
    [ "$_sig_rc" -eq 143 ]
    [ "$(cat "$_utmp_dir/sysdev/usb2-1/authorized")" = "1" ]
    _assert_absent "$_utmp_dir/reauth_state/doanduy_usb_reauth_usb2-1"
    _sub_stage="7_overlayfs"; # Regression (real OpenWrt overlayfs '/'=0:777 + non-canonical path rejection in _usb_reauth_dir_trusted)
    _ov_dir=$(mktemp -d)
    mkdir -p -m 0755 "$_ov_dir/run"
    mkdir -p -m 0700 "$_ov_dir/run/doanduy_usb_reauth"
    _ov_stat() {
        _ov_p="${3:-}"
        if [ "$_ov_p" = "/" ]; then echo "0:777"
        elif [ "$_ov_p" = "$_ov_dir/run/doanduy_usb_reauth" ]; then echo "0:700"
        elif [ "$_ov_p" = "$_ov_dir/run" ]; then echo "0:755"
        else echo "0:1777"; fi
    }
    (
        stat() { _ov_stat "$@"; }
        _usb_reauth_dir_trusted "$_ov_dir/run/doanduy_usb_reauth" 0 2
        ! _usb_reauth_dir_trusted "$_ov_dir/run/doanduy_usb_reauth/" 0 2
        ! _usb_reauth_dir_trusted "${_ov_dir}//run/doanduy_usb_reauth" 0 2
        ! _usb_reauth_dir_trusted "$_ov_dir/run/.." 0 2
        # Verify non-root owner on '/' with 777 is strictly rejected!
        _ov_stat_bad() { [ "${3:-}" = "/" ] && echo "1001:777" || _ov_stat "$@"; }
        stat() { _ov_stat_bad "$@"; }
        ! _usb_reauth_dir_trusted "$_ov_dir/run/doanduy_usb_reauth" 0 2
    )
    rm -rf "$_ov_dir"
)

printf 'MBIM checks passed. Startup caps failure, disconnect/USB/baseband recovery, fe80:: filter, FIFO timeout, stale-IP reconcile, pin2 tolerance, subscriber retry and delayed IP.\n'
