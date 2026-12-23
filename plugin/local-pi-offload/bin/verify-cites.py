#!/usr/bin/env python3
"""Mechanical citation verifier for `pi-digest --json` output.

Usage: verify-cites.py [json_file|-] [--strict]
Pure Python stdlib (<50ms). Strips optional ```json ... ``` fences and checks:
  1. `file` exists
  2. `line` is an integer within [1, len(file_lines)]
  3. whitespace-normalized `quote` appears in the [line-2, line+2] window
"""
import argparse
import json
import os
import re
import sys


def strip_fences(raw: str) -> str:
    text = raw.strip()
    m = re.match(r"^```(?:json)?\s*\r?\n(.*?)\r?\n```\s*$", text, re.DOTALL | re.IGNORECASE)
    if m:
        return m.group(1).strip()
    # Fallback: extract first fenced block if surrounded by brief stray text
    m2 = re.search(r"```(?:json)?\s*\r?\n(.*?)\r?\n```", text, re.DOTALL | re.IGNORECASE)
    if m2:
        return m2.group(1).strip()
    return text


def norm_ws(s: str) -> str:
    return re.sub(r"\s+", " ", s).strip()


def load_lines(path: str, cache: dict):
    if path not in cache:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            cache[path] = fh.read().splitlines()
    return cache[path]


def verify_claim(claim: dict, cache: dict):
    if not isinstance(claim, dict):
        return False, "invalid_claim_object"
    fp = claim.get("file")
    line = claim.get("line")
    quote = claim.get("quote")

    if not isinstance(fp, str) or not fp.strip():
        return False, "missing_file"
    fp = fp.strip()
    if not os.path.isfile(fp):
        return False, "file_not_found"

    if isinstance(line, bool) or not isinstance(line, int):
        if isinstance(line, str) and line.strip().isdigit():
            line = int(line.strip())
        else:
            return False, "invalid_line"

    if not isinstance(quote, str) or not norm_ws(quote):
        return False, "empty_quote"

    try:
        lines = load_lines(fp, cache)
    except OSError as exc:
        return False, f"read_error:{exc.errno}"

    if line < 1 or line > len(lines):
        return False, f"line_out_of_range({line}/{len(lines)})"

    lo = max(0, line - 3)      # line-2 (1-indexed)
    hi = min(len(lines), line + 2)  # line+2 (1-indexed inclusive)
    window = norm_ws(" ".join(lines[lo:hi]))
    nq = norm_ws(quote)
    if nq not in window:
        return False, "quote_mismatch"
    return True, "ok"


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify JSON citation claims mechanically.")
    parser.add_argument("source", nargs="?", default="-", help="JSON file path or '-' for stdin")
    parser.add_argument("--strict", action="store_true", help="Exit non-zero if any claim is unverified")
    args = parser.parse_args()

    try:
        if args.source == "-":
            raw = sys.stdin.read()
        else:
            with open(args.source, "r", encoding="utf-8") as fh:
                raw = fh.read()
    except OSError as exc:
        print(f"ERROR: cannot read input: {exc}", file=sys.stderr)
        return 2

    cleaned = strip_fences(raw)
    try:
        data = json.loads(cleaned)
    except json.JSONDecodeError as exc:
        print(f"ERROR: invalid JSON ({exc})", file=sys.stderr)
        return 2

    if not isinstance(data, dict) or not isinstance(data.get("claims"), list):
        print("ERROR: expected JSON object with 'claims' list", file=sys.stderr)
        return 2

    summary = data.get("summary")
    if isinstance(summary, str) and summary.strip():
        print(f"Summary: {summary.strip()}")

    claims = data["claims"]
    cache = {}
    verified = 0
    for idx, claim in enumerate(claims, 1):
        ok, reason = verify_claim(claim, cache)
        text = claim.get("text", "") if isinstance(claim, dict) else str(claim)
        loc = ""
        if isinstance(claim, dict) and claim.get("file") is not None:
            loc = f" ({claim.get('file')}:{claim.get('line')})"
        if ok:
            verified += 1
            print(f"[VERIFIED] #{idx}{loc} {text}")
        else:
            print(f"[UNVERIFIED:{reason}] #{idx}{loc} {text}")

    total = len(claims)
    print(f"CITES: {verified}/{total} verified")
    if args.strict and verified < total:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
