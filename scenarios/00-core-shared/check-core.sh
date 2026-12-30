#!/usr/bin/env sh
# Isolated syntax, LF & full-payload manifest coverage audit for 00-core-shared
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT"

MANIFEST="$SCRIPT_DIR/manifest.json"
[ -f "$MANIFEST" ] || { echo "[FAIL] Missing $MANIFEST" >&2; exit 1; }

LUA_CHECK=""
if command -v luac5.1 >/dev/null 2>&1; then
  LUA_CHECK="luac5.1"
elif command -v luac >/dev/null 2>&1; then
  LUA_CHECK="luac"
fi

DASH_CHECK=""
if command -v dash >/dev/null 2>&1; then
  DASH_CHECK="dash"
fi

ASH_CHECK=""
if command -v busybox >/dev/null 2>&1; then
  ASH_CHECK="busybox ash"
fi

python3 - "$MANIFEST" "$LUA_CHECK" "$DASH_CHECK" "$ASH_CHECK" << 'PYEOF'
import glob, json, os, subprocess, sys

manifest_path, lua_cmd, dash_cmd, ash_cmd = sys.argv[1:5]

raw_mf = open(manifest_path, "rb").read()
if b"\r" in raw_mf:
    print(f"[FAIL] CRLF detected in {manifest_path}", file=sys.stderr)
    sys.exit(1)
data = json.loads(raw_mf.decode("utf-8"))
files = data.get("files") or []
if len(files) != 25:
    print(f"[FAIL] Expected 25 files in 00-core-shared manifest, got {len(files)}", file=sys.stderr)
    sys.exit(1)

for item in files:
    p = item["repo"]
    mode = item.get("mode", "")
    if not os.path.isfile(p):
        print(f"[FAIL] Missing core file: {p}", file=sys.stderr)
        sys.exit(1)
    raw = open(p, "rb").read()
    if b"\r" in raw:
        print(f"[FAIL] CRLF detected in: {p}", file=sys.stderr)
        sys.exit(1)
    first_line = raw.splitlines()[0].decode("utf-8", errors="ignore") if raw else ""
    if p.endswith(".json"):
        json.loads(raw.decode("utf-8"))
    elif p.endswith(".lua") or "lua" in first_line:
        if lua_cmd:
            subprocess.run([lua_cmd, "-p", p], check=True)
    elif (
        p.endswith(".sh")
        or "/bin/sh" in first_line
        or "/etc/rc.common" in first_line
        or "/etc/hotplug.d/" in p
        or "/etc/rc.button/" in p
        or "/www/cgi-bin/" in p
    ):
        subprocess.run(["sh", "-n", p], check=True)
        if dash_cmd:
            subprocess.run([dash_cmd, "-n", p], check=True)
        if ash_cmd:
            subprocess.run(["busybox", "ash", "-n", p], check=True)
    if p.startswith("luci-app-doanduy-modem/root/usr/lib/doanduy_") and p.endswith(".sh"):
        expected_mode = "755" if p.endswith(("doanduy_pkg_hooks.sh", "doanduy_cgi_guard.sh")) else "644"
        if mode != expected_mode:
            print(f"[FAIL] Mode mismatch in manifest for {p}: got {mode}, expected {expected_mode}", file=sys.stderr)
            sys.exit(1)

# Guarantee 100% of root/ and htdocs/ files are tracked across scenarios/[0-9][0-9]-*/manifest.json
covered = set()
for mf in sorted(glob.glob("scenarios/[0-9][0-9]-*/manifest.json")):
    d = json.load(open(mf, "r", encoding="utf-8"))
    for ent in d.get("files") or []:
        covered.add(ent["repo"])

untracked = []
for base in ("luci-app-doanduy-modem/root", "luci-app-doanduy-modem/htdocs"):
    for root, _, fnames in os.walk(base):
        for fn in fnames:
            rel = os.path.join(root, fn).replace("\\", "/")
            if rel not in covered:
                untracked.append(rel)

if untracked:
    print("[FAIL] Untracked package payload files missing from scenario manifests:", sorted(untracked), file=sys.stderr)
    sys.exit(1)

print(f"[PASS] 00-core-shared check passed (21 core files + {len(covered)} total payload files 100% covered).")
PYEOF

# r217 Core Shared Unit Tests:
# - Makefile 16MB-NOR safety (no usbutils) & pure-sysfs unswitched 2cb7:0001 USB detection without lsusb
# - wwan_proto stash park & unpark (uci commit network BEFORE ifup)
# - Sysfs-aware AT port allowlist: Fibocom If04 AT allowed (prio 0) vs If02 DIAG/QCDM/ADB/cdc_mbim rejected
# - PCIe MHI 17cb subsystem_vendor (Quectel, Sierra, Telit, Foxconn, Fibocom, fallback Qualcomm)
# - ASR 2ecc/1286 4G + 5G generation map
# - dd_timeout_run timeout=124, FD-6/FD-9 caller preservation & zero BusyBox flock FD-9 child leak
# - mesh_udp_relay.lua RFC1918 LAN support (10.0.0.0/8, 172.16.0.0/12 excluding 172.31.250/252/253)
{ _ng_rc=0; grep -q 'usbutils' luci-app-doanduy-modem/Makefile || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-core.sh:109)" >&2; exit 1; }; }

TD_R217=$(mktemp -d /tmp/dd_core_r217.XXXXXX)
trap 'rm -rf "$TD_R217"' EXIT

