# Git 工作流

`main` 是唯一长期维护分支。正式上架和参赛用同一个走走 App、同一条发布线，不维护竞赛专用分支或构建。切换流程的这一次发版保留旧拨盘；新拨盘等这次发版后另提 PR。

## 日常开发（切换后）

从最新的 `origin/main` 切短分支，不直接向 `main` 推送：

```bash
git fetch origin --prune
git switch --no-track -c feat/<slug> origin/main    # 或 fix/ chore/ docs/
# 完成改动、验证并提交后：
git push -u origin HEAD
gh pr create --base main --title 'feat: <摘要>' --body-file <file>
gh pr merge --squash
```

常规标题前缀为 `feat:`、`fix:`、`chore:`、`docs:`、`test:`、`refactor:`，可带 `(scope)`。正文每个 issue 各用一整行 `Closes #N`；见 [issue tracker](issue-tracker.md)。

GitHub 原生关闭合入默认分支 `main` 的已关联 issue。远端只自动删除本仓库合并后仍指向同一提交的短分支（`feat/`、`fix/`、`chore/`、`docs/`、`test/`、`refactor/`、`revert/`、`release/`）；fork、`main`、`develop` 和其他分支名不删。保留 `delete_branch_on_merge` 为关闭。合并后的本地清理见 `AGENTS.md`。

首次克隆后启用本地守卫（它也拒绝删除 `main`、`develop`）：

```bash
git config core.hooksPath .githooks
```

## 发版（切换后）

1. 由维护者决定发版，从最新 `origin/main` 切 `release/<version>`。把 `ZouZou.xcodeproj/project.pbxproj` 中 app 的 Debug、Release 两处 `MARKETING_VERSION` 改为同一个、更高的版本号；如需调整 `CURRENT_PROJECT_VERSION`，两处保持一致。普通 PR 不修改这两个字段。
2. 提 `release: <摘要>` PR 合入 `main`（squash）。不强制关联 issue；若需要关闭 issue，也使用逐行 `Closes #N`。发版以**本仓库来源分支**识别，不靠可编辑的标题；改标题不能把普通 PR 变成发版。
3. required checks 全绿才合。合并后自动在**实际合并提交**上建 `v<MARKETING_VERSION>` tag 和带构建号的 GitHub Release，正文由 GitHub 生成；不会因此自动提交 App Store。日常 PR 不打 tag。若发布失败，先检查 tag 是否指向该次合并提交，再重跑同一工作流，不要移动旧 tag。

## `main` 的合并门禁

| Required check（保持 GitHub Actions 来源） | 规则 |
| --- | --- |
| `PR 标题符合规范` | 日常 PR 和发版 PR 使用各自的标题；发版来源必须是本仓库。 |
| `PR 必须关联 issue` | 日常 PR 至少有一整行 `Closes #N`；发版显式通过而非等待该检查。 |
| `版本号必须前进` | 仅发版与已有 `v` 版本 tag 比较；常规 PR 显式检查版本字段未改。 |
| `发版前构建与测试` | 名称保留兼容现有 ruleset；所有 ready 的 `main` PR 都跑，不只发版、不跳过文档。 |

iOS CI 在 Mac runner 上测试 GitHub 合并候选（`refs/pull/<n>/merge`），沿用 `ZouZou` 模拟器编译和 `ZouZouTests`；高德资源用占位 bundle，不验证高德真机行为。GitHub 对有合并冲突的 PR 不生成可用的合并候选；先解冲突，再等检查重跑。开启「Require branches to be up to date before merging」，确保候选基于最新 `main`；不要用管理员绕过或降低 runner/测试要求。

## 一次性切换清单（维护者操作）

1. **先收完 `develop` 上的本版改动。** 暂停新任务；迁移带 `chore:` 标题及真实 issue，正常 PR → `develop`（squash）。等计划内的 PR 各自评审合并；本版用旧拨盘，不把新拨盘分支合进来。单独在 `develop` 提版本号更新，不能沿用已发布的 `v1.0`。不把版本改动混进迁移提交。
2. **保留所有当前 ruleset。** 从本仓库 `develop` 提最后一个 `release:` PR → `main`。等待当前四项检查（标题、`main 只接受来自 develop 的 PR`、版本、iOS）成功，也确认新的 `PR 必须关联 issue` 显式通过。用 **merge commit**（`gh pr merge --merge`），不能 squash；这样整个 `develop` 历史实际进入 `main`。确认 `git merge-base --is-ancestor origin/develop origin/main`、发布运行及 tag 目标正确。发布确认前不合并后续 `main` PR。
3. **先换门禁，不裸奔。** 在 Settings → Rules → Rulesets 编辑 **`require-branch-policy-main` (`28718521`)**：保留标题、版本、iOS 三项，加入 `PR 必须关联 issue`（四项都指定 GitHub Actions，integration `15368`），开启必须与目标分支最新同步（strict）。确认以上生效后才移除 `main 只接受来自 develop 的 PR`（可在同次保存原子替换）。不要停用整个规则集。在 **`protect-long-lived-branches` (`28717045`)** 中保留 `main` 的禁止删除、禁止强推、必须 PR，发版完成后将 `main` 的允许方式收紧为 squash（共享规则也可先收紧两条分支）；不要增加 bypass。保持默认分支 `main` 和 `delete_branch_on_merge=false`。
4. **验证短分支，再退役 `develop`。** 正常从 `origin/main` 切分支开带真实 issue 的 PR，核对上述新版四项检查确实阻挡合并，旧来源检查即使失败也不再阻塞；合入后确认 GitHub 原生关 issue、未建 release。可用这个 PR 移除旧的 `main` 来源检查及对 `develop` 的发版例外（不要在最终发版前移除）。关闭/迁移余下指向 `develop` 的 PR，保留还未合入 `main` 的工作，fetch 后再次确认 `origin/develop` 是 `origin/main` 的祖先。确认就绪后才停用 **`require-branch-policy-develop` (`28718523`)**、将 `develop` 从共享保护规则目标移除（保留 `main`），由维护者在 GitHub 删除 `develop`。最后可另提 PR 清理旧的 develop 检查、关 issue 自动化及两分支过渡说明。

在第 3 步成功之前，仍按旧入口：从 `origin/develop` 切分支、目标 `develop`、功能用 squash；旧的 `develop` 来源/标题/issue 门禁和合并后关 issue 继续有效。不要早切普通 PR 到 `main`，也不要为赶进度停用构建、改 required check 的名称或用 `--admin`。
