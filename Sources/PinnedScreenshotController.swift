import AppKit
import VisionKit

final class PinnedScreenshotController: NSWindowController, NSWindowDelegate {
    let image: CGImage
    let originalSize: CGSize
    private(set) var shortcuts = ShortcutBindings()
    var onClose: (() -> Void)?
    init(image: CGImage, frame: CGRect, recognizer: PinnedTextRecognizing? = nil) {
        self.image = image
        originalSize = frame.size
        let panel = PinnedScreenshotWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "轻截 · 锚定截图"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        super.init(window: panel)
        panel.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsDidChange(_:)),
                                               name: ShortcutBindings.didChange, object: nil)
        let view = PinnedScreenshotView(image: image, recognizer: recognizer ?? PinnedTextRecognizer())
        view.onDestroy = { [weak self] in self?.close() }
        panel.contentView = view
        view.startRecognition()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func shortcutsDidChange(_ notification: Notification) { shortcuts = ShortcutBindings() }
    func copySelectedText() {
        guard let view = window?.contentView as? PinnedScreenshotView else { return }
        if view.selectedText.isEmpty { copyScreenshot(nil) } else { view.copySelectedText(nil) }
    }
    func windowWillClose(_ notification: Notification) {
        (window?.contentView as? PinnedScreenshotView)?.stopRecognition()
        onClose?()
    }
}