(
	. luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
	. luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh

	# 1. Pure-sysfs unswitched Fibocom 2cb7:0001 detection with lsusb absent
	mkdir -p "$TD_R217/sys_unsw/bus/usb/devices/1-1" "$TD_R217/dev_unsw"
	printf '2cb7\n' > "$TD_R217/sys_unsw/bus/usb/devices/1-1/idVendor"
	printf '0001\n' > "$TD_R217/sys_unsw/bus/usb/devices/1-1/idProduct"
	WWAN_SYSFS="$TD_R217/sys_unsw" WWAN_DEV_ROOT="$TD_R217/dev_unsw" DOANDUY_NO_LSUSB=1 dd_lsusb_eval_slot
	[ "$DD_WWAN_VIDPID" = "2cb7:0001" ]
	[ "$DD_WWAN_PROTO" = "usbmode_switch" ]
	[ "$DD_WWAN_VENDOR" = "fibocom" ]

	# 2. Fibocom 2cb7:0105 MBIM: If02 DIAG (option driver, interface="Fibocom DIAG") MUST be rejected;
	#    If03 ADB (ff:42:01) MUST be rejected; If04 AT (option driver, interface="Fibocom AT") MUST be allowed & win prio 0!
	mkdir -p "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.0/net/wwan0" \
		"$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/ttyUSB0/tty/ttyUSB0" \
		"$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/ttyUSB1/tty/ttyUSB1" \
		"$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/ttyUSB2/tty/ttyUSB2" \
		"$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.5/ttyUSB3/tty/ttyUSB3" \
		"$TD_R217/sys_fibo/bus/usb/devices" "$TD_R217/sys_fibo/class/tty" "$TD_R217/sys_fibo/class/net" \
		"$TD_R217/sys_fibo/bus/usb/drivers/cdc_mbim" "$TD_R217/sys_fibo/bus/usb/drivers/option" \
		"$TD_R217/dev_fibo"
	printf '2cb7\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/idVendor"
	printf '0105\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/idProduct"
	ln -s ../../devices/usb1/1-2 "$TD_R217/sys_fibo/bus/usb/devices/1-2"
	ln -s ../../../../bus/usb/drivers/cdc_mbim "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.0/driver"
	ln -s ../../devices/usb1/1-2/1-2:1.0/net/wwan0 "$TD_R217/sys_fibo/class/net/wwan0"
	ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/driver"
	printf '02\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/bInterfaceNumber"
	printf 'ff\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/bInterfaceClass"
	printf 'Fibocom DIAG\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/interface"
	ln -s ../../devices/usb1/1-2/1-2:1.2/ttyUSB0/tty/ttyUSB0 "$TD_R217/sys_fibo/class/tty/ttyUSB0"
	ln -s ../../devices/usb1/1-2/1-2:1.2 "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/ttyUSB0/tty/ttyUSB0/device"

	ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/driver"
	printf '03\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/bInterfaceNumber"
	printf 'ff\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/bInterfaceClass"
	printf '42\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/bInterfaceSubClass"
	printf '01\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/bInterfaceProtocol"
	ln -s ../../devices/usb1/1-2/1-2:1.3/ttyUSB1/tty/ttyUSB1 "$TD_R217/sys_fibo/class/tty/ttyUSB1"
	ln -s ../../devices/usb1/1-2/1-2:1.3 "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/ttyUSB1/tty/ttyUSB1/device"

	ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/driver"
	printf '04\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/bInterfaceNumber"
	printf 'ff\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/bInterfaceClass"
	printf 'Fibocom AT Port\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/interface"
	ln -s ../../devices/usb1/1-2/1-2:1.4/ttyUSB2/tty/ttyUSB2 "$TD_R217/sys_fibo/class/tty/ttyUSB2"
	ln -s ../../devices/usb1/1-2/1-2:1.4 "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/ttyUSB2/tty/ttyUSB2/device"

	ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.5/driver"
	printf '05\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.5/bInterfaceNumber"
	printf 'ff\n' > "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.5/bInterfaceClass"
	ln -s ../../devices/usb1/1-2/1-2:1.5/ttyUSB3/tty/ttyUSB3 "$TD_R217/sys_fibo/class/tty/ttyUSB3"
	ln -s ../../devices/usb1/1-2/1-2:1.5 "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.5/ttyUSB3/tty/ttyUSB3/device"

	ln -s /dev/null "$TD_R217/dev_fibo/ttyUSB0"
	ln -s /dev/null "$TD_R217/dev_fibo/ttyUSB1"
	ln -s /dev/null "$TD_R217/dev_fibo/ttyUSB2"
	ln -s /dev/null "$TD_R217/dev_fibo/ttyUSB3"

	! WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2" "2cb7" "0105"
	# r218 Regression #2: depth-3 find path .../1-2:1.2/ttyUSB0/tty/ttyUSB0 (DIAG) & depth-2 .../tty/ttyACM0 MUST resolve _ifd & ifnum!
	[ "$(WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_ifnum "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/ttyUSB0/tty/ttyUSB0")" = "02" ]
	! WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.2/ttyUSB0/tty/ttyUSB0" "2cb7" "0105"
	[ "$(WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_ifnum "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/ttyUSB2/tty/ttyUSB2")" = "04" ]
	WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4/ttyUSB2/tty/ttyUSB2" "2cb7" "0105"
	mkdir -p "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/tty/ttyACM0"
	[ "$(WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_ifnum "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/tty/ttyACM0")" = "03" ]
	! WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/tty/ttyACM0" "2cb7" "0105"
	rm -rf "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3/tty"
	! WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.3" "2cb7" "0105"
	WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.4" "2cb7" "0105"
	WWAN_SYSFS="$TD_R217/sys_fibo" dd_port_allowed_for_usb "$TD_R217/sys_fibo/devices/usb1/1-2/1-2:1.5" "2cb7" "0105"
	WWAN_SYSFS="$TD_R217/sys_fibo" WWAN_DEV_ROOT="$TD_R217/dev_fibo" DOANDUY_NO_LSUSB=1 dd_lsusb_eval_slot
	[ "$DD_WWAN_AT" = "$TD_R217/dev_fibo/ttyUSB2" ]

	# r218 Regression #6: iInterface token-based negative reject filter + NO ifnum allowlist bypass
	mkdir -p "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0" "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2" "$TD_R217/sys_qct/bus/usb/drivers/option"
	printf '2c7c\n' > "$TD_R217/sys_qct/devices/usb1/1-9/idVendor"
	printf '0800\n' > "$TD_R217/sys_qct/devices/usb1/1-9/idProduct"
	ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0/driver"
	printf '00\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0/bInterfaceNumber"
	printf 'ff\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0/bInterfaceClass"
	ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/driver"
	printf '02\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/bInterfaceNumber"
	printf 'ff\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/bInterfaceClass"
	for _ok_lbl in "Qualcomm SDM845 AT" "CDC WDM" "Admin" "Dialog"; do
		printf '%s\n' "$_ok_lbl" > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/interface"
		WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2" "2c7c" "0800"
	done
	for _bad_lbl in "Qualcomm MDM9607 DM0" "Quectel DM" "FIBOCOM Log" "AP Log0" "QDSS Trace" "RNDIS Data"; do
		printf '%s\n' "$_bad_lbl" > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/interface"
		! WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2" "2c7c" "0800"
	done
	# Non-AT sub-interface If00 on 2c7c:0800 (allowed: 02 03) MUST NOT bypass ifnum check even when iInterface contains "Modem" or "AT"!
	for _byp_lbl in "Fibocom FM350-GL Modem" "Quectel RM520N Modem" "Quectel AT"; do
		printf '%s\n' "$_byp_lbl" > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0/interface"
		! WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0" "2c7c" "0800"
	done

	# r219 Regression: Quectel RM500U-CN/RG200U-CN (2c7c:0900) & RM500K-CN (2c7c:7001) [04 05] + Telit FN980/FN990 (1bc7:1050) [04 05 03]
	mkdir -p "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.3" "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.4" "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.5"
	for _ifx in 3 4 5; do
		ln -s ../../../../bus/usb/drivers/option "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.${_ifx}/driver"
		printf '0%s\n' "$_ifx" > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.${_ifx}/bInterfaceNumber"
		printf 'ff\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.${_ifx}/bInterfaceClass"
	done
	printf 'Unisoc DIAG\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/interface"
	printf 'Quectel AT\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.4/interface"
	! WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2" "2c7c" "0900"
	rm -f "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2/interface"
	! WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.2" "2c7c" "0900"
	WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.4" "2c7c" "0900"
	WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.5" "2c7c" "7001"

	printf 'Telit NMEA\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.3/interface"
	printf 'Telit AT\n' > "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.4/interface"
	! WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.0" "1bc7" "1050"
	! WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.3" "1bc7" "1050"
	WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.4" "1bc7" "1050"
	WWAN_SYSFS="$TD_R217/sys_qct" dd_port_allowed_for_usb "$TD_R217/sys_qct/devices/usb1/1-9/1-9:1.5" "1bc7" "1201"

	# 3. PCIe MHI 17cb:0308 subsystem_vendor mapping & ASR/5G metadata
	mkdir -p "$TD_R217/pci_dev"
	for pair in "0x1eac:quectel" "0x18d7:sierra" "0x1c5d:telit" "0x105b:foxconn" "0x2cb7:fibocom" "0x0000:qualcomm"; do
		sv="${pair%%:*}"; exp="${pair#*:}"
		printf '%s\n' "$sv" > "$TD_R217/pci_dev/subsystem_vendor"
		dd_wwan_vidpid_meta "17cb" "0308" "$TD_R217/pci_dev"
		[ "$_DD_META_VENDOR" = "$exp" ]
		[ "$_DD_META_GEN" = "5G" ]
	done
	rm -f "$TD_R217/pci_dev/subsystem_vendor"
	dd_wwan_vidpid_meta "17cb" "0308" "$TD_R217/pci_dev"
	[ "$_DD_META_VENDOR" = "qualcomm" ]
	dd_wwan_vidpid_meta "2ecc" "3010"
	[ "$_DD_META_VENDOR" = "asr" ] && [ "$_DD_META_GEN" = "4G" ]
	dd_is_hostless_dhcp_vidpid "2ecc" "3010"
	dd_is_hostless_dhcp_vidpid "1286" "4e3c"
	dd_wwan_vidpid_meta "2cb7" "0111"; [ "$_DD_META_GEN" = "5G" ]
	dd_wwan_vidpid_meta "2c7c" "0802"; [ "$_DD_META_GEN" = "5G" ]
	dd_wwan_vidpid_meta "1199" "90e3"; [ "$_DD_META_GEN" = "5G" ]
	dd_wwan_vidpid_meta "19d2" "1489"; [ "$_DD_META_GEN" = "5G" ]

	# 4. wwan_proto preserved across stash park & unpark with uci commit network BEFORE ifup
	mkdir -p "$TD_R217/uci_bin" "$TD_R217/etc_cfg"
	DD_STASH_CFG_DIR="$TD_R217/etc_cfg"
	DD_STASH_LOCK="$TD_R217/stash.lock"
	ST_DB="$TD_R217/uci.db"
	ST_ORDER="$TD_R217/order.log"
	cat > "$ST_DB" << 'EOF_UDB'
network.duydoan_5g=interface
network.duydoan_5g.proto='duydoan5g'
network.duydoan_5g.wwan_proto='mbim'
network.duydoan_5g.apn='m-wap'
network.duydoan_5g.pdptype='ipv4v6'
network.duydoan_5g.mtu='1420'
firewall.wan_z=zone
firewall.wan_z.name='wan'
EOF_UDB
	cp -f "$ST_DB" "$TD_R217/etc_cfg/network"
	cat > "$TD_R217/uci_bin/uci" << EOF_MOCK_UCI
#!/bin/sh
while [ "\$#" -gt 0 ]; do
	case "\$1" in
		-c) shift 2 ;;
		-q) shift ;;
		*) break ;;
	esac
