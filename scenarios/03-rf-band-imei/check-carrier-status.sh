#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
rpc="$root/luci-app-doanduy-modem/root/usr/libexec/rpcd/modem_ctrl"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
sed -e '/^\. \/usr\/share\/libubox\/jshn.sh$/d' \
    -e '/^case "\$1" in$/,$d' \
    -e 's|/tmp/|$test_dir/|g' "$rpc" > "$test_dir/rpc"
DOANDUY_MODEM_VENDORS_LIB="$root/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh"
export DOANDUY_MODEM_VENDORS_LIB
. "$test_dir/rpc"
AT_LOCK="$test_dir/at.lock"
USB_VID=''
flock() { return 0; }
safe_at_query() {
	case "$2" in
		'AT+COPS?') printf '+COPS: 0,0,"Viettel",13\n' ;;
		'AT+QENG="servingcell"') printf '%s\n' "$qeng" ;;
		'AT+QCAINFO') printf '%s\n' "$qca" ;;
		'AT!GSTATUS?') printf '%s\n' "$sierra" ;;
		'AT+GTCAINFO?') printf '%s\n' "$fibocom" ;;
		'AT+GTCCINFO?') printf '%s\n' "$fibocom_serving" ;;
		*) : ;;
	esac
}

assert_equal() {
	[ "$1" = "$2" ] || { printf 'Expected [%s], got [%s]\n' "$2" "$1" >&2; exit 1; }
}

qeng='+QENG: "LTE","FDD",452,04,ABCD,220,1700,3,3,3,11,-99,-10,-66,15
+QENG: "NR5G-NSA",452,04,65535,-32768,-32768,-32768,0,41'
qca='+QCAINFO: "PCC",1700,100,"LTE BAND 3",1,220
+QCAINFO: "SCC",3000,100,"LTE BAND 7",2,230
+QCAINFO: "SCC",100,100,"LTE BAND 1",1,231'
read_rf_telemetry_cached quec1 /dev/null quectel "" "" 0
assert_equal "$C_RAT|$C_LTE_PRIMARY|$C_LTE_SECONDARY|$C_NR" 'LTE · NR chưa xác nhận|B3|B7|'

qeng='+QENG: "LTE","FDD",452,04,ABCD,220,1700,3,3,3,11,-99,-10,-66,15
+QENG: "NR5G-NSA",452,04,121,-105,15,-11,518400,41,12,1'
qca="$qca
+QCAINFO: \"SCC\",629000,12,\"NR5G BAND 78\",2,222"
read_rf_telemetry_cached quec2 /dev/null quectel "" "" 0
assert_equal "$C_RAT|$C_NR|$C_NR_SECONDARY" '5G NSA|n41|n78'
read_rf_telemetry_cached quec1 /dev/null quectel "" "" 0
assert_equal "$C_LTE_PRIMARY|$C_NR|$C_NR_SECONDARY" 'B3||'

sierra='System mode: ENDC            PS state: Attached
LTE band: B7                  LTE bw: 20 MHz
LTE SCC1 state:ACTIVE         LTE SCC1 band: B3
LTE SSC2 state: ACTIVE        LTE SSC2 band: B3
LTE SCC3 state:INACTIVE       LTE SCC3 band: B1
SCC1 NR5G band: n78           SCC1 NR5G bw: 50 MHz'
sierra_dash='System mode: LTE            PS state: Attached
LTE band: B3                  LTE bw: 20 MHz
PCC RxM RSRP: -82             RSRQ (dB): -10.6
SINR (dB): 8.2
NR5G RSRP (dBm): ---          NR5G RSRQ (dB): ---'
sierra_save="$sierra"; sierra="$sierra_dash"
read_rf_telemetry_cached sier_dash /dev/null sierra "" "" 0
assert_equal "$C_RSRP" '-82'
sierra="$sierra_save"
read_rf_telemetry_cached sier1 /dev/null sierra "" "" 0
assert_equal "$C_RAT|$C_LTE_PRIMARY|$C_LTE_SECONDARY|$C_NR" '5G NSA|B7|B3 + B3|n78'
sierra='System mode:   ENDC        	PS state:    Attached
LTE band:      B3     		LTE bw:      20 MHz
NR5G band:       No band	NR5G bw:         5 MHz
NR5G Rx chan:    510000		NR5G Tx chan:    510000
NR5G RSRP (dBm): -79		NR5G RSRQ (dB):  -11'
read_rf_telemetry_cached sier_0208 /dev/null sierra "" "" 0
assert_equal "$C_RAT|$C_LTE_PRIMARY|$C_LTE_SECONDARY|$C_NR" '5G NSA|B3||n41'

