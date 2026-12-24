#!/bin/sh
# Exercise the production shell functions against synthetic SIM responses.
set -eu
cd "$(dirname "$0")/.."
dialer=luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
td=$(mktemp -d)
trap 'rm -rf "$td"' EXIT
sed -n '/^strip_at_urcs()/,/^}/p; /^smart_mccmnc_default_apn()/,/^}/p; /^smart_apn_resolve()/,/^}/p' "$dialer" |
    sed 's|/etc/config/doanduy_apn_cache.dat|$td/cache|g' > "$td/functions"
. "$td/functions"
logger() { :; }
safe_at_once() {
    echo "$2" >> "$td/calls"
    printf '%b\n' "$response" | strip_at_urcs "$2"
    return "$status"
}
AT_PORT=/dev/null
MODEM_ICCID=''
failures=0
check() {
    label=$1 response=$2 status=$3 expected=$4 apn=$5
    : > "$td/calls"
    smart_apn_resolve
    if [ "$apn" != "$expected" ] || [ "$(cat "$td/calls")" != "$6" ]; then
        echo "FAIL $label: expected $expected, got $apn (also check AT calls)" >&2
        failures=$((failures + 1))
        return 0
    fi
    echo "PASS $label"
}
# label, simulated modem response, exit status, desired APN, initial APN, expected command
check clean 'AT+CIMI\r\n452010000000000\r\nOK' 0 m-wap v-internet AT+CIMI
check prefix '+CIMI: 45202000000000' 0 m3-world v-internet AT+CIMI
check operator '+COPS: 0,2,"45204",7\r\n452010000000000' 0 m-wap v-internet AT+CIMI
check clock '+CCLK: "26/12/24,18:20:00+28"\r\n452010000000000' 0 m-wap v-internet AT+CIMI
check short '45202' 0 v-internet v-internet AT+CIMI
check repeated '452010000000000\n452010000000000' 0 m-wap v-internet AT+CIMI
check cms '452010000000000\r\n+CMS ERROR: 30' 0 v-internet v-internet AT+CIMI
check conflict '452010000000000\n452020000000000' 0 v-internet v-internet AT+CIMI
check error '452010000000000\r\nERROR' 0 v-internet v-internet AT+CIMI
check cme '452020000000000\r\n+CME ERROR: 10' 0 v-internet v-internet AT+CIMI
check busy '452010000000000' 75 v-internet v-internet AT+CIMI
check timeout '452020000000000' 124 v-internet v-internet AT+CIMI
check manual '' 0 private private ''
MODEM_ICCID=8900000000000000001
printf '%s|m-wap|3\n' "$MODEM_ICCID" > "$td/cache"
check cached '' 0 m-wap v-internet ''
[ "$failures" -eq 0 ]

# Exercise the real SIM wait loop without hardware, sleeping or calling netifd.
sed -n '/^wait_for_sim_if_missing()/,/^}/p' "$dialer" |
    sed 's|/sys/class/net/|$td/|g' > "$td/wait"
. "$td/wait"
MODE=cm_qmi IFNAME=mock interface=mock STOP_REQ=0 DOANDUY_DIALER_SKIP_PARK=1
WWAN_RUN_DIR=$td DIALING_FLAG=$td/flag
mkdir "$td/mock"
sleep() { :; }
dd_phase_set() { :; }
sync_sim_status() { :; }
write_modem_meta() { :; }
proto_init_update() { :; }
proto_send_update() { :; }
mono_uptime_s() { echo 100; }
probe_cpin_cmee() {
    echo x >> "$td/probes"
    if [ "$(wc -l < "$td/probes")" -le 2 ]; then echo absent; else echo '+CPIN: READY'; fi
}
is_cpin_no_sim() { [ "$1" = absent ]; }
pre_dial_prepare() { :; }
swap() {
    : > "$td/probes"
    : > "$td/calls"
    configured_apn=$1 apn=$2 MODEM_ICCID=8900000000000000001
    response=$5 status=0
    wait_for_sim_if_missing
    echo "swap $1: got $apn, expected $3"
    [ "$apn" = "$3" ] && [ -z "$MODEM_ICCID" ] && [ "$(cat "$td/calls")" = "$4" ] || exit 1
}
swap v-internet m-wap m3-world AT+CIMI 452020000000000
swap v-internet m-wap v-internet AT+CIMI 452040000000000
swap private private private '' 452020000000000

# Capture the restart arguments without executing the dialer or touching live interfaces.
sed -n '/^reexec_on_vanish()/,/^}/p' "$dialer" |
    sed -n 's|^    exec /usr/bin/duydoan5g_dialer.sh |set -- |p' > "$td/restart"
[ -s "$td/restart" ]
restart() {
    configured_apn=$1 apn=m-wap
    pdptype=ipv4 mtu=1460 metric=1 auth=0 user_pdp_index=1 force_apn=0 user_device='' wwan_proto=auto
    . "$td/restart"
    [ "$2" = "$configured_apn" ]
    echo "PASS restart $configured_apn"
}
restart v-internet
restart private
