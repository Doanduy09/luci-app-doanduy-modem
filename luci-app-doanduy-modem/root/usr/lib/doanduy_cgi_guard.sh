#!/bin/sh
# Shared LAN/Mesh-ingress CGI guard for DOANDUY Mesh endpoints.
# Verifies RFC1918/loopback/link-local REMOTE_ADDR (stripping ::ffff: and %zone)
# and confirms IPv4 peers route via a LAN/Mesh interface rather than double-NAT WAN.

_doanduy_cgi_uci_fallback_awk() {
	local _mode="$1" _pkg="$2" _q_sec="${3:-}" _q_opt="${4:-}"
	local _cfg_f="${DOANDUY_UCI_CFG_DIR:-/etc/config}/${_pkg}"
	[ -r "$_cfg_f" ] || return 1
	LC_ALL=C awk -v mode="$_mode" -v pkg="$_pkg" -v qsec="$_q_sec" -v qopt="$_q_opt" '
		function unquote(s,    c1, c2) {
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
			if (length(s) >= 2) {
				c1 = substr(s, 1, 1); c2 = substr(s, length(s), 1)
				if ((c1 == "\047" && c2 == "\047") || (c1 == "\"" && c2 == "\"")) {
					return substr(s, 2, length(s) - 2)
				}
			}
			sub(/[[:space:]]+#.*$/, "", s)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
			return s
		}
		{
			line = $0
			gsub(/\r/, "", line)
			sub(/^[[:space:]]+/, "", line)
			if (line == "" || substr(line, 1, 1) == "#") next
			if (match(line, /^(config|option|list)[[:space:]]+/)) {
				kw = substr(line, RSTART, RLENGTH)
				sub(/[[:space:]]+$/, "", kw)
				rest = substr(line, RSTART + RLENGTH)
				if (!match(rest, /^[^[:space:]]+/)) next
				tok1 = unquote(substr(rest, RSTART, RLENGTH))
				rem = substr(rest, RSTART + RLENGTH)
				gsub(/^[[:space:]]+/, "", rem)
				val = (rem != "" ? unquote(rem) : "")
				if (kw == "config") {
					if (val != "") {
						cur_sec = val
					} else {
						idx = anon_cnt[tok1] + 0
						anon_cnt[tok1] = idx + 1
						cur_sec = "@" tok1 "[" idx "]"
					}
					if (!(cur_sec in sec_type)) {
						secs[++nsec] = cur_sec
					}
					sec_type[cur_sec] = tok1
				} else if (cur_sec != "" && tok1 != "") {
					k = cur_sec SUBSEP tok1
					if (kw == "option") {
						if (!(k in opt_seen)) { opt_seen[k] = 1; opt_keys[++nopt] = k; opt_sec[nopt] = cur_sec; opt_name[nopt] = tok1 }
						opt_val[k] = val
					} else if (kw == "list") {
						if (!(k in opt_seen)) { opt_seen[k] = 1; opt_keys[++nopt] = k; opt_sec[nopt] = cur_sec; opt_name[nopt] = tok1; opt_val[k] = val }
						else { opt_val[k] = opt_val[k] " " val }
					}
				}
			}
		}
		END {
			if (mode == "show") {
				for (i = 1; i <= nsec; i++) {
					s = secs[i]
					printf "%s.%s=%s\n", pkg, s, sec_type[s]
					for (j = 1; j <= nopt; j++) {
						if (opt_sec[j] == s) {
							k = opt_keys[j]
							printf "%s.%s.%s=\047%s\047\n", pkg, s, opt_name[j], opt_val[k]
						}
					}
				}
				exit (nsec > 0 ? 0 : 1)
			} else if (mode == "get_sec") {
				if (qsec in sec_type) {
					print sec_type[qsec]
					exit 0
				}
				exit 1
			} else if (mode == "get_opt") {
				k = qsec SUBSEP qopt
				if (k in opt_seen) {
					print opt_val[k]
					exit 0
				}
				exit 1
			}
			exit 1
		}
	' "$_cfg_f"
}

_doanduy_cgi_uci_get() {
	if command -v uci >/dev/null 2>&1; then
		if [ -n "${DOANDUY_UCI_CFG_DIR:-}" ]; then
			uci -c "$DOANDUY_UCI_CFG_DIR" -q get "$1" 2>/dev/null
		else
			uci -q get "$1" 2>/dev/null
		fi
		return $?
	fi
	local _q="${1:-}" _pkg="" _rest="" _sec="" _opt=""
	case "$_q" in
		*.*.*)
			_pkg="${_q%%.*}"
			_rest="${_q#*.}"
			_sec="${_rest%%.*}"
			_opt="${_rest#*.}"
			_doanduy_cgi_uci_fallback_awk "get_opt" "$_pkg" "$_sec" "$_opt"
			;;
		*.*)
			_pkg="${_q%%.*}"
			_sec="${_q#*.}"
			_doanduy_cgi_uci_fallback_awk "get_sec" "$_pkg" "$_sec"
			;;
		*)
			return 1
			;;
	esac
}

