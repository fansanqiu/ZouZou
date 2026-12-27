# 多 Worktree 真机快速构建与安装指南

在并行使用多个 Git worktree 开发时，可以通过仓库内脚本 `scripts/install-device.sh`，在任意 worktree 的终端内一键完成真机 Debug 构建并安装到已配对的 iPhone，用于合入 `main` 前的真机验收。

## 设计原则与安全边界

- **脚本入库、参数不入库**：构建安装脚本随仓库版本管理；iPhone UDID、Apple Developer Team ID 与个人临时 Bundle Identifier 仅保存在仓库根目录的本机配置文件 `.zouzou-install.env` 中，该文件已加入 [`.gitignore`](../.gitignore)，不提交到 Git 仓库。
- **多 worktree 共用一份参数**：脚本依次在当前 worktree 根目录、主 worktree 根目录、脚本所在仓库根目录查找 `.zouzou-install.env`，只需在主仓库根目录放一份即可在任意 worktree 生效；也可用环境变量 `ZOUZOU_INSTALL_ENV` 指定其他路径。
- **不污染工作树**：构建缓存与产物输出至当前 worktree 的 `.derived/quick-install`，该路径命中 [`.gitignore`](../.gitignore) 中的 `.derived/`，运行后 `git status` 保持干净。
- **无线优先、有线回退**：优先通过同一局域网下的无线通道安装；无线不可用或传输失败时自动检测数据线（USB）并回退；两种通道均不可用时直接输出明确原因。

## 日常用法

在任意走走仓库或 worktree 目录下直接执行：

```sh
./scripts/install-device.sh
```

如需从其他目录指定目标 worktree：

```sh
./scripts/install-device.sh /path/to/your/worktree
```

也可以把脚本软链为全局命令 `zouzou-install`，之后在任意 worktree 内直接执行：

```sh
mkdir -p ~/.local/bin
ln -sf /path/to/ZouZou/scripts/install-device.sh ~/.local/bin/zouzou-install
```

（确保 `~/.local/bin` 已加入 `PATH`。）

## 执行流程

1. **定位 worktree**：未传路径参数时，通过 `git rev-parse --show-toplevel` 自动锁定当前所在的 worktree 根目录，并校验 `ZouZou.xcodeproj` 存在。
2. **读取本机参数**：按顺序查找 `.zouzou-install.env` 并读取 `UDID`、`TEAM`、`BID`；文件缺失或字段为空时提示初始化方式。
3. **前置设备检测**：调用 `xcrun devicectl list devices --json-output -` 检查目标 iPhone 的配对状态、开发者模式和连接通道（`localNetwork` 无线 / `wired` 数据线）；若设备完全不可达则提前报错，避免浪费编译时间。
4. **真机构建**：使用本机参数文件中的签名配置执行 `xcodebuild`（Debug，`generic/platform=iOS`，`-allowProvisioningUpdates`），日志写入 `/tmp/zouzou-install-build.log`。
5. **自动选择通道安装**：
   - 检测到 `localNetwork` 可用时，先执行无线安装（单次超时 90 秒）；
   - 无线安装失败后重新查询设备状态，若检测到 `wired` 可用则自动通过数据线重试；
   - 直接检测到 `wired` 可用时，通过数据线安装；
   - 安装失败时输出 `/tmp/zouzou-install-deploy.log` 的最后 20 行错误摘要。
6. **自动启动**：安装成功后通过 `xcrun devicectl device process launch` 自动拉起 App。

## 本机初始化（新电脑或更换设备）

1. **查看目标 iPhone 的 UDID**（先用数据线连接一次并信任此电脑）：

   ```sh
   xcrun devicectl list devices
   ```

2. **在主仓库根目录创建本机参数文件**（不入库），填写本机专有参数：

   ```sh
   cp scripts/install-device.env.example .zouzou-install.env
   ```

   - `UDID`：目标 iPhone 的 UDID
   - `TEAM`：个人 Apple Developer Team ID
   - `BID`：个人真机调试用 Bundle Identifier（确保在所属 Team 下唯一）

3. **确认脚本可执行**（仓库已保留可执行位；如丢失可恢复）：

   ```sh
   chmod +x scripts/install-device.sh
   ```

4. **（可选）安装全局命令**：

   ```sh
   mkdir -p ~/.local/bin
   ln -sf "$(git rev-parse --show-toplevel)/scripts/install-device.sh" ~/.local/bin/zouzou-install
   command -v zouzou-install
   ```

## 常见报错与排查

| 提示信息 | 常见原因 | 处理方式 |
| --- | --- | --- |
| `未找到本机安装参数文件 .zouzou-install.env` | 尚未初始化本机参数 | 在主仓库根目录执行 `cp scripts/install-device.env.example .zouzou-install.env` 并填写 |
| `参数文件 … 缺少 UDID / TEAM / BID` | 参数文件对应字段为空 | 补全对应字段后重试 |
| `当前目录不是走走项目或有效 worktree` | 不在走走仓库目录内运行且未传路径 | `cd` 进入目标 worktree 后重试，或手动传入路径参数 |
| `未找到目标 iPhone` | 手机未在同一 Wi-Fi 且未插数据线，或 UDID 填错 | 插上数据线解锁手机，并用 `xcrun devicectl list devices` 核对 UDID |
| `设备未配对` | 尚未信任当前 Mac | 用数据线连接 Mac，在手机弹窗中点击「信任此电脑」 |
| `设备未开启开发者模式` | iOS 开发者模式关闭 | 前往 iPhone「设置 → 隐私与安全性 → 开发者模式」开启并重启 |
| `无线与数据线通道均不可用` | 手机锁屏休眠、网络隔离或数据线松动 | 解锁手机并确认与 Mac 处于同一 Wi-Fi，或直接插上数据线重试 |
| `构建失败` | 代码编译报错或签名配置失效 | 查看终端末尾 30 行输出或完整日志 `/tmp/zouzou-install-build.log` |
| `无线安装失败 / 数据线安装失败` | 传输超时、存储空间不足或签名受限 | 查看 `/tmp/zouzou-install-deploy.log`，必要时改用数据线重试 |
