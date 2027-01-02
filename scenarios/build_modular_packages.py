#!/usr/bin/env python3
"""Stage and package DoanDuy v3.0.0 Mesh-First modular .ipk & .apk suites.

Single source of truth: scenarios/package_modules.json
Produces:
  - 9 modular packages (doanduy-modem-common, luci-app-doanduy-{mesh,dialer,sms,rf,mwan,adshield,smarthome,sentinel})
  - 1 meta-package (luci-app-doanduy-modem-meta) OR backward-compatible full 1-file bundle
  - modular_manifest.json with per-package sha256, size, depends, conflicts
"""
import argparse
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PKG_DIR = ROOT / "luci-app-doanduy-modem"
MANIFEST_PATH = ROOT / "scenarios" / "package_modules.json"

ACL_OBJECT_OWNER = {
    "doanduy.mesh": "mesh",
    "doanduy.opt": "mesh",
    "doanduy.ota": "mesh",
    "doanduy.mwan": "mwan",
    "luci.sms-status": ("sms", "rf"),
    "doanduy.sim": "sms",
    "doanduy.rf": "rf",
    "modem_ctrl": "rf",
    "doanduy.adshield": "adshield",
    "doanduy.smarthome": "smarthome",
    "doanduy.remote": "sentinel",
    "doanduy.vault": "sentinel",
}