_doanduy_cgi_uci_show() {
	if command -v uci >/dev/null 2>&1; then
		if [ -n "${DOANDUY_UCI_CFG_DIR:-}" ]; then
			uci -c "$DOANDUY_UCI_CFG_DIR" -q show "$1" 2>/dev/null
		else
			uci -q show "$1" 2>/dev/null
		fi
		return $?
	fi
	_doanduy_cgi_uci_fallback_awk "show" "${1:-}"
}

_doanduy_cgi_list_has_dev() {
	local _tok=""
	for _tok in $1; do
		[ "$_tok" = "$2" ] && return 0
	done
	return 1
}

doanduy_cgi_is_lan_mesh_dev() {
	local _d="${1:-}"
	[ -n "$_d" ] || return 1

	# (a) Canonical LAN/Mesh bridges, VLAN subinterfaces, tunnels, relays, and loopback
	case "$_d" in
		br-lan|br-lan.*|br-mesh*|dd_l2_*|dd_bh_*|dd_dw_*|dd_marp*|r1*|lan*|lo)
			return 0
			;;
	esac

	local _sys_net="${DOANDUY_SYS_CLASS_NET:-/sys/class/net}"
	local _cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
	local _m_target="" _ww_dev="" _sec="" _v="" _ub="" _u_l3="" _u_dev=""

	# (b) Bridge member of br-lan / br-mesh*, or Wired L3 Mesh Secondary Node WAN uplink marker
	if [ -L "${_sys_net}/${_d}/master" ]; then
		_m_target=$(readlink "${_sys_net}/${_d}/master" 2>/dev/null || true)
		case "$_m_target" in
			*/br-lan|br-lan|*/br-mesh*|br-mesh*) return 0 ;;
		esac
	fi
	if [ -r "${_cfg_dir}/doanduy_mesh_wired_wan" ]; then
		_ww_dev=$(sed -n 's/^dev=//p' "${_cfg_dir}/doanduy_mesh_wired_wan" 2>/dev/null | tr -d ' \t\r\n' | head -n 1)
		[ -n "$_ww_dev" ] && [ "$_ww_dev" = "$_d" ] && return 0
	fi

	# (c) Live UCI & ubus device/ifname for LAN and Mesh interfaces (incl. non-bridged x86/Rockchip LAN and non-phy*-sta* wireless.mesh_sta)
	for _sec in network.lan network.mesh_uplink network.mesh_bh network.r1backhaul wireless.mesh_sta; do
		_v=$(_doanduy_cgi_uci_get "${_sec}.device" || true)
		_doanduy_cgi_list_has_dev "$_v" "$_d" && return 0
		_v=$(_doanduy_cgi_uci_get "${_sec}.ifname" || true)
		_doanduy_cgi_list_has_dev "$_v" "$_d" && return 0
	done
	if command -v ubus >/dev/null 2>&1 && [ "${DOANDUY_CGI_DISABLE_UBUS:-0}" != "1" ]; then
		for _sec in lan mesh_uplink mesh_bh r1backhaul; do
			_ub=$(ubus call "network.interface.${_sec}" status 2>/dev/null || true)
			if [ -n "$_ub" ]; then
				if command -v jsonfilter >/dev/null 2>&1; then
					_u_l3=$(printf '%s' "$_ub" | jsonfilter -e '@.l3_device' 2>/dev/null || true)
					_u_dev=$(printf '%s' "$_ub" | jsonfilter -e '@.device' 2>/dev/null || true)
				else
					_u_l3=$(printf '%s\n' "$_ub" | sed -n 's/.*"l3_device"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
					_u_dev=$(printf '%s\n' "$_ub" | sed -n 's/.*"device"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
				fi
				if [ "$_u_l3" = "$_d" ] || [ "$_u_dev" = "$_d" ]; then
					return 0
				fi
			fi
		done
		_ub=$(ubus call network.wireless status 2>/dev/null || true)
		if [ -n "$_ub" ]; then
			if command -v jsonfilter >/dev/null 2>&1; then
				_v=$(printf '%s' "$_ub" | jsonfilter -e '@.*.interfaces[@.section="mesh_sta"].ifname' 2>/dev/null || true)
				_doanduy_cgi_list_has_dev "$_v" "$_d" && return 0
			elif printf '%s\n' "$_ub" | LC_ALL=C awk -v dev="$_d" '
				{
					s = $0
					gsub(/[{}\[\],]/, "\n&\n", s)
					n = split(s, tok, "\n")
					for (i = 1; i <= n; i++) {
						t = tok[i]
						if (t ~ /"interfaces"[[:space:]]*:/) { want_arr = 1; continue }
						if (want_arr && t == "[") { in_arr = 1; want_arr = 0; depth = 0; continue }
						if (!in_arr) continue
						if (t == "{") {
							if (depth == 0) { cur_sec = ""; cur_if = "" }
							depth++
						} else if (t == "}") {
							depth--
							if (depth == 0) {
								if (cur_sec == "mesh_sta" && cur_if == dev) { found = 1; exit }
								cur_sec = ""; cur_if = ""
							}
						} else if (t == "]" && depth == 0) {
							in_arr = 0
						} else if (depth == 1) {
							if (t ~ /"section"[[:space:]]*:[[:space:]]*"/) {
								v = t; sub(/^.*"section"[[:space:]]*:[[:space:]]*"/, "", v); sub(/".*$/, "", v); cur_sec = v
							} else if (t ~ /"ifname"[[:space:]]*:[[:space:]]*"/) {
								v = t; sub(/^.*"ifname"[[:space:]]*:[[:space:]]*"/, "", v); sub(/".*$/, "", v); cur_if = v
							}
						}
					}
				}
				END { exit (found ? 0 : 1) }
			' 2>/dev/null; then
				return 0
			fi
		fi
	fi

	# (d) Allow apcli* / phy*-sta* unless UCI explicitly binds $1 to wan|wan6|wwan|mwan_wifi* while wireless.mesh_sta is absent
	case "$_d" in
		apcli*|phy*-sta*)
			if [ -z "$(_doanduy_cgi_uci_get wireless.mesh_sta || true)" ]; then
				local _wsec="" _mwan_secs="" _w_show=""
				_mwan_secs=$(_doanduy_cgi_uci_show network | sed -n 's/^network\.\(mwan_wifi[^.=]*\)=interface$/\1/p')
				for _wsec in wan wan6 wwan $_mwan_secs; do
					_v=$(_doanduy_cgi_uci_get "network.${_wsec}.device" || true)
					_doanduy_cgi_list_has_dev "$_v" "$_d" && return 1
					_v=$(_doanduy_cgi_uci_get "network.${_wsec}.ifname" || true)
					_doanduy_cgi_list_has_dev "$_v" "$_d" && return 1
				done
				_w_show=$(_doanduy_cgi_uci_show wireless || true)
				if [ -n "$_w_show" ] && printf '%s\n' "$_w_show" | LC_ALL=C awk -v dev="$_d" '
					/^wireless\.[^.=]+=wifi-iface$/ {
						sec = $0; sub(/^wireless\./, "", sec); sub(/=.*$/, "", sec)
						secs[++n] = sec
					}
					/^wireless\.[^.=]+\.(ifname|network)=/ {
						k = $0; sub(/^wireless\./, "", k)
						sec = k; sub(/\..*$/, "", sec)
						rest = k; sub(/^[^.]+\./, "", rest)
						opt = rest; sub(/=.*$/, "", opt)
						val = rest; sub(/^[^=]+=/, "", val)
						gsub(/^'\''|'\''$|^"|"$/, "", val)
						if (opt == "ifname") ifn[sec] = val
						else if (opt == "network") net[sec] = val
					}
					END {
						for (i = 1; i <= n; i++) {
							s = secs[i]
							if (ifn[s] == dev) {
								m = split(net[s], arr, " ")
								for (j = 1; j <= m; j++) {
									if (arr[j] == "wan" || arr[j] == "wan6" || arr[j] == "wwan" || arr[j] ~ /^mwan_wifi/) {
										hit = 1; exit
									}
								}
							}
						}
						exit (hit ? 0 : 1)
					}
				' 2>/dev/null; then
					return 1
				fi
			fi
			return 0
			;;
	esac

	return 1
}

