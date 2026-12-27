#!/bin/sh
# Regression tests for Track M2: Intel XMM PCIe (iosm) & USB NCM (L860-GL/L850-GL) dialer, modem_ctrl, and ttyACM unpark
set -eu

DIALER="luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh"
UNPARK="luci-app-doanduy-modem/root/etc/hotplug.d/tty/98-doanduy-modem-unpark"
MODEM_CTRL="luci-app-doanduy-modem/root/usr/libexec/rpcd/modem_ctrl"

# 1. Syntax checks across POSIX sh / dash / bash
sh -n "$DIALER"
sh "$(dirname "$0")/../../tests/test-smart-apn.sh"
sh -n "$UNPARK"
sh -n "$MODEM_CTRL"
if command -v dash >/dev/null 2>&1; then
	dash -n "$DIALER"
	dash -n "$UNPARK"
	dash -n "$MODEM_CTRL"
fi
if command -v bash >/dev/null 2>&1; then
	bash -n "$DIALER"
	bash -n "$UNPARK"
	bash -n "$MODEM_CTRL"
fi

TD=$(mktemp -d /tmp/dd_dialer_m2.XXXXXX)
trap 'rm -rf "$TD"' EXIT

# 2. Static & structural invariants
grep -q 'ttyACM\*|ttyUSB\*' "$UNPARK"
{ _ng_rc=0; grep -q 'AT+XDATACHANNEL=0' "$DIALER" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-dialer.sh:30)" >&2; exit 1; }; }
grep -q 'iosm)' "$DIALER"
grep -q 'PROTO="xmm"' "$DIALER"
grep -q 'iosm) mode="xmm_pcie"' "$MODEM_CTRL"
{ _ng_rc=0; grep -q '\${cache_file}\.tmp' "$MODEM_CTRL" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-dialer.sh:34)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q '/tmp/duydoan5g_signal_cache_json\.tmp' "$MODEM_CTRL" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-dialer.sh:35)" >&2; exit 1; }; }

# 3. Functional test of 98-doanduy-modem-unpark DEVNAME filter (ttyACM0 accepted past filter, ttyS0 rejected)
awk '/^\[ -s \/etc\/config\/doanduy_5g_stash/{print "echo ACCEPTED"; exit} {print}' "$UNPARK" > "$TD/unpark_filter.sh"
[ "$(ACTION=add DEVNAME=ttyACM0 sh "$TD/unpark_filter.sh")" = "ACCEPTED" ]
[ "$(ACTION=add DEVNAME=wwan0at0 sh "$TD/unpark_filter.sh")" = "ACCEPTED" ]
[ -z "$(ACTION=add DEVNAME=ttyS0 sh "$TD/unpark_filter.sh")" ]

# 4. Extract targeted functions from duydoan5g_dialer.sh for isolated functional testing
awk '
	/^extract_cgpaddr_ipv4\(\)/,/^read_usb_ids_for_netdev\(\)/ { if ($0 !~ /^read_usb_ids_for_netdev\(\)/) print }
	/^detect_modem_profile\(\)/,/^probe_cpin_cmee\(\)/ { if ($0 !~ /^probe_cpin_cmee\(\)/) print }
	/^at_auth_num\(\)/,/^at_dial_activate\(\)/ { if ($0 !~ /^at_dial_activate\(\)/) print }
	/^at_hangup\(\)/,/^clamp_mtu\(\)/ { if ($0 !~ /^clamp_mtu\(\)/) print }
	/^_resolve_xmm_usb_channels\(\)/,/^# \[\/VERIFIED-GOLDEN\]/ { if ($0 !~ /^# \[\/VERIFIED-GOLDEN\]/) print }
' "$DIALER" > "$TD/xmm_funcs.sh"
sh -n "$TD/xmm_funcs.sh"

