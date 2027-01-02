#!/bin/sh
# BusyBox ash mock regression test for /usr/bin/doanduy_ota
set -eu

sh scenarios/09-ota/check-stability.sh
if command -v node >/dev/null 2>&1; then
  node scenarios/09-ota/check-health.cjs
fi

TD=$(mktemp -d /tmp/dd_ota_test.XXXXXX)
trap 'rm -rf "$TD"' EXIT

mkdir -p "$TD/bin" "$TD/www/app-manifest" "$TD/www/ota-manifest"
cat << 'EOF' > "$TD/stamp"
OTA_GROUP=Duydoan-6.12-FullNSS-IPQ60xx
OTA_BRANCH=qualcomm-nss-25.12
OTA_STACK=ipq60xx-nss
OTA_PASSWALL=true
OTA_SOURCE_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
OTA_VERSION=2026.12.12-0011-r100-a1
EOF
printf 'jdcloud,re-cs-02\n' > "$TD/board"

printf 'FAKE_APK_PAYLOAD_123456' > "$TD/www/luci-app-doanduy-modem-2.9.0-r149.apk"
APK_SHA=$(sha256sum "$TD/www/luci-app-doanduy-modem-2.9.0-r149.apk" | awk '{print $1}')
APK_SZ=$(wc -c < "$TD/www/luci-app-doanduy-modem-2.9.0-r149.apk" | tr -d ' ')

printf 'FAKE_ROM_IMAGE_DATA_987654' > "$TD/www/test-rom-sysupgrade.bin"
ROM_SHA=$(sha256sum "$TD/www/test-rom-sysupgrade.bin" | awk '{print $1}')
ROM_SZ=$(wc -c < "$TD/www/test-rom-sysupgrade.bin" | tr -d ' ')

cat << 'EOF_APP' | sed "s|__APK_SHA__|$APK_SHA|g; s|__APK_SZ__|$APK_SZ|g; s|__TD__|$TD|g" > "$TD/www/app-manifest/latest.json"
{"v":1,"version":"2.9.0-r149","tag":"v2.9.0-r149","published_at":"2026-12-14T16:00:00Z","changelog":["Fix FM350 IMEI & <test> \"quoted\"\\slash","Toi uu Auto-Mesh đa chip"],"apk":{"file":"luci-app-doanduy-modem-2.9.0-r149.apk","sha256":"__APK_SHA__","size":__APK_SZ__,"url":"file://__TD__/www/luci-app-doanduy-modem-2.9.0-r149.apk"}}
EOF_APP
cat << EOF > "$TD/www/ota-manifest/Duydoan-6.12-FullNSS-IPQ60xx.json"
{"v":1,"group":"Duydoan-6.12-FullNSS-IPQ60xx","version":"2026.12.13-0011-r200-a1","source_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","tag":"t2","published_at":"2026-12-14T15:30:00Z","changelog":["Patch WHNAT=1 & NSS hardware offload","Nang cap kernel 6.12 & driver mt_wifi"],"profiles":{"jdcloud_re-cs-02":{"supported":["jdcloud,re-cs-02"],"image":"test-rom-sysupgrade.bin","sha256":"$ROM_SHA","size":$ROM_SZ,"url":"file://$TD/www/test-rom-sysupgrade.bin"}}}
EOF

export DOANDUY_OTA_ROM_STAMP="$TD/stamp"
export DOANDUY_BOARD_NAME_FILE="$TD/board"
export DOANDUY_OTA_STATE_FILE="$TD/state.json"
export DOANDUY_OTA_JOB_FILE="$TD/job.json"
export DOANDUY_OTA_LOCK_DIR="$TD/ota.lock"
export DOANDUY_OTA_TEST_APP_VER="2.9.0-r148"
export DOANDUY_APP_MANIFEST_URL="file://$TD/www/app-manifest/latest.json"
export DOANDUY_ROM_MANIFEST_BASE="file://$TD/www/ota-manifest"
export DOANDUY_OTA_SKIP_USIGN=1

# Test script syntax under BusyBox ash
sh -n luci-app-doanduy-modem/root/usr/bin/doanduy_ota
sh -n luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota
sh -n luci-app-doanduy-modem/root/www/cgi-bin/mesh_ota
sh -n luci-app-doanduy-modem/root/etc/init.d/doanduy_ota

# Test version detection + check under mock curl/jsonfilter/sysinfo
mkdir -p "$TD/mocks"
cat << 'EOF' > "$TD/mocks/curl"
#!/bin/sh
out=""; url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -*) shift ;;
    --connect-timeout|--max-time|--retry) shift 2 ;;
    *) url="$1"; shift ;;
  esac
done
# Fallback parse properly across flags with values
EOF
cat << 'EOF' > "$TD/mocks/curl"
#!/bin/sh
out=""; url=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then out="$a"; prev=""; continue; fi
  if [ "$prev" = "--connect-timeout" ] || [ "$prev" = "--max-time" ] || [ "$prev" = "--retry" ] || [ "$prev" = "--retry-delay" ] || [ "$prev" = "-C" ]; then prev=""; continue; fi
  case "$a" in
    -o|--connect-timeout|--max-time|--retry|--retry-delay|-C) prev="$a" ;;
    -*) ;;
    *) url="$a" ;;
  esac
done
src="${url#file://}"
[ -f "$src" ] && [ -n "$out" ] && cp -f "$src" "$out"
EOF
chmod 755 "$TD/mocks/curl"

# Test syntax & bad command on every shell & BusyBox ash
sh -n luci-app-doanduy-modem/root/usr/bin/doanduy_ota
sh -n luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota
sh -n luci-app-doanduy-modem/root/www/cgi-bin/mesh_ota
sh -n luci-app-doanduy-modem/root/etc/init.d/doanduy_ota
if sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota invalid_cmd 2>/dev/null; then
  echo "Expected non-zero on invalid_cmd" >&2
  exit 1
fi

# Run live check test when jsonfilter + ucode/lua are present
if command -v jsonfilter >/dev/null 2>&1 && { command -v ucode >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; }; then
  PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/chk.out"
  grep -q '"update_available": true' "$TD/chk.out"
  grep -q '"published_at": "2026-12-14T16:00:00Z"' "$TD/chk.out"
  grep -q 'Fix FM350 IMEI' "$TD/chk.out"
  grep -q 'Patch WHNAT=1' "$TD/chk.out"
  if command -v ucode >/dev/null 2>&1; then
    ucode -e 'import { readfile } from "fs"; let d = json(readfile(ARGV[0])); if (!d || !d.app || !d.app.changelog || length(d.app.changelog) != 2 || !d.rom || length(d.rom.changelog) != 2) exit(1);' "$TD/chk.out"
  fi
  sed '/^case "\${1:-}" in/,$d' luci-app-doanduy-modem/root/usr/bin/doanduy_ota > "$TD/ota_lib.sh"
  TG_BULLETS=$(sh -c '. "$1" "" >/dev/null 2>&1 || true; _extract_tg_bullets "$2" "app"' sh "$TD/ota_lib.sh" "$TD/chk.out")
  printf '%s' "$TG_BULLETS" | grep -q 'Fix FM350 IMEI &amp; &lt;test&gt; "quoted" slash'
  printf '%s' "$TG_BULLETS" | grep -q 'Toi uu Auto-Mesh đa chip'
  ! printf '%s' "$TG_BULLETS" | grep -q '<test>'
  # Missing / malformed changelog must safely fall back to []
  printf '{"v":1,"version":"2.9.0-r150","tag":"v2.9.0-r150","changelog":null,"apk":{"file":"a.apk","sha256":"%s","size":%s,"url":"file://%s/www/luci-app-doanduy-modem-2.9.0-r149.apk"}}' "$APK_SHA" "$APK_SZ" "$TD" > "$TD/www/app-manifest/latest.json"
  PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/chk_null.out"
  grep -qE '"changelog": \[ *\]' "$TD/chk_null.out"
  if command -v ucode >/dev/null 2>&1; then
    ucode -e 'import { readfile } from "fs"; let d = json(readfile(ARGV[0])); if (!d || !d.app || type(d.app.changelog) != "array" || length(d.app.changelog) != 0) exit(1);' "$TD/chk_null.out"
  fi
  # Restore rich latest.json for downstream checks
  cat << 'EOF_APP2' | sed "s|__APK_SHA__|$APK_SHA|g; s|__APK_SZ__|$APK_SZ|g; s|__TD__|$TD|g" > "$TD/www/app-manifest/latest.json"
{"v":1,"version":"2.9.0-r149","tag":"v2.9.0-r149","published_at":"2026-12-14T16:00:00Z","changelog":["Fix FM350 IMEI & <test> \"quoted\"\\slash","Toi uu Auto-Mesh đa chip"],"apk":{"file":"luci-app-doanduy-modem-2.9.0-r149.apk","sha256":"__APK_SHA__","size":__APK_SZ__,"url":"file://__TD__/www/luci-app-doanduy-modem-2.9.0-r149.apk"}}
EOF_APP2
  # Corrupt checksum & verify upgrade_rom refuses to flash
  sed -i "s/$ROM_SHA/0000000000000000000000000000000000000000000000000000000000000000/" "$TD/www/ota-manifest/Duydoan-6.12-FullNSS-IPQ60xx.json"
  if DOANDUY_OTA_SKIP_SYSUPGRADE=1 PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_rom >/dev/null 2>&1; then
    echo "Expected upgrade_rom to abort on bad sha256!" >&2
    exit 1
  fi
  # Fetch failed must fail with check_failed instead of claiming up-to-date
  if DOANDUY_APP_MANIFEST_URL="file://$TD/missing.json" PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_app >"$TD/err_app.out" 2>&1; then
    echo "Expected upgrade_app to fail on fetch_failed!" >&2
    exit 1
  fi
  grep -q 'check_failed' "$TD/err_app.out"
  if DOANDUY_ROM_MANIFEST_BASE="file://$TD/missing_dir" PATH="$TD/mocks:$PATH" DOANDUY_OTA_SKIP_SYSUPGRADE=1 sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_rom >"$TD/err_rom.out" 2>&1; then
    echo "Expected upgrade_rom to fail on fetch_failed!" >&2
    exit 1
  fi
  grep -q 'check_failed' "$TD/err_rom.out"
  # --bg sets starting state synchronously and refuses when lock pid is live
  DOANDUY_OTA_BIN=/bin/true PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_app --bg >"$TD/bg.out"
  grep -q '"started":true' "$TD/bg.out"
  grep -q '"state":"starting"' "$DOANDUY_OTA_JOB_FILE"
  mkdir -p "$DOANDUY_OTA_LOCK_DIR"
  printf '%s\n' "$$" > "$DOANDUY_OTA_LOCK_DIR/pid"
  if DOANDUY_OTA_BIN=/bin/true PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_app --bg >"$TD/bg_lk.out" 2>&1; then
    echo "Expected --bg to reject when lock is live!" >&2
    exit 1
  fi
  grep -q 'ota_locked' "$TD/bg_lk.out"
  rm -rf "$DOANDUY_OTA_LOCK_DIR"
fi

# Verify init.d/doanduy_ota uses add (never invalid set) with doanduy_crontab_update
grep -q 'doanduy_crontab_update "/usr/bin/doanduy_ota cron_tick" add' luci-app-doanduy-modem/root/etc/init.d/doanduy_ota
{ _ng_rc=0; grep -q 'doanduy_crontab_update "/usr/bin/doanduy_ota cron_tick" set' luci-app-doanduy-modem/root/etc/init.d/doanduy_ota || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:157)" >&2; exit 1; }; }

