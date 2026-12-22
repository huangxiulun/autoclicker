import Foundation
import CoreGraphics
import ApplicationServices

func usage() -> Never {
    let msg = """
    用法: autoclicker [间隔秒数] [持续秒数]

      例: autoclicker 0.3       每 0.3 秒点一次, 一直点到按 ESC 或 Ctrl+C
          autoclicker 0.3 60    每 0.3 秒点一次, 持续 60 秒后自动停止
          autoclicker 0.5 300   每 0.5 秒点一次, 持续 5 分钟

    运行后倒计时 3 秒, 把鼠标移到要点击的位置(如直播点赞按钮)上别动。
    开始后移动鼠标超过一小段距离也会自动停止; 按 ESC 立即停止, Ctrl+C 也可以。
    需要给终端「辅助功能」权限: 系统设置 -> 隐私与安全性 -> 辅助功能。
    """
    print(msg)
    exit(0)
}

let args = CommandLine.arguments
if args.contains("--help") || args.contains("-h") {
    usage()
}

let interval = args.count > 1 ? (Double(args[1]) ?? 0.3) : 0.3
let duration = args.count > 2 ? (Double(args[2]) ?? 0) : 0
if interval < 0.05 {
    print("间隔太小(最小 0.05 秒)")
    exit(1)
}
if duration < 0 {
    print("持续秒数不能为负数")
    exit(1)
}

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

func post(_ type: CGEventType, at p: CGPoint) {
    if let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left) {
        e.post(tap: .cghidEventTap)
    }
}

func escPressed() -> Bool {
    CGEventSource.keyState(.combinedSessionState, key: 53)
}

print("3 秒后开始点击, 把鼠标移到目标位置...")
for s in (1...3).reversed() {
    print("\(s)...")
    fflush(stdout)
    usleep(1_000_000)
    if escPressed() {
        print("已取消 (ESC)")
        exit(0)
    }
}

let start = CGEvent(source: nil)?.location ?? .zero
if start == .zero {
    print("无法读取鼠标位置")
    exit(1)
}
let startTime = Date()
print("开始: 位置 (\(Int(start.x)), \(Int(start.y))), 间隔 \(interval)s" + (duration > 0 ? ", 持续 \(duration)s" : "") + ", 按 ESC 或移动鼠标停止")
fflush(stdout)

var n = 0
while true {
    if escPressed() {
        print("\n已停止 (ESC), 共点击 \(n) 次")
        exit(0)
    }
    if duration > 0 && Date().timeIntervalSince(startTime) >= duration {
        break
    }
    let loc = CGEvent(source: nil)?.location ?? start
    let dx = loc.x - start.x
    let dy = loc.y - start.y
    if dx * dx + dy * dy > 900 {
        print("\n检测到鼠标移动, 已停止, 共点击 \(n) 次")
        exit(0)
    }
    post(.leftMouseDown, at: loc)
    usleep(20_000)
    post(.leftMouseUp, at: loc)
    n += 1
    usleep(UInt32(interval * 1_000_000))
}

print("完成, 共点击 \(n) 次")
