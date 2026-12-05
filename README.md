# Luma

> 一款基于 macOS 原生 SwiftUI + AppKit 打造的桌面悬浮效率小组件，深度集成 Notion，支持液态玻璃（Liquid Glass）视觉、本地优先无感同步、Tiptap 所见即所得富文本正文、足迹热点图与体重趋势曲线。

<p align="center">
  <img src="docs/assets/luma-demo.gif" alt="Luma 界面动态演示" width="380" />
</p>

---

## 核心特性

### 1. 液态玻璃桌面悬浮体验
- **可调通透质感**：底层结合 macOS 原生 `.glassEffect(.clear)` 液态玻璃与 `NSVisualEffectView`（锁定 `state = .active`，失活回桌面不变色），支持在设置中独立调节 **玻璃模糊度（0%–100%）**、**玻璃底色浓度（0%–85%）** 与 **组件背景透明度（5%–95%）**。
- **去边框轻盈层级**：内层卡片、任务列表与迷你胶囊均采用无边框设计，支持深/浅色模式自适应（白天赤陶铜橙 / 黑天琥珀杏橙）。
- **悬浮迷你胶囊**：可折叠为桌面极简胶囊条，实时展示当日完成进度环，点击随时展开。

### 2. Notion 本地优先缓存与无感同步
- **秒开任务正文**：任务列表加载后后台静默预加载正文，配合 SQLite `task_markdowns` 双态缓存，打开任务编辑**无需等待读取**。
- **自动保存 + 离线队列**：编辑标题、分类或正文时自动防抖落盘本地并入队 `pending_mutations`，点击 `< 返回`、`Esc` 或卡片外空白区域立即返回，网络同步在后台无感重放与自动重试。

### 3. Tiptap 富文本 Markdown 编辑器
- 内嵌本地打包的 Tiptap (`@tiptap/core` + `@tiptap/markdown` + `StarterKit` + `TaskList` + `TableKit`) 编辑器（`EditorKit` -> `WidgetToDo/RichEditor`），支持标题、加粗、斜体、代码块、待办列表、无序/有序列表与 Markdown 快捷输入，同时对 Notion 特殊区块保留原文只读保护。

### 4. 足迹热点图与体重趋势曲线
- **足迹（「足迹」常驻顶部栏）**：
  - 连续打卡脉冲卡 + 本周完成率圆环；
  - 近 7 日节律柱状图；
  - GitHub 风格近 30 周横向滚动热点图（边缘渐隐、支持按「完成数 / 完成率」切换，点击任意方格直达当日任务）。
- **体重趋势曲线（LifeOS 模块）**：
  - 支持 `7天 / 30天 / 全部` 切换，Catmull-Rom 平滑曲线 + 柔光描边 + 渐变光幕；
  - 光标悬停磁吸实时查看历史每日体重与波动。

---

## 本地构建与测试

### 环境要求
- macOS 15.0+（macOS 26+ 支持原生 Liquid Glass 光学效果）
- Swift / Xcode Command Line Tools
- Node.js（仅重新打包 `EditorKit` 前端编辑器时需要）

### 运行本地冒烟测试
```bash
python3 scripts/test-local.py
```

### 本地编译 `Luma.app`
```bash
python3 scripts/build-local.py
# 输出位于 .build-local/artifacts/Luma.app
```

### 重新打包富文本编辑器（可选）
```bash
cd EditorKit
npm install
npm run build
```

---

## 致谢
本项目基于开源项目 [klosexf/WidgetToDo](https://github.com/klosexf/WidgetToDo) 二次开发与深度定制。
