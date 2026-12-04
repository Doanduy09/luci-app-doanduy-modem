#!/bin/sh
# [VERIFIED-GOLDEN: part4-tailscale-auto-provisioner | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Universal Tailscale Auto-Provisioner & Debian VM Mesh Bridge
. /usr/share/libubox/jshn.sh

LOCK_FILE="/var/run/doanduy_remote_auto.lock"
TS_PRIV_ROOT="/var/run/doanduy_ts_priv"
TS_PENDING_MARKER="${TS_PRIV_ROOT}/pending_bak"
VAULT_FILE="/etc/config/doanduy_vault"
SECRETS_FILE="/etc/config/router_secrets.conf"
PERS_VAULT="/etc/config/personal_vault.conf"
LEGACY_VAULT="/etc/config/vault.conf"
TS_KEY_FILE="/etc/config/tailscale_authkey"
TS_DIS_FLAG="/etc/config/tailscale_disabled"

mkdir -p /var/run /etc/config /etc/tailscale /var/lib/tailscale 2>/dev/null

exec 8>"$LOCK_FILE"
if [ "$1" = "ensure" ] || [ "$1" = "retire_pending" ]; then
	flock -n 8 2>/dev/null || exit 0
else
	_rl=0
	while ! flock -n 8 2>/dev/null; do
		_rl=$((_rl + 1))
		if [ "$_rl" -ge 15 ]; then
			echo '{"success":false,"message":"Đang có tiến trình Tailscale khác chạy, vui lòng thử lại sau."}'
			exit 1
		fi
		sleep 1
	done
fi

ensure_ts_priv_root() {
	[ ! -L "$TS_PRIV_ROOT" ] || return 1
	(umask 077; mkdir -p "$TS_PRIV_ROOT" && chmod 700 "$TS_PRIV_ROOT") 2>/dev/null || return 1
	[ ! -L "$TS_PRIV_ROOT" ] && [ -d "$TS_PRIV_ROOT" ]
}

retire_pending_ts_bak() {
	local keep_name="${1:-}"
	[ ! -L "$TS_PRIV_ROOT" ] && [ -d "$TS_PRIV_ROOT" ] || return 0
	local _mk_name="" _d="" _bn="" _target="" _ret=0
	if [ ! -L "$TS_PENDING_MARKER" ] && [ -f "$TS_PENDING_MARKER" ]; then
		_mk_name=$(head -n1 "$TS_PENDING_MARKER" 2>/dev/null | tr -d '\r\n')
	fi
	# Holding exclusive LOCK_FILE: sweep stale/untracked run.* dirs except keep_name AND NEVER erase failed-restore backups!
	for _d in "${TS_PRIV_ROOT}"/run.*; do
		[ -e "$_d" ] || [ -L "$_d" ] || continue
		_bn="${_d##*/}"
		printf '%s' "$_bn" | grep -qE '^run\.[A-Za-z0-9_-]{6}$' || continue
		[ -n "$keep_name" ] && [ "$_bn" = "$keep_name" ] && continue
		[ -e "${_d}/.preserve_failed_restore" ] && continue
		if [ ! -L "$_d" ] && [ -d "$_d" ]; then
			rm -rf "$_d" 2>/dev/null || true
		fi
	done
	# Only remove the marker AFTER confirming its referenced backup directory no longer exists!
	if [ ! -L "$TS_PENDING_MARKER" ] && [ -f "$TS_PENDING_MARKER" ]; then
		if [ -z "$keep_name" ] || [ "$_mk_name" != "$keep_name" ]; then
			if printf '%s' "$_mk_name" | grep -qE '^run\.[A-Za-z0-9_-]{6}$'; then
				_target="${TS_PRIV_ROOT}/${_mk_name}"
				if [ ! -e "$_target" ]; then
					rm -f "$TS_PENDING_MARKER" 2>/dev/null || _ret=1
				else
					_ret=1
				fi
			else
				rm -f "$TS_PENDING_MARKER" 2>/dev/null || _ret=1
			fi
		fi
	fi
	return "$_ret"
}

ts_status_json_bounded() {
	local ts_bin="$1"
	if command -v timeout >/dev/null 2>&1; then
		timeout 2 "$ts_bin" status --json 2>/dev/null
	else
		"$ts_bin" status --json 2>/dev/null
	fi
}

read_kv() {
	[ -f "$1" ] || return 0
	local v
	v=$(awk -v k="$2" 'BEGIN{FS="="} {k0=$1; gsub(/^[ \t]+|[ \t]+$/,"",k0); if(k0==k){val=substr($0,index($0,"=")+1); gsub(/\r/,"",val)}} END{printf "%s", val}' "$1" 2>/dev/null)
	case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
	printf '%s' "$v"
}

read_tailscale_key() {
	local val="" v="" f
	for f in "$LEGACY_VAULT" "$SECRETS_FILE" "$PERS_VAULT" "$VAULT_FILE"; do
		[ -f "$f" ] || continue
		v=$(read_kv "$f" TAILSCALE_AUTH_KEY)
		[ -n "$v" ] && val="$v"
	done
	if [ -z "$val" ] && [ -f "$TS_KEY_FILE" ]; then
		val=$(head -n1 "$TS_KEY_FILE" 2>/dev/null | tr -d ' "\r\n\t')
	fi
	printf '%s' "$val"
}

