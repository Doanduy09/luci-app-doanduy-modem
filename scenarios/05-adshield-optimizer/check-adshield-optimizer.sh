#!/bin/sh
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
ADSHIELD="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/adshield"
CLEAN_DNS="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/clean_dns.sh"
DEV_OPT="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/device_opt.sh"
MWAN="$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/doanduy_mwan"

# 1. Syntax checks
for f in "$ADSHIELD" "$CLEAN_DNS" "$DEV_OPT"; do
	sh -n "$f"
done

# 2. Verify all 3 DNS callers share the unified /var/lock/doanduy_dnsmasq.lock path
grep -q '/var/lock/doanduy_dnsmasq.lock' "$ADSHIELD"
grep -q '/var/lock/doanduy_dnsmasq.lock' "$CLEAN_DNS"
grep -q '/var/lock/doanduy_dnsmasq.lock' "$MWAN"

TMP_T="/tmp/s05_adshield_opt_test_$$"
trap 'rm -rf "$TMP_T"' EXIT INT TERM
mkdir -p "$TMP_T/bin" "$TMP_T/etc" "$TMP_T/cfg" "$TMP_T/var_etc" "$TMP_T/hosts" "$TMP_T/dnsmasq.d" "$TMP_T/lock" "$TMP_T/sysctl.d"

cat > "$TMP_T/jshn.sh" << 'EOF'
json_init() { _J="{"; _JC=0; }
_jsep() { [ "$_JC" -gt 0 ] && _J="${_J},"; _JC=$((_JC + 1)); }
json_add_int() { _jsep; _J="${_J}\"$1\":$2"; }
json_add_boolean() { _jsep; if [ "$2" = "1" ] || [ "$2" = "true" ]; then _J="${_J}\"$1\":true"; else _J="${_J}\"$1\":false"; fi; }
json_add_string() { _jsep; _v=$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g'); _J="${_J}\"$1\":\"${_v}\""; }
json_dump() { printf '%s}\n' "$_J"; }
EOF

cat > "$TMP_T/bin/nslookup" << 'EOF'
#!/bin/sh
[ "${TEST_DNS_FAIL:-0}" = "1" ] && exit 1
exit 0
EOF

cat > "$TMP_T/bin/dnsmasq_init" << 'EOF'
#!/bin/sh
echo "restart:$(date +%s)" >> "$TEST_DNSMASQ_LOG"
cnt=$(cat "$TEST_DNSMASQ_CNT" 2>/dev/null || echo 0)
cnt=$((cnt + 1))
echo "$cnt" > "$TEST_DNSMASQ_CNT"
if [ -n "${TEST_FAIL_ON_CALL:-}" ] && [ "$cnt" -eq "$TEST_FAIL_ON_CALL" ]; then
	exit 1
fi
exit 0
EOF

cat > "$TMP_T/bin/dnsmasq" << 'EOF'
#!/bin/sh
exit 0
EOF

cat > "$TMP_T/bin/uci" << 'EOF'
#!/bin/sh
[ "$1" = "-q" ] && shift
cmd="$1"; shift
state="$TEST_UCI_STATE"
case "$cmd" in
	get)
		[ -f "$state" ] || exit 1
		awk -v k="$1" 'BEGIN{FS="="} $1==k{print substr($0,index($0,"=")+1); f=1; exit} END{exit (f?0:1)}' "$state"
		;;
	set)
		k="${1%%=*}"; v="${1#*=}"
		touch "${state}.stage"
		grep -v "^${k}=" "${state}.stage" > "${state}.stage.tmp" 2>/dev/null || true
		printf '%s=%s\n' "$k" "$v" >> "${state}.stage.tmp"
		mv "${state}.stage.tmp" "${state}.stage"
		;;
	add_list)
		k="${1%%=*}"; v="${1#*=}"
		touch "${state}.stage"
		printf '%s=%s\n' "$k" "$v" >> "${state}.stage"
		;;
	delete)
		touch "${state}.stage"
		grep -v "^${1}=" "${state}.stage" > "${state}.stage.tmp" 2>/dev/null || true
		mv "${state}.stage.tmp" "${state}.stage"
		;;
	commit)
		[ "${TEST_UCI_COMMIT_FAIL:-0}" = "1" ] && exit 1
		[ -f "${state}.stage" ] && cp "${state}.stage" "$state"
		;;
	revert)
		[ -f "$state" ] && cp "$state" "${state}.stage" || rm -f "${state}.stage"
		;;
	show)
		exit 0
		;;
esac
EOF

cat > "$TMP_T/bin/sysctl" << 'EOF'
#!/bin/sh
exit 0
EOF

cat > "$TMP_T/bin/fw_init" << 'EOF'
#!/bin/sh
echo "$*" >> "$TEST_FW_LOG"
[ "${TEST_FW_FAIL:-0}" = "1" ] && exit 1
exit 0
EOF

chmod +x "$TMP_T/bin/nslookup" "$TMP_T/bin/dnsmasq_init" "$TMP_T/bin/dnsmasq" "$TMP_T/bin/uci" "$TMP_T/bin/sysctl" "$TMP_T/bin/fw_init"

# 3. Verify interactive AdShield edits roll back persistent settings + generated files on DNS reload failure
printf '1\n' > "$TMP_T/etc/status"
printf '0\n' > "$TMP_T/etc/family"
printf '+oldblocked.example\n' > "$TMP_T/etc/custom.conf"
printf 'address=/old.example/#\n' > "$TMP_T/dnsmasq.d/adblock.conf"
printf '0.0.0.0 old.example\n' > "$TMP_T/hosts/adblock"

run_adshield() {
	ADSHIELD_HOSTS_DIR="$TMP_T/hosts" \
	ADSHIELD_CONF_DIR="$TMP_T/dnsmasq.d" \
	ADSHIELD_STATUS_FILE="$TMP_T/etc/status" \
	ADSHIELD_FAMILY_FILE="$TMP_T/etc/family" \
	ADSHIELD_CUSTOM_FILE="$TMP_T/etc/custom.conf" \
	ADSHIELD_NFT_FILE="$TMP_T/adshield_nft.conf" \
	ADSHIELD_LOCK_FILE="$TMP_T/lock/adshield.lock" \
	ADSHIELD_NO_PREFETCH=1 \
	ADSHIELD_MESH_PAUSED_FILE="$TMP_T/mesh_paused" \
	ADSHIELD_MESH_SVC_MODE_FILE="$TMP_T/mesh_svc_mode" \
	ADSHIELD_MESH_SAVED_SVC_FILE="$TMP_T/mesh_saved_svc" \
	DOANDUY_DNSMASQ_LOCK="$TMP_T/lock/doanduy_dnsmasq.lock" \
	DOANDUY_DNSMASQ_INIT="$TMP_T/bin/dnsmasq_init" \
	TEST_DNSMASQ_LOG="$TMP_T/dnsmasq.log" \
	TEST_DNSMASQ_CNT="$TMP_T/dnsmasq.cnt" \
	TEST_UCI_STATE="$TMP_T/uci.state" \
	PATH="$TMP_T/bin:$PATH" \
	sh "$ADSHIELD" "$@"
}

# 3a. family on fails reload #1 -> rolls back BOTH family file (back to 0) AND adblock.conf (back to old.example)
rm -f "$TMP_T/dnsmasq.cnt" "$TMP_T/dnsmasq.log"
if TEST_FAIL_ON_CALL=1 run_adshield family on >/dev/null 2>&1; then
	echo "ERROR: adshield family on should have failed on reload error" >&2
	exit 1
fi
[ "$(cat "$TMP_T/etc/family")" = "0" ]
grep -q 'old.example' "$TMP_T/dnsmasq.d/adblock.conf"
{ _ng_rc=0; grep -q 'forcesafesearch' "$TMP_T/dnsmasq.d/adblock.conf" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-adshield-optimizer.sh:146)" >&2; exit 1; }; }

# 3b. add_block fails reload #1 -> rolls back BOTH custom.conf AND adblock.conf
rm -f "$TMP_T/dnsmasq.cnt"
if TEST_FAIL_ON_CALL=1 run_adshield add_block evil-new.example >/dev/null 2>&1; then
	echo "ERROR: adshield add_block should have failed on reload error" >&2
	exit 1
fi
{ _ng_rc=0; grep -q 'evil-new.example' "$TMP_T/etc/custom.conf" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-adshield-optimizer.sh:154)" >&2; exit 1; }; }
grep -q '+oldblocked.example' "$TMP_T/etc/custom.conf"
grep -q 'old.example' "$TMP_T/dnsmasq.d/adblock.conf"

# 3c. add_allow fails reload #1 -> rolls back BOTH custom.conf AND adblock.conf
rm -f "$TMP_T/dnsmasq.cnt"
if TEST_FAIL_ON_CALL=1 run_adshield add_allow allow-new.example >/dev/null 2>&1; then
	echo "ERROR: adshield add_allow should have failed on reload error" >&2
	exit 1
fi
{ _ng_rc=0; grep -q 'allow-new.example' "$TMP_T/etc/custom.conf" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-adshield-optimizer.sh:164)" >&2; exit 1; }; }
grep -q 'old.example' "$TMP_T/dnsmasq.d/adblock.conf"

# 4. Verify unified doanduy_dnsmasq.lock serializes clean_dns.sh against another holder
if command -v flock >/dev/null 2>&1; then
	rm -f "$TMP_T/dnsmasq.cnt" "$TMP_T/dnsmasq.log"
	: > "$TMP_T/uci.state"
	cp "$TMP_T/uci.state" "$TMP_T/uci.state.stage"
	(
		exec 7>"$TMP_T/lock/doanduy_dnsmasq.lock"
		flock -x 7
		sleep 2
		echo "lock_released" >> "$TMP_T/dnsmasq.log"
	) &
	_lk_pid=$!
	sleep 1
	CLEAN_DNS_CONF_DIR="$TMP_T/dnsmasq.d" \
	CLEAN_DNS_PERM_CONF="$TMP_T/etc/clean_dns.conf" \
	CLEAN_DNS_NO_PREFETCH=1 \
	DOANDUY_UCI_CFG_DIR="$TMP_T/cfg" \
	DOANDUY_DNSMASQ_VAR_DIR="$TMP_T/var_etc" \
	DOANDUY_DNSMASQ_LOCK="$TMP_T/lock/doanduy_dnsmasq.lock" \
	DOANDUY_DNSMASQ_INIT="$TMP_T/bin/dnsmasq_init" \
	TEST_DNSMASQ_LOG="$TMP_T/dnsmasq.log" \
	TEST_DNSMASQ_CNT="$TMP_T/dnsmasq.cnt" \
	TEST_UCI_STATE="$TMP_T/uci.state" \
	PATH="$TMP_T/bin:$PATH" \
	sh "$CLEAN_DNS" on >/dev/null
	wait "$_lk_pid"
	# lock_released must appear BEFORE clean_dns's dnsmasq restart!
	_first_line=$(head -n 1 "$TMP_T/dnsmasq.log")
	[ "$_first_line" = "lock_released" ]
fi

# 5. Verify device_opt.sh apply respects Multi-WAN offload ownership (enabled=1 or flow_owned=1)
cat > "$TMP_T/uci_opt.state" << 'EOF'
doanduy_mwan.main.enabled=0
doanduy_mwan.main.flow_owned=1
firewall.@defaults[0].flow_offloading=1
firewall.@defaults[0].flow_offloading_hw=1
EOF
cp "$TMP_T/uci_opt.state" "$TMP_T/uci_opt.state.stage"
rm -f "$TMP_T/fw.log"
_opt_out=$(DOANDUY_JSHN_SH="$TMP_T/jshn.sh" \
	OPT_CONF="$TMP_T/sysctl.d/99-zz-doanduy-opt.conf" \
	LEGACY_CONF="$TMP_T/sysctl.d/99-doanduy-opt.conf" \
	LEGACY_BEAST_CONF="$TMP_T/sysctl.d/99-ram-beast-net.conf" \
	DOANDUY_FIREWALL_LOCK="$TMP_T/lock/doanduy_firewall.lock" \
	DOANDUY_FIREWALL_INIT="$TMP_T/bin/fw_init" \
	TEST_UCI_STATE="$TMP_T/uci_opt.state" \
	TEST_FW_LOG="$TMP_T/fw.log" \
	PATH="$TMP_T/bin:$PATH" \
	sh "$DEV_OPT" apply)
echo "$_opt_out" | grep -q '"success":true'
[ "$(grep '^firewall\.@defaults\[0\]\.flow_offloading_hw=' "$TMP_T/uci_opt.state" | cut -d= -f2)" = "1" ]
[ ! -f "$TMP_T/fw.log" ]

# 6. Verify device_opt.sh apply propagates firewall reload failure when NOT owned by Multi-WAN
cat > "$TMP_T/uci_opt2.state" << 'EOF'
doanduy_mwan.main.enabled=0
doanduy_mwan.main.flow_owned=0
firewall.@defaults[0].flow_offloading=1
firewall.@defaults[0].flow_offloading_hw=1
EOF
cp "$TMP_T/uci_opt2.state" "$TMP_T/uci_opt2.state.stage"
rm -f "$TMP_T/fw2.log"
_opt_rc=0
_opt_fail=$(DOANDUY_JSHN_SH="$TMP_T/jshn.sh" \
	OPT_CONF="$TMP_T/sysctl.d/99-zz-doanduy-opt.conf" \
	LEGACY_CONF="$TMP_T/sysctl.d/99-doanduy-opt.conf" \
	LEGACY_BEAST_CONF="$TMP_T/sysctl.d/99-ram-beast-net.conf" \
	DOANDUY_FIREWALL_LOCK="$TMP_T/lock/doanduy_firewall.lock" \
	DOANDUY_FIREWALL_INIT="$TMP_T/bin/fw_init" \
	TEST_UCI_STATE="$TMP_T/uci_opt2.state" \
	TEST_FW_LOG="$TMP_T/fw2.log" \
	TEST_FW_FAIL=1 \
	PATH="$TMP_T/bin:$PATH" \
	sh "$DEV_OPT" apply) || _opt_rc=$?
# On x86_64/arm64 hosts where flow_offloading_hw=1 triggers firewall update, reload failure MUST propagate
if [ -f "$TMP_T/fw2.log" ]; then
	[ "$_opt_rc" -ne 0 ]
	echo "$_opt_fail" | grep -q '"success":false'
fi

# 7. Verify device_opt.sh offload propagates firewall reload failure directly
rm -f "$TMP_T/fw3.log"
_off_rc=0
_off_fail=$(DOANDUY_JSHN_SH="$TMP_T/jshn.sh" \
	DOANDUY_FIREWALL_LOCK="$TMP_T/lock/doanduy_firewall.lock" \
	DOANDUY_FIREWALL_INIT="$TMP_T/bin/fw_init" \
	TEST_UCI_STATE="$TMP_T/uci_opt2.state" \
	TEST_FW_LOG="$TMP_T/fw3.log" \
	TEST_FW_FAIL=1 \
	PATH="$TMP_T/bin:$PATH" \
	sh "$DEV_OPT" offload off) || _off_rc=$?
[ "$_off_rc" -ne 0 ]
echo "$_off_fail" | grep -q '"success":false'

# 8. Verify 100% of JS rpc.declare calls are granted in acl.d AND uci-defaults preserves active QMI/MBIM WAN & custom APN
ACL_JSON="$REPO_ROOT/luci-app-doanduy-modem/root/usr/share/rpcd/acl.d/luci-app-doanduy-modem.json"
UCI_DEF="$REPO_ROOT/luci-app-doanduy-modem/root/etc/uci-defaults/99-luci-app-doanduy-modem"
if command -v node >/dev/null 2>&1; then
	REPO_ROOT="$REPO_ROOT" ACL_JSON="$ACL_JSON" node - << 'NODEEOF'