# Verify heal_emmc repairs BOTH _ddlog form and standard pipe form (cut -d' ' -f1) safely
cat << 'EOF_EMMC' > "$TD/emmc.sh"
_emmc_checked_tar_dd() {
	_blks=$(grep "records out" "$_ddlog" 2>/dev/null | cut -d' ' -f1)
	[ "$_drc" -eq 0 ] && case "$_blks" in ''|*[!0-9]*|0) return 1 ;; esac || return 1
	printf '%s' "$_blks"
}
_emmc_pipe_dd() {
	export EMMC_ROOTFS_BLOCKS=$(($(cat "$1" 2>&1 | grep "records out" | cut -d' ' -f1)))
}
EOF_EMMC
DOANDUY_OTA_EMMC_SCRIPT="$TD/emmc.sh" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota heal_emmc
{ _ng_rc=0; grep -q "records out.*cut -d' ' -f1" "$TD/emmc.sh" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:171)" >&2; exit 1; }; }
sh -n "$TD/emmc.sh"
printf '72320+0 records out\n' > "$TD/ddlog"
_got_blk=$(sh -c '. "$1"; _ddlog="$2"; _drc=0; _emmc_checked_tar_dd' _ "$TD/emmc.sh" "$TD/ddlog")
[ "$_got_blk" = "72320" ]
printf '10910+1 records out\n' > "$TD/ddlog"
_got_blk2=$(sh -c '. "$1"; _ddlog="$2"; _drc=0; _emmc_checked_tar_dd' _ "$TD/emmc.sh" "$TD/ddlog")
[ "$_got_blk2" = "10911" ]
_got_pipe=$(sh -c '. "$1"; _emmc_pipe_dd "$2"; printf "%s" "$EMMC_ROOTFS_BLOCKS"' _ "$TD/emmc.sh" "$TD/ddlog")
[ "$_got_pipe" = "10911" ]

# Makefile must not hard-depend on +kmod-gre (breaks standalone App OTA on routers built without kmod-gre)
{ _ng_rc=0; grep -q '+kmod-gre' luci-app-doanduy-modem/Makefile || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:183)" >&2; exit 1; }; }

# Verify guard_procd unlinks a procd_*.lock held by a background daemon while keeping unlocked locks
if command -v flock >/dev/null 2>&1; then
  mkdir -p "$TD/procd_locks"
  : > "$TD/procd_locks/procd_clean.lock"
  : > "$TD/procd_locks/procd_duytv-direct-hub.lock"
  ( exec 9>"$TD/procd_locks/procd_duytv-direct-hub.lock"; flock -x 9; sleep 4 ) &
  _holder=$!
  sleep 1
  DOANDUY_OTA_PROCD_LOCK_DIR="$TD/procd_locks" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota guard_procd
  kill "$_holder" >/dev/null 2>&1 || true
  wait "$_holder" 2>/dev/null || true
  [ ! -e "$TD/procd_locks/procd_duytv-direct-hub.lock" ]
  [ -e "$TD/procd_locks/procd_clean.lock" ]
fi


# Verify ROM version numeric comparison (r49000000000 < r1000000000000 across digit boundary)
awk -v r="2026.12.13-0900-r1000000000000-a1" -v l="2026.12.13-0900-r49000000000-a1" '
  function split_v(s, a, d, rn, att) {
    d = s; sub(/-r[0-9]+.*$/, "", d); gsub(/[^0-9]/, "", d)
    rn = 0; att = 0
    if (match(s, /-r[0-9]+/)) rn = substr(s, RSTART + 2, RLENGTH - 2) + 0
    if (match(s, /-a[0-9]+$/)) att = substr(s, RSTART + 2, RLENGTH - 2) + 0
    a[1] = sprintf("%016s", d); a[2] = rn; a[3] = att
  }
  BEGIN { split_v(r, rv); split_v(l, lv); exit (rv[1] == lv[1] && rv[2] > lv[2]) ? 0 : 1 }'


# Verify LuCI E() array wrapping and disabled: ... ? true : null in tab_ota.js
{ _ng_rc=0; grep -qE "E\('div', \{\}, '•" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:214)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q "disabled: !" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:215)" >&2; exit 1; }; }
grep -q "fmtRomBuild" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
grep -q "renderChangelogBox" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
grep -q "Cải tiến ở bản này" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
if command -v node >/dev/null 2>&1; then
  node --check luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
fi

# Verify legacy untagged Doanduy ROM group auto-detection (ZX7981PD master 6.18 no-passwall + MT7981 6.12 mt_wifi + stock OpenWrt stays empty)
if command -v jsonfilter >/dev/null 2>&1 && { command -v ucode >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; }; then
  cat << 'EOF_REL' > "$TD/openwrt_rel"
DISTRIB_ID='Doanduy'
DISTRIB_RELEASE='SNAPSHOT'
DISTRIB_REVISION='r0-8218e93'
DISTRIB_TARGET='mediatek/filogic'
EOF_REL
  printf 'wirelesstag,zx7981pd\0mediatek,mt7981\0' > "$TD/dt_compat"
  printf 'wirelesstag,zx7981pd\n' > "$TD/zx_board"
  cat << EOF > "$TD/www/ota-manifest/Duydoan-Master-MediaTek-Filogic-All.json"
{"v":1,"group":"Duydoan-Master-MediaTek-Filogic-All","version":"2026.12.13-1400-r49078885648-a1","source_sha":"b502b0ccdaa04b42090b6c388032dbaa12ae29f4","tag":"t_zx","profiles":{"wirelesstag_zx7981pd":{"supported":["wirelesstag,zx7981pd"],"image":"zx.bin","sha256":"$ROM_SHA","size":$ROM_SZ,"url":"file://$TD/www/test-rom-sysupgrade.bin"}}}
EOF
  DOANDUY_OTA_ROM_STAMP="$TD/missing_stamp" \
  DOANDUY_OTA_ETC_STAMP="$TD/missing_stamp2" \
  DOANDUY_OPENWRT_RELEASE_FILE="$TD/openwrt_rel" \
  DOANDUY_DT_COMPAT_FILE="$TD/dt_compat" \
  DOANDUY_BOARD_NAME_FILE="$TD/zx_board" \
  DOANDUY_OTA_TEST_KVER="6.18.60" \
  DOANDUY_OTA_TEST_HAS_PASSWALL="0" \
  DOANDUY_OTA_TEST_MT_WIFI="0" \
  PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/leg_zx.out"
  grep -q '"group": "Duydoan-Master-MediaTek-Filogic-All"' "$TD/leg_zx.out"
  grep -q '"current_version": "0000.00.00-0000-r0-8218e93"' "$TD/leg_zx.out"
  grep -q '"update_available": true' "$TD/leg_zx.out"

  # MT7981 mt_wifi 6.12 + PassWall must pick MT7981-HNAT-WED-Passwall; non-Doanduy DISTRIB_ID must stay blocked
  cat << EOF > "$TD/www/ota-manifest/Duydoan-6.12-Filogic-MT7981-HNAT-WED-Passwall.json"
{"v":1,"group":"Duydoan-6.12-Filogic-MT7981-HNAT-WED-Passwall","version":"2026.12.13-1401-r49078882649-a1","source_sha":"cccccccccccccccccccccccccccccccccccccccc","tag":"t_wed","profiles":{"wirelesstag_zx7981pd":{"supported":["wirelesstag,zx7981pd"],"image":"zxwed.bin","sha256":"$ROM_SHA","size":$ROM_SZ,"url":"file://$TD/www/test-rom-sysupgrade.bin"}}}
EOF
  DOANDUY_OTA_ROM_STAMP="$TD/missing_stamp" \
  DOANDUY_OTA_ETC_STAMP="$TD/missing_stamp2" \
  DOANDUY_OPENWRT_RELEASE_FILE="$TD/openwrt_rel" \
  DOANDUY_DT_COMPAT_FILE="$TD/dt_compat" \
  DOANDUY_BOARD_NAME_FILE="$TD/zx_board" \
  DOANDUY_OTA_TEST_KVER="6.12.58" \
  DOANDUY_OTA_TEST_HAS_PASSWALL="1" \
  DOANDUY_OTA_TEST_MT_WIFI="1" \
  PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/leg_wed.out"
  grep -q '"group": "Duydoan-6.12-Filogic-MT7981-HNAT-WED-Passwall"' "$TD/leg_wed.out"

  sed "s/DISTRIB_ID='Doanduy'/DISTRIB_ID='OpenWrt'/" "$TD/openwrt_rel" > "$TD/openwrt_stock"
  DOANDUY_OTA_ROM_STAMP="$TD/missing_stamp" \
  DOANDUY_OTA_ETC_STAMP="$TD/missing_stamp2" \
  DOANDUY_OPENWRT_RELEASE_FILE="$TD/openwrt_stock" \
  DOANDUY_DT_COMPAT_FILE="$TD/dt_compat" \
  DOANDUY_BOARD_NAME_FILE="$TD/zx_board" \
  DOANDUY_OTA_TEST_KVER="6.18.60" \
  PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/leg_stock.out"
  grep -q '"error": "no_ota_stamp"' "$TD/leg_stock.out"
fi

grep -q 'pre_cross_stack.bak' luci-app-doanduy-modem/root/usr/bin/doanduy_ota

# r202 Regressions: Makefile/keep.d 1:1 sync, CGI LAN-ingress guard, mesh_probe IFF_UP, profile_backup bomb/0600 guard, & doanduy_ota flock/tx integrity
sh -n luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup
sh -n luci-app-doanduy-modem/root/usr/lib/doanduy_cgi_guard.sh
sh -n luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe
sh -n luci-app-doanduy-modem/root/www/cgi-bin/mesh_join

_mk_ver=$(sed -n 's/^PKG_VERSION:=//p' luci-app-doanduy-modem/Makefile | tr -d ' \r')
_mk_rel=$(sed -n 's/^PKG_RELEASE:=//p' luci-app-doanduy-modem/Makefile | tr -d ' \r')
case "$_mk_rel" in
  ''|*[!0-9]*) echo "Invalid PKG_RELEASE in Makefile: $_mk_rel" >&2; exit 1 ;;
esac
case "$_mk_ver" in
  3.*|[4-9].*) [ "$_mk_rel" -ge 1 ] ;;
  2.9.0) [ "$_mk_rel" -ge 228 ] ;;
  *) echo "Unexpected PKG_VERSION in Makefile: $_mk_ver" >&2; exit 1 ;;
esac
{ _ng_rc=0; grep -q 'exec.*-N.*-I ' luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:288)" >&2; exit 1; }; }
{ _ng_rc=0; grep -q 'exec.*-N.*-y' luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:289)" >&2; exit 1; }; }
grep -q 'export HOME=/root' luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel
grep -q 'known_hosts' luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel
(
  set -eu
  mkdir -p "$TD/vmt"
  printf '#!/bin/sh\nexit 0\n' > "$TD/vmt/cf"
  printf '#!/bin/sh\nexit 0\n' > "$TD/vmt/db"
  printf 'key\n' > "$TD/vmt/id"
  chmod +x "$TD/vmt/cf" "$TD/vmt/db"
  sed '1s|^#!/bin/sh /etc/rc.common$|#!/bin/sh|' luci-app-doanduy-modem/root/etc/init.d/doanduy_vm_tunnel > "$TD/vmt/init.sh"
  . "$TD/vmt/init.sh"
  CLOUDFLARED_BIN="$TD/vmt/cf"
  DBCLIENT_BIN="$TD/vmt/db"
  TUNNEL_KEY="$TD/vmt/id"
  procd_open_instance() { :; }
  procd_close_instance() { :; }
  procd_set_param() {
    if [ "${1:-}" = "command" ]; then
      [ "$#" -eq 11 ]
      printf '%s\n' "$4" > "$TD/vmt/inner.sh"
      sh -n "$TD/vmt/inner.sh"
    fi
  }
  start_service
  [ -s "$TD/vmt/inner.sh" ]
)
grep -q '+PACKAGE_luci-base:ucode ' luci-app-doanduy-modem/Makefile
grep -q '+PACKAGE_luci-base:ucode-mod-fs ' luci-app-doanduy-modem/Makefile
grep -q '+PACKAGE_luci-base:ucode-mod-uci ' luci-app-doanduy-modem/Makefile
sed -n '/^define Package\/\$(PKG_NAME)\/conffiles$/,/^endef$/p' luci-app-doanduy-modem/Makefile | sed '1d;$d' > "$TD/mk_conffiles"
if grep -qE '(/$|\*)' "$TD/mk_conffiles"; then echo "FAIL: dir or glob found in Makefile conffiles" >&2; exit 1; fi
[ "$(cat "$TD/mk_conffiles")" = "$(grep -vE '(/$|\*)' luci-app-doanduy-modem/root/lib/upgrade/keep.d/luci-app-doanduy-modem)" ]
grep -qxF '/etc/config/doanduy_traffic/' luci-app-doanduy-modem/root/lib/upgrade/keep.d/luci-app-doanduy-modem
grep -qxF '/etc/custom_ttl.dat' "$TD/mk_conffiles"
grep -qxF '/etc/config/emergency_phone.dat' "$TD/mk_conffiles"
grep -qxF '/etc/dropbear/duytv_tunnel_id' "$TD/mk_conffiles"

