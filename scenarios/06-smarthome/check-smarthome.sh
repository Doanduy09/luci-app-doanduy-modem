#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SH_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.smarthome"
CAT_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/catalog.lua"

! grep -qE 'flock[[:space:]]+-x[[:space:]]+-w' "$SH_RPCD"
grep -q 'flock -x -n' "$SH_RPCD"
grep -q 'if cat_filter == "" then cat_filter = "all" end' "$CAT_LUA"

echo "SmartHome passed BusyBox flock and empty-category catalog search tests."
