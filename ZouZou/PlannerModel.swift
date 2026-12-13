import Foundation
import Observation

/// 页面阶段：首页（全屏地图，App 打开时的页面）→ 运动设置（半屏）→ 算路中（地图上的卡片）→ 失败（同一张卡片）。
/// 算路成功后回到 `.home`，由界面直接进入导航。
enum PlannerPage: Equatable {
    case home
    case settings
    case calculating
    case failed
}

/// 大头针下面那一行地址的三种状态。
enum PinAddress: Equatable {
    /// 地图停下后正在反向地理编码（地图移动期间保留上一次的文字）。
    case resolving
    case resolved(String)
    /// 查不到名称：显示坐标。
    case failed(Coordinate)
}

/// 首页定位入口与「定位未开启」弹窗的唯一文案来源：入口标签、弹窗标题、描述、取消按钮和设置去向都从这里来。
struct LocationNotice: Equatable, Sendable {
    var entryLabel: String
    var title: String
    var detail: String
    var cancelLabel: String
    var settingsDestination: SettingsDestination

    enum SettingsDestination: Equatable, Sendable {
        /// 走走的系统设置页；系统定位总开关没有公开深链，真正路径写在 `detail` 里。
        case app
    }
}

private extension LocationNotice {
    static let denied = LocationNotice(
        entryLabel: "未开启定位",
        title: "未开启定位",
        detail: "仍可把地图上的点设为起点继续规划；实时导航需要定位。",
        cancelLabel: "这次先不开启",
        settingsDestination: .app
    )

    static let servicesOff = LocationNotice(
        entryLabel: "定位服务已关闭",
        title: "定位服务已关闭",
        detail: "在「设置 › 隐私与安全性 › 定位服务」打开它。仍可把地图上的点设为起点继续规划；实时导航需要定位。",
        cancelLabel: "先不开定位服务",
        settingsDestination: .app
    )

    static let approximate = LocationNotice(
        entryLabel: "只开启了大致位置",
        title: "只开启了大致位置",
        detail: "在「设置 › 隐私与安全性 › 定位服务 › 走走」打开「精确位置」。仍可把地图上的点设为起点继续规划；实时导航需要精确位置。",
        cancelLabel: "先不开精确位置",
        settingsDestination: .app
    )
}

extension LocationNotice {
    /// 定位状态对应的提示：首页入口、点“回到当前位置”失败、点“去这里”被挡住都从这里取。
    /// 未决定和精确位置不提示。
    static func forState(_ state: LocationState) -> LocationNotice? {
        switch state {
        case .notDetermined, .precise: nil
        case .denied, .restricted: .denied
        case .servicesOff: .servicesOff
        case .approximate: .approximate
        }
    }
}

/// “回到当前位置”失败的原因。三种权限问题换成「定位未开启」的统一提示，其余是通用错误，可以重试。
enum PlannerLocationError: Equatable {
    case unavailable, lowAccuracy, denied, preciseRequired, servicesOff

    /// 点“去这里”被定位状态挡住时对应的失败原因；未决定或精确位置可用时 return nil（直接请求系统授权）。
    init?(blocked state: LocationState) {
        switch state {
        case .denied, .restricted: self = .denied
        case .servicesOff: self = .servicesOff
        case .approximate: self = .preciseRequired
        case .notDetermined, .precise: return nil
        }
    }

    /// 统一提示；nil 表示这是通用错误，用「重试 / 取消」。
    var notice: LocationNotice? {
        switch self {
        case .denied: LocationNotice.forState(.denied)
        case .servicesOff: LocationNotice.forState(.servicesOff)
        case .preciseRequired: LocationNotice.forState(.approximate(nil))
        case .unavailable, .lowAccuracy: nil
        }
    }

    var title: String { "暂时无法获取当前位置" }

    var detail: String {
        switch self {
        case .unavailable: "地图保持不变，请稍后再试。"
        case .lowAccuracy: "当前定位不够准，请到空旷处再试。"
        // 需要设置的三种原因由 `notice` 给出文案，不会走到这里。
        case .denied, .preciseRequired, .servicesOff: ""
        }
    }
}

@MainActor
@Observable
final class PlannerModel {
    /// 视图只读取页面阶段，通过"选择终点""开始""取消""重试""返回"切换。导航开始或停止都不改变它。
    private(set) var page: PlannerPage = .home
    private(set) var activity: Activity = .cycling
    /// 记住的期望总耗时：只有在运动设置里拨动转盘才改变并写回偏好存储。
    private(set) var rememberedDuration = TargetDuration.initial
    /// 时长下限：直达预计耗时向上取整到整分钟（不设上限）；尚未得到直达预计耗时时为 nil。
    private(set) var durationFloor: Int?
    private(set) var pace = Pace.initial(for: .cycling)
    /// 选点页三选一模式（v25 §1）：记住上次选择。
    private(set) var mode: PlannerMode = .destination
    /// 上次出发的完整设置：快速开始条用它直接出发；出发过一次才有。
    private(set) var lastDeparture: LastDeparture?
    /// 最近使用：最新在前，最多 8 个；出发时记录。
    private(set) var recentPlaces: [Place] = []
    var destinationQuery = ""
    var selectedPlace: Place?
    var searchResults: [Place] = []
    private(set) var lastMapCenter: Coordinate?
    private(set) var manualOrigin: Coordinate?
    private var pinName = Place.unnamedPinName
    /// 大头针下面那一行地址的状态（纯枚举）。
    private(set) var pinAddress: PinAddress = .resolving

