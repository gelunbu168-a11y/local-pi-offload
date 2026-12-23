# 安装说明（INSTALL.md · 适配不同 macOS 与软件版本）

> 原则：**幂等、自动备份、零硬编码用户名、零密钥写入、绝不覆盖已有 Orca `hooks.json`。**

---

## 一、前置依赖与跨版本兼容说明

| 组件 | 原机基线 | 新机要求 | 版本差异注意 |
| :--- | :--- | :--- | :--- |
| **macOS** | `13.7.8` (`x86_64`) | macOS 13+（Intel / Apple Silicon `arm64` 均可） | `install.sh` 会自动剥离 `com.apple.quarantine` 隔离属性（避免 Gatekeeper 拦截）。 |
| **bash** | `/bin/bash 3.2.57` | `bash 3.2+`（含 Homebrew `bash 5.x`） | 全部 `.sh` 与包装脚本已通过 **bash 3.2** 语法检查（无 `mapfile`/关联数组）。 |
| **Python** | `3.9.6` | **`python3 >= 3.9`**（3.9 / 3.10 / 3.11 / 3.12 / 3.13 均兼容） | 全部 `.py` 脚本仅用标准库、无 PEP 604 `X \| Y` 或 `match` 语法；若用 Homebrew/pyenv Python，确保它在 `install.sh` 运行时的 `PATH` 中，脚本会把其**绝对路径**写死进 `hooks.json`。 |
| **Antigravity + `agy` CLI** | `agy 1.6.3` | 装有 Antigravity 桌面端与 `agy` CLI | Intel/Apple Silicon 上 `agy` 可能在 `~/.local/bin/agy` 或 `/opt/homebrew/bin/agy` 或 `/usr/local/bin/agy`；脚本自动 `command -v agy` 探测。若 `agy plugin list` 子命令在未来新版本改名，请以 `agy --help` 校准 `bin/check-acceptance.sh` 的 gate4。 |
| **`pi` CLI** | `1.10.0` | `pi >= 1.10.0`（支持 `--no-context-files`/`--no-skills`/`--no-mcp`/`--session`/`--skill`） | 若 `pi` 依赖 `node`（如 npm/nvm 安装），确保 `node` 也在 `PATH` 中；新版本若调整了 flag 名称，先跑 `pi --help` 对照 `bin/_common.sh` 与各 `bin/pi-*` 核对（详见 `MAINTENANCE.md` 第四节）。 |
| **内网 / Tailscale** | Tailscale `100.64.0.0/10` | 可达本地推理网关 (`local-gateway`) | **代理踩坑**：本系统所有 `pi-*` 包装器已默认剥离 `http_proxy`/`https_proxy`/`all_proxy`，无需手动改系统代理。 |
| **Orca（可选）** | `1.4.319` | 有或无均可 | 若新机装有 Orca，其 `~/.gemini/config/hooks.json`（含 `orca-status`）**完全不会被改动**；若无 Orca，`check-acceptance.sh` gate4 自动按无 Orca 模式通过。 |

---

## 二、标准安装步骤（推荐新机 Agent 按顺序执行）

### Step 1：确认前置 CLI 与解压
先确认新机上 `node`、`pi`、`agy`、`python3` 均在 `PATH`（若 `pi` 是通过 nvm/npm 安装，务必让非交互 shell 也能找到 `node`）：
```bash
command -v python3 node pi agy
python3 --version && node --version && pi --version && agy --version
tar -xzf local-pi-offload-bundle-2026-12-23.tar.gz
cd local-pi-offload-bundle
```

### Step 2：干跑预检（不写任何文件）
```bash
./install.sh --dry-run
```
核对输出的 `macOS` / `bash` / `python3` / `agy` / `pi` 版本与路径：
- 若 `python3` 显示 `MISSING` 或版本 `< 3.9`：先装 `xcode-select --install` 或 `brew install python`。
- 若 `agy` 或 `pi` 不在 `PATH`：先把对应目录（如 `~/.local/bin`、`/opt/homebrew/bin`）加入 shell `PATH`，再继续。
- 注意：`install.sh` 运行时会把**当前探测到的 `python3` 绝对路径**写入插件 `hooks.json`。后续若卸载了该 Homebrew Python 版本，需重跑 `./install.sh` 重新渲染 `hooks.json`。

### Step 3：执行安装
```bash
./install.sh
```
脚本会自动完成：
1. 若目标 `~/.gemini/config/plugins/local-pi-offload` 已存在，先备份至 `~/.gemini/config/.backups/local-pi-offload-<timestamp>/`；
2. 拷贝插件到 `~/.gemini/config/plugins/local-pi-offload/`；
3. 根据新机真实的 `python3` 与 `$HOME` 渲染 `~/.gemini/config/plugins/local-pi-offload/hooks.json`（并删除 `.template`）；
4. 为 `bin/*` 赋 `chmod +x` 并去除 macOS `quarantine` 扩展属性；
5. 若 `~/.gemini/config/GEMINI.md` 不存在，则安装 `templates/GEMINI.md`；**若已存在则保持不动**（如需替换可加 `--force-gemini-md`，会自动备份）；
6. 创建缓存目录 `~/.cache/pi-roles/{sessions/sys-curator,slots/glimmer,slots/qwen}`；
7. **绝不触碰** `~/.gemini/config/hooks.json` 和 `~/.orca/`。

