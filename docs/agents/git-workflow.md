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

按适用的验收、必需检查和三球对当前 PR 版本的明确确认来 squash 合并。有新提交就重新核对。合入后确认 PR 状态为 `MERGED`，并执行 `git fetch origin --prune`。GitHub 原生关闭关联 issue。

`delete_branch_on_merge` 保持关闭。启用 Actions 时，[合并工作流](../../.github/workflows/on-pr-merge.yml)尝试清理本仓库已合并且分支头未变的远程短分支（`feat/`、`fix/`、`chore/`、`docs/`、`test/`、`refactor/`、`revert/`、`release/`）。Actions 暂停时，远端分支留存；本地工作目录和分支由使用者清理。

## 发版

1. 由维护者决定发版，从最新 `origin/main` 切 `release/<version>`。把 `ZouZou.xcodeproj/project.pbxproj` 中 app 的 Debug、Release 两处 `MARKETING_VERSION` 改为同一个、更高的版本号；如需调整 `CURRENT_PROJECT_VERSION`，两处保持一致。普通 PR 不修改这两个字段。
2. 提 `release: <摘要>` PR 合入 `main`（squash）。不强制关联 issue；若需要关闭 issue，也使用逐行 `Closes #N`。发版以**本仓库来源分支**识别，不靠可编辑的标题；改标题不能把普通 PR 变成发版。
3. 合并前检查分支策略和适用的验收。Actions 启用时，合并工作流在**实际合并提交**上建 `v<MARKETING_VERSION>` tag 和带构建号的 GitHub Release，正文由 GitHub 生成。准备发版时先核对 Actions 状态；暂停期间由维护者决定何时执行发版及补发方式。若工作流执行失败，先检查 tag 是否指向该次合并提交，再重跑同一工作流并保留已有 tag 指向。
4. TestFlight 上传和 App Store 正式发布分别按维护者的明确指令执行。GitHub Release 是仓库发布记录。

## `main` 的合并门禁

截至 2026-12-23，仓库 Actions 和 `require-branch-policy-main` ruleset 暂停，长期分支的 PR、squash、禁止删除及禁止非快进更新规则仍生效。暂停期间按下表手动核对 PR。实时状态可在 GitHub 仓库设置查看，或运行 `gh api repos/fansanqiu/ZouZou/actions/permissions --jq .enabled` 和 `gh api repos/fansanqiu/ZouZou/rules/branches/main`。

| Required check（保持 GitHub Actions 来源） | 规则 |
| --- | --- |
| `PR 标题符合规范` | 日常 PR 和发版 PR 使用各自的标题；发版来源必须是本仓库。 |
| `PR 必须关联 issue` | 日常 PR 至少有一整行 `Closes #N`；发版显式通过而非等待该检查。 |
| `版本号必须前进` | 已有版本 tag 时，发版版本必须高于当前 `main` 及最新版本 tag。常规 PR 检查版本和构建号都保持原值。 |

开 PR 前的本地构建与测试见 [AGENTS.md](../../AGENTS.md)。[分支策略工作流](../../.github/workflows/branch-policy.yml)在 PR 转为可评审后运行这些检查，版本检查读取 GitHub 的合并候选（`refs/pull/<n>/merge`）。Actions 和检查门禁恢复后，用「Require branches to be up to date before merging」确保候选基于最新 `main`。有合并冲突时先解冲突，再核对候选。

保留 `edited` 事件，让标题、正文变更和 PR 目标切换至 `main` 时重跑分支策略。
