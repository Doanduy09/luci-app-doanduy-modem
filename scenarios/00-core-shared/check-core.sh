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
