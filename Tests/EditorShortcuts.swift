import AppKit
import Carbon

extension Tests {
    @MainActor static func editorShortcuts(base: CGImage) {
        let suite = "MacMarkTests.editorShortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let editor = EditorController(image: base, size: CGSize(width: 200, height: 200), shortcutDefaults: defaults)
        let window = editor.window!, canvas = editor.canvas
        defer { editor.close() }
        func key(_ code: Int, _ character: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                             windowNumber: window.windowNumber, context: nil, characters: character,
                             charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(code))!
        }
        let pen = key(kVK_ANSI_K, "k")
        let zoom = key(kVK_ANSI_J, "j", [.command, .option])
        let pin = key(kVK_ANSI_Q, "q")
        var bindings = ShortcutBindings(defaults: defaults)
        bindings[.tool(.pen)] = CaptureShortcut(event: pen, allowsPlainKey: true)
        bindings[.zoomIn] = CaptureShortcut(event: zoom)
        bindings[.pin] = CaptureShortcut(event: pin, allowsPlainKey: true)
        bindings.save(to: defaults)
        NotificationCenter.default.post(name: ShortcutBindings.didChange, object: nil)

        let penButton = window.contentView!.viewWithIdentifier(MarkTool.pen.rawValue) as? NSButton
        expect(penButton?.toolTip?.contains("（K）") == true, "已打开窗口的工具提示随快捷键设置刷新")
        expect(!canvas.performKeyEquivalent(with: key(kVK_ANSI_P, "p")), "改键后不再触发旧画笔快捷键")
        canvas.keyDown(with: pen)
        expect(canvas.tool == .pen, "在画布按自定义单键切换画笔")
        let oldScale = canvas.scale
        expect(window.performKeyEquivalent(with: zoom) && canvas.scale > oldScale, "图片窗口可执行带修饰键的自定义缩放命令")
        var pinned = false
        editor.onPin = { _, _, _ in pinned = true }
        canvas.keyDown(with: pin)
        expect(pinned, "自定义锚定快捷键执行工具栏相同操作")

        editor.choose(.text)
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(CGPoint(x: 12, y: 18), to: nil),
                                       modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 1, pressure: 1)!
        canvas.mouseDown(with: click)
        let input = window.firstResponder as! NSTextView
        expect(!window.performKeyEquivalent(with: pen), "文字输入时画布不捕获工具单键")
        input.keyDown(with: pen)
        expect(input.string == "k" && canvas.tool == .text, "与工具键相同的字母可输入标注文字")
        canvas.commitText()
        window.makeFirstResponder(canvas)

        bindings[.tool(.pen)] = nil
        bindings.save(to: defaults)
        NotificationCenter.default.post(name: ShortcutBindings.didChange, object: nil)
        expect(penButton?.toolTip == MarkTool.pen.title && !canvas.performKeyEquivalent(with: pen), "清除后工具提示和按键响应同时移除")
    }
}

private extension NSView {
    func viewWithIdentifier(_ id: String) -> NSView? {
        if identifier?.rawValue == id { return self }
        for child in subviews {
            if let match = child.viewWithIdentifier(id) { return match }
        }
        return nil
    }
}
