#!/bin/sh
# Shared conservative hardware offload & SoC classifier (SSOT for device_opt.sh, auto_mesh, doanduy_mwan, status badges)
# Returns one of: qca_nss | mtk_vendor_hnat | qcom_ppe | airoha_ppe | mtk_ppe | software | unknown

_doanduy_offload_root() {
	printf '%s' "${DOANDUY_OFFLOAD_ROOT:-}"
}

_doanduy_read_dt_compat() {
	local _r _p
	_r=$(_doanduy_offload_root)
	for _p in "${_r}/sys/firmware/devicetree/base/compatible" "${_r}/proc/device-tree/compatible"; do
		if [ -r "$_p" ]; then
			tr '\000' '\n' < "$_p" 2>/dev/null || true
			return 0
		fi
	done
	return 1
}

_doanduy_read_cpuinfo() {
	local _r
	_r=$(_doanduy_offload_root)
	[ -r "${_r}/proc/cpuinfo" ] && cat "${_r}/proc/cpuinfo" 2>/dev/null || true
}

_doanduy_read_arch() {
	if [ -n "${DOANDUY_OFFLOAD_ARCH:-}" ]; then
		printf '%s' "$DOANDUY_OFFLOAD_ARCH"
	else
		uname -m 2>/dev/null || echo ""
	fi
}

_doanduy_list_modules() {
	if [ -n "${DOANDUY_OFFLOAD_ROOT:-}" ]; then
		[ -r "${DOANDUY_OFFLOAD_ROOT}/proc/modules" ] && awk '{print $1}' "${DOANDUY_OFFLOAD_ROOT}/proc/modules" 2>/dev/null || true
	elif command -v lsmod >/dev/null 2>&1; then
		lsmod 2>/dev/null | awk 'NR>1{print $1}' || true
	fi
}

doanduy_has_active_qca_nss() {
	local _r _mods
	_r=$(_doanduy_offload_root)
	if [ -d "${_r}/sys/module/ecm" ] || [ -d "${_r}/sys/module/qca_nss_drv" ] || \
	   [ -d "${_r}/sys/kernel/debug/ecm" ] || [ -d "${_r}/sys/kernel/debug/qca-nss-drv" ]; then
		return 0
	fi
	_mods=$(_doanduy_list_modules)
	[ -n "$_mods" ] && printf '%s\n' "$_mods" | grep -qE '^(ecm|qca_nss_drv)$' && return 0
	return 1
}

# Check whether Qualcomm ECM routed IPv4 front-end is actively accelerating (not soft-paused).
# Falls back to module/debugfs presence when front_end_ipv4_stop is absent (e.g. minimal mocks).
doanduy_is_qca_ecm_frontend_active() {
	local _r _v4 _mods
	_r=$(_doanduy_offload_root)
	if [ -r "${_r}/sys/kernel/debug/ecm/front_end_ipv4_stop" ]; then
		_v4=$(tr -d ' \t\r\n' < "${_r}/sys/kernel/debug/ecm/front_end_ipv4_stop" 2>/dev/null || true)
		case "$_v4" in
			0) return 0 ;;
			1) return 1 ;;
		esac
	fi
	if [ -d "${_r}/sys/module/ecm" ] || [ -d "${_r}/sys/kernel/debug/ecm" ]; then
		return 0
	fi
	_mods=$(_doanduy_list_modules)
	[ -n "$_mods" ] && printf '%s\n' "$_mods" | grep -qE '^ecm$' && return 0
	return 1
}

doanduy_has_ath11k_nss_offload() {
	local _r _v
	_r=$(_doanduy_offload_root)
	[ -r "${_r}/sys/module/ath11k/parameters/nss_offload" ] || return 1
	_v=$(tr -d ' \t\r\n' < "${_r}/sys/module/ath11k/parameters/nss_offload" 2>/dev/null || true)
	[ "$_v" = "1" ]
}

