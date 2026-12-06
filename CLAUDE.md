## Agent skills

### Issue tracker

Issues, specs, and tickets live in GitHub Issues. See `docs/agents/issue-tracker.md`. `.scratch/` is read-only history from before the migration.

### Triage labels

Default five canonical labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## 分支与合并流程

正式上架和参赛使用同一个走走 App。本次发版保留旧拨盘；新拨盘另提 PR，不另开产品线。

- 切换后，`main` 是唯一长期分支；从最新的 `origin/main` 切短分支，PR → `main` 用 squash，不直接推送 `main`。
- 常规标题用 `feat:` `fix:` `chore:` `docs:` `test:` `refactor:`，可带 `(scope)`；每个关联 issue 在正文独占一行 `Closes #N`，由 GitHub 在合入默认分支时关闭。
- 所有 ready 的 `main` PR 都要通过模拟器构建与测试。只在由人发起的 `release/<version>` PR 提升版本，标题用 `release:`；合入后自动按实际合并提交打 tag 并建 GitHub Release。
- 最后一次 `develop` → `main` 发版用原来的门禁和 merge commit；发版前冻结 `develop`。维护者确认新版发布工作流实际成功后才更换门禁，再用短分支清掉 `develop` 发版例外；清理合入后才恢复日常工作。详见 [切换清单](docs/agents/git-workflow.md#一次性切换清单维护者操作)。

日常顺序（切换后）：

```
/grill-with-docs → /to-spec → /to-tickets → /implement-spec → PR 合入 main
```

四个命令都是人触发的斜杠命令，不要自动串起来跑；每一步结束后等人确认再进下一步。

首次克隆后启用防止直接推送的钩子：

```bash
git config core.hooksPath .githooks
```

## Agent instructions

Project rules for agents live in `AGENTS.md`; read it before changing code,
branches, CI or merge settings.
