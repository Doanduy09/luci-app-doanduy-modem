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
        -6:ipv6|-4:alternate|-4:portal|-4:ipv4_only_ok|-4:dual_v6_fail|-6:dual_v6_fail) printf 'fixture address\n' ;;
    esac
}
ping() {
    [ "$2" = -I ] && [ "$3" = wwan0 ] || { echo unbound >> "$fixture/errors"; return 1; }
    { [ "$scenario" = ipv6 ] && [ "$1" = -6 ]; } || { [ "$scenario" = ipv4_only_ok ] && [ "$1" = -4 ]; } || { [ "$scenario" = dual_v6_fail ] && [ "$1" = -4 ]; }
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

scenario=dual_v6_fail
if check_internet_status; then exit 1; fi
[ "$WATCHDOG_PROBE_STATE" = v4_up_v6_degraded ]
[ "$WATCHDOG_FAMILY_STATE" = v4_up_v6_degraded ]
scenario=ipv4_only_ok
get_pdp_type_str() { echo IP; }
check_internet_status
[ "$WATCHDOG_PROBE_STATE" = reachable_ipv4_http_unverified ]
get_pdp_type_str() { echo IPV4V6; }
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
WD_LOCK_DIR="$fixture"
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
wd_renew_tty_lease_busy() { return 1; }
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
rm -f "$fixture/sa_ok"
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") [ -f "$fixture/sa_ok" ] && echo "System mode: ENDC" || echo "System mode: LTE" ;;
        "AT+COPS?") echo '+COPS: 0,0,"Viettel Viettel",13' ;;
        "AT!SELRAT=?") printf '00, Automatic\n04, LTE Only\n05, NR5G Only\n0F, LTE and NR5G only\nOK\n' ;;
        "AT!SELRAT?") [ -f "$fixture/sa_ok" ] && echo "!SELRAT: 0F, LTE and NR5G only" || echo "!SELRAT: 00, Automatic" ;;
        "AT!SELRAT=0F") : > "$fixture/sa_ok"; echo "OK" ;;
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
        "AT!SELRAT=?") printf '00, Automatic\n04, LTE Only\n05, NR5G Only\n0F, LTE and NR5G only\nOK\n' ;;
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
rm -f "$fixture/sa_ok"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") echo "System mode: LTE" ;;
        "AT!SELRAT=?") printf '00, Automatic\n04, LTE Only\n05, NR5G Only\n0F, LTE and NR5G only\nOK\n' ;;
        "AT!SELRAT?") [ -f "$fixture/sa_ok" ] && echo "!SELRAT: 0F, LTE and NR5G only" || echo "!SELRAT: 00, Automatic" ;;
        "AT!SELRAT=0F") : > "$fixture/sa_ok"; echo "OK" ;;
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

# Case D2: Sierra EM9190 02.08 (no 0F) with bmode=auto & LTE,NR5G enforces AT!SELACQ=NR5G,LTE via Stage A
printf 'auto\n' > "$fixture/band_cfg"
STUCK_4G_STREAK=0; NR_RETRY_CNT=0; NR_NEXT_TRY_TS=0; MOCK_NOW=3500; MOCK_S02_OK=0
: > "$fixture/at_calls"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT!GSTATUS?") [ "$MOCK_S02_OK" = "1" ] && printf 'System mode:   ENDC\nLTE band:      B3\nNR5G RSRP (dBm): -79\n' || printf 'System mode:   LTE\nLTE band:      B3\n' ;;
        "AT!SELRAT?") printf '00, Automatic\n' ;;
        "AT!SELRAT=?") printf '00, Automatic\n01, UMTS 3G Only\n04, LTE Only\n05, 5G Only\n0E, UMTS and LTE Only\n' ;;
        "AT!SELACQ?") [ "$MOCK_S02_OK" = "1" ] && printf '!SELACQ:\nNR5G\nLTE\nWCDMA\n' || printf '!SELACQ:\nLTE\nNR5G\nWCDMA\n' ;;
        "AT!SELACQ=NR5G,LTE") MOCK_S02_OK=1; printf 'OK\n' ;;
    esac
}
monitor_5g_recovery
monitor_5g_recovery
grep -qx 'AT!SELACQ=NR5G,LTE' "$fixture/at_calls"
! grep -q 'CFUN=' "$fixture/at_calls"
rm -f "$fixture/band_cfg"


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

# Case F2: 4G Fibocom (no 17 in AT+GTACT=?) must NOT be pushed AT+GTACT=17,6,3
: > "$fixture/at_calls"
sed -i "s/META_PLATFORM='mediatek'/META_PLATFORM='qualcomm'/" "$fixture/meta"
wd_at_cmd() {
    echo "$2" >> "$fixture/at_calls"
    case "$2" in
        "AT+GTACT?") echo '+GTACT: 4,2,1,101,103' ;;
        "AT+GTACT=?") echo '+GTACT: (1,2,4),(1,2,3)' ;;
    esac
}
enforce_5g_priority_stage_a /dev/ttyUSB2 fibocom qualcomm "$fixture/band_cfg" "$fixture/band_tmp" && exit 1
! grep -q 'AT+GTACT=17' "$fixture/at_calls"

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

