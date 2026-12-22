import Foundation
import CoreGraphics
import ApplicationServices

struct Options {
    var interval: Double = 0.1
    var duration: Double = 0
    var maxClicks: Int = 0
    var jitter: Double = 0.02
    var hold: Double = 0.02
    var holdJitter: Double = 0.005
}

func fail(_ message: String) -> Never {
    print(message)
    exit(1)
}

func usage() -> Never {
    let msg = """
    用法: autoclicker [间隔秒数] [持续秒数] [选项]

      例: autoclicker            每 0.1 秒左右点一次, 一直点到按 ESC 或 Ctrl+C
           autoclicker 0.1 60    每 0.1 秒左右点一次, 持续 60 秒后自动停止
           autoclicker 0.3 60    每 0.3 秒左右点一次, 持续 60 秒后自动停止
           autoclicker 0.1 60 --jitter 0.01 --hold 0.02 --hold-jitter 0.005
           autoclicker --clicks 1000

    默认跟随当前鼠标位置点击, 间隔和按压时长都有随机波动。
    运行后倒计时 3 秒, 把鼠标移到要点击的位置(如直播点赞按钮)上。
    开始后按 F8 暂停/继续; 按 ESC 停止; Ctrl+C 也可以。

    选项:
       --jitter 秒        间隔波动 ±秒数, 默认 0.02
       --hold 秒          鼠标按下基准秒数, 默认 0.02
       --hold-jitter 秒   按压波动 ±秒数, 默认 0.005
       --clicks 次        点击次数上限, 0 表示不限, 默认 0

    需要给终端「辅助功能」权限: 系统设置 -> 隐私与安全性 -> 辅助功能。
    """
    print(msg)
    exit(0)
}

func parseDouble(_ text: String, _ name: String) -> Double {
    guard let value = Double(text), value.isFinite else {
        fail("\(name) 必须是有效数字")
    }
    return value
}

func parseArguments() -> Options {
    var options = Options()
    let args = Array(CommandLine.arguments.dropFirst())

    if args.contains("--help") || args.contains("-h") {
        usage()
    }

    var positionals: [String] = []
    var i = 0

    while i < args.count {
        let arg = args[i]

        switch arg {
        case "--clicks":
            i += 1
            guard i < args.count else {
                fail("--clicks 缺少数值")
            }
            guard let value = Int(args[i]), value >= 0, value <= 1_000_000 else {
                fail("--clicks 需在 0~1000000 之间, 0 表示不限")
            }
            options.maxClicks = value
        case "--jitter", "--hold", "--hold-jitter":
            i += 1
            guard i < args.count else {
                fail("\(arg) 缺少数值")
            }
            let value = parseDouble(args[i], arg)
            switch arg {
            case "--jitter": options.jitter = value
            case "--hold": options.hold = value
            case "--hold-jitter": options.holdJitter = value
            default: break
            }
        default:
            if arg.hasPrefix("-") {
                fail("未知参数: \(arg)")
            }
            positionals.append(arg)
        }

        i += 1
    }

    guard positionals.count <= 2 else {
        fail("参数太多, 最多支持: autoclicker [间隔秒数] [持续秒数]")
    }

    if positionals.count >= 1 {
        options.interval = parseDouble(positionals[0], "间隔秒数")
    }
    if positionals.count >= 2 {
        options.duration = parseDouble(positionals[1], "持续秒数")
    }

    guard options.interval >= 0.05 && options.interval <= 3600 else {
        fail("间隔秒数需在 0.05~3600 之间")
    }
    guard options.duration >= 0 && options.duration <= 86400 else {
        fail("持续秒数需在 0~86400 之间, 0 表示不限时")
    }
    guard options.jitter >= 0 && options.jitter <= options.interval else {
        fail("--jitter 需在 0~间隔秒数 之间")
    }
    guard options.hold >= 0.005 && options.hold <= 5 else {
        fail("--hold 需在 0.005~5 秒之间")
    }
    guard options.holdJitter >= 0 && options.holdJitter <= options.hold else {
        fail("--hold-jitter 需在 0~--hold 之间")
    }

    return options
}

func randomDuration(base: Double, jitter: Double, minimum: Double) -> Double {
    let low = max(minimum, base - abs(jitter))
    let high = max(low, base + abs(jitter))
    return Double.random(in: low...high)
}

func sleepSeconds(_ seconds: Double) {
    let clamped = max(0, min(seconds, 60))
    let microseconds = UInt32(clamped * 1_000_000)
    if microseconds > 0 {
        usleep(microseconds)
    }
}

