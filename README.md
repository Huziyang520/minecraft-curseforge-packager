# CurseForge 整合包打包工具

把**任意 Minecraft 实例目录**里的整合包，一键打包成 **CurseForge 可发布的整合包**（`manifest.json` + `overrides/` 的 zip）。

适用 PCL / HMCL / Prism Launcher / ATLauncher / 原版 `.minecraft` 等**任何**带 `mods` 目录的实例，不绑定某个启动器。

常见启动器只能导出 Modrinth 格式（`.mrpack`），对 CurseForge 是「只进不出」。这个工具补上了导出的那一半：扫描 `mods` → 算 CurseForge 指纹 → 查 projectID/fileID → 生成 `manifest.json` → 打包。

---

## ⚠️ 先说隐私

1. **`config.json` 里存着你的 CurseForge API Key，它等同于你的账号凭据。**
   不要提交到 git、不要截图、不要发给任何人。本仓库已用 `.gitignore` 忽略它。
2. 本工具**不内置任何 API Key**。首次运行会提示你粘贴自己的 Key，只保存在你本机的 `config.json`。
3. 打包产物里的 `overrides\mods` 会**以文件形式分发** mod，需要原作者许可证允许再分发，否则可能被 CurseForge 审核拒绝。
4. 上传前请自己检查 zip 内容，别把存档、小地图数据、服务器地址等个人文件打进去。

---

## 功能

- **双击即用**：`制作CurseForge整合包.cmd` 自动调用 PowerShell 7
- **自动识别加载器**：Forge / NeoForge / Fabric / Quilt；优先读版本 json，回退 `PCL\Setup.ini`（仅 PCL 实例有）
- **不绑定启动器**：PCL / HMCL / Prism / ATLauncher / 原版 `.minecraft` 都能用
- **指纹识别 mod**：MurmurHash2（seed=1，剔除 `\t \n \r 空格`），与 CurseForge 官方算法逐字节一致
- **只写 ID 不重复打包**：命中 CurseForge 的 mod 只写 `projectID` / `fileID`，由 CF 下载
- **目录 / 文件勾选**：列出所有可打包的顶层目录**和顶层文件**（`options.txt`、`servers.dat` 等）及大小
- **多编号批量切换**：一次输入多个编号，空格或逗号分隔，如 `2 3 4`
- **未命中自动兜底**：CF 未收录 / 已下架的 mod 原文件放进 `overrides\mods\` 并逐条警告
- **状态校验**：过滤未过审项目（status≠4）、已下架文件（isAvailable=false）
- **fileID 去重**
- **安全默认**：`saves`、小地图数据、截图、日志、`usercache.json` 等默认不勾选
- **配置记忆**：作者 / 版本 / 输出路径 / 上次勾选下次自动带出
- **非交互模式**：`-Author -Version -PackName -Folders -Output -Yes`
- **只读实例**：全程不修改你的游戏文件

---

## 环境要求

- Windows
- **PowerShell 7**（`pwsh`）：https://github.com/PowerShell/PowerShell/releases
  - 脚本用 `Add-Type` 编译 C# 做哈希，Windows 自带的 5.1 不行
  - 验证：打开终端输入 `pwsh -v`，能显示 `PowerShell 7.x` 即可

---

## 快速开始

1. 下载本仓库（Code → Download ZIP，或 `git clone`）
2. 把 `制作CurseForge整合包.ps1`、`制作CurseForge整合包.cmd` 复制到**实例的游戏目录**（与 `mods` 同级），例如：
   ```
   实例目录\
   ├─ mods\
   ├─ 制作CurseForge整合包.cmd   ← 双击这个
   └─ 制作CurseForge整合包.ps1
   ```
   常见位置：
   - PCL（开版本隔离）：`.minecraft\versions\<实例名>\`
   - HMCL：`.minecraft\versions\<实例名>\`（或实例的 `.minecraft`）
   - Prism / MultiMC：`instances\<实例名>\.minecraft\`
   - 原版 / 未隔离：`.minecraft\`
3. 双击 `制作CurseForge整合包.cmd`
4. 首次运行会让你粘贴 API Key（见下一节）
5. 在菜单里填作者 / 版本号 / 名称，勾选要打包的文件夹，选 `[6]` 打包
6. 得到 `名称 版本.zip` → CurseForge → 你的项目 → Files → Upload File

> 脚本会自己在版本目录生成 `config.json`。也可以把仓库里的 `config.example.json` 改名成 `config.json` 预填。

---

## 获取 CurseForge API Key

免费，大约 1 分钟：

1. 打开 **https://console.curseforge.com**
2. 用 CurseForge / Overwolf 账号登录（没有就注册）
3. 左侧菜单进 **API Keys**，点 **Create API Key**
4. 复制生成的 Key —— 形如 `$2a$10$xxxxxxxx...`，约 60 个字符
5. 回到脚本，粘贴进去回车即可（脚本会先校验一次再保存）

**常见坑：**

- `gradle.properties` 里那种 `curseforge_api_key = xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`（36 位 UUID）是**旧版上传 token**，调不了 Core API，别拿它当 API Key
- Key 失效或被限流会返回 401/403，脚本会提示你重新粘贴
- Key 只能你自己用，泄露等于把账号交出去

---

## 使用教程

### 主菜单

```
===== 整合包信息 =====
  [1] 作者   : ...
  [2] 版本号 : 1.0.0
  [3] 名称   : ...
  [4] 选择要打包的文件夹
  [5] 预览 manifest.json
  [6] 开始打包
  [0] 退出