# 3. S01-1: Verify dialer PID vs udhcpc PID separation + META_SLOT/META_PDP_IDX publication
root_dir=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
dialer_sh="$root_dir/luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh"
restart_sh="$root_dir/luci-app-doanduy-modem/root/usr/bin/restart_wwan"
uci_def="$root_dir/luci-app-doanduy-modem/root/etc/uci-defaults/99-luci-app-doanduy-modem"
grep -q 'UDHCPC_PID_FILE="/var/run/duydoan5g_udhcpc_' "$dialer_sh"
grep -q 'udhcpc -f -p "\$UDHCPC_PID_FILE"' "$dialer_sh"
grep -q 'META_SLOT=' "$dialer_sh"
grep -q 'META_PDP_IDX=' "$dialer_sh"

# 4. S01-1 & S01-2 & Round-2 (#4,#5,#7,#8,#9,#24): Positive teardown, per-slot recovery lock, netifd-only fallback, renewal lock guard, dnsmasq lock
mkdir -p "$fixture/t_run" "$fixture/t_lock" "$fixture/t_tmp" "$fixture/t_proc" "$fixture/t_dns" "$fixture/t_etc" \
         "$fixture/t_sys/class/net/wwanA" "$fixture/t_sys/class/tty/ttyUSB2" \
         "$fixture/t_sys/devices/usb1/1-2/1-2:1.2" "$fixture/t_sys/devices/usb1/1-2/1-2:1.4"
printf '2c7c\n' > "$fixture/t_sys/devices/usb1/1-2/idVendor"
printf '0801\n' > "$fixture/t_sys/devices/usb1/1-2/idProduct"
printf '1\n' > "$fixture/t_sys/devices/usb1/1-2/busnum"
printf '2\n' > "$fixture/t_sys/devices/usb1/1-2/devnum"
ln -s "$fixture/t_sys/devices/usb1/1-2/1-2:1.4" "$fixture/t_sys/class/net/wwanA/device"
ln -s "$fixture/t_sys/devices/usb1/1-2/1-2:1.2" "$fixture/t_sys/class/tty/ttyUSB2/device"
touch "$fixture/t_tmp/ttyUSB2"
cat > "$fixture/t_tmp/duydoan5g_modem_meta_wwan_a" << EOF
META_IFACE='wwan_a'
META_IFNAME='wwanA'
META_DRV='qmi_wwan'
META_MODE='at_cgact'
META_VENDOR='quectel'
META_PLATFORM='qualcomm'
META_AT_PORT='$fixture/t_tmp/ttyUSB2'
META_CTRL_DEV='/dev/cdc-wdm0'
META_SLOT='usb:1-2'
META_PDP_IDX='3'
EOF
cat > "$fixture/t_tmp/duydoan5g_modem_meta" << EOF
META_IFACE='wwan_other'
META_IFNAME='wwanB'
META_DRV='cdc_mbim'
META_MODE='cm_mbim'
META_AT_PORT='$fixture/t_tmp/ttyUSB9'
META_PDP_IDX='9'
EOF

sed -n '/^read_iface_meta_field() {$/,/^predictive_bts_cell_lock() {$/p' "$dialer" | \
    sed '$d' | \
    sed -e "s|/tmp/duydoan5g_modem_meta|$fixture/t_tmp/duydoan5g_modem_meta|g" \
        -e "s|/tmp/sms_sending.lock|$fixture/t_tmp/sms_sending.lock|g" \
        -e "s|/tmp/duydoan5g_dialing|$fixture/t_tmp/duydoan5g_dialing|g" \
        -e "s|/tmp/modem_healing.lock|$fixture/t_tmp/modem_healing.lock|g" \
        -e "s|/tmp/wd_interface|$fixture/t_tmp/wd_interface|g" \
        -e "s|/var/lock/modem_at.lock|$fixture/t_lock/modem_at.lock|g" \
        -e "s|/sys/class/|$fixture/t_sys/class/|g" \
        -e "s|/sys/devices/|$fixture/t_sys/devices/|g" \
        -e 's|\[ -c "\$port" \]|[ -e "$port" ]|g' \
        -e 's|\[ -x /usr/bin/doanduy-modem-port \]|false|g' > "$fixture/t_tiers.sh"

# Verify Tier 2 no longer kills umbim before netifd teardown and Tier 1 uses doanduy_dnsmasq.lock
! grep -q 'pgrep -f.*umbim' "$dialer"
grep -q 'doanduy_dnsmasq.lock' "$dialer"

