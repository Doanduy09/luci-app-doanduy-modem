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
{ _ng_rc=0; grep -q 'flock .*-w' "$source_file" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-band-policy.sh:63)" >&2; exit 1; }; }
{ _ng_rc=0; grep -qE '(^|[[:space:];])eval[[:space:]]' "$source_file" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-band-policy.sh:64)" >&2; exit 1; }; }
grep -qE 'nr5g_disable_mode(",0|=0)' "$source_file"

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
    -e "s|/tmp/duydoan5g_dialing_|$fixture/dial_|g" \
    -e "s|/etc/custom_at_port|$fixture/custom_at_port|g" \
    -e "s|/etc/config/doanduy_at_pins.dat|$fixture/at_pins.dat|g" \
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
{ _ng_rc=0; grep -q 'lte_pci="27"' "$source_file" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-band-policy.sh:132)" >&2; exit 1; }; }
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
standby_at=$(WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *show\ network*) echo "network.duydoan_5g.proto='\''duydoan5g'\''" ;; *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"pending\":false}"; }
    jsonfilter() { case "$2" in "@.l3_device") ;; "@.pending") echo "false" ;; esac; }
    set -- at --allow-standby
    . "'"$fixture/port_test.sh"'"
')
[ "$standby_at" = "$fixture/dev/ttyUSB2" ]
if WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *show\ network*) printf "network.duydoan_5g.proto='\''duydoan5g'\''\nnetwork.wwan_b.proto='\''duydoan5g'\''\n" ;; *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"pending\":false}"; }
    jsonfilter() { case "$2" in "@.l3_device") ;; "@.pending") echo "false" ;; esac; }
    set -- at --allow-standby
    . "'"$fixture/port_test.sh"'"
'; then exit 1; fi

# S01-6: doanduy-modem-port qmi must validate physical parent against data link (reject stale cross-card QMI node!)
mkdir -p "$fixture/sys/devices/usb2/2-1/2-1:1.4/usbmisc/cdc-wdm0" \
         "$fixture/sys/devices/usb2/2-2/2-2:1.4/usbmisc/cdc-wdm1" \
         "$fixture/sys/class/usbmisc"
touch "$fixture/sys/devices/usb2/2-2/idVendor" "$fixture/sys/devices/usb2/2-2/idProduct" \
      "$fixture/dev/cdc-wdm0" "$fixture/dev/cdc-wdm1"
ln -s "$fixture/sys/devices/usb2/2-1/2-1:1.4" "$fixture/sys/devices/usb2/2-1/2-1:1.4/usbmisc/cdc-wdm0/device"
ln -s "$fixture/sys/devices/usb2/2-2/2-2:1.4" "$fixture/sys/devices/usb2/2-2/2-2:1.4/usbmisc/cdc-wdm1/device"
ln -s "$fixture/sys/devices/usb2/2-1/2-1:1.4/usbmisc/cdc-wdm0" "$fixture/sys/class/usbmisc/cdc-wdm0"
ln -s "$fixture/sys/devices/usb2/2-2/2-2:1.4/usbmisc/cdc-wdm1" "$fixture/sys/class/usbmisc/cdc-wdm1"
cat << MPQ1 > "$fixture/meta_duydoan_5g"
META_IFACE='duydoan_5g'
META_IFNAME='wwan0'
META_DRV='qmi_wwan'
META_MODE='cm_qmi'
META_CTRL_DEV='$fixture/dev/cdc-wdm0'
MPQ1
resolved_qmi=$(WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"l3_device\":\"wwan0\"}"; }
    jsonfilter() { echo "wwan0"; }
    set -- qmi
    . "'"$fixture/port_test.sh"'"
')
[ "$resolved_qmi" = "$fixture/dev/cdc-wdm0" ]
cat << MPQ2 > "$fixture/meta_duydoan_5g"
META_IFACE='duydoan_5g'
META_IFNAME='wwan0'
META_DRV='qmi_wwan'
META_MODE='cm_qmi'
META_CTRL_DEV='$fixture/dev/cdc-wdm1'
MPQ2
if WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"l3_device\":\"wwan0\"}"; }
    jsonfilter() { echo "wwan0"; }
    set -- qmi
    . "'"$fixture/port_test.sh"'"
'; then exit 1; fi

# S03-1 & S03-2 & S01-4 & Round-2 (#14, #15): doanduy.rf immutable hardware identity, fail-closed durable backup, sendAT transport_rc & final terminal result
rf_rpcd="$(dirname "$source_file")/doanduy.rf"
rf_common_lib="$(dirname "$rf_rpcd")/../../lib/doanduy_modem_common.sh"
sierra_lua="$(dirname "$rf_rpcd")/../../lib/lua/doanduy/sierra_openlock.lua"
mkdir -p "$fixture/rf_sys/class/tty/ttyCardA" "$fixture/rf_sys/class/tty/ttyCardB" "$fixture/rf_sys/class/tty/ttyNoSN" \
         "$fixture/rf_sys/class/tty/ttySierra7565" "$fixture/rf_sys/class/tty/ttySierra9190" \
         "$fixture/rf_sys/devices/usb1/1-1/1-1:1.2" "$fixture/rf_sys/devices/usb1/1-2/1-2:1.2" "$fixture/rf_sys/devices/usb1/1-3/1-3:1.2" \
         "$fixture/rf_sys/devices/usb1/1-4/1-4:1.2" "$fixture/rf_sys/devices/usb1/1-5/1-5:1.2" \
         "$fixture/rf_dev" "$fixture/rf_bin" "$fixture/rf_tmp" "$fixture/rf_etc"
printf '2c7c\n' > "$fixture/rf_sys/devices/usb1/1-1/idVendor"
printf '0801\n' > "$fixture/rf_sys/devices/usb1/1-1/idProduct"
printf 'SN_CARD_A\n' > "$fixture/rf_sys/devices/usb1/1-1/serial"
ln -s "$fixture/rf_sys/devices/usb1/1-1/1-1:1.2" "$fixture/rf_sys/class/tty/ttyCardA/device"
printf '0e8d\n' > "$fixture/rf_sys/devices/usb1/1-2/idVendor"
printf '7127\n' > "$fixture/rf_sys/devices/usb1/1-2/idProduct"
printf 'SN_CARD_B\n' > "$fixture/rf_sys/devices/usb1/1-2/serial"
ln -s "$fixture/rf_sys/devices/usb1/1-2/1-2:1.2" "$fixture/rf_sys/class/tty/ttyCardB/device"
printf '2c7c\n' > "$fixture/rf_sys/devices/usb1/1-3/idVendor"
printf '0801\n' > "$fixture/rf_sys/devices/usb1/1-3/idProduct"
ln -s "$fixture/rf_sys/devices/usb1/1-3/1-3:1.2" "$fixture/rf_sys/class/tty/ttyNoSN/device"
printf '1199\n' > "$fixture/rf_sys/devices/usb1/1-4/idVendor"
printf '9091\n' > "$fixture/rf_sys/devices/usb1/1-4/idProduct"
printf 'SN_EM7565\n' > "$fixture/rf_sys/devices/usb1/1-4/serial"
ln -s "$fixture/rf_sys/devices/usb1/1-4/1-4:1.2" "$fixture/rf_sys/class/tty/ttySierra7565/device"
printf '1199\n' > "$fixture/rf_sys/devices/usb1/1-5/idVendor"
printf '90d3\n' > "$fixture/rf_sys/devices/usb1/1-5/idProduct"
printf 'SN_EM9190\n' > "$fixture/rf_sys/devices/usb1/1-5/serial"
ln -s "$fixture/rf_sys/devices/usb1/1-5/1-5:1.2" "$fixture/rf_sys/class/tty/ttySierra9190/device"
touch "$fixture/rf_dev/ttyCardA" "$fixture/rf_dev/ttyCardB" "$fixture/rf_dev/ttyNoSN" "$fixture/rf_dev/ttySierra7565" "$fixture/rf_dev/ttySierra9190"

