import CoreLocation
import Foundation
import Observation
import SwiftUI

/// 首页「回到当前位置」按一下之后的整条流程：查系统定位服务 → 要授权 → 要精确位置 → 让地图移到蓝点。
///
/// 这套状态机原来写在 `ContentView` 里，和页面、面板几何混在一起。搬出来以后视图只做三件事：
/// 把「有没有地方放这颗按钮」和「App 是否在前台」两个外部条件写进 `isAvailable` / `isSceneActive`，
/// 把 `request` 交给地图并在回呼里走一次 `claim`，其余状态（第几次点击、失败、超时）都由这里管。
///
/// 流程的每一步都要重新判断那两个外部条件，所以它们是属性而不是调用参数。
@MainActor
@Observable
final class PlannerLocationTapModel {
    /// 一次性镜头命令：地图据此认领蓝点；没有进行中的请求时是空值。
    private(set) var request = PlannerLocationRequest()
    /// 失败原因：首页弹窗读它，nil 表示没有待处理的失败。
    private(set) var error: PlannerLocationError?
    /// 上一次回到原位失败了（权限被拒或定位关闭）：按钮变淡但仍可再点一次。
    private(set) var isFailed = false
    /// 本轮已点「回到原位」几次；手动动地图、按钮隐藏或失败时归零。
    private(set) var tapCount = 0
    /// 每次回默认比例尺递增：地图据此把比例尺复位。
    private(set) var scaleResetRequest = 0
    /// 地图停稳时蓝点是否偏离大头针、比例尺是否偏离默认；还没报上来时按位置偏处理，按钮先露出来。
    private(set) var need = RecenterNeed(positionOff: true, scaleOff: false)

    /// 按钮下面有没有地方（由视图按面板高度算好写进来）。
    var isAvailable = false
    /// App 是否在前台。
    var isSceneActive = true

    private let location: LocationService
    @ObservationIgnored private var task: Task<Void, Never>?

    init(location: LocationService) {
        self.location = location
    }

    /// 按钮外观：权限被拒、定位受限或上一次失败时变淡，但仍可点。
    var buttonState: RecenterButtonState {
        let denied = location.authorizationStatus == .denied || location.authorizationStatus == .restricted
        return isFailed || denied ? .unavailable : .ready
    }

    /// 先摆正位置，再回默认比例尺：这一次做哪件由 `RecenterStep` 决定。
    /// 返回 true 表示这次点击接管了镜头，视图不必再认领首帧镜头。
    @discardableResult
    func tap() -> Bool {
        guard isAvailable, isSceneActive else { return false }
        // 这一次的定位还没让地图动起来，或镜头正在飞：这次点击不算。
        if request.id != nil, !(request.isCorrecting && request.phase == .refreshing) { return false }
        tapCount += 1
        switch RecenterStep.next(positionOff: need.positionOff, scaleOff: need.scaleOff, tap: tapCount) {
        case .recenter:
            cancel()
            return requestLocation()
        case .resetScale:
            cancel()
            scaleResetRequest += 1
            return true
        case .none:
            return false
        case .hidden:
            // 按钮常在：位置和比例尺都对得上时，点一下也摆正一次，免得按了没反应。
            cancel()
            return requestLocation()
        }
    }

    /// 请求一次定位并让地图移过去；弹窗里的「重试」也走这里。
    /// 返回 true 表示接管了镜头。
    @discardableResult
    func requestLocation() -> Bool {
        guard isAvailable, isSceneActive else { return false }
        let tappedAt = Date.now
        let access = location.currentPlannerAccess(at: tappedAt)
        guard let id = request.begin(at: tappedAt, access: access) else { return false }
        error = nil
        isFailed = false
        task = Task {
            // Core Location warns that this system-wide query may block the main thread.
            let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
            guard !Task.isCancelled, request.id == id, isAvailable else { return }
            guard enabled else { fail(.servicesOff); return }
            request.advance(id, to: .awaitingAuthorization)
            continueLocation()
        }
        return true
    }