(
    . "$fixture/t_tiers.sh"
    WD_RUN_DIR="$fixture/t_run"
    WD_LOCK_DIR="$fixture/t_lock"
    WD_TMP_DIR="$fixture/t_tmp"
    WD_SYSFS="$fixture/t_sys"
    WD_PROC_DIR="$fixture/t_proc"
    WD_T3_DIR="$fixture/t_etc"
    SMS_STATE_FILE="$fixture/t_etc/sms_schedule_state.dat"
    SMS_LEDGER_FILE="$fixture/t_etc/sms_tx_ledger.tsv"
    SMS_PKG_ACK_FILE="$fixture/t_etc/sms_pkg_ack.dat"
    SMS_Y_ACK_FILE="$fixture/t_etc/sms_y_ack.dat"
    WD_TEARDOWN_WAIT=2
    LOG_FILE="$fixture/t_wd.log"
    sleep() { :; }
    clean_stale_lock() { :; }
    get_pdp_type_str() { echo IPV4V6; }
    logger() { printf '%s\n' "$*" >> "$fixture/t_logger"; }
    ip() { :; }
    uci() {
        case "$*" in
            *network.wwan_a.proto*) echo duydoan5g ;;
            *network.wwan_a.apn*) echo v-internet ;;
            *network.wwan_a.pdptype*) echo ipv4v6 ;;
            *network.wwan_a.pdp_index*) echo "${MOCK_PDP_IDX:-4}" ;;
            *network.wwan_a.disabled*) echo 0 ;;
            *network.wwan_a.auto*) echo 1 ;;
            *network.wwan_b.disabled*) echo 0 ;;
            *network.wwan_b.auto*) echo 1 ;;
            *network.wwan_c.disabled*) echo 1 ;;
            *show\ network*) printf "network.wwan_a.proto='duydoan5g'\nnetwork.wwan_b.proto='duydoan5g'\nnetwork.wwan_c.proto='duydoan5g'\n" ;;
        esac
    }
    ubus() {
        printf '%s\n' "$*" >> "$fixture/t_ubus"
        case "$*" in
            *" down"*)
                MOCK_UP=false
                local _i="${2#network.interface.}"
                [ "${MOCK_SKIP_TD_MARKER:-0}" = "1" ] || date +%s > "$fixture/t_run/duydoan5g_teardown_done_${_i}"
                return 0 ;;
            *" up"*)
                MOCK_UP=true
                local _i="${2#network.interface.}"
                rm -f "$fixture/t_run/duydoan5g_teardown_done_${_i}" 2>/dev/null || true
                return 0 ;;
            *" status"*)
                [ "${MOCK_EMPTY_STATUS:-0}" = "1" ] && return 0
                if [ "${MOCK_UP:-true}" = "true" ]; then
                    printf '{"up":true,"pending":false,"available":true,"autostart":%s,"l3_device":"wwanA"}\n' "${MOCK_AUTOSTART:-true}"
                else
                    printf '{"up":false,"pending":false,"available":true,"autostart":%s}\n' "${MOCK_AUTOSTART:-true}"
                fi
                return 0 ;;
        esac
    }
    jsonfilter() {
        local j
        j=$(cat)
        case "$2" in
            '@.up') printf '%s' "$j" | sed -n 's/.*"up":\([a-z]*\).*/\1/p' ;;
            '@.pending') printf '%s' "$j" | sed -n 's/.*"pending":\([a-z]*\).*/\1/p' ;;
            '@.autostart') printf '%s' "$j" | sed -n 's/.*"autostart":\([a-z]*\).*/\1/p' ;;
            '@.l3_device') printf '%s' "$j" | sed -n 's/.*"l3_device":"\([^"]*\)".*/\1/p' ;;
        esac
    }
    wwan_bound_port() { [ "$1" = "wwan_a" ] && printf '%s\n' "$fixture/t_tmp/ttyUSB2"; }
    wd_at_cmd() { printf '%s|%s|%s\n' "$1" "$2" "${4:-}" >> "$fixture/t_at"; echo "OK"; }
    wait_recovery_online() { RECOVERY_ELAPSED=1; return 0; }
    awk() {
        case "$*" in
            *"/proc/uptime"*) echo 500 ;;
            *) command awk "$@" ;;
        esac
    }

    # S01-5: discover_watchdog_ifaces discovers BOTH enabled duydoan5g interfaces and skips disabled
    iflist=$(discover_watchdog_ifaces)
    [ "$iflist" = "wwan_a wwan_b" ]

    # Item #4: wait_wwan_teardown MUST fail closed on empty ubus status, live umbim process, AND missing teardown marker!
    MOCK_EMPTY_STATUS=1
    if wait_wwan_teardown wwan_a usb:1-2 1 /dev/cdc-wdm0 wwanA 0; then exit 1; fi
    MOCK_EMPTY_STATUS=0; MOCK_UP=false
    rm -f "$fixture/t_run/duydoan5g_teardown_done_wwan_a"
    if wait_wwan_teardown wwan_a usb:1-2 1 /dev/cdc-wdm0 wwanA 1; then exit 1; fi
    mkdir -p "$fixture/t_proc/99991"
    printf 'umbim\0-d\0/dev/cdc-wdm0\0disconnect\0' > "$fixture/t_proc/99991/cmdline"
    if wait_wwan_teardown wwan_a usb:1-2 1 /dev/cdc-wdm0 wwanA 0; then exit 1; fi
    rm -rf "$fixture/t_proc/99991"

    # Item #9: Owned doanduy_sms_renew.lock blocks Tier 2 and Tier 3 cleanly!
    : > "$fixture/t_at"; : > "$fixture/t_ubus"; MOCK_UP=true
    ( flock -x 7; command sleep 5 ) 7>"$fixture/t_lock/doanduy_sms_renew.lock" &
    r_hold=$!
    command sleep 0.2 2>/dev/null || command sleep 1
    if heal_tier2_wwan_session wwan_a >/dev/null 2>&1; then kill "$r_hold" 2>/dev/null || true; exit 1; fi
    if heal_tier3_cfun_cell_failover wwan_a >/dev/null 2>&1; then kill "$r_hold" 2>/dev/null || true; exit 1; fi
    kill "$r_hold" 2>/dev/null || true; wait "$r_hold" 2>/dev/null || true
    [ ! -s "$fixture/t_ubus" ]

    # Item #7: Administratively down (autostart=false) interface is NEVER bounced by Tier 2 or Tier 3!
    : > "$fixture/t_ubus"; MOCK_UP=false; MOCK_AUTOSTART=false
    if heal_tier2_wwan_session wwan_a >/dev/null 2>&1; then exit 1; fi
    if heal_tier3_cfun_cell_failover wwan_a >/dev/null 2>&1; then exit 1; fi
    ! grep -q ' up$' "$fixture/t_ubus"
    ! grep -q ' down$' "$fixture/t_ubus"
    MOCK_AUTOSTART=true

    # S01-1 / Item #4: Hold physical-slot lock while running Tier 3 -> MUST abort CFUN, restore up, return 1
    : > "$fixture/t_at"; : > "$fixture/t_ubus"; MOCK_UP=true
    ( flock -x 7; command sleep 5 ) 7>"$fixture/t_lock/duydoan5g-usb:1-2.lock" &
    hold_pid=$!
    command sleep 0.2 2>/dev/null || command sleep 1
    t3_rc=0
    heal_tier3_cfun_cell_failover wwan_a >/dev/null 2>&1 || t3_rc=$?
    kill "$hold_pid" 2>/dev/null || true
    wait "$hold_pid" 2>/dev/null || true
    [ "$t3_rc" -ne 0 ]
    ! grep -q 'CFUN=' "$fixture/t_at"
    grep -q 'call network.interface.wwan_a up' "$fixture/t_ubus"

    # S01-2 / Item #5: Tier 2 with at_dhcp + pdp_index=4 sends bound AT PDP with expect-sysfs (NOT global ttyUSB9)
    : > "$fixture/t_at"; : > "$fixture/t_ubus"; MOCK_UP=true
    heal_tier2_wwan_session wwan_a >/dev/null 2>&1
    grep -q "$fixture/t_tmp/ttyUSB2|AT+CGDCONT=4,\"IPV4V6\",\"v-internet\"|.*/1-2/1-2:1.2" "$fixture/t_at"
    grep -q "$fixture/t_tmp/ttyUSB2|AT+CGACT=0,4|.*/1-2/1-2:1.2" "$fixture/t_at"
    grep -q "$fixture/t_tmp/ttyUSB2|AT+CGACT=1,4|.*/1-2/1-2:1.2" "$fixture/t_at"
    ! grep -q 'ttyUSB9' "$fixture/t_at"

    # Item #5: Tier 2 with vendor-specific session (xmm) falls back to netifd-only recovery (ZERO AT commands!)
    sed 's/at_cgact/at_dhcp/' "$fixture/t_tmp/duydoan5g_modem_meta_wwan_a" > "$fixture/t_tmp/meta_xmm"
    mv "$fixture/t_tmp/meta_xmm" "$fixture/t_tmp/duydoan5g_modem_meta_wwan_a"
    : > "$fixture/t_at"; : > "$fixture/t_ubus"; MOCK_UP=true
    heal_tier2_wwan_session wwan_a >/dev/null 2>&1
    [ ! -s "$fixture/t_at" ]
    grep -q 'call network.interface.wwan_a down' "$fixture/t_ubus"
    grep -q 'call network.interface.wwan_a up' "$fixture/t_ubus"
)

