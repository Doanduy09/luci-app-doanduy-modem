-- SPDX-License-Identifier: GPL-3.0-or-later
-- Pure-Lua Sierra Wireless !OPENLOCK keygen (Lua 5.1 / OpenWrt compatible).
-- Algorithm ported from B.Kerler's sierrakeygen (c) 2019-2023 under GPLv3.

local M = {}

local ok_nixio, nixio_bit = pcall(require, "nixio.bit")
local band, bxor
if ok_nixio and nixio_bit and nixio_bit.band and nixio_bit.bxor then
	band = nixio_bit.band
	bxor = nixio_bit.bxor
else
	function band(a, b)
		if b == 255 then return a % 256 end
		local res, bitval = 0, 1
		a, b = math.floor(a), math.floor(b)
		while a > 0 and b > 0 do
			if (a % 2 == 1) and (b % 2 == 1) then res = res + bitval end
			a = math.floor(a / 2)
			b = math.floor(b / 2)
			bitval = bitval * 2
		end
		return res
	end
	function bxor(a, b)
		local res, bitval = 0, 1
		a, b = a % 256, b % 256
		while a > 0 or b > 0 do
			if (a % 2) ~= (b % 2) then res = res + bitval end
			a = math.floor(a / 2)
			b = math.floor(b / 2)
			bitval = bitval * 2
		end
		return res
	end
end

-- Indexed 0..28 matching B.Kerler's keytable (16 bytes per entry)
local KEYTABLE = {
	[0]  = {0xF0,0x14,0x55,0x0D,0x5E,0xDA,0x92,0xB3,0xA7,0x6C,0xCE,0x84,0x90,0xBC,0x7F,0xED},
	[2]  = {0x39,0xC6,0x7B,0x04,0xCA,0x50,0x82,0x1F,0x19,0x63,0x36,0xDE,0x81,0x49,0xF0,0xD7},
	[3]  = {0xDE,0xA5,0xAD,0x2E,0xBE,0xE1,0xC9,0xEF,0xCA,0xF9,0xFE,0x1F,0x17,0xFE,0xED,0x3B},
	[5]  = {0x3B,0x18,0x99,0x6B,0x57,0x24,0x0A,0xD8,0x94,0x6F,0x8E,0xD9,0x90,0xBC,0x67,0x56},
	[7]  = {0x4F,0x4D,0x41,0x52,0x20,0x44,0x49,0x44,0x20,0x54,0x48,0x49,0x53,0x2E,0x2E,0x2E},
	[8]  = {0x8F,0xA5,0x85,0x05,0x5E,0xCF,0x44,0xA0,0x98,0x8B,0x09,0xE8,0xBB,0xC6,0xF7,0x65},
	[9]  = {0x4D,0x42,0xD8,0xC1,0x25,0x44,0xD8,0xA0,0x1D,0x80,0xC4,0x52,0x8E,0xEC,0x8B,0xE3},
	[11] = {0x8A,0x56,0x03,0xF0,0xBB,0x9C,0x13,0xD2,0x4E,0xB2,0x45,0xAD,0xC4,0x0A,0xE7,0x52},
	[17] = {0xC5,0x50,0x40,0xDA,0x23,0xE8,0xF4,0x4C,0x29,0xE9,0x07,0xDE,0x24,0xE5,0x2C,0x1D},
	[20] = {0x12,0xF0,0x79,0x6B,0x19,0xC7,0xF4,0xEC,0x50,0xF3,0x8C,0x40,0x02,0xC9,0x43,0xC8},
	[22] = {0xF8,0x1A,0x3A,0xCC,0xAA,0x2B,0xA5,0xE8,0x8B,0x53,0x5A,0x55,0xB9,0x65,0x57,0x98},
	[24] = {0xC7,0xE6,0x39,0xFE,0x0A,0xC7,0xCA,0x4D,0x49,0x8F,0xD8,0x55,0xEB,0x1A,0xCD,0x8A},
	[25] = {0xF2,0x4A,0x9A,0x2C,0xDA,0x3D,0xA5,0xE2,0x6B,0x56,0x9A,0x45,0x29,0x25,0x77,0x9A},
	[28] = {0xEE,0xB8,0x48,0x7E,0xB1,0xA2,0xA9,0x18,0x8E,0x7B,0x44,0xCE,0xE6,0x24,0xCB,0xF7},
}