    /// 授权回来、位置到手后，把刚才那一按接着做完。视图在授权变化、回到前台、按钮可用性变化时调用。
    func continueLocation() {
        guard isSceneActive, isAvailable, let id = request.id,
              request.phase == .awaitingAuthorization || request.phase == .preciseAuthorizationResolved else { return }
        let now = Date.now
        let access = location.currentPlannerAccess(at: now)
        switch access.authorization {
        case .notDetermined:
            // Authorization can also be checked again on return from the system prompt.
            // Core Location will not present a second prompt while one is pending.
            location.requestPlannerAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            switch access.accuracy {
            case .fullAccuracy:
                refresh(id, access: access, at: now)
            case .reducedAccuracy:
                if request.advance(id, to: .awaitingPreciseAuthorization) {
                    location.requestPlannerPreciseAuthorization { [weak self] in
                        guard let self, self.isAvailable,
                              self.request.advance(id, to: .preciseAuthorizationResolved) else { return }
                        // The prompt may complete before scenePhase reports active again.
                        self.continueLocation()
                    }
                } else {
                    fail(.preciseRequired)
                }
            @unknown default:
                fail(.unavailable)
            }
        case .denied, .restricted:
            fail(.denied)
        @unknown default:
            fail(.unavailable)
        }
    }

    /// 地图交来一枚蓝点快照：属于当前这次点击、时点对得上才认。地图会自己先把页面和可用性筛过一遍。
    func claim(id: UUID, fix: PlannerLocationFix) -> Bool {
        let now = Date.now
        return request.claim(id, fix: fix, access: location.currentPlannerAccess(at: now), at: now)
    }

    /// 地图把镜头移到蓝点之后回报。
    func locationApplied(_ id: UUID, _ applied: Bool) {
        guard request.id == id else { return }
        if applied {
            // 用较旧的定位先移过去时请求还在等新定位校正；校正落地不再重复播报。
            let awaitingCorrection = request.phase == .refreshing
            if awaitingCorrection || !request.isCorrecting {
                AccessibilityNotification.Announcement("已回到当前位置").post()
            }
            isFailed = false
            if !awaitingCorrection { cancel() }
        } else if isAvailable, isSceneActive {
            fail(location.plannerAccuracyAuthorization == .reducedAccuracy ? .preciseRequired : .unavailable)
        } else {
            cancel()
        }
    }

    /// 地图停稳后报上来的偏差；位置和比例尺都对得上时重新数点击轮次。
    func report(_ need: RecenterNeed) {
        self.need = need
        if !need.positionOff && !need.scaleOff { tapCount = 0 }
    }

    /// 用户自己动了地图：这一轮点击重新计数，进行中的定位作废。
    func userMovedMap() {
        tapCount = 0
        cancel()
    }

    /// 授权回到「不是被拒」时清掉失败的那种淡显。
    func resetFailure() { isFailed = false }

    func clearError() { error = nil }

    /// 点「去这里」被定位状态挡住时，弹首页同一份提示。文案由视图选，这里只存。
    func show(_ error: PlannerLocationError) { self.error = error }

    /// 作废进行中的定位与失败提示（离开页面、切后台、按钮没地方放时调用）。
    func cancel() {
        task?.cancel()
        task = nil
        request.cancel()
        error = nil
    }

    private func refresh(_ id: UUID, access: PlannerLocationAccess, at now: Date) {
        guard request.startRefreshing(id, access: access, at: now) else { return }
        AccessibilityNotification.Announcement("正在获取当前位置").post()
        task = Task {
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
            guard !Task.isCancelled, request.id == id, isAvailable else { return }
            // 旧定位已经把地图移过去了，等不到更新的就保持原样，不提示失败。
            if request.isCorrecting { cancel(); return }
            if !enabled { fail(.servicesOff) }
            else if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                fail(.denied)
            } else if location.plannerAccuracyAuthorization == .reducedAccuracy {
                fail(.preciseRequired)
            } else { fail(request.coarseAccuracy == nil ? .unavailable : .lowAccuracy) }
        }
    }

    private func fail(_ error: PlannerLocationError) {
        cancel()
        tapCount = 0
        self.error = error
        // 失败后按钮变淡，但仍可点：下一次点击就是重试。
        isFailed = true
    }
}
