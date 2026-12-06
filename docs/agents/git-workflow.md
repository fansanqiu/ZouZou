# Git 工作流

`main` 是唯一长期维护分支。走走只有一个 App、一条发布线，不区分比赛版和正式版，也不维护各自的分支或构建。远端 `develop` 已删除，不再用于开发、合并或发版。

## 日常开发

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

iOS CI 在 Mac runner 上测试 GitHub 合并候选（`refs/pull/<n>/merge`），沿用 `ZouZou` 模拟器编译和 `ZouZouTests`；没有额外地图 SDK 构建输入；不验证大陆 iPhone 的 MapKit 服务覆盖。GitHub 对有合并冲突的 PR 不生成可用的合并候选；先解冲突，再等检查重跑。开启「Require branches to be up to date before merging」，确保候选基于最新 `main`；不要用管理员绕过或降低 runner/测试要求。

**保留 `edited` 事件：** 标题和正文变更需要重跑分支策略，修改 PR 目标为 `main` 也靠此事件触发。iOS CI 同时实跑；即使只改标题或正文，也可能按 PR 编号取消旧构建并对同一候选重跑。不要跳过 required job 来节约用量：GitHub 可能将跳过视为成功，但这不能证明当前候选通过了测试。
