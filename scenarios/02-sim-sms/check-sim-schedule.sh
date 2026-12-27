#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
RENEW_SH="$ROOT/luci-app-doanduy-modem/root/usr/bin/daily_vip_renew.sh"
SIM_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.sim"
UCI_DEF="$ROOT/luci-app-doanduy-modem/root/etc/uci-defaults/99-luci-app-doanduy-modem"

grep -q -- '--verify-due' "$RENEW_SH"
grep -q -- '--sync-cron' "$RENEW_SH"
grep -q -- '--tick' "$RENEW_SH"
grep -q -- '--dry-run-roll' "$RENEW_SH"
grep -q -- '--roll-next' "$RENEW_SH"
grep -q 'roll_golden_seconds' "$RENEW_SH"
grep -q 'is_tx_consumed_today' "$RENEW_SH"
grep -q 'daily_vip_renew.sh --sync-cron' "$SIM_RPCD"
grep -q 'rollNextTime' "$SIM_RPCD"
grep -q 'setAutoRoll' "$SIM_RPCD"
rc=0
grep -q 'rm -f.*daily_vip_renew\.lock' "$SIM_RPCD" || rc=$?
[ "$rc" -eq 1 ]
rc=0
grep -rnE '(^|[^+[:alnum:]_-])flock([[:space:]]+--?[A-Za-z0-9-]+)*[[:space:]]+(-[A-Za-z]*w([^A-Za-z]|$)|--(wait|timeout)([[:space:]=]|$))' "$ROOT/luci-app-doanduy-modem" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ]
grep -q 'daily_vip_renew.sh --sync-cron' "$UCI_DEF"

# Functional fixture test for stable minute dispatcher cron + preserving unrelated jobs + Golden-Window 20-roll RNG
FIXTURE=$(mktemp -d)
trap 'rm -rf "$FIXTURE"' EXIT
mkdir -p "$FIXTURE/etc/config" "$FIXTURE/etc/crontabs" "$FIXTURE/etc/init.d" "$FIXTURE/var/lock"
cat << 'MOCKCRON' > "$FIXTURE/etc/init.d/cron"
#!/bin/sh
exit 0
MOCKCRON
chmod +x "$FIXTURE/etc/init.d/cron"
printf '0 3 * * * /usr/bin/unrelated_job.sh\n' > "$FIXTURE/etc/crontabs/root"

sed -e "s|/etc/config|$FIXTURE/etc/config|g" \
    -e "s|/etc/crontabs|$FIXTURE/etc/crontabs|g" \
    -e "s|/etc/init.d/cron|$FIXTURE/etc/init.d/cron|g" \
    -e "s|mkdir -p /var/lock|mkdir -p $FIXTURE/var/lock|g" \
    -e "s|/var/lock/daily_vip_renew.lock|$FIXTURE/var/lock/renew.lock|g" "$RENEW_SH" > "$FIXTURE/renew_test.sh"
chmod +x "$FIXTURE/renew_test.sh"

printf '01:25:30\n' > "$FIXTURE/etc/config/sms_custom_time.dat"
DOANDUY_UCI_TX_LIB="$ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_uci_tx.sh" \
DOANDUY_CRONTAB_FILE="$FIXTURE/etc/crontabs/root" \
DOANDUY_CRON_INIT="$FIXTURE/etc/init.d/cron" \
DOANDUY_UCI_LOCK_DIR="$FIXTURE/var/lock" \
DOANDUY_RUN_DIR="$FIXTURE/var/run" \
    sh "$FIXTURE/renew_test.sh" --sync-cron
grep -qxF '0 3 * * * /usr/bin/unrelated_job.sh' "$FIXTURE/etc/crontabs/root"
grep -qxF '* * * * * /usr/bin/daily_vip_renew.sh --tick >/dev/null 2>&1 # DOANDUY_SMS_AUTO' "$FIXTURE/etc/crontabs/root"

# Verify 20 chained Golden-Window rolls: all inside [1200..20400] (00:20:00..05:40:00) and gap >= 900s (+-15 min)
prev=5130
i=0
while [ "$i" -lt 20 ]; do
    i=$((i + 1))
    out=$(SMS_STATE_FILE="$FIXTURE/etc/config/sms_schedule_state.dat" SMS_HIST_FILE="$FIXTURE/etc/config/sms_roll_history.dat" sh "$FIXTURE/renew_test.sh" --dry-run-roll "$prev")
    sec=$(printf '%s' "$out" | sed -n 's/.*"sec":\([0-9][0-9]*\).*/\1/p')
    [ -n "$sec" ] && [ "$sec" -ge 1200 ] && [ "$sec" -le 20400 ]
    diff=$((sec - prev)); [ "$diff" -lt 0 ] && diff=$((-diff))
    [ "$diff" -ge 900 ]
    printf '%d\n' "$sec" >> "$FIXTURE/etc/config/sms_roll_history.dat"
    prev="$sec"
done

# Verify Multi-SIM direct-send flow never blocks on inbox verification polling
rc=0
grep -q 'read_carrier_inbox_tsv "\$port"' "$RENEW_SH" || rc=$?
[ "$rc" -eq 1 ]

# Verify BusyBox octal safety on 08 / 09 times
sh -c '. /dev/null; s="08"; n=$(printf "%s" "$s" | tr -cd "0-9" | sed "s/^0*//"); [ $(( ${n:-0} + 1 )) -eq 9 ]'

# S02-2: modem_lock_run returns distinct exit code 75 on lock acquisition timeout (both flock and mkdir fallback)
LOCK_RUN="$ROOT/luci-app-doanduy-modem/root/usr/bin/modem_lock_run"
( flock -x 9; sleep 4 ) 9>"$FIXTURE/at.lock" &
lhold=$!
sleep 0.2 2>/dev/null || sleep 1
ml_rc=0
MODEM_LOCK_FILE="$FIXTURE/at.lock" MODEM_LOCK_TRIES=2 sh "$LOCK_RUN" sh -c "echo RAN > '$FIXTURE/ran_flock'" || ml_rc=$?
kill "$lhold" 2>/dev/null || true
wait "$lhold" 2>/dev/null || true
[ "$ml_rc" -eq 75 ]
[ ! -e "$FIXTURE/ran_flock" ]

# Test mkdir fallback when flock is unavailable (resolve real external binaries; busybox ash command -v returns builtin names!)
mkdir -p "$FIXTURE/noflock_bin" "$FIXTURE/at_mk.lock.d"
for cmd in mkdir rmdir dirname sleep sh; do
    p=""
    for d in /usr/bin /bin /usr/sbin /sbin; do
        if [ -x "$d/$cmd" ]; then p="$d/$cmd"; break; fi
    done
    [ -n "$p" ] && ln -sf "$p" "$FIXTURE/noflock_bin/$cmd"
done
ml_mk_rc=0
PATH="$FIXTURE/noflock_bin" MODEM_LOCK_FILE="$FIXTURE/at_mk.lock" MODEM_LOCK_TRIES=2 sh "$LOCK_RUN" sh -c "echo RAN > '$FIXTURE/ran_mk'" || ml_mk_rc=$?
rmdir "$FIXTURE/at_mk.lock.d" 2>/dev/null || true
[ "$ml_mk_rc" -eq 75 ]
[ ! -e "$FIXTURE/ran_mk" ]

# S02-3: Atomic savePackage under RENEW_LOCK + lock busy failure + legacy fallback reader
mkdir -p "$FIXTURE/sim_etc" "$FIXTURE/sim_lock" "$FIXTURE/sim_tmp" "$FIXTURE/sim_bin"
cat > "$FIXTURE/sim_bin/jsonfilter" << 'EOF'
#!/bin/sh
[ -x /usr/bin/jsonfilter ] && exec /usr/bin/jsonfilter "$@"
[ -x /bin/jsonfilter ] && exec /bin/jsonfilter "$@"
python3 -c '
import json, sys
d = json.loads(sys.stdin.read() or "{}")
k = sys.argv[2].lstrip("$@.")
v = d.get(k, "")
if isinstance(v, bool): print("true" if v else "false")
elif v is not None: print(v)
' "$@"
EOF
chmod +x "$FIXTURE/sim_bin/jsonfilter"
cat > "$FIXTURE/jshn_mock.sh" << 'EOF'
json_init() { _J=""; }
json_add_string() { _J="${_J:+${_J},}\"$1\":\"$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g')\""; }
json_add_int() { _J="${_J:+${_J},}\"$1\":${2:-0}"; }
json_add_boolean() { [ "$2" = "1" ] || [ "$2" = "true" ] && _J="${_J:+${_J},}\"$1\":true" || _J="${_J:+${_J},}\"$1\":false"; }
json_add_array() { _JA_NAME="$1"; _JA=""; }
json_close_array() { _J="${_J:+${_J},}\"${_JA_NAME}\":[${_JA}]"; }
json_dump() { printf '{%s}\n' "$_J"; }
EOF
sed -e "s|/tmp/|$FIXTURE/sim_tmp/|g" \
    -e "s|\. /usr/share/libubox/jshn.sh|. $FIXTURE/jshn_mock.sh|" \
    -e "s|/etc/config|$FIXTURE/sim_etc|g" \
    -e "s|/var/lock/daily_vip_renew.lock|$FIXTURE/sim_lock/renew.lock|g" \
    -e "s| /var/lock| $FIXTURE/sim_lock|g" "$SIM_RPCD" > "$FIXTURE/sim_rpcd_test.sh"
printf '8984048000000000001\n' > "$FIXTURE/sim_etc/allowed_iccids.dat"
printf '8984048000000000001\n' > "$FIXTURE/sim_tmp/sms_current_iccid"
printf 'OLD_PKG\n' > "$FIXTURE/sim_etc/sms_renew_package.dat"
printf '999\n' > "$FIXTURE/sim_etc/sms_renew_dest.dat"

# Legacy fallback returns OLD_PKG + 999 before first atomic savePackage
gs1=$(PATH="$FIXTURE/sim_bin:$PATH" sh "$FIXTURE/sim_rpcd_test.sh" call getState < /dev/null)
printf '%s' "$gs1" | grep -q '"sms_package":"OLD_PKG"'
printf '%s' "$gs1" | grep -q '"sms_recipient":"999"'

# Atomic savePackage writes BOTH RENEW_PKG and RENEW_DEST into STATE_FILE
sp_ok=$(printf '{"package":"SD135","dest":"191"}\n' | PATH="$FIXTURE/sim_bin:$PATH" sh "$FIXTURE/sim_rpcd_test.sh" call savePackage)
printf '%s' "$sp_ok" | grep -q '"status":"success"'
grep -qx 'RENEW_PKG=SD135' "$FIXTURE/sim_etc/sms_schedule_state.dat"
grep -qx 'RENEW_DEST=191' "$FIXTURE/sim_etc/sms_schedule_state.dat"

# When RENEW_LOCK is held, savePackage MUST return error and NOT mutate previous atomic pair
( flock -x 8; sleep 8 ) 8>"$FIXTURE/sim_lock/renew.lock" &
rhold=$!
sleep 0.2 2>/dev/null || sleep 1
sp_busy=$(printf '{"package":"BROKEN","dest":"888"}\n' | PATH="$FIXTURE/sim_bin:$PATH" sh "$FIXTURE/sim_rpcd_test.sh" call savePackage)
kill "$rhold" 2>/dev/null || true
wait "$rhold" 2>/dev/null || true
printf '%s' "$sp_busy" | grep -q '"status":"error"'
grep -qx 'RENEW_PKG=SD135' "$FIXTURE/sim_etc/sms_schedule_state.dat"
grep -qx 'RENEW_DEST=191' "$FIXTURE/sim_etc/sms_schedule_state.dat"

