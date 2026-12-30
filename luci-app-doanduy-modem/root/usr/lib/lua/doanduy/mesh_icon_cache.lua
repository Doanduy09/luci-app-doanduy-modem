#!/usr/bin/lua
-- [VERIFIED-GOLDEN: mesh-icon-cache-r252 | 2026-12-30 | DO NOT MODIFY UNLESS TARGETED]
-- DOANDUY Auto-Mesh Custom Router Icon Cache & Hardened Discovery Helper
-- Pure Lua 5.1 + cjson.safe + nixio (no shell interpolation, zero proxy fetch)

local cjson = require("cjson.safe")
local ok_nixio, nixio = pcall(require, "nixio")
local fs = ok_nixio and nixio.fs or nil

local CACHE_DIR      = os.getenv("DOANDUY_CUSTOM_ICON_DIR") or "/etc/doanduy/custom_routers"
local NEG_FILE       = os.getenv("DOANDUY_ICON_NEG_FILE") or "/tmp/doanduy_mesh_icon_neg.json"
local OVERRIDES_FILE = os.getenv("DOANDUY_ICON_OVERRIDES_FILE") or "/etc/doanduy/mesh_router_overrides.json"
local MANIFEST_FILE  = os.getenv("DOANDUY_ICON_MANIFEST_FILE") or "/www/luci-static/resources/doanduy/routers/manifest.json"
local LOCK_DIR       = os.getenv("DOANDUY_ICON_LOCK_DIR") or "/var/lock"
local LOCK_FILE      = LOCK_DIR .. "/doanduy_mesh_icon.lock"
local DISC_LOCK_FILE = LOCK_DIR .. "/doanduy_mesh_discover.lock"
local CURL_BIN       = os.getenv("DOANDUY_ICON_CURL_BIN") or "/usr/bin/curl"

local MAX_FILES           = 12
local MAX_RAW_BYTES       = 32768
local MAX_DATAURL_LEN     = 44000
local MAX_JSON_QUOTA      = 393216
local MAX_HTML_BYTES      = 393216
local MAX_OVERRIDES       = 32
local MAX_OVERRIDES_BYTES = 8192
local MIN_FREE_KB         = 2048
local NEG_TTL_SEC         = 86400
local MIN_DIM             = 16
local MAX_DIM             = 384

local BANNED_DOMAINS = {
	"freepik", "shutterstock", "vecteezy", "istockphoto",
	"alamy", "dreamstime", "123rf", "depositphotos", "taobao", "alicdn"
}

local GENERIC_SLUGS = {
	router = true, router_chinh = true, router_ch_nh = true, router_phu = true, router_ph = true,
	router_doanduy = true, doanduy = true, openwrt = true, immortalwrt = true, unknown = true, mesh_node = true
}

local function out_json(tbl)
	local s = cjson.encode(tbl)
	if s then io.write(s .. "\n") else io.write('{"success":false,"code":"json_encode_error"}\n') end
end

local function trim(s)
	return tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function has_fs()
	return fs ~= nil and fs.lstat ~= nil and fs.stat ~= nil and fs.mkdir ~= nil
end

local function is_symlink(path)
	if not has_fs() then return true end
	local st = fs.lstat(path)
	return st ~= nil and st.type == "lnk"
end

local function is_regular_file(path)
	if not has_fs() then return false end
	local st = fs.lstat(path)
	return st ~= nil and st.type == "reg"
end

local function file_size(path)
	if not has_fs() then return 0 end
	local st = fs.lstat(path)
	if st and st.type == "reg" then return tonumber(st.size) or 0 end
	return 0
end

local function valid_slug(slug)
	if type(slug) ~= "string" then return false end
	local len = #slug
	if len < 2 or len > 48 then return false end
	if slug:match("^[a-z0-9_]+$") == nil then return false end
	if GENERIC_SLUGS[slug] then return false end
	return true
end

local function slugify(raw)
	local s = tostring(raw or ""):lower()
	s = s:gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", "")
	if #s > 48 then s = s:sub(1, 48):gsub("_+$", "") end
	if not valid_slug(s) then return "" end
	return s
end

local function sanitize_model(raw)
	local s = tostring(raw or "")
	-- Strip MAC addresses, IPv4, IPv6 fragments, control chars, punctuation
	s = s:gsub("%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x", " ")
	s = s:gsub("%d+%.%d+%.%d+%.%d+", " ")
	s = s:gsub("[%x:]*:[%x:]*:[%x:]*", " ")
	s = s:gsub("[%c\"';<>\\|`$]", " ")
	s = s:gsub("[^A-Za-z0-9 +%._%-]", " ")
	s = trim(s:gsub("%s+", " "))
	if #s > 48 then s = trim(s:sub(1, 48)) end
	local low = s:lower()
	if #s < 4 or not s:match("[A-Za-z0-9]") then return "" end
	if low == "router" or low == "router chinh" or low == "router ch nh" or low == "router phu" or low == "router ph" or low == "router doanduy" or low == "doanduy" or low == "openwrt" or low == "immortalwrt" or low == "unknown" then
		return ""
	end
	return s
