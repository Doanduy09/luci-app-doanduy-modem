#!/usr/bin/lua
-- [VERIFIED-GOLDEN: part3-pcie-usb-pdu-sms-engine | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
-- DOANDUY 5G PCIe AT & SMS Engine (Raw POSIX WWAN FD + QMI WMS + PDU/UTF-8)
local nixio = require("nixio")

-- Ensure exclusive access against modem_lock_run (/var/lock/modem_at.lock)
if os.getenv("_AT_FLOCKED") ~= "1" and os.getenv("_MODEM_AT_LOCKED") ~= "1" and nixio.fs.access("/usr/bin/modem_lock_run") then
    local qargs = {}
    for i = 0, #arg do
        qargs[#qargs + 1] = "'" .. tostring(arg[i]):gsub("'", "'\\''") .. "'"
    end
    local rc = os.execute("_AT_FLOCKED=1 exec /usr/bin/modem_lock_run /usr/bin/lua " .. table.concat(qargs, " "))
    local code = (type(rc) == "number") and math.floor(rc / 256) or (rc == true and 0 or 1)
    if type(rc) == "number" and rc > 0 and code == 0 then code = 1 end
    os.exit(code)
end

local bit = nixio.bit
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local current_tty_cache = nil

local function open_at_fd(port)
    current_tty_cache = nil
    if port:match("^/dev/tty[A-Za-z0-9_.-]+$") then
        local rc = os.execute(string.format("timeout 3 stty -F '%s' 115200 raw -echo -echoe -echok -echoctl -echoke -ixon -ixoff -crtscts -icrnl -onlcr 2>/dev/null", port))
        if rc ~= 0 and rc ~= true then
            -- Never fall back to sms_tool or socat (both restore ECHO=1 on exit and trigger ttyUSB echo storm!).
            -- picocom --nolock --noreset persists raw -echo in kernel termios; cache per (port, ctime) so USB replug re-applies.
            local base = port:match("([^/]+)$")
            local st = nixio.fs.stat(port)
            local stamp = tostring((st and st.ctime) or 0)
            local cache_path = base and ("/tmp/.tty_raw_" .. base) or nil
            current_tty_cache = cache_path
            local cached = nil
            if cache_path then
                local cf = io.open(cache_path, "r")
                if cf then cached = (cf:read("*l") or ""):match("^%s*(.-)%s*$"); cf:close() end
            end
            if cached ~= stamp then
                local rc2 = os.execute(string.format("timeout 2 picocom --nolock --noreset --exit-after 100 -b 115200 -q '%s' </dev/null >/dev/null 2>&1", port))
                if (rc2 == 0 or rc2 == true) and cache_path then
                    local wf = io.open(cache_path, "w")
                    if wf then wf:write(stamp .. "\n"); wf:close() end
                elseif cache_path then
                    pcall(nixio.fs.unlink, cache_path)
                end
            end
        end
    end
    local fd = nixio.open(port, nixio.open_flags("rdwr", "nonblock"))
    if not fd then return nil end
    -- Drain any stale bytes already queued in kernel buffer
    for _ = 1, 8 do
        local d = fd:read(4096)
        if not d or #d == 0 then break end
    end
    return fd
end

local SYSFS_ROOT = os.getenv("WWAN_SYSFS") or "/sys"

local function resolve_rdev_sysfs(rdev)
    if type(rdev) ~= "number" then return nil end
    local hi = math.floor(rdev / 4294967296)
    local maj = bor(band(rshift(rdev, 8), 0xFFF), band(hi, 0xFFFFF000))
    local min = bor(band(rdev, 0xFF), band(rshift(rdev, 12), 0xFFF00))
    local dp = nixio.fs.realpath(string.format("%s/dev/char/%d:%d/device", SYSFS_ROOT, maj, min))
    if dp and #dp > 0 then return dp end
    dp = nixio.fs.realpath(string.format("%s/dev/char/%d:%d", SYSFS_ROOT, maj, min))
    if dp and #dp > 0 then return dp end
    return nil
end

local function resolve_sysfs_identity(port)
    if not port or #port == 0 then return nil end
    local st = nixio.fs.stat(port)
    if not st then return nil end
    -- Strictly use kernel major:minor resolution for real character devices (aligned with resolve_fd_sysfs & shell!)
    if st.type == "chr" then
        return resolve_rdev_sysfs(st.rdev)
    end
    return nil
end

local function verify_port_sysfs(port, expect_sysfs)
    if not expect_sysfs or #expect_sysfs == 0 then return true end
    local live = resolve_sysfs_identity(port)
    return (live ~= nil and live == expect_sysfs)
end

-- Bind physical sysfs verification to the OPENED kernel file descriptor instance (immune to /dev/ttyUSBx reuse races!)
local function resolve_fd_sysfs(fd)
    if not fd then return nil end
    local st = fd:stat()
    if not st or st.type ~= "chr" then return nil end
    return resolve_rdev_sysfs(st.rdev)
end

local function verify_fd_sysfs(fd, expect_sysfs)
    if not expect_sysfs or #expect_sysfs == 0 then return true end
    local live = resolve_fd_sysfs(fd)
    return (live ~= nil and live == expect_sysfs)
end

local function start_deadline_watchdog(fd, deadline_ep)
    if not deadline_ep or deadline_ep <= 0 then return nil end
    -- Enforce strict 2-second pre-write guard band (soft cutoff = deadline_ep - 2; watchdog SIGKILL = deadline_ep - 1)!
    if os.time() >= (deadline_ep - 2) then return false end
    if not (nixio.pipe and nixio.fork and nixio.getpid and nixio.kill and nixio.waitpid) then return false end
    local r_ctl, w_ctl = nixio.pipe()
    local r_rdy, w_rdy = nixio.pipe()
    if not r_ctl or not w_ctl or not r_rdy or not w_rdy then
        if r_ctl then r_ctl:close() end; if w_ctl then w_ctl:close() end
        if r_rdy then r_rdy:close() end; if w_rdy then w_rdy:close() end
        return false
    end
    io.stdout:flush()
    io.stderr:flush()
    local ppid = nixio.getpid()
    local kill_ep = deadline_ep - 1
    local cpid = nixio.fork()
    if not cpid then
        r_ctl:close(); w_ctl:close(); r_rdy:close(); w_rdy:close()
        return false
    end
    if cpid == 0 then
        -- Watchdog child: release write control pipe, read ready pipe, & modem FD; verify nice(-10) as root; send "R" readiness byte ONLY after fully armed!
        w_ctl:close()
        r_rdy:close()
        if fd then pcall(function() fd:close() end) end
        if nixio.nice and (not nixio.getuid or nixio.getuid() == 0) then
            if nixio.nice(-10) == nil then
                w_rdy:close()
                os.exit(1)
            end
        end
        local pfds = {{fd = r_ctl, events = nixio.poll_flags("in", "hup", "err")}}
        if os.time() >= kill_ep then
            w_rdy:close()
            os.exit(1)
        end
        local wn = w_rdy:write("R")
        w_rdy:close()
        if wn ~= 1 then os.exit(1) end
        while true do
            local pr = nixio.poll(pfds, 10)
            if pr then os.exit(0) end
            if os.time() >= kill_ep then
                if not nixio.poll(pfds, 0) then
                    pcall(nixio.kill, ppid, 9)
                end
                os.exit(0)
            end
        end
    end
    r_ctl:close()
    w_rdy:close()
    -- Mandatory readiness handshake: fail closed BEFORE body/Ctrl-Z unless watchdog explicitly confirms "R" within 500ms!
    local rdy_ok = false
    local pr = nixio.poll({{fd = r_rdy, events = nixio.poll_flags("in", "hup", "err")}}, 500)
    if pr then
        local ack = r_rdy:read(1)
        if ack == "R" then rdy_ok = true end
    end
    r_rdy:close()
    if not rdy_ok then
        pcall(function() w_ctl:close() end)
        pcall(nixio.kill, cpid, 9)
        pcall(nixio.waitpid, cpid)
        return false
    end
    return { w = w_ctl, pid = cpid }
end

local function disarm_deadline_watchdog(wd)
    if type(wd) ~= "table" then return end
    pcall(function() wd.w:close() end)
    pcall(nixio.waitpid, wd.pid)
end

local function write_all_fd(fd, data, timeout_ms, deadline_ep, wd)
    timeout_ms = timeout_ms or 3000
    if not fd or type(data) ~= "string" then return false, false, false, 0 end
    local total = #data
    if total == 0 then return true, false, false, os.time() end
    local soft_cutoff = (deadline_ep and deadline_ep > 0) and (deadline_ep - 2) or 0
    local pos, wrote_any, elapsed, last_write_ts = 1, false, 0, 0
    local fds = {{fd = fd, events = nixio.poll_flags("out")}}
    while pos <= total do
        local attempt_ts = os.time()
        -- Abort strictly >= 2s before deadline_ep AND verify watchdog liveness before EVERY write!
        if soft_cutoff > 0 and attempt_ts >= soft_cutoff then
            return false, wrote_any, true, last_write_ts
        end
        if type(wd) == "table" and nixio.waitpid then
            -- OpenWrt nixio.waitpid(pid, "nohang") returns boolean false when child is still alive (0 on some POSIX bindings); reject exited pid or wait error (nil)!
            local wp = nixio.waitpid(wd.pid, "nohang")
            if wp ~= false and wp ~= 0 then
                return false, wrote_any, true, last_write_ts
            end
        end
        local n = fd:write(data:sub(pos))
        if n and n > 0 then
            pos = pos + n
            wrote_any = true
            -- Capture epoch AFTER successful write so returned timestamp never predates the actual write!
            last_write_ts = os.time()
        else
            if elapsed >= timeout_ms then return false, wrote_any, false, last_write_ts end
            local ready = nixio.poll(fds, 50)
            elapsed = elapsed + 50
            if ready == nil then return false, wrote_any, false, last_write_ts end
        end
    end
    return true, wrote_any, false, last_write_ts
end

local function is_terminal_at_error_line(ln)
    if not ln then return false end
    if ln == "ERROR" or ln == "NO CARRIER" or ln == "NO DIALTONE" or ln == "BUSY" or ln == "NO ANSWER" or ln == "COMMAND NOT SUPPORT" then
        return true
    end
    if ln:match("^%+CMS ERROR:%s*[^%s].*$") or ln:match("^%+CME ERROR:%s*[^%s].*$") then
        return true
    end
    return false
end

local function has_terminal_at_result(full)
    if type(full) ~= "string" or #full == 0 then return false end
    -- Require complete line termination (\r or \n) so partial chunks like "+CMS ERROR:" NEVER terminate reading early!
    local tail_ch = full:sub(-1)
    if tail_ch ~= "\n" and tail_ch ~= "\r" then return false end
    local norm = full:gsub("\r\n", "\n"):gsub("\r", "\n")
    local last_line = nil
    for line in norm:gmatch("[^\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if #t > 0 then last_line = t end
    end
    if not last_line then return false end
    if last_line == "OK" then return true end
    return is_terminal_at_error_line(last_line)
end

local function is_terminal_error(full)
    if not has_terminal_at_result(full) then return false end
    local norm = full:gsub("\r\n", "\n"):gsub("\r", "\n")
    local lines = {}
    for line in norm:gmatch("[^\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if #t > 0 then lines[#lines + 1] = t end
    end
    if #lines == 0 or not is_terminal_at_error_line(lines[#lines]) then return false end
    -- Reject mixed responses (e.g. OK followed by ERROR) so callers treat them as ambiguous (rc=4) instead of clean error (rc=3)!
    for i = 1, #lines - 1 do
        if lines[i] == "OK" then return false end
    end
    return true
end

local function is_terminal_ok(full)
    if not has_terminal_at_result(full) then return false end
    local norm = full:gsub("\r\n", "\n"):gsub("\r", "\n")
    local lines = {}
    for line in norm:gmatch("[^\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if #t > 0 then lines[#lines + 1] = t end
    end
    if #lines == 0 then return false end
    local term_cnt = 0
    for _, ln in ipairs(lines) do
        if ln == "OK" or is_terminal_at_error_line(ln) then
            term_cnt = term_cnt + 1
        end
    end
    return (term_cnt == 1 and lines[#lines] == "OK")
end

local function read_raw_until(fd, timeout_ms, wait_prompt)
    timeout_ms = timeout_ms or 2500
    local buf = {}
    local fds = {{fd = fd, events = nixio.poll_flags("in")}}
    local elapsed = 0
    local step_ms = 100
    while elapsed < timeout_ms do
        local ready = nixio.poll(fds, step_ms)
        if ready == true or (type(ready) == "number" and ready > 0) then
            local chunk = fd:read(4096)
            if chunk and #chunk > 0 then
                buf[#buf + 1] = chunk
                local full = table.concat(buf)
                if wait_prompt and full:find(">") then return full end
                if has_terminal_at_result(full) then
                    -- Bounded quiet drain (max 240ms & max 32KB) to capture trailing/mixed FIFO bytes without ever starving the lock
                    local drain_ms, drain_bytes = 0, 0
                    while drain_ms < 240 and drain_bytes < 32768 do
                        local step_d = math.min(80, 240 - drain_ms)
                        local more = nixio.poll(fds, step_d)
                        drain_ms = drain_ms + step_d
                        if not (more == true or (type(more) == "number" and more > 0)) then break end
                        local extra = fd:read(4096)
                        if not extra or #extra == 0 then break end
                        buf[#buf + 1] = extra
                        drain_bytes = drain_bytes + #extra
                    end
                    return table.concat(buf)
                end
            end
        end
        elapsed = elapsed + step_ms
    end
    return table.concat(buf)
end

local function has_stuck_prompt(resp)
    return type(resp) == "string" and (resp:match("[\r\n]>%s*$") ~= nil or resp:match("^>%s*$") ~= nil)
end

local function clear_stuck_prompt(fd)
    if current_tty_cache then pcall(nixio.fs.unlink, current_tty_cache) end
    fd:write("\27\r")
    nixio.nanosleep(0, 200000000)
    local fds = {{fd = fd, events = nixio.poll_flags("in")}}
    for _ = 1, 12 do
        local d = fd:read(4096)
        if not d or #d == 0 then
            local more = nixio.poll(fds, 30)
            if not (more == true or (type(more) == "number" and more > 0)) then break end
        end
    end
end

local function send_raw_at(fd, cmd, timeout_ms, wait_prompt)
    local wok = write_all_fd(fd, cmd .. "\r", 2000)
    if not wok then return "" end
    local resp = read_raw_until(fd, timeout_ms, wait_prompt)
    if not wait_prompt and has_stuck_prompt(resp) and not has_terminal_at_result(resp) then
        clear_stuck_prompt(fd)
        if write_all_fd(fd, cmd .. "\r", 2000) then
            resp = read_raw_until(fd, timeout_ms, false)
        end
    end
    return resp
end

local function score_ati_resp(resp)
    if not resp or #resp == 0 then return 0 end
    if resp:find("%$GP") or resp:find("%$GN") or resp:find("%$GL") or resp:find("%$BD")
       or resp:find("Unknown error") or resp:find("%+CGPADDR")
       or resp:find("ERROR") or resp:find("%+CME ERROR") or resp:find("%+CMS ERROR") then
        return 0
    end
    for _, kw in ipairs({
        "Manufacturer:", "Model:", "Revision:", "IMEI:",
        "Quectel", "Fibocom", "FIBOCOM", "FM350", "RM5", "EM0", "EM1", "RG5",
        "Sierra", "Huawei", "HUAWEI", "Simcom", "SIMCOM", "MeiG", "Neoway",
        "Gosuncn", "Telit", "Thales", "Cinterion", "Foxconn", "T99W", "DW593", "Air724", "OpenLuat"
    }) do
        if resp:find(kw, 1, true) then return 2 end
    end
    if resp:find("OK", 1, true) then return 1 end
    return 0
end

local function probe_port_ati(port)
    if not port or #port == 0 or nixio.fs.stat(port, "type") ~= "chr" then
        return 0
    end
    local fd = open_at_fd(port)
    if not fd then return 0 end
    local resp = send_raw_at(fd, "ATI", 900)
    if resp:find(">", 1, true) then
        clear_stuck_prompt(fd)
        resp = send_raw_at(fd, "ATI", 900)
    end
    fd:close()
    return score_ati_resp(resp)
end

local function find_at_port(preferred)
    if preferred and #preferred > 0 then
        if nixio.fs.stat(preferred, "type") == "chr" then
            return preferred
        end
        return nil
    end
    local f = io.open("/tmp/master_sms_port", "r")
    if f then
        local cached = (f:read("*l") or ""):gsub("%s+", "")
        f:close()
        if probe_port_ati(cached) >= 2 then return cached end
    end
    local seen = {}
    local candidates = {
        "/dev/wwan0at0", "/dev/wwan1at0", "/dev/mhi_DUN", "/dev/mhi_DUN0", "/dev/ttyFMI0", "/dev/ttyFMI1",
        "/dev/ttyUSB3", "/dev/ttyUSB2", "/dev/ttyUSB1", "/dev/ttyUSB0", "/dev/ttyACM0", "/dev/ttyACM1"
    }
    for _, c in ipairs(candidates) do seen[c] = true end
    local dir_iter = nixio.fs.dir("/dev")
    if dir_iter then
        local extra = {}
        for name in dir_iter do
            if name:match("^wwan%d+at%d+$") or name:match("^mhi_DUN%d*$")
               or name:match("^ttyFMI%d+$") or name:match("^ttyUSB%d+$") or name:match("^ttyACM%d+$") then
                local path = "/dev/" .. name
                if not seen[path] then seen[path] = true; extra[#extra + 1] = path end
            end
        end
        table.sort(extra)
        for _, p in ipairs(extra) do candidates[#candidates + 1] = p end
    end
    local ok_fallback, chr_fallback = nil, nil
    for _, p in ipairs(candidates) do
        if nixio.fs.stat(p, "type") == "chr" then
            if not chr_fallback then chr_fallback = p end
            local s = probe_port_ati(p)
            if s >= 2 then return p end
            if s == 1 and not ok_fallback then ok_fallback = p end
        end
    end
    return ok_fallback or chr_fallback
end

-- GSM-7 default alphabet + common extension subset to UTF-8
local GSM7_BASIC = {
    [0]="@",[1]="£",[2]="$",[3]="¥",[4]="è",[5]="é",[6]="ù",[7]="ì",
    [8]="ò",[9]="Ç",[10]="\n",[11]="Ø",[12]="ø",[13]="\r",[14]="Å",[15]="å",
    [16]="Δ",[17]="_",[18]="Φ",[19]="Γ",[20]="Λ",[21]="Ω",[22]="Π",[23]="Ψ",
    [24]="Σ",[25]="Θ",[26]="Ξ",[27]="",[28]="Æ",[29]="æ",[30]="ß",[31]="É",
    [32]=" ",[33]="!",[34]="\"",[35]="#",[36]="¤",[37]="%",[38]="&",[39]="'",
    [40]="(",[41]=")",[42]="*",[43]="+",[44]=",",[45]="-",[46]=".",[47]="/",
    [58]=":",[59]=";",[60]="<",[61]="=",[62]=">",[63]="?",[64]="¡",
    [91]="Ä",[92]="Ö",[93]="Ñ",[94]="Ü",[95]="§",[96]="¿",
    [123]="ä",[124]="ö",[125]="ñ",[126]="ü",[127]="à"
}
local GSM7_EXT = {
    [10]="\f",[20]="^",[40]="{",[41]="}",[47]="\\",[60]="[",[61]="~",[62]="]",[64]="|",[101]="€"
}

local function codepoint_utf8(cp)
    if cp < 0x80 then return string.char(cp)
    elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor((cp % 4096) / 64), 0x80 + (cp % 64))
    end
    return ""
end

local function ucs2_to_utf8(hex)
    if not hex or #hex < 4 then return hex or "" end
    local res = {}
    for i = 1, #hex - 3, 4 do
        local cp = tonumber(hex:sub(i, i + 3), 16)
        if cp and cp > 0 then res[#res + 1] = codepoint_utf8(cp) end
    end
    return table.concat(res)
end

local function unpack_gsm7(bytes, start_byte_idx, total_septets, skip_septets)
    local out = {}
    local esc = false
    for s = skip_septets, total_septets - 1 do
        local bit_pos = s * 7
        local b_idx = start_byte_idx + math.floor(bit_pos / 8)
        local b_off = bit_pos % 8
        local b1 = bytes[b_idx] or 0
        local b2 = bytes[b_idx + 1] or 0
        local val = band(rshift(b1, b_off), 0x7F)
        if b_off > 1 then
            val = band(bor(val, lshift(b2, 8 - b_off)), 0x7F)
        end
        if esc then
            out[#out + 1] = GSM7_EXT[val] or ""
            esc = false
        elseif val == 27 then
            esc = true
        else
            out[#out + 1] = GSM7_BASIC[val] or string.char(val)
        end
    end
    return table.concat(out)
end

local function swap_nibbles(bytes, idx, count)
    local res = {}
    for i = 0, count - 1 do
        local b = bytes[idx + i] or 0
        local lo = band(b, 0x0F)
        local hi = rshift(b, 4)
        res[#res + 1] = string.format("%x", lo)
        if hi ~= 0x0F then res[#res + 1] = string.format("%x", hi) end
    end
    return table.concat(res)
end

local function days_in_month(yr, mo)
    if mo == 2 then
        return ((yr % 4 == 0 and yr % 100 ~= 0) or (yr % 400 == 0)) and 29 or 28
    elseif mo == 4 or mo == 6 or mo == 9 or mo == 11 then
        return 30
    elseif mo >= 1 and mo <= 12 then
        return 31
    end
    return 0
end

-- Pure civil-date to UTC Unix epoch (Howard Hinnant algorithm — strict real calendar validation, zero host-TZ dependence)
local function ymdhms_to_utc_epoch(y, m, d, H, M, S, tz_quarters)
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    H, M, S = tonumber(H), tonumber(M), tonumber(S)
    tz_quarters = tonumber(tz_quarters) or 0
    if not (y and m and d and H and M and S) then return nil end
    local max_d = days_in_month(y, m)
    if m < 1 or m > 12 or d < 1 or d > max_d or H < 0 or H > 23 or M < 0 or M > 59 or S < 0 or S > 59 or tz_quarters < -96 or tz_quarters > 96 then return nil end
    if m <= 2 then y = y - 1; m = m + 12 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m - 3) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    local days = era * 146097 + doe - 719468
    return days * 86400 + H * 3600 + M * 60 + S - (tz_quarters * 900)
end

local function parse_iso_to_utc_epoch(ts_str)
    if type(ts_str) ~= "string" then return nil end
    local y, m, d, H, M, S, sign, tzh, tzm = ts_str:match("(%d%d%d%d)[-/](%d%d)[-/](%d%d)[T%s](%d%d):(%d%d):(%d%d)%s*([%+%-]?)(%d?%d?):?(%d?%d?)")
    if not y then return nil end
    local q = 0
    if sign == "+" or sign == "-" then
        local q_abs = (tonumber(tzh) or 0) * 4 + math.floor((tonumber(tzm) or 0) / 15)
        q = (sign == "-") and -q_abs or q_abs
    end
    return ymdhms_to_utc_epoch(y, m, d, H, M, S, q)
end

local function decode_pdu(idx, storage, hex, expected_tpdu_len)
    if type(hex) ~= "string" or #hex < 4 or (#hex % 2) ~= 0 or not hex:match("^[0-9A-Fa-f]+$") then
        return nil, "malformed"
    end
    local bytes = {}
    for h in hex:gmatch("%x%x") do bytes[#bytes + 1] = tonumber(h, 16) end
    if #bytes < 2 then return nil, "malformed" end

    local pos = 1
    local sca_len = bytes[pos]; pos = pos + 1 + sca_len
    if pos > #bytes then return nil, "malformed" end

    local actual_tpdu_len = #bytes - (1 + sca_len)
    if expected_tpdu_len and actual_tpdu_len ~= expected_tpdu_len then
        return nil, "malformed"
    end

    local pdu_type = bytes[pos]; pos = pos + 1
    local mti = band(pdu_type, 0x03)
    -- Positively identified non-inbox records (1 = SMS-SUBMIT outbox/draft, 2 = SMS-STATUS-REPORT)
    if mti == 1 then return nil, "skip_outbox" end
    if mti == 2 then return nil, "skip_status_report" end
    if mti ~= 0 then return nil, "malformed" end

    local udhi = band(pdu_type, 0x40) ~= 0
    if pos + 1 > #bytes then return nil, "malformed" end
    local oa_len = bytes[pos]; pos = pos + 1
    local oa_type = bytes[pos]; pos = pos + 1
    local oa_bytes = math.ceil(oa_len / 2)
    if pos + oa_bytes - 1 > #bytes then return nil, "malformed" end
    local sender
    if band(oa_type, 0x70) == 0x50 then
        local oa_septets = math.floor((oa_len * 4) / 7)
        sender = unpack_gsm7(bytes, pos, oa_septets, 0)
    else
        sender = swap_nibbles(bytes, pos, oa_bytes)
        if band(oa_type, 0x70) == 0x10 and #sender > 0 then sender = "+" .. sender end
    end
    pos = pos + oa_bytes

    -- PID(1) + DCS(1) + SCTS(7) + UDL(1) = 10 mandatory bytes
    if pos + 9 > #bytes then return nil, "malformed" end
    pos = pos + 1 -- PID
    local dcs = bytes[pos]; pos = pos + 1

    local scts = {}
    for i = 0, 5 do
        local b = bytes[pos + i]
        local d1, d2 = band(b, 0x0F), rshift(b, 4)
        if d1 > 9 or d2 > 9 then return nil, "malformed" end
        scts[i + 1] = string.format("%d%d", d1, d2)
    end
    local tz_byte = bytes[pos + 6]
    local tz_neg = (band(tz_byte, 0x08) ~= 0)
    local tz_tens = band(tz_byte, 0x07)
    local tz_ones = rshift(tz_byte, 4)
    if tz_ones > 9 then return nil, "malformed" end
    local tz_q = tz_tens * 10 + tz_ones
    if tz_neg then tz_q = -tz_q end
    pos = pos + 7
    local timestamp = string.format("20%s/%s/%s %s:%s:%s", scts[1], scts[2], scts[3], scts[4], scts[5], scts[6])
    local utc_epoch = ymdhms_to_utc_epoch(2000 + (tonumber(scts[1]) or 0), tonumber(scts[2]), tonumber(scts[3]), tonumber(scts[4]), tonumber(scts[5]), tonumber(scts[6]), tz_q)
    if not utc_epoch then return nil, "malformed" end

    local udl = bytes[pos]; pos = pos + 1
    local alphabet = 0
    if band(dcs, 0xC0) == 0x00 or band(dcs, 0xF0) == 0xF0 then
        local enc = band(dcs, 0x0C)
        if enc == 0x04 then alphabet = 1
        elseif enc == 0x08 then alphabet = 2 end
    elseif band(dcs, 0xF0) == 0xE0 then
        -- ETSI TS 123 038: 1110xxxx Message Waiting Indication Group (Store Message, UCS-2)
        alphabet = 2
    end

    local rem_bytes = #bytes - pos + 1
    local req_bytes = (alphabet == 0) and math.ceil(udl * 7 / 8) or udl
    -- Require exact payload byte count (no truncated AND no excess trailing bytes beyond UDL!)
    if rem_bytes ~= req_bytes then return nil, "malformed" end

    local ref, part, parts = nil, nil, nil
    local udhl = 0
    if udhi then
        if rem_bytes < 1 then return nil, "malformed" end
        udhl = bytes[pos]
        if (1 + udhl) > req_bytes or (1 + udhl) > rem_bytes then return nil, "malformed" end
        if alphabet == 0 and math.ceil((udhl + 1) * 8 / 7) > udl then return nil, "malformed" end
        local p_ie = pos + 1
        local p_end = pos + udhl
        while p_ie <= p_end do
            -- Reject dangling 1-byte IE header without length byte!
            if p_ie + 1 > p_end then return nil, "malformed" end
            local iei = bytes[p_ie]
            local ielen = bytes[p_ie + 1]
            if p_ie + 1 + ielen > p_end then return nil, "malformed" end
            if iei == 0x00 and ielen == 3 then
                ref = bytes[p_ie + 2]
                parts = bytes[p_ie + 3]
                part = bytes[p_ie + 4]
            elseif iei == 0x08 and ielen == 4 then
                ref = bor(lshift(bytes[p_ie + 2], 8), bytes[p_ie + 3])
                parts = bytes[p_ie + 4]
                part = bytes[p_ie + 5]
            end
            p_ie = p_ie + 2 + ielen
        end
        if p_ie ~= p_end + 1 then return nil, "malformed" end
    end

    local body = ""
    if alphabet == 0 then
        local skip = udhi and math.ceil((udhl + 1) * 8 / 7) or 0
        body = unpack_gsm7(bytes, pos, udl, skip)
    elseif alphabet == 2 then
        local start_u = udhi and (pos + 1 + udhl) or pos
        local end_u = pos + udl - 1
        if ((end_u - start_u + 1) % 2) ~= 0 then return nil, "malformed" end
        local uhex = {}
        for j = start_u, end_u do uhex[#uhex + 1] = string.format("%02X", bytes[j]) end
        body = ucs2_to_utf8(table.concat(uhex))
    else
        local start_u = udhi and (pos + 1 + udhl) or pos
        local end_u = pos + udl - 1
        local raw = {}
        for j = start_u, end_u do raw[#raw + 1] = string.char(bytes[j]) end
        body = table.concat(raw)
    end

    return {
        id = tonumber(idx) or 0,
        storage = storage,
        sender = (#sender > 0) and sender or "Tong Dai",
        timestamp = timestamp,
        utc_epoch = utc_epoch,
        body = body,
        ref = ref,
        part = part,
        parts = parts
    }, "ok"
end

local function json_esc_str(s)
    return tostring(s or ""):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\r', ''):gsub('\n', '\\n'):gsub('\t', '\\t'):gsub('[%z\1-\31]', '')
end

local function norm_store_code(st)
    local u = tostring(st or ""):upper()
    if u == "SM" or u == "SIM" then return "SM" end
    if u == "ME" then return "ME" end
    if u == "MT" then return "MT" end
    return "UNKNOWN"
end

-- Deterministic 64-bit split fingerprint (pure Lua, portable across 32/64-bit MIPS/ARM/x86)
local function compute_sms_fingerprint(store, sender, ts, body)
    local norm_body = tostring(body or ""):gsub("\r", ""):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    local norm_sender = tostring(sender or ""):gsub("%s+", "")
    local norm_ts = tostring(ts or ""):gsub("%s+", "")
    local raw = norm_store_code(store) .. "|" .. norm_sender .. "|" .. norm_ts .. "|" .. norm_body
    local h1, h2 = 5381, 2166136261
    for i = 1, #raw do
        local c = raw:byte(i)
        h1 = (h1 * 33 + c) % 4294967296
        h2 = (h2 * 131 + c + i) % 4294967296
    end
    return string.format("%08x%08x", h1, h2)
end

local function write_atomic_file(dst, payload)
    local pid = (nixio.getpid and nixio.getpid()) or 0
    local tmp_path = dst .. ".tmp." .. tostring(pid)
    local out_f = io.open(tmp_path, "w")
    if not out_f then return false end
    local wok = out_f:write(payload)
    local cok = out_f:close()
    if wok and cok ~= false then
        local rok = os.rename(tmp_path, dst)
        if not rok then os.remove(tmp_path); return false end
        return true
    end
    os.remove(tmp_path)
    return false
end

local function write_inbox_json(final_list, meta)
    meta = meta or {}
    local backend = tostring(meta.backend or "at")
    local modem_id = tostring(meta.modem_id or "")
    local iccid = tostring(meta.iccid or "")
    table.sort(final_list, function(a, b)
        local ta, tb = tonumber(a.utc_epoch) or 0, tonumber(b.utc_epoch) or 0
        if ta ~= tb then return ta > tb end
        return (tonumber(a.id) or 0) > (tonumber(b.id) or 0)
    end)
    local formatted = {}
    local msg_objs = {}
    for _, m in ipairs(final_list) do
        local st_code = norm_store_code(m.storage)
        local st_label = (st_code == "SM") and "[ THẺ SIM (SM) ]" or ((st_code == "ME") and "[ BỘ NHỚ MODEM (ME) ]" or "[ KHO TỔNG HỢP (MT) ]")
        local ids_list = m.ids
        if type(ids_list) ~= "table" or #ids_list == 0 then ids_list = { tonumber(m.id) or 1 } end
        local id_strs = {}
        for _, v in ipairs(ids_list) do id_strs[#id_strs + 1] = tostring(v) end
        local idx_csv = table.concat(id_strs, ",")
        local fp = compute_sms_fingerprint(st_code, m.sender, m.timestamp, m.body)
        table.insert(formatted, string.format("%s\nMSG: %d\nFrom: %s\nDate/Time: %s\n%s",
            st_label, tonumber(m.id) or 1, m.sender or "?", m.timestamp or "", m.body or ""))
        table.insert(msg_objs, string.format(
            '{"indices":"%s","store":"%s","backend":"%s","from":"%s","datetime":"%s","utc_epoch":%d,"body":"%s","fingerprint":"%s"}',
            json_esc_str(idx_csv), json_esc_str(st_code), json_esc_str(backend),
            json_esc_str(m.sender or "?"), json_esc_str(m.timestamp or ""),
            tonumber(m.utc_epoch) or 0, json_esc_str(m.body or ""), json_esc_str(fp)
        ))
    end
    local v2_payload = string.format(
        '{"version":2,"backend":"%s","modem_id":"%s","iccid":"%s","fetched_at":%d,"messages":[%s]}',
        json_esc_str(backend), json_esc_str(modem_id), json_esc_str(iccid),
        os.time(), table.concat(msg_objs, ",")
    )
    write_atomic_file("/tmp/sms_inbox_v2.json", v2_payload)

    local payload
    if #formatted > 0 then
        local combined = table.concat(formatted, "\n\n")
        payload = '"' .. json_esc_str(combined) .. '"'
    else
        payload = '"Hộp thư trống hoặc chưa có tin nhắn mới."'
    end
    write_atomic_file("/tmp/sms_inbox.json", payload)
    return formatted
end

local function normalize_ts_14(ts)
    local d = tostring(ts or ""):gsub("[^0-9]", "")
    if #d >= 14 then return d:sub(1, 14) end
    if #d == 12 then return "20" .. d end
    return d
end

local function emit_inbox_tsv(final_list)
    table.sort(final_list, function(a, b)
        local ta, tb = tonumber(a.utc_epoch) or 0, tonumber(b.utc_epoch) or 0
        if ta ~= tb then return ta > tb end
        return (tonumber(a.id) or 0) > (tonumber(b.id) or 0)
    end)
    for _, m in ipairs(final_list) do
        local st = (m.storage == "sim" or m.storage == "SM") and "SM" or "ME"
        local id_s = tostring(m.id or 0) .. ":" .. st
        local ts_s = tostring(tonumber(m.utc_epoch) or 0)
        local sender_s = tostring(m.sender or ""):gsub("[\r\n\t]+", " "):match("^%s*(.-)%s*$")
        local body_s = tostring(m.body or ""):gsub("[\r\n\t]+", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
        io.write(string.format("%s\t%s\t%s\t%s\n", id_s, ts_s, sender_s, body_s))
    end
end

local function group_messages(raw_messages)
    local grouped, final_list = {}, {}
    for _, msg in ipairs(raw_messages) do
        if msg.ref and msg.parts and msg.parts > 1 then
            local key = (msg.storage or "") .. "_" .. (msg.sender or "") .. "_" .. tostring(msg.ref)
            if not grouped[key] then
                grouped[key] = { id = msg.id, storage = msg.storage or "me", sender = msg.sender, timestamp = msg.timestamp, utc_epoch = msg.utc_epoch, parts = {}, ids = {} }
            end
            grouped[key].parts[msg.part or 1] = msg.body
            grouped[key].ids[#grouped[key].ids + 1] = msg.id
        else
            table.insert(final_list, msg)
        end
    end
    for _, g in pairs(grouped) do
        local full_body = {}
        for i = 1, 16 do
            if g.parts[i] then full_body[#full_body + 1] = g.parts[i] end
        end
        table.sort(g.ids, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
        table.insert(final_list, {
            id = g.ids[1] or g.id or 1,
            ids = g.ids,
            storage = g.storage,
            sender = g.sender,
            timestamp = g.timestamp,
            utc_epoch = g.utc_epoch,
            body = table.concat(full_body)
        })
    end
    for _, m in ipairs(final_list) do
        if type(m.ids) ~= "table" or #m.ids == 0 then
            m.ids = { tonumber(m.id) or 0 }
        end
    end
    return final_list
end

local function group_and_save(raw_messages, tsv_only, meta)
    local final_list = group_messages(raw_messages)
    if tsv_only then
        emit_inbox_tsv(final_list)
        return final_list
    end
    return write_inbox_json(final_list, meta)
end

local function selected_qmi_device()
    if nixio.fs.access("/usr/bin/doanduy-modem-port") then
        local handle = io.popen("/usr/bin/doanduy-modem-port qmi 2>/dev/null")
        if not handle then return nil end
        local device = handle:read("*l")
        handle:close()
        if device and nixio.fs.stat(device, "type") == "chr" then return device end
        return nil
    end
    for _, device in ipairs({ "/dev/wwan0qmi0", "/dev/cdc-wdm0" }) do
        if nixio.fs.stat(device, "type") == "chr" then return device end
    end
end

local function read_qmi_sms(dev, tsv_only)
    local raw_messages = {}
    local listed_any_storage = false
    local had_store_failure = false
    local ok_cj, cjson = pcall(require, "cjson.safe")
    local ok, err = pcall(function()
        if not dev:match("^/dev/[A-Za-z0-9_.-]+$") then error("invalid qmi dev") end
        for _, st in ipairs({"me", "sim"}) do
            local h = io.popen(string.format("uqmi -s -t 2500 -d '%s' --storage %s --list-messages 2>&1", dev, st))
            if h then
                local raw_out = h:read("*a") or ""
                h:close()
                local ids = nil
                local ws = "[ \t\r\n]*"
                local trimmed = raw_out:match("^" .. ws .. "(.-)" .. ws .. "$") or ""
                -- Strictly validate RFC-8259 JSON uint32_t array (0..4294967295, RFC-8259 whitespace [ \t\r\n] only!)
                if trimmed:match("^%[" .. ws .. "%]$") then
                    ids = {}
                elseif trimmed:match("^%[" .. ws .. "[^%[%]]+%]$") then
                    local inner = trimmed:sub(2, -2):match("^" .. ws .. "(.-)" .. ws .. "$")
                    local ok_p, tmp_ids = true, {}
                    for tok in (inner .. ","):gmatch("([^,]*),") do
                        local t = tok:match("^" .. ws .. "(.-)" .. ws .. "$")
                        if not (t == "0" or t:match("^[1-9][0-9]*$")) or #t > 10 then ok_p = false; break end
                        local n = tonumber(t)
                        if not n or n < 0 or n > 4294967295 or math.floor(n) ~= n then ok_p = false; break end
                        tmp_ids[#tmp_ids + 1] = t
                    end
                    if ok_p then ids = tmp_ids end
                end
                if ids ~= nil then
                    listed_any_storage = true
                elseif (not trimmed:find("[", 1, true)) and trimmed:lower():find("not supported", 1, true) then
                    -- Storage genuinely unsupported on this modem (never mask generic "invalid" errors as unsupported!)
                    ids = {}
                else
                    had_store_failure = true
                    ids = {}
                end
                for _, id in ipairs(ids) do
                    -- Prefer raw PDU (--get-raw-message) so the 7th SCTS timezone byte yields exact UTC epoch!
                    local raw_decoded = false
                    local h_raw = io.popen(string.format("uqmi -s -t 2000 -d '%s' --storage %s --get-raw-message %s 2>/dev/null", dev, st, id))
                    if h_raw then
                        local raw_pdu = (h_raw:read("*a") or ""):gsub("[^0-9A-Fa-f]", "")
                        h_raw:close()
                        if #raw_pdu >= 20 and (#raw_pdu % 2) == 0 then
                            local dec, dstat = decode_pdu(id, st, raw_pdu, nil)
                            if dstat == "ok" and dec then
                                table.insert(raw_messages, dec)
                                raw_decoded = true
                            elseif dstat == "skip_outbox" or dstat == "skip_status_report" then
                                raw_decoded = true
                            end
                        end
                    end
                    if not raw_decoded then
                        if tsv_only then
                            -- Fail closed in structured UTC mode: uqmi --get-message omits the SCTS timezone byte!
                            had_store_failure = true
                        else
                            local h_msg = io.popen(string.format("uqmi -s -t 2000 -d '%s' --storage %s --get-message %s 2>/dev/null", dev, st, id))
                            if h_msg then
                                local json_str = h_msg:read("*a") or ""
                                h_msg:close()
                                local obj = (ok_cj and cjson) and cjson.decode(json_str) or nil
                                if type(obj) == "table" and obj.sender then
                                    local body = ""
                                    if type(obj["ucs-2"]) == "string" and #obj["ucs-2"] > 0 then
                                        body = ucs2_to_utf8(obj["ucs-2"])
                                    elseif type(obj.text) == "string" then
                                        body = obj.text:gsub("\r", "")
                                    end
                                    local ts_val = tostring(obj.timestamp or "")
                                    table.insert(raw_messages, {
                                        id = tonumber(id), storage = st, sender = tostring(obj.sender):gsub("@", ""),
                                        timestamp = ts_val, utc_epoch = 0, body = body,
                                        ref = tonumber(obj.concat_ref),
                                        part = tonumber(obj.concat_part),
                                        parts = tonumber(obj.concat_parts)
                                    })
                                elseif json_str:find('"sender"') then
                                    local sender = json_str:match('"sender"%s*:%s*"([^"]*)"') or "Tong Dai"
                                    local ts = json_str:match('"timestamp"%s*:%s*"([^"]*)"') or ""
                                    local text = json_str:match('"text"%s*:%s*"([^"]*)"')
                                    local ucs2 = json_str:match('"ucs%-2"%s*:%s*"([^"]*)"')
                                    local ref = json_str:match('"concat_ref"%s*:%s*(%d+)')
                                    local part = json_str:match('"concat_part"%s*:%s*(%d+)')
                                    local parts = json_str:match('"concat_parts"%s*:%s*(%d+)')
                                    local body = ""
                                    if ucs2 and #ucs2 > 0 then body = ucs2_to_utf8(ucs2)
                                    elseif text then body = text:gsub("\\n", "\n"):gsub("\\r", ""):gsub('\\"', '"'):gsub("\\\\", "\\") end
                                    table.insert(raw_messages, {
                                        id = tonumber(id), storage = st, sender = sender:gsub("@", ""),
                                        timestamp = ts, utc_epoch = 0, body = body,
                                        ref = ref and tonumber(ref) or nil,
                                        part = part and tonumber(part) or nil,
                                        parts = parts and tonumber(parts) or nil
                                    })
                                else
                                    had_store_failure = true
                                end
                            else
                                had_store_failure = true
                            end
                        end
                    end
                end
            else
                had_store_failure = true
            end
        end
    end)
    if ok and listed_any_storage and not had_store_failure then
        local qmi_sys = resolve_sysfs_identity(dev) or ""
        local qmi_ic = ""
        local h_ic = io.popen(string.format("uqmi -s -t 1500 -d '%s' --get-iccid 2>/dev/null", dev))
        if h_ic then
            local ic_raw = h_ic:read("*a") or ""
            h_ic:close()
            qmi_ic = ic_raw:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d?%d?)") or ""
        end
        group_and_save(raw_messages, tsv_only, { backend = "qmi", modem_id = qmi_sys, iccid = qmi_ic })
        return true
    end
    return false
end

local function discover_supported_at_stores(fd)
    local q = send_raw_at(fd, "AT+CPMS=?", 2000) or ""
    if is_terminal_ok(q) and q:find("+CPMS:", 1, true) then
        local first_grp = q:match("%+CPMS:%s*%(([^%)]+)%)")
        if first_grp then
            local stores = {}
            local seen = {}
            for st in first_grp:gmatch('"([A-Za-z0-9]+)"') do
                local u = st:upper()
                if (u == "ME" or u == "SM") and not seen[u] then
                    seen[u] = true
                    stores[#stores + 1] = u
                end
            end
            -- Fibocom FM350-GL advertises only ("SM") in AT+CPMS=? while storing received SMS in "ME"! Probe "ME"/"SM" explicitly.
            for _, extra in ipairs({"ME", "SM"}) do
                if not seen[extra] then
                    local pr = send_raw_at(fd, string.format('AT+CPMS="%s","%s","%s"', extra, extra, extra), 1500) or ""
                    if is_terminal_ok(pr) and pr:find("+CPMS:", 1, true) then
                        seen[extra] = true
                        stores[#stores + 1] = extra
                    end
                end
            end
            if #stores > 0 then return stores end
        end
    end
    return nil
end

local function read_iccid_on_fd(fd)
    for _, cmd in ipairs({"AT+ICCID", "AT+QCCID", "AT+CCID"}) do
        local r = send_raw_at(fd, cmd, 1500) or ""
        if is_terminal_ok(r) then
            local ic = r:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d?%d?)")
            if ic and #ic >= 18 then return ic end
        end
    end
    return nil
end

local function read_imei_on_fd(fd)
    for _, cmd in ipairs({"AT+CGSN", "AT+GSN"}) do
        local r = send_raw_at(fd, cmd, 1500) or ""
        if is_terminal_ok(r) then
            local im = r:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d)")
            if im and #im == 15 then return im end
        end
    end
    return nil
end

local function read_at_sms(port, tsv_only, expect_iccid, expect_sysfs)
    if not verify_port_sysfs(port, expect_sysfs) then
        return false, 79
    end
    local fd = open_at_fd(port)
    if not fd then
        if not tsv_only then write_inbox_json({}) end
        return false, 1
    end
    if not verify_fd_sysfs(fd, expect_sysfs) then
        fd:close()
        return false, 79
    end
    local live_sysfs = resolve_fd_sysfs(fd) or ""
    send_raw_at(fd, "ATE0", 1200)
    -- Verify SIM identity on the SAME open FD under the held AT lock!
    local live_ic = read_iccid_on_fd(fd) or ""
    if expect_iccid and #expect_iccid >= 10 then
        if live_ic ~= expect_iccid then
            fd:close()
            return false, 77
        end
    end
    local cmgf = send_raw_at(fd, "AT+CMGF=0", 1200)
    if not is_terminal_ok(cmgf) then
        fd:close()
        return false, 1
    end
    local stores = discover_supported_at_stores(fd)
    if not stores or #stores == 0 then
        fd:close()
        return false, 1
    end
    local raw_messages = {}
    local all_ok = true
    for _, st in ipairs(stores) do
        local cpms = send_raw_at(fd, string.format('AT+CPMS="%s","%s","%s"', st, st, st), 1500)
        if is_terminal_ok(cpms) then
            local cmgl = send_raw_at(fd, "AT+CMGL=4", 5000)
            if not is_terminal_ok(cmgl) then
                all_ok = false
            else
                local lines = {}
                for line in cmgl:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
                for i = 1, #lines do
                    if lines[i]:match("^%+CMGL:") then
                        local idx, stat, tpdu_len = lines[i]:match("^%+CMGL:%s*(%d+)%s*,%s*(%d+)%s*,[^,]*,%s*(%d+)%s*$")
                        if not idx or not lines[i + 1] or not lines[i + 1]:match("^[0-9A-Fa-f]+$") then
                            all_ok = false
                        else
                            local decoded, dstat = decode_pdu(idx, st, lines[i + 1], tonumber(tpdu_len))
                            if (stat == "0" or stat == "1") and dstat == "ok" and decoded then
                                raw_messages[#raw_messages + 1] = decoded
                            elseif (stat == "0" or stat == "1") and dstat == "skip_status_report" then
                                -- Positively identified SMS-STATUS-REPORT in inbox: skip cleanly
                            elseif (stat == "2" or stat == "3") and dstat == "skip_outbox" then
                                -- Stored outbox/draft SMS-SUBMIT record: skip cleanly without blocking renewal!
                            else
                                -- Malformed/truncated inbox PDU or status/MTI mismatch: fail closed!
                                all_ok = false
                            end
                        end
                    end
                end
            end
        else
            all_ok = false
        end
    end
    fd:close()
    if not all_ok then
        return false, 1
    end
    group_and_save(raw_messages, tsv_only, { backend = "at", modem_id = live_sysfs, iccid = live_ic })
    return true, 0
end

local function utf8_to_utf16_units(s)
    local units, i, len = {}, 1, #s
    while i <= len do
        local b1 = s:byte(i)
        local cp = b1
        if b1 >= 0xF0 and i + 3 <= len then
            local b2, b3, b4 = s:byte(i + 1, i + 3)
            cp = bor(lshift(band(b1, 0x07), 18), lshift(band(b2, 0x3F), 12), lshift(band(b3, 0x3F), 6), band(b4, 0x3F))
            i = i + 4
        elseif b1 >= 0xE0 and i + 2 <= len then
            local b2, b3 = s:byte(i + 1, i + 2)
            cp = bor(lshift(band(b1, 0x0F), 12), lshift(band(b2, 0x3F), 6), band(b3, 0x3F))
            i = i + 3
        elseif b1 >= 0xC0 and i + 1 <= len then
            local b2 = s:byte(i + 1)
            cp = bor(lshift(band(b1, 0x1F), 6), band(b2, 0x3F))
            i = i + 2
        else
            i = i + 1
        end
        if cp <= 0xFFFF then
            units[#units + 1] = cp
        elseif cp <= 0x10FFFF then
            local v = cp - 0x10000
            units[#units + 1] = 0xD800 + math.floor(v / 0x400)
            units[#units + 1] = 0xDC00 + (v % 0x400)
        end
    end
    return units
end

local function units_to_hex(units, s_idx, e_idx)
    local hex = {}
    for k = s_idx, e_idx do
        hex[#hex + 1] = string.format("%04X", units[k])
    end
    return table.concat(hex)
end

local function encode_tbcd(number)
    local clean = number:gsub("[^%d]", "")
    local digits = {}
    for c in clean:gmatch("%d") do digits[#digits + 1] = c end
    if #digits % 2 == 1 then digits[#digits + 1] = "F" end
    local out = {}
    for i = 1, #digits, 2 do
        out[#out + 1] = digits[i + 1] .. digits[i]
    end
    return #clean, (number:match("^%s*%+") and "91" or "81"), table.concat(out)
end

local function build_ucs2_pdus(dest, msg, no_udh)
    local units = utf8_to_utf16_units(msg)
    if #units == 0 then return {} end
    local da_len, da_type, da_hex = encode_tbcd(dest)
    local da_field = string.format("%02X%s%s", da_len, da_type, da_hex)
    if #units <= 70 then
        local udl = #units * 2
        return { string.format("001100%s0008B0%02X%s", da_field, udl, units_to_hex(units, 1, #units)) }
    end
    local max_u = no_udh and 70 or 67
    -- Concatenated UCS-2 UDH (max 67 units) or plain 70-unit fallback without splitting surrogates
    local chunks = {}
    local idx = 1
    while idx <= #units do
        local end_idx = math.min(#units, idx + max_u - 1)
        if end_idx < #units and units[end_idx] >= 0xD800 and units[end_idx] <= 0xDBFF and end_idx > idx then
            end_idx = end_idx - 1
        end
        chunks[#chunks + 1] = { idx, end_idx }
        idx = end_idx + 1
    end
    local addr = tonumber(tostring(chunks):match("0x(%x+)") or "0", 16) or 0
    local ref = (os.time() + addr) % 256
    local total = #chunks
    local pdus = {}
    for part = 1, total do
        local s_idx, e_idx = chunks[part][1], chunks[part][2]
        if no_udh then
            local udl = (e_idx - s_idx + 1) * 2
            pdus[#pdus + 1] = string.format("001100%s0008B0%02X%s", da_field, udl, units_to_hex(units, s_idx, e_idx))
        else
            local udl = 6 + (e_idx - s_idx + 1) * 2
            local udh = string.format("050003%02X%02X%02X", ref, total, part)
            pdus[#pdus + 1] = string.format("005100%s0008B0%02X%s%s", da_field, udl, udh, units_to_hex(units, s_idx, e_idx))
        end
    end
    return pdus
end

local function extract_at_error(resp)
    if not resp or #resp == 0 then return "no response / timeout" end
    local cms = resp:match("(%+CMS ERROR:[^\r\n]+)")
    if cms then return cms end
    local cme = resp:match("(%+CME ERROR:[^\r\n]+)")
    if cme then return cme end
    if resp:find("ERROR") then return "AT ERROR" end
    return resp:gsub("[\r\n]+", " "):sub(1, 120)
end

local function is_valid_cmgs_line(ln)
    -- 3GPP TS 27.005 §§3.5.1 & 4.3: +CMGS: <mr> (0..255) OR +CMGS: <mr>,<even-hex-ackpdu> OR +CMGS: <mr>,"YY/MM/DD,HH:MM:SS±ZZ"
    local mr_only = ln:match("^%+CMGS:%s*(%d+)$")
    if mr_only then
        local mr = tonumber(mr_only)
        return (mr ~= nil and mr >= 0 and mr <= 255)
    end
    local mr_h, hex_ack = ln:match("^%+CMGS:%s*(%d+)%s*,%s*([0-9A-Fa-f]+)$")
    if mr_h and hex_ack then
        local mr = tonumber(mr_h)
        if mr and mr >= 0 and mr <= 255 and (#hex_ack >= 2) and (#hex_ack % 2 == 0) then return true end
        return false
    end
    local mr_s, yy, mo, dd, hh, mi, ss, tz = ln:match('^%+CMGS:%s*(%d+)%s*,%s*"(%d%d)/(%d%d)/(%d%d),(%d%d):(%d%d):(%d%d)[%+%-](%d%d)"$')
    if mr_s and yy then
        local mr = tonumber(mr_s)
        yy, mo, dd, hh, mi, ss, tz = tonumber(yy), tonumber(mo), tonumber(dd), tonumber(hh), tonumber(mi), tonumber(ss), tonumber(tz)
        local max_d = days_in_month(2000 + yy, mo)
        if mr and mr >= 0 and mr <= 255 and mo >= 1 and mo <= 12 and dd >= 1 and dd <= max_d and hh <= 23 and mi <= 59 and ss <= 59 and tz <= 96 then
            return true
        end
    end
    return false
end

local function is_ambiguous_cms_error(ln)
    -- 3GPP TS 27.005 §3.2.5: 332 (network timeout) & 500 (unknown error) leave acceptance unknown -> MUST be uncertain!
    local code = ln:match("^%+CMS ERROR:%s*(%d+)%s*$")
    if code == "332" or code == "500" then return true end
    local lo = ln:lower()
    if lo:find("network timeout", 1, true) or lo:find("unknown error", 1, true) then return true end
    return false
end

local function classify_cmgs_response(res)
    if type(res) ~= "string" or #res == 0 then return "uncertain" end
    -- Require complete line termination so truncated/partial responses are ALWAYS uncertain
    if not has_terminal_at_result(res) then return "uncertain" end
    local norm = res:gsub("\r\n", "\n"):gsub("\r", "\n")
    local lines = {}
    for line in norm:gmatch("[^\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if #t > 0 then lines[#lines + 1] = t end
    end
    if #lines == 0 then return "uncertain" end
    local cmgs_pos, ok_pos, err_pos, term_cnt, non_term_other = nil, nil, nil, 0, false
    for idx, ln in ipairs(lines) do
        if ln:match("^%+CMG") then
            if not is_valid_cmgs_line(ln) then
                return "uncertain"
            end
            if cmgs_pos then return "uncertain" end
            cmgs_pos = idx
        elseif ln == "OK" then
            term_cnt = term_cnt + 1
            ok_pos = idx
        elseif ln == "ERROR" or ln:match("^%+CMS ERROR:%s*[^%s].*$") or ln:match("^%+CME ERROR:%s*[^%s].*$") then
            if is_ambiguous_cms_error(ln) then return "uncertain" end
            term_cnt = term_cnt + 1
            err_pos = idx
        else
            non_term_other = true
        end
    end
    -- Exactly ONE terminal result at the very end; strict ordering & zero unexpected lines on error!
    if term_cnt ~= 1 then return "uncertain" end
    if cmgs_pos and ok_pos == #lines and not err_pos and cmgs_pos < ok_pos then
        return "ok"
    end
    if (not cmgs_pos) and (not ok_pos) and (not non_term_other) and err_pos == #lines then
        return "error"
    end
    return "uncertain"
end

local function send_text_sms_fd(fd, dest, msg, expect_iccid, deadline_ep)
    if not is_terminal_ok(send_raw_at(fd, "AT+CMGF=1", 1500)) then
        return false, "CMGF=1 failed", false, false, false, 0
    end
    send_raw_at(fd, 'AT+CSCS="GSM"', 1500)
    -- Re-verify SIM identity on the SAME open FD immediately before EACH CMGS attempt!
    if expect_iccid and #expect_iccid >= 10 then
        local live_ic = read_iccid_on_fd(fd)
        if live_ic ~= expect_iccid then
            return false, "iccid mismatch before CMGS", false, false, true, 0
        end
    end
    if deadline_ep and deadline_ep > 0 and os.time() >= (deadline_ep - 2) then
        return false, "deadline exceeded before CMGS", false, true, false, 0
    end
    local p_resp = send_raw_at(fd, string.format('AT+CMGS="%s"', dest), 4000, true)
    if not p_resp:find(">") then return false, p_resp, false, false, false, 0 end
    local body = (msg or ""):gsub("[\26\27]", "")
    -- Arm kernel-enforced pre-Ctrl-Z SIGKILL watchdog so even process suspension cannot write Ctrl-Z past deadline_ep!
    local wd = start_deadline_watchdog(fd, deadline_ep)
    if wd == false then
        clear_stuck_prompt(fd)
        return false, "deadline watchdog/cutoff before body write", false, true, false, 0
    end
    -- Write body FIRST with deadline + watchdog liveness enforcement; Ctrl-Z has NOT been sent yet, so aborting with ESC is 100% safe!
    local bok, _, bexp = write_all_fd(fd, body, 3000, deadline_ep, wd)
    if not bok then
        disarm_deadline_watchdog(wd)
        clear_stuck_prompt(fd)
        if bexp then return false, "deadline exceeded during body write", false, true, false, 0 end
        return false, "body write failed before Ctrl-Z", false, false, false, 0
    end
    -- Strict cutoff + watchdog liveness + submission timestamp captured inside write_all_fd AT the exact successful 1-byte Ctrl-Z write!
    local zok, zany, zexp, sub_ts = write_all_fd(fd, "\26", 1500, deadline_ep, wd)
    disarm_deadline_watchdog(wd)
    if not zok then
        if zexp and not zany then
            clear_stuck_prompt(fd)
            return false, "deadline exceeded at Ctrl-Z", false, true, false, 0
        end
        if zany then
            write_all_fd(fd, "\27", 500)
            read_raw_until(fd, 1000)
        end
        return false, "ctrl-z write incomplete", true, false, false, sub_ts or 0
    end
    local res = read_raw_until(fd, 15000)
    local cls = classify_cmgs_response(res)
    local ok = (cls == "ok")
    local uncertain = (cls == "uncertain")
    if deadline_ep and deadline_ep > 0 and sub_ts and sub_ts >= deadline_ep then
        -- Never claim clean in-window success if Ctrl-Z completed at or past deadline_ep (strict < deadline_ep)!
        ok = false
        uncertain = true
    end
    if uncertain and (#res == 0 or has_stuck_prompt(res)) then
        clear_stuck_prompt(fd)
    end
    return ok, res, uncertain, false, false, sub_ts
end

local function send_raw_pdu_fd(fd, raw_pdu, expect_iccid, deadline_ep)
    local pdu = (raw_pdu or ""):gsub("%s+", ""):upper()
    if #pdu < 4 or #pdu % 2 ~= 0 or not pdu:match("^[0-9A-F]+$") then
        return false, "invalid PDU hex", false, false, false, 0
    end
    local smsc_len = tonumber(pdu:sub(1, 2), 16) or 0
    local tpdu_len = math.floor(#pdu / 2) - 1 - smsc_len
    if tpdu_len <= 0 then return false, "invalid PDU length", false, false, false, 0 end
    if not is_terminal_ok(send_raw_at(fd, "AT+CMGF=0", 1500)) then
        return false, "CMGF=0 failed", false, false, false, 0
    end
    if expect_iccid and #expect_iccid >= 10 then
        local live_ic = read_iccid_on_fd(fd)
        if live_ic ~= expect_iccid then
            return false, "iccid mismatch before CMGS", false, false, true, 0
        end
    end
    if deadline_ep and deadline_ep > 0 and os.time() >= (deadline_ep - 2) then
        return false, "deadline exceeded before CMGS", false, true, false, 0
    end
    local p_resp = send_raw_at(fd, string.format("AT+CMGS=%d", tpdu_len), 4000, true)
    if not p_resp:find(">") then return false, p_resp, false, false, false, 0 end
    local wd = start_deadline_watchdog(fd, deadline_ep)
    if wd == false then
        clear_stuck_prompt(fd)
        return false, "deadline watchdog/cutoff before pdu write", false, true, false, 0
    end
    -- Write PDU hex FIRST with deadline + watchdog liveness check; Ctrl-Z NOT sent yet so ESC cancel is 100% safe!
    local bok, _, bexp = write_all_fd(fd, pdu, 3000, deadline_ep, wd)
    if not bok then
        disarm_deadline_watchdog(wd)
        clear_stuck_prompt(fd)
        if bexp then return false, "deadline exceeded during pdu write", false, true, false, 0 end
        return false, "pdu write failed before Ctrl-Z", false, false, false, 0
    end
    local zok, zany, zexp, sub_ts = write_all_fd(fd, "\26", 1500, deadline_ep, wd)
    disarm_deadline_watchdog(wd)
    if not zok then
        if zexp and not zany then
            clear_stuck_prompt(fd)
            return false, "deadline exceeded at Ctrl-Z", false, true, false, 0
        end
        if zany then
            write_all_fd(fd, "\27", 500)
            read_raw_until(fd, 1000)
        end
        return false, "pdu ctrl-z write incomplete", true, false, false, sub_ts or 0
    end
    local res = read_raw_until(fd, 15000)
    local cls = classify_cmgs_response(res)
    local ok = (cls == "ok")
    local uncertain = (cls == "uncertain")
    if deadline_ep and deadline_ep > 0 and sub_ts and sub_ts >= deadline_ep then
        ok = false
        uncertain = true
    end
    if uncertain and (#res == 0 or has_stuck_prompt(res)) then
        clear_stuck_prompt(fd)
    end
    return ok, res, uncertain, false, false, sub_ts
end

local function retry_with_cgsms(fd, fn)
    local cgsms_cur = send_raw_at(fd, "AT+CGSMS?", 1200)
    local last_res = ""
    for _, dom in ipairs({"2", "3"}) do
        if not cgsms_cur:find("+CGSMS:%s*" .. dom) then
            local set_d = send_raw_at(fd, "AT+CGSMS=" .. dom, 1200)
            if is_terminal_ok(set_d) then
                local ok, res, unc, expired, ic_bad, sub_ts = fn()
                last_res = res
                if ok or unc or expired or ic_bad then return ok, res, unc, expired, ic_bad, sub_ts end
            end
        end
    end
    return false, last_res, false, false, false, 0
end

local function send_pdu_list(fd, pdus, allow_cgsms_retry, expect_iccid, deadline_ep)
    local ok, res, unc, expired, ic_bad, accepted, last_ts = false, "", false, false, false, 0, 0
    for idx, pdu in ipairs(pdus) do
        ok, res, unc, expired, ic_bad, last_ts = send_raw_pdu_fd(fd, pdu, expect_iccid, deadline_ep)
        if not ok and not unc and not expired and not ic_bad and allow_cgsms_retry and idx == 1 and accepted == 0 then
            local ok2, res2, unc2, exp2, ic2, ts2 = retry_with_cgsms(fd, function() return send_raw_pdu_fd(fd, pdu, expect_iccid, deadline_ep) end)
            if ok2 or unc2 or exp2 or ic2 or #res2 > 0 then ok, res, unc, expired, ic_bad, last_ts = ok2, res2, unc2, exp2, ic2, ts2 end
        end
        if ok then
            accepted = accepted + 1
        else
            if accepted > 0 then unc = true end
            break
        end
        if idx < #pdus then nixio.nanosleep(0, 350000000) end
    end
    return ok, res, unc, accepted, expired, ic_bad, last_ts
end

local function send_at_sms(port, dest, msg, expect_iccid, deadline_ep, expect_sysfs)
    dest = (dest or ""):gsub("[^%d%+]", "")
    if #dest == 0 or not msg or #msg == 0 then
        io.stderr:write("invalid target or empty message\n")
        return 2
    end
    if not verify_port_sysfs(port, expect_sysfs) then
        io.stderr:write("sysfs device identity mismatch\n")
        return 79
    end
    local fd = open_at_fd(port)
    if not fd then
        io.stderr:write("cannot open port " .. tostring(port) .. "\n")
        return 2
    end
    if not verify_fd_sysfs(fd, expect_sysfs) then
        fd:close()
        io.stderr:write("opened fd sysfs identity mismatch\n")
        return 79
    end
    local ate = send_raw_at(fd, "ATE0", 1200)
    if ate:find(">", 1, true) then
        clear_stuck_prompt(fd)
        send_raw_at(fd, "ATE0", 1200)
    end
    send_raw_at(fd, "AT+CMEE=2", 1200)
    local is_short_ascii = (not msg:find("[\128-\255]")) and (#msg <= 160)
    local ok, res, unc, expired, ic_bad, accepted, sub_ts = false, "", false, false, false, 0, 0

    if is_short_ascii then
        ok, res, unc, expired, ic_bad, sub_ts = send_text_sms_fd(fd, dest, msg, expect_iccid, deadline_ep)
        if not ok and not unc and not expired and not ic_bad then
            local ok2, res2, unc2, exp2, ic2, ts2 = retry_with_cgsms(fd, function() return send_text_sms_fd(fd, dest, msg, expect_iccid, deadline_ep) end)
            if ok2 or unc2 or exp2 or ic2 or #res2 > 0 then ok, res, unc, expired, ic_bad, sub_ts = ok2, res2, unc2, exp2, ic2, ts2 end
        end
    end

    if not ok and not unc and not expired and not ic_bad then
        local pdus = build_ucs2_pdus(dest, msg, false)
        if #pdus == 0 then
            fd:close()
            io.stderr:write("empty encoded payload\n")
            return 2
        end
        ok, res, unc, accepted, expired, ic_bad, sub_ts = send_pdu_list(fd, pdus, true, expect_iccid, deadline_ep)
        if not ok and not unc and not expired and not ic_bad and accepted == 0 and #pdus > 1 then
            local plain_pdus = build_ucs2_pdus(dest, msg, true)
            local ok_p, res_p, unc_p, _, exp_p, ic_p, ts_p = send_pdu_list(fd, plain_pdus, false, expect_iccid, deadline_ep)
            if ok_p or unc_p or exp_p or ic_p or #res_p > 0 then ok, res, unc, expired, ic_bad, sub_ts = ok_p, res_p, unc_p, exp_p, ic_p, ts_p end
        end
    end

    fd:close()
    if ok and sub_ts and sub_ts > 0 then
        local cmgs = res:match("(%+CMGS:[^\r\n]+)") or "OK"
        io.write("sms sent: " .. cmgs .. " ts=" .. tostring(sub_ts) .. "\n")
        return 0
    end
    if ic_bad and not unc then
        io.stderr:write("iccid mismatch at submit boundary (" .. port .. ")\n")
        return 77
    end
    if expired and not unc then
        io.stderr:write("sms aborted past deadline (" .. port .. ")\n")
        return 78
    end
    if unc or ok then
        io.stderr:write("sms uncertain (" .. port .. "): " .. extract_at_error(res) .. "\n")
        return 124
    end
    -- Exit 2 = provably safe to retry (pre-submit failure or clean terminal ERROR with 0 accepted)
    io.stderr:write("sms rejected (" .. port .. "): " .. extract_at_error(res) .. "\n")
    return 2
end

local function send_raw_pdu_cli(port, raw_pdu, expect_sysfs)
    if not verify_port_sysfs(port, expect_sysfs) then return 79 end
    local fd = open_at_fd(port)
    if not fd then
        io.stderr:write("cannot open port " .. tostring(port) .. "\n")
        return 2
    end
    if not verify_fd_sysfs(fd, expect_sysfs) then
        fd:close()
        return 79
    end
    local ate = send_raw_at(fd, "ATE0", 1200)
    if ate:find(">", 1, true) then
        clear_stuck_prompt(fd)
        send_raw_at(fd, "ATE0", 1200)
    end
    send_raw_at(fd, "AT+CMEE=2", 1200)
    local ok, res, unc = send_raw_pdu_fd(fd, raw_pdu, nil, nil)
    if not ok and not unc then
        local ok2, res2, unc2 = retry_with_cgsms(fd, function() return send_raw_pdu_fd(fd, raw_pdu, nil, nil) end)
        if ok2 or unc2 or #res2 > 0 then ok, res, unc = ok2, res2, unc2 end
    end
    fd:close()
    if ok then
        local cmgs = res:match("(%+CMGS:[^\r\n]+)") or "OK"
        io.write("pdu sent: " .. cmgs .. "\n")
        return 0
    end
    if unc then
        io.stderr:write("pdu uncertain (" .. port .. "): " .. extract_at_error(res) .. "\n")
        return 124
    end
    io.stderr:write("pdu rejected (" .. port .. "): " .. extract_at_error(res) .. "\n")
    return 2
end

-- Parse CLI arguments
local mode = "read"
local port_arg, at_cmd, sms_dest, sms_body, raw_pdu_hex, del_indices, del_storage, expect_iccid_arg, deadline_arg, expect_sysfs_arg, expect_imei_arg, expect_fp_arg
local i = 1
while i <= #arg do
    local a = arg[i]
    if a == "-p" or a == "-d" then port_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-iccid" then expect_iccid_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-sysfs" then expect_sysfs_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-imei" then expect_imei_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-fingerprint" then expect_fp_arg = arg[i + 1]; i = i + 2
    elseif a == "--deadline" then deadline_arg = tonumber(arg[i + 1]) or 0; i = i + 2
    elseif a == "--at" then mode = "at"; at_cmd = arg[i + 1]; i = i + 2
    elseif a == "--send" then mode = "send"; sms_dest = arg[i + 1]; sms_body = arg[i + 2]; i = i + 3
    elseif a == "--send-raw-pdu" then mode = "raw_pdu"; raw_pdu_hex = arg[i + 1]; i = i + 2
    elseif a == "--delete" then
        mode = "delete"
        del_indices = arg[i + 1]
        if arg[i + 2] and arg[i + 2]:sub(1, 1) ~= "-" then
            del_storage = arg[i + 2]
            i = i + 3
        else
            del_storage = ""
            i = i + 2
        end
    elseif a == "--delete-qmi" then
        mode = "delete_qmi"
        del_indices = arg[i + 1]
        if arg[i + 2] and arg[i + 2]:sub(1, 1) ~= "-" then
            del_storage = arg[i + 2]
            i = i + 3
        else
            del_storage = ""
            i = i + 2
        end
    elseif a == "--delete-all" then mode = "delete_all"; i = i + 1
    elseif a == "--read-tsv" then mode = "read_tsv"; i = i + 1
    elseif a == "--read" then mode = "read"; i = i + 1
    else i = i + 1 end
end

local function normalize_idx_csv(s)
    local nums = {}
    for tok in tostring(s or ""):gmatch("%d+") do nums[#nums + 1] = tonumber(tok) end
    table.sort(nums)
    local out = {}
    for _, n in ipairs(nums) do out[#out + 1] = tostring(n) end
    return table.concat(out, ","), nums
end

local function verify_at_store_fingerprint(fd, st, want_csv, want_fp)
    if not want_fp or #want_fp == 0 then return true end
    local cmgf = send_raw_at(fd, "AT+CMGF=0", 1200) or ""
    if not is_terminal_ok(cmgf) then return false end
    local cmgl = send_raw_at(fd, "AT+CMGL=4", 5000) or ""
    if not is_terminal_ok(cmgl) then return false end
    local raw_messages = {}
    local lines = {}
    for line in cmgl:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
    for k = 1, #lines do
        if lines[k]:match("^%+CMGL:") then
            local idx, stat, tpdu_len = lines[k]:match("^%+CMGL:%s*(%d+)%s*,%s*(%d+)%s*,[^,]*,%s*(%d+)%s*$")
            if idx and lines[k + 1] and lines[k + 1]:match("^[0-9A-Fa-f]+$") then
                local decoded, dstat = decode_pdu(idx, st, lines[k + 1], tonumber(tpdu_len))
                if (stat == "0" or stat == "1") and dstat == "ok" and decoded then
                    raw_messages[#raw_messages + 1] = decoded
                end
            end
        end
    end
    local grouped = group_messages(raw_messages)
    for _, m in ipairs(grouped) do
        local m_ids = {}
        for _, v in ipairs(m.ids or { m.id }) do m_ids[#m_ids + 1] = tostring(v) end
        local m_csv = normalize_idx_csv(table.concat(m_ids, ","))
        if m_csv == want_csv then
            local fp = compute_sms_fingerprint(st, m.sender, m.timestamp, m.body)
            if fp == want_fp then return true end
        end
    end
    return false
end

local at_port = nil
-- Never let QMI auto-selection override an explicitly specified AT port
local qmi_device = ((mode == "read" or mode == "read_tsv") and (not port_arg or #port_arg == 0)) and selected_qmi_device() or nil
if mode ~= "delete_qmi" and ((mode ~= "read" and mode ~= "read_tsv") or not qmi_device) then
    at_port = find_at_port(port_arg)
end

if mode == "at" then
    if not at_port or not at_cmd then os.exit(1) end
    if not verify_port_sysfs(at_port, expect_sysfs_arg) then os.exit(79) end
    local fd = open_at_fd(at_port)
    if not fd then os.exit(1) end
    if not verify_fd_sysfs(fd, expect_sysfs_arg) then fd:close(); os.exit(79) end
    if expect_imei_arg and #expect_imei_arg >= 15 then
        local im_resp = send_raw_at(fd, "AT+CGSN", 1500) or ""
        local live_im = im_resp:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d)") or ""
        if #live_im < 15 then
            local ati_resp = send_raw_at(fd, "ATI", 1500) or ""
            live_im = ati_resp:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d)") or ""
        end
        if live_im ~= expect_imei_arg then fd:close(); os.exit(79) end
    end
    local resp = send_raw_at(fd, at_cmd, 3000) or ""
    fd:close()
    -- Preserve raw framing & terminal status (never manufacture a trailing newline!)
    if #resp > 0 then io.write(resp) end
    -- Strict exit codes: 0 = single terminal OK, 3 = terminal ERROR/+CME/+CMS, 4 = incomplete, 1 = transport failure
    if is_terminal_ok(resp) then os.exit(0)
    elseif is_terminal_error(resp) then os.exit(3)
    elseif #resp > 0 then os.exit(4)
    else os.exit(1) end
elseif mode == "send" then
    if not at_port then os.exit(2) end
    os.exit(send_at_sms(at_port, sms_dest, sms_body, expect_iccid_arg, deadline_arg, expect_sysfs_arg))
elseif mode == "raw_pdu" then
    if not at_port then os.exit(2) end
    os.exit(send_raw_pdu_cli(at_port, raw_pdu_hex, expect_sysfs_arg))
elseif mode == "delete_qmi" then
    local qdev = (port_arg and #port_arg > 0) and port_arg or selected_qmi_device()
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") or not del_indices then os.exit(1) end
    local st_u = norm_store_code(del_storage)
    if st_u ~= "ME" and st_u ~= "SM" then os.exit(2) end
    local qst = (st_u == "SM") and "sim" or "me"
    if not verify_port_sysfs(qdev, expect_sysfs_arg) then os.exit(79) end
    -- Validate live SIM ICCID before QMI deletion whenever expected ICCID is supplied (fail closed on mismatch or unreadable SIM!)
    if expect_iccid_arg and #expect_iccid_arg >= 10 then
        local live_qic = ""
        local h_ic = io.popen(string.format("uqmi -s -t 2000 -d '%s' --get-iccid 2>/dev/null", qdev))
        if h_ic then
            local raw_ic = h_ic:read("*a") or ""
            h_ic:close()
            live_qic = raw_ic:gsub("[^0-9]", "")
        end
        if #live_qic < 10 then
            local h_ui = io.popen(string.format("uqmi -s -t 2000 -d '%s' --uim-get-sim-state 2>/dev/null", qdev))
            if h_ui then
                local raw_ui = h_ui:read("*a") or ""
                h_ui:close()
                local m_ic = raw_ui:match('"iccid"%s*:%s*"([0-9]+)"')
                if m_ic then live_qic = m_ic end
            end
        end
        if #live_qic < 10 or live_qic ~= expect_iccid_arg then os.exit(77) end
    end
    local want_csv, want_nums = normalize_idx_csv(del_indices)
    if #want_nums == 0 then os.exit(2) end
    if expect_fp_arg and #expect_fp_arg > 0 then
        local raw_q = {}
        for _, idn in ipairs(want_nums) do
            local decoded_one = false
            local h_raw = io.popen(string.format("uqmi -s -t 2000 -d '%s' --storage %s --get-raw-message %d 2>/dev/null", qdev, qst, idn))
            if h_raw then
                local raw_pdu = (h_raw:read("*a") or ""):gsub("[^0-9A-Fa-f]", "")
                h_raw:close()
                if #raw_pdu >= 20 and (#raw_pdu % 2) == 0 then
                    local dec, dstat = decode_pdu(tostring(idn), st_u, raw_pdu, nil)
                    if dstat == "ok" and dec then raw_q[#raw_q + 1] = dec; decoded_one = true end
                end
            end
            if not decoded_one then
                local h_msg = io.popen(string.format("uqmi -s -t 2000 -d '%s' --storage %s --get-message %d 2>/dev/null", qdev, qst, idn))
                if h_msg then
                    local jstr = h_msg:read("*a") or ""
                    h_msg:close()
                    local sender = jstr:match('"sender"%s*:%s*"([^"]*)"')
                    if sender then
                        local ts = jstr:match('"timestamp"%s*:%s*"([^"]*)"') or ""
                        local text = jstr:match('"text"%s*:%s*"([^"]*)"')
                        local ucs2 = jstr:match('"ucs%-2"%s*:%s*"([^"]*)"')
                        local ref = jstr:match('"concat_ref"%s*:%s*(%d+)')
                        local part = jstr:match('"concat_part"%s*:%s*(%d+)')
                        local parts = jstr:match('"concat_parts"%s*:%s*(%d+)')
                        local body = ""
                        if ucs2 and #ucs2 > 0 then body = ucs2_to_utf8(ucs2)
                        elseif text then body = text:gsub("\\n", "\n"):gsub("\\r", ""):gsub('\\"', '"'):gsub("\\\\", "\\") end
                        raw_q[#raw_q + 1] = { id = idn, storage = st_u, sender = sender:gsub("@", ""), timestamp = ts, utc_epoch = 0, body = body, ref = ref and tonumber(ref) or nil, part = part and tonumber(part) or nil, parts = parts and tonumber(parts) or nil }
                    end
                end
            end
        end
        local fp_ok = false
        for _, m in ipairs(group_messages(raw_q)) do
            local m_ids = {}
            for _, v in ipairs(m.ids or { m.id }) do m_ids[#m_ids + 1] = tostring(v) end
            if normalize_idx_csv(table.concat(m_ids, ",")) == want_csv and compute_sms_fingerprint(st_u, m.sender, m.timestamp, m.body) == expect_fp_arg then
                fp_ok = true
                break
            end
        end
        if not fp_ok then os.exit(76) end
    end
    if not verify_port_sysfs(qdev, expect_sysfs_arg) then os.exit(79) end
    local del_ok = true
    for _, idn in ipairs(want_nums) do
        local rc_d = os.execute(string.format("uqmi -s -t 2500 -d '%s' --storage %s --delete-message %d >/dev/null 2>&1", qdev, qst, idn))
        if rc_d ~= 0 and rc_d ~= true then del_ok = false end
    end
    os.exit(del_ok and 0 or 1)
elseif mode == "delete" then
    if not at_port or not del_indices then os.exit(1) end
    local st = norm_store_code(del_storage)
    if st ~= "SM" and st ~= "ME" then os.exit(2) end
    if not verify_port_sysfs(at_port, expect_sysfs_arg) then os.exit(79) end
    local fd = open_at_fd(at_port)
    if not fd then os.exit(1) end
    if not verify_fd_sysfs(fd, expect_sysfs_arg) then fd:close(); os.exit(79) end
    if expect_iccid_arg and #expect_iccid_arg >= 10 then
        if read_iccid_on_fd(fd) ~= expect_iccid_arg then fd:close(); os.exit(77) end
    end
    local cpms_resp = send_raw_at(fd, string.format('AT+CPMS="%s","%s","%s"', st, st, st), 1500) or ""
    if not is_terminal_ok(cpms_resp) then
        fd:close()
        os.exit(1)
    end
    local want_csv, want_nums = normalize_idx_csv(del_indices)
    if #want_nums == 0 then fd:close(); os.exit(2) end
    if not verify_at_store_fingerprint(fd, st, want_csv, expect_fp_arg) then
        fd:close()
        os.exit(76)
    end
    local deleted_any, had_err = false, false
    for _, idx in ipairs(want_nums) do
        if not verify_fd_sysfs(fd, expect_sysfs_arg) then fd:close(); os.exit(79) end
        local r = send_raw_at(fd, "AT+CMGD=" .. tostring(idx), 2000) or ""
        if is_terminal_ok(r) then
            deleted_any = true
        else
            had_err = true
        end
    end
    fd:close()
    os.exit((deleted_any and not had_err) and 0 or 1)
elseif mode == "delete_all" then
    if not at_port then os.exit(1) end
    -- Revalidate physical sysfs identity + hardware IMEI INSIDE the held AT lock on the opened FD instance!
    if not verify_port_sysfs(at_port, expect_sysfs_arg) then os.exit(79) end
    local fd = open_at_fd(at_port)
    if not fd then os.exit(1) end
    if not verify_fd_sysfs(fd, expect_sysfs_arg) then fd:close(); os.exit(79) end
    if expect_imei_arg and #expect_imei_arg == 15 then
        local live_imei = read_imei_on_fd(fd)
        if live_imei ~= expect_imei_arg then
            fd:close()
            os.exit(79)
        end
    end
    local stores = discover_supported_at_stores(fd)
    if not stores or #stores == 0 then
        fd:close()
        os.exit(1)
    end
    local all_ok = true
    for _, st in ipairs(stores) do
        local cpms_resp = send_raw_at(fd, string.format('AT+CPMS="%s","%s","%s"', st, st, st), 1500) or ""
        if is_terminal_ok(cpms_resp) then
            local r = send_raw_at(fd, "AT+CMGD=1,4", 3000) or ""
            if not is_terminal_ok(r) then
                all_ok = false
            end
        else
            all_ok = false
        end
    end
    fd:close()
    -- Caller clears /tmp/sms_inbox.json ONLY after both AT stores and any ModemManager sweep succeed!
    os.exit(all_ok and 0 or 1)
elseif mode == "read_tsv" then
    local ok_r, rc_r = false, 1
    if qmi_device then
        ok_r = read_qmi_sms(qmi_device, true)
        rc_r = ok_r and 0 or 1
    elseif at_port then
        ok_r, rc_r = read_at_sms(at_port, true, expect_iccid_arg, expect_sysfs_arg)
    end
    os.exit(ok_r and 0 or (rc_r or 1))
else
    if qmi_device then
        os.exit(read_qmi_sms(qmi_device, false) and 0 or 1)
    elseif at_port then
        local ok_r, rc_r = read_at_sms(at_port, false, expect_iccid_arg, expect_sysfs_arg)
        os.exit(ok_r and 0 or (rc_r or 1))
    else
        write_inbox_json({})
        os.exit(1)
    end
end
-- [/VERIFIED-GOLDEN]
