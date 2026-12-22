import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var engine: ClickerEngine
    @AppStorage("AutoClickerGUI.alwaysOnTop") private var alwaysOnTop = false
    @State private var permissionTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()
    @State private var keyMonitor: Any?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                Text("自动点击器")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(engine.state.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if !engine.permissionGranted {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.raised")
                        Text("需要辅助功能权限")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button("请求权限") {
                            engine.requestAccessibilityPermission()
                        }
                        .buttonStyle(.borderless)

                        Button("去设置") {
                            engine.openAccessibilitySettings()
                        }
                        .buttonStyle(.borderless)

                        Button("刷新") {
                            engine.refreshPermission()
                        }
                        .buttonStyle(.borderless)
                    }

                    Text("授权对象：AutoClickerGUI。重新构建后会变成新的签名，需要重新授权。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(engine.statusText)
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text("\(engine.clicks) / \(engine.clickLimit)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                ProgressView(value: Double(engine.clicks), total: Double(max(engine.clickLimit, 1)))
                    .progressViewStyle(.linear)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                settingRow("间隔", value: $engine.interval, suffix: "s")
                settingRow("波动", value: $engine.jitter, suffix: "±s")
                settingRow("按压", value: $engine.hold, suffix: "s")
                settingRow("按压波动", value: $engine.holdJitter, suffix: "±s")
                settingRow("持续", value: $engine.duration, suffix: "s / 0不限")
                limitRow("次数", value: $engine.clickLimit, suffix: "0不限")
            }

            Toggle("鼠标移动超过约 30 像素时停止", isOn: $engine.stopOnMove)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            Toggle("窗口置顶（一直显示在最前面）", isOn: $alwaysOnTop)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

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
                Text("F8 暂停/继续 · ESC 停止")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1fs", engine.elapsed))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 420, height: 430)
        .background(WindowAccessor(isAlwaysOnTop: $alwaysOnTop))
        .onAppear {
            engine.refreshPermission()
            engine.hotkeysEnabled = false
            engine.ignoreOwnWindowClicks = true
            installKeyMonitor()
        }
        .onReceive(permissionTimer) { _ in
            engine.refreshPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            engine.refreshPermission()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                engine.stop(reason: "已停止 (ESC)")
                return nil
            }

            if event.keyCode == 100 {
                if engine.state == .countdown {
                    engine.stop(reason: "已取消 (F8)")
                } else {
                    engine.pauseOrResume()
                }
                return nil
            }

            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    @ViewBuilder
    private func settingRow(_ title: String, value: Binding<Double>, suffix: String) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 96)
            Text(suffix)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func limitRow(_ title: String, value: Binding<Int>, suffix: String) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 96)
            Text(suffix)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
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
