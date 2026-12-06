# GitHub collaboration

<!--
Written by setup-github-collab. A rerun reads the block at the end and treats
every answer there as settled: it fills gaps, updates the decisions that
changed, and leaves the prose alone. Delete the block to force a full run.
-->

## Branch model

`main` 是唯一干线：走走只有一个 App、一条发布线，不区分比赛版和正式版。短分支通过 PR squash 合入 `main`；只有维护者从本仓库 `release/*` 提交的发版 PR 会创建发布。`develop` 冻结并保留保护。详见 [Git 工作流](git-workflow.md)。

## Deliberately off

- 第二个标题检查：`branch-policy.yml` 已检查标题，避免两个同名 required check。
- `CODEOWNERS`：3 个贡献者身份属于同一维护者，没有需要按路径分派的 reviewer。
- `delete_branch_on_merge`：保持关闭。由工作流有条件地删除本仓库已合并且没有新提交的短分支，不删除 fork 或长期分支。

每个 ready 的 `main` PR 都必须通过 iOS 构建与测试；增加 macOS 用量是取消集成分支后的成本，不以放宽检查解决。

## Rerunning

重跑只补缺口：已存在的 workflow、PR 模板、pre-push 钩子和 `docs/agents/git-workflow.md` 都不覆盖。决策以本文件末尾的 fenced block 为准；ruleset 是否可写这类能力每次重新探测，不落盘。

```yaml
branch_model: trunk
ci_tier: all-prs
require_linked_issue: true
required_checks:
  - PR 标题符合规范
  - PR 必须关联 issue
  - 发版前构建与测试
  - 版本号必须前进
agent_rules: agents-md
```
