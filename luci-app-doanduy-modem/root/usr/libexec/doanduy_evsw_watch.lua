#!/usr/bin/lua
-- Runtime EV_SW fallback watcher for third-party OpenWrt repos whose DTS still sets EV_SW on label="mesh"
local nixio = require "nixio"

local function read_all(p)
	local f = io.open(p, "rb")
	if not f then return nil end
	local d = f:read("*a")
	f:close()
	return d
end

local function is_64bit()
	local f = io.popen("uname -m 2>/dev/null")
	local m = f and f:read("*l") or ""
	if f then f:close() end
	return m:find("64") ~= nil
end

local function is_big_endian()
	local f = io.popen("uname -m 2>/dev/null")
	local m = f and f:read("*l") or ""
	if f then f:close() end
	return m:match("^mips") and not m:match("el")
end

local EV_SZ = is_64bit() and 24 or 16
local TYPE_OFF = is_64bit() and 17 or 9
local BE = is_big_endian()

local function u16(s, i)
	local b1, b2 = s:byte(i, i + 1)
	if BE then return b1 * 256 + b2 end
	return b1 + b2 * 256
end

local function i32(s, i)
	local b1, b2, b3, b4 = s:byte(i, i + 3)
	local v = BE and (((b1 * 256 + b2) * 256 + b3) * 256 + b4)
	             or  (b1 + b2 * 256 + b3 * 65536 + b4 * 16777216)
	if v >= 2147483648 then v = v - 4294967296 end
	return v
end

local function mono_now()
	local f = io.open("/proc/uptime", "r")
	if f then
		local ln = f:read("*l")
		f:close()
		local up = ln and tonumber(ln:match("^([%d%.]+)"))
		if up then return up end
	end
	return os.time()
end

local function read_be32(p)
	local d = read_all(p)
	if not d or #d < 4 then return nil end
	local b1, b2, b3, b4 = d:byte(1, 4)
	return ((b1 * 256 + b2) * 256 + b3) * 256 + b4
end

-- Strict Linux input event validation: EV_KEY=1 (codes 1..767), EV_SW=5 (codes 0..16, SW_MAX=0x10)
local EV_KEY = 1
local EV_SW  = 5
local SW_MAX = 16

local function validate_binding(etype, ecode)
	etype = tonumber(etype)
	ecode = tonumber(ecode)
	if etype == EV_SW and ecode and ecode == math.floor(ecode) and ecode >= 0 and ecode <= SW_MAX then
		return EV_SW, ecode
	end
	if etype == EV_KEY and ecode and ecode == math.floor(ecode) and ecode >= 1 and ecode <= 767 then
		return EV_KEY, ecode
	end
	return nil, nil
end

local function is_valid_event_dev(dev)
	if type(dev) ~= "string" then return false end
	if not dev:match("^/dev/input/event%d+$") then return false end
	return nixio.fs and nixio.fs.access and nixio.fs.access(dev, "r") or false
end

-- Reject unknown/fallback bindings and refuse attaching to an arbitrary/first GPIO event device!
-- Caller (init script) MUST supply exact validated (dev, type, code).
local dev = arg[1]
local dt_type, dt_code = validate_binding(arg[2], arg[3])
if not is_valid_event_dev(dev) or not dt_type or not dt_code then
	os.exit(0)
end

local fd = nixio.open(dev, "rdonly")
if not fd then os.exit(0) end

local pressed = false
local press_t = nil
local last_fire = -10

local EV_SW_TYPE = 5
while true do
	local buf = fd and fd:read(EV_SZ) or nil
	if not buf or #buf == 0 then
		if fd then pcall(function() fd:close() end); fd = nil end
		nixio.nanosleep(1, 0)
		fd = nixio.open(dev, "rdonly")
	elseif #buf == EV_SZ then
		local etype = u16(buf, TYPE_OFF)
		local ecode = u16(buf, TYPE_OFF + 2)
		local eval  = i32(buf, TYPE_OFF + 4)
		if etype == dt_type and ecode == dt_code then
			local now = mono_now()
			if dt_type == EV_SW_TYPE then
				-- EV_SW is a 2-state slide switch (ON/OFF): never measure hold >=10s as button_unmesh!
				if (eval == 1 or eval == 0) and (now - last_fire) >= 2 then
					last_fire = now
					os.execute("/usr/bin/auto_mesh button_toggle >/dev/null 2>&1 &")
				end
			elseif eval == 1 then
				pressed = true
				press_t = now
			elseif eval == 0 then
				-- Momentary EV_KEY: require matched press (eval == 1) before firing on release (eval == 0)
				if pressed and press_t then
					local dt = now - press_t
					pressed = false
					press_t = nil
					if (now - last_fire) >= 2 then
						last_fire = now
						local cmd = (dt >= 10) and "button_unmesh" or "button_toggle"
						os.execute("/usr/bin/auto_mesh " .. cmd .. " >/dev/null 2>&1 &")
					end
				else
					pressed = false
					press_t = nil
				end
			end
		end
	end
end
