#!/usr/bin/env bash
# Idempotent portable installer for local-pi-offload (Antigravity plugin + local pi dual-model layer).
# Compatible with macOS /bin/bash 3.2+, Python 3.9+, Intel & Apple Silicon.
#
# Usage:
#   ./install.sh [options]
# Options:
#   --dry-run             Print planned actions without writing anything.
#   --force-gemini-md     Overwrite existing ~/.gemini/config/GEMINI.md (backs up first).
#   --skip-gemini-md      Do not create/touch ~/.gemini/config/GEMINI.md.
#   --target-home <dir>   Override HOME (for testing or staged installs).
set -euo pipefail

BUNDLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_PLUGIN="$BUNDLE_DIR/plugin/local-pi-offload"
DRY_RUN=0
FORCE_GEMINI=0
SKIP_GEMINI=0
TARGET_HOME="${HOME:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --force-gemini-md) FORCE_GEMINI=1; shift ;;
    --skip-gemini-md) SKIP_GEMINI=1; shift ;;
    --target-home)
      [[ $# -ge 2 ]] || { echo "ERROR: --target-home requires a directory" >&2; exit 2; }
      TARGET_HOME="$2"
      shift 2
      ;;
    -h|--help)
      sed -n '1,14p' "$0"
      exit 0
      ;;
    *)
      echo "ERROR: unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$TARGET_HOME" ]]; then
  echo "ERROR: HOME is empty; pass --target-home <dir>" >&2
  exit 2
fi

CFG_DIR="$TARGET_HOME/.gemini/config"
DEST_PLUGIN="$CFG_DIR/plugins/local-pi-offload"
DEST_GEMINI="$CFG_DIR/GEMINI.md"
GLOBAL_HOOKS="$CFG_DIR/hooks.json"
CACHE_DIR="$TARGET_HOME/.cache/pi-roles"
BACKUP_ROOT="$TARGET_HOME/.gemini/config/.backups/local-pi-offload-$(date +%Y%m%d-%H%M%S)"

echo "=== local-pi-offload installer ==="
echo "Bundle:      $BUNDLE_DIR"
echo "Target HOME: $TARGET_HOME"
echo "Plugin dest: $DEST_PLUGIN"

# 1. Detect environment tools
PYTHON3_BIN="$(command -v python3 2>/dev/null || true)"
AGY_BIN="$(command -v agy 2>/dev/null || true)"
if [[ -z "$AGY_BIN" && -x "$TARGET_HOME/.local/bin/agy" ]]; then
  AGY_BIN="$TARGET_HOME/.local/bin/agy"
fi
PI_BIN="$(command -v pi 2>/dev/null || true)"
if [[ -z "$PI_BIN" && -x "$TARGET_HOME/.local/bin/pi" ]]; then
  PI_BIN="$TARGET_HOME/.local/bin/pi"
fi

echo "--- Environment probe ---"
echo "macOS:   $(sw_vers -productVersion 2>/dev/null || uname -s) ($(uname -m))"
echo "bash:    ${BASH_VERSION:-unknown}"
echo "python3: ${PYTHON3_BIN:-MISSING} ($( [[ -n "$PYTHON3_BIN" ]] && "$PYTHON3_BIN" --version 2>&1 || echo 'N/A' ))"
echo "agy:     ${AGY_BIN:-MISSING} ($( [[ -n "$AGY_BIN" ]] && "$AGY_BIN" --version 2>&1 || echo 'N/A' ))"
echo "pi:      ${PI_BIN:-MISSING} ($( [[ -n "$PI_BIN" ]] && "$PI_BIN" --version 2>&1 || echo 'N/A' ))"

if [[ -z "$PYTHON3_BIN" ]]; then
  echo "ERROR: python3 not found in PATH. Install Python 3.9+ (e.g. xcode-select --install or brew install python)." >&2
  exit 1
fi
"$PYTHON3_BIN" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' || {
  echo "ERROR: python3 >= 3.9 required." >&2
  exit 1
}

if [[ -z "$AGY_BIN" ]]; then
  echo "WARN: 'agy' CLI not found yet (install Antigravity CLI before running mount verification)."
fi
if [[ -z "$PI_BIN" ]]; then
  echo "WARN: 'pi' CLI not found yet (install pi 1.10+ and configure ~/.pi/agent/models.json before live offloading)."
