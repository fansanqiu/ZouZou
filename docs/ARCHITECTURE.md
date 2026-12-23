# 项目架构约束

## 架构速查表

Xcode 导航栏与磁盘使用相同的目录层级。`ZouZou/Info.plist` 由 App target 的构建设置读取，资源目录见 [Resources](../ZouZou/Resources)。

| 产品术语 | 源码入口与状态归属 | 现有测试入口 |
| --- | --- | --- |
| App 启动、首启引导 | [`ZouZouApp.swift`](../ZouZou/App/ZouZouApp.swift) 的 `RootView` 持有 [`OnboardingState`](../ZouZou/Features/Onboarding/OnboardingView.swift)，完成后显示 [`ContentView`](../ZouZou/App/ContentView.swift)。`ContentView` 组装规划、导航和系统适配，连接跨功能流程。 | [`OnboardingTests.swift`](../ZouZouTests/Features/Onboarding/OnboardingTests.swift) 覆盖引导完成、持久化及通知授权结果。 |
| 选点页、大头针取址、最近使用 | [`DestinationPickerView`](../ZouZou/Features/Planning/DestinationPicker/DestinationPickerView.swift) 展示选点与搜索。[`DestinationPickerState`](../ZouZou/Features/Planning/DestinationPicker/DestinationPickerState.swift) 持有关键词、搜索结果、大头针地址和请求生命周期，经 [`PlaceSearching`](../ZouZou/Features/Planning/DestinationPicker/PlaceSearching.swift) 调用 [`MapKitPlaceService`](../ZouZou/Map/Services/MapKitPlaceService.swift)。[`PlannerModel`](../ZouZou/Features/Planning/PlannerModel.swift) 管理起点、确认终点与规划流程，[`PreferenceStore`](../ZouZou/Features/Planning/PreferenceStore.swift) 保存最近使用、运动设置和上次出发。 | [`DestinationPickerStateTests.swift`](../ZouZouTests/Features/Planning/DestinationPicker/DestinationPickerStateTests.swift) 覆盖搜索偏置、停稳取址、迟到响应和大头针文案。[`PlannerModelTests.swift`](../ZouZouTests/Features/Planning/PlannerModelTests.swift) 覆盖确认终点、运动设置、规划及地点适配。 |
| 运动设置、滚轮列与拖影 | [`SportSettingsView.swift`](../ZouZou/Features/Planning/SportSettings/SportSettingsView.swift) 通过 [`DurationArcRuler.swift`](../ZouZou/Features/Planning/SportSettings/DurationArcRuler.swift) 处理时长交互，并将读数交给 [`DurationOdometerView.swift`](../ZouZou/Features/Planning/SportSettings/DurationOdometerView.swift)。后者包含滚轮列进位、弹簧动画状态与分层拖影。期望总耗时、时长下限和直达路线预取由 [`PlannerModel`](../ZouZou/Features/Planning/PlannerModel.swift) 持有。 | [`DurationOdometerTests.swift`](../ZouZouTests/Features/Planning/SportSettings/DurationOdometerTests.swift) 覆盖读数格式、进位、拖影强度和布局。[`PlannerModelTests.swift`](../ZouZouTests/Features/Planning/PlannerModelTests.swift) 覆盖弧形刻度尺样式和规划输入。 |
| 候选路线排序、绕圈、换一批 | [`RoutePlanner.swift`](../ZouZou/Domain/Routing/RoutePlanner.swift) 实现路线筛选、排序和批次生成。[`PlannerModel`](../ZouZou/Features/Planning/PlannerModel.swift) 持有本次批次、选中的路线、近期签名和请求生命周期。 | [`RoutePlannerTests.swift`](../ZouZouTests/Domain/Routing/RoutePlannerTests.swift) 中的 `prefersTargetDurationOverDetour` 等用例覆盖目标时长、重复路段与绕圈。同文件也覆盖导航重算。 |
| 选点手势、惯性、路线绘制、图钉、跟随与总览 | [`MapView.swift`](../ZouZou/Map/Live/MapView.swift) 封装 `MKMapView`，[`RouteMapViewCoordinator.swift`](../ZouZou/Map/Live/RouteMapViewCoordinator.swift) 管理同一个地图实例、场景切换与路线框选。[`PickerMapCamera.swift`](../ZouZou/Map/Live/PickerMapCamera.swift) 持有手势识别器、大头针锚点、惯性与停稳回调，镜头计算见 [`PlannerMapCamera.swift`](../ZouZou/Map/Live/PlannerMapCamera.swift)。[`NavigationMapCamera.swift`](../ZouZou/Map/Live/NavigationMapCamera.swift) 管理 MapKit 跟随与缩放区间，定义总览计算，导航镜头模式由 [`ContentView`](../ZouZou/App/ContentView.swift) 持有。[`RouteMapDrawing.swift`](../ZouZou/Map/Live/RouteMapDrawing.swift) 更新路线高亮和终点图钉、提供点击选线与框选几何。 | [`PickerMapGestureTests.swift`](../ZouZouTests/Map/Live/PickerMapGestureTests.swift) 覆盖手势切换、锚点与惯性，[`PlannerMapViewportTests.swift`](../ZouZouTests/Map/Live/PlannerMapViewportTests.swift) 覆盖视区和预览框选条件。[`NavigationPanelTests.swift`](../ZouZouTests/Features/Navigation/NavigationPanelTests.swift) 覆盖镜头模式与 `NavigationFollowZoomTests`。[`RouteMapDrawingTests.swift`](../ZouZouTests/Map/Live/RouteMapDrawingTests.swift) 覆盖绘制切换与终点旁白状态，另见 [`MapKitRouteServiceTests.swift`](../ZouZouTests/Map/Services/MapKitRouteServiceTests.swift)。 |
| 导航面板、换一条、播报音量 | [`NavigationPanelPresentation.swift`](../ZouZou/Features/Navigation/NavigationPanelPresentation.swift) 管理档位、测高接线和到点提醒授权弹窗，[`NavigationOverlay.swift`](../ZouZou/Features/Navigation/NavigationOverlay.swift) 绘制读数和操作。[`ContentView`](../ZouZou/App/ContentView.swift) 切换地图与隐藏舞台，面板与地图共用 [`PanelGeometry`](../ZouZou/App/PanelGeometry.swift)。[`NavigationController`](../ZouZou/Features/Navigation/Navigation.swift) 持有导航会话与进度，[`RouteRefresh`](../ZouZou/Features/Navigation/RouteRefresh.swift) 实现换一条，[`VoiceAnnouncer`](../ZouZou/Features/Navigation/Voice/VoiceAnnouncer.swift) 管理播报和音量。 | [`NavigationPanelTests.swift`](../ZouZouTests/Features/Navigation/NavigationPanelTests.swift) 中的 `NavigationPanelTests`、`NavigationPanelDetentTests`、`NavigationButtonColumnLayoutTests` 和 `NavigationPanelGrowthTests` 覆盖读数、档位与布局。另见 [`RouteRefreshTests.swift`](../ZouZouTests/Features/Navigation/RouteRefreshTests.swift)、[`VoiceAnnouncerTests.swift`](../ZouZouTests/Features/Navigation/Voice/VoiceAnnouncerTests.swift)。 |
| 隐藏地图、到点提醒 | [`HiddenMapLogic.swift`](../ZouZou/Features/Navigation/HiddenMap/HiddenMapLogic.swift) 定义提醒时刻。[`HiddenMapReminderCoordinator`](../ZouZou/Features/Navigation/HiddenMap/HiddenMapNotifications.swift) 持有授权和排定状态，由 [`ContentView`](../ZouZou/App/ContentView.swift) 创建并传给 [`HiddenMapStage`](../ZouZou/Features/Navigation/HiddenMap/HiddenMapView.swift)。`HiddenMapStage` 持有到点、提示条及震动触发状态。[`UserNotificationScheduler`](../ZouZou/System/UserNotificationScheduler.swift) 调用系统通知。 | [`HiddenMapTests.swift`](../ZouZouTests/Features/Navigation/HiddenMap/HiddenMapTests.swift) 中的 `deadlineIsHalfOfTheDuration`、`enteringSchedulesOnceWhenAuthorized` 等用例覆盖提醒时刻、授权和调度。接近出发点的方向提示见 [`HiddenMapProximityTests.swift`](../ZouZouTests/Features/Navigation/HiddenMap/HiddenMapProximityTests.swift)。 |
| 结束卡片、历史记录 | [`ContentView`](../ZouZou/App/ContentView.swift) 在导航结束时生成记录并持有 [`EndCardSession`](../ZouZou/Features/Navigation/EndCard/EndCard.swift)。[`History.swift`](../ZouZou/Features/History/History.swift) 定义 `HistoryRecord` 与本地 `HistoryStore`，[`HistoryView`](../ZouZou/Features/History/HistoryView.swift) 持有读取后的列表。[`RouteThumbnail`](../ZouZou/Map/RouteThumbnail.swift) 供历史和结束卡片共用。 | [`HistoryTests.swift`](../ZouZouTests/Features/History/HistoryTests.swift) 中的 `HistoryStoreTests`、`HistoryCodingTests` 等覆盖存储、编码和展示数据。结束条件及卡片读数见 [`EndCardTests.swift`](../ZouZouTests/Features/Navigation/EndCard/EndCardTests.swift)。 |
| 设置、关于、用户条款、隐私政策 | [`UserCenterView.swift`](../ZouZou/Features/Settings/UserCenterView.swift) 提供各二级页面和历史入口，[`WebPageModel`](../ZouZou/Features/Settings/WebPageModel.swift) 持有条款与隐私政策的加载状态。 | [`UserCenterTests.swift`](../ZouZouTests/Features/Settings/UserCenterTests.swift)。 |
| 共用主题、按钮、开始导航过场 | [`Formatting.swift`](../ZouZou/DesignSystem/Formatting.swift) 包含 `AppTheme`、`Theme` 和格式化入口。过场时序、展示和 Metal 渲染见 [DesignSystem](../ZouZou/DesignSystem)。[`LiquidGlassSweepCoordinator`](../ZouZou/DesignSystem/LiquidGlassSweep.swift) 管理进行中的过场，[`ContentView`](../ZouZou/App/ContentView.swift) 持有协调器并负责导航挂载。 | [`StartTransitionTests.swift`](../ZouZouTests/DesignSystem/StartTransitionTests.swift) 覆盖过场时序、取消和规划衔接。 |
| 坐标、地点、运动方式与配速 | 领域层定义 [`Coordinate`](../ZouZou/Domain/Coordinate.swift)、[`Place` 与 `PlaceCategory`](../ZouZou/Domain/Place.swift)、[`Activity`](../ZouZou/Domain/Activity.swift)、[`Pace`](../ZouZou/Domain/Pace.swift)、[`TargetDuration`](../ZouZou/Domain/TargetDuration.swift) 和共用的 [`AppError`](../ZouZou/Domain/AppError.swift)。MapKit 坐标转换见 [`CoordinateConversion.swift`](../ZouZou/Map/Services/CoordinateConversion.swift)。 | [`PlannerModelTests.swift`](../ZouZouTests/Features/Planning/PlannerModelTests.swift) 覆盖规划输入及偏好兼容。[`HistoryTests.swift`](../ZouZouTests/Features/History/HistoryTests.swift) 的 `HistoryCodingTests` 覆盖历史记录解码及往旧文件追加。 |
| 地点搜索接口与规划偏好 | 选点页的搜索和大头针命名接口是 [`PlaceSearching`](../ZouZou/Features/Planning/DestinationPicker/PlaceSearching.swift)。规划功能定义 [`PlannerMode`](../ZouZou/Features/Planning/PlannerMode.swift) 和 [`LastDeparture`](../ZouZou/Features/Planning/LastDeparture.swift)，由 [`PreferenceStore`](../ZouZou/Features/Planning/PreferenceStore.swift) 持久化。 | [`DestinationPickerStateTests.swift`](../ZouZouTests/Features/Planning/DestinationPicker/DestinationPickerStateTests.swift) 覆盖搜索与取址。[`PlannerModelTests.swift`](../ZouZouTests/Features/Planning/PlannerModelTests.swift) 覆盖旧偏好升级。 |
| 路线请求、批次结果与导航输入 | 路线领域定义 [`RoutePlanRequest`](../ZouZou/Domain/Routing/RoutePlanRequest.swift)、[`RouteProvider`](../ZouZou/Domain/Routing/RouteProvider.swift)、[`RawRoute`](../ZouZou/Domain/Routing/RawRoute.swift)、[`NavigationStep`](../ZouZou/Domain/Routing/NavigationStep.swift) 及 [`RoutePlan`、`RouteCandidate` 和 `RouteMatch`](../ZouZou/Domain/Routing/RoutePlan.swift)。[`NavigationContext`](../ZouZou/Features/Navigation/NavigationContext.swift) 是启动导航会话的输入。 | [`RoutePlannerTests.swift`](../ZouZouTests/Domain/Routing/RoutePlannerTests.swift) 和 [`RouteRefreshTests.swift`](../ZouZouTests/Features/Navigation/RouteRefreshTests.swift) 覆盖规划与重算。`RouteRefreshTests` 复用 [`PlannerModelTests.swift`](../ZouZouTests/Features/Planning/PlannerModelTests.swift) 中的 `StubRouteProvider`。 |
| 定位权限、模糊位置与精确位置 | [`LocationService`](../ZouZou/System/LocationService.swift) 将 Core Location 授权、精度与位置映射到 [`LocationState`](../ZouZou/System/LocationState.swift)，供规划页面使用。 | [`PlannerModelTests.swift`](../ZouZouTests/Features/Planning/PlannerModelTests.swift) 覆盖定位授权与手动起点。 |

