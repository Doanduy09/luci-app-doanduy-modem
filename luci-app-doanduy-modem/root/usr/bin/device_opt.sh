#!/bin/sh
# [VERIFIED-GOLDEN: part4-ram-soc-device-optimizer | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Hardware-Universal Device Optimizer (RAM-Tier + SoC-Aware + Safe Rollback)
. "${DOANDUY_JSHN_SH:-/usr/share/libubox/jshn.sh}"

OPT_CONF="${OPT_CONF:-/etc/sysctl.d/99-zz-doanduy-opt.conf}"
LEGACY_CONF="${LEGACY_CONF:-/etc/sysctl.d/99-doanduy-opt.conf}"
LEGACY_BEAST_CONF="${LEGACY_BEAST_CONF:-/etc/sysctl.d/99-ram-beast-net.conf}"
FIREWALL_INIT="${DOANDUY_FIREWALL_INIT:-/etc/init.d/firewall}"
FIREWALL_LOCK="${DOANDUY_FIREWALL_LOCK:-/var/lock/doanduy_firewall.lock}"
OPT_LOCK="${DOANDUY_OPT_LOCK:-/var/lock/doanduy_device_opt.lock}"
HOTPLUG_RPS_LOCK="${DOANDUY_HOTPLUG_RPS_LOCK:-/var/lock/mtk_smp_hotplug.lock}"

mwan_owns_offload() {
	[ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null | tr -d ' \r\n')" = "l2_node" ] && return 1
	[ "$(uci -q get doanduy_mwan.main.enabled 2>/dev/null)" = "1" ] || \
	[ "$(uci -q get doanduy_mwan.main.flow_owned 2>/dev/null)" = "1" ]
}

