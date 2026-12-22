import Foundation
import CoreGraphics
import ApplicationServices
import AppKit
import Combine

enum ClickerState: String {
    case idle
    case countdown
    case running
    case paused
    case finished
}

struct ClickerConfig {
    var interval: Double = 0.1
    var duration: Double = 0
    var clickLimit: Int = 0
    var jitter: Double = 0.02
    var hold: Double = 0.02
    var holdJitter: Double = 0.005
    var stopOnMove: Bool = false
}

final class ClickerEngine: ObservableObject {
    @Published private(set) var state: ClickerState = .idle
    @Published private(set) var statusText = "就绪"
    @Published private(set) var clicks = 0
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var recentGaps: [Double] = []
    @Published private(set) var permissionGranted = false
    @Published private(set) var hotkeyStatus = ""

    @Published var interval = 0.1
    @Published var duration: Double = 0
    @Published var clickLimit = 1000
    @Published var jitter = 0.02
    @Published var hold = 0.02
    @Published var holdJitter = 0.005
    @Published var stopOnMove = false

    var onLog: ((String) -> Void)?
    var hotkeysEnabled = true
    var ignoreOwnWindowClicks = true

    private let lock = NSLock()
    private var worker: Thread?
    private var hotkeyWorker: Thread?
    private var stopRequested = false
    private var hotkeyStopRequested = false
    private var paused = false
    private var phase: ClickerState = .idle
    private var elapsedBeforePause: TimeInterval = 0
    private var resumedAt = Date()
    private var nextClickAt = Date()
    private var f8WasDown = false
    private var totalClicks = 0

    init() {
        refreshPermission()
    }

    func refreshPermission() {
        let granted = AXIsProcessTrusted()
        onMain {
            self.permissionGranted = granted
        }
    }

