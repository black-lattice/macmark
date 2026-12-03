import AppKit
import Carbon

extension Tests {
    @MainActor static func shortcuts() throws {
        let suite = "MacMarkTests.shortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        expect(CaptureShortcut.load(from: defaults) == .defaultValue, "未设置时使用默认截图快捷键")
        func event(code: Int, flags: NSEvent.ModifierFlags, key: String, window: NSWindow? = nil) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: window?.windowNumber ?? 0, context: nil, characters: key,
                             charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code))!
        }
        let custom = CaptureShortcut(event: event(code: kVK_ANSI_S, flags: [.control, .option, .capsLock], key: "s"))!
        expect(custom.modifiers == [.control, .option] && custom.carbonModifiers == UInt32(controlKey | optionKey), "自定义快捷键过滤锁定状态并转换 Carbon 修饰键")
        expect(custom.display == "⌃⌥S", "自定义组合键显示")
        expect(CaptureShortcut(event: event(code: kVK_ANSI_S, flags: [.shift], key: "S")) == nil, "拒绝无主要修饰键的普通按键")
        expect(CaptureShortcut(event: event(code: kVK_Escape, flags: [.command], key: "\u{1b}")) == nil, "Escape 保留为取消键")
        let function = CaptureShortcut(event: event(code: kVK_F18, flags: [.function], key: String(UnicodeScalar(NSF1FunctionKey + 17)!)))!
        expect(function.display == "F18" && function.modifiers.isEmpty, "支持独立功能键")
        custom.save(to: defaults)
        expect(CaptureShortcut.load(from: UserDefaults(suiteName: suite)!) == custom, "快捷键设置可从持久化存储重新读取")
        defaults.set(["keyCode": -1, "modifiers": 0, "keyEquivalent": "s"], forKey: CaptureShortcut.storageKey)
        expect(CaptureShortcut.load(from: defaults) == .defaultValue, "损坏的快捷键设置回退默认值")
        let menu = NSMenu()
        let root = NSMenuItem(); root.submenu = NSMenu()
        root.submenu!.addItem(NSMenuItem(title: "复制", action: nil, keyEquivalent: "c"))
        menu.addItem(root)
        let copy = CaptureShortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: [.command], keyEquivalent: "c")
        expect(copy.conflictingMenuTitle(in: menu) == "复制" && custom.conflictingMenuTitle(in: menu) == nil, "识别与应用菜单冲突的组合键")

        let keys = [kVK_F18, kVK_F19, kVK_F20].enumerated().map { index, code in
            CaptureShortcut(keyCode: UInt32(code), modifiers: CaptureShortcut.modifierMask,
                            keyEquivalent: String(UnicodeScalar(NSF1FunctionKey + 17 + index)!))
        }
        let active = HotKey {}
        let occupied = HotKey {}
        let released = HotKey {}
        defer { active.unregister(); occupied.unregister(); released.unregister() }
        expect(active.register(keys[0]) && occupied.register(keys[1]), "注册不同的真实全局快捷键")
        expect(!active.register(keys[1]) && active.registeredShortcut == keys[0], "注册冲突时保留原快捷键")
        expect(active.register(keys[2]) && released.register(keys[0]), "切换快捷键后释放旧组合")
        expect(active.register(keys[2]), "重复应用当前快捷键不会发生冲突")
        active.unregister()
        expect(active.register(keys[2]), "录入结束后可恢复暂停的快捷键")

        func descendants(_ parent: NSView) -> [NSView] { parent.subviews.flatMap { [$0] + descendants($0) } }
        func button(_ title: String, in settings: ShortcutSettingsController) -> NSButton {
            descendants(settings.window!.contentView!).compactMap { $0 as? NSButton }.first {
                $0.accessibilityLabel() == title || $0.title == title
            }!
        }
        let settings = ShortcutSettingsController(bindings: ShortcutBindings(defaults: defaults))
        var applied: ShortcutBindings?
        var closed = false
        var recordingChanges: [Bool] = []
        settings.onApply = { value in applied = value; return "测试占用" }
        settings.onClose = { closed = true }
        settings.onRecordingChange = { recordingChanges.append($0) }
        let capture = button("区域截图快捷键", in: settings)
        let extract = button("提取文字快捷键", in: settings)
        let save = button("保存", in: settings)
        func record(_ button: NSButton, code: Int, flags: NSEvent.ModifierFlags, key: String) {
            button.performClick(nil)
            let keyDown = event(code: code, flags: flags, key: key, window: settings.window)
            expect(settings.window!.performKeyEquivalent(with: keyDown), "快捷键录入拦截按键")
        }

        capture.performClick(nil)
        expect(settings.window?.firstResponder === capture && recordingChanges == [true], "开始录入时暂停全局快捷键")
        let saveKey = event(code: kVK_ANSI_S, flags: [.command], key: "s", window: settings.window)
        expect(settings.window!.performKeyEquivalent(with: saveKey) && capture.title == "⌘S" && applied == nil,
               "录入组合键时拦截菜单快捷键")
        expect(recordingChanges == [true, false], "录入完成后立即恢复全局快捷键")
        save.performClick(nil)
        expect(applied == nil && settings.window!.isVisible, "窗口内有重复的组合键时阻止保存")
        record(capture, code: kVK_ANSI_S, flags: [], key: "s")
        expect(recordingChanges.last == true, "无效录入保持等待状态")
        _ = settings.window!.performKeyEquivalent(with: event(code: kVK_Escape, flags: [], key: "\u{1b}", window: settings.window))
        expect(recordingChanges.last == false && capture.title == "⌘S", "Esc 取消录入并保留此前候选值")
        record(capture, code: kVK_ANSI_S, flags: [.control, .option], key: "s")
        save.performClick(nil)
        expect(applied?[.capture] == custom && !closed && settings.window!.isVisible, "全局快捷键被占用时保留设置窗口")
        button("恢复区域截图默认快捷键", in: settings).performClick(nil)
        expect(capture.title == CaptureShortcut.defaultValue.display && applied?[.capture] == custom, "恢复默认修改草稿")

        record(capture, code: kVK_ANSI_O, flags: [.command, .shift], key: "o")
        record(extract, code: kVK_ANSI_X, flags: [.command, .shift], key: "x")
        button("清除提取文字快捷键", in: settings).performClick(nil)
        expect(extract.title == "未设置", "可清除已设置的组合键")
        button("恢复提取文字默认快捷键", in: settings).performClick(nil)
        expect(extract.title == CaptureShortcut.textDefaultValue.display, "各功能恢复各自的默认快捷键")
        record(extract, code: kVK_ANSI_X, flags: [.command, .shift], key: "x")

        let view = settings.window!.contentView!
        view.layoutSubtreeIfNeeded()
        let scroll = descendants(view).compactMap { $0 as? NSScrollView }.first!
        let list = scroll.documentView!
        expect(list.frame.height > scroll.contentSize.height, "所有功能可在设置列表滚动查看")
        for action in ShortcutAction.allCases {
            let item = button("\(action.title)快捷键", in: settings)
            let frame = item.convert(item.bounds, to: list)
            expect(item.bounds.width >= 85 && item.bounds.height >= 15 && list.bounds.contains(frame),
                   "\(action.title)快捷键在列表内完整显示")
        }
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/shortcut-settings-preview.png"))
        }
        settings.onApply = { value in value.save(to: defaults); return nil }
        save.performClick(nil)
        let restored = ShortcutBindings(defaults: defaults)
        expect(closed && restored[.capture] == .textDefaultValue && restored[.extractText] == .defaultValue,
               "交换两项快捷键后一起保存，重新读取仍生效")

        let cancelled = ShortcutSettingsController(bindings: restored)
        var cancelledApplied = false
        var stillRecording = false
        cancelled.onApply = { _ in cancelledApplied = true; return nil }
        cancelled.onRecordingChange = { stillRecording = $0 }
        let cancelCapture = button("区域截图快捷键", in: cancelled)
        cancelCapture.performClick(nil)
        cancelled.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: cancelled.window))
        expect(!stillRecording && cancelCapture.title == CaptureShortcut.textDefaultValue.display, "离开设置窗口结束录入并恢复全局快捷键")
        button("清除区域截图快捷键", in: cancelled).performClick(nil)
        cancelCapture.performClick(nil)
        button("取消", in: cancelled).performClick(nil)
        expect(!stillRecording && !cancelledApplied && ShortcutBindings(defaults: defaults)[.capture] == .textDefaultValue,
               "关闭时恢复全局快捷键并丢弃草稿")
    }
}
