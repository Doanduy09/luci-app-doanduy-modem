#!/bin/sh
set -eu

dialer=${1:-luci-app-doanduy-modem/root/usr/bin/smart_modem_watchdog.sh}
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
mkdir "$fixture/wwan0"
sed -n '/^record_probe_state() {$/,/^mono_sec() {$/p' "$dialer" | sed '$d;s|/sys/class/net/|$fixture/|' > "$fixture/probe.sh"
. "$fixture/probe.sh"

get_smart_iface() { echo cellular; }
ubus() { echo '{}'; }
jsonfilter() { case "$2" in '@.up') echo true ;; '@.l3_device') echo wwan0 ;; esac; }
logger() { :; }
ip() {
    case "$1:$scenario" in
        -6:ipv6|-4:alternate|-4:portal) printf 'fixture address\n' ;;
    esac
}
ping() {
    [ "$2" = -I ] && [ "$3" = wwan0 ] || { echo unbound >> "$fixture/errors"; return 1; }
    [ "$scenario" = ipv6 ] && [ "$1" = -6 ]
}
curl() {
    if [ "$1" != --interface ] || [ "$2" != wwan0 ]; then
        echo unbound >> "$fixture/errors"
        printf 204
    elif [ "$scenario" = portal ]; then
        printf 302
    else
        return 1
    fi
}

scenario=ipv6
check_internet_status
[ "$WATCHDOG_PROBE_STATE" = reachable_ipv6_http_unverified ]
scenario=alternate
if check_internet_status; then exit 1; fi
[ "$WATCHDOG_PROBE_STATE" = offline ]
scenario=portal
if check_internet_status; then exit 1; fi
[ "$WATCHDOG_PROBE_STATE" = captive_portal ]
rm -r "$fixture/wwan0"
if check_internet_status; then exit 1; fi
[ "$WATCHDOG_PROBE_STATE" = link_down ]
[ ! -e "$fixture/errors" ]
echo 'Watchdog passed IPv6-only, alternate default route, captive portal, and missing-link tests.'
