# 三个发布前自查工具

面向 Windows PowerShell 5.1 的小工具集，解决三件常被忽略的事：

| 工具 | 解决什么 |
|---|---|
| `check-secrets.ps1` | 推公开仓库前，扫描绝对路径、凭据、手机号等会泄漏个人信息的模式。**扫描器本身可以公开，你的标识留在本地** |
| `check-memory.ps1` | 检查长期记忆/规则文件是否腐化：行数超预算、反引号里的路径失效、无人引用的孤立文件 |
| `ds-peak.ps1` | 判断 DeepSeek API 当前是高峰还是低谷（半价时段），含节假日文件 |

三者都只读文件、不联网、不修改仓库内容（`check-secrets` 只执行 `git grep`）。

## 快速开始

```powershell
# 1. 脱敏扫描（在 git 仓库根目录或脚本所在目录）
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-secrets.ps1

# 2. 记忆/规则整洁检查（默认按 AGENTS.md + memory\INDEX.md 的约定）
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-memory.ps1

# 3. 峰谷价
powershell -NoProfile -ExecutionPolicy Bypass -File .\ds-peak.ps1
```

## check-secrets.ps1

```powershell
.\check-secrets.ps1                    # 扫描已跟踪文件
.\check-secrets.ps1 -Staged            # 只扫暂存区
.\check-secrets.ps1 -History           # 连历史提交一起扫
.\check-secrets.ps1 -RepoRoot D:\repo  # 指定仓库根（脚本不在根目录时）
.\check-secrets.ps1 -Quiet             # 只关心退出码
```

退出码：`0` CLEAN，`1` 有命中，`2` 找不到 git。

### 两层模式

脚本内置一组**通用**模式：绝对用户路径、`SESSDATA`/`bili_jct` 这类会话 cookie、GitHub token、私钥头、手机号。

你自己的标识（用户名、uid、手机号、邮箱）**不要写进这个脚本**——写进仓库根目录的 `.secret-patterns`，一行一个 .NET 正则。该文件必须 gitignore。参照 `.secret-patterns.example` 复制改名。

> 为什么这么拆：脚本要公开，秘密不能公开。扫描器里出现你自己的名字，就是把"我要藏什么"印在门牌上。

### 已知限制

- 需要 git；不是 git 仓库时直接退出（`2`）。
- `git grep` 用的是 POSIX ERE，不支持 lookaround。复杂正则请写进 `.secret-patterns` 并用简单形式。
- 只扫文本；二进制、压缩包内不扫。
- 会 `Set-Location` 到仓库根，脚本退出后调用者的工作目录会变。

## check-memory.ps1

```powershell
.\check-memory.ps1
.\check-memory.ps1 -MaxAgentsLines 150 -MaxIndexLines 50
.\check-memory.ps1 -AgentsFile RULES.md -IndexFile .ai\INDEX.md
.\check-memory.ps1 -LedgerMaxDays 180
.\check-memory.ps1 -ShowOrphans
.\check-memory.ps1 -Strict               # 警告也返回 1，可挂 pre-commit
```

检查六项：

1. 行数预算：若存在 `tools\checks\memory-budgets.json`，读取其中的 `agents_max_lines` / `index_max_lines` / `tool_version_ledger_max_days`；否则用默认值 150 / 50 / 90。可用 `-MaxAgentsLines` / `-MaxIndexLines` / `-LedgerMaxDays` 覆盖。
2. 两份文件里所有反引号包裹的路径，在磁盘上真实存在。
3. `memory\*.md` 中没有任何文件引用的孤立文件（警告，不算错误）。
4. `tools\*.ps1` 每个都在头部声明了 `# candidates:` 行（流程闸门；没有 `tools\` 目录时不报错）。
5. 工具版本台账过期：Markdown 表格首列是 `ffmpeg` / `ffprobe` / `pwsh` / `git` / `powershell.exe` / `node` 之一、第 4 列是 `yyyy-MM-dd` 日期的行；超过 `-LedgerMaxDays` 天未复核算错误，日期格式非法算警告。
6. 悬空的规则编号：定义来自 `AGENTS.md` 的 `**R<sec>.<n>` 与 `memory\规则细则.md` 的 `## R<sec>.<n>`；扫描 `AGENTS.md`、`memory\*.md`、`modes\*.md` 中出现的 `R<sec>.<n>`，未定义算错误。

