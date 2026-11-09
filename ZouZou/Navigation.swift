@preconcurrency import AVFoundation
@preconcurrency import CoreLocation
import Foundation
import Observation

enum NavigationState: Equatable, Sendable {
    case idle
    case navigating
    case paused
    case rerouting
    case arrived
}

struct NavigationPosition: Equatable, Sendable {
    let shapeIndex: Int
    let distanceFromRouteMeters: Double
    let distanceRemainingMeters: Double
    let distanceToNextStepMeters: Double?
}

enum NavigationGeometry {
    static let maximumStartDistance: Double = 200
    static let offRouteDistance: Double = 60

    static func canStart(at location: Coordinate, routeOrigin: Coordinate) -> Bool {
        distance(from: location, to: routeOrigin) <= maximumStartDistance
    }

    static func position(
        of location: Coordinate,
        on route: RouteCandidate,
        after minimumShapeIndex: Int = 0,
        nextStepIndex: Int? = nil
    ) -> NavigationPosition? {
        guard route.coordinates.count > 1 else { return nil }
        let coordinates = route.coordinates
        let cumulative = cumulativeDistances(coordinates)
        let start = min(max(0, minimumShapeIndex), coordinates.count - 2)
        var bestIndex = start
        var bestProgress = cumulative[start]
        var bestDistance = Double.greatestFiniteMagnitude

        // ponytail: a linear scan is sufficient for personal routes; use a spatial index if measured route sizes make this slow.
        for index in start..<(coordinates.count - 1) {
            let projection = project(location, onto: coordinates[index], and: coordinates[index + 1])
            if projection.distance < bestDistance {
                bestDistance = projection.distance
                bestIndex = projection.fraction < 0.5 ? index : index + 1
                bestProgress = cumulative[index] + projection.fraction * (cumulative[index + 1] - cumulative[index])
            }
        }

        let stepDistance = nextStepIndex.map {
            max(0, cumulative[min(max(0, $0), coordinates.count - 1)] - bestProgress)
        }
        return NavigationPosition(
            shapeIndex: bestIndex,
            distanceFromRouteMeters: bestDistance,
            distanceRemainingMeters: max(0, cumulative.last! - bestProgress),
            distanceToNextStepMeters: stepDistance
        )
    }

    static func fallbackSteps(for coordinates: [Coordinate], activity: Activity) -> [NavigationStep] {
        guard coordinates.count > 1 else { return [] }
        var steps = [NavigationStep(
            shapeIndex: 0,
            instruction: "开始\(activity.title)导航，沿路线前进"
        )]
        var lastStepIndex = 0

        if coordinates.count > 10 {
            for index in 5..<(coordinates.count - 5) {
                guard distance(from: coordinates[lastStepIndex], to: coordinates[index]) >= 30 else { continue }
                let incoming = bearing(from: coordinates[index - 5], to: coordinates[index])
                let outgoing = bearing(from: coordinates[index], to: coordinates[index + 5])
                let turn = normalizedAngle(outgoing - incoming)
                if abs(turn) >= 40 {
                    steps.append(NavigationStep(
                        shapeIndex: index,
                        instruction: turn > 0 ? "右转" : "左转"
                    ))
                    lastStepIndex = index
                }
            }
        }
        steps.append(NavigationStep(shapeIndex: coordinates.count - 1, instruction: "已到达目的地"))
        return steps
    }

    private static func cumulativeDistances(_ coordinates: [Coordinate]) -> [Double] {
        var result = Array(repeating: 0.0, count: coordinates.count)
        for index in 1..<coordinates.count {
            result[index] = result[index - 1] + distance(from: coordinates[index - 1], to: coordinates[index])
        }
        return result
    }

    private static func project(_ point: Coordinate, onto start: Coordinate, and end: Coordinate) -> (distance: Double, fraction: Double) {
        let latitudeScale = 111_320.0
        let longitudeScale = latitudeScale * cos(point.latitude * .pi / 180)
        let ax = (start.longitude - point.longitude) * longitudeScale
        let ay = (start.latitude - point.latitude) * latitudeScale
        let bx = (end.longitude - point.longitude) * longitudeScale
        let by = (end.latitude - point.latitude) * latitudeScale
        let dx = bx - ax
        let dy = by - ay
        let lengthSquared = dx * dx + dy * dy
        let fraction = lengthSquared == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / lengthSquared))
        return (hypot(ax + fraction * dx, ay + fraction * dy), fraction)
    }

    private static func distance(from start: Coordinate, to end: Coordinate) -> Double {
        CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
    }

    private static func bearing(from start: Coordinate, to end: Coordinate) -> Double {
        let latitude1 = start.latitude * .pi / 180
        let latitude2 = end.latitude * .pi / 180
        let longitudeDelta = (end.longitude - start.longitude) * .pi / 180
        return atan2(
            sin(longitudeDelta) * cos(latitude2),
            cos(latitude1) * sin(latitude2) - sin(latitude1) * cos(latitude2) * cos(longitudeDelta)
        ) * 180 / .pi
    }

    private static func normalizedAngle(_ angle: Double) -> Double {
        var result = angle.truncatingRemainder(dividingBy: 360)
        if result > 180 { result -= 360 }
        if result < -180 { result += 360 }
        return result
    }
}