done
cmd="\$1"; shift
case "\$cmd" in
	get) grep -F "\${1}=" "$ST_DB" 2>/dev/null | tail -n 1 | cut -d= -f2- | sed "s/^'//;s/'\$//" ;;
	show) grep "^\${1}\\." "$ST_DB" 2>/dev/null || true ;;
	set)
		k="\${1%%=*}"; v="\${1#*=}"; grep -vF "\${k}=" "$ST_DB" > "$ST_DB.t" 2>/dev/null || true
		case "\$k" in *.*.*) printf "%s='%s'\n" "\$k" "\$v" >> "$ST_DB.t" ;; *) printf "%s=%s\n" "\$k" "\$v" >> "$ST_DB.t" ;; esac
		mv "$ST_DB.t" "$ST_DB"
		;;
	add_list) k="\${1%%=*}"; v="\${1#*=}"; printf "%s='%s'\n" "\$k" "\$v" >> "$ST_DB" ;;
	del_list) : ;;
	delete) grep -v "^\${1}[.=]" "$ST_DB" > "$ST_DB.t" 2>/dev/null || true; mv "$ST_DB.t" "$ST_DB" ;;
	commit)
		echo "commit:\$1" >> "$ST_ORDER"
		grep "^\${1}\\." "$ST_DB" > "$TD_R217/etc_cfg/\${1}" 2>/dev/null || : > "$TD_R217/etc_cfg/\${1}"
		;;
esac
EOF_MOCK_UCI
	cat > "$TD_R217/uci_bin/ifup" << EOF_MOCK_IFUP
#!/bin/sh
echo "ifup:\$1:\$(grep -F "network.\${1}.wwan_proto=" "$ST_DB" | tail -n1 | cut -d= -f2-)" >> "$ST_ORDER"
EOF_MOCK_IFUP
	cat > "$TD_R217/uci_bin/ifdown" << 'EOF_MOCK_IFDN'
#!/bin/sh
exit 0
EOF_MOCK_IFDN
	chmod +x "$TD_R217/uci_bin/uci" "$TD_R217/uci_bin/ifup" "$TD_R217/uci_bin/ifdown"
	PATH="$TD_R217/uci_bin:$PATH" DOANDUY_STASH_NO_RELOAD=1 dd_dialer_park_iface "duydoan_5g" "no_sim"
	grep -q "doanduy_5g_stash.duydoan_5g.wwan_proto='mbim'" "$ST_DB"
	{ _ng_rc=0; grep -q "^network\.duydoan_5g\." "$ST_DB" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-core.sh:313)" >&2; exit 1; }; }
	: > "$ST_ORDER"
	PATH="$TD_R217/uci_bin:$PATH" DOANDUY_UBUS_BIN="$TD_R217/uci_bin/no_ubus" DOANDUY_IFUP_BIN="$TD_R217/uci_bin/ifup" dd_dialer_unpark_iface "duydoan_5g"
	grep -q "network.duydoan_5g.wwan_proto='mbim'" "$ST_DB"
	[ "$(awk 'NR==1{print}' "$ST_ORDER")" = "commit:network" ]
	grep -q "^ifup:duydoan_5g:'mbim'$" "$ST_ORDER"

	# 5. dd_timeout_run returns 124 on timeout, preserves caller FD 6, and leaks 0 flock FD 9 children
	if command -v flock >/dev/null 2>&1; then
		LK9="$TD_R217/fd9.lock"
		LK6="$TD_R217/fd6.lock"
		(
			exec 6>"$LK6"
			flock -s -n 6
			exec 9>"$LK9"
			flock -x -n 9
			rc_t=0
			dd_timeout_run 1 sh -c 'sleep 4' || rc_t=$?
			[ "$rc_t" -eq 124 ]
			# Caller FD 6 MUST still be open and locked!
			[ -e /proc/self/fd/6 ]
		)
		# Immediately after subshell exits, LK9 MUST NOT be held by any leaked sleeper child!
		( exec 9>"$LK9"; flock -x -n 9 )
	fi

	# r218 Regression #5: dd_timeout_run 1 sleep 5 MUST return exact 124 under GNU timeout, BusyBox timeout (143), and SIGKILL (137)
	rc_gnu=0
	( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; dd_timeout_run 1 sleep 5 ) || rc_gnu=$?
	[ "$rc_gnu" -eq 124 ]
	if command -v busybox >/dev/null 2>&1; then
		mkdir -p "$TD_R217/bb_tmo"
		cat > "$TD_R217/bb_tmo/timeout" << 'EOF_BB_TMO'
#!/bin/sh
exec busybox timeout "$@"
EOF_BB_TMO
		chmod +x "$TD_R217/bb_tmo/timeout"
		rc_bb=0
		( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; PATH="$TD_R217/bb_tmo:$PATH" dd_timeout_run 1 sleep 5 ) || rc_bb=$?
		[ "$rc_bb" -eq 124 ]
	fi
	rc_ign=0
	( { command exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; } 2>/dev/null || true; dd_timeout_run 1 sh -c 'trap "" TERM; sleep 5' ) || rc_ign=$?
	[ "$rc_ign" -eq 124 ]
	# Closed-stdin (0<&-, e.g. procd/RPCD/CI daemon) + open lock FD 9 forcing fallback subshell MUST NOT fail with EBADF!
	out_closed_in=$( exec 0<&- 9>"$TD_R217/closed_in.lk"; dd_timeout_run 3 sh -c 'printf CLOSED_STDIN_OK' )
	[ "$out_closed_in" = "CLOSED_STDIN_OK" ]
	rc_closed_tmo=0
	( exec 0<&- 9>"$TD_R217/closed_in.lk"; dd_timeout_run 1 sleep 5 ) || rc_closed_tmo=$?
	[ "$rc_closed_tmo" -eq 124 ]
)

