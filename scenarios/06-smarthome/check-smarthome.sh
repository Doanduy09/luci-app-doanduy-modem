#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SH_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.smarthome"
CAT_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/catalog.lua"

! grep -qE 'flock[[:space:]]+-x[[:space:]]+-w' "$SH_RPCD"
grep -qE 'flock (%s|-x) -n' "$SH_RPCD"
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

# Behavior checks under lua5.1 / lua: malformed registry refusal + controller_in_use + key cleanup
LUA_BIN=""
if command -v lua5.1 >/dev/null 2>&1; then LUA_BIN="lua5.1"
elif command -v lua >/dev/null 2>&1; then LUA_BIN="lua"
fi
if [ -n "$LUA_BIN" ]; then
  TMP_SH="/tmp/s06_smarthome_test_$$"
  trap 'rm -rf "$TMP_SH"' EXIT INT TERM
  mkdir -p "$TMP_SH"
  printf '{CORRUPT_SMARTHOME_REGISTRY' > "$TMP_SH/devices.json"
  DOANDUY_SMARTHOME_DEVICES_FILE="$TMP_SH/devices.json" \
  DOANDUY_SMARTHOME_KEYS_FILE="$TMP_SH/keys.json" \
  DOANDUY_SMARTHOME_S06_FILE="$TMP_SH/s06.json" \
  "$LUA_BIN" - "$ROOT/luci-app-doanduy-modem/root/usr/lib/lua" "$TMP_SH" << 'LUA_TEST'
package.path = arg[1] .. "/?.lua;" .. arg[1] .. "/?/init.lua;" .. (package.path or "")
local tmp = arg[2]
if not pcall(require, "nixio") then
  package.preload["nixio"] = function()
    return {
      gettimeofday = function() return os.time(), 0 end,
      open_flags = function() return 0 end,
      open = function(path)
        if not path or path == "" then return nil end
        local q = "'" .. tostring(path):gsub("'", "'\\''") .. "'"
        return {
          sync = function()
            local rc = os.execute("python3 -c \"import os,sys; fd=os.open(sys.argv[1], os.O_RDONLY); os.fsync(fd); os.close(fd)\" " .. q .. " >/dev/null 2>&1 || sync >/dev/null 2>&1")
            return (rc == 0 or rc == true)
          end,
          close = function() end,
        }
      end,
      poll_flags = function() return 0 end,
      poll = function() return 0 end,
      socket = function() return nil end,
    }
  end
end
local store = require("doanduy.smarthome.store")
local drivers = require("doanduy.smarthome.drivers")
local cfg = store.load_s06_cfg()

-- 1. Malformed existing registry MUST NOT be overwritten and MUST return structured error
local reg_bad, err_bad = store.load_registry(cfg, {}, false)
assert(reg_bad._corrupt == true and err_bad == "registry_corrupt", "expected registry_corrupt on malformed JSON")
local f = assert(io.open(tmp .. "/devices.json", "r"))
local raw = f:read("*a"); f:close()
assert(raw == "{CORRUPT_SMARTHOME_REGISTRY", "malformed registry bytes were overwritten!")
local mut_res = drivers.remove_controller({ id = "s06_extra" }, reg_bad)
assert(mut_res.ok == false and mut_res.code == "registry_corrupt", "mutation must fail on corrupt registry")

-- 2. Absent file (ENOENT) seeds defaults cleanly
os.remove(tmp .. "/devices.json")
local reg, err = store.load_registry(cfg, {}, false)
assert(err == nil and not reg._corrupt, "expected clean seed on ENOENT")
reg.controllers[#reg.controllers + 1] = { id = "s06_room2", kind = "tuya_ir", name = "S06 Room 2", ip = "192.168.1.131" }
assert(store.set_entity_key("s06_room2", "0123456789abcdef"))
reg.devices[#reg.devices + 1] = { id = "ir_tv_2", driver = "tuya_ir_remote", type = "tv", controller_id = "s06_room2", name = "TV Room 2" }
assert(store.save_registry(reg))

-- 3. remove_controller refuses while device references s06_room2, and keeps key
local r_ref = drivers.remove_controller({ id = "s06_room2" }, reg)
assert(r_ref.ok == false and r_ref.code == "controller_in_use", "expected controller_in_use refusal")
assert(store.load_key_vault()["s06_room2"] == "0123456789abcdef", "key must stay while controller in use")

-- 4. After removing referencing device, remove_controller succeeds AND clears key
local r_del_dev = drivers.remove_device({ id = "ir_tv_2" }, reg)
assert(r_del_dev.ok == true, "remove_device failed")
local r_del_c = drivers.remove_controller({ id = "s06_room2" }, reg)
assert(r_del_c.ok == true, "remove_controller should succeed once unreferenced")
assert(store.load_key_vault()["s06_room2"] == nil, "controller key must be cleared after removal")
LUA_TEST
fi

echo "SmartHome passed BusyBox flock, catalog, cross-mesh host aggregation, Voice Hub, malformed-registry guard, and controller ref checks."