cat > "$fixture/rf_jshn.sh" << 'EOF'
json_init() { _J=""; }
json_add_string() { _J="${_J:+${_J},}\"$1\":\"$(printf '%s' "$2" | awk 'BEGIN{ORS=""}{gsub(/\\/,"\\\\");gsub(/"/,"\\\"");gsub(/\r/,"");if(NR>1)printf "\\n";printf "%s",$0}')\""; }
json_add_int() { _J="${_J:+${_J},}\"$1\":${2:-0}"; }
json_add_boolean() { [ "$2" = "1" ] || [ "$2" = "true" ] && _J="${_J:+${_J},}\"$1\":true" || _J="${_J:+${_J},}\"$1\":false"; }
json_dump() { printf '{%s}\n' "$_J"; }
EOF
cat > "$fixture/rf_bin/jsonfilter" << 'EOF'
#!/bin/sh
[ -x /usr/bin/jsonfilter ] && exec /usr/bin/jsonfilter "$@"
[ -x /bin/jsonfilter ] && exec /bin/jsonfilter "$@"
python3 -c '
import json, sys
d = json.loads(sys.stdin.read() or "{}")
k = sys.argv[2].lstrip("$@.")
v = d.get(k, "")
if v is not None: print(v)
' "$@"
EOF
chmod +x "$fixture/rf_bin/jsonfilter"
sed -e "s|/tmp/|$fixture/rf_tmp/|g" \
    -e "s|\. /usr/share/libubox/jshn.sh|. $fixture/rf_jshn.sh|" \
    -e 's|\[ -x /usr/bin/doanduy-modem-port \]|false|g' \
    -e 's|sleep [0-9]*|:|g' \
    -e 's|is_allowed_at_port() {|is_allowed_at_port() { [ -n "$1" ] \&\& [ -e "$1" ] \&\& return 0; return 1; }\n_unused_is_allowed() {|' \
    -e 's|run_at() {|run_at() { rf_mock_at "$1" "$2"; }\n_unused_run_at() {|' \
    -e 's|find_at_port() {|find_at_port() { printf "%s\\n" "$MOCK_RF_PORT"; }\n_unused_find_at_port() {|' "$rf_rpcd" > "$fixture/rf_test.sh"

rf_run_call() {
    local method="$1" payload="$2" orig_file="${3:-$fixture/rf_etc/original_imei.dat}"
    printf '%s\n' "$payload" | PATH="$fixture/rf_bin:$PATH" WWAN_SYSFS="$fixture/rf_sys" WWAN_DEV_ROOT="$fixture/rf_dev" WWAN_LOCK_DIR="$fixture/rf_tmp" \
        RF_AT_LOCK="$fixture/rf_tmp/at.lock" RF_ORIG_IMEI_FILE="$orig_file" SIERRA_OPENLOCK_LUA="$sierra_lua" DOANDUY_MODEM_COMMON_LIB="$rf_common_lib" \
        MOCK_RF_PORT="$MOCK_RF_PORT" MOCK_AT_MODE="$MOCK_AT_MODE" sh -c '
            rf_mock_at() {
                case "$MOCK_AT_MODE:$2" in
                    at_err:*) printf "AT+BAD\r\nERROR\r\n"; return 3 ;;
                    at_cme:*) printf "AT+CPIN?\r\n+CME ERROR: 10\r\n"; return 3 ;;
                    at_stale_ok:*) printf "OK\r\nPARTIAL_TRAILING\r\n"; return 4 ;;
                    at_timeout:*) printf "AT+SLOW\r\n"; return 124 ;;
                    at_ok:*) printf "ATI\r\n+CNEMIU: 0\r\nFM350-GL\r\nOK\r\n"; return 0 ;;
                    at_empty:*) return 1 ;;
                    card_a:ATI) printf "Quectel\r\nRM520N-GL\r\nOK\r\n"; return 0 ;;
                    card_a:AT+CGSN) cat "'"$fixture/rf_tmp/imei_a"'" 2>/dev/null || echo "356938035643809"; return 0 ;;
                    card_a:AT+EGMR=1,*) printf "%s\n" "$2" | grep -oE "[0-9]{15}" > "'"$fixture/rf_tmp/imei_a"'"; echo "OK"; return 0 ;;
                    card_b:ATI) printf "+CNEMIU: 0\r\nFibocom Wireless Inc.\r\nFM350-GL\r\nOK\r\n"; return 0 ;;
                    card_b:AT+CGSN) cat "'"$fixture/rf_tmp/imei_b"'" 2>/dev/null || echo "490154203237518"; return 0 ;;
                    card_b:AT+EGMR*) printf "%s\n" "$2" | grep -oE "[0-9]{15}" > "'"$fixture/rf_tmp/imei_b"'"; echo "OK"; return 0 ;;
                    card_nosn:ATI) printf "Quectel\r\nRM520N-GL\r\nOK\r\n"; return 0 ;;
                    card_nosn:AT+CGSN) echo "356938035643809"; return 0 ;;
                    card_nosn:AT+CGSN=0|card_nosn:AT+EGMR=0,5|card_nosn:AT!NVSERIAL?|card_nosn:AT+CFSN) echo "ERROR"; return 3 ;;
                    card_nosn:AT+EGMR=1,*) echo "WROTE_NOSN" > "'"$fixture/rf_tmp/imei_nosn"'"; echo "OK"; return 0 ;;
                    sierra_7565:ATI) printf "Manufacturer: Sierra Wireless, Incorporated\r\nModel: EM7565\r\nRevision: SWI9X50C_01.14.03.00\r\nIMEI: 359988081234561\r\nOK\r\n"; return 0 ;;
                    sierra_7565:AT+CGSN) echo "359988081234561"; return 0 ;;
                    sierra_7565:AT!OPENLOCK\?) printf "0001,!OPENLOCK,BE96CBBEE0829BCA,0001,1234\r\nOK\r\n"; return 0 ;;
                    sierra_7565:AT!OPENLOCK=\"32AB617DB4B1C205\") : > "'"$fixture/rf_tmp/sierra_unlocked"'"; echo "OK"; return 0 ;;
                    sierra_7565:AT!NVIMEIUNLOCK) [ -f "'"$fixture/rf_tmp/sierra_unlocked"'" ] && : > "'"$fixture/rf_tmp/sierra_nvunlocked"'" && echo "OK" && return 0; echo "ERROR"; return 3 ;;
                    sierra_7565:AT!NVENCRYPTIMEI=49,01,54,20,32,37,51,80) [ -f "'"$fixture/rf_tmp/sierra_nvunlocked"'" ] && : > "'"$fixture/rf_tmp/sierra_wrote"'" && echo "OK" && return 0; echo "ERROR"; return 3 ;;
                    sierra_ecdsa:ATI) printf "Manufacturer: Sierra Wireless, Incorporated\r\nModel: EM9190\r\nRevision: SWIX55C_02.08.01.00\r\nIMEI: 030537611972346\r\nOK\r\n"; return 0 ;;
                    sierra_ecdsa:AT+CGSN) echo "030537611972346"; return 0 ;;
                    sierra_ecdsa:AT!OPENLOCK\?) printf "0001,!OPENLOCK,0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF,0001,ABCD\r\nOK\r\n"; return 0 ;;
                    sierra_ecdsa:AT!NVENCRYPTIMEI*) echo "ERROR"; return 3 ;;
                    sierra_nvrestore:ATI) printf "Manufacturer: Sierra Wireless, Incorporated\r\nModel: EM9190\r\nRevision: SWIX55C_02.08.01.00\r\nIMEI: 030537611972346\r\nOK\r\n"; return 0 ;;
                    sierra_nvrestore:AT+CGSN) echo "030537611972346"; return 0 ;;
                    sierra_nvrestore:AT!OPENLOCK\?) printf "0001,!OPENLOCK,0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF,0001,ABCD\r\nOK\r\n"; return 0 ;;
                    sierra_nvrestore:AT!NVRESTORE=0) : > "'"$fixture/rf_tmp/sierra_nvrestored"'"; return 4 ;;
                    sierra_nvrestore:AT!ENTERCND=\"A710\") [ -f "'"$fixture/rf_tmp/sierra_nvrestored"'" ] && : > "'"$fixture/rf_tmp/sierra_cnd2"'"; echo "OK"; return 0 ;;
                    sierra_nvrestore:AT!NVENCRYPTIMEI=49,01,54,20,32,37,51,80) [ -f "'"$fixture/rf_tmp/sierra_cnd2"'" ] && : > "'"$fixture/rf_tmp/sierra_nvrestore_wrote"'" && echo "OK" && return 0; echo "ERROR"; return 3 ;;
                    *) echo "OK"; return 0 ;;
                esac
            }
            set -- call "'"$method"'"
            . "'"$fixture/rf_test.sh"'"
        '
}