local PRODTABLE = {
	MDM8200    = { lock = 0,  init = {1,3,5,7,0}, algo = {2,4,1,3,0,3,4,0} },
	MDM9200    = { lock = 0,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9200_V1 = { lock = 2,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9200_V2 = { lock = 3,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9200_V3 = { lock = 8,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x15    = { lock = 0,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x15A   = { lock = 24, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x06    = { lock = 20, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x07    = { lock = 9,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x30    = { lock = 5,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x30_V1 = { lock = 17, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x40    = { lock = 11, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	MDM9x50    = { lock = 7,  init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	SDX55      = { lock = 22, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	SDX65      = { lock = 25, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
	SDX75      = { lock = 28, init = {7,3,0,1,5}, algo = {4,2,1,0,3,2,0,0} },
}

local function pre_init(tbl, counter, key, keylen, cl, mcount)
	if counter == 0 then return counter, cl, mcount end
	local tmp2, i, tmp3 = 0, 1, 0
	while i < counter do i = 2 * i + 1 end
	while true do
		local tmp = mcount
		mcount = tmp + 1
		cl = (key[tmp % 256] + tbl[cl % 256]) % 256
		if mcount >= keylen then
			mcount = 0
			cl = ((cl % 256) + keylen) % 256
		end
		tmp2 = tmp2 + 1
		tmp3 = band(cl % 256, i) % 256
		if tmp2 >= 0xB then tmp3 = counter % tmp3 end
		if tmp3 <= counter then break end
	end
	return tmp3 % 256, cl, mcount
end

local function sierra_algo(tbl, rtbl, chal, p)
	local a, b, c, d, e, ret, ret2, flag = p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8]
	local v6 = rtbl[e]
	local v0 = (v6 + 1) % 256
	rtbl[e] = v0
	rtbl[c] = (tbl[(v6 + flag) % 256] + rtbl[c]) % 256
	local v4 = rtbl[c] % 256
	local v2 = rtbl[b] % 256
	local v1 = tbl[v2]
	tbl[v2] = tbl[v4]
	local v5 = rtbl[d] % 256
	tbl[v4] = tbl[v5]
	tbl[v5] = tbl[v0]
	tbl[v0] = v1 % 256
	local u = tbl[tbl[(tbl[(rtbl[a] + tbl[v1]) % 256] + tbl[v5] + tbl[v2]) % 256] % 256]
	local v = tbl[(tbl[v4] + v1) % 256]
	rtbl[ret] = bxor(bxor(u, v), chal)
	rtbl[a] = (tbl[v1] + rtbl[a]) % 256
	rtbl[ret2] = chal % 256
	return rtbl[ret] % 256
end

function M.keygen(gen, challenge_hex)
	local spec = PRODTABLE[gen]
	if not spec or type(challenge_hex) ~= "string" or not challenge_hex:match("^%x+$") or (#challenge_hex % 2) ~= 0 then
		return nil
	end
	local key_bytes = KEYTABLE[spec.lock]
	local key = {}
	for k = 0, #key_bytes - 1 do key[k] = key_bytes[k + 1] end
	local keylen = #key_bytes

	local chal = {}
	for i = 1, #challenge_hex, 2 do
		chal[#chal + 1] = tonumber(challenge_hex:sub(i, i + 1), 16)
	end
	if #chal < 8 then
		local padded = {}
		for _ = 1, 8 - #chal do padded[#padded + 1] = 0 end
		for i = 1, #chal do padded[#padded + 1] = chal[i] end
		chal = padded
	end

	local tbl = {}
	for i = 0, 255 do tbl[i] = i end
	local mcount, cl, t = 0, 0, 0
	for i = 255, 0, -1 do
		t, cl, mcount = pre_init(tbl, i, key, keylen, cl, mcount)
		tbl[i], tbl[t] = tbl[t], tbl[i]
	end
	local rtbl = {}
	for idx = 0, 4 do
		local iv = spec.init[idx + 1]
		rtbl[idx] = (iv ~= 0) and tbl[iv] or tbl[cl % 256]
	end

	local out = {}
	for i = 1, #chal do
		out[i] = string.format("%02X", sierra_algo(tbl, rtbl, chal[i], spec.algo))
	end
	return table.concat(out)
end

function M.detect_generation(hint)
	if not hint or hint == "" then return nil end
	local u = hint:upper()
	if PRODTABLE[hint] then return hint end
	if u:find("9X07", 1, true) or u:find("WP76", 1, true) then return "MDM9x07" end
	if u:find("9X06", 1, true) or u:find("WP77", 1, true) then return "MDM9x06" end
	if u:find("9X25", 1, true) then return "MDM9200" end
	if u:find("9X15A", 1, true) or u:find("AC779S", 1, true) then return "MDM9x15A" end
	if u:find("NTG9X15C", 1, true) or u:find("AC770S", 1, true) then return "MDM9200" end
	if u:find("9X15", 1, true) or u:find("EM7355", 1, true) or u:find("MC7354", 1, true)
		or u:find("EM7305", 1, true) or u:find("MC7305", 1, true) or u:find("MC7304", 1, true)
		or u:find("DW5808", 1, true) or u:find("DW5809", 1, true) then
		return "MDM9x15"
	end
	if u:find("NTG9X35C", 1, true) or u:find("AC790", 1, true) or u:find("AC791", 1, true) then
		return "MDM9x30_V1"
	end
	if u:find("9X30", 1, true) or u:find("EM7455", 1, true) or u:find("MC7455", 1, true)
		or u:find("EM7430", 1, true) or u:find("MC7430", 1, true) or u:find("DW5811", 1, true) then
		return "MDM9x30"
	end
	if u:find("9X40C", 1, true) then return "SDX55" end
	if u:find("9X40", 1, true) or u:find("NTG9X50", 1, true) or u:find("MR1100", 1, true)
		or u:find("AC815S", 1, true) then
		return "MDM9x40"
	end
	if u:find("9X50", 1, true) or u:find("EM7565", 1, true) or u:find("EM7511", 1, true)
		or u:find("EM7411", 1, true) or u:find("DW5820", 1, true) then
		return "MDM9x50"
	end
	if u:find("X75", 1, true) or u:find("MR7400", 1, true) then return "SDX75" end
	if u:find("X65", 1, true) or u:find("EM929", 1, true) or u:find("MR65", 1, true) then return "SDX65" end
	if u:find("X55", 1, true) or u:find("EM919", 1, true) or u:find("MR5100", 1, true) or u:find("MR5200", 1, true) then
		return "SDX55"
	end
	if u:find("9200", 1, true) or u:find("MC77", 1, true) or u:find("EM7700", 1, true) then return "MDM9200" end
	if u:find("8200", 1, true) or u:find("MC87", 1, true) then return "MDM8200" end
	return nil
end

function M.selftest()
	local vectors = {
		{ "MDM9x15",    "8101A18AB3C3E66A", "D1E128FCA8A963ED" },
		{ "MDM9x40",    "BE96CBBEE0829BCA", "1033773720F6EE66" },
		{ "MDM9x30",    "BE96CBBEE0829BCA", "1E02CE6A98B7DD2A" },
		{ "MDM9x50",    "BE96CBBEE0829BCA", "32AB617DB4B1C205" },
		{ "MDM9x06",    "BE96CBBEE0829BCA", "28D718CCD669DEDE" },
		{ "MDM9x07",    "BE96CBBEE0829BCA", "F5A4C9A0D402E34E" },
		{ "MDM8200",    "BE96CBBEE0829BCA", "EE702212D9C12FAB" },
		{ "MDM9200_V1", "BE96CBBEE0829BCA", "A9A4E76E2653F753" },
		{ "MDM9200_V2", "BE96CBBEE0829BCA", "8B0FAB4B6F81B080" },
		{ "MDM9200_V3", "BE96CBBEE0829BCA", "4A69AD8A69F390E0" },
		{ "MDM9x30_V1", "BE96CBBEE0829BCA", "6A5E4C9CBCBDA7DC" },
		{ "MDM9200",    "BE96CBBEE0829BCA", "EEDBF8BFF8DAE346" },
		{ "MDM9200",    "6A1F1CEA298A14B0", "3A9EA70D86FEE58C" },
		{ "SDX55",      "20E253156762DACE", "03940D7067145323" },
		{ "MDM9x15A",   "2387885E7D290FEE", "DC3E51897BAA9C1E" },
		{ "SDX65",      "4B1FEF9FD43C6DAA", "1253C1B1E447B697" },
	}
	for _, v in ipairs(vectors) do
		local got = M.keygen(v[1], v[2])
		if got ~= v[3] then
			io.stderr:write(string.format("FAIL %s: expected %s got %s\n", v[1], v[3], tostring(got)))
			return false
		end
	end
	return true
end

if arg and arg[0] and arg[0]:find("sierra_openlock", 1, true) then
	if arg[1] == "--selftest" then
		if M.selftest() then
			print("SELFTEST OK (16 vectors)")
			os.exit(0)
		end
		os.exit(1)
	end
	local chal = arg[1]
	local hint = arg[2]
	if hint == "-" then hint = io.read("*a") or "" end
	local gen = M.detect_generation(hint)
	if not chal or not gen then os.exit(2) end
	local resp = M.keygen(gen, chal)
	if not resp then os.exit(3) end
	print(resp)
end

return M
