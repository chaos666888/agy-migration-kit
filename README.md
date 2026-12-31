# Antigravity (AGY) Migration Kit / 一键跨机迁移工具包

> **One-click Windows backup & restore toolkit for Google Antigravity (AGY)** — safely migrate your Skills, Plugins, Rules, MCP configs/servers, conversation history, and Artifacts to a new PC with automatic Windows username & runtime path rewriting.
>
> **Google Antigravity (AGY) Windows 一键打包与新机恢复工具包** — 自动检测 SQLite WAL 数据库锁、自动快照旧配置、自动跨用户名重写 JSON / File URI 绝对路径，并自动修复新电脑 `python` / `node` / `uvx` MCP 可执行路径。

---

## ✨ Key Features / 核心特性

- **SQLite WAL Safety Check / 数据库锁安全防损**：完整备份前自动检测运行中的 `Antigravity` / `agy` 进程以及 `conversation_summaries.db` 文件锁，杜绝迁移后聊天索引损坏。
- **Two Flexible Modes / 双模式备份**：
  - `Full`（完整迁移）：`.gemini/config`、`.agents`、`GEMINI.md`、全部聊天记录（`conversations`）、生成物（`brain`）、知识库与状态索引。
  - `ConfigOnly`（轻量配置）：仅迁移 Skills、Plugins、Rules、MCP 配置与用户规则（无需退出 AGY，体积小、几秒完成）。
- **Cross-Username Path Rewriting / 跨用户名路径自动重写**：旧电脑用户名与新电脑不同（如 `C:\Users\alice` → `C:\Users\bob`）时，自动安全重写 `mcp_config.json`、`config.json` 与 `projects/*.json` 中的反斜杠、双反斜杠、正斜杠及 `file://` URI 路径。
- **Auto-Fix MCP Runtimes / 自动探测并修复 MCP 运行时路径**：自动在新电脑上查找 `python.exe`、`node.exe`、`uvx.exe` 的真实安装位置并写回 `mcp_config.json`。
- **Pre-Restore Snapshot / 恢复前自动安全快照**：覆盖前自动备份新机现有 `.gemini/config` 至带时间戳的 `pre-restore-backup-*` 目录。
- **Zero External Dependencies / 零依赖开箱即用**：纯 Windows PowerShell 5.1 + 系统自带 `tar.exe`（Windows 10 1803+ / Windows 11）。

---

## 📂 Repository Contents / 目录结构

```text
agy-migration-kit/
├── 1_一键打包备份.bat     # Double-click launcher (Old PC / 旧电脑双击备份)
├── 1_backup_agy.ps1      # Core backup PowerShell script
├── 2_新电脑一键恢复.bat   # Double-click launcher (New PC / 新电脑双击恢复)
├── 2_restore_agy.ps1     # Core restore, path-rewrite & health-check script
├── .gitignore            # Keeps backups/*.tar.gz out of git commits
├── LICENSE               # MIT License
└── README.md
```

---

## 🚀 Quick Start / 快速上手

### Step 1: Backup on Old PC / 第一步：旧电脑一键打包

1. **Fully quit AGY** (right-click system tray icon → **Quit**) when using `Full` mode so SQLite WAL flushes cleanly.
   （选择完整备份时，请先右键系统托盘彻底退出 AGY。）
2. Double-click **`1_一键打包备份.bat`** (or run PowerShell directly):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\1_backup_agy.ps1
   ```
3. Choose mode **`[1] Full`** or **`[2] ConfigOnly`**.
4. A portable archive `backups\agy-backup-<mode>-<timestamp>.tar.gz` (with embedded `migration_manifest.json`) is generated. Copy the entire `agy-migration-kit` folder (including `backups\`) to your USB drive or cloud storage.

### Step 2: Restore on New PC / 第二步：新电脑一键恢复

1. Install AGY on the new PC, sign in once, then **fully quit AGY**.
2. Double-click **`2_新电脑一键恢复.bat`** (or run PowerShell directly):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\2_restore_agy.ps1
   ```
3. Confirm with `Y`. The script automatically:
   - Snapshots any existing `%USERPROFILE%\.gemini\config`
   - Extracts your Skills, Plugins, Rules, MCP configs, and (in Full mode) conversations & Artifacts
   - Rewrites hardcoded old-PC `%USERPROFILE%` paths in JSON configs to the new PC's username
   - Resolves `python` / `node` / `uvx` executables in `mcp_config.json`
   - Prints a post-restore environment health checklist

### Step 3: Post-Restore Auth / 第三步：补齐新机登录授权

1. Re-authenticate any OAuth plugins (e.g., Gmail, Cloudflare) in the AGY **Plugins Manager**.
2. Install any missing local runtimes (`Python`, `Node.js`, `uv`) flagged by the health checklist.

---

## ⚙️ Advanced CLI Flags / 命令行高级参数

```powershell
# Non-interactive config-only backup (CI / scheduled task friendly)
powershell -ExecutionPolicy Bypass -File .\1_backup_agy.ps1 -Mode ConfigOnly -NonInteractive

# Non-interactive full backup to a custom output folder
powershell -ExecutionPolicy Bypass -File .\1_backup_agy.ps1 -Mode Full -OutputDir "D:\Backups\AGY" -NonInteractive

# Restore a specific archive to a custom target directory (dry/sandbox test)
powershell -ExecutionPolicy Bypass -File .\2_restore_agy.ps1 -ArchivePath ".\backups\agy-backup-config-only-20261231-120000.tar.gz" -TargetProfile "D:\TempProfileTest" -NonInteractive
```

---

## 🔒 Security Note / 安全提示

- Generated `.tar.gz` backups under `backups/` contain your local configurations and conversation history. **Never commit or upload `backups/` to a public repository.**
- This repository includes `.gitignore` rules to ignore `backups/` and `*.tar.gz` by default.

---

## 🚀 Pro Config Pack & 1v1 Migration Service / 进阶配置包与远程代迁移

Want to skip manual MCP debugging and start with a battle-tested Agent workspace?

- **AGY Pro Efficiency Config Pack（¥49 / $12）**：精选高效率通用 Rules 模板、MCP 配置模板清单、常用开发工作流 Skills 与跨机排错手册。
- **1v1 远程换机迁移与 MCP 环境调通服务（¥99）**：一对一远程协助完成旧机安全导出、新机 Python / Node / uv / MCP 全链路恢复与排错，开箱即用。

👉 **Get Pro Pack & Book Engineering Services / 获取 Pro 包与预约服务**：**[https://studio.maijing.top](https://studio.maijing.top)**

---

## 📄 License

MIT License — see [LICENSE](./LICENSE).