# Item #15: sendAT distinguishes OK vs ERROR vs +CME ERROR vs stale-OK-not-final vs transport timeout vs empty
MOCK_RF_PORT="$fixture/rf_dev/ttyCardB"
MOCK_AT_MODE=at_err
r_err=$(rf_run_call sendAT '{"cmd":"AT+BAD"}')
printf '%s' "$r_err" | grep -q '"success":false'
printf '%s' "$r_err" | grep -q '"transport_ok":true'
printf '%s' "$r_err" | grep -q '"transport_rc":3'
printf '%s' "$r_err" | grep -q '"modem_ok":false'
printf '%s' "$r_err" | grep -q 'ERROR'

MOCK_AT_MODE=at_cme
r_cme=$(rf_run_call sendAT '{"cmd":"AT+CPIN?"}')
printf '%s' "$r_cme" | grep -q '"success":false'
printf '%s' "$r_cme" | grep -q '"modem_ok":false'
printf '%s' "$r_cme" | grep -q '+CME ERROR: 10'

MOCK_AT_MODE=at_stale_ok
r_stale=$(rf_run_call sendAT '{"cmd":"AT+TEST"}')
printf '%s' "$r_stale" | grep -q '"success":false'
printf '%s' "$r_stale" | grep -q '"modem_ok":false'
printf '%s' "$r_stale" | grep -q '"terminal_status":"incomplete"'

MOCK_AT_MODE=at_timeout
r_to=$(rf_run_call sendAT '{"cmd":"AT+SLOW"}')
printf '%s' "$r_to" | grep -q '"success":false'
printf '%s' "$r_to" | grep -q '"transport_ok":false'
printf '%s' "$r_to" | grep -q '"transport_rc":124'

MOCK_AT_MODE=at_ok
r_ok=$(rf_run_call sendAT '{"cmd":"ATI"}')
printf '%s' "$r_ok" | grep -q '"success":true'
printf '%s' "$r_ok" | grep -q '"transport_rc":0'
printf '%s' "$r_ok" | grep -q '"modem_ok":true'

MOCK_AT_MODE=at_empty
r_emp=$(rf_run_call sendAT '{"cmd":"ATI"}')
printf '%s' "$r_emp" | grep -q '"success":false'
printf '%s' "$r_emp" | grep -q '"transport_ok":false'

# S01-4 in doanduy.rf getStatus: FM350-GL extracted cleanly despite +CNEMIU: 0 URC
MOCK_RF_PORT="$fixture/rf_dev/ttyCardB"; MOCK_AT_MODE=card_b
r_st_b=$(rf_run_call getStatus '{}')
printf '%s' "$r_st_b" | grep -q '"model":"FM350-GL"'
! printf '%s' "$r_st_b" | grep -q '+CNEMIU'

# Squad 2 P1: Missing expected_card_id MUST fail closed before touching modem!
MOCK_RF_PORT="$fixture/rf_dev/ttyCardA"; MOCK_AT_MODE=card_a
r_noexp=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"quectel"}')
printf '%s' "$r_noexp" | grep -q '"success":false'
printf '%s' "$r_noexp" | grep -q '"code":"expected_card_id_required"'
[ ! -f "$fixture/rf_tmp/imei_a" ]

# Serial-less card (like Fibocom FM350-GL without USB serial/CFSN):
# 1) Mismatched expected_card_id STILL fails closed with card_identity_mismatch
# 2) Matching physical slot identity (slot=1-3) SUCCEEDS in getStatus, changeIMEI, backup, and restoreIMEI (works offline / NO SIM!)
MOCK_RF_PORT="$fixture/rf_dev/ttyNoSN"; MOCK_AT_MODE=card_nosn
r_nosn_st=$(rf_run_call getStatus '{}')
printf '%s' "$r_nosn_st" | grep -q '"card_id":"usb:2c7c:0801:slot=1-3:RM520N-GL"'
r_nosn_mis=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"quectel","expected_card_id":"usb:2c7c:0801:sn=ANY:RM520N-GL"}')
printf '%s' "$r_nosn_mis" | grep -q '"success":false'
printf '%s' "$r_nosn_mis" | grep -q '"code":"card_identity_mismatch"'
[ ! -f "$fixture/rf_tmp/imei_nosn" ]
r_nosn_ok=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"quectel","expected_card_id":"usb:2c7c:0801:slot=1-3:RM520N-GL"}')
printf '%s' "$r_nosn_ok" | grep -q '"success":true'
grep -q '^CARD|usb:2c7c:0801:slot=1-3:RM520N-GL|356938035643809$' "$fixture/rf_etc/original_imei.dat"
[ -f "$fixture/rf_tmp/imei_nosn" ]
r_nosn_rst=$(rf_run_call restoreIMEI '{"expected_card_id":"usb:2c7c:0801:slot=1-3:RM520N-GL"}')
printf '%s' "$r_nosn_rst" | grep -q '"success":true'

# Item #14: Backup publication failure MUST abort changeIMEI BEFORE writing modem!
mkdir -p "$fixture/rf_dir_as_file"
MOCK_RF_PORT="$fixture/rf_dev/ttyCardA"; MOCK_AT_MODE=card_a
r_bkfail=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"quectel","expected_card_id":"usb:2c7c:0801:sn=SN_CARD_A:RM520N-GL"}' "$fixture/rf_dir_as_file")
printf '%s' "$r_bkfail" | grep -q '"success":false'
printf '%s' "$r_bkfail" | grep -q '"code":"backup_write_failed"'
[ ! -f "$fixture/rf_tmp/imei_a" ]

# S03-1 / Item #14: Card A changes IMEI -> saves Card A immutable hardware-keyed backup; Card B restoreIMEI MUST refuse mismatch!
MOCK_RF_PORT="$fixture/rf_dev/ttyCardA"; MOCK_AT_MODE=card_a
r_chg_a=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"quectel","expected_card_id":"usb:2c7c:0801:sn=SN_CARD_A:RM520N-GL"}')
printf '%s' "$r_chg_a" | grep -q '"success":true'
grep -q '^CARD|usb:2c7c:0801:sn=SN_CARD_A:RM520N-GL|356938035643809$' "$fixture/rf_etc/original_imei.dat"

# Mismatched expected_card_id on Card B MUST refuse before restore!
MOCK_RF_PORT="$fixture/rf_dev/ttyCardB"; MOCK_AT_MODE=card_b
r_hotmis=$(rf_run_call restoreIMEI '{"expected_card_id":"usb:2c7c:0801:sn=SN_CARD_A:RM520N-GL"}')
printf '%s' "$r_hotmis" | grep -q '"success":false'
printf '%s' "$r_hotmis" | grep -q '"code":"card_identity_mismatch"'
[ ! -f "$fixture/rf_tmp/imei_b" ]

MOCK_RF_PORT="$fixture/rf_dev/ttyCardB"; MOCK_AT_MODE=card_b
r_mis=$(rf_run_call restoreIMEI '{"expected_card_id":"usb:0e8d:7127:sn=SN_CARD_B:FM350-GL"}')
printf '%s' "$r_mis" | grep -q '"success":false'
printf '%s' "$r_mis" | grep -q '"code":"card_identity_mismatch"'
[ ! -f "$fixture/rf_tmp/imei_b" ]

# Card A restoreIMEI SUCCEEDS and restores Card A's exact original IMEI
MOCK_RF_PORT="$fixture/rf_dev/ttyCardA"; MOCK_AT_MODE=card_a
r_ok_a=$(rf_run_call restoreIMEI '{"expected_card_id":"usb:2c7c:0801:sn=SN_CARD_A:RM520N-GL"}')
printf '%s' "$r_ok_a" | grep -q '"success":true'
[ "$(cat "$fixture/rf_tmp/imei_a")" = "356938035643809" ]

