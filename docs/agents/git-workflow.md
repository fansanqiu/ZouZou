# Git 工作流

本仓库只用两条长期分支，其余都是短命的功能分支。

```
main   ← 只接受来自 develop 的 PR
  ↑
develop ← 集成分支，功能分支经 PR 合入
  ↑
feat/* fix/* chore/* docs/* ← 从 develop 切出，用完即删
```

## 规则

- **动代码前先切分支。** 任何新任务（无论人还是 AI）都从 `develop` 切出功能分支，不在 `develop` 或 `main` 上直接写。
- **只有 PR 能合并分支。** 直接 push 到 `main` / `develop` 由 `.githooks/pre-push` 拦下。
- **main 只收 develop。** 向 `main` 提的 PR 来源必须是 `develop`；`develop` 也不接受来自 `main` 的 PR。
- **每个 PR 关联 issue。** 正文必须有一行 `Closes #<issue>`。
- **合入 develop 后自动删分支、关 issue。** 两件事都由 `on-pr-merge.yml` 做。删分支刻意不用仓库设置 `delete_branch_on_merge`：那个设置不区分分支，`develop` 合入 `main` 时会把 `develop` 一起删掉。关 issue 也不用 GitHub 原生机制，因为原生只在合入默认分支时触发。
- **合并方式为 squash。** 仓库已关闭 merge commit 和 rebase merge。

## 开一个任务

```bash
git fetch origin
git switch develop
git pull --ff-only
git switch -c feat/<slug>        # 或 fix/ chore/ docs/
```

## 收尾

```bash
git push -u origin HEAD
gh pr create --base develop --fill --body "Closes #<issue>"
```

## 合并

```bash
gh pr merge --squash
```

squash 合并后，远端分支由 `on-pr-merge.yml` 删除（`develop`、`main` 除外），关联 issue 由同一个工作流关闭。
本地分支要自己清：`git switch develop && git pull --ff-only && git branch -d feat/<slug>`。

## 发版：develop → main

```bash
gh pr create --base main --head develop --title "release: <摘要>" --body "Closes #<release issue>"
gh pr merge --squash
```

`main` 永远等于某次已验证的 `develop` 状态，不在 `main` 上做任何直接修改。

## 检查项

`.github/workflows/branch-policy.yml` 在三种情况下让 PR 变红：

| 场景 | 结果 |
| --- | --- |
| PR 进 `main`，来源不是 `develop` | 失败 |
| PR 进 `develop`，来源是 `main` | 失败 |
| PR 进 `develop`，正文没有 `Closes #N` | 失败 |

这些检查只是报警，不拦人：它们没有被设为 required checks，红色叉号挡不住手动 `gh pr merge`。真正拦住直接推送的是本地 `pre-push` 钩子。

## Ruleset

`protect-long-lived-branches` 规则集（仓库 Settings → Rules → Rulesets）对 `develop` 和 `main` 生效：

- 禁止删除分支
- 禁止强制推送

功能分支不受影响，合并后照常由 `on-pr-merge.yml` 删除。

这条规则集是实验确认的：免费个人账号的私有仓库可以创建 repository ruleset，不需要 Pro。之前那版文档说"没有 Pro 就没有保护"是错的，已改正。

分支删除因此有三重兜底：仓库设置 `delete_branch_on_merge` 关闭；`on-pr-merge.yml` 删除前跳过 `develop`/`main`；ruleset 在服务端拒绝删除。任何一层失效，长驻分支都还在。

若要连"非 PR 合并"一起堵死，可以给规则集加上 `pull_request` 规则。尚未启用，因为需要先确认它与现有的三个检查 job 如何交互。

首次克隆后需要启用钩子：

```bash
git config core.hooksPath .githooks
```
