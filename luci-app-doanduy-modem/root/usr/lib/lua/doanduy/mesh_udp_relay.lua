#!/usr/bin/lua
-- DOANDUY Auto-Mesh Node UDP Discovery Relay (Voice Mic/Speaker 8995 + Tuya LAN 6666/6667)
-- Runs on L3 NAT Mesh Node: answers broadcast __DISCOVER_HUB__/__PING__ & forwards Tuya UDP beacons to Master
local nixio = require("nixio")

local lock_f = nixio.open("/var/lock/doanduy_mesh_udp_relay.lock", nixio.open_flags("wronly", "creat"), "0600")
if lock_f and not lock_f:lock("tlock") then
	pcall(function() lock_f:close() end)
	os.exit(0)
end

local up_gw = arg[1] or "192.168.1.1"
local node_lan = arg[2] or "192.168.10.1"
local poll_in = nixio.poll_flags("in")

local function is_local_client(ip)
	if type(ip) ~= "string" or ip == "" then return false end
	if ip == up_gw or ip == node_lan or ip == "127.0.0.1" then return false end
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if not a or a > 255 or b > 255 or c > 255 or d > 255 then return false end
	if a == 192 and b == 168 then return c ~= 252 end
	if a == 10 then return true end
	if a == 172 and b >= 16 and b <= 31 then
		if b == 31 and (c == 250 or c == 252 or c == 253) then return false end
		return true
	end
	return false
end

local fds = {}
for _, port in ipairs({ 8995, 6666, 6667 }) do
	local s = nixio.socket("inet", "dgram")
	if s then
		local ok = pcall(function()
			s:setopt("socket", "reuseaddr", 1)
			s:setopt("socket", "broadcast", 1)
			assert(s:bind(nil, port))
			s:setblocking(false)
		end)
		if ok then
			fds[#fds + 1] = { fd = s, events = poll_in, port = port }
		else
			pcall(function() s:close() end)
		end
	end
end

if #fds == 0 then os.exit(0) end

local fwd = nixio.socket("inet", "dgram")
while true do
	local rc = nixio.poll(fds, 2000)
	if rc and rc > 0 then
		for _, f in ipairs(fds) do
			if (f.revents or 0) > 0 then
				while true do
					local d, sip, sport = f.fd:recvfrom(2048)
					if not d then break end
					if is_local_client(sip) and sport then
						if f.port == 8995 then
							if d == "__DISCOVER_HUB__" then
								pcall(function() f.fd:sendto("__HUB_HERE__", sip, sport) end)
								if fwd then pcall(function() fwd:sendto("__PING__", up_gw, 8995) end) end
							elseif d == "__PING__" then
								pcall(function() f.fd:sendto("__PONG__", sip, sport) end)
							elseif fwd then
								pcall(function() fwd:sendto(d, up_gw, 8995) end)
							end
						elseif (f.port == 6666 or f.port == 6667) and fwd then
							pcall(function() fwd:sendto(d, up_gw, f.port) end)
						end
					end
				end
			end
		end
	end
end