_opt_tx_commit_pkg() {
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

with_opt_lock() {
	local _take_hp="$1"; shift
	command -v flock >/dev/null 2>&1 || return 75
	mkdir -p "$(dirname "$OPT_LOCK")" "$(dirname "$HOTPLUG_RPS_LOCK")" 2>/dev/null || return 75
	if [ "$_take_hp" = "1" ]; then
		( : >> "$HOTPLUG_RPS_LOCK" ) 2>/dev/null || return 75
	fi
	( : >> "$OPT_LOCK" ) 2>/dev/null || return 75
	local _rc=0 _ran=""
	_ran=$(mktemp /tmp/.dd_opt_lk.XXXXXX 2>/dev/null || true)
	[ -n "$_ran" ] && [ -f "$_ran" ] || return 75
	if [ "$_take_hp" = "1" ]; then
		(
			flock -x 6 2>/dev/null || exit 75
			(
				flock -x 8 2>/dev/null || exit 75
				printf '1' > "$_ran" 2>/dev/null || exit 75
				"$@"
			) 8>>"$OPT_LOCK"
		) 6>>"$HOTPLUG_RPS_LOCK" || _rc=$?
	else
		(
			flock -x 8 2>/dev/null || exit 75
			printf '1' > "$_ran" 2>/dev/null || exit 75
			"$@"
		) 8>>"$OPT_LOCK" || _rc=$?
	fi
	if [ ! -s "$_ran" ]; then
		rm -f "$_ran" 2>/dev/null || true
		return 75
	fi
	rm -f "$_ran" 2>/dev/null || true
	return "$_rc"
}

with_firewall_lock() {
	mkdir -p "$(dirname "$FIREWALL_LOCK")" 2>/dev/null || true
	(
		exec 9>"$FIREWALL_LOCK"
		if command -v flock >/dev/null 2>&1; then
			_fl_i=0
			while ! flock -x -n 9 2>/dev/null; do
				_fl_i=$((_fl_i + 1))
				[ "$_fl_i" -ge 15 ] && exit 75
				sleep 1
			done
		fi
		"$@"
	)
}

# [VERIFIED-GOLDEN: r195-ttyd-lan-bind-guard | 2026-12-18 | DO NOT MODIFY UNLESS TARGETED]
# Re-bind ttyd strictly to LAN (-i br-lan) if early boot started ttyd on 0.0.0.0:7681 before netifd resolved @lan
ensure_ttyd_lan_bound() {
	[ -x /etc/init.d/ttyd ] && [ -d /sys/class/net/br-lan ] || return 0
	local _ifc="" _tp="" _unbound=0 _tf=""
	_ifc=$(uci -q get ttyd.@ttyd[0].interface 2>/dev/null || true)
	case "$_ifc" in lan|@lan|br-lan) ;; *) return 0 ;; esac
	for _tp in $(pidof ttyd 2>/dev/null || true); do
		[ -r "/proc/${_tp}/cmdline" ] || continue
		if ! tr '\000' ' ' < "/proc/${_tp}/cmdline" 2>/dev/null | grep -qE '(^| )(-i|--interface)( |=)'; then
			_unbound=1
			break
		fi
	done
	[ "$_unbound" = "1" ] || return 0
	# Never kill an active Web Terminal session (ESTABLISHED=01 on port 7681 = :1E01)
	for _tf in /proc/net/tcp /proc/net/tcp6; do
		[ -r "$_tf" ] || continue
		if awk 'NR>1 && $4=="01" && toupper($2) ~ /:1E01$/ { found=1; exit } END { exit !found }' "$_tf" 2>/dev/null; then
			return 0
		fi
	done
	( /etc/init.d/ttyd restart ) </dev/null >/dev/null 2>&1 6>&- 8>&- 9>&- &
	return 0
}
# Reclaim 2-13MB RAM by unloading unused batman_adv module & stopping conflicting easymesh/dawn services
purge_legacy_mesh_bloat() {
	local _svc=""
	for _svc in easymesh dawn prplmesh; do
		if [ -x "/etc/init.d/${_svc}" ]; then
			"/etc/init.d/${_svc}" stop >/dev/null 2>&1 || true
			"/etc/init.d/${_svc}" disable >/dev/null 2>&1 || true
		fi
	done
	rm -f /etc/modules.d/*batman* /etc/modules-boot.d/*batman* 2>/dev/null || true
	if grep -q '^batman_adv ' /proc/modules 2>/dev/null; then
		if ! ls -d /sys/class/net/bat* >/dev/null 2>&1; then
			rmmod batman_adv >/dev/null 2>&1 || true
		fi
	fi
	return 0
}
# [/VERIFIED-GOLDEN]

# Transactional offload update under shared firewall lock: isolated UCI commit + verified reload + exact prior-option rollback
update_offload_locked() {
	local want_sw="$1" want_hw="$2" check_only_changed="${3:-0}"
	local prev_sw prev_hw tx_dir rb_dir changed=0
	prev_sw=$(uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null || printf '__unset__')
	prev_hw=$(uci -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null || printf '__unset__')
	if [ "$check_only_changed" = "1" ]; then
		if [ -n "$want_sw" ] && [ "$prev_sw" != "$want_sw" ]; then changed=1; fi
		if [ -n "$want_hw" ] && [ "$prev_hw" != "$want_hw" ]; then changed=1; fi
		[ "$changed" = "1" ] || return 0
	fi
	tx_dir=$(mktemp -d /tmp/dd_opt_fw.XXXXXX 2>/dev/null || true)
	[ -n "$tx_dir" ] && [ -d "$tx_dir" ] || return 1
	[ -n "$want_sw" ] && uci -t "$tx_dir" -q set "firewall.@defaults[0].flow_offloading=${want_sw}"
	[ -n "$want_hw" ] && uci -t "$tx_dir" -q set "firewall.@defaults[0].flow_offloading_hw=${want_hw}"
	if ! uci -t "$tx_dir" commit firewall 2>/dev/null; then
		rm -rf "$tx_dir" 2>/dev/null || true
		return 1
	fi
	rm -rf "$tx_dir" 2>/dev/null || true
	if ! "$FIREWALL_INIT" reload 6>&- 8>&- 9>&- >/dev/null 2>&1; then
		rb_dir=$(mktemp -d /tmp/dd_opt_rb.XXXXXX 2>/dev/null || true)
		if [ -n "$rb_dir" ] && [ -d "$rb_dir" ]; then
			if [ "$prev_sw" = "__unset__" ]; then
				uci -t "$rb_dir" -q delete firewall.@defaults[0].flow_offloading 2>/dev/null || true
			else
				uci -t "$rb_dir" -q set "firewall.@defaults[0].flow_offloading=${prev_sw}" 2>/dev/null || true
			fi
			if [ "$prev_hw" = "__unset__" ]; then
				uci -t "$rb_dir" -q delete firewall.@defaults[0].flow_offloading_hw 2>/dev/null || true
			else
				uci -t "$rb_dir" -q set "firewall.@defaults[0].flow_offloading_hw=${prev_hw}" 2>/dev/null || true
			fi
			uci -t "$rb_dir" commit firewall 2>/dev/null || true
			rm -rf "$rb_dir" 2>/dev/null || true
			"$FIREWALL_INIT" reload 6>&- 8>&- 9>&- >/dev/null 2>&1 || true
		fi
		return 1
	fi
	return 0
}

detect_hw() {
	HW_MODEL=$(cat /tmp/sysinfo/model 2>/dev/null || uname -n)
	HW_ARCH=$(uname -m 2>/dev/null)
	HW_CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)
	[ "$HW_CORES" -ge 1 ] 2>/dev/null || HW_CORES=1
	MEM_KB=$(awk '/MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 262144)
	MEM_FREE_KB=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || awk '/MemFree:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
	MEM_MB=$((MEM_KB / 1024))
	MEM_AVAIL_MB=$((MEM_FREE_KB / 1024))
	FLASH_AVAIL=$(df -h /overlay 2>/dev/null | awk 'NR==2 {print $4 " / " $2 " (" $5 " used)"}')
	[ -n "$FLASH_AVAIL" ] || FLASH_AVAIL="N/A"

	local dt_compat=""
	if [ -r /proc/device-tree/compatible ]; then
		dt_compat=$(tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null || true)
	elif [ -r /sys/firmware/devicetree/base/compatible ]; then
		dt_compat=$(tr '\0' ' ' < /sys/firmware/devicetree/base/compatible 2>/dev/null || true)
	fi

	local _r="${DOANDUY_OPT_ROOT:-}" _off_cls="unknown"
	if [ -r /usr/lib/doanduy_offload.sh ]; then
		. /usr/lib/doanduy_offload.sh
		_off_cls=$(DOANDUY_OFFLOAD_ROOT="${_r:-${DOANDUY_OFFLOAD_ROOT:-}}" doanduy_detect_offload_class)
	fi

	SOC_TYPE="generic"
	SOC_LABEL="Generic Embedded ($HW_ARCH)"
	if [ "$_off_cls" = "qca_nss" ]; then
		SOC_TYPE="qualcomm_ipq_nss"
		SOC_LABEL="Qualcomm IPQ (NSS Hardware Offload)"
	elif [ "$_off_cls" = "mtk_vendor_hnat" ]; then
		SOC_TYPE="mediatek_mtwifi_hnat"
		SOC_LABEL="MediaTek Filogic (mt_wifi + Native HNAT/WED)"
	elif [ "$_off_cls" = "qcom_ppe" ]; then
		SOC_TYPE="qualcomm_ppe"
		SOC_LABEL="Qualcomm IPQ Wi-Fi 7 (PPE Hardware Offload)"
	elif [ "$_off_cls" = "airoha_ppe" ]; then
		SOC_TYPE="airoha_ppe"
		SOC_LABEL="Airoha EN75xx/AN758x (PPE Hardware Offload)"
	elif [ "$_off_cls" = "mtk_ppe" ]; then
		if echo "$dt_compat" | grep -qiE '(^|[ ,])mediatek,mt7621|mt7621-soc'; then
			SOC_TYPE="mediatek_mt7621"
			SOC_LABEL="MediaTek MT7621 (PPE Hardware Offload)"
		elif echo "$dt_compat" | grep -qiE '(^|[ ,])mediatek,mt7622'; then
			SOC_TYPE="mediatek_filogic"
			SOC_LABEL="MediaTek MT7622 (PPE/WED Hardware Offload)"
		else
			SOC_TYPE="mediatek_filogic"
			SOC_LABEL="MediaTek Filogic (mt76 + PPE HNAT/WED)"
		fi
	elif echo "$dt_compat" | grep -qi 'rockchip'; then
		SOC_TYPE="rockchip_armv8"
		SOC_LABEL="Rockchip ARMv8 (Multi-Core)"
	elif echo "$HW_ARCH" | grep -qE 'x86_64|i[3-6]86'; then
		SOC_TYPE="x86_64"
		SOC_LABEL="x86_64 Soft-Router / VM"
	elif echo "$dt_compat" | grep -qiE 'ipq807|ipq60|ipq50|ipq53|ipq95|ipq40|qcom|qualcomm' || grep -qiE 'ipq807|ipq60|ipq40|qcom|qualcomm' /proc/cpuinfo 2>/dev/null; then
		SOC_TYPE="qualcomm_ipq_mainline"
		SOC_LABEL="Qualcomm IPQ (Mainline SW Offload)"
	fi

	if [ "$MEM_MB" -le 128 ]; then
		RAM_TIER="Ultra-Low-RAM (<=128MB)"
		CFG_CONNTRACK=8192; CFG_BUF=262144; CFG_RDEF=131072; CFG_MINFREE=2048; CFG_SWAP=10
		CFG_BACKLOG=1000; CFG_SOMAX=512
	elif [ "$MEM_MB" -le 256 ]; then
		RAM_TIER="Low-RAM (129-256MB)"
		CFG_CONNTRACK=16384; CFG_BUF=1048576; CFG_RDEF=131072; CFG_MINFREE=4096; CFG_SWAP=10
		CFG_BACKLOG=2000; CFG_SOMAX=1024
	elif [ "$MEM_MB" -le 768 ]; then
		RAM_TIER="Mid-Tier (256-768MB)"
		CFG_CONNTRACK=65536; CFG_BUF=4194304; CFG_RDEF=262144; CFG_MINFREE=8192; CFG_SWAP=20
		CFG_BACKLOG=16384; CFG_SOMAX=8192
	elif [ "$MEM_MB" -ge 2048 ] && { [ "$SOC_TYPE" = "x86_64" ] || [ "$SOC_TYPE" = "rockchip_armv8" ]; }; then
		RAM_TIER="Workstation/SBC (>=2GB)"
		CFG_CONNTRACK=262144; CFG_BUF=16777216; CFG_RDEF=262144; CFG_MINFREE=32768; CFG_SWAP=10
		CFG_BACKLOG=16384; CFG_SOMAX=8192
	elif [ "$MEM_MB" -lt 1024 ]; then
		RAM_TIER="High-Tier (1GB Class)"
		CFG_CONNTRACK=131072; CFG_BUF=8388608; CFG_RDEF=262144; CFG_MINFREE=16384; CFG_SWAP=30
		CFG_BACKLOG=16384; CFG_SOMAX=8192
	else
		RAM_TIER="High-Tier (>=1GB)"
		CFG_CONNTRACK=131072; CFG_BUF=8388608; CFG_RDEF=262144; CFG_MINFREE=16384; CFG_SWAP=30
		CFG_BACKLOG=16384; CFG_SOMAX=8192
	fi

	TEMP_C=""
	for tf in /sys/class/thermal/thermal_zone*/temp; do
		[ -r "$tf" ] || continue
		t=$(cat "$tf" 2>/dev/null | tr -cd '0-9')
		[ -n "$t" ] || continue
		[ "$t" -gt 1000 ] && t=$((t / 1000))
		[ "$t" -ge 10 ] && [ "$t" -le 125 ] && { [ -z "$TEMP_C" ] || [ "$t" -gt "$TEMP_C" ]; } && TEMP_C="$t"
	done

	THERMAL_GUARD_ACTIVE=0
	_tg_flag="${_r}/var/run/doanduy_thermal_guard"
	if { [ "$SOC_TYPE" = "mediatek_filogic" ] || [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ]; } && [ "${HW_CORES:-4}" -le 2 ]; then
		if [ "$MEM_MB" -gt 256 ] && [ "$MEM_MB" -le 768 ]; then
			CFG_CONNTRACK=32768; CFG_BACKLOG=4096; CFG_SOMAX=2048
		fi
		if [ -n "${TEMP_C:-}" ] && { [ "${TEMP_C:-0}" -ge 68 ] || { [ -f "$_tg_flag" ] && [ "${TEMP_C:-0}" -ge 63 ]; }; } 2>/dev/null; then
			THERMAL_GUARD_ACTIVE=1
			[ "${CFG_BUF:-0}" -gt 2097152 ] && CFG_BUF=2097152
			mkdir -p "${_r}/var/run" 2>/dev/null || true
			: > "$_tg_flag" 2>/dev/null || true
		elif [ -n "${TEMP_C:-}" ] && [ "${TEMP_C:-0}" -lt 63 ] 2>/dev/null; then
			rm -f "$_tg_flag" 2>/dev/null || true
		fi
	fi

	TCP_CC=$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || echo "cubic")
	AVAIL_CC=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || echo "cubic")
	FLOW_SW=$(uci -q get firewall.@defaults[0].flow_offloading || echo 0)
	FLOW_HW=$(uci -q get firewall.@defaults[0].flow_offloading_hw || echo 0)
	NSS_ECM_LOADED=0
	NSS_ECM_ON=0
	if [ -d "${_r}/sys/module/ecm" ] || { [ -z "$_r" ] && command -v lsmod >/dev/null 2>&1 && lsmod 2>/dev/null | grep -qE '^ecm([[:space:]]|$)'; }; then
		NSS_ECM_LOADED=1
	elif [ ! -d "${_r}/sys/module" ] && [ -d "${_r}/sys/kernel/debug/ecm" ]; then
		NSS_ECM_LOADED=1
	fi
	if [ "$NSS_ECM_LOADED" = "1" ]; then
		NSS_ECM_ON=1
		if [ -r "${_r}/sys/kernel/debug/ecm/front_end_ipv4_stop" ]; then
			[ "$(tr -d ' \t\r\n' < "${_r}/sys/kernel/debug/ecm/front_end_ipv4_stop" 2>/dev/null || echo 0)" = "1" ] && NSS_ECM_ON=0
		fi
	fi
	MTK_HNAT_ON=0
	MTK_HNAT_EXPLICIT_OFF=0
	if [ -r "${_r}/sys/kernel/debug/hnat/hook_toggle" ]; then
		_ht_raw=$(tr 'A-Z' 'a-z' < "${_r}/sys/kernel/debug/hnat/hook_toggle" 2>/dev/null | tr -d ' \t\r\n')
		case "$_ht_raw" in
			*enabled*|1|on|true) MTK_HNAT_ON=1 ;;
			*disabled*|0|off|false) MTK_HNAT_EXPLICIT_OFF=1 ;;
		esac
	elif [ -d "${_r}/sys/kernel/debug/hnat" ] || [ -d "${_r}/sys/kernel/debug/mtkhnat" ] || [ -d "${_r}/sys/module/mtkhnat" ] || [ -d "${_r}/sys/module/mediatek_hnat" ] || [ -d "${_r}/sys/module/mtk_hnat" ]; then
		MTK_HNAT_ON=1
	fi
	ATH11K_NSS_ON=0
	[ -r "${_r}/sys/module/ath11k/parameters/nss_offload" ] && [ "$(tr -d ' \t\r\n' < "${_r}/sys/module/ath11k/parameters/nss_offload" 2>/dev/null)" = "1" ] && ATH11K_NSS_ON=1
	NSS_REDIRECT_ON=0
	[ -r "${_r}/proc/sys/dev/nss/general/redirect" ] && [ "$(tr -d ' \t\r\n' < "${_r}/proc/sys/dev/nss/general/redirect" 2>/dev/null)" = "1" ] && NSS_REDIRECT_ON=1
	OFFLOAD_MODE="cpu"
	if [ "$NSS_ECM_ON" = "1" ]; then
		OFFLOAD_MODE="nss_ecm"
	elif [ "$MTK_HNAT_ON" = "1" ]; then
		OFFLOAD_MODE="mtk_hnat"
	elif [ "$FLOW_HW" = "1" ] && [ "$FLOW_SW" = "1" ]; then
		OFFLOAD_MODE="fw4_hw_sw"
	elif [ "$FLOW_SW" = "1" ]; then
		OFFLOAD_MODE="fw4_sw"
	elif [ "$FLOW_HW" = "1" ]; then
		OFFLOAD_MODE="fw4_hw"
	fi
	_opt_read_uint() {
		[ -r "$1" ] || return 1
		awk 'match($0, /[0-9]+/){print substr($0, RSTART, RLENGTH); exit}' "$1" 2>/dev/null
	}
	HW_ACCEL_ACTIVE=0
	HW_ACCEL_PPE_NUM=0
	HW_ACCEL_FLOWS=0
	HW_ACCEL_FLOWS_KNOWN=0
	HW_ACCEL_EXT_DEVS=""
	HW_ACCEL_ENGINE="CPU Software Path"
	ECM_IPV4_EN=0
	ECM_IPV6_EN=0
	ECM_IPV4_STATE="unknown"
	ECM_IPV6_STATE="unknown"
	ECM_ACCEL_V4=-1
	ECM_ACCEL_V6=-1
	ECM_CONN_CNT=-1
	WAN_DRIVER=""
	WAN_RPS_MASK=""
	WAN_ACCEL_STATE="unavailable"
	local _wed_ver="" _wed_on=0 _wo_alive=0 _f4=0 _f6=0 _e1=""
	if [ "$MTK_HNAT_ON" = "1" ]; then
		HW_ACCEL_ACTIVE=1
		HW_ACCEL_ENGINE="MediaTek HNAT"
		if [ -r "${_r}/proc/warp_ctrl/warp0/wed" ]; then
			_wed_ver=$(awk '/WED_VERSION:/{print $2; exit}' "${_r}/proc/warp_ctrl/warp0/wed" 2>/dev/null | tr -cd '0-9.')
			[ -n "$_wed_ver" ] && _wed_on=1
		fi
		if [ "$_wed_on" -eq 0 ] && command -v doanduy_read_wed_state >/dev/null 2>&1; then
			[ "$(DOANDUY_OFFLOAD_ROOT="${_r:-${DOANDUY_OFFLOAD_ROOT:-}}" doanduy_read_wed_state 2>/dev/null || true)" = "Y" ] && _wed_on=1
		fi
		[ "$_wed_on" -eq 1 ] && HW_ACCEL_ENGINE="${HW_ACCEL_ENGINE} + WED${_wed_ver:+ v${_wed_ver}}"
		if [ -r "${_r}/proc/warp_ctrl/warp0/wo" ] && grep -q 'WO MCU status: Alive' "${_r}/proc/warp_ctrl/warp0/wo" 2>/dev/null; then
			_wo_alive=1
			HW_ACCEL_ENGINE="${HW_ACCEL_ENGINE} (WO Alive)"
		fi
		if [ -r "${_r}/sys/kernel/debug/hnat/hnat_stats" ]; then
			HW_ACCEL_PPE_NUM=$(sed -n 's/.*PPE num=\([0-9][0-9]*\).*/\1/p' "${_r}/sys/kernel/debug/hnat/hnat_stats" 2>/dev/null | head -n 1)
			if grep -qE 'BIND state num=[0-9]+' "${_r}/sys/kernel/debug/hnat/hnat_stats" 2>/dev/null; then
				HW_ACCEL_FLOWS_KNOWN=1
				HW_ACCEL_FLOWS=$(awk '{ if (match($0, /BIND state num=[0-9]+/)) { s=substr($0, RSTART+15, RLENGTH-15); sum += s+0 } } END { print sum+0 }' "${_r}/sys/kernel/debug/hnat/hnat_stats" 2>/dev/null || echo 0)
			fi
		fi
		if [ -r "${_r}/sys/kernel/debug/hnat/external_interface" ]; then
			HW_ACCEL_EXT_DEVS=$(awk -F'= ' '/ext devices/{split($2,a," "); if (a[1]!="") out=(out==""?a[1]:out ", " a[1])} END{print out}' "${_r}/sys/kernel/debug/hnat/external_interface" 2>/dev/null || true)
		fi
	elif [ -f "${_r}/tmp/run/doanduy_mtk_hnat/inhibited" ]; then
		HW_ACCEL_ENGINE="MediaTek HNAT (Tạm nhường Multi-WAN / Mesh Tunnel)"
	elif [ "$NSS_ECM_LOADED" = "1" ]; then
		local _fe4="" _fe6="" _cc_raw=""
		if [ -r "${_r}/sys/kernel/debug/ecm/front_end_ipv4_stop" ]; then
			_fe4=$(_opt_read_uint "${_r}/sys/kernel/debug/ecm/front_end_ipv4_stop" || true)
			case "$_fe4" in 0) ECM_IPV4_EN=1; ECM_IPV4_STATE="enabled" ;; 1) ECM_IPV4_EN=0; ECM_IPV4_STATE="stopped" ;; esac
		fi
		if [ -r "${_r}/sys/kernel/debug/ecm/front_end_ipv6_stop" ]; then
			_fe6=$(_opt_read_uint "${_r}/sys/kernel/debug/ecm/front_end_ipv6_stop" || true)
			case "$_fe6" in 0) ECM_IPV6_EN=1; ECM_IPV6_STATE="enabled" ;; 1) ECM_IPV6_EN=0; ECM_IPV6_STATE="stopped" ;; esac
		fi
		_f4=$(_opt_read_uint "${_r}/sys/kernel/debug/ecm/ecm_nss_ipv4/accelerated_count" || true)
		[ -n "$_f4" ] && ECM_ACCEL_V4="$_f4"
		_f6=$(_opt_read_uint "${_r}/sys/kernel/debug/ecm/ecm_nss_ipv6/accelerated_count" || true)
		[ -n "$_f6" ] && ECM_ACCEL_V6="$_f6"
		if [ -r "${_r}/sys/kernel/debug/ecm/ecm_db/connection_count" ]; then
			_cc_raw=$(_opt_read_uint "${_r}/sys/kernel/debug/ecm/ecm_db/connection_count" || true)
			[ -n "$_cc_raw" ] && ECM_CONN_CNT="$_cc_raw"
		elif [ -r "${_r}/sys/kernel/debug/ecm/ecm_db/connection_count_simple" ]; then
			_cc_raw=$(awk '{for(i=1;i<=NF;i++) if($i=="total" && (i+1)<=NF && $(i+1) ~ /^[0-9]+$/){print $(i+1); exit}}' "${_r}/sys/kernel/debug/ecm/ecm_db/connection_count_simple" 2>/dev/null || true)
			[ -n "$_cc_raw" ] && ECM_CONN_CNT="$_cc_raw"
		fi
		if [ "$NSS_ECM_ON" = "1" ]; then
			HW_ACCEL_ACTIVE=1
			HW_ACCEL_ENGINE="Qualcomm NSS + ECM"
			[ "$ATH11K_NSS_ON" = "1" ] && HW_ACCEL_ENGINE="${HW_ACCEL_ENGINE} (Wi-Fi NSS)"
			if [ "$ECM_ACCEL_V4" -ge 0 ] || [ "$ECM_ACCEL_V6" -ge 0 ]; then
				HW_ACCEL_FLOWS_KNOWN=1
				HW_ACCEL_FLOWS=$(( $([ "$ECM_ACCEL_V4" -ge 0 ] && echo "$ECM_ACCEL_V4" || echo 0) + $([ "$ECM_ACCEL_V6" -ge 0 ] && echo "$ECM_ACCEL_V6" || echo 0) ))
			fi
		elif [ "$ECM_IPV6_STATE" = "enabled" ]; then
			HW_ACCEL_ACTIVE=1
			HW_ACCEL_ENGINE="Qualcomm NSS + ECM (IPv6 Bật • IPv4 Tạm nhường)"
			if [ "$ECM_ACCEL_V4" -ge 0 ] || [ "$ECM_ACCEL_V6" -ge 0 ]; then
				HW_ACCEL_FLOWS_KNOWN=1
				HW_ACCEL_FLOWS=$(( $([ "$ECM_ACCEL_V4" -ge 0 ] && echo "$ECM_ACCEL_V4" || echo 0) + $([ "$ECM_ACCEL_V6" -ge 0 ] && echo "$ECM_ACCEL_V6" || echo 0) ))
			fi
		else
			HW_ACCEL_ACTIVE=0
			WAN_ACCEL_STATE="paused"
			if [ "$ATH11K_NSS_ON" = "1" ] && [ "$NSS_REDIRECT_ON" = "1" ]; then
				HW_ACCEL_ENGINE="Qualcomm NSS (Wi-Fi NSS Bật • ECM Tạm nhường Multi-WAN)"
			else
				HW_ACCEL_ENGINE="Qualcomm NSS + ECM (Tạm nhường Multi-WAN)"
			fi
		fi
		if [ "$HW_ACCEL_ACTIVE" = "1" ] && [ -z "$_r" ] && [ -x /sbin/cpuusage ]; then
			_e1=$(/sbin/cpuusage 2>/dev/null | head -n 1 | tr -cd 'A-Za-z0-9% :,./_-')
			[ -n "$_e1" ] && HW_ACCEL_EXT_DEVS="$_e1"
		fi
	elif [ "$FLOW_HW" = "1" ] || [ "$FLOW_SW" = "1" ]; then
		HW_ACCEL_ACTIVE=1
		if [ "$SOC_TYPE" = "qualcomm_ppe" ] && [ "$FLOW_HW" = "1" ]; then
			HW_ACCEL_ENGINE="Qualcomm PPE Hardware Offload"
		elif [ "$FLOW_HW" = "1" ]; then
			HW_ACCEL_ENGINE="Hardware PPE Flow Offload"
			if command -v doanduy_read_wed_state >/dev/null 2>&1 && [ "$(DOANDUY_OFFLOAD_ROOT="${_r:-${DOANDUY_OFFLOAD_ROOT:-}}" doanduy_read_wed_state 2>/dev/null || true)" = "Y" ]; then
				HW_ACCEL_ENGINE="${HW_ACCEL_ENGINE} + WED"
			fi
		else
			HW_ACCEL_ENGINE="Software Flow Offload (fw4)"
		fi
		if [ "$FLOW_HW" = "1" ] && [ -r "${_r}/sys/kernel/debug/mtk_ppe/bind" ]; then
			HW_ACCEL_FLOWS_KNOWN=1
			HW_ACCEL_FLOWS=$(awk '/BND/{c++} END{print c+0}' "${_r}/sys/kernel/debug/mtk_ppe/bind" 2>/dev/null || echo 0)
		elif [ -r "${_r}/proc/net/nf_conntrack" ]; then
			HW_ACCEL_FLOWS_KNOWN=1
			HW_ACCEL_FLOWS=$(awk '/\[OFFLOAD\]/{c++} END{print c+0}' "${_r}/proc/net/nf_conntrack" 2>/dev/null || echo 0)
		fi
	fi
	# Global ECM/PPE counts never prove WAN-specific acceleration when >0; report "zero" ONLY when all readable/active families read 0.
	if [ "$NSS_ECM_ON" = "1" ] || { [ "$NSS_ECM_LOADED" = "1" ] && [ "$ECM_IPV6_STATE" = "enabled" ]; }; then
		local _v4_zero=0 _v6_zero=0
		{ [ "$ECM_ACCEL_V4" -eq 0 ] || { [ "$ECM_IPV4_STATE" = "stopped" ] && [ "$ECM_ACCEL_V4" -lt 0 ]; }; } && _v4_zero=1
		{ [ "$ECM_ACCEL_V6" -eq 0 ] || { [ "$ECM_IPV6_STATE" = "stopped" ] && [ "$ECM_ACCEL_V6" -lt 0 ]; }; } && _v6_zero=1
		if [ "$_v4_zero" = "1" ] && [ "$_v6_zero" = "1" ] && [ "$HW_ACCEL_FLOWS_KNOWN" = "1" ] && [ "$HW_ACCEL_FLOWS" -eq 0 ]; then
			WAN_ACCEL_STATE="zero"
		else
			WAN_ACCEL_STATE="unknown"
		fi
	elif [ "$MTK_HNAT_ON" = "1" ]; then
		if [ "$HW_ACCEL_FLOWS_KNOWN" = "1" ] && [ "$HW_ACCEL_FLOWS" -eq 0 ]; then
			WAN_ACCEL_STATE="zero"
		else
			WAN_ACCEL_STATE="unknown"
		fi
	elif [ -f "${_r}/tmp/run/doanduy_mtk_hnat/inhibited" ]; then
		WAN_ACCEL_STATE="paused"
	fi
	local _wdev_opt="" _w_if="" _w_st="" _w_up="" _qf="" _rm="" _rps_list=""
	if [ -n "$_r" ] && [ -r "${_r}/tmp/opt_wan_dev" ]; then
		_wdev_opt=$(tr -d ' \t\r\n' < "${_r}/tmp/opt_wan_dev" 2>/dev/null || true)
	elif [ -z "$_r" ]; then
		_wdev_opt=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}' || true)
		[ -n "$_wdev_opt" ] || _wdev_opt=$(ip -6 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}' || true)
		if [ -z "$_wdev_opt" ] || [ ! -d "/sys/class/net/${_wdev_opt}" ]; then
			_wdev_opt=""
			for _w_if in duydoan_5g wan; do
				_w_st=$(ifstatus "$_w_if" 2>/dev/null || true)
				_w_up=$(printf '%s' "$_w_st" | jsonfilter -e '@.up' 2>/dev/null | head -n 1 || true)
				[ "$_w_up" = "true" ] || continue
				_wdev_opt=$(printf '%s' "$_w_st" | jsonfilter -e '@.l3_device' 2>/dev/null | head -n 1 || true)
				[ -n "$_wdev_opt" ] && [ -d "/sys/class/net/${_wdev_opt}" ] && break
				_wdev_opt=""
			done
		fi
	fi
	if [ -n "$_wdev_opt" ]; then
		if [ -r "${_r}/sys/class/net/${_wdev_opt}/device/uevent" ]; then
			WAN_DRIVER=$(sed -n 's/^DRIVER=//p' "${_r}/sys/class/net/${_wdev_opt}/device/uevent" 2>/dev/null | head -n 1 | tr -cd 'A-Za-z0-9_-')
		fi
		for _qf in "${_r}/sys/class/net/${_wdev_opt}/queues"/rx-*/rps_cpus; do
			[ -r "$_qf" ] || continue
			_rm=$(tr -d ' \t\r\n' < "$_qf" 2>/dev/null | tr -cd '0-9a-fA-F,')
			case "$_rm" in
				*[1-9a-fA-F]*)
					case ",${_rps_list}," in *,"$_rm",*) ;; *) _rps_list="${_rps_list:+${_rps_list},}${_rm}" ;; esac
					;;
			esac
		done
		WAN_RPS_MASK="$_rps_list"
	fi
	case "${HW_ACCEL_PPE_NUM:-0}" in ''|*[!0-9]*) HW_ACCEL_PPE_NUM=0 ;; esac
	case "${HW_ACCEL_FLOWS:-0}" in ''|*[!0-9]*) HW_ACCEL_FLOWS=0 ;; esac
	ZRAM_MB=$(awk 'NR>1 && $1 ~ /zram/ {sum += $3} END {printf "%d", sum/1024}' /proc/swaps 2>/dev/null || echo 0)
	OPT_APPLIED=0
	[ -f "$OPT_CONF" ] && OPT_APPLIED=1
}

