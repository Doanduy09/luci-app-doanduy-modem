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

# S01-c2: Vendor-aware WWAN card reboot commands (free modem RAM across Quectel RM520N, Sierra, Fibocom, Huawei)
[ "$(_wd_select_card_reboot_cmds iface_a 'usb:1-1:1199:90d3:' 'EM9191')" = "AT!RESET|AT+CFUN=1,1" ]
[ "$(_wd_select_card_reboot_cmds iface_a 'usb:2-1:0e8d:7127:' 'FM350-GL')" = "AT+CFUN=15|AT+CFUN=1,1" ]
[ "$(_wd_select_card_reboot_cmds iface_a 'usb:2-1:2c7c:0801:' 'RM520N-GL')" = "AT+CFUN=1,1|" ]
[ "$(_wd_select_card_reboot_cmds iface_a 'usb:2-1:12d1:1506:' 'MH5000')" = "AT+CFUN=1,1|AT^RESET" ]

# S01-c3: Stale duydoan5g_dialing_<iface> + live PID MUST NOT block IP-loss card reboot forever (capped at 90s),
# and reacquiring IP after IP loss MUST write .reacquired marker so dead-after-reacquire triggers card reboot!
(
    sed -n '/^watchdog_interface_enabled()/,/^heal_tier2_wwan_session()/p' "$source_file" |
        sed "\$d;s|/tmp/doanduy-lease-reset-|$fixture/c3-|g;s|/tmp/sms_sending.lock|$fixture/sms.lock|g;s|/tmp/duydoan5g_dialing_|$fixture/dialing_|g" > "$fixture/lease_c3.sh"
    . "$fixture/lease_c3.sh"
    WD_RUN_DIR="$fixture/run"
    mkdir -p "$WD_RUN_DIR"
    printf '%s\n' "$$" > "$WD_RUN_DIR/duydoan5g_iface_d.pid"
    c3_v4=1; c3_ip="10.20.30.40"; c3_resets=0; fixture_tick=7000
    uci() { case "$3" in *.proto) echo duydoan5g ;; *.pdptype) echo ip ;; esac; }
    mono_sec() { echo "$fixture_tick"; }
    ubus() { echo '{}'; }
    jsonfilter() { case "$2" in '@.l3_device') echo wwan0 ;; '@.autostart') echo true ;; '@.pending') echo false ;; esac; }
    ip() { [ "$1" = "-4" ] && [ "$c3_v4" = "1" ] && echo "inet ${c3_ip}/24"; }
    wwan_physical_node() { echo /sys/devices/fixture/card_d; }
    wwan_card_identity() { echo "usb:2-1:2c7c:0801:ser1"; }
    wd_dialer_phase_protected() { return 1; }
    reset_wwan_after_ip_loss() { c3_resets=$((c3_resets + 1)); return 0; }

    monitor_wwan_lease iface_d || true
    # Lose IP while stale dialing flag & live PID exist
    touch "$fixture/dialing_iface_d"
    c3_v4=0; fixture_tick=7010; monitor_wwan_lease iface_d || true
    # At +50s (<90s), dialing guard still defers
    fixture_tick=7060; monitor_wwan_lease iface_d || true
    [ "$c3_resets" -eq 0 ]
    # At +95s (>=90s), stale dialing flag MUST NOT block card reboot!
    fixture_tick=7105; monitor_wwan_lease iface_d || true
    [ "$c3_resets" -eq 1 ]
    # Reacquire a new IP after loss -> .reacquired marker MUST be written
    rm -f "$fixture/dialing_iface_d" "$fixture/c3-iface_d.reacquired"
    c3_v4=1; c3_ip="10.20.30.99"; fixture_tick=7150; monitor_wwan_lease iface_d || true
    [ -s "$fixture/c3-iface_d.reacquired" ]
)

