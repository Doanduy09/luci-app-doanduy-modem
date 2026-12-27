#!/bin/sh
# Regression tests for Track M2: luci.sms-status JSON escaping & read_pcie_sms.lua PDU segment cap / GSM-7 vs ASCII invariant routing
set -eu

SMS_RPCD="luci-app-doanduy-modem/root/usr/libexec/rpcd/luci.sms-status"
SMS_LUA="luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua"

# 1. Syntax validation
sh -n "$SMS_RPCD"
if command -v dash >/dev/null 2>&1; then dash -n "$SMS_RPCD"; fi
if command -v bash >/dev/null 2>&1; then bash -n "$SMS_RPCD"; fi
if command -v luac5.1 >/dev/null 2>&1; then luac5.1 -p "$SMS_LUA"; fi
if command -v lua >/dev/null 2>&1; then lua -e "assert(loadfile('$SMS_LUA'))" ; fi

TD=$(mktemp -d /tmp/dd_sms_m2.XXXXXX)
trap 'rm -rf "$TD"' EXIT

# 2. Verify SMS_SEND_ERR is escaped via json_esc on both uncertain (124) and failure branches
grep -q 'json_esc "\${SMS_SEND_ERR:-' "$SMS_RPCD"
grep -q 'json_esc "\$SMS_SEND_ERR"' "$SMS_RPCD"

# 3. Extract json_esc and json_esc_multiline from luci.sms-status and test across ALL awk implementations
awk '/^json_esc\(\)/,/^dedup_operator_name\(\)/ { if ($0 !~ /^dedup_operator_name\(\)/) print }' "$SMS_RPCD" > "$TD/json_funcs.sh"
sh -n "$TD/json_funcs.sh"

(
	. "$TD/json_funcs.sh"
	err_raw='CSCS="GSM" failed at C:\modem\port	line'
	err_json=$(printf '{"success":false,"message":"Gửi SMS thất bại (%s)"}\n' "$(json_esc "$err_raw")")
	if command -v python3 >/dev/null 2>&1; then
		printf '%s' "$err_json" | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert "CSCS=\"GSM\" failed at C:\\modem\\port" in d["message"], d["message"]'
	fi

	sample=$(printf 'path\\to\\file "quoted"\tcol2\r\nline2\\\\end "ok"')
	for awk_cmd in "/usr/bin/awk" "busybox awk" "gawk" "mawk"; do
		bin="${awk_cmd%% *}"
		real_bin=$(command -v "$bin" 2>/dev/null || true)
		[ -n "$real_bin" ] || continue
		rest="${awk_cmd#"$bin"}"
		mkdir -p "$TD/awk_wrap"
		cat << EOF > "$TD/awk_wrap/awk"
#!/bin/sh
exec "$real_bin"$rest "\$@"
EOF
		chmod 755 "$TD/awk_wrap/awk"
		esc=$(PATH="$TD/awk_wrap:$PATH" json_esc_multiline "$sample")
		[ "$esc" = 'path\\to\\file \"quoted\"\tcol2\nline2\\\\end \"ok\"' ]
		if command -v python3 >/dev/null 2>&1; then
			printf '{"msg":"%s"}\n' "$esc" | python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
exp = "path\\to\\file \"quoted\"\tcol2\nline2\\\\end \"ok\""
assert d["msg"] == exp, repr(d["msg"]) + " != " + repr(exp)
'
		fi
	done
)

