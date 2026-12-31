#!/bin/sh
set -eu

dialer=luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
WWAN_SYSFS="$fixture/sys"
mkdir -p "$WWAN_SYSFS/class/net" "$WWAN_SYSFS/class/usbmisc" "$WWAN_SYSFS/class/wwan"
sed -n '/^physical_slot() {$/,/^detect_endpoint() {$/p' "$dialer" | sed '$d' > "$fixture/discovery.sh"
. "$fixture/discovery.sh"

is_real_wwan_netdev() { [ -d "$WWAN_SYSFS/class/net/$1" ]; }
netdev_driver() {
    case "$1" in wwan0) printf 'qmi_wwan\n' ;; wwan1|wwan2b) printf 'cdc_mbim\n' ;; *) printf 'mtk_t7xx\n' ;; esac
}

reject_control() {
    if resolve_netdev_from_ctrl "$1"; then
        echo "Unexpected WWAN match for $1 with device=$user_device" >&2
        exit 1
    fi
}

usb_card() {
    slot="$WWAN_SYSFS/devices/$1"
    port="$slot/$1:1.4"
    mkdir -p "$port/net/$2" "$port/usbmisc/$3"
    touch "$slot/idVendor" "$slot/idProduct"
    ln -s "$port" "$port/usbmisc/$3/device"
    ln -s "$port/net/$2" "$WWAN_SYSFS/class/net/$2"
    ln -s "$port/usbmisc/$3" "$WWAN_SYSFS/class/usbmisc/$3"
}

pci_card() {
    slot="$WWAN_SYSFS/devices/$1"
    mkdir -p "$slot/net/$2" "$slot/wwan/$3"
    touch "$slot/vendor" "$slot/device"
    ln -s "$slot/net/$2" "$WWAN_SYSFS/class/net/$2"
    ln -s "$slot/wwan/$3" "$WWAN_SYSFS/class/wwan/$3"
}

usb_card 1-2 wwan0 cdc-wdm7
usb_card 1-3 wwan1 cdc-wdm0
pci_card 0000:01:00.0 wwan2 wwan0mbim0
pci_card 0000:02:00.0 wwan3 wwan1mbim0

user_device=auto
[ "$(resolve_netdev_from_ctrl /dev/cdc-wdm7)" = wwan0 ]
[ "$(resolve_netdev_from_ctrl /dev/cdc-wdm0)" = wwan1 ]
[ "$(resolve_netdev_from_ctrl /dev/wwan0mbim0)" = wwan2 ]
[ "$(resolve_netdev_from_ctrl /dev/wwan1mbim0)" = wwan3 ]
user_device=usb:1-2
[ "$(resolve_netdev_from_ctrl /dev/cdc-wdm7)" = wwan0 ]
reject_control /dev/cdc-wdm0
user_device=/dev/cdc-wdm99
reject_control /dev/cdc-wdm7
user_device=pci:0000:02:00.0
reject_control /dev/wwan0mbim0
[ "$(resolve_netdev_from_ctrl /dev/wwan1mbim0)" = wwan3 ]

rm "$WWAN_SYSFS/class/net/wwan0"
user_device=auto
reject_control /dev/cdc-wdm7
mkdir -p "$WWAN_SYSFS/devices/0000:01:00.0/net/wwan2b"
ln -s "$WWAN_SYSFS/devices/0000:01:00.0/net/wwan2b" "$WWAN_SYSFS/class/net/wwan2b"
reject_control /dev/wwan0mbim0
user_device=wwan2
[ "$(resolve_netdev_from_ctrl /dev/wwan0mbim0)" = wwan2 ]

# Dialer auto-park / unpark (r163): hide proto=duydoan5g on NO_SIM or no-modem routers, restore on SIM insert
stash_lib="luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh"
unpark_hp="luci-app-doanduy-modem/root/etc/hotplug.d/tty/98-doanduy-modem-unpark"
[ -f "$stash_lib" ] && sh -n "$stash_lib"
[ -f "$unpark_hp" ] && sh -n "$unpark_hp"
if command -v uci >/dev/null 2>&1; then
  (
    st_cfg="$fixture/uci_cfg"
    mkdir -p "$st_cfg" "$fixture/locks"
    cat << 'EOF_NET' > "$st_cfg/network"
config interface 'lan'
	option proto 'static'
	option ipaddr '192.168.1.10'

config interface 'wan'
	option proto 'dhcp'

config interface 'duydoan_5g'
	option proto 'duydoan5g'
	option apn 'v-internet'
	option pdptype 'ipv4v6'
	option mtu '1460'
	option metric '20'
	option pincode '1234'
EOF_NET
    cat << 'EOF_FW' > "$st_cfg/firewall"
config zone 'wan'
	option name 'wan'
	list network 'wan'
	list network 'duydoan_5g'
EOF_FW
      DOANDUY_UCI_CFG_DIR="$st_cfg" \
      DOANDUY_STASH_LOCK="$fixture/locks/stash.lock" \
      DOANDUY_STASH_NO_RELOAD=1 \
      DOANDUY_RUN_DIR="$fixture/dd_run" \
      WWAN_SYSFS="$WWAN_SYSFS" \
      sh -c '
        set -eu
        . "$1"
        mkdir -p "$DOANDUY_RUN_DIR"
        [ "$(dd_dialer_list_stashed)" = "" ]
        # upgrade_inhibit MUST block dd_dialer_park_iface unless forced!
        : > "$DOANDUY_RUN_DIR/upgrade_inhibit"
        if dd_dialer_park_iface "duydoan_5g" "no_sim"; then exit 1; fi
        [ "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get network.duydoan_5g.proto)" = "duydoan5g" ]
        rm -f "$DOANDUY_RUN_DIR/upgrade_inhibit"
        dd_dialer_park_iface "duydoan_5g" "no_sim"
        [ -z "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get network.duydoan_5g 2>/dev/null || true)" ]
        [ "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get network.lan.ipaddr)" = "192.168.1.10" ]
        [ "$(dd_dialer_list_stashed)" = "duydoan_5g" ]
        [ "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get doanduy_5g_stash.duydoan_5g.pincode)" = "1234" ]
        dd_dialer_unpark_iface "duydoan_5g"
        [ "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get network.duydoan_5g.proto)" = "duydoan5g" ]
        [ "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get network.duydoan_5g.pincode)" = "1234" ]
        [ "$(uci -c "$DOANDUY_UCI_CFG_DIR" -q get network.duydoan_5g.metric)" = "20" ]
        [ ! -s "$DOANDUY_UCI_CFG_DIR/doanduy_5g_stash" ]
      ' _ "$stash_lib"
  )
fi

# S01-a2..a6: PCI EM919x detection, smart APN MCC-MNC fallback, proc_start_ticks space-in-comm, modem_lock_run spoof guard, and RPS non-XPS
mkdir -p "$fixture/pci_sys/class/net/wwan_em" "$fixture/pci_sys/devices/0000:03:00.0"
printf '0x1199\n' > "$fixture/pci_sys/devices/0000:03:00.0/vendor"
printf '0x0308\n' > "$fixture/pci_sys/devices/0000:03:00.0/device"
ln -s "$fixture/pci_sys/devices/0000:03:00.0" "$fixture/pci_sys/class/net/wwan_em/device"
WWAN_SYSFS="$fixture/pci_sys"
IFNAME=wwan_em; NET_DRV=mhi_net; MODE=""; AT_PORT=""; CTRL_DEV=""; ATI_INFO=""; user_pdp_index=""
read_usb_ids_for_netdev() { USB_VID=""; USB_PID=""; return 1; }
sed -n '/^find_pci_root_for_netdev() {$/,/^}$/p' "$dialer" | sed "s|/sys/class/net/|$fixture/pci_sys/class/net/|g" > "$fixture/pci_prof.sh"
sed -n '/^read_pci_ids_for_netdev() {$/,/^sync_sim_status() {$/p' "$dialer" | sed '$d' >> "$fixture/pci_prof.sh"
. "$fixture/pci_prof.sh"
detect_modem_profile
[ "$MODEM_VENDOR" = "sierra" ]
[ "$PCI_VID" = "1199" ]

