-- [VERIFIED-GOLDEN: smarthome-mod-store-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
-- Scenario 06 (SmartHome) — Module 2/5: Zero-Leak Key Vault (chmod 600), LAN Snapshot & v2 Registry
local net = require("doanduy.smarthome.net_json")
local cjson = net.cjson
local read_file = net.read_file
local fsync_path = net.fsync_path
local write_atomic = net.write_atomic
local trim = net.trim
local url_encode = net.url_encode
local http_get_json = net.http_get_json
local ok_ac, ac_ir = pcall(require, "ac_ir_protocols")

local S06_CFG_FILE  = os.getenv("DOANDUY_SMARTHOME_S06_FILE") or "/etc/duytv_s06_config.json"
local DEVICES_FILE  = os.getenv("DOANDUY_SMARTHOME_DEVICES_FILE") or "/etc/config/doanduy_smarthome.json"
local KEYS_FILE     = os.getenv("DOANDUY_SMARTHOME_KEYS_FILE") or "/etc/config/doanduy_smarthome_keys.json"
local JOURNAL_FILE  = os.getenv("DOANDUY_SMARTHOME_JOURNAL_FILE") or (DEVICES_FILE .. ".journal")
local COMMIT_FILE   = JOURNAL_FILE .. ".commit"
local HUB_DEV_FILE  = "/etc/duytv_lan_devices.json"
local HUB_HTTP      = net.resolve_hub_http and net.resolve_hub_http() or "http://127.0.0.1:8996"
local MESH_STS_FILE = "/tmp/auto_mesh_status.json"
local MESH_HOST_CACHE = "/tmp/doanduy_mesh_hosts_cache.json"

-- =============================================================================
-- ZERO-LEAK KEY VAULT & LAN SNAPSHOT
-- =============================================================================

local function inspect_file_state(path)
  local ok_nx, nx = pcall(require, "nixio")
  local enoent = (ok_nx and nx and nx.const and tonumber(nx.const.ENOENT)) or 2
  local ok_fs, nfs = pcall(require, "nixio.fs")
  if ok_fs and nfs and (nfs.lstat or nfs.stat) then
    local stat_fn = nfs.lstat or nfs.stat
    local st, eno, emsg = stat_fn(path)
    if not st then
      if tonumber(eno) == enoent then
        return "absent", nil
      end
      return "unreadable", tostring(emsg or eno or "stat_error")
    end
  end
  local f, emsg, eno = io.open(path, "r")
  if not f then
    if tonumber(eno) == enoent then
      return "absent", nil
    end
    return "unreadable", tostring(emsg or eno or "open_error")
  end
  local raw = f:read("*a")
  f:close()
  if raw == nil then return "unreadable", "read_error" end
  return "present", raw
end

local function remove_file_durable(path)
  local rm_ok = os.remove(path)
  if not rm_ok and inspect_file_state(path) ~= "absent" then
    return false
  end
  local dir = path:match("^(.+)/[^/]+$") or "."
  if fsync_path and not fsync_path(dir) then
    return false
  end
  return true
end

local function restore_targets_from_undo(j)
  if j.has_kv == true then
    if j.prev_kv_absent == true then
      if not remove_file_durable(KEYS_FILE) then return false, "journal_recovery_failed" end
    else
      if type(j.prev_kv_json) ~= "string" then return false, "journal_corrupt" end
      local ok1 = pcall(write_atomic, KEYS_FILE, j.prev_kv_json, "600")
      if not ok1 then return false, "journal_recovery_failed" end
    end
  end
  if j.has_reg == true then
    if j.prev_reg_absent == true then
      if not remove_file_durable(DEVICES_FILE) then return false, "journal_recovery_failed" end
    else
      if type(j.prev_reg_json) ~= "string" then return false, "journal_corrupt" end
      local ok2 = pcall(write_atomic, DEVICES_FILE, j.prev_reg_json, "600")
      if not ok2 then return false, "journal_recovery_failed" end
    end
  end
  if j.has_s06 == true then
    if j.prev_s06_absent == true then
      if not remove_file_durable(S06_CFG_FILE) then return false, "journal_recovery_failed" end
    else
      if type(j.prev_s06_json) ~= "string" then return false, "journal_corrupt" end
      local ok3 = pcall(write_atomic, S06_CFG_FILE, j.prev_s06_json, "600")
      if not ok3 then return false, "journal_recovery_failed" end
    end
  end
  return true, nil
end

local function recover_pending_journal()
  local jstate, jraw = inspect_file_state(JOURNAL_FILE)
  local cstate, craw = inspect_file_state(COMMIT_FILE)
  if jstate == "unreadable" or cstate == "unreadable" then
    return false, "journal_corrupt"
  end
  if jstate == "absent" and cstate == "absent" then
    return true, nil
  end
  local j_dir = JOURNAL_FILE:match("^(.+)/[^/]+$") or "."
  if cstate == "present" then
    -- Explicit separate COMMIT_FILE disposition: targets are already committed; NEVER roll back!
    if not craw or trim(craw) == "" then return false, "journal_corrupt" end
    local okc, c = pcall(cjson.decode, craw)
    if not okc or type(c) ~= "table" or c.state ~= "committed" then
      return false, "journal_corrupt"
    end
    if jstate == "present" then
      if not jraw or trim(jraw) == "" then return false, "journal_corrupt" end
      local okj, j = pcall(cjson.decode, jraw)
      if not okj or type(j) ~= "table" then return false, "journal_corrupt" end
      if j.tx ~= nil and c.tx ~= nil and tostring(j.tx) ~= tostring(c.tx) then
        return false, "journal_corrupt"
      end
      if fsync_path then pcall(fsync_path, j_dir) end
      -- Retire JOURNAL_FILE FIRST while COMMIT_FILE still stands on disk, then retire COMMIT_FILE!
      if not remove_file_durable(JOURNAL_FILE) then
        return false, "journal_recovery_failed"
      end
    end
    if not remove_file_durable(COMMIT_FILE) then
      return false, "journal_recovery_failed"
    end
    return true, nil
  end
  -- COMMIT_FILE is positively absent and JOURNAL_FILE is present
  if jstate ~= "present" or not jraw or trim(jraw) == "" then
    return false, "journal_corrupt"
  end
  local okj, j = pcall(cjson.decode, jraw)
  if not okj or type(j) ~= "table" then
    return false, "journal_corrupt"
  end
  if j.mode == "committed" then
    -- Legacy single-file committed marker compatibility: remove without rolling back!
    if not remove_file_durable(JOURNAL_FILE) then
      return false, "journal_recovery_failed"
    end
    return true, nil
  elseif j.mode == "undo" then
    -- Immutable UNDO journal with no COMMIT_FILE: restore exact pre-mutation state cleanly!
    local rok, rerr = restore_targets_from_undo(j)
    if not rok then return false, rerr end
  elseif type(j.reg_json) == "string" and type(j.kv_json) == "string" then
    -- Legacy REDO journal compatibility
    local ok1 = pcall(write_atomic, KEYS_FILE, j.kv_json, "600")
    if not ok1 then return false, "journal_recovery_failed" end
    local ok2 = pcall(write_atomic, DEVICES_FILE, j.reg_json, "600")
    if not ok2 then return false, "journal_recovery_failed" end
  else
    return false, "journal_corrupt"
  end
  if not remove_file_durable(JOURNAL_FILE) then
    return false, "journal_recovery_failed"
  end
  return true, nil
end

local function has_unresolved_journal()
  local js = inspect_file_state(JOURNAL_FILE)
  local cs = inspect_file_state(COMMIT_FILE)
  return (js ~= "absent" or cs ~= "absent")
end

local function make_default_s06_cfg()
  return {
    ip = "",
    mac = "",
    device_id = "",
    version = "3.5",
    local_key = "",
    control_type = 1,
    ac_brand = "lg2",
    ac_temp = 26,
    ir_codes = {},
  }
end

-- N17: Strict transactional S06 loader — rejects non-object JSON (including `[]`) BEFORE cjson.decode,
-- uses numeric ENOENT via nixio.fs, and seeds defaults ONLY when S06_CFG_FILE is positively confirmed absent!
local function load_s06_cfg()
  local fstate, raw = inspect_file_state(S06_CFG_FILE)
  if fstate == "absent" then
    return make_default_s06_cfg(), nil
  end
  if fstate ~= "present" or raw == nil then
    return nil, "io_error"
  end
  local trimmed = trim(raw)
  if trimmed == "" or trimmed:sub(1, 1) ~= "{" then
    return nil, "parse_error"
  end
  local ok, dec = pcall(cjson.decode, trimmed)
  if not ok or type(dec) ~= "table" or dec[1] ~= nil then
    return nil, "parse_error"
  end
  local cfg = make_default_s06_cfg()
  for k, v in pairs(dec) do cfg[k] = v end
  if type(cfg.ir_codes) ~= "table" then cfg.ir_codes = {} end
  return cfg, nil
end

local function load_key_vault_strict(readonly)
  if not readonly then
    local rok, rerr = recover_pending_journal()
    if not rok then return nil, rerr end
  elseif has_unresolved_journal() then
    return nil, "journal_pending"
  end
  local kstate, raw = inspect_file_state(KEYS_FILE)
  if kstate == "absent" then
    return {}, nil
  end
  if kstate ~= "present" or not raw then
    return nil, "key_vault_corrupt"
  end
  local trimmed = trim(raw)
  if trimmed == "" or trimmed:sub(1, 1) ~= "{" then
    return nil, "key_vault_corrupt"
  end
  local ok, dec = pcall(cjson.decode, trimmed)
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

local function get_entity_key(entity_id, cfg, readonly)
  local kv, kerr = load_key_vault_strict(readonly)
  if kv and kv[entity_id] and #(kv[entity_id]) == 16 then return kv[entity_id] end
  if not kerr and entity_id == "s06_default" and cfg and #(cfg.local_key or "") == 16 then
    return cfg.local_key
  end
  return ""
end

local function read_lan_hosts()
  local hosts = {}
  local function is_private_lan_ip_local(ip)
    local a, b, c, d = tostring(ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
    a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
    if not (a and b and c and d) or a > 255 or b > 255 or c > 255 or d > 255 then return false end
    if a == 10 then return true end
    if a == 172 and b >= 16 and b <= 31 then return true end
    if a == 192 and b == 168 then return true end
    return false
  end
  local self_ips = { ["192.168.1.1"] = true }
  local lan_dev = "br-lan"
  local dp = io.popen("uci -q get network.lan.device 2>/dev/null || uci -q get network.lan.ifname 2>/dev/null")
  if dp then
    local dv = (dp:read("*l") or ""):match("^(%S+)")
    dp:close()
    if dv and dv ~= "" then lan_dev = dv end
  end
  local ip_p = io.popen("ip -4 -o addr show 2>/dev/null")
  if ip_p then
    for ln in (ip_p:read("*a") or ""):gmatch("[^\r\n]+") do
      local dv, addr = ln:match("^%d+:%s+(%S+)%s+inet%s+(%d+%.%d+%.%d+%.%d+)/")
      if addr and dv == lan_dev then self_ips[addr] = true end
    end
    ip_p:close()
  end
  local function is_lan_dev(dv)
    if not dv or dv == "" then return false end
    if dv == lan_dev or dv == "br-lan" then return true end
    return dv:match("^" .. lan_dev:gsub("([^%w])", "%%%1") .. "%.") ~= nil
  end
  local dl = read_file("/tmp/dhcp.leases") or ""
  for line in dl:gmatch("[^\r\n]+") do
    local _, mac, ip, hname = line:match("^(%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
    if ip and mac and is_private_lan_ip_local(ip) and not self_ips[ip] then
      hosts[ip] = { ip = ip, mac = mac:lower(), name = (hname ~= "*") and hname or "", online = false }
    end
  end
  local arp = read_file("/proc/net/arp") or ""
  for line in arp:gmatch("[^\r\n]+") do
    local ip, flags, mac, adev = line:match("^(%d+%.%d+%.%d+%.%d+)%s+%S+%s+(%S+)%s+([%x:]+)%s+%S+%s+(%S+)")
    if ip and mac and mac ~= "00:00:00:00:00:00" and is_private_lan_ip_local(ip) and not self_ips[ip] and is_lan_dev(adev) then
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
      local nip, ndev, nmac, nst = line:match("^(%d+%.%d+%.%d+%.%d+)%s+dev%s+(%S+)%s+lladdr%s+([%x:]+)%s+(%u+)")
      if not nip then
        nip, ndev, nst = line:match("^(%d+%.%d+%.%d+%.%d+)%s+dev%s+(%S+)%s+(%u+)")
      end
      if nip and is_private_lan_ip_local(nip) and not self_ips[nip] and is_lan_dev(ndev) and nst then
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
  cfg = type(cfg) == "table" and cfg or {}
  local br = cfg.ac_brand or "lg2"
  local label = (ok_ac and ac_ir.get_brand_info(br).label) or "LG Inverter (Chuẩn mới LG2)"
  local ctrls = {
    {
      id = "s06_default",
      kind = "tuya_ir",
      name = "Cục Hồng Ngoại S06 Pro",
      room = "Phòng ngủ",
      ip = cfg.ip or "",
      mac = (cfg.mac or ""):lower(),
      device_id = cfg.device_id or "",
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

local function dedupe_device_buttons(d)
  if type(d) ~= "table" or type(d.buttons) ~= "table" then return false end
  local reserved, used_ids = {}, {}
  for _, b in ipairs(d.buttons) do
    if type(b) == "table" then
      local bid = trim(b.id or "")
      if bid ~= "" then reserved[bid] = true end
    end
  end
  local changed = false
  for idx, b in ipairs(d.buttons) do
    if type(b) == "table" then
      local base = trim(b.id or "")
      if base == "" then
        base = "k_" .. tostring(idx)
        changed = true
      end
      if not used_ids[base] then
        -- Preserve the first button's conventional alias (power, vol_up, vol_down, mute, etc.)!
        if b.id ~= base then b.id = base; changed = true end
        used_ids[base] = true
        reserved[base] = true
      else
        local n = 2
        local cand = base .. "_" .. tostring(n)
        while used_ids[cand] or reserved[cand] do
          n = n + 1
          cand = base .. "_" .. tostring(n)
        end
        b.id = cand
        used_ids[cand] = true
        reserved[cand] = true
        changed = true
      end
    end
  end
  return changed
end

local DEVICE_HEAL_URL_FIELDS = {
  "on_url", "off_url", "status_url", "web_url", "url", "stream_url", "snapshot_url", "rtsp_url",
}

local function rewrite_url_host_ip(u, old_ip, new_ip)
  if type(u) ~= "string" or u == "" or old_ip == "" or new_ip == "" or old_ip == new_ip then
    return u, false
  end
  local esc_old = old_ip:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
  local rep_new = new_ip:gsub("%%", "%%%%")
  local out, n1 = u:gsub("^(https?://[^/@%?#]*@)" .. esc_old .. "([:/%?#])", "%1" .. rep_new .. "%2", 1)
  if n1 == 0 then
    out, n1 = u:gsub("^(https?://[^/@%?#]*@)" .. esc_old .. "$", "%1" .. rep_new, 1)
  end
  if n1 == 0 then
    out, n1 = u:gsub("^(https?://)" .. esc_old .. "([:/%?#])", "%1" .. rep_new .. "%2", 1)
  end
  if n1 == 0 then
    out, n1 = u:gsub("^(https?://)" .. esc_old .. "$", "%1" .. rep_new, 1)
  end
  if n1 == 0 then
    out, n1 = u:gsub("^(rtsps?://[^/@%?#]*@)" .. esc_old .. "([:/%?#])", "%1" .. rep_new .. "%2", 1)
  end
  if n1 == 0 then
    out, n1 = u:gsub("^(rtsps?://[^/@%?#]*@)" .. esc_old .. "$", "%1" .. rep_new, 1)
  end
  if n1 == 0 then
    out, n1 = u:gsub("^(rtsps?://)" .. esc_old .. "([:/%?#])", "%1" .. rep_new .. "%2", 1)
  end
  if n1 == 0 then
    out, n1 = u:gsub("^(rtsps?://)" .. esc_old .. "$", "%1" .. rep_new, 1)
  end
  return out, (n1 > 0)
end

local function extract_url_host_ip(u)
  if type(u) ~= "string" or u == "" then return "" end
  local ip = u:match("^https?://[^/@%?#]*@(%d+%.%d+%.%d+%.%d+)[:/%?#]")
    or u:match("^https?://[^/@%?#]*@(%d+%.%d+%.%d+%.%d+)$")
    or u:match("^https?://(%d+%.%d+%.%d+%.%d+)[:/%?#]")
    or u:match("^https?://(%d+%.%d+%.%d+%.%d+)$")
    or u:match("^rtsps?://[^/@%?#]*@(%d+%.%d+%.%d+%.%d+)[:/%?#]")
    or u:match("^rtsps?://[^/@%?#]*@(%d+%.%d+%.%d+%.%d+)$")
    or u:match("^rtsps?://(%d+%.%d+%.%d+%.%d+)[:/%?#]")
    or u:match("^rtsps?://(%d+%.%d+%.%d+%.%d+)$")
  if ip and net.is_private_lan_ip(ip, false) then return ip end
  return ""
end

local function heal_device_ip(dev, lan_hosts)
  if type(dev) ~= "table" or type(lan_hosts) ~= "table" then return false end
  local tgt_mac = trim(dev.mac or ""):lower()
  if tgt_mac == "" or tgt_mac == "00:00:00:00:00:00" then return false end
  local cur_ip = trim(dev.ip or "")
  local url_ip = ""
  if cur_ip == "" then
    for _, uf in ipairs(DEVICE_HEAL_URL_FIELDS) do
      url_ip = extract_url_host_ip(dev[uf])
      if url_ip ~= "" then break end
    end
    if url_ip == "" and type(dev.actions) == "table" then
      for _, act in ipairs(dev.actions) do
        if type(act) == "table" then
          local aip = trim(act.ip or "")
          if aip ~= "" and net.is_private_lan_ip(aip, false) then url_ip = aip; break end
          url_ip = extract_url_host_ip(act.url)
          if url_ip ~= "" then break end
        end
      end
    end
  end
  local cur_entry = (cur_ip ~= "" and type(lan_hosts[cur_ip]) == "table") and lan_hosts[cur_ip] or nil
  if cur_entry and trim(cur_entry.mac or ""):lower() == tgt_mac and cur_entry.online == true then
    return false
  end
  local best_ip = nil
  local best_online = false
  for k, h in pairs(lan_hosts) do
    if type(h) == "table" and trim(h.mac or ""):lower() == tgt_mac then
      local cand_ip = (type(k) == "string" and k:match("^%d+%.%d+%.%d+%.%d+$")) and k or trim(h.ip or "")
      if cand_ip ~= "" and net.is_private_lan_ip(cand_ip, false) then
        local is_on = (h.online == true)
        if not best_ip or (is_on and not best_online) then
          best_ip = cand_ip
          best_online = is_on
        end
      end
    end
  end
  if not best_ip or best_ip == "" or best_ip == cur_ip then
    return false
  end
  local old_ip = (cur_ip ~= "") and cur_ip or url_ip
  dev.ip = best_ip
  if old_ip ~= "" and old_ip ~= best_ip then
    for _, uf in ipairs(DEVICE_HEAL_URL_FIELDS) do
      if type(dev[uf]) == "string" and dev[uf] ~= "" then
        dev[uf] = rewrite_url_host_ip(dev[uf], old_ip, best_ip)
      end
    end
    if type(dev.actions) == "table" then
      for _, act in ipairs(dev.actions) do
        if type(act) == "table" then
          if trim(act.ip or "") == old_ip then act.ip = best_ip end
          if type(act.url) == "string" and act.url ~= "" then
            act.url = rewrite_url_host_ip(act.url, old_ip, best_ip)
          end
        end
      end
    end
  end
  return true, best_ip
end

local function load_registry(cfg, lan_hosts, readonly)
  cfg = type(cfg) == "table" and cfg or {}
  if not readonly then
    local rok, rerr = recover_pending_journal()
    if not rok then
      return make_corrupt_reg(rerr or "journal_recovery_failed", "Nhật ký giao dịch SmartHome chưa thể phục hồi — đã khóa ghi đè!")
    end
  elseif has_unresolved_journal() then
    return make_corrupt_reg("journal_pending", "Nhật ký giao dịch SmartHome đang chờ phục hồi — tạm khóa đọc trạng thái!")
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
  if fstate ~= "present" or not raw then
    return make_corrupt_reg("registry_corrupt", "Tệp cấu hình SmartHome không đọc được hoặc bị rỗng — đã khóa ghi đè để bảo toàn dữ liệu gốc!")
  end
  local trimmed_raw = trim(raw)
  if trimmed_raw == "" or trimmed_raw:sub(1, 1) ~= "{" then
    return make_corrupt_reg("registry_corrupt", "Tệp cấu hình SmartHome phải là JSON object — đã khóa ghi đè!")
  end
  local ok, dec = pcall(cjson.decode, trimmed_raw)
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
    if dedupe_device_buttons(d) then
      changed = true
    end
    if heal_device_ip(d, lan_hosts) then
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

-- 2-File Crash-Proof Commit Disposition (P1-09):
-- 1) Persist IMMUTABLE UNDO bytes in JOURNAL_FILE (never overwritten!)
-- 2) Atomically write all target files (fsync file+dir) — on failure, COMMIT_FILE is absent so UNDO rolls back cleanly!
-- 3) Atomically create separate COMMIT_FILE = {"tx": tx_id, "state": "committed"} (fsync file+dir).
--    If write_atomic(COMMIT_FILE) fails AFTER rename (COMMIT_FILE already exists on disk!), NEVER roll back —
--    retry dir fsync or leave BOTH JOURNAL_FILE + COMMIT_FILE on disk so recovery honors COMMIT_FILE (never mixed state!).
--    Only if COMMIT_FILE is positively absent -> run UNDO rollback cleanly while JOURNAL_FILE remains intact!
-- 4) Retire JOURNAL_FILE FIRST, then COMMIT_FILE SECOND!
local function new_tx_id()
  local pid = 0
  local ok_n, nx = pcall(require, "nixio")
  if ok_n and nx and nx.getpid then pid = nx.getpid() or 0 end
  return string.format("tx_%d_%d_%d", os.time(), pid, math.floor((os.clock() or 0) * 1000000))
end

local function commit_transaction(opts)
  local rok, rerr = recover_pending_journal()
  if not rok then return false, rerr end
  local j_dir = JOURNAL_FILE:match("^(.+)/[^/]+$") or "."
  local tx_id = new_tx_id()
  local undo = { mode = "undo", tx = tx_id }
  if opts.reg_json ~= nil then
    local st, raw = inspect_file_state(DEVICES_FILE)
    if st == "unreadable" then return false, "registry_corrupt" end
    undo.has_reg = true
    undo.prev_reg_absent = (st == "absent")
    undo.prev_reg_json = raw or ""
  end
  if opts.kv_json ~= nil then
    local st, raw = inspect_file_state(KEYS_FILE)
    if st == "unreadable" then return false, "key_vault_corrupt" end
    undo.has_kv = true
    undo.prev_kv_absent = (st == "absent")
    undo.prev_kv_json = raw or (type(opts.prev_kv) == "table" and cjson.encode(opts.prev_kv) or "{}")
  end
  if opts.s06_json ~= nil then
    local st, raw = inspect_file_state(S06_CFG_FILE)
    if st == "unreadable" then return false, "s06_cfg_corrupt" end
    undo.has_s06 = true
    undo.prev_s06_absent = (st == "absent")
    undo.prev_s06_json = raw or ""
  end
  local j_undo_str = cjson.encode(undo)
  local j_ok = pcall(write_atomic, JOURNAL_FILE, j_undo_str, "600")
  if not j_ok then
    -- No target was mutated yet; try durable cleanup if rename landed before dir fsync failed
    if inspect_file_state(JOURNAL_FILE) ~= "absent" then
      remove_file_durable(JOURNAL_FILE)
    end
    return false, "journal_write_failed"
  end
  local function rollback_from_immutable_undo()
    -- JOURNAL_FILE is untouched & durable on disk and COMMIT_FILE is absent!
    local ok_rb = restore_targets_from_undo(undo)
    if ok_rb then
      remove_file_durable(JOURNAL_FILE)
    end
  end
  if opts.s06_json ~= nil then
    local s06_ok, s06_err = pcall(write_atomic, S06_CFG_FILE, opts.s06_json, "600")
    if not s06_ok then
      rollback_from_immutable_undo()
      return false, tostring(s06_err or "s06_cfg_write_failed")
    end
  end
  if opts.kv_json ~= nil then
    local kv_ok = pcall(write_atomic, KEYS_FILE, opts.kv_json, "600")
    if not kv_ok then
      rollback_from_immutable_undo()
      return false, "key_vault_write_failed"
    end
  end
  if opts.reg_json ~= nil then
    local reg_ok, reg_err = pcall(write_atomic, DEVICES_FILE, opts.reg_json, "600")
    if not reg_ok then
      rollback_from_immutable_undo()
      return false, tostring(reg_err or "registry_write_failed")
    end
  end
  -- Phase 3 (Durable Commit Point): write separate COMMIT_FILE (NEVER overwrite immutable JOURNAL_FILE!)
  local commit_payload = cjson.encode({ tx = tx_id, state = "committed" }) .. "\n"
  local c_ok = pcall(write_atomic, COMMIT_FILE, commit_payload, "600")
  if not c_ok then
    local cst = inspect_file_state(COMMIT_FILE)
    if cst == "present" then
      -- Rename already landed on disk (only parent dir fsync failed) — NEVER roll back!
      if fsync_path and fsync_path(j_dir) then
        if remove_file_durable(JOURNAL_FILE) then
          pcall(remove_file_durable, COMMIT_FILE)
        end
        return true, nil
      end
      -- Leave BOTH JOURNAL_FILE and COMMIT_FILE on disk; readers escalate & block until recovery honors COMMIT_FILE!
      return false, "journal_commit_unresolved"
    elseif cst == "absent" then
      -- COMMIT_FILE was never created; immutable JOURNAL_FILE still guarantees safe UNDO rollback!
      rollback_from_immutable_undo()
      return false, "journal_commit_failed"
    else
      -- Cannot verify COMMIT_FILE state; preserve JOURNAL_FILE to block reads until recovery resolves!
      return false, "journal_commit_unresolved"
    end
  end
  -- Phase 4: Commit is durably sealed; retire JOURNAL_FILE FIRST, then COMMIT_FILE SECOND!
  if remove_file_durable(JOURNAL_FILE) then
    pcall(remove_file_durable, COMMIT_FILE)
  end
  return true, nil
end

local function save_registry(reg)
  if type(reg) ~= "table" or reg._corrupt then
    return false, "registry_corrupt"
  end
  local reg_json = cjson.encode({ version = 2, controllers = reg.controllers or {}, devices = reg.devices or {} })
  return commit_transaction({ reg_json = reg_json })
end

local function commit_registry_and_keys(reg, next_kv, prev_kv, next_s06)
  if type(reg) ~= "table" or reg._corrupt then
    return false, "registry_corrupt"
  end
  if next_kv ~= nil and type(next_kv) ~= "table" then
    return false, "key_vault_corrupt"
  end
  if next_s06 ~= nil and type(next_s06) ~= "table" then
    return false, "s06_cfg_corrupt"
  end
  local reg_json = cjson.encode({ version = 2, controllers = reg.controllers or {}, devices = reg.devices or {} })
  local kv_json = (next_kv ~= nil) and cjson.encode(next_kv) or nil
  local s06_json = (next_s06 ~= nil) and cjson.encode(next_s06) or nil
  return commit_transaction({ reg_json = reg_json, kv_json = kv_json, prev_kv = prev_kv, s06_json = s06_json })
end

local function find_controller(reg, cid)
  for _, c in ipairs(reg.controllers or {}) do
    if c.id == cid then return c end
  end
  return (reg.controllers or {})[1]
end

local function heal_controller_ip(ctrl, lan_hosts, cfg, readonly)
  local tgt_mac = trim(ctrl.mac or ""):lower()
  if tgt_mac ~= "" then
    for ip, h in pairs(lan_hosts) do
      if (h.mac or ""):lower() == tgt_mac then
        ctrl.ip = ip
        break
      end
    end
  end
  local lkey = get_entity_key(ctrl.id, cfg, readonly)
  return ctrl.ip, ctrl.device_id, lkey, tonumber(ctrl.control_type) or 1
end

-- =============================================================================
-- VOICE HUB SYNC & PUBLIC VIEW SANITIZER (Zero-Leak)
-- =============================================================================

-- N16: Track per-device state uncertainty in persistent overlay storage (NOT /tmp) + inside registry state,
-- with /var/run/doanduy fallback ONLY when persistent overlay is temporarily full/read-only during a failed save!
local function uncertain_store_tag()
  local h = 5381
  local s = tostring(DEVICES_FILE or "")
  for i = 1, #s do
    h = (h * 33 + string.byte(s, i)) % 2147483647
  end
  return string.format("%x", h)
end

local function uncertain_marker_paths(dev_id)
  local safe_id = tostring(dev_id or ""):gsub("[^A-Za-z0-9_%-]", "_")
  if safe_id == "" then return nil, nil end
  local persist_dir = os.getenv("DOANDUY_SMARTHOME_UNCERTAIN_DIR") or (DEVICES_FILE:match("^(.+)/[^/]+$") or "/etc/config")
  local fname = ".dd_sh_uncertain_" .. uncertain_store_tag() .. "_" .. safe_id
  local primary = persist_dir .. "/" .. fname
  local runtime_dir = os.getenv("DOANDUY_RUN_DIR") or "/var/run/doanduy"
  local fallback = runtime_dir .. "/" .. fname
  return primary, fallback
end

local function mark_state_uncertain(dev_id, commanded_on, bri_uncertain)
  local p1, p2 = uncertain_marker_paths(dev_id)
  if not p1 then return false end
  local obj = { ts = os.time(), uncertain = true, commanded_on = commanded_on }
  if bri_uncertain then obj.brightness_uncertain = true end
  local payload = cjson.encode(obj) .. "\n"
  local ok1 = pcall(write_atomic, p1, payload, "600")
  if ok1 then return true end
  if p2 and p2 ~= p1 then
    local ok2 = pcall(write_atomic, p2, payload, "600")
    if ok2 then return true end
  end
  return false
end

local function clear_state_uncertain(dev_id)
  local p1, p2 = uncertain_marker_paths(dev_id)
  if p1 then pcall(remove_file_durable, p1) end
  if p2 and p2 ~= p1 then os.remove(p2) end
end

local function read_uncertain_meta(dev_or_id)
  local dev_id = (type(dev_or_id) == "table") and dev_or_id.id or dev_or_id
  local reg_bri_unc = (type(dev_or_id) == "table" and type(dev_or_id.state) == "table" and dev_or_id.state.brightness_uncertain == true)
  if type(dev_or_id) == "table" and type(dev_or_id.state) == "table" and dev_or_id.state.state_uncertain == true then
    return true, dev_or_id.state.commanded_on, reg_bri_unc
  end
  local p1, p2 = uncertain_marker_paths(dev_id)
  for _, p in ipairs({ p1, p2 }) do
    if p then
      local st, raw = inspect_file_state(p)
      if st == "present" then
        local okj, dec = pcall(cjson.decode, trim(raw or ""))
        if okj and type(dec) == "table" then
          return true, dec.commanded_on, (dec.brightness_uncertain == true) or reg_bri_unc
        end
        return true, nil, true
      elseif st ~= "absent" then
        return true, nil, true
      end
    end
  end
  return false, nil, reg_bri_unc
end

local function is_state_uncertain(dev_or_id)
  local u = read_uncertain_meta(dev_or_id)
  return u == true
end

local function sync_primary_cfg(patch)
  local cfg, cfg_err = load_s06_cfg()
  if not cfg then return false, cfg_err or "s06_cfg_corrupt" end
  for k, v in pairs(patch or {}) do cfg[k] = v end
  local ok, err = pcall(write_atomic, S06_CFG_FILE, cjson.encode(cfg), "600")
  if not ok then return false, tostring(err or "s06_cfg_write_failed") end
  if patch and patch.ac_brand then
    http_get_json(HUB_HTTP .. "/s06/brand?brand=" .. url_encode(patch.ac_brand), 2)
  end
  return true, nil
end

-- P1-10 + R8-04 + R8-15: Unified URL classifier & sanitizer (shared rule set with doanduy.vault)
local SECRET_QUERY_EXACT = {
  token = true, access_token = true, refresh_token = true, id_token = true,
  api_key = true, apikey = true, ["x-api-key"] = true, key = true,
  pass = true, password = true, passwd = true, pwd = true,
  secret = true, sig = true, signature = true,
  auth = true, authorization = true, bearer = true,
  credential = true, credentials = true, session = true, sessionid = true,
  sid = true, jwt = true, cookie = true,
  user = true, username = true, usr = true, login = true,
  pin = true, hmac = true, private_key = true, client_secret = true, local_key = true,
}

local SECRET_QUERY_SUBSTRS = {
  "token", "secret", "password", "passwd", "pwd",
  "api_key", "apikey", "key", "auth", "pass",
  "bearer", "cred", "signature", "session", "jwt", "cookie",
}

local SECRET_PATH_LABELS = {
  token = true, tokens = true, auth = true, bearer = true,
  key = true, apikey = true, api_key = true, secret = true, secrets = true,
  session = true, sessions = true, password = true, passwd = true, pwd = true,
  credential = true, credentials = true, jwt = true, oauth = true, access_token = true,
}

local STRUCTURAL_PATH_WORDS = {
  cam = true, live = true, stream = true, streams = true, h264 = true, h265 = true,
  onvif = true, onvif1 = true, onvif2 = true, main = true, sub = true,
  api = true, v1 = true, v2 = true, luci = true, admin = true, status = true,
  switch = true, relay = true, light = true, rpc = true, json = true, state = true, cm = true,
  media = true, video = true, audio = true, mjpeg = true, rtsp = true,
  play = true, view = true, watch = true, feed = true, mpeg4 = true,
  ["axis-cgi"] = true, userrpm = true,
  streaming = true, channels = true, channel = true, ch = true, track = true, profile = true,
  h264preview = true, h265preview = true,
  realmonitor = true, ["axis-media"] = true, ["cgi-bin"] = true,
  videomain = true, videosub = true, snapshots = true, snapshot = true,
  settings = true, dashboard = true, control = true, zeroconf = true,
  playback = true, recording = true, recordings = true, archive = true, preview = true,
  camera = true, cameras = true, ipc = true, nvr = true, dvr = true,
  http = true, https = true, avc = true, hevc = true,
  setup = true, eureka_info = true, info = true, shelly = true,
  arm = true, disarm = true, sos = true, open = true, stop = true, close = true,
  unlock = true, lock = true, on = true, off = true, toggle = true,
  cctv = true, nas = true, backup = true, share = true,
  index = true, videostream = true, mjpg = true, ui = true,
  ["1080p"] = true, ["720p"] = true, ["480p"] = true, sd = true, hd = true, fhd = true, uhd = true,
}

local SAFE_PATH_EXTS = {
  cgi = true, mjpg = true, mjpeg = true, jpg = true, jpeg = true, png = true,
  mp4 = true, mkv = true, ts = true, m3u8 = true, html = true, htm = true,
  json = true, xml = true, sdp = true, set = true, getstatus = true,
}

local PUBLIC_QUERY_KEYS = {
  page = true, view = true, channel = true, ch = true, subtype = true, profile = true,
  stream = true, transportmode = true, transport = true, unicast = true, mode = true, codec = true,
  fps = true, res = true, resolution = true, lang = true, tab = true, section = true,
  format = true, fmt = true, width = true, height = true, quality = true, audio = true, video = true,
  ptz = true, preset = true, speed = true, dir = true, action = true, cmd = true,
  cmnd = true, turn = true, on = true, bri = true, brightness = true, id = true,
  type = true, index = true, cam = true, proto = true, protocol = true,
}

local function pct_decode(s)
  return (tostring(s or "")):gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end)
