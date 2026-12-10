import AppKit

@MainActor
final class CaptureCoordinator {
    private(set) var overlays: [NSWindow] = []
    private(set) var busy = false
    private var previousApp: NSRunningApplication?
    private let source: CaptureImageSource
    private let hasAccess: () -> Bool
    private let displays: @MainActor () -> [CaptureDisplay]
    private let windowFrames: @MainActor () -> [CGRect]
    private var session: UUID?
    private var captureTask: Task<Void, Never>?
    var onCapture: ((CGImage, CGSize, CaptureEditingContext) -> Void)?
    var onError: ((String) -> Void)?
    init(source: CaptureImageSource? = nil,
         hasAccess: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() },
         displays: (@MainActor () -> [CaptureDisplay])? = nil,
         windowFrames: (@MainActor () -> [CGRect])? = nil) {
        self.source = source ?? ScreenSnapshotSource(); self.hasAccess = hasAccess
        self.displays = displays ?? CaptureDisplay.current
        self.windowFrames = windowFrames ?? WindowSelection.current
    }
    func prepare() { if hasAccess() { source.prepare() } }
    /// 先冻结所有显示器的画面，再让选区窗口接管输入，避免外部菜单提前关闭。
    func start() {
        guard !busy else { return }
        guard hasAccess() else {
            CGRequestScreenCaptureAccess()
            onError?("请在系统设置 → 隐私与安全性 → 屏幕与系统音频录制中允许轻截，然后退出并重新打开应用。")
            return
        }
        let targets = displays()
        guard !targets.isEmpty else { onError?("没有可截图的显示器"); return }
        busy = true
        previousApp = NSWorkspace.shared.frontmostApplication
        let id = UUID(); session = id
        let candidates = windowFrames()
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshots = try await source.capture(targets)
                guard self.session == id, !Task.isCancelled else { return }
                let captured = targets.compactMap { display in snapshots[display.id].map { (display: display, image: $0) } }
                guard captured.count == targets.count else {
                    self.finish()
                    self.onError?("截图失败：未能获取所有显示器的画面，请重试。")
                    return
                }
                self.captureTask = nil
                self.present(captured, candidates: candidates, session: id)
            } catch {
                guard self.session == id, !Task.isCancelled else { return }
                self.finish()
                self.onError?("截图失败：\(error.localizedDescription)")
            }
        }
    }
    private func present(_ captured: [(display: CaptureDisplay, image: CGImage)], candidates: [CGRect], session id: UUID) {
        let pointer = NSEvent.mouseLocation
        let keyDisplay = captured.first { $0.display.frame.contains(pointer) } ?? captured.first
        for (target, image) in captured {
            let window = SelectionWindow(contentRect: target.frame, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
            window.animationBehavior = .none
            window.level = .screenSaver
            window.isOpaque = true; window.backgroundColor = .black
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.acceptsMouseMovedEvents = true
            let view = SelectionView(image: image, size: target.frame.size,
                                     windowFrames: WindowSelection.localFrames(candidates, display: target.frame))
            view.onCancel = { [weak self] in self?.cancel() }
            view.onSelect = { [weak self, weak window] rect in
                guard let self, self.session == id, let window, let onCapture = self.onCapture else { return }
                let pixels = Geometry.cropRect(selection: rect, screenSize: target.frame.size,
                                               imageSize: CGSize(width: image.width, height: image.height))
                guard pixels.width >= 2, pixels.height >= 2, let cropped = image.cropping(to: pixels) else { return }
                self.session = nil
                self.overlays.removeAll { $0 === window }
                for overlay in self.overlays { overlay.orderOut(nil); overlay.close() }
                self.overlays.removeAll()
                onCapture(cropped, rect.size, CaptureEditingContext(window: window, snapshot: image, selection: rect))
            }
            window.contentView = view
            overlays.append(window)
            window.orderFrontRegardless()
            view.updateHoverFromMouseLocation()
            if target.id == keyDisplay?.display.id { window.makeKey(); window.makeFirstResponder(view) }
        }
    }
    func cancel() {
        let app = previousApp
        finish()
        app?.activate(options: [])
    }
    private func finish() {
        session = nil
        captureTask?.cancel(); captureTask = nil
        for window in overlays { window.orderOut(nil); window.close() }
        overlays.removeAll()
        previousApp = nil
        busy = false
    }
}

final class SelectionWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