# 4. Functional Lua unit tests on read_pcie_sms.lua functions (#chunks > 255 guard & GSM-7/ASCII non-invariant PDU routing)
if command -v lua >/dev/null 2>&1; then
	awk '
		/^local function utf8_to_utf16_units\(/,/^local function extract_at_error\(/ {
			if ($0 !~ /^local function extract_at_error\(/) print
		}
		/^local function is_gsm7_ascii_invariant\(/,/^local function send_at_sms\(/ {
			if ($0 !~ /^local function send_at_sms\(/) print
		}
	' "$SMS_LUA" > "$TD/sms_enc.lua"

	cat << 'EOF' >> "$TD/sms_enc.lua"
-- Invariant GSM-7 / ASCII intersection checks
assert(is_gsm7_ascii_invariant("DK 5G") == true, "DK 5G must stay invariant")
assert(is_gsm7_ascii_invariant("Hello, OTP: 123456!\r\nOK?") == true, "basic punctuation must stay invariant")
for _, ch in ipairs({ "@", "$", "_", "`", "[", "\\", "]", "^", "{", "|", "}", "~", "\t" }) do
	assert(is_gsm7_ascii_invariant("test " .. ch .. " msg") == false, "non-invariant char must route to PDU: " .. ch)
end
assert(is_gsm7_ascii_invariant("Xin chào 5G") == false, "UTF-8 must route to PDU")

-- Round-trip UCS-2 PDU encoding verification for special ASCII symbols
local special_msg = "admin_user@router.lan $100 [a\\b] {c|d}~^`"
local pdus, err = build_ucs2_pdus("+84901234567", special_msg, false)
assert(type(pdus) == "table" and #pdus == 1 and err == nil, "single UCS-2 PDU expected")
local expected_hex = units_to_hex(utf8_to_utf16_units(special_msg), 1, #special_msg)
assert(pdus[1]:sub(-#expected_hex) == expected_hex, "UCS-2 payload must preserve @, $, _, \\, [, ], {, |, }, ~, ^, `")

-- Segment ceiling: 255 segments must succeed (UDH total = FF), 256 segments must fail cleanly without %02X overflow
local msg_255 = string.rep("A", 67 * 255)
local p255, e255 = build_ucs2_pdus("0901234567", msg_255, false)
assert(type(p255) == "table" and #p255 == 255 and e255 == nil, "255 segments must succeed")
assert(p255[255]:find("050003%x%xFFFF") ~= nil, "segment 255 UDH must encode total=FF part=FF")

local msg_256 = string.rep("A", 67 * 255 + 1)
local p256, e256 = build_ucs2_pdus("0901234567", msg_256, false)
assert(p256 == nil and type(e256) == "string" and e256:find("255") ~= nil, "256 segments must return nil + error")
EOF
	lua "$TD/sms_enc.lua"
fi

# 5. r218 Regression #1: mm_lease_run + dd_timeout_run with active MM_LEASE_ID MUST NOT fail with rc=127!
(
	_dd_mc_lib="$(pwd)/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh"
	. "$_dd_mc_lib"
	awk '/^_mm_lease_set_leaf\(\)/,/^}$/' "$SMS_RPCD" > "$TD/mm_lease_fn.sh"
	awk '/^_mm_any_unstopped\(\)/,/^}$/' "$SMS_RPCD" >> "$TD/mm_lease_fn.sh"
	awk '/^mm_lease_run\(\)/,/^}$/' "$SMS_RPCD" >> "$TD/mm_lease_fn.sh"
	sh -n "$TD/mm_lease_fn.sh"
	. "$TD/mm_lease_fn.sh"

	MM_PAUSE_DIR="$TD/mm_pause"
	MM_LEASE_ID="lease_r218_1"
	mkdir -p "$MM_PAUSE_DIR" "$TD/mock_mm_bin"
	printf 'OWNER_PID=%s\n' "$$" > "$MM_PAUSE_DIR/meta_${MM_LEASE_ID}"
	# Isolate from host systemd ModemManager on Ubuntu GitHub Actions runners
	printf '#!/bin/sh\nexit 1\n' > "$TD/mock_mm_bin/pidof"
	printf '#!/bin/sh\nexit 0\n' > "$TD/mock_mm_bin/killall"
	chmod +x "$TD/mock_mm_bin/pidof" "$TD/mock_mm_bin/killall"

	# Active lease + setsid branch: fast command succeeds (rc=0, not 127) and timed-out command returns 124
	export PATH="$TD/mock_mm_bin:$PATH"
	lease_out=$(mm_lease_run dd_timeout_run 3 sh -c 'printf LEASE_SETSID_OK') || { echo "FAIL: setsid fast rc=$?" >&2; exit 1; }
	[ "$lease_out" = "LEASE_SETSID_OK" ] || { echo "FAIL: setsid out=$lease_out" >&2; exit 1; }
	rc_lt=0
	mm_lease_run dd_timeout_run 1 sleep 5 || rc_lt=$?
	[ "$rc_lt" -eq 124 ] || { echo "FAIL: setsid timeout rc_lt=$rc_lt" >&2; exit 1; }

	# Active lease + fallback non-setsid branch (setsid absent from PATH; link real /usr/bin|/bin paths, never bare busybox applet names!)
	mkdir -p "$TD/nosetsid_bin"
	cp -f "$TD/mock_mm_bin/pidof" "$TD/nosetsid_bin/pidof"
	cp -f "$TD/mock_mm_bin/killall" "$TD/nosetsid_bin/killall"
	for _b in sh awk usleep sleep timeout true mv cat rm printf tr head basename dirname readlink date; do
		for _d in /usr/bin /bin; do
			if [ -x "${_d}/${_b}" ]; then
				ln -sf "${_d}/${_b}" "$TD/nosetsid_bin/${_b}"
				break
			fi
		done
	done
	PATH="$TD/nosetsid_bin" /bin/sh -c '
		set -eu
		_dd_mc_lib="$1"; . "$_dd_mc_lib"
		. "$2"
		MM_PAUSE_DIR="$3"; MM_LEASE_ID="$4"
		! command -v setsid >/dev/null 2>&1
		out=$(mm_lease_run dd_timeout_run 3 /bin/sh -c "printf LEASE_NOSETSID_OK") || { echo "FAIL: nosetsid fast rc=$?" >&2; exit 1; }
		[ "$out" = "LEASE_NOSETSID_OK" ] || { echo "FAIL: nosetsid out=$out" >&2; exit 1; }
		rc2=0
		mm_lease_run dd_timeout_run 1 /bin/sleep 5 || rc2=$?
		[ "$rc2" -eq 124 ] || { echo "FAIL: nosetsid timeout rc2=$rc2" >&2; exit 1; }
	' _ "$_dd_mc_lib" "$TD/mm_lease_fn.sh" "$MM_PAUSE_DIR" "$MM_LEASE_ID"
)

# 6. r229: Verify CA JSON fields in getCellInfo, expanded supports_cell_lock (RM551/RW350/SIMCom/Gosuncn), and Fibocom/Quectel neighbor dBm conversion
grep -q '"ca_carriers":%s,"ca_total_bw_mhz":"%s","ca_summary":"%s"' "$SMS_RPCD"
grep -q 'rm551|rg50|rg52|rg530|rg650' "$SMS_RPCD"
grep -q 'simcom|sim82|sim83|1e0e|gosuncn|gm800|305a' "$SMS_RPCD"
grep -q 'rv - 156' "$SMS_RPCD"
grep -q 'rv - 140' "$SMS_RPCD"
grep -q 'rat ~ /\^(NR|NR5G)/' "$SMS_RPCD"

# 7. r230: Verify Dual-SIM/Quota, NetDiag, GNSS, SoftBusRebind, Per-Card NetConfig RPCs & NV-brick AT guardrails
grep -q '!BOOTHOLD' "$SMS_RPCD"
grep -q '+QNVW' "$SMS_RPCD"
for _m in getTrafficQuota saveSmartSimQuota resetTrafficQuota runNetDiag getGnssInfo setGnssState softBusRebind getCardNetConfig saveCardNetConfig; do
	grep -q "\"${_m}\"" "$SMS_RPCD"
	grep -q "${_m})" "$SMS_RPCD"
done

# r235 Table C: v2|v3 QMI ledger, DCS 0x40..0x5F, saveCardNetConfig guard
grep -q 'v2:b=\*|v3:b=\*' "$SMS_RPCD"
grep -q '0x40' luci-app-doanduy-modem/root/usr/bin/read_pcie_sms.lua
grep -q '_sms_uci_tx_commit network "\$_cn_ops" 0' "$SMS_RPCD"
grep -q 'ca_bw_complete' "$SMS_RPCD"

# r235 behavioral: getTrafficQuota / resetTrafficQuota align with watchdog _simN key
(
	_b2=$(mktemp -d)
	mkdir -p "$_b2/wd" "$_b2/ram" "$_b2/pst"
	echo "2" > "$_b2/wd/active_sim_duydoan_5g"
	printf '2026-12-27|1048576|1048576|2026-12|5242880|5242880\n' > "$_b2/ram/stats_duydoan_5g_sim2"
	cp -f "$_b2/ram/stats_duydoan_5g_sim2" "$_b2/pst/stats_duydoan_5g_sim2"
	_g2=$(WD_STATE_DIR="$_b2/wd" DD_TRAFFIC_RAM_DIR="$_b2/ram" DD_TRAFFIC_PERSIST_DIR="$_b2/pst" DD_TRAFFIC_DATE="2026-12-27" sh -c 'printf "%s" "{\"iface\":\"duydoan_5g\"}" | sh "$1" call getTrafficQuota' _ "$SMS_RPCD" 2>/dev/null || true)
	printf '%s' "$_g2" | grep -q '"day_mb":"2.0"' || { echo "r235 FAIL: getTrafficQuota did not read sim2 day_mb=2.0: $_g2" >&2; exit 1; }
	printf '%s' "$_g2" | grep -q '"mon_mb":"10.0"' || { echo "r235 FAIL: getTrafficQuota did not read sim2 mon_mb=10.0: $_g2" >&2; exit 1; }
	WD_STATE_DIR="$_b2/wd" DD_TRAFFIC_RAM_DIR="$_b2/ram" DD_TRAFFIC_PERSIST_DIR="$_b2/pst" DD_TRAFFIC_DATE="2026-12-27" sh -c 'printf "%s" "{\"iface\":\"duydoan_5g\",\"scope\":\"day\"}" | sh "$1" call resetTrafficQuota' _ "$SMS_RPCD" >/dev/null 2>&1 || true
	grep -q '^2026-12-27|0|0|2026-12|5242880|5242880$' "$_b2/ram/stats_duydoan_5g_sim2" || { echo "r235 FAIL: resetTrafficQuota day did not reset sim2 day while keeping month: $(cat "$_b2/ram/stats_duydoan_5g_sim2")" >&2; exit 1; }
	rm -rf "$_b2"
)

echo "PASS: 02-sim-sms Track M2 + r218 mm_lease_run + r229/r230 CA/cell-lock/neighbor/quota/diag/GNSS checks passed."
