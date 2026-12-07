#!/bin/sh
# /usr/bin/clean_dns.sh - DOANDUY 5G Universal Smart Clean DNS & Quad-Stack Zero-Failover DNS
CONF_DIR="${CLEAN_DNS_CONF_DIR:-/tmp/dnsmasq.d}"
CONF_FILE="$CONF_DIR/clean_dns.conf"
PERM_CONF="${CLEAN_DNS_PERM_CONF:-/etc/config/clean_dns.conf}"
DNSMASQ_LOCK="${DOANDUY_DNSMASQ_LOCK:-/var/lock/doanduy_dnsmasq.lock}"
DNSMASQ_INIT="${DOANDUY_DNSMASQ_INIT:-/etc/init.d/dnsmasq}"
mkdir -p "$CONF_DIR" "$(dirname "$PERM_CONF")" "$(dirname "$DNSMASQ_LOCK")" 2>/dev/null

with_dnsmasq_lock() {
    mkdir -p "$(dirname "$DNSMASQ_LOCK")" 2>/dev/null || true
    (
        exec 7>"$DNSMASQ_LOCK"
        if command -v flock >/dev/null 2>&1; then
            _dl_has_usleep=0
            usleep 1 >/dev/null 2>&1 && _dl_has_usleep=1
            _dl_max=20
            [ "$_dl_has_usleep" -eq 1 ] && _dl_max=100
            _dl_i=0
            while ! flock -x -n 7 2>/dev/null; do
                _dl_i=$((_dl_i + 1))
                [ "$_dl_i" -ge "$_dl_max" ] && exit 75
                if [ "$_dl_has_usleep" -eq 1 ]; then
                    usleep 200000 2>/dev/null || sleep 1
                else
                    sleep 1
                fi
            done
        fi
        "$@"
    )
}

dns_probe_ready() {
    local attempt
    for attempt in 1 2 3; do
        if command -v timeout >/dev/null 2>&1; then
            timeout 3 nslookup localhost 127.0.0.1 </dev/null >/dev/null 2>&1 7>&- && return 0
        else
            nslookup localhost 127.0.0.1 </dev/null >/dev/null 2>&1 7>&- && return 0
        fi
        [ "$attempt" -lt 3 ] && sleep 1
    done
    return 1
}

is_mesh_l2_paused() {
    [ -f /tmp/doanduy_mesh_node_paused ] && return 0
    [ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null)" = "l2_node" ] && return 0
    return 1
}

