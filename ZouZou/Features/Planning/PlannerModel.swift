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

/// 首页地图上方定位入口与「定位服务已关闭」弹窗的唯一文案来源：入口标签、弹窗标题、描述、取消按钮和设置去向都从这里来。
struct LocationNotice: Equatable, Sendable {
    var entryLabel: String
    var title: String
    var detail: String
    var cancelLabel: String
    var settingsDestination: SettingsDestination

    enum SettingsDestination: Equatable, Sendable {
        /// 走走的系统设置页；系统定位总开关没有公开深链。
        case app
    }
}

extension LocationNotice {
    static var settingsButtonTitle: String { settingsButtonTitle(language: .simplifiedChinese) }

    static func settingsButtonTitle(language: AppLanguage) -> String {
        language.string("location.open_settings", defaultValue: "在“设置”中打开", table: "Planning")
    }

    fileprivate static func unavailable(language: AppLanguage) -> LocationNotice {
        LocationNotice(
            entryLabel: language.string("location.off", defaultValue: "定位服务已关闭", table: "Planning"),
            title: language.string("location.required_title", defaultValue: "使用当前应用需打开定位服务。", table: "Planning"),
            detail: language.string("location.required_detail", defaultValue: "打开定位服务后，你将获得导航、行程规划", table: "Planning"),
            cancelLabel: language.string("location.keep_off", defaultValue: "保持定位关闭", table: "Planning"),
            settingsDestination: .app
        )
    }

    /// 定位状态对应的提示：地图上方定位入口、点“回到原点”和点“去这里”被挡住时都从这里取。
    /// 未决定和精确位置不提示；拒绝、受限、服务关闭和大致位置统一用同一份文案。
    static func forState(_ state: LocationState, language: AppLanguage = .simplifiedChinese) -> LocationNotice? {
        switch state {
        case .notDetermined, .precise: nil
        case .denied, .restricted, .servicesOff, .approximate: .unavailable(language: language)
        }
    }
}

/// 点“去这里”或“回到原点”被定位挡住的原因。权限异常统一换成「定位服务已关闭」弹窗提示，其余是通用错误。
enum PlannerLocationError: Equatable {
    case denied, preciseRequired, servicesOff

    /// 点“去这里”被定位状态挡住时对应的失败原因；未决定或精确位置可用时 return nil（直接请求系统授权）。
    init?(blocked state: LocationState) {
        switch state {
        case .denied, .restricted: self = .denied
        case .servicesOff: self = .servicesOff
        case .approximate: self = .preciseRequired
        case .notDetermined, .precise: return nil
        }
    }

    /// 每一种都换成统一的「定位服务已关闭」弹窗提示，没有「重试／取消」那一档。
    var notice: LocationNotice { notice(language: .simplifiedChinese) }

    func notice(language: AppLanguage) -> LocationNotice {
        .unavailable(language: language)
    }
}

@MainActor
@Observable
final class PlannerModel {
    /// 视图只读取页面阶段，通过"选择终点""开始""取消""重试""返回"切换。导航开始或停止都不改变它。
    private(set) var page: PlannerPage = .home {
        didSet { picker.isActive = page == .home }
    }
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
    /// 最近使用：最新在前，最多 `RecentPlaces.limit` 个；出发时记录。
    private(set) var recentPlaces: [Place] = []
    var selectedPlace: Place?
    let picker: DestinationPickerState
    private(set) var manualOrigin: Coordinate? {
        didSet { if oldValue != manualOrigin { picker.originDidChange() } }
    }

    var pickerSearchOrigin: Coordinate? { manualOrigin ?? locationState.availableCoordinate }

    var searchKey: SearchKey {
        SearchKey(query: picker.destinationQuery, manualOrigin: manualOrigin, enabled: picker.isActive,
                  usesApproximateLocation: manualOrigin == nil && locationState.hasApproximateCoordinate,
                  pinRevision: picker.hasSearchQuery && pickerSearchOrigin == nil ? picker.pinSearchRevision : nil)
    }

    var pinPlace: Place { picker.pinPlace(near: origin) }
    var canChoosePin: Bool { picker.canAimAtDestination && canChooseDestination }
    var canSetManualOrigin: Bool { picker.canAimAtDestination && preciseOrigin == nil }