# 5. S01-1 & Item #7 & #9: restart_wwan aborts on held slot lock, skips autostart=false, and aborts during renewal lock
mkdir -p "$fixture/rw_bin"
cat > "$fixture/rw_bin/uci" << 'EOF'
#!/bin/sh
case "$*" in
    *show\ network*) printf "network.wwan_a.proto='duydoan5g'\nnetwork.wwan_down.proto='duydoan5g'\n" ;;
    *disabled*) echo 0 ;;
    *auto*) echo 1 ;;
esac
EOF
cat > "$fixture/rw_bin/ubus" << EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$fixture/rw_ubus"
case "\$*" in
    *wwan_down\ status*) printf '{"up":false,"pending":false,"available":true,"autostart":false,"l3_device":"wwanB"}\n' ;;
    *wwan_a\ status*) printf '{"up":false,"pending":false,"available":true,"autostart":true,"l3_device":"wwanA"}\n' ;;
    *wwan_a\ down*) date +%s > "$fixture/t_run/duydoan5g_teardown_done_wwan_a" ;;
esac
exit 0
EOF
cat > "$fixture/rw_bin/jsonfilter" << 'EOF'
#!/bin/sh
j=$(cat)
case "$2" in
    '@.up') printf '%s' "$j" | sed -n 's/.*"up":\([a-z]*\).*/\1/p' ;;
    '@.pending') printf '%s' "$j" | sed -n 's/.*"pending":\([a-z]*\).*/\1/p' ;;
    '@.available') printf '%s' "$j" | sed -n 's/.*"available":\([a-z]*\).*/\1/p' ;;
    '@.autostart') printf '%s' "$j" | sed -n 's/.*"autostart":\([a-z]*\).*/\1/p' ;;
    '@.l3_device') printf '%s' "$j" | sed -n 's/.*"l3_device":"\([^"]*\)".*/\1/p' ;;