disable_wwan_powersave() {
	local p d cls
	for p in /sys/bus/usb/devices/*/power/control /sys/bus/mhi/devices/*/power/control; do
		[ -w "$p" ] && echo on > "$p" 2>/dev/null || true
	done
	for d in /sys/bus/pci/devices/*; do
		[ -r "$d/class" ] || continue
		cls=$(cat "$d/class" 2>/dev/null)
		case "$cls" in
			0x0d*) [ -w "$d/power/control" ] && echo on > "$d/power/control" 2>/dev/null || true ;;
		esac
	done
	[ -w /sys/module/usbcore/parameters/autosuspend ] && echo -1 > /sys/module/usbcore/parameters/autosuspend 2>/dev/null || true
}

cmd_status() {
	detect_hw
	json_init
	json_add_boolean "success" 1
	json_add_string "model" "$HW_MODEL"
	json_add_string "soc_type" "$SOC_TYPE"
	json_add_string "soc_label" "$SOC_LABEL"
	json_add_int "cores" "$HW_CORES"
	json_add_int "mem_total_mb" "$MEM_MB"
	json_add_int "mem_avail_mb" "$MEM_AVAIL_MB"
	json_add_string "ram_tier" "$RAM_TIER"
	json_add_string "flash_info" "$FLASH_AVAIL"
	json_add_string "temp_c" "${TEMP_C:-N/A}"
	json_add_string "tcp_cc" "$TCP_CC"
	json_add_boolean "bbr_supported" "$(echo "$AVAIL_CC" | grep -q bbr && echo 1 || echo 0)"
	json_add_boolean "flow_offload" "$([ "$FLOW_SW" = "1" ] && echo 1 || echo 0)"
	json_add_boolean "flow_offload_hw" "$([ "$FLOW_HW" = "1" ] && echo 1 || echo 0)"
	json_add_boolean "nss_ecm" "$NSS_ECM_ON"
	json_add_boolean "mtk_hnat" "$MTK_HNAT_ON"
	json_add_string "offload_mode" "$OFFLOAD_MODE"
	json_add_boolean "hw_accel_active" "$HW_ACCEL_ACTIVE"
	json_add_string "hw_accel_engine" "$HW_ACCEL_ENGINE"
	json_add_int "hw_accel_flows" "$HW_ACCEL_FLOWS"
	json_add_int "hw_accel_ppe_num" "$HW_ACCEL_PPE_NUM"
	json_add_boolean "hw_accel_flows_known" "$HW_ACCEL_FLOWS_KNOWN"
	json_add_string "hw_accel_ext_devs" "$HW_ACCEL_EXT_DEVS"
	json_add_boolean "ecm_loaded" "$NSS_ECM_LOADED"
	json_add_boolean "ecm_ipv4_enabled" "$ECM_IPV4_EN"
	json_add_boolean "ecm_ipv6_enabled" "$ECM_IPV6_EN"
	json_add_string "ecm_ipv4_state" "$ECM_IPV4_STATE"
	json_add_string "ecm_ipv6_state" "$ECM_IPV6_STATE"
	json_add_int "ecm_accelerated_ipv4" "$ECM_ACCEL_V4"
	json_add_int "ecm_accelerated_ipv6" "$ECM_ACCEL_V6"
	json_add_int "ecm_connections" "$ECM_CONN_CNT"
	json_add_boolean "wifi_nss_enabled" "$ATH11K_NSS_ON"
	json_add_string "wan_driver" "$WAN_DRIVER"
	json_add_string "wan_rps_mask" "$WAN_RPS_MASK"
	json_add_string "wan_acceleration" "$WAN_ACCEL_STATE"
	json_add_int "zram_mb" "${ZRAM_MB:-0}"
	json_add_boolean "optimized" "$OPT_APPLIED"
	json_dump
}

_write_rps_non_usb() {
	(
		cd -P "$1" 2>/dev/null || exit 0
		case "$(cd -P ./device 2>/dev/null && pwd -P)" in
			*/usb[0-9]*/*) exit 0 ;;
		esac
		local _fc=0 _fcf=""
		[ "$2" != "0" ] && _fc=2048
		for q in ./queues/rx-*/rps_cpus; do
			[ -w "$q" ] && echo "$2" > "$q" 2>/dev/null || true
			_fcf="${q%rps_cpus}rps_flow_cnt"
			[ -w "$_fcf" ] && echo "$_fc" > "$_fcf" 2>/dev/null || true
		done
	)
}