const fs = require('fs'), path = require('path');
const aclDoc = JSON.parse(fs.readFileSync(process.env.ACL_JSON, 'utf8'));
const allowed = {};
for (const acl of Object.values(aclDoc)) {
	if (!acl || typeof acl !== 'object') continue;
	for (const perm of ['read', 'write']) {
		const u = (acl[perm] && acl[perm].ubus) || {};
		for (const [obj, methods] of Object.entries(u)) {
			allowed[obj] = allowed[obj] || new Set();
			for (const m of methods) allowed[obj].add(m);
		}
	}
}
function walk(dir) {
	let out = [];
	for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
		const p = path.join(dir, e.name);
		if (e.isDirectory()) out = out.concat(walk(p));
		else if (e.name.endsWith('.js')) out.push(p);
	}
	return out;
}
const jsRoot = path.join(process.env.REPO_ROOT, 'luci-app-doanduy-modem', 'htdocs');
const rx = /object:\s*'([^']+)',\s*method:\s*'([^']+)'/g;
const missing = [];
for (const f of walk(jsRoot)) {
	if (path.basename(f) === 'smarthome_scenes.js') continue;
	const src = fs.readFileSync(f, 'utf8');
	let m;
	while ((m = rx.exec(src))) {
		if (!allowed[m[1]] || !allowed[m[1]].has(m[2])) missing.push(m[1] + '.' + m[2]);
	}
}
if (missing.length) { console.error('Missing ACL methods:', missing); process.exit(1); }
NODEEOF
fi
grep -q '_dd_monitor_only=1' "$UCI_DEF"
grep -q '.network.pre_doanduy.bak' "$UCI_DEF"
{ _ng_rc=0; grep -qE '^[[:space:]]*delete wwan0$' "$UCI_DEF" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-adshield-optimizer.sh:305)" >&2; exit 1; }; }
rc=0
grep -q 'printf.*cronloglevel=.*'\''9'\''' "$UCI_DEF" || rc=$?
[ "$rc" -eq 1 ]
grep -q 'set @system\[0\]\.cronloglevel=9' "$UCI_DEF"
grep -q 'set duydoan_5g\.auto=1' "$UCI_DEF"
grep -q 'delete duydoan_5g\.disabled' "$UCI_DEF"

# 9. Functional fixture: installing onto a router with active MBIM Modem + custom APN preserves Modem & APN untouched!
(
	F9=$(mktemp -d)
	trap 'rm -rf "$F9"' EXIT
	mkdir -p "$F9/bin" "$F9/etc/config" "$F9/etc/crontabs" "$F9/tmp"
	cat > "$F9/etc/config/network.state" << 'N9EOF'
network.lan=interface
network.lan.ipaddr='192.168.1.1'
network.Modem=interface
network.Modem.proto='mbim'
network.Modem.apn='custom-corp-apn'
network.Modem.pdptype='ipv4'
network.Modem.disabled='0'
network.Modem.auto='1'
network.wwan0=interface
network.wwan0.proto='dhcp'
N9EOF
	cat > "$F9/bin/uci" << 'U9EOF'
#!/bin/sh
[ "$1" = "-c" ] && shift 2
[ "$1" = "-q" ] && shift
cmd="$1"; shift
st="$TEST_NET_STATE"
case "$cmd" in
	show) grep "^${1}\." "$st" 2>/dev/null || true ;;
	get) grep -F "${1}=" "$st" 2>/dev/null | head -n1 | cut -d= -f2- | sed "s/^'//;s/'$//" ;;
	export) cat "$st" ;;
	set) k="${1%%=*}"; v="${1#*=}"; grep -v "^${k}=" "$st" > "$st.t"; printf "%s='%s'\n" "$k" "$v" >> "$st.t"; mv "$st.t" "$st" ;;
	delete) grep -v "^${1}=" "$st" > "$st.t"; mv "$st.t" "$st" ;;
	commit) : ;;
esac
U9EOF
	chmod +x "$F9/bin/uci"
	TEST_NET_STATE="$F9/etc/config/network.state" PATH="$F9/bin:$PATH" sh -c '
		_dd_exist_cell_if=""
		for _cif in $(uci -q show network | sed -n "s/^network\.\([^.=]*\)\.proto=\x27\(qmi\|mbim\|ncm\|modemmanager\)\x27$/\1/p"); do
			_cdis=$(uci -q get "network.${_cif}.disabled"); _cauto=$(uci -q get "network.${_cif}.auto")
			[ "${_cdis:-0}" != "1" ] && [ "${_cauto:-1}" != "0" ] && { _dd_exist_cell_if="$_cif"; break; }
		done
		[ "$_dd_exist_cell_if" = "Modem" ]
		_dd_inh_apn=$(uci -q get "network.${_dd_exist_cell_if}.apn")
		[ "$_dd_inh_apn" = "custom-corp-apn" ]
		[ "$(uci -q get network.Modem.disabled)" = "0" ]
		[ -n "$(uci -q get network.wwan0)" ]
	'
	_st_out=$(DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	echo "$_st_out" | grep -q '"nss_ecm":'
	echo "$_st_out" | grep -q '"offload_mode":'
	grep -q 'mediatek_mtwifi_hnat' "$DEV_OPT"
	grep -q 'qualcomm_ipq_nss' "$DEV_OPT"
	grep -q '/sys/kernel/debug/hnat/hook_toggle' "$DEV_OPT"
	grep -q '/sys/kernel/debug/hnat/external_interface' "$REPO_ROOT/luci-app-doanduy-modem/root/usr/bin/duydoan5g_dialer.sh"
)

# 10. r202 AdShield strict domain regex validation in add_custom_domain() & add_allow_domain() + doanduy.opt multiline stdin
RPCD_OPT="$REPO_ROOT/luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.opt"
sh -n "$RPCD_OPT"
{ _ng_rc=0; grep -q 'read -r input' "$RPCD_OPT" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-adshield-optimizer.sh:370)" >&2; exit 1; }; }
grep -q 'add_custom_domain()' "$ADSHIELD"
grep -q 'add_allow_domain()' "$ADSHIELD"

printf '0\n' > "$TMP_T/etc/status"
rm -f "$TMP_T/dnsmasq.d/adblock.conf" "$TMP_T/dnsmasq.cnt"
printf '+oldblocked.example\n' > "$TMP_T/etc/custom.conf"
for _bad_dom in "" "-leading.com" "trailing.com-" "evil.com/path" "evil.com:8080" "evil.com;id" "*.wildcard.com" "double..dot.com" "$(printf 'good.com\nevil.com')"; do
	if run_adshield add_block "$_bad_dom" >/dev/null 2>&1; then
		echo "ERROR: add_block accepted invalid domain: $_bad_dom" >&2
		exit 1
	fi
	if run_adshield add_allow "$_bad_dom" >/dev/null 2>&1; then
		echo "ERROR: add_allow accepted invalid domain: $_bad_dom" >&2
		exit 1
	fi
done
[ "$(cat "$TMP_T/etc/custom.conf")" = "+oldblocked.example" ]

_ok_blk=$(run_adshield add_block "https://Ads-Node_01.Example.COM/")
printf '%s' "$_ok_blk" | grep -q '"domain":"ads-node_01.example.com"'
grep -qxF '+ads-node_01.example.com' "$TMP_T/etc/custom.conf"

_ok_alw=$(run_adshield add_allow "CDN_Safe-1.Example.VN")
printf '%s' "$_ok_alw" | grep -q '"domain":"cdn_safe-1.example.vn"'
grep -qxF -- '-cdn_safe-1.example.vn' "$TMP_T/etc/custom.conf"

# 11. r217 RPCD operator vs admin UCI write ACL separation + Cross-Stack mtwifi -> mac80211 SSID-preserving Wi-Fi auto-healing
if command -v node >/dev/null 2>&1; then
	ACL_JSON="$ACL_JSON" node - << 'NODEEOF_R217'
const fs = require('fs');
const acl = JSON.parse(fs.readFileSync(process.env.ACL_JSON, 'utf8'));
const opWrite = acl['luci-app-doanduy-modem'].write.uci;
const admWrite = acl['luci-app-doanduy-modem-admin'].write.uci;
const expectedOp = ['network', 'doanduy', 'doanduy_ota', 'doanduy_mwan', 'doanduy_smarthome'];
if (JSON.stringify(opWrite) !== JSON.stringify(expectedOp)) {
	console.error('Unexpected operator write.uci:', opWrite);
	process.exit(1);
}
for (const pkg of ['system', 'firewall', 'dhcp', 'wireless']) {
	if (opWrite.includes(pkg)) { console.error('Operator write.uci must not include', pkg); process.exit(1); }
	if (!admWrite.includes(pkg)) { console.error('Admin write.uci must retain', pkg); process.exit(1); }
}
NODEEOF_R217
fi

(
	CS_DIR=$(mktemp -d /tmp/dd_cs_wifi.XXXXXX)
	trap 'rm -rf "$CS_DIR"' EXIT
	mkdir -p "$CS_DIR/etc/config" "$CS_DIR/ieee/phy0" "$CS_DIR/lmod" "$CS_DIR/bin"
	cat > "$CS_DIR/etc/config/wireless" << 'EOF_MTW'
config wifi-device 'MT7981_1_1'
	option type 'mtwifi'
	option band '2g'
	option country 'VN'

config wifi-iface 'default_MT7981_1_1'
	option device 'MT7981_1_1'
	option mode 'ap'
	option ssid 'NhaAnhDuy_2.4G'
	option encryption 'psk2'
	option key 'MatKhau24G!'

config wifi-device 'MT7981_1_2'
	option type 'mtwifi'
	option band '5g'
	option country 'VN'

config wifi-iface 'default_MT7981_1_2'
	option device 'MT7981_1_2'
	option mode 'ap'
	option ssid 'NhaAnhDuy_5G_VIP'
	option encryption 'sae-mixed'
	option key 'MatKhau5GVIP!'

config wifi-iface 'mesh_backhaul_ap'
	option device 'MT7981_1_2'
	option mode 'ap'
	option ssid 'DOANDUY_MESH'
	option encryption 'psk2'
	option key 'MeshSecretKey123'
EOF_MTW
	printf '{"stale":true}\n' > "$CS_DIR/etc/config/doanduy_mesh_orig_wifi.json"
	cat > "$CS_DIR/bin/wifi" << EOF_MOCK_WIFI
#!/bin/sh
echo "wifi:\$1" >> "$CS_DIR/wifi.log"
if [ "\$1" = "config" ]; then
	cat > "$CS_DIR/etc/config/wireless" << 'EOF_MAC80211'
config wifi-device 'radio0'
	option type 'mac80211'
	option band '2g'
	option disabled '1'

config wifi-iface 'default_radio0'
	option device 'radio0'
	option mode 'ap'
	option ssid 'OpenWrt'
	option encryption 'none'

config wifi-device 'radio1'
	option type 'mac80211'
	option band '5g'
	option disabled '1'

config wifi-iface 'default_radio1'
	option device 'radio1'
	option mode 'ap'
	option ssid 'OpenWrt'
	option encryption 'none'
EOF_MAC80211
fi
EOF_MOCK_WIFI
	cat > "$CS_DIR/bin/uci" << 'EOF_CS_UCI'
#!/bin/sh
cfgdir="/etc/config"
while [ "$#" -gt 0 ]; do
	case "$1" in
		-c) cfgdir="$2"; shift 2 ;;
		-q) shift ;;
		*) break ;;
	esac
done
cmd="$1"; shift
wf="$cfgdir/wireless"
case "$cmd" in
	show)
		awk '
			function unq(v){sub(/^[ \t]+/,"",v);sub(/[ \t]+$/,"",v);gsub(/^[\047"]|[\047"]$/,"",v);return v}
			/^[ \t]*config[ \t]+/{st=$2; sn=unq($3); printf "wireless.%s=%s\n", sn, st; next}
			/^[ \t]*option[ \t]+/{on=$2; l=$0; sub(/^[ \t]*option[ \t]+[^ \t]+[ \t]+/,"",l); printf "wireless.%s.%s=\047%s\047\n", sn, on, unq(l)}
		' "$wf"
		;;
	get)
		target="${1#wireless.}"
		sec="${target%%.*}"; opt="${target#*.}"
		awk -v s="$sec" -v o="$opt" '
			function unq(v){sub(/^[ \t]+/,"",v);sub(/[ \t]+$/,"",v);gsub(/^[\047"]|[\047"]$/,"",v);return v}
			/^[ \t]*config[ \t]+/{sn=unq($3); next}
			sn==s && /^[ \t]*option[ \t]+/ && $2==o {l=$0; sub(/^[ \t]*option[ \t]+[^ \t]+[ \t]+/,"",l); print unq(l); exit}
		' "$wf"
		;;
	set)
		kv="${1#wireless.}"; k="${kv%%=*}"; v="${kv#*=}"
		printf '%s=%s\n' "$k" "$v" >> "$cfgdir/../../uci_sets.log"
		sec="${k%%.*}"; opt="${k#*.}"
		awk -v s="$sec" -v o="$opt" -v val="$v" '
			function unq(x){sub(/^[ \t]+/,"",x);sub(/[ \t]+$/,"",x);gsub(/^[\047"]|[\047"]$/,"",x);return x}
			function emit_if_needed(){if(in_s && !done){printf "\toption %s \047%s\047\n", o, val; done=1}}
			/^[ \t]*config[ \t]+/{emit_if_needed(); sn=unq($3); in_s=(sn==s); done=0; print; next}
			in_s && /^[ \t]*option[ \t]+/ && $2==o {printf "\toption %s \047%s\047\n", o, val; done=1; next}
			{print}
			END{emit_if_needed()}
		' "$wf" > "$wf.t" && mv "$wf.t" "$wf"
		;;
	delete)
		k="${1#wireless.}"; sec="${k%%.*}"; opt="${k#*.}"
		awk -v s="$sec" -v o="$opt" '
			function unq(x){sub(/^[ \t]+/,"",x);sub(/[ \t]+$/,"",x);gsub(/^[\047"]|[\047"]$/,"",x);return x}
			/^[ \t]*config[ \t]+/{sn=unq($3); in_s=(sn==s); print; next}
			in_s && /^[ \t]*option[ \t]+/ && $2==o {next}
			{print}
		' "$wf" > "$wf.t" && mv "$wf.t" "$wf"
		;;
	commit) echo "commit:$1" >> "$cfgdir/../../wifi.log" ;;
esac
EOF_CS_UCI
	chmod +x "$CS_DIR/bin/wifi" "$CS_DIR/bin/uci"
	sed -n '/^_dd_heal_cross_stack_wifi() {$/,/^}$/p' "$UCI_DEF" > "$CS_DIR/heal_fn.sh"
	. "$CS_DIR/heal_fn.sh"
	PATH="$CS_DIR/bin:$PATH" \
	DOANDUY_WIRELESS_CFG="$CS_DIR/etc/config/wireless" \
	DOANDUY_SYS_IEEE80211="$CS_DIR/ieee" \
	DOANDUY_SYS_MODULE_MTWIFI="$CS_DIR/no_mt_wifi" \
	DOANDUY_LIB_MODULES="$CS_DIR/lmod" \
	DOANDUY_WIFI_BIN="$CS_DIR/bin/wifi" \
	DOANDUY_SKIP_SERVICE_RELOAD=1 \
	_dd_heal_cross_stack_wifi

	[ -f "$CS_DIR/etc/config/wireless.pre_cross_stack.bak" ]
	[ ! -e "$CS_DIR/etc/config/doanduy_mesh_orig_wifi.json" ]
	grep -q "option type 'mac80211'" "$CS_DIR/etc/config/wireless"
	grep -q "option ssid 'NhaAnhDuy_2.4G'" "$CS_DIR/etc/config/wireless"
	grep -q "option key 'MatKhau24G!'" "$CS_DIR/etc/config/wireless"
	grep -q "option ssid 'NhaAnhDuy_5G_VIP'" "$CS_DIR/etc/config/wireless"
	grep -q "option encryption 'sae-mixed'" "$CS_DIR/etc/config/wireless"
	grep -q "option key 'MatKhau5GVIP!'" "$CS_DIR/etc/config/wireless"
	grep -q "option country 'VN'" "$CS_DIR/etc/config/wireless"
	{ _ng_rc=0; grep -q "DOANDUY_MESH" "$CS_DIR/etc/config/wireless" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-adshield-optimizer.sh:557)" >&2; exit 1; }; }
	grep -q "^wifi:config$" "$CS_DIR/wifi.log"
	grep -q "^commit:wireless$" "$CS_DIR/wifi.log"
	grep -q "^wifi:reload$" "$CS_DIR/wifi.log"

	# r218 Regression #7: libuci escaped single/double quotes ('Duy'\''s 2.4G', "My\"Pass\\123") + Hanwckf option band '2.4G'
	rm -f "$CS_DIR/etc/config/wireless.pre_cross_stack.bak" "$CS_DIR/uci_sets.log" "$CS_DIR/wifi.log"
	cat > "$CS_DIR/etc/config/wireless" << 'EOF_MTW_Q'
config wifi-device 'MT7981_1_1'
	option type 'mtwifi'
	option band '2.4G'
	option country 'VN'

config wifi-iface 'default_MT7981_1_1'
	option device 'MT7981_1_1'
	option mode 'ap'
	option ssid 'Duy'\''s 2.4G'
	option encryption 'psk2'
	option key "My\"Pass\\123"

config wifi-device 'MT7981_1_2'
	option type 'mtwifi'
	option band '5G'
	option country 'VN'

config wifi-iface 'default_MT7981_1_2'
	option device 'MT7981_1_2'
	option mode 'ap'
	option ssid 'Duy'\''s 5G'
	option encryption 'sae-mixed'
	option key 'Key'\''5G!'
EOF_MTW_Q
	PATH="$CS_DIR/bin:$PATH" \
	DOANDUY_WIRELESS_CFG="$CS_DIR/etc/config/wireless" \
	DOANDUY_SYS_IEEE80211="$CS_DIR/ieee" \
	DOANDUY_SYS_MODULE_MTWIFI="$CS_DIR/no_mt_wifi" \
	DOANDUY_LIB_MODULES="$CS_DIR/lmod" \
	DOANDUY_WIFI_BIN="$CS_DIR/bin/wifi" \
	DOANDUY_SKIP_SERVICE_RELOAD=1 \
	_dd_heal_cross_stack_wifi

	grep -qxF "default_radio0.ssid=Duy's 2.4G" "$CS_DIR/uci_sets.log"
	grep -qxF 'default_radio0.key=My"Pass\123' "$CS_DIR/uci_sets.log"
	grep -qxF "default_radio1.ssid=Duy's 5G" "$CS_DIR/uci_sets.log"
	grep -qxF "default_radio1.key=Key'5G!" "$CS_DIR/uci_sets.log"

	# Reverse direction (mac80211 -> mtwifi where generated wireless has option band '2.4G')
	rm -rf "$CS_DIR/ieee/phy0" "$CS_DIR/uci_sets.log"
	mkdir -p "$CS_DIR/sys_mtw"
	cat > "$CS_DIR/bin/wifi" << EOF_MOCK_WIFI_MT
