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
if len(files) != 21:
    print(f"[FAIL] Expected 21 files in 00-core-shared manifest, got {len(files)}", file=sys.stderr)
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
! grep -q 'usbutils' luci-app-doanduy-modem/Makefile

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
	! grep -q "^network\.duydoan_5g\." "$ST_DB"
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

echo "[PASS] r217 00-core-shared unit tests passed."
