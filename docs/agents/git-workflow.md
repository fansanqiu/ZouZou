# Git 工作流

`main` 是唯一长期维护分支。走走只有一个 App、一条发布线，不区分比赛版和正式版，也不维护各自的分支或构建。远端 `develop` 已删除，不再用于开发、合并或发版。

## 开工：新任务与继续任务

AirBuild 和其他 IDE 的 AI 先读根目录的 [AGENTS.md](../../AGENTS.md)。GitHub 同步已推送的提交，不同步聊天或本机草稿。首次克隆后，只有没配钩子时才运行 `git config --local core.hooksPath .githooks`，保留已有设置。

新任务从最新 `origin/main` 在独立目录开分支。下面以 `fix/route-preview` 为例：

```bash
git status --short --branch && git fetch origin --prune &&
  git worktree add --no-track -b fix/route-preview .airbuild/worktree/route-preview origin/main
```

命令从仓库根目录运行；替换为本次的分支和目录名。已有同名分支或目录就先核对，不强制覆盖。原目录有草稿不必动，将新工作目录单独在 IDE 打开。

继续同一个任务就打开它已有的目录和分支。目录干净再取远端状态，用 `git rev-list --left-right --count HEAD...origin/<任务分支>` 核对两边各自领先多少。确认只有远端领先，再用 `git merge --ff-only origin/<任务分支>` 更新。如果该分支尚未出现在这台电脑，先取远端，再在独立目录用 `git worktree add --track -b fix/route-preview .airbuild/worktree/route-preview origin/fix/route-preview` 建跟踪分支。遇到未提交改动、两边分叉或预期版本不符，保留两边并说明，不自动暂存、覆盖或强推。

## 交付：先推 Git，再等验收

按 [AGENTS.md](../../AGENTS.md) 只提交本次文件并跑适用检查。由有写权限的编辑方推当前任务分支；AirBuild 的任务由 Pluso 推自己负责的分支。提交后在任务目录确认分支名正确，再推送并核对回读结果：

```bash
branch=$(git branch --show-current)
case "$branch" in
  feat/*|fix/*|chore/*|docs/*|test/*|refactor/*|revert/*)
    git push -u origin "HEAD:refs/heads/$branch" &&
      local_sha=$(git rev-parse HEAD) &&
      remote_ref=$(git ls-remote --exit-code --heads origin "refs/heads/$branch") &&
      if [ "$local_sha" = "$(printf '%s\n' "$remote_ref" | cut -f1)" ]; then
        printf '%s %s\n' "$branch" "$local_sha"
      else
        printf '本机和远端的提交号不一致，停止交接。\n' >&2
        false
      fi
    ;;
  *) printf '不是日常任务分支，不推送。\n' >&2; false ;;
esac
```

只有推送成功且本地与远端完整提交号一致，才算交接。分支或提交对不上先停，不当作已交付。Issue 或 PR 里留「分支｜已推送的提交号｜已验证／待验证｜下一步」，让下一套 IDE 核对后继续。需要真机验收的任务先推，并标注待验；不必等合并才让其他 IDE 拉取。

一个任务一条 PR：推送后新开 PR，或更新已有 PR。首次创建用 `gh pr create --base main --title 'fix: <摘要>' --body-file <file>`，先把正文写进文件。常规标题前缀为 `feat:`、`fix:`、`chore:`、`docs:`、`test:`、`refactor:`，可带 `(scope)`。每个 issue 各用一整行 `Closes #N`，见 [issue tracker](issue-tracker.md)。

## 合并和清理

推送不触发合并或 TestFlight。按适用的验收、必需检查和三球对当前 PR 版本的明确确认来合并；有新提交就重新核对。GitHub 自动关闭关联 issue，且只清理本仓库合并后没再更新的远程短分支（`feat/`、`fix/`、`chore/`、`docs/`、`test/`、`refactor/`、`revert/`、`release/`）；fork、长期分支和其他分支名不删。保持 `delete_branch_on_merge` 关闭。本地只提示，不自动删除分支或切换正在使用的目录。

## 发版

1. 由维护者决定发版，从最新 `origin/main` 切 `release/<version>`。把 `ZouZou.xcodeproj/project.pbxproj` 中 app 的 Debug、Release 两处 `MARKETING_VERSION` 改为同一个、更高的版本号；如需调整 `CURRENT_PROJECT_VERSION`，两处保持一致。普通 PR 不修改这两个字段。
2. 提 `release: <摘要>` PR 合入 `main`（squash）。不强制关联 issue；若需要关闭 issue，也使用逐行 `Closes #N`。发版以**本仓库来源分支**识别，不靠可编辑的标题；改标题不能把普通 PR 变成发版。
3. required checks 全绿才合。合并后自动在**实际合并提交**上建 `v<MARKETING_VERSION>` tag 和带构建号的 GitHub Release，正文由 GitHub 生成；不会因此自动提交 App Store。日常 PR 不打 tag。若发布失败，先检查 tag 是否指向该次合并提交，再重跑同一工作流，不要移动旧 tag。

## `main` 的合并门禁

| Required check（保持 GitHub Actions 来源） | 规则 |
| --- | --- |
| `PR 标题符合规范` | 日常 PR 和发版 PR 使用各自的标题；发版来源必须是本仓库。 |
| `PR 必须关联 issue` | 日常 PR 至少有一整行 `Closes #N`；发版显式通过而非等待该检查。 |
| `版本号必须前进` | 仅发版与已有 `v` 版本 tag 比较；常规 PR 显式检查版本字段未改。 |
| `发版前构建与测试` | 所有 ready 的 `main` PR 都跑，不只发版、不跳过文档。 |

iOS CI 在 Mac runner 上测试 GitHub 合并候选（`refs/pull/<n>/merge`），沿用 `ZouZou` scheme 在 iPhone 17 模拟器上编译，并跑 `ZouZouTests`；没有额外地图 SDK 构建输入；不验证大陆 iPhone 的 MapKit 服务覆盖。GitHub 对有合并冲突的 PR 不生成可用的合并候选；先解冲突，再等检查重跑。开启「Require branches to be up to date before merging」，确保候选基于最新 `main`；不要用管理员绕过或降低 runner/测试要求。

**保留 `edited` 事件：** 标题和正文变更需要重跑分支策略，修改 PR 目标为 `main` 也靠此事件触发。iOS CI 同时实跑；即使只改标题或正文，也可能按 PR 编号取消旧构建并对同一候选重跑。不要跳过 required job 来节约用量：GitHub 可能将跳过视为成功，但这不能证明当前候选通过了测试。
