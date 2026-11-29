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

local function find_gpio_event_dev()
	for idx = 0, 7 do
		local name = read_all("/sys/class/input/event" .. idx .. "/device/name") or ""
		if name:lower():find("gpio") or name:lower():find("key") then
			local dev = "/dev/input/event" .. idx
			if nixio.fs.access(dev, "r") then return dev end
		end
	end
	if nixio.fs.access("/dev/input/event0", "r") then return "/dev/input/event0" end
	return nil
end

local dev = find_gpio_event_dev()
if not dev then os.exit(0) end

local fd = nixio.open(dev, "rdonly")
if not fd then os.exit(0) end

local press_t = nil
local last_fire = 0

while true do
	local buf = fd:read(EV_SZ)
	if not buf then
		nixio.nanosleep(1, 0)
	elseif #buf == EV_SZ then
		local etype = u16(buf, TYPE_OFF)
		local ecode = u16(buf, TYPE_OFF + 2)
		local eval  = i32(buf, TYPE_OFF + 4)
		-- EV_SW (5) for BTN_9 (0x109=265) or BTN_0 (0x100=256)
		if etype == 5 and (ecode == 265 or ecode == 256) then
			local now = os.time()
			if eval == 1 then
				press_t = now
			elseif eval == 0 then
				local dt = press_t and (now - press_t) or 0
				press_t = nil
				if now - last_fire >= 2 then
					last_fire = now
					local cmd = (dt >= 10) and "button_unmesh" or "button_toggle"
					os.execute("/usr/bin/auto_mesh " .. cmd .. " >/dev/null 2>&1 &")
				end
			end
		end
	end
end