doanduy_cgi_check_lan_peer() {
	local _allow_empty_test="${1:-0}"
	local _raw_ip="${REMOTE_ADDR:-}"
	local _ip="$_raw_ip" _zone=""
	local _rel_f="${DOANDUY_OPENWRT_RELEASE_FILE:-/etc/openwrt_release}"
	local _rt="" _dev="" _src="" _ip_bin=""

	case "$_raw_ip" in
		*%*) _zone="${_raw_ip#*%}" ;;
	esac
	_ip="${_ip%%\%*}"
	_ip="${_ip#::ffff:}"
	_ip="${_ip#::FFFF:}"

	case "$_ip" in
		"")
			if [ "$_allow_empty_test" = "1" ] || [ ! -f "$_rel_f" ]; then
				return 0
			fi
			return 1
			;;
		127.*|::1)
			return 0
			;;
		[fF][eE][89aAbB][0-9a-fA-F]:*)
			if [ -n "$_zone" ]; then
				case "$_zone" in
					*[!0-9]*) ;;
					*)
						local _zf="" _zi=""
						for _zf in "${DOANDUY_SYS_CLASS_NET:-/sys/class/net}"/*/ifindex; do
							[ -r "$_zf" ] || continue
							IFS= read -r _zi < "$_zf" 2>/dev/null || continue
							if [ "$_zi" = "$_zone" ]; then
								_zone="${_zf%/ifindex}"
								_zone="${_zone##*/}"
								break
							fi
						done
						;;
				esac
				doanduy_cgi_is_lan_mesh_dev "$_zone" && return 0
				return 1
			fi
			command -v ip >/dev/null 2>&1 || return 1
			local _nb="" _nl="" _ndev="" _nst="" _has_ll=0 _lan_nb_ok=0 _rt6="" _r6_dev=""
			_nb=$(ip -6 neigh show to "$_ip" 2>/dev/null || true)
			if [ -z "$_nb" ]; then
				_nb=$(ip -6 neigh show 2>/dev/null | LC_ALL=C awk -v t="$_ip" 'tolower($1)==tolower(t)' || true)
			fi
			if [ -n "$_nb" ]; then
				while IFS= read -r _nl; do
					[ -n "$_nl" ] || continue
					_ndev=$(printf '%s\n' "$_nl" | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
					_nst=$(printf '%s\n' "$_nl" | awk '{print $NF}')
					_has_ll=0
					case " $_nl " in *" lladdr "*) _has_ll=1 ;; esac
					[ -n "$_ndev" ] || continue
					if doanduy_cgi_is_lan_mesh_dev "$_ndev"; then
						case "$_nst" in
							REACHABLE|STALE|DELAY|PROBE|PERMANENT) _lan_nb_ok=1 ;;
							FAILED|INCOMPLETE) ;;
							*) [ "$_has_ll" = "1" ] && _lan_nb_ok=1 ;;
						esac
					else
						case "$_nst" in
							REACHABLE|STALE|DELAY|PROBE|PERMANENT) return 1 ;;
							FAILED|INCOMPLETE) ;;
							*) [ "$_has_ll" = "1" ] && return 1 ;;
						esac
					fi
				done <<EOF_NB6
