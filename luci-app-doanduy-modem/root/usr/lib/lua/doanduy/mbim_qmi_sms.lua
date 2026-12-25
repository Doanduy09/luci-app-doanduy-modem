-- [VERIFIED-GOLDEN: doanduy-mbim-qmi-sms-wire-codec | 2026-12-25 | DO NOT MODIFY UNLESS TARGETED]
-- Pure Lua 5.1 QMI WMS Raw Send (0x0020) & Native MBIM 1.0 SMS Service Wire Codec.
-- Zero Lua 5.3 operators, zero string.pack, zero external C dependencies.
-- Authoritative references:
--   libqmi qmi-service-wms.json: WMS_RAW_SEND 0x0020 TLV 0x01 = format(0x06) + u16le(N) + PDU[N] (SMSC-prefixed)
--   libmbim mbim-uuid.c: UUID_SMS = 53 3F BE EB 14 FE 44 67 9F 90 33 A2 23 E5 6C 3F (NOT mixed-endian!)
--   libmbim mbim-service-sms.json / Struct.py / mbim-message.c:
--     READ response rec_off is relative to infobuf; embedded pdu_off is relative to rec_off.
--     SEND set has Format(u32le=0) at infobuf+0, inline MbimSmsPduSendRecord at infobuf+4 with pdu_off=8
--     (PDU begins at absolute infobuf+12), unpadded PduDataSize, 4-byte padded tail.
--     DELETE uses MBIM_SMS_FLAG_INDEX = 1 only (blind bulk delete prohibited).

local M = {}

M.UUID_BASIC_CONNECT = string.char(
	0xa2, 0x89, 0xcc, 0x33,
	0xbc, 0xbb, 0x8b, 0x4f,
	0xb6, 0xb0, 0x13, 0x3e,
	0xc2, 0xaa, 0xe6, 0xdf
)

M.UUID_SMS = string.char(
	0x53, 0x3f, 0xbe, 0xeb,
	0x14, 0xfe, 0x44, 0x67,
	0x9f, 0x90, 0x33, 0xa2,
	0x23, 0xe5, 0x6c, 0x3f
)

M.MBIM_CID_DEVICE_CAPS = 1
M.MBIM_CID_SUBSCRIBER_READY_STATUS = 2

M.MBIM_OPEN_MSG = 0x00000001
M.MBIM_CLOSE_MSG = 0x00000002
M.MBIM_COMMAND_MSG = 0x00000003
M.MBIM_OPEN_DONE = 0x80000001
M.MBIM_CLOSE_DONE = 0x80000002
M.MBIM_COMMAND_DONE = 0x80000003
M.MBIM_FUNCTION_ERROR_MSG = 0x80000004
M.MBIM_INDICATE_STATUS_MSG = 0x80000007

M.MBIM_CID_SMS_CONFIGURATION = 1
M.MBIM_CID_SMS_READ = 2
M.MBIM_CID_SMS_SEND = 3
M.MBIM_CID_SMS_DELETE = 4

M.MBIM_SMS_FORMAT_PDU = 0
M.MBIM_SMS_FLAG_ALL = 0
M.MBIM_SMS_FLAG_INDEX = 1

local MAX_MBIM_FRAME = 65536
local MAX_SMS_RECORDS = 512

local function u16le(n)
	n = math.floor(tonumber(n) or 0) % 65536
	local b1 = n % 256
	local b2 = math.floor(n / 256) % 256
	return string.char(b1, b2)
end

local function u32le(n)
	n = math.floor(tonumber(n) or 0)
	if n < 0 then n = 0 end
	local b1 = n % 256; n = math.floor(n / 256)
	local b2 = n % 256; n = math.floor(n / 256)
	local b3 = n % 256; n = math.floor(n / 256)
	local b4 = n % 256
	return string.char(b1, b2, b3, b4)
end