# S02-1 & S02-2: Direct Multi-SIM renew Phase 3 card binding, retained watchdog lock, and rc=75 retry
mkdir -p "$FIXTURE/r_sys/class/net/wwanA" "$FIXTURE/r_sys/class/net/wwanB" \
         "$FIXTURE/r_sys/class/tty/ttyB" \
         "$FIXTURE/r_sys/devices/usb1/1-2/1-2:1.4" "$FIXTURE/r_sys/devices/usb1/1-3/1-3:1.2" "$FIXTURE/r_sys/devices/usb1/1-3/1-3:1.4" \
         "$FIXTURE/r_tmp" "$FIXTURE/r_etc" "$FIXTURE/r_lock" "$FIXTURE/r_run" "$FIXTURE/r_bin"
printf '2c7c\n' > "$FIXTURE/r_sys/devices/usb1/1-2/idVendor"
printf '0801\n' > "$FIXTURE/r_sys/devices/usb1/1-2/idProduct"
printf '1\n' > "$FIXTURE/r_sys/devices/usb1/1-2/busnum"
printf '2\n' > "$FIXTURE/r_sys/devices/usb1/1-2/devnum"
printf '0e8d\n' > "$FIXTURE/r_sys/devices/usb1/1-3/idVendor"
printf '7127\n' > "$FIXTURE/r_sys/devices/usb1/1-3/idProduct"
printf '06\n' > "$FIXTURE/r_sys/devices/usb1/1-3/1-3:1.2/bInterfaceNumber"
printf '1\n' > "$FIXTURE/r_sys/devices/usb1/1-3/busnum"
printf '3\n' > "$FIXTURE/r_sys/devices/usb1/1-3/devnum"
ln -s "$FIXTURE/r_sys/devices/usb1/1-2/1-2:1.4" "$FIXTURE/r_sys/class/net/wwanA/device"
ln -s "$FIXTURE/r_sys/devices/usb1/1-3/1-3:1.4" "$FIXTURE/r_sys/class/net/wwanB/device"
ln -s "$FIXTURE/r_sys/devices/usb1/1-3/1-3:1.2" "$FIXTURE/r_sys/class/tty/ttyB/device"
touch "$FIXTURE/r_tmp/ttyB"
printf '8984048000000000001\n' > "$FIXTURE/r_etc/allowed_iccids.dat"
printf 'RENEW_PKG=5G150N\nRENEW_DEST=191\n' > "$FIXTURE/r_etc/sms_schedule_state.dat"
cat > "$FIXTURE/r_tmp/duydoan5g_modem_meta_duydoan_5g" << EOF
META_IFACE='duydoan_5g'
META_IFNAME='wwanA'
META_SLOT='usb:1-2'
EOF
cat > "$FIXTURE/r_tmp/duydoan5g_modem_meta_wwan_b" << EOF
META_IFACE='wwan_b'
META_IFNAME='wwanB'
META_SLOT='usb:1-3'
EOF
printf '%s\n' "$FIXTURE/r_tmp/ttyB" > "$FIXTURE/r_etc/custom_at_port"
cat > "$FIXTURE/r_bin/uci" << 'EOF'
#!/bin/sh
case "$*" in
    *show\ network*) printf "network.duydoan_5g.proto='duydoan5g'\nnetwork.wwan_b.proto='duydoan5g'\n" ;;
    *.proto*) echo duydoan5g ;;
    *.disabled*) echo 0 ;;
    *.auto*) echo 1 ;;
esac
EOF
cat > "$FIXTURE/r_bin/ubus" << EOF
#!/bin/sh
_lk=0
if [ -e "$FIXTURE/r_lock/doanduy_sms_renew.lock" ] && ! ( flock -x -n 6 2>/dev/null ) 6>>"$FIXTURE/r_lock/doanduy_sms_renew.lock"; then _lk=1; fi
printf '%s|lock=%s\n' "\$*" "\$_lk" >> "$FIXTURE/r_ubus_log"
case "\$*" in
    *duydoan_5g\ status*) printf '{"up":true,"pending":false,"autostart":true,"l3_device":"wwanA"}\n' ;;
    *wwan_b\ down*) printf '0\n' > "$FIXTURE/r_b_up"; date +%s > "$FIXTURE/r_run/duydoan5g_teardown_done_wwan_b" ;;
    *wwan_b\ up*) printf '1\n' > "$FIXTURE/r_b_up"; rm -f "$FIXTURE/r_run/duydoan5g_teardown_done_wwan_b" ;;
    *wwan_b\ status*)
        if [ "\$(cat "$FIXTURE/r_b_up" 2>/dev/null || echo 1)" = "1" ]; then
            printf '{"up":true,"pending":false,"autostart":true,"l3_device":"wwanB"}\n'
        else
            printf '{"up":false,"pending":false,"autostart":false}\n'
        fi ;;
esac
EOF
cp "$FIXTURE/sim_bin/jsonfilter" "$FIXTURE/r_bin/jsonfilter"
cat > "$FIXTURE/r_bin/ip" << 'EOF'
#!/bin/sh
printf '    inet 10.20.30.40/24\n'
EOF
cat > "$FIXTURE/r_bin/mock_lua_sender" << EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$FIXTURE/r_lua_calls"
_mcs=\$(awk '{printf "%d", \$1 * 100}' "$FIXTURE/r_uptime" 2>/dev/null || echo 100000)
_bid=\$(tr -d ' \r\n' < /proc/sys/kernel/random/boot_id 2>/dev/null || echo testboot)
case "\$*" in
    *"--at AT+ICCID"*) echo "+ICCID: 8984048000000000001"; echo "OK"; exit 0 ;;
    *"--at AT+CFUN=4"*)
        if [ "\${MOCK_CFUN4_ERR:-0}" = "1" ]; then echo "ERROR"; exit 3; fi
        echo "OK"; exit 0 ;;
    *"--at AT+CFUN=1"*) echo "OK"; exit 0 ;;
    *"--send 191 5G150N"*)
        cnt=\$(cat "$FIXTURE/r_p1_cnt" 2>/dev/null || echo 0)
        cnt=\$((cnt + 1))
        printf '%s\n' "\$cnt" > "$FIXTURE/r_p1_cnt"
        if [ "\$cnt" -eq 1 ]; then exit 75; fi
        echo "sms sent: +CMGS: 1 ts=\$(date +%s) ack_mono_cs=\$_mcs boot_id=\$_bid"
        exit 0 ;;
    *"--send 191 Y"*)
        echo "sms sent: +CMGS: 2 ts=\$(date +%s) ack_mono_cs=\$_mcs boot_id=\$_bid"
        exit 0 ;;
esac
exit 0
EOF
cat > "$FIXTURE/r_bin/modem_lock_run" << 'EOF'
#!/bin/sh
exec "$@"
EOF
printf '1000.00 1000.00\n' > "$FIXTURE/r_uptime"
cat > "$FIXTURE/r_bin/sleep" << EOF
#!/bin/sh
_s="\${1:-0}"
printf '%s\n' "\$_s" >> "$FIXTURE/r_sleep_log"
awk -v add="\$_s" '{printf "%.2f %.2f\n", \$1 + add, \$2 + add}' "$FIXTURE/r_uptime" > "$FIXTURE/r_uptime.t" && mv -f "$FIXTURE/r_uptime.t" "$FIXTURE/r_uptime"
exit 0
EOF
cat > "$FIXTURE/r_bin/usleep" << EOF
#!/bin/sh
_us="\${1:-0}"
awk -v add="\$_us" '{printf "%.2f %.2f\n", \$1 + (add / 1000000.0), \$2}' "$FIXTURE/r_uptime" > "$FIXTURE/r_uptime.t" && mv -f "$FIXTURE/r_uptime.t" "$FIXTURE/r_uptime"
exit 0
EOF
chmod +x "$FIXTURE/r_bin/"*
mkdir -p "$FIXTURE/r_proc" "$FIXTURE/r_cfg"
sed -e "s|/tmp/|$FIXTURE/r_tmp/|g" \
    -e "s|^export PATH=.*|export PATH=$FIXTURE/r_bin:/usr/sbin:/usr/bin:/sbin:/bin|" \
    -e "s|/etc/custom_at_port|$FIXTURE/r_etc/custom_at_port|g" \
    -e "s|/etc/config|$FIXTURE/r_etc|g" \
    -e "s|/etc/crontabs|$FIXTURE/r_crontabs|g" \
    -e "s|mkdir -p /var/lock|mkdir -p $FIXTURE/r_lock|g" \
    -e "s|/var/lock/daily_vip_renew.lock|$FIXTURE/r_lock/renew.lock|g" \
    -e "s|/var/lock/modem_at.lock|$FIXTURE/r_lock/modem_at.lock|g" \
    -e "s|/usr/bin/read_pcie_sms.lua|$FIXTURE/r_bin/mock_lua_sender|g" \
    -e 's|\[ -x /usr/bin/doanduy-modem-port \]|false|g' \
    -e 's|/dev/tty\*)|*/tty*)|' \
    -e 's|\[ -c "\$custom_p" \]|[ -e "$custom_p" ]|g' \
    -e 's|\[ -c "\$auth_p" \]|[ -e "$auth_p" ]|g' \
    -e 's|\[ -c "\$port" \]|[ -e "$port" ]|g' \
    -e 's|\[ ! -c "\$port" \]|[ ! -e "$port" ]|g' \
    -e 's|\[ -n "\$p" \] && \[ -c "\$p" \]|[ -n "$p" ] \&\& [ -e "$p" ]|g' "$RENEW_SH" > "$FIXTURE/r_renew_e2e.sh"

# Run end-to-end: attempt 1 returns rc=75 (retried cleanly!), sends PKG + Y, keeps owned doanduy_sms_renew.lock (lock=1) during Phase 3, bounces ONLY wwan_b!
# Verify production delay floors (>=4s after PKG ACK, >=10s after Y ACK) CANNOT be bypassed even if SMS_CONFIRM_DELAY=0 / SMS_POST_Y_DELAY=0 are set in env (harness uses mock sleep stub instead!).
: > "$FIXTURE/r_sleep_log"
PATH="$FIXTURE/r_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" DOANDUY_UPTIME_FILE="$FIXTURE/r_uptime" WWAN_SYSFS="$FIXTURE/r_sys" WWAN_LOCK_DIR="$FIXTURE/r_lock" WWAN_RUN_DIR="$FIXTURE/r_run" DOANDUY_RUN_DIR="$FIXTURE/r_run" WWAN_TMP_DIR="$FIXTURE/r_tmp" WWAN_PROC_DIR="$FIXTURE/r_proc" \
    SMS_LOCK_RETRY_DELAY=0 SMS_CONFIRM_DELAY=0 SMS_POST_Y_DELAY=0 SMS_CFUN_GAP=0 SMS_POST_CFUN_DELAY=0 SMS_IP_WAIT=1 \
    sh "$FIXTURE/r_renew_e2e.sh" --manual
