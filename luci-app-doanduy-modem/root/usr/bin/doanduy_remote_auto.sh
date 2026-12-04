#!/bin/sh
# [VERIFIED-GOLDEN: part4-tailscale-auto-provisioner | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# DOANDUY 5G Universal Tailscale Auto-Provisioner & Debian VM Mesh Bridge
. /usr/share/libubox/jshn.sh

LOCK_FILE="/var/run/doanduy_remote_auto.lock"
VAULT_FILE="/etc/config/doanduy_vault"
SECRETS_FILE="/etc/config/router_secrets.conf"
PERS_VAULT="/etc/config/personal_vault.conf"
LEGACY_VAULT="/etc/config/vault.conf"
TS_KEY_FILE="/etc/config/tailscale_authkey"
TS_DIS_FLAG="/etc/config/tailscale_disabled"

mkdir -p /var/run /etc/config /etc/tailscale /var/lib/tailscale 2>/dev/null

exec 8>"$LOCK_FILE"
if [ "$1" = "ensure" ]; then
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
	fi
	rm -f "$TS_DIS_FLAG" /tmp/.ts_auth_url 2>/dev/null
	if [ ! -x /usr/sbin/tailscaled ] && [ ! -x /usr/bin/tailscaled ] && [ "$quiet" != "1" ] && [ "${TS_SYNC_MODE:-0}" != "1" ]; then
		touch /tmp/.ts_installing
		rm -f /tmp/.ts_install.log
		local bg_kf=""
		if [ -n "$key_in" ]; then
			bg_kf="/tmp/.ts_key_bg_$$"
			(umask 077; printf '%s\n' "$key_in" > "$bg_kf" && chmod 600 "$bg_kf")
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

	local key="$key_in" prev_key="" is_new=0 auth_file=""
	[ -z "$key" ] && key=$(read_tailscale_key)
	prev_key=$(head -n1 "$TS_KEY_FILE" 2>/dev/null | tr -d ' "\r\n\t')

	if [ -n "$key" ]; then
		[ "$key" != "$prev_key" ] && is_new=1
		if [ "$readonly_vault" = "1" ] || [ -z "$key_in" ]; then
			# Strictly read-only with respect to Vault & shared TS_KEY_FILE: use a private per-run 0600 file!
			auth_file="/tmp/.ts_run_key_$$"
			if ! (umask 077; printf '%s\n' "$key" > "$auth_file" && chmod 600 "$auth_file"); then
				rm -f "$auth_file" 2>/dev/null
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể tạo tệp xác thực Tailscale tạm an toàn (0600)!"}'
				return 1
			fi
		else
			# Explicit key rotation: update multi.json FIRST, then VAULT_FILE, then TS_KEY_FILE under Vault lock!
			mkdir -p /var/lock /etc/config 2>/dev/null
			local rot_in="/tmp/.ts_rot_in_$$"
			if ! (
				_vt=0
				while ! flock -n 7 2>/dev/null; do
					_vt=$((_vt + 1))
					[ "$_vt" -ge 15 ] && exit 11
					sleep 1
				done
				umask 077
				printf '%s\n' "$key" > "$rot_in" && chmod 600 "$rot_in" || exit 1
				if [ -f /etc/config/doanduy_vault_multi.json ]; then
					command -v ucode >/dev/null 2>&1 || exit 12
					ucode - /etc/config/doanduy_vault_multi.json "$rot_in" "$$" << 'UCODE_TS_SYNC' || exit 1
import { readfile, writefile, chmod, rename, unlink } from 'fs';
let p = ARGV[0];
let k = trim(readfile(ARGV[1]) || '');
if (k == '') exit(1);
let raw = readfile(p);
let d = raw ? json(raw) : {};
if (type(d) != 'object') exit(1);
d.tailscale_auth_key = k;
let tkeys = (type(d.tailscale_keys) == 'array') ? d.tailscale_keys : [];
let found = -1;
for (let i = 0; i < length(tkeys); i++) {
	if (type(tkeys[i]) == 'object' && (tkeys[i].key || '') == k) { found = i; break; }
}
if (found > 0) {
	let entry = tkeys[found];
	splice(tkeys, found, 1);
	unshift(tkeys, entry);
} else if (found == -1) {
	let used = {};
	for (let i = 0; i < length(tkeys); i++) if (type(tkeys[i]) == 'object' && tkeys[i].id) used[tkeys[i].id] = true;
	let n = 1;
	while (used['ts_' + n]) n++;
	unshift(tkeys, { id: 'ts_' + n, label: 'Tailscale #' + n, key: k });
}
d.tailscale_keys = tkeys;
d.revision = ((type(d.revision) == 'int' && d.revision > 0) ? d.revision : 1) + 1;
let tmp = p + '.tmp.' + (ARGV[2] || '0');
if (writefile(tmp, sprintf('%J\n', d)) == null) exit(1);
if (!chmod(tmp, 0600) || !rename(tmp, p)) { unlink(tmp); exit(1); }
UCODE_TS_SYNC
				fi
				if [ -f "$VAULT_FILE" ]; then
					grep -v '^TAILSCALE_AUTH_KEY=' "$VAULT_FILE" > "${VAULT_FILE}.tmp.$$" || [ "$?" -eq 1 ] || exit 1
				else
					: > "${VAULT_FILE}.tmp.$$" || exit 1
				fi
				printf "TAILSCALE_AUTH_KEY='%s'\n" "$(printf '%s' "$key" | tr -d "'\"\r\n")" >> "${VAULT_FILE}.tmp.$$" || exit 1
				chmod 600 "${VAULT_FILE}.tmp.$$" && mv -f "${VAULT_FILE}.tmp.$$" "$VAULT_FILE" || exit 1
				printf '%s\n' "$key" > "${TS_KEY_FILE}.tmp.$$" && chmod 600 "${TS_KEY_FILE}.tmp.$$" && mv -f "${TS_KEY_FILE}.tmp.$$" "$TS_KEY_FILE" || exit 1
				sync
			) 7>/var/lock/doanduy_vault.lock; then
				rm -f "$rot_in" "${TS_KEY_FILE}.tmp.$$" "${VAULT_FILE}.tmp.$$" 2>/dev/null
				[ "$quiet" = "1" ] && return 1
				echo '{"success":false,"message":"Không thể cập nhật Tailscale Key vào Kho Key (Vault đang bận hoặc lỗi ghi) — đã hủy để tránh mất đồng bộ!"}'
				return 1
			fi
			rm -f "$rot_in" 2>/dev/null
			auth_file="$TS_KEY_FILE"
		fi
	fi

	local hn subnet
	hn=$(resolve_hostname)
	subnet=$(resolve_subnet)

	if [ "$is_new" = "1" ] || [ ! -s /etc/tailscale/tailscaled.state ]; then
		/etc/init.d/tailscale stop >/dev/null 2>&1
		killall -9 tailscaled 2>/dev/null
		rm -f /etc/tailscale/tailscaled.state /var/lib/tailscale/tailscaled.state 2>/dev/null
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

	if [ -n "$key" ]; then
		# Require file-based authkey (0600) — never expose auth key in process argv
		timeout 20 "$ts_bin" "$@" >/tmp/.ts_up.log 2>&1 || true
		[ "$auth_file" = "/tmp/.ts_run_key_$$" ] && rm -f "$auth_file" 2>/dev/null
	else
		for _tp in $(pgrep -f "tailscale up" 2>/dev/null); do kill "$_tp" 2>/dev/null || true; done
		"$ts_bin" "$@" >/tmp/.ts_up.log 2>&1 </dev/null 8>&- &
	fi

	local wait_c=0 ts_ip="" auth_url=""
	while [ "$wait_c" -lt 10 ]; do
		ts_ip=$("$ts_bin" ip -4 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
		[ -n "$ts_ip" ] && break
		if [ -z "$key" ]; then
			auth_url=$(grep -oE 'https://login\.tailscale\.com/[A-Za-z0-9/_-]+' /tmp/.ts_up.log 2>/dev/null | head -n 1)
			[ -z "$auth_url" ] && auth_url=$("$ts_bin" status --json 2>/dev/null | jsonfilter -e '$.AuthURL' 2>/dev/null)
			[ -n "$auth_url" ] && break
		fi
		sleep 1
		wait_c=$((wait_c + 1))
	done

	if [ -n "$ts_ip" ]; then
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
		printf '%s\n' "$auth_url" > /tmp/.ts_auth_url
		[ "$quiet" = "1" ] && return 0
		json_init
		json_add_boolean "success" 1
		json_add_boolean "pending_auth" 1
		json_add_string "auth_url" "$auth_url"
		json_add_string "message" "Mở link xác thực trên trình duyệt để thêm Router vào Tailscale: ${auth_url}"
		json_dump
	else
		[ "$quiet" = "1" ] && return 1
		local ts_err
		ts_err=$(grep -v '^$' /tmp/.ts_up.log 2>/dev/null | tail -n 2 | tr '\n' ' ')
		json_init
		json_add_boolean "success" 0
		json_add_string "message" "Chưa nhận được IP Tailscale${ts_err:+ ($ts_err)}."
		json_dump
	fi
}

