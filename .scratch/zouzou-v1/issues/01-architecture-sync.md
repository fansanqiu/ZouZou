Status: ready-for-agent

# 让架构文档与代码和 spec 保持一致

所属 spec：`../spec.md`

## 背景

`docs/ARCHITECTURE.md` 有三处与当前代码或 spec 不一致：

1. §4"客户端分层约束"描述的是 `App/`、`Features/Planner/`、`Services/...`、`Planning/`、`Models/` 这样的分层目录，而实际代码是单一 App target 下的平铺源文件，按职责分为领域模型、服务适配器、路线规划器、规划页面状态、导航和视图。
2. §6"路线规划算法约束"与 spec 的 Implementation Decisions 重复。spec 是路线规则的权威描述。
3. §12"测试约束"中有三条与 spec 冲突，且代码中都没有实现：
   - 服务适配器测试
   - 固定坐标样例
   - UI 测试

   spec 已把服务适配器契约测试和 UI 自动化测试列为 Out of Scope。

另外，§7"配速与预计时间约束"提到坡度和"估算精度等级"，但代码没有实现，spec 也已把坡度移入 Out of Scope。

## 要做的事

- 改写 §4：按实际的职责划分描述模块，不写具体文件路径。保留"外部边界各自保留一个协议""供应商类型停留在服务适配器内""依赖显式传递"这三条约束。
- 把 §6 精简为一句话，指向 spec 的路线规则部分，保留"候选数量有界"和"签名不持久化"的理由说明。
- 改写 §12，与 spec 的 Testing Decisions 保持一致：
  - 写明两个测试接缝和补充测试
  - 保留真机验证和人工路线质量检查
  - 删除服务适配器测试、固定坐标样例和 UI 测试三条
- §7 删除坡度和估算精度等级的描述。
- 检查 §14"已确认实施参数"等其余章节有没有引用 PRD 的地方，统一改为引用 spec。

## 验收

- ARCHITECTURE 中不再出现与代码目录结构矛盾的描述。
- 路线规则的数值只在 spec 中维护一份。
- ARCHITECTURE 中没有承诺未实现、且 spec 列为 Out of Scope 的测试。
- 全仓库没有指向 `docs/PRD.md` 的链接。

## Comments