end

local function url_encode(str)
	return tostring(str or ""):gsub("([^A-Za-z0-9%-_%.~])", function(ch)
		return string.format("%%%02X", string.byte(ch))
	end)
end

local function html_unescape(s)
	s = tostring(s or "")
	s = s:gsub("&quot;", '"')
	s = s:gsub("&#34;", '"')
	s = s:gsub("&#39;", "'")
	s = s:gsub("&apos;", "'")
	s = s:gsub("&lt;", "<")
	s = s:gsub("&gt;", ">")
	s = s:gsub("&amp;", "&")
	return s
end

-- Validate every path segment is non-symlink; optionally create missing tail directories
local function validate_dir(dir, create_missing)
	if not has_fs() then return false, "fs_unavailable" end
	if type(dir) ~= "string" or dir == "" then return false, "bad_dir" end
	if dir:find("%.%.", 1, true) then return false, "dir_traversal" end
	local cur = ""
	local is_abs = (dir:sub(1, 1) == "/")
	for seg in dir:gmatch("[^/]+") do
		cur = (is_abs or cur ~= "") and (cur .. "/" .. seg) or seg
		local lst = fs.lstat(cur)
		if lst then
			if lst.type == "lnk" then
				-- Allow standard OpenWrt top-level /var -> /tmp symlink only for LOCK_DIR parent
				if cur == "/var" and dir == LOCK_DIR then
					local st = fs.stat(cur)
					if not st or st.type ~= "dir" then return false, "dir_not_dir" end
				else
					return false, "dir_symlink"
				end
			elseif lst.type ~= "dir" then
				return false, "dir_not_dir"
			end
		else
			if not create_missing then return false, "dir_missing" end
			local mk_ok = fs.mkdir(cur, "755")
			if not mk_ok then return false, "mkdir_failed" end
		end
	end
	return true, nil
end

local function read_file_bounded(path, max_bytes)
	if not is_regular_file(path) then return nil end
	local f = io.open(path, "rb")
	if not f then return nil end
	local data = f:read(max_bytes or 65536)
	f:close()
	return data
end

local function atomic_write_file(target_path, content, mode_str)
	if not has_fs() or not ok_nixio or not nixio.open then return false, "io_unavailable" end
	if is_symlink(target_path) then return false, "target_symlink" end
	local dir = target_path:match("^(.*)/[^/]+$") or "."
	local pid = (nixio.getpid and nixio.getpid()) or 0
	local flags = nixio.open_flags and nixio.open_flags("wronly", "creat", "excl") or "w+"
	local mode = mode_str or "644"

	local tmp_path, fd
	for attempt = 1, 8 do
		local cand = dir .. "/.tmp_icon_" .. tostring(pid) .. "_" .. tostring(os.time()) .. "_" .. tostring(attempt)
		if not fs.lstat(cand) then
			fd = nixio.open(cand, flags, mode)
			if fd then
				tmp_path = cand
				break
			end
		end
	end
	if not fd or not tmp_path then return false, "tmp_create_failed" end

	local ok_w = true
	local pos = 1
	local total_len = #content
	while pos <= total_len do
		local written = fd:write(content:sub(pos))
		if not written or written <= 0 then
			ok_w = false
			break
		end
		pos = pos + written
	end
	local ok_c = fd:close()
	if not ok_w or not ok_c then
		os.remove(tmp_path)
		return false, "write_failed"
	end
	if fs.chmod then
		local ch_ok = fs.chmod(tmp_path, mode)
		if not ch_ok then
			os.remove(tmp_path)
			return false, "chmod_failed"
		end
	end
	if is_symlink(target_path) then
		os.remove(tmp_path)
		return false, "target_symlink"
	end
	local ok_mv = os.rename(tmp_path, target_path)
	if not ok_mv then
		os.remove(tmp_path)
		return false, "rename_failed"
	end
	return true, nil
end

-- Strict fail-closed locking using nixio.open + fd:lock (stock LuCI nixio has NO nixio.fcntl!)
local function with_named_lock(lock_path, nonblock, fn)
	if not ok_nixio or not nixio.open or not has_fs() then
		return { success = false, code = "lock_unavailable" }
	end
	local ok_dir, derr = validate_dir(LOCK_DIR, true)
	if not ok_dir then
		return { success = false, code = derr or "lock_dir_unsafe" }
	end
	local lst = fs.lstat(lock_path)
	if lst and lst.type == "lnk" then
		return { success = false, code = "lock_symlink" }
	end
	local fd = nixio.open(lock_path, "w+", "600")
	if not fd or not fd.lock then
		if fd then pcall(function() fd:close() end) end
		return { success = false, code = "lock_unavailable" }
	end
	local mode = nonblock and "tlock" or "lock"
	local locked = fd:lock(mode)
	if not locked then
		pcall(function() fd:close() end)
		return { success = false, code = "busy" }
	end
	local ok_call, res = pcall(fn)
	pcall(function() fd:lock("ulock") end)
	pcall(function() fd:close() end)
	if not ok_call then return { success = false, code = "internal_error" } end
	return res
