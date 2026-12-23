# `local-pi-offload` 跨机迁移与维护包（Antigravity + 本地 `pi` 双模型）

> 打包日期：2026-12-23 | **零密钥保证**（不含任何 API Key / 密码 / Bearer Token / 私钥 / 历史私有会话）  
> 目标读者：新电脑上的 **Antigravity / 运维 Agent**，可直接按文档完成安装、校准、验收与长期维护。

---

## 一、这是什么？
一套专为 **Antigravity 独立会话** 设计的轻量插件与本地双模型卸载系统：
1. **`PreToolUse` 硬门禁（`read-guard.py`）**：拦截无范围（或 `> 120` 行）直读 `> 8192B` 纯文本（含 `.svg`），放行图片/PDF/Office/音视频与 `≤ 120` 行局部回核；遇 `ORCA_PANE_KEY` / `ORCA_AGENT_PANE` 自动透传（不误伤 Orca）。
2. **本地 `pi` 双模型执行层**（全剥离代理、`--no-context-files --no-skills --no-mcp`、macOS 原子 PID 并发锁）：
   - `pi-digest [--json]`：Glimmer（`≤ 8`）无状态压薄/分诊；
   - `pi-scout [--bash]`：Glimmer（`≤ 8`）物理只读搜索/考古；
   - `pi-judge`：Qwen（`≤ 4`，`< 90 KB`）难推理/交叉仲裁；
   - `pi-redteam`：Qwen（`≤ 4`，`< 90 KB`）对抗式红队挑刺；
   - `pi-role <name>`：有独立会话与专属技能的专题分身（按最新 `.jsonl` 传 `--session`，跨 `cwd` 连续记忆）。
3. **验证与可观测工具（纯只读、零副作用）**：
   - `check-acceptance.sh`（5 道硬验收门禁）
   - `pi-stats`（基于 `~/.cache/pi-roles/usage.jsonl` 零内容遥测）
   - `verify-cites.py`（`<50ms` 机械校验 JSON 引用与原文摘录）
   - `memory-lint.py`（只读体检 `memory.md` 行数/重复/日期/疑似密钥）
4. **持续改进记忆分身（`sys-curator`）**：含 `memory.md`、`roadmap.md` 与 2 个按需专属技能（`orca-native-ref`、`antigravity-native-ref`）。

---

## 二、目录结构
```text
local-pi-offload-bundle/
├── README.md                    # 本文件（总览 + Agent 快速入口）
├── INSTALL.md                   # 详尽安装指南（适配不同 macOS / 软件版本差异）
├── TEST_AND_VERIFY.md           # 测试校准与排查手册（离线 + 在线全覆盖）
├── MAINTENANCE.md               # 长期维护、源码地图、核心契约、改 bug 与 V2 演进史
├── install.sh                   # 幂等一键安装脚本（支持 --dry-run，自动备份，动态渲染 hooks.json）
├── verify.sh                    # 一键全量校准脚本（支持 --skip-mount / --live）
├── templates/
│   ├── GEMINI.md                # 全局精简基线（仅 4 行）
│   ├── pi-models.example.json   # 脱敏模型配置模板（不含密钥）
│   └── pi-settings.example.json # pi 默认配置模板
└── plugin/local-pi-offload/     # 可移植插件本体（已消除硬编码用户名路径）
```

---

## 三、给新机 Agent 的最小阅读入口卡片（任务 → 只读哪一份）

| 你要干什么 | 先只读这一份 | 立刻要跑的命令 |
| :--- | :--- | :--- |
| **全新 Mac 首次安装** | [INSTALL.md](./INSTALL.md) | `./install.sh --dry-run` → `./install.sh` |
| **装完/升级后校准验收** | [TEST_AND_VERIFY.md](./TEST_AND_VERIFY.md) | `./verify.sh` → `./verify.sh --live` |
| **修 bug / 加新 `pi-*` / 加新角色 / 查接口契约** | [MAINTENANCE.md](./MAINTENANCE.md)（重点看第 2、4、5 节） | 改完必跑 `./verify.sh` |
| **继续推进 V2 / 查本机历史踩坑** | `plugin/local-pi-offload/roles/sys-curator/roadmap.md` & `memory.md` | `pi-role sys-curator "<问题>"` |

---

## 四、重要边界（必读）
- **本包不包含也不改动 Orca**（`~/.orca/`、`~/.gemini/config/hooks.json` 均不在写入范围内）。若新机装有 Orca，`install.sh` 会保留原有 `orca-status` 钩子不变。
- **不包含** `local-llm-cluster-bench-and-dispatch` 集群测速技能或任何私钥/API Key/聊天历史 `.jsonl`。
- **原机实测基线**：macOS `13.7.8`（`x86_64`）、`/bin/bash 3.2.57`、`Python 3.9.6`、`pi 1.10.0`、`agy 1.6.3`。已做跨 macOS 版本（Intel / Apple Silicon，macOS 13–16+，Python 3.9–3.13+）兼容处理。
- **版本基线与省 token 提示（`v1.2.1`）**：原机插件已建纯本地 git（`0 remote`，本包排除 `.git` 并过黑名单断言）；Antigravity 停顿 `≥2–5m` 后续聊老长窗易触发前缀缓存重算（20 窗实测占 `79.7%`），阶段收尾建议新开窗口或 `/compact`。
