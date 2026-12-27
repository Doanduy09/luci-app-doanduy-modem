#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SH_RPCD="$ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.smarthome"
CAT_LUA="$ROOT/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/catalog.lua"

{ _ng_rc=0; grep -qE 'flock[[:space:]]+-x[[:space:]]+-w' "$SH_RPCD" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-smarthome.sh:7)" >&2; exit 1; }; }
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

-- 5. Default registry must NOT contain hardcoded personal IP 192.168.1.130 or Tuya ID a3fc144d9c06ae63b5bqj0
local def_reg = store.build_default_registry({}, {})
assert(def_reg.controllers[1].ip == "", "default controller ip must be empty, got: " .. tostring(def_reg.controllers[1].ip))
assert(def_reg.controllers[1].device_id == "", "default controller device_id must be empty, got: " .. tostring(def_reg.controllers[1].device_id))

-- 6. heal_device_ip heals dev.ip and http://<old_ip> URLs by MAC in status_payload, load_registry, & drivers.control_device
local dev_plug = {
  id = "plug_dhcp_1",
  name = "Tasmota Plug",
  driver = "tasmota",
  type = "plug",
  ip = "192.168.1.50",
  mac = "AA:BB:CC:11:22:33",
  on_url = "http://192.168.1.50/cm?cmnd=Power%20On",
  off_url = "http://192.168.1.50:8080/cm?cmnd=Power%20Off",
  web_url = "http://192.168.1.50",
  actions = {
    { id = "act1", label = "Web", kind = "open_url", ip = "192.168.1.50", url = "http://192.168.1.50/ui" }
  }
}
reg.devices[#reg.devices + 1] = dev_plug
assert(store.save_registry(reg))
local moved_hosts = {
  ["192.168.1.88"] = { ip = "192.168.1.88", mac = "aa:bb:cc:11:22:33", name = "tasmota", online = true }
}
local st_pay = store.status_payload(reg, {}, moved_hosts, nil)
assert(st_pay.ok == true, "status_payload failed")
local found_pub = nil
for _, pd in ipairs(st_pay.devices or {}) do
  if pd.id == "plug_dhcp_1" then found_pub = pd; break end
end
assert(found_pub and found_pub.ip == "192.168.1.88", "expected healed IP 192.168.1.88 in status_payload")
assert(found_pub.on_url == "http://192.168.1.88/cm?cmnd=Power%20On", "expected healed on_url, got: " .. tostring(found_pub.on_url))
assert(found_pub.off_url == "http://192.168.1.88:8080/cm?cmnd=Power%20Off", "expected healed off_url, got: " .. tostring(found_pub.off_url))
assert(found_pub.web_url == "http://192.168.1.88", "expected healed web_url")
assert(found_pub.actions[1].url == "http://192.168.1.88/ui", "expected healed action url")

-- Verify control_device dry_run also invokes heal_device_ip when MAC moves again (.88 -> .99)
local moved_hosts_2 = {
  ["192.168.1.99"] = { ip = "192.168.1.99", mac = "aa:bb:cc:11:22:33", name = "tasmota", online = true }
}
local ctl_dry = drivers.control_device({ id = "plug_dhcp_1", op = "on", dry_run = true }, reg, moved_hosts_2, {})
assert(ctl_dry.ok == true and dev_plug.ip == "192.168.1.99", "control_device must heal target IP to 192.168.1.99")
assert(dev_plug.on_url == "http://192.168.1.99/cm?cmnd=Power%20On", "control_device must heal target on_url")
LUA_TEST

  # 7. Verify net_json.lua get_router_lan_ips() blocks non-br-lan router-owned IPv4s incl. /32 point-to-point peer IPs, and works cleanly WITHOUT nixio (Debian/Ubuntu CI)
  DOANDUY_SMARTHOME_DEVICES_FILE="$TMP_SH/no_nx_devices.json" \
  DOANDUY_SMARTHOME_KEYS_FILE="$TMP_SH/no_nx_keys.json" \
  DOANDUY_SMARTHOME_S06_FILE="$TMP_SH/no_nx_s06.json" \
  DOANDUY_IP_ADDR_CMD="printf '2: br-lan    inet 192.168.1.1/24 scope global br-lan\n6: wwan0    inet 10.77.0.1/24 scope global wwan0\n7: r1_tun    inet 172.31.252.1/30 scope global r1_tun\n8: dd_dw_1    inet 10.77.0.2 peer 10.77.0.1/32 scope global dd_dw_1\n' #" \
  "$LUA_BIN" - "$ROOT/luci-app-doanduy-modem/root/usr/lib/lua" "$TMP_SH" << 'LUA_NET_TEST'
package.path = arg[1] .. "/?.lua;" .. arg[1] .. "/?/init.lua;" .. (package.path or "")
package.loaded["nixio"] = nil
package.loaded["nixio.fs"] = nil
package.preload["nixio"] = function() error("simulated Debian CI without nixio") end
package.preload["nixio.fs"] = function() error("simulated Debian CI without nixio.fs") end
for i = #package.loaders, 1, -1 do
  local orig = package.loaders[i]
  package.loaders[i] = function(mod)
    if mod == "nixio" or mod == "nixio.fs" then return "\n\tno nixio in CI test" end
    return orig(mod)
  end
end
local net = require("doanduy.smarthome.net_json")
local store = require("doanduy.smarthome.store")
local drivers = require("doanduy.smarthome.drivers")
assert(net.is_private_lan_ip("10.77.0.1", false) == false, "router wwan0 IP 10.77.0.1 must be blocked by SSRF guard")
assert(net.is_private_lan_ip("10.77.0.2", false) == false, "router /32 peer IP 10.77.0.2 must be blocked by SSRF guard")
assert(net.is_private_lan_ip("172.31.252.1", false) == false, "router r1_tun IP 172.31.252.1 must be blocked by SSRF guard")
assert(net.is_private_lan_ip("192.168.1.88", false) == true, "normal LAN device IP 192.168.1.88 must remain allowed")

-- Verify write_atomic + add_device(http_relay) + heal_device_ip(dev.ip == "", rtsps://...@ip$) all succeed without nixio
local reg = store.load_registry({}, {}, false)
local add_res = drivers.add_device({
  driver = "http_relay",
  name = "Relay Cửa Cuốn",
  mac = "AA:BB:CC:44:55:66",
  on_url = "http://192.168.1.60/relay/0?turn=on",
  off_url = "http://192.168.1.60/relay/0?turn=off",
}, reg)
assert(add_res and add_res.ok == true, "http_relay add_device failed without nixio")
local added = reg.devices[#reg.devices]
assert(added.ip == "192.168.1.60" and added.mac == "aa:bb:cc:44:55:66", "http_relay must persist extracted ip & mac")

-- Simulate legacy http_relay + rtsps camera with dev.ip == "" and DHCP move (.60 -> .75)
added.ip = ""
added.rtsp_url = "rtsps://cam:sec%ret@192.168.1.60"
local healed = store.heal_device_ip(added, {
  ["192.168.1.75"] = { ip = "192.168.1.75", mac = "aa:bb:cc:44:55:66", online = true }
})
assert(healed == true and added.ip == "192.168.1.75", "legacy http_relay with empty dev.ip must heal from URL host")
assert(added.on_url == "http://192.168.1.75/relay/0?turn=on", "on_url must heal to .75")
assert(added.rtsp_url == "rtsps://cam:sec%ret@192.168.1.75", "end-of-string rtsps://user:pass@old_ip must heal cleanly")
LUA_NET_TEST
fi

{ _ng_rc=0; grep -q '192\.168\.1\.130' "$ST_LUA" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-smarthome.sh:211)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q 'a3fc144d9c06ae63b5bqj0' "$ST_LUA" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-smarthome.sh:212)" >&2; exit 1; }; }
grep -q '!pane.isConnected' "$SH_JS"
grep -q 'clearInterval(pollTimer)' "$SH_JS"

# r235 Table C: tuya_v35.status & private RFC1980 LAN host discovery
grep -q 'tuya_v35.status' luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/drivers.lua
if grep -q 'tuya_v35.get_dps' luci-app-doanduy-modem/root/usr/lib/lua/doanduy/smarthome/drivers.lua; then echo "r235 FAIL: stale tuya_v35.get_dps remains" >&2; exit 1; fi
grep -q 'is_private_lan_ip_local' "$ST_LUA"
grep -q 'is_lan_dev' "$ST_LUA"

echo "SmartHome passed BusyBox flock, catalog, cross-mesh host aggregation, Voice Hub, malformed-registry guard, controller ref, MAC IP healing, non-br-lan SSRF guard, and pollTimer cleanup checks."