> **可选参数**：`--skip-gemini-md`（不碰 `GEMINI.md`）、`--force-gemini-md`（备份后覆盖 `GEMINI.md`）、`--target-home <dir>`（沙箱演练用）。

### Step 4：在新机配置 `pi` 的模型与凭据（手工，绝不把明文贴进聊天/代码）
1. 参考 `templates/pi-models.example.json` 配置 `~/.pi/agent/models.json`：
   - 把 `<YOUR_GATEWAY_HOST>` 改为新机实际可达的 `local-gateway` 地址（如内网/Tailscale 地址）；
   - `apiKey` 按 `pi` 1.10.0 官方规范使用环境变量插值 **`"${LOCAL_GATEWAY_API_KEY}"`**（或 `$NAME` / `!command`；**不要写成 `env:NAME`**，否则 `pi` 会把字面串当 key 发出去报 401）。并在运行环境注入 `LOCAL_GATEWAY_API_KEY`。
2. 参考 `templates/pi-settings.example.json` 配置 `~/.pi/agent/settings.json`。默认模板不强依赖 `npm:pi-models-discovery`（因为 `models.json` 已显式列出两个模型）；若需要自动模型发现，再单独执行 `pi install npm:pi-models-discovery`。
3. 如新机模型 ID 与原机不同，修改 `~/.gemini/config/plugins/local-pi-offload/bin/_common.sh` 中的 `GLIMMER_MODEL` / `QWEN_MODEL` 与并发上限 `GLIMMER_CAP` / `QWEN_CAP`。

### Step 5：运行校准与验收
```bash
./verify.sh          # 离线全量校准（0 token，几秒内完成）
./verify.sh --live   # 联调 Glimmer/Qwen/sys-curator/agy PreToolUse 真机拦截
```
详细期望输出与排查见 [TEST_AND_VERIFY.md](./TEST_AND_VERIFY.md)。

### Step 6：在 Antigravity 桌面端启用新窗口
- 若 `agy plugin list` 尚未显示 `local-pi-offload (enabled)`，完全重启一次 Antigravity 桌面端（`Cmd+Q` 后重开）；
- 新开一个窗口，直接用自然语言说 **「回顾一下我们系统的现状和待办」**——若它自动唤醒 `sys-curator` 读记忆回答，则迁移彻底成功！

---

## 三、不同 macOS / 软件版本常见报错排查

| 症状 | 原因 | 修复 |
| :--- | :--- | :--- |
| `hooks.json` 的 hook 不触发 / 报错 `python3: command not found` | GUI 版 Antigravity 的 `PATH` 比终端短 | 重跑 `./install.sh`（已写绝对路径 `python3`），确认 `hooks.json` 中 `command` 指向真实存在的 Python 可执行文件。 |
| `agy plugin list` 找不到 `local-pi-offload` | 桌面端/CLI 版本差异或插件目录位置不对 | 检查 `~/.gemini/config/plugins/local-pi-offload/plugin.json` 是否存在；检查新版本 Antigravity 的 `agy plugin --help` 与插件目录规则；确认未设 `"disabled": true`。 |
| `pi` 报 `~35s read ECONNRESET` 或 `502` | 请求误走了本机 HTTP 代理 | 确认通过 `bin/pi-*` 调用（已剥离代理 env）；若直接调 `pi`，手动 `env -u http_proxy -u https_proxy -u all_proxy ...`。 |
| `pi-stats` 报错 `Invalid isoformat string`（Python 3.9） | 极旧日志里出现非标准时间戳 | 当前 `pi-stats` 已兼容 trailing `Z`；检查 `~/.cache/pi-roles/usage.jsonl` 异常行。 |
| `pi-role` 报错 `--skill` 或 `--no-skills` unknown option | 新机 `pi` 版本低于 `1.10.0` | 执行 `pi update self` 或升级 `pi >= 1.10.0`。 |
| `check-acceptance.sh` gate4 报 `missing 'local-pi-offload (enabled)'` | `agy` CLI 尚未登录/未加载新插件目录，或 `agy` 输出文案在新版变了 | 先跑 `agy plugin list` 看实际输出；若文案变更，更新 `bin/check-acceptance.sh` gate4 的 grep 模式。 |
| 卸载/临时停用插件 | 只需停用或回滚 | 在 `~/.gemini/config/plugins/local-pi-offload/plugin.json` 添加 `"disabled": true`（一键整包停用），或从 `.backups/` 恢复。 |

---

## 四、可选：把旧机 `sys-curator` 历史记忆带过来
本包**已包含** `roles/sys-curator/{prompt.md,memory.md,roadmap.md,skills/}`（已使用可移植 `~/` 路径）。  
若你想连同历史 `.jsonl` 对话也带走，可单独安全拷贝 `~/.cache/pi-roles/sessions/sys-curator/` 到新机同路径（注意先自查里面无敏感信息）。不拷也能正常续接，`memory.md` 与 `roadmap.md` 已包含完整事实。