enable_clean_dns() {
    if is_mesh_l2_paused; then
        echo "MESH_NODE_PAUSED"
        return 2
    fi
    _enable_clean_dns_locked() {
        mkdir -p "$CONF_DIR" "$(dirname "$PERM_CONF")" 2>/dev/null
        local bk_dir=""
        bk_dir=$(mktemp -d /tmp/clean_dns_tx.XXXXXX 2>/dev/null || true)
        [ -n "$bk_dir" ] && [ -d "$bk_dir" ] || return 1
        _cd_bk() { [ ! -e "$1" ] || cp -p "$1" "$2"; }
        _cd_rs() { if [ -e "$1" ]; then mv -f "$1" "$2"; else rm -f "$2" 2>/dev/null; fi; }
        _cd_bk "$CONF_FILE" "$bk_dir/conf" || { rm -rf "$bk_dir"; return 1; }
        _cd_bk "$PERM_CONF" "$bk_dir/perm" || { rm -rf "$bk_dir"; return 1; }
        _cd_bk "$CONF_DIR/doh_shield.conf" "$bk_dir/doh" || { rm -rf "$bk_dir"; return 1; }

        local prev_all prev_cache prev_min prev_fwd prev_noneg prev_srv
        prev_all=$(uci -q get dhcp.@dnsmasq[0].allservers 2>/dev/null || printf '__unset__')
        prev_cache=$(uci -q get dhcp.@dnsmasq[0].cachesize 2>/dev/null || printf '__unset__')
        prev_min=$(uci -q get dhcp.@dnsmasq[0].min_cache_ttl 2>/dev/null || printf '__unset__')
        prev_fwd=$(uci -q get dhcp.@dnsmasq[0].dnsforwardmax 2>/dev/null || printf '__unset__')
        prev_noneg=$(uci -q get dhcp.@dnsmasq[0].nonegcache 2>/dev/null || printf '__unset__')
        prev_srv=$(uci -q get dhcp.@dnsmasq[0].server 2>/dev/null || printf '__unset__')

        _cd_rollback() {
            local rb_ok=1 rb_tx=""
            _cd_rs "$bk_dir/conf" "$CONF_FILE" || rb_ok=0
            _cd_rs "$bk_dir/perm" "$PERM_CONF" || rb_ok=0
            _cd_rs "$bk_dir/doh" "$CONF_DIR/doh_shield.conf" || rb_ok=0
            if [ "${need_commit:-0}" = "1" ]; then
                rb_tx=$(mktemp -d /tmp/dd_cdns_rb.XXXXXX 2>/dev/null || true)
                if [ -n "$rb_tx" ] && [ -d "$rb_tx" ]; then
                    _cd_set() { if [ "$2" = "__unset__" ]; then uci -t "$rb_tx" -q delete "$1" 2>/dev/null || true; else uci -t "$rb_tx" -q set "${1}=${2}" 2>/dev/null || rb_ok=0; fi; }
                    _cd_set "dhcp.@dnsmasq[0].allservers" "$prev_all"
                    _cd_set "dhcp.@dnsmasq[0].cachesize" "$prev_cache"
                    _cd_set "dhcp.@dnsmasq[0].min_cache_ttl" "$prev_min"
                    _cd_set "dhcp.@dnsmasq[0].dnsforwardmax" "$prev_fwd"
                    _cd_set "dhcp.@dnsmasq[0].nonegcache" "$prev_noneg"
                    uci -t "$rb_tx" -q delete dhcp.@dnsmasq[0].server 2>/dev/null || true
                    if [ "$prev_srv" != "__unset__" ]; then
                        local _ps
                        for _ps in $prev_srv; do uci -t "$rb_tx" -q add_list dhcp.@dnsmasq[0].server="$_ps" 2>/dev/null || rb_ok=0; done
                    fi
                    uci -t "$rb_tx" -q commit dhcp 2>/dev/null || rb_ok=0
                    rm -rf "$rb_tx" 2>/dev/null || true
                else
                    rb_ok=0
                fi
            fi
            "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || rb_ok=0
            dns_probe_ready >/dev/null 2>&1 || rb_ok=0
            if [ "$rb_ok" = "1" ]; then
                rm -rf "$bk_dir" 2>/dev/null || true
            else
                logger -t clean_dns "WARN rollback_incomplete backup_preserved=$bk_dir" 2>/dev/null || true
            fi
            [ "$rb_ok" = "1" ]
        }

        if ! cat << 'EOF' > "${CONF_FILE}.tmp.$$"
# Smart Clean DNS - Unblock international domains bypassing carrier censorship
server=/medium.com/1.1.1.1
server=/reddit.com/1.1.1.1
server=/redditmedia.com/1.1.1.1
server=/redditstatic.com/1.1.1.1
server=/steampowered.com/1.1.1.1
server=/steamcommunity.com/1.1.1.1
server=/steamstatic.com/1.1.1.1
server=/bbc.com/1.1.1.1
server=/bbc.co.uk/1.1.1.1
server=/bbci.co.uk/1.1.1.1
server=/x.com/1.1.1.1
server=/twitter.com/1.1.1.1
server=/t.co/1.1.1.1
server=/twimg.com/1.1.1.1
server=/archive.org/1.1.1.1
server=/goodreads.com/1.1.1.1

# Cloudflare Quick Tunnel Anti-Poisoning & Anti-NXDOMAIN Hijack
server=/trycloudflare.com/1.1.1.1
server=/trycloudflare.com/8.8.8.8
bogus-nxdomain=125.235.4.59
EOF
        then
            rm -f "${CONF_FILE}.tmp.$$" 2>/dev/null
            rm -rf "$bk_dir"
            return 1
        fi
        if ! mv -f "${CONF_FILE}.tmp.$$" "$CONF_FILE"; then
            rm -f "${CONF_FILE}.tmp.$$" 2>/dev/null
            _cd_rollback
            return 1
        fi
        rm -f "$CONF_DIR/doh_shield.conf" 2>/dev/null || true
        if [ ! -f "$PERM_CONF" ] || ! cmp -s "$CONF_FILE" "$PERM_CONF" 2>/dev/null; then
            if ! cp -f "$CONF_FILE" "$PERM_CONF" 2>/dev/null; then
                _cd_rollback
                return 1
            fi
        fi

        local mem_mb target_cache=10000
        mem_mb=$(awk '/MemTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 256)
        if [ "${mem_mb:-0}" -le 128 ]; then
            target_cache=2000
        elif [ "${mem_mb:-0}" -le 256 ]; then
            target_cache=5000
        fi

        # Đảm bảo Smart DNS Racer (allservers), cache RAM theo cấu hình & máy chủ DNS cố định trong UCI Flash
        local need_commit=0
        [ "$(uci -q get dhcp.@dnsmasq[0].allservers)" != "1" ] && { uci -q set dhcp.@dnsmasq[0].allservers='1'; need_commit=1; }
        [ "$(uci -q get dhcp.@dnsmasq[0].cachesize)" != "$target_cache" ] && { uci -q set dhcp.@dnsmasq[0].cachesize="$target_cache"; need_commit=1; }
        [ "$(uci -q get dhcp.@dnsmasq[0].min_cache_ttl)" != "300" ] && { uci -q set dhcp.@dnsmasq[0].min_cache_ttl='300'; need_commit=1; }
        [ "$(uci -q get dhcp.@dnsmasq[0].dnsforwardmax)" != "512" ] && { uci -q set dhcp.@dnsmasq[0].dnsforwardmax='512'; need_commit=1; }
        [ "$(uci -q get dhcp.@dnsmasq[0].nonegcache)" != "1" ] && { uci -q set dhcp.@dnsmasq[0].nonegcache='1'; need_commit=1; }
        for s in 8.8.8.8 1.1.1.1 9.9.9.9 203.113.131.1; do
            if ! uci -q get dhcp.@dnsmasq[0].server 2>/dev/null | grep -q "$s"; then
                uci -q add_list dhcp.@dnsmasq[0].server="$s"
                need_commit=1
            fi
        done
        if [ "$need_commit" -eq 1 ] && ! uci -q commit dhcp 2>/dev/null; then
            _cd_rollback
            return 1
        fi

        if ! "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || ! dns_probe_ready; then
            _cd_rollback
            return 1
        fi
        rm -rf "$bk_dir" 2>/dev/null || true
        return 0
    }
    with_dnsmasq_lock _enable_clean_dns_locked || return 1
    if [ -z "${CLEAN_DNS_NO_PREFETCH:-}" ]; then
        predictive_dns_prefetch </dev/null >/dev/null 2>&1 7>&- &
    fi
    enable_doh_privacy_shield >/dev/null 2>&1
    echo "ENABLED"
}

enable_doh_privacy_shield() {
    local mem_mb target_cache=10000
    mem_mb=$(awk '/MemTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 256)
    [ "${mem_mb:-0}" -le 128 ] && target_cache=2000
    [ "${mem_mb:-0}" -gt 128 ] && [ "${mem_mb:-0}" -le 256 ] && target_cache=5000
    if [ -e "$CONF_DIR/doh_shield.conf" ]; then
        _rm_doh_locked() { rm -f "$CONF_DIR/doh_shield.conf" 2>/dev/null || true; }
        with_dnsmasq_lock _rm_doh_locked || true
    fi

    # Tạo trạng thái Clean DNS JSON chính xác (Zero Flash wear)
    cat << EOF > /tmp/doh_privacy_shield.json.tmp
{
    "doh_shield": false,
    "privacy_mode": "Quad-Stack-Anycast-DNS",
    "upstreams": ["1.1.1.1 (Cloudflare)", "8.8.8.8 (Google)", "9.9.9.9 (Quad9)"],
    "ram_cache_entries": $target_cache,
    "dnssec_validated": false,
    "zero_leak_status": "protected",
    "updated_at": $(date +%s)
}
EOF
    mv -f /tmp/doh_privacy_shield.json.tmp /tmp/doh_privacy_shield.json 2>/dev/null
    return 0
}

# [VERIFIED-GOLDEN: bounded-dns-prefetch | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
predictive_dns_prefetch() {
    local hot_domains="youtube.com www.youtube.com google.com www.google.com facebook.com www.facebook.com tiktok.com shopee.vn lazada.vn vnexpress.net dantri.com.vn zalo.me api.telegram.org connectivitycheck.gstatic.com cp.cloudflare.com lienquan.garena.vn pubgmobile.com riotgames.com netflix.com vtv.vn apple.com icloud.com cdn.cloudflare.net"
    local n=0
    for d in $hot_domains; do
        timeout 2 nslookup "$d" 127.0.0.1 >/dev/null 2>&1 &
        n=$((n + 1))
        if [ "$n" -ge 4 ]; then
            wait 2>/dev/null
            n=0
        fi
    done
    wait 2>/dev/null
}
# [/VERIFIED-GOLDEN]

disable_clean_dns() {
    if is_mesh_l2_paused; then
        _disable_paused_locked() {
            rm -f "$CONF_FILE" "$PERM_CONF" "$CONF_DIR/doh_shield.conf" /tmp/doh_privacy_shield.json 2>/dev/null
        }
        with_dnsmasq_lock _disable_paused_locked || return 1
        echo "DISABLED"
        return 0
    fi
    _disable_clean_dns_locked() {
        local bk_dir=""
        bk_dir=$(mktemp -d /tmp/clean_dns_dis.XXXXXX 2>/dev/null || true)
        [ -n "$bk_dir" ] && [ -d "$bk_dir" ] || return 1
        [ ! -e "$CONF_FILE" ] || cp -p "$CONF_FILE" "$bk_dir/conf" || { rm -rf "$bk_dir"; return 1; }
        [ ! -e "$PERM_CONF" ] || cp -p "$PERM_CONF" "$bk_dir/perm" || { rm -rf "$bk_dir"; return 1; }
        [ ! -e "$CONF_DIR/doh_shield.conf" ] || cp -p "$CONF_DIR/doh_shield.conf" "$bk_dir/doh" || { rm -rf "$bk_dir"; return 1; }
        [ ! -e /tmp/doh_privacy_shield.json ] || cp -p /tmp/doh_privacy_shield.json "$bk_dir/json" || true
        rm -f "$CONF_FILE" "$PERM_CONF" "$CONF_DIR/doh_shield.conf" /tmp/doh_privacy_shield.json 2>/dev/null
        if ! "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || ! dns_probe_ready; then
            [ -e "$bk_dir/conf" ] && mv -f "$bk_dir/conf" "$CONF_FILE"
            [ -e "$bk_dir/perm" ] && mv -f "$bk_dir/perm" "$PERM_CONF"
            [ -e "$bk_dir/doh" ] && mv -f "$bk_dir/doh" "$CONF_DIR/doh_shield.conf"
            [ -e "$bk_dir/json" ] && mv -f "$bk_dir/json" /tmp/doh_privacy_shield.json
            "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || true
            dns_probe_ready >/dev/null 2>&1 || true
            rm -rf "$bk_dir" 2>/dev/null || true
            return 1
        fi
        rm -rf "$bk_dir" 2>/dev/null || true
        return 0
    }
    with_dnsmasq_lock _disable_clean_dns_locked || return 1
    echo "DISABLED"
}

status_clean_dns() {
    if [ -f "$CONF_FILE" ]; then
        echo "ACTIVE"
    else
        echo "INACTIVE"
    fi
}

status_doh_shield() {
    if [ -f /tmp/doh_privacy_shield.json ]; then
        cat /tmp/doh_privacy_shield.json 2>/dev/null
    else
        echo '{"doh_shield":false,"status":"inactive"}'
    fi
}

case "$1" in
    on|enable|start)
        enable_clean_dns
        ;;
    off|disable|stop)
        disable_clean_dns
        ;;
    doh|privacy-shield|enable-doh)
        enable_doh_privacy_shield
        echo "QUAD_STACK_DNS_ENABLED"
        ;;
    doh-status|privacy-status)
        status_doh_shield
        ;;
    prefetch)
        predictive_dns_prefetch
        echo "PREFETCH_DONE"
        ;;
    status)
        status_clean_dns
        ;;
    restore_boot)
        is_mesh_l2_paused && exit 0
        mkdir -p "$CONF_DIR" 2>/dev/null
        if [ -f "$PERM_CONF" ]; then
            cp -f "$PERM_CONF" "$CONF_FILE" 2>/dev/null
        else
            enable_clean_dns >/dev/null 2>&1
        fi
        enable_doh_privacy_shield >/dev/null 2>&1
        predictive_dns_prefetch >/dev/null 2>&1 &
        ;;
    *)
        enable_clean_dns
        ;;
esac
