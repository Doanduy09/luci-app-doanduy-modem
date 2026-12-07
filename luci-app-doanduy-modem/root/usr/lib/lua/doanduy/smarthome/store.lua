-- [VERIFIED-GOLDEN: smarthome-mod-store-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
-- Scenario 06 (SmartHome) — Module 2/5: Zero-Leak Key Vault (chmod 600), LAN Snapshot & v2 Registry
local net = require("doanduy.smarthome.net_json")
local cjson = net.cjson
local read_file = net.read_file
local write_atomic = net.write_atomic
local trim = net.trim
local url_encode = net.url_encode
local http_get_json = net.http_get_json
local ok_ac, ac_ir = pcall(require, "ac_ir_protocols")

local S06_CFG_FILE  = os.getenv("DOANDUY_SMARTHOME_S06_FILE") or "/etc/duytv_s06_config.json"
local DEVICES_FILE  = os.getenv("DOANDUY_SMARTHOME_DEVICES_FILE") or "/etc/config/doanduy_smarthome.json"
local KEYS_FILE     = os.getenv("DOANDUY_SMARTHOME_KEYS_FILE") or "/etc/config/doanduy_smarthome_keys.json"
local JOURNAL_FILE  = os.getenv("DOANDUY_SMARTHOME_JOURNAL_FILE") or (DEVICES_FILE .. ".journal")
local HUB_DEV_FILE  = "/etc/duytv_lan_devices.json"
local HUB_HTTP      = net.resolve_hub_http and net.resolve_hub_http() or "http://127.0.0.1:8996"
local MESH_STS_FILE = "/tmp/auto_mesh_status.json"
local MESH_HOST_CACHE = "/tmp/doanduy_mesh_hosts_cache.json"

-- =============================================================================
-- ZERO-LEAK KEY VAULT & LAN SNAPSHOT
-- =============================================================================

local function inspect_file_state(path)
  local ok_fs, nfs = pcall(require, "nixio.fs")
  if ok_fs and nfs and nfs.lstat then
    local st, eno, emsg = nfs.lstat(path)
    if not st then
      if eno == 2 or tostring(emsg or ""):lower():find("no such file", 1, true) then
        return "absent", nil
      end
      return "unreadable", tostring(emsg or eno or "stat_error")
    end
  end
  local f, emsg, eno = io.open(path, "r")
  if not f then
    if eno == 2 or tostring(emsg or ""):lower():find("no such file", 1, true) then
      return "absent", nil
    end
    return "unreadable", tostring(emsg or eno or "open_error")
  end
  local raw = f:read("*a")
  f:close()
  if raw == nil then return "unreadable", "read_error" end
  return "present", raw
end

local function recover_pending_journal()
  local jstate, jraw = inspect_file_state(JOURNAL_FILE)
  if jstate == "absent" then return true, nil end
  if jstate ~= "present" or not jraw or trim(jraw) == "" then
    return false, "journal_corrupt"
  end
  local okj, j = pcall(cjson.decode, jraw)
  if not okj or type(j) ~= "table" or type(j.reg_json) ~= "string" or type(j.kv_json) ~= "string" then
    return false, "journal_corrupt"
  end
  local ok1 = pcall(write_atomic, KEYS_FILE, j.kv_json, "600")
  if not ok1 then return false, "journal_recovery_failed" end
  local ok2 = pcall(write_atomic, DEVICES_FILE, j.reg_json, "600")
  if not ok2 then return false, "journal_recovery_failed" end
  os.remove(JOURNAL_FILE)
  return true, nil
end

local function load_s06_cfg()
  local cfg = {
    ip = "192.168.1.130",
    mac = "20:f1:b2:fa:76:27",
    device_id = "a3fc144d9c06ae63b5bqj0",
    version = "3.5",
    local_key = "",
    control_type = 1,
    ac_brand = "lg2",
    ac_temp = 26,
    ir_codes = {},
  }
  local raw = read_file(S06_CFG_FILE)
  if raw and raw ~= "" then
    local ok, dec = pcall(cjson.decode, raw)
    if ok and type(dec) == "table" then
      for k, v in pairs(dec) do cfg[k] = v end
    end
  end
  if type(cfg.ir_codes) ~= "table" then cfg.ir_codes = {} end
  return cfg
end

local function load_key_vault_strict(readonly)
  if not readonly then
    local rok, rerr = recover_pending_journal()
    if not rok then return nil, rerr end
  end
  local kstate, raw = inspect_file_state(KEYS_FILE)
  if kstate == "absent" then
    return {}, nil
  end
  if kstate ~= "present" or not raw or trim(raw) == "" then
    return nil, "key_vault_corrupt"
  end
  local ok, dec = pcall(cjson.decode, raw)
  if not ok or type(dec) ~= "table" then
    return nil, "key_vault_corrupt"
  end
  -- Reject JSON arrays or non-string entries in key vault
  if dec[1] ~= nil then return nil, "key_vault_corrupt" end
  for k, v in pairs(dec) do
    if type(k) ~= "string" or type(v) ~= "string" then
      return nil, "key_vault_corrupt"
    end
  end
  return dec, nil
end

local function load_key_vault(readonly)
  local kv, err = load_key_vault_strict(readonly)
  if not kv then return {}, err end
  return kv, nil
end

local function save_key_vault(kv)
  if type(kv) ~= "table" then return false, "invalid_key_vault" end
  local ok, err = pcall(write_atomic, KEYS_FILE, cjson.encode(kv), "600")
  if not ok then return false, tostring(err or "key_vault_write_failed") end
  return true, nil
end

local function set_entity_key(entity_id, local_key)
  if not entity_id or entity_id == "" or not local_key or #local_key ~= 16 then return false, "invalid_key" end
  local kv, kerr = load_key_vault_strict()
  if not kv then return false, kerr or "key_vault_corrupt" end
  kv[entity_id] = local_key
  return save_key_vault(kv)
end

local function get_entity_key(entity_id, cfg)
  local kv, kerr = load_key_vault_strict()
  if kv and kv[entity_id] and #(kv[entity_id]) == 16 then return kv[entity_id] end
  if not kerr and entity_id == "s06_default" and cfg and #(cfg.local_key or "") == 16 then
    return cfg.local_key
  end
  return ""
end

local function read_lan_hosts()
  local hosts = {}
  local dl = read_file("/tmp/dhcp.leases") or ""
  for line in dl:gmatch("[^\r\n]+") do
    local _, mac, ip, hname = line:match("^(%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
    if ip and mac and ip:match("^192%.168%.%d+%.%d+$") and ip ~= "192.168.1.1" then
      hosts[ip] = { ip = ip, mac = mac:lower(), name = (hname ~= "*") and hname or "", online = false }
    end
  end
  local arp = read_file("/proc/net/arp") or ""
  for line in arp:gmatch("[^\r\n]+") do
    local ip, flags, mac = line:match("^(192%.168%.%d+%.%d+)%s+%S+%s+(%S+)%s+([%x:]+)")
    if ip and mac and mac ~= "00:00:00:00:00:00" and ip ~= "192.168.1.1" then
      local cur = hosts[ip] or { ip = ip, name = "" }
      cur.mac = mac:lower()
      cur.online = (flags == "0x2")
      hosts[ip] = cur
    end
  end
  local np = io.popen("ip -4 neigh show 2>/dev/null")
  if np then
    local nraw = np:read("*a") or ""
    np:close()
    for line in nraw:gmatch("[^\r\n]+") do
      local nip, nmac, nst = line:match("^(192%.168%.%d+%.%d+)%s+dev%s+%S+%s+lladdr%s+([%x:]+)%s+(%u+)")
      if not nip then
        nip, nst = line:match("^(192%.168%.%d+%.%d+)%s+dev%s+%S+%s+(%u+)")
      end
      if nip and nip ~= "192.168.1.1" and nst then
        local cur = hosts[nip] or { ip = nip, mac = "", name = "" }
        if nmac and nmac ~= "" then cur.mac = nmac:lower() end
        cur.neigh_state = nst
        if nst == "REACHABLE" or nst == "DELAY" or nst == "PROBE" or nst == "STALE" then
          cur.online = true
        elseif nst == "FAILED" or nst == "INCOMPLETE" then
          cur.online = false
        end
        hosts[nip] = cur
      end
    end
  end
  local mraw = read_file(MESH_STS_FILE)
  if mraw and mraw ~= "" then
    local okm, mst = pcall(cjson.decode, mraw)
    if okm and type(mst) == "table" and mst.role == "controller" and type(mst.peers) == "table" and #mst.peers > 0 then
      local now_s = os.time()
      local cached_raw = read_file(MESH_HOST_CACHE)
      local cached_tbl = nil
      if cached_raw and cached_raw ~= "" then
        local okc, cdec = pcall(cjson.decode, cached_raw)
        if okc and type(cdec) == "table" and tonumber(cdec.ts) and (now_s - tonumber(cdec.ts)) <= 12 and type(cdec.hosts) == "table" then
          cached_tbl = cdec.hosts
        end
      end
      if cached_tbl then
        for _, mh in ipairs(cached_tbl) do
          if type(mh) == "table" and mh.ip and not hosts[mh.ip] then
            hosts[mh.ip] = mh
          end
        end
      else
        local mesh_acc = {}
        local seen_peer_ips = {}
        for _, peer in ipairs(mst.peers) do
          local pip = trim(peer.ip)
          if pip ~= "" and not seen_peer_ips[pip] then
            seen_peer_ips[pip] = true
            local pm = http_get_json("http://" .. pip .. "/mesh_lan_hosts.json", 0.5)
            if type(pm) == "table" and type(pm.hosts) == "table" then
              local vlabel = trim(peer.model or "Router Phụ") .. " (" .. pip .. ")"
              for _, h in ipairs(pm.hosts) do
                if type(h) == "table" and type(h.ip) == "string" and net.is_private_lan_ip(h.ip, false) then
                  local entry = {
                    ip = h.ip,
                    mac = trim(h.mac):lower(),
                    name = trim(h.name),
                    online = (h.online == true),
                    via_node = vlabel,
                  }
                  mesh_acc[#mesh_acc + 1] = entry
                  if not hosts[h.ip] then
                    hosts[h.ip] = entry
                  elseif hosts[h.ip].via_node == nil then
                    -- Giữ host local nếu trùng ARP, nhưng nếu trên Router Phụ báo tên rõ hơn thì bổ sung
                    if hosts[h.ip].name == "" and entry.name ~= "" then hosts[h.ip].name = entry.name end
                  end
                end
              end
            end
          end
        end
        pcall(write_atomic, MESH_HOST_CACHE, cjson.encode({ ts = now_s, hosts = mesh_acc }), "600")
      end
    end
  end
  -- Gắn nhãn Router Phụ cho thiết bị đi qua cổng tunnel/WDS trên br-lan (vd r1lan_tun L2 bridge)
  local tun_ports = {}
  local lp = io.popen("ls /sys/class/net/br-lan/brif 2>/dev/null")
  if lp then
    for ifn in lp:lines() do
      local low = ifn:lower()
      if low:find("r1lan", 1, true) or low:find("tun", 1, true) or low:find("wds", 1, true) or low:match("%-sta%d*$") then
        local pno_s = trim(read_file("/sys/class/net/br-lan/brif/" .. ifn .. "/port_no") or "")
        local pno = tonumber((pno_s))
        if pno then tun_ports[pno] = ifn end
      end
    end
    lp:close()
  end
  if next(tun_ports) then
    local default_node = "Router Phụ"
    if mraw and mraw ~= "" then
      local okm2, mst2 = pcall(cjson.decode, mraw)
      if okm2 and type(mst2) == "table" and type(mst2.peers) == "table" and mst2.peers[1] then
        local p1 = mst2.peers[1]
        default_node = "Router Phụ" .. ((p1.model and p1.model ~= "" and p1.model ~= "Router Phụ") and (" (" .. p1.model .. ")") or "")
      end
    end
    local bm = io.popen("brctl showmacs br-lan 2>/dev/null")
    if bm then
      local tun_macs = {}
      for line in bm:lines() do
        local pnum, mmac, is_loc = line:match("^%s*(%d+)%s+([%x:]+)%s+(%S+)")
        if pnum and mmac and is_loc == "no" and tun_ports[tonumber(pnum)] then
          tun_macs[mmac:lower()] = true
        end
      end
      bm:close()
      for _, he in pairs(hosts) do
        local hm = (he.mac or ""):lower()
        if hm ~= "" and tun_macs[hm] and (not he.via_node or he.via_node == "") then
          he.via_node = default_node
        end
      end
    end
  end
  return hosts
end

-- =============================================================================
-- MULTI-CONTROLLER & MULTI-PROTOCOL STORE (v2, auto-migrates v1 cleanly)
-- =============================================================================

local function is_voice_speaker_host(h)
  if type(h) ~= "table" then return false end
  local hn = (h.name or ""):lower()
  local mac = (h.mac or ""):lower()
  if hn:find("phicomm", 1, true) or mac:match("^fc:7c:02:") then return true end
  return false
end

local function is_esp32_host(h)
  if type(h) ~= "table" then return false end
  local hn = (h.name or ""):lower()
  local mac = (h.mac or ""):lower()
  if hn:find("esp32", 1, true) then return true end
  if mac:match("^3c:0f:02:") then return true end
  return false
end

local function build_default_registry(cfg, lan_hosts)
  local br = cfg.ac_brand or "lg2"
  local label = (ok_ac and ac_ir.get_brand_info(br).label) or "LG Inverter (Chuẩn mới LG2)"
  local ctrls = {
    {
      id = "s06_default",
      kind = "tuya_ir",
      name = "Cục Hồng Ngoại S06 Pro",
      room = "Phòng ngủ",
      ip = cfg.ip or "192.168.1.130",
      mac = (cfg.mac or ""):lower(),
      device_id = cfg.device_id or "a3fc144d9c06ae63b5bqj0",
      control_type = tonumber(cfg.control_type) or 1,
      is_default = true,
    }
  }
  local esp_idx = 0
  for ip, h in pairs(lan_hosts) do
    if is_esp32_host(h) then
      esp_idx = esp_idx + 1
      local suf = (h.mac or ""):gsub(":", ""):sub(-6):upper()
      ctrls[#ctrls + 1] = {
        id = "esp32_" .. suf:lower(),
        kind = "esp32_voice",
        name = "Mạch Giọng Nói ESP32-C3 #" .. tostring(esp_idx) .. ((suf ~= "") and (" (" .. suf .. ")") or ""),
        room = (esp_idx == 1) and "Phòng ngủ" or "Phòng khách",
        ip = ip,
        mac = h.mac,
        port = 8995,
      }
    end
  end
  local devs = {
    {
      id = "ac_default_1",
      driver = "tuya_ir_ac",
      type = "ac",
      controller_id = "s06_default",
      name = "Máy lạnh " .. trim(label:match("^([^%(]+)") or "LG Inverter"),
      room = "Phòng ngủ",
      category = "ac",
      brand = br,
      brand_label = label,
      source = "builtin",
      state = {
        power = cfg.ac_power and true or false,
        temp = tonumber(cfg.ac_temp) or 26,
        mode = cfg.ac_mode or "cool",
        fan = cfg.ac_fan or "auto",
        swing = cfg.ac_swing and true or false,
      },
      buttons = {},
    }
  }
  return { version = 2, controllers = ctrls, devices = devs }
end

local function is_dense_list(t)
  if type(t) ~= "table" then return false end
  local cnt, max_k = 0, 0
  for k, _ in pairs(t) do
    if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
      return false
    end
    cnt = cnt + 1
    if k > max_k then max_k = k end
  end
  return max_k == cnt
end

local function is_str_or_nil(v) return v == nil or type(v) == "string" end
local function is_numlike_or_nil(v)
  if v == nil or type(v) == "number" then return true end
  if type(v) == "string" and tonumber(v) ~= nil then return true end
  return false
end

local function validate_controller_row(c)
  if type(c) ~= "table" then return false end
  if type(c.id) ~= "string" or trim(c.id) == "" then return false end
  for _, fk in ipairs({ "kind", "name", "room", "ip", "mac", "device_id" }) do
    if not is_str_or_nil(c[fk]) then return false end
  end
  if not is_numlike_or_nil(c.control_type) or not is_numlike_or_nil(c.port) then return false end
  if c.is_default ~= nil and type(c.is_default) ~= "boolean" then return false end
  return true
end

local function validate_device_row(d)
  if type(d) ~= "table" then return false end
  if type(d.id) ~= "string" or trim(d.id) == "" then return false end
  for _, fk in ipairs({ "name", "driver", "type", "controller_id", "room", "category", "brand", "brand_label", "source", "local_key", "ip", "mac", "device_id", "dp", "irdb_path", "catalog_id", "category_label" }) do
    if not is_str_or_nil(d[fk]) then return false end
  end
  if not is_numlike_or_nil(d.port) then return false end
  for _, tk in ipairs({ "state", "buttons", "actions", "capabilities", "meta" }) do
    if d[tk] ~= nil and type(d[tk]) ~= "table" then return false end
  end
  if type(d.actions) == "table" then
    for _, act in pairs(d.actions) do
      if type(act) ~= "table" then return false end
    end
  end
  if type(d.buttons) == "table" then
    for _, btn in pairs(d.buttons) do
      if type(btn) ~= "table" and type(btn) ~= "string" then return false end
    end
  end
  return true
end

local function make_corrupt_reg(code, msg)
  return {
    version = 2, controllers = {}, devices = {},
    _corrupt = true, _error = code or "registry_corrupt",
    _message = msg or "Tệp cấu hình SmartHome bị lỗi định dạng hoặc không đọc được — đã khóa ghi đè để bảo toàn dữ liệu gốc!",
  }, (code or "registry_corrupt")
end

local function load_registry(cfg, lan_hosts, readonly)
  if not readonly then
    local rok, rerr = recover_pending_journal()
    if not rok then
      return make_corrupt_reg(rerr or "journal_recovery_failed", "Nhật ký giao dịch SmartHome chưa thể phục hồi — đã khóa ghi đè!")
    end
  end
  local fstate, raw = inspect_file_state(DEVICES_FILE)
  local kv, kerr = load_key_vault_strict(readonly)
  if fstate == "absent" then
    local seeded = build_default_registry(cfg, lan_hosts)
    if not readonly then
      if kv and not kerr and #(cfg.local_key or "") == 16 and not kv["s06_default"] then
        set_entity_key("s06_default", cfg.local_key)
      end
      pcall(write_atomic, DEVICES_FILE, cjson.encode(seeded), "600")
    end
    return seeded, nil
  end
  if fstate ~= "present" or not raw or trim(raw) == "" then
    return make_corrupt_reg("registry_corrupt", "Tệp cấu hình SmartHome không đọc được hoặc bị rỗng — đã khóa ghi đè để bảo toàn dữ liệu gốc!")
  end
  local ok, dec = pcall(cjson.decode, raw)
  if not ok or type(dec) ~= "table" then
    return make_corrupt_reg("registry_corrupt", "Tệp cấu hình SmartHome bị lỗi định dạng JSON — đã khóa ghi đè để bảo toàn dữ liệu gốc!")
  end
  -- Reject top-level JSON array
  if dec[1] ~= nil then
    return make_corrupt_reg("registry_corrupt", "Tệp cấu hình SmartHome phải là JSON object — đã khóa ghi đè!")
  end
  -- Support legacy empty object {} explicitly WITHOUT seeding defaults over an existing file
  if next(dec) == nil then
    return { version = 2, controllers = {}, devices = {} }, nil
  end
  if dec.version ~= nil and (type(dec.version) ~= "number" or dec.version < 1 or math.floor(dec.version) ~= dec.version) then
    return make_corrupt_reg("registry_corrupt", "Trường version trong cấu hình SmartHome không hợp lệ — đã khóa ghi đè!")
  end
  if dec.devices == nil or not is_dense_list(dec.devices) then
    return make_corrupt_reg("registry_corrupt", "Danh sách devices SmartHome không hợp lệ (không phải mảng đặc) — đã khóa ghi đè!")
  end
  if dec.controllers ~= nil and not is_dense_list(dec.controllers) then
    return make_corrupt_reg("registry_corrupt", "Danh sách controllers SmartHome không hợp lệ (không phải mảng đặc) — đã khóa ghi đè!")
  end
  if dec.controllers == nil then
    dec.controllers = {}
  end
  -- Validate every controller & device row BEFORE any normalization (never crash on scalar rows or silently overwrite maps)
  for i = 1, #dec.controllers do
    if not validate_controller_row(dec.controllers[i]) then
      return make_corrupt_reg("registry_corrupt", "Phần tử controller #" .. tostring(i) .. " không hợp lệ — đã khóa ghi đè để bảo toàn dữ liệu gốc!")
    end
  end
  for i = 1, #dec.devices do
    if not validate_device_row(dec.devices[i]) then
      return make_corrupt_reg("registry_corrupt", "Phần tử device #" .. tostring(i) .. " không hợp lệ — đã khóa ghi đè để bảo toàn dữ liệu gốc!")
    end
  end

  local changed = false
  -- Auto-discover any new ESP32 voice pucks not yet registered
  local known_macs = {}
  for _, c in ipairs(dec.controllers) do
    if c.mac and c.mac ~= "" then known_macs[c.mac:lower()] = true end
  end
  for ip, h in pairs(lan_hosts) do
    if is_esp32_host(h) and h.mac ~= "" and not known_macs[h.mac:lower()] then
      known_macs[h.mac:lower()] = true
      local suf = h.mac:gsub(":", ""):sub(-6):upper()
      dec.controllers[#dec.controllers + 1] = {
        id = "esp32_" .. suf:lower(),
        kind = "esp32_voice",
        name = "Mạch Giọng Nói ESP32-C3 (" .. suf .. ")",
        room = "Phòng khách",
        ip = ip,
        mac = h.mac,
      }
      changed = true
    end
  end
  for _, d in ipairs(dec.devices) do
    d.name = trim(d.name)
    if not d.driver then
      d.driver = (d.type == "ac") and "tuya_ir_ac" or "tuya_ir_remote"
      changed = true
    end
    if (d.driver == "tuya_ir_ac" or d.driver == "tuya_ir_remote" or d.driver == "custom_ir") and not d.controller_id then
      d.controller_id = "s06_default"
      changed = true
    end
    if d.local_key and d.local_key ~= "" then
      if not readonly and not kerr then
        local sok = set_entity_key(d.id, d.local_key)
        if sok then
          d.local_key = nil
          changed = true
        end
      end
    end
  end
  if changed and not readonly then pcall(write_atomic, DEVICES_FILE, cjson.encode(dec), "600") end
  return dec, nil
end

local function save_registry(reg)
  if type(reg) ~= "table" or reg._corrupt then
    return false, "registry_corrupt"
  end
  local ok, err = pcall(write_atomic, DEVICES_FILE, cjson.encode({ version = 2, controllers = reg.controllers or {}, devices = reg.devices or {} }), "600")
  if not ok then return false, tostring(err or "registry_write_failed") end
  return true, nil
end

local function commit_registry_and_keys(reg, next_kv, prev_kv)
  if type(reg) ~= "table" or reg._corrupt then
    return false, "registry_corrupt"
  end
  if type(next_kv) ~= "table" then
    return false, "key_vault_corrupt"
  end
  local rok, rerr = recover_pending_journal()
  if not rok then return false, rerr end
  local reg_json = cjson.encode({ version = 2, controllers = reg.controllers or {}, devices = reg.devices or {} })
  local kv_json = cjson.encode(next_kv)
  local j_ok = pcall(write_atomic, JOURNAL_FILE, cjson.encode({ reg_json = reg_json, kv_json = kv_json }), "600")
  if not j_ok then
    return false, "journal_write_failed"
  end
  local kv_ok = pcall(write_atomic, KEYS_FILE, kv_json, "600")
  if not kv_ok then
    os.remove(JOURNAL_FILE)
    return false, "key_vault_write_failed"
  end
  local reg_ok = pcall(write_atomic, DEVICES_FILE, reg_json, "600")
  if not reg_ok then
    if type(prev_kv) == "table" then
      local rb_ok = pcall(write_atomic, KEYS_FILE, cjson.encode(prev_kv), "600")
      if rb_ok then
        os.remove(JOURNAL_FILE)
      end
    end
    return false, "registry_write_failed"
  end
  os.remove(JOURNAL_FILE)
  return true, nil
end

local function find_controller(reg, cid)
  for _, c in ipairs(reg.controllers or {}) do
    if c.id == cid then return c end
  end
  return (reg.controllers or {})[1]
end

local function heal_controller_ip(ctrl, lan_hosts, cfg)
  local tgt_mac = trim(ctrl.mac or ""):lower()
  if tgt_mac ~= "" then
    for ip, h in pairs(lan_hosts) do
      if (h.mac or ""):lower() == tgt_mac then
        ctrl.ip = ip
        break
      end
    end
  end
  local lkey = get_entity_key(ctrl.id, cfg)
  return ctrl.ip, ctrl.device_id, lkey, tonumber(ctrl.control_type) or 1
end

-- =============================================================================
-- VOICE HUB SYNC & PUBLIC VIEW SANITIZER (Zero-Leak)
-- =============================================================================

local function sync_primary_cfg(patch)
  local cfg = load_s06_cfg()
  for k, v in pairs(patch) do cfg[k] = v end
  write_atomic(S06_CFG_FILE, cjson.encode(cfg), "600")
  if patch.ac_brand then
    http_get_json(HUB_HTTP .. "/s06/brand?brand=" .. url_encode(patch.ac_brand), 2)
  end
end

local function read_lan_tvs()
  local tvs = {}
  local raw = read_file(HUB_DEV_FILE)
  if raw and raw ~= "" then
    local ok, dec = pcall(cjson.decode, raw)
    if ok and type(dec) == "table" then
      for _, tv in ipairs(dec) do
        local mac = (tv.mac or ""):lower()
        local nm = (tv.name or ""):lower()
        if not mac:match("^fc:7c:02:") and not nm:find("phicomm", 1, true) then
          tvs[#tvs + 1] = { id = tv.id, name = tv.name, brand = tv.brand, ip = tv.ip }
        end
      end
    end
  end
  return tvs
end

local function build_public_controllers(reg, cfg, lan_hosts, probe_primary, readonly)
  local kv = load_key_vault(readonly)
  local hub_st = probe_primary and http_get_json(HUB_HTTP .. "/s06/status?probe=1", 2) or nil
  local voice_st = probe_primary and http_get_json(HUB_HTTP .. "/status", 2) or nil
  local now_s = (type(voice_st) == "table" and tonumber(voice_st.now_s)) or os.time()
  if type(voice_st) == "table" and type(voice_st.esp32_clients) == "table" then
    local known_ips, known_macs = {}, {}
    for _, c in ipairs(reg.controllers or {}) do
      if c.ip and c.ip ~= "" then known_ips[c.ip] = true end
      if c.mac and c.mac ~= "" then known_macs[c.mac:lower()] = true end
    end
    local added = false
    for vip, _ in pairs(voice_st.esp32_clients) do
      local he = lan_hosts[vip]
      local vmac = (he and he.mac or ""):lower()
      if not known_ips[vip] and (vmac == "" or not known_macs[vmac]) then
        local suf = (vmac ~= "" and vmac:gsub(":", ""):sub(-6):upper()) or vip:match("%.(%d+)$") or "UDP"
        local vname = is_voice_speaker_host(he) and ("Loa & Micro Phicomm R1 (" .. suf .. ")") or ("Mạch Giọng Nói ESP32-C3 (" .. suf .. ")")
        reg.controllers[#reg.controllers + 1] = {
          id = "esp32_" .. suf:lower(),
          kind = "esp32_voice",
          name = vname,
          room = "Phòng ngủ",
          ip = vip,
          mac = vmac,
          port = 8995,
        }
        known_ips[vip] = true
        if vmac ~= "" then known_macs[vmac] = true end
        added = true
      end
    end
    if added and not readonly and not reg._corrupt then save_registry(reg) end
  end
  local out = {}
  for _, c in ipairs(reg.controllers or {}) do
    local ip = c.ip or ""
    local mac = (c.mac or ""):lower()
    local h_entry = (ip ~= "" and lan_hosts[ip]) or nil
    if not h_entry and mac ~= "" then
      for hip, h in pairs(lan_hosts) do
        if (h.mac or ""):lower() == mac then ip = hip; h_entry = h; break end
      end
    elseif h_entry and mac ~= "" and (h_entry.mac or "") ~= "" and h_entry.mac:lower() ~= mac then
      for hip, h in pairs(lan_hosts) do
        if (h.mac or ""):lower() == mac then ip = hip; h_entry = h; break end
      end
    end
    local has_key = (kv[c.id] and #kv[c.id] == 16) or (c.id == "s06_default" and #(cfg.local_key or "") == 16)
    local item = {
      id = c.id,
      kind = c.kind or "tuya_ir",
      name = c.name or c.id,
      room = c.room or "Phòng khách",
      ip = ip,
      mac = mac,
      device_id = c.device_id or "",
      control_type = tonumber(c.control_type) or 1,
      has_key = has_key and true or false,
      via_node = (h_entry and h_entry.via_node) or nil,
      online = (h_entry and h_entry.online) and true or false,
      live_ok = (h_entry and h_entry.online) and true or false,
      is_default = c.is_default and true or false,
    }
    if item.kind == "esp32_voice" then
      local vc = (type(voice_st) == "table" and type(voice_st.esp32_clients) == "table" and ip ~= "") and voice_st.esp32_clients[ip] or nil
      local ago = (vc and tonumber(vc.last_seen_s) and tonumber(vc.last_seen_s) > 0) and math.max(0, now_s - tonumber(vc.last_seen_s)) or nil
      local voice_active = (ago ~= nil and ago <= 180)
      item.voice_active = voice_active
      item.online = voice_active or item.online
      item.live_ok = item.online
      item.last_seen_ago_s = ago
      item.pings = vc and tonumber(vc.pings) or 0
      item.packets = vc and tonumber(vc.packets) or 0
      item.last_text = (vc and type(vc.last_text) == "string") and vc.last_text or ""
      if voice_active then
        item.status_label = "Đang hoạt động • Đang nghe"
      elseif item.online then
        item.status_label = "Đang hoạt động • Wi-Fi LAN OK"
      else
        item.status_label = "Ngắt kết nối / Tắt nguồn"
      end
    else
      if c.id == "s06_default" and type(hub_st) == "table" and hub_st.ip then
        item.ip = hub_st.ip
        item.live_ok = hub_st.live_ok and true or false
        item.online = item.live_ok or item.online
        item.ac_brand = hub_st.ac_brand
        if type(hub_st.dps) == "table" then
          local t = tonumber(hub_st.dps["101"] or hub_st.dps["1"])
          local hum = tonumber(hub_st.dps["102"] or hub_st.dps["2"])
          if t then item.temp_c = tonumber(string.format("%.1f", (t > 80) and (t / 10.0) or t)) end
          if hum then item.humidity = math.floor(hum) end
        end
      end
      item.status_label = item.live_ok and "Đang hoạt động • LAN OK" or (item.online and "Đã kết nối Wi-Fi" or "Ngắt kết nối")
    end
    out[#out + 1] = item
  end
  return out, (type(voice_st) == "table" or type(hub_st) == "table"), voice_st
end

return {
  S06_CFG_FILE = S06_CFG_FILE,
  DEVICES_FILE = DEVICES_FILE,
  KEYS_FILE = KEYS_FILE,
  HUB_DEV_FILE = HUB_DEV_FILE,
  HUB_HTTP = HUB_HTTP,
  load_s06_cfg = load_s06_cfg,
  load_key_vault = load_key_vault,
  load_key_vault_strict = load_key_vault_strict,
  save_key_vault = save_key_vault,
  set_entity_key = set_entity_key,
  get_entity_key = get_entity_key,
  read_lan_hosts = read_lan_hosts,
  is_esp32_host = is_esp32_host,
  is_voice_speaker_host = is_voice_speaker_host,
  build_default_registry = build_default_registry,
  load_registry = load_registry,
  save_registry = save_registry,
  commit_registry_and_keys = commit_registry_and_keys,
  recover_pending_journal = recover_pending_journal,
  find_controller = find_controller,
  heal_controller_ip = heal_controller_ip,
  sync_primary_cfg = sync_primary_cfg,
  read_lan_tvs = read_lan_tvs,
  build_public_controllers = build_public_controllers,
}
-- [/VERIFIED-GOLDEN]
