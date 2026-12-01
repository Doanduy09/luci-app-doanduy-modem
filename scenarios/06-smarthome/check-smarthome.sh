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

SH_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/smarthome.js"
SHM_JS="$ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/smarthome_modal.js"

grep -q 'brctl showmacs br-lan' "$ST_LUA"
grep -q 'runDashboardAutoScan' "$SH_JS"
grep -q 'presetItem' "$SHM_JS"
TUYA_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/tuya_v35_local.lua"
DRV_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/drivers.lua"

grep -q 'math.floor' "$NET_LUA"
grep -q 'decrypt_udp_6667' "$TUYA_LUA"
grep -q 'pack_v34' "$TUYA_LUA"
grep -q 'tuya_version' "$DRV_LUA"

if command -v node >/dev/null 2>&1; then
  node -c "$SH_JS" "$SHM_JS"
fi
if command -v luac5.1 >/dev/null 2>&1; then
  luac5.1 -p "$NET_LUA" "$ST_LUA" "$DI_LUA" "$DRV_LUA" "$TUYA_LUA"
fi

echo "SmartHome passed BusyBox flock, catalog, cross-mesh host aggregation, and Voice Hub checks."
