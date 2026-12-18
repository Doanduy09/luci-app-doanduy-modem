-- [VERIFIED-GOLDEN: smarthome-mod-net-json-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
-- Scenario 06 (SmartHome) — Module 1/5: 3-Tier JSON Adapter, SSRF Guard & Pure-Nixio HTTP/TCP/UDP Transport
local cjson
do
  local ok_cj, mod_cj = pcall(require, "cjson")
  if ok_cj and mod_cj then
    cjson = mod_cj
  else
    local ok_lj, mod_lj = pcall(require, "luci.jsonc")
    if ok_lj and mod_lj and mod_lj.parse and mod_lj.stringify then
      cjson = { decode = mod_lj.parse, encode = mod_lj.stringify }
    else
      local esc_map = { ['"']='\\"', ['\\']='\\\\', ['\b']='\\b', ['\f']='\\f', ['\n']='\\n', ['\r']='\\r', ['\t']='\\t' }
      local unesc_map = { ['"']='"', ['\\']='\\', ['/']='/', b='\b', f='\f', n='\n', r='\r', t='\t' }
      local function utf8_from_cp(cp)
        if cp < 0x80 then return string.char(cp)
        elseif cp < 0x800 then
          return string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
        else
          return string.char(0xE0 + math.floor(cp / 4096), 0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
        end
      end
      local function enc_val(v)
        local tv = type(v)
        if v == nil then return "null"
        elseif tv == "boolean" then return v and "true" or "false"
        elseif tv == "number" then
          if v ~= v or v == math.huge or v == -math.huge then return "0" end
          return tostring(v)
        elseif tv == "string" then
          return '"' .. v:gsub('[%z\1-\31"\\]', function(c) return esc_map[c] or string.format("\\u%04x", string.byte(c)) end) .. '"'
        elseif tv == "table" then
          local is_arr, max_k, cnt = true, 0, 0
          for k, _ in pairs(v) do
            cnt = cnt + 1
            if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then is_arr = false; break end
            if k > max_k then max_k = k end
          end
          if cnt == 0 then return "{}" end
          if is_arr and max_k == cnt then
            local parts = {}
            for i = 1, cnt do parts[i] = enc_val(v[i]) end
            return "[" .. table.concat(parts, ",") .. "]"
          end
          local parts = {}
          for k, val in pairs(v) do
            if type(k) == "string" or type(k) == "number" then
              parts[#parts + 1] = enc_val(tostring(k)) .. ":" .. enc_val(val)
            end
          end
          return "{" .. table.concat(parts, ",") .. "}"
        end
        return "null"
      end
      local function dec_str(s)
        local pos, len = 1, #s
        local function skip_ws()
          local _, e = s:find("^[ \t\r\n]+", pos)
          if e then pos = e + 1 end
        end
        local parse_val
        local function parse_string()
          pos = pos + 1
          local out = {}
          while pos <= len do
            local ch = s:sub(pos, pos)
            if ch == '"' then pos = pos + 1; return table.concat(out) end
            if ch == '\\' then
              local nx = s:sub(pos + 1, pos + 1)
              if nx == 'u' then
                local hex = s:sub(pos + 2, pos + 5)
                if #hex ~= 4 or not hex:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then
                  error("invalid_unicode_escape")
                end
                local cp = tonumber(hex, 16)
                out[#out + 1] = utf8_from_cp(cp)
                pos = pos + 6
              else
                local mapped = unesc_map[nx]
                if not mapped then error("invalid_escape") end
                out[#out + 1] = mapped
                pos = pos + 2
              end
            else
              local nxt_q = s:find('["\\]', pos)
              if nxt_q then
                out[#out + 1] = s:sub(pos, nxt_q - 1)
                pos = nxt_q
              else
                error("unterminated_string")
              end
            end
          end
          error("unterminated_string")
        end
        parse_val = function()
          skip_ws()
          local ch = s:sub(pos, pos)
          if ch == '"' then return parse_string()
          elseif ch == '{' then
            pos = pos + 1; skip_ws()
            local obj = {}
            if s:sub(pos, pos) == '}' then pos = pos + 1; return obj end
            while pos <= len do
              skip_ws()
              local k = parse_string()
              skip_ws()
              assert(s:sub(pos, pos) == ':', "expected_colon")
              pos = pos + 1
              obj[k] = parse_val()
              skip_ws()
              local sep = s:sub(pos, pos)
              if sep == '}' then pos = pos + 1; return obj end
              assert(sep == ',', "expected_comma")
              pos = pos + 1
            end
          elseif ch == '[' then
            pos = pos + 1; skip_ws()
            local arr, idx = {}, 1
            if s:sub(pos, pos) == ']' then pos = pos + 1; return arr end
            while pos <= len do
              arr[idx] = parse_val(); idx = idx + 1
              skip_ws()
              local sep = s:sub(pos, pos)
              if sep == ']' then pos = pos + 1; return arr end
              assert(sep == ',', "expected_array_comma")
              pos = pos + 1
            end
          elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
          elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
          elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
          else
            local _, ne, num_s = s:find("^([%-]?%d+%.?%d*[eE]?[%+%-]?%d*)", pos)
            if ne and tonumber(num_s) then pos = ne + 1; return tonumber(num_s) end
            error("invalid_json_token")
          end
        end
        local res = parse_val()
        skip_ws()
        assert(pos > len, "trailing_json_garbage")
        return res
      end
      cjson = { encode = enc_val, decode = dec_str }
    end
  end
end
local ok_nx, nixio = pcall(require, "nixio")
if not ok_nx then nixio = nil end
local ok_tuya, tuya_v35 = pcall(require, "tuya_v35_local")
local ok_ac, ac_ir = pcall(require, "ac_ir_protocols")

local S06_CFG_FILE  = "/etc/duytv_s06_config.json"
local DEVICES_FILE  = "/etc/config/doanduy_smarthome.json"
local KEYS_FILE     = "/etc/config/doanduy_smarthome_keys.json"
local HUB_DEV_FILE  = "/etc/duytv_lan_devices.json"
local IRDB_CACHE    = "/tmp/irdb_index.txt"
local HUB_HTTP      = "http://127.0.0.1:8996"

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

local function fsync_path(path, is_dir)
  if not path or path == "" then return false end
  if is_dir == nil and nixio and nixio.fs and (nixio.fs.lstat or nixio.fs.stat) then
    local st = (nixio.fs.lstat or nixio.fs.stat)(path)
    is_dir = (st and st.type == "dir") and true or false
  end
  if nixio and nixio.open and nixio.open_flags then
    local ok_nf, nf = pcall(nixio.open_flags, "rdonly", "nofollow")
    local oflags = ok_nf and nf or nixio.open_flags("rdonly")
    local f = nixio.open(path, oflags)
    if f then
      local ok, serr = f:sync()
      f:close()
      if ok then return true end
      local en = tonumber(serr) or 0
      local c = nixio.const or {}
      if is_dir and (en == (c.EINVAL or 22) or en == (c.ENOTSUP or 95) or en == (c.EOPNOTSUPP or 95) or en == 22 or en == 95 or en == 45 or en == 122) then
        return true
      end
    end
  end
  local qp = "'" .. tostring(path):gsub("'", "'\\''") .. "'"
  local rc = os.execute("(if command -v fsync >/dev/null 2>&1; then fsync " .. qp .. "; else sync " .. qp .. " 2>/dev/null || sync; fi) >/dev/null 2>&1")
  return (rc == 0 or rc == true)
end

local function write_atomic(path, content, mode)
  local dir = path:match("^(.+)/[^/]+$")
  if dir then os.execute("mkdir -p '" .. dir:gsub("'", "'\\''") .. "' >/dev/null 2>&1") end
  local quoted = "'" .. path:gsub("'", "'\\''") .. ".tmp.XXXXXX'"
  local maker = assert(io.popen("umask 077; mktemp " .. quoted .. " 2>/dev/null"))
  local tmp = maker:read("*l")
  maker:close()
  assert(tmp and tmp ~= "", "Cannot create temporary state file")
  local f, open_error = io.open(tmp, "wb")
  if not f then os.remove(tmp); error(open_error) end
  local written, write_error = f:write(content)
  local closed, close_error = f:close()
  if not written or not closed then os.remove(tmp); error(write_error or close_error) end
  if mode then
    local tmp_quote = "'" .. tmp:gsub("'", "'\\''") .. "'"
    if os.execute("chmod " .. mode .. " " .. tmp_quote) ~= 0 then
      os.remove(tmp)
      error("Cannot set temporary state permissions")
    end
  end
  if not fsync_path(tmp) then
    os.remove(tmp)
    error("Cannot fsync temporary state file")
  end
  local renamed, rename_error = os.rename(tmp, path)
  if not renamed then os.remove(tmp); error(rename_error) end
  if not fsync_path(dir or ".", true) then
    error("POST_RENAME_FSYNC_FAILED: Cannot fsync parent directory")
  end
end

local function trim(s)
  return (tostring(s or "")):gsub("^%s+", ""):gsub("%s+$", "")
end

local function sh_quote(s)
  return "'" .. tostring(s or ""):gsub("'", "'\\''") .. "'"
end

local function url_encode(s)
  return (tostring(s or "")):gsub("([^%w%-%._~ /])", function(c)
    return string.format("%%%02X", string.byte(c))
  end):gsub(" ", "%%20")
end

-- [VERIFIED-GOLDEN: smarthome-http-fallback | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
local function http_fetch_raw(url, timeout_s)
  local tm = tonumber(timeout_s) or 3
  local q = sh_quote(url)
  local cmd = string.format(
    "if command -v curl >/dev/null 2>&1; then curl -4 -sSL --connect-timeout 2 -m %d %s 2>/dev/null; " ..
    "elif command -v uclient-fetch >/dev/null 2>&1; then timeout %d uclient-fetch -q -T %d -O - %s 2>/dev/null; " ..
    "elif command -v wget >/dev/null 2>&1; then timeout %d wget -q -T %d -O - %s 2>/dev/null; fi",
    tm, q, tm + 2, tm, q, tm + 2, tm, q
  )
  local p = io.popen(cmd)
  if not p then return "" end
  local raw = p:read("*a") or ""
  p:close()
  return raw
end
-- [/VERIFIED-GOLDEN]

-- P2-07 / Grok A4: Strict HTTP/1.x chunked transfer decoder validating extensions, complete 0-chunk, and trailers
-- Returns: "complete" | "incomplete" | "error", decoded_body
local function decode_chunked_body(raw)
  local pos, len = 1, #raw
  local out = {}
  while true do
    local crlf = raw:find("\r\n", pos, true)
    if not crlf then return "incomplete", nil end
    local size_line = raw:sub(pos, crlf - 1)
    local hex_part, ext_part = size_line:match("^%s*([0-9a-fA-F]+)%s*(.*)$")
    if not hex_part then return "error", nil end
    if ext_part ~= "" and ext_part:sub(1, 1) ~= ";" then
      return "error", nil
    end
    local csz = tonumber(hex_part, 16)
    if not csz or csz < 0 then return "error", nil end
    pos = crlf + 2
    if csz == 0 then
      -- Consume optional trailer-section headers line by line until terminating empty CRLF
      while true do
        local tr_crlf = raw:find("\r\n", pos, true)
        if not tr_crlf then
          return "incomplete", nil
        end
        local tr_line = raw:sub(pos, tr_crlf - 1)
        pos = tr_crlf + 2
        if tr_line == "" then
          return "complete", table.concat(out)
        end
        if not tr_line:match("^[^:%s%c]+%s*:") then
          return "error", nil
        end
      end
    end
    if pos + csz + 1 > len then
      return "incomplete", nil
    end
    if raw:sub(pos + csz, pos + csz + 1) ~= "\r\n" then
      return "error", nil
    end
    out[#out + 1] = raw:sub(pos, pos + csz - 1)
    pos = pos + csz + 2
  end
end

local function parse_http_headers_framing(hdr_block, code, req_method)
  local has_te = false
  local is_chunked = false
  local content_length = nil
  local cl_count = 0
  local conn_close = false
  local conn_keepalive = false
  local http_ver = nil
  local first = true
  for line in hdr_block:gmatch("[^\r\n]+") do
    if first then
      first = false
      http_ver = line:match("^HTTP/(%d+%.%d+)%s+")
    else
      local k, v = line:match("^([^:]+):(.*)$")
      if k and v then
        local kl = k:lower():gsub("^%s+", ""):gsub("%s+$", "")
        local vl = v:gsub("^%s+", ""):gsub("%s+$", "")
        if kl == "transfer-encoding" then
          has_te = true
          local seen_coding = false
          for tok in (vl .. ","):gmatch("([^,]*),") do
            local tl = tok:lower():gsub("^%s+", ""):gsub("%s+$", "")
            if tl ~= "" then
              seen_coding = true
              if tl == "chunked" then
                if is_chunked then return nil, "duplicate_chunked_encoding" end
                is_chunked = true
              else
                return nil, "unsupported_transfer_encoding"
              end
            end
          end
          if not seen_coding then
            return nil, "invalid_transfer_encoding"
          end
        elseif kl == "content-length" then
          local seen_cl = false
          for tok in (vl .. ","):gmatch("([^,]*),") do
            local tl = tok:gsub("^%s+", ""):gsub("%s+$", "")
            if tl ~= "" then
              seen_cl = true
              cl_count = cl_count + 1
              local n_str = tl:match("^(%d+)$")
              if not n_str then return nil, "invalid_content_length" end
              local n = tonumber(n_str)
              if cl_count > 1 then
                return nil, "duplicate_content_length"
              end
              content_length = n
            end
          end
          if not seen_cl then
            return nil, "invalid_content_length"
          end
        elseif kl == "connection" then
          for tok in (vl .. ","):gmatch("([^,]*),") do
            local tl = tok:lower():gsub("^%s+", ""):gsub("%s+$", "")
            if tl == "close" then
              conn_close = true
            elseif tl == "keep-alive" then
              conn_keepalive = true
            end
          end
        end
      end
    end
  end
  if has_te and cl_count > 0 then
    return nil, "dual_framing_rejected"
  end
  if req_method == "HEAD" or code == 204 or code == 304 or (code >= 100 and code < 200) then
    return { mode = "bodyless" }, nil
  elseif is_chunked then
    return { mode = "chunked" }, nil
  elseif content_length ~= nil then
    return { mode = "length", length = content_length }, nil
  elseif conn_close or http_ver == "1.0" or http_ver == "1.1" then
    return { mode = "close" }, nil
  else
    return nil, "missing_framing_without_close"
  end
end

local function nixio_http_request(method, url, body, timeout_ms, max_bytes)
  if not (nixio and nixio.socket and nixio.poll and nixio.poll_flags) then
    return nil, "no_nixio"
  end
  local hostport, path = url:match("^http://([^/%?#]+)(.*)$")
  if not hostport then return nil, "not_plain_http" end
  local host, port_s = hostport:match("^([^:]+):(%d+)$")
  local port = 80
  if host then
    port = tonumber(port_s) or 80
  else
    host = hostport
  end
  if path == "" then path = "/" end
  local m = (type(method) == "string" and method:upper() == "POST") and "POST" or "GET"
  local payload = (type(body) == "string") and body or ""
  local mx = tonumber(max_bytes) or 32768
  local tm_ms = tonumber(timeout_ms) or 1800

  local s = nixio.socket("inet", "stream")
  if not s then return nil, "socket_failed" end
  s:setblocking(false)
  local t_end = (nixio.gettimeofday and (function() local a,b=nixio.gettimeofday(); return a*1000+math.floor(b/1000) end)() or (os.time()*1000)) + tm_ms
  local function rem_ms()
    if nixio.gettimeofday then
      local a, b = nixio.gettimeofday()
      return math.max(0, t_end - (a * 1000 + math.floor(b / 1000)))
    end
    return math.max(0, t_end - os.time() * 1000)
  end

  local ok = s:connect(host, port)
  if not ok then
    local fds = {{ fd = s, events = nixio.poll_flags("out") }}
    local rc = nixio.poll(fds, math.min(1000, math.max(150, rem_ms())))
    if not rc or rc <= 0 or (fds[1].revents or 0) <= 0 or s:getopt("socket", "error") ~= 0 then
      s:close()
      return nil, "connect_failed"
    end
  end

  local hdrs = {
    string.format("%s %s HTTP/1.0", m, path),
    "Host: " .. hostport,
    "User-Agent: DoanDuy-SmartHome/2.4.6",
    "Accept: */*",
    "Connection: close",
  }
  if m == "POST" or #payload > 0 then
    local ct = (payload:match("^%s*[%[{]") ~= nil) and "application/json" or "text/plain"
    hdrs[#hdrs + 1] = "Content-Type: " .. ct
    hdrs[#hdrs + 1] = "Content-Length: " .. tostring(#payload)
  end
  local req_pkt = table.concat(hdrs, "\r\n") .. "\r\n\r\n" .. payload
  local sent = 0
  while sent < #req_pkt do
    local w, weno = s:send(req_pkt:sub(sent + 1))
    if w and w > 0 then
      sent = sent + w
    elseif w == nil and weno ~= nil and weno ~= 11 and weno ~= 4 then
      s:close()
      return nil, "send_error"
    else
      local swait = rem_ms()
      if swait <= 0 then s:close(); return nil, "send_timeout" end
      local wfds = {{ fd = s, events = nixio.poll_flags("out") }}
      local wrc = nixio.poll(wfds, swait)
      if not wrc or wrc <= 0 then s:close(); return nil, "send_timeout" end
    end
  end

  -- P2-07: Track EOF vs timeout vs socket error AND validate complete HTTP framing before acknowledging 2xx!
  local buf = ""
  local max_wire = mx + 8192
  local rfds = {{ fd = s, events = nixio.poll_flags("in") }}
  local got_eof = false
  local timed_out = false
  local recv_err = nil
  local hdr_sep = nil
  local status_code = nil
  local framing = nil
  local framing_err = nil
  local framed_done = false
  local decoded_body = nil

  local function inspect_buffer()
    if not hdr_sep then
      local sep = buf:find("\r\n\r\n", 1, true)
      if not sep then return end
      hdr_sep = sep
      local hdr_block = buf:sub(1, sep - 1)
      local status_line = hdr_block:match("^([^\r\n]+)")
      status_code = status_line and tonumber(status_line:match("^HTTP/%d+%.%d+%s+(%d+)"))
      if not status_code then
        framing_err = "http_invalid"
        return
      end
      if status_code < 200 or status_code >= 300 then
        framing_err = "http_" .. tostring(status_code)
        return
      end
      framing, framing_err = parse_http_headers_framing(hdr_block, status_code, m)
      if not framing then return end
    end
    if framing.mode == "bodyless" then
      framed_done = true
      decoded_body = ""
    elseif framing.mode == "length" then
      local body_len = #buf - (hdr_sep + 3)
      if framing.length > mx then
        framing_err = "response_too_large"
        return
      end
      if body_len >= framing.length then
        framed_done = true
        decoded_body = buf:sub(hdr_sep + 4, hdr_sep + 3 + framing.length)
      end
    elseif framing.mode == "chunked" then
      local raw_b = buf:sub(hdr_sep + 4)
      local cst, dec_b = decode_chunked_body(raw_b)
      if cst == "complete" then
        if #dec_b > mx then
          framing_err = "response_too_large"
          return
        end
        framed_done = true
        decoded_body = dec_b
      elseif cst == "error" then
        framing_err = "invalid_chunked_encoding"
      end
    end
  end

  while #buf < max_wire do
    local rwait = rem_ms()
    if rwait <= 0 then timed_out = true; break end
    local rc = nixio.poll(rfds, rwait)
    if not rc then
      recv_err = "poll_error"
      break
    elseif rc == 0 then
      timed_out = true
      break
    end
    local chunk, errno = s:recv(4096)
    if chunk and #chunk > 0 then
      buf = buf .. chunk
      inspect_buffer()
      if framing_err or framed_done then break end
    elseif chunk == "" then
      got_eof = true
      break
    else
      if errno == 11 or errno == 4 then
        -- EAGAIN / EINTR: continue polling until deadline
      else
        recv_err = "recv_error_" .. tostring(errno or "unknown")
        break
      end
    end
  end
  s:close()

  if framing_err then return nil, framing_err end
  if framed_done then return decoded_body or "", nil end
  if buf == "" then
    if timed_out then return nil, "read_timeout" end
    if recv_err then return nil, recv_err end
    return nil, "empty_response"
  end
  if not hdr_sep then
    if timed_out then return nil, "read_timeout" end
    if recv_err then return nil, recv_err end
    return nil, "incomplete_http_headers"
  end
  -- Re-check framing once more in case loop exited at max_wire or EOF
  inspect_buffer()
  if framing_err then return nil, framing_err end
  if framed_done then return decoded_body or "", nil end
  if framing and framing.mode == "close" then
    if recv_err then return nil, recv_err end
    if timed_out then return nil, "read_timeout" end
    if not got_eof then return nil, "response_too_large" end
    local resp_body = buf:sub(hdr_sep + 4)
    if #resp_body > mx then return nil, "response_too_large" end
    return resp_body, nil
  end
  -- Framed response (Content-Length or Transfer-Encoding: chunked) did NOT complete before EOF/timeout/error!
  if recv_err then return nil, recv_err end
  if timed_out then return nil, "read_timeout" end
  return nil, "truncated_response"
end

local function http_get_json(url, timeout_s)
  if type(url) == "string" and url:match("^http://") then
    local nraw, nerr = nixio_http_request("GET", url, nil, math.floor((tonumber(timeout_s) or 1.2) * 1000), 32768)
    if nraw ~= nil then
      if nraw == "" then return nil end
      local ok, dec = pcall(cjson.decode, nraw)
      return ok and dec or nil
    end
    if nerr == "connect_failed" then return nil end
  end
  local raw = http_fetch_raw(url, timeout_s or 3)
  if raw == "" then return nil end
  local ok, dec = pcall(cjson.decode, raw)
  return ok and dec or nil
end

local _ROUTER_LAN_IPS = nil
local function get_router_lan_ips()
  if _ROUTER_LAN_IPS then return _ROUTER_LAN_IPS end
  local ips = { ["192.168.1.1"] = true, ["192.168.1.254"] = true }
  local p = io.popen((os.getenv("DOANDUY_IP_ADDR_CMD") or "ip -4 -o addr show") .. " 2>/dev/null")
  if p then
    local raw = p:read("*a") or ""
    p:close()
    for ip in raw:gmatch("inet%s+(%d+%.%d+%.%d+%.%d+)[/%s]") do
      ips[ip] = true
    end
  end
  local uip = io.popen("uci -q get network.lan.ipaddr 2>/dev/null")
  if uip then
    local raw = trim(uip:read("*a") or "")
    uip:close()
    local ip = raw:match("^(%d+%.%d+%.%d+%.%d+)$")
    if ip then ips[ip] = true end
  end
  local mraw = read_file("/tmp/auto_mesh_status.json")
  if mraw and mraw ~= "" then
    local okm, mst = pcall(cjson.decode, mraw)
    if okm and type(mst) == "table" and type(mst.peers) == "table" then
      for _, peer in ipairs(mst.peers) do
        local pip = trim(peer.ip)
        if pip ~= "" then
          ips[pip] = true
          local oct = pip:match("^192%.168%.1%.(%d+)$")
          if oct then ips["192.168." .. oct .. ".1"] = true end
        end
      end
    end
  end
  _ROUTER_LAN_IPS = ips
  return ips
end

local function is_private_lan_ip(ip, allow_router_ip)
  if type(ip) ~= "string" then return false end
  local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then return false end
  a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
  if not a or a > 255 or b > 255 or c > 255 or d > 255 then return false end
  if a == 0 or a == 127 or a >= 224 then return false end
  if a == 169 and b == 254 then return false end
  local is_rfc1918 = (a == 10) or (a == 192 and b == 168) or (a == 172 and b >= 16 and b <= 31)
  if not is_rfc1918 then return false end
  if not allow_router_ip and get_router_lan_ips()[ip] then return false end
  return true
end

local function parse_and_validate_lan_target(raw_input)
  local s = trim(raw_input)
  if s == "" then
    return nil, nil, nil, "Vui lòng nhập địa chỉ IP LAN (VD: 192.168.1.50)"
  end
  if s:find("[%s%c]") then
    return nil, nil, nil, "Địa chỉ IP không được chứa khoảng trắng hoặc ký tự điều khiển"
  end
  local scheme = s:match("^([%a%d%+%-%.]+)://")
  if scheme then
    local sl = scheme:lower()
    if sl ~= "http" and sl ~= "https" then
      return nil, nil, nil, "Chỉ hỗ trợ IP LAN hoặc URL http/https"
    end
    s = s:sub(#scheme + 4)
  end
  if s:find("@", 1, true) then
    return nil, nil, nil, "URL không hợp lệ"
  end
  local hostport, path = s:match("^([^/%?#]+)(.*)$")
  if not hostport then hostport = s; path = "" end
  local host, port_s = hostport:match("^([^:]+):(%d+)$")
  local port = nil
  if host then
    port = tonumber(port_s)
    if not port or port < 1 or port > 65535 then
      return nil, nil, nil, "Cổng (Port) không hợp lệ (1-65535)"
    end
  else
    if hostport:find(":", 1, true) then
      return nil, nil, nil, "Địa chỉ IP hoặc cổng không hợp lệ"
    end
    host = hostport
  end
  if not is_private_lan_ip(host, false) then
    return nil, nil, nil, "Chỉ chấp nhận IP mạng LAN nội bộ (192.168.x.x / 10.x.x.x / 172.16-31.x.x); đã chặn localhost / IP công cộng / Router"
  end
  return host, port, path or "", nil
end

local function is_lan_http_url(url)
  if type(url) ~= "string" or url == "" then return false end
  if url:find("[%s%c]") then return false end
  local scheme, rest = url:match("^(https?)://(.+)$")
  if not scheme or not rest then return false end
  local hostport = rest:match("^([^/%?#]+)")
  if not hostport or hostport:find("@", 1, true) then return false end
  local host, port_s = hostport:match("^([^:]+):(%d+)$")
  if host then
    local p = tonumber(port_s)
    if not p or p < 1 or p > 65535 then return false end
  else
    if hostport:find(":", 1, true) then return false end
    host = hostport
  end
  return is_private_lan_ip(host, false)
end

local function now_ms()
  if nixio and nixio.gettimeofday then
    local sec, usec = nixio.gettimeofday()
    return (sec * 1000) + math.floor(usec / 1000)
  end
  return os.time() * 1000
end

local function http_request_lan(method, url, body, timeout_s, max_bytes)
  if not is_lan_http_url(url) then
    return "", "blocked_non_lan_url"
  end
  local tm = tonumber(timeout_s) or 2
  local mx = tonumber(max_bytes) or 32768
  local m = (type(method) == "string" and method:upper() == "POST") and "POST" or "GET"
  if url:match("^http://") and nixio and nixio.socket and nixio.poll and nixio.poll_flags then
    local nraw, nerr = nixio_http_request(m, url, body, tm * 1000, mx)
    if nraw ~= nil then return nraw, nil end
    return "", nerr
  end
  if url:find("[\r\n%z]") then
    return "", "invalid_url"
  end
  local function open_tmp_0600(suffix)
    if nixio and nixio.open and nixio.open_flags then
      local pid = (nixio.getpid and nixio.getpid()) or 1
      local flags = nixio.open_flags("wronly", "creat", "excl")
      for seq = 0, 15 do
        local pth = string.format("/tmp/.dd_sh_%d_%d_%d.%s", pid, os.time(), seq, suffix)
        local fd = nixio.open(pth, flags, "0600")
        if fd then return fd, pth end
      end
      return nil, nil
    end
    local safe_sfx = tostring(suffix or "tmp"):gsub("[^A-Za-z0-9_]", "")
    local mp = io.popen("umask 077; mktemp '/tmp/.dd_sh_XXXXXX." .. safe_sfx .. "' 2>/dev/null")
    if not mp then return nil, nil end
    local pth = trim(mp:read("*l") or "")
    mp:close()
    if pth == "" then return nil, nil end
    local fh = io.open(pth, "wb")
    if not fh then os.remove(pth); return nil, nil end
    return fh, pth
  end
  local function curl_cfg_escape(s)
    return (tostring(s or "")):gsub("\\", "\\\\"):gsub('"', '\\"')
  end
  local tmp_body = nil
  local tmp_cfg = nil
  local cfg_fd, cfg_path = open_tmp_0600("cfg")
  if not cfg_fd then
    return "", "tmp_cfg_write_failed"
  end
  tmp_cfg = cfg_path
  local cfg_lines = { string.format('url = "%s"', curl_cfg_escape(url)) }
  if m == "POST" or (type(body) == "string" and body ~= "") then
    local payload = tostring(body or "")
    local bfd, bp = open_tmp_0600("req")
    if not bfd then
      pcall(function() cfg_fd:close() end)
      os.remove(tmp_cfg)
      return "", "tmp_body_write_failed"
    end
    tmp_body = bp
    local ok_bw = bfd:write(payload)
    bfd:close()
    if ok_bw == nil then
      pcall(function() cfg_fd:close() end)
      os.remove(tmp_body)
      os.remove(tmp_cfg)
      return "", "tmp_body_write_failed"
    end
    local ct = (payload:match("^%s*[%[{]") ~= nil) and "application/json" or "text/plain"
    cfg_lines[#cfg_lines + 1] = string.format('header = "%s"', curl_cfg_escape("Content-Type: " .. ct))
    cfg_lines[#cfg_lines + 1] = string.format('data-binary = "@%s"', curl_cfg_escape(tmp_body))
  end
  local ok_cw = cfg_fd:write(table.concat(cfg_lines, "\n") .. "\n")
  cfg_fd:close()
  if ok_cw == nil then
    if tmp_body then os.remove(tmp_body) end
    os.remove(tmp_cfg)
    return "", "tmp_cfg_write_failed"
  end
  local cmd = string.format(
    "if ! command -v curl >/dev/null 2>&1; then printf '\\n__DD_CURL_RC__:127\\n'; exit 0; fi; " ..
    "curl -4 -g -sS --max-redirs 0 --max-filesize %d --connect-timeout 1 -m %d -K %s -w '\\n__DD_HTTP_CODE__:%%{http_code}\\n' 2>/dev/null; " ..
    "printf '__DD_CURL_RC__:%%d\\n' $?",
    mx, tm, sh_quote(tmp_cfg)
  )
  local p = io.popen(cmd)
  if not p then
    if tmp_body then os.remove(tmp_body) end
    os.remove(tmp_cfg)
    return "", "popen_failed"
  end
  local raw = p:read("*a") or ""
  p:close()
  if tmp_body then os.remove(tmp_body) end
  os.remove(tmp_cfg)
  local body_part, code_s, rc_s = raw:match("^(.*)\n__DD_HTTP_CODE__:(%d+)\n__DD_CURL_RC__:(%d+)\n?$")
  if not rc_s then
    local only_rc = raw:match("__DD_CURL_RC__:(%d+)%s*$")
    return "", "http_transport_error_" .. tostring(only_rc or "unknown")
  end
  local curl_rc = tonumber(rc_s) or 1
  local http_code = tonumber(code_s) or 0
  if curl_rc ~= 0 then
    return "", "http_transport_error_" .. tostring(curl_rc)
  end
  if http_code < 200 or http_code >= 300 then
    return "", "http_" .. tostring(http_code)
  end
  body_part = body_part or ""
  if #body_part > mx then body_part = body_part:sub(1, mx) end
  return body_part, nil
end

local function tcp_probe_batch(targets, timeout_ms)
  local open_map = {}
  if not (nixio and nixio.socket and nixio.poll and nixio.poll_flags) then
    return open_map
  end
  local chunk_sz = 48
  local poll_out = nixio.poll_flags("out")
  local max_ms = tonumber(timeout_ms) or 700
  local batch_deadline = now_ms() + max_ms
  local idx = 1
  while idx <= #targets do
    if now_ms() >= batch_deadline then break end
    local active = {}
    local stop_idx = math.min(#targets, idx + chunk_sz - 1)
    for j = idx, stop_idx do
      local t = targets[j]
      local s = nixio.socket("inet", "stream")
      if s then
        s:setblocking(false)
        local ok, errno = s:connect(t.ip, t.port)
        if ok then
          open_map[t.ip] = open_map[t.ip] or {}
          open_map[t.ip][t.port] = true
          s:close()
        elseif errno == nil or errno == 115 or errno == 11 then
          active[#active + 1] = { fd = s, events = poll_out, ip = t.ip, port = t.port }
        else
          s:close()
        end
      end
    end
    while #active > 0 do
      local rem = batch_deadline - now_ms()
      if rem <= 0 then break end
      local rc = nixio.poll(active, rem)
      if not rc or rc <= 0 then break end
      local next_active = {}
      for _, f in ipairs(active) do
        if (f.revents or 0) > 0 then
          local err = f.fd:getopt("socket", "error")
          if err == 0 then
            open_map[f.ip] = open_map[f.ip] or {}
            open_map[f.ip][f.port] = true
          end
          f.fd:close()
        else
          next_active[#next_active + 1] = f
        end
      end
      active = next_active
    end
    for _, f in ipairs(active) do pcall(function() f.fd:close() end) end
    idx = stop_idx + 1
  end
  return open_map
end

local function tcp_send_recv(ip, port, payload, wait_ms, line_match_fn)
  if not is_private_lan_ip(ip, false) then return nil, "invalid_ip" end
  port = tonumber(port)
  if not port or port < 1 or port > 65535 then return nil, "invalid_port" end
  if not (nixio and nixio.socket and nixio.poll and nixio.poll_flags) then
    return nil, "no_nixio"
  end
  local s = nixio.socket("inet", "stream")
  if not s then return nil, "socket_failed" end
  s:setblocking(false)
  local ok = s:connect(ip, port)
  if not ok then
    local fds = {{ fd = s, events = nixio.poll_flags("out") }}
    local rc = nixio.poll(fds, 1200)
    if not rc or rc <= 0 or (fds[1].revents or 0) <= 0 or s:getopt("socket", "error") ~= 0 then
      s:close()
      return nil, "connect_timeout"
    end
  end
  if payload and payload ~= "" then
    local sent = 0
    local plen = #payload
    while sent < plen do
      local n, serr, scode = s:send(payload:sub(sent + 1))
      if n and n > 0 then
        sent = sent + n
      elseif scode == 11 or scode == 35 or serr == "EAGAIN" or serr == "EWOULDBLOCK" or n == 0 then
        local out_fds = {{ fd = s, events = nixio.poll_flags("out") }}
        local r_out = nixio.poll(out_fds, 1200)
        if not r_out or r_out <= 0 then
          s:close()
          return nil, "send_timeout"
        end
      else
        s:close()
        return nil, "send_failed"
      end
    end
  end
  local wms = tonumber(wait_ms)
  if wms == nil then wms = 500 end
  if wms <= 0 then
    s:close()
    return "", nil
  end
  local function mono_now()
    local f = io.open("/proc/uptime", "r")
    if f then
      local line = f:read("*l")
      f:close()
      local up = line and tonumber(line:match("^([%d%.]+)"))
      if up then return up end
    end
    return nil
  end
  local t0 = mono_now()
  local deadline = t0 and (t0 + (wms / 1000.0)) or nil
  local fallback_t0 = t0 and nil or os.time()
  local rem_ms = wms
  local chunks = {}
  local closed_eof = false
  while rem_ms > 0 do
    local in_fds = {{ fd = s, events = nixio.poll_flags("in") }}
    local r2 = nixio.poll(in_fds, math.max(1, math.floor(rem_ms)))
    if not r2 or r2 <= 0 then
      break
    end
    local chunk, rerr, rcode = s:recv(4096)
    if chunk and #chunk > 0 then
      chunks[#chunks + 1] = chunk
      local joined = table.concat(chunks)
      if type(line_match_fn) == "function" then
        if line_match_fn(joined) then
          break
        end
      elseif chunk:find("\n", 1, true) then
        break
      end
    elseif chunk == "" then
      closed_eof = true
      break
    elseif rcode ~= 11 and rcode ~= 35 and rerr ~= "EAGAIN" and rerr ~= "EWOULDBLOCK" then
      break
    end
    if deadline then
      local now = mono_now()
      rem_ms = now and ((deadline - now) * 1000) or (rem_ms - 50)
    else
      local elapsed = os.time() - (fallback_t0 or os.time())
      rem_ms = wms - (elapsed * 1000)
    end
  end
  s:close()
  local out = table.concat(chunks)
  if out == "" then
    return nil, closed_eof and "empty_response" or "read_timeout"
  end
  return out, nil
end

local function udp_send_once(ip, port, payload)
  if not is_private_lan_ip(ip, false) then return false, "invalid_ip" end
  port = tonumber(port)
  if not port or port < 1 or port > 65535 then return false, "invalid_port" end
  if not (nixio and nixio.socket) then return false, "no_nixio" end
  local s = nixio.socket("inet", "dgram")
  if not s then return false, "socket_failed" end
  pcall(function() s:sendto(tostring(payload or ""), ip, port) end)
  s:close()
  return true, nil
end

local TUYA_UDP_CACHE = "/tmp/doanduy_tuya_udp_cache.json"

local function sniff_tuya_udp(wait_ms, target_ip)
  local found = {}
  local now_t = os.time()
  local craw = read_file(TUYA_UDP_CACHE)
  if craw and craw ~= "" then
    local okc, dec = pcall(cjson.decode, craw)
    if okc and type(dec) == "table" then
      for cip, cv in pairs(dec) do
        if type(cv) == "table" and tonumber(cv.ts) and (now_t - tonumber(cv.ts)) <= 600 and cv.gwId and cv.gwId ~= "" then
          found[cip] = cv
        end
      end
    end
  end
  if target_ip and found[target_ip] and found[target_ip].gwId ~= "" then
    return found
  end
  if not (nixio and nixio.socket and nixio.poll and nixio.poll_flags) then
    return found
  end
  local fds = {}
  for _, port in ipairs({ 6666, 6667 }) do
    local s = nixio.socket("inet", "dgram")
    if s then
      local ok = pcall(function()
        s:setopt("socket", "reuseaddr", 1)
        s:setopt("socket", "broadcast", 1)
        s:bind(nil, port)
        s:setblocking(false)
      end)
      if ok then
        fds[#fds + 1] = { fd = s, events = nixio.poll_flags("in"), port = port }
      else
        pcall(function() s:close() end)
      end
    end
  end
  if #fds == 0 then return found end
  local deadline = now_ms() + (tonumber(wait_ms) or 500)
  while true do
    local rem = math.floor(deadline - now_ms())
    if rem <= 0 then break end
    local rc = nixio.poll(fds, rem)
    if not rc or rc <= 0 then break end
    for _, f in ipairs(fds) do
      if (f.revents or 0) > 0 then
        local d, sip = f.fd:recvfrom(2048)
        if d and sip then
          local ok_tv, tv35 = pcall(require, "tuya_v35_local")
          local js = (ok_tv and type(tv35.decrypt_udp_6667) == "function") and tv35.decrypt_udp_6667(d) or d:match("(%b{})")
          local parsed = nil
          if js then
            local okj, dec = pcall(cjson.decode, js)
            if okj and type(dec) == "table" and dec.gwId then parsed = dec end
          end
          local dev_ip = (parsed and type(parsed.ip) == "string" and is_private_lan_ip(parsed.ip, false)) and parsed.ip or sip
          if is_private_lan_ip(dev_ip, false) then
            found[dev_ip] = {
              port = f.port,
              ts = os.time(),
              gwId = parsed and tostring(parsed.gwId or "") or "",
              version = parsed and tostring(parsed.version or "") or ((f.port == 6667) and "3.4" or "3.1"),
              productKey = parsed and tostring(parsed.productKey or "") or "",
            }
            if target_ip and dev_ip == target_ip and found[dev_ip].gwId ~= "" then
              for _, ff in ipairs(fds) do pcall(function() ff.fd:close() end) end
              pcall(write_atomic, TUYA_UDP_CACHE, cjson.encode(found), "600")
              return found
            end
          end
        end
      end
    end
  end
  for _, f in ipairs(fds) do pcall(function() f.fd:close() end) end
  if next(found) then pcall(write_atomic, TUYA_UDP_CACHE, cjson.encode(found), "600") end
  return found
end

local function tcp_open(ip, port, timeout_ms)
  local res = tcp_probe_batch({{ ip = ip, port = port }}, timeout_ms or 180)
  return (res[ip] and res[ip][port]) and true or false
end

local _RESOLVED_HUB_HTTP = nil
local function resolve_hub_http()
  if _RESOLVED_HUB_HTTP then return _RESOLVED_HUB_HTTP end
  if tcp_open("127.0.0.1", 8996, 150) then
    _RESOLVED_HUB_HTTP = "http://127.0.0.1:8996"
    return _RESOLVED_HUB_HTTP
  end
  local uip = io.popen("uci -q get network.lan.ipaddr 2>/dev/null")
  local lan_ip = "192.168.1.1"
  if uip then
    local raw = trim(uip:read("*a") or ""):match("^(%d+%.%d+%.%d+%.%d+)")
    uip:close()
    if raw then lan_ip = raw end
  end
  if tcp_open(lan_ip, 8996, 150) then
    _RESOLVED_HUB_HTTP = "http://" .. lan_ip .. ":8996"
    return _RESOLVED_HUB_HTTP
  end
  return "http://127.0.0.1:8996"
end

return {
  cjson = cjson,
  nixio = nixio,
  read_file = read_file,
  fsync_path = fsync_path,
  write_atomic = write_atomic,
  trim = trim,
  sh_quote = sh_quote,
  url_encode = url_encode,
  http_fetch_raw = http_fetch_raw,
  decode_chunked_body = decode_chunked_body,
  parse_http_headers_framing = parse_http_headers_framing,
  nixio_http_request = nixio_http_request,
  http_get_json = http_get_json,
  get_router_lan_ips = get_router_lan_ips,
  is_private_lan_ip = is_private_lan_ip,
  parse_and_validate_lan_target = parse_and_validate_lan_target,
  is_lan_http_url = is_lan_http_url,
  now_ms = now_ms,
  http_request_lan = http_request_lan,
  tcp_probe_batch = tcp_probe_batch,
  tcp_send_recv = tcp_send_recv,
  udp_send_once = udp_send_once,
  sniff_tuya_udp = sniff_tuya_udp,
  tcp_open = tcp_open,
  resolve_hub_http = resolve_hub_http,
}
-- [/VERIFIED-GOLDEN]
