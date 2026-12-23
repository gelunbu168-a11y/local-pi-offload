# Local Pi Offload & Context-Budget Rules (Plugin: local-pi-offload)

Before heavy reading, searching, log triage, or arbitration in the main model context, **delegate first**:

1. **Standalone Antigravity session (when `ORCA_PANE_KEY` and `ORCA_AGENT_PANE` are NOT set)**
   - **Never pull raw `> 8 KB` text files** into the main context without offloading (`read-guard.py` enforces this on unranged `read_file`). Redirect large command outputs (`--help`, `orca skills get ...`, logs, transcripts) straight to disk (`> scratch/raw.txt`).
   - Use `~/.gemini/config/plugins/local-pi-offload/bin/`:
     - `pi-digest [--json] <file> "<prompt>"` — Glimmer (`≤ 8`), stateless compression/triage (`--no-tools`; use `--json` + `verify-cites.py` when hard citations matter, free text for quick skims).
     - `pi-scout "<prompt>" [--bash]` — Glimmer (`≤ 8`), read-only search/audit across files (`read,grep,find,ls`).
     - `pi-judge <evidence_file> "<prompt>"` — Qwen (`≤ 4`, `< 90 KB`), hard reasoning, root-cause double-check, cross-arbitration.
     - `pi-redteam <evidence_file> "<prompt>"` — Qwen (`≤ 4`, `< 90 KB`), adversarial bug/counterexample hunt before finalizing non-trivial designs or diffs.
     - `pi-role sys-curator "<prompt>"` — persistent system-evolution memory (logs lessons, tracks drift, plans V2 improvements). **Proactively call it automatically** whenever the user asks in plain language to recall prior setup/rules/decisions, check system backlog, record a lesson, or improve this workflow—the user never needs to remember its name.
   - **Draft-offload & batching**: For non-core scripts, unit tests, fixtures, or docs, write a short frozen spec and have local Glimmer draft the first pass rather than generating whole boilerplate files in the main cloud model; review the diff and run `check-acceptance.sh`. Batch independent tool calls into fewer turns to avoid snowballing `cache_read` tokens.
   - **Parallel fan-out (single-shell `&` + `wait`)**: For `≥ 2` independent subtasks (multi-file `pi-digest`, concurrent `pi-scout` + `pi-redteam`, drafting module + tests together), launch them inside **one shell command** using `&` + separate output files + `wait` (caps: Glimmer `≤ 8`, Qwen `≤ 4`). **Exception**: never run two concurrent calls to the same `pi-role <name>` (e.g., `sys-curator`), because they share one `--session` `.jsonl` file.
   - **Dual-track check, impact scope & context hygiene**: Before non-trivial edits, map the impact scope (affected callers, contracts, live plugin vs migration bundle, Orca boundary) via targeted `grep -n` or `pi-scout` and keep diffs minimal. Tier `pi-redteam` by risk: skip it for pure copy or single-line tweaks; run dual tracks in parallel (`&` + `wait`: deterministic checks + `pi-redteam`/`pi-judge`) for rules, hooks, scripts, packaging/release, or non-trivial designs. Prefer `pi-digest`/`grep` over repeatedly reading whole `> 8 KB` docs in chunks; at stage wrap-up or after `≥ 2–5m` idle gaps, remind the user to start a new window or run `/compact` (the only native way to stop full prefix re-bills).
   - Bring **only** short digests into main context; back-verify cited numbers, boundaries, and verdicts with targeted `grep -n` or ranged `read_file` (`StartLine`/`EndLine`, `≤ 120` lines).
   - Note: `PostToolUse` cannot inspect raw tool output; keep stdout redirection discipline manually. Use Antigravity native `run_workflow` only for cloud fan-out (`flash`/`flash_lite`), not local `pi`.

2. **Inside Orca (when `ORCA_PANE_KEY` or `ORCA_AGENT_PANE` IS set)**
   - `read-guard.py` automatically passes through (`allow`).
   - Follow Orca native orchestration (`worker-start --agent pi --model local-gateway/Muse-Glimmer-1.5-30B-NVFP4|Qwen3.8-Flash-Next --effort off`, `send --to dispatch:<id>`, `--type question|handoff` to specialist bots). **Do not** shell out to bare `pi-*` subprocesses that bypass Orca's ledger.

3. **Hard caps, local git & security**
   - Concurrency caps: Glimmer `≤ 8`, Qwen `≤ 4` (avoid fresh `30k+` contexts on Qwen).
   - For any edit to `~/.gemini/config/plugins/local-pi-offload` (including inside Orca), inspect `git status` + `git diff`, confirm zero secrets and green `check-acceptance.sh`, then make a scoped local commit (local-only: no remote/push unless asked; exclude `.git` when re-packing bundles).
   - Never hardcode, print, or save API keys, passwords, or Bearer tokens—credentials stay strictly in environment variables.
