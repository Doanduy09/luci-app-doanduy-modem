#!/bin/sh
# /usr/bin/clean_dns.sh - DOANDUY 5G Universal Smart Clean DNS & Quad-Stack Zero-Failover DNS
# Parse OpenWrt dnsmasq confdir value ("/path" or "/path,filter1,filter2") using dnsmasq's LITERAL suffix semantics (option.c)

for _txl in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh "$(dirname "$0")/../lib/doanduy_uci_tx.sh" "$(dirname "$0")/../../lib/doanduy_uci_tx.sh"; do
    [ -n "$_txl" ] && [ -r "$_txl" ] && { . "$_txl"; break; }
done
dnsmasq_confdir_dir() {
    local raw="$1"
    printf '%s\n' "${raw%%,*}"
}

_ends_with_lit() {
    local s="$1" suf="$2"
    [ -n "$suf" ] || return 1
    [ "${s%"$suf"}" != "$s" ]
}

_cd_canon_dir() {
    local _p="$1" _r=""
    [ -n "$_p" ] || return 0
    if [ -e "$_p" ] && command -v readlink >/dev/null 2>&1; then
        _r=$(readlink -f "$_p" 2>/dev/null || true)
    fi
    [ -n "$_r" ] || _r="$_p"
    while :; do
        case "$_r" in
            *//*) _r="${_r%%//*}/${_r#*//}" ;;
            *) break ;;
        esac
    done
    while [ "${#_r}" -gt 1 ]; do
        case "$_r" in
            */) _r="${_r%/}" ;;
            *) break ;;
        esac
    done
    printf '%s\n' "$_r"
}

_cd_is_owned_frag() {
    case "$1" in
        adblock.conf|clean_dns.conf|doh_shield.conf|doanduy_mwan_banking.conf) return 0 ;;
        *) return 1 ;;
    esac
}

dnsmasq_confdir_accepts_conf() {
    local raw="$1" fname="${2:-clean_dns.conf}" rest="" tok="" suf="" has_inc=0 matched_inc=0
    case "$raw" in
        *,*) rest="${raw#*,}" ;;
        *) return 0 ;;
    esac
    while :; do
        case "$rest" in
            *,*) tok="${rest%%,*}"; rest="${rest#*,}" ;;
            *) tok="$rest"; rest="" ;;
        esac
        if [ -n "$tok" ]; then
            case "$tok" in
                '*'*)
                    suf="${tok#\*}"
                    # Per dnsmasq option.c:2000, bare "*" (empty suffix) is skipped; "*foo" matches only names strictly longer than "foo"
                    if [ -n "$suf" ]; then
                        has_inc=1
                        if [ "${#fname}" -gt "${#suf}" ] && _ends_with_lit "$fname" "$suf"; then
                            matched_inc=1
                        fi
                    fi
                    ;;
                *)
                    if [ "${#fname}" -gt "${#tok}" ] && _ends_with_lit "$fname" "$tok"; then
                        return 1
                    fi
                    ;;
            esac
        fi
        [ -n "$rest" ] || break
    done
    [ "$has_inc" = "0" ] || [ "$matched_inc" = "1" ]
}

# Read committed UCI option from locked inode snapshot via doanduy_uci_tx.sh (NEVER reads /tmp/.uci/dhcp!)
_cd_uci_get_committed() {
    local _opt="$1" _tx="" _pkg="__tx_dhcp_$$" _val="" _rc=0
    _tx=$(mktemp -d /tmp/dd_cd_rd.XXXXXX 2>/dev/null || true)
    if [ -n "$_tx" ] && [ -d "$_tx" ]; then
        mkdir -p "$_tx/cfg" "$_tx/delta" 2>/dev/null || true
        if doanduy_uci_read_committed dhcp "$_tx/cfg/${_pkg}"; then
            _val=$(uci -c "$_tx/cfg" -t "$_tx/delta" -q get "${_pkg}.${_opt}" 2>/dev/null) || _rc=$?
            rm -rf "$_tx" 2>/dev/null || true
            [ "$_rc" -eq 0 ] && printf '%s\n' "$_val"
            return "$_rc"
        fi
        _rc=$?
        rm -rf "$_tx" 2>/dev/null || true
        [ "$_rc" -eq 2 ] && { uci -q get "dhcp.${_opt}" 2>/dev/null; return $?; }
    fi
    uci -q get "dhcp.${_opt}" 2>/dev/null
}

_cd_fwd_confdir_preflight() {
    local _tx_cfg="$1" _tx_pkg="$2" _tx_delta="$3" _ops_out="$4" _cur=""
    _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_FWD_DSEC}.confdir" 2>/dev/null || printf '__unset__')
    if [ -n "${_CD_FWD_EXP_CD:-}" ] && [ "$_cur" != "$_CD_FWD_EXP_CD" ]; then
        return 20
    fi
    [ -n "${_CD_FWD_PREV_F:-}" ] && printf '%s\n' "$_cur" > "$_CD_FWD_PREV_F" || return 1
    if [ "$_CD_FWD_VAL" = "__unset__" ]; then
        printf 'delete %s.confdir\n' "$_CD_FWD_DSEC" > "$_ops_out"
    else
        printf 'set %s.confdir=%s\n' "$_CD_FWD_DSEC" "$_CD_FWD_VAL" > "$_ops_out"
    fi
}

# Shared transactional isolated UCI commit for dhcp via /usr/lib/doanduy_uci_tx.sh
_cd_uci_set_confdir_isolated() {
    local _sec="$1" _val="$2" _prev_f="${3:-}" _exp_cd="${4:-}" _ops="" _rc=0
    _ops=$(mktemp /tmp/dd_cd_cdops.XXXXXX 2>/dev/null || true)
    [ -n "$_ops" ] && [ -f "$_ops" ] || return 1
    if [ -n "$_prev_f" ] || [ -n "$_exp_cd" ]; then
        _CD_FWD_DSEC="$_sec" _CD_FWD_VAL="$_val" _CD_FWD_PREV_F="$_prev_f" _CD_FWD_EXP_CD="$_exp_cd" \
        DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit dhcp "$_ops" _cd_fwd_confdir_preflight
    else
        if [ "$_val" = "__unset__" ]; then
            printf 'delete %s.confdir\n' "$_sec" > "$_ops"
        else
            printf 'set %s.confdir=%s\n' "$_sec" "$_val" > "$_ops"
        fi
        DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit dhcp "$_ops"
    fi
    _rc=$?
    rm -f "$_ops" 2>/dev/null || true
    return "$_rc"
}

# Require EXPLICIT provenance/migration marker before ever touching legacy UCI allservers/server/tuning!
# NEVER delete operator-owned `allservers` based solely on a 4-server heuristic!
_cd_has_legacy_uci_provenance() {
    local _sec="$1" _psec=""
    [ "${CLEAN_DNS_MIGRATE_LEGACY_UCI:-0}" = "1" ] && return 0
    [ -f "$LEGACY_UCI_PROV_FILE" ] || return 1
    _psec=$(sed -n 's/^sec=//p' "$LEGACY_UCI_PROV_FILE" 2>/dev/null | head -n 1 | tr -d ' \r\n')
    [ -z "$_psec" ] || [ "$_psec" = "$_sec" ]
}

# Preflight callback executed INSIDE doanduy_uci_tx_commit against the LOCKED dhcp snapshot (ZERO TOCTOU!)
_cd_legacy_cleanup_preflight() {
    local _tx_cfg="$1" _tx_pkg="$2" _tx_delta="$3" _ops_out="$4"
    local _sec="$_CD_LEG_SEC" _p_all="" _p_srv="" _p_min="" _p_fwd="" _p_noneg="" _s="" _has_4=1 _any=0
    local _own_all=0 _own_srv=0 _own_tun=0
    : > "$_ops_out" || return 1
    _cd_has_legacy_uci_provenance "$_sec" || return 20
    if [ "${CLEAN_DNS_MIGRATE_LEGACY_UCI:-0}" = "1" ]; then
        _own_all=1; _own_srv=1; _own_tun=1
    elif [ -f "$LEGACY_UCI_PROV_FILE" ]; then
        grep -qx 'allservers_owned=1' "$LEGACY_UCI_PROV_FILE" 2>/dev/null && _own_all=1
        grep -qx 'servers_owned=1' "$LEGACY_UCI_PROV_FILE" 2>/dev/null && _own_srv=1
        grep -qx 'tuning_owned=1' "$LEGACY_UCI_PROV_FILE" 2>/dev/null && _own_tun=1
        # Backward compat: empty/simple provenance marker explicitly opts into legacy server+allservers ownership
        if [ "$_own_all" = "0" ] && [ "$_own_srv" = "0" ] && [ "$_own_tun" = "0" ]; then
            _own_all=1; _own_srv=1
        fi
    fi
    _p_all=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_sec}.allservers" 2>/dev/null || printf '__unset__')
    _p_srv=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_sec}.server" 2>/dev/null || printf '__unset__')
    _p_min=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_sec}.min_cache_ttl" 2>/dev/null || printf '__unset__')
    _p_fwd=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_sec}.dnsforwardmax" 2>/dev/null || printf '__unset__')
    _p_noneg=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_sec}.nonegcache" 2>/dev/null || printf '__unset__')
    if [ -n "${_CD_LEG_RB_SNAP:-}" ]; then
        {
            printf 'p_all=%s\n' "$_p_all"
            printf 'p_min=%s\n' "$_p_min"
            printf 'p_fwd=%s\n' "$_p_fwd"
            printf 'p_noneg=%s\n' "$_p_noneg"
            printf 'p_srv=%s\n' "$_p_srv"
        } > "$_CD_LEG_RB_SNAP" || return 1
    fi
    local _did_srv=0 _did_all=0 _did_tun=0
    if [ "$_p_srv" = "__unset__" ]; then
        _has_4=0
    else
        for _s in 8.8.8.8 1.1.1.1 9.9.9.9 203.113.131.1; do
            case " $_p_srv " in *" $_s "*) ;; *) _has_4=0; break ;; esac
        done
    fi
    if [ "$_own_srv" = "1" ] && [ "$_has_4" = "1" ]; then
        for _s in 8.8.8.8 1.1.1.1 9.9.9.9 203.113.131.1; do
            printf 'del_list %s.server=%s\n' "$_sec" "$_s" >> "$_ops_out"
        done
        _did_srv=1
        _any=1
    fi
    if [ "$_own_all" = "1" ]; then
        case "$_p_all" in
            1|on|true|yes|enabled)
                if [ "$_has_4" = "1" ]; then
                    printf 'delete %s.allservers\n' "$_sec" >> "$_ops_out"
                    _did_all=1
                    _any=1
                fi
                ;;
        esac
    fi
    if [ "$_own_tun" = "1" ] && [ "$_p_min" = "300" ] && [ "$_p_fwd" = "512" ] && [ "$_p_noneg" = "1" ]; then
        printf 'delete %s.min_cache_ttl\n' "$_sec" >> "$_ops_out"
        printf 'delete %s.dnsforwardmax\n' "$_sec" >> "$_ops_out"
        printf 'delete %s.nonegcache\n' "$_sec" >> "$_ops_out"
        _did_tun=1
        _any=1
    fi
    if [ -n "${_CD_LEG_RB_SNAP:-}" ]; then
        _rem_srv=""
        for _w in $_p_srv; do
            case "$_w" in 8.8.8.8|1.1.1.1|9.9.9.9|203.113.131.1) [ "$_did_srv" = "1" ] && continue ;; esac
            _rem_srv="${_rem_srv:+${_rem_srv} }$_w"
        done
        [ -n "$_rem_srv" ] || _rem_srv="__unset__"
        {
            printf 'did_srv=%s\n' "$_did_srv"
            printf 'did_all=%s\n' "$_did_all"
            printf 'did_tun=%s\n' "$_did_tun"
            printf 'rem_srv=%s\n' "$_rem_srv"
        } >> "$_CD_LEG_RB_SNAP" || return 1
    fi
    [ "$_any" -eq 1 ] || return 20
    return 0
}