_is_mtk_wifi_pci_irq() {
	local _bdf="" _drv=""
	_bdf=$(printf '%s\n' "$1" | awk '{print $NF}')
	case "$_bdf" in
		[0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f].[0-9])
			[ -e "/sys/bus/pci/devices/${_bdf}/driver" ] || return 1
			_drv=$(basename "$(readlink -f "/sys/bus/pci/devices/${_bdf}/driver" 2>/dev/null || true)" 2>/dev/null || true)
			case "$_drv" in
				mt_rbus|mt_wifi|mt7915e|mt7996e|mt76*) return 0 ;;
			esac
			;;
	esac
	return 1
}

apply_soc_tuning() {
	local algo="" cur_algo="" ifpath ifn q nprocs max_f min_f f rps_dec c avail_mask irq_line irq_id metric_rel drv_name max_q cur_q target_q cpudir _eth_q=0 _wf_q=0 _irq_act="" _sf=""

	# 1. Select best ZRAM compressor in UCI for next boot (zstd on x86/Rockchip, lzo-rle on embedded)
	if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -r /sys/block/zram0/comp_algorithm ]; then
		if { [ "$SOC_TYPE" = "x86_64" ] || [ "$SOC_TYPE" = "rockchip_armv8" ]; } && grep -qw zstd /sys/block/zram0/comp_algorithm 2>/dev/null; then
			algo="zstd"
		elif grep -qw lzo-rle /sys/block/zram0/comp_algorithm 2>/dev/null; then
			algo="lzo-rle"
		fi
		if [ -n "$algo" ]; then
			cur_algo=$(uci -q get system.@system[0].zram_comp_algo 2>/dev/null || true)
			if [ "$cur_algo" != "$algo" ]; then
				_opt_tx_commit_pkg system "set @system[0].zram_comp_algo=$algo" || true
			fi
		fi
	fi

	local _snet_o="${DOANDUY_OPT_ROOT:-}/sys/class/net" _proc_o="${DOANDUY_OPT_ROOT:-}/proc" _has_usb_wan=0 _mtk2_eth="0" _mtk2_wf="0" _mtk4_rps="0" _opt_ifp=""
	[ -d "$_snet_o" ] || _snet_o="/sys/class/net"
	[ -d "$_proc_o" ] || _proc_o="/proc"
	for _opt_ifp in "${_snet_o}"/usb* "${_snet_o}"/wwan*; do
		[ -e "$_opt_ifp" ] || continue
		case "$(readlink -f "${_opt_ifp}/device" 2>/dev/null || true)" in
			*/usb[0-9]*/*) _has_usb_wan=1; break ;;
		esac
	done

	# 2. SoC-specific IRQ/RPS steering (avoid IPI storms & keep hardware fast-path clean; scale across workers when HNAT is explicitly disabled)
	if { [ "$SOC_TYPE" = "mediatek_filogic" ] || [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ]; } && [ "$HW_CORES" -eq 2 ]; then
		[ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -x /etc/init.d/mtk_smp ] && /etc/init.d/mtk_smp disable 2>/dev/null || true
		if [ "$MTK_HNAT_EXPLICIT_OFF" = "1" ]; then
			_mtk2_eth="2"
			_mtk2_wf="1"
		fi
		if ! mwan_owns_offload; then
			if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ "$(uci -q get network.globals.packet_steering 2>/dev/null)" != "0" ]; then
				_opt_tx_commit_pkg network "set globals=globals" "set globals.packet_steering=0" || true
			fi
			for ifpath in "${_snet_o}"/*; do
				[ -e "$ifpath" ] || continue
				ifn="${ifpath##*/}"
				case "$ifn" in
					br-*|dummy*|gre*|ip6gre*|ip6tnl*|sit*|tunl*|erspan*)
						_write_rps_non_usb "$ifpath" 0
						;;
					lan*|wan*|eth0|eth1)
						_write_rps_non_usb "$ifpath" "$_mtk2_eth"
						;;
					phy*|ra*|rax*|apcli*|apclix*)
						_write_rps_non_usb "$ifpath" "$_mtk2_wf"
						if [ "${THERMAL_GUARD_ACTIVE:-0}" = "1" ] && [ "$MTK_HNAT_EXPLICIT_OFF" = "1" ]; then
							case "$ifn" in apcli*) ip link set dev "$ifn" txqueuelen 500 2>/dev/null || true ;; esac
						else
							case "$ifn" in apcli*) ip link set dev "$ifn" txqueuelen 1000 2>/dev/null || true ;; esac
						fi
						;;
					r1lan_tun|dd_l2_*|dd_dw_*|dd_bh_*)
						for q in "${ifpath}"/queues/rx-*/rps_cpus; do
							[ -w "$q" ] && echo 2 > "$q" 2>/dev/null || true
						done
						if [ "${THERMAL_GUARD_ACTIVE:-0}" = "1" ] && [ "$MTK_HNAT_EXPLICIT_OFF" = "1" ]; then
							case "$ifn" in dd_l2_*) ip link set dev "$ifn" txqueuelen 500 2>/dev/null || true ;; esac
						else
							case "$ifn" in dd_l2_*) ip link set dev "$ifn" txqueuelen 1000 2>/dev/null || true ;; esac
						fi
						;;
				esac
			done
		fi
		if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -r "${_proc_o}/interrupts" ]; then
			while IFS= read -r irq_line; do
				irq_id=$(printf '%s' "$irq_line" | sed -n 's/^[[:space:]]*\([0-9][0-9]*\):.*/\1/p')
				[ -n "$irq_id" ] && [ -w "${_proc_o}/irq/$irq_id/smp_affinity" ] || continue
				case "$irq_line" in
					*15100000.ethernet*|*15110100.ethernet*|*mtk_eth*) echo 1 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*mt7915e*|*mt7981*|*mt_wifi*|*wed*|*ccif_wo*|*wo_isr*|*18000000.w*|*GICv3[[:space:]]*23[78][^0-9]*|*GICv3[[:space:]]*245[^0-9]*|*xhci-hcd*|*xhci_hcd*|*mhi*|*t7xx*) echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*) _is_mtk_wifi_pci_irq "$irq_line" && echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
				esac
			done < "${_proc_o}/interrupts"
		fi
	elif { [ "$SOC_TYPE" = "mediatek_filogic" ] || [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ]; } && [ "$HW_CORES" -ge 4 ]; then
		[ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -x /etc/init.d/mtk_smp ] && /etc/init.d/mtk_smp disable 2>/dev/null || true
		if [ "$MTK_HNAT_EXPLICIT_OFF" = "1" ]; then
			[ "$_has_usb_wan" = "1" ] && _mtk4_rps="6" || _mtk4_rps="e"
		fi
		if ! mwan_owns_offload; then
			if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ "$(uci -q get network.globals.packet_steering 2>/dev/null)" != "0" ]; then
				_opt_tx_commit_pkg network "set globals=globals" "set globals.packet_steering=0" || true
			fi
			for ifpath in "${_snet_o}"/*; do
				[ -e "$ifpath" ] || continue
				ifn="${ifpath##*/}"
				case "$ifn" in
					br-*)
						_write_rps_non_usb "$ifpath" 0
						;;
					lan*|wan*|eth0|eth1|phy*|ra*|rax*|apcli*|apclix*)
						_write_rps_non_usb "$ifpath" "$_mtk4_rps"
						;;
					r1lan_tun|dd_l2_*|dd_dw_*|dd_bh_*)
						for q in "${ifpath}"/queues/rx-*/rps_cpus; do
							[ -w "$q" ] && echo e > "$q" 2>/dev/null || true
						done
						;;
				esac
			done
		fi
		if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -r "${_proc_o}/interrupts" ]; then
			_eth_q=0; _wf_q=0
			while IFS= read -r irq_line; do
				irq_id=$(printf '%s' "$irq_line" | sed -n 's/^[[:space:]]*\([0-9][0-9]*\):.*/\1/p')
				[ -n "$irq_id" ] && [ -w "${_proc_o}/irq/$irq_id/smp_affinity" ] || continue
				case "$irq_line" in
					*15100000.ethernet*|*15110100.ethernet*|*mtk_eth*)
						case "$irq_line" in
							*GICv3[[:space:]]*221[^0-9]*) echo 1 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
							*GICv3[[:space:]]*229[^0-9]*|*GICv3[[:space:]]*222[^0-9]*) echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
							*GICv3[[:space:]]*223[^0-9]*) echo 4 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
							*GICv3[[:space:]]*224[^0-9]*) echo 8 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
							*)
								if [ $((_eth_q % 2)) -eq 0 ]; then
									echo 1 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true
								else
									echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true
								fi
								_eth_q=$((_eth_q + 1))
								;;
						esac
						;;
					*ccif_wo*|*wo_isr*) echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*xhci-hcd*|*xhci_hcd*|*mhi*|*t7xx*) echo 8 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*wed0*|*wed1*|*mt7915e*|*mt7981*|*mt7986*|*mt7996*|*mt_wifi*|*18000000.w*|*GICv3[[:space:]]*23[78][^0-9]*|*GICv3[[:space:]]*245[^0-9]*)
						if [ $((_wf_q % 2)) -eq 0 ]; then
							echo 4 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true
						else
							echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true
						fi
						_wf_q=$((_wf_q + 1))
						;;
					*)
						if _is_mtk_wifi_pci_irq "$irq_line"; then
							if [ $((_wf_q % 2)) -eq 0 ]; then
								echo 4 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true
							else
								echo 2 > "${_proc_o}/irq/$irq_id/smp_affinity" 2>/dev/null || true
							fi
							_wf_q=$((_wf_q + 1))
						fi
						;;
				esac
			done < "${_proc_o}/interrupts"
		fi
	elif [ "$SOC_TYPE" = "qualcomm_ipq_nss" ]; then
		if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -x /etc/init.d/set-irq-affinity ] && [ -L /etc/rc.d/S99set-irq-affinity ]; then
			/etc/init.d/set-irq-affinity disable 2>/dev/null || true
		fi
		# Single-TX-queue NSS EDMA/DSA ports & ath11k NSS Wi-Fi stay clean even when mwan_owns_offload is true
		for ifpath in "${_snet_o}"/*; do
			[ -e "$ifpath" ] || continue
			ifn="${ifpath##*/}"
			case "$ifn" in
				eth*|wan*|lan[0-9]*)
					if [ ! -d "${ifpath}/queues/tx-1" ]; then
						for q in "${ifpath}"/queues/tx-*/xps_cpus; do
							[ -w "$q" ] && echo 0 > "$q" 2>/dev/null || true
						done
					fi
					;;
				phy*|wlan*|ath*)
					[ "$ATH11K_NSS_ON" = "1" ] && _write_rps_non_usb "$ifpath" 0
					;;
			esac
		done
		if [ "$ATH11K_NSS_ON" = "1" ] && [ -w "${_proc_o}/sys/dev/nss/general/redirect" ]; then
			echo 1 > "${_proc_o}/sys/dev/nss/general/redirect" 2>/dev/null || true
		fi
		if ! mwan_owns_offload; then
			for ifpath in "${_snet_o}"/*; do
				[ -e "$ifpath" ] || continue
				ifn="${ifpath##*/}"
				case "$ifn" in
					br-*|phy*|wlan*|ath*)
						_write_rps_non_usb "$ifpath" 0
						;;
					r1lan_tun|dd_l2_*|dd_dw_*|dd_bh_*)
						for q in "${ifpath}"/queues/rx-*/rps_cpus; do
							[ -w "$q" ] && echo e > "$q" 2>/dev/null || true
						done
						;;
					eth*|wan*|lan[0-9]*)
						_write_rps_non_usb "$ifpath" "$([ "$NSS_ECM_ON" = "1" ] && echo 0 || echo e)"
						;;
				esac
			done
		elif [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -x /usr/bin/doanduy_mwan ]; then
			/usr/bin/doanduy_mwan apply_rps >/dev/null 2>&1 || true
		fi
		[ -w "${_proc_o}/sys/dev/nss/rps/enable" ] && echo 1 > "${_proc_o}/sys/dev/nss/rps/enable" 2>/dev/null || true
		if [ -w "${_proc_o}/sys/dev/nss/rps/hash_bitmap" ]; then
			_c="${HW_CORES:-1}"; [ "$_c" -ge 1 ] 2>/dev/null || _c=1
			echo "$(( (1 << _c) - 1 ))" > "${_proc_o}/sys/dev/nss/rps/hash_bitmap" 2>/dev/null || true
		fi
		if [ "$ATH11K_NSS_ON" = "1" ]; then
			for _sf in "${DOANDUY_OPT_ROOT:-}"/sys/kernel/debug/ath11k/*/stats_disable; do
				[ -w "$_sf" ] && echo 1 > "$_sf" 2>/dev/null || true
			done
		fi
		if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -x /etc/init.d/qca-nss-pbuf ] && [ -r "${_proc_o}/sys/dev/nss/n2hcfg/extra_pbuf_core0" ] && [ "$(tr -cd '0-9' < "${_proc_o}/sys/dev/nss/n2hcfg/extra_pbuf_core0" 2>/dev/null || echo 1)" = "0" ]; then
			( /etc/init.d/qca-nss-pbuf start ) </dev/null >/dev/null 2>&1 6>&- 8>&- 9>&- || true
		fi
		if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ -r /proc/interrupts ]; then
			_c="${HW_CORES:-1}"; [ "$_c" -ge 1 ] 2>/dev/null || _c=1
			_m0=$(printf '%x' "$(( 1 << (0 % _c) ))")
			_m1=$(printf '%x' "$(( 1 << (1 % _c) ))")
			_m2=$(printf '%x' "$(( 1 << (2 % _c) ))")
			_m3=$(printf '%x' "$(( 1 << (3 % _c) ))")
			_ml=$(printf '%x' "$(( 1 << ((_c - 1) % _c) ))")
			_eth_q=0
			while IFS= read -r irq_line; do
				irq_id=$(printf '%s' "$irq_line" | sed -n 's/^[[:space:]]*\([0-9][0-9]*\):.*/\1/p')
				[ -n "$irq_id" ] && [ -w "/proc/irq/$irq_id/smp_affinity" ] || continue
				_irq_act=$(printf '%s\n' "$irq_line" | awk '{print $NF}')
				case "$_irq_act" in
					*nss_queue0*|*nss_empty_buf_queue0*) echo "$_m0" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*nss_queue1*|*nss_empty_buf_queue1*) echo "$_m1" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*nss_queue2*|*nss_empty_buf_queue2*) echo "$_m2" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*nss_queue3*|*nss_empty_buf_queue3*) echo "$_m3" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*edma_txcmpl*|*edma_rxdesc*|*edma_rxfill*)
						if [ $((_eth_q % 2)) -eq 0 ]; then
							echo "$_m1" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true
						else
							echo "$_m2" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true
						fi
						_eth_q=$((_eth_q + 1))
						;;
					*reo2host*ring1*|*pci0*wlan*) echo "$_m1" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*reo2host*ring2*|*pci1*wlan*) echo "$_m2" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*reo2host*ring[34]*|*pci2*wlan*) echo "$([ "$_c" -eq 4 ] && printf '%s' "$_m2" || printf '%s' "$_m3")" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*xhci-hcd*|*xhci_hcd*|*mhi*|*t7xx*) echo "$_ml" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
				esac
			done < /proc/interrupts
		fi
	elif [ "$SOC_TYPE" = "qualcomm_ppe" ] || [ "$SOC_TYPE" = "airoha_ppe" ]; then
		if ! mwan_owns_offload; then
			if [ "$(uci -q get network.globals.packet_steering 2>/dev/null)" != "0" ]; then
				_opt_tx_commit_pkg network "set globals=globals" "set globals.packet_steering=0" || true
			fi
			for ifpath in /sys/class/net/*; do
				[ -e "$ifpath" ] || continue
				ifn="${ifpath##*/}"
				case "$ifn" in
					br-*|phy*|wlan*|ath*|eth*|wan*|lan*|sfp*)
						_write_rps_non_usb "$ifpath" 0
						;;
					r1lan_tun|dd_l2_*|dd_dw_*|dd_bh_*)
						for q in "${ifpath}"/queues/rx-*/rps_cpus; do
							[ -w "$q" ] && echo e > "$q" 2>/dev/null || true
							[ -w "${q%rps_cpus}rps_flow_cnt" ] && echo 2048 > "${q%rps_cpus}rps_flow_cnt" 2>/dev/null || true
						done
						;;
				esac
			done
		fi
		if [ "$SOC_TYPE" = "qualcomm_ppe" ]; then
			for _sf in /sys/kernel/debug/ath12k/*/stats_disable; do
				[ -w "$_sf" ] && echo 1 > "$_sf" 2>/dev/null || true
			done
		fi
		if [ -r /proc/interrupts ]; then
			_c="${HW_CORES:-1}"; [ "$_c" -ge 1 ] 2>/dev/null || _c=1
			_m0=$(printf '%x' "$(( 1 << (0 % _c) ))")
			_m1=$(printf '%x' "$(( 1 << (1 % _c) ))")
			_m2=$(printf '%x' "$(( 1 << (2 % _c) ))")
			_ml=$(printf '%x' "$(( 1 << ((_c - 1) % _c) ))")
			_eth_q=0; _wf_q=0
			while IFS= read -r irq_line; do
				irq_id=$(printf '%s' "$irq_line" | sed -n 's/^[[:space:]]*\([0-9][0-9]*\):.*/\1/p')
				[ -n "$irq_id" ] && [ -w "/proc/irq/$irq_id/smp_affinity" ] || continue
				_irq_act=$(printf '%s\n' "$irq_line" | awk '{print $NF}')
				case "$_irq_act" in
					*edma_txcmpl*|*edma_rxdesc*)
						if [ $((_eth_q % 2)) -eq 0 ]; then
							echo "$_m0" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true
						else
							echo "$_m1" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true
						fi
						_eth_q=$((_eth_q + 1))
						;;
					*reo2host*|*pci*wlan*|*ath12k*)
						if [ $((_wf_q % 2)) -eq 0 ]; then
							echo "$_m1" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true
						else
							echo "$_m2" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true
						fi
						_wf_q=$((_wf_q + 1))
						;;
					*xhci-hcd*|*xhci_hcd*|*mhi*|*t7xx*) echo "$_ml" > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
				esac
			done < /proc/interrupts
		fi
	elif [ "$SOC_TYPE" = "mediatek_mt7621" ]; then
		if ! mwan_owns_offload; then
			if [ "$(uci -q get network.globals.packet_steering 2>/dev/null)" != "0" ]; then
				_opt_tx_commit_pkg network "set globals=globals" "set globals.packet_steering=0" || true
			fi
			for ifpath in /sys/class/net/*; do
				[ -e "$ifpath" ] || continue
				ifn="${ifpath##*/}"
				case "$ifn" in
					br-*|lan*|wan*|eth*|phy*|ra*|apcli*|wlan*)
						_write_rps_non_usb "$ifpath" 0
						;;
					r1lan_tun|dd_l2_*|dd_dw_*|dd_bh_*)
						for q in "${ifpath}"/queues/rx-*/rps_cpus; do
							[ -w "$q" ] && echo e > "$q" 2>/dev/null || true
						done
						;;
				esac
			done
		fi
		if [ -r /proc/interrupts ]; then
			while IFS= read -r irq_line; do
				irq_id=$(printf '%s' "$irq_line" | sed -n 's/^[[:space:]]*\([0-9][0-9]*\):.*/\1/p')
				[ -n "$irq_id" ] && [ -w "/proc/irq/$irq_id/smp_affinity" ] || continue
				case "$irq_line" in
					*1e100000.ethernet*) echo 1 > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
					*xhci-hcd*|*xhci_hcd*) echo 4 > "/proc/irq/$irq_id/smp_affinity" 2>/dev/null || true ;;
				esac
			done < /proc/interrupts
		fi
	elif [ "$SOC_TYPE" = "rockchip_armv8" ] || [ "$SOC_TYPE" = "x86_64" ] || [ "$SOC_TYPE" = "qualcomm_ipq_mainline" ]; then
		nprocs="$HW_CORES"
		[ "$nprocs" -gt 16 ] && nprocs=16
		rps_dec=0
		metric_rel="cpufreq/cpuinfo_max_freq"
		for cpudir in /sys/devices/system/cpu/cpu[0-9]*; do
			[ -r "${cpudir}/cpu_capacity" ] && { metric_rel="cpu_capacity"; break; }
		done
		max_f=0; min_f=999999999; avail_mask=0
		for cpudir in /sys/devices/system/cpu/cpu[0-9]*; do
			c="${cpudir##*/cpu}"
			case "$c" in ''|*[!0-9]*) continue ;; esac
			[ "$c" -ge 16 ] && continue
			[ -r "${cpudir}/online" ] && [ "$(cat "${cpudir}/online" 2>/dev/null)" = "0" ] && continue
			avail_mask=$((avail_mask | (1 << c)))
			f=$(cat "${cpudir}/${metric_rel}" 2>/dev/null || echo 0)
			[ "$f" -gt 0 ] 2>/dev/null && {
				[ "$f" -gt "$max_f" ] && max_f="$f"
				[ "$f" -lt "$min_f" ] && min_f="$f"
			}
		done
		if [ "$max_f" -gt "$min_f" ] && [ "$min_f" -lt 999999999 ]; then
			for cpudir in /sys/devices/system/cpu/cpu[0-9]*; do
				c="${cpudir##*/cpu}"
				case "$c" in ''|*[!0-9]*) continue ;; esac
				[ "$c" -ge 16 ] && continue
				[ -r "${cpudir}/online" ] && [ "$(cat "${cpudir}/online" 2>/dev/null)" = "0" ] && continue
				f=$(cat "${cpudir}/${metric_rel}" 2>/dev/null || echo 0)
				[ "$f" -eq "$max_f" ] 2>/dev/null && rps_dec=$((rps_dec | (1 << c)))
			done
		elif [ "$nprocs" -ge 2 ]; then
			[ "$avail_mask" -eq 0 ] && avail_mask=$(( (1 << nprocs) - 1 ))
			rps_dec=$((avail_mask & ~1))
			[ "$rps_dec" -eq 0 ] && rps_dec="$avail_mask"
		fi
		local rps_hex
		rps_hex=$(printf '%x' "${rps_dec:-0}")
		if ! mwan_owns_offload; then
			if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ "$(uci -q get network.globals.packet_steering 2>/dev/null)" != "0" ]; then
				_opt_tx_commit_pkg network "set globals=globals" "set globals.packet_steering=0" || true
			fi
			for ifpath in /sys/class/net/*; do
				[ -e "$ifpath" ] || continue
				ifn="${ifpath##*/}"
				case "$ifn" in
					br-*|phy*|wlan*|ra*|dummy*|gre*|ip6gre*|ip6tnl*|sit*|tunl*|erspan*)
						_write_rps_non_usb "$ifpath" 0
						;;
					r1lan_tun|dd_l2_*|dd_dw_*|dd_bh_*)
						if [ "${rps_dec:-0}" -gt 0 ]; then
							for q in "${ifpath}"/queues/rx-*/rps_cpus; do
								[ -w "$q" ] && echo "$rps_hex" > "$q" 2>/dev/null || true
								[ -w "${q%rps_cpus}rps_flow_cnt" ] && echo 2048 > "${q%rps_cpus}rps_flow_cnt" 2>/dev/null || true
							done
						fi
						;;
					eth*|wan*|lan*|sfp*|en*)
						if [ "$SOC_TYPE" = "x86_64" ] && command -v ethtool >/dev/null 2>&1; then
							drv_name=$(basename "$(readlink -f "${ifpath}/device/driver" 2>/dev/null)" 2>/dev/null || true)
							if [ "$drv_name" = "virtio_net" ]; then
								max_q=$(ethtool -l "$ifn" 2>/dev/null | awk '/Pre-set maximums:/{s=1;next} /Current hardware settings:/{s=0} s && $1=="Combined:"{print $2; exit}')
								cur_q=$(ethtool -l "$ifn" 2>/dev/null | awk '/Current hardware settings:/{s=1;next} s && $1=="Combined:"{print $2; exit}')
								if [ "${max_q:-0}" -gt 1 ] 2>/dev/null && [ "${cur_q:-0}" -ge 1 ] 2>/dev/null; then
									target_q="$max_q"
									[ "$HW_CORES" -lt "$target_q" ] && target_q="$HW_CORES"
									[ "$target_q" -gt "$cur_q" ] && ethtool -L "$ifn" combined "$target_q" >/dev/null 2>&1 || true
								fi
							fi
						fi
						if [ "$SOC_TYPE" = "x86_64" ] && [ -d "${ifpath}/queues/rx-1" ]; then
							_write_rps_non_usb "$ifpath" 0
						elif [ "${rps_dec:-0}" -gt 0 ]; then
							_write_rps_non_usb "$ifpath" "$rps_hex"
						fi
						;;
				esac
			done
		fi
	fi


	# [VERIFIED-GOLDEN: r199-soc-radio-and-governor-hygiene | 2026-12-18 | DO NOT MODIFY UNLESS TARGETED]
	# 4. Thermal & idle power hygiene: keep Qualcomm qca-nss-pbuf native 'performance' governor intact (zero DVFS NSS flow-setup jitter & zero S95qca-nss-pbuf conflict),
	# use schedutil on non-NSS hardware-offloaded SoCs when available, and silence unused 2.4GHz apcli0 background scans on MediaTek 5GHz backhaul nodes.
	local _gov_f _av_f
	if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && { [ "$SOC_TYPE" = "qualcomm_ppe" ] || [ "$SOC_TYPE" = "mediatek_filogic" ] || [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ]; }; then
		for _gov_f in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_governor; do
			[ -w "$_gov_f" ] || continue
			_av_f="${_gov_f%scaling_governor}scaling_available_governors"
			if [ -r "$_av_f" ] && grep -qw schedutil "$_av_f" 2>/dev/null; then
				echo schedutil > "$_gov_f" 2>/dev/null || true
			fi
		done
	fi
	if [ "${DOANDUY_RPS_ONLY:-0}" != "1" ] && [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ] && [ -d /sys/class/net/apcli0 ] && [ -d /sys/class/net/apclix0 ]; then
		local _msta_dev
		_msta_dev=$(uci -q get wireless.mesh_sta.device 2>/dev/null || true)
		if [ -n "$_msta_dev" ] && [ "$_msta_dev" != "MT7981_1_1" ] && [ "$_msta_dev" != "MT7986_1_1" ]; then
			case "$(cat /sys/class/net/apcli0/flags 2>/dev/null || echo 0)" in
				*[13579bdfBDF])
					command -v iwpriv >/dev/null 2>&1 && iwpriv apcli0 set ApCliEnable=0 >/dev/null 2>&1 || true
					ip link set dev apcli0 down >/dev/null 2>&1 || true
					;;
			esac
		fi
	fi
	# [/VERIFIED-GOLDEN]

	# 3. Re-apply RPS on all active interfaces using proto=duydoan5g
	local wifc
	if [ "${DOANDUY_SKIP_WWAN_RPS:-0}" != "1" ] && [ -f /etc/hotplug.d/iface/98-doanduy-wwan-rps ]; then
		for wifc in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([^.=]*\)\.proto='duydoan5g'$/\1/p"); do
			if ifstatus "$wifc" 2>/dev/null | grep -q '"up": true'; then
				DOANDUY_IN_OPT_LOCK=1 ACTION=ifup INTERFACE="$wifc" sh /etc/hotplug.d/iface/98-doanduy-wwan-rps 6>&- 8>&- >/dev/null 2>&1 || true
			fi
		done
	fi
}