# S01-c4: Dialer flush_stale_datapath_on_ip_change MUST purge conntrack + fw4 flowtable on IP change or post-drop recovery
(
    dialer_file="luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh"
    sed -n '/^mark_last_ip_dropped()/,/^publish_netifd_up()/p' "$dialer_file" | sed '$d' > "$fixture/flush.sh"
    . "$fixture/flush.sh"
    interface="duydoan_5g"; IFNAME="wwan0"; WWAN_RUN_DIR="$fixture/drun"
    FLUSH_LOG="$fixture/flush.log"; : > "$FLUSH_LOG"
    ip() { printf 'ip %s\n' "$*" >> "$FLUSH_LOG"; }
    conntrack() { printf 'conntrack %s\n' "$*" >> "$FLUSH_LOG"; }
    nft() { printf 'nft %s\n' "$*" >> "$FLUSH_LOG"; return 0; }
    logger() { :; }
    # Same IP without drop -> no flush
    flush_stale_datapath_on_ip_change "10.1.1.2" "" "10.1.1.2" "" "0"
    [ ! -s "$FLUSH_LOG" ]
    # Changed IPv4 -> must flush old IPv4 conntrack + fw4 flowtable + route cache
    flush_stale_datapath_on_ip_change "10.1.1.2" "" "10.1.1.9" "" "0"
    grep -q 'conntrack -D -f ipv4 -s 10.1.1.2' "$FLUSH_LOG"
    grep -q 'conntrack -D -f ipv4 -q 10.1.1.2' "$FLUSH_LOG"
    grep -q 'nft flush flowtable inet fw4 ft' "$FLUSH_LOG"
    grep -q 'ip route flush cache' "$FLUSH_LOG"
    # Reacquired same IP after drop (was_drop=1) -> must STILL flush stale flows!
    : > "$FLUSH_LOG"
    flush_stale_datapath_on_ip_change "10.1.1.9" "" "10.1.1.9" "" "1"
    grep -q 'conntrack -D -f ipv4 -s 10.1.1.9' "$FLUSH_LOG"
    grep -q 'nft flush flowtable inet fw4 ft' "$FLUSH_LOG"
)

# S01-c5: Cross-slot device swap (old Quectel unplugged + new IPv4-only phone on usb0) MUST purge stale HAD_V6=1 state!
(
    printf 'NODE=/sys/devices/fixture/card_old\nID=usb:1-2:2c7c:0800:oldser\nHAD_V4=1\nHAD_V6=1\n' > "$fixture/reset-swap.state"
    uci() { case "$3" in *.proto) echo duydoan5g ;; *.pdptype) echo ipv4v6 ;; esac; }
    jsonfilter() { [ "$2" = '@.l3_device' ] && echo usb0; }
    ip() { [ "$1" = "-4" ] && echo "inet 10.105.105.160/24"; }
    wwan_physical_node() { [ "$1" = "/sys/class/net/usb0/device" ] && echo /sys/devices/fixture/card_phone || return 1; }
    wwan_card_identity() { [ "$1" = "/sys/devices/fixture/card_phone" ] && echo "usb:2-1:04e8:6864:phoneser" || return 1; }
    wd_card_ids_compatible() { [ "$1" = "$2" ]; }
    wwan_has_global_address usb0 swap
    [ ! -e "$fixture/reset-swap.state" ]
    # Also confirm wd_profile_matches_card returns 1 (proven rebind) even when card_old is unplugged!
    _pm_rc=0
    wd_profile_matches_card swap /sys/devices/fixture/card_old "usb:1-2:2c7c:0800:oldser" '{"l3_device":"usb0"}' || _pm_rc=$?
    [ "$_pm_rc" -eq 1 ]
)

echo 'IP loss passed: initial startup, IPv6 remaining, delay, SMS lock, phase guard, pending session, one reset, manual down, device replacement, dual-WWAN per-interface isolation, vendor card reboot, stale dialing timeout, IP-reacquire marker, conntrack/flowtable flush, and cross-slot HAD_V6 purge.'