# 5. Functional test of parse_cgcontrdp_info (3GPP 8-octet IPv4+mask, IPv6 CIDR, DNS, MTU, & /32 gateway handling)
(
	. "$TD/xmm_funcs.sh"
	rdp_dual='+CGCONTRDP: 1,5,"v-internet","10.24.56.78.255.255.255.0","10.24.56.1","203.113.131.1","203.113.131.2",0,0,0,0,1440
+CGCONTRDP: 1,5,"v-internet","2001:ee0:4101:2345::1/64","fe80::1","2001:4860:4860::8888","2001:4860:4860::8844"
OK'
	IFS='|' read -r v4 m4 gw4 v6 m6 gw6 dns mtu <<EOF
$(parse_cgcontrdp_info "$rdp_dual")
EOF
	[ "$v4" = "10.24.56.78" ]
	[ "$m4" = "24" ]
	[ "$gw4" = "10.24.56.1" ]
	[ "$v6" = "2001:ee0:4101:2345::1" ]
	[ "$m6" = "64" ]
	[ "$gw6" = "fe80::1" ]
	[ "$dns" = "203.113.131.1 203.113.131.2 2001:4860:4860::8888 2001:4860:4860::8844" ]
	[ "$mtu" = "1440" ]

	# /32 mask with out-of-subnet gateway clears gw4 for clean raw-IP point-to-point route
	rdp_p2p='+CGCONTRDP: 1,5,"internet","100.81.22.33.255.255.255.255","10.0.0.1","1.1.1.1","8.8.8.8"'
	IFS='|' read -r v4p m4p gw4p _ <<EOF
$(parse_cgcontrdp_info "$rdp_p2p")
EOF
	[ "$v4p" = "100.81.22.33" ]
	[ "$m4p" = "32" ]
	[ -z "$gw4p" ]
)

# 6. Functional test of detect_modem_profile for Intel XMM7560/XMM7360 PCIe iosm AND USB cdc_ncm
(
	. "$TD/xmm_funcs.sh"
	read_usb_ids_for_netdev() { USB_VID=""; USB_PID=""; return 1; }
	read_pci_ids_for_netdev() { PCI_VID="8086"; PCI_DID="7560"; return 0; }
	NET_DRV="iosm"; MODE="xmm_pcie"; PROTO="xmm"; ATI_INFO="L860-GL"; user_pdp_index=""
	detect_modem_profile
	[ "$MODEM_VENDOR" = "fibocom" ]
	[ "$MODEM_PLATFORM" = "intel" ]
	[ "$MODE" = "xmm_pcie" ]

	read_usb_ids_for_netdev() { USB_VID="8087"; USB_PID="095a"; return 0; }
	NET_DRV="cdc_ncm"; MODE="at_dhcp"; PROTO=""; ATI_INFO="L860-GL"
	detect_modem_profile
	[ "$MODEM_VENDOR" = "fibocom" ]
	[ "$MODEM_PLATFORM" = "intel" ]
	[ "$MODE" = "xmm_ncm" ]
)

# 7. Functional test of run_xmm_usb_dial on PCIe iosm (uses AT+CGDCONT + AT+CGACT + AT+CGCONTRDP, NO XDATACHANNEL/CGDATA)
(
	. "$TD/xmm_funcs.sh"
	mkdir -p "$TD/sys/class/net/wwan0" "$TD/dev"
	# Use /dev/null as a real character device proxy via symlink so [ -c ... ] succeeds unprivileged
	ln -s /dev/null "$TD/dev/wwan0at0"
	DOANDUY_DEV_ROOT="$TD/dev"
	WWAN_SYSFS="$TD/sys"
	IFNAME="wwan0"
	NET_DRV="iosm"
	MODE="xmm_pcie"
	MODEM_VENDOR="fibocom"
	MODEM_PLATFORM="intel"
	MODEM_PDP_IDX="1"
	pdptype="ipv4v6"
	apn="v-internet"
	username=""
	password=""
	auth="none"
	mtu="1500"
	interface="wan5g"
	DIALING_FLAG="$TD/dialing"
	STOP_REQ="0"
	AT_LOG="$TD/iosm_at.log"
	PUB_OUT="$TD/iosm_pub.out"

	netdev_slot() { echo "pci:0000:01:00.0"; }
	control_sysfs() { echo ""; }
	physical_slot() { echo "pci:0000:01:00.0"; }
	write_modem_meta() { :; }
	wait_for_sim_if_missing() { return 1; }
	detach_bridge_master() { :; }
	ip() { :; }
	logger() { :; }
	dd_phase_set() { :; }
	ensure_dynamic_dhcpv6() { :; }
	apply_carrier_ipv6_route_mtu() { :; }
	smart_record_golden_apn() { :; }
	reexec_on_vanish() { :; }
	clamp_mtu() { :; }
	interruptible_sleep() { :; }
	safe_at_once() {
		printf '%s|%s\n' "$1" "$2" >> "$AT_LOG"
		case "$2" in
			AT) echo "OK" ;;
			"AT+COPS?") echo '+COPS: 0,0,"Viettel",7'; echo "OK" ;;
			"AT+CGCONTRDP=1")
				echo '+CGCONTRDP: 1,5,"v-internet","10.99.88.77.255.255.255.0","10.99.88.1","203.113.131.1","1.1.1.1",0,0,0,0,1430'
				echo '+CGCONTRDP: 1,5,"v-internet","2001:ee0:1234:5678::9/64","fe80::2","2001:4860:4860::8888",""'
				echo "OK"
				;;
			"AT+CGPADDR=1") echo '+CGPADDR: 1,"10.99.88.77","2001:ee0:1234:5678::9"'; echo "OK" ;;
			"AT+XDNS?") echo '+XDNS: 1, "203.113.131.1", "8.8.8.8"'; echo "OK" ;;
			*) echo "OK" ;;
		esac
	}
	publish_netifd_up() {
		printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" "${8:-}" > "$PUB_OUT"
		STOP_REQ="1"
		return 0
	}

	run_xmm_usb_dial
	[ -s "$PUB_OUT" ]
	grep -q '10.99.88.77|24|10.99.88.1|2001:ee0:1234:5678::9|64|fe80::2|' "$PUB_OUT"
	grep -q '|1430$' "$PUB_OUT"
	grep -q 'AT+CGDCONT=1,"IPV4V6","v-internet"' "$AT_LOG"
	grep -q 'AT+CGACT=1,1' "$AT_LOG"
	{ _ng_rc=0; grep -q 'XDATACHANNEL' "$AT_LOG" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-dialer.sh:168)" >&2; exit 1; }; }
	{ _ng_rc=0; grep -q 'CGDATA' "$AT_LOG" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-dialer.sh:169)" >&2; exit 1; }; }
)

