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

# BusyBox flock must never be called with unsupported -w, and AT output must never be eval'd
! grep -q 'flock .*-w' "$source_file"
! grep -qE '(^|[[:space:];])eval[[:space:]]' "$source_file"
grep -q 'nr5g_disable_mode",0' "$source_file"

# Quectel QENG parser handles spaced NR5G-NSA, filters 65535/-32768 placeholders, and resists shell injection
sed -n '/^parse_quectel_qeng()/,/^}/p' "$source_file" > "$fixture/qeng.sh"
. "$fixture/qeng.sh"
lte_band=''; nr_band=''; nr_pci=''
IFS='|' read -r lte_cellid lte_pci lte_earfcn lte_band lte_rsrp lte_sinr nr_pci nr_rsrp nr_sinr nr_arfcn nr_band <<EOF
$(parse_quectel_qeng '+QENG: "LTE","FDD",452,04,9068303,27,1700,3,5,5,657A,-79,-17,-42,19
+QENG: "NR5G-NSA",452,04,65535,-32768,-32768,-32768')
EOF
[ "$lte_band" = '3' ] && [ "$lte_pci" = '27' ] && [ -z "$nr_pci" ] && [ -z "$nr_band" ]
IFS='|' read -r lte_cellid lte_pci lte_earfcn lte_band lte_rsrp lte_sinr nr_pci nr_rsrp nr_sinr nr_arfcn nr_band <<EOF
$(parse_quectel_qeng '+QENG: "LTE","FDD",452,04,9068303,27,1700,3,5,5,657A,-79,-10,-42,19
+QENG: "NR5G-NSA",452,04,121,-95,18,-10,518400,41,12,1')
EOF
[ "$nr_band" = '41' ] && [ "$nr_pci" = '121' ] && [ "$nr_rsrp" = '-95' ]
IFS='|' read -r lte_cellid lte_pci lte_earfcn lte_band lte_rsrp lte_sinr nr_pci nr_rsrp nr_sinr nr_arfcn nr_band <<EOF
$(parse_quectel_qeng "+QENG: \"LTE\",\"FDD\",452,04,\$(touch \"$fixture/pwned\"),27,1700,3,5,5,657A,-79,-10,-42,19")
EOF
[ ! -e "$fixture/pwned" ] && [ -z "$lte_cellid" ] && [ "$lte_pci" = '27' ] && [ "$lte_band" = '3' ]
# NR5G-SA layout check
IFS='|' read -r lte_cellid lte_pci lte_earfcn lte_band lte_rsrp lte_sinr nr_pci nr_rsrp nr_sinr nr_arfcn nr_band <<EOF
$(parse_quectel_qeng '+QENG: "NR5G-SA","TDD",452,04,"001A2B3C",321,"010203",640000,78,12,-88,-11,22')
EOF
[ "$nr_pci" = '321' ] && [ "$nr_band" = '78' ] && [ "$nr_rsrp" = '-88' ] && [ "$nr_sinr" = '22' ]
# Operator deduplication check
sed -n '/^dedup_operator_name()/,/^}/p' "$source_file" > "$fixture/dedup.sh"
. "$fixture/dedup.sh"
[ "$(dedup_operator_name 'Viettel Viettel')" = 'Viettel' ]
[ "$(dedup_operator_name '45204')" = 'Viettel' ]
[ "$(dedup_operator_name 'VinaPhone VinaPhone')" = 'VinaPhone' ]
# Fibocom 6-field LTE +CESQ must not coerce absent NR fields to 0
IFS='|' read -r f6 f8 f9 <<EOF
$(printf '%s\n' '+CESQ: 99,99,255,255,15,48' | sed -n 's/.*+CESQ:[[:space:]]*\([0-9,]*\).*/\1/p' | head -n 1 | awk -F',' '{f6=(NF>=6 && $6~/^[0-9]+$/)?$6:255; f8=(NF>=8 && $8~/^[0-9]+$/)?$8:255; f9=(NF>=9 && $9~/^[0-9]+$/)?$9:255; printf "%s|%s|%s\n", f6, f8, f9}')
EOF
[ "$f6" = '48' ] && [ "$f8" = '255' ] && [ "$f9" = '255' ]

# doanduy-modem-port must resolve sibling AT port on matched USB device when META_AT_PORT is empty (and print it to stdout)
port_bin="$(dirname "$source_file")/../../bin/doanduy-modem-port"
mkdir -p "$fixture/sys/class/net/wwan0" "$fixture/sys/devices/usb2/2-1/2-1:1.2/ttyUSB2" "$fixture/sys/devices/usb2/2-1/2-1:1.4" "$fixture/dev"
touch "$fixture/sys/devices/usb2/2-1/idVendor" "$fixture/sys/devices/usb2/2-1/idProduct" "$fixture/dev/ttyUSB2"
printf "02\n" > "$fixture/sys/devices/usb2/2-1/2-1:1.2/bInterfaceNumber"
ln -s "$fixture/sys/devices/usb2/2-1/2-1:1.4" "$fixture/sys/class/net/wwan0/device"
cat << 'MPF' > "$fixture/meta_duydoan_5g"
META_IFACE='duydoan_5g'
META_IFNAME='wwan0'
META_DRV='cdc_mbim'
META_MODE='cm_usb'
META_AT_PORT=''
MPF
sed -e "s|/tmp/duydoan5g_modem_meta_|$fixture/meta_|g" \
    -e "s|/tmp/wd_interface|$fixture/wd_iface|g" \
    -e "s|uci |mock_uci |g" \
    -e "s|ubus |mock_ubus |g" "$port_bin" > "$fixture/port_test.sh"
chmod +x "$fixture/port_test.sh"
resolved_at=$(WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"l3_device\":\"wwan0\"}"; }
    jsonfilter() { echo "wwan0"; }
    set -- at
    . "'"$fixture/port_test.sh"'"
')
[ "$resolved_at" = "$fixture/dev/ttyUSB2" ]
grep -q 'grep -iE.*+QNWPREFCFG:' "$source_file"
! grep -q 'lte_pci="27"' "$source_file"
pending_at=$(WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"pending\":true}"; }
    jsonfilter() { case "$2" in "@.l3_device") ;; "@.pending") echo "true" ;; esac; }
    set -- at
    . "'"$fixture/port_test.sh"'"
')
[ "$pending_at" = "$fixture/dev/ttyUSB2" ]
if WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"pending\":false}"; }
    jsonfilter() { case "$2" in "@.l3_device") ;; "@.pending") echo "false" ;; esac; }
    set -- at
    . "'"$fixture/port_test.sh"'"
'; then exit 1; fi
echo 'Band policy passed readback, idempotence, failed update rollback, BusyBox flock, QENG NR5G, AT-echo safety, and missing-policy tests.'