# Verify mesh_probe has 0 ENOTDIR "/dev/null" uci.cursor bugs and enforces IFF_UP + AP-only netdev filter
{ _ng_rc=0; grep -q 'cursor("/etc/config",[[:space:]]*"/dev/null")' luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:328)" >&2; exit 1; }; }
grep -q '/var/run/doanduy_mesh/probe_nonces' luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe
grep -q '/var/run/doanduy_mesh/ota_nonces' luci-app-doanduy-modem/root/www/cgi-bin/mesh_ota
grep -q 'doanduy_locate_led.lock' luci-app-doanduy-modem/root/www/cgi-bin/mesh_ota

# Functional test of doanduy_cgi_guard.sh (double-NAT WAN ingress rejection vs LAN/Mesh acceptance)
cat << 'EOF' > "$TD/mocks/ip"
#!/bin/sh
if [ "$1" = "-4" ] && [ "$2" = "route" ] && [ "$3" = "get" ]; then
  case "$4" in
    192.168.0.25) echo "192.168.0.25 dev wan src 192.168.0.100" ;;
    192.168.1.14) echo "192.168.1.14 dev br-lan src 192.168.1.1" ;;
    192.168.1.1)  echo "192.168.1.1 dev apclix0 src 192.168.1.14" ;;
  esac
fi
EOF
chmod 755 "$TD/mocks/ip"
_wan_probe=$(PATH="$TD/mocks:$PATH" DOANDUY_CGI_FORCE_ROUTE_CHECK=1 REMOTE_ADDR="::ffff:192.168.0.25" QUERY_STRING="nonce=1234567890" sh luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe)
printf '%s' "$_wan_probe" | grep -q '"forbidden_remote_addr"'
_wan_ota=$(PATH="$TD/mocks:$PATH" DOANDUY_CGI_FORCE_ROUTE_CHECK=1 REMOTE_ADDR="192.168.0.25" QUERY_STRING="action=status" sh luci-app-doanduy-modem/root/www/cgi-bin/mesh_ota)
printf '%s' "$_wan_ota" | grep -q '"forbidden_remote_addr"'
_lan_probe=$(PATH="$TD/mocks:$PATH" DOANDUY_CGI_FORCE_ROUTE_CHECK=1 REMOTE_ADDR="::ffff:192.168.1.14" QUERY_STRING="nonce=short" sh luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe)
printf '%s' "$_lan_probe" | grep -q '"invalid_nonce"'

# Functional test of mesh_probe IFF_UP + AP-only scan on mt_wifi (iw fails, rax2 DOWN 0x1002, apclix0 UP 0x1003, phy0 UP 0x1003)
mkdir -p "$TD/sysnet/rax0" "$TD/sysnet/rax2" "$TD/sysnet/apclix0" "$TD/sysnet/phy0"
printf '0x1003\n' > "$TD/sysnet/rax0/flags"
printf '0x1002\n' > "$TD/sysnet/rax2/flags"
printf '0x1003\n' > "$TD/sysnet/apclix0/flags"
printf '0x1003\n' > "$TD/sysnet/phy0/flags"
cat << 'EOF' > "$TD/mocks/iw"
#!/bin/sh
exit 1
EOF
cat << 'EOF' > "$TD/mocks/iwinfo"
#!/bin/sh
echo "$1" >> "$TEST_IWINFO_CALLS"
case "$1" in
  rax0)
    printf 'rax0 ESSID: "Client_5G"\n          Mode: Master  Channel: 36\n'
    exit 0
    ;;
  *)
    # DOWN rax2, STA apclix0, or bare phy0 would error with cmd [8be2] if ever queried!
    exit 1
    ;;