#!/bin/sh
if [ "\$1" = "config" ]; then
	cat > "$CS_DIR/etc/config/wireless" << 'EOF_GEN_MTW'
config wifi-device 'MT7981_1_1'
	option type 'mtwifi'
	option band '2.4G'
	option disabled '1'

config wifi-iface 'default_MT7981_1_1'
	option device 'MT7981_1_1'
	option mode 'ap'
	option ssid 'ImmortalWrt'
	option encryption 'none'
EOF_GEN_MTW
fi
EOF_MOCK_WIFI_MT
	chmod +x "$CS_DIR/bin/wifi"
	cat > "$CS_DIR/etc/config/wireless" << 'EOF_SRC_MAC'
config wifi-device 'radio0'
	option type 'mac80211'
	option band '2g'
	option country 'VN'

config wifi-iface 'default_radio0'
	option device 'radio0'
	option mode 'ap'
	option ssid 'Duy'\''s_Reverse_24G'
	option encryption 'psk2'
	option key 'Rev24Key!'
EOF_SRC_MAC
	PATH="$CS_DIR/bin:$PATH" \
	DOANDUY_WIRELESS_CFG="$CS_DIR/etc/config/wireless" \
	DOANDUY_SYS_IEEE80211="$CS_DIR/ieee" \
	DOANDUY_SYS_MODULE_MTWIFI="$CS_DIR/sys_mtw" \
	DOANDUY_LIB_MODULES="$CS_DIR/lmod" \
	DOANDUY_WIFI_BIN="$CS_DIR/bin/wifi" \
	DOANDUY_SKIP_SERVICE_RELOAD=1 \
	_dd_heal_cross_stack_wifi
	grep -qxF "default_MT7981_1_1.ssid=Duy's_Reverse_24G" "$CS_DIR/uci_sets.log"
	grep -qxF "default_MT7981_1_1.key=Rev24Key!" "$CS_DIR/uci_sets.log"
)

# 12-case Hardware Offload Classifier & Policy Matrix (doanduy_offload.sh SSOT)
(
	set -eu
	OFFLOAD_LIB="$REPO_ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_offload.sh"
	[ -r "$OFFLOAD_LIB" ]
	sh -n "$OFFLOAD_LIB"
	ODIR="$TMP_T/offload_matrix"
	_check_offload() {
		local _name="$1" _arch="$2" _dt="$3" _exp_cls="$4" _exp_pol="$5" _exp_badge="$6" _sw="${7:-1}" _hw="${8:-1}"
		local _d="$ODIR/$_name"
		mkdir -p "$_d/sys/firmware/devicetree/base" "$_d/sys/module" "$_d/sys/kernel/debug" "$_d/etc/modules.d" "$_d/proc"
		[ -n "$_dt" ] && printf '%s' "$_dt" | tr '|' '\000' > "$_d/sys/firmware/devicetree/base/compatible"
		shift 8
		while [ "$#" -gt 0 ]; do
			case "$1" in
				mod:*) mkdir -p "$_d/sys/module/${1#mod:}" ;;
				dbg:*) mkdir -p "$_d/sys/kernel/debug/${1#dbg:}" ;;
				hnat_off) mkdir -p "$_d/sys/kernel/debug/hnat" "$_d/sys/module/mtkhnat"; printf 'disabled\n' > "$_d/sys/kernel/debug/hnat/hook_toggle" ;;
				hnat_on) mkdir -p "$_d/sys/kernel/debug/hnat" "$_d/sys/module/mtkhnat"; printf 'enabled\n' > "$_d/sys/kernel/debug/hnat/hook_toggle" ;;
				wed_96) mkdir -p "$_d/sys/module/mt7996e/parameters"; printf 'Y\n' > "$_d/sys/module/mt7996e/parameters/wed_enable" ;;
			esac
			shift
		done
		local _got_cls _got_pol _got_badge
		_got_cls=$(DOANDUY_OFFLOAD_ROOT="$_d" DOANDUY_OFFLOAD_ARCH="$_arch" sh -c '. "$1"; doanduy_detect_offload_class' _ "$OFFLOAD_LIB")
		_got_pol=$(DOANDUY_OFFLOAD_ROOT="$_d" DOANDUY_OFFLOAD_ARCH="$_arch" sh -c '. "$1"; doanduy_resolve_fw4_flow_policy' _ "$OFFLOAD_LIB")
		_got_badge=$(DOANDUY_OFFLOAD_ROOT="$_d" DOANDUY_OFFLOAD_ARCH="$_arch" sh -c '. "$1"; doanduy_runtime_offload_badge "$2" "$3"' _ "$OFFLOAD_LIB" "$_sw" "$_hw")
		if [ "$_got_cls" != "$_exp_cls" ] || [ "$_got_pol" != "$_exp_pol" ] || [ "$_got_badge" != "$_exp_badge" ]; then
			echo "FAIL offload[$_name]: cls=$_got_cls(exp $_exp_cls) pol='$_got_pol'(exp '$_exp_pol') badge=$_got_badge(exp $_exp_badge)" >&2
			exit 1
		fi
	}
	_check_offload qcom_be_ppe aarch64 "qcom,ipq9574" qcom_ppe "1 1 qcom_ppe" PPE 1 1 mod:qcom_ppe
	_check_offload qcom_be_ppe_blocked aarch64 "qcom,ipq9574" qcom_ppe "1 1 qcom_ppe" CPU 0 0 mod:qcom_ppe
	_check_offload nss_beats_ppe aarch64 "qcom,ipq8074" qca_nss "0 0 qca_nss" NSS 0 0 mod:ecm mod:qcom_ppe
	_check_offload hnat_on_beats_ppe0 aarch64 "mediatek,mt7986a" mtk_vendor_hnat "0 0 mtk_vendor_hnat" HNAT 0 0 hnat_on dbg:ppe0
	_check_offload hnat_off_falls_to_ppe aarch64 "mediatek,mt7986a" mtk_ppe "1 1 mtk_ppe" HW-Flow 1 1 hnat_off dbg:ppe0
	_check_offload mt7987_no_wifi_no_dbg aarch64 "mediatek,mt7987a" mtk_ppe "1 1 mtk_ppe" HW-Flow 1 1
	_check_offload mt7621_builtin mips "mediatek,mt7621-soc" mtk_ppe "1 1 mtk_ppe" HW-Flow 1 1
	_check_offload mt7622_builtin aarch64 "mediatek,mt7622-rfb1" mtk_ppe "1 1 mtk_ppe" HW-Flow 1 1
	_check_offload airoha_en7523 armv7l "airoha,en7523" airoha_ppe "1 1 airoha_ppe" HW-Flow 1 1
	_check_offload airoha_an7581 aarch64 "airoha,an7581" airoha_ppe "1 1 airoha_ppe" HW-Flow 1 1
	_check_offload rockchip_with_mt76 aarch64 "rockchip,rk3588" software "1 0 software" SW-Flow 1 0 mod:mt76 mod:mt7996e wed_96
	_check_offload x86_with_mt7996e x86_64 "" software "1 0 software" SW-Flow 1 0 mod:mt7996e wed_96
	_check_offload ipq40xx_sw armv7l "qcom,ipq4019" software "1 0 software" SW-Flow 1 0
	_check_offload unknown_preserves armv7l "vendor,mystery-soc" unknown "keep keep unknown" HW-Flow 1 1
	_wed_96=$(DOANDUY_OFFLOAD_ROOT="$ODIR/x86_with_mt7996e" sh -c '. "$1"; doanduy_read_wed_state' _ "$OFFLOAD_LIB")
	[ "$_wed_96" = "Y" ]

	# Verify downstream consumers preserve 1/1 on unknown hardware (never silently downgrade 1/1 -> 1/0)
	grep -q 'TARGET_FLOW_REASON="unknown_preserve"' "$MWAN"
	grep -q 'elif \[ "\$SOC_TYPE" = "generic" \]; then' "$DEV_OPT"
)

# r235 Table C: inherited FD8 bypass, dynamic CPU masks, mtk_warp WED honest detection
(
	_t5=$(mktemp -d)
	mkdir -p "$_t5/sys/module/mtk_warp/parameters" "$_t5/proc/warp_ctrl/warp0"
	echo N > "$_t5/sys/module/mtk_warp/parameters/wed_enable"
	echo disabled > "$_t5/proc/warp_ctrl/warp0/wed"
	. luci-app-doanduy-modem/root/usr/lib/doanduy_offload.sh
	[ "$(DOANDUY_OFFLOAD_ROOT="$_t5" doanduy_read_wed_state || true)" = "N" ] || { echo "r235 FAIL: mtk_warp disabled reported Y" >&2; exit 1; }
	echo enabled > "$_t5/proc/warp_ctrl/warp0/wed"
	[ "$(DOANDUY_OFFLOAD_ROOT="$_t5" doanduy_read_wed_state)" = "Y" ] || { echo "r235 FAIL: mtk_warp enabled reported N" >&2; exit 1; }
	grep -q '_c="${HW_CORES:-1}"' "$DEV_OPT"
	grep -q '1 << (3 % _c)' "$DEV_OPT"
	rm -rf "$_t5"
)

# r270: Live HNAT/WED telemetry in device_opt.sh status + tcp_be_liberal=1 in apply
(
	_t6=$(mktemp -d)
	mkdir -p "$_t6/sys/kernel/debug/hnat" "$_t6/proc/warp_ctrl/warp0"
	printf 'enabled\n' > "$_t6/sys/kernel/debug/hnat/hook_toggle"
	printf 'PPE num=2\nPPE0: entry num=16384, BIND state num=16\nPPE1: entry num=16384, BIND state num=0\n' > "$_t6/sys/kernel/debug/hnat/hnat_stats"
	printf 'ext devices [0] = ra0  (dev=0, ifindex=17)\next devices [1] = usb0  (dev=0, ifindex=25)\n' > "$_t6/sys/kernel/debug/hnat/external_interface"
	printf 'WED_VERSION: 2.1\n' > "$_t6/proc/warp_ctrl/warp0/wed"
	printf 'WO MCU status: Alive(abc)\n' > "$_t6/proc/warp_ctrl/warp0/wo"
	_s6=$(DOANDUY_OPT_ROOT="$_t6" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_s6" | grep -q '"hw_accel_active":true'
	printf '%s' "$_s6" | grep -q '"hw_accel_flows":16'
	printf '%s' "$_s6" | grep -q '"hw_accel_ppe_num":2'
	printf '%s' "$_s6" | grep -q '"hw_accel_ext_devs":"ra0, usb0"'
	printf '%s' "$_s6" | grep -q 'MediaTek HNAT + WED v2.1 (WO Alive)'
	grep -q 'net.netfilter.nf_conntrack_tcp_be_liberal = 1' "$TMP_T/sysctl.d/99-zz-doanduy-opt.conf"
	rm -rf "$_t6"
)

# r271: Soft-paused Qualcomm ECM status + ath11k Wi-Fi NSS redirect + reconcile_rps entry point
(
	_t7=$(mktemp -d)
	mkdir -p "$_t7/sys/module/ecm" "$_t7/sys/module/ath11k/parameters" "$_t7/sys/kernel/debug/ecm" "$_t7/proc/sys/dev/nss/general"
	printf '1\n' > "$_t7/sys/kernel/debug/ecm/front_end_ipv4_stop"
	printf '1\n' > "$_t7/sys/module/ath11k/parameters/nss_offload"
	printf '1\n' > "$_t7/proc/sys/dev/nss/general/redirect"
	_s7=$(DOANDUY_OPT_ROOT="$_t7" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_s7" | grep -q '"hw_accel_active":false'
	printf '%s' "$_s7" | grep -q 'Qualcomm NSS (Wi-Fi NSS Bật • ECM Tạm nhường Multi-WAN)'
	grep -q 'reconcile_rps)' "$DEV_OPT"
	grep -q 'doanduy_is_qca_ecm_frontend_active' "$REPO_ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_offload.sh"
	rm -rf "$_t7"
)

# r273: Comprehensive AdShield LAN-sync, exact nft tuple verifier, owned-only conntrack flush,
# restore_if_pending serialization, hotplug default epoch + atomic claim, upgrade_inhibit gen release,
# FD 4/9 non-inheritance, and truthful per-family/WAN-scoped NSS/HNAT telemetry + 11_modem.js render
(
	set -eu
	HP96="$REPO_ROOT/luci-app-doanduy-modem/root/etc/hotplug.d/iface/96-doanduy-adshield"
	PKG_HOOKS="$REPO_ROOT/luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh"
	MODEM_JS="$REPO_ROOT/luci-app-doanduy-modem/htdocs/luci-static/resources/view/status/include/11_modem.js"
	[ -f "$HP96" ]
	sh -n "$HP96"
	sh -n "$PKG_HOOKS"
	grep -q '/etc/hotplug.d/iface/96-doanduy-adshield' "$PKG_HOOKS"
	# P2 scope check: 99-zz-doanduy-hnat-guard must NOT be added to _owned_dispatch
	{ _ng_rc=0; grep -q '99-zz-doanduy-hnat-guard' "$PKG_HOOKS" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# P1 default epoch path matches auto_mesh (/var/run/doanduy/auto_mesh_epoch)
	grep -q 'RUN_DIR="${ADSHIELD_RUN_DIR:-${DOANDUY_RUN_DIR:-/var/run/doanduy}}"' "$HP96"
	grep -q 'MESH_EPOCH_FILE="${ADSHIELD_MESH_EPOCH_FILE:-${RUN_DIR}/auto_mesh_epoch}"' "$HP96"

	_t8=$(mktemp -d)
	trap 'rm -rf "$_t8"' EXIT
	mkdir -p "$_t8/bin" "$_t8/etc" "$_t8/cfg" "$_t8/run" "$_t8/lock" "$_t8/dnsmasq.d" "$_t8/hosts"
	printf '1\n' > "$_t8/etc/status"
	printf '0\n' > "$_t8/etc/family"
	printf '' > "$_t8/etc/custom.conf"
	printf 'network.lan.device=br-lan\nnetwork.lan.ipaddr=192.168.1.1\ndhcp.@dnsmasq[0]=dnsmasq\ndhcp.@dnsmasq[0].port=53\ndoanduy_mesh.mesh.mesh_owned_lan=0\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=0\n' > "$_t8/uci8.state"
	cp "$_t8/uci8.state" "$_t8/uci8.state.stage"
	printf 'doanduy_mesh.mesh.mesh_owned_lan=0\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=0\n' > "$_t8/cfg/doanduy_mesh"
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	printf 'fe80::1\n' > "$_t8/live_ip6s"
	printf 'true\n' > "$_t8/lan_up"
	# Deliberately NO adshield_dnat_ip4 cache file to simulate r271 upgrade migration!
	_HOOK="type nat hook prerouting priority -105; policy accept;"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	cat > "$_t8/nf_conntrack" << 'CT8DAT'
ipv4     2 udp      17 29 src=192.168.1.50 dst=1.1.1.1 sport=51234 dport=53 src=192.168.1.14 dst=192.168.1.50 sport=53 dport=51234 [ASSURED] mark=0 use=2
ipv4     2 udp      17 29 src=192.168.1.51 dst=192.168.1.14 sport=51235 dport=53 src=192.168.1.14 dst=192.168.1.51 sport=53 dport=51235 [ASSURED] mark=0 use=2
ipv4     2 udp      17 29 src=192.168.1.53 dst=9.9.9.9 sport=51237 dport=53 src=192.168.1.14 dst=192.168.1.53 sport=1053 dport=51237 [ASSURED] mark=0 use=2
ipv4     2 tcp      6 29 src=192.168.1.52 dst=8.8.8.8 sport=51236 dport=53 src=192.168.1.14 dst=192.168.1.52 sport=53 dport=51236 [ASSURED] mark=0 use=2
CT8DAT

	cat > "$_t8/bin/ip" << 'IP8EOF'
#!/bin/sh
if [ "$1" = "-4" ] && [ "$2" = "-o" ]; then
	while IFS= read -r _lip; do
		[ -n "$_lip" ] && printf '2: br-lan    inet %s/24 brd 192.168.1.255 scope global br-lan\n' "$_lip"
	done < "$TEST_LIVE_IPS"
	exit 0
elif [ "$1" = "-6" ] && [ "$2" = "-o" ]; then
	while IFS= read -r _l6; do
		[ -n "$_l6" ] && printf '2: br-lan    inet6 %s/64 scope link\n' "$_l6"
	done < "$TEST_LIVE_IP6S"
	exit 0
fi
exit 0
IP8EOF
	cat > "$_t8/bin/ubus" << 'UB8EOF'
#!/bin/sh
if [ "$1" = "call" ] && [ "$2" = "network.interface.lan" ]; then
	_u=$(cat "$TEST_LAN_UP" 2>/dev/null || echo true)
	printf '{"up":%s,"l3_device":"br-lan","ipv4-address":[{"address":"192.168.1.14"}]}\n' "$_u"
	exit 0
fi
exit 0
UB8EOF
	cat > "$_t8/bin/jsonfilter" << 'JF8EOF'
#!/bin/sh
_raw=$(cat)
case "$*" in
	*"@.up"*) printf '%s' "$_raw" | sed -n 's/.*"up":\([a-z]*\).*/\1/p' ;;
	*"ipv4-address"*) printf '%s' "$_raw" | sed -n 's/.*"address":"\([^"]*\)".*/\1/p' ;;
	*"@.dns_hijack"*) printf '%s' "$_raw" | sed -n 's/.*"dns_hijack":\([0-9]*\).*/\1/p' ;;
	*"@.active"*) printf '%s' "$_raw" | sed -n 's/.*"active":\([0-9]*\).*/\1/p' ;;
