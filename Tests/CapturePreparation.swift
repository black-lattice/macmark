import AppKit

@MainActor private final class DeferredCaptureSource: CaptureImageSource {
    struct Request {
        let displays: [CaptureDisplay]
        let continuation: CheckedContinuation<[CGDirectDisplayID: CGImage], Error>
    }
    var prepared = false
    var requests: [Request] = []
    func prepare() { prepared = true }
    func capture(_ displays: [CaptureDisplay]) async throws -> [CGDirectDisplayID: CGImage] {
        try await withCheckedThrowingContinuation { continuation in
            requests.append(Request(displays: displays, continuation: continuation))
        }
    }
}

extension Tests {
    @MainActor static func capturePreparationWithRunLoop(base: CGImage) throws {
        var finished = false
        var failure: Error?
        Task { @MainActor in
            do { try await capturePreparation(base: base) }
            catch { failure = error }
            finished = true
        }
        let deadline = Date(timeIntervalSinceNow: 5)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        expect(finished, "异步截图衔接检查在 AppKit 主线程运行循环中完成")
        if let failure { throw failure }
    }
    @MainActor static func capturePreparation(base: CGImage) async throws {
        let left = CaptureDisplay(id: 1, frame: CGRect(x: -400, y: 0, width: 400, height: 240), pixelSize: CGSize(width: 800, height: 480))
        let right = CaptureDisplay(id: 2, frame: CGRect(x: 0, y: 0, width: 400, height: 240), pixelSize: CGSize(width: 800, height: 480))
        let source = DeferredCaptureSource()
        var candidateReads = 0
        let capture = CaptureCoordinator(source: source, hasAccess: { true }, displays: { [left, right] }, windowFrames: {
            candidateReads += 1
            return [CGRect(x: -380, y: 120, width: 180, height: 100)]
        })
        var delivered: CaptureEditingContext?
        var cropped: CGImage?
        var errors: [String] = []
        capture.onCapture = { image, _, context in delivered = context; cropped = image }
        capture.onError = { errors.append($0) }
        capture.prepare()
        expect(source.prepared, "启动阶段预备截图元数据")
        capture.start()
        capture.start()
        while source.requests.isEmpty { await Task.yield() }
        expect(capture.busy && capture.overlays.isEmpty && delivered == nil,
               "全部屏幕冻结前不显示选区或接管键盘，避免右键菜单提前收起")
        expect(source.requests.count == 1 && source.requests[0].displays.map(\.id) == [left.id, right.id],
               "重复触发只启动一次包含全部显示器的取像任务")
        expect(candidateReads == 1, "同一次截图只读取一次窗口信息")
        let rightImage = base.cropping(to: CGRect(x: 0, y: 0, width: 100, height: 100))!
        let snapshots = [right.id: rightImage, left.id: base]
        source.requests[0].continuation.resume(returning: snapshots)
        while capture.overlays.isEmpty { await Task.yield() }
        expect(capture.overlays.count == 2 && capture.overlays.allSatisfy(\.isVisible), "画面冻结后一起显示全部选区")
        expect(capture.overlays.contains(where: \.isKeyWindow), "选区就绪后可接收键盘取消操作")
        let first = capture.overlays[0]
        let secondary = capture.overlays[1]
        let view = first.contentView as! SelectionView
        func event(_ type: NSEvent.EventType, view: NSView, x: CGFloat, y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0,
                              windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, view: view, x: 20, y: 20))
        view.mouseDragged(with: event(.leftMouseDragged, view: view, x: 100, y: 80))
        view.mouseUp(with: event(.leftMouseUp, view: view, x: 100, y: 80))
        expect(delivered?.selection == CGRect(x: 20, y: 20, width: 80, height: 60) && delivered?.window === first && delivered?.snapshot === base,
               "按显示器关联冻结画面，拖动框选后沿用原窗口进入编辑")
        expect(!secondary.isVisible && capture.overlays.isEmpty && capture.busy,
               "进入编辑时关闭其他显示器的选区并保持编辑会话")
        let expected = Geometry.cropRect(selection: delivered!.selection, screenSize: left.frame.size,
                                        imageSize: CGSize(width: base.width, height: base.height))
        expect(cropped!.width == Int(expected.width) && cropped!.height == Int(expected.height), "拖动框选按冻结画面的实际像素裁剪")
        first.close(); capture.cancel()
        expect(!capture.busy, "结束编辑后可再次触发截图")
        delivered = nil
        capture.start()
        while source.requests.count < 2 { await Task.yield() }
        capture.cancel()
        expect(!capture.busy && capture.overlays.isEmpty, "关闭准备中的会话不会留下选区")
        capture.start()
        while source.requests.count < 3 { await Task.yield() }
        source.requests[1].continuation.resume(returning: snapshots)
        await Task.yield()
        expect(errors.isEmpty && capture.overlays.isEmpty && capture.busy,
               "取消后迟到的画面不会抢先显示旧选区")
        source.requests[2].continuation.resume(returning: snapshots)
        while capture.overlays.isEmpty { await Task.yield() }
        let smartWindow = capture.overlays[0]
        let smartView = smartWindow.contentView as! SelectionView
        smartView.mouseDown(with: event(.leftMouseDown, view: smartView, x: 40, y: 40))
        smartView.mouseUp(with: event(.leftMouseUp, view: smartView, x: 40, y: 40))
        expect(delivered?.selection == CGRect(x: 20, y: 20, width: 180, height: 100) && delivered?.window === smartWindow,
               "多屏智能选区点击沿用当前窗口进入标注")
        expect(cropped?.width == 90 && cropped?.height == 84, "智能窗口选区按实际截图比例裁剪像素")
        smartWindow.close(); capture.cancel()
        capture.start()
        while source.requests.count < 4 { await Task.yield() }
        source.requests[3].continuation.resume(returning: snapshots)
        while capture.overlays.isEmpty { await Task.yield() }
        let escapeWindow = capture.overlays[0]
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: escapeWindow.windowNumber, context: nil, characters: "\u{1b}",
                                      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        (escapeWindow.contentView as! SelectionView).keyDown(with: escape)
        expect(!capture.busy && capture.overlays.isEmpty, "选区显示后 Escape 可以立即取消")
        let failingSource = DeferredCaptureSource()
        let failing = CaptureCoordinator(source: failingSource, hasAccess: { true }, displays: { [right] })
        failing.onError = { errors.append($0) }
        failing.start()
        while failingSource.requests.isEmpty { await Task.yield() }
        failingSource.requests[0].continuation.resume(throwing: NSError(domain: "capture-failure", code: 2))
        for _ in 0..<100 where failing.busy { await Task.yield() }
        expect(!failing.busy && failing.overlays.isEmpty && errors.count == 1, "后台截图失败会清理选区并允许重试")
        failing.cancel()
    }
}
