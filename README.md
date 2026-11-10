# 走走

个人使用的 iOS 跑步与骑行路线规划 App。输入期望总时长、配速或速度和终点后，应用从当前位置或地图选定起点生成优先直达的路线。

## 运行

1. 使用 Xcode 打开 `ZouZou.xcodeproj`。
2. 在 `ZouZou` target 的 Signing & Capabilities 中选择自己的 Apple Developer Team。
3. 连接运行 iOS 26 或更高版本的 iPhone，选择设备后运行。

Bundle Identifier 为 `com.sanqiu.routeplanner`。如果该标识已被其他开发者占用，请先改成自己账号下唯一的标识。

## 数据服务

应用使用 OpenFreeMap 和 Valhalla 的公共服务，以及 Apple 地图（MapKit）的地点搜索。首次启动会说明精确位置、终点坐标和地图视区的传输范围。公共服务没有可用性保证，个人使用也需要控制请求频率。

产品范围见 [v3 spec](.scratch/zouzou-v3/spec.md)（在 [v2 spec](.scratch/zouzou-v1/spec.md) 基础上修改），术语见 [GLOSSARY](GLOSSARY.md)，技术约束见 [架构约束](docs/ARCHITECTURE.md)。
