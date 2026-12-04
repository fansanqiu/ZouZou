# Git 工作流

本仓库只用两条长期分支，其余都是短命的功能分支。

```
main   ← 只接受来自 develop 的 PR，合入后打 tag 并建 release
  ↑
develop ← 集成分支，功能分支经 PR 合入
  ↑
feat/* fix/* chore/* docs/* ← 从 develop 切出，用完即删
```

## 规则

- **动代码前先切分支。** 任何新任务（无论人还是 AI）都从 `develop` 切出功能分支，不在 `develop` 或 `main` 上直接写。
- **只有 PR 能合并分支。** 直接 push 到 `main` / `develop` 由 `.githooks/pre-push` 拦住，服务端 ruleset 也会拒绝。
- **main 只收 develop。** 向 `main` 提的 PR 来源必须是 `develop`；`develop` 也不接受来自 `main` 的 PR。
- **PR 标题就是提交主题。** 仓库只允许 squash 合并，PR 标题会原样成为目标分支上的提交主题，因此标题格式受检查约束：
  - 目标 `develop`：`feat:` `fix:` `chore:` `docs:` `test:` `refactor:`，可带 scope，如 `chore(ci): 收紧检查`。
  - 目标 `main`：只能是 `release:`，如 `release: 分支流程与 PR 自动化`。
- **每个进 develop 的 PR 关联 issue。** 正文必须有一行独立的 `Closes #<issue>`，多个用 `Closes #1, #2`。关键词必须独占一行（可以带 `-` 列表符），写在句子中间不算——否则正文里引用这类语法作为示例时，会被当成真实关联去关闭 issue。
- **合入 develop 后自动删分支、关 issue。** 两件事都由 `on-pr-merge.yml` 做。删分支刻意不用仓库设置 `delete_branch_on_merge`：那个设置不区分分支，`develop` 合入 `main` 时会把 `develop` 一起删掉。关 issue 也不用 GitHub 原生机制，因为原生只在合入默认分支时触发。
- **合并方式按目标分支分两种。** 功能分支 → `develop` 用 squash，一个 PR 一个提交；`develop → main` 用 merge commit。原因见「为什么发版用 merge commit」。

## 开一个任务

```bash
git fetch origin
git switch develop
git pull --ff-only
git switch -c feat/<slug>        # 或 fix/ chore/ docs/
```

## 收尾

```bash
git push -u origin HEAD
gh pr create --base develop --title "feat: <摘要>" --body "Closes #<issue>"
```

## 合并

功能分支合入 `develop` 用 squash：

```bash
gh pr merge --squash
```

squash 合并后，远端分支由 `on-pr-merge.yml` 删除（`develop`、`main` 除外），关联 issue 由同一个工作流关闭。
本地分支要自己清：`git switch develop && git pull --ff-only && git branch -d feat/<slug>`。

## 发版：develop → main

`MARKETING_VERSION` 是版本号的唯一来源，tag 形如 `v1.2.0`。发版是两步。

**第一步**，在 `develop` 上提升版本号（`ZouZou.xcodeproj` 的 app target 两个配置都要改）：

```bash
git switch -c chore/bump-1.1
git commit -am "chore: 版本号提升到 1.1"
gh pr create --base develop --title "chore: 版本号提升到 1.1" --body "Closes #<issue>"
gh pr merge --squash
```

**第二步**，开发版 PR：

```bash
gh pr create --base main --head develop --title "release: <摘要>"
gh pr merge --merge
```

这里必须用 merge commit，不能用 squash。

### 为什么发版用 merge commit

squash 合入 `main` 后，`main` 上是一个与 `develop` 没有共享历史的新提交，两条分支的真实合并基点停在上一次同步的位置。此后 `develop` 改过的每个文件，在下次发版 PR 里都会被判定为"双方都改过"——冲突面是自上次发版以来改过的所有文件。

而且 GitHub 对存在合并冲突的 PR **完全不触发** `pull_request` 工作流，所以发版 PR 连检查都不会跑，表现为"什么都没发生"。

merge commit 让 `main` 真正包含 `develop` 的历史，下次发版是快进或普通合并，不再冲突，`git merge-base --is-ancestor` 这类判断也重新有意义。

发版 PR 不要求关联 issue——它是流程动作，不是工作项，用 `release:` 前缀标识身份。

合入 `main` 后 `on-pr-merge.yml` 读 `MARKETING_VERSION` 建 tag 和 release，release 标题带 `CURRENT_PROJECT_VERSION` 作为构建号，正文由 GitHub 自动生成 PR 列表。