ACL_UCI_OWNER = {
    "network": "mesh",
    "system": "mesh",
    "firewall": "mesh",
    "dhcp": "mesh",
    "wireless": "mesh",
    "doanduy": "mesh",
    "doanduy_mesh": "mesh",
    "doanduy_access": "mesh",
    "doanduy_ota": "mesh",
    "doanduy_mwan": "mwan",
    "doanduy_smarthome": "smarthome",
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def extract_wwan_net_hotplug() -> str:
    src = (PKG_DIR / "root/etc/uci-defaults/99-luci-app-doanduy-modem").read_text(encoding="utf-8")
    m = re.search(
        r"cat << 'HP_EOF' > /etc/hotplug\.d/net/99_wwan_net\.sh\n(.*?\n)HP_EOF\n",
        src,
        re.S,
    )
    if not m:
        raise RuntimeError("Could not extract 99_wwan_net.sh from 99-luci-app-doanduy-modem")
    return m.group(1)


def extract_button_sync_block() -> str:
    src = (PKG_DIR / "root/etc/uci-defaults/99-luci-app-doanduy-modem").read_text(encoding="utf-8")
    m = re.search(
        r"(mkdir -p /etc/rc\.button\ncat << 'BTN_WPS_EOF'.*?chmod \+x /etc/rc\.button/rfkill\n)",
        src,
        re.S,
    )
    if not m:
        raise RuntimeError("Could not extract wps/rfkill button sync block")
    return m.group(1)


def build_module_acl(short: str) -> dict | None:
    canon = json.loads((PKG_DIR / "root/usr/share/rpcd/acl.d/luci-app-doanduy-modem.json").read_text(encoding="utf-8"))
    user_src = canon.get("luci-app-doanduy-modem", {})
    admin_src = canon.get("luci-app-doanduy-modem-admin", {})

    def slice_section(sec: dict, is_mesh: bool) -> dict:
        out = {}
        ubus_out = {}
        for obj, methods in (sec.get("ubus") or {}).items():
            owner = ACL_OBJECT_OWNER.get(obj)
            owners = owner if isinstance(owner, tuple) else ((owner,) if owner is not None else ())
            if short in owners:
                ubus_out[obj] = list(methods)
            elif is_mesh and not owners:
                # network.interface, uci
                ubus_out[obj] = list(methods)
        if ubus_out:
            out["ubus"] = ubus_out
        uci_out = []
        for cfg in (sec.get("uci") or []):
            owner = ACL_UCI_OWNER.get(cfg, "mesh")
            if owner == short:
                uci_out.append(cfg)
        if uci_out:
            out["uci"] = uci_out
        return out

    is_mesh = (short == "mesh")
    pkg_name = f"luci-app-doanduy-{short}"
    doc = {}
    u_r = slice_section(user_src.get("read") or {}, is_mesh)
    u_w = slice_section(user_src.get("write") or {}, is_mesh)
    if u_r or u_w:
        entry = {"description": f"Grant access to DoanDuy module {short}"}
        if u_r:
            entry["read"] = u_r
        if u_w:
            entry["write"] = u_w
        doc[pkg_name] = entry
    a_r = slice_section(admin_src.get("read") or {}, is_mesh)
    a_w = slice_section(admin_src.get("write") or {}, is_mesh)
    if a_r or a_w:
        entry = {"description": f"Grant admin access to DoanDuy module {short}"}
        if a_r:
            entry["read"] = a_r
        if a_w:
            entry["write"] = a_w
        doc[f"{pkg_name}-admin"] = entry
    return doc if doc else None


def build_mesh_menu() -> dict:
    return {
        "admin/modem": {
            "title": "Auto-Mesh & 5G",
            "order": 18,
            "action": {"type": "firstchild"},
            "depends": {"acl": ["luci-app-doanduy-mesh"]},
        },
        "admin/modem/control": {
            "title": "Quản Trị Mesh & Tiện Ích",
            "order": 1,
            "action": {"type": "view", "path": "modem/control"},
            "depends": {"acl": ["luci-app-doanduy-mesh"]},
        },
    }


def build_uci_default(short: str) -> str:
    header = (
        "#!/bin/sh\n"
        "case \"${file:-${script:-$0}}\" in *.apk-new|*.pre-upgrade.bak) return 0 2>/dev/null || exit 0 ;; esac\n"
        "[ \"${IPKG_NO_SCRIPT:-0}\" = \"1\" ] && { return 0 2>/dev/null || exit 0; }\n"
        "[ -n \"${IPKG_INSTROOT:-}\" ] && { return 0 2>/dev/null || exit 0; }\n"
        "[ -n \"${APK_INSTALL_ROOT:-}\" ] && { return 0 2>/dev/null || exit 0; }\n"
        "[ -r /usr/lib/doanduy_uci_tx.sh ] && . /usr/lib/doanduy_uci_tx.sh 2>/dev/null || true\n"
    )
    if short == "common":
        return header + (
            "chmod +x /usr/bin/modem_lock_run /usr/bin/doanduy-modem-port /usr/bin/read_pcie_sms.lua /usr/bin/restart_wwan "
            "/etc/hotplug.d/tty/98-doanduy-modem-unpark 2>/dev/null || true\n"
            "chmod 644 /usr/lib/doanduy_modem_*.sh /usr/lib/doanduy_dialer_stash.sh 2>/dev/null || true\n"
            "if [ ! -f /lib/netifd/proto/duydoan5g.sh ] && [ -r /usr/lib/doanduy_dialer_stash.sh ]; then\n"
            "  ( . /usr/lib/doanduy_dialer_stash.sh; for _pf in $(uci -q show network 2>/dev/null | sed -n \"s/^network\\.\\([^.=]*\\)\\.proto='duydoan5g'$/\\1/p\"); do command -v dd_dialer_park_iface >/dev/null 2>&1 && DOANDUY_STASH_NO_RELOAD=1 dd_dialer_park_iface \"$_pf\" dialer_removed >/dev/null 2>&1 || true; done )\n"
            "fi\n"
            "[ -f /usr/bin/at_mux ] && sed -i 's#^LOCK_FD_FILE=.*#LOCK_FD_FILE=$(_p=\"\"; for _a in \"${PORT:-}\" \"${DEV:-}\" \"${AT_PORT:-}\" \"$@\" \"$(cat /tmp/duydoan5g_at_port 2>/dev/null)\"; do case \"$_a\" in /dev/*) _p=\"$_a\"; break ;; esac; done; if [ -r /usr/lib/doanduy_modem_common.sh ]; then . /usr/lib/doanduy_modem_common.sh; fi; if command -v dd_at_lock_file_for_port >/dev/null; then dd_at_lock_file_for_port \"$_p\"; else printf \"/var/lock/modem_at.lock\"; fi)#' /usr/bin/at_mux 2>/dev/null || true\n"
            "exit 0\n"
        )
    if short == "mesh":
        btn_block = extract_button_sync_block()
        return header + (
            "chmod +x /usr/bin/auto_mesh /usr/bin/device_opt.sh /usr/bin/doanduy_access /usr/bin/doanduy_ota "
            "/usr/bin/doanduy_pkg_helper.sh /usr/bin/doanduy_profile_backup /usr/bin/logall /usr/bin/logchan "
            "/usr/libexec/doanduy_mesh_button.sh /usr/libexec/doanduy_evsw_watch.lua /etc/rc.button/BTN_0 /etc/rc.button/BTN_9 "
            "/usr/libexec/rpcd/doanduy.mesh /usr/libexec/rpcd/doanduy.opt /usr/libexec/rpcd/doanduy.ota "
            "/etc/init.d/doanduy_mesh /etc/init.d/doanduy_access /etc/init.d/doanduy_ota /etc/init.d/doanduy_auto "
            "/etc/hotplug.d/iface/99-zz-doanduy-hnat-guard /etc/hotplug.d/dhcp/25-doanduy-access "
            "/etc/hotplug.d/neigh/25-doanduy-access /etc/hotplug.d/ntp/25-doanduy-access "
            "/usr/lib/doanduy_pkg_hooks.sh /usr/lib/doanduy_cgi_guard.sh "
            "/www/cgi-bin/mesh_join /www/cgi-bin/mesh_ota /www/cgi-bin/mesh_probe 2>/dev/null || true\n"
            "rm -f /usr/share/luci/menu.d/luci-app-all-control.json /usr/share/luci/menu.d/luci-app-modem-control.json /www/cgi-bin/sim_manager 2>/dev/null || true\n"
            + btn_block +
            # uHTTPd / RPCD timeouts
            "if [ \"$(uci -q get uhttpd.main.network_timeout 2>/dev/null)\" != \"120\" ] || [ \"$(uci -q get uhttpd.main.script_timeout 2>/dev/null)\" != \"180\" ]; then\n"
            "  uci -q set uhttpd.main.network_timeout='120'; uci -q set uhttpd.main.script_timeout='180'; uci -q commit uhttpd 2>/dev/null || true\n"
            "fi\n"
            "_cur_rpcd_t=$(uci -q get rpcd.@rpcd[0].timeout 2>/dev/null | tr -dc '0-9')\n"
            "if [ \"${_cur_rpcd_t:-0}\" -lt 180 ]; then\n"
            "  uci -q set rpcd.@rpcd[0].timeout='180'; uci -q commit rpcd 2>/dev/null || true\n"
            "  mkdir -p /var/run/doanduy 2>/dev/null; : > /var/run/doanduy/postinst_rpcd_restart 2>/dev/null || true\n"
            "fi\n"
            # Dropbear DirectInterface fix
            "[ \"$(uci -q get dropbear.main.DirectInterface 2>/dev/null)\" = \"lan\" ] && { uci -q delete dropbear.main.DirectInterface; uci -q commit dropbear; /etc/init.d/dropbear restart >/dev/null 2>&1 || true; }\n"
            # Clean dead third-party distfeeds
            "[ -f /etc/apk/repositories.d/distfeeds.list ] && sed -i -E '/(downloads\\.immortalwrt\\.org|mirrors\\.vsean\\.net).*\\/(luci_app_modemdata|modemdata|passwall2?|passwall_packages|video|nss_packages|sqm_scripts_nss|qmodem)\\/packages\\.adb([[:space:]]|$)/d' /etc/apk/repositories.d/distfeeds.list 2>/dev/null || true\n"
            "[ -f /etc/opkg/distfeeds.conf ] && sed -i -E '/(downloads\\.immortalwrt\\.org|mirrors\\.vsean\\.net).*\\/(luci_app_modemdata|modemdata|passwall2?|passwall_packages|video|nss_packages|sqm_scripts_nss|qmodem)([[:space:]]|$)/d' /etc/opkg/distfeeds.conf 2>/dev/null || true\n"
            # Enable Mesh core services (NEVER touch WWAN/ModemManager here!)
            "/etc/init.d/doanduy_mesh enable 2>/dev/null || true\n"
            "/etc/init.d/doanduy_access enable 2>/dev/null || true\n"
            "/etc/init.d/doanduy_ota enable 2>/dev/null || true\n"
            "/etc/init.d/doanduy_auto enable 2>/dev/null || true\n"
            "[ \"${DOANDUY_POSTINST_RUNNING:-0}\" = \"1\" ] || /etc/init.d/doanduy_mesh start >/dev/null 2>&1 || true\n"
            "[ -x /usr/bin/device_opt.sh ] && /usr/bin/device_opt.sh apply_boot >/dev/null 2>&1 || true\n"
            "[ -r /usr/lib/doanduy_offload.sh ] && ( . /usr/lib/doanduy_offload.sh; doanduy_reconcile_mtk_hnat ) >/dev/null 2>&1 || true\n"
            "rm -f /www/luci-static/resources/doanduy/*.js.gz /www/luci-static/resources/view/modem/*.js.gz /www/luci-static/resources/view/status/include/*.js.gz /tmp/luci-indexcache* 2>/dev/null || true\n"
            "rm -rf /tmp/luci-modulecache 2>/dev/null || true\n"
            "if [ \"${DOANDUY_POSTINST_RUNNING:-0}\" != \"1\" ] && [ -r /usr/lib/doanduy_pkg_hooks.sh ]; then\n"
            "  /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 </dev/null || true\n"
            "fi\n"
            "exit 0\n"
        )
    if short == "dialer":
        return header + (
            "[ -r /usr/lib/doanduy_dialer_stash.sh ] && . /usr/lib/doanduy_dialer_stash.sh 2>/dev/null || true\n"
            "chmod +x /usr/bin/duydoan5g_dialer.sh /usr/bin/smart_modem_watchdog.sh /lib/netifd/proto/duydoan5g.sh "
            "/etc/init.d/smart_modem_watchdog /etc/hotplug.d/iface/98-doanduy-wwan-rps /etc/hotplug.d/net/99_wwan_net.sh 2>/dev/null || true\n"
            "touch /etc/config/.wwan_custom_setup_done /etc/config/.doanduy_modem_managed 2>/dev/null || true\n"
            "_dd_exist_cell_if=''\n"
            "for _cif in $(uci -q show network 2>/dev/null | sed -n \"s/^network\\.\\([^.=]*\\)\\.proto='\\(qmi\\|mbim\\|ncm\\|modemmanager\\)'$/\\1/p\"); do\n"
            "  [ \"$(uci -q get \"network.${_cif}.disabled\" 2>/dev/null || echo 0)\" != \"1\" ] && [ \"$(uci -q get \"network.${_cif}.auto\" 2>/dev/null || echo 1)\" != \"0\" ] && { _dd_exist_cell_if=\"$_cif\"; break; }\n"
            "done\n"
            "_dd_prev_proto=$(uci -q get network.duydoan_5g.proto 2>/dev/null || true)\n"
            "if [ -z \"$_dd_exist_cell_if\" ] || [ \"$_dd_prev_proto\" = \"duydoan5g\" ]; then\n"
            "  if [ -z \"$(uci -q get network.duydoan_5g 2>/dev/null || true)\" ] && [ ! -s /etc/config/doanduy_5g_stash ]; then\n"
            "    uci -q set network.duydoan_5g=interface\n"
            "    uci -q set network.duydoan_5g.proto='duydoan5g'\n"
            "    uci -q set network.duydoan_5g.apn='v-internet'\n"
            "    uci -q set network.duydoan_5g.pdptype='ipv4v6'\n"
            "    uci -q set network.duydoan_5g.mtu='1460'\n"
            "    uci -q set network.duydoan_5g.metric='10'\n"
            "    uci -q commit network 2>/dev/null || true\n"
            "  fi\n"
            "  if [ -f /etc/config/firewall ]; then\n"
            "    for zi in 0 1 2 3 4 5 6 7 8 9; do\n"
            "      if [ \"$(uci -q get firewall.@zone[$zi].name 2>/dev/null)\" = \"wan\" ]; then\n"
            "        uci -q del_list \"firewall.@zone[$zi].network=duydoan_5g\" 2>/dev/null || true\n"
            "        uci -q del_list \"firewall.@zone[$zi].network=duydoan_5g_6\" 2>/dev/null || true\n"
            "        uci -q add_list \"firewall.@zone[$zi].network=duydoan_5g\" 2>/dev/null || true\n"
            "        uci -q add_list \"firewall.@zone[$zi].network=duydoan_5g_6\" 2>/dev/null || true\n"
            "        uci -q set \"firewall.@zone[$zi].masq6=1\" 2>/dev/null || true\n"
            "        uci -q set \"firewall.@zone[$zi].mtu_fix=1\" 2>/dev/null || true\n"
            "        uci -q commit firewall 2>/dev/null || true\n"
            "        break\n"
            "      fi\n"
            "    done\n"
            "  fi\n"
            "  if [ \"$(uci -q get network.duydoan_5g.disabled 2>/dev/null || echo 0)\" != \"1\" ] && [ -x /etc/init.d/modemmanager ]; then\n"
            "    /etc/init.d/modemmanager stop >/dev/null 2>&1 || true\n"
            "    /etc/init.d/modemmanager disable >/dev/null 2>&1 || true\n"
            "  fi\n"
            "fi\n"
            "if [ -s /etc/config/doanduy_5g_stash ] && command -v dd_dialer_unpark_iface >/dev/null 2>&1; then\n"
            "  for _st_if in $(dd_dialer_list_stashed); do\n"
            "    [ \"$(uci -q get \"doanduy_5g_stash.${_st_if}.reason\" 2>/dev/null || true)\" = \"dialer_removed\" ] && DOANDUY_STASH_NO_RELOAD=1 dd_dialer_unpark_iface \"$_st_if\" >/dev/null 2>&1 || true\n"
            "  done\n"
            "fi\n"
            "if [ ! -f /etc/config/doanduy_mesh_saved_svc ]; then\n"
            "  /etc/init.d/smart_modem_watchdog enable 2>/dev/null || true\n"
            "  [ \"${DOANDUY_POSTINST_RUNNING:-0}\" = \"1\" ] || /etc/init.d/smart_modem_watchdog start >/dev/null 2>&1 || true\n"
            "fi\n"
            "exit 0\n"
        )
    if short == "sms":
        return header + (
            "chmod +x /usr/bin/daily_vip_renew.sh /usr/libexec/rpcd/doanduy.sim /usr/libexec/rpcd/luci.sms-status 2>/dev/null || true\n"
            "mkdir -p /etc/config 2>/dev/null || true\n"
            "[ -f /etc/config/allowed_iccids.dat ] && chmod 600 /etc/config/allowed_iccids.dat 2>/dev/null || true\n"
            "[ -s /etc/config/sms_custom_time.dat ] || echo '01:25:30' > /etc/config/sms_custom_time.dat\n"
            "[ -s /etc/config/sms_renew_package.dat ] || echo '5G150N' > /etc/config/sms_renew_package.dat\n"
            "[ -s /etc/config/sms_renew_dest.dat ] || echo '191' > /etc/config/sms_renew_dest.dat\n"
            "if [ ! -f /tmp/doanduy_mesh_node_paused ] && [ ! -f /etc/config/doanduy_mesh_saved_svc ] && [ -x /usr/bin/daily_vip_renew.sh ]; then\n"
            "  /usr/bin/daily_vip_renew.sh --sync-cron >/dev/null 2>&1 || true\n"
            "fi\n"
            "exit 0\n"
        )
    if short == "rf":
        return header + (
            "chmod +x /usr/bin/imei /usr/libexec/rpcd/doanduy.rf /usr/libexec/rpcd/modem_ctrl 2>/dev/null || true\n"
            "exit 0\n"
        )
    if short == "mwan":
        return header + (
            "chmod +x /usr/bin/doanduy_mwan /etc/init.d/doanduy_mwan /etc/hotplug.d/iface/95-doanduy-mwan /usr/libexec/rpcd/doanduy.mwan 2>/dev/null || true\n"
            "if [ ! -f /etc/config/doanduy_mesh_saved_svc ] && [ \"$(uci -q get doanduy_mwan.main.enabled 2>/dev/null)\" = \"1\" ]; then\n"
            "  /etc/init.d/doanduy_mwan enable 2>/dev/null || true\n"
            "  [ \"${DOANDUY_POSTINST_RUNNING:-0}\" = \"1\" ] || /etc/init.d/doanduy_mwan restart >/dev/null 2>&1 || true\n"
            "fi\n"
            "exit 0\n"
        )
    if short == "adshield":
        return header + (
            "chmod +x /usr/bin/adshield /usr/bin/clean_dns.sh /etc/hotplug.d/iface/96-doanduy-adshield /usr/libexec/rpcd/doanduy.adshield 2>/dev/null || true\n"
            "if [ ! -f /tmp/doanduy_mesh_node_paused ] && [ ! -f /etc/config/doanduy_mesh_saved_svc ]; then\n"
            "  _ad_st=$(cat /etc/config/adshield_status 2>/dev/null | tr -d ' \\r\\n')\n"
            "  if [ \"$_ad_st\" != \"0\" ] && command -v doanduy_crontab_update >/dev/null 2>&1; then\n"
            "    doanduy_crontab_update '/usr/bin/adshield update' add '0 4 * * * /usr/bin/adshield update >/dev/null 2>&1' 2>/dev/null || true\n"
            "  fi\n"
            "fi\n"
            "exit 0\n"
        )
    if short == "smarthome":
        return header + (
            "chmod +x /usr/libexec/rpcd/doanduy.smarthome 2>/dev/null || true\n"
            "exit 0\n"
        )
    if short == "sentinel":
        return header + (
            "chmod +x /usr/bin/send_telegram /usr/bin/cctv_bot_daemon.sh /usr/bin/cloud_cam_recorder_daemon.sh "
            "/usr/bin/doanduy_remote_auto.sh /usr/bin/remote_web_tunnel.sh "
            "/etc/init.d/cloud_cam_nvr /etc/init.d/doanduy_ts_recover /etc/init.d/doanduy_vm_tunnel "
            "/etc/hotplug.d/iface/99-doanduy-tailscale /usr/libexec/rpcd/doanduy.remote /usr/libexec/rpcd/doanduy.vault 2>/dev/null || true\n"
            "/etc/init.d/doanduy_ts_recover enable 2>/dev/null || true\n"
            "[ -x /usr/bin/doanduy_remote_auto.sh ] && /usr/bin/doanduy_remote_auto.sh install_guard >/dev/null 2>&1 || true\n"
            "if [ -x /etc/init.d/doanduy_vm_tunnel ]; then\n"
            "  /etc/init.d/doanduy_vm_tunnel enable >/dev/null 2>&1 || true\n"
            "  [ \"${DOANDUY_POSTINST_RUNNING:-0}\" != \"1\" ] && [ -x /usr/bin/cloudflared ] && [ -s /etc/dropbear/duytv_tunnel_id ] && /etc/init.d/doanduy_vm_tunnel start >/dev/null 2>&1 || true\n"
            "fi\n"
            "exit 0\n"
        )
    raise ValueError(f"Unknown module short name: {short}")


OFFLINE_SKIP_DEPS = {"coreutils-stty", "ip-bridge", "iputils-arping", "kmod-nft-bridge"}


def expand_deps(info: dict, include_conditional: bool = True) -> list[str]:
    deps = list(info.get("depends") or [])
    if include_conditional:
        for cd in info.get("conditional_depends") or []:
            m = re.match(r"^\+PACKAGE_(?:luci-base|firewall4):([A-Za-z0-9._-]+)$", cd)
            if m:
                deps.append(m.group(1))
    # Preserve order, drop duplicates and offline-incompatible conditional deps (aligned with build-ipk.yml)
    out = []
    seen = set()
    for d in deps:
        if d in OFFLINE_SKIP_DEPS:
            continue
        if d not in seen:
            out.append(d)
            seen.add(d)
    return out


def stage_module_rootfs(pkg: str, info: dict, stage_dir: Path):
    if stage_dir.exists():
        shutil.rmtree(stage_dir)
    stage_dir.mkdir(parents=True, exist_ok=True)
    short = info["short"]

    # 1. Copy owned static files
    rels = list(info.get("paths") or [])
    for pfx in info.get("path_prefixes") or []:
        base = PKG_DIR / pfx
        for dirpath, _, filenames in os.walk(base):
            for fn in filenames:
                rels.append((Path(dirpath) / fn).relative_to(PKG_DIR).as_posix())

    for rel in sorted(set(rels)):
        src = PKG_DIR / rel
        if rel.startswith("root/"):
            dst = stage_dir / rel.removeprefix("root/")
        elif rel.startswith("htdocs/"):
            dst = stage_dir / "www" / rel.removeprefix("htdocs/")
        else:
            continue
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

    # 2. Generated files (99_wwan_net.sh for dialer)
    for gf in info.get("generated_files") or []:
        if gf == "etc/hotplug.d/net/99_wwan_net.sh":
            dst = stage_dir / gf
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(extract_wwan_net_hotplug(), encoding="utf-8", newline="\n")
            dst.chmod(0o755)

    # 3. Module-scoped uci-defaults
    order = info["uci_default_order"]
    ud = stage_dir / "etc/uci-defaults" / f"99-doanduy-{order}-{short}"
    ud.parent.mkdir(parents=True, exist_ok=True)
    ud.write_text(build_uci_default(short), encoding="utf-8", newline="\n")
    ud.chmod(0o755)

    # 4. Module-scoped ACL & Menu (mesh)
    acl = build_module_acl(short)
    if acl:
        af = stage_dir / "usr/share/rpcd/acl.d" / f"{pkg}.json"
        af.parent.mkdir(parents=True, exist_ok=True)
        af.write_text(json.dumps(acl, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
        af.chmod(0o644)
    if short == "mesh":
        mf = stage_dir / "usr/share/luci/menu.d/luci-app-doanduy-mesh.json"
        mf.parent.mkdir(parents=True, exist_ok=True)
        mf.write_text(json.dumps(build_mesh_menu(), indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
        mf.chmod(0o644)

    # 5. Module-scoped keep.d
    keep_lines = list(info.get("conffiles") or []) + list(info.get("keep_globs") or [])
    if keep_lines:
        kf = stage_dir / "lib/upgrade/keep.d" / pkg
        kf.parent.mkdir(parents=True, exist_ok=True)
        kf.write_text("\n".join(keep_lines) + "\n", encoding="utf-8", newline="\n")
        kf.chmod(0o644)

    # 6. Canonical executable permissions
    for dirpath, dirnames, filenames in os.walk(stage_dir):
        dp = Path(dirpath)
        dp.chmod(0o755)
        for fn in filenames:
            fp = dp / fn
            rel = fp.relative_to(stage_dir).as_posix()
            is_exec = rel.startswith((
                "usr/bin/", "usr/libexec/rpcd/", "etc/init.d/", "etc/rc.button/",
                "etc/uci-defaults/", "etc/hotplug.d/", "lib/netifd/proto/", "www/cgi-bin/",
            )) or rel in (
                "usr/lib/doanduy_pkg_hooks.sh", "usr/lib/doanduy_cgi_guard.sh",
                "usr/libexec/doanduy_mesh_button.sh", "usr/libexec/doanduy_evsw_watch.lua",
            )
            fp.chmod(0o755 if is_exec else 0o644)


def make_tar_gz_root(src_dir: Path, out_tgz: Path):
    def _reset_root(ti: tarfile.TarInfo) -> tarfile.TarInfo:
        ti.uid = 0
        ti.gid = 0
        ti.uname = "root"
        ti.gname = "root"
        return ti

    with tarfile.open(out_tgz, "w:gz", format=tarfile.GNU_FORMAT) as tf:
        for entry in sorted(src_dir.iterdir()):
            tf.add(entry, arcname=f"./{entry.name}", recursive=True, filter=_reset_root)


def build_ipk(pkg: str, version: str, rel: int, title: str, deps: list[str], conflicts: list[str], conffiles: list[str], stage_dir: Path, postinst: str, prerm: str, out_file: Path, work_dir: Path):
    ctrl_dir = work_dir / f"ctrl_{pkg}"
    if ctrl_dir.exists():
        shutil.rmtree(ctrl_dir)
    ctrl_dir.mkdir(parents=True)
    lines = [
        f"Package: {pkg}",
        f"Version: {version}-r{rel}",
        f"Depends: {', '.join(deps)}" if deps else "Depends:",
        f"Section: luci",
        "Architecture: all",
        "Maintainer: DOANDUY <doanduy09@gmail.com>",
        f"Description: {title}",
    ]
    if conflicts:
        lines.insert(3, f"Conflicts: {', '.join(conflicts)}")
    (ctrl_dir / "control").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    (ctrl_dir / "control").chmod(0o644)
    if conffiles:
        (ctrl_dir / "conffiles").write_text("\n".join(conffiles) + "\n", encoding="utf-8", newline="\n")
        (ctrl_dir / "conffiles").chmod(0o644)
    (ctrl_dir / "postinst").write_text(postinst, encoding="utf-8", newline="\n")
    (ctrl_dir / "postinst").chmod(0o755)
    (ctrl_dir / "prerm").write_text(prerm, encoding="utf-8", newline="\n")
    (ctrl_dir / "prerm").chmod(0o755)

    deb_bin = work_dir / f"deb_{pkg}"
    deb_bin.mkdir(parents=True, exist_ok=True)
    (deb_bin / "debian-binary").write_text("2.0\n", encoding="utf-8", newline="\n")
    make_tar_gz_root(ctrl_dir, deb_bin / "control.tar.gz")
    make_tar_gz_root(stage_dir, deb_bin / "data.tar.gz")
    with tarfile.open(out_file, "w:gz", format=tarfile.GNU_FORMAT) as tf:
        for nm in ("debian-binary", "control.tar.gz", "data.tar.gz"):
            ti = tf.gettarinfo(str(deb_bin / nm), arcname=f"./{nm}")
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = "root"
            with (deb_bin / nm).open("rb") as fh:
                tf.addfile(ti, fh)


def build_apk(apk_bin: str, rootless_prefix: list[str], pkg: str, version: str, rel: int, title: str, deps: list[str], conflicts: list[str], conffiles: list[str], stage_dir: Path, postinst: str, prerm: str, out_file: Path, work_dir: Path):
    apk_data = work_dir / f"apkdata_{pkg}"
    apk_scr = work_dir / f"apkscr_{pkg}"
    for d in (apk_data, apk_scr):
        if d.exists():
            shutil.rmtree(d)
    if stage_dir.exists() and any(stage_dir.iterdir()):
        shutil.copytree(stage_dir, apk_data)
    else:
        apk_data.mkdir(parents=True)
    meta_dir = apk_data / "lib/apk/packages"
    meta_dir.mkdir(parents=True, exist_ok=True)
    listed = sorted(
        "/" + (Path(dp) / fn).relative_to(apk_data).as_posix()
        for dp, _, fns in os.walk(apk_data)
        for fn in fns
        if (Path(dp) / fn).relative_to(apk_data).as_posix() != f"lib/apk/packages/{pkg}.list"
    )
    (meta_dir / f"{pkg}.list").write_text("\n".join(listed) + ("\n" if listed else ""), encoding="utf-8", newline="\n")
    if conffiles:
        (meta_dir / f"{pkg}.conffiles").write_text("\n".join(conffiles) + "\n", encoding="utf-8", newline="\n")

    apk_scr.mkdir(parents=True)
    (apk_scr / "post-install").write_text(postinst, encoding="utf-8", newline="\n")
    (apk_scr / "post-upgrade").write_text("#!/bin/sh\nexport PKG_UPGRADE=1\n" + postinst.removeprefix("#!/bin/sh\n"), encoding="utf-8", newline="\n")
    (apk_scr / "pre-deinstall").write_text(prerm, encoding="utf-8", newline="\n")
    pre_up = prerm.replace("#!/bin/sh\n", "#!/bin/sh\nexport PKG_UPGRADE=1\n", 1)
    (apk_scr / "pre-upgrade").write_text(pre_up, encoding="utf-8", newline="\n")
    for s in ("post-install", "post-upgrade", "pre-deinstall", "pre-upgrade"):
        (apk_scr / s).chmod(0o755)

    dep_str = " ".join(deps + [f"!{c}" for c in conflicts]).strip()
    cmd = rootless_prefix + [
        apk_bin, "mkpkg",
        "--info", f"name:{pkg}",
        "--info", f"version:{version}-r{rel}",
        "--info", f"description:{title}",
        "--info", "arch:noarch",
        "--info", "license:GPL-3.0-or-later",
        "--info", f"origin:feeds/luci/applications/{pkg}",
        "--info", "url:https://github.com/Doanduy09/luci-app-doanduy-modem",
        "--info", "maintainer:DOANDUY <doanduy09@gmail.com>",
        "--script", f"post-install:{apk_scr / 'post-install'}",
        "--script", f"post-upgrade:{apk_scr / 'post-upgrade'}",
        "--script", f"pre-upgrade:{apk_scr / 'pre-upgrade'}",
        "--script", f"pre-deinstall:{apk_scr / 'pre-deinstall'}",
    ]
    if dep_str:
        cmd += ["--info", f"depends:{dep_str}"]
    cmd += ["--files", str(apk_data), "--output", str(out_file)]
    subprocess.run(cmd, check=True)


def hook_scripts(short: str, is_meta: bool = False) -> tuple[str, str]:
    if is_meta:
        noop = "#!/bin/sh\nexit 0\n"
        return noop, noop
    if short == "mesh":
        post = (
            "#!/bin/sh\n"
            "[ \"${IPKG_NO_SCRIPT:-0}\" = \"1\" ] && exit 0\n"
            "[ -n \"${IPKG_INSTROOT:-}\" ] && exit 0\n"
            "[ -n \"${APK_INSTALL_ROOT:-}\" ] && exit 0\n"
            "[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh postinst \"$@\"\n"
            "exit 0\n"
        )
        pre = (
            "#!/bin/sh\n"
            "[ \"${IPKG_NO_SCRIPT:-0}\" = \"1\" ] && exit 0\n"
            "[ -n \"${IPKG_INSTROOT:-}\" ] && exit 0\n"
            "[ -n \"${APK_INSTALL_ROOT:-}\" ] && exit 0\n"
            "[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm \"$@\"\n"
            "exit 0\n"
        )
        return post, pre
    post = (
        "#!/bin/sh\n"
        "[ \"${IPKG_NO_SCRIPT:-0}\" = \"1\" ] && exit 0\n"
        "[ -n \"${IPKG_INSTROOT:-}\" ] && exit 0\n"
        "[ -n \"${APK_INSTALL_ROOT:-}\" ] && exit 0\n"
        f"for _df in /etc/uci-defaults/99-doanduy-*-{short}; do\n"
        "  [ -f \"$_df\" ] && /bin/sh \"$_df\" >/dev/null 2>&1 && rm -f \"$_df\"\n"
        "done\n"
        "rm -f /tmp/luci-indexcache* 2>/dev/null || true\n"
        "rm -rf /tmp/luci-modulecache 2>/dev/null || true\n"
        "[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true\n"
        "exit 0\n"
    )
    pre = (
        "#!/bin/sh\n"
        "[ \"${IPKG_NO_SCRIPT:-0}\" = \"1\" ] && exit 0\n"
        "[ -n \"${IPKG_INSTROOT:-}\" ] && exit 0\n"
        "[ -n \"${APK_INSTALL_ROOT:-}\" ] && exit 0\n"
        f"[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod {short} \"$@\"\n"
        "exit 0\n"
    )
    return post, pre


def pick_rootless_prefix() -> list[str]:
    if shutil.which("unshare") and subprocess.run(["unshare", "-r", "true"], capture_output=True).returncode == 0:
        return ["unshare", "-r"]
    if shutil.which("proot"):
        return ["proot", "-0"]
    return []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out-dir", type=Path, required=True)
    ap.add_argument("--work-dir", type=Path, required=True)
    ap.add_argument("--version", default="3.0.0")
    ap.add_argument("--release", type=int, default=1)
    ap.add_argument("--repo", default="Doanduy09/luci-app-doanduy-modem")
    ap.add_argument("--tag", default="")
    ap.add_argument("--apk-bin", default="")
    ap.add_argument("--stage-only", action="store_true")
    ap.add_argument("--skip-apk", action="store_true")
    args = ap.parse_args()

    spec = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    modules = spec["modules"]
    tag = args.tag or f"v{args.version}-r{args.release}"
    args.out_dir.mkdir(parents=True, exist_ok=True)
    args.work_dir.mkdir(parents=True, exist_ok=True)
    rootless = pick_rootless_prefix() if (args.apk_bin and not args.skip_apk) else []

    pkg_manifest = {}
    for pkg, info in modules.items():
        short = info["short"]
        stage = args.work_dir / "stage" / pkg
        stage_module_rootfs(pkg, info, stage)
        if args.stage_only:
            continue
        deps = expand_deps(info)
        conflicts = list(info.get("conflicts") or [])
        conffiles = list(info.get("conffiles") or [])
        post, pre = hook_scripts(short)
        ipk_name = f"{pkg}_{args.version}-{args.release}_all.ipk"
        ipk_path = args.out_dir / ipk_name
        build_ipk(pkg, args.version, args.release, info["title"], deps, conflicts, conffiles, stage, post, pre, ipk_path, args.work_dir)
        entry = {
            "short": short,
            "wwan": bool(info.get("wwan")),
            "depends": [d for d in deps if d in modules],
            "ipk": {
                "file": ipk_name,
                "sha256": sha256_file(ipk_path),
                "size": ipk_path.stat().st_size,
                "url": f"https://github.com/{args.repo}/releases/download/{tag}/{ipk_name}",
            },
        }
        if args.apk_bin and not args.skip_apk:
            apk_name = f"{pkg}-{args.version}-r{args.release}.apk"
            apk_path = args.out_dir / apk_name
            build_apk(args.apk_bin, rootless, pkg, args.version, args.release, info["title"], deps, conflicts, conffiles, stage, post, pre, apk_path, args.work_dir)
            entry["apk"] = {
                "file": apk_name,
                "sha256": sha256_file(apk_path),
                "size": apk_path.stat().st_size,
                "url": f"https://github.com/{args.repo}/releases/download/{tag}/{apk_name}",
            }
        pkg_manifest[pkg] = entry

    if not args.stage_only:
        # Build default full meta-package (luci-app-doanduy-modem-meta) depending on mesh + all 7 modules
        meta_name = "luci-app-doanduy-modem-meta"
        meta_deps = ["luci-app-doanduy-mesh"] + [p for p, i in modules.items() if i.get("optional")]
        meta_stage = args.work_dir / "stage" / meta_name
        meta_stage.mkdir(parents=True, exist_ok=True)
        post_m, pre_m = hook_scripts("meta", is_meta=True)
        m_ipk = f"{meta_name}_{args.version}-{args.release}_all.ipk"
        build_ipk(meta_name, args.version, args.release, "DoanDuy Full Suite Meta-Package (All 7 Scenarios + Mesh)", meta_deps, [], [], meta_stage, post_m, pre_m, args.out_dir / m_ipk, args.work_dir)
        if args.apk_bin and not args.skip_apk:
            m_apk = f"{meta_name}-{args.version}-r{args.release}.apk"
            build_apk(args.apk_bin, rootless, meta_name, args.version, args.release, "DoanDuy Full Suite Meta-Package (All 7 Scenarios + Mesh)", meta_deps, [], [], meta_stage, post_m, pre_m, args.out_dir / m_apk, args.work_dir)

        out_mf = args.out_dir / "modular_manifest.json"
        out_mf.write_text(json.dumps({"version": f"{args.version}-r{args.release}", "tag": tag, "packages": pkg_manifest}, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
        print(f"OK: Built {len(pkg_manifest)} modular packages + {meta_name} in {args.out_dir}")
    else:
        print(f"OK: Staged {len(modules)} modular rootfs directories in {args.work_dir / 'stage'}")


if __name__ == "__main__":
    main()
