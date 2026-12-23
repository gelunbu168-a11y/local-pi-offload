# 系统说明与长期维护手册（MAINTENANCE.md）

> 给未来在新电脑上维护、修 bug、迭代本系统的 **Agent 与使用者** 看的完整工程资料。  
> **安全声明**：本文档不含任何密钥、密码、内部令牌或私有凭据。

---

## 一、架构设计全景与分工边界

```text
Antigravity 独立会话（云端主模型：意图对齐 / 冻结 spec / 局部 grep 回核 / 决策拍板）
  ├── ~/.gemini/config/GEMINI.md                      （4 行极简全局基线）
  ├── ~/.gemini/config/hooks.json                     （若装有 Orca，归 Orca 的 orca-status，绝不直改）
  └── ~/.gemini/config/plugins/local-pi-offload/      （本系统唯一本体，可 disabled:true 一键整包停用）
        ├── plugin.json                               （清单）
        ├── hooks.json                                （必须在插件根目录！PreToolUse → read-guard.py）
        ├── rules/AGENTS.md                           （全局触发规则，含独立会话 vs Orca 分流 + 并行规则）
        ├── prompts/                                  （短角色系统提示：digest / digest_json / scout / judge / redteam）
        ├── bin/                                      （全部可执行 755）
        └── roles/sys-curator/                        （持续改进记忆分身：prompt + memory + roadmap + 2 专属技能）

运行时数据（不进插件目录、不进工作区）：
  ~/.cache/pi-roles/
    ├── usage.jsonl                                   （零内容元数据遥测）
    ├── slots/{glimmer,qwen}/slot_*/pid               （macOS 原子 PID 并发槽位锁，自动回收死 PID）
    └── sessions/<role>/*.jsonl                       （角色独立对话历史）
```

### 三层铁律（改代码前先确认不破坏）
1. **插件层 vs Orca 层绝对隔离**：`read-guard.py` 首行检查 `ORCA_PANE_KEY` / `ORCA_AGENT_PANE`，存在即 `allow`；`rules/AGENTS.md` 在 Orca 内部走原生 `worker-start --agent pi`，绝不裸起脱离 Orca 账本的 `pi-*`。
2. **只读工具零副作用**：`verify-cites.py`、`memory-lint.py`、`pi-stats`、`check-acceptance.sh` 严禁自动改写/删行/轮转生产文件。
3. **机械校验 > 人工回核 > 单 LLM 口头保证**：凡数字/行号/边界/裁决，优先过 `verify-cites.py`、`check-acceptance.sh` 或 `grep -n` + `StartLine..EndLine ≤ 120` 回核。

---

## 二、文件级源码地图（改 bug 直接定位）

