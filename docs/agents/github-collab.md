# GitHub collaboration

<!--
Written by setup-github-collab. A rerun reads the block at the end and treats
every answer there as settled: it fills gaps, updates the decisions that
changed, and leaves the prose alone. Delete the block to force a full run.
-->

## Branch model

`main` 是唯一干线：走走只有一个 App、一条发布线，不区分比赛版和正式版。短分支通过 PR squash 合入 `main`；只有维护者从本仓库 `release/*` 提交的发版 PR 会创建发布。远端 `develop` 已删除。详见 [Git 工作流](git-workflow.md)。

## Deliberately off

- 第二个标题检查：`branch-policy.yml` 已检查标题，避免两个同名 required check。
- `CODEOWNERS`：3 个贡献者身份属于同一维护者，没有需要按路径分派的 reviewer。
- `delete_branch_on_merge`：保持关闭。由工作流有条件地删除本仓库已合并且没有新提交的短分支，不删除 fork 或长期分支。
- GitHub Actions 托管的 iOS 构建：开 PR 前按 [AGENTS.md](../../AGENTS.md) 在 Mac 上构建并测试。

## Rerunning

下列配置记录分支策略启用时的检查。当前状态和暂停期间的操作见 [Git 工作流](git-workflow.md#main-的合并门禁)。重跑前核对实际状态，恢复已暂停的检查前由维护者确认。iOS 构建沿用本地规则，现有工作流、PR 模板和钩子继续使用。

```yaml
branch_model: trunk
require_linked_issue: true
required_checks:
  - PR 标题符合规范
  - PR 必须关联 issue
  - 版本号必须前进
agent_rules: agents-md
```
