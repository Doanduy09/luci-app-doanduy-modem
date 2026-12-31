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

echo "Scenario 05 AdShield & Optimizer checks passed (Unified dnsmasq lock, transactional rollback, Multi-WAN offload guard, failure propagation, strict domain regex, r217 ACL, cross-stack Wi-Fi recovery, 14-case hardware offload matrix & r270/r271 HNAT/NSS telemetry)."
