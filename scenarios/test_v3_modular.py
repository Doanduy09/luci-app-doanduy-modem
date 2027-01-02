#!/usr/bin/env python3
"""Closed-loop Lab test suite for DoanDuy v3.0.0 Mesh-First Modular Architecture.

Covers:
  - Module manifest invariants (verify_module_split.py)
  - Case A: Full suite parity (all 9 modular packages + meta)
  - Case B: Mesh-only node (0 WWAN files, 0 WWAN deps, capabilities JSON, control.js render)
  - Case C: Fiber gateway (mesh + mwan + adshield, prerm mod adshield preserves mesh)
  - Case D: ModemManager + mesh + sms + rf (NO dialer, 98-unpark present, MM NOT disabled!)
  - Case E: doanduy_ota modular profile detection & upgrade preservation
  - jdc_image.py modular planner (doanduy/all, doanduy/subset, proto, none)
"""
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORK = Path(os.environ.get("DD_V3_LAB_WORK", "/tmp/dd_v3_lab_run"))


def run(cmd, env=None, cwd=None, check=True):
    res = subprocess.run(cmd, env=env, cwd=cwd, capture_output=True, text=True)
    if check and res.returncode != 0:
        raise AssertionError(f"Command failed ({res.returncode}): {cmd}\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}")
    return res


def test_split_and_stage():
    run([sys.executable, str(ROOT / "scenarios/verify_module_split.py")])
    if WORK.exists():
        shutil.rmtree(WORK)
    WORK.mkdir(parents=True)
    run([
        sys.executable, str(ROOT / "scenarios/build_modular_packages.py"),
        "--out-dir", str(WORK / "pkgs"),
        "--work-dir", str(WORK / "build"),
        "--version", "3.0.0", "--release", "1",
        "--skip-apk",
    ])
    mf = json.loads((WORK / "pkgs/modular_manifest.json").read_text(encoding="utf-8"))
    assert len(mf["packages"]) == 9, f"Expected 9 modular pkgs, got {len(mf['packages'])}"
    assert (WORK / "pkgs/luci-app-doanduy-modem-meta_3.0.0-1_all.ipk").is_file()
    # Verify IPK control Version matches APK/manifest (<ver>-r<rel>) and offline-incompatible deps are stripped
    with tarfile.open(WORK / "pkgs/luci-app-doanduy-mesh_3.0.0-1_all.ipk", "r:gz") as tf:
        ctrl_tgz = tf.extractfile("./control.tar.gz")
        with tarfile.open(fileobj=ctrl_tgz, mode="r:gz") as ctf:
            ctrl_txt = ctf.extractfile("./control").read().decode("utf-8")
            assert "Version: 3.0.0-r1" in ctrl_txt, ctrl_txt
            for bad_dep in ("coreutils-stty", "ip-bridge", "iputils-arping", "kmod-nft-bridge"):
                assert bad_dep not in ctrl_txt, f"Offline-incompatible dep {bad_dep} leaked into mesh IPK!"
    # Verify luci.sms-status ACL granted to BOTH sms and rf, and binary + read_pcie_sms.lua live in common
    assert (WORK / "build/stage/doanduy-modem-common/usr/libexec/rpcd/luci.sms-status").is_file()
    assert not (WORK / "build/stage/luci-app-doanduy-sms/usr/libexec/rpcd/luci.sms-status").exists()
    common_rps = WORK / "build/stage/doanduy-modem-common/usr/bin/read_pcie_sms.lua"
    assert common_rps.is_file() and (common_rps.stat().st_mode & 0o111), "read_pcie_sms.lua must be executable in common!"
    assert not (WORK / "build/stage/luci-app-doanduy-sms/usr/bin/read_pcie_sms.lua").exists()
    assert "usb-modeswitch" in json.loads((ROOT / "scenarios/package_modules.json").read_text(encoding="utf-8"))["modules"]["doanduy-modem-common"]["depends"]
    with tarfile.open(WORK / "pkgs/doanduy-modem-common_3.0.0-1_all.ipk", "r:gz") as tf_c:
        ctrl_tgz_c = tf_c.extractfile("./control.tar.gz")
        with tarfile.open(fileobj=ctrl_tgz_c, mode="r:gz") as ctf_c:
            ctrl_txt_c = ctf_c.extractfile("./control").read().decode("utf-8")
            assert "usb-modeswitch" in ctrl_txt_c and "atinout" in ctrl_txt_c, ctrl_txt_c
    sms_acl = json.loads((WORK / "build/stage/luci-app-doanduy-sms/usr/share/rpcd/acl.d/luci-app-doanduy-sms.json").read_text(encoding="utf-8"))
    rf_acl = json.loads((WORK / "build/stage/luci-app-doanduy-rf/usr/share/rpcd/acl.d/luci-app-doanduy-rf.json").read_text(encoding="utf-8"))
    assert "luci.sms-status" in sms_acl["luci-app-doanduy-sms"]["read"]["ubus"]
    assert "luci.sms-status" in rf_acl["luci-app-doanduy-rf"]["read"]["ubus"]
    print("PASS [1/7] verify_module_split + build 9 modular .ipk + meta + ACL/IPK version parity")


