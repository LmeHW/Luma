<div align="center">
  <img src="docs/assets/luma.png" width="104" alt="Luma">
  <h1>Luma</h1>
  <p><strong>把 Notion 里的下一件事，放在 Mac 桌面上。</strong></p>
  <p>展开安排今天，收起专注眼前。</p>
  <p><a href="docs/setup.md"><strong>安装与连接 Notion</strong></a>　·　<a href="#mini">体验 Mini</a>　·　<a href="README.en.md">English</a></p>
  <sub>Apple silicon　 / 　macOS 15+　 / 　MIT</sub>
</div>

<br>

## 安排今天，回看足迹

打开「城市漫游指南」，把「选出封面照片」加入今天。回到待办，项目名和优先级就在标题旁。点一下圆圈，Notion 里的同一条任务也会更新。

打开「足迹」，看近七天的完成节奏和过去几个月的活动热图。切到「体重」，沿着曲线回看最近 30 天的变化。

<p align="center">
  <img src="docs/assets/luma-main.gif" width="410" alt="展开城市漫游指南项目，将选出封面照片加入今天，勾选完成后打开足迹热图和体重趋势">
</p>

<a id="mini"></a>

## Mini · 专注一件事，随手记下灵感

在任务菜单里选择「在胶囊中专注」。切回修图软件，桌面上只留一条提醒。选好封面后，Mini 会优先接上同一项目里的「校对街区地图」。

<p align="center">
  <img src="docs/assets/luma-mini.gif" width="460" alt="Mini 切换到选出封面照片，勾选后出现撤销按钮，接力校对街区地图，再拖入两段文字分别创建今天待办和本机备忘">
</p>

选中文字或网页链接，拖到胶囊上，松手的位置决定它的去处。

| 拖到左边 · 今天待办 | 拖到右边 · 本机备忘 |
| --- | --- |
| 「预约摄影棚」加入今天，同步到 Notion。 | 「封面用暖色调」先留在 Mac 上，之后可以转成待办。 |

> 两段动画使用示例数据和 Luma 的 SwiftUI 组件渲染。部分系统控件和过渡效果经过简化。

## 任务之外

- **随手写下细节**　打开任务，用 Markdown 继续写提纲、清单和备注。编辑与阅读共用一个视图。
- **找回过去的任务**　点选热图上的任意一天，直接回到当天的任务列表。
- **接入已有工作区**　直接连接 Notion API，复用已有数据库。集成密钥保存在 macOS 钥匙串中。

## 开始使用

当前版本从源码构建，适配特定的 Life OS 数据库结构。请先核对字段和关联关系，再连接自己的工作区。

**[查看安装步骤与数据库要求 →](docs/setup.md)**

---

基于 [klosexf/WidgetToDo](https://github.com/klosexf/WidgetToDo) 开发。感谢原作者与贡献者。 · [MIT 许可证](LICENSE)