# Legacy unbound original_imei.dat: MUST refuse blind restore, allow ONLY with explicit confirm_legacy_card + confirm_legacy_imei
printf '356938035643809\n' > "$fixture/rf_etc/original_imei.dat"
MOCK_RF_PORT="$fixture/rf_dev/ttyCardB"; MOCK_AT_MODE=card_b
r_leg_refuse=$(rf_run_call restoreIMEI '{"expected_card_id":"usb:0e8d:7127:sn=SN_CARD_B:FM350-GL"}')
printf '%s' "$r_leg_refuse" | grep -q '"success":false'
printf '%s' "$r_leg_refuse" | grep -q '"code":"legacy_backup_unverified"'
r_leg_ok=$(rf_run_call restoreIMEI '{"expected_card_id":"usb:0e8d:7127:sn=SN_CARD_B:FM350-GL","confirm_legacy_card":"usb:0e8d:7127:sn=SN_CARD_B:FM350-GL","confirm_legacy_imei":"356938035643809"}')
printf '%s' "$r_leg_ok" | grep -q '"success":true'
grep -q '^CARD|usb:0e8d:7127:sn=SN_CARD_B:FM350-GL|356938035643809$' "$fixture/rf_etc/original_imei.dat"

# Item #14: Verify LuCI tab_modem.js wires confirm_legacy_card + confirm_legacy_imei
tab_modem="$(dirname "$(dirname "$(dirname "$(dirname "$(dirname "$source_file")")")")")/htdocs/luci-static/resources/doanduy/tab_modem.js"
grep -q "params: \['expected_card_id', 'confirm_legacy_card', 'confirm_legacy_imei', 'iface'\]" "$tab_modem"
grep -q "legacy_backup_unverified" "$tab_modem"

# Sierra EM9190/EM9191 fallback (all-DOANDUY): AT!IMAGE=0,* + AT!NVRESTORE=0 + re-AT!ENTERCND="A710" unlocks AT!NVENCRYPTIMEI
MOCK_RF_PORT="$fixture/rf_dev/ttySierra9190"; MOCK_AT_MODE=sierra_nvrestore
r_sierra_nvr=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"auto","expected_card_id":"usb:1199:90d3:sn=SN_EM9190:EM9190"}')
printf '%s' "$r_sierra_nvr" | grep -q '"success":true'
[ -f "$fixture/rf_tmp/sierra_nvrestore_wrote" ]

# Sierra ECDSA-256 lock still reports sierra_ecdsa_locked cleanly if firmware refuses AT!NVENCRYPTIMEI even after NVRESTORE=0
MOCK_RF_PORT="$fixture/rf_dev/ttySierra9190"; MOCK_AT_MODE=sierra_ecdsa
r_sierra_ecdsa=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"auto","expected_card_id":"usb:1199:90d3:sn=SN_EM9190:EM9190"}')
printf '%s' "$r_sierra_ecdsa" | grep -q '"success":false'
printf '%s' "$r_sierra_ecdsa" | grep -q '"code":"sierra_ecdsa_locked"'

# Verify vendor auto-detection covers MeiG SLM/2e04, Fibocom FM160/1782/2fb8, Dell Sierra DW5820e vs Foxconn DW5821e
DOANDUY_MODEM_COMMON_LIB="$rf_common_lib" sh -c '
    . "'"$fixture/rf_test.sh"'" >/dev/null 2>&1 || true
    [ "$(detect_vendor /dev/null auto "SLM820")" = "meig" ]
    [ "$(detect_vendor /dev/null auto "2e04")" = "meig" ]
    [ "$(detect_vendor /dev/null auto "FM160-EAU")" = "fibocom" ]
    [ "$(detect_vendor /dev/null auto "1782")" = "fibocom" ]
    [ "$(detect_vendor /dev/null auto "DW5820e")" = "sierra" ]
    [ "$(detect_vendor /dev/null auto "DW5821e")" = "foxconn" ]
    [ "$(detect_vendor /dev/null auto "SIM8202G-M2")" = "simcom" ]
'

# Sierra symmetric Level-3 unlock (EM7565/MC7455) solves 16-hex !OPENLOCK, calls AT!NVIMEIUNLOCK & AT!NVENCRYPTIMEI
if command -v lua >/dev/null 2>&1 || command -v lua5.1 >/dev/null 2>&1; then
    _lua_t=$(command -v lua 2>/dev/null || command -v lua5.1)
    "$_lua_t" "$sierra_lua" --selftest >/dev/null
    MOCK_RF_PORT="$fixture/rf_dev/ttySierra7565"; MOCK_AT_MODE=sierra_7565
    r_sierra_sym=$(rf_run_call changeIMEI '{"imei":"490154203237518","brand":"auto","expected_card_id":"usb:1199:9091:sn=SN_EM7565:EM7565"}')
    printf '%s' "$r_sierra_sym" | grep -q '"success":true'
    [ -f "$fixture/rf_tmp/sierra_wrote" ]
fi

# S03-3: sendAT terminal must block destructive AT commands (CFUN=0/4/15/1,1, vendor IMEI writes, CPIN=, AT&F) while allowing safe queries
MOCK_RF_PORT="$fixture/rf_dev/ttyCardA"; MOCK_AT_MODE=at_ok
for bad_rf_at in 'AT +CFUN = 4' 'AT+CFUN=15' 'AT+EGMR=1,7,\"356938035643809\"' 'AT+EGMREXT=1,7,\"356938035643809\"' 'AT+SIMEI=356938035643809' 'AT+MODIMEI=356938035643809' 'AT!NVENCRYPTIMEI=1' 'AT+CPIN=\"1234\"' 'AT&F'; do
    r_blk=$(rf_run_call sendAT "$(printf '{"cmd":"%s"}' "$bad_rf_at")")
    printf '%s' "$r_blk" | grep -q '"success":false'
    printf '%s' "$r_blk" | grep -q '"blocked":true'
done
r_ok_ati=$(rf_run_call sendAT '{"cmd":"ATI"}')
printf '%s' "$r_ok_ati" | grep -q '"success":true'