# Test proc_start_ticks with spaces & parentheses in comm + spoofed _MODEM_AT_LOCKED=1 rejection
mkdir -p "$fixture/fake_proc/4242" "$fixture/mlr_lock"
printf '4242 (my worker (1)) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 9876543 0 0\n' > "$fixture/fake_proc/4242/stat"
_parsed_ticks=$(sed 's/^.*)[[:space:]]*//' "$fixture/fake_proc/4242/stat" | awk '{print $20}')
[ "$_parsed_ticks" = "9876543" ]
if command -v flock >/dev/null 2>&1; then
    mlr=luci-app-doanduy-modem/root/usr/bin/modem_lock_run
    (
        flock -x 7
        ( _MODEM_AT_LOCKED=1 MODEM_LOCK_FILE="$fixture/mlr.lock" MODEM_LOCK_TRIES=2 sh "$mlr" true ) 2>/dev/null && exit 1
        exit 0
    ) 7>"$fixture/mlr.lock"
fi

# Verify no bare xps_cpus writes in RPS hook and smart_mccmnc_default_apn mappings
rps_hook="luci-app-doanduy-modem/root/etc/hotplug.d/iface/98-doanduy-wwan-rps"
[ -f "$rps_hook" ] && sh -n "$rps_hook" && ! grep -q 'xps_cpus' "$rps_hook"
sed -n '/^smart_mccmnc_default_apn() {$/,/^smart_classify_fail_cause() {$/p' "$dialer" | sed '$d' > "$fixture/smart_apn.sh"
. "$fixture/smart_apn.sh"
[ "$(smart_mccmnc_default_apn 452040001)" = "v-internet" ]
[ "$(smart_mccmnc_default_apn 452010001)" = "m-wap" ]
[ "$(smart_mccmnc_default_apn 452020001)" = "m3-world" ]

# 19-digit ICCIDs differing only in low digits (same IEEE-754 double) MUST NOT collide in BusyBox awk
_ic_a="8984010000000000001"
_ic_b="8984010000000000002"
printf '%s|v-internet|5\n%s|iot-apn|4\n' "$_ic_a" "$_ic_b" > "$fixture/apn_cache.dat"
_hit_b=$(awk -F'|' -v ic="$_ic_b" '($1 "~") == (ic "~") && ($3+0)>=3 {print $2; exit}' "$fixture/apn_cache.dat")
[ "$_hit_b" = "iot-apn" ]

# r186 dialer/watchdog hardening assertions:
# 1. PCIe AT pin with empty USB ifnum ($3="") MUST read back cleanly
. luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
dd_card_pin_write "pci_0000_01_00_0" "" "/dev/wwan0at0" "pci:0000:01:00.0" "$fixture/at_pins.dat"
[ "$(dd_card_pin_port "pci_0000_01_00_0" "$fixture/at_pins.dat")" = "/dev/wwan0at0" ]
# 2. Stash probe MUST refuse binary QMI/MBIM endpoints and unpark hotplug MUST NOT match cdc-wdm*
{ _ng_rc=0; grep -q 'cdc-wdm\*' luci-app-doanduy-modem/root/etc/hotplug.d/tty/98-doanduy-modem-unpark || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-wwan.sh:181)" >&2; exit 1; }; }
grep -q '\*cdc-wdm\*|\*mbim\*|\*qmi\*' luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh
# 3. Watchdog _fw_lock MUST NOT evaluate to /var/lock/ directory; teardown default MUST target /var/run
grep -q 'local _fw_lock="\${DOANDUY_FIREWALL_LOCK:-\${WD_LOCK_DIR:-/var/lock}/doanduy_firewall.lock}"' luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh
grep -q 'local run_dir="\${WWAN_RUN_DIR:-/var/run}"' luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh
# 4. Dialer native_qmi_stop_call MUST NOT have inverted `[ -c "$CTRL_DEV" ] && return 1`, and Neoway VID MUST match
{ _ng_rc=0; grep -q '\[ -c "\$CTRL_DEV" \] && return 1' "$dialer" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-wwan.sh:187)" >&2; exit 1; }; }
grep -q '\*#3763:\*' "$dialer"
# 5. modem_ctrl POSIX sed -nE MUST match multi-WWAN protos and negative Sierra SINR
[ "$(printf "network.wan5g.proto='duydoan5g'\nnetwork.wwan2.proto='mbim'\n" | sed -nE "s/^network\.([^.=]*)\.proto='(duydoan5g|qmi|mbim|ncm|modemmanager|3g)'$/\1/p" | tr '\n' ' ')" = "wan5g wwan2 " ]
[ "$(printf 'SINR (dB): -3.5\n' | sed -nE 's/.*SINR \(dB\):[[:space:]]*(-?[0-9][0-9.]*).*/\1/p')" = "-3.5" ]

# 6. [P0-01..P0-05] Intel XMM 8087:095a ifnum=06 (/dev/ttyACM2) priority over ifnum=02 (/dev/ttyACM0),
#    NCM index default=0 vs multi-NCM walk, extract_xdns_servers 16-octet IPv6 conversion, and unified dd_at_lock_file_for_port
[ "$(dd_allowed_usb_at_ifnums 8087 095a)" = "06 04 08 02 00" ]
[ "$(dd_allowed_usb_at_ifnums 2cb7 0007)" = "06 04 08 02 00" ]
mkdir -p "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.0/net/wwan0" \
         "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2/tty/ttyACM0" \
         "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4/tty/ttyACM1" \
         "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6/tty/ttyACM2" \
         "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.8/net/wwan1" \
         "$fixture/xmm_sys/class/tty" \
         "$fixture/xmm_sys/devices/pci0000:00/0000:04:00.0/wwan/wwan0at0" \
         "$fixture/xmm_sys/class/wwan" \
         "$fixture/xmm_dev" "$fixture/xmm_locks"
printf '8087\n' > "$fixture/xmm_sys/devices/usb1/1-4/idVendor"
printf '095a\n' > "$fixture/xmm_sys/devices/usb1/1-4/idProduct"
printf 'ef\n' > "$fixture/xmm_sys/devices/usb1/1-4/bDeviceClass"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.0/bInterfaceClass"
printf '0d\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.0/bInterfaceSubClass"
printf '00\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.0/bInterfaceNumber"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2/bInterfaceClass"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2/bInterfaceSubClass"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2/bInterfaceNumber"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4/bInterfaceClass"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4/bInterfaceSubClass"
printf '04\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4/bInterfaceNumber"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6/bInterfaceClass"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6/bInterfaceSubClass"
printf '06\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6/bInterfaceNumber"
printf '02\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.8/bInterfaceClass"
printf '0d\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.8/bInterfaceSubClass"
printf '08\n' > "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.8/bInterfaceNumber"
printf '0x8086\n' > "$fixture/xmm_sys/devices/pci0000:00/0000:04:00.0/vendor"
printf '0x7560\n' > "$fixture/xmm_sys/devices/pci0000:00/0000:04:00.0/device"
ln -s "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2" "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2/tty/ttyACM0/device"
ln -s "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4" "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4/tty/ttyACM1/device"
ln -s "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6" "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6/tty/ttyACM2/device"
ln -s "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.2/tty/ttyACM0" "$fixture/xmm_sys/class/tty/ttyACM0"
ln -s "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.4/tty/ttyACM1" "$fixture/xmm_sys/class/tty/ttyACM1"
ln -s "$fixture/xmm_sys/devices/usb1/1-4/1-4:1.6/tty/ttyACM2" "$fixture/xmm_sys/class/tty/ttyACM2"
ln -s "$fixture/xmm_sys/devices/pci0000:00/0000:04:00.0" "$fixture/xmm_sys/devices/pci0000:00/0000:04:00.0/wwan/wwan0at0/device"
ln -s "$fixture/xmm_sys/devices/pci0000:00/0000:04:00.0/wwan/wwan0at0" "$fixture/xmm_sys/class/wwan/wwan0at0"
: > "$fixture/xmm_dev/ttyACM0"
: > "$fixture/xmm_dev/ttyACM1"
: > "$fixture/xmm_dev/ttyACM2"

