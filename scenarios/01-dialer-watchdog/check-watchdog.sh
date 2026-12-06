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

# 2. Verify monitor_5g_recovery (respects 4G lock, avoids 4G-only disruption, Stage A SELRAT=0F, Stage B traffic guard + backoff)
mkdir -p "$fixture/wwan0/statistics" "$fixture/dev"
echo 0 > "$fixture/wwan0/statistics/rx_bytes"
echo 0 > "$fixture/wwan0/statistics/tx_bytes"
printf '' > "$fixture/at_tty"

sed -n '/^probe_modem_rat_state() {$/,/^HEALTHY_STREAK=0$/p' "$dialer" | sed '$d;s|/sys/class/net/|$fixture/|g;s|sleep 2|sleep 0|g;s|-c "\$port"|-e "\$port"|g' > "$fixture/fn_5g.sh"
. "$fixture/fn_5g.sh"

LOG_FILE="$fixture/wd.log"
WATCHDOG_5G_FORCE_CHECK=1
WATCHDOG_5G_WAIT=0
WATCHDOG_META_FILE="$fixture/meta"
WATCHDOG_META_FALLBACK="$fixture/meta"
WATCHDOG_BAND_CFG="$fixture/band_cfg"
WATCHDOG_BAND_TMP="$fixture/band_tmp"
WATCHDOG_SEEN_5G_TMP="$fixture/seen_tmp"
WATCHDOG_SEEN_5G_CFG="$fixture/seen_cfg"
get_at_port() { echo "$fixture/at_tty"; }
get_smart_device() { echo "wwan0"; }
mono_sec() { echo "${MOCK_NOW:-1000}"; }

cat > "$fixture/meta" << 'EOF'
META_MODE='cm_mbim'
META_VENDOR='sierra'
EOF

# Case A: Explicit 4G lock -> never sends RAT change AT
echo "4g_ca" > "$fixture/band_cfg"
: > "$fixture/at_calls"
wd_at_cmd() { echo "$2" >> "$fixture/at_calls"; echo "System mode: LTE"; }
monitor_5g_recovery
monitor_5g_recovery
! grep -q 'SELRAT=' "$fixture/at_calls"
rm -f "$fixture/band_cfg"

# Case B: Pure 4G area (no seen_5g, COPS AcT=7) -> never toggles RF
: > "$fixture/at_calls"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") echo "System mode: LTE" ;;
        "AT+COPS?") echo '+COPS: 0,0,"Carrier",7' ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
! grep -qE 'SELRAT=0F|CFUN=4' "$fixture/at_calls"

# Case C: Sierra EM9190 stuck on 4G at SELRAT=00 with EN-DC tower (+COPS AcT=13) -> Stage A sets SELRAT=0F with 0s drop
: > "$fixture/at_calls"
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_SA_OK=0
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") [ "$MOCK_SA_OK" = "1" ] && echo "System mode: ENDC" || echo "System mode: LTE" ;;
        "AT+COPS?") echo '+COPS: 0,0,"Viettel Viettel",13' ;;
        "AT!SELRAT?") echo "!SELRAT: 00, Automatic" ;;
        "AT!SELRAT=0F") MOCK_SA_OK=1; echo "OK" ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
grep -qx 'AT!SELRAT=0F' "$fixture/at_calls"
! grep -qE 'SELRAT=04|CFUN=4' "$fixture/at_calls"
[ -f "$fixture/seen_tmp" ]
[ "$NR_RETRY_CNT" -eq 0 ]

# Case D: Sierra already on SELRAT=0F experiencing normal 3GPP 5G NSA idle LTE SCG release -> ZERO destructive SELRAT=04 or CFUN=4 writes!
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_NOW=2000
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") echo "System mode: LTE" ;;
        "AT!SELRAT?") echo "!SELRAT: 0F, LTE and NR5G only" ;;
    esac
}
: > "$fixture/at_calls"
modem_link_is_idle() { return 0; }
monitor_5g_recovery
monitor_5g_recovery
monitor_5g_recovery
! grep -qE 'AT!SELRAT=04|AT\+CFUN=4|AT\+CFUN=1' "$fixture/at_calls"

# Verify Stage A cooldown blocks repeated RAT writes for 1 hour even after transient 5G sample
STUCK_4G_STREAK=0; NR_NEXT_TRY_TS=0; MOCK_NOW=2500
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") echo "System mode: LTE" ;;
        "AT!SELRAT?") echo "!SELRAT: 00, Automatic" ;;
        "AT!SELRAT=0F") echo "OK" ;;
    esac
}
: > "$fixture/at_calls"
monitor_5g_recovery
monitor_5g_recovery
grep -qx 'AT!SELRAT=0F' "$fixture/at_calls"
[ "$NR_NEXT_TRY_TS" -eq 6100 ]
: > "$fixture/at_calls"
MOCK_NOW=3000
monitor_5g_recovery
monitor_5g_recovery
! grep -qE 'SELRAT=|CFUN=' "$fixture/at_calls"


