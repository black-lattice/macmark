import AppKit
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var updater: SPUStandardUpdaterController?
    private var statusItem: NSStatusItem!
    private let shortcutDefaults: UserDefaults
    private var bindings: ShortcutBindings
    private var unavailableGlobalShortcuts: Set<ShortcutAction> = []
    private var menuItems: [ShortcutAction: [NSMenuItem]] = [:]
    private lazy var globalShortcuts = GlobalShortcuts { [weak self] action in
        switch action {
        case .capture: self?.takeScreenshot()
        case .extractText: self?.takeTextScreenshot()
        case .history: self?.showHistory()
        case .togglePins: self?.togglePinnedVisibility()
        default: break
        }
    }
    private var isTextCapture = false
    private let textCapture = TextCaptureController()
    private let screenshotHistory = ScreenshotHistory()
    private var historyWindow: HistoryWindowController?
    private var shortcutSettings: ShortcutSettingsController?
    private let capture = CaptureCoordinator()
    private var editors: [EditorController] = []
    private let pinnedScreenshots = PinnedScreenshotManager()
    init(shortcutDefaults: UserDefaults = .standard) {
        self.shortcutDefaults = shortcutDefaults
        bindings = ShortcutBindings(defaults: shortcutDefaults)
        super.init()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            existing.activate(options: []); NSApp.terminate(nil); return
        }
        if Bundle.main.bundleURL.pathExtension == "app" {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        }
        createMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "轻截 MacMark")
        statusItem.menu = makeStatusMenu()
        updateShortcutDisplay()
        capture.onCapture = { [weak self] image, size, context in
            guard let self else { return }
            if self.isTextCapture {
                context.window.orderOut(nil); context.window.close(); self.capture.cancel()
                self.textCapture.recognize(image)
            } else { self.showEditor(image, size: size, captureContext: context) }
        }
        capture.onError = { [weak self] message in self?.alert(message) }
        capture.prepare()
        restoreGlobalShortcuts()
        if !UserDefaults.standard.bool(forKey: "didShowWelcome") {
            UserDefaults.standard.set(true, forKey: "didShowWelcome")
            showHelp()
        }
    }
    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        add(.capture, action: #selector(takeScreenshot), to: menu)
        add(.extractText, action: #selector(takeTextScreenshot), to: menu)
        add(.history, action: #selector(showHistory), to: menu)
        add(.togglePins, action: #selector(togglePinnedVisibility), to: menu)
        add(.openImage, action: #selector(openImage), to: menu)
        menu.addItem(.separator())
        addPreferences(to: menu)
        return menu
    }
    func createMainMenu() {
        let root = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "轻截")
        appMenu.delegate = self
        addPreferences(to: appMenu)
        appItem.submenu = appMenu; root.addItem(appItem)
        let fileItem = NSMenuItem(title: "文件", action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: "文件")
        add(.openImage, action: #selector(openImage), to: fileMenu)
        add(.save, action: #selector(saveCurrent), to: fileMenu)
        add(.closeWindow, action: #selector(closeCurrent), to: fileMenu)
        fileItem.submenu = fileMenu; root.addItem(fileItem)
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")
        add(.undo, action: #selector(undoCurrent), to: editMenu)
        add(.redo, action: #selector(redoCurrent), to: editMenu)
        editMenu.addItem(.separator())
        add(.cut, action: #selector(NSText.cut(_:)), to: editMenu).target = nil
        add(.copy, action: #selector(copyCurrent), to: editMenu)
        add(.paste, action: #selector(NSText.paste(_:)), to: editMenu).target = nil
        add(.selectAll, action: #selector(NSText.selectAll(_:)), to: editMenu).target = nil
        editItem.submenu = editMenu; root.addItem(editItem)
        NSApp.mainMenu = root
    }
    private func addPreferences(to menu: NSMenu) {
        add(.settings, action: #selector(showShortcutSettings), to: menu)
        add(.toggleLogin, action: #selector(toggleLogin), to: menu)
        add(.permissions, action: #selector(openPermissions), to: menu)
        add(.help, action: #selector(showHelp), to: menu)
        if let updater {
            add(.checkUpdates, action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), to: menu).target = updater
        }
        menu.addItem(.separator())
        add(.quit, action: #selector(quit), to: menu)
    }
    @discardableResult private func add(_ command: ShortcutAction, action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: command.title, action: action, keyEquivalent: "")
        item.target = self
        setShortcut(bindings[command], on: item)
        menuItems[command, default: []].append(item)
        return item
    }
    private var current: EditorController? { editors.first { $0.window === NSApp.keyWindow } }
    @objc private func takeScreenshot() { startCapture(textOnly: false) }
    @objc private func takeTextScreenshot() { startCapture(textOnly: true) }
    private func startCapture(textOnly: Bool) {
        guard !capture.busy else { return }
        textCapture.cancel(); isTextCapture = textOnly
        capture.start()
    }
    private func updateShortcutDisplay() {
        statusItem?.button?.toolTip = bindings[.capture].map { "轻截 · \($0.display) 截图" } ?? "轻截 MacMark"
        for (action, items) in menuItems {
            for item in items { setShortcut(bindings[action], on: item) }
        }
    }
    private func setShortcut(_ shortcut: CaptureShortcut?, on item: NSMenuItem) {
        item.keyEquivalent = shortcut?.keyEquivalent ?? ""
        item.keyEquivalentModifierMask = shortcut?.modifiers ?? []
    }
    private func restoreGlobalShortcuts() {
        let unavailable = globalShortcuts.register(bindings, allowPartial: true)
        let newlyUnavailable = unavailable.filter { !unavailableGlobalShortcuts.contains($0) }
        unavailableGlobalShortcuts = Set(unavailable)
        if !newlyUnavailable.isEmpty {
            let names = newlyUnavailable.map(\.title).joined(separator: "、")
            alert("「\(names)」的全局快捷键被占用或无法注册。请在菜单栏的「设置」中更换组合。")
        }
    }
    @objc private func showShortcutSettings() {
        if let shortcutSettings {
            shortcutSettings.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let settings = ShortcutSettingsController(bindings: bindings)
        shortcutSettings = settings
        settings.onRecordingChange = { [weak self] recording in
            guard let self else { return }
            if recording { self.globalShortcuts.unregisterAll() }
            else { self.restoreGlobalShortcuts() }
        }
        settings.onApply = { [weak self] draft in
            guard let self else { return "请重新打开设置。" }
            if let error = draft.conflictMessage() { return error }
            let managedItems = Set(self.menuItems.values.joined())
            for action in ShortcutAction.allCases where draft[action] != self.bindings[action] {
                if let title = draft[action]?.conflictingMenuTitle(in: NSApp.mainMenu, excluding: managedItems) {
                    return "该快捷键已用于「\(title)」，请更换组合。"
                }
            }
            if let failed = self.globalShortcuts.register(draft).first {
                return "「\(failed.title)」的全局快捷键被占用或无法注册，请更换组合。"
            }
            self.unavailableGlobalShortcuts.removeAll()
            draft.save(to: self.shortcutDefaults)
            self.bindings = draft
            self.updateShortcutDisplay()
            NotificationCenter.default.post(name: ShortcutBindings.didChange, object: nil)
            return nil
        }
        settings.onClose = { [weak self] in self?.shortcutSettings = nil }
    }
    @objc private func saveCurrent() {
        if let pinned = NSApp.keyWindow?.windowController as? PinnedScreenshotController { pinned.saveScreenshot(nil) }
        else if let history = NSApp.keyWindow?.windowController as? HistoryWindowController { history.saveSelected() }
        else { current?.saveImage() }
    }
    @objc private func closeCurrent() { NSApp.keyWindow?.windowController?.close() }
    @objc private func copyCurrent() {
        if let pinned = NSApp.keyWindow?.windowController as? PinnedScreenshotController { pinned.copySelectedText() }
        else if NSApp.keyWindow?.firstResponder is NSTextView { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
        else if let history = NSApp.keyWindow?.windowController as? HistoryWindowController { history.copySelected() }
        else { current?.copyImage() }
    }
    @objc private func undoCurrent() {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView { text.undoManager?.undo() }
        else { current?.undoMark() }
    }
    @objc private func redoCurrent() {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView { text.undoManager?.redo() }
        else { current?.redoMark() }
    }
    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { self?.alert("无法读取这张图片"); return }
            self?.showEditor(image, size: CGSize(width: image.width, height: image.height))
        }
    }
    private func showEditor(_ image: CGImage, size: CGSize, captureContext: CaptureEditingContext? = nil) {
        let editor = EditorController(image: image, size: size, captureContext: captureContext)
        editors.append(editor)
        editor.onPin = { [weak self] image, size, frame in
            self?.pinnedScreenshots.pin(image: image, size: size, preferredFrame: frame)
        }
        editor.onExport = { [weak self] image, png in
            do { try self?.screenshotHistory.add(image, png: png) }
            catch {
                DispatchQueue.main.async { [weak self] in self?.alert("截图已完成，但记录历史失败：\(error.localizedDescription)") }
            }
        }
        editor.onClose = { [weak self, weak editor] in
            self?.editors.removeAll { $0 === editor }
            if captureContext != nil { self?.capture.cancel() }
        }
    }
    @objc private func showHistory() {
        if historyWindow == nil {
            let controller = HistoryWindowController(history: screenshotHistory)
            controller.onOpen = { [weak self] image in
                self?.showEditor(image, size: CGSize(width: image.width, height: image.height))
            }
            historyWindow = controller
        }
        historyWindow?.present()
    }
    @objc private func togglePinnedVisibility() { pinnedScreenshots.toggleVisibility() }
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menuItems[.togglePins] ?? [] {
            item.title = pinnedScreenshots.isHidden ? "恢复全部贴图" : "隐藏全部贴图"
        }
        for item in menuItems[.toggleLogin] ?? [] {
            item.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(togglePinnedVisibility) { return !pinnedScreenshots.screenshots.isEmpty }
        return true
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
            if SMAppService.mainApp.status == .requiresApproval { alert("请在系统设置 → 通用 → 登录项中允许轻截。") }
        } catch { alert("修改登录启动失败：\(error.localizedDescription)") }
    }
    @objc private func openPermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc private func showHelp() {
        func command(_ action: ShortcutAction) -> String {
            "「\(action.title)」" + (bindings[action].map { "（\($0.display)）" } ?? "")
        }
        alert("""
        选择\(command(.capture))，悬停点击窗口或拖动框选区域。松开后可在选区旁的工具栏添加标注。按住 Shift 可画横线、竖线或正方形，按 Esc 或右键取消。

        \(command(.copy))或\(command(.save))可完成截图。\(command(.extractText))会将选区内的文字复制到剪贴板。

        选择「锚定截图」可将图片置顶。拖动空白处移动，拖动边缘或四角等比缩放。右键可选择缩放比例、调整不透明度、复制和保存。

        「最近截图」默认在本机保留最近 20 张已复制、保存或锚定的图片，可关闭记录或清空。首次截图需要屏幕录制权限。

        打开菜单栏的「设置」，可查看和修改各项快捷键。
        """)
    }
    private func alert(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(); alert.messageText = "轻截 MacMark"; alert.informativeText = message
        alert.addButton(withTitle: "知道了"); alert.runModal()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

extension AppDelegate: SPUStandardUserDriverDelegate {
    private func setUpdateTitle(_ title: String) {
        for item in menuItems[.checkUpdates] ?? [] { item.title = title }
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !state.userInitiated {
            let title = "更新到 " + update.displayVersionString
            DispatchQueue.main.async { self.setUpdateTitle(title) }
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        DispatchQueue.main.async { self.setUpdateTitle(ShortcutAction.checkUpdates.title) }
    }
}