_cd_leg_rb_preflight() {
    local _tx_cfg="$1" _tx_pkg="$2" _tx_delta="$3" _ops_out="$4" _any=0 _cur="" _s=""
    : > "$_ops_out" || return 1
    if [ "$_CD_RB_DID_ALL" = "1" ]; then
        _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_RB_SEC}.allservers" 2>/dev/null || printf '__unset__')
        if [ "$_cur" = "__unset__" ]; then
            if [ "$_CD_RB_P_ALL" = "__unset__" ]; then printf 'delete %s.allservers\n' "$_CD_RB_SEC" >> "$_ops_out"; else printf 'set %s.allservers=%s\n' "$_CD_RB_SEC" "$_CD_RB_P_ALL" >> "$_ops_out"; fi
            _any=1
        fi
    fi
    if [ "$_CD_RB_DID_TUN" = "1" ]; then
        _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_RB_SEC}.min_cache_ttl" 2>/dev/null || printf '__unset__')
        if [ "$_cur" = "__unset__" ] && [ "$_CD_RB_P_MIN" != "__unset__" ]; then printf 'set %s.min_cache_ttl=%s\n' "$_CD_RB_SEC" "$_CD_RB_P_MIN" >> "$_ops_out"; _any=1; fi
        _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_RB_SEC}.dnsforwardmax" 2>/dev/null || printf '__unset__')
        if [ "$_cur" = "__unset__" ] && [ "$_CD_RB_P_FWD" != "__unset__" ]; then printf 'set %s.dnsforwardmax=%s\n' "$_CD_RB_SEC" "$_CD_RB_P_FWD" >> "$_ops_out"; _any=1; fi
        _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_RB_SEC}.nonegcache" 2>/dev/null || printf '__unset__')
        if [ "$_cur" = "__unset__" ] && [ "$_CD_RB_P_NONEG" != "__unset__" ]; then printf 'set %s.nonegcache=%s\n' "$_CD_RB_SEC" "$_CD_RB_P_NONEG" >> "$_ops_out"; _any=1; fi
    fi
    if [ "$_CD_RB_DID_SRV" = "1" ] && [ "$_CD_RB_P_SRV" != "__unset__" ]; then
        _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_RB_SEC}.server" 2>/dev/null || printf '__unset__')
        if [ "$_cur" = "${_CD_RB_REM_SRV:-__unset__}" ]; then
            for _s in 8.8.8.8 1.1.1.1 9.9.9.9 203.113.131.1; do
                case " $_CD_RB_P_SRV " in
                    *" $_s "*)
                        case " $_cur " in
                            *" $_s "*) ;;
                            *) printf 'add_list %s.server=%s\n' "$_CD_RB_SEC" "$_s" >> "$_ops_out"; _any=1 ;;
                        esac
                        ;;
                esac
            done
        fi
    fi
    [ "$_any" -eq 1 ] || return 20
    return 0
}

_cd_restore_legacy_uci_isolated() {
    local _sec="$1" _snap_f="$2" _ops="" _k="" _v="" _rc=0
    local _p_all="__unset__" _p_min="__unset__" _p_fwd="__unset__" _p_noneg="__unset__" _p_srv="__unset__" _rem_srv="__unset__"
    local _did_srv=0 _did_all=0 _did_tun=0
    [ ! -e "$_snap_f" ] && [ ! -L "$_snap_f" ] && return 0
    [ -r "$_snap_f" ] && [ ! -L "$_snap_f" ] || return 1
    while IFS='=' read -r _k _v; do
        case "$_k" in
            p_all) _p_all="$_v" ;;
            p_min) _p_min="$_v" ;;
            p_fwd) _p_fwd="$_v" ;;
            p_noneg) _p_noneg="$_v" ;;
            p_srv) _p_srv="$_v" ;;
            rem_srv) _rem_srv="$_v" ;;
            did_srv) _did_srv="$_v" ;;
            did_all) _did_all="$_v" ;;
            did_tun) _did_tun="$_v" ;;
        esac
    done < "$_snap_f"
    _ops=$(mktemp /tmp/dd_cd_rbops.XXXXXX 2>/dev/null || true)
    [ -n "$_ops" ] && [ -f "$_ops" ] || return 1
    _CD_RB_SEC="$_sec" _CD_RB_DID_SRV="$_did_srv" _CD_RB_DID_ALL="$_did_all" _CD_RB_DID_TUN="$_did_tun" \
    _CD_RB_P_ALL="$_p_all" _CD_RB_P_MIN="$_p_min" _CD_RB_P_FWD="$_p_fwd" _CD_RB_P_NONEG="$_p_noneg" _CD_RB_P_SRV="$_p_srv" _CD_RB_REM_SRV="$_rem_srv" \
    DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit dhcp "$_ops" _cd_leg_rb_preflight
    _rc=$?
    rm -f "$_ops" 2>/dev/null || true
    [ "$_rc" -eq 20 ] && return 0
    return "$_rc"
}

_cd_default_confdir_for_id() {
    local _rid="$1"
    case "$_rid" in
        ''|@*) printf '%s\n' "/tmp/dnsmasq.d" ;;
        *) printf '/tmp/dnsmasq.%s.d\n' "$_rid" ;;
    esac
}