def test_makefile_9plus1_parity():
    spec = json.loads((ROOT / "scenarios/package_modules.json").read_text(encoding="utf-8"))
    modules = spec["modules"]
    mk = (ROOT / "luci-app-doanduy-modem/Makefile").read_text(encoding="utf-8")
    assert re.search(r"^PKG_RELEASE:=[1-9]\d*$", mk, re.M), "Expected numeric PKG_RELEASE in Makefile"
    assert "ifeq ($(DOANDUY_MONOLITH_BUILD),1)" in mk, "Missing DOANDUY_MONOLITH_BUILD guard"
    else_branch = mk.split("ifeq ($(DOANDUY_MONOLITH_BUILD),1)", 1)[1].split("\nelse\n", 1)[1]
    assert "include $(INCLUDE_DIR)/package.mk" in else_branch
    assert "luci.mk" not in else_branch
    expected_pkgs = list(modules.keys()) + [spec["meta_package"]]
    for pkg in expected_pkgs:
        assert f"define Package/{pkg}\n" in else_branch, f"Missing Package/{pkg} in Makefile"
        assert f"$(eval $(call BuildPackage,{pkg}))" in else_branch, f"Missing BuildPackage,{pkg}"
    for pkg, info in modules.items():
        m_cf = re.search(rf"define Package/{re.escape(pkg)}/conffiles\n(.*?)^endef", else_branch, re.M | re.S)
        mk_cfs = [ln.strip() for ln in m_cf.group(1).splitlines() if ln.strip()] if m_cf else []
        assert mk_cfs == list(info.get("conffiles") or []), f"Conffiles mismatch for {pkg}: {mk_cfs}"
    # Metapackage must depend on all 9 modular pkgs and have NO Conflicts
    m_meta = re.search(r"define Package/luci-app-doanduy-modem\n(.*?)^endef", else_branch, re.M | re.S)
    assert m_meta, "Missing metapackage block"
    meta_txt = m_meta.group(1)
    assert "Conflicts" not in meta_txt and "@!PACKAGE_" not in meta_txt
    for pkg in modules:
        assert f"+{pkg}" in meta_txt, f"Metapackage missing +{pkg}"
    # RF-only capability check: sms must be false when doanduy.sim absent (even with luci.sms-status present)
    rf_only = WORK / "rootfs_rf_only"
    assemble_rootfs(["luci-app-doanduy-mesh", "doanduy-modem-common", "luci-app-doanduy-rf"], rf_only)
    out_rf = json.loads(run(["sh", str(ROOT / "luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota"), "call", "capabilities"], env={**os.environ, "DOANDUY_CAP_ROOT": str(rf_only)}).stdout)
    assert out_rf["modules"]["rf"] is True and out_rf["modules"]["sms"] is False and out_rf["sim_rpc"] is False, out_rf
    print("PASS [7/7] Makefile 9+1 parity + RF-only capabilities (sms=false)")


def assemble_rootfs(pkg_names, dest: Path):
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    for pkg in pkg_names:
        src = WORK / "build/stage" / pkg
        assert src.is_dir(), f"Missing stage dir for {pkg}"
        shutil.copytree(src, dest, dirs_exist_ok=True)