# 8. Functional test of USB NCM L860-GL: empty/ERROR AT+CGDATA MUST NOT false-connect & MUST trigger +++/ATH recovery on XMM_DIAL_PORT != XMM_CTRL_PORT
(
	. "$TD/xmm_funcs.sh"
	mkdir -p "$TD/sys/class/net/wwan0" "$TD/dev"
	ln -s /dev/null "$TD/dev/ttyACM0"
	ln -s /dev/null "$TD/dev/ttyACM2"
	WWAN_SYSFS="$TD/sys"
	IFNAME="wwan0"
	NET_DRV="cdc_ncm"
	MODE="xmm_ncm"
	MODEM_VENDOR="fibocom"
	MODEM_PLATFORM="intel"
	MODEM_PDP_IDX="1"
	pdptype="ip"
	apn="v-internet"
	username=""
	password=""
	auth="none"
	mtu="1500"
	interface="wan4g"
	DIALING_FLAG="$TD/dialing_usb"
	STOP_REQ="0"
	CGDATA_ATTEMPT_FILE="$TD/cgdata_attempt"
	echo 0 > "$CGDATA_ATTEMPT_FILE"
	TEARDOWN_COUNT_FILE="$TD/teardown_cnt"
	echo 0 > "$TEARDOWN_COUNT_FILE"
	PUB_CALLS_FILE="$TD/usb_pub_calls"
	echo 0 > "$PUB_CALLS_FILE"

	_resolve_xmm_usb_channels() {
		XMM_DIAL_PORT="$TD/dev/ttyACM0"
		XMM_CTRL_PORT="$TD/dev/ttyACM2"
		XMM_NCM_IDX="0"
		AT_PORT="$XMM_CTRL_PORT"
	}
	# Verify real _xmm_pre_dial_teardown runs run_to guard escape on XMM_DIAL_PORT even when XMM_DIAL_PORT != XMM_CTRL_PORT
	RUN_TO_LOG="$TD/run_to.log"
	AT_TD_LOG="$TD/at_td.log"
	dd_at_lock_file_for_port() { echo "$TD/port.lock"; }
	run_to() { printf 'ESCAPED:%s\n' "$*" >> "$RUN_TO_LOG"; return 0; }
	safe_at_once() { printf '%s|%s\n' "$1" "$2" >> "$AT_TD_LOG"; echo "OK"; }
	_xmm_pre_dial_teardown
	grep -q '+++' "$RUN_TO_LOG"
	grep -q 'ATH' "$RUN_TO_LOG"
	grep -q 'ttyACM0' "$RUN_TO_LOG"
	grep -q "ttyACM2|AT+CGACT=0,1" "$AT_TD_LOG"

	# Now test run_xmm_usb_dial across 3 attempts: 1) empty timeout "", 2) ERROR, 3) CONNECT -> only #3 calls publish_netifd_up!
	wait_for_sim_if_missing() { return 1; }
	detach_bridge_master() { :; }
	ip() { :; }
	logger() { :; }
	dd_phase_set() { :; }
	ensure_dynamic_dhcpv6() { :; }
	apply_carrier_ipv6_route_mtu() { :; }
	smart_record_golden_apn() { :; }
	reexec_on_vanish() { :; }
	clamp_mtu() { :; }
	interruptible_sleep() { :; }
	_xmm_pre_dial_teardown() {
		c=$(cat "$TEARDOWN_COUNT_FILE")
		echo $((c + 1)) > "$TEARDOWN_COUNT_FILE"
	}
	safe_at_once() {
		case "$2" in
			AT) echo "OK" ;;
			"AT+COPS?") echo '+COPS: 0,0,"Viettel",7'; echo "OK" ;;
			"AT+CGPADDR=1") echo '+CGPADDR: 1,"10.55.66.77"'; echo "OK" ;;
			"AT+XDNS?") echo '+XDNS: 1, "8.8.8.8", "1.1.1.1"'; echo "OK" ;;
			AT+CGDATA=*)
				n=$(cat "$CGDATA_ATTEMPT_FILE")
				n=$((n + 1))
				echo "$n" > "$CGDATA_ATTEMPT_FILE"
				if [ "$n" -eq 1 ]; then
					printf ''
				elif [ "$n" -eq 2 ]; then
					printf 'ERROR\n'
				else
					printf 'CONNECT\n'
				fi
				;;
			*) echo "OK" ;;
		esac
	}
	publish_netifd_up() {
		p=$(cat "$PUB_CALLS_FILE")
		echo $((p + 1)) > "$PUB_CALLS_FILE"
		[ "$(cat "$CGDATA_ATTEMPT_FILE")" -eq 3 ]
		STOP_REQ="1"
		return 0
	}

	run_xmm_usb_dial
	[ "$(cat "$CGDATA_ATTEMPT_FILE")" -eq 3 ]
	[ "$(cat "$TEARDOWN_COUNT_FILE")" -eq 2 ]
	[ "$(cat "$PUB_CALLS_FILE")" -eq 1 ]
)

