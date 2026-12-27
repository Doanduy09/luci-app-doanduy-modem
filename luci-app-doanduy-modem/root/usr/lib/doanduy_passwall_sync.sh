#!/bin/sh
# [VERIFIED-GOLDEN] PassWall2 Conflict-Resolver, Interface Sync & Default State Restorer
# SPDX-License-Identifier: GPL-3.0-or-later

PW_SYNC_SNAP="${PW_SYNC_SNAP:-/etc/config/doanduy_pw_snapshot}"
PW_SYNC_CLEAN_BAK="${PW_SYNC_CLEAN_BAK:-/etc/config/doanduy_pw_clean_dns.bak}"
PW_MODE_CONF="${PW_MODE_CONF:-/etc/config/doanduy_pw_mode}"
PW_MULTIWAN_FLAG="${PW_MULTIWAN_FLAG:-/var/run/doanduy_mwan/pw_multiwan.flag}"
PW_HYBRID_FLAG="${PW_HYBRID_FLAG:-/var/run/doanduy_mwan/pw_hybrid.flag}"
PW_BIND_DEV_FILE="${PW_BIND_DEV_FILE:-/var/run/doanduy_mwan/pw_bind_dev}"
PW_PROBE_FILE="${PW_PROBE_FILE:-/var/run/doanduy_mwan/pw_probe_target}"
PW_SYNC_LOCK="${PW_SYNC_LOCK:-/var/lock/doanduy_pw_sync.lock}"
PW_FW_LOCK="${DOANDUY_FIREWALL_LOCK:-/var/lock/doanduy_firewall.lock}"
PW_DNS_LOCK="${DOANDUY_DNSMASQ_LOCK:-/var/lock/doanduy_dnsmasq.lock}"

passwall_is_active() {
	[ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || true)" = "1" ] && return 0
	[ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || true)" = "1" ] && return 0
	[ -x /etc/init.d/homeproxy ] && [ "$(uci -q get homeproxy.config.routing_mode 2>/dev/null || echo bypass_mainland_china)" != "" ] && pgrep -f "homeproxy|sing-box.*homeproxy" >/dev/null 2>&1 && return 0
	[ "$(uci -q get nikki.config.enabled 2>/dev/null || true)" = "1" ] && return 0
	{ [ -x /etc/init.d/xray_tproxy ] && /etc/init.d/xray_tproxy enabled 2>/dev/null; } && pgrep -f "xray_tproxy|xray.*tproxy" >/dev/null 2>&1 && return 0
	{ [ -x /etc/init.d/mihomo ] && /etc/init.d/mihomo enabled 2>/dev/null; } && pgrep -x mihomo >/dev/null 2>&1 && return 0
	return 1
}

_pw_apply_rps() {
	if [ -x /usr/bin/doanduy_mwan ]; then
		/usr/bin/doanduy_mwan apply_rps >/dev/null 2>&1 && return 0
	fi
	return 0
}

_pw_ensure_nft_bypass() {
	command -v nft >/dev/null 2>&1 || return 0
	local _tbl="" _ch=""
	for _tbl in passwall2 passwall; do
		nft list table inet "$_tbl" >/dev/null 2>&1 || continue
		for _ch in PSW2_MANGLE PSW2_NAT PSW2_OUTPUT_MANGLE PSW2_OUTPUT_NAT PSW_MANGLE PSW_NAT PSW_OUTPUT_MANGLE PSW_OUTPUT_NAT; do
			nft list chain inet "$_tbl" "$_ch" >/dev/null 2>&1 || continue
			if ! nft list chain inet "$_tbl" "$_ch" 2>/dev/null | grep -q 'DD_MESH_DONOR_BYPASS'; then
				nft insert rule inet "$_tbl" "$_ch" ip daddr { 172.31.250.0/24, 172.31.252.0/24, 172.31.253.0/24 } counter return comment \"DD_MESH_DONOR_BYPASS\" 2>/dev/null || true
				case "$_ch" in
					*OUTPUT*) nft insert rule inet "$_tbl" "$_ch" oifname \"dd_dw_*\" counter return comment \"DD_MESH_DONOR_BYPASS\" 2>/dev/null || true ;;
					*) nft insert rule inet "$_tbl" "$_ch" iifname \"dd_dw_*\" counter return comment \"DD_MESH_DONOR_BYPASS\" 2>/dev/null || true ;;
				esac
			fi
			if ! nft list chain inet "$_tbl" "$_ch" 2>/dev/null | grep -q 'DD_DIRECT_BYPASS'; then
				nft insert rule inet "$_tbl" "$_ch" meta mark \& 0x000000ff == 0x00000044 counter return comment \"DD_DIRECT_BYPASS\" 2>/dev/null || true
			fi
		done
	done
}