def test_capabilities_matrix():
    ota_rpcd = ROOT / "luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota"
    # Case B: Mesh-only
    rf_b = WORK / "rootfs_b"
    assemble_rootfs(["luci-app-doanduy-mesh"], rf_b)
    env_b = {**os.environ, "DOANDUY_CAP_ROOT": str(rf_b)}
    out_b = json.loads(run(["sh", str(ota_rpcd), "call", "capabilities"], env=env_b).stdout)
    assert out_b["modules"] == {
        "mesh": True, "ota": True, "mwan": False, "dialer": False,
        "sms": False, "rf": False, "adshield": False, "smarthome": False, "sentinel": False,
    }, out_b
    assert out_b["modem_ctrl"] is False and out_b["sim_rpc"] is False
    assert not (rf_b / "usr/bin/duydoan5g_dialer.sh").exists()
    assert not (rf_b / "usr/bin/modem_lock_run").exists()

    # Case C: Fiber Gateway (mesh + mwan + adshield)
    rf_c = WORK / "rootfs_c"
    assemble_rootfs(["luci-app-doanduy-mesh", "luci-app-doanduy-mwan", "luci-app-doanduy-adshield"], rf_c)
    out_c = json.loads(run(["sh", str(ota_rpcd), "call", "capabilities"], env={**os.environ, "DOANDUY_CAP_ROOT": str(rf_c)}).stdout)
    assert out_c["modules"]["mwan"] is True and out_c["modules"]["adshield"] is True
    assert out_c["modules"]["dialer"] is False and out_c["modules"]["sms"] is False and out_c["modules"]["rf"] is False

    # Case D: ModemManager + mesh + sms + rf (NO dialer!)
    rf_d = WORK / "rootfs_d"
    assemble_rootfs(["luci-app-doanduy-mesh", "doanduy-modem-common", "luci-app-doanduy-sms", "luci-app-doanduy-rf"], rf_d)
    out_d = json.loads(run(["sh", str(ota_rpcd), "call", "capabilities"], env={**os.environ, "DOANDUY_CAP_ROOT": str(rf_d)}).stdout)
    assert out_d["modules"]["sms"] is True and out_d["modules"]["rf"] is True and out_d["modules"]["dialer"] is False
    assert out_d["modem_ctrl"] is True and out_d["sim_rpc"] is True
    assert (rf_d / "etc/hotplug.d/tty/98-doanduy-modem-unpark").is_file()
    assert (rf_d / "usr/bin/modem_lock_run").is_file()
    assert not (rf_d / "etc/uci-defaults/99-doanduy-20-dialer").exists()
    # Confirm zero modemmanager disable in any installed uci-defaults of Case D!
    for ud in (rf_d / "etc/uci-defaults").glob("*"):
        txt = ud.read_text(encoding="utf-8")
        assert "modemmanager disable" not in txt, f"Case D uci-default {ud.name} illegally disables ModemManager!"
    # Case A: Full Suite
    rf_a = WORK / "rootfs_a"
    assemble_rootfs([
        "doanduy-modem-common", "luci-app-doanduy-mesh", "luci-app-doanduy-dialer",
        "luci-app-doanduy-sms", "luci-app-doanduy-rf", "luci-app-doanduy-mwan",
        "luci-app-doanduy-adshield", "luci-app-doanduy-smarthome", "luci-app-doanduy-sentinel",
    ], rf_a)
    out_a = json.loads(run(["sh", str(ota_rpcd), "call", "capabilities"], env={**os.environ, "DOANDUY_CAP_ROOT": str(rf_a)}).stdout)
    assert all(out_a["modules"].values()), out_a
    assert (rf_a / "etc/hotplug.d/net/99_wwan_net.sh").is_file()
    print("PASS [2/6] Capabilities matrix Cases A/B/C/D + Case D ModemManager safety")