# Verify PKG retried after rc=75 and succeeded, hard delay floors 4s and 10s were enforced, then Y sent, then CFUN 4/1 with --expect-sysfs (+ --expect-iccid on CFUN=4)
[ "$(cat "$FIXTURE/r_p1_cnt")" -eq 2 ]
grep -qE '^(3|4)$' "$FIXTURE/r_sleep_log"
grep -qE '^(9|10)$' "$FIXTURE/r_sleep_log"
grep -q -- '--send 191 Y' "$FIXTURE/r_lua_calls"
grep -qE -- '--expect-sysfs .*/1-3/1-3:1\.2 .*--expect-iccid 8984048000000000001 .*--at AT\+CFUN=4' "$FIXTURE/r_lua_calls"
grep -qE -- '--expect-sysfs .*/1-3/1-3:1\.2 .*--at AT\+CFUN=1' "$FIXTURE/r_lua_calls"
# Verify Phase 3 bounced ONLY wwan_b while owned doanduy_sms_renew.lock was HELD (lock=1), NEVER touched duydoan_5g, and released lock after exit!
grep -q 'call network.interface.wwan_b down|lock=1' "$FIXTURE/r_ubus_log"
grep -q 'call network.interface.wwan_b up|lock=1' "$FIXTURE/r_ubus_log"
{ _ng_rc=0; grep -q 'network.interface.duydoan_5g down' "$FIXTURE/r_ubus_log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-sim-schedule.sh:299)" >&2; exit 1; }; }
( flock -x -n 6 2>/dev/null ) 6>>"$FIXTURE/r_lock/doanduy_sms_renew.lock"
grep -q '"sms_status":"submitted"' "$FIXTURE/r_tmp/last_renew_success.json"
grep -q '"cfun_ack":"both_ok"' "$FIXTURE/r_tmp/last_renew_success.json"
grep -q '"ip_recovered":true' "$FIXTURE/r_tmp/last_renew_success.json"
grep -q '"radio_status":"recovered"' "$FIXTURE/r_tmp/last_renew_success.json"
grep -q '"radio_iface":"wwan_b"' "$FIXTURE/r_tmp/last_renew_success.json"

# Item #11: When AT+CFUN=4 returns ERROR (exit 3) and IP returns after ubus up, cfun_ack=cfun4_failed and radio_status MUST NOT be recovered!
rm -f "$FIXTURE/r_etc/doanduy_sms_tx_ledger" "$FIXTURE/r_etc/sim_last_sent.dat" "$FIXTURE/r_tmp/sms_scheduled_sent_"* "$FIXTURE/r_run/sms_scheduled_sent_"* "$FIXTURE/r_p1_cnt"
printf '2\n' > "$FIXTURE/r_p1_cnt"
printf 'RENEW_PKG=5G150N\nRENEW_DEST=191\n' > "$FIXTURE/r_etc/sms_schedule_state.dat"
MOCK_CFUN4_ERR=1 PATH="$FIXTURE/r_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" DOANDUY_UPTIME_FILE="$FIXTURE/r_uptime" WWAN_SYSFS="$FIXTURE/r_sys" WWAN_LOCK_DIR="$FIXTURE/r_lock" WWAN_RUN_DIR="$FIXTURE/r_run" DOANDUY_RUN_DIR="$FIXTURE/r_run" WWAN_TMP_DIR="$FIXTURE/r_tmp" WWAN_PROC_DIR="$FIXTURE/r_proc" \
    SMS_LOCK_RETRY_DELAY=0 SMS_CFUN_GAP=0 SMS_POST_CFUN_DELAY=0 SMS_IP_WAIT=1 \
    sh "$FIXTURE/r_renew_e2e.sh" --manual
grep -q '"cfun_ack":"cfun4_failed"' "$FIXTURE/r_tmp/last_renew_success.json"
grep -q '"ip_recovered":true' "$FIXTURE/r_tmp/last_renew_success.json"
grep -q '"radio_status":"cfun4_failed"' "$FIXTURE/r_tmp/last_renew_success.json"

# S02-2: Persistent rc=75 on Phase 1 marks failed (does NOT trip duplicate guard); ambiguous rc=124 marks uncertain!
cat > "$FIXTURE/r_bin/mock_lua_sender" << 'EOF'
#!/bin/sh
case "$*" in
    *"--at AT+ICCID"*) echo "+ICCID: 8984048000000000001"; echo "OK"; exit 0 ;;
    *"--send 191 5G150N"*) exit "${MOCK_SEND_RC:-75}" ;;
esac
exit 0
EOF
chmod +x "$FIXTURE/r_bin/mock_lua_sender"
rm -f "$FIXTURE/r_etc/doanduy_sms_tx_ledger" "$FIXTURE/r_etc/sim_last_sent.dat" "$FIXTURE/r_tmp/sms_scheduled_sent_"* "$FIXTURE/r_run/sms_scheduled_sent_"*
printf 'RENEW_PKG=5G150N\nRENEW_DEST=191\n' > "$FIXTURE/r_etc/sms_schedule_state.dat"
p75_rc=0
MOCK_SEND_RC=75 PATH="$FIXTURE/r_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" DOANDUY_UPTIME_FILE="$FIXTURE/r_uptime" WWAN_SYSFS="$FIXTURE/r_sys" WWAN_LOCK_DIR="$FIXTURE/r_lock" WWAN_RUN_DIR="$FIXTURE/r_run" DOANDUY_RUN_DIR="$FIXTURE/r_run" WWAN_TMP_DIR="$FIXTURE/r_tmp" WWAN_PROC_DIR="$FIXTURE/r_proc" \
    SMS_LOCK_RETRY_MAX=1 SMS_LOCK_RETRY_DELAY=0 sh "$FIXTURE/r_renew_e2e.sh" --manual >/dev/null 2>&1 || p75_rc=$?
[ "$p75_rc" -eq 75 ]
grep -qx 'LAST_TX_PHASE=failed' "$FIXTURE/r_etc/sms_schedule_state.dat"
{ _ng_rc=0; grep -qx 'LAST_TX_PHASE=uncertain' "$FIXTURE/r_etc/sms_schedule_state.dat" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-sim-schedule.sh:335)" >&2; exit 1; }; }

rm -f "$FIXTURE/r_etc/doanduy_sms_tx_ledger" "$FIXTURE/r_etc/sim_last_sent.dat" "$FIXTURE/r_tmp/sms_scheduled_sent_"* "$FIXTURE/r_run/sms_scheduled_sent_"*
printf 'RENEW_PKG=5G150N\nRENEW_DEST=191\n' > "$FIXTURE/r_etc/sms_schedule_state.dat"
p124_rc=0
MOCK_SEND_RC=124 PATH="$FIXTURE/r_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" DOANDUY_UPTIME_FILE="$FIXTURE/r_uptime" WWAN_SYSFS="$FIXTURE/r_sys" WWAN_LOCK_DIR="$FIXTURE/r_lock" WWAN_RUN_DIR="$FIXTURE/r_run" DOANDUY_RUN_DIR="$FIXTURE/r_run" WWAN_TMP_DIR="$FIXTURE/r_tmp" WWAN_PROC_DIR="$FIXTURE/r_proc" \
    SMS_LOCK_RETRY_MAX=1 SMS_LOCK_RETRY_DELAY=0 sh "$FIXTURE/r_renew_e2e.sh" --manual >/dev/null 2>&1 || p124_rc=$?
[ "$p124_rc" -ne 0 ]
grep -qx 'LAST_TX_PHASE=AMBIGUOUS_HOLD' "$FIXTURE/r_etc/sms_schedule_state.dat"

# S02-4 & Item #9 & #12: luci.sms-status deleteSingleSMS rejects MT, empty storage, missing modem_id, missing fingerprint, renewal lock, and modem_id mismatch
SMS_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
export DOANDUY_MODEM_COMMON_LIB="$ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh"
sed -e "s|/tmp/|$FIXTURE/r_tmp/|g" \
    -e "s|/etc/custom_at_port|$FIXTURE/r_etc/custom_at_port|g" \
    -e "s|/usr/bin/read_pcie_sms.lua|$FIXTURE/r_bin/mock_lua_sender|g" \
    -e 's|\[ -x /usr/bin/doanduy-modem-port \]|false|g' \
    -e 's|\[ -c "\$custom_p" \]|[ -e "$custom_p" ]|g' \
    -e 's|\[ ! -c "\$custom_p" \]|[ ! -e "$custom_p" ]|g' \
    -e 's|\[ -c "\$auth_p" \]|[ -e "$auth_p" ]|g' \
    -e 's|\[ ! -c "\$port" \]|[ ! -e "$port" ]|g' \
    -e "s|/sys/class/|$FIXTURE/r_sys/class/|g" "$SMS_RPCD" > "$FIXTURE/sms_rpcd_test.sh"
cat > "$FIXTURE/sim_bin/uci" << 'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$FIXTURE/sim_bin/uci"
del_mt=$(printf '{"indices":"7","storage":"MT","modem_id":"/sys/x","fingerprint":"abcd1234"}\n' | PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call deleteSingleSMS)
printf '%s' "$del_mt" | grep -q '"success":false'
printf '%s' "$del_mt" | grep -q 'aggregate_store_delete_unsupported'
del_empty=$(printf '{"indices":"7","storage":"","modem_id":"/sys/x","fingerprint":"abcd1234"}\n' | PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call deleteSingleSMS)
printf '%s' "$del_empty" | grep -q '"success":false'
printf '%s' "$del_empty" | grep -q 'invalid_storage'
del_nomid=$(printf '{"indices":"7","storage":"SM","modem_id":"","fingerprint":"abcd1234"}\n' | PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call deleteSingleSMS)
printf '%s' "$del_nomid" | grep -q 'missing_modem_identity'
del_nofp=$(printf '{"indices":"7","storage":"SM","modem_id":"/sys/x","fingerprint":""}\n' | PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call deleteSingleSMS)
printf '%s' "$del_nofp" | grep -q 'missing_fingerprint'
del_noic=$(printf '{"indices":"7","storage":"SM","modem_id":"/sys/devices/wrong_card","fingerprint":"abcd1234"}\n' | PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call deleteSingleSMS)
printf '%s' "$del_noic" | grep -q '"success":false'
printf '%s' "$del_noic" | grep -q 'missing_sim_identity'
del_mm=$(printf '{"indices":"7","storage":"SM","modem_id":"/sys/devices/wrong_card","iccid":"8984048000000000001","fingerprint":"abcd1234"}\n' | PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call deleteSingleSMS)
printf '%s' "$del_mm" | grep -q '"success":false'
printf '%s' "$del_mm" | grep -q 'modem_identity_mismatch'
# Held renewal lock rejects fetchSMSNow cleanly without deleting renewal lock!
( flock -x 7; sleep 5 ) 7>"$FIXTURE/r_lock/doanduy_sms_renew.lock" &
sms_rh=$!
sleep 0.2 2>/dev/null || sleep 1
f_busy=$(PATH="$FIXTURE/sim_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/r_cfg" WWAN_LOCK_DIR="$FIXTURE/r_lock" sh "$FIXTURE/sms_rpcd_test.sh" call fetchSMSNow < /dev/null)
kill "$sms_rh" 2>/dev/null || true; wait "$sms_rh" 2>/dev/null || true
printf '%s' "$f_busy" | grep -q 'renewal_in_progress'

# S02-4 & Item #12: tab_sms.js Node test — structured v2 JSON enforces MT disabled, SM/ME passes modem_id+iccid+fingerprint+backend, legacy text is read-only
if command -v node >/dev/null 2>&1; then
    node - "$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_sms.js" << 'NODEEOF'