_pw_remove_nft_bypass() {
	command -v nft >/dev/null 2>&1 || return 0
	local _tbl="" _ch="" _h=""
	for _tbl in passwall2 passwall; do
		nft list table inet "$_tbl" >/dev/null 2>&1 || continue
		for _ch in PSW2_MANGLE PSW2_NAT PSW2_OUTPUT_MANGLE PSW2_OUTPUT_NAT PSW_MANGLE PSW_NAT PSW_OUTPUT_MANGLE PSW_OUTPUT_NAT; do
			for _h in $(nft -a list chain inet "$_tbl" "$_ch" 2>/dev/null | awk '/DD_DIRECT_BYPASS|DD_MESH_DONOR_BYPASS/{print $NF}'); do
				nft delete rule inet "$_tbl" "$_ch" handle "$_h" 2>/dev/null || true
			done
		done
	done
}

_pw_with_lock() {
	local lf="$1"; shift
	mkdir -p "$(dirname "$lf")" 2>/dev/null || true
	(
		if command -v flock >/dev/null 2>&1; then
			local _w=0
			while ! flock -x -n 9 2>/dev/null; do
				_w=$((_w + 1))
				[ "$_w" -ge 15 ] && return 1
				sleep 1
			done
		fi
		"$@"
	) 9>"$lf"
}

_pw_ecm_active() {
	[ -d /sys/module/ecm ] && return 0
	lsmod 2>/dev/null | grep -q '^ecm[[:space:]]' && return 0
	return 1
}

_pw_tx_commit_pkg() {
	local _pkg="$1"; shift
	if ! command -v doanduy_uci_tx_ops_argv >/dev/null 2>&1 && [ -r /usr/lib/doanduy_uci_tx.sh ]; then
		. /usr/lib/doanduy_uci_tx.sh
	fi
	if command -v doanduy_uci_tx_ops_argv >/dev/null 2>&1; then
		doanduy_uci_tx_ops_argv "$_pkg" "$@" && return 0
		return 1
	fi
	local _op=""
	for _op in "$@"; do
		case "$_op" in
			set\ *) uci -q set "${_pkg}.${_op#set }" 2>/dev/null || return 1 ;;
			delete\ *) uci -q delete "${_pkg}.${_op#delete }" 2>/dev/null || true ;;
		esac
	done
	uci commit "$_pkg" 2>/dev/null || return 1
}

_pw_set_offload_locked() {
	local want_sw="$1" want_hw="$2" cur_sw cur_hw
	cur_sw=$(uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null || echo 0)
	cur_hw=$(uci -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null || echo 0)
	[ "$cur_sw" = "$want_sw" ] && [ "$cur_hw" = "$want_hw" ] && return 0
	_pw_tx_commit_pkg firewall \
		"set @defaults[0].flow_offloading=${want_sw}" \
		"set @defaults[0].flow_offloading_hw=${want_hw}" || return 1
	if command -v fw4 >/dev/null 2>&1; then
		fw4 check >/dev/null 2>&1 && fw4 reload >/dev/null 2>&1 || true
	else
		/etc/init.d/firewall reload >/dev/null 2>&1 || true
	fi
}