doanduy_has_active_mtk_hnat() {
	local _r _ht _mods _has_mod=0
	_r=$(_doanduy_offload_root)
	# Explicit runtime hook_toggle check takes precedence over module presence
	if [ -r "${_r}/sys/kernel/debug/hnat/hook_toggle" ]; then
		_ht=$(tr 'A-Z' 'a-z' < "${_r}/sys/kernel/debug/hnat/hook_toggle" 2>/dev/null | tr -d ' \t\r\n')
		case "$_ht" in
			*enabled*|1|on|true) return 0 ;;
			*disabled*|0|off|false|"") return 1 ;;
		esac
	fi
	if [ -d "${_r}/sys/module/mtkhnat" ] || [ -d "${_r}/sys/module/mediatek_hnat" ] || [ -d "${_r}/sys/module/mtk_hnat" ] || \
	   [ -d "${_r}/sys/kernel/debug/hnat" ] || [ -d "${_r}/sys/kernel/debug/mtkhnat" ]; then
		_has_mod=1
	else
		_mods=$(_doanduy_list_modules)
		[ -n "$_mods" ] && printf '%s\n' "$_mods" | grep -qE '^(mtkhnat|mediatek_hnat|mtk_hnat)$' && _has_mod=1
	fi
	[ "$_has_mod" = "1" ] && return 0
	return 1
}

doanduy_read_wed_state() {
	local _r _p _v
	_r=$(_doanduy_offload_root)
	for _p in "${_r}/sys/module/mt7996e/parameters/wed_enable" "${_r}/sys/module/mt7915e/parameters/wed_enable"; do
		if [ -r "$_p" ]; then
			_v=$(tr -d ' \t\r\n' < "$_p" 2>/dev/null)
			if [ "$_v" = "Y" ] || [ "$_v" = "1" ]; then
				printf 'Y'
				return 0
			fi
		fi
	done
	for _p in "${_r}/sys/module/mtk_warp/parameters/wed_enable" "${_r}/proc/warp_ctrl/warp0/wed"; do
		if [ -r "$_p" ]; then
			_v=$(tr -d ' \t\r\n' < "$_p" 2>/dev/null)
			case "$_v" in
				Y|1|enabled|enable) printf 'Y'; return 0 ;;
			esac
		fi
	done
	printf 'N'
	return 1
}

