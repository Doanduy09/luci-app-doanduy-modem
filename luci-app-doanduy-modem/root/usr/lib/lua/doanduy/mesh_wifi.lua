#!/usr/bin/lua
-- DOANDUY Auto-Mesh Encrypted Wi-Fi Profile Sync & Config Helper (v2.7.0)
-- Uses pure Lua 5.1 + nixio.bit + nixio.bin + cjson (no external openssl CLI required)

local nixio = require("nixio")
local bit   = nixio.bit
local bin   = nixio.bin
local cjson = require("cjson.safe")

local MESH_UCI        = "doanduy_mesh"
local DEFAULT_KEY     = "DoanduyMesh@2026!Sec"
local ENC_TMP         = "/tmp/mesh_wifi_profile.enc"
local ENC_WWW         = "/www/mesh_wifi_profile.enc"
local PUB_HASH_FILE      = "/tmp/mesh_wifi_pub_hash"
local PUB_CACHE_KEY_FILE = "/tmp/mesh_wifi_pub_cache.key"
local APP_HASH_FILE      = "/tmp/doanduy_mesh_applied_wifi_hash"
local ORIG_BACKUP        = "/etc/config/doanduy_mesh_orig_wifi.json"
local SYNCED_HASH_OPT    = "synced_wifi_hash"
local MAX_ENC_BYTES      = 65536

local band, bxor, bor = bit.band, bit.bxor, bit.bor

local function u32(x)
	return x % 4294967296
end

local POW2 = {}
for i = 0, 32 do POW2[i] = 2 ^ i end

local function rotr(x, n)
	x = u32(x)
	local p = POW2[n]
	local lo = x % p
	return math.floor(x / p) + lo * POW2[32 - n]
end

local function rsh(x, n)
	return math.floor(u32(x) / POW2[n])
end

local K = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
}

local function be32_str(v)
	v = u32(v)
	return string.char(
		math.floor(v / 16777216) % 256,
		math.floor(v / 65536) % 256,
		math.floor(v / 256) % 256,
		v % 256
	)
end

local function sha256_raw(msg)
	local len = #msg
	local pad_zero = (55 - len) % 64
	local bit_len = len * 8
	local hi = math.floor(bit_len / 4294967296)
	local lo = bit_len % 4294967296
	msg = msg .. "\128" .. string.rep("\0", pad_zero) .. be32_str(hi) .. be32_str(lo)

	local h0, h1, h2, h3 = 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
	local h4, h5, h6, h7 = 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
	local w = {}
	local fl = math.floor
	local sbyte = string.byte
	local _bxor, _band = bxor, band
	local _K = K

	for off = 1, #msg, 64 do
		for i = 0, 15 do
			local idx = off + i * 4
			local b1, b2, b3, b4 = sbyte(msg, idx, idx + 3)
			w[i] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
		end
		for i = 16, 63 do
			local v15 = w[i - 15]
			local v2  = w[i - 2]
			local s0 = _bxor(
				fl(v15 / 128) + (v15 % 128) * 33554432,
				fl(v15 / 262144) + (v15 % 262144) * 16384,
				fl(v15 / 8)
			)
			local s1 = _bxor(
				fl(v2 / 131072) + (v2 % 131072) * 32768,
				fl(v2 / 524288) + (v2 % 524288) * 8192,
				fl(v2 / 1024)
			)
			w[i] = (w[i - 16] + (s0 % 4294967296) + w[i - 7] + (s1 % 4294967296)) % 4294967296
		end
		local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
		for i = 0, 63 do
			local S1 = _bxor(
				fl(e / 64) + (e % 64) * 67108864,
				fl(e / 2048) + (e % 2048) * 2097152,
				fl(e / 33554432) + (e % 33554432) * 128
			)
			local ch = _bxor(_band(e, f), _band(4294967295 - e, g))
			local t1 = (h + (S1 % 4294967296) + (ch % 4294967296) + _K[i + 1] + w[i]) % 4294967296
			local S0 = _bxor(
				fl(a / 4) + (a % 4) * 1073741824,
				fl(a / 8192) + (a % 8192) * 524288,
				fl(a / 4194304) + (a % 4194304) * 1024
			)
			local maj = _bxor(_band(a, b), _band(a, c), _band(b, c))
			local t2 = ((S0 % 4294967296) + (maj % 4294967296)) % 4294967296
			h = g; g = f; f = e; e = (d + t1) % 4294967296
			d = c; c = b; b = a; a = (t1 + t2) % 4294967296
		end
		h0 = (h0 + a) % 4294967296; h1 = (h1 + b) % 4294967296; h2 = (h2 + c) % 4294967296; h3 = (h3 + d) % 4294967296
		h4 = (h4 + e) % 4294967296; h5 = (h5 + f) % 4294967296; h6 = (h6 + g) % 4294967296; h7 = (h7 + h) % 4294967296
	end

	return be32_str(h0) .. be32_str(h1) .. be32_str(h2) .. be32_str(h3)
		.. be32_str(h4) .. be32_str(h5) .. be32_str(h6) .. be32_str(h7)
end

local function to_hex(s)
	return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function hmac_prepare(key)
	if #key > 64 then key = sha256_raw(key) end
	if #key < 64 then key = key .. string.rep("\0", 64 - #key) end
	local ipad, opad = {}, {}
	for i = 1, 64 do
		local kb = key:byte(i)
		ipad[i] = string.char(bxor(kb, 0x36))
		opad[i] = string.char(bxor(kb, 0x5c))
	end
	return table.concat(ipad), table.concat(opad)