_pw_strip_clean_dns_locked() {
	local changed=0 f=""
	for f in /tmp/dnsmasq.d/clean_dns.conf /tmp/dnsmasq.d/doh_shield.conf \
	         /tmp/dnsmasq.d/upstream_failover.conf /tmp/dnsmasq.*.d/clean_dns.conf \
	         /tmp/dnsmasq.*.d/doh_shield.conf /tmp/dnsmasq.*.d/upstream_failover.conf; do
		[ -e "$f" ] || [ -L "$f" ] || continue
		rm -f "$f" 2>/dev/null && changed=1
	done
	if [ "$changed" = "1" ] && [ -x /etc/init.d/dnsmasq ]; then
		/etc/init.d/dnsmasq reload >/dev/null 2>&1 || /etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
	fi
}

passwall_sync_runtime_flags() {
	local bmode="" bdev="" mwan_dir=""
	mwan_dir=$(dirname "$PW_MULTIWAN_FLAG")
	mkdir -p "$mwan_dir" 2>/dev/null || true
	if passwall_is_active && [ -r "$PW_MODE_CONF" ]; then
		bmode=$(sed -n 's/^PW_BIND_MODE=//p' "$PW_MODE_CONF" 2>/dev/null | head -n 1 | tr -cd 'a-z')
		bdev=$(sed -n 's/^PW_BIND_DEV=//p' "$PW_MODE_CONF" 2>/dev/null | head -n 1 | tr -cd 'A-Za-z0-9_.-')
	fi
	if passwall_is_active && [ "$bmode" = "multiwan" ]; then
		printf '1\n' > "$PW_MULTIWAN_FLAG" 2>/dev/null || true
		rm -f "$PW_HYBRID_FLAG" 2>/dev/null || true
	elif passwall_is_active && [ "$bmode" = "hybrid" ]; then
		printf '1\n' > "$PW_HYBRID_FLAG" 2>/dev/null || true
		rm -f "$PW_MULTIWAN_FLAG" 2>/dev/null || true
	else
		rm -f "$PW_MULTIWAN_FLAG" "$PW_HYBRID_FLAG" 2>/dev/null || true
	fi
	if passwall_is_active && { [ "$bmode" = "specific" ] || [ "$bmode" = "hybrid" ]; } && [ -n "$bdev" ]; then
		printf '%s\n' "$bdev" > "$PW_BIND_DEV_FILE" 2>/dev/null || true
	else
		rm -f "$PW_BIND_DEV_FILE" 2>/dev/null || true
	fi
	if passwall_is_active; then
		local _eng="" nid="" phost="" pport="" psni="" _unodes=""
		if [ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || true)" = "1" ]; then
			_eng="passwall2"
			nid=$(uci -q get passwall2.@global[0].node 2>/dev/null | tr -cd 'A-Za-z0-9_.-')
		elif [ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || true)" = "1" ]; then
			_eng="passwall"
			nid=$(uci -q get passwall.@global[0].tcp_node 2>/dev/null | tr -cd 'A-Za-z0-9_.-')
		elif [ -x /etc/init.d/homeproxy ] && pgrep -f "homeproxy|sing-box.*homeproxy" >/dev/null 2>&1; then
			_eng="homeproxy"
			nid=$(uci -q get homeproxy.config.main_node 2>/dev/null | tr -cd 'A-Za-z0-9_.-')
		fi
		if [ -n "$_eng" ] && [ -n "$nid" ]; then
			if [ "$_eng" = "passwall2" ] || [ "$_eng" = "passwall" ]; then
				local _proto=""
				_proto=$(uci -q get "${_eng}.${nid}.protocol" 2>/dev/null || true)
				if [ "$_proto" = "_urltest" ] || [ "$nid" = "dd_vless_urltest" ]; then
					local _ucand="" _upick=""
					for _ucand in $(uci -q get "${_eng}.${nid}.urltest_node" 2>/dev/null); do
						_ucand=$(printf '%s' "$_ucand" | tr -cd 'A-Za-z0-9_.-')
						[ -n "$_ucand" ] || continue
						if [ -n "$(uci -q get "${_eng}.${_ucand}.address" 2>/dev/null || true)" ]; then
							_upick="$_ucand"; break
						fi
					done
					[ -n "$_upick" ] && nid="$_upick" || nid="dd_node_1"
				fi
				phost=$(uci -q get "${_eng}.${nid}.address" 2>/dev/null | tr -cd 'A-Za-z0-9.:_-')
				pport=$(uci -q get "${_eng}.${nid}.port" 2>/dev/null | tr -cd '0-9')
				psni=$(uci -q get "${_eng}.${nid}.tls_serverName" 2>/dev/null | tr -cd 'A-Za-z0-9.:_-')
				[ -z "$psni" ] && psni=$(uci -q get "${_eng}.${nid}.ws_host" 2>/dev/null | tr -cd 'A-Za-z0-9.:_-')
			elif [ "$_eng" = "homeproxy" ]; then
				phost=$(uci -q get "homeproxy.${nid}.address" 2>/dev/null | tr -cd 'A-Za-z0-9.:_-')
				pport=$(uci -q get "homeproxy.${nid}.port" 2>/dev/null | tr -cd '0-9')
				psni=$(uci -q get "homeproxy.${nid}.tls_sni" 2>/dev/null | tr -cd 'A-Za-z0-9.:_-')
				[ -z "$psni" ] && psni=$(uci -q get "homeproxy.${nid}.ws_host" 2>/dev/null | tr -cd 'A-Za-z0-9.:_-')
			fi
			[ -z "$psni" ] && psni="$phost"
		fi
		if [ -n "$phost" ]; then
			printf '%s|%s|%s\n' "$phost" "${pport:-443}" "${psni:-$phost}" > "$PW_PROBE_FILE" 2>/dev/null || true
		else
			rm -f "$PW_PROBE_FILE" 2>/dev/null || true
		fi
	else
		rm -f "$PW_PROBE_FILE" 2>/dev/null || true
	fi
}

