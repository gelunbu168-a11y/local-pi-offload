#!/usr/bin/env bash
# 5-gate read-only acceptance checker for local-pi-offload.
# Usage: check-acceptance.sh
# Optional env overrides (for isolated negative self-tests):
#   PI_PLUGIN_ROOT   Target plugin directory (default: script parent dir)
#   PI_SKIP_MOUNT=1  Skip live `agy plugin list` / global hooks.json check
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="${PI_PLUGIN_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
BIN_DIR="$PLUGIN_ROOT/bin"
GLOBAL_HOOKS="${PI_GLOBAL_HOOKS:-$HOME/.gemini/config/hooks.json}"
AGY_BIN="${AGY_BIN:-$(command -v agy 2>/dev/null || echo "$HOME/.local/bin/agy")}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pi-accept.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS=0
FAIL=0
ok()  { printf '[PASS] %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL + 1)); }

# --- Gate 1: Syntax (bash -n & python3 py_compile) ---
g1_ok=1
for f in "$BIN_DIR"/*.sh "$BIN_DIR"/pi-*; do
  [[ -e "$f" ]] || continue
  [[ "$f" == *.py ]] && continue
  # Skip Python scripts named without .py extension (e.g. pi-stats)
  if head -n 1 "$f" 2>/dev/null | grep -q 'python'; then
    if ! python3 - "$f" "$TMP_DIR" <<'PY' 2>/dev/null; then
import os, py_compile, sys
src, tmp = sys.argv[1], sys.argv[2]
py_compile.compile(src, cfile=os.path.join(tmp, os.path.basename(src) + ".pyc"), doraise=True)
PY
      bad "gate1 python syntax: $(basename "$f")"
      g1_ok=0
    fi
    continue
  fi
  if ! bash -n "$f" 2>/dev/null; then
    bad "gate1 bash -n: $(basename "$f")"
    g1_ok=0
  fi
done
for f in "$BIN_DIR"/*.py; do
  [[ -e "$f" ]] || continue
  if ! python3 - "$f" "$TMP_DIR" <<'PY' 2>/dev/null; then
import os, py_compile, sys
src, tmp = sys.argv[1], sys.argv[2]
py_compile.compile(src, cfile=os.path.join(tmp, os.path.basename(src) + ".pyc"), doraise=True)
PY
    bad "gate1 py_compile: $(basename "$f")"
    g1_ok=0
  fi
done
(( g1_ok )) && ok "gate1 syntax (bash -n & py_compile)"

# --- Gate 2: JSON validity ---
g2_ok=1
for jf in "$PLUGIN_ROOT/plugin.json" "$PLUGIN_ROOT/hooks.json"; do
  if [[ ! -f "$jf" ]]; then
    bad "gate2 missing JSON: $(basename "$jf")"
    g2_ok=0
    continue
  fi
  if ! python3 -m json.tool "$jf" >/dev/null 2>&1; then
    bad "gate2 invalid JSON: $(basename "$jf")"
    g2_ok=0
  fi
done
(( g2_ok )) && ok "gate2 JSON (plugin.json & hooks.json)"

# --- Gate 3: read-guard.py boundary tests + wrapper PI_DRY_RUN=1 ---
g3_ok=1
RG="$BIN_DIR/read-guard.py"
if [[ ! -f "$RG" ]]; then
  bad "gate3 missing read-guard.py"
  g3_ok=0
else
  if ! python3 - "$RG" "$TMP_DIR" <<'PY'; then
import json, os, subprocess, sys

rg, tmp = sys.argv[1], sys.argv[2]
cache_dir = os.path.join(tmp, "rg_cache")

big_txt = os.path.join(tmp, "big.txt")
with open(big_txt, "w", encoding="utf-8") as fh:
    fh.write(("line content abcdefghij\n") * 500)  # > 8192B

small_txt = os.path.join(tmp, "small.txt")
with open(small_txt, "w", encoding="utf-8") as fh:
    fh.write("tiny\n")

big_png = os.path.join(tmp, "big.png")
with open(big_png, "wb") as fh:
    fh.write(b"\x89PNG" + b"\x00" * 10000)

big_pdf = os.path.join(tmp, "big.pdf")
with open(big_pdf, "wb") as fh:
    fh.write(b"%PDF-1.4\n" + b"0" * 10000)

big_svg = os.path.join(tmp, "big.svg")
with open(big_svg, "w", encoding="utf-8") as fh:
    fh.write("<svg>" + ("<rect/>" * 1500) + "</svg>\n")  # XML plain text > 8192B

def run_rg(payload_str, extra_env=None):
    env = os.environ.copy()
    env.pop("ORCA_PANE_KEY", None)
    env.pop("ORCA_AGENT_PANE", None)
    env["PI_CACHE_ROOT"] = cache_dir
    if extra_env:
        env.update(extra_env)
    res = subprocess.run(
        ["python3", rg],
        input=payload_str,
        text=True,
        capture_output=True,
        env=env,
        timeout=5,
    )
    assert res.returncode == 0, f"rc={res.returncode} stderr={res.stderr}"
    obj = json.loads(res.stdout)
    assert obj.get("decision") in ("allow", "deny"), f"bad decision: {obj}"
    return obj["decision"]

def call(path, start=None, end=None):
    args = {"Path": path}
    if start is not None:
        args["StartLine"] = start
    if end is not None:
        args["EndLine"] = end
    return json.dumps({"toolCall": {"name": "read_file", "args": args}})

cases = [
    ("orca_pane_key", call(big_txt), {"ORCA_PANE_KEY": "pane-1"}, "allow"),
    ("orca_agent_pane", call(big_txt), {"ORCA_AGENT_PANE": "1"}, "allow"),
    ("big_unranged", call(big_txt), None, "deny"),
    ("big_range_int_120", call(big_txt, 1, 120), None, "allow"),
    ("big_range_str_120", call(big_txt, "10", "129"), None, "allow"),
    ("big_range_121", call(big_txt, 1, 121), None, "deny"),
    ("big_quoted_path_unranged", call(f'"{big_txt}"'), None, "deny"),
    ("big_quoted_path_ranged", call(f'"{big_txt}"', "1", "20"), None, "allow"),
    ("small_file", call(small_txt), None, "allow"),
    ("big_png", call(big_png), None, "allow"),
    ("big_pdf", call(big_pdf), None, "allow"),
    ("big_svg_unranged", call(big_svg), None, "deny"),
    ("big_svg_ranged", call(big_svg, 1, 20), None, "allow"),
    ("env_bad_bytes_big", call(big_txt), {"PI_READ_GUARD_BYTES": "abc"}, "deny"),
    ("env_zero_bytes_small", call(small_txt), {"PI_READ_GUARD_BYTES": "0"}, "allow"),
    ("env_bad_lines_120", call(big_txt, 1, 120), {"PI_READ_GUARD_LINES": "bad"}, "allow"),
    ("env_neg_lines_121", call(big_txt, 1, 121), {"PI_READ_GUARD_LINES": "-5"}, "deny"),
    ("bad_json_fail_open", "{not-json", None, "allow"),
    ("missing_file", call(os.path.join(tmp, "nope.txt")), None, "allow"),
]

failures = []
for name, payload, env, expected in cases:
    got = run_rg(payload, env)
    if got != expected:
        failures.append(f"{name}: expected {expected}, got {got}")

if failures:
    for msg in failures:
        print("  UNIT FAIL:", msg, file=sys.stderr)
    sys.exit(1)
PY
    bad "gate3 read-guard.py boundary tests"
    g3_ok=0
  fi
fi

# Dry-run wrapper smoke checks
SMALL_IN="$TMP_DIR/in_small.txt"
BIG_IN="$TMP_DIR/in_big_over90k.txt"
printf 'hello world\n' > "$SMALL_IN"
python3 -c 'import sys; sys.stdout.write("a" * 90500)' > "$BIG_IN"
WRAP_ENV=(PI_DRY_RUN=1 PI_PLUGIN_ROOT="$PLUGIN_ROOT" PI_CACHE_ROOT="$TMP_DIR/wrap_cache")

check_dry() {
  local label="$1"; shift
  local out
  if ! out="$(env "${WRAP_ENV[@]}" "$@" 2>&1)"; then
    bad "gate3 dry-run $label (rc!=0)"
    g3_ok=0
    return
  fi
  if [[ "$out" != DRY_RUN:* ]]; then
    bad "gate3 dry-run $label (missing DRY_RUN prefix)"
    g3_ok=0
  fi
}

check_dry "pi-digest" "$BIN_DIR/pi-digest" "$SMALL_IN" "summarize"
if grep -q -- '--json' "$BIN_DIR/pi-digest" 2>/dev/null; then
  check_dry "pi-digest --json" "$BIN_DIR/pi-digest" --json "$SMALL_IN" "summarize"
fi
check_dry "pi-scout" "$BIN_DIR/pi-scout" "find files"
check_dry "pi-scout --bash" "$BIN_DIR/pi-scout" --bash "run wc"
check_dry "pi-judge" "$BIN_DIR/pi-judge" "$SMALL_IN" "audit"
check_dry "pi-role sys-curator" "$BIN_DIR/pi-role" sys-curator "status"
if [[ -x "$BIN_DIR/pi-redteam" ]]; then
  check_dry "pi-redteam" "$BIN_DIR/pi-redteam" "$SMALL_IN" "redteam"
  # Verify >90KB guard returns exit 64
  rc=0
  env "${WRAP_ENV[@]}" "$BIN_DIR/pi-redteam" "$BIG_IN" "redteam" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 64 ]]; then
    bad "gate3 pi-redteam >90KB expected rc=64 got rc=$rc"
    g3_ok=0
  fi
fi

# Verify pi-judge >90KB guard returns exit 64
jrc=0
env "${WRAP_ENV[@]}" "$BIN_DIR/pi-judge" "$BIG_IN" "audit" >/dev/null 2>&1 || jrc=$?
if [[ "$jrc" -ne 64 ]]; then
  bad "gate3 pi-judge >90KB expected rc=64 got rc=$jrc"
  g3_ok=0
fi

(( g3_ok )) && ok "gate3 unit tests (read-guard.py & wrappers PI_DRY_RUN=1)"

# --- Gate 4: Mount & Orca coexistence ---
if [[ "${PI_SKIP_MOUNT:-0}" == "1" ]]; then
  ok "gate4 mount check (skipped via PI_SKIP_MOUNT=1)"
else
  g4_ok=1
  if command -v "$AGY_BIN" >/dev/null 2>&1; then
    AGY_LIST="$("$AGY_BIN" plugin list 2>&1 || true)"
  elif command -v agy >/dev/null 2>&1; then
    AGY_LIST="$(agy plugin list 2>&1 || true)"
  else
    AGY_LIST=""
  fi
  if ! printf '%s\n' "$AGY_LIST" | grep -q 'local-pi-offload (enabled)'; then
    bad "gate4 agy plugin list missing 'local-pi-offload (enabled)'"
    g4_ok=0
  fi
  if [[ -f "$GLOBAL_HOOKS" ]] && grep -q 'orca-status' "$GLOBAL_HOOKS"; then
    (( g4_ok )) && ok "gate4 mount & Orca hooks.json coexistence"
  elif [[ -f "$GLOBAL_HOOKS" ]]; then
    (( g4_ok )) && ok "gate4 mount (global hooks.json present; no orca-status detected)"
  else
    (( g4_ok )) && ok "gate4 mount (no Orca global hooks.json on this machine)"
  fi
fi

# --- Gate 5: Zero-secret regex scan (counts only; NEVER prints matched lines) ---
SECRET_HITS="$(python3 - "$PLUGIN_ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
# Construct patterns dynamically so this file never triggers its own scanner.
patterns = [
    re.compile("sk" + r"-[A-Za-z0-9_-]{20,}"),
    re.compile("AI" + r"za[0-9A-Za-z_-]{35}"),
    re.compile("gh" + r"[pousr]_[A-Za-z0-9]{20,}"),
    re.compile("AK" + r"IA[0-9A-Z]{16}"),
    re.compile("xox" + r"[baprs]-[A-Za-z0-9-]{20,}"),
    re.compile("Bea" + r"rer\s+[A-Za-z0-9._-]{20,}"),
    re.compile("-----BE" + r"GIN [A-Z ]*PRIVATE KEY-----"),
]
skip_dirs = {"__pycache__", ".git"}
skip_exts = {".pyc", ".png", ".jpg", ".jpeg", ".pdf", ".zip"}

total = 0
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if d not in skip_dirs]
    for fn in filenames:
        if os.path.splitext(fn.lower())[1] in skip_exts:
            continue
        fp = os.path.join(dirpath, fn)
        try:
            with open(fp, "r", encoding="utf-8", errors="ignore") as fh:
                for line in fh:
                    for pat in patterns:
                        if pat.search(line):
                            total += 1
                            break
        except OSError:
            pass
print(total)
PY
)"
if [[ "$SECRET_HITS" -eq 0 ]]; then
  ok "gate5 zero-secret scan (0 hits)"
else
  bad "gate5 zero-secret scan ($SECRET_HITS hits; suppressed for safety)"
fi

printf 'SUMMARY: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