地图选型见 [ADR-0002](adr/0002-apple-mapkit-only.md)，本地运行及数据说明见 [MapKit 接入说明](mapkit-setup.md)，用户确认及回归范围见 [MapKit 真机验收](mapkit-validation.md)。产品术语见 [GLOSSARY](../GLOSSARY.md)。旧设计与 `.scratch/` 规格不作为当前实现依据。

## 系统边界

- iOS 26+、Swift 6、SwiftUI、Observation 和 Swift Concurrency。各地区共用 Apple MapKit 作为底图、地点搜索、逆地理编码和路线服务。Core Location 负责定位，AVSpeechSynthesizer 负责导航播报。
- 单一 App target；SwiftUI 通过 `UIViewRepresentable` 封装 `MKMapView`。地图视图和服务适配器与 MapKit 框架交互，MapKit 类型不跨入路线规划、页面状态、存储和导航；这些模块使用 `Coordinate`、`Place`、`RawRoute` 和 `NavigationStep` 等领域模型。
- 路线规划器接收 `RouteProvider`。`PlannerModel` 接收规划器和偏好存储，并将定位变更传给选点状态。选点状态接收 `PlaceSearching`。导航控制器可注入重算并关闭系统服务。外部依赖通过这些接缝替换，路线规则与导航几何仍由应用实现。