doanduy_detect_offload_class() {
	local _r _dt _cpu _arch _mods _has_qcom_ppe=0 _is_host_non_embedded=0
	_r=$(_doanduy_offload_root)
	_dt=$(_doanduy_read_dt_compat)
	_arch=$(_doanduy_read_arch)

	# 1. Active Qualcomm Full-NSS / ECM always takes highest precedence
	if doanduy_has_active_qca_nss; then
		printf 'qca_nss'
		return 0
	fi

	# 2. Active proprietary MediaTek HNAT/WARP takes precedence over mainline PPE
	if doanduy_has_active_mtk_hnat; then
		printf 'mtk_vendor_hnat'
		return 0
	fi
	if [ -d "${_r}/sys/module/mt_wifi" ]; then
		printf 'mtk_vendor_hnat'
		return 0
	fi
	_mods=$(_doanduy_list_modules)
	if [ -n "$_mods" ] && printf '%s\n' "$_mods" | grep -qE '^mt_wifi$'; then
		printf 'mtk_vendor_hnat'
		return 0
	fi

	# Guard host architectures FIRST so add-on USB/PCIe mt76/mt7996e cards NEVER misclassify x86_64 or Rockchip as MediaTek PPE!
	case "$_arch" in
		x86_64|i[3-6]86)
			_is_host_non_embedded=1
			printf 'software'
			return 0
			;;
	esac
	if [ -n "$_dt" ] && printf '%s\n' "$_dt" | grep -qi 'rockchip'; then
		_is_host_non_embedded=1
		printf 'software'
		return 0
	fi

	# 3. QualcommBE native PPE (IPQ95xx / IPQ53xx Wi-Fi 7 kmod-qcom-ppe + ath12k PPE-DS)
	if [ -d "${_r}/sys/module/qcom_ppe" ] || ls "${_r}/etc/modules.d/"*qcom-ppe* >/dev/null 2>&1; then
		_has_qcom_ppe=1
	elif [ -n "$_mods" ] && printf '%s\n' "$_mods" | grep -qE '^qcom_ppe$'; then
		_has_qcom_ppe=1
	fi
	if [ "$_has_qcom_ppe" = "1" ]; then
		printf 'qcom_ppe'
		return 0
	fi

	# 4. Airoha native PPE (EN7523 / AN7581 / AN7583 / AN7589) — kept distinct from MediaTek IRQ affinity
	if [ -n "$_dt" ] && printf '%s\n' "$_dt" | grep -qiE '^airoha,(en7523|an758[139])'; then
		printf 'airoha_ppe'
		return 0
	fi

	# 5. MediaTek built-in Ethernet PPE (Filogic MT798x / MT7622 / MT7621)
	if [ -n "$_dt" ] && printf '%s\n' "$_dt" | grep -qiE '^mediatek,mt(798[1678]|7622|7621)|^mt7621-soc$'; then
		printf 'mtk_ppe'
		return 0
	fi
	if [ "$_is_host_non_embedded" = "0" ] && { [ -d "${_r}/sys/kernel/debug/ppe0" ] || [ -d "${_r}/sys/kernel/debug/mtk_ppe" ] || [ -d "${_r}/sys/kernel/debug/ppe" ]; }; then
		if [ -n "$_dt" ] && printf '%s\n' "$_dt" | grep -qiE 'airoha'; then
			printf 'airoha_ppe'
		else
			printf 'mtk_ppe'
		fi
		return 0
	fi

	# 6. Known software-only Qualcomm mainline / IPQ40xx / unported IPQ50xx-807x
	_cpu=$(_doanduy_read_cpuinfo)
	if printf '%s\n%s\n' "$_dt" "$_cpu" | grep -qiE 'ipq807|ipq60|ipq50|ipq53|ipq95|ipq40|qcom|qualcomm'; then
		printf 'software'
		return 0
	fi

	# 7. Unknown SoC: caller MUST preserve existing fw4 flow_offloading/flow_offloading_hw settings!
	printf 'unknown'
	return 0
}

# Echoes "<want_sw> <want_hw> <policy_reason>" or "keep keep unknown" when class is unknown
doanduy_resolve_fw4_flow_policy() {
	local _cls="${1:-}"
	[ -n "$_cls" ] || _cls=$(doanduy_detect_offload_class)
	case "$_cls" in
		qca_nss)         printf '0 0 qca_nss' ;;
		mtk_vendor_hnat) printf '0 0 mtk_vendor_hnat' ;;
		qcom_ppe)        printf '1 1 qcom_ppe' ;;
		airoha_ppe)      printf '1 1 airoha_ppe' ;;
		mtk_ppe)         printf '1 1 mtk_ppe' ;;
		software)        printf '1 0 software' ;;
		*)               printf 'keep keep unknown' ;;
	esac
}

