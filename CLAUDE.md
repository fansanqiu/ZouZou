## Agent skills

### Issue tracker

Issues, specs, and tickets live in GitHub Issues. See `docs/agents/issue-tracker.md`. `.scratch/` holds historical specs, audits and tickets; they are not current requirements.

### Triage labels

Default five canonical labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## 分支与合并流程

走走只有一个 App、一条发布线，不区分比赛版和正式版。产品约束见 [AGENTS.md](AGENTS.md)；地图仅使用 Apple MapKit，接入与验收范围见 [MapKit 接入说明](docs/mapkit-setup.md)及[真机验收](docs/mapkit-validation.md)。

- `main` 是唯一长期维护分支；从最新的 `origin/main` 切短分支，PR → `main` 用 squash，不直接推送 `main`。
- 常规标题用 `feat:` `fix:` `chore:` `docs:` `test:` `refactor:`，可带 `(scope)`；每个关联 issue 在正文独占一行 `Closes #N`，由 GitHub 在合入默认分支时关闭。
- 所有 ready 的 `main` PR 都要通过模拟器构建与测试。只在由人发起的本仓库 `release/<version>` PR 提升版本，标题用 `release:`；合入后自动按实际合并提交打 tag 并建 GitHub Release。

日常顺序：

```
/grill-with-docs → /to-spec → /to-tickets → /implement-spec → PR 合入 main
```

四个命令都是人触发的斜杠命令，不要自动串起来跑；每一步结束后等人确认再进下一步。

首次克隆后启用防止直接推送的钩子：

```bash
git config core.hooksPath .githooks
```

## Agent instructions

开工前先读根目录的 [AGENTS.md](AGENTS.md)，按 [Git 工作流](docs/agents/git-workflow.md) 开任务分支、推送和交接。不要用本机聊天记录替代项目规则或 Issue／PR 交接。
