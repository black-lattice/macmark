import AppKit
import Carbon

final class HotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static var nextID: UInt32 = 0
    private let id: UInt32
    private(set) var registeredShortcut: CaptureShortcut?
    var action: () -> Void
    init(action: @escaping () -> Void) {
        self.action = action
        Self.nextID += 1; id = Self.nextID
    }
    func register(_ shortcut: CaptureShortcut = .defaultValue) -> Bool {
        guard shortcut.isValid else { return false }
        if reference != nil, registeredShortcut == shortcut { return true }
        if handler == nil, !installHandler() { return false }
        var replacement: EventHotKeyRef?
        let result = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers,
                                        EventHotKeyID(signature: 0x4D4D4152, id: id),
                                        GetApplicationEventTarget(), 0, &replacement)
        guard result == noErr else { return false }
        unregister()
        reference = replacement
        registeredShortcut = shortcut
        return true
    }
    private func installHandler() -> Bool {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            var eventID = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &eventID) == noErr,
                  eventID.signature == 0x4D4D4152, eventID.id == hotKey.id else { return OSStatus(eventNotHandledErr) }
            hotKey.action()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }
    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        registeredShortcut = nil
    }
    deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Hold existing Carbon registrations until every new combination is available.
final class GlobalShortcuts {
    private var registered: [ShortcutAction: HotKey] = [:]
    private let perform: (ShortcutAction) -> Void

    init(perform: @escaping (ShortcutAction) -> Void) {
        self.perform = perform
    }

    func register(_ bindings: ShortcutBindings, allowPartial: Bool = false) -> [ShortcutAction] {
        var next: [ShortcutAction: HotKey] = [:]
        var failed: [ShortcutAction] = []
        for action in ShortcutAction.allCases where action.isGlobal {
            guard let value = bindings[action] else { continue }
            // A swap can reuse the same physical registration even if its action changes.
            if let existing = registered.values.first(where: {
                $0.registeredShortcut?.keyCode == value.keyCode && $0.registeredShortcut?.modifiers == value.modifiers
            }) {
                next[action] = existing
                continue
            }
            let hotKey = HotKey {}
            if hotKey.register(value) { next[action] = hotKey }
            else {
                failed.append(action)
                if !allowPartial { return failed }
            }
        }
        for (action, hotKey) in next {
            hotKey.action = { [perform] in perform(action) }
        }
        registered = next
        return failed
    }

    func unregisterAll() { registered.removeAll() }
}