| 文件 | 职责与核心逻辑 | 修改注意事项 |
| :--- | :--- | :--- |
| `hooks.json` | 注册 `PreToolUse` `matcher: "^read_file$"`、`timeout: 5s` | **必须置插件根**；路径由 `install.sh` 渲染绝对路径，换 Python 后需重跑 `install.sh`。 |
| `bin/read-guard.py` | 硬拦 `> PI_READ_GUARD_BYTES`（默认 `8192`）且无范围或 `> 120` 行纯文本 | ① 首行保留 `ORCA_*` 守卫；② `_env_int` 兜底非数字环境变量；③ 兼容 `StartLine/EndLine` 为 `int` 或数字字符串、`Path` 外层引号；④ `.svg` 属 XML 纯文本，**不要**加回 `ALLOW_EXTS`；⑤ `isinstance(True, int)` 为 `True`，必先判 `bool`；⑥ 全程 fail-open，异常必打 `{"decision":"allow"}`。 |
| `bin/_common.sh` | `PLUGIN_ROOT`（脚本相对路径推导）、`pi_clean_env`（剥离 6 个 proxy 变量）、`pi_acquire_slot`/`pi_release_slot`、`_pi_reap_stale`、`pi_log_usage`、`pi_elapsed_s` | 保持 **bash 3.2** 兼容；改 `GLIMMER_MODEL`/`QWEN_MODEL`/`GLIMMER_CAP`/`QWEN_CAP` 集中在此；`pi_log_usage` **严禁**写入 prompt/内容/环境变量。 |
| `bin/pi-digest` | Glimmer（`≤8`），支持可选首参 `--json`（`prompts/digest_json.md`）；`--no-tools --no-session` | 日志区分 `pi-digest` vs `pi-digest --json`；保持向后兼容。 |
| `bin/pi-scout` | Glimmer（`≤8`），默认物理只读 `read,grep,find,ls`；加 `--bash` 才开 `bash` | 日志区分 `pi-scout` vs `pi-scout --bash`。 |
| `bin/pi-judge` | Qwen（`≤4`），`> PI_JUDGE_MAX_BYTES`（默认 `90000`）拒跑 `rc=64` | 支持 `PI_THINKING=off|low|medium`；避免给 Qwen 喂全新 `30k+` 上下文。 |
| `bin/pi-redteam` | Qwen（`≤4`），对抗式红队找 2 个致命隐藏 bug/反例，`>90000B` `rc=64` | Prompt 禁客套夸奖，要求输出「漏洞 → 触发条件 → 最小修法 → 证据位置」。 |
| `bin/pi-role` | 有记忆专题分身：`--new` / `--qwen` / `--tools` / `--no-tools`，自动挂载 `roles/<name>/skills/*` | **跨 `cwd` 续接**：必须按 `$SESS_DIR` 最新 `.jsonl` 传 `--session`（绝不要改回仅认当前 `cwd` 的 `--continue`！）；**同一 `<role>` 禁止并发跑 2 路**。 |
| `bin/verify-cites.py` | `[json_file|-] [--strict]`，自动剥离 ```` ```json ```` 围栏，校验文件存在/行号不越界/归一化空白后 `quote` 在 `[line-2, line+2]` | 仅依赖 Python 标准库；保持 `<50ms`。 |
| `bin/memory-lint.py` | 严格只读体检行数/字节/重复/日期格式/一事一行/疑似密钥 | 仅报告不改写；正则动态拼接防自触发。 |
| `bin/pi-stats` | `[--days N]` 汇总 `usage.jsonl`，输出 `<10` 行 | 仅依赖标准库；兼容 Python 3.9 trailing `Z` 时间戳。 |
| `bin/check-acceptance.sh` | 5 道门禁（语法/JSON/单测/`agy`挂载与Orca共存/零密钥） | 负向假密钥测试**必在运行时动态拼接**；支持 `PI_SKIP_MOUNT=1`。 |

---

## 三、外部引擎实测基线与接口约束（参考，不含密钥）

| 节点 | 引擎 | 硬并发 | 上下文 | 实测关键性能（2026-12-23，服务端计时） |
| :--- | :--- | :---: | :---: | :--- |
| `Muse-Glimmer-1.5-30B-NVFP4` | `1CatRT 2.0.1` (`TP=4`, `NVFP4`, `dflash2`/`mtp-steps 7`) | **`≤ 8`** | `262144` (`int8` KV) | `c=8` 自由文本 `987 tok/s` (`47.6%` 接受率)、代码 `1,039 tok/s` (`48.6%`)、**JSON `1,687–1,810 tok/s` (`79.2–86.9%`)**；前缀缓存命中 **`94.8%`**（TTFT `1.06s → 0.24s`）。 |
| `Qwen3.8-Flash-Next` | `Basalt`（125B MoE / ~6B 激活，单卡+RAM offload） | **`≤ 4`** | `262144` (`int8` KV) | `c=4` 文本 `93.5` / 代码 `102.4` / JSON `138.2 tok/s`（官方引擎纯 decode `111.8 tok/s` / 接受率 `80.3%`）；前缀缓存命中 **`90.2%`**。 |

> **实测补充**：`19.6KB` 文档上，`pi-digest --json`（`18.32s`, `5/5 verified`）反而比自由文本（`35.31s`）快近 2 倍。**强引用/长文提取优先用 `--json` + `verify-cites.py`**。

---

## 四、Antigravity 与 `pi` 原生机制硬约束（修改前必看）
- **Antigravity Hooks**：仅有 6 个事件（`SessionStart`/`PreToolUse`/`PostToolUse`/`PreInvocation`/`PostInvocation`/`Stop`）；stdin camelCase JSON、stdout **必须严格 protojson**；用户/工作区 `PreToolUse` 出错 **fail-open**；**`PostToolUse` 拿不到原始工具结果**，不能事后截断大 stdout。
- **Antigravity Rules**：单文件上限 `24,000 B`；`always_on` + global 共用 `20,000` token 预算（当前 `GEMINI.md` + `rules/AGENTS.md` 仅约 `3.9 KB`）。
- **Antigravity `run_workflow`**：无直接调 shell/`pi` 原语，仅用于云端轻档（`flash`/`flash_lite`）并行扇出。
- **`conversations` HTTP API**：活动回合内禁用于 spawn/message subagent，无向已有会话发消息的记载接口。
- **`pi` 1.10.0**：`--no-skills --skill <dir>` 可「屏蔽全局无关技能 + 精准挂载角色技能」；`--continue` 只认当前 `cwd`。

---

## 五、精确契约速查（最小化阅读开发必备）

### 5.1 CLI 签名、环境变量与退出码总表

| 命令 | 精确签名 | 关键退出码 | 遥测 `cmd` 名 |
| :--- | :--- | :--- | :--- |
| `bin/pi-digest` | `pi-digest [--json] <input_file> "<prompt>"` | `0` 成功 / `2` 缺参或文件不存在 / `75` 并发槽位等待超时 / 其余透传 `pi` | `pi-digest` 或 `pi-digest --json` |
| `bin/pi-scout` | `pi-scout [--bash] "<prompt>"`（`--bash` **必须放最前**） | `0` / `2` 缺参 / `75` 槽位超时 / 其余透传 `pi` | `pi-scout` 或 `pi-scout --bash` |
| `bin/pi-judge` | `pi-judge <evidence_file> "<prompt>"` | `0` / `2` 缺参或文件缺失 / **`64` 超 `PI_JUDGE_MAX_BYTES`** / `75` 槽位超时 | `pi-judge` |
| `bin/pi-redteam` | `pi-redteam <evidence_file> "<prompt>"` | `0` / `2` 参数或非法 `PI_THINKING` / **`64` 超 `PI_REDTEAM_MAX_BYTES`** / `75` 槽位超时 | `pi-redteam` |
| `bin/pi-role` | `pi-role <role_name> [--new] [--qwen] [--tools <list>\|--no-tools] "<prompt>"` | `0` / `2` 角色或 `prompt.md` 缺失 / `75` 槽位超时 | `pi-role` |
| `bin/verify-cites.py` | `verify-cites.py [json_file\|-] [--strict]` | `0` 校验完成 / `1` `--strict` 下有未过项 / `2` 参数、文件或 JSON 解析错误 | 不写遥测 |
| `bin/memory-lint.py` | `memory-lint.py <memory_file> [--strict]` | `0` 无 ERROR（默认 `WARN` 返 `0`）/ `1` 有 ERROR 或 `--strict` 下有发现 / `2` 文件错误 | 不写遥测 |
| `bin/pi-stats` | `pi-stats [--days N] [--file PATH]` | `0` 正常（文件不存在也返回 `0`） | 不写遥测 |
| `bin/check-acceptance.sh` | `check-acceptance.sh` | `0` 5/5 全绿 / 非 `0` 任一门禁失败 | 不写遥测 |

| 环境变量 | 默认值 | 作用范围 |
| :--- | :--- | :--- |
| `PI_PLUGIN_ROOT` | 脚本所在父目录（自动推导） | `_common.sh`、`verify.sh` |
| `PI_CACHE_ROOT` | `$HOME/.cache/pi-roles` | 会话、`slots/`、`usage.jsonl` |
| `PI_GLIMMER_CAP` / `PI_QWEN_CAP` | `8` / `4` | 并发槽位上限（满槽按 `PI_SLOT_WAIT_S` 等待后返回 `75`） |
| `PI_SLOT_WAIT_S` | `60` | 槽位等待超时秒数 |
| `PI_THINKING` | `off` | `pi-redteam`（校验 `off\|low\|medium`）、`pi-judge` / `pi-role`（透传给 `pi`） |
| `PI_JUDGE_MAX_BYTES` / `PI_REDTEAM_MAX_BYTES` | `90000` | 超限拒绝执行并返 `64` |
| `PI_READ_GUARD_BYTES` / `PI_READ_GUARD_LINES` | `8192` / `120` | `read-guard.py`（非法整数自动兜底默认值） |
| `PI_DRY_RUN` | `0` | 设 `1` 只打印完整 `pi` 命令不调模型、不占槽、不写遥测 |
| `PI_SKIP_MOUNT` | `0` | 设 `1` 跳过 `check-acceptance.sh` 的 `agy plugin list` 校验 |
| `AGY_BIN` | 自动 `command -v agy` | `check-acceptance.sh` |

### 5.2 `hooks.json` 与 `read-guard.py` 的精确 protojson 契约样例
- **`hooks.json`（插件根目录）**：
  ```json
  {
    "pi-read-guard": {
      "PreToolUse": [
        {
          "matcher": "^read_file$",
          "hooks": [{ "type": "command", "command": "/usr/bin/python3 '/abs/path/bin/read-guard.py'", "timeout": 5 }]
        }
      ]
    }
  }
  ```
- **stdin（Antigravity 传入，camelCase）**：
  ```json
  { "toolCall": { "id": "toolu_01", "name": "read_file", "args": { "Path": "/abs/file.md", "StartLine": 1, "EndLine": 80 } }, "hookEventName": "PreToolUse" }
  ```
- **stdout（必须严格 protojson，禁多印任何日志）**：
  - 放行：`{"decision": "allow"}`
  - 拦截：`{"decision": "deny", "reason": "[local-pi-offload] 拦截直读大文本 ..."}`

### 5.3 `usage.jsonl` 精确 schema（每行一条 JSON，零内容零密钥）
- **`pi-*` 包装器记录**：`{"ts":"2026-12-23T13:45:17Z","cmd":"pi-digest","model":"Muse-Glimmer-1.5-30B-NVFP4","bytes":10262,"wall_s":15.222,"rc":0}`
- **`read-guard.py` 记录**：`{"ts":"2026-12-23T13:43:56Z","cmd":"read-guard","decision":"deny","bytes":10262}`
- 规则：`ts` 为 UTC ISO-8601（`Z` 结尾）；`decision` 仅 `"allow"` / `"deny"`；`bytes` 为整数；**严禁**写入 `prompt`/`content`/`path`/`key` 等敏感字段。

### 5.4 新增 `pi-role` 与新增 `pi-*` 命令最简脚手架
- **新增有记忆角色 `<name>`**（无需改任何脚本，`pi-role` 自动发现）：
  ```text
  ~/.gemini/config/plugins/local-pi-offload/roles/<name>/
  ├── prompt.md              # 必填：角色职责、输出格式与红线
  ├── memory.md              # 可选：一行一事实，最新在顶，零密钥
  └── skills/<skill>/SKILL.md # 可选：含 YAML name/description，自动 --skill 挂载
  ```
  调用：`~/.gemini/config/plugins/local-pi-offload/bin/pi-role <name> "<prompt>"`（加 `--new` 开新会话，加 `--qwen` 切 Qwen）。
- **新增无状态命令 `bin/pi-<cmd>`**（保持 bash 3.2 兼容）：
  ```bash
  #!/usr/bin/env bash
  set -euo pipefail
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  source "$SCRIPT_DIR/_common.sh"
  CMD=(pi --provider local-gateway --model "$GLIMMER_MODEL" --thinking off --no-session --no-context-files --no-skills --no-mcp --no-tools --append-system-prompt "$PLUGIN_ROOT/prompts/<cmd>.md" -p "$*")
  [[ "${PI_DRY_RUN:-0}" == "1" ]] && { printf 'DRY_RUN:'; printf ' %q' "${CMD[@]}"; printf '\n'; exit 0; }
  START_S="$(pi_now_s)"
  BYTES="$(pi_str_bytes "$*")"
  SLOT="$(pi_acquire_slot glimmer "$GLIMMER_CAP")"
  trap 'rc=$?; pi_release_slot "$SLOT"; pi_log_usage "pi-<cmd>" "$GLIMMER_MODEL" "$BYTES" "$(pi_elapsed_s "$START_S")" "$rc"' EXIT
  pi_clean_env "${CMD[@]}"
  ```
  *（新增后记得 `chmod +x` 并在 `check-acceptance.sh` 加 `PI_DRY_RUN=1` 校验。）*

---

## 六、已沉淀的 8 条核心工程经验（2026-12-23）
1. **卸载「读」只省一半，卸载「常规写（起草卸载）+ 合批少回合」再省一半**：实测 `V1.2-1`（Glimmer 起草 + 主模型审 diff）对比 `V1.1`（主模型亲写）：`fresh_in -55.0%`、`cache_read -47.0%`、`out -52.5%`、`total_prompt -48.1%`。
2. **一切以真实运行时输入为准**：曾抓出 `StartLine/EndLine` 为字符串数字、`Path` 带引号、`pi --continue` 只认当前 `cwd`、`bot item comment` 须带 `--text`、`zsh` 标量不自动拆词、`PostToolUse` 拿不到原输出。
3. **不盲信任何单个 LLM**：曾抓出提取器 `arg[:140]` 截断骗了 `pi-digest`，以及 Qwen 误推「`sha256` 相同 = 未删旧文」。
4. **「稳下限」与「提能力」分开排期，检查工具严格只读不动手**。
5. **先立遥测账本（`usage.jsonl` + `pi-stats`）再谈优化**。
6. **Glimmer `--json` 在长文提取上反而快近 2 倍**（配合 `verify-cites.py` 双赢）。
7. **长窗口本身是隐形 `cache_read` 大头 + 笔记本发热源**：一阶段一新窗口，靠 `sys-curator` + `roadmap.md` + `memory.md` 持久化交接；本机发热通常是 Antigravity 三进程长窗口渲染所致（非 `pi` 进程泄漏）。
8. **并行并发用单 shell `&` + `wait`**：独立子任务同时压进 `G≤8 / Q≤4`；同一 `pi-role <name>` 严禁并发写同一 `.jsonl`。

---

## 七、标准改 bug / 迭代开发 / 回滚流程
1. **先读现状**：唤醒 `pi-role sys-curator` 或局部读 `roadmap.md` + 目标文件。
2. **最小修改**：一次只改 1 个职责；非核心脚本优先写 10 行 `spec` 交 Glimmer 起草，主模型审 diff；重要修改交 `pi-redteam` 挑刺。
3. **改后必跑**：`./verify.sh`（涉及模型/钩子/记忆再跑 `./verify.sh --live`）；插件目录已建纯本地 git（`0 remote`，禁 push），提交前核 `git status` + `git diff` + 零密钥，重打迁移包必排除 `.git` 并做 `tar -tzf` 黑名单断言。
4. **记录、收尾与回滚**：在 `roles/sys-curator/memory.md` 顶部追加 1 行带日期结论（保持精炼，避免膨胀），必要时更新 `roadmap.md`；停顿 `≥2–5m` 或阶段收尾建议新开窗口/`/compact`（20 窗实测 `user_reply ≥2m` 占非首轮 `fi_miss` `79.7% / 4.93M`）。出问题时用 `git revert` / `install.sh` 备份 `~/.gemini/config/.backups/local-pi-offload-<timestamp>/` 回滚，或在 `plugin.json` 加 `"disabled": true` 一键停用。

---

## 八、演进史与 V2 候选池
- **V1.0 (2026-12-23)**：插件骨架、`read-guard.py` 硬拦截、`pi-digest/scout/judge/role`（跨 `cwd` `--session`）、`sys-curator` + `orca-native-ref`/`antigravity-native-ref` 双技能。
- **V1.1 (2026-12-23)**：`check-acceptance.sh`、`usage.jsonl` + `pi-stats`、`pi-redteam`、`pi-digest --json` + `verify-cites.py`。
- **V1.2 / v1.2.1 (2026-12-23)**：`memory-lint.py`（只读）、旧技能 `scripts/pi-digest` 去重、四类真实任务基线回归、`.svg`/`_env_int`/`pi-scout --bash` 遥测拆分修复、单 shell 并行与双轨/影响范围规则；本机插件初始化纯本地 git（`v1.2` `a130c0a` → `v1.2.1`，`0 remote`，`.gitignore`），并按 20 窗缓存实测补齐「按风险分级红队 + 长停顿换新窗/`/compact` + 打包黑名单断言」。
- **V2 冻结候选池**（详见插件内 `roles/sys-curator/roadmap.md`，有真实痛点再临开工拆细）：`pi-explore` 并行 3 路探路、`usage.jsonl` 轮转、按需业务专题 `pi-role`、`agy --json-schema`/`run_workflow`/`swarm`/定时周复盘尖峰、100× 长期北极星（重复 3 次的 LLM 活编译成确定性脚本）。

---

## 九、已知非阻断待理小项
- `roles/sys-curator/memory.md` 原有旧 `[待跟踪Backlog]` 行中「② 评估是否清理旧技能 `scripts/pi-digest`」已被 `[V1.2-2通过]` 覆盖，后续维护时可顺手精简该旧子项（不要自动批量删行）。
- `roles/sys-curator/memory.md` 已约 `8.1KB / 22L`（因 `<120L` 不影响带范围读和 `--append-system-prompt`，但超 `30` 行时可手动将陈旧历史归档到 `memory-archive/`）。