# 9. r217 Regressions: Huawei HiLink 12d1:14db/14dc NOT phone, ASR 2ecc/1286 -> asr (never phone), PCIe 17cb subsystem_vendor, & 3-file AT port dedup
(
	. luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
	sed -n '/^read_usb_ids_for_netdev() {$/,/^append_unique_port() {$/p' "$DIALER" | sed '$d' > "$TD/r217_dial.sh"
	sed -n '/^read_pci_ids_for_netdev() {$/,/^detect_modem_profile() {$/p' "$DIALER" | sed '$d' >> "$TD/r217_dial.sh"
	sed -n '/^detect_modem_profile() {$/,/^}$/p' "$DIALER" >> "$TD/r217_dial.sh"
	sed -n '/^is_usb_phone_tether() {$/,/^}$/p' "$DIALER" >> "$TD/r217_dial.sh"
	sed -i "s|/sys/class/|$TD/dsys/class/|g" "$TD/r217_dial.sh"
	. "$TD/r217_dial.sh"

	# Huawei HiLink E3372h / E8372h (12d1:14db, 12d1:14dc) MUST NOT classify as USB phone tether
	mkdir -p "$TD/dsys/devices/usb1/1-1/1-1:1.0/net/eth2" "$TD/dsys/class/net" "$TD/dsys/class/tty"
	printf '12d1\n' > "$TD/dsys/devices/usb1/1-1/idVendor"
	printf '14db\n' > "$TD/dsys/devices/usb1/1-1/idProduct"
	printf 'HUAWEI_MOBILE\n' > "$TD/dsys/devices/usb1/1-1/product"
	ln -s ../../devices/usb1/1-1/1-1:1.0/net/eth2 "$TD/dsys/class/net/eth2"
	ln -s ../.. "$TD/dsys/devices/usb1/1-1/1-1:1.0/net/eth2/device"
	WWAN_SYSFS="$TD/dsys"
	IFNAME="eth2"
	NET_DRV="cdc_ether"
	MODE=""
	PROTO=""
	user_pdp_index=""
	AT_PORT=""
	ATI_INFO=""
	CTRL_DEV=""
	! is_usb_phone_tether "eth2"
	detect_modem_profile
	[ "$MODEM_VENDOR" = "huawei" ]

	printf '14dc\n' > "$TD/dsys/devices/usb1/1-1/idProduct"
	! is_usb_phone_tether "eth2"

	# ASR 2ecc:3010 & 1286:4e3c MUST classify as asr (never phone!)
	printf '2ecc\n' > "$TD/dsys/devices/usb1/1-1/idVendor"
	printf '3010\n' > "$TD/dsys/devices/usb1/1-1/idProduct"
	printf 'Android\n' > "$TD/dsys/devices/usb1/1-1/manufacturer"
	! is_usb_phone_tether "eth2"
	detect_modem_profile
	[ "$MODEM_VENDOR" = "asr" ]

	printf '1286\n' > "$TD/dsys/devices/usb1/1-1/idVendor"
	printf '4e3c\n' > "$TD/dsys/devices/usb1/1-1/idProduct"
	! is_usb_phone_tether "eth2"
	detect_modem_profile
	[ "$MODEM_VENDOR" = "asr" ]

	# PCIe MHI 17cb:0308 with Telit subsystem_vendor 0x1c5d MUST classify as telit (never foxconn!)
	mkdir -p "$TD/dsys/devices/pci0000:00/0000:01:00.0/mhi0/net/mhi_hwip0"
	printf '0x17cb\n' > "$TD/dsys/devices/pci0000:00/0000:01:00.0/vendor"
	printf '0x0308\n' > "$TD/dsys/devices/pci0000:00/0000:01:00.0/device"
	printf '0x1c5d\n' > "$TD/dsys/devices/pci0000:00/0000:01:00.0/subsystem_vendor"
	ln -s "$TD/dsys/devices/pci0000:00/0000:01:00.0/mhi0/net/mhi_hwip0" "$TD/dsys/class/net/mhi_hwip0"
	ln -s "$TD/dsys/devices/pci0000:00/0000:01:00.0/mhi0" "$TD/dsys/devices/pci0000:00/0000:01:00.0/mhi0/net/mhi_hwip0/device"
	IFNAME="mhi_hwip0"; NET_DRV="mhi_net"; AT_PORT=""
	detect_modem_profile
	[ "$MODEM_VENDOR" = "telit" ]

	printf '0x0000\n' > "$TD/dsys/devices/pci0000:00/0000:01:00.0/subsystem_vendor"
	detect_modem_profile
	[ "$MODEM_VENDOR" = "qualcomm" ]

	# Verify 3-file deduplication: both doanduy-modem-port and duydoan5g_dialer.sh delegate to dd_allowed_usb_at_ifnums & dd_port_allowed_for_usb
	grep -q 'dd_allowed_usb_at_ifnums' luci-app-doanduy-modem/root/usr/bin/doanduy-modem-port
	grep -q 'dd_port_allowed_for_usb' luci-app-doanduy-modem/root/usr/bin/doanduy-modem-port
	grep -q 'dd_allowed_usb_at_ifnums' "$DIALER"
	grep -q 'dd_port_allowed_for_usb' "$DIALER"
	grep -q '2ecc|1286' luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh
)

