#!/bin/sh
set -eu
source_file=${1:-luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh}
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
sed -n '/^watchdog_interface_enabled()/,/^heal_tier2_wwan_session()/p' "$source_file" |
    sed '$d;s|/tmp/doanduy-lease-reset-|$fixture/reset-|;s|/tmp/sms_sending.lock|$fixture/sms.lock|' > "$fixture/lease.sh"
. "$fixture/lease.sh"

fixture_tick=1000
v4=0 v6=0 pending=false autostart=true identity=usb:2c7c:0800:2:9 pdptype=ipv6
action_count=0
uci() { case "$3" in *.proto) echo duydoan5g ;; *.pdptype) echo "$pdptype" ;; esac; }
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
v4=0; v6=1; poll
v4=0; v6=1; fixture_tick=1020; poll
[ "$action_count" = 0 ] && [ "$WWAN_IP_LOSS_PENDING" = 0 ]
v6=0; fixture_tick=1030; poll
[ "$WWAN_IP_LOSS_PENDING" = 1 ]
fixture_tick=1059; poll; [ "$action_count" = 0 ]
touch "$fixture/sms.lock"; fixture_tick=1060; poll; [ "$action_count" = 0 ]; rm "$fixture/sms.lock"
poll; [ "$action_count" = 1 ]
fixture_tick=1999; poll; [ "$action_count" = 1 ]

# Dual-stack IPv4 loss MUST NOT be masked by surviving IPv6 when IPv4 was previously held!
pdptype=ipv4v6
v4=1; v6=1; fixture_tick=2000; poll
v4=0; v6=1; fixture_tick=2010; poll
[ "$WWAN_IP_LOSS_PENDING" = 1 ] && [ "$action_count" = 1 ]
fixture_tick=2040; poll; [ "$action_count" = 2 ]
# Returning ONLY IPv4 after dual-stack loss MUST NOT mark dual-stack healthy while IPv6 is still down!
v4=1; v6=0; fixture_tick=2050; poll
grep -qx 'HAD_V6=1' "$fixture/reset-fixture.state"
grep -qx 'ATTEMPTED=1' "$fixture/reset-fixture.state"
# Escalation from partial single-family reset to total blackout (v4=0, v6=0) MUST recover once pending expires!
v4=0; v6=0; fixture_tick=3000; pending=true; poll
fixture_tick=3179; poll; [ "$action_count" = 2 ]
fixture_tick=3180; poll; [ "$action_count" = 3 ]
# After dual-loss reset, returning ONLY IPv4 MUST STILL retain HAD_V6=1 (never wipe both families!)
v4=1; v6=0; fixture_tick=3200; poll
grep -qx 'HAD_V6=1' "$fixture/reset-fixture.state"
grep -qx 'ATTEMPTED=1' "$fixture/reset-fixture.state"
# Full dual-stack recovery resets ATTEMPTED=0 cleanly
pending=false; v4=1; v6=1; fixture_tick=4100; poll
v4=0; v6=0; fixture_tick=4200; poll
autostart=false; fixture_tick=4235; poll
[ "$WWAN_INTERFACE_PAUSED" = 1 ] && [ "$action_count" = 3 ]
autostart=true; v4=1; v6=1; poll; v4=0; v6=0; identity=usb:2c7c:0800:2:10; fixture_tick=5200; poll
[ "$action_count" = 3 ] && [ "$WWAN_IP_LOSS_PENDING" = 0 ]

# S01-5: Dual-WWAN interleaved per-interface lease state isolation
v4_a=1; v4_b=1; id_a=usb:2c7c:0800:2:9; id_b=usb:0e8d:7127:2:11; reset_ifaces=""
ubus() {
    case "$2" in
        network.interface.iface_a) printf 'iface_a\n' ;;
        network.interface.iface_b) printf 'iface_b\n' ;;
    esac
}
jsonfilter() {
    local src
    src=$(cat)
    case "$2" in
        '@.l3_device') [ "$src" = "iface_a" ] && echo wwan0 || echo wwan1 ;;
        '@.autostart') echo true ;;
        '@.pending') echo false ;;
    esac
}
ip() {
    case "$1:$5:$v4_a:$v4_b" in
        -4:wwan0:1:*) echo 'inet 192.0.2.2/24' ;;
        -4:wwan1:*:1) echo 'inet 192.0.2.3/24' ;;
    esac
}
wwan_physical_node() {
    case "$1" in
        *wwan0*) echo /sys/devices/fixture/card_a ;;
        *wwan1*) echo /sys/devices/fixture/card_b ;;
    esac
}
wwan_card_identity() {
    case "$1" in
        *card_a) echo "$id_a" ;;
        *card_b) echo "$id_b" ;;
    esac
}
reset_wwan_after_ip_loss() { reset_ifaces="${reset_ifaces}$1 "; }
fixture_tick=5000
monitor_wwan_lease iface_a || true
monitor_wwan_lease iface_b || true
v4_b=0
fixture_tick=5010
monitor_wwan_lease iface_a || true
monitor_wwan_lease iface_b || true
[ "$WWAN_IP_LOSS_PENDING" = 1 ]
fixture_tick=5040
monitor_wwan_lease iface_a || true
monitor_wwan_lease iface_b || true
[ "$reset_ifaces" = "iface_b " ]

# S01-c1: Active dialer BACKOFF phase (wd_dialer_phase_protected) MUST defer monitor_wwan_lease even after 30s
reset_ifaces=""
wd_dialer_phase_protected() { [ "$1" = "iface_c" ] && return 0 || return 1; }
v4_c=1
monitor_wwan_lease iface_c || true
v4_c=0; fixture_tick=6000; monitor_wwan_lease iface_c || true
fixture_tick=6045; monitor_wwan_lease iface_c || true
[ -z "$reset_ifaces" ]

echo 'IP loss passed: initial startup, IPv6 remaining, delay, SMS lock, phase guard, pending session, one reset, manual down, device replacement, and dual-WWAN per-interface isolation.'
