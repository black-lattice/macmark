import AppKit
import Carbon

extension Tests {
    @MainActor static func shortcutBindings() {
        let suite = "MacMarkTests.bindings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let oldCapture = ShortcutAction.settings.defaultShortcut!
        oldCapture.save(to: defaults)
        let oldText = CaptureShortcut(keyCode: UInt32(kVK_ANSI_G), modifiers: [.control, .option], keyEquivalent: "g")
        oldText.save(to: defaults, key: CaptureShortcut.textStorageKey)
        var bindings = ShortcutBindings(defaults: defaults)
        expect(bindings[.capture] == oldCapture && bindings[.extractText] == oldText && bindings[.settings] == nil,
               "升级保留两个自定义全局快捷键，解决新增设置快捷键的冲突")
        expect(bindings.conflictMessage() == nil, "迁移后的默认绑定有效且不冲突")

        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: 0, context: nil, characters: "g",
                                     charactersIgnoringModifiers: "g", isARepeat: false, keyCode: UInt16(kVK_ANSI_G))!
        let custom = CaptureShortcut(event: event, allowsPlainKey: true)!
        bindings[.tool(.arrow)] = custom
        bindings[.history] = custom
        expect(bindings.conflictMessage() != nil, "全局快捷键拒绝编辑器单键")
        bindings[.history] = oldText
        expect(bindings.conflictMessage()?.contains(ShortcutAction.extractText.title) == true, "明确指出冲突的两个功能")
        bindings[.extractText] = nil
        expect(bindings.conflictMessage() == nil && bindings.matches(.tool(.arrow), event: event), "编辑器识别新的单键绑定")
        let forwardKey = String(UnicodeScalar(NSDeleteFunctionKey)!)
        let forward = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .function, timestamp: 0,
                                       windowNumber: 0, context: nil, characters: forwardKey,
                                       charactersIgnoringModifiers: forwardKey, isARepeat: false, keyCode: UInt16(kVK_ForwardDelete))!
        expect(bindings.matches(.deleteMark, event: forward), "默认删除动作仍接受向前删除键")
        bindings[.pin] = CaptureShortcut(event: forward, allowsPlainKey: true)
        expect(bindings.conflictMessage() != nil, "不可分配默认删除动作已使用的向前删除键")
        bindings[.deleteMark] = nil
        expect(!bindings.matches(.deleteMark, event: forward) && bindings.conflictMessage() == nil, "清除后释放两个删除键")

        bindings.save(to: defaults)
        let reopened = ShortcutBindings(defaults: UserDefaults(suiteName: suite)!)
        expect(reopened == bindings, "重启恢复自定义应用、编辑器与全局设置，已清除的快捷键保持为空")
        defaults.set(["capture": ["keyCode": -1], "tool.arrow": "invalid", "deleteMark": "disabled"], forKey: "shortcutBindings")
        let recovered = ShortcutBindings(defaults: defaults)
        expect(recovered[.capture] == .defaultValue && recovered[.tool(.arrow)] == ShortcutAction.tool(.arrow).defaultShortcut &&
               recovered[.deleteMark] == nil, "损坏条目回退到默认值，主动清除的条目保持为空")
    }
}
