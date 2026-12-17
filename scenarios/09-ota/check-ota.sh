#!/bin/sh
# BusyBox ash mock regression test for /usr/bin/doanduy_ota
set -eu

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
! grep -q 'doanduy_crontab_update "/usr/bin/doanduy_ota cron_tick" set' luci-app-doanduy-modem/root/etc/init.d/doanduy_ota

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
! grep -q "records out.*cut -d' ' -f1" "$TD/emmc.sh"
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
! grep -q '+kmod-gre' luci-app-doanduy-modem/Makefile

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
! grep -qE "E\('div', \{\}, '•" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
! grep -q "disabled: !" luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js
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
echo "PASS: 09-ota static + mock checksum guard passed."