const fs = require('fs');
const vm = require('vm');
const src = fs.readFileSync(process.argv[2], 'utf8');
const fnMatch = src.match(/function parseAndRenderSMS[\s\S]*?\n\}\n/);
if (!fnMatch) { console.error('parseAndRenderSMS not found'); process.exit(1); }
const calls = [];
const sandbox = {
  E: (tag, attrs, children) => ({ tag, attrs: attrs || {}, children: Array.isArray(children) ? children : (children !== undefined ? [children] : []) }),
  confirm: () => true,
  callDeleteSingleSMS: (ids, st, mid, ic, fp, be) => { calls.push({ ids, st, mid, ic, fp, be }); return Promise.resolve({ success: true }); },
  callFetchSMS: () => Promise.resolve({ inbox: '', modem_id: '' }),
  ui: { addNotification: () => {} },
  document: { getElementById: () => null }
};
vm.createContext(sandbox);
vm.runInContext(fnMatch[0], sandbox);
function findButtons(nodes, out = []) {
  for (const n of nodes) {
    if (!n || typeof n !== 'object') continue;
    if (n.tag === 'button') out.push(n);
    if (n.children) findButtons(n.children, out);
  }
  return out;
}
// 1. Structured v2 MT entry: delete button MUST be disabled
const mtV2 = { version: 2, backend: 'at', modem_id: 'sysfs-card-b', iccid: '8984048000000000001', messages: [
  { indices: '7', store: 'MT', backend: 'at', from: '191', datetime: '26/12/07 01:00:00', utc_epoch: 100, body: 'Hello MT', fingerprint: '1122334455667788' }
]};
const mtBtns = findButtons(sandbox.parseAndRenderSMS(mtV2, 'sysfs-card-b'));
if (!mtBtns.find(b => b.attrs.disabled === true)) { console.error('Expected disabled delete button for MT entry'); process.exit(1); }
// 2. Structured v2 SM QMI entry: delete button enabled and passes exact indices, SM, modem_id, iccid, fingerprint, backend='qmi'
const smV2 = { version: 2, backend: 'qmi', modem_id: 'sysfs-card-b', iccid: '8984048000000000001', messages: [
  { indices: '3,4', store: 'SM', backend: 'qmi', from: '191', datetime: '26/12/07 01:00:00', utc_epoch: 200, body: 'Hello SM', fingerprint: 'aabbccdd11223344' }
]};
const smDel = findButtons(sandbox.parseAndRenderSMS(smV2, 'sysfs-card-b')).find(b => String(b.children).includes('Xóa'));
if (!smDel || smDel.attrs.disabled) { console.error('SM structured delete button should be enabled'); process.exit(1); }
smDel.attrs.click({});
if (calls.length !== 1 || calls[0].ids !== '3,4' || calls[0].st !== 'SM' || calls[0].mid !== 'sysfs-card-b' || calls[0].ic !== '8984048000000000001' || calls[0].fp !== 'aabbccdd11223344' || calls[0].be !== 'qmi') {
  console.error('Unexpected SM structured delete call:', calls); process.exit(1);
}
// 3. Legacy plain-text inbox (no structured v2): MUST be read-only (delete disabled!)
const legBtns = findButtons(sandbox.parseAndRenderSMS('[ THẺ SIM (SM) ]\nMSG: 3\nFrom: 191\nDate/Time: 26/12/07 01:00:00\nLegacy text', 'sysfs-card-b'));
if (!legBtns.find(b => b.attrs.disabled === true) || legBtns.some(b => !b.attrs.disabled && String(b.children).includes('Xóa'))) {
  console.error('Legacy plain-text SMS must not have active delete button'); process.exit(1);
}
if (!src.includes('hasPhysicalSim')) {
  console.error('Missing hasPhysicalSim check in tab_sms.js'); process.exit(1);
}
NODEEOF
fi

# S02-5: Verify read_pcie_sms.lua compute_sms_fingerprint handles values >= 2^31 on Lua 5.1 int32 AND VinaPhone carrier detection works in getSMSInfo
READ_LUA="$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua"
if command -v lua5.1 >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; then
    LUA_CHK=$(command -v lua5.1 2>/dev/null || command -v lua)
    LUA_SRC="$READ_LUA" "$LUA_CHK" -e '
        local f = assert(io.open(os.getenv("LUA_SRC"), "r"))
        local s = f:read("*a"); f:close()
        local blk = assert(s:match("(local function fmt_u32_hex.-return fmt_u32_hex%(h1%) %.%. fmt_u32_hex%(h2%)\nend)"), "fmt_u32_hex block missing")
        local chunk = "local function norm_store_code(x) return tostring(x or \"\") end\n" .. blk .. "\nreturn compute_sms_fingerprint\n"
        local fn = assert(loadstring(chunk))()
        local fp = fn("SM", "888", "2026/12/09 09:32:46", "Quy khach hien khong dang ky su dung goi cuoc VinaPhone")
        assert(type(fp) == "string" and #fp == 16 and fp:match("^[0-9a-f]+$"), "bad fp: " .. tostring(fp))
        assert(not s:match("string%.format%(\"%%08x%%08x\""), "unsafe %08x found")
    '
fi
grep -q 'sim_detected' "$SMS_RPCD"
grep -q '898402\*) carrier_name="VinaPhone"' "$SMS_RPCD"

# S02-6: Verify unlockSimPinPuk NEVER uses global wildcard PIN deletion & sendAT blocks destructive AT commands
rc=0
grep -qE 'rm -f[[:space:]]+/var/run/duydoan5g_pin_\*' "$SMS_RPCD" || rc=$?
[ "$rc" -eq 1 ]
grep -q '"code":"iface_unmapped"' "$SMS_RPCD"
grep -q '"\+CFUN=(0\|4\|5\|6\|7\|15\|1,1)' "$SMS_RPCD" || grep -q '+CFUN=(0|4|5|6|7|15|1,1)' "$SMS_RPCD"
grep -q '"getSimLockState":{"iface":"string"}' "$SMS_RPCD"
grep -q '"unlockSimPinPuk":{"pin":"string","puk":"string","iface":"string"}' "$SMS_RPCD"

# S02-7: Behavioral 2-modem runtime mock — unlockSimPinPuk clears ONLY mapped modem PIN halt files, preserves SIM B halt, fails closed when unmapped, and blocks destructive sendAT at runtime
mkdir -p "$FIXTURE/pin_run" "$FIXTURE/pin_tmp" "$FIXTURE/pin_cfg" "$FIXTURE/pin_etc" "$FIXTURE/pin_bin" "$FIXTURE/pin_rbin" "$FIXTURE/pin_lock"
printf '%s\n' "$FIXTURE/pin_tmp/ttyUSB0" > "$FIXTURE/pin_etc/custom_at_port"
: > "$FIXTURE/pin_tmp/ttyUSB0"
: > "$FIXTURE/pin_tmp/ttyUSB9"
cat > "$FIXTURE/pin_rbin/mock_lua_sender" << EOF
#!/bin/sh
cmd=""
for a in "\$@"; do cmd="\$a"; done
if [ "\${MOCK_CPIN_UNKNOWN:-0}" = "1" ] && [ "\$cmd" = "AT+CPIN?" ]; then
    printf 'ERROR\r\n'; exit 1
fi
case "\$cmd" in
    "AT+CPIN?")
        if [ -f "$FIXTURE/pin_tmp/mock_sim_ready" ]; then
            printf '+CPIN: READY\r\nOK\r\n'
        else
            printf '+CPIN: SIM PIN\r\nOK\r\n'
        fi
        ;;
    AT+CPIN=*) : > "$FIXTURE/pin_tmp/mock_sim_ready"; printf 'OK\r\n' ;;
    AT+QPINC?|AT+CPINR) printf '+QPINC: "SC",2,10\r\nOK\r\n' ;;
    *) printf 'OK\r\n' ;;
esac
EOF
chmod +x "$FIXTURE/pin_rbin/mock_lua_sender"
cat > "$FIXTURE/pin_bin/uci" << EOF
#!/bin/sh
[ "\$1" = "-c" ] && shift 2
[ "\$1" = "-q" ] && shift
case "\$1:\${2:-}" in
    show:network)
        echo "network.duydoan_5g=interface"
        echo "network.duydoan_5g.proto='duydoan5g'"
        echo "network.duydoan_5g.device='$FIXTURE/pin_tmp/ttyUSB0'"
        echo "network.wwan_b=interface"
        echo "network.wwan_b.proto='duydoan5g'"
        echo "network.wwan_b.device='$FIXTURE/pin_tmp/ttyUSB9'"
        ;;
    get:network.duydoan_5g.device) echo "$FIXTURE/pin_tmp/ttyUSB0" ;;
    get:network.wwan_b.device) echo "$FIXTURE/pin_tmp/ttyUSB9" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$FIXTURE/pin_bin/uci"
cat > "$FIXTURE/pin_bin/pidof" << 'EOF'
#!/bin/sh
exit 1
EOF
cat > "$FIXTURE/pin_bin/killall" << 'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$FIXTURE/pin_bin/pidof" "$FIXTURE/pin_bin/killall"
cp "$FIXTURE/sim_bin/jsonfilter" "$FIXTURE/pin_bin/jsonfilter"
sed -e "s|/tmp/|$FIXTURE/pin_tmp/|g" \
    -e "s|/var/run/|$FIXTURE/pin_run/|g" \
    -e "s|/etc/config/|$FIXTURE/pin_cfg/|g" \
    -e "s|/etc/custom_at_port|$FIXTURE/pin_etc/custom_at_port|g" \
    -e "s|/usr/bin/read_pcie_sms.lua|$FIXTURE/pin_rbin/mock_lua_sender|g" \
    -e 's|\[ -x /usr/bin/doanduy-modem-port \]|false|g' \
    -e 's|\[ -c "\$custom_p" \]|[ -e "$custom_p" ]|g' \
    -e 's|\[ ! -c "\$custom_p" \]|[ ! -e "$custom_p" ]|g' \
    -e 's|\[ -c "\$_sl_port" \]|[ -e "$_sl_port" ]|g' \
    -e 's|\[ -c "\$_ul_port" \]|[ -e "$_ul_port" ]|g' \
    -e 's|\[ -c "\$auth_p" \]|[ -e "$auth_p" ]|g' \
    -e 's|\[ ! -c "\$port" \]|[ ! -e "$port" ]|g' \
    -e "s|/sys/class/|$FIXTURE/r_sys/class/|g" "$SMS_RPCD" > "$FIXTURE/sms_pin_test.sh"

# Seed PIN halts for both SIM A (duydoan_5g) and SIM B (wwan_b)
printf '1\n' > "$FIXTURE/pin_run/duydoan5g_pin_duydoan_5g"
printf 'h1\n' > "$FIXTURE/pin_tmp/duydoan5g_pin_halt_duydoan_5g"
printf 'h1\n' > "$FIXTURE/pin_cfg/.duydoan5g_pin_halt_duydoan_5g"
printf '1\n' > "$FIXTURE/pin_run/duydoan5g_pin_wwan_b"
printf 'h2\n' > "$FIXTURE/pin_tmp/duydoan5g_pin_halt_wwan_b"
printf 'h2\n' > "$FIXTURE/pin_cfg/.duydoan5g_pin_halt_wwan_b"

# 1) Wrong requested iface must fail closed with iface_unmapped and keep BOTH halts
ul_mismatch=$(printf '{"pin":"1234","iface":"wwan_b"}\n' | PATH="$FIXTURE/pin_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/pin_cfg" WWAN_LOCK_DIR="$FIXTURE/pin_lock" WWAN_RUN_DIR="$FIXTURE/pin_run" sh "$FIXTURE/sms_pin_test.sh" call unlockSimPinPuk)
printf '%s' "$ul_mismatch" | grep -q '"code":"iface_unmapped"' || { echo "S02-7 mismatch failed: $ul_mismatch" >&2; exit 1; }
[ -f "$FIXTURE/pin_tmp/duydoan5g_pin_halt_duydoan_5g" ]
[ -f "$FIXTURE/pin_tmp/duydoan5g_pin_halt_wwan_b" ]