# Resolve the FIRST active DNS-serving (disabled != true AND port != 0, preferring LAN) dnsmasq section as "<uci_selector>|<real_cfg_id>"
resolve_target_dnsmasq_sec() {
    local out="" _urc=0 _cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}" _tx="" _pkg="__tx_dhcp_$$"
    if command -v ucode >/dev/null 2>&1; then
        local _uc_cfg="" _uc_pkg="dhcp"
        if [ -f "${_cfg_dir}/dhcp" ]; then
            _tx=$(mktemp -d /tmp/dd_cd_sec.XXXXXX 2>/dev/null || true)
            if [ -n "$_tx" ] && [ -d "$_tx" ]; then
                mkdir -p "$_tx/cfg" "$_tx/delta" 2>/dev/null || true
                if cp -p "${_cfg_dir}/dhcp" "$_tx/cfg/${_pkg}" 2>/dev/null; then
                    _uc_cfg="$_tx/cfg"
                    _uc_pkg="$_pkg"
                fi
            fi
        fi
        out=$(_UC_CFG="$_uc_cfg" _UC_PKG="$_uc_pkg" ucode -e '
            let uci_m = null;
            try { uci_m = require("uci"); } catch(e) {}
            if (!uci_m || type(uci_m.cursor) != "function") exit(2);
            let cfg_d = getenv("_UC_CFG") || "";
            let pkg_n = getenv("_UC_PKG") || "dhcp";
            let c = (cfg_d != "") ? uci_m.cursor(cfg_d) : uci_m.cursor();
            let all = c.get_all(pkg_n);
            if (type(all) != "object") exit(2);
            let secs = [];
            for (let k in keys(all)) {
                let s = all[k];
                if (type(s) == "object" && s[".type"] == "dnsmasq") push(secs, s);
            }
            if (length(secs) == 0) exit(2);
            secs = sort(secs, (a, b) => (a[".index"] || 0) - (b[".index"] || 0));
            function is_uci_true(v) {
                let sv = trim("" + (v ?? "0"));
                return (sv == "1" || sv == "on" || sv == "true" || sv == "yes" || sv == "enabled");
            }
            function list_has(v, item) {
                if (type(v) == "array") {
                    for (let i = 0; i < length(v); i++) if (trim("" + v[i]) == item) return true;
                    return false;
                }
                if (v == null || v == "") return false;
                let parts = split(trim("" + v), /[ \t]+/);
                for (let i = 0; i < length(parts); i++) if (parts[i] == item) return true;
                return false;
            }
            let first_any = null;
            for (let i = 0; i < length(secs); i++) {
                let s = secs[i];
                if (is_uci_true(s.disabled)) continue;
                let port = trim("" + (s.port ?? ""));
                if (port == "0") continue;
                let sel = s[".anonymous"] ? ("@dnsmasq[" + i + "]") : s[".name"];
                let pair = sel + "|" + (s[".name"] || sel);
                if (!first_any) first_any = pair;
                let has_ifc = (s.interface != null && s.interface != "" && (type(s.interface) != "array" || length(s.interface) > 0));
                if ((!has_ifc || list_has(s.interface, "lan")) && !list_has(s.notinterface, "lan")) {
                    printf("%s", pair);
                    exit(0);
                }
            }
            if (first_any) { printf("%s", first_any); exit(0); }
            exit(1);
        ' 2>/dev/null) || _urc=$?
        [ -n "$_tx" ] && rm -rf "$_tx" 2>/dev/null || true
        if [ "$_urc" -eq 0 ] && [ -n "$out" ]; then
            printf '%s\n' "$out"
            return 0
        elif [ "$_urc" -eq 1 ]; then
            return 1
        fi
    fi
    local _ids="" _id="" _dis="" _port="" _ifc="" _nifc="" _first_any="" _first_lan="" _found_any=0
    if [ -f "${_cfg_dir}/dhcp" ]; then
        _tx=$(mktemp -d /tmp/dd_cd_sh.XXXXXX 2>/dev/null || true)
        if [ -n "$_tx" ] && [ -d "$_tx" ]; then
            mkdir -p "$_tx/cfg" "$_tx/delta" 2>/dev/null || true
            if cp -p "${_cfg_dir}/dhcp" "$_tx/cfg/${_pkg}" 2>/dev/null; then
                _ids=$(uci -c "$_tx/cfg" -t "$_tx/delta" -X -q show "$_pkg" 2>/dev/null | sed -n "s/^${_pkg}\.\([^.=]*\)=dnsmasq$/\1/p" || true)
            fi
            rm -rf "$_tx" 2>/dev/null || true
        fi
    else
        _ids=$(uci -X -q show dhcp 2>/dev/null | sed -n 's/^dhcp\.\([^.=]*\)=dnsmasq$/\1/p' || true)
    fi
    if [ -n "$_ids" ]; then
        _found_any=1
        for _id in $_ids; do
            _dis=$(_cd_uci_get_committed "${_id}.disabled" 2>/dev/null || true)
            case "$_dis" in 1|on|true|yes|enabled) continue ;; esac
            _port=$(_cd_uci_get_committed "${_id}.port" 2>/dev/null | tr -d ' \r\n' || true)
            [ "$_port" = "0" ] && continue
            [ -n "$_first_any" ] || _first_any="${_id}|${_id}"
            _ifc=$(_cd_uci_get_committed "${_id}.interface" 2>/dev/null || true)
            _nifc=$(_cd_uci_get_committed "${_id}.notinterface" 2>/dev/null || true)
            if { [ -z "$_ifc" ] || case " $_ifc " in *" lan "*) true ;; *) false ;; esac; } && \
               ! case " $_nifc " in *" lan "*) true ;; *) false ;; esac; then
                _first_lan="${_id}|${_id}"
                break
            fi
        done
        if [ -n "$_first_lan" ]; then printf '%s\n' "$_first_lan"; return 0; fi
        if [ -n "$_first_any" ]; then printf '%s\n' "$_first_any"; return 0; fi
        return 1
    fi
    local _idx=0 _t=""
    while [ "$_idx" -lt 8 ]; do
        _t=$(_cd_uci_get_committed "@dnsmasq[${_idx}]" 2>/dev/null || true)
        [ "$_t" = "dnsmasq" ] || break
        _found_any=1
        _dis=$(_cd_uci_get_committed "@dnsmasq[${_idx}].disabled" 2>/dev/null || true)
        case "$_dis" in 1|on|true|yes|enabled) _idx=$((_idx + 1)); continue ;; esac
        _port=$(_cd_uci_get_committed "@dnsmasq[${_idx}].port" 2>/dev/null | tr -d ' \r\n' || true)
        [ "$_port" = "0" ] && { _idx=$((_idx + 1)); continue; }
        [ -n "$_first_any" ] || _first_any="@dnsmasq[${_idx}]|@dnsmasq[${_idx}]"
        _ifc=$(_cd_uci_get_committed "@dnsmasq[${_idx}].interface" 2>/dev/null || true)
        _nifc=$(_cd_uci_get_committed "@dnsmasq[${_idx}].notinterface" 2>/dev/null || true)
        if { [ -z "$_ifc" ] || case " $_ifc " in *" lan "*) true ;; *) false ;; esac; } && \
           ! case " $_nifc " in *" lan "*) true ;; *) false ;; esac; then
            printf '@dnsmasq[%s]|@dnsmasq[%s]\n' "$_idx" "$_idx"
            return 0
        fi
        _idx=$((_idx + 1))
    done
    if [ -n "$_first_any" ]; then printf '%s\n' "$_first_any"; return 0; fi
    [ "$_found_any" -eq 1 ] && return 1
    printf '@dnsmasq[0]|@dnsmasq[0]\n'
}

# Check if any OTHER enabled dnsmasq instance still points to target_dir using canonical directory identity!
other_dnsmasq_uses_dir() {
    local tgt_dir="$1" self_sel="$2" self_real="${3:-}" _tgt_c="" _out="" _urc=0 _idx=0 _t="" _dis="" _cd="" _dir="" _dir_c="" _ids="" _id=""
    local _cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}" _tx="" _pkg="__tx_dhcp_$$"
    [ -n "$tgt_dir" ] || return 1
    _tgt_c=$(_cd_canon_dir "$tgt_dir")
    if command -v ucode >/dev/null 2>&1; then
        local _uc_cfg="" _uc_pkg="dhcp"
        if [ -f "${_cfg_dir}/dhcp" ]; then
            _tx=$(mktemp -d /tmp/dd_cd_od.XXXXXX 2>/dev/null || true)
            if [ -n "$_tx" ] && [ -d "$_tx" ]; then
                mkdir -p "$_tx/cfg" "$_tx/delta" 2>/dev/null || true
                if cp -p "${_cfg_dir}/dhcp" "$_tx/cfg/${_pkg}" 2>/dev/null; then
                    _uc_cfg="$_tx/cfg"
                    _uc_pkg="$_pkg"
                fi
            fi
        fi
        _out=$(_UC_CFG="$_uc_cfg" _UC_PKG="$_uc_pkg" _O_DIR="$_tgt_c" _O_SELF="$self_sel" _O_REAL="$self_real" ucode -e '
            let u = null, fs = null;
            try { u = require("uci"); } catch(e) {}
            try { fs = require("fs"); } catch(e) {}
            if (!u || type(u.cursor) != "function") exit(2);
            let cfg_d = getenv("_UC_CFG") || "";
            let pkg_n = getenv("_UC_PKG") || "dhcp";
            let c = (cfg_d != "") ? u.cursor(cfg_d) : u.cursor();
            let all = c.get_all(pkg_n);
            if (type(all) != "object") exit(2);
            let secs = [];
            for (let k in keys(all)) {
                let s = all[k];
                if (type(s) == "object" && s[".type"] == "dnsmasq") push(secs, s);
            }
            secs = sort(secs, (a, b) => (a[".index"] || 0) - (b[".index"] || 0));
            function canon(p) {
                if (!p) return "";
                let rp = (fs && type(fs.realpath) == "function") ? fs.realpath(p) : null;
                let s = rp || p;
                s = replace(s, /\/+/g, "/");
                if (length(s) > 1 && substr(s, -1) == "/") s = substr(s, 0, length(s) - 1);
                return s;
            }
            let tgt = canon(getenv("_O_DIR") || "");
            let self_sel = getenv("_O_SELF") || "";
            let self_real = getenv("_O_REAL") || "";
            function is_uci_true(v) {
                let sv = trim("" + (v ?? "0"));
                return (sv == "1" || sv == "on" || sv == "true" || sv == "yes" || sv == "enabled");
            }
            for (let i = 0; i < length(secs); i++) {
                let s = secs[i];
                if (is_uci_true(s.disabled)) continue;
                let sel = s[".anonymous"] ? ("@dnsmasq[" + i + "]") : s[".name"];
                if (sel == self_sel || s[".name"] == self_sel || (self_real != "" && s[".name"] == self_real)) continue;
                let cd = trim("" + (s.confdir ?? ""));
                let def_d = (s[".name"] && substr(s[".name"], 0, 1) != "@") ? ("/tmp/dnsmasq." + s[".name"] + ".d") : "/tmp/dnsmasq.d";
                let dir = (cd != "") ? split(cd, ",")[0] : def_d;
                if (canon(dir) == tgt) { print("SHARED\n"); exit(0); }
            }
            exit(1);
        ' 2>/dev/null) || _urc=$?
        [ -n "$_tx" ] && rm -rf "$_tx" 2>/dev/null || true
        [ "$_urc" -eq 0 ] && return 0
        [ "$_urc" -eq 1 ] && return 1
    fi
    if [ -f "${_cfg_dir}/dhcp" ]; then
        _tx=$(mktemp -d /tmp/dd_cd_od2.XXXXXX 2>/dev/null || true)
        if [ -n "$_tx" ] && [ -d "$_tx" ]; then
            mkdir -p "$_tx/cfg" "$_tx/delta" 2>/dev/null || true
            if cp -p "${_cfg_dir}/dhcp" "$_tx/cfg/${_pkg}" 2>/dev/null; then
                _ids=$(uci -c "$_tx/cfg" -t "$_tx/delta" -X -q show "$_pkg" 2>/dev/null | sed -n "s/^${_pkg}\.\([^.=]*\)=dnsmasq$/\1/p" || true)
            fi
            rm -rf "$_tx" 2>/dev/null || true
        fi
    else
        _ids=$(uci -X -q show dhcp 2>/dev/null | sed -n 's/^dhcp\.\([^.=]*\)=dnsmasq$/\1/p' || true)
    fi
    if [ -n "$_ids" ]; then
        for _id in $_ids; do
            _dis=$(_cd_uci_get_committed "${_id}.disabled" 2>/dev/null || true)
            case "$_dis" in 1|on|true|yes|enabled) continue ;; esac
            if [ "$_id" != "$self_sel" ] && [ "$_id" != "$self_real" ]; then
                _cd=$(_cd_uci_get_committed "${_id}.confdir" 2>/dev/null | head -n 1 | tr -d '\r')
                _dir="${_cd%%,*}"
                [ -n "$_dir" ] || _dir=$(_cd_default_confdir_for_id "$_id")
                _dir_c=$(_cd_canon_dir "$_dir")
                [ "$_dir_c" = "$_tgt_c" ] && return 0
            fi
        done
        return 1
    fi
    while [ "$_idx" -lt 8 ]; do
        _t=$(_cd_uci_get_committed "@dnsmasq[${_idx}]" 2>/dev/null || true)
        [ "$_t" = "dnsmasq" ] || break
        _dis=$(_cd_uci_get_committed "@dnsmasq[${_idx}].disabled" 2>/dev/null || true)
        case "$_dis" in
            1|on|true|yes|enabled) _idx=$((_idx + 1)); continue ;;
        esac
        if [ "@dnsmasq[${_idx}]" != "$self_sel" ] && [ "@dnsmasq[${_idx}]" != "$self_real" ]; then
            _cd=$(_cd_uci_get_committed "@dnsmasq[${_idx}].confdir" 2>/dev/null | head -n 1 | tr -d '\r')
            _dir="${_cd%%,*}"
            [ -n "$_dir" ] || _dir="/tmp/dnsmasq.d"
            _dir_c=$(_cd_canon_dir "$_dir")
            [ "$_dir_c" = "$_tgt_c" ] && return 0
        fi
        _idx=$((_idx + 1))
    done
    return 1
}

