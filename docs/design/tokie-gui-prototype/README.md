# Tokie GUI prototype

Interactive design prototype of the screens described in [§6 of the implementation plan](../../tokie-implementation-plan.md#6-ui--ux-信息架构与核心界面设计).

Live canvas: https://claude.ai/artifact/D37GBmGvy1YCGztUPoSn6g (private to the owner unless shared)

These files are the canvas source. They need the canvas runtime (`support.js`) to render, so open the live canvas to view or click through them. Opening a file directly in a browser will not render it.

| File | Screen | Plan section |
| --- | --- | --- |
| `Main.dc.html` | Review: four-track timeline (Calendar / Mac activity / Suggested / Time entries) and inspector | §6.1 (1) |
| `Overview.dc.html` | Overview: totals, productivity score, project and daily-trend charts, top apps / domains | §6.1 (2) |
| `Projects.dc.html` | Projects & Rules: project tree, rule builder, live match preview, global exclusions | §6.1 (3) |
| `Reports.dc.html` | Reports & Export: filters, entries table, CSV / JSON / Markdown / PDF / XLSX export | §6.1 (4) |
| `Settings.dc.html` | Settings: permissions health board, tracking, AI keys (BYOK), CLI & MCP | §6.1 (5) |
| `MenuBar.dc.html` | TokieHelper menu-bar popover | §6.2 |
| `Prompts.dc.html` | Idle-return and post-call floating panels | §5.2 |
| `Sidebar.dc.html` | Shared sidebar component used by the main-window screens | — |
| `canvas.json` | Canvas layout (artboard positions and titles) | — |

All data is sample data for a single made-up workday (Dec 8, 2026). The $120/h rate is a placeholder.

## Visual language

- Type: Inter for UI text, JetBrains Mono for times and paths.
- Project colors: Engineering `#3B82F6`, Acme `#F08C00`, Writing `#9C36B5`, Meetings `#0CA678`, Admin `#868E96`, Leisure `#E64980`, Uncategorized `#ADB5BD`.
- Timeline block styles: app activity is a pale tint, suggested blocks have a dashed border, logged time entries are a stronger solid tint, calendar events are a light tint with a thin border, and private windows are gray stripes.
- Status colors always come with a text label: Granted (green), Needs attention (amber), Not granted (red).
