# local-pi-offload 演进路线图（重构定稿版 · sys-curator 迭代跟踪手册）

> 更新日期：2026-12-23（已综合 Glimmer 提案 + Qwen 务实裁决 + 主模型「稳下限 vs 提能力」区分）
> 用法：严格按 **V1.0 → V1.1 → V1.2 → V2** 顺序，每次只落地 **1 项**；跑完验收后把实测结果（1 行带日期）写回同目录 `memory.md`。

---

## 一、实测性能锚点与原则
- **Glimmer（`Muse-Glimmer-1.5-30B-NVFP4`）**：`c=8` 自由文本 `987 tok/s`、代码 `1,039 tok/s`、**结构化 JSON `1,687–1,810 tok/s`（投机接受率 `79.2–86.9%`）**；前缀缓存命中 `94.8%`（TTFT `1.06s → 0.24s`，**4.5×**）。
- **Qwen（`Qwen3.8-Flash-Next`）**：125B MoE / ~6B 激活，`slots=4`（避开全新 `30k+` 上下文），前缀缓存命中 `90.2%`，强项是**对抗式挑刺、难推理、跨源矛盾仲裁**。
- **主模型（Antigravity 云端）**：固定开局底座约 `18k` tokens；强项是**意图对齐、整合拍板、高难度最终实现**。
- **排序原则**：先立 1 把安全网 → 立刻做**真正直接提质量/提速度/出数据**的功能 → 防退化与整理后置 → 过早抽象/外部审批项压进 V2 候选池。

---

## 二、版本总表（执行状态板）

| 阶段 | 编号 | 项目 | 收益定位 | 状态 |
| :--- | :--- | :--- | :--- | :---: |
| **V1.0** | `V1.0` | 插件骨架 + `read-guard.py` + `pi-digest/scout/judge/role`（跨 `cwd` `--session`）+ `sys-curator` 双专属技能 | 地基已实测闭环 | ✅ 已完成 (2026-12-23) |
| **V1.1** | `V1.1-1` | `bin/check-acceptance.sh`（5 道硬验收门禁） | 稳下限（安全网） | ✅ 已完成 (2026-12-23) |
| **V1.1** | `V1.1-2` | `usage.jsonl` 零内容遥测 + `bin/pi-stats` | 可观测（真省流尺子） | ✅ 已完成 (2026-12-23) |
| **V1.1** | `V1.1-3` | `bin/pi-redteam` + `prompts/redteam.md`（Qwen 对抗红队） | **直接提质量** | ✅ 已完成 (2026-12-23) |
| **V1.1** | `V1.1-4` | `pi-digest --json` + `bin/verify-cites.py`（机验引用） | **直接提速+去幻觉** | ✅ 已完成 (2026-12-23) |
| **V1.2** | `V1.2-1` | `bin/memory-lint.py`（严格只读体检 `memory.md`） | 防退化（30+行再盯） | ✅ 已完成 (2026-12-23) |
| **V1.2** | `V1.2-2` | 清理旧技能 `scripts/pi-digest`（已移出+同步路径） | 去重维护 | ✅ 已完成 (2026-12-23) |
| **V1.2** | `V1.2-3` | 3–5 类真实任务基线回归（误伤率/`--bash` 命中率） | 数据校准阈值 | ✅ 已完成 (2026-12-23) |
| **V2** | `V2-*` | 候选池（见第四节，不提前开发） | 按痛点触发 | ⏸ 冻结 |

---

## 三、V1.1 四项规格与验收（一次只做 1 项）

### `V1.1-1`：`bin/check-acceptance.sh`（5 道硬验收门禁，无前置依赖）
- **产物**：`~/.gemini/config/plugins/local-pi-offload/bin/check-acceptance.sh`（`chmod +x`），顺序校验：
  1. 语法：`bash -n bin/*.sh bin/pi-*`（跳过 `.py`）+ `python3 -m py_compile bin/*.py`；
  2. JSON：`python3 -m json.tool plugin.json`、`hooks.json`；
  3. 单测：`read-guard.py` 边界用例（`ORCA_PANE_KEY` 透传、`>8KB` 无范围 `deny`、`StartLine/EndLine` 整数与字符串数字 `≤120` 行 `allow`、`>120` 行 `deny`、带引号 `Path`、小文件 `allow`、`.png`/`.pdf` 放行、坏 JSON fail-open）+ 4 个包装脚本 `PI_DRY_RUN=1` 校验；
  4. 挂载与共存：`agy plugin list` 含 `local-pi-offload (enabled)`，且 `~/.gemini/config/hooks.json` 仍含 `orca-status`；
  5. 零密钥正则扫描（仅打计数，严禁打印命中行）。
