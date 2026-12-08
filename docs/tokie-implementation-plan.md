# Tokie 产品与工程实施计划（对齐 Timing.app）

> 本文档为 **Tokie**（macOS 自动时间追踪与生产力工具）的完整设计与研发实施蓝图，功能上全面对齐 [timingapp.com](https://timingapp.com/)（架构基准详见 [timing-app-technical-analysis.md](timing-app-technical-analysis.md)）。由于 Tokie **不上架 Mac App Store**，整体架构完全忽略 App Sandbox 限制，直接采用原生非沙盒系统能力与自由分发路线。

---

## 1. 产品定位与功能对齐矩阵（Timing.app Parity Matrix）

### 1.1 产品定位

**Tokie** 是一款面向 macOS（Apple Silicon 优先，兼容 Intel）的 **Local-First、无感自动采集、隐私优先** 的个人与专业时间追踪应用。它在核心功能上与 Timing.app 保持 1:1 对齐，同时充分放大「不上架 Mac App Store」与「本地开发者友好」的红利，在 **BYOK（自带模型 Key / 本地 Ollama）AI 摘要**、**独立 CLI** 以及 **Local MCP Server** 上提供比 Timing 更彻底的本地控制权。

### 1.2 Timing.app 功能对齐矩阵

| 功能域 | Timing.app 核心能力 | Tokie 实现方案 | 里程碑 |
| --- | --- | --- | --- |
| **应用与文档采集** | 1Hz 采集前台 App、窗口标题、原生文档路径 | `NSWorkspace` 通知 + `AXObserver` 事件 + 1Hz `DispatchSourceTimer` 兜底 + `AXUIElement`（带 300ms 超时）+ `CGWindow` 兜底 | M1 |
| **无插件浏览器追踪** | Safari/Chrome/Arc/Brave/Edge/Firefox URL 与标题 | 原生 AppleEvent（`AESendMessage` 带硬超时；窗口/标题变化时立即发送，标题不变时每 5~10 秒低频兜底以捕获 SPA 路由变化）（Chromium/Safari）+ AX 地址栏解析（Firefox） | M1 |
| **隐私与敏感脱敏** | 隐身窗口替换为 `"Private"`；排除敏感应用 | 隐身窗口识别 **Fail-Closed**（无法确认为普通窗口即记为 `"Private"`）+ 密码管理器默认脱敏 + 全局 Exclusion 规则 | M1 |
| **双进程常驻架构** | `Timing.app` + `TimingHelper.app` 常驻采集 | `Tokie.app`（GUI）+ `TokieHelper.app`（`SMAppService.agent` LaunchAgent + KeepAlive 崩溃自拉起 + 菜单栏 + 采集器 + AppleScript 端） | M1 |
| **本地规范化存储** | 本地 `SQLite.db` 字典规范化存储 | `~/Library/Application Support/Tokie/tokie.sqlite`（SQLite WAL + `GRDB.swift`） | M1 |
| **多级项目与规则引擎** | 树状项目、First Match Wins、星期/Profile 条件 | `projects` 自引用树 + `rules` JSON 谓词引擎 + 字典 ID 批量重算历史 | M2 |
| **手动计时器** | 菜单栏/主界面一键启停计时器 | `task_entries(is_running=1)` 状态持久化 + 跨进程 Darwin 通知即时同步 UI | M2 |
| **空闲检测与返工确认** | 键鼠空闲检测（不打断手动 Timer）、返工弹窗 | `CGEventSource`（`kCGAnyInputEventType`）空闲监听 + 视频播放电源断言抑制 + 浮动 `NSPanel` 归类或丢弃空白段 | M3 |
| **视频通话与会议识别** | Zoom/Teams/Meet/Slack/FaceTime 通话提醒 | CoreAudio **进程级**麦克风占用（macOS 14.2+）为主信号 + 进程窗口 / 会议 URL 辅助；忽略 `< 60s`；会后通知 | M3 |
| **日历集成** | 对接 `Calendar.app` 展示日程并辅助归类 | `EventKit`（`EKEventStore`，由 Helper 单点持有授权）拉取已同步的 Apple/Google/Exchange/Outlook 日历 | M3 |
| **垂直时间线与建议块** | 多轨时间线、缩放、拖拽归类、虚线建议时间块 | AppKit/SwiftUI 混合时间线画布 + `BlockClusterer` 会话聚类算法 | M4 |
| **生产力评分与报表导出** | 项目权重加权评分、PDF/XLSX/CSV 导出 | 加权评分聚合器（M4）+ Overview 仪表盘与 CSV/JSON/Markdown 导出（M5）+ PDF/XLSX 导出（M7） | M4 / M5 / M7 |
| **AI 时间线摘要** | 时间线建议块一键生成任务标题与备注（✨） | BYOK 抽象（OpenAI / Anthropic / 本地 Ollama），带脱敏压缩与 `⌥ Alt` 填充备注 | M5 |
| **本地自动化与生态** | AppleScript (`TimingHelper`)、URL Scheme、`MCP` | `TokieHelper.sdef`、`tokie://` 协议、`tokie` CLI + Local MCP（`stdio` 于 M6；带 Token 鉴权的 localhost HTTP 于 M7） | M6 / M7 |
| **iOS Screen Time 导入** | 借助 iCloud + Full Disk Access 读取 `knowledgeC.db` | **高风险私有数据源**：M0 先验证当前 macOS 上 iOS 数据实际落在 `knowledgeC.db` 还是 Biome（SEGB）流，再实现只读水位线导入 | M0 验证 / M7 实现 |
| **可选多机云同步** | Timing Sync 多 Mac 同步与团队隔离 | 从 V1 起即为同步实体保留 `uuid` 并由触发器写入 `sync_changelog`，作为 M8 可选扩展（如 iCloud CloudKit 或自建服务端） | M8 (可选) |

---

## 2. 整体技术栈与非沙盒架构红利

### 2.1 技术选型

| 层级 | 选型 | 理由与职责边界 |
| --- | --- | --- |
| **开发语言** | **Swift 6**（开启严格并发检查） | 利用 `actor`、`Sendable` 与 `AsyncSequence` 保障后台采集状态机与多进程读写的线程安全 |
| **UI 框架** | **SwiftUI + AppKit 混合** | 侧边栏、设置页、报表看板、规则编辑器使用 **SwiftUI**；高帧率垂直时间线缩放画布、返工浮动弹窗 (`NSPanel`)、菜单栏 `NSStatusItem` 使用 **AppKit** |
| **本地数据库** | **SQLite (WAL) + `GRDB.swift`** | 零外部进程依赖、WAL 模式天然支持 `TokieHelper` 写与 `Tokie` / `tokie` CLI 并发读；GRDB 提供强类型 Record 与迁移管理 |
| **进程架构** | **`Tokie.app` + `TokieHelper.app` + `tokie` CLI** | 三者共享纯逻辑的 `TokieCore` Swift Package（规则引擎、聚类、SQLite 访问行为完全一致）；依赖 AppKit / AX / CoreAudio 的采集代码放在仅 Helper 链接的 `TokieTracking`，CLI 不链接任何 UI 或系统采集框架 |
| **轻量 IPC** | **Darwin Notifications + Unix Domain Socket** | `CFNotificationCenterGetDarwinNotifyCenter` 广播数据库变更与 Timer 状态（无 payload）；UDS（文件权限 `0600` + `getpeereid` 校验同 UID）用于 GUI/CLI 向 Helper 下发实时控制指令、查询 Helper 的 TCC 权限状态与日历事件 |
| **自动更新** | **Sparkle 2** | 官网直装标准方案，支持 EdDSA 签名校验、静默后台检查与增量更新 |
| **日志与可观测性** | **`OSLog` (`Logger`)** | 零开销结构化日志，按 Subsystem (`com.tokie.app` / `com.tokie.helper`) 分级输出，支持导出脱敏诊断包 |

### 2.2 「不上架 App Store」带来的 6 项直接工程红利

1. **完全关闭 App Sandbox（`com.apple.security.app-sandbox = NO`）**：无需为沙盒容器路径重定向、临时权限例外（Temporary Exception Entitlements）与审核拒审风险编写任何妥协代码。
2. **直连标准应用支持目录**：数据库、Unix Socket、缓存和预编译脚本直接存放于 `~/Library/Application Support/Tokie/`，CLI 与 GUI 访问路径完全透明一致。
3. **可使用全局 TCC 能力（但仍须逐项授权）**：可使用 `AXUIElement` 遍历全局前台窗口树、`CGWindowListCopyWindowInfo` 兜底窗口标题、以及通过 `AESendMessage` 向任意浏览器查询标签页。**注意：关闭沙盒 ≠ 免除 TCC**——Accessibility、Automation、Screen Recording、Full Disk Access、Calendar 仍需用户按 Bundle 逐项授权，且授权归属于实际调用 API 的进程（见 §2.4）。
4. **可读取系统私有使用数据库**：引导用户开启 Full Disk Access 后，可只读打开 `knowledgeC.db` / Biome 流，无沙盒隔离阻断（该数据源为 Apple 私有且无文档，结构与位置随系统版本变化，见 §5.3 风险说明）。
5. **内嵌独立 Helper 与命令行工具**：通过 `SMAppService.agent` 注册 LaunchAgent 拉起 `TokieHelper.app`（`KeepAlive = { SuccessfulExit = false }`：崩溃或升级自重启时以非零状态退出，由 `launchd` 自动拉起；仅用户从菜单栏主动退出时以 0 退出、不再拉起。Helper 启动时对 `~/Library/Application Support/Tokie/helper.lock` 加 `flock` 独占锁，保证全局单实例；plist 配置 `AssociatedBundleIdentifiers` 使系统设置 Login Items 正确展示 "Tokie" 品牌），并在 App Bundle 内嵌 `tokie` 二进制（Settings 中一键软链至 `~/.local/bin/tokie`，或经管理员授权安装到 `/usr/local/bin`——Apple Silicon 默认无此目录），默认以 `stdio` 运行 MCP Server。
6. **自由发布与热更新**：直接走 **Developer ID Application 签名 → Hardened Runtime → `notarytool` 公证 → DMG 分发 → Sparkle 2 Appcast**，迭代发布无需等待 App Store 人工审核。

### 2.3 整体系统架构图

```mermaid
flowchart TD
    subgraph OS["macOS 系统数据源与硬件状态"]
        WS["NSWorkspace / Space 切换 / 睡眠唤醒通知"]
        AX["AXUIElement (300ms 超时保护)"]
        AS["AppleEvents (Safari / Chrome / Arc / Brave / Edge)"]
        CGW["CGWindowListCopyWindowInfo (Screen Recording 兜底)"]
        HID["CGEventSource (HID 键鼠空闲检测)"]
        CA["CoreAudio (DeviceIsRunningSomewhere 硬件占用元数据)"]
        EK["EventKit (Calendar.app 多账户日程)"]
        KDB["knowledgeC.db (iOS Screen Time 跨设备库)"]
    end

    subgraph HELPER["TokieHelper.app (LSUIElement 后台常驻进程，持有全部采集类 TCC 授权)"]
        COL["ActivityCollector (事件驱动 + 1Hz 兜底 + SessionBuffer)"]
        IDLE["IdleMonitor & CallDetector 状态机"]
        CAL["CalendarService (EventKit 单点授权)"]
        ST["ScreenTimeImporter (M7, 只读水位线导入)"]
        MENU["NSStatusItem 菜单栏 & 返工/会后弹窗"]
        SDEF["TokieHelper.sdef (AppleScript 服务端)"]
        UDS["Unix Domain Socket 控制服务端 (0600 + getpeereid)"]
    end

    subgraph CORE["TokieCore (共享纯逻辑 Swift Package)"]
        RULE["RuleEngine (Exclusions + First Match Wins)"]
        CLUS["BlockClusterer (Gap-tolerant 建议块聚类)"]
        ANAL["Analytics (生产力评分 & 报表聚合)"]
        AI["AISummaryService (BYOK: OpenAI / Anthropic / Ollama)"]
    end

    subgraph DB_LAYER["本地持久化 (~/Library/Application Support/Tokie/)"]
        SQLITE[("tokie.sqlite (SQLite WAL 模式)")]
        DARWIN["Darwin Notification (数据变更广播)"]
    end

    subgraph GUI["Tokie.app (主交互窗口)"]
        TL["Review 垂直多轨时间线"]
        OV["Overview 仪表盘 & 报表导出"]
        PRJ["Projects & Rules 可视化编辑器"]
        SET["TCC 权限体检与 BYOK 设置"]
    end

    subgraph CLI_MCP["tokie (CLI & Local MCP Server)"]
        CLI["命令行查询 / 导出 / 启停计时"]
        MCP["MCP Server (stdio; M7: 127.0.0.1 HTTP + Bearer Token)"]
    end

    WS --> COL
    AX --> COL
    AS --> COL
    CGW --> COL
    HID --> IDLE
    CA --> IDLE
    KDB --> ST

    COL --> RULE
    IDLE --> COL
    ST --> RULE
    RULE --> SQLITE
    SQLITE --> DARWIN

    DARWIN -.-> GUI
    SQLITE <--> CORE
    CORE <--> GUI
    CORE <--> CLI_MCP
    EK --> CAL
    CAL --> IDLE
    CLI_MCP -.->|UDS 控制计时/暂停| UDS
    GUI -.->|UDS 控制计时/暂停/权限状态/日历事件| UDS
    SDEF --> UDS
```

### 2.4 TCC 权限归属矩阵

所有采集类 API 均在 `TokieHelper` 内调用，因此授权统一授予 `TokieHelper.app`（System Settings 中显示为 "TokieHelper"，Onboarding 需明确告知用户）。`Tokie.app` 不直接调用这些 API，其权限体检看板通过 UDS 的 `permission_status` 指令向 Helper 查询真实状态（在 GUI 进程内调用 `AXIsProcessTrusted()` 只能得到 GUI 自身的状态，结果是错的）。

| 权限 | 持有进程 | 用途 | 请求时机与策略 |
| --- | --- | --- | --- |
| Accessibility | `TokieHelper` | L1 窗口标题/文档、Firefox 地址栏、`AXObserver` | Onboarding 必需 |
| Automation（逐浏览器） | `TokieHelper` | L2 读取活动标签页 URL/标题 | Onboarding 中对已安装浏览器逐个**主动**触发授权；采集热路径只调用 `AEDeterminePermissionToAutomateTarget(..., askUserIfNeeded: false)` 检查，**绝不在采集时弹出模态授权框** |
| Screen Recording | `TokieHelper` | L3 `CGWindow` 标题兜底 | 可选，Settings 中按需开启 |
| Calendar（Full Access） | `TokieHelper` | 会后录入匹配日程；GUI 时间线日历轨经 UDS 向 Helper 取事件 | 首次启用日历集成时；单点授权，避免两次弹窗 |
| Notifications | `TokieHelper` | 会后通知、空闲提醒 | Onboarding |
| Full Disk Access | `TokieHelper` | iOS Screen Time 导入 | M7，用户启用该功能时 |

---

## 3. 工程目录与模块化结构（Monorepo Layout）

采用单一仓库多 Target 结构。纯业务逻辑沉入 `TokieCore`（不依赖 AppKit / AX / CoreAudio / EventKit，可被 CLI 链接，单元测试不依赖 UI 即可高速运行）；依赖系统采集框架的代码放入仅 `TokieHelper` 链接的 `TokieTracking`；Sparkle 只由 `Tokie.app` 直接依赖：

```text
tokie/
├── Tokie.xcworkspace/                 # 统一组织 App、Helper、CLI 与本地 Packages
├── docs/
│   ├── timing-app-technical-analysis.md
│   └── tokie-implementation-plan.md
├── Packages/
│   ├── TokieCore/                     # 纯逻辑；被 App / Helper / CLI 共同链接
│   │   ├── Package.swift              # 仅依赖 GRDB.swift
│   │   ├── Sources/TokieCore/
│   │   │   ├── Models/                # GRDB Record 模型 (AppActivity, TaskEntry, Project, Rule...)
│   │   │   ├── Storage/               # DatabaseManager, Migrations, SchemaVersionGate, DictionaryCache, DictionaryGC
│   │   │   ├── Rules/                 # RuleEngine, RulePredicate, ExclusionFilter, BatchReclassifier
│   │   │   ├── Clustering/            # BlockClusterer, SuggestedBlock
│   │   │   ├── Analytics/             # ProductivityCalculator, ReportQueryService (重叠优先级口径)
│   │   │   ├── AI/                    # AIProviderProtocol, OpenAIProvider, AnthropicProvider, OllamaProvider, PromptRedactor
│   │   │   ├── Export/                # CSV / JSON / Markdown Exporter (M5)；PDF / XLSX Exporter (M7)
│   │   │   └── IPC/                   # DarwinNotifier, ControlSocketClient, ControlProtocol
│   │   └── Tests/TokieCoreTests/      # 规则、聚类、迁移、约束、Mock knowledgeC、脱敏与评分单测
│   └── TokieTracking/                 # 仅 TokieHelper 链接
│       ├── Package.swift              # 依赖 TokieCore
│       ├── Sources/TokieTracking/
│       │   ├── Collection/            # ActivityCollector, AXExtractor, AXObserverHub, BrowserExtractor, PrivateWindowDetector, CGWindowExtractor, SessionBuffer, SessionSlicer, BundleVersionWatcher
│       │   ├── Monitoring/            # IdleMonitor, PowerAssertionProbe, CallDetector, CoreAudioProcessProbe, MicOwnerResolver
│       │   ├── Integrations/          # CalendarService (EventKit), ScreenTimeImporter (knowledgeC / Biome, M7)
│       │   └── IPC/                   # ControlSocketServer
│       └── Tests/TokieTrackingTests/  # 隐身窗口 Fail-Closed、AppleEvent 超时、空闲抑制、麦克风进程归属等
├── Apps/
│   ├── Tokie/                         # 主 GUI App (com.tokie.app)
│   │   ├── App/                       # TokieApp.swift, AppDelegate, SparkleUpdater（唯一依赖 Sparkle 的 Target）
│   │   ├── Features/
│   │   │   ├── Timeline/              # NSView 垂直时间线画布、缩放标尺、拖拽归类、建议块浮层
│   │   │   ├── Overview/              # 生产力评分卡片、应用/网页/项目分布图表
│   │   │   ├── Projects/              # 树状项目编辑器、RuleBuilderView、实时命中预览
│   │   │   ├── Reports/               # 多维筛选器、导出面板
│   │   │   └── Settings/              # TCC 权限体检中心、空闲/通话阈值、AI BYOK、Screen Time 引导
│   │   └── Resources/                 # Info.plist (非沙盒), Entitlements, Assets
│   └── TokieHelper/                   # 后台常驻 Helper (com.tokie.helper, LSUIElement = true)
│       ├── HelperMain.swift           # 常驻生命周期、App Nap 豁免、采集调度器、迁移执行者、通话结束通知
│       ├── MenuBar/                   # NSStatusItem Popover（当前活动、快捷计时、今日概览）
│       ├── Prompts/                   # 空闲返工归类 NSPanel、会后快速录入 NSPanel
│       ├── Scripting/                 # TokieHelper.sdef 与 AppleScript Command Handlers
│       └── Resources/                 # Info.plist（各 TCC UsageDescription）、LaunchAgent plist
└── Tools/
    └── TokieCLI/                      # 命令行与 Local MCP Server (二进制名: tokie)
        ├── Main.swift                 # ArgumentParser 子命令 (status, start, stop, summary, export, mcp, install-cli)
        └── MCP/                       # MCPServer (stdio；M7: localhost HTTP + Token) & 12 个 Tool 实现
```

---

## 4. 本地数据库 Schema 设计（SQLite + GRDB）

### 4.1 存储路径与连接配置

* **文件路径**：`~/Library/Application Support/Tokie/tokie.sqlite`
* **Pragma 分两类**：
  ```sql
  -- (a) 持久化到数据库文件：仅由 Helper 在建库/迁移时设置一次
  PRAGMA auto_vacuum = INCREMENTAL; -- 须在建库首个表之前设置，供 §4.4 字典回收后释放空间
  PRAGMA journal_mode = WAL;

  -- (b) 仅对当前连接生效、不写入文件：三个进程的「每一个」连接都必须设置
  PRAGMA foreign_keys = ON;
  PRAGMA busy_timeout = 5000;
  PRAGMA synchronous = NORMAL;
  ```
  (b) 类统一由 `TokieCore` 的 `DatabaseManager` 在 GRDB `Configuration.prepareDatabase` 中设置（GRDB 默认已开启 `foreign_keys`，仍显式设置以防配置漂移），App、Helper、CLI 只能通过 `DatabaseManager` 打开数据库，禁止自行构造连接——否则某个 CLI 连接可能在没有外键约束的情况下写入。
  **不开启 `recursive_triggers`**：已实测（sqlite3 CLI），无论 `recursive_triggers` 为 OFF 或 ON，`ON DELETE CASCADE` 删除的子项目与规则都会触发各自的 `AFTER DELETE` 触发器，`sync_changelog` 能完整记录级联删除；而开启它会让 `INSERT OR REPLACE` 额外触发 DELETE 触发器，为同一 `uuid` 记录多余的「删除 + 插入」流水。
* **并发模型**：`TokieHelper` 持有可写 `DatabasePool`（WAL 模式下 1 写多读不互相阻塞）；`Tokie.app` 正常持有读写连接（用于用户编辑项目、规则、TaskEntry），`tokie` CLI 按只读模式（`Configuration(readonly: true)`）或通过 UDS 请求 Helper 执行写入，避免锁竞争。长事务（如全量规则重算）分批提交，单批 `< 200ms`，避免 Helper 写入触发 `busy_timeout`。
* **Schema 迁移与版本门禁（三进程共享一库）**：
  1. **唯一迁移执行者**：只有 `TokieHelper` 在启动时运行 GRDB `DatabaseMigrator`；`Tokie.app` 与 CLI 永不执行迁移。
  2. **版本门禁（`SchemaVersionGate`）**：每个二进制编译期内置其支持的 `PRAGMA user_version` 上限。打开数据库时若库版本 **高于** 自身版本，则进入只读降级模式并提示「请更新 Tokie / 重启 Helper」，**绝不写入**；若库版本 **低于** 自身版本（Helper 尚未迁移），GUI/CLI 通过 UDS 请求 Helper 迁移，Helper 不可达则只读。
  3. **升级流程（Helper 自检版本并自重启，不依赖 GUI）**：
     * **为什么不由 GUI 驱动**：① Sparkle 后台静默更新走「退出时安装（install on quit）」路径，不会触发 `updaterWillRelaunchApplication`，新版 GUI 可能数天后才被打开，期间旧 Helper 会一直在已被替换的 Bundle 上运行旧代码；② Helper 以 0 退出后 `launchd` 视其为正常结束，对已注册的 agent 再调用 `SMAppService.agent.register()` 不会启动已停止的 job，Helper 可能再也不会运行；③ 由 GUI 在 `launchd` 之外直接拉起 Helper，该实例没有 KeepAlive 保护，且下次登录时 `launchd` 会再启动一个，形成双实例。
     * **做法**：Helper 用 `DispatchSource` 监听自身所在 App Bundle 的 `Contents/Info.plist`（并每 10 分钟兜底比对一次 `CFBundleVersion`）。检测到版本号变化且文件在 5 秒内不再变动（Sparkle 替换完成）后，Helper Flush `SessionBuffer`、关闭数据库，并以**非零状态**退出；`launchd` 按 KeepAlive 从新 Bundle 拉起新版 Helper，由其执行迁移并恢复采集。`launchd` 默认 `ThrottleInterval`（约 10 秒）恰好覆盖替换窗口，即使在替换途中被拉起旧版，它也会再次检测到版本变化并重启。
     * **单实例保护**：任何途径启动的 Helper 若拿不到 `helper.lock` 的 `flock` 独占锁，立即以 0 退出。GUI 永不在 `launchd` 之外直接启动 Helper；UDS 不可达时 GUI 只提示「Helper 未运行」并提供「重新注册」按钮（`unregister()` 后再 `register()`，plist 设 `RunAtLoad = true` 使其立即启动）。
     * 这一流程同时覆盖「更新后立即重启」与「退出时安装」两条 Sparkle 路径，GUI 无需参与。
  4. 迁移只做向前兼容的加列/加表；破坏性变更走「新表 + 回填 + 切换」两步，跨两个版本完成。

### 4.2 核心 SQLite DDL

```sql
-- 1. 设备来源表（本机 Mac + 导入的 iPhone / iPad + 预留多机扩展）
CREATE TABLE devices (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uuid TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    platform TEXT NOT NULL CHECK (platform IN ('macos', 'ios', 'ipados')),
    is_current_device INTEGER NOT NULL DEFAULT 0,
    last_seen_at REAL NOT NULL
);

-- 2. 规范化字典表：应用 / 窗口标题 / 路径或URL
CREATE TABLE applications (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    app_key TEXT NOT NULL UNIQUE,   -- 身份键：有 bundle_id 时为 bundle_id；否则为 'exec:' || 可执行文件绝对路径（部分 Java / CLI 进程无 bundle_id）
    bundle_id TEXT,
    executable_path TEXT,
    display_name TEXT NOT NULL,
    category TEXT
);

CREATE TABLE titles (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    value TEXT NOT NULL UNIQUE
);

CREATE TABLE paths (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    value TEXT NOT NULL UNIQUE,
    domain TEXT -- 对 URL 提取主域名，加速按域名聚合与规则命中
);

-- 3. 层级项目表
CREATE TABLE projects (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uuid TEXT NOT NULL UNIQUE,      -- 同步身份（M8），V1 起即生成，避免日后破坏性迁移
    parent_id INTEGER REFERENCES projects(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    color_hex TEXT NOT NULL DEFAULT '#3B82F6',
    productivity_score REAL NOT NULL DEFAULT 1.0 CHECK (productivity_score BETWEEN 0.0 AND 1.0),
    hourly_rate REAL,
    is_billable INTEGER NOT NULL DEFAULT 0,
    is_archived INTEGER NOT NULL DEFAULT 0,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL
);

-- 4. 规则与全局排除表
CREATE TABLE rules (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uuid TEXT NOT NULL UNIQUE,
    project_id INTEGER REFERENCES projects(id) ON DELETE CASCADE, -- 分类规则必填；排除规则必为 NULL
    is_exclusion INTEGER NOT NULL DEFAULT 0 CHECK (is_exclusion IN (0, 1)),
    -- 注意：不能写成 IN ('drop', 'redact_title', NULL)——'foo' IN (..., NULL) 结果为 NULL 而非 false，CHECK 会放行任意非法值
    exclusion_action TEXT CHECK (exclusion_action IS NULL OR exclusion_action IN ('drop', 'redact_title')),
    priority INTEGER NOT NULL DEFAULT 0,
    match_mode TEXT NOT NULL DEFAULT 'all' CHECK (match_mode IN ('all', 'any')),
    conditions_json TEXT NOT NULL CHECK (json_valid(conditions_json)),
    is_enabled INTEGER NOT NULL DEFAULT 1,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL,
    -- 排除规则与分类规则二选一，杜绝「半排除半分类」的脏数据
    CHECK (
        (is_exclusion = 1 AND project_id IS NULL AND exclusion_action IS NOT NULL) OR
        (is_exclusion = 0 AND project_id IS NOT NULL AND exclusion_action IS NULL)
    )
);

-- 5. 机器采集原始活动事实表（对应 Timing 的 AppActivity）
CREATE TABLE app_activities (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER NOT NULL REFERENCES devices(id),
    start_at REAL NOT NULL, -- Unix epoch (seconds, 支持毫秒小数)；单行最长 900s（见 §4.3）
    end_at REAL NOT NULL,
    tz_offset_seconds INTEGER NOT NULL, -- 采集时本地时区偏移；按日分桶、weekday / timeOfDay 规则均以此为准（跨时区出差、DST 不漂移）
    application_id INTEGER NOT NULL REFERENCES applications(id),
    title_id INTEGER REFERENCES titles(id),
    path_id INTEGER REFERENCES paths(id),
    browser_profile TEXT,
    project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
    is_project_locked INTEGER NOT NULL DEFAULT 0, -- 1 表示用户手动拖拽指定，重算规则时不覆盖
    is_idle INTEGER NOT NULL DEFAULT 0,
    source TEXT NOT NULL DEFAULT 'macos_tracker'
        CHECK (source IN ('macos_tracker', 'ios_screentime', 'call_detector', 'idle_resolved')),
    CHECK (end_at >= start_at),
    CHECK (end_at - start_at <= 900) -- 硬保证所有写入路径（含 ios_screentime / call / idle）经统一切片函数按 ≤900s 拆分，确保 §4.3 索引范围永远有界
);

-- 6. 人类语义化任务时间块（对应 Timing 的 TaskActivity / Time Entries）
CREATE TABLE task_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uuid TEXT NOT NULL UNIQUE,
    device_id INTEGER NOT NULL REFERENCES devices(id),
    start_at REAL NOT NULL,
    end_at REAL NOT NULL, -- 运行中（is_running=1）为 Helper 每 30s 更新的心跳时间（休眠期间暂停）。「Helper 启动恢复」与「系统唤醒」两种场景采用同一规则：心跳断档 >120s 则先定格于最后心跳并弹出可调整通知（「停在休眠/停机时刻」或「继续计时并计入断档时间」），<=120s（如升级重启）无缝续跑
    tz_offset_seconds INTEGER NOT NULL,
    title TEXT NOT NULL,
    notes TEXT,
    project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
    billing_status TEXT NOT NULL DEFAULT 'unbilled'
        CHECK (billing_status IN ('unbilled', 'billed', 'non_billable')),
    source TEXT NOT NULL DEFAULT 'manual_timer'
        CHECK (source IN ('manual_timer', 'manual_entry', 'suggested_block', 'call_prompt', 'calendar', 'idle_prompt', 'mcp', 'applescript')),
    is_running INTEGER NOT NULL DEFAULT 0 CHECK (is_running IN (0, 1)),
    ai_generated INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL,
    CHECK (end_at >= start_at)
);

-- 7. 键值元数据与多机增量同步预留表（M7 ScreenTime 水位线 / M8 同步）
--    sync_changelog 从 V1 起即由 projects / rules / task_entries 的 AFTER INSERT/UPDATE/DELETE 触发器写入（以 uuid 为实体标识）：
--    1) task_entries 的 UPDATE 触发器必须带 WHEN 条件，跳过心跳更新（OLD.is_running=1 AND NEW.is_running=1 且仅 end_at/updated_at 变化），防止每小时写入 120 条心跳噪音；
--    2) projects 删除引发的 ON DELETE CASCADE 会触发子项目与 rules 各自的 AFTER DELETE 触发器（无需 recursive_triggers，见 §4.1），删除流水完整；
--    3) 写入路径禁止使用 INSERT OR REPLACE（会以「删除 + 插入」形式产生多余流水），统一使用 UPSERT（INSERT ... ON CONFLICT DO UPDATE）。
--    未开启同步时定期截断已超过 30 天的流水。
CREATE TABLE app_metadata (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE sync_changelog (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    entity_type TEXT NOT NULL,
    entity_uuid TEXT NOT NULL,
    operation TEXT NOT NULL CHECK (operation IN ('insert', 'update', 'delete')),
    payload_json TEXT,
    created_at REAL NOT NULL,
    synced_at REAL
);
```

### 4.3 索引与内存字典缓存策略

* **核心查询索引**：
  ```sql
  CREATE INDEX idx_app_activities_range ON app_activities(start_at, end_at);
  CREATE INDEX idx_app_activities_project_range ON app_activities(project_id, start_at);
  CREATE INDEX idx_app_activities_source_range ON app_activities(source, start_at);
  CREATE INDEX idx_task_entries_range ON task_entries(start_at, end_at);
  -- UNIQUE 部分索引：数据库层面保证任意时刻至多一个运行中的计时器
  CREATE UNIQUE INDEX idx_task_entries_single_running ON task_entries(is_running) WHERE is_running = 1;
  ```
* **区间查询写法**：
  * `app_activities` 的 `(start_at, end_at)` 复合索引只能用上 `start_at` 前缀，因此数据库硬约束（§4.2 `CHECK (end_at - start_at <= 900)`）及统一切片写入器保证所有来源的单行均不超过 900 秒，区间重叠查询统一写成 `WHERE start_at >= :from - 900 AND start_at < :to AND end_at > :from`，使索引范围有界。
  * **注意**：`task_entries` 没有 900 秒上限（用户可能开启数小时的手动计时或跨日记录），查询 `task_entries` **绝不能**套用 `- 900` 裁剪，须以 `WHERE start_at < :to AND end_at > :from` 查询。
* **内存 LRU 字典缓存**：`TokieHelper` 在内存中维护大小约 2,000 条的 `(app_key -> id)`、`(title -> id)`、`(path -> id)` 映射缓存，避免每次落盘都执行 `SELECT id` 查字典表。

### 4.4 隐私数据生命周期：字典回收与保留策略

* **字典孤儿回收（`DictionaryGC` 单点串行化）**：`titles` / `paths` 是共享字典，删除或脱敏 `app_activities` 行只会断开引用，**原始字符串仍留在字典表中**。为防止 GUI 删掉字典行后 Helper 内存 LRU 缓存仍持有旧 ID 导致 `FOREIGN KEY constraint failed`，**`DictionaryGC` 必须且仅在 `TokieHelper` 进程内执行**（GUI 完成删除/脱敏/保留期清理后通过 UDS 触发 Helper），在 Helper 中与 `SessionBuffer` 写入串行化：先失效/清理内存 LRU 缓存对应条目，再删除无引用字典行并执行 `PRAGMA incremental_vacuum`。
* **新增 Exclusion 规则的追溯语义**：保存时弹窗让用户选择「仅对今后生效」或「同时应用于历史」（默认后者）。选择后者时，`drop` 删除历史命中行、`redact_title` 将历史命中行的 `title_id` / `path_id` 置 NULL，随后通过 UDS 触发 Helper 执行 `DictionaryGC`。
* **保留期**：Settings 提供原始 `app_activities` 保留期（默认永久，可选 90 天 / 1 年）；`task_entries` 不受影响。到期数据按天批量删除并触发 `DictionaryGC`。
* **静态加密**：数据库不额外加密，依赖 FileVault；诊断包导出时剔除标题、路径、URL。

### 4.5 时间口径与重叠优先级（报表唯一口径）

* **按日分桶与跨午夜裁剪**：以每行 `tz_offset_seconds` 换算为当地日期，跨时区出差时「某天」仍对应用户当时所在地的日历日。任何跨越日界（如 `23:55 ~ 00:05`）或查询窗口边界的活动/任务，在聚合时长前**必须先与目标窗口求交集裁剪**（`[max(start_at, windowStart), min(end_at, windowEnd)]`），避免跨日重复统计。
* **追踪时长**：`app_activities`（`is_idle = 0`）时间区间的**并集**（Mac 与 iOS 并行使用时不相加，iOS 单独作为设备维度展示）。
* **记录工时**：`task_entries` 时长之和（运行中计时器以当前时间计）。
* **项目归属优先级**：某时段被 `task_entries` 覆盖时，以 TaskEntry 的项目为准；未被覆盖的时段以 `app_activities.project_id` 为准。报表「总时长 = 追踪时长 ∪ 记录工时」，同一秒绝不重复计入。时间线、Overview、导出、CLI、MCP 均调用 `ReportQueryService` 的同一实现，保证数字一致。

---

## 5. 核心子系统详细设计

### 5.1 三层采集管线与状态合并（`ActivityCollector`）

1. **事件优先、轮询兜底的采样调度**：
   * **系统事件**：监听 `NSWorkspace.didActivateApplicationNotification`、`NSWorkspace.activeSpaceDidChangeNotification`、`NSWorkspace.willSleepNotification`、`NSWorkspace.didWakeNotification`，以及锁屏/解锁分布式通知（`com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`）。
   * **AX 事件（`AXObserverHub`）**：对前台 App 注册 `AXObserver`，订阅 `kAXFocusedWindowChangedNotification` 与 `kAXTitleChangedNotification`（切 Tab、换文档通常会改变窗口标题），前台 App 切换时迁移订阅。
   * **1Hz 兜底轮询**：`DispatchSourceTimer`（`leeway: .milliseconds(200)`）只读取一次廉价的 AX 窗口标题，用于发现未发出 AX 通知的 App；**当 App / 窗口 / 标题发生变化时立即触发完整 L2/L3 提取；若前台为受支持浏览器且标题未变，每 5~10 秒执行一次低频 L2 兜底查询**（捕获 SPA `pushState` 路由切换或同标题标签页切换的 URL 变化）。
   * **App Nap 豁免**：LSUIElement 后台进程会被 App Nap 将定时器节流到远低于 1Hz，`leeway` 无法阻止。Helper 启动即持有 `ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Activity tracking")`，休眠/锁屏期间释放、唤醒后重新持有。
   * **防阻塞保护**：所有提取操作在独立的 `TrackingActor` 中按顺序执行；AppleEvent 发送在专用串行线程上进行，不占用主线程（菜单栏 UI）。单帧耗时目标 `< 50ms`，硬上限 `300ms`。
2. **三层上下文提取管线**：
   * **L1：`AXUIElement`（Accessibility API）**
     * 仅当 `AXIsProcessTrusted()` 为 `true` 时执行。
     * 通过 `NSWorkspace.shared.frontmostApplication` 获取 `pid` 与 `bundleIdentifier`（为空时用可执行文件路径构造 `app_key`）。
     * 构造 `appElement = AXUIElementCreateApplication(pid)`，**强制调用 `AXUIElementSetMessagingTimeout(appElement, 0.3)`**（300ms 超时熔断），防止卡死的 Electron/IDE 拖垮采集器。
     * 读取 `kAXFocusedWindowAttribute` → `kAXTitleAttribute` 与 `kAXDocumentAttribute`（处理 `file://` URL 转为标准 POSIX 路径）。
     * **Electron / 自绘 App 限制**：VS Code、Cursor、Slack 等 Electron 应用不暴露 `kAXDocumentAttribute`，只能依赖窗口标题。内置标题解析器（如 VS Code 默认格式 `● file — folder — Visual Studio Code`）提取文件名与工作区名写入 `path`（标记为「推断路径」）；无法解析时只记录标题。
   * **L2：浏览器深度提取（Zero-Extension）**
     * 维护内置浏览器适配器表（`com.apple.Safari`、`com.google.Chrome`、`company.thebrowser.Browser` (Arc)、`com.brave.Browser`、`com.microsoft.edgemac`、`com.vivaldi.Vivaldi`、`org.mozilla.firefox`）。
     * **Safari & Chromium 系**：不使用 `NSAppleScript`（非线程安全，且无法取消进行中的调用）。改为预先构造 `NSAppleEventDescriptor`（`core/getd` 读取 front window 的 active tab `URL` 与 `name`），通过 `AESendMessage` / `sendEvent(options:timeout:)` 发送并设置 **300ms 硬超时**——Apple Event Manager 等待回复超时后直接返回 `errAETimeout`，调用线程不会被无限挂起。发送前满足三个前置条件：① 目标就是当前前台进程（向未运行的 App 发 AppleEvent 会**启动**它）；② `AEDeterminePermissionToAutomateTarget(..., askUserIfNeeded: false)` 返回已授权（未授权则跳过 L2，在 Settings 标黄，**绝不在采集时弹出授权框**）；③ 窗口或标题自上次 L2 以来发生变化，**或距上次同浏览器 L2 查询已超过 5~10 秒（低频覆盖 SPA 路由与同标题切换）**。Chromium 多开 Profile 时读取窗口或脚本暴露的 Profile 名称。
     * **Firefox**：通过 `AXUIElement` 递归有限深度（如 maxDepth = 6）定位地址栏文本字段（`AXTextField`）提取 URL，并结合窗口标题。**性能风险**：外部 AX 客户端查询会激活 Firefox 内部的无障碍引擎，已知会拖慢浏览器；M0 需实测，默认仅在标题变化时查询，必要时降级为仅记录标题并在 Settings 提供开关。
     * **隐私/无痕模式脱敏（`PrivateWindowDetector`，Fail-Closed）**：各浏览器可用信号不同，按适配器分别实现：
       | 浏览器 | 判定信号 |
       | --- | --- |
       | Chrome / Brave / Edge / Vivaldi | AppleScript 窗口属性 `mode` = `"incognito"` |
       | Arc | AppleScript 窗口 `incognito` 属性（M0 验证） |
       | Firefox | 窗口标题后缀 `Private Browsing`（本地化文案表） |
       | Safari | **无可脚本化的隐私标记、标题也无后缀**：采用交叉校验——AX 窗口标题必须与 AppleEvent 返回的 active tab 标题一致，且该窗口出现在 Safari 脚本可见的 `windows` 列表中；任一不满足即视为隐私窗口 |
       **Fail-Closed 原则**：凡无法**确认**为普通窗口（信号缺失、超时、AX 与 AppleEvent 结果不一致），一律在内存中丢弃真实 URL 与网页标题，记录为 `title = "Private"`, `path = nil`。宁可漏记，不可泄露。
     * **密码管理器保护**：内置默认敏感应用表（1Password、Bitwarden、KeePassXC、Apple Passwords、Keychain Access），默认隐藏窗口标题。
   * **L3：`CGWindow` Fallback**
     * 当 L1 未能读取有效窗口标题（常见于 Adobe Premiere Pro、After Effects、部分游戏或自定义渲染引擎）且用户已授权 Screen Recording（`CGPreflightScreenCaptureAccess()`）时，调用 `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)`，匹配 `kCGWindowOwnerPID == pid` 且层级最靠前的普通窗口读取 `kCGWindowName`。
3. **内存合并器（`SessionBuffer`）**：
   * 维护当前活跃样本 `currentSample(deviceId, appKey, title, path, browserProfile, startAt, lastSeenAt, tzOffset)`。
   * 若新采集快照与 `currentSample` 上下文完全一致且间隔 `< 5s`，仅更新内存中的 `lastSeenAt`。
   * 每 30 秒将当前样本以 upsert 方式落盘（同一行只更新 `end_at`，崩溃最多丢失 30 秒）；上下文变化、间隔断档、系统即将锁屏/休眠时关闭当前行。
   * **统一切片器（`SessionSlicer`）**：所有来源（本机采集、`ios_screentime`、`call_detector`、`idle_resolved`）写入 `app_activities` 前都必须经过它。切分点是精确的 `start + maxRowSeconds (900)`，**而不是**下一次 30s Flush 的时刻——若第 890 秒 Flush 后下一次 Flush 发生在第 920 秒，切片器写出 `[start, start+900]` 与 `[start+900, start+920]` 两行，否则该行会违反 `CHECK (end_at - start_at <= 900)`，导致整批 Flush 事务回滚、丢失数据。
   * 时长计算使用单调时钟（`ContinuousClock`），落盘时间戳使用墙钟；检测到墙钟跳变（手动改时间、NTP 大幅校正）时关闭当前行。

### 5.2 空闲检测与会议通话状态机（`IdleMonitor` & `CallDetector`）

#### 空闲检测（`IdleMonitor`）
* 通过 `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)`（即 `kCGAnyInputEventType`，表示「任意输入事件」；`.null` 是值为 0 的具体事件类型，不是通配）获取距最后一次键鼠/触控板事件的秒数（阈值默认 5 分钟，可在 Settings 自定义 1~30 分钟）。
* **抑制规则**：
  1. 若存在 `task_entries.is_running == 1`（手动计时器正在运行），**完全不触发空闲切分与返工弹窗**。
  2. 若 `CallDetector` 判定当前处于活跃语音/视频通话中，**抑制空闲判定**。
  3. **观看视频 / 演示**：无键鼠输入但前台进程持有阻止显示器休眠的电源断言（`IOPMCopyAssertionsByProcess` 中的 `PreventUserIdleDisplaySleep`，视频播放器、浏览器全屏视频、Keynote 放映均会持有）时，抑制空闲判定。
* **状态恢复流**：进入空闲时暂停写入有效活动（或切出空闲切片）；当用户返回产生输入时，若当前无活跃计时器与通话，由 `TokieHelper` 弹出轻量置顶 `NSPanel`（须配置 `.nonactivatingPanel` 与 `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`，防止将全屏 Space 中的用户强行拉回桌面；并覆写 `canBecomeKey` 返回 `true`——无边框的 `.nonactivatingPanel` 默认无法成为 key window，标题输入框将无法接收键盘输入），展示 `start_at ~ end_at`（总时长 X 分钟），提供两个操作：
  * 「记录为任务」：填入任务标题、选择项目，写入 `task_entries (source = 'idle_prompt')`（并可选同步更新对应空闲段 `is_idle`）；
  * 「忽略 / 丢弃」：标记或删除空闲切片，不计入有效工时。

#### 会议与通话检测（`CallDetector`）
* **多信号融合判定**（主信号为「哪个进程在用麦克风」，其余为辅助与命名，同时严格治理语音输入法/AI 语音对话误报）：
  * **CoreAudio 进程级麦克风占用（主信号，macOS 14.2+，M0 验证）**：通过 `kAudioHardwarePropertyProcessObjectList` 枚举音频进程对象，读取每个进程的 `kAudioProcessPropertyIsRunningInput` 与 `kAudioProcessPropertyPID` / `kAudioProcessPropertyBundleID`，直接得知**哪个进程**正在采集麦克风。更低版本降级为设备级 `kAudioDevicePropertyDeviceIsRunningSomewhere`。**仅读取系统布尔占用标志，绝不请求或打开任何音频采样流**（因此不需要麦克风 TCC 授权）。
  * **麦克风进程 → 所属 App 归属（`MicOwnerResolver`，白名单匹配的前提）**：CoreAudio 报告的进程往往不是用户看到的 App，必须先归属再匹配白名单：
    | 实际占用麦克风的进程 | 归属方式 |
    | --- | --- |
    | Chromium 系音频辅助进程（如 `com.google.Chrome.helper`、Edge / Brave / Arc 对应 Helper） | 沿父进程链（`proc_pidinfo` 取 `ppid`）向上找到持有主 Bundle 的进程，或按 Bundle ID 前缀映射到主浏览器 |
    | `com.apple.WebKit.GPU`（Safari 及所有基于 WKWebView 的 App 共享的系统 XPC 服务，不属于任何单一 App） | 无法从进程链得出；在当前运行的 WebKit 客户端中，依次检查 Safari 及白名单中的 WebView 类会议 App（M0 确认新版 Teams 是否属于此类）是否存在会议窗口 / 会议 URL，命中者即为归属 |
    | Chrome 安装的 PWA（如 Google Meet 应用，经 `app_mode_loader` 启动） | 视为 Chrome，并在全标签页枚举中额外检查 App 窗口（M0 验证 AppleScript 是否可见 PWA 窗口） |
    | 其他进程 | 直接使用 `kAudioProcessPropertyBundleID`；无 Bundle ID 时沿父进程链归属 |
    归属失败时不进入 `inCall`（宁可漏提醒，不误报）。
  * **桌面会议客户端（白名单机制）**：仅当归属后的 App 属于**已知会议 App 白名单**（Zoom `us.zoom.xos`、Microsoft Teams、FaceTime、Slack、Webex 等，可由用户增删）时直接进入 `inCall`（自动排除 OBS、Voice Memos、Wispr Flow / Superwhisper 等非会议录音与语音输入软件）；窗口标题（如 `Zoom Meeting`）仅用于命名与日志。
  * **浏览器网页会议**：L2 只读取前台窗口的活动标签页，看不到后台标签页。因此当麦克风经 `MicOwnerResolver` 归属为浏览器时，才一次性（并在通话期间每 60s 一次）通过 AppleEvent 枚举该浏览器全部标签页 URL（`URL of every tab of every window`，隐私窗口除外），匹配会议域名（`meet.google.com/`、`app.whereby.com/`、`teams.microsoft.com/`、`zoom.us/wc/`）以确定会议平台名称；若未匹配已知会议域名（如 ChatGPT Voice、网页录音测试），默认**不触发**通话提示（Settings 提供可选「仅在同时存在音频输出 `kAudioProcessPropertyIsRunningOutput` 时识别未知网页通话」开关及域名排除表）。
* **防误触与会后通知闭环**：
  * 通话结束时检查持续时长：`< 60s` 自动忽略；`>= 60s` 通过 `UNUserNotificationCenter` 推送通知（Helper 需在 Onboarding 获得通知授权）：*「检测到 [App] 通话结束（时长 X 分钟），点击记录工时」*。
  * 点击通知后唤醒小型录入 `NSPanel`（同样使用 `.nonactivatingPanel` + `.fullScreenAuxiliary`），预填精确的通话起止时间，并调用 Helper 内的 `CalendarService` 查询时间重叠的日程事件，自动填入建议标题与项目。

### 5.3 日历与 iOS / iPadOS Screen Time 集成

1. **日历服务（`CalendarService`）**
   * 运行在 `TokieHelper` 内，单点持有日历授权（macOS 14+ 读取事件需 `requestFullAccessToEvents`，Info.plist 声明 `NSCalendarsFullAccessUsageDescription`）。
   * 支持用户在 Settings 中勾选需要叠加到时间线的日历账户（自动兼容 macOS `Calendar.app` 挂载的 iCloud、Google、Exchange、Outlook 日历）。
   * `CallDetector` 在进程内直接调用；`Tokie.app` 时间线日历轨通过 UDS `calendar_events(from, to)` 指令向 Helper 拉取当前窗口的 `EKEvent` 摘要（仅作只读展示与会议匹配建议，不写入 `app_activities`，避免时长翻倍）。
2. **iOS / iPadOS Screen Time 导入（`ScreenTimeImporter`，M7）**
   * **⚠️ 高风险前置验证（M0）**：`knowledgeC.db` 是 Apple 私有、无文档的数据库，近几个 macOS 版本已将大量使用数据迁移到 Biome（`~/Library/Biome/streams/...`，SEGB 二进制格式），**当前 macOS 上跨设备同步的 iOS 使用数据是否仍写入 `knowledgeC.db` 的 `/app/usage` 流尚未确认**。M0 必须在目标系统版本上用真实 iPhone 数据验证数据实际位置与格式，并据此在 `KnowledgeCSource` 与 `BiomeSource` 两个适配器中二选一（或都实现）。若两者都不可行，该功能从计划中移除，不阻塞其余里程碑。
   * **权限与前置检查**：Settings 页面验证 Full Disk Access（尝试只读打开数据源）。「屏幕使用时间跨设备共享」开关**无法以编程方式可靠检测**，因此改为结果导向提示：已授予 FDA 但连续 3 天未读到任何 iOS 设备记录时，提示用户检查 iPhone 与 Mac 的「跨设备共享」设置。
   * **增量水位线读取**（以下以 `knowledgeC.db` 适配器为例）：每 15 分钟在后台执行一次只读导入：
     * WAL 模式数据库即使只读打开也需要写 `-shm` 文件，对系统目录可能失败。因此每轮先将 `knowledgeC.db`、`-wal`、`-shm` 三个文件一并拷贝到 `~/Library/Caches/Tokie/` 临时目录再打开（或以 URI `file:...?immutable=1` 打开，代价是看不到 WAL 中尚未 checkpoint 的数据）；拷贝失败则跳过本轮。查询 `ZOBJECT` 表（关联 `ZSOURCE` / `ZSTRUCTUREDMETADATA` 获取 `ZDEVICEID`、应用 Bundle ID、域名与起止时间戳 `ZSTARTDATE` / `ZENDDATE`，注意 CoreData 纪元时间需加 `978307200` 转为 Unix Timestamp）。
     * 通过 `ZSOURCE.ZDEVICEID` 排除本机 Mac 记录（本机记录通常 `ZDEVICEID IS NULL`；防止与 `TokieHelper` 采集重复），仅导入 `iOS` / `iPadOS` 设备的 `/app/usage` 与 `/app/webUsage`。
     * 将上次导入的最大 `ZOBJECT.Z_PK` 或 `ZCREATIONDATE` 存至 `app_metadata` 表作为增量水位线，写入 `app_activities (source = 'ios_screentime')` 并经过 `RuleEngine` 自动分类。
   * **Schema 漂移容错**：查询前先执行 `PRAGMA table_info(ZOBJECT)` 验证预期字段存在，若未来 macOS 大版本变更结构，记录 `OSLog` 告警并在 Settings 显示清晰提示，绝不崩溃主采集器。

### 5.4 层级规则引擎（`RuleEngine`）

* **规则谓词 JSON 结构**：
  ```json
  {
    "conditions": [
      { "field": "appBundleId", "op": "equals", "value": "com.microsoft.VSCode" },
      { "field": "path", "op": "contains", "value": "/Projects/tokie" },
      { "field": "weekday", "op": "in", "value": [1, 2, 3, 4, 5] }
    ]
  }
  ```
  * 支持字段：`appBundleId`（对无 bundle_id 的进程匹配 `app_key`）、`appName`、`title`、`path`、`domain`、`browserProfile`、`weekday`、`timeOfDay`。
  * 支持操作符：`equals`、`notEquals`、`contains`、`notContains`、`startsWith`、`endsWith`、`regex`、`in`。
  * 字段分两类：**上下文字段**（`appBundleId` ~ `browserProfile`，只取决于字典 ID 元组）与**时间字段**（`weekday`、`timeOfDay`，取决于每行时间戳，按该行 `tz_offset_seconds` 换算为采集时当地时间）。
* **评估顺序**：
  1. 先评估 `is_exclusion = 1` 的全局排除规则（命中 `drop` 则直接丢弃；命中 `redact_title` 则擦除标题与路径）。新增排除规则的历史追溯语义见 §4.4。
  2. 再按 `(priority ASC, id ASC)` 依次评估正常分类规则，采用 **First Match Wins（首个命中即停止）** 策略，将活动关联到对应 `project_id`（支持子项目继承或精确覆盖）。
* **历史批量重算（`BatchReclassifier`）**：
  * **任何**规则的新增、修改、删除、启停或优先级调整，都可能改变其后所有规则的命中结果（First Match Wins），因此重算对象是**完整规则列表**，而不是「被修改规则命中的行」。
  * **按上下文元组求值（注意 `NULL` 比较）**：`SELECT DISTINCT application_id, title_id, path_id, browser_profile FROM app_activities WHERE is_project_locked = 0`——元组数量通常比行数少 1~2 个数量级。在内存中对每个元组按完整规则列表求出结果 `project_id`，写入临时表 `tmp_tuple_project`。由于 `title_id`、`path_id`、`browser_profile` 均可为 `NULL`，`UPDATE ... FROM tmp_tuple_project` **必须使用 SQLite 空值安全操作符 `IS` 连接**（`a.title_id IS t.title_id AND a.path_id IS t.path_id AND a.browser_profile IS t.browser_profile`），绝不能使用 `=`（`NULL = NULL` 为 `UNKNOWN` 会静默跳过大部分记录）。
  * **含时间字段的规则**：若规则列表中存在任何时间字段条件，则对「可能命中含时间条件规则」的元组（上下文条件已满足的部分）回退为逐行求值；其余元组仍按元组批量回写。
  * 分批提交（每批 `< 200ms`，见 §4.1），十万行总耗时目标 `< 500ms`；重算期间 Helper 新写入的行由实时规则引擎正常分类，不受影响。

### 5.5 时间线聚类（`BlockClusterer`）与生产力评分

1. **Gap-tolerant Sessionization（建议时间块聚类算法）**
   * 输入：某日按 `start_at ASC` 排序的 `app_activities`（已排除与现有 `task_entries` 重叠的时段）。
   * 核心参数（均可在高级设置微调）：
     * `minNoiseSeconds = 5`：单条 `< 5s` 的极短切屏不单独成块。
     * `maxGapSeconds = 120`：同项目活动之间允许的最大空白/锁屏间隙。
     * `maxInterruptSeconds = 60`：同项目工作流中间插播的未分类/其他项目短暂打断（如回一条 Slack）若不超过 60s，仍吞并进同一连续工作块，避免把 1 小时的写代码切成 10 段。
     * `minBlockSeconds = 300`：聚类后总时长 `>= 5 分钟` 且主项目占比 `>= 60%` 才生成虚线建议块（`SuggestedBlock`）。
   * 输出：`SuggestedBlock(startAt, endAt, dominantProjectId, activityBreakdownSummary, confidence)`，用于在时间线显示虚线框，支持单击一键固化为 `task_entries (source = 'suggested_block')`。
2. **生产力评分（`ProductivityCalculator`）**
   * 对齐 Timing 的加权思路：各项目权重 `productivity_score`（0.0 ~ 1.0）按时长加权平均，时长与项目归属按 §4.5 口径计算：
     $$\text{Productivity Score} = \frac{\sum_{i} \left(\text{Duration}_i \times \text{ProjectRating}_i\right)}{\sum_{i} \text{Duration}_i}$$
   * **未分类时长默认不计入分子与分母**（只衡量已分类时间），Settings 可改为「按 0.5 中性计入」；Overview 中同时展示未分类时长占比，避免评分在大量未分类时显得失真。

### 5.6 BYOK AI 时间线摘要引擎（`AISummaryService`）

* **模型接入设计**：采用统一的 `AIProviderProtocol`，支持用户自带 Key（存储于 macOS Keychain）：
  * **OpenAI**（`gpt-4o-mini` / `gpt-4.1-mini` 等）
  * **Anthropic**（`claude-haiku` / `claude-sonnet`）
  * **OpenAI-Compatible 本地端点**（如 `http://127.0.0.1:11434/v1` 运行 Ollama / LM Studio，实现 100% 离线 AI 摘要）
* **上下文压缩与隐私脱敏（`PromptRedactor`）**：
  * 输入数据先经过与落盘相同的 Exclusion 规则与敏感应用脱敏（被排除/脱敏的活动不会进入 Prompt），`"Private"` 记录只以「隐私浏览 X 分钟」的形式出现。
  * 生成摘要前，自动剥离 URL 中的 Query 参数与 Fragment（防止泄露 `token=`、`code=`、`session=` 等敏感参数）与本地用户名根目录前缀。窗口标题（邮件主题、文档名）同样敏感：Settings 提供「仅发送应用与域名，不发送标题」的严格模式，并在 BYOK 设置页提供脱敏预览。
  * 将时间块内上百条零碎记录按 `(App, 域名/文件名)` 聚合为 Top 15 时长条目，连同重叠的日历标题与现有项目树一并喂给模型。
  * 要求模型返回严格 JSON：`{ "title": "...", "notes": "...", "suggested_project_id": 12 }`。
* **UI 交互**：时间线建议块右上角显示 `✨` 图标；点击可预览 AI 生成的标题与备注，直接确认即创建 `TaskEntry(ai_generated = 1)`；按住 `⌥ Alt` 点击仅将 AI 摘要追加填入现有备注框。

### 5.7 自动化、CLI 与 Local MCP Server

1. **AppleScript (`TokieHelper.sdef`) & URL Scheme**
   * 兼容 Timing 的脚本心智，`TokieHelper.app` 暴露标准 Scripting Definition：
     * `start timer [with title "..."] [for project "..."]`
     * `stop current timer`
     * `pause tracking` / `resume tracking`
     * `add time entry ...`
     * `get time summary [from date] [to date]`
   * URL Scheme：支持 `tokie://start-timer?title=...&project=...`、`tokie://stop-timer`、`tokie://pause`、`tokie://resume`、`tokie://open?date=YYYY-MM-DD`。任何网页都能触发 URL Scheme，因此它**只提供控制与导航动作，绝不返回或导出数据**；`start-timer` 在 Helper 菜单栏给出可撤销提示。
2. **控制通道安全（UDS）**
   * Socket 位于 `~/Library/Application Support/Tokie/helper.sock`，创建后立即 `chmod 0600`；每个连接通过 `getpeereid` 校验对端 UID 与 Helper 一致，否则立即断开。
   * 控制协议为带版本号的 JSON 行协议，Helper 拒绝高于自身版本的请求（配合 §4.1 版本门禁）。
3. **命令行与 Local MCP Server（`tokie` CLI）**
   * 命令行入口：`tokie status`、`tokie start`、`tokie stop`、`tokie summary --today`、`tokie export --format csv`、`tokie mcp`、`tokie install-cli`（软链到 `~/.local/bin/tokie`）。
   * **Local MCP Server**：执行 `tokie mcp` 通过标准 `stdio` 协议向 Claude Desktop、Claude Code、OpenAI Codex、Cursor 暴露本地数据，零云端中转（M6）。
   * **可选 HTTP 模式（M7）**：`tokie mcp --http 127.0.0.1:24680` 启动 Streamable HTTP。本地端口对**所有本机进程**以及经 DNS Rebinding 的**网页**可达，因此必须：
     * 只绑定 `127.0.0.1`；
     * 要求 `Authorization: Bearer <token>`，Token 首次启动时随机生成并存入 Keychain，Settings 中可查看/轮换；
     * 校验 `Host` 必须为 `127.0.0.1:<port>` / `localhost:<port>`，带 `Origin` 头的请求一律拒绝（浏览器发起的请求）；
     * 写入类与控制类 Tool 可在 Settings 中单独关闭（默认 HTTP 模式下只读）。
   * **MCP 输出脱敏**：所有 Tool 返回的数据都经过 Exclusion 规则与隐私脱敏，与时间线展示一致；`get_timeline` 默认不返回完整 URL 的 Query 部分。
   * **MCP Tools 清单（12 个核心工具）**：

| MCP Tool 名称 | 读写属性 | 功能说明 |
| --- | --- | --- |
| `get_current_status` | 只读 | 返回当前追踪状态（运行/暂停）、前台活动及正在运行的手动 Timer |
| `get_activity_hierarchy` | 只读 | 按时间范围返回「项目 → 应用 → 标题/路径」的聚合工时层级树 |
| `get_timeline` | 只读 | 查询指定日期的原始 `app_activities`、建议块与 `task_entries` |
| `get_report` | 只读 | 生成指定周期与项目过滤后的生产力评分与计费统计报表 |
| `list_projects` | 只读 | 返回完整项目树（ID、父级、颜色、生产力权重、是否可计费） |
| `create_project` / `update_project` | 写入 | 创建或更新项目属性 |
| `create_time_entry` | 写入 | 创建正式 `TaskEntry`（自动通过 UDS 通知界面刷新） |
| `update_time_entry` / `delete_time_entry` | 写入 | 修改或删除已有 `TaskEntry` |
| `start_timer` / `stop_timer` | 控制 | 通过 UDS 控制 `TokieHelper` 实时启动或结束当前计时器 |

---

## 6. UI / UX 信息架构与核心界面设计

### 6.1 主窗口信息架构（`NavigationSplitView`）

1. **Review（时间线审查 — 核心工作区）**
   * **顶部工具栏**：日期切换（日 / 3日 / 周）、时间刻度缩放（5m / 15m / 30m / 1h）、一键「自动生成建议块 / AI 填充」。
   * **多轨垂直时间线（AppKit 高性能 `NSView` 自绘）**：
     * 轨道 1：**日历日程（Calendar）**——半透明色块展示今日会议（事件经 UDS 由 Helper 提供）；
     * 轨道 2：**设备与应用活动（Mac；M7 起叠加 iOS Screen Time 子轨）**——按项目色彩渲染，悬停 Tooltip 展示精确应用、窗口标题与 URL；
     * 轨道 3：**建议时间块（Suggested Blocks）**——虚线框 + `✨` AI 摘要角标，点击即转正；
     * 轨道 4：**正式时间块（Time Entries）**——实心卡片，支持上下边缘拖拽微调起止时间、拖放至右侧项目树直接归类。
   * **右侧上下文检查器（Inspector）**：显示选中时段内 Top 应用/域名明细、一键快速创建 Rule 按钮。
2. **Overview（概览仪表盘）**
   * 核心 KPI 卡片：总追踪时长、正式记录工时、**生产力评分环形图**（附未分类占比）、可计费金额估算（全部按 §4.5 口径计算）。
   * 分布图：Top 应用、Top 域名、项目时间占比条形图与每日趋势柱状图。
3. **Projects & Rules（项目与规则引擎）**
   * 左侧拖拽排序树状项目编辑器（颜色、生产力评分滑块、费率、归档开关）。
   * 右侧可视化 Rule Builder，下方实时显示「**当前规则将在最近 7 天命中 N 条活动（共 X 小时）**」的即时预览，规则配置零盲猜。
4. **Reports & Export（报表与导出）**
   * 多维度组合筛选（时间段、项目、计费状态、设备来源）。
   * 导出支持：CSV、JSON、Markdown（日报/周报友好）于 M5；PDF（带 Logo/汇总表）、XLSX 于 M7。
5. **Settings & Permissions（设置与权限体检中心）**
   * **TCC 权限健康看板**：通过 UDS `permission_status` 向 `TokieHelper` 查询（权限归属见 §2.4，GUI 自查结果无效）`Accessibility`、`Automation（按浏览器逐项检测）`、`Screen Recording`、`Calendar`、`Notifications`、`Full Disk Access` 六项权限的当前状态（绿灯/黄灯/红灯），提供一键打开对应 macOS 系统设置深链的按钮；Automation 未授权时提供「立即授权」按钮主动触发该浏览器的授权弹窗。Helper 不可达时整块显示「Helper 未运行」并提供重启按钮。
   * 采集设置（空闲阈值、通话检测开关、隐私排除列表、原始数据保留期、Firefox 地址栏读取开关、iOS Screen Time 导入开关）。
   * 命令行与 MCP（安装 `tokie` CLI、HTTP MCP 开关与 Token 管理、写入类 Tool 开关）。
   * AI BYOK 配置（Provider 选择、Keychain 密钥管理、测试连接、脱敏预览、「不发送标题」严格模式）。

### 6.2 菜单栏常驻 Popover（`TokieHelper`）

* 菜单栏图标展示状态（追踪中实心 / 暂停空心 / 手动计时中显示实时跳动 `00:42:15`）。
* 点击展开紧凑 Popover：
  * 当前正被追踪的应用与归属项目；
  * 一键启停手动 Timer（输入框 + 最近使用项目快捷标签）；
  * 「暂停自动追踪（15 分钟 / 1 小时 / 直到恢复）」；
  * 今日总时长与当前生产力评分简报 + 「打开 Tokie 主窗口」入口。

---

## 7. 分阶段开发里程碑与验收标准（M0 ~ M7 + 可选 M8）

**排期原则**：先打通核心闭环「采集 → 规则 → 时间线 → 计时器 → CSV/Markdown 导出 → stdio MCP」并发布（M0~M6），高风险或非核心的能力（iOS Screen Time、PDF/XLSX、HTTP MCP）后置到 M7，不阻塞首个可用版本。合计约 13 周（单人开发建议再预留 20% 缓冲）。

```mermaid
flowchart LR
    M0["M0: 技术验证 Spike (1周)"] --> M1["M1: 采集内核与存储 (2周)"]
    M1 --> M2["M2: 规则引擎与手动计时 (1.5周)"]
    M2 --> M3["M3: 空闲/通话检测与日历 (2周)"]
    M3 --> M4["M4: 时间线画布与建议块 (2周)"]
    M4 --> M5["M5: Overview、基础导出与 BYOK AI (1.5周)"]
    M5 --> M6["M6: AppleScript / CLI / stdio MCP 与发布 (1.5周)"]
    M6 --> M7["M7: 扩展能力 Screen Time / PDF·XLSX / HTTP MCP (1.5周)"]
    M7 -.-> M8["M8 (可选): 多机增量同步"]
```

### M0：技术验证 Spike（约 1 周）
在目标 macOS 版本上用一次性原型验证最高风险的未知项，每项产出「可行 / 降级方案 / 放弃」结论并回写本文档：
1. **Safari 隐私窗口识别**：AX 标题 × AppleEvent 交叉校验的 Fail-Closed 方案在 Safari 普通窗口上的误判率（误判为 Private 的比例需 `< 1%`）。需包含「快速连续切页/页面加载中」压测，评估在状态切换时做一次 ~200ms 延迟重检以避免加载瞬态不同步导致的误判。Arc 的 incognito 脚本属性是否可用。
2. **iOS Screen Time 数据位置**：iPhone 开启跨设备共享后，iOS 使用数据实际落在 `knowledgeC.db` 还是 Biome 流、格式能否稳定解析。结论决定 M7 是否保留该功能。
3. **AppleEvent 超时行为**：对人为挂起的 Chrome（`kill -STOP`）发送带 300ms 超时的 `AESendMessage`，确认调用线程按时返回、Helper 无卡顿。
4. **CoreAudio 进程级麦克风归属**：`kAudioHardwarePropertyProcessObjectList` 在 Zoom、FaceTime、Chrome（Meet 标签页与 Meet PWA）、Safari（Meet）、新版 Teams、Slack Huddle 下实际报告的占用进程是什么（预期 Chrome 为 Helper 子进程、Safari 为 `com.apple.WebKit.GPU`），并验证 `MicOwnerResolver` 的父进程链 / WebKit 客户端归属策略能否正确还原到用户可见的 App。
5. **Firefox AX 查询的性能影响**：开启地址栏读取前后 Firefox 的 CPU 与页面响应对比。
6. **App Nap 豁免**：持有 `beginActivity` 后 Helper 1Hz 定时器在长时间后台下的实际频率。
   **CPU 预算**：前台停留在 Chrome / Safari 单个 SPA 页面（标题不变）30 分钟，测量 5 秒与 10 秒两种低频 L2 间隔（含 Safari 交叉校验与目标浏览器侧开销）下 Helper 的平均 CPU，据此确定默认间隔，确保满足 §8.1 平均 `< 1%`。
7. **`SMAppService.agent` 与通知/品牌表现**：实测以 LaunchAgent 启动内嵌 `TokieHelper.app`（配置 `AssociatedBundleIdentifiers`）时，`UNUserNotificationCenter` 授权弹窗、点击通知回调与系统设置 Login Items 展示是否正常。

### M1：采集内核、双进程骨架与本地数据库（约 2 周）
* **核心任务**：搭建 Monorepo、`TokieCore` 与 `TokieTracking`；完成 `TokieHelper` LaunchAgent（`SMAppService.agent` + KeepAlive + `RunAtLoad`）注册、`flock` 单实例锁、Bundle 版本变化自重启、App Nap 豁免与 UDS（`0600` + `getpeereid`）/ Darwin IPC；实现 `SchemaVersionGate` 与由 Helper 执行的迁移；实现 `AXObserver` 事件 + 1Hz 兜底、L1 `AXUIElement`（带 300ms 超时）、L2 `AESendMessage`（300ms 硬超时，不在采集时弹授权框）、`PrivateWindowDetector`（Fail-Closed）、L3 `CGWindow` 兜底；落地 `SessionBuffer`（30s upsert、900s 切行）与 `tokie.sqlite`（WAL）；Onboarding 中按 §2.4 引导授权。
* **验收标准（DoD）**：
  * 连续后台运行 24 小时无崩溃、无内存泄漏；`kill -9` Helper 后 LaunchAgent 在 10 秒内自动拉起，丢失数据 `≤ 30s`。
  * 主窗关闭后 `TokieHelper` 仍正常写入。
  * 切换 Chrome / Safari / Xcode 1 秒内准确识别标题与 URL/路径；VS Code 1 秒内识别窗口标题并解析出文件名与工作区名（Electron 不提供 `AXDocument`，不要求真实绝对路径）。
  * Chrome / Firefox 无痕窗口与 Safari 隐私窗口 100% 记录为 `"Private"`；无法确认时同样记为 `"Private"`。
  * 被挂起（`kill -STOP`）的浏览器不会让采集循环卡住超过 300ms。
  * 采集过程中从不出现 Automation 授权弹窗。

### M2：项目树、规则引擎与手动计时器（约 1.5 周）
* **核心任务**：实现 `projects` 树状管理与 `RuleEngine`（含 Global Exclusions、First Match Wins、时间字段按行时区求值）；实现按上下文元组求值的 `BatchReclassifier`；实现排除规则的历史追溯与 `DictionaryGC`；建立 `sync_changelog` 触发器；完成 `TaskEntry` 手动计时器（心跳 `end_at` + 单运行唯一索引）与菜单栏 Popover。
* **验收标准（DoD）**：
  * 10 万条 `app_activities` 数据集下修改**任意**规则（含优先级调整、含 `weekday` 条件的规则）触发全量重算，耗时 `< 500ms`，结果与逐行朴素求值完全一致。
  * 新增 `redact_title` 排除规则并选择「应用于历史」后，`titles` / `paths` 表中不再残留被脱敏的原始字符串。
  * 菜单栏启停 Timer 在 `< 100ms` 内同步反映到主界面；跨休眠/重启/崩溃恢复正在运行的 Timer（心跳断档 `> 120s` 时，无论是 Helper 重启还是系统唤醒，都弹出断档调整通知，不静默计入休眠时间），且数据库中任意时刻至多一个 `is_running = 1`。

### M3：空闲检测、通话识别与日历集成（约 2 周）
* **核心任务**：实现 `IdleMonitor`（`kCGAnyInputEventType` + 计时器/通话/电源断言三类抑制）及返工浮动 `NSPanel`；实现 `CallDetector`（CoreAudio 进程级麦克风占用为主信号 + 会议 App 识别 + 浏览器麦克风占用时的全标签页会议 URL 匹配 + `< 60s` 过滤 + 会后通知）；在 Helper 内接入 `EventKit` 日历服务并通过 UDS 向 GUI 提供事件。
* **验收标准（DoD）**：手动计时器运行、视频通话中、全屏播放视频时绝不误弹空闲提示；Zoom / Google Meet（Meet 标签页不在前台也可）通话结束 5 秒内弹出通知，点击可带入重叠日历事件名称保存工时；日历授权只弹出一次。

### M4：垂直时间线画布与建议块聚类（约 2 周）
* **核心任务**：开发 AppKit 多轨垂直时间线（支持缩放、框选、拖拽调整、拖放归类）；落地 `BlockClusterer` 虚线建议块算法；实现 `ReportQueryService`（§4.5 时区分桶与重叠优先级口径）与生产力评分计算。
* **验收标准（DoD）**：单日 2,000+ 条碎片活动时间线滚动保持 60fps；建议块一键转正准确；构造的跨时区 / DST 切换日数据按日分桶正确；TaskEntry 与活动重叠时段不重复计时。

### M5：Overview 仪表盘、基础导出与 BYOK AI 摘要（约 1.5 周）
* **核心任务**：完成 Overview 图表与 Reports 筛选导出（CSV / JSON / Markdown）；实现 `AISummaryService`（OpenAI / Anthropic / 本地 Ollama）与 `PromptRedactor` 脱敏管线（含 Exclusion 过滤、「不发送标题」严格模式）及 `✨` 交互。
* **验收标准（DoD）**：时间线、Overview、导出三处总时长与项目分布严格一致（同一 `ReportQueryService`）；本地 Ollama 与云端 API 均可为指定建议块生成结构化标题与备注；URL Query / Fragment 中的 Token 100% 被剥离；被排除与 `"Private"` 的活动不出现在 Prompt 中。

### M6：AppleScript、CLI、stdio MCP 与公证打包（约 1.5 周）
* **核心任务**：完善 `TokieHelper.sdef` 字典与 `tokie://` URL Scheme（仅控制动作）；实现 `tokie` CLI、`tokie install-cli` 与 `tokie mcp`（stdio，12 个 MCP Tools，输出经脱敏）；配置 Sparkle 2（含更新后 Helper 重启与迁移流程）、Developer ID 签名、`notarytool` 公证与 DMG 构建脚本。
* **验收标准（DoD）**：
  * `osascript -e 'tell application "TokieHelper" ...'` 全部指令通过。
  * 在 Claude Code / Cursor 中配置 `tokie mcp` 可直接问答今日工作总结并创建/启停工时。
  * 公证后的 DMG 在全新 macOS 机器无 Gatekeeper 拦截顺利安装并完成 Onboarding。
  * 从上一版本经 Sparkle 升级（含一次 Schema 迁移）后，无论走「立即更新并重启」还是「退出时安装且不重新打开 GUI」路径，Helper 都在 30 秒内自动以新版本重启并完成迁移，升级前后无数据丢失、运行中的计时器无缝续跑；人为保留旧 Helper 时其进入只读模式，不写入新 Schema；任意时刻系统中只有一个 Helper 进程。
  * 其他 UID 的进程无法连接控制 Socket。

### M7：扩展能力——iOS Screen Time、PDF / XLSX、HTTP MCP（约 1.5 周）
* **核心任务**：按 M0 结论实现 `ScreenTimeImporter`（`KnowledgeCSource` 或 `BiomeSource`，拷贝后只读、水位线增量、Schema 漂移降级）；实现 PDF / XLSX 导出；实现带 Bearer Token、Host/Origin 校验的 `tokie mcp --http`。
* **验收标准（DoD）**：开启 FDA 与跨设备共享后，时间线出现 iPhone/iPad 应用使用子轨且不与 Mac 采集重复计数；PDF / XLSX 与 CSV 数字一致；无 Token、错误 Host 或带 `Origin` 头的 HTTP 请求全部被拒绝。若 M0 判定 Screen Time 不可行，本里程碑仅包含后两项（约 1 周）。

### M8（可选扩展）：多机 Local-First 增量同步
* 基于 V1 起即存在的实体 `uuid`、`devices.uuid` 与由触发器持续写入的 `sync_changelog` 增量流水表，可零破坏性接入 Apple CloudKit Private Database（免费且隐私）或自建轻量同步端，实现多台 Mac 之间项目、规则与 Time Entries 同步。

---

## 8. 性能红线、测试策略与打包发布

### 8.1 性能与资源红线（KPI）

| 指标项 | 目标红线 | 保障措施 |
| --- | --- | --- |
| `TokieHelper` 常驻 CPU 占用 | 平均 `< 1%`（峰值 `< 3%`） | `AXObserver` 事件优先；1Hz 兜底只读一次 AX 标题；App / 窗口 / 标题变化时立即执行 L2 / L3，前台为浏览器且标题不变时仅每 5~10 秒执行一次低频 L2（含 Safari 交叉校验），预算由 M0 实测确认 |
| `TokieHelper` 内存占用 | 常驻 `< 40 MB` | 不链接 SwiftUI 图表与 Sparkle、严格限制 LRU 字典缓存容量 |
| 单帧上下文采样延迟 | `< 50 ms`（硬熔断 `300 ms`） | `AXUIElementSetMessagingTimeout` + `AESendMessage` 自带回复超时（而非事后取消 `DispatchWorkItem`） |
| 本地数据库查询响应 | 10 万行范围查询 `< 20 ms` | 字典表规范化 + 单行 `≤ 900s` 使 `start_at` 索引范围有界 + WAL 模式 |
| 规则修改全量重算耗时 | 10 万行 `< 500 ms` | 按 `DISTINCT` 上下文元组求值后按元组回写；仅含时间字段的规则回退逐行；分批提交 |

### 8.2 分层测试策略

1. **核心单元测试（`TokieCoreTests`）**：
   * `RuleEngineTests`：覆盖正则、AND/OR 嵌套、First Match Wins 顺序、Global Exclusions 优先级、手动锁定保护（`is_project_locked = 1`）、`weekday` / `timeOfDay` 按行时区求值。
   * `BatchReclassifierTests`：随机生成规则列表与活动集（**重点包含 `title_id`、`path_id`、`browser_profile` 为 `NULL` 的记录**），断言「元组批量回写」结果与「逐行朴素求值」逐行一致（属性测试）；覆盖仅调整优先级的场景。
   * `BlockClustererTests`：构造含短噪声与短暂打断的模拟时间序列，验证会话合并边界与 `minBlockSeconds` 阈值。
   * `ReportQueryTests`：TaskEntry 与活动重叠、**跨午夜单行区间裁剪**、跨时区、DST 切换日、运行中计时器的时长口径。
   * `ProductivityTests` & `PromptRedactorTests`：验证加权公式边界（零时长、未分类默认排除 / 中性计入）、敏感 Query / Fragment 参数剥离、被排除与 `"Private"` 活动不进入 Prompt。
2. **数据库与集成测试**：
   * SQLite 迁移回归测试（从 V1 到最新 Schema 的全量升级路径）。
   * **Schema 约束与触发器测试**：非法 `exclusion_action`（如 `'foo'`）、「半排除半分类」规则、第二个 `is_running = 1` 计时器、超过 900 秒的 `app_activities` 行、以及 `end_at < start_at` 的 `task_entries` 插入必须失败；`task_entries` 每 30s 心跳更新**不得**写入 `sync_changelog`；在默认 `recursive_triggers = OFF` 下删除父 `project` 引发级联删除时，子项目与关联 `rules` 的删除流水必须正确写入 `sync_changelog`；通过 `DatabaseManager` 打开的每个连接（含 CLI 只读连接）`PRAGMA foreign_keys` 均为 1。
   * **`SessionSlicerTests`**：构造 Flush 时刻恰好越过 900 秒的样本（如第 920 秒才 Flush），断言切片器在 `start + 900` 处精确切分并开新行，整批写入不会因 `CHECK (end_at - start_at <= 900)` 失败而回滚；覆盖 `ios_screentime` / `idle` / `call` 等所有写入来源。
   * **版本门禁测试**：库版本高于二进制版本时以只读模式打开且任何写入被拒绝。
   * **字典回收测试**：删除 / 脱敏 / 保留期清理后，`titles` / `paths` 中不残留无引用字符串；且触发 `DictionaryGC` 清理旧字典行后，Helper 内存 LRU 缓存已失效并可正常重新写入同标题活动，无外键冲突。
   * **Mock `knowledgeC.db` 测试**：在测试夹具中构造精简版 CoreDuet SQLite 表（含 WAL 文件），验证拷贝后只读打开、跨设备过滤、CoreData 纪元时间戳转换与 Schema 缺失时的优雅降级。
   * **`PrivateWindowDetectorTests`（`TokieTrackingTests`）**：以注入的 AX / AppleEvent 结果覆盖每个浏览器的信号缺失、超时、结果不一致场景，断言全部输出 `"Private"`。
   * **控制通道与 MCP 安全测试**：其他 UID 连接 Socket 被拒；HTTP MCP 缺 Token、错误 `Host`、带 `Origin` 的请求被拒。
3. **系统边界手工测试矩阵**：
   * 逐项拒绝/撤回 Accessibility、Automation、Screen Recording、Calendar、Notifications、Full Disk Access 权限，验证 Helper 降级、GUI 看板正确显示且不崩溃；
   * 模拟合盖睡眠 2 小时再唤醒、目标浏览器假死（`kill -STOP`）、`kill -9` Helper、手动修改系统时间、多显示器与全屏 Space 切换；
   * Sparkle 升级演练：旧版本运行中升级到含迁移的新版本，覆盖「立即重启」与「退出时安装且不重新打开 GUI」两条路径；手动再启动一个 Helper 实例，验证其因拿不到 `flock` 锁而立即退出；
   * 手动计时器运行中合盖休眠 2 小时再唤醒，验证弹出断档调整通知而非静默计入休眠时间。

### 8.3 非 App Store 发布流水线

```text
Xcode Archive (Release, Developer ID Application, Hardened Runtime)
   │
   ├──▶ 校验 Entitlements (无 App Sandbox; TokieHelper 保留 com.apple.security.automation.apple-events)
   ├──▶ 校验 TokieHelper Info.plist 的 UsageDescription
   │      (NSAppleEventsUsageDescription / NSCalendarsFullAccessUsageDescription)
   ├──▶ 嵌套签名顺序: tokie CLI → TokieHelper.app → Tokie.app (均为固定 Developer ID + 稳定 Designated Requirement + Hardened Runtime，确保 Sparkle 更新后 TCC 授权不失效)
   ├──▶ xcrun notarytool submit --wait (Apple 公证) & xcrun stapler staple
   ├──▶ 打包 DMG (Tokie.app 内嵌 Contents/Library/LaunchAgents/com.tokie.helper.plist [含 AssociatedBundleIdentifiers]、TokieHelper.app 与 tokie CLI)
   └──▶ Sparkle generate_appcast 生成 EdDSA 签名与 appcast.xml 发布更新
```

**更新后 Helper 切换**：GUI 不参与。Helper 监听自身 Bundle 的 `Info.plist`，检测到 `CFBundleVersion` 变化且替换完成后 Flush 并以**非零状态**退出，由 `launchd` 按 KeepAlive 从新 Bundle 拉起新 Helper 执行迁移（详见 §4.1）。发布前必须分别演练 Sparkle 的两条安装路径：「旧版本运行中 → 立即更新并重启」与「后台下载 → 退出时安装（install on quit）、不重新打开 GUI」。