end

local function with_lock(nonblock, fn)
	return with_named_lock(LOCK_FILE, nonblock, fn)
end

local function valid_override_key(k)
	if type(k) ~= "string" then return false end
	if k:sub(1, 4) == "mac:" then
		if #k ~= 21 then return false end
		local m = k:sub(5)
		if m:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") == nil then return false end
		if m ~= m:lower() then return false end
		if m == "00:00:00:00:00:00" or m == "ff:ff:ff:ff:ff:ff" then return false end
		local fb = tonumber(m:sub(1, 2), 16)
		if not fb or (fb % 4) ~= 0 then return false end
		return true
	elseif k:sub(1, 3) == "ip:" then
		local o1, o2, o3, o4 = k:match("^ip:(%d+)%.(%d+)%.(%d+)%.(%d+)$")
		if not o1 then return false end
		local octs = { o1, o2, o3, o4 }
		for i = 1, 4 do
			local s = octs[i]
			if #s > 3 or (#s > 1 and s:sub(1, 1) == "0") then return false end
			local n = tonumber(s)
			if not n or n < 0 or n > 255 then return false end
		end
		return true
	end
	return false
end

local function load_overrides_map()
	local ovr_dir = OVERRIDES_FILE:match("^(.*)/[^/]+$") or "/etc/doanduy"
	if not validate_dir(ovr_dir, false) then return {} end
	if not is_regular_file(OVERRIDES_FILE) then return {} end
	local raw = read_file_bounded(OVERRIDES_FILE, MAX_OVERRIDES_BYTES + 1024)
	if not raw then return {} end
	local doc = cjson.decode(raw)
	if type(doc) ~= "table" then return {} end
	local out = {}
	for k, v in pairs(doc) do
		if valid_override_key(k) and type(v) == "table" then
			local t = tostring(v.type or "")
			local id = tostring(v.id or "")
			if (t == "catalog" or t == "custom") and valid_slug(id) then
				out[k] = { type = t, id = id, updated_at = tonumber(v.updated_at) or 0 }
			end
		end
	end
	return out
end

local function catalog_has_id(target_id)
	if not valid_slug(target_id) then return false end
	if not is_regular_file(MANIFEST_FILE) then return false end
	local raw = read_file_bounded(MANIFEST_FILE, 262144)
	if not raw then return false end
	local doc = cjson.decode(raw)
	if type(doc) ~= "table" or type(doc.devices) ~= "table" then return false end
	for _, d in ipairs(doc.devices) do
		if type(d) == "table" and d.id == target_id then return true end
	end
	return false
end