esac
EOF
cat > "$fixture/rw_bin/ifup" << EOF
#!/bin/sh
printf 'ifup %s\n' "\$*" >> "$fixture/rw_ifup"
EOF
cat > "$fixture/rw_bin/sleep" << 'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$fixture/rw_bin/"*
: > "$fixture/rw_ubus"; : > "$fixture/rw_ifup"
( flock -x 7; command sleep 5 ) 7>"$fixture/t_lock/duydoan5g-usb:1-2.lock" &
hold_pid=$!
command sleep 0.2 2>/dev/null || command sleep 1
rw_rc=0
PATH="$fixture/rw_bin:$PATH" WWAN_SYSFS="$fixture/t_sys" WWAN_LOCK_DIR="$fixture/t_lock" WWAN_RUN_DIR="$fixture/t_run" WWAN_TMP_DIR="$fixture/t_tmp" WWAN_PROC_DIR="$fixture/t_proc" RESTART_WWAN_WAIT=2 sh "$restart_sh" >/dev/null 2>&1 || rw_rc=$?
kill "$hold_pid" 2>/dev/null || true
wait "$hold_pid" 2>/dev/null || true
[ "$rw_rc" -ne 0 ]
[ ! -s "$fixture/rw_ifup" ]
! grep -q 'wwan_down up' "$fixture/rw_ubus"

# Held SMS renewal lock aborts restart_wwan with rc=75 without touching any interface
: > "$fixture/rw_ubus"
( flock -x 7; command sleep 5 ) 7>"$fixture/t_lock/doanduy_sms_renew.lock" &
hold_pid=$!
command sleep 0.2 2>/dev/null || command sleep 1
rw_ren_rc=0
PATH="$fixture/rw_bin:$PATH" WWAN_SYSFS="$fixture/t_sys" WWAN_LOCK_DIR="$fixture/t_lock" WWAN_RUN_DIR="$fixture/t_run" WWAN_TMP_DIR="$fixture/t_tmp" WWAN_PROC_DIR="$fixture/t_proc" sh "$restart_sh" >/dev/null 2>&1 || rw_ren_rc=$?
kill "$hold_pid" 2>/dev/null || true; wait "$hold_pid" 2>/dev/null || true
[ "$rw_ren_rc" -eq 75 ]
[ ! -s "$fixture/rw_ubus" ]

# 6. S01-3 & Item #6 & #9: Generated hotplug requires unique verified physical match, rejects unbound auto/ambiguity/bare netdev/renewal lock
awk '/^cat << '\''HP_EOF'\'' > \/etc\/hotplug\.d\/net\/99_wwan_net\.sh/{flag=1;next}/^HP_EOF$/{flag=0}flag' "$uci_def" > "$fixture/99_wwan_net.sh"
mkdir -p "$fixture/hp_sys/class/net/wwan0" "$fixture/hp_sys/class/net/wwan1" "$fixture/hp_sys/class/net/wwan2" "$fixture/hp_sys/class/net/wwan3" \
         "$fixture/hp_sys/devices/usb1/1-2/1-2:1.4" "$fixture/hp_sys/devices/usb1/1-3/1-3:1.4" \
         "$fixture/hp_sys/devices/usb1/1-4/1-4:1.4" "$fixture/hp_sys/devices/usb1/1-5/1-5:1.4" \
         "$fixture/hp_bin" "$fixture/hp_tmp" "$fixture/hp_lock"
for s in 1-2 1-3 1-4 1-5; do
    printf '0e8d\n' > "$fixture/hp_sys/devices/usb1/$s/idVendor"
    printf '7127\n' > "$fixture/hp_sys/devices/usb1/$s/idProduct"
done
ln -s "$fixture/hp_sys/devices/usb1/1-2/1-2:1.4" "$fixture/hp_sys/class/net/wwan0/device"
ln -s "$fixture/hp_sys/devices/usb1/1-3/1-3:1.4" "$fixture/hp_sys/class/net/wwan1/device"
ln -s "$fixture/hp_sys/devices/usb1/1-4/1-4:1.4" "$fixture/hp_sys/class/net/wwan2/device"
ln -s "$fixture/hp_sys/devices/usb1/1-5/1-5:1.4" "$fixture/hp_sys/class/net/wwan3/device"
cat > "$fixture/hp_bin/uci" << 'EOF'
#!/bin/sh
case "$*" in
    *show\ network*)
        printf "network.if_dis.proto='duydoan5g'\nnetwork.if_noauto.proto='duydoan5g'\nnetwork.if_admin_down.proto='duydoan5g'\nnetwork.if_card_a.proto='duydoan5g'\nnetwork.if_card_b.proto='duydoan5g'\nnetwork.if_auto_unbound.proto='duydoan5g'\nnetwork.if_amb_1.proto='duydoan5g'\nnetwork.if_amb_2.proto='duydoan5g'\n" ;;
    *if_dis.disabled*) echo 1 ;;
    *if_noauto.auto*) echo 0 ;;
    *if_dis.device*|*if_noauto.device*|*if_card_b.device*) echo "usb:1-3" ;;
    *if_card_a.device*) echo "usb:1-2" ;;
    *if_admin_down.device*) echo "usb:1-4" ;;
    *if_auto_unbound.device*) echo "auto" ;;
    *if_amb_1.device*|*if_amb_2.device*) echo "usb:1-5" ;;
    *.disabled*) echo 0 ;;
    *.auto*) echo 1 ;;
