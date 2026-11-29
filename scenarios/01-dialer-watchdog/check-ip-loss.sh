#!/bin/sh
set -eu
source_file=${1:-luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh}
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
sed -n '/^watchdog_interface_enabled()/,/^heal_tier2_wwan_session()/p' "$source_file" |
    sed '$d;s|/tmp/doanduy-lease-reset-|$fixture/reset-|;s|/tmp/sms_sending.lock|$fixture/sms.lock|' > "$fixture/lease.sh"
. "$fixture/lease.sh"

fixture_tick=1000
v4=0 v6=0 pending=false autostart=true identity=usb:2c7c:0800:2:9
action_count=0
uci() { case "$3" in *.proto) echo duydoan5g ;; esac; }
mono_sec() { echo "$fixture_tick"; }
ubus() { echo '{}'; }
jsonfilter() {
    case "$2" in '@.l3_device') echo wwan0 ;; '@.autostart') echo "$autostart" ;; '@.pending') echo "$pending" ;; esac
}
ip() {
    case "$1:$v4:$v6" in -4:1:*) echo 'inet 192.0.2.2/24' ;; -6:*:1) echo 'inet6 2001:db8::2/64' ;; esac
}
wwan_physical_node() { echo /sys/devices/fixture/card; }
wwan_card_identity() { echo "$identity"; }
reset_wwan_after_ip_loss() {
    [ "$1" = fixture ] && [ "$2" = /sys/devices/fixture/card ] && [ "$3" = "$identity" ] || return 1
    action_count=$((action_count + 1))
}
poll() { monitor_wwan_lease fixture || true; }

poll
[ "$action_count" = 0 ] && [ "$WWAN_IP_LOSS_PENDING" = 0 ]
v4=1; poll
v4=0; v6=1; fixture_tick=1020; poll
[ "$action_count" = 0 ] && [ "$WWAN_IP_LOSS_PENDING" = 0 ]
v6=0; fixture_tick=1030; poll
[ "$WWAN_IP_LOSS_PENDING" = 1 ]
fixture_tick=1059; poll; [ "$action_count" = 0 ]
touch "$fixture/sms.lock"; fixture_tick=1060; poll; [ "$action_count" = 0 ]; rm "$fixture/sms.lock"
poll; [ "$action_count" = 1 ]
fixture_tick=1999; poll; [ "$action_count" = 1 ]

v4=1; poll; v4=0; fixture_tick=2000; pending=true; poll
fixture_tick=2179; poll; [ "$action_count" = 1 ]
fixture_tick=2180; poll; [ "$action_count" = 2 ]

pending=false; v4=1; poll; v4=0; fixture_tick=3200; poll
autostart=false; fixture_tick=3235; poll
[ "$WWAN_INTERFACE_PAUSED" = 1 ] && [ "$action_count" = 2 ]
autostart=true; v4=1; poll; v4=0; identity=usb:2c7c:0800:2:10; fixture_tick=4200; poll
[ "$action_count" = 2 ] && [ "$WWAN_IP_LOSS_PENDING" = 0 ]
echo 'IP loss passed: initial startup, IPv6 remaining, delay, SMS lock, pending session, one reset, manual down and device replacement.'