local function get_free_kb()
	local env_free = tonumber(os.getenv("DOANDUY_ICON_FREE_KB") or "")
	if env_free ~= nil then return math.floor(env_free) end
	local check_path = "/"
	if has_fs() and fs.stat("/overlay") then check_path = "/overlay" end
	if not ok_nixio or not nixio.pipe or not nixio.fork or not nixio.execp then
		return 0
	end
	local rfd, wfd = nixio.pipe()
	if not rfd or not wfd then return 0 end
	local pid = nixio.fork()
	if pid == 0 then
		rfd:close()
		nixio.dup(wfd, nixio.stdout)
		local dn = nixio.open("/dev/null", "w")
		if dn then nixio.dup(dn, nixio.stderr); dn:close() end
		wfd:close()
		nixio.execp("df", "-k", check_path)
		os.exit(127)
	end
	wfd:close()
	local out = rfd:read(2048) or ""
	rfd:close()
	if pid and pid > 0 then nixio.waitpid(pid) end
	local line2 = out:match("[^\n]*\n([^\n]+)")
	if not line2 then return 0 end
	local cols = {}
	for tok in line2:gmatch("%S+") do cols[#cols + 1] = tok end
	local avail = tonumber(cols[4])
	if not avail then return 0 end
	return math.floor(avail)
end

-- Strict Base64 decoder (enforces valid terminal padding, rejects e.g. AA=A / =AAA)
local B64_MAP = {}
do
	local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	for i = 1, #chars do B64_MAP[chars:byte(i)] = i - 1 end
end

local function base64_decode(s)
	if type(s) ~= "string" or #s == 0 or (#s % 4) ~= 0 then return nil end
	if s:match("[^A-Za-z0-9+/=]") then return nil end
	local eq_pos = s:find("=", 1, true)
	if eq_pos then
		if eq_pos < #s - 1 then return nil end
		if s:sub(eq_pos):match("^=+$") == nil then return nil end
	end
	local out = {}
	local n = 0
	for i = 1, #s, 4 do
		local c1, c2, c3, c4 = s:byte(i, i + 3)
		local v1, v2 = B64_MAP[c1], B64_MAP[c2]
		local v3 = (c3 == 61) and 0 or B64_MAP[c3]
		local v4 = (c4 == 61) and 0 or B64_MAP[c4]
		if v1 == nil or v2 == nil or v3 == nil or v4 == nil then return nil end
		local triple = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
		n = n + 1
		if c3 == 61 then
			out[n] = string.char(math.floor(triple / 65536) % 256)
		elseif c4 == 61 then
			out[n] = string.char(math.floor(triple / 65536) % 256, math.floor(triple / 256) % 256)
		else
			out[n] = string.char(math.floor(triple / 65536) % 256, math.floor(triple / 256) % 256, triple % 256)
		end
	end
	return table.concat(out)
end

local function u16_le(s, i)
	local b1, b2 = s:byte(i, i + 1)
	if not b1 or not b2 then return nil end
	return b1 + b2 * 256
end

local function u24_le(s, i)
	local b1, b2, b3 = s:byte(i, i + 2)
	if not b1 or not b2 or not b3 then return nil end
	return b1 + b2 * 256 + b3 * 65536
end

local function u32_le(s, i)
	local b1, b2, b3, b4 = s:byte(i, i + 3)
	if not b1 or not b2 or not b3 or not b4 then return nil end
	return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

local function u32_be(s, i)
	local b1, b2, b3, b4 = s:byte(i, i + 3)
	if not b1 or not b2 or not b3 or not b4 then return nil end
	return b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
end

-- Strict PNG validator: signature, IHDR dims, requires non-empty IDAT, forbids APNG acTL, clean IEND
local function validate_png(bin)
	local len = #bin
	if len < 57 or bin:sub(1, 8) ~= "\137PNG\r\n\26\n" then return nil, "bad_png_sig" end
	local ihdr_len = u32_be(bin, 9)
	if ihdr_len ~= 13 or bin:sub(13, 16) ~= "IHDR" then return nil, "bad_png_ihdr" end
	local w = u32_be(bin, 17)
	local h = u32_be(bin, 21)
	if not w or not h or w < MIN_DIM or w > MAX_DIM or h < MIN_DIM or h > MAX_DIM then
		return nil, "bad_png_dims"
	end
	local pos = 9
	local saw_iend = false
	local saw_idat = false
	while pos + 11 <= len do
		local clen = u32_be(bin, pos)
		local ctype = bin:sub(pos + 4, pos + 7)
		if not clen or pos + 11 + clen > len then return nil, "bad_png_chunk" end
		if ctype == "acTL" then return nil, "animated_png_rejected" end
		if ctype == "IDAT" and clen > 0 then saw_idat = true end
		pos = pos + 12 + clen
		if ctype == "IEND" then
			if clen ~= 0 then return nil, "bad_png_iend" end
			saw_iend = true
			break
		end
	end
	if not saw_idat then return nil, "missing_png_idat" end
	if not saw_iend or pos ~= len + 1 then return nil, "truncated_png" end
	return { format = "png", w = w, h = h }, nil
end

local function parse_vp8l_dims(bin, dpos, csz)
	if csz < 5 or bin:byte(dpos) ~= 0x2f then return nil, nil end
	local b1, b2, b3, b4 = bin:byte(dpos + 1, dpos + 4)
	if not b4 then return nil, nil end
	return b1 + (b2 % 64) * 256 + 1, math.floor(b2 / 64) + b3 * 4 + (b4 % 16) * 1024 + 1
end

local function parse_vp8_dims(bin, dpos, csz)
	if csz < 10 then return nil, nil end
	local ft = bin:byte(dpos)
	if not ft or (ft % 2) ~= 0 then return nil, nil end
	local s1, s2, s3 = bin:byte(dpos + 3, dpos + 5)
	if s1 ~= 0x9d or s2 ~= 0x01 or s3 ~= 0x2a then return nil, nil end
	return (u16_le(bin, dpos + 6) or 0) % 16384, (u16_le(bin, dpos + 8) or 0) % 16384
end

-- Strict WebP validator: RIFF/WEBP size, rejects ANIM/ANMF, requires real VP8/VP8L payload & cross-checks VP8X dims
local function validate_webp(bin)
	local len = #bin
	if len < 26 or bin:sub(1, 4) ~= "RIFF" or bin:sub(9, 12) ~= "WEBP" then
		return nil, "bad_webp_sig"
	end
	local riff_sz = u32_le(bin, 5)
	if not riff_sz or (riff_sz + 8) ~= len then return nil, "bad_webp_size" end

	local w, h
	local is_vp8x = false
	local saw_payload = false
	local pos = 13
	local first_chunk = true
	while pos + 7 <= len do
		local tag = bin:sub(pos, pos + 3)
		local csz = u32_le(bin, pos + 4)
		local pad = (csz and (csz % 2) == 1) and 1 or 0
		if not csz or (pos + 7 + csz + pad) > len then return nil, "bad_webp_chunk" end
		if tag == "ANIM" or tag == "ANMF" then return nil, "animated_webp_rejected" end
		local dpos = pos + 8
		if first_chunk then
			first_chunk = false
			if tag == "VP8X" then
				if csz < 10 then return nil, "bad_vp8x" end
				local flags = bin:byte(dpos)
				if not flags or (flags % 4) >= 2 then return nil, "animated_webp_rejected" end
				w = (u24_le(bin, dpos + 4) or -1) + 1
				h = (u24_le(bin, dpos + 7) or -1) + 1
				is_vp8x = true
			elseif tag == "VP8L" then
				w, h = parse_vp8l_dims(bin, dpos, csz)
				if not w then return nil, "bad_vp8l" end
				saw_payload = true
			elseif tag == "VP8 " then
				w, h = parse_vp8_dims(bin, dpos, csz)
				if not w then return nil, "bad_vp8" end
				saw_payload = true
			else
				return nil, "unsupported_webp_chunk"
			end
		elseif is_vp8x and (tag == "VP8L" or tag == "VP8 ") then
			local iw, ih
			if tag == "VP8L" then iw, ih = parse_vp8l_dims(bin, dpos, csz)
			else iw, ih = parse_vp8_dims(bin, dpos, csz) end
			if not iw or not ih then return nil, "bad_webp_payload" end
			if iw ~= w or ih ~= h then return nil, "vp8x_dim_mismatch" end
			saw_payload = true
		end
		pos = pos + 8 + csz + pad
	end
	if pos ~= len + 1 then return nil, "truncated_webp" end
	if not saw_payload then return nil, "missing_webp_payload" end
	if not w or not h or w < MIN_DIM or w > MAX_DIM or h < MIN_DIM or h > MAX_DIM then
		return nil, "bad_webp_dims"
	end
	return { format = "webp", w = w, h = h }, nil
end

local function load_neg_map()
	local raw = read_file_bounded(NEG_FILE, 65536)
	if not raw then return {} end
	local doc = cjson.decode(raw)
	if type(doc) ~= "table" then return {} end
	local now = os.time()
	local out = {}
	for k, v in pairs(doc) do
		if valid_slug(k) and type(v) == "number" and (now - v) < NEG_TTL_SEC and v <= (now + 300) then
			out[k] = math.floor(v)
		end
	end
	return out
end

local function save_neg_map(map)
	local s = cjson.encode(map or {})
	if s then atomic_write_file(NEG_FILE, s .. "\n", "600") end
end

-- Count ALL regular *.json files (including malformed/oversized) for strict quota enforcement
local function list_cache_entries()
	local entries = {}
	local total_bytes = 0
	if not has_fs() or not fs.dir then return entries, 0 end
	local ok_d = validate_dir(CACHE_DIR, false)
	if not ok_d then return entries, 0 end
	local iter = fs.dir(CACHE_DIR)
	if not iter then return entries, 0 end
	for fn in iter do
		local slug = fn:match("^([a-z0-9_]+)%.json$")
		if slug and valid_slug(slug) then
			local p = CACHE_DIR .. "/" .. fn
			if is_regular_file(p) then
				local sz = file_size(p)
				local model = slug
				local w, h, updated_at, valid_item = 0, 0, 0, false
				if sz > 0 and sz <= (MAX_DATAURL_LEN + 1024) then
					local raw = read_file_bounded(p, MAX_DATAURL_LEN + 1024)
					local obj = raw and cjson.decode(raw) or nil
					if type(obj) == "table" and type(obj.dataUrl) == "string" then
						model = tostring(obj.model or slug)
						w = tonumber(obj.w) or 0
						h = tonumber(obj.h) or 0
						updated_at = tonumber(obj.updated_at) or 0
						valid_item = true
					end
				end
				total_bytes = total_bytes + sz
				entries[#entries + 1] = {
					slug = slug,
					path = p,
					size = sz,
					model = model,
					w = w,
					h = h,
					updated_at = updated_at,
					valid = valid_item
				}
			end
		end
	end
	return entries, total_bytes
end

local function handle_get(req)
	local slug = req and req.slug or ""
	local ok_d, derr = validate_dir(CACHE_DIR, false)
	if not ok_d then
		if derr == "dir_missing" then
			if slug ~= "" then
				if not valid_slug(slug) then return { success = false, code = "bad_slug" } end
				return { success = false, code = "not_found" }
			end
			return { success = true, items = {}, neg = load_neg_map(), overrides = load_overrides_map() }
		end
		return { success = false, code = derr or "cache_dir_unsafe" }
	end
	if slug ~= "" then
		if not valid_slug(slug) then return { success = false, code = "bad_slug" } end
		local p = CACHE_DIR .. "/" .. slug .. ".json"
		if is_symlink(p) then return { success = false, code = "target_symlink" } end
		if not is_regular_file(p) then return { success = false, code = "not_found" } end
		local raw = read_file_bounded(p, MAX_DATAURL_LEN + 1024)
		local obj = raw and cjson.decode(raw) or nil
		if type(obj) ~= "table" or type(obj.dataUrl) ~= "string" then
			return { success = false, code = "corrupt_entry" }
		end
		return {
			success = true,
			slug = slug,
			model = tostring(obj.model or slug),
			w = tonumber(obj.w) or 0,
			h = tonumber(obj.h) or 0,
			dataUrl = obj.dataUrl
		}
	end
	local entries = list_cache_entries()
	local items = {}
	for _, e in ipairs(entries) do
		if e.valid then
			items[e.slug] = { slug = e.slug, model = e.model, w = e.w, h = e.h, updated_at = e.updated_at }
		end
	end
	return { success = true, items = items, neg = load_neg_map(), overrides = load_overrides_map() }
end

local function fetch_bing_html(query_str)
	if not ok_nixio or not nixio.pipe or not nixio.fork or not nixio.exec then
		return nil, "missing_nixio"
	end
	local url = "https://www.bing.com/images/search?q=" .. url_encode(query_str)
	local rfd, wfd = nixio.pipe()
	if not rfd or not wfd then return nil, "pipe_failed" end
	local pid = nixio.fork()
	if not pid then
		rfd:close(); wfd:close()
		return nil, "fork_failed"
	end
	if pid == 0 then
		rfd:close()
		nixio.dup(wfd, nixio.stdout)
		local dn = nixio.open("/dev/null", "r+")
		if dn then
			nixio.dup(dn, nixio.stdin)
			nixio.dup(dn, nixio.stderr)
			dn:close()
		end
		wfd:close()
		nixio.setenv("http_proxy", nil)
		nixio.setenv("https_proxy", nil)
		nixio.setenv("HTTP_PROXY", nil)
		nixio.setenv("HTTPS_PROXY", nil)
		nixio.setenv("ALL_PROXY", nil)
		nixio.setenv("all_proxy", nil)
		nixio.setenv("NO_PROXY", "*")
		nixio.exec(CURL_BIN,
			"-q", "-fsSL",
			"--proto", "=https",
			"--max-redirs", "0",
			"--connect-timeout", "3",
			"--max-time", "6",
			"--max-filesize", tostring(MAX_HTML_BYTES),
			"-A", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/125.0.0.0 Safari/537.36",
			url
		)
		os.exit(127)
	end
	wfd:close()
	local chunks = {}
	local got = 0
	local overflow = false
	while true do
		local chunk = rfd:read(16384)
		if not chunk or #chunk == 0 then break end
		if got + #chunk > MAX_HTML_BYTES then
			overflow = true
			if nixio.kill then pcall(nixio.kill, pid, 9) end
			break
		end
		chunks[#chunks + 1] = chunk
		got = got + #chunk
	end
	rfd:close()
	local _, wst, wcode = nixio.waitpid(pid)
	if overflow then return nil, "response_too_large" end
	if wst ~= "exited" or wcode ~= 0 then return nil, "fetch_failed" end
	return table.concat(chunks), nil
end

local function is_allowed_bing_thumb(u)
	if type(u) ~= "string" then return false end
	if u:match("^https://ts[1-4]%.mm%.bing%.net/th%?id=OIP%.[A-Za-z0-9_%-]+$") then return true end
	if u:match("^https://tse[1-4]%.mm%.bing%.net/th%?id=OIP%.[A-Za-z0-9_%-]+$") then return true end
	return false
end

local function extract_model_tokens(model)
	local tokens = {}
	for tok in tostring(model or ""):lower():gmatch("[a-z0-9]+") do
		if #tok >= 3 and tok ~= "router" and tok ~= "wifi" and tok ~= "mesh" and tok ~= "wireless" and tok ~= "dual" and tok ~= "band" and tok ~= "cpe" then
			tokens[#tokens + 1] = { val = tok, has_digit = (tok:match("%d") ~= nil) }
		end
	end
	return tokens
end

local function is_banned_domain(text)
	local low = tostring(text or ""):lower()
	for _, b in ipairs(BANNED_DOMAINS) do
		if low:find(b, 1, true) then return true end
	end
	return false
end

local function handle_discover(req)
	local model = sanitize_model(req and req.model)
	if model == "" then return { success = false, code = "invalid_model" } end
	local slug = slugify(model)
	if slug == "" then return { success = false, code = "invalid_slug" } end
	local force = (req and req.force == true)

	-- Hold non-blocking discovery lock across external curl ONLY so save/override never block behind network I/O
	return with_named_lock(DISC_LOCK_FILE, true, function()
		local neg_hit = with_lock(false, function()
			local neg = load_neg_map()
			if not force and neg[slug] then return true end
			return false
		end)
		if type(neg_hit) == "table" then return neg_hit end
		if neg_hit == true then
			return { success = true, slug = slug, cached_miss = true, candidates = {} }
		end
		local html, ferr = fetch_bing_html(model .. " router white background")
		if not html or #html == 0 then
			return { success = false, slug = slug, code = ferr or "fetch_failed", candidates = {} }
		end

		local tokens = extract_model_tokens(model)
		local seen = {}
		local cands = {}
		local parsed_items = 0

		local function process_raw_meta(raw_m)
			local dec_m = html_unescape(raw_m)
			local obj = cjson.decode(dec_m)
			if type(obj) ~= "table" then return end
			parsed_items = parsed_items + 1
			if #cands >= 6 then return end
			local turl = tostring(obj.turl or "")
			local base_turl = turl:match("^(https://tse?[1-4]%.mm%.bing%.net/th%?id=OIP%.[A-Za-z0-9_%-]+)") or ""
			local title = tostring(obj.t or obj.pt or "")
			local murl = tostring(obj.murl or "")
			if base_turl ~= "" and not seen[base_turl] and is_allowed_bing_thumb(base_turl) and not is_banned_domain(murl .. " " .. title) then
				local hay = (title .. " " .. murl):lower()
				local token_ok = (#tokens == 0)
				local digit_hit = false
				local any_digit_tok = false
				for _, tk in ipairs(tokens) do
					if tk.has_digit then
						any_digit_tok = true
						if hay:find(tk.val, 1, true) then digit_hit = true; token_ok = true end
					elseif hay:find(tk.val, 1, true) then
						token_ok = true
					end
				end
				if any_digit_tok and not digit_hit then token_ok = false end
				if token_ok then
					seen[base_turl] = true
					cands[#cands + 1] = { url = base_turl, title = title:sub(1, 80) }
				end
			end
		end

		for raw_m in html:gmatch('m="(%b{})"') do process_raw_meta(raw_m) end
		for raw_m in html:gmatch("m='(%b{})'") do process_raw_meta(raw_m) end

		if parsed_items == 0 then
			return { success = false, slug = slug, code = "parser_empty", candidates = {} }
		end
		if #cands == 0 then
			with_lock(false, function()
				local neg = load_neg_map()
				neg[slug] = os.time()
				save_neg_map(neg)
			end)
		end
		return { success = true, slug = slug, model = model, candidates = cands }
	end)
end

local function handle_save(req)
	local slug = slugify(req and req.slug or "")
	if slug == "" then return { success = false, code = "bad_slug" } end
	local model = sanitize_model(req and req.model or slug)
	if model == "" then model = slug end

	return with_lock(false, function()
		if req and req.negative == true then
			local neg = load_neg_map()
			neg[slug] = os.time()
			save_neg_map(neg)
			return { success = true, slug = slug, negative_cached = true }
		end

		local data_url = req and req.dataUrl
		if type(data_url) ~= "string" or #data_url > MAX_DATAURL_LEN then
			return { success = false, code = "invalid_dataurl_size" }
		end
		local mime, b64 = data_url:match("^data:image/(webp);base64,([A-Za-z0-9+/=]+)$")
		if not mime then
			mime, b64 = data_url:match("^data:image/(png);base64,([A-Za-z0-9+/=]+)$")
		end
		if not mime or not b64 then
			return { success = false, code = "unsupported_image_format" }
		end

		local bin = base64_decode(b64)
		if not bin or #bin < 64 or #bin > MAX_RAW_BYTES then
			return { success = false, code = "invalid_image_bytes" }
		end

		local meta, verr
		if mime == "png" then
			meta, verr = validate_png(bin)
		else
			meta, verr = validate_webp(bin)
		end
		if not meta then
			return { success = false, code = verr or "invalid_container" }
		end

		local ok_dir, derr = validate_dir(CACHE_DIR, true)
		if not ok_dir then
			return { success = false, code = derr or "cache_dir_unsafe" }
		end
		local target = CACHE_DIR .. "/" .. slug .. ".json"
		if is_symlink(target) then
			return { success = false, code = "target_symlink" }
		end

		local new_obj = {
			slug = slug,
			model = model,
			w = meta.w,
			h = meta.h,
			format = meta.format,
			updated_at = os.time(),
			dataUrl = data_url
		}
		local new_json = cjson.encode(new_obj)
		if not new_json then return { success = false, code = "encode_failed" } end
		new_json = new_json .. "\n"

		if is_regular_file(target) then
			local cur_raw = read_file_bounded(target, MAX_DATAURL_LEN + 1024)
			local cur_obj = cur_raw and cjson.decode(cur_raw) or nil
			if type(cur_obj) == "table" and cur_obj.dataUrl == data_url then
				return { success = true, slug = slug, unchanged = true, w = meta.w, h = meta.h }
			end
		end

		local free_kb = get_free_kb()
		if free_kb < MIN_FREE_KB then
			return { success = false, code = "low_flash_space", free_kb = free_kb }
		end

		local entries, total_bytes = list_cache_entries()
		local kept = {}
		local replacing_self = false
		for _, e in ipairs(entries) do
			if e.slug == slug then
				total_bytes = total_bytes - e.size
				replacing_self = true
			else
				kept[#kept + 1] = e
			end
		end
		table.sort(kept, function(a, b)
			if a.valid ~= b.valid then return not a.valid end -- evict corrupt files first
			return a.updated_at < b.updated_at
		end)
		local remaining_count = #kept
		local idx = 1
		while (remaining_count >= MAX_FILES or (total_bytes + #new_json) > MAX_JSON_QUOTA) and idx <= #kept do
			local victim = kept[idx]
			if not is_symlink(victim.path) then
				local rm_ok = os.remove(victim.path)
				if rm_ok then
					total_bytes = total_bytes - victim.size
					remaining_count = remaining_count - 1
				end
			end
			idx = idx + 1
		end
		local final_count = remaining_count + 1
		if final_count > MAX_FILES or (total_bytes + #new_json) > MAX_JSON_QUOTA then
			return { success = false, code = "quota_exceeded" }
		end

		local ok_w, werr = atomic_write_file(target, new_json, "644")
		if not ok_w then return { success = false, code = werr or "write_failed" } end

		local neg = load_neg_map()
		if neg[slug] then
			neg[slug] = nil
			save_neg_map(neg)
		end
		return { success = true, slug = slug, model = model, w = meta.w, h = meta.h, bytes = #new_json }
	end)
end

local function handle_delete(req)
	local slug = slugify(req and req.slug or "")
	if slug == "" then return { success = false, code = "bad_slug" } end
	return with_lock(false, function()
		local ok_dir, derr = validate_dir(CACHE_DIR, false)
		if not ok_dir then
			if derr == "dir_missing" then return { success = true, slug = slug } end
			return { success = false, code = derr or "cache_dir_unsafe" }
		end
		local target = CACHE_DIR .. "/" .. slug .. ".json"
		if is_symlink(target) then return { success = false, code = "target_symlink" } end
		if is_regular_file(target) then os.remove(target) end
		local neg = load_neg_map()
		if neg[slug] then
			neg[slug] = nil
			save_neg_map(neg)
		end
		return { success = true, slug = slug }
	end)
end

local function handle_set_override(req)
	local key = tostring(req and req.key or "")
	local ttype = tostring(req and req.target_type or "")
	local tid = tostring(req and req.target_id or "")
	if not valid_override_key(key) then
		return { success = false, code = "bad_override_key" }
	end
	if ttype ~= "reset" and ttype ~= "catalog" and ttype ~= "custom" then
		return { success = false, code = "bad_target_type" }
	end
	if ttype ~= "reset" and not valid_slug(tid) then
		return { success = false, code = "bad_target_id" }
	end

	return with_lock(false, function()
		local ovr_dir = OVERRIDES_FILE:match("^(.*)/[^/]+$") or "/etc/doanduy"
		local ok_dir, derr = validate_dir(ovr_dir, true)
		if not ok_dir then return { success = false, code = derr or "override_dir_unsafe" } end
		if is_symlink(OVERRIDES_FILE) then return { success = false, code = "target_symlink" } end

		local ovr = load_overrides_map()
		if ttype == "reset" then
			if ovr[key] == nil then
				return { success = true, key = key, unchanged = true, overrides = ovr }
			end
			ovr[key] = nil
		else
			if ttype == "catalog" then
				if not catalog_has_id(tid) then
					return { success = false, code = "unknown_catalog_id" }
				end
			elseif ttype == "custom" then
				local ok_cd = validate_dir(CACHE_DIR, false)
				if not ok_cd or not is_regular_file(CACHE_DIR .. "/" .. tid .. ".json") then
					return { success = false, code = "missing_custom_icon" }
				end
			end
			local cur = ovr[key]
			if cur and cur.type == ttype and cur.id == tid then
				return { success = true, key = key, unchanged = true, overrides = ovr }
			end
			ovr[key] = { type = ttype, id = tid, updated_at = os.time() }
		end

		local free_kb = get_free_kb()
		if free_kb < MIN_FREE_KB then
			return { success = false, code = "low_flash_space", free_kb = free_kb }
		end

		-- Enforce MAX_OVERRIDES (evict oldest)
		local keys = {}
		for k, v in pairs(ovr) do keys[#keys + 1] = { k = k, ts = v.updated_at or 0 } end
		table.sort(keys, function(a, b) return a.ts < b.ts end)
		local idx = 1
		while #keys - idx + 1 > MAX_OVERRIDES and idx <= #keys do
			ovr[keys[idx].k] = nil
			idx = idx + 1
		end
		local encoded = cjson.encode(ovr)
		if not encoded or #encoded > MAX_OVERRIDES_BYTES then
			return { success = false, code = "override_quota_exceeded" }
		end
		local ok_w, werr = atomic_write_file(OVERRIDES_FILE, encoded .. "\n", "644")
		if not ok_w then return { success = false, code = werr or "write_failed" } end
		return { success = true, key = key, target_type = ttype, target_id = tid, overrides = ovr }
	end)
end

local method = arg and arg[1] or ""
local raw_in = io.stdin:read(65536) or "{}"
local req = cjson.decode(raw_in)
if type(req) ~= "table" then req = {} end

if method == "getRouterIcons" then
	out_json(handle_get(req))
elseif method == "discoverRouterIcon" then
	out_json(handle_discover(req))
elseif method == "saveRouterIcon" then
	out_json(handle_save(req))
elseif method == "deleteRouterIcon" then
	out_json(handle_delete(req))
elseif method == "setRouterIconOverride" then
	out_json(handle_set_override(req))
else
	out_json({ success = false, code = "unknown_method" })
end
-- [/VERIFIED-GOLDEN]
