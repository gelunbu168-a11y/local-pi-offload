#!/usr/bin/env bash
# Shared runtime helpers for local-pi-offload Antigravity plugin.
# - Strips proxy env vars to avoid Tailscale ~35s ECONNRESET.
# - Implements macOS-compatible atomic PID slot semaphore (no flock required).
# - Zero hardcoded secrets.

PLUGIN_ROOT="${PI_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PI_CACHE_ROOT="${PI_CACHE_ROOT:-$HOME/.cache/pi-roles}"
GLIMMER_MODEL="Muse-Glimmer-1.5-30B-NVFP4"
QWEN_MODEL="Qwen3.8-Flash-Next"
GLIMMER_CAP="${PI_GLIMMER_CAP:-8}"
QWEN_CAP="${PI_QWEN_CAP:-4}"

pi_clean_env() {
  env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY "$@"
}

_pi_reap_stale() {
  local dir="$1"
  local slot pid
  for slot in "$dir"/slot_*; do
    [[ -d "$slot" ]] || continue
    if [[ -f "$slot/pid" ]]; then
      pid="$(cat "$slot/pid" 2>/dev/null || true)"
      if [[ -z "$pid" ]] || ! kill -0 "$pid" 2>/dev/null; then
        rm -rf "$slot"
      fi
    else
      rm -rf "$slot"
    fi
  done
}

# Acquire a concurrency slot dir (echoes slot path). Waits up to PI_SLOT_WAIT_S seconds.
pi_acquire_slot() {
  local bucket="$1"
  local cap="$2"
  local wait_s="${PI_SLOT_WAIT_S:-60}"
  local dir="$PI_CACHE_ROOT/slots/$bucket"
  mkdir -p "$dir"
  local deadline=$(( $(date +%s) + wait_s ))
  local i slot
  while true; do
    _pi_reap_stale "$dir"
    for (( i=1; i<=cap; i++ )); do
      slot="$dir/slot_$i"
      if mkdir "$slot" 2>/dev/null; then
        echo "$$" > "$slot/pid"
        echo "$slot"
        return 0
      fi
    done
    if (( $(date +%s) >= deadline )); then
      echo "ERROR: $bucket concurrency cap ($cap) reached after ${wait_s}s wait" >&2
      return 75
    fi
    sleep 1
  done
}

pi_release_slot() {
  local slot="${1:-}"
  if [[ -n "$slot" && -d "$slot" ]]; then
    rm -rf "$slot"
  fi
}

pi_check_size_bytes() {
  local f="$1"
  wc -c < "$f" | tr -d ' '
}

pi_str_bytes() {
  LC_ALL=C printf '%s' "${1:-}" | wc -c | tr -d ' '
}

pi_now_s() {
  if command -v perl >/dev/null 2>&1; then
    perl -MTime::HiRes=time -e 'printf "%.3f\n", time' 2>/dev/null || date +%s
  else
    date +%s
  fi
}

pi_elapsed_s() {
  local start="${1:-0}"
  local end
  end="$(pi_now_s)"
  if command -v awk >/dev/null 2>&1; then
    awk -v s="$start" -v e="$end" 'BEGIN { d = e - s; if (d < 0) d = 0; printf "%.3f\n", d }' 2>/dev/null || printf '0\n'
  else
    printf '0\n'
  fi
}

# Zero-content telemetry: logs ONLY {ts,cmd,model,bytes,wall_s,rc}. Never logs prompts/content/env/secrets.
pi_log_usage() {
  local cmd="${1:-unknown}"
  local model="${2:-}"
  local bytes="${3:-0}"
  local wall_s="${4:-0}"
  local rc="${5:-0}"
  local log_file="$PI_CACHE_ROOT/usage.jsonl"
  (
    mkdir -p "$PI_CACHE_ROOT"
    python3 - "$log_file" "$cmd" "$model" "$bytes" "$wall_s" "$rc" <<'PY'
import datetime, json, sys

path, cmd, model, bytes_s, wall_s, rc_s = sys.argv[1:7]
try:
    b = int(bytes_s)
except ValueError:
    b = 0
try:
    w = round(float(wall_s), 3)
except ValueError:
    w = 0.0
try:
    rc = int(rc_s)
except ValueError:
    rc = -1

rec = {
    "ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "cmd": cmd,
    "model": model,
    "bytes": b,
    "wall_s": w,
    "rc": rc,
}
with open(path, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
PY
  ) >/dev/null 2>&1 || true
}
