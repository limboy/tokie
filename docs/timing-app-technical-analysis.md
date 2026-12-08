# Timing.app 技术实现深度拆解

> 本文基于 [timingapp.com](https://timingapp.com/) 官方文档与 FAQ、Web API / MCP 公开规范、社区开源生态（如 `marcoroth/timingapp-ruby`、`sussdorff/timing-cli`）的实证数据，以及 macOS / Windows 操作系统底层机制进行系统性技术拆解。文中会明确区分**公开文档与开源实证事实**，以及**基于操作系统机制的技术推演**。

---

## 1. 核心概览与架构设计哲学

**Timing**（开发者 Daniel Alm，公司/Bundle ID 前缀 `info.eurocomp.Timing2`）是一款面向 macOS（现已扩展至 Windows 与 Web 端）的自动时间追踪与生产力分析工具。其核心工程设计围绕以下三条原则展开：

1. **Local-First（本地优先）**：所有高频采集的原始活动流（应用、窗口标题、文件路径、浏览器 URL）默认仅写入本地 `SQLite.db`，离线完全可用，UI 交互直接读取本地库以保证毫秒级响应。
2. **Passive Automatic Tracking（无感自动采集）**：不强迫用户手动开启/停止计时器（Timer），而是通过系统级后台常驻进程每秒采样并合并状态切换，将「事后回顾与自动归类」作为主要工作流。
3. **Privacy-by-Design（隐私优先与分级隔离）**：默认数据不离本地；针对隐私浏览窗口丢弃敏感 URL/标题；在团队版中支持将汇总工时上报至项目，同时对管理员隐藏员工个人的原始应用与网页访问明细。

### 1.1 分发策略与 Mac App Store 沙盒限制

Timing（macOS 版）**不在 Mac App Store 上架**，而是采用**官网直装（Developer ID 签名 + 公证 Notarization + Sparkle 自动更新）**以及 Setapp 分发。这一决策完全由 macOS App Sandbox（应用沙盒）的权限边界决定：

| 系统能力需求 | Mac App Store (Sandboxed) | 官网直装 / Setapp (Non-Sandboxed) |
| --- | --- | --- |
| 全局 `Accessibility`（读取任意前台 App 窗口与文档） | 严格受限 / 审核通常拒绝 | 支持（需用户在 TCC 中授权） |
| `Automation`（向 Chrome / Safari / Arc 等发送 AppleEvents） | 仅能声明极有限的临时例外 | 支持（按目标 App 逐一由 TCC 授权） |
| `Full Disk Access`（读取系统 `knowledgeC.db`） | 沙盒容器隔离，无法直接读取 | 支持（需用户手动开启 FDA） |
| 后台 Login Item 常驻与跨进程自由调度 | 受限 | 通过内嵌 `TimingHelper.app` 完整支持 |

### 1.2 整体系统架构图

```mermaid
flowchart TD
    subgraph OS["macOS 系统层与外部数据源"]
        AX["Accessibility API (AXUIElement)"]
        AS["AppleEvents / AppleScript (浏览器接口)"]
        CGW["CGWindow API (CGWindowListCopyWindowInfo)"]
        IDLE["HID 空闲事件 / 音视频通话活跃状态"]
        CAL["Calendar.app / EventKit"]
        KT["CoreDuet knowledgeC.db (iCloud 跨设备 Screen Time)"]
    end

    subgraph HELPER["TimingHelper.app (后台常驻 Login Item)"]
        COLLECT["1Hz 采集循环与状态去抖合并"]
        CALL["通话检测与空闲状态机"]
        RULE["规则引擎 (First Match Wins / Exclusions)"]
        AS_SRV["AppleScript 自动化服务端"]
        COLLECT --> RULE
        CALL --> RULE
    end

    subgraph STORAGE["本地持久化层 (~/Library/Application Support/info.eurocomp.Timing2/)"]
        DB[("SQLite.db (WAL 模式)")]
    end

    subgraph MAIN["Timing.app (主 GUI 进程)"]
        TL["时间线渲染与建议时间块聚类"]
        DASH["项目树 / 报表 / 生产力评分"]
        LOCAL_MCP["Local App MCP Server"]
    end

    subgraph CLOUD["可选云端与开放生态 (Timing Sync / web.timingapp.com)"]
        SYNC["Timing Sync 增量同步引擎"]
        WEB["Web App & 团队隐私隔离看板"]
        AI["AI Timeline Summaries (OpenAI 等)"]
        WEB_API["REST Web API & Zapier / 第三方集成"]
        WEB_MCP["Web MCP Server"]
    end

    AX --> COLLECT
    AS --> COLLECT
    CGW --> COLLECT
    IDLE --> CALL
    CAL --> MAIN
    KT --> COLLECT

    RULE --> DB
    DB <--> MAIN
    MAIN <--> SYNC
    SYNC <--> WEB
    WEB --> AI
    WEB --> WEB_API
    WEB --> WEB_MCP
```

---

## 2. 双进程架构与 macOS TCC 权限矩阵

### 2.1 主进程与 `TimingHelper.app` 拆分设计

根据 Timing 官方 AppleScript 文档及社区调试实证，Timing 在 macOS 上采用**前后台双进程架构**：

* **主应用 `Timing.app`**：负责时间线可视化、项目树与规则管理、报表统计、日历视图展示、手动时间块编辑与设置面板。
* **后台辅助进程 `TimingHelper.app`**：
  * **捆绑路径**：`/Applications/Timing.app/Contents/Library/LoginItems/TimingHelper.app/`
  * **核心职责**：作为 macOS Login Item 开机自启；托管状态栏（Menu Bar）图标与快捷计时器；运行核心后台采集循环；同时作为 **AppleScript 脚本字典的实际接收端**（外部脚本必须执行 `tell application "TimingHelper"`，而非 `tell application "Timing"`）。

**工程收益分析（技术推演）**：
1. **生命周期解耦**：用户随时关闭 `Timing.app` 主窗口释放大量 UI 内存，后台追踪与计时器仍能无感持续运行。
2. **内存与功耗控制**：`TimingHelper` 无需加载复杂的图表、时间线视图与 WebKit/SwiftUI 渲染树，常驻内存占用极低，适合每秒触发一次的轻量采样。
3. **故障隔离**：即使主应用在做大规模报表聚合或规则重算时卡顿或崩溃，后台采集数据也不会丢失。

### 2.2 macOS TCC（Transparency, Consent, and Control）权限矩阵

| TCC 权限名称 | 是否必需 | 采集目标与功能场景 | 底层机制（实证/推演） | 隐私边界与常见误解澄清 |
| --- | --- | --- | --- | --- |
| **Accessibility（辅助功能）** | **核心必需** | 识别前台应用、窗口标题、文档文件路径、Firefox 等窗口状态 | `AXIsProcessTrustedWithOptions` 校验后，通过 `AXUIElement` 读取窗口树属性 | 仅读取前台焦点窗口元数据，不记录键盘按键内容（非 Keylogger） |
| **Automation（自动化 / AppleEvents）** | **强烈建议** | 无需浏览器扩展获取 Safari、Chrome、Arc、Brave 等当前标签页 URL 与标题 | 向目标浏览器发送 AppleScript / AppleEvents 查询 active tab | 按目标 App 粒度单独授权，可随时在系统设置中撤回特定浏览器的访问权 |
| **Screen Recording（屏幕录制）** | **按需可选** | 为不暴露 Accessibility 窗口标题的软件（如 Adobe Premiere Pro、After Effects）兜底获取标题 | **推演**：通过 `CGWindowListCopyWindowInfo` 读取 `kCGWindowName`（macOS 10.15+ 将窗口标题读取归入 Screen Recording TCC 保护） | **核心澄清**：Timing **不会录制视频或截取屏幕画面**，仅读取系统返回的窗口标题字符串 |
| **Full Disk Access（完全磁盘访问权限）** | **仅 iOS 同步需开启** | 导入 iPhone / iPad 的 Screen Time（屏幕使用时间）记录 | 读取受 TCC 保护的本地系统库 `~/Library/Application Support/Knowledge/knowledgeC.db` | 仅用于只读提取跨设备同步过来的应用/网页使用记录，不会扫描用户其他私人文档 |
| **Calendar（日历）** | **可选集成** | 在时间线叠加日程、并在视频会议结束时自动匹配会议名称与项目 | 通过 macOS `EventKit`（`EKEventStore`）读取已在 `Calendar.app` 挂载的日历账户 | 间接兼容 Apple Calendar、Google Calendar、Exchange、Outlook/Office 365 |

*(注：Timing 也会探测系统通话/会议状态并在结束后发通知，官方 FAQ 在说明麦克风/通话检测时明确指出，应用仅判断通话活跃元数据，不录制或监听实际音频内容。)*

---

## 3. 核心采集引擎：应用、文档与网页追踪管线

### 3.1 采样频率与事件合并策略

根据 Timing 官方 FAQ 披露，Timing 的采集引擎**约每秒采样一次（1Hz）**前台活跃状态，但并非每秒都向磁盘写入一条数据库记录。

* **事件驱动 + 1Hz 轮询结合（技术推演）**：
  * 监听 `NSWorkspace.didActivateApplicationNotification`、Active Space 切换以及系统睡眠/唤醒通知（`NSWorkspace.willSleepNotification` / `didWakeNotification`），捕获大粒度的应用切换与休眠边界。
  * 在同一应用内切换浏览器标签页、更换编辑器打开的源代码文件或切换终端工作目录时，并不会触发应用级激活通知，因此由 **1Hz 轻量定时器**补充采样上下文变化。
* **内存去抖与区间聚合**：若相邻采样周期的 `(bundle_id, window_title, document_path_or_url)` 完全一致，仅在内存中延长当前活动片段的 `endDate`；仅当上下文发生变化、达到刷新阈值或系统即将休眠时才合并写入 `SQLite.db`，大幅降低磁盘 I/O 与数据库膨胀速度。

### 3.2 三层上下文提取管线（Extraction Pipeline）

当采样周期触发时，采集器按优先级从上到下提取上下文元数据：

#### L1：Accessibility API（`AXUIElement`）
1. 通过 `NSWorkspace.shared.frontmostApplication` 获取前台应用的 `pid` 与 `bundleIdentifier`。
2. 构造进程级引用 `AXUIElementCreateApplication(pid)`，查询 `kAXFocusedWindowAttribute`（当前焦点窗口）。
3. 从焦点窗口提取：
   * `kAXTitleAttribute`：窗口标题（例如 Xcode 当前文件名、VS Code 工作区/文件名、Slack 频道名、Mail 邮件主题）。
   * `kAXDocumentAttribute`：原生 macOS 文档应用（Xcode、Pages、Finder、Preview 等）暴露的 `file://` URI 路径。

#### L2：AppleScript / 浏览器深度适配（Zero-Extension）
Timing 的一大工程特色是**无需用户安装任何浏览器扩展**，即可捕获主流浏览器的精确 URL 与页面标题：

* **Safari / Chromium 系（Chrome、Arc、Brave、Edge 等）**：当识别到前台进程属于受支持的浏览器时，Timing 通过 AppleEvents / AppleScript 向浏览器查询当前窗口活跃标签页的 `URL` 与 `title`（例如 Chromium 系通用的 `active tab of front window`，Safari 的 `current tab of front window`）。
* **Mozilla Firefox 特殊处理**：Firefox 长期不提供完整的 AppleScript 标签页脚本字典，Timing 结合窗口标题与 Accessibility 节点树解析其页面上下文与当前地址信息。
* **多 Profile / 隐私模式（Private / Incognito）处理（公开文档实证）**：
  * Timing 支持识别部分浏览器 Profile 以供规则引擎区分工作/个人账号。
  * 针对 Firefox Private Browsing 及主流浏览器的无痕/隐私窗口，Timing 在识别到隐私窗口标识后，**主动丢弃具体 URL 和网页标题**，统一替换为通用标题 `"Private"`。
  * 隐私偏好更严格的用户可在 `Settings -> Exclusions` 中配置规则 `Title is equal to 'Private'`（动作设为不追踪），即可彻底屏蔽无痕浏览时长。

#### L3：CGWindow API Fallback（针对非标准 UI 框架）
对于部分跨平台或自绘 UI 的大型专业软件（Timing 官方文档明确点名 **Adobe Premiere Pro** 等），其内部窗口树未按标准 macOS Accessibility 规范暴露 `kAXTitleAttribute`。此时 Timing 回退至 CoreGraphics 窗口服务（`CGWindowListCopyWindowInfo`），筛选归属当前前台 `pid` 且处于最前端层级的窗口字典，读取 `kCGWindowName` 获取项目名或工程文件路径。这也是为何 macOS 会弹出 Screen Recording 授权提示的直接原因。

### 3.3 常见应用追踪机制拆解表

| 应用类别 / 示例 | 获取到的核心维度 | 主要提取路径 | 工程细节与局限 |
| --- | --- | --- | --- |
| **Chrome / Safari / Arc / Brave** | App + 页面标题 + 完整 URL + Profile | L2 AppleScript（+ L1 窗口属性） | 无痕窗口自动抹除 URL/Title；无需浏览器插件 |
| **Firefox** | App + 页面标题 + URL | L1 AX 树解析 + 标题识别 | 无痕窗口替换为 `"Private"`；受浏览器自身 UI 更新影响较大 |
| **Xcode** | App + 工程名 + 源码文件路径 | L1 `AXUIElement`（`kAXTitleAttribute` / `kAXDocumentAttribute`） | 原生 Cocoa/AppKit 支持极佳，可直接关联具体文件与 Workspace |
| **VS Code / Cursor** | App + 窗口标题 + 文件/文件夹路径 | L1 `AXUIElement`（读取标题与 Electron 窗口暴露属性） | 窗口标题通常含当前文件与工作区目录，可直接用于项目规则正则匹配 |
| **Finder** | App + 当前目录路径 | L1 `AXUIElement`（`kAXDocumentAttribute` / 标题） | 可精准区分用户在不同项目文件夹整理素材的时间 |
| **Terminal.app / iTerm2** | App + 窗口/Tab 标题 | L1 `AXUIElement` | 若 Shell Prompt 配置了当前路径或运行命令，窗口标题会同步体现上下文 |
| **Apple Mail** | App + 邮件主题 / 邮箱上下文 | L1 `AXUIElement` | 窗口标题暴露邮件主题，便于将沟通时间归类至对应客户项目 |
| **Slack** | App + Workspace / 频道 / DM 对象名 | L1 `AXUIElement` | 依据窗口标题区分内部摸鱼频道与特定客户项目频道 |
| **Adobe Premiere / AE** | App + 工程窗口标题 | L3 `CGWindow` Fallback | 需授予 Screen Recording 权限才能读出工程名 |

---

## 4. 空闲检测、会议通话追踪与跨设备数据源

自动时间追踪的三大经典痛点是：**「发呆/离席算谁的」**、**「开视频会不敲键盘被判空闲怎么办」**、**「手机/iPad 上的沟通怎么算」**。Timing 分别用以下机制解决：

### 4.1 空闲检测（Idle Detection）

* **检测原理（技术推演）**：通过系统底层 HID 空闲时间接口（如 `CGEventSourceSecondsSinceLastEventType` 结合键盘/鼠标/触控板事件时间戳）监控用户无输入时长；当无操作时长超过用户设定的阈值时，判定进入 Idle 状态。
* **核心交互规则（官方文档实证）**：
  1. **只切分自动追踪，不干扰手动计时**：空闲检测仅作用于被动的自动采集流。如果用户显式开启了手动 Timer（例如线下白板讨论、打电话），即使全程未触碰键鼠，Timing 也不会暂停或弹出空闲提醒。
  2. **返工回溯弹窗**：当用户回到电脑前重新产生输入事件时，Timing 弹出非阻塞式确认窗口，展示离开期间的空白时段，允许用户将其「归类为某项线下工作（如开会、休息）」或「直接丢弃为未追踪时间」。

### 4.2 通话与视频会议追踪（Call & Meeting Tracking）

Timing 原生支持检测 **Zoom、Microsoft Teams、Google Meet、Slack、Whereby、FaceTime** 等通话，其工作流体现了对多信号的融合判断：

1. **多源会议信号识别（实证 + 推演）**：
   * **原生桌面会议客户端**：监测 Zoom、Teams、FaceTime 等应用的运行状态、会议窗口特征（区分「仅打开主面板」与「处于活跃会议窗口」）。
   * **浏览器网页会议**：通过 L2 采集的浏览器 URL/标题匹配特征模式（如 `meet.google.com/...`、Web 版 Teams/Whereby）。
   * **硬件活跃状态辅助抑制误判**：结合 macOS 音频输入/摄像头等设备占用元数据（仅判断设备是否被会议进程占用，**绝不读取或录制音视频流**），同时在通话期间抑制空闲检测弹窗。
2. **短通话过滤与会后闭环**：
   * 持续时间 **小于 1 分钟** 的误触或未接通通话会被自动忽略。
   * 通话结束后，发送一条系统通知（例如 `Zoom call has ended (25m)`）。
   * 点击通知后直接打开预填了精确起止时间的 Time Entry 编辑器，并自动与日历集成模块交叉比对。

### 4.3 Calendar 日历集成

* Timing 通过对接系统 `Calendar.app`（底层为 `EventKit` / `EKEventStore`），间接支持 **Apple Calendar、Google Calendar、Microsoft Exchange 与 Outlook / Office 365**。
* **两大作用**：
  1. 在主界面时间线并排渲染一道「日历日程轨道」，用户无需记忆即可对照当天日程补录时间。
  2. 当上述 Call Tracking 结束弹出编辑框时，Timing 会查找起止时间重叠的日历事件，自动建议会议标题与归属项目，实现一键归档。

### 4.4 iOS / iPadOS Screen Time 集成（系统级巧思）

由于 iOS 严格沙盒化且 Apple 未向第三方开发者开放跨应用使用时长读取 API，Timing 在没有独立 iOS 后台监控权限的前提下，巧妙利用了 Apple 自家的 **iCloud 同步链路**：

```text
iPhone / iPad (开启 Screen Time + "Share Across Devices")
        │
        ▼ (Apple iCloud CoreDuet 同步)
macOS 系统本地库: ~/Library/Application Support/Knowledge/knowledgeC.db
        │
        ▼ (Timing 需获授 Full Disk Access 权限，只读查询)
SQLite 表 ZOBJECT (/app/usage, /app/webUsage + 设备来源标识)
        │
        ▼
导入 Timing 本地数据库，在时间线独立呈现并参与自动分类规则
```

* **前置条件**：用户需在 iPhone/iPad 及 Mac 上同时开启「屏幕使用时间（Screen Time）」及「在设备间共享（Share Across Devices）」，并为 Timing 授予 **Full Disk Access**。
* **技术本质**：Timing 充当了 macOS 本地 `CoreDuet` 数据库（`knowledgeC.db`）的只读消费者，解析其中由 iCloud 同步落盘的移动端 `/app/usage` 和 `/app/webUsage` 记录，从而将手机端的微信、邮件、电话或浏览器阅读时间无缝并入 Mac 端工作流。

---

## 5. 本地持久化与数据模型设计

### 5.1 存储选型与数据库路径

* **存储引擎**：原生 SQLite（搭配 macOS 原生 Swift / Objective-C 持久化栈）。
* **默认路径**：`~/Library/Application Support/info.eurocomp.Timing2/SQLite.db`
* 因为采用标准无加密的本地 SQLite 文件，社区已衍生出多款只读分析工具与包装库（如 Ruby 的 `marcoroth/timingapp-ruby` ActiveRecord 包装库、以及 `sussdorff/timing-cli` 本地命令行/MCP 工具），这也从侧面印证了 Timing 本地数据模型的核心表结构设计。

### 5.2 规范化实体关系模型（ER Model）

Timing 并没有把冗长的应用名、窗口标题和文件路径直接冗余存储到每一条时间切片中，而是采用了**事实表（Fact）+ 字典表（Dimension）规范化设计**。

```mermaid
erDiagram
    Project ||--o{ Project : "parent_id (层级子项目)"
    Project ||--o{ AppActivity : "project_id"
    Project ||--o{ TaskActivity : "project_id"
    Project ||--o{ FilterRule : "自动归类规则"

    Application ||--o{ AppActivity : "application_id"
    Title ||--o{ AppActivity : "title_id"
    Path ||--o{ AppActivity : "path_id"

    Project {
        INTEGER id PK
        INTEGER parent_id FK
        TEXT title
        TEXT color
        FLOAT productivity_score
        BOOLEAN is_archived
    }

    Application {
        INTEGER id PK
        TEXT bundle_id
        TEXT title
    }

    Title {
        INTEGER id PK
        TEXT string_value
    }

    Path {
        INTEGER id PK
        TEXT string_value
    }

    AppActivity {
        INTEGER id PK
        INTEGER localDeviceID
        FLOAT startDate
        FLOAT endDate
        INTEGER application_id FK
        INTEGER title_id FK
        INTEGER path_id FK
        INTEGER project_id FK
    }

    TaskActivity {
        INTEGER id PK
        INTEGER localDeviceID
        FLOAT startDate
        FLOAT endDate
        TEXT title
        TEXT notes
        INTEGER project_id FK
        INTEGER billing_status
    }

    FilterRule {
        INTEGER id PK
        INTEGER project_id FK
        TEXT predicate_json
        INTEGER priority
    }
```

*(注：上述模型结合了 `timingapp-ruby` / `timing-cli` 暴露的 `AppActivity`、`TaskActivity`、`Project`、`localDeviceID`、`startDate`/`endDate` 等实证字段与规范化表结构推演，具体内部列名可能随 Timing 版本迭代微调。)*

**关键工程优势**：
1. **极致的存储压缩**：用户在 VS Code 中连续工作 8 小时可能产生数千条记录，但它们共享同一个 `Application` ID 和有限个 `Title`/`Path` ID，字符串去重后数据库体积可控且常驻内存缓存命中率极高。
2. **规则重算高性能**：当用户修改某条分类规则（如将所有包含 `github.com/my-org` 的活动归入某项目）时，只需先在字典表 `Path` / `Title` 中筛选匹配的整数 ID 集合，再批量更新 `AppActivity.project_id`，避免了全表 `LIKE '%...'` 全文扫描。
3. **双层活动模型分离**：
   * `AppActivity`：高颗粒度、纯客观的机器采集原始事实（不可直接当发票明细，但用于热力图、应用统计与聚类的底层输入）。
   * `TaskActivity`（Time Entries）：面向人类的语义化任务时间块（可由手动计时、建议块一键转换或日历/通话确认生成），带有 `notes` 与 `billing_status` 等业务属性，用于计费导出与团队同步。

### 5.3 多进程并发与读取安全

* `TimingHelper` 负责高频增量写入，主进程 `Timing.app` 负责大跨度时间范围聚合查询。采用 **SQLite WAL（Write-Ahead Logging）模式** 可实现读写并发不互相阻塞。
* 对于第三方只读访问（如 CLI 或自定义脚本），需以只读模式（`mode=ro` 或拷贝快照）打开 `SQLite.db`，避免锁冲突影响后台采集。

---

## 6. 规则引擎、时间线聚类与 AI 能力

### 6.1 层级规则引擎（Rules Engine）

原始采集记录必须经过自动分类才能减轻用户的整理负担。Timing 的规则引擎具备以下特征：

* **多维匹配条件**：支持针对 `Application`（应用）、`Window Title`（窗口标题）、`Path / URL`（文件路径或网址）、`Browser Profile`（浏览器配置文件）以及 **时间条件（如星期几 / 工作日 vs. 周末）** 进行字符串包含、精确匹配、前缀/后缀或正则匹配，并支持复合嵌套条件（AND / OR / NOT）。
* **评估优先级（First Match Wins）**：项目树中的规则按层级与顺序依次评估，原始活动一旦命中第一条匹配规则即归属该项目，保证分类结果的确定性。
* **全局排除（Exclusions）**：在规则匹配前或采集写入前执行排除过滤，例如忽略密码管理器（1Password）、系统锁屏界面或 `"Private"` 无痕浏览。

### 6.2 时间线聚类与建议时间块（Suggested Time Blocks）

如果直接把每秒或每分钟切换一次的 `AppActivity` 当作工时条目，时间线会极度碎片化（例如写代码 10 分钟 → 查文档 2 分钟 → 回 Slack 1 分钟 → 继续写代码 20 分钟）。

Timing 在时间线 UI 上引入了 **Suggested Time Blocks（虚线建议时间块）**（聚类逻辑推演如下）：
* **Gap-tolerant Sessionization（容忍短暂间隙的会话聚类）**：引擎在时间轴上扫描同一项目或高相关上下文的活动簇；当中间夹杂了短暂的未分类切换或小于一定阈值的杂项应用（如切出去看一眼微信/Slack），算法仍将其合并为一个连续的「工作会话（Session）」。
* **一键转化**：在时间线上以虚线框呈现，用户点击或双击即可将其一键固化为一条完整的 `TaskActivity`（Time Entry）。

### 6.3 生产力评分算法（Productivity Score）

根据 Timing 官方文档，每个项目可设置一个生产力权重（0% ~ 100%，如深度开发 100%、社交媒体 0% 或 25%）。某时间段内的综合生产力评分严格按**时长加权平均**计算：

$$\text{Productivity Score} = \frac{\sum_{i} \left(\text{Time Spent on Project}_i \times \text{Productivity Rating}_i\right)}{\text{Total Time Spent}}$$

**官方计算示例**：若在 Rating 为 `100%` 的项目上花费 2 小时，在 Rating 为 `25%` 的项目上花费 1 小时，则总评分为：

$$\frac{2 \times 100\% + 1 \times 25\%}{2 + 1} = \frac{2.25}{3} = 75\%$$

### 6.4 AI 时间线摘要（AI Timeline Summaries）

对于订阅高阶方案（如 Expert 及以上）并开启 Timing Sync 的用户，Timing 引入了基于大模型（如 OpenAI API）的语义总结能力：

* **碎片语义化**：AI 结合某建议时间块内的一系列底层活动（如打开的 GitHub PR 标题、IDE 文件路径、查阅的技术文档 URL、Slack 频道名），将其总结为人类可读的英文/自然语言任务标题与工作备注（在时间线上带有闪亮星标 `✨`）。
* **快捷交互**：点击建议块即可自动填充标题；按住 `⌥ Alt` 键点击/确认还可直接将 AI 生成的详细上下文填入 Notes 备注栏，用于后续开发票或写周报。
* **隐私边界**：AI 摘要为可选开启（Opt-in）功能，需开启 Timing Sync 后在用户明确授权下将对应时间段的元数据发送至云端推理服务。

---

## 7. 云同步、多端实现与开放集成生态

### 7.1 Timing Sync 与 Web App (`web.timingapp.com`)

* **异步增量同步**：延续 Local-First 理念，客户端在本地完成采集与修改，后台在网络可用时通过 `Timing Sync` 将项目树、规则与 Time Entries 增量同步至云端并做多 Mac 冲突合并与异地备份。
* **团队版隐私隔离**：团队成员仅向团队管理员同步**已确认归属共享项目的汇总工时与正式 Time Entry**；员工本地自动采集的原始 App 列表、完整浏览器 URL、个人项目的活动细节默认保留在个人作用域内，管理员无法窥探员工的每一秒屏幕活动，这是 Timing 与传统监控型（Bossware）时间软件的本质差异。

### 7.2 macOS vs. Windows 架构对比

Timing 已推出原生 Windows 版本，由于两大桌面操作系统底层模型截然不同，其采集与宿主层采用完全不同的实现路线：

| 对比维度 | Timing for macOS | Timing for Windows |
| --- | --- | --- |
| **前台应用与窗口采集** | `AXUIElement`（Accessibility）+ `CGWindow` Fallback | Win32 / Windows UI Automation / 前台窗口句柄与进程 Hook |
| **浏览器 URL 追踪** | 原生 AppleEvents / AppleScript（Firefox 辅助 AX 解析） | Windows 窗口/UI Automation 机制读取地址栏与页面标题（无需扩展） |
| **宿主运行与 UI 框架** | 原生 Swift / Objective-C + AppKit/SwiftUI；`TimingHelper` 常驻 | 集成 **Windows App Runtime**、系统托盘（System Tray）与原生通知中心 |
| **特色系统集成** | `Calendar.app`（EventKit）、iOS/iPadOS `knowledgeC.db` 跨设备导入 | Windows 自启动服务与本地依赖包动态管理 |
| **局部与云端能力对齐** | 均支持无感自动采集、AI 建议块、Web App 同步、双模式 MCP 与多格式报表导出（PDF/XLSX/CSV） | 同左（保持核心产品功能对齐） |

### 7.3 自动化脚本、Web API 与双模式 MCP 生态

Timing 构建了从本地脚本到云端 AI Agent 的三层开放接口：

1. **本地自动化（AppleScript / JXA & URL Schemes）**
   * 仅针对 macOS Expert 及以上版本，所有脚本直接与后台 `TimingHelper` 通信（`tell application "TimingHelper"`）。
   * 支持的核心指令包括：`start timer`、`stop current timer`、`pause tracking`、`resume tracking`、`add time entry`、`get time summary` 以及遍历项目树（`get projects of application`）。
2. **REST Web API 与第三方 SaaS 集成**
   * 通过 `web.timingapp.com/integrations/tokens` 生成个人 API Token，支持对 Projects、Time Entries、Reports 的增删改查及批量更新计费状态（如对接财务开票工具 GrandTotal）。
   * 官方与社区集成涵盖 Zapier、Linear、ClickUp、Clio、Jira 等工作流。
3. **双模式 MCP（Model Context Protocol）架构**
   Timing 是极少数同时提供**本地与云端双模式 MCP Server** 的生产力软件，供 Claude、ChatGPT、OpenAI Codex 等 AI 工具直接调用：

| MCP 部署模式 | 运行位置 | 适用客户端 | 核心差异与优势 |
| --- | --- | --- | --- |
| **Local App MCP Server**（官方推荐本地使用） | 内嵌于桌面端 App 本地运行 | Claude Desktop、Claude Code、OpenAI Codex 等本地 Agent | **直接访问本地全量上下文**（含实时应用活动、未同步的本地分类规则与私有备注），隐私零出域（仅随用户对话进入当前选择的 LLM） |
| **Web MCP Server** | 托管于 `web.timingapp.com` | 网页版 ChatGPT、云端 AI 工作流 | 无需本地穿透，通过 OAuth / Token 安全访问已同步至云端的项目、报表与 Time Entries |

* **典型 MCP Tools**：`get_activity_hierarchy`（获取活动层级汇总）、`get_report`（生成工时报表）、`create_time_entry`（创建工时记录）、`update_project`、`start_timer` / `stop_timer`（自然语言控表）等。

---

## 8. 面向自研同类产品（如 Tokie）的架构启示与避坑指南

如果要从零构建一款对标 Timing 的 macOS 自动时间追踪工具，推荐按以下三阶段演进，并提前规避五个典型工程深坑：

### 8.1 分阶段演进路线图

* **Phase 1：可用内核（采集 + 存储 + 基础时间线）**
  * 拆出独立的后台 Helper（Login Item）与主界面 App；
  * 实现 `NSWorkspace` 事件监听 + 1Hz 轻量采样 + 内存连续合并；
  * 落地 L1 `AXUIElement` + L2 Safari/Chrome AppleScript + L3 `CGWindow` 兜底；
  * 搭建 WAL 模式本地 SQLite 字典规范化表结构，跑通单日垂直时间线展示。
* **Phase 2：自动化闭环（规则 + 空闲 + 会议）**
  * 实现持久化规则引擎（含正则匹配、复合条件与 Exclusion 屏蔽列表）；
  * 接入 HID 空闲检测状态机（严格区分自动追踪与手动 Timer）；
  * 接入 `EventKit` 日历轨道，并实现主流视频会议软件/URL 的通话结束通知提醒。
* **Phase 3：智能化与生态扩张（聚类 + AI + MCP + 云同步）**
  * 在时间线实现 Gap-tolerant 建议块聚类与一键转正式工时；
  * 暴露本地 MCP Server（让 Claude Code / Codex 直接读取工时写日报/复盘）；
  * 若需多端协作，再引入增量 Sync 服务端与基于项目聚类的隐私隔离架构。

### 8.2 五个必须提前规避的工程深坑

1. **分发与签名路线冲突**：千万不要先按 Mac App Store 沙盒标准设计采集层——沙盒会直接锁死全局 `AXUIElement` 与跨浏览器 AppleEvents。macOS 同类工具几乎必须走 **Developer ID + Hardened Runtime + Notarization + Sparkle** 路线。
2. **TCC 权限引导与优雅降级**：`Accessibility`、`Automation`、`Screen Recording` 各自对应不同的系统设置深链（`x-apple.systempreferences:com.apple.preference.security?Privacy_...`）。必须设计清晰的分步 Onboarding 引导，且在某项权限被拒时优雅降级（例如无 Automation 权限时仅记录浏览器 App 时长而非崩溃或弹窗死循环）。
3. **跨进程 AX 与 AppleScript 阻塞采集线程**：当目标应用（如卡死的浏览器或大型 IDE）主线程未响应时，同步调用 `AXUIElementCopyAttributeValue` 或执行 `NSAppleScript` 极易卡死整个采集循环。**必须设置严格超时（如 200ms~500ms）并在独立后台串行/并发队列异步执行**，超时即降级或跳过该帧。
4. **SQLite 写入放大与敏感信息脱敏**：切忌每秒直接 `INSERT` 数据库——既耗电又导致磁盘写入放大，必须在内存中完成相邻同状态合并；同时在采集层第一时间识别密码管理器（如 1Password/Bitwarden）与无痕浏览窗口并剥离敏感标题，避免隐私泄露进本地历史库。
5. **非官方系统库 `knowledgeC.db` 的版本漂移风险**：依赖 `CoreDuet` (`knowledgeC.db`) 导入 iOS Screen Time 属于巧妙的「系统借道」，但 Apple 随时可能在未来的 macOS 大版本中调整其表结构（如 `ZOBJECT` 字段变更）或收紧 TCC 访问策略。代码中必须对其解析做**强容错与版本探测降级**，切勿将其作为唯一强依赖主链路。
