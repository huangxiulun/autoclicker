import Foundation
import AppKit
import Carbon.HIToolbox

final class GUIHotKeyController {
    private let engine: ClickerEngine
    private let hotKeySignature = OSType(0x41434C4B) // ACLK

    private var eventHandlerRef: EventHandlerRef?
    private var f8HotKeyRef: EventHotKeyRef?
    private var escHotKeyRef: EventHotKeyRef?

    init(engine: ClickerEngine) {
        self.engine = engine
        install()
    }

    deinit {
        uninstall()
    }

    private func install() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handler: EventHandlerUPP = { _, event, userData in
            guard let userData else { return noErr }
            let controller = Unmanaged<GUIHotKeyController>.fromOpaque(userData).takeUnretainedValue()
            controller.handle(event)
            return noErr
        }

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            &eventHandlerRef
        )

        guard installStatus == noErr else {
            engine.setHotkeyStatus("全局热键处理器注册失败")
            return
        }

        let f8Status = registerHotKey(
            id: 1,
            keyCode: UInt32(kVK_F8),
            modifiers: 0,
            ref: &f8HotKeyRef
        )

        let escStatus = registerHotKey(
            id: 2,
            keyCode: UInt32(kVK_Escape),
            modifiers: 0,
            ref: &escHotKeyRef
        )

        if f8Status != noErr || escStatus != noErr {
            engine.setHotkeyStatus("部分全局热键注册失败，请检查快捷键占用")
        } else {
            engine.setHotkeyStatus("")
        }
    }

    private func registerHotKey(
        id: UInt32,
        keyCode: UInt32,
        modifiers: UInt32,
        ref: inout EventHotKeyRef?
    ) -> OSStatus {
        let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: id)
        return RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
    }

    private func handle(_ event: EventRef?) {
        guard let event else { return }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr, hotKeyID.signature == hotKeySignature else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            switch hotKeyID.id {
            case 1:
                if self.engine.state == .countdown {
                    self.engine.stop(reason: "已取消 (F8)")
                } else {
                    self.engine.pauseOrResume()
                }
            case 2:
                self.engine.stop(reason: "已停止 (ESC)")
            default:
                break
            }
        }
    }

    func uninstall() {
        if let f8HotKeyRef {
            UnregisterEventHotKey(f8HotKeyRef)
            self.f8HotKeyRef = nil
        }
        if let escHotKeyRef {
            UnregisterEventHotKey(escHotKeyRef)
            self.escHotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}