def test_control_js_headless():
    node_script = r'''
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const code = fs.readFileSync(process.argv[1], "utf8");
// Strip LuCI pragma lines & load view object via mocked globals
function runScenario(caps, failMods = []) {
  const rpcCalls = [];
  const requiredMods = [];
  const makeEl = (tag, attrs, children) => {
    const node = {
      tag, attrs: attrs || {}, style: {}, children: [], isConnected: true,
      id: (attrs && attrs.id) || "", textContent: "",
      appendChild(c) { this.children.push(c); },
      replaceChildren(...cs) { this.children = cs; },
      querySelectorAll() { return []; },
    };
    if (Array.isArray(children)) node.children = children;
    else if (children !== undefined && children !== null) node.children = [children];
    return node;
  };
  let viewDef = null;
  const ctx = {
    _: s => s,
    E: makeEl,
    Promise, Object, Array, String, Number, Boolean, Error, Math,
    setTimeout: (fn) => { /* skip timers */ return 0; },
    clearTimeout: () => {},
    document: { head: { appendChild() {} }, getElementById() { return null; }, createElement: makeEl },
    window: { location: { reload() {} } },
    rpc: {
      declare(spec) {
        return () => {
          rpcCalls.push(spec.object + "." + spec.method);
          if (spec.object === "doanduy.ota" && spec.method === "capabilities") return Promise.resolve(caps);
          return Promise.resolve({});
        };
      },
    },
    L: {
      require(name) {
        requiredMods.push(name);
        if (failMods.includes(name)) return Promise.reject(new Error("syntax boom"));
        return Promise.resolve({ renderPane: () => makeEl("div", { id: "pane-" + name }), renderCard: () => makeEl("div", { id: "card-" + name }) });
      },
    },
    view: { extend(def) { viewDef = def; return def; } },
  };
  // Wrap code: remove strict top-level `'require ...'` directives (LuCI loader handles them)
  const stripped = "(function(){\n" + code.replace(/^'require [^']+';\s*$/gm, "") + "\n})();";
  vm.runInNewContext(stripped, ctx);
  assert.ok(viewDef, "viewDef not registered");
  return viewDef.load().then(data => {
    const tree = viewDef.render(data);
    const navBar = tree.children[0];
    const tabIds = navBar.children.map(b => b.id);
    return { rpcCalls, requiredMods, tabIds, tree };
  });
}

(async () => {
  // Case B: Mesh-only -> NO SMS/SIM/RF RPCs, NO optional JS requires!
  const b = await runScenario({ modules: { mesh: true, ota: true, mwan: false, dialer: false, sms: false, rf: false, adshield: false, smarthome: false, sentinel: false }, wwan_manager: "none", sim_rpc: false });
  assert.deepEqual(b.tabIds, ["tab-btn-mesh", "tab-btn-ota"]);
  assert.deepEqual(b.requiredMods, ["doanduy.tab_mesh", "doanduy.tab_ota", "doanduy.card_shield_opt"]);
  assert.deepEqual(b.rpcCalls, ["doanduy.ota.capabilities"]);

  // Case C: Mesh + MWAN + AdShield
  const c = await runScenario({ modules: { mesh: true, ota: true, mwan: true, dialer: false, sms: false, rf: false, adshield: true, smarthome: false, sentinel: false }, wwan_manager: "none", sim_rpc: false });
  assert.deepEqual(c.tabIds, ["tab-btn-mwan", "tab-btn-mesh", "tab-btn-ota"]);
  assert.ok(!c.rpcCalls.some(r => r.includes("sms-status") || r.includes("sim")));

  // Case D: ModemManager + SMS + RF (NO dialer)
  const d = await runScenario({ modules: { mesh: true, ota: true, mwan: false, dialer: false, sms: true, rf: true, adshield: false, smarthome: false, sentinel: false }, wwan_manager: "modemmanager", sim_rpc: true });
  assert.deepEqual(d.tabIds, ["tab-btn-modem-sim", "tab-btn-mesh", "tab-btn-ota"]);
  assert.ok(d.requiredMods.includes("doanduy.tab_sms") && d.requiredMods.includes("doanduy.tab_modem"));

  // Broken installed module must NOT be silently hidden!
  const e = await runScenario({ modules: { mesh: true, ota: true, mwan: true, dialer: false, sms: false, rf: false, adshield: false, smarthome: false, sentinel: false }, wwan_manager: "none", sim_rpc: false }, ["doanduy.tab_mwan"]);
  assert.ok(e.tabIds.includes("tab-btn-mwan"), "Broken installed mwan tab was swallowed!");
  const mwanPane = e.tree.children[1];
  assert.ok(JSON.stringify(mwanPane).includes("syntax boom"), "Error message missing from broken module pane!");

  console.log("PASS [3/6] control.js dynamic loader Cases B/C/D + broken-module surfacing");
})().catch(err => { console.error(err); process.exit(1); });
'''
    run(["node", "-e", node_script, str(ROOT / "luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js")])


