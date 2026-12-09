-- [VERIFIED-GOLDEN] PassWall2 1-Click VLESS Parser, Interface Binder & Deconfliction Helper
-- SPDX-License-Identifier: GPL-3.0-or-later

local M = {}

local PW_MODE_CONF = os.getenv("DOANDUY_PW_MODE_CONF") or "/etc/config/doanduy_pw_mode"
local PW_SYNC_BIN = os.getenv("DOANDUY_PW_SYNC_BIN") or "/usr/lib/doanduy_passwall_sync.sh"
local PW_INIT_BIN = os.getenv("DOANDUY_PW_INIT_BIN") or "/etc/init.d/passwall2"
local PW_NODE_ID = "dd_vless_auto"

local function url_decode(s)
	if type(s) ~= "string" then return "" end
	return (s:gsub("%%(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end))
end

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function has_ctrl(s)
	return type(s) ~= "string" or s:find("[%z\1-\31\127]") ~= nil
end

local function sanitize_remarks(s)
	s = url_decode(trim(s)):gsub("[%z\1-\31\127]", "")
	if s == "" then return "DD-VLESS" end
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
	if not host then
		host, port = hp:match("^([^:]+):(%d+)$")
	end
	if not host and not hp:find(":", 1, true) then
		host, port = hp, "443"
	end
	local pnum = tonumber(port)
	if not host or host == "" or has_ctrl(host) or not pnum or pnum < 1 or pnum > 65535 then
		return nil, nil
	end
	return host, tostring(math.floor(pnum))
end

function M.parse_vless_uri(uri)
	uri = trim(uri)
	if uri == "" or has_ctrl(uri) then
		return nil, "Link VLESS rỗng hoặc chứa ký tự điều khiển không hợp lệ!"
	end
	if uri:sub(1, 8):lower() ~= "vless://" then
		return nil, "Chỉ hỗ trợ định dạng chuẩn vless://..."
	end
	local body = uri:sub(9)
	local frag = ""
	local hash_pos = body:find("#", 1, true)
	if hash_pos then
		frag = body:sub(hash_pos + 1)
		body = body:sub(1, hash_pos - 1)
	end
	local at_pos = body:find("@", 1, true)
	if not at_pos then
		return nil, "Thiếu phần UUID@host:port trong link VLESS!"
	end
	local uuid = url_decode(body:sub(1, at_pos - 1))
	if uuid == "" or #uuid > 64 or has_ctrl(uuid) then
		return nil, "UUID trong link VLESS không hợp lệ!"
	end
	local rest = body:sub(at_pos + 1):gsub("/%?", "?")
	local hp, qstr = rest, ""
	local q_pos = rest:find("?", 1, true)
	if q_pos then
		hp = rest:sub(1, q_pos - 1)
		qstr = rest:sub(q_pos + 1)
	end
	local addr, port = parse_host_port(hp)
	if not addr then
		return nil, "Địa chỉ server hoặc cổng trong link VLESS không hợp lệ!"
	end

	local params = {}
	for kv in qstr:gmatch("[^&]+") do
		local eq = kv:find("=", 1, true)
		if eq and eq > 1 then
			local k = kv:sub(1, eq - 1):lower()
			local v = url_decode(kv:sub(eq + 1))
			if not has_ctrl(v) then
				params[k] = v
			end
		end
	end

	local ttype = (params.type or "tcp"):lower()
	if ttype == "raw" then ttype = "tcp" end
	if ttype == "h2" then ttype = "http" end
	if ttype == "splithttp" then ttype = "xhttp" end

	local sec = (params.security or ""):lower()
	if sec == "" and params.flow and params.flow ~= "" then sec = "tls" end
	local sni = trim(params.sni or "")
	if sni == "" then sni = trim(params.host or "") end
	if sni == "" then sni = addr end

	local node = {
		remarks = sanitize_remarks(frag),
		type = "sing-box",
		protocol = "vless",
		address = addr,
		port = port,
		uuid = uuid,
		encryption = (params.encryption and params.encryption ~= "") and params.encryption or "none",
		flow = trim(params.flow or ""),
		transport = ttype,
		mux = "0",
		timeout = "60",
	}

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
		local svc = trim(params.servicename or params.path or "")
		node.grpc_serviceName = svc
		node.grpc_mode = trim(params.mode or "gun")
	elseif ttype == "tcp" then
		node.tcp_guise = trim(params.headertype or "none")
	end

	if sec == "tls" or sec == "reality" then
		node.tls = "1"
		node.tls_serverName = sni
		node.alpn = trim(params.alpn or "")
		node.tls_allowInsecure = (params.allowinsecure == "0") and "0" or "1"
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

	return node
end

local function read_pw_mode(ctx)
	local s = ctx.read_file(PW_MODE_CONF) or ""
	local bmode = s:match("PW_BIND_MODE=([a-z]+)") or "auto"
	local biface = s:match("PW_BIND_IFACE=([A-Za-z0-9_.-]+)") or ""
	local bdev = s:match("PW_BIND_DEV=([A-Za-z0-9_.-]+)") or ""
	return bmode, biface, bdev
end

local function write_pw_mode(ctx, bmode, biface, bdev)
	local content = string.format("PW_BIND_MODE=%s\nPW_BIND_IFACE=%s\nPW_BIND_DEV=%s\n",
		bmode or "auto", biface or "", bdev or "")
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

local function passwall_installed(ctx)
	return (ctx.file_exists and ctx.file_exists(PW_INIT_BIN))
		or (io.open(PW_INIT_BIN, "r") ~= nil and true)
end

local function is_passwall_running(ctx)
	local ok1, out1 = ctx.exec_argv("pgrep", { "-f", "sing-box.*passwall2" })
	if ok1 and trim(out1) ~= "" then return true end
	local ok2, out2 = ctx.exec_argv("pgrep", { "-f", "xray.*passwall2" })
	if ok2 and trim(out2) ~= "" then return true end
	return false
end

function M.status(ctx)
	local inst = passwall_installed(ctx)
	local enabled = (trim(ctx.uci_get("passwall2.@global[0].enabled") or "") == "1")
	local node_id = trim(ctx.uci_get("passwall2.@global[0].node") or "")
	local remarks = (node_id ~= "") and trim(ctx.uci_get("passwall2." .. node_id .. ".remarks") or "") or ""
	local addr = (node_id ~= "") and trim(ctx.uci_get("passwall2." .. node_id .. ".address") or "") or ""
	local port = (node_id ~= "") and trim(ctx.uci_get("passwall2." .. node_id .. ".port") or "") or ""
	local proto = (node_id ~= "") and trim(ctx.uci_get("passwall2." .. node_id .. ".protocol") or "") or ""
	local proxy_way = trim(ctx.uci_get("passwall2.@global_forwarding[0].tcp_proxy_way") or "redirect")
	local proxy_mode = trim(ctx.uci_get("passwall2.@global[0].tcp_proxy_mode") or "global")
	local out_dev = (node_id ~= "") and trim(ctx.uci_get("passwall2." .. node_id .. ".outbound_iface") or "") or ""
	local cproxy = (node_id ~= "") and trim(ctx.uci_get("passwall2." .. node_id .. ".chain_proxy") or "") or ""
	local bmode, biface, bdev = read_pw_mode(ctx)
	if cproxy == "3" and out_dev ~= "" then
		bmode = "specific"
		bdev = out_dev
	end
	local wans = ctx.discover_wans and ctx.discover_wans() or {}
	local cands = {}
	if type(wans) == "table" then
		for _, w in ipairs(wans) do
			cands[#cands + 1] = { iface = w.iface, dev = w.dev, wan_kind = w.wan_kind or "", state = w.state or "UP", ip = w.ip or "" }
		end
	end
	local mwan_on = (trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") == "1")
	return {
		success = true,
		installed = inst,
		enabled = enabled,
		running = is_passwall_running(ctx),
		node_id = node_id,
		remarks = remarks,
		address = addr,
		port = port,
		protocol = proto,
		bind_mode = bmode,
		bind_iface = biface,
		bind_dev = bdev,
		tcp_proxy_way = proxy_way,
		tcp_proxy_mode = proxy_mode,
		mwan_enabled = mwan_on,
		wan_candidates = cands,
	}
end

local function reload_mwan_if_enabled(ctx)
	if trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") == "1" then
		ctx.exec_argv("/etc/init.d/doanduy_mwan", { "reload" })
	end
end

function M.quick_setup(req, ctx)
	if not passwall_installed(ctx) then
		return { success = false, message = "Router chưa cài đặt gói luci-app-passwall2!" }
	end
	local uri = trim(req.uri or "")
	local bmode = trim(req.bind_mode or "auto"):lower()
	if bmode ~= "auto" and bmode ~= "specific" and bmode ~= "multiwan" then
		bmode = "auto"
	end
	local biface = trim(req.bind_iface or "")
	local pmode = (trim(req.proxy_mode or "global"):lower() == "chnroute") and "chnroute" or "global"
	local pway = (trim(req.tcp_proxy_way or "tproxy"):lower() == "redirect") and "redirect" or "tproxy"

	local target_node = PW_NODE_ID
	local parsed = nil
	if uri ~= "" then
		local err
		parsed, err = M.parse_vless_uri(uri)
		if not parsed then
			return { success = false, message = err }
		end
	else
		local cur = trim(ctx.uci_get("passwall2.@global[0].node") or "")
		if cur ~= "" and cur ~= "rulenode" and cur ~= "examplenode" then
			target_node = cur
		elseif trim(ctx.uci_get("passwall2." .. PW_NODE_ID) or "") == "" then
			return { success = false, message = "Vui lòng dán link vless://... trước khi kích hoạt!" }
		end
	end

	local bdev = ""
	if bmode == "specific" then
		if biface == "" or not ctx.is_safe_name(biface) then
			return { success = false, message = "Vui lòng chọn Interface muốn cố định cho VLESS!" }
		end
		bdev = resolve_iface_dev(ctx, biface)
		if bdev == "" then
			return { success = false, message = "Không tìm thấy card mạng vật lý (l3_device) của interface: " .. biface }
		end
	end

	if parsed then
		ctx.exec_argv("uci", { "-q", "delete", "passwall2." .. target_node })
		ctx.exec_argv("uci", { "set", "passwall2." .. target_node .. "=nodes" })
		for k, v in pairs(parsed) do
			if v ~= nil and v ~= "" then
				ctx.exec_argv("uci", { "set", "passwall2." .. target_node .. "." .. k .. "=" .. tostring(v) })
			end
		end
	end

	if bmode == "specific" then
		ctx.exec_argv("uci", { "set", "passwall2." .. target_node .. ".chain_proxy=3" })
		ctx.exec_argv("uci", { "set", "passwall2." .. target_node .. ".outbound_iface=" .. bdev })
	else
		ctx.exec_argv("uci", { "-q", "delete", "passwall2." .. target_node .. ".chain_proxy" })
		ctx.exec_argv("uci", { "-q", "delete", "passwall2." .. target_node .. ".outbound_iface" })
	end
	ctx.exec_argv("uci", { "set", "passwall2." .. target_node .. ".mux=0" })

	ctx.exec_argv("uci", { "set", "passwall2.@global[0].enabled=1" })
	ctx.exec_argv("uci", { "set", "passwall2.@global[0].node=" .. target_node })
	ctx.exec_argv("uci", { "set", "passwall2.@global[0].localhost_proxy=1" })
	ctx.exec_argv("uci", { "set", "passwall2.@global[0].client_proxy=1" })
	ctx.exec_argv("uci", { "set", "passwall2.@global[0].tcp_proxy_mode=" .. pmode })
	ctx.exec_argv("uci", { "set", "passwall2.@global[0].udp_proxy_mode=" .. pmode })
	ctx.exec_argv("uci", { "set", "passwall2.@global[0].remote_dns_query_strategy=UseIPv4" })
	ctx.exec_argv("uci", { "set", "passwall2.@global_delay[0].start_delay=5" })
	ctx.exec_argv("uci", { "set", "passwall2.@global_xray[0].sniffing_override_dest=1" })
	ctx.exec_argv("uci", { "set", "passwall2.@global_forwarding[0].tcp_proxy_way=" .. pway })
	ctx.exec_argv("uci", { "commit", "passwall2" })

	write_pw_mode(ctx, bmode, biface, bdev)
	ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "on" })
	ctx.exec_argv(PW_INIT_BIN, { "restart" })
	reload_mwan_if_enabled(ctx)

	local socks_port = tonumber(ctx.uci_get("passwall2.@global[0].node_socks_port")) or 1070
	local ok_p, ip_out = ctx.exec_argv("curl", { "-4", "-sS", "-m", "6", "--socks5-hostname", "127.0.0.1:" .. tostring(socks_port), "https://api.ipify.org" })
	local exit_ip = ok_p and trim(ip_out) or ""
	local rmk = parsed and parsed.remarks or trim(ctx.uci_get("passwall2." .. target_node .. ".remarks") or target_node)
	local route_desc = (bmode == "specific") and ("cố định " .. biface .. " (" .. bdev .. ")")
		or ((bmode == "multiwan") and "gộp băng thông Multi-WWAN" or "tự động theo gateway chính")
	local mwan_hint = (bmode == "multiwan" and trim(ctx.uci_get("doanduy_mwan.main.enabled") or "") ~= "1")
		and " (Lưu ý: hãy bật công tắc Gộp Băng Thông phía trên để nhân tốc độ!)" or ""
	return {
		success = true,
		node_id = target_node,
		remarks = rmk,
		bind_mode = bmode,
		bind_iface = biface,
		bind_dev = bdev,
		tcp_proxy_way = pway,
		exit_ip = exit_ip,
		running = is_passwall_running(ctx),
		message = string.format("Đã kích hoạt VLESS [%s] (%s, %s)%s!%s",
			rmk, route_desc, pway:upper(), (exit_ip ~= "") and (" — IP ra: " .. exit_ip) or "", mwan_hint)
	}
end

function M.action(req, ctx)
	if not passwall_installed(ctx) then
		return { success = false, message = "Router chưa cài đặt gói luci-app-passwall2!" }
	end
	local act = trim(req.action or ""):lower()
	if act == "stop" then
		ctx.exec_argv("uci", { "set", "passwall2.@global[0].enabled=0" })
		ctx.exec_argv("uci", { "commit", "passwall2" })
		ctx.exec_argv(PW_INIT_BIN, { "stop" })
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
		reload_mwan_if_enabled(ctx)
		return { success = true, enabled = false, running = false, message = "Đã TẮT PassWall 2 và khôi phục hoàn toàn AdShield/CleanDNS/Offload về mặc định!" }
	elseif act == "start" or act == "restart" then
		ctx.exec_argv("uci", { "set", "passwall2.@global[0].enabled=1" })
		ctx.exec_argv("uci", { "commit", "passwall2" })
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "on" })
		ctx.exec_argv(PW_INIT_BIN, { "restart" })
		reload_mwan_if_enabled(ctx)
		return { success = true, enabled = true, running = is_passwall_running(ctx), message = "Đã bật/khởi động lại PassWall 2 và đồng bộ chống xung đột!" }
	elseif act == "clear" then
		ctx.exec_argv("uci", { "set", "passwall2.@global[0].enabled=0" })
		ctx.exec_argv("uci", { "-q", "delete", "passwall2." .. PW_NODE_ID })
		ctx.exec_argv("uci", { "set", "passwall2.@global[0].node=rulenode" })
		ctx.exec_argv("uci", { "commit", "passwall2" })
		ctx.exec_argv(PW_INIT_BIN, { "stop" })
		os.remove(PW_MODE_CONF)
		ctx.exec_argv("/bin/sh", { PW_SYNC_BIN, "off" })
		reload_mwan_if_enabled(ctx)
		return { success = true, enabled = false, running = false, message = "Đã xóa node VLESS 1-chạm và trả cấu hình về mặc định!" }
	end
	return { success = false, message = "Hành động không hợp lệ (chỉ hỗ trợ start/stop/restart/clear)!" }
end

return M
