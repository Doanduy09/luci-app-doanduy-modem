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
! grep -q 'forcesafesearch' "$TMP_T/dnsmasq.d/adblock.conf"

# 3b. add_block fails reload #1 -> rolls back BOTH custom.conf AND adblock.conf
rm -f "$TMP_T/dnsmasq.cnt"
if TEST_FAIL_ON_CALL=1 run_adshield add_block evil-new.example >/dev/null 2>&1; then
	echo "ERROR: adshield add_block should have failed on reload error" >&2
	exit 1
fi
! grep -q 'evil-new.example' "$TMP_T/etc/custom.conf"
grep -q '+oldblocked.example' "$TMP_T/etc/custom.conf"
grep -q 'old.example' "$TMP_T/dnsmasq.d/adblock.conf"

# 3c. add_allow fails reload #1 -> rolls back BOTH custom.conf AND adblock.conf
rm -f "$TMP_T/dnsmasq.cnt"
if TEST_FAIL_ON_CALL=1 run_adshield add_allow allow-new.example >/dev/null 2>&1; then
	echo "ERROR: adshield add_allow should have failed on reload error" >&2
	exit 1
fi
! grep -q 'allow-new.example' "$TMP_T/etc/custom.conf"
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

echo "Scenario 05 AdShield & Optimizer checks passed (Unified dnsmasq lock, transactional rollback, Multi-WAN offload guard, failure propagation)."
