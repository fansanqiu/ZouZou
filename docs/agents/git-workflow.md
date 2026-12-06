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

**保留 `edited` 的取舍：** 标题、正文编辑需要重跑分支策略；改目标分支到 `main` 也是 `edited`，不能指望还会收到 `synchronize`。iOS CI 对两种编辑都实跑，因此只改标题或正文也可能按 PR 编号取消在跑的构建，再为同一候选重跑，增加 Mac 用量和等待时间。不要直接移除 `edited`，也不要在纯元数据编辑时跳过 required job：GitHub 可把跳过的 job 视为成功，不能以此证明当前候选已测试，更不能假定已有可沿用的成功结果。按候选 SHA 分组只能让不同候选不互相取消，不能阻止同一候选上的编辑取消重跑；再按事件区分会让不同事件的重复构建并行，也不能替代覆盖验证。切换时不改并发策略，接受这项成本；合并前仍须看到当前候选实际构建和测试成功。

## 一次性切换清单（维护者操作）

1. **先收完 `develop` 上的本版改动。** 暂停新任务；迁移带 `chore:` 标题及真实 issue，正常 PR → `develop`（squash）。等计划内的 PR 各自评审合并；本版用旧拨盘，不把新拨盘分支合进来。单独在 `develop` 提版本号更新，不能沿用已发布的 `v1.0`。不把版本改动混进迁移提交。
2. **保留所有当前 ruleset，确认最后一次发版能用 merge commit。** 在仓库 Settings → General 确认启用 Allow merge commits，再查 `main` 实际生效的所有 ruleset 和经典分支保护：PR 合并方式须允许 `merge`，且不能要求线性历史。切换准备时的只读核对结果：仓库和 `main` 均允许 merge 与 squash，未发现线性历史要求；发版当天仍须复核。若 merge commit 不可用，停下请维护者处理，不改用 squash/rebase，不绕过规则。

   从本仓库 `develop` 提最后一个 `release:` PR → `main`。在确定发版提交后冻结 `develop`：不再向它推送或合入 PR，最终发版之后也不再以它为来源向 `main` 发版。等待当前四项检查（标题、`main 只接受来自 develop 的 PR`、版本、iOS）成功，也确认新的 `PR 必须关联 issue` 显式通过。用 **merge commit**（`gh pr merge --merge`），这样整个 `develop` 历史实际进入 `main`。fetch 后确认 `git merge-base --is-ancestor origin/develop origin/main` 成功。
3. **先验证新版发布工作流，再换门禁。** 在默认分支 `main` 的实际合并提交上确认 `.github/workflows/on-pr-merge.yml` 是新版，且 Actions 中该工作流已启用。新版只为本仓库的 `release/*` 和临时例外 `develop` 发版，从合并事件的 `merge_commit_sha` 读取版本。

   到 Actions 找最终发版 PR 对应的 `On merge` 运行，查看 `打 tag 并建 release` 成功且确实执行新版步骤「读取实际合并提交的版本并建 release」；核对 `v<MARKETING_VERSION>` tag 指向该 PR 的实际合并提交，GitHub Release 存在且构建号正确。仅看到 workflow 文件、同名运行成功或 tag/Release 存在都不够，旧工作流也可能创建发布。

   若新版未运行、失败或无法确认，停止切换：保留旧来源门禁，不合并后续 `main` PR，等维护者解决并验证；不要移动旧 tag。
4. **替换来源门禁，不留空档。** 在 Settings → Rules → Rulesets 编辑 **`require-branch-policy-main` (`28718521`)**：保留标题、版本、iOS 三项，加入 `PR 必须关联 issue`（四项都指定 GitHub Actions，integration `15368`），开启必须与目标分支最新同步（strict）。确认以上生效后才移除 `main 只接受来自 develop 的 PR`（可在同次保存原子替换，然后复核）。不要停用整个规则集。

   在 **`protect-long-lived-branches` (`28717045`)** 中保留 `main` 的禁止删除、禁止强推、必须 PR；仅在最终发版和新版发布确认后，将 `main` 的允许方式收紧为 squash。不要增加 bypass。保持默认分支 `main` 和 `delete_branch_on_merge=false`。
5. **用切换验证 PR 清掉临时例外，再恢复日常工作。** 此时只从 `origin/main` 开一个带真实 issue 的清理 PR：移除 `branch-policy.yml` 的旧 `main` 来源检查和标题、issue、版本检查里的 `develop` 发版例外，同时移除 `on-pr-merge.yml` 里准许 `develop` 发版的条件和脚本分支，发版只认本仓库的 `release/*`。

   核对新版四项 required checks 都通过且失败会阻挡合并；旧来源检查如仍显示失败，也不再阻塞。squash 合入后确认 `main` 上临时例外已全部移除、GitHub 原生关 issue、未建 release，然后才恢复日常工作。清理未完成就暂停日常工作，继续冻结 `develop`，不能把清理留成可选事项。
6. **退役 `develop`。** 继续保持冻结，关闭/迁移余下指向 `develop` 的 PR，保留还未合入 `main` 的工作；fetch 后再次确认 `origin/develop` 是 `origin/main` 的祖先。确认就绪后才停用 **`require-branch-policy-develop` (`28718523`)**、将 `develop` 从共享保护规则目标移除（保留 `main`），由维护者在 GitHub 删除 `develop`。最后可另提 PR 清理旧的 develop 检查、关 issue 自动化及两分支过渡说明。

冻结 `develop` 之前，计划内收尾仍按旧入口：从 `origin/develop` 切分支、目标 `develop`、功能用 squash；旧的 `develop` 来源/标题/issue 门禁和合并后关 issue 继续有效。冻结后不再往 `develop` 合并；完成第 5 步前不恢复日常开发。不要为赶进度停用构建、改 required check 的名称或用 `--admin`。