esac
EOF
cat > "$fixture/hp_bin/ubus" << EOF
#!/bin/sh
case "\$*" in
    *" up"*) printf '%s\n' "\$*" >> "$fixture/hp_ups" ;;
    *if_admin_down\ status*) printf '{"up":false,"pending":false,"autostart":false}\n' ;;
    *" status"*) printf '{"up":false,"pending":false,"autostart":true}\n' ;;
esac
EOF
cp "$fixture/rw_bin/jsonfilter" "$fixture/hp_bin/jsonfilter"
chmod +x "$fixture/hp_bin/"*
# 6a. Unique physical match on wwan1 (usb:1-3) brings up ONLY if_card_b
: > "$fixture/hp_ups"
PATH="$fixture/hp_bin:$PATH" ACTION=add INTERFACE=wwan1 WWAN_SYSFS="$fixture/hp_sys" WWAN_TMP_DIR="$fixture/hp_tmp" WWAN_LOCK_DIR="$fixture/hp_lock" WWAN_HOTPLUG_DELAY=0 WWAN_HOTPLUG_SYNC=1 sh "$fixture/99_wwan_net.sh"
grep -qx 'call network.interface.if_card_b up' "$fixture/hp_ups"
! grep -q 'if_dis\|if_noauto\|if_admin_down\|if_card_a\|if_auto_unbound' "$fixture/hp_ups"
# 6b. Administratively down profile on wwan2 (usb:1-4) does NOT wake up AND does NOT fall back to unbound auto
: > "$fixture/hp_ups"
PATH="$fixture/hp_bin:$PATH" ACTION=add INTERFACE=wwan2 WWAN_SYSFS="$fixture/hp_sys" WWAN_TMP_DIR="$fixture/hp_tmp" WWAN_LOCK_DIR="$fixture/hp_lock" WWAN_HOTPLUG_DELAY=0 WWAN_HOTPLUG_SYNC=1 sh "$fixture/99_wwan_net.sh"
[ ! -s "$fixture/hp_ups" ]
# 6c. Ambiguous multi-profile match on wwan3 (usb:1-5 -> if_amb_1 & if_amb_2) rejects BOTH
: > "$fixture/hp_ups"
PATH="$fixture/hp_bin:$PATH" ACTION=add INTERFACE=wwan3 WWAN_SYSFS="$fixture/hp_sys" WWAN_TMP_DIR="$fixture/hp_tmp" WWAN_LOCK_DIR="$fixture/hp_lock" WWAN_HOTPLUG_DELAY=0 WWAN_HOTPLUG_SYNC=1 sh "$fixture/99_wwan_net.sh"
[ ! -s "$fixture/hp_ups" ]
# 6d. Held owned SMS renewal lock blocks hotplug even for unique match wwan1
: > "$fixture/hp_ups"
( flock -x 7; command sleep 5 ) 7>"$fixture/hp_lock/doanduy_sms_renew.lock" &
hp_rhold=$!
command sleep 0.2 2>/dev/null || command sleep 1
PATH="$fixture/hp_bin:$PATH" ACTION=add INTERFACE=wwan1 WWAN_SYSFS="$fixture/hp_sys" WWAN_TMP_DIR="$fixture/hp_tmp" WWAN_LOCK_DIR="$fixture/hp_lock" WWAN_HOTPLUG_DELAY=0 WWAN_HOTPLUG_SYNC=1 sh "$fixture/99_wwan_net.sh"
kill "$hp_rhold" 2>/dev/null || true; wait "$hp_rhold" 2>/dev/null || true
[ ! -s "$fixture/hp_ups" ]

# 7. Hardening & Smart Watchdog contracts (S01-d1..d5)
WD_H_FIX=$(mktemp -d)
mkdir -p "$WD_H_FIX/bin" "$WD_H_FIX/run/doanduy/modem/slot1" "$WD_H_FIX/etc/config" "$WD_H_FIX/log" "$WD_H_FIX/sys/usb_bad"
cat > "$WD_H_FIX/bin/logger" <<'EOF'
#!/bin/sh
echo "$*" >> "${WD_H_LOG:-/dev/null}"
EOF
cat > "$WD_H_FIX/bin/sms_tool" <<'EOF'
#!/bin/sh
echo "SMS_TOOL:$*" >> "${WD_H_AT_LOG:-/dev/null}"
printf 'OK\n'
EOF
cat > "$WD_H_FIX/bin/modem_lock_run" <<'EOF'
#!/bin/sh
echo "LOCK_WRAPPER:$*" >> "${WD_H_AT_LOG:-/dev/null}"
exec "$@"
EOF
chmod +x "$WD_H_FIX/bin/logger" "$WD_H_FIX/bin/sms_tool" "$WD_H_FIX/bin/modem_lock_run"