# (e) Unified per-slot AT lock path agreement between dd_at_lock_file_for_port and modem_lock_run
_lk_usb=$(WWAN_SYSFS="$fixture/xmm_sys" WWAN_LOCK_DIR="$fixture/xmm_locks" dd_at_lock_file_for_port "/dev/ttyACM2")
[ "$_lk_usb" = "$fixture/xmm_locks/modem_at_usb_1-4.lock" ]
_lk_pci=$(WWAN_SYSFS="$fixture/xmm_sys" WWAN_LOCK_DIR="$fixture/xmm_locks" dd_at_lock_file_for_port "/dev/wwan0at0")
[ "$_lk_pci" = "$fixture/xmm_locks/modem_at_pci_00000400.0.lock" ]
_lk_fb=$(WWAN_SYSFS="$fixture/xmm_sys" WWAN_LOCK_DIR="$fixture/xmm_locks" dd_at_lock_file_for_port "/dev/ttyNonExistent99")
[ "$_lk_fb" = "$fixture/xmm_locks/modem_at.lock" ]
sed -n '/^_dd_pick_at_lock() {$/,/^}$/p' luci-app-doanduy-modem/root/usr/bin/modem_lock_run > "$fixture/mlr_pick.sh"
_mlr_usb=$(WWAN_SYSFS="$fixture/xmm_sys" WWAN_LOCK_DIR="$fixture/xmm_locks" sh -c '. "$1"; _dd_pick_at_lock /usr/bin/read_pcie_sms.lua -p /dev/ttyACM2 --at ATI' _ "$fixture/mlr_pick.sh")
[ "$_mlr_usb" = "$_lk_usb" ]
_mlr_pci=$(WWAN_SYSFS="$fixture/xmm_sys" WWAN_LOCK_DIR="$fixture/xmm_locks" sh -c '. "$1"; _dd_pick_at_lock /usr/bin/read_pcie_sms.lua -p=/dev/wwan0at0 --at ATI' _ "$fixture/mlr_pick.sh")
[ "$_mlr_pci" = "$_lk_pci" ]
for _no_hard_lk in \
    luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh \
    luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh \
    luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status \
    luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf \
    luci-app-doanduy-modem/root/usr/libexec/rpcd/modem_ctrl \
    luci-app-doanduy-modem/root/usr/bin/daily_vip_renew.sh \
    luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh; do
    { _ng_rc=0; grep -qE '9>[[:space:]]*"?/var/lock/modem_at\.lock' "$_no_hard_lk" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-wwan.sh:258)" >&2; exit 1; }; }
done

# (a) _resolve_xmm_usb_channels selects ttyACM2 (ifnum=06) as XMM_CTRL_PORT over ttyACM1 (04) and ttyACM0 (02), and resolves XMM_NCM_IDX
sed -n '/^parse_global_ipv6_tokens() {$/,/^}$/p' "$dialer" > "$fixture/xmm_fn.sh"
sed -n '/^_resolve_xmm_usb_channels() {$/,/^extract_xdns_servers() {$/p' "$dialer" | sed '$d;s|-c "| -e "|g' >> "$fixture/xmm_fn.sh"
sed -n '/^extract_xdns_servers() {$/,/^}$/p' "$dialer" >> "$fixture/xmm_fn.sh"
(
    . "$fixture/xmm_fn.sh"
    DOANDUY_DEV_ROOT="$fixture/xmm_dev"
    find_usb_root_for_netdev() { printf '%s\n' "$fixture/xmm_sys/devices/usb1/1-4"; }
    safe_at_once() { printf 'OK\n'; }
    write_modem_meta() { :; }
    IFNAME="wwan0"; AT_PORT=""
    _resolve_xmm_usb_channels
    [ "$XMM_DIAL_PORT" = "$fixture/xmm_dev/ttyACM0" ]
    [ "$XMM_CTRL_PORT" = "$fixture/xmm_dev/ttyACM2" ]
    [ "$AT_PORT" = "$fixture/xmm_dev/ttyACM2" ]
    [ "$XMM_NCM_IDX" = "0" ]
    IFNAME="wwan1"
    _resolve_xmm_usb_channels
    [ "$XMM_NCM_IDX" = "1" ]
    IFNAME="wwan_unmatched"
    _resolve_xmm_usb_channels
    [ "$XMM_NCM_IDX" = "0" ]

    # (c) extract_xdns_servers 16-octet dotted-decimal IPv6 conversion, strict 4-octet IPv4 anchoring, & all-zero filtering
    _xd_sample='+XDNS: 1, "203.113.131.1", "0.0.0.0"
+XDNS: 1, "36.1.216.0.0.0.0.2.0.0.0.0.0.0.0.1", "0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0"
+XDNS: 1, "2402:800:20ff::1", "0:0:0:0:0:0:0:0", "::"'
    _xd_got=$(extract_xdns_servers "$_xd_sample")
    [ "$_xd_got" = "203.113.131.1 2401:d800:0000:0002:0000:0000:0000:0001 2402:800:20ff::1" ]
)
grep -q '/dev/ttyACM\*' luci-app-doanduy-modem/root/lib/netifd/proto/duydoan5g.sh

