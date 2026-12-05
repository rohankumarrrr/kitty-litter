import AppKit
import Carbon.HIToolbox

// Outside the repo: Carbon hot keys are still the one way to a global shortcut that needs no permissions.
@MainActor
final class Hotkeys {
    static let shared = Hotkeys()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    private static let signature: OSType = 0x5348_4453
    static let options = OptionBits(kEventHotKeyExclusive)
    static func options(exclusive: Bool) -> OptionBits {
        exclusive ? options : OptionBits(kEventHotKeyNoOptions)
    }
    var claimsKeys = true
    var allowUnclaimedRegistration: ((Int, Int, Bool) -> Bool)?

    @discardableResult
    func register(keyCode: Int, modifiers: Int, exclusive: Bool = true, handler: @escaping () -> Void) -> UInt32? {
        let id = nextID
        nextID += 1
        guard claimsKeys else {
            guard allowUnclaimedRegistration?(keyCode, modifiers, exclusive) ?? true else { return nil }
            handlers[id] = handler
            return id
        }
        installIfNeeded()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode),
            UInt32(modifiers),
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(),
            Self.options(exclusive: exclusive),
            &ref
        )
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        handlers[id] = handler
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: id)
    }

    func trigger(_ id: UInt32) {
        handlers[id]?()
    }

    var registeredIDs: [UInt32] { Array(handlers.keys).sorted() }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &id
            )
            guard status == noErr, id.signature == Hotkeys.signature else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Hotkeys.shared.handlers[id.id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

struct Shortcut: Equatable {
    let keyCode: Int
    let modifiers: Int
    let key: String
    let keyModifiers: NSEvent.ModifierFlags
    let label: String

    static let ask = Shortcut(keyCode: kVK_Space, modifiers: optionKey, key: " ", keyModifiers: .option, label: "⌥Space")
    static let fix = Shortcut(keyCode: kVK_ANSI_F, modifiers: controlKey | optionKey, key: "f", keyModifiers: [.control, .option], label: "⌃⌥F")
    static let messages = Shortcut(keyCode: kVK_ANSI_B, modifiers: controlKey | cmdKey, key: "b", keyModifiers: [.control, .command], label: "⌃⌘B")
}