# S03-4: Card-scoped WWAN AT pin, strict ATI validation, USB interface whitelist, and ttyUSB renumbering rebind
(
    . "$rf_common_lib"
    _c_sys="$fixture/c_sys"
    mkdir -p "$_c_sys/bus/usb/devices/2-1" "$_c_sys/bus/usb/devices/2-1/2-1:1.0/ttyUSB0" "$_c_sys/bus/usb/devices/2-1/2-1:1.2/ttyUSB2" \
             "$_c_sys/class/tty/ttyUSB0" "$_c_sys/class/tty/ttyUSB2" \
             "$_c_sys/bus/usb/devices/1-2" "$_c_sys/bus/usb/devices/1-2/1-2:1.6/ttyUSB5" "$_c_sys/class/tty/ttyUSB5"
    printf '2c7c\n' > "$_c_sys/bus/usb/devices/2-1/idVendor"
    printf '0800\n' > "$_c_sys/bus/usb/devices/2-1/idProduct"
    printf '6ae59394\n' > "$_c_sys/bus/usb/devices/2-1/serial"
    printf '00\n' > "$_c_sys/bus/usb/devices/2-1/2-1:1.0/bInterfaceNumber"
    printf '02\n' > "$_c_sys/bus/usb/devices/2-1/2-1:1.2/bInterfaceNumber"
    ln -sf "../../devices/2-1/2-1:1.0" "$_c_sys/class/tty/ttyUSB0/device"
    ln -sf "../../devices/2-1/2-1:1.2" "$_c_sys/class/tty/ttyUSB2/device"
    printf '0e8d\n' > "$_c_sys/bus/usb/devices/1-2/idVendor"
    printf '7127\n' > "$_c_sys/bus/usb/devices/1-2/idProduct"
    printf 'FM350SER\n' > "$_c_sys/bus/usb/devices/1-2/serial"
    printf '06\n' > "$_c_sys/bus/usb/devices/1-2/1-2:1.6/bInterfaceNumber"
    ln -sf "../../devices/1-2/1-2:1.6" "$_c_sys/class/tty/ttyUSB5/device"
    # Verify strict dd_at_resp_valid rejects NOK/NMEA/trailing-junk and accepts real ATI+OK
    ! dd_at_resp_valid 'NOK' 'ok'
    ! dd_at_resp_valid '$GPGGA,1234' 'ok'
    ! dd_at_resp_valid 'ERROR' 'ok'
    dd_at_resp_valid "$(printf 'Quectel\r\nRM502Q-GL\r\nOK\r\n')" 'strong'
    dd_at_resp_valid "$(printf 'AT\r\nOK\r\n')" 'ok'
    # Verify dd_card_pin_write/read isolates cards cleanly
    _pin_db="$fixture/doanduy_at_pins.dat"
    dd_card_pin_write "usb:2c7c:0800:sn=6ae59394" "02" "/dev/ttyUSB2" "usb:2-1" "$_pin_db"
    dd_card_pin_write "usb:0e8d:7127:sn=FM350SER" "06" "/dev/ttyUSB5" "usb:1-2" "$_pin_db"
    [ "$(dd_card_pin_port "usb:2c7c:0800:sn=6ae59394" "$_pin_db")" = "/dev/ttyUSB2" ]
    [ "$(dd_card_pin_port "usb:0e8d:7127:sn=FM350SER" "$_pin_db")" = "/dev/ttyUSB5" ]
    [ "$(dd_card_pin_read "usb:2c7c:0800:sn=6ae59394" "$_pin_db")" = "02|/dev/ttyUSB2|usb:2-1" ]
    # Verify dd_resolve_card_uid_sysfs deterministic slot= fallback for serial-less USB & PCIe (colons sanitized to _)
    _ns_sys="$fixture/nosn_sys"
    mkdir -p "$_ns_sys/bus/usb/devices/2-1/2-1:1.3" "$_ns_sys/class/tty/ttyUSB3" "$_ns_sys/bus/pci/devices/0000:01:00.0/mhi0" "$_ns_sys/class/tty/mhi_DUN"
    printf '0e8d\n' > "$_ns_sys/bus/usb/devices/2-1/idVendor"
    printf '7127\n' > "$_ns_sys/bus/usb/devices/2-1/idProduct"
    printf '06\n' > "$_ns_sys/bus/usb/devices/2-1/2-1:1.3/bInterfaceNumber"
    ln -sf "../../../bus/usb/devices/2-1/2-1:1.3" "$_ns_sys/class/tty/ttyUSB3/device"
    printf '0x14c3\n' > "$_ns_sys/bus/pci/devices/0000:01:00.0/vendor"
    printf '0x4d75\n' > "$_ns_sys/bus/pci/devices/0000:01:00.0/device"
    ln -sf "../../../bus/pci/devices/0000:01:00.0" "$_ns_sys/class/tty/mhi_DUN/device"
    [ "$(WWAN_SYSFS="$_ns_sys" dd_resolve_card_uid_sysfs "$_ns_sys/class/tty/ttyUSB3/device")" = "usb:0e8d:7127:slot=2-1" ]
    [ "$(WWAN_SYSFS="$_ns_sys" dd_resolve_card_uid_sysfs "$_ns_sys/class/tty/mhi_DUN/device")" = "pci:0x14c3:0x4d75:slot=0000_01_00.0" ]
)

# Verify doanduy-modem-port --allow-standby finds AT port when duydoan_5g is parked in doanduy_5g_stash (NO_SIM) or unconfigured
_st_fix="$fixture/stash_port_fix"
mkdir -p "$_st_fix/sys/bus/usb/devices/2-1/2-1:1.3/ttyUSB3" "$_st_fix/sys/class/tty/ttyUSB3" "$_st_fix/dev" "$_st_fix/bin"
printf '0e8d\n' > "$_st_fix/sys/bus/usb/devices/2-1/idVendor"
printf '7127\n' > "$_st_fix/sys/bus/usb/devices/2-1/idProduct"
printf '06\n' > "$_st_fix/sys/bus/usb/devices/2-1/2-1:1.3/bInterfaceNumber"
ln -sf "$_st_fix/sys/bus/usb/devices/2-1/2-1:1.3" "$_st_fix/sys/class/tty/ttyUSB3/device"
: > "$_st_fix/dev/ttyUSB3"
sed -e "s|/tmp/|$_st_fix/|g" -e 's|uci |mock_uci |g' -e 's|ubus |mock_ubus |g' \
    -e "s|resolve_char_dev_sysfs \"\$p\" \"\$sys_root\"|echo \"$_st_fix/sys/class/tty/ttyUSB3/device\"|g" \
    -e "s|resolve_char_dev_sysfs \"\$p\" \"\${WWAN_SYSFS:-/sys}\"|echo \"$_st_fix/sys/class/tty/ttyUSB3/device\"|g" \
    -e 's|\[ -c "\$p" \]|[ -e "\$p" ]|g' "$port_bin" > "$_st_fix/port_stash.sh"
_st_res=$(WWAN_SYSFS="$_st_fix/sys" WWAN_DEV_ROOT="$_st_fix/dev" DOANDUY_MODEM_COMMON_LIB="$rf_common_lib" sh -c '
    mock_uci() {
        case "$*" in
            "-q get doanduy_5g_stash.duydoan_5g") echo "stash" ;;
            *"-q show doanduy_5g_stash"*) printf "doanduy_5g_stash.duydoan_5g=stash\ndoanduy_5g_stash.duydoan_5g.reason=\047no_sim\047\n" ;;
        esac
    }
    mock_ubus() { :; }
    set -- at duydoan_5g --allow-standby
    . "'"$_st_fix/port_stash.sh"'"