- **负向自测注意事项**：构造假密钥时务必用运行时拼接（如 `"sk-" + "x"*20`），**绝不在脚本源码里写死能命中自身正则的字面量**；坏 JSON/假密钥测试一律放临时目录并在 `trap` 中清理。
- **验收**：正常全绿 `exit 0`；临时注入坏 JSON 或假密钥必返回非 `0`；且 `~/.gemini/config/hooks.json` mtime 未变。
- **回滚**：删除 `bin/check-acceptance.sh`。

### `V1.1-2`：`usage.jsonl` 遥测 + `bin/pi-stats`（建议在 `V1.1-1` 后）
- **产物**：
  - `bin/_common.sh` 新增 `pi_log_usage <cmd> <model> <bytes> <wall_s> <rc>`，追加一行 JSONL 至 `${PI_CACHE_ROOT}/usage.jsonl`（字段固定 `ts,cmd,model,bytes,wall_s,rc`，**严禁记 prompt/内容/环境变量/密钥**；用 `trap` 记录退出码与耗时，写入失败静默吞掉不阻断主流程）；并在 `pi-digest`、`pi-scout`、`pi-judge`、`pi-role`（后续 `pi-redteam` 同接）接入调用；
  - `bin/read-guard.py` 追加轻量 `{ts, cmd:"read-guard", decision, bytes}` 到同一 `usage.jsonl`（失败静默吞掉，保 fail-open）；
  - 新建 `bin/pi-stats`（纯 Python 标准库，`--days N` 可选，默认 7）：输出 `< 10` 行汇总（命令名、调用数、累计 `MB`、平均/p95 `wall_s`、非 0 数、`read-guard` `deny/allow` 数）。
- **验收**：跑 1 次 `pi-digest` + `read-guard` 单测后，`usage.jsonl` 全是合法 JSON 且无任何内容字段；`pi-stats` 输出 `< 10` 行；`check-acceptance.sh` 通过。
- **回滚**：删 `bin/pi-stats` 并移除各处 log 调用。

### `V1.1-3`：`bin/pi-redteam`（Qwen 对抗式红队）
- **产物**：
  - `prompts/redteam.md`（强制假设方案/diff/结论存在 2 个致命隐藏 bug、错误假设或遗漏边界，专找最硬反例；严禁客套；输出格式：漏洞 → 触发条件 → 最小修法 → 证据位置）；
  - `bin/pi-redteam <evidence_file> "<prompt>"`（锁 `Qwen3.8-Flash-Next`、`≤4` 并发、`>90000B` 返回 `exit 64`、去代理、`--no-tools --no-session --no-context-files --no-skills --no-mcp`、支持 `PI_THINKING=off|low|medium` 与 `PI_DRY_RUN=1`、接入 `pi_log_usage`）。
- **验收**：喂入故意埋 2 个已知 bug（如 `StartLine` 字符串判型 + `sha256` 误推历史）的短样本，稳定揪出 `2/2`；`>90KB` 返回 `exit 64`；`check-acceptance.sh` 通过。
- **回滚**：删除 `bin/pi-redteam` 与 `prompts/redteam.md`。

### `V1.1-4`：`pi-digest --json` + `bin/verify-cites.py`（高速 JSON + 机械引用校验）
- **产物**：
  - `bin/verify-cites.py [json_file|-] [--strict]`（纯 Python 标准库，`<50ms`）：自动剥离可能包裹的 ```` ```json ... ``` ```` 代码围栏后解析 `{"summary": "...", "claims": [{"text", "file", "line", "quote"}]}`；逐条校验：① `file` 存在；② `line` 在文件行数内；③ 归一化空白后 `quote` 确在 `[line-2, line+2]` 窗口内；未过条目标 `[UNVERIFIED:<原因>]` 并输出 `verified/total` 汇总（`--strict` 时有未过项返回非 `0`）；
  - 扩展 `bin/pi-digest` 支持可选首个参数 `--json`（挂载 `prompts/digest_json.md`，要求严格 JSON 无额外解释；不带 `--json` 保持向后兼容），可管道直连 `| bin/verify-cites.py -`。
- **验收**：含真引用 + 1 条故意伪造引用的样本（再测 1 份带代码围栏包裹的 JSON）100% 精准区分；对 `>8KB` 文件跑 `pi-digest --json` 记录耗时（对比自由文本）并通过 `verify-cites.py`；旧调用不受影响；`check-acceptance.sh` 通过。
- **回滚**：还原 `bin/pi-digest`，删除 `prompts/digest_json.md` 与 `bin/verify-cites.py`。