cmd_apply() {
	local _mode="${1:-explicit}"
	if [ "$_mode" = "boot" ]; then
		[ "$(uci -q get system.@system[0].doanduy_opt_disabled 2>/dev/null)" = "1" ] && return 0
	fi
	detect_hw
	if [ "$_mode" != "boot" ]; then
		_opt_tx_commit_pkg system "delete @system[0].doanduy_opt_disabled" || true
	fi
	mkdir -p "$(dirname "$OPT_CONF")"
	local cc="cubic" qdisc="fq_codel"
	if echo "$AVAIL_CC" | grep -qw bbr; then
		cc="bbr"
	fi
	rm -f "$LEGACY_CONF" "$LEGACY_BEAST_CONF" 2>/dev/null
	local _opt_tmp="${OPT_CONF}.tmp.$$"
	cat <<EOF > "$_opt_tmp"
# DOANDUY 5G Hardware-Adaptive Sysctl (${RAM_TIER} / ${SOC_TYPE})
net.netfilter.nf_conntrack_max = ${CFG_CONNTRACK}
net.netfilter.nf_conntrack_tcp_be_liberal = 1
net.core.rmem_default = ${CFG_RDEF}
net.core.wmem_default = ${CFG_RDEF}
net.core.rmem_max = ${CFG_BUF}
net.core.wmem_max = ${CFG_BUF}
net.ipv4.tcp_rmem = 4096 131072 ${CFG_BUF}
net.ipv4.tcp_wmem = 4096 65536 ${CFG_BUF}
net.core.netdev_max_backlog = ${CFG_BACKLOG}
net.core.netdev_budget = 600
net.core.rps_sock_flow_entries = 16384
net.core.somaxconn = ${CFG_SOMAX}
net.core.default_qdisc = ${qdisc}
net.ipv4.tcp_congestion_control = ${cc}
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.conf.all.src_valid_mark = 1
net.ipv4.conf.all.accept_local = 1
$([ -w /proc/sys/net/ipv4/conf/br-lan/accept_local ] && echo "net.ipv4.conf.br-lan.accept_local = 1")
vm.min_free_kbytes = ${CFG_MINFREE}
vm.swappiness = ${CFG_SWAP}
vm.vfs_cache_pressure = 60
vm.page-cluster = 0
EOF
	if [ -f "$OPT_CONF" ] && cmp -s "$_opt_tmp" "$OPT_CONF" 2>/dev/null; then
		rm -f "$_opt_tmp" 2>/dev/null || true
	else
		mv -f "$_opt_tmp" "$OPT_CONF" 2>/dev/null || { cat "$_opt_tmp" > "$OPT_CONF" 2>/dev/null; rm -f "$_opt_tmp" 2>/dev/null || true; }
	fi
	if ! sysctl -e -p "$OPT_CONF" >/dev/null 2>&1; then
		local _sk="" _sv=""
		while IFS='=' read -r _sk _sv; do
			_sk=$(printf '%s' "$_sk" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
			_sv=$(printf '%s' "$_sv" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
			case "$_sk" in ''|'#'*) continue ;; esac
			sysctl -w "${_sk}=${_sv}" >/dev/null 2>&1 || true
		done < "$OPT_CONF"
		local _cur_rmem _cur_mtup _cur_accl
		_cur_rmem=$(cat /proc/sys/net/core/rmem_max 2>/dev/null || echo 0)
		_cur_mtup=$(cat /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null || echo 0)
		_cur_accl=$(cat /proc/sys/net/ipv4/conf/all/accept_local 2>/dev/null || echo 0)
		if [ "${_cur_rmem:-0}" -ne "${CFG_BUF}" ] || [ "${_cur_mtup:-0}" != "1" ] || [ "${_cur_accl:-0}" != "1" ]; then
			echo '{"success":false,"message":"Lỗi áp dụng cấu hình sysctl tối ưu!"}'
			return 1
		fi
	fi
	disable_wwan_powersave
	apply_soc_tuning
	ensure_ttyd_lan_bound
	purge_legacy_mesh_bloat
	# Tự động tắt nft_flow_offload trên Qualcomm IPQ NSS & MediaTek mt_wifi+HNAT để tránh đụng phần cứng (khóa chung từ kiểm tra quyền sở hữu đến nạp tường lửa)
	_apply_offload_guard() {
		if [ "$cc" = "bbr" ] && [ "$(uci -q get firewall.@defaults[0].tcpcca 2>/dev/null)" = "cubic" ]; then
			_opt_tx_commit_pkg firewall "set @defaults[0].tcpcca=bbr" || true
		fi
		mwan_owns_offload && return 0
		if [ "$SOC_TYPE" = "qualcomm_ipq_nss" ]; then
			if [ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "1" ] || [ "$(uci -q get firewall.@defaults[0].flow_offloading_hw)" = "1" ]; then
				update_offload_locked 0 0 1 || return 1
			fi
		elif [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ]; then
			local _hnat_inh=0 _is_l2=0 _tproxy=0 _opt_r="${DOANDUY_OPT_ROOT:-}"
			[ -f "${_opt_r}/tmp/run/doanduy_mtk_hnat/inhibited" ] && _hnat_inh=1
			[ "$(cat "${_opt_r}/tmp/doanduy_mesh_svc_mode" 2>/dev/null | tr -d ' \r\n')" = "l2_node" ] && _is_l2=1
			if [ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] || \
			   [ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] || \
			   [ "$(uci -q get openclash.config.enable 2>/dev/null || echo 0)" = "1" ]; then
				_tproxy=1
			fi
			if [ "$_hnat_inh" = "1" ] && [ "$_is_l2" = "0" ] && [ "$_tproxy" = "0" ]; then
				# L3 router with vendor HNAT inhibited (e.g. unpatched USB WWAN): use fw4 software flow offload fallback
				update_offload_locked 1 0 1 || return 1
			elif [ "$(uci -q get firewall.@defaults[0].flow_offloading)" = "1" ] || [ "$(uci -q get firewall.@defaults[0].flow_offloading_hw)" = "1" ]; then
				update_offload_locked 0 0 1 || return 1
			fi
		elif [ "$SOC_TYPE" = "qualcomm_ipq_mainline" ] || [ "$SOC_TYPE" = "rockchip_armv8" ] || [ "$SOC_TYPE" = "x86_64" ]; then
			if [ "$(uci -q get firewall.@defaults[0].flow_offloading_hw)" = "1" ]; then
				update_offload_locked "" 0 1 || return 1
			fi
		fi
		return 0
	}
	if ! with_firewall_lock _apply_offload_guard; then
		echo '{"success":false,"message":"Lỗi lưu hoặc nạp lại tường lửa khi cập nhật Flow Offload (đã khôi phục tùy chọn trước đó)!"}'
		return 1
	fi
	json_init
	json_add_boolean "success" 1
	json_add_string "message" "Đã áp dụng tối ưu chuẩn [${RAM_TIER} | ${SOC_LABEL}] (BBR/Sysctl/IRQ-RPS/ZRAM)!"
	json_dump
}

cmd_offload() {
	detect_hw
	local act="$1"
	_cmd_offload_locked() {
		if mwan_owns_offload; then
			echo '{"success":false,"message":"Gộp Băng Thông (Multi-WAN) đang tự quản lý Flow Offload/PPE theo phần cứng! Vui lòng tắt Multi-WAN trước nếu muốn chỉnh thủ công."}'
			return 0
		fi
		if [ "$act" = "on" ] || [ "$act" = "1" ]; then
			if [ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] || [ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || echo 0)" = "1" ]; then
				echo '{"success":false,"message":"PassWall/PassWall 2 đang bật! Đã chặn bật Flow Offload để tránh xuyên TProxy & đứt kết nối proxy."}'
				return 0
			fi
			if [ "$SOC_TYPE" = "qualcomm_ipq_nss" ] || [ "$SOC_TYPE" = "mediatek_mtwifi_hnat" ]; then
				echo "{\"success\":false,\"message\":\"Router đang chạy tăng tốc phần cứng độc quyền (${SOC_LABEL})! Đã chặn bật Flow Offload phần mềm để tránh xung đột.\"}"
				return 0
			fi
			local want_hw="0"
			if [ "$SOC_TYPE" = "mediatek_filogic" ] || [ "$SOC_TYPE" = "mediatek_mt7621" ] || [ "$SOC_TYPE" = "qualcomm_ppe" ] || [ "$SOC_TYPE" = "airoha_ppe" ]; then
				want_hw="1"
			elif [ "$SOC_TYPE" = "generic" ]; then
				# Unknown hardware: preserve COMMITTED flow_offloading_hw (ignoring uncommitted staged deltas)
				local _empty_td="" _cur_hw_c=""
				_empty_td=$(mktemp -d /tmp/dd_opt_cd.XXXXXX 2>/dev/null || true)
				if [ -n "$_empty_td" ]; then
					_cur_hw_c=$(uci -t "$_empty_td" -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null || echo 0)
					rmdir "$_empty_td" 2>/dev/null || true
				else
					_cur_hw_c=$(uci -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null || echo 0)
				fi
				case "$_cur_hw_c" in
					1|yes|true|on) want_hw="1" ;;
					*) want_hw="0" ;;
				esac
			fi
			if ! update_offload_locked 1 "$want_hw" 0; then
				echo '{"success":false,"message":"Lỗi lưu hoặc nạp lại tường lửa khi bật Flow Offload (đã khôi phục tùy chọn trước đó)!"}'
				return 1
			fi
			echo '{"success":true,"message":"Đã BẬT Flow Offload phần cứng/nhân! Lưu ý: có thể bỏ qua ép TTL & MWAN3 trên luồng offload."}'
		else
			if ! update_offload_locked 0 0 0; then
				echo '{"success":false,"message":"Lỗi lưu hoặc nạp lại tường lửa khi tắt Flow Offload (đã khôi phục tùy chọn trước đó)!"}'
				return 1
			fi
			echo '{"success":true,"message":"Đã TẮT Flow Offload (Tương thích 100% ép TTL, MWAN3 & PassWall/VPN)."}'
		fi
	}
	with_firewall_lock _cmd_offload_locked
}

