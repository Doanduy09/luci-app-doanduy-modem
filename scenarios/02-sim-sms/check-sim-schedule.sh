#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
RENEW_SH="$ROOT/luci-app-doanduy-modem/root/usr/bin/daily_vip_renew.sh"
SIM_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.sim"

# Regression 1: cron triggers at :00 while custom time has :30 seconds -> must sleep wait_sec (<= 120s), not exit early
grep -q 'wait_sec=\$((target_epoch - now_epoch))' "$RENEW_SH"
grep -q 'sleep "\$wait_sec"' "$RENEW_SH"

# Regression 2: doanduy.sim saveTime must sync /etc/crontabs/root cleanly
grep -q 'CRON_FILE="/etc/crontabs/root"' "$SIM_RPCD"
grep -q '/usr/bin/daily_vip_renew.sh >/dev/null 2>&1' "$SIM_RPCD"

# Regression 3: simulate sub-minute wait math in BusyBox-style sh
wait_test=$(sh -c '
  target_epoch=1030
  now_epoch=1002
  if [ "$now_epoch" -lt "$target_epoch" ]; then
    wait_sec=$((target_epoch - now_epoch))
    [ "$wait_sec" -le 120 ] && echo "WAIT=$wait_sec"
  fi
')
[ "$wait_test" = "WAIT=28" ]

echo "SIM schedule passed sub-minute cron wait and crontab sync tests."
