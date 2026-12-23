import Foundation
import CoreGraphics
import ApplicationServices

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
           autoclicker --stop-on-move

    默认跟随当前鼠标位置点击, 间隔和按压时长都有随机波动。
    运行后倒计时 3 秒, 把鼠标移到要点击的位置(如直播点赞按钮)上。
    开始后按 F8 暂停/继续; 按 ESC 停止; Ctrl+C 也可以。

    选项:
       --jitter 秒        间隔波动 ±秒数, 默认 0.02
       --hold 秒          鼠标按下基准秒数, 默认 0.02
       --hold-jitter 秒   按压波动 ±秒数, 默认 0.005
       --clicks 次        点击次数上限, 0 表示不限, 默认 0
       --stop-on-move     鼠标移动超过约 30 像素时自动停止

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

func parseArguments() -> ClickerConfig {
    var config = ClickerConfig()
    let args = Array(CommandLine.arguments.dropFirst())

    if args.contains("--help") || args.contains("-h") {
        usage()
    }

    var positionals: [String] = []
    var i = 0

    while i < args.count {
        let arg = args[i]

        switch arg {
        case "--stop-on-move":
            config.stopOnMove = true
        case "--clicks":
            i += 1
            guard i < args.count else {
                fail("--clicks 缺少数值")
            }
            guard let value = Int(args[i]), value >= 0, value <= 1_000_000 else {
                fail("--clicks 需在 0~1000000 之间, 0 表示不限")
            }
            config.clickLimit = value
        case "--jitter", "--hold", "--hold-jitter":
            i += 1
            guard i < args.count else {
                fail("\(arg) 缺少数值")
            }
            let value = parseDouble(args[i], arg)
            switch arg {
            case "--jitter": config.jitter = value
            case "--hold": config.hold = value
            case "--hold-jitter": config.holdJitter = value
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
        config.interval = parseDouble(positionals[0], "间隔秒数")
    }
    if positionals.count >= 2 {
        config.duration = parseDouble(positionals[1], "持续秒数")
    }

    guard config.interval >= 0.05 && config.interval <= 3600 else {
        fail("间隔秒数需在 0.05~3600 之间")
    }
    guard config.duration >= 0 && config.duration <= 86400 else {
        fail("持续秒数需在 0~86400 之间, 0 表示不限时")
    }
    guard config.jitter >= 0 && config.jitter <= config.interval else {
        fail("--jitter 需在 0~间隔秒数 之间")
    }
    guard config.hold >= 0.005 && config.hold <= 5 else {
        fail("--hold 需在 0.005~5 秒之间")
    }
    guard config.holdJitter >= 0 && config.holdJitter <= config.hold else {
        fail("--hold-jitter 需在 0~--hold 之间")
    }

    return config
}

@main
struct AutoClickerCLI {
    static func main() {
        let config = parseArguments()

        signal(SIGINT) { _ in
            print("\n已停止 (Ctrl+C)")
            exit(0)
        }

        let engine = ClickerEngine()
        engine.interval = config.interval
        engine.duration = config.duration
        engine.clickLimit = config.clickLimit
        engine.jitter = config.jitter
        engine.hold = config.hold
        engine.holdJitter = config.holdJitter
        engine.stopOnMove = config.stopOnMove
        engine.onLog = { message in
            print(message)
            fflush(stdout)
        }

        engine.start()
        engine.waitUntilFinished()
    }
}