# Case E: Quectel stuck in LTE/AUTO restores mode_pref + rat_acq_order in Stage A (0s drop)
cat > "$fixture/meta" << 'EOF'
META_MODE='cm_qmi'
META_VENDOR='quectel'
META_PLATFORM='qualcomm'
EOF
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_NOW=3000; MOCK_Q_OK=0
: > "$fixture/at_calls"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        'AT+QENG="servingcell"') [ "$MOCK_Q_OK" = "1" ] && echo '+QENG: "NR5G-NSA",...' || echo '+QENG: "servingcell","NOCONN","LTE","FDD",452,04,...' ;;
        'AT+QNWPREFCFG="mode_pref"') echo '+QNWPREFCFG: "mode_pref",AUTO' ;;
        'AT+QNWPREFCFG="nr5g_disable_mode"') echo '+QNWPREFCFG: "nr5g_disable_mode",0' ;;
        'AT+QNWPREFCFG="rat_acq_order"') echo '+QNWPREFCFG: "rat_acq_order",LTE:NR5G:WCDMA' ;;
        'AT+QNWPREFCFG="mode_pref",LTE:NR5G') MOCK_Q_OK=1; echo "OK" ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
grep -qx 'AT+QNWPREFCFG="mode_pref",LTE:NR5G' "$fixture/at_calls"
grep -qx 'AT+QNWPREFCFG="rat_acq_order",NR5G:LTE' "$fixture/at_calls"
! grep -q 'AT+CFUN=4' "$fixture/at_calls"

# Case F: Fibocom FM350-GL at GTACT=20 preserves locked bands and switches to 17,6,3,<bands>
cat > "$fixture/meta" << 'EOF'
META_MODE='mtk_pcie'
META_VENDOR='fibocom'
META_PLATFORM='mediatek'
EOF
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_NOW=4000; MOCK_F_OK=0
: > "$fixture/at_calls"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT+C5GREG?") [ "$MOCK_F_OK" = "1" ] && echo '+C5GREG: 0,1' || echo '+C5GREG: 0,0' ;;
        "AT+GTCCINFO?") echo '1,4,452,04,657a,09068303,1700,27,103,76' ;;
        "AT+GTACT?") echo '+GTACT: 20,6,3,101,103,5041,5078' ;;
        "AT+GTACT=17,6,3,101,103,5041,5078") MOCK_F_OK=1; echo "OK" ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
grep -qx 'AT+GTACT=17,6,3,101,103,5041,5078' "$fixture/at_calls"
! grep -q 'AT+CFUN=4' "$fixture/at_calls"

# Case G: SIMCom 5G (SIM8200) switches CNMP=2 -> CNMP=109 when supported, Foxconn uses universal Stage B CFUN=4/1
cat > "$fixture/meta" << 'EOF'
META_MODE='cm_mbim'
META_VENDOR='simcom'
META_PLATFORM='qualcomm'
EOF
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_NOW=5000; MOCK_S_OK=0
: > "$fixture/at_calls"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT+C5GREG?") [ "$MOCK_S_OK" = "1" ] && echo '+C5GREG: 0,1' || echo '+C5GREG: 0,0' ;;
        "AT+CPSI?") echo '+CPSI: LTE,Online,...' ;;
        "AT+CNMP?") echo '+CNMP: 2' ;;
        "AT+CNMP=?") echo '+CNMP: (2,13,14,38,55,71,109)' ;;
        "AT+CNMP=109") MOCK_S_OK=1; echo "OK" ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
grep -qx 'AT+CNMP=109' "$fixture/at_calls"

cat > "$fixture/meta" << 'EOF'
META_MODE='cm_mbim'
META_VENDOR='foxconn'
META_PLATFORM='qualcomm'
EOF
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_NOW=6000; MOCK_FX_OK=0
: > "$fixture/at_calls"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT+C5GREG?") echo '+C5GREG: 0,0' ;;
        "AT+COPS?") echo '+COPS: 0,0,"Carrier",13' ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
! grep -qE 'AT\+CFUN=4|AT\+CFUN=1' "$fixture/at_calls"

echo 'Watchdog passed IPv6-only, alternate default route, captive portal, missing-link, and all-WWAN 5G recovery tests.'