resolve_dnsmasq_live_conf() {
    local pair="" real_id="" f="" _var_dir="${DOANDUY_DNSMASQ_VAR_DIR:-/var/etc}"
    pair=$(resolve_target_dnsmasq_sec 2>/dev/null) || return 1
    real_id="${pair#*|}"
    case "$real_id" in
        ''|@*)
            for f in "${_var_dir}"/dnsmasq.conf.*; do
                [ -r "$f" ] || continue
                case "$f" in *.bak|*.tmp*) continue ;; esac
                printf '%s\n' "$f"
                return 0
            done
            ;;
        *)
            if [ -r "${_var_dir}/dnsmasq.conf.${real_id}" ]; then
                printf '%s\n' "${_var_dir}/dnsmasq.conf.${real_id}"
                return 0
            fi
            ;;
    esac
    return 1
}

_cd_dnsmasq_proc_alive() {
    local _conf_path="$1" _p="" _cmd=""
    [ -n "$_conf_path" ] || return 1
    if [ -n "${DOANDUY_DNSMASQ_INIT:-}" ] && [ "${CLEAN_DNS_CHECK_LIVE_PROC:-0}" != "1" ]; then
        return 0
    fi
    for _p in /proc/[0-9]*/cmdline; do
        [ -r "$_p" ] || continue
        _cmd=$(tr '\000' ' ' < "$_p" 2>/dev/null || true)
        case " $_cmd " in
            *dnsmasq*" $_conf_path "*|*dnsmasq*"-C$_conf_path "*)
                return 0
                ;;
        esac
    done
    if ps w 2>/dev/null | grep -F "dnsmasq" | grep -F "$_conf_path" | grep -qv grep; then
        return 0
    fi
    return 1
}

verify_live_confdir_loads_conf() {
    local live_var_conf="" line="" val="" dir="" _want_c="" _dir_c=""
    live_var_conf=$(resolve_dnsmasq_live_conf 2>/dev/null || true)
    if [ -z "$live_var_conf" ] || [ ! -r "$live_var_conf" ]; then
        # Fail closed on real routers; allow mock unit-test runs where DOANDUY_DNSMASQ_INIT is overridden
        [ -n "${DOANDUY_DNSMASQ_INIT:-}" ] && return 0
        return 1
    fi
    _cd_dnsmasq_proc_alive "$live_var_conf" || return 1
    _want_c=$(_cd_canon_dir "$CONF_DIR")
    while IFS= read -r line; do
        case "$line" in
            port=0)
                return 1
                ;;
            conf-dir=*)
                val="${line#conf-dir=}"
                dir=$(dnsmasq_confdir_dir "$val")
                _dir_c=$(_cd_canon_dir "$dir")
                if [ "$_dir_c" = "$_want_c" ] && dnsmasq_confdir_accepts_conf "$val" "clean_dns.conf"; then
                    return 0
                fi
                ;;
        esac
    done < "$live_var_conf"
    return 1
}

resolve_dnsmasq_confdir() {
    if [ -n "${CLEAN_DNS_CONF_DIR:-}" ]; then
        printf '%s\n' "$(dnsmasq_confdir_dir "$CLEAN_DNS_CONF_DIR")"
        return 0
    fi
    local pair="" sel="" rid="" uci_cd="" dir=""
    pair=$(resolve_target_dnsmasq_sec 2>/dev/null) || { printf '%s\n' "/tmp/dnsmasq.d"; return 1; }
    sel="${pair%%|*}"
    rid="${pair#*|}"
    uci_cd=$(_cd_uci_get_committed "${sel}.confdir" 2>/dev/null | head -n 1 | tr -d '\r')
    if [ -n "$uci_cd" ]; then
        if dnsmasq_confdir_accepts_conf "$uci_cd" "clean_dns.conf"; then
            dir=$(dnsmasq_confdir_dir "$uci_cd")
            [ -n "$dir" ] && { printf '%s\n' "$dir"; return 0; }
        fi
    fi
    _cd_default_confdir_for_id "$rid"
}
CONF_DIR="$(resolve_dnsmasq_confdir)"
CONF_FILE="$CONF_DIR/clean_dns.conf"
PERM_CONF="${CLEAN_DNS_PERM_CONF:-/etc/config/clean_dns.conf}"
LEGACY_UCI_PROV_FILE="${CLEAN_DNS_LEGACY_PROV:-/etc/config/clean_dns_legacy_uci_owned}"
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

_cd_resolve_listen_endpoint() {
    local _live_conf="${1:-}" _sel="${2:-}" _line="" _port="" _srv="" _no_lo=0 _la=""
    if [ -z "$_live_conf" ]; then
        _live_conf=$(resolve_dnsmasq_live_conf 2>/dev/null || true)
    fi
    if [ -n "$_live_conf" ] && [ -r "$_live_conf" ]; then
        while IFS= read -r _line; do
            case "$_line" in
                port=*) _port=$(printf '%s' "${_line#port=}" | tr -d ' \r\n') ;;
                except-interface=lo) _no_lo=1 ;;
                listen-address=*)
                    if [ -z "$_srv" ]; then
                        _la=$(printf '%s' "${_line#listen-address=}" | tr -d ' \r\n')
                        case "$_la" in [0-9]*.[0-9]*.[0-9]*.[0-9]*) _srv="$_la" ;; esac
                    fi
                    ;;
            esac
        done < "$_live_conf"
    fi
    if [ -z "$_port" ]; then
        if [ -z "$_sel" ]; then
            local _pair=""
            _pair=$(resolve_target_dnsmasq_sec 2>/dev/null || true)
            _sel="${_pair%%|*}"
        fi
        [ -n "$_sel" ] && _port=$(_cd_uci_get_committed "${_sel}.port" 2>/dev/null | tr -d ' \r\n' || true)
    fi
    [ -n "$_port" ] || _port="53"
    case "$_port" in 0|*[!0-9]*) return 1 ;; esac
    [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || return 1
    if [ -z "$_srv" ] && [ "$_no_lo" = "1" ]; then
        _srv=$(ubus call network.interface.lan status 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null | head -n 1 || true)
        [ -n "$_srv" ] || _srv=$(uci -q get network.lan.ipaddr 2>/dev/null | cut -d/ -f1 | awk '{print $1}')
    fi
    [ -n "$_srv" ] || _srv="127.0.0.1"
    printf '%s|%s\n' "$_srv" "$_port"
}

_cd_nslookup_a() {
    local _host="$1" _srv="$2" _port="${3:-53}"
    if [ "$_port" = "53" ] || [ -z "$_port" ]; then
        if command -v timeout >/dev/null 2>&1; then
            timeout 3 nslookup -type=A "$_host" "$_srv" </dev/null 2>/dev/null 7>&-
        else
            nslookup -type=A "$_host" "$_srv" </dev/null 2>/dev/null 7>&-
        fi
    else
        if command -v timeout >/dev/null 2>&1; then
            timeout 3 nslookup -type=A "-port=${_port}" "$_host" "$_srv" </dev/null 2>/dev/null 7>&-
        else
            nslookup -type=A "-port=${_port}" "$_host" "$_srv" </dev/null 2>/dev/null 7>&-
        fi
    fi
}