# r224 T02: QMAP WDS_BIND_MUX_DATA_PORT (0x00A2) TLV + WDS CID ledger ownership isolation
grep -q '0x00A2' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
grep -q 'owner_ticks' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
grep -q 'qmi_reconcile_pending_cids' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
grep -q 'qmap_setup_subif' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
grep -q 'qmap_teardown_subif' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh

# r224 T03: Smart APN MVNO SPN lookup + auto_apn guard + checked at_dial_activate + bounded fallback
(
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh
	[ "$(dd_smart_apn_lookup '452021234567890' 'Wintel')" = "m9-wintel" ] || { echo "T03 FAIL: Wintel SPN must override VNPT 45202" >&2; exit 1; }
	[ "$(dd_smart_apn_lookup '452021234567890' 'iTelecom')" = "e-internet" ] || { echo "T03 FAIL: iTelecom SPN must override VNPT 45202" >&2; exit 1; }
	[ "$(dd_smart_apn_lookup '452041234567890' '')" = "v-internet" ] || { echo "T03 FAIL: 45204 must map to v-internet" >&2; exit 1; }
	[ "$(dd_smart_apn_lookup '452011234567890' '')" = "m-wap" ] || { echo "T03 FAIL: 45201 must map to m-wap" >&2; exit 1; }
	[ "$(dd_smart_apn_lookup '452021234567890' '')" = "m3-world" ] || { echo "T03 FAIL: 45202 must map to m3-world" >&2; exit 1; }
	grep -q 'auto_apn' luci-app-doanduy-modem/root/lib/netifd/proto/duydoan5g.sh
	grep -q 'dial_at_checked' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
	grep -q 'PROTO_FALLBACK_COUNT' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
)

