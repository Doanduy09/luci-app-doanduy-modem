#!/usr/bin/env sh
# [VERIFIED-GOLDEN: modular-scenario-runner-sh | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
# Isolated Per-Scenario Validator & Deployer for Linux / GitHub Actions CI
set -eu

ACTION="${1:-check}"
TARGET_GROUP="${2:-all}"
ROUTER_HOST="${3:-192.168.1.1}"

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

check_one_group() {
  grp_dir="$1"
  grp_name="$(basename "$grp_dir")"
  manifest="$grp_dir/manifest.json"
  [ -f "$manifest" ] || { echo "Missing $manifest" >&2; exit 1; }

  echo ">> [SCENARIO CHECK] $grp_name"
  python3 - "$manifest" << 'PYEOF'
import json, os, subprocess, sys

manifest_path = sys.argv[1]
data = json.load(open(manifest_path, "r", encoding="utf-8"))
for item in data["files"]:
    p = item["repo"]
    if not os.path.isfile(p):
        print(f"  [FAIL] Missing file: {p}", file=sys.stderr)
        sys.exit(1)
    raw = open(p, "rb").read()
    if bytes([13]) in raw:
        print(f"  [FAIL] CRLF line endings detected in: {p}", file=sys.stderr)
        sys.exit(1)
    first_line = raw.splitlines()[0].decode("utf-8", errors="ignore") if raw else ""
    if p.endswith(".json"):
        json.loads(raw.decode("utf-8"))
    elif p.endswith(".js"):
        subprocess.run(["node", "--check", p], check=True)
    elif p.endswith(".lua") or "lua" in first_line:
        lua_cmd = "luac5.1" if subprocess.run(["sh", "-c", "command -v luac5.1"], capture_output=True).returncode == 0 else "luac"
        if subprocess.run(["sh", "-c", f"command -v {lua_cmd}"], capture_output=True).returncode == 0:
            subprocess.run([lua_cmd, "-p", p], check=True)
    elif p.endswith(".sh") or "/bin/sh" in first_line or "/etc/rc.common" in first_line or "/etc/hotplug.d/" in p or "/etc/rc.button/" in p:
        subprocess.run(["sh", "-n", p], check=True)
    print(f"  [OK] {p}")
PYEOF
}

if [ "$ACTION" = "list" ]; then
  for d in "$SCRIPT_DIR"/[0-9][0-9]-*; do
    [ -d "$d" ] && basename "$d"
  done
  exit 0
fi

if [ "$ACTION" = "check" ]; then
  if [ "$TARGET_GROUP" = "all" ]; then
    count=0
    for d in "$SCRIPT_DIR"/[0-9][0-9]-*; do
      if [ -d "$d" ]; then
        check_one_group "$d"
        count=$((count + 1))
      fi
    done
    echo "Static checks passed for $count scenario groups."
    if command -v node >/dev/null 2>&1 && [ -f "$SCRIPT_DIR/golden_lock.mjs" ] && [ -f "$SCRIPT_DIR/golden_lock.json" ]; then
      if [ "${GITHUB_EVENT_NAME:-}" = "push" ] && [ "${GITHUB_REF:-}" = "refs/heads/main" ]; then
        node "$SCRIPT_DIR/golden_lock.mjs" check --ci
      else
        node "$SCRIPT_DIR/golden_lock.mjs" check
      fi
    fi
  else
    check_one_group "$SCRIPT_DIR/$TARGET_GROUP"
  fi
  exit 0
fi

echo "Usage: sh scenarios/run_scenario.sh [list|check] [all|00-core-shared|01-dialer-watchdog|...]" >&2
exit 1
# [/VERIFIED-GOLDEN]