    var pinPlace: Place {
        if let focusedPlace { return focusedPlace }
        return Place.pin(at: lastMapCenter ?? origin ?? Coordinate(latitude: 0, longitude: 0), name: pinName)
    }

    /// 选中的搜索结果：大头针停在它上面时，地址行和「去这里」都用它；地图被拖走就清掉。
    private var focusedPlace: Place?
    /// 地图停稳的位置离搜索结果这么近（米）仍算停在它上面：坐标往返换算有亚米级误差。
    private static let focusTolerance: Double = 5

    /// 点搜索结果：退出搜索，把大头针和地址行换成这个地点，页面停在选点页。由视图把地图移过去。
    func focus(_ place: Place) {
        guard page == .home else { return }
        exitSearch()
        focusedPlace = place
        pinMoveGeneration += 1
        lastMapCenter = place.coordinate
        pinName = place.name
        pinAddress = .resolved(place.name)
        isPinMoving = false
    }

    var canChoosePin: Bool { !isPinMoving && lastMapCenter != nil && canChooseDestination }
    /// 大头针这一行能不能点：地图停稳、有落点，就能点（位置没到手时点了先要授权）。
    var canAimAtDestination: Bool { !isPinMoving && lastMapCenter != nil }
    var canSetManualOrigin: Bool { !isPinMoving && lastMapCenter != nil && preciseOrigin == nil }

    func setManualOriginAtPin() {
        guard canSetManualOrigin else { return }
        manualOrigin = lastMapCenter
    }

    func clearManualOrigin() { manualOrigin = nil }

    /// 地址等待上限：超过后按查不到名称处理，不让地址行一直转圈。
    private static let pinNameTimeout = Duration.seconds(5)

