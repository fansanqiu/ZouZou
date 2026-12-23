---
status: accepted
date: 2026-12-06
amended: 2026-12-08
supersedes: 0001-amap-default-with-personal-backup.md
---

# 仅使用 Apple MapKit

## 2026-12-23 现行实现

- **支持全球使用是选用 Apple MapKit 的核心原因之一。** 走走在中国大陆及其他地区共用一套底图、地点搜索、逆地理编码和步行／骑行算路接入。各项服务覆盖按实际使用地区核验。[MapKit 真机验收](../mapkit-validation.md)
- 现行界面用当前精确位置作为规划起点，实时导航同样需要精确定位。规划模型中的手动起点只在测试中调用。此条更新下文的手动起点约定。[规划模型](../../ZouZou/Features/Planning/PlannerModel.swift)
- 完成首启引导后直接加载地图。系统定位授权在引导第二屏请求。已完成引导的用户在定位关闭时仍可浏览地图和搜索地点。首启各阶段的授权规则见 [ADR-0005 的现行实现](0005-onboarding-completion-independent-of-permissions.md#2026-12-23-现行实现)。

## 2026-12-06 决策背景

走走面向中国大陆个人使用，只有一个 App、一条发布线。之前同时维护默认地图与需手动切换的个人版备用，涉及不同 SDK、构建配置和数据服务同意流程。2026-12-06 13:17，用户在消息 463 确认 Apple MapKit 在 iPhone 上可行，并要求只保留 Apple 地图。证据范围见 [MapKit 真机验收](../mapkit-validation.md)。

## 决策

- 底图、地点搜索、逆地理编码、步行和骑行算路统一用系统 MapKit。不保留供应商切换、备用地图、第三方地图 SDK 或地图 Key。
- 跑步使用步行请求；骑行使用骑行请求，不以驾车代替，也不把 Apple 返回的交通方式标签当作实际可骑的证据。
- 不设地图服务同意流程：启动即加载地图。系统定位权限只在需要当前位置的动作里请求；允许手动指定起点规划，实时导航仍需精确定位。
- 2026-12-08 修订：原决策第三条要求「Apple 地图服务须单独取得同意，旧服务同意不能代替」，该同意流程连同旧方案的同意一起被移除，见 [首启与权限解耦](0005-onboarding-completion-independent-of-permissions.md) 与 [同意卡移除记录](https://github.com/fansanqiu/ZouZou/blob/ebfd5d9fecfc473d28f151e5a2923228a92d2987/docs/design/r1-r6/r1-home/consent-removal-1208.md)。

## 影响与限制

本地构建不再需要外部地图依赖，选路与导航仍使用应用的领域模型。实际覆盖、限流与路线质量受当地网络和 Apple 服务影响；失败时如实提示，不自动回退，也不因地图切换等待账号、分享或触发 TestFlight 上传。参见[接入说明](../mapkit-setup.md)和[架构](../ARCHITECTURE.md)。原选型及验收记录保留在 [ADR-0001](0001-amap-default-with-personal-backup.md) 和[高德接入存档](../archive/amap-setup.md)。