esac
JF8EOF
	cat > "$_t8/bin/nft" << 'NFT8EOF'
#!/bin/sh
if [ "$1" = "-c" ] && [ "$2" = "-f" ]; then
	[ "${TEST_NFT_FAIL:-0}" = "1" ] && exit 1
	[ -s "$3" ] && exit 0 || exit 1
elif [ "$1" = "-f" ]; then
	[ "${TEST_NFT_FAIL:-0}" = "1" ] && exit 1
	[ "${TEST_NFT_APPLY_ONLY_FAIL:-0}" = "1" ] && exit 1
	if [ -n "${TEST_VANISH_ON_APPLY:-}" ]; then
		: > "$TEST_LIVE_IPS"
	fi
	if [ -n "${TEST_APPEND_CT_ON_APPLY:-}" ]; then
		printf '%s\n' "$TEST_APPEND_CT_ON_APPLY" >> "$TEST_CT_FILE"
	fi
	cp "$2" "$TEST_NFT_STATE"
	if [ -n "${TEST_NFT_BUMP_EPOCH_FILE:-}" ]; then
		printf '3\n' > "$TEST_NFT_BUMP_EPOCH_FILE"
	fi
	echo "apply" >> "$TEST_NFT_LOG"
	exit 0
elif [ "$1" = "delete" ] && [ "$2" = "table" ]; then
	[ "${TEST_NFT_DEL_FAIL:-0}" = "1" ] && exit 1
	: > "$TEST_NFT_STATE"
	echo "delete" >> "$TEST_NFT_LOG"
	exit 0
elif [ "$1" = "-n" ] && [ "$2" = "list" ]; then
	[ -s "$TEST_NFT_STATE" ] && cat "$TEST_NFT_STATE" && exit 0 || exit 1
elif [ "$1" = "list" ] && [ "$2" = "tables" ]; then
	[ "${TEST_NFT_LIST_FAIL:-0}" = "1" ] && exit 1
	[ -s "$TEST_NFT_STATE" ] && echo "table inet adshield"
	exit 0
elif [ "$1" = "list" ]; then
	[ -s "$TEST_NFT_STATE" ] && cat "$TEST_NFT_STATE" && exit 0 || exit 1
fi
exit 0
NFT8EOF
	cat > "$_t8/bin/conntrack" << 'CT8EOF'
#!/bin/sh
if [ "$1" = "-L" ]; then
	[ "${TEST_CT_LIST_FAIL:-0}" = "1" ] && exit 1
	exit 0
fi
if [ "$1" = "-D" ] && [ "$2" = "--help" ]; then
	exit 0
fi
echo "ct:$*" >> "$TEST_CT_LOG"
[ "${TEST_CT_DEL_FAIL:-0}" = "1" ] && exit 1
if [ "${TEST_CT_DEL_V6_ONLY_FAIL:-0}" = "1" ]; then
	case " $* " in *" ipv6 "*) exit 1 ;; esac
fi
exit 0
CT8EOF
	cat > "$_t8/bin/nslookup" << 'NS8EOF'
#!/bin/sh
case "$*" in
	*192.168.1.1*|*127.0.0.1*) [ "${TEST_V4_FAIL:-0}" = "1" ] && exit 1 || exit 0 ;;
	*fe80::*|*fd*) [ "${TEST_V6_FAIL:-0}" = "1" ] && exit 1 || exit 0 ;;
esac
[ "${TEST_V4_FAIL:-0}" = "1" ] && exit 1 || exit 0
NS8EOF
	cat > "$_t8/bin/dnsmasq_init" << 'DM8EOF'
#!/bin/sh
if [ -n "${TEST_DM_SWAP_MARKER:-}" ] && [ -f "$TEST_DM_SWAP_MARKER" ]; then
	printf 'adshield=1\nadshield_restore_gen=mesh:99:swap:1:999\n' > "${TEST_DM_SWAP_MARKER}.tmp.$$" && mv -f "${TEST_DM_SWAP_MARKER}.tmp.$$" "$TEST_DM_SWAP_MARKER"
fi
exit 0
DM8EOF
	cat > "$_t8/bin/uci" << 'UCI8EOF'
#!/bin/sh
_cdir=""
while [ $# -gt 0 ]; do
	case "$1" in
		-c) _cdir="$2"; shift 2 ;;
		-t) shift 2 ;;
		-q|-X) shift ;;
		*) break ;;
	esac
done
cmd="$1"; shift
_src_file="$TEST_UCI_STATE"
_pkg_pfx=""
if [ -n "$_cdir" ] && [ -n "${1:-}" ]; then
	_pk="${1%%.*}"
	if [ -r "${_cdir}/${_pk}" ]; then
		_src_file="${_cdir}/${_pk}"
		_pkg_pfx="$_pk"
	fi
fi
case "$cmd" in
	get)
		_key="$1"
		[ -n "$_pkg_pfx" ] && _key="doanduy_mesh.${_key#*.}"
		awk -v k="$_key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); f=1; exit } END { exit(f ? 0 : 1) }' "$_src_file" 2>/dev/null
		;;
	show)
		if [ -n "$_cdir" ] && [ -n "$_pkg_pfx" ]; then
			grep -q 'CORRUPT_UCI' "$_src_file" 2>/dev/null && exit 1
			cat "$_src_file" 2>/dev/null
		elif [ -n "${1:-}" ]; then
			grep "^${1}\." "$_src_file" 2>/dev/null || true
		else
			cat "$_src_file" 2>/dev/null || true
		fi ;;
	*) exit 0 ;;
esac
UCI8EOF
	chmod +x "$_t8/bin/"*

	_r273_ad() {
		ADSHIELD_HOSTS_DIR="$_t8/hosts" \
		ADSHIELD_CONF_DIR="$_t8/dnsmasq.d" \
		ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_FAMILY_FILE="$_t8/etc/family" \
		ADSHIELD_CUSTOM_FILE="$_t8/etc/custom.conf" \
		ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_NFT_FILE="$_t8/run/adshield_nft.conf" \
		ADSHIELD_DNAT_IP4_FILE="$_t8/run/adshield_dnat_ip4" \
		ADSHIELD_DNAT_IP6_FILE="$_t8/run/adshield_dnat_ip6" \
		ADSHIELD_REDIRECT_PORT_FILE="$_t8/run/adshield_redirect_port" \
		ADSHIELD_PROC_CONNTRACK="${ADSHIELD_PROC_CONNTRACK:-$_t8/nf_conntrack}" \
		ADSHIELD_LOCK_FILE="$_t8/lock/adshield.lock" \
		ADSHIELD_NO_PREFETCH=1 \
		ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
		DOANDUY_ADSHIELD_INTENT_LOCK="$_t8/lock/intent.lock" \
		DOANDUY_UCI_CFG_DIR="$_t8/cfg" \
		DOANDUY_UCI_LOCK_DIR="$_t8/lock" \
		DOANDUY_DNSMASQ_LOCK="$_t8/lock/doanduy_dnsmasq.lock" \
		DOANDUY_DNSMASQ_INIT="$_t8/bin/dnsmasq_init" \
		TEST_LIVE_IPS="$_t8/live_ips" \
		TEST_LIVE_IP6S="$_t8/live_ip6s" \
		TEST_LAN_UP="$_t8/lan_up" \
		TEST_NFT_STATE="$_t8/nft.state" \
		TEST_NFT_LOG="$_t8/nft.log" \
		TEST_CT_LOG="$_t8/ct.log" \
		TEST_CT_FILE="$_t8/nf_conntrack" \
		TEST_UCI_STATE="${TEST_UCI_STATE:-$_t8/uci8.state}" \
		PATH="$_t8/bin:$PATH" \
		sh "$ADSHIELD" "$@"
	}

	# 1. check_hijack_active rejects stale .14, missing TCP rule, wrong port :5353, unhooked chain, and stray return rule
	_r273_ad status | grep -q '"dns_hijack":0'
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.1:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	_r273_ad status | grep -q '"dns_hijack":0'
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.1:5353\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.1:5353\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	_r273_ad status | grep -q '"dns_hijack":0'
	# Unhooked chain dstnat MUST fail
	printf 'table inet adshield {\n\tchain dstnat {\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.1:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.1:53\n\t}\n}\n' > "$_t8/nft.state"
	_r273_ad status | grep -q '"dns_hijack":0'
	# Stray return rule before/inside dstnat MUST fail
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\treturn\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.1:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.1:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	_r273_ad status | grep -q '"dns_hijack":0'

	# 2. r271 cacheless upgrade: live stale .14 discovered from nft table, replaced with .1 + [fe80::1],
	#    ONLY owned DNAT conntrack entries deleted (direct DNS .51 AND unrelated :1053 DNAT .53 MUST survive!)
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	_rf_out=$(_r273_ad refresh_firewall ifupdate)
	printf '%s' "$_rf_out" | grep -q '"success":true'
	printf '%s' "$_rf_out" | grep -q '"dns_hijack":1'
	grep -Fq 'dnat ip to 192.168.1.1:53' "$_t8/nft.state"
	grep -Fq 'dnat ip6 to [fe80::1]:53' "$_t8/nft.state"
	{ _ng_rc=0; grep -Fq '192.168.1.14' "$_t8/nft.state" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	grep -Fq -- '-s 192.168.1.50 -d 1.1.1.1 --sport 51234 --dport 53' "$_t8/ct.log"
	grep -Fq -- '-s 192.168.1.52 -d 8.8.8.8 --sport 51236 --dport 53' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.51' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.53' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ "$(cat "$_t8/run/adshield_dnat_ip4")" = "192.168.1.1|53" ]
	[ "$(cat "$_t8/run/adshield_dnat_ip6")" = "fe80::1|53" ]

	# 2b. Same-IP port change (192.168.1.1:53 -> 5353) flushes owned 192.168.1.1|53 conntrack entry
	printf 'ipv4     2 udp      17 29 src=192.168.1.60 dst=1.1.1.1 sport=55555 dport=53 src=192.168.1.1 dst=192.168.1.60 sport=53 dport=55555 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	: > "$_t8/ct.log"
	printf '192.168.1.1|53\n' > "$_t8/run/adshield_dnat_ip4"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.1:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.1:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	sed 's/port=53$/port=5353/' "$_t8/uci8.state" > "$_t8/uci8.p5353"
	TEST_UCI_STATE="$_t8/uci8.p5353" _r273_ad refresh_firewall ifupdate | grep -q '"dns_hijack":1'
	grep -Fq -- '-s 192.168.1.60 -d 1.1.1.1 --sport 55555 --dport 53' "$_t8/ct.log"
	[ "$(cat "$_t8/run/adshield_dnat_ip4")" = "192.168.1.1|5353" ]

	# 2c. P1.4: Expanded IPv6 procfs tuple matches compressed [fe80::14]:53; delete/enum failure preserves retry until recovery
	printf 'ipv6     10 udp      17 29 src=fe80:0000:0000:0000:0000:0000:0000:0050 dst=2001:4860:4860:0000:0000:0000:0000:8888 sport=54321 dport=53 src=fe80:0000:0000:0000:0000:0000:0000:0014 dst=fe80:0000:0000:0000:0000:0000:0000:0050 sport=53 dport=54321 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'fe80::14|53\n' > "$_t8/run/adshield_dnat_ip6"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv6 udp dport 53 dnat ip6 to [fe80::14]:53\n\t\tiifname "br-lan" meta nfproto ipv6 tcp dport 53 dnat ip6 to [fe80::14]:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	rm -f "$_t8/run/adshield_ct_retry"
	# Failed conntrack -D queues retry
	TEST_CT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate | grep -q '"dns_hijack":1'
	grep -qx '6|fe80::14|53' "$_t8/run/adshield_ct_retry"
	# Failed enumeration preserves retry
	: > "$_t8/ct.log"
	ADSHIELD_PROC_CONNTRACK="$_t8/missing_ct" TEST_CT_LIST_FAIL=1 _r273_ad refresh_firewall ifupdate | grep -q '"dns_hijack":1'
	grep -qx '6|fe80::14|53' "$_t8/run/adshield_ct_retry"
	# Recovery flushes expanded IPv6 tuple and clears retry file
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate | grep -q '"dns_hijack":1'
	grep -Fq -- '-s fe80:0000:0000:0000:0000:0000:0000:0050' "$_t8/ct.log"
	[ ! -f "$_t8/run/adshield_ct_retry" ]

	# 3. IPv4 probe fail + IPv6 probe OK -> retains valid IPv6 rules with NO stale IPv4!
	TEST_V4_FAIL=1 _r273_ad refresh_firewall ifupdate | grep -q '"dns_hijack":1'
	grep -Fq 'dnat ip6 to [fe80::1]:53' "$_t8/nft.state"
	{ _ng_rc=0; grep -Fq 'dnat ip to' "$_t8/nft.state" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }

	# 4. Independent nft -f failure after nft -c passes, address vanishing during publish, and paused delete failure
	# Gate R6-1 (P1.4): Rejected nft -f flushes previous .14:53 while preserving unrelated translation to unpublished candidate .1:53!
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	if TEST_NFT_APPLY_ONLY_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273: nft -f fail masked" >&2; exit 1; fi
	[ ! -s "$_t8/nft.state" ]
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.51' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.53' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# Gate R7-4 (P1.4): Cacheless .14:53 -> .1:53 replacement followed by vanished IP flushes owned .14:53 (.50) AND
	#                   newly created .1:53 (.61), while PRESERVING pre-existing independent .1:53 (.60), .51, and .53!
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	_ct_new61='ipv4     2 udp      17 29 src=192.168.1.61 dst=9.9.9.9 sport=55561 dport=53 src=192.168.1.1 dst=192.168.1.61 sport=53 dport=55561 [ASSURED] mark=0 use=2'
	if TEST_VANISH_ON_APPLY=1 TEST_APPEND_CT_ON_APPLY="$_ct_new61" TEST_V6_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273: vanished IP during publish masked" >&2; exit 1; fi
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	[ ! -s "$_t8/nft.state" ]
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	grep -Fq -- '-s 192.168.1.61' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.51' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.53' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# Gate 4b (R8 P1.2 Path B): Vanished IP + nft delete table failure queues BOTH .14 and .1 in ct_retry,
	#                           retains pre-existing .60 in adshield_ct_exclude, and subsequent cleanup retry
	#                           flushes .50 AND .61 while PRESERVING .60, .51, and .53 (then clears retry & exclude)!
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4b"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	if TEST_VANISH_ON_APPLY=1 TEST_APPEND_CT_ON_APPLY="$_ct_new61" TEST_V6_FAIL=1 TEST_NFT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273: vanished IP + del fail masked" >&2; exit 1; fi
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"
	grep -qx '4|192.168.1.1|53' "$_t8/run/adshield_ct_retry"
	[ -s "$_t8/run/adshield_ct_exclude" ]
	grep -Fq '192.168.1.60' "$_t8/run/adshield_ct_exclude"
	# Now retry cleanup (paused router removes nft table & flushes retry targets) using the retained exclusions!
	: > "$_t8/ct.log"
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	touch "$_t8/mesh_paused"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	[ ! -s "$_t8/nft.state" ]
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_exclude" ]
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	grep -Fq -- '-s 192.168.1.61' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.51' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.53' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"

	# Gate 4c (R9 / R8 P1.2): Exclusion-merge allocation failure falls back to CT_SKIP_FILE (protecting .60);
	#                          total persistence failure refuses nft -f; pruning failure preserves unrelated exclusions!
	_real_mktemp=$(command -v mktemp)
	cat > "$_t8/bin/mktemp" << MKT8EOF
#!/bin/sh
case "\$*" in
	*adshield_ctexm*) [ "\${TEST_FAIL_CTEXM_MKTEMP:-0}" = "1" ] && exit 1 ;;
	*adshield_ctpr*) [ "\${TEST_FAIL_CTPR_MKTEMP:-0}" = "1" ] && exit 1 ;;
esac
exec "$_real_mktemp" "\$@"
MKT8EOF
	chmod +x "$_t8/bin/mktemp"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"; : > "$_t8/nft.log"
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4c"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	if TEST_FAIL_CTEXM_MKTEMP=1 TEST_VANISH_ON_APPLY=1 TEST_APPEND_CT_ON_APPLY="$_ct_new61" TEST_V6_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4c: vanished IP masked" >&2; exit 1; fi
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# Total persistence failure (both ctexm mktemp fail AND adshield_ct_skip blocked by directory) -> refuses nft -f!
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	rm -f "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	mkdir -p "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/nft.log"; : > "$_t8/ct.log"
	if TEST_FAIL_CTEXM_MKTEMP=1 TEST_V6_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4c: total persistence fail allowed nft -f" >&2; exit 1; fi
	{ _ng_rc=0; grep -qx 'apply' "$_t8/nft.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	rmdir "$_t8/run/adshield_ct_skip"
	# Pruning failure (ctpr mktemp fail) MUST preserve unrelated target exclusions intact!
	printf '4|192.168.1.14|53|udp|192.168.1.50|1.1.1.1|51234|53|192.168.1.14|192.168.1.50|53|51234\n6|fe80:0000:0000:0000:0000:0000:0000:0001|53|udp|fe80::2|2001:4860:4860::8888|51111|53|fe80::1|fe80::2|53|51111\n' > "$_t8/run/adshield_ct_exclude"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	touch "$_t8/mesh_paused"
	TEST_FAIL_CTPR_MKTEMP=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1 || true
	rm -f "$_t8/mesh_paused"
	[ -s "$_t8/run/adshield_ct_exclude" ]
	grep -Fq '6|fe80:0000:0000:0000:0000:0000:0000:0001|53|' "$_t8/run/adshield_ct_exclude"
	rm -f "$_t8/bin/mktemp" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"

	# Gate 4d (R10 / P1.2): Independent partial-merge failures (existing-file cat fail & candidate-prefix awk fail)
	#                       preserve family-1 exclusions, mark family-2 in CT_SKIP_FILE, leave foreign tuples intact,
	#                       and unreadable CT_EXCLUDE_FILE fails closed with zero conntrack -D!
	_real_cat=$(command -v cat)
	_real_awk=$(command -v awk)
	cat > "$_t8/bin/cat" << CAT8EOF
#!/bin/sh
if [ "\${TEST_FAIL_CAT_EX:-0}" = "1" ]; then
	for _a in "\$@"; do
		case "\$_a" in *adshield_ct_exclude) exit 1 ;; esac
	done