fibocom_serving='1,9,452,04,1,10,518400,20,501,25,86,45,55,50
2,9,452,04,1,11,629000,21,5078,25,86,45,55,50'
fibocom='+GTCAINFO:
1.LTE
PCC: 103,220,1700,100
SCC 1: 2,0,107,230,3000,100
SCC2: 1,0,101,231,100,100
2.NR
SCC1: 2,0,5078,233,629000,250'
read_rf_telemetry_cached fib1 /dev/null fibocom "" "" 0
assert_equal "$C_RAT|$C_LTE_PRIMARY|$C_LTE_SECONDARY|$C_NR|$C_NR_SECONDARY" '5G NSA|B3|B7|n1|n78'

read_rf_telemetry_cached other /dev/null generic "" "" 0
assert_equal "$C_RAT|$C_LTE_PRIMARY|$C_LTE_SECONDARY|$C_NR" 'NR chưa xác nhận|||'

# S01-4: Strip unsolicited URCs (+CNEMIU: 0, +CEREG:, ^MODE:) from AT+CGMM/ATI model parsing
safe_at_query() {
	case "$2" in
		'AT+COPS?') printf '+COPS: 0,0,"Viettel",13\n' ;;
		'AT+CGMM') printf '+CNEMIU: 0\r\n+CEREG: 1\r\nFM350-GL\r\nOK\r\n' ;;
		'AT+CGSN') printf '+CNEMIU: 0\r\n864284041234561\r\nOK\r\n' ;;
		*) : ;;
	esac
}
read_rf_telemetry_cached fib_urc /dev/null fibocom "" "" 1
assert_equal "$C_MODEL" 'FM350-GL'
assert_equal "$C_IMEI" '864284041234561'
assert_equal "$(extract_at_model "$(printf '+QIND: "csq",20,99\r\n^MODE: 5,4\r\n+CGMM: "FM350-GL"\r\nOK\r\n')")" 'FM350-GL'

# Intel XMM (L860-GL / L850-GL): secondary:B CA mapping, AT+XMCI=1 SNR=99 exclusion, AT+XLEC? BW enrichment, & /tmp/modem_temp_c
safe_at_query() {
	case "$2" in
		'AT+COPS?') printf '+COPS: 0,0,"Viettel",7\n' ;;
		'AT+GTCCINFO?'|'AT+GTCAINFO?'|'AT+GTSENRDTEMP=1') printf 'ERROR\n' ;;
		'AT+RSRP?') printf '+RSRP: 155,1650,-83,230,3100,-89\nOK\n' ;;
		'AT+RSRQ?') printf '+RSRQ: 155,1650,-9\nOK\n' ;;
		'AT+XMCI=1') printf '+XMCI: 4,452,04,"0x2A1B","0x01A2B3C4",155,1650,19650,95,57,22,99\nOK\n' ;;
		'AT+XLEC?') printf '+XLEC: 1,2,5,3\nOK\n' ;;
		'AT+MTSM=1') printf '+MTSM: 49\nOK\n' ;;
		*) : ;;
	esac
}
read_rf_telemetry_cached fib_xmm /dev/null fibocom "" "" 0
assert_equal "$C_RAT|$C_LTE_PRIMARY|$C_LTE_SECONDARY|$C_SINR|$C_TEMP" '4G LTE|B3|B7||49'
case "$C_EXTRA" in
	*"BW 20MHz+10MHz"*) ;;
	*) printf 'Expected XLEC BW in C_EXTRA, got [%s]\n' "$C_EXTRA" >&2; exit 1 ;;
esac
safe_at_query() {
	case "$2" in
		'AT+COPS?') printf '+COPS: 0,0,"Viettel",7\n' ;;
		'AT+GTCCINFO?'|'AT+GTCAINFO?'|'AT+GTSENRDTEMP=1') printf 'ERROR\n' ;;
		'AT+RSRP?') printf '+RSRP: 155,1650,-83\nOK\n' ;;
		'AT+XMCI=1') printf '+XMCI: 4,452,04,"0x2A1B","0x01A2B3C4",155,1650,19650,95,57,22,"0x7FFFFFFF"\nOK\n' ;;
		*) : ;;
	esac
}
read_rf_telemetry_cached fib_xmm_hex /dev/null fibocom "" "" 0
assert_equal "$C_SINR" ''
assert_equal "$(tr -d '\r\n' < "$test_dir/modem_temp_c")" '49'

# r229: Verify CA aggregated bandwidth MHz (Quectel 140 MHz, Sierra 70 MHz, Fibocom 40 MHz) & C_EXTRA BW tag
read_rf_telemetry_cached quec2 /dev/null quectel "" "" 0
assert_equal "$C_CA_BW" '140'
case "$C_EXTRA" in
	*"BW 140 MHz"*) ;;
	*) printf 'Expected BW 140 MHz in C_EXTRA, got [%s]\n' "$C_EXTRA" >&2; exit 1 ;;
esac
read_rf_telemetry_cached sier1 /dev/null sierra "" "" 0
assert_equal "$C_CA_BW" '70'
read_rf_telemetry_cached fib1 /dev/null fibocom "" "" 0
assert_equal "$C_CA_BW" '40'