sed -n '/^wd_resolve_port_sysfs()/,/^}/p' "$dialer" | sed "s|/usr/bin/read_pcie_sms.lua|$WD_H_FIX/no_lua|g" > "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_renew_tty_lease_busy() {$/,/^wd_at_cmd() {$/p' "$dialer" | sed '$d' >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_at_cmd()/,/^}/p' "$dialer" | sed "s|/usr/bin/read_pcie_sms.lua|$WD_H_FIX/no_lua|g" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_post_upgrade_active()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_clear_post_upgrade_latch()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_power_budget_allow()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_power_budget_charge()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_dialer_phase_protected()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^wd_iface_no_sim()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"
sed -n '/^sample_wwan_health()/,/^}/p' "$dialer" >> "$WD_H_FIX/wd_funcs.sh"

# S01-d1: spoofed _MODEM_AT_LOCKED=1 without FD 9 MUST invoke modem_lock_run; FD 9 + expect_sysfs mismatch returns 79 before sms_tool
(
    export PATH="$WD_H_FIX/bin:$PATH"
    export WD_H_LOG="$WD_H_FIX/log/wd.log"
    export WD_H_AT_LOG="$WD_H_FIX/log/at.log"
    export WD_LOCK_DIR="$WD_H_FIX"
    . "$WD_H_FIX/wd_funcs.sh"
    wd_resolve_port_sysfs() { printf '%s\n' "$WD_H_FIX/sys/usb_actual"; }
    # Case 1: FD 9 closed, spoofed _MODEM_AT_LOCKED=1 -> MUST go through modem_lock_run
    _MODEM_AT_LOCKED=1
    { command exec 9>&-; } 2>/dev/null || true
    wd_at_cmd "/dev/null" "ATI" >/dev/null
    grep -q 'LOCK_WRAPPER:' "$WD_H_AT_LOG"
    grep -q 'SMS_TOOL:' "$WD_H_AT_LOG"
    # Case 1b: FD 9 open on WRONG lock file (at_test.lock != modem_at.lock) -> MUST reject spoofed FD 9 and invoke modem_lock_run!
    : > "$WD_H_AT_LOG"
    (
        _MODEM_AT_LOCKED=1
        wd_at_cmd "/dev/null" "ATI" >/dev/null
        grep -q 'LOCK_WRAPPER:' "$WD_H_AT_LOG"
    ) 9>"$WD_H_FIX/at_test.lock"
    # Case 2: FD 9 open on matching slot lock (modem_at.lock), _MODEM_AT_LOCKED=1, mismatched expect_sysfs -> returns 79 before sms_tool
    : > "$WD_H_AT_LOG"
    (
        _MODEM_AT_LOCKED=1
        _rc=0
        wd_at_cmd "/dev/null" "ATI" 3 "$WD_H_FIX/sys/usb_other" >/dev/null 2>&1 || _rc=$?
        [ "$_rc" -eq 79 ]
        ! grep -q 'SMS_TOOL:' "$WD_H_AT_LOG" 2>/dev/null
    ) 9>"$WD_H_FIX/modem_at.lock"
)

# S01-d2: wd_dialer_phase_protected & wd_iface_no_sim >=3 samples / >=30s / upgrade_inhibit runtime checks
(
    export PATH="$WD_H_FIX/bin:$PATH"
    export WD_RUN_DIR="$WD_H_FIX/run/doanduy"
    export WD_TMP_DIR="$WD_H_FIX/tmp"
    mkdir -p "$WD_RUN_DIR/modem/slot1" "$WD_TMP_DIR"
    . "$WD_H_FIX/wd_funcs.sh"
    WD_UP_NOW=100
    mono_sec() { printf '%s\n' "$WD_UP_NOW"; }
    physical_slot_for_iface() { printf '%s\n' "slot1"; }
    get_smart_iface() { printf '%s\n' "duydoan_5g"; }
    _my_real_ticks=$(sed 's/^.*)[[:space:]]*//' "/proc/$$/stat" 2>/dev/null | awk '{print $20}' | tr -cd '0-9')
    printf 'iface=duydoan_5g\nphase=DIAL\npid=%s\nstart_ticks=%s\n' "$$" "${_my_real_ticks:-1}" > "$WD_RUN_DIR/modem/slot1/phase"
    wd_dialer_phase_protected duydoan_5g
    # Stuck DIAL phase with since >= 90s MUST expire protection so IP-loss card reboot can run!
    WD_UP_NOW=150
    printf 'iface=duydoan_5g\nphase=DIAL\npid=%s\nstart_ticks=%s\nsince=100\n' "$$" "${_my_real_ticks:-1}" > "$WD_RUN_DIR/modem/slot1/phase"
    wd_dialer_phase_protected duydoan_5g
    WD_UP_NOW=195
    if wd_dialer_phase_protected duydoan_5g; then exit 1; fi
    WD_UP_NOW=100
    # Mismatched start_ticks (PID reuse) MUST NOT stay protected!
    printf 'iface=duydoan_5g\nphase=DIAL\npid=%s\nstart_ticks=999999999\n' "$$" > "$WD_RUN_DIR/modem/slot1/phase"
    if wd_dialer_phase_protected duydoan_5g; then exit 1; fi
    printf 'iface=duydoan_5g\nphase=DIAL\npid=999999\n' > "$WD_RUN_DIR/modem/slot1/phase"
    if wd_dialer_phase_protected duydoan_5g; then exit 1; fi
    printf 'iface=duydoan_5g\nphase=IDLE\npid=%s\n' "$$" > "$WD_RUN_DIR/modem/slot1/phase"
    if wd_dialer_phase_protected duydoan_5g; then exit 1; fi
    : > "$WD_RUN_DIR/upgrade_inhibit"
    wd_dialer_phase_protected
    rm -f "$WD_RUN_DIR/upgrade_inhibit"
    grep -q 'wd_iface_no_sim()' "$dialer"
    grep -q 'upgrade_inhibit' "$dialer"
)

