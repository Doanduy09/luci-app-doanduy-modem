-- [VERIFIED-GOLDEN] Multi-Engine Proxy Hub (PassWall2 / PassWall / HomeProxy / Nikki), Batch Node Parser & Hybrid Binder
-- SPDX-License-Identifier: GPL-3.0-or-later

local M = {}

local PW_MODE_CONF = os.getenv("DOANDUY_PW_MODE_CONF") or "/etc/config/doanduy_pw_mode"
local PW_SYNC_BIN = os.getenv("DOANDUY_PW_SYNC_BIN") or "/usr/lib/doanduy_passwall_sync.sh"
local PW_INIT_BIN = os.getenv("DOANDUY_PW_INIT_BIN") or "/etc/init.d/passwall2"
local PW_NODE_ID = "dd_vless_auto"
local MAX_BATCH_NODES = 64
local CLOCK_MIN_EPOCH = 1704067200

local function is_clock_valid()
	return (os.time() or 0) >= CLOCK_MIN_EPOCH
end

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function has_ctrl(s)
	return type(s) ~= "string" or s:find("[%z\1-\31\127]") ~= nil
end

local function url_decode(s)
	if type(s) ~= "string" then return "" end
	return (s:gsub("%%(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end))
end

local B64_ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64_decode(data)
	if type(data) ~= "string" then return "" end
	data = data:gsub("-", "+"):gsub("_", "/"):gsub("[^" .. B64_ALPHA .. "=]", "")
	if #data == 0 then return "" end
	return (data:gsub(".", function(x)
		if x == "=" then return "" end
		local r, f = "", (B64_ALPHA:find(x, 1, true) - 1)
		for i = 6, 1, -1 do r = r .. (f % 2 ^ i - f % 2 ^ (i - 1) > 0 and "1" or "0") end
		return r
	end):gsub("%d%d%d?%d?%d?%d?%d?%d?", function(x)
		if #x ~= 8 then return "" end
		local c = 0
		for i = 1, 8 do c = c + (x:sub(i, i) == "1" and 2 ^ (8 - i) or 0) end
		return string.char(c)
	end))
end

local function sanitize_remarks(s, fallback)
	s = url_decode(trim(s)):gsub("[%z\1-\31\127]", "")
	if s == "" then return fallback or "DD-Node" end
	if #s > 64 then s = s:sub(1, 64) end
	return s
end

local function parse_host_port(hp)
	hp = trim(hp):gsub("/+$", "")
	if hp == "" then return nil, nil end
	local host, port = hp:match("^%[([^%]]+)%]:(%d+)$")
	if not host then
		host = hp:match("^%[([^%]]+)%]$")
		if host then port = "443" end
	end
	if not host then host, port = hp:match("^([^:]+):(%d+)$") end
	if not host and not hp:find(":", 1, true) then host, port = hp, "443" end
	local pnum = tonumber(port)
	if not host or host == "" or has_ctrl(host) or not pnum or pnum < 1 or pnum > 65535 then
		return nil, nil
	end
	return host, tostring(math.floor(pnum))
end

local function parse_query(qstr)
	local params = {}
	for kv in (qstr or ""):gmatch("[^&]+") do
		local eq = kv:find("=", 1, true)
		if eq and eq > 1 then
			local k = kv:sub(1, eq - 1):lower()
			local v = url_decode(kv:sub(eq + 1))
			if not has_ctrl(v) then params[k] = v end
		end
	end
	return params
end

local function split_uri_core(uri, prefix_len)
	local body = uri:sub(prefix_len + 1)
	local frag = ""
	local hash_pos = body:find("#", 1, true)
	if hash_pos then
		frag = body:sub(hash_pos + 1)
		body = body:sub(1, hash_pos - 1)
	end
	local at_pos = body:find("@", 1, true)
	if not at_pos then return nil, nil, nil, nil end
	local user = url_decode(body:sub(1, at_pos - 1))
	local rest = body:sub(at_pos + 1):gsub("/%?", "?")
	local hp, qstr = rest, ""
	local q_pos = rest:find("?", 1, true)
	if q_pos then
		hp = rest:sub(1, q_pos - 1)
		qstr = rest:sub(q_pos + 1)
	end
	local addr, port = parse_host_port(hp)
	if not addr or user == "" or has_ctrl(user) then return nil, nil, nil, nil end
	return user, addr, port, parse_query(qstr), frag
end

local function apply_transport_tls(node, addr, params, default_sec)
	local ttype = (params.type or "tcp"):lower()
	if ttype == "raw" then ttype = "tcp" end
	if ttype == "h2" then ttype = "http" end
	if ttype == "splithttp" then ttype = "xhttp" end
	node.transport = ttype

	if ttype == "ws" then
		node.ws_host = trim(params.host or "")
		node.ws_path = (params.path and params.path ~= "") and params.path or "/"
	elseif ttype == "http" then
		node.http_host = trim(params.host or "")
		node.http_path = (params.path and params.path ~= "") and params.path or "/"
	elseif ttype == "httpupgrade" then
		node.httpupgrade_host = trim(params.host or "")
		node.httpupgrade_path = (params.path and params.path ~= "") and params.path or "/"
	elseif ttype == "grpc" then
		node.grpc_serviceName = trim(params.servicename or params.path or "")
		node.grpc_mode = trim(params.mode or "gun")
	elseif ttype == "tcp" then
		node.tcp_guise = trim(params.headertype or "none")
	end

	local sec = (params.security or default_sec or ""):lower()
	if sec == "" and params.flow and params.flow ~= "" then sec = "tls" end
	local sni = trim(params.sni or params.peer or "")
	if sni == "" then sni = trim(params.host or "") end
	if sni == "" then sni = addr end

	if sec == "tls" or sec == "reality" then
		node.tls = "1"
		node.tls_serverName = sni
		node.alpn = trim(params.alpn or "")
		node.tls_allowInsecure = (params.allowinsecure == "1" or params.insecure == "1" or params.allowinsecure == "true" or params.insecure == "true") and "1" or "0"
		local fp = trim(params.fp or "")
		if fp ~= "" or sec == "reality" then
			node.utls = "1"
			node.fingerprint = (fp ~= "") and fp or "chrome"
		else
			node.utls = "0"
		end
		if sec == "reality" then
			node.reality = "1"
			node.reality_publicKey = trim(params.pbk or "")
			node.reality_shortId = trim(params.sid or "")
			node.reality_spiderX = (params.spx and params.spx ~= "") and params.spx or "/"
		end
	else
		node.tls = "0"
	end
end

function M.parse_vless_uri(uri)
	uri = trim(uri)
	if uri == "" or has_ctrl(uri) then
		return nil, "Link VLESS rỗng hoặc chứa ký tự điều khiển không hợp lệ!"
	end
	if uri:sub(1, 8):lower() ~= "vless://" then
		return nil, "Chỉ hỗ trợ định dạng chuẩn vless://..."
	end
	local uuid, addr, port, params, frag = split_uri_core(uri, 8)
	if not addr or #uuid > 64 then
		return nil, "Cấu trúc UUID@host:port trong link VLESS không hợp lệ!"
	end
	local node = {
		remarks = sanitize_remarks(frag, "DD-VLESS"),
		type = "sing-box",
		protocol = "vless",
		address = addr,
		port = port,
		uuid = uuid,
		encryption = (params.encryption and params.encryption ~= "") and params.encryption or "none",
		flow = trim(params.flow or ""),
		mux = "0",
		timeout = "60",
	}
	apply_transport_tls(node, addr, params, "")
	return node
end

function M.parse_any_uri(uri, cjson_mod)
	uri = trim(uri)
	if uri == "" or has_ctrl(uri) then
		return nil, "Link node rỗng hoặc chứa ký tự điều khiển không hợp lệ!"
	end
	local low = uri:lower()
	if low:sub(1, 8) == "vless://" then
		return M.parse_vless_uri(uri)
	elseif low:sub(1, 9) == "trojan://" then
		local pwd, addr, port, params, frag = split_uri_core(uri, 9)
		if not addr then return nil, "Link Trojan không hợp lệ!" end
		local node = {
			remarks = sanitize_remarks(frag, "DD-Trojan"),
			type = "sing-box", protocol = "trojan",
			address = addr, port = port, password = pwd,
			mux = "0", timeout = "60",
		}
		apply_transport_tls(node, addr, params, "tls")
		return node
	elseif low:sub(1, 8) == "vmess://" then
		local raw_json = b64_decode(uri:sub(9))
		if raw_json == "" then return nil, "Không giải mã được Base64 link VMess!" end
		local obj = cjson_mod and cjson_mod.decode(raw_json)
		if type(obj) ~= "table" then
			local ok, c2 = pcall(require, "cjson.safe")
			if ok and c2 then obj = c2.decode(raw_json) end
		end
		if type(obj) ~= "table" then return nil, "Nội dung JSON của VMess không hợp lệ!" end
		local addr, port = parse_host_port(tostring(obj.add or "") .. ":" .. tostring(obj.port or "443"))
		local uuid = trim(obj.id or "")
		if not addr or uuid == "" or has_ctrl(addr) or has_ctrl(uuid) then
			return nil, "Thiếu thông tin server/UUID trong VMess!"
		end
		local node = {
			remarks = sanitize_remarks(obj.ps or "", "DD-VMess"),
			type = "sing-box", protocol = "vmess",
			address = addr, port = port, uuid = uuid,
			security = trim(obj.scy or "auto"),
			mux = "0", timeout = "60",
		}
		local params = {
			type = tostring(obj.net or "tcp"),
			host = tostring(obj.host or ""),
			path = tostring(obj.path or "/"),
			security = tostring(obj.tls or ""),
			sni = tostring(obj.sni or obj.host or ""),
			fp = tostring(obj.fp or ""),
			alpn = tostring(obj.alpn or ""),
		}
		apply_transport_tls(node, addr, params, "")
		return node
	elseif low:sub(1, 5) == "ss://" then
		local body = uri:sub(6)
		local frag = ""
		local hp = body:find("#", 1, true)
		if hp then frag = body:sub(hp + 1); body = body:sub(1, hp - 1) end
		body = body:gsub("/%?.*$", ""):gsub("%?.*$", "")
		local userinfo, hostpart = body:match("^([^@]+)@(.+)$")
		if not userinfo then
			local dec = b64_decode(body)
			userinfo, hostpart = dec:match("^([^@]+)@(.+)$")
		elseif not userinfo:find(":", 1, true) then
			userinfo = b64_decode(userinfo)
		end
		if not userinfo or not hostpart then return nil, "Link Shadowsocks không hợp lệ!" end
		local method, pwd = userinfo:match("^([^:]+):(.+)$")
		local addr, port = parse_host_port(hostpart)
		if not method or not pwd or not addr or has_ctrl(method) or has_ctrl(pwd) then
			return nil, "Cấu trúc ss:// không hợp lệ!"
		end
		return {
			remarks = sanitize_remarks(frag, "DD-SS"),
			type = "sing-box", protocol = "shadowsocks",
			address = addr, port = port, method = trim(method), password = pwd,
			mux = "0", timeout = "60",
		}
	elseif low:sub(1, 6) == "hy2://" or low:sub(1, 12) == "hysteria2://" then
		local plen = (low:sub(1, 6) == "hy2://") and 6 or 12
		local pwd, addr, port, params, frag = split_uri_core(uri, plen)
		if not addr then return nil, "Link Hysteria2 không hợp lệ!" end
		return {
			remarks = sanitize_remarks(frag, "DD-Hy2"),
			type = "sing-box", protocol = "hysteria2",
			address = addr, port = port, password = pwd,
			tls = "1",
			tls_serverName = trim(params.sni or addr),
			tls_allowInsecure = (params.insecure == "1" or params.allowinsecure == "1" or params.insecure == "true") and "1" or "0",
			timeout = "60",
		}
	elseif low:sub(1, 7) == "tuic://" then
		local up, addr, port, params, frag = split_uri_core(uri, 7)
		if not addr then return nil, "Link TUIC không hợp lệ!" end
		local uuid, pwd = up:match("^([^:]+):(.*)$")
		if not uuid then return nil, "Link TUIC thiếu UUID:password!" end
		return {
			remarks = sanitize_remarks(frag, "DD-TUIC"),
			type = "sing-box", protocol = "tuic",
			address = addr, port = port, uuid = trim(uuid), password = pwd,
			tls = "1",
			tls_serverName = trim(params.sni or addr),
			alpn = trim(params.alpn or "h3"),
			tls_allowInsecure = (params.allow_insecure == "1" or params.insecure == "1" or params.allow_insecure == "true") and "1" or "0",
			timeout = "60",
		}
	elseif low:sub(1, 8) == "socks://" or low:sub(1, 9) == "socks5://" then
		local plen = (low:sub(1, 8) == "socks://") and 8 or 9
		local up, addr, port, _, frag = split_uri_core(uri, plen)
		if not addr then return nil, "Link SOCKS không hợp lệ!" end
		local user, pwd = "", ""
		if up ~= "" then
			local u, p = up:match("^([^:]+):(.*)$")
			if u then user, pwd = u, p else user = up end
			if not user:find(":", 1, true) and pwd == "" then
				local dec = b64_decode(user)
				local du, dp = dec:match("^([^:]+):(.*)$")
				if du then user, pwd = du, dp end
			end
		end
		return {
			remarks = sanitize_remarks(frag, "DD-SOCKS"),
			type = "sing-box", protocol = "socks",
			address = addr, port = port,
			username = trim(user), password = pwd,
			timeout = "60",
		}
	end
	return nil, "Định dạng node chưa hỗ trợ (hỗ trợ vless/vmess/trojan/ss/hy2/tuic/socks hoặc sub http/https)!"
end

function M.parse_uri_list(text, cjson_mod)
	local nodes = {}
	local sub_url = ""
	local errs = {}
	if type(text) ~= "string" then return nodes, sub_url, errs end
	for raw_line in (text .. "\n"):gmatch("([^\r\n]*)\r?\n") do
		local line = trim(raw_line)
		if line ~= "" and line:sub(1, 1) ~= "#" then
			local low = line:lower()
			if low:sub(1, 7) == "http://" or low:sub(1, 8) == "https://" then
				if not has_ctrl(line) then sub_url = line end
			else
				local n, err = M.parse_any_uri(line, cjson_mod)
				if n then
					if #nodes < MAX_BATCH_NODES then
						nodes[#nodes + 1] = n
					else
						errs[#errs + 1] = "Vượt quá giới hạn " .. tostring(MAX_BATCH_NODES) .. " node mỗi lần dán!"
					end
				else
					errs[#errs + 1] = err
				end
			end
		end
	end
	return nodes, sub_url, errs
end

local function file_has_exec(ctx, path)
	if ctx.file_exists and ctx.file_exists(path) then return true end
	local f = io.open(path, "r")
	if f then f:close(); return true end
	return false
end

local ENGINE_ORDER = { "passwall2", "passwall", "homeproxy", "nikki" }
local ENGINE_LABELS = {
	passwall2 = "PassWall 2 (sing-box)",
	passwall = "PassWall",
	homeproxy = "HomeProxy (sing-box)",
	nikki = "Nikki (Mihomo)",
}

local function init_path_for(eng)
	if eng == "passwall2" and os.getenv("DOANDUY_PW_INIT_BIN") then
		return os.getenv("DOANDUY_PW_INIT_BIN")
	end
	return "/etc/init.d/" .. eng
end

local function detect_engines(ctx)
	local list = {}
	for _, eng in ipairs(ENGINE_ORDER) do
		if file_has_exec(ctx, init_path_for(eng)) then
			list[#list + 1] = { id = eng, label = ENGINE_LABELS[eng] or eng }
		end
	end
	return list
end

local function read_pw_mode(ctx)
	local s = ctx.read_file(PW_MODE_CONF) or ""
	local bmode = s:match("PW_BIND_MODE=([a-z]+)") or "auto"
	local biface = s:match("PW_BIND_IFACE=([A-Za-z0-9_.-]+)") or ""
	local bdev = s:match("PW_BIND_DEV=([A-Za-z0-9_.-]+)") or ""
	local eng = s:match("PW_ENGINE=([A-Za-z0-9_.-]+)") or ""
	return bmode, biface, bdev, eng
end

local function write_pw_mode(ctx, bmode, biface, bdev, eng)
	local content = string.format("PW_BIND_MODE=%s\nPW_BIND_IFACE=%s\nPW_BIND_DEV=%s\nPW_ENGINE=%s\n",
		bmode or "auto", biface or "", bdev or "", eng or "passwall2")
	if ctx.write_atomic then
		return ctx.write_atomic(PW_MODE_CONF, content)
	end
	local f = io.open(PW_MODE_CONF, "w")
	if not f then return false end
	f:write(content); f:close()
	return true
end

local function resolve_iface_dev(ctx, iface)
	if not iface or iface == "" or not ctx.is_safe_name(iface) then return "" end
	local ok, raw = ctx.exec_argv("ubus", { "call", "network.interface." .. iface, "status" })
	if ok and raw and raw ~= "" and ctx.cjson then
		local st = ctx.cjson.decode(raw)
		if type(st) == "table" then
			local d = st.l3_device or st.device or ""
			if ctx.is_safe_name(d) then return d end
		end
	end
	local cfg_d = trim(ctx.uci_get("network." .. iface .. ".device") or "")
	if ctx.is_safe_name(cfg_d) then return cfg_d end
	return ""
end

local function is_engine_running(ctx, eng)
	if eng == "passwall2" or eng == "passwall" then
		local ok1, out1 = ctx.exec_argv("pgrep", { "-f", "sing-box.*" .. eng })
		if ok1 and trim(out1) ~= "" then return true end
		local ok2, out2 = ctx.exec_argv("pgrep", { "-f", "xray.*" .. eng })
		if ok2 and trim(out2) ~= "" then return true end
	elseif eng == "homeproxy" then
		local ok, out = ctx.exec_argv("pgrep", { "-f", "homeproxy" })
		if ok and trim(out) ~= "" then return true end
	elseif eng == "nikki" then
		local ok, out = ctx.exec_argv("pgrep", { "-f", "mihomo" })
		if ok and trim(out) ~= "" then return true end
	end
	return false
end

local function pick_engine(req_eng, engines, ctx, saved_eng)
	local want = trim(req_eng or ""):lower()
	local map = {}
	for _, e in ipairs(engines) do map[e.id] = true end
	if want ~= "" and want ~= "auto" and map[want] then return want end
	if saved_eng ~= "" and map[saved_eng] then return saved_eng end
	for _, e in ipairs(engines) do
		if is_engine_running(ctx, e.id) then return e.id end
	end
	return engines[1] and engines[1].id or ""
end

local function collect_uci_dd_sections(ctx, pkg, sec_type)
	local ok_u, out_u = ctx.exec_argv("uci", { "-q", "show", pkg })
	local secs, map = {}, {}
	if not ok_u or type(out_u) ~= "string" then return secs end
	for line in out_u:gmatch("[^\r\n]+") do
		local sid, val = line:match("^[^.]+%.([A-Za-z0-9_]+)=" .. sec_type .. "$")
		if sid and (sid == PW_NODE_ID or sid:match("^dd_node_%d+$")) and not map[sid] then
			map[sid] = { id = sid, fields = {} }
			secs[#secs + 1] = map[sid]
		else
			local s2, k2, v2 = line:match("^[^.]+%.([A-Za-z0-9_]+)%.([A-Za-z0-9_]+)=(.*)$")
			if s2 and map[s2] and k2 then
				local cleaned = trim(v2):gsub("^'(.*)'$", "%1")
				map[s2].fields[k2] = cleaned
			end
		end
	end
	table.sort(secs, function(a, b)
		if a.id == PW_NODE_ID and b.id ~= PW_NODE_ID then return true end
		if b.id == PW_NODE_ID and a.id ~= PW_NODE_ID then return false end
		local na = tonumber(a.id:match("^dd_node_(%d+)$")) or 9999
		local nb = tonumber(b.id:match("^dd_node_(%d+)$")) or 9999
		if na ~= nb then return na < nb end
		return a.id < b.id
	end)
	return secs
end

local function node_dedup_key(proto, addr, port, cred)
	return string.lower(trim(proto or "")) .. "|" .. string.lower(trim(addr or "")) .. "|" .. tostring(port or "") .. "|" .. trim(cred or "")
end

local function list_nikki_proxies(ctx)
	local raw = ctx.read_file and ctx.read_file("/etc/nikki/mixin.yaml") or ""
	if raw == "" then return {} end
	local items, cur = {}, nil
	for line in (raw .. "\n"):gmatch("([^\r\n]*)\r?\n") do
		if line:match("^proxy%-groups:") then break end
		if line:match("^%s*%-%s+") then
			local idx = #items + 1
			local fallback = "proxy_" .. tostring(idx)
			cur = { id = fallback, remarks = fallback, protocol = "", address = "", port = "", cred = "", lines = {} }
			items[idx] = cur
		end
		if cur and line ~= "" then
			if not line:match("^%s*interface%-name:") then
				cur.lines[#cur.lines + 1] = line
			end
			local nm = line:match('^%s*%-%s*name:%s*"?(.-)"?%s*$') or line:match('^%s*name:%s*"?(.-)"?%s*$')
			if nm and nm ~= "" then
				cur.id = nm
				cur.remarks = nm
			end
			local k, v = line:match("^%s*%-?%s*([A-Za-z0-9_-]+):%s*(.-)%s*$")
			if k and v then
				v = v:gsub('^"(.*)"$', "%1")
				if k == "type" then cur.protocol = v
				elseif k == "server" then cur.address = v
				elseif k == "port" then cur.port = v
				elseif k == "uuid" or k == "password" then cur.cred = v
				end
			end
		end
	end
	return items
end

local function list_saved_nodes(ctx, eng)
	local res = {}
	if eng == "passwall2" or eng == "passwall" then
		local opt_node = (eng == "passwall") and "tcp_node" or "node"
		local active_id = trim(ctx.uci_get(eng .. ".@global[0]." .. opt_node) or "")
		for _, s in ipairs(collect_uci_dd_sections(ctx, eng, "nodes")) do
			local f = s.fields
			res[#res + 1] = {
				id = s.id,
				remarks = f.remarks or s.id,
				protocol = f.protocol or "",
				address = f.address or "",
				port = f.port or "",
				outbound_iface = f.outbound_iface or "",
				active = (active_id == s.id or active_id == "dd_vless_urltest"),
				pinned = (active_id == s.id)
			}
		end
	elseif eng == "homeproxy" then
		local active_id = trim(ctx.uci_get("homeproxy.config.main_node") or "")
		for _, s in ipairs(collect_uci_dd_sections(ctx, "homeproxy", "node")) do
			local f = s.fields
			res[#res + 1] = {
				id = s.id,
				remarks = f.label or s.id,
				protocol = f.type or "",
				address = f.address or "",
				port = f.port or "",
				outbound_iface = f.outbound_interface or "",
				active = (active_id == s.id),
				pinned = (active_id == s.id)
			}
		end
	elseif eng == "nikki" then
		local active = (trim(ctx.uci_get("nikki.config.enabled") or "") == "1")
		for _, it in ipairs(list_nikki_proxies(ctx)) do
			res[#res + 1] = {
				id = it.id,
				remarks = it.remarks,
				protocol = it.protocol,
				address = it.address,
				port = it.port,
				outbound_iface = "",
				active = active,
				pinned = false
			}
		end
	end
	return res
end

function M.status(ctx)
	local engines = detect_engines(ctx)
	local bmode, biface, bdev, saved_eng = read_pw_mode(ctx)
	local eng = pick_engine("", engines, ctx, saved_eng)
	local inst = (#engines > 0)
	local enabled, running, node_id, remarks, addr, port, proto, proxy_way, proxy_mode = false, false, "", "", "", "", "", "tproxy", "global"
	local nodes = (eng ~= "") and list_saved_nodes(ctx, eng) or {}
	local nodes_count = #nodes

	if eng == "passwall2" or eng == "passwall" then
		enabled = (trim(ctx.uci_get(eng .. ".@global[0].enabled") or "") == "1")
		running = is_engine_running(ctx, eng)
		local opt_node = (eng == "passwall") and "tcp_node" or "node"
		node_id = trim(ctx.uci_get(eng .. ".@global[0]." .. opt_node) or "")
		remarks = (node_id ~= "") and trim(ctx.uci_get(eng .. "." .. node_id .. ".remarks") or "") or ""
		addr = (node_id ~= "") and trim(ctx.uci_get(eng .. "." .. node_id .. ".address") or "") or ""
		port = (node_id ~= "") and trim(ctx.uci_get(eng .. "." .. node_id .. ".port") or "") or ""
		proto = (node_id ~= "") and trim(ctx.uci_get(eng .. "." .. node_id .. ".protocol") or "") or ""
		proxy_way = trim(ctx.uci_get(eng .. ".@global_forwarding[0].tcp_proxy_way") or "redirect")
		proxy_mode = trim(ctx.uci_get(eng .. ".@global[0].tcp_proxy_mode") or "global")
		if node_id == "dd_vless_urltest" and #nodes > 0 then
			nodes_count = #nodes
		elseif nodes_count == 0 and node_id ~= "" and node_id ~= "rulenode" and node_id ~= "examplenode" then
			nodes_count = 1
		end
		local chk_id = (node_id == "dd_vless_urltest" and nodes[1]) and nodes[1].id or node_id
		local out_dev = (chk_id ~= "") and trim(ctx.uci_get(eng .. "." .. chk_id .. ".outbound_iface") or "") or ""
		local cproxy = (chk_id ~= "") and trim(ctx.uci_get(eng .. "." .. chk_id .. ".chain_proxy") or "") or ""
		if cproxy == "3" and out_dev ~= "" and bmode ~= "hybrid" then
			bmode = "specific"; bdev = out_dev
		end
	elseif eng == "homeproxy" then
		running = is_engine_running(ctx, "homeproxy")
		node_id = trim(ctx.uci_get("homeproxy.config.main_node") or "")
		enabled = running or (node_id ~= "" and node_id ~= "nil")
		remarks = (node_id ~= "") and trim(ctx.uci_get("homeproxy." .. node_id .. ".label") or "") or ""
		addr = (node_id ~= "") and trim(ctx.uci_get("homeproxy." .. node_id .. ".address") or "") or ""
		port = (node_id ~= "") and trim(ctx.uci_get("homeproxy." .. node_id .. ".port") or "") or ""
		proto = (node_id ~= "") and trim(ctx.uci_get("homeproxy." .. node_id .. ".type") or "") or ""
		if nodes_count == 0 and addr ~= "" then nodes_count = 1 end
	elseif eng == "nikki" then
		enabled = (trim(ctx.uci_get("nikki.config.enabled") or "") == "1")
		running = is_engine_running(ctx, "nikki")
		node_id = "nikki_mixin"
		remarks = trim(ctx.uci_get("nikki.dd_sub.name") or "Nikki Config")
		if nodes_count == 0 and enabled then nodes_count = 1 end
	end

	local wans = ctx.discover_wans and ctx.discover_wans() or {}
	local cands = {}
	if type(wans) == "table" then
		for _, w in ipairs(wans) do
			cands[#cands + 1] = {
				iface = w.iface, dev = w.dev, wan_kind = w.wan_kind or "",
				state = w.state or "UP", ip = w.ip or "",
				tunnel_only = (w.tunnel_only == true or w.tunnel_only == 1)
			}
		end
	end
	return {
		success = true,
		installed = inst,
		engines = engines,
		engine = eng,
		enabled = enabled,
		running = running,
		node_id = node_id,
		remarks = remarks,
		address = addr,
		port = port,
		protocol = proto,
		nodes_count = nodes_count,
		nodes = nodes,
		bind_mode = bmode,
		bind_iface = biface,
		bind_dev = bdev,
		tcp_proxy_way = proxy_way,
		tcp_proxy_mode = proxy_mode,
		mwan_enabled = (trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") == "1"),
		wan_candidates = cands,
	}
end

local function reload_mwan_if_enabled(ctx)
	if trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") == "1" then
		ctx.exec_argv("/etc/init.d/doanduy_mwan", { "reload" })
	end
end

local function clear_passwall_dd_nodes(ctx, pkg)
	ctx.exec_argv("uci", { "-q", "delete", pkg .. "." .. PW_NODE_ID })
	ctx.exec_argv("uci", { "-q", "delete", pkg .. ".dd_vless_urltest" })
	for _, s in ipairs(collect_uci_dd_sections(ctx, pkg, "nodes")) do
		ctx.exec_argv("uci", { "-q", "delete", pkg .. "." .. s.id })
	end
	for i = 1, MAX_BATCH_NODES do
		ctx.exec_argv("uci", { "-q", "delete", pkg .. ".dd_node_" .. tostring(i) })
	end
end

local function rebuild_pw_urltest(ctx, pkg, node_ids, bmode, bdev)
	ctx.exec_argv("uci", { "-q", "delete", pkg .. ".dd_vless_urltest" })
	for _, nid in ipairs(node_ids) do
		ctx.exec_argv("uci", { "set", pkg .. "." .. nid .. ".mux=0" })
		if bmode == "specific" or bmode == "hybrid" then
			ctx.exec_argv("uci", { "set", pkg .. "." .. nid .. ".chain_proxy=3" })
			ctx.exec_argv("uci", { "set", pkg .. "." .. nid .. ".outbound_iface=" .. bdev })
		else
			ctx.exec_argv("uci", { "-q", "delete", pkg .. "." .. nid .. ".chain_proxy" })
			ctx.exec_argv("uci", { "-q", "delete", pkg .. "." .. nid .. ".outbound_iface" })
		end
	end
	local has_singbox = file_has_exec(ctx, "/usr/bin/sing-box")
	if #node_ids >= 2 and (pkg == "passwall2" or has_singbox) then
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest=nodes" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.remarks=DD-Auto-BestPing (" .. tostring(#node_ids) .. ")" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.type=sing-box" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.protocol=_urltest" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.urltest_url=https://www.gstatic.com/generate_204" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.urltest_interval=30s" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.urltest_tolerance=50" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.urltest_idle_timeout=10m" })
		ctx.exec_argv("uci", { "set", pkg .. ".dd_vless_urltest.urltest_interrupt_exist_connections=0" })
		for _, nid in ipairs(node_ids) do
			ctx.exec_argv("uci", { "add_list", pkg .. ".dd_vless_urltest.urltest_node=" .. nid })
		end
		return "dd_vless_urltest"
	end
	return node_ids[1]
end

local function apply_passwall_family(ctx, pkg, nodes, bmode, bdev, pmode, pway, force_node)
	local existing = collect_uci_dd_sections(ctx, pkg, "nodes")
	local existing_by_key, existing_set, max_idx = {}, {}, 0
	local node_ids = {}
	for _, s in ipairs(existing) do
		local f = s.fields
		local k = node_dedup_key(f.protocol, f.address, f.port, f.uuid or f.password or f.username)
		if k ~= "|||" then existing_by_key[k] = s.id end
		existing_set[s.id] = true
		node_ids[#node_ids + 1] = s.id
		local num = tonumber(s.id:match("^dd_node_(%d+)$"))
		if num and num > max_idx then max_idx = num end
	end

	local added_ids = {}
	if #nodes > 0 then
		for _, n in ipairs(nodes) do
			local dk = node_dedup_key(n.protocol, n.address, n.port, n.uuid or n.password or n.username)
			local nid = existing_by_key[dk]
			if not nid then
				if #node_ids == 0 and #nodes == 1 then
					nid = PW_NODE_ID
				else
					max_idx = max_idx + 1
					nid = "dd_node_" .. tostring(max_idx)
				end
				existing_by_key[dk] = nid
				existing_set[nid] = true
				node_ids[#node_ids + 1] = nid
				added_ids[#added_ids + 1] = nid
			end
			ctx.exec_argv("uci", { "set", pkg .. "." .. nid .. "=nodes" })
			for k, v in pairs(n) do
				if v ~= nil and v ~= "" then
					ctx.exec_argv("uci", { "set", pkg .. "." .. nid .. "." .. k .. "=" .. tostring(v) })
				end
			end
		end
	end

	if #node_ids == 0 then
		local opt_node = (pkg == "passwall") and "tcp_node" or "node"
		local cur = trim(ctx.uci_get(pkg .. ".@global[0]." .. opt_node) or "")
		if cur ~= "" and cur ~= "rulenode" and cur ~= "examplenode" then
			node_ids[1] = cur
		else
			return nil, "Vui lòng dán ít nhất 1 link node (hoặc danh sách nhiều dòng) trước khi kích hoạt!"
		end
	end

	local opt_node = (pkg == "passwall") and "tcp_node" or "node"
	local cur_global = trim(ctx.uci_get(pkg .. ".@global[0]." .. opt_node) or "")
	local best_target = rebuild_pw_urltest(ctx, pkg, node_ids, bmode, bdev)
	local target_node = best_target
	if force_node and force_node ~= "" and existing_set[force_node] then
		target_node = force_node
	elseif #nodes == 0 and cur_global ~= "" and cur_global ~= "rulenode" and cur_global ~= "examplenode" and (existing_set[cur_global] or cur_global == "dd_vless_urltest") then
		target_node = (cur_global == "dd_vless_urltest" and best_target ~= "dd_vless_urltest") and best_target or cur_global
	end

	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].enabled=1" })
	if pkg == "passwall" then
		ctx.exec_argv("uci", { "set", pkg .. ".@global[0].tcp_node=" .. target_node })
		ctx.exec_argv("uci", { "set", pkg .. ".@global[0].udp_node=" .. target_node })
	else
		ctx.exec_argv("uci", { "set", pkg .. ".@global[0].node=" .. target_node })
	end
	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].localhost_proxy=1" })
	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].client_proxy=1" })
	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].tcp_proxy_mode=" .. pmode })
	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].udp_proxy_mode=" .. pmode })
	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].direct_dns_query_strategy=UseIPv4" })
	ctx.exec_argv("uci", { "set", pkg .. ".@global[0].remote_dns_query_strategy=UseIPv4" })
	ctx.exec_argv("uci", { "set", pkg .. ".@global_delay[0].start_delay=5" })
	if pkg == "passwall2" then
		ctx.exec_argv("uci", { "set", pkg .. ".@global_singbox[0].sniff_override_destination=1" })
	else
		ctx.exec_argv("uci", { "set", pkg .. ".@global_xray[0].sniffing_override_dest=1" })
	end
	ctx.exec_argv("uci", { "set", pkg .. ".@global_forwarding[0].ipv6_tproxy=0" })
	ctx.exec_argv("uci", { "set", pkg .. ".@global_forwarding[0].tcp_proxy_way=" .. pway })
	local ok_cmt = ctx.exec_argv("uci", { "commit", pkg })
	if not ok_cmt then return nil, "Lỗi lưu cấu hình UCI cho " .. pkg end
	return target_node, nil, #node_ids
end

local function apply_homeproxy(ctx, nodes, bmode, bdev, pmode)
	local existing = collect_uci_dd_sections(ctx, "homeproxy", "node")
	local existing_by_key, existing_set, max_idx = {}, {}, 0
	local node_ids = {}
	for _, s in ipairs(existing) do
		local f = s.fields
		local k = node_dedup_key(f.type, f.address, f.port, f.uuid or f.password)
		if k ~= "|||" then existing_by_key[k] = s.id end
		existing_set[s.id] = true
		node_ids[#node_ids + 1] = s.id
		local num = tonumber(s.id:match("^dd_node_(%d+)$"))
		if num and num > max_idx then max_idx = num end
	end
	if #nodes == 0 and #node_ids == 0 then
		return nil, "Vui lòng dán ít nhất 1 link node để cấu hình HomeProxy!"
	end
	for _, n in ipairs(nodes) do
		local dk = node_dedup_key(n.protocol or "vless", n.address, n.port, n.uuid or n.password)
		local nid = existing_by_key[dk]
		if not nid then
			max_idx = max_idx + 1
			nid = "dd_node_" .. tostring(max_idx)
			existing_by_key[dk] = nid
			existing_set[nid] = true
			node_ids[#node_ids + 1] = nid
		end
		ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. "=node" })
		ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".label=" .. (n.remarks or ("DD-" .. nid)) })
		ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".type=" .. (n.protocol or "vless") })
		ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".address=" .. n.address })
		ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".port=" .. n.port })
		if n.uuid then ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".uuid=" .. n.uuid }) end
		if n.password then ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".password=" .. n.password }) end
		if n.flow and n.flow ~= "" then ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".flow=" .. n.flow }) end
		if n.tls == "1" then
			ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".tls=1" })
			ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".security=" .. (n.reality == "1" and "reality" or "tls") })
			if n.tls_serverName then
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".sni=" .. n.tls_serverName })
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".tls_sni=" .. n.tls_serverName })
			end
			if n.fingerprint then
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".fp=" .. n.fingerprint })
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".utls_fp=" .. n.fingerprint })
			end
			if n.reality_publicKey then
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".pbk=" .. n.reality_publicKey })
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".reality_public_key=" .. n.reality_publicKey })
			end
			if n.reality_shortId then
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".sid=" .. n.reality_shortId })
				ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".reality_short_id=" .. n.reality_shortId })
			end
		end
		if n.transport then
			ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".transport=" .. n.transport })
			if n.ws_path then ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".ws_path=" .. n.ws_path }) end
			if n.ws_host then ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".ws_host=" .. n.ws_host }) end
		end
	end
	for _, nid in ipairs(node_ids) do
		if (bmode == "specific" or bmode == "hybrid") and bdev ~= "" then
			ctx.exec_argv("uci", { "set", "homeproxy." .. nid .. ".outbound_interface=" .. bdev })
		else
			ctx.exec_argv("uci", { "-q", "delete", "homeproxy." .. nid .. ".outbound_interface" })
		end
	end
	local cur_main = trim(ctx.uci_get("homeproxy.config.main_node") or "")
	local chosen = (cur_main ~= "" and existing_set[cur_main]) and cur_main or node_ids[1]
	ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=" .. chosen })
	ctx.exec_argv("uci", { "set", "homeproxy.config.routing_mode=" .. (pmode == "chnroute" and "bypass_mainland_china" or "global") })
	ctx.exec_argv("uci", { "commit", "homeproxy" })
	return chosen, nil, #node_ids
