#!/usr/bin/env python3
import argparse
import json
import re
import sys
from datetime import date
from pathlib import Path

DATE_RE = re.compile(r"^- (\d{4}-\d{2}-\d{2})\s+\S")
EMBEDDED_RE = re.compile(r" - 20\d\d-")
SECRET_RES = [
    re.compile("sk" + "-[A-Za-z0-9_-]{20,}"),
    re.compile("AI" + "za[0-9A-Za-z_-]{35}"),
    re.compile("gh" + "[pousr]_[A-Za-z0-9]{20,}"),
    re.compile("AK" + "IA[0-9A-Z]{16}"),
    re.compile("xox" + "[baprs]-[A-Za-z0-9-]{20,}"),
    re.compile("Bea" + r"rer\s+[A-Za-z0-9._-]{20,}"),
    re.compile("-----BE" + "GIN [A-Z ]*PRIVATE KEY-----"),
]

def parse_args(argv=None):
    parser = argparse.ArgumentParser(description="Lint memory.md (read-only).")
    parser.add_argument("file", nargs="?", default=None, help="File to lint")
    parser.add_argument("--max-lines", type=int, default=30)
    parser.add_argument("--max-bytes", type=int, default=16384)
    parser.add_argument("--max-line-chars", type=int, default=600)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("--json", action="store_true", dest="as_json")
    args = parser.parse_args(argv)
    if args.max_lines < 0 or args.max_bytes < 0 or args.max_line_chars < 0:
        parser.error("limits must be non-negative")
    return args

def main(argv=None):
    args = parse_args(argv)
    if args.file:
        path = Path(args.file).expanduser()
    else:
        path = Path.home() / ".gemini" / "config" / "plugins" / "local-pi-offload" / "roles" / "sys-curator" / "memory.md"
    if path.is_dir():
        print(f"error: {path} is a directory", file=sys.stderr)
        return 2
    try:
        raw = path.read_bytes()
    except OSError as exc:
        print(f"error: cannot read {path}: {exc}", file=sys.stderr)
        return 2
    text = raw.decode("utf-8", errors="replace")
    lines = text.splitlines()
    nbytes = len(raw)
    bullets = sum(1 for line in lines if line.startswith("- "))
    findings = []
    def add(line, severity, code, msg):
        findings.append({"line": line, "severity": severity, "code": code, "msg": msg})
    if len(lines) > args.max_lines:
        add(0, "WARN", "file-lines", f"file has {len(lines)} lines (max {args.max_lines})")
    if nbytes > args.max_bytes:
        add(0, "WARN", "file-bytes", f"file has {nbytes} bytes (max {args.max_bytes})")
    prev_date = None
    seen_bullets = {}
    for idx, line in enumerate(lines, 1):
        if not line.startswith("- "):
            continue
        match = DATE_RE.match(line)
        parsed = None
        if not match:
            add(idx, "WARN", "date-format", "bullet missing or invalid YYYY-MM-DD date")
        else:
            try:
                parsed = date.fromisoformat(match.group(1))
            except ValueError:
                add(idx, "WARN", "date-format", "bullet missing or invalid YYYY-MM-DD date")
        if parsed is not None:
            if prev_date is not None and parsed > prev_date:
                add(idx, "WARN", "date-order", "bullet dates not in newest-first order")
            prev_date = parsed
        norm = " ".join(line.split())
        norm = re.sub(r"^- \d{4}-\d{2}-\d{2} ", "", norm, count=1)
        if norm:
            if norm in seen_bullets:
                add(idx, "WARN", "duplicate", f"duplicate of line {seen_bullets[norm]}")
            else:
                seen_bullets[norm] = idx
        if len(line) > args.max_line_chars:
            add(idx, "WARN", "one-fact-per-line", f"bullet exceeds max line chars ({args.max_line_chars})")
        if "\t" in line:
            add(idx, "WARN", "one-fact-per-line", "bullet contains tab")
        if EMBEDDED_RE.search(line):
            add(idx, "WARN", "one-fact-per-line", "bullet contains embedded bullet marker")
    seen_raw = {}
    for idx, line in enumerate(lines, 1):
        if not line.strip() or line.lstrip().startswith("#") or line.startswith("- "):
            continue
        if line in seen_raw:
            add(idx, "WARN", "duplicate", f"duplicate of line {seen_raw[line]}")
        else:
            seen_raw[line] = idx
    saw_bullet = False
    for idx, line in enumerate(lines, 1):
        stripped = line.lstrip()
        if line.startswith("- "):
            saw_bullet = True
            continue
        if not line.strip() or stripped.startswith("#"):
            continue
        if not saw_bullet and stripped.startswith("One line per fact"):
            continue
        where = "after first bullet" if saw_bullet else "before first bullet"
        add(idx, "WARN", "one-fact-per-line", f"non-bullet content {where}")
    for idx, line in enumerate(lines, 1):
        if any(pattern.search(line) for pattern in SECRET_RES):
            add(idx, "ERROR", "secret", "possible secret detected")
    findings.sort(key=lambda f: (f["line"], f["code"]))
    if args.as_json:
        print(json.dumps({"file": str(path), "lines": len(lines), "bytes": nbytes, "bullets": bullets, "findings": findings}, ensure_ascii=False, indent=2))
    else:
        print(f"{path}: lines={len(lines)} bytes={nbytes} bullets={bullets} findings={len(findings)}")
        for f in findings:
            print(f"[{f['severity']}] L{f['line']} {f['code']}: {f['msg']}")
    if any(f["severity"] == "ERROR" for f in findings) or (args.strict and findings):
        return 1
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
