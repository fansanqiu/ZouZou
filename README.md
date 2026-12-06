# 走走

面向中国大陆个人使用的 iOS 跑步与骑行路线规划 App。输入期望总时长、配速或速度和终点后，应用从当前精确位置生成优先直达的路线。

## 运行

1. 按 [高德接入说明](docs/amap-setup.md) 安装本地 SDK 并配置 iOS Key，再使用 Xcode 打开 `ZouZou.xcodeproj`。
2. 在 `ZouZou` target 的 Signing & Capabilities 中选择自己的 Apple Developer Team。
3. 连接运行 iOS 26 或更高版本的 iPhone，选择设备后运行。

Bundle Identifier 为 `com.sanqiu.routeplanner`。如果该标识已被其他开发者占用，请先改成自己账号下唯一的标识。

## 数据服务

真机默认使用高德地图、搜索与步骑行算路。选点页右下角可切换到「个人版备用」，保留 OpenFreeMap 底图、Apple 地点搜索和 Valhalla 公共算路服务。两种方案分别说明位置、搜索词和地图视区的传输范围并取得同意。arm64 模拟器使用个人版；高德实机验收和本地依赖限制见 [高德接入说明](docs/amap-setup.md)。

产品行为以 [GLOSSARY](GLOSSARY.md) 的术语和 [v24 流程设计](docs/design/flow-v24/design.md) 为准，技术边界见 [架构约束](docs/ARCHITECTURE.md)，地图方案取舍见 [ADR-0001](docs/adr/0001-amap-default-with-personal-backup.md)。`.scratch/` 下的 v1–v3 spec 是迁移到 GitHub Issues 前的历史记录，其中时长上限、到达半径等数值已被 v24 流程取代。历史调研保留原日期与上下文，当前接入及已验证范围以 [高德接入说明](docs/amap-setup.md) 为准。