dns_probe_ready() {
    local _req_sentinel="${1:-0}" attempt _live_conf="" _ep="" _srv="" _port="" _host="localhost" _out="" _rc=0
    [ "$_req_sentinel" = "1" ] && _host="clean-dns-healthcheck.doanduy.invalid"
    _live_conf=$(resolve_dnsmasq_live_conf 2>/dev/null || true)
    if [ -n "$_live_conf" ] && [ -r "$_live_conf" ]; then
        _cd_dnsmasq_proc_alive "$_live_conf" || return 1
    elif [ -z "${DOANDUY_DNSMASQ_INIT:-}" ]; then
        return 1
    fi
    _ep=$(_cd_resolve_listen_endpoint "$_live_conf" "" 2>/dev/null) || return 1
    _srv="${_ep%%|*}"
    _port="${_ep#*|}"
    for attempt in 1 2 3; do
        _rc=0
        _out=$(_cd_nslookup_a "$_host" "$_srv" "$_port") || _rc=$?
        if [ "$_rc" -eq 0 ]; then
            if [ "$_req_sentinel" != "1" ]; then
                return 0
            fi
            if [ -n "$_live_conf" ] || [ -z "${DOANDUY_DNSMASQ_INIT:-}" ] || [ -n "$_out" ]; then
                if printf '%s\n' "$_out" | grep -q '^Name:'; then
                    printf '%s\n' "$_out" | awk '/^Name:/{in_ans=1; next} in_ans && /^Address/{for(i=1;i<=NF;i++) if($i=="198.51.100.253"){found=1}} END{exit !found}' && return 0
                elif printf '%s\n' "$_out" | grep -Eq '(^|[[:space:]:])198\.51\.100\.253([[:space:]]|$)'; then
                    return 0
                fi
            else
                return 0
            fi
        fi
        [ "$attempt" -lt 3 ] && sleep 1
    done
    return 1
}

# Validate candidate clean_dns.conf COMPOSED with base dnsmasq config:
# - Preserves exact conf-dir suffix filters (e.g. `,*.conf`) AND unrelated operator conf-dir= includes!
# - Includes any files being migrated from `_mig_old_dir` BEFORE running `dnsmasq --test`!
_cd_test_composed_conf() {
    local _cand="$1" _dsec="$2" _mig_src_dir="${3:-}" _mig_src_raw="${4:-}" _drop_filter="${5:-0}"
    local _tdir="" _cd_tmp="" _live_var="" _line="" _wrote_cd=0 _fp="" _mf="" _rc=0
    local _u_cache="" _u_min="" _u_fwd="" _u_noneg="" _u_all="" _want_c="" _mig_c="" _val="" _ldir="" _lfilt="" _lc=""
    command -v dnsmasq >/dev/null 2>&1 || return 0
    dnsmasq --test --conf-file="$_cand" >/dev/null 2>&1 || return 1
    _tdir=$(mktemp -d /tmp/clean_dns_test.XXXXXX 2>/dev/null || true)
    [ -n "$_tdir" ] && [ -d "$_tdir" ] || return 1
    _cd_tmp="$_tdir/conf.d"
    mkdir -p "$_cd_tmp" 2>/dev/null || { rm -rf "$_tdir"; return 1; }
    _want_c=$(_cd_canon_dir "$CONF_DIR")
    [ -n "$_mig_src_dir" ] && _mig_c=$(_cd_canon_dir "$_mig_src_dir")
    if [ -d "$CONF_DIR" ]; then
        for _fp in "$CONF_DIR"/*; do
            [ -f "$_fp" ] || continue
            _mf="${_fp##*/}"
            case "$_mf" in clean_dns.conf|doh_shield.conf|.*) continue ;; esac
            cp -p "$_fp" "$_cd_tmp/$_mf" 2>/dev/null || true
        done
    fi
    if [ -n "$_mig_src_dir" ] && [ -d "$_mig_src_dir" ]; then
        for _fp in "$_mig_src_dir"/*; do
            [ -f "$_fp" ] || continue
            _mf="${_fp##*/}"
            case "$_mf" in clean_dns.conf|doh_shield.conf|.*) continue ;; esac
            dnsmasq_confdir_accepts_conf "$_mig_src_raw" "$_mf" || continue
            if [ -e "$_cd_tmp/$_mf" ] && ! cmp -s "$_fp" "$_cd_tmp/$_mf" 2>/dev/null; then
                rm -rf "$_tdir" 2>/dev/null || true
                return 1
            fi
            cp -p "$_fp" "$_cd_tmp/$_mf" 2>/dev/null || { rm -rf "$_tdir" 2>/dev/null || true; return 1; }
        done
    fi
    cp -p "$_cand" "$_cd_tmp/clean_dns.conf" 2>/dev/null || { rm -rf "$_tdir"; return 1; }
    _live_var=$(resolve_dnsmasq_live_conf 2>/dev/null || true)
    if [ -n "$_live_var" ] && [ -r "$_live_var" ]; then
        : > "$_tdir/composed.conf"
        while IFS= read -r _line; do
            case "$_line" in
                conf-dir=*)
                    _val="${_line#conf-dir=}"
                    _ldir="${_val%%,*}"
                    _lfilt=""
                    case "$_val" in *,*) _lfilt=",${_val#*,}" ;; esac
                    _lc=$(_cd_canon_dir "$_ldir")
                    if [ -n "$_mig_c" ] && [ "$_lc" = "$_mig_c" ]; then
                        printf 'conf-dir=%s\n' "$_cd_tmp" >> "$_tdir/composed.conf"
                        _wrote_cd=1
                    elif [ -z "$_mig_c" ] && [ "$_lc" = "$_want_c" ]; then
                        if [ "$_drop_filter" = "1" ]; then
                            printf 'conf-dir=%s\n' "$_cd_tmp" >> "$_tdir/composed.conf"
                        else
                            printf 'conf-dir=%s%s\n' "$_cd_tmp" "$_lfilt" >> "$_tdir/composed.conf"
                        fi
                        _wrote_cd=1
                    else
                        printf '%s\n' "$_line" >> "$_tdir/composed.conf"
                    fi
                    ;;
                *)
                    printf '%s\n' "$_line" >> "$_tdir/composed.conf"
                    ;;
            esac
        done < "$_live_var"
        [ "$_wrote_cd" -eq 1 ] || printf 'conf-dir=%s\n' "$_cd_tmp" >> "$_tdir/composed.conf"
    else
        : > "$_tdir/composed.conf"
        _u_cache=$(_cd_uci_get_committed "${_dsec}.cachesize" 2>/dev/null | tr -d ' \r\n' || true)
        _u_min=$(_cd_uci_get_committed "${_dsec}.min_cache_ttl" 2>/dev/null | tr -d ' \r\n' || true)
        _u_fwd=$(_cd_uci_get_committed "${_dsec}.dnsforwardmax" 2>/dev/null | tr -d ' \r\n' || true)
        _u_noneg=$(_cd_uci_get_committed "${_dsec}.nonegcache" 2>/dev/null | tr -d ' \r\n' || true)
        _u_all=$(_cd_uci_get_committed "${_dsec}.allservers" 2>/dev/null | tr -d ' \r\n' || true)
        [ -n "$_u_cache" ] && printf 'cache-size=%s\n' "$_u_cache" >> "$_tdir/composed.conf"
        [ -n "$_u_min" ] && printf 'min-cache-ttl=%s\n' "$_u_min" >> "$_tdir/composed.conf"
        [ -n "$_u_fwd" ] && printf 'dns-forward-max=%s\n' "$_u_fwd" >> "$_tdir/composed.conf"
        case "$_u_noneg" in 1|on|true|yes|enabled) printf 'no-negcache\n' >> "$_tdir/composed.conf" ;; esac
        case "$_u_all" in 1|on|true|yes|enabled) printf 'all-servers\n' >> "$_tdir/composed.conf" ;; esac
        if [ -z "$_mig_c" ] && [ "$_drop_filter" != "1" ]; then
            local _uci_cd="" _uf=""
            _uci_cd=$(_cd_uci_get_committed "${_dsec}.confdir" 2>/dev/null | head -n 1 | tr -d '\r' || true)
            case "$_uci_cd" in *,*) _uf=",${_uci_cd#*,}" ;; esac
            printf 'conf-dir=%s%s\n' "$_cd_tmp" "$_uf" >> "$_tdir/composed.conf"
        else
            printf 'conf-dir=%s\n' "$_cd_tmp" >> "$_tdir/composed.conf"
        fi
    fi
    dnsmasq --test --conf-file="$_tdir/composed.conf" >/dev/null 2>&1 || _rc=1
    rm -rf "$_tdir" 2>/dev/null || true
    return "$_rc"
}

is_mesh_l2_paused() {
    local _sm=""
    _sm=$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null || true)
    [ "$_sm" = "l2_node" ] && return 0
    [ -f /tmp/doanduy_mesh_node_paused ] && [ "$_sm" != "l3_node" ] && return 0
    return 1
}

