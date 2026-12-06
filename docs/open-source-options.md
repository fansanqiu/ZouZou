# 开源地图与路线方案评估

状态：历史开源方案评估，保留选型背景

调研日期：2026-08-25；2026-11-11 补充当时接入状态

2026-11-11 曾按用户决策改用高德地图、搜索和步骑行算路；原 MapLibre + OpenFreeMap + Apple MapKit 搜索 + Valhalla 当时保留为「个人版备用」。Photon 是更早的候选，2026-11-11 的实现已不使用。下文的推荐、许可证和公共服务政策是当时的记录，未重新核验，不代表当前依赖。

当时的接入与验收见 [高德接入存档](archive/amap-setup.md)。现行方案只用 Apple MapKit，见 [ADR-0002](adr/0002-apple-mapkit-only.md) 和 [MapKit 接入说明](mapkit-setup.md)。

## 1. 评估目标

为 iOS 跑步与骑行路线规划产品选择以下能力：

- 原生地图渲染
- 地图瓦片与样式
- 跑步、步行和骑行路线计算
- 替代路线、等时圈和矩阵计算
- 终点搜索与反向地理编码
- 公共实例与自托管之间的迁移能力

## 2. 候选方案

| 方案 | 定位 | 许可证 | 与本项目的匹配度 | 结论 |
| --- | --- | --- | --- | --- |
| MapLibre Native | iOS/Android 原生矢量地图渲染 | BSD-2-Clause | 官方支持 iOS 和 Swift Package；负责渲染，路线能力由独立服务提供 | 采用 |
| OpenFreeMap | OSM 矢量瓦片、样式和公开实例 | MIT；地图数据遵循 OSM 许可 | 支持 MapLibre、无 API Key、允许商业使用；公开实例暂无 SLA | 个人使用采用 |
| Valhalla | OSM 路由引擎 | MIT | 支持步行、骑行、替代路线、等时圈、矩阵、动态成本；可自托管，也可在移动端使用 | 首选路线引擎 |
| Photon | OSM 地理编码 | Apache-2.0 | 支持输入联想、多语言、位置偏置和反向地理编码；可自托管 | 首选地理编码引擎 |
| GraphHopper | OSM 路由引擎 | Apache-2.0 | 路线、等时圈、自定义模型和丰富运动配置完整；服务端基于 Java | 备选路线引擎 |
| openrouteservice | GraphHopper 分支及托管 API | GPL-3.0 / LGPL-3.0 | 骑行、步行、远足、等时圈和矩阵完整；公共 API 适合原型，生产容量受套餐约束 | 快速原型备选 |
| OSRM | 高性能 OSM 路由引擎 | BSD-2-Clause | A 到 B 路线与矩阵性能优秀；官方快速路径以驾车配置为中心，运动路线与等时圈需要更多定制 | 当前不选 |

## 3. 当时推荐的组合

### iOS 客户端

- MapLibre Native：地图渲染、路线折线、起终点和候选路线展示。
- Core Location：当前位置和定位授权。
- SwiftUI：产品界面。
- URLSession + Codable：网络与数据解析。

### 公共服务

- Valhalla：跑步/步行与骑行路线、替代路线、等时圈、矩阵。
- Photon：终点搜索和反向地理编码。
- iOS 客户端：生成候选路线、控制目标时长误差、执行非绕行约束。

### 地图数据

- 个人使用：OpenFreeMap 公共样式与瓦片。
- 服务需求增长时：OpenFreeMap 自托管，或选择兼容 MapLibre Style Specification 的瓦片服务。
- 地图界面持续展示 OpenStreetMap 与瓦片方案要求的署名。

## 4. 选择理由

1. MapLibre 与 Valhalla 的宽松许可证适合闭源或开源 iOS 产品。
2. 渲染、路线、地理编码保持独立边界，可分别替换供应商。
3. Valhalla 的动态成本、替代路线、等时圈和矩阵适合实现“目标时长 + 固定终点”。
4. 路线候选与目标时长匹配属于本产品逻辑，个人使用版放在客户端可减少部署与维护。
5. 客户端保持原生 SwiftUI 与系统框架，第三方依赖仅保留 MapLibre Native。

## 5. 个人使用边界

- Valhalla 公共演示服务遵循合理使用政策，个人请求保持有界。
- Photon 公共演示服务允许合理规模使用，并可能执行限流。
- OpenFreeMap 公共实例提供免费访问且暂无 SLA。
- OSM 数据和地图样式的署名始终在地图界面可见。
- 用户确认后，精确位置与终点坐标发送给对应公共服务。
- 使用范围扩展至其他用户时，架构升级为 BFF、自托管实例或带服务保证的供应商。

## 6. 官方资料

- [MapLibre Native](https://github.com/maplibre/maplibre-native)
- [MapLibre Native 开发文档](https://maplibre.org/maplibre-native/docs/book/)
- [OpenFreeMap](https://openfreemap.org/)
- [Valhalla](https://valhalla.github.io/valhalla/)
- [GraphHopper](https://github.com/graphhopper/graphhopper)
- [openrouteservice](https://openrouteservice.org/services/)
- [OSRM](https://github.com/Project-OSRM/osrm-backend)
- [Photon](https://github.com/komoot/photon)