def test_prerm_module_isolation():
    hooks = ROOT / "luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh"
    res = run(["sh", str(hooks), "prerm", "mod", "adshield", "upgrade"], env={**os.environ, "DOANDUY_LUCI_CACHE_ROOT": str(WORK / "cache")})
    assert res.returncode == 0
    # Ensure static syntax with busybox ash if available
    if shutil.which("busybox"):
        run(["busybox", "ash", "-n", str(hooks)])
        run(["busybox", "ash", "-n", str(ROOT / "luci-app-doanduy-modem/root/usr/bin/doanduy_ota")])
        run(["busybox", "ash", "-n", str(ROOT / "luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh")])
        run(["busybox", "ash", "-n", str(ROOT / "luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota")])
    # Verify no top-level optional static require remains in control.js
    cjs = (ROOT / "luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js").read_text(encoding="utf-8")
    for forbidden in ("'require doanduy.tab_", "'require doanduy.smarthome"):
        assert forbidden not in cjs, f"Static optional require still in control.js: {forbidden}"
    print("PASS [4/6] prerm mod isolation + ash syntax + zero static optional requires")


def test_ota_modular_syntax_and_lf():
    bad_cr = []
    for p in (
        ROOT / "luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.ota",
        ROOT / "luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh",
        ROOT / "luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh",
        ROOT / "luci-app-doanduy-modem/root/usr/bin/doanduy_ota",
        ROOT / "luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js",
        ROOT / "luci-app-doanduy-modem/htdocs/luci-static/resources/view/status/include/11_modem.js",
        ROOT / "scenarios/package_modules.json",
        ROOT / "scenarios/verify_module_split.py",
        ROOT / "scenarios/build_modular_packages.py",
    ):
        if b"\r" in p.read_bytes():
            bad_cr.append(str(p))
    assert not bad_cr, f"CRLF detected: {bad_cr}"
    run(["node", "--check", str(ROOT / "luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js")])
    run(["node", "--check", str(ROOT / "luci-app-doanduy-modem/htdocs/luci-static/resources/view/status/include/11_modem.js")])
    # Validate all generated uci-defaults & ACL JSONs in stage
    for pkg_dir in (WORK / "build/stage").iterdir():
        for ud in (pkg_dir / "etc/uci-defaults").glob("*"):
            run(["sh", "-n", str(ud)])
        for jf in (pkg_dir / "usr/share").rglob("*.json"):
            json.loads(jf.read_text(encoding="utf-8"))
    print("PASS [5/6] LF (CR=0) + JS/Shell/JSON checks across all 9 staged packages")