end

local function hmac_with_pads(ipad_s, opad_s, msg)
	return sha256_raw(opad_s .. sha256_raw(ipad_s .. msg))
end

local function hmac_sha256(key, msg)
	local ipad_s, opad_s = hmac_prepare(key)
	return hmac_with_pads(ipad_s, opad_s, msg)
end

local function sha256_ctr(enc_key, nonce16, data)
	local out = {}
	local n = #data
	local blk = 0
	local pos = 1
	while pos <= n do
		local ks = sha256_raw(enc_key .. nonce16 .. be32_str(blk))
		local chunk_end = math.min(pos + 31, n)
		local buf = {}
		for i = pos, chunk_end do
			local kb = ks:byte(i - pos + 1)
			buf[#buf + 1] = string.char(bxor(data:byte(i), kb))
		end
		out[#out + 1] = table.concat(buf)
		blk = blk + 1
		pos = chunk_end + 1
	end
	return table.concat(out)
end

local function ct_eq(a, b)
	if type(a) ~= "string" or type(b) ~= "string" or #a ~= #b then return false end
	local diff = 0
	for i = 1, #a do
		diff = bor(diff, bxor(a:byte(i), b:byte(i)))
	end
	return diff == 0
end

local function rand16()
	local f = io.open("/dev/urandom", "rb")
	if not f then return nil, "urandom_open_failed" end
	local r = f:read(16)
	f:close()
	if not r or #r ~= 16 then return nil, "urandom_short_read" end
	return r
end

local function shq(s)
	return "'" .. tostring(s or ""):gsub("'", "'\\''") .. "'"
end

local function trim(s)
	return tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function exec_read(cmd)
	local p = io.popen(cmd, "r")
	if not p then return "" end
	local out = p:read("*a") or ""
	p:close()
	return out
end

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local c = f:read("*a")
	f:close()
	return c
end

local function write_atomic(path, content, mode)
	local pid = (nixio.getpid and nixio.getpid()) or 0
	local tmp = path .. ".tmp." .. tostring(pid)
	local old_mask
	if mode and nixio.umask then
		old_mask = nixio.umask((mode == "rw-------" or mode == 600) and "0077" or "0022")
	end
	local f, oerr = io.open(tmp, "wb")
	if old_mask and nixio.umask then
		pcall(nixio.umask, old_mask)
	end
	if not f then return false, oerr or "open_failed" end
	if mode then
		if not (nixio.fs and nixio.fs.chmod) then
			f:close()
			os.remove(tmp)
			return false, "chmod_unavailable"
		end
		local pok, cok, cerr = pcall(nixio.fs.chmod, tmp, mode)
		if not pok or not cok then
			f:close()
			os.remove(tmp)
			return false, tostring(cerr or cok or "chmod_failed")
		end
	end
	local wok, werr = f:write(content)
	local cok, cerr = f:close()
	if not wok or cok == false or cok == nil then
		os.remove(tmp)
		return false, werr or cerr or "write_failed"
	end
	local rok, rerr = os.rename(tmp, path)
	if not rok then
		os.remove(tmp)
		return false, rerr or "rename_failed"
	end
	return true
end

local function uci_get(k)
	local v = exec_read("/sbin/uci -q get " .. shq(k) .. " 2>/dev/null")
	return trim(v)
end

local function is_default_mesh_key(k)
	k = trim(k)
	return k == "" or k == DEFAULT_KEY or #k < 8
end

local function remove_published_profile()
	local ok = true
	local errs = {}
	for _, p in ipairs({ ENC_WWW, ENC_TMP, PUB_HASH_FILE, PUB_CACHE_KEY_FILE }) do
		if nixio.fs.lstat(p) then
			local rok, rerr = os.remove(p)
			if not rok and nixio.fs.lstat(p) then
				ok = false
				errs[#errs + 1] = p .. ":" .. tostring(rerr or "unlink_failed")
			end
		end
	end
	return ok, (#errs > 0) and table.concat(errs, "; ") or nil
end

local function pbkdf2_sha256_block(pass, salt, iters)
	local ipad_s, opad_s = hmac_prepare(pass)
	local u = hmac_with_pads(ipad_s, opad_s, salt .. "\0\0\0\1")
	local acc = {}
	for i = 1, 32 do acc[i] = u:byte(i) end
	for _ = 2, iters do
		u = hmac_with_pads(ipad_s, opad_s, u)
		for i = 1, 32 do acc[i] = bxor(acc[i], u:byte(i)) end
	end
	local out = {}
	for i = 1, 32 do out[i] = string.char(acc[i]) end
	return table.concat(out)
end

local function get_mesh_key(key_override)
	local k = (key_override ~= nil) and trim(key_override) or uci_get(MESH_UCI .. ".mesh.key")
	if is_default_mesh_key(k) then return nil end
	return k
end

local function get_mesh_secret_v1(k)
	return sha256_raw(k .. "|DOANDUY_WIFI_ENC_V1"), sha256_raw(k .. "|DOANDUY_WIFI_MAC_V1")
end

local function get_mesh_secret_v2(k, salt)
	local dk = pbkdf2_sha256_block(k, salt, 1000)
	return sha256_raw(dk .. "|DOANDUY_WIFI_ENC_V2"), sha256_raw(dk .. "|DOANDUY_WIFI_MAC_V2")
end

local SKIP_IFACES = {
	mesh_backhaul_ap = true,
	mesh_sta = true,
	mesh_80211s = true,
	mesh_backhaul = true,
	mesh0 = true,
	mesh1 = true
}

local function parse_wireless()
	local raw = exec_read("/sbin/uci show wireless 2>/dev/null")
	local sections = {}
	local order = {}
	for line in raw:gmatch("[^\r\n]+") do
		local sec, stype = line:match("^wireless%.([^.=]+)=([%w_-]+)$")
		if sec and stype then
			if not sections[sec] then
				sections[sec] = { _name = sec, _type = stype }
				order[#order + 1] = sec
			else
				sections[sec]._type = stype
			end
		else
			local sname, opt, val = line:match("^wireless%.([^.=]+)%.([^=]+)=(.*)$")
			if sname and opt then
				if not sections[sname] then
					sections[sname] = { _name = sname }
					order[#order + 1] = sname
				end
				local unq = val:match("^'(.*)'$")
				if unq ~= nil then
					val = unq:gsub("'\\''", "'")
				end
				sections[sname][opt] = val
			end
		end
	end

	-- [VERIFIED-GOLDEN: r195-triband-disabled-ap-hardening | 2026-12-18 | DO NOT MODIFY UNLESS TARGETED]
	local radios, aps, disabled_aps = {}, {}, {}
	for _, name in ipairs(order) do
		local s = sections[name]
		if s._type == "wifi-device" then
			radios[name] = s
		elseif s._type == "wifi-iface" and s.mode == "ap" and not SKIP_IFACES[name] then
			local r = s.device and radios[s.device]
			local b = (r and r.band) or ""
			local grp = (b == "2g") and "2g" or ((b == "5g" or b == "6g") and "5g" or "")
			if grp == "" then
				if name:match("radio0") then grp = "2g" else grp = "5g" end
			end
			s._group = grp
			if s.disabled ~= "1" then
				aps[#aps + 1] = s
			else
				disabled_aps[#disabled_aps + 1] = s
			end
		end
	end
	return radios, aps, disabled_aps
	-- [/VERIFIED-GOLDEN]
end

local function normalize_enc(enc, key)
	enc = trim(enc)
	if enc == "none" or (enc == "" and trim(key) == "") then
		return "none"
	end
	if trim(key) == "" then return "none" end
	if enc == "psk2" or enc == "psk-mixed" or enc == "sae-mixed" or enc == "sae" or enc == "psk" then
		return enc
	end
	if enc:match("^psk2") then return "psk2" end
	if enc:match("^psk%-mixed") then return "psk-mixed" end
	return "psk2"
end

local function has_wpa3_support()
	local out = exec_read("iwinfo 2>/dev/null; hostapd -v 2>&1")
	-- Safe default on OpenWrt 23/24/25 with wpad-mbedtls/openssl: support sae if wpad built with SAE
	local wpad = exec_read("opkg list-installed wpad* 2>/dev/null; apk info 2>/dev/null | grep -i wpad")
	if wpad:match("mini") or wpad:match("basic") then return false end
	return true
end

local function get_local_profile()
	local radios, aps = parse_wireless()
	local mesh_ap_dev = uci_get("wireless.mesh_backhaul_ap.device")
	local mesh_sta_dev = uci_get("wireless.mesh_sta.device")
	local p2, p5, p5_score = nil, nil, -1
	for _, ap in ipairs(aps) do
		if ap._group == "2g" and not p2 then
			p2 = { ssid = ap.ssid or "", enc = normalize_enc(ap.encryption, ap.key), key = ap.key or "" }
		elseif ap._group == "5g" then
			local r = ap.device and radios[ap.device]
			local hm = (r and r.htmode) or ""
			local sc = 0
			if ap.device and (ap.device == mesh_ap_dev or ap.device == mesh_sta_dev) then sc = sc + 10 end
			if hm:match("160") or hm:match("320") then sc = sc + 5 end
			if sc > p5_score then
				p5_score = sc
				p5 = { ssid = ap.ssid or "", enc = normalize_enc(ap.encryption, ap.key), key = ap.key or "" }
			end
		end
	end
	if not p2 and p5 then p2 = { ssid = p5.ssid, enc = p5.enc, key = p5.key } end
	if not p5 and p2 then p5 = { ssid = p2.ssid, enc = p2.enc, key = p2.key } end
	if not p2 then p2 = { ssid = "DOANDUY_2.4G", enc = "none", key = "" } end
	if not p5 then p5 = { ssid = "DOANDUY_5G", enc = "none", key = "" } end
	local country = ""
	local rnames = {}
	for rn in pairs(radios) do rnames[#rnames + 1] = rn end
	table.sort(rnames)
	for _, rn in ipairs(rnames) do
		local r = radios[rn]
		if r.disabled ~= "1" then
			local c = trim(r.country):upper()
			if c:match("^[A-Z][A-Z]$") and c ~= "00" then
				if r.band == "5g" or r.band == "6g" or country == "" then
					country = c
					if r.band == "5g" or r.band == "6g" then break end
				end
			end
		end
	end
	return {
		ssid_2g = p2.ssid, enc_2g = p2.enc, key_2g = p2.key,
		ssid_5g = p5.ssid, enc_5g = p5.enc, key_5g = p5.key,
		country = country
	}
end

local function profile_hash(prof)
	local canon = table.concat({
		tostring(prof.ssid_2g or ""), tostring(prof.enc_2g or ""), tostring(prof.key_2g or ""),
		tostring(prof.ssid_5g or ""), tostring(prof.enc_5g or ""), tostring(prof.key_5g or "")
	}, "\031")
	return to_hex(sha256_raw(canon)):sub(1, 16)
end

local function capture_radio_countries()
	local radios = parse_wireless()
	local rc = {}
	for rname, r in pairs(radios) do
		rc[rname] = trim(r.country or "")
	end
	return rc
end

local function enabled_radios_match_country(t_country)
	local tc = trim(t_country):upper()
	if not tc:match("^[A-Z][A-Z]$") or tc == "00" then return true end
	local radios = parse_wireless()
	for _, r in pairs(radios) do
		if r.disabled ~= "1" and trim(r.country):upper() ~= tc then
			return false
		end
	end
	return true
end

local function read_applied_state()
	local raw = trim(read_file(APP_HASH_FILE) or "")
	local rev, c = raw:match("^([^|]+)|([A-Z][A-Z])$")
	if rev then return rev, c end
	return raw, ""
end

local function backup_orig_wifi_once()
	if nixio.fs.stat(ORIG_BACKUP) then
		if not (nixio.fs and nixio.fs.chmod) then return false end
		local pok, cok = pcall(nixio.fs.chmod, ORIG_BACKUP, "rw-------")
		if not (pok and cok == true) then return false end
		local raw = read_file(ORIG_BACKUP)
		local okd, existing = pcall(cjson.decode, raw or "")
		if okd and type(existing) == "table" and existing.radio_countries == nil then
			existing.radio_countries = capture_radio_countries()
			local js = cjson.encode(existing)
			if not js then return false end
			return write_atomic(ORIG_BACKUP, js .. "\n", "rw-------") == true
		end
		return true
	end
	local prof = get_local_profile()
	prof.radio_countries = capture_radio_countries()
	local js = cjson.encode(prof)
	if not js then return false end
	os.execute("mkdir -p /etc/config 2>/dev/null")
	local ok = write_atomic(ORIG_BACKUP, js .. "\n", "rw-------")
	return ok == true
end

local function apply_profile_to_local(prof, is_restore)
	local radios, aps, disabled_aps = parse_wireless()
	local cmds = {}
	local wpa3_ok = has_wpa3_support()

	if is_restore and type(prof.radio_countries) == "table" then
		for rname, r in pairs(radios) do
			local saved = prof.radio_countries[rname]
			if type(saved) == "string" then
				local cur_c = trim(r.country or "")
				local want_c = trim(saved)
				if want_c == "" then
					if cur_c ~= "" then
						cmds[#cmds + 1] = "/sbin/uci -q delete " .. shq("wireless." .. rname .. ".country")
					end
				elseif want_c:upper():match("^[A-Z0-9][A-Z0-9]$") and cur_c ~= want_c then
					cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. rname .. ".country=" .. want_c)
				end
			end
		end
	else
		local t_country = trim(prof.country):upper()
		if t_country:match("^[A-Z][A-Z]$") and t_country ~= "00" then
			for rname, r in pairs(radios) do
				if r.disabled ~= "1" and trim(r.country):upper() ~= t_country then
					cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. rname .. ".country=" .. t_country)
				end
			end
		end
	end

	for _, ap in ipairs(aps) do
		local t_ssid, t_enc, t_key
		if ap._group == "2g" then
			t_ssid, t_enc, t_key = prof.ssid_2g, prof.enc_2g, prof.key_2g
		else
			t_ssid, t_enc, t_key = prof.ssid_5g, prof.enc_5g, prof.key_5g
		end
		if t_ssid and t_ssid ~= "" then
			t_enc = normalize_enc(t_enc, t_key)
			if not wpa3_ok and (t_enc == "sae" or t_enc == "sae-mixed") then
				t_enc = "psk2"
			end
			if t_enc == "none" then t_key = "" end

			if (ap.ssid or "") ~= t_ssid then
				cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. ap._name .. ".ssid=" .. t_ssid)
			end
			if (ap.encryption or "") ~= t_enc then
				cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. ap._name .. ".encryption=" .. t_enc)
				if t_enc == "sae" or t_enc == "owe" then
					cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. ap._name .. ".ieee80211w=2")
				elseif t_enc == "sae-mixed" then
					cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. ap._name .. ".ieee80211w=1")
				end
			end
			if t_enc == "none" then
				if (ap.key or "") ~= "" then
					cmds[#cmds + 1] = "/sbin/uci -q delete " .. shq("wireless." .. ap._name .. ".key")
				end
			else
				if (ap.key or "") ~= t_key then
					cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. ap._name .. ".key=" .. t_key)
				end
			end
		end
	end

	-- Pre-harden disabled AP sections (e.g. tri-band 3rd radio) if currently open/keyless while keeping disabled='1'
	if not is_restore then
		for _, dap in ipairs(disabled_aps or {}) do
			local d_ssid, d_enc, d_key
			if dap._group == "2g" then
				d_ssid, d_enc, d_key = prof.ssid_2g, prof.enc_2g, prof.key_2g
			else
				d_ssid, d_enc, d_key = prof.ssid_5g, prof.enc_5g, prof.key_5g
			end
			d_enc = normalize_enc(d_enc, d_key)
			if not wpa3_ok and (d_enc == "sae" or d_enc == "sae-mixed") then
				d_enc = "psk2"
			end
			local cur_e = trim(dap.encryption or "")
			local cur_k = trim(dap.key or "")
			if d_ssid and d_ssid ~= "" and d_enc ~= "none" and d_key and d_key ~= "" and (cur_e == "" or cur_e == "none" or cur_k == "") then
				if (dap.ssid or "") ~= d_ssid then
					cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. dap._name .. ".ssid=" .. d_ssid)
				end
				cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. dap._name .. ".encryption=" .. d_enc)
				cmds[#cmds + 1] = "/sbin/uci -q set " .. shq("wireless." .. dap._name .. ".key=" .. d_key)
			end
		end
	end

	if #cmds == 0 then return false end
	cmds[#cmds + 1] = "/sbin/uci -q commit wireless"
	local rc = os.execute(table.concat(cmds, " && "))
	if rc ~= 0 and rc ~= true then return nil end
	return true
end

local function encrypt_profile(prof, key_override)
	local k = get_mesh_key(key_override)
	if not k then return nil, "default_key_forbidden" end
	local salt, serr = rand16()
	if not salt then return nil, serr or "urandom_failed" end
	local nonce, nerr = rand16()
	if not nonce then return nil, nerr or "urandom_failed" end
	local enc_key, mac_key = get_mesh_secret_v2(k, salt)
	local plain = cjson.encode(prof)
	if not plain then return nil, "encode_failed" end
	local ct    = sha256_ctr(enc_key, nonce, plain)
	local mac   = to_hex(hmac_sha256(mac_key, salt .. nonce .. ct))
	-- Opaque public revision derived from random salt/nonce/MAC (never hashes plaintext Wi-Fi passwords)
	local rev   = to_hex(sha256_raw("DOANDUY_REV_V2|" .. salt .. nonce .. mac)):sub(1, 16)
	return cjson.encode({
		v     = 2,
		hash  = rev,
		salt  = bin.b64encode(salt),
		nonce = bin.b64encode(nonce),
		ct    = bin.b64encode(ct),
		mac   = mac
	}), rev
end

local function decrypt_profile(raw_json, key_override)
	local k = get_mesh_key(key_override)
	if not k then return nil, "default_key_forbidden" end
	if type(raw_json) ~= "string" or #raw_json == 0 or #raw_json > MAX_ENC_BYTES then
		return nil, "invalid_size"
	end
	local env = cjson.decode(raw_json)
	if type(env) ~= "table" or (env.v ~= 1 and env.v ~= 2)
		or type(env.nonce) ~= "string" or type(env.ct) ~= "string" or type(env.mac) ~= "string"
		or #env.nonce > 64 or #env.ct > MAX_ENC_BYTES or #env.mac ~= 64 then
		return nil, "invalid_envelope"
	end
	local nonce = bin.b64decode(env.nonce)
	local ct    = bin.b64decode(env.ct)
	if not nonce or #nonce ~= 16 or not ct or #ct == 0 or #ct > MAX_ENC_BYTES then
		return nil, "invalid_b64"
	end
	local enc_key, mac_key, mac_input
	if env.v == 2 then
		if type(env.salt) ~= "string" or #env.salt > 64 then return nil, "invalid_salt" end
		local salt = bin.b64decode(env.salt)
		if not salt or #salt ~= 16 then return nil, "invalid_salt" end
		enc_key, mac_key = get_mesh_secret_v2(k, salt)
		mac_input = salt .. nonce .. ct
	else
		enc_key, mac_key = get_mesh_secret_v1(k)
		mac_input = nonce .. ct
	end
	local expected_mac = to_hex(hmac_sha256(mac_key, mac_input))
	if not ct_eq(expected_mac, env.mac) then
		return nil, "hmac_mismatch"
	end
	local plain = sha256_ctr(enc_key, nonce, ct)
	local prof  = cjson.decode(plain)
	if type(prof) ~= "table" or type(prof.ssid_2g) ~= "string" then
		return nil, "invalid_payload"
	end
	local rev = (type(env.hash) == "string" and env.hash:match("^[0-9a-fA-F]+$") and #env.hash >= 8 and #env.hash <= 32)
		and env.hash or to_hex(sha256_raw("DOANDUY_REV|" .. env.mac)):sub(1, 16)
	return prof, rev
end

local function cmd_selftest()
	local digest = to_hex(sha256_raw("abc"))
	if digest ~= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" then
		io.stderr:write("SHA256 mismatch: " .. digest .. "\n")
		os.exit(1)
	end
	-- RFC 6070 / RFC 8018 PBKDF2-HMAC-SHA256 known-answer vectors
	local v1 = to_hex(pbkdf2_sha256_block("password", "salt", 1))
	if v1 ~= "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b" then
		io.stderr:write("PBKDF2 iter=1 mismatch: " .. v1 .. "\n")
		os.exit(1)
	end
	local v2 = to_hex(pbkdf2_sha256_block("password", "salt", 2))
	if v2 ~= "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43" then
		io.stderr:write("PBKDF2 iter=2 mismatch: " .. v2 .. "\n")
		os.exit(1)
	end
	local sample = {
		ssid_2g = "TPT Lam", enc_2g = "psk2", key_2g = "SecretPass@2026",
		ssid_5g = "TPT Lam 5G", enc_5g = "psk2", key_5g = "SecretPass@2026"
	}
	if encrypt_profile(sample, DEFAULT_KEY) ~= nil or encrypt_profile(sample, "") ~= nil then
		io.stderr:write("Static default key was not rejected\n")
		os.exit(1)
	end
	local test_key = "CustomMeshClusterKey#9876"
	local env_json, pub_rev = encrypt_profile(sample, test_key)
	if not env_json or not pub_rev or env_json:find("SecretPass@2026", 1, true) or env_json:find("TPT Lam", 1, true) then
		io.stderr:write("Plaintext leaked in ciphertext\n")
		os.exit(1)
	end
	if pub_rev == profile_hash(sample) then
		io.stderr:write("Public revision must be opaque, not raw password hash\n")
		os.exit(1)
	end
	local dec, rev = decrypt_profile(env_json, test_key)
	if not dec or dec.ssid_2g ~= sample.ssid_2g or dec.key_5g ~= sample.key_5g or rev ~= pub_rev then
		io.stderr:write("Decrypt mismatch\n")
		os.exit(1)
	end
	local env = cjson.decode(env_json)
	env.mac = ("0"):rep(64)
	if decrypt_profile(cjson.encode(env), test_key) ~= nil then
		io.stderr:write("Tamper check failed\n")
		os.exit(1)
	end
	if decrypt_profile('{"v":2,"salt":123,"nonce":"a","ct":"b","mac":"' .. ("0"):rep(64) .. '"}', test_key) ~= nil then
		io.stderr:write("Type check failed\n")
		os.exit(1)
	end
	if decrypt_profile(string.rep("A", MAX_ENC_BYTES + 10), test_key) ~= nil then
		io.stderr:write("Oversize check failed\n")
		os.exit(1)
	end
	print("OK")
end

local function ensure_www_symlink()
	if not nixio.fs.stat(ENC_TMP) then return false end
	local lst = nixio.fs.lstat(ENC_WWW)
	local target = (lst and lst.type == "lnk") and nixio.fs.readlink(ENC_WWW) or nil
	if target == ENC_TMP then return true end
	if lst then
		local rok = os.remove(ENC_WWW)
		if not rok and nixio.fs.lstat(ENC_WWW) then return false end
	end
	if nixio.fs.symlink then
		nixio.fs.symlink(ENC_TMP, ENC_WWW)
	else
		os.execute("ln -sf " .. shq(ENC_TMP) .. " " .. shq(ENC_WWW) .. " 2>/dev/null")
	end
	local post = nixio.fs.lstat(ENC_WWW)
	return post ~= nil and post.type == "lnk" and nixio.fs.readlink(ENC_WWW) == ENC_TMP
end

local function cmd_publish()
	local k = get_mesh_key()
	if not k then
		local ok, err = remove_published_profile()
		if not ok then
			io.stderr:write("Failed cleaning published profile: " .. tostring(err) .. "\n")
		end
		io.stderr:write("Skipping Wi-Fi profile publish: set a custom doanduy_mesh.mesh.key instead of the static default.\n")
		return
	end
	local prof = get_local_profile()
	local h = profile_hash(prof)
	local key_fp = to_hex(sha256_raw(k)):sub(1, 16)
	local cache_key = "v2|" .. key_fp .. "|" .. h .. "|" .. tostring(prof.country or "")
	local prev_cache = trim(read_file(PUB_CACHE_KEY_FILE) or "")
	local pub_rev = trim(read_file(PUB_HASH_FILE) or "")
	if prev_cache ~= cache_key or pub_rev == "" or not nixio.fs.stat(ENC_TMP) then
		local enc, rev = encrypt_profile(prof, k)
		if not enc or not rev then
			io.stderr:write("Encrypt failed: " .. tostring(rev) .. "\n")
			os.exit(1)
		end
		local wok, werr = write_atomic(ENC_TMP, enc)
		if not wok then
			io.stderr:write("Write failed: " .. tostring(werr) .. "\n")
			os.exit(1)
		end
		if not ensure_www_symlink() then
			io.stderr:write("Symlink verification failed\n")
			os.exit(1)
		end
		if not write_atomic(PUB_HASH_FILE, rev) or not write_atomic(PUB_CACHE_KEY_FILE, cache_key, "rw-------") then
			io.stderr:write("Cache marker write failed\n")
			os.exit(1)
		end
		pub_rev = rev
	else
		if not ensure_www_symlink() then
			io.stderr:write("Symlink repair failed\n")
			os.exit(1)
		end
	end
	print(pub_rev)
end

local function cmd_sync(master_ip, expected_hash)
	local sync_mode = uci_get(MESH_UCI .. ".mesh.wifi_sync_mode")
	if sync_mode == "" then sync_mode = "master" end

	-- Che do tuy chinh: giu nguyen cau hinh wireless hien tai (bao gom chinh tay trong Mang -> Khong day)
	if sync_mode == "custom" then
		os.exit(0)
	end

	-- Phat hien nguoi dung tu sua Wi-Fi trong Mang -> Khong day: tu chuyen sang custom de khong bi ghi de nguoc lai
	local cur_prof = get_local_profile()
	local cur_h = profile_hash(cur_prof)
	local synced_h = trim(uci_get(MESH_UCI .. ".mesh." .. SYNCED_HASH_OPT))
	if synced_h ~= "" and cur_h ~= synced_h then
		local cmds = {
			"/sbin/uci -q set " .. MESH_UCI .. ".mesh.wifi_sync_mode=custom",
			"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_ssid_2g=" .. cur_prof.ssid_2g),
			"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_ssid_5g=" .. cur_prof.ssid_5g),
			"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_encryption=" .. cur_prof.enc_5g),
			"/sbin/uci -q commit " .. MESH_UCI
		}
		os.execute(table.concat(cmds, " && "))
		os.exit(0)
	end

	-- Master sync mode
	master_ip = trim(master_ip)
	if master_ip == "" then os.exit(1) end
	expected_hash = trim(expected_hash)
	local app_hash, app_country = read_applied_state()
	if expected_hash ~= "" and app_hash == expected_hash and synced_h ~= "" and cur_h == synced_h and enabled_radios_match_country(app_country) then
		os.exit(0)
	end

	local function fetch_enc(ip)
		local u = "http://" .. ip .. "/mesh_wifi_profile.enc"
		local r = exec_read("uclient-fetch -q -T 2 -O - " .. shq(u) .. " 2>/dev/null | head -c " .. tostring(MAX_ENC_BYTES + 1))
		if r == "" then
			r = exec_read("curl -fsSL --max-time 2 " .. shq(u) .. " 2>/dev/null | head -c " .. tostring(MAX_ENC_BYTES + 1))
		end
		return r
	end
	local raw = fetch_enc(master_ip)
	if raw == "" then
		local u_gw = trim(uci_get(MESH_UCI .. ".mesh.underlay_gw"))
		if u_gw ~= "" and u_gw ~= master_ip then
			raw = fetch_enc(u_gw)
		end
	end
	if raw == "" or #raw > MAX_ENC_BYTES then os.exit(1) end

	local prof, rev = decrypt_profile(raw)
	if not prof then os.exit(1) end

	if not backup_orig_wifi_once() then
		io.stderr:write("Failed creating 0600 original Wi-Fi backup\n")
		os.exit(1)
	end
	local changed = apply_profile_to_local(prof)
	if changed == nil then os.exit(1) end
	local post_h = profile_hash(get_local_profile())
	local pc = trim(prof.country):upper()
	local app_rec = (pc:match("^[A-Z][A-Z]$") and pc ~= "00") and (rev .. "|" .. pc) or rev
	if not write_atomic(APP_HASH_FILE, app_rec) then os.exit(1) end
	if synced_h ~= post_h then
		os.execute("/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh." .. SYNCED_HASH_OPT .. "=" .. post_h) .. " && /sbin/uci -q commit " .. MESH_UCI)
	end
	os.exit(changed and 2 or 0)
end

local function cmd_summary()
	local sync_mode = uci_get(MESH_UCI .. ".mesh.wifi_sync_mode")
	if sync_mode == "" then sync_mode = "master" end
	local prof = get_local_profile()
	local h = profile_hash(prof)
	local pub_h = trim(read_file(PUB_HASH_FILE) or "")
	local app_h, app_c = read_applied_state()
	local synced_h = trim(uci_get(MESH_UCI .. ".mesh." .. SYNCED_HASH_OPT))
	local enc = prof.enc_5g ~= "" and prof.enc_5g or prof.enc_2g
	local has_key = (prof.key_5g ~= "" or prof.key_2g ~= "")
	local opaque_rev = (pub_h ~= "" and pub_h) or (app_h ~= "" and app_h) or ""
	print(cjson.encode({
		sync_mode        = sync_mode,
		ssid_2g          = prof.ssid_2g,
		ssid_5g          = prof.ssid_5g,
		encryption       = enc,
		enc_2g           = prof.enc_2g,
		enc_5g           = prof.enc_5g,
		has_key          = has_key,
		has_key_2g       = (prof.key_2g ~= ""),
		has_key_5g       = (prof.key_5g ~= ""),
		wifi_hash        = opaque_rev,
		default_mesh_key = is_default_mesh_key(uci_get(MESH_UCI .. ".mesh.key")),
		synced           = (sync_mode == "master" and ((app_h ~= "" and synced_h == h and enabled_radios_match_country(app_c)) or (app_h == "" and pub_h ~= "")))
	}))
end

local function resolve_band_security(req_enc, req_key, keep_flag, cur_key, fallback_enc, fallback_key)
	local raw_enc = trim(req_enc)
	if raw_enc == "" then raw_enc = trim(fallback_enc) end
	if raw_enc == "none" then return "none", "" end
	local k = tostring(req_key or fallback_key or ""):gsub("[\r\n]", "")
	if k == "" and keep_flag ~= false then
		k = cur_key or ""
	end
	if #k < 8 or #k > 63 then return nil, nil end
	local enc = normalize_enc(raw_enc ~= "" and raw_enc or "psk2", k)
	return enc, k
end

local function cmd_set_wifi()
	local raw = io.read("*a") or ""
	local req = cjson.decode(raw)
	if type(req) ~= "table" then
		print(cjson.encode({ success = false, message = "Dữ liệu không hợp lệ" }))
		return
	end

	os.execute("mkdir -p /etc/config /tmp 2>/dev/null; touch /etc/config/" .. MESH_UCI)
	if uci_get(MESH_UCI .. ".mesh") == "" then
		os.execute("/sbin/uci -q set " .. MESH_UCI .. ".mesh=mesh && /sbin/uci -q commit " .. MESH_UCI)
	end

	local mode = trim(req.sync_mode)
	if mode == "master" then
		os.execute("/sbin/uci -q set " .. MESH_UCI .. ".mesh.wifi_sync_mode=master; /sbin/uci -q delete " .. MESH_UCI .. ".mesh." .. SYNCED_HASH_OPT .. " 2>/dev/null; /sbin/uci -q commit " .. MESH_UCI)
		os.remove(APP_HASH_FILE)
		local prof = get_local_profile()
		print(cjson.encode({
			success    = true,
			sync_mode  = "master",
			ssid_2g    = prof.ssid_2g,
			ssid_5g    = prof.ssid_5g,
			enc_2g     = prof.enc_2g,
			enc_5g     = prof.enc_5g,
			encryption = prof.enc_5g ~= "" and prof.enc_5g or prof.enc_2g,
			has_key    = (prof.key_5g ~= "" or prof.key_2g ~= ""),
			has_key_2g = (prof.key_2g ~= ""),
			has_key_5g = (prof.key_5g ~= ""),
			reload     = false,
			message    = "Đã bật chế độ đồng bộ Wi-Fi tự động theo Router Chính!"
		}))
		return
	end

	if mode ~= "custom" then
		print(cjson.encode({ success = false, message = "Chế độ đồng bộ không hợp lệ" }))
		return
	end

	local s2 = trim(req.ssid_2g):gsub("[\r\n]", "")
	local s5 = trim(req.ssid_5g):gsub("[\r\n]", "")
	if s2 == "" and s5 ~= "" then s2 = s5 end
	if s5 == "" and s2 ~= "" then s5 = s2 end
	if #s2 < 1 or #s2 > 32 or #s5 < 1 or #s5 > 32 then
		print(cjson.encode({ success = false, message = "Tên Wi-Fi (SSID) phải từ 1 đến 32 ký tự!" }))
		return
	end

	local cur = get_local_profile()
	local legacy_key = tostring(req.key or ""):gsub("[\r\n]", "")
	local keep2 = (req.keep_key_2g ~= nil) and (req.keep_key_2g ~= false) or (req.keep_key ~= false)
	local keep5 = (req.keep_key_5g ~= nil) and (req.keep_key_5g ~= false) or (req.keep_key ~= false)
	local cur_k2 = (cur.key_2g ~= "" and cur.key_2g) or uci_get(MESH_UCI .. ".mesh.custom_key_2g")
	if cur_k2 == "" then cur_k2 = uci_get(MESH_UCI .. ".mesh.custom_key") end
	local cur_k5 = (cur.key_5g ~= "" and cur.key_5g) or uci_get(MESH_UCI .. ".mesh.custom_key_5g")
	if cur_k5 == "" then cur_k5 = uci_get(MESH_UCI .. ".mesh.custom_key") end

	local enc2, key2 = resolve_band_security(req.enc_2g, req.key_2g, keep2, cur_k2, req.encryption or "psk2", legacy_key)
	local enc5, key5 = resolve_band_security(req.enc_5g, req.key_5g, keep5, cur_k5, req.encryption or "psk2", legacy_key)
	if not enc2 or not enc5 then
		print(cjson.encode({ success = false, message = "Mật khẩu Wi-Fi phải từ 8 đến 63 ký tự!" }))
		return
	end

	local cmds = {
		"/sbin/uci -q set " .. MESH_UCI .. ".mesh.wifi_sync_mode=custom",
		"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_ssid_2g=" .. s2),
		"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_ssid_5g=" .. s5),
		"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_encryption=" .. enc5),
		"/sbin/uci -q set " .. shq(MESH_UCI .. ".mesh.custom_key=" .. (key5 ~= "" and key5 or key2)),
		"/sbin/uci -q delete " .. MESH_UCI .. ".mesh." .. SYNCED_HASH_OPT .. " 2>/dev/null; true",
		"/sbin/uci -q commit " .. MESH_UCI
	}
	os.execute(table.concat(cmds, " ; "))

	local changed = apply_profile_to_local({
		ssid_2g = s2, enc_2g = enc2, key_2g = key2,
		ssid_5g = s5, enc_5g = enc5, key_5g = key5
	})
	os.remove(PUB_HASH_FILE)
	os.remove(PUB_CACHE_KEY_FILE)

	print(cjson.encode({
		success    = true,
		sync_mode  = "custom",
		ssid_2g    = s2,
		ssid_5g    = s5,
		enc_2g     = enc2,
		enc_5g     = enc5,
		encryption = enc5,
		has_key    = (key5 ~= "" or key2 ~= ""),
		has_key_2g = (key2 ~= ""),
		has_key_5g = (key5 ~= ""),
		changed    = changed,
		reload     = changed,
		message    = "Đã lưu và áp dụng Wi-Fi riêng (2.4G: " .. s2 .. " / 5G: " .. s5 .. ")!"
	}))
