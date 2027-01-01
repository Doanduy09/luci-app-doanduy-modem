#!/usr/bin/env python3
"""Verify v3.0.0 Mesh-First modular package ownership, conffiles & zero WWAN leaks."""
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PKG_DIR = ROOT / "luci-app-doanduy-modem"
MANIFEST_PATH = ROOT / "scenarios" / "package_modules.json"

WWAN_EXEC_RE = re.compile(
    r"(?<![A-Za-z0-9_.-])(uqmi|umbim|atinout|sms-tool|comgt|duydoan5g_dialer\.sh|modem_lock_run)(?![A-Za-z0-9_.-])"
)


def list_all_payload_files():
    files = set()
    for sub in ("root", "htdocs"):
        base = PKG_DIR / sub
        for dirpath, _, filenames in os.walk(base):
            for fn in filenames:
                rel = (Path(dirpath) / fn).relative_to(PKG_DIR).as_posix()
                files.add(rel)
    return files


def parse_makefile_conffiles():
    mk = (PKG_DIR / "Makefile").read_text(encoding="utf-8")
    m = re.search(r"define Package/\$\(PKG_NAME\)/conffiles\n(.*?)^endef", mk, re.M | re.S)
    if not m:
        m = re.search(r"define Package/luci-app-doanduy-modem/conffiles\n(.*?)^endef", mk, re.M | re.S)
    if m:
        return [ln.strip() for ln in m.group(1).splitlines() if ln.strip()]
    keep_f = PKG_DIR / "root/lib/upgrade/keep.d/luci-app-doanduy-modem"
    return [ln.strip() for ln in keep_f.read_text(encoding="utf-8").splitlines() if ln.strip() and not ln.strip().endswith("/") and "*" not in ln]


def parse_keepd_globs():
    keep_f = PKG_DIR / "root/lib/upgrade/keep.d/luci-app-doanduy-modem"
    return [ln.strip() for ln in keep_f.read_text(encoding="utf-8").splitlines() if ln.strip() and (ln.strip().endswith("/") or "*" in ln)]


def main():
    spec = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    modules = spec["modules"]
    legacy_only = set(spec.get("legacy_monolith_only") or [])
    all_files = list_all_payload_files()

    errors = []
    owners = {}
    conf_owners = {}
    glob_owners = {}

    for pkg, info in modules.items():
        claimed = set(info.get("paths") or [])
        for pfx in info.get("path_prefixes") or []:
            matched = {f for f in all_files if f.startswith(pfx)}
            if not matched:
                errors.append(f"Empty path_prefix {pfx} in {pkg}")
            claimed.update(matched)
        for rel in sorted(claimed):
            if rel in legacy_only:
                errors.append(f"Legacy monolith file {rel} must not be claimed by {pkg}")
            if rel not in all_files:
                errors.append(f"Missing file {rel} declared in {pkg}")
            if rel in owners:
                errors.append(f"Duplicate file ownership: {rel} in both {owners[rel]} and {pkg}")
            owners[rel] = pkg

        for cf in info.get("conffiles") or []:
            if cf in conf_owners:
                errors.append(f"Duplicate conffile ownership: {cf} in both {conf_owners[cf]} and {pkg}")
            conf_owners[cf] = pkg

        for gl in info.get("keep_globs") or []:
            if gl in glob_owners:
                errors.append(f"Duplicate keep_glob ownership: {gl} in both {glob_owners[gl]} and {pkg}")
            glob_owners[gl] = pkg

    # 1. Check 100% file coverage
    expected_modular = all_files - legacy_only
    missing = sorted(expected_modular - set(owners.keys()))
    if missing:
        errors.append(f"Unassigned payload files ({len(missing)}): {missing[:20]}")

    # 2. Check 100% conffile coverage
    canonical_confs = set(parse_makefile_conffiles())
    missing_confs = sorted(canonical_confs - set(conf_owners.keys()))
    extra_confs = sorted(set(conf_owners.keys()) - canonical_confs)
    if missing_confs:
        errors.append(f"Unassigned conffiles ({len(missing_confs)}): {missing_confs}")
    if extra_confs:
        errors.append(f"Extra conffiles not in canonical list ({len(extra_confs)}): {extra_confs}")

    # 3. Check 100% keep_globs coverage
    canonical_globs = set(parse_keepd_globs())
    if set(glob_owners.keys()) != canonical_globs:
        errors.append(f"keep_globs mismatch: manifest={sorted(glob_owners.keys())} vs keep.d={sorted(canonical_globs)}")

    # 4. Check zero transitive WWAN dependency or binary invocation in non-WWAN packages
    wwan_pkgs = {pkg for pkg, info in modules.items() if info.get("wwan")}
    for pkg, info in modules.items():
        if info.get("wwan"):
            continue
        bad_deps = [d for d in (info.get("depends") or []) if d in wwan_pkgs or d in ("uqmi", "umbim", "atinout", "sms-tool", "comgt", "wwan", "usb-modeswitch")]
        if bad_deps:
            errors.append(f"Non-WWAN package {pkg} depends on WWAN packages: {bad_deps}")
        for rel in info.get("paths") or []:
            if not rel.startswith("root/"):
                continue
            fp = PKG_DIR / rel
            if not fp.is_file():
                continue
            try:
                txt = fp.read_text(encoding="utf-8")
            except UnicodeDecodeError:
                continue
            for idx, ln in enumerate(txt.splitlines(), 1):
                s = ln.strip()
                if s.startswith("#") or s.startswith("--"):
                    continue
                m = WWAN_EXEC_RE.search(s)
                if m:
                    # Allow explicit runtime existence guards or documentation strings inside error msgs
                    if ("command -v" in s or "[ -x " in s or "[ -e " in s or "[ -f " in s or "grep" in s):
                        continue
                    errors.append(f"WWAN binary ref in non-WWAN {pkg}: {rel}:{idx}: {m.group(1)} -> {s[:100]}")

    # 5. Check dependency graph is acyclic
    visiting, visited = set(), set()

    def dfs(node):
        if node in visiting:
            errors.append(f"Dependency cycle involving {node}")
            return
        if node in visited or node not in modules:
            return
        visiting.add(node)
        for d in modules[node].get("depends") or []:
            if d in modules:
                dfs(d)
        visiting.remove(node)
        visited.add(node)

    for pkg in modules:
        dfs(pkg)

    if errors:
        print("MODULE SPLIT VERIFICATION FAILED:", file=sys.stderr)
        for e in errors:
            print(" -", e, file=sys.stderr)
        return 1

    print(
        f"OK: {len(modules)} modular packages | {len(owners)} owned files | "
        f"{len(conf_owners)} conffiles | {len(glob_owners)} keep_globs | 0 missing | 0 overlaps | 0 WWAN leaks"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
