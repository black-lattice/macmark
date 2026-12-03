import AppKit
import Carbon

final class ShortcutSettingsController: NSWindowController, NSWindowDelegate {
    var onApply: ((ShortcutBindings) -> String?)?
    var onClose: (() -> Void)?
    var onRecordingChange: ((Bool) -> Void)?

    private var draft: ShortcutBindings
    private var recording: ShortcutAction?
    private var eventMonitor: Any?
    private let actions = ShortcutAction.allCases
    private let message = NSTextField(wrappingLabelWithString: "")
    private let hint = "点击快捷键即可录入，修改后点击「保存」。"
    private struct Controls {
        let record: NSButton
        let clear: NSButton
        let reset: NSButton
    }
    private var controls: [ShortcutAction: Controls] = [:]

    init(bindings: ShortcutBindings) {
        draft = bindings
        let window = ShortcutSettingsWindow(contentRect: CGRect(x: 0, y: 0, width: 530, height: 520),
                                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "MacMark 设置"
        window.contentView = ShortcutSettingsBackgroundView()
        window.contentMinSize = CGSize(width: 500, height: 310)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildUI()
        // Capture the combination before an application menu can handle it.
        window.handleRecording = { [weak self] event in self?.handle(event) ?? false }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.window, self.handle(event) else { return event }
            return nil
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let heading = NSTextField(labelWithString: "键盘快捷键")
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelSettings))
        cancel.keyEquivalent = "\u{1b}"
        let save = NSButton(title: "保存", target: self, action: #selector(saveSettings))
        save.keyEquivalent = "\r"
        let footer = NSStackView(views: [NSView(), cancel, save])
        footer.spacing = 8
        message.font = .systemFont(ofSize: 12)
        showMessage(hint)
        for view in [heading, scroll, message, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20)
            ])
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
            message.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            message.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
            footer.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 8),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
        content.layoutSubtreeIfNeeded()

        let width = scroll.contentSize.width
        let list = ShortcutListView(frame: CGRect(x: 0, y: 0, width: width, height: 0))
        var y: CGFloat = 6
        var lastGroup: String?
        for (index, action) in actions.enumerated() {
            if action.group != lastGroup {
                let group = NSTextField(labelWithString: action.group)
                group.font = .systemFont(ofSize: 13, weight: .semibold)
                group.textColor = .secondaryLabelColor
                group.frame = CGRect(x: 14, y: y + 8, width: width - 28, height: 18)
                group.autoresizingMask = [.width]
                list.addSubview(group)
                y += 32
                lastGroup = action.group
            }
            let row = makeRow(action, index: index)
            row.frame = CGRect(x: 14, y: y, width: width - 28, height: 32)
            row.autoresizingMask = [.width]
            list.addSubview(row)
            y += 32
        }
        list.setFrameSize(CGSize(width: width, height: y + 8))
        list.autoresizingMask = [.width]
        scroll.documentView = list
    }

    private func makeRow(_ action: ShortcutAction, index: Int) -> NSStackView {
        let label = NSTextField(labelWithString: action.title)
        label.widthAnchor.constraint(equalToConstant: 138).isActive = true
        let record = NSButton(title: "", target: self, action: #selector(recordPressed(_:)))
        record.setAccessibilityLabel("\(action.title)快捷键")
        record.widthAnchor.constraint(equalToConstant: 112).isActive = true
        let clear = NSButton(title: "清除", target: self, action: #selector(clearPressed(_:)))
        clear.setAccessibilityLabel("清除\(action.title)快捷键")
        let reset = NSButton(title: "恢复默认", target: self, action: #selector(resetPressed(_:)))
        reset.setAccessibilityLabel("恢复\(action.title)默认快捷键")
        for button in [record, clear, reset] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.tag = index
            button.bezelStyle = .rounded
        }
        controls[action] = Controls(record: record, clear: clear, reset: reset)
        refresh(action)
        let row = NSStackView(views: [label, record, clear, reset])
        row.distribution = .fill
        row.spacing = 8
        return row
    }

    private func refresh(_ action: ShortcutAction) {
        guard let buttons = controls[action] else { return }
        let value = draft[action]
        buttons.record.title = value?.display ?? "未设置"
        buttons.record.setAccessibilityValue(buttons.record.title)
        buttons.clear.isEnabled = value != nil
        buttons.reset.isEnabled = value != action.defaultShortcut
    }

    private func showMessage(_ text: String, error: Bool = false) {
        message.stringValue = text
        message.textColor = error ? .systemRed : .secondaryLabelColor
    }

    @objc private func recordPressed(_ sender: NSButton) {
        let action = actions[sender.tag]
        if recording == action { finishRecording(); return }
        if let previous = recording { refresh(previous) }
        let wasIdle = recording == nil
        recording = action
        if wasIdle { onRecordingChange?(true) }
        sender.title = "请按键"
        window?.makeFirstResponder(sender)
        showMessage("正在录入「\(action.title)」的快捷键，按 Esc 可取消。")
    }

    private func finishRecording() {
        guard let action = recording else { return }
        recording = nil
        refresh(action)
        showMessage(hint)
        onRecordingChange?(false)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let action = recording else { return false }
        if event.type == .flagsChanged {
            let symbols = CaptureShortcut.modifierSymbols(event.modifierFlags)
            controls[action]?.record.title = symbols.isEmpty ? "请按键" : symbols
            return false
        }
        if event.keyCode == kVK_Escape {
            finishRecording()
        } else if let value = CaptureShortcut(event: event, allowsPlainKey: action.allowsPlainKey) {
            draft[action] = value
            finishRecording()
            showConflictIfNeeded()
        } else {
            let guidance = action.allowsPlainKey ? "可使用单个字母、数字或组合键。" : "请使用含 ⌘、⌥ 或 ⌃ 的组合键，或 F1–F20。"
            showMessage(guidance, error: true)
        }
        return true
    }

    @objc private func clearPressed(_ sender: NSButton) { set(nil, for: actions[sender.tag]) }

    @objc private func resetPressed(_ sender: NSButton) {
        let action = actions[sender.tag]
        set(action.defaultShortcut, for: action)
    }

    private func set(_ value: CaptureShortcut?, for action: ShortcutAction) {
        finishRecording()
        draft[action] = value
        refresh(action)
        showConflictIfNeeded()
    }

    private func showConflictIfNeeded() {
        if let error = draft.conflictMessage() { showMessage(error, error: true) }
        else { showMessage(hint) }
    }

    @objc private func cancelSettings() { close() }

    @objc private func saveSettings() {
        guard recording == nil else {
            showMessage("请先按下快捷键，或按 Esc 取消录入。", error: true)
            return
        }
        guard let onApply else { return }
        if let error = draft.conflictMessage() ?? onApply(draft) {
            showMessage(error, error: true)
        } else {
            close()
        }
    }

    func windowDidResignKey(_ notification: Notification) { finishRecording() }

    func windowWillClose(_ notification: Notification) {
        finishRecording()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        onClose?()
    }
}

private final class ShortcutSettingsWindow: NSWindow {
    var handleRecording: ((NSEvent) -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleRecording?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

private final class ShortcutListView: NSView {
    override var isFlipped: Bool { true }
}

private final class ShortcutSettingsBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}
