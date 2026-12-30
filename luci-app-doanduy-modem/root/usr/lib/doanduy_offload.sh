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

# Check whether a live wireless-backed software mesh/donor tunnel (dd_l2_*, dd_bh_*, dd_dw_*) exists.
doanduy_mesh_has_wireless_tunnel() {
	local _r _p _d _ul _bp _bpn
	_r=$(_doanduy_offload_root)
	for _p in "${_r}/sys/class/net"/dd_l2_* "${_r}/sys/class/net"/dd_bh_* "${_r}/sys/class/net"/dd_dw_*; do
		[ -e "$_p" ] || continue
		_d="${_p##*/}"
		_ul=""
		if [ -r "${_r}/sys/class/net/${_d}/iflink" ] && command -v ip >/dev/null 2>&1 && [ -z "$_r" ]; then
			_ul=$(ip -d link show "$_d" 2>/dev/null | sed -n 's/.* dev \([A-Za-z0-9_.-]*\).*/\1/p' | head -n1)
		elif [ -r "${_r}/sys/class/net/${_d}/lower_dev" ]; then
			_ul=$(tr -d ' \t\r\n' < "${_r}/sys/class/net/${_d}/lower_dev" 2>/dev/null || true)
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
						apcli*|ra*|rax*|rai*|phy*|wlan*|wl*|sta*|mesh*) return 0 ;;
					esac
				done
				[ "$_ul" = "br-meshbh" ] && continue
				# If no lower_dev hint is readable (e.g. generic gretap over STA), treat any live STA wireless carrier as wireless-backed
				if [ -z "$_ul" ]; then
					for _bp in "${_r}/sys/class/net"/apcli* "${_r}/sys/class/net"/phy*-sta*; do
						[ -e "$_bp" ] && return 0
					done
				fi
				;;
		esac
	done
	return 1
}

# Shared leaf-level MediaTek vendor HNAT hook_toggle reconciler.
# Lock order (strictly leaf): doanduy_mtk_hnat.lock -> hnat-detect.lock (contends with ucode fs.lock('x')).
# Never touches rxppd bridge membership (hnat-detect owns rxppd exclusively).
# Usage: doanduy_reconcile_mtk_hnat [mesh_wl_tun|mwan] [1|0]
# Exit codes: 0 = ok, 2 = ok (hook_toggle state changed), 75 = lock busy (deferred, no unlocked write)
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
			command -v flock >/dev/null 2>&1 || return 0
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
			mesh_wl_tun|mwan)
				if [ "$_want" = "1" ]; then
					printf '1\n' > "${_dir}/${_reason}.inhibit" 2>/dev/null || true
				elif [ "$_want" = "0" ]; then
					rm -f "${_dir}/${_reason}.inhibit" 2>/dev/null || true
				fi
				;;
		esac

		# 2) Crash-safe live validation of stale inhibit markers
		local _mesh_inh=0 _mwan_inh=0 _tacc_fp="" _mwan_en=""
		if [ -f "${_dir}/mesh_wl_tun.inhibit" ]; then
			if [ "${DOANDUY_MTK_HNAT_TRUST_MARKERS:-0}" = "1" ] || doanduy_mesh_has_wireless_tunnel; then
				_mesh_inh=1
			else
				rm -f "${_dir}/mesh_wl_tun.inhibit" 2>/dev/null || true
			fi
		fi
		if [ -f "${_dir}/mwan.inhibit" ]; then
			if [ "${DOANDUY_MTK_HNAT_TRUST_MARKERS:-0}" = "1" ]; then
				_mwan_inh=1
			else
				_mwan_en=$(uci -q get doanduy_mwan.main.enabled 2>/dev/null || echo "")
				if [ "$_mwan_en" = "1" ]; then
					_mwan_inh=1
				else
					rm -f "${_dir}/mwan.inhibit" 2>/dev/null || true
				fi
			fi
		fi

		# 3) Read current hook_toggle state (enabled/1 -> 1, disabled/0 -> 0)
		local _raw="" _cur="0" _changed=0
		_raw=$(tr 'A-Z' 'a-z' < "$_hook" 2>/dev/null | tr -d ' \t\r\n')
		case "$_raw" in
			*enabled*|1|on|true) _cur="1" ;;
			*) _cur="0" ;;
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

		# 5) Reconcile without redundant writes
		if [ "$_mesh_inh" = "1" ] || [ "$_mwan_inh" = "1" ]; then
			if [ ! -f "${_dir}/inhibited" ]; then
				printf '%s\n' "$_cur" > "${_dir}/orig_enabled" 2>/dev/null || true
				printf '1\n' > "${_dir}/inhibited" 2>/dev/null || true
			fi
			if [ "$_cur" = "1" ] && [ -w "$_hook" ]; then
				printf '0\n' > "$_hook" 2>/dev/null && _changed=1 || true
			fi
		else
			if [ -f "${_dir}/inhibited" ]; then
				local _orig="0"
				_orig=$(tr -cd '01' < "${_dir}/orig_enabled" 2>/dev/null || echo 0)
				rm -f "${_dir}/inhibited" "${_dir}/orig_enabled" 2>/dev/null || true
				if [ "$_orig" = "1" ] && [ "$_cur" != "1" ]; then
					case "$_tacc_fp" in
						disabled|none|off) ;;
						*)
							[ -w "$_hook" ] && printf '1\n' > "$_hook" 2>/dev/null && _changed=1 || true
							;;
					esac
				fi
			fi
		fi
		[ "$_changed" = "1" ] && exit 2
		exit 0
	) || _rc=$?
	return "$_rc"
}