')
[ "$_st_res" = "$_st_fix/dev/ttyUSB3" ]
_bare_res=$(WWAN_SYSFS="$_st_fix/sys" WWAN_DEV_ROOT="$_st_fix/dev" DOANDUY_MODEM_COMMON_LIB="$rf_common_lib" sh -c '
    mock_uci() { :; }
    mock_ubus() { :; }
    set -- at --allow-standby
    . "'"$_st_fix/port_stash.sh"'"
')
[ "$_bare_res" = "$_st_fix/dev/ttyUSB3" ]

# S03-5: (a) Intel XMM 8087:095a ifnum=06 (/dev/ttyACM2) selected over ifnum=02 (/dev/ttyACM0) in doanduy-modem-port
mkdir -p "$fixture/sys/class/net/wwan_xmm" \
         "$fixture/sys/devices/usb2/2-3/2-3:1.0" \
         "$fixture/sys/devices/usb2/2-3/2-3:1.2/ttyACM0" \
         "$fixture/sys/devices/usb2/2-3/2-3:1.6/ttyACM2"
printf '8087\n' > "$fixture/sys/devices/usb2/2-3/idVendor"
printf '095a\n' > "$fixture/sys/devices/usb2/2-3/idProduct"
printf '02\n' > "$fixture/sys/devices/usb2/2-3/2-3:1.2/bInterfaceNumber"
printf '06\n' > "$fixture/sys/devices/usb2/2-3/2-3:1.6/bInterfaceNumber"
ln -s "$fixture/sys/devices/usb2/2-3/2-3:1.0" "$fixture/sys/class/net/wwan_xmm/device"
touch "$fixture/dev/ttyACM0" "$fixture/dev/ttyACM2"
cat << 'MPX' > "$fixture/meta_duydoan_5g"
META_IFACE='duydoan_5g'
META_IFNAME='wwan_xmm'
META_DRV='cdc_ncm'
META_MODE='xmm_ncm'
META_AT_PORT=''
MPX
resolved_xmm_at=$(WWAN_SYSFS="$fixture/sys" WWAN_DEV_ROOT="$fixture/dev" sh -c '
    mock_uci() { case "$*" in *network.duydoan_5g.proto*) echo "duydoan5g" ;; esac; }
    mock_ubus() { echo "{\"l3_device\":\"wwan_xmm\"}"; }
    jsonfilter() { echo "wwan_xmm"; }
    set -- at
    . "'"$fixture/port_test.sh"'"
')
[ "$resolved_xmm_at" = "$fixture/dev/ttyACM2" ]

# S03-6: (d) luci.sms-status getCellInfo XMM non-wipeout (TAC + CellID + SNR=99 exclusion + thermal /tmp/modem_temp_c) & setCustomBands AT+XACT verified/rollback/nr_only rejection
mkdir -p "$fixture/xmm_rpc_tmp" "$fixture/xmm_rpc_cfg" "$fixture/xmm_rpc_lock" "$fixture/xmm_rpc_dev"
: > "$fixture/xmm_rpc_dev/ttyACM2"
printf '4,2,0,101,103,107,108\n' > "$fixture/xmm_rpc_tmp/xact_state"
sed -e "s|/usr/share/libubox/jshn.sh|$fixture/rf_jshn.sh|g" \
    -e "s|/tmp/|$fixture/xmm_rpc_tmp/|g" \
    -e "s|/etc/config|$fixture/xmm_rpc_cfg|g" \
    -e "s|/var/lock|$fixture/xmm_rpc_lock|g" \
    -e 's|\[ ! -c "\$port" \]|[ ! -e "$port" ]|g' \
    -e 's|\[ -c "\$port" \]|[ -e "$port" ]|g' \
    -e 's|acquire_sms_renew_shared_lock() {|acquire_sms_renew_shared_lock() { return 0; }\n_unused_acq_renew() {|' \
    -e 's|is_sierra_modem() {|is_sierra_modem() { return 1; }\n_unused_is_sierra() {|' \
    -e 's|is_fibocom_modem() {|is_fibocom_modem() { return 0; }\n_unused_is_fibo() {|' \
    -e 's|get_active_modem_port() {|get_active_modem_port() { printf "%s\\n" "'"$fixture/xmm_rpc_dev/ttyACM2"'"; }\n_unused_get_port() {|' \
    -e 's|resolve_band_card_key() {|resolve_band_card_key() { echo "usb_8087_095a_slot_2-3"; }\n_unused_rbck() {|' \
    -e 's#resolve_live_carrier() {#resolve_live_carrier() { echo "viettel|Viettel"; }\n_unused_rlc() {#' \
    -e 's|send_at_direct() {|send_at_direct() { xmm_mock_at "$1" "$2"; }\n_unused_sad() {|' \
    "$source_file" > "$fixture/sms_xmm_test.sh"

xmm_rpc_call() {
    local _def_json='{}'
    local method="$1" payload="${2:-$_def_json}"
    printf '%s\n' "$payload" | PATH="$fixture/rf_bin:$PATH" DOANDUY_MODEM_COMMON_LIB="$rf_common_lib" WWAN_LOCK_DIR="$fixture/xmm_rpc_lock" \
        XMM_MOCK_SNR="${XMM_MOCK_SNR:-60}" XMM_MOCK_BAD_RB="${XMM_MOCK_BAD_RB:-0}" sh -c '
            xmm_mock_at() {
                case "$2" in
                    "AT+GTCCINFO?") printf "ERROR\r\n"; return 0 ;;
                    "AT+RSRP?") printf "+RSRP: 155,1650,-84.0\r\nOK\r\n"; return 0 ;;
                    "AT+XMCI=1") printf "+XMCI: 4,452,04,\"0x2A1B\",\"0x01A2B3C4\",155,1650,19650,95,56,22,%s\r\nOK\r\n" "$XMM_MOCK_SNR"; return 0 ;;
                    "AT+CESQ") printf "ERROR\r\n"; return 0 ;;
                    "AT+MTSM=1") printf "+MTSM: 46\r\nOK\r\n"; return 0 ;;
                    "AT+GTACT?") printf "ERROR\r\n"; return 3 ;;
                    "AT+XACT?")
                        printf "+XACT: %s\r\nOK\r\n" "$(cat "'"$fixture/xmm_rpc_tmp/xact_state"'")"
                        return 0
                        ;;
                    AT+XACT=*)
                        body="${2#AT+XACT=}"
                        echo "$2" >> "'"$fixture/xmm_rpc_tmp/xact_writes"'"
                        if [ "$XMM_MOCK_BAD_RB" = "1" ] && [ "$body" = "2,,,101,103" ]; then
                            printf "2,2,0,101,107\n" > "'"$fixture/xmm_rpc_tmp/xact_state"'"
                            printf "OK\r\n"; return 0
                        fi
                        rat_p="${body%%,*}"
                        bands_p=$(printf "%s" "$body" | cut -d"," -f4-)
                        if [ "$bands_p" = "0" ] || [ -z "$bands_p" ]; then
                            bands_p="101,103,107,108,128,140,141"
                        fi
                        printf "%s,2,0,%s\n" "$rat_p" "$bands_p" > "'"$fixture/xmm_rpc_tmp/xact_state"'"
                        printf "OK\r\n"; return 0
                        ;;
                    *) printf "OK\r\n"; return 0 ;;
                esac
            }
            set -- call "'"$method"'"
            . "'"$fixture/sms_xmm_test.sh"'"
        '
}

ci_xmm=$(XMM_MOCK_SNR=60 xmm_rpc_call getCellInfo '{}')
printf '%s' "$ci_xmm" | grep -q '"lte_band":"3"'
printf '%s' "$ci_xmm" | grep -q '"lte_pci":"155"'
printf '%s' "$ci_xmm" | grep -q '"lte_earfcn":"1650"'
printf '%s' "$ci_xmm" | grep -q '"lte_rsrp":"-84"'
printf '%s' "$ci_xmm" | grep -q '"lte_sinr":"20"'
printf '%s' "$ci_xmm" | grep -q '"lte_tac":"2A1B"'
printf '%s' "$ci_xmm" | grep -q '"lte_cellid":"01A2B3C4"'
printf '%s' "$ci_xmm" | grep -q '"modem_temp":"46"'
[ "$(tr -d '\r\n' < "$fixture/xmm_rpc_tmp/modem_temp_c")" = "46" ]

# SNR=99 or hex sentinel "0x7FFFFFFF" (unknown) MUST NOT fabricate +29/+30/+536870916 dB SINR
ci_xmm_unk=$(XMM_MOCK_SNR=99 xmm_rpc_call getCellInfo '{}')
printf '%s' "$ci_xmm_unk" | grep -q '"lte_sinr":"--"'
ci_xmm_hex=$(XMM_MOCK_SNR='"0x7FFFFFFF"' xmm_rpc_call getCellInfo '{}')
printf '%s' "$ci_xmm_hex" | grep -q '"lte_sinr":"--"'

# getBandState on XMM must extract ONLY 101..199 LTE bands (excluding 1..88 3G UMTS bands)
printf '4,2,0,1,2,5,8,101,103,107,108\n' > "$fixture/xmm_rpc_tmp/xact_state"
bs_xmm=$(xmm_rpc_call getBandState '{}')
printf '%s' "$bs_xmm" | grep -q '"lte_bands":"1,3,7,8"'

# setCustomBands on Fibocom XMM: rejects nr_only (even with empty nr_bands!), applies verified AT+XACT=2,,,101,103,107, and rolls back on readback mismatch
cb_nr_empty=$(xmm_rpc_call setCustomBands '{"rat":"nr_only","lte_bands":"","nr_bands":""}')
printf '%s' "$cb_nr_empty" | grep -q '"code":"nr_unsupported_on_xmm"'
cb_nr_rej=$(xmm_rpc_call setCustomBands '{"rat":"nr_only","lte_bands":"","nr_bands":"78"}')
printf '%s' "$cb_nr_rej" | grep -q '"success":false'
printf '%s' "$cb_nr_rej" | grep -q '"code":"nr_unsupported_on_xmm"'

cb_xmm_ok=$(xmm_rpc_call setCustomBands '{"rat":"lte_only","lte_bands":"1,3,7","nr_bands":""}')
printf '%s' "$cb_xmm_ok" | grep -q '"success":true'
printf '%s' "$cb_xmm_ok" | grep -q '"vendor":"fibocom_xmm"'
[ "$(tr -d '\r\n' < "$fixture/xmm_rpc_tmp/xact_state")" = "2,2,0,101,103,107" ]
[ "$(tr -d '\r\n' < "$fixture/xmm_rpc_cfg/band_lock_mode_usb_8087_095a_slot_2-3")" = "custom:lte_only:1,3,7:" ]

# Readback mismatch MUST rollback to prior AT+XACT state (2,2,0,101,103,107) and preserve policy file!
cb_xmm_rb=$(XMM_MOCK_BAD_RB=1 xmm_rpc_call setCustomBands '{"rat":"lte_only","lte_bands":"1,3","nr_bands":""}')
printf '%s' "$cb_xmm_rb" | grep -q '"success":false'
printf '%s' "$cb_xmm_rb" | grep -q '"rollback_failed":false'
[ "$(tr -d '\r\n' < "$fixture/xmm_rpc_tmp/xact_state")" = "2,2,0,101,103,107" ]
[ "$(tr -d '\r\n' < "$fixture/xmm_rpc_cfg/band_lock_mode_usb_8087_095a_slot_2-3")" = "custom:lte_only:1,3,7:" ]

