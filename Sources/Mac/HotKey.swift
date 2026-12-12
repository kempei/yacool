#if os(macOS)
import AppKit
import Carbon.HIToolbox

/// アプリが前面にないときにも効くショートカットキー (Carbon の RegisterEventHotKey)。
/// アクセシビリティの許可は要らない。
@MainActor
final class HotKey {
    /// 設定で選べるショートカット
    enum Shortcut: String, CaseIterable, Identifiable {
        case controlY, controlOptionY, optionCommandY, controlShiftY

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .controlY: "⌃Y"
            case .controlOptionY: "⌃⌥Y"
            case .optionCommandY: "⌥⌘Y"
            case .controlShiftY: "⌃⇧Y"
            }
        }

        var keyCode: UInt32 { UInt32(kVK_ANSI_Y) }

        var modifiers: UInt32 {
            switch self {
            case .controlY: UInt32(controlKey)
            case .controlOptionY: UInt32(controlKey | optionKey)
            case .optionCommandY: UInt32(optionKey | cmdKey)
            case .controlShiftY: UInt32(controlKey | shiftKey)
            }
        }
    }

    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void

    /// 押されたときのコールバックを C の関数から呼ぶための置き場
    private static var instances: [UInt32: HotKey] = [:]
    private static var nextID: UInt32 = 1
    private let id: UInt32

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        id = Self.nextID
        Self.nextID += 1
        Self.instances[id] = self
    }

    /// 登録し直す。nil なら解除だけ。ほかのアプリが使っていて登録できなければ false
    @discardableResult
    func register(_ shortcut: Shortcut?) -> Bool {
        unregister()
        guard let shortcut else { return true }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                let id = hotKeyID.id
                MainActor.assumeIsolated {
                    HotKey.instances[id]?.action()
                }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let hotKeyID = EventHotKeyID(signature: OSType(0x59414B55) /* 'YAKU' */, id: id)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &reference)
        return status == noErr
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
    }
}
#endif
