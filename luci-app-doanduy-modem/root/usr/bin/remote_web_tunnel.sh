#!/bin/sh
# [VERIFIED-GOLDEN: part4-remote-luci-tunnel | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# /usr/bin/remote_web_tunnel.sh - DOANDUY 5G Universal Remote LuCI Tunnel
# Tác quyền: Chuyên gia tối ưu hệ thống OpenWrt

TUNNEL_RUN_DIR="${TUNNEL_RUN_DIR:-${DOANDUY_RUN_DIR:-/var/run/doanduy}/remote_web}"
mkdir -p "$TUNNEL_RUN_DIR" 2>/dev/null || true
chmod 700 "$TUNNEL_RUN_DIR" 2>/dev/null || true
LOG_FILE="${TUNNEL_RUN_DIR}/remote_web.log"
PID_FILE="${TUNNEL_RUN_DIR}/remote_web.pid"
GEN_FILE="${TUNNEL_RUN_DIR}/remote_web.gen"
STATE_FILE="${TUNNEL_RUN_DIR}/remote_web.state"
WD_PID_FILE="${TUNNEL_RUN_DIR}/remote_web_wd.pid"
TUNNEL_LOCK="/var/lock/remote_web_tunnel.lock"
SELF_SCRIPT="$0"
SELF_BASE=$(basename "$0")
DOANDUY_PUBLIC_PROXY_PORT="${DOANDUY_PUBLIC_PROXY_PORT:-8088}"
REMOTE_AUTO_BIN="${DOANDUY_REMOTE_AUTO_BIN:-/usr/bin/doanduy_remote_auto.sh}"

run_bounded_tun() {
    local secs="$1"; shift
    if command -v timeout >/dev/null 2>&1; then
        if timeout -k 2 1 true >/dev/null 2>&1; then
            timeout -k 2 "$secs" "$@"
            return $?
        elif timeout -s KILL 1 true >/dev/null 2>&1; then
            timeout -s KILL "$secs" "$@"
            return $?
        fi
    fi
    local _pid="" _t=0 _rc=0
    "$@" </dev/null &
    _pid=$!
    while kill -0 "$_pid" 2>/dev/null; do
        if [ "$_t" -ge "$secs" ]; then
            kill -TERM "$_pid" 2>/dev/null || true
            sleep 1
            kill -KILL "$_pid" 2>/dev/null || true
            wait "$_pid" 2>/dev/null || true
            return 124
        fi
        sleep 1
        _t=$((_t + 1))
    done
    wait "$_pid"
    _rc=$?
    return "$_rc"
}

with_tunnel_lock() {
    local _max="${TUNNEL_LOCK_WAIT_TICKS:-180}" _i=0
    mkdir -p /var/lock 2>/dev/null || true
    if command -v flock >/dev/null 2>&1; then
        exec 7>"$TUNNEL_LOCK"
        while ! flock -x -n 7 2>/dev/null; do
            _i=$((_i + 1))
            [ "$_i" -ge "$_max" ] && { { command exec 7>&-; } 2>/dev/null || true; return 75; }
            usleep 200000 2>/dev/null || sleep 1
        done
    fi
    "$@"
}

mono_uptime() {
    local _v=""
    _v=$(awk '{ if ($1 ~ /^[0-9]+(\.[0-9]+)?$/) { print int($1); exit 0 } exit 1 }' /proc/uptime 2>/dev/null || true)
    [ -n "$_v" ] || return 1
    printf '%s' "$_v"
}

current_boot_id() {
    cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d ' \r\n'
}

pid_starttime() {
    local pid="$1" st=""
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    [ "$pid" -gt 1 ] && [ -r "/proc/$pid/stat" ] || return 1
    st=$(sed 's/^.*)[[:space:]]*//' "/proc/$pid/stat" 2>/dev/null | awk '{
        if (NF < 20 || $1 == "Z" || $20 !~ /^[0-9]+$/) exit 1
        printf "%s", $20
    }' 2>/dev/null)
    [ -n "$st" ] || return 1
    printf '%s' "$st"
}

pid_alive_with_st() {
    local pid="$1" expected_st="${2:-}" cur_st=""
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    [ "$pid" -gt 1 ] || return 1
    cur_st=$(pid_starttime "$pid") || return 1
    [ -z "$expected_st" ] || [ "$cur_st" = "$expected_st" ]
}

owned_pid() {
    local pid="$1" expected="$2" expected_st="${3:-}" cmd cur_st=""
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    [ "$pid" -gt 1 ] && [ -r "/proc/$pid/cmdline" ] || return 1
    if [ -n "$expected_st" ]; then
        cur_st=$(pid_starttime "$pid") || return 1
        [ "$cur_st" = "$expected_st" ] || return 1
    fi
    cmd=$(tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
    case "$expected:$cmd" in
        tunnel:*'tailscale funnel --https=443 '*|tunnel:*'cloudflared tunnel --url http://127.0.0.1:'*|owner:*'tailscale funnel --https=443 '*|owner:*'cloudflared tunnel --url http://127.0.0.1:'*|owner:*'doanduy_tun_owner'*|watchdog:*"${SELF_BASE} supervise "*|watchdog:*"${SELF_BASE} start "*) return 0 ;;
        *) return 1 ;;
    esac
}

pid_pgid() {
    local pid="$1"
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    [ "$pid" -gt 1 ] && [ -r "/proc/$pid/stat" ] || return 1
    sed 's/^.*)[[:space:]]*//' "/proc/$pid/stat" 2>/dev/null | awk '{
        if (NF < 3 || $1 == "Z" || $3 !~ /^[0-9]+$/) exit 1
        printf "%s", $3
    }' 2>/dev/null
}

find_child_tunnel_pid() {
    local parent_pid="$1" p="" bn="" ppid=""
    case "$parent_pid" in ''|*[!0-9]*) return 1 ;; esac
    for p in /proc/[0-9]*; do
        bn="${p##*/}"
        [ "$bn" != "$parent_pid" ] || continue
        [ -r "$p/stat" ] || continue
        ppid=$(sed 's/^.*)[[:space:]]*//' "$p/stat" 2>/dev/null | awk '{ if (NF < 2 || $1 == "Z") exit 1; printf "%s", $2 }' 2>/dev/null || true)
        if [ "$ppid" = "$parent_pid" ] && owned_pid "$bn" tunnel ""; then
            printf '%s' "$bn"
            return 0
        fi
    done
    return 1
}