# 7. [r216] lsusb + sysfs 4G/5G WWAN protocol classifier (mbim / xmm / dhcp hostless & at_dhcp / modemmanager / qmi / usbmode_switch)
(
    ls_fix="$fixture/lsusb_matrix"
    ls_sys="$ls_fix/sys"
    ls_dev="$ls_fix/dev"
    mkdir -p "$ls_sys/bus/usb/devices" "$ls_sys/bus/pci/devices" "$ls_sys/class/net" "$ls_sys/class/usbmisc" "$ls_sys/class/tty" "$ls_dev"
    for drv_n in qmi_wwan cdc_mbim cdc_ncm huawei_cdc_ncm cdc_ether rndis_host option; do
        mkdir -p "$ls_sys/bus/usb/drivers/$drv_n"
    done

    mk_usb_if() {
        _s="$1"; _if="$2"; _cls="$3"; _sub="$4"; _prt="$5"; _ifn="$6"; _drv="$7"
        _p="$ls_sys/devices/usb1/${_s}/${_s}:1.${_if}"
        mkdir -p "$_p"
        printf '%s\n' "$_cls" > "$_p/bInterfaceClass"
        printf '%s\n' "$_sub" > "$_p/bInterfaceSubClass"
        printf '%s\n' "$_prt" > "$_p/bInterfaceProtocol"
        printf '%s\n' "$_ifn" > "$_p/bInterfaceNumber"
        if [ -n "$_drv" ]; then
            ln -sf "$ls_sys/bus/usb/drivers/$_drv" "$_p/driver"
        fi
    }
    mk_usb_dev() {
        _s="$1"; _v="$2"; _p="$3"
        mkdir -p "$ls_sys/devices/usb1/$_s"
        printf '%s\n' "$_v" > "$ls_sys/devices/usb1/$_s/idVendor"
        printf '%s\n' "$_p" > "$ls_sys/devices/usb1/$_s/idProduct"
        printf 'ef\n' > "$ls_sys/devices/usb1/$_s/bDeviceClass"
        ln -sf "$ls_sys/devices/usb1/$_s" "$ls_sys/bus/usb/devices/$_s"
    }

    # (a) 4G Dual QMI+MBIM on Sierra EM7455 (1199:9071) -> MUST prefer MBIM (wwan1 + cdc-wdm1)
    mk_usb_dev "1-1" "1199" "9071"
    mk_usb_if "1-1" "2" "ff" "ff" "ff" "02" "option"
    mkdir -p "$ls_sys/devices/usb1/1-1/1-1:1.2/ttyUSB0"; : > "$ls_dev/ttyUSB0"
    mk_usb_if "1-1" "3" "ff" "ff" "ff" "03" "qmi_wwan"
    mkdir -p "$ls_sys/devices/usb1/1-1/1-1:1.3/net/wwan0" "$ls_sys/devices/usb1/1-1/1-1:1.3/usbmisc/cdc-wdm0"
    ln -sf "$ls_sys/devices/usb1/1-1/1-1:1.3" "$ls_sys/class/net/wwan0"
    : > "$ls_dev/cdc-wdm0"
    mk_usb_if "1-1" "12" "02" "0e" "00" "0c" "cdc_mbim"
    mkdir -p "$ls_sys/devices/usb1/1-1/1-1:1.12/net/wwan1" "$ls_sys/devices/usb1/1-1/1-1:1.12/usbmisc/cdc-wdm1"
    ln -sf "$ls_sys/devices/usb1/1-1/1-1:1.12" "$ls_sys/class/net/wwan1"
    : > "$ls_dev/cdc-wdm1"

    # (b) 4G Fibocom L860-GL (8087:095a) in XMM NCM mode -> xmm / xmm_ncm / ttyACM2
    mk_usb_dev "1-2" "8087" "095a"
    mk_usb_if "1-2" "0" "02" "0d" "00" "00" "cdc_ncm"
    mkdir -p "$ls_sys/devices/usb1/1-2/1-2:1.0/net/wwan2"
    mk_usb_if "1-2" "2" "02" "02" "01" "02" ""
    mkdir -p "$ls_sys/devices/usb1/1-2/1-2:1.2/tty/ttyACM0"; : > "$ls_dev/ttyACM0"
    mk_usb_if "1-2" "6" "02" "02" "01" "06" ""
    mkdir -p "$ls_sys/devices/usb1/1-2/1-2:1.6/tty/ttyACM2"; : > "$ls_dev/ttyACM2"

    # (c) 4G Fibocom L850-GL (2cb7:0007) switched to MBIM mode (02:0e) -> MUST pick mbim, NOT xmm!
    mk_usb_dev "1-3" "2cb7" "0007"
    mk_usb_if "1-3" "0" "02" "0e" "00" "00" "cdc_mbim"
    mkdir -p "$ls_sys/devices/usb1/1-3/1-3:1.0/net/wwan3" "$ls_sys/devices/usb1/1-3/1-3:1.0/usbmisc/cdc-wdm2"
    : > "$ls_dev/cdc-wdm2"
    mk_usb_if "1-3" "2" "02" "02" "01" "02" ""
    mkdir -p "$ls_sys/devices/usb1/1-3/1-3:1.2/tty/ttyACM3"; : > "$ls_dev/ttyACM3"

    # (d) 4G Huawei E3372h Stick NCM (12d1:1506) -> non-XMM NCM MUST pick dhcp / at_dhcp, NEVER xmm!
    mk_usb_dev "1-4" "12d1" "1506"
    mk_usb_if "1-4" "0" "ff" "02" "12" "00" "option"
    mkdir -p "$ls_sys/devices/usb1/1-4/1-4:1.0/ttyUSB1"; : > "$ls_dev/ttyUSB1"
    mk_usb_if "1-4" "1" "ff" "02" "16" "01" "huawei_cdc_ncm"
    mkdir -p "$ls_sys/devices/usb1/1-4/1-4:1.1/net/wwan4"

    # (e) 4G Hostless DHCP: ZTE MF79U (19d2:1405 rndis_host, no AT TTY) & Quectel EC200A (2c7c:0901 cdc_ether, no AT TTY)
    mk_usb_dev "1-5" "19d2" "1405"
    mk_usb_if "1-5" "0" "e0" "01" "03" "00" "rndis_host"
    mkdir -p "$ls_sys/devices/usb1/1-5/1-5:1.0/net/usb0"
    mk_usb_dev "1-6" "2c7c" "0901"
    mk_usb_if "1-6" "0" "02" "06" "00" "00" "cdc_ether"
    mkdir -p "$ls_sys/devices/usb1/1-6/1-6:1.0/net/eth1"

    # (f) 4G AT+DHCP: Quectel EC25 (2c7c:0125 usbnet=1 cdc_ether + ttyUSB2)
    mk_usb_dev "1-7" "2c7c" "0125"
    mk_usb_if "1-7" "2" "ff" "ff" "ff" "02" "option"
    mkdir -p "$ls_sys/devices/usb1/1-7/1-7:1.2/ttyUSB2"; : > "$ls_dev/ttyUSB2"
    mk_usb_if "1-7" "4" "02" "06" "00" "04" "cdc_ether"
    mkdir -p "$ls_sys/devices/usb1/1-7/1-7:1.4/net/usb1"

    # (g) 4G Serial-only ModemManager: Huawei E169 (12d1:1001 ttyUSB3, no netdev)
    mk_usb_dev "1-8" "12d1" "1001"
    mk_usb_if "1-8" "0" "ff" "ff" "ff" "00" "option"
    mkdir -p "$ls_sys/devices/usb1/1-8/1-8:1.0/ttyUSB3"; : > "$ls_dev/ttyUSB3"

    export WWAN_SYSFS="$ls_sys"
    export WWAN_DEV_ROOT="$ls_dev"
    export DOANDUY_LSUSB_OUT='Bus 001 Device 002: ID 1199:9071 Sierra Wireless, Inc. AirPrime EM7455
Bus 001 Device 003: ID 8087:095a Intel Corp. Fibocom L860-GL LTE-A
Bus 001 Device 004: ID 2cb7:0007 Fibocom L850-GL (MBIM)
Bus 001 Device 005: ID 12d1:1506 Huawei Technologies Co., Ltd. E3372h Stick
Bus 001 Device 006: ID 19d2:1405 ZTE WCDMA Technologies MSM MF79U LTE
Bus 001 Device 007: ID 2c7c:0901 Quectel Wireless Solutions EC200A-EU
Bus 001 Device 008: ID 2c7c:0125 Quectel Wireless Solutions Co., Ltd. EC25 LTE
Bus 001 Device 009: ID 12d1:1001 Huawei Technologies Co., Ltd. E169/E620/E800 HSDPA
Bus 001 Device 010: ID 12d1:1f01 Huawei Technologies Co., Ltd. E353/E3131 (Mass storage mode)'

    dd_lsusb_eval_slot "usb:1-1"
    [ "$DD_WWAN_PROTO" = "mbim" ] && [ "$DD_WWAN_MODE" = "cm_mbim" ] && [ "$DD_WWAN_NETDEV" = "wwan1" ] && [ "$DD_WWAN_CTRL" = "$ls_dev/cdc-wdm1" ]
    [ "$DD_WWAN_DESC" = "Sierra Wireless, Inc. AirPrime EM7455" ]

    dd_lsusb_eval_slot "usb:1-2"
    [ "$DD_WWAN_PROTO" = "xmm" ] && [ "$DD_WWAN_MODE" = "xmm_ncm" ] && [ "$DD_WWAN_NETDEV" = "wwan2" ] && [ "$DD_WWAN_AT" = "$ls_dev/ttyACM2" ]

    dd_lsusb_eval_slot "usb:1-3"
    [ "$DD_WWAN_PROTO" = "mbim" ] && [ "$DD_WWAN_MODE" = "cm_mbim" ] && [ "$DD_WWAN_NETDEV" = "wwan3" ] && [ "$DD_WWAN_CTRL" = "$ls_dev/cdc-wdm2" ]

    dd_lsusb_eval_slot "usb:1-4"
    [ "$DD_WWAN_PROTO" = "dhcp" ] && [ "$DD_WWAN_MODE" = "at_dhcp" ] && [ "$DD_WWAN_NETDEV" = "wwan4" ]

    dd_lsusb_eval_slot "usb:1-5"
    [ "$DD_WWAN_PROTO" = "dhcp" ] && [ "$DD_WWAN_MODE" = "hostless_dhcp" ] && [ "$DD_WWAN_NETDEV" = "usb0" ]

    dd_lsusb_eval_slot "usb:1-6"
    [ "$DD_WWAN_PROTO" = "dhcp" ] && [ "$DD_WWAN_MODE" = "hostless_dhcp" ] && [ "$DD_WWAN_NETDEV" = "eth1" ]

    dd_lsusb_eval_slot "usb:1-7"
    [ "$DD_WWAN_PROTO" = "dhcp" ] && [ "$DD_WWAN_MODE" = "at_dhcp" ] && [ "$DD_WWAN_NETDEV" = "usb1" ] && [ "$DD_WWAN_AT" = "$ls_dev/ttyUSB2" ]

    dd_lsusb_eval_slot "usb:1-8"
    [ "$DD_WWAN_PROTO" = "modemmanager" ] && [ "$DD_WWAN_MODE" = "modemmanager" ] && [ "$DD_WWAN_AT" = "$ls_dev/ttyUSB3" ]

    # Unswitched CD-ROM stick discovered from lsusb output
    sh luci-app-doanduy-modem/root/usr/bin/doanduy-modem-port detect-proto | grep -q '12d1:1f01|usbmode_switch|usbmode_switch'

    # Fail-closed on unresolved explicit selector (NEVER leak sibling WWAN slots!)
    if dd_lsusb_detect_wwan "/dev/cdc-wdm99" | grep -q .; then exit 1; fi
    if dd_lsusb_eval_slot "wwan99"; then exit 1; fi

    # Reject non-WWAN USB Gigabit NIC (TP-Link UE300 2357:0601 r8152/02:06), USB Wi-Fi (0e8d:7961 mt7921u), u-blox GPS (1546:01a8), and PCIe Wi-Fi (14c3:7915)
    mkdir -p "$ls_sys/bus/usb/drivers/r8152" "$ls_sys/bus/usb/drivers/mt7921u" "$ls_sys/bus/pci/drivers/mt7915e"
    mk_usb_dev "1-9" "2357" "0601"
    mk_usb_if "1-9" "0" "02" "06" "00" "00" "r8152"
    mkdir -p "$ls_sys/devices/usb1/1-9/1-9:1.0/net/eth2"
    if dd_lsusb_eval_slot "usb:1-9"; then exit 1; fi

    mk_usb_dev "1-10" "0e8d" "7961"
    mk_usb_if "1-10" "0" "ff" "ff" "ff" "00" "mt7921u"
    mkdir -p "$ls_sys/devices/usb1/1-10/1-10:1.0/net/wlan0/wireless"
    if dd_lsusb_eval_slot "usb:1-10"; then exit 1; fi

    mk_usb_dev "1-11" "1546" "01a8"
    mk_usb_if "1-11" "0" "02" "02" "01" "00" ""
    mkdir -p "$ls_sys/devices/usb1/1-11/1-11:1.0/tty/ttyACM4"; : > "$ls_dev/ttyACM4"
    if dd_lsusb_eval_slot "usb:1-11"; then exit 1; fi

    mkdir -p "$ls_sys/devices/pci0000:00/0000:05:00.0/net/wlan1/phy80211"
    printf '0x14c3\n' > "$ls_sys/devices/pci0000:00/0000:05:00.0/vendor"
    printf '0x7915\n' > "$ls_sys/devices/pci0000:00/0000:05:00.0/device"
    ln -sf "$ls_sys/bus/pci/drivers/mt7915e" "$ls_sys/devices/pci0000:00/0000:05:00.0/driver"
    ln -sf "$ls_sys/devices/pci0000:00/0000:05:00.0" "$ls_sys/bus/pci/devices/0000:05:00.0"
    if dd_lsusb_eval_slot "pci:0000:05:00.0"; then exit 1; fi

    # Guard against GNU BRE sed alternation (\|) in luci.sms-status (BusyBox musl sed requires -E)
    { _ng_rc=0; grep -q 'sed -n ".*\\|' luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-wwan.sh:450)" >&2; exit 1; }; }

    # Hostless 4G DHCP run_at_dhcp_monitor regression: LSUSB_HOSTLESS_DHCP=1 + AT_PORT="" MUST set is_auto=1 and spawn udhcpc
    sed -n '/^run_at_dhcp_monitor() {$/,/^}$/p' "$dialer" | sed "s|/sbin/udhcpc|$ls_fix/fake_udhcpc|g" > "$ls_fix/dhcp_mon.sh"
    cat << EOF_UD > "$ls_fix/fake_udhcpc"
#!/bin/sh
echo "\$@" > "$ls_fix/udhcpc.args"
exit 0
EOF_UD
    chmod 755 "$ls_fix/fake_udhcpc"
    mkdir -p "$ls_sys/class/net/usb0" "$ls_fix/run" "$ls_fix/lock"
    (
        . "$ls_fix/dhcp_mon.sh"
        STOP_REQ=0; MODE="at_dhcp"; LSUSB_HOSTLESS_DHCP=1; AT_PORT=""; IFNAME="usb0"; interface="duydoan_5g"
        mtu=1460; pdptype="ipv4"; MODEM_PDP_IDX=1; MODEM_VENDOR="zte"; MODEM_PLATFORM="lte"
        WWAN_RUN_DIR="$ls_fix/run"; WWAN_LOCK_DIR="$ls_fix/lock"
        DIALING_FLAG="$ls_fix/dialing"; UDHCPC_PID=""; UDHCPC_START=""; ODHCP6C_PID=""; ODHCP6C_START=""; UDHCPC_PID_FILE="$ls_fix/ud.pid"
        uci() { echo "interface"; }
        wait_for_sim_if_missing() { echo "BUG_CALLED_SIM_WAIT" > "$ls_fix/bug"; }
        at_dial_activate() { echo "BUG_CALLED_AT_DIAL" > "$ls_fix/bug"; }
        detach_bridge_master() { :; }
        ip() { :; }
        dd_phase_set() { :; }
        proc_start_ticks() { echo 123; }
        interruptible_sleep() { [ -n "${UDHCPC_PID:-}" ] && wait "$UDHCPC_PID" 2>/dev/null || true; STOP_REQ=1; }
        clamp_mtu() { :; }
        stop_pid_graceful() { :; }
        reexec_on_vanish() { :; }
        run_at_dhcp_monitor
        [ ! -f "$ls_fix/bug" ]
        [ -f "$ls_fix/udhcpc.args" ]
        grep -q -- '-i usb0' "$ls_fix/udhcpc.args"
    )

    # Cold-boot slow-AT AT+DHCP regression: LSUSB_HOSTLESS_DHCP=0 + initial AT_PORT="" MUST NOT latch permanent is_auto=1 before retrying at_dial_activate!
    rm -f "$ls_fix/udhcpc.args" "$ls_fix/at_retried"
    (
        . "$ls_fix/dhcp_mon.sh"
        STOP_REQ=0; MODE="at_dhcp"; LSUSB_HOSTLESS_DHCP=0; AT_PORT=""; IFNAME="usb0"; interface="duydoan_5g"
        mtu=1460; pdptype="ipv4"; MODEM_PDP_IDX=1; MODEM_VENDOR="quectel"; MODEM_PLATFORM="qualcomm"
        WWAN_RUN_DIR="$ls_fix/run"; WWAN_LOCK_DIR="$ls_fix/lock"
        DIALING_FLAG="$ls_fix/dialing"; UDHCPC_PID=""; UDHCPC_START=""; ODHCP6C_PID=""; ODHCP6C_START=""; UDHCPC_PID_FILE="$ls_fix/ud.pid"
        _calls=0
        uci() { echo "interface"; }
        wait_for_sim_if_missing() { return 1; }
        at_dial_activate() { _calls=$((_calls + 1)); echo "$_calls" > "$ls_fix/at_retried"; }
        detach_bridge_master() { :; }
        ip() { :; }
        dd_phase_set() { :; }
        proc_start_ticks() { echo 123; }
        interruptible_sleep() {
            if [ -n "${UDHCPC_PID:-}" ]; then wait "$UDHCPC_PID" 2>/dev/null || true; fi
            if [ "$_calls" -ge 2 ]; then STOP_REQ=1; fi
        }
        clamp_mtu() { :; }
        stop_pid_graceful() { :; }
        reexec_on_vanish() { :; }
        run_at_dhcp_monitor
        [ "$(cat "$ls_fix/at_retried" 2>/dev/null || echo 0)" -ge 2 ]
        [ -f "$ls_fix/udhcpc.args" ]
    )
)

