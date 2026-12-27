# 走走 · AI 接手指南

走走是面向全球使用的 iOS 运动路线规划与导航 App，支持步行、跑步和骑行。项目使用 SwiftUI，目标为 iOS 26+。仓库维护一个 App、一条发布线。

## 从哪里开始

- **运行 App**时，按 [README](README.md) 打开 `ZouZou.xcodeproj`、配置签名并安装到 iPhone。
- **查源码、状态归属和现有测试**时，先看[架构速查表](docs/ARCHITECTURE.md#架构速查表)。讨论产品行为时沿用 [GLOSSARY](GLOSSARY.md) 的术语，变更既有决策前查相关 [ADR](docs/adr/)；决策的阅读和更新方式见[领域文档约定](docs/agents/domain.md)。
- **接需求或分诊**时，以 [GitHub Issues](docs/agents/issue-tracker.md) 为规格和工单入口，按[分诊标签](docs/agents/triage-labels.md)更新状态。`.scratch/` 和旧设计稿供历史查阅；用 Issue 或 PR 记录可供其他 IDE 核对的进展。

## 产品边界

- 底图、地点搜索、逆地理编码和算路统一用 Apple MapKit。步行和跑步请求步行路线，骑行请求骑行路线。按请求方式展示路线，实际可骑性需要实地核验。服务失败时反馈错误。地图加载独立于账号和分享。接入见 [MapKit 说明](docs/mapkit-setup.md)，选型见 [ADR-0002](docs/adr/0002-apple-mapkit-only.md)。
- 影响地图、搜索或路线服务时，按 [MapKit 真机回归清单](docs/mapkit-validation.md)在 iPhone 上验证受影响地区的实际流程。模拟器和独立验证页用于辅助排查。

## 开工、验证与交接

由 agent 执行 Git 操作。变更超出任务范围时先确认，需要需求方决定时用中文说明影响和选项。具体命令见 [Git 工作流](docs/agents/git-workflow.md)。仓库协作以本节为准，发现其他说明有冲突时指出差异。

1. **开工。** 用 `git status --short --branch` 核对目录、分支及改动。仅在未配置 `core.hooksPath` 时运行 `git config --local core.hooksPath .githooks`。执行 `git fetch origin --prune`。`main` 是唯一干线，新任务（含无需 Issue 的小需求）从最新 `origin/main` 在独立工作目录开一条短分支。领取 Issue 前先确认无 `in-progress` 标签及关联 Open PR，认领时即刻切换标签为 `in-progress` 占位。接手已有任务时沿用其分支，一次只由一方编辑；遇到草稿或分叉则保留现状并说明，仅在目录干净且只落后时快进。
2. **验证。** App 代码、依赖或构建配置变更必须先在 Mac 上通过本地构建及单元测试，再开 PR（含草稿）。使用带 iOS 26 SDK 的 Xcode，先用 `xcodebuild -project ZouZou.xcodeproj -scheme ZouZou -showdestinations` 查看可用目标。以下命令以已安装的 iPhone 17 模拟器为例；按本机目标替换设备名或 ID。多开 Agent 并行验证时，为各 worktree 指定独立 `-derivedDataPath` 与不同模拟器 UDID（或串行跑测试）。纯文档改动检查文档差异与链接即可。分支检查及 Actions 暂停期间的处理见 [Git 工作流](docs/agents/git-workflow.md#main-的合并门禁)。

   ```sh
   xcodebuild test -project ZouZou.xcodeproj -scheme ZouZou -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ZouZouTests CODE_SIGNING_ALLOWED=NO
   ```

3. **提交和推送。** 按路径仅暂存本任务文件。推送前 `git fetch origin` 并用 `git merge-tree --write-tree --name-only origin/main HEAD` 检查冲突。遇到冲突时列出文件和两边改动，请需求方决定保留哪边或合并两边，再将 `origin/main` 合入任务分支并重跑适用检查。保护草稿和提交历史，禁止 `git reset --hard` 和强推。
4. **交接。** 由有写权限的任务编辑方推当前分支。远端提交号必须与本机一致。推送或核对失败时说明阻塞。适用的真机验收可在推送后进行，先标记「待真机验收」。
5. **开 PR。** 创建或更新指向 `main` 的 PR，按 [PR 模板](.github/pull_request_template.md)记录分支、已推送提交号、验证对应的提交号及结果、待验证项和下一步。有关联 Issue 时每条独占一行 `Closes #N`，无需 Issue 的小需求可直接省略。标题类型见 [Git 工作流](docs/agents/git-workflow.md#推送交接与开-pr)。

## 合并、回滚与发布

- **合并。** 等必需检查通过、适用的真机验收完成，并取得三球对当前 PR 最新提交的明确批准，再 squash 合入 `main`。跳过真机验收须经三球明确同意。合入后确认 PR 状态为 `MERGED` 并执行 `git fetch origin --prune`；只提示可收尾的工作目录，本地分支及工作目录留给使用者清理。
- **回滚。** 从最新 `origin/main` 创建 `revert/<PR 编号>`，用 `git revert` 提交新改动，以 `fix: 回滚 #<PR 编号> <摘要>` 提交常规 PR。
- **发布。** TestFlight 和正式发布各由明确指令触发。只有维护者发起的 `release/<version>` PR 更新版本字段，标题用 `release:`。发版前核对 Actions 状态，合并后的 tag 与 GitHub Release 步骤见[发版流程](docs/agents/git-workflow.md#发版)。