# 1b) Unknown/+CPIN? timeout MUST fail closed without mutating or clearing halts
ul_unk=$(printf '{"pin":"1234","iface":"duydoan_5g"}\n' | MOCK_CPIN_UNKNOWN=1 PATH="$FIXTURE/pin_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/pin_cfg" WWAN_LOCK_DIR="$FIXTURE/pin_lock" WWAN_RUN_DIR="$FIXTURE/pin_run" sh "$FIXTURE/sms_pin_test.sh" call unlockSimPinPuk)
printf '%s' "$ul_unk" | grep -q '"lock_state":"UNKNOWN"' || { echo "S02-7 unknown fail-closed error: $ul_unk" >&2; exit 1; }
[ -f "$FIXTURE/pin_tmp/duydoan5g_pin_halt_duydoan_5g" ]

# 2) Valid unlock on duydoan_5g clears ONLY duydoan_5g halts; wwan_b halts MUST stay intact!
ul_ok=$(printf '{"pin":"1234"}\n' | PATH="$FIXTURE/pin_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/pin_cfg" WWAN_LOCK_DIR="$FIXTURE/pin_lock" WWAN_RUN_DIR="$FIXTURE/pin_run" sh "$FIXTURE/sms_pin_test.sh" call unlockSimPinPuk)
printf '%s' "$ul_ok" | grep -q '"success":true' || { echo "S02-7 unlock failed: $ul_ok" >&2; exit 1; }
printf '%s' "$ul_ok" | grep -q '"iface":"duydoan_5g"' || { echo "S02-7 iface failed: $ul_ok" >&2; exit 1; }
[ ! -e "$FIXTURE/pin_run/duydoan5g_pin_duydoan_5g" ]
[ ! -e "$FIXTURE/pin_tmp/duydoan5g_pin_halt_duydoan_5g" ]
[ ! -e "$FIXTURE/pin_cfg/.duydoan5g_pin_halt_duydoan_5g" ]
[ -f "$FIXTURE/pin_run/duydoan5g_pin_wwan_b" ]
[ -f "$FIXTURE/pin_tmp/duydoan5g_pin_halt_wwan_b" ]
[ -f "$FIXTURE/pin_cfg/.duydoan5g_pin_halt_wwan_b" ]

# 3) sendAT runtime denylist blocks AT+CFUN=0 / AT+EGMR=1,7 / vendor IMEI writes / AT+CPIN= / AT&F
for bad_at in 'AT+CFUN=0' 'at + cfun = 1,1' 'AT+CFUN=15' 'AT+EGMR=1,7,\"123\"' 'AT+EGMREXT=1,7,\"123\"' 'AT+SIMEI=123' 'AT+MODIMEI=123' 'AT!NVENCRYPTIMEI=1' 'AT+CPIN=\"1234\"' 'AT&F'; do
    at_blk=$(printf '{"cmd":"%s"}\n' "$bad_at" | PATH="$FIXTURE/pin_bin:$PATH" DOANDUY_UCI_CFG_DIR="$FIXTURE/pin_cfg" WWAN_LOCK_DIR="$FIXTURE/pin_lock" WWAN_RUN_DIR="$FIXTURE/pin_run" sh "$FIXTURE/sms_pin_test.sh" call sendAT)
    printf '%s' "$at_blk" | grep -q '"blocked":true' || { echo "S02-7 sendAT block failed ($bad_at): $at_blk" >&2; exit 1; }
done

# S02-8: [P0-03] read_pcie_sms.lua CONNECT terminal recognition + -hupcl DTR preservation & tab_sms.js 24-hour HH:MM:SS regex
grep -q "stty -F '%s' 115200 raw -hupcl -echo" "$READ_LUA"
grep -q '"/dev/ttyACM2", "/dev/ttyACM1", "/dev/ttyACM0"' "$READ_LUA"
if command -v lua5.1 >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; then
    LUA_CHK=$(command -v lua5.1 2>/dev/null || command -v lua)
    LUA_SRC="$READ_LUA" "$LUA_CHK" -e '
        local f = assert(io.open(os.getenv("LUA_SRC"), "r"))
        local s = f:read("*a"); f:close()
        local blk = assert(s:match("(local function is_terminal_at_error_line.-local function read_raw_until)"), "AT terminal block missing")
        blk = blk:gsub("\nlocal function read_raw_until$", "\n")
        local fn = assert(loadstring(blk .. "\nreturn { cmd_conn = cmd_allows_connect, has = has_terminal_at_result, ok = is_terminal_ok, err = is_terminal_error }\n"))()
        assert(fn.cmd_conn("AT+CGDATA=\"M-RAW_IP\",1") == true, "AT+CGDATA must allow CONNECT")
        assert(fn.cmd_conn("AT+XDATACHANNEL=1,1,\"/USBCDC/0\",\"/USBHS/NCM/0\",2,1;+CGDATA=\"M-RAW_IP\",1") == true, "chained +CGDATA must allow CONNECT")
        assert(fn.cmd_conn("ATD*99#") == true and fn.cmd_conn("ATO") == true and fn.cmd_conn("ATA") == true, "ATD/ATO/ATA must allow CONNECT")
        assert(fn.cmd_conn("AT+CGDATA=?") == false and fn.cmd_conn("AT+CMGL=4") == false and fn.cmd_conn("AT+CMGR=1") == false, "SMS/test cmds must NOT allow CONNECT")
        assert(fn.has("AT+CGDATA=\"M-RAW_IP\",1\r\nCONNECT\r\n", true) == true, "CONNECT should be terminal for CGDATA")
        assert(fn.ok("AT+CGDATA=\"M-RAW_IP\",1\r\nCONNECT\r\n", true) == true, "CONNECT should be terminal ok for CGDATA")
        assert(fn.err("AT+CGDATA=\"M-RAW_IP\",1\r\nCONNECT\r\n", true) == false, "CONNECT must not be error")
        assert(fn.ok("CONNECT 150000000\r\n", true) == true, "CONNECT <rate> should be terminal ok for CGDATA")
        assert(fn.has("CONNECT", true) == false, "unterminated CONNECT must wait for CR/LF")
        assert(fn.ok("CONNECT\r\nERROR\r\n", true) == false and fn.err("CONNECT\r\nERROR\r\n", true) == false, "mixed CONNECT+ERROR must be ambiguous")
        local sms_partial = "+CMGR: \"REC UNREAD\",\"+84900000000\",,\"26/12/18,12:00:00+28\"\r\nCONNECT\r\nCONNECT TO WIFI\r\n"
        assert(fn.has(sms_partial, false) == false and fn.has(sms_partial) == false, "SMS body containing CONNECT must NOT terminate early")
        assert(fn.ok(sms_partial .. "OK\r\n", false) == true, "SMS body containing CONNECT followed by OK must succeed")
        assert(fn.ok("OK\r\n", false) == true and fn.err("+CME ERROR: 10\r\n", false) == true, "standard OK/CME ERROR regression")
    '
fi
TAB_SMS_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_sms.js"
if command -v node >/dev/null 2>&1; then
    node - "$TAB_SMS_JS" << 'NODETABSMSEOF'
const fs = require('fs');
const src = fs.readFileSync(process.argv[2], 'utf8');
const m = src.match(/val\.match\((\/\^\(\[01\]\[0-9\]\|2\[0-3\]\):\[0-5\]\[0-9\]:\[0-5\]\[0-9\]\$\/)\)/);
if (!m) { console.error('Missing strict 24h HH:MM:SS regex in tab_sms.js'); process.exit(1); }
const re = /^([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$/;
for (const good of ['00:00:00', '01:25:30', '19:05:59', '23:59:59']) {
  if (!re.test(good)) { console.error('Valid time rejected:', good); process.exit(1); }
}
for (const bad of ['24:00:00', '99:99:99', '12:60:00', '12:00:60', '1:02:03']) {
  if (re.test(bad)) { console.error('Invalid time accepted:', bad); process.exit(1); }
}
NODETABSMSEOF
fi

# r224 T09/T10/T11/T12: USB mode gates, SIM slot cache purge, USSD interactive/cancel session, strict 2-modem guard
(
    T09_DIR="$FIXTURE/r224_rpc"
    mkdir -p "$T09_DIR/bin" "$T09_DIR/sys_mod" "$T09_DIR/lib_mod" "$T09_DIR/tmp" "$T09_DIR/cfg" "$T09_DIR/lock" "$T09_DIR/run" \
             "$T09_DIR/sys2/devices/1-1" "$T09_DIR/sys2/devices/1-2" "$T09_DIR/sys2/bus/usb/devices"
    for _sd in "1-1:10:wwan0" "1-2:11:wwan1"; do
        _s="${_sd%%:*}"; _r="${_sd#*:}"; _dv="${_r%%:*}"; _nd="${_r#*:}"
        mkdir -p "$T09_DIR/sys2/devices/$_s/${_s}:1.0/net/$_nd"
        printf '2c7c\n' > "$T09_DIR/sys2/devices/$_s/idVendor"
        printf '0801\n' > "$T09_DIR/sys2/devices/$_s/idProduct"
        printf 'SN_%s\n' "$_s" > "$T09_DIR/sys2/devices/$_s/serial"
        printf '1\n' > "$T09_DIR/sys2/devices/$_s/busnum"
        printf '%s\n' "$_dv" > "$T09_DIR/sys2/devices/$_s/devnum"
        printf '02\n' > "$T09_DIR/sys2/devices/$_s/${_s}:1.0/bInterfaceClass"
        printf '0e\n' > "$T09_DIR/sys2/devices/$_s/${_s}:1.0/bInterfaceSubClass"
        printf '00\n' > "$T09_DIR/sys2/devices/$_s/${_s}:1.0/bInterfaceProtocol"
        printf '00\n' > "$T09_DIR/sys2/devices/$_s/${_s}:1.0/bInterfaceNumber"
        ln -s "../../../devices/$_s" "$T09_DIR/sys2/bus/usb/devices/$_s"
    done
    cat > "$T09_DIR/bin/mock_ussd.lua" << 'EOF_MUSSD'
#!/bin/sh
_code=""; _cancel=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --ussd) _code="$2"; shift 2 ;;
        --ussd-cancel) _cancel=1; shift ;;
        *) shift ;;
    esac
done
if [ "$_cancel" -eq 1 ]; then
    echo '{"success":true,"session_active":false,"response":"","message":"closed"}'
    exit 0
fi
if [ "$_code" = "*101#" ]; then
    echo '{"success":true,"status":1,"session_active":true,"dcs":72,"response":"1.Kiem tra 2.Nap tien"}'
else
    echo '{"success":true,"status":0,"session_active":false,"dcs":15,"response":"OK"}'