end

local function is_secret_query_key(raw_k)
  local kl = pct_decode(raw_k):lower()
  if SECRET_QUERY_EXACT[kl] then return true end
  for _, sub in ipairs(SECRET_QUERY_SUBSTRS) do
    if kl:find(sub, 1, true) then return true end
  end
  return false
end

local function is_public_query_key(raw_k)
  local kl = pct_decode(raw_k):lower()
  return PUBLIC_QUERY_KEYS[kl] == true
end

local function is_high_entropy_token(val)
  local v = pct_decode(val)
  if #v < 16 then return false end
  if v:match("^%d+$") then return false end
  if v:match("^[A-Za-z0-9_%-%+=%.]+$") then
    return true
  end
  return false
end

local CHANNEL_PARENT_LABELS = {
  channel = true, channels = true, ch = true, cam = true, camera = true, cameras = true,
  stream = true, streams = true, profile = true, track = true, light = true, relay = true,
}

local function is_structural_path_segment(seg)
  local sl = pct_decode(seg):lower()
  if STRUCTURAL_PATH_WORDS[sl] then return true end
  if sl:match("^v%d+$") then return true end
  if sl:match("^h26[45]preview_%d+_%w+$") then return true end
  for _, pfx in ipairs({ "channel", "ch", "cam", "av", "track", "stream", "profile", "video", "audio", "sub" }) do
    local tail = sl:match("^" .. pfx .. "_?(%d[%d_]*)$")
    if tail and not tail:find("__", 1, true) and not tail:match("_$") then return true end
  end
  if sl:match("^onvif%d*$") then return true end
  return false