let options = parseArguments()

if !AXIsProcessTrusted() {
    print("⚠️ 终端还没有「辅助功能」权限。")
    print("请到: 系统设置 -> 隐私与安全性 -> 辅助功能, 打开终端(或 iTerm)的开关, 然后重新运行。")
    print("正在为你打开设置面板...")
    _ = Process.launchedProcess(launchPath: "/usr/bin/open",
        arguments: ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"])
    exit(1)
}

signal(SIGINT) { _ in
    print("\n已停止 (Ctrl+C)")
    exit(0)
}

func post(_ type: CGEventType, at p: CGPoint) -> Bool {
    guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else {
        return false
    }
    e.post(tap: .cghidEventTap)
    return true
}

func escPressed() -> Bool {
    CGEventSource.keyState(.combinedSessionState, key: 53)
}

var f8WasDown = false

func f8PressedEdge() -> Bool {
    let down = CGEventSource.keyState(.combinedSessionState, key: 100)
    let pressedThisFrame = down && !f8WasDown
    f8WasDown = down
    return pressedThisFrame
}

func activeElapsed(elapsedBeforePause: TimeInterval, paused: Bool, resumedAt: Date) -> TimeInterval {
    paused ? elapsedBeforePause : elapsedBeforePause + Date().timeIntervalSince(resumedAt)
}

let gapLow = max(0.05, options.interval - options.jitter)
let gapHigh = options.interval + options.jitter
let holdLow = max(0.005, options.hold - options.holdJitter)
let holdHigh = options.hold + options.holdJitter

print("3 秒后开始点击, 把鼠标移到目标位置...")
for s in (1...3).reversed() {
    print("\(s)...")
    fflush(stdout)
    usleep(1_000_000)
    if escPressed() {
        print("已取消 (ESC)")
        exit(0)
    }
    if f8PressedEdge() {
        print("已取消 (F8)")
        exit(0)
    }
}

guard let start = CGEvent(source: nil)?.location else {
    fail("无法读取鼠标位置")
}

var elapsedBeforePause: TimeInterval = 0
var resumedAt = Date()
var paused = false

let durationText = options.duration > 0 ? ", 持续 \(options.duration)s" : ""
let clickLimitText = options.maxClicks > 0 ? ", 目标 \(options.maxClicks) 次" : ""
print("开始: 跟随当前鼠标位置, 间隔 \(gapLow)~\(gapHigh)s, 按压 \(holdLow)~\(holdHigh)s" + durationText + clickLimitText + ", F8 暂停/继续, ESC 停止")
fflush(stdout)

var n = 0
var nextClickAt = Date()

while true {
    if escPressed() {
        print("\n已停止 (ESC), 共点击 \(n) 次")
        exit(0)
    }

    if f8PressedEdge() {
        paused.toggle()
        if paused {
            elapsedBeforePause += Date().timeIntervalSince(resumedAt)
            print("\nF8 已暂停, 共点击 \(n) 次。再按 F8 继续, ESC 退出。")
        } else {
            resumedAt = Date()
            if nextClickAt < resumedAt {
                nextClickAt = resumedAt
            }
            print("\nF8 已继续。")
        }
        fflush(stdout)
    }

    let elapsed = activeElapsed(elapsedBeforePause: elapsedBeforePause, paused: paused, resumedAt: resumedAt)
    if options.duration > 0 && elapsed >= options.duration {
        print("完成, 共点击 \(n) 次, 实际运行 \(String(format: "%.1f", elapsed))s")
        exit(0)
    }

    if paused {
        sleepSeconds(0.02)
        continue
    }

    if Date() < nextClickAt {
        sleepSeconds(min(0.02, nextClickAt.timeIntervalSinceNow))
        continue
    }

    let loc = CGEvent(source: nil)?.location ?? start

    if post(.leftMouseDown, at: loc) {
        sleepSeconds(randomDuration(base: options.hold, jitter: options.holdJitter, minimum: 0.005))
        if !post(.leftMouseUp, at: loc) {
            print("⚠️ leftMouseUp 创建失败")
        }
        n += 1

        if options.maxClicks > 0 && n >= options.maxClicks {
            print("完成, 共点击 \(n) 次")
            exit(0)
        }
    } else {
        print("⚠️ leftMouseDown 创建失败")
    }

    let gap = randomDuration(base: options.interval, jitter: options.jitter, minimum: 0.05)
    nextClickAt = Date().addingTimeInterval(gap)
}
