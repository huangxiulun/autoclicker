import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var engine: ClickerEngine
    @AppStorage("AutoClickerGUI.alwaysOnTop") private var alwaysOnTop = false

    @State private var permissionTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()
    @State private var localKeyMonitor: Any?
    @State private var globalKeyMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header

            if !engine.permissionGranted {
                permissionBanner
            }

            statusCard
            settingsCard

            VStack(alignment: .leading, spacing: 4) {
                Toggle("鼠标移动超过约 30 像素时停止", isOn: $engine.stopOnMove)
                Toggle("窗口置顶（一直显示在最前面）", isOn: $alwaysOnTop)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)

            HStack(spacing: 8) {
                Button {
                    engine.start()
                } label: {
                    Label("开始", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(engine.state == .countdown || engine.state == .running || engine.state == .paused)

                Button {
                    if engine.state == .countdown {
                        engine.stop(reason: "已取消")
                    } else {
                        engine.pauseOrResume()
                    }
                } label: {
                    Label(
                        engine.state == .countdown ? "取消" : engine.state == .paused ? "继续" : "暂停",
                        systemImage: engine.state == .countdown ? "xmark" : engine.state == .paused ? "play.fill" : "pause.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(engine.state != .countdown && engine.state != .running && engine.state != .paused)

                Button {
                    engine.stop()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            HStack {
                Text("F8 全局暂停/继续 · ESC 全局停止")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1fs", engine.elapsed))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 420, height: engine.permissionGranted ? 420 : 470)
        .background(WindowAccessor(isAlwaysOnTop: $alwaysOnTop))
        .onAppear {
            engine.refreshPermission()
            engine.hotkeysEnabled = false
            engine.ignoreOwnWindowClicks = true
            installKeyMonitors()
        }
        .onReceive(permissionTimer) { _ in
            engine.refreshPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            engine.refreshPermission()
        }
        .onDisappear {
            engine.stop(reason: "窗口已关闭")
            removeKeyMonitors()
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "cursorarrow.click.2")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Text("自动点击器")
                .font(.system(size: 16, weight: .semibold))

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(engine.state.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised")
                Text("需要辅助功能权限")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("请求") {
                    engine.requestAccessibilityPermission()
                }
                .buttonStyle(.borderless)
                Button("设置") {
                    engine.openAccessibilitySettings()
                }
                .buttonStyle(.borderless)
                Button("刷新") {
                    engine.refreshPermission()
                }
                .buttonStyle(.borderless)
            }
            Text("授权对象：AutoClickerGUI；重建后需重新授权。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(9)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(engine.statusText)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                Spacer()

                Text(clickCountText)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: Double(engine.clicks), total: Double(max(engine.clickLimit, 1)))
                .progressViewStyle(.linear)
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("参数")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                settingRow("间隔", value: $engine.interval, suffix: "s")
                settingRow("波动", value: $engine.jitter, suffix: "±s")
                settingRow("按压", value: $engine.hold, suffix: "s")
                settingRow("按压波动", value: $engine.holdJitter, suffix: "±s")
                settingRow("持续", value: $engine.duration, suffix: "s / 0不限")
                limitRow("次数", value: $engine.clickLimit, suffix: "0不限")
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
    }

    private var clickCountText: String {
        if engine.clickLimit == 0 {
            return "\(engine.clicks) / 不限"
        }
        return "\(engine.clicks) / \(engine.clickLimit)"
    }

    @ViewBuilder
    private func settingRow(_ title: String, value: Binding<Double>, suffix: String) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 88)
            Text(suffix)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func limitRow(_ title: String, value: Binding<Int>, suffix: String) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 88)
            Text(suffix)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private func installKeyMonitors() {
        guard localKeyMonitor == nil else { return }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyEvent(event) ? nil : event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            _ = handleKeyEvent(event)
        }
    }

    private func removeKeyMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let isHotkey = event.keyCode == 53 || event.keyCode == 100
        if event.isARepeat {
            return isHotkey
        }

        switch event.keyCode {
        case 53:
            engine.stop(reason: "已停止 (ESC)")
            return true
        case 100:
            if engine.state == .countdown {
                engine.stop(reason: "已取消 (F8)")
            } else {
                engine.pauseOrResume()
            }
            return true
        default:
            return false
        }
    }

    private var statusColor: Color {
        switch engine.state {
        case .running: return .green
        case .countdown, .paused: return .orange
        case .finished: return .blue
        case .idle: return .gray
        }
    }
}

struct WindowAccessor: NSViewRepresentable {
    @Binding var isAlwaysOnTop: Bool

    func makeNSView(context: Context) -> WindowAccessView {
        let view = WindowAccessView()
        view.onWindowAvailable = { [weak view] in
            guard let view else { return }
            self.apply(to: view.window)
        }
        DispatchQueue.main.async {
            self.apply(to: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: WindowAccessView, context: Context) {
        nsView.onWindowAvailable = { [weak nsView] in
            guard let nsView else { return }
            self.apply(to: nsView.window)
        }
        DispatchQueue.main.async {
            self.apply(to: nsView.window)
        }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        window.level = isAlwaysOnTop ? .floating : .normal

        if isAlwaysOnTop {
            window.collectionBehavior.insert(.canJoinAllSpaces)
            window.orderFrontRegardless()
        } else {
            window.collectionBehavior.remove(.canJoinAllSpaces)
        }
    }
}

final class WindowAccessView: NSView {
    var onWindowAvailable: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowAvailable?()
    }
}

private extension ClickerState {
    var label: String {
        switch self {
        case .idle: return "就绪"
        case .countdown: return "倒计时"
        case .running: return "运行中"
        case .paused: return "已暂停"
        case .finished: return "完成"
        }
    }
}
