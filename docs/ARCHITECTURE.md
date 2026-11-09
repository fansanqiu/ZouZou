# 项目架构约束

状态：v1.1，架构约束已确认

## 1. 架构目标

- iOS 客户端保持原生、轻量和可测试。
- 地图渲染、瓦片、地理编码、路线引擎保持可替换。
- 路线选择规则在 iOS 客户端内保持一个权威实现。
- 用户位置与第三方公共服务具有明确的数据边界。
- 首版围绕路线规划闭环组织，后续功能按验证结果扩展。

## 2. 系统边界

```text
iOS App
  ├─ Core Location：当前位置
  ├─ AVSpeechSynthesizer：中文转向播报
  ├─ MapLibre Native：地图与路线渲染
  ├─ Photon HTTPS API：终点搜索
  ├─ Valhalla HTTPS API：路线 / 替代路线 / 等时圈 / 矩阵
  ├─ Route Planner：随机候选生成、筛选与排序
  └─ Application Support JSON：收藏路线快照

MapLibre Native
  └─ OpenFreeMap 或兼容瓦片服务
```

## 3. 技术选型

### 3.1 iOS

- Swift 6。
- Deployment Target 为 iOS 26.0，使用当前 Xcode 的最新 iOS SDK 构建。
- SwiftUI 负责界面和导航。
- Observation 负责界面状态。
- Swift Concurrency 负责异步任务与取消。
- Core Location 负责定位。
- URLSession 与 Codable 负责 HTTP 和 JSON。
- MapLibre Native 通过 Swift Package Manager 集成。
- SwiftUI 使用一个轻量 `UIViewRepresentable` 封装 MapLibre 的 UIKit 地图视图。

### 3.2 公共服务

- Valhalla 公共实例提供路线能力。
- Photon 公共实例提供地理编码能力。
- OpenFreeMap 公共实例提供地图样式与瓦片。
- 所有服务端地址集中在客户端环境配置中。
- 个人使用量遵循各公共实例的合理使用政策。

## 4. 客户端分层约束

首版保持单一 App target，按职责分组：

```text
App/
Features/Planner/
Services/Location/
Services/Geocoding/
Services/Routing/
Services/Map/
Planning/
Models/
```

- `Features/Planner` 持有页面状态与用户意图。
- `Services/Location` 封装 Core Location，并输出领域坐标类型。
- `Services/Geocoding` 将 Photon 响应转换为地点领域模型。
- `Services/Routing` 将 Valhalla 响应转换为路线领域模型。
- `Services/Map` 将产品路线转换为 MapLibre 展示对象。
- `Planning` 生成候选路线并执行筛选与稳定排序。
- View 使用领域模型，供应商 SDK 类型停留在对应 Service 内。
- 外部边界各自保留一个协议，真实实现与测试替身共享该协议。
- 页面之间共享的数据通过显式依赖传递。

## 5. 外部服务契约

### 5.1 终点搜索

Photon `GET /api?q=&lat=&lon=&lang=`

返回字段：

- `id`
- `name`
- `subtitle`
- `latitude`
- `longitude`

### 5.2 路线与候选

Valhalla `POST /route`、`POST /isochrone`、`POST /sources_to_targets`

客户端领域请求：

- `origin`
- `destination`
- `activity`: `running | cycling`
- `targetDurationSeconds`
- `paceProfile`
- `locale`

客户端领域结果：

- `recommendedRouteID`
- `routes[]`
- `durationSeconds`
- `targetDeltaSeconds`
- `distanceMeters`
- `detourRatio`
- `repeatedSegmentRatio`
- `geometry`
- `status`: `matched | closest | direct`
- `explanationCode`

### 5.3 错误模型

统一返回：

- `code`
- `message`
- `retryable`
- `underlyingError`

界面根据 `code` 映射本地化文案。

## 6. 路线规划算法约束

1. 先请求直达路线。
2. 目标时长长于直达耗时时，在直达路线中点两侧生成三个随机中间点：左侧一个、右侧一个、随机侧一个。
3. 中间点偏转角采用约 `65°–115°`，距离尺度采用约 `0.75–1.0`，每次刷新重新采样。
4. 三个中间点完整路线请求并发执行；单个请求失败不取消其他成功结果。
5. 过滤重复路段比例超过 `5%` 的路线，并排除最近十条路线的稳定几何签名。
6. 按时长误差、绕行系数和重复路段比例排序。
7. 同批优先选择相互几何重合率低于 `70%` 的路线；不足三条时从其余候选按排序补足。
8. 最多返回三条路线，候选不足时返回已有结果并标注目标差值。
9. 所有阈值集中在客户端规划实现中，并由单元测试固定行为。