    func setManualOriginAtPin() {
        guard canSetManualOrigin else { return }
        manualOrigin = picker.lastMapCenter
    }

    func clearManualOrigin() { manualOrigin = nil }

    /// 首页「最近」：最新在前，最多 `RecentPlaces.limit` 条，不含绕圈记录和没有具体名称的旧记录。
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
    var locationNotice: LocationNotice? { locationNotice(language: .simplifiedChinese) }

    func locationNotice(language: AppLanguage) -> LocationNotice? {
        LocationNotice.forState(locationState, language: language)
    }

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
    func distanceDescription(to place: Place, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String? {
        guard let origin else { return nil }
        let distance = Formatting.distance(place.coordinate.distance(to: origin), language: language, locale: locale)
        return language.string("picker.distance_away", defaultValue: "离你 \(distance)", table: "Planning")
    }

    /// 列表项第二行：大头针行写"拖动地图，点这里设为终点"（Colo 原型 v5）；搜索结果为"离你 1.2 公里 · 地址"。
    func placeDetail(_ place: Place) -> String {
        if place.isPin { return "拖动地图，点这里设为终点" }
        return [distanceDescription(to: place), place.subtitle.isEmpty ? nil : place.subtitle]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var plan: RoutePlan?
    var selectedRouteID: UUID?
    private(set) var planOrigin: Coordinate?
    private(set) var planDestination: Place?
    private var plannedLoop = false
    var isPlanning = false
    private var failure: (any Error)?
    var errorMessage: String? { errorMessage(language: .simplifiedChinese) }

    func errorMessage(language: AppLanguage) -> String? {
        guard let failure else { return nil }
        if (failure as? AppError) == .noRoute && activity == .cycling {
            return language.string("error.no_cycling_route", defaultValue: "这段路线暂无可用骑行路线", table: "Planning")
        }
        return AppError.description(of: failure, language: language)
    }

    func clearError() { failure = nil }

    /// 当前失败是「服务正常、但附近绕不出合适的圈」（区别于网络或服务出错）。
    var isLoopUnavailable: Bool { failure as? AppError == .loopUnavailable }
    private var isRetryablePlanningFailure: Bool {
        guard let failure else { return false }
        return (failure as? AppError) == .planTimedOut || RoutePlanner.isServiceFailure(failure)
    }

    private var hasPlanningInputs: Bool { origin != nil && selectedPlace != nil && !isAwaitingOrigin }
    var canRetryFromSettings: Bool { page == .settings && isRetryablePlanningFailure && hasPlanningInputs }
    var canRetryCalculation: Bool { page == .failed && hasPlanningInputs }

    /// 定位状态作为输入，由视图层根据定位适配器写入。授权种类变化时清空批次；精确位置下的坐标更新不算变化。
    var locationState: LocationState {
        didSet {
            if manualOrigin == nil && ((oldValue.preciseCoordinate == nil) != (preciseOrigin == nil)
                || oldValue.hasApproximateCoordinate != locationState.hasApproximateCoordinate) {
                picker.originDidChange()
            }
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

    private let planner: RoutePlanner
    /// 偏好存储：读写与旧数据迁移都在它里面；测试时传入独立的 suite。
    let store: PreferenceStore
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

    init(
        planner: RoutePlanner = RoutePlanner(),
        placeSearch: any PlaceSearching = MapKitPlaceService(),
        preferences: UserDefaults = .standard,
        locationState: LocationState = .notDetermined,
        planTimeout: Duration? = .seconds(8),
        pinNameDelay: Duration = .milliseconds(700),
        pinNameTimeout: Duration = .seconds(5)
    ) {
        self.planTimeout = planTimeout
        self.planner = planner
        self.picker = DestinationPickerState(
            placeSearch: placeSearch, pinNameDelay: pinNameDelay, pinNameTimeout: pinNameTimeout
        )
        let store = PreferenceStore(defaults: preferences)
        self.store = store
        self.locationState = locationState
        activity = store.activity ?? .cycling
        // 配速始终取该运动的默认值，旧版本存下的配速不会混进来。
        pace = Pace.initial(for: activity)
        rememberedDuration = store.duration
        mode = store.mode
        lastDeparture = store.lastDeparture
        recentPlaces = store.recentPlaces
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

    /// 换一批要避开的签名条数：最近规划出来的这么多条路线不再给。
    private nonisolated static let recentSignatureLimit = 10
    /// 留在设置页时定位偏移超过这个距离（米）才重算最短时间。
    nonisolated static let floorRefreshDistance: Double = 200
    /// 点「开始」时起点偏移不超过这个距离（米）才复用设置页取得的直达路线，保证路线起点就在脚下。
    nonisolated static let basisReuseDistance: Double = 30

    /// 按运动方式分别缓存的最短时间，进入运动设置页时一次性并发算完，页内切换直接命中。
    private var settingsFloors: [Activity: SettingsFloor] = [:]
    var settingsFloor: SettingsFloor { settingsFloors[activity] ?? .unavailable }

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

    @ObservationIgnored private var prefetchedBases: [Activity: PrefetchedBasis] = [:]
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

    /// 刻度尺能否拖动：等最短时间时不能；最短时间已到 4 小时也不能。
    var canAdjustDuration: Bool {
        settingsFloor != .loading && settingsMinimum < TargetDuration.maximum
    }

    /// 刻度尺下方的小字：只在等最短时间或超出 4 小时时出现，正常状态不占一行。
    var durationRangeText: String? { durationRangeText(language: .simplifiedChinese) }

    func durationRangeText(language: AppLanguage) -> String? {
        switch settingsFloor {
        case .loading:
            return language.string("sport.calculating_minimum", defaultValue: "正在算最短时间…", table: "Planning")
        case .ready(let minutes) where minutes > TargetDuration.maximum:
            let minimum = TargetDuration.label(minutes, language: language)
            let maximum = TargetDuration.label(TargetDuration.maximum, language: language)
            return language.string("sport.duration_exceeds_maximum", defaultValue: "直达也要 \(minimum)，已超过 \(maximum)", table: "Planning")
        default:
            return nil
        }
    }

    /// 一次性并发请求全部 3 种运动方式的最短时间。`keepingCurrent` 为 true 时（定位偏移后重算）保留当前下限，刻度尺仍可拖。
    private func refreshSettingsFloor(keepingCurrent: Bool) {
        floorTask?.cancel()
        floorGeneration += 1
        prefetchedBases = [:]
        guard page == .settings, !isAwaitingOrigin, let origin, let place = selectedPlace else {
            floorOrigin = nil
            settingsFloors = page == .settings
                ? Dictionary(uniqueKeysWithValues: Activity.allCases.map { ($0, .loading) })
                : [:]
            return
        }
        floorOrigin = origin
        if isLoop {
            settingsFloors = Dictionary(
                uniqueKeysWithValues: Activity.allCases.map { ($0, .ready(RoutePlanner.loopMinimumMinutes)) }
            )
            return
        }
        if !keepingCurrent {
            settingsFloors = Dictionary(uniqueKeysWithValues: Activity.allCases.map { ($0, .loading) })
        } else {
            for kind in Activity.allCases where settingsFloors[kind] == nil {
                settingsFloors[kind] = .loading
            }
        }
        let generation = floorGeneration
        let planner = planner
        let currentActivity = activity
        let currentPace = pace
        let jobs: [(Activity, Pace, RoutePlanRequest)] = Activity.allCases.map { kind in
            let kindPace = kind == currentActivity ? currentPace : Pace.initial(for: kind)
            let req = request(from: origin, to: place, activity: kind, pace: kindPace, changingBatch: false)
            return (kind, kindPace, req)
        }
        floorTask = Task {
            await withTaskGroup(of: (Activity, Pace, Result<RoutePlanner.Basis, Error>).self) { group in
                for (kind, kindPace, req) in jobs {
                    group.addTask {
                        do {
                            return (kind, kindPace, .success(try await planner.basis(for: req)))
                        } catch {
                            return (kind, kindPace, .failure(error))
                        }
                    }
                }
                for await (kind, kindPace, outcome) in group {
                    guard generation == floorGeneration else { continue }
                    switch outcome {
                    case .success(let basis):
                        prefetchedBases[kind] = PrefetchedBasis(
                            origin: origin,
                            destination: place.coordinate,
                            activity: kind,
                            pace: kindPace,
                            basis: basis
                        )
                        settingsFloors[kind] = .ready(basis.durationFloorMinutes)
                    case .failure:
                        guard !Task.isCancelled else { continue }
                        // 偏移后重算失败时保留旧的下限；首次失败退回 10 分钟。
                        if settingsFloors[kind] == .loading {
                            settingsFloors[kind] = .unavailable
                        }
                    }
                }
            }
        }
    }

    /// 离开设置页：作废进行中的最短时间请求。
    private func stopSettingsFloor() {
        floorTask?.cancel()
        floorGeneration += 1
        prefetchedBases = [:]
        floorOrigin = nil
        settingsFloors = [:]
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
        guard let basis = prefetchedBases[activity], let origin, let place = selectedPlace,
              basis.matches(origin: origin, destination: place.coordinate, activity: activity, pace: pace)
        else { return nil }
        return basis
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
    func departureUnavailableReason(for route: RouteCandidate, language: AppLanguage = .simplifiedChinese) -> String? {
        departureError(for: route)?.description(language: language)
    }

    private func departureError(for route: RouteCandidate) -> AppError? {
        guard let current = preciseOrigin else { return .preciseLocationRequired }
        guard let start = planOrigin ?? route.coordinates.first else { return .noRoute }
        guard !NavigationGeometry.canStart(at: current, routeOrigin: start) else { return nil }
        return .tooFarFromRouteStart(maximumMeters: Int(NavigationGeometry.maximumStartDistance))
    }

    /// 切换跑步/骑行：配速重置为该方式的「日常」。点已选中的方式不变。
    func chooseActivity(_ value: Activity) {
        guard value != activity else { return }
        activity = value
        durationFloor = nil
        pace = Pace.initial(for: value)
        store.save(activity: value)
        parametersChanged()
        // 进入设置页时已并发预取全部 3 种运动方式的最短时间，页内切换直接命中，不再重新触发「正在算最短时间…」。
        if page == .settings, settingsFloors[value] == nil {
            refreshSettingsFloor(keepingCurrent: false)
        }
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
        store.save(duration: minutes)
        durationFloor = nil
        parametersChanged()
    }

    /// 每个页面切换入口开头都做的一步：作废进行中的规划和算路倒计时，丢掉旧批次与时长下限。
    /// `clearingError` 为 false 时保留失败文案——过场回弹回运动设置要把它显示在设置页上。
    private func resetTransientPlanningState(clearingError: Bool = true) {
        cancelPlanning()
        cancelPlanTimeout()
        clearPlan()
        if clearingError { clearError() }
        durationFloor = nil
    }

    /// 选择终点：设置终点并弹出运动设置（此时还不规划）；搜索词保留。没有起点时不响应（手动起点或系统精确位置）。
    func choose(_ place: Place) {
        guard canChooseDestination, !place.isPin || (canChoosePin && picker.lastMapCenter == place.coordinate) else { return }
        resetTransientPlanningState()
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
        snapLoopDestination()
        page = .settings
        refreshSettingsFloor(keepingCurrent: false)
    }

    /// 运动设置里点「开始」：进入算路中并开始规划；成功后直接出发，失败停在同一张卡片上。
    func confirmSettings() {
        // 界面上「开始」在等位置时不可点（canConfirmSettings）；模型层仍允许先进算路中、位置到了再规划。
        guard page == .settings, selectedPlace != nil else { return }
        resetTransientPlanningState()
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
        store.save(lastDeparture: departure)
    }

    // MARK: - 三选一模式（v25 §1）

    /// 记住模式选择。
    func setMode(_ value: PlannerMode) {
        mode = value
        store.save(mode: value)
    }

    /// 绕圈地点在等用户的位置：终点坐标还不能用。
    private(set) var isAwaitingOrigin = false

    /// 运动设置里「好」可点：要有终点且有用户的位置。
    var canConfirmSettings: Bool {
        page == .settings && hasPlanningInputs && settingsFloor != .loading
    }

    /// 运动设置标题下的小字：只在等位置时出现，正常选点和绕圈均不显示。
    var settingsSubtitle: String? { settingsSubtitle(language: .simplifiedChinese) }

    func settingsSubtitle(language: AppLanguage) -> String? {
        guard origin == nil || isAwaitingOrigin else { return nil }
        return language.string("location.finding_current", defaultValue: "正在找你的位置…", table: "Planning")
    }

    /// 算路卡片上点「取消」（或失败后返回）：取消规划，回到运动设置；地点、运动方式、时长都保留。
    /// 过场里算路已回来（页面已回首页）、还没进导航时同样可取消；导航中不调用这里。
    func cancelCalculation() {
        guard page == .calculating || page == .failed || (page == .home && plan != nil) else { return }
        resetTransientPlanningState()
        page = .settings
        refreshSettingsFloor(keepingCurrent: false)
    }

    /// 开始过场期间算路失败、回弹释放聚拢后回到运动设置：保留 `errorMessage`，由运动设置展示失败原因。
    func returnToSettingsPreservingError() {
        guard page == .failed else { return }
        resetTransientPlanningState(clearingError: false)
        page = .settings
        refreshSettingsFloor(keepingCurrent: false)
    }

    /// 运动设置里点返回：回到首页，已选地点和时长保留。
    func backToHome() {
        resetTransientPlanningState()
        isAwaitingOrigin = false
        page = .home
        stopSettingsFloor()
    }

    /// 关闭运动设置或算路卡片：取消进行中的规划，清空批次，回到首页并取消选中的地点。
    func closeRoutePage() {
        resetTransientPlanningState()
        selectedPlace = nil
        isAwaitingOrigin = false
        page = .home
        stopSettingsFloor()
    }

    // MARK: - 最近使用

    /// 出发时记下终点：最新在前，去重（同一编号或相距不到 30 米），最多 `RecentPlaces.limit` 个。绕圈记为「我的位置附近 · 绕圈」。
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
        store.save(recentPlaces: recentPlaces)
    }

    func removeRecent(_ place: Place) {
        recentPlaces.removeAll { $0.id == place.id }
        store.save(recentPlaces: recentPlaces)
    }

    /// 换一批：在相同输入下再次规划，避开最近十条路线的签名。
    func changeBatch() {
        startPlanning(changingBatch: true)
    }

    /// 算路失败后重试：回到算路中，用相同参数做一次普通规划，不避开最近的路线签名。
    func retry() {
        guard canRetryCalculation || canRetryFromSettings else { return }
        if page == .settings { stopSettingsFloor() }
        durationFloor = nil
        reusableBasis = nil
        page = .calculating
        startPlanning()
    }

    /// 参数变化：清空旧结果；算路中时取消旧规划并再次规划。
    private func parametersChanged() {
        if page == .calculating {
            startPlanning()
        } else if page == .failed {
            cancelCalculation()
        } else {
            clearPlan()
            clearError()
        }
    }

    /// 取消旧规划，清空批次，开始一次新的规划。没有当前位置时只清空批次，等位置到达后再规划。
    private func startPlanning(changingBatch: Bool = false) {
        cancelPlanning()
        if !changingBatch { clearPlan() }
        clearError()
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
            failure = AppError.planTimedOut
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
            failure = error
            if page == .calculating { page = .failed }
        }
    }

    /// 按当前输入组成规划请求；换一批时避开最近十条路线的签名。
    private func request(from origin: Coordinate, to place: Place, changingBatch: Bool) -> RoutePlanRequest {
        request(from: origin, to: place, activity: activity, pace: pace, changingBatch: changingBatch)
    }

    private func request(
        from origin: Coordinate,
        to place: Place,
        activity kind: Activity,
        pace speed: Pace,
        changingBatch: Bool
    ) -> RoutePlanRequest {
        RoutePlanRequest(
            origin: origin,
            destination: place.coordinate,
            activity: kind,
            pace: speed,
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
            RoutePlanner.rememberSignature(
                RoutePlanner.routeSignature(for: route),
                in: &recentRouteSignatures,
                limit: Self.recentSignatureLimit
            )
        }
        cancelPlanTimeout()
        guard page == .calculating else { return }
        // 算好了但没法直接出发（离起点太远、没有精确位置）：同一张卡片说明原因。
        if let candidate = selectedRoute, let error = departureError(for: candidate) {
            clearPlan()
            failure = error
            page = .failed
            return
        }
        page = .home
        departureCount += 1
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
    var hasApproximateCoordinate: Bool {
        if case .approximate(.some) = self { return true }
        return false
    }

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
