# 测试与校准手册（TEST_AND_VERIFY.md）

> 目的：在新机装完后（以及每次升级 macOS / `python3` / `pi` / `agy` 或改插件后），用确定性证据确认每一块都校准正确。

---

## 一、一键离线校准（`./verify.sh`，0 token）

```bash
./verify.sh
```

它依次执行并校验 6 项，**全部通过才会打印 `OFFLINE CALIBRATION PASSED`**：

| 步骤 | 校验内容 | 期望结果 |
| :--- | :--- | :--- |
| **0. 环境快照** | 打印 OS、架构（`x86_64`/`arm64`）、bash、python3、pi、agy 版本 | 记录到维护记录中，便于排障 |
| **1. `check-acceptance.sh`** | 5 道硬门禁：语法(`bash -n`/`py_compile`) → JSON 合法性 → `read-guard.py` 单测 & 包装器 `PI_DRY_RUN=1` → `agy plugin list` 与 Orca `hooks.json` 共存 → 全目录零密钥正则扫描 | `SUMMARY: 5 passed, 0 failed` |
| **2. `memory-lint.py`** | 只读体检 `roles/sys-curator/memory.md` | `findings=0`（无重复、无疑似密钥） |
| **3. `verify-cites.py`** | 用带 ```` ```json ``` ```` 围栏、1 条真引用 + 1 条假引用的夹具测试 | 普通模式 `rc=0` 输出 `1/2 verified` / `[UNVERIFIED:quote_mismatch]`；`--strict` 返回非 `0` |
| **4. `read-guard.py` 扩展边界** | ① `>8KB` `.txt` 无范围 → `deny`；② `>8KB` `.svg`（XML 纯文本）→ `deny`；③ 字符串数字 `"StartLine":"1","EndLine":"80"` + 带引号 `Path` → `allow`；④ `ORCA_PANE_KEY` 注入 → `allow`；⑤ 非法 `PI_READ_GUARD_BYTES="not-a-number"` → 兜底默认 `8192` 并 `deny` | `read-guard.py calibration OK` |
| **5. 超大保护** | `95000B` 临时文件喂 `pi-judge` 与 `pi-redteam` | 均拒绝执行并返回 **`rc=64`** |
| **6. `pi-stats`** | 读取 `~/.cache/pi-roles/usage.jsonl` | 正常打印 `<10` 行汇总（新机首次运行无历史记录也应 `rc=0`） |

---

## 二、一键联调冒烟（`./verify.sh --live`，消耗少量本地 GPU）

配置好 `~/.pi/agent/models.json` 与 `local-gateway` 连通性后执行：

```bash
./verify.sh --live
```

额外校验 3 项真机链路：
1. **`pi-digest --json` + `verify-cites.py`**：对 `roadmap.md`（~11KB）做结构化提取并机验引用 → 期望 `exit 0` 且有 `[VERIFIED]` 条目。
2. **`pi-role sys-curator`**：确认能正常加载 `prompt.md` + `memory.md` + 2 个专属 `--skill` 并复述职责与版本。
3. **全新 `agy -p` 会话 `PreToolUse` 真机硬拦截**：要求无范围 `read_file` 读取 `>8KB` 临时文件 → 期望输出包含：
   ```text
   tool call denied by pre-tool hook: [local-pi-offload] 拦截直读大文本 ...
   ```

> **注意**：`verify.sh --live` 会往 `~/.cache/pi-roles/usage.jsonl` 追加几条真实的元数据记录（无内容、无密钥），完成后可跑 `pi-stats` 复核。

---

## 三、手动专项验收（按需，改对应模块时必跑）