    func setHotkeyStatus(_ status: String) {
        onMain {
            self.hotkeyStatus = status
        }
    }

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        let granted = AXIsProcessTrustedWithOptions(options)
        onMain {
            self.permissionGranted = granted
        }
        if !granted {
            openAccessibilitySettings()
        }
    }

    func openAccessibilitySettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        _ = Process.launchedProcess(launchPath: "/usr/bin/open", arguments: [url])
    }

    func start() {
        refreshPermission()

        guard permissionGranted else {
            let message = "请先开启辅助功能权限，脚本已尝试打开设置面板。"
            publish(status: message)
            log(message)
            openAccessibilitySettings()
            return
        }

        guard !isWorking else {
            return
        }

        let cfg = ClickerConfig(
            interval: clamped(interval, min: 0.05, max: 3600),
            duration: max(0, min(duration, 86400)),
            clickLimit: max(0, min(clickLimit, 1_000_000)),
            jitter: max(0, min(jitter, interval)),
            hold: clamped(hold, min: 0.005, max: 5),
            holdJitter: max(0, min(holdJitter, hold)),
            stopOnMove: stopOnMove
        )

        lock.lock()
        stopRequested = false
        paused = false
        elapsedBeforePause = 0
        resumedAt = Date()
        nextClickAt = Date()
        f8WasDown = false
        totalClicks = 0
        hotkeyStopRequested = false
        phase = .countdown
        lock.unlock()

        publish(state: .countdown, status: "3 秒后开始", clicks: 0, elapsed: 0, gaps: [])
        log("3 秒后开始点击, 把鼠标移到目标位置...")

        let thread = Thread { [weak self] in
            self?.run(cfg: cfg)
        }

        lock.lock()
        worker = thread
        lock.unlock()

        thread.start()
        startHotkeyMonitor()
    }

    func stop(reason: String = "已停止") {
        guard isWorking || state == .countdown || state == .running || state == .paused else {
            publish(status: "当前没有运行中的任务")
            return
        }

        lock.lock()
        stopRequested = true
        hotkeyStopRequested = true
        paused = false
        phase = .idle
        let count = totalClicks
        lock.unlock()

        let message = count > 0 ? "\(reason), 共点击 \(count) 次" : reason
        publish(state: .idle, status: message, elapsed: currentElapsed())
        log(message)
    }

    func pauseOrResume() {
        lock.lock()
        let currentPhase = phase
        lock.unlock()

        guard currentPhase == .running || currentPhase == .paused else {
            return
        }

        lock.lock()
        paused.toggle()
        let nowPaused = paused
        let now = Date()
        let count = totalClicks
        phase = nowPaused ? .paused : .running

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
            let message = "F8 已暂停, 共点击 \(count) 次。再按 F8 继续, ESC 退出。"
            publish(state: .paused, status: message)
            log(message)
        } else {
            publish(state: .running, status: "运行中")
            log("F8 已继续。")
        }
    }

    func waitUntilFinished() {
        while isWorking {
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    private var isWorking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return worker?.isExecuting == true
    }

    private func run(cfg: ClickerConfig) {
        for second in (1...3).reversed() {
            publish(status: "\(second) 秒后开始")
            log("\(second)...")
            if sleepCheckingStop(1) {
                finish("已取消")
                return
            }
        }

        let startPoint = CGEvent(source: nil)?.location ?? .zero

        lock.lock()
        elapsedBeforePause = 0
        resumedAt = Date()
        nextClickAt = Date()
        paused = false
        phase = .running
        lock.unlock()

        publish(state: .running, status: "运行中")
        log("开始: \(configText(cfg)), F8 暂停/继续, ESC 停止")

        var gaps: [Double] = []

        while true {
            if sleepCheckingStop(0.02) {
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

            if cfg.clickLimit > 0 && totalClicks >= cfg.clickLimit {
                finish("完成：达到点击次数", state: .finished)
                return
            }

            let point = CGEvent(source: nil)?.location ?? startPoint

            if cfg.stopOnMove {
                let dx = point.x - startPoint.x
                let dy = point.y - startPoint.y
                if dx * dx + dy * dy > 900 {
                    finish("检测到鼠标移动, 已停止", state: .finished)
                    return
                }
            }

            if Date() < nextClickAt {
                continue
            }

            if ignoreOwnWindowClicks && pointerInsideOwnWindow() {
                let message = "鼠标在 AutoClickerGUI 窗口上，已跳过点击。请把鼠标移到目标位置。"
                publish(status: message)
                log(message)
                nextClickAt = Date().addingTimeInterval(0.1)
                continue
            }

            if postMouse(.leftMouseDown, at: point) {
                Thread.sleep(forTimeInterval: randomDuration(base: cfg.hold, jitter: cfg.holdJitter, minimum: 0.005))
                if !postMouse(.leftMouseUp, at: point) {
                    publish(status: "leftMouseUp 创建失败")
                    log("⚠️ leftMouseUp 创建失败")
                }

                lock.lock()
                totalClicks += 1
                let count = totalClicks
                lock.unlock()
                publish(clicks: count)
            } else {
                publish(status: "leftMouseDown 创建失败")
                log("⚠️ leftMouseDown 创建失败")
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
        hotkeyStopRequested = true
        phase = state
        let count = totalClicks
        lock.unlock()

        let message = count > 0 ? "\(status), 共点击 \(count) 次" : status
        publish(state: state, status: message, elapsed: currentElapsed())
        log(message)
    }

    private func sleepCheckingStop(_ seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(max(0, seconds))

        while Date() < deadline {
            if isStopRequested {
                return true
            }

            let remaining = deadline.timeIntervalSinceNow
            if remaining > 0 {
                Thread.sleep(forTimeInterval: min(0.05, remaining))
            }
        }

        return isStopRequested
    }

    private func startHotkeyMonitor() {
        guard hotkeysEnabled else {
            return
        }

        let thread = Thread { [weak self] in
            guard let self else { return }

            while !self.isHotkeyStopRequested && !self.isStopRequested {
                self.pollHotkeys()
                Thread.sleep(forTimeInterval: 0.02)
            }
        }

        lock.lock()
        hotkeyWorker = thread
        lock.unlock()

        thread.start()
    }

    private var isHotkeyStopRequested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hotkeyStopRequested
    }

    private func pointerInsideOwnWindow() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return false
        }

        let point = NSEvent.mouseLocation
        return NSApplication.shared.windows.contains { window in
            window.isVisible && window.frame.contains(point)
        }
    }

    private func pollHotkeys() {
        if CGEventSource.keyState(.combinedSessionState, key: 53) {
            stop(reason: "已停止 (ESC)")
            return
        }

        let down = CGEventSource.keyState(.combinedSessionState, key: 100)
        lock.lock()
        let pressedThisFrame = down && !f8WasDown
        f8WasDown = down
        let currentPhase = phase
        lock.unlock()

        if pressedThisFrame {
            if currentPhase == .countdown {
                stop(reason: "已取消 (F8)")
            } else {
                pauseOrResume()
            }
        }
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

    private func configText(_ cfg: ClickerConfig) -> String {
        let gapLow = max(0.05, cfg.interval - cfg.jitter)
        let gapHigh = cfg.interval + cfg.jitter
        let holdLow = max(0.005, cfg.hold - cfg.holdJitter)
        let holdHigh = cfg.hold + cfg.holdJitter

        var parts = [
            "跟随当前鼠标位置",
            "间隔 \(String(format: "%.3f", gapLow))~\(String(format: "%.3f", gapHigh))s",
            "按压 \(String(format: "%.3f", holdLow))~\(String(format: "%.3f", holdHigh))s"
        ]

        if cfg.duration > 0 {
            parts.append("持续 \(Int(cfg.duration))s")
        }
        if cfg.clickLimit > 0 {
            parts.append("目标 \(cfg.clickLimit) 次")
        }
        if cfg.stopOnMove {
            parts.append("鼠标移动停止")
        }

        return parts.joined(separator: ", ")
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

    private func log(_ message: String) {
        onLog?(message)
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