cmd_reset() {
	local q wifc link
	rm -f "$OPT_CONF" "$LEGACY_CONF" "$LEGACY_BEAST_CONF" 2>/dev/null
	_opt_tx_commit_pkg system "set @system[0].doanduy_opt_disabled=1" "delete @system[0].zram_comp_algo" || true
	_opt_tx_commit_pkg network "delete globals.packet_steering" || true
	for q in /sys/class/net/r1lan_tun/queues/rx-*/rps_cpus; do
		[ -w "$q" ] && echo 0 > "$q" 2>/dev/null || true
	done
	for wifc in $(uci -q show network 2>/dev/null | sed -n "s/^network\.\([^.=]*\)\.proto='duydoan5g'$/\1/p"); do
		link=$(ifstatus "$wifc" 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null || true)
		case "$link" in ''|*[!A-Za-z0-9_.-]*) continue ;; esac
		for q in "/sys/class/net/$link/queues"/rx-*/rps_cpus; do
			[ -w "$q" ] && echo 0 > "$q" 2>/dev/null || true
		done
	done
	sysctl -w net.ipv4.tcp_congestion_control=cubic 6>&- 8>&- >/dev/null 2>&1 || true
	sysctl -p /etc/sysctl.conf 6>&- 8>&- >/dev/null 2>&1 || true
	/etc/init.d/sysctl reload 6>&- 8>&- >/dev/null 2>&1 || true
	echo '{"success":true,"message":"Đã xóa cấu hình tối ưu và khôi phục sysctl mặc định OpenWrt!"}'
}