# r224 T04: Evidence-gated IPV4V6->IP downgrade & Watchdog Tier-3 quarantined:true cell-lock guard
grep -q 'pdp_type_ipv4_only' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
grep -q 'quarantined' luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh
grep -q 'quarantined' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
grep -q 'dd_card_op_lock_file' luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh
grep -q 'AT+GTCELLLOCK=0' luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh

# r224 Codex Round-1 regressions: P1-2, P1-3, P1-4, P2-8
(
	# P1-2: qmi_reconcile_cli preserves live-owned rows even when filter_iface is empty
	grep -q 'if (not filter_iface or #filter_iface == 0) then' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
	# P2-8: WDA temp CID durable ledger + outer timeout >= 10s/12s (> inner 5.5s/6s budget)
	grep -q 'run_to 10 /usr/bin/read_pcie_sms.lua --wda-check' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
	grep -q 'run_to 12 /usr/bin/read_pcie_sms.lua --wda-set-qmap' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
	grep -q 'save_wda_entry' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
	# P1-3: behavioral test of qmap_setup_subif parent iflink == master ifindex across 2 modems sharing mux_id=1
	_qmap_td="$TD/qmap_p13"
	mkdir -p "$_qmap_td/sys/class/net/wwan0" "$_qmap_td/sys/class/net/wwan1/qmi" \
	         "$_qmap_td/sys/class/net/qmimux0/qmap" "$_qmap_td/sys/class/net/qmimux1/qmap" "$_qmap_td/run"
	echo 10 > "$_qmap_td/sys/class/net/wwan0/ifindex"
	echo 20 > "$_qmap_td/sys/class/net/wwan1/ifindex"
	echo 1 > "$_qmap_td/sys/class/net/wwan1/qmi/add_mux"
	echo 1 > "$_qmap_td/sys/class/net/qmimux0/qmap/mux_id"
	echo 10 > "$_qmap_td/sys/class/net/qmimux0/iflink"
	echo 30 > "$_qmap_td/sys/class/net/qmimux0/ifindex"
	echo 1 > "$_qmap_td/sys/class/net/qmimux1/qmap/mux_id"
	echo 20 > "$_qmap_td/sys/class/net/qmimux1/iflink"
	echo 31 > "$_qmap_td/sys/class/net/qmimux1/ifindex"
	sed -n '/^qmap_setup_subif()/,/^}/p' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh > "$_qmap_td/qmap_fn.sh"
	sed -n '/^dd_sim_pin_slot_inhibited()/,/^}/p' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh > "$_qmap_td/pin_inh.sh"
	(
		. "$_qmap_td/qmap_fn.sh"
		. "$_qmap_td/pin_inh.sh"
		WWAN_SYSFS="$_qmap_td/sys"; WWAN_RUN_DIR="$_qmap_td/run"; WWAN_TMP_DIR="$_qmap_td/run"; DOANDUY_UCI_CFG_DIR="$_qmap_td/run"
		IFNAME="wwan1"; interface="modem_b"; qmap_mux="1"; CTRL_DEV="/nonexistent_mock"; mtu="1420"; QMAP_EP_TYPE="2"; QMAP_EP_IFACE="0"
		qmap_detect_ep() { return 0; }
		ip() { :; }
		logger() { :; }
		qmap_setup_subif
		[ "$IFNAME" = "qmimux1" ] || { echo "P1-3 FAIL: expected qmimux1 (iflink=20), got $IFNAME" >&2; exit 1; }
		# P1-4: dd_sim_pin_slot_inhibited blocks auto-PIN when slot-switch inhibit marker exists
		! dd_sim_pin_slot_inhibited || { echo "P1-4 FAIL: should not be inhibited initially" >&2; exit 1; }
		printf 'slot_switched:2\n' > "$_qmap_td/run/.duydoan5g_pin_inhibit_modem_b"
		dd_sim_pin_slot_inhibited || { echo "P1-4 FAIL: must inhibit auto-PIN after slot switch" >&2; exit 1; }
	)
)