    /// 地图停下后反向地理编码：成功显示名称，查不到名称或出错显示坐标；中途又动了就丢弃。
    func updatePinName() async {
        guard page == .home, !isPinMoving, focusedPlace == nil, let center = lastMapCenter else { return }
        let generation = pinMoveGeneration
        func isCurrent() -> Bool {
            !Task.isCancelled && page == .home && !isPinMoving
                && pinMoveGeneration == generation && lastMapCenter == center
        }
        do {
            try await Task.sleep(for: pinNameDelay)
            let service = placeSearch
            let timeout = Self.pinNameTimeout
            let name = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask { try await service.namePin(at: center) }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    return Place.unnamedPinName
                }
                defer { group.cancelAll() }
                return try await group.next() ?? Place.unnamedPinName
            }
            guard isCurrent() else { return }
            if name == Place.unnamedPinName {
                pinAddress = .failed(center)
            } else {
                pinName = name
                pinAddress = .resolved(name)
            }
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            pinAddress = .failed(center)
        }
    }

    /// 首页「最近」：最新在前，最多 `RecentPlaces.homeLimit` 条，不含绕圈记录和没有具体名称的旧记录。
    var homeRecents: [Place] { RecentPlaces.home(recentPlaces) }

    /// 按该运动的默认配速估算的距离（米）：配速始终取默认值，旧的存储值不会混进来。
    nonisolated static func estimatedDistanceMeters(activity: Activity, minutes: Int) -> Double {
        Pace.initial(for: activity).distance(for: TimeInterval(minutes * 60))
    }

    var estimatedDistanceMeters: Double {
        Self.estimatedDistanceMeters(activity: activity, minutes: durationMinutes)
    }

    // MARK: - 定位入口

    /// 首页定位入口：未决定和精确位置（有坐标或无坐标）不显示；受限与拒绝共用一份文案，
    /// 因为设备限制同样打不开权限，处理方式一致。
    var locationNotice: LocationNotice? { LocationNotice.forState(locationState) }

    /// 权限正常但还没有坐标：首页显示一行普通文字「正在找你的位置…」。
    var isLocatingCurrentLocation: Bool {
        if case .precise(nil) = locationState { return true }
        return false
    }

    /// 是否绕圈：终点离起点不到绕圈半径（`RoutePlanner.loopRadius`）。
    var isLoop: Bool {
        if isAwaitingOrigin { return true }
        guard let origin, let place = selectedPlace, place.canBeLoop else { return false }
        return RoutePlanner.isLoop(origin: origin, destination: place.coordinate)
    }

    /// 运动设置页地图上终点那枚针：只在设置页显示；绕圈记录还在等位置时没有可信坐标，不放针。
    var destinationPinCoordinate: Coordinate? {
        guard page == .settings, !isAwaitingOrigin else { return nil }
        return selectedPlace?.coordinate
    }

    /// 列表项是否算绕圈：离起点不到绕圈半径（200 米）。
    func isLoopCandidate(_ place: Place) -> Bool {
        guard let origin else { return false }
        return RoutePlanner.isLoop(origin: origin, destination: place.coordinate)
    }

    /// 列表项离起点的距离文案，如"离你 1.2 公里"；没有起点时为 nil。
    func distanceDescription(to place: Place) -> String? {
        guard let origin else { return nil }
        return "离你 \(Formatting.distance(place.coordinate.distance(to: origin)))"
    }

    /// 列表项第二行：大头针行写"拖动地图，点这里设为终点"（Colo 原型 v5）；搜索结果为"离你 1.2 公里 · 地址"。
    func placeDetail(_ place: Place) -> String {
        if place.isPin { return "拖动地图，点这里设为终点" }
        return [distanceDescription(to: place), place.subtitle.isEmpty ? nil : place.subtitle]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// 地图正在移动（大头针抬起）：从镜头开始移动到停下事件。此时大头针行显示"正在定位…"。
    private(set) var isPinMoving = false
    /// 地图移动时不允许选择前一次的精确大头针坐标。
    var isLocatingPin: Bool { isPinMoving }

    /// 地图开始移动。只在首页有意义（别的页面没有大头针）。
    func mapWillMove() {
        guard page == .home else { return }
        isPinMoving = true
        pinMoveGeneration += 1
    }

    /// 地图停下：立即结束定位状态；中心没变时不用动。
    func mapDidStop(at center: Coordinate) {
        guard page == .home else { return }
        if let focusedPlace, center.distance(to: focusedPlace.coordinate) < Self.focusTolerance {
            lastMapCenter = center
            isPinMoving = false
            return
        }
        focusedPlace = nil
        if lastMapCenter != center {
            pinName = Place.unnamedPinName
            pinAddress = .resolving
            lastMapCenter = center
        }
        isPinMoving = false
    }

    @ObservationIgnored private var pinMoveGeneration = 0

    var plan: RoutePlan?
    var selectedRouteID: UUID?
    private(set) var planOrigin: Coordinate?
    private(set) var planDestination: Place?
    private var plannedLoop = false
    private var searchGeneration = 0
    var isSearching = false
    var isPlanning = false
    var errorMessage: String? {
        didSet { if errorMessage == nil { isLoopUnavailable = false } }
    }
    /// 当前失败是「服务正常、但附近绕不出合适的圈」（区别于网络或服务出错）。
    private(set) var isLoopUnavailable = false

    /// 定位状态作为输入，由视图层根据定位适配器写入。授权种类变化时清空批次；精确位置下的坐标更新不算变化。
    var locationState: LocationState {
        didSet {
            if manualOrigin == nil && !locationState.isSameCase(as: oldValue) {
                cancelPlanning()
                clearPlan()
            }
            // 先选了绕圈、位置还没到：位置到达后将终点设为起点。
            if isAwaitingOrigin, let origin, let place = selectedPlace {
                selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
                isAwaitingOrigin = false
            }
            if origin == nil, page == .home { isAwaitingOrigin = false }
            // 算路中等到了当前位置（或授权恢复后有了位置）时开始规划；运动设置里只在点「开始」时规划。
            if manualOrigin == nil, page == .calculating, oldValue.preciseCoordinate == nil, origin != nil { startPlanning() }
            if page == .settings { originMovedInSettings() }
        }
    }

    private let placeSearch: any PlaceSearching
    private let planner: RoutePlanner
    /// 偏好存储；测试时传入独立的 suite。
    let preferences: UserDefaults
    private var recentRouteSignatures: [String] = []
    /// 每次规划的代号；结果返回时代号不是最新的就丢弃。
    private var planGeneration = 0
    /// 当前（或最近一次）规划任务；新规划开始或关闭路线页时取消。测试可等待它完成。
    @ObservationIgnored private(set) var planning: Task<Void, Never>?
    /// 算路超时任务：算路中超过 `planTimeout`（默认 8 秒）还没结果就进入失败。
    @ObservationIgnored private(set) var planTimeoutTask: Task<Void, Never>?
    /// 算路成功并可以直接进入导航的次数；界面观察它来开始导航。
    private(set) var departureCount = 0
    private let planTimeout: Duration?
    private let pinNameDelay: Duration

    init(
        planner: RoutePlanner = RoutePlanner(),
        placeSearch: any PlaceSearching = MapKitPlaceService(),
        preferences: UserDefaults = .standard,
        locationState: LocationState = .notDetermined,
        planTimeout: Duration? = .seconds(8),
        pinNameDelay: Duration = .milliseconds(700)
    ) {
        self.planTimeout = planTimeout
        self.pinNameDelay = pinNameDelay
        self.planner = planner
        self.placeSearch = placeSearch
        self.preferences = preferences
        self.locationState = locationState
        let storedActivity = preferences.string(forKey: PreferenceKey.activity).flatMap(Activity.init(rawValue:))
        activity = storedActivity ?? .cycling
        // 配速始终取该运动的默认值，旧版本存下的配速不会混进来。
        pace = Pace.initial(for: activity)
        let storedDuration = preferences.object(forKey: PreferenceKey.duration) as? Int
        rememberedDuration = storedDuration.map(TargetDuration.sanitized) ?? TargetDuration.initial
        mode = preferences.string(forKey: PreferenceKey.mode).flatMap(PlannerMode.init(rawValue:)) ?? .destination
        // 定时往返已退场：旧用户存下的模式安全忽略，回到「去某地」。
        if preferences.string(forKey: PreferenceKey.mode) == "timedTrip" {
            mode = .destination
            preferences.removeObject(forKey: PreferenceKey.mode)
        }
        MapKitStoredPlaces.migrate(in: preferences)
        let storedDeparture = preferences.data(forKey: PreferenceKey.lastDeparture)
        lastDeparture = storedDeparture.flatMap { try? JSONDecoder().decode(LastDeparture.self, from: $0) }
        // 旧版「定时往返」的出发记录不再可用：丢掉它，其余偏好（运动、时长、最近使用）不动。
        if lastDeparture == nil, let storedDeparture,
           (try? JSONDecoder().decode(StoredDepartureMode.self, from: storedDeparture))?.mode == "timedTrip" {
            preferences.removeObject(forKey: PreferenceKey.lastDeparture)
        }
        recentPlaces = RecentPlaces.load(from: preferences)
    }

    /// 有效期望总耗时 = max(记住的期望总耗时, 时长下限)。
    var durationMinutes: Int { max(rememberedDuration, durationFloor ?? 0) }

    /// 设定的时长走不到终点、按直达时长调高了：路线页只给一条"直达"路线。
    var isDurationAdjusted: Bool {
        guard let floor = durationFloor else { return false }
        return floor > rememberedDuration
    }

    /// 记忆值低于下限、被自动调高时的提示。
    var durationAdjustmentNotice: String? {
        guard isDurationAdjusted, let floor = durationFloor else { return nil }
        return "你设的 \(rememberedDuration) 分钟走不到这里，已按直达时长调整为 \(floor) 分钟。"
    }

    // MARK: - 运动设置页的最短时间

    /// 运动设置页刻度尺的下限：进入设置页就请求直达路线，得到最短时间。
    enum SettingsFloor: Equatable {
        /// 还没有可用的下限（首次请求中或在等位置）：刻度尺不可拖，「开始」不可点。
        case loading
        case ready(Int)
        /// 请求失败：退回 10 分钟下限，仍可开始。
        case unavailable
    }

    /// 留在设置页时定位偏移超过这个距离（米）才重算最短时间。
    nonisolated static let floorRefreshDistance: Double = 200
    /// 点「开始」时起点偏移不超过这个距离（米）才复用设置页取得的直达路线，保证路线起点就在脚下。
    nonisolated static let basisReuseDistance: Double = 30

    private(set) var settingsFloor: SettingsFloor = .unavailable

    /// 设置页取得的规划依据及其输入。
    struct PrefetchedBasis {
        let origin: Coordinate
        let destination: Coordinate
        let activity: Activity
        let pace: Pace
        let basis: RoutePlanner.Basis

        func matches(origin current: Coordinate, destination target: Coordinate, activity kind: Activity, pace speed: Pace) -> Bool {
            destination == target && activity == kind && pace == speed
                && origin.distance(to: current) <= PlannerModel.basisReuseDistance
        }
    }

    @ObservationIgnored private var prefetchedBasis: PrefetchedBasis?
    /// 点「开始」时交给下一次规划的依据，用完即清。
    @ObservationIgnored private var reusableBasis: PrefetchedBasis?
    /// 当前（或最近一次）最短时间请求；测试可等待它完成。
    @ObservationIgnored private(set) var floorTask: Task<Void, Never>?
    @ObservationIgnored private var floorGeneration = 0
    /// 最近一次最短时间请求所用的起点，用来判断定位偏移。
    @ObservationIgnored private var floorOrigin: Coordinate?

    /// 刻度尺最小值：取得最短时间前或请求失败时为 10 分钟。
    var settingsMinimum: Int {
        if case .ready(let minutes) = settingsFloor { return minutes }
        return TargetDuration.minimum
    }

    /// 刻度尺显示的时长：记住的时长低于最短时间时显示最短时间，但不改写记住的时长。
    var settingsDuration: Int { max(rememberedDuration, settingsMinimum) }

    /// 刻度尺能否拖动：等最短时间时不能；最短时间已到 12 小时也不能。
    var canAdjustDuration: Bool {
        settingsFloor != .loading && settingsMinimum < TargetDuration.maximum
    }

    /// 刻度尺下方的小字。
    var durationRangeText: String {
        switch settingsFloor {
        case .loading:
            return "正在算最短时间…"
        case .ready(let minutes) where minutes > TargetDuration.maximum:
            return "直达也要 \(TargetDuration.label(minutes))，已超过 12 小时"
        default:
            return "最短 \(TargetDuration.label(settingsMinimum)) · 最长 12 小时"
        }
    }

    /// 请求最短时间。`keepingCurrent` 为 true 时（定位偏移后重算）保留当前下限，刻度尺仍可拖。
    private func refreshSettingsFloor(keepingCurrent: Bool) {
        floorTask?.cancel()
        floorGeneration += 1
        prefetchedBasis = nil
        guard page == .settings, !isAwaitingOrigin, let origin, let place = selectedPlace else {
            floorOrigin = nil
            settingsFloor = page == .settings ? .loading : .unavailable
            return
        }
        floorOrigin = origin
        if isLoop {
            settingsFloor = .ready(RoutePlanner.loopMinimumMinutes)
            return
        }
        if !keepingCurrent || settingsFloor == .loading { settingsFloor = .loading }
        let generation = floorGeneration
        let request = request(from: origin, to: place, changingBatch: false)
        let activity = activity
        let pace = pace
        let planner = planner
        floorTask = Task {
            do {
                let basis = try await planner.basis(for: request)
                guard generation == floorGeneration else { return }
                prefetchedBasis = PrefetchedBasis(origin: origin, destination: place.coordinate,
                                                  activity: activity, pace: pace, basis: basis)
                settingsFloor = .ready(basis.durationFloorMinutes)
            } catch {
                guard generation == floorGeneration, !Task.isCancelled else { return }
                // 偏移后重算失败时保留旧的下限；首次失败退回 10 分钟。
                if settingsFloor == .loading { settingsFloor = .unavailable }
            }
        }
    }

    /// 离开设置页：作废进行中的最短时间请求。
    private func stopSettingsFloor() {
        floorTask?.cancel()
        floorGeneration += 1
        prefetchedBasis = nil
        floorOrigin = nil
        settingsFloor = .unavailable
    }

    /// 设置页上定位变了：位置刚到就请求；偏移超过 200 米才重算。
    private func originMovedInSettings() {
        guard let origin, !isAwaitingOrigin else { return }
        guard let floorOrigin else {
            refreshSettingsFloor(keepingCurrent: false)
            return
        }
        if origin.distance(to: floorOrigin) > Self.floorRefreshDistance {
            refreshSettingsFloor(keepingCurrent: true)
        }
    }

    private func matchingPrefetchedBasis() -> PrefetchedBasis? {
        guard let prefetchedBasis, let origin, let place = selectedPlace,
              prefetchedBasis.matches(origin: origin, destination: place.coordinate, activity: activity, pace: pace)
        else { return nil }
        return prefetchedBasis
    }

    /// 终点离起点的直线距离（米）；没有起点或终点时为 nil。
    var destinationDistance: Double? {
        guard !isAwaitingOrigin, let origin, let place = selectedPlace else { return nil }
        return place.coordinate.distance(to: origin)
    }

    var selectedRoute: RouteCandidate? {
        guard let plan else { return nil }
        return plan.routes.first(where: { $0.id == selectedRouteID }) ?? plan.recommended
    }

    var navigationContext: NavigationContext? {
        selectedRoute.flatMap(navigationContext(for:))
    }

    /// 从某张路线卡片出发时的导航上下文。
    func navigationContext(for route: RouteCandidate) -> NavigationContext? {
        guard let origin = planOrigin,
              let destination = planDestination else { return nil }
        return NavigationContext(
            route: route,
            origin: origin,
            destination: destination,
            activity: activity,
            pace: pace,
            targetDurationSeconds: TimeInterval(durationMinutes * 60),
            isLoop: plannedLoop
        )
    }

    /// "出发"不可用的原因；可用时为 nil。规则与导航控制器的开始半径一致。
    func departureUnavailableReason(for route: RouteCandidate) -> String? {
        guard let current = preciseOrigin else { return "实时导航需要精确位置" }
        guard let start = planOrigin ?? route.coordinates.first else { return AppError.noRoute.localizedDescription }
        return NavigationGeometry.canStart(at: current, routeOrigin: start) ? nil : "离路线起点超过 \(Int(NavigationGeometry.maximumStartDistance)) 米"
    }

    /// 切换跑步/骑行：配速重置为该方式的「日常」。点已选中的方式不变。
    func chooseActivity(_ value: Activity) {
        guard value != activity else { return }
        activity = value
        durationFloor = nil
        pace = Pace.initial(for: value)
        preferences.set(value.rawValue, forKey: PreferenceKey.activity)
        parametersChanged()
        if page == .settings { refreshSettingsFloor(keepingCurrent: false) }
    }

    /// 选配速：只接受三档预设，其它值取最近的预设。
    func choosePace(_ value: Pace) {
        let preset = Pace.nearest(to: value.value, for: value.activity)
        guard preset.activity == activity else { return }
        pace = preset
        durationFloor = nil
        parametersChanged()
        if page == .settings { refreshSettingsFloor(keepingCurrent: false) }
    }

    /// 记住有效整数分钟：只在用户亲手拖动刻度尺后调用。
    func chooseDuration(_ minutes: Int) {
        guard (TargetDuration.minimum...TargetDuration.maximum).contains(minutes), minutes != rememberedDuration else { return }
        rememberedDuration = minutes
        preferences.set(minutes, forKey: PreferenceKey.duration)
        durationFloor = nil
        parametersChanged()
    }

    /// 选择终点：设置终点并弹出运动设置（此时还不规划）；搜索词保留。没有起点时不响应（手动起点或系统精确位置）。
    func choose(_ place: Place) {
        guard canChooseDestination, !place.isPin || (canChoosePin && lastMapCenter == place.coordinate) else { return }
        cancelPlanning()
        clearPlan()
        errorMessage = nil
        // 最近使用里的绕圈记录：在用户现在的位置绕圈。
        // 位置还没到时先记下，等位置到了再定坐标（不用占位坐标算距离）。
        isAwaitingOrigin = false
        if place.isLoopRecord {
            if let origin {
                selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
            } else {
                selectedPlace = place
                isAwaitingOrigin = true
            }
        } else {
            selectedPlace = place
        }
        isPinMoving = false
        snapLoopDestination()
        durationFloor = nil
        page = .settings
        refreshSettingsFloor(keepingCurrent: false)
    }

    /// 运动设置里点「开始」：进入算路中并开始规划；成功后直接出发，失败停在同一张卡片上。
    func confirmSettings() {
        // 界面上「开始」在等位置时不可点（canConfirmSettings）；模型层仍允许先进算路中、位置到了再规划。
        guard page == .settings, selectedPlace != nil else { return }
        snapLoopDestination()
        // 设置页已取得的直达路线交给这次规划复用；还在路上的请求作废，由规划自己请求。
        reusableBasis = matchingPrefetchedBasis()
        stopSettingsFloor()
        durationFloor = reusableBasis?.basis.durationFloorMinutes
        recordLastDeparture(mode: isLoop ? .loop : .destination, place: isLoop ? nil : selectedPlace)
        page = .calculating
        startPlanning()
    }

    /// 出发（或确认设置）时记下这次的完整设置，快速开始条下次直接用。
    private func recordLastDeparture(mode modeValue: PlannerMode, place: Place?) {
        let departure = LastDeparture(
            mode: modeValue,
            activity: activity,
            minutes: durationMinutes,
            paceValue: pace.value,
            place: place
        )
        lastDeparture = departure
        if let data = try? JSONEncoder().encode(departure) {
            preferences.set(data, forKey: PreferenceKey.lastDeparture)
        }
    }

    // MARK: - 三选一模式（v25 §1）

    /// 记住模式选择。
    func setMode(_ value: PlannerMode) {
        mode = value
        preferences.set(value.rawValue, forKey: PreferenceKey.mode)
    }

    /// 绕圈地点在等用户的位置：终点坐标还不能用。
    private(set) var isAwaitingOrigin = false

    /// 运动设置里「好」可点：要有终点且有用户的位置。
    var canConfirmSettings: Bool {
        guard page == .settings, origin != nil, !isAwaitingOrigin, settingsFloor != .loading else { return false }
        return selectedPlace != nil
    }

    /// 运动设置标题旁的小字：等位置时「正在找你的位置…」，绕圈「家门口绕圈」，否则「去人民公园 · 1.2 公里」。
    var settingsSubtitle: String {
        if origin == nil || isAwaitingOrigin { return "正在找你的位置…" }
        if isLoop { return "家门口绕圈" }
        let name = selectedPlace?.name ?? "终点"
        guard let distance = destinationDistance else { return "去\(name)" }
        return "去\(name) · \(Formatting.distance(distance))"
    }

    /// 算路卡片上点「取消」（或失败后返回）：取消规划，回到运动设置；地点、运动方式、时长都保留。
    /// 过场里算路已回来（页面已回首页）、还没进导航时同样可取消；导航中不调用这里。
    func cancelCalculation() {
        guard page == .calculating || page == .failed || (page == .home && plan != nil) else { return }
        cancelPlanning()
        cancelPlanTimeout()
        clearPlan()
        errorMessage = nil
        durationFloor = nil
        page = .settings
        refreshSettingsFloor(keepingCurrent: false)
    }

    /// 开始过场期间算路失败、回弹释放聚拢后回到运动设置：保留 `errorMessage`，由运动设置展示失败原因。
    func returnToSettingsPreservingError() {
        guard page == .failed else { return }
        cancelPlanning()
        cancelPlanTimeout()
        clearPlan()
        durationFloor = nil
        page = .settings
        refreshSettingsFloor(keepingCurrent: false)
    }

    /// 运动设置里点返回：回到首页，已选地点和时长保留。
    func backToHome() {
        cancelPlanning()
        cancelPlanTimeout()
        clearPlan()
        errorMessage = nil
        durationFloor = nil
        isAwaitingOrigin = false
        page = .home
        stopSettingsFloor()
    }

    /// 关闭运动设置或算路卡片：取消进行中的规划，清空批次，回到首页并取消选中的地点。
    func closeRoutePage() {
        cancelPlanning()
        cancelPlanTimeout()
        clearPlan()
        errorMessage = nil
        durationFloor = nil
        selectedPlace = nil
        isAwaitingOrigin = false
        page = .home
        stopSettingsFloor()
    }

    // MARK: - 最近使用

    /// 出发时记下终点：最新在前，去重（同一编号或相距不到 30 米），最多 8 个。绕圈记为「我的位置附近 · 绕圈」。
    func recordRecent(_ place: Place) {
        var entry = place
        if place.isLoopRecord {
            entry = Place.loopRecord(at: place.coordinate)
        } else if place.canBeLoop, let origin, RoutePlanner.isLoop(origin: origin, destination: place.coordinate) {
            entry = Place.loopRecord(at: origin)
        }
        // 反向地理编码取不到具体名称的地点不进最近使用。
        guard entry.name != Place.unnamedPinName else { return }
        recentPlaces = RecentPlaces.inserting(entry, into: recentPlaces)
        RecentPlaces.save(recentPlaces, to: preferences)
    }

    func removeRecent(_ place: Place) {
        recentPlaces.removeAll { $0.id == place.id }
        RecentPlaces.save(recentPlaces, to: preferences)
    }

    /// 换一批：在相同输入下再次规划，避开最近十条路线的签名。
    func changeBatch() {
        startPlanning(changingBatch: true)
    }

    /// 算路失败后重试：回到算路中，用相同参数做一次普通规划，不避开最近的路线签名。
    func retry() {
        guard page == .failed else { return }
        page = .calculating
        startPlanning()
    }

    /// 参数变化：清空旧批次；算路中时取消旧规划并再次规划。
    private func parametersChanged() {
        if page == .calculating {
            startPlanning()
        } else {
            clearPlan()
        }
    }

    /// 取消旧规划，清空批次，开始一次新的规划。没有当前位置时只清空批次，等位置到达后再规划。
    private func startPlanning(changingBatch: Bool = false) {
        cancelPlanning()
        if !changingBatch { clearPlan() }
        errorMessage = nil
        if page == .calculating { armPlanTimeout() }
        guard origin != nil else { return }
        let generation = planGeneration
        isPlanning = true
        planning = Task { await runPlan(generation: generation, changingBatch: changingBatch) }
    }

    /// 开始算路倒计时（默认 8 秒，nil 不计时）：到点还在算路就取消规划，进入失败。
    private func armPlanTimeout() {
        cancelPlanTimeout()
        guard let timeout = planTimeout else { return }
        planTimeoutTask = Task {
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            planTimeoutTask = nil
            guard page == .calculating else { return }
            cancelPlanning()
            clearPlan()
            errorMessage = AppError.planTimedOut.localizedDescription
            page = .failed
        }
    }

    private func cancelPlanTimeout() {
        planTimeoutTask?.cancel()
        planTimeoutTask = nil
    }

    /// 让进行中的规划失效：取消任务并推进代号，晚到的结果会被丢弃。
    private func cancelPlanning() {
        planning?.cancel()
        planGeneration += 1
        isPlanning = false
    }

    /// 允许以手动起点或系统精确位置规划。
    var canChooseDestination: Bool {
        if manualOrigin != nil { return true }
        if case .precise = locationState { return true }
        return false
    }

    /// 退出搜索（右上关闭或下拉）：清空关键词与结果；页面停在选点页。
    /// 还在路上的那次搜索回来时关键词已不同，`search()` 自己会丢弃它。
    func exitSearch() {
        destinationQuery = ""
        searchResults = []
        isSearching = false
    }

    func search() async {
        guard !Task.isCancelled else { return }
        searchGeneration += 1
        let generation = searchGeneration
        let query = destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let manualStart = manualOrigin
        searchResults = []
        isSearching = !query.isEmpty
        guard !query.isEmpty else { return }
        defer { if generation == searchGeneration { isSearching = false } }
        func isCurrent() -> Bool {
            !Task.isCancelled && searchGeneration == generation && manualOrigin == manualStart
                && destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query
        }
        do {
            try await Task.sleep(for: .milliseconds(350))
            guard isCurrent() else { return }
            let results = try await placeSearch.search(query, near: origin ?? lastMapCenter)
            guard isCurrent() else { return }
            searchResults = results
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// 绕圈时终点吸附为起点坐标。
    private func snapLoopDestination() {
        guard !isAwaitingOrigin, isLoop, let origin, let place = selectedPlace, place.coordinate != origin else { return }
        selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
    }

    private func runPlan(generation: Int, changingBatch: Bool) async {
        guard generation == planGeneration else { return }
        snapLoopDestination()
        guard let origin, let place = selectedPlace else { return }
        do {
            // 先得到规划依据（是否绕圈、时长下限），再按有效期望总耗时完整规划（复用其中的直达请求）。
            // 设置页已取得且输入未变的规划依据只用一次；重试、换一批都重新请求。
            let reused = reusableBasis.flatMap { $0.matches(origin: origin, destination: place.coordinate, activity: activity, pace: pace) ? $0.basis : nil }
            reusableBasis = nil
            let basis: RoutePlanner.Basis
            if let reused {
                basis = reused
            } else {
                basis = try await planner.basis(for: request(from: origin, to: place, changingBatch: changingBatch))
            }
            guard generation == planGeneration else { return }
            durationFloor = basis.durationFloorMinutes
            // 设定的时长走不到终点：只给直达路线，不绕行。
            let result = isDurationAdjusted
                ? try planner.directPlan(request(from: origin, to: place, changingBatch: false), basis: basis)
                : try await planner.plan(request(from: origin, to: place, changingBatch: changingBatch), basis: basis)
            guard generation == planGeneration else { return }
            apply(result, origin: origin, destination: place, isLoop: basis.isLoop)
        } catch {
            guard generation == planGeneration else { return }
            isPlanning = false
            cancelPlanTimeout()
            // 失败时保留参数和终点，只给出原因（不弹窗）。
            errorMessage = error.localizedDescription
            if case AppError.loopUnavailable = error { isLoopUnavailable = true } else { isLoopUnavailable = false }
            if page == .calculating { page = .failed }
        }
    }

    /// 按当前输入组成规划请求；换一批时避开最近十条路线的签名。
    private func request(from origin: Coordinate, to place: Place, changingBatch: Bool) -> RoutePlanRequest {
        RoutePlanRequest(
            origin: origin,
            destination: place.coordinate,
            activity: activity,
            pace: pace,
            targetDuration: TimeInterval(durationMinutes * 60),
            excludingSignatures: changingBatch ? Set(recentRouteSignatures) : [],
            forcesPointToPoint: !isLoop
        )
    }

    private func apply(_ result: RoutePlan, origin: Coordinate, destination place: Place, isLoop: Bool) {
        isPlanning = false
        plan = result
        planOrigin = origin
        plannedLoop = isLoop
        planDestination = place
        selectedRouteID = result.recommendedRouteID
        for route in result.routes {
            let signature = RoutePlanner.routeSignature(for: route)
            recentRouteSignatures.removeAll { $0 == signature }
            recentRouteSignatures.append(signature)
        }
        if recentRouteSignatures.count > 10 {
            recentRouteSignatures.removeFirst(recentRouteSignatures.count - 10)
        }
        cancelPlanTimeout()
        guard page == .calculating else { return }
        // 算好了但没法直接出发（离起点太远、没有精确位置）：同一张卡片说明原因。
        if let candidate = selectedRoute, let reason = departureUnavailableReason(for: candidate) {
            clearPlan()
            errorMessage = reason
            page = .failed
            return
        }
        page = .home
        departureCount += 1
    }

    /// 偏好存储的键。读到的时长规整到最近的档位；配速不再存取。
    fileprivate enum PreferenceKey {
        static let activity = "activity"
        static let duration = "duration"
        static let mode = "plannerMode"
        static let lastDeparture = "mapKitLastDeparture"
    }

    func selectRoute(_ route: RouteCandidate) {
        selectedRouteID = route.id
    }

    func clearPlan() {
        plan = nil
        planOrigin = nil
        planDestination = nil
        plannedLoop = false
    }

    // MARK: - 定位与起点

    var preciseOrigin: Coordinate? { locationState.preciseCoordinate }

    /// Planning may use a deliberately chosen start; navigation must use a live fix.
    var origin: Coordinate? { manualOrigin ?? preciseOrigin }


    /// 起点行文字；没有手动起点时按定位状态描述起点。
    /// 旧的 `locationPrompt`、`offersLocationSettings`、`locationBannerText` 已并到 `locationNotice`。
    var originStatus: String {
        if manualOrigin != nil { return "地图上选定的起点" }
        return switch locationState {
        case .notDetermined: "等待定位授权"
        case .precise(.none): "正在获取当前位置"
        case .denied, .restricted, .servicesOff, .approximate, .precise(_): "当前位置"
        }
    }
}

private extension LocationState {
    var preciseCoordinate: Coordinate? {
        if case .precise(let coordinate) = self { return coordinate }
        return nil
    }

    /// 只比较授权种类，忽略坐标。
    func isSameCase(as other: LocationState) -> Bool {
        switch (self, other) {
        case (.notDetermined, .notDetermined), (.denied, .denied), (.restricted, .restricted),
             (.servicesOff, .servicesOff), (.approximate, .approximate), (.precise, .precise): true
        default: false
        }
    }
}

/// 最近使用的地点：只从 MapKit 版本的偏好存储读取。
enum RecentPlaces {
    static let key = "mapKitRecentPlaces"
    static let limit = 8
    /// 首页「最近使用」最多显示几条。暂定 3，等真机手感确认后再改。
    static let homeLimit = 3

    /// 首页「最近使用」：最新在前，不含绕圈记录和没有具体名称的旧记录。
    static func home(_ places: [Place]) -> [Place] {
        Array(places.filter { !$0.isLoopRecord && $0.name != Place.unnamedPinName }.prefix(homeLimit))
    }

    static func load(from preferences: UserDefaults) -> [Place] {
        guard let data = preferences.data(forKey: key),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return Array(places.prefix(limit))
    }

    static func save(_ places: [Place], to preferences: UserDefaults) {
        guard let data = try? JSONEncoder().encode(places) else { return }
        preferences.set(data, forKey: key)
    }

    /// 放到最前；去掉同一个地方的旧记录，超出 8 个时丢掉最旧的。大头针位置换成按坐标的编号，避免互相冲突。
    static func inserting(_ place: Place, into places: [Place]) -> [Place] {
        let entry = place.isPin
            ? Place(id: "recent-\(place.coordinate.latitude),\(place.coordinate.longitude)", name: place.name,
                    subtitle: place.subtitle, coordinate: place.coordinate, category: place.category)
            : place
        // 绕圈记录只留一条（写的都是「我的位置附近 · 绕圈」）；地点之间按同一个地方去重。
        let rest = places.filter { other in
            if entry.isLoopRecord || other.isLoopRecord { return entry.isLoopRecord != other.isLoopRecord }
            return !other.isSamePlace(as: entry) && other.id != entry.id
        }
        return Array(([entry] + rest).prefix(limit))
    }
}

/// 只读出发记录里的模式字符串：旧版「定时往返」记录整体解码会失败，靠它识别并丢掉。
private struct StoredDepartureMode: Decodable {
    let mode: String
}

/// 旧版本把收藏写在 Application Support 下；启动时清理掉这份个人位置数据。
enum LegacyFavorites {
    static func remove(at url: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "ZouZou/favorites.json")) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Legacy records had no coordinate provenance. Never send their coordinates to Apple.
@MainActor
enum MapKitStoredPlaces {
    static func migrate(in preferences: UserDefaults) {
        if let data = preferences.data(forKey: "lastDeparture"),
           var last = try? JSONDecoder().decode(LastDeparture.self, from: data),
           last.mode != .destination, preferences.object(forKey: PlannerModel.PreferenceKey.lastDeparture) == nil {
            last.place = nil
            preferences.set(try? JSONEncoder().encode(last), forKey: PlannerModel.PreferenceKey.lastDeparture)
        }
        if let data = preferences.data(forKey: "recentPlaces"),
           let places = try? JSONDecoder().decode([Place].self, from: data),
           places.contains(where: \.isLoopRecord), preferences.object(forKey: RecentPlaces.key) == nil {
            // A loop shortcut is semantic: choosing it always binds it to the new session's origin.
            RecentPlaces.save([Place.loopRecord(at: Coordinate(latitude: 0, longitude: 0))], to: preferences)
        }
        preferences.removeObject(forKey: "lastDeparture")
        preferences.removeObject(forKey: "recentPlaces")
    }
}