$_nb
EOF_NB6
				[ "$_lan_nb_ok" = "1" ] && return 0
				return 1
			fi
			_rt6=$(ip -6 route get "$_ip" 2>/dev/null || true)
			case "$_rt6" in
				local\ *|*" dev lo "*)
					_r6_dev=$(printf '%s\n' "$_rt6" | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
					[ -n "$_r6_dev" ] && doanduy_cgi_is_lan_mesh_dev "$_r6_dev" && return 0
					;;
			esac
			return 1
			;;
		10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[0-1].*|[fF][cCdD][0-9a-fA-F][0-9a-fA-F]:*)
			;;
		*)
			return 1
			;;
	esac

	if ! command -v ip >/dev/null 2>&1; then
		[ -f "$_rel_f" ] && [ "${DOANDUY_CGI_SKIP_ROUTE_CHECK:-0}" != "1" ] && return 1
		return 0
	fi

	_ip_bin=$(command -v ip 2>/dev/null || true)
	if [ ! -f "$_rel_f" ] && [ "${DOANDUY_CGI_FORCE_ROUTE_CHECK:-0}" != "1" ]; then
		case "$_ip_bin" in
			/sbin/ip|/usr/sbin/ip|/bin/ip|/usr/bin/ip)
				return 0
				;;
		esac
	fi

	_rt=$(ip -4 route get "$_ip" 2>/dev/null || true)
	if [ -z "$_rt" ]; then
		if [ ! -f "$_rel_f" ] && [ "${DOANDUY_CGI_FORCE_ROUTE_CHECK:-0}" != "1" ]; then
			return 0
		fi
		return 1
	fi

	_dev=$(printf '%s\n' "$_rt" | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
	_src=$(printf '%s\n' "$_rt" | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
	[ -n "$_dev" ] || return 1

	if doanduy_cgi_is_lan_mesh_dev "$_dev"; then
		return 0
	fi

	case "$_ip" in
		192.168.252.*)
			if [ "$_src" = "192.168.252.1" ] && [ "$(_doanduy_cgi_uci_get network.mesh_join.ipaddr | cut -d/ -f1)" = "192.168.252.1" ]; then
				case "$_dev" in
					phy*-ap*|ra[0-9]*|rax[0-9]*|rai[0-9]*|ap[0-9]*|apx[0-9]*|api[0-9]*|extap*|vap*|wlan*|ath*|wl*|br-mesh*) return 0 ;;
				esac
				if _doanduy_cgi_list_has_dev "$(_doanduy_cgi_uci_get network.mesh_join.device || true)" "$_dev" || \
				   _doanduy_cgi_list_has_dev "$(_doanduy_cgi_uci_get network.mesh_join.ifname || true)" "$_dev"; then
					return 0
				fi
			fi
			;;
	esac

	return 1
}
