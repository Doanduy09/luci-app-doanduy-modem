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
    WWAN_SYSFS="$WWAN_SYSFS" \
    sh -c '
      set -eu
      . "$1"
      [ "$(dd_dialer_list_stashed)" = "" ]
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

echo 'WWAN control/data pairing, USB and PCIe slot selection, unplug and ambiguous link checks passed.'