launch_deadline_owner() {
    local mode="$1" dur_sec="$2"
    local _has_to_k=0 _has_to_kill=0 _has_setsid=0
    if command -v timeout >/dev/null 2>&1; then
        if timeout -k 5 1 true >/dev/null 2>&1; then
            _has_to_k=1
        elif timeout -s KILL 1 true >/dev/null 2>&1; then
            _has_to_kill=1
        fi
    fi
    command -v setsid >/dev/null 2>&1 && _has_setsid=1
    if command -v lua >/dev/null 2>&1 && printf 'local n=require("nixio"); assert(n.fork and n.setsid and n.execp and n.kill and n.waitpid and n.nanosleep)\n' | lua - >/dev/null 2>&1; then
        # Kernel-independent deadline lifetime owner in dedicated process group: survives supervisor death and hard-kills entire pgrp at dur_sec!
        if [ "$mode" = "TAILSCALE_FUNNEL" ]; then
            lua - "$dur_sec" "$DOANDUY_PUBLIC_PROXY_PORT" "doanduy_tun_owner" > "$LOG_FILE" 2>&1 7>&- << 'EOF_TUN_TS' &
local n = require("nixio")
local secs = tonumber(arg[1]) or 600
local pport = tostring(tonumber(arg[2]) or 8088)
local function read_up()
    local f = io.open("/proc/uptime", "r")
    if f then local s = f:read("*l"); f:close(); local v = s and tonumber(s:match("^([%d%.]+)")) if v then return v end end
    return nil
end
local t0 = read_up()
if not t0 then os.exit(125) end
local pid = n.fork()
if not pid then os.exit(125) end
if pid == 0 then
    n.setsid()
    n.execp("tailscale", "funnel", "--https=443", pport)
    os.exit(127)
end
local elapsed = 0
local last_wall = os.time()
local bad_up = 0
while true do
    local wp, st, code = n.waitpid(pid, "nohang")
    if wp and wp ~= 0 then os.exit(st == "exited" and (tonumber(code) or 0) or 1) end
    if wp == nil then os.exit(1) end
    local now = read_up()
    if now then
        bad_up = 0
        last_wall = os.time()
        if now < t0 then
            t0 = now - elapsed
        else
            local up_el = now - t0
            if up_el > elapsed then elapsed = up_el end
        end
    else
        bad_up = bad_up + 1
        elapsed = elapsed + 0.25
        if bad_up >= 3 then elapsed = secs end
    end
    if elapsed >= secs then
        n.kill(-pid, 15); n.kill(pid, 15)
        for _ = 1, 25 do
            local w2 = n.waitpid(pid, "nohang")
            if w2 and w2 ~= 0 and not n.kill(-pid, 0) then os.exit(bad_up >= 3 and 125 or 124) end
            n.nanosleep(0, 200000000)
        end
        n.kill(-pid, 9); n.kill(pid, 9)
        n.waitpid(pid, "nohang")
        os.exit(bad_up >= 3 and 125 or 124)
    end
    n.nanosleep(0, 250000000)
end
EOF_TUN_TS
        else
            lua - "$dur_sec" "$DOANDUY_PUBLIC_PROXY_PORT" "doanduy_tun_owner" > "$LOG_FILE" 2>&1 7>&- << 'EOF_TUN_CF' &
local n = require("nixio")
local secs = tonumber(arg[1]) or 600
local pport = tostring(tonumber(arg[2]) or 8088)
local function read_up()
    local f = io.open("/proc/uptime", "r")
    if f then local s = f:read("*l"); f:close(); local v = s and tonumber(s:match("^([%d%.]+)")) if v then return v end end
    return nil
end
local t0 = read_up()
if not t0 then os.exit(125) end
local pid = n.fork()
if not pid then os.exit(125) end
if pid == 0 then
    n.setsid()
    n.execp("/usr/bin/cloudflared", "tunnel", "--url", "http://127.0.0.1:" .. pport, "--no-autoupdate")
    os.exit(127)
end
local elapsed = 0
local last_wall = os.time()
local bad_up = 0
while true do
    local wp, st, code = n.waitpid(pid, "nohang")
    if wp and wp ~= 0 then os.exit(st == "exited" and (tonumber(code) or 0) or 1) end
    if wp == nil then os.exit(1) end
    local now = read_up()
    if now then
        bad_up = 0
        last_wall = os.time()
        if now < t0 then
            t0 = now - elapsed
        else
            local up_el = now - t0
            if up_el > elapsed then elapsed = up_el end
        end
    else
        bad_up = bad_up + 1
        elapsed = elapsed + 0.25
        if bad_up >= 3 then elapsed = secs end
    end
    if elapsed >= secs then
        n.kill(-pid, 15); n.kill(pid, 15)
        for _ = 1, 25 do
            local w2 = n.waitpid(pid, "nohang")
            if w2 and w2 ~= 0 and not n.kill(-pid, 0) then os.exit(bad_up >= 3 and 125 or 124) end
            n.nanosleep(0, 200000000)
        end
        n.kill(-pid, 9); n.kill(pid, 9)
        n.waitpid(pid, "nohang")
        os.exit(bad_up >= 3 and 125 or 124)
    end
    n.nanosleep(0, 250000000)
end
EOF_TUN_CF
        fi
        OWNER_LAUNCH_PID=$!
        return 0
    fi
    if [ "$_has_to_k" = "1" ]; then
        if [ "$mode" = "TAILSCALE_FUNNEL" ]; then
            if [ "$_has_setsid" = "1" ]; then
                setsid timeout -k 5 "$dur_sec" tailscale funnel --https=443 "$DOANDUY_PUBLIC_PROXY_PORT" > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            else
                timeout -k 5 "$dur_sec" tailscale funnel --https=443 "$DOANDUY_PUBLIC_PROXY_PORT" > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            fi
        else
            if [ "$_has_setsid" = "1" ]; then
                setsid timeout -k 5 "$dur_sec" /usr/bin/cloudflared tunnel --url "http://127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT}" --no-autoupdate > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            else
                timeout -k 5 "$dur_sec" /usr/bin/cloudflared tunnel --url "http://127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT}" --no-autoupdate > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            fi
        fi
    elif [ "$_has_to_kill" = "1" ]; then
        if [ "$mode" = "TAILSCALE_FUNNEL" ]; then
            if [ "$_has_setsid" = "1" ]; then
                setsid timeout -s KILL "$dur_sec" tailscale funnel --https=443 "$DOANDUY_PUBLIC_PROXY_PORT" > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            else
                timeout -s KILL "$dur_sec" tailscale funnel --https=443 "$DOANDUY_PUBLIC_PROXY_PORT" > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            fi
        else
            if [ "$_has_setsid" = "1" ]; then
                setsid timeout -s KILL "$dur_sec" /usr/bin/cloudflared tunnel --url "http://127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT}" --no-autoupdate > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            else
                timeout -s KILL "$dur_sec" /usr/bin/cloudflared tunnel --url "http://127.0.0.1:${DOANDUY_PUBLIC_PROXY_PORT}" --no-autoupdate > "$LOG_FILE" 2>&1 < /dev/null 7>&- &
            fi
        fi
    else
        # N03: Refuse to start an unsupervised/naked tunnel when NEITHER Nixio deadline parent NOR supported timeout works!
        return 1
    fi
    OWNER_LAUNCH_PID=$!
    return 0
}

