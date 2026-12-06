# GitHub collaboration

<!--
Written by setup-github-collab. A rerun reads the block at the end and treats
every answer there as settled: it fills gaps, updates the decisions that
changed, and leaves the prose alone. Delete the block to force a full run.
-->

## Branch model

切换后采用 `main` 干线：一个正式 App 同时用于上架和参赛，短分支经 PR 合入 `main`，需要发布时才提 `release/*` → `main`。这次仍用旧拨盘。最后一次 `develop` → `main` 的发版、GitHub ruleset 切换与分支退役顺序见 [Git 工作流](git-workflow.md)。末尾决策块描述的是切换后的目标；迁移期间不要用 setup 重跑覆盖配置。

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