# r229: Verify PCIe link speed/width parsing & expanded USB3 downgrade list + tab_modem.js syntax & CA UI
grep -q 'current_link_speed' "$rpc"
grep -q 'current_link_width' "$rpc"
grep -q 'RM551' "$rpc"
grep -q 'ca_total_bw_mhz' "$rpc"
tab_js="$root/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_modem.js"
if command -v node >/dev/null 2>&1; then
	node --check "$tab_js"
fi
grep -q 'ci.ca_carriers' "$tab_js"
grep -q 'ca_total_bw_mhz' "$tab_js"
grep -q 'callGetTrafficQuota' "$tab_js"
grep -q 'callRunNetDiag' "$tab_js"
grep -q 'callGetGnssInfo' "$tab_js"
grep -q 'callSoftBusRebind' "$tab_js"
grep -q 'callSaveCardNetConfig' "$tab_js"
grep -q 'dd_traffic_sample' "$rpc"

# r236: Dual-fixture Sierra EM9190 CA parsing (.1 explicit SCC1 n41 100MHz vs .13 ENDC No band + 5MHz dummy -> partial BW) + LTE-only negative test
_r236_s1=$(cat << 'EOF_S1'
System mode:   ENDC        	PS state:    Attached
LTE band:      B3     		LTE bw:      20 MHz
LTE Rx chan:   1700		LTE Tx chan: 19700
SCC1 NR5G band:       n41    	SCC1 NR5G bw:         100 MHz
SCC1 NR5G Rx chan:    510000
NR5G RSRP (dBm): -91		NR5G RSRQ (dB):  -11
EOF_S1
)
_r236_s1_out=$(dd_parse_ca_carriers sierra "$_r236_s1" | dd_ca_carriers_to_json)
assert_equal "$(printf '%s\n' "$_r236_s1_out" | sed -n '2p')" '120'
assert_equal "$(printf '%s\n' "$_r236_s1_out" | sed -n '4p')" '1|2|2'

_r236_s13=$(cat << 'EOF_S13'
System mode:   ENDC        	PS state:    Attached
LTE band:      B3     		LTE bw:      20 MHz
LTE Rx chan:   1700		LTE Tx chan: 19700
NR5G band:       No band	NR5G bw:         5 MHz
NR5G Rx chan:    510000		NR5G Tx chan:    510000
NR5G RSRP (dBm): -87		NR5G RSRQ (dB):  -11
EOF_S13
)
_r236_s13_out=$(dd_parse_ca_carriers sierra "$_r236_s13" | dd_ca_carriers_to_json)
assert_equal "$(printf '%s\n' "$_r236_s13_out" | sed -n '2p')" '20'
assert_equal "$(printf '%s\n' "$_r236_s13_out" | sed -n '3p')" 'B3 (20MHz) + n41'
assert_equal "$(printf '%s\n' "$_r236_s13_out" | sed -n '4p')" '0|1|2'

# LTE-only with stale NR5G Rx chan MUST NOT fabricate n41!
_r236_lte=$(cat << 'EOF_LTE'
System mode:   LTE         	PS state:    Attached
LTE band:      B3     		LTE bw:      20 MHz
LTE Rx chan:   1700		LTE Tx chan: 19700
NR5G band:       No band	NR5G bw:         5 MHz
NR5G Rx chan:    510000		NR5G Tx chan:    510000
NR5G RSRP (dBm): -87		NR5G RSRQ (dB):  -11
EOF_LTE
)
_r236_lte_out=$(dd_parse_ca_carriers sierra "$_r236_lte" | dd_ca_carriers_to_json)
assert_equal "$(printf '%s\n' "$_r236_lte_out" | sed -n '3p')" 'B3 (20MHz)'
assert_equal "$(printf '%s\n' "$_r236_lte_out" | sed -n '4p')" '1|1|1'

# Verify AT!NRINFO? Cell ID fallback accepts 0..1007 inside NR context
sms_rpc="$root/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
_nr_pci_snip=$(sed -n '/nr_pci=$(printf.*NR5G PCI:/,/^                    fi$/p' "$sms_rpc")
[ -n "$_nr_pci_snip" ] || { echo "r236 PCI FAIL: could not extract nr_pci snippet" >&2; exit 1; }
_run_nr_pci() { nrinfo="$1" nr_pci=""; eval "$_nr_pci_snip"; printf '%s' "$nr_pci"; }
assert_equal "$(_run_nr_pci "$(printf 'Connectivity Mode: NSA\nCell ID:         603\n')")" '603'
assert_equal "$(_run_nr_pci "$(printf 'Connectivity Mode: SA\nCell ID:         0\n')")" '0'
assert_equal "$(_run_nr_pci "$(printf 'Cell ID:         603\n')")" ''
assert_equal "$(_run_nr_pci "$(printf 'Connectivity Mode: NSA\nCell ID:         1008\n')")" ''

printf 'Carrier status passed (Quectel, Sierra dual-fixture r236, Fibocom, Intel XMM, r229/r230 CA BW/PCIe/traffic/pro UI, generic, URC-stripped model parsing, independent caches).\n'