new_tunnel_gen() {
    local rnd=""
    if [ -r /dev/urandom ] && command -v hexdump >/dev/null 2>&1; then
        rnd=$(hexdump -n 6 -e '6/1 "%02x"' /dev/urandom 2>/dev/null || true)
    fi
    [ -n "$rnd" ] || rnd="$$"
    printf '%s_%s_%s' "$(date +%s)" "$$" "$rnd"
}

kill_and_verify_pid() {
    local pid="$1" expected="$2" expected_st="${3:-}" _w=0 _pgid="" _my_pgid=""
    owned_pid "$pid" "$expected" "$expected_st" || return 0
    if [ "$expected" = "tunnel" ] || [ "$expected" = "owner" ]; then
        _pgid=$(pid_pgid "$pid" 2>/dev/null || true)
        _my_pgid=$(pid_pgid "$$" 2>/dev/null || true)
        if [ -n "$_pgid" ] && [ "$_pgid" = "$pid" ] && [ "$_pgid" != "$_my_pgid" ]; then
            kill -TERM "-$_pgid" 2>/dev/null || true
        fi
    fi
    kill -TERM "$pid" 2>/dev/null || true
    while [ "$_w" -lt 15 ]; do
        owned_pid "$pid" "$expected" "$expected_st" || return 0
        usleep 200000 2>/dev/null || sleep 1
        _w=$((_w + 1))
    done
    if [ -n "$_pgid" ] && [ "$_pgid" = "$pid" ] && [ "$_pgid" != "$_my_pgid" ]; then
        kill -KILL "-$_pgid" 2>/dev/null || true
    fi
    kill -KILL "$pid" 2>/dev/null || true
    _w=0
    while [ "$_w" -lt 10 ]; do
        owned_pid "$pid" "$expected" "$expected_st" || return 0
        usleep 200000 2>/dev/null || sleep 1
        _w=$((_w + 1))
    done
    owned_pid "$pid" "$expected" "$expected_st" && return 1
    return 0
}