# Runtime-accurate short badge for LuCI Mesh / OTA views:
# NSS | HNAT | PPE | HW-Flow | SW-Flow | CPU
doanduy_runtime_offload_badge() {
	local _r _cls _sw _hw
	_r=$(_doanduy_offload_root)
	_cls=$(doanduy_detect_offload_class)
	_sw="${1:-0}"
	_hw="${2:-0}"
	case "$_cls" in
		qca_nss)
			if [ -d "${_r}/sys/module/ecm" ] || [ -d "${_r}/sys/kernel/debug/ecm" ]; then
				printf 'NSS'
			else
				printf 'NSS-DRV'
			fi
			;;
		mtk_vendor_hnat)
			if doanduy_has_active_mtk_hnat; then
				printf 'HNAT'
			else
				printf 'CPU'
			fi
			;;
		qcom_ppe)
			if [ "$_sw" = "1" ] && [ "$_hw" = "1" ]; then
				printf 'PPE'
			elif [ "$_sw" = "1" ]; then
				printf 'SW-Flow'
			else
				printf 'CPU'
			fi
			;;
		airoha_ppe|mtk_ppe)
			if [ "$_sw" = "1" ] && [ "$_hw" = "1" ]; then
				printf 'HW-Flow'
			elif [ "$_sw" = "1" ]; then
				printf 'SW-Flow'
			else
				printf 'CPU'
			fi
			;;
		*)
			if [ "$_sw" = "1" ] && [ "$_hw" = "1" ]; then
				printf 'HW-Flow'
			elif [ "$_sw" = "1" ]; then
				printf 'SW-Flow'
			else
				printf 'CPU'
			fi
			;;
	esac
}

# Return 0 only if a wireless netdev path has active UP/carrier evidence.
_doanduy_wl_netdev_active() {
	local _np="$1" _fl="" _car="" _op=""
	[ -d "$_np" ] || return 1
	if [ -r "${_np}/flags" ]; then
		_fl=$(tr -d ' \t\r\n' < "${_np}/flags" 2>/dev/null || echo 0)
		[ $(( ${_fl:-0} & 1 )) -ne 0 ] 2>/dev/null || return 1
	fi
	if [ -r "${_np}/carrier" ]; then
		_car=$(tr -d ' \t\r\n' < "${_np}/carrier" 2>/dev/null || echo "")
		[ "$_car" = "1" ] && return 0
		[ "$_car" = "0" ] && return 1
	fi
	if [ -r "${_np}/operstate" ]; then
		_op=$(tr 'A-Z' 'a-z' < "${_np}/operstate" 2>/dev/null | tr -d ' \t\r\n')
		case "$_op" in
			up|unknown) return 0 ;;
			*) return 1 ;;
		esac
	fi
	return 1
}

# Check whether a live wireless-backed software mesh/donor tunnel (dd_l2_*, dd_bh_*, dd_dw_*) exists.
doanduy_mesh_has_wireless_tunnel() {
	local _r _p _d _ul _bp _bpn
	_r=$(_doanduy_offload_root)
	for _p in "${_r}/sys/class/net"/dd_l2_* "${_r}/sys/class/net"/dd_bh_*; do
		[ -e "$_p" ] || continue
		_d="${_p##*/}"
		_ul=""
		if [ -r "${_r}/sys/class/net/${_d}/lower_dev" ]; then
			_ul=$(tr -d ' \t\r\n' < "${_r}/sys/class/net/${_d}/lower_dev" 2>/dev/null || true)
		elif [ -r "${_r}/sys/class/net/${_d}/iflink" ] && command -v ip >/dev/null 2>&1 && [ -z "$_r" ]; then
			_ul=$(ip -d link show "$_d" 2>/dev/null | sed -n 's/.* dev \([A-Za-z0-9_.-]*\).*/\1/p' | head -n1)
		fi
		case "$_ul" in
			apcli*|ra*|rax*|rai*|phy*|wlan*|wl*|sta*|mesh*)
				return 0
				;;
			br-meshbh|"")
				for _bp in "${_r}/sys/class/net/br-meshbh/brif"/*; do
					[ -e "$_bp" ] || continue
					_bpn="${_bp##*/}"
					case "$_bpn" in
						apcli*|ra*|rax*|rai*|phy*|wlan*|wl*|sta*|mesh*)
							_doanduy_wl_netdev_active "${_r}/sys/class/net/${_bpn}" && return 0
							;;
					esac
				done
				[ "$_ul" = "br-meshbh" ] && continue
				# If no lower_dev hint is readable, require UP/carrier evidence on STA wireless netdev
				if [ -z "$_ul" ]; then
					for _bp in "${_r}/sys/class/net"/apcli* "${_r}/sys/class/net"/phy*-sta*; do
						[ -e "$_bp" ] || continue
						_doanduy_wl_netdev_active "$_bp" && return 0
					done
				fi
				;;
		esac
	done
	return 1
}