# r270 Regressions: embedded udhcpc netifd hook, cb-lock revocation race, lock-free netdev arbitration,
# unified phone classifier (Samsung + ACM, 05c6 + ADB), 4-field last_ip zero-flush guard, stash auto=0/qmap_mux & swap teardown
(
    r270=$(mktemp -d)
    trap 'rm -rf "$r270"' EXIT
    mkdir -p "$r270/run" "$r270/lock" "$r270/sys/class/net/usb0" "$r270/cfg" "$r270/lib/netifd" "$r270/bin"
    printf '42\n' > "$r270/sys/class/net/usb0/ifindex"
    printf '1\n' > "$r270/sys/class/net/usb0/carrier"
    cat << 'EOF_FN' > "$r270/lib/functions.sh"
append() { local var="$1" value="$2" sep="${3:- }"; eval "export $var=\"\${$var:+\$$var$sep}\$value\""; }
EOF_FN
    cat << EOF_NP > "$r270/lib/netifd/netifd-proto.sh"
proto_init_update() { printf 'INIT|%s|%s\n' "\$1" "\$2" >> "$r270/proto.log"; }
proto_add_ipv4_address() { printf 'ADDR4|%s|%s\n' "\$1" "\$2" >> "$r270/proto.log"; }
proto_add_ipv4_route() { printf 'RT4|%s|%s|%s|%s|%s\n' "\$1" "\$2" "\$3" "\$4" "\$5" >> "$r270/proto.log"; }
proto_add_dns_server() { printf 'DNS|%s\n' "\$1" >> "$r270/proto.log"; }
proto_add_dns_search() { printf 'DOM|%s\n' "\$1" >> "$r270/proto.log"; }
proto_add_data() { :; }
proto_close_data() { :; }
json_add_int() { :; }
json_add_string() { :; }
proto_send_update() { printf 'SEND|%s\n' "\$1" >> "$r270/proto.log"; return "\${MOCK_SEND_RC:-0}"; }
EOF_NP
    cat << 'EOF_UCI' > "$r270/bin/uci"
#!/bin/sh
case "$*" in
    *defaultroute*) printf '%s\n' "${MOCK_DEF_RT:-1}" ;;
    *peerdns*) printf '%s\n' "${MOCK_PEERDNS:-1}" ;;
    *metric*) printf '%s\n' "${MOCK_UCI_MET:-}" ;;
    *show\ network*) [ -n "${MOCK_UCI_NET:-}" ] && printf '%s\n' "$MOCK_UCI_NET" ;;
    *) [ -n "${MOCK_UCI_VAL:-}" ] && printf '%s\n' "$MOCK_UCI_VAL" ;;
