# GitHub collaboration

<!--
Written by setup-github-collab. A rerun reads the block at the end and treats
every answer there as settled: it fills gaps, updates the decisions that
changed, and leaves the prose alone. Delete the block to force a full run.
-->

## Branch model

采用 develop/main。判断依据：`develop branch: present (source: GitHub API and local refs)`；`develop: 67 commit(s) from 3 distinct author(s) in the last 90 days (GET /repos/fansanqiu/ZouZou/commits?sha=develop&since=2026-09-05T12:08:29Z)`；`no deploy job on develop (.github/workflows/*.yml scanned: none has a push trigger listing develop plus a deploy step)`。

develop 在这个仓库里买到的是一条发版门禁：功能分支先进 develop，只有 `develop -> main` 的发版 PR 才跑构建测试、检查版本号前进并打 tag；App Store 审核周期让“已集成未发布”成为真实状态。切换条件：develop 连续 90 天没有提交，或发版门禁被取消，就改回 trunk。

## Deliberately off

- 每个 PR 都跑 iOS 构建：刻意只在发版 PR 上跑（`ios-ci.yml` 的 `branches: [main]`）。原因是 macOS runner 成本——免费版私有仓库每月 $12 计算额度，$0.062/分钟，约 193 分钟——以及 develop 作为可返工集成区的定位。
- 第二个标题检查：标题格式已由 `branch-policy.yml` 的 `pr-title` job 覆盖，不再写 `pr-title.yml`，避免两个同名 required check。
- `CODEOWNERS`：3 个贡献者身份属于同一维护者，没有需要按路径分派的 reviewer。
- `delete_branch_on_merge`：保持关闭；开启会在 develop 合入 main 时把 develop 一起删掉。

## Known gaps

`branch-policy.yml` 的 `pr-title` job 在非 main 目标（即 develop）路径上只打印 `::error::` 注解，没有 `exit 1`，所以标题不合规时该 job 仍然通过。required check 的名称是 `PR 标题符合规范`，因此 develop 上的标题门禁目前是空的。修法是补一行 `exit 1`；本次运行按“不覆盖已有文件”没有改。

## Rerunning

重跑只补缺口：已存在的 workflow、PR 模板、pre-push 钩子和 `docs/agents/git-workflow.md` 都不覆盖。决策以本文件末尾的 fenced block 为准；ruleset 是否可写这类能力每次重新探测，不落盘。

```yaml
branch_model: develop-main
ci_tier: release-prs-only
require_linked_issue: true
required_checks:
  - PR 标题符合规范
  - PR 必须关联 issue
  - develop 不接受来自 main 的 PR
  - main 只接受来自 develop 的 PR
  - 发版前构建与测试
  - 版本号必须前进
agent_rules: agents-md
```
