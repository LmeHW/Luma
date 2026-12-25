<div align="center">
  <img src="docs/assets/luma.png" width="104" alt="Luma">
  <h1>Luma</h1>
  <p><strong>把 Notion 里的下一件事，放在 Mac 桌面上。</strong></p>
  <p>展开安排今天，收起专注眼前。</p>
  <p><a href="docs/setup.md"><strong>安装与连接 Notion</strong></a>　·　<a href="#mini">体验 Mini</a>　·　<a href="README.en.md">English</a></p>
  <sub>Apple silicon　 / 　macOS 15+　 / 　MIT</sub>
</div>

<br>

## 从一个项目，选出今天要做的事

打开「城市漫游指南」，把「选出封面照片」加入今天。回到待办，项目名和优先级就在标题旁。点一下圆圈，Notion 里的同一条任务也会更新。

<p align="center">
  <img src="docs/assets/luma-main.gif" width="410" alt="展开城市漫游指南项目，将选出封面照片加入今天，切换到待办并勾选完成">
</p>

<a id="mini"></a>

## 收起窗口，留下一件事

在任务菜单里选择「在胶囊中专注」。切回修图软件，桌面上只留一条提醒。选好封面后，Mini 会优先接上同一项目里的「校对街区地图」。

<p align="center">
  <img src="docs/assets/luma-mini.gif" width="460" alt="Mini 切换到选出封面照片，勾选后出现撤销按钮，随后接上同一项目里的校对街区地图">
</p>

看到值得留住的网页？把链接拖到胶囊左边，加入今天的待办。拖到右边，先存为本机备忘，想做时再转成任务。

> 两段动画使用示例数据和 Luma 的 SwiftUI 组件渲染。部分系统控件和过渡效果经过简化。

## 任务之外

- **随手写下细节**　打开任务，用 Markdown 继续写提纲、清单和备注。编辑与阅读共用一个视图。
- **回看一段时间**　在「足迹」查看完成热图，点选某一天，回到当天的任务列表。
- **接入已有工作区**　直接连接 Notion API，复用已有数据库。集成密钥保存在 macOS 钥匙串中。

## 开始使用

当前版本从源码构建，适配特定的 Life OS 数据库结构。请先核对字段和关联关系，再连接自己的工作区。

**[查看安装步骤与数据库要求 →](docs/setup.md)**

---

基于 [klosexf/WidgetToDo](https://github.com/klosexf/WidgetToDo) 开发。感谢原作者与贡献者。 · [MIT 许可证](LICENSE)