候选数量保持有界：单次规划最多 4 个完整路线请求、3 个返回结果。该上限用于控制延迟并遵循公共服务合理使用政策，可在真实使用数据支持下调整。

稳定路线签名通过量化并抽样路线坐标生成，不使用进程间不稳定的 Swift `Hasher`。签名仅用于本次运行内的最近十条避重，不持久化位置历史。

## 7. 配速与预计时间约束

- 路线引擎负责道路可达性、道路成本和几何。
- 产品配速模型负责跑步预计时间。
- 骑行预计时间结合路线引擎时间与用户平均速度校准。
- 坡度数据可用时纳入估算；数据缺失时响应标记估算精度等级。
- 同一次路线比较使用同一配速参数和规则版本。

## 8. 安全与隐私约束

- 首版只接入无需个人 API 密钥的公共实例。
- 客户端与公共服务只使用 HTTPS。
- 精确位置仅用于当前路线规划请求。
- 用户确认后，客户端才会向 Valhalla、Photon 和 OpenFreeMap 发送当前位置、终点坐标与地图视区。
- 本地调试日志记录耗时、状态码和规则版本，坐标采用遮盖值。
- 位置历史持久化需要独立产品功能、明确授权和删除入口。
- iOS 权限文案明确描述“从当前位置规划路线”的用途。

## 9. 可靠性与性能约束

- 用户修改输入或离开页面时取消在途规划任务。
- 搜索请求采用短延迟合并与旧请求取消。
- 用户点击“换一批”时跳过路线结果缓存并重新随机生成候选。
- 规划请求设定总超时；部分候选成功时返回可用结果。
- 供应商响应映射为稳定领域错误。
- 首版性能目标：搜索结果通常在 1 秒内返回；路线规划通常在 3–8 秒内返回。实际表现由公共服务状态共同决定。

## 10. 本地收藏约束

- 收藏使用 `Codable` 与原子文件写入，保存到 Application Support 下单一 JSON 文件，不新增数据库依赖。
- 每个收藏保存完整路线、原始起终点、终点名称、运动方式、配速或速度、目标时长与保存时间。
- 查看收藏只读取快照并驱动地图展示，不调用路线服务。
- 删除收藏后立即写回文件；写入失败时保留内存数据并向界面报告错误。
- 收藏文件损坏时不覆盖原文件，界面报告读取错误。

## 11. 语音导航约束

- Valhalla 适配器把各路段的 maneuver、道路名和 shape index 转换为稳定的 `NavigationStep` 领域模型。
- 服务端中文指令不可依赖；客户端依据 maneuver 类型生成中文指令并保留道路名。
- 导航进度使用当前位置与路线几何的最近点计算，单次更新对路线点做线性扫描。
- 开始导航的起点距离上限为 `200 米`；偏航阈值为 `60 米`，连续两次超限后触发重算。
- 重算调用同一 `RoutePlanner`，起点改为当前位置，目标时长为 `max(60 秒, 原目标总时长 - 已运动时长)`；暂停时间不计入已运动时长。
- Core Location 使用 `bestForNavigation`、fitness 活动类型和后台位置更新；AVAudioSession 使用 spoken-audio 播放模式。
- `UIBackgroundModes` 仅声明 `location` 与 `audio`，不申请“始终”定位权限。
- 新路线保存导航步骤；旧收藏缺少步骤时使用路线几何生成基础左右转提示。
- 导航只在用户明确开始后持续定位，暂停或结束时停止持续定位。

## 12. 测试约束

- 纯 Swift 单元测试覆盖输入校验、时长容差、绕行过滤、稳定排序、`70%` 重合筛选、最近签名排除和收藏 JSON 编解码。
- 服务适配器测试覆盖成功、空结果、限流、超时和供应商错误。
- 固定坐标样例覆盖跑步、骑行、目标短于直达路线和目标显著偏长。
- UI 测试覆盖定位授权、终点搜索、规划成功和错误重试。
- 真实设备验证定位权限与地图交互。
- 在个人常用地区抽取代表性路线进行人工质量检查。
- 模拟器验收覆盖换一批、收藏持久化、查看原始路线和删除收藏。

## 13. 依赖与变更约束

- 客户端第三方依赖首版仅包含 MapLibre Native。
- 新依赖需要说明系统框架与现有依赖无法覆盖的能力。
- 外部 API 通过适配层接入，View 与 ViewModel 使用领域模型。
- 外部响应只通过适配器进入领域模型。
- 路线规则拥有独立版本号，本地日志记录版本号。
- OSM、OpenFreeMap、MapLibre 和其他数据源的署名随产品发布。

## 14. 已确认实施参数

1. 跑步配速与骑行平均速度均由用户在规划时选择。
2. 用户授权应用向 Valhalla、Photon 与 OpenFreeMap 发送精确位置、终点坐标与地图视区。
