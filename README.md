# 走走

面向中国大陆个人使用的 iOS 跑步与骑行路线规划 App。选好起终点和运动方式后，可以规划步行、跑步或骑行路线；没有精确定位时，也可在地图上手动设起点。

## 运行

1. 使用 Xcode 打开 `ZouZou.xcodeproj`。地图使用系统 MapKit，无需另装 SDK 或配置地图 Key。
2. 在 `ZouZou` target 的 Signing & Capabilities 中选择自己的 Apple Developer Team。
3. 连接运行 iOS 26 或更高版本的 iPhone，选择设备后运行。

Bundle Identifier 为 `com.sanqiu.routeplanner`。如果该标识已被其他开发者占用，请先改成自己账号下唯一的标识。

## 结束运动

运动中展开底部面板，点一次「结束」就会进入原有的结束卡片，不用长按，也没有确认弹窗。到达终点仍会自动结束；历史记录规则不变。

## 数据服务

地图、地点搜索和步行／骑行算路统一使用 Apple MapKit，没有备用地图供应商。[MapKit 接入说明](docs/mapkit-setup.md)说明本地运行、数据服务同意及定位权限。用户已确认在 iPhone 上可行；证据范围及回归清单见 [MapKit 真机验收](docs/mapkit-validation.md)。路线服务可用性取决于地区与网络；能显示路线不等于已验证真实可走性或可骑性。

产品术语见 [GLOSSARY](GLOSSARY.md)，技术边界见 [架构约束](docs/ARCHITECTURE.md)，地图选型见 [ADR-0002](docs/adr/0002-apple-mapkit-only.md)。[v24 流程设计](docs/design/flow-v24/design.md)、[v25 设计稿](docs/design/flow-v25/design.md)和 `.scratch/` 下的旧规格均保留为历史参考，不是当前地图行为的依据。