has_root_password() {
	local h
	h=$(awk -F: '$1=="root"{print $2}' /etc/shadow 2>/dev/null)
	case "$h" in
		""|"!"|"*"|"!!"|"x") return 1 ;;
		*) return 0 ;;
	esac
}

get_lan_dev() {
	local dev=""
	dev=$(ubus call network.interface.lan status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null)
	[ -n "$dev" ] && [ -d "/sys/class/net/$dev" ] || dev="br-lan"
	printf '%s' "$dev"
}

find_ts_bin() {
	local b
	for b in /usr/sbin/tailscale /usr/bin/tailscale $(command -v tailscale 2>/dev/null); do
		[ -x "$b" ] && { printf '%s' "$b"; return 0; }
	done
	return 1
}

ensure_tailscale_binary() {
	mkdir -p /etc/tailscale /var/lib/tailscale /dev/net 2>/dev/null
	[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null

	if [ ! -x /usr/sbin/tailscaled ] && [ ! -x /usr/bin/tailscaled ]; then
		touch /tmp/.ts_installing
		rm -f /tmp/.ts_install.err
		# The package manager checks the configured repository and installs its dependencies.
		# Never unpack executable files from a temporary or unverified archive.
		local rc=1
		if command -v apk >/dev/null 2>&1; then
			if apk update >>/tmp/.ts_install.log 2>&1 && apk add tailscale >>/tmp/.ts_install.log 2>&1; then
				rc=0
			fi
		elif command -v opkg >/dev/null 2>&1; then
			if opkg update >>/tmp/.ts_install.log 2>&1 && opkg install tailscale >>/tmp/.ts_install.log 2>&1; then
				rc=0
			fi
		fi
		rm -f /tmp/.ts_installing
		[ "$rc" = "0" ] || return 1
	fi

	[ ! -x /usr/sbin/tailscaled ] && [ -x /usr/bin/tailscaled ] && ln -sf /usr/bin/tailscaled /usr/sbin/tailscaled 2>/dev/null
	[ -x /usr/sbin/tailscaled ] || return 1
	[ -e /usr/sbin/tailscale ] || ln -sf /usr/sbin/tailscaled /usr/sbin/tailscale 2>/dev/null
	[ -e /usr/bin/tailscale ] || ln -sf /usr/sbin/tailscale /usr/bin/tailscale 2>/dev/null
	chmod +x /usr/sbin/tailscaled /usr/sbin/tailscale 2>/dev/null

	if [ -f /etc/init.d/tailscale ] && ! grep -q 'userspace-networking' /etc/init.d/tailscale 2>/dev/null; then
		sed -i '/procd_append_param command --state/a \	if ! [ -d /sys/devices/virtual/misc/tun ] && ! lsmod 2>/dev/null | grep -q '\''^tun '\''; then procd_append_param command --tun=userspace-networking; fi' /etc/init.d/tailscale 2>/dev/null
	fi

	if [ ! -f /etc/init.d/tailscale ]; then
		cat << 'TS_INIT_EOF' > /etc/init.d/tailscale
#!/bin/sh /etc/rc.common
USE_PROCD=1
START=99
STOP=10

start_service() {
	local state_file port std_err std_out fw_mode
	config_load tailscale 2>/dev/null
	config_get_bool std_out "settings" log_stdout 1
	config_get_bool std_err "settings" log_stderr 1
	config_get port "settings" port 41641
	config_get state_file "settings" state_file /etc/tailscale/tailscaled.state
	config_get fw_mode "settings" fw_mode nftables
	mkdir -p /etc/tailscale /var/lib/tailscale /dev/net
	[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null
	[ -x /usr/sbin/tailscaled ] || return 0
	/usr/sbin/tailscaled --cleanup 2>/dev/null
	procd_open_instance
	procd_set_param command /usr/sbin/tailscaled
	procd_set_param env TS_DEBUG_FIREWALL_MODE="$fw_mode"
	procd_append_param env TS_NO_LOGS_NO_SUPPORT=true
	procd_append_param command --port "$port"
	procd_append_param command --state "$state_file"
	if ! [ -d /sys/devices/virtual/misc/tun ] && ! lsmod 2>/dev/null | grep -q '^tun '; then
		procd_append_param command --tun=userspace-networking
	fi
	procd_set_param respawn 3600 5 0
	procd_set_param stdout "$std_out"
	procd_set_param stderr "$std_err"
	procd_close_instance
}

stop_service() {
	[ -x /usr/sbin/tailscaled ] && /usr/sbin/tailscaled --cleanup 2>/dev/null
}
TS_INIT_EOF
		chmod +x /etc/init.d/tailscale 2>/dev/null
	fi

	if [ ! -f /etc/config/tailscale ]; then
		cat << 'TS_CONF_EOF' > /etc/config/tailscale
config settings 'settings'
	option log_stderr '1'
	option log_stdout '1'
	option port '41641'
	option state_file '/etc/tailscale/tailscaled.state'
	option fw_mode 'nftables'
TS_CONF_EOF
	fi
	return 0
}

resolve_hostname() {
	local h mac4 model lan_dev
	lan_dev=$(get_lan_dev)
	h=$(cat /etc/config/tailscale_hostname 2>/dev/null | tr -d '\r\n ')
	if [ -z "$h" ]; then
		h=$(uci -q get system.@system[0].hostname)
		case "$h" in
			""|OpenWrt|ImmortalWrt|DOANDUY|localhost)
				model=$(cat /tmp/sysinfo/model 2>/dev/null | tr -cs 'a-zA-Z0-9-' '-' | sed 's/^-//;s/-$//')
				mac4=$(cat "/sys/class/net/${lan_dev}/address" 2>/dev/null | tr -d ':\r\n' | tail -c 5)
				h="${model:-router}-${mac4:-0001}"
				;;
		esac
	fi
	h=$(printf '%s' "$h" | tr -cs 'a-zA-Z0-9-' '-' | sed 's/^-//;s/-$//' | cut -c1-48)
	printf '%s' "${h:-doanduy-router}"
}

resolve_subnet() {
	local saved lan_ip lan_dev
	saved=$(cat /etc/config/tailscale_subnet 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}' | head -n 1)
	[ -n "$saved" ] && { printf '%s' "$saved"; return 0; }
	lan_dev=$(get_lan_dev)
	lan_ip=$(uci -q get network.lan.ipaddr 2>/dev/null | cut -d'/' -f1)
	[ -z "$lan_ip" ] && lan_ip=$(ip -4 addr show dev "$lan_dev" 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1 | head -n 1)
	[ -z "$lan_ip" ] && lan_ip="192.168.1.1"
	printf '%s' "$lan_ip" | awk -F. '{print $1"."$2"."$3".0/24"}'
}

configure_vm_routing() {
	local net_chg=0 fw_chg=0 uh_chg=0 dh_chg=0 ts_zone=""
	if [ "$(uci -q get network.tailscale.device)" != "tailscale0" ]; then
		uci set network.tailscale=interface
		uci set network.tailscale.proto='none'
		uci set network.tailscale.device='tailscale0'
		net_chg=1
	fi
	if [ "$(uci -q get network.tailscale_cgnat.target)" != "100.64.0.0" ]; then
		uci set network.tailscale_cgnat=route
		uci set network.tailscale_cgnat.interface='tailscale'
		uci set network.tailscale_cgnat.target='100.64.0.0'
		uci set network.tailscale_cgnat.netmask='255.192.0.0'
		net_chg=1
	fi
	if [ "$(uci -q get network.tailscale_cgnat6.target)" != "fd7a:115c:a1e0::/48" ]; then
		uci set network.tailscale_cgnat6=route6
		uci set network.tailscale_cgnat6.interface='tailscale'
		uci set network.tailscale_cgnat6.target='fd7a:115c:a1e0::/48'
		net_chg=1
	fi
	[ "$net_chg" = "1" ] && { uci commit network; /etc/init.d/network reload </dev/null >/dev/null 2>&1 || true; }

	ts_zone=$(uci show firewall 2>/dev/null | grep -i "\.name='tailscale'" | cut -d'.' -f2 | head -n 1)
	if [ -z "$ts_zone" ]; then
		ts_zone=$(uci add firewall zone)
		uci set "firewall.${ts_zone}.name=tailscale"
		uci set "firewall.${ts_zone}.input=ACCEPT"
		uci set "firewall.${ts_zone}.output=ACCEPT"
		uci set "firewall.${ts_zone}.forward=ACCEPT"
		uci set "firewall.${ts_zone}.masq=1"
		uci set "firewall.${ts_zone}.mtu_fix=1"
		uci set "firewall.${ts_zone}.device=tailscale0"
		uci add_list "firewall.${ts_zone}.network=tailscale" 2>/dev/null
		fw_chg=1
	fi
	if ! uci show firewall 2>/dev/null | grep -q "\.src='tailscale'"; then
		local f1 f2 f3
		f1=$(uci add firewall forwarding); uci set "firewall.${f1}.src=tailscale"; uci set "firewall.${f1}.dest=lan"
		f2=$(uci add firewall forwarding); uci set "firewall.${f2}.src=lan";       uci set "firewall.${f2}.dest=tailscale"
		f3=$(uci add firewall forwarding); uci set "firewall.${f3}.src=tailscale"; uci set "firewall.${f3}.dest=wan"
		fw_chg=1
	fi
	[ "$fw_chg" = "1" ] && { uci commit firewall; /etc/init.d/firewall reload </dev/null >/dev/null 2>&1 || true; }

	if [ "$(uci -q get uhttpd.main.rfc1918_filter)" = "1" ]; then
		uci set uhttpd.main.rfc1918_filter='0'
		uci commit uhttpd
		/etc/init.d/uhttpd reload </dev/null >/dev/null 2>&1 || true
	fi
}

cmd_up() {
	local key_in="$1" enable_funnel="$2" quiet="$3" readonly_vault="${4:-0}"
	if [ -z "$key_in" ] && [ -n "${TS_KEY_INPUT_FILE:-}" ] && [ -f "$TS_KEY_INPUT_FILE" ]; then
		key_in=$(head -n1 "$TS_KEY_INPUT_FILE" 2>/dev/null | tr -d ' "\r\n\t')
		rm -f "$TS_KEY_INPUT_FILE" 2>/dev/null
		local _kdir
		_kdir=$(dirname "$TS_KEY_INPUT_FILE")
		case "$_kdir" in /tmp/ts_*_priv.*) rmdir "$_kdir" 2>/dev/null || true ;; esac
	fi
	rm -f "$TS_DIS_FLAG" /tmp/.ts_auth_url 2>/dev/null
	if [ ! -x /usr/sbin/tailscaled ] && [ ! -x /usr/bin/tailscaled ] && [ "$quiet" != "1" ] && [ "${TS_SYNC_MODE:-0}" != "1" ]; then
		touch /tmp/.ts_installing
		rm -f /tmp/.ts_install.log
		local bg_kf="" bg_dir=""
		if [ -n "$key_in" ]; then
			bg_dir=$(mktemp -d /tmp/ts_bg_priv.XXXXXX) || { echo '{"success":false,"message":"Không thể tạo thư mục tạm an toàn!"}'; return 1; }
			chmod 700 "$bg_dir" 2>/dev/null || { rm -rf "$bg_dir" 2>/dev/null; return 1; }
			bg_kf="${bg_dir}/authkey"
			if ! (umask 077; printf '%s\n' "$key_in" > "$bg_kf" && chmod 600 "$bg_kf"); then
				rm -rf "$bg_dir" 2>/dev/null
				return 1
			fi
		fi
		TS_SYNC_MODE=1 TS_KEY_INPUT_FILE="$bg_kf" /usr/bin/doanduy_remote_auto.sh up_sync "" "$enable_funnel" >/tmp/.ts_install.log 2>&1 </dev/null 8>&- &
		json_init
		json_add_boolean "success" 1
		json_add_boolean "installing" 1
		json_add_string "message" "⏳ Đang tải & cài Tailscale (~1-2 phút). Giao diện sẽ tự cập nhật link đăng nhập hoặc IP khi xong!"
		json_dump
		return 0
	fi
	if ! ensure_tailscale_binary; then
		[ "$quiet" = "1" ] && return 1
		local inst_err
		inst_err=$(tail -n 3 /tmp/.ts_install.log 2>/dev/null | tr '\n' ' ')
		json_init
		json_add_boolean "success" 0
		json_add_string "message" "Không cài được Tailscale từ kho gói OpenWrt${inst_err:+ ($inst_err)}."
		json_dump
		return 1
	fi

	local ts_bin
	ts_bin=$(find_ts_bin)
	[ -n "$ts_bin" ] || return 1

	local key="$key_in" prev_key="" is_new=0 auth_file="" orig_ts_rev="1"
	prev_key=$(read_tailscale_key)
	[ -z "$key" ] && key="$prev_key"

	local ts_priv_dir="" auth_file="" state_bak1="" state_bak2="" had_state=0 had_primary=0 had_legacy=0 mutated_state=0
	local ts_state_file="" ts_legacy_state="/var/lib/tailscale/tailscaled.state"
	ts_state_file=$(uci -q get tailscale.settings.state_file 2>/dev/null | tr -d '\r\n')
	[ -n "$ts_state_file" ] || ts_state_file="/etc/tailscale/tailscaled.state"
	[ "$ts_state_file" = "$ts_legacy_state" ] && ts_legacy_state=""

	if ! ensure_ts_priv_root; then
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo thư mục gốc an toàn (/var/run/doanduy_ts_priv) cho Tailscale!"}'
		return 1
	fi
	ts_priv_dir=$(mktemp -d "${TS_PRIV_ROOT}/run.XXXXXX") || {
		[ "$quiet" = "1" ] && return 1
		echo '{"success":false,"message":"Không thể tạo thư mục tạm an toàn (0700) cho Tailscale!"}'
		return 1
	}
	chmod 700 "$ts_priv_dir" 2>/dev/null || { rm -rf "$ts_priv_dir" 2>/dev/null; return 1; }

	if [ -n "$key" ]; then
		[ "$key" != "$prev_key" ] && is_new=1
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			local vg_res="" vg_rev=""
			vg_res=$( "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call get </dev/null 2>/dev/null || true )
			vg_rev=$(printf '%s' "$vg_res" | jsonfilter -e '$.revision' 2>/dev/null | tr -cd '0-9')
			if [ -z "$vg_rev" ] || [ "$vg_rev" -le 0 ] 2>/dev/null; then
				rm -rf "$ts_priv_dir" 2>/dev/null
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"code":"vault_unavailable","message":"Không đọc được phiên bản Kho Key hiện tại — hủy đổi Tailscale Key để bảo vệ dữ liệu!"}'
				return 1
			fi
			orig_ts_rev="$vg_rev"
		fi
		# ALWAYS authenticate from a private 0600 file inside a private 0700 mktemp directory!
		auth_file="${ts_priv_dir}/authkey"
		if ! (umask 077; printf '%s\n' "$key" > "$auth_file" && chmod 600 "$auth_file"); then
			rm -rf "$ts_priv_dir" 2>/dev/null
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể tạo tệp xác thực Tailscale tạm an toàn (0600)!"}'
			return 1
		fi
	fi

	local hn subnet
	hn=$(resolve_hostname)
	subnet=$(resolve_subnet)

	restore_tailscale_state() {
		# Never touch existing enrollment if this run did not mutate Tailscale state files!
		[ "$mutated_state" = "1" ] || return 0
		local rest_ok=1
		if [ -n "$ts_bin" ]; then
			if command -v timeout >/dev/null 2>&1; then
				timeout 5 "$ts_bin" serve reset >/dev/null 2>&1 || true
				timeout 5 "$ts_bin" down >/dev/null 2>&1 || true
			else
				"$ts_bin" serve reset >/dev/null 2>&1 || true
				"$ts_bin" down >/dev/null 2>&1 || true
			fi
		fi
		/etc/init.d/tailscale stop >/dev/null 2>&1 || true
		killall -9 tailscaled 2>/dev/null || true
		# Primary state path: restore backup if it existed before mutation, else remove newly created state!
		if [ "$had_primary" = "1" ]; then
			if [ -n "$state_bak1" ] && [ -e "$state_bak1" ]; then
				mkdir -p "$(dirname "$ts_state_file")" 2>/dev/null || true
				if (umask 077; cp -f "$state_bak1" "${ts_state_file}.rest.$$" && chmod 600 "${ts_state_file}.rest.$$" && mv -f "${ts_state_file}.rest.$$" "$ts_state_file"); then
					rm -f "$state_bak1" 2>/dev/null
				else
					rm -f "${ts_state_file}.rest.$$" 2>/dev/null
					rest_ok=0
					(umask 077; : > "${ts_priv_dir}/.preserve_failed_restore" && chmod 600 "${ts_priv_dir}/.preserve_failed_restore") 2>/dev/null || true
					logger -t doanduy_remote "CRITICAL: Failed restoring ${ts_state_file}; backup preserved at ${state_bak1}"
				fi
			fi
		else
			if [ -e "$ts_state_file" ]; then
				rm -f "$ts_state_file" 2>/dev/null && [ ! -e "$ts_state_file" ] || rest_ok=0
			fi
		fi
		# Legacy state path: restore backup if we removed legacy state during this mutation!
		if [ "$had_legacy" = "1" ] && [ -n "$state_bak2" ] && [ -e "$state_bak2" ] && [ -n "$ts_legacy_state" ]; then
			mkdir -p "$(dirname "$ts_legacy_state")" 2>/dev/null || true
			if (umask 077; cp -f "$state_bak2" "${ts_legacy_state}.rest.$$" && chmod 600 "${ts_legacy_state}.rest.$$" && mv -f "${ts_legacy_state}.rest.$$" "$ts_legacy_state"); then
				rm -f "$state_bak2" 2>/dev/null
			else
				rm -f "${ts_legacy_state}.rest.$$" 2>/dev/null
				rest_ok=0
				(umask 077; : > "${ts_priv_dir}/.preserve_failed_restore" && chmod 600 "${ts_priv_dir}/.preserve_failed_restore") 2>/dev/null || true
				logger -t doanduy_remote "CRITICAL: Failed restoring ${ts_legacy_state}; backup preserved at ${state_bak2}"
			fi
		fi
		if [ "$had_primary" = "1" ] || [ "$had_legacy" = "1" ]; then
			sync
			/etc/init.d/tailscale start >/dev/null 2>&1 || true
		else
			rm -f /etc/config/tailscale_ip 2>/dev/null || true
			sync
		fi
		[ "$rest_ok" = "1" ]
	}

	cleanup_ts_priv() {
		rm -f "$auth_file" 2>/dev/null
		# NEVER discard state backups if they are still preserved after a failed restore!
		if [ ! -e "$state_bak1" ] && [ ! -e "$state_bak2" ] && [ ! -e "${ts_priv_dir}/.preserve_failed_restore" ]; then
			rm -rf "$ts_priv_dir" 2>/dev/null
		fi
	}

	if [ "$is_new" = "1" ] || [ ! -s "$ts_state_file" ]; then
		mutated_state=1
		# ALWAYS back up EVERY existing state file (even 0-byte files!) BEFORE removing ANY state!
		# When key is empty (interactive browser auth) and is_new=0, NEVER delete legacy state!
		if [ -e "$ts_state_file" ]; then
			state_bak1="${ts_priv_dir}/state_primary.bak"
			if (umask 077; cp -f "$ts_state_file" "$state_bak1" && chmod 600 "$state_bak1"); then
				had_primary=1
				had_state=1
			else
				rm -rf "$ts_priv_dir" 2>/dev/null
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể sao lưu trạng thái Tailscale chính trước khi đặt lại!"}'
				return 1
			fi
		fi
		local remove_legacy=0
		[ "$is_new" = "1" ] && [ -n "$ts_legacy_state" ] && [ -e "$ts_legacy_state" ] && remove_legacy=1
		if [ "$remove_legacy" = "1" ]; then
			state_bak2="${ts_priv_dir}/state_legacy.bak"
			if (umask 077; cp -f "$ts_legacy_state" "$state_bak2" && chmod 600 "$state_bak2"); then
				had_legacy=1
				had_state=1
			else
				rm -rf "$ts_priv_dir" 2>/dev/null
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể sao lưu trạng thái Tailscale phụ (/var/lib) trước khi đặt lại!"}'
				return 1
			fi
		fi
		/etc/init.d/tailscale stop >/dev/null 2>&1
		killall -9 tailscaled 2>/dev/null
		local rm_ok=1
		if [ -e "$ts_state_file" ]; then
			rm -f "$ts_state_file" 2>/dev/null && [ ! -e "$ts_state_file" ] || rm_ok=0
		fi
		if [ "$rm_ok" = "1" ] && [ "$remove_legacy" = "1" ] && [ -e "$ts_legacy_state" ]; then
			rm -f "$ts_legacy_state" 2>/dev/null && [ ! -e "$ts_legacy_state" ] || rm_ok=0
		fi
		if [ "$rm_ok" != "1" ]; then
			restore_tailscale_state || true
			cleanup_ts_priv
			[ "$quiet" = "1" ] && return 1
			echo '{"success":false,"message":"Không thể xóa trạng thái Tailscale cũ trước khi xác thực Key mới — đã hủy an toàn!"}'
			return 1
		fi
		/etc/init.d/tailscale enable >/dev/null 2>&1 || true
		/etc/init.d/tailscale start >/dev/null 2>&1
		sleep 2
	elif ! pidof tailscaled >/dev/null 2>&1; then
		/etc/init.d/tailscale enable >/dev/null 2>&1 || true
		/etc/init.d/tailscale start >/dev/null 2>&1
		sleep 2
	fi

	configure_vm_routing

	set -- up "--hostname=$hn" "--advertise-routes=$subnet" --advertise-exit-node --accept-dns=false
	[ -n "$key" ] && [ -n "$auth_file" ] && [ -f "$auth_file" ] && set -- "$@" "--authkey=file:${auth_file}"
	[ "$is_new" = "1" ] && set -- "$@" --reset

	local up_rc=0
	if [ -n "$key" ]; then
		# Require private per-run file-based authkey (0600) AND verify tailscale up exit code!
		timeout 20 "$ts_bin" "$@" >/tmp/.ts_up.log 2>&1
		up_rc=$?
		rm -f "$auth_file" 2>/dev/null
	else
		for _tp in $(pgrep -f "tailscale up" 2>/dev/null); do kill "$_tp" 2>/dev/null || true; done
		"$ts_bin" "$@" >/tmp/.ts_up.log 2>&1 </dev/null 8>&- &
	fi

	local wait_c=0 ts_ip="" auth_url="" ts_backend="" ts_st_json=""
	while [ "$wait_c" -lt 10 ]; do
		ts_st_json=""
		if [ -z "$key" ] || [ "$up_rc" -eq 0 ]; then
			ts_st_json=$(ts_status_json_bounded "$ts_bin" || true)
			ts_backend=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
			if [ "$ts_backend" = "Running" ]; then
				ts_ip=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
				[ -n "$ts_ip" ] && break
			fi
		fi
		if [ -z "$key" ]; then
			auth_url=$(grep -oE 'https://login\.tailscale\.com/[A-Za-z0-9/_-]+' /tmp/.ts_up.log 2>/dev/null | head -n 1)
			[ -z "$auth_url" ] && auth_url=$(printf '%s' "$ts_st_json" | jsonfilter -e '$.AuthURL' 2>/dev/null || true)
			[ -n "$auth_url" ] && break
		elif [ "$up_rc" -ne 0 ]; then
			break
		fi
		sleep 1
		wait_c=$((wait_c + 1))
	done

	if [ -n "$ts_ip" ] && [ "$ts_backend" = "Running" ] && { [ -z "$key" ] || [ "$up_rc" -eq 0 ]; }; then
		# Commit explicit key rotation ONLY AFTER verified Tailscale auth (up_rc=0 & BackendState=Running & ts_ip), via ONE revision-checked Vault writer!
		if [ "$readonly_vault" != "1" ] && [ -n "$key_in" ]; then
			local v_res="" v_ok="" v_code="" v_msg=""
			v_res=$( (
				json_init
				json_add_int "expected_revision" "$orig_ts_rev"
				json_add_string "tailscale_auth_key" "$key"
				json_dump
			) | VAULT_TS_VERIFIED=1 VAULT_TEST_NO_DAEMON=1 "${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call save 2>/dev/null || true )
			v_ok=$(printf '%s' "$v_res" | jsonfilter -e '$.success' 2>/dev/null || true)
			v_code=$(printf '%s' "$v_res" | jsonfilter -e '$.code' 2>/dev/null || true)
			if [ "$v_ok" != "true" ] && [ "$v_ok" != "1" ]; then
				v_msg=$(printf '%s' "$v_res" | jsonfilter -e '$.message' 2>/dev/null || true)
				case "$v_code" in
					revision_conflict|busy|stage_failed|ucode_required|unresolved_masked_secret|conflicting_camera_dest)
						if [ ! -f /etc/config/.doanduy_vault.commit.json ]; then
							# Guaranteed ZERO replayable journal on disk -> safe to roll back Tailscale state!
							restore_tailscale_state || true
							cleanup_ts_priv
							[ "$quiet" = "1" ] && return 1
							json_init
							json_add_boolean "success" 0
							json_add_string "code" "vault_commit_failed"
							json_add_string "message" "${v_msg:-Kho Key thay đổi đồng thời hoặc lỗi ghi — đã khôi phục trạng thái Tailscale cũ để tránh mất đồng bộ!}"
							json_dump
							return 1
						fi
						;;
				esac
				# commit_pending, recovery_failed, journal-present, or unknown failure: require CONFIRMED durable recovery (g_ok=true AND no journal AND key matches) before declaring success!
				local g_res="" g_ok="" rec_key=""
				g_res=$("${DOANDUY_VAULT_BIN:-/usr/libexec/rpcd/doanduy.vault}" call get </dev/null 2>/dev/null || true)
				g_ok=$(printf '%s' "$g_res" | jsonfilter -e '$.success' 2>/dev/null || true)
				rec_key=$(read_tailscale_key)
				if { [ "$g_ok" = "true" ] || [ "$g_ok" = "1" ]; } && [ ! -f /etc/config/.doanduy_vault.commit.json ] && [ "$rec_key" = "$key" ]; then
					: # Recovery durably completed and published our new key!
				elif [ "$v_code" != "commit_pending" ] && [ ! -f /etc/config/.doanduy_vault.commit.json ] && { [ "$g_ok" = "true" ] || [ "$g_ok" = "1" ]; }; then
					# Verified clean get with ZERO journal and OLD key authoritative -> safe to roll back Tailscale!
					restore_tailscale_state || true
					cleanup_ts_priv
					[ "$quiet" = "1" ] && return 1
					json_init
					json_add_boolean "success" 0
					json_add_string "code" "vault_commit_failed"
					json_add_string "message" "${v_msg:-Kho Key không lưu được Key mới — đã khôi phục trạng thái Tailscale cũ để tránh mất đồng bộ!}"
					json_dump
					return 1
				else
					# Durable recovery did NOT complete or journal still present — keep authenticated Tailscale state & DO NOT claim success!
					rm -f "$state_bak1" "$state_bak2" 2>/dev/null
					cleanup_ts_priv
					retire_pending_ts_bak || true
					[ "$quiet" = "1" ] && return 1
					json_init
					json_add_boolean "success" 0
					json_add_string "code" "vault_commit_pending"
					json_add_string "message" "${v_msg:-Tailscale đã xác thực Key mới nhưng Kho Key đang chờ phục hồi nhật ký — giữ nguyên Tailscale mới để chống lệch đồng bộ!}"
					json_dump
					return 1
				fi
			fi
		fi
		rm -f "$state_bak1" "$state_bak2" 2>/dev/null
		cleanup_ts_priv
		retire_pending_ts_bak || true
		rm -f /tmp/.ts_auth_url 2>/dev/null
		local funnel_note=""
		printf '%s\n' "$ts_ip" > /etc/config/tailscale_ip
		if [ "$enable_funnel" = "1" ] || [ "$enable_funnel" = "true" ]; then
			if has_root_password; then
				"$ts_bin" serve --bg 80 >/dev/null 2>&1 || true
				"$ts_bin" funnel --bg 80 </dev/null >/dev/null 2>&1 8>&- &
			else
				funnel_note=" (Đã bỏ qua Funnel HTTPS vì router chưa đặt mật khẩu root!)"
			fi
		fi
		[ "$quiet" = "1" ] && return 0
		json_init
		json_add_boolean "success" 1
		json_add_string "tailscale_ip" "$ts_ip"
		json_add_string "hostname" "$hn"
		json_add_string "subnet" "$subnet"
		json_add_string "message" "Đã tự động cài đặt, nối mạng Tailscale & Debian VM thành công! IP: ${ts_ip} (${hn})${funnel_note}"
		json_dump
	elif [ -n "$auth_url" ]; then
		# Always retire ANY prior pending-auth backup directory first; abort BEFORE replacing marker if prior target could not be retired!
		rm -f "$auth_file" 2>/dev/null
		local _cur_name="${ts_priv_dir##*/}"
		if ! retire_pending_ts_bak "$_cur_name"; then
			restore_tailscale_state || true
			cleanup_ts_priv
			[ "$quiet" = "1" ] && return 1
			json_init
			json_add_boolean "success" 0
			json_add_string "message" "Không thể dọn bản sao lưu Tailscale tạm trước đó — giữ nguyên dấu theo dõi cũ và đã khôi phục trạng thái!"
			json_dump
			return 1
		fi
		if [ "$had_state" = "1" ]; then
			local _mk_tmp="${TS_PENDING_MARKER}.tmp.$$"
			if ! (umask 077; printf '%s\n' "$_cur_name" > "$_mk_tmp" && chmod 600 "$_mk_tmp" && mv -f "$_mk_tmp" "$TS_PENDING_MARKER"); then
				rm -f "$_mk_tmp" 2>/dev/null
				restore_tailscale_state || true
				cleanup_ts_priv
				[ "$quiet" = "1" ] && return 1
				json_init
				json_add_boolean "success" 0
				json_add_string "message" "Không thể ghi dấu theo dõi bản sao lưu Tailscale tạm — đã khôi phục trạng thái cũ an toàn!"
				json_dump
				return 1
			fi
		else
			cleanup_ts_priv
		fi
		printf '%s\n' "$auth_url" > /tmp/.ts_auth_url
		[ "$quiet" = "1" ] && return 0
		json_init
		json_add_boolean "success" 1
		json_add_boolean "pending_auth" 1
		json_add_string "auth_url" "$auth_url"
		json_add_string "message" "Mở link xác thực trên trình duyệt để thêm Router vào Tailscale: ${auth_url}"
		json_dump
	else
		restore_tailscale_state || true
		cleanup_ts_priv
		[ "$quiet" = "1" ] && return 1
		local ts_err
		ts_err=$(grep -v '^$' /tmp/.ts_up.log 2>/dev/null | tail -n 2 | tr '\n' ' ')
		json_init
		json_add_boolean "success" 0
		json_add_string "message" "Xác thực Tailscale thất bại (rc=${up_rc}, state=${ts_backend:-unknown})${ts_err:+ — $ts_err}."
		json_dump
	fi
}

