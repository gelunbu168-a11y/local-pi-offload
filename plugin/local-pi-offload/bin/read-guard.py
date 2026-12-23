#!/usr/bin/env python3
"""Antigravity PreToolUse hook: gate unranged read_file on large text files.

Safety invariants:
1. If running inside Orca (ORCA_PANE_KEY / ORCA_AGENT_PANE), immediately allow (zero impact on Orca-managed panes).
2. Always allow non-existent files, binary/media/document/spreadsheet types, and small ranged reads (<= 120 lines).
3. Block only unranged (or >120-line) reads of plain-text files strictly larger than PI_READ_GUARD_BYTES (default 8192B).
4. Strictly outputs valid protojson and fails open on any unexpected error.
"""
import datetime
import json
import os
import sys

def _env_int(name: str, default: int, min_val: int = 1) -> int:
    raw = os.environ.get(name)
    if raw is None:
        return default
    try:
        val = int(raw.strip())
    except (TypeError, ValueError):
        return default
    return val if val >= min_val else default


THRESHOLD_BYTES = _env_int("PI_READ_GUARD_BYTES", 8192)
MAX_RANGE_LINES = _env_int("PI_READ_GUARD_LINES", 120)
CACHE_ROOT = os.environ.get("PI_CACHE_ROOT", os.path.expanduser("~/.cache/pi-roles"))

ALLOW_EXTS = {
    ".png", ".jpg", ".jpeg", ".webp", ".heic", ".heif", ".gif", ".ico",
    ".pdf", ".doc", ".docx", ".ppt", ".pptx", ".odt", ".odp",
    ".xls", ".xlsx", ".ods",
    ".mp3", ".wav", ".m4a", ".aac", ".ogg", ".opus", ".flac",
    ".mp4", ".webm", ".mov",
    ".zip", ".tar", ".gz", ".7z", ".wasm", ".bin", ".sqlite", ".db",
}


def log_usage(decision: str, size: int = 0) -> None:
    """Append minimal zero-content telemetry record; never breaks fail-open."""
    try:
        os.makedirs(CACHE_ROOT, exist_ok=True)
        rec = {
            "ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "cmd": "read-guard",
            "decision": decision,
            "bytes": int(size),
        }
        with open(os.path.join(CACHE_ROOT, "usage.jsonl"), "a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
    except Exception:
        pass


def emit(decision: str, reason: str = "") -> None:
    payload = {"decision": decision}
    if reason:
        payload["reason"] = reason
    sys.stdout.write(json.dumps(payload, ensure_ascii=False))
    sys.stdout.flush()


def main() -> None:
    # 1. Orca isolation guard: never affect any Orca-launched Antigravity pane.
    if os.environ.get("ORCA_PANE_KEY") or os.environ.get("ORCA_AGENT_PANE"):
        emit("allow")
        return

    raw = sys.stdin.read()
    if not raw.strip():
        emit("allow")
        return

    data = json.loads(raw)
    tc = data.get("toolCall") or {}
    name = tc.get("name") or ""
    if name != "read_file":
        emit("allow")
        return

    args = tc.get("args") or {}
    path = args.get("Path") or args.get("path") or ""
    if isinstance(path, str):
        path = path.strip().strip('"')
    if not path or not isinstance(path, str) or not os.path.isfile(path):
        emit("allow")
        return

    # 2. Allow media / docs / binary formats handled natively by read_file.
    size = 0
    try:
        size = os.path.getsize(path)
    except OSError:
        size = 0

    _, ext = os.path.splitext(path.lower())
    if ext in ALLOW_EXTS:
        log_usage("allow", size)
        emit("allow")
        return

    # 3. Allow small targeted line ranges (grep -n back-verification; accept int or numeric str).
    def _to_int(v):
        if isinstance(v, bool):
            return None
        if isinstance(v, int):
            return v
        if isinstance(v, str) and v.strip().isdigit():
            return int(v.strip())
        return None

    start = _to_int(args.get("StartLine"))
    end = _to_int(args.get("EndLine"))
    if start is not None and end is not None and start >= 1 and end >= start:
        if (end - start + 1) <= MAX_RANGE_LINES:
            log_usage("allow", size)
            emit("allow")
            return

    # 4. Gate large unranged (or oversized range) text reads.
    if size > THRESHOLD_BYTES:
        base = os.path.basename(path)
        reason = (
            f"[local-pi-offload] 拦截直读大文本 {base} ({size}B > {THRESHOLD_BYTES}B，未限定 <={MAX_RANGE_LINES} 行范围)。"
            f"请先用本地 pi 压薄/侦察：~/.gemini/config/plugins/local-pi-offload/bin/pi-digest \"{path}\" \"<提取要求>\" "
            f"或 pi-scout，再用 grep -n + StartLine/EndLine (<= {MAX_RANGE_LINES} 行) 局部回核。"
        )
        log_usage("deny", size)
        emit("deny", reason)
        return

    log_usage("allow", size)
    emit("allow")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        # Fail-open safety: never break read_file if hook encounters unexpected input.
        emit("allow")
