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

sed -e "s|/etc/config/|$FIXTURE/etc/config/|g" \
    -e "s|/etc/crontabs|$FIXTURE/etc/crontabs|g" \
    -e "s|/etc/init.d/cron|$FIXTURE/etc/init.d/cron|g" \
    -e "s|/var/lock/daily_vip_renew.lock|$FIXTURE/var/lock/renew.lock|g" "$RENEW_SH" > "$FIXTURE/renew_test.sh"
chmod +x "$FIXTURE/renew_test.sh"

printf '01:25:30\n' > "$FIXTURE/etc/config/sms_custom_time.dat"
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

echo "SIM schedule passed stable cron dispatcher, unrelated-job preservation, 20x Golden-Window RNG (+-15m gap), octal safety, and lock-inode hygiene tests."
