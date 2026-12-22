import Foundation
import CoreGraphics
import ApplicationServices
import Combine

enum ClickerState: String {
    case idle
    case countdown
    case running
    case paused
    case finished
}

final class ClickerEngine: ObservableObject {
    struct Config {
        let interval: Double
        let jitter: Double
        let hold: Double
        let holdJitter: Double
        let duration: Double
        let clickLimit: Int
    }

    @Published private(set) var state: ClickerState = .idle
    @Published private(set) var statusText = "就绪"
    @Published private(set) var clicks = 0
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var recentGaps: [Double] = []
    @Published private(set) var permissionGranted = false

    @Published var interval = 0.1
    @Published var jitter = 0.02
    @Published var hold = 0.02
    @Published var holdJitter = 0.005
    @Published var duration: Double = 0
    @Published var clickLimit = 1000

    private let lock = NSLock()
    private var worker: Thread?
    private var stopRequested = false
    private var paused = false
    private var elapsedBeforePause: TimeInterval = 0
    private var resumedAt = Date()
    private var nextClickAt = Date()
    private var f8WasDown = false

    init() {
        refreshPermission()
    }

    func refreshPermission() {
        let granted = AXIsProcessTrusted()
        onMain {
            self.permissionGranted = granted
        }
    }

    func openAccessibilitySettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        _ = Process.launchedProcess(launchPath: "/usr/bin/open", arguments: [url])
    }

    func start() {
        refreshPermission()

        guard permissionGranted else {
            publish(status: "请先开启辅助功能权限")
            openAccessibilitySettings()
            return
        }

        guard !isWorking else {
            return
        }

        let cfg = Config(
            interval: clamped(interval, min: 0.05, max: 3600),
            jitter: max(0, min(jitter, interval)),
            hold: clamped(hold, min: 0.005, max: 5),
            holdJitter: max(0, min(holdJitter, hold)),
            duration: max(0, min(duration, 86400)),
            clickLimit: max(0, min(clickLimit, 1_000_000))
        )

        lock.lock()
        stopRequested = false
        paused = false
        elapsedBeforePause = 0
        resumedAt = Date()
        nextClickAt = Date()
        f8WasDown = false
        lock.unlock()

        publish(state: .countdown, status: "3 秒后开始", clicks: 0, elapsed: 0, gaps: [])

        let thread = Thread { [weak self] in
            self?.run(cfg: cfg)
        }
        thread.stackSize = 1_000_000

        lock.lock()
        worker = thread
        lock.unlock()

        thread.start()
    }

    func stop(reason: String = "已停止") {
        lock.lock()
        stopRequested = true
        paused = false
        lock.unlock()

        publish(state: .idle, status: reason)
    }

    func pauseOrResume() {
        guard state == .running || state == .paused else {
            return
        }

        lock.lock()
        paused.toggle()
        let nowPaused = paused
        let now = Date()

        if nowPaused {
            elapsedBeforePause += now.timeIntervalSince(resumedAt)
        } else {
            resumedAt = now
            if nextClickAt < now {
                nextClickAt = now
            }
        }
        lock.unlock()

        if nowPaused {
            publish(state: .paused, status: "已暂停")
        } else {
            publish(state: .running, status: "运行中")
        }
    }

    private var isWorking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return worker?.isExecuting == true
    }

    private func run(cfg: Config) {
        for second in (1...3).reversed() {
            publish(status: "\(second) 秒后开始")
            if waitWithHotkeys(1) {
                finish("已取消")
                return
            }
        }

        lock.lock()
        elapsedBeforePause = 0
        resumedAt = Date()
        nextClickAt = Date()
        paused = false
        lock.unlock()

        publish(state: .running, status: "运行中")

        var count = 0
        var gaps: [Double] = []

        while true {
            if waitWithHotkeys(0.02) {
                break
            }

            if isPaused {
                publish(elapsed: currentElapsed())
                continue
            }

            let elapsed = currentElapsed()
            publish(elapsed: elapsed)

            if cfg.duration > 0 && elapsed >= cfg.duration {
                finish("完成：达到持续时间", state: .finished)
                return
            }

            if cfg.clickLimit > 0 && count >= cfg.clickLimit {
                finish("完成：达到点击次数", state: .finished)
                return
            }

            if Date() < nextClickAt {
                continue
            }

            let point = CGEvent(source: nil)?.location ?? .zero
            if postMouse(.leftMouseDown, at: point) {
                Thread.sleep(forTimeInterval: randomDuration(base: cfg.hold, jitter: cfg.holdJitter, minimum: 0.005))
                if !postMouse(.leftMouseUp, at: point) {
                    publish(status: "leftMouseUp 创建失败")
                }
                count += 1
                publish(clicks: count)
            }

            let gap = randomDuration(base: cfg.interval, jitter: cfg.jitter, minimum: 0.05)
            gaps.append(gap)
            if gaps.count > 40 {
                gaps.removeFirst(gaps.count - 40)
            }
            publish(gaps: gaps)
            nextClickAt = Date().addingTimeInterval(gap)
        }

        if state != .idle {
            publish(state: .idle, status: "已停止")
        }
    }

    private func finish(_ status: String, state: ClickerState = .idle) {
        lock.lock()
        stopRequested = true
        lock.unlock()
        publish(state: state, status: status, elapsed: currentElapsed())
    }

    private func waitWithHotkeys(_ seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(max(0, seconds))

        while Date() < deadline {
            if isStopRequested {
                return true
            }

            pollHotkeys()

            if isStopRequested {
                return true
            }

            let remaining = deadline.timeIntervalSinceNow
            if remaining > 0 {
                Thread.sleep(forTimeInterval: min(0.02, remaining))
            }
        }

        return isStopRequested
    }

    private func pollHotkeys() {
        if CGEventSource.keyState(.combinedSessionState, key: 53) {
            stop(reason: "已停止 (ESC)")
            return
        }

        let down = CGEventSource.keyState(.combinedSessionState, key: 100)
        if down && !f8WasDown {
            if state == .countdown {
                stop(reason: "已取消 (F8)")
            } else {
                pauseOrResume()
            }
        }
        f8WasDown = down
    }

    private func postMouse(_ type: CGEventType, at point: CGPoint) -> Bool {
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else {
            return false
        }
        event.post(tap: .cghidEventTap)
        return true
    }

    private var isStopRequested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    private var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    private func currentElapsed() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return paused ? elapsedBeforePause : elapsedBeforePause + Date().timeIntervalSince(resumedAt)
    }

    private func randomDuration(base: Double, jitter: Double, minimum: Double) -> Double {
        let low = max(minimum, base - abs(jitter))
        let high = max(low, base + abs(jitter))
        return Double.random(in: low...high)
    }

    private func clamped(_ value: Double, min lower: Double, max upper: Double) -> Double {
        min(max(value, lower), upper)
    }

    private func publish(
        state: ClickerState? = nil,
        status: String? = nil,
        clicks: Int? = nil,
        elapsed: TimeInterval? = nil,
        gaps: [Double]? = nil
    ) {
        onMain {
            if let state { self.state = state }
            if let status { self.statusText = status }
            if let clicks { self.clicks = clicks }
            if let elapsed { self.elapsed = elapsed }
            if let gaps { self.recentGaps = gaps }
        }
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
