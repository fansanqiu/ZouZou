# Git 工作流

`main` 是唯一长期维护分支。所有改动从最新 `origin/main` 切出独立 `git worktree` 和短分支，通过 PR squash 合入 `main`。

## 开工与并行隔离

新任务先核对工作区、拉取远端，再在独立目录创建 worktree 与短分支：

```bash
git status --short --branch && git fetch origin --prune &&
  git worktree add --no-track -b <type>/<name> <worktree-dir> origin/main
```

首次克隆且未配置钩子时，运行 `git config --local core.hooksPath .githooks`；已有配置保持不变。worktree 路径由所用工具或维护者指定，避免把临时目录写进受跟踪路径。

- **并发认领 Issue**：若任务对应 GitHub Issue，开工前确认该 Issue 没有 `in-progress` 标签且无关联 Open PR。认领时立即移除 `ready-for-agent`、加上 `in-progress` 并在评论写明分支名（见 [issue-tracker.md](issue-tracker.md) 与 [triage-labels.md](triage-labels.md)）。不需要 Issue 的独立小需求直接开短分支。
- **接手已有分支**：目录干净时用 `git rev-list --left-right --count HEAD...origin/<任务分支>` 检查偏移；仅远端领先时用 `git merge --ff-only origin/<任务分支>` 更新。若本机尚无该分支，用 `git worktree add --track -b <任务分支> <worktree-dir> origin/<任务分支>` 检出。遇到未提交改动或分叉时停止并保留两边，禁止 `git reset --hard` 与强推。
- **本地并行测试隔离**：多开 Agent 同时在 Mac 上运行 `xcodebuild test` 时，为每个 worktree 指定独立的 `-derivedDataPath`，并分配不同模拟器 UDID（或串行运行测试），避免抢占同一模拟器实例。

## 推送、交接与开 PR

按 [AGENTS.md](../../AGENTS.md) 仅暂存本任务文件并完成适用验证。提交后核对分支名、推送并校验远端完整 SHA：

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

GitHub 仅同步已推送提交，不同步聊天或本机草稿；本机与远端 SHA 一致才算交付。交接时在 PR（或关联 Issue）记录：`分支｜已推送 SHA｜已验证／待验证｜下一步`。需要真机验收的任务先推分支并标注「待真机验收」。

一任务一 PR，首次创建用 `gh pr create --base main --title '<type>: <摘要>' --body-file <file>`。常规标题前缀为 `feat:`、`fix:`、`chore:`、`docs:`、`test:`、`refactor:`，可带 `(scope)`。有关联 Issue 时每条独占一行 `Closes #N`；无 Issue 的小需求直接省略。

## 合并、门禁与清理

- **合并**：等必需检查通过、适用的真机验收完成，并取得三球对当前 PR 最新提交的明确批准后 squash 合并。合入后确认 PR 状态为 `MERGED` 并执行 `git fetch origin --prune`。
- **清理**：`delete_branch_on_merge` 保持关闭。Actions 启用时，[on-pr-merge.yml](../../.github/workflows/on-pr-merge.yml) 自动清理本仓库已合并且无新提交的短分支；本地 worktree 和分支由使用者清理。
- **刻意关闭的项**：不设 `CODEOWNERS`（单维护者多身份）、不启用 GitHub Actions 托管的 iOS 构建（开 PR 前在 Mac 本地测试）、不设重复的标题检查。

### `main` 的合并门禁

截至 2026-12-23，仓库 Actions 和 `require-branch-policy-main` ruleset 暂停，长期分支的 PR、squash、禁止删除与禁止非快进规则仍生效。暂停期间按下表手动核对 PR；实时状态可用 `gh api repos/fansanqiu/ZouZou/actions/permissions --jq .enabled` 和 `gh api repos/fansanqiu/ZouZou/rules/branches/main` 查看。

| Required check（GitHub Actions） | 规则 |
| --- | --- |
| `PR 标题符合规范` | 日常 PR 使用常规前缀；发版 PR 使用 `release:` 且必须来自本仓库 `release/*`。 |
| `版本号必须前进` | 常规 PR 不得修改版本与构建号；发版 PR 版本号必须高于当前 `main` 及最新 tag。 |

[branch-policy.yml](../../.github/workflows/branch-policy.yml) 在 PR 转为可评审（以及标题、正文或目标分支变更）时运行上述检查；版本检查读取合并候选（`refs/pull/<n>/merge`）。Actions 恢复后，配合「Require branches to be up to date before merging」确保候选基于最新 `main`。

## 发版

1. 维护者决定发版时，从最新 `origin/main` 切 `release/<version>`，将 `ZouZou.xcodeproj/project.pbxproj` 中 app 的 Debug、Release 两处 `MARKETING_VERSION` 改为同一更高版本号；若调整 `CURRENT_PROJECT_VERSION`，两处保持一致。
2. 提 `release: <摘要>` PR squash 合入 `main`。发版按本仓库 `release/*` 来源分支识别，改标题不会把普通 PR 变成发版。
3. Actions 启用时，[on-pr-merge.yml](../../.github/workflows/on-pr-merge.yml) 在实际合并提交上创建 `v<MARKETING_VERSION>` tag 与 GitHub Release。准备发版前先核对 Actions 状态；若工作流失败，先确认 tag 是否指向该次合并提交，再重跑同一工作流。
4. TestFlight 上传和 App Store 正式发布分别按维护者明确指令执行。
