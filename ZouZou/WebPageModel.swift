import Foundation
import Observation

/// 延时执行：生产环境按真实时间等待，测试注入手动时钟，不再依赖真实等待。
@MainActor
protocol DelayScheduler {
    /// 到点后执行 `action`，返回可取消的句柄。
    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any DelayToken
}

/// `DelayScheduler` 返回的句柄：取消后到点不再执行。
@MainActor
protocol DelayToken {
    func cancel()
}

/// 真实时间：到点后执行。
@MainActor
final class LiveDelayScheduler: DelayScheduler {
    private final class Token: DelayToken {
        let task: Task<Void, Never>

        init(task: Task<Void, Never>) { self.task = task }

        func cancel() { task.cancel() }
    }

    nonisolated init() {}

    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any DelayToken {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            action()
        }
        return Token(task: task)
    }
}

/// 内置网页的加载状态：加载中显示系统转圈，失败显示网址和「重试」，绝不留白屏。
@MainActor
@Observable
final class WebPageModel {
    enum State: Equatable {
        case loading
        case loaded
        case failed
    }

    private(set) var state: State
    /// 每次重试加一；网页视图据此重新加载。
    private(set) var reloadToken = 0
    private let hasURL: Bool
    private let timeout: TimeInterval
    private let spinnerDelay: TimeInterval
    private let scheduler: any DelayScheduler
    private var watchdog: (any DelayToken)?
    private var spinnerToken: (any DelayToken)?
    /// 转圈延迟出现：0.5 秒内加载完就不闪那一下。
    private(set) var showsSpinner = false

    /// 没有网址时直接算失败：不加载、不留白屏。
    /// `timeout` 是整页加载的总时长上限，默认 15 秒；URLRequest 自带的超时只管「多久没收到数据」，所以另设计时。
    init(hasURL: Bool, timeout: TimeInterval = LegalLinks.loadTimeout, spinnerDelay: TimeInterval = 0.5,
         scheduler: any DelayScheduler = LiveDelayScheduler()) {
        self.hasURL = hasURL
        self.timeout = timeout
        self.spinnerDelay = spinnerDelay
        self.scheduler = scheduler
        state = hasURL ? .loading : .failed
        if hasURL {
            startWatchdog()
            scheduleSpinner()
        }
    }

    func didFinish() {
        guard state == .loading else { return }
        watchdog?.cancel()
        spinnerToken?.cancel()
        state = .loaded
    }

    /// 取消（-999）是切换页面时的正常现象，不算失败；已经加载完的页面也不再被旧错误覆盖。
    func didFail(_ error: Error) {
        guard state == .loading else { return }
        if (error as? URLError)?.code == .cancelled { return }
        watchdog?.cancel()
        spinnerToken?.cancel()
        state = .failed
    }

    func retry() {
        guard hasURL else { return }
        state = .loading
        reloadToken += 1
        startWatchdog()
        scheduleSpinner()
    }

    /// 超过 `spinnerDelay` 还在加载才显示转圈。
    private func scheduleSpinner() {
        spinnerToken?.cancel()
        showsSpinner = false
        spinnerToken = scheduler.schedule(after: spinnerDelay) { [weak self] in
            self?.showsSpinner = true
        }
    }

    /// 超过时限还在加载就算失败。
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = scheduler.schedule(after: timeout) { [weak self] in
            self?.didFail(URLError(.timedOut))
        }
    }
}
