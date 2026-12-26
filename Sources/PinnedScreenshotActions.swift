import AppKit

struct PinnedResizeHandle {
    // Directions in screen coordinates. A zero component means the edge moves on the other axis.
    let x, y: CGFloat

    init?(at point: CGPoint, in bounds: CGRect) {
        guard bounds.contains(point) else { return nil }
        let dx = min(point.x - bounds.minX, bounds.maxX - point.x)
        let dy = min(point.y - bounds.minY, bounds.maxY - point.y)
        // Make the corners easier to grab, leaving room to move even very small pins.
        let corner = dx <= min(12, bounds.width / 4) && dy <= min(12, bounds.height / 4)
        x = corner || dx <= min(6, bounds.width / 4) ? (point.x < bounds.midX ? -1 : 1) : 0
        // PinnedScreenshotView is flipped.
        y = corner || dy <= min(6, bounds.height / 4) ? (point.y < bounds.midY ? 1 : -1) : 0
        if x == 0 && y == 0 { return nil }
    }
    var cursor: NSCursor {
        if x == 0 { return .resizeUpDown }
        if y == 0 { return .resizeLeftRight }
        return AnnotationCursor.resize(corner: x == y ? 1 : 0)
    }
}

extension PinnedScreenshotController {
    private func scale(of frame: CGRect) -> CGFloat {
        // AppKit rounds window sizes to whole points. Use the longer side to avoid amplifying that error.
        max(frame.width, frame.height) / max(originalSize.width, originalSize.height)
    }
    func resize(from frame: CGRect, by delta: CGVector, handle: PinnedResizeHandle) {
        // Project the dragged edge or corner onto its axis or the original image diagonal.
        // Starting from the actual frame keeps each edge under the pointer after rounding.
        let width = handle.x * originalSize.width, height = handle.y * originalSize.height
        let dx = handle.x * frame.width + delta.dx, dy = handle.y * frame.height + delta.dy
        let scale = (dx * width + dy * height) / (width * width + height * height)
        setScale(scale, from: frame, handle: handle)
    }
    func resize(by factor: CGFloat) {
        guard let window else { return }
        setScale(scale(of: window.frame) * factor)
    }
    func setScale(_ scale: CGFloat) {
        guard let window else { return }
        setScale(scale, from: window.frame, handle: nil)
    }
    private func setScale(_ scale: CGFloat, from frame: CGRect, handle: PinnedResizeHandle?) {
        guard let window, scale.isFinite, originalSize.width > 0, originalSize.height > 0 else { return }
        let bounds = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        let x = handle?.x ?? 0, y = handle?.y ?? 0
        let width = x > 0 ? bounds.maxX - frame.minX : x < 0 ? frame.maxX - bounds.minX : bounds.width
        let height = y > 0 ? bounds.maxY - frame.minY : y < 0 ? frame.maxY - bounds.minY : bounds.height
        let maximum = min(4, width / originalSize.width, height / originalSize.height)
        guard maximum > 0 else { return }
        let value = min(maximum, max(0.1, scale))
        let size = CGSize(width: max(1, (originalSize.width * value).rounded()),
                          height: max(1, (originalSize.height * value).rounded()))
        // Keep the opposite edge/corner fixed. Menu and pinch zoom stay centered.
        let preferred = CGRect(x: frame.minX + ((frame.width - size.width) * (1 - x) / 2).rounded(),
                               y: frame.minY + ((frame.height - size.height) * (1 - y) / 2).rounded(),
                               width: size.width, height: size.height)
        let target = PinnedScreenshotManager.placement(size: size, preferredFrame: preferred, within: bounds)
        if target != window.frame { window.setFrame(target, display: true) }
    }
    func appendImageActions(to menu: NSMenu) {
        @discardableResult func add(_ title: String, _ action: Selector, tag: Int = 0, to targetMenu: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; item.tag = tag; targetMenu.addItem(item)
            return item
        }
        let copy = add("复制图片", #selector(copyScreenshot(_:)), to: menu)
        if (window?.contentView as? PinnedScreenshotView)?.selectedText.isEmpty == true, let shortcut = shortcuts[.copy] {
            copy.keyEquivalent = shortcut.keyEquivalent
            copy.keyEquivalentModifierMask = shortcut.modifiers
        }
        let save = add("保存 PNG", #selector(saveScreenshot(_:)), to: menu)
        if let shortcut = shortcuts[.save] {
            save.keyEquivalent = shortcut.keyEquivalent
            save.keyEquivalentModifierMask = shortcut.modifiers
        }
        let percentageShown = scale(of: window?.frame ?? .zero) * 100
        let scale = NSMenu(title: "缩放")
        for percentage in [25, 50, 75, 100, 150, 200] {
            let item = add("\(percentage)%", #selector(changeScale(_:)), tag: percentage, to: scale)
            item.state = abs(percentageShown - CGFloat(percentage)) < 1 ? .on : .off
        }
        let scaleItem = NSMenuItem(title: "缩放（拖动边缘或双指捏合）", action: nil, keyEquivalent: "")
        scaleItem.submenu = scale; menu.addItem(scaleItem)
        let opacity = NSMenu(title: "不透明度")
        for percentage in [25, 50, 75, 100] {
            let item = add("\(percentage)%", #selector(changeOpacity(_:)), tag: percentage, to: opacity)
            item.state = Int((window?.alphaValue ?? 1) * 100) == percentage ? .on : .off
        }
        let opacityItem = NSMenuItem(title: "不透明度", action: nil, keyEquivalent: "")
        opacityItem.submenu = opacity; menu.addItem(opacityItem)
        menu.addItem(.separator())
    }
    @objc func changeScale(_ sender: NSMenuItem) { setScale(CGFloat(sender.tag) / 100) }
    @objc func changeOpacity(_ sender: NSMenuItem) { window?.alphaValue = max(0.25, min(1, CGFloat(sender.tag) / 100)) }
    @objc func copyScreenshot(_ sender: Any?) { ImageExport.copy(image, window: window) }
    @objc func saveScreenshot(_ sender: Any?) { ImageExport.save(image, window: window) }
}