cmd_down() {
	touch "$TS_DIS_FLAG" 2>/dev/null
	rm -f /tmp/.ts_auth_url /tmp/.ts_installing 2>/dev/null
	for _tp in $(pgrep -f "tailscale up" 2>/dev/null); do kill "$_tp" 2>/dev/null || true; done
	local ts_bin
	ts_bin=$(find_ts_bin)
	if [ -n "$ts_bin" ]; then
		"$ts_bin" serve reset >/dev/null 2>&1 || true
		"$ts_bin" down >/dev/null 2>&1 || true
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
		cur_ip=$("$ts_bin" ip -4 2>/dev/null | grep -oE '100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | head -n 1)
		if [ -n "$cur_ip" ]; then
			if ! has_root_password && "$ts_bin" serve status 2>/dev/null | grep -qi "Funnel on"; then
				"$ts_bin" serve reset >/dev/null 2>&1 || true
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

case "$1" in
	up)      cmd_up "$2" "$3" "0" ;;
	up_sync) cmd_up "$2" "$3" "1" ;;
	down)    cmd_down ;;
	ensure)  cmd_ensure ;;
	*)       echo "Usage: $0 {up [key] [funnel]|down|ensure}"; exit 1 ;;
esac
# [/VERIFIED-GOLDEN]
