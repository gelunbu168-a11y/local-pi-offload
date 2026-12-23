---
name: antigravity-native-ref
description: Antigravity native customization, plugin, PreToolUse hook, workflow, agy CLI, and pi 1.10.0 integration playbook for diagnosing and evolving local-pi-offload without breaking Orca or bloating main context.
---

# Antigravity 原生机制与自进化手册（sys-curator 专属）

> **边界红线**：仅在用户确认后才改插件/规则；改动 `~/.gemini/config/` 前必检是否会影响 `orca-status`（`~/.gemini/config/hooks.json`）或 Orca 托管的 Antigravity 会话。

## 1. 定制原语、发现优先级与预算上限
- 发现根：工作区 `.agents/`（自 CWD 向上至含 `.git` 根）> 工作区 `skills.json`/`plugins.json` 声明 > 全局 `~/.gemini/config/` > 内置 > 全局声明。
- **Rules**：`GEMINI.md` / `AGENTS.md` 恒生效；单文件上限 **`24,000 B`**，`always_on` + global 共用 **`20,000` tokens**（`defaultRulesBudget`），超限降为路径指针。
- **Skills**：`skills/<name>/SKILL.md`（必填 `name`/`description`），默认仅注入名与描述，按需激活。
- **Plugins**：`plugins/<name>/plugin.json`；**`hooks.json` 必须放插件根目录**（原生插件不做 `hooks/hooks.json` 搬移）；规则放 `rules/AGENTS.md`；可用 `agy plugin list` 查加载状态与组件数，或 `plugin.json` 设 `"disabled": true` 一键关闭。

## 2. Lifecycle Hooks 真实契约（`docs/hooks.md`）
- 仅 **6** 个事件：`SessionStart`、`PreToolUse`、`PostToolUse`、`PreInvocation`、`PostInvocation`、`Stop`（无 `UserPromptSubmit`，近似用 `PreInvocation`）。
- 仅 `type: command`（同步阻塞，默认 timeout 30s）；stdin 为 camelCase JSON，stdout **必须严格 protojson**；用户/工作区 `PreToolUse` 异常 **fail-open**。
- **`PreToolUse`**：支持 `decision: "allow"|"deny"|"ask"|"force_ask"` 及浅合并 `overwrite`。坑：**参数可能以数字字符串（`"1"`/`"120"`）或带引号 `Path` 出现**，解析须兼容；必须保留 `ORCA_PANE_KEY`/`ORCA_AGENT_PANE` 透传守卫。
- **`PostToolUse`**：**拿不到原始工具输出**（只能盲目 `overwriteResult`），不能事后自动压薄大 stdout；重定向仍靠规则自律。
- **Orca 共存**：`~/.gemini/config/hooks.json` 归 Orca（`orca-status`），**绝不直改**；自己的钩子永远放独立插件根目录。

## 3. 原生编排、CLI 与本地 `pi` 1.10.0 互补
- **`run_workflow`**：Python 脚本（`agent`/`parallel`/`pipeline`/`phase`/`with_budget`），**无直接调 shell/`pi` 原语**，只适合云端轻档（`flash`/`flash_lite`）扇出。
- **`conversations` HTTP API**：活动回合内禁用于 spawn/message subagent，未记载给已有会话发消息接口。
- **`agy` CLI**（`~/.local/bin/agy`）：支持 `-p`/`--print`、`--output-format text|json|stream-json`、`plugin list` 等；验证插件钩子最可靠的方法是在全新 `agy -p` 会话里实测触发。
- **本地 `pi` 1.10.0**：
  - 隔离参数：`--no-context-files --no-skills --no-mcp` + `--append-system-prompt`；
  - 角色技能按需挂载：`--skill <dir>`（可重复，渐进式披露）；
  - **跨 `cwd` 连续记忆**：`--continue` **只认当前 `cwd`**（每个 Antigravity 窗口 `scratch/` 不同！），必须用 `--session <最新 .jsonl>`（`pi-role` 已固化）。
  - 并发与代理：Glimmer `≤ 8`、Qwen `≤ 4`（`< 90 KB`）；一律剥离 `http_proxy/https_proxy/all_proxy`。

## 4. 自进化检查清单（改插件后必跑）
1. 语法与 JSON：`bash -n`、`py_compile`、`json.tool`。
2. `agy plugin list` 确认启用状态与组件计数。
3. 跑 `read-guard.py` 单测（含 Orca 透传、`>8KB` 拦截、字符串数字范围、`≤120` 放行、媒体放行、fail-open）。
4. 检查 `~/.gemini/config/hooks.json` 未被改动且 `orca-status` 完好，以及全目录正则零密钥扫描 `0` 命中。
5. 若改了 `PreToolUse` 或 `pi-role`，做一次真机 `agy -p` / 跨 `cwd` 续接冒烟。
