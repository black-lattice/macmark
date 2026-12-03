import AppKit
import Carbon

struct CaptureShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: NSEvent.ModifierFlags
    let keyEquivalent: String
    static let storageKey = "captureShortcut"
    static let textStorageKey = "textCaptureShortcut"
    static let textDefaultValue = CaptureShortcut(keyCode: UInt32(kVK_ANSI_O), modifiers: [.command, .shift], keyEquivalent: "o")
    static let modifierMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    static let defaultValue = CaptureShortcut(keyCode: UInt32(kVK_ANSI_X), modifiers: [.command, .shift], keyEquivalent: "x")
    private static let functionCodes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    private static let specialKeys: [Int: (String, String)] = [
        kVK_Space: (" ", "空格"), kVK_Tab: ("\t", "⇥"), kVK_Return: ("\r", "↩"),
        kVK_Delete: ("\u{7f}", "⌫"), kVK_ForwardDelete: (String(UnicodeScalar(NSDeleteFunctionKey)!), "⌦"),
        kVK_LeftArrow: (String(UnicodeScalar(NSLeftArrowFunctionKey)!), "←"),
        kVK_RightArrow: (String(UnicodeScalar(NSRightArrowFunctionKey)!), "→"),
        kVK_UpArrow: (String(UnicodeScalar(NSUpArrowFunctionKey)!), "↑"),
        kVK_DownArrow: (String(UnicodeScalar(NSDownArrowFunctionKey)!), "↓")
    ]
    var isValid: Bool { isValid(allowsPlainKey: false) }

    func isValid(allowsPlainKey: Bool) -> Bool {
        guard keyCode <= 127, keyCode != UInt32(kVK_Escape), keyEquivalent.count == 1,
              modifiers.subtracting(Self.modifierMask).isEmpty else { return false }
        if !modifiers.intersection([.command, .control, .option]).isEmpty || Self.functionCodes.contains(Int(keyCode)) {
            return true
        }
        return allowsPlainKey && (keyEquivalent.allSatisfy { $0.isLetter || $0.isNumber } ||
                                  keyCode == UInt32(kVK_Delete) || keyCode == UInt32(kVK_ForwardDelete))
    }
    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, keyEquivalent: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.keyEquivalent = keyEquivalent
    }
    init?(event: NSEvent, allowsPlainKey: Bool = false) {
        let code = Int(event.keyCode)
        let key: String
        if let index = Self.functionCodes.firstIndex(of: code) {
            key = String(UnicodeScalar(NSF1FunctionKey + index)!)
        } else if let special = Self.specialKeys[code] {
            key = special.0
        } else if let characters = event.characters(byApplyingModifiers: []), characters.count == 1,
                  !characters.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            key = characters.lowercased()
        } else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: event.modifierFlags.intersection(Self.modifierMask), keyEquivalent: key)
        guard isValid(allowsPlainKey: allowsPlainKey) else { return nil }
    }
    func matches(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection(Self.modifierMask) == modifiers,
              let pressed = CaptureShortcut(event: event, allowsPlainKey: true) else { return false }
        return keyEquivalent == pressed.keyEquivalent
    }
    var display: String {
        let key: String
        if let index = Self.functionCodes.firstIndex(of: Int(keyCode)) { key = "F\(index + 1)" }
        else { key = Self.specialKeys[Int(keyCode)]?.1 ?? keyEquivalent.uppercased() }
        return Self.modifierSymbols(modifiers) + key
    }
    static func modifierSymbols(_ flags: NSEvent.ModifierFlags) -> String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { flags.contains($0.0) }.map { $0.1 }.joined()
    }
    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if modifiers.contains(.command) { value |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { value |= UInt32(shiftKey) }
        if modifiers.contains(.option) { value |= UInt32(optionKey) }
        if modifiers.contains(.control) { value |= UInt32(controlKey) }
        return value
    }
    static func load(from defaults: UserDefaults = .standard, key storageKey: String = storageKey,
                     fallback: CaptureShortcut = .defaultValue) -> CaptureShortcut {
        guard let stored = defaults.dictionary(forKey: storageKey) else { return fallback }
        return CaptureShortcut(stored: stored, allowsPlainKey: false) ?? fallback
    }
    init?(stored: [String: Any], allowsPlainKey: Bool) {
        guard let code = stored["keyCode"] as? Int, (0...127).contains(code),
              let flags = stored["modifiers"] as? UInt, let key = stored["keyEquivalent"] as? String else { return nil }
        self.init(keyCode: UInt32(code), modifiers: NSEvent.ModifierFlags(rawValue: flags), keyEquivalent: key)
        guard isValid(allowsPlainKey: allowsPlainKey) else { return nil }
    }
    var stored: [String: Any] {
        ["keyCode": Int(keyCode), "modifiers": modifiers.rawValue, "keyEquivalent": keyEquivalent]
    }
    func save(to defaults: UserDefaults = .standard, key: String = storageKey) {
        defaults.set(stored, forKey: key)
    }
    func conflictingMenuTitle(in menu: NSMenu?, excluding managedItems: Set<NSMenuItem> = []) -> String? {
        for item in menu?.items ?? [] {
            if !managedItems.contains(item), item.keyEquivalent.lowercased() == keyEquivalent,
               item.keyEquivalentModifierMask.intersection(Self.modifierMask) == modifiers { return item.title }
            if let title = conflictingMenuTitle(in: item.submenu, excluding: managedItems) { return title }
        }
        return nil
    }
}