### 1. 跨 `cwd` 连续记忆测试（改 `bin/pi-role` 后必跑）
```bash
BIN="$HOME/.gemini/config/plugins/local-pi-offload/bin"
BEFORE=$(ls -1 ~/.cache/pi-roles/sessions/sys-curator/*.jsonl 2>/dev/null | wc -l | tr -d ' ')
(cd /tmp && "$BIN/pi-role" sys-curator "记住测试暗号：TEST-ANCHOR-99。只回复OK。")
(cd "$HOME" && "$BIN/pi-role" sys-curator "刚才的测试暗号是什么？只回复暗号本身。")
AFTER=$(ls -1 ~/.cache/pi-roles/sessions/sys-curator/*.jsonl 2>/dev/null | wc -l | tr -d ' ')
echo "JSONL before=$BEFORE after=$AFTER"
```
- **期望**：回复 `TEST-ANCHOR-99`；若此前已有会话则 `AFTER == BEFORE`（全新空目录首次从 `0` 变 `1` 属正常，第二句必须复用同一文件不变成 `2`）。

### 2. `pi-redteam` 挑刺能力测试（改 `prompts/redteam.md` 或换 Qwen 模型后必跑）
准备一个含 2 个明显逻辑漏洞的短样本（如 `isinstance(v, int)` 在 Python 中会把 `bool` 判为 `True` + `sha256` 相同被误说成「证明历史编辑未删旧文」），运行：
```bash
"$HOME/.gemini/config/plugins/local-pi-offload/bin/pi-redteam" /tmp/buggy.txt "找出至少2个最硬反例和隐藏bug。"
```
- **期望**：能精准揪出 `2/2` 漏洞并给出触发条件与最小修法。

### 3. 并行并发测试（换新网关或新模型后必跑）
```bash
BIN="$HOME/.gemini/config/plugins/local-pi-offload/bin"
D=$(mktemp -d)
"$BIN/pi-digest" "$HOME/.gemini/config/plugins/local-pi-offload/roles/sys-curator/roadmap.md" "列出V1.1四项，<=80字" >"$D/1.out" 2>"$D/1.err" & p1=$!
"$BIN/pi-digest" "$HOME/.gemini/config/plugins/local-pi-offload/rules/AGENTS.md" "列出核心规则，<=80字" >"$D/2.out" 2>"$D/2.err" & p2=$!
wait "$p1" "$p2" && head -n 20 "$D"/*.out && rm -rf "$D"
ls -la ~/.cache/pi-roles/slots/glimmer/
```
- **期望**：两路均 `exit 0`，完成后 `~/.cache/pi-roles/slots/glimmer/` 为空（无残留锁）。

### 4. `check-acceptance.sh` 负向门禁测试（改验收脚本后必跑）
- 临时在副本目录放坏 JSON 或**运行时拼接**的假密钥，确认 `check-acceptance.sh` 必须返回非 `0` 且**绝不打印假密钥原文**；
- 测完清理临时目录。

### 5. `usage.jsonl` 隐私核查
```bash
python3 -c '
import json, pathlib
p = pathlib.Path.home() / ".cache/pi-roles/usage.jsonl"
keys = set()
for ln in p.read_text().splitlines():
    keys.update(json.loads(ln).keys())
print("KEYS:", sorted(keys))
'
```
- **期望**：只包含 `bytes`, `cmd`, `decision`, `model`, `rc`, `ts`, `wall_s` 的子集，**绝无 `prompt` / `content` / `path` / `key` 等敏感字段**。

---

## 四、版本升级后重新校准清单（macOS / `agy` / `pi` 升级后）
1. 重跑 `./install.sh`（若 Python 路径变化，会重新渲染 `hooks.json`）；
2. 对比 `pi --help` 是否仍包含：`--provider`, `--model`, `--thinking`, `--no-session`, `--session`, `--session-dir`, `--no-context-files`, `--no-skills`, `--no-mcp`, `--no-tools`, `--tools`, `--skill`, `--append-system-prompt`, `-p @file`；
3. 对比 `agy --help` / `agy plugin list` 是否仍识别 `local-pi-offload (enabled)`；
4. 跑 `./verify.sh && ./verify.sh --live`。