end

local function cmd_restore_orig()
	local sync_mode = uci_get(MESH_UCI .. ".mesh.wifi_sync_mode")
	if sync_mode == "custom" then
		os.exit(0)
	end
	local raw = read_file(ORIG_BACKUP)
	if not raw or trim(raw) == "" then
		os.exit(0)
	end
	local prof = cjson.decode(raw)
	if type(prof) ~= "table" or (not prof.ssid_2g and not prof.ssid_5g) then
		os.exit(0)
	end
	local changed = apply_profile_to_local(prof, true)
	if changed == nil then os.exit(1) end
	os.remove(ORIG_BACKUP)
	os.remove(APP_HASH_FILE)
	os.exit(changed and 2 or 0)
end

local action = arg[1] or "summary"
if action == "selftest" then
	cmd_selftest()
elseif action == "publish" then
	cmd_publish()
elseif action == "sync" then
	cmd_sync(arg[2], arg[3])
elseif action == "summary" then
	cmd_summary()
elseif action == "set_wifi" then
	cmd_set_wifi()
elseif action == "unpublish" then
	local ok, err = remove_published_profile()
	if not ok then
		io.stderr:write("Unpublish failed: " .. tostring(err) .. "\n")
		os.exit(1)
	end
elseif action == "restore_orig" then
	cmd_restore_orig()
else
	io.stderr:write("Unknown action: " .. tostring(action) .. "\n")
	os.exit(1)
end