# S01-d3: power budget runtime limit & monotonic post_upgrade Clean-Session Latch behavior
(
    export WD_POWER_BUDGET_FILE="$WD_H_FIX/pb.dat"
    export WD_POST_UPGRADE_FLAG="$WD_H_FIX/post_upg.latch"
    export WD_LOCK_DIR="$WD_H_FIX"
    . "$WD_H_FIX/wd_funcs.sh"
    WD_NOW_MOCK=50
    mono_sec() { printf '%s\n' "$WD_NOW_MOCK"; }
    _cur_bid=$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || echo 0)
    printf '%s|%s\n' "$_cur_bid" "10" > "$WD_POST_UPGRADE_FLAG"
    wd_post_upgrade_active
    if wd_power_budget_allow duydoan_5g; then exit 1; fi
    # Monotonic uptime >= 180s since latch clears post_upgrade latch regardless of wall-clock NTP!
    WD_NOW_MOCK=200
    if wd_post_upgrade_active; then exit 1; fi
    WD_NOW_MOCK=50
    wd_power_budget_allow duydoan_5g
    wd_power_budget_charge duydoan_5g
    # Within 900s cooldown, second reset MUST be blocked
    if wd_power_budget_allow duydoan_5g; then exit 1; fi
    # Same-boot >= 3600s healthy decay resets count cleanly
    printf '50|2|%s\n' "$_cur_bid" > "$WD_POWER_BUDGET_FILE"
    WD_NOW_MOCK=3700
    wd_power_budget_allow duydoan_5g
    # Simulated carry-over from short brownout reboot decays once new boot uptime >= 120s
    printf '60|2|oldboot999\n' > "$WD_POWER_BUDGET_FILE"
    WD_NOW_MOCK=40
    if wd_power_budget_allow duydoan_5g; then exit 1; fi
    WD_NOW_MOCK=150
    wd_power_budget_allow duydoan_5g
)
grep -q 'wd_post_upgrade_active()' "$dialer"
grep -q '\.duydoan_post_upgrade' "$dialer"
grep -q 'v4_up_v6_degraded' "$dialer"

# S01-d4: sample_wwan_health uses FD 6 flock around doanduy_samples.lock
grep -q 'doanduy_samples\.lock' "$dialer"
grep -q 'flock -x -n 6' "$dialer"

# S01-d5: doanduy.rf and doanduy.sim hardening markers
PKG_DIR=$(CDPATH= cd -- "$(dirname -- "$dialer")/../../.." && pwd)
RF_SCRIPT="${PKG_DIR}/root/usr/libexec/rpcd/doanduy.rf"
SIM_SCRIPT="${PKG_DIR}/root/usr/libexec/rpcd/doanduy.sim"
grep -q '"iface"' "$RF_SCRIPT"
grep -q '"port"' "$RF_SCRIPT"
grep -q 'timeout 5' "$RF_SCRIPT"
grep -q 'resolve_rf_port_sysfs' "$RF_SCRIPT"
grep -q 'timeout 5' "$SIM_SCRIPT"
grep -q 'get_active_iccid 1' "$SIM_SCRIPT"
grep -q '/dev/wwan\*at\*' "$SIM_SCRIPT"
# S01-d6: monitor_5g_recovery MUST skip 5G NR polling completely on 4G-only Intel XMM modems (xmm_ncm / 8087 / 2cb7:0007)
cat > "$fixture/meta" << 'EOF'
META_MODE='xmm_ncm'
META_VENDOR='fibocom'
META_PLATFORM='intel'
META_USB_VID='8087'
EOF
: > "$fixture/at_calls"
wd_at_cmd() { echo "$2" >> "$fixture/at_calls"; echo "OK"; }
monitor_5g_recovery
[ ! -s "$fixture/at_calls" ]
grep -q 'iosm' "$dialer"
rm -rf "$WD_H_FIX"

echo 'Watchdog passed IPv6-only, alternate default route, captive portal, missing-link, all-WWAN 5G recovery, positive teardown, recovery lock, netifd-only fallback, renewal lock, restart_wwan, dnsmasq lock, strict hotplug, and dialer hardening tests.'