```

- `[1] [2] [3]` 直接回车保留当前值
- `[5]` 会打印即将写入的完整 `manifest.json`，确认无误再打包
- `[6]` 之后会让你确认输出路径（直接回车用默认）

### 选择目录 / 文件（`[4]`）

```
 1) [√] [Dir]  config                        257 KB
 2) [√] [Dir]  kubejs                        3 KB
 ...
13) [√] [File] options.txt                   11 KB
14) [ ] [File] usercache.json                217 B
```

- 输入编号切换勾选，**可以一次输入多个**：`2 3 4`、`1,5`、`2，3` 都行
- `A` 全选 / `N` 全不选 / `C` 确认返回

**默认勾选**：`config`、`defaultconfigs`、`kubejs`、`resourcepacks`、`shaderpacks`、`options.txt` 等。

**默认不勾选**（个人数据）：`saves`、`xaero*`（小地图）、`screenshots`、`local`、`usercache.json`、`usernamecache.json`、`servers.dat`、`rhino.local.properties` 等。

**自动排除**（不会出现在列表）：版本 json/jar、脚本自身、`config*.json`、`.cache`、`.mixin.out`、`*-natives`、`crash-reports`、`logs`、输出 `*.zip`。

---

## 命令行参数

```powershell
pwsh -File .\制作CurseForge整合包.ps1 -Author "作者" -Version "1.0.0" -PackName "MyPack" -Yes
pwsh -File .\制作CurseForge整合包.ps1 -Folders config,kubejs,options.txt -Output "D:\out.zip"
pwsh -File .\制作CurseForge整合包.ps1 -ApiKey "$2a$10$..." -Yes
```

| 参数 | 说明 |
|---|---|
| `-Author` | 作者 |
| `-Version` | 版本号 |
| `-PackName` | 整合包名称 |
| `-Output` | 输出 zip 路径 |
| `-Folders` | 要打包的目录 / 文件名，逗号分隔 |
| `-ApiKey` | 临时指定 API Key（**不写入 config.json**） |
| `-Yes` | 非交互，全部用默认值 |

---

## 配置文件 `config.json`

首次运行自动生成，**已被 `.gitignore` 忽略**。

| 字段 | 说明 |
|---|---|
| `apiKey` | 你的 CurseForge Core API Key |
| `author` / `packName` / `version` | 上次填写的值，下次自动带出 |
| `lastOutput` | 上次输出路径 |
| `lastFolders` | 上次勾选的目录 / 文件 |

仓库里的 `config.example.json` 是空模板，复制改名即可。

> 为什么是 `.json` 不是 `.js`：脚本是 PowerShell，原生能读 JSON；`.js` 需要额外 JS 引擎才能解析，反而多一层依赖。

---

## 工作原理

1. 从版本 json（或 `PCL\Setup.ini`，仅 PCL 实例有）读出 **Minecraft 版本 + 加载器版本**
2. 对 `mods\*.jar` 逐个计算 CurseForge 指纹：去掉 `\t \n \r 空格` 字节后做 MurmurHash2（seed=1）
3. `POST https://api.curseforge.com/v1/fingerprints/432` 换取 `projectID` / `fileID`
4. `POST /v1/mods` 校验项目状态，剔除未过审 / 已下架
5. 生成 `manifest.json`（`manifestType: minecraftModpack`、`overrides: overrides`）
6. 勾选的目录 → `overrides\<目录>\...`，勾选的顶层文件 → `overrides\<文件名>`
7. 流式写入 zip，不产生临时副本

加载器 id 的写法：`forge-47.4.28`、`fabric-0.15.11`、`quilt-0.23.1`、`neoforge-20.4.237`（1.20.1 的 NeoForge 需要 `neoforge-1.20.1-<ver>`）。写错会导致整包装不上。

---

## 常见问题

**Q：提示「没有可用的 CurseForge API Key」**
A：按上面的教程申请一个，首次运行粘贴即可。

**Q：报 401 / 403**
A：Key 无效、过期或被限流。删掉 `config.json` 里的 `apiKey` 重跑，或去控制台重新生成。

**Q：双击没反应 / 闪退**
A：需要 PowerShell 7。装好后在终端跑 `pwsh -v` 确认；也可以手动执行：
```
pwsh -NoProfile -ExecutionPolicy Bypass -File .\制作CurseForge整合包.ps1
```

**Q：`options.txt` 没出现在列表里**
A：它只在实例目录**确实存在**时才列出。开版本隔离时它通常在 `versions\<实例名>\options.txt`，未隔离时在 `.minecraft\options.txt`。

**Q：某个 mod 显示「未收录」**
A：说明 CurseForge 指纹库里没有这个 jar（自己改过、或作者没传 CF）。它会被放进 `overrides\mods\` 随包分发。

**Q：我这个启动器能用吗**
A：只要实例目录下有 `mods\`，且能找到版本 json（或 PCL 的 `PCL\Setup.ini`），就能用。Prism / HMCL / ATLauncher / 原版都可以。

---

## 已知限制

- zip 内只含 `manifest.json`、`modlist.html`、`overrides\`；**空文件夹不会写入**
- 只处理 `.jar` / `.litemod`；`.jar.disabled` 会跳过
- 版本 json 与 `PCL\Setup.ini` 都读不到加载器时直接报错退出
- 不做 Modrinth 导出（多数启动器自带）
- 不校验 mod 之间的依赖关系（CurseForge 上传时会检查）

---

## License

MIT
