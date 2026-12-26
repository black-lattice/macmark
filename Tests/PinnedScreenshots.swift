import AppKit

extension Tests {
    @MainActor static func dragPin(_ panel: NSWindow, from start: CGPoint, by delta: CGVector) {
        let origin = panel.convertPoint(toScreen: start)
        func send(_ type: NSEvent.EventType, fraction: CGFloat) {
            let point = CGPoint(x: origin.x + delta.dx * fraction, y: origin.y + delta.dy * fraction)
            let event = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            panel.sendEvent(event)
        }
        send(.leftMouseDown, fraction: 0)
        send(.leftMouseDragged, fraction: 0.5)
        send(.leftMouseDragged, fraction: 1)
        send(.leftMouseUp, fraction: 1)
    }

    @MainActor static func pinnedResizing(base: CGImage) {
        let screen = NSScreen.main!.visibleFrame
        let frame = CGRect(x: screen.midX.rounded() - 100, y: screen.midY.rounded() - 50, width: 200, height: 100)
        let image = base.cropping(to: CGRect(origin: .zero, size: frame.size))!
        let controller = PinnedScreenshotController(image: image, frame: frame)
        defer { controller.close() }
        let panel = controller.window!
        panel.orderFrontRegardless()
        let view = panel.contentView as! PinnedScreenshotView
        func cursor(_ x: CGFloat, _ y: CGFloat) -> NSCursor {
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: x, y: y), modifierFlags: [],
                                           timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 0, pressure: 0)!
            view.cursorUpdate(with: event)
            return NSCursor.current
        }
        expect(cursor(3, 50) === NSCursor.resizeLeftRight && cursor(100, 97) === NSCursor.resizeUpDown
               && cursor(197, 3) === AnnotationCursor.resize(corner: 2) && cursor(3, 3) === AnnotationCursor.resize(corner: 3)
               && cursor(100, 50) === NSCursor.openHand, "贴图边缘和四角显示对应的缩放光标，中间保留移动光标")
        func drag(_ x: CGFloat, _ y: CGFloat, by dx: CGFloat, _ dy: CGFloat, in start: CGRect? = nil) -> CGRect {
            let start = start ?? frame
            panel.setFrame(start, display: true)
            dragPin(panel, from: CGPoint(x: x, y: y), by: CGVector(dx: dx, dy: dy))
            return panel.frame.offsetBy(dx: -start.minX, dy: -start.minY)
        }
        expect(drag(197, 3, by: 60, -30) == CGRect(x: 0, y: -30, width: 260, height: 130),
               "拖动贴图右下角等比放大，左上角保持不动")
        expect(view.textOverlay.frame == view.bounds && view.textOverlay.trackingImageView?.frame == view.bounds,
               "缩放后贴图和文字选择层同步铺满窗口")
        expect(drag(3, 97, by: 40, -20) == CGRect(x: 40, y: 0, width: 160, height: 80),
               "拖动贴图左上角等比缩小，右下角保持不动")
        expect(drag(197, 97, by: 40, 20) == CGRect(x: 0, y: 0, width: 240, height: 120)
               && drag(3, 3, by: -40, -20) == CGRect(x: -40, y: -20, width: 240, height: 120),
               "拖动贴图右上角和左下角固定各自对角")
        expect(drag(3, 50, by: 40, 15) == CGRect(x: 40, y: 10, width: 160, height: 80)
               && drag(197, 50, by: 40, -15) == CGRect(x: 0, y: -10, width: 240, height: 120),
               "拖动贴图左右边只按水平位移缩放，固定对边中点")
        expect(drag(100, 97, by: 15, 20) == CGRect(x: -20, y: 0, width: 240, height: 120)
               && drag(100, 3, by: -15, 20) == CGRect(x: 20, y: 20, width: 160, height: 80),
               "拖动贴图上下边只按垂直位移缩放，固定对边中点")
        let nearRight = CGRect(x: screen.maxX - 240, y: frame.minY, width: 200, height: 100)
        expect(drag(197, 97, by: 600, 300, in: nearRight) == CGRect(x: 0, y: 0, width: 240, height: 120),
               "贴图拉到屏幕边缘时停止放大，不挪动对角")
        expect(drag(197, 97, by: -400, -200) == CGRect(x: 0, y: 0, width: 20, height: 10),
               "拖过对角时贴图不翻转，保留最小缩放比例")
        expect(drag(10, 5, by: 25, -10, in: panel.frame) == CGRect(x: 25, y: -10, width: 20, height: 10),
               "最小贴图仍可拖动中间区域移动")
        controller.setScale(1)
        expect(panel.frame.size == frame.size && panel.level == .floating, "拖动后可恢复原始大小并保持置顶")

        let strip = CGRect(x: frame.minX, y: frame.minY, width: 16, height: 200)
        let narrow = PinnedScreenshotController(image: base.cropping(to: CGRect(origin: .zero, size: strip.size))!, frame: strip)
        defer { narrow.close() }
        let narrowPanel = narrow.window!
        narrowPanel.orderFrontRegardless()
        narrow.setScale(0.71)
        let before = narrowPanel.frame
        for _ in 0..<3 {
            let current = narrowPanel.frame
            dragPin(narrowPanel, from: CGPoint(x: current.width / 2, y: current.height - 2), by: CGVector(dx: 0, dy: 4))
        }
        expect(narrowPanel.frame.height == before.height + 12 && narrowPanel.frame.minY == before.minY,
               "窄长贴图连续拖动时不放大短边取整误差")
    }
    @MainActor static func pinnedScreenshots(base: CGImage) throws {
        pinnedResizing(base: base)
        let bounds = CGRect(x: -1000, y: -400, width: 1000, height: 800)
        let preferred = CGRect(x: -800, y: 50, width: 300, height: 200)
        expect(PinnedScreenshotManager.placement(size: preferred.size, preferredFrame: preferred, within: bounds) == preferred,
               "锚定位置保留选区坐标，支持负坐标显示器")
        let large = PinnedScreenshotManager.placement(size: CGSize(width: 2000, height: 1000), preferredFrame: preferred, within: bounds)
        expect(bounds.contains(large) && large.width / large.height == 2, "大尺寸锚定截图按比例缩小并保持在屏幕内")
        let manager = PinnedScreenshotManager()
        let first = manager.pin(image: base, size: CGSize(width: 100, height: 100), preferredFrame: CGRect(x: 80, y: 80, width: 100, height: 100))
        let second = manager.pin(image: base, size: CGSize(width: 100, height: 100), preferredFrame: CGRect(x: 240, y: 80, width: 100, height: 100))
        expect(manager.screenshots.count == 2 && first.window !== second.window, "允许同时锚定多张独立截图")
        let panel = first.window as! NSPanel
        expect(panel.isVisible && panel.level == .floating && !panel.hidesOnDeactivate && panel.styleMask.contains(.nonactivatingPanel),
               "锚定截图保持置顶，切换应用不隐藏且不抢占应用焦点")
        expect(panel.collectionBehavior.contains(.canJoinAllSpaces) && panel.collectionBehavior.contains(.fullScreenAuxiliary),
               "锚定截图可随桌面切换并用于全屏应用")
        expect(panel.styleMask.contains(.borderless) && panel.hasShadow, "锚定截图没有边框，保留系统窗口阴影")
        expect(first.image.width == base.width && first.image.height == base.height, "锚定截图保留完整像素")
        let pinnedIDs = ScreenSnapshotSource.pinnedWindowIDs()
        expect(pinnedIDs.contains(CGWindowID(first.window!.windowNumber)) && pinnedIDs.contains(CGWindowID(second.window!.windowNumber)),
               "截图过滤例外包含全部可见锚定窗口")
        second.window?.orderOut(nil)
        expect(!ScreenSnapshotSource.pinnedWindowIDs().contains(CGWindowID(second.window!.windowNumber)), "隐藏的锚定窗口不会进入截图过滤例外")
        second.window?.orderFrontRegardless()
        let originalFrame = panel.frame
        first.setScale(0.5)
        expect(panel.frame.width == originalFrame.width / 2 && panel.frame.height == originalFrame.height / 2,
               "贴图缩放保持宽高比例")
        first.setScale(100)
        expect(panel.screen!.visibleFrame.contains(panel.frame), "贴图放大限制在当前屏幕内")
        let opacity = NSMenuItem(); opacity.tag = 50; first.changeOpacity(opacity)
        expect(panel.alphaValue == 0.5, "贴图不透明度可调")
        first.copyScreenshot(nil)
        expect(NSBitmapImageRep(data: NSPasteboard.general.data(forType: .png)!)?.pixelsWide == base.width,
               "缩放和透明度不改变复制图片的原始像素")
        first.setScale(1)
        opacity.tag = 100; first.changeOpacity(opacity)
        manager.toggleVisibility()
        expect(manager.isHidden && manager.screenshots.allSatisfy { $0.window?.isVisible == false }, "一键隐藏全部贴图")
        manager.toggleVisibility()
        expect(!manager.isHidden && manager.screenshots.allSatisfy { $0.window?.isVisible == true }, "一键恢复全部贴图")
        panel.setFrame(originalFrame, display: true)
        let view = panel.contentView!
        func preview(_ name: NSAppearance.Name) -> NSBitmapImageRep {
            let appearance = NSAppearance(named: name)!
            panel.appearance = appearance
            view.needsDisplay = false; view.viewDidChangeEffectiveAppearance()
            expect(view.needsDisplay, "切换\(name.rawValue)外观后锚定窗口刷新阴影")
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: bitmap) }
            return bitmap
        }
        let light = preview(.aqua), dark = preview(.darkAqua)
        let y = light.pixelsHigh / 2
        expect(light.colorAt(x: 0, y: y) == dark.colorAt(x: 0, y: y)
               && light.colorAt(x: 0, y: y) == light.colorAt(x: light.pixelsWide / 2, y: y),
               "浅色、深色模式下截图边缘保持原色，没有绘制边框")
        expect(light.colorAt(x: light.pixelsWide / 2, y: y) == dark.colorAt(x: dark.pixelsWide / 2, y: y),
               "阴影外观变化不改变截图内容")
        panel.appearance = nil
        expect(view.acceptsFirstMouse(for: nil) && panel.becomesKeyOnlyIfNeeded, "在其他应用前台时可直接操作锚定截图")
        func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let origin = panel.frame.origin
        view.mouseDown(with: event(.leftMouseDown, x: 20, y: 20))
        view.mouseDragged(with: event(.leftMouseDragged, x: 70, y: 50))
        view.mouseUp(with: event(.leftMouseUp, x: 20, y: 20))
        expect(panel.frame.origin == CGPoint(x: origin.x + 50, y: origin.y + 30), "锚定图片可拖动移动位置")
        let menu = view.menu(for: event(.rightMouseDown, x: 20, y: 20))!
        let destroy = menu.item(withTitle: "销毁锚定截图")!
        NSApp.sendAction(destroy.action!, to: destroy.target, from: destroy)
        expect(manager.screenshots.count == 1 && manager.screenshots.first === second && !panel.isVisible,
               "右键菜单销毁当前锚定截图，不影响其他截图")
        expect(!ScreenSnapshotSource.pinnedWindowIDs().contains(CGWindowID(panel.windowNumber)), "销毁锚定截图后立即移除截图过滤例外")
        second.close()
        expect(manager.screenshots.isEmpty, "关闭锚定窗口后移除管理器中的引用")
        weak var released: PinnedScreenshotController?
        autoreleasepool {
            let temporary = manager.pin(image: base, size: CGSize(width: 100, height: 100), preferredFrame: preferred)
            released = temporary
            temporary.close()
        }
        expect(released == nil, "销毁后释放锚定窗口控制器")
        let size = CGSize(width: 300, height: 240)
        let window = SelectionWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let selection = CGRect(x: 40, y: 50, width: 100, height: 100)
        let context = CaptureEditingContext(window: window, snapshot: base, selection: selection)
        let editor = EditorController(image: base, size: selection.size, captureContext: context)
        expect(!ScreenSnapshotSource.pinnedWindowIDs().contains(CGWindowID(window.windowNumber)), "截图选区和标注工具窗口不会被作为捕获例外")
        editor.onPin = { image, size, frame in manager.pin(image: image, size: size, preferredFrame: frame) }
        var closed = false
        editor.onClose = { closed = true }
        editor.choose(.text)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: editor.canvas.convert(CGPoint(x: 10, y: 10), to: nil),
                                     modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                     eventNumber: 0, clickCount: 1, pressure: 1)!
        editor.canvas.mouseDown(with: down)
        (window.firstResponder as! NSTextView).insertText("锚定", replacementRange: NSRange(location: NSNotFound, length: 0))
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        let pin = descendants(window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "锚定截图" }!
        pin.performClick(nil)
        let expected = editor.canvas.renderedImage()!
        expect(editor.canvas.marks.last?.text == "锚定", "锚定前自动提交正在输入的文字")
        expect(closed && !window.isVisible && manager.screenshots.count == 1, "工具栏锚定后结束原位编辑，锚定窗口独立保留")
        expect(manager.screenshots[0].image.dataProvider!.data! == expected.dataProvider!.data!, "锚定内容与完成标注后的导出图像一致")
        manager.screenshots[0].close()
    }
}
