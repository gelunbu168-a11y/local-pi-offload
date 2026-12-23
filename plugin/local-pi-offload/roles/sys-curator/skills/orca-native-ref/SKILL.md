---
name: orca-native-ref
description: Orca 1.4.319 native mechanism lookup, diagnostics, and improvement playbook for auditing Orca bots, worker orchestration, automations, and bot-to-bot mail without violating native contracts.
---

# Orca 1.4.319 原生定位与改进手册（sys-curator 专属）

> **边界红线**：仅用于**定位、核验与提出改进方案**；未经用户明确批准，**绝不修改** `~/.orca/` 下任何 bot 配置、技能、记忆或自动化。

## 1. 已核实原生机制速查（Orca 1.4.319）
- **Bot 寻址与消息类型（`orca orchestration send --help`）**：
  - `--to bot:<name>` **无默认 `--type`**，必须显式指定：
    - `--type handoff` = 对方**接管**（转移责任）；
    - `--type question` = 对方完成后**回信给你**（需要回报结果时用这个）；
    - `--type status` = 仅挂在 `Item` 上、**绝不唤醒对方**（对方等答复期间还会拒收，须用 `orchestration reply --id <msg>`）。
- **模型/思考档位派发（`orca orchestration worker-start --help`）**：
  - `pi` 支持 `--model local-gateway/<id>`，并将 `--effort` 映射为 `--thinking`（`off|minimal|low|medium|high|xhigh|max`）。
  - `--item <n>` **仅限 bot 自有聊天内**，且**不能**与 `--on` 跨机并用。
  - `--worktree` 写法：`current` | `new-child --name <short> --repo <git-repo>` | `new-top-level --repo id:<repoId> --name <short>`（bot / 多仓目录建子树须带 `--repo`）。
  - 并发启动单波 `≤ 4`，同一条 shell 并行 + `--spec-file` + 独立回执文件；启动后结束回合等 `worker_done`，**严禁轮询**。
- **恢复与熔断（`orchestration_full.md`）**：
  - `circuit_broken` **仅计 `--retry-of` 链上连续 3 次启动失败**（worker 自己报 `worker_done --outcome failed` **不计入**）。
  - `stop_unknown` / `lost` **须先** `orca orchestration worker-show --dispatch <id>` 查证，不可盲目重试/放弃/重开。
  - 续用原 worker 用 `send --to dispatch:<id>`（`--subject` 非空具体，吃满 90%+ 前缀缓存；勿对已结束 worker 用 `--type question`）。
- **Bot Item 与自动化（实测 `--help`）**：
  - `orca bot item comment <n> --text '<text>'`（**必须带 `--text`**）。
  - `orca automations create --bot <name> --runs-in new --agent pi --model local-gateway/Muse-Glimmer-1.5-30B-NVFP4 --effort off`：可让定时巡检单独跑 Glimmer（保留 bot 家目录/MEMORY/连接器/结果去向），**空出 Qwen 的 4 个槽位**。
  - `--precheck` 仅看退出码（`0`=运行，任何非 0/崩溃/超时=静默 `skipped_precheck`）；绝不把密钥拼进 `--precheck` 命令串。

## 2. 定位与排障步骤（只读）
1. 先看版本与官方文档（**落盘后再 grep，别盲猜**）：`orca --version`、`orca <cmd> <sub> --help`（注意 zsh 多词参数要直接写或用数组，别放标量变量）、`orca skills get orchestration --full`。
2. 查实时状态（轻量 JSON）：`orca bot list --json`、`orca bot work list --bot <name> --json`、`orca automations list --json`、`orca agent models`（注：`task-list`/`gate-list` 需 `ORCA_TERMINAL_HANDLE`）。
3. 核查偏差时，对照上述原生规则输出：**现象 → 原生依据（命令+行号） → 最小改动建议 → 是否影响现有 Orca bots/`consumer_fenced`/Qwen 槽位**。