## 搜索与算路

- 地点搜索使用 `MKLocalSearch`，可按可用位置或主动浏览后停稳的大头针坐标偏置。保留 MapKit 返回顺序，让明确的跨城查询仍按相关性呈现。落针使用 `MKReverseGeocodingRequest` 命名，未具名的底图兴趣点先用 `MKMapItemRequest` 查详情。
- 领域模型与 Core Location 使用 WGS-84。MapKit 坐标适配根据上海实测处理 GCJ-02。现有判定使用经纬度矩形及部分排除范围，判定范围外原样传递 WGS-84。矩形可覆盖中国大陆以外的地点，使用范围和坐标是否对齐须按地区真机验证。相关实现与回归见 [坐标适配](../ZouZou/Map/Services/CoordinateConversion.swift)和 [MapKit 真机验收](mapkit-validation.md)。
- 每段 `MKDirections.Request` 显式指定 `.walking` 或 `.cycling`。跑步和步行都请求 `.walking`。路线方式以本次请求为准，服务返回的交通方式标签不是显示依据。没有驾车或其他服务的自动回退。
- 直达是单段路线，使用 Apple 返回的首条路线作为基线，不保证全局最快。步行和骑行直达优先用 Apple 返回的有效预计用时，否则按配速估算；跑步直达、绕行和绕圈按距离与用户配速换算。路线几何和距离来自服务响应。
- 普通规划至多计算 1 条直达与 3 条单中间点候选；绕圈每组至多 3 条双中间点候选，当第一组无合格路线时最多再试一组，服务错误不触发该重试。相邻点各发一次请求，普通批次至多 7 次请求，绕圈至多 18 次（含一次重试），不含另起的批次或导航重算。每批最多返回三条路线，按目标时长、重复路段与多样性筛选。换一批重新生成中间点，用稳定的坐标签名避开本次运行最近十条路线；签名不持久化。
- 分段内部按顺序请求，不同候选可以并发。每段请求设 8 秒超时，不是整批总时限；取消会终止在途段及后续段。拒绝端点偏差超过 100 米或相邻段接缝超过 1 米的路线；环线首尾相距超过 1 米也会被拒绝。不绘制虚构连线。可用候选保留；无可用路线或服务故障按领域错误提示。[Apple 文档](https://developer.apple.com/documentation/mapkit/mkdirections)说明频繁请求可能被限流。
- 选点状态持有搜索和取址请求，规划模型持有时长下限预取和路线规划请求。运动设置并发预取三种运动方式的直达路线，开始时可复用本次运动方式的合格结果。离开相关页面或请求输入失效时，取消或作废旧请求，避免迟到结果覆盖当前状态。

## 定位、数据服务与存储

- 地图浏览和搜索独立于定位授权。现行界面以当前精确位置作为规划起点，实时导航也需要精确定位。模型保留手动起点及相应测试，App 界面没有设置手动起点的入口。原授权与规划决定见 [ADR-0002](adr/0002-apple-mapkit-only.md)。
- 首启引导第二屏请求使用期间的定位权限，获得授权才能继续。第三屏先记录引导完成，再请求通知权限。进入主界面后直接加载地图，已获定位授权时选点页也读取当前位置。地图服务接收所需视区、搜索词和坐标。历史记录在本机保存规划路线与实际轨迹，不上传。
- 本机保存运动方式、时长、规划方式、最近使用、上次出发和历史记录。升级时不保留来源不明的地点坐标。启动时清理旧收藏文件。

## 语音导航约束

- 运动设置确认后自动选用规划推荐路线进入导航。MapKit 适配器把路线步骤映射到 `NavigationStep` 和统一折线下标；到达判定使用实际终点。
- 导航进度使用当前位置与路线几何的最近点计算，单次更新对路线点做线性扫描。
- 开始导航的起点距离上限为 `200 米`；精度差于 `50 米` 的定位结果忽略不用。
- 偏航按连续两次定位判断：小偏航进入引导返回，只提示返回原路线、不重算；大偏航触发重算。阈值与重复间隔见 `NavigationGeometry` 与 `NavigationController`。
- 重算调用同一路线规划器，起点改为当前位置，期望总耗时为剩余目标时长（期望总耗时 − 已运动时长），直接采用推荐路线；剩余目标时长不大于零时只走直达路线。绕圈路线重算时终点仍为起点：离起点不到绕圈半径且剩余目标时长不少于绕圈时长下限时按绕圈重算，否则按点到点规则返回起点。
- 到达判定要求已出发至少 10 秒、已有实际位移且距终点 30 米以内。点到点还要求沿路线的剩余距离小于全程一半。绕圈还要求实际走过至少路线距离的 80%，且途中离开过起点超过 100 米。
- Core Location 使用 `bestForNavigation`、fitness 活动类型和后台位置更新；AVAudioSession 使用 spoken-audio 播放模式。
- `UIBackgroundModes` 仅声明 `location` 与 `audio`，不申请“始终”定位权限。
- 导航控制器只在用户明确开始后启用其持续定位，停止或到达时结束该控制器的定位和播报；选点页位置服务及地图蓝点另有定位生命周期，停止导航不等于整个应用停止定位。

## 验证

单元测试注入外部服务替身，覆盖选路、MapKit 分段合并和坐标适配、导航及页面状态。底图、地点服务和路线在各地的可用性通过实地真机回归验证，已有证据与清单见 [MapKit 真机验收](mapkit-validation.md)。
