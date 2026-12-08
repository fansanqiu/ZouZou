# 走走视觉与无障碍走查

补验任务 `task.1e58fc4a-c80f-4e2a-9204-6959e4e8ac9f`：#484 已交 Pluso `follow-up/走走-核心页面补验.md` 与搜索复现图。最大辅助字号且键盘打开时结果可滚动、长地址仍单行省略；同条结果切到默认字号也没有距离，非已证实的大字号问题。运动设置浅色大字号和深色抽查；真机截图、旁白和触感以及有效的快速开始首页补验待做。#492 在 Pluso PR #43 的 `search-address-layout` 修复包上独立验：最大辅助字号，搜索 museum，键盘仍开，手动滚到 Renmin Avenue，点地址尾行打开该博物馆运动设置；原生 AXButton 标签含 263 米与完整地址。修后图 `follow-up/search-address-fixed.png`。未实听真机旁白。

群 grp.07314219-72ec-4ca0-951a-65a51647498e，任务 task.72fb1966-23fb-4490-bedc-0853f06c9fa9。用户 #441 要求亲测后交文档给 Pluso；#449 已回复并附 `走走-视觉与无障碍走查.md` 和 6 张截图。

- 快速开始实际点按进路线，旧验证包无 AXButton（AXGenericElement），#452 双修复包独立验收：唯一 AXButton，摘要含绕圈、35 分钟、日常骑及每公里 2:30，点按进路线；再从改设置复验 37→40、37→35，分钟值正确。#453 发更新文档和修后图；真机旁白与长地点名朗读仍待测。
- 搜索随机词出现未找到；清除图标中心下方 18 个工具坐标也能清除且不失焦。小 AX 框不证明热区不足，不列缺陷。
- `.airbuild/main-native-dial-validation` 旧包视图正确变化但 AX 为 nan；重装 Pluso #448 明确路径 `.airbuild/worktree/dial-ax/.airbuild/derived/Build/Products/Debug-iphonesimulator/走走.app` 后独立验证 37→40、37→35，AX 有分钟值。原始截图与 JSON 在 current/，真机旁白未验。两包同标识、勿混淆。未改工程或比赛包、未上传。