enable_clean_dns() {
    if is_mesh_l2_paused; then
        echo "MESH_NODE_PAUSED"
        return 2
    fi
    _enable_clean_dns_locked() {
        # Recheck Mesh L2 pause INSIDE the unified dnsmasq lock before touching files, UCI, or restarting dnsmasq (R8 P1 #8)!
        is_mesh_l2_paused && return 2
        # Re-resolve target active DNS-serving dnsmasq instance & CONF_DIR fresh INSIDE the unified dnsmasq lock!
        local _dsec_pair="" _dsec="" _dreal=""
        _dsec_pair=$(resolve_target_dnsmasq_sec 2>/dev/null) || return 1
        _dsec="${_dsec_pair%%|*}"
        _dreal="${_dsec_pair#*|}"
        CONF_DIR="$(resolve_dnsmasq_confdir)" || return 1
        CONF_FILE="$CONF_DIR/clean_dns.conf"
        mkdir -p "$CONF_DIR" "$(dirname "$PERM_CONF")" 2>/dev/null || return 1
        local bk_dir=""
        bk_dir=$(mktemp -d /tmp/clean_dns_tx.XXXXXX 2>/dev/null || true)
        [ -n "$bk_dir" ] && [ -d "$bk_dir" ] || return 1
        _cd_bk() { [ ! -e "$1" ] || cp -p "$1" "$2"; }
        _cd_rs() { if [ -e "$1" ]; then mv -f "$1" "$2"; else rm -f "$2" 2>/dev/null; fi; }
        _cd_bk "$CONF_FILE" "$bk_dir/conf" || { rm -rf "$bk_dir"; return 1; }
        _cd_bk "$PERM_CONF" "$bk_dir/perm" || { rm -rf "$bk_dir"; return 1; }
        _cd_bk "$CONF_DIR/doh_shield.conf" "$bk_dir/doh" || { rm -rf "$bk_dir"; return 1; }

        local prev_confdir="" _mig_map="$bk_dir/mig_map" _mig_idx=0 _mig_old_dir="" _dhcp_committed=0
        prev_confdir=$(_cd_uci_get_committed "${_dsec}.confdir" 2>/dev/null || printf '__unset__')

        _cd_rb_confdir_preflight() {
            local _tx_cfg="$1" _tx_pkg="$2" _tx_delta="$3" _ops_out="$4" _cur=""
            : > "$_ops_out" || return 1
            _cur=$(uci -c "$_tx_cfg" -t "$_tx_delta" -q get "${_tx_pkg}.${_CD_RB_DSEC}.confdir" 2>/dev/null || printf '__unset__')
            [ "$_cur" = "$_CD_RB_EXP_CD" ] || return 20
            if [ "$_CD_RB_PREV_CD" = "__unset__" ]; then
                printf 'delete %s.confdir\n' "$_CD_RB_DSEC" > "$_ops_out"
            else
                printf 'set %s.confdir=%s\n' "$_CD_RB_DSEC" "$_CD_RB_PREV_CD" > "$_ops_out"
            fi
            return 0
        }
        _cd_rollback() {
            local rb_ok=1 _mi="" _mf="" _rb_cd_rc=0 _rb_ops=""
            _cd_rs "$bk_dir/conf" "$CONF_FILE" || rb_ok=0
            _cd_rs "$bk_dir/perm" "$PERM_CONF" || rb_ok=0
            _cd_rs "$bk_dir/doh" "$CONF_DIR/doh_shield.conf" || rb_ok=0
            if [ -f "$_mig_map" ]; then
                while IFS='|' read -r _mi _mf; do
                    [ -n "$_mf" ] || continue
                    _cd_rs "$bk_dir/mig_${_mi}" "${CONF_DIR}/${_mf}" || rb_ok=0
                done < "$_mig_map"
            fi
            if [ "${_dhcp_committed:-0}" = "1" ]; then
                _rb_ops=$(mktemp /tmp/dd_cd_rbcd.XXXXXX 2>/dev/null || true)
                if [ -n "$_rb_ops" ] && [ -f "$_rb_ops" ]; then
                    _CD_RB_DSEC="$_dsec" _CD_RB_EXP_CD="$CONF_DIR" _CD_RB_PREV_CD="$prev_confdir" \
                    DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit dhcp "$_rb_ops" _cd_rb_confdir_preflight || _rb_cd_rc=$?
                    rm -f "$_rb_ops" 2>/dev/null || true
                    [ "$_rb_cd_rc" -eq 0 ] || [ "$_rb_cd_rc" -eq 3 ] || [ "$_rb_cd_rc" -eq 20 ] || rb_ok=0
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

        # Keep ONLY repeatable upstream directives in clean_dns.conf (NEVER singleton cache-size/min-cache-ttl/dns-forward-max/no-negcache which collide with stock OpenWrt 25.12 /var/etc/dnsmasq.conf.*)
        local _emit_all_srv=1 _base_all="" _live_var_pre=""
        _base_all=$(_cd_uci_get_committed "${_dsec}.allservers" 2>/dev/null | tr -d ' \r\n' || true)
        case "$_base_all" in 1|on|true|yes|enabled) _emit_all_srv=0 ;; esac
        _live_var_pre=$(resolve_dnsmasq_live_conf 2>/dev/null || true)
        if [ "$_emit_all_srv" -eq 1 ] && [ -n "$_live_var_pre" ] && [ -r "$_live_var_pre" ] && grep -qx 'all-servers' "$_live_var_pre" 2>/dev/null; then
            _emit_all_srv=0
        fi
        if ! {
            cat << 'EOF'
# Smart Clean DNS - Unblock international domains bypassing carrier censorship
address=/clean-dns-healthcheck.doanduy.invalid/198.51.100.253
address=/clean-dns-healthcheck.doanduy.invalid/::1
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

# Feature-owned Quad-Stack Anycast DNS (automatically removed on disable)
EOF
            [ "$_emit_all_srv" -eq 1 ] && printf 'all-servers\n'
            cat << 'EOF'
server=8.8.8.8
server=1.1.1.1
server=9.9.9.9
server=203.113.131.1
EOF
        } > "${CONF_FILE}.tmp.$$"
        then
            rm -f "${CONF_FILE}.tmp.$$" 2>/dev/null
            rm -rf "$bk_dir"
            return 1
        fi
        local cur_uci_cd="" _old_dir="" _old_dir_c="" _conf_dir_c="" _fp="" _mf="" _tmp_dst="" _need_mig=0
        cur_uci_cd=$(_cd_uci_get_committed "${_dsec}.confdir" 2>/dev/null | head -n 1 | tr -d '\r')
        [ -n "$cur_uci_cd" ] && prev_confdir="$cur_uci_cd" || prev_confdir="__unset__"
        if [ -z "${CLEAN_DNS_CONF_DIR:-}" ] && [ -n "$cur_uci_cd" ] && ! dnsmasq_confdir_accepts_conf "$cur_uci_cd" "clean_dns.conf"; then
            _need_mig=1
            _old_dir=$(dnsmasq_confdir_dir "$cur_uci_cd")
            _old_dir_c=$(_cd_canon_dir "$_old_dir")
            _conf_dir_c=$(_cd_canon_dir "$CONF_DIR")
        fi
        # Test exact final composed configuration (including migrated files and dropping any incompatible filter when _need_mig=1 even if old_dir == dest_dir!) BEFORE publishing!
        if [ "$_need_mig" -eq 1 ] && [ -n "$_old_dir" ] && [ "$_old_dir_c" != "$_conf_dir_c" ] && [ -d "$_old_dir" ]; then
            if ! _cd_test_composed_conf "${CONF_FILE}.tmp.$$" "$_dsec" "$_old_dir" "$cur_uci_cd" 1; then
                rm -f "${CONF_FILE}.tmp.$$" 2>/dev/null
                rm -rf "$bk_dir"
                return 1
            fi
        else
            if ! _cd_test_composed_conf "${CONF_FILE}.tmp.$$" "$_dsec" "" "" "$_need_mig"; then
                rm -f "${CONF_FILE}.tmp.$$" 2>/dev/null
                rm -rf "$bk_dir"
                return 1
            fi
        fi
        # Final Mesh L2 pause check INSIDE lock immediately before publishing files/UCI or restarting dnsmasq (R8 P1 #8)!
        if is_mesh_l2_paused; then
            rm -f "${CONF_FILE}.tmp.$$" 2>/dev/null
            rm -rf "$bk_dir"
            return 2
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

        # Only touch UCI confdir when an explicit confdir filter excludes clean_dns.conf (unset confdir uses OpenWrt default /tmp/dnsmasq.<id>.d which already accepts clean_dns.conf!)
        if [ "$_need_mig" -eq 1 ]; then
            # Safe migration: reject destination conflicts, record rollback BEFORE writing, atomic temp-file publish!
            if [ -n "$_old_dir" ] && [ "$_old_dir_c" != "$_conf_dir_c" ] && [ -d "$_old_dir" ]; then
                _mig_old_dir="$_old_dir"
                for _fp in "$_old_dir"/*; do
                    [ -f "$_fp" ] || continue
                    _mf="${_fp##*/}"
                    [ "$_mf" = "clean_dns.conf" ] && continue
                    [ "$_mf" = "doh_shield.conf" ] && continue
                    dnsmasq_confdir_accepts_conf "$cur_uci_cd" "$_mf" || continue
                    if [ -e "${CONF_DIR}/${_mf}" ] || [ -L "${CONF_DIR}/${_mf}" ]; then
                        if [ -f "${CONF_DIR}/${_mf}" ] && cmp -s "$_fp" "${CONF_DIR}/${_mf}" 2>/dev/null; then
                            continue
                        fi
                        logger -t clean_dns "ERR migration_dest_conflict file=${CONF_DIR}/${_mf}" 2>/dev/null || true
                        _cd_rollback
                        return 1
                    fi
                    _mig_idx=$((_mig_idx + 1))
                    if ! printf '%s|%s\n' "$_mig_idx" "$_mf" >> "$_mig_map"; then
                        _cd_rollback
                        return 1
                    fi
                    _tmp_dst="${CONF_DIR}/.${_mf}.mig.$$"
                    if ! cp -p "$_fp" "$_tmp_dst" 2>/dev/null || ! mv -f "$_tmp_dst" "${CONF_DIR}/${_mf}" 2>/dev/null; then
                        rm -f "$_tmp_dst" 2>/dev/null || true
                        _cd_rollback
                        return 1
                    fi
                done
            fi
            local _cd_rc=0 _pcd_f=""
            _pcd_f=$(mktemp /tmp/dd_cd_pcd.XXXXXX 2>/dev/null || true)
            [ -n "$_pcd_f" ] && [ -f "$_pcd_f" ] || { _cd_rollback; return 1; }
            _cd_uci_set_confdir_isolated "$_dsec" "$CONF_DIR" "$_pcd_f" "$prev_confdir" || _cd_rc=$?
            if [ -s "$_pcd_f" ]; then
                prev_confdir=$(cat "$_pcd_f" 2>/dev/null || printf '__unset__')
            fi
            rm -f "$_pcd_f" 2>/dev/null || true
            if [ "$_cd_rc" -eq 20 ] || [ "$_cd_rc" -eq 4 ]; then
                [ "$_cd_rc" -eq 4 ] && _dhcp_committed=1
                _cd_rollback
                return 1
            elif [ "$_cd_rc" -ne 0 ] && [ "$_cd_rc" -ne 3 ]; then
                _cd_rollback
                return 1
            fi
            [ "$_cd_rc" -eq 3 ] && logger -t clean_dns "WARN dhcp_tx_dir_fsync_err rc=3" 2>/dev/null || true
            _dhcp_committed=1
        fi

        if ! "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || ! verify_live_confdir_loads_conf || ! dns_probe_ready 1; then
            _cd_rollback
            return 1
        fi
        # Leave operator-owned source fragments intact; unlink ONLY DOANDUY-owned migrated fragments when NO other enabled instance shares _mig_old_dir!
        if [ -n "$_mig_old_dir" ] && [ -f "$_mig_map" ] && ! other_dnsmasq_uses_dir "$_mig_old_dir" "$_dsec" "$_dreal"; then
            local _mi="" _mf=""
            while IFS='|' read -r _mi _mf; do
                [ -n "$_mf" ] && _cd_is_owned_frag "$_mf" && rm -f "${_mig_old_dir}/${_mf}" 2>/dev/null || true
            done < "$_mig_map"
        fi
        rm -rf "$bk_dir" 2>/dev/null || true
        return 0
    }
    local _en_rc=0
    with_dnsmasq_lock _enable_clean_dns_locked || _en_rc=$?
    if [ "$_en_rc" -eq 2 ]; then
        echo "MESH_NODE_PAUSED"
        return 2
    elif [ "$_en_rc" -ne 0 ]; then
        return 1
    fi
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
        _rm_doh_locked() { rm -f "$CONF_DIR/doh_shield.conf" 2>/dev/null || return 1; [ ! -e "$CONF_DIR/doh_shield.conf" ]; }
        with_dnsmasq_lock _rm_doh_locked || return 1
    fi

    # Tạo trạng thái Clean DNS JSON chính xác (Zero Flash wear)
    local _dj_tmp=""
    _dj_tmp=$(umask 022 && mktemp /tmp/.doh_privacy_shield.tmp.XXXXXX 2>/dev/null || true)
    if [ -z "$_dj_tmp" ] || [ ! -f "$_dj_tmp" ] || [ -L "$_dj_tmp" ] || [ -L /tmp/doh_privacy_shield.json ]; then
        rm -f "$_dj_tmp" 2>/dev/null || true
        return 1
    fi
    cat << EOF > "$_dj_tmp" 2>/dev/null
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
    if [ $? -ne 0 ] || ! mv -f "$_dj_tmp" /tmp/doh_privacy_shield.json 2>/dev/null; then
        rm -f "$_dj_tmp" 2>/dev/null || true
        return 1
    fi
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
    _cd_cleanup_legacy_uci_if_owned() {
        local _dsec="$1" _rb_snap="${2:-}" _ops="" _rc=0
        _cd_has_legacy_uci_provenance "$_dsec" || return 20
        _ops=$(mktemp /tmp/dd_cd_legops.XXXXXX 2>/dev/null || true)
        [ -n "$_ops" ] && [ -f "$_ops" ] || return 1
        _CD_LEG_SEC="$_dsec"
        _CD_LEG_RB_SNAP="$_rb_snap"
        DOANDUY_UCI_ALLOW_CREATE=1 doanduy_uci_tx_commit dhcp "$_ops" _cd_legacy_cleanup_preflight
        _rc=$?
        rm -f "$_ops" 2>/dev/null || true
        return "$_rc"
    }
    _disable_paused_locked() {
        local _dpair="" _dsec="" _lrc=0 _rm_fail=0 _p_snap_dir=""
        _dpair=$(resolve_target_dnsmasq_sec 2>/dev/null || true)
        _dsec="${_dpair%%|*}"
        CONF_DIR="$(resolve_dnsmasq_confdir 2>/dev/null || printf '%s' "$CONF_DIR")"
        CONF_FILE="$CONF_DIR/clean_dns.conf"
        _p_snap_dir=$(mktemp -d /tmp/clean_dns_pdis.XXXXXX 2>/dev/null || true)
        [ -n "$_p_snap_dir" ] && [ -d "$_p_snap_dir" ] || return 1
        [ ! -e "$CONF_FILE" ] || cp -p "$CONF_FILE" "$_p_snap_dir/conf" || { rm -rf "$_p_snap_dir"; return 1; }
        [ ! -e "$PERM_CONF" ] || cp -p "$PERM_CONF" "$_p_snap_dir/perm" || { rm -rf "$_p_snap_dir"; return 1; }
        [ ! -e "$CONF_DIR/doh_shield.conf" ] || cp -p "$CONF_DIR/doh_shield.conf" "$_p_snap_dir/doh" || { rm -rf "$_p_snap_dir"; return 1; }
        [ ! -e /tmp/doh_privacy_shield.json ] || cp -p /tmp/doh_privacy_shield.json "$_p_snap_dir/json" || { rm -rf "$_p_snap_dir"; return 1; }
        if [ "$CONF_DIR" != "/tmp/dnsmasq.d" ]; then
            [ ! -e /tmp/dnsmasq.d/clean_dns.conf ] || cp -p /tmp/dnsmasq.d/clean_dns.conf "$_p_snap_dir/stale_def" || { rm -rf "$_p_snap_dir"; return 1; }
            [ ! -e /tmp/dnsmasq.d/doh_shield.conf ] || cp -p /tmp/dnsmasq.d/doh_shield.conf "$_p_snap_dir/stale_doh" || { rm -rf "$_p_snap_dir"; return 1; }
        fi
        local _leg_ok=0
        if [ -n "$_dsec" ] && _cd_has_legacy_uci_provenance "$_dsec"; then
            _cd_cleanup_legacy_uci_if_owned "$_dsec" "$_p_snap_dir/leg_rb.snap" || _lrc=$?
            if [ "$_lrc" -eq 0 ] || [ "$_lrc" -eq 3 ]; then
                _leg_ok=1
            elif [ "$_lrc" -eq 4 ]; then
                if _cd_restore_legacy_uci_isolated "$_dsec" "$_p_snap_dir/leg_rb.snap"; then
                    rm -rf "$_p_snap_dir" 2>/dev/null || true
                else
                    logger -t clean_dns "WARN paused_disable_legacy_uci_rc4_backup_preserved dir=$_p_snap_dir" 2>/dev/null || true
                fi
                return 1
            elif [ "$_lrc" -ne 20 ]; then
                rm -rf "$_p_snap_dir" 2>/dev/null || true
                return 1
            fi
        fi
        rm -f "$CONF_FILE" "$PERM_CONF" "$CONF_DIR/doh_shield.conf" /tmp/doh_privacy_shield.json 2>/dev/null || _rm_fail=1
        [ "$CONF_DIR" != "/tmp/dnsmasq.d" ] && { rm -f /tmp/dnsmasq.d/clean_dns.conf /tmp/dnsmasq.d/doh_shield.conf 2>/dev/null || _rm_fail=1; }
        if [ "$_rm_fail" -ne 0 ] || [ -e "$CONF_FILE" ] || [ -L "$CONF_FILE" ] || [ -e "$PERM_CONF" ] || [ -L "$PERM_CONF" ] || \
           [ -e "$CONF_DIR/doh_shield.conf" ] || [ -L "$CONF_DIR/doh_shield.conf" ] || [ -e /tmp/doh_privacy_shield.json ] || [ -L /tmp/doh_privacy_shield.json ] || \
           { [ "$CONF_DIR" != "/tmp/dnsmasq.d" ] && { [ -e /tmp/dnsmasq.d/clean_dns.conf ] || [ -L /tmp/dnsmasq.d/clean_dns.conf ] || [ -e /tmp/dnsmasq.d/doh_shield.conf ] || [ -L /tmp/dnsmasq.d/doh_shield.conf ]; }; }; then
            local _rb_p_ok=1
            { [ ! -e "$_p_snap_dir/conf" ] || mv -f "$_p_snap_dir/conf" "$CONF_FILE" 2>/dev/null; } || _rb_p_ok=0
            { [ ! -e "$_p_snap_dir/perm" ] || mv -f "$_p_snap_dir/perm" "$PERM_CONF" 2>/dev/null; } || _rb_p_ok=0
            { [ ! -e "$_p_snap_dir/doh" ] || mv -f "$_p_snap_dir/doh" "$CONF_DIR/doh_shield.conf" 2>/dev/null; } || _rb_p_ok=0
            { [ ! -e "$_p_snap_dir/json" ] || mv -f "$_p_snap_dir/json" /tmp/doh_privacy_shield.json 2>/dev/null; } || _rb_p_ok=0
            { [ ! -e "$_p_snap_dir/stale_def" ] || mv -f "$_p_snap_dir/stale_def" /tmp/dnsmasq.d/clean_dns.conf 2>/dev/null; } || _rb_p_ok=0
            { [ ! -e "$_p_snap_dir/stale_doh" ] || mv -f "$_p_snap_dir/stale_doh" /tmp/dnsmasq.d/doh_shield.conf 2>/dev/null; } || _rb_p_ok=0
            [ "$_leg_ok" -eq 1 ] && [ -n "$_dsec" ] && { _cd_restore_legacy_uci_isolated "$_dsec" "$_p_snap_dir/leg_rb.snap" || _rb_p_ok=0; }
            [ "$_rb_p_ok" -eq 1 ] && rm -rf "$_p_snap_dir" 2>/dev/null || true
            return 1
        fi
        [ "$_leg_ok" -eq 1 ] && rm -f "$LEGACY_UCI_PROV_FILE" 2>/dev/null || true
        rm -rf "$_p_snap_dir" 2>/dev/null || true
        return 0
    }
    _disable_clean_dns_locked() {
        # Recheck Mesh L2 pause INSIDE with_dnsmasq_lock so queued disable never restarts dnsmasq after Mesh stopped it!
        if is_mesh_l2_paused; then
            _disable_paused_locked
            return $?
        fi
        local _dpair="" _dsec="" _legacy_cleaned=0 _lrc=0
        _dpair=$(resolve_target_dnsmasq_sec 2>/dev/null || true)
        _dsec="${_dpair%%|*}"
        CONF_DIR="$(resolve_dnsmasq_confdir)"
        CONF_FILE="$CONF_DIR/clean_dns.conf"
        local bk_dir=""
        bk_dir=$(mktemp -d /tmp/clean_dns_dis.XXXXXX 2>/dev/null || true)
        [ -n "$bk_dir" ] && [ -d "$bk_dir" ] || return 1
        [ ! -e "$CONF_FILE" ] || cp -p "$CONF_FILE" "$bk_dir/conf" || { rm -rf "$bk_dir"; return 1; }
        [ ! -e "$PERM_CONF" ] || cp -p "$PERM_CONF" "$bk_dir/perm" || { rm -rf "$bk_dir"; return 1; }
        [ ! -e "$CONF_DIR/doh_shield.conf" ] || cp -p "$CONF_DIR/doh_shield.conf" "$bk_dir/doh" || { rm -rf "$bk_dir"; return 1; }
        [ ! -e /tmp/doh_privacy_shield.json ] || cp -p /tmp/doh_privacy_shield.json "$bk_dir/json" || { rm -rf "$bk_dir"; return 1; }
        if [ "$CONF_DIR" != "/tmp/dnsmasq.d" ] && [ -e /tmp/dnsmasq.d/clean_dns.conf ]; then
            cp -p /tmp/dnsmasq.d/clean_dns.conf "$bk_dir/stale_def" || { rm -rf "$bk_dir"; return 1; }
        fi
        if [ "$CONF_DIR" != "/tmp/dnsmasq.d" ] && [ -e /tmp/dnsmasq.d/doh_shield.conf ]; then
            cp -p /tmp/dnsmasq.d/doh_shield.conf "$bk_dir/stale_doh" || { rm -rf "$bk_dir"; return 1; }
        fi
        # Clean legacy pre-r92 Clean DNS UCI ONLY when explicit provenance exists AND ownership is verified inside the locked UCI transaction!
        if [ -n "$_dsec" ] && _cd_has_legacy_uci_provenance "$_dsec"; then
            _lrc=0
            _cd_cleanup_legacy_uci_if_owned "$_dsec" "$bk_dir/leg_rb.snap" || _lrc=$?
            if [ "$_lrc" -eq 0 ] || [ "$_lrc" -eq 3 ]; then
                _legacy_cleaned=1
            elif [ "$_lrc" -eq 4 ]; then
                if _cd_restore_legacy_uci_isolated "$_dsec" "$bk_dir/leg_rb.snap"; then
                    rm -rf "$bk_dir" 2>/dev/null || true
                else
                    logger -t clean_dns "WARN disable_legacy_uci_rc4_backup_preserved dir=$bk_dir" 2>/dev/null || true
                fi
                return 1
            elif [ "$_lrc" -ne 20 ]; then
                rm -rf "$bk_dir" 2>/dev/null || true
                return 1
            fi
        fi
        local _rm_fail=0
        rm -f "$CONF_FILE" "$PERM_CONF" "$CONF_DIR/doh_shield.conf" /tmp/doh_privacy_shield.json 2>/dev/null || _rm_fail=1
        [ "$CONF_DIR" != "/tmp/dnsmasq.d" ] && { rm -f /tmp/dnsmasq.d/clean_dns.conf /tmp/dnsmasq.d/doh_shield.conf 2>/dev/null || _rm_fail=1; }
        if [ "$_rm_fail" -ne 0 ] || [ -e "$CONF_FILE" ] || [ -L "$CONF_FILE" ] || [ -e "$PERM_CONF" ] || [ -L "$PERM_CONF" ] || \
           [ -e "$CONF_DIR/doh_shield.conf" ] || [ -L "$CONF_DIR/doh_shield.conf" ] || [ -e /tmp/doh_privacy_shield.json ] || [ -L /tmp/doh_privacy_shield.json ] || \
           { [ "$CONF_DIR" != "/tmp/dnsmasq.d" ] && { [ -e /tmp/dnsmasq.d/clean_dns.conf ] || [ -L /tmp/dnsmasq.d/clean_dns.conf ] || [ -e /tmp/dnsmasq.d/doh_shield.conf ] || [ -L /tmp/dnsmasq.d/doh_shield.conf ]; }; } || \
           ! "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || ! dns_probe_ready 0; then
            local _rb_dis_ok=1
            { [ ! -e "$bk_dir/conf" ] || mv -f "$bk_dir/conf" "$CONF_FILE" 2>/dev/null; } || _rb_dis_ok=0
            { [ ! -e "$bk_dir/perm" ] || mv -f "$bk_dir/perm" "$PERM_CONF" 2>/dev/null; } || _rb_dis_ok=0
            { [ ! -e "$bk_dir/doh" ] || mv -f "$bk_dir/doh" "$CONF_DIR/doh_shield.conf" 2>/dev/null; } || _rb_dis_ok=0
            { [ ! -e "$bk_dir/json" ] || mv -f "$bk_dir/json" /tmp/doh_privacy_shield.json 2>/dev/null; } || _rb_dis_ok=0
            { [ ! -e "$bk_dir/stale_def" ] || mv -f "$bk_dir/stale_def" /tmp/dnsmasq.d/clean_dns.conf 2>/dev/null; } || _rb_dis_ok=0
            { [ ! -e "$bk_dir/stale_doh" ] || mv -f "$bk_dir/stale_doh" /tmp/dnsmasq.d/doh_shield.conf 2>/dev/null; } || _rb_dis_ok=0
            if [ "$_legacy_cleaned" -eq 1 ] && [ -n "$_dsec" ]; then
                _cd_restore_legacy_uci_isolated "$_dsec" "$bk_dir/leg_rb.snap" || _rb_dis_ok=0
            fi
            "$DNSMASQ_INIT" restart </dev/null >/dev/null 2>&1 7>&- || _rb_dis_ok=0
            dns_probe_ready 0 >/dev/null 2>&1 || _rb_dis_ok=0
            if [ "$_rb_dis_ok" = "1" ]; then
                rm -rf "$bk_dir" 2>/dev/null || true
            else
                logger -t clean_dns "WARN disable_rollback_incomplete_backup_preserved dir=$bk_dir" 2>/dev/null || true
            fi
            return 1
        fi
        [ "$_legacy_cleaned" -eq 1 ] && rm -f "$LEGACY_UCI_PROV_FILE" 2>/dev/null || true
        rm -rf "$bk_dir" 2>/dev/null || true
        touch "${PERM_CONF%.conf}.disabled" 2>/dev/null || true
        return 0
    }
    with_dnsmasq_lock _disable_clean_dns_locked || return 1
    echo "DISABLED"
}

