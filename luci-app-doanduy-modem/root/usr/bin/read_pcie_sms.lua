#!/usr/bin/lua
-- [VERIFIED-GOLDEN: part3-pcie-usb-pdu-sms-engine | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
-- DOANDUY 5G PCIe AT & SMS Engine (Raw POSIX WWAN FD + QMI WMS + PDU/UTF-8)
local nixio = require("nixio")

-- Ensure exclusive per-slot access via modem_lock_run (/var/lock/modem_at_{usb,pci}_<slot>.lock)
-- Bypass AT lock for QMI CTL release / MBIM close modes (they use per-endpoint QMI/MBIM flocks!)
local _is_ctl_release_mode = false
local _lock_port = nil
local _has_sep_lock_port = false
for _ai = 1, #arg do
    local _av = arg[_ai]
    if _av == "--ctl-release" or _av == "--mbim-close" or _av == "--wds-alloc" or _av == "--wds-start" or _av == "--wds-stop" or _av == "--qmi-gen" or _av == "--qmi-reconcile" or _av == "--wda-check" or _av == "--wda-set-qmap" then
        _is_ctl_release_mode = true
        break
    elseif (_av == "-p" or _av == "-d" or _av == "--port" or _av == "--lock-hint") and arg[_ai + 1] and #arg[_ai + 1] > 0 then
        _lock_port = arg[_ai + 1]
        _has_sep_lock_port = true
    elseif _av:sub(1, 3) == "-p=" or _av:sub(1, 3) == "-d=" then
        _lock_port = _av:sub(4)
    elseif _av:sub(1, 7) == "--port=" then
        _lock_port = _av:sub(8)
    elseif (_av:sub(1, 2) == "-p" or _av:sub(1, 2) == "-d") and _av:sub(3, 3) == "/" then
        _lock_port = _av:sub(3)
    elseif _av == "--fcc-unlock" and arg[_ai + 1] and #arg[_ai + 1] > 0 then
        _lock_port = _lock_port or arg[_ai + 1]
        _has_sep_lock_port = true
    end
end
if not _is_ctl_release_mode and os.getenv("_AT_FLOCKED") ~= "1" and os.getenv("_MODEM_AT_LOCKED") ~= "1" and nixio.fs.access("/usr/bin/modem_lock_run") then
    if not _lock_port or #_lock_port == 0 then
        if nixio.fs.access("/usr/bin/doanduy-modem-port") then
            local _qh = io.popen("/usr/bin/doanduy-modem-port qmi 2>/dev/null")
            if _qh then
                local _qp = (_qh:read("*l") or ""):gsub("%s+", "")
                _qh:close()
                if #_qp > 0 and nixio.fs.stat(_qp, "type") == "chr" then _lock_port = _qp end
            end
        end
        if not _lock_port or #_lock_port == 0 then
            local _mf = io.open("/tmp/master_sms_port", "r")
            if _mf then
                local _mp = (_mf:read("*l") or ""):gsub("%s+", "")
                _mf:close()
                if #_mp > 0 and nixio.fs.stat(_mp, "type") == "chr" then _lock_port = _mp end
            end
        end
    end
    if type(nixio.exec) == "function" then
        local _unpack = unpack or table.unpack
        local eargs = { "/usr/bin/lua", arg[0] }
        if _lock_port and #_lock_port > 0 and not _has_sep_lock_port then
            eargs[#eargs + 1] = "--lock-hint"
            eargs[#eargs + 1] = _lock_port
        end
        for i = 1, #arg do eargs[#eargs + 1] = arg[i] end
        nixio.exec("/usr/bin/modem_lock_run", _unpack(eargs))
    end
    local qargs = {}
    qargs[#qargs + 1] = "'" .. tostring(arg[0]):gsub("'", "'\\''") .. "'"
    if _lock_port and #_lock_port > 0 and not _has_sep_lock_port then
        qargs[#qargs + 1] = "'--lock-hint'"
        qargs[#qargs + 1] = "'" .. tostring(_lock_port):gsub("'", "'\\''") .. "'"
    end
    for i = 1, #arg do
        qargs[#qargs + 1] = "'" .. tostring(arg[i]):gsub("'", "'\\''") .. "'"
    end
    local rc = os.execute("_AT_FLOCKED=1 exec /usr/bin/modem_lock_run /usr/bin/lua " .. table.concat(qargs, " "))
    local code = (type(rc) == "number") and math.floor(rc / 256) or (rc == true and 0 or 1)
    if type(rc) == "number" and rc > 0 and code == 0 then code = 1 end
    os.exit(code)
end

local bit = nixio.bit
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local function str_id_eq(a, b, min_len)
    min_len = min_len or 1
    return type(a) == "string" and type(b) == "string" and #a >= min_len and #b >= min_len and a == b
end

local function is_valid_imei15(s)
    return type(s) == "string" and #s == 15 and s:match("^%d+$") ~= nil
end

local function norm_imei15(s)
    if type(s) ~= "string" then return nil end
    local d = s:match("(%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d)")
    if is_valid_imei15(d) then return d end
    return nil
end

-- P1-15: Pure integer centisecond reader from /proc/uptime (ignores idle field, returns nil on read/parse failure!)
local function read_mono_cs()
    local up_path = os.getenv("DOANDUY_UPTIME_FILE") or "/proc/uptime"
    local upf = io.open(up_path, "r")
    if not upf then return nil end
    local uline = upf:read("*l")
    upf:close()
    if type(uline) ~= "string" then return nil end
    local first = uline:match("^%s*([^%s]+)")
    if not first then return nil end
    local us, uc = first:match("^(%d+)%.(%d+)$")
    if not us then
        us = first:match("^(%d+)$")
        if not us then return nil end
        uc = "00"
    end
    local frac2 = (uc .. "00"):sub(1, 2)
    local sec_n = tonumber(us, 10)
    local cs_n = tonumber(frac2, 10)
    if not sec_n or not cs_n then return nil end
    return sec_n * 100 + cs_n
end

local function read_mono_ms()
    local cs = read_mono_cs()
    if not cs then return 0 end
    return cs * 10
end

local function read_boot_id()
    local bid_path = os.getenv("DOANDUY_BOOT_ID_FILE") or "/proc/sys/kernel/random/boot_id"
    local bf = io.open(bid_path, "r")
    if not bf then return "" end
    local line = bf:read("*l") or ""
    bf:close()
    return line:gsub("[%s|\r\n]+", "")
end

-- M4: Fail fast if daily_vip_renew.sh holds exclusive renewal or per-tty lease (BSD flock check)!
local function is_renew_tty_lease_blocked(port)
    if os.getenv("_DOANDUY_RENEW_OWNER") == "1" then return false end
    local lock_dir = os.getenv("WWAN_LOCK_DIR") or "/var/lock"
    local gpath = lock_dir .. "/doanduy_sms_renew.grace_until"
    local gst = nixio.fs.lstat(gpath)
    if gst then
        if gst.type == "lnk" then return true end
        local gf = io.open(gpath, "r")
        if not gf then return true end
        local gl = gf:read("*l") or ""
        gf:close()
        local gu = tonumber(gl:gsub("[^0-9]", ""), 10)
        if gu and gu > os.time() then return true end
    end
    local base = tostring(port or ""):match("([^/]+)$") or ""
    local owned_tty = os.getenv("_DOANDUY_TTY_LEASE_OWNED") or ""
    local checks = {}
    if base ~= "" and owned_tty ~= base then
        local tlk = lock_dir .. "/doanduy_tty_" .. base:gsub("[^A-Za-z0-9._-]", "_") .. ".lock"
        local tst = nixio.fs.lstat(tlk)
        if tst then
            if tst.type == "lnk" then return true end
            checks[#checks + 1] = { path = tlk, mode = "x" }
        end
    end
    local rlk = lock_dir .. "/doanduy_sms_renew.lock"
    local rst = nixio.fs.lstat(rlk)
    if rst then
        if rst.type == "lnk" then return true end
        checks[#checks + 1] = { path = rlk, mode = "s" }
    end
    if #checks == 0 then return false end
    if not nixio.fs.access("/bin/sh") then return true end
    for _, c in ipairs(checks) do
        local qpath = "'" .. c.path:gsub("'", "'\\''") .. "'"
        local rc = os.execute("/bin/sh -c 'command -v flock >/dev/null 2>&1 || exit 75; { command exec 3>>" .. qpath .. "; } 2>/dev/null || exit 75; flock -" .. c.mode .. " -n 3 2>/dev/null'")
        local code = (type(rc) == "number") and math.floor(rc / 256) or (rc == true and 0 or 1)
        if type(rc) == "number" and rc > 0 and code == 0 then code = 1 end
        if code ~= 0 then return true end
    end
    return false
end

local current_tty_cache = nil
local write_atomic_file

local function open_at_fd(port)
    current_tty_cache = nil
    if is_renew_tty_lease_blocked(port) then
        return nil, 75
    end
    if port:match("^/dev/tty[A-Za-z0-9_.-]+$") then
        local rc = os.execute(string.format("exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; timeout 3 stty -F '%s' 115200 raw -hupcl -echo -echoe -echok -echoctl -echoke -ixon -ixoff -crtscts -icrnl -onlcr 2>/dev/null", port))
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
                local rc2 = os.execute(string.format("exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; timeout 2 picocom --nolock --noreset --exit-after 100 -b 115200 -q '%s' </dev/null >/dev/null 2>&1", port))
                if (rc2 == 0 or rc2 == true) and cache_path then
                    write_atomic_file(cache_path, stamp .. "\n")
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

local function verify_port_sysfs_status(port, expect_sysfs)
    if not expect_sysfs or #expect_sysfs == 0 then return "ok" end
    local st = nixio.fs.stat(port)
    if not st or st.type ~= "chr" then return "absent" end
    local live = resolve_rdev_sysfs(st.rdev)
    if not live or #live == 0 then return "absent" end
    return (live == expect_sysfs) and "ok" or "mismatch"
end

local function verify_port_sysfs(port, expect_sysfs)
    return verify_port_sysfs_status(port, expect_sysfs) == "ok"
end

-- Bind physical sysfs verification to the OPENED kernel file descriptor instance (immune to /dev/ttyUSBx reuse races!)
local function resolve_fd_sysfs(fd)
    if not fd then return nil end
    local st = fd:stat()
    if not st or st.type ~= "chr" then return nil end
    return resolve_rdev_sysfs(st.rdev)
end

local function verify_fd_sysfs_status(fd, expect_sysfs)
    if not expect_sysfs or #expect_sysfs == 0 then return "ok" end
    local live = resolve_fd_sysfs(fd)
    if not live or #live == 0 then return "absent" end
    return (live == expect_sysfs) and "ok" or "mismatch"
end

local function verify_fd_sysfs(fd, expect_sysfs)
    return verify_fd_sysfs_status(fd, expect_sysfs) == "ok"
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

local function is_unsolicited_urc_line(ln)
    if not ln or #ln == 0 then return false end
    if ln:match("^%+CNEMIU:") or ln:match("^%+CEREG:") or ln:match("^%+CREG:") or ln:match("^%+CGREG:") or ln:match("^%+C5GREG:") then
        return true
    end
    if ln:match("^%+CMTI:") or ln:match("^%+CDSI:") or ln:match("^%+CGEV:") or ln:match("^%+QIND:") or ln:match("^%+CTZV:") or ln:match("^%+CTZE:") or ln:match("^%+NITZ:") then
        return true
    end
    if ln == "RING" or ln == "RDY" or ln == "+CFUN: 1" or ln == "+CPIN: READY" or ln == "Call Ready" or ln == "SMS Ready" then
        return true
    end
    return false
end

local function split_solicited_lines(full)
    local norm = full:gsub("\r\n", "\n"):gsub("\r", "\n")
    local lines = {}
    for line in norm:gmatch("[^\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if #t > 0 and not is_unsolicited_urc_line(t) then
            lines[#lines + 1] = t
        end
    end
    return lines
end

local function cmd_allows_connect(cmd)
    if type(cmd) ~= "string" or #cmd == 0 then return false end
    local u = cmd:upper():match("^%s*(.-)%s*$") or ""
    if u == "AT+CGDATA" or (u:match("^AT%+CGDATA%s*=") and not u:match("^AT%+CGDATA%s*=%?")) then
        return true
    end
    if (u:match(";%s*%+CGDATA%s*=") and not u:match(";%s*%+CGDATA%s*=%?")) or u:match(";%s*%+CGDATA$") then
        return true
    end
    if u:match("^ATD[%*#%dTPW,;]") or u == "ATD" then return true end
    if u:match("^ATO%d*$") then return true end
    if u == "ATA" then return true end
    return false
end

local function is_terminal_at_ok_line(ln, allow_connect)
    if ln == "OK" then return true end
    if allow_connect == true and type(ln) == "string" then
        if ln == "CONNECT" or ln:match("^CONNECT%s+%S") ~= nil then
            return true
        end
    end
    return false
end

local function has_terminal_at_result(full, allow_connect)
    if type(full) ~= "string" or #full == 0 then return false end
    -- Require complete line termination (\r or \n) so partial chunks like "+CMS ERROR:" NEVER terminate reading early!
    local tail_ch = full:sub(-1)
    if tail_ch ~= "\n" and tail_ch ~= "\r" then return false end
    local lines = split_solicited_lines(full)
    local last_line = lines[#lines]
    if not last_line then return false end
    if is_terminal_at_ok_line(last_line, allow_connect) then return true end
    return is_terminal_at_error_line(last_line)
end

local function is_terminal_error(full, allow_connect)
    if not has_terminal_at_result(full, allow_connect) then return false end
    local lines = split_solicited_lines(full)
    if #lines == 0 or not is_terminal_at_error_line(lines[#lines]) then return false end
    -- Reject mixed responses (e.g. OK/CONNECT followed by ERROR) so callers treat them as ambiguous (rc=4) instead of clean error (rc=3)!
    for i = 1, #lines - 1 do
        if is_terminal_at_ok_line(lines[i], allow_connect) then return false end
    end
    return true
end

local function is_terminal_ok(full, allow_connect)
    if not has_terminal_at_result(full, allow_connect) then return false end
    local lines = split_solicited_lines(full)
    if #lines == 0 then return false end
    local term_cnt = 0
    for _, ln in ipairs(lines) do
        if is_terminal_at_ok_line(ln, allow_connect) or is_terminal_at_error_line(ln) then
            term_cnt = term_cnt + 1
        end
    end
    return (term_cnt == 1 and is_terminal_at_ok_line(lines[#lines], allow_connect))
end

local function read_raw_until(fd, timeout_ms, wait_prompt, allow_connect)
    timeout_ms = timeout_ms or 2500
    local buf = {}
    local fds = {{fd = fd, events = nixio.poll_flags("in")}}
    local start_ms = read_mono_ms()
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
                if has_terminal_at_result(full, allow_connect) then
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
        if start_ms > 0 then
            local now_ms = read_mono_ms()
            if now_ms >= start_ms then
                elapsed = math.max(elapsed + step_ms, now_ms - start_ms)
            else
                elapsed = elapsed + step_ms
            end
        else
            elapsed = elapsed + step_ms
        end
    end
    return table.concat(buf)
end

local function has_stuck_prompt(resp)
    return type(resp) == "string" and (resp:match("[\r\n]>%s*$") ~= nil or resp:match("^>%s*$") ~= nil)
end

local function drain_rx_quiet(fd, quiet_ms, max_ms)
    if not fd then return false end
    quiet_ms = quiet_ms or 200
    max_ms = max_ms or 1000
    local ok_ev, ev_in = pcall(nixio.poll_flags, "in")
    local ev_err = 0
    local ok_em, em = pcall(nixio.poll_flags, "err", "hup", "nval")
    if ok_em and type(em) == "number" then ev_err = em end
    local fds = {{fd = fd, events = ok_ev and ev_in or nixio.poll_flags("in")}}
    local c = nixio.const or {}
    local eagain = c.EAGAIN or 11
    local ewould = c.EWOULDBLOCK or eagain
    local eintr = c.EINTR or 4
    local start_ms = read_mono_ms()
    local quiet_start_ms = start_ms
    local total_ms, total_bytes, quiet_acc, spurious = 0, 0, 0, 0
    while total_ms < max_ms and total_bytes < 65536 and quiet_acc < quiet_ms do
        local step = math.max(10, math.min(50, quiet_ms - quiet_acc))
        local ready, perr = nixio.poll(fds, step)
        if ready == nil then
            if perr ~= eintr then return false end
            if start_ms > 0 then
                local now_ms = read_mono_ms()
                if now_ms >= start_ms then total_ms = now_ms - start_ms end
            else
                spurious = spurious + 1
                if spurious > 200 then return false end
            end
        elseif ready == true or (type(ready) == "number" and ready > 0) then
            local chunk, rerr = fd:read(4096)
            if type(chunk) == "string" and #chunk > 0 then
                total_bytes = total_bytes + #chunk
                quiet_acc = 0
                spurious = 0
                if start_ms > 0 then
                    local now_ms = read_mono_ms()
                    quiet_start_ms = now_ms
                    if now_ms >= start_ms then total_ms = now_ms - start_ms end
                end
            elseif chunk == "" then
                return false
            elseif chunk == nil and rerr ~= eagain and rerr ~= ewould and rerr ~= eintr then
                return false
            else
                local rev = fds[1].revents or 0
                if ev_err ~= 0 and band(rev, ev_err) ~= 0 then
                    return false
                end
                spurious = spurious + 1
                if spurious > 200 then return false end
                pcall(nixio.nanosleep, 0, 10000000)
                if start_ms > 0 then
                    local now_ms = read_mono_ms()
                    if now_ms >= start_ms then total_ms = now_ms - start_ms end
                else
                    total_ms = total_ms + 10
                end
            end
        elseif ready == false then
            spurious = 0
            if start_ms > 0 then
                local now_ms = read_mono_ms()
                if now_ms >= quiet_start_ms then quiet_acc = now_ms - quiet_start_ms end
                if now_ms >= start_ms then total_ms = now_ms - start_ms else total_ms = total_ms + step end
            else
                quiet_acc = quiet_acc + step
                total_ms = total_ms + step
            end
        else
            return false
        end
    end
    return (quiet_acc >= quiet_ms)
end

local function clear_stuck_prompt(fd)
    if current_tty_cache then pcall(nixio.fs.unlink, current_tty_cache) end
    -- M2: Write single 0x1B (ESC) to abort any stuck '>' text-entry prompt, then drain to 200ms quiet!
    local wok = write_all_fd(fd, "\27", 500)
    local dok = drain_rx_quiet(fd, 200, 800)
    return (wok == true) and (dok == true)
end

local function send_raw_at(fd, cmd, timeout_ms, wait_prompt)
    local wok, wrote_any = write_all_fd(fd, cmd .. "\r", 2000)
    if not wok then return "", wrote_any end
    local allow_connect = (not wait_prompt) and cmd_allows_connect(cmd) or false
    local resp = read_raw_until(fd, timeout_ms, wait_prompt, allow_connect)
    if not wait_prompt and has_stuck_prompt(resp) and not has_terminal_at_result(resp, allow_connect) then
        if not clear_stuck_prompt(fd) then
            return resp, wrote_any
        end
        local wok2, wrote2 = write_all_fd(fd, cmd .. "\r", 2000)
        if wrote2 then wrote_any = true end
        if wok2 then
            resp = read_raw_until(fd, timeout_ms, false, allow_connect)
        end
    end
    return resp, wrote_any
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
        "Gosuncn", "Telit", "Thales", "Cinterion", "Foxconn", "Dell", "DW58", "DW59", "T77W", "T99W", "Air724", "OpenLuat"
    }) do
        if resp:find(kw, 1, true) then return 2 end
    end
    local clean = resp:gsub("\r", "")
    if clean == "OK" or clean:match("^OK\n") or clean:match("\nOK$") or clean:match("\nOK\n") then return 1 end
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
        "/dev/ttyUSB2", "/dev/ttyUSB3", "/dev/ttyUSB1", "/dev/ttyUSB0", "/dev/ttyACM2", "/dev/ttyACM1", "/dev/ttyACM0"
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
    local ok_fallback = nil
    for _, p in ipairs(candidates) do
        if nixio.fs.stat(p, "type") == "chr" then
            local s = probe_port_ati(p)
            if s >= 2 then return p end
            if s == 1 and not ok_fallback then ok_fallback = p end
        end
    end
    return ok_fallback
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
    if not cp or cp < 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
        return "\239\191\189" -- U+FFFD replacement character
    end
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor((cp % 4096) / 64), 0x80 + (cp % 64))
    else
        return string.char(
            0xF0 + math.floor(cp / 262144),
            0x80 + math.floor((cp % 262144) / 4096),
            0x80 + math.floor((cp % 4096) / 64),
            0x80 + (cp % 64)
        )
    end
end

local function ucs2_to_utf8(hex)
    if not hex or #hex < 4 then return hex or "" end
    local res = {}
    local i = 1
    while i <= #hex - 3 do
        local cp = tonumber(hex:sub(i, i + 3), 16)
        if cp then
            if cp >= 0xD800 and cp <= 0xDBFF then
                local cp2 = (i + 7 <= #hex) and tonumber(hex:sub(i + 4, i + 7), 16) or nil
                if cp2 and cp2 >= 0xDC00 and cp2 <= 0xDFFF then
                    local full_cp = 0x10000 + (cp - 0xD800) * 0x400 + (cp2 - 0xDC00)
                    res[#res + 1] = codepoint_utf8(full_cp)
                    i = i + 8
                else
                    res[#res + 1] = "\239\191\189"
                    i = i + 4
                end
            elseif cp >= 0xDC00 and cp <= 0xDFFF then
                res[#res + 1] = "\239\191\189"
                i = i + 4
            elseif cp > 0 then
                res[#res + 1] = codepoint_utf8(cp)
                i = i + 4
            else
                i = i + 4
            end
        else
            i = i + 4
        end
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
    y, m, d = tonumber(y, 10), tonumber(m, 10), tonumber(d, 10)
    H, M, S = tonumber(H, 10), tonumber(M, 10), tonumber(S, 10)
    tz_quarters = tonumber(tz_quarters, 10) or 0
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
        local q_abs = (tonumber(tzh, 10) or 0) * 4 + math.floor((tonumber(tzm, 10) or 0) / 15)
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
    local sca_len = bytes[pos]
    local sca_hex = ""
    if sca_len and sca_len > 0 and (pos + sca_len) <= #bytes then
        local sh = {}
        for j = pos + 1, pos + sca_len do sh[#sh + 1] = string.format("%02X", bytes[j]) end
        sca_hex = table.concat(sh)
    end
    pos = pos + 1 + sca_len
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
    local utc_epoch = ymdhms_to_utc_epoch(2000 + (tonumber(scts[1], 10) or 0), tonumber(scts[2], 10), tonumber(scts[3], 10), tonumber(scts[4], 10), tonumber(scts[5], 10), tonumber(scts[6], 10), tz_q)
    if not utc_epoch then return nil, "malformed" end

    local udl = bytes[pos]; pos = pos + 1
    local alphabet = 0
    if band(dcs, 0xC0) == 0x00 or band(dcs, 0xE0) == 0x40 or band(dcs, 0xF0) == 0xF0 then
        local enc = band(dcs, 0x0C)
        if enc == 0x04 then alphabet = 1
        elseif enc == 0x08 then alphabet = 2 end
    elseif band(dcs, 0xF0) == 0xE0 then
        -- ETSI TS 123 038: 1110xxxx Message Waiting Indication Group (Store Message, UCS-2)
        alphabet = 2
    end

    local rem_bytes = #bytes - pos + 1
    local req_bytes = (alphabet == 0) and math.ceil(udl * 7 / 8) or udl
    -- Reject truncated PDUs or non-0xFF garbage trailing bytes (allow standard 0xFF SIM record padding)
    if rem_bytes < req_bytes then return nil, "malformed" end
    if rem_bytes > req_bytes then
        for p_pad = pos + req_bytes, #bytes do
            if bytes[p_pad] ~= 0xFF then return nil, "malformed" end
        end
    end

    local ref, part, parts, udh_iei = nil, nil, nil, nil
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
                udh_iei = 0x00
                ref = bytes[p_ie + 2]
                parts = bytes[p_ie + 3]
                part = bytes[p_ie + 4]
            elseif iei == 0x08 and ielen == 4 then
                udh_iei = 0x08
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
        for j = start_u, end_u do
            local bv = bytes[j]
            if bv >= 32 and bv <= 126 then
                raw[#raw + 1] = string.char(bv)
            elseif bv == 9 or bv == 10 or bv == 13 then
                raw[#raw + 1] = string.char(bv)
            else
                raw[#raw + 1] = string.format("\\x%02X", bv)
            end
        end
        body = table.concat(raw)
    end

    return {
        id = tonumber(idx, 10) or 0,
        storage = storage,
        sender = (#sender > 0) and sender or "Tong Dai",
        timestamp = timestamp,
        utc_epoch = utc_epoch,
        body = body,
        ref = ref,
        part = part,
        parts = parts,
        sca = sca_hex,
        udh_iei = udh_iei,
        alphabet = alphabet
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
    if u == "MIXED" then return "MIXED" end
    return "UNKNOWN"
end

local function fmt_u32_hex(v)
    local n = math.floor(tonumber(v) or 0) % 4294967296
    if n < 0 then n = n + 4294967296 end
    local hi = math.floor(n / 65536)
    local lo = n - hi * 65536
    return string.format("%04x%04x", hi, lo)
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
    return fmt_u32_hex(h1) .. fmt_u32_hex(h2)
end

local _tmp_write_gen = 0

local function open_tmp_excl_nofollow(dst, mode_num)
    local pid = (nixio.getpid and nixio.getpid()) or 0
    local ok_nf, flags_nf = pcall(nixio.open_flags, "wronly", "creat", "excl", "nofollow")
    local flags = ok_nf and flags_nf or nixio.open_flags("wronly", "creat", "excl")
    for _ = 1, 32 do
        _tmp_write_gen = _tmp_write_gen + 1
        local tmp_path = string.format("%s.tmp.%d.%d", dst, pid, _tmp_write_gen)
        local f = nixio.open(tmp_path, flags, mode_num or "0600")
        if f then
            return f, tmp_path
        end
    end
    return nil, nil
end

local function write_payload_fd(f, payload)
    local pos, total = 1, #payload
    while pos <= total do
        local n = f:write(payload:sub(pos))
        if not n or n <= 0 then
            return false
        end
        pos = pos + n
    end
    return true
end

write_atomic_file = function(dst, payload)
    if type(dst) ~= "string" or #dst == 0 or type(payload) ~= "string" then return false end
    local f, tmp_path = open_tmp_excl_nofollow(dst, "0600")
    if not f then return false end
    local wok = write_payload_fd(f, payload)
    local cok = f:close()
    if wok and cok then
        local rok = nixio.fs.rename(tmp_path, dst)
        if not rok then
            pcall(nixio.fs.unlink, tmp_path)
            return false
        end
        return true
    end
    pcall(nixio.fs.unlink, tmp_path)
    return false
end

local function write_atomic_synced(dst, payload)
    if type(dst) ~= "string" or #dst == 0 or type(payload) ~= "string" then return false end
    local f, tmp_path = open_tmp_excl_nofollow(dst, "0600")
    if not f then return false end
    if not write_payload_fd(f, payload) then
        pcall(function() f:close() end)
        pcall(nixio.fs.unlink, tmp_path)
        return false
    end
    -- Fail closed if file fsync is unavailable or fails
    if type(f.sync) ~= "function" then
        pcall(function() f:close() end)
        pcall(nixio.fs.unlink, tmp_path)
        return false
    end
    local sr = f:sync()
    local sok = (sr ~= nil and sr ~= false)
    local cok = f:close()
    if not sok or not cok then
        pcall(nixio.fs.unlink, tmp_path)
        return false
    end
    local rok = nixio.fs.rename(tmp_path, dst)
    if not rok then
        pcall(nixio.fs.unlink, tmp_path)
        return false
    end
    -- Fail closed if opening or fsyncing the parent directory fails (required for crash-atomic rename visibility!)
    local parent_dir = dst:match("^(.*)/[^/]+$")
    if parent_dir == "" then parent_dir = "/" elseif not parent_dir then parent_dir = "." end
    local dfd = nixio.open(parent_dir, "r") or nixio.open(parent_dir, nixio.open_flags("rdonly"))
    if not dfd then return false end
    if type(dfd.sync) ~= "function" then
        pcall(function() dfd:close() end)
        return false
    end
    local dsr = dfd:sync()
    local dsok = (dsr ~= nil and dsr ~= false)
    local dcok = dfd:close()
    if not dsok or not dcok then return false end
    return true
end

local function unlink_atomic_synced(dst)
    if type(dst) ~= "string" or #dst == 0 then return false end
    if nixio.fs.stat(dst) then
        local uok = nixio.fs.unlink(dst)
        if not uok and nixio.fs.stat(dst) then return false end
    end
    local parent_dir = dst:match("^(.*)/[^/]+$")
    if parent_dir == "" then parent_dir = "/" elseif not parent_dir then parent_dir = "." end
    local dfd = nixio.open(parent_dir, "r") or nixio.open(parent_dir, nixio.open_flags("rdonly"))
    if not dfd or type(dfd.sync) ~= "function" then
        if dfd then pcall(function() dfd:close() end) end
        return false
    end
    local dsr = dfd:sync()
    local dsok = (dsr ~= nil and dsr ~= false)
    local dcok = dfd:close()
    return dsok and dcok and true or false
end

local function write_inbox_json(final_list, meta)
    meta = meta or {}
    local backend = tostring(meta.backend or "at")
    local modem_id = tostring(meta.modem_id or "")
    local iccid = tostring(meta.iccid or "")
    local imei = tostring(meta.imei or "")
    local iserial = tostring(meta.iserial or "")
    local transport_gen = tostring(meta.transport_gen or "")
    table.sort(final_list, function(a, b)
        local ta, tb = tonumber(a.utc_epoch, 10) or 0, tonumber(b.utc_epoch, 10) or 0
        if ta ~= tb then return ta > tb end
        return (tonumber(a.id, 10) or 0) > (tonumber(b.id, 10) or 0)
    end)
    local formatted = {}
    local msg_objs = {}
    for _, m in ipairs(final_list) do
        local st_code = norm_store_code(m.storage)
        local st_label = (st_code == "SM") and "[ THẺ SIM (SM) ]" or ((st_code == "ME") and "[ BỘ NHỚ MODEM (ME) ]" or ((st_code == "MIXED") and "[ ME + SM ]" or "[ KHO TỔNG HỢP (MT) ]"))
        local ids_list = m.ids
        if type(ids_list) ~= "table" or #ids_list == 0 then ids_list = { tonumber(m.id, 10) or 1 } end
        local id_strs = {}
        for _, v in ipairs(ids_list) do id_strs[#id_strs + 1] = tostring(v) end
        local idx_csv = table.concat(id_strs, ",")
        local fp = compute_sms_fingerprint(st_code, m.sender, m.timestamp, m.body)
        if backend == "mbim" then
            local ok_m, mqs_fp = pcall(require, "doanduy.mbim_qmi_sms")
            if ok_m and mqs_fp and type(mqs_fp.compute_raw_pdu_fingerprint) == "function" then
                local ritems = {}
                if type(m.raw_pdus) == "table" and #m.raw_pdus > 0 then
                    ritems = m.raw_pdus
                elseif m.raw_pdu then
                    ritems = { { index = tonumber(m.id, 10) or 0, pdu_hex = m.raw_pdu } }
                end
                if #ritems > 0 then
                    fp = mqs_fp.compute_raw_pdu_fingerprint(ritems)
                end
            end
        end
        local ps_json = ""
        if type(m.part_slots) == "table" and #m.part_slots > 0 then
            local p_items = {}
            for _, ps in ipairs(m.part_slots) do
                local ps_st = norm_store_code(ps.storage or st_code)
                local pfp = compute_sms_fingerprint(ps_st, ps.sender or m.sender, ps.timestamp or "", ps.body or "")
                if backend == "mbim" and ps.raw_pdu then
                    local ok_m2, mqs_fp2 = pcall(require, "doanduy.mbim_qmi_sms")
                    if ok_m2 and mqs_fp2 and type(mqs_fp2.compute_raw_pdu_fingerprint) == "function" then
                        pfp = mqs_fp2.compute_raw_pdu_fingerprint({ { index = tonumber(ps.id, 10) or 0, pdu_hex = ps.raw_pdu } })
                    end
                end
                p_items[#p_items + 1] = string.format(
                    '{"id":"%s","store":"%s","part":%d,"datetime":"%s","fingerprint":"%s","body":"%s"}',
                    json_esc_str(tostring(ps.id or "")),
                    json_esc_str(ps_st),
                    tonumber(ps.part, 10) or 0,
                    json_esc_str(ps.timestamp or ""),
                    json_esc_str(pfp),
                    json_esc_str(ps.body or "")
                )
            end
            ps_json = ',"part_slots":[' .. table.concat(p_items, ",") .. ']'
        end
        local miss_json = ""
        if type(m.missing_parts) == "table" and #m.missing_parts > 0 then
            local ms = {}
            for _, mp in ipairs(m.missing_parts) do ms[#ms + 1] = tostring(tonumber(mp, 10) or 0) end
            miss_json = string.format(',"parts_total":%d,"missing_parts":[%s]', tonumber(m.total_parts, 10) or 0, table.concat(ms, ","))
        end
        table.insert(formatted, string.format("%s\nMSG: %d\nFrom: %s\nDate/Time: %s\n%s",
            st_label, tonumber(m.id, 10) or 1, m.sender or "?", m.timestamp or "", m.body or ""))
        table.insert(msg_objs, string.format(
            '{"indices":"%s","store":"%s","backend":"%s","from":"%s","datetime":"%s","utc_epoch":%.0f,"body":"%s","fingerprint":"%s","loose_multipart":%s%s%s}',
            json_esc_str(idx_csv), json_esc_str(st_code), json_esc_str(backend),
            json_esc_str(m.sender or "?"), json_esc_str(m.timestamp or ""),
            math.floor(tonumber(m.utc_epoch, 10) or 0), json_esc_str(m.body or ""), json_esc_str(fp),
            m.loose_multipart and "true" or "false", ps_json, miss_json
        ))
    end
    local combined = (#formatted > 0) and table.concat(formatted, "\n\n") or "Hộp thư trống hoặc chưa có tin nhắn mới."
    local payload = '"' .. json_esc_str(combined) .. '"'
    local v2_payload = string.format(
        '{"version":2,"backend":"%s","modem_id":"%s","iccid":"%s","imei":"%s","iserial":"%s","transport_gen":"%s","fetched_at":%.0f,"formatted_text":%s,"messages":[%s]}',
        json_esc_str(backend), json_esc_str(modem_id), json_esc_str(iccid),
        json_esc_str(imei), json_esc_str(iserial), json_esc_str(transport_gen),
        math.floor(tonumber(os.time()) or 0), payload, table.concat(msg_objs, ",")
    )
    local v2_path = os.getenv("SMS_INBOX_V2_PATH") or "/tmp/sms_inbox_v2.json"
    local v1_path = os.getenv("SMS_INBOX_V1_PATH") or "/tmp/sms_inbox.json"
    local f2, tmp2 = open_tmp_excl_nofollow(v2_path, "0600")
    if not f2 then return nil, false end
    local ok2 = write_payload_fd(f2, v2_payload)
    local c2 = f2:close()
    if not ok2 or not c2 then
        pcall(nixio.fs.unlink, tmp2)
        return nil, false
    end
    -- Publish ONE canonical atomic structured inbox cache file (zero multi-rename split window!)
    if not nixio.fs.rename(tmp2, v2_path) then
        pcall(nixio.fs.unlink, tmp2)
        return nil, false
    end
    pcall(nixio.fs.unlink, v1_path)
    return formatted, true, v2_payload, payload
end

local function normalize_ts_14(ts)
    local d = tostring(ts or ""):gsub("[^0-9]", "")
    if #d >= 14 then return d:sub(1, 14) end
    if #d == 12 then return "20" .. d end
    return d
end

local function emit_inbox_tsv(final_list)
    table.sort(final_list, function(a, b)
        local ta, tb = tonumber(a.utc_epoch, 10) or 0, tonumber(b.utc_epoch, 10) or 0
        if ta ~= tb then return ta > tb end
        return (tonumber(a.id, 10) or 0) > (tonumber(b.id, 10) or 0)
    end)
    for _, m in ipairs(final_list) do
        local st = (m.storage == "sim" or m.storage == "SM") and "SM" or "ME"
        local id_s = tostring(m.id or 0) .. ":" .. st
        local ts_s = tostring(tonumber(m.utc_epoch, 10) or 0)
        local sender_s = tostring(m.sender or ""):gsub("[\r\n\t]+", " "):match("^%s*(.-)%s*$")
        local body_s = tostring(m.body or ""):gsub("[\r\n\t]+", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
        io.write(string.format("%s\t%s\t%s\t%s\n", id_s, ts_s, sender_s, body_s))
    end
end

local function group_messages(raw_messages)
    local buckets, bucket_order, final_list = {}, {}, {}
    for _, msg in ipairs(raw_messages) do
        local p_total = tonumber(msg.parts, 10) or 0
        if msg.ref and p_total > 1 then
            local key = table.concat({
                tostring(msg.sender or ""),
                tostring(msg.sca or ""),
                tostring(msg.udh_iei or ""),
                tostring(msg.alphabet or ""),
                tostring(msg.ref),
                tostring(p_total)
            }, "\31")
            if not buckets[key] then
                buckets[key] = {}
                bucket_order[#bucket_order + 1] = key
            end
            buckets[key][#buckets[key] + 1] = msg
        else
            table.insert(final_list, msg)
        end
    end
    -- Partition each strict (sender, smsc, udh_iei, alphabet, ref, total) bucket into time-clustered sessions
    -- (even across ME/SM overflow!) so multi-part SMS assemble cleanly for reading,
    -- while deletion uses explicit per-slot (store, id, fingerprint) verification!
    for _, key in ipairs(bucket_order) do
        local recs = buckets[key]
        table.sort(recs, function(a, b)
            local ea, eb = tonumber(a.utc_epoch, 10) or 0, tonumber(b.utc_epoch, 10) or 0
            if ea ~= eb then return ea < eb end
            local ta, tb = tostring(a.timestamp or ""), tostring(b.timestamp or "")
            if ta ~= tb then return ta < tb end
            return (tonumber(a.id, 10) or 0) < (tonumber(b.id, 10) or 0)
        end)
        local clusters = {}
        for _, msg in ipairs(recs) do
            local m_ep = tonumber(msg.utc_epoch, 10) or 0
            local m_min = tostring(msg.timestamp or ""):sub(1, 16)
            local cur = clusters[#clusters]
            local join = false
            if cur then
                if m_ep > 0 and cur.max_epoch > 0 then
                    if math.abs(m_ep - cur.max_epoch) <= 300 and math.abs(m_ep - cur.min_epoch) <= 600 then
                        join = true
                    end
                elseif m_ep == 0 and cur.max_epoch == 0 and #m_min >= 16 and m_min == cur.ts_min then
                    join = true
                end
            end
            if not join then
                cur = {
                    id = msg.id, storage = msg.storage or "me", stores_seen = {}, sender = msg.sender,
                    timestamp = msg.timestamp, utc_epoch = m_ep,
                    min_epoch = m_ep, max_epoch = m_ep, ts_min = m_min,
                    total_parts = tonumber(msg.parts, 10) or 0, parts = {}, ids = {}, raw_records = {},
                    ambiguous = false
                }
                clusters[#clusters + 1] = cur
            end
            cur.raw_records[#cur.raw_records + 1] = msg
            cur.stores_seen[norm_store_code(msg.storage)] = true
            if m_ep > 0 then
                if cur.min_epoch == 0 or m_ep < cur.min_epoch then cur.min_epoch = m_ep end
                if m_ep > cur.max_epoch then cur.max_epoch = m_ep end
            end
            local p_total = tonumber(msg.parts, 10) or 0
            local p_num = tonumber(msg.part, 10) or 0
            if p_num < 1 or p_num > p_total or p_total ~= cur.total_parts or cur.parts[p_num] ~= nil then
                cur.ambiguous = true
            else
                cur.parts[p_num] = msg.body
                cur.ids[#cur.ids + 1] = msg.id
            end
        end
        for _, g in ipairs(clusters) do
            if g.ambiguous then
                -- Refuse to merge colliding multipart references within the same time window: keep each segment separate!
                for _, rec in ipairs(g.raw_records) do
                    table.insert(final_list, {
                        id = rec.id,
                        ids = { tonumber(rec.id, 10) or 0 },
                        storage = rec.storage or g.storage,
                        sender = rec.sender,
                        timestamp = rec.timestamp,
                        utc_epoch = rec.utc_epoch,
                        body = rec.body,
                        raw_pdu = rec.raw_pdu,
                        ambiguous_multipart = true
                    })
                end
            else
                local full_body = {}
                local missing_parts = {}
                local tot_p = tonumber(g.total_parts, 10) or 0
                local max_p = tot_p > 16 and tot_p or 16
                for i = 1, max_p do
                    if g.parts[i] then
                        full_body[#full_body + 1] = g.parts[i]
                    elseif tot_p > 1 and i <= tot_p then
                        missing_parts[#missing_parts + 1] = i
                    end
                end
                local store_list = {}
                for sk, _ in pairs(g.stores_seen or {}) do
                    if sk ~= "UNKNOWN" then store_list[#store_list + 1] = sk end
                end
                local out_storage = (#store_list > 1) and "MIXED" or (store_list[1] or g.storage)
                table.sort(g.ids, function(a, b) return (tonumber(a, 10) or 0) < (tonumber(b, 10) or 0) end)
                -- Track per-slot part metadata (store + id + fingerprint) whenever multi-slot or cross-storage!
                local is_loose = (#g.ids > 1) or (#missing_parts > 0)
                local p_slots = {}
                local r_pdus = {}
                for _, rec in ipairs(g.raw_records) do
                    if rec.raw_pdu then
                        r_pdus[#r_pdus + 1] = { index = tonumber(rec.id, 10) or 0, pdu_hex = rec.raw_pdu }
                    end
                end
                if #g.raw_records > 1 or (#missing_parts > 0 and #g.raw_records >= 1) then
                    for _, rec in ipairs(g.raw_records) do
                        p_slots[#p_slots + 1] = {
                            id = tonumber(rec.id, 10) or 0,
                            storage = norm_store_code(rec.storage),
                            part = tonumber(rec.part, 10) or 0,
                            sender = rec.sender,
                            timestamp = rec.timestamp,
                            body = rec.body,
                            raw_pdu = rec.raw_pdu
                        }
                    end
                    table.sort(p_slots, function(a, b)
                        if a.part ~= b.part then return a.part < b.part end
                        return a.id < b.id
                    end)
                end
                table.insert(final_list, {
                    id = g.ids[1] or g.id or 1,
                    ids = g.ids,
                    storage = out_storage,
                    sender = g.sender,
                    timestamp = g.timestamp,
                    utc_epoch = g.utc_epoch,
                    body = table.concat(full_body),
                    loose_multipart = is_loose,
                    total_parts = tot_p,
                    missing_parts = missing_parts,
                    part_slots = p_slots,
                    raw_pdus = r_pdus
                })
            end
        end
    end
    for _, m in ipairs(final_list) do
        if type(m.ids) ~= "table" or #m.ids == 0 then
            m.ids = { tonumber(m.id, 10) or 0 }
        end
    end
    return final_list
end

local function group_and_save(raw_messages, tsv_only, meta)
    local final_list = group_messages(raw_messages)
    if tsv_only then
        emit_inbox_tsv(final_list)
        return final_list, true
    end
    return write_inbox_json(final_list, meta)
end

local function sysfs_slot_from_path(syspath)
    if type(syspath) ~= "string" or #syspath == 0 then return nil end
    local p = nixio.fs.realpath(syspath) or syspath
    while p and #p > 1 do
        if nixio.fs.access(p .. "/idVendor") and nixio.fs.access(p .. "/idProduct") then
            local base = p:match("([^/]+)$")
            if base then return "usb:" .. base end
        elseif nixio.fs.access(p .. "/vendor") and nixio.fs.access(p .. "/device") then
            local base = p:match("([^/]+)$")
            if base and base:match("^%x%x%x%x:%x%x:%x%x%.%x$") then return "pci:" .. base end
        end
        local parent = p:match("^(.*)/[^/]+$")
        if not parent or parent == p then break end
        p = parent
    end
    return nil
end

local function resolve_selector_slot(sel)
    if type(sel) ~= "string" or #sel == 0 then return nil end
    local lo = sel:lower()
    if lo == "auto" then return nil end
    if sel:match("^usb:") or sel:match("^pci:") then return sel end
    if sel:match("^/dev/") then
        local sp = resolve_sysfs_identity(sel)
        if sp then return sysfs_slot_from_path(sp) end
        local base = sel:match("([^/]+)$")
        if base then
            for _, cls in ipairs({ "usbmisc", "wwan", "mhi_uci", "tty" }) do
                local dp = nixio.fs.realpath(string.format("%s/class/%s/%s/device", SYSFS_ROOT, cls, base))
                if dp then return sysfs_slot_from_path(dp) end
            end
        end
        return nil
    end
    local np = nixio.fs.realpath(string.format("%s/class/net/%s/device", SYSFS_ROOT, sel))
    if np then return sysfs_slot_from_path(np) end
    return nil
end

local function qmi_read_sysfs_line(p)
    local f = io.open(p, "r")
    if not f then return "" end
    local v = f:read("*l") or ""
    f:close()
    return v:gsub("[%s|;\r\n]+", "")
end

local function qmi_read_usb_serial_encoded(p)
    local f = io.open(p, "rb")
    if not f then return "" end
    local v = f:read("*a") or ""
    f:close()
    if v:sub(-1) == "\n" then v = v:sub(1, -2) end
    return (v:gsub("([^%w%-_%.])", function(c) return string.format("%%%02X", c:byte()) end))
end

local function read_usb_iserial(live_sysfs)
    local p = nixio.fs.realpath(live_sysfs or "") or (live_sysfs or "")
    while p and #p > 1 do
        if nixio.fs.access(p .. "/idVendor") and nixio.fs.access(p .. "/idProduct") then
            return qmi_read_sysfs_line(p .. "/serial")
        elseif nixio.fs.access(p .. "/vendor") and nixio.fs.access(p .. "/device") then
            return ""
        end
        local parent = p:match("^(.*)/[^/]+$")
        if not parent or parent == p then break end
        p = parent
    end
    return ""
end

-- Add P1 #5: Bind QMI/AT hardware identity + transport generation!
local function qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    local bid = read_boot_id()
    local hw = ""
    local p = nixio.fs.realpath(live_sysfs or "") or (live_sysfs or "")
    while p and #p > 1 do
        if nixio.fs.access(p .. "/idVendor") and nixio.fs.access(p .. "/idProduct") then
            local port_id = (p:match("([^/]+)$") or ""):gsub("[|;\r\n%s]", "")
            local vid = qmi_read_sysfs_line(p .. "/idVendor")
            local pid = qmi_read_sysfs_line(p .. "/idProduct")
            local ser = qmi_read_usb_serial_encoded(p .. "/serial")
            local busn = qmi_read_sysfs_line(p .. "/busnum")
            local devn = qmi_read_sysfs_line(p .. "/devnum")
            hw = string.format("usb:%s:%s:%s:%s:%s:%s", port_id, vid, pid, ser, busn, devn)
            break
        elseif nixio.fs.access(p .. "/vendor") and nixio.fs.access(p .. "/device") then
            local bdf = (p:match("([^/]+)$") or ""):gsub("[|;\r\n%s]", "")
            if bdf:match("^%x%x%x%x:%x%x:%x%x%.%x$") then
                local ven = qmi_read_sysfs_line(p .. "/vendor")
                local dev = qmi_read_sysfs_line(p .. "/device")
                hw = string.format("pci:%s:%s:%s", bdf, ven, dev)
                break
            end
        end
        local parent = p:match("^(.*)/[^/]+$")
        if not parent or parent == p then break end
        p = parent
    end
    local st_fd = qfd and qfd:stat() or nil
    local st_p = qdev and nixio.fs.stat(qdev) or nil
    local rdev = (st_fd and st_fd.rdev) or (st_p and st_p.rdev) or 0
    local ino = (st_fd and st_fd.ino) or (st_p and st_p.ino) or 0
    local ctime = (st_fd and st_fd.ctime) or (st_p and st_p.ctime) or 0
    local clean_sys = tostring(live_sysfs or ""):gsub("[|;\r\n%s]", "")
    if #bid == 0 or #clean_sys == 0 or #hw == 0 then
        return string.format("v2:weak:%s:%s", (#bid > 0) and bid or "0", tostring(rdev))
    end
    return string.format("v3:b=%s;s=%s;h=%s;r=%s;i=%s;c=%s", bid, clean_sys, hw, tostring(rdev), tostring(ino), tostring(ctime))
end

local function qmi_v2_v3_strip_usb_serial(t)
    if type(t) ~= "string" then return nil end
    local body = t:match("^v[23]:(.*)$")
    if not body then return nil end
    local pre, port, vid, pid, _, bus, dev, post = body:match("^(b=[^;|%s]+;s=/sys/[^;|%s]+;h=usb:)([^:]+):(%x%x%x%x):(%x%x%x%x):(.*):(%d+):(%d+)(;r=%d+;i=%d+;c=%d+)$")
    if pre then
        return pre .. port .. ":" .. vid .. ":" .. pid .. ":*:" .. bus .. ":" .. dev .. post
    end
    return nil
end

local function qmi_gen_compare(expect_tgen, live_gen)
    if type(expect_tgen) ~= "string" or #expect_tgen == 0 or expect_tgen == "nil" then return "mismatch" end
    if type(live_gen) ~= "string" or #live_gen == 0 or live_gen == "nil" then return "mismatch" end
    if expect_tgen == live_gen then return "match" end
    local eb = expect_tgen:match("^v2:weak:([^:]+):") or expect_tgen:match("^v[23]:b=([^;]+);")
    local lb = live_gen:match("^v2:weak:([^:]+):") or live_gen:match("^v[23]:b=([^;]+);")
    if (expect_tgen:sub(1, 5) == "v2:b=" and live_gen:sub(1, 5) == "v3:b=") or (expect_tgen:sub(1, 5) == "v3:b=" and live_gen:sub(1, 5) == "v2:b=") then
        if eb and lb and eb ~= "0" and lb ~= "0" and eb ~= lb then return "mismatch" end
        local v2s = (expect_tgen:sub(1, 5) == "v2:b=") and expect_tgen or live_gen
        local v3s = (expect_tgen:sub(1, 5) == "v3:b=") and expect_tgen or live_gen
        if v2s:find(";h=pci:", 1, true) or v3s:find(";h=pci:", 1, true) then
            return (v3s:sub(4) == v2s:sub(4)) and "match" or "mismatch"
        end
        if not v3s:find("%", 1, true) then
            return (v3s:sub(4) == v2s:sub(4)) and "match" or "mismatch"
        end
        local s2, s3 = qmi_v2_v3_strip_usb_serial(v2s), qmi_v2_v3_strip_usb_serial(v3s)
        if s2 and s3 and s2 == s3 then return "unresolved" end
        return "mismatch"
    end
    if (expect_tgen:sub(1, 8) == "v2:weak:" or live_gen:sub(1, 8) == "v2:weak:") then
        if eb and lb and eb ~= "0" and lb ~= "0" and eb ~= lb then return "mismatch" end
        return "unresolved"
    end
    return "mismatch"
end

-- P1-10: Detect if a QMI endpoint is owned by an uncoordinated stock OpenWrt proto=qmi interface or active stock handoff/teardown!
-- Only proto=duydoan5g shares /var/lock/doanduy_qmi_<dev>.lock with Lua QMI; stock proto=qmi calls uqmi directly.
local function is_uncoordinated_stock_qmi(qdev, allow_prune)
    if type(qdev) ~= "string" or #qdev == 0 then return false end
    local tmp_dir = os.getenv("WWAN_TMP_DIR") or "/tmp"
    local qbase_safe = (qdev:match("([^/]+)$") or "qmi"):gsub("[^A-Za-z0-9._-]", "_")
    local hf = tmp_dir .. "/doanduy_qmi_handoff_" .. qbase_safe
    if nixio.fs.stat(hf) then
        local hfile = io.open(hf, "r")
        if hfile then
            local hline = hfile:read("*l") or ""
            hfile:close()
            local hpid, _, _, hst = hline:match("^(%d+)|([^|\r\n]*)|([^|\r\n]*)|?(%d*)")
            if hpid and nixio.fs.access("/proc/" .. hpid .. "/stat") then
                if hst and #hst > 0 then
                    local sf = io.open("/proc/" .. hpid .. "/stat", "r")
                    local sline = sf and (sf:read("*l") or "") or ""
                    if sf then sf:close() end
                    local cur_st = sline:match("^%d+%s+%(.*%)%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+(%d+)")
                    if cur_st == hst then return true end
                else
                    return true
                end
            elseif not hpid then
                return true
            end
        else
            return true
        end
    end
    local qreal = nixio.fs.realpath(qdev) or qdev
    local qbase = qdev:match("([^/]+)$") or ""
    -- Check /proc/*/cmdline for active uncoordinated stock uqmi / proto/qmi.sh processes targeting this device
    local pdir = nixio.fs.dir("/proc")
    if pdir then
        for pid in pdir do
            if pid:match("^%d+$") then
                local cf = io.open("/proc/" .. pid .. "/cmdline", "rb")
                if cf then
                    local raw_cmd = cf:read(1024) or ""
                    cf:close()
                    if #raw_cmd > 0 then
                        local cmd_s = raw_cmd:gsub("%z", " ")
                        local is_stock = (cmd_s:find("uqmi", 1, true) ~= nil) or (cmd_s:find("proto/qmi.sh", 1, true) ~= nil)
                        if is_stock and (cmd_s:find(qdev, 1, true) or (#qbase > 0 and cmd_s:find(qbase, 1, true))) then
                            return true
                        end
                    end
                end
            end
        end
    end
    local cfg_dir = os.getenv("DOANDUY_UCI_CFG_DIR") or "/etc/config"
    local f = io.open(cfg_dir .. "/network", "r")
    if not f then return false end
    local qslot = resolve_selector_slot(qdev)
    local in_iface = false
    local cur_proto, cur_disabled, cur_dev, cur_ifname = "", "", "", ""
    local function section_conflicts()
        if not in_iface then return false end
        if cur_proto ~= "qmi" or cur_disabled == "1" then return false end
        local d = (cur_dev ~= "" and cur_dev) or cur_ifname
        if d == "" or d:lower() == "auto" then return true end
        if d == qdev then return true end
        local dreal = nixio.fs.realpath(d) or d
        if dreal == qreal then return true end
        if qbase ~= "" and d:match("([^/]+)$") == qbase then return true end
        if qslot then
            local dslot = resolve_selector_slot(d)
            if dslot and dslot == qslot then return true end
        end
        return false
    end
    for raw in f:lines() do
        local line = raw:gsub("#.*$", ""):match("^%s*(.-)%s*$") or ""
        local sec_type = line:match("^config%s+([%w_%-]+)")
        if sec_type then
            if section_conflicts() then f:close(); return true end
            in_iface = (sec_type == "interface")
            cur_proto, cur_disabled, cur_dev, cur_ifname = "", "", "", ""
        elseif in_iface then
            local k, v = line:match("^option%s+([%w_%-]+)%s+['\"]([^'\"]*)['\"]")
            if not k then k, v = line:match("^option%s+([%w_%-]+)%s+(%S+)") end
            if k == "proto" then cur_proto = (v or ""):lower()
            elseif k == "disabled" then cur_disabled = v or ""
            elseif k == "device" then cur_dev = v or ""
            elseif k == "ifname" then cur_ifname = v or ""
            end
        end
    end
    f:close()
    return section_conflicts()
end

local function selected_qmi_device()
    if nixio.fs.access("/usr/bin/doanduy-modem-port") then
        local handle = io.popen("/usr/bin/doanduy-modem-port qmi 2>/dev/null")
        if not handle then return nil end
        local device = handle:read("*l")
        handle:close()
        if device and nixio.fs.stat(device, "type") == "chr" and not is_uncoordinated_stock_qmi(device) then
            return device
        end
        return nil
    end
    for _, device in ipairs({ "/dev/wwan0qmi0", "/dev/cdc-wdm0" }) do
        if nixio.fs.stat(device, "type") == "chr" and not is_uncoordinated_stock_qmi(device) then
            return device
        end
    end
end

-- read_qmi_sms is implemented below run_qmi_session using one pinned QMI FD & per-endpoint flock.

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

local function read_at_sms(port, tsv_only, expect_iccid, expect_sysfs, emit_rpc_json)
    if not verify_port_sysfs(port, expect_sysfs) then
        return false, 79
    end
    local fd, open_rc = open_at_fd(port)
    if not fd then
        if open_rc == 75 then return false, 75 end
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
        if not str_id_eq(live_ic, expect_iccid, 10) then
            fd:close()
            return false, 77
        end
    end
    local live_imei = read_imei_on_fd(fd) or ""
    local live_ser = read_usb_iserial(live_sysfs)
    local live_tgen = qmi_transport_gen_tag(fd, port, live_sysfs)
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
                            local decoded, dstat = decode_pdu(idx, st, lines[i + 1], tonumber(tpdu_len, 10))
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
    local meta = {
        backend = "at",
        modem_id = live_sysfs,
        iccid = live_ic,
        imei = live_imei,
        iserial = live_ser,
        transport_gen = live_tgen
    }
    local _, save_ok, v2_json, v1_json = group_and_save(raw_messages, tsv_only, meta)
    if not tsv_only and not save_ok then
        return false, 1
    end
    if emit_rpc_json and not tsv_only then
        io.write(string.format('{"success":true,"modem_id":"%s","imei":"%s","transport_gen":"%s","iserial":"%s","inbox_data":%s,"inbox":%s}\n',
            json_esc_str(meta.modem_id or ""), json_esc_str(meta.imei or ""),
            json_esc_str(meta.transport_gen or ""), json_esc_str(meta.iserial or ""),
            v2_json or "null", v1_json or '""'))
        io.stdout:flush()
    end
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
    if total > 255 then
        return nil, "sms message exceeds 255 concatenated segments"
    end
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
        local mr = tonumber(mr_only, 10)
        return (mr ~= nil and mr >= 0 and mr <= 255)
    end
    local mr_h, hex_ack = ln:match("^%+CMGS:%s*(%d+)%s*,%s*([0-9A-Fa-f]+)$")
    if mr_h and hex_ack then
        local mr = tonumber(mr_h, 10)
        if mr and mr >= 0 and mr <= 255 and (#hex_ack >= 2) and (#hex_ack % 2 == 0) then return true end
        return false
    end
    local mr_s, yy, mo, dd, hh, mi, ss, tz = ln:match('^%+CMGS:%s*(%d+)%s*,%s*"(%d%d)/(%d%d)/(%d%d),(%d%d):(%d%d):(%d%d)[%+%-](%d%d)"$')
    if mr_s and yy then
        local mr = tonumber(mr_s, 10)
        yy, mo, dd, hh, mi, ss, tz = tonumber(yy, 10), tonumber(mo, 10), tonumber(dd, 10), tonumber(hh, 10), tonumber(mi, 10), tonumber(ss, 10), tonumber(tz, 10)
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
    local lines = split_solicited_lines(res)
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

local function publish_cmgs_ack(expect_iccid, sub_ts, ack_ctx)
    local ack_sec, ack_usec = nil, nil
    if type(nixio.gettimeofday) == "function" then
        ack_sec, ack_usec = nixio.gettimeofday()
    end
    local ack_ts = ack_sec or os.time()
    local ack_msec = math.floor((ack_usec or 0) / 1000)
    local ack_mono_cs = read_mono_cs()
    local ack_boot_id = read_boot_id()
    if not ack_mono_cs then
        if type(ack_ctx) == "table" then ack_ctx.published = false end
        return false
    end
    -- P1-15: Stamp after real +CMGS match and round up by 2 full centisecond ticks (+20ms)!
    local anchor_cs = ack_mono_cs + 2
    local ack_mono_ms = anchor_cs * 10
    local published = true
    if type(ack_ctx) == "table" then
        ack_ctx.ack_ts = ack_ts
        ack_ctx.ack_msec = ack_msec
        ack_ctx.ack_mono_cs = ack_mono_cs
        ack_ctx.anchor_cs = anchor_cs
        ack_ctx.ack_mono_ms = ack_mono_ms
        ack_ctx.boot_id = ack_boot_id
        if ack_ctx.path and #ack_ctx.path > 0 then
            local payload = string.format("%s|%s|%s|%.0f|%.0f|%.0f|%.0f\n",
                tostring(expect_iccid or ""):gsub("[|\r\n]", ""),
                tostring(ack_ctx.tx_id or ""):gsub("[|\r\n]", ""),
                tostring(ack_boot_id or ""):gsub("[|\r\n]", ""),
                math.floor(tonumber(sub_ts, 10) or 0), math.floor(tonumber(ack_ts) or 0), math.floor(tonumber(ack_mono_ms) or 0), math.floor(tonumber(anchor_cs) or 0))
            published = write_atomic_synced(ack_ctx.path, payload)
        end
        ack_ctx.published = published
    end
    return published
end

-- M1/M2/M8: Drain rx, clear stuck '>' with ESC, pin ATE0 (prove echo off) + CMGF + CSCS before CMGS!
local function pin_at_sms_prologue(fd, is_pdu)
    if not drain_rx_quiet(fd, 200, 800) then
        return false, "initial rx drain did not reach quiet"
    end
    if not clear_stuck_prompt(fd) then
        return false, "clear stuck prompt / rx drain failed"
    end
    local echo_off = false
    for _ = 1, 2 do
        local r_ate = send_raw_at(fd, "ATE0", 1200)
        if is_terminal_ok(r_ate) then
            local r_at = send_raw_at(fd, "AT", 1200)
            if is_terminal_ok(r_at) and not r_at:find("AT", 1, true) then
                echo_off = true
                break
            end
        end
    end
    if not echo_off then return false, "ATE0 echo-off verification failed" end
    if is_pdu then
        if not is_terminal_ok(send_raw_at(fd, "AT+CMGF=0", 1500)) then
            return false, "CMGF=0 failed"
        end
    else
        if not is_terminal_ok(send_raw_at(fd, "AT+CMGF=1", 1500)) then
            return false, "CMGF=1 failed"
        end
        if not is_terminal_ok(send_raw_at(fd, 'AT+CSCS="GSM"', 1500)) then
            return false, 'CSCS="GSM" failed'
        end
    end
    return true, "ok"
end

local function send_text_sms_fd(fd, dest, msg, expect_iccid, deadline_ep, ack_ctx)
    local pok, perr = pin_at_sms_prologue(fd, false)
    if not pok then
        return false, perr, false, false, false, 0, true
    end
    -- M3: Re-verify SIM identity on the SAME open FD immediately before EACH CMGS attempt (string compare)!
    if expect_iccid and #expect_iccid >= 10 then
        local live_ic = read_iccid_on_fd(fd)
        if not str_id_eq(live_ic, expect_iccid, 10) then
            return false, "iccid mismatch before CMGS", false, false, true, 0, false
        end
    end
    if deadline_ep and deadline_ep > 0 and os.time() >= (deadline_ep - 2) then
        return false, "deadline exceeded before CMGS", false, true, false, 0, false
    end
    -- M1: Drain rx to 200ms quiet immediately before writing AT+CMGS so stale +CMGS cannot arm timer!
    if not drain_rx_quiet(fd, 200, 800) then
        return false, "pre-CMGS rx drain did not reach quiet", false, false, false, 0, true
    end
    local p_resp = send_raw_at(fd, string.format('AT+CMGS="%s"', dest), 4000, true)
    if not p_resp:find(">") then
        clear_stuck_prompt(fd)
        return false, p_resp, false, false, false, 0, false
    end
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
        clear_stuck_prompt(fd)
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
    -- Persist + fsync durable ACK receipt IMMEDIATELY upon classifying +CMGS + OK (BEFORE unwinding or closing port!)
    if ok and sub_ts and sub_ts > 0 then
        if not publish_cmgs_ack(expect_iccid, sub_ts, ack_ctx) then
            ok = false
            uncertain = true
        end
    end
    if not ok and (#res == 0 or has_stuck_prompt(res) or not has_terminal_at_result(res)) then
        clear_stuck_prompt(fd)
    end
    return ok, res, uncertain, false, false, sub_ts
end

local function send_raw_pdu_fd(fd, raw_pdu, expect_iccid, deadline_ep, ack_ctx)
    local pdu = (raw_pdu or ""):gsub("%s+", ""):upper()
    if #pdu < 4 or #pdu % 2 ~= 0 or not pdu:match("^[0-9A-F]+$") then
        return false, "invalid PDU hex", false, false, false, 0
    end
    local smsc_len = tonumber(pdu:sub(1, 2), 16) or 0
    local tpdu_len = math.floor(#pdu / 2) - 1 - smsc_len
    if tpdu_len <= 0 then return false, "invalid PDU length", false, false, false, 0 end
    local pok, perr = pin_at_sms_prologue(fd, true)
    if not pok then
        return false, perr, false, false, false, 0, true
    end
    if expect_iccid and #expect_iccid >= 10 then
        local live_ic = read_iccid_on_fd(fd)
        if not str_id_eq(live_ic, expect_iccid, 10) then
            return false, "iccid mismatch before CMGS", false, false, true, 0, false
        end
    end
    if deadline_ep and deadline_ep > 0 and os.time() >= (deadline_ep - 2) then
        return false, "deadline exceeded before CMGS", false, true, false, 0, false
    end
    if not drain_rx_quiet(fd, 200, 800) then
        return false, "pre-CMGS rx drain did not reach quiet", false, false, false, 0, true
    end
    local p_resp = send_raw_at(fd, string.format("AT+CMGS=%d", tpdu_len), 4000, true)
    if not p_resp:find(">") then
        clear_stuck_prompt(fd)
        return false, p_resp, false, false, false, 0, false
    end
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
        clear_stuck_prompt(fd)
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
    if ok and sub_ts and sub_ts > 0 then
        if not publish_cmgs_ack(expect_iccid, sub_ts, ack_ctx) then
            ok = false
            uncertain = true
        end
    end
    if not ok and (#res == 0 or has_stuck_prompt(res) or not has_terminal_at_result(res)) then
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
                local ok, res, unc, expired, ic_bad, sub_ts, setup_bad = fn()
                last_res = res
                if ok or unc or expired or ic_bad or setup_bad then return ok, res, unc, expired, ic_bad, sub_ts, setup_bad end
            end
        end
    end
    return false, last_res, false, false, false, 0, false
end

local function send_pdu_list(fd, pdus, allow_cgsms_retry, expect_iccid, deadline_ep, ack_ctx)
    local ok, res, unc, expired, ic_bad, accepted, last_ts, setup_bad = false, "", false, false, false, 0, 0, false
    for idx, pdu in ipairs(pdus) do
        local p_ack = (idx == #pdus) and ack_ctx or nil
        ok, res, unc, expired, ic_bad, last_ts, setup_bad = send_raw_pdu_fd(fd, pdu, expect_iccid, deadline_ep, p_ack)
        if not ok and not unc and not expired and not ic_bad and not setup_bad and allow_cgsms_retry and idx == 1 and accepted == 0 then
            local ok2, res2, unc2, exp2, ic2, ts2, sb2 = retry_with_cgsms(fd, function() return send_raw_pdu_fd(fd, pdu, expect_iccid, deadline_ep, p_ack) end)
            if ok2 or unc2 or exp2 or ic2 or sb2 or #res2 > 0 then ok, res, unc, expired, ic_bad, last_ts, setup_bad = ok2, res2, unc2, exp2, ic2, ts2, sb2 end
        end
        if ok then
            accepted = accepted + 1
        else
            if accepted > 0 then unc = true end
            break
        end
        if idx < #pdus then nixio.nanosleep(0, 350000000) end
    end
    return ok, res, unc, accepted, expired, ic_bad, last_ts, setup_bad
end

local function is_gsm7_ascii_invariant(s)
    for i = 1, #s do
        local b = s:byte(i)
        if b == 10 or b == 13 then
            -- LF / CR: identical in 3GPP TS 23.038 GSM-7 and ASCII
        elseif b >= 32 and b <= 122 and b ~= 36 and b ~= 64 and (b < 91 or b > 96) then
            -- Invariant printable ASCII intersection (excludes $, @, [, \, ], ^, _, `, {, |, }, ~)
        else
            return false
        end
    end
    return true
end

local function send_at_sms(port, dest, msg, expect_iccid, deadline_ep, expect_sysfs, ack_marker_path, ack_tx_id)
    dest = (dest or ""):gsub("[^%d%+]", "")
    if #dest == 0 or not msg or #msg == 0 then
        io.stderr:write("invalid target or empty message\n")
        return 2
    end
    local pst = verify_port_sysfs_status(port, expect_sysfs)
    if pst == "absent" then
        io.stderr:write("at port absent before open\n")
        return 2
    elseif pst == "mismatch" then
        io.stderr:write("sysfs device identity mismatch\n")
        return 79
    end
    local fd, open_rc = open_at_fd(port)
    if not fd then
        io.stderr:write("cannot open port " .. tostring(port) .. "\n")
        return (open_rc == 75) and 75 or 2
    end
    local fst = verify_fd_sysfs_status(fd, expect_sysfs)
    if fst ~= "ok" then
        fd:close()
        io.stderr:write("opened fd sysfs " .. fst .. "\n")
        return (fst == "absent") and 2 or 79
    end
    local ate = send_raw_at(fd, "ATE0", 1200)
    if ate:find(">", 1, true) then
        if not clear_stuck_prompt(fd) then
            fd:close()
            io.stderr:write("clear stuck prompt / rx drain failed (" .. port .. ")\n")
            return 2
        end
        send_raw_at(fd, "ATE0", 1200)
    end
    send_raw_at(fd, "AT+CMEE=2", 1200)
    local is_short_ascii = (#msg <= 160) and is_gsm7_ascii_invariant(msg)
    local ok, res, unc, expired, ic_bad, accepted, sub_ts, setup_bad = false, "", false, false, false, 0, 0, false
    local ack_ctx = { path = ack_marker_path, tx_id = ack_tx_id or "", published = true, ack_ts = 0, ack_msec = 0, ack_mono_cs = 0, anchor_cs = 0, ack_mono_ms = 0, boot_id = "" }

    if is_short_ascii then
        ok, res, unc, expired, ic_bad, sub_ts, setup_bad = send_text_sms_fd(fd, dest, msg, expect_iccid, deadline_ep, ack_ctx)
        if not ok and not unc and not expired and not ic_bad and not setup_bad then
            local ok2, res2, unc2, exp2, ic2, ts2, sb2 = retry_with_cgsms(fd, function() return send_text_sms_fd(fd, dest, msg, expect_iccid, deadline_ep, ack_ctx) end)
            if ok2 or unc2 or exp2 or ic2 or sb2 or #res2 > 0 then ok, res, unc, expired, ic_bad, sub_ts, setup_bad = ok2, res2, unc2, exp2, ic2, ts2, sb2 end
        end
    end

    if not ok and not unc and not expired and not ic_bad and not setup_bad then
        local pdus, pdu_err = build_ucs2_pdus(dest, msg, false)
        if not pdus or #pdus == 0 then
            fd:close()
            io.stderr:write((pdu_err or "empty encoded payload") .. "\n")
            return 2
        end
        ok, res, unc, accepted, expired, ic_bad, sub_ts, setup_bad = send_pdu_list(fd, pdus, true, expect_iccid, deadline_ep, ack_ctx)
        if not ok and not unc and not expired and not ic_bad and not setup_bad and accepted == 0 and #pdus > 1 then
            local plain_pdus, plain_err = build_ucs2_pdus(dest, msg, true)
            if plain_pdus and #plain_pdus > 0 then
                local ok_p, res_p, unc_p, _, exp_p, ic_p, ts_p = send_pdu_list(fd, plain_pdus, false, expect_iccid, deadline_ep, ack_ctx)
                if ok_p or unc_p or exp_p or ic_p or #res_p > 0 then ok, res, unc, expired, ic_bad, sub_ts = ok_p, res_p, unc_p, exp_p, ic_p, ts_p end
            elseif plain_err then
                fd:close()
                io.stderr:write(plain_err .. "\n")
                return 2
            end
        end
    end

    fd:close()
    if ok and sub_ts and sub_ts > 0 then
        if not ack_ctx.published or not ack_ctx.anchor_cs or ack_ctx.anchor_cs <= 0 then
            io.stderr:write("sms acked on modem but durable receipt/clock fsync failed (" .. port .. ")\n")
            return 124
        end
        local ack_ts = (ack_ctx.ack_ts and ack_ctx.ack_ts > 0) and ack_ctx.ack_ts or os.time()
        local ack_msec = ack_ctx.ack_msec or 0
        local ack_mono_ms = ack_ctx.ack_mono_ms
        local ack_mono_cs = ack_ctx.ack_mono_cs
        local anchor_cs = ack_ctx.anchor_cs
        local ack_bid = (ack_ctx.boot_id and #ack_ctx.boot_id > 0) and ack_ctx.boot_id or read_boot_id()
        local cmgs = res:match("(%+CMGS:[^\r\n]+)") or "OK"
        io.write(string.format("sms sent: %s ts=%.0f ack_ts=%.0f ack_msec=%.0f ack_mono_ms=%.0f ack_mono_cs=%.0f anchor_cs=%.0f boot_id=%s\n", cmgs, math.floor(tonumber(sub_ts) or 0), math.floor(tonumber(ack_ts) or 0), math.floor(tonumber(ack_msec) or 0), math.floor(tonumber(ack_mono_ms) or 0), math.floor(tonumber(ack_mono_cs) or 0), math.floor(tonumber(anchor_cs) or 0), ack_bid))
        io.stdout:flush()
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
    local fd, open_rc = open_at_fd(port)
    if not fd then
        io.stderr:write("cannot open port " .. tostring(port) .. "\n")
        return (open_rc == 75) and 75 or 2
    end
    if not verify_fd_sysfs(fd, expect_sysfs) then
        fd:close()
        return 79
    end
    local ate = send_raw_at(fd, "ATE0", 1200)
    if ate:find(">", 1, true) then
        if not clear_stuck_prompt(fd) then
            fd:close()
            return 2
        end
        send_raw_at(fd, "ATE0", 1200)
    end
    send_raw_at(fd, "AT+CMEE=2", 1200)
    local ok, res, unc, _, _, _, setup_bad = send_raw_pdu_fd(fd, raw_pdu, nil, nil)
    if not ok and not unc and not setup_bad then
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

-- Pure-Lua single-FD QMUX/QMI client (ZERO uqmi /proc/self/fd reopen race, single pinned kernel cdev FD!)
local function qmi_u16le(n)
    n = tonumber(n, 10) or 0
    return string.char(band(n, 0xFF), band(rshift(n, 8), 0xFF))
end

local function qmi_u32le(n)
    n = tonumber(n, 10) or 0
    return string.char(
        band(n, 0xFF),
        band(rshift(n, 8), 0xFF),
        band(rshift(n, 16), 0xFF),
        band(rshift(n, 24), 0xFF)
    )
end

local function qmi_rd16le(s, i)
    if not s or i + 1 > #s then return nil end
    return s:byte(i) + s:byte(i + 1) * 256
end

local function qmi_rd32le(s, i)
    if not s or i + 3 > #s then return nil end
    return s:byte(i) + s:byte(i + 1) * 256 + s:byte(i + 2) * 65536 + s:byte(i + 3) * 16777216
end

local function qmi_tlv(t, v)
    v = v or ""
    return string.char(band(t, 0xFF)) .. qmi_u16le(#v) .. v
end

local function qmi_parse_tlvs(s, pos, end_pos)
    if type(s) ~= "string" or pos > end_pos + 1 then return nil end
    local tlvs = {}
    while pos <= end_pos do
        if (pos + 2) > end_pos then return nil end
        local t = s:byte(pos)
        local l = qmi_rd16le(s, pos + 1)
        if not l or (pos + 2 + l) > end_pos then return nil end
        -- R8 #8: Reject duplicate singleton TLVs (never last-wins or first-wins on security-sensitive decoders!)
        if tlvs[t] ~= nil then return nil end
        tlvs[t] = s:sub(pos + 3, pos + 2 + l)
        pos = pos + 3 + l
    end
    if pos ~= end_pos + 1 then return nil end
    return tlvs
end

local function qmi_result_code(tlvs)
    local v = tlvs and tlvs[0x02]
    if not v or #v ~= 4 then return nil, nil end
    return qmi_rd16le(v, 1), qmi_rd16le(v, 3)
end

local function qmi_txn(qfd, svc, cid, txid, msg_id, tlvs_str, timeout_ms, on_sent_fn)
    tlvs_str = tlvs_str or ""
    timeout_ms = timeout_ms or 2500
    local sdu
    if svc == 0x00 then
        sdu = string.char(0x00, band(txid, 0xFF)) .. qmi_u16le(msg_id) .. qmi_u16le(#tlvs_str) .. tlvs_str
    else
        sdu = string.char(0x00) .. qmi_u16le(txid) .. qmi_u16le(msg_id) .. qmi_u16le(#tlvs_str) .. tlvs_str
    end
    local frame = string.char(0x01) .. qmi_u16le(5 + #sdu) .. string.char(0x00, band(svc, 0xFF), band(cid, 0xFF)) .. sdu
    local wok, wrote_any = write_all_fd(qfd, frame, 2000)
    if type(on_sent_fn) == "function" then
        on_sent_fn(wok, wrote_any)
    end
    if not wok then return nil, "write_fail" end

    local pfds = {{fd = qfd, events = nixio.poll_flags("in")}}
    local start_ms = read_mono_ms()
    local elapsed = 0
    local rxbuf = ""
    while elapsed < timeout_ms do
        local ready = nixio.poll(pfds, 100)
        if ready == true or (type(ready) == "number" and ready > 0) then
            local chunk = qfd:read(4096)
            if chunk and #chunk > 0 then
                rxbuf = rxbuf .. chunk
                local p = 1
                while p + 5 <= #rxbuf do
                    if rxbuf:byte(p) ~= 0x01 then
                        local nxt = rxbuf:find("\1", p + 1, true)
                        if not nxt then rxbuf = ""; break end
                        p = nxt
                    else
                        local qlen = qmi_rd16le(rxbuf, p + 1)
                        local total_len = (qlen or 0) + 1
                        if total_len < 12 or (p + total_len - 1) > #rxbuf then
                            if p > 1 then rxbuf = rxbuf:sub(p) end
                            break
                        end
                        local r_svc = rxbuf:byte(p + 4)
                        local r_cid = rxbuf:byte(p + 5)
                        local sdu_pos = p + 6
                        local pkt_end = p + total_len - 1
                        p = pkt_end + 1
                        if r_svc == svc and r_cid == cid then
                            if svc == 0x00 and (sdu_pos + 5) <= pkt_end then
                                local cflags = rxbuf:byte(sdu_pos)
                                local r_tx = rxbuf:byte(sdu_pos + 1)
                                local r_mid = qmi_rd16le(rxbuf, sdu_pos + 2)
                                local r_tlen = qmi_rd16le(rxbuf, sdu_pos + 4)
                                if band(cflags, 0x01) ~= 0 and r_tx == band(txid, 0xFF) and r_mid == msg_id then
                                    -- Require EXACT QMUX length == CTL SDU header (6) + r_tlen and fully consumed TLVs!
                                    if not r_tlen or (sdu_pos + 5 + r_tlen) ~= pkt_end then
                                        return nil, "malformed"
                                    end
                                    local parsed = qmi_parse_tlvs(rxbuf, sdu_pos + 6, pkt_end)
                                    if not parsed then return nil, "malformed" end
                                    return parsed, "ok"
                                end
                            elseif svc ~= 0x00 and (sdu_pos + 6) <= pkt_end then
                                local sflags = rxbuf:byte(sdu_pos)
                                local r_tx = qmi_rd16le(rxbuf, sdu_pos + 1)
                                local r_mid = qmi_rd16le(rxbuf, sdu_pos + 3)
                                local r_tlen = qmi_rd16le(rxbuf, sdu_pos + 5)
                                if band(sflags, 0x02) ~= 0 and r_tx == band(txid, 0xFFFF) and r_mid == msg_id then
                                    -- Require EXACT QMUX length == Service SDU header (7) + r_tlen and fully consumed TLVs!
                                    if not r_tlen or (sdu_pos + 6 + r_tlen) ~= pkt_end then
                                        return nil, "malformed"
                                    end
                                    local parsed = qmi_parse_tlvs(rxbuf, sdu_pos + 7, pkt_end)
                                    if not parsed then return nil, "malformed" end
                                    return parsed, "ok"
                                end
                            end
                        end
                    end
                end
                if p > #rxbuf then rxbuf = "" end
            end
        end
        if start_ms > 0 then
            local now_ms = read_mono_ms()
            elapsed = (now_ms >= start_ms) and math.max(elapsed + 100, now_ms - start_ms) or (elapsed + 100)
        else
            elapsed = elapsed + 100
        end
    end
    return nil, "timeout"
end

local function qmi_dev_safe_name(qdev)
    local base = tostring(qdev or ""):match("([^/]+)$") or "qmi"
    return base:gsub("[^A-Za-z0-9._-]", "_")
end

-- Serialize EVERY same-device QMI caller (Lua WMS/UIM AND dialer uqmi WDS) under one shared BSD flock!
local function ensure_qmi_device_flock(qdev)
    if not qdev or #qdev == 0 then return true end
    if os.getenv("_QMI_FLOCKED_DEV") == qdev then return true end
    if not nixio.fs.access("/bin/sh") then return true end
    local lock_dir = os.getenv("WWAN_LOCK_DIR") or "/var/lock"
    local lock_file = lock_dir .. "/doanduy_qmi_" .. qmi_dev_safe_name(qdev) .. ".lock"
    local wrapper = [[
mkdir -p "$(dirname "$1")" 2>/dev/null || true
if command -v flock >/dev/null 2>&1; then
    { command exec 3>>"$1"; } 2>/dev/null || exit 75
    _i=0
    while ! flock -x -n 3 2>/dev/null; do
        _i=$((_i + 1))
        [ "$_i" -ge 40 ] && exit 75
        usleep 200000 2>/dev/null || sleep 1
    done
fi
shift
export _QMI_FLOCKED_DEV="$1"
shift
exec "$@"
]]
    local lua_bin = (arg and type(arg[-1]) == "string" and #arg[-1] > 0) and arg[-1] or "/usr/bin/lua"
    if type(nixio.exec) == "function" then
        local _unpack = unpack or table.unpack
        local eargs = { "-c", wrapper, "_", lock_file, qdev, lua_bin, arg[0] }
        for k = 1, #arg do eargs[#eargs + 1] = arg[k] end
        nixio.exec("/bin/sh", _unpack(eargs))
    end
    local function sh_q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
    local qargs = { sh_q(lua_bin), sh_q(arg[0]) }
    for k = 1, #arg do qargs[#qargs + 1] = sh_q(arg[k]) end
    local cmd = string.format("/bin/sh -c %s _ %s %s %s", sh_q(wrapper), sh_q(lock_file), sh_q(qdev), table.concat(qargs, " "))
    local rc = os.execute(cmd)
    local code = (type(rc) == "number") and math.floor(rc / 256) or (rc == true and 0 or 1)
    if type(rc) == "number" and rc > 0 and code == 0 then code = 1 end
    os.exit(code)
end

local QMI_ERR_NONE = 0x0000
local QMI_ERR_INVALID_CLIENT_ID = 0x0007
local QMI_ERR_MISSING_ARGUMENT = 0x0011
local QMI_ERR_OP_NOT_SUPPORTED = 0x001D
local QMI_ERR_INTERFACE_NOT_FOUND = 0x002B
local QMI_ERR_DEVICE_NOT_READY = 0x0034
local QMI_ERR_INVALID_QMI_CMD = 0x0047
local QMI_ERR_NOT_SUPPORTED = 0x005E

local function qmi_cid_ledger_path(qdev)
    local tmp_dir = os.getenv("WWAN_TMP_DIR") or "/tmp"
    return tmp_dir .. "/doanduy_qmi_cids_" .. qmi_dev_safe_name(qdev) .. ".dat"
end

local function qmi_wds_ledger_path(qdev)
    local tmp_dir = os.getenv("WWAN_TMP_DIR") or "/tmp"
    return tmp_dir .. "/doanduy_wds_cids_" .. qmi_dev_safe_name(qdev) .. ".dat"
end

local function qmi_ctl_tx_path(qdev)
    local tmp_dir = os.getenv("WWAN_TMP_DIR") or "/tmp"
    return tmp_dir .. "/doanduy_qmi_ctl_tx_" .. qmi_dev_safe_name(qdev) .. ".dat"
end

-- P1-11: Persisted per-endpoint monotonic 1-byte CTL transaction ID (1..254, never 0, never reused across IPv4/IPv6 calls!)
local function qmi_next_ctl_txid(qdev)
    local p = qmi_ctl_tx_path(qdev)
    local cur = 0
    local f = io.open(p, "r")
    if f then
        local ln = f:read("*l") or ""
        f:close()
        cur = tonumber(ln:match("^(%d+)$"), 10) or 0
    end
    local nxt = (cur >= 1 and cur < 254) and (cur + 1) or 1
    if not write_atomic_synced(p, tostring(nxt) .. "\n") then
        return nil
    end
    return nxt
end

local function qmi_legacy_dev_id(qdev, live_sysfs)
    local qbase = tostring(qdev or ""):match("([^/]+)$") or ""
    local p = nixio.fs.realpath(live_sysfs or "") or (live_sysfs or "")
    local dev_id = ""
    if p ~= "" then
        local busn = qmi_read_sysfs_line(p .. "/../busnum")
        local devn = qmi_read_sysfs_line(p .. "/../devnum")
        if busn ~= "" and devn ~= "" then
            dev_id = busn .. ":" .. devn
        else
            dev_id = p:match("([^/]+)$") or ""
        end
    end
    if dev_id == "" then dev_id = (qbase ~= "" and qbase or "unknown") end
    return dev_id, qbase
end

local function qmi_load_foreign_cids(qdev, gen_tag, live_sysfs)
    local foreign = {}
    local any = is_uncoordinated_stock_qmi(qdev)
    local cur_bid = read_boot_id()
    local cur_dev_id, qbase = qmi_legacy_dev_id(qdev, live_sysfs)
    local sys_base = tostring(live_sysfs or ""):match("([^/]+)$") or ""
    local wp = qmi_wds_ledger_path(qdev)
    local f = io.open(wp, "r")
    if f then
        for line in f:lines() do
            local s, c, g = line:match("^(%d+)|(%d+)|([^|\r\n]*)")
            if s and c then
                local sn, cn = tonumber(s, 10), tonumber(c, 10)
                local matches_gen = false
                if gen_tag and g == gen_tag then
                    matches_gen = true
                elseif not gen_tag and g == "" then
                    matches_gen = true
                elseif g ~= "" and g:sub(1, 3) == "v2:" and g:sub(4, 5) ~= "b=" and cur_bid ~= "" then
                    local g_bid, g_dev = g:match("^v2:weak:([^:]+):(.+)$")
                    if not g_bid then g_bid, g_dev = g:match("^v2:([^:]+):(.+)$") end
                    if g_bid and g_dev and g_bid == cur_bid and (g_dev == cur_dev_id or (qbase ~= "" and g_dev == qbase) or (sys_base ~= "" and g_dev == sys_base)) then
                        matches_gen = true
                    end
                end
                if sn and cn and matches_gen then
                    foreign[tostring(sn) .. ":" .. tostring(cn)] = true
                    any = true
                end
            end
        end
        f:close()
    end
    return foreign, any
end

local function qmi_ctl_release_matches(tlvs, svc, cid)
    if not tlvs then return false end
    local res, err = qmi_result_code(tlvs)
    if res == 0 and err == QMI_ERR_NONE then
        local rv = tlvs[0x01]
        return (rv ~= nil and #rv == 2 and rv:byte(1) == svc and rv:byte(2) == cid)
    end
    if res == 1 and err == QMI_ERR_INVALID_CLIENT_ID then
        local rv = tlvs[0x01]
        if rv ~= nil then
            return (#rv == 2 and rv:byte(1) == svc and rv:byte(2) == cid)
        end
        return true
    end
    return false
end

local function qmi_load_persisted_cids(path)
    local list = {}
    local f = io.open(path, "r")
    if not f then return list end
    for line in f:lines() do
        local gen, s, c, state, tx = line:match("^([^|]+)|(%d+)|(%d+)|([A-Za-z_]+)|(%d+)$")
        if gen and s and c then
            local norm_st = state
            if norm_st == "alloc_pending" or norm_st == "alloc_ambiguous" then
                norm_st = "SENT"
            elseif norm_st == "allocated" then
                norm_st = "ALLOCATED"
            end
            list[#list + 1] = {
                gen = gen,
                svc = tonumber(s, 10) or 0,
                cid = tonumber(c, 10) or 0,
                state = norm_st,
                txid = tonumber(tx, 10) or 0
            }
        end
        -- Legacy untagged "svc:cid" rows have no device/generation identity: intentionally ignored (NEVER blindly released on a replacement modem!)
    end
    f:close()
    return list
end

local function qmi_save_persisted_cids(path, list)
    if not list or #list == 0 then
        return unlink_atomic_synced(path)
    end
    local lines = {}
    local seen = {}
    for _, e in ipairs(list) do
        local row = string.format("%s|%d|%d|%s|%d",
            tostring(e.gen or ""):gsub("[|\r\n]", ""),
            tonumber(e.svc, 10) or 0,
            tonumber(e.cid, 10) or 0,
            tostring(e.state or "ALLOCATED"):gsub("[|\r\n]", ""),
            tonumber(e.txid, 10) or 0)
        if not seen[row] then
            seen[row] = true
            lines[#lines + 1] = row
        end
    end
    return write_atomic_synced(path, table.concat(lines, "\n") .. "\n")
end

-- List WMS message records on an open QMI session with GSM/WCDMA mode (TLV 0x12=0x01), exact payload length verification, mandatory TLV 0x01, and QMI_ERR_MISSING_ARGUMENT (0x0011) fallback!
local function qmi_wms_list_store(qfd, wms_cid, next_tx, st_byte, wanted_tags)
    local function do_list(tag_byte)
        local req = qmi_tlv(0x01, string.char(st_byte))
        if tag_byte ~= nil then
            req = req .. qmi_tlv(0x11, string.char(tag_byte))
        end
        req = req .. qmi_tlv(0x12, string.char(0x01)) -- QMI_WMS_MESSAGE_MODE_GSM_WCDMA
        local tlvs, t_err = qmi_txn(qfd, 0x05, wms_cid, next_tx(), 0x0031, req, 2500)
        if not tlvs then
            if t_err == "malformed" then return nil, "malformed" end
            return nil, "timeout"
        end
        local lres, lerr = qmi_result_code(tlvs)
        if not lres then return nil, "malformed" end
        if lres ~= 0 or lerr ~= QMI_ERR_NONE then
            if lerr == QMI_ERR_NOT_SUPPORTED then return {}, "not_supported" end
            if lerr == QMI_ERR_MISSING_ARGUMENT then return nil, "missing_arg" end -- 0x0011 QMI_PROTOCOL_ERROR_MISSING_ARGUMENT
            return nil, "qmi_err_" .. tostring(lerr)
        end
        -- P2-02: Mandatory TLV 0x01 (Message List) MUST be present (even with explicit count 0) to treat a store as empty!
        local lv = tlvs[0x01]
        if not lv or #lv < 4 then return nil, "malformed" end
        local cnt = qmi_rd32le(lv, 1)
        if not cnt or cnt > 65535 or #lv ~= (4 + cnt * 5) then
            -- Exact WMS record-count-to-size validation (rejects truncated/overrunning lists before any read/delete!)
            return nil, "malformed"
        end
        local recs = {}
        for k = 0, cnt - 1 do
            local off = 5 + k * 5
            local idx = qmi_rd32le(lv, off)
            local tag = lv:byte(off + 4)
            recs[#recs + 1] = { idx = idx, tag = tag }
        end
        return recs, "ok"
    end

    -- First attempt omitting tag filter 0x11 so READ + UNREAD (+ MO) messages are all enumerated in one call
    local recs, status = do_list(nil)
    if status == "ok" or status == "not_supported" then
        if status == "not_supported" then return {}, "not_supported" end
        if wanted_tags then
            local filtered = {}
            for _, r in ipairs(recs) do
                if wanted_tags[r.tag] then filtered[#filtered + 1] = r end
            end
            return filtered, "ok"
        end
        return recs, "ok"
    end
    if status ~= "missing_arg" then
        return nil, status
    end
    -- Fallback for older firmwares requiring explicit TLV 0x11: enumerate every requested tag (never unread-only!)
    local tags_to_scan = {}
    if wanted_tags then
        for _, tb in ipairs({0x00, 0x01, 0x02, 0x03}) do
            if wanted_tags[tb] then tags_to_scan[#tags_to_scan + 1] = tb end
        end
    else
        tags_to_scan = {0x00, 0x01, 0x02, 0x03}
    end
    local combined, seen = {}, {}
    local any_ok = false
    for _, tb in ipairs(tags_to_scan) do
        local trecs, tst = do_list(tb)
        if tst == "ok" then
            any_ok = true
            for _, r in ipairs(trecs) do
                if not seen[r.idx] then
                    seen[r.idx] = true
                    combined[#combined + 1] = r
                end
            end
        elseif tst == "not_supported" then
            -- Ignore unsupported MO/MT tag only if other tags succeed
        else
            return nil, tst
        end
    end
    if any_ok then return combined, "ok" end
    return {}, "not_supported"
end

-- Wait briefly for a delayed CTL_GET_CID (0x0022) response matching txid+svc on qfd (reconciles ambiguous alloc timeouts)
local function qmi_wait_delayed_ctl_alloc(qfd, expect_txid, expect_svc, timeout_ms)
    local pfds = {{fd = qfd, events = nixio.poll_flags("in")}}
    local start_ms = read_mono_ms()
    local elapsed = 0
    local rxbuf = ""
    while elapsed < timeout_ms do
        local ready = nixio.poll(pfds, 100)
        if ready == true or (type(ready) == "number" and ready > 0) then
            local chunk = qfd:read(4096)
            if chunk and #chunk > 0 then
                rxbuf = rxbuf .. chunk
                local p = 1
                while p + 5 <= #rxbuf do
                    if rxbuf:byte(p) ~= 0x01 then
                        local nxt = rxbuf:find("\1", p + 1, true)
                        if not nxt then rxbuf = ""; break end
                        p = nxt
                    else
                        local qlen = qmi_rd16le(rxbuf, p + 1)
                        local total_len = (qlen or 0) + 1
                        if total_len < 12 or (p + total_len - 1) > #rxbuf then
                            if p > 1 then rxbuf = rxbuf:sub(p) end
                            break
                        end
                        local r_svc = rxbuf:byte(p + 4)
                        local r_cid = rxbuf:byte(p + 5)
                        local sdu_pos = p + 6
                        local pkt_end = p + total_len - 1
                        p = pkt_end + 1
                        if r_svc == 0x00 and r_cid == 0x00 and (sdu_pos + 5) <= pkt_end then
                            local cflags = rxbuf:byte(sdu_pos)
                            local r_tx = rxbuf:byte(sdu_pos + 1)
                            local r_mid = qmi_rd16le(rxbuf, sdu_pos + 2)
                            local r_tlen = qmi_rd16le(rxbuf, sdu_pos + 4)
                            if band(cflags, 0x01) ~= 0 and r_mid == 0x0022 and (expect_txid == 0 or r_tx == band(expect_txid, 0xFF)) and r_tlen and (sdu_pos + 5 + r_tlen) == pkt_end then
                                local tlvs = qmi_parse_tlvs(rxbuf, sdu_pos + 6, pkt_end)
                                local res, err = qmi_result_code(tlvs)
                                if res == 0 and err == QMI_ERR_NONE then
                                    local cid = (tlvs and tlvs[0x01] and #tlvs[0x01] == 2 and tlvs[0x01]:byte(1) == expect_svc) and tlvs[0x01]:byte(2) or nil
                                    if cid and cid >= 1 and cid <= 254 then
                                        return cid, "allocated"
                                    end
                                    return nil, "malformed"
                                elseif res ~= nil then
                                    return nil, "rejected"
                                end
                            end
                        end
                    end
                end
                if p > #rxbuf then rxbuf = "" end
            end
        end
        if start_ms > 0 then
            local now_ms = read_mono_ms()
            elapsed = (now_ms >= start_ms) and math.max(elapsed + 100, now_ms - start_ms) or (elapsed + 100)
        else
            elapsed = elapsed + 100
        end
    end
    return nil, "timeout"
end

-- P1-11 & R10 P1 #5: Observable QMI CTL Release CID (0x0023) CLI mode with transport generation validation under endpoint lock!
-- Returns 0 ONLY on explicit QMI_ERR_NONE (0x0000) with echoed (svc, cid) OR QMI_ERR_INVALID_CLIENT_ID (0x0007).
local function ctl_release_cli(qdev, svc_id, cid, expect_tgen)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    svc_id = tonumber(svc_id, 10)
    cid = tonumber(cid, 10)
    if not svc_id or svc_id < 1 or svc_id > 254 or not cid or cid < 1 or cid > 254 then return 2 end
    if not expect_tgen or #expect_tgen == 0 or expect_tgen == "nil" then return 79 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local live_gen = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    local gcmp = qmi_gen_compare(expect_tgen, live_gen)
    if gcmp ~= "match" then
        pcall(function() qfd:close() end)
        return (gcmp == "mismatch") and 79 or 1
    end
    local released = false
    for _ = 1, 2 do
        local tx = qmi_next_ctl_txid(qdev)
        if not tx then break end
        local tlvs = qmi_txn(qfd, 0x00, 0x00, tx, 0x0023, qmi_tlv(0x01, string.char(svc_id, cid)), 2000)
        if qmi_ctl_release_matches(tlvs, svc_id, cid) then
            released = true
            break
        end
        local res, err = qmi_result_code(tlvs)
        if res == 1 and err ~= QMI_ERR_DEVICE_NOT_READY then
            break
        end
    end
    pcall(function() qfd:close() end)
    return released and 0 or 1
end

local function qmi_gen_cli(qdev)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local gen_tag = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    pcall(function() qfd:close() end)
    io.write(gen_tag .. "\n")
    io.stdout:flush()
    return 0
end

-- Check if a Linux PID is alive with matching /proc/<pid>/stat start ticks (field 22 / token 20 after ') ').
local function qmi_owner_pid_alive(pid_s, ticks_s)
    local pid = tonumber(pid_s, 10)
    if not pid or pid <= 1 then return false end
    local stf = io.open("/proc/" .. tostring(pid) .. "/stat", "r")
    if not stf then return false end
    local line = stf:read("*l") or ""
    stf:close()
    if not ticks_s or #ticks_s == 0 or ticks_s == "0" then return true end
    local after = line:match("%)%s*(.*)$")
    if not after then return false end
    local idx = 0
    for tok in after:gmatch("%S+") do
        idx = idx + 1
        if idx == 20 then return tok == tostring(ticks_s) end
    end
    return false
end

local function wds_parse_ledger_row(line)
    local parts = {}
    for p in (tostring(line or "") .. "|"):gmatch("([^|]*)|") do
        parts[#parts + 1] = p
    end
    local s, c = tonumber(parts[1], 10), tonumber(parts[2], 10)
    if not s or not c then return nil end
    return {
        svc = s,
        cid = c,
        gen = parts[3] or "",
        state = parts[4] or "",
        txid = tonumber(parts[5], 10) or 0,
        owner_iface = parts[6] or "",
        owner_mux = parts[7] or "",
        owner_pid = parts[8] or "",
        owner_ticks = parts[9] or "",
    }
end

local function wds_format_ledger_row(r)
    if (r.owner_iface and #r.owner_iface > 0) or (r.owner_mux and #r.owner_mux > 0) or (r.owner_pid and #r.owner_pid > 0) then
        return string.format("%d|%d|%s|%s|%d|%s|%s|%s|%s",
            r.svc, r.cid, r.gen or "", r.state or "", tonumber(r.txid, 10) or 0,
            r.owner_iface or "", r.owner_mux or "", r.owner_pid or "", r.owner_ticks or "")
    elseif r.txid and r.txid > 0 then
        return string.format("%d|%d|%s|%s|%d", r.svc, r.cid, r.gen or "", r.state or "", r.txid)
    end
    return string.format("%d|%d|%s|%s", r.svc, r.cid, r.gen or "", r.state or "")
end

local function wds_alloc_cli(qdev, owner_iface, owner_mux, owner_pid, owner_ticks)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    if is_uncoordinated_stock_qmi(qdev, false) then return 74 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    if os.getenv("_DD_CM_QMI_RECONCILE") ~= "1" and is_uncoordinated_stock_qmi(qdev, true) then return 74 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local gen_tag = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    local wp = qmi_wds_ledger_path(qdev)
    local kept_rows = {}
    local pending_rows = {}
    local f = io.open(wp, "r")
    if f then
        for line in f:lines() do
            local row = wds_parse_ledger_row(line)
            if row and row.gen == gen_tag then
                local foreign_live = false
                if owner_iface and #owner_iface > 0 and row.owner_iface and #row.owner_iface > 0 and row.owner_iface ~= owner_iface then
                    if qmi_owner_pid_alive(row.owner_pid, row.owner_ticks) then
                        foreign_live = true
                    end
                end
                if foreign_live then
                    kept_rows[#kept_rows + 1] = row
                elseif row.state == "INTENT" or row.state == "SENT" or row.state == "alloc_pending" or row.state == "release_pending" or row.state == "unresolved" then
                    pending_rows[#pending_rows + 1] = row
                else
                    kept_rows[#kept_rows + 1] = row
                end
            end
        end
        f:close()
    end
    local function save_wds_rows(extra)
        local lines = {}
        for _, r in ipairs(kept_rows) do
            lines[#lines + 1] = wds_format_ledger_row(r)
        end
        for _, r in ipairs(pending_rows) do
            if not r._done then
                lines[#lines + 1] = wds_format_ledger_row(r)
            end
        end
        if extra then
            lines[#lines + 1] = wds_format_ledger_row(extra)
        end
        if #lines == 0 then
            return unlink_atomic_synced(wp)
        end
        return write_atomic_synced(wp, table.concat(lines, "\n") .. "\n")
    end
    local function release_wds_cid(cid_n)
        if not cid_n or cid_n <= 0 then return false end
        for _ = 1, 3 do
            local rtx = qmi_next_ctl_txid(qdev)
            if not rtx then return false end
            local rtlvs = qmi_txn(qfd, 0x00, 0x00, rtx, 0x0023, qmi_tlv(0x01, string.char(1, cid_n)), 1500)
            if qmi_ctl_release_matches(rtlvs, 1, cid_n) then return true end
        end
        return false
    end
    if #pending_rows > 0 then
        local still = {}
        local unresolved = {}
        local rec_save_err = false
        for _, r in ipairs(pending_rows) do
            if r.state == "INTENT" or r.state == "SENT" or r.state == "alloc_pending" then
                local late_cid, late_st = qmi_wait_delayed_ctl_alloc(qfd, r.txid, 1, 300)
                if late_st == "allocated" and late_cid then
                    r.cid = late_cid
                    r.state = "release_pending"
                    r.txid = 0
                    if not save_wds_rows(nil) then
                        rec_save_err = true
                    end
                    if release_wds_cid(late_cid) then
                        r._done = true
                    else
                        still[#still + 1] = r
                    end
                elseif late_st == "rejected" then
                    r._done = true
                else
                    r.state = "SENT"
                    still[#still + 1] = r
                    unresolved[#unresolved + 1] = r
                end
            elseif r.cid > 0 then
                if r.state ~= "release_pending" then
                    r.state = "release_pending"
                    if not save_wds_rows(nil) then
                        rec_save_err = true
                    end
                end
                if release_wds_cid(r.cid) then
                    r._done = true
                else
                    still[#still + 1] = r
                end
            else
                r._done = true
            end
        end
        local has_lua_owners = false
        for _, le in ipairs(qmi_load_persisted_cids(qmi_cid_ledger_path(qdev))) do
            if le.gen == gen_tag then has_lua_owners = true; break end
        end
        if #unresolved > 0 and #still == #unresolved and #kept_rows == 0 and not has_lua_owners then
            local stx = qmi_next_ctl_txid(qdev)
            if stx then
                local stlvs = qmi_txn(qfd, 0x00, 0x00, stx, 0x0027, "", 1500)
                local sres, serr = qmi_result_code(stlvs)
                if sres == 0 and serr == QMI_ERR_NONE then
                    still = {}
                end
            end
        end
        pending_rows = still
        if rec_save_err or not save_wds_rows(nil) or #pending_rows > 0 then
            pcall(function() qfd:close() end)
            return 1
        end
    end
    local tx = qmi_next_ctl_txid(qdev)
    if not tx then pcall(function() qfd:close() end); return 1 end
    local rec = { svc = 1, cid = 0, gen = gen_tag, state = "INTENT", txid = tx, owner_iface = owner_iface or "", owner_mux = owner_mux or "", owner_pid = owner_pid or "", owner_ticks = owner_ticks or "" }
    if not save_wds_rows(rec) then pcall(function() qfd:close() end); return 1 end
    local write_issued = false
    local persist_ok = true
    local tlvs, t_err = qmi_txn(qfd, 0x00, 0x00, tx, 0x0022, qmi_tlv(0x01, string.char(1)), 2500, function(_, wrote_any)
        if wrote_any then
            write_issued = true
            rec.state = "SENT"
            if not save_wds_rows(rec) then persist_ok = false end
        end
    end)
    if not write_issued then
        save_wds_rows(nil)
        pcall(function() qfd:close() end)
        return 1
    end
    if not tlvs then
        if t_err ~= "malformed" then
            local late_cid, late_st = qmi_wait_delayed_ctl_alloc(qfd, tx, 1, 1500)
            if late_st == "allocated" and late_cid then
                rec.cid = late_cid
                rec.state = "release_pending"
                rec.txid = 0
                local rec_saved = save_wds_rows(rec) or save_wds_rows(rec)
                if release_wds_cid(late_cid) and rec_saved then
                    save_wds_rows(nil)
                end
            elseif late_st == "rejected" then
                if not save_wds_rows(nil) then
                    rec.state = "SENT"
                    save_wds_rows(rec)
                end
            else
                rec.state = "SENT"
                save_wds_rows(rec)
            end
        else
            rec.state = "SENT"
            save_wds_rows(rec)
        end
        pcall(function() qfd:close() end)
        return 1
    end
    local res, err = qmi_result_code(tlvs)
    if res == 0 and err == QMI_ERR_NONE then
        local cid = (tlvs[0x01] and #tlvs[0x01] == 2 and tlvs[0x01]:byte(1) == 1) and tlvs[0x01]:byte(2) or nil
        if cid and cid >= 1 and cid <= 254 then
            rec.cid = cid
            rec.state = "active"
            rec.txid = 0
            if not persist_ok or not save_wds_rows(rec) then
                rec.state = "release_pending"
                save_wds_rows(rec)
                if release_wds_cid(cid) then save_wds_rows(nil) end
                pcall(function() qfd:close() end)
                return 1
            end
            pcall(function() qfd:close() end)
            io.write(string.format("%d|%s\n", cid, gen_tag))
            io.stdout:flush()
            return 0
        end
        rec.state = "SENT"
        save_wds_rows(rec)
        pcall(function() qfd:close() end)
        return 1
    elseif res ~= nil then
        save_wds_rows(nil)
        pcall(function() qfd:close() end)
        return 1
    end
    rec.state = "SENT"
    save_wds_rows(rec)
    pcall(function() qfd:close() end)
    return 1
end

local function qmi_reconcile_cli(qdev, expect_tgen, filter_iface)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    if not expect_tgen or #expect_tgen == 0 or expect_tgen == "nil" then return 79 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    if os.getenv("_DD_CM_QMI_RECONCILE") ~= "1" and is_uncoordinated_stock_qmi(qdev) then return 74 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local gen_tag = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    if gen_tag ~= expect_tgen then
        pcall(function() qfd:close() end)
        return 79
    end
    local function release_ctl(svc, cid)
        if not cid or cid <= 0 then return false end
        for _ = 1, 3 do
            local rtx = qmi_next_ctl_txid(qdev)
            if not rtx then return false end
            local rtlvs = qmi_txn(qfd, 0x00, 0x00, rtx, 0x0023, qmi_tlv(0x01, string.char(svc, cid)), 1500)
            if qmi_ctl_release_matches(rtlvs, svc, cid) then return true end
        end
        return false
    end
    local wp = qmi_wds_ledger_path(qdev)
    local cp = qmi_cid_ledger_path(qdev)
    local w_other, w_cur, w_unres = {}, {}, {}
    local wf = io.open(wp, "r")
    if wf then
        for line in wf:lines() do
            local row = wds_parse_ledger_row(line)
            if row then
                local foreign_live = false
                if row.gen == gen_tag and qmi_owner_pid_alive(row.owner_pid, row.owner_ticks) then
                    if (not filter_iface or #filter_iface == 0) then
                        foreign_live = true
                    elseif row.owner_iface and #row.owner_iface > 0 and row.owner_iface ~= filter_iface then
                        foreign_live = true
                    end
                end
                if row.gen == gen_tag and not foreign_live then
                    w_cur[#w_cur + 1] = row
                else
                    w_other[#w_other + 1] = line
                end
            end
        end
        wf:close()
    end
    local c_all = qmi_load_persisted_cids(cp)
    local c_other, c_cur, c_unres = {}, {}, {}
    for _, e in ipairs(c_all) do
        if e.gen == gen_tag then c_cur[#c_cur + 1] = e else c_other[#c_other + 1] = e end
    end
    local function save_wds_reconcile()
        local w_lines = {}
        for _, ln in ipairs(w_other) do w_lines[#w_lines + 1] = ln end
        for _, r in ipairs(w_cur) do
            if not r._done then
                w_lines[#w_lines + 1] = wds_format_ledger_row(r)
            end
        end
        return (#w_lines == 0) and unlink_atomic_synced(wp) or write_atomic_synced(wp, table.concat(w_lines, "\n") .. "\n")
    end
    local function save_cid_reconcile()
        local c_lines = {}
        for _, e in ipairs(c_other) do c_lines[#c_lines + 1] = e end
        for _, e in ipairs(c_cur) do if not e._done then c_lines[#c_lines + 1] = e end end
        return qmi_save_persisted_cids(cp, c_lines)
    end
    local rec_save_err = false
    for _, r in ipairs(w_cur) do
        if r.cid and r.cid > 0 then
            if release_ctl(r.svc, r.cid) then r._done = true end
        elseif r.txid and r.txid > 0 then
            local lcid, lst = qmi_wait_delayed_ctl_alloc(qfd, r.txid, r.svc, 1500)
            if lst == "allocated" and lcid then
                r.cid = lcid; r.state = "release_pending"; r.txid = 0
                if not save_wds_reconcile() then rec_save_err = true end
                if release_ctl(r.svc, lcid) then
                    r._done = true
                end
            elseif lst == "rejected" then
                r._done = true
            else
                w_unres[#w_unres + 1] = r
            end
        else
            w_unres[#w_unres + 1] = r
        end
    end
    for _, e in ipairs(c_cur) do
        if e.cid and e.cid > 0 then
            if release_ctl(e.svc, e.cid) then e._done = true end
        elseif e.txid and e.txid > 0 then
            local lcid, lst = qmi_wait_delayed_ctl_alloc(qfd, e.txid, e.svc, 1500)
            if lst == "allocated" and lcid then
                e.cid = lcid; e.state = "RELEASE_PENDING"; e.txid = 0
                if not save_cid_reconcile() then rec_save_err = true end
                if release_ctl(e.svc, lcid) then
                    e._done = true
                end
            elseif lst == "rejected" then
                e._done = true
            else
                c_unres[#c_unres + 1] = e
            end
        else
            c_unres[#c_unres + 1] = e
        end
    end
    local w_rem, c_rem = {}, {}
    for _, r in ipairs(w_cur) do if not r._done then w_rem[#w_rem + 1] = r end end
    for _, e in ipairs(c_cur) do if not e._done then c_rem[#c_rem + 1] = e end end
    if (#w_unres > 0 or #c_unres > 0) and (#w_rem == #w_unres) and (#c_rem == #c_unres) and #w_other == 0 and #c_other == 0 then
        local sync_ok, sync_unsup = false, false
        for _ = 1, 2 do
            local stx = qmi_next_ctl_txid(qdev)
            if not stx then break end
            local stlvs = qmi_txn(qfd, 0x00, 0x00, stx, 0x0027, "", 1500)
            local sres, serr = qmi_result_code(stlvs)
            if sres == 0 and serr == QMI_ERR_NONE then
                sync_ok = true
                break
            elseif sres == 1 and (serr == 0x001A or serr == 0x0011) then
                sync_unsup = true
                break
            end
        end
        if sync_ok or (os.getenv("_DD_CM_QMI_RECONCILE") == "1" and sync_unsup) then
            for _, r in ipairs(w_unres) do r._done = true end
            for _, e in ipairs(c_unres) do e._done = true end
            w_rem = {}
            c_rem = {}
        end
    end
    local w_lines = {}
    for _, ln in ipairs(w_other) do w_lines[#w_lines + 1] = ln end
    for _, r in ipairs(w_rem) do
        w_lines[#w_lines + 1] = wds_format_ledger_row(r)
    end
    local w_ok = (#w_lines == 0) and unlink_atomic_synced(wp) or write_atomic_synced(wp, table.concat(w_lines, "\n") .. "\n")
    local c_lines = {}
    for _, e in ipairs(c_other) do c_lines[#c_lines + 1] = e end
    for _, e in ipairs(c_rem) do c_lines[#c_lines + 1] = e end
    local c_ok = qmi_save_persisted_cids(cp, c_lines)
    pcall(function() qfd:close() end)
    if (not rec_save_err) and w_ok and c_ok and #w_rem == 0 and #c_rem == 0 then return 0 end
    return 1
end

local function wds_stop_cli(qdev, cid, handle, expect_tgen)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    cid = tonumber(cid, 10)
    local hnum = tonumber(handle, 10)
    if not cid or cid < 1 or cid > 254 or not hnum or hnum < 0 then return 2 end
    if not expect_tgen or #expect_tgen == 0 or expect_tgen == "nil" then return 79 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local live_gen = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    local gcmp = qmi_gen_compare(expect_tgen, live_gen)
    if gcmp ~= "match" then
        pcall(function() qfd:close() end)
        return (gcmp == "mismatch") and 79 or 1
    end
    local req = qmi_tlv(0x01, qmi_u32le(hnum))
    local tlvs = qmi_txn(qfd, 0x01, cid, 1, 0x0021, req, 1500)
    if tlvs then
        local res, err = qmi_result_code(tlvs)
        if res == 0 and err == QMI_ERR_NONE then
            pcall(function() qfd:close() end)
            return 0
        end
        if res == 1 and (err == 0x001A or err == 0x0009 or err == 0x0007 or err == 0x0019 or err == 0x004A) then
            pcall(function() qfd:close() end)
            return 0
        end
    end
    local st_tlvs = qmi_txn(qfd, 0x01, cid, 2, 0x0022, "", 1500)
    pcall(function() qfd:close() end)
    if st_tlvs then
        local sres, serr = qmi_result_code(st_tlvs)
        if sres == 1 and (serr == 0x0007 or serr == 0x0009) then return 0 end
        if sres == 0 and serr == QMI_ERR_NONE and st_tlvs[0x01] and #st_tlvs[0x01] >= 1 and st_tlvs[0x01]:byte(1) == 0x01 then
            return 0
        end
    end
    return 1
end

-- Query WDA (service 0x1A) data format (0x0021): returns "link|ul_agg|dl_agg"
local function wda_check_cli(qdev, expect_tgen)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local live_gen = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    if expect_tgen and #expect_tgen > 0 and expect_tgen ~= "nil" and qmi_gen_compare(expect_tgen, live_gen) ~= "match" then
        pcall(function() qfd:close() end); return 79
    end
    local atx = qmi_next_ctl_txid(qdev)
    if not atx then pcall(function() qfd:close() end); return 1 end
    local cp = qmi_cid_ledger_path(qdev)
    local function save_wda_entry(entry)
        local all = qmi_load_persisted_cids(cp)
        local out = {}
        for _, e in ipairs(all) do
            if not (e.gen == live_gen and e.svc == 0x1A and (e.txid == atx or (entry and entry.cid > 0 and e.cid == entry.cid))) then
                out[#out + 1] = e
            end
        end
        if entry then out[#out + 1] = entry end
        return qmi_save_persisted_cids(cp, out)
    end
    if not save_wda_entry({ gen = live_gen, svc = 0x1A, cid = 0, state = "alloc_inflight", txid = atx }) then
        pcall(function() qfd:close() end); return 1
    end
    local atlvs = qmi_txn(qfd, 0x00, 0x00, atx, 0x0022, qmi_tlv(0x01, string.char(0x1A)), 2000)
    local ares, aerr = qmi_result_code(atlvs)
    local acid = (ares == 0 and aerr == QMI_ERR_NONE and atlvs[0x01] and #atlvs[0x01] == 2) and atlvs[0x01]:byte(2) or nil
    if not acid then
        if ares ~= nil then save_wda_entry(nil) end
        pcall(function() qfd:close() end); return 1
    end
    if not save_wda_entry({ gen = live_gen, svc = 0x1A, cid = acid, state = "active", txid = 0 }) then
        local rtx_e = qmi_next_ctl_txid(qdev)
        if rtx_e then qmi_txn(qfd, 0x00, 0x00, rtx_e, 0x0023, qmi_tlv(0x01, string.char(0x1A, acid)), 1000) end
        pcall(function() qfd:close() end); return 1
    end
    local gtlvs = qmi_txn(qfd, 0x1A, acid, 1, 0x0021, "", 2500)
    local gres, gerr = qmi_result_code(gtlvs)
    local rtx = qmi_next_ctl_txid(qdev)
    local rel_ok = false
    if rtx then
        local rtlvs = qmi_txn(qfd, 0x00, 0x00, rtx, 0x0023, qmi_tlv(0x01, string.char(0x1A, acid)), 1000)
        local rres, rerr = qmi_result_code(rtlvs)
        if rres == 0 and (rerr == QMI_ERR_NONE or rerr == QMI_ERR_INVALID_CLIENT_ID) then rel_ok = true end
    end
    if rel_ok then
        local all2, out2 = qmi_load_persisted_cids(cp), {}
        for _, e in ipairs(all2) do if not (e.gen == live_gen and e.svc == 0x1A and e.cid == acid) then out2[#out2 + 1] = e end end
        qmi_save_persisted_cids(cp, out2)
    else
        save_wda_entry({ gen = live_gen, svc = 0x1A, cid = acid, state = "release_pending", txid = 0 })
    end
    pcall(function() qfd:close() end)
    if gres ~= 0 or gerr ~= QMI_ERR_NONE then return 1 end
    local link_p = (gtlvs[0x11] and #gtlvs[0x11] >= 4) and qmi_rd32le(gtlvs[0x11], 1) or 0
    local ul_agg = (gtlvs[0x12] and #gtlvs[0x12] >= 4) and qmi_rd32le(gtlvs[0x12], 1) or 0
    local dl_agg = (gtlvs[0x13] and #gtlvs[0x13] >= 4) and qmi_rd32le(gtlvs[0x13], 1) or 0
    io.write(string.format("%d|%d|%d\n", link_p or 0, ul_agg or 0, dl_agg or 0))
    return 0
end

-- Set WDA (service 0x1A) raw-ip + QMAP aggregation format (0x0020). Refuse if any other live WDS mux owner exists.
local function wda_set_qmap_cli(qdev, ul_agg, dl_agg, expect_tgen, owner_iface)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    ul_agg = tonumber(ul_agg, 10) or 5
    dl_agg = tonumber(dl_agg, 10) or 5
    if not ensure_qmi_device_flock(qdev) then return 75 end
    local wp = qmi_wds_ledger_path(qdev)
    local wf = io.open(wp, "r")
    if wf then
        for line in wf:lines() do
            local row = wds_parse_ledger_row(line)
            if row and row.owner_iface and #row.owner_iface > 0 and row.owner_iface ~= (owner_iface or "") and qmi_owner_pid_alive(row.owner_pid, row.owner_ticks) then
                wf:close()
                return 76
            end
        end
        wf:close()
    end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local live_gen = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    if expect_tgen and #expect_tgen > 0 and expect_tgen ~= "nil" and qmi_gen_compare(expect_tgen, live_gen) ~= "match" then
        pcall(function() qfd:close() end); return 79
    end
    local atx = qmi_next_ctl_txid(qdev)
    if not atx then pcall(function() qfd:close() end); return 1 end
    local cp = qmi_cid_ledger_path(qdev)
    local function save_wda_entry(entry)
        local all = qmi_load_persisted_cids(cp)
        local out = {}
        for _, e in ipairs(all) do
            if not (e.gen == live_gen and e.svc == 0x1A and (e.txid == atx or (entry and entry.cid > 0 and e.cid == entry.cid))) then
                out[#out + 1] = e
            end
        end
        if entry then out[#out + 1] = entry end
        return qmi_save_persisted_cids(cp, out)
    end
    if not save_wda_entry({ gen = live_gen, svc = 0x1A, cid = 0, state = "alloc_inflight", txid = atx }) then
        pcall(function() qfd:close() end); return 1
    end
    local atlvs = qmi_txn(qfd, 0x00, 0x00, atx, 0x0022, qmi_tlv(0x01, string.char(0x1A)), 2000)
    local ares, aerr = qmi_result_code(atlvs)
    local acid = (ares == 0 and aerr == QMI_ERR_NONE and atlvs[0x01] and #atlvs[0x01] == 2) and atlvs[0x01]:byte(2) or nil
    if not acid then
        if ares ~= nil then save_wda_entry(nil) end
        pcall(function() qfd:close() end); return 1
    end
    if not save_wda_entry({ gen = live_gen, svc = 0x1A, cid = acid, state = "active", txid = 0 }) then
        local rtx_e = qmi_next_ctl_txid(qdev)
        if rtx_e then qmi_txn(qfd, 0x00, 0x00, rtx_e, 0x0023, qmi_tlv(0x01, string.char(0x1A, acid)), 1000) end
        pcall(function() qfd:close() end); return 1
    end
    local req = qmi_tlv(0x11, qmi_u32le(2)) .. qmi_tlv(0x12, qmi_u32le(ul_agg)) .. qmi_tlv(0x13, qmi_u32le(dl_agg))
    local stlvs = qmi_txn(qfd, 0x1A, acid, 1, 0x0020, req, 3000)
    local sres, serr = qmi_result_code(stlvs)
    local rtx = qmi_next_ctl_txid(qdev)
    local rel_ok = false
    if rtx then
        local rtlvs = qmi_txn(qfd, 0x00, 0x00, rtx, 0x0023, qmi_tlv(0x01, string.char(0x1A, acid)), 1000)
        local rres, rerr = qmi_result_code(rtlvs)
        if rres == 0 and (rerr == QMI_ERR_NONE or rerr == QMI_ERR_INVALID_CLIENT_ID) then rel_ok = true end
    end
    if rel_ok then
        local all2, out2 = qmi_load_persisted_cids(cp), {}
        for _, e in ipairs(all2) do if not (e.gen == live_gen and e.svc == 0x1A and e.cid == acid) then out2[#out2 + 1] = e end end
        qmi_save_persisted_cids(cp, out2)
    else
        save_wda_entry({ gen = live_gen, svc = 0x1A, cid = acid, state = "release_pending", txid = 0 })
    end
    pcall(function() qfd:close() end)
    return (sres == 0 and serr == QMI_ERR_NONE) and 0 or 1
end

local function wds_start_cli(qdev, cid, family, apn, pdp_idx, auth, user, pass, expect_tgen, mux_id, ep_type, ep_iface)
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    cid = tonumber(cid, 10)
    if not cid or cid < 1 or cid > 254 then return 2 end
    if not expect_tgen or #expect_tgen == 0 or expect_tgen == "nil" then return 79 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    local function check_gen()
        local live_sysfs = resolve_fd_sysfs(qfd) or ""
        local live_gen = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
        local gcmp = qmi_gen_compare(expect_tgen, live_gen)
        if gcmp ~= "match" then return (gcmp == "mismatch") and 79 or 1 end
        return 0
    end
    local gc1 = check_gen()
    if gc1 ~= 0 then pcall(function() qfd:close() end); return gc1 end
    -- Optional QMAP multiplex binding: MUST execute on THIS exact WDS CID before WDS_START_NETWORK_INTERFACE!
    local mux_n = tonumber(mux_id, 10)
    if mux_n and mux_n >= 1 and mux_n <= 16 then
        local ep_t = tonumber(ep_type, 10)
        local ep_i = tonumber(ep_iface, 10)
        if not ep_t or (ep_t ~= 2 and ep_t ~= 3) or not ep_i or ep_i < 0 then
            pcall(function() qfd:close() end)
            return 2
        end
        local breq = qmi_tlv(0x10, qmi_u32le(ep_t) .. qmi_u32le(ep_i)) .. qmi_tlv(0x11, string.char(mux_n))
        local btlvs = qmi_txn(qfd, 0x01, cid, 1, 0x00A2, breq, 4000)
        if not btlvs then
            local gcb = check_gen()
            pcall(function() qfd:close() end)
            return (gcb ~= 0) and gcb or 78
        end
        local bres, berr = qmi_result_code(btlvs)
        if bres ~= 0 or berr ~= QMI_ERR_NONE then
            local gcb = check_gen()
            pcall(function() qfd:close() end)
            return (gcb ~= 0) and gcb or 78
        end
    end
    local fam_norm = tostring(family or ""):lower()
    local fam_byte = (fam_norm == "6" or fam_norm == "ipv6") and 0x06 or 0x04
    local ftlvs = qmi_txn(qfd, 0x01, cid, 2, 0x004D, qmi_tlv(0x01, string.char(fam_byte)), 4000)
    if not ftlvs then
        local gcf = check_gen()
        pcall(function() qfd:close() end)
        return (gcf ~= 0) and gcf or 1
    end
    local gc2 = check_gen()
    if gc2 ~= 0 then pcall(function() qfd:close() end); return gc2 end
    local req = ""
    if apn and apn ~= "__OMIT_APN__" then
        if #apn > 0 then req = req .. qmi_tlv(0x14, apn) end
    end
    local auth_norm = tostring(auth or ""):lower()
    local auth_code = (auth_norm == "pap" and 1) or (auth_norm == "chap" and 2) or (auth_norm == "both" and 3) or nil
    if auth_code then req = req .. qmi_tlv(0x16, string.char(auth_code)) end
    if user and #user > 0 then req = req .. qmi_tlv(0x17, user) end
    if pass and #pass > 0 then req = req .. qmi_tlv(0x18, pass) end
    if fam_norm == "4" or fam_norm == "ipv4" or fam_norm == "6" or fam_norm == "ipv6" then
        req = req .. qmi_tlv(0x19, string.char(fam_byte))
    end
    local pidx = tonumber(pdp_idx, 10)
    if pidx and pidx >= 1 and pidx <= 255 then
        req = req .. qmi_tlv(0x31, string.char(pidx))
    end
    local tlvs = qmi_txn(qfd, 0x01, cid, 3, 0x0020, req, 10000)
    if not tlvs then
        local gc_err = check_gen()
        pcall(function() qfd:close() end)
        return (gc_err ~= 0) and gc_err or 1
    end
    local sres, serr = qmi_result_code(tlvs)
    if sres ~= 0 or serr ~= QMI_ERR_NONE or not tlvs[0x01] or #tlvs[0x01] < 4 then
        local gc_fail = check_gen()
        -- Surface explicit PDP-type/address-family rejection (call end reason TLV 0x10/0x11) for evidence-gated IPV4V6->IP fallback
        if tlvs[0x11] and #tlvs[0x11] >= 4 then
            local cer_type = qmi_rd16le(tlvs[0x11], 1) or 0
            local cer_code = qmi_rd16le(tlvs[0x11], 3) or 0
            io.stderr:write(string.format("WDS_VERBOSE_CER:%d:%d\n", cer_type, cer_code))
        end
        pcall(function() qfd:close() end)
        return (gc_fail ~= 0) and gc_fail or 1
    end
    local handle = qmi_rd32le(tlvs[0x01], 1)
    local gc3 = check_gen()
    pcall(function() qfd:close() end)
    if gc3 ~= 0 or not handle then return (gc3 ~= 0) and gc3 or 1 end
    io.write(string.format("%.0f\n", math.floor(tonumber(handle) or 0)))
    return 0
end

-- Session-aware USSD CLI on a single open AT FD (supports delayed +CUSD URC after OK, UCS-2 hex decoding,
-- interactive m=1 sessions, and guaranteed AT+CUSD=2 cleanup on cancel/end/timeout). NEVER logs USSD payload!
local function ussd_cli(port, code, is_cancel, expect_sysfs, timeout_ms)
    if not port or #port == 0 then
        io.write('{"success":false,"code":"no_port","message":"Không tìm thấy cổng AT Modem!"}\n')
        return 1
    end
    local pst = verify_port_sysfs_status(port, expect_sysfs)
    if pst == "absent" then
        io.write('{"success":false,"code":"card_disconnected","message":"Modem đã ngắt kết nối!"}\n')
        return 72
    elseif pst == "mismatch" then
        io.write('{"success":false,"code":"card_identity_mismatch","message":"Danh tính modem không khớp!"}\n')
        return 79
    end
    local fd, open_rc = open_at_fd(port)
    if not fd then
        io.write('{"success":false,"code":"modem_busy","message":"Cổng AT đang bận hoặc không mở được!"}\n')
        return (open_rc == 75) and 75 or 1
    end
    local fst = verify_fd_sysfs_status(fd, expect_sysfs)
    if fst ~= "ok" then
        fd:close()
        io.write('{"success":false,"code":"card_identity_mismatch","message":"Modem thay đổi khi mở cổng AT!"}\n')
        return (fst == "absent") and 72 or 79
    end
    local function cancel_session()
        pcall(send_raw_at, fd, "AT+CUSD=2", 1500)
    end
    if is_cancel then
        cancel_session()
        fd:close()
        io.write('{"success":true,"session_active":false,"response":"","message":"Đã kết thúc phiên USSD (AT+CUSD=2)."}\n')
        return 0
    end
    local clean_code = tostring(code or ""):gsub('[\r\n"]', "")
    if #clean_code == 0 or #clean_code > 64 then
        fd:close()
        io.write('{"success":false,"code":"invalid_code","message":"Mã USSD không hợp lệ!"}\n')
        return 2
    end
    local to_ms = tonumber(timeout_ms, 10) or 12000
    if to_ms < 2000 then to_ms = 2000 elseif to_ms > 20000 then to_ms = 20000 end
    -- Write AT+CUSD=1,"<code>",15 and read until +CUSD: URC arrives (OK may arrive first!)
    local cmd = string.format('AT+CUSD=1,"%s",15\r', clean_code)
    local buf = ""
    local ok_w = pcall(function() fd:write(cmd) end)
    if not ok_w then
        cancel_session()
        fd:close()
        io.write('{"success":false,"code":"write_failed","message":"Không gửi được lệnh AT+CUSD!"}\n')
        return 1
    end
    local elapsed = 0
    local step = 100
    local status_m, raw_msg, dcs_n = nil, nil, nil
    local got_error = false
    while elapsed < to_ms do
        local chunk = nil
        local p_res = nixio.poll({ { fd = fd, events = nixio.poll_flags("in") } }, step)
        if p_res and p_res > 0 then
            local ok_r, data = pcall(function() return fd:read(2048) end)
            if ok_r and data and #data > 0 then chunk = data end
        end
        if chunk then
            buf = buf .. chunk
            local m, body, dcs = buf:match('%+CUSD:%s*(%d+)%s*,%s*"([^"]*)"%s*,?%s*(%d*)')
            if m then
                status_m = tonumber(m, 10)
                raw_msg = body
                dcs_n = tonumber(dcs, 10)
                break
            end
            local m_only = buf:match('%+CUSD:%s*([2345])%s*[\r\n]')
            if m_only then
                status_m = tonumber(m_only, 10)
                raw_msg = ""
                dcs_n = 15
                break
            end
            if is_terminal_error(buf) then
                got_error = true
                break
            end
        end
        elapsed = elapsed + step
    end
    if status_m == nil then
        cancel_session()
        fd:close()
        if got_error then
            io.write('{"success":false,"session_active":false,"code":"ussd_error","message":"Modem hoặc nhà mạng từ chối mã USSD (đã gửi AT+CUSD=2 đóng phiên)."}\n')
            return 3
        end
        io.write('{"success":false,"session_active":false,"code":"ussd_timeout","message":"Hết thời gian chờ phản hồi +CUSD (đã gửi AT+CUSD=2 đóng phiên an toàn)."}\n')
        return 4
    end
    local decoded = raw_msg or ""
    -- Decode UCS-2 hex when DCS is 72 (or 0x48) or body looks like pure UCS-2 hex multiple of 4 chars
    if #decoded > 0 and ((dcs_n == 72 or dcs_n == 8 or dcs_n == 24) or (#decoded >= 8 and (#decoded % 4 == 0) and decoded:match("^[0-9A-Fa-f]+$"))) then
        local ok_u, u_txt = pcall(ucs2_to_utf8, decoded)
        if ok_u and u_txt and #u_txt > 0 then decoded = u_txt end
    end
    local sess_active = (status_m == 1)
    if not sess_active then
        cancel_session()
    end
    fd:close()
    io.write(string.format('{"success":true,"status":%d,"session_active":%s,"dcs":%d,"response":"%s"}\n',
        status_m or 0, sess_active and "true" or "false", dcs_n or 15, json_esc_str(decoded)))
    return 0
end

local function unlock_bts_cli(port, expect_sysfs, expect_imei, expect_tgen)
    if not port or #port == 0 then return 2 end
    if expect_sysfs and #expect_sysfs > 0 and verify_port_sysfs_status(port, expect_sysfs) ~= "ok" then
        return 2
    end
    local fd, open_rc = open_at_fd(port)
    if not fd then
        return (open_rc == 75) and 75 or 2
    end
    local function verify_same_identity()
        if expect_sysfs and #expect_sysfs > 0 and verify_fd_sysfs_status(fd, expect_sysfs) ~= "ok" then
            return false
        end
        if expect_imei and #expect_imei >= 15 then
            local lim = read_imei_on_fd(fd) or ""
            if not str_id_eq(lim, expect_imei, 15) then return false end
        end
        if expect_tgen and #expect_tgen > 0 and expect_tgen ~= "nil" then
            local lsys = resolve_fd_sysfs(fd) or ""
            local lgen = qmi_transport_gen_tag(fd, port, lsys)
            if qmi_gen_compare(expect_tgen, lgen) ~= "match" then return false end
        end
        return true
    end
    local function single_ok_on_fd(resp)
        if not resp or is_terminal_error(resp) then return false end
        local ok_cnt = 0
        for ln in tostring(resp):gmatch("[^\r\n]+") do
            local tr = ln:match("^%s*(.-)%s*$")
            if tr == "OK" then ok_cnt = ok_cnt + 1 end
        end
        if ok_cnt ~= 1 then return false end
        if expect_sysfs and #expect_sysfs > 0 and verify_fd_sysfs_status(fd, expect_sysfs) ~= "ok" then
            return false
        end
        return true
    end
    local function has_qnwlock_zero(resp, kind)
        if not single_ok_on_fd(resp) then return false end
        local pat = '%+QNWLOCK:%s*"common/' .. kind .. '"%s*,%s*0%f[^0-9]'
        return tostring(resp):find(pat) ~= nil
    end
    if not verify_same_identity() then
        pcall(function() fd:close() end)
        return 2
    end
    local r4 = send_raw_at(fd, 'AT+QNWLOCK="common/4g",0', 2500)
    if not single_ok_on_fd(r4) then
        local gone = expect_sysfs and #expect_sysfs > 0 and verify_fd_sysfs_status(fd, expect_sysfs) ~= "ok"
        pcall(function() fd:close() end)
        return gone and 2 or 4
    end
    local rb4 = send_raw_at(fd, 'AT+QNWLOCK="common/4g"', 2000)
    if not has_qnwlock_zero(rb4, "4g") then
        pcall(function() fd:close() end)
        return 4
    end
    local rc_unlock = 4
    local r5 = send_raw_at(fd, 'AT+QNWLOCK="common/5g",0', 2500)
    if single_ok_on_fd(r5) then
        local rb5 = send_raw_at(fd, 'AT+QNWLOCK="common/5g"', 2000)
        if has_qnwlock_zero(rb5, "5g") then
            rc_unlock = 0
        end
    else
        local cap = send_raw_at(fd, 'AT+QNWLOCK=?', 2000)
        if single_ok_on_fd(cap) and tostring(cap):find('"common/4g"', 1, true)
           and not tostring(cap):find('"common/5g"', 1, true)
           and tostring(cap):match('%+QNWLOCK:.*%(%s*%d') then
            rc_unlock = 5
        end
    end
    if rc_unlock ~= 0 and rc_unlock ~= 5 then
        pcall(function() fd:close() end)
        return 4
    end
    if not verify_same_identity() then
        pcall(function() fd:close() end)
        return 6
    end
    pcall(function() fd:close() end)
    return rc_unlock
end

local function rf_identity_cli(port)
    if not port or #port == 0 then return 2 end
    local fd, open_rc = open_at_fd(port)
    if not fd then
        if open_rc == 75 then return 75 end
        return 1
    end
    local live_sysfs = resolve_fd_sysfs(fd) or ""
    send_raw_at(fd, "ATE0", 800)
    local ati = send_raw_at(fd, "ATI", 1500) or ""
    local imei = read_imei_on_fd(fd) or ""
    if #imei < 15 then imei = norm_imei15(ati) or "" end
    local cgmm = send_raw_at(fd, "AT+CGMM", 1200) or ""
    local sn_resp = ""
    if is_terminal_ok(ati) or #imei == 15 or is_terminal_ok(cgmm) then
        for _, scmd in ipairs({"AT+EGMR=0,5", "AT!NVSERIAL?", "AT+CFSN", "AT+CGSN=0"}) do
            local r = send_raw_at(fd, scmd, 1200) or ""
            if is_terminal_ok(r) then
                sn_resp = sn_resp .. scmd .. "\n" .. r .. "\n"
            end
        end
    end
    fd:close()
    io.write(string.format(
        '{"ok":true,"port":"%s","sysfs":"%s","ati":"%s","imei":"%s","cgmm":"%s","sn_raw":"%s"}\n',
        json_esc_str(port), json_esc_str(live_sysfs), json_esc_str(ati), json_esc_str(imei),
        json_esc_str(cgmm), json_esc_str(sn_resp)
    ))
    io.stdout:flush()
    return 0
end

-- Transaction-ID-matched MBIM deactivate + close (immune to stock umbim mbim-dev.c#L111 missing tid check)
local function mbim_close_cli(mdev, base_tid, expect_tgen)
    if not mdev or not mdev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    if not expect_tgen or #expect_tgen == 0 or expect_tgen == "nil" then return 79 end
    local tid = tonumber(base_tid, 10)
    if not tid or tid < 1 then tid = 2 end
    if nixio.fs.stat(mdev, "type") == "chr" and not ensure_qmi_device_flock(mdev) then return 75 end
    local fd = nixio.open(mdev, nixio.open_flags("rdwr", "nonblock"))
    if not fd then return 76 end
    local live_sysfs = resolve_fd_sysfs(fd) or ""
    local live_gen = qmi_transport_gen_tag(fd, mdev, live_sysfs)
    local UUID_PAT = "[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]%-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]"
    local function is_strong_v3_gen(t)
        if type(t) ~= "string" or t:find("[\r\n]") then return false end
        local bid, sysp, h = t:match("^v3:b=([^;|%s]+);s=(/sys/[^;|%s]+);h=([^;|%s]+);r=%d+;i=%d+;c=%d+$")
        if not bid or not sysp or not h then return false end
        if not bid:match("^" .. UUID_PAT .. "$") then return false end
        local uport, uvid, upid, user, ubus, udev = h:match("^usb:([^:]+):([^:]+):([^:]+):([^:]*):(%d+):(%d+)$")
        if uport then
            if not uport:match("^%d+%-%d+[%d%.]*$") or uport:find("%.%.") or uport:sub(-1) == "." then return false end
            if uvid:match("^%x%x%x%x$") == nil or upid:match("^%x%x%x%x$") == nil then return false end
            return user:gsub("%%[0-9A-F][0-9A-F]", ""):match("^[A-Za-z0-9%._%-]*$") ~= nil
        end
        if h:match("^pci:%x%x%x%x:%x%x:%x%x%.%x:0x%x%x%x%x:0x%x%x%x%x$") then return true end
        return false
    end
    local function is_legacy_v2_strong(t)
        if type(t) ~= "string" or t:find("[\r\n]") then return false end
        local bid, sysp, h = t:match("^v2:b=([^;|%s]+);s=(/sys/[^;|%s]+);h=([^;|%s]+);r=%d+;i=%d+;c=%d+$")
        if not bid or not sysp or not h then return false end
        if not bid:match("^" .. UUID_PAT .. "$") then return false end
        local uport, uvid, upid = h:match("^usb:([^:]+):(%x%x%x%x):(%x%x%x%x):.*:%d+:%d+$")
        if uport then
            if not uport:match("^%d+%-%d+[%d%.]*$") or uport:find("%.%.") or uport:sub(-1) == "." then return false end
            return uvid ~= nil and upid ~= nil
        end
        if h:match("^pci:%x%x%x%x:%x%x:%x%x%.%x:0x%x%x%x%x:0x%x%x%x%x$") then return true end
        return false
    end
    local function extract_valid_boot_id(t)
        if type(t) ~= "string" or t:find("[\r\n]") then return nil end
        if is_strong_v3_gen(t) then
            return t:match("^v3:b=([^;]+);")
        end
        if is_legacy_v2_strong(t) then
            return t:match("^v2:b=([^;]+);")
        end
        local wb = t:match("^v2:weak:(" .. UUID_PAT .. "):[A-Za-z0-9%._:/%-]+$")
        if wb then return wb end
        local lb = t:match("^v2:(" .. UUID_PAT .. "):[A-Za-z0-9%._:/%-]+$")
        if lb then return lb end
        return nil
    end
    local gcmp
    if is_strong_v3_gen(expect_tgen) and is_strong_v3_gen(live_gen) then
        gcmp = (expect_tgen == live_gen) and "match" or "mismatch"
    elseif (is_legacy_v2_strong(expect_tgen) and is_strong_v3_gen(live_gen)) or (is_strong_v3_gen(expect_tgen) and is_legacy_v2_strong(live_gen)) then
        local eb = extract_valid_boot_id(expect_tgen)
        local lb = extract_valid_boot_id(live_gen)
        if eb and lb and eb ~= lb then
            gcmp = "mismatch"
        else
            local v2s = is_legacy_v2_strong(expect_tgen) and expect_tgen or live_gen
            local v3s = is_strong_v3_gen(expect_tgen) and expect_tgen or live_gen
            if v2s:find(";h=pci:", 1, true) or v3s:find(";h=pci:", 1, true) then
                gcmp = (v3s:sub(4) == v2s:sub(4)) and "match" or "mismatch"
            elseif not v3s:find("%", 1, true) then
                gcmp = (v3s:sub(4) == v2s:sub(4)) and "match" or "mismatch"
            else
                local s2, s3 = qmi_v2_v3_strip_usb_serial(v2s), qmi_v2_v3_strip_usb_serial(v3s)
                gcmp = (s2 and s3 and s2 == s3) and "unresolved" or "mismatch"
            end
        end
    else
        local eb = extract_valid_boot_id(expect_tgen)
        local lb = extract_valid_boot_id(live_gen)
        if eb and lb and eb ~= lb then
            gcmp = "mismatch"
        else
            gcmp = "unresolved"
        end
    end
    if gcmp ~= "match" then
        pcall(function() fd:close() end)
        return (gcmp == "mismatch") and 79 or 76
    end
    local uuid_bc = "\162\137\204\51\188\187\139\79\182\176\19\62\194\170\230\223"
    local uuid_inet = "\126\94\42\126\78\111\114\114\115\107\101\110\126\94\42\126"
    local function mbim_write_all(pkt)
        local pos, total, elapsed = 1, #pkt, 0
        local fds = {{fd = fd, events = nixio.poll_flags("out")}}
        while pos <= total do
            local n = fd:write(pkt:sub(pos))
            if n and n > 0 then
                pos = pos + n
            else
                if elapsed >= 1500 then return false end
                nixio.poll(fds, 50)
                elapsed = elapsed + 50
            end
        end
        return true
    end
    local function mbim_wait_reply(want_type, want_tid, timeout_ms, check_cid12)
        local fds = {{fd = fd, events = nixio.poll_flags("in")}}
        local start_ms, elapsed, rxbuf = read_mono_ms(), 0, ""
        while elapsed < timeout_ms do
            local ready = nixio.poll(fds, 100)
            if ready == true or (type(ready) == "number" and ready > 0) then
                local chunk = fd:read(8192)
                if chunk and #chunk > 0 then
                    rxbuf = rxbuf .. chunk
                    while #rxbuf >= 12 do
                        local mtype = qmi_rd32le(rxbuf, 1)
                        local mlen = qmi_rd32le(rxbuf, 5)
                        local mtid = qmi_rd32le(rxbuf, 9)
                        if not mlen or mlen < 12 or mlen > 65536 then
                            rxbuf = ""
                            break
                        end
                        if #rxbuf < mlen then break end
                        local pkt = rxbuf:sub(1, mlen)
                        rxbuf = rxbuf:sub(mlen + 1)
                        if mtype == 0x80000004 and mtid == want_tid and #pkt >= 16 then
                            if qmi_rd32le(pkt, 13) == 2 then
                                return "not_opened"
                            end
                        end
                        if mtype == want_type and mtid == want_tid then
                            if check_cid12 then
                                if #pkt >= 48 and qmi_rd32le(pkt, 13) == 1 and qmi_rd32le(pkt, 17) == 0 and pkt:sub(21, 36) == uuid_bc and qmi_rd32le(pkt, 37) == 12 then
                                    local st = qmi_rd32le(pkt, 41)
                                    local ilen = qmi_rd32le(pkt, 45)
                                    if st == 0 then
                                        if ilen and ilen >= 36 and #pkt >= (48 + ilen) and #pkt >= 84 then
                                            local sess_id = qmi_rd32le(pkt, 49)
                                            local act_state = qmi_rd32le(pkt, 53)
                                            if sess_id == 0 and act_state == 3 then
                                                return 0
                                            end
                                        end
                                    elseif st ~= nil then
                                        return st
                                    end
                                end
                            else
                                if #pkt >= 16 then
                                    return qmi_rd32le(pkt, 13)
                                end
                            end
                        end
                    end
                end
            end
            if start_ms > 0 then
                local now_ms = read_mono_ms()
                elapsed = (now_ms >= start_ms) and math.max(elapsed + 100, now_ms - start_ms) or (elapsed + 100)
            else
                elapsed = elapsed + 100
            end
        end
        return nil
    end
    local info = qmi_u32le(0) .. qmi_u32le(0) .. string.rep("\0", 36) .. uuid_inet
    local cmd_pkt = qmi_u32le(0x00000003) .. qmi_u32le(48 + #info) .. qmi_u32le(tid)
        .. qmi_u32le(1) .. qmi_u32le(0) .. uuid_bc .. qmi_u32le(12) .. qmi_u32le(1) .. qmi_u32le(#info) .. info
    local ok_close = false
    if mbim_write_all(cmd_pkt) then
        local st1 = mbim_wait_reply(0x80000003, tid, 2500, true)
        if st1 == "not_opened" then
            pcall(function() fd:close() end)
            return 79
        elseif st1 == 0 or st1 == 15 then
            local close_tid = tid + 1
            local close_pkt = qmi_u32le(0x00000002) .. qmi_u32le(12) .. qmi_u32le(close_tid)
            if mbim_write_all(close_pkt) then
                local st2 = mbim_wait_reply(0x80000002, close_tid, 2000, false)
                if st2 == 0 or st2 == "not_opened" then
                    ok_close = true
                end
            end
        end
    end
    pcall(function() fd:close() end)
    return ok_close and 0 or 1
end

local function fcc_unlock_cli(ctrl_dev, tmode)
    if not ctrl_dev or not ctrl_dev:match("^/dev/[A-Za-z0-9_.-]+$") then return 2 end
    if nixio.fs.stat(ctrl_dev, "type") ~= "chr" then return 1 end
    if not ensure_qmi_device_flock(ctrl_dev) then return 75 end
    local fd = nixio.open(ctrl_dev, nixio.open_flags("rdwr", "nonblock"))
    if not fd then return 1 end

    local tx = 1
    local function next_tx()
        tx = tx + 1
        if tx > 65000 then tx = 2 end
        return tx
    end

    local txn_fn = nil
    local mbim_tid = 1
    local uuid_qmux = "\209\163\11\194\249\122\110\67\191\101\199\226\79\176\240\211"

    local function mbim_write_pkt(pkt)
        local pos, total, elapsed = 1, #pkt, 0
        local fds = {{fd = fd, events = nixio.poll_flags("out")}}
        while pos <= total do
            local n = fd:write(pkt:sub(pos))
            if n and n > 0 then
                pos = pos + n
            else
                if elapsed >= 1500 then return false end
                nixio.poll(fds, 50)
                elapsed = elapsed + 50
            end
        end
        return true
    end

    local function mbim_read_msg(want_type, want_tid, timeout_ms)
        local fds = {{fd = fd, events = nixio.poll_flags("in")}}
        local start_ms, elapsed, rxbuf = read_mono_ms(), 0, ""
        while elapsed < timeout_ms do
            local ready = nixio.poll(fds, 100)
            if ready == true or (type(ready) == "number" and ready > 0) then
                local chunk = fd:read(8192)
                if chunk and #chunk > 0 then
                    rxbuf = rxbuf .. chunk
                    while #rxbuf >= 12 do
                        local mtype = qmi_rd32le(rxbuf, 1)
                        local mlen = qmi_rd32le(rxbuf, 5)
                        local mtid = qmi_rd32le(rxbuf, 9)
                        if not mlen or mlen < 12 or mlen > 65536 then rxbuf = ""; break end
                        if #rxbuf < mlen then break end
                        local pkt = rxbuf:sub(1, mlen)
                        rxbuf = rxbuf:sub(mlen + 1)
                        if mtype == want_type and mtid == want_tid then
                            return pkt
                        end
                    end
                end
            end
            local now_ms = read_mono_ms()
            elapsed = (start_ms > 0 and now_ms >= start_ms) and math.max(elapsed + 100, now_ms - start_ms) or (elapsed + 100)
        end
        return nil
    end

    if tmode == "mbim" then
        local open_pkt = qmi_u32le(0x00000001) .. qmi_u32le(16) .. qmi_u32le(1) .. qmi_u32le(4096)
        local open_ok = false
        if mbim_write_pkt(open_pkt) then
            local rep = mbim_read_msg(0x80000001, 1, 2000)
            if rep and #rep >= 16 and qmi_rd32le(rep, 13) == 0 then open_ok = true end
        end
        if not open_ok then
            pcall(function() fd:close() end)
            return 1
        end
        txn_fn = function(svc, cid, req_tx, mid, tlvs_str, to_ms)
            tlvs_str = tlvs_str or ""
            local sdu
            if svc == 0x00 then
                sdu = string.char(0x00, band(req_tx, 0xFF)) .. qmi_u16le(mid) .. qmi_u16le(#tlvs_str) .. tlvs_str
            else
                sdu = string.char(0x00) .. qmi_u16le(req_tx) .. qmi_u16le(mid) .. qmi_u16le(#tlvs_str) .. tlvs_str
            end
            local info = string.char(0x01) .. qmi_u16le(5 + #sdu) .. string.char(0x00, band(svc, 0xFF), band(cid, 0xFF)) .. sdu
            mbim_tid = mbim_tid + 1
            local cmd_pkt = qmi_u32le(0x00000003) .. qmi_u32le(48 + #info) .. qmi_u32le(mbim_tid)
                .. qmi_u32le(1) .. qmi_u32le(0) .. uuid_qmux .. qmi_u32le(1) .. qmi_u32le(1) .. qmi_u32le(#info) .. info
            if not mbim_write_pkt(cmd_pkt) then return nil end
            local rep = mbim_read_msg(0x80000003, mbim_tid, to_ms or 2500)
            if not rep or #rep < 48 or qmi_rd32le(rep, 41) ~= 0 then return nil end
            local ilen = qmi_rd32le(rep, 45)
            if not ilen or ilen < 12 or #rep < (48 + ilen) then return nil end
            local qf = rep:sub(49, 48 + ilen)
            if #qf < 12 or qf:byte(1) ~= 0x01 or qf:byte(5) ~= band(svc, 0xFF) or qf:byte(6) ~= band(cid, 0xFF) then return nil end
            local sdu_pos = 7
            local hdr_sz = (svc == 0x00) and 6 or 7
            if #qf < (sdu_pos + hdr_sz - 1) then return nil end
            local r_mid = qmi_rd16le(qf, sdu_pos + ((svc == 0x00) and 2 or 3))
            local r_tlen = qmi_rd16le(qf, sdu_pos + ((svc == 0x00) and 4 or 5))
            local tlv_start = sdu_pos + ((svc == 0x00) and 6 or 7)
            if r_mid ~= mid or not r_tlen or (tlv_start + r_tlen - 1) > #qf then return nil end
            return qmi_parse_tlvs(qf, tlv_start, tlv_start + r_tlen - 1)
        end
    else
        txn_fn = function(svc, cid, req_tx, mid, tlvs_str, to_ms)
            return qmi_txn(fd, svc, cid, req_tx, mid, tlvs_str, to_ms or 2500)
        end
    end

    local dms_cid = nil
    local at = txn_fn(0x00, 0x00, 1, 0x0022, qmi_tlv(0x01, string.char(0x02)), 2500)
    if at and at[0x01] and #at[0x01] >= 2 and at[0x01]:byte(1) == 0x02 then
        dms_cid = at[0x01]:byte(2)
    end
    local ok_res = false
    if dms_cid then
        local om = txn_fn(0x02, dms_cid, next_tx(), 0x002D, "", 2000)
        if om and om[0x01] and #om[0x01] >= 1 and om[0x01]:byte(1) == 0x00 then
            ok_res = true
        else
            local f1 = txn_fn(0x02, dms_cid, next_tx(), 0x555F, "", 2500)
            local r1, e1 = qmi_result_code(f1)
            local f2 = txn_fn(0x02, dms_cid, next_tx(), 0x5571, qmi_tlv(0x01, string.char(0x00)), 2500)
            local r2, e2 = qmi_result_code(f2)
            local f3 = txn_fn(0x02, dms_cid, next_tx(), 0x002E, qmi_tlv(0x01, string.char(0x00)), 2500)
            local r3, e3 = qmi_result_code(f3)
            if (r1 == 0 and e1 == 0) or (r2 == 0 and e2 == 0) or (r3 == 0 and e3 == 0) then
                ok_res = true
            else
                local om2 = txn_fn(0x02, dms_cid, next_tx(), 0x002D, "", 2000)
                if om2 and om2[0x01] and #om2[0x01] >= 1 and om2[0x01]:byte(1) == 0x00 then
                    ok_res = true
                end
            end
        end
        txn_fn(0x00, 0x00, next_tx(), 0x0023, qmi_tlv(0x01, string.char(0x02, dms_cid)), 1500)
    end
    if tmode == "mbim" then
        mbim_tid = mbim_tid + 1
        local close_pkt = qmi_u32le(0x00000002) .. qmi_u32le(12) .. qmi_u32le(mbim_tid)
        if mbim_write_pkt(close_pkt) then
            mbim_read_msg(0x80000002, mbim_tid, 1500)
        end
    end
    pcall(function() fd:close() end)
    return ok_res and 0 or 1
end

local function run_qmi_session(qdev, expect_sysfs, expect_iccid, op_fn, require_iccid)
    -- P1-10: Refuse direct Lua QMI on endpoints owned by an uncoordinated stock proto=qmi interface!
    if is_uncoordinated_stock_qmi(qdev, false) then return 74 end
    if not ensure_qmi_device_flock(qdev) then return 75 end
    if os.getenv("_DD_CM_QMI_RECONCILE") ~= "1" and is_uncoordinated_stock_qmi(qdev, true) then return 74 end
    local pst = verify_port_sysfs_status(qdev, expect_sysfs)
    if pst == "absent" then return 72 elseif pst == "mismatch" then return 79 end
    local qfd = nixio.open(qdev, nixio.open_flags("rdwr", "nonblock"))
    if not qfd then return 1 end
    -- Shared per-endpoint QMI flock serializes every caller on qdev; NEVER blindly drain cdc-wdm queue!
    local live_sysfs = resolve_fd_sysfs(qfd) or ""
    local fst = verify_fd_sysfs_status(qfd, expect_sysfs)
    if fst ~= "ok" then
        pcall(function() qfd:close() end)
        return (fst == "absent") and 72 or 79
    end

    local gen_tag = qmi_transport_gen_tag(qfd, qdev, live_sysfs)
    local cid_path = qmi_cid_ledger_path(qdev)
    local loaded_cids = qmi_load_persisted_cids(cid_path)
    local persisted_cids = {}
    local discarded_foreign = false
    local foreign_cids, has_foreign_owner = qmi_load_foreign_cids(qdev, gen_tag, live_sysfs)
    -- Add P1 #5: Partition ledger by CURRENT device+transport generation — NEVER send CTL Release for a replaced modem's CIDs!
    for _, entry in ipairs(loaded_cids) do
        if entry.gen == gen_tag then
            persisted_cids[#persisted_cids + 1] = entry
        else
            discarded_foreign = true
        end
    end
    local session_cids = {}
    local blocked_svcs = {}
    local svc_tx = 1
    local function next_ctl_tx()
        return qmi_next_ctl_txid(qdev)
    end
    local function next_svc_tx()
        local v = svc_tx; svc_tx = (svc_tx % 65534) + 1; return v
    end
    -- P1-11 & P2-11: Accept ONLY QMI_ERR_NONE (0x0000) with matching echoed (svc, cid) OR QMI_ERR_INVALID_CLIENT_ID (0x0007)!
    local function release_one_cid(svc, cid)
        if not cid or cid <= 0 then return false end
        for _ = 1, 3 do
            local tx = next_ctl_tx()
            if not tx then return false end
            local tlvs = qmi_txn(qfd, 0x00, 0x00, tx, 0x0023, qmi_tlv(0x01, string.char(svc, cid)), 1500)
            if qmi_ctl_release_matches(tlvs, svc, cid) then return true end
        end
        return false
    end
    local function persist_all_tracked()
        local merged = {}
        for _, e in ipairs(persisted_cids) do
            if not e._done then merged[#merged + 1] = e end
        end
        for _, e in ipairs(session_cids) do merged[#merged + 1] = e end
        return qmi_save_persisted_cids(cid_path, merged)
    end
    -- Reconcile matching-generation orphaned & ambiguous CIDs BEFORE allocating new ones!
    if #persisted_cids > 0 or discarded_foreign then
        local still_orphaned = {}
        local unresolved_alloc = {}
        for _, entry in ipairs(persisted_cids) do
            if entry.state == "INTENT" or entry.state == "SENT" then
                local late_cid, late_st = qmi_wait_delayed_ctl_alloc(qfd, entry.txid, entry.svc, 300)
                if late_st == "allocated" and late_cid then
                    local fk = tostring(entry.svc) .. ":" .. tostring(late_cid)
                    if foreign_cids[fk] then
                        entry.cid = late_cid
                        entry.state = "ALLOCATED"
                        entry.txid = 0
                        still_orphaned[#still_orphaned + 1] = entry
                        blocked_svcs[entry.svc] = true
                    else
                        entry.cid = late_cid
                        entry.state = "RELEASE_PENDING"
                        entry.txid = 0
                        if not persist_all_tracked() then
                            pcall(function() qfd:close() end)
                            return 1
                        end
                        if release_one_cid(entry.svc, late_cid) then
                            entry._done = true
                        else
                            still_orphaned[#still_orphaned + 1] = entry
                            blocked_svcs[entry.svc] = true
                        end
                    end
                elseif late_st == "rejected" then
                    entry._done = true
                else
                    local rec_u = { gen = gen_tag, svc = entry.svc, cid = 0, state = "SENT", txid = entry.txid }
                    entry.cid = 0
                    entry.state = "SENT"
                    still_orphaned[#still_orphaned + 1] = rec_u
                    unresolved_alloc[#unresolved_alloc + 1] = rec_u
                    blocked_svcs[entry.svc] = true
                end
            elseif entry.cid and entry.cid > 0 then
                local fk = tostring(entry.svc) .. ":" .. tostring(entry.cid)
                if foreign_cids[fk] then
                    -- Never release a CID tracked by another owner's ledger!
                    still_orphaned[#still_orphaned + 1] = entry
                    blocked_svcs[entry.svc] = true
                else
                    if entry.state ~= "RELEASE_PENDING" then
                        entry.state = "RELEASE_PENDING"
                        if not persist_all_tracked() then
                            pcall(function() qfd:close() end)
                            return 1
                        end
                    end
                    if release_one_cid(entry.svc, entry.cid) then
                        entry._done = true
                    else
                        still_orphaned[#still_orphaned + 1] = entry
                        blocked_svcs[entry.svc] = true
                    end
                end
            else
                entry._done = true
            end
        end
        -- Bounded reconcile: if unknown allocations remain AND this stack is sole QMI owner, attempt CTL_SYNC (0x0027) transport reset!
        if #unresolved_alloc > 0 and not has_foreign_owner and #still_orphaned == #unresolved_alloc then
            local stx = next_ctl_tx()
            if stx then
                local stlvs = qmi_txn(qfd, 0x00, 0x00, stx, 0x0027, "", 1500)
                local sres, serr = qmi_result_code(stlvs)
                if sres == 0 and serr == QMI_ERR_NONE then
                    still_orphaned = {}
                    blocked_svcs = {}
                end
            end
        end
        persisted_cids = still_orphaned
        if not persist_all_tracked() then
            pcall(function() qfd:close() end)
            return 1
        end
    end
    -- P2-11: 3-state CID journaling: INTENT (fsync before write) -> SENT (fsync on write) -> ALLOCATED / RELEASE_PENDING!
    local function alloc_cid(svc)
        if blocked_svcs[svc] then return nil end
        local tx = next_ctl_tx()
        if not tx then return nil end
        local rec = { gen = gen_tag, svc = svc, cid = 0, state = "INTENT", txid = tx }
        session_cids[#session_cids + 1] = rec
        local rec_idx = #session_cids
        if not persist_all_tracked() then
            table.remove(session_cids, rec_idx)
            return nil
        end
        local write_issued = false
        local tlvs, t_err = qmi_txn(qfd, 0x00, 0x00, tx, 0x0022, qmi_tlv(0x01, string.char(svc)), 2500, function(_, wrote_any)
            if wrote_any then
                write_issued = true
                rec.state = "SENT"
                if not persist_all_tracked() then
                    blocked_svcs[svc] = true
                end
            end
        end)
        if not write_issued then
            table.remove(session_cids, rec_idx)
            persist_all_tracked()
            return nil
        end
        if not tlvs then
            if t_err == "malformed" then
                rec.state = "SENT"
                blocked_svcs[svc] = true
                persist_all_tracked()
                return nil
            end
            -- Ambiguous allocation timeout: listen briefly for delayed CTL 0x0022 reply while keeping SENT!
            local late_cid, late_st = qmi_wait_delayed_ctl_alloc(qfd, tx, svc, 1200)
            if late_st == "allocated" and late_cid then
                rec.cid = late_cid
                rec.state = "RELEASE_PENDING"
                persist_all_tracked()
                if release_one_cid(svc, late_cid) then
                    table.remove(session_cids, rec_idx)
                    persist_all_tracked()
                else
                    blocked_svcs[svc] = true
                end
            elseif late_st == "rejected" then
                table.remove(session_cids, rec_idx)
                persist_all_tracked()
            else
                rec.state = "SENT"
                blocked_svcs[svc] = true
                persist_all_tracked()
            end
            return nil
        end
        local res, err = qmi_result_code(tlvs)
        if res == 0 and err == QMI_ERR_NONE then
            local cid = (tlvs[0x01] and #tlvs[0x01] == 2 and tlvs[0x01]:byte(1) == svc) and tlvs[0x01]:byte(2) or nil
            if cid and cid >= 1 and cid <= 254 then
                rec.cid = cid
                rec.state = "ALLOCATED"
                if not persist_all_tracked() then
                    -- Checked ledger write failed after allocation: persist RELEASE_PENDING, immediately release CID, and abort!
                    rec.state = "RELEASE_PENDING"
                    if release_one_cid(svc, cid) then
                        table.remove(session_cids, rec_idx)
                        persist_all_tracked()
                    else
                        blocked_svcs[svc] = true
                    end
                    return nil
                end
                return cid
            end
            -- Malformed success (result=0, CID TLV missing/invalid): retain SENT, NEVER drop!
            rec.state = "SENT"
            blocked_svcs[svc] = true
            persist_all_tracked()
            return nil
        elseif res ~= nil then
            -- Explicit non-zero QMI protocol rejection: CID was not allocated.
            table.remove(session_cids, rec_idx)
            persist_all_tracked()
            return nil
        end
        rec.state = "SENT"
        blocked_svcs[svc] = true
        persist_all_tracked()
        return nil
    end
    local function release_session_cids()
        local unreleased = {}
        -- Persist RELEASE_PENDING BEFORE sending CTL release for any allocated CIDs!
        local need_pre_save = false
        for k = #session_cids, 1, -1 do
            local entry = session_cids[k]
            if entry.cid and entry.cid > 0 and entry.state == "ALLOCATED" then
                entry.state = "RELEASE_PENDING"
                need_pre_save = true
            end
        end
        if need_pre_save then persist_all_tracked() end
        for k = #session_cids, 1, -1 do
            local entry = session_cids[k]
            if entry.state == "INTENT" or entry.state == "SENT" then
                unreleased[#unreleased + 1] = entry
            elseif entry.cid and entry.cid > 0 then
                if not release_one_cid(entry.svc, entry.cid) then
                    unreleased[#unreleased + 1] = entry
                end
            end
        end
        session_cids = unreleased
        local saved_ok = persist_all_tracked()
        return (#unreleased == 0) and saved_ok
    end

    -- P1-06: Resolve UIM Card Status and ICCID strictly for the VERIFIED WMS-bound subscription!
    local uim_cid_cached = nil
    local function ensure_uim_cid()
        if not uim_cid_cached then uim_cid_cached = alloc_cid(0x0B) end
        return uim_cid_cached
    end
    local dms_cid_cached = nil
    local function ensure_dms_cid()
        if not dms_cid_cached then dms_cid_cached = alloc_cid(0x02) end
        return dms_cid_cached
    end
    local function read_qmi_imei()
        local dms_cid = ensure_dms_cid()
        if not dms_cid then return nil end
        local dtlvs = qmi_txn(qfd, 0x02, dms_cid, next_svc_tx(), 0x0025, "", 2500)
        local dres, derr = qmi_result_code(dtlvs)
        if dres == 0 and derr == QMI_ERR_NONE and dtlvs and dtlvs[0x11] then
            return norm_imei15(dtlvs[0x11])
        end
        return nil
    end
    local function query_uim_card_status()
        local uim_cid = ensure_uim_cid()
        if not uim_cid then return nil end
        local cs_tlvs = qmi_txn(qfd, 0x0B, uim_cid, next_svc_tx(), 0x002F, "", 2500)
        local cs_res, cs_err = qmi_result_code(cs_tlvs)
        if cs_res == 0 and cs_err == QMI_ERR_NONE and cs_tlvs[0x10] and #cs_tlvs[0x10] >= 9 then
            local cs = cs_tlvs[0x10]
            return {
                idx_gw_pri = qmi_rd16le(cs, 1),
                idx_1x_pri = qmi_rd16le(cs, 3),
                idx_gw_sec = qmi_rd16le(cs, 5),
                idx_1x_sec = qmi_rd16le(cs, 7),
                num_cards = cs:byte(9) or 0
            }
        end
        return nil
    end
    -- Query/bind the allocated WMS client's active subscription:
    -- QMI WMS 0x0058 = Get Subscription Binding (TLV 0x10: uint32/uint8 subs_type 0=primary, 1=secondary, 2=tertiary)
    -- QMI WMS 0x004C = Bind Subscription (TLV 0x01: uint32 subs_type)
    -- P1-06: Fallback allow-list is STRICTLY QMI_ERR_INVALID_QMI_CMD (0x0047); 0x002B/timeout/0x0001/0x0005 fail closed!
    local function resolve_wms_subscription(wms_cid)
        local g_tlvs = qmi_txn(qfd, 0x05, wms_cid, next_svc_tx(), 0x0058, "", 2500)
        local g_res, g_err = qmi_result_code(g_tlvs)
        if g_res == 0 and g_err == QMI_ERR_NONE and g_tlvs and g_tlvs[0x10] then
            local sv = g_tlvs[0x10]
            local sub = nil
            if #sv == 4 then sub = qmi_rd32le(sv, 1)
            elseif #sv == 1 then sub = sv:byte(1) end
            if sub == 0 or sub == 1 or sub == 2 then
                return sub, "get"
            end
            return nil, "error"
        end
        if g_res ~= 1 or g_err ~= QMI_ERR_INVALID_QMI_CMD then
            return nil, "error"
        end
        -- Fallback ONLY on explicit 0x0047 (INVALID_QMI_COMMAND): try Bind Subscription Primary (0x004C)
        local b_tlvs = qmi_txn(qfd, 0x05, wms_cid, next_svc_tx(), 0x004C, qmi_tlv(0x01, qmi_u32le(0)), 2500)
        local b_res, b_err = qmi_result_code(b_tlvs)
        if b_res == 0 and b_err == QMI_ERR_NONE then
            return 0, "set"
        end
        if b_res == 1 and b_err == QMI_ERR_INVALID_QMI_CMD then
            local cs = query_uim_card_status()
            if cs and cs.num_cards == 1 and cs.idx_gw_pri and cs.idx_gw_pri ~= 0xFFFF and (not cs.idx_gw_sec or cs.idx_gw_sec == 0xFFFF) then
                return 0, "single_slot"
            end
        end
        return nil, "error"
    end
    local function read_qmi_iccid_for_subs(subs_id)
        if subs_id ~= 0 and subs_id ~= 1 and subs_id ~= 2 then return "" end
        local uim_cid = ensure_uim_cid()
        if not uim_cid then return "" end
        local file_tlv = qmi_tlv(0x02, qmi_u16le(0x2FE2) .. string.char(0x02, 0x00, 0x3F))
        local function read_ef_iccid_for_session(sess_type)
            for _, rlen in ipairs({0, 10}) do
                local req = qmi_tlv(0x01, string.char(sess_type, 0x00)) .. file_tlv .. qmi_tlv(0x03, qmi_u16le(0) .. qmi_u16le(rlen))
                local tlvs = qmi_txn(qfd, 0x0B, uim_cid, next_svc_tx(), 0x0020, req, 2500)
                local res, err = qmi_result_code(tlvs)
                if res == 0 and err == QMI_ERR_NONE and tlvs[0x11] and #tlvs[0x11] >= 3 then
                    local v = tlvs[0x11]
                    local blen = qmi_rd16le(v, 1) or 0
                    if blen >= 5 and (2 + blen) == #v then
                        local b = {}
                        for j = 1, blen do b[j] = v:byte(2 + j) end
                        local ic = swap_nibbles(b, 1, blen):gsub("[^0-9]", "")
                        if #ic >= 10 then return ic end
                    end
                end
            end
            return nil
        end
        -- Map WMS subscription -> exact UIM GW provisioning session (0=Primary 0x00, 1=Secondary 0x02, 2=Tertiary 0x0A)
        local subs_to_gw_sess = { [0] = 0x00, [1] = 0x02, [2] = 0x0A }
        local ic_gw = read_ef_iccid_for_session(subs_to_gw_sess[subs_id])
        if ic_gw then return ic_gw end
        -- Query UIM Get Card Status (0x002F) to map the EXACT physical slot for this subscription!
        local cs = query_uim_card_status()
        if cs then
            local idx_gw = (subs_id == 0) and cs.idx_gw_pri or ((subs_id == 1) and cs.idx_gw_sec or nil)
            if idx_gw and idx_gw ~= 0xFFFF then
                local slot_idx = rshift(idx_gw, 8)
                local slot_to_sess = { [0] = 0x06, [1] = 0x07, [2] = 0x13, [3] = 0x14, [4] = 0x15 }
                local act_sess = slot_to_sess[slot_idx]
                if act_sess then
                    local ic_s = read_ef_iccid_for_session(act_sess)
                    if ic_s then return ic_s end
                end
                -- Allow DMS UIM_GET_ICCID (0x003C) ONLY when UIM positively confirms primary single-slot modem!
                if subs_id == 0 and cs.num_cards == 1 and slot_idx == 0 and (not cs.idx_gw_sec or cs.idx_gw_sec == 0xFFFF) then
                    local dms_cid = ensure_dms_cid()
                    if dms_cid then
                        local dtlvs = qmi_txn(qfd, 0x02, dms_cid, next_svc_tx(), 0x003C, "", 2500)
                        local dres, derr = qmi_result_code(dtlvs)
                        if dres == 0 and derr == QMI_ERR_NONE and dtlvs[0x01] then
                            local ic_d = dtlvs[0x01]:gsub("[^0-9]", "")
                            if #ic_d >= 10 then return ic_d end
                        end
                    end
                end
            end
        end
        return ""
    end

    local ok_p, code_or_err = pcall(function()
        local wms_cid = alloc_cid(0x05)
        if not wms_cid then return 1 end
        local wms_subs, wms_bind_mode = nil, nil
        local live_ic = ""
        if (expect_iccid and #expect_iccid >= 10) or require_iccid then
            wms_subs, wms_bind_mode = resolve_wms_subscription(wms_cid)
            if wms_subs == nil then
                return 77
            end
            live_ic = read_qmi_iccid_for_subs(wms_subs)
            if #live_ic < 10 then
                return 77
            end
            if expect_iccid and #expect_iccid >= 10 and not str_id_eq(live_ic, expect_iccid, 10) then
                return 77
            end
        end
        -- P1-06: Revalidation is STRICTLY read-only Get (0x0058), NEVER a Set (0x004C); if Get doesn't exist, skip Get!
        local function verify_wms_iccid()
            if wms_bind_mode == "get" then
                local g_tlvs = qmi_txn(qfd, 0x05, wms_cid, next_svc_tx(), 0x0058, "", 2500)
                local g_res, g_err = qmi_result_code(g_tlvs)
                if g_res ~= 0 or g_err ~= QMI_ERR_NONE or not g_tlvs or not g_tlvs[0x10] then return "" end
                local sv = g_tlvs[0x10]
                local cur_subs = (#sv == 4) and qmi_rd32le(sv, 1) or ((#sv == 1) and sv:byte(1) or nil)
                if cur_subs == nil or cur_subs ~= wms_subs then return "" end
                return read_qmi_iccid_for_subs(cur_subs)
            elseif wms_bind_mode == "single_slot" then
                local cs = query_uim_card_status()
                if not cs or cs.num_cards ~= 1 or not cs.idx_gw_pri or cs.idx_gw_pri == 0xFFFF or (cs.idx_gw_sec and cs.idx_gw_sec ~= 0xFFFF) then
                    return ""
                end
                return read_qmi_iccid_for_subs(0)
            elseif wms_bind_mode == "set" then
                return read_qmi_iccid_for_subs(wms_subs)
            end
            return ""
        end
        return op_fn(qfd, wms_cid, next_svc_tx, live_sysfs, live_ic, verify_wms_iccid, gen_tag, read_qmi_imei)
    end)

    local ok_rel, rel_all_ok = pcall(release_session_cids)
    pcall(function() qfd:close() end)
    if not ok_p then return 1 end
    local rc = tonumber(code_or_err, 10) or 1
    if rc == 0 and (not ok_rel or not rel_all_ok) then
        return 1
    end
    return rc
end

-- Single-FD pinned QMI inbox reader: verifies WMS subscription binding + matched UIM ICCID + IMEI + sysfs + reads ALL inbox PDUs on ONE open FD under shared QMI flock!
local function read_qmi_sms(dev, tsv_only, expect_sysfs, expect_iccid, emit_rpc_json)
    if not dev or not dev:match("^/dev/[A-Za-z0-9_.-]+$") then return false, 1 end
    local captured_msgs, captured_meta = nil, nil
    local rc = run_qmi_session(dev, expect_sysfs, expect_iccid, function(qfd, wms_cid, next_tx, live_sysfs, live_ic, verify_iccid_fn, gen_tag, read_qmi_imei_fn)
        if not live_sysfs or #live_sysfs == 0 then return 79 end
        if not live_ic or #live_ic < 10 then return 77 end
        local raw_messages = {}
        local listed_any = false
        local had_err = false
        local decode_err = false
        local inbox_tags = { [0x00] = true, [0x01] = true }
        for _, st_spec in ipairs({ { 0x01, "me" }, { 0x00, "sim" } }) do
            local st_byte, st_name = st_spec[1], st_spec[2]
            local recs, lst = qmi_wms_list_store(qfd, wms_cid, next_tx, st_byte, inbox_tags)
            if lst == "ok" then
                listed_any = true
                for _, rec in ipairs(recs) do
                    local fst = verify_fd_sysfs_status(qfd, live_sysfs)
                    if fst ~= "ok" then return (fst == "absent") and 72 or 79 end
                    local rreq = qmi_tlv(0x01, string.char(st_byte) .. qmi_u32le(rec.idx)) .. qmi_tlv(0x10, string.char(0x01))
                    local rtlvs = qmi_txn(qfd, 0x05, wms_cid, next_tx(), 0x0022, rreq, 2500)
                    local rres, rerr = qmi_result_code(rtlvs)
                    if rres == 0 and rerr == QMI_ERR_NONE and rtlvs[0x01] and #rtlvs[0x01] >= 4 then
                        local raw_v = rtlvs[0x01]
                        local plen = qmi_rd16le(raw_v, 3)
                        if plen and plen >= 10 and (4 + plen) == #raw_v then
                            local hex_t = {}
                            for j = 5, 4 + plen do hex_t[#hex_t + 1] = string.format("%02X", raw_v:byte(j)) end
                            local dec, dstat = decode_pdu(tostring(rec.idx), st_name, table.concat(hex_t), nil)
                            if dstat == "ok" and dec then
                                raw_messages[#raw_messages + 1] = dec
                            elseif dstat ~= "skip_outbox" and dstat ~= "skip_status_report" then
                                had_err = true
                            end
                        else
                            decode_err = true
                            had_err = true
                        end
                    else
                        had_err = true
                    end
                end
            elseif lst == "malformed" then
                decode_err = true
                had_err = true
            elseif lst ~= "not_supported" then
                had_err = true
            end
        end
        if decode_err then return 73 end
        if not listed_any or had_err then return 1 end
        -- Re-verify physical sysfs + WMS subscription binding + matched UIM ICCID on the SAME open FD right before publishing snapshot!
        local fst_end = verify_fd_sysfs_status(qfd, live_sysfs)
        if fst_end ~= "ok" then return (fst_end == "absent") and 72 or 79 end
        local live_ic_end = verify_iccid_fn()
        if not str_id_eq(live_ic_end, live_ic, 10) then return 77 end
        local live_imei = (type(read_qmi_imei_fn) == "function" and read_qmi_imei_fn()) or ""
        local live_ser = read_usb_iserial(live_sysfs)
        captured_msgs = raw_messages
        captured_meta = {
            backend = "qmi",
            modem_id = live_sysfs,
            iccid = live_ic,
            imei = live_imei,
            iserial = live_ser,
            transport_gen = gen_tag
        }
        return 0
    end, true)
    if rc == 0 and captured_msgs then
        local _, save_ok, v2_json, v1_json = group_and_save(captured_msgs, tsv_only, captured_meta)
        if not tsv_only and not save_ok then return false, 1 end
        if emit_rpc_json and not tsv_only then
            io.write(string.format('{"success":true,"modem_id":"%s","imei":"%s","transport_gen":"%s","iserial":"%s","inbox_data":%s,"inbox":%s}\n',
                json_esc_str(captured_meta.modem_id or ""), json_esc_str(captured_meta.imei or ""),
                json_esc_str(captured_meta.transport_gen or ""), json_esc_str(captured_meta.iserial or ""),
                v2_json or "null", v1_json or '""'))
            io.stdout:flush()
        end
    end
    return (rc == 0), rc
end

-- Parse CLI arguments
local mode = "read"
local emit_rpc_json_arg = false
local port_arg, at_cmd, sms_dest, sms_body, raw_pdu_hex, del_indices, del_storage, expect_iccid_arg, deadline_arg, expect_sysfs_arg, expect_imei_arg, expect_tgen_arg, expect_iserial_arg, expect_fp_arg, ack_marker_arg, ack_tx_id_arg, at_timeout_arg
local ext = {}
local i = 1
while i <= #arg do
    local a = arg[i]
    if a == "-p" or a == "-d" or a == "--port" then port_arg = arg[i + 1]; i = i + 2
    elseif a:sub(1, 3) == "-p=" or a:sub(1, 3) == "-d=" then port_arg = a:sub(4); i = i + 1
    elseif a:sub(1, 7) == "--port=" then port_arg = a:sub(8); i = i + 1
    elseif (a:sub(1, 2) == "-p" or a:sub(1, 2) == "-d") and a:sub(3, 3) == "/" then port_arg = a:sub(3); i = i + 1
    elseif a == "--lock-hint" then i = i + 2
    elseif a == "--ctl-release" then
        mode = "ctl_release"
        ext.ctl_rel_dev = arg[i + 1]
        ext.ctl_rel_svc = arg[i + 2]
        ext.ctl_rel_cid = arg[i + 3]
        if arg[i + 4] and arg[i + 4]:sub(1, 1) ~= "-" then
            expect_tgen_arg = arg[i + 4]
            i = i + 5
        else
            i = i + 4
        end
    elseif a == "--wds-stop" then
        mode = "wds_stop"
        ext.wds_stop_dev = arg[i + 1]
        ext.wds_stop_cid = arg[i + 2]
        ext.wds_stop_hdl = arg[i + 3]
        if arg[i + 4] and arg[i + 4]:sub(1, 1) ~= "-" then
            expect_tgen_arg = arg[i + 4]
            i = i + 5
        else
            i = i + 4
        end
    elseif a == "--rf-identity" then
        mode = "rf_identity"
        i = i + 1
    elseif a == "--wds-alloc" then
        mode = "wds_alloc"
        ext.wds_alloc_dev = arg[i + 1]
        i = i + 2
    elseif a == "--wds-start" then
        mode = "wds_start"
        wds_start_dev = arg[i + 1]
        wds_start_cid = arg[i + 2]
        wds_start_fam = arg[i + 3]
        wds_start_apn = arg[i + 4]
        wds_start_pdp = arg[i + 5]
        wds_start_auth = arg[i + 6]
        wds_start_user = arg[i + 7]
        wds_start_pass = arg[i + 8]
        i = i + 9
    elseif a == "--unlock-bts" then
        mode = "unlock_bts"
        i = i + 1
    elseif a == "--qmi-gen" then
        mode = "qmi_gen"
        ext.qmi_gen_dev = arg[i + 1]
        i = i + 2
    elseif a == "--qmi-reconcile" then
        mode = "qmi_reconcile"
        ext.qmi_rec_dev = arg[i + 1]
        expect_tgen_arg = arg[i + 2]
        i = i + 3
    elseif a == "--mbim-close" then
        mode = "mbim_close"
        ext.mbim_close_dev = arg[i + 1]
        ext.mbim_close_tid = arg[i + 2]
        if arg[i + 3] and arg[i + 3]:sub(1, 1) ~= "-" then
            expect_tgen_arg = arg[i + 3]
            i = i + 4
        else
            i = i + 3
        end
    elseif a == "--fcc-unlock" then
        mode = "fcc_unlock"
        ext.fcc_dev = arg[i + 1]
        if arg[i + 2] and arg[i + 2]:sub(1, 1) ~= "-" then
            ext.fcc_mode = arg[i + 2]
            i = i + 3
        else
            ext.fcc_mode = "qmi"
            i = i + 2
        end
    elseif a == "--emit-rpc-json" then emit_rpc_json_arg = true; i = i + 1
    elseif a == "--expect-iccid" then expect_iccid_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-sysfs" then expect_sysfs_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-imei" then expect_imei_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-tgen" then expect_tgen_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-iserial" then expect_iserial_arg = arg[i + 1]; i = i + 2
    elseif a == "--expect-fingerprint" then expect_fp_arg = arg[i + 1]; i = i + 2
    elseif a == "--mux-id" then ext.mux_id = arg[i + 1]; i = i + 2
    elseif a == "--ep-type" then ext.ep_type = arg[i + 1]; i = i + 2
    elseif a == "--ep-iface" then ext.ep_iface = arg[i + 1]; i = i + 2
    elseif a == "--qmi-owner" then
        ext.owner_iface = arg[i + 1]
        ext.owner_mux = arg[i + 2]
        ext.owner_pid = arg[i + 3]
        ext.owner_ticks = arg[i + 4]
        i = i + 5
    elseif a == "--wda-check" then
        mode = "wda_check"
        ext.wda_dev = arg[i + 1]
        i = i + 2
    elseif a == "--wda-set-qmap" then
        mode = "wda_set_qmap"
        ext.wda_dev = arg[i + 1]
        ext.wda_ul = arg[i + 2]
        ext.wda_dl = arg[i + 3]
        i = i + 4
    elseif a == "--ussd" then
        mode = "ussd"
        ext.ussd_code = arg[i + 1]
        ext.ussd_cancel = false
        i = i + 2
    elseif a == "--ussd-cancel" then
        mode = "ussd"
        ext.ussd_cancel = true
        i = i + 1
    elseif a == "--qmi-send" then
        mode = "qmi_send"
        sms_dest = arg[i + 1]
        sms_body = arg[i + 2]
        i = i + 3
    elseif a == "--mbim-dev" then
        ext.mbim_dev = arg[i + 1]
        i = i + 2
    elseif a == "--mbim-read" then
        mode = "mbim_read"
        i = i + 1
    elseif a == "--mbim-send" then
        mode = "mbim_send"
        sms_dest = arg[i + 1]
        sms_body = arg[i + 2]
        i = i + 3
    elseif a == "--mbim-delete" then
        mode = "mbim_delete"
        del_indices = arg[i + 1]
        i = i + 2
    elseif a == "--mbim-bearer-active" then
        ext.mbim_allow_open_close = false
        i = i + 1
    elseif a == "--mbim-allow-open-close" then
        ext.mbim_allow_open_close = true
        i = i + 1
    elseif a == "--require-iccid" then
        ext.require_iccid = true
        i = i + 1
    elseif a == "--on-ack-marker" then ack_marker_arg = arg[i + 1]; i = i + 2
    elseif a == "--ack-tx-id" then ack_tx_id_arg = arg[i + 1]; i = i + 2
    elseif a == "--at-timeout" then at_timeout_arg = tonumber(arg[i + 1], 10) or 3000; i = i + 2
    elseif a == "--deadline" then deadline_arg = tonumber(arg[i + 1], 10) or 0; i = i + 2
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
    elseif a == "--delete-all-qmi" then mode = "delete_all_qmi"; i = i + 1
    elseif a == "--delete-all" then mode = "delete_all"; i = i + 1
    elseif a == "--read-tsv" then mode = "read_tsv"; i = i + 1
    elseif a == "--read" then mode = "read"; i = i + 1
    else i = i + 1 end
end

local function normalize_idx_csv(s)
    local nums = {}
    for tok in tostring(s or ""):gmatch("%d+") do nums[#nums + 1] = tonumber(tok, 10) end
    table.sort(nums)
    local out = {}
    for _, n in ipairs(nums) do out[#out + 1] = tostring(n) end
    return table.concat(out, ","), nums
end

local function verify_at_store_fingerprint(fd, st, want_csv, want_fp, is_multi)
    if (not want_fp or #want_fp == 0) and (not is_multi) then return true end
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
                local decoded, dstat = decode_pdu(idx, st, lines[k + 1], tonumber(tpdu_len, 10))
                if (stat == "0" or stat == "1") and dstat == "ok" and decoded then
                    raw_messages[#raw_messages + 1] = decoded
                end
            end
        end
    end
    local grouped = group_messages(raw_messages)
    for _, m in ipairs(grouped) do
        if is_multi and (m.ambiguous_multipart or m.loose_multipart) then
            -- Never allow grouped multi-slot deletion of colliding or cross-timestamp (>5s) multipart clusters!
        else
            local m_ids = {}
            for _, v in ipairs(m.ids or { m.id }) do m_ids[#m_ids + 1] = tostring(v) end
            local m_csv = normalize_idx_csv(table.concat(m_ids, ","))
            if m_csv == want_csv then
                if not want_fp or #want_fp == 0 then return true end
                local fp = compute_sms_fingerprint(st, m.sender, m.timestamp, m.body)
                if fp == want_fp then return true end
            end
        end
    end
    -- Also allow safe single-slot deletion of an individual segment from a loose_multipart cluster via its own slot fingerprint!
    if not is_multi and want_fp and #want_fp > 0 then
        for _, rec in ipairs(raw_messages) do
            if tostring(tonumber(rec.id, 10) or 0) == want_csv then
                if compute_sms_fingerprint(st, rec.sender, rec.timestamp, rec.body) == want_fp then
                    return true
                end
            end
        end
    end
    return false
end

local at_port = nil
if mode == "ctl_release" then
    os.exit(ctl_release_cli(ext.ctl_rel_dev or port_arg, ext.ctl_rel_svc, ext.ctl_rel_cid, expect_tgen_arg))
elseif mode == "wds_alloc" then
    os.exit(wds_alloc_cli(ext.wds_alloc_dev or port_arg, ext.owner_iface, ext.owner_mux, ext.owner_pid, ext.owner_ticks))
elseif mode == "wds_start" then
    os.exit(wds_start_cli(wds_start_dev or port_arg, wds_start_cid, wds_start_fam, wds_start_apn, wds_start_pdp, wds_start_auth, wds_start_user, wds_start_pass, expect_tgen_arg, ext.mux_id, ext.ep_type, ext.ep_iface))
elseif mode == "wda_check" then
    os.exit(wda_check_cli(ext.wda_dev or port_arg, expect_tgen_arg))
elseif mode == "wda_set_qmap" then
    os.exit(wda_set_qmap_cli(ext.wda_dev or port_arg, ext.wda_ul, ext.wda_dl, expect_tgen_arg, ext.owner_iface))
elseif mode == "ussd" then
    local up = find_at_port(port_arg)
    os.exit(ussd_cli(up, ext.ussd_code, ext.ussd_cancel, expect_sysfs_arg, at_timeout_arg))
elseif mode == "unlock_bts" then
    os.exit(unlock_bts_cli(port_arg, expect_sysfs_arg, expect_imei_arg, expect_tgen_arg))
elseif mode == "qmi_gen" then
    os.exit(qmi_gen_cli(ext.qmi_gen_dev or port_arg))
elseif mode == "qmi_reconcile" then
    os.exit(qmi_reconcile_cli(ext.qmi_rec_dev or port_arg, expect_tgen_arg, ext.owner_iface))
elseif mode == "mbim_close" then
    os.exit(mbim_close_cli(ext.mbim_close_dev or port_arg, ext.mbim_close_tid, expect_tgen_arg))
elseif mode == "fcc_unlock" then
    os.exit(fcc_unlock_cli(ext.fcc_dev or port_arg, ext.fcc_mode or "qmi"))
elseif mode == "wds_stop" then
    os.exit(wds_stop_cli(ext.wds_stop_dev or port_arg, ext.wds_stop_cid, ext.wds_stop_hdl, expect_tgen_arg))
elseif mode == "rf_identity" then
    local rf_p = find_at_port(port_arg)
    if not rf_p then os.exit(1) end
    os.exit(rf_identity_cli(rf_p))
end
local function is_qmi_ctrl_port_arg(p)
    if type(p) ~= "string" or #p == 0 then return false end
    local b = p:match("([^/]+)$") or ""
    return b:match("^cdc%-wdm%d+$") ~= nil
        or b:match("^wwan%d+qmi%d+$") ~= nil
        or b:match("^mhi_QMI%d*$") ~= nil
        or b:match("^qcqmi%d+$") ~= nil
end
-- Never let QMI auto-selection override an explicitly specified AT port; accept explicit QMI control port via -p
local qmi_device = nil
if mode == "read" or mode == "read_tsv" then
    if is_qmi_ctrl_port_arg(port_arg) then
        if nixio.fs.stat(port_arg, "type") == "chr" and not is_uncoordinated_stock_qmi(port_arg) then
            qmi_device = port_arg
        end
    elseif not port_arg or #port_arg == 0 then
        qmi_device = selected_qmi_device()
    end
end
if mode ~= "delete_qmi" and mode ~= "delete_all_qmi" and ((mode ~= "read" and mode ~= "read_tsv") or not qmi_device) then
    at_port = find_at_port(port_arg)
end

if mode == "at" then
    if not at_cmd then os.exit(1) end
    if not at_port then
        os.exit((expect_sysfs_arg and #expect_sysfs_arg > 0) and 72 or 1)
    end
    local pst = verify_port_sysfs_status(at_port, expect_sysfs_arg)
    if pst == "absent" then os.exit(72) elseif pst == "mismatch" then os.exit(79) end
    local fd, open_rc = open_at_fd(at_port)
    if not fd then
        if open_rc == 75 then os.exit(75) end
        os.exit((expect_sysfs_arg and #expect_sysfs_arg > 0) and 72 or 1)
    end
    local fst = verify_fd_sysfs_status(fd, expect_sysfs_arg)
    if fst ~= "ok" then fd:close(); os.exit((fst == "absent") and 72 or 79) end
    if expect_imei_arg and #expect_imei_arg >= 15 then
        local im_resp = send_raw_at(fd, "AT+CGSN", 1500) or ""
        local live_im = norm_imei15(im_resp) or ""
        if #live_im < 15 then
            local ati_resp = send_raw_at(fd, "ATI", 1500) or ""
            live_im = norm_imei15(ati_resp) or ""
        end
        if not is_valid_imei15(live_im) then fd:close(); os.exit(72) end
        if not str_id_eq(live_im, expect_imei_arg, 15) then fd:close(); os.exit(79) end
    end
    if expect_iccid_arg and #expect_iccid_arg >= 10 then
        local live_ic = read_iccid_on_fd(fd)
        if not live_ic then fd:close(); os.exit(72) end
        if not str_id_eq(live_ic, expect_iccid_arg, 10) then fd:close(); os.exit(77) end
    end
    local cmd_to = tonumber(at_timeout_arg, 10) or 3000
    if cmd_to < 500 then cmd_to = 500 elseif cmd_to > 15000 then cmd_to = 15000 end
    local allow_conn = cmd_allows_connect(at_cmd)
    local resp, wrote_any = send_raw_at(fd, at_cmd, cmd_to)
    resp = resp or ""
    fd:close()
    -- Preserve raw framing & terminal status (never manufacture a trailing newline!)
    if #resp > 0 then io.write(resp) end
    -- Strict exit codes: 0 = single terminal OK, 3 = terminal ERROR/+CME/+CMS, 4 = incomplete/post-write drop (bytes went on wire!), 1 = pre-write transport failure (0 bytes written)
    if is_terminal_ok(resp, allow_conn) then os.exit(0)
    elseif is_terminal_error(resp, allow_conn) then os.exit(3)
    elseif #resp > 0 or wrote_any then os.exit(4)
    else os.exit(1) end
elseif mode == "send" then
    if not at_port then os.exit(2) end
    os.exit(send_at_sms(at_port, sms_dest, sms_body, expect_iccid_arg, deadline_arg, expect_sysfs_arg, ack_marker_arg, ack_tx_id_arg))
elseif mode == "raw_pdu" then
    if not at_port then os.exit(2) end
    os.exit(send_raw_pdu_cli(at_port, raw_pdu_hex, expect_sysfs_arg))
elseif mode == "delete_qmi" then
    local qdev = (port_arg and #port_arg > 0) and port_arg or selected_qmi_device()
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") or not del_indices then os.exit(1) end
    local st_u = norm_store_code(del_storage)
    if st_u ~= "ME" and st_u ~= "SM" then os.exit(2) end
    local qst_byte = (st_u == "SM") and 0x00 or 0x01
    local want_csv, want_nums = normalize_idx_csv(del_indices)
    if #want_nums == 0 then os.exit(2) end
    -- Single-FD pure-Lua QMI client: sysfs + WMS subscription binding + matched UIM ICCID + WMS RAW_READ fingerprint + WMS DELETE on ONE open FD!
    os.exit(run_qmi_session(qdev, expect_sysfs_arg, expect_iccid_arg, function(qfd, wms_cid, next_tx, _, _, verify_iccid_fn)
        if (expect_fp_arg and #expect_fp_arg > 0) or (#want_nums > 1) then
            local raw_q = {}
            for _, idn in ipairs(want_nums) do
                local req = qmi_tlv(0x01, string.char(qst_byte) .. qmi_u32le(idn)) .. qmi_tlv(0x10, string.char(0x01))
                local tlvs = qmi_txn(qfd, 0x05, wms_cid, next_tx(), 0x0022, req, 2500)
                local res, err = qmi_result_code(tlvs)
                if res == 0 and err == 0 and tlvs[0x01] and #tlvs[0x01] >= 4 then
                    local raw_v = tlvs[0x01]
                    local plen = qmi_rd16le(raw_v, 3)
                    if plen and plen >= 10 and (4 + plen) == #raw_v then
                        local hex_t = {}
                        for j = 5, 4 + plen do hex_t[#hex_t + 1] = string.format("%02X", raw_v:byte(j)) end
                        local dec, dstat = decode_pdu(tostring(idn), st_u, table.concat(hex_t), nil)
                        if dstat == "ok" and dec then raw_q[#raw_q + 1] = dec end
                    end
                end
            end
            local fp_ok = false
            for _, m in ipairs(group_messages(raw_q)) do
                if (#want_nums <= 1 or (not m.ambiguous_multipart and not m.loose_multipart)) then
                    local m_ids = {}
                    for _, v in ipairs(m.ids or { m.id }) do m_ids[#m_ids + 1] = tostring(v) end
                    if normalize_idx_csv(table.concat(m_ids, ",")) == want_csv then
                        if (not expect_fp_arg or #expect_fp_arg == 0) or compute_sms_fingerprint(st_u, m.sender, m.timestamp, m.body) == expect_fp_arg then
                            fp_ok = true
                            break
                        end
                    end
                end
            end
            if not fp_ok and #want_nums == 1 and expect_fp_arg and #expect_fp_arg > 0 then
                for _, rec in ipairs(raw_q) do
                    if tostring(tonumber(rec.id, 10) or 0) == want_csv and compute_sms_fingerprint(st_u, rec.sender, rec.timestamp, rec.body) == expect_fp_arg then
                        fp_ok = true
                        break
                    end
                end
            end
            if not fp_ok then return 76 end
        end
        if expect_iccid_arg and #expect_iccid_arg >= 10 and not str_id_eq(verify_iccid_fn(), expect_iccid_arg, 10) then return 77 end
        local del_ok = true
        for _, idn in ipairs(want_nums) do
            local fst = verify_fd_sysfs_status(qfd, expect_sysfs_arg)
            if fst ~= "ok" then return (fst == "absent") and 72 or 79 end
            local dreq = qmi_tlv(0x01, string.char(qst_byte)) .. qmi_tlv(0x10, qmi_u32le(idn)) .. qmi_tlv(0x12, string.char(0x01))
            local dtlvs = qmi_txn(qfd, 0x05, wms_cid, next_tx(), 0x0024, dreq, 2500)
            local dres, derr = qmi_result_code(dtlvs)
            if dres ~= 0 or derr ~= 0 then del_ok = false end
        end
        return del_ok and 0 or 1
    end, true))
elseif mode == "delete_all_qmi" then
    local qdev = (port_arg and #port_arg > 0) and port_arg or selected_qmi_device()
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then os.exit(1) end
    if not expect_iccid_arg or #expect_iccid_arg < 10 then os.exit(77) end
    if not is_valid_imei15(expect_imei_arg) then os.exit(79) end
    if not expect_tgen_arg or #expect_tgen_arg == 0 or expect_tgen_arg == "nil" then os.exit(79) end
    os.exit(run_qmi_session(qdev, expect_sysfs_arg, expect_iccid_arg, function(qfd, wms_cid, next_tx, live_sysfs, _, verify_iccid_fn, gen_tag, read_qmi_imei_fn)
        local live_imei = type(read_qmi_imei_fn) == "function" and read_qmi_imei_fn() or nil
        if not is_valid_imei15(live_imei) then return 72 end
        if not str_id_eq(live_imei, expect_imei_arg, 15) then return 79 end
        if not str_id_eq(gen_tag, expect_tgen_arg, 1) then return 79 end
        if expect_iserial_arg and #expect_iserial_arg > 0 and not str_id_eq(read_usb_iserial(live_sysfs), expect_iserial_arg, 1) then return 79 end
        local any_listed, all_ok, decode_err = false, true, false
        local to_delete = {}
        -- Enumerate ALL message tags (READ + UNREAD + MO) with GSM/WCDMA mode (0x12=0x01) and verify exact list sizes + mandatory TLV 0x01 BEFORE deleting anything!
        for _, st_byte in ipairs({0x01, 0x00}) do
            local recs, lst = qmi_wms_list_store(qfd, wms_cid, next_tx, st_byte, nil)
            if lst == "ok" then
                any_listed = true
                for _, rec in ipairs(recs) do
                    to_delete[#to_delete + 1] = { st = st_byte, idx = rec.idx }
                end
            elseif lst == "malformed" then
                decode_err = true
                all_ok = false
            elseif lst ~= "not_supported" then
                all_ok = false
            end
        end
        if decode_err then return 73 end
        if not any_listed or not all_ok then return 1 end
        if not str_id_eq(verify_iccid_fn(), expect_iccid_arg, 10) then return 77 end
        for _, item in ipairs(to_delete) do
            local fst = verify_fd_sysfs_status(qfd, expect_sysfs_arg)
            if fst ~= "ok" then return (fst == "absent") and 72 or 79 end
            if not str_id_eq(verify_iccid_fn(), expect_iccid_arg, 10) then return 77 end
            local dreq = qmi_tlv(0x01, string.char(item.st)) .. qmi_tlv(0x10, qmi_u32le(item.idx)) .. qmi_tlv(0x12, string.char(0x01))
            local dtlvs = qmi_txn(qfd, 0x05, wms_cid, next_tx(), 0x0024, dreq, 2500)
            local dres, derr = qmi_result_code(dtlvs)
            if dres ~= 0 or derr ~= 0 then all_ok = false end
        end
        return all_ok and 0 or 1
    end, true))
elseif mode == "delete" then
    if not at_port or not del_indices then os.exit(1) end
    local st = norm_store_code(del_storage)
    if st ~= "SM" and st ~= "ME" then os.exit(2) end
    local pst = verify_port_sysfs_status(at_port, expect_sysfs_arg)
    if pst == "absent" then os.exit(72) elseif pst == "mismatch" then os.exit(79) end
    local fd, open_rc = open_at_fd(at_port)
    if not fd then os.exit((open_rc == 75) and 75 or 1) end
    local fst = verify_fd_sysfs_status(fd, expect_sysfs_arg)
    if fst ~= "ok" then fd:close(); os.exit((fst == "absent") and 72 or 79) end
    if expect_iccid_arg and #expect_iccid_arg >= 10 then
        if not str_id_eq(read_iccid_on_fd(fd), expect_iccid_arg, 10) then fd:close(); os.exit(77) end
    end
    local cpms_resp = send_raw_at(fd, string.format('AT+CPMS="%s","%s","%s"', st, st, st), 1500) or ""
    if not is_terminal_ok(cpms_resp) then
        fd:close()
        os.exit(1)
    end
    local want_csv, want_nums = normalize_idx_csv(del_indices)
    if #want_nums == 0 then fd:close(); os.exit(2) end
    if not verify_at_store_fingerprint(fd, st, want_csv, expect_fp_arg, #want_nums > 1) then
        fd:close()
        os.exit(76)
    end
    local deleted_any, had_err = false, false
    for _, idx in ipairs(want_nums) do
        local fst2 = verify_fd_sysfs_status(fd, expect_sysfs_arg)
        if fst2 ~= "ok" then fd:close(); os.exit((fst2 == "absent") and 72 or 79) end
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
    if not is_valid_imei15(expect_imei_arg) then os.exit(79) end
    if not expect_iccid_arg or #expect_iccid_arg < 10 then os.exit(77) end
    if not expect_tgen_arg or #expect_tgen_arg == 0 or expect_tgen_arg == "nil" then os.exit(79) end
    -- Revalidate physical sysfs identity + hardware IMEI + transport generation + SIM ICCID INSIDE the held AT lock on the opened FD instance!
    local pst = verify_port_sysfs_status(at_port, expect_sysfs_arg)
    if pst == "absent" then os.exit(72) elseif pst == "mismatch" then os.exit(79) end
    local fd, open_rc = open_at_fd(at_port)
    if not fd then os.exit((open_rc == 75) and 75 or 1) end
    local fst = verify_fd_sysfs_status(fd, expect_sysfs_arg)
    if fst ~= "ok" then fd:close(); os.exit((fst == "absent") and 72 or 79) end
    local live_sysfs = resolve_fd_sysfs(fd) or ""
    local live_imei = read_imei_on_fd(fd)
    if not is_valid_imei15(live_imei) then fd:close(); os.exit(72) end
    if not str_id_eq(live_imei, expect_imei_arg, 15) then
        fd:close()
        os.exit(79)
    end
    local live_tgen = qmi_transport_gen_tag(fd, at_port, live_sysfs)
    if not str_id_eq(live_tgen, expect_tgen_arg, 1) then
        fd:close()
        os.exit(79)
    end
    if expect_iserial_arg and #expect_iserial_arg > 0 then
        if not str_id_eq(read_usb_iserial(live_sysfs), expect_iserial_arg, 1) then
            fd:close()
            os.exit(79)
        end
    end
    local live_ic = read_iccid_on_fd(fd)
    if not str_id_eq(live_ic, expect_iccid_arg, 10) then
        fd:close()
        os.exit(77)
    end
    local stores = discover_supported_at_stores(fd)
    if not stores or #stores == 0 then
        fd:close()
        os.exit(1)
    end
    local all_ok = true
    for _, st in ipairs(stores) do
        local fst2 = verify_fd_sysfs_status(fd, expect_sysfs_arg)
        if fst2 ~= "ok" then fd:close(); os.exit((fst2 == "absent") and 72 or 79) end
        local cpms_resp = send_raw_at(fd, string.format('AT+CPMS="%s","%s","%s"', st, st, st), 1500) or ""
        if is_terminal_ok(cpms_resp) then
            if not str_id_eq(read_iccid_on_fd(fd), expect_iccid_arg, 10) then
                fd:close()
                os.exit(77)
            end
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
        ok_r, rc_r = read_qmi_sms(qmi_device, true, expect_sysfs_arg, expect_iccid_arg)
    elseif at_port then
        ok_r, rc_r = read_at_sms(at_port, true, expect_iccid_arg, expect_sysfs_arg)
    end
    os.exit(ok_r and 0 or (rc_r or 1))
elseif mode == "qmi_send" then
    local qdev = port_arg
    if not qdev or not qdev:match("^/dev/[A-Za-z0-9_.-]+$") then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"no_qmi_device"}\n')
        os.exit(2)
    end
    if not sms_dest or not sms_body or #(tostring(sms_dest):gsub("[^%d]", "")) < 3 then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"invalid_args"}\n')
        os.exit(2)
    end
    if ext.require_iccid and (not expect_sysfs_arg or #expect_sysfs_arg == 0) then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"missing_sysfs_identity"}\n')
        os.exit(79)
    end
    local pdus, pdu_err = build_ucs2_pdus(sms_dest, sms_body, false)
    if not pdus or #pdus == 0 then
        io.write(string.format('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"%s"}\n', json_esc_str(pdu_err or "empty_pdu")))
        os.exit(2)
    end
    package.path = "/usr/lib/lua/?.lua;./luci-app-doanduy-modem/root/usr/lib/lua/?.lua;" .. package.path
    local mqs = require("doanduy.mbim_qmi_sms")
    local out_res = nil
    local sess_rc = run_qmi_session(qdev, expect_sysfs_arg, expect_iccid_arg, function(qfd, wms_cid, next_tx, live_sysfs, _, verify_iccid_fn, gen_tag)
        if expect_tgen_arg and #expect_tgen_arg > 0 and not str_id_eq(gen_tag, expect_tgen_arg, 1) then
            out_res = { ok = false, state = "not_submitted", submitted = 0, total = #pdus, error = "modem_identity_mismatch" }
            return 79
        end
        local anchor_iccid = verify_iccid_fn()
        if not anchor_iccid or #anchor_iccid < 10 then
            out_res = { ok = false, state = "not_submitted", submitted = 0, total = #pdus, error = "iccid_unavailable" }
            return 77
        end
        if expect_iccid_arg and #expect_iccid_arg > 0 and (#expect_iccid_arg < 10 or not str_id_eq(anchor_iccid, expect_iccid_arg, 10)) then
            out_res = { ok = false, state = "not_submitted", submitted = 0, total = #pdus, error = "sim_identity_mismatch" }
            return 77
        end
        local want_sys = (expect_sysfs_arg and #expect_sysfs_arg > 0) and expect_sysfs_arg or live_sysfs
        local want_tgen = (expect_tgen_arg and #expect_tgen_arg > 0) and expect_tgen_arg or gen_tag
        local want_ic = (expect_iccid_arg and #expect_iccid_arg >= 10) and expect_iccid_arg or anchor_iccid
        out_res = mqs.send_qmi_pdu_list({
            verify_sysfs = function()
                if verify_fd_sysfs_status(qfd, want_sys) ~= "ok" then return false end
                if not want_tgen or #want_tgen == 0 then return false end
                if not str_id_eq(qmi_transport_gen_tag(qfd, qdev, live_sysfs), want_tgen, 1) then return false end
                return true
            end,
            verify_iccid = function()
                local cur_ic = verify_iccid_fn()
                if not cur_ic or #cur_ic < 10 then return false end
                return str_id_eq(cur_ic, want_ic, 10)
            end,
            wms_raw_send = function(tlv)
                local tlvs = qmi_txn(qfd, 0x05, wms_cid, next_tx(), 0x0020, tlv, 15000)
                if not tlvs then return nil, "written_timeout" end
                return tlvs, "ok"
            end,
            parse_result = qmi_result_code,
        }, pdus)
        return out_res.ok and 0 or 1
    end, true)
    if not out_res then
        out_res = { ok = false, state = "not_submitted", error = "qmi_session_rc_" .. tostring(sess_rc) }
    end
    io.write(string.format('{"success":%s,"state":"%s","submitted":%d,"total":%d,"code":"%s"}\n',
        out_res.ok and "true" or "false",
        json_esc_str(out_res.state or "not_submitted"),
        tonumber(out_res.submitted) or 0,
        tonumber(out_res.total) or #pdus,
        json_esc_str(out_res.error or "")))
    if out_res.ok then os.exit(0)
    elseif sess_rc == 79 or out_res.error == "modem_identity_mismatch" or out_res.error == "device_changed" then os.exit(79)
    elseif sess_rc == 77 or out_res.error == "sim_identity_mismatch" or out_res.error == "iccid_mismatch" or out_res.error == "iccid_unavailable" then os.exit(77)
    elseif sess_rc == 72 then os.exit(72)
    elseif sess_rc == 75 then os.exit(75)
    elseif out_res.state == "submission_unknown" or out_res.state == "partially_submitted" then os.exit(4)
    else os.exit(1) end
elseif mode == "mbim_read" or mode == "mbim_send" or mode == "mbim_delete" then
    local mdev = ext.mbim_dev or port_arg
    if not mdev or not mdev:match("^/dev/[A-Za-z0-9_.-]+$") then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"no_mbim_device"}\n')
        os.exit(2)
    end
    local send_pdus = nil
    if mode == "mbim_send" then
        if not sms_dest or not sms_body or #(tostring(sms_dest):gsub("[^%d]", "")) < 3 then
            io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"invalid_args"}\n')
            os.exit(2)
        end
        local sp, sp_err = build_ucs2_pdus(sms_dest, sms_body, false)
        if not sp or #sp == 0 then
            io.write(string.format('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"%s"}\n', json_esc_str(sp_err or "empty_pdu")))
            os.exit(2)
        end
        send_pdus = sp
    elseif mode == "mbim_delete" then
        if not expect_sysfs_arg or #expect_sysfs_arg == 0 then
            io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"missing_sysfs_identity"}\n')
            os.exit(79)
        end
        if not expect_iccid_arg or #expect_iccid_arg < 10 then
            io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"sim_identity_mismatch"}\n')
            os.exit(77)
        end
        if not expect_fp_arg or #expect_fp_arg == 0 then
            io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"fingerprint_required"}\n')
            os.exit(76)
        end
    end
    package.path = "/usr/lib/lua/?.lua;./luci-app-doanduy-modem/root/usr/lib/lua/?.lua;" .. package.path
    local mqs = require("doanduy.mbim_qmi_sms")
    if nixio.fs.stat(mdev, "type") ~= "chr" then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"device_absent"}\n')
        os.exit(72)
    end
    if is_uncoordinated_stock_qmi(mdev) then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"mbim_endpoint_busy"}\n')
        os.exit(78)
    end
    if not ensure_qmi_device_flock(mdev) then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"mbim_endpoint_busy"}\n')
        os.exit(75)
    end
    -- Endpoint-specific ownership decision UNDER held endpoint flock (unknown ownership -> fail closed busy!)
    local bname = (mdev:match("([^/]+)$") or ""):gsub("[^A-Za-z0-9._-]", "")
    local wtmp = os.getenv("WWAN_TMP_DIR") or "/tmp"
    local sess_path = wtmp .. "/doanduy_mbim_session_" .. bname .. ".dat"
    local tx_path = wtmp .. "/doanduy_mbim_tx_" .. bname .. ".dat"
    local foreign_holder = false
    if os.getenv("DD_SKIP_PROC_FD_SCAN") ~= "1" and type(nixio.fs.dir) == "function" then
        local my_pid = tostring((nixio.getpid and nixio.getpid()) or 0)
        local ok_d, diter = pcall(nixio.fs.dir, "/proc")
        if ok_d and diter then
            for ent in diter do
                if ent:match("^%d+$") and ent ~= my_pid then
                    local ok_fd, fiter = pcall(nixio.fs.dir, "/proc/" .. ent .. "/fd")
                    if ok_fd and fiter then
                        for fde in fiter do
                            local tgt = nixio.fs.readlink("/proc/" .. ent .. "/fd/" .. fde)
                            if tgt == mdev then foreign_holder = true; break end
                        end
                    end
                    if foreign_holder then break end
                end
            end
        end
    end
    local sess_exists = (nixio.fs.stat(sess_path, "type") == "reg")
    if not sess_exists and (foreign_holder or ext.mbim_allow_open_close ~= true) then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"mbim_endpoint_busy"}\n')
        os.exit(78)
    end
    local mfd = nixio.open(mdev, nixio.open_flags("rdwr", "nonblock"))
    if not mfd then
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"mbim_endpoint_busy"}\n')
        os.exit(78)
    end
    local init_sysfs = resolve_fd_sysfs(mfd) or ""
    if expect_sysfs_arg and #expect_sysfs_arg > 0 and verify_fd_sysfs_status(mfd, expect_sysfs_arg) ~= "ok" then
        pcall(function() mfd:close() end)
        io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"modem_identity_mismatch"}\n')
        os.exit(79)
    end
    local live_gen = qmi_transport_gen_tag(mfd, mdev, init_sysfs) or ""
    local cur_bid = read_boot_id() or ""
    local has_sess = false
    local allow_oc = false
    local init_tid = 1
    if sess_exists then
        local sf = io.open(sess_path, "r")
        local sline = sf and (sf:read("*l") or "") or ""
        if sf then sf:close() end
        local s_st, s_tid, s_dev, s_bid, s_gen = sline:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|\r\n]*)$")
        if s_st == "active" and s_dev == mdev and #cur_bid > 0 and s_bid == cur_bid and #live_gen > 0 and s_gen == live_gen then
            has_sess = true
            allow_oc = false
            local tf = io.open(tx_path, "r")
            if tf then
                local raw_t = tf:read("*l") or ""
                tf:close()
                init_tid = math.max(500, tonumber(raw_t:match("(%d+)"), 10) or 500)
            else
                init_tid = math.max(500, (tonumber(s_tid, 10) or 0) + 100)
            end
        else
            pcall(function() mfd:close() end)
            io.write('{"success":false,"state":"not_submitted","submitted":0,"total":0,"code":"mbim_endpoint_busy"}\n')
            os.exit(78)
        end
    else
        allow_oc = true
        init_tid = 1
    end
    local rxbuf = ""
    local io_ctx = {
        write_all = function(pkt)
            local pos, total, elapsed = 1, #pkt, 0
            local fds = {{ fd = mfd, events = nixio.poll_flags("out") }}
            while pos <= total do
                local n = mfd:write(pkt:sub(pos))
                if n and n > 0 then pos = pos + n
                else
                    if elapsed >= 1500 then return false, (pos > 1) end
                    nixio.poll(fds, 50); elapsed = elapsed + 50
                end
            end
            return true, true
        end,
        read_frame = function(want_type, want_tid, timeout_ms)
            local fds = {{ fd = mfd, events = nixio.poll_flags("in") }}
            local start_ms, elapsed = read_mono_ms(), 0
            local function take_buffered()
                while #rxbuf >= 12 do
                    local mt = qmi_rd32le(rxbuf, 1)
                    local ml = qmi_rd32le(rxbuf, 5)
                    local tid = qmi_rd32le(rxbuf, 9)
                    if not ml or ml < 12 or ml > 65536 then rxbuf = ""; return nil end
                    if #rxbuf < ml then return nil end
                    local pkt = rxbuf:sub(1, ml)
                    rxbuf = rxbuf:sub(ml + 1)
                    if mt == mqs.MBIM_INDICATE_STATUS_MSG then
                        -- Skip unsolicited indication
                    elseif mt == mqs.MBIM_FUNCTION_ERROR_MSG and tid == want_tid then
                        return pkt
                    elseif mt == want_type and tid == want_tid then
                        return pkt
                    end
                end
                return nil
            end
            local cached = take_buffered()
            if cached then return cached end
            while elapsed < (timeout_ms or 2000) do
                local rdy = nixio.poll(fds, 100)
                if rdy == true or (type(rdy) == "number" and rdy > 0) then
                    local ch = mfd:read(8192)
                    if ch and #ch > 0 then
                        rxbuf = rxbuf .. ch
                        local pkt = take_buffered()
                        if pkt then return pkt end
                    end
                end
                local now_ms = read_mono_ms()
                elapsed = (start_ms > 0 and now_ms >= start_ms) and math.max(elapsed + 100, now_ms - start_ms) or (elapsed + 100)
            end
            return nil
        end,
    }
    local sess_opts = {
        allow_open_close = allow_oc,
        initial_tid = init_tid,
        on_tid_advance = has_sess and function(next_t)
            write_atomic_file(tx_path, tostring(next_t) .. "\n")
        end or nil,
    }
    local mres = mqs.run_mbim_sms_session(io_ctx, sess_opts, function(txn, txn_uuid)
        local function verify_live_id(anchor_ic)
            local want_s = (expect_sysfs_arg and #expect_sysfs_arg > 0) and expect_sysfs_arg or init_sysfs
            if (mode == "mbim_send" or mode == "mbim_delete") and #want_s == 0 then
                return nil, "modem_identity_unavailable"
            end
            if #want_s > 0 and verify_fd_sysfs_status(mfd, want_s) ~= "ok" then
                return nil, "modem_identity_mismatch"
            end
            local want_tgen = (expect_tgen_arg and #expect_tgen_arg > 0) and expect_tgen_arg or live_gen
            local cur_tgen = qmi_transport_gen_tag(mfd, mdev, init_sysfs)
            if #want_tgen > 0 and not str_id_eq(cur_tgen, want_tgen, 1) then
                return nil, "modem_identity_mismatch"
            end
            local sub_ib, sub_st = txn_uuid(mqs.UUID_BASIC_CONNECT, mqs.MBIM_CID_SUBSCRIBER_READY_STATUS, 0, "", 3000, false)
            if not sub_ib then
                return nil, (sub_st == "not_opened" or sub_st == "timeout") and sub_st or "iccid_unavailable"
            end
            local sub_info, sub_perr = mqs.parse_mbim_subscriber_ready(sub_ib)
            if not sub_info or not sub_info.iccid or #sub_info.iccid < 10 then
                return nil, sub_perr or "iccid_unavailable"
            end
            local req_ic = anchor_ic or ((expect_iccid_arg and #expect_iccid_arg > 0) and expect_iccid_arg or nil)
            if req_ic and (#req_ic < 10 or not str_id_eq(sub_info.iccid, req_ic, 10)) then
                return nil, "sim_identity_mismatch"
            end
            return sub_info.iccid, cur_tgen
        end
        local anchor_ic, cur_tgen = verify_live_id(nil)
        if not anchor_ic then
            return { ok = false, state = "not_submitted", submitted = 0, total = send_pdus and #send_pdus or 0, code = cur_tgen }
        end
        if mode == "mbim_read" then
            local live_imei = ""
            local caps_ib = txn_uuid(mqs.UUID_BASIC_CONNECT, mqs.MBIM_CID_DEVICE_CAPS, 0, "", 2500, false)
            if caps_ib then live_imei = mqs.parse_mbim_device_caps_imei(caps_ib) or "" end
            local ib, st = txn(mqs.MBIM_CID_SMS_READ, 0, mqs.build_mbim_sms_read_info(mqs.MBIM_SMS_FLAG_ALL, 0), 5000, false)
            if not ib then return { ok = false, state = "not_submitted", code = st } end
            local recs, rerr = mqs.parse_mbim_sms_read_info(ib)
            if not recs then return { ok = false, state = "not_submitted", code = rerr } end
            local raw_msgs = {}
            for _, r in ipairs(recs) do
                local dec, dstat = decode_pdu(tostring(r.index), "SM", r.pdu_hex, nil)
                if dstat == "ok" and dec then
                    dec.raw_pdu = r.pdu_hex:upper()
                    raw_msgs[#raw_msgs + 1] = dec
                end
            end
            local live_iser = read_usb_iserial(init_sysfs) or ""
            local _, save_ok, v2_json, v1_json = group_and_save(raw_msgs, false, {
                backend = "mbim", modem_id = init_sysfs, iccid = anchor_ic,
                imei = live_imei, iserial = live_iser, transport_gen = cur_tgen or ""
            })
            return { ok = save_ok == true, state = "ok", v2_json = v2_json, v1_json = v1_json,
                modem_id = init_sysfs, imei = live_imei, iserial = live_iser, transport_gen = cur_tgen or "",
                code = save_ok and "" or "save_failed" }
        elseif mode == "mbim_send" then
            local sub = 0
            for _, pdu_hex in ipairs(send_pdus) do
                local ok_ic, err_ic = verify_live_id(anchor_ic)
                if not ok_ic then
                    return { ok = false, state = (sub > 0) and "partially_submitted" or "not_submitted", submitted = sub, total = #send_pdus, code = err_ic }
                end
                local sinfo, serr = mqs.build_mbim_sms_send_info(pdu_hex)
                if not sinfo then return { ok = false, state = (sub > 0) and "partially_submitted" or "not_submitted", submitted = sub, total = #send_pdus, code = serr } end
                local ib, st = txn(mqs.MBIM_CID_SMS_SEND, 1, sinfo, 15000, true)
                if not ib then
                    local st_cls = (st == "not_written") and ((sub > 0) and "partially_submitted" or "not_submitted") or ((sub > 0) and "partially_submitted" or "submission_unknown")
                    return { ok = false, state = st_cls, submitted = sub, total = #send_pdus, code = st }
                end
                sub = sub + 1
            end
            return { ok = true, state = "submitted", submitted = sub, total = #send_pdus, code = "" }
        else
            local _, want_nums = normalize_idx_csv(del_indices)
            if #want_nums == 0 then return { ok = false, state = "not_submitted", code = "invalid_index" } end
            local collected = {}
            for _, idn in ipairs(want_nums) do
                local ib, st = txn(mqs.MBIM_CID_SMS_READ, 0, mqs.build_mbim_sms_read_info(mqs.MBIM_SMS_FLAG_INDEX, idn), 4000, false)
                if not ib then return { ok = false, state = "not_submitted", code = st } end
                local recs, rerr = mqs.parse_mbim_sms_read_info(ib)
                if not recs or #recs ~= 1 or recs[1].index ~= idn then
                    return { ok = false, state = "not_submitted", code = rerr or "stale_message" }
                end
                collected[#collected + 1] = { index = idn, pdu_hex = recs[1].pdu_hex:upper() }
            end
            if mqs.compute_raw_pdu_fingerprint(collected) ~= expect_fp_arg then
                return { ok = false, state = "not_submitted", code = "stale_message" }
            end
            local deleted = 0
            for _, idn in ipairs(want_nums) do
                local ok_ic, err_ic = verify_live_id(anchor_ic)
                if not ok_ic then
                    return { ok = false, state = (deleted > 0) and "partially_deleted" or "not_submitted", submitted = deleted, total = #want_nums, code = err_ic }
                end
                local dinfo, derr = mqs.build_mbim_sms_delete_index_info(idn)
                if not dinfo then
                    return { ok = false, state = (deleted > 0) and "partially_deleted" or "not_submitted", submitted = deleted, total = #want_nums, code = derr }
                end
                local dib, dst = txn(mqs.MBIM_CID_SMS_DELETE, 1, dinfo, 4000, false)
                if not dib then
                    return { ok = false, state = (deleted > 0) and "partially_deleted" or "not_submitted", submitted = deleted, total = #want_nums, code = dst }
                end
                deleted = deleted + 1
            end
            return { ok = true, state = "deleted", submitted = deleted, total = #want_nums, code = "" }
        end
    end)
    pcall(function() mfd:close() end)
    if mode == "mbim_read" and mres.ok and emit_rpc_json_arg then
        io.write(string.format('{"success":true,"backend":"mbim","modem_id":"%s","imei":"%s","transport_gen":"%s","iserial":"%s","inbox_data":%s,"inbox":%s}\n',
            json_esc_str(mres.modem_id or ""), json_esc_str(mres.imei or ""),
            json_esc_str(mres.transport_gen or ""), json_esc_str(mres.iserial or ""),
            mres.v2_json or "{}", mres.v1_json or "[]"))
    else
        io.write(string.format('{"success":%s,"state":"%s","code":"%s","submitted":%d,"total":%d}\n',
            mres.ok and "true" or "false",
            json_esc_str(mres.state or ""),
            json_esc_str(mres.code or ""),
            tonumber(mres.submitted) or 0,
            tonumber(mres.total) or 0))
    end
    local exit_rc = 0
    if not mres.ok then
        if mres.code == "stale_message" then exit_rc = 76
        elseif mres.code == "sim_identity_mismatch" or mres.code == "iccid_unavailable" then exit_rc = 77
        elseif mres.code == "modem_identity_mismatch" or mres.code == "device_changed" then exit_rc = 79
        elseif mres.code == "mbim_endpoint_busy" then exit_rc = 78
        elseif mres.state == "submission_unknown" or mres.state == "partially_submitted" then exit_rc = 4
        else exit_rc = 1 end
    end
    os.exit(exit_rc)
else
    if qmi_device then
        local ok_r, rc_r = read_qmi_sms(qmi_device, false, expect_sysfs_arg, expect_iccid_arg, emit_rpc_json_arg)
        os.exit(ok_r and 0 or (rc_r or 1))
    elseif at_port then
        local ok_r, rc_r = read_at_sms(at_port, false, expect_iccid_arg, expect_sysfs_arg, emit_rpc_json_arg)
        os.exit(ok_r and 0 or (rc_r or 1))
    else
        os.exit(1)
    end
end
-- [/VERIFIED-GOLDEN]
