-- [VERIFIED-GOLDEN: smarthome-mod-drivers-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
-- Scenario 06 (SmartHome) — Module 5/5: Multi-Protocol Execution Drivers (12 Protocols + Unlimited Actions)
local net = require("doanduy.smarthome.net_json")
local store = require("doanduy.smarthome.store")
local catalog = require("doanduy.smarthome.catalog")
local discovery = require("doanduy.smarthome.discovery")

local cjson = net.cjson
local write_atomic = net.write_atomic
local trim = net.trim
local url_encode = net.url_encode
local now_ms = net.now_ms
local http_fetch_raw = net.http_fetch_raw
local http_get_json = net.http_get_json
local http_request_lan = net.http_request_lan
local is_private_lan_ip = net.is_private_lan_ip
local is_lan_http_url = net.is_lan_http_url
local tcp_probe_batch = net.tcp_probe_batch
local tcp_send_recv = net.tcp_send_recv
local udp_send_once = net.udp_send_once

local S06_CFG_FILE = store.S06_CFG_FILE
local HUB_HTTP = store.HUB_HTTP
local load_s06_cfg = store.load_s06_cfg
local load_key_vault = store.load_key_vault
local load_key_vault_strict = store.load_key_vault_strict
local save_key_vault = store.save_key_vault
local set_entity_key = store.set_entity_key
local get_entity_key = store.get_entity_key
local save_registry = store.save_registry
local commit_registry_and_keys = store.commit_registry_and_keys
local find_controller = store.find_controller
local heal_controller_ip = store.heal_controller_ip
local heal_device_ip = store.heal_device_ip
local read_lan_tvs = store.read_lan_tvs
local build_public_controllers = store.build_public_controllers
local sanitize_public_device = store.sanitize_public_device
local sanitize_public_devices = store.sanitize_public_devices
local classify_sanitize_url = store.classify_sanitize_url
local mark_state_uncertain = store.mark_state_uncertain
local clear_state_uncertain = store.clear_state_uncertain
local is_state_uncertain = store.is_state_uncertain
local read_uncertain_meta = store.read_uncertain_meta

local function sanitize_reg_resp(t)
  if type(t) ~= "table" then return t end
  if type(t.device) == "table" then t.device = sanitize_public_device(t.device) end
  if type(t.devices) == "table" then t.devices = sanitize_public_devices(t.devices) end
  return t
end

local BUILTIN_BY_ID = catalog.BUILTIN_BY_ID
local fetch_irdb_csv_buttons = catalog.fetch_irdb_csv_buttons
local infer_irdb_category = catalog.infer_irdb_category

local decode_json_param = discovery.decode_json_param
local sanitize_category = discovery.sanitize_category
local sanitize_action_item = discovery.sanitize_action_item
local sanitize_actions = discovery.sanitize_actions
local build_default_actions_for_category = discovery.build_default_actions_for_category

local ok_tuya, tuya_v35 = pcall(require, "tuya_v35_local")
local ok_ac, ac_ir = pcall(require, "ac_ir_protocols")

local function guard_corrupt_reg(reg)
  if type(reg) ~= "table" or reg._corrupt then
    return {
      ok = false,
      code = (type(reg) == "table" and reg._error) or "registry_corrupt",
      registry_corrupt = true,
      message = (type(reg) == "table" and reg._message) or "Tệp cấu hình SmartHome bị lỗi định dạng hoặc không đọc được — từ chối ghi đè!",
    }
  end
  return nil
end

local function save_hub_config(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = t end
  ;(function()
    local ip = trim(params.ip)
    local mac = trim(params.mac):lower()
    local did = trim(params.device_id)
    local lk = trim(params.local_key)
    local ct = tonumber(params.control_type)
    local patch = {}
    if ip:match("^%d+%.%d+%.%d+%.%d+$") then patch.ip = ip end
    if mac:match("^[%x:]+$") then patch.mac = mac end
    if did ~= "" then patch.device_id = did end
    if lk ~= "" then
      if #lk ~= 16 then out_json({ ok = false, message = "Local Key Tuya phải đủ đúng 16 ký tự" }); return end
      patch.local_key = lk
    end
    if ct and (ct == 1 or ct == 2) then patch.control_type = ct end

    local next_kv, prev_kv = nil, nil
    if lk ~= "" then
      local kv, kerr = load_key_vault_strict(false)
      if not kv then
        out_json({ ok = false, code = kerr or "key_vault_corrupt", message = "Kho khóa SmartHome bị lỗi (" .. tostring(kerr) .. ") — từ chối lưu cấu hình Hub!" })
        return
      end
      prev_kv = kv
      next_kv = {}
      for k, v in pairs(kv) do next_kv[k] = v end
      next_kv["s06_default"] = lk
    end

    local next_s06, s06_err = load_s06_cfg()
    if not next_s06 then
      out_json({ ok = false, code = s06_err or "s06_cfg_corrupt", message = "Tệp cấu hình S06 Pro bị lỗi hoặc không đọc được (" .. tostring(s06_err) .. ") — từ chối ghi đè để bảo toàn dữ liệu gốc!" })
      return
    end
    for k, v in pairs(patch) do next_s06[k] = v end

    local c0 = find_controller(reg, "s06_default")
    local orig_c0 = nil
    if c0 then
      orig_c0 = { ip = c0.ip, mac = c0.mac, device_id = c0.device_id, control_type = c0.control_type }
      if patch.ip then c0.ip = patch.ip end
      if patch.mac then c0.mac = patch.mac end
      if patch.device_id then c0.device_id = patch.device_id end
      if patch.control_type then c0.control_type = patch.control_type end
    end

    local ok_save, err_save = commit_registry_and_keys(reg, next_kv, prev_kv, next_s06)
    if not ok_save then
      if c0 and orig_c0 then
        c0.ip = orig_c0.ip; c0.mac = orig_c0.mac; c0.device_id = orig_c0.device_id; c0.control_type = orig_c0.control_type
      end
      out_json({ ok = false, code = err_save or "save_failed", message = "Không thể lưu đồng bộ cấu hình S06 Pro (" .. tostring(err_save) .. ")!" })
      return
    end
    if patch.ac_brand then
      http_get_json(HUB_HTTP .. "/s06/brand?brand=" .. url_encode(patch.ac_brand), 2)
    end
    out_json({ ok = true, message = "Đã lưu cấu hình S06 Pro (chmod 600)" })

  end)()
  return _res
end

local function save_controller(params, reg, lan_hosts)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = t end
  ;(function()
    local cid = trim(params.id)
    local kind = trim(params.kind)
    if kind == "" then kind = "tuya_ir" end
    local name = trim(params.name)
    local room = trim(params.room)
    local ip = trim(params.ip)
    local mac = trim(params.mac):lower()
    local did = trim(params.device_id)
    local lk = trim(params.local_key)
    local ct = tonumber(params.control_type) or 1
    if lk ~= "" and #lk ~= 16 then
      out_json({ ok = false, message = "Local Key Tuya phải đủ đúng 16 ký tự" })
      return
    end
    if cid == "" then
      cid = ((kind == "esp32_voice") and "esp32_" or "s06_") .. tostring(os.time()) .. "_" .. tostring(#(reg.controllers or {}) + 1)
    end
    local existing = nil
    local orig_existing = nil
    local appended = false
    for _, c in ipairs(reg.controllers or {}) do if c.id == cid then existing = c; break end end
    if existing then
      orig_existing = {
        name = existing.name, room = existing.room, ip = existing.ip,
        mac = existing.mac, device_id = existing.device_id, control_type = existing.control_type,
      }
      if name ~= "" then existing.name = name end
      if room ~= "" then existing.room = room end
      if ip:match("^%d+%.%d+%.%d+%.%d+$") then existing.ip = ip end
      if mac ~= "" then existing.mac = mac end
      if did ~= "" then existing.device_id = did end
      existing.control_type = ct
    else
      if not ip:match("^%d+%.%d+%.%d+%.%d+$") then
        out_json({ ok = false, message = "Cần nhập địa chỉ IP LAN hợp lệ" })
        return
      end
      reg.controllers[#reg.controllers + 1] = {
        id = cid,
        kind = kind,
        name = (name ~= "") and name or ((kind == "esp32_voice") and "Mạch Giọng Nói ESP32" or "Cục Hồng Ngoại S06"),
        room = (room ~= "") and room or "Phòng khách",
        ip = ip,
        mac = mac,
        device_id = did,
        control_type = ct,
      }
      appended = true
    end
    local function revert_mem()
      if existing and orig_existing then
        existing.name = orig_existing.name
        existing.room = orig_existing.room
        existing.ip = orig_existing.ip
        existing.mac = orig_existing.mac
        existing.device_id = orig_existing.device_id
        existing.control_type = orig_existing.control_type
      elseif appended then
        table.remove(reg.controllers)
      end
    end
    local next_kv, prev_kv = nil, nil
    if lk ~= "" then
      local kv, kerr = load_key_vault_strict(false)
      if not kv then
        revert_mem()
        out_json({ ok = false, code = kerr or "key_vault_corrupt", message = "Kho khóa SmartHome bị lỗi hoặc không đọc được — từ chối ghi đè!" })
        return
      end
      prev_kv = kv
      next_kv = {}
      for k, v in pairs(kv) do next_kv[k] = v end
      next_kv[cid] = lk
    end
    local next_s06 = nil
    if cid == "s06_default" then
      local s06_cur, s06_err = load_s06_cfg()
      if not s06_cur then
        revert_mem()
        out_json({ ok = false, code = s06_err or "s06_cfg_corrupt", message = "Tệp cấu hình S06 Pro bị lỗi hoặc không đọc được (" .. tostring(s06_err) .. ") — từ chối ghi đè để bảo toàn dữ liệu gốc!" })
        return
      end
      next_s06 = s06_cur
      if ip:match("^%d+%.%d+%.%d+%.%d+$") then next_s06.ip = ip end
      if mac ~= "" then next_s06.mac = mac end
      if did ~= "" then next_s06.device_id = did end
      if lk ~= "" then next_s06.local_key = lk end
      next_s06.control_type = ct
    end
    local cok, cerr2
    if next_kv ~= nil or next_s06 ~= nil then
      cok, cerr2 = commit_registry_and_keys(reg, next_kv, prev_kv, next_s06)
    else
      cok, cerr2 = save_registry(reg)
    end
    if not cok then
      revert_mem()
      out_json({ ok = false, code = cerr2 or "commit_failed", message = "Lỗi lưu đồng bộ bộ điều khiển (" .. tostring(cerr2) .. ")!" })
      return
    end
    local ctrls = build_public_controllers(reg, load_s06_cfg() or {}, lan_hosts, false)
    out_json({ ok = true, message = "Đã lưu bộ điều khiển!", controllers = ctrls })

  end)()
  return _res
end

local function remove_controller(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = t end
  ;(function()
    local cid = trim(params.id)
    if cid == "s06_default" then
      out_json({ ok = false, message = "Không thể xóa cục S06 Pro mặc định" })
      return
    end
    -- Validate BOTH registry store AND key vault BEFORE mutating
    local kv, kerr = load_key_vault_strict()
    if not kv then
      out_json({
        ok = false,
        code = kerr or "key_vault_corrupt",
        key_vault_corrupt = true,
        message = "Kho khóa SmartHome bị lỗi định dạng hoặc không đọc được — từ chối xóa bộ điều khiển để tránh mất đồng bộ!",
      })
      return
    end
    -- Refuse removal while any device still references this controller ID
    local ref_ids, ref_names = {}, {}
    for _, d in ipairs(reg.devices or {}) do
      if trim(d.controller_id) == cid then
        ref_ids[#ref_ids + 1] = d.id or ""
        ref_names[#ref_names + 1] = (d.name and d.name ~= "") and d.name or (d.id or "device")
      end
    end
    if #ref_ids > 0 then
      out_json({
        ok = false,
        code = "controller_in_use",
        referenced_by = ref_ids,
        message = "Không thể xóa bộ điều khiển đang được " .. tostring(#ref_ids) .. " thiết bị sử dụng (" .. table.concat(ref_names, ", ") .. ")!",
      })
      return
    end
    local kept, removed = {}, false
    for _, c in ipairs(reg.controllers or {}) do
      if c.id == cid then removed = true else kept[#kept + 1] = c end
    end
    if not removed then
      out_json({ ok = false, message = "Không tìm thấy" })
      return
    end
    local prev_kv, next_kv = {}, {}
    for k, v in pairs(kv) do
      prev_kv[k] = v
      if k ~= cid then next_kv[k] = v end
    end
    local next_reg = { version = 2, controllers = kept, devices = reg.devices or {} }
    local cok, cerr2 = commit_registry_and_keys(next_reg, next_kv, prev_kv)
    if not cok then
      out_json({
        ok = false,
        code = cerr2 or "commit_failed",
        message = "Lỗi lưu đồng bộ khi xóa bộ điều khiển & khóa bảo mật — đã giữ nguyên dữ liệu cũ!",
      })
      return
    end
    reg.controllers = kept
    out_json({ ok = true, message = "Đã xóa bộ điều khiển & dọn khóa bảo mật" })

  end)()
  return _res
end

local sync_speakers_async

local function add_device(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local drv = trim(params.driver)
    local cid = trim(params.catalog_id)
    local ipath = trim(params.irdb_path)
    local ctrl_id = trim(params.controller_id)
    if ctrl_id == "" then ctrl_id = "s06_default" end
    local custom_name = trim(params.name)
    local room = trim(params.room)
    if room == "" then room = "Phòng khách" end
    local cat_slug = sanitize_category(params.category)
    local cat_label = trim(params.category_label):sub(1, 48)
    local raw_acts = decode_json_param(params.actions) or decode_json_param(params.actions_json)
    local clean_acts = sanitize_actions(raw_acts)
    local raw_caps = decode_json_param(params.capabilities) or decode_json_param(params.capabilities_json)
    local clean_caps = {}
    if type(raw_caps) == "table" then
      for _, c in ipairs(raw_caps) do
        local cs = trim(c):gsub("[^a-zA-Z0-9_%-]", "")
        if cs ~= "" then clean_caps[#clean_caps + 1] = cs end
      end
    end
    local raw_meta = decode_json_param(params.meta) or decode_json_param(params.meta_json) or {}
    local p_port = tonumber(params.port)
    if p_port and (p_port < 1 or p_port > 65535) then p_port = nil end
    local new_dev
    local pending_tuya_key = nil

    if drv == "tuya_switch" then
      local ip = trim(params.ip)
      local did = trim(params.device_id)
      local lk = trim(params.local_key)
      local dp = trim(params.dp)
      if dp == "" then dp = "1" end
      local cat = (params.category and trim(params.category) ~= "") and cat_slug or "light"
      if not is_private_lan_ip(ip, false) or did == "" or #lk ~= 16 then
        out_json({ ok = false, message = "Thiết bị Tuya Wi-Fi cần IP LAN hợp lệ, Device ID và Local Key đúng 16 ký tự!" })
        return
      end
      local uid = "tsw_" .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      pending_tuya_key = { id = uid, key = lk }
      new_dev = {
        id = uid, driver = "tuya_switch", type = "switch",
        name = (custom_name ~= "") and custom_name or ("Công tắc Tuya (" .. ip .. ")"),
        room = room, category = cat, category_label = (cat_label ~= "" and cat_label or nil),
        brand = "Tuya Wi-Fi",
        ip = ip, mac = trim(params.mac):lower(), device_id = did, dp = dp,
        tuya_version = (trim(raw_meta.tuya_version) ~= "" and trim(raw_meta.tuya_version) or nil),
        has_key = true, state = { on = false }, buttons = {}, actions = clean_acts,
      }
    elseif drv == "http_relay" then
      local on_url = trim(params.on_url)
      local off_url = trim(params.off_url)
      local cat = (params.category and trim(params.category) ~= "") and cat_slug or "light"
      if not is_lan_http_url(on_url) or (off_url ~= "" and not is_lan_http_url(off_url)) then
        out_json({ ok = false, message = "URL Relay chỉ chấp nhận địa chỉ mạng LAN nội bộ (http://192.168.x.x/... hoặc 10.x/172.16.x)" })
        return
      end
      if off_url ~= "" and trim(off_url) == trim(on_url) then
        out_json({ ok = false, message = "Off URL phải khác On URL để tránh gửi nhầm lệnh BẬT khi TẮT!" })
        return
      end
      local rel_ip = trim(params.ip)
      if rel_ip == "" or not is_private_lan_ip(rel_ip, false) then
        rel_ip = on_url:match("^https?://[^/@%?#]*@(%d+%.%d+%.%d+%.%d+)[:/%?#]")
          or on_url:match("^https?://[^/@%?#]*@(%d+%.%d+%.%d+%.%d+)$")
          or on_url:match("^https?://(%d+%.%d+%.%d+%.%d+)[:/%?#]")
          or on_url:match("^https?://(%d+%.%d+%.%d+%.%d+)$")
          or ""
      end
      local rel_mac = trim(params.mac):lower()
      if rel_mac == "" and rel_ip ~= "" and type(store.read_lan_hosts) == "function" then
        local lh = store.read_lan_hosts()
        if type(lh) == "table" and type(lh[rel_ip]) == "table" then
          rel_mac = trim(lh[rel_ip].mac or ""):lower()
        end
      end
      local uid = "hrel_" .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      new_dev = {
        id = uid, driver = "http_relay", type = "switch",
        name = (custom_name ~= "") and custom_name or "Công tắc HTTP Relay LAN",
        room = room, category = cat, category_label = (cat_label ~= "" and cat_label or nil),
        brand = "HTTP / Tasmota / ESP32",
        ip = rel_ip, mac = rel_mac,
        on_url = on_url, off_url = (off_url ~= "") and off_url or nil,
        state = { on = false }, buttons = {}, actions = clean_acts,
      }
    elseif drv == "tasmota" or drv == "shelly" or drv == "wled" or drv == "yeelight" or drv == "sonoff_diy" then
      local ip = trim(params.ip)
      if not is_private_lan_ip(ip, false) then
        out_json({ ok = false, message = "Cần nhập địa chỉ IP LAN hợp lệ (192.168.x.x / 10.x / 172.16-31.x)" })
        return
      end
      local default_ports = { tasmota = 80, shelly = 80, wled = 80, sonoff_diy = 8081, yeelight = 55443 }
      local use_port = (p_port and p_port > 0) and math.floor(p_port) or default_ports[drv]
      local cat = (params.category and trim(params.category) ~= "") and cat_slug or ((drv == "wled" or drv == "yeelight") and "light" or "plug")
      local def_caps = (#clean_caps > 0) and clean_caps or (((drv == "wled" or drv == "yeelight") and { "power", "brightness" }) or { "power" })
      local brand_map = { tasmota = "Tasmota Wi-Fi", shelly = "Shelly LAN", wled = "WLED", yeelight = "Yeelight", sonoff_diy = "Sonoff DIY" }
      local uid = drv .. "_" .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      new_dev = {
        id = uid, driver = drv, type = "switch",
        name = (custom_name ~= "") and custom_name or (brand_map[drv] .. " (" .. ip .. ")"),
        room = room, category = cat, category_label = (cat_label ~= "" and cat_label or nil),
        brand = brand_map[drv],
        ip = ip, mac = trim(params.mac):lower(), port = use_port,
        shelly_gen = (drv == "shelly") and (tonumber(params.shelly_gen) or tonumber(raw_meta.shelly_gen) or 1) or nil,
        channels = tonumber(params.channels) or tonumber(raw_meta.channels) or 1,
        web_url = is_lan_http_url(trim(params.web_url)) and trim(params.web_url) or (is_lan_http_url(trim(raw_meta.web_url)) and trim(raw_meta.web_url) or nil),
        capabilities = def_caps,
        state = { on = false, brightness = 100 },
        buttons = {},
        actions = clean_acts,
      }
    elseif drv == "camera_lan" or drv == "smart_actions" then
      local ip = trim(params.ip)
      if ip ~= "" and not is_private_lan_ip(ip, false) then
        out_json({ ok = false, message = "IP LAN thiết bị không hợp lệ (đã chặn localhost/IP công cộng/Router)" })
        return
      end
      if ip == "" and #clean_acts == 0 then
        out_json({ ok = false, message = "Cần nhập IP LAN hoặc ít nhất 1 nút lệnh LAN hợp lệ" })
        return
      end
      local cat = (params.category and trim(params.category) ~= "") and cat_slug or ((drv == "camera_lan") and "camera" or "custom")
      if #clean_acts == 0 and ip ~= "" then
        clean_acts = build_default_actions_for_category(cat, ip, p_port or 80)
      end
      local web_u = trim(params.web_url)
      if web_u == "" and type(raw_meta.web_url) == "string" then web_u = trim(raw_meta.web_url) end
      if web_u ~= "" and not is_lan_http_url(web_u) then web_u = "" end
      if web_u == "" and ip ~= "" then web_u = "http://" .. ip .. ((p_port and p_port ~= 80) and (":" .. tostring(p_port)) or "") .. "/" end
      local rtsp_u = trim(params.rtsp_url)
      if rtsp_u == "" and type(raw_meta.rtsp_url) == "string" then rtsp_u = trim(raw_meta.rtsp_url) end
      if rtsp_u == "" and drv == "camera_lan" and ip ~= "" then rtsp_u = "rtsp://" .. ip .. ":554/" end
      local uid = ((drv == "camera_lan") and "cam_" or "smart_") .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      new_dev = {
        id = uid, driver = drv, type = drv,
        name = (custom_name ~= "") and custom_name or ((drv == "camera_lan") and ("Camera IP (" .. ip .. ")") or ("Thiết bị (" .. (ip ~= "" and ip or "LAN") .. ")")),
        room = room, category = cat, category_label = (cat_label ~= "" and cat_label or nil),
        brand = (drv == "camera_lan") and "Camera IP LAN" or "Thiết Bị Thông Minh LAN",
        ip = ip, mac = trim(params.mac):lower(), port = p_port,
        web_url = (web_u ~= "") and web_u or nil,
        rtsp_url = (rtsp_u ~= "") and rtsp_u or nil,
        capabilities = (#clean_caps > 0) and clean_caps or ((drv == "camera_lan") and { "web_ui", "rtsp", "ping", "actions" } or { "actions", "ping" }),
        state = (cat == "security") and { alarm_mode = "disarmed", on = false } or { on = false },
        buttons = {},
        actions = clean_acts,
      }
    elseif drv == "android_tv" then
      local tv_id = trim(params.tv_id)
      local ip = trim(params.ip)
      local tv_found = nil
      for _, t in ipairs(read_lan_tvs()) do
        if (tv_id ~= "" and t.id == tv_id) or (ip ~= "" and t.ip == ip) then tv_found = t; break end
      end
      if not tv_found then
        if not is_private_lan_ip(ip, false) then
          out_json({ ok = false, message = "Không tìm thấy TV LAN id: " .. tv_id })
          return
        end
        tv_found = { id = (tv_id ~= "") and tv_id or ("tv_" .. ip:gsub("%.", "_")), name = (custom_name ~= "") and custom_name or ("Android TV (" .. ip .. ")"), brand = "Android TV", ip = ip }
      end
      local uid = "atv_" .. tv_found.id
      for _, d in ipairs(reg.devices or {}) do
        if d.id == uid then out_json({ ok = false, message = tv_found.name .. " đã có sẵn trong danh sách!" }); return end
      end
      new_dev = {
        id = uid, driver = "android_tv", type = "android_tv",
        name = (custom_name ~= "") and custom_name or tv_found.name,
        room = room, category = "tv", brand = tv_found.brand or "Android TV",
        ip = tv_found.ip, tv_id = tv_found.id, buttons = {}, actions = clean_acts,
      }
    elseif drv == "custom_ir" or cid == "custom_ir" then
      local cat = (params.category and trim(params.category) ~= "") and cat_slug or "custom"
      local did = "cir_" .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      new_dev = {
        id = did, driver = "tuya_ir_remote", type = "ir_remote", controller_id = ctrl_id,
        name = (custom_name ~= "") and custom_name or "Thiết bị IR tự học",
        room = room, category = cat, category_label = (cat_label ~= "" and cat_label or nil),
        brand = "Tự Học IR", source = "custom_ir", buttons = {}, actions = clean_acts,
      }
    elseif cid ~= "" and BUILTIN_BY_ID[cid] then
      local it = BUILTIN_BY_ID[cid]
      local did = cid .. "_" .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      if it.type == "ac" then
        new_dev = {
          id = did, driver = "tuya_ir_ac", type = "ac", controller_id = ctrl_id,
          name = (custom_name ~= "") and custom_name or it.name,
          room = room, category = "ac", brand = it.brand,
          brand_label = ok_ac and ac_ir.get_brand_info(it.brand).label or it.brand,
          source = "builtin",
          state = { power = false, temp = 26, mode = "cool", fan = "auto", swing = false },
          buttons = {},
        }
      else
        local btns = {}
        for _, b in ipairs(it.buttons or {}) do
          btns[#btns + 1] = { id = b.id, label = b.label, proto = b.proto, dev = b.dev, sub = b.sub, fn = b.fn }
        end
        new_dev = {
          id = did, driver = it.driver or "tuya_ir_remote", type = it.type, controller_id = ctrl_id,
          name = (custom_name ~= "") and custom_name or it.name,
          room = room, category = it.category, brand = it.brand,
          source = "builtin", buttons = btns,
        }
      end
    elseif ipath ~= "" then
      local btns, err = fetch_irdb_csv_buttons(ipath)
      if not btns then
        out_json({ ok = false, message = "Không thêm được từ IRDB: " .. tostring(err) })
        return
      end
      local b_brand, b_cat = ipath:match("^([^/]+)/([^/]+)/")
      local did = "irdb_" .. tostring(os.time()) .. "_" .. tostring(#(reg.devices or {}) + 1)
      new_dev = {
        id = did, driver = "tuya_ir_remote", type = "ir_remote", controller_id = ctrl_id,
        name = (custom_name ~= "") and custom_name or ((b_brand or "IR") .. " " .. (b_cat or "Remote"):gsub("_", " ")),
        room = room, category = infer_irdb_category(b_cat),
        brand = b_brand or "IRDB", source = "irdb", irdb_path = ipath, buttons = btns,
      }
    else
      out_json({ ok = false, message = "Thiếu thông tin thiết bị cần thêm" })
      return
    end

    local next_kv, prev_kv = nil, nil
    if pending_tuya_key then
      local kv, kerr = load_key_vault_strict(false)
      if not kv then
        out_json({ ok = false, code = kerr or "key_vault_corrupt", message = "Kho khóa SmartHome bị lỗi (" .. tostring(kerr) .. ") — từ chối thêm thiết bị Tuya để bảo vệ dữ liệu!" })
        return
      end
      prev_kv = kv
      next_kv = {}
      for k, v in pairs(prev_kv) do next_kv[k] = v end
      next_kv[pending_tuya_key.id] = pending_tuya_key.key
    end
    local next_s06 = nil
    if new_dev.type == "ac" and new_dev.source == "builtin" and ctrl_id == "s06_default" then
      local cfg_s06, s06_err = load_s06_cfg()
      if not cfg_s06 then
        out_json({ ok = false, code = s06_err or "s06_cfg_corrupt", message = "Tệp cấu hình điều hòa mặc định S06 bị lỗi hoặc không đọc được (" .. tostring(s06_err) .. ") — từ chối thêm để bảo toàn dữ liệu!" })
        return
      end
      cfg_s06.ac_brand = new_dev.brand
      next_s06 = cfg_s06
    end
    reg.devices = reg.devices or {}
    reg.devices[#reg.devices + 1] = new_dev
    local ok_save, err_save
    if next_kv ~= nil or next_s06 ~= nil then
      ok_save, err_save = commit_registry_and_keys(reg, next_kv, prev_kv, next_s06)
    else
      ok_save, err_save = save_registry(reg)
    end
    if not ok_save then
      table.remove(reg.devices)
      out_json({ ok = false, code = err_save or "save_failed", message = "Không thể lưu thiết bị SmartHome (" .. tostring(err_save) .. ")!" })
      return
    end
    if next_s06 ~= nil then
      http_get_json(HUB_HTTP .. "/s06/brand?brand=" .. url_encode(new_dev.brand), 2)
    end
    sync_speakers_async(reg)
    out_json({ ok = true, message = "Đã thêm: " .. new_dev.name, device = new_dev, devices = reg.devices })

  end)()
  return _res
end

sync_speakers_async = function(reg)
  local seen, targets = {}, {}
  local function queue_ip(raw_ip)
    local ip = trim(raw_ip)
    if #targets < 8 and ip ~= "" and not seen[ip] and is_private_lan_ip(ip, false) then
      seen[ip] = true
      targets[#targets + 1] = ip
    end
  end
  for _, c in ipairs(reg.controllers or {}) do
    if c.kind == "esp32_voice" or c.port == 8995 then queue_ip(c.ip) end
  end
  local cf = io.open("/etc/duytv_r1_music_clients", "r")
  if cf then
    for line in cf:lines() do
      local ip = trim(line)
      if ip:match("^%d+%.%d+%.%d+%.%d+$") then queue_ip(ip) end
    end
    cf:close()
  end
  if #targets > 0 then
    os.execute("( for ip in " .. table.concat(targets, " ") .. "; do wget -q -T 2 -O /dev/null \"http://${ip}:8088/api/smarthome/sync\" >/dev/null 2>&1; done ) </dev/null >/dev/null 2>&1 8>&- 9>&- &")
  end
end

local function update_device(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local did = trim(params.id)
    local target = nil
    for _, d in ipairs(reg.devices or {}) do
      if d.id == did then target = d; break end
    end
    if not target then out_json({ ok = false, message = "Không tìm thấy thiết bị" }); return end

    local new_name = trim(params.name)
    if new_name == "" then out_json({ ok = false, message = "Tên thiết bị không được để trống" }); return end
    target.name = new_name

    if params.room ~= nil then
      local rm = trim(params.room)
      if rm ~= "" then target.room = rm end
    end
    if params.category ~= nil and trim(params.category) ~= "" then
      local cat = sanitize_category(params.category)
      target.category = cat
      if cat == "ac" then target.type = "ac"
      elseif target.driver == "tuya_switch" or target.driver == "http_relay" or target.driver == "tasmota" or target.driver == "shelly" or target.driver == "sonoff_diy" then
        target.type = "switch"
      end
    end
    if params.category_label ~= nil then
      local cl = trim(params.category_label)
      target.category_label = (cl ~= "") and cl or nil
    end
    if params.aliases ~= nil then
      local arr, seen = {}, {}
      for part in tostring(params.aliases):gmatch("[^,;]+") do
        local a = trim(part)
        if a ~= "" and not seen[a:lower()] then
          seen[a:lower()] = true
          arr[#arr + 1] = a
        end
      end
      target.aliases = arr
    end

    local ok_save, err_save = save_registry(reg)
    if not ok_save then
      out_json({ ok = false, code = err_save or "save_failed", message = "Không thể lưu thay đổi thiết bị (" .. tostring(err_save) .. ")!" })
      return
    end
    sync_speakers_async(reg)
    out_json({ ok = true, message = "Đã lưu \"" .. target.name .. "\" & đồng bộ Hub + Loa", device = target, devices = reg.devices })
  end)()
  return _res
end

local function remove_device(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local did = trim(params.id)
    local orig_devices = reg.devices or {}
    local kept, removed_dev = {}, nil
    for _, d in ipairs(orig_devices) do
      if d.id == did then removed_dev = d else kept[#kept + 1] = d end
    end
    if not removed_dev then
      out_json({ ok = false, message = "Không tìm thấy thiết bị", devices = orig_devices })
      return
    end
    reg.devices = kept
    local prev_kv, kerr = load_key_vault_strict(false)
    local ok_save, err_save
    if prev_kv and prev_kv[did] ~= nil then
      local next_kv = {}
      for k, v in pairs(prev_kv) do
        if k ~= did then next_kv[k] = v end
      end
      ok_save, err_save = commit_registry_and_keys(reg, next_kv, prev_kv)
    elseif not prev_kv and (removed_dev.has_key or removed_dev.driver == "tuya_switch") then
      reg.devices = orig_devices
      out_json({ ok = false, code = kerr or "key_vault_corrupt", message = "Kho khóa SmartHome bị lỗi (" .. tostring(kerr) .. ") — từ chối xóa thiết bị Tuya để tránh lệch khóa!" })
      return
    else
      ok_save, err_save = save_registry(reg)
    end
    if not ok_save then
      reg.devices = orig_devices
      out_json({ ok = false, code = err_save or "save_failed", message = "Không thể xóa thiết bị khỏi bộ nhớ (" .. tostring(err_save) .. ")!" })
      return
    end
    sync_speakers_async(reg)
    out_json({ ok = true, message = "Đã xóa thiết bị", devices = kept })

  end)()
  return _res
end

local function save_device_action(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local did = trim(params.id)
    local target = nil
    for _, d in ipairs(reg.devices or {}) do if d.id == did then target = d; break end end
    if not target then out_json({ ok = false, message = "Không tìm thấy thiết bị" }); return end
    local act_tbl = {
      id = trim(params.action_id),
      label = trim(params.label),
      icon = trim(params.icon),
      kind = trim(params.kind),
      url = trim(params.url),
      body = params.body,
      ip = (trim(params.ip) ~= "") and trim(params.ip) or (target.ip or ""),
      port = tonumber(params.port) or 0,
      payload = params.payload,
      dp = trim(params.dp),
      dp_val = params.dp_val,
      style = trim(params.style),
    }
    target.actions = target.actions or {}
    local clean = sanitize_action_item(act_tbl, #target.actions + 1)
    if not clean then
      out_json({ ok = false, message = "Lệnh không hợp lệ (cần tên nút, URL LAN hoặc IP/Port LAN hợp lệ)" })
      return
    end
    local updated = false
    for i, a in ipairs(target.actions) do
      if a.id == clean.id then target.actions[i] = clean; updated = true; break end
    end
    if not updated then target.actions[#target.actions + 1] = clean end
    local ok_save, err_save = save_registry(reg)
    if not ok_save then
      out_json({ ok = false, code = err_save or "save_failed", message = "Không thể lưu nút lệnh (" .. tostring(err_save) .. ")!" })
      return
    end
    out_json({ ok = true, message = "Đã lưu nút lệnh [" .. clean.label .. "]", device = target })

  end)()
  return _res
end

local function remove_device_action(params, reg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local did = trim(params.id)
    local aid = trim(params.action_id)
    local target = nil
    for _, d in ipairs(reg.devices or {}) do if d.id == did then target = d; break end end
    if not target then out_json({ ok = false, message = "Không tìm thấy thiết bị" }); return end
    local orig_acts = target.actions or {}
    local kept, removed = {}, false
    for _, a in ipairs(orig_acts) do
      if a.id == aid then removed = true else kept[#kept + 1] = a end
    end
    if not removed then
      out_json({ ok = false, message = "Không tìm thấy nút lệnh", device = target })
      return
    end
    target.actions = kept
    local ok_save, err_save = save_registry(reg)
    if not ok_save then
      target.actions = orig_acts
      out_json({ ok = false, code = err_save or "save_failed", message = "Không thể xóa nút lệnh (" .. tostring(err_save) .. ")!" })
      return
    end
    out_json({ ok = true, message = "Đã xóa nút lệnh", device = target })

  end)()
  return _res
end

-- N16: Query live switch power state from device before a state-dependent toggle
local function refresh_live_switch_state(drv, target, btn_id, cfg)
  if type(target) ~= "table" then return nil end
  if drv == "tasmota" and is_private_lan_ip(target.ip or "", false) then
    local ch = (tonumber(btn_id) and tonumber(btn_id) >= 2) and tostring(math.floor(tonumber(btn_id))) or ""
    local base = "http://" .. target.ip .. ((target.port and tonumber(target.port) ~= 80) and (":" .. tostring(target.port)) or "")
    local raw, herr = http_request_lan("GET", base .. "/cm?cmnd=Power" .. ch, nil, 2, 4096)
    if not herr and raw ~= "" then
      local okj, dec = pcall(cjson.decode, raw)
      if okj and type(dec) == "table" then
        local v = dec["POWER" .. ch] or dec["POWER"] or dec["POWER1"]
        if type(v) == "string" then
          local u = v:upper()
          if u == "ON" then return true elseif u == "OFF" then return false end
        end
      end
    end
  elseif drv == "shelly" and is_private_lan_ip(target.ip or "", false) then
    local gen = tonumber(target.shelly_gen) or 1
    local ch = math.max(0, math.floor(tonumber(btn_id) or 0))
    local base = "http://" .. target.ip .. ((target.port and tonumber(target.port) ~= 80) and (":" .. tostring(target.port)) or "")
    local url = (gen >= 2) and (base .. "/rpc/Switch.GetStatus?id=" .. tostring(ch)) or (base .. "/relay/" .. tostring(ch))
    local raw, herr = http_request_lan("GET", url, nil, 2, 4096)
    if not herr and raw ~= "" then
      local okj, dec = pcall(cjson.decode, raw)
      if okj and type(dec) == "table" then
        if type(dec.output) == "boolean" then return dec.output end
        if type(dec.ison) == "boolean" then return dec.ison end
      end
    end
  elseif drv == "wled" and is_private_lan_ip(target.ip or "", false) then
    local base = "http://" .. target.ip .. ((target.port and tonumber(target.port) ~= 80) and (":" .. tostring(target.port)) or "")
    local raw, herr = http_request_lan("GET", base .. "/json/state", nil, 2, 8192)
    if not herr and raw ~= "" then
      local okj, dec = pcall(cjson.decode, raw)
      if okj and type(dec) == "table" and type(dec.on) == "boolean" then return dec.on end
    end
  elseif drv == "yeelight" and is_private_lan_ip(target.ip or "", false) then
    local raw, yerr = tcp_send_recv(target.ip, target.port or 55443, '{"id":1,"method":"get_prop","params":["power"]}\r\n', 400)
    if not yerr and type(raw) == "string" and raw ~= "" then
      local js = raw:match("(%b{})")
      if js then
        local okj, dec = pcall(cjson.decode, js)
        if okj and type(dec) == "table" and type(dec.result) == "table" then
          if dec.result[1] == "on" then return true elseif dec.result[1] == "off" then return false end
        end
      end
    end
  elseif drv == "sonoff_diy" and is_private_lan_ip(target.ip or "", false) then
    local url = "http://" .. target.ip .. ":" .. tostring(target.port or 8081) .. "/zeroconf/info"
    local raw, herr = http_request_lan("POST", url, '{"deviceid":"","data":{}}', 2, 8192)
    if not herr and raw ~= "" then
      local okj, dec = pcall(cjson.decode, raw)
      if okj and type(dec) == "table" and dec.error == 0 then
        local d = dec.data
        if type(d) == "string" then
          local okd, d2 = pcall(cjson.decode, d)
          if okd and type(d2) == "table" then d = d2 end
        end
        if type(d) == "table" then
          if d.switch == "on" then return true elseif d.switch == "off" then return false end
        end
      end
    end
  elseif drv == "tuya_switch" and ok_tuya and type(tuya_v35.get_dps) == "function" then
    local dp = tostring(target.dp or "1")
    local lkey = get_entity_key(target.id, cfg)
    if #lkey == 16 then
      local okd, dps = pcall(tuya_v35.get_dps, target.ip, target.device_id, lkey, 2, target.tuya_version)
      if okd and type(dps) == "table" and type(dps[dp]) == "boolean" then
        return dps[dp]
      end
    end
  elseif drv == "http_relay" and type(target.status_url) == "string" and is_lan_http_url(target.status_url) then
    local raw, herr = http_request_lan("GET", target.status_url, nil, 2, 4096)
    if not herr and raw ~= "" then
      local okj, dec = pcall(cjson.decode, raw)
      if okj and type(dec) == "table" then
        if type(dec.on) == "boolean" then return dec.on end
        if type(dec.state) == "string" then
          local ls = dec.state:lower()
          if ls == "on" or ls == "1" or ls == "true" then return true
          elseif ls == "off" or ls == "0" or ls == "false" then return false end
        end
      else
        local t = trim(raw):lower()
        if t == "on" or t == "1" or t == "true" then return true
        elseif t == "off" or t == "0" or t == "false" then return false end
      end
    end
  end
  return nil
end

local function resolve_next_on(op_name, cur_on)
  if op_name == "on" then
    return true
  elseif op_name == "off" then
    return false
  elseif op_name == "toggle" then
    return not cur_on
  end
  return nil
end

local function resolve_switch_next_on(drv, target, btn_id, cfg, op_name, stored_on, dry)
  if op_name == "on" then return true, nil end
  if op_name == "off" then return false, nil end
  if op_name == "toggle" then
    if dry then return not stored_on, nil end
    local live_on = refresh_live_switch_state(drv, target, btn_id, cfg)
    if type(live_on) == "boolean" then
      return not live_on, nil
    end
    if is_state_uncertain(target) then
      return nil, "state_uncertain"
    end
    return not stored_on, nil
  end
  return nil, "invalid_op"
end

local function clone_state(st, defaults)
  local copy = {}
  for k, v in pairs(defaults or {}) do copy[k] = v end
  if type(st) == "table" then
    for k, v in pairs(st) do copy[k] = v end
  end
  return copy
end

local function control_device(params, reg, lan_hosts, cfg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local did = trim(params.id)
    local op = trim(params.op)
    local val = trim(params.value)
    local btn_id = trim(params.button)
    local dry = (params.dry_run == true)

    local target = nil
    for _, d in ipairs(reg.devices or {}) do if d.id == did then target = d; break end end
    if not target then out_json({ ok = false, message = "Không tìm thấy thiết bị" }); return end
    if heal_device_ip(target, lan_hosts) and not dry then
      pcall(save_registry, reg)
    end
    local drv = target.driver or ((target.type == "ac") and "tuya_ir_ac" or "tuya_ir_remote")

    -- N16: Uniform persistence helper that explicitly propagates persisted=false / persist_error
    -- separately from command_applied=true whenever save_registry (or atomic S06 sync) fails!
    -- When opts.keep_uncertain=true (e.g. Ping observation), never clear uncertainty or overwrite commanded_on/on!
    local function persist_and_reply(new_state, msg_txt, extra, s06_patch, opts)
      opts = opts or {}
      local resp = {}
      if type(extra) == "table" then
        for k, v in pairs(extra) do resp[k] = v end
      end
      if dry then
        local sim = {}
        for k, v in pairs(target) do sim[k] = v end
        sim.state = new_state
        resp.ok = true
        resp.dry_run = true
        resp.device = sim
        resp.message = msg_txt
        out_json(resp)
        return
      end
      local prev_state = target.state
      local _, _, prev_bri_unc = read_uncertain_meta(target)
      local eff_bri_unc = (opts.bri_op and true or prev_bri_unc) and true or false
      if opts.keep_uncertain then
        local was_unc, cmd_on = read_uncertain_meta(target)
        if was_unc then
          new_state.state_uncertain = true
          if cmd_on ~= nil and new_state.commanded_on == nil then
            new_state.commanded_on = cmd_on
          end
        end
        if type(prev_state) == "table" then
          new_state.on = prev_state.on
          if prev_state.brightness_uncertain == true then
            new_state.brightness_uncertain = true
          end
        else
          new_state.on = nil
        end
      else
        new_state.state_uncertain = nil
        if opts.bri_op then
          new_state.brightness_uncertain = nil
        elseif prev_bri_unc then
          new_state.brightness_uncertain = true
        end
        if type(new_state.on) == "boolean" then
          new_state.commanded_on = new_state.on
        end
      end
      target.state = new_state
      local ok_s, err_s
      if type(s06_patch) == "table" then
        local next_s06, s06_err = load_s06_cfg()
        if not next_s06 then
          ok_s = false
          err_s = s06_err or "s06_cfg_corrupt"
        else
          for k, v in pairs(s06_patch) do next_s06[k] = v end
          ok_s, err_s = commit_registry_and_keys(reg, nil, nil, next_s06)
        end
      else
        ok_s, err_s = save_registry(reg)
      end
      if not ok_s then
        target.state = prev_state
        if not opts.keep_uncertain then
          mark_state_uncertain(target.id, new_state.on, eff_bri_unc)
          resp.state_uncertain = true
          if type(target.state) ~= "table" then target.state = {} end
          target.state.state_uncertain = true
          target.state.commanded_on = new_state.on
          if eff_bri_unc then target.state.brightness_uncertain = true end
        end
        resp.ok = false
        resp.dry_run = false
        resp.code = "state_persist_failed"
        resp.command_applied = not opts.keep_uncertain
        resp.persisted = false
        resp.persist_error = tostring(err_s or "save_failed")
        resp.applied_state = new_state
        resp.device = target
        resp.message = tostring(msg_txt) .. " (⚠️ Lưu trạng thái thất bại: " .. resp.persist_error .. ")"
        out_json(resp)
        return
      end
      if not opts.keep_uncertain then
        clear_state_uncertain(target.id)
      end
      resp.ok = true
      resp.dry_run = false
      resp.command_applied = true
      resp.persisted = true
      resp.device = target
      resp.message = msg_txt
      out_json(resp)
    end

    local function check_device_online(dev_ip)
      local t0 = now_ms()
      if not is_private_lan_ip(dev_ip, false) then return false, 0 end
      local plist = { 80, 554, 6668, 8008, 8080, 8081, 8990, 55443 }
      if dev_ip == target.ip and target.port and tonumber(target.port) then
        table.insert(plist, 1, tonumber(target.port))
      end
      local tgts = {}
      for _, p in ipairs(plist) do tgts[#tgts + 1] = { ip = dev_ip, port = p } end
      local om = tcp_probe_batch(tgts, 550)
      local is_up = (om[dev_ip] and next(om[dev_ip]) ~= nil) or (lan_hosts[dev_ip] and lan_hosts[dev_ip].online == true)
      return is_up and true or false, math.max(1, now_ms() - t0)
    end

    local function json_has_error_field(dec)
      if type(dec) ~= "table" then return true end
      for _, ef in ipairs({ dec.ERROR, dec.error }) do
        if ef ~= nil and ef ~= cjson.null and ef ~= false and ef ~= 0 and ef ~= "" then
          if type(ef) == "number" then
            if ef ~= 0 then return true end
          elseif type(ef) == "string" then
            local te = trim(ef)
            if te ~= "" and te ~= "0" then return true end
          else
            return true
          end
        end
      end
      return false
    end

    local function http_response_rejected(raw_body)
      local trimmed_b = trim(raw_body or "")
      local low_b = trimmed_b:lower()
      if low_b:find("<html", 1, true) or low_b:find("<!doctype%s+html") then
        return true, "unexpected_html_response"
      end
      if trimmed_b:sub(1, 1) == "{" then
        local okj, dec = pcall(cjson.decode, trimmed_b)
        if not okj or type(dec) ~= "table" or dec.ok == false or dec.success == false or json_has_error_field(dec) then
          return true, "device_rejected_json"
        end
      end
      return false, nil
    end

    local function execute_custom_action(act)
      if not act then return false, "Không tìm thấy nút lệnh" end
      if act.kind == "ping" then
        local pip = (act.ip and act.ip ~= "") and act.ip or (target.ip or "")
        if dry then return true, target.name .. " → Đang hoạt động (Dry-Run)", nil end
        local up, ms = check_device_online(pip)
        return true, up and ("🟢 " .. target.name .. " đang TRỰC TUYẾN (" .. tostring(ms) .. "ms)") or ("🔴 " .. target.name .. " chưa phản hồi (" .. pip .. ")"), { observed_online = up, online = up }
      elseif act.kind == "http_get" then
        if not is_lan_http_url(act.url) then return false, "URL LAN không hợp lệ" end
        if not dry then
          local raw_a, herr = http_request_lan("GET", act.url, nil, 3, 16384)
          if herr then return false, herr end
          local bad_a, bad_r = http_response_rejected(raw_a)
          if bad_a then return false, bad_r end
        end
        return true, target.name .. " → Đã chạy [" .. act.label .. "]"
      elseif act.kind == "http_post" then
        if not is_lan_http_url(act.url) then return false, "URL LAN không hợp lệ" end
        if not dry then
          local raw_a, herr = http_request_lan("POST", act.url, act.body or "", 3, 16384)
          if herr then return false, herr end
          local bad_a, bad_r = http_response_rejected(raw_a)
          if bad_a then return false, bad_r end
        end
        return true, target.name .. " → Đã gửi POST [" .. act.label .. "]"
      elseif act.kind == "tuya_dp" then
        local lkey = get_entity_key(target.id, cfg)
        if not dry and (not ok_tuya or #lkey ~= 16) then return false, "Thiết bị Tuya chưa đủ Local Key 16 ký tự" end
        if not dry then
          local ok_t, terr = tuya_v35.set_dps(target.ip, target.device_id, lkey, { [tostring(act.dp or "1")] = act.dp_val }, 3, target.tuya_version)
          if not ok_t then return false, "Lỗi Tuya: " .. tostring(terr) end
        end
        return true, target.name .. " → Đã kích hoạt [" .. act.label .. "]"
      elseif act.kind == "tcp_send" then
        if not dry then
          local _, terr = tcp_send_recv(act.ip, act.port, act.payload or "", 0)
          if terr then return false, "Lỗi TCP: " .. tostring(terr) end
        end
        return true, target.name .. " → Đã gửi TCP [" .. act.label .. "]"
      elseif act.kind == "udp_send" then
        if not dry then
          local ok_u, uerr = udp_send_once(act.ip, act.port, act.payload or "")
          if not ok_u then return false, "Lỗi UDP: " .. tostring(uerr) end
        end
        return true, target.name .. " → Đã gửi UDP [" .. act.label .. "]"
      elseif act.kind == "open_url" then
        local clean_u, was_red = classify_sanitize_url(act.url or "")
        if was_red then
          return false, "URL chứa thông tin xác thực đã bị ẩn — vui lòng chỉnh sửa nút lệnh không chứa token/mật khẩu!"
        end
        return true, "Mở trang: " .. tostring(clean_u)
      end
      return false, "Loại lệnh chưa hỗ trợ: " .. tostring(act.kind)
    end

    local function is_readonly_http_get(act)
      if type(act) ~= "table" or act.kind ~= "http_get" then return false end
      if act.readonly == true then return true end
      local aid = tostring(act.id or ""):lower()
      if aid == "status" or aid == "state" or aid == "info" or aid == "check" or aid == "poll" or aid == "read" or aid == "ping" or aid == "health" then
        return true
      end
      local function pct_dec(s, plus_space)
        local t = tostring(s or "")
        if plus_space then t = t:gsub("%+", " ") end
        return (t:gsub("%%([0-9a-fA-F][0-9a-fA-F])", function(h)
          return string.char(tonumber(h, 16))
        end)):lower()
      end
      local pq = (tostring(act.url or ""):match("^https?://[^/%?#]+(.*)$") or ""):lower()
      if pq == "" or pq == "/" then return true end
      local qstr = pq:match("%?([^#]*)") or ""
      local cmnd_vals = {}
      for kv in qstr:gmatch("[^&]+") do
        local k, v = kv:match("^([^=]+)=?(.*)$")
        if k and pct_dec(k, true) == "cmnd" then
          cmnd_vals[#cmnd_vals + 1] = pct_dec(v or "", true):gsub("^%s+", ""):gsub("%s+$", "")
        end
      end
      local pq_dec = pct_dec(pq, false)
      local has_cmnd_write = false
      for _, cv in ipairs(cmnd_vals) do
        if cv:find("power%d*[%s=]+%S") ~= nil then
          has_cmnd_write = true
          break
        end
      end
      local has_cmd = pq_dec:match("/arm$") or pq_dec:match("/arm[/%?#]")
        or pq_dec:match("/disarm$") or pq_dec:match("/disarm[/%?#]")
        or pq_dec:match("/sos$") or pq_dec:match("/sos[/%?#]")
        or pq_dec:match("/on$") or pq_dec:match("/on[/%?#]")
        or pq_dec:match("/off$") or pq_dec:match("/off[/%?#]")
        or pq_dec:find("turn=on", 1, true) or pq_dec:find("turn=off", 1, true)
        or has_cmnd_write
        or pq_dec:find("on=true", 1, true) or pq_dec:find("on=false", 1, true)
      if has_cmd then return false end
      if #cmnd_vals > 0 then
        local all_ro = true
        for _, cv in ipairs(cmnd_vals) do
          if not (cv:match("^power%d*$") or cv:match("^status$") or cv:match("^status%s+%d+$")) then
            all_ro = false
            break
          end
        end
        if all_ro then return true end
      end
      if pq_dec:find("status", 1, true) or pq_dec:find("state", 1, true) or pq_dec:find("info", 1, true)
        or pq_dec:find("check", 1, true) or pq_dec:find("poll", 1, true) or pq_dec:find("read", 1, true)
        or pq_dec:find("ping", 1, true) or pq_dec:find("health", 1, true) or pq_dec:find("query", 1, true)
        or pq_dec:find("metrics", 1, true) or pq_dec:match("/get$") or pq_dec:match("/get[/%?#]") then
        return true
      end
      return false
    end

    local function is_readonly_custom_action(act)
      if not act then return true end
      if act.kind == "ping" or act.kind == "open_url" then return true end
      if act.kind == "http_get" then return is_readonly_http_get(act) end
      return false
    end

    local function apply_custom_action_state(st_tbl, act, state_patch)
      local sets_power = false
      if type(state_patch) == "table" then
        for pk, pv in pairs(state_patch) do
          st_tbl[pk] = pv
          if pk == "on" or pk == "alarm_mode" then sets_power = true end
        end
      end
      if is_readonly_custom_action(act) then
        return sets_power
      end
      local cmd_id = tostring((act and act.id) or ""):lower()
      if cmd_id == "arm" then st_tbl.alarm_mode = "armed"; st_tbl.on = true; sets_power = true
      elseif cmd_id == "disarm" then st_tbl.alarm_mode = "disarmed"; st_tbl.on = false; sets_power = true
      elseif cmd_id == "sos" then st_tbl.alarm_mode = "sos"; st_tbl.on = true; sets_power = true
      elseif cmd_id == "on" then st_tbl.on = true; sets_power = true
      elseif cmd_id == "off" then st_tbl.on = false; sets_power = true end
      return sets_power
    end

    if op == "action" and btn_id ~= "" then
      local found_act = nil
      for _, a in ipairs(target.actions or {}) do if a.id == btn_id then found_act = a; break end end
      local pre_st = clone_state(target.state, {})
      local will_set_power = found_act and apply_custom_action_state(pre_st, found_act, nil) or false
      local was_unc, _, was_bri_unc = read_uncertain_meta(target)
      if not dry and found_act and will_set_power and not is_readonly_custom_action(found_act) then
        mark_state_uncertain(target.id, pre_st.on, was_bri_unc)
      end
      local ok_a, msg_a, state_patch = execute_custom_action(found_act)
      if not ok_a then
        if not dry and will_set_power and not was_unc and msg_a == "device_rejected_json" then
          clear_state_uncertain(target.id)
        end
        out_json({ ok = false, dry_run = dry, device = target, message = msg_a })
        return
      end
      local st = clone_state(target.state, {})
      local sets_power = apply_custom_action_state(st, found_act, state_patch)
      persist_and_reply(st, msg_a, nil, nil, { keep_uncertain = not sets_power })
      return
    end

    if drv == "tasmota" then
      local st = clone_state(target.state, { on = false, brightness = 100 })
      local ch = (tonumber(btn_id) and tonumber(btn_id) >= 2) and tostring(math.floor(tonumber(btn_id))) or ""
      local base = "http://" .. target.ip .. ((target.port and tonumber(target.port) ~= 80) and (":" .. tostring(target.port)) or "")
      local msg_txt, req_url
      if op == "brightness" then
        local bri = math.min(100, math.max(1, math.floor(tonumber(val) or 100)))
        req_url = base .. "/cm?cmnd=Dimmer%20" .. tostring(bri)
        st.brightness = bri; st.on = true
        msg_txt = target.name .. " → Độ sáng " .. tostring(bri) .. "%"
      else
        local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
        if nxt == nil then
          if nerr == "state_uncertain" then
            out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
          else
            out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
          end
          return
        end
        local cm = nxt and ("Power" .. ch .. "%20On") or ("Power" .. ch .. "%20Off")
        req_url = base .. "/cm?cmnd=" .. cm
        st.on = nxt
        msg_txt = target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT")
      end
      if not dry then
        local _, _, prev_bri_unc = read_uncertain_meta(target)
        mark_state_uncertain(target.id, st.on, (op == "brightness") or prev_bri_unc)
        local raw_r, herr = http_request_lan("GET", req_url, nil, 3, 8192)
        if herr ~= nil or raw_r == "" then
          out_json({ ok = false, dry_run = false, device = target, message = target.name .. " không phản hồi (" .. tostring(herr or "timeout") .. ")" })
          return
        end
        local okj, dec = pcall(cjson.decode, raw_r)
        if not okj or type(dec) ~= "table" or dec.Command == "Unknown" or json_has_error_field(dec) then
          out_json({ ok = false, dry_run = false, code = "protocol_error", device = target, message = target.name .. " trả về phản hồi Tasmota không hợp lệ" })
          return
        end
      end
      persist_and_reply(st, msg_txt, nil, nil, { bri_op = (op == "brightness") })

    elseif drv == "shelly" then
      local st = clone_state(target.state, { on = false, brightness = 100 })
      local gen = tonumber(target.shelly_gen) or 1
      local ch = math.max(0, math.floor(tonumber(btn_id) or 0))
      local base = "http://" .. target.ip .. ((target.port and tonumber(target.port) ~= 80) and (":" .. tostring(target.port)) or "")
      local url, msg_txt
      if op == "brightness" then
        local bri = math.min(100, math.max(1, math.floor(tonumber(val) or 100)))
        url = (gen >= 2)
          and (base .. "/rpc/Light.Set?id=" .. tostring(ch) .. "&on=true&brightness=" .. tostring(bri))
          or (base .. "/light/" .. tostring(ch) .. "?turn=on&brightness=" .. tostring(bri))
        st.brightness = bri; st.on = true
        msg_txt = target.name .. " → Độ sáng " .. tostring(bri) .. "%"
      else
        local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
        if nxt == nil then
          if nerr == "state_uncertain" then
            out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
          else
            out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
          end
          return
        end
        url = (gen >= 2)
          and (base .. "/rpc/Switch.Set?id=" .. tostring(ch) .. "&on=" .. (nxt and "true" or "false"))
          or (base .. "/relay/" .. tostring(ch) .. "?turn=" .. (nxt and "on" or "off"))
        st.on = nxt
        msg_txt = target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT")
      end
      if not dry then
        local _, _, prev_bri_unc = read_uncertain_meta(target)
        mark_state_uncertain(target.id, st.on, (op == "brightness") or prev_bri_unc)
        local raw_r, herr = http_request_lan("GET", url, nil, 3, 8192)
        if herr ~= nil then
          out_json({ ok = false, dry_run = false, device = target, message = target.name .. " không phản hồi (" .. tostring(herr) .. ")" })
          return
        end
        local okj, dec = pcall(cjson.decode, raw_r or "")
        if not okj or type(dec) ~= "table" or dec.code ~= nil or json_has_error_field(dec) or (op ~= "brightness" and type(dec.ison) == "boolean" and dec.ison ~= st.on) then
          out_json({ ok = false, dry_run = false, code = "protocol_error", device = target, message = target.name .. " trả về phản hồi Shelly không hợp lệ" })
          return
        end
      end
      persist_and_reply(st, msg_txt, nil, nil, { bri_op = (op == "brightness") })

    elseif drv == "wled" then
      local st = clone_state(target.state, { on = false, brightness = 100 })
      local base = "http://" .. target.ip .. ((target.port and tonumber(target.port) ~= 80) and (":" .. tostring(target.port)) or "")
      local payload_tbl, msg_txt
      if op == "brightness" then
        local pct = math.min(100, math.max(1, math.floor(tonumber(val) or 100)))
        local bri255 = math.max(1, math.floor(pct * 255 / 100))
        payload_tbl = { on = true, bri = bri255 }
        st.brightness = pct; st.on = true
        msg_txt = target.name .. " → Độ sáng " .. tostring(pct) .. "%"
      else
        local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
        if nxt == nil then
          if nerr == "state_uncertain" then
            out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
          else
            out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
          end
          return
        end
        payload_tbl = { on = nxt }
        st.on = nxt
        msg_txt = target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT")
      end
      if not dry then
        local _, _, prev_bri_unc = read_uncertain_meta(target)
        mark_state_uncertain(target.id, st.on, (op == "brightness") or prev_bri_unc)
        local raw_r, herr = http_request_lan("POST", base .. "/json/state", cjson.encode(payload_tbl), 3, 8192)
        if herr ~= nil then
          out_json({ ok = false, dry_run = false, device = target, message = target.name .. " không phản hồi (" .. tostring(herr) .. ")" })
          return
        end
        local okj, dec = pcall(cjson.decode, raw_r or "")
        if not okj or type(dec) ~= "table" or dec.success == false or json_has_error_field(dec) then
          out_json({ ok = false, dry_run = false, code = "protocol_error", device = target, message = target.name .. " trả về phản hồi WLED không hợp lệ" })
          return
        end
      end
      persist_and_reply(st, msg_txt, nil, nil, { bri_op = (op == "brightness") })

    elseif drv == "yeelight" then
      local st = clone_state(target.state, { on = false, brightness = 100 })
      local rpc_line, msg_txt
      if op == "brightness" then
        local pct = math.min(100, math.max(1, math.floor(tonumber(val) or 100)))
        rpc_line = string.format('{"id":1,"method":"set_bright","params":[%d,"smooth",300]}\r\n', pct)
        st.brightness = pct; st.on = true
        msg_txt = target.name .. " → Độ sáng " .. tostring(pct) .. "%"
      else
        local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
        if nxt == nil then
          if nerr == "state_uncertain" then
            out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
          else
            out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
          end
          return
        end
        rpc_line = string.format('{"id":1,"method":"set_power","params":["%s","smooth",300]}\r\n', nxt and "on" or "off")
        st.on = nxt
        msg_txt = target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT")
      end
      local ok_y, yerr = true, nil
      if not dry then
        local _, _, prev_bri_unc = read_uncertain_meta(target)
        mark_state_uncertain(target.id, st.on, (op == "brightness") or prev_bri_unc)
        ok_y, yerr = tcp_send_recv(target.ip, target.port or 55443, rpc_line, 400, function(buf)
          for js in buf:gmatch("(%b{})") do
            local okm, decm = pcall(cjson.decode, js)
            if okm and type(decm) == "table" and tonumber(decm.id) == 1 then
              return true
            end
          end
          return false
        end)
      end
      if ok_y == nil then
        out_json({ ok = false, message = "Lỗi Yeelight: " .. tostring(yerr) .. " (Hãy bật LAN Control trong app Yeelight)" })
        return
      end
      if not dry then
        local ack_dec = nil
        if type(ok_y) == "string" then
          for js in ok_y:gmatch("(%b{})") do
            local okj, dec = pcall(cjson.decode, js)
            if okj and type(dec) == "table" and tonumber(dec.id) == 1 then
              ack_dec = dec
              break
            end
          end
        end
        if type(ack_dec) ~= "table" or json_has_error_field(ack_dec) or type(ack_dec.result) ~= "table" or #ack_dec.result == 0 or ack_dec.result[1] ~= "ok" then
          out_json({ ok = false, dry_run = false, code = "protocol_error", device = target, message = target.name .. " không phản hồi ACK Yeelight hợp lệ" })
          return
        end
      end
      persist_and_reply(st, msg_txt, nil, nil, { bri_op = (op == "brightness") })

    elseif drv == "sonoff_diy" then
      local st = clone_state(target.state, { on = false })
      local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
      if nxt == nil then
        if nerr == "state_uncertain" then
          out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
        else
          out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
        end
        return
      end
      local url = "http://" .. target.ip .. ":" .. tostring(target.port or 8081) .. "/zeroconf/switch"
      local body = string.format('{"deviceid":"","data":{"switch":"%s"}}', nxt and "on" or "off")
      if not dry then
        mark_state_uncertain(target.id, nxt)
        local raw_r, herr = http_request_lan("POST", url, body, 3, 8192)
        if herr ~= nil then
          out_json({ ok = false, dry_run = false, device = target, message = target.name .. " không phản hồi (" .. tostring(herr) .. ")" })
          return
        end
        -- R8-16: SONOFF DIY HTTP 200 JSON MUST decode and return error == 0
        local okj, dec = pcall(cjson.decode, raw_r or "")
        if not okj or type(dec) ~= "table" or tonumber(dec.error) ~= 0 then
          local ecode = (okj and type(dec) == "table" and dec.error ~= nil) and tostring(dec.error) or "invalid_json"
          out_json({ ok = false, dry_run = false, code = "sonoff_error", device = target, message = target.name .. " từ chối lệnh SONOFF DIY (error=" .. ecode .. ")" })
          return
        end
      end
      st.on = nxt
      persist_and_reply(st, target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT"))

    elseif drv == "camera_lan" or drv == "smart_actions" then
      if op == "ping" then
        if dry then
          out_json({ ok = true, dry_run = true, device = target, message = target.name .. " → Online (Dry-Run)" })
          return
        end
        local up, ms = check_device_online(target.ip or "")
        local st = clone_state(target.state, {})
        st.observed_online = up
        st.online = up
        persist_and_reply(st, up and ("🟢 " .. target.name .. " đang TRỰC TUYẾN (" .. tostring(ms) .. "ms)") or ("🔴 " .. target.name .. " mất kết nối"), nil, nil, { keep_uncertain = true })
        return
      end
      local want_id = (btn_id ~= "" and btn_id) or op
      local found_act = nil
      for _, a in ipairs(target.actions or {}) do if a.id == want_id then found_act = a; break end end
      if found_act then
        local pre_st = clone_state(target.state, {})
        local will_set_power = apply_custom_action_state(pre_st, found_act, nil)
        local was_unc, _, was_bri_unc = read_uncertain_meta(target)
        if not dry and will_set_power and not is_readonly_custom_action(found_act) then
          mark_state_uncertain(target.id, pre_st.on, was_bri_unc)
        end
        local ok_a, msg_a, state_patch = execute_custom_action(found_act)
        if not ok_a then
          if not dry and will_set_power and not was_unc and msg_a == "device_rejected_json" then
            clear_state_uncertain(target.id)
          end
          out_json({ ok = false, dry_run = dry, device = target, message = msg_a })
          return
        end
        local sim_st = clone_state(target.state, {})
        local sets_power = apply_custom_action_state(sim_st, found_act, state_patch)
        persist_and_reply(sim_st, msg_a, nil, nil, { keep_uncertain = not sets_power })
      elseif op == "arm" or op == "disarm" or op == "sos" or op == "on" or op == "off" then
        out_json({ ok = false, dry_run = dry, device = target, message = target.name .. " chưa gắn URL/lệnh thực thi — bấm '➕ Thêm Lệnh' để cấu hình lệnh thật trước khi điều khiển!" })
      else
        out_json({ ok = false, message = "Chưa có lệnh phù hợp cho thao tác [" .. tostring(want_id) .. "]" })
      end

    elseif drv == "tuya_switch" then
      local st = clone_state(target.state, { on = false })
      local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
      if nxt == nil then
        if nerr == "state_uncertain" then
          out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
        else
          out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
        end
        return
      end
      local dp = tostring(target.dp or "1")
      local lkey = get_entity_key(target.id, cfg)
      if not dry and (not ok_tuya or #lkey ~= 16) then
        out_json({ ok = false, message = "Công tắc Tuya chưa đủ Local Key 16 ký tự" })
        return
      end
      local ok, err = true, nil
      if not dry then
        mark_state_uncertain(target.id, nxt)
        ok, err = tuya_v35.set_dps(target.ip, target.device_id, lkey, { [dp] = nxt }, 3, target.tuya_version)
      end
      if not ok then
        out_json({ ok = false, dry_run = dry, device = target, message = "Lỗi Tuya Switch: " .. tostring(err) })
        return
      end
      st.on = nxt
      persist_and_reply(st, target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT"))

    elseif drv == "http_relay" then
      local st = clone_state(target.state, { on = false })
      local nxt, nerr = resolve_switch_next_on(drv, target, btn_id, cfg, op, st.on, dry)
      if nxt == nil then
        if nerr == "state_uncertain" then
          out_json({ ok = false, code = "state_uncertain", persisted = false, device = target, message = "Không thể đảo trạng thái vì lần lưu trước thất bại và không đọc được trạng thái trực tiếp từ " .. target.name .. " — hãy bấm BẬT hoặc TẮT trực tiếp!" })
        else
          out_json({ ok = false, message = "Thao tác không hợp lệ: " .. tostring(op) })
        end
        return
      end
      local on_u = (type(target.on_url) == "string") and trim(target.on_url) or ""
      local off_u = (type(target.off_url) == "string") and trim(target.off_url) or ""
      if not nxt and (off_u == "" or off_u == on_u) then
        out_json({ ok = false, dry_run = dry, code = (off_u == "" and "missing_off_url" or "identical_off_url"), device = target, message = target.name .. " chưa có Off URL riêng biệt — từ chối gửi nhầm On URL khi TẮT!" })
        return
      end
      local u = nxt and on_u or off_u
      if not is_lan_http_url(u) then out_json({ ok = false, message = "URL Relay LAN không hợp lệ" }); return end
      if not dry then
        local was_unc, _, was_bri_unc = read_uncertain_meta(target)
        mark_state_uncertain(target.id, nxt, was_bri_unc)
        local raw_r, herr = http_request_lan("GET", u, nil, 3, 16384)
        if herr ~= nil then
          out_json({ ok = false, dry_run = false, device = target, message = "Lỗi HTTP Relay: " .. tostring(herr or "không phản hồi") })
          return
        end
        local bad_r, _ = http_response_rejected(raw_r)
        if bad_r then
          if not was_unc then
            clear_state_uncertain(target.id)
          end
          out_json({ ok = false, dry_run = false, code = "protocol_error", device = target, message = "Lỗi HTTP Relay: thiết bị từ chối lệnh trong phản hồi JSON/HTML" })
          return
        end
      end
      st.on = nxt
      persist_and_reply(st, target.name .. (nxt and " → ĐÃ BẬT" or " → ĐÃ TẮT"))

    elseif drv == "android_tv" then
      local ok_call = false
      if dry then
        ok_call = true
      elseif op == "cmd" and val ~= "" then
        local r = http_get_json(HUB_HTTP .. "/command?text=" .. url_encode(val) .. "&device=" .. url_encode(target.tv_id or ""), 4)
        ok_call = (type(r) == "table" and r.status == "ok")
      elseif op == "key" and btn_id ~= "" then
        local r = http_get_json(HUB_HTTP .. "/remote_key?key=" .. url_encode(btn_id) .. "&device=" .. url_encode(target.tv_id or ""), 4)
        ok_call = (type(r) == "table" and r.status == "ok")
      end
      out_json({ ok = ok_call, dry_run = dry, device = target, message = ok_call and ("Đã gửi lệnh tới " .. target.name) or ("TV hoặc Voice Hub chưa phản hồi") })

    elseif drv == "tuya_ir_ac" and ok_ac then
      local ctrl = find_controller(reg, target.controller_id or "s06_default")
      local hip, hdid, hlkey, hct = heal_controller_ip(ctrl or { id="s06_default", ip=cfg.ip, mac=cfg.mac, device_id=cfg.device_id, control_type=cfg.control_type }, lan_hosts, cfg)
      if not dry and (not ok_tuya or #hlkey ~= 16) then
        out_json({ ok = false, message = "Cục S06 chưa có Local Key 16 ký tự" })
        return
      end
      local st = clone_state(target.state, { power = false, temp = 26, mode = "cool", fan = "auto", swing = false })
      local prev_pwr = st.power and true or false
      local enc_op = "set"
      if op == "on" then st.power = true; enc_op = "on"
      elseif op == "off" then st.power = false; enc_op = "off"
      elseif op == "temp_up" then st.temp = math.min(30, (tonumber(st.temp) or 26) + 1); st.power = true
      elseif op == "temp_down" then st.temp = math.max(16, (tonumber(st.temp) or 26) - 1); st.power = true
      elseif op == "set_temp" then st.temp = math.min(30, math.max(16, tonumber(val) or 26)); st.power = true
      elseif op == "mode" and val ~= "" then st.mode = val; st.power = true
      elseif op == "fan" and val ~= "" then st.fan = val; st.power = true; enc_op = "fan"
      elseif op == "swing" then st.swing = not (st.swing and true or false); st.power = true; enc_op = "swing"
      elseif op == "next_variant" then
        local orig_brand, orig_label = target.brand, target.brand_label
        target.brand = ac_ir.next_variant(target.brand)
        target.brand_label = ac_ir.get_brand_info(target.brand).label
        if not dry then
          local is_primary_s06 = ((target.controller_id or "s06_default") == "s06_default")
          local ok_s, err_s
          if is_primary_s06 then
            local next_s06, s06_err = load_s06_cfg()
            if not next_s06 then
              target.brand = orig_brand
              target.brand_label = orig_label
              out_json({ ok = false, dry_run = false, code = "state_persist_failed", persisted = false, persist_error = tostring(s06_err or "s06_cfg_corrupt"), device = target, message = "Không thể lưu thay đổi mã máy lạnh (" .. tostring(s06_err or "s06_cfg_corrupt") .. ")!" })
              return
            end
            next_s06.ac_brand = target.brand
            ok_s, err_s = commit_registry_and_keys(reg, nil, nil, next_s06)
          else
            ok_s, err_s = save_registry(reg)
          end
          if not ok_s then
            target.brand = orig_brand
            target.brand_label = orig_label
            out_json({ ok = false, dry_run = false, code = "state_persist_failed", persisted = false, persist_error = tostring(err_s or "save_failed"), device = target, message = "Không thể lưu thay đổi mã máy lạnh (" .. tostring(err_s or "save_failed") .. ")!" })
            return
          end
          if is_primary_s06 then
            http_get_json(HUB_HTTP .. "/s06/brand?brand=" .. url_encode(target.brand), 2)
          end
        end
        out_json({ ok = true, dry_run = dry, persisted = not dry, message = "Đã đổi mã sang: " .. target.brand_label, device = target })
        return
      end
      st.was_on = prev_pwr
      local pkt = ac_ir.encode(target.brand or "lg2", st, enc_op)
      if not pkt then out_json({ ok = false, message = "Lỗi mã hóa AC brand: " .. tostring(target.brand) }); return end
      local ok, err = true, nil
      local was_unc_before = false
      if not dry then
        was_unc_before = is_state_uncertain(target.id)
        if not mark_state_uncertain(target.id, st.power) then
          out_json({ ok = false, dry_run = false, code = "uncertain_persist_failed", device = target, message = "Không thể ghi dấu trạng thái an toàn trước khi phát lệnh IR S06!" })
          return
        end
        ok, err = tuya_v35.send_head_key(hip, hdid, hlkey, pkt.head, pkt.key, hct)
      end
      if not ok then
        if not dry and not was_unc_before and not tostring(err or ""):lower():find("timeout", 1, true) then
          clear_state_uncertain(target.id)
        end
        out_json({ ok = false, dry_run = dry, protocol = pkt.protocol, head_len = #pkt.head, key_len = #pkt.key, message = "Lỗi S06: " .. tostring(err), device = target })
        return
      end
      local s06_patch = nil
      if (target.controller_id or "s06_default") == "s06_default" then
        s06_patch = { ac_brand = target.brand, ac_temp = st.temp, ac_mode = st.mode, ac_fan = st.fan, ac_power = st.power, ac_swing = st.swing }
      end
      persist_and_reply(st, "Đã gửi " .. target.name .. " (" .. tostring(st.temp) .. "°C • " .. tostring(st.mode) .. ")", {
        protocol = pkt.protocol, head_len = #pkt.head, key_len = #pkt.key,
      }, s06_patch)
      if s06_patch and not dry and _res and _res.ok == true then
        http_get_json(HUB_HTTP .. "/s06/brand?brand=" .. url_encode(target.brand), 2)
      end

    else
      local ctrl = find_controller(reg, target.controller_id or "s06_default")
      local hip, hdid, hlkey, hct = heal_controller_ip(ctrl or { id="s06_default", ip=cfg.ip, mac=cfg.mac, device_id=cfg.device_id, control_type=cfg.control_type }, lan_hosts, cfg)
      if not dry and (not ok_tuya or #hlkey ~= 16) then
        out_json({ ok = false, message = "Cục S06 chưa có Local Key 16 ký tự" })
        return
      end
      local b_found = nil
      for _, b in ipairs(target.buttons or {}) do if b.id == btn_id then b_found = b; break end end
      if not b_found then out_json({ ok = false, message = "Không tìm thấy nút: " .. btn_id }); return end
      if b_found.base64 and b_found.base64 ~= "" then
        local ok, err = true, nil
        if not dry then ok, err = tuya_v35.send_ir(hip, hdid, hlkey, b_found.base64, hct) end
        out_json({ ok = ok and true or false, dry_run = dry, mode = "learned", message = ok and ("Đã bấm [" .. b_found.label .. "] (Mã đã học)") or ("Lỗi S06: " .. tostring(err)) })
      elseif b_found.proto and ok_ac and ac_ir.supports_generic(b_found.proto) then
        local pkt = ac_ir.encode_generic(b_found.proto, b_found.dev, b_found.sub, b_found.fn)
        if not pkt then out_json({ ok = false, message = "Lỗi encode " .. tostring(b_found.proto) }); return end
        local ok, err = true, nil
        if not dry then ok, err = tuya_v35.send_head_key(hip, hdid, hlkey, pkt.head, pkt.key, hct) end
        out_json({ ok = ok and true or false, dry_run = dry, mode = pkt.protocol, head_len = #pkt.head, key_len = #pkt.key, message = ok and ("Đã bấm [" .. b_found.label .. "] (" .. pkt.protocol .. ")") or ("Lỗi S06: " .. tostring(err)) })
      else
        out_json({ ok = false, need_learn = true, message = "Nút [" .. b_found.label .. "] chưa có mã IR — bật Chế độ Học Phím rồi bấm nút này!" })
      end
    end

  end)()
  return _res
end

local function learn_button(params, reg, lan_hosts, cfg)
  local cerr = guard_corrupt_reg(reg)
  if cerr then return cerr end
  local _res = nil
  local function out_json(t) _res = sanitize_reg_resp(t) end
  ;(function()
    local did = trim(params.id)
    local btn_id = trim(params.button)
    local btn_label = trim(params.label)
    local target = nil
    for _, d in ipairs(reg.devices or {}) do if d.id == did then target = d; break end end
    if not target then out_json({ ok = false, message = "Không tìm thấy thiết bị" }); return end
    local ctrl = find_controller(reg, target.controller_id or "s06_default")
    local hip, hdid, hlkey, hct = heal_controller_ip(ctrl or { id="s06_default", ip=cfg.ip, mac=cfg.mac, device_id=cfg.device_id, control_type=cfg.control_type }, lan_hosts, cfg)
    if not ok_tuya or #hlkey ~= 16 then
      out_json({ ok = false, message = "Cục S06 chưa có Local Key 16 ký tự" })
      return
    end
    if btn_id == "" then btn_id = "custom_" .. tostring(os.time()) end
    local code = tuya_v35.learn_ir(hip, hdid, hlkey, 12, hct)
    if not code then
      out_json({ ok = false, message = "Hết 12s chưa nhận tín hiệu remote. Hãy chĩa sát vào S06 Pro và thử lại." })
      return
    end
    target.buttons = target.buttons or {}
    local orig_buttons = {}
    for idx, b in ipairs(target.buttons) do
      if type(b) == "table" then
        local cp = {}
        for k, v in pairs(b) do cp[k] = v end
        orig_buttons[idx] = cp
      else
        orig_buttons[idx] = b
      end
    end
    local updated = false
    for _, b in ipairs(target.buttons) do
      if b.id == btn_id then
        b.base64 = code
        if btn_label ~= "" then b.label = btn_label end
        updated = true; break
      end
    end
    if not updated then
      target.buttons[#target.buttons + 1] = { id = btn_id, label = (btn_label ~= "") and btn_label or btn_id, base64 = code }
    end
    -- R8-17: For fan voice buttons, load & commit S06 + registry atomically in one transaction (S06 written first + rollback on failure)!
    local next_s06 = nil
    if target.category == "fan" then
      local voice_map = { power = "fan_power", speed_up = "fan_speed_up", speed_down = "fan_speed_down", swing = "fan_swing", timer = "fan_timer" }
      local vk = voice_map[btn_id]
      if vk then
        local fresh, s06_err = load_s06_cfg()
        if not fresh then
          target.buttons = orig_buttons
          out_json({ ok = false, code = s06_err or "s06_cfg_corrupt", message = "Đã học tín hiệu IR nhưng không đọc được cấu hình S06 Pro (" .. tostring(s06_err or "s06_cfg_corrupt") .. ") — đã hủy để tránh lệch đồng bộ giọng nói!" })
          return
        end
        fresh.ir_codes = type(fresh.ir_codes) == "table" and fresh.ir_codes or {}
        fresh.ir_codes[vk] = code
        next_s06 = fresh
      end
    end
    local ok_save, err_save
    if next_s06 ~= nil then
      ok_save, err_save = commit_registry_and_keys(reg, nil, nil, next_s06)
    else
      ok_save, err_save = save_registry(reg)
    end
    if not ok_save then
      target.buttons = orig_buttons
      out_json({ ok = false, code = err_save or "save_failed", message = "Đã học tín hiệu IR nhưng lưu cấu hình thất bại (" .. tostring(err_save) .. ")!" })
      return
    end
    out_json({ ok = true, message = "Đã học xong nút [" .. ((btn_label ~= "") and btn_label or btn_id) .. "]!", device = target })
  end)()
  return _res
end

return {
  save_hub_config = save_hub_config,
  save_controller = save_controller,
  remove_controller = remove_controller,
  add_device = add_device,
  update_device = update_device,
  remove_device = remove_device,
  save_device_action = save_device_action,
  remove_device_action = remove_device_action,
  control_device = control_device,
  learn_button = learn_button,
}
-- [/VERIFIED-GOLDEN]