cmd_reconcile_rps() {
	[ "$(uci -q get system.@system[0].doanduy_opt_disabled 2>/dev/null)" = "1" ] && return 0
	detect_hw
	DOANDUY_RPS_ONLY=1 DOANDUY_SKIP_WWAN_RPS="${DOANDUY_SKIP_WWAN_RPS:-0}" apply_soc_tuning
	return 0
}

cmd_doctor() {
	detect_hw
	local _r="${DOANDUY_OPT_ROOT:-}"
	local _ct_used=0 _ct_max=0 _ct_pct=0 _off_verdict="SOFTPATH_FALLBACK"
	local _blockers="" _blocker_cnt=0 _add_b=""
	local _ov_rw=1 _ov_free_kb=-1 _tmp_free_kb=-1
	local _locks_busy="" _locks_unknown="" _lf="" _lbase="" _l_checked=0 _lrc=0
	local _mesh_role="standalone" _wwan_rat="none" _rf_cache=""

	[ -r "${_r}/proc/sys/net/netfilter/nf_conntrack_count" ] && _ct_used=$(tr -dc '0-9' < "${_r}/proc/sys/net/netfilter/nf_conntrack_count" 2>/dev/null || echo 0)
	[ -r "${_r}/proc/sys/net/netfilter/nf_conntrack_max" ] && _ct_max=$(tr -dc '0-9' < "${_r}/proc/sys/net/netfilter/nf_conntrack_max" 2>/dev/null || echo 0)
	case "${_ct_used:-0}" in ''|*[!0-9]*) _ct_used=0 ;; esac
	case "${_ct_max:-0}" in ''|*[!0-9]*) _ct_max=0 ;; esac
	if [ "$_ct_max" -gt 0 ]; then
		_ct_pct=$((_ct_used * 100 / _ct_max))
	fi

	# Keep fastpath check O(1); only fall back to nf_conntrack scan when small (<= 8192)
	if [ "$HW_ACCEL_ACTIVE" = "1" ] && [ "${HW_ACCEL_FLOWS:-0}" -gt 0 ]; then
		_off_verdict="FASTPATH_ACTIVE"
	elif [ "$HW_ACCEL_ACTIVE" = "1" ]; then
		_off_verdict="FASTPATH_READY_IDLE"
	elif [ -f "${_r}/tmp/run/doanduy_mtk_hnat/inhibited" ] || [ "$WAN_ACCEL_STATE" = "paused" ] || { [ -z "$_r" ] && mwan_owns_offload; }; then
		_off_verdict="FASTPATH_YIELDED"
	fi

	_doc_add_blocker() {
		case ",${_blockers}," in
			*,"$1",*) return 0 ;;
		esac
		_blockers="${_blockers:+${_blockers},}$1"
		_blocker_cnt=$((_blocker_cnt + 1))
	}

	if [ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] || \
	   [ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] || \
	   [ "$(uci -q get openclash.config.enable 2>/dev/null || echo 0)" = "1" ] || \
	   { [ -n "$(uci -q get homeproxy.config.routing_mode 2>/dev/null || true)" ] && [ "$(uci -q get homeproxy.config.routing_mode 2>/dev/null || true)" != "bypass_mainland_china_off" ] && [ "$(uci -q get homeproxy.config.main_node 2>/dev/null || echo nil)" != "nil" ]; }; then
		_doc_add_blocker "proxy_tproxy_active"
	fi
	if [ -f "${_r}/etc/config/sqm" ] && grep -qE "option[[:space:]]+enabled[[:space:]]+'?1'?" "${_r}/etc/config/sqm" 2>/dev/null; then
		_doc_add_blocker "stock_sqm_active"
	fi
	if [ -d "${_r}/var/run/mwan3" ] || [ -f "${_r}/var/run/mwan3.lock" ]; then
		_doc_add_blocker "conflicting_mwan3_active"
	fi
	if [ -r "${_r}/proc/modules" ] && grep -q '^batman_adv ' "${_r}/proc/modules" 2>/dev/null; then
		_doc_add_blocker "batman_adv_loaded"
	fi
	if [ -r "${_r}/proc/mounts" ] && awk '$2=="/overlay" && $4 ~ /(^|,)ro(,|$)/{found=1; exit} END{exit !found}' "${_r}/proc/mounts" 2>/dev/null; then
		_ov_rw=0
		_doc_add_blocker "overlay_readonly"
	fi
	if [ "$_ct_max" -gt 0 ] && [ "$_ct_pct" -ge 85 ]; then
		_doc_add_blocker "conntrack_near_full"
	fi
	case "$SOC_TYPE" in
		qualcomm_ppe|airoha_ppe|mediatek_filogic|mediatek_mt7621)
			if [ "$FLOW_HW" != "1" ] && ! { [ -z "$_r" ] && mwan_owns_offload; }; then
				case ",${_blockers}," in
					*,proxy_tproxy_active,*) ;;
					*) _doc_add_blocker "ppe_hw_flow_disabled" ;;
				esac
			fi
			;;
	esac

	if [ -d "${_r}/overlay" ]; then
		_ov_free_kb=$(df -Pk "${_r}/overlay" 2>/dev/null | awk 'NR==2 && $4~/^[0-9]+$/{print $4}')
	fi
	if [ -d "${_r}/tmp" ]; then
		_tmp_free_kb=$(df -Pk "${_r}/tmp" 2>/dev/null | awk 'NR==2 && $4~/^[0-9]+$/{print $4}')
	fi
	case "${_ov_free_kb:-}" in ''|*[!0-9]*) _ov_free_kb=-1 ;; esac
	case "${_tmp_free_kb:-}" in ''|*[!0-9]*) _tmp_free_kb=-1 ;; esac

	if command -v flock >/dev/null 2>&1; then
		for _lf in "${_r}/var/lock/doanduy_firewall.lock" "${_r}/var/lock/doanduy_device_opt.lock" "${_r}/var/lock/doanduy_dnsmasq.lock" "${_r}/var/lock/modem_at"*.lock; do
			[ -f "$_lf" ] && [ ! -L "$_lf" ] || continue
			_l_checked=$((_l_checked + 1))
			_lrc=0
			( exec 9<"$_lf" 2>/dev/null || exit 2; flock -n 9 2>/dev/null || exit 1 ) || _lrc=$?
			_lbase="${_lf##*/}"
			case "$_lrc" in
				0) ;;
				1) _locks_busy="${_locks_busy:+${_locks_busy},}${_lbase}" ;;
				*) _locks_unknown="${_locks_unknown:+${_locks_unknown},}${_lbase}" ;;
			esac
		done
	else
		_locks_unknown="flock_missing"
	fi
	[ -n "$_locks_busy" ] || _locks_busy="none"
	[ -n "$_locks_unknown" ] || _locks_unknown="none"
	[ -n "$_blockers" ] || _blockers="none"

	if [ -r "${_r}/tmp/auto_mesh_status.json" ] && command -v jsonfilter >/dev/null 2>&1; then
		_add_b=$(jsonfilter -i "${_r}/tmp/auto_mesh_status.json" -e '@.role' 2>/dev/null | tr -cd 'a-zA-Z0-9_-')
		[ -n "$_add_b" ] && _mesh_role="$_add_b"
	fi
	if [ "$_mesh_role" = "standalone" ]; then
		_add_b=$(uci -c "${_r}/etc/config" -q get doanduy_mesh.settings.role 2>/dev/null | tr -cd 'a-zA-Z0-9_-' || true)
		case "$_add_b" in
			controller|node) _mesh_role="$_add_b" ;;
		esac
		[ "$_mesh_role" = "standalone" ] && [ -e "${_r}/sys/class/net/dd_l2_tun" ] && _mesh_role="node"
	fi
	local _rf_now_s=0 _rf_mt=""
	[ -z "$_r" ] && _rf_now_s=$(date +%s 2>/dev/null || echo 0)
	for _rf_cache in "${_r}/tmp/duydoan5g_signal_cache_json" "${_r}"/tmp/duydoan5g_signal_cache_* "${_r}/tmp/duydoan5g_rf_status.cache"; do
		[ -f "$_rf_cache" ] && [ ! -L "$_rf_cache" ] && [ -r "$_rf_cache" ] || continue
		if [ -z "$_r" ] && command -v stat >/dev/null 2>&1; then
			_rf_st=$(stat -c '%u:%a:%s' "$_rf_cache" 2>/dev/null || echo "")
			case "$_rf_st" in
				0:*:*)
					_rf_mp="${_rf_st#0:}"
					_rf_mode="${_rf_mp%%:*}"
					_rf_sz="${_rf_mp#*:}"
					case "$_rf_mode" in ?[2367]?|??[2367]) continue ;; esac
					case "$_rf_sz" in ''|0|*[!0-9]*) continue ;; esac
					[ "$_rf_sz" -le 16384 ] 2>/dev/null || continue
					;;
				*) continue ;;
			esac
			_rf_mt=$(stat -c '%Y' "$_rf_cache" 2>/dev/null || echo "")
			case "$_rf_mt" in
				''|*[!0-9]*) continue ;;
				*) [ "${_rf_now_s:-0}" -gt 0 ] && [ $(( _rf_now_s - _rf_mt )) -gt 900 ] && continue ;;
			esac
		fi
		_rf_val=$(awk '
			{
				s = toupper($0)
				if (s ~ /5G[ _-]*SA/) { print "5G SA"; f=1; exit }
				if (s ~ /5G[ _-]*NSA|NR5G|ENDC/) { print "5G NSA"; f=1; exit }
				if (s ~ /LTE|4G/) { print "4G LTE"; f=1; exit }
				if (s ~ /WCDMA|UMTS|HSPA|3G/) { print "3G"; f=1; exit }
			}
			END { if (!f) print "none" }
		' "$_rf_cache" 2>/dev/null || echo "none")
		if [ -n "$_rf_val" ] && [ "$_rf_val" != "none" ]; then
			_wwan_rat="$_rf_val"
			break
		fi
	done

	json_init
	json_add_boolean "success" 1
	json_add_string "fastpath_verdict" "$_off_verdict"
	json_add_string "soc_type" "$SOC_TYPE"
	json_add_string "soc_label" "$SOC_LABEL"
	json_add_string "hw_accel_engine" "$HW_ACCEL_ENGINE"
	json_add_boolean "hw_accel_active" "$HW_ACCEL_ACTIVE"
	json_add_int "hw_accel_flows" "${HW_ACCEL_FLOWS:-0}"
	json_add_boolean "hw_accel_flows_known" "${HW_ACCEL_FLOWS_KNOWN:-0}"
	json_add_int "hw_accel_ppe_num" "${HW_ACCEL_PPE_NUM:-0}"
	json_add_string "hw_accel_ext_devs" "${HW_ACCEL_EXT_DEVS:-}"
	json_add_string "ecm_ipv4_state" "${ECM_IPV4_STATE:-unknown}"
	json_add_string "ecm_ipv6_state" "${ECM_IPV6_STATE:-unknown}"
	json_add_int "ecm_accelerated_ipv4" "${ECM_ACCEL_V4:--1}"
	json_add_int "ecm_accelerated_ipv6" "${ECM_ACCEL_V6:--1}"
	json_add_boolean "wifi_nss_enabled" "${ATH11K_NSS_ON:-0}"
	json_add_string "offload_mode" "$OFFLOAD_MODE"
	json_add_string "tcp_cc" "$TCP_CC"
	json_add_string "temp_c" "${TEMP_C:-N/A}"
	json_add_int "mem_total_mb" "${MEM_MB:-0}"
	json_add_int "mem_avail_mb" "${MEM_AVAIL_MB:-0}"
	json_add_int "conntrack_used" "$_ct_used"
	json_add_int "conntrack_max" "$_ct_max"
	json_add_int "conntrack_pct" "$_ct_pct"
	json_add_boolean "overlay_rw" "$_ov_rw"
	json_add_int "overlay_free_kb" "$_ov_free_kb"
	json_add_int "tmp_free_kb" "$_tmp_free_kb"
	json_add_string "locks_busy" "$_locks_busy"
	json_add_string "locks_unknown" "$_locks_unknown"
	json_add_int "locks_checked" "$_l_checked"
	json_add_string "softpath_blockers" "$_blockers"
	json_add_int "blocker_count" "$_blocker_cnt"
	json_add_string "mesh_role" "$_mesh_role"
	json_add_string "wwan_rat" "$_wwan_rat"
	json_add_string "wan_driver" "${WAN_DRIVER:-}"
	json_add_string "wan_rps_mask" "${WAN_RPS_MASK:-}"
	json_add_boolean "thermal_guard_active" "${THERMAL_GUARD_ACTIVE:-0}"
	json_dump
}

case "$1" in
	status) cmd_status ;;
	doctor) cmd_doctor ;;
	apply)  with_opt_lock 1 cmd_apply explicit ;;
	apply_boot)
		[ "$(uci -q get system.@system[0].doanduy_opt_disabled 2>/dev/null)" = "1" ] && exit 0
		if [ "${DOANDUY_IN_HP_LOCK:-0}" = "1" ]; then
			with_opt_lock 0 cmd_apply boot >/dev/null 2>&1
		else
			with_opt_lock 1 cmd_apply boot >/dev/null 2>&1
		fi
		;;
	reconcile_rps)
		if [ "${DOANDUY_IN_HP_LOCK:-0}" = "1" ]; then
			with_opt_lock 0 cmd_reconcile_rps >/dev/null 2>&1
		else
			with_opt_lock 1 cmd_reconcile_rps >/dev/null 2>&1
		fi
		;;
	offload) cmd_offload "$2" ;;
	reset)  with_opt_lock 1 cmd_reset ;;
	*)      cmd_status ;;
esac
# [/VERIFIED-GOLDEN]