# 6. mesh_udp_relay.lua RFC1918 is_local_client test
if command -v lua >/dev/null 2>&1; then
	awk '/^local up_gw =/,/^local fds =/' luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_udp_relay.lua | sed '/^local poll_in/d; /^local fds/d' > "$TD_R217/relay_fn.lua"
	cat >> "$TD_R217/relay_fn.lua" << 'EOF_RLUA'
assert(is_local_client("192.168.10.25") == true)
assert(is_local_client("10.42.1.8") == true)
assert(is_local_client("172.16.5.9") == true)
assert(is_local_client("172.31.100.4") == true)
assert(is_local_client("172.31.250.2") == false, "Donor 172.31.250.0/24 must be excluded")
assert(is_local_client("172.31.252.2") == false, "Internal BH 172.31.252.0/23 must be excluded")
assert(is_local_client("172.31.253.2") == false, "Internal BH 172.31.253.0/24 must be excluded")
assert(is_local_client("192.168.252.1") == false, "Rescue 192.168.252.0/24 must be excluded")
assert(is_local_client("8.8.8.8") == false)
EOF_RLUA
	lua "$TD_R217/relay_fn.lua"
fi

# r224 T01: Multi-modem card_uid + gen_tag uniqueness across identical VID:PID USB slots & devnum bump
(
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
	T01_DIR="$TD_R217/t01_sys"
	mkdir -p "$T01_DIR/devices/1-1" "$T01_DIR/devices/1-2" "$T01_DIR/bus/usb/devices"
	for _s_d in "1-1:10:wwan0" "1-2:11:wwan1"; do
		_s="${_s_d%%:*}"; _r="${_s_d#*:}"; _dv="${_r%%:*}"; _nd="${_r#*:}"
		mkdir -p "$T01_DIR/devices/$_s/${_s}:1.0/net/$_nd"
		printf '2c7c\n' > "$T01_DIR/devices/$_s/idVendor"
		printf '0801\n' > "$T01_DIR/devices/$_s/idProduct"
		printf 'SAME_FACTORY_SN\n' > "$T01_DIR/devices/$_s/serial"
		printf '1\n' > "$T01_DIR/devices/$_s/busnum"
		printf '%s\n' "$_dv" > "$T01_DIR/devices/$_s/devnum"
		printf '02\n' > "$T01_DIR/devices/$_s/${_s}:1.0/bInterfaceClass"
		printf '0e\n' > "$T01_DIR/devices/$_s/${_s}:1.0/bInterfaceSubClass"
		printf '00\n' > "$T01_DIR/devices/$_s/${_s}:1.0/bInterfaceProtocol"
		printf '00\n' > "$T01_DIR/devices/$_s/${_s}:1.0/bInterfaceNumber"
		ln -s "../../../devices/$_s" "$T01_DIR/bus/usb/devices/$_s"
	done
	WWAN_SYSFS="$T01_DIR"
	export WWAN_SYSFS
	cg1=$(dd_resolve_card_gen_sysfs "$T01_DIR/devices/1-1")
	cg2=$(dd_resolve_card_gen_sysfs "$T01_DIR/devices/1-2")
	u1="${cg1%%|*}"; g1="${cg1#*|}"
	u2="${cg2%%|*}"; g2="${cg2#*|}"
	[ "$u1" != "$u2" ] || { echo "T01 FAIL: identical serial across 2 slots must produce distinct card_uids: $u1 vs $u2" >&2; exit 1; }
	[ "$g1" != "$g2" ] || { echo "T01 FAIL: distinct devnums must produce distinct gen_tags" >&2; exit 1; }
	printf '12\n' > "$T01_DIR/devices/1-1/devnum"
	cg1b=$(dd_resolve_card_gen_sysfs "$T01_DIR/devices/1-1")
	[ "${cg1b#*|}" != "$g1" ] || { echo "T01 FAIL: gen_tag must change on USB re-enumeration (devnum bump)" >&2; exit 1; }
	mcnt=$(dd_count_detected_modems)
	[ "$mcnt" -eq 2 ] || { echo "T01 FAIL: expected 2 detected modems, got $mcnt" >&2; exit 1; }
)

# r224 T05: Pure-Lua 5.1 256-bit band_mask.lua + doanduy_modem_vendors.sh wrappers (zero 53-bit truncation)
(
	_lua_bin=$(command -v lua5.1 2>/dev/null || command -v lua 2>/dev/null || true)
	if [ -n "$_lua_bin" ]; then
		DD_BAND_MASK_LUA="$(pwd)/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/band_mask.lua"
		export DD_BAND_MASK_LUA
		"$_lua_bin" "$DD_BAND_MASK_LUA" --selftest
		. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh
		hx=$(dd_band_csv_to_hex "1,32,33,53,64,65,71,128" 1)
		csv=$(dd_band_hex_to_csv "$hx" 1)
		[ "$csv" = "1,32,33,53,64,65,71,128" ] || { echo "T05 FAIL: round-trip mismatch: $csv (hex=$hx)" >&2; exit 1; }
		dd_band_hex_equal "$hx" "0x${hx}"
		! dd_band_hex_equal "$hx" "$(dd_band_csv_to_hex '1,32,33,53,64,65,71' 1)"
	fi
)

# r224 T06: 9 secondary vendor RF parsers extract valid values and never fabricate missing fields
(
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh
	_chk_kv() {
		_v="$1"; _raw="$2"; _traw="$3"; _exp="$4"
		_out=$(dd_vendor_parse_rf_output "$_v" "$_raw" "$_traw")
		printf '%s\n' "$_out" | grep -qF "$_exp" || { echo "T06 FAIL ($_v): expected '$_exp' in:\n$_out" >&2; exit 1; }
	}
	_chk_kv huawei '^HCSQ: "NR",60,40,30' '^CHIPTEMP: 450,420' "V_RSRP='-96'"
	_chk_kv huawei '^HCSQ: "LTE",50,45,100,20' '' "V_RSRP='-95'"
	_chk_kv simcom '+CPSI: NR5G_SA,Online,452-04,0x1,123,45,NR5G_BAND78,633984,-850,-110,150' '+CPMUTEMP: 48' "V_NR_PRI='n78'"
	_chk_kv simcom '+CPSI: LTE,Online,452-04,0x1,123,45,EUTRAN-BAND3,1650,3,3,-110,-920,-650,120' '' "V_LTE_PRI='B3'"
	_chk_kv foxconn 'RAT: NR5G\nLTE band: B3\nNR band: n78\nRSRP: -88\nRSRQ: -10\nSINR: 18' 'Temp: 41C' "V_TEMP='41'"
	_chk_kv telit '#RFSTS: "45204",1650,-90,-11,B3' '#TEMPMON: 0,44' "V_LTE_PRI='B3'"
	_chk_kv meig '+SGCELLINFOEX: LTE,RSRP=-94,RSRQ=-9,SINR=12' '+TEMP: 39' "V_SINR='12'"
	_chk_kv thales '^SMONI: 4G,1650,3,10,10,NOCONN,452,04,100,200,123,-91,-10' '^SCTM: 0,1,43' "V_LTE_PRI='B3'"
	_chk_kv gosuncn '+ZCELLINFO: NR5G,RSRP=-89,RSRQ=-11,SINR=14' '+ZTEMP: 40' "V_RAT='5G NR'"
	_chk_kv neoway '+CESQ: 99,99,255,255,20,45,255,255,255' '' "V_RSRP='-95'"
	_chk_kv openluat '+CESQ: 99,99,255,255,255,255,255,255,255' '' "V_RSRP=''"
)

