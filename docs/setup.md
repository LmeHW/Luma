# 在 Mac 上运行 Luma

当前构建脚本面向 Apple 芯片，最低系统版本为 macOS 15。请安装 Python 3、Swift 和带 macOS 26 SDK 的 Xcode 或 Command Line Tools。原生玻璃效果需要 macOS 26。

## 1. 核对 Notion 结构

使用现有数据库。字段名称区分大小写，尤其注意体重表里的小写 `date`。

| 数据库 | 字段与类型 |
| --- | --- |
| Tasks | `Name` 标题、`Date` 日期、`Done` 复选框、`Priority` 单选（High / Medium / Low），以及指向 Projects 的关联字段 |
| Projects | `Name` 标题、`Date` 日期、`Progress Bar` 汇总（0 到 1 的数值） |
| Weight Tracker 的 Record | `Tracker` 标题、`date` 日期、`Weight` 数字（kg） |

在 [Notion 集成管理](https://www.notion.so/profile/integrations) 中给自己的集成开启读取、更新和插入内容权限。将集成连接到三张原始数据库。首次使用建议先在测试工作区验证，应用会将逾期未完成任务顺延到今天。

## 2. 填写本机配置

在仓库根目录执行以下命令，已有配置会保留。

```sh
cp -n LifeOS.example.json LifeOS.local.json
```

用自己的标识替换示例 UUID。数据库 ID 与数据源 ID 不同，请勿填写视图 ID。

| 键 | 所需标识 |
| --- | --- |
| `tasksDatabase`、`projectsDatabase` | Tasks、Projects 数据库 ID |
| `tasks`、`projects`、`weights` | Tasks、Projects、Record 各自的数据源 ID |

`LifeOS.local.json` 已被 Git 忽略。这里仅放标识，不填 Token。构建时标识会复制到应用资源中，请勿公开分发包含私人配置的构建产物。

## 3. 构建并启动

```sh
python3 scripts/build-local.py
open .build-local/artifacts/Luma.app
```

在 Luma 设置中输入集成 Token，保存后同步。Token 保存在当前用户的 macOS 钥匙串。修改 JSON 后需要重新构建。直接打开 Xcode 工程不会执行上述配置复制步骤。

## 开发与验证

本地测试使用模拟接口。部分测试脚本依赖 Command Line Tools 下的 macOS 26.5 SDK。先执行构建，再运行以下命令。

```sh
python3 scripts/test-local.py
python3 scripts/test-project-workflow.py
python3 scripts/test-task-completion.py
```

仓库已包含编辑器资源。仅修改富文本编辑器时需要在 `EditorKit` 中运行 `npm install` 和 `npm run build`。