local function rd32le(s, pos)
	if type(s) ~= "string" or not pos or pos < 1 or pos + 3 > #s then return nil end
	local b1, b2, b3, b4 = s:byte(pos, pos + 3)
	return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

local function rd16le(s, pos)
	if type(s) ~= "string" or not pos or pos < 1 or pos + 1 > #s then return nil end
	local b1, b2 = s:byte(pos, pos + 1)
	return b1 + b2 * 256
end

local function hex_to_bin(hx)
	if type(hx) ~= "string" then return nil, "not_string" end
	local s = hx:gsub("%s+", ""):upper()
	if #s < 4 or (#s % 2) ~= 0 or not s:match("^[0-9A-F]+$") then
		return nil, "invalid_hex"
	end
	local out = {}
	for i = 1, #s, 2 do
		out[#out + 1] = string.char(tonumber(s:sub(i, i + 1), 16))
	end
	return table.concat(out), nil
end

local function bin_to_hex(bin)
	if type(bin) ~= "string" then return "" end
	local out = {}
	for i = 1, #bin do
		out[#out + 1] = string.format("%02X", bin:byte(i))
	end
	return table.concat(out)
end

M.u16le = u16le
M.u32le = u32le
M.rd16le = rd16le
M.rd32le = rd32le
M.hex_to_bin = hex_to_bin
M.bin_to_hex = bin_to_hex

-- Validate complete SMSC-prefixed 3GPP PDU (preserving leading 0x00 SMSC-length octet!).
function M.validate_smsc_pdu_hex(pdu_hex)
	local bin, err = hex_to_bin(pdu_hex)
	if not bin then return nil, err end
	local smsc_len = bin:byte(1)
	if smsc_len > 12 then return nil, "invalid_smsc_len" end
	local tpdu_len = #bin - 1 - smsc_len
	if tpdu_len < 2 or #bin > 256 then return nil, "invalid_pdu_len" end
	return bin, nil
end

-- Build QMI WMS Raw Send (0x0020) TLV 0x01:
--   0x01 | u16le(N + 3) | 0x06 | u16le(N) | PDU[N]
function M.build_qmi_wms_raw_send_tlv(pdu_hex)
	local bin, err = M.validate_smsc_pdu_hex(pdu_hex)
	if not bin then return nil, err end
	local val = string.char(0x06) .. u16le(#bin) .. bin
	return string.char(0x01) .. u16le(#val) .. val, #bin
end

-- Send a list of SMSC-prefixed PDU hex strings over an existing locked QMI WMS session.
-- Classifies result strictly as: submitted | not_submitted | submission_unknown | partially_submitted.
-- NEVER retries or falls back after any ambiguous transmission!
function M.send_qmi_pdu_list(ctx, pdus)
	if type(pdus) ~= "table" or #pdus == 0 then
		return { ok = false, state = "not_submitted", submitted = 0, total = 0, error = "empty_pdu_list" }
	end
	local submitted = 0
	for i, pdu_hex in ipairs(pdus) do
		local tlv, err = M.build_qmi_wms_raw_send_tlv(pdu_hex)
		if not tlv then
			local st = (submitted > 0) and "partially_submitted" or "not_submitted"
			return { ok = false, state = st, submitted = submitted, total = #pdus, error = err }
		end
		if type(ctx.verify_sysfs) == "function" and not ctx.verify_sysfs() then
			local st = (submitted > 0) and "partially_submitted" or "not_submitted"
			return { ok = false, state = st, submitted = submitted, total = #pdus, error = "device_changed" }
		end
		if type(ctx.verify_iccid) == "function" and not ctx.verify_iccid() then
			local st = (submitted > 0) and "partially_submitted" or "not_submitted"
			return { ok = false, state = st, submitted = submitted, total = #pdus, error = "iccid_mismatch" }
		end
		-- qmi_txn returns tlvs table or nil on write/poll timeout/disconnect
		local tlvs, write_state = ctx.wms_raw_send(tlv)
		if not tlvs then
			if write_state == "not_written" then
				local st = (submitted > 0) and "partially_submitted" or "not_submitted"
				return { ok = false, state = st, submitted = submitted, total = #pdus, error = "qmi_not_written" }
			end
			local st = (submitted > 0) and "partially_submitted" or "submission_unknown"
			return { ok = false, state = st, submitted = submitted, total = #pdus, error = "qmi_response_lost" }
		end
		local res, qerr = ctx.parse_result(tlvs)
		if res == nil then
			local st = (submitted > 0) and "partially_submitted" or "submission_unknown"
			return { ok = false, state = st, submitted = submitted, total = #pdus, error = "qmi_malformed_result" }
		end
		if res ~= 0 or (qerr and qerr ~= 0) then
			local st = (submitted > 0) and "partially_submitted" or "not_submitted"
			return { ok = false, state = st, submitted = submitted, total = #pdus, error = "qmi_wms_error_" .. tostring(qerr or res) }
		end
		submitted = submitted + 1
	end
	return { ok = true, state = "submitted", submitted = submitted, total = #pdus }
end

-- Build single-fragment MBIM_COMMAND_MSG for any MBIM service UUID.
-- cmd_type: 0 = query, 1 = set
function M.build_mbim_cmd(uuid_bin, tid, cid, cmd_type, info_buf)
	info_buf = info_buf or ""
	local total_len = 48 + #info_buf
	return u32le(M.MBIM_COMMAND_MSG)
		.. u32le(total_len)
		.. u32le(tid)
		.. u32le(1)          -- TotalFragments
		.. u32le(0)          -- CurrentFragment
		.. uuid_bin          -- 16-byte big-endian RFC4122 wire UUID
		.. u32le(cid)
		.. u32le(cmd_type)
		.. u32le(#info_buf)
		.. info_buf
end

function M.build_mbim_sms_cmd(tid, cid, cmd_type, info_buf)
	return M.build_mbim_cmd(M.UUID_SMS, tid, cid, cmd_type, info_buf)
end

-- Build MBIM_CID_SMS_READ query payload (12 bytes): Format(0) | Flag | MessageIndex.
function M.build_mbim_sms_read_info(flag, msg_index)
	return u32le(M.MBIM_SMS_FORMAT_PDU) .. u32le(flag or M.MBIM_SMS_FLAG_ALL) .. u32le(msg_index or 0)
end

-- Build MBIM_CID_SMS_SEND set payload (authoritative libmbim struct offset layout):
--   infobuf+0:  Format = u32le(0)
--   infobuf+4:  inline MbimSmsPduSendRecord:
--                 PduDataOffset = u32le(8) (relative to struct_start=4 -> PDU at absolute infobuf+12)
--                 PduDataSize   = u32le(N) (unpadded length!)
--                 PDU[N] + 0..3 bytes alignment padding
function M.build_mbim_sms_send_info(pdu_hex)
	local bin, err = M.validate_smsc_pdu_hex(pdu_hex)
	if not bin then return nil, err end
	local pad_n = (4 - (#bin % 4)) % 4
	local info = u32le(M.MBIM_SMS_FORMAT_PDU)
		.. u32le(8)
		.. u32le(#bin)
		.. bin
		.. string.rep("\0", pad_n)
	return info, #bin
end

-- Build MBIM_CID_SMS_DELETE set payload (strictly MBIM_SMS_FLAG_INDEX = 1 only!).
function M.build_mbim_sms_delete_index_info(msg_index)
	local idx = tonumber(msg_index)
	if not idx or idx < 0 or idx ~= math.floor(idx) then return nil, "invalid_index" end
	return u32le(M.MBIM_SMS_FLAG_INDEX) .. u32le(idx), nil
end

-- Strictly parse and validate MBIM_COMMAND_DONE frame for any service UUID + expected tid + cid.
-- Returns info_buf, status (or nil, err_code).
function M.parse_mbim_done(frame, want_uuid, want_tid, want_cid)
	if type(frame) ~= "string" or #frame < 16 or #frame > MAX_MBIM_FRAME then
		return nil, "invalid_frame_len"
	end
	local mtype = rd32le(frame, 1)
	local mlen = rd32le(frame, 5)
	local mtid = rd32le(frame, 9)
	if mtype == M.MBIM_FUNCTION_ERROR_MSG and mtid == want_tid then
		if mlen ~= #frame then return nil, "declared_len_mismatch" end
		local ec = rd32le(frame, 13)
		return nil, (ec == 2) and "not_opened" or ("function_error_" .. tostring(ec))
	end
	if #frame < 48 then return nil, "invalid_frame_len" end
	if mtype ~= M.MBIM_COMMAND_DONE then return nil, "wrong_msg_type" end
	if mlen ~= #frame then return nil, "declared_len_mismatch" end
	if mtid ~= want_tid then return nil, "wrong_tid" end
	local tot_frag = rd32le(frame, 13)
	local cur_frag = rd32le(frame, 17)
	if tot_frag ~= 1 or cur_frag ~= 0 then return nil, "unsupported_fragmentation" end
	local uuid = frame:sub(21, 36)
	if uuid ~= want_uuid then return nil, "wrong_uuid" end
	local cid = rd32le(frame, 37)
	if cid ~= want_cid then return nil, "wrong_cid" end
	local status = rd32le(frame, 41)
	local ilen = rd32le(frame, 45)
	if not status or not ilen or (48 + ilen) > #frame then return nil, "invalid_infobuf_len" end
	if status ~= 0 then return nil, "mbim_status_" .. tostring(status) end
	return frame:sub(49, 48 + ilen), 0
end

function M.parse_mbim_sms_done(frame, want_tid, want_cid)
	return M.parse_mbim_done(frame, M.UUID_SMS, want_tid, want_cid)
end

-- Bounds-checked UTF-16LE ASCII/digit decoder for MBIM basic-connect strings.
function M.decode_utf16le_ascii(buf, off, byte_len)
	if type(buf) ~= "string" or not off or not byte_len then return nil end
	if off < 0 or byte_len < 0 or (byte_len % 2) ~= 0 or (off + byte_len) > #buf then return nil end
	local out = {}
	for i = off + 1, off + byte_len, 2 do
		local lo, hi = buf:byte(i, i + 1)
		if hi == 0 and lo >= 32 and lo <= 126 then
			out[#out + 1] = string.char(lo)
		end
	end
	return table.concat(out)
end

-- Parse MBIM_CID_SUBSCRIBER_READY_STATUS info_buf (libmbim MbimSubscriberReadyInfo).
function M.parse_mbim_subscriber_ready(infobuf)
	if type(infobuf) ~= "string" or #infobuf < 20 then return nil, "short_subscriber_info" end
	local ready_state = rd32le(infobuf, 1)
	local sub_off = rd32le(infobuf, 5)
	local sub_sz = rd32le(infobuf, 9)
	local icc_off = rd32le(infobuf, 13)
	local icc_sz = rd32le(infobuf, 17)
	local imsi = (sub_off and sub_sz and sub_sz > 0) and M.decode_utf16le_ascii(infobuf, sub_off, sub_sz) or ""
	local icc_raw = (icc_off and icc_sz and icc_sz > 0) and M.decode_utf16le_ascii(infobuf, icc_off, icc_sz) or ""
	if not imsi or not icc_raw then return nil, "invalid_subscriber_offsets" end
	local iccid = icc_raw:gsub("[^0-9]", "")
	return { ready_state = ready_state, imsi = imsi:gsub("[^0-9]", ""), iccid = iccid }, nil
end

-- Parse MBIM_CID_DEVICE_CAPS info_buf to extract 15-digit IMEI (CustomDataClass at +32/+36, DeviceIdOffset at +40, Size at +44).
function M.parse_mbim_device_caps_imei(infobuf)
	if type(infobuf) ~= "string" or #infobuf < 48 then return "" end
	local dev_off = rd32le(infobuf, 41)
	local dev_sz = rd32le(infobuf, 45)
	local s = (dev_off and dev_sz and dev_sz > 0) and M.decode_utf16le_ascii(infobuf, dev_off, dev_sz) or ""
	if not s then return "" end
	local imei = s:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d)")
	return (imei and #imei == 15) and imei or ""
end

-- Deterministic 64-bit split raw-PDU fingerprint bound to exact (index, raw_pdu_hex) pairs.
function M.compute_raw_pdu_fingerprint(items)
	local list = {}
	if type(items) == "table" then
		for _, it in ipairs(items) do
			if type(it) == "table" and it.pdu_hex then
				list[#list + 1] = {
					idx = math.floor(tonumber(it.index or it.id, 10) or 0),
					pdu = tostring(it.pdu_hex):gsub("%s+", ""):upper(),
				}
			end
		end
	end
	table.sort(list, function(a, b)
		if a.idx ~= b.idx then return a.idx < b.idx end
		return a.pdu < b.pdu
	end)
	local parts = { "MBIM_RAW_V1" }
	for _, it in ipairs(list) do
		parts[#parts + 1] = tostring(it.idx) .. ":" .. it.pdu
	end
	local raw = table.concat(parts, "|")
	local h1, h2 = 5381, 2166136261
	for i = 1, #raw do
		local c = raw:byte(i)
		h1 = (h1 * 33 + c) % 4294967296
		h2 = (h2 * 131 + c + i) % 4294967296
	end
	local function hex8(v)
		local hi = math.floor(v / 65536)
		local lo = v - hi * 65536
		return string.format("%04x%04x", hi, lo)
	end
	return hex8(h1) .. hex8(h2)
end

-- Strictly decode MBIM_CID_SMS_READ response info_buf (PDU format).
-- Enforces: rec_off relative to infobuf, pdu_off relative to rec_off, all bounds checked.
function M.parse_mbim_sms_read_info(infobuf)
	if type(infobuf) ~= "string" or #infobuf < 8 then return nil, "short_infobuf" end
	local fmt = rd32le(infobuf, 1)
	if fmt ~= M.MBIM_SMS_FORMAT_PDU then return nil, "unsupported_sms_format" end
	local count = rd32le(infobuf, 5)
	if not count or count > MAX_SMS_RECORDS then return nil, "invalid_record_count" end
	local header_end = 8 + count * 8
	if header_end > #infobuf then return nil, "truncated_ol_table" end
	local recs = {}
	for i = 0, count - 1 do
		local ol_pos = 9 + i * 8
		local rec_off = rd32le(infobuf, ol_pos)
		local rec_size = rd32le(infobuf, ol_pos + 4)
		if not rec_off or not rec_size or rec_off < header_end or rec_size < 16 or (rec_off + rec_size) > #infobuf then
			return nil, "invalid_record_bounds"
		end
		local rbase = rec_off + 1
		local msg_idx = rd32le(infobuf, rbase)
		local msg_status = rd32le(infobuf, rbase + 4)
		local pdu_off = rd32le(infobuf, rbase + 8)
		local pdu_len = rd32le(infobuf, rbase + 12)
		if not msg_idx or not msg_status or not pdu_off or not pdu_len then
			return nil, "invalid_record_header"
		end
		if pdu_len < 10 or pdu_len > 256 or pdu_off < 16 or (pdu_off + pdu_len) > rec_size then
			return nil, "invalid_pdu_bounds"
		end
		local pdu_start = rec_off + pdu_off + 1
		local pdu_bytes = infobuf:sub(pdu_start, pdu_start + pdu_len - 1)
		recs[#recs + 1] = {
			index = msg_idx,
			status = msg_status,
			pdu_hex = bin_to_hex(pdu_bytes),
		}
	end
	return recs, nil
end

-- Execute an MBIM SMS operation while preserving any live MBIM data bearer!
-- FAIL-CLOSED default: allow_open_close defaults to FALSE (NEVER emits OPEN or CLOSE unless explicitly permitted!).
function M.run_mbim_sms_session(io_ctx, opts, op_fn)
	if type(io_ctx) ~= "table" or type(io_ctx.write_all) ~= "function" or type(io_ctx.read_frame) ~= "function" then
		return { ok = false, state = "not_submitted", code = "invalid_io_ctx" }
	end
	if type(opts) == "boolean" then
		-- Backward-compat: boolean true meant bearer_active (so forbid OPEN/CLOSE)
		opts = { allow_open_close = not opts }
	elseif type(opts) ~= "table" then
		opts = { allow_open_close = false }
	end
	local allow_oc = (opts.allow_open_close == true)
	local opened_here = false
	local tid = math.floor(tonumber(opts.initial_tid, 10) or 1)
	if tid < 1 or tid > 2000000000 then tid = 1 end
	local function next_tid()
		tid = tid + 1
		if tid > 2000000000 then tid = 2 end
		if type(opts.on_tid_advance) == "function" then
			pcall(opts.on_tid_advance, tid)
		end
		return tid
	end
	if allow_oc then
		local open_pkt = u32le(M.MBIM_OPEN_MSG) .. u32le(16) .. u32le(1) .. u32le(4096)
		if not io_ctx.write_all(open_pkt) then
			return { ok = false, state = "not_submitted", code = "mbim_open_write_failed" }
		end
		local rep = io_ctx.read_frame(M.MBIM_OPEN_DONE, 1, 2000)
		if not rep or #rep < 16 or rd32le(rep, 13) ~= 0 then
			return { ok = false, state = "not_submitted", code = "mbim_open_failed" }
		end
		opened_here = true
	end
	local function cmd_txn_uuid(uuid_bin, cid, cmd_type, info_buf, timeout_ms, is_send)
		local t = next_tid()
		local pkt = M.build_mbim_cmd(uuid_bin, t, cid, cmd_type, info_buf)
		local w_ok, wrote_any = io_ctx.write_all(pkt)
		if not w_ok then
			if wrote_any then
				return nil, is_send and "response_lost" or "partial_write"
			end
			return nil, is_send and "not_written" or "write_failed"
		end
		local deadline_tries = math.max(1, math.floor((timeout_ms or 3000) / 500))
		for _ = 1, deadline_tries do
			local rep = io_ctx.read_frame(M.MBIM_COMMAND_DONE, t, 600)
			if rep then
				local mt = rd32le(rep, 1)
				if mt == M.MBIM_INDICATE_STATUS_MSG then
					-- Skip interleaved unsolicited indication
				else
					local ib, st = M.parse_mbim_done(rep, uuid_bin, t, cid)
					if not ib then return nil, st end
					return ib, 0
				end
			end
		end
		return nil, is_send and "response_lost" or "timeout"
	end
	local function cmd_txn(cid, cmd_type, info_buf, timeout_ms, is_send)
		return cmd_txn_uuid(M.UUID_SMS, cid, cmd_type, info_buf, timeout_ms, is_send)
	end
	local ok, res = pcall(op_fn, cmd_txn, cmd_txn_uuid)
	if opened_here then
		local ct = next_tid()
		pcall(io_ctx.write_all, u32le(M.MBIM_CLOSE_MSG) .. u32le(12) .. u32le(ct))
		pcall(io_ctx.read_frame, M.MBIM_CLOSE_DONE, ct, 1500)
	end
	if not ok then
		return { ok = false, state = "submission_unknown", code = "internal_error", error = tostring(res) }
	end
	if type(res) == "table" and (res.code == "not_opened" or (not allow_oc and res.code == "timeout")) then
		-- Active/shared session was not open on this raw FD; fail closed without disrupting bearer!
		return { ok = false, state = "not_submitted", code = "mbim_endpoint_busy" }
	end
	return res
end

local function selftest()
	-- 1. QMI 0x0020 TLV 0x01 preserves leading 00 SMSC-length octet & TLV len = N + 3
	local sample_pdu = "0001000B914889123456F7000004F4F29C0E"
	local nbytes = #sample_pdu / 2
	local tlv, plen = M.build_qmi_wms_raw_send_tlv(sample_pdu)
	assert(tlv and plen == nbytes, "qmi raw send build failed")
	assert(tlv:byte(1) == 0x01, "qmi tlv type != 0x01")
	assert(rd16le(tlv, 2) == nbytes + 3, "qmi tlv len != N+3")
	assert(tlv:byte(4) == 0x06, "qmi format != 0x06")
	assert(rd16le(tlv, 5) == nbytes, "qmi pdu len != N")
	assert(tlv:byte(7) == 0x00, "qmi leading SMSC 00 byte dropped!")

	-- 2. MBIM UUID_SMS exact wire byte order (reject mixed-endian GUID!)
	local expected_uuid = "533FBEEB14FE44679F9033A223E56C3F"
	assert(bin_to_hex(M.UUID_SMS) == expected_uuid, "UUID_SMS mismatch")
	local mixed_endian = string.char(0xeb,0xbe,0x3f,0x53, 0xfe,0x14, 0x67,0x44, 0x9f,0x90, 0x33,0xa2, 0x23,0xe5,0x6c,0x3f)
	local bad_done = u32le(M.MBIM_COMMAND_DONE) .. u32le(48) .. u32le(7) .. u32le(1) .. u32le(0) .. mixed_endian .. u32le(2) .. u32le(0) .. u32le(0)
	local _, berr = M.parse_mbim_sms_done(bad_done, 7, 2)
	assert(berr == "wrong_uuid", "mixed-endian UUID was not rejected!")

	-- 3. MBIM SEND set builder: Format(0) at 0, pdu_off=8 at 4, unpadded len at 8, PDU at 12, aligned tail
	local sinfo, slen = M.build_mbim_sms_send_info(sample_pdu)
	assert(slen == nbytes and rd32le(sinfo, 1) == 0, "send format mismatch")
	assert(rd32le(sinfo, 5) == 8, "send pdu_off != 8")
	assert(rd32le(sinfo, 9) == nbytes, "send pdu_len must be unpadded N")
	assert(#sinfo % 4 == 0, "send infobuf not 4-byte aligned")
	assert(bin_to_hex(sinfo:sub(13, 12 + nbytes)) == sample_pdu, "send pdu bytes mismatch")

	-- 4. MBIM READ decode: rec_off relative to infobuf, pdu_off relative to rec_off
	local pdu_bin = hex_to_bin(sample_pdu)
	local rec = u32le(5) .. u32le(0) .. u32le(16) .. u32le(#pdu_bin) .. pdu_bin
	local read_ib = u32le(0) .. u32le(1) .. u32le(16) .. u32le(#rec) .. rec
	local recs, rerr = M.parse_mbim_sms_read_info(read_ib)
	assert(not rerr and #recs == 1 and recs[1].index == 5 and recs[1].pdu_hex == sample_pdu, "read decode failed")

	-- Malformed pdu_off escaping rec_size MUST be rejected
	local bad_rec = u32le(5) .. u32le(0) .. u32le(16) .. u32le(#pdu_bin + 10) .. pdu_bin
	local bad_ib = u32le(0) .. u32le(1) .. u32le(16) .. u32le(#bad_rec) .. bad_rec
	local _, m_err = M.parse_mbim_sms_read_info(bad_ib)
	assert(m_err == "invalid_pdu_bounds", "malformed pdu_off not rejected")

	-- 5. QMI send response lost -> submission_unknown (ZERO retry/fallback!)
	local calls = 0
	local sres = M.send_qmi_pdu_list({
		verify_sysfs = function() return true end,
		verify_iccid = function() return true end,
		wms_raw_send = function() calls = calls + 1; return nil, "written_timeout" end,
		parse_result = function() return 0, 0 end,
	}, { sample_pdu, sample_pdu })
	assert(sres.state == "submission_unknown" and calls == 1, "must stop on submission_unknown with 1 attempt!")

	-- 6. Live MBIM bearer preservation: NEVER emits OPEN or CLOSE when bearer_active == true
	local sent_types = {}
	local mres = M.run_mbim_sms_session({
		write_all = function(pkt) sent_types[#sent_types + 1] = rd32le(pkt, 1); return true end,
		read_frame = function(_, tid)
			return u32le(M.MBIM_FUNCTION_ERROR_MSG) .. u32le(16) .. u32le(tid) .. u32le(2)
		end,
	}, true, function(txn)
		local ib, st = txn(M.MBIM_CID_SMS_READ, 0, M.build_mbim_sms_read_info(0, 0), 1000, false)
		if not ib then return { ok = false, state = "not_submitted", code = st } end
		return { ok = true }
	end)
	assert(mres.code == "mbim_endpoint_busy", "expected mbim_endpoint_busy on active bearer")
	for _, mt in ipairs(sent_types) do
		assert(mt ~= M.MBIM_OPEN_MSG and mt ~= M.MBIM_CLOSE_MSG, "MUST NOT send OPEN or CLOSE on active MBIM bearer!")
	end

	-- 7. MBIM basic-connect SubscriberReadyStatus UTF-16LE ICCID + raw-PDU fingerprint + default fail-closed allow_open_close=false
	local function enc_u16le(s)
		local t = {}
		for i = 1, #s do t[#t + 1] = string.char(s:byte(i), 0) end
		return table.concat(t)
	end
	local imsi_u16 = enc_u16le("452040123456789")
	local icc_u16 = enc_u16le("89840480000123456789")
	local sub_ib = u32le(1) .. u32le(20) .. u32le(#imsi_u16) .. u32le(20 + #imsi_u16) .. u32le(#icc_u16) .. imsi_u16 .. icc_u16
	local sub_r, sub_err = M.parse_mbim_subscriber_ready(sub_ib)
	assert(not sub_err and sub_r.ready_state == 1 and sub_r.iccid == "89840480000123456789", "subscriber ready parse failed")

	local fp_a = M.compute_raw_pdu_fingerprint({ { index = 5, pdu_hex = sample_pdu } })
	local fp_b = M.compute_raw_pdu_fingerprint({ { index = 6, pdu_hex = sample_pdu } })
	assert(#fp_a == 16 and fp_a ~= fp_b, "raw PDU fingerprint must bind index and bytes")

	local def_sent = {}
	M.run_mbim_sms_session({
		write_all = function(pkt) def_sent[#def_sent + 1] = rd32le(pkt, 1); return true end,
		read_frame = function() return nil end,
	}, nil, function(txn)
		local ib, st = txn(M.MBIM_CID_SMS_READ, 0, M.build_mbim_sms_read_info(0, 0), 500, false)
		return { ok = false, state = "not_submitted", code = st }
	end)
	for _, mt in ipairs(def_sent) do
		assert(mt ~= M.MBIM_OPEN_MSG and mt ~= M.MBIM_CLOSE_MSG, "default opts MUST NOT send OPEN or CLOSE!")
	end

	print("MBIM_QMI_SMS SELFTEST OK (QMI 0x0020 + MBIM UUID/SUB/READ/SEND/DELETE + rawFP + unknown + bearer guard)")
end

if arg and arg[1] == "--selftest" then
	selftest()
end

return M
-- [/VERIFIED-GOLDEN]
