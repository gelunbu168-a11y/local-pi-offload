#!/usr/bin/env bash
# Cross-macOS calibration & end-to-end verification script for local-pi-offload.
#
# Usage:
#   ./verify.sh             # Offline + mount checks (fast, zero LLM tokens)
#   ./verify.sh --live      # Also run live Glimmer/Qwen/sys-curator/agy-hook checks (uses local LLM)
#   ./verify.sh --skip-mount # Skip `agy plugin list` check (e.g., sandbox HOME test)
set -euo pipefail

LIVE=0
SKIP_MOUNT=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --live) LIVE=1; shift ;;
    --skip-mount) SKIP_MOUNT=1; shift ;;
    -h|--help)
      sed -n '1,8p' "$0"
      exit 0
      ;;
    *) echo "ERROR: unknown flag: $1" >&2; exit 2 ;;
  esac
done

PLUGIN_ROOT="${PI_PLUGIN_ROOT:-$HOME/.gemini/config/plugins/local-pi-offload}"
BIN="$PLUGIN_ROOT/bin"
if [[ ! -d "$BIN" ]]; then
  echo "ERROR: plugin not installed at $PLUGIN_ROOT (run ./install.sh first)" >&2
  exit 1
fi

echo "=== 0. Environment Snapshot ==="
echo "OS:      $(sw_vers -productName 2>/dev/null || uname -s) $(sw_vers -productVersion 2>/dev/null || uname -r) ($(uname -m))"
echo "bash:    ${BASH_VERSION:-unknown}"
echo "python3: $(python3 --version 2>&1)"
echo "pi:      $(command -v pi >/dev/null 2>&1 && (pi --version 2>/dev/null || echo 'FOUND_BUT_FAILED(check node in PATH)') || echo 'MISSING')"
echo "agy:     $(command -v agy >/dev/null 2>&1 && agy --version 2>&1 || echo 'MISSING')"

echo "=== 1. check-acceptance.sh (5 gates) ==="
PI_SKIP_MOUNT="$SKIP_MOUNT" "$BIN/check-acceptance.sh"

echo "=== 2. memory-lint.py (read-only) ==="
python3 "$BIN/memory-lint.py" "$PLUGIN_ROOT/roles/sys-curator/memory.md"

echo "=== 3. verify-cites.py (true + fake + fenced JSON) ==="
python3 - "$BIN/verify-cites.py" "$PLUGIN_ROOT/plugin.json" << 'PY'
import json, subprocess, sys
vc, target = sys.argv[1], sys.argv[2]
sample = "```json\n" + json.dumps({
    "summary": "calibration",
    "claims": [
        {"text": "valid", "file": target, "line": 2, "quote": "local-pi-offload"},
        {"text": "fake", "file": target, "line": 2, "quote": "DEFINITELY_NOT_HERE_12345"}
    ]
}, ensure_ascii=False) + "\n```"
r1 = subprocess.run(["python3", vc, "-"], input=sample, text=True, capture_output=True)
r2 = subprocess.run(["python3", vc, "-", "--strict"], input=sample, text=True, capture_output=True)
assert r1.returncode == 0 and "1/2" in r1.stdout and "UNVERIFIED" in r1.stdout, r1.stdout
assert r2.returncode != 0, "strict mode must fail on unverified claim"
print("verify-cites.py calibration OK (normal rc=0, strict rc=" + str(r2.returncode) + ")")
PY

echo "=== 4. read-guard.py string-range, quoted-path & .svg checks ==="
TMP_BIG="$(mktemp "${TMPDIR:-/tmp}/pi_cal_big.XXXXXX.txt")"
TMP_SVG="$(mktemp "${TMPDIR:-/tmp}/pi_cal_big.XXXXXX.svg")"
python3 - "$BIN/read-guard.py" "$TMP_BIG" "$TMP_SVG" << 'PY'
import json, os, subprocess, sys
guard, big, svg = sys.argv[1:4]
with open(big, "w") as f:
    f.write(("line of text for guard calibration\n") * 400)