fi
exec "$_real_cat" "\$@"
CAT8EOF
	cat > "$_t8/bin/awk" << AWK8EOF
#!/bin/sh
if [ "\${TEST_FAIL_AWK_PFX6:-0}" = "1" ]; then
	case "\$*" in *p=6\|fe80:*) exit 1 ;; esac
fi
exec "$_real_awk" "\$@"
AWK8EOF
	chmod +x "$_t8/bin/cat" "$_t8/bin/awk"
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4d"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	printf 'ipv6     10 udp      17 29 src=fe80::60 dst=2001:4860:4860::8888 sport=51660 dport=53 src=fe80::1 dst=fe80::60 sport=53 dport=51660 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	# 4d-1: Existing-file cat failure on 2nd-family (IPv6) merge
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	if TEST_FAIL_CAT_EX=1 TEST_VANISH_ON_APPLY=1 TEST_NFT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4d-1: cat fail masked" >&2; exit 1; fi
	grep -Fq '4|192.168.1.1|53|' "$_t8/run/adshield_ct_exclude"
	grep -qx '6|fe80:0000:0000:0000:0000:0000:0000:0001|53' "$_t8/run/adshield_ct_skip"
	: > "$_t8/ct.log"
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	touch "$_t8/mesh_paused"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq 'fe80::60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# 4d-2: Candidate-prefix awk failure on 2nd-family (IPv6) merge
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	if TEST_FAIL_AWK_PFX6=1 TEST_VANISH_ON_APPLY=1 TEST_NFT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4d-2: awk pfx fail masked" >&2; exit 1; fi
	grep -Fq '4|192.168.1.1|53|' "$_t8/run/adshield_ct_exclude"
	grep -qx '6|fe80:0000:0000:0000:0000:0000:0000:0001|53' "$_t8/run/adshield_ct_skip"
	: > "$_t8/ct.log"
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"
	touch "$_t8/mesh_paused"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq 'fe80::60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# 4d-3 (R13 / P1.3): Unreadable (directory) adshield_ct_exclude during flush pins retirement-time snapshot
	#                     without running conntrack -D; recovery with .60 excluded and newly added foreign .62
	#                     MUST delete .50 while leaving BOTH .60 and .62 untouched!
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	cp "$_t8/nf_conntrack" "$_t8/nf_conntrack.bak_g4d3"
	printf 'ipv4     2 udp      17 29 src=192.168.1.60 dst=8.8.8.8 sport=51660 dport=53 src=192.168.1.14 dst=192.168.1.60 sport=53 dport=51660 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	rm -f "$_t8/bin/cat" "$_t8/bin/awk" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples"
	mkdir -p "$_t8/run/adshield_ct_exclude"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	touch "$_t8/mesh_paused"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	[ ! -s "$_t8/ct.log" ]
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"
	grep -Fq '4|192.168.1.14|53|udp|192.168.1.50|' "$_t8/run/adshield_ct_retry_tuples"
	grep -Fq '4|192.168.1.14|53|udp|192.168.1.60|' "$_t8/run/adshield_ct_retry_tuples"
	rmdir "$_t8/run/adshield_ct_exclude"
	printf '4|192.168.1.14|53|udp|192.168.1.60|8.8.8.8|51660|53|192.168.1.14|192.168.1.60|53|51660\n' > "$_t8/run/adshield_ct_exclude"
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	mv -f "$_t8/nf_conntrack.bak_g4d3" "$_t8/nf_conntrack"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_retry_tuples" ]
	[ ! -f "$_t8/run/adshield_ct_exclude" ]
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"

	# Gate 4e (R11 / P1.2): After successful nft table removal, failed conntrack -D pins exact failed 9-field tuples
	#                       in adshield_ct_retry_tuples; a newly created foreign .62 -> .14:53 tuple added before retry
	#                       MUST survive while pinned owned .50 is deleted cleanly!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4e"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	touch "$_t8/mesh_paused"
	TEST_CT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	[ ! -s "$_t8/nft.state" ]
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"
	grep -Fq '4|192.168.1.14|53|udp|192.168.1.50|' "$_t8/run/adshield_ct_retry_tuples"
	# Introduce new foreign DNAT tuple .62 -> .14:53 AFTER table removal
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_retry_tuples" ]

	# Gate 4f (R12 / P1.2): Transient `nft list tables` failure on retired retry-only target MUST preserve its tuple pin
	#                       so subsequent recovery deletes pinned .50 while leaving foreign .62 untouched!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4f"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	touch "$_t8/mesh_paused"
	TEST_CT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	[ ! -s "$_t8/nft.state" ]
	[ ! -f "$_t8/run/adshield_dnat_ip4" ]
	grep -Fq '4|192.168.1.14|53|udp|192.168.1.50|' "$_t8/run/adshield_ct_retry_tuples"
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	if TEST_NFT_LIST_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4f: nft list tables fail masked" >&2; exit 1; fi
	grep -Fq '4|192.168.1.14|53|udp|192.168.1.50|' "$_t8/run/adshield_ct_retry_tuples"
	rm -f "$_t8/mesh_paused"
	if TEST_NFT_APPLY_ONLY_FAIL=1 TEST_NFT_LIST_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4f: apply+list fail masked" >&2; exit 1; fi
	grep -Fq '4|192.168.1.14|53|udp|192.168.1.50|' "$_t8/run/adshield_ct_retry_tuples"
	touch "$_t8/mesh_paused"
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_retry_tuples" ]

	# Gate 4g (R12 / P1.3): Re-publishing a previously pinned retry-only target followed by immediate rollback
	#                       MUST delete BOTH old owned .50 and newly created owned .61 while preserving foreign .60/.62!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4g"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	: > "$_t8/nft.state"
	printf 'ipv4     2 udp      17 29 src=192.168.1.50 dst=1.1.1.1 sport=51550 dport=53 src=192.168.1.1 dst=192.168.1.50 sport=53 dport=51550 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'ipv4     2 udp      17 29 src=192.168.1.60 dst=8.8.8.8 sport=51660 dport=53 src=192.168.1.1 dst=192.168.1.60 sport=53 dport=51660 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.1 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf '4|192.168.1.1|53\n' > "$_t8/run/adshield_ct_retry"
	printf '4|192.168.1.1|53|udp|192.168.1.50|1.1.1.1|51550|53|192.168.1.1|192.168.1.50|53|51550\n' > "$_t8/run/adshield_ct_retry_tuples"
	_ct_new61_g4g='ipv4     2 udp      17 29 src=192.168.1.61 dst=9.9.9.9 sport=51661 dport=53 src=192.168.1.1 dst=192.168.1.61 sport=53 dport=51661 [ASSURED] mark=0 use=2'
	printf '192.168.1.1\n' > "$_t8/live_ips"
	: > "$_t8/ct.log"
	if TEST_VANISH_ON_APPLY=1 TEST_APPEND_CT_ON_APPLY="$_ct_new61_g4g" TEST_V6_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4g: vanished IP rollback masked" >&2; exit 1; fi
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	grep -Fq -- '-s 192.168.1.61' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_retry_tuples" ]
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"

	# Gate 4h (R12 / P1.4): If initial tuple-pin persistence (mktemp *adshield_ctrp*) fails after conntrack -D fails,
	#                       exit nonzero, quarantine target in adshield_ct_skip, leave NO broad retry, and preserve .62!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4h"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	mkdir -p "$_t8/bin_mkfail"
	_real_mktemp=$(command -v mktemp)
	cat > "$_t8/bin_mkfail/mktemp" <<MKF8EOF
#!/bin/sh
case "\$*" in
	*adshield_ctrp*) exit 1 ;;
esac
exec "$_real_mktemp" "\$@"
MKF8EOF
	chmod +x "$_t8/bin_mkfail/mktemp"
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	touch "$_t8/mesh_paused"
	if TEST_CT_DEL_FAIL=1 PATH="$_t8/bin_mkfail:$PATH" _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4h: tuple pin failure masked" >&2; exit 1; fi
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_skip"
	{ [ ! -f "$_t8/run/adshield_ct_retry" ] || ! grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"; }
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	rm -rf "$_t8/bin_mkfail" "$_t8/run/adshield_ct_skip" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"

	# Gate 4i (R13 / P1.3): Conntrack enumeration failure on unpinned retiring target MUST quarantine in adshield_ct_skip
	#                       (nonzero exit, NO unpinned broad retry), leaving newly added foreign .62 untouched on recovery!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4i"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	touch "$_t8/mesh_paused"
	if ADSHIELD_PROC_CONNTRACK="$_t8/missing_ct" TEST_CT_LIST_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4i: enum fail masked" >&2; exit 1; fi
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_skip"
	{ [ ! -f "$_t8/run/adshield_ct_retry" ] || ! grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"; }
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	rm -f "$_t8/run/adshield_ct_skip" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"

	# Gate 4j (R13 / P1.4): Unwritable staging ($_t_f) and retry ($_new_retry) temp files MUST fail nonzero,
	#                       preserve existing adshield_ct_retry + adshield_ct_retry_tuples, and recover cleanly!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4j"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf '4|192.168.1.14|53\n' > "$_t8/run/adshield_ct_retry"
	_g4j_tup=$(awk '$1=="ipv4" && /src=192\.168\.1\.50 / && /src=192\.168\.1\.14 /{for(i=1;i<=NF;i++){if($i~/^src=/){s[++ns]=substr($i,5)}else if($i~/^dst=/){d[++nd]=substr($i,5)}else if($i~/^sport=/){sp[++nsp]=substr($i,7)}else if($i~/^dport=/){dp[++ndp]=substr($i,7)}} print "4|192.168.1.14|53|udp|" s[1] "|" d[1] "|" sp[1] "|" dp[1] "|" s[2] "|" d[2] "|" sp[2] "|" dp[2]; exit}' "$_t8/nf_conntrack")
	printf '%s\n' "$_g4j_tup" > "$_t8/run/adshield_ct_retry_tuples"
	mkdir -p "$_t8/bin_mkimm"
	: > "$_t8/imm_files.log"
	cat > "$_t8/bin_mkimm/mktemp" <<MKIMM8EOF
#!/bin/sh
_f=\$("$_real_mktemp" "\$@") || exit \$?
case "\$*" in
	*"\${TEST_IMM_PAT:-__never__}"*)
		chattr +i "\$_f" 2>/dev/null || chmod 000 "\$_f" 2>/dev/null || true
		if ( printf x > "\$_f" ) 2>/dev/null; then
			rm -f "\$_f" && ln -sf /dev/full "\$_f"
		else
			printf '%s\n' "\$_f" >> "$_t8/imm_files.log"
		fi
		;;
esac
printf '%s\n' "\$_f"
MKIMM8EOF
	chmod +x "$_t8/bin_mkimm/mktemp"
	touch "$_t8/mesh_paused"
	# Sub-check 1: unwritable $_t_f (*adshield_cttgts*)
	if TEST_IMM_PAT="adshield_cttgts" PATH="$_t8/bin_mkimm:$PATH" _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4j-1: cttgts write fail masked" >&2; exit 1; fi
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"
	grep -qxF "$_g4j_tup" "$_t8/run/adshield_ct_retry_tuples"
	# Sub-check 2: unwritable $_new_retry (*adshield_ctrt*) on conntrack -D fail
	if TEST_CT_DEL_FAIL=1 TEST_IMM_PAT="adshield_ctrt" PATH="$_t8/bin_mkimm:$PATH" _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4j-2: ctrt write fail masked" >&2; exit 1; fi
	grep -qx '4|192.168.1.14|53' "$_t8/run/adshield_ct_retry"
	grep -qxF "$_g4j_tup" "$_t8/run/adshield_ct_retry_tuples"
	while IFS= read -r _imf; do [ -n "$_imf" ] && { chattr -i "$_imf" 2>/dev/null || true; rm -f "$_imf" 2>/dev/null || true; }; done < "$_t8/imm_files.log"
	rm -rf "$_t8/bin_mkimm" "$_t8/imm_files.log"
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_retry_tuples" ]

	# Gate 4k (R14 / P1.4): Re-publishing a pinned target that also has a pre-existing foreign exclusion (.60)
	#                       followed by nft -f failure MUST restore .60 exclusion, delete .50, and leave BOTH .60 and .63 untouched!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4k"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	: > "$_t8/nft.state"
	printf 'ipv4     2 udp      17 29 src=192.168.1.50 dst=1.1.1.1 sport=51550 dport=53 src=192.168.1.1 dst=192.168.1.50 sport=53 dport=51550 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'ipv4     2 udp      17 29 src=192.168.1.60 dst=8.8.8.8 sport=51660 dport=53 src=192.168.1.1 dst=192.168.1.60 sport=53 dport=51660 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'ipv4     2 udp      17 29 src=192.168.1.63 dst=9.9.9.9 sport=51663 dport=53 src=192.168.1.1 dst=192.168.1.63 sport=53 dport=51663 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf '4|192.168.1.1|53\n' > "$_t8/run/adshield_ct_retry"
	printf '4|192.168.1.1|53|udp|192.168.1.50|1.1.1.1|51550|53|192.168.1.1|192.168.1.50|53|51550\n' > "$_t8/run/adshield_ct_retry_tuples"
	printf '4|192.168.1.1|53|udp|192.168.1.60|8.8.8.8|51660|53|192.168.1.1|192.168.1.60|53|51660\n' >> "$_t8/run/adshield_ct_retry_tuples"
	printf '4|192.168.1.1|53|udp|192.168.1.60|8.8.8.8|51660|53|192.168.1.1|192.168.1.60|53|51660\n' > "$_t8/run/adshield_ct_exclude"
	printf '192.168.1.1\n' > "$_t8/live_ips"
	: > "$_t8/ct.log"
	if TEST_NFT_APPLY_ONLY_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4k: nft -f fail masked" >&2; exit 1; fi
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.63' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	rm -f "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	printf '192.168.1.14\n192.168.1.1\n' > "$_t8/live_ips"

	# Gate 4l (R14 / P1.5): With two pinned retry targets (IPv4 .14:53 + IPv6 fe80::14:53), if target #1 succeeds
	#                       and target #2 fails while retry staging (*adshield_ctrt*) is unwritable, target #1's pin
	#                       MUST remain intact until retry metadata commit succeeds so recovery NEVER touches .62!
	_ct_pre_bak="$_t8/nf_conntrack.bak_g4l"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_retry_tuples" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	: > "$_t8/nft.state"
	printf 'ipv4     2 udp      17 29 src=192.168.1.62 dst=8.8.4.4 sport=51662 dport=53 src=192.168.1.14 dst=192.168.1.62 sport=53 dport=51662 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	printf 'ipv6     10 udp      17 29 src=fe80:0000:0000:0000:0000:0000:0000:0050 dst=2001:4860:4860:0000:0000:0000:0000:8888 sport=54321 dport=53 src=fe80:0000:0000:0000:0000:0000:0000:0014 dst=fe80:0000:0000:0000:0000:0000:0000:0050 sport=53 dport=54321 [ASSURED] mark=0 use=2\n' >> "$_t8/nf_conntrack"
	_g4l_t4=$(awk '$1=="ipv4" && /src=192\.168\.1\.50 / && /src=192\.168\.1\.14 /{for(i=1;i<=NF;i++){if($i~/^src=/){s[++ns]=substr($i,5)}else if($i~/^dst=/){d[++nd]=substr($i,5)}else if($i~/^sport=/){sp[++nsp]=substr($i,7)}else if($i~/^dport=/){dp[++ndp]=substr($i,7)}} print "4|192.168.1.14|53|udp|" s[1] "|" d[1] "|" sp[1] "|" dp[1] "|" s[2] "|" d[2] "|" sp[2] "|" dp[2]; exit}' "$_t8/nf_conntrack")
	_g4l_t6="6|fe80:0000:0000:0000:0000:0000:0000:0014|53|udp|fe80:0000:0000:0000:0000:0000:0000:0050|2001:4860:4860:0000:0000:0000:0000:8888|54321|53|fe80:0000:0000:0000:0000:0000:0000:0014|fe80:0000:0000:0000:0000:0000:0000:0050|53|54321"
	printf '4|192.168.1.14|53\n6|fe80::14|53\n' > "$_t8/run/adshield_ct_retry"
	printf '%s\n%s\n' "$_g4l_t4" "$_g4l_t6" > "$_t8/run/adshield_ct_retry_tuples"
	mkdir -p "$_t8/bin_mkimm"
	: > "$_t8/imm_files.log"
	cat > "$_t8/bin_mkimm/mktemp" <<MKIMM8LEOF
#!/bin/sh
_f=\$("$_real_mktemp" "\$@") || exit \$?
case "\$*" in
	*"\${TEST_IMM_PAT:-__never__}"*)
		chattr +i "\$_f" 2>/dev/null || chmod 000 "\$_f" 2>/dev/null || true
		if ( printf x > "\$_f" ) 2>/dev/null; then
			rm -f "\$_f" && ln -sf /dev/full "\$_f"
		else
			printf '%s\n' "\$_f" >> "$_t8/imm_files.log"
		fi
		;;
