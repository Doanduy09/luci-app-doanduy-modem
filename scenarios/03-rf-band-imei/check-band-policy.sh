#!/bin/sh
set -eu
source_file=${1:-luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status}
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
sed -n '/^read_quectel_band_mask()/,/^get_active_modem_port()/p' "$source_file" |
    sed '$d;s|/var/lock/modem_at.lock|$fixture/lock|' > "$fixture/policy.sh"
. "$fixture/policy.sh"
flock() { :; }

send_at_direct() {
    case "$2" in
        'AT+QNWPREFCFG="policy_band"')
            [ ! -f "$fixture/empty" ] || return 0
            printf '%s\n' '+QNWPREFCFG: "lte_band",7:3:1' '+QNWPREFCFG: "nr5g_band",78:41' '+QNWPREFCFG: "nsa_nr5g_band",78:41'
            return 0 ;;
    esac
    local cmd="$2" key value
    key=${cmd#*\"}; key=${key%%\"*}
    case "$cmd" in
        *,*)
            value=${cmd##*,}
            echo "$key=$value" >> "$fixture/writes"
            if [ "$key:$value" = nr5g_band:41:78 ] && [ -f "$fixture/reject" ]; then
                printf 'ERROR\r\n'; return 0
            fi
            printf '%s' "$value" > "$fixture/$key"
            printf 'OK\r\n' ;;
        *) printf '+QNWPREFCFG: "%s",%s\r\nOK\r\n' "$key" "$(cat "$fixture/$key")" ;;
    esac
}

seed() {
    printf '%s' 3 > "$fixture/lte_band"
    printf '%s' 78 > "$fixture/nr5g_band"
    printf '%s' 78 > "$fixture/nsa_nr5g_band"
    printf '%s' LTE > "$fixture/mode_pref"
    : > "$fixture/writes"
}

seed
restore_quectel_policy /dev/test
[ "$(cat "$fixture/lte_band")" = 1:3:7 ]
[ "$(cat "$fixture/nr5g_band")" = 41:78 ]
[ "$(cat "$fixture/mode_pref")" = AUTO ]
: > "$fixture/writes"
restore_quectel_policy /dev/test
[ ! -s "$fixture/writes" ]

seed
touch "$fixture/reject"
if restore_quectel_policy /dev/test; then exit 1; fi
[ "$(cat "$fixture/lte_band")" = 3 ]
[ "$(cat "$fixture/mode_pref")" = LTE ]
grep -q '^lte_band=3$' "$fixture/writes"

seed
touch "$fixture/empty"
if restore_quectel_policy /dev/test; then exit 1; fi
[ ! -s "$fixture/writes" ]
echo 'Band policy passed readback, idempotence, failed update rollback and missing-policy tests.'