with open(svg, "w") as f:
    f.write("<svg>" + ("x" * 10000) + "</svg>")
def run(args, extra_env=None):
    env = os.environ.copy()
    env.pop("ORCA_PANE_KEY", None)
    env.pop("ORCA_AGENT_PANE", None)
    if extra_env:
        env.update(extra_env)
    r = subprocess.run(["python3", guard], input=json.dumps({"toolCall": {"name": "read_file", "args": args}}), text=True, capture_output=True, env=env, timeout=5)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)
try:
    assert run({"Path": big})["decision"] == "deny"
    assert run({"Path": svg})["decision"] == "deny", ".svg must NOT bypass text guard"
    assert run({"Path": f'"{big}"', "StartLine": "1", "EndLine": "80"})["decision"] == "allow"
    assert run({"Path": big}, {"ORCA_PANE_KEY": "pane_test"})["decision"] == "allow"
    assert run({"Path": big}, {"PI_READ_GUARD_BYTES": "not-a-number"})["decision"] == "deny", "invalid env int must fall back cleanly"
    print("read-guard.py calibration OK (deny/svg/str-range/orca-bypass/bad-env)")
finally:
    for p in (big, svg):
        if os.path.exists(p):
            os.remove(p)
PY

echo "=== 5. pi-judge / pi-redteam oversized guard (>90KB -> rc 64) ==="
TMP_HUGE="$(mktemp "${TMPDIR:-/tmp}/pi_cal_huge.XXXXXX.txt")"
python3 -c "import sys; open(sys.argv[1],'w').write('a'*95000)" "$TMP_HUGE"
set +e
"$BIN/pi-judge" "$TMP_HUGE" "test" >/dev/null 2>&1; jrc=$?
"$BIN/pi-redteam" "$TMP_HUGE" "test" >/dev/null 2>&1; rrc=$?
set -e
rm -f "$TMP_HUGE"
[[ "$jrc" -eq 64 && "$rrc" -eq 64 ]] || { echo "FAIL: expected rc=64, got judge=$jrc redteam=$rrc" >&2; exit 1; }
echo "oversized guards OK (judge=64, redteam=64)"

echo "=== 6. pi-stats check ==="
"$BIN/pi-stats"

if (( ! LIVE )); then
  echo "=== OFFLINE CALIBRATION PASSED ==="
  echo "Tip: run '$0 --live' once pi & local-gateway are configured to verify real Glimmer/Qwen/agy hook calls."
  exit 0
fi

echo "=== 7. LIVE SMOKE TESTS (--live) ==="
TMP_LIVE="$(mktemp -d "${TMPDIR:-/tmp}/pi_live.XXXXXX")"
trap 'rm -rf "$TMP_LIVE"' EXIT
"$BIN/pi-digest" --json "$PLUGIN_ROOT/roles/sys-curator/roadmap.md" "Extract 2 facts as strict JSON with keys summary and claims(text,file,line,quote)." > "$TMP_LIVE/digest.json"
python3 "$BIN/verify-cites.py" "$TMP_LIVE/digest.json"
"$BIN/pi-role" sys-curator "用<=100字复述你的核心职责和当前版本。" > "$TMP_LIVE/curator.out"
cat "$TMP_LIVE/curator.out"

if command -v agy >/dev/null 2>&1; then
  BIG_TEST="$TMP_LIVE/big.txt"
  python3 -c "import sys; open(sys.argv[1],'w').write('hello\n'*2000)" "$BIG_TEST"
  echo "--- Live agy PreToolUse hook test ---"
  agy -p "请直接调用 read_file 工具（不要传 StartLine 和 EndLine，也不要先跑 run_command）读取 $BIG_TEST ，只回答成功还是被 PreToolUse 拦截并贴出提示原文。" --output-format text
else
  echo "SKIP: agy CLI not in PATH for live hook test."
fi

echo "=== LIVE CALIBRATION PASSED ==="