fi
if [[ -f "$GLOBAL_HOOKS" ]] && grep -q 'orca-status' "$GLOBAL_HOOKS"; then
  echo "INFO: Orca 'orca-status' found in $GLOBAL_HOOKS — WILL NOT BE MODIFIED."
fi

if [[ ! -f "$SRC_PLUGIN/hooks.json.template" ]]; then
  echo "ERROR: missing $SRC_PLUGIN/hooks.json.template" >&2
  exit 1
fi

if (( DRY_RUN )); then
  echo "[DRY-RUN] Would create $DEST_PLUGIN, render hooks.json with $PYTHON3_BIN, chmod +x bin/*, ensure $CACHE_DIR/sessions/sys-curator."
  exit 0
fi

# 2. Backup existing plugin / GEMINI.md if present
if [[ -d "$DEST_PLUGIN" ]]; then
  mkdir -p "$BACKUP_ROOT"
  cp -R "$DEST_PLUGIN" "$BACKUP_ROOT/local-pi-offload"
  echo "Backed up existing plugin -> $BACKUP_ROOT/local-pi-offload"
fi

# 3. Copy plugin tree cleanly
mkdir -p "$CFG_DIR/plugins" "$CACHE_DIR/sessions/sys-curator" "$CACHE_DIR/slots/glimmer" "$CACHE_DIR/slots/qwen"
rm -rf "$DEST_PLUGIN"
mkdir -p "$DEST_PLUGIN"
cp -R "$SRC_PLUGIN/." "$DEST_PLUGIN/"

# 4. Render hooks.json with target machine's exact python3 & plugin path (JSON-escaped safely)
"$PYTHON3_BIN" - "$SRC_PLUGIN/hooks.json.template" "$DEST_PLUGIN/hooks.json" "$PYTHON3_BIN" "$DEST_PLUGIN" << 'PY'
import json, pathlib, shlex, sys
tpl, out, py_bin, plugin_root = sys.argv[1:5]
data = json.loads(pathlib.Path(tpl).read_text(encoding="utf-8"))
cmd = f"{shlex.quote(py_bin)} {shlex.quote(plugin_root + '/bin/read-guard.py')}"
data["pi-read-guard"]["PreToolUse"][0]["hooks"][0]["command"] = cmd
pathlib.Path(out).write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY
rm -f "$DEST_PLUGIN/hooks.json.template"

# 5. Executable permissions + macOS quarantine strip (no-op if absent)
chmod +x "$DEST_PLUGIN"/bin/*
if command -v xattr >/dev/null 2>&1; then
  xattr -dr com.apple.quarantine "$DEST_PLUGIN" 2>/dev/null || true
fi

# 6. Install GEMINI.md safely
if (( ! SKIP_GEMINI )); then
  if [[ ! -f "$DEST_GEMINI" ]]; then
    cp "$BUNDLE_DIR/templates/GEMINI.md" "$DEST_GEMINI"
    echo "Installed $DEST_GEMINI"
  elif (( FORCE_GEMINI )); then
    mkdir -p "$BACKUP_ROOT"
    cp "$DEST_GEMINI" "$BACKUP_ROOT/GEMINI.md"
    cp "$BUNDLE_DIR/templates/GEMINI.md" "$DEST_GEMINI"
    echo "Backed up & replaced $DEST_GEMINI (backup: $BACKUP_ROOT/GEMINI.md)"
  else
    echo "INFO: $DEST_GEMINI already exists — left untouched (pass --force-gemini-md to replace)."
  fi
fi

# 7. Ensure clean check of ~/.pi/agent configs (never overwrite secrets)
if [[ ! -f "$TARGET_HOME/.pi/agent/models.json" ]]; then
  echo "NEXT STEP: Configure $TARGET_HOME/.pi/agent/models.json (see templates/pi-models.example.json — zero secrets in bundle)."
fi
if [[ ! -f "$TARGET_HOME/.pi/agent/settings.json" ]]; then
  echo "NEXT STEP: Configure $TARGET_HOME/.pi/agent/settings.json (see templates/pi-settings.example.json)."
fi

echo "=== Install complete ==="
echo "Run calibration next:"
echo "  HOME=\"$TARGET_HOME\" \"$BUNDLE_DIR/verify.sh\""