esac
printf '%s\n' "\$_f"
MKIMM8LEOF
	chmod +x "$_t8/bin_mkimm/mktemp"
	: > "$_t8/ct.log"
	touch "$_t8/mesh_paused"
	if TEST_CT_DEL_V6_ONLY_FAIL=1 TEST_IMM_PAT="adshield_ctrt" PATH="$_t8/bin_mkimm:$PATH" _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273 g4l: ctrt write fail masked" >&2; exit 1; fi
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	grep -qxF "$_g4l_t4" "$_t8/run/adshield_ct_retry_tuples"
	grep -qxF "$_g4l_t6" "$_t8/run/adshield_ct_retry_tuples"
	while IFS= read -r _imf; do [ -n "$_imf" ] && { chattr -i "$_imf" 2>/dev/null || true; rm -f "$_imf" 2>/dev/null || true; }; done < "$_t8/imm_files.log"
	rm -rf "$_t8/bin_mkimm" "$_t8/imm_files.log"
	grep -v 'src=192\.168\.1\.50 ' "$_t8/nf_conntrack" > "$_t8/nf_conntrack.tmp" && mv -f "$_t8/nf_conntrack.tmp" "$_t8/nf_conntrack"
	: > "$_t8/ct.log"
	_r273_ad refresh_firewall ifupdate >/dev/null 2>&1
	rm -f "$_t8/mesh_paused"
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	grep -Fq -- '-s fe80:0000:0000:0000:0000:0000:0000:0050' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.62' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	[ ! -f "$_t8/run/adshield_ct_retry_tuples" ]

	if TEST_NFT_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273: nft apply fail masked" >&2; exit 1; fi
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	touch "$_t8/mesh_paused"
	if TEST_NFT_DEL_FAIL=1 _r273_ad refresh_firewall ifupdate >/dev/null 2>&1; then echo "FAIL r273: nft del fail masked while paused" >&2; exit 1; fi
	rm -f "$_t8/mesh_paused"

	# 5. restore_if_pending:
	#    5a. Blocked when lan_reload_pending=1 (transient flag) -> exit 75, keeps marker
	printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	printf '2|192.168.1.1\n' > "$_t8/run/adshield_lan_ready"
	printf 'doanduy_mesh.mesh.lan_reload_pending=1\n' > "$_t8/cfg/doanduy_mesh"
	_r_rc=0
	_r273_ad restore_if_pending 192.168.1.1 2 >/dev/null 2>&1 || _r_rc=$?
	[ "$_r_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	#    5a2. P0.1: Genuine committed-package read failure (dangling symlink) -> fail closed (exit 75)!
	rm -f "$_t8/cfg/doanduy_mesh"
	ln -sf /nonexistent_mesh_cfg "$_t8/cfg/doanduy_mesh"
	_r_rc=0
	_r273_ad restore_if_pending 192.168.1.1 2 >/dev/null 2>&1 || _r_rc=$?
	[ "$_r_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	#    5a3. P0.1: Corrupt committed package -> fail closed (exit 75)!
	rm -f "$_t8/cfg/doanduy_mesh"
	printf 'CORRUPT_UCI\n' > "$_t8/cfg/doanduy_mesh"
	_r_rc=0
	_r273_ad restore_if_pending 192.168.1.1 2 >/dev/null 2>&1 || _r_rc=$?
	[ "$_r_rc" -eq 75 ]
	#    5b. P0.1: SUCCEEDS with pending options COMPLETELY ABSENT and persistent rollback flags =1!
	printf 'doanduy_mesh.mesh.mesh_owned_lan=1\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=1\n' > "$_t8/cfg/doanduy_mesh"
	_r_ok=$(_r273_ad restore_if_pending 192.168.1.1 2)
	printf '%s' "$_r_ok" | grep -q '"restored":1'
	printf '%s' "$_r_ok" | grep -q '"dns_hijack":1'
	[ ! -f "$_t8/mesh_saved_svc.adshield_restore" ]
	grep -Fq 'dnat ip to 192.168.1.1:53' "$_t8/nft.state"
	#    5c. Simulate explicit user `adshield off` clearing marker before queued worker runs restore_if_pending:
	printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	_r273_ad off | grep -q '"success":true'
	[ ! -f "$_t8/mesh_saved_svc.adshield_restore" ]
	_r273_ad restore_if_pending 192.168.1.1 2 | grep -q '"restored":0'
	[ "$(cat "$_t8/etc/status")" = "0" ]
	#    5d. P1.1: `adshield off` STILL removes firewall DNAT even if clearing restore intent fails (root-proof non-empty dir)!
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.1:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.1:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	mkdir -p "$_t8/mesh_saved_svc.adshield_restore/sub"
	_off_rc=0
	_off_out=$(_r273_ad off) || _off_rc=$?
	[ "$_off_rc" -ne 0 ]
	printf '%s' "$_off_out" | grep -q '"partial":true'
	[ ! -s "$_t8/nft.state" ]
	rm -rf "$_t8/mesh_saved_svc.adshield_restore"
	#    5e. P1.2: Generation mismatch during DNS enable MUST preserve newer marker & roll back DNS + firewall!
	printf 'adshield=1\nadshield_restore_gen=mesh:2:old:1:1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	_gm_rc=0
	TEST_DM_SWAP_MARKER="$_t8/mesh_saved_svc.adshield_restore" _r273_ad restore_if_pending 192.168.1.1 2 >/dev/null 2>&1 || _gm_rc=$?
	[ "$_gm_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	grep -qx 'adshield_restore_gen=mesh:99:swap:1:999' "$_t8/mesh_saved_svc.adshield_restore"
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ ! -s "$_t8/nft.state" ]
	#    5f. Gate 2 / R8 P1.2 Path A: Epoch bump during nft -f (Stage 3 rollback) flushes owned .14:53 (.50) AND
	#                                  newly created .1:53 (.61), while PRESERVING pre-existing independent .1:53 (.60), .51, .53!
	printf 'adshield=1\nadshield_restore_gen=mesh:2:old:1:2\n' > "$_t8/mesh_saved_svc.adshield_restore"
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	printf '2|192.168.1.1\n' > "$_t8/run/adshield_lan_ready"
	rm -f "$_t8/run/adshield_dnat_ip4" "$_t8/run/adshield_dnat_ip6" "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_ct_exclude" "$_t8/run/adshield_ct_skip"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	: > "$_t8/ct.log"
	_ct_pre_bak="$_t8/nf_conntrack.bak_5f"
	cp "$_t8/nf_conntrack" "$_ct_pre_bak"
	_epb_rc=0
	TEST_NFT_BUMP_EPOCH_FILE="$_t8/run/auto_mesh_epoch" TEST_APPEND_CT_ON_APPLY="$_ct_new61" _r273_ad restore_if_pending 192.168.1.1 2 >/dev/null 2>&1 || _epb_rc=$?
	mv -f "$_ct_pre_bak" "$_t8/nf_conntrack"
	[ "$_epb_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ ! -s "$_t8/nft.state" ]
	grep -Fq -- '-s 192.168.1.50' "$_t8/ct.log"
	grep -Fq -- '-s 192.168.1.61' "$_t8/ct.log"
	{ _ng_rc=0; grep -Fq '192.168.1.60' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.51' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	{ _ng_rc=0; grep -Fq '192.168.1.53' "$_t8/ct.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	[ ! -f "$_t8/run/adshield_ct_exclude" ]
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	_fwf_rc=0
	TEST_NFT_FAIL=1 _r273_ad restore_if_pending 192.168.1.1 2 >/dev/null 2>&1 || _fwf_rc=$?
	[ "$_fwf_rc" -ne 0 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ ! -s "$_t8/nft.state" ]
	#    5g. Gate 1 (P1.1): Cold boot with persistent marker & NO epoch/readiness files (defer when pending, restore on 1st pass when clear!)
	rm -f "$_t8/run/auto_mesh_epoch" "$_t8/run/adshield_lan_ready" "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.retry"
	printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	printf 'doanduy_mesh.mesh.lan_reload_pending=1\n' > "$_t8/cfg/doanduy_mesh"
	cat > "$_t8/bin/ad_wrap_cb" << 'AWCB'
#!/bin/sh
ADSHIELD_HOSTS_DIR="$TEST_CB_T8/hosts" ADSHIELD_CONF_DIR="$TEST_CB_T8/dnsmasq.d" \
ADSHIELD_STATUS_FILE="$TEST_CB_T8/etc/status" ADSHIELD_FAMILY_FILE="$TEST_CB_T8/etc/family" \
ADSHIELD_CUSTOM_FILE="$TEST_CB_T8/etc/custom.conf" ADSHIELD_RUN_DIR="$TEST_CB_T8/run" \
ADSHIELD_NFT_FILE="$TEST_CB_T8/run/adshield_nft.conf" ADSHIELD_DNAT_IP4_FILE="$TEST_CB_T8/run/adshield_dnat_ip4" \
ADSHIELD_DNAT_IP6_FILE="$TEST_CB_T8/run/adshield_dnat_ip6" ADSHIELD_REDIRECT_PORT_FILE="$TEST_CB_T8/run/adshield_redirect_port" \
ADSHIELD_PROC_CONNTRACK="$TEST_CB_T8/nf_conntrack" ADSHIELD_LOCK_FILE="$TEST_CB_T8/lock/adshield.lock" \
ADSHIELD_NO_PREFETCH=1 ADSHIELD_MESH_PAUSED_FILE="$TEST_CB_T8/mesh_paused" \
ADSHIELD_MESH_SVC_MODE_FILE="$TEST_CB_T8/mesh_svc_mode" ADSHIELD_MESH_SAVED_SVC_FILE="$TEST_CB_T8/mesh_saved_svc" \
DOANDUY_ADSHIELD_INTENT_LOCK="$TEST_CB_T8/lock/intent.lock" DOANDUY_UCI_CFG_DIR="$TEST_CB_T8/cfg" \
DOANDUY_UCI_LOCK_DIR="$TEST_CB_T8/lock" DOANDUY_DNSMASQ_LOCK="$TEST_CB_T8/lock/doanduy_dnsmasq.lock" \
DOANDUY_DNSMASQ_INIT="$TEST_CB_T8/bin/dnsmasq_init" TEST_LIVE_IPS="$TEST_CB_T8/live_ips" \
TEST_LIVE_IP6S="$TEST_CB_T8/live_ip6s" TEST_LAN_UP="$TEST_CB_T8/lan_up" \
TEST_NFT_STATE="$TEST_CB_T8/nft.state" TEST_NFT_LOG="$TEST_CB_T8/nft.log" \
TEST_CT_LOG="$TEST_CB_T8/ct.log" TEST_UCI_STATE="$TEST_CB_T8/uci8.state" \
PATH="$TEST_CB_T8/bin:$PATH" sh "$TEST_CB_AD" "$@"
AWCB
	chmod +x "$_t8/bin/ad_wrap_cb"
	ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 ADSHIELD_HP_MAX_TRIES=1 \
		ADSHIELD_BIN="$_t8/bin/ad_wrap_cb" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		TEST_CB_T8="$_t8" TEST_CB_AD="$ADSHIELD" PATH="$_t8/bin:$PATH" sh "$HP96"
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "0" ]
	printf 'doanduy_mesh.mesh.mesh_owned_lan=0\ndoanduy_mesh.mesh.pre_mesh_dhcp_saved=0\n' > "$_t8/cfg/doanduy_mesh"
	rm -f "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.retry"
	ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 ADSHIELD_HP_MAX_TRIES=1 \
		ADSHIELD_BIN="$_t8/bin/ad_wrap_cb" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		TEST_CB_T8="$_t8" TEST_CB_AD="$ADSHIELD" PATH="$_t8/bin:$PATH" sh "$HP96"
	[ ! -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "1" ]
	grep -Fq 'dnat ip to 192.168.1.1:53' "$_t8/nft.state"

	#    5g2. Gate R10 / P2.1: Missing transaction library fallback distinguishes corrupt/unreadable wireless package from absence!
	_ntx="$_t8/no_tx_bin"
	mkdir -p "$_ntx"
	cp "$ADSHIELD" "$_ntx/adshield"
	chmod +x "$_ntx/adshield"
	rm -f "$_t8/run/auto_mesh_epoch" "$_t8/run/adshield_lan_ready" "$_t8/cfg/wireless"
	: > "$_t8/nft.state"
	printf '0\n' > "$_t8/etc/status"
	printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	printf 'doanduy_mesh.mesh.enabled=0\ndoanduy_mesh.mesh.mode=standalone\n' > "$_t8/cfg/doanduy_mesh"
	_ntx_ad() {
		DOANDUY_UCI_TX_LIB=/nonexistent_tx_lib \
		ADSHIELD_HOSTS_DIR="$_t8/hosts" ADSHIELD_CONF_DIR="$_t8/dnsmasq.d" \
		ADSHIELD_STATUS_FILE="$_t8/etc/status" ADSHIELD_FAMILY_FILE="$_t8/etc/family" \
		ADSHIELD_CUSTOM_FILE="$_t8/etc/custom.conf" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_NFT_FILE="$_t8/run/adshield_nft.conf" ADSHIELD_DNAT_IP4_FILE="$_t8/run/adshield_dnat_ip4" \
		ADSHIELD_DNAT_IP6_FILE="$_t8/run/adshield_dnat_ip6" ADSHIELD_REDIRECT_PORT_FILE="$_t8/run/adshield_redirect_port" \
		ADSHIELD_PROC_CONNTRACK="$_t8/nf_conntrack" ADSHIELD_LOCK_FILE="$_t8/lock/adshield.lock" \
		ADSHIELD_NO_PREFETCH=1 ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
		DOANDUY_ADSHIELD_INTENT_LOCK="$_t8/lock/intent.lock" DOANDUY_UCI_CFG_DIR="$_t8/cfg" \
		DOANDUY_UCI_LOCK_DIR="$_t8/lock" DOANDUY_DNSMASQ_LOCK="$_t8/lock/doanduy_dnsmasq.lock" \
		DOANDUY_DNSMASQ_INIT="$_t8/bin/dnsmasq_init" TEST_LIVE_IPS="$_t8/live_ips" \
		TEST_LIVE_IP6S="$_t8/live_ip6s" TEST_LAN_UP="$_t8/lan_up" \
		TEST_NFT_STATE="$_t8/nft.state" TEST_NFT_LOG="$_t8/nft.log" \
		TEST_CT_LOG="$_t8/ct.log" TEST_UCI_STATE="$_t8/uci8.state" \
		PATH="$_t8/bin:$PATH" sh "$_ntx/adshield" "$@"
	}
	# Corrupt committed wireless file -> MUST defer (rc=75)
	printf 'CORRUPT_UCI\n' > "$_t8/cfg/wireless"
	_ntx_rc=0
	_ntx_ad restore_if_pending 192.168.1.1 none >/dev/null 2>&1 || _ntx_rc=$?
	[ "$_ntx_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ ! -s "$_t8/nft.state" ]
	# Dangling symlink wireless file -> MUST defer (rc=75)
	rm -f "$_t8/cfg/wireless"
	ln -sf /nonexistent_wireless_cfg "$_t8/cfg/wireless"
	_ntx_rc=0
	_ntx_ad restore_if_pending 192.168.1.1 none >/dev/null 2>&1 || _ntx_rc=$?
	[ "$_ntx_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ ! -s "$_t8/nft.state" ]
	# Confirmed absent wireless file -> barrier check passes (returns 0, not deferred as corrupt)!
	rm -f "$_t8/cfg/wireless"
	_ntx_chk_rc=0
	(
		DOANDUY_UCI_CFG_DIR="$_t8/cfg"
		MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc"
		MESH_WIRED_WAN_MARKER="$_t8/no_ww"
		MESH_UNMESH_FW_PENDING="$_t8/no_fwp"
		MESH_AP_ROAM_SNAP_FILE="$_t8/no_roam"
		MESH_PAUSED_APS_FILE="$_t8/no_paps"
		PATH="$_t8/bin:$PATH"
		TEST_UCI_STATE="$_t8/uci8.state"
		export DOANDUY_UCI_CFG_DIR MESH_SAVED_SVC_FILE MESH_WIRED_WAN_MARKER MESH_UNMESH_FW_PENDING MESH_AP_ROAM_SNAP_FILE MESH_PAUSED_APS_FILE PATH TEST_UCI_STATE
		eval "$(sed -n '/^_ad_mesh_check_no_committed_node_residuals() {$/,/^}$/p' "$_ntx/adshield")"
		eval "$(sed -n '/^_ad_mesh_check_committed_clear() {$/,/^}$/p' "$_ntx/adshield")"
		_ad_mesh_check_committed_clear 1
	) || _ntx_chk_rc=$?
	[ "$_ntx_chk_rc" -eq 0 ]

	#    5g3. Gate R11 / P2.1: Symlink resolving to a valid readable wireless config MUST still be rejected (rc=75)!
	printf 'wireless.radio0=wifi-device\n' > "$_t8/valid_wireless_real"
	ln -sf "$_t8/valid_wireless_real" "$_t8/cfg/wireless"
	: > "$_t8/nft.state"
	printf '0\n' > "$_t8/etc/status"
	printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	_ntx_rc=0
	_ntx_ad restore_if_pending 192.168.1.1 none >/dev/null 2>&1 || _ntx_rc=$?
	[ "$_ntx_rc" -eq 75 ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ ! -s "$_t8/nft.state" ]
	rm -f "$_t8/cfg/wireless" "$_t8/valid_wireless_real"
	#    5g2. Gate R6-2 (P1.2): PassWall cleanup failure rolls back DNS to 0, preserves marker, reports rollback_failed!
	printf 'adshield=1\nadshield_restore_gen=mesh:2:pw:1:1\n' > "$_t8/mesh_saved_svc.adshield_restore"
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	printf '2|192.168.1.1\n' > "$_t8/run/adshield_lan_ready"
	printf 'table inet adshield {\n\tchain dstnat {\n\t\t%s\n\t\tiifname "br-lan" meta nfproto ipv4 udp dport 53 dnat ip to 192.168.1.14:53\n\t\tiifname "br-lan" meta nfproto ipv4 tcp dport 53 dnat ip to 192.168.1.14:53\n\t}\n}\n' "$_HOOK" > "$_t8/nft.state"
	{ cat "$_t8/uci8.state"; printf 'passwall.@global[0].enabled=1\n'; } > "$_t8/uci8.pw"
	_pw_rc=0
	_pw_out=$(TEST_UCI_STATE="$_t8/uci8.pw" TEST_NFT_DEL_FAIL=1 _r273_ad restore_if_pending 192.168.1.1 2) || _pw_rc=$?
	[ "$_pw_rc" -ne 0 ]
	printf '%s' "$_pw_out" | grep -q '"rollback_failed":true'
	[ "$(cat "$_t8/etc/status")" = "0" ]
	[ -f "$_t8/mesh_saved_svc.adshield_restore" ]
	rm -f "$_t8/uci8.pw" "$_t8/mesh_saved_svc.adshield_restore"
	#    5h. Gate 6: Real concurrent `adshield off` vs snapshot capture under BOTH FD-5 lock orders
	if command -v flock >/dev/null 2>&1; then
		_cap_fn="$_t8/cap_intent.sh"
		sed -n '/^_with_adshield_intent_lock() {$/,/^}$/p' "$ADSHIELD" > "$_cap_fn"
		cat >> "$_cap_fn" << 'CAPEOF'
_cap_locked() {
	_ad_v=0
	if [ -f "${NODE_SVC_STATE_FILE}.adshield_restore" ]; then
		grep -qx 'adshield=1' "${NODE_SVC_STATE_FILE}.adshield_restore" 2>/dev/null && _ad_v=1 || _ad_v=0
	elif [ "$(cat "$ADSHIELD_STATUS_FILE" 2>/dev/null | tr -d ' \r\n')" = "1" ]; then
		_ad_v=1
	fi
	printf 'adshield=%s\n' "$_ad_v" > "${NODE_SVC_STATE_FILE}.tmp" && mv -f "${NODE_SVC_STATE_FILE}.tmp" "$NODE_SVC_STATE_FILE"
	rm -f "${NODE_SVC_STATE_FILE}.adshield_restore"
	[ "${CAP_HOLD:-0}" = "1" ] && { touch "$CAP_HELD"; sleep 0.4 2>/dev/null || sleep 1; }
	return 0
}
_with_adshield_intent_lock _cap_locked
CAPEOF
		# Order A: `off` holds FD 5 first, capture waits and reads post-off state -> adshield=0
		rm -f "$_t8/mesh_saved_svc" "$_t8/cap_held"
		printf '1\n' > "$_t8/etc/status"
		printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
		_r273_ad off | grep -q '"success":true' &
		_off_pid=$!
		sleep 0.1 2>/dev/null || true
		NODE_SVC_STATE_FILE="$_t8/mesh_saved_svc" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
			ADSHIELD_INTENT_LOCK="$_t8/lock/intent.lock" DOANDUY_ADSHIELD_INTENT_LOCK="$_t8/lock/intent.lock" \
			CAP_HELD="$_t8/cap_held" sh "$_cap_fn"
		wait "$_off_pid"
		grep -qx 'adshield=0' "$_t8/mesh_saved_svc"
		[ ! -f "$_t8/mesh_saved_svc.adshield_restore" ]
		[ "$(cat "$_t8/etc/status")" = "0" ]
		# Order B: capture holds FD 5 first (0.4s), `off` contends on FD 5 and updates saved_svc -> adshield=0
		rm -f "$_t8/mesh_saved_svc" "$_t8/cap_held"
		printf '1\n' > "$_t8/etc/status"
		printf 'adshield=1\n' > "$_t8/mesh_saved_svc.adshield_restore"
		CAP_HOLD=1 NODE_SVC_STATE_FILE="$_t8/mesh_saved_svc" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
			ADSHIELD_INTENT_LOCK="$_t8/lock/intent.lock" DOANDUY_ADSHIELD_INTENT_LOCK="$_t8/lock/intent.lock" \
			CAP_HELD="$_t8/cap_held" sh "$_cap_fn" &
		_cap_pid=$!
		_cw=0; while [ ! -f "$_t8/cap_held" ] && [ "$_cw" -lt 20 ]; do sleep 0.05 2>/dev/null || sleep 1; _cw=$((_cw + 1)); done
		_r273_ad off | grep -q '"success":true'
		wait "$_cap_pid"
		grep -qx 'adshield=0' "$_t8/mesh_saved_svc"
		[ ! -f "$_t8/mesh_saved_svc.adshield_restore" ]
		[ "$(cat "$_t8/etc/status")" = "0" ]
	fi
	rm -f "$_t8/mesh_saved_svc" "$_t8/mesh_saved_svc.adshield_restore"

	# 6. P1.3: upgrade_inhibit shared-lock compare-and-unlink (zero production eval, nonempty positional token)!
	{ _ng_rc=0; grep -q 'DOANDUY_TEST_INHIBIT_LOCKED_HOOK' "$PKG_HOOKS" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	printf '1\n' > "$_t8/etc/status"
	cat > "$_t8/bin/mock_ad_inh" << 'MINH'
#!/bin/sh
echo "inh:$*" >> "$TEST_INH_LOG"
exit 0
MINH
	chmod +x "$_t8/bin/mock_ad_inh"
	: > "$_t8/inh.log"
	sed -n '/^_dd_write_upgrade_inhibit_token() {$/,/^}$/p' "$PKG_HOOKS" > "$_t8/fn_inh.sh"
	printf '\n' >> "$_t8/fn_inh.sh"
	sed -n '/^_dd_schedule_upgrade_inhibit_release() {$/,/^}$/p' "$PKG_HOOKS" >> "$_t8/fn_inh.sh"
	_tok_a=$(DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" sh -c '. "$1"; _dd_write_upgrade_inhibit_token "postinst"' _ "$_t8/fn_inh.sh")
	[ -n "$_tok_a" ]
	_tok_b=$(DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" sh -c '. "$1"; _dd_write_upgrade_inhibit_token "postinst"' _ "$_t8/fn_inh.sh")
	[ -n "$_tok_b" ]
	[ "$_tok_a" != "$_tok_b" ]
	# Empty generation MUST fail and NEVER delete live token
	_emp_rc=0
	DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" DOANDUY_UPGRADE_INHIBIT_SEC=0 DOANDUY_UPGRADE_INHIBIT_SYNC=1 \
		DOANDUY_ADSHIELD_BIN="$_t8/bin/mock_ad_inh" DOANDUY_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
		sh -c '. "$1"; _dd_schedule_upgrade_inhibit_release ""' _ "$_t8/fn_inh.sh" || _emp_rc=$?
	[ "$_emp_rc" -ne 0 ]
	[ "$(cat "$_t8/run/upgrade_inhibit")" = "$_tok_b" ]
	# Stale tok_a (passed positionally as "$2") MUST NOT delete newer tok_b or reconcile
	DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" DOANDUY_UPGRADE_INHIBIT_SEC=0 DOANDUY_UPGRADE_INHIBIT_SYNC=1 \
		DOANDUY_ADSHIELD_BIN="$_t8/bin/mock_ad_inh" DOANDUY_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
		TEST_INH_LOG="$_t8/inh.log" sh -c '. "$1"; _dd_schedule_upgrade_inhibit_release "$2"' _ "$_t8/fn_inh.sh" "$_tok_a"
	[ "$(cat "$_t8/run/upgrade_inhibit")" = "$_tok_b" ]
	[ ! -s "$_t8/inh.log" ]
	# Matching tok_b removes token & reconciles cleanly
	DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" DOANDUY_UPGRADE_INHIBIT_SEC=0 DOANDUY_UPGRADE_INHIBIT_SYNC=1 \
		DOANDUY_ADSHIELD_BIN="$_t8/bin/mock_ad_inh" DOANDUY_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
		TEST_INH_LOG="$_t8/inh.log" sh -c '. "$1"; _dd_schedule_upgrade_inhibit_release "$2"' _ "$_t8/fn_inh.sh" "$_tok_b"
	[ ! -f "$_t8/run/upgrade_inhibit" ]
	grep -qx 'inh:refresh_firewall' "$_t8/inh.log"
	# Gate 5 (P1.4): prerm token MUST survive while APK_LOCK_FILE is exclusively held (delayed upgrade > timeout)
	: > "$_t8/inh.log"
	printf '\n' >> "$_t8/fn_inh.sh"
	sed -n '/^_dd_pkg_tx_active() {$/,/^}$/p' "$PKG_HOOKS" >> "$_t8/fn_inh.sh"
	_ptok=$(DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" sh -c '. "$1"; _dd_write_upgrade_inhibit_token "prerm"' _ "$_t8/fn_inh.sh")
	[ -n "$_ptok" ]
	touch "$_t8/lock/apk.lock"
	if command -v flock >/dev/null 2>&1; then
		_prerm_rel_rc=0
		(
			exec 3>"$_t8/lock/apk.lock"
			flock -x 3
			DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" DD_TX_GATE="$_t8/no_gate" \
				APK_LOCK_FILE="$_t8/lock/apk.lock" OPKG_LOCK_FILE="$_t8/lock/no_opkg.lock" \
				DOANDUY_IGNORE_HOST_PKG_PROCS=1 DOANDUY_UPGRADE_INHIBIT_SEC=0 \
				DOANDUY_PRERM_MAX_BUSY_POLLS=2 DOANDUY_UPGRADE_INHIBIT_SYNC=1 \
				DOANDUY_ADSHIELD_BIN="$_t8/bin/mock_ad_inh" DOANDUY_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
				TEST_INH_LOG="$_t8/inh.log" sh -c '. "$1"; _dd_schedule_upgrade_inhibit_release "$2"' _ "$_t8/fn_inh.sh" "$_ptok"
		) || _prerm_rel_rc=$?
		[ "$_prerm_rel_rc" -eq 75 ]
		[ "$(cat "$_t8/run/upgrade_inhibit")" = "$_ptok" ]
		[ ! -s "$_t8/inh.log" ]
		# Once apk.lock is released, prerm token clears & reconciles cleanly
		DD_RUN_DIR="$_t8/run" DD_LOCK_DIR="$_t8/lock" DD_TX_GATE="$_t8/no_gate" \
			APK_LOCK_FILE="$_t8/lock/apk.lock" OPKG_LOCK_FILE="$_t8/lock/no_opkg.lock" \
			DOANDUY_IGNORE_HOST_PKG_PROCS=1 DOANDUY_UPGRADE_INHIBIT_SEC=0 \
			DOANDUY_UPGRADE_INHIBIT_SYNC=1 \
			DOANDUY_ADSHIELD_BIN="$_t8/bin/mock_ad_inh" DOANDUY_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" \
			TEST_INH_LOG="$_t8/inh.log" sh -c '. "$1"; _dd_schedule_upgrade_inhibit_release "$2"' _ "$_t8/fn_inh.sh" "$_ptok"
		[ ! -f "$_t8/run/upgrade_inhibit" ]
		grep -qx 'inh:refresh_firewall' "$_t8/inh.log"
	else
		rm -f "$_t8/run/upgrade_inhibit"
	fi
	# 7. Hotplug 96-doanduy-adshield: real async producer/worker concurrency (no lost event, epoch mismatch -> reconcile, no FD 9 leak)
	cat > "$_t8/bin/mock_ad_hp" << 'MHP'
#!/bin/sh
echo "hp:$*" >> "$TEST_HP_LOG"
if [ -e "/proc/$$/fd/9" ]; then echo "FD9_LEAK" >> "$TEST_HP_LOG"; fi
if [ ! -f "$TEST_HP_ONCE" ]; then
	touch "$TEST_HP_ONCE"
	sleep 0.5 2>/dev/null || sleep 1
fi
exit 0
MHP
	chmod +x "$_t8/bin/mock_ad_hp"
	printf '1\n' > "$_t8/run/auto_mesh_epoch"
	: > "$_t8/hp.log"
	rm -f "$_t8/hp.once" "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.lock"
	ACTION=ifdown INTERFACE=lan \
		ADSHIELD_BIN="$_t8/bin/mock_ad_hp" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=1 \
		TEST_HP_LOG="$_t8/hp.log" TEST_HP_ONCE="$_t8/hp.once" \
		sh "$HP96"
	# Wait briefly until worker 1 has started and acquired FD 9, then bump epoch & publish event 2 concurrently
	_hw=0; while [ ! -f "$_t8/hp.once" ] && [ "$_hw" -lt 20 ]; do sleep 0.1 2>/dev/null || sleep 1; _hw=$((_hw + 1)); done
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	ACTION=ifup INTERFACE=lan \
		ADSHIELD_BIN="$_t8/bin/mock_ad_hp" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=1 \
		TEST_HP_LOG="$_t8/hp.log" TEST_HP_ONCE="$_t8/hp.once" \
		sh "$HP96"
	# Wait until worker finishes draining both events (lock becomes acquirable)
	_hw=0
	while [ "$_hw" -lt 30 ]; do
		if [ "$(awk '/^hp:/{c++} END{print c+0}' "$_t8/hp.log" 2>/dev/null)" -ge 2 ] && [ ! -f "$_t8/run/adshield_hp.pending" ]; then
			break
		fi
		sleep 0.1 2>/dev/null || sleep 1
		_hw=$((_hw + 1))
	done
	grep -q 'hp:refresh_firewall ifdown' "$_t8/hp.log"
	grep -q 'hp:refresh_firewall ifup' "$_t8/hp.log"
	{ _ng_rc=0; grep -q 'FD9_LEAK' "$_t8/hp.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }

	# 7b. P1.5: Initially paused router MUST dispatch cleanup via refresh_firewall (no foreground exit 0)
	: > "$_t8/hp.log"
	rm -f "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.retry" "$_t8/run/adshield_hp.lock"
	touch "$_t8/mesh_paused"
	ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 \
		ADSHIELD_BIN="$_t8/bin/mock_ad_hp" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=1 TEST_HP_LOG="$_t8/hp.log" TEST_HP_ONCE="$_t8/hp.once" sh "$HP96"
	grep -qx 'hp:refresh_firewall' "$_t8/hp.log"
	rm -f "$_t8/mesh_paused"

	# 7b2. P2.1: Non-empty adshield_ct_retry MUST bypass unflagged ifupdate healthy-status shortcut!
	: > "$_t8/hp.log"
	printf '1\n' > "$_t8/etc/status"
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	printf '4|192.168.1.14|53\n' > "$_t8/run/adshield_ct_retry"
	rm -f "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.retry" "$_t8/run/adshield_hp.lock"
	cat > "$_t8/bin/mock_ad_ct" << 'MHPC'
#!/bin/sh
if [ "$1" = "status" ]; then echo '{"active":1,"dns_hijack":1}'; exit 0; fi
echo "ct:$*" >> "$TEST_HP_LOG"
rm -f "$TEST_CT_RETRY_F"
exit 0
MHPC
	chmod +x "$_t8/bin/mock_ad_ct"
	ACTION=ifupdate INTERFACE=lan IFUPDATE_ADDRESSES=0 IFUPDATE_PREFIXES=0 IFUPDATE_DATA=0 ADSHIELD_HP_SYNC=1 \
		ADSHIELD_BIN="$_t8/bin/mock_ad_ct" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=1 TEST_HP_LOG="$_t8/hp.log" TEST_CT_RETRY_F="$_t8/run/adshield_ct_retry" \
		PATH="$_t8/bin:$PATH" sh "$HP96"
	grep -qx 'ct:refresh_firewall ifupdate' "$_t8/hp.log"
	[ ! -f "$_t8/run/adshield_ct_retry" ]
	# Control case (P2.3): With deterministic jsonfilter and EMPTY adshield_ct_retry, healthy unflagged ifupdate skips refresh_firewall!
	: > "$_t8/hp.log"
	rm -f "$_t8/run/adshield_ct_retry" "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.retry" "$_t8/run/adshield_hp.lock"
	ACTION=ifupdate INTERFACE=lan IFUPDATE_ADDRESSES=0 IFUPDATE_PREFIXES=0 IFUPDATE_DATA=0 ADSHIELD_HP_SYNC=1 \
		ADSHIELD_BIN="$_t8/bin/mock_ad_ct" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=1 TEST_HP_LOG="$_t8/hp.log" TEST_CT_RETRY_F="$_t8/run/adshield_ct_retry" \
		PATH="$_t8/bin:$PATH" sh "$HP96"
	{ _ng_rc=0; grep -q 'ct:refresh_firewall' "$_t8/hp.log" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }

	# 7c. P1.5: Genuine retry exhaustion writes RETRY_F (never PEND_F); fresh PEND_F ifdown supersedes RETRY_F!
	cat > "$_t8/bin/mock_ad_fail" << 'MHPF'
#!/bin/sh
echo "f:$*" >> "$TEST_HPF_LOG"
if [ "$2" = "ifup" ]; then exit 1; fi
exit 0
MHPF
	chmod +x "$_t8/bin/mock_ad_fail"
	: > "$_t8/hpf.log"
	printf '2\n' > "$_t8/run/auto_mesh_epoch"
	rm -f "$_t8/run/adshield_hp.pending" "$_t8/run/adshield_hp.retry" "$_t8/run/adshield_hp.lock"
	# First call genuinely exhausts 2 tries -> writes RETRY_F (with rgen=1), drains retry cleanly, then stops
	ACTION=ifup INTERFACE=lan ADSHIELD_HP_SYNC=1 \
		ADSHIELD_BIN="$_t8/bin/mock_ad_fail" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=2 ADSHIELD_HP_RETRY_SLEEP=0 \
		TEST_HPF_LOG="$_t8/hpf.log" sh "$HP96"
	[ "$(grep -c 'f:refresh_firewall ifup' "$_t8/hpf.log")" -eq 4 ]
	# Now simulate RETRY_F present alongside a newer foreground ifdown event -> PEND_F wins & clears RETRY_F
	: > "$_t8/hpf.log"
	printf 'ifup|2|0|0|0|1\n' > "$_t8/run/adshield_hp.retry"
	ACTION=ifdown INTERFACE=lan ADSHIELD_HP_SYNC=1 \
		ADSHIELD_BIN="$_t8/bin/mock_ad_fail" ADSHIELD_STATUS_FILE="$_t8/etc/status" \
		ADSHIELD_MESH_SAVED_SVC_FILE="$_t8/mesh_saved_svc" ADSHIELD_MESH_PAUSED_FILE="$_t8/mesh_paused" \
		ADSHIELD_MESH_SVC_MODE_FILE="$_t8/mesh_svc_mode" ADSHIELD_RUN_DIR="$_t8/run" \
		ADSHIELD_HP_MAX_TRIES=2 ADSHIELD_HP_RETRY_SLEEP=0 \
		TEST_HPF_LOG="$_t8/hpf.log" sh "$HP96"
	grep -qx 'f:refresh_firewall ifdown' "$_t8/hpf.log"
	[ ! -f "$_t8/run/adshield_hp.retry" ]
	# 8. Behavioral FD 4/9 non-inheritance test for adshield _reload_dns_unlocked prefetch spawn
	_pf_line=$(grep -F 'exec /usr/bin/clean_dns.sh prefetch' "$ADSHIELD")
	[ -n "$_pf_line" ]
	cat > "$_t8/bin/mock_prefetch.sh" << 'MPF'
#!/bin/sh
echo "started" > "$TEST_PF_STARTED"
sleep 2
MPF
	chmod +x "$_t8/bin/mock_prefetch.sh"
	if command -v flock >/dev/null 2>&1; then
		_spawn_cmd=$(printf '%s\n' "$_pf_line" | sed "s|/usr/bin/clean_dns.sh prefetch|$_t8/bin/mock_prefetch.sh|g")
		(
			exec 4>"$_t8/lock/test_fd4.lock" 9>"$_t8/lock/test_fd9.lock"
			flock -x 4; flock -x 9
			TEST_PF_STARTED="$_t8/pf.started" sh -c "$_spawn_cmd"
		)
		_pw=0; while [ ! -f "$_t8/pf.started" ] && [ "$_pw" -lt 15 ]; do sleep 0.1 2>/dev/null || sleep 1; _pw=$((_pw + 1)); done
		[ -f "$_t8/pf.started" ]
		# Both FD 4 and FD 9 locks MUST be immediately acquirable while background prefetch is still sleeping!
		flock -n "$_t8/lock/test_fd4.lock" true
		flock -n "$_t8/lock/test_fd9.lock" true
	fi

	# 9. Truthful NSS/ECM/HNAT telemetry: >0 global ECM flows NEVER claim wan_acceleration="verified"!
	_t9="$_t8/nss_truth"
	mkdir -p "$_t9/sys/module/ecm" "$_t9/sys/kernel/debug/ecm/ecm_db" "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv4" "$_t9/sys/class/net/wwan0/device" "$_t9/sys/class/net/wwan0/queues/rx-0" "$_t9/tmp"
	printf '0\n' > "$_t9/sys/kernel/debug/ecm/front_end_ipv4_stop"
	printf '0\n' > "$_t9/sys/kernel/debug/ecm/front_end_ipv6_stop"
	printf '17\n' > "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv4/accelerated_count"
	printf 'total 249\n' > "$_t9/sys/kernel/debug/ecm/ecm_db/connection_count_simple"
	printf 'wwan0\n' > "$_t9/tmp/opt_wan_dev"
	printf 'DRIVER=cdc_mbim\n' > "$_t9/sys/class/net/wwan0/device/uevent"
	printf '00000000\n' > "$_t9/sys/class/net/wwan0/queues/rx-0/rps_cpus"
	_sn_pos=$(DOANDUY_OPT_ROOT="$_t9" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_pos" | grep -q '"ecm_accelerated_ipv4":17'
	printf '%s' "$_sn_pos" | grep -q '"ecm_accelerated_ipv6":-1'
	printf '%s' "$_sn_pos" | grep -q '"ecm_connections":249'
	printf '%s' "$_sn_pos" | grep -q '"wan_acceleration":"unknown"'
	printf '%s' "$_sn_pos" | grep -q '"wan_rps_mask":""'

	printf '0\n' > "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv4/accelerated_count"
	_sn_part=$(DOANDUY_OPT_ROOT="$_t9" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_part" | grep -q '"wan_acceleration":"unknown"'

	printf '1\n' > "$_t9/sys/kernel/debug/ecm/front_end_ipv6_stop"
	_sn_zero=$(DOANDUY_OPT_ROOT="$_t9" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_zero" | grep -q '"wan_acceleration":"zero"'

	# 9b. IPv4 stopped + IPv6 active ECM MUST report active IPv6 flows (not paused!)
	mkdir -p "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv6"
	printf '1\n' > "$_t9/sys/kernel/debug/ecm/front_end_ipv4_stop"
	printf '0\n' > "$_t9/sys/kernel/debug/ecm/front_end_ipv6_stop"
	printf '9\n' > "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv6/accelerated_count"
	_sn_v6=$(DOANDUY_OPT_ROOT="$_t9" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_v6" | grep -q '"hw_accel_active":true'
	printf '%s' "$_sn_v6" | grep -q '"hw_accel_flows":9'
	printf '%s' "$_sn_v6" | grep -q '"wan_acceleration":"unknown"'

	# 9c. P2.1: IPv4 stopped + residual IPv4 counter=5 + IPv6=0 MUST report 5 flows & "unknown" (never "zero"!)
	printf '5\n' > "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv4/accelerated_count"
	printf '0\n' > "$_t9/sys/kernel/debug/ecm/ecm_nss_ipv6/accelerated_count"
	_sn_res=$(DOANDUY_OPT_ROOT="$_t9" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_res" | grep -q '"hw_accel_flows":5'
	printf '%s' "$_sn_res" | grep -q '"wan_acceleration":"unknown"'

	# 9d. P2.1/P2.2: Generic FLOW_SW=1 reads nf_conntrack [OFFLOAD] and IGNORES mtk_ppe/bind hardware counters!
	_t9g="$_t8/fw4_sw_known"
	mkdir -p "$_t9g/proc/net" "$_t9g/sys/kernel/debug/mtk_ppe"
	printf '0 BND 1.1.1.1\n1 BND 1.1.1.2\n2 BND 1.1.1.3\n' > "$_t9g/sys/kernel/debug/mtk_ppe/bind"
	printf 'ipv4 2 tcp 6 100 src=192.168.1.2 dst=1.1.1.1 sport=1234 dport=443 [OFFLOAD] use=2\n' > "$_t9g/proc/net/nf_conntrack"
	printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$_t9g/uci.state"
	_sn_sw=$(DOANDUY_OPT_ROOT="$_t9g" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$_t9g/uci.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_sw" | grep -q '"offload_mode":"fw4_sw"'
	printf '%s' "$_sn_sw" | grep -q '"hw_accel_flows_known":true'
	printf '%s' "$_sn_sw" | grep -q '"hw_accel_flows":1'
	# Without readable nf_conntrack, fw4_sw MUST report hw_accel_flows_known=false even if mtk_ppe/bind exists!
	rm -f "$_t9g/proc/net/nf_conntrack"
	_sn_sw_nk=$(DOANDUY_OPT_ROOT="$_t9g" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$_t9g/uci.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" status)
	printf '%s' "$_sn_sw_nk" | grep -q '"offload_mode":"fw4_sw"'
	printf '%s' "$_sn_sw_nk" | grep -q '"hw_accel_flows_known":false'

	if command -v node >/dev/null 2>&1; then
		node --check "$MODEM_JS"
		MODEM_JS="$MODEM_JS" node - << 'JS11EOF'
const fs = require('fs'), vm = require('vm'), assert = require('assert');
let src = fs.readFileSync(process.env.MODEM_JS, 'utf8');
src = src.replace(/^'require .*';$/gm, '').replace(/^return baseclass\.extend\(/m, 'module.exports.renderHwAccelCell = renderHwAccelCell;\nreturn baseclass.extend(');
const E = (tag, attrs, children) => ({ tag, attrs, children: [].concat(children || []) });
const txt = (n) => (typeof n === 'string' ? n : (n && n.children ? n.children.map(txt).join('') : ''));
String.prototype.format = function() {
  let i = 0; const args = arguments;
  return this.replace(/%[sd]/g, () => String(args[i++]));
};
const ctx = { E, _: (s) => s, rpc: { declare: () => () => {} }, baseclass: { extend: (o) => o }, module: { exports: {} } };
vm.runInNewContext('(function(){\nString.prototype.format = function(){ let i=0; const a=arguments; return this.replace(/%[sd]/g, () => String(a[i++])); };\n' + src + '\n})();', ctx);
const r1 = txt(ctx.module.exports.renderHwAccelCell({ nss_ecm: true, hw_accel_active: true, ecm_accelerated_ipv4: 0, ecm_accelerated_ipv6: -1, ecm_connections: 249, wan_driver: 'cdc_mbim', wan_rps_mask: '00000000' }));
assert.ok(r1.includes('IPv4 0 luồng (IPv6: không sẵn có)'), 'Must report partial v4/v6 availability, got: ' + r1);
assert.ok(!r1.includes('RPS 0x00000000'), 'Must hide zero RPS mask, got: ' + r1);
const r2 = txt(ctx.module.exports.renderHwAccelCell({ hw_accel_ppe_num: 2, hw_accel_flows_known: false, hw_accel_active: true }));
assert.ok(r2.includes('bộ đếm không sẵn có'), 'Must report unknown PPE count, got: ' + r2);
const r3 = txt(ctx.module.exports.renderHwAccelCell({ hw_accel_ppe_num: 0, hw_accel_flows_known: false, hw_accel_active: true, hw_accel_engine: 'MediaTek HNAT' }));
assert.ok(r3.includes('Bộ đếm phần cứng: không sẵn có') && !r3.includes('0 luồng phần cứng'), 'Must not render 0 flows when HNAT stats missing, got: ' + r3);
const r4 = txt(ctx.module.exports.renderHwAccelCell({ nss_ecm: false, ecm_loaded: true, hw_accel_active: true, ecm_accelerated_ipv4: 0, ecm_accelerated_ipv6: 9 }));
assert.ok(r4.includes('NSS tăng tốc: 9 luồng (IPv4: 0, IPv6: 9)'), 'Must render IPv6-only active ECM, got: ' + r4);
const r5 = txt(ctx.module.exports.renderHwAccelCell({ offload_mode: 'fw4_sw', hw_accel_active: true, hw_accel_engine: 'Software Flow Offload (fw4)', hw_accel_flows_known: true, hw_accel_flows: 1 }));
assert.ok(r5.includes('1 luồng offload phần mềm') && !r5.includes('luồng phần cứng'), 'Must label fw4_sw as software offload, got: ' + r5);
JS11EOF
	fi
)

# r274/v3.0.0-r7: Zero-bloat read-only device_opt.sh doctor (O(1) conntrack, lock probe, blockers, 0-Leak)
(
	set -eu
	_td=$(mktemp -d /tmp/dd_doc_test.XXXXXX)
	trap 'rm -rf "$_td"' EXIT
	mkdir -p "$_td/sys/kernel/debug/hnat" "$_td/proc/sys/net/netfilter" "$_td/var/lock" "$_td/etc/config" "$_td/tmp" "$_td/overlay"
	printf 'enabled\n' > "$_td/sys/kernel/debug/hnat/hook_toggle"
	printf 'PPE num=2\nPPE0: entry num=16384, BIND state num=16\n' > "$_td/sys/kernel/debug/hnat/hnat_stats"
	printf '120\n' > "$_td/proc/sys/net/netfilter/nf_conntrack_count"
	printf '65536\n' > "$_td/proc/sys/net/netfilter/nf_conntrack_max"
	printf 'overlay /overlay overlay rw,noatime 0 0\n' > "$_td/proc/mounts"
	printf 'IMEI=861234567890123\nMODE=5G NSA\n' > "$_td/tmp/duydoan5g_rf_status.cache"
	_d1=$(DOANDUY_OPT_ROOT="$_td" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" doctor)
	printf '%s' "$_d1" | grep -q '"fastpath_verdict":"FASTPATH_ACTIVE"'
	printf '%s' "$_d1" | grep -q '"hw_accel_flows":16'
	printf '%s' "$_d1" | grep -q '"conntrack_used":120'
	printf '%s' "$_d1" | grep -q '"locks_busy":"none"'
	printf '%s' "$_d1" | grep -q '"locks_unknown":"none"'
	printf '%s' "$_d1" | grep -q '"blocker_count":0'
	printf '%s' "$_d1" | grep -q '"wwan_rat":"5G NSA"'
	# Unreadable lock file (chmod 000) must report locks_unknown when non-root (never fail-open to none)
	if [ "$(id -u)" != "0" ] && command -v flock >/dev/null 2>&1; then
		: > "$_td/var/lock/doanduy_dnsmasq.lock"
		chmod 000 "$_td/var/lock/doanduy_dnsmasq.lock"
		_d_unr=$(DOANDUY_OPT_ROOT="$_td" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" doctor)
		chmod 644 "$_td/var/lock/doanduy_dnsmasq.lock"
		rm -f "$_td/var/lock/doanduy_dnsmasq.lock"
		printf '%s' "$_d_unr" | grep -q '"locks_unknown":"doanduy_dnsmasq.lock"'
	fi
	# Zero-leak: fake 15-digit IMEI must NEVER appear in doctor output
	{ _ng_rc=0; printf '%s' "$_d1" | grep -q '861234567890123' || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
	# Non-existent lock files must NOT be created by doctor probe
	[ ! -e "$_td/var/lock/doanduy_firewall.lock" ]

	# Blockers + live flock contention detection
	printf "config queue 'eth1'\n\toption enabled '1'\n" > "$_td/etc/config/sqm"
	printf 'overlay /overlay overlay ro,noatime 0 0\n' > "$_td/proc/mounts"
	: > "$_td/var/lock/doanduy_firewall.lock"
	if command -v flock >/dev/null 2>&1; then
		( exec 9>"$_td/var/lock/doanduy_firewall.lock"; flock -x 9; sleep 3 ) &
		_lpid=$!
		sleep 1
		_d2=$(DOANDUY_OPT_ROOT="$_td" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" doctor)
		wait "$_lpid" || true
		printf '%s' "$_d2" | grep -q 'stock_sqm_active'
		printf '%s' "$_d2" | grep -q 'overlay_readonly'
		printf '%s' "$_d2" | grep -q '"overlay_rw":false'
		printf '%s' "$_d2" | grep -q '"locks_busy":"doanduy_firewall.lock"'
	fi

	# r9: wwan_rat reads duydoan5g_signal_cache_json when duydoan5g_rf_status.cache lacks RAT
	printf "RF_MODEL='EM9190'\n" > "$_td/tmp/duydoan5g_rf_status.cache"
	printf '{"status":"ok","rat":"5G NSA","band":"B3 + n41"}\n' > "$_td/tmp/duydoan5g_signal_cache_json"
	_d3=$(DOANDUY_OPT_ROOT="$_td" DOANDUY_JSHN_SH="$TMP_T/jshn.sh" TEST_UCI_STATE="$TMP_T/uci_opt.state" PATH="$TMP_T/bin:$PATH" sh "$DEV_OPT" doctor)
	printf '%s' "$_d3" | grep -q '"wwan_rat":"5G NSA"'
)

echo "Scenario 05 AdShield & Optimizer checks passed (Unified dnsmasq lock, transactional rollback, Multi-WAN offload guard, failure propagation, strict domain regex, r217 ACL, cross-stack Wi-Fi recovery, 14-case hardware offload matrix & r270/r271/r273/r274 HNAT/NSS/AdShield/Doctor)."
