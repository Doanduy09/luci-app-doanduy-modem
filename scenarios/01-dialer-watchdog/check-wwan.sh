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
    mkdir -p "$ls_sys/class/net/usb0"
    (
        . "$ls_fix/dhcp_mon.sh"
        STOP_REQ=0; MODE="at_dhcp"; LSUSB_HOSTLESS_DHCP=1; AT_PORT=""; IFNAME="usb0"; interface="duydoan_5g"
        mtu=1460; pdptype="ipv4"; MODEM_PDP_IDX=1; MODEM_VENDOR="zte"; MODEM_PLATFORM="lte"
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

echo 'WWAN control/data pairing, USB and PCIe slot selection, unplug, EM919x PCIe, upgrade inhibit, r186 dialer hardening, XMM ttyACM2/XDNS/NCM, per-slot AT lock, lsusb 4G/5G protocol matrix, and ambiguous link checks passed.'