# r224 Codex Round-1 regressions: P1-1 duplicate-serial :slot= isolation & P2-5 exact cell-lock tuple readback
(
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh
	# P1-1: sn=SAME:slot=1-1 MUST NOT match sn=SAME:slot=1-2; trailing :<MODEL> allowed ONLY on identical slot!
	! dd_card_uid_matches "usb:2c7c:0801:sn=SAME:slot=1-1" "usb:2c7c:0801:sn=SAME" "usb:2c7c:0801:sn=SAME:slot=1-2" || { echo "P1-1 FAIL: slot=1-1 must NOT match slot=1-2" >&2; exit 1; }
	! dd_card_uid_matches "usb:2c7c:0801:sn=SAME:slot=1-1:RM520N-GL" "usb:2c7c:0801:sn=SAME" "usb:2c7c:0801:sn=SAME:slot=1-2" || { echo "P1-1 FAIL: slot=1-1:MODEL must NOT match slot=1-2" >&2; exit 1; }
	! dd_card_uid_matches "usb:2c7c:0801:sn=SAME:slot=1-1" "usb:2c7c:0801:sn=SAME" "" || { echo "P1-1 FAIL: slot-bearing expected must NOT match slot-less live uid" >&2; exit 1; }
	dd_card_uid_matches "usb:2c7c:0801:sn=SAME:slot=1-1" "usb:2c7c:0801:sn=SAME" "usb:2c7c:0801:sn=SAME:slot=1-1" || { echo "P1-1 FAIL: exact slot match" >&2; exit 1; }
	dd_card_uid_matches "usb:2c7c:0801:sn=SAME:slot=1-1:RM520N-GL" "usb:2c7c:0801:sn=SAME" "usb:2c7c:0801:sn=SAME:slot=1-1" || { echo "P1-1 FAIL: exact slot + model suffix match" >&2; exit 1; }
	dd_card_uid_matches "usb:2c7c:0801:sn=SAME:RM520N-GL" "usb:2c7c:0801:sn=SAME" "usb:2c7c:0801:sn=SAME:slot=1-1" || { echo "P1-1 FAIL: legacy slot-less + model suffix" >&2; exit 1; }
	# P2-5: LTE PCI=0 readback MUST pass; unlocked '0' and swapped tuple MUST fail!
	dd_cell_lock_verify_readback quectel qualcomm5g lte 0 1650 "" "" '+QNWLOCK: "common/4g",1,1650,0' || { echo "P2-5 FAIL: LTE PCI=0 valid readback rejected" >&2; exit 1; }
	! dd_cell_lock_verify_readback quectel qualcomm5g lte 0 1650 "" "" '+QNWLOCK: "common/4g",0' || { echo "P2-5 FAIL: unlocked 0 must fail" >&2; exit 1; }
	! dd_cell_lock_verify_readback quectel qualcomm5g lte 0 1650 "" "" '+QNWLOCK: "common/4g",1,0,1650' || { echo "P2-5 FAIL: swapped tuple must fail" >&2; exit 1; }
	dd_cell_lock_verify_readback quectel unisoc lte 0 1650 "" "" '+QNWLOCK: "common/lte",1,1650,0' || { echo "P2-5 FAIL: Unisoc LTE PCI=0" >&2; exit 1; }
	dd_cell_lock_verify_readback quectel qualcomm5g nr 0 633984 30 78 '+QNWLOCK: "common/5g",0,633984,30,78' || { echo "P2-5 FAIL: NR PCI=0" >&2; exit 1; }
	! dd_cell_lock_verify_readback quectel qualcomm5g nr 0 633984 30 78 '+QNWLOCK: "common/5g",0,633984,15,78' || { echo "P2-5 FAIL: NR wrong SCS must fail" >&2; exit 1; }
	dd_cell_lock_verify_readback fibocom mediatek lte 0 1650 "" "" '+GTCELLLOCK: 1,0,0,1650,0' || { echo "P2-5 FAIL: Fibocom LTE PCI=0" >&2; exit 1; }
)

