#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SH_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.smarthome"
CAT_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/catalog.lua"

! grep -qE 'flock[[:space:]]+-x[[:space:]]+-w' "$SH_RPCD"
grep -q 'flock -x -n' "$SH_RPCD"
grep -q 'if cat_filter == "" then cat_filter = "all" end' "$CAT_LUA"

NET_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/net_json.lua"
ST_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/store.lua"
DI_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/discovery.lua"

grep -q 'resolve_hub_http' "$NET_LUA"
grep -q 'mesh_lan_hosts.json' "$ST_LUA"
grep -q 'is_voice_speaker_host' "$DI_LUA"
grep -q 'via_node' "$DI_LUA"
grep -q 'parsed.ip' "$NET_LUA"

if command -v luac5.1 >/dev/null 2>&1; then
  luac5.1 -p "$NET_LUA" "$ST_LUA" "$DI_LUA"
fi

echo "SmartHome passed BusyBox flock, catalog, cross-mesh host aggregation, and Voice Hub checks."