# Verify PID in daemon.pid belongs to doanduy_mwan (prevents PID reuse false positives).
_doanduy_is_live_mwan_pid() {
	local _r="$1" _pid="$2" _cmd=""
	case "$_pid" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_pid" -ge 2 ] 2>/dev/null || return 1
	[ -r "${_r}/proc/${_pid}/cmdline" ] || return 1
	_cmd=$(tr '\000' ' ' < "${_r}/proc/${_pid}/cmdline" 2>/dev/null || true)
	case "$_cmd" in
		*doanduy_mwan*daemon*) return 0 ;;
		*) return 1 ;;
	esac
}

# Shared leaf-level MediaTek vendor HNAT hook_toggle reconciler.
# Lock order (strictly leaf): doanduy_mtk_hnat.lock -> hnat-detect.lock (contends with ucode fs.lock('x')).
# Fails closed (exit 75) when flock is missing or busy. Never touches rxppd bridge membership.
# Usage: doanduy_reconcile_mtk_hnat [mesh_wl_tun|mwan|usb_wwan] [1|0]
# Exit codes: 0 = ok, 2 = ok (hook_toggle state changed), 75 = lock/read deferred, 1 = write failed (state retained)
doanduy_reconcile_mtk_hnat() {
	local _reason="${1:-}" _want="${2:-}"
	local _r _hook _dir _l1 _l2 _rc=0
	_r=$(_doanduy_offload_root)
	_hook="${DOANDUY_MTK_HNAT_HOOK_PATH:-${_r}/sys/kernel/debug/hnat/hook_toggle}"
	[ -e "$_hook" ] || return 0
	_dir="${DOANDUY_MTK_HNAT_RUN_DIR:-${_r}/tmp/run/doanduy_mtk_hnat}"
	_l1="${DOANDUY_MTK_HNAT_LOCK:-/var/lock/doanduy_mtk_hnat.lock}"
	_l2="${DOANDUY_HNAT_DETECT_LOCK:-/var/run/hnat-detect.lock}"
	mkdir -p "$_dir" "$(dirname "$_l1")" "$(dirname "$_l2")" 2>/dev/null || true

	(
		_flk_wait() {
			local _fd="$1" _i=0 _max=5 _use_us=0
			# H3: fail closed if flock is absent — never write unlocked!
			command -v flock >/dev/null 2>&1 || return 75
			if command -v usleep >/dev/null 2>&1; then
				_use_us=1
				_max=25
			fi
			while ! flock -x -n "$_fd" 2>/dev/null; do
				_i=$((_i + 1))
				[ "$_i" -ge "$_max" ] && return 75
				if [ "$_use_us" = "1" ]; then
					usleep 200000 2>/dev/null || sleep 1
				else
					sleep 1
				fi
			done
			return 0
		}
		exec 5>"$_l1" || exit 75
		_flk_wait 5 || exit 75
		exec 6>"$_l2" || exit 75
		_flk_wait 6 || exit 75

		# 1) Apply explicit caller reason update
		case "$_reason" in
			mesh_wl_tun|mwan|usb_wwan)
				if [ "$_want" = "1" ]; then
					printf '1\n' > "${_dir}/${_reason}.inhibit" 2>/dev/null || true
				elif [ "$_want" = "0" ]; then
					rm -f "${_dir}/${_reason}.inhibit" 2>/dev/null || true
				fi
				;;
		esac

		# 2) Self-discovering live wireless tunnel state (H1) & runtime MWAN ownership check (M4)
		local _mesh_inh=0 _mwan_inh=0 _usb_inh=0 _tacc_fp="" _mwan_en="" _mwan_dir="" _mwan_pid_f="" _mwan_st_f="" _mpid="" _st_ts=0 _up_s=0
		if [ "$_reason" = "usb_wwan" ] && [ "$_want" = "1" ]; then
			_usb_inh=1
		elif [ "$_reason" = "usb_wwan" ] && [ "$_want" = "0" ]; then
			_usb_inh=0
		elif [ -f "${_dir}/usb_wwan.inhibit" ]; then
			_usb_inh=1
		fi
		if [ "$_reason" = "mesh_wl_tun" ] && [ "$_want" = "0" ]; then
			_mesh_inh=0
		elif [ "${DOANDUY_MTK_HNAT_TRUST_MARKERS:-0}" = "1" ]; then
			[ -f "${_dir}/mesh_wl_tun.inhibit" ] && _mesh_inh=1
		else
			if doanduy_mesh_has_wireless_tunnel; then
				[ -f "${_dir}/mesh_wl_tun.inhibit" ] || printf '1\n' > "${_dir}/mesh_wl_tun.inhibit" 2>/dev/null || true
				_mesh_inh=1
			else
				rm -f "${_dir}/mesh_wl_tun.inhibit" 2>/dev/null || true
				_mesh_inh=0
			fi
		fi

		if [ "$_reason" = "mwan" ] && [ "$_want" = "1" ]; then
			_mwan_inh=1
		elif [ "$_reason" = "mwan" ] && [ "$_want" = "0" ]; then
			_mwan_inh=0
		else
			_mwan_dir="${DOANDUY_MWAN_RUN_DIR:-${_r}/var/run/doanduy_mwan}"
			_mwan_pid_f="${_mwan_dir}/daemon.pid"
			_mwan_st_f="${_mwan_dir}/mtk_hnat_steering"
			if [ "${DOANDUY_MTK_HNAT_TRUST_MARKERS:-0}" = "1" ]; then
				[ -f "${_dir}/mwan.inhibit" ] && _mwan_inh=1
			elif [ -f "${_dir}/mwan.inhibit" ] || [ -f "$_mwan_st_f" ]; then
				# M4-A: recover missing mwan.inhibit from live mtk_hnat_steering + verified daemon.pid
				if [ -n "${DOANDUY_MWAN_UCI_ENABLED+x}" ]; then
					_mwan_en="$DOANDUY_MWAN_UCI_ENABLED"
				else
					_mwan_en=$(uci -q get doanduy_mwan.main.enabled 2>/dev/null || echo "")
				fi
				if [ "$_mwan_en" != "1" ] || [ ! -f "$_mwan_st_f" ]; then
					rm -f "${_dir}/mwan.inhibit" 2>/dev/null || true
					_mwan_inh=0
				elif [ -f "$_mwan_pid_f" ]; then
					_mpid=$(tr -cd '0-9' < "$_mwan_pid_f" 2>/dev/null || true)
					if [ -n "$_mpid" ] && _doanduy_is_live_mwan_pid "$_r" "$_mpid"; then
						[ -f "${_dir}/mwan.inhibit" ] || printf '1\n' > "${_dir}/mwan.inhibit" 2>/dev/null || true
						_mwan_inh=1
					else
						rm -f "${_dir}/mwan.inhibit" "$_mwan_st_f" 2>/dev/null || true
						_mwan_inh=0
					fi
				else
					_st_ts=$(tr -cd '0-9' < "$_mwan_st_f" 2>/dev/null || echo 0)
					[ -r "${_r}/proc/uptime" ] && read -r _up_s _ < "${_r}/proc/uptime" 2>/dev/null || read -r _up_s _ < /proc/uptime 2>/dev/null || _up_s=0
					_up_s="${_up_s%%.*}"
					case "$_up_s" in ''|*[!0-9]*) _up_s=0 ;; esac
					case "$_st_ts" in ''|*[!0-9]*) _st_ts=0 ;; esac
					if [ "$_st_ts" -gt 0 ] && [ "$_up_s" -ge "$_st_ts" ] && [ $((_up_s - _st_ts)) -le 15 ]; then
						[ -f "${_dir}/mwan.inhibit" ] || printf '1\n' > "${_dir}/mwan.inhibit" 2>/dev/null || true
						_mwan_inh=1
					else
						rm -f "${_dir}/mwan.inhibit" "$_mwan_st_f" 2>/dev/null || true
						_mwan_inh=0
					fi
				fi
			fi
		fi

		# 3) Strictly parse current hook_toggle state (M3: defer on unreadable/unknown)
		[ -r "$_hook" ] || exit 75
		local _raw="" _cur="" _changed=0
		_raw=$(tr 'A-Z' 'a-z' < "$_hook" 2>/dev/null | tr -d ' \t\r\n')
		case "$_raw" in
			*enabled*|1|on|true) _cur="1" ;;
			*disabled*|0|off|false) _cur="0" ;;
			*) exit 75 ;;
		esac

		# 4) Respect explicit administrative TurboACC disablement
		if [ -n "${DOANDUY_MTK_HNAT_TURBOACC_FP+x}" ]; then
			_tacc_fp="$DOANDUY_MTK_HNAT_TURBOACC_FP"
		else
			_tacc_fp=$(uci -q get turboacc.config.fastpath 2>/dev/null || true)
		fi
		case "$_tacc_fp" in
			disabled|none|off)
				[ -f "${_dir}/orig_enabled" ] && printf '0\n' > "${_dir}/orig_enabled" 2>/dev/null || true
				;;
		esac

		# 5) Reconcile without redundant writes; retain recovery state on write failure (M3)
		if [ "$_mesh_inh" = "1" ] || [ "$_mwan_inh" = "1" ] || [ "$_usb_inh" = "1" ]; then
			if [ ! -f "${_dir}/inhibited" ]; then
				# Require durable atomic snapshot before disabling an originally enabled hook
				_oe_tmp="${_dir}/orig_enabled.tmp.$$"
				_in_tmp="${_dir}/inhibited.tmp.$$"
				if [ ! -d "${_dir}/orig_enabled" ] && [ ! -d "${_dir}/inhibited" ] && printf '%s\n' "$_cur" > "$_oe_tmp" 2>/dev/null && mv -f "$_oe_tmp" "${_dir}/orig_enabled" 2>/dev/null && printf '1\n' > "$_in_tmp" 2>/dev/null && mv -f "$_in_tmp" "${_dir}/inhibited" 2>/dev/null; then
					:
				else
					rm -f "$_oe_tmp" "$_in_tmp" "${_dir}/inhibited" 2>/dev/null || true
					[ "$_cur" = "1" ] && exit 1
				fi
			fi
			if [ "$_cur" = "1" ]; then
				if [ -w "$_hook" ] && printf '0\n' > "$_hook" 2>/dev/null; then
					_changed=1
				else
					exit 1
				fi
			fi
		else
			if [ -f "${_dir}/inhibited" ]; then
				local _orig="0"
				_orig=$(tr -cd '01' < "${_dir}/orig_enabled" 2>/dev/null || echo 0)
				case "$_tacc_fp" in
					disabled|none|off)
						rm -f "${_dir}/inhibited" "${_dir}/orig_enabled" 2>/dev/null || true
						;;
					*)
						if [ "$_orig" != "1" ] || [ "$_cur" = "1" ]; then
							rm -f "${_dir}/inhibited" "${_dir}/orig_enabled" 2>/dev/null || true
						elif [ -w "$_hook" ] && printf '1\n' > "$_hook" 2>/dev/null; then
							rm -f "${_dir}/inhibited" "${_dir}/orig_enabled" 2>/dev/null || true
							_changed=1
						else
							# Retain inhibited & orig_enabled so future reconciles retry restore
							exit 1
						fi
						;;
				esac
			fi
		fi
		[ "$_changed" = "1" ] && exit 2
		exit 0
	) || _rc=$?
	return "$_rc"
}