fi
EOF_MUSSD
    chmod +x "$T09_DIR/bin/mock_ussd.lua"
    # T09a: setUsbMode rejects missing confirm=1
    _um_nc=$(printf '{"mode":"mbim"}\n' | DOANDUY_UCI_CFG_DIR="$T09_DIR/cfg" WWAN_LOCK_DIR="$T09_DIR/lock" WWAN_TMP_DIR="$T09_DIR/tmp" DD_LAB_SYS_MODULE="$T09_DIR/sys_mod" DD_LAB_LIB_MODULES="$T09_DIR/lib_mod" sh "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call setUsbMode)
    printf '%s' "$_um_nc" | grep -q '"code":"confirm_required"' || { echo "T09a FAIL: $_um_nc" >&2; exit 1; }
    # T09b: setUsbMode rejects missing kernel driver even with confirm=1
    _um_nd=$(printf '{"mode":"mbim","confirm":"1"}\n' | DOANDUY_UCI_CFG_DIR="$T09_DIR/cfg" WWAN_LOCK_DIR="$T09_DIR/lock" WWAN_TMP_DIR="$T09_DIR/tmp" DD_LAB_SYS_MODULE="$T09_DIR/sys_mod" DD_LAB_LIB_MODULES="$T09_DIR/lib_mod" sh "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call setUsbMode)
    printf '%s' "$_um_nd" | grep -q '"code":"missing_kernel_driver"' || { echo "T09b FAIL: $_um_nd" >&2; exit 1; }
    # T10: verify switchSimSlot purges stale ICCID/SIM/PIN cache & never calls AT+CPIN=
    grep -q 'duydoan5g_pin_halt_' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
    grep -q 'META_ICCID=' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
    ! ( awk '/switchSimSlot\)/,/sendUSSD\)/' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" | grep -q 'AT+CPIN=' )
    # T11: sendUSSD validates code & delegates to mock engine without logging payload
    _us_bad=$(printf '{"code":"123;AT+CFUN=0"}\n' | DOANDUY_UCI_CFG_DIR="$T09_DIR/cfg" WWAN_LOCK_DIR="$T09_DIR/lock" WWAN_TMP_DIR="$T09_DIR/tmp" sh "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call sendUSSD)
    printf '%s' "$_us_bad" | grep -q '"code":"invalid_code"' || { echo "T11a FAIL: $_us_bad" >&2; exit 1; }
    # T12: unscoped write rejected when 2 physical modems exist in WWAN_SYSFS
    _m2_rej=$(printf '{"cmd":"ATI"}\n' | WWAN_SYSFS="$T09_DIR/sys2" DOANDUY_UCI_CFG_DIR="$T09_DIR/cfg" WWAN_LOCK_DIR="$T09_DIR/lock" WWAN_TMP_DIR="$T09_DIR/tmp" sh "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call sendAT)
    printf '%s' "$_m2_rej" | grep -q '"code":"card_identity_mismatch"' || { echo "T12 FAIL: expected card_identity_mismatch on 2-modem unscoped sendAT, got: $_m2_rej" >&2; exit 1; }
    # T11b: ussd_cli lua function exists & cancels session on error/timeout
    grep -q 'local function ussd_cli(' "$READ_LUA"
    grep -q 'AT+CUSD=2' "$READ_LUA"
    # P1-4: switchSimSlot writes per-iface & per-card pin_inhibit markers and unlockSimPinPuk clears them on READY
    grep -q 'duydoan5g_pin_inhibit_' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
    grep -q 'duydoan5g_pin_inhibit_card_' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
    # P1-2: setCardMode reconcile passes --qmi-owner
    grep -q -- '--qmi-reconcile "$_rec_qdev" "$_rec_cur_gen" --qmi-owner' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
    # P1-1: duplicate-serial slot helper wired into both luci.sms-status and doanduy.rf
    grep -q 'dd_card_uid_matches' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
    grep -q 'dd_card_uid_matches' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.rf"
    # P1-4 behavioral unit test: _ul_pin_clear_safe (stale PIN on READY keeps inhibit; unlock with new PIN deletes stale PIN; missing section keeps inhibit)
    _p14_td="$T09_DIR/p14_uci"
    mkdir -p "$_p14_td/cfg" "$_p14_td/tmp" "$_p14_td/bin"
    cat > "$_p14_td/cfg/network" << 'EOF_P14NET'
config interface 'duydoan_5g'
	option proto 'duydoan5g'
	option 'pincode' '1111'
EOF_P14NET
    cat > "$_p14_td/bin/uci" << EOF_P14UCI
#!/bin/sh
_cfg=""
while [ "\$#" -gt 0 ]; do
    case "\$1" in
        -c) _cfg="\$2"; shift 2 ;;
        -q) shift ;;
        *) break ;;
    esac
done
_cmd="\${1:-}"; shift || true
case "\$_cmd" in
    changes) exit 0 ;;
    delete) sed -i "/pincode/d" "\${_cfg}/network" ;;
    commit) exit 0 ;;
    revert) exit 0 ;;
esac
EOF_P14UCI
    chmod +x "$_p14_td/bin/uci"
    awk '/^                    _ul_pin_clear_safe\(\)/,/^                    _ul_cpin=/' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" | sed '$d' > "$_p14_td/fn.sh"
    (
        PATH="$_p14_td/bin:$PATH"
        _ul_cfg="$_p14_td/cfg"
        _ul_tmp="$_p14_td/tmp"
        . "$_p14_td/fn.sh"
        ! _ul_pin_clear_safe "duydoan_5g" "" || { echo "P1-4 FAIL: READY with stale PIN must keep inhibit" >&2; exit 1; }
        ! _ul_pin_clear_safe "missing_if" "2222" || { echo "P1-4 FAIL: missing section must fail closed" >&2; exit 1; }
        _ul_pin_clear_safe "duydoan_5g" "2222" || { echo "P1-4 FAIL: unlock with new PIN must delete stale PIN" >&2; exit 1; }
        ! grep -q '1111' "$_p14_td/cfg/network" || { echo "P1-4 FAIL: stale PIN 1111 still in committed network" >&2; exit 1; }
        _ul_pin_clear_safe "duydoan_5g" "" || { echo "P1-4 FAIL: ABSENT pincode should allow clearing inhibit" >&2; exit 1; }
    )
)

# r225 T18: Mandatory Lua selftest + PRODUCTION CLI integration tests (items 1,2,3,4,5)
# r225 T19: lpac absent -> lpac_not_installed + nonzero lpac exit with LPA:1$ redaction (item 10)
_r225_lua=$(command -v lua5.1 2>/dev/null || command -v lua 2>/dev/null || true)
[ -n "$_r225_lua" ] || { echo "T18 FAIL: lua5.1/lua is mandatory for r225 tests!" >&2; exit 1; }
"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mbim_qmi_sms.lua" --selftest | grep -q 'MBIM_QMI_SMS SELFTEST OK'

# Build pure-Lua nixio mock harness to execute the REAL read_pcie_sms.lua CLI against binary QMI & MBIM frames!
_t18=$(mktemp -d /tmp/dd_t18.XXXXXX)
mkdir -p "$_t18/lua" "$_t18/run" "$_t18/tmp" "$_t18/lock" "$_t18/cfg" "$_t18/bin"
cat > "$_t18/lua/nixio.lua" <<'EOF_NIXIO'
local M = {}
M.fs = {}
local _log_f = os.getenv("MOCK_WIRE_LOG") or ""
local _mode = os.getenv("MOCK_DEV_MODE") or "qmi_ok"
local _cur_sysfs = os.getenv("MOCK_SYSFS") or "/sys/devices/usb1/1-2"
local _iccid_1 = os.getenv("MOCK_ICCID_1") or "89840480000123456789"
local _iccid_2 = os.getenv("MOCK_ICCID_2") or _iccid_1
local _sms_idx = tonumber(os.getenv("MOCK_MBIM_RET_IDX") or "5", 10)
local _sms_pdu_hex = os.getenv("MOCK_MBIM_PDU") or "07914889123456F7040B914890123456F700002210101200002804F4F29C0E"
local _send_count = 0

local function log(s)
	if #_log_f > 0 then
		local f = io.open(_log_f, "a")
		if f then f:write(s .. "\n"); f:close() end
	end
end
local function u16le(n) return string.char(n % 256, math.floor(n / 256) % 256) end
local function u32le(n)
	local b1 = n % 256; n = math.floor(n / 256)
	local b2 = n % 256; n = math.floor(n / 256)
	local b3 = n % 256; n = math.floor(n / 256)
	return string.char(b1, b2, b3, n % 256)
end
local function rd16(s, p) return s:byte(p) + s:byte(p + 1) * 256 end
local function rd32(s, p) return s:byte(p) + s:byte(p + 1) * 256 + s:byte(p + 2) * 65536 + s:byte(p + 3) * 16777216 end
local function hex2bin(h)
	local t = {}
	for i = 1, #h, 2 do t[#t + 1] = string.char(tonumber(h:sub(i, i + 1), 16)) end
	return table.concat(t)
end
local function u16str(s)
	local t = {}
	for i = 1, #s do t[#t + 1] = string.char(s:byte(i), 0) end
	return table.concat(t)
