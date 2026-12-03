import AppKit
import Carbon

extension Tests {
    @MainActor static func globalShortcutRegistration() {
        let suite = "MacMarkTests.globalShortcuts." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = [kVK_F13, kVK_F14, kVK_F15, kVK_F16].enumerated().map { index, code in
            CaptureShortcut(keyCode: UInt32(code), modifiers: CaptureShortcut.modifierMask,
                            keyEquivalent: String(UnicodeScalar(NSF1FunctionKey + 12 + index)!))
        }
        var bindings = ShortcutBindings(defaults: defaults)
        bindings[.capture] = keys[0]
        bindings[.extractText] = keys[1]
        let globals = GlobalShortcuts { _ in }
        expect(globals.register(bindings).isEmpty, "批量注册全局快捷键")
        bindings[.capture] = keys[1]
        bindings[.extractText] = keys[0]
        expect(globals.register(bindings).isEmpty, "全局操作可以互换已有组合")

        let occupied = HotKey {}
        expect(occupied.register(keys[3]), "模拟其他程序占用一个组合")
        bindings[.capture] = nil
        bindings[.history] = keys[2]
        bindings[.togglePins] = keys[3]
        expect(globals.register(bindings) == [.togglePins], "指出无法注册的具体功能")
        let probe = HotKey {}
        expect(!probe.register(keys[1]) && probe.register(keys[2]), "保存失败后保留旧组合并释放临时注册")
        probe.unregister()
        occupied.unregister()
        expect(globals.register(bindings).isEmpty && probe.register(keys[1]), "清除绑定会释放全局组合")
        expect(!probe.register(keys[2]) && !probe.register(keys[3]), "最近截图和贴图显隐使用全局注册")
        globals.unregisterAll()
        expect(probe.register(keys[2]) && probe.register(keys[3]), "录制期间可释放全部全局组合")
    }
}

extension Tests {
    @MainActor static func shortcutMenus() {
        let suite = "MacMarkTests.shortcutMenus." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let originalMenu = NSApp.mainMenu
        defer {
            NSApp.mainMenu = originalMenu
            defaults.removePersistentDomain(forName: suite)
        }
        var bindings = ShortcutBindings(defaults: defaults)
        bindings[.capture] = nil
        bindings[.extractText] = nil
        bindings.save(to: defaults)
        let delegate = AppDelegate(shortcutDefaults: defaults)
        delegate.createMainMenu()
        let status = delegate.makeStatusMenu()
        let appMenu = NSApp.mainMenu!.items[0].submenu!
        let fileMenu = NSApp.mainMenu!.item(withTitle: "文件")!.submenu!
        let settings = status.item(withTitle: "设置")!
        expect(settings.keyEquivalent == "," && appMenu.item(withTitle: "设置")?.keyEquivalent == ",",
               "菜单栏和应用菜单都有统一的设置入口和默认快捷键")
        let titles = (status.items + appMenu.items + fileMenu.items).filter { $0.target === delegate }.map(\.title)
        expect(titles.allSatisfy { !$0.contains("…") && !$0.contains("...") }, "菜单名称完整显示，不含省略号")
        expect(NSApp.sendAction(settings.action!, to: settings.target, from: settings), "点击菜单打开快捷键设置")
        let window = NSApp.windows.first { $0.isVisible && $0.windowController is ShortcutSettingsController }!
        let controller = window.windowController as! ShortcutSettingsController
        // Swap existing application commands; both menu representations should follow the new assignments.
        bindings[.openImage] = ShortcutAction.save.defaultShortcut
        bindings[.save] = ShortcutAction.openImage.defaultShortcut
        expect(controller.onApply?(bindings) == nil && fileMenu.item(withTitle: "打开图片")?.keyEquivalent == "s"
               && status.item(withTitle: "打开图片")?.keyEquivalent == "s" && fileMenu.item(withTitle: "保存 PNG")?.keyEquivalent == "o",
               "保存后应用和菜单栏的快捷键一起更新，可以互换组合")
        let unmanaged = fileMenu.addItem(withTitle: "其他菜单命令", action: nil, keyEquivalent: "y")
        bindings[.openImage] = CaptureShortcut(keyCode: UInt32(kVK_ANSI_Y), modifiers: .command, keyEquivalent: "y")
        expect(controller.onApply?(bindings)?.contains(unmanaged.title) == true && status.item(withTitle: "打开图片")?.keyEquivalent == "s",
               "检测系统追加菜单的冲突，保留原菜单快捷键")
        expect(ShortcutBindings(defaults: defaults)[.openImage] == ShortcutAction.save.defaultShortcut, "菜单保存写入持久化配置")
        controller.close()
    }
}