stop_tunnel() {
    local silent="$1" called_by="${2:-}" expected_gen="${3:-}" expected_pid="${4:-}" expected_st="${5:-}" extra_wd_pid="${6:-}" extra_wd_st="${7:-}" expected_owner_pid="${8:-}" expected_owner_st="${9:-}"
    local state_pid="" state_st="" state_gen="" state_wd_pid="" state_wd_st="" state_owner_pid="" state_owner_st="" foreign_gen=0
    # R8-11: Empty generation NEVER triggers expiry teardown!
    if [ "$called_by" = "expiry" ] && [ -z "$expected_gen" ]; then
        return 1
    fi
    if [ -f "$STATE_FILE" ] && [ ! -L "$STATE_FILE" ] && [ -r "$STATE_FILE" ]; then
        state_pid=$(awk -F= '$1=="PID"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
        state_st=$(awk -F= '$1=="START_ST"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
        state_gen=$(awk -F= '$1=="GEN"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
        state_wd_pid=$(awk -F= '$1=="WD_PID"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
        state_wd_st=$(awk -F= '$1=="WD_ST"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
        state_owner_pid=$(awk -F= '$1=="OWNER_PID"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
        state_owner_st=$(awk -F= '$1=="OWNER_ST"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    fi
    if [ -n "$expected_gen" ]; then
        if [ -n "$state_gen" ] && [ "$state_gen" != "$expected_gen" ]; then
            foreign_gen=1
            if [ -n "$expected_pid" ]; then
                kill_and_verify_pid "$expected_pid" tunnel "$expected_st" || return 1
            fi
            if [ -n "$expected_owner_pid" ]; then
                kill_and_verify_pid "$expected_owner_pid" owner "$expected_owner_st" || return 1
            fi
            return 0
        fi
        if [ -z "$state_gen" ] && [ ! -f "$STATE_FILE" ] && [ -e "$GEN_FILE" ]; then
            local cur_gen=""
            cur_gen=$(cat "$GEN_FILE" 2>/dev/null | tr -d ' \r\n')
            if [ -z "$cur_gen" ]; then
                return 1
            fi
            if [ "$cur_gen" != "$expected_gen" ]; then
                if [ -n "$expected_pid" ]; then
                    kill_and_verify_pid "$expected_pid" tunnel "$expected_st" || return 1
                fi
                if [ -n "$expected_owner_pid" ]; then
                    kill_and_verify_pid "$expected_owner_pid" owner "$expected_owner_st" || return 1
                fi
                return 0
            fi
        fi
    fi
    # ALWAYS verify teardown of PID_FILE, carried expected_pid/expected_owner_pid, AND state_pid/state_owner_pid BEFORE cancelling watchdog or clearing metadata!
    if [ -e "$PID_FILE" ]; then
        local t_pid="" t_st=""
        if ! t_pid=$(cat "$PID_FILE" 2>/dev/null); then
            t_pid=""
        fi
        t_pid=$(printf '%s' "$t_pid" | tr -d ' \r\n')
        if [ -z "$t_pid" ]; then
            if [ -z "$expected_pid" ] && [ -z "$state_pid" ] && [ -z "$expected_owner_pid" ] && [ -z "$state_owner_pid" ] && [ ! -r "$PID_FILE" ]; then
                echo "ERROR_STOP"
                return 1
            fi
        else
            if [ -n "$expected_pid" ] && [ "$t_pid" = "$expected_pid" ]; then
                t_st="$expected_st"
            elif [ -n "$state_pid" ] && [ "$t_pid" = "$state_pid" ]; then
                t_st="$state_st"
            fi
            if ! kill_and_verify_pid "$t_pid" tunnel "$t_st"; then
                echo "ERROR_STOP"
                return 1
            fi
        fi
    fi
    if [ -n "$expected_pid" ]; then
        if ! kill_and_verify_pid "$expected_pid" tunnel "$expected_st"; then
            echo "ERROR_STOP"
            return 1
        fi
    fi
    if [ -n "$state_pid" ]; then
        if ! kill_and_verify_pid "$state_pid" tunnel "$state_st"; then
            echo "ERROR_STOP"
            return 1
        fi
    fi
    if [ -n "$expected_owner_pid" ]; then
        local _eo_child=""
        _eo_child=$(find_child_tunnel_pid "$expected_owner_pid" 2>/dev/null || true)
        [ -n "$_eo_child" ] && { kill_and_verify_pid "$_eo_child" tunnel "" || { echo "ERROR_STOP"; return 1; }; }
        if ! kill_and_verify_pid "$expected_owner_pid" owner "$expected_owner_st"; then
            echo "ERROR_STOP"
            return 1
        fi
    fi
    if [ -n "$state_owner_pid" ]; then
        local _so_child=""
        _so_child=$(find_child_tunnel_pid "$state_owner_pid" 2>/dev/null || true)
        [ -n "$_so_child" ] && { kill_and_verify_pid "$_so_child" tunnel "" || { echo "ERROR_STOP"; return 1; }; }
        if ! kill_and_verify_pid "$state_owner_pid" owner "$state_owner_st"; then
            echo "ERROR_STOP"
            return 1
        fi
    fi
    # Only after ALL child + deadline-owner identities are verified dead, cancel supervisor/watchdog processes!
    if [ "$called_by" != "expiry" ]; then
        if [ -f "$WD_PID_FILE" ]; then
            local wd_pid="" wd_st=""
            wd_pid=$(cat "$WD_PID_FILE" 2>/dev/null | tr -d ' \r\n')
            [ -n "$wd_pid" ] && [ "$wd_pid" = "$state_wd_pid" ] && wd_st="$state_wd_st"
            if [ -n "$wd_pid" ] && owned_pid "$wd_pid" watchdog "$wd_st"; then
                kill_and_verify_pid "$wd_pid" watchdog "$wd_st" >/dev/null 2>&1 || true
            fi
        fi
        if [ -n "$state_wd_pid" ] && owned_pid "$state_wd_pid" watchdog "$state_wd_st"; then
            kill_and_verify_pid "$state_wd_pid" watchdog "$state_wd_st" >/dev/null 2>&1 || true
        fi
        if [ -n "$extra_wd_pid" ] && owned_pid "$extra_wd_pid" watchdog "$extra_wd_st"; then
            kill_and_verify_pid "$extra_wd_pid" watchdog "$extra_wd_st" >/dev/null 2>&1 || true
        fi
    fi
    rm -f "$PID_FILE" "$GEN_FILE" "$WD_PID_FILE" "$STATE_FILE" "$LOG_FILE"
    if [ -x "$REMOTE_AUTO_BIN" ] && [ "$silent" != "silent" -o "$called_by" = "expiry" ]; then
        "$REMOTE_AUTO_BIN" stop_public_proxy >/dev/null 2>&1 || true
    fi

    if [ "$silent" != "silent" ]; then
        if [ -x /usr/bin/send_telegram ]; then
            /usr/bin/send_telegram "🔒 <b>ĐÃ ĐÓNG ĐƯỜNG DẪN QUẢN TRỊ TỪ XA!</b>
━━━━━━━━━━━━━━━━━━━
🛡️ Đường hầm bảo mật đã được ngắt hoàn toàn.
🚫 Toàn bộ liên kết truy cập LuCI từ xa đã vô hiệu hóa an toàn.
🧠 Router đã giải phóng 100% tài nguyên mạng."
        fi
    fi
    echo "STOPPED"
    return 0
}

has_root_password() {
    local h
    h=$(awk -F: '$1=="root"{print $2}' /etc/shadow 2>/dev/null)
    case "$h" in
        ""|"!"|"*"|"!!"|"x") return 1 ;;
        *) return 0 ;;
    esac
}

# Supervisor owns the tunnel child from millisecond 0: spawns deadline owner, reports ready_file to start_tunnel (under TUNNEL_LOCK),
# aborts immediately if launcher dies before ack, and enforces hard monotonic expiry teardown!
# R8-11: NEVER publish bare PID_FILE / GEN_FILE / WD_PID_FILE or partial STATE_FILE before start_tunnel publishes the single atomic STATE_FILE!
supervise_tunnel() {
    local mode="$1" dur_sec="$2" tun_gen="$3" ready_file="$4" ack_file="$5" launcher_pid="$6" launcher_st="$7"
    local c_pid="" c_st="" owner_pid="" owner_st="" my_pid="$$" my_st="" now_ts="" expire_ts="" now_mono="" dl_mono="" boot_id="" _sp="" _cancelled=0 _cw=0 _inner=""
    my_st=$(pid_starttime "$my_pid" 2>/dev/null || true)

    cleanup_supervised_child() {
        _cancelled=1
        [ -n "$_sp" ] && kill -TERM "$_sp" 2>/dev/null || true
        if [ -n "$c_pid" ]; then
            kill_and_verify_pid "$c_pid" tunnel "$c_st" >/dev/null 2>&1 || kill -KILL "$c_pid" 2>/dev/null || true
        fi
        if [ -n "$owner_pid" ]; then
            kill_and_verify_pid "$owner_pid" owner "$owner_st" >/dev/null 2>&1 || kill -KILL "$owner_pid" 2>/dev/null || true
        fi
        rm -f "$ready_file" "${ready_file}.tmp.$$" "$ack_file" 2>/dev/null || true
        exit 0
    }
    trap cleanup_supervised_child TERM INT HUP

    # Abort before spawning anything if launcher already died!
    if ! pid_alive_with_st "$launcher_pid" "$launcher_st"; then
        exit 0
    fi

    now_ts=$(date +%s)
    expire_ts=$((now_ts + dur_sec))
    now_mono=$(mono_uptime) || exit 1
    dl_mono=$((now_mono + dur_sec))
    boot_id=$(current_boot_id)
    case "$mode" in
        TAILSCALE_FUNNEL|CLOUDFLARE)
            OWNER_LAUNCH_PID=""
            if ! launch_deadline_owner "$mode" "$dur_sec"; then
                exit 1
            fi
            owner_pid="$OWNER_LAUNCH_PID"
            ;;
        *)
            exit 1
            ;;
    esac
    owner_st=$(pid_starttime "$owner_pid" 2>/dev/null || true)
    # Wait briefly for deadline owner to fork actual tunnel child so we pin BOTH owner and child identities!
    _cw=0
    while [ "$_cw" -lt 15 ]; do
        _inner=$(find_child_tunnel_pid "$owner_pid" 2>/dev/null || true)
        if [ -n "$_inner" ]; then
            c_pid="$_inner"
            c_st=$(pid_starttime "$c_pid" 2>/dev/null || true)
            break
        fi
        if owned_pid "$owner_pid" tunnel "$owner_st"; then
            c_pid="$owner_pid"
            c_st="$owner_st"
            break
        fi
        pid_alive_with_st "$owner_pid" "$owner_st" || break
        usleep 100000 2>/dev/null || sleep 1
        _cw=$((_cw + 1))
    done
    if [ -z "$c_pid" ] && pid_alive_with_st "$owner_pid" "$owner_st"; then
        c_pid="$owner_pid"
        c_st="$owner_st"
    fi

    if [ -z "$c_st" ] || [ -z "$owner_st" ]; then
        kill_and_verify_pid "$c_pid" tunnel "$c_st" >/dev/null 2>&1 || kill -KILL "$c_pid" 2>/dev/null || true
        kill_and_verify_pid "$owner_pid" owner "$owner_st" >/dev/null 2>&1 || kill -KILL "$owner_pid" 2>/dev/null || true
        rm -f "$ready_file" "${ready_file}.tmp.$$" 2>/dev/null || true
        exit 1
    fi

    if ! (umask 077; cat << EOF > "${ready_file}.tmp.$$"
PID=$c_pid
START_ST=$c_st
OWNER_PID=$owner_pid
OWNER_ST=$owner_st
WD_PID=$my_pid
WD_ST=$my_st
EXPIRE_TS=$expire_ts
START_TS=$now_ts
DEADLINE_MONO=$dl_mono
BOOT_ID=$boot_id
EOF
    ) 2>/dev/null
    then
        kill_and_verify_pid "$c_pid" tunnel "$c_st" >/dev/null 2>&1 || kill -KILL "$c_pid" 2>/dev/null || true
        kill_and_verify_pid "$owner_pid" owner "$owner_st" >/dev/null 2>&1 || kill -KILL "$owner_pid" 2>/dev/null || true
        rm -f "${ready_file}.tmp.$$" 2>/dev/null || true
        exit 1
    fi
    if ! mv -f "${ready_file}.tmp.$$" "$ready_file" 2>/dev/null; then
        kill_and_verify_pid "$c_pid" tunnel "$c_st" >/dev/null 2>&1 || kill -KILL "$c_pid" 2>/dev/null || true
        kill_and_verify_pid "$owner_pid" owner "$owner_st" >/dev/null 2>&1 || kill -KILL "$owner_pid" 2>/dev/null || true
        rm -f "${ready_file}.tmp.$$" 2>/dev/null || true
        exit 1
    fi

    # Handshake phase: watch launcher liveness until ack_file is created; if launcher dies before ack, immediately tear down child + owner!
    while [ ! -f "$ack_file" ]; do
        [ "$_cancelled" -eq 1 ] && exit 0
        if ! owned_pid "$c_pid" tunnel "$c_st" && ! owned_pid "$owner_pid" owner "$owner_st"; then
            exit 0
        fi
        if ! pid_alive_with_st "$launcher_pid" "$launcher_st" && [ ! -f "$ack_file" ]; then
            kill_and_verify_pid "$c_pid" tunnel "$c_st" >/dev/null 2>&1 || kill -KILL "$c_pid" 2>/dev/null || true
            kill_and_verify_pid "$owner_pid" owner "$owner_st" >/dev/null 2>&1 || kill -KILL "$owner_pid" 2>/dev/null || true
            with_tunnel_lock stop_tunnel silent expiry "$tun_gen" "$c_pid" "$c_st" "" "" "$owner_pid" "$owner_st" >/dev/null 2>&1 || true
            rm -f "$ready_file" 2>/dev/null || true
            exit 0
        fi
        local _up_now=""
        _up_now=$(mono_uptime) || _up_now=""
        [ -n "$_up_now" ] && [ "$_up_now" -ge "$dl_mono" ] && break
        usleep 200000 2>/dev/null || sleep 1
    done
    rm -f "$ready_file" "$ack_file" 2>/dev/null || true

    # Steady supervised lifetime: sleep remaining monotonic duration until dl_mono (fail-closed to teardown if /proc/uptime fails twice consecutively)!
    local rem=0 _up_cur="" _up_bad=0
    if _up_cur=$(mono_uptime); then
        rem=$((dl_mono - _up_cur))
    else
        _up_bad=1
        rem=1
    fi
    while [ "$rem" -gt 0 ]; do
        sleep "$rem" &
        _sp=$!
        wait "$_sp" 2>/dev/null || true
        _sp=""
        [ "$_cancelled" -eq 1 ] && exit 0
        if _up_cur=$(mono_uptime); then
            _up_bad=0
            rem=$((dl_mono - _up_cur))
        else
            _up_bad=$((_up_bad + 1))
            [ "$_up_bad" -ge 2 ] && break
            rem=1
        fi
    done
    [ "$_cancelled" -eq 1 ] && exit 0

    # Expiry teardown loop: fail-closed using carried (tun_gen, c_pid, c_st, owner_pid, owner_st)
    while :; do
        if [ ! -f "$STATE_FILE" ] && ! owned_pid "$c_pid" tunnel "$c_st" && ! owned_pid "$owner_pid" owner "$owner_st"; then
            exit 0
        fi
        if [ -r "$STATE_FILE" ]; then
            local _cur_g=""
            _cur_g=$(awk -F= '$1=="GEN"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
            if [ -n "$_cur_g" ] && [ "$_cur_g" != "$tun_gen" ]; then
                kill_and_verify_pid "$c_pid" tunnel "$c_st" >/dev/null 2>&1 || true
                kill_and_verify_pid "$owner_pid" owner "$owner_st" >/dev/null 2>&1 || true
                if ! owned_pid "$c_pid" tunnel "$c_st" && ! owned_pid "$owner_pid" owner "$owner_st"; then
                    exit 0
                fi
            fi
        fi
        if with_tunnel_lock stop_tunnel silent expiry "$tun_gen" "$c_pid" "$c_st" "" "" "$owner_pid" "$owner_st" >/dev/null 2>&1; then
            if ! owned_pid "$c_pid" tunnel "$c_st" && ! owned_pid "$owner_pid" owner "$owner_st"; then
                exit 0
            fi
        fi
        if ! owned_pid "$c_pid" tunnel "$c_st" && ! owned_pid "$owner_pid" owner "$owner_st" && [ ! -f "$STATE_FILE" ]; then
            exit 0
        fi
        sleep 2
    done
}

launch_supervised_mode() {
    local mode="$1" dur_sec="$2" tun_gen="$3" ready_file="$4" ack_file="$5" l_pid="$6" l_st="$7"
    rm -f "$ready_file" "$ack_file" 2>/dev/null || true
    sh "$SELF_SCRIPT" supervise "$mode" "$dur_sec" "$tun_gen" "$ready_file" "$ack_file" "$l_pid" "$l_st" >/dev/null 2>&1 < /dev/null 6>&- 7>&- &
    local sp_pid=$!
    local _w=0
    while [ "$_w" -lt 25 ]; do
        if [ -f "$ready_file" ]; then
            return 0
        fi
        kill -0 "$sp_pid" 2>/dev/null || return 1
        usleep 200000 2>/dev/null || sleep 1
        _w=$((_w + 1))
    done
    kill -TERM "$sp_pid" 2>/dev/null || true
    return 1
}

start_tunnel() {
    if ! has_root_password; then
        echo '{"status":"ERROR","msg":"Bắt buộc đặt mật khẩu root trước khi mở đường hầm công khai!"}'
        return 1
    fi
    if [ "$DOANDUY_PUBLIC_PROXY_PORT" = "80" ]; then
        echo '{"status":"ERROR","msg":"Cổng proxy cục bộ không hợp lệ (không được trỏ thẳng cổng 80)!"}'
        return 1
    fi
    local dur="${1:-10}"
    dur=$(echo "$dur" | tr -cd '0-9')
    [ -z "$dur" ] || [ "$dur" -lt 1 ] && dur=10
    [ "$dur" -gt 1440 ] && dur=1440
    local dur_sec=$((dur * 60))

    if ! stop_tunnel "silent" >/dev/null 2>&1; then
        echo '{"status":"ERROR","msg":"Không thể dừng đường hầm cũ đang chạy — từ chối mở đường hầm mới!"}'
        return 1
    fi
    if [ -x "$REMOTE_AUTO_BIN" ]; then
        if ! "$REMOTE_AUTO_BIN" ensure_public_proxy "$DOANDUY_PUBLIC_PROXY_PORT" >/dev/null 2>&1; then
            echo '{"status":"ERROR","msg":"Không thể khởi chạy listener giới hạn quyền 127.0.0.1:'"$DOANDUY_PUBLIC_PROXY_PORT"' — từ chối mở Tunnel công khai!"}'
            return 1
        fi
    else
        echo '{"status":"ERROR","msg":"Thiếu bộ kiểm soát proxy bảo mật — từ chối mở Tunnel trực tiếp ra cổng 80!"}'
        return 1
    fi

    local public_url="" t_pid="" t_st="" o_pid="" o_st="" wd_pid="" wd_st="" now_ts="" expire_ts="" dl_mono="" boot_id=""
    local tun_gen="" ready_file="" ack_file="" l_pid="$$" l_st=""
    l_st=$(pid_starttime "$l_pid" 2>/dev/null || true)
    tun_gen=$(new_tunnel_gen)
    ready_file="${TUNNEL_RUN_DIR}/remote_web_ready.${tun_gen}"
    ack_file="${TUNNEL_RUN_DIR}/remote_web_ack.${tun_gen}"
    local tunnel_type="TAILSCALE_FUNNEL"

    # Ưu tiên số 1: Tailscale Funnel serialized under TS_PROFILE_LOCK so profile-switch cannot race DNS resolution vs funnel launch!
    local ts_dns="" _ts_plk="/var/run/doanduy_ts_profile.lock"
    if command -v tailscale >/dev/null 2>&1; then
        mkdir -p /var/run 2>/dev/null || true
        if ! command -v flock >/dev/null 2>&1 || { exec 6>"$_ts_plk" && flock -x 6 2>/dev/null; }; then
            ts_dns=$(run_bounded_tun 2 tailscale status --json 2>/dev/null | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//')
            if [ -n "$ts_dns" ]; then
                if launch_supervised_mode "TAILSCALE_FUNNEL" "$dur_sec" "$tun_gen" "$ready_file" "$ack_file" "$l_pid" "$l_st"; then
                    t_pid=$(awk -F= '$1=="PID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    t_st=$(awk -F= '$1=="START_ST"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    o_pid=$(awk -F= '$1=="OWNER_PID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    o_st=$(awk -F= '$1=="OWNER_ST"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    wd_pid=$(awk -F= '$1=="WD_PID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    wd_st=$(awk -F= '$1=="WD_ST"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    now_ts=$(awk -F= '$1=="START_TS"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    expire_ts=$(awk -F= '$1=="EXPIRE_TS"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    dl_mono=$(awk -F= '$1=="DEADLINE_MONO"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    boot_id=$(awk -F= '$1=="BOOT_ID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
                    local ts_wait _ts_dns_now=""
                    for ts_wait in 1 2 3 4 5; do
                        sleep 1
                        { owned_pid "$t_pid" tunnel "$t_st" || owned_pid "$o_pid" owner "$o_st"; } || break
                        owned_pid "$wd_pid" watchdog "$wd_st" || break
                        if grep -Fq "https://${ts_dns}" "$LOG_FILE" 2>/dev/null; then
                            _ts_dns_now=$(run_bounded_tun 2 tailscale status --json 2>/dev/null | jsonfilter -e '$.Self.DNSName' 2>/dev/null | sed 's/\.$//')
                            if [ "$_ts_dns_now" = "$ts_dns" ]; then
                                public_url="https://${ts_dns}/cgi-bin/luci"
                            fi
                            break
                        fi
                    done
                fi
            fi
            { command exec 6>&-; } 2>/dev/null || true
        fi
    fi

    if [ -z "$public_url" ] && [ -x /usr/bin/cloudflared ]; then
        if [ -n "$t_pid" ] || [ -n "$o_pid" ] || [ -n "$wd_pid" ]; then
            if ! stop_tunnel silent "" "" "$t_pid" "$t_st" "$wd_pid" "$wd_st" "$o_pid" "$o_st" >/dev/null 2>&1; then
                rm -f "$ready_file" "$ack_file" 2>/dev/null || true
                echo '{"status":"ERROR","msg":"Không thể dừng tiến trình Tailscale Funnel đang chạy — hủy chuyển sang Cloudflare để không mất dấu PID!"}'
                return 1
            fi
            t_pid=""; t_st=""; o_pid=""; o_st=""; wd_pid=""; wd_st=""
        fi
        tunnel_type="CLOUDFLARE"
        tun_gen=$(new_tunnel_gen)
        rm -f "$ready_file" "$ack_file" 2>/dev/null || true
        ready_file="${TUNNEL_RUN_DIR}/remote_web_ready.${tun_gen}"
        ack_file="${TUNNEL_RUN_DIR}/remote_web_ack.${tun_gen}"
        if launch_supervised_mode "CLOUDFLARE" "$dur_sec" "$tun_gen" "$ready_file" "$ack_file" "$l_pid" "$l_st"; then
            t_pid=$(awk -F= '$1=="PID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            t_st=$(awk -F= '$1=="START_ST"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            o_pid=$(awk -F= '$1=="OWNER_PID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            o_st=$(awk -F= '$1=="OWNER_ST"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            wd_pid=$(awk -F= '$1=="WD_PID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            wd_st=$(awk -F= '$1=="WD_ST"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            now_ts=$(awk -F= '$1=="START_TS"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            expire_ts=$(awk -F= '$1=="EXPIRE_TS"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            dl_mono=$(awk -F= '$1=="DEADLINE_MONO"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            boot_id=$(awk -F= '$1=="BOOT_ID"{print $2; exit}' "$ready_file" 2>/dev/null | tr -d ' \r\n')
            local count=0
            while [ $count -lt 30 ]; do
                sleep 1
                count=$((count + 1))
                { owned_pid "$t_pid" tunnel "$t_st" || owned_pid "$o_pid" owner "$o_st"; } || break
                owned_pid "$wd_pid" watchdog "$wd_st" || break
                public_url=$(grep -oE 'https://[a-zA-Z0-9.-]+\.trycloudflare\.com' "$LOG_FILE" 2>/dev/null | head -n 1)
                [ -n "$public_url" ] && break
            done
            if [ -n "$public_url" ]; then
                sleep 3
            fi
        fi
    fi

    # Re-discover inner tunnel child PID if deadline owner forked it after ready_file was written
    if [ -n "$o_pid" ] && [ "$t_pid" = "$o_pid" ]; then
        local _disc_c=""
        _disc_c=$(find_child_tunnel_pid "$o_pid" 2>/dev/null || true)
        if [ -n "$_disc_c" ]; then
            t_pid="$_disc_c"
            t_st=$(pid_starttime "$t_pid" 2>/dev/null || true)
        fi
    fi

    # Bound optional Tailscale IP lookup BEFORE final liveness verification (P2-04: never let lookup hide a dead tunnel!)
    local ts_ip=""
    if command -v tailscale >/dev/null 2>&1; then
        ts_ip=$(run_bounded_tun 2 tailscale ip -4 2>/dev/null | head -n 1 | tr -d ' \r\n')
    fi
    [ -z "$ts_ip" ] && ts_ip=$(cat /etc/config/tailscale_ip 2>/dev/null | tr -d ' \r\n')
    local ts_link=""
    [ -n "$ts_ip" ] && ts_link="http://${ts_ip}/cgi-bin/luci"

    # Verify child identity, deadline owner, AND supervisor liveness IMMEDIATELY before publishing final STATE & returning OK!
    if [ -z "$public_url" ] || [ -z "$t_st" ] || [ -z "$o_st" ] || [ -z "$wd_st" ] || ! { owned_pid "$t_pid" tunnel "$t_st" || owned_pid "$o_pid" owner "$o_st"; } || ! owned_pid "$o_pid" owner "$o_st" || ! owned_pid "$wd_pid" watchdog "$wd_st"; then
        rm -f "$ready_file" "$ack_file" 2>/dev/null || true
        stop_tunnel "silent" "" "" "$t_pid" "$t_st" "$wd_pid" "$wd_st" "$o_pid" "$o_st" >/dev/null 2>&1 || true
        echo '{"status":"ERROR","msg":"Cần bật Tailscale Funnel hoặc cài cloudflared để mở Tunnel an toàn"}'
        return 1
    fi

    [ -n "$now_ts" ] || now_ts=$(date +%s)
    [ -n "$expire_ts" ] || expire_ts=$((now_ts + dur_sec))
    [ -n "$dl_mono" ] || dl_mono=$(($(mono_uptime) + dur_sec))
    [ -n "$boot_id" ] || boot_id=$(current_boot_id)
    local expire_time_str=$(date -d "@$expire_ts" "+%H:%M" 2>/dev/null)
    [ -z "$expire_time_str" ] && expire_time_str="${dur} phút nữa"

    # R8-11: Publish ONE atomic STATE_FILE containing pid, starttime, generation, boot_id, and monotonic deadline!
    local pub_ok=1
    if ! (umask 077; cat << EOF > "${STATE_FILE}.tmp.$$" && chmod 600 "${STATE_FILE}.tmp.$$"
URL=$public_url
EXPIRE_TS=$expire_ts
DEADLINE_MONO=$dl_mono
BOOT_ID=$boot_id
DURATION=$dur
PID=$t_pid
START_ST=$t_st
OWNER_PID=$o_pid
OWNER_ST=$o_st
WD_PID=$wd_pid
WD_ST=$wd_st
GEN=$tun_gen
START_TS=$now_ts
TYPE=$tunnel_type
EOF
    ) 2>/dev/null
    then
        pub_ok=0
    elif ! mv -f "${STATE_FILE}.tmp.$$" "$STATE_FILE" 2>/dev/null; then
        pub_ok=0
    fi
    # Final post-publish identity check right before acknowledging supervisor & returning OK!
    if [ "$pub_ok" != "1" ] || [ "$(awk -F= '$1=="GEN"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')" != "$tun_gen" ] || ! { owned_pid "$t_pid" tunnel "$t_st" || owned_pid "$o_pid" owner "$o_st"; } || ! owned_pid "$o_pid" owner "$o_st" || ! owned_pid "$wd_pid" watchdog "$wd_st"; then
        rm -f "${STATE_FILE}.tmp.$$" "$ready_file" "$ack_file" 2>/dev/null || true
        stop_tunnel "silent" "" "" "$t_pid" "$t_st" "$wd_pid" "$wd_st" "$o_pid" "$o_st" >/dev/null 2>&1 || true
        echo '{"status":"ERROR","msg":"Không thể lưu tệp trạng thái hoặc tiến trình Tunnel đã dừng sớm — đã dọn dẹp an toàn!"}'
        return 1
    fi
    : > "$ack_file" 2>/dev/null || {
        rm -f "$ready_file" "$ack_file" 2>/dev/null || true
        stop_tunnel "silent" "" "" "$t_pid" "$t_st" "$wd_pid" "$wd_st" "$o_pid" "$o_st" >/dev/null 2>&1 || true
        echo '{"status":"ERROR","msg":"Không thể chốt bắt tay watchdog cho Tunnel — đã dừng an toàn!"}'
        return 1
    }
    echo "{\"status\":\"OK\",\"url\":\"$public_url\",\"duration\":$dur,\"expire_time\":\"$expire_time_str\",\"type\":\"$tunnel_type\",\"tailscale_url\":\"$ts_link\"}"
    return 0
}

status_tunnel() {
    local url="" exp_ts="" dl_mono="" st_boot="" cur_boot="" dur="" t_type="" now_mono=0 remain_sec=0 remain_min=0
    local st_pid="" st_start="" st_owner="" st_owner_st="" st_gen="" _alive=0
    # R8-11: Wait while start lock is held; do nothing if STATE_FILE is missing or generation is empty!
    if [ ! -f "$STATE_FILE" ] || [ -L "$STATE_FILE" ]; then
        echo '{"status":"STOPPED"}'
        return 1
    fi
    url=$(awk -F= '$1=="URL"{print substr($0,index($0,"=")+1); exit}' "$STATE_FILE" 2>/dev/null | tr -d '\r\n')
    exp_ts=$(awk -F= '$1=="EXPIRE_TS"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -cd '0-9')
    dl_mono=$(awk -F= '$1=="DEADLINE_MONO"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -cd '0-9')
    st_boot=$(awk -F= '$1=="BOOT_ID"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    dur=$(awk -F= '$1=="DURATION"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -cd '0-9')
    t_type=$(awk -F= '$1=="TYPE"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    st_pid=$(awk -F= '$1=="PID"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    st_start=$(awk -F= '$1=="START_ST"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    st_owner=$(awk -F= '$1=="OWNER_PID"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    st_owner_st=$(awk -F= '$1=="OWNER_ST"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')
    st_gen=$(awk -F= '$1=="GEN"{print $2; exit}' "$STATE_FILE" 2>/dev/null | tr -d ' \r\n')

    if [ -z "$st_gen" ]; then
        echo '{"status":"STOPPED"}'
        return 1
    fi

    _is_any_tunnel_alive() {
        { [ -n "$st_pid" ] && owned_pid "$st_pid" tunnel "$st_start"; } && return 0
        { [ -n "$st_owner" ] && owned_pid "$st_owner" owner "$st_owner_st"; } && return 0
        return 1
    }

    if _is_any_tunnel_alive; then
        _alive=1
    fi
    if [ "$_alive" = "1" ]; then
        cur_boot=$(current_boot_id)
        if [ -n "$st_boot" ] && [ -n "$cur_boot" ] && [ "$st_boot" != "$cur_boot" ]; then
            remain_sec=0
        elif [ -n "$dl_mono" ]; then
            now_mono=$(mono_uptime)
            remain_sec=$((dl_mono - now_mono))
        elif [ -n "$exp_ts" ]; then
            remain_sec=$((exp_ts - $(date +%s)))
        else
            remain_sec=0
        fi
        if [ "$remain_sec" -gt 0 ]; then
            if [ -n "$url" ]; then
                remain_min=$((remain_sec / 60))
                [ "$remain_min" -lt 1 ] && remain_min=1
                echo "{\"status\":\"RUNNING\",\"url\":\"$url\",\"remaining\":$remain_min,\"duration\":${dur:-0},\"type\":\"${t_type:-Tunnel}\"}"
                return 0
            fi
            echo "{\"status\":\"EXPIRING\",\"url\":\"\",\"remaining\":0,\"duration\":${dur:-0},\"type\":\"${t_type:-Tunnel}\"}"
            return 0
        fi
        # Past monotonic deadline while tunnel child or deadline owner is STILL ALIVE: enforce teardown (already holding TUNNEL_LOCK!)
        stop_tunnel silent expiry "$st_gen" "$st_pid" "$st_start" "" "" "$st_owner" "$st_owner_st" >/dev/null 2>&1 || true
        if ! _is_any_tunnel_alive; then
            echo '{"status":"STOPPED"}'
            return 1
        fi
        echo "{\"status\":\"EXPIRING\",\"url\":\"$url\",\"remaining\":0,\"duration\":${dur:-0},\"type\":\"${t_type:-Tunnel}\",\"expired\":true}"
        return 0
    fi
    echo '{"status":"STOPPED"}'
    return 1
}

case "$1" in
    start)
        with_tunnel_lock start_tunnel "$2"
        ;;
    stop)
        with_tunnel_lock stop_tunnel "${2:-}"
        ;;
    status)
        _st_out=$(with_tunnel_lock status_tunnel)
        _st_rc=$?
        if [ -n "$_st_out" ]; then
            printf '%s\n' "$_st_out"
        elif [ "$_st_rc" -eq 75 ]; then
            echo '{"status":"BUSY"}'
        else
            echo '{"status":"STOPPED"}'
        fi
        exit "$_st_rc"
        ;;
    supervise)
        supervise_tunnel "$2" "$3" "$4" "$5" "$6" "$7" "$8"
        ;;
    *)
        echo "Usage: $0 {start [minutes]|stop|status}"
        exit 1
        ;;
esac

# [/VERIFIED-GOLDEN]
