-- SPDX-License-Identifier: GPL-3.0-or-later
-- Exact 256-bit (16 x uint16 word) Hex Band Mask Engine (Lua 5.1 safe, zero 53-bit float truncation).
-- Handles LTE/NR/WCDMA band masks up to Band 256 using nibble/word strings only.

local M = {}

local WORDS = 16 -- 16 * 16 = 256 bits

local function new_words()
	local w = {}
	for i = 1, WORDS do w[i] = 0 end
	return w
end

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Parse comma/colon/space-separated band numbers into exact lowercase hex string (no 0x prefix).
-- offset_base: 1 for LTE/NR (Band 1 -> bit 0), 0 if band index is already 0-based.
-- min_hex_len: optional minimum hex width (e.g. 16 for 64-bit, 32 for 128-bit).
function M.bands_to_hex(spec, offset_base, min_hex_len)
	offset_base = (offset_base == nil) and 1 or tonumber(offset_base) or 1
	min_hex_len = tonumber(min_hex_len) or 0
	local words = new_words()
	local any = false
	for tok in tostring(spec or ""):gmatch("%d+") do
		local b = tonumber(tok)
		if b and b >= offset_base then
			local bit_idx = b - offset_base
			if bit_idx >= 0 and bit_idx < (WORDS * 16) then
				local wi = math.floor(bit_idx / 16) + 1
				local bi = bit_idx % 16
				local mask = 2 ^ bi
				-- Safe: each word is strictly 16 bits (0..65535)
				if math.floor(words[wi] / mask) % 2 == 0 then
					words[wi] = words[wi] + mask
				end
				any = true
			end
		end
	end
	if not any then
		if min_hex_len > 0 then return string.rep("0", min_hex_len) end
		return "0"
	end
	local top = WORDS
	while top > 1 and words[top] == 0 do
		top = top - 1
	end
	local parts = {}
	for i = top, 1, -1 do
		if i == top then
			parts[#parts + 1] = string.format("%x", words[i])
		else
			parts[#parts + 1] = string.format("%04x", words[i])
		end
	end
	local out = table.concat(parts)
	if #out < min_hex_len then
		out = string.rep("0", min_hex_len - #out) .. out
	end
	return out
end

-- Exact inverse: hex string (optional 0x prefix) -> sorted CSV of band numbers.
function M.hex_to_bands(hex_str, offset_base)
	offset_base = (offset_base == nil) and 1 or tonumber(offset_base) or 1
	local h = trim(hex_str):lower()
	h = h:gsub("^0x", "")
	if h == "" or not h:match("^[0-9a-f]+$") then return "" end
	local len = #h
	local bands = {}
	-- Walk nibble-by-nibble from least-significant hex digit to most-significant (zero integer overflow).
	for i = 0, len - 1 do
		local ch = h:sub(len - i, len - i)
		local nib = tonumber(ch, 16)
		if nib and nib > 0 then
			for b = 0, 3 do
				if math.floor(nib / (2 ^ b)) % 2 == 1 then
					bands[#bands + 1] = tostring((i * 4) + b + offset_base)
				end
			end
		end
	end
	return table.concat(bands, ",")
end

-- Compare two hex masks for exact semantic equality (ignoring 0x prefix, case, leading zeros).
function M.hex_equal(a, b)
	local function norm(s)
		s = trim(s):lower():gsub("^0x", ""):gsub("^0+", "")
		if s == "" then return "0" end
		return s
	end
	return norm(a) == norm(b)
end

-- Split a band CSV into Quectel/Telit 64-bit lo/hi hex words (lo = B1..B64, hi = B65..B128).
function M.bands_to_lohi64(spec)
	local lo, hi = {}, {}
	for tok in tostring(spec or ""):gmatch("%d+") do
		local b = tonumber(tok)
		if b and b >= 1 and b <= 64 then
			lo[#lo + 1] = tostring(b)
		elseif b and b >= 65 and b <= 128 then
			hi[#hi + 1] = tostring(b - 64)
		end
	end
	return M.bands_to_hex(table.concat(lo, ","), 1, 0), M.bands_to_hex(table.concat(hi, ","), 1, 0)
end

-- Split bands 1..64 into OpenLuat AT*BAND 32-bit decimal pair: high32 (33..64), low32 (1..32).
-- Output order is high32,low32. Regression vector: "1,3,34,41" -> "258,5".
function M.bands_to_lohi32(spec)
	local lo, hi = 0, 0
	local seen_lo, seen_hi = {}, {}
	for tok in tostring(spec or ""):gmatch("%d+") do
		local b = tonumber(tok)
		if b and b >= 1 and b <= 32 and not seen_lo[b] then
			seen_lo[b] = true
			lo = lo + (2 ^ (b - 1))
		elseif b and b >= 33 and b <= 64 and not seen_hi[b] then
			seen_hi[b] = true
			hi = hi + (2 ^ (b - 33))
		end
	end
	return string.format("%.0f", hi), string.format("%.0f", lo)
end

function M.lohi32_to_bands(hi_s, lo_s)
	local hi = tonumber(hi_s)
	local lo = tonumber(lo_s)
	if not hi or not lo or hi < 0 or lo < 0 or hi > 4294967295 or lo > 4294967295 then
		return nil
	end
	if hi ~= math.floor(hi) or lo ~= math.floor(lo) then
		return nil
	end
	local out = {}
	for i = 0, 31 do
		local bit = 2 ^ i
		if math.floor(lo / bit) % 2 == 1 then out[#out + 1] = tostring(i + 1) end
	end
	for i = 0, 31 do
		local bit = 2 ^ i
		if math.floor(hi / bit) % 2 == 1 then out[#out + 1] = tostring(i + 33) end
	end
	return table.concat(out, ",")
end

function M.selftest()
	local cases = {
		{ "1", "1" },
		{ "32", "80000000" },
		{ "33", "100000000" },
		{ "53", "10000000000000" },
		{ "64", "8000000000000000" },
		{ "65", "10000000000000000" },
		{ "71", "400000000000000000" },
		{ "128", "80000000000000000000000000000000" },
		{ "1,3,7,8,28,32,33,40,41,53,64,65,71,78,128", nil },
	}
	for _, c in ipairs(cases) do
		local hx = M.bands_to_hex(c[1], 1, 0)
		if c[2] and not M.hex_equal(hx, c[2]) then
			io.stderr:write(string.format("FAIL encode %s: want=%s got=%s\n", c[1], c[2], hx))
			return false
		end
		local back = M.hex_to_bands(hx, 1)
		if back ~= c[1] then
			io.stderr:write(string.format("FAIL roundtrip %s: hex=%s got=%s\n", c[1], hx, back))
			return false
		end
	end
	local lo, hi = M.bands_to_lohi64("1,32,64,65,71,128")
	if not M.hex_equal(lo, "8000000080000001") or not M.hex_equal(hi, "8000000000000041") then
		io.stderr:write(string.format("FAIL lohi64: lo=%s hi=%s\n", lo, hi))
		return false
	end
	local hi32, lo32 = M.bands_to_lohi32("1,3,34,41")
	if hi32 ~= "258" or lo32 ~= "5" then
		io.stderr:write(string.format("FAIL lohi32: got %s,%s want 258,5\n", tostring(hi32), tostring(lo32)))
		return false
	end
	if M.lohi32_to_bands("258", "5") ~= "1,3,34,41" then
		io.stderr:write("FAIL from-lohi32\n")
		return false
	end
	if not M.hex_equal("0x00008000000000000000", "8000000000000000") then
		io.stderr:write("FAIL hex_equal\n")
		return false
	end
	return true
end

if arg and arg[0] and arg[0]:find("band_mask", 1, true) then
	local cmd = arg[1]
	if cmd == "--selftest" then
		if M.selftest() then
			print("BAND_MASK SELFTEST OK (9 cases + lohi64 + lohi32)")
			os.exit(0)
		end
		os.exit(1)
	elseif cmd == "--encode" then
		print(M.bands_to_hex(arg[2] or "", tonumber(arg[3]) or 1, tonumber(arg[4]) or 0))
	elseif cmd == "--decode" then
		print(M.hex_to_bands(arg[2] or "", tonumber(arg[3]) or 1))
	elseif cmd == "--lohi64" then
		local lo, hi = M.bands_to_lohi64(arg[2] or "")
		print(lo .. "|" .. hi)
	elseif cmd == "--lohi32" then
		local hi, lo = M.bands_to_lohi32(arg[2] or "")
		print(hi .. "," .. lo)
	elseif cmd == "--from-lohi32" then
		local c = M.lohi32_to_bands(arg[2] or "", arg[3] or "")
		if not c then os.exit(1) end
		print(c)
	elseif cmd == "--equal" then
		os.exit(M.hex_equal(arg[2] or "", arg[3] or "") and 0 or 1)
	else
		io.stderr:write("Usage: band_mask.lua [--selftest|--encode <csv> [base] [width]|--decode <hex> [base]|--lohi64 <csv>|--lohi32 <csv>|--from-lohi32 <hi> <lo>|--equal <a> <b>]\n")
		os.exit(2)
	end
end

return M