_pw_inject_v4_dns_conf() {
	local _d="" _f=""
	for _d in /tmp/dnsmasq.d /tmp/dnsmasq.*.d /tmp/etc/passwall2/acl /tmp/etc/passwall2_tmp/dnsmasq_acl_*; do
		[ -d "$_d" ] || continue
		case "$_d" in
			*/acl)
				for _sd in "$_d"/*; do
					[ -d "$_sd" ] || continue
					_f="${_sd}/99-doanduy-v4.conf"
					printf 'filter-AAAA\n' > "$_f" 2>/dev/null || true
				done
				;;
			*)
				_f="${_d}/99-doanduy-v4.conf"
				printf 'filter-AAAA\n' > "$_f" 2>/dev/null || true
				;;
		esac
	done
}

_pw_remove_v4_dns_conf() {
	rm -f /tmp/dnsmasq.d/99-doanduy-v4.conf /tmp/dnsmasq.*.d/99-doanduy-v4.conf /tmp/etc/passwall2/acl/*/99-doanduy-v4.conf /tmp/etc/passwall2_tmp/dnsmasq_acl_*/99-doanduy-v4.conf 2>/dev/null || true
}

_pw_reload_dns_ra() {
	if [ -f /tmp/doanduy_mesh_node_paused ] || [ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null || true)" = "l2_node" ]; then
		return 0
	fi
	[ -x /etc/init.d/odhcpd ] && /etc/init.d/odhcpd reload >/dev/null 2>&1 || true
	[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
}

_pw_sync_on_locked() {
	# 1. Capture pre-PassWall defaults once (preserve original user baseline across node switches)
	if [ ! -f "$PW_SYNC_SNAP" ]; then
		local s_ad="0" s_cd="0" s_sw="0" s_hw="0" s_ecm="0" s_fa="__unset__" s_ra="__unset__" tmp_s=""
		s_ad=$(tr -cd '01' < /etc/config/adshield_status 2>/dev/null | head -c 1)
		[ -n "$s_ad" ] || s_ad="0"
		[ -s /etc/config/clean_dns.conf ] && s_cd="1"
		[ -s /etc/config/clean_dns.conf ] && cp -p /etc/config/clean_dns.conf "$PW_SYNC_CLEAN_BAK" 2>/dev/null || true
		s_sw=$(uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null || echo 0)
		s_hw=$(uci -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null || echo 0)
		_pw_ecm_active && s_ecm="1"
		s_fa=$(uci -q get dhcp.@dnsmasq[0].filter_aaaa 2>/dev/null || echo __unset__)
		s_ra=$(uci -q get dhcp.lan.ra_default 2>/dev/null || echo __unset__)
		mkdir -p "$(dirname "$PW_SYNC_SNAP")" 2>/dev/null || true
		tmp_s="${PW_SYNC_SNAP}.tmp.$$"
		(
			umask 077
			printf 'SAVED_ADSHIELD=%s\nSAVED_CLEAN_DNS=%s\nSAVED_FLOW_SW=%s\nSAVED_FLOW_HW=%s\nSAVED_ECM=%s\nSAVED_FILTER_AAAA=%s\nSAVED_RA_DEFAULT=%s\n' \
				"$s_ad" "$s_cd" "$s_sw" "$s_hw" "$s_ecm" "$s_fa" "$s_ra" > "$tmp_s" && mv -f "$tmp_s" "$PW_SYNC_SNAP"
		) 2>/dev/null || rm -f "$tmp_s" 2>/dev/null || true
	fi

	# 2. Deconflict AdShield (nft table priority -105 overrides PassWall DNS hijack; DoH blocklist breaks DoH)
	if [ -x /usr/bin/adshield ]; then
		if [ "$(tr -cd '01' < /etc/config/adshield_status 2>/dev/null | head -c 1)" = "1" ] || \
		   { command -v nft >/dev/null 2>&1 && nft list tables 2>/dev/null | grep -qx 'table inet adshield'; }; then
			/usr/bin/adshield off >/dev/null 2>&1 || true
		fi
	elif command -v nft >/dev/null 2>&1; then
		nft delete table inet adshield >/dev/null 2>&1 || true
	fi

	# 3. Deconflict CleanDNS / Watchdog upstream_failover (prevents plaintext DNS leak bypassing 2003->2002)
	_pw_with_lock "$PW_DNS_LOCK" _pw_strip_clean_dns_locked || true

	# 4. Deconflict software/hardware offload, loose RPF for Multi-WAN/Donor, QCA NSS ECM & MTK HNAT (prevents TProxy/Redirect bypass & doubles VLESS speed)
	sysctl -w net.ipv4.conf.all.rp_filter=2 net.ipv4.conf.default.rp_filter=2 >/dev/null 2>&1 || true
	_pw_with_lock "$PW_FW_LOCK" _pw_set_offload_locked 0 0 || true
	if _pw_ecm_active && [ -x /etc/init.d/qca-nss-ecm ]; then
		/etc/init.d/qca-nss-ecm stop >/dev/null 2>&1 || true
	fi
	if [ -w /sys/kernel/debug/hnat/hook_toggle ]; then
		_ht_val=$(cat /sys/kernel/debug/hnat/hook_toggle 2>/dev/null | tr -d ' \t\r\n' | tr 'A-Z' 'a-z')
		case "$_ht_val" in
			*disabled*|0) ;;
			1|*enabled*) echo 0 > /sys/kernel/debug/hnat/hook_toggle 2>/dev/null || true ;;
		esac
	fi

	# 5. Prevent dead cellular IPv6 / Happy-Eyeballs browser stall when ipv6_tproxy=0
	if [ "$(uci -q get passwall2.@global_forwarding[0].ipv6_tproxy 2>/dev/null || echo 0)" != "1" ] && \
	   [ "$(uci -q get passwall.@global_forwarding[0].ipv6_tproxy 2>/dev/null || echo 0)" != "1" ]; then
		local _need_dns_ra_reload=0 _dhcp_op1="" _dhcp_op2=""
		if [ "$(uci -q get dhcp.@dnsmasq[0].filter_aaaa 2>/dev/null || echo 0)" != "1" ]; then
			_dhcp_op1="set @dnsmasq[0].filter_aaaa=1"
			_need_dns_ra_reload=1
		fi
		if [ "$(uci -q get dhcp.lan.ra_default 2>/dev/null || echo 0)" != "0" ]; then
			_dhcp_op2="set lan.ra_default=0"
			_need_dns_ra_reload=1
		fi
		if [ "$_need_dns_ra_reload" = "1" ]; then
			if [ -n "$_dhcp_op1" ] && [ -n "$_dhcp_op2" ]; then
				_pw_tx_commit_pkg dhcp "$_dhcp_op1" "$_dhcp_op2" || true
			elif [ -n "$_dhcp_op1" ]; then
				_pw_tx_commit_pkg dhcp "$_dhcp_op1" || true
			else
				_pw_tx_commit_pkg dhcp "$_dhcp_op2" || true
			fi
		fi
		_pw_inject_v4_dns_conf
		_pw_with_lock "$PW_DNS_LOCK" _pw_reload_dns_ra || true
	fi

	# 6. Enable TCP PMTU blackhole probing for TProxy over 5G/LTE links (mtu 1460)
	command -v sysctl >/dev/null 2>&1 && sysctl -w net.ipv4.tcp_mtu_probing=1 net.ipv4.tcp_base_mss=1024 >/dev/null 2>&1 || true

	_pw_apply_rps
	passwall_sync_runtime_flags
	_pw_ensure_nft_bypass
}