final class PinnedScreenshotWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .magnify, let controller = windowController as? PinnedScreenshotController {
            controller.resize(by: max(0.1, 1 + event.magnification)); return
        }
        if event.type == .leftMouseDown, let view = contentView as? PinnedScreenshotView {
            let point = view.convert(event.locationInWindow, from: nil)
            // A nonactivating panel must receive keyboard focus before Live Text handles its first click.
            if view.resizeHandle(at: point) == nil && view.textOverlay.hasText(at: point) { makeKey() }
        }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // This panel can receive keystrokes while another application owns the main menu.
        if let controller = windowController as? PinnedScreenshotController {
            if controller.shortcuts.matches(.copy, event: event) { controller.copySelectedText(); return true }
            if controller.shortcuts.matches(.save, event: event) { controller.saveScreenshot(nil); return true }
            if controller.shortcuts.matches(.closeWindow, event: event) { controller.close(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class PinnedScreenshotView: NSView, ImageAnalysisOverlayViewDelegate, NSMenuItemValidation {
    enum RecognitionState { case recognizing, ready, empty, failed, stopped }
    private let source: CGImage
    private let imageView = NSImageView()
    let textOverlay = ImageAnalysisOverlayView(frame: .zero)
    private let recognizer: PinnedTextRecognizing
    private var recognitionTask: Task<Void, Never>?
    private(set) var recognizedText = ""
    private(set) var recognitionState = RecognitionState.recognizing
    var selectedText: String { textOverlay.selectedText }
    private var drag: (start: CGPoint, frame: CGRect, handle: PinnedResizeHandle?)?
    var onDestroy: (() -> Void)?
    override var isFlipped: Bool { true }
    init(image: CGImage, recognizer: PinnedTextRecognizing) {
        source = image
        self.recognizer = recognizer
        super.init(frame: .zero)
        imageView.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageFrameStyle = .none
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        textOverlay.delegate = self
        textOverlay.trackingImageView = imageView
        textOverlay.preferredInteractionTypes = .textSelection
        textOverlay.isSupplementaryInterfaceHidden = true
        textOverlay.frame = bounds
        textOverlay.autoresizingMask = [.width, .height]
        addSubview(textOverlay)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .cursorUpdate, .mouseMoved], owner: self))
        setAccessibilityLabel("锚定截图，拖动边缘或四角等比缩放，拖动空白处移动，选中文字后复制，右键复制全部文字或销毁")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func startRecognition() {
        recognitionTask?.cancel()
        recognitionState = .recognizing
        let image = source, recognizer = recognizer
        recognitionTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let result = try await recognizer.recognize(image)
                guard !Task.isCancelled, let self else { return }
                self.recognizedText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                self.textOverlay.analysis = result.analysis
                self.recognitionState = self.recognizedText.isEmpty ? .empty : .ready
                self.window?.invalidateCursorRects(for: self)
            } catch {
                guard !Task.isCancelled else { return }
                self?.recognitionState = .failed
            }
        }
    }
    func stopRecognition() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionState = .stopped
        textOverlay.analysis = nil
    }
    func resizeHandle(at point: CGPoint) -> PinnedResizeHandle? {
        PinnedResizeHandle(at: point, in: bounds)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if resizeHandle(at: local) != nil { return self }
        // VisionKit's text probes use the displayed image's top-left coordinates.
        if textOverlay.hasInteractiveItem(at: local) {
            return textOverlay.hitTest(local) ?? textOverlay
        }
        return self
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        window?.invalidateShadow()
    }
    override func cursorUpdate(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        if let drag { (drag.handle?.cursor ?? .closedHand).set(); return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { NSCursor.arrow.set(); return }
        if let handle = resizeHandle(at: point) { handle.cursor.set() }
        else if !textOverlay.hasInteractiveItem(at: point) { NSCursor.openHand.set() }
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { super.mouseDown(with: event); return }
        guard let window else { return }
        let handle = resizeHandle(at: convert(event.locationInWindow, from: nil))
        if handle == nil { textOverlay.resetSelection() }
        drag = (window.convertPoint(toScreen: event.locationInWindow), window.frame, handle)
        (handle?.cursor ?? .closedHand).set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag else { return }
        // The window origin can change on every event, so measure from mouse-down in screen coordinates.
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let delta = CGVector(dx: point.x - drag.start.x, dy: point.y - drag.start.y)
        if let handle = drag.handle, let controller = window.windowController as? PinnedScreenshotController {
            controller.resize(from: drag.frame, by: delta, handle: handle)
        } else {
            window.setFrameOrigin(CGPoint(x: drag.frame.minX + delta.dx, y: drag.frame.minY + delta.dy))
        }
        (drag.handle?.cursor ?? .closedHand).set()
    }
    override func mouseUp(with event: NSEvent) {
        drag = nil
        mouseMoved(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(title: "锚定截图")
        menu.autoenablesItems = false
        if !selectedText.isEmpty {
            let shortcut = (window?.windowController as? PinnedScreenshotController)?.shortcuts[.copy]
            let copy = NSMenuItem(title: "复制选中文字", action: #selector(copySelectedText(_:)), keyEquivalent: shortcut?.keyEquivalent ?? "")
            copy.keyEquivalentModifierMask = shortcut?.modifiers ?? []
            copy.target = self
            menu.addItem(copy)
        }
        appendScreenshotActions(to: menu)
        return menu
    }
    private func appendScreenshotActions(to menu: NSMenu) {
        (window?.windowController as? PinnedScreenshotController)?.appendImageActions(to: menu)
        let copyAll = NSMenuItem(title: "复制全部文字", action: #selector(copyAllText(_:)), keyEquivalent: "")
        copyAll.target = self
        copyAll.isEnabled = !recognizedText.isEmpty
        menu.addItem(copyAll)
        let status: String?
        switch recognitionState {
        case .recognizing: status = "正在识别文字"
        case .empty: status = "未识别到文字"
        case .failed: status = "文字识别失败"
        default: status = nil
        }
        if let status {
            let item = NSMenuItem(title: status, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if recognitionState == .failed {
            let retry = NSMenuItem(title: "重新识别文字", action: #selector(retryRecognition), keyEquivalent: "")
            retry.target = self
            menu.addItem(retry)
        }
        menu.addItem(.separator())
        let destroy = NSMenuItem(title: "销毁锚定截图", action: #selector(destroyScreenshot), keyEquivalent: "")
        destroy.target = self
        menu.addItem(destroy)
    }
    @objc func copySelectedText(_ sender: Any?) { copyText(selectedText) }
    @objc func copyAllText(_ sender: Any?) { copyText(recognizedText) }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copyAllText(_:)): return !recognizedText.isEmpty
        case #selector(copySelectedText(_:)): return !selectedText.isEmpty
        default: return true
        }
    }
    private func copyText(_ text: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    @objc private func retryRecognition() { startRecognition() }
    func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldBeginAt point: CGPoint,
                     forAnalysisType analysisType: ImageAnalysisOverlayView.InteractionTypes) -> Bool {
        window?.makeKey()
        window?.makeFirstResponder(overlayView)
        return true
    }
    func overlayView(_ overlayView: ImageAnalysisOverlayView, updatedMenuFor menu: NSMenu,
                     for event: NSEvent, at point: CGPoint) -> NSMenu {
        menu.addItem(.separator())
        appendScreenshotActions(to: menu)
        return menu
    }
    func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
        if overlayView.hasActiveTextSelection { window?.makeKey() }
    }
    @objc private func destroyScreenshot() { onDestroy?() }
}
