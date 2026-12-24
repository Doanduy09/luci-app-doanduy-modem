#!/bin/sh
# Run from the repository root. --baseline reproduces r222 before the fix.
set -eu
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
baseline=0
[ "${1:-}" != --baseline ] || baseline=1
check() {
    label=$1 response=$2 status=$3 expected=$4 apn=$6
    [ "$baseline" = 0 ] || expected=$5
    : > "$td/calls"
    smart_apn_resolve
    if [ "$apn" != "$expected" ] || [ "$(cat "$td/calls")" != "$7" ]; then
        echo "FAIL $label: expected $expected, got $apn (also check AT calls)" >&2
        failures=$((failures + 1))
        return 0
    fi
    echo "PASS $label"
}
# label, simulated modem response, exit status, desired APN, r222 APN, initial APN, expected command
check clean 'AT+CIMI\r\n452010000000000\r\nOK' 0 m-wap m-wap v-internet AT+CIMI
check prefix '+CIMI: 45202000000000' 0 m3-world m3-world v-internet AT+CIMI
check operator '+COPS: 0,2,"45204",7\r\n452010000000000' 0 m-wap v-internet v-internet AT+CIMI
check clock '+CCLK: "26/12/24,18:20:00+28"\r\n452010000000000' 0 m-wap v-internet v-internet AT+CIMI
check short '45202' 0 v-internet m3-world v-internet AT+CIMI
check repeated '452010000000000\n452010000000000' 0 m-wap m-wap v-internet AT+CIMI
check cms '452010000000000\r\n+CMS ERROR: 30' 0 v-internet m-wap v-internet AT+CIMI
check conflict '452010000000000\n452020000000000' 0 v-internet m-wap v-internet AT+CIMI
check error '452010000000000\r\nERROR' 0 v-internet m-wap v-internet AT+CIMI
check cme '452020000000000\r\n+CME ERROR: 10' 0 v-internet m3-world v-internet AT+CIMI
check busy '452010000000000' 75 v-internet m-wap v-internet AT+CIMI
check timeout '452020000000000' 124 v-internet m3-world v-internet AT+CIMI
check manual '' 0 private private private ''
MODEM_ICCID=8900000000000000001
printf '%s|m-wap|3\n' "$MODEM_ICCID" > "$td/cache"
check cached '' 0 m-wap m-wap v-internet ''
[ "$failures" -eq 0 ]