esac
EOF_UCI
    chmod 755 "$r270/bin/uci"
    cat << 'EOF_IP' > "$r270/bin/ip"
#!/bin/sh
case "$*" in
    *"-6 addr show"*) [ "${MOCK_HAS_V6:-0}" = "1" ] && echo "inet6 2001:db8::1/64 scope global" ;;
    *"-4 addr show"*) [ -n "${MOCK_IP4:-}" ] && echo "inet ${MOCK_IP4}/24 scope global" ;;
    *"route flush"*) exit 0 ;;
esac
EOF_IP
    chmod 755 "$r270/bin/ip"
    sed "s|/lib/functions.sh|$r270/lib/functions.sh|g; s|/lib/netifd/netifd-proto.sh|$r270/lib/netifd/netifd-proto.sh|g" luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh > "$r270/dialer_hook.sh"
    chmod 755 "$r270/dialer_hook.sh"
    _mypid="$$"
    _my_t=$(sed 's/^.*)[[:space:]]*//' "/proc/${_mypid}/stat" 2>/dev/null | awk '{print $20}')
    printf '%s|%s|genA\n' "$_mypid" "${_my_t:-0}" > "$r270/run/duydoan5g_duydoan_5g.id"
    printf 'genA_u1\n' > "$r270/run/dhcp4_active_tok_duydoan_5g"
    printf 'duydoan_5g|%s|%s|genA\n' "$_mypid" "${_my_t:-0}" > "$r270/run/claimed_netdev_usb0"

    # 1) Startup deconfig (no lease yet) MUST be a strict no-op
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 interface=usb0 \
        sh "$r270/dialer_hook.sh" deconfig
    [ ! -s "$r270/proto.log" ]

    # 2) Bound publishes explicit "usb0" (never "*") and RFC 3442 option 121 overrides 249 and router
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 DUYDOAN5G_METRIC=10 \
        interface=usb0 ip=10.10.10.2 subnet=255.255.255.0 router=10.10.10.1 staticroutes="10.20.0.0/16 10.10.10.9" msstaticroutes="10.30.0.0/16 10.10.10.8" dns="1.1.1.1" domain="lan" \
        sh "$r270/dialer_hook.sh" bound
    grep -q '^INIT|usb0|1$' "$r270/proto.log"
    grep -q '^RT4|10.20.0.0|16|10.10.10.9|10.10.10.2|10$' "$r270/proto.log"
    if grep -q '10.30.0.0' "$r270/proto.log"; then echo "FAIL: option 249 leaked over 121" >&2; exit 1; fi
    if grep -q '^RT4|0.0.0.0|0|10.10.10.1' "$r270/proto.log"; then echo "FAIL: router leaked over 121" >&2; exit 1; fi
    grep -q '^SEND|duydoan_5g$' "$r270/proto.log"
    grep -q '^genA_u1|genA|usb0|42|10.10.10.2|' "$r270/run/dhcp4_lease_duydoan_5g"

    # 2b) Configured UCI metric omits 5th metric arg so netifd inherits metric/ip4table
    : > "$r270/proto.log"
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
        MOCK_UCI_MET=25 \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 DUYDOAN5G_METRIC=10 \
        interface=usb0 ip=10.10.10.2 subnet=255.255.255.0 staticroutes="10.20.0.0/16 10.10.10.9" \
        sh "$r270/dialer_hook.sh" renew
    grep -q '^RT4|10.20.0.0|16|10.10.10.9|10.10.10.2|$' "$r270/proto.log"

    # 3) defaultroute=0 suppresses RFC3442 /0 and peerdns=0 suppresses DNS
    : > "$r270/proto.log"
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
        MOCK_DEF_RT=0 MOCK_PEERDNS=0 \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 \
        interface=usb0 ip=10.10.10.2 subnet=255.255.255.0 staticroutes="0.0.0.0/0 10.10.10.9" dns="8.8.4.4" \
        sh "$r270/dialer_hook.sh" renew
    if grep -q '^RT4|0.0.0.0|0|' "$r270/proto.log"; then echo "FAIL: defaultroute=0 emitted /0" >&2; exit 1; fi
    if grep -q '^DNS|' "$r270/proto.log"; then echo "FAIL: peerdns=0 emitted DNS" >&2; exit 1; fi

    # 4) Post-bound deconfig with active IPv6 keeps link-up=1; without IPv6 withdraws with link-up=0; failed send unlinks lease & records retry
    : > "$r270/proto.log"
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" MOCK_HAS_V6=1 \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 interface=usb0 \
        sh "$r270/dialer_hook.sh" deconfig
    grep -q '^INIT|usb0|1$' "$r270/proto.log"
    [ ! -e "$r270/run/dhcp4_lease_duydoan_5g" ]

    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 \
        interface=usb0 ip=10.10.10.2 subnet=255.255.255.0 sh "$r270/dialer_hook.sh" bound
    : > "$r270/proto.log"
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" MOCK_HAS_V6=0 \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 interface=usb0 \
        sh "$r270/dialer_hook.sh" deconfig
    grep -q '^INIT|usb0|0$' "$r270/proto.log"
    [ ! -e "$r270/run/dhcp4_lease_duydoan_5g" ]

    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 \
        interface=usb0 ip=10.10.10.2 subnet=255.255.255.0 sh "$r270/dialer_hook.sh" bound
    : > "$r270/proto.log"
    _ds_rc=0
    PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" MOCK_HAS_V6=0 MOCK_SEND_RC=1 \
        DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 interface=usb0 \
        sh "$r270/dialer_hook.sh" deconfig || _ds_rc=$?
    [ "$_ds_rc" -ne 0 ]
    [ ! -e "$r270/run/dhcp4_lease_duydoan_5g" ]
    [ -r "$r270/run/dhcp4_withdraw_retry_duydoan_5g" ]
    rm -f "$r270/run/dhcp4_withdraw_retry_duydoan_5g"

    # 5) Callback serialization: in-flight callback blocked by cb lock while token is revoked MUST NOT publish
    : > "$r270/proto.log"
    (
        flock -x 6
        (
            PATH="$r270/bin:$PATH" WWAN_RUN_DIR="$r270/run" WWAN_LOCK_DIR="$r270/lock" WWAN_SYSFS="$r270/sys" \
                DUYDOAN5G_UDHCPC_HOOK=1 DUYDOAN5G_IFACE=duydoan_5g DUYDOAN5G_NETDEV=usb0 DUYDOAN5G_GEN=genA DUYDOAN5G_DHCP_TOKEN=genA_u1 DUYDOAN5G_IFINDEX=42 \
                interface=usb0 ip=10.10.10.5 subnet=255.255.255.0 sh "$r270/dialer_hook.sh" bound
        ) &
        _cb_pid=$!
        usleep 200000 2>/dev/null || sleep 1
        rm -f "$r270/run/dhcp4_active_tok_duydoan_5g" "$r270/run/dhcp4_lease_duydoan_5g"
        flock -u 6
        wait "$_cb_pid"
    ) 6>>"$r270/lock/duydoan5g_dhcp_cb_duydoan_5g.lock"
    [ ! -s "$r270/proto.log" ]
    [ ! -e "$r270/run/dhcp4_lease_duydoan_5g" ]

    # 6) Unified phone classifier: Samsung 04e8:6864 + ttyACM0, 05c6 + ADB ff/42/01, 05c6 without ADB, ipheth
    (
        . luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
        mkdir -p "$r270/psys/sam/sam:1.0/net/usb0" "$r270/psys/sam/sam:1.2/tty/ttyACM0"
        printf '04e8\n' > "$r270/psys/sam/idVendor"; printf '6864\n' > "$r270/psys/sam/idProduct"
        dd_is_usb_phone_sysfs "$r270/psys/sam" "rndis_host" "04e8" "6864"

        mkdir -p "$r270/psys/qc_adb/qc_adb:1.0/net/usb0" "$r270/psys/qc_adb/qc_adb:1.2"
        printf '05c6\n' > "$r270/psys/qc_adb/idVendor"; printf '9024\n' > "$r270/psys/qc_adb/idProduct"
        printf 'ff\n' > "$r270/psys/qc_adb/qc_adb:1.2/bInterfaceClass"
        printf '42\n' > "$r270/psys/qc_adb/qc_adb:1.2/bInterfaceSubClass"
        printf '01\n' > "$r270/psys/qc_adb/qc_adb:1.2/bInterfaceProtocol"
        dd_is_usb_phone_sysfs "$r270/psys/qc_adb" "rndis_host" "05c6" "9024"

        mkdir -p "$r270/psys/qc_mod/qc_mod:1.0/net/usb0"
        printf '05c6\n' > "$r270/psys/qc_mod/idVendor"; printf '9024\n' > "$r270/psys/qc_mod/idProduct"
        if dd_is_usb_phone_sysfs "$r270/psys/qc_mod" "rndis_host" "05c6" "9024"; then
            echo "FAIL: non-ADB 05c6 misclassified as phone" >&2; exit 1
        fi
        dd_is_usb_phone_sysfs "$r270/psys/qc_mod" "ipheth" "05ac" "12a8"
    )

    # 7) 4-field last_ip flush guard: same IP + same card_gen + was_drop=1 => ZERO conntrack/nft flushes; gen change => flush!
    (
        sed -n '/^flush_stale_datapath_on_ip_change() {$/,/^}$/p' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh > "$r270/flush.sh"
        . "$r270/flush.sh"
        interface="duydoan_5g"; IFNAME="usb0"
        ip() { echo "ip:$*" >> "$r270/flush.log"; }
        conntrack() { echo "ct:$*" >> "$r270/flush.log"; }
        nft() { echo "nft:$*" >> "$r270/flush.log"; }
        logger() { :; }
        flush_stale_datapath_on_ip_change "10.1.1.2" "" "10.1.1.2" "" "1" "i42:u:2-1:04e8:6864:SN1:2.3" "i42:u:2-1:04e8:6864:SN1:2.3"
        [ ! -s "$r270/flush.log" ]
        flush_stale_datapath_on_ip_change "10.1.1.2" "" "10.1.1.2" "" "0" "i42:u:2-1:04e8:6864:SN1:2.3" "i43:u:2-1:04e8:6864:SN2:2.4"
        grep -q '^ct:-D -f ipv4 -s 10.1.1.2' "$r270/flush.log"
    )

    # 8) Lock-free wait netdev arbitration: stateful eviction + fail-closed when mwan_auto refuses exit
    (
        sed -n '/^dd_claim_netdev_and_evict_mwan() {$/,/^}$/p' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh > "$r270/arb.sh"
        sed -n '/^dd_release_claimed_netdev() {$/,/^}$/p' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh >> "$r270/arb.sh"
        . luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
        . "$r270/arb.sh"
        WWAN_RUN_DIR="$r270/run"; WWAN_LOCK_DIR="$r270/lock"; DOANDUY_UCI_CFG_DIR="$r270/cfg"
        interface="duydoan_5g"; IFNAME="usb0"; MY_START_TICKS="${_my_t:-0}"; DIALER_GEN="genB"
        logger() { :; }
        printf '1\n' > "$r270/mwan_live"
        ubus() {
            case "$1" in
                list) [ -e "$r270/mwan_live" ] && echo "network.interface.mwan_auto_usb0" ;;
                call)
                    ( flock -x -n 9 2>/dev/null ) 9>>"$r270/lock/doanduy_netdev_usb0.lock" || echo "LOCK_HELD_DURING_WAIT" > "$r270/arb.err"
                    echo "evict:$*" >> "$r270/arb.log"
                    [ "${3:-}" = "remove" ] && [ "${MOCK_MWAN_STUCK:-0}" != "1" ] && rm -f "$r270/mwan_live"
                    ;;
            esac
        }
        rm -f "$r270/run/claimed_netdev_usb0"
        dd_claim_netdev_and_evict_mwan "usb0"
        [ ! -e "$r270/arb.err" ]
        grep -q '^evict:call network.interface.mwan_auto_usb0 remove$' "$r270/arb.log"
        grep -q '^duydoan_5g|' "$r270/run/claimed_netdev_usb0"
        dd_release_claimed_netdev "usb0"
        [ ! -e "$r270/run/claimed_netdev_usb0" ]

        # Fail-closed when mwan_auto_usb0 refuses to exit within 2s
        printf '1\n' > "$r270/mwan_live"
        if MOCK_MWAN_STUCK=1 dd_claim_netdev_and_evict_mwan "usb0"; then
            echo "FAIL: stuck mwan_auto did not fail closed" >&2; exit 1
        fi
        [ ! -e "$r270/run/claimed_netdev_usb0" ]
    )

    # 9) doanduy_mwan prune keeps healthy unclaimed mwan_auto_usb1 while removing claimed mwan_auto_usb0
    (
        mkdir -p "$r270/mwan_run" "$r270/sys/class/net/usb1"
        printf '1\n' > "$r270/sys/class/net/usb1/carrier"
        printf 'duydoan_5g|%s|%s|genM\n' "$$" "${_my_t:-0}" > "$r270/run/claimed_netdev_usb0"
        printf 'mwan_auto_usb0|usb0|10\nmwan_auto_usb1|usb1|10\n' > "$r270/mwan_run/auto_dyn_ifaces"
        sed -n '/^auto_attach_orphan_uplinks() {$/,/^}$/p' luci-app-doanduy-modem/root/usr/bin/doanduy_mwan > "$r270/mwan_fn.sh"
        . "$r270/mwan_fn.sh"
        RUN_DIR="$r270/mwan_run"; WWAN_RUN_DIR="$r270/run"; DOANDUY_UCI_CFG_DIR="$r270/cfg"; LAN_DEVS="br-lan"; LAST_AUTO_ATTACH_TS=0
        DOANDUY_MODEM_COMMON_LIB="$PWD/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh"
        DOANDUY_STASH_LIB="$PWD/luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh"
        mono_s() { echo 100; }
        ensure_run_dir() { mkdir -p "$RUN_DIR"; }
        is_safe_name() { return 0; }
        is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
        _mwan_read_wired_mesh_dev() { echo ""; }
        classify_wan_kind() { echo "usb_tether"; }
        is_excluded_iface() { return 1; }
        log_evt() { echo "$*" >> "$r270/mwan.log"; }
        ubus() {
            if [ "$1" = "call" ] && [ "$2" = "network.interface" ]; then
                echo '{"interface":[]}'
            else
                echo "UBUS:$*" >> "$r270/mwan_ubus.log"
            fi
        }
        # Stub /sys/class/net via sed only for this isolated function check
        sed -i "s|/sys/class/net|$r270/sys/class/net|g; s|/var/lock/doanduy_netdev_|$r270/lock/doanduy_netdev_|g" "$r270/mwan_fn.sh"
        . "$r270/mwan_fn.sh"
        auto_attach_orphan_uplinks 1
        grep -q 'UBUS:call network.interface.mwan_auto_usb0 remove' "$r270/mwan_ubus.log"
        if grep -q 'mwan_auto_usb1 remove' "$r270/mwan_ubus.log"; then
            echo "FAIL: healthy unclaimed mwan_auto_usb1 was pruned" >&2; exit 1
        fi
        grep -q '^mwan_auto_usb1|usb1|10$' "$r270/mwan_run/auto_dyn_ifaces"
        if grep -q '^mwan_auto_usb0|' "$r270/mwan_run/auto_dyn_ifaces"; then
            echo "FAIL: claimed mwan_auto_usb0 stayed in auto_dyn_ifaces" >&2; exit 1
        fi
    )

    # 10) doanduy_dialer_stash.sh round-trip preserves auto=0 & qmap_mux=4 and elects at most one profile
    (
        mkdir -p "$r270/st_cfg" "$r270/st_sys/class/net/usb0" "$r270/st_sys/bus/usb/devices/2-1/2-1:1.0/net/usb0" "$r270/st_sys/bus/usb/drivers/rndis_host"
        ln -sf "$r270/st_sys/bus/usb/drivers/rndis_host" "$r270/st_sys/bus/usb/devices/2-1/2-1:1.0/driver"
        ln -sf "$r270/st_sys/bus/usb/devices/2-1/2-1:1.0" "$r270/st_sys/class/net/usb0/device"
        printf '04e8\n' > "$r270/st_sys/bus/usb/devices/2-1/idVendor"
        printf '6864\n' > "$r270/st_sys/bus/usb/devices/2-1/idProduct"
        printf '1\n' > "$r270/st_sys/class/net/usb0/carrier"
        cat << 'EOF_NET' > "$r270/st_cfg/network"
config interface 'duydoan_5g'
	option proto 'duydoan5g'
	option apn 'v-internet'
	option auto '0'
	option qmap_mux '4'

config interface 'duydoan_5g_b'
	option proto 'duydoan5g'
	option apn 'internet'
	option auto '1'
EOF_NET
        cat << 'EOF_FW' > "$r270/st_cfg/firewall"
config zone
	option name 'wan'
	list network 'wan'
EOF_FW
        . luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
        uci() {
            _uc_dir="$r270/st_cfg"
            while [ $# -gt 0 ]; do
                case "$1" in
                    -c) _uc_dir="$2"; shift 2 ;;
                    -q) shift ;;
                    *) break ;;
                esac
            done
            _uc_cmd="${1:-}"; shift || true
            case "$_uc_cmd" in
                show)
                    _uc_pkg="${1:-}"; _uc_f="$_uc_dir/$_uc_pkg"
                    [ -f "$_uc_f" ] || return 0
                    awk -v p="$_uc_pkg" -v q="'" '
                        /^config / { t=$2; n=$3; gsub(q,"",n); sec=(n!=""?n:"@sec"); print p "." sec "=" t; next }
                        /^[[:space:]]*(option|list) / { k=$2; sub(/^[[:space:]]*(option|list)[[:space:]]+[^[:space:]]+[[:space:]]+/,""); print p "." sec "." k "=" $0 }
                    ' "$_uc_f"
                    ;;
                get)
                    _uc_key="${1:-}"; _uc_pkg="${_uc_key%%.*}"; _uc_rest="${_uc_key#*.}"; _uc_sec="${_uc_rest%%.*}"; _uc_opt=""
                    [ "$_uc_rest" != "$_uc_sec" ] && _uc_opt="${_uc_rest#*.}"
                    _uc_f="$_uc_dir/$_uc_pkg"
                    [ -f "$_uc_f" ] || return 1
                    awk -v s="$_uc_sec" -v o="$_uc_opt" -v q="'" '
                        /^config / { cur=$3; gsub(q,"",cur); typ=$2; if (cur==s && o=="") { print typ; f=1; exit } next }
                        cur==s && o!="" && $1 ~ /^(option|list)$/ && $2==o { sub(/^[[:space:]]*(option|list)[[:space:]]+[^[:space:]]+[[:space:]]+/,""); if (substr($0,1,1)==q) $0=substr($0,2); if (substr($0,length($0),1)==q) $0=substr($0,1,length($0)-1); print; f=1 }
                        END { exit (f?0:1) }
                    ' "$_uc_f"
                    ;;
                set|add_list)
                    _uc_kv="${1:-}"; _uc_lhs="${_uc_kv%%=*}"; _uc_val="${_uc_kv#*=}"; _uc_pkg="${_uc_lhs%%.*}"; _uc_rest="${_uc_lhs#*.}"; _uc_sec="${_uc_rest%%.*}"; _uc_opt=""
                    [ "$_uc_rest" != "$_uc_sec" ] && _uc_opt="${_uc_rest#*.}"
                    _uc_f="$_uc_dir/$_uc_pkg"; touch "$_uc_f"
                    if [ -z "$_uc_opt" ]; then
                        printf "config %s '%s'\n" "$_uc_val" "$_uc_sec" >> "$_uc_f"
                    else
                        awk -v s="$_uc_sec" -v o="$_uc_opt" -v v="$_uc_val" -v c="$_uc_cmd" -v q="'" '
                            /^config / { if (in_s && !done && c=="set") { printf "\toption %s %s%s%s\n", o, q, v, q; done=1 }; cur=$3; gsub(q,"",cur); in_s=(cur==s); print; next }
                            in_s && c=="set" && $1=="option" && $2==o { printf "\toption %s %s%s%s\n", o, q, v, q; done=1; next }
                            { print }
                            END { if (in_s && !done) printf "\t%s %s %s%s%s\n", (c=="add_list"?"list":"option"), o, q, v, q }
                        ' "$_uc_f" > "$_uc_f.t" && mv "$_uc_f.t" "$_uc_f"
                    fi
                    ;;
                delete)
                    _uc_lhs="${1:-}"; _uc_pkg="${_uc_lhs%%.*}"; _uc_rest="${_uc_lhs#*.}"; _uc_sec="${_uc_rest%%.*}"; _uc_opt=""
                    [ "$_uc_rest" != "$_uc_sec" ] && _uc_opt="${_uc_rest#*.}"
                    _uc_f="$_uc_dir/$_uc_pkg"; [ -f "$_uc_f" ] || return 0
                    if [ -z "$_uc_opt" ]; then
                        awk -v s="$_uc_sec" -v q="'" '/^config /{cur=$3; gsub(q,"",cur); skip=(cur==s)} !skip{print}' "$_uc_f" > "$_uc_f.t" && mv "$_uc_f.t" "$_uc_f"
                    else
                        awk -v s="$_uc_sec" -v o="$_uc_opt" -v q="'" '/^config /{cur=$3; gsub(q,"",cur); in_s=(cur==s)} !(in_s && $1 ~ /^(option|list)$/ && $2==o){print}' "$_uc_f" > "$_uc_f.t" && mv "$_uc_f.t" "$_uc_f"
                    fi
                    ;;
                commit) : ;;
            esac
        }
        DOANDUY_UCI_CFG_DIR="$r270/st_cfg" DOANDUY_STASH_LOCK="$r270/lock/stash.lock" WWAN_SYSFS="$r270/st_sys" DOANDUY_STASH_NO_RELOAD=1 \
            . luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh
        dd_dialer_park_iface "duydoan_5g" "no_sim"
        dd_dialer_park_iface "duydoan_5g_b" "no_sim"
        # Single-profile election skips auto=0 profile and unparks ONLY duydoan_5g_b
        dd_dialer_try_unpark_for_uplink "usb0" "usb:2-1"
        [ "$(uci -c "$r270/st_cfg" -q get network.duydoan_5g_b.proto)" = "duydoan5g" ]
        [ -z "$(uci -c "$r270/st_cfg" -q get network.duydoan_5g.proto 2>/dev/null || true)" ]
        # Direct unpark of auto=0 profile preserves auto=0 and qmap_mux=4
        dd_dialer_unpark_iface "duydoan_5g"
        [ "$(uci -c "$r270/st_cfg" -q get network.duydoan_5g.auto)" = "0" ]
        [ "$(uci -c "$r270/st_cfg" -q get network.duydoan_5g.qmap_mux)" = "4" ]
    )

    # 11) run_at_dhcp_monitor same-name usb0 ifindex swap triggers dd_teardown_dynamic_dhcpv6 + reexec_on_vanish "force_redetect"
    (
        sed -n '/^run_at_dhcp_monitor() {$/,/^}$/p' luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh > "$r270/swap_mon.sh"
        . "$r270/swap_mon.sh"
        mkdir -p "$r270/sw_sys/class/net/usb0" "$r270/sw_run" "$r270/sw_lock"
        printf '42\n' > "$r270/sw_sys/class/net/usb0/ifindex"
        printf '1\n' > "$r270/sw_sys/class/net/usb0/carrier"
        WWAN_SYSFS="$r270/sw_sys"; WWAN_RUN_DIR="$r270/sw_run"; WWAN_LOCK_DIR="$r270/sw_lock"
        STOP_REQ=0; MODE="phone_dhcp"; LSUSB_HOSTLESS_DHCP=0; AT_PORT=""; IFNAME="usb0"; interface="duydoan_5g"
        mtu=1460; pdptype="ipv4"; MODEM_PDP_IDX=1; MODEM_VENDOR="phone"; MODEM_PLATFORM="rndis_host"
        DIALER_GEN="genS"; DIALING_FLAG="$r270/sw_dial"; UDHCPC_PID=""; UDHCPC_START=""; ODHCP6C_PID=""; ODHCP6C_START=""; UDHCPC_PID_FILE="$r270/sw_ud.pid"
        uci() { echo "interface"; }
        detach_bridge_master() { :; }
        ip() { :; }
        dd_phase_set() { :; }
        proc_start_ticks() { echo 123; }
        stop_pid_graceful() { :; }
        dd_revoke_dhcp4_client() { echo "REVOKE" >> "$r270/sw.log"; }
        dd_teardown_dynamic_dhcpv6() { echo "TD_V6" >> "$r270/sw.log"; }
        dd_release_claimed_netdev() { echo "REL:$1" >> "$r270/sw.log"; }
        reexec_on_vanish() { echo "REEXEC:${1:-}" >> "$r270/sw.log"; }
        interruptible_sleep() { printf '99\n' > "$r270/sw_sys/class/net/usb0/ifindex"; }
        run_at_dhcp_monitor
        grep -q '^TD_V6$' "$r270/sw.log"
        grep -q '^REEXEC:force_redetect$' "$r270/sw.log"
    )
)

echo 'WWAN control/data pairing, USB and PCIe slot selection, unplug, EM919x PCIe, upgrade inhibit, r186 dialer hardening, XMM ttyACM2/XDNS/NCM, per-slot AT lock, lsusb 4G/5G protocol matrix, r270 phone_dhcp/arbitration/flush regressions, and ambiguous link checks passed.'
