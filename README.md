# 走走

面向中国大陆个人使用的 iOS 运动路线规划与导航 App。以当前精确位置为起点，在选点页确认终点，再选择步行、跑步或骑行及期望总耗时。点「开始」后自动算路并进入导航。完成首启引导后，地图浏览和地点搜索可在定位关闭时使用。

## 运行

1. 使用带 iOS 26 SDK 的 Xcode 打开 `ZouZou.xcodeproj`，选择 `ZouZou` scheme。地图使用系统 MapKit，无需另装地图 SDK 或配置地图 Key。
2. 在 `ZouZou` target 的 Signing & Capabilities 中选择自己的 Apple Developer Team。
3. 连接运行 iOS 26 或更高版本的 iPhone，选择设备后运行。

Bundle Identifier 为 `com.jinghanpeng.zouzou`。如果该标识已被其他开发者占用，请先改成自己账号下唯一的标识。

构建和单元测试命令见 [AGENTS.md](AGENTS.md#开工验证与交接)。

## 导航和历史

导航时可用面板左上方的地图模式按钮切换到隐藏地图，并在到点时收到往回走的提醒。到达终点会自动结束，也可展开导航面板点「结束」。满 5 分钟的运动会写入本机历史，可从选点页的设置查看。

## 数据服务

地图、地点搜索和步行／骑行算路统一使用 Apple MapKit，没有备用地图供应商。[MapKit 接入说明](docs/mapkit-setup.md)说明本地运行与定位权限。用户已确认在 iPhone 上可行；证据范围及回归清单见 [MapKit 真机验收](docs/mapkit-validation.md)。路线服务可用性取决于地区与网络；能显示路线不等于已验证真实可走性或可骑性。

产品术语见 [GLOSSARY](GLOSSARY.md)，技术边界见 [架构约束](docs/ARCHITECTURE.md)，地图选型见 [ADR-0002](docs/adr/0002-apple-mapkit-only.md)。旧版流程见 [Git 历史中的设计稿](https://github.com/fansanqiu/ZouZou/tree/ebfd5d9fecfc473d28f151e5a2923228a92d2987/docs/design)，迁移前的规格与工单见 [议题约定](docs/agents/issue-tracker.md#scratch)。