### 执行与收尾协议（给新窗口照抄执行）
1. 每完成 1 项：跑 `bin/check-acceptance.sh` 全绿 → 把本文件第二节总表对应行改为 `✅ 已完成 (YYYY-MM-DD)` → 在 `memory.md` 顶部追加 1 行带日期实测结论（零密钥）。
2. 新窗口一次只推进用户指定的范围（默认推进第一项未完成项 `V1.1-1`，除非用户明确要求连续做完 `V1.1-1..4`）。

---

## 四、V1.2（防退化与整理 + 更省算力实测，V1.1 跑稳后按需）
- **低算力执行策略（基于 `27c93982` 实耗 `fresh_in=148,739 / cache_read=906,761 / out=27,468` 新增）**：
  1. **起草卸载**：非核心脚本/单测/夹具/文档，主模型只写 10 行冻结接口 `spec` → 派本地 Glimmer 一次性生成初稿落盘 → 主模型只审 `diff` + 跑 `check-acceptance.sh`（目标把开发回合云端 `out`/`fresh_in` 再降 40–60%）；
  2. **合批少回合**：独立读/写/检合并进同一回合批量完成，严控多步碎回合导致的 `cache_read` 滚雪球；
  3. **JSON 按需切**：`pi-digest --json`（`20.06s`）用于需进 `verify-cites.py` 机验或下硬结论场合；纯浏览继续自由文本（`15.22s`）。
- **`V1.2-1` `bin/memory-lint.py`（首场「起草卸载」对比实测）**：**严格只读**检查行数/字节/重复条目/日期格式/一事一行/疑似密钥（输出带行号报告，**绝不自动写改或删行**）；开发时强制走「10 行 `spec` → Glimmer 起草 → 主模型审 diff + `check-acceptance.sh`」，结束后记录本窗云端 token 对比 `27c93982`。
- **`V1.2-2` 清理旧技能 `scripts/pi-digest`**：已移出 `~/.gemini/config/skills/local-llm-cluster-bench-and-dispatch/scripts/pi-digest`，并同步将该技能 `SKILL.md` 内的调用路径改为插件版 `~/.gemini/config/plugins/local-pi-offload/bin/pi-digest`。
- **`V1.2-3` 真实任务基线回归**：用 3–5 类真实任务（长文审计/代码排障/架构设计/短问答）结合 `pi-stats` 复核 `8192B` 阈值误伤率与 `pi-scout --bash` 命中率。

---

## 五、V2 候选池 & 100× 北极星（冻结中，有真实痛点再启）
- **`pi-explore` 并行 3 路探路**：同题并发 3 路 Glimmer（最小方案 / 边界与测试 / 现成代码复用）+ Qwen 汇总；等 `V1.1` 跑稳、有遥测和机验引用后再启。
- **`usage.jsonl` 轮转策略**：等累计出真实基线后再设计，避免早期误删可追溯数据。
- **原生边界最小尖峰**：仅在真打算建流水线时，于 `scratch/` 实测 `agy -p --json-schema`、`run_workflow`、`swarm`、`automation` 定时周复盘，失败即止损。
- **业务专题 `pi-role` 专家**：仅在高频反复协作的 1–2 个真实项目按需创建（固定 `--session` 吃满 `94.8%` 前缀缓存）。
- **100× 长期北极星**：① 重复满 3 次的 LLM 思考编译成确定性脚本（0 token）；② 先立自动验收门禁再放开无人值守闭环；③ 事件驱动零算力守候；④ 单条线跑通一周后再横向复制到多机/多 worktree；⑤ 复利记忆（记忆+回归测试+规则）。

---

## 六、明确红线与反模式
- **所有检查/lint/stats 工具严格只读**：严禁做成自动裁剪/自动删行/自动轮转（防丢上下文、毁前缀缓存、误删证据）。
- 不建花哨多角色；不把长日志塞进 `memory.md`（防 Qwen `30k` 悬崖与注意力稀释）。
- 不直改 `~/.gemini/config/hooks.json`（归 Orca `orca-status`）；不移除 `ORCA_PANE_KEY`/`ORCA_AGENT_PANE` 透传守卫。
- 不做 `PostToolUse` 截断大 stdout（Antigravity 官方契约拿不到原始结果）。
- 每项改动完成必过 `check-acceptance.sh`（落地前按手工清单验收）。