_pw_sync_off_locked() {
	passwall_sync_runtime_flags
	_pw_remove_nft_bypass
	if passwall_is_active; then
		return 0
	fi
	rm -f /var/run/doanduy_mwan/wan_*.tunnel_only 2>/dev/null || true
	local _had_v4_conf=0
	for _v4f in /tmp/dnsmasq.d/99-doanduy-v4.conf /tmp/dnsmasq.*.d/99-doanduy-v4.conf /tmp/etc/passwall2/acl/*/99-doanduy-v4.conf /tmp/etc/passwall2_tmp/dnsmasq_acl_*/99-doanduy-v4.conf /tmp/dnsmasq.d/99-doanduy-pw-v4only.conf; do
		[ -f "$_v4f" ] && { _had_v4_conf=1; break; }
	done
	_pw_remove_v4_dns_conf
	[ -f "$PW_SYNC_SNAP" ] || {
		[ "$_had_v4_conf" = "1" ] && { _pw_with_lock "$PW_DNS_LOCK" _pw_reload_dns_ra || true; }
		return 0
	}

	local s_ad="0" s_cd="0" s_sw="0" s_hw="0" s_ecm="0" s_fa="" s_ra="" has_ttl=0 mwan_on=0 restore_ok=1
	s_ad=$(sed -n 's/^SAVED_ADSHIELD=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '01')
	s_cd=$(sed -n 's/^SAVED_CLEAN_DNS=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '01')
	s_sw=$(sed -n 's/^SAVED_FLOW_SW=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '01')
	s_hw=$(sed -n 's/^SAVED_FLOW_HW=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '01')
	s_ecm=$(sed -n 's/^SAVED_ECM=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '01')
	s_fa=$(sed -n 's/^SAVED_FILTER_AAAA=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '01A-Za-z_')
	s_ra=$(sed -n 's/^SAVED_RA_DEFAULT=//p' "$PW_SYNC_SNAP" 2>/dev/null | head -n 1 | tr -cd '012A-Za-z_')

	[ -f /etc/nftables.d/10-custom-ttl.nft ] || [ -f /etc/nftables.d/99-doanduy-custom-ttl.nft ] && has_ttl=1
	[ "$(uci -q get doanduy_mwan.main.enabled 2>/dev/null || echo 0)" = "1" ] && mwan_on=1

	# 1. Restore AAAA filter & LAN RA default
	local _r_op1="" _r_op2=""
	if [ "$s_fa" = "__unset__" ]; then
		_r_op1="delete @dnsmasq[0].filter_aaaa"
	elif [ -n "$s_fa" ]; then
		_r_op1="set @dnsmasq[0].filter_aaaa=${s_fa}"
	fi
	if [ "$s_ra" = "__unset__" ]; then
		_r_op2="delete lan.ra_default"
	elif [ -n "$s_ra" ]; then
		_r_op2="set lan.ra_default=${s_ra}"
	fi
	if [ -n "$_r_op1" ] && [ -n "$_r_op2" ]; then
		_pw_tx_commit_pkg dhcp "$_r_op1" "$_r_op2" || restore_ok=0
	elif [ -n "$_r_op1" ]; then
		_pw_tx_commit_pkg dhcp "$_r_op1" || restore_ok=0
	elif [ -n "$_r_op2" ]; then
		_pw_tx_commit_pkg dhcp "$_r_op2" || restore_ok=0
	fi

	# 2. Restore CleanDNS first, then AdShield (matching boot order)
	if [ "$s_cd" = "1" ] && [ -x /usr/bin/clean_dns.sh ]; then
		if [ ! -s /etc/config/clean_dns.conf ] && [ -s "$PW_SYNC_CLEAN_BAK" ]; then
			cp -p "$PW_SYNC_CLEAN_BAK" /etc/config/clean_dns.conf 2>/dev/null || true
		fi
		/usr/bin/clean_dns.sh restore_boot >/dev/null 2>&1 || /usr/bin/clean_dns.sh on >/dev/null 2>&1 || restore_ok=0
	fi
	if [ "$s_ad" = "1" ] && [ -x /usr/bin/adshield ]; then
		/usr/bin/adshield on >/dev/null 2>&1 || restore_ok=0
	fi

	# 3. Restore ECM & fw4 flow offload only when safe (respecting MWAN ownership & Custom TTL)
	if [ "$s_ecm" = "1" ] && [ "$has_ttl" = "0" ] && [ "$mwan_on" = "0" ] && [ -x /etc/init.d/qca-nss-ecm ]; then
		/etc/init.d/qca-nss-ecm start >/dev/null 2>&1 || true
	fi
	if [ "$s_sw" = "1" ] && [ "$mwan_on" = "0" ] && [ "$has_ttl" = "0" ] && ! _pw_ecm_active; then
		_pw_with_lock "$PW_FW_LOCK" _pw_set_offload_locked 1 "${s_hw:-0}" || restore_ok=0
	fi

	_pw_with_lock "$PW_DNS_LOCK" _pw_reload_dns_ra || true
	[ "$restore_ok" = "1" ] && rm -f "$PW_SYNC_SNAP" "$PW_SYNC_CLEAN_BAK" 2>/dev/null || true
}

passwall_sync_on() {
	_pw_with_lock "$PW_SYNC_LOCK" _pw_sync_on_locked
}

passwall_sync_off() {
	_pw_with_lock "$PW_SYNC_LOCK" _pw_sync_off_locked
}

_pw_sync_flags_locked() {
	passwall_sync_runtime_flags
	if passwall_is_active; then
		_pw_ensure_nft_bypass
		if [ "$(uci -q get passwall2.@global_forwarding[0].ipv6_tproxy 2>/dev/null || echo 0)" != "1" ] && \
		   [ "$(uci -q get passwall.@global_forwarding[0].ipv6_tproxy 2>/dev/null || echo 0)" != "1" ]; then
			_pw_inject_v4_dns_conf
		fi
	fi
}

_pw_with_lock_nowait() {
	local lf="$1"; shift
	mkdir -p "$(dirname "$lf")" 2>/dev/null || true
	(
		if command -v flock >/dev/null 2>&1; then
			flock -x -n 9 2>/dev/null || return 1
		fi
		"$@"
	) 9>"$lf"
}

case "${1:-}" in
	on|enable|start) passwall_sync_on ;;
	off|disable|stop) passwall_sync_off ;;
	off_nowait) _pw_with_lock_nowait "$PW_SYNC_LOCK" _pw_sync_off_locked ;;
	flags) _pw_with_lock "$PW_SYNC_LOCK" _pw_sync_flags_locked ;;
	flags_nowait) _pw_with_lock_nowait "$PW_SYNC_LOCK" _pw_sync_flags_locked ;;
esac