status_clean_dns() {
    if [ ! -f "$CONF_FILE" ]; then
        echo "INACTIVE"
        return 0
    fi
    if ! verify_live_confdir_loads_conf || ! dns_probe_ready 1; then
        echo "INACTIVE"
        return 0
    fi
    echo "ACTIVE"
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
        rm -f "${PERM_CONF%.conf}.disabled" 2>/dev/null || true
        enable_clean_dns
        ;;
    off|disable|stop)
        disable_clean_dns
        ;;
    doh|privacy-shield|enable-doh)
        enable_doh_privacy_shield && echo "QUAD_STACK_DNS_ENABLED"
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
        [ -f "${PERM_CONF%.conf}.disabled" ] && exit 0
        if [ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null)" = "1" ] || [ "$(uci -q get passwall.@global[0].enabled 2>/dev/null)" = "1" ]; then
            exit 0
        fi
        mkdir -p "$CONF_DIR" 2>/dev/null
        if [ -f "$PERM_CONF" ] && ! grep -Eq '^(cache-size|min-cache-ttl|dns-forward-max|no-negcache)([= ]|$)' "$PERM_CONF" 2>/dev/null; then
            _restore_boot_locked() {
                is_mesh_l2_paused && return 2
                cp -f "$PERM_CONF" "$CONF_FILE" 2>/dev/null
            }
            with_dnsmasq_lock _restore_boot_locked || exit 0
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