esac
EOF
chmod 755 "$TD/mocks/iw" "$TD/mocks/iwinfo"
_mp_live=$(PATH="$TD/mocks:$PATH" TEST_IWINFO_CALLS="$TD/iwi.calls" DOANDUY_SYS_CLASS_NET="$TD/sysnet" sh -c '
  _reloff="true"; _rel_locked="1"; _ssid="DOANDUY_MESH"
  eval "$(sed -n "/^if \[ \"\$_reloff\" = \"true\" \]; then$/,/^fi$/p" luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe)"
  printf "%s" "$_reloff"
')
[ "$_mp_live" = "true" ]
[ "$(cat "$TD/iwi.calls")" = "rax0" ]

# Round-2: mesh_probe must NOT redundantly probe iwinfo on an interface already inspected by `iw dev`
cat << 'EOF' > "$TD/mocks/iw"
#!/bin/sh
if [ "$1" = "dev" ] && [ -z "${2:-}" ]; then
  printf 'phy#0\n\tInterface rax0\n'
  exit 0
fi
if [ "$1" = "dev" ] && [ "$2" = "rax0" ] && [ "$3" = "info" ]; then
  printf 'Interface rax0\n\ttype AP\n\tssid Client_5G\n'
  exit 0
fi
exit 1
EOF
chmod 755 "$TD/mocks/iw"
rm -f "$TD/iwi.calls2"
_mp_dedup=$(PATH="$TD/mocks:$PATH" TEST_IWINFO_CALLS="$TD/iwi.calls2" DOANDUY_SYS_CLASS_NET="$TD/sysnet" sh -c '
  _reloff="true"; _rel_locked="1"; _ssid="DOANDUY_MESH"
  eval "$(sed -n "/^if \[ \"\$_reloff\" = \"true\" \]; then$/,/^fi$/p" luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe)"
  printf "%s" "$_reloff"
')
[ "$_mp_dedup" = "true" ]
[ ! -e "$TD/iwi.calls2" ]

# Round-2: doanduy_cgi_is_lan_mesh_dev accepts br-lan.10, Wired L3 Mesh doanduy_mesh_wired_wan, and wireless.mesh_sta wlan0-1 while rejecting wan-bound phy0-sta0
mkdir -p "$TD/cgi_uci" "$TD/cgi_sys/eth2" "$TD/cgi_sys/br-lan"
ln -s ../br-lan "$TD/cgi_sys/eth2/master"
printf 'dev=eth0.2\n' > "$TD/cgi_uci/doanduy_mesh_wired_wan"
cat << 'EOF' > "$TD/cgi_uci/network"
config interface 'lan'
	option device 'eth1'
config interface 'wwan'
	option device 'phy0-sta0'
EOF
cat << 'EOF' > "$TD/cgi_uci/wireless"
config wifi-iface 'mesh_sta'
	option ifname 'wlan0-1'
EOF
DOANDUY_UCI_CFG_DIR="$TD/cgi_uci" DOANDUY_SYS_CLASS_NET="$TD/cgi_sys" DOANDUY_CGI_DISABLE_UBUS=1 sh -c '
  . luci-app-doanduy-modem/root/usr/lib/doanduy_cgi_guard.sh
  doanduy_cgi_is_lan_mesh_dev "br-lan.10"
  doanduy_cgi_is_lan_mesh_dev "eth2"
  doanduy_cgi_is_lan_mesh_dev "eth0.2"
  doanduy_cgi_is_lan_mesh_dev "eth1"
  doanduy_cgi_is_lan_mesh_dev "wlan0-1"
'
rm -f "$TD/cgi_uci/wireless"
if DOANDUY_UCI_CFG_DIR="$TD/cgi_uci" DOANDUY_SYS_CLASS_NET="$TD/cgi_sys" DOANDUY_CGI_DISABLE_UBUS=1 sh -c '
  . luci-app-doanduy-modem/root/usr/lib/doanduy_cgi_guard.sh
  doanduy_cgi_is_lan_mesh_dev "phy0-sta0"
'; then
  echo "Expected wwan-bound phy0-sta0 (without wireless.mesh_sta) to be rejected!" >&2
  exit 1
fi

# Functional test of doanduy_profile_backup: 0700 run staging, mode-0600 secrets, symlink rejection, >64 file rejection, & >4MB bomb rejection
mkdir -p "$TD/prof_src/etc/config" "$TD/prof_dst" "$TD/prof_run" "$TD/prof_lock"
printf "config camera 'cam1'\n\toption rtsp_url 'rtsp://u:secret@192.168.1.50/ch1'\n" > "$TD/prof_src/etc/config/camera"
printf "config bot 'global'\n\toption bot_token '123456:secret'\n" > "$TD/prof_src/etc/config/cctv_bot"
printf "config mesh 'mesh'\n\toption key 'MeshSecretKey2026'\n" > "$TD/prof_src/etc/config/doanduy_mesh"
printf '{"local_key":"0123456789abcdef"}\n' > "$TD/prof_src/etc/duytv_s06_config.json"
printf '{"devices":[]}\n' > "$TD/prof_src/etc/config/doanduy_smarthome.json"
printf '1\n' > "$TD/prof_src/etc/config/adshield_status"
printf '65\n' > "$TD/prof_src/etc/custom_ttl.dat"
printf '0901234567\n' > "$TD/prof_src/etc/config/emergency_phone.dat"

_exp_json=$(DOANDUY_BACKUP_ROOT="$TD/prof_src" DOANDUY_PROFILE_RUN_DIR="$TD/prof_run" sh luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup export_b64)
printf '%s' "$_exp_json" | grep -q '"ok":true'
if command -v jsonfilter >/dev/null 2>&1; then
  _b64_pay=$(printf '%s' "$_exp_json" | jsonfilter -e '@.b64')
else
  _b64_pay=$(printf '%s' "$_exp_json" | sed -n 's/.*"b64":"\([^"]*\)".*/\1/p')
fi
_imp_json=$(printf '{\n  "b64": "%s"\n}\n' "$_b64_pay" | DOANDUY_BACKUP_ROOT="$TD/prof_dst" DOANDUY_PROFILE_RUN_DIR="$TD/prof_run" DOANDUY_VAULT_LOCK="$TD/prof_lock/vault.lock" DOANDUY_PROFILE_BACKUP_BIN="luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup" sh luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota call importProfile)
printf '%s' "$_imp_json" | grep -q '"ok":true'
for _sec_f in etc/config/camera etc/config/cctv_bot etc/config/doanduy_mesh etc/duytv_s06_config.json etc/config/doanduy_smarthome.json etc/config/emergency_phone.dat; do
  [ "$(stat -c '%a' "$TD/prof_dst/$_sec_f")" = "600" ]
done
[ "$(cat "$TD/prof_dst/etc/custom_ttl.dat")" = "65" ]

# Round-2: Verify importProfile ALSO succeeds when jsonfilter is absent AND tar -tzvf emits bsdtar 9-column format
mkdir -p "$TD/no_jf_bin" "$TD/prof_dst_bsd"
for _cmd in sh cat head sed tr wc base64 gzip awk mkdir rm mv cp chmod mktemp stat cut find dirname basename flock; do
  _cp=$(command -v "$_cmd" 2>/dev/null || true)
  [ -n "$_cp" ] && ln -sf "$_cp" "$TD/no_jf_bin/$_cmd"
done
_real_tar=$(command -v tar)
cat << EOF > "$TD/no_jf_bin/tar"
#!/bin/sh
if [ "\$1" = "-tzvf" ]; then
  "$_real_tar" -tzvf "\$2" | awk '{
    # Convert GNU/BusyBox 6-col listing into 9-col bsdtar listing (-rw------- 0 root root SZ Dec 18 17:37 path)
    sz = (\$3 ~ /^[0-9]+\$/ ? \$3 : \$5); p = \$NF
    printf "%s  0 root   root   %8s Dec 18 17:37 %s\n", \$1, sz, p
  }'
  exit 0
fi
exec "$_real_tar" "\$@"
EOF
chmod 755 "$TD/no_jf_bin/tar"
_imp_bsd=$(printf '{\n  "b64": "%s"\n}\n' "$_b64_pay" | PATH="$TD/no_jf_bin" DOANDUY_BACKUP_ROOT="$TD/prof_dst_bsd" DOANDUY_PROFILE_RUN_DIR="$TD/prof_run" DOANDUY_VAULT_LOCK="$TD/prof_lock/vault.lock" DOANDUY_PROFILE_BACKUP_BIN="luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup" "$TD/no_jf_bin/sh" luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota call importProfile)
printf '%s' "$_imp_bsd" | grep -q '"ok":true'
[ "$(stat -c '%a' "$TD/prof_dst_bsd/etc/config/emergency_phone.dat")" = "600" ]
[ "$(cat "$TD/prof_dst_bsd/etc/custom_ttl.dat")" = "65" ]

# Reject symlink inside tar archive before extraction
mkdir -p "$TD/sym_tar/etc/config"
ln -s /etc/shadow "$TD/sym_tar/etc/config/camera"
tar -C "$TD/sym_tar" -czf "$TD/sym.tar.gz" etc/config/camera
_sym_b64=$(base64 "$TD/sym.tar.gz" | tr -d '\r\n')
if printf '%s' "$_sym_b64" | DOANDUY_BACKUP_ROOT="$TD/prof_dst" DOANDUY_PROFILE_RUN_DIR="$TD/prof_run" DOANDUY_VAULT_LOCK="$TD/prof_lock/vault.lock" sh luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup import_b64 >"$TD/sym.out" 2>&1; then
  echo "Expected symlink tar to be rejected!" >&2
  exit 1
fi
grep -q 'symlink_or_hardlink' "$TD/sym.out"
[ ! -L "$TD/prof_dst/etc/config/camera" ]

# Reject >4MB gzip-bomb archive before extraction
mkdir -p "$TD/bomb_tar/etc/config"
dd if=/dev/zero of="$TD/bomb_tar/etc/config/camera" bs=1024 count=4200 >/dev/null 2>&1
tar -C "$TD/bomb_tar" -czf "$TD/bomb.tar.gz" etc/config/camera
_bomb_b64=$(base64 "$TD/bomb.tar.gz" | tr -d '\r\n')
if printf '%s' "$_bomb_b64" | DOANDUY_BACKUP_ROOT="$TD/prof_dst" DOANDUY_PROFILE_RUN_DIR="$TD/prof_run" DOANDUY_VAULT_LOCK="$TD/prof_lock/vault.lock" sh luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup import_b64 >"$TD/bomb.out" 2>&1; then
  echo "Expected >4MB gzip-bomb tar to be rejected!" >&2
  exit 1
fi
grep -q 'archive_too_large' "$TD/bomb.out"

# Verify doanduy.ota setConfig night_time regex ([01][0-9]|2[0-3]):[0-5][0-9] & doanduy_uci_tx_ops_argv, and doanduy_ota inherited flock FD in cmd_upgrade_rom
if command -v jsonfilter >/dev/null 2>&1 && command -v uci >/dev/null 2>&1; then
  mkdir -p "$TD/ota_uci" "$TD/ota_ulock"
  : > "$TD/ota_uci/doanduy_ota"
  printf '{"mode":"auto_app","night_time":"25:00","check_interval_hours":6,"telegram_notify":"1","auto_mesh_leaves":"1"}\n' | \
    DOANDUY_UCI_CFG_DIR="$TD/ota_uci" DOANDUY_UCI_LOCK_DIR="$TD/ota_ulock" sh luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota call setConfig >/dev/null
  { _ng_rc=0; grep -q '25:00' "$TD/ota_uci/doanduy_ota" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:518)" >&2; exit 1; }; }
  printf '{"mode":"auto_app","night_time":"23:45"}\n' | \
    DOANDUY_UCI_CFG_DIR="$TD/ota_uci" DOANDUY_UCI_LOCK_DIR="$TD/ota_ulock" sh luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota call setConfig >/dev/null
  grep -q "option night_time '23:45'" "$TD/ota_uci/doanduy_ota"
fi

if command -v flock >/dev/null 2>&1 && command -v jsonfilter >/dev/null 2>&1 && { command -v ucode >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; }; then
  # Restore valid ROM checksum and test inherited flock FD across cmd_upgrade_rom background sysupgrade subshell
  cat << EOF > "$TD/www/ota-manifest/Duydoan-6.12-FullNSS-IPQ60xx.json"
{"v":1,"group":"Duydoan-6.12-FullNSS-IPQ60xx","version":"2026.12.13-0011-r200-a1","source_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","tag":"t2","published_at":"2026-12-14T15:30:00Z","changelog":["Patch WHNAT=1"],"profiles":{"jdcloud_re-cs-02":{"supported":["jdcloud,re-cs-02"],"image":"test-rom-sysupgrade.bin","sha256":"$ROM_SHA","size":$ROM_SZ,"url":"file://$TD/www/test-rom-sysupgrade.bin"}}}
EOF
  cat << 'EOF' > "$TD/mocks/sysupgrade"
#!/bin/sh
[ "$1" = "-T" ] && exit 0
sleep 2
exit 0
EOF
  chmod 755 "$TD/mocks/sysupgrade"
  DOANDUY_OTA_LOCK_FILE="$TD/ota_run.lock" DOANDUY_OTA_TEST_APP_VER="2.9.0-r149" DOANDUY_OTA_EMMC_SCRIPT="$TD/emmc.sh" DOANDUY_OTA_PROCD_LOCK_DIR="$TD/procd_locks" \
    PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_rom > "$TD/rom_fl.out"
  grep -q '"flashing":true' "$TD/rom_fl.out"
  # Parent upgrade_rom has ALREADY exited, while background subshell is sleeping/running mock sysupgrade -> MUST report ota_locked!
  if DOANDUY_OTA_LOCK_FILE="$TD/ota_run.lock" DOANDUY_OTA_BIN=/bin/true PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_app --bg > "$TD/rom_busy.out" 2>&1; then
    echo "Expected concurrent upgrade_app --bg to see inherited background sysupgrade flock!" >&2
    exit 1
  fi
  grep -q 'ota_locked' "$TD/rom_busy.out"
  sleep 5
fi

# Track M2 Regressions: doanduy_ota ucode getenv() injection immunity, mktemp /tmp/dd_ota_XXXXXX hygiene, & 5-file LuCI E() DOM XSS zero-bare-string guard
{ _ng_rc=0; grep -qE 'app_tmp="/tmp/|rom_tmp="/tmp/|fw_path="/tmp/ota_fw_|tmp_out="/tmp/\.mesh_ota_|loc_f="/tmp/\.dd_mchk_|/tmp/\.dd_mchk_.*_\$\$' luci-app-doanduy-modem/root/usr/bin/doanduy_ota || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:549)" >&2; exit 1; }; }
grep -q 'getenv("DD_ROM_TMP")' luci-app-doanduy-modem/root/usr/bin/doanduy_ota
grep -q 'getenv("DD_BOARD_NAME")' luci-app-doanduy-modem/root/usr/bin/doanduy_ota
{ _ng_rc=0; grep -q 'readfile(".*"\\$' luci-app-doanduy-modem/root/usr/bin/doanduy_ota || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:552)" >&2; exit 1; }; }

if command -v jsonfilter >/dev/null 2>&1 && { command -v ucode >/dev/null 2>&1 || command -v lua >/dev/null 2>&1; }; then
  printf 'jdcloud"); print("PWNED_UCODE_INJECTION"); //\n' > "$TD/inj_board"
  DOANDUY_BOARD_NAME_FILE="$TD/inj_board" PATH="$TD/mocks:$PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/inj_chk.out"
  { _ng_rc=0; grep -q 'PWNED_UCODE_INJECTION' "$TD/inj_chk.out" || _ng_rc=$?; [ "$_ng_rc" -eq 1 ] || { echo "FAIL: negative grep failed rc=$_ng_rc (check-ota.sh:557)" >&2; exit 1; }; }
  grep -q '"board_not_in_manifest"' "$TD/inj_chk.out"
fi

if command -v node >/dev/null 2>&1; then
  for _jsf in \
    luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js \
    luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js \
    luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js \
    luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js \
    luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/smarthome.js; do
    node --check "$_jsf"
  done
  node -e '
    const fs = require("fs");
    const files = [
      "luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js",
      "luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js",
      "luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mesh.js",
      "luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js",
      "luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/smarthome.js"
    ];
    const safeArrayVars = new Set(["headKids", "rows", "uChildren", "ch", "vhNodes", "subBtns", "rootChildren"]);
    function isStaticStr(s) {
      if (!s || (s[0] !== "\x27" && s[0] !== "\"") || s[s.length - 1] !== s[0]) return false;
      const q = s[0];
      for (let i = 1; i < s.length - 1; i++) {
        if (s[i] === "\\") { i++; continue; }
        if (s[i] === q) return false;
      }
      return true;
    }
    let bad = [];
    for (const f of files) {
      const src = fs.readFileSync(f, "utf8");
      const re = /\bE\s*\(/g;
      let m;
      while ((m = re.exec(src)) !== null) {
        let i = m.index + m[0].length, depth = 1, inStr = null, inLC = false, inBC = false, args = [""];
        while (i < src.length && depth > 0) {
          const ch = src[i], nx = src[i + 1];
          if (inLC) { if (ch === "\n") inLC = false; args[args.length - 1] += ch; }
          else if (inBC) { if (ch === "*" && nx === "/") { inBC = false; args[args.length - 1] += "*/"; i += 2; continue; } args[args.length - 1] += ch; }
          else if (inStr) { args[args.length - 1] += ch; if (ch === "\\") { i++; if (i < src.length) args[args.length - 1] += src[i]; } else if (ch === inStr) inStr = null; }
          else if (ch === "/" && nx === "/") { inLC = true; args[args.length - 1] += ch; }
          else if (ch === "/" && nx === "*") { inBC = true; args[args.length - 1] += ch; }
          else if (ch === "\x27" || ch === "\"") { inStr = ch; args[args.length - 1] += ch; }
          else if (ch === "(" || ch === "[" || ch === "{") { depth++; args[args.length - 1] += ch; }
          else if (ch === ")" || ch === "]" || ch === "}") { depth--; if (depth === 0) break; args[args.length - 1] += ch; }
          else if (ch === "," && depth === 1) args.push("");
          else args[args.length - 1] += ch;
          i++;
        }
        args = args.map(a => a.trim());
        const ln = src.slice(0, m.index).split("\n").length;
        if (args.length === 2) {
          const a2 = args[1];
          if (!a2.startsWith("{") && !a2.startsWith("[") && !isStaticStr(a2) && !safeArrayVars.has(a2)) bad.push(`${f}:${ln} -> E(${args[0]}, ${a2})`);
        } else if (args.length >= 3) {
          const a3 = args[2];
          if (!a3.startsWith("[") && !isStaticStr(a3) && !safeArrayVars.has(a3) && !/\.map\s*\(/.test(a3)) bad.push(`${f}:${ln} -> E(${args[0]}, ..., ${a3})`);
        }
      }
    }
    if (bad.length) { console.error("Bare dynamic E() calls found:\n" + bad.join("\n")); process.exit(1); }
  '
fi

# r217 OTA Unit Tests:
# 1) x86/64 UEFI (DOANDUY_OTA_EFI_DIR exists -> image_efi) vs Legacy BIOS (DOANDUY_OTA_EFI_DIR absent -> image_bios) vs fallback image
# 2) upgrade_rom cross-stack Wi-Fi guard (mtwifi -> Master mac80211 backs up pre_cross_stack.bak & clears stale mesh_orig_wifi.json)
# 3) cmd_mesh_upgrade 40-iteration leaf upgrade_app wait (succeeds at poll 25 > old 20 limit, aborts cleanly after 40 polls on timeout!)
if command -v python3 >/dev/null 2>&1 && command -v lua >/dev/null 2>&1; then
  mkdir -p "$TD/r217_mocks" "$TD/r217_lualib"
  if ! command -v jsonfilter >/dev/null 2>&1; then
    cat > "$TD/r217_mocks/jsonfilter" << 'EOF_PYJF'
#!/usr/bin/env python3
import json, re, sys
src, expr = None, None
args = sys.argv[1:]
i = 0
while i < len(args):
    if args[i] == "-i" and i + 1 < len(args):
        src = open(args[i + 1], "r", encoding="utf-8").read()
        i += 2
    elif args[i] == "-e" and i + 1 < len(args):
        expr = args[i + 1]
        i += 2
    else:
        i += 1
if src is None:
    src = sys.stdin.read()
d = json.loads(src)
if expr in ("@", "$"):
    print(json.dumps(d))
    sys.exit(0)
p = re.sub(r"^[@$]\.?", "", expr or "")
cur = [d]
for part in re.split(r"\.", p):
    if not part:
        continue
    nxt = []
    m_arr = re.match(r"^([^\[]+)\[\*\]$", part)
    if m_arr:
        k = m_arr.group(1)
        for item in cur:
            if isinstance(item, dict) and isinstance(item.get(k), list):
                nxt.extend(item[k])
    else:
        for item in cur:
            if isinstance(item, dict) and part in item:
                nxt.append(item[part])
    cur = nxt
if not cur:
    sys.exit(1)
for v in cur:
    if v is None:
        continue
    if isinstance(v, bool):
        print("true" if v else "false")
    elif isinstance(v, (dict, list)):
        print(json.dumps(v))
    else:
        print(v)
EOF_PYJF
    chmod +x "$TD/r217_mocks/jsonfilter"
  fi
  cat > "$TD/r217_lualib/cjson.lua" << 'EOF_CJSON_OTA'
local M = {}
local function skip_ws(s, i) return s:match("^%s*()", i) end
local parse_val
local function parse_str(s, i)
  local out, j = {}, i + 1
  while j <= #s do
    local c = s:sub(j, j)
    if c == '"' then return table.concat(out), j + 1 end
    if c == '\\' then j = j + 1; c = s:sub(j, j) end
    out[#out + 1] = c; j = j + 1
  end
  return nil, j
end
local function parse_arr(s, i)
  local res, j = {}, skip_ws(s, i + 1)
  if s:sub(j, j) == ']' then return res, j + 1 end
  while j <= #s do
    local v; v, j = parse_val(s, j); res[#res + 1] = v; j = skip_ws(s, j)
    if s:sub(j, j) == ']' then return res, j + 1 end
    j = skip_ws(s, j + 1)
  end
  return res, j
end
local function parse_obj(s, i)
  local res, j = {}, skip_ws(s, i + 1)
  if s:sub(j, j) == '}' then return res, j + 1 end
  while j <= #s do
    local k; k, j = parse_str(s, skip_ws(s, j)); j = skip_ws(s, j)
    j = skip_ws(s, j + 1)
    local v; v, j = parse_val(s, j); res[k] = v; j = skip_ws(s, j)
    if s:sub(j, j) == '}' then return res, j + 1 end
    j = skip_ws(s, j + 1)
  end
  return res, j
end
parse_val = function(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == '"' then return parse_str(s, i)
  elseif c == '[' then return parse_arr(s, i)
  elseif c == '{' then return parse_obj(s, i)
  elseif s:sub(i, i + 3) == "true" then return true, i + 4
  elseif s:sub(i, i + 4) == "false" then return false, i + 5
  elseif s:sub(i, i + 3) == "null" then return nil, i + 4
  else
    local num, ni = s:match("^([%-0-9.eE+]+)()", i)
    return tonumber(num), ni or (i + 1)
  end
end
function M.decode(s)
  if type(s) ~= "string" or s == "" then return nil end
  local ok, v = pcall(parse_val, s, 1)
  return ok and v or nil
end
return M
EOF_CJSON_OTA
  mkdir -p "$TD/r217_lualib/cjson"
  cp -f "$TD/r217_lualib/cjson.lua" "$TD/r217_lualib/cjson/safe.lua"
  R217_PATH="$TD/r217_mocks:$TD/mocks:$PATH"
  R217_LUA_PATH="$TD/r217_lualib/?.lua;;"

  mkdir -p "$TD/efi_yes"
  cat << 'EOF_X86_STAMP' > "$TD/x86_stamp"
OTA_GROUP=Duydoan-6.12-x86-64-Passwall
OTA_BRANCH=openwrt-25.12
OTA_STACK=x86_64
OTA_PASSWALL=true
OTA_SOURCE_SHA=1111111111111111111111111111111111111111
OTA_VERSION=2026.12.10-0000-r10-a1
EOF_X86_STAMP
  printf 'intel-corporation-n100\n' > "$TD/x86_board"
  printf 'EFI_IMAGE_PAYLOAD_111' > "$TD/www/x86-efi.img.gz"
  printf 'BIOS_IMAGE_PAYLOAD_2222' > "$TD/www/x86-bios.img.gz"
  EFI_SHA=$(sha256sum "$TD/www/x86-efi.img.gz" | awk '{print $1}')
  EFI_SZ=$(wc -c < "$TD/www/x86-efi.img.gz" | tr -d ' ')
  BIOS_SHA=$(sha256sum "$TD/www/x86-bios.img.gz" | awk '{print $1}')
  BIOS_SZ=$(wc -c < "$TD/www/x86-bios.img.gz" | tr -d ' ')
  cat << EOF > "$TD/www/ota-manifest/Duydoan-6.12-x86-64-Passwall.json"
{"v":1,"group":"Duydoan-6.12-x86-64-Passwall","version":"2026.12.19-0000-r20-a1","source_sha":"2222222222222222222222222222222222222222","tag":"tx86","profiles":{"generic":{"supported":["generic"],"image":"x86-efi.img.gz","sha256":"$EFI_SHA","size":$EFI_SZ,"url":"file://$TD/www/x86-efi.img.gz","image_efi":"x86-efi.img.gz","sha256_efi":"$EFI_SHA","size_efi":$EFI_SZ,"url_efi":"file://$TD/www/x86-efi.img.gz","image_bios":"x86-bios.img.gz","sha256_bios":"$BIOS_SHA","size_bios":$BIOS_SZ,"url_bios":"file://$TD/www/x86-bios.img.gz"}}}
EOF
  LUA_PATH="$R217_LUA_PATH" \
  DOANDUY_OTA_ROM_STAMP="$TD/x86_stamp" \
  DOANDUY_BOARD_NAME_FILE="$TD/x86_board" \
  DOANDUY_OTA_EFI_DIR="$TD/efi_yes" \
  PATH="$R217_PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/x86_efi.out"
  grep -q '"image": "x86-efi.img.gz"' "$TD/x86_efi.out"
  grep -q "\"sha256\": \"$EFI_SHA\"" "$TD/x86_efi.out"

  LUA_PATH="$R217_LUA_PATH" \
  DOANDUY_OTA_ROM_STAMP="$TD/x86_stamp" \
  DOANDUY_BOARD_NAME_FILE="$TD/x86_board" \
  DOANDUY_OTA_EFI_DIR="$TD/efi_no_such_dir" \
  PATH="$R217_PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota check > "$TD/x86_bios.out"
  grep -q '"image": "x86-bios.img.gz"' "$TD/x86_bios.out"
  grep -q "\"sha256\": \"$BIOS_SHA\"" "$TD/x86_bios.out"

  # Cross-stack upgrade_rom pre-flash backup check (with DOANDUY_OTA_SKIP_SYSUPGRADE=1)
  mkdir -p "$TD/cs_etc"
  printf "config wifi-device 'MT7981_1_1'\n\toption type 'mtwifi'\n\toption band '5g'\n" > "$TD/cs_etc/wireless"
  printf '{"orig":1}\n' > "$TD/cs_etc/doanduy_mesh_orig_wifi.json"
  cat << 'EOF_CS_ST' > "$TD/cs_stamp"
OTA_GROUP=Duydoan-Master-MediaTek-Filogic-All
OTA_VERSION=2026.12.10-0000-r1-a1
EOF_CS_ST
  printf 'wirelesstag,zx7981pd\n' > "$TD/cs_board"
  cat << EOF > "$TD/www/ota-manifest/Duydoan-Master-MediaTek-Filogic-All.json"
{"v":1,"group":"Duydoan-Master-MediaTek-Filogic-All","version":"2026.12.19-1400-r49078885648-a1","source_sha":"b502b0ccdaa04b42090b6c388032dbaa12ae29f4","tag":"t_zx","profiles":{"wirelesstag_zx7981pd":{"supported":["wirelesstag,zx7981pd"],"image":"zx.bin","sha256":"$ROM_SHA","size":$ROM_SZ,"url":"file://$TD/www/test-rom-sysupgrade.bin"}}}
EOF
  LUA_PATH="$R217_LUA_PATH" \
  DOANDUY_OTA_ROM_STAMP="$TD/cs_stamp" \
  DOANDUY_BOARD_NAME_FILE="$TD/cs_board" \
  DOANDUY_OTA_WIRELESS_CFG="$TD/cs_etc/wireless" \
  DOANDUY_OTA_TEST_APP_VER="2.9.0-r149" \
  DOANDUY_OTA_SKIP_SYSUPGRADE=1 \
  PATH="$R217_PATH" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota upgrade_rom > "$TD/cs_up.out"
  grep -q '"flashing":true' "$TD/cs_up.out"
  [ -f "$TD/cs_etc/wireless.pre_cross_stack.bak" ]
  [ -f "$TD/cs_etc/wireless.cross_stack_pending" ]
  [ ! -e "$TD/cs_etc/wireless" ]
  [ ! -e "$TD/cs_etc/doanduy_mesh_orig_wifi.json" ]

  # Mesh leaf 40-iteration wait check (poll 25 > old 20 succeeds; 40 running polls aborts cleanly!)
  (
    PATH="$R217_PATH"
    LUA_PATH="$R217_LUA_PATH"
    export PATH LUA_PATH
    sed '/^case "\${1:-}" in/,$d' luci-app-doanduy-modem/root/usr/bin/doanduy_ota > "$TD/ota_mesh_lib.sh"
    printf '{"peers":[{"ip":"192.168.1.12","tier":1}]}\n' > "$TD/auto_mesh_status.json"
    sed -i "s|/tmp/auto_mesh_status.json|$TD/auto_mesh_status.json|g" "$TD/ota_mesh_lib.sh"
    . "$TD/ota_mesh_lib.sh"
    mkdir -p "$TD/mlock"
    LOCK_DIR="$TD/mlock"; JOB_FILE="$TD/mjob.json"; DOANDUY_OTA_LEAF_APP_POLL_SLEEP=0
    acquire_lock() { return 0; }; release_lock() { return 0; }; cmd_upgrade_app() { echo '{"ok":true}'; return 0; }

    POLL_CNT_F="$TD/poll_cnt"
    echo 0 > "$POLL_CNT_F"
    DONE_AT=25
    mesh_sign_call() {
      case "$2" in
        check) echo '{"app":{"ok":true,"update_available":true},"rom":{"ok":true,"update_available":false}}' ;;
        upgrade_app) echo '{"started":true}' ;;
        status)
          c=$(cat "$POLL_CNT_F"); c=$((c + 1)); echo "$c" > "$POLL_CNT_F"
          if [ "$c" -ge "$DONE_AT" ]; then echo '{"job":{"state":"done"}}'; else echo '{"job":{"state":"installing"}}'; fi
          ;;
      esac
    }
    cmd_mesh_upgrade app >/dev/null
    [ "$(cat "$POLL_CNT_F")" -eq 25 ]

    # Now set DONE_AT=999 -> must poll exactly 40 times and return non-zero with error job state!
    echo 0 > "$POLL_CNT_F"
    DONE_AT=999
    ! cmd_mesh_upgrade app >/dev/null 2>&1
    [ "$(cat "$POLL_CNT_F")" -eq 40 ]
    grep -q '"state":"error"' "$JOB_FILE"

    # Also verify leaf job state=idle with non-empty error immediately aborts!
    echo 0 > "$POLL_CNT_F"
    mesh_sign_call() {
      case "$2" in
        check) echo '{"app":{"ok":true,"update_available":true},"rom":{"ok":true,"update_available":false}}' ;;
        upgrade_app) echo '{"started":true}' ;;
        status) c=$(cat "$POLL_CNT_F"); c=$((c + 1)); echo "$c" > "$POLL_CNT_F"; echo '{"job":{"state":"idle","error":"leaf checksum mismatch"}}' ;;
      esac
    }
    ! cmd_mesh_upgrade app >/dev/null 2>&1
    [ "$(cat "$POLL_CNT_F")" -eq 1 ]
    grep -q '"state":"error"' "$JOB_FILE"
  )