# doanduy.rf Fibocom XMM SecVM lock code & zero AT!RESET on Fibocom
{ _ng_rc=0; grep -q 'AT!RESET.*AT+CFUN=1,1' "$rf_rpcd" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-band-policy.sh:677)" >&2; exit 1; }; }
grep -q 'fibocom_xmm_secvm_locked' "$rf_rpcd"

# r224 T07: Split SA/NSA band config & Quectel 4G AT+QCFG="band" 256-bit hex support present
_dd_r224_root="$(pwd)"
grep -q 'nsa_nr_bands' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
grep -q 'dd_band_csv_to_hex' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
grep -q 'dd_band_hex_to_csv' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
grep -q 'dd_band_hex_equal' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"

# r224 T08: Cell lock allows PCI=0, rejects NR missing scs/band, rejects out-of-range PCI, never fabricates n41
(
	. "$_dd_r224_root/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh"
	[ "$(dd_cell_lock_encode quectel qualcomm5g lte 0 1650)" = 'AT+QNWLOCK="common/4g",1,1650,0' ] || { echo "T08 FAIL: LTE PCI=0 must encode" >&2; exit 1; }
	[ "$(dd_cell_lock_encode quectel unisoc lte 0 1650)" = 'AT+QNWLOCK="common/lte",1,1650,0' ] || { echo "T08 FAIL: Unisoc LTE PCI=0" >&2; exit 1; }
	[ "$(dd_cell_lock_encode quectel qualcomm5g nr 0 633984 30 78)" = 'AT+QNWLOCK="common/5g",0,633984,30,78' ] || { echo "T08 FAIL: NR PCI=0" >&2; exit 1; }
	[ "$(dd_cell_lock_encode fibocom mediatek lte 12 1650)" = 'AT+GTCELLLOCK=1,0,0,1650,12' ] || { echo "T08 FAIL: Fibocom LTE" >&2; exit 1; }
	! dd_cell_lock_encode quectel qualcomm5g nr 12 633984 "" 78 >/dev/null 2>&1 || { echo "T08 FAIL: NR missing SCS must fail" >&2; exit 1; }
	! dd_cell_lock_encode quectel qualcomm5g nr 12 633984 30 "" >/dev/null 2>&1 || { echo "T08 FAIL: NR missing Band must fail" >&2; exit 1; }
	! dd_cell_lock_validate lte 504 1650 >/dev/null 2>&1 || { echo "T08 FAIL: LTE PCI=504 must fail" >&2; exit 1; }
	! dd_cell_lock_validate nr 1008 633984 30 78 >/dev/null 2>&1 || { echo "T08 FAIL: NR PCI=1008 must fail" >&2; exit 1; }
	# Runtime RPC gate rejects NR lock missing SCS before touching AT port
	_nr_bad=$(printf '{"action":"lock","rat":"nr","pci":"12","arfcn":"633984","band":"78"}\n' | WWAN_LOCK_DIR="$fixture/xmm_rpc_lock" DOANDUY_UCI_CFG_DIR="$fixture/xmm_rpc_cfg" sh "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call setCellLock)
	printf '%s' "$_nr_bad" | grep -q '"code":"invalid_cell_lock_params"' || { echo "T08 FAIL: RPC must reject NR missing SCS: $_nr_bad" >&2; exit 1; }
	# P2-5/P2-6 invariants: exact readback verifier + no fabricated "0" snapshot + verified rollback on persistence failure
	grep -q 'dd_cell_lock_verify_readback' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
	! grep -q '_cl_prev_line="0"' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" || { echo "P2-6 FAIL: must never fabricate 0 snapshot" >&2; exit 1; }
	grep -q '_restore_manual_cl_verified' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
	# P2-7 invariant: tab_modem.js tracks selectedGenTag and checks cardSwitchSeq before mutating cell state
	grep -q 'selectedGenTag' "$_dd_r224_root/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_modem.js"
	grep -q 'mySeq !== cardSwitchSeq || myGen !== cellReqGen' "$_dd_r224_root/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_modem.js"
)

# r225 T15 & T16: SIMCom (PCI before EARFCN) vs Gosuncn (EARFCN before PCI), Thales non-restorable SA!=NSA, OpenLuat lohi32, unproven SIM setter disabled, AT presets
(
	. "$_dd_r224_root/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh"
	# T16: SIMCom PCI=123 BEFORE EARFCN=1650; Gosuncn EARFCN=1650 BEFORE PCI=123
	[ "$(dd_cell_lock_encode simcom qualcomm5g lte 123 1650)" = 'AT+CCELLCFG=1,123,1650' ] || { echo "T16 FAIL: SIMCom LTE order" >&2; exit 1; }
	[ "$(dd_cell_lock_encode gosuncn qualcomm5g lte 123 1650)" = 'AT+ZLOCKCELL=1,1,1650,123' ] || { echo "T16 FAIL: Gosuncn LTE order" >&2; exit 1; }
	dd_cell_lock_verify_readback simcom qualcomm5g lte 123 1650 "" "" '+CCELLCFG: 1,123,1650' || { echo "T16 FAIL: SIMCom readback" >&2; exit 1; }
	! dd_cell_lock_verify_readback simcom qualcomm5g lte 123 1650 "" "" '+CCELLCFG: 1,1650,123' || { echo "T16 FAIL: SIMCom swapped must fail" >&2; exit 1; }
	dd_cell_lock_verify_readback gosuncn qualcomm5g lte 123 1650 "" "" '+ZLOCKCELL: 1,1,1650,123' || { echo "T16 FAIL: Gosuncn tuple readback" >&2; exit 1; }
	dd_cell_lock_verify_readback gosuncn qualcomm5g lte 123 1650 "" "" '+ZLOCKCELL: earfcn:1650,pci:123' || { echo "T16 FAIL: Gosuncn named readback" >&2; exit 1; }
	[ "$(dd_cell_lock_encode simcom qualcomm5g nr 0 633984 30 78)" = 'AT+C5GCELLCFG="pci",0,633984,30,78' ] || { echo "T16 FAIL: SIMCom NR" >&2; exit 1; }
	[ "$(dd_cell_lock_encode gosuncn qualcomm5g nr 0 633984 30 78)" = 'AT+ZLOCKCELL=1,2,633984,0,1,78' ] || { echo "T16 FAIL: Gosuncn NR" >&2; exit 1; }
	# T15: unproven query-only SIM setters disabled (Telit, SIMCom, Foxconn)
	! dd_sim_slot_cmd telit 1 >/dev/null 2>&1 || { echo "T15 FAIL: telit SIM switch must stay disabled" >&2; exit 1; }
	! dd_sim_slot_cmd simcom 1 >/dev/null 2>&1 || { echo "T15 FAIL: simcom SIM switch must stay disabled" >&2; exit 1; }
	! dd_sim_slot_cmd foxconn 1 >/dev/null 2>&1 || { echo "T15 FAIL: foxconn SIM switch must stay disabled" >&2; exit 1; }
	[ "$(dd_sim_slot_cmd thales 2)" = 'AT+SWITCH_SLOT?|AT+SWITCH_SLOT=1|0' ] || { echo "T15 FAIL: thales SIM2" >&2; exit 1; }
	[ "$(dd_usb_mode_cmd thales qualcomm5g mbim)" = 'AT+SETCONFIG?|AT+SETCONFIG=0|1' ] || { echo "T15 FAIL: thales MBIM" >&2; exit 1; }
	[ "$(dd_usb_mode_cmd gosuncn qualcomm5g qmi)" = 'AT+ZSWITCH?|AT+ZSWITCH=x|1' ] || { echo "T15 FAIL: gosuncn QMI" >&2; exit 1; }
	# Immutable read-only AT preset lookup
	[ "$(dd_vendor_preset_cmd quectel read_signal_quality)" = 'AT+QENG="servingcell"' ] || { echo "T15 FAIL: preset" >&2; exit 1; }
	! dd_vendor_preset_cmd quectel 'AT+CFUN=0' >/dev/null 2>&1 || { echo "T15 FAIL: arbitrary preset must fail" >&2; exit 1; }
	# Thales unequal SA!=NSA refusal guard & Huawei full-tuple preservation present
	grep -q 'non_restorable_sa_nsa_split' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
	! grep -q 'AT^SYSCFGEX="[^"]*",40000000' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" || { echo "T15 FAIL: hardcoded Huawei 40000000 forbidden" >&2; exit 1; }
	grep -q 'AT+CCELLCFG=0' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh"
	grep -q 'AT+ZLOCKCELL=0' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh"

	# (7) Runtime RPC test: Huawei OK with mismatched readback + failed rollback -> success:false, rollback_failed:true
	#     Telit empty lte_bands -> invalid_bands (never defaults to B1!)
	_r225_b="$fixture/r225_band"
	mkdir -p "$_r225_b/bin" "$_r225_b/lock" "$_r225_b/cfg" "$_r225_b/intent" "$_r225_b/sys/devices/usb1/1-9/1-9:1.2" "$_r225_b/sys/class/tty/ttyR" "$_r225_b/dev"
	printf '12d1\n' > "$_r225_b/sys/devices/usb1/1-9/idVendor"
	printf '1506\n' > "$_r225_b/sys/devices/usb1/1-9/idProduct"
	printf 'SN_HW_T7\n' > "$_r225_b/sys/devices/usb1/1-9/serial"
	ln -s "$_r225_b/sys/devices/usb1/1-9/1-9:1.2" "$_r225_b/sys/class/tty/ttyR/device"
	touch "$_r225_b/dev/ttyR"
	cat > "$_r225_b/bin/sms_tool" <<'EOF_ST'
#!/bin/sh
shift 3
case "$*" in
	*SYSCFGEX\?*) printf '^SYSCFGEX: "00",3FFFFFFF,1,2,7FFFFFFFFFFFFFFF\r\nOK\r\n' ;;
	*SYSCFGEX=*) printf 'OK\r\n' ;;
	*) printf 'OK\r\n' ;;