typealias NavigationRerouter = @Sendable (
    _ origin: Coordinate,
    _ destination: Coordinate,
    _ activity: Activity,
    _ pace: Pace,
    _ targetDuration: TimeInterval
) async throws -> RouteCandidate

@MainActor
@Observable
final class NavigationController: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var state: NavigationState = .idle
    private(set) var route: RouteCandidate?
    private(set) var origin: Coordinate?
    private(set) var destination: Place?
    private(set) var currentInstruction = ""
    private(set) var distanceToNextStep: Double?
    private(set) var distanceRemaining: Double = 0
    private(set) var lastSpokenText = ""
    var errorMessage: String?

    @ObservationIgnored private let locationManager = CLLocationManager()
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private let rerouter: NavigationRerouter
    @ObservationIgnored private let usesSystemServices: Bool
    @ObservationIgnored private var steps: [NavigationStep] = []
    @ObservationIgnored private var activity: Activity?
    @ObservationIgnored private var pace: Pace?
    @ObservationIgnored private var targetDuration: TimeInterval = 0
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var pausedDuration: TimeInterval = 0
    @ObservationIgnored private var progressShapeIndex = 0
    @ObservationIgnored private var nextStepIndex = 0
    @ObservationIgnored private var promptLevel = 0
    @ObservationIgnored private var offRouteUpdates = 0
    @ObservationIgnored private var lastRerouteAt: Date?
    @ObservationIgnored private var rerouteTask: Task<Void, Never>?

    init(
        usesSystemServices: Bool = true,
        rerouter: @escaping NavigationRerouter = { origin, destination, activity, pace, targetDuration in
            try await RoutePlanner().plan(
                origin: origin,
                destination: destination,
                activity: activity,
                pace: pace,
                targetDuration: targetDuration
            ).recommended
        }
    ) {
        self.usesSystemServices = usesSystemServices
        self.rerouter = rerouter
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 5
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    var isActive: Bool { state != .idle }
    var isMoving: Bool { state == .navigating || state == .rerouting }

    func start(context: NavigationContext, currentLocation: Coordinate?, now: Date = .now) {
        guard let currentLocation else {
            errorMessage = AppError.locationUnavailable.localizedDescription
            return
        }
        guard NavigationGeometry.canStart(at: currentLocation, routeOrigin: context.origin) else {
            errorMessage = "请先到达路线起点 200 米范围内。"
            return
        }
        guard context.route.coordinates.count > 1 else {
            errorMessage = AppError.noRoute.localizedDescription
            return
        }

        route = context.route
        origin = context.origin
        destination = context.destination
        activity = context.activity
        pace = context.pace
        targetDuration = context.targetDurationSeconds
        steps = context.route.navigationSteps ?? NavigationGeometry.fallbackSteps(
            for: context.route.coordinates,
            activity: context.activity
        )
        startedAt = now
        pausedAt = nil
        pausedDuration = 0
        progressShapeIndex = 0
        nextStepIndex = min(1, max(0, steps.count - 1))
        promptLevel = 0
        offRouteUpdates = 0
        distanceRemaining = context.route.distanceMeters
        currentInstruction = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].instruction : "沿路线继续"
        state = .navigating
        if usesSystemServices {
            configureAudio()
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.showsBackgroundLocationIndicator = true
            locationManager.startUpdatingLocation()
        }
        speak(steps.first?.instruction ?? "开始导航")
    }

    func pause(now: Date = .now) {
        guard state == .navigating else { return }
        state = .paused
        pausedAt = now
        if usesSystemServices { locationManager.stopUpdatingLocation() }
        speaker.pauseSpeaking(at: .word)
    }

    func resume(now: Date = .now) {
        guard state == .paused else { return }
        if let pausedAt { pausedDuration += now.timeIntervalSince(pausedAt) }
        self.pausedAt = nil
        state = .navigating
        if usesSystemServices { locationManager.startUpdatingLocation() }
        if speaker.isPaused { speaker.continueSpeaking() }
        speak("继续导航")
    }

    func stop() {
        rerouteTask?.cancel()
        rerouteTask = nil
        if usesSystemServices {
            locationManager.stopUpdatingLocation()
            speaker.stopSpeaking(at: .immediate)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        state = .idle
        route = nil
        origin = nil
        destination = nil
        currentInstruction = ""
        distanceToNextStep = nil
        distanceRemaining = 0
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 else { return }
        update(
            location: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            now: location.timestamp
        )
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        errorMessage = error.localizedDescription
    }

    func update(location: Coordinate, now: Date = .now) {
        guard state == .navigating, let route else { return }
        let nextShapeIndex = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].shapeIndex : nil
        guard let position = NavigationGeometry.position(
            of: location,
            on: route,
            after: max(0, progressShapeIndex - 10),
            nextStepIndex: nextShapeIndex
        ) else { return }

        progressShapeIndex = max(progressShapeIndex, position.shapeIndex)
        distanceRemaining = position.distanceRemainingMeters
        distanceToNextStep = position.distanceToNextStepMeters

        if let destination, CLLocation(latitude: location.latitude, longitude: location.longitude).distance(
            from: CLLocation(latitude: destination.coordinate.latitude, longitude: destination.coordinate.longitude)
        ) <= 25 {
            arrive()
            return
        }

        if position.distanceFromRouteMeters > NavigationGeometry.offRouteDistance {
            offRouteUpdates += 1
            if offRouteUpdates >= 2,
               lastRerouteAt.map({ now.timeIntervalSince($0) >= 30 }) ?? true {
                reroute(from: location, now: now)
            }
            return
        }
        offRouteUpdates = 0
        updatePrompt(distance: position.distanceToNextStepMeters)
    }

    private func updatePrompt(distance: Double?) {
        guard let distance, steps.indices.contains(nextStepIndex) else { return }
        let instruction = steps[nextStepIndex].instruction
        currentInstruction = instruction
        if distance <= 15 {
            speak(instruction)
            nextStepIndex += 1
            promptLevel = 0
            distanceToNextStep = nil
        } else if distance <= 50, promptLevel < 2 {
            speak("前方 50 米，\(instruction)")
            promptLevel = 2
        } else if distance <= 200, promptLevel < 1 {
            speak("前方 200 米，\(instruction)")
            promptLevel = 1
        }
    }

    private func reroute(from location: Coordinate, now: Date) {
        guard rerouteTask == nil, let destination, let activity, let pace, let startedAt else { return }
        state = .rerouting
        lastRerouteAt = now
        speak("已偏离路线，正在重新规划")
        let remainingTarget = max(60, targetDuration - elapsedTime(at: now, startedAt: startedAt))
        rerouteTask = Task { [weak self] in
            guard let self else { return }
            do {
                let newRoute = try await rerouter(location, destination.coordinate, activity, pace, remainingTarget)
                guard !Task.isCancelled, state == .rerouting else { return }
                applyRerouted(newRoute, origin: location, activity: activity)
                speak("路线已更新。\(steps.first?.instruction ?? "继续沿路线前进")")
            } catch is CancellationError {
            } catch {
                guard state == .rerouting else { return }
                state = .navigating
                offRouteUpdates = 0
                errorMessage = "路线重算失败：\(error.localizedDescription)"
                speak("路线重算失败，请返回原路线")
            }
            rerouteTask = nil
        }
    }

    private func applyRerouted(_ newRoute: RouteCandidate, origin: Coordinate, activity: Activity) {
        route = newRoute
        self.origin = origin
        steps = newRoute.navigationSteps ?? NavigationGeometry.fallbackSteps(
            for: newRoute.coordinates,
            activity: activity
        )
        progressShapeIndex = 0
        nextStepIndex = min(1, max(0, steps.count - 1))
        promptLevel = 0
        offRouteUpdates = 0
        distanceRemaining = newRoute.distanceMeters
        distanceToNextStep = nil
        currentInstruction = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].instruction : "沿路线继续"
        state = .navigating
    }

    private func arrive() {
        state = .arrived
        distanceRemaining = 0
        distanceToNextStep = nil
        currentInstruction = "已到达目的地"
        if usesSystemServices { locationManager.stopUpdatingLocation() }
        speak("已到达目的地")
    }

    private func elapsedTime(at now: Date, startedAt: Date) -> TimeInterval {
        let activePause = pausedAt.map { now.timeIntervalSince($0) } ?? 0
        return max(0, now.timeIntervalSince(startedAt) - pausedDuration - activePause)
    }

    private func configureAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try session.setActive(true)
        } catch {
            errorMessage = "语音播放初始化失败：\(error.localizedDescription)"
        }
    }

    private func speak(_ text: String) {
        lastSpokenText = text
        guard usesSystemServices else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.48
        speaker.speak(utterance)
    }

    func clearError() {
        errorMessage = nil
    }

    func waitForReroute() async {
        await rerouteTask?.value
    }
}