fi

# r228 CI Auto-OTA Version Resolver Tests: every push to main gets a strictly monotonic OTA release without manual Makefile bumps
grep -q 'PKG_REL="\${PKG_REL:-' .github/workflows/build-ipk.yml
grep -q 'MANIFEST_SYNCED=' .github/workflows/build-ipk.yml
if command -v python3 >/dev/null 2>&1; then
  awk '/<< .PYOTAVER./{f=1;next}/^[[:space:]]*PYOTAVER$/{f=0}f' .github/workflows/build-ipk.yml | sed 's/^          //' > "$TD/ota_ver.py"
  test -s "$TD/ota_ver.py"

  # 1) New commit, Makefile ahead of published (228 > 227) -> 228
  printf '{"pkg_ver":"2.9.0","pkg_rel":227,"source_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}\n' > "$TD/prev_mf.json"
  _r1=$(PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb PREV_MF="$TD/prev_mf.json" \
    OTA_TEST_LS_REMOTE="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa	refs/tags/v2.9.0-r227" \
    OTA_TEST_RELEASE_LIST='[{"tagName":"v2.9.0-r227","isDraft":false}]' \
    python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r1" = "228" ]

  # 2) New commit, Makefile NOT bumped (Makefile=228, published=228 on older SHA) -> auto-increments to 229
  printf '{"pkg_ver":"2.9.0","pkg_rel":228,"source_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}\n' > "$TD/prev_mf.json"
  _r2=$(PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=cccccccccccccccccccccccccccccccccccccccc PREV_MF="$TD/prev_mf.json" \
    OTA_TEST_LS_REMOTE="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb	refs/tags/v2.9.0-r228" \
    OTA_TEST_RELEASE_LIST='[{"tagName":"v2.9.0-r228","isDraft":false}]' \
    python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r2" = "229" ]

  # 3) New commit, Makefile behind multiple published tags (including annotated ^{}) -> auto-increments to 232
  printf '{"pkg_ver":"2.9.0","pkg_rel":230,"source_sha":"dddddddddddddddddddddddddddddddddddddddd"}\n' > "$TD/prev_mf.json"
  _ls3=$(printf '1111111111111111111111111111111111111111\trefs/tags/v2.9.0-r231\n2222222222222222222222222222222222222222\trefs/tags/v2.9.0-r231^{}\n')
  _r3=$(PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee PREV_MF="$TD/prev_mf.json" \
    OTA_TEST_LS_REMOTE="$_ls3" \
    OTA_TEST_RELEASE_LIST='[{"tagName":"v2.9.0-r231","isDraft":false}]' \
    python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r3" = "232" ]

  # 4) Idempotent re-run on already-published commit -> reuses 232 (no duplicate bump)
  printf '{"pkg_ver":"2.9.0","pkg_rel":232,"source_sha":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"}\n' > "$TD/prev_mf.json"
  _r4=$(PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee PREV_MF="$TD/prev_mf.json" \
    OTA_TEST_LS_REMOTE="eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee	refs/tags/v2.9.0-r232" \
    OTA_TEST_RELEASE_LIST='[{"tagName":"v2.9.0-r232","isDraft":false}]' \
    python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r4" = "232" ]

  # 5) Crash-recovery: tag v2.9.0-r232 already belongs to SOURCE_SHA while app-manifest still points to r231 -> reuses 232
  printf '{"pkg_ver":"2.9.0","pkg_rel":231,"source_sha":"2222222222222222222222222222222222222222"}\n' > "$TD/prev_mf.json"
  _r5=$(PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee PREV_MF="$TD/prev_mf.json" \
    OTA_TEST_LS_REMOTE="eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee	refs/tags/v2.9.0-r232" \
    OTA_TEST_RELEASE_LIST='[{"tagName":"v2.9.0-r232","isDraft":false}]' \
    python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r5" = "232" ]

  # 6) Major/minor PKG_VERSION bump (2.10.0, Makefile=1) starts fresh at 1 despite old 2.9.0 tags
  _r6=$(PKG_VER=2.10.0 MAKEFILE_REL=1 SOURCE_SHA=ffffffffffffffffffffffffffffffffffffffff PREV_MF="$TD/prev_mf.json" \
    OTA_TEST_LS_REMOTE="eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee	refs/tags/v2.9.0-r232" \
    OTA_TEST_RELEASE_LIST='[{"tagName":"v2.9.0-r232","isDraft":false}]' \
    python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r6" = "1" ]

  # 7) Explicit tag push: matching tag succeeds, mismatched tag fails
  _r7=$(GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v2.9.0-r228 PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    OTA_TEST_LS_REMOTE="" OTA_TEST_RELEASE_LIST="[]" python3 "$TD/ota_ver.py" 2>/dev/null)
  [ "$_r7" = "228" ]
  if GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v2.9.0-r999 PKG_VER=2.9.0 MAKEFILE_REL=228 SOURCE_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    OTA_TEST_LS_REMOTE="" OTA_TEST_RELEASE_LIST="[]" python3 "$TD/ota_ver.py" >/dev/null 2>&1; then
    echo "Expected mismatched explicit tag push to fail!" >&2
    exit 1
  fi
fi

# r235 Table C: apk --force-reinstall, post-install version verify, stale idle reject, controller skip, secret tunnel_id
grep -q 'apk add --force-reinstall' luci-app-doanduy-modem/root/usr/bin/doanduy_pkg_helper.sh
grep -q 'version_mismatch' luci-app-doanduy-modem/root/usr/bin/doanduy_ota
grep -q '_saw_busy' luci-app-doanduy-modem/root/usr/bin/doanduy_ota
grep -q 'DOANDUY_OTA_SKIP_CONTROLLER' luci-app-doanduy-modem/root/usr/bin/doanduy_ota
grep -q '4194304' luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
grep -q 'etc/dropbear/duytv_tunnel_id' luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup
grep -q '\*tunnel_id\*' luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup
grep -q 'Ed25519PublicKey' .github/workflows/build-ipk.yml
grep -q 'detect_app_info' luci-app-doanduy-modem/root/usr/bin/doanduy_ota
grep -q 'Missing luci-app-doanduy-modem/root/etc/doanduy/ota.pub' .github/workflows/build-ipk.yml

# r235 behavioral: post-install version verification via detect_app_info (mismatch -> error, match -> done)
(
  _b9=$(mktemp -d)
  mkdir -p "$_b9/bin" "$_b9/state" "$_b9/etc" "$_b9/pkg"
  printf 'dummy-apk-payload\n' > "$_b9/pkg/luci-app-doanduy-modem-2.9.0-r235.apk"
  _b9_sha=$(sha256sum "$_b9/pkg/luci-app-doanduy-modem-2.9.0-r235.apk" | awk '{print $1}')
  _b9_sz=$(wc -c < "$_b9/pkg/luci-app-doanduy-modem-2.9.0-r235.apk" | tr -dc '0-9')
  printf '{"version":"2.9.0-r235","tag":"v2.9.0-r235","latest":"2.9.0-r235","apk":{"url":"file://%s/pkg/luci-app-doanduy-modem-2.9.0-r235.apk","file":"luci-app-doanduy-modem-2.9.0-r235.apk","sha256":"%s","size":%s}}\n' "$_b9" "$_b9_sha" "$_b9_sz" > "$_b9/latest.json"
  cat > "$_b9/bin/jsonfilter" << 'EOF_JF9'
#!/usr/bin/env python3
import json, sys
src, expr = None, None
a = sys.argv[1:]
i = 0
while i < len(a):
    if a[i] == "-i" and i + 1 < len(a): src = open(a[i+1], encoding="utf-8").read(); i += 2
    elif a[i] == "-e" and i + 1 < len(a): expr = a[i+1]; i += 2
    else: i += 1
if src is None: src = sys.stdin.read()
try: obj = json.loads(src)
except Exception: sys.exit(1)
if not expr or not expr.startswith("@."): sys.exit(1)
cur = obj
for part in expr[2:].split("."):
    if isinstance(cur, dict) and part in cur: cur = cur[part]
    else: sys.exit(1)
if isinstance(cur, bool): print("true" if cur else "false")
elif isinstance(cur, (dict, list)): print(json.dumps(cur))
else: print(cur)
EOF_JF9
  cat > "$_b9/bin/apk" << 'EOF_APK'
#!/bin/sh
if [ "$1" = "list" ] && [ "$2" = "-I" ]; then
  cat "${MOCK_APK_VER_FILE}" 2>/dev/null || true
fi
exit 0
EOF_APK
  cat > "$_b9/bin/curl" << 'EOF_CURL'
#!/bin/sh
out=""; src=""; prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then out="$a"; prev=""; continue; fi
  case "$a" in
    -o) prev="-o" ;;
    --connect-timeout|--max-time|--retry|--retry-delay|-C) prev="$a" ;;
    file://*) src="${a#file://}" ;;
    *) prev="" ;;
  esac
done
[ -n "$out" ] && [ -n "$src" ] && [ -f "$src" ] && cp -f "$src" "$out"
EOF_CURL
  cat > "$_b9/bin/doanduy_pkg_helper.sh" << 'EOF_PKGH'
#!/bin/sh
[ "$1" = "manager" ] && { echo apk; exit 0; }
if [ "$1" = "install" ]; then
  [ -n "${MOCK_INSTALL_WRITE_VER:-}" ] && printf 'luci-app-doanduy-modem-%s noarch\n' "$MOCK_INSTALL_WRITE_VER" > "$MOCK_APK_VER_FILE"
  exit 0
fi
exit 1
EOF_PKGH
  chmod 755 "$_b9/bin/jsonfilter" "$_b9/bin/apk" "$_b9/bin/curl" "$_b9/bin/doanduy_pkg_helper.sh"
  printf 'luci-app-doanduy-modem-2.9.0-r234 noarch\n' > "$_b9/apk_ver"
  sed "s|/usr/bin/doanduy_pkg_helper.sh|$_b9/bin/doanduy_pkg_helper.sh|g" luci-app-doanduy-modem/root/usr/bin/doanduy_ota > "$_b9/ota.sh"
  chmod 755 "$_b9/ota.sh"
  # Case A: install exits 0 but version stays r234 -> MUST fail with version_mismatch
  if MOCK_APK_VER_FILE="$_b9/apk_ver" DOANDUY_OTA_SKIP_USIGN=1 DOANDUY_OTA_SKIP_SPACE_CHECK=1 DOANDUY_OTA_STATE_FILE="$_b9/state/s.json" DOANDUY_OTA_JOB_FILE="$_b9/state/j.json" DOANDUY_OTA_LOCK_FILE="$_b9/state/l" DOANDUY_OTA_TEST_PKG_MGR=apk DOANDUY_APP_MANIFEST_URL="file://$_b9/latest.json" PATH="$_b9/bin:$PATH" DOANDUY_OTA_TEST_APP_VER="" busybox ash "$_b9/ota.sh" upgrade_app > "$_b9/a.out" 2>&1; then
    echo "r235 FAIL: version_mismatch did not fail!" >&2; exit 1
  fi
  grep -q 'version_mismatch' "$_b9/a.out" || { echo "r235 FAIL: missing version_mismatch json: $(cat "$_b9/a.out")" >&2; exit 1; }
  grep -q '"state":"error"' "$_b9/state/j.json" || { echo "r235 FAIL: job state not error" >&2; exit 1; }
  # Case B: install updates version to r235 -> MUST succeed & mark done
  printf 'luci-app-doanduy-modem-2.9.0-r234 noarch\n' > "$_b9/apk_ver"
  MOCK_APK_VER_FILE="$_b9/apk_ver" MOCK_INSTALL_WRITE_VER="2.9.0-r235" DOANDUY_OTA_SKIP_USIGN=1 DOANDUY_OTA_SKIP_SPACE_CHECK=1 DOANDUY_OTA_STATE_FILE="$_b9/state/s.json" DOANDUY_OTA_JOB_FILE="$_b9/state/j.json" DOANDUY_OTA_LOCK_FILE="$_b9/state/l" DOANDUY_OTA_TEST_PKG_MGR=apk DOANDUY_APP_MANIFEST_URL="file://$_b9/latest.json" PATH="$_b9/bin:$PATH" DOANDUY_OTA_TEST_APP_VER="" busybox ash "$_b9/ota.sh" upgrade_app > "$_b9/b.out" 2>&1 || { echo "r235 FAIL: matching version failed: $(cat "$_b9/b.out")" >&2; exit 1; }
  grep -q '"ok":true' "$_b9/b.out" || { echo "r235 FAIL: ok!=true" >&2; exit 1; }
  grep -q '"state":"done"' "$_b9/state/j.json" || { echo "r235 FAIL: job state not done" >&2; exit 1; }
  rm -rf "$_b9"
)

# r236: 6 behavioral tests for async sysupgrade(0) handoff, stage2 active hold, failure cleanup, lock rejection & cross-stack restore
(
  _r236=$(mktemp -d "${TMPDIR:-/tmp}/dd_ota_r236.XXXXXX")
  trap 'rm -rf "$_r236"' EXIT INT TERM
  mkdir -p "$_r236/bin" "$_r236/state" "$_r236/tmp"
  _img_src="$_r236/fw.bin"
  printf 'DOANDUY_R236_TEST_IMAGE_PAYLOAD_1234567890' > "$_img_src"
  _img_sha=$(sha256sum "$_img_src" | awk '{print $1}')
  _img_sz=$(wc -c < "$_img_src" | tr -dc '0-9')
  cat > "$_r236/state/s.json" << EOF_R236_S
{"app":{"update_available":false},"rom":{"ok":true,"update_available":true,"can_auto":true,"url":"file://$_img_src","sha256":"$_img_sha","size":$_img_sz,"image":"test.bin","current_version":"2026.12.14","latest_version":"2026.12.28","group":"Duydoan-6.12-FullNSS-IPQ60xx-Passwall","tag":"t"}}
EOF_R236_S
  cat > "$_r236/bin/jsonfilter" << 'EOF_JF'
#!/bin/sh
_file="" _expr=""
while [ $# -gt 0 ]; do
  case "$1" in
    -i) _file="$2"; shift 2 ;;
    -e) _expr="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "${_MOCK_STATE_JSON:-}" ] && _file="$_MOCK_STATE_JSON"
[ -f "$_file" ] || exit 1
python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
e = sys.argv[2].lstrip("@.")
for p in e.split("."):
    if isinstance(d, dict) and p in d:
        d = d[p]
    else:
        sys.exit(1)
if isinstance(d, bool): print("true" if d else "false")
else: print(d)
' "$_file" "$_expr"
EOF_JF
  cat > "$_r236/bin/curl" << 'EOF_CURL'
#!/bin/sh
out="" src=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    file://*) src="${1#file://}"; shift ;;
    *) shift ;;
  esac
done
[ -n "$out" ] && [ -n "$src" ] && [ -f "$src" ] && cp -f "$src" "$out"
EOF_CURL
  cat > "$_r236/bin/sysupgrade" << 'EOF_SU'
#!/bin/sh
if [ "${1:-}" = "-T" ]; then exit 0; fi
printf '%s\n' "$1" > "$MOCK_FW_PATH_OUT"
[ -n "${MOCK_SU_RC:-}" ] && exit "$MOCK_SU_RC"
exit 0
EOF_SU
  chmod 755 "$_r236/bin/jsonfilter" "$_r236/bin/curl" "$_r236/bin/sysupgrade"
  # Patch cmd_check & ram_info cleanly in temp copy so upgrade_rom reads our controlled state JSON and uses $_r236/tmp
  sed -e 's|cmd_check >/dev/null|true|g' \
      -e 's|mktemp /tmp/dd_ota_XXXXXX|mktemp '"$_r236"'/tmp/dd_ota_XXXXXX|g' \
      -e 's|TMP_FREE_KB=0|TMP_FREE_KB=999999|g' \
      -e 's|MEM_AVAIL_KB=0|MEM_AVAIL_KB=999999|g' \
      -e 's|/etc/init.d/cloud_cam_nvr|'"$_r236"'/bin/mock_nvr|g' \
      -e 's|pgrep -f cloud_cam_recorder_daemon|test -f '"$_r236"'/nvr_running|g' \
      -e 's|sysupgrade "$fw_path"|'"$_r236"'/bin/sysupgrade "$fw_path"|g' \
      -e 's|sysupgrade -T "$fw_path"|'"$_r236"'/bin/sysupgrade -T "$fw_path"|g' \
      luci-app-doanduy-modem/root/usr/bin/doanduy_ota > "$_r236/ota.sh"
  cat > "$_r236/bin/mock_nvr" << EOF_NVR
#!/bin/sh
echo "\$1" >> "$_r236/nvr.log"
exit 0
EOF_NVR
  chmod 755 "$_r236/ota.sh" "$_r236/bin/mock_nvr"

  # Test 1 & 6: Async sysupgrade(0) exits immediately, parent exits immediately; consumer reads image intact after 1s & during hold
  rm -f "$_r236/fw_path" "$_r236/state/l" "$_r236/state/j.json" "$_r236/stage2_active"
  rm -rf "$_r236/state/l.d"
  : > "$_r236/stage2_active"
  MOCK_FW_PATH_OUT="$_r236/fw_path" DOANDUY_OTA_SKIP_USIGN=1 DOANDUY_OTA_PRE_SYSUP_SLEEP=0 DOANDUY_OTA_STAGE2_HOLD_SEC=2 DOANDUY_OTA_STAGE2_POLL_SEC=1 DOANDUY_OTA_STAGE2_MAX_WAIT_SEC=3 DOANDUY_OTA_STAGE2_ACTIVE_FILE="$_r236/stage2_active" DOANDUY_OTA_SYSUP_RUN_LOG="$_r236/sysup.log" DOANDUY_OTA_STATE_FILE="$_r236/state/s.json" DOANDUY_OTA_JOB_FILE="$_r236/state/j.json" DOANDUY_OTA_LOCK_FILE="$_r236/state/l" DOANDUY_OTA_LOCK_DIR="$_r236/state/l.d" PATH="$_r236/bin:$PATH" busybox ash "$_r236/ota.sh" upgrade_rom > "$_r236/t1.out" 2>&1 || { echo "r236 OTA T1 FAIL: $(cat "$_r236/t1.out")" >&2; exit 1; }
  sleep 1
  _captured_fw=$(cat "$_r236/fw_path" 2>/dev/null || true)
  [ -n "$_captured_fw" ] && [ -f "$_captured_fw" ] || { echo "r236 OTA T1 FAIL: firmware deleted early after async sysupgrade(0)!" >&2; exit 1; }
  [ "$(sha256sum "$_captured_fw" | awk '{print $1}')" = "$_img_sha" ] || { echo "r236 OTA T1 FAIL: sha mismatch!" >&2; exit 1; }
  grep -q '"state":"flashing"' "$_r236/state/j.json" || { echo "r236 OTA T1 FAIL: job_state not flashing!" >&2; exit 1; }

  # Test 2: stage2 remains active BEYOND both 2s hold AND 3s max -> firmware, lock & PID MUST still remain intact!
  sleep 4
  [ -f "$_captured_fw" ] || { echo "r236 OTA T2 FAIL: firmware deleted while stage2 still active past MAX_WAIT_SEC!" >&2; exit 1; }
  # Unknown state (rc=2) MUST also keep firmware & lock intact!
  : > "$_r236/stage2_active.unknown"
  rm -f "$_r236/stage2_active"
  sleep 2
  [ -f "$_captured_fw" ] || { echo "r236 OTA T2u FAIL: firmware deleted while stage2 state=unknown!" >&2; exit 1; }

  # Test 4: REAL concurrent 2nd doanduy_ota upgrade_rom invocation -> MUST be rejected with ota_locked!
  if MOCK_FW_PATH_OUT="$_r236/fw_path2" DOANDUY_OTA_SKIP_USIGN=1 DOANDUY_OTA_PRE_SYSUP_SLEEP=0 DOANDUY_OTA_LOCK_TRIES=1 DOANDUY_OTA_STATE_FILE="$_r236/state/s.json" DOANDUY_OTA_JOB_FILE="$_r236/state/j.json" DOANDUY_OTA_LOCK_FILE="$_r236/state/l" DOANDUY_OTA_LOCK_DIR="$_r236/state/l.d" PATH="$_r236/bin:$PATH" busybox ash "$_r236/ota.sh" upgrade_rom > "$_r236/t4.out" 2>&1; then
    echo "r236 OTA T4 FAIL: concurrent 2nd upgrade_rom was NOT rejected!" >&2; exit 1
  fi
  grep -q 'ota_locked' "$_r236/t4.out" || { echo "r236 OTA T4 FAIL: missing ota_locked in $(cat "$_r236/t4.out")" >&2; exit 1; }
  [ -f "$_r236/state/l.d/pid" ] && kill -0 "$(cat "$_r236/state/l.d/pid")" 2>/dev/null || { echo "r236 OTA T4 FAIL: lock pid missing/dead while stage2 active!" >&2; exit 1; }

  # Clear stage2_active.unknown -> worker confirms stage2 exited (rc=1) without reboot -> cleans up & marks error
  rm -f "$_r236/stage2_active.unknown"
  sleep 2
  [ ! -f "$_captured_fw" ] || { echo "r236 OTA T2b FAIL: stale firmware not cleaned after confirmed stage2 exit!" >&2; exit 1; }
  grep -q '"state":"error"' "$_r236/state/j.json" || { echo "r236 OTA T2b FAIL: job_state not error after dead stage2!" >&2; exit 1; }

  # Test 3 & 5: Non-zero sysupgrade failure -> cleanup immediately, restore NVR, restore cross-stack wireless backup
  rm -f "$_r236/fw_path" "$_r236/nvr.log" "$_r236/state/j.json"
  : > "$_r236/nvr_running"
  printf "config wifi-device 'radio0'\n\toption type 'mtwifi'\n" > "$_r236/wireless"
  printf '{"app":{"update_available":false},"rom":{"ok":true,"update_available":true,"can_auto":true,"url":"file://%s","sha256":"%s","size":%s,"image":"Master-test.bin","current_version":"2026.12.14","latest_version":"2026.12.28","group":"Master-K6.18","tag":"Master-K6.18"}}\n' "$_img_src" "$_img_sha" "$_img_sz" > "$_r236/state/s_cs.json"
  MOCK_FW_PATH_OUT="$_r236/fw_path" MOCK_SU_RC=1 DOANDUY_OTA_WIRELESS_CFG="$_r236/wireless" DOANDUY_OTA_SKIP_USIGN=1 DOANDUY_OTA_PRE_SYSUP_SLEEP=0 DOANDUY_OTA_SYSUP_RUN_LOG="$_r236/sysup.log" DOANDUY_OTA_STATE_FILE="$_r236/state/s_cs.json" DOANDUY_OTA_JOB_FILE="$_r236/state/j.json" DOANDUY_OTA_LOCK_FILE="$_r236/state/l" DOANDUY_OTA_LOCK_DIR="$_r236/state/l.d" PATH="$_r236/bin:$PATH" busybox ash "$_r236/ota.sh" upgrade_rom > "$_r236/t3.out" 2>&1 || { echo "r236 OTA T3 FAIL: $(cat "$_r236/t3.out")" >&2; exit 1; }
  sleep 1
  _fail_fw=$(cat "$_r236/fw_path" 2>/dev/null || true)
  [ -n "$_fail_fw" ] && [ ! -f "$_fail_fw" ] || { echo "r236 OTA T3 FAIL: failed sysupgrade did not delete fw_path!" >&2; exit 1; }
  grep -q '"state":"error"' "$_r236/state/j.json" || { echo "r236 OTA T3 FAIL: job_state not error on rc=1!" >&2; exit 1; }
  grep -q 'start' "$_r236/nvr.log" || { echo "r236 OTA T3 FAIL: NVR not restarted on rc=1!" >&2; exit 1; }
  grep -q "option type 'mtwifi'" "$_r236/wireless" || { echo "r236 OTA T5 FAIL: cross-stack wireless backup not restored!" >&2; exit 1; }
  [ ! -e "$_r236/wireless.cross_stack_pending" ] || { echo "r236 OTA T5 FAIL: cross_stack_pending not removed!" >&2; exit 1; }
  rm -rf "$_r236"
)

# v3.0.0-r7: previewProfile dry-run (0 writes, 0 secret leaks) + preflightRom offline guard
(
  set -eu
  _pv=$(mktemp -d /tmp/dd_pv_test.XXXXXX)
  trap 'rm -rf "$_pv"' EXIT
  mkdir -p "$_pv/src/etc/config" "$_pv/dst/etc/config" "$_pv/run" "$_pv/ov" "$_pv/efi"
  printf 'SUPER_SECRET_BOT_TOKEN_999\n' > "$_pv/src/etc/config/cctv_bot"
  printf '65\n' > "$_pv/src/etc/config/adshield_status"
  printf '1\n' > "$_pv/src/etc/config/adshield_family"
  printf '65\n' > "$_pv/dst/etc/config/adshield_status"
  printf '0\n' > "$_pv/dst/etc/config/adshield_family"
  _ex=$(DOANDUY_BACKUP_ROOT="$_pv/src" DOANDUY_PROFILE_RUN_DIR="$_pv/run" sh luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup export_b64)
  _b64=$(printf '%s' "$_ex" | sed -n 's/.*"b64":"\([^"]*\)".*/\1/p')
  _pv_out=$(printf '%s' "$_b64" | DOANDUY_BACKUP_ROOT="$_pv/dst" DOANDUY_PROFILE_RUN_DIR="$_pv/run" sh luci-app-doanduy-modem/root/usr/bin/doanduy_profile_backup preview_b64)
  printf '%s' "$_pv_out" | grep -q '"ok":true'
  printf '%s' "$_pv_out" | grep -q '"total":3'
  printf '%s' "$_pv_out" | grep -q '"new_count":1'
  printf '%s' "$_pv_out" | grep -q '"modified_count":1'
  printf '%s' "$_pv_out" | grep -q '"unchanged_count":1'
  printf '%s' "$_pv_out" | grep -q '"preserves_network_wireless_firewall":true'
  # Secret value must NEVER leak and dst must remain untouched!
  { _ng_rc=0; printf '%s' "$_pv_out" | grep -q 'SUPER_SECRET_BOT_TOKEN_999' || _ng_rc=$?; [ "$_ng_rc" -eq 1 ]; }
  [ ! -e "$_pv/dst/etc/config/cctv_bot" ]
  [ "$(cat "$_pv/dst/etc/config/adshield_family")" = "0" ]

  # preflight_rom offline checks: custom_rom_protected + overlay_readonly + ready:true + ota_locked + cross_stack + insufficient_tmp_or_ram + cache_age_sec
  printf 'OTA_GROUP=Duydoan-6.12-FullNSS-IPQ60xx\nOTA_VERSION=2026.12.28\nOTA_CUSTOM_PROFILE=1\n' > "$_pv/stamp_c"
  printf 'OTA_GROUP=Duydoan-6.12-FullNSS-IPQ60xx\nOTA_VERSION=2026.12.28\nOTA_CUSTOM_PROFILE=0\n' > "$_pv/stamp_ok"
  printf 'overlay /overlay overlay ro,noatime 0 0\n' > "$_pv/mounts_ro"
  printf 'overlay /overlay overlay rw,noatime 0 0\n' > "$_pv/mounts_rw"
  printf 'jdcloud,re-cs-02\n' > "$_pv/board"
  _now_ts=$(date +%s)
  printf '{"checked_at":%d,"rom":{"size":1048576,"group":"Duydoan-6.12-HNAT-WED-MT7981"}}\n' "$((_now_ts - 120))" > "$_pv/state_age.json"
  printf '{}' > "$_pv/state_empty.json"
  mkdir -p "$_pv/ov" "$_pv/efi"
  _pf_bad=$(DOANDUY_OTA_ROM_STAMP="$_pv/stamp_c" DOANDUY_OTA_ETC_STAMP="$_pv/none" DOANDUY_BOARD_NAME_FILE="$_pv/board" DOANDUY_OTA_STATE_FILE="$_pv/state_empty.json" DOANDUY_OTA_LOCK_DIR="$_pv/lk" DOANDUY_OTA_LOCK_FILE="$_pv/lk.f" DOANDUY_OTA_OVERLAY_DIR="$_pv/ov" DOANDUY_OTA_MOUNTS_FILE="$_pv/mounts_ro" DOANDUY_OTA_EFI_DIR="$_pv/efi" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota preflight_rom)
  printf '%s' "$_pf_bad" | grep -q '"ok":true'
  printf '%s' "$_pf_bad" | grep -q '"preflight_only":true'
  printf '%s' "$_pf_bad" | grep -q '"cache_age_sec":-1'
  printf '%s' "$_pf_bad" | grep -q '"ready":false'
  printf '%s' "$_pf_bad" | grep -q '"layout":"x86_efi"'
  printf '%s' "$_pf_bad" | grep -q 'custom_rom_protected'
  printf '%s' "$_pf_bad" | grep -q 'overlay_readonly'

  # ready:true + cache_age_sec + cross_stack detection (provide minimal jsonfilter shim when host lacks OpenWrt jsonfilter)
  _pf_path="$PATH"
  if ! command -v jsonfilter >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
    mkdir -p "$_pv/jfbin"
    cat << 'JFEOF' > "$_pv/jfbin/jsonfilter"
#!/bin/sh
_f="" _e=""
while [ $# -gt 0 ]; do
  case "$1" in
    -i) _f="$2"; shift 2 ;;
    -e) _e="$2"; shift 2 ;;
    *) shift ;;
  esac