# Dynamically align dhcp.lan.ra_default with live WAN IPv6 default-route availability:
# 0 = IPv4-only WAN (never advertise fake IPv6 default GW -> zero 4-5s browser stalls)
# 2 = WAN has IPv6 default route (NAT66 ULA works with zero odhcpd log spam)
doanduy_reconcile_lan_ra_default() {
	[ -f /etc/config/dhcp ] || return 0
	[ "$(cat /tmp/doanduy_mesh_svc_mode 2>/dev/null | tr -d ' \r\n')" = "l2_node" ] && return 0
	[ -f /etc/config/doanduy_mesh_saved_svc ] && return 0
	[ "$(uci -q get dhcp.lan.ignore 2>/dev/null || echo 0)" = "1" ] && return 0
	[ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] && return 0
	[ "$(uci -q get passwall.@global[0].enabled 2>/dev/null || echo 0)" = "1" ] && return 0
	local _want_ra="0" _cur_ra="" _lk="${DOANDUY_DNSMASQ_LOCK:-/var/lock/doanduy_dnsmasq.lock}" _wi=0 _chg=0 _mwan_en="" _mwan_v6=""
	ip -6 route show default 2>/dev/null | grep -q '^default ' && _want_ra="2"
	if [ "$_want_ra" != "0" ]; then
		_mwan_en=$(uci -q get doanduy_mwan.main.enabled 2>/dev/null || echo 0)
		_mwan_v6=$(uci -q get doanduy_mwan.main.ipv6_mode 2>/dev/null || echo "")
		if [ "$_mwan_en" = "1" ] && { [ -z "$_mwan_v6" ] || [ "$_mwan_v6" = "block_leak" ]; }; then
			_want_ra="0"
		elif command -v nft >/dev/null 2>&1 && { nft list table ip6 doanduy_mwan6 2>/dev/null; nft list table inet doanduy_mwan6 2>/dev/null; } | grep -q 'admin-prohibited'; then
			_want_ra="0"
		fi
	fi
	_cur_ra=$(uci -q get dhcp.lan.ra_default 2>/dev/null || echo 0)
	[ "$_cur_ra" = "$_want_ra" ] && return 0
	mkdir -p "$(dirname "$_lk")" 2>/dev/null || true
	(
		if command -v flock >/dev/null 2>&1; then
			{ command exec 6>>"$_lk"; } 2>/dev/null || exit 0
			while ! flock -x -n 6 2>/dev/null; do
				_wi=$((_wi + 1))
				[ "$_wi" -ge 15 ] && exit 0
				usleep 100000 2>/dev/null || sleep 1
			done
		fi
		_cur_ra=$(uci -q get dhcp.lan.ra_default 2>/dev/null || echo 0)
		[ "$_cur_ra" = "$_want_ra" ] && exit 0
		if ! command -v doanduy_uci_tx_ops_argv >/dev/null 2>&1 && [ -r /usr/lib/doanduy_uci_tx.sh ]; then
			. /usr/lib/doanduy_uci_tx.sh 2>/dev/null || true
		fi
		if command -v doanduy_uci_tx_ops_argv >/dev/null 2>&1; then
			doanduy_uci_tx_ops_argv dhcp "set lan.ra_default=${_want_ra}" >/dev/null 2>&1 || exit 1
		else
			uci -q set "dhcp.lan.ra_default=${_want_ra}" 2>/dev/null || exit 1
			uci commit dhcp 2>/dev/null || exit 1
		fi
		exit 2
	) || _chg=$?
	if [ "$_chg" -eq 2 ] && [ -x /etc/init.d/odhcpd ]; then
		( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; /etc/init.d/odhcpd reload >/dev/null 2>&1 || true )
	fi
	return 0
}