# r225 T13: Board profiles, shared-rail protection, associated USB/PCIe dedup, GPIO traversal reject & restore obligation
# r225 T14: Catalog counts (91 unique QModem models, 90 USB + 41 PCIe, 18 port rules), option_driver=0 exclusions, lohi32
(
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_catalog.sh
	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_vendors.sh
	[ "$DD_CATALOG_QMODEM_MODEL_COUNT" -eq 91 ] || { echo "T14 FAIL: expected 91 unique QModem models" >&2; exit 1; }
	[ "$DD_CATALOG_USB_TRANSPORT_COUNT" -eq 90 ] || { echo "T14 FAIL: expected 90 USB transports" >&2; exit 1; }
	[ "$DD_CATALOG_PCIE_TRANSPORT_COUNT" -eq 41 ] || { echo "T14 FAIL: expected 41 PCIe transports" >&2; exit 1; }
	[ "$DD_CATALOG_USB_PORT_RULE_COUNT" -eq 18 ] || { echo "T14 FAIL: expected 18 USB port rules" >&2; exit 1; }
	# 4 disabled option_driver=0 VID:PIDs MUST NEVER be allowed for option1/new_id!
	for _bad_vp in 2c7c:0801 1782:4e00 305a:1404 1e0e:9011; do
		! dd_usb_option_newid_allowed "$_bad_vp" || { echo "T14 FAIL: $_bad_vp must NOT allow option1/new_id" >&2; exit 1; }
	done
	dd_usb_option_newid_allowed 3466:3301 || { echo "T14 FAIL: 3466:3301 must allow option1/new_id" >&2; exit 1; }
	# "0" sentinel stripped from catalog bands & SA/NSA kept distinct
	_a724=$(dd_catalog_model_caps air724ug)
	[ "$(printf '%s' "$_a724" | cut -d'|' -f4)" = "" ] || { echo "T14 FAIL: air724ug nr_sa must be empty (0 sentinel stripped)" >&2; exit 1; }
	[ "$(printf '%s' "$_a724" | cut -d'|' -f6)" = "5" ] || { echo "T14 FAIL: air724ug advisory suggest_pdp_cid=5" >&2; exit 1; }
	# OpenLuat --lohi32 regression vector: 1,3,34,41 -> 258,5
	[ "$(dd_band_csv_to_lohi32 "1,3,34,41")" = "258,5" ] || { echo "T14 FAIL: lohi32 1,3,34,41 != 258,5" >&2; exit 1; }
	[ "$(dd_band_lohi32_to_csv 258 5)" = "1,3,34,41" ] || { echo "T14 FAIL: from-lohi32 258 5 != 1,3,34,41" >&2; exit 1; }

	# T13: GPIO validation rejects .., ., /, and path traversal
	! dd_validate_gpio_token ".." || { echo "T13 FAIL: .. accepted" >&2; exit 1; }
	! dd_validate_gpio_token "." || { echo "T13 FAIL: . accepted" >&2; exit 1; }
	! dd_validate_gpio_token "foo/bar" || { echo "T13 FAIL: slash accepted" >&2; exit 1; }
	! dd_validate_gpio_token "../gpio" || { echo "T13 FAIL: traversal accepted" >&2; exit 1; }
	dd_validate_gpio_token "m2_reset_1" || { echo "T13 FAIL: valid m2_reset_1 rejected" >&2; exit 1; }

	_t13_d=$(mktemp -d /tmp/dd_t13.XXXXXX)
	mkdir -p "$_t13_d/sys/class/gpio/m2_reset_1" "$_t13_d/sys/class/gpio/5gpower" \
		"$_t13_d/sys/bus/usb/devices/2-1.2" "$_t13_d/sys/bus/usb/devices/2-1.4" \
		"$_t13_d/sys/bus/usb/devices/2-1" "$_t13_d/sys/bus/pci/devices/0000:01:00.0" \
		"$_t13_d/lock" "$_t13_d/run" "$_t13_d/obl"
	printf '1\n' > "$_t13_d/sys/class/gpio/m2_reset_1/value"
	printf '0\n' > "$_t13_d/sys/class/gpio/5gpower/value"
	# ws3009: sibling 2-1.4 is present sharing m2_reset_1 with 2-1.2 -> auto mode MUST REFUSE GPIO assertion!
	_ws_res=$(DD_SYSFS_ROOT="$_t13_d/sys" DD_LOCK_DIR="$_t13_d/lock" DD_RUN_DIR="$_t13_d/run" DD_POWER_OBLIGATION_DIR="$_t13_d/obl" DD_RESET_PULSE_SEC=0 dd_exec_slot_hard_power_cycle "huasifei,ws3009" "2-1.2" "auto" || true)
	case "$_ws_res" in shared_rail_occupied:2-1.4) ;; *) echo "T13 FAIL: ws3009 shared sibling must block GPIO: $_ws_res" >&2; exit 1 ;; esac
	[ "$(cat "$_t13_d/sys/class/gpio/m2_reset_1/value")" = "1" ] || { echo "T13 FAIL: m2_reset_1 value was mutated!" >&2; exit 1; }
	# m16k43: 2-1 & 0000:01:00.0 are associated paths of ONE physical modem -> MUST deduplicate & succeed!
	_m16_res=$(DD_SYSFS_ROOT="$_t13_d/sys" DD_LOCK_DIR="$_t13_d/lock" DD_RUN_DIR="$_t13_d/run" DD_POWER_OBLIGATION_DIR="$_t13_d/obl" DD_POWER_PULSE_SEC=0 dd_exec_slot_hard_power_cycle "misectel,m16k43" "2-1" "auto" || true)
	[ "$_m16_res" = "ok" ] || { echo "T13 FAIL: m16k43 associated USB+PCIe must deduplicate: $_m16_res" >&2; exit 1; }
	# Interrupted power_off obligation MUST auto-restore deassert value under rail lock (6-field format)
	printf 'misectel,m16k43|2-1|5gpower|%s/sys/class/gpio/5gpower/value|0|\n' "$_t13_d" > "$_t13_d/obl/5gpower.obl"
	printf '1\n' > "$_t13_d/sys/class/gpio/5gpower/value"
	# (8a) Concurrent rail lock held -> restoration MUST skip without touching GPIO or deleting .obl!
	( flock -x 7; sleep 2 ) 7>"$_t13_d/lock/duydoan5g_rail_5gpower.lock" &
	_t13_hpid=$!
	sleep 0.2 2>/dev/null || sleep 1
	DD_SYSFS_ROOT="$_t13_d/sys" DD_LOCK_DIR="$_t13_d/lock" DD_POWER_OBLIGATION_DIR="$_t13_d/obl" dd_restore_pending_power_obligations "misectel,m16k43" || true
	[ "$(cat "$_t13_d/sys/class/gpio/5gpower/value")" = "1" ] || { echo "T13 FAIL: restoration mutated GPIO while rail lock held!" >&2; exit 1; }
	[ -f "$_t13_d/obl/5gpower.obl" ] || { echo "T13 FAIL: restoration deleted .obl while rail lock held!" >&2; exit 1; }
	kill "$_t13_hpid" 2>/dev/null || true; wait "$_t13_hpid" 2>/dev/null || true
	# (8b) Failed deassertion (missing sysfs control) MUST retain .obl and return nonzero!
	mv "$_t13_d/sys/class/gpio/5gpower/value" "$_t13_d/sys/class/gpio/5gpower/value.hidden"
	if DD_SYSFS_ROOT="$_t13_d/sys" DD_LOCK_DIR="$_t13_d/lock" DD_POWER_OBLIGATION_DIR="$_t13_d/obl" dd_restore_pending_power_obligations "misectel,m16k43"; then
		echo "T13 FAIL: failed deassertion must return nonzero!" >&2; exit 1
	fi
	[ -f "$_t13_d/obl/5gpower.obl" ] || { echo "T13 FAIL: failed deassertion MUST retain .obl!" >&2; exit 1; }
	mv "$_t13_d/sys/class/gpio/5gpower/value.hidden" "$_t13_d/sys/class/gpio/5gpower/value"
	# (8c) Once unlocked and writable, restoration MUST deassert GPIO and clear .obl!
	DD_SYSFS_ROOT="$_t13_d/sys" DD_LOCK_DIR="$_t13_d/lock" DD_POWER_OBLIGATION_DIR="$_t13_d/obl" dd_restore_pending_power_obligations "misectel,m16k43"
	[ "$(cat "$_t13_d/sys/class/gpio/5gpower/value")" = "0" ] || { echo "T13 FAIL: interrupted obligation not restored" >&2; exit 1; }
	[ ! -e "$_t13_d/obl/5gpower.obl" ] || { echo "T13 FAIL: obligation file not cleared" >&2; exit 1; }
	rm -rf "$_t13_d"

	# r229: Flagship 5G modem band tables must be populated (LTE + 5G NR SA + NSA)
	for _m in fm350-gl fm190w-gl em9291 t99w175 t99w640 fn990a40 srm825n rm551e-gl-00; do
		_mc=$(dd_catalog_model_caps "$_m")
		[ -n "$(printf '%s' "$_mc" | cut -d'|' -f3)" ] || { echo "r229 FAIL: $_m missing LTE bands" >&2; exit 1; }
		[ -n "$(printf '%s' "$_mc" | cut -d'|' -f4)" ] || { echo "r229 FAIL: $_m missing 5G SA bands" >&2; exit 1; }
		[ -n "$(printf '%s' "$_mc" | cut -d'|' -f5)" ] || { echo "r229 FAIL: $_m missing 5G NSA bands" >&2; exit 1; }
	done

	# r229: Universal CA parser (Quectel, Fibocom, Sierra) + JSON & total MHz bandwidth
	_qca_in='+QCAINFO: "PCC",1700,100,"LTE BAND 3",1,220,-90,-10,-62,15
+QCAINFO: "SCC",3000,100,"LTE BAND 7",2,230,-94,-11,-66,12
+QCAINFO: "SCC",100,100,"LTE BAND 1",1,231,-98,-12,-70,8
+QCAINFO: "SCC",629000,12,"NR5G BAND 78",2,222,-88,-10,20'
	_qca_res=$(dd_parse_ca_carriers quectel "$_qca_in" | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_qca_res" | sed -n '2p')" = "140" ] || { echo "r229 FAIL: Quectel CA total BW != 140: $_qca_res" >&2; exit 1; }
	printf '%s\n' "$_qca_res" | sed -n '1p' | grep -q '"band":"n78","bw_mhz":"100"' || { echo "r229 FAIL: Quectel n78 100MHz missing" >&2; exit 1; }
	! printf '%s\n' "$_qca_res" | sed -n '1p' | grep -q '"band":"B1"' || { echo "r229 FAIL: inactive Quectel LTE SCC B1 must be excluded" >&2; exit 1; }

	_fca_in='+GTCAINFO:
