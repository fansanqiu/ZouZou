## Agent skills

### Issue tracker

Issues, specs, and tickets live in GitHub Issues. See `docs/agents/issue-tracker.md`. `.scratch/` is read-only history from before the migration.

### Triage labels

Default five canonical labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## 分支与合并流程

动代码前从 `develop` 切分支；只有 PR 能合并分支。完整规则见 `docs/agents/git-workflow.md`。

- `main`：只接受来自 `develop` 的 PR，不直接修改。
- `develop`：集成分支。功能分支经 PR 合入，合入后自动删分支、关关联 issue。
- 功能分支：`git switch develop && git pull --ff-only && git switch -c feat/<slug>`（或 `fix/` `chore/` `docs/`）。
- PR 正文必须有一行独立的 `Closes #<issue>`，多个用 `Closes #1, #2`；写在句子中间不算。
- 合并方式按目标分支分：功能分支 → `develop` 用 `gh pr merge --squash`；`develop → main` 用 `gh pr merge --merge`。发版用 squash 会让两条分支失去共享历史，下次发版必冲突。
- PR 标题会成为目标分支上的提交主题（只允许 squash 合并），因此：进 `develop` 用 `feat:` `fix:` `chore:` `docs:` `test:` `refactor:`，可带 `(scope)`；进 `main` 只能是 `release:`。
- 发版两步：先在 `develop` 上提升 `MARKETING_VERSION`，再提 `release:` PR 合入 `main`；合入后自动打 tag 并建 release。版本号没前进会被 required check 挡住。发版 PR 的「发版前构建与测试」是唯一跑 iOS 构建的地方，功能分支不跑。

日常顺序：

```
/grill-with-docs → /to-spec → /to-tickets → /implement-spec → PR 合入 develop
```

四个命令都是人触发的斜杠命令，不要自动串起来跑；每一步结束后等人确认再进下一步。

首次克隆后启用防止直接推送的钩子：

```bash
git config core.hooksPath .githooks
```

## Agent instructions

Project rules for agents live in `AGENTS.md`; read it before changing code,
branches, CI or merge settings.