退出码：`0` 无错误（警告可以有），`1` 有错误；`-Strict` 下警告也返回 1。

### 它默认了一组约定

这个脚本假设你用了这样一套结构：

```
AGENTS.md
memory\INDEX.md
memory\*.md
tools\*.ps1
```

四个参数 `-AgentsFile`、`-IndexFile`、`-MemoryDir`、`-ToolsDir` 可改。`-Root` 不传时：若脚本所在目录有 `AGENTS.md` 则用它，否则用其上一级（适配脚本放在仓库根或 `tools\` 下两种布局）。反引号路径解析会依次在 `memory\`、`modes\`、`tools\`、`projects\` 下找，其中 `memory` / `tools` 可用 `-MemoryDir` / `-ToolsDir` 覆盖，`modes` 和 `projects` 是写死的——你的结构不同，改脚本里那个数组即可。

第 4 项（`# candidates:` 声明）是**流程约定**，不是通用规则：它要求每个工具注释里写一句"为什么自己写、不直接用现成的"。不需要就把第 4 项删掉。

> 说明：本地工作区还有 `check-memory-pollution.ps1`、`check-debug-log.py`、`lessons-decay.py` 等个人扩展钩子，含本机路径；当前仓库版本已移除它们，只保留上面六项通用检查。

### 已知限制

- 仅 Windows PowerShell 5.1 / PowerShell 7。脚本自身保持 ASCII，因为 5.1 会把非 ASCII 源码按 GBK 解码。
- 会读取被检查的文档（UTF-8），但不会改动任何文件。

## 更新记录

- **2026-12-23**：
  - `check-memory.ps1` 同步本地较新版本：支持 `tools\checks\memory-budgets.json`、工具版本台账过期检查（`-LedgerMaxDays`）、悬空 `R<sec>.<n>` 引用检查、`-ShowOrphans` / `-Strict`，并保留自定义文件/目录参数。
  - `check-secrets.ps1` 保留 `-RepoRoot` / `-Quiet`，CLEAN 时补充 Covered / NOT covered / Next 提示，明确“扫描通过不等于可公开”。
  - `ds-peak.ps1` 经比对已包含 40 天节假日前瞻（修复长假覆盖不足），本轮无改动。
  - `check-public-docs.ps1` **不并入本仓库**：它是工作区专用工具，源码含个人化措辞规则并标注 LOCAL ONLY，留在本地。

## ds-peak.ps1

```powershell
.\ds-peak.ps1            # 一行状态
.\ds-peak.ps1 -Json      # 机器可读
.\ds-peak.ps1 -Watch     # 每 30 秒刷新
```

高峰：周一至周五 09:00–12:00、14:00–18:00（北京时间），节假日除外。低谷价是高峰的一半。

节假日写在 `ds-peak-holidays.txt`（与脚本同目录），一行一个 `yyyy-MM-dd`，`#` 开头为注释。没有这个文件也能跑，只是不跳过节假日。

> 价格与时段以 DeepSeek 官方文档为准；这个脚本只做时间判断，不查价。

## 边界声明

- 不含可执行二进制；三个脚本都是纯文本 PowerShell。
- 不含隐藏 Unicode 字符（双向标记、零宽连接符等）。**请自行扫描后再信任本仓库**——规则/工具类包被植入隐藏指令已有公开案例。
- 不联网、不回传任何数据。
- 只做"发布前自查"和"文档整洁"，不管规则内容本身该写什么。

## License

MIT，见 `LICENSE`。版权行写的是 `ireul`，你要换成真名或 GitHub 用户名，改那一行即可。