done
python3 - "$_f" "$_e" << 'PYJF'
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    sys.exit(1)
cur = d
for part in sys.argv[2].lstrip("@.").split("."):
    if isinstance(cur, dict) and part in cur:
        cur = cur[part]
    else:
        sys.exit(1)
if cur is not None:
    print(cur)
PYJF
JFEOF
    chmod 755 "$_pv/jfbin/jsonfilter"
    _pf_path="$_pv/jfbin:$PATH"
  fi
  printf "config wifi-device 'radio0'\n\toption type 'mac80211'\n" > "$_pv/w_mac80211"
  _pf_ok=$(PATH="$_pf_path" DOANDUY_OTA_ROM_STAMP="$_pv/stamp_ok" DOANDUY_OTA_ETC_STAMP="$_pv/none" DOANDUY_BOARD_NAME_FILE="$_pv/board" DOANDUY_OTA_STATE_FILE="$_pv/state_age.json" DOANDUY_OTA_LOCK_DIR="$_pv/lk_ok" DOANDUY_OTA_LOCK_FILE="$_pv/lk_ok.f" DOANDUY_OTA_OVERLAY_DIR="$_pv/ov" DOANDUY_OTA_MOUNTS_FILE="$_pv/mounts_rw" DOANDUY_OTA_EFI_DIR="$_pv/no_efi" DOANDUY_OTA_CMDLINE_FILE="$_pv/none" DOANDUY_OTA_EMMC_SCRIPT="$_pv/none" DOANDUY_OTA_MMC_DEV="$_pv/none" DOANDUY_OTA_WIRELESS_CFG="$_pv/w_mac80211" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota preflight_rom)
  printf '%s' "$_pf_ok" | grep -q '"preflight_only":true'
  printf '%s' "$_pf_ok" | grep -q '"ready":true'
  printf '%s' "$_pf_ok" | grep -q '"cross_stack":"mac80211 -> mt_wifi"'
  printf '%s' "$_pf_ok" | grep -Eq '"cache_age_sec":1[0-9]{2}'
  # ota_locked via active lock dir pid
  mkdir -p "$_pv/lk_busy"
  printf '%s\n' "$$" > "$_pv/lk_busy/pid"
  _pf_lk=$(PATH="$_pf_path" DOANDUY_OTA_ROM_STAMP="$_pv/stamp_ok" DOANDUY_OTA_ETC_STAMP="$_pv/none" DOANDUY_BOARD_NAME_FILE="$_pv/board" DOANDUY_OTA_STATE_FILE="$_pv/state_empty.json" DOANDUY_OTA_LOCK_DIR="$_pv/lk_busy" DOANDUY_OTA_LOCK_FILE="$_pv/lk_busy.f" DOANDUY_OTA_OVERLAY_DIR="$_pv/ov" DOANDUY_OTA_MOUNTS_FILE="$_pv/mounts_rw" DOANDUY_OTA_EFI_DIR="$_pv/no_efi" DOANDUY_OTA_CMDLINE_FILE="$_pv/none" DOANDUY_OTA_EMMC_SCRIPT="$_pv/none" DOANDUY_OTA_MMC_DEV="$_pv/none" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota preflight_rom)
  printf '%s' "$_pf_lk" | grep -q '"ota_locked":true'
  printf '%s' "$_pf_lk" | grep -q 'ota_locked'
  # insufficient_tmp_or_ram via oversized ROM size
  printf '{"checked_at":%d,"rom":{"size":999999999999}}\n' "$_now_ts" > "$_pv/state_huge.json"
  _pf_big=$(PATH="$_pf_path" DOANDUY_OTA_ROM_STAMP="$_pv/stamp_ok" DOANDUY_OTA_ETC_STAMP="$_pv/none" DOANDUY_BOARD_NAME_FILE="$_pv/board" DOANDUY_OTA_STATE_FILE="$_pv/state_huge.json" DOANDUY_OTA_LOCK_DIR="$_pv/lk_ok2" DOANDUY_OTA_LOCK_FILE="$_pv/lk_ok2.f" DOANDUY_OTA_OVERLAY_DIR="$_pv/ov" DOANDUY_OTA_MOUNTS_FILE="$_pv/mounts_rw" DOANDUY_OTA_EFI_DIR="$_pv/no_efi" DOANDUY_OTA_CMDLINE_FILE="$_pv/none" DOANDUY_OTA_EMMC_SCRIPT="$_pv/none" DOANDUY_OTA_MMC_DEV="$_pv/none" sh luci-app-doanduy-modem/root/usr/bin/doanduy_ota preflight_rom)
  printf '%s' "$_pf_big" | grep -q 'insufficient_tmp_or_ram'

  # Verify RPCD advertises preflightRom & previewProfile and ACL separates admin-only previewProfile
  sh luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota list | grep -q '"preflightRom"'
  sh luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota list | grep -q '"previewProfile"'
  if command -v node >/dev/null 2>&1; then
    node -e 'const fs=require("fs");const a=JSON.parse(fs.readFileSync("luci-app-doanduy-modem/root/usr/share/rpcd/acl.d/luci-app-doanduy-modem.json","utf8"));if(a["luci-app-doanduy-modem"].write.ubus["doanduy.ota"].includes("previewProfile"))process.exit(1);if(!a["luci-app-doanduy-modem-admin"].write.ubus["doanduy.ota"].includes("previewProfile"))process.exit(1);if(!a["luci-app-doanduy-modem"].read.ubus["doanduy.ota"].includes("preflightRom"))process.exit(1);'
  fi
)

echo "PASS: 09-ota static + mock checksum, CGI LAN guard, mesh_probe IFF_UP, profile_backup bomb/0600/preview, preflight_rom, inherited flock guard, x86 EFI/BIOS selection, cross-stack Wi-Fi guard, 40-iter mesh leaf wait, CI auto-OTA versioning & r236 async sysupgrade handoff (6/6) passed."
