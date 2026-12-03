---
name: grill-with-docs
description: A relentless interview to sharpen a plan or design, which also creates docs (ADR's and glossary) as we go. In this repo it cuts the feature branch from develop first.
disable-model-invocation: true
---

本仓库版本，比全局版本多两步：开工前切分支，收尾前确认流程位置。

1. **先切分支**，不要在 `develop` 上直接开始：

   ```bash
   git fetch origin
   git switch develop
   git pull --ff-only
   git switch -c feat/<slug>     # 或 fix/ chore/ docs/
   ```

2. Call the Skill tool twice, for "grilling" and "domain-modeling".

3. 访谈收敛后，按仓库的日常顺序往下走：`/to-spec` → `/to-tickets` → `/implement-spec`。这四步是分开的斜杠命令，各自由人触发。完整分支规则见 `docs/agents/git-workflow.md`。