1.LTE
PCC: 103,220,1700,100
SCC 1: 2,0,107,230,3000,100
SCC2: 1,0,101,231,100,100'
	_fca_res=$(dd_parse_ca_carriers fibocom "$_fca_in" | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_fca_res" | sed -n '2p')" = "40" ] || { echo "r229 FAIL: Fibocom CA total BW != 40: $_fca_res" >&2; exit 1; }
	printf '%s\n' "$_fca_res" | sed -n '1p' | grep -q '"band":"B3","bw_mhz":"20","arfcn":"1700","pci":"220"' || { echo "r229 FAIL: Fibocom PCC PCI/ARFCN order wrong: $_fca_res" >&2; exit 1; }

	_sca_in='System mode: ENDC            PS state: Attached
LTE band: B7                  LTE bw: 20 MHz
LTE SCC1 state:ACTIVE         LTE SCC1 band: B3
SCC1 NR5G band: n78           SCC1 NR5G bw: 50 MHz'
	_sca_res=$(dd_parse_ca_carriers sierra "$_sca_in" | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_sca_res" | sed -n '2p')" = "70" ] || { echo "r229 FAIL: Sierra CA total BW != 70: $_sca_res" >&2; exit 1; }

	# r229: Huawei multi-carrier SCC + Foxconn labeled thermal parsing
	_hw_out=$(dd_vendor_parse_rf_output huawei '^HFREQINFO: 0,6,3,1700,21450,20000,1950,17500,20000
^HFREQINFO: 0,6,7,3000,26550,20000,21000,25350,20000' '')
	printf '%s\n' "$_hw_out" | grep -q "V_LTE_PRI='B3'" || { echo "r229 FAIL: Huawei V_LTE_PRI != B3" >&2; exit 1; }
	printf '%s\n' "$_hw_out" | grep -q "V_LTE_SEC='B7'" || { echo "r229 FAIL: Huawei V_LTE_SEC != B7" >&2; exit 1; }
	printf '%s\n' "$_hw_out" | grep -q "V_NR_PRI=''" || { echo "r229 FAIL: Huawei LTE B7 falsely parsed as NR: $_hw_out" >&2; exit 1; }
	_fx_out=$(dd_vendor_parse_rf_output foxconn '' 'TEMP: 54000')
	printf '%s\n' "$_fx_out" | grep -q "V_TEMP='54'" || { echo "r229 FAIL: Foxconn temp != 54: $_fx_out" >&2; exit 1; }

	# r230: 5-vendor CA parsers (Huawei, Foxconn, SIMCom, Telit, MeiG) + GNSS parser + Traffic Quota + Soft Bus Rebind
	_hw_ca=$(dd_parse_ca_carriers huawei '^HFREQINFO: 0,6,3,1700,21450,20000,1950,17500,20000
^HFREQINFO: 0,7,78,633984,3509760,100000,633984,3509760,100000' | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_hw_ca" | sed -n '2p')" = "120" ] || { echo "r230 FAIL: Huawei CA BW != 120: $_hw_ca" >&2; exit 1; }

	_fx_ca=$(dd_parse_ca_carriers foxconn 'RAT: ENDC
LTE band: B3  LTE bw: 20 MHz
NR5G band: n78  NR5G bw: 100 MHz' | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_fx_ca" | sed -n '2p')" = "120" ] || { echo "r230 FAIL: Foxconn CA BW != 120: $_fx_ca" >&2; exit 1; }

	_tl_ca=$(dd_parse_ca_carriers telit '#CAINFOEXT: PCC,B3,20MHz
#CAINFOEXT: SCC1,n78,80MHz' | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_tl_ca" | sed -n '2p')" = "100" ] || { echo "r230 FAIL: Telit CA BW != 100: $_tl_ca" >&2; exit 1; }

	_mg_ca=$(dd_parse_ca_carriers meig '+SGCELLINFOEX: PCC,LTE_BAND1,20MHz
+SGCELLINFOEX: SCC1,NR5G_BAND41,100MHz' | dd_ca_carriers_to_json)
	[ "$(printf '%s\n' "$_mg_ca" | sed -n '2p')" = "120" ] || { echo "r230 FAIL: MeiG CA BW != 120: $_mg_ca" >&2; exit 1; }

	_sc_rf=$(dd_vendor_parse_rf_output simcom '+CPSI: LTE,Online,452-04,0x1234,123456,220,EUTRAN-BAND3,1700,5,5,-100,-880,-620,150
+CPSI: NR5G_NSA,Online,452-04,0x1234,629000,222,NR5G_BAND78,-850,-100,180' '')
	printf '%s\n' "$_sc_rf" | grep -q "V_RAT='5G NSA'" || { echo "r230 FAIL: SIMCom NSA RAT wrong: $_sc_rf" >&2; exit 1; }
	printf '%s\n' "$_sc_rf" | grep -q "V_LTE_PRI='B3'" || { echo "r230 FAIL: SIMCom LTE band missing" >&2; exit 1; }
	printf '%s\n' "$_sc_rf" | grep -q "V_NR_PRI='n78'" || { echo "r230 FAIL: SIMCom NR band missing" >&2; exit 1; }

	_g1=$(dd_parse_gnss_loc quectel '+QGPSLOC: 051230.0,21.028511,105.804817,1.2,12.5,3,0.0,0.5,0.2,271226,09')
	case "$_g1" in 1\|21.028511\|105.804817\|*) ;; *) echo "r230 FAIL: Quectel GNSS parse failed: $_g1" >&2; exit 1 ;; esac
	_g0=$(dd_parse_gnss_loc quectel '+CME ERROR: 516')
	[ "$_g0" = "0||||||" ] || { echo "r230 FAIL: GNSS no-fix must return 0||||||, got $_g0" >&2; exit 1; }

	. ./luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
	_t30=$(mktemp -d /tmp/dd_r230.XXXXXX)
	mkdir -p "$_t30/sys/class/net/wwan0/statistics" "$_t30/ram" "$_t30/pst" "$_t30/cfg" \
		"$_t30/sys/bus/usb/drivers/usb" "$_t30/sys/bus/usb/devices/2-1.2" "$_t30/sys/bus/usb/devices/2-1" \
		"$_t30/sys/bus/pci/devices/0000:01:00.0" "$_t30/sys/bus/pci/drivers/mhi-pci-generic"
	printf '1048576\n' > "$_t30/sys/class/net/wwan0/statistics/rx_bytes"
	printf '0\n' > "$_t30/sys/class/net/wwan0/statistics/tx_bytes"
	DD_SYSFS_ROOT="$_t30/sys" DD_TRAFFIC_RAM_DIR="$_t30/ram" DD_TRAFFIC_PERSIST_DIR="$_t30/pst" DD_TRAFFIC_DATE="2026-12-27" dd_traffic_sample duydoan_5g wwan0 1
	printf '3145728\n' > "$_t30/sys/class/net/wwan0/statistics/rx_bytes"
	printf '1048576\n' > "$_t30/sys/class/net/wwan0/statistics/tx_bytes"
	DD_SYSFS_ROOT="$_t30/sys" DD_TRAFFIC_RAM_DIR="$_t30/ram" DD_TRAFFIC_PERSIST_DIR="$_t30/pst" DD_TRAFFIC_DATE="2026-12-27" dd_traffic_sample duydoan_5g wwan0 1
	_tkv=$(DD_TRAFFIC_RAM_DIR="$_t30/ram" DD_TRAFFIC_PERSIST_DIR="$_t30/pst" DD_TRAFFIC_DATE="2026-12-27" dd_traffic_read_kv duydoan_5g)
	printf '%s\n' "$_tkv" | grep -q 'DAY_MB=3.0' || { echo "r230 FAIL: traffic delta != 3.0 MB: $_tkv" >&2; exit 1; }

	AUTO_SIM_FAILOVER=1 PRIMARY_SIM=2 FAILOVER_MIN=5 FAILBACK_MIN=45 SWITCH_ON_QUOTA=1 DAILY_LIMIT_MB=2048 MONTHLY_LIMIT_MB=51200 ALERT_PCT=85 TG_ALERT=1 \
		DD_SMART_SIM_CFG_DIR="$_t30/cfg" dd_smart_sim_save_conf duydoan_5g
	DD_SMART_SIM_CFG_DIR="$_t30/cfg" dd_smart_sim_load_conf duydoan_5g
	[ "$AUTO_SIM_FAILOVER:$PRIMARY_SIM:$FAILOVER_MIN:$DAILY_LIMIT_MB:$SWITCH_ON_QUOTA" = "1:2:5:2048:1" ] || { echo "r230 FAIL: smart SIM config round-trip mismatch" >&2; exit 1; }

	# Soft bus rebind safety: USB hub MUST be refused; single USB modem & PCIe slot MUST succeed!
	printf '2c7c\n' > "$_t30/sys/bus/usb/devices/2-1/idVendor"
	printf '0000\n' > "$_t30/sys/bus/usb/devices/2-1/idProduct"
	printf '09\n' > "$_t30/sys/bus/usb/devices/2-1/bDeviceClass"
	printf '2c7c\n' > "$_t30/sys/bus/usb/devices/2-1.2/idVendor"
	printf '0801\n' > "$_t30/sys/bus/usb/devices/2-1.2/idProduct"
	printf 'ef\n' > "$_t30/sys/bus/usb/devices/2-1.2/bDeviceClass"
	: > "$_t30/sys/bus/usb/drivers/usb/unbind"
	: > "$_t30/sys/bus/usb/drivers/usb/bind"
	! DD_SYSFS_ROOT="$_t30/sys" DD_REBIND_SLEEP_SEC=0 dd_soft_bus_rebind "$_t30/sys/bus/usb/devices/2-1" >/dev/null || { echo "r230 FAIL: USB hub must be refused!" >&2; exit 1; }
	[ "$(DD_SYSFS_ROOT="$_t30/sys" DD_REBIND_SLEEP_SEC=0 dd_soft_bus_rebind "$_t30/sys/bus/usb/devices/2-1.2")" = "ok:usb:2-1.2" ] || { echo "r230 FAIL: USB soft rebind failed" >&2; exit 1; }
	printf '0x17cb\n' > "$_t30/sys/bus/pci/devices/0000:01:00.0/vendor"
	printf '0x0308\n' > "$_t30/sys/bus/pci/devices/0000:01:00.0/device"
	ln -s "$_t30/sys/bus/pci/drivers/mhi-pci-generic" "$_t30/sys/bus/pci/devices/0000:01:00.0/driver"
	: > "$_t30/sys/bus/pci/drivers/mhi-pci-generic/unbind"
	: > "$_t30/sys/bus/pci/drivers/mhi-pci-generic/bind"
	[ "$(DD_SYSFS_ROOT="$_t30/sys" DD_REBIND_SLEEP_SEC=0 dd_soft_bus_rebind "$_t30/sys/bus/pci/devices/0000:01:00.0")" = "ok:pci:0000:01:00.0" ] || { echo "r230 FAIL: PCIe soft rebind failed" >&2; exit 1; }
	rm -rf "$_t30"
)

# r235 Table C: pre-NTP backward correction, cold-boot day reset preserving month, dialer stash fields
(
	_t35=$(mktemp -d)
	mkdir -p "$_t35/ram" "$_t35/pst" "$_t35/sys/class/net/wwan0/statistics"
	echo 1000 > "$_t35/sys/class/net/wwan0/statistics/rx_bytes"
	echo 500 > "$_t35/sys/class/net/wwan0/statistics/tx_bytes"
	. luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh
	printf '2028-05-01|1048576|0|2028-05|5242880|1048576\n' > "$_t35/pst/stats_card1"
	DD_TRAFFIC_RAM_DIR="$_t35/ram" DD_TRAFFIC_PERSIST_DIR="$_t35/pst" DD_SYSFS_ROOT="$_t35/sys" DD_TRAFFIC_DATE="2026-12-27" DD_TRAFFIC_NTP_SYNCED=1 dd_traffic_sample card1 wwan0
	grep -q '^2026-12-27|' "$_t35/ram/stats_card1" || { echo "r235 FAIL: NTP backward rollover failed" >&2; exit 1; }
	# Cold-boot reset day preserves monthly bytes from persistent dir
	rm -f "$_t35/ram/stats_card1"
	printf '2026-12-27|1000|2000|2026-12|9999999|8888888\n' > "$_t35/pst/stats_card1"
	DD_TRAFFIC_RAM_DIR="$_t35/ram" DD_TRAFFIC_PERSIST_DIR="$_t35/pst" DD_TRAFFIC_DATE="2026-12-27" dd_traffic_reset card1 day
	grep -q '^2026-12-27|0|0|2026-12|9999999|8888888$' "$_t35/ram/stats_card1" || { echo "r235 FAIL: cold-boot day reset lost month bytes" >&2; exit 1; }
	grep -q 'qmap_mux' luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh
	grep -q 'passthrough_mode' luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh
	rm -rf "$_t35"
)

# r267: Isolated DOANDUY_LUCI_THEME_TEMPLATES sync/unsync round-trip & cache root isolation
_t67=$(mktemp -d "${TMPDIR:-/tmp}/dd_core_r267.XXXXXX")
mkdir -p "$_t67/cache/luci-modulecache"
printf 'stale\n' > "$_t67/cache/luci-indexcache.1"
printf 'mod\n' > "$_t67/cache/luci-modulecache/x.uc"
printf '<!DOCTYPE html><html><head><title>t</title>\n</head><body></body></html>\n' > "$_t67/header.ut"
_h67_orig=$(sha256sum "$_t67/header.ut" | awk '{print $1}')
DOANDUY_LUCI_THEME_TEMPLATES="$_t67/header.ut" DOANDUY_LUCI_CACHE_ROOT="$_t67/cache" sh luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh sync_luci_cache
grep -qF '<!-- dd-hide-nopasswd-v2 -->' "$_t67/header.ut" || { echo "r267 CORE FAIL: missing v2 marker" >&2; rm -rf "$_t67"; exit 1; }
[ ! -e "$_t67/cache/luci-indexcache.1" ] || { echo "r267 CORE FAIL: cache not cleared" >&2; rm -rf "$_t67"; exit 1; }
DOANDUY_LUCI_THEME_TEMPLATES="$_t67/header.ut" DOANDUY_LUCI_CACHE_ROOT="$_t67/cache" sh luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh unsync_luci_cache
[ "$(sha256sum "$_t67/header.ut" | awk '{print $1}')" = "$_h67_orig" ] || { echo "r267 CORE FAIL: uninstall round-trip mismatch" >&2; rm -rf "$_t67"; exit 1; }
rm -rf "$_t67"

echo "[PASS] r217 00-core-shared + r224 T01/T05/T06 + r225 T13/T14 + r229/r230 CA/GNSS/Quota/Rebind unit tests passed."
