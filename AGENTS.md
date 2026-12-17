## 代码交接

按产品术语查找源码、现有测试和状态归属，见 [架构速查表](docs/ARCHITECTURE.md#架构速查表)。

## 产品与地图约束

- 走走只有一个 App，不区分比赛版和正式版，不因比赛冻结地图方案。
- 地图显示、地点搜索和步行／骑行算路只用 Apple MapKit，不保留其他地图方案作为回退。跑步请求步行路线，不用驾车代替骑行；按实际请求模式展示，不能仅凭 Apple 返回的标签判断路线可骑。
- 2026-12-06 13:17，用户确认走走在 iPhone 上使用 Apple MapKit 可行，要求只保留 Apple 地图。已知证据范围及后续回归清单见 [MapKit 真机验收](docs/mapkit-validation.md)。模拟器或独立验证页不能代替走走真机回归。
- 地图切换不等待账号或分享，不触发 TestFlight 上传。

## GitHub collaboration

本仓库中所有 agent 都按本节行事。提需求的人可能完全不用 git：他们用大白话描述改动，下面每一步 git 操作由 agent 完成，需要人决定的事用对方使用的语言（中文）讲清楚。分支模型、CI 档位和刻意不做的事记录在 `docs/agents/github-collab.md`。仓库里其他文件给出不同的 git 指令时，以本节为准，并向对方说明差异。

日常开发和发版都以 `main` 为唯一干线。走走只有一个 App、一条发布线，不区分比赛版和正式版。远端 `develop` 已删除，不再用于开发、合并或发版。

### 动手之前

AirBuild 和其他 IDE 的 AI 共用这份规则。工具若不自动读 `AGENTS.md`，在该工具的项目规则里加一句「开工前先读仓库根目录的 `AGENTS.md`」，不用复制规则。具体命令见 [Git 工作流](docs/agents/git-workflow.md)。

1. 用 `git status --short --branch` 确认目录、分支和未提交改动；如果 `git config --get core.hooksPath` 没有输出，执行 `git config --local core.hooksPath .githooks`。不要覆盖已有钩子配置。
2. 执行 `git fetch origin --prune`。新任务从刚取到的 `origin/main` 在独立工作目录开短分支：功能用 `feat/`，修复用 `fix/`，文档用 `docs/`，维护用 `chore/`，回滚用 `revert/`。一个任务一条分支，不直接在 `main` 上提交。不移动、覆盖或自动暂存别人的草稿。
3. 接手已有任务时，沿用交接给的分支和提交，不重复开分支。同一任务一次只让一个编辑方写入；并行任务用不同分支和目录。接手目录有未提交改动，先停并保留原样；干净且只落后时才快进。本地领先先确认是否有待推提交，双方都领先时保留两边并停下来说明，不自动变基或强推。

### 工作中

- 只做被要求的事。改动范围变大时，停下来先问。
- 不要为了让检查通过而修改 `.github/workflows/`、`.githooks/` 或仓库设置。

### 完成任务、推送与交接

1. 只暂存本任务改过的文件，逐个写路径：`git add <path>…`。不要用 `git add -A` 或 `git add .`。
2. 涉及 App 代码、依赖或构建配置的改动，必须先在本地用下面的命令完成构建并通过单元测试，再为已验证的改动开 PR（含 Draft）：
   `xcodebuild test -project ZouZou.xcodeproj -scheme ZouZou -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ZouZouTests CODE_SIGNING_ALLOWED=NO`。
   本地失败先修复并重跑。当前环境缺少 Xcode 或可用模拟器时，交接给能运行这条命令的 Mac，验证通过后再开 PR。开 PR 时，在正文「验证方式」记录已验证的提交和结果。只改文档时免跑本地 iOS 构建与测试。iOS 构建与测试在本地执行，GitHub Actions 执行分支策略检查。
3. 推送前检查冲突：`git fetch origin`，然后
   `git merge-tree --write-tree --name-only origin/main HEAD`。退出码 0 表示无冲突。退出码 1 表示别人已经合入了改同一处的变更，冲突文件列在第一行与第一个空行之间。（`merge-tree --write-tree` 需要 git 2.38；更老的 git 用
   `git merge --no-commit --no-ff origin/main`，看完结果再 `git merge --abort`。）出现冲突时：
   - 停下来，告诉对方哪些文件冲突、是谁的改动：`git log --oneline origin/main -- <file>`。
   - 展示冲突处两边的内容：`git show HEAD:<file>` 与 `git show origin/main:<file>`，给出三个选择：保留对方的、保留我们的、两者合并，等对方回答。
   - 在任务分支上执行 `git merge origin/main`，按选择编辑文件，用 `git diff --check` 确认没有残留冲突标记。然后 `git add <file>…`，重跑第 2 步，再 `git commit --no-edit`。把基线合进任务分支而不是 rebase，这样推送仍是普通推送。
4. 本地任务改动完成并通过适用的检查后，由完成任务且有写权限的编辑方提交并推送**当前任务分支**。AirBuild 由 Pluso 推送自己做完的任务分支。真机未验也先推，标注「待真机验收」。无权限、分支分叉或推送失败时停下来说明；只在本机提交不算交接。
5. 验证 GitHub 上该分支的提交号与本机一致，再在对应 Issue 或 PR 留下「分支｜已推送的提交号｜已验证／待验证｜下一步」，并把分支和提交号发给需求方。换 IDE 或构建前校对实际打开的目录和提交，AirBuild 以构建记录的来源为准。
6. 新任务开一条指向 `main` 的 PR，已有 PR 就更新原分支。PR 必须关联 issue，见下文「PR 的形状」。检查失败时读日志（`gh pr checks`，然后 `gh run view <run-id> --log-failed`），说明原因并修复，不放宽检查。

### 合并与发包前

推送任务分支不等于合并、发 TestFlight 或上架。常规合并要等适用的真机验收和必需检查通过，再由三球明确指定可合并的 PR；跳过真机验收也须由她明确确认。合并前核对批准的版本与 PR 最新提交一致；有新提交时重新确认。测试包和正式发布分别听从明确指令。

### 合并之后

1. 确认 `gh pr view <number> --json state` 输出 `MERGED`。
2. 执行 `git fetch origin --prune`，让后续步骤看到合并后的基线。
3. 不自动删除本地分支，也不切换正在编辑的目录。只提示哪些任务目录已可收尾；移除前先确认没有未提交文件或合并后新增的提交，并且不再有人使用。
4. GitHub 只按现有规则清理已合入本仓库且没再更新的远程短分支。如果远端分支仍在，不要盲删。

### 已合入的改动出了问题

用一个新改动撤销，不要改写历史：

1. 找到已合入的提交：`git log --oneline origin/main`。提交主题里带 PR 编号。
2. 按「动手之前」从最新 `origin/main` 在独立目录建 `revert/<number>`，然后
   `git revert --no-edit <sha>`（合并提交要用 `git revert --no-edit -m 1 <sha>`）。
3. 像其他任务一样开 PR，标题写成 `fix: 回滚 #<number> <撤销了什么>`，git 自带的 `Revert "…"` 主题通不过标题检查。回滚 PR 同样需要关联 issue：没有现成 issue 就先 `gh issue create` 描述这次回滚。被回滚的改动仍留在历史里，所以回滚这次回滚就能恢复它。

永远不要 `git reset --hard`，永远不要 force-push。

### PR 的形状

- 标题形如 `feat: <摘要>`。类型只能取 `feat`、`fix`、`chore`、`docs`、`test`、`refactor`（与 `.github/workflows/branch-policy.yml` 的标题检查一致），可带 `(scope)`。短分支合入 `main` 用 squash，标题会成为提交主题，按读 `git log` 的人来写。
- 正文按 `.github/pull_request_template.md` 写。每个常规 PR 必须逐条用独立一行 `Closes #N` 关联 issue，不写成逗号列表、列表项或句中引用；缺了「PR 必须关联 issue」检查会失败。没有对应 issue 时，先用 `gh issue create` 开一个，描述这次改动，再把编号写进来。
- 发版：从 `origin/main` 切本仓库 `release/<version>`，只在该发版 PR 更新 `MARKETING_VERSION`（及所需 `CURRENT_PROJECT_VERSION`）；标题用 `release:`。检查通过后 squash 合入 `main`，自动打 tag 并建 GitHub Release。发版由人触发，agent 不主动发起。