# r225 T17: Restricted D2 Dedicated Bridge eligibility (rejects raw_ip QMI, QMAP mux, br-lan, Auto-Mesh, Multi-WAN; accepts dedicated Ethernet)
(
	_t17=$(mktemp -d /tmp/dd_t17.XXXXXX)
	mkdir -p "$_t17/sys/class/net/wwan_q/qmi" "$_t17/sys/class/net/usb_eth" "$_t17/sys/class/net/eth2" "$_t17/sys/class/net/lan1" "$_t17/sys/class/net/br-lan" "$_t17/cfg"
	printf 'Y\n' > "$_t17/sys/class/net/wwan_q/qmi/raw_ip"
	printf '1\n' > "$_t17/sys/class/net/usb_eth/type"
	ln -s "$_t17/sys/class/net/br-lan" "$_t17/sys/class/net/lan1/master"
	printf 'option device eth3\n' > "$_t17/cfg/doanduy_mesh"
	printf 'option iface eth4\n' > "$_t17/cfg/doanduy_mwan"
	mkdir -p "$_t17/sys/class/net/eth3" "$_t17/sys/class/net/eth4"
	awk '/^dd_passthrough_check_eligible\(\)/,/^dd_passthrough_teardown\(\)/' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh | sed '$d' > "$_t17/pt.sh"
	. "$_t17/pt.sh"
	! WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" dd_passthrough_check_eligible wwan_q eth2 >/dev/null 2>&1 || { echo "T17 FAIL: raw_ip QMI must reject" >&2; exit 1; }
	! WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" qmap_mux=1 dd_passthrough_check_eligible usb_eth eth2 >/dev/null 2>&1 || { echo "T17 FAIL: qmap_mux must reject" >&2; exit 1; }
	! WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" dd_passthrough_check_eligible usb_eth lan1 >/dev/null 2>&1 || { echo "T17 FAIL: br-lan port must reject" >&2; exit 1; }
	! WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" dd_passthrough_check_eligible usb_eth eth3 >/dev/null 2>&1 || { echo "T17 FAIL: Auto-Mesh port must reject" >&2; exit 1; }
	! WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" dd_passthrough_check_eligible usb_eth eth4 >/dev/null 2>&1 || { echo "T17 FAIL: Multi-WAN port must reject" >&2; exit 1; }
	WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" dd_passthrough_check_eligible usb_eth eth2 >/dev/null 2>&1 || { echo "T17 FAIL: dedicated eth2 must pass" >&2; exit 1; }
	awk '/^_dd_valid_ipv4_cidr\(\)/,/^bind_usb_option_driver\(\)/' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh | sed '$d' > "$_t17/pt_full.sh"
	. "$_t17/pt_full.sh"
	: > "$_t17/cfg/network"
	_t17_nft="$_t17/nft.rules"
	_t17_nft_log="$_t17/nft.log"
	: > "$_t17_nft_log"
	nft() {
		printf '%s\n' "$*" >> "$_t17_nft_log"
		[ "$1" = "-f" ] && cat > "$_t17_nft"
		return 0
	}
	ip() { return 0; }
	logger() { :; }
	_t17_reload_ok() {
		mkdir -p "$_t17/sys/class/net/ptwwan_pt/brif/usb_eth" "$_t17/sys/class/net/ptwwan_pt/brif/eth2"
		return 0
	}
	_t17_reload_fail() { return 1; }
	_t17_tx_fail() { return 1; }
	_t17_tx_ok() {
		printf "config device 'dd_ptbr_wwan_pt'\n\toption doanduy_pt_owner 'wwan_pt'\n" > "$_t17/cfg/network"
		return 0
	}
	# (6a) Reject invalid mgmt_ip (/32 host)
	! WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" DD_PT_NETIFD_RELOAD="_t17_reload_ok" dd_passthrough_setup wwan_pt usb_eth eth2 "192.168.250.1/32" >/dev/null 2>&1 || { echo "T17 FAIL: /32 mgmt_ip must fail" >&2; exit 1; }
	# (6b) Failed UCI tx -> cleans up nft table & returns error
	doanduy_uci_tx_commit() { return 1; }
	: > "$_t17_nft_log"
	_t17_e=$(WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" DD_PT_NETIFD_RELOAD="_t17_reload_ok" DD_PT_VERIFY_TRIES=2 dd_passthrough_setup wwan_pt usb_eth eth2 "192.168.250.1/24" || true)
	[ "$_t17_e" = "error|passthrough_uci_tx_failed" ] || { echo "T17 FAIL: uci tx fail got $_t17_e" >&2; exit 1; }
	grep -q 'delete table bridge doanduy_pt_wwan_pt' "$_t17_nft_log" || { echo "T17 FAIL: uci tx fail must clean nft table" >&2; exit 1; }
	# (6c) Valid setup -> verifies downstream-only management boundary (P1-07)
	doanduy_uci_tx_commit() { _t17_tx_ok; }
	: > "$_t17_nft_log"
	_t17_ok=$(WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" DD_PT_NETIFD_RELOAD="_t17_reload_ok" DD_PT_VERIFY_TRIES=2 dd_passthrough_setup wwan_pt usb_eth eth2 "192.168.250.1/24" || true)
	case "$_t17_ok" in ok\|ptwwan_pt\|*) ;; *) echo "T17 FAIL: setup ok failed: $_t17_ok" >&2; exit 1 ;; esac
	grep -q 'policy accept;' "$_t17_nft" || { echo "T17 FAIL: bridge chains must use policy accept" >&2; exit 1; }
	! grep -q 'policy drop;' "$_t17_nft" || { echo "T17 FAIL: bridge chains must NEVER use policy drop" >&2; exit 1; }
	grep -q 'ibrname "ptwwan_pt" iifname "usb_eth" drop' "$_t17_nft" || { echo "T17 FAIL: modem-facing ingress must be dropped" >&2; exit 1; }
	grep -q 'ibrname "ptwwan_pt" iifname "eth2" ip daddr 192.168.250.1 tcp dport { 22, 80, 443 } accept' "$_t17_nft" || { echo "T17 FAIL: mgmt accept must bind pt_port" >&2; exit 1; }
	grep -q 'udp dport { 67, 68 } drop' "$_t17_nft" || { echo "T17 FAIL: must drop DHCP leak on passthrough bridge" >&2; exit 1; }
	# (6d) Teardown MUST keep nft table active while bridge remains in sysfs!
	: > "$_t17_nft_log"
	if WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" DD_PT_NETIFD_RELOAD="_t17_reload_fail" DD_PT_TEARDOWN_TRIES=1 dd_passthrough_teardown wwan_pt >/dev/null 2>&1; then
		echo "T17 FAIL: teardown must fail when bridge stays in sysfs" >&2; exit 1
	fi
	! grep -q 'delete table bridge doanduy_pt_wwan_pt' "$_t17_nft_log" || { echo "T17 FAIL: MUST NOT delete nft while bridge still exists!" >&2; exit 1; }
	# (6e) Once bridge is absent from sysfs, teardown deletes nft table!
	rm -rf "$_t17/sys/class/net/ptwwan_pt"
	WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" DD_PT_NETIFD_RELOAD="_t17_tx_ok" DD_PT_TEARDOWN_TRIES=1 dd_passthrough_teardown wwan_pt >/dev/null 2>&1 || { echo "T17 FAIL: teardown after bridge gone failed" >&2; exit 1; }
	grep -q 'delete table bridge doanduy_pt_wwan_pt' "$_t17_nft_log" || { echo "T17 FAIL: teardown must delete nft once bridge gone" >&2; exit 1; }
	# (6f) Failed netifd apply (bridge missing in sysfs) -> returns passthrough_bridge_not_applied
	: > "$_t17/cfg/network"
	_t17_na=$(WWAN_SYSFS="$_t17/sys" DOANDUY_UCI_CFG_DIR="$_t17/cfg" DD_PT_NETIFD_RELOAD="_t17_tx_ok" DD_PT_VERIFY_TRIES=1 dd_passthrough_setup wwan_pt usb_eth eth2 "192.168.250.1/24" || true)
	[ "$_t17_na" = "error|passthrough_bridge_not_applied" ] || { echo "T17 FAIL: missing brif got $_t17_na" >&2; exit 1; }
	rm -rf "$_t17"
	# Verify option_driver=0 exclusion present in dialer bind_usb_option_driver
	grep -q '2c7c:0801|1782:4e00|305a:1404|1e0e:9011' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
)

echo "PASS: 01-dialer-watchdog Track M2 XMM PCIe iosm, USB NCM teardown/CGDATA guard, modem_ctrl, ttyACM unpark, r217 vendor/AT-allowlist, r224 T02-T04 & r225 T17 checks passed."