end
local function make_qmi_resp(svc, cid, txid, msg_id, tlvs_bin)
	local sdu
	if svc == 0 then
		sdu = string.char(0x01, txid % 256) .. u16le(msg_id) .. u16le(#tlvs_bin) .. tlvs_bin
	else
		sdu = string.char(0x02) .. u16le(txid) .. u16le(msg_id) .. u16le(#tlvs_bin) .. tlvs_bin
	end
	return string.char(0x01) .. u16le(5 + #sdu) .. string.char(0x80, svc, cid) .. sdu
end
local function tlv(t, v) return string.char(t) .. u16le(#v) .. v end
local function ok_tlv() return tlv(0x02, u16le(0) .. u16le(0)) end

local function make_mbim_done(tid, uuid, cid, ib)
	return u32le(0x80000003) .. u32le(48 + #ib) .. u32le(tid) .. u32le(1) .. u32le(0) .. uuid .. u32le(cid) .. u32le(0) .. u32le(#ib) .. ib
end

local UUID_BC = string.char(0xa2,0x89,0xcc,0x33, 0xbc,0xbb, 0x8b,0x4f, 0xb6,0xb0, 0x13,0x3e, 0xc2,0xaa, 0xe6,0xdf)
local UUID_SMS = string.char(0x53,0x3f,0xbe,0xeb, 0x14,0xfe, 0x44,0x67, 0x9f,0x90, 0x33,0xa2, 0x23,0xe5, 0x6c,0x3f)

function M.open_flags(...) return 0 end
function M.poll_flags(...) return 0 end
function M.getpid() return 12345 end
function M.getuid() return 0 end
function M.gettimeofday() return os.time(), 0 end
function M.poll(_, _) return 1 end
M.const = {}
M.bit = {
	band = function(a, b)
		local r, p = 0, 1
		a, b = math.floor(a or 0), math.floor(b or 0)
		for _ = 0, 31 do
			if a % 2 == 1 and b % 2 == 1 then r = r + p end
			a = math.floor(a / 2); b = math.floor(b / 2); p = p * 2
		end
		return r
	end,
	bor = function(a, b)
		local r, p = 0, 1
		a, b = math.floor(a or 0), math.floor(b or 0)
		for _ = 0, 31 do
			if a % 2 == 1 or b % 2 == 1 then r = r + p end
			a = math.floor(a / 2); b = math.floor(b / 2); p = p * 2
		end
		return r
	end,
	bxor = function(a, b)
		local r, p = 0, 1
		a, b = math.floor(a or 0), math.floor(b or 0)
		for _ = 0, 31 do
			if (a % 2) ~= (b % 2) then r = r + p end
			a = math.floor(a / 2); b = math.floor(b / 2); p = p * 2
		end
		return r
	end,
	lshift = function(a, n) return math.floor((a or 0) * (2 ^ (n or 0))) % 4294967296 end,
	rshift = function(a, n) return math.floor(math.floor(a or 0) / (2 ^ (n or 0))) end,
	bnot = function(a) return 4294967295 - (math.floor(a or 0) % 4294967296) end,
}
function M.fs.access(p)
	if p and p:match("^/dev/cdc%-wdm") then return true end
	local f = io.open(p, "r")
	if f then f:close(); return true end
	return false
end
function M.fs.lstat(p, k) return M.fs.stat(p, k) end
function M.fs.stat(p, k)
	if p and p:match("^/dev/cdc%-wdm") then
		if k == "type" then return "chr" end
		return { type = "chr", rdev = 46256, ino = 71, ctime = 1700000000, mode = 8630 }
	end
	if p and p:match("doanduy_mbim_session_") then
		local f = io.open(p, "r")
		if f then f:close(); return (k == "type") and "reg" or { type = "reg" } end
		return nil
	end
	if p and p:match("/sys/") then return (k == "type") and "dir" or { type = "dir" } end
	local f = io.open(p, "r")
	if f then f:close(); return (k == "type") and "reg" or { type = "reg" } end
	return nil
end
function M.fs.realpath(p)
	if p and (p:match("/sys/class/usbmisc/") or p:match("/sys/dev/char/")) then return _cur_sysfs end
	return p
end
function M.fs.readlink(p) return nil end
function M.fs.rename(a, b) return os.rename(a, b) end
function M.fs.unlink(a) return os.remove(a) end
function M.fs.mkdir(a) return true end
function M.fs.dir(a) return nil end

function M.open(path, flags)
	if path and not path:match("^/dev/") then
		local f = io.open(path, "w")
		if not f then
			return {
				write = function() return 0 end,
				read = function() return "" end,
				sync = function() return true end,
				lock = function() return true end,
				close = function() return true end,
			}
		end
		return {
			write = function(_, d) f:write(d); return #d end,
			read = function() return "" end,
			sync = function() f:flush(); return true end,
			lock = function() return true end,
			close = function() f:close(); return true end,
		}
	end
	local rx = ""
	return {
		write = function(_, data)
			if data:byte(1) == 0x01 then
				-- QMI frame
				local svc = data:byte(5)
				local cid = data:byte(6)
				local txid = (svc == 0) and data:byte(8) or rd16(data, 8)
				local mid = (svc == 0) and rd16(data, 9) or rd16(data, 10)
				log(string.format("QMI svc=%d mid=0x%04X", svc, mid))
				if svc == 0 and mid == 0x0022 then
					rx = rx .. make_qmi_resp(0, 0, txid, 0x0022, ok_tlv() .. tlv(0x01, string.char(data:byte(16) or 5, 7)))
				elseif svc == 0 and mid == 0x0023 then
					rx = rx .. make_qmi_resp(0, 0, txid, 0x0023, ok_tlv() .. tlv(0x01, data:sub(16, 17)))
				elseif svc == 0x05 and mid == 0x0058 then
					rx = rx .. make_qmi_resp(svc, cid, txid, 0x0058, ok_tlv() .. tlv(0x10, u32le(0)))
				elseif svc == 0x0B and mid == 0x002F then
					local cs = u16le(0) .. u16le(0xFFFF) .. u16le(0xFFFF) .. u16le(0xFFFF) .. string.char(1)
					rx = rx .. make_qmi_resp(svc, cid, txid, 0x002F, ok_tlv() .. tlv(0x10, cs))
				elseif svc == 0x0B and mid == 0x0020 then
					-- UIM Read Transparent EF_ICCID (swapped BCD!)
					local ic = (_send_count >= 1) and _iccid_2 or _iccid_1
					local bcd = {}
					for i = 1, #ic, 2 do
						local a = tonumber(ic:sub(i, i), 16)
						local b = tonumber(ic:sub(i + 1, i + 1), 16) or 0xF
						bcd[#bcd + 1] = string.char(a + b * 16)
					end
					local raw = table.concat(bcd)
					rx = rx .. make_qmi_resp(svc, cid, txid, 0x0020, ok_tlv() .. tlv(0x11, u16le(#raw) .. raw))
				elseif svc == 0x05 and mid == 0x0020 then
					_send_count = _send_count + 1
					if _mode ~= "qmi_lost" then
						rx = rx .. make_qmi_resp(svc, cid, txid, mid, ok_tlv() .. tlv(0x01, u16le(42)))
					end
				else
					rx = rx .. make_qmi_resp(svc, cid, txid, mid, ok_tlv())
				end
			elseif #data >= 12 then
				-- MBIM frame
				local mt = rd32(data, 1)
				local tid = rd32(data, 9)
				log(string.format("MBIM type=0x%08X tid=%d", mt, tid))
				if mt == 0x00000001 then
					rx = rx .. u32le(0x80000001) .. u32le(16) .. u32le(tid) .. u32le(0)
				elseif mt == 0x00000002 then
					rx = rx .. u32le(0x80000002) .. u32le(16) .. u32le(tid) .. u32le(0)
				elseif mt == 0x00000003 then
					local uuid = data:sub(21, 36)
					local cid = rd32(data, 37)
					log(string.format("MBIM_CMD cid=%d bc=%s sms=%s", cid, tostring(uuid == UUID_BC), tostring(uuid == UUID_SMS)))
					if uuid == UUID_BC and cid == 2 then
						local ic = (_send_count >= 1) and _iccid_2 or _iccid_1
						local ic_u = u16str(ic)
						local im_u = u16str("452040123456789")
						local ib = u32le(1) .. u32le(20) .. u32le(#im_u) .. u32le(20 + #im_u) .. u32le(#ic_u) .. im_u .. ic_u
						rx = rx .. make_mbim_done(tid, uuid, cid, ib)
					elseif uuid == UUID_BC and cid == 1 then
						local imei_u = u16str("356938035643809")
						local ib = string.rep("\0", 40) .. u32le(48) .. u32le(#imei_u) .. imei_u
						rx = rx .. make_mbim_done(tid, uuid, cid, ib)
					elseif uuid == UUID_SMS and cid == 2 then
						local pbin = hex2bin(_sms_pdu_hex)
						local rec = u32le(_sms_idx) .. u32le(0) .. u32le(16) .. u32le(#pbin) .. pbin
						local ib = u32le(0) .. u32le(1) .. u32le(16) .. u32le(#rec) .. rec
						rx = rx .. make_mbim_done(tid, uuid, cid, ib)
					elseif uuid == UUID_SMS and cid == 3 then
						_send_count = _send_count + 1
						rx = rx .. make_mbim_done(tid, uuid, cid, u32le(7))
					elseif uuid == UUID_SMS and cid == 4 then
						rx = rx .. make_mbim_done(tid, uuid, cid, "")
					end
				end
			end
			return #data
		end,
		read = function(_, n)
			if #rx == 0 then return nil end
			local ch = rx:sub(1, n or 4096)
			rx = rx:sub((n or 4096) + 1)
			return ch
		end,
		lock = function() return true end,
		stat = function() return { type = "chr", rdev = 46256, ino = 71, ctime = 1700000000, mode = 8630 } end,
		sync = function() return true end,
		close = function() return true end,
	}
end
return M
EOF_NIXIO

# (1) Real QMI 0x0020 CLI send via build_ucs2_pdus
: > "$_t18/wire.log"
_q1=$(LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	-p /dev/cdc-wdm0 --require-iccid --expect-sysfs /sys/devices/usb1/1-2 --expect-iccid 89840480000123456789 --qmi-send "+84901234567" "Hello r225")
printf '%s' "$_q1" | grep -q '"success":true.*"state":"submitted"' || { echo "T18(1a) FAIL QMI send: $_q1" >&2; exit 1; }
grep -q 'QMI svc=5 mid=0x0020' "$_t18/wire.log" || { echo "T18(1a) FAIL missing QMI 0x0020" >&2; exit 1; }

# (2) Wrong-card (--expect-sysfs mismatch), stale-generation (--expect-tgen mismatch), & changed ICCID mid-multipart
_q2_rc=0
LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-9" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	-p /dev/cdc-wdm0 --require-iccid --expect-sysfs /sys/devices/usb1/1-2 --expect-iccid 89840480000123456789 --qmi-send "+84901234567" "Hello" >/dev/null 2>&1 || _q2_rc=$?
[ "$_q2_rc" -eq 79 ] || { echo "T18(2a) FAIL wrong sysfs expected rc=79 got $_q2_rc" >&2; exit 1; }

_q2_tg_rc=0
LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	-p /dev/cdc-wdm0 --require-iccid --expect-sysfs /sys/devices/usb1/1-2 --expect-tgen "v3:stale" --expect-iccid 89840480000123456789 --qmi-send "+84901234567" "Hello" >/dev/null 2>&1 || _q2_tg_rc=$?
[ "$_q2_tg_rc" -eq 79 ] || { echo "T18(2c) FAIL stale tgen expected rc=79 got $_q2_tg_rc" >&2; exit 1; }

_q2_mp_rc=0
_long_msg=$(awk 'BEGIN{for(i=0;i<90;i++) printf "A"}')
_q2_mp=$(LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" MOCK_ICCID_1="89840480000123456789" MOCK_ICCID_2="89840489999999999999" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	-p /dev/cdc-wdm0 --require-iccid --expect-sysfs /sys/devices/usb1/1-2 --expect-iccid 89840480000123456789 --qmi-send "+84901234567" "$_long_msg") || _q2_mp_rc=$?
[ "$_q2_mp_rc" -eq 77 ] && printf '%s' "$_q2_mp" | grep -q '"state":"partially_submitted".*"submitted":1' || { echo "T18(2b) FAIL mid-multipart ICCID swap rc=$_q2_mp_rc out=$_q2_mp" >&2; exit 1; }

# (3a) QMI lost response after write -> submission_unknown, rc=4, ZERO retry (exactly 1 WMS 0x0020 sent!)
: > "$_t18/wire.log"
_q3_rc=0
_q3_out=$(LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	MOCK_WIRE_LOG="$_t18/wire.log" MOCK_DEV_MODE="qmi_lost" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	-p /dev/cdc-wdm0 --require-iccid --expect-sysfs /sys/devices/usb1/1-2 --expect-iccid 89840480000123456789 --qmi-send "+84901234567" "LostReply") || _q3_rc=$?
[ "$_q3_rc" -eq 4 ] && printf '%s' "$_q3_out" | grep -q '"state":"submission_unknown"' || { echo "T18(3a) FAIL lost reply rc=$_q3_rc out=$_q3_out" >&2; exit 1; }
[ "$(grep -c 'QMI svc=5 mid=0x0020' "$_t18/wire.log")" -eq 1 ] || { echo "T18(3a) FAIL must NOT retry on submission_unknown!" >&2; exit 1; }

# (5a) Unknown MBIM ownership (no allow flag & no session file) -> rc=78 & 0 bytes written!
: > "$_t18/wire.log"
_m_unk_rc=0
LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	--mbim-dev /dev/cdc-wdm0 --mbim-send "+84901234567" "NoOpen" >/dev/null 2>&1 || _m_unk_rc=$?
[ "$_m_unk_rc" -eq 78 ] && [ ! -s "$_t18/wire.log" ] || { echo "T18(5a) FAIL unknown ownership must exit 78 with 0 bytes: rc=$_m_unk_rc" >&2; exit 1; }

# (5b) Active MBIM session file (matching boot_id + live gen_tag) -> ZERO OPEN/CLOSE messages emitted + MBIM read & send succeed!
printf 'dd-r225-mock-boot-id\n' > "$_t18/tmp/boot_id"
_m_lgen=$(LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	DOANDUY_BOOT_ID_FILE="$_t18/tmp/boot_id" MOCK_SYSFS="/sys/devices/usb1/1-2" \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" --qmi-gen /dev/cdc-wdm0)
# (5a-stale) Stale/non-active MBIM session file -> rc=78 & 0 bytes written!
printf 'release_pending|20|/dev/cdc-wdm0|dd-r225-mock-boot-id|%s\n' "$_m_lgen" > "$_t18/tmp/doanduy_mbim_session_cdc-wdm0.dat"
: > "$_t18/wire.log"
_m_st_s_rc=0
LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	DOANDUY_BOOT_ID_FILE="$_t18/tmp/boot_id" MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	--mbim-dev /dev/cdc-wdm0 --mbim-allow-open-close --mbim-send "+84901234567" "StaleSess" >/dev/null 2>&1 || _m_st_s_rc=$?
[ "$_m_st_s_rc" -eq 78 ] && [ ! -s "$_t18/wire.log" ] || { echo "T18(5a-stale) FAIL non-active session must exit 78 with 0 bytes: rc=$_m_st_s_rc" >&2; exit 1; }
printf 'active|20|/dev/cdc-wdm0|dd-r225-mock-boot-id|%s\n' "$_m_lgen" > "$_t18/tmp/doanduy_mbim_session_cdc-wdm0.dat"
: > "$_t18/wire.log"
_m_send=$(LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	DOANDUY_BOOT_ID_FILE="$_t18/tmp/boot_id" MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	--mbim-dev /dev/cdc-wdm0 --mbim-send "+84901234567" "ActiveOk")
printf '%s' "$_m_send" | grep -q '"success":true.*"state":"submitted"' || { echo "T18(5b) FAIL MBIM active send: $_m_send" >&2; exit 1; }
! grep -q 'MBIM type=0x00000001' "$_t18/wire.log" || { echo "T18(5b) FAIL emitted MBIM_OPEN on active bearer!" >&2; exit 1; }
! grep -q 'MBIM type=0x00000002' "$_t18/wire.log" || { echo "T18(5b) FAIL emitted MBIM_CLOSE on active bearer!" >&2; exit 1; }

# (4) MBIM read raw-PDU fingerprint + IMEI (+40/+44) + stale index/PDU delete rejection + bulk delete disabled
_m_rd=$(LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	DOANDUY_BOOT_ID_FILE="$_t18/tmp/boot_id" MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	SMS_INBOX_V2_PATH="$_t18/tmp/v2.json" SMS_INBOX_V1_PATH="$_t18/tmp/v1.json" \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	--mbim-dev /dev/cdc-wdm0 --mbim-read --emit-rpc-json)
printf '%s' "$_m_rd" | grep -q '"imei":"356938035643809"' || { echo "T18(4a) FAIL DEVICE_CAPS IMEI offset (+40/+44): $_m_rd" >&2; exit 1; }
_m_fp=$(printf '%s' "$_m_rd" | sed -nE 's/.*"fingerprint":"([0-9a-f]{16})".*/\1/p' | head -n 1)
[ -n "$_m_fp" ] || { echo "T18(4a) FAIL missing raw-PDU fingerprint: $_m_rd" >&2; exit 1; }
# Stale returned index (6 instead of 5) -> rc=76 & ZERO DELETE sent!
: > "$_t18/wire.log"
_m_st_rc=0
LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	DOANDUY_BOOT_ID_FILE="$_t18/tmp/boot_id" MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" MOCK_MBIM_RET_IDX=6 WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	--mbim-dev /dev/cdc-wdm0 --mbim-delete 5 --expect-sysfs /sys/devices/usb1/1-2 --expect-iccid 89840480000123456789 --expect-fingerprint "$_m_fp" >/dev/null 2>&1 || _m_st_rc=$?
[ "$_m_st_rc" -eq 76 ] && ! grep -q 'MBIM_CMD cid=4' "$_t18/wire.log" || { echo "T18(4b) FAIL stale index not rejected: rc=$_m_st_rc" >&2; exit 1; }
# Exact match -> deletes!
: > "$_t18/wire.log"
LUA_PATH="$_t18/lua/?.lua;$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/?.lua;;" \
	DOANDUY_BOOT_ID_FILE="$_t18/tmp/boot_id" MOCK_WIRE_LOG="$_t18/wire.log" MOCK_SYSFS="/sys/devices/usb1/1-2" MOCK_MBIM_RET_IDX=5 WWAN_TMP_DIR="$_t18/tmp" WWAN_LOCK_DIR="$_t18/lock" DD_SKIP_PROC_FD_SCAN=1 \
	"$_r225_lua" "$ROOT/luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua" \
	--mbim-dev /dev/cdc-wdm0 --mbim-delete 5 --expect-sysfs /sys/devices/usb1/1-2 --expect-iccid 89840480000123456789 --expect-fingerprint "$_m_fp" >/dev/null
grep -q 'MBIM_CMD cid=4' "$_t18/wire.log" || { echo "T18(4c) FAIL matching MBIM delete missing cid=4" >&2; exit 1; }
# Bulk delete on MBIM backend refused! (provide portable jsonfilter shim if absent on Debian Lab)
cat > "$_t18/bin/jsonfilter" <<'EOF_JF'
#!/bin/sh
key=""
while [ $# -gt 0 ]; do
	[ "$1" = "-e" ] && { key="${2#\$.}"; shift 2; continue; }
	shift
done
body=$(cat)
printf '%s' "$body" | sed -nE "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"([^\"]*)\".*/\1/p" | head -n 1
EOF_JF
chmod +x "$_t18/bin/jsonfilter"
_m_bd=$(printf '{"backend":"mbim","modem_id":"/sys/devices/usb1/1-2","iccid":"89840480000123456789","imei":"356938035643809","transport_gen":"v3:t"}\n' | PATH="$PATH:$_t18/bin" WWAN_LOCK_DIR="$_t18/lock" sh "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call deleteAllSMS)
printf '%s' "$_m_bd" | grep -q '"code":"mbim_bulk_delete_disabled"' || { echo "T18(4d) FAIL MBIM bulk delete must refuse: $_m_bd" >&2; exit 1; }

# (3b) AT-less sendSMS timeout/empty output -> submission_unknown, ZERO AT fallthrough!
awk '/^            sendSMS\)/,/^            sendRawPDU\)/' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" | sed '1d;$d;$d' > "$_t18/sendsms.sh"
_at_log="$_t18/at_fallback.log"
: > "$_at_log"
mkdir -p "$_t18/mockbin"
printf '#!/bin/sh\necho /dev/null\n' > "$_t18/mockbin/doanduy-modem-port"
chmod +x "$_t18/mockbin/doanduy-modem-port"
sed -e "s|/usr/bin/doanduy-modem-port|$_t18/mockbin/doanduy-modem-port|g" -e "s|/usr/bin/read_pcie_sms.lua|/bin/true|g" "$_t18/sendsms.sh" > "$_t18/sendsms_m.sh"
_s3_out2=$(PATH="$PATH:$_t18/bin" sh -c '
	input="{\"target\":\"+84901234567\",\"msg\":\"Hi\"}"
	_stm_json_str() { echo ""; }
	get_active_modem_port() { echo ""; }
	is_uncoordinated_stock_qmi() { return 1; }
	resolve_char_dev_sysfs() { echo "/sys/devices/usb1/1-2"; }
	dd_timeout_run() { return 124; }
	do_send_sms() { echo "AT_FALLBACK_CALLED" >> "'"$_at_log"'"; return 0; }
	. "'"$_t18"'/sendsms_m.sh"
' 2>/dev/null || true)
[ ! -s "$_at_log" ] || { echo "T18(3b) FAIL AT fallback was invoked after helper timeout!" >&2; exit 1; }
printf '%s' "$_s3_out2" | grep -q '"state":"submission_unknown"' || { echo "T18(3b) FAIL expected submission_unknown, got: $_s3_out2" >&2; exit 1; }

# (10) lpac absent -> lpac_not_installed; lpac nonzero exit with LPA:1$ secret -> lpac_op_failed + redacted!
_lpac_abs=$(printf '{}\n' | DD_LPAC_BIN="/nonexistent/lpac_r225" sh "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" call getEsimState)
printf '%s' "$_lpac_abs" | grep -q '"code":"lpac_not_installed"' || { echo "T19 FAIL: expected lpac_not_installed, got: $_lpac_abs" >&2; exit 1; }
cat > "$_t18/bin/lpac_fail" <<'EOF_LF'
#!/bin/sh
if [ "$1" = "chip" ]; then
	echo '{"payload":{"eidValue":"89001012012341234012345678901234"}}'
	exit 0
fi
echo '{"code":1,"msg":"LPA:1$smdp.example$SUPERSECRET999"}'
exit 1
EOF_LF
chmod +x "$_t18/bin/lpac_fail"
awk '/^                    _es_rc=0/,/^                \) 9>/' "$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status" | sed '$d' > "$_t18/esim_op.sh"
_lp_out=$(DD_LPAC_BIN="$_t18/bin/lpac_fail" sh -c '
	_es_bin="'"$_t18"'/bin/lpac_fail"; port="/dev/null"; _es_act="enable"; _es_ic="89840480000123456789"; _es_nick="vn"
	dd_timeout_run() { shift; "$@"; }
	json_esc() { printf "%s" "$1"; }
	. "'"$_t18"'/esim_op.sh"
' 2>/dev/null || true)
printf '%s' "$_lp_out" | grep -q '"success":false.*"code":"lpac_op_failed"' || { echo "T19(10) FAIL nonzero lpac masked: $_lp_out" >&2; exit 1; }
! printf '%s' "$_lp_out" | grep -q 'SUPERSECRET999' || { echo "T19(10) FAIL leaked LPA secret!" >&2; exit 1; }
# (10b) Cross-profile lpac JSON MUST fail enable readback when target ICCID is disabled and ANOTHER profile is enabled!
cat > "$_t18/bin/lpac_cross" <<'EOF_LC'
#!/bin/sh
if [ "$1" = "profile" ] && [ "$2" = "list" ]; then
	echo '{"type":"lpa","payload":{"code":0,"data":[{"iccid":"89840480000123456789","profileState":"disabled","profileNickname":"a"},{"iccid":"89840480000999999999","profileState":"enabled","profileNickname":"b"}]}}'
	exit 0
fi
echo '{"type":"lpa","payload":{"code":0,"message":"success"}}'
exit 0
EOF_LC
chmod +x "$_t18/bin/lpac_cross"
_lp_x=$(sh -c '
	_es_bin="'"$_t18"'/bin/lpac_cross"; port="/dev/null"; _es_act="enable"; _es_ic="89840480000123456789"; _es_nick=""
	dd_timeout_run() { shift; "$@"; }
	json_esc() { printf "%s" "$1"; }
	. "'"$_t18"'/esim_op.sh"
' 2>/dev/null || true)
printf '%s' "$_lp_x" | grep -q '"success":false.*"code":"lpac_verify_failed"' || { echo "T19(10b) FAIL cross-profile JSON matched wrong profile: $_lp_x" >&2; exit 1; }
_lp_n=$(sh -c '
	_es_bin="'"$_t18"'/bin/lpac_cross"; port="/dev/null"; _es_act="nickname"; _es_ic="89840480000123456789"; _es_nick=""
	dd_timeout_run() { shift; "$@"; }
	json_esc() { printf "%s" "$1"; }
	. "'"$_t18"'/esim_op.sh"
' 2>/dev/null || true)
printf '%s' "$_lp_n" | grep -q '"success":false.*"code":"lpac_verify_failed"' || { echo "T19(10c) FAIL empty nickname matched trivially: $_lp_n" >&2; exit 1; }
rm -rf "$_t18"

echo "SIM schedule passed stable cron dispatcher, unrelated-job preservation, 20x Golden-Window RNG (+-15m gap), octal safety, lock-inode hygiene, exit-75 retry, atomic savePackage, owned renewal flock, Phase 3 binding & CFUN ack, Lua 5.1 int32 fingerprint, VinaPhone SIM detection, 2-modem PIN halt isolation, structured SMS delete guard, and r224/r225 T09-T12/T18-T19 tests."