end

local function is_safe_public_query_value(val)
  local dv = pct_decode(val)
  if dv == "" then return true end
  if is_high_entropy_token(val) then return false end
  if dv:match("^%d%d?%d?%d?$") then return true end
  if dv:match("^%d%d%d%d?[xX]%d%d%d%d?$") then return true end
  if dv:match("^%d%d%d%d?[pPkK]$") then return true end
  local dl = dv:lower()
  if dl:match("^h26[45]$") then return true end
  if dl:match("^power%d? on$") or dl:match("^power%d? off$") or dl:match("^power%d? toggle$") or dl == "status 0" or dl:match("^dimmer %d%d?%d?$") then
    return true
  end
  if dl:match("^stream[%d_]+$") or dl:match("^channel[%d_]+$") or dl:match("^profile[%d_]+$") or dl:match("^ch[%d_]+$") or dl:match("^av[%d_]+$") or dl:match("^cam[%d_]+$") then
    local suf = dl:match("([%d_]+)$")
    if suf and #suf <= 4 then return true end
  end
  if dv:match("^[a-z]+$") and #dv <= 7 then return true end
  if dv == "multicast" or dv == "snapshot" or dv == "baseline" or dv == "extended" or dv == "progressive" then
    return true
  end
  return false
end

local function sanitize_path_segments(path_str)
  if type(path_str) ~= "string" or path_str == "" then return "", false end
  local out = {}
  local redacted = false
  local prev_was_secret_label = false
  local prev_was_channel_label = false
  local i = 1
  local len = #path_str
  while i <= len + 1 do
    local slash = path_str:find("/", i, true)
    local seg = slash and path_str:sub(i, slash - 1) or path_str:sub(i)
    local new_seg = seg
    if seg ~= "" then
      local seg_low = pct_decode(seg):lower()
      local kv_k, kv_sep, kv_v = seg:match("^([^=:]+)([=:])(.*)$")
      if prev_was_secret_label then
        new_seg = "[REDACTED]"
        redacted = true
        prev_was_secret_label = false
        prev_was_channel_label = false
      elseif kv_k then
        if kv_sep == "=" and is_public_query_key(kv_k) and not is_secret_query_key(kv_k) and is_safe_public_query_value(kv_v) then
          prev_was_channel_label = false
        else
          new_seg = "[REDACTED]"
          redacted = true
          prev_was_channel_label = false
        end
      elseif prev_was_channel_label and seg_low:match("^%d+$") and #seg_low <= 4 then
        prev_was_channel_label = false
      elseif is_structural_path_segment(seg) then
        prev_was_channel_label = (CHANNEL_PARENT_LABELS[seg_low] == true)
      else
        local stem, ext = seg:match("^([^%.]+)%.([A-Za-z0-9]+)$")
        if stem and is_structural_path_segment(stem) and SAFE_PATH_EXTS[ext:lower()] then
          prev_was_channel_label = false
        else
          new_seg = "[REDACTED]"
          redacted = true
          prev_was_channel_label = false
        end
      end
      if SECRET_PATH_LABELS[seg_low] then
        prev_was_secret_label = true
      else
        prev_was_secret_label = false
      end
    end
    out[#out + 1] = new_seg
    if not slash then break end
    i = slash + 1
  end
  return table.concat(out, "/"), redacted
end

local function sanitize_query_string(qs)
  if type(qs) ~= "string" or qs == "" then return "", false end
  local kept = {}
  local redacted = false
  for part in (qs .. "&"):gmatch("([^&]*)&") do
    if part ~= "" then
      local k, v = part:match("^([^=]*)=(.*)$")
      if not k then k, v = part, "" end
      if not is_public_query_key(k) or is_secret_query_key(k) or not is_safe_public_query_value(v) then
        redacted = true
      else
        kept[#kept + 1] = part
      end
    end
  end
  return table.concat(kept, "&"), redacted
end

local function classify_sanitize_url(s)
  if type(s) ~= "string" then return s, false end
  local u = trim(s)
  if u == "" then return "", false end
  local redacted = false
  -- Split fragment first (strip any fragment containing secrets or '=' or token-like strings)
  local frag_pos = u:find("#", 1, true)
  local frag = ""
  if frag_pos then
    local raw_frag = u:sub(frag_pos + 1)
    u = u:sub(1, frag_pos - 1)
    if raw_frag ~= "" then
      local f_clean, f_red = sanitize_query_string(raw_frag)
      if f_red or raw_frag:find("=", 1, true) or is_high_entropy_token(raw_frag) then
        redacted = true
      elseif raw_frag:match("^[A-Za-z0-9_%-%.]+$") and #raw_frag < 16 then
        frag = "#" .. f_clean
      else
        redacted = true
      end
    end
  end
  local q_pos = u:find("?", 1, true)
  local raw_query = ""
  if q_pos then
    raw_query = u:sub(q_pos + 1)
    u = u:sub(1, q_pos - 1)
  end
  local clean_query, q_red = sanitize_query_string(raw_query)
  if q_red then redacted = true end

  local scheme, auth, path_part = u:match("^([A-Za-z][A-Za-z0-9+%.%-]*://)([^/]*)(.*)$")
  local result_base
  if scheme then
    local last_at = auth:match("^.*()@")
    if last_at then
      auth = auth:sub(last_at + 1)
      redacted = true
    end
    local clean_path, p_red = sanitize_path_segments(path_part or "")
    if p_red then redacted = true end
    result_base = scheme .. auth .. clean_path
  else
    local head, tail = u:match("^([^/]*)(.*)$")
    if head then
      local last_at = head:match("^.*()@")
      if last_at then
        head = head:sub(last_at + 1)
        redacted = true
      end
      local clean_tail, p_red = sanitize_path_segments(tail or "")
      if p_red then redacted = true end
      result_base = head .. clean_tail
    else
      result_base = u
    end
  end
  local final_u = result_base .. (clean_query ~= "" and ("?" .. clean_query) or "") .. frag
  return final_u, redacted
end

local function sanitize_url(s)
  local clean_u = classify_sanitize_url(s)
  return clean_u
end

local strip_url_userinfo = sanitize_url

local SECRET_DEVICE_FIELDS = {
  local_key = true,
  password = true,
  token = true,
  secret = true,
  auth_key = true,
  api_key = true,
  auth = true,
}

local PUBLIC_DEVICE_SCALARS = {
  "id", "name", "driver", "type", "controller_id", "room", "category", "category_label",
  "brand", "brand_label", "source", "ip", "mac", "port", "device_id", "dp",
  "tuya_version", "shelly_gen", "channels", "tv_id", "catalog_id", "irdb_path",
  "has_key", "online", "already_added", "confidence", "subtitle",
}

local PUBLIC_DEVICE_URLS = {
  "rtsp_url", "web_url", "url", "stream_url", "snapshot_url", "on_url", "off_url",
}

local function sanitize_public_state(st, depth)
  if type(st) ~= "table" or (depth or 0) > 4 then
    if type(st) == "string" and st:find("://", 1, true) then return strip_url_userinfo(st) end
    return st
  end
  local out = {}
  for k, v in pairs(st) do
    if type(k) == "string" and not SECRET_DEVICE_FIELDS[k:lower()] then
      out[k] = sanitize_public_state(v, (depth or 0) + 1)
    elseif type(k) == "number" then
      out[k] = sanitize_public_state(v, (depth or 0) + 1)
    end
  end
  return out
end

-- Explicitly project ONLY public fields and strip userinfo@ / query credentials from ALL URL fields (P1-10)!
local function sanitize_public_device(d)
  if type(d) ~= "table" then return d end
  local pub = {}
  for _, fk in ipairs(PUBLIC_DEVICE_SCALARS) do
    if d[fk] ~= nil then pub[fk] = d[fk] end
  end
  for _, uk in ipairs(PUBLIC_DEVICE_URLS) do
    if type(d[uk]) == "string" then
      local clean_u, was_red = classify_sanitize_url(d[uk])
      pub[uk] = clean_u
      if was_red then
        pub[uk .. "_redacted"] = true
      end
    end
  end
  if type(d.aliases) == "table" then
    local al = {}
    for _, a in ipairs(d.aliases) do
      if type(a) == "string" then al[#al + 1] = a end
    end
    pub.aliases = al
  end
  if type(d.capabilities) == "table" then
    local caps = {}
    for _, c in ipairs(d.capabilities) do
      if type(c) == "string" then caps[#caps + 1] = c end
    end
    pub.capabilities = caps
  end
  if type(d.state) == "table" then
    pub.state = sanitize_public_state(d.state, 0)
  end
  local unc, cmd_on = read_uncertain_meta(d)
  if unc then
    pub.state = pub.state or {}
    pub.state.state_uncertain = true
    if cmd_on ~= nil and pub.state.commanded_on == nil then
      pub.state.commanded_on = cmd_on
    end
  end
  if type(d.buttons) == "table" then
    local btns = {}
    for _, b in ipairs(d.buttons) do
      if type(b) == "table" then
        btns[#btns + 1] = {
          id = b.id,
          label = b.label,
          proto = b.proto,
          dev = b.dev,
          sub = b.sub,
          fn = b.fn,
          base64 = b.base64,
        }
      elseif type(b) == "string" then
        btns[#btns + 1] = b
      end
    end
    pub.buttons = btns
  end
  if type(d.actions) == "table" then
    -- P1-10: Strip executable request bodies, headers, raw payloads, and non-open_url URLs from public status projection;
    -- return ONLY safe UI metadata (id, label, icon, kind, style, confirm, and sanitized url strictly for open_url)!
    local acts = {}
    for _, a in ipairs(d.actions) do
      if type(a) == "table" then
        local pub_act = {
          id = a.id,
          label = a.label,
          icon = a.icon,
          kind = a.kind,
          style = a.style,
          confirm = (a.confirm ~= nil) and (a.confirm == true) or nil,
        }
        if a.kind == "open_url" and type(a.url) == "string" then
          local clean_u, was_red = classify_sanitize_url(a.url)
          if was_red then
            pub_act.url_redacted = true
            pub_act.requires_edit = true
          else
            pub_act.url = clean_u
            pub_act.url_redacted = false
          end
        end
        acts[#acts + 1] = pub_act
      end
    end
    pub.actions = acts
  end
  if type(d.local_key) == "string" and d.local_key ~= "" and pub.has_key == nil then
    pub.has_key = (#d.local_key == 16)
  end
  return pub
end

local function sanitize_public_devices(devices)
  local out = {}
  for i, d in ipairs(devices or {}) do
    out[i] = sanitize_public_device(d)
  end
  return out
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
  cfg = type(cfg) == "table" and cfg or {}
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

local function status_payload(reg, cfg, lan_hosts, cfg_err)
  reg = type(reg) == "table" and reg or {}
  lan_hosts = type(lan_hosts) == "table" and lan_hosts or {}
  for _, d in ipairs(reg.devices or {}) do
    heal_device_ip(d, lan_hosts)
  end
  local ctrls, voice_ok, voice_st = build_public_controllers(reg, cfg, lan_hosts, true, true)
  local primary = ctrls[1] or {}
  local rooms_seen, rooms = {}, {}
  local function add_room(r)
    r = trim(r)
    if r ~= "" and not rooms_seen[r] then rooms_seen[r] = true; rooms[#rooms + 1] = r end
  end
  for _, c in ipairs(ctrls) do add_room(c.room) end
  for _, d in ipairs(reg.devices or {}) do add_room(d.room) end
  local vstats = (type(voice_st) == "table" and type(voice_st.stats) == "table") and voice_st.stats or {}
  local vhist = (type(voice_st) == "table" and type(voice_st.history) == "table") and voice_st.history or {}
  return {
    ok = not (reg._corrupt == true),
    registry_corrupt = (reg._corrupt == true) or nil,
    s06_cfg_error = cfg_err or nil,
    code = (reg._corrupt == true) and (reg._error or "registry_corrupt") or nil,
    message = (reg._corrupt == true) and reg._message or nil,
    hub = primary,
    controllers = ctrls,
    devices = sanitize_public_devices(reg.devices or {}),
    lan_tvs = read_lan_tvs(),
    rooms = rooms,
    voice_hub_ok = voice_ok,
    voice_hub = {
      ok = (type(voice_st) == "table"),
      uptime_s = (type(voice_st) == "table" and tonumber(voice_st.uptime_s)) or 0,
      esp32_pings = tonumber(vstats.esp32_pings) or 0,
      esp32_packets = tonumber(vstats.esp32_packets) or 0,
      stt_ok = tonumber(vstats.stt_ok) or 0,
      executed = tonumber(vstats.executed) or 0,
      last_cmd = (#vhist > 0) and tostring(vhist[#vhist]) or "",
    },
  }
end

return {
  S06_CFG_FILE = S06_CFG_FILE,
  DEVICES_FILE = DEVICES_FILE,
  KEYS_FILE = KEYS_FILE,
  JOURNAL_FILE = JOURNAL_FILE,
  COMMIT_FILE = COMMIT_FILE,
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
  heal_device_ip = heal_device_ip,
  sync_primary_cfg = sync_primary_cfg,
  sanitize_url = sanitize_url,
  classify_sanitize_url = classify_sanitize_url,
  strip_url_userinfo = sanitize_url,
  mark_state_uncertain = mark_state_uncertain,
  clear_state_uncertain = clear_state_uncertain,
  is_state_uncertain = is_state_uncertain,
  read_uncertain_meta = read_uncertain_meta,
  sanitize_public_device = sanitize_public_device,
  sanitize_public_devices = sanitize_public_devices,
  read_lan_tvs = read_lan_tvs,
  build_public_controllers = build_public_controllers,
  status_payload = status_payload,
}
-- [/VERIFIED-GOLDEN]