cmd_down() {
	touch "$TS_DIS_FLAG" 2>/dev/null
	retire_pending_ts_bak || true
	rm -f /tmp/.ts_auth_url /tmp/.ts_installing 2>/dev/null
	for _tp in $(pgrep -f "tailscale up" 2>/dev/null); do kill "$_tp" 2>/dev/null || true; done
	local ts_bin
	ts_bin=$(find_ts_bin)
	if [ -n "$ts_bin" ]; then
		if command -v timeout >/dev/null 2>&1; then
			timeout 5 "$ts_bin" serve reset >/dev/null 2>&1 || true
			timeout 5 "$ts_bin" down >/dev/null 2>&1 || true
		else
			"$ts_bin" serve reset >/dev/null 2>&1 || true
			"$ts_bin" down >/dev/null 2>&1 || true
		fi
	fi
	/etc/init.d/tailscale stop >/dev/null 2>&1 || true
	/etc/init.d/tailscale disable >/dev/null 2>&1 || true
	json_init
	json_add_boolean "success" 1
	json_add_string "message" "Đã tắt Tailscale an toàn."
	json_dump
}

cmd_ensure() {
	[ -f "$TS_DIS_FLAG" ] && exit 0
	local key ts_bin cur_ip=""
	key=$(read_tailscale_key)
	[ -n "$key" ] || exit 0

	ts_bin=$(find_ts_bin)
	local prev_key=""
	prev_key=$(head -n1 "$TS_KEY_FILE" 2>/dev/null | tr -d ' "\r\n\t')
	if [ -n "$ts_bin" ] && pidof tailscaled >/dev/null 2>&1 && [ "$key" = "$prev_key" ]; then
		local cur_st="" cur_be="" st_rc=0
		cur_st=$(ts_status_json_bounded "$ts_bin")
		st_rc=$?
		# If tailscaled timed out (GNU 124 / BusyBox SIGTERM 143 / SIGKILL 137), release lock immediately instead of falling through to cmd_up!
		case "$st_rc" in 124|137|143) exit 0 ;; esac
		cur_ip=$(printf '%s' "$cur_st" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
		cur_be=$(printf '%s' "$cur_st" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
		if [ -n "$cur_ip" ]; then
			if [ "$cur_be" = "Running" ]; then
				retire_pending_ts_bak || true
				rm -f /tmp/.ts_auth_url 2>/dev/null
			fi
			if ! has_root_password; then
				if command -v timeout >/dev/null 2>&1; then
					timeout 2 "$ts_bin" serve status 2>/dev/null | grep -qi "Funnel on" && timeout 2 "$ts_bin" serve reset >/dev/null 2>&1 || true
				else
					"$ts_bin" serve status 2>/dev/null | grep -qi "Funnel on" && "$ts_bin" serve reset >/dev/null 2>&1 || true
				fi
			fi
			configure_vm_routing
			exit 0
		fi
	fi

	# Wait up to 30s for WAN readiness on cold boot before pulling/connecting
	local i=0 ready=0
	while [ "$i" -lt 10 ]; do
		if ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 2 223.5.5.5 >/dev/null 2>&1; then
			ready=1
			break
		fi
		sleep 3
		i=$((i + 1))
	done
	[ "$ready" = "1" ] || [ -x /usr/sbin/tailscaled ] || exit 0
	# Re-read latest Vault key AFTER WAN wait and stay strictly read-only with respect to Vault
	key=$(read_tailscale_key)
	[ -n "$key" ] || exit 0
	cmd_up "$key" "0" "1" "1"
}

cmd_retire_pending() {
	local ts_bin="" cur_st="" cur_ip="" cur_be=""
	ts_bin=$(find_ts_bin) || exit 0
	pidof tailscaled >/dev/null 2>&1 || exit 0
	if command -v timeout >/dev/null 2>&1; then
		cur_st=$(timeout 2 "$ts_bin" status --json 2>/dev/null || true)
	else
		cur_st=$("$ts_bin" status --json 2>/dev/null || true)
	fi
	cur_be=$(printf '%s' "$cur_st" | jsonfilter -e '$.BackendState' 2>/dev/null || true)
	[ "$cur_be" = "Running" ] || exit 0
	cur_ip=$(printf '%s' "$cur_st" | jsonfilter -e '$.TailscaleIPs[0]' 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
	[ -n "$cur_ip" ] || exit 0
	retire_pending_ts_bak || true
	rm -f /tmp/.ts_auth_url 2>/dev/null
}

case "$1" in
	up)             cmd_up "$2" "$3" "0" ;;
	up_sync)        cmd_up "$2" "$3" "1" ;;
	down)           cmd_down ;;
	ensure)         cmd_ensure ;;
	retire_pending) cmd_retire_pending ;;
	*)              echo "Usage: $0 {up [key] [funnel]|down|ensure|retire_pending}"; exit 1 ;;
esac
# [/VERIFIED-GOLDEN]