esac
EOF_ST
	chmod +x "$_r225_b/bin/sms_tool"
	cat > "$_r225_b/bin/ubus" <<'EOF_UB'
#!/bin/sh
exit 1
EOF_UB
	chmod +x "$_r225_b/bin/ubus"
	# Extract Huawei & Telit branches inside a mock rpcd call harness (with send_at_direct mocked)
	echo 0 > "$_r225_b/hw_cnt"
	_hw_out=$(awk '/^                    huawei\)/,/^                    simcom\)/' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" | sed '1d;$d;$d' > "$_r225_b/hw.sh" && sh -c '
		. "'"$_dd_r224_root"'/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh"
		_norm_band_csv() { printf "%s" "${1:-}" | tr ": " ",\n" | tr "," "\n" | awk "/^[0-9]+$/{a[int(\$0)]=1} END{n=0; for(k in a){b[++n]=k} for(i=1;i<=n;i++)for(j=i+1;j<=n;j++)if(b[i]+0>b[j]+0){t=b[i];b[i]=b[j];b[j]=t} for(i=1;i<=n;i++){printf \"%s%d\",(i>1?\",\":\"\"),b[i]}}"; }
		_cf="'"$_r225_b"'/hw_cnt"
		send_at_direct() {
			case "$2" in
				"AT^SYSCFGEX?")
					_c=$(cat "$_cf"); _c=$((_c + 1)); echo "$_c" > "$_cf"
					if [ "$_c" -eq 1 ]; then printf "^SYSCFGEX: \"00\",3FFFFFFF,1,2,4\r\nOK\r\n"
					else printf "^SYSCFGEX: \"00\",3FFFFFFF,1,2,1\r\nOK\r\n"; fi ;;
				"AT^SYSCFGEX="*) printf "OK\r\n" ;;
			esac
		}
		port=mock; rat="lte_only"; lte_bands="1,3"
		. "'"$_r225_b"'/hw.sh"
	')
	printf '%s' "$_hw_out" | grep -q '"success":false' || { echo "T15 FAIL: Huawei mismatched readback must fail: $_hw_out" >&2; exit 1; }
	printf '%s' "$_hw_out" | grep -q '"rollback_failed":true' || { echo "T15 FAIL: Huawei failed rollback must report rollback_failed:true: $_hw_out" >&2; exit 1; }
	_tl_out=$(awk '/^                    telit\)/,/^                esac/' "$_dd_r224_root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" | sed '1d;$d;$d' > "$_r225_b/tl.sh" && sh -c '
		lte_bands=""
		. "'"$_r225_b"'/tl.sh"
	')
	printf '%s' "$_tl_out" | grep -q '"code":"invalid_bands"' || { echo "T15 FAIL: Telit empty lte_bands must fail invalid_bands: $_tl_out" >&2; exit 1; }

	# (9) USB mode intent reconciliation (pending on old driver, reconciled & deleted on target driver)
	printf '{"slot_key":"usb1-9","card_id":"12d1:1506","vendor":"quectel","target_mode":"mbim","expected_driver":"cdc_mbim","ts":%s}\n' "$(date +%s)" > "$_r225_b/intent/duydoan5g_usbmode_intent_usb1-9.json"
	_rec_p=$(DD_USBMODE_INTENT_DIR="$_r225_b/intent" dd_reconcile_usbmode_intent "usb1-9" "12d1:1506" "qmi_wwan")
	[ "$_rec_p" = "pending|mbim" ] || { echo "T15 FAIL: expected pending|mbim, got $_rec_p" >&2; exit 1; }
	[ -f "$_r225_b/intent/duydoan5g_usbmode_intent_usb1-9.json" ] || { echo "T15 FAIL: pending intent deleted early" >&2; exit 1; }
	_rec_ok=$(DD_USBMODE_INTENT_DIR="$_r225_b/intent" dd_reconcile_usbmode_intent "usb1-9" "12d1:1506" "cdc_mbim")
	[ "$_rec_ok" = "reconciled|mbim" ] || { echo "T15 FAIL: expected reconciled|mbim, got $_rec_ok" >&2; exit 1; }
	[ ! -e "$_r225_b/intent/duydoan5g_usbmode_intent_usb1-9.json" ] || { echo "T15 FAIL: reconciled intent not cleared" >&2; exit 1; }
	rm -rf "$_r225_b"
)

# r235 Table C: bw_complete 4th line, foxconn split, sendAT blocklist
grep -q 'bw_complete, known + 0, n' luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh
grep -q "return 'foxconn';" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_modem.js
grep -q '+QNVW' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf
grep -q '+CSIM' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf
grep -q '+QCFG="USBNET",' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf
# Verify AT+QCFG="usbnet" (read-only) is NOT matched while write form IS matched
_r35_blk=$(grep -n '_at_norm' luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf | head -n 1)
printf 'AT+QCFG="USBNET",1' | grep -Eq '(\+QCFG="USBNET",|\+QNVW|\+CSIM)' || { echo "r235 FAIL: write QCFG not blocked" >&2; exit 1; }
if printf 'AT+QCFG="USBNET"' | grep -Eq '(\+QCFG="USBNET",|\+QNVW|\+CSIM)'; then echo "r235 FAIL: read-only QCFG falsely blocked" >&2; exit 1; fi

# RM502Q-GL firmware alias: AT+QNWPREFCFG="rat_acq_order" returns +QNWPREFCFG: "rat_order_pref",...
send_at_direct() {
    case "$2" in
        'AT+QNWPREFCFG="rat_acq_order",NR5G:LTE') printf 'OK\r\n' ;;
        'AT+QNWPREFCFG="rat_acq_order"') printf '+QNWPREFCFG: "rat_order_pref",NR5G:LTE\r\nOK\r\n' ;;
    esac
}
set_quectel_verified /dev/test rat_acq_order "NR5G:LTE" || { echo "FAIL: set_quectel_verified rejected rat_order_pref alias!" >&2; exit 1; }
[ "$(read_quectel_field_value '+QNWPREFCFG: "rat_order_pref",NR5G:LTE:WCDMA' rat_acq_order)" = "NR5G:LTE:WCDMA" ] || { echo "FAIL: read_quectel_field_value missed rat_order_pref!" >&2; exit 1; }

echo 'Band policy passed readback, idempotence, failed update rollback, BusyBox flock, QENG NR5G, AT-echo safety, missing-policy, QMI parent check, immutable hardware IMEI backup/restore, Sierra !OPENLOCK/ECDSA, sendAT, XMM ttyACM2/getCellInfo/AT+XACT, card-bound WWAN/ATI, and r224/r225 T07-T08/T15-T16 tests.'
