# Tokie 产品与工程实施计划（对齐 Timing.app）

> 本文档为 **Tokie**（macOS 自动时间追踪与生产力工具）的完整设计与研发实施蓝图，功能上全面对齐 [timingapp.com](https://timingapp.com/)（架构基准详见 [timing-app-technical-analysis.md](file:///Users/limboy/Projects/tokie/docs/timing-app-technical-analysis.md)）。由于 Tokie **不上架 Mac App Store**，整体架构完全忽略 App Sandbox 限制，直接采用原生非沙盒系统能力与自由分发路线。

---

## 1. 产品定位与功能对齐矩阵（Timing.app Parity Matrix）

### 1.1 产品定位

**Tokie** 是一款面向 macOS（Apple Silicon 优先，兼容 Intel）的 **Local-First、无感自动采集、隐私优先** 的个人与专业时间追踪应用。它在核心功能上与 Timing.app 保持 1:1 对齐，同时充分放大「不上架 Mac App Store」与「本地开发者友好」的红利，在 **BYOK（自带模型 Key / 本地 Ollama）AI 摘要**、**独立 CLI** 以及 **Local MCP Server** 上提供比 Timing 更彻底的本地控制权。

### 1.2 Timing.app 功能对齐矩阵

| 功能域 | Timing.app 核心能力 | Tokie 实现方案 | 里程碑 |
| --- | --- | --- | --- |
| **应用与文档采集** | 1Hz 采集前台 App、窗口标题、原生文档路径 | `NSWorkspace` 通知 + 1Hz `DispatchSourceTimer` + `AXUIElement`（带 300ms 超时）+ `CGWindow` 兜底 | M1 |
| **无插件浏览器追踪** | Safari/Chrome/Arc/Brave/Edge/Firefox URL 与标题 | 预编译 AppleScript + 超时熔断（Chromium/Safari）+ AX 地址栏解析（Firefox） | M1 |
| **隐私与敏感脱敏** | 隐身窗口替换为 `"Private"`；排除敏感应用 | 隐身窗口特征识别 + 密码管理器默认脱敏 + 全局 Exclusion 规则 | M1 |
| **双进程常驻架构** | `Timing.app` + `TimingHelper.app` 常驻采集 | `Tokie.app`（GUI）+ `TokieHelper.app`（Login Item + 菜单栏 + 采集器 + AppleScript 端） | M1 |
| **本地规范化存储** | 本地 `SQLite.db` 字典规范化存储 | `~/Library/Application Support/Tokie/tokie.sqlite`（SQLite WAL + `GRDB.swift`） | M1 |
| **多级项目与规则引擎** | 树状项目、First Match Wins、星期/Profile 条件 | `projects` 自引用树 + `rules` JSON 谓词引擎 + 字典 ID 批量重算历史 | M2 |
| **手动计时器** | 菜单栏/主界面一键启停计时器 | `task_entries(is_running=1)` 状态持久化 + 跨进程 Darwin 通知即时同步 UI | M2 |
| **空闲检测与返工确认** | 键鼠空闲检测（不打断手动 Timer）、返工弹窗 | `CGEventSource` 空闲监听 + 浮动 `NSPanel` 归类或丢弃空白段 | M3 |
| **视频通话与会议识别** | Zoom/Teams/Meet/Slack/FaceTime 通话提醒 | 进程窗口 + 会议 URL + CoreAudio 设备占用布尔状态融合；忽略 `< 60s`；会后通知 | M3 |
| **日历集成** | 对接 `Calendar.app` 展示日程并辅助归类 | `EventKit`（`EKEventStore`）拉取已同步的 Apple/Google/Exchange/Outlook 日历 | M3 |
| **iOS Screen Time 导入** | 借助 iCloud + Full Disk Access 读取 `knowledgeC.db` | 每 15 分钟只读水位线导入非本机 `/app/usage` 与 `/app/webUsage` | M4 |
| **垂直时间线与建议块** | 多轨时间线、缩放、拖拽归类、虚线建议时间块 | AppKit/SwiftUI 混合时间线画布 + `BlockClusterer` 会话聚类算法 | M4 |
| **生产力评分与报表导出** | 项目权重加权评分、PDF/XLSX/CSV 导出 | 加权评分聚合器 + Overview 仪表盘 + CSV/JSON/Markdown/PDF/XLSX 导出 | M4 |
| **AI 时间线摘要** | 时间线建议块一键生成任务标题与备注（✨） | BYOK 抽象（OpenAI / Anthropic / 本地 Ollama），带脱敏压缩与 `⌥ Alt` 填充备注 | M5 |
| **本地自动化与生态** | AppleScript (`TimingHelper`)、URL Scheme、`MCP` | `TokieHelper.sdef`、[`tokie://`](tokie://) 协议、`tokie` CLI + Local MCP (`stdio`/localhost) | M6 |
| **可选多机云同步** | Timing Sync 多 Mac 同步与团队隔离 | 预留 `sync_changelog` 与设备 ID，作为 M7 可选扩展（如 iCloud CloudKit 或自建服务端） | M7 (可选) |

---

## 2. 整体技术栈与非沙盒架构红利

### 2.1 技术选型

| 层级 | 选型 | 理由与职责边界 |
| --- | --- | --- |
| **开发语言** | **Swift 6**（开启严格并发检查） | 利用 `actor`、`Sendable` 与 `AsyncSequence` 保障后台采集状态机与多进程读写的线程安全 |
| **UI 框架** | **SwiftUI + AppKit 混合** | 侧边栏、设置页、报表看板、规则编辑器使用 **SwiftUI**；高帧率垂直时间线缩放画布、返工浮动弹窗 (`NSPanel`)、菜单栏 `NSStatusItem` 使用 **AppKit** |
| **本地数据库** | **SQLite (WAL) + `GRDB.swift`** | 零外部进程依赖、WAL 模式天然支持 `TokieHelper` 写与 `Tokie` / `tokie` CLI 并发读；GRDB 提供强类型 Record 与迁移管理 |
| **进程架构** | **`Tokie.app` + `TokieHelper.app` + `tokie` CLI** | 三者共享底层 `TokieCore` Swift Package，保证规则引擎、聚类逻辑与 SQLite 访问行为完全一致 |
| **轻量 IPC** | **Darwin Notifications + Unix Domain Socket** | `CFNotificationCenterGetDarwinNotifyCenter` 广播数据库变更与 Timer 状态；UDS 用于 GUI/CLI 向 Helper 下发实时控制指令 |
| **自动更新** | **Sparkle 2** | 官网直装标准方案，支持 EdDSA 签名校验、静默后台检查与增量更新 |
| **日志与可观测性** | **`OSLog` (`Logger`)** | 零开销结构化日志，按 Subsystem (`com.tokie.app` / `com.tokie.helper`) 分级输出，支持导出脱敏诊断包 |

### 2.2 「不上架 App Store」带来的 6 项直接工程红利

1. **完全关闭 App Sandbox（`com.apple.security.app-sandbox = NO`）**：无需为沙盒容器路径重定向、临时权限例外（Temporary Exception Entitlements）与审核拒审风险编写任何妥协代码。
2. **直连标准应用支持目录**：数据库、Unix Socket、缓存和预编译脚本直接存放于 `~/Library/Application Support/Tokie/`，CLI 与 GUI 访问路径完全透明一致。
3. **无限制调用全局 TCC 能力**：自由使用 `AXUIElement` 遍历全局前台窗口树、`CGWindowListCopyWindowInfo` 兜底窗口标题、以及通过 `NSAppleScript` / `AESendMessage` 向任意浏览器查询标签页。
4. **直接读取 `knowledgeC.db`**：引导用户开启 Full Disk Access 后，直接以只读模式打开 `~/Library/Application Support/Knowledge/knowledgeC.db`，无沙盒隔离阻断。
5. **内嵌独立 Helper 与命令行工具**：可按需通过 `SMAppService.loginItem` 注册 `TokieHelper.app`，并在 App Bundle 内嵌 `tokie` 二进制（支持软链至 `/usr/local/bin/tokie`），自由监听 `stdio` 或本地回环端口 `127.0.0.1` 运行 MCP Server。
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

    subgraph HELPER["TokieHelper.app (LSUIElement 后台常驻进程)"]
        COL["ActivityCollector (1Hz + 事件驱动 + SessionBuffer)"]
        IDLE["IdleMonitor & CallDetector 状态机"]
        MENU["NSStatusItem 菜单栏快捷计时器"]
        SDEF["TokieHelper.sdef (AppleScript 服务端)"]
        UDS["Unix Domain Socket 控制服务端"]
    end

    subgraph CORE["TokieCore (共享 Swift Package)"]
        RULE["RuleEngine (Exclusions + First Match Wins)"]
        CLUS["BlockClusterer (Gap-tolerant 建议块聚类)"]
        ANAL["Analytics (生产力评分 & 报表聚合)"]
        AI["AISummaryService (BYOK: OpenAI / Anthropic / Ollama)"]
        ST["ScreenTimeImporter (只读水位线导入)"]
    end

    subgraph DB_LAYER["本地持久化 (~/Library/Application Support/Tokie/)"]
        SQLITE[("tokie.sqlite (SQLite WAL 模式)")]
        DARWIN["Darwin Notification (数据变更广播)"]
    end

    subgraph GUI["Tokie.app (主交互窗口)"]
        TL["Review 垂直多轨时间线 & 返工弹窗"]
        OV["Overview 仪表盘 & 报表导出"]
        PRJ["Projects & Rules 可视化编辑器"]
        SET["TCC 权限体检与 BYOK 设置"]
    end

    subgraph CLI_MCP["tokie (CLI & Local MCP Server)"]
        CLI["命令行查询 / 导出 / 启停计时"]
        MCP["MCP Server (stdio / 127.0.0.1 HTTP)"]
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
    EK --> GUI
    CLI_MCP -.->|UDS 控制计时/暂停| UDS
    GUI -.->|UDS 控制计时/暂停| UDS
    SDEF --> UDS
```

---

## 3. 工程目录与模块化结构（Monorepo Layout）

采用单一仓库多 Target 结构，所有核心业务逻辑沉入 `TokieCore` Swift Package，确保单元测试不依赖 UI 即可高速运行：

```text
tokie/
├── Package.swift                      # 根 Swift Package 或 Xcode Workspace 依赖定义
├── Tokie.xcworkspace/                 # 统一组织 App、Helper、CLI 与 Package
├── docs/
│   ├── timing-app-technical-analysis.md
│   └── tokie-implementation-plan.md
├── Packages/
│   └── TokieCore/
│       ├── Package.swift              # 依赖 GRDB.swift、Sparkle(App侧) 等
│       └── Sources/TokieCore/
│           ├── Models/                # GRDB Record 模型 (AppActivity, TaskEntry, Project, Rule...)
│           ├── Storage/               # DatabaseManager, Migrations, DictionaryCache
│           ├── Tracking/              # ActivityCollector, AXExtractor, BrowserExtractor, CGWindowExtractor, SessionBuffer
│           ├── Monitoring/            # IdleMonitor, CallDetector, CoreAudioProbe
│           ├── Rules/                 # RuleEngine, RulePredicate, ExclusionFilter, BatchReclassifier
│           ├── Clustering/            # BlockClusterer, SuggestedBlock
│           ├── Analytics/             # ProductivityCalculator, ReportQueryService
│           ├── Integrations/          # CalendarService (EventKit), ScreenTimeImporter (knowledgeC)
│           ├── AI/                    # AIProviderProtocol, OpenAIProvider, AnthropicProvider, OllamaProvider, PromptRedactor
│           ├── Export/                # CSVExporter, JSONExporter, MarkdownExporter, PDFExporter, XLSXExporter
│           └── IPC/                   # DarwinNotifier, ControlSocketClient, ControlSocketServer
├── Apps/
│   ├── Tokie/                         # 主 GUI App (com.tokie.app)
│   │   ├── App/                       # TokieApp.swift, AppDelegate, SparkleUpdater
│   │   ├── Features/
│   │   │   ├── Timeline/              # NSView 垂直时间线画布、缩放标尺、拖拽归类、建议块浮层
│   │   │   ├── Overview/              # 生产力评分卡片、应用/网页/项目分布图表
│   │   │   ├── Projects/              # 树状项目编辑器、RuleBuilderView、实时命中预览
│   │   │   ├── Reports/               # 多维筛选器、导出面板
│   │   │   └── Settings/              # TCC 权限体检中心、空闲/通话阈值、AI BYOK、Screen Time 引导
│   │   └── Resources/                 # Info.plist (非沙盒), Entitlements, Assets
│   └── TokieHelper/                   # 后台常驻 Helper (com.tokie.helper, LSUIElement = true)
│       ├── HelperMain.swift           # 常驻生命周期、采集调度器、通话结束通知
│       ├── MenuBar/                   # NSStatusItem Popover（当前活动、快捷计时、今日概览）
│       ├── Prompts/                   # 空闲返工归类 NSPanel、会后快速录入 NSPanel
│       ├── Scripting/                 # TokieHelper.sdef 与 AppleScript Command Handlers
│       └── Resources/
├── Tools/
│   └── TokieCLI/                      # 命令行与 Local MCP Server (二进制名: tokie)
│       ├── Main.swift                 # ArgumentParser 子命令 (status, start, stop, summary, export, mcp)
│       └── MCP/                       # MCPServer (stdio + 可选 localhost SSE/HTTP) & 11 个 Tool 实现
└── Tests/
    └── TokieCoreTests/                # 规则、聚类、SQLite 迁移、Mock knowledgeC、脱敏与评分单测
```

---

## 4. 本地数据库 Schema 设计（SQLite + GRDB）

### 4.1 存储路径与连接配置

* **文件路径**：`~/Library/Application Support/Tokie/tokie.sqlite`
* **初始化 Pragma**：
  ```sql
  PRAGMA journal_mode = WAL;
  PRAGMA synchronous = NORMAL;
  PRAGMA foreign_keys = ON;
  PRAGMA busy_timeout = 5000;
  ```
* **并发模型**：`TokieHelper` 持有可写 `DatabasePool`（WAL 模式下 1 写多读不互相阻塞）；`Tokie.app` 正常持有读写连接（用于用户编辑项目、规则、TaskEntry），`tokie` CLI 按只读模式（`Configuration(readonly: true)`）或通过 UDS 请求 Helper 执行写入，避免锁竞争。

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
    bundle_id TEXT NOT NULL UNIQUE,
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
    project_id INTEGER REFERENCES projects(id) ON DELETE CASCADE, -- is_exclusion=1 时可为 NULL
    is_exclusion INTEGER NOT NULL DEFAULT 0,
    exclusion_action TEXT CHECK (exclusion_action IN ('drop', 'redact_title', NULL)),
    priority INTEGER NOT NULL DEFAULT 0,
    match_mode TEXT NOT NULL DEFAULT 'all' CHECK (match_mode IN ('all', 'any')),
    conditions_json TEXT NOT NULL,
    is_enabled INTEGER NOT NULL DEFAULT 1,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL
);

-- 5. 机器采集原始活动事实表（对应 Timing 的 AppActivity）
CREATE TABLE app_activities (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER NOT NULL REFERENCES devices(id),
    start_at REAL NOT NULL, -- Unix epoch (seconds, 支持毫秒小数)
    end_at REAL NOT NULL,
    application_id INTEGER NOT NULL REFERENCES applications(id),
    title_id INTEGER REFERENCES titles(id),
    path_id INTEGER REFERENCES paths(id),
    browser_profile TEXT,
    project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
    is_project_locked INTEGER NOT NULL DEFAULT 0, -- 1 表示用户手动拖拽指定，重算规则时不覆盖
    is_idle INTEGER NOT NULL DEFAULT 0,
    source TEXT NOT NULL DEFAULT 'macos_tracker'
        CHECK (source IN ('macos_tracker', 'ios_screentime', 'call_detector', 'idle_resolved')),
    CHECK (end_at >= start_at)
);

-- 6. 人类语义化任务时间块（对应 Timing 的 TaskActivity / Time Entries）
CREATE TABLE task_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER NOT NULL REFERENCES devices(id),
    start_at REAL NOT NULL,
    end_at REAL NOT NULL,
    title TEXT NOT NULL,
    notes TEXT,
    project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
    billing_status TEXT NOT NULL DEFAULT 'unbilled'
        CHECK (billing_status IN ('unbilled', 'billed', 'non_billable')),
    source TEXT NOT NULL DEFAULT 'manual_timer'
        CHECK (source IN ('manual_timer', 'manual_entry', 'suggested_block', 'call_prompt', 'calendar', 'idle_prompt', 'mcp', 'applescript')),
    is_running INTEGER NOT NULL DEFAULT 0,
    ai_generated INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL
);

-- 7. 键值元数据与多机增量同步预留表（M4 ScreenTime 水位线 / M7 同步）
CREATE TABLE app_metadata (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE sync_changelog (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    entity_type TEXT NOT NULL,
    entity_id INTEGER NOT NULL,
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
  CREATE INDEX idx_task_entries_running ON task_entries(is_running) WHERE is_running = 1;
  ```
* **内存 LRU 字典缓存**：`TokieHelper` 在内存中维护大小约 2,000 条的 `(bundle_id -> id)`、`(title -> id)`、`(path -> id)` 映射缓存，避免每次落盘都执行 `SELECT id` 查字典表。

---

## 5. 核心子系统详细设计

### 5.1 三层采集管线与状态合并（`ActivityCollector`）

1. **双触发采样调度**：
   * **事件驱动**：监听 `NSWorkspace.didActivateApplicationNotification`、`NSWorkspace.activeSpaceDidChangeNotification`、`NSWorkspace.willSleepNotification`、`NSWorkspace.didWakeNotification`，以及锁屏/解锁分布式通知（`com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`）。
   * **定时轮询**：后台开启 1Hz `DispatchSourceTimer`（设置 `leeway: .milliseconds(200)` 配合 macOS App Nap 节能），捕获同一应用内切 Tab、换文档但不触发 App 激活的变化。
   * **防阻塞保护**：所有提取操作在独立的 `TrackingActor` 中按顺序执行，每次采集设置硬性上限，单帧耗时目标 `< 50ms`。
2. **三层上下文提取管线**：
   * **L1：`AXUIElement`（Accessibility API）**
     * 仅当 `AXIsProcessTrusted()` 为 `true` 时执行。
     * 通过 `NSWorkspace.shared.frontmostApplication` 获取 `pid` 与 `bundleIdentifier`。
     * 构造 `appElement = AXUIElementCreateApplication(pid)`，**强制调用 `AXUIElementSetMessagingTimeout(appElement, 0.3)`**（300ms 超时熔断），防止卡死的 Electron/IDE 拖垮采集器。
     * 读取 `kAXFocusedWindowAttribute` → `kAXTitleAttribute` 与 `kAXDocumentAttribute`（处理 `file://` URL 转为标准 POSIX 路径）。
   * **L2：浏览器深度提取（Zero-Extension）**
     * 维护内置浏览器适配器表（`com.apple.Safari`、`com.google.Chrome`、`company.thebrowser.Browser` (Arc)、`com.brave.Browser`、`com.microsoft.edgemac`、`com.vivaldi.Vivaldi`、`org.mozilla.firefox`）。
     * **Safari & Chromium 系**：使用预先编译的 `NSAppleScript`（或原生 `NSAppleEventDescriptor`）查询 front window 的 active tab URL 与 title，外层包裹 `DispatchWorkItem` 300ms 超时熔断。若检测到目标浏览器为 Chromium 多开 Profile，读取窗口或脚本暴露的 Profile 名称。
     * **Firefox**：通过 `AXUIElement` 递归有限深度（如 maxDepth = 6）定位地址栏文本字段（`AXTextField`）提取 URL，并结合窗口标题。
     * **隐私/无痕模式脱敏**：识别 Safari Private Browsing、Chrome Incognito、Arc Incognito、Firefox Private Browsing 窗口标识（窗口属性或标题后缀）；一旦命中，**在内存中立即丢弃真实 URL 与网页标题**，统一替换为 `title = "Private"`, `path = nil`。
     * **密码管理器保护**：内置默认敏感应用表（1Password、Bitwarden、KeePassXC、Apple Passwords、Keychain Access），默认隐藏窗口标题。
   * **L3：`CGWindow` Fallback**
     * 当 L1 未能读取有效窗口标题（常见于 Adobe Premiere Pro、After Effects、部分游戏或自定义渲染引擎）且用户已授权 Screen Recording（`CGPreflightScreenCaptureAccess()`）时，调用 `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)`，匹配 `kCGWindowOwnerPID == pid` 且层级最靠前的普通窗口读取 `kCGWindowName`。
3. **内存合并器（`SessionBuffer`）**：
   * 维护当前活跃样本 `currentSample(deviceId, bundleId, title, path, browserProfile, startAt, lastSeenAt)`。
   * 若新采集快照与 `currentSample` 上下文完全一致且间隔 `< 5s`，仅更新 `lastSeenAt`；若上下文变化、间隔断档、系统即将锁屏/休眠，或距离上次 Flush 超过 30 秒，则批量打包事务写入 `app_activities`，大幅降低 SQLite 写入放大。

### 5.2 空闲检测与会议通话状态机（`IdleMonitor` & `CallDetector`）

#### 空闲检测（`IdleMonitor`）
* 通过 `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)` 获取距最后一次键鼠/触控板事件的秒数（阈值默认 5 分钟，可在 Settings 自定义 1~30 分钟）。
* **抑制规则（与 Timing 严格一致）**：
  1. 若存在 `task_entries.is_running == 1`（手动计时器正在运行），**完全不触发空闲切分与返工弹窗**。
  2. 若 `CallDetector` 判定当前处于活跃语音/视频通话中，**抑制空闲判定**。
* **状态恢复流**：进入空闲时暂停写入有效活动（或切出空闲切片）；当用户返回产生输入时，若当前无活跃计时器与通话，由 `TokieHelper` 弹出轻量置顶 `NSPanel`，展示 `start_at ~ end_at`（总时长 X 分钟），提供两个操作：
  * 「记录为任务」：填入任务标题、选择项目，写入 `task_entries (source = 'idle_prompt')`（并可选同步更新对应空闲段 `is_idle`）；
  * 「忽略 / 丢弃」：标记或删除空闲切片，不计入有效工时。

#### 会议与通话检测（`CallDetector`）
* **多信号融合判定**：
  * **桌面会议客户端**：Zoom (`us.zoom.xos`) 存在特定会议窗口标题（如 `Zoom Meeting`）、Microsoft Teams 通话窗口、FaceTime 活跃会话、Slack Huddle 浮动窗口。
  * **浏览器网页会议**：匹配 L2 采集的活跃或后台会议域名（`meet.google.com/`、`app.whereby.com/`、`teams.microsoft.com/`、`zoom.us/wc/`）。
  * **CoreAudio 硬件状态辅助**：通过 CoreAudio `AudioObjectGetPropertyData` 查询输入设备（麦克风）的 `kAudioDevicePropertyDeviceIsRunningSomewhere` 状态。**仅读取系统布尔占用标志，绝不请求或打开任何音频采样流**。当会议 App/网页特征 + 硬件麦克风活跃（或明确会议窗口存在）时标记进入 `inCall` 状态。
* **防误触与会后通知闭环**：
  * 通话结束时检查持续时长：`< 60s` 自动忽略；`>= 60s` 通过 `UNUserNotificationCenter` 推送通知：*「检测到 [App] 通话结束（时长 X 分钟），点击记录工时」*。
  * 点击通知后唤醒小型录入 `NSPanel`，预填精确的通话起止时间，并调用 `CalendarService` 查询时间重叠的日程事件，自动填入建议标题与项目。

### 5.3 日历与 iOS / iPadOS Screen Time 集成

1. **日历服务（`CalendarService`）**
   * 基于 `EventKit`（`EKEventStore`）请求 `.event` 只读授权。
   * 支持用户在 Settings 中勾选需要叠加到时间线的日历账户（自动兼容 macOS `Calendar.app` 挂载的 iCloud、Google、Exchange、Outlook 日历）。
   * 按当前时间线窗口拉取 `EKEvent`（仅作只读展示与会议匹配建议，不重复写入 `app_activities` 造成时长翻倍）。
2. **iOS / iPadOS Screen Time 导入（`ScreenTimeImporter`）**
   * **权限与前置检查**：Settings 页面提供两步引导检查——检测本机是否启用「屏幕使用时间跨设备共享」提示 + 验证 Full Disk Access（尝试只读打开 `~/Library/Application Support/Knowledge/knowledgeC.db`）。
   * **增量水位线读取**：每 15 分钟在后台执行一次只读导入：
     * 以 `SQLITE_OPEN_READONLY`（若遇系统锁则先拷贝 WAL 旁路或跳过本轮等待下次）查询 `ZOBJECT` 表（关联 `ZSOURCE` / `ZSTRUCTUREDMETADATA` 获取 `ZDEVICEID`、应用 Bundle ID、域名与起止时间戳 `ZSTARTDATE` / `ZENDDATE`，注意 CoreData 纪元时间需加 `978307200` 转为 Unix Timestamp）。
     * 通过 `ZSOURCE.ZDEVICEID` 排除本机 Mac 记录（防止与 `TokieHelper` 采集重复），仅导入 `iOS` / `iPadOS` 设备的 `/app/usage` 与 `/app/webUsage`。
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
  * 支持字段：`appBundleId`、`appName`、`title`、`path`、`domain`、`browserProfile`、`weekday`、`timeOfDay`。
  * 支持操作符：`equals`、`notEquals`、`contains`、`notContains`、`startsWith`、`endsWith`、`regex`。
* **评估顺序**：
  1. 先评估 `is_exclusion = 1` 的全局排除规则（命中 `drop` 则直接丢弃；命中 `redact_title` 则擦除标题与路径）。
  2. 再按 `(priority ASC, id ASC)` 依次评估正常分类规则，采用 **First Match Wins（首个命中即停止）** 策略，将活动关联到对应 `project_id`（支持子项目继承或精确覆盖）。
* **历史批量重算（`BatchReclassifier`）**：用户新增或修改规则后，触发后台重算：先分别在内存或 SQL 中对字典表 `applications`、`titles`、`paths` 筛选出命中的整数 ID 集合，再在单个事务内批量更新 `app_activities` 中 `is_project_locked = 0` 的行，保证十万级数据重算在 `< 500ms` 内完成。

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
   * 严格对齐 Timing 官方公式：各项目权重 `productivity_score`（0.0 ~ 1.0，未分类活动默认中性或可配置排除）按时长加权平均：
     $$\text{Productivity Score} = \frac{\sum_{i} \left(\text{Duration}_i \times \text{ProjectRating}_i\right)}{\sum_{i} \text{Duration}_i}$$

### 5.6 BYOK AI 时间线摘要引擎（`AISummaryService`）

* **模型接入设计**：采用统一的 `AIProviderProtocol`，支持用户自带 Key（存储于 macOS Keychain）：
  * **OpenAI**（`gpt-4o-mini` / `gpt-4.1-mini` 等）
  * **Anthropic**（`claude-haiku` / `claude-sonnet`）
  * **OpenAI-Compatible 本地端点**（如 `http://127.0.0.1:11434/v1` 运行 Ollama / LM Studio，实现 100% 离线 AI 摘要）
* **上下文压缩与隐私脱敏（`PromptRedactor`）**：
  * 生成摘要前，自动剥离 URL 中的 Query 参数（防止泄露 `token=`、`code=`、`session=` 等敏感参数）与本地用户名根目录前缀。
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
   * URL Scheme：支持 `tokie://start-timer?title=...&project=...`、`tokie://stop-timer`、`tokie://pause`、`tokie://resume`、`tokie://open?date=YYYY-MM-DD`。
2. **命令行与 Local MCP Server（`tokie` CLI）**
   * 命令行入口：`tokie status`、`tokie start`、`tokie stop`、`tokie summary --today`、`tokie export --format csv`、`tokie mcp`。
   * **Local MCP Server**：执行 `tokie mcp` 默认通过标准 `stdio` 协议（可选 `--http 127.0.0.1:24680` 启动本地 SSE/Streamable HTTP）向 Claude Desktop、Claude Code、OpenAI Codex、Cursor 暴露本地数据，零云端中转。
   * **MCP Tools 清单（11 个核心工具）**：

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
     * 轨道 1：**日历日程（Calendar）**——半透明色块展示今日会议；
     * 轨道 2：**设备与应用活动（Mac + iOS Screen Time）**——按项目色彩渲染，悬停 Tooltip 展示精确应用、窗口标题与 URL；
     * 轨道 3：**建议时间块（Suggested Blocks）**——虚线框 + `✨` AI 摘要角标，点击即转正；
     * 轨道 4：**正式时间块（Time Entries）**——实心卡片，支持上下边缘拖拽微调起止时间、拖放至右侧项目树直接归类。
   * **右侧上下文检查器（Inspector）**：显示选中时段内 Top 应用/域名明细、一键快速创建 Rule 按钮。
2. **Overview（概览仪表盘）**
   * 核心 KPI 卡片：总追踪时长、正式记录工时、**生产力评分环形图**、可计费金额估算。
   * 分布图：Top 应用、Top 域名、项目时间占比条形图与每日趋势柱状图。
3. **Projects & Rules（项目与规则引擎）**
   * 左侧拖拽排序树状项目编辑器（颜色、生产力评分滑块、费率、归档开关）。
   * 右侧可视化 Rule Builder，下方实时显示「**当前规则将在最近 7 天命中 N 条活动（共 X 小时）**」的即时预览，规则配置零盲猜。
4. **Reports & Export（报表与导出）**
   * 多维度组合筛选（时间段、项目、计费状态、设备来源）。
   * 导出支持：CSV、JSON、Markdown（日报/周报友好）、PDF（带 Logo/汇总表）、XLSX。
5. **Settings & Permissions（设置与权限体检中心）**
   * **TCC 权限健康看板**：实时探测 `Accessibility`、`Automation（按浏览器逐项检测）`、`Screen Recording`、`Full Disk Access`、`Calendar` 五项权限的当前状态（绿灯/黄灯/红灯），提供一键打开对应 macOS 系统设置深链的按钮。
   * 采集设置（空闲阈值、通话检测开关、隐私排除列表、iOS Screen Time 导入开关）。
   * AI BYOK 配置（Provider 选择、Keychain 密钥管理、测试连接、脱敏预览）。

### 6.2 菜单栏常驻 Popover（`TokieHelper`）

* 菜单栏图标展示状态（追踪中实心 / 暂停空心 / 手动计时中显示实时跳动 `00:42:15`）。
* 点击展开紧凑 Popover：
  * 当前正被追踪的应用与归属项目；
  * 一键启停手动 Timer（输入框 + 最近使用项目快捷标签）；
  * 「暂停自动追踪（15 分钟 / 1 小时 / 直到恢复）」；
  * 今日总时长与当前生产力评分简报 + 「打开 Tokie 主窗口」入口。

---

## 7. 分阶段开发里程碑与验收标准（M1 ~ M6 + 可选 M7）

```mermaid
flowchart LR
    M1["M1: 采集内核与存储 (2周)"] --> M2["M2: 规则引擎与手动计时 (1.5周)"]
    M2 --> M3["M3: 空闲/通话检测与日历 (2周)"]
    M3 --> M4["M4: 时间线画布与 Screen Time (2周)"]
    M4 --> M5["M5: 报表导出与 BYOK AI (1.5周)"]
    M5 --> M6["M6: AppleScript / CLI / MCP 与发布 (1.5周)"]
    M6 -.-> M7["M7 (可选): 多机增量同步"]
```

### M1：采集内核、双进程骨架与本地数据库（约 2 周）
* **核心任务**：搭建 Monorepo 与 `TokieCore`；完成 `TokieHelper` Login Item 注册与 UDS/Darwin IPC；实现 L1 `AXUIElement`（带 300ms 超时）、L2 Safari/Chrome/Arc/Firefox 浏览器提取与 `"Private"` 脱敏、L3 `CGWindow` 兜底；落地 `SessionBuffer` 与 `tokie.sqlite`（WAL）。
* **验收标准（DoD）**：连续后台运行 24 小时无崩溃无内存泄漏；主窗关闭后 `TokieHelper` 仍正常写入；切换 Chrome/Safari/VS Code/Xcode 1 秒内准确识别标题与 URL/路径，无痕窗口记录为 `"Private"`。

### M2：项目树、规则引擎与手动计时器（约 1.5 周）
* **核心任务**：实现 `projects` 树状管理与 `RuleEngine`（含 Global Exclusions 与 First Match Wins）；实现基于字典表的 `BatchReclassifier`；完成 `TaskEntry` 手动计时器与菜单栏 Popover。
* **验收标准（DoD）**：10 万条 `app_activities` 数据集下修改规则触发历史重算耗时 `< 500ms`；菜单栏启停 Timer 在 `< 100ms` 内同步反映到主界面；支持跨休眠/重启恢复正在运行的 Timer。

### M3：空闲检测、通话识别与日历集成（约 2 周）
* **核心任务**：实现 `IdleMonitor` 及返工浮动 `NSPanel`；实现 `CallDetector`（桌面进程 + 浏览器会议 URL + CoreAudio 设备占用布尔检测 + `< 60s` 过滤 + 会后通知）；接入 `EventKit` 日历服务。
* **验收标准（DoD）**：手动计时器运行或视频通话中绝不误弹空闲提示；Zoom / Google Meet 通话结束 5 秒内弹出通知，点击可带入重叠日历事件名称保存工时。

### M4：垂直时间线画布、建议块聚类与 iOS Screen Time（约 2 周）
* **核心任务**：开发 AppKit 多轨垂直时间线（支持缩放、框选、拖拽调整、拖放归类）；落地 `BlockClusterer` 虚线建议块算法；实现 `ScreenTimeImporter`（只读水位线解析 `knowledgeC.db`）与生产力评分计算。
* **验收标准（DoD）**：单日 2,000+ 条碎片活动时间线滚动保持 60fps；建议块一键转正准确；开启 FDA 与跨设备共享后成功在时间线看到 iPhone/iPad 应用使用轨且无重复计数。

### M5：Overview 仪表盘、多格式导出与 BYOK AI 摘要（约 1.5 周）
* **核心任务**：完成 Overview 图表与 Reports 筛选导出（CSV/JSON/Markdown/PDF/XLSX）；实现 `AISummaryService`（OpenAI / Anthropic / 本地 Ollama）与 `PromptRedactor` 脱敏管线及 `✨` 交互。
* **验收标准（DoD）**：导出报表总时长与时间线严格一致；本地 Ollama 与云端 API 均可为指定建议块生成结构化标题与备注，URL Token 100% 被剥离。

### M6：AppleScript、CLI、Local MCP Server 与公证打包（约 1.5 周）
* **核心任务**：完善 `TokieHelper.sdef` 字典与 `tokie://` URL Scheme；实现 `tokie` CLI 与 `tokie mcp`（11 个 MCP Tools）；配置 Sparkle 2、Developer ID 签名、`notarytool` 公证与 DMG 构建脚本。
* **验收标准（DoD）**：`osascript -e 'tell application "TokieHelper" ...'` 全部指令通过；在 Claude Code / Cursor 中配置 `tokie mcp` 可直接问答今日工作总结并创建/启停工时；公证后的 DMG 在全新 macOS 机器无 Gatekeeper 拦截顺利安装并完成 Onboarding。

### M7（可选扩展）：多机 Local-First 增量同步
* 基于表内预留的 `devices.uuid` 与 `sync_changelog` 增量流水表，后续可零破坏性接入 Apple CloudKit Private Database（免费且隐私）或自建轻量同步端，实现多台 Mac 之间项目、规则与 Time Entries 同步。

---

## 8. 性能红线、测试策略与打包发布

### 8.1 性能与资源红线（KPI）

| 指标项 | 目标红线 | 保障措施 |
| --- | --- | --- |
| `TokieHelper` 常驻 CPU 占用 | 平均 `< 1%`（峰值 `< 3%`） | 1Hz `leeway` 定时器、事件驱动优先、仅在前台上下文变化时执行完整 L2/L3 查询 |
| `TokieHelper` 内存占用 | 常驻 `< 40 MB` | 不加载主窗口 SwiftUI/图表树、严格限制 LRU 字典缓存容量 |
| 单帧上下文采样延迟 | `< 50 ms`（硬熔断 `300 ms`） | `AXUIElementSetMessagingTimeout` + AppleScript 异步超时取消 |
| 本地数据库查询响应 | 10 万行范围查询 `< 20 ms` | 字典表规范化 + `(start_at, end_at)` 复合索引 + WAL 模式 |
| 规则修改全量重算耗时 | 10 万行 `< 500 ms` | 先匹配字典 ID 集合，再单事务 `UPDATE ... WHERE title_id IN (...)` |

### 8.2 分层测试策略

1. **核心单元测试（`TokieCoreTests`）**：
   * `RuleEngineTests`：覆盖正则、AND/OR 嵌套、First Match Wins 顺序、Global Exclusions 优先级、手动锁定保护（`is_project_locked = 1`）。
   * `BlockClustererTests`：构造含短噪声与短暂打断的模拟时间序列，验证会话合并边界与 `minBlockSeconds` 阈值。
   * `ProductivityTests` & `PromptRedactorTests`：验证加权公式边界（零时长、未分类占比）及敏感 Query 参数脱敏正则。
2. **数据库与集成测试**：
   * SQLite 迁移回归测试（从 V1 到最新 Schema 的全量升级路径）。
   * **Mock `knowledgeC.db` 测试**：在测试夹具中构造精简版 CoreDuet SQLite 表，验证跨设备过滤、CoreData 纪元时间戳转换与 Schema 缺失时的优雅降级。
3. **系统边界手工测试矩阵**：
   * 逐项拒绝/撤回 Accessibility、Automation、Screen Recording、Full Disk Access 权限，验证降级提示与不崩溃；
   * 模拟合盖睡眠 2 小时再唤醒、目标浏览器假死无响应、多显示器与全屏 Space 切换。

### 8.3 非 App Store 发布流水线

```text
Xcode Archive (Release, Developer ID Application, Hardened Runtime)
   │
   ├──▶ 校验 Entitlements (无 App Sandbox; 保留 AppleEvents / Audio / Calendar 声明)
   ├──▶ xcrun notarytool submit --wait (Apple 公证) & xcrun stapler staple
   ├──▶ 打包漂亮 DMG (Tokie.app 内嵌 TokieHelper.app 与 tokie CLI)
   └──▶ Sparkle generate_appcast 生成 EdDSA 签名与 appcast.xml 发布更新
```