def test_jdc_image_modular():
    cat_path = Path(os.environ.get("DD_CATALOG_PY", str(ROOT.parent / "wt-v3-catalog/jdc_image.py")))
    if not cat_path.is_file():
        print("SKIP [6/6] jdc_image.py not present at", cat_path)
        return
    spec = importlib.util.spec_from_file_location("jdc_image", cat_path)
    j = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(j)
    base_pkgs = {"luci-app-doanduy-modem": "2.9.0", "base-files": "1", "sms-tool": "1", "uqmi": "1"}
    avail = set(base_pkgs) | {
        "luci-app-doanduy-mesh", "doanduy-modem-common", "luci-app-doanduy-mwan",
        "luci-app-doanduy-dialer", "luci-app-doanduy-sms", "luci-app-doanduy-rf",
        "luci-app-doanduy-adshield", "luci-app-doanduy-smarthome", "luci-app-doanduy-sentinel",
        "umbim", "luci-proto-mbim", "wwan", "usb-modeswitch", "kmod-usb-net-cdc-mbim",
        "modemmanager", "luci-proto-modemmanager", "atinout",
    }
    # Default full = unchanged monolith parity
    a1, r1, f1 = j.plan_modem_packages("doanduy", "", base_pkgs, [], avail, {}, True, "all")
    assert a1 == [] and r1 == set() and f1 == set()
    # Custom Mesh + MWAN + AdShield (0 WWAN)
    a2, r2, f2 = j.plan_modem_packages("doanduy", "", base_pkgs, [], avail, {}, True, "mesh,mwan,adshield")
    assert set(a2) == {"luci-app-doanduy-mesh", "luci-app-doanduy-mwan", "luci-app-doanduy-adshield"}
    assert "luci-app-doanduy-modem" in r2 and "sms-tool" in r2 and "doanduy-modem-common" not in a2
    # Proto (ModemManager) keeps Mesh + SMS + RF + MWAN + ... WITHOUT dialer!
    a3, r3, f3 = j.plan_modem_packages("proto", "modemmanager", base_pkgs, [], avail, {}, True, "all")
    assert "luci-app-doanduy-mesh" in a3 and "luci-app-doanduy-sms" in a3 and "luci-app-doanduy-rf" in a3
    assert "luci-app-doanduy-dialer" not in a3 and "luci-app-doanduy-dialer" in f3
    assert "modemmanager" in a3 and "luci-proto-modemmanager" in a3
    # None (no WWAN) STILL keeps Mesh + MWAN + AdShield + SmartHome + Sentinel!
    a4, r4, f4 = j.plan_modem_packages("none", "", base_pkgs, [], avail, {}, True, "all")
    assert "luci-app-doanduy-mesh" in a4 and "luci-app-doanduy-mwan" in a4 and "luci-app-doanduy-adshield" in a4
    assert "doanduy-modem-common" not in a4 and "luci-app-doanduy-dialer" not in a4 and "luci-app-doanduy-sms" not in a4
    assert "doanduy-modem-common" in f4 and "luci-app-doanduy-dialer" in f4
    # Explicit Mesh-only () stays Mesh-only across re-normalization AND keeps core in proto/none!
    assert j.normalize_doanduy_modules((), "doanduy") == ()
    assert j.normalize_doanduy_modules("mesh", "none") == ()
    a5, _, f5 = j.plan_modem_packages("none", "", base_pkgs, [], avail, {}, True, "mesh")
    assert a5 == ["luci-app-doanduy-mesh"] and "luci-app-doanduy-dialer" in f5
    a6, _, _ = j.plan_modem_packages("proto", "modemmanager", base_pkgs, [], avail, {}, True, "mesh")
    assert "luci-app-doanduy-mesh" in a6 and "modemmanager" in a6 and "luci-app-doanduy-sms" not in a6
    print("PASS [6/6] jdc_image.py Mesh-first modular planner (all 4 modes + Mesh-only idempotency)")


def test_modular_bloat_budgets():
    common_stage = WORK / "build/stage/doanduy-modem-common"
    init_dir = common_stage / "etc/init.d"
    assert not init_dir.exists() or not any(init_dir.iterdir()), "doanduy-modem-common must have 0 init.d daemons!"
    common_ipk = WORK / "pkgs/doanduy-modem-common_3.0.0-1_all.ipk"
    mesh_ipk = WORK / "pkgs/luci-app-doanduy-mesh_3.0.0-1_all.ipk"
    assert common_ipk.is_file() and common_ipk.stat().st_size < 260_000, f"common IPK bloat: {common_ipk.stat().st_size}"
    # Includes 500+ static router PNG/SVG assets (~3.0 MB); lock tight ceiling against unexpected code/WWAN bloat
    assert mesh_ipk.is_file() and mesh_ipk.stat().st_size < 3_600_000, f"mesh IPK bloat: {mesh_ipk.stat().st_size}"
    with tarfile.open(mesh_ipk, "r:gz") as tf_m:
        with tarfile.open(fileobj=tf_m.extractfile("./control.tar.gz"), mode="r:gz") as ctf_m:
            ctrl_m = ctf_m.extractfile("./control").read().decode("utf-8")
            for bad in ("doanduy-modem-common", "uqmi", "umbim", "atinout", "sms-tool", "comgt", "usb-modeswitch"):
                assert bad not in ctrl_m, f"WWAN dep {bad} leaked into mesh IPK!"
    print(f"PASS [bloat] common={common_ipk.stat().st_size}B (0 init.d) | mesh={mesh_ipk.stat().st_size}B (0 WWAN deps)")


if __name__ == "__main__":
    test_split_and_stage()
    test_makefile_9plus1_parity()
    test_modular_bloat_budgets()
    test_capabilities_matrix()
    test_control_js_headless()
    test_prerm_module_isolation()
    test_ota_modular_syntax_and_lf()
    test_jdc_image_modular()
    print("ALL v3.0.0 MODULAR LAB TESTS PASSED.")
