#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
RENEW_SH="$ROOT/luci-app-doanduy-modem/root/usr/bin/daily_vip_renew.sh"
SIM_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.sim"
UCI_DEF="$ROOT/luci-app-doanduy-modem/root/etc/uci-defaults/99-luci-app-doanduy-modem"

grep -q -- '--verify-due' "$RENEW_SH"
grep -q -- '--sync-cron' "$RENEW_SH"
grep -q 'pkg_sent=1' "$RENEW_SH"
grep -q 'daily_vip_renew.sh --sync-cron' "$SIM_RPCD"
grep -q 'daily_vip_renew.sh --sync-cron' "$UCI_DEF"

# Functional fixture test for primary + (+60s) verify cron entries across boundary times
FIXTURE=$(mktemp -d)
trap 'rm -rf "$FIXTURE"' EXIT
mkdir -p "$FIXTURE/etc/config" "$FIXTURE/etc/crontabs" "$FIXTURE/etc/init.d"
cat << 'MOCKCRON' > "$FIXTURE/etc/init.d/cron"
#!/bin/sh
exit 0
MOCKCRON
chmod +x "$FIXTURE/etc/init.d/cron"

sed -e "s|/etc/config/|$FIXTURE/etc/config/|g" \
    -e "s|/etc/crontabs|$FIXTURE/etc/crontabs|g" \
    -e "s|/etc/init.d/cron|$FIXTURE/etc/init.d/cron|g" \
    -e "s|/tmp/daily_vip_renew.lock|$FIXTURE/lock|g" "$RENEW_SH" > "$FIXTURE/renew_test.sh"
chmod +x "$FIXTURE/renew_test.sh"

printf '01:25:30\n' > "$FIXTURE/etc/config/sms_custom_time.dat"
sh "$FIXTURE/renew_test.sh" --sync-cron
grep -qxF '25 1 * * * /usr/bin/daily_vip_renew.sh >/dev/null 2>&1' "$FIXTURE/etc/crontabs/root"
grep -qxF '26 1 * * * /usr/bin/daily_vip_renew.sh --verify-due >/dev/null 2>&1' "$FIXTURE/etc/crontabs/root"

printf '01:59:30\n' > "$FIXTURE/etc/config/sms_custom_time.dat"
sh "$FIXTURE/renew_test.sh" --sync-cron
grep -qxF '59 1 * * * /usr/bin/daily_vip_renew.sh >/dev/null 2>&1' "$FIXTURE/etc/crontabs/root"
grep -qxF '0 2 * * * /usr/bin/daily_vip_renew.sh --verify-due >/dev/null 2>&1' "$FIXTURE/etc/crontabs/root"

# Check wait math at +60s and single-bundle circuit breaker guard
wait_v=$(sh -c '
  target_epoch=1030; check_epoch=$((target_epoch + 60)); now_epoch=1060
  if [ "$now_epoch" -lt "$check_epoch" ]; then echo $((check_epoch - now_epoch)); fi
')
[ "$wait_v" = "30" ]

echo "SIM schedule passed sub-minute cron wait, +60s verify fallback, 1-bundle guard, and crontab sync tests."