忘了提升版本号不会静默通过：`版本号必须前进` 检查在合并前就用最近 tag 比对，版本号没变或倒退直接变红。这是必需的，否则发版工作流会因为 tag 已存在而跳过，看起来像发了版，实际没有。

`main` 永远等于某次已验证的 `develop` 状态，不在 `main` 上做任何直接修改。

## 检查项

`.github/workflows/branch-policy.yml` 与 `ios-ci.yml` 在以下情况让 PR 变红：

| 检查 | 生效目标 | 失败条件 |
| --- | --- | --- |
| main 只接受来自 develop 的 PR | main | 来源不是 `develop` |
| develop 不接受来自 main 的 PR | develop | 来源是 `main` |
| PR 标题符合规范 | 两者 | 前缀不在白名单 |
| PR 必须关联 issue | develop | 正文没有 `Closes #N` |
| 版本号必须前进 | main | `MARKETING_VERSION` 不大于最近 tag |
| 发版前构建与测试 | main | `xcodebuild test` 失败 |

前五项都是 required check，红色叉号真正挡住合并。构建检查目前**不是** required——先让它跑通一次，确认不是环境性失败，再提升。

## 构建与测试只挡发版 PR

`ios-ci.yml` 只在 `develop → main` 的 PR 上跑。功能分支进 `develop` 不设构建门槛。

这是刻意的取舍：`develop` 是可以返工的集成区，`main` 才是发布线。代价是坏代码能进 `develop`，但进不了 `main`。收窄范围的现实原因是成本——免费版私有仓库每月 $12 计算额度，macOS runner 每分钟 $0.062，约 193 分钟，全量挡每个 PR 会很快用完。

CI 在模拟器上跑，验证的是编译和单元测试。三个 AMap 源文件的 `import` 都在 `#if !targetEnvironment(simulator)` 里，所以模拟器构建根本不编译也不链接高德；CI 因此**不验证高德真机行为**。工程把 `AMap.bundle` 无条件放进了 Resources 阶段，干净 checkout 下该文件不存在会让构建失败，CI 里用占位目录补上这个输入（见 `ios-ci.yml` 的注释），不引入 340 MB 私有二进制。

## 已知限制

- **issue 只能靠正文关键词关联。** GitHub 的 `closingIssuesReferences` 对目标为 `develop` 的 PR 恒为空——它编码的正是"只在合入默认分支时才关闭"的规则，所以这个字段不能用来替代正则。在 PR 侧栏手动 link 的 issue 不会被识别，必须写进正文。
- **同步 `main` 到 `develop` 也用 merge commit。** 如果哪次发版前 `main` 有 `develop` 没有的内容（例如直接在 `main` 上做了紧急修复），从 `develop` 切分支、合入 `main`、再 PR 回 `develop`。这个 PR 同样必须用 merge commit，squash 会把同步白做掉。
- **`gh pr merge --admin` 仍可绕过 ruleset。** 这是 GitHub 的设计，管理员保留应急通道。三条 ruleset 都没有 `bypass_actors`，正常合并路径无法绕过。

## Ruleset

三条 repository ruleset 叠加在 `develop` 和 `main` 上（Settings → Rules → Rulesets）：

| 规则集 | 生效分支 | 作用 |
| --- | --- | --- |
| `protect-long-lived-branches` | develop, main | 禁止删除、禁止强制推送、必须走 PR、只允许 squash |
| `require-branch-policy-main` | main | 必须通过 main 侧的三项检查 |
| `require-branch-policy-develop` | develop | 必须通过 develop 侧的检查 |

required checks 按分支拆开，是因为 `branch-policy.yml` 的 job 各带 `if` 条件：PR 进 `main` 时只跑 main 那几条，进 `develop` 时只跑另外几条。合成一条规则集会让 skipped 的 job 卡住合并。

三条规则集都没有 `bypass_actors`，仓库所有者自己也不能绕过。

免费个人账号的私有仓库可以创建 repository ruleset，不需要 Pro。这条是实测结论，早期版本文档写的"没有 Pro 就没有保护"是错的。

分支删除因此有三重兜底：仓库设置 `delete_branch_on_merge` 已关闭；`on-pr-merge.yml` 删除前跳过 `develop`/`main`；ruleset 在服务端拒绝删除。`develop` 合入 `main` 之后仍然存在，靠的是后两层。

绕开 PR 直接推送会被服务端拒绝：

```
remote: error: GH013: Repository rule violations found for refs/heads/develop.
remote: - Changes must be made through a pull request.
```

首次克隆后需要启用钩子：

```bash
git config core.hooksPath .githooks
```
