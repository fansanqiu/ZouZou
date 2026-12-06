## 产品与地图约束

- 走走只有一个 App，不区分比赛版和正式版，不因比赛冻结地图方案。
- 地图显示、地点搜索和步行／骑行算路只用 Apple MapKit，不保留其他地图方案作为回退。跑步请求步行路线，不用驾车代替骑行；按实际请求模式展示，不能仅凭 Apple 返回的标签判断路线可骑。
- 2026-12-06 13:17，用户确认走走在 iPhone 上使用 Apple MapKit 可行，要求只保留 Apple 地图。已知证据范围及后续回归清单见 [MapKit 真机验收](docs/mapkit-validation.md)。模拟器或独立验证页不能代替走走真机回归。
- 地图切换不等待账号或分享，不触发 TestFlight 上传。

## GitHub collaboration

本仓库中所有 agent 都按本节行事。提需求的人可能完全不用 git：他们用大白话描述改动，下面每一步 git 操作由 agent 完成，需要人决定的事用对方使用的语言（中文）讲清楚。分支模型、CI 档位和刻意不做的事记录在 `docs/agents/github-collab.md`。仓库里其他文件给出不同的 git 指令时，以本节为准，并向对方说明差异。

日常开发和发版都以 `main` 为唯一干线。走走只有一个 App、一条发布线，不区分比赛版和正式版。远端 `develop` 已删除，不再用于开发、合并或发版。

### 动手之前

1. 如果 `git config core.hooksPath` 没有输出，执行
   `git config core.hooksPath .githooks`。刚克隆的仓库在这一步之前没有推送守卫。
2. 执行 `git fetch origin --prune`。本地的 `main` 不可信：不 fetch，连它落后多少都看不出来。
3. 如果是新任务，而 `git status --porcelain` 列出了改动，这些改动属于别的事。
   告诉对方是哪些文件，然后执行
   `git stash push -u -m "<这些改动像什么>"`，不要丢弃，并说明 `git stash pop` 可以取回。
4. 从远端基线切分支，不要从当前检出的位置切：
   `git switch --no-track -c <type>/<short-slug> origin/main`。`--no-track` 防止新分支把
   `main` 当成上游。`<type>` 取 `feat`、`fix`、`chore`、`docs`（回滚用 `revert`）。一个任务一个分支。
   不要直接在 `main` 或已冻结的 `develop` 上提交。从 `origin/main` 切分支，已经保证起点是最新的，不需要再在本地 `main` 上 `git pull --ff-only`。

### 工作中

- 只做被要求的事。改动范围变大时，停下来先问。
- 不要为了让检查通过而修改 `.github/workflows/`、`.githooks/` 或仓库设置。

### 开 PR 或更新 PR 之前

1. 只暂存本任务改过的文件，逐个写路径：`git add <path>…`。不要用 `git add -A` 或 `git add .`。
2. iOS CI 对每个 ready 的 `main` PR 必跑，验证合并候选。能在本机跑时，先跑 CI 跑的同一条命令：
   `xcodebuild test -project ZouZou.xcodeproj -scheme ZouZou -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ZouZouTests CODE_SIGNING_ALLOWED=NO`。
   跑不了（例如没有 Xcode 或可用的 iOS 模拟器）就在 PR 里写明。只改文档时不必跑。
3. 推送前检查冲突：`git fetch origin`，然后
   `git merge-tree --write-tree --name-only origin/main HEAD`。退出码 0 表示无冲突。退出码 1 表示别人已经合入了改同一处的变更，冲突文件列在第一行与第一个空行之间。（`merge-tree --write-tree` 需要 git 2.38；更老的 git 用
   `git merge --no-commit --no-ff origin/main`，看完结果再 `git merge --abort`。）出现冲突时：
   - 停下来，告诉对方哪些文件冲突、是谁的改动：`git log --oneline origin/main -- <file>`。
   - 展示冲突处两边的内容：`git show HEAD:<file>` 与 `git show origin/main:<file>`，给出三个选择：保留对方的、保留我们的、两者合并，等对方回答。
   - 在任务分支上执行 `git merge origin/main`，按选择编辑文件，用 `git diff --check` 确认没有残留冲突标记。然后 `git add <file>…`，重跑第 2 步，再 `git commit --no-edit`。把基线合进任务分支而不是 rebase，这样推送仍是普通推送。
4. 推送：`git push -u origin HEAD`，然后开 PR：
   `gh pr create --base main --title "<type>: <摘要>" --body-file <file>`，正文先写进该文件。不带 `--title` 和正文时 `gh` 会停下来交互提问。
   PR 必须关联 issue，见下文「PR 的形状」。
5. 检查失败时，读日志（`gh pr checks`，然后 `gh run view <run-id> --log-failed`），用大白话解释失败原因并提出修法。不要放宽检查。

### 合并之后

1. 确认 `gh pr view <number> --json state` 输出 `MERGED`。
2. 执行 `git fetch origin --prune`，让后续步骤看到合并后的基线。
3. `git switch --detach origin/main`，然后 `git branch -D <branch>`。必须用 `-D`：squash 合并后分支自己的提交不会进入基线，`-d` 会拒绝。第 1 步的已合并状态证明没有东西丢失。
4. 已合并的本仓库短分支会自动清理。如果远端分支仍在，不要盲删：它可能已经有新提交或并非短分支。
5. 如果 `git stash list` 里还有开工时存起来的改动，提醒对方，并询问是否用 `git stash pop` 取回。不要 drop。

### 已合入的改动出了问题

用一个新改动撤销，不要改写历史：

1. 找到已合入的提交：`git log --oneline origin/main`。提交主题里带 PR 编号。
2. `git switch --no-track -c revert/<number> origin/main`，然后
   `git revert --no-edit <sha>`（合并提交要用 `git revert --no-edit -m 1 <sha>`）。
3. 像其他任务一样开 PR，标题写成 `fix: 回滚 #<number> <撤销了什么>`，git 自带的 `Revert "…"` 主题通不过标题检查。回滚 PR 同样需要关联 issue：没有现成 issue 就先 `gh issue create` 描述这次回滚。被回滚的改动仍留在历史里，所以回滚这次回滚就能恢复它。

永远不要 `git reset --hard`，永远不要 force-push。

### PR 的形状

- 标题形如 `feat: <摘要>`。类型只能取 `feat`、`fix`、`chore`、`docs`、`test`、`refactor`（与 `.github/workflows/branch-policy.yml` 的标题检查一致），可带 `(scope)`。短分支合入 `main` 用 squash，标题会成为提交主题，按读 `git log` 的人来写。
- 正文按 `.github/pull_request_template.md` 写。每个常规 PR 必须逐条用独立一行 `Closes #N` 关联 issue，不写成逗号列表、列表项或句中引用；缺了「PR 必须关联 issue」检查会失败。没有对应 issue 时，先用 `gh issue create` 开一个，描述这次改动，再把编号写进来。
- 发版：从 `origin/main` 切本仓库 `release/<version>`，只在该发版 PR 更新 `MARKETING_VERSION`（及所需 `CURRENT_PROJECT_VERSION`）；标题用 `release:`。检查通过后 squash 合入 `main`，自动打 tag 并建 GitHub Release。发版由人触发，agent 不主动发起。