end

local function nikki_format_proxy(nm, n, bdev)
	local iface_line = (bdev ~= "") and string.format('    interface-name: "%s"\n', bdev) or ""
	if n.protocol == "vless" then
		return string.format(
			'  - name: "%s"\n    type: vless\n    server: %s\n    port: %s\n    uuid: "%s"\n    tls: %s\n    servername: "%s"\n    network: %s\n%s',
			nm, n.address, n.port, n.uuid or "", (n.tls == "1" and "true" or "false"), n.tls_serverName or n.address, n.transport or "tcp", iface_line)
	elseif n.protocol == "trojan" then
		return string.format(
			'  - name: "%s"\n    type: trojan\n    server: %s\n    port: %s\n    password: "%s"\n    sni: "%s"\n%s',
			nm, n.address, n.port, n.password or "", n.tls_serverName or n.address, iface_line)
	end
	return nil
end

local function nikki_format_stored_proxy(it, bdev)
	if it and it.lines and #it.lines > 0 then
		local out = {}
		for _, ln in ipairs(it.lines) do out[#out + 1] = ln end
		if bdev and bdev ~= "" then
			out[#out + 1] = string.format('    interface-name: "%s"', bdev)
		end
		return table.concat(out, "\n")
	end
	return nil
end

local function apply_nikki(ctx, nodes, sub_url, bdev)
	if sub_url ~= "" then
		ctx.exec_argv("uci", { "set", "nikki.dd_sub=subscription" })
		ctx.exec_argv("uci", { "set", "nikki.dd_sub.name=DOANDUY-Auto" })
		ctx.exec_argv("uci", { "set", "nikki.dd_sub.url=" .. sub_url })
		ctx.exec_argv("uci", { "set", "nikki.dd_sub.enabled=1" })
		ctx.exec_argv("uci", { "set", "nikki.config.enabled=1" })
		ctx.exec_argv("uci", { "set", "nikki.config.test_profile=0" })
		ctx.exec_argv("uci", { "commit", "nikki" })
		return "nikki_mixin", nil, 1
	end
	local merged, by_key = {}, {}
	for _, it in ipairs(list_nikki_proxies(ctx)) do
		local dk = node_dedup_key(it.protocol, it.address, it.port, it.cred)
		local idx = #merged + 1
		merged[idx] = { name = it.remarks, raw_item = it }
		if dk ~= "|||" then by_key[dk] = idx end
	end
	for _, n in ipairs(nodes) do
		if n.protocol == "vless" or n.protocol == "trojan" then
			local dk = node_dedup_key(n.protocol, n.address, n.port, n.uuid or n.password)
			local nm = sanitize_remarks(n.remarks, "DD-" .. tostring(#merged + 1)):gsub("[\"']", "")
			if by_key[dk] then
				merged[by_key[dk]] = { name = nm, node = n }
			else
				local idx = #merged + 1
				local used_nm = {}
				for _, m in ipairs(merged) do used_nm[m.name] = true end
				if used_nm[nm] then nm = nm .. "-" .. tostring(idx) end
				merged[idx] = { name = nm, node = n }
				by_key[dk] = idx
			end
		end
	end
	if #merged == 0 then
		return nil, "Vui lòng dán link node (vless/trojan) hoặc link subscription https://... cho Nikki!"
	end
	local yaml = { "proxies:" }
	local names = {}
	for _, item in ipairs(merged) do
		local block = item.raw_item and nikki_format_stored_proxy(item.raw_item, bdev) or nikki_format_proxy(item.name, item.node, bdev)
		if block then
			yaml[#yaml + 1] = block:gsub("\n$", "")
			names[#names + 1] = item.name
		end
	end
	yaml[#yaml + 1] = 'proxy-groups:\n  - name: PROXY\n    type: url-test\n    url: https://www.gstatic.com/generate_204\n    interval: 30\n    tolerance: 50\n    proxies:'
	for _, nm in ipairs(names) do yaml[#yaml + 1] = string.format('      - "%s"', nm) end
	if not ctx.write_atomic or not ctx.write_atomic("/etc/nikki/mixin.yaml", table.concat(yaml, "\n") .. "\n") then
		return nil, "Không ghi được /etc/nikki/mixin.yaml!"
	end
	ctx.exec_argv("uci", { "set", "nikki.mixin.mixin_file_content=1" })
	ctx.exec_argv("uci", { "set", "nikki.config.enabled=1" })
	ctx.exec_argv("uci", { "set", "nikki.config.test_profile=0" })
	ctx.exec_argv("uci", { "commit", "nikki" })
	return "nikki_mixin", nil, #names
end

local function resolve_smart_mode(ctx, bmode, biface)
	local mwan_on = (trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") == "1")
	local low_wan = trim(ctx.uci_get("doanduy_mwan.main.game_wan") or "")
	if low_wan == "" then low_wan = trim(ctx.uci_get("doanduy_mwan.main.bank_wan") or "") end
	local wans = (type(ctx.discover_wans) == "function") and (ctx.discover_wans() or {}) or {}
	local tun_iface, cell_iface, alt_iface, dir_cnt, up_cnt = "", "", "", 0, 0
	local auto_low_wan, best_dir_rtt = "", 999999
	for _, w in ipairs(wans) do
		local st = tostring(w.state or "")
		if w.ubus_up == 1 and (st == "UP" or st == "READY") then
			local is_tun = (w.tunnel_only == true or tonumber(w.tunnel_only) == 1)
			if not is_tun then
				dir_cnt = dir_cnt + 1
				local rnum = tonumber(w.rtt_ms)
				if rnum and rnum > 0 and rnum < 999 and rnum < best_dir_rtt then
					best_dir_rtt = rnum
					auto_low_wan = tostring(w.iface or "")
				end
			end
		end
	end
	if low_wan == "" and dir_cnt >= 2 and auto_low_wan ~= "" then
		low_wan = auto_low_wan
	end
	dir_cnt = 0
	for _, w in ipairs(wans) do
		local st = tostring(w.state or "")
		if w.ubus_up == 1 and (st == "UP" or st == "READY") then
			up_cnt = up_cnt + 1
			local wname = tostring(w.iface or "")
			local is_tun = (w.tunnel_only == true or tonumber(w.tunnel_only) == 1)
			local is_cell = (tostring(w.wan_kind or "") == "5g_modem")
			local is_low = (low_wan ~= "" and wname == low_wan)
			if is_tun and tun_iface == "" then tun_iface = wname end
			if not is_low then
				if alt_iface == "" then alt_iface = wname end
				if is_cell and cell_iface == "" then cell_iface = wname end
			end
			if not is_tun then dir_cnt = dir_cnt + 1 end
		end
	end
	if mwan_on and (tun_iface ~= "" or cell_iface ~= "" or (low_wan ~= "" and alt_iface ~= "")) and dir_cnt >= 1 then
		local chosen = (biface ~= "" and biface) or (tun_iface ~= "" and tun_iface) or (cell_iface ~= "" and cell_iface) or alt_iface
		return "hybrid", chosen
	elseif up_cnt >= 1 and (tun_iface ~= "" or cell_iface ~= "") then
		local chosen = (biface ~= "" and biface) or (tun_iface ~= "" and tun_iface) or cell_iface
		return "specific", chosen
	elseif mwan_on and up_cnt >= 2 then
		return "multiwan", ""
	end
	return "auto", ""
end

local function fetch_sub_nodes(sub_url, ctx)
	if sub_url == "" then return {} end
	local ok_f, raw = ctx.exec_argv("curl", { "-4", "-fsSL", "-m", "8", sub_url })
	if not ok_f or type(raw) ~= "string" or raw == "" then return {} end
	local text = trim(raw)
	if not text:find("://", 1, true) then
		local dec = b64_decode(text:gsub("%s+", ""))
		if dec ~= "" and dec:find("://", 1, true) then text = dec end
	end
	local parsed = M.parse_uri_list(text, ctx.cjson)
	return parsed or {}
end

function M.quick_setup(req, ctx)
	local engines = detect_engines(ctx)
	if #engines == 0 then
		return { success = false, message = "Router chưa cài đặt PassWall 2, PassWall, HomeProxy hay Nikki!" }
	end
	local _, _, _, saved_eng = read_pw_mode(ctx)
	local eng = pick_engine(req.engine, engines, ctx, saved_eng)
	local uri_text = trim(req.uri or "")
	local bmode = trim(req.bind_mode or "smart"):lower()
	if bmode ~= "smart" and bmode ~= "auto" and bmode ~= "specific" and bmode ~= "multiwan" and bmode ~= "hybrid" then
		bmode = "smart"
	end
	local biface = trim(req.bind_iface or "")
	if bmode == "smart" then
		bmode, biface = resolve_smart_mode(ctx, bmode, biface)
	end
	local pmode = (trim(req.proxy_mode or "global"):lower() == "chnroute") and "chnroute" or "global"
	local pway = (trim(req.tcp_proxy_way or "tproxy"):lower() == "redirect") and "redirect" or "tproxy"

	local nodes, sub_url, errs = M.parse_uri_list(uri_text, ctx.cjson)
	if sub_url ~= "" and (eng == "nikki" or #nodes == 0) and not is_clock_valid() then
		return { success = false, code = "clock_not_ready", message = "Đồng hồ hệ thống chưa đồng bộ NTP (< 2024) — chưa thể tải link Subscription an toàn! Hãy đợi mạng ổn định rồi thử lại." }
	end
	if #nodes == 0 and sub_url ~= "" and eng ~= "nikki" then
		nodes = fetch_sub_nodes(sub_url, ctx)
	end
	if uri_text ~= "" and #nodes == 0 and sub_url == "" then
		return { success = false, message = errs[1] or "Không phân tích được node nào từ danh sách đã dán!" }
	end
	if uri_text ~= "" and #nodes == 0 and sub_url ~= "" and eng ~= "nikki" then
		return { success = false, message = "Không tải hoặc giải mã được node nào từ link Subscription!" }
	end

	local bdev = ""
	if bmode == "specific" or bmode == "hybrid" then
		if biface == "" or not ctx.is_safe_name(biface) then
			return { success = false, message = "Vui lòng chọn 1 Interface chạy V2Ray (ví dụ: duydoan_5g)!" }
		end
		bdev = resolve_iface_dev(ctx, biface)
		if bdev == "" then
			return { success = false, message = "Không tìm thấy card mạng vật lý (l3_device) của interface: " .. biface }
		end
	end

	local prev_bmode, prev_biface, prev_bdev, prev_eng = read_pw_mode(ctx)
	local prev_en = "0"
	local prev_node = ""
	if eng == "passwall2" or eng == "passwall" then
		local _nopt = (eng == "passwall") and "tcp_node" or "node"
		prev_en = trim(ctx.uci_get(eng .. ".@global[0].enabled") or "0")
		prev_node = trim(ctx.uci_get(eng .. ".@global[0]." .. _nopt) or "")
	elseif eng == "homeproxy" then
		prev_node = trim(ctx.uci_get("homeproxy.config.main_node") or "nil")
		prev_en = (prev_node ~= "" and prev_node ~= "nil") and "1" or "0"
	elseif eng == "nikki" then
		prev_en = trim(ctx.uci_get("nikki.config.enabled") or "0")
	end

	local function rollback_proxy_state()
		local function disable_one(e)
			if e == "passwall2" or e == "passwall" then
				ctx.exec_argv("uci", { "set", e .. ".@global[0].enabled=0" })
				ctx.exec_argv("uci", { "commit", e })
			elseif e == "homeproxy" then
				ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=nil" })
				ctx.exec_argv("uci", { "commit", "homeproxy" })
			elseif e == "nikki" then
				ctx.exec_argv("uci", { "set", "nikki.config.enabled=0" })
				ctx.exec_argv("uci", { "commit", "nikki" })
			end
			ctx.exec_argv(init_path_for(e), { "stop" })
		end
		if prev_en == "1" then
			local target_prev = (prev_eng ~= "") and prev_eng or eng
			if target_prev ~= eng then disable_one(eng) end
			if (target_prev == "passwall2" or target_prev == "passwall") and prev_node ~= "" then
				ctx.exec_argv("uci", { "set", target_prev .. ".@global[0]." .. ((target_prev == "passwall") and "tcp_node" or "node") .. "=" .. prev_node })
				if target_prev == "passwall" then
					ctx.exec_argv("uci", { "set", target_prev .. ".@global[0].udp_node=" .. prev_node })
				end
				ctx.exec_argv("uci", { "set", target_prev .. ".@global[0].enabled=1" })
				ctx.exec_argv("uci", { "commit", target_prev })
			elseif target_prev == "homeproxy" and prev_node ~= "" and prev_node ~= "nil" then
				ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=" .. prev_node })
				ctx.exec_argv("uci", { "commit", "homeproxy" })
			elseif target_prev == "nikki" then
				ctx.exec_argv("uci", { "set", "nikki.config.enabled=1" })
				ctx.exec_argv("uci", { "commit", "nikki" })
			end
			if prev_eng ~= "" and prev_bmode ~= "" then
				write_pw_mode(ctx, prev_bmode, prev_biface, prev_bdev, prev_eng)
			end
			ctx.exec_argv(init_path_for(target_prev), { "restart" })
			ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "on" })
			ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "flags" })
		else
			disable_one(eng)
			ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
		end
		reload_mwan_if_enabled(ctx)
	end

	local target_node, a_err, total_cnt
	if eng == "passwall2" or eng == "passwall" then
		target_node, a_err, total_cnt = apply_passwall_family(ctx, eng, nodes, bmode, bdev, pmode, pway)
	elseif eng == "homeproxy" then
		target_node, a_err, total_cnt = apply_homeproxy(ctx, nodes, bmode, bdev, pmode)
	elseif eng == "nikki" then
		target_node, a_err, total_cnt = apply_nikki(ctx, nodes, sub_url, bdev)
	end
	if not target_node then
		return { success = false, message = a_err or "Cấu hình thất bại!" }
	end

	write_pw_mode(ctx, bmode, biface, bdev, eng)
	if eng == "nikki" and sub_url ~= "" then
		ctx.exec_argv(init_path_for(eng), { "update_subscription" })
	end
	-- Restart proxy BEFORE sync + flags so PassWall's recreated nftables table keeps DD_DIRECT_BYPASS intact
	local ok_rst = ctx.exec_argv(init_path_for(eng), { "restart" })
	ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "on" })
	ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "flags" })
	reload_mwan_if_enabled(ctx)
	local running = is_engine_running(ctx, eng)
	if not running then
		for _ = 1, 2 do
			ctx.exec_argv("sleep", { "1" })
			running = is_engine_running(ctx, eng)
			if running then break end
		end
	end
	if not running then
		rollback_proxy_state()
		return {
			success = false,
			rolled_back = true,
			engine = eng,
			node_id = target_node,
			bind_mode = bmode,
			bind_iface = biface,
			bind_dev = bdev,
			running = false,
			message = string.format("[%s] Tiến trình Proxy không khởi chạy được (init=%s) — đã tự hoàn tác về trạng thái an toàn trước đó!",
				ENGINE_LABELS[eng] or eng, tostring(ok_rst))
		}
	end

	local socks_port = tonumber(ctx.uci_get(eng .. ".@global[0].node_socks_port")) or (eng == "nikki" and 7893 or 1070)
	local ok_p, ip_out = ctx.exec_argv("curl", { "-4", "-sS", "-m", "6", "--socks5-hostname", "127.0.0.1:" .. tostring(socks_port), "https://api.ipify.org" })
	local exit_ip = ok_p and trim(ip_out) or ""
	if exit_ip == "" and (eng == "passwall2" or eng == "passwall") then
		local ok_h, hcode = ctx.exec_argv("curl", { "-4", "-sS", "-m", "5", "--socks5-hostname", "127.0.0.1:" .. tostring(socks_port), "-o", "/dev/null", "-w", "%{http_code}", "https://cp.cloudflare.com/generate_204" })
		if not (ok_h and trim(hcode) == "204") then
			-- Verify whether direct WAN is online before rejecting/rolling back dead proxy
			local ok_wan, wcode = ctx.exec_argv("curl", { "-4", "-sS", "-m", "3", "-o", "/dev/null", "-w", "%{http_code}", "https://cp.cloudflare.com/generate_204" })
			if ok_wan and trim(wcode) == "204" then
				rollback_proxy_state()
				return {
					success = false,
					rolled_back = true,
					engine = eng,
					node_id = target_node,
					bind_mode = bmode,
					bind_iface = biface,
					bind_dev = bdev,
					running = false,
					message = string.format("[%s] Proxy chạy nhưng không thông mạng qua SOCKS:%d dù WAN trực tiếp vẫn online — đã tự hoàn tác để tránh mất mạng LAN!",
						ENGINE_LABELS[eng] or eng, socks_port)
				}
			end
		end
	end
	local eff_cnt = total_cnt or ((#nodes > 0) and #nodes or 1)
	local rmk = (target_node == "dd_vless_urltest") and ("Auto-BestPing (" .. tostring(eff_cnt) .. " node)")
		or trim(ctx.uci_get(eng .. "." .. target_node .. ".remarks") or ctx.uci_get(eng .. "." .. target_node .. ".label") or (nodes[1] and nodes[1].remarks) or target_node)
	local route_desc = (bmode == "hybrid") and ("Hybrid: V2Ray qua " .. biface .. " (" .. bdev .. ") + WAN Direct + Game Ping thấp nhất")
		or ((bmode == "specific") and ("cố định " .. biface .. " (" .. bdev .. ")")
		or ((bmode == "multiwan") and "gộp băng thông Multi-WWAN" or "tự động theo gateway chính"))
	local mwan_hint = ((bmode == "multiwan" or bmode == "hybrid") and trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") ~= "1")
		and " (Lưu ý: bật Multi-WAN Gộp Băng Thông để kích hoạt tự chia luồng Hybrid/Multi-WWAN!)" or ""
	return {
		success = true,
		engine = eng,
		node_id = target_node,
		nodes_count = eff_cnt,
		remarks = rmk,
		bind_mode = bmode,
		bind_iface = biface,
		bind_dev = bdev,
		tcp_proxy_way = pway,
		exit_ip = exit_ip,
		running = true,
		message = string.format("[%s] Đã nạp & giữ tổng %d node (%s — %s)%s!%s",
			ENGINE_LABELS[eng] or eng, eff_cnt, rmk, route_desc, (exit_ip ~= "") and (" — IP ra: " .. exit_ip) or "", mwan_hint)
	}
end

function M.action(req, ctx)
	local engines = detect_engines(ctx)
	if #engines == 0 then
		return { success = false, message = "Router chưa cài đặt PassWall 2, PassWall, HomeProxy hay Nikki!" }
	end
	local bmode, biface, bdev, saved_eng = read_pw_mode(ctx)
	local eng = pick_engine(req.engine, engines, ctx, saved_eng)
	local act = trim(req.action or ""):lower()
	local nid_req = trim(req.node_id or "")

	local function disable_engine(e)
		if e == "passwall2" or e == "passwall" then
			ctx.exec_argv("uci", { "set", e .. ".@global[0].enabled=0" })
			ctx.exec_argv("uci", { "commit", e })
		elseif e == "homeproxy" then
			ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=nil" })
			ctx.exec_argv("uci", { "commit", "homeproxy" })
		elseif e == "nikki" then
			ctx.exec_argv("uci", { "set", "nikki.config.enabled=0" })
			ctx.exec_argv("uci", { "commit", "nikki" })
		end
		ctx.exec_argv(init_path_for(e), { "stop" })
	end

	local function apply_live_sync(e)
		ctx.exec_argv(init_path_for(e), { "restart" })
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "on" })
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "flags" })
		reload_mwan_if_enabled(ctx)
	end

	if act == "stop" then
		disable_engine(eng)
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
		reload_mwan_if_enabled(ctx)
		return { success = true, engine = eng, enabled = false, running = false, message = "Đã TẮT Proxy và khôi phục hoàn toàn AdShield/CleanDNS/Offload về mặc định!" }
	elseif act == "start" or act == "restart" then
		if eng == "passwall2" or eng == "passwall" then
			local opt_node = (eng == "passwall") and "tcp_node" or "node"
			local cur_node = trim(ctx.uci_get(eng .. ".@global[0]." .. opt_node) or "")
			if cur_node == "" or cur_node == "nil" or cur_node == "rulenode" or cur_node == "examplenode" then
				local secs = collect_uci_dd_sections(ctx, eng, "nodes")
				if #secs >= 2 and trim(ctx.uci_get(eng .. ".dd_vless_urltest") or "") == "nodes" then
					cur_node = "dd_vless_urltest"
				elseif #secs >= 1 then
					cur_node = secs[1].id
				else
					return { success = false, message = "Chưa có Node nào được cấu hình! Hãy dán link Node bên dưới trước khi bật." }
				end
				ctx.exec_argv("uci", { "set", eng .. ".@global[0]." .. opt_node .. "=" .. cur_node })
				if eng == "passwall" then
					ctx.exec_argv("uci", { "set", eng .. ".@global[0].udp_node=" .. cur_node })
				end
			end
			ctx.exec_argv("uci", { "set", eng .. ".@global[0].enabled=1" })
			ctx.exec_argv("uci", { "commit", eng })
		elseif eng == "homeproxy" then
			local cur_main = trim(ctx.uci_get("homeproxy.config.main_node") or "")
			if cur_main == "" or cur_main == "nil" then
				local hsecs = collect_uci_dd_sections(ctx, "homeproxy", "node")
				if #hsecs == 0 then
					return { success = false, message = "HomeProxy chưa có Node nào! Hãy dán link Node trước khi bật." }
				end
				ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=" .. hsecs[1].id })
				ctx.exec_argv("uci", { "commit", "homeproxy" })
			end
		elseif eng == "nikki" then
			ctx.exec_argv("uci", { "set", "nikki.config.enabled=1" })
			ctx.exec_argv("uci", { "commit", "nikki" })
		end
		apply_live_sync(eng)
		local clk_note = is_clock_valid() and "" or " (Lưu ý: đồng hồ chưa đồng bộ NTP)"
		return { success = true, engine = eng, enabled = true, running = is_engine_running(ctx, eng), message = "Đã bật " .. (ENGINE_LABELS[eng] or eng) .. " và đồng bộ chống xung đột!" .. clk_note }
	elseif act == "ping_nodes" then
		local ok_nx, nix = pcall(require, "nixio")
		local nfs = ok_nx and nix.fs or nil
		local probe_lock = "/tmp/dd_pw_probe.lock.d"
		if nfs then
			local st_lk = nfs.stat(probe_lock)
			if st_lk and st_lk.mtime and (os.time() - st_lk.mtime) > 25 then
				nfs.rmdir(probe_lock)
			end
			if not nfs.mkdir(probe_lock) then
				return { success = false, code = "probe_busy", message = "Đang có lượt đo TCP tới Node khác đang chạy, vui lòng đợi!" }
			end
		end
		local function cleanup_probe_lock()
			if nfs then nfs.rmdir(probe_lock) end
		end
		local ok_p, res_p = pcall(function()
			local all_nodes = list_saved_nodes(ctx, eng) or {}
			local cand = {}
			for _, n in ipairs(all_nodes) do
				local addr = trim(n.address or "")
				local port = tonumber(trim(n.port or ""))
				if n.id ~= "dd_vless_urltest" and addr ~= "" and not addr:find("[%s%c]") and port and port >= 1 and port <= 65535 then
					cand[#cand + 1] = { id = n.id, remarks = n.remarks or n.id, address = addr, port = tostring(math.floor(port)) }
					if #cand >= 4 then break end
				end
			end
			if #cand == 0 then
				return { success = false, message = "Chưa có Node có địa chỉ/port hợp lệ để đo TCP!" }
			end
			local rc_to = ctx.exec_argv("which", { "timeout" })
			local rc_lua = ctx.exec_argv("which", { "lua" })
			local rc_env = ctx.exec_argv("which", { "env" })
			if not rc_to or not rc_lua or not rc_env then
				return { success = false, code = "unsupported", message = "Router thiếu công cụ env/timeout/lua để đo TCP!" }
			end
			local probe_lua = [[local n=require("nixio");local a,p=os.getenv("DD_A"),tonumber(os.getenv("DD_P"));local r=n.getaddrinfo(a,"any");local ip=r and r[1] and r[1].address;if not ip then os.exit(1) end;local s=n.socket(ip:find(":") and "inet6" or "inet","stream");if not s then os.exit(1) end;s:setblocking(false);local ok,c=s:connect(ip,p);local ein=(n.const and n.const.EINPROGRESS) or 115;if not ok and c~=ein then s:close();os.exit(1) end;local rd=ok or n.poll({{fd=s,events=n.poll_flags("out")}},1800);local er=s:getsockopt("socket","error");s:close();os.exit((rd and er==0) and 0 or 1)]]
			local t_start = os.time()
			local out, partial = {}, false
			for _, n in ipairs(cand) do
				if (os.time() - t_start) >= 10 then
					partial = true
					break
				end
				local s0, u0 = nix.gettimeofday()
				local ok_tcp = ctx.exec_argv("env", { "DD_A=" .. n.address, "DD_P=" .. n.port, "timeout", "2", "lua", "-e", probe_lua })
				local s1, u1 = nix.gettimeofday()
				local ms = math.max(1, math.floor(((s1 - s0) * 1000) + ((u1 - u0) / 1000)))
				out[#out + 1] = {
					id = n.id,
					remarks = n.remarks,
					status = ok_tcp and "ok" or "inconclusive",
					ms = ok_tcp and ms or -1
				}
			end
			return {
				success = true,
				engine = eng,
				partial = partial,
				results = out,
				message = partial and "Đã đo một phần TCP tới máy chủ Node (đạt giới hạn 10s)." or ("Đã đo TCP tới " .. tostring(#out) .. " máy chủ Node (không gửi lưu lượng proxy).")
			}
		end)
		cleanup_probe_lock()
		if not ok_p then
			return { success = false, message = "Lỗi đo TCP tới Node: " .. tostring(res_p) }
		end
		return res_p
	elseif act == "select_node" then
		if nid_req == "" or not ctx.is_safe_name(nid_req) then
			return { success = false, message = "Node ID không hợp lệ!" }
		end
		if eng == "passwall2" or eng == "passwall" then
			local secs = collect_uci_dd_sections(ctx, eng, "nodes")
			local valid = (nid_req == "dd_vless_urltest" and #secs >= 2 and trim(ctx.uci_get(eng .. ".dd_vless_urltest") or "") == "nodes")
			for _, s in ipairs(secs) do if s.id == nid_req then valid = true break end end
			if not valid then return { success = false, message = "Không tìm thấy node: " .. nid_req } end
			if eng == "passwall" then
				ctx.exec_argv("uci", { "set", eng .. ".@global[0].tcp_node=" .. nid_req })
				ctx.exec_argv("uci", { "set", eng .. ".@global[0].udp_node=" .. nid_req })
			else
				ctx.exec_argv("uci", { "set", eng .. ".@global[0].node=" .. nid_req })
			end
			ctx.exec_argv("uci", { "set", eng .. ".@global[0].enabled=1" })
			ctx.exec_argv("uci", { "commit", eng })
		elseif eng == "homeproxy" then
			local hp_valid = false
			for _, s in ipairs(collect_uci_dd_sections(ctx, "homeproxy", "node")) do
				if s.id == nid_req then hp_valid = true break end
			end
			if not hp_valid then
				return { success = false, message = "Không tìm thấy node HomeProxy: " .. nid_req }
			end
			ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=" .. nid_req })
			ctx.exec_argv("uci", { "commit", "homeproxy" })
		else
			return { success = false, message = "Engine này tự động dùng nhóm PROXY!" }
		end
		apply_live_sync(eng)
		local rmk = trim(ctx.uci_get(eng .. "." .. nid_req .. ".remarks") or ctx.uci_get(eng .. "." .. nid_req .. ".label") or nid_req)
		return { success = true, engine = eng, node_id = nid_req, running = is_engine_running(ctx, eng), message = "Đã chuyển sang chạy node: " .. rmk }
	elseif act == "delete_node" then
		if nid_req == "" or has_ctrl(nid_req) then
			return { success = false, message = "Node ID xóa không hợp lệ!" }
		end
		local was_enabled = (eng == "passwall2" or eng == "passwall") and (trim(ctx.uci_get(eng .. ".@global[0].enabled") or "") == "1")
			or (eng == "homeproxy" and is_engine_running(ctx, "homeproxy"))
			or (eng == "nikki" and trim(ctx.uci_get("nikki.config.enabled") or "") == "1")
		local eff_bdev = (bmode == "specific" or bmode == "hybrid") and resolve_iface_dev(ctx, biface) or ""
		if eng == "passwall2" or eng == "passwall" then
			if not ctx.is_safe_name(nid_req) then return { success = false, message = "Node ID không hợp lệ!" } end
			local found_managed = false
			for _, s in ipairs(collect_uci_dd_sections(ctx, eng, "nodes")) do
				if s.id == nid_req then found_managed = true break end
			end
			if not found_managed then return { success = false, message = "Node không thuộc danh sách quản lý: " .. nid_req } end
			ctx.exec_argv("uci", { "-q", "delete", eng .. "." .. nid_req })
			local rem_secs = collect_uci_dd_sections(ctx, eng, "nodes")
			local rem_ids = {}
			for _, s in ipairs(rem_secs) do rem_ids[#rem_ids + 1] = s.id end
			local opt_node = (eng == "passwall") and "tcp_node" or "node"
			if #rem_ids == 0 then
				ctx.exec_argv("uci", { "-q", "delete", eng .. ".dd_vless_urltest" })
				ctx.exec_argv("uci", { "set", eng .. ".@global[0]." .. opt_node .. "=rulenode" })
				disable_engine(eng)
				os.remove(PW_MODE_CONF)
				ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
				reload_mwan_if_enabled(ctx)
				return { success = true, engine = eng, enabled = false, running = false, message = "Đã xóa node cuối cùng và khôi phục cấu hình mặc định!" }
			end
			local cur = trim(ctx.uci_get(eng .. ".@global[0]." .. opt_node) or "")
			local next_ut = rebuild_pw_urltest(ctx, eng, rem_ids, bmode, eff_bdev)
			if cur == nid_req or cur == "dd_vless_urltest" or cur == "" or cur == "rulenode" then
				local new_sel = next_ut
				if eng == "passwall" then
					ctx.exec_argv("uci", { "set", eng .. ".@global[0].tcp_node=" .. new_sel })
					ctx.exec_argv("uci", { "set", eng .. ".@global[0].udp_node=" .. new_sel })
				else
					ctx.exec_argv("uci", { "set", eng .. ".@global[0].node=" .. new_sel })
				end
			end
			ctx.exec_argv("uci", { "commit", eng })
		elseif eng == "homeproxy" then
			if not ctx.is_safe_name(nid_req) then return { success = false, message = "Node ID không hợp lệ!" } end
			local found_hp = false
			for _, s in ipairs(collect_uci_dd_sections(ctx, "homeproxy", "node")) do
				if s.id == nid_req then found_hp = true break end
			end
			if not found_hp then return { success = false, message = "Node không thuộc danh sách quản lý: " .. nid_req } end
			ctx.exec_argv("uci", { "-q", "delete", "homeproxy." .. nid_req })
			local rem_secs = collect_uci_dd_sections(ctx, "homeproxy", "node")
			if #rem_secs == 0 then
				disable_engine("homeproxy")
				os.remove(PW_MODE_CONF)
				ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
				reload_mwan_if_enabled(ctx)
				return { success = true, engine = eng, enabled = false, running = false, message = "Đã xóa node cuối cùng trên HomeProxy!" }
			end
			local cur_m = trim(ctx.uci_get("homeproxy.config.main_node") or "")
			if cur_m == nid_req then
				ctx.exec_argv("uci", { "set", "homeproxy.config.main_node=" .. rem_secs[1].id })
			end
			ctx.exec_argv("uci", { "commit", "homeproxy" })
		elseif eng == "nikki" then
			local rem, found_nikki = {}, false
			for _, it in ipairs(list_nikki_proxies(ctx)) do
				if it.id == nid_req then found_nikki = true else rem[#rem + 1] = it end
			end
			if not found_nikki then return { success = false, message = "Không tìm thấy node Nikki: " .. nid_req } end
			if #rem == 0 then
				os.remove("/etc/nikki/mixin.yaml")
				disable_engine("nikki")
				os.remove(PW_MODE_CONF)
				ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
				reload_mwan_if_enabled(ctx)
				return { success = true, engine = eng, enabled = false, running = false, message = "Đã xóa node cuối cùng trên Nikki!" }
			end
			local yaml = { "proxies:" }
			local names = {}
			for _, it in ipairs(rem) do
				local blk = nikki_format_stored_proxy(it, eff_bdev)
				if blk then
					yaml[#yaml + 1] = blk:gsub("\n$", "")
					names[#names + 1] = it.remarks
				end
			end
			yaml[#yaml + 1] = 'proxy-groups:\n  - name: PROXY\n    type: url-test\n    url: https://www.gstatic.com/generate_204\n    interval: 30\n    tolerance: 50\n    proxies:'
			for _, nm in ipairs(names) do yaml[#yaml + 1] = string.format('      - "%s"', nm) end
			if ctx.write_atomic then ctx.write_atomic("/etc/nikki/mixin.yaml", table.concat(yaml, "\n") .. "\n") end
		end
		if was_enabled then apply_live_sync(eng) end
		return { success = true, engine = eng, enabled = was_enabled, message = "Đã xóa node " .. nid_req .. " (các node khác vẫn giữ nguyên)!" }
	elseif act == "clear" then
		disable_engine(eng)
		if eng == "passwall2" or eng == "passwall" then
			clear_passwall_dd_nodes(ctx, eng)
			local opt_node = (eng == "passwall") and "tcp_node" or "node"
			ctx.exec_argv("uci", { "set", eng .. ".@global[0]." .. opt_node .. "=rulenode" })
			ctx.exec_argv("uci", { "commit", eng })
		elseif eng == "homeproxy" then
			for _, s in ipairs(collect_uci_dd_sections(ctx, "homeproxy", "node")) do
				ctx.exec_argv("uci", { "-q", "delete", "homeproxy." .. s.id })
			end
			ctx.exec_argv("uci", { "commit", "homeproxy" })
		elseif eng == "nikki" then
			ctx.exec_argv("uci", { "-q", "delete", "nikki.dd_sub" })
			ctx.exec_argv("uci", { "commit", "nikki" })
			os.remove("/etc/nikki/mixin.yaml")
		end
		os.remove(PW_MODE_CONF)
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
		reload_mwan_if_enabled(ctx)
		return { success = true, engine = eng, enabled = false, running = false, message = "Đã xóa toàn bộ danh sách node và trả cấu hình về mặc định!" }
	end
	return { success = false, message = "Hành động không hợp lệ!" }
end

return M
