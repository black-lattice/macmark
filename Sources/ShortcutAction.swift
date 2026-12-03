import AppKit
import Carbon

enum ShortcutAction: Hashable, CaseIterable {
    case capture, extractText, history, togglePins
    case openImage, settings, quit, save, closeWindow, undo, redo, cut, copy, paste, selectAll
    case toggleLogin, permissions, help, checkUpdates
    case tool(MarkTool), pin, deleteMark, fit, actualSize, zoomIn, zoomOut

    static let allCases: [ShortcutAction] = [
        .capture, .extractText, .history, .togglePins,
        .openImage, .save, .closeWindow, .undo, .redo, .cut, .copy, .paste, .selectAll,
        .settings, .toggleLogin, .permissions, .help, .checkUpdates, .quit
    ] + MarkTool.allCases.map(Self.tool) + [.pin, .deleteMark, .fit, .actualSize, .zoomIn, .zoomOut]

    private var descriptor: (id: String, title: String) {
        switch self {
        case .capture: return ("capture", "区域截图")
        case .extractText: return ("extractText", "提取文字")
        case .history: return ("history", "最近截图")
        case .togglePins: return ("togglePins", "隐藏或恢复全部贴图")
        case .openImage: return ("openImage", "打开图片")
        case .settings: return ("settings", "设置")
        case .quit: return ("quit", "退出轻截")
        case .save: return ("save", "保存 PNG")
        case .closeWindow: return ("closeWindow", "关闭窗口")
        case .undo: return ("undo", "撤销")
        case .redo: return ("redo", "重做")
        case .cut: return ("cut", "剪切")
        case .copy: return ("copy", "复制")
        case .paste: return ("paste", "粘贴")
        case .selectAll: return ("selectAll", "全选")
        case .toggleLogin: return ("toggleLogin", "登录时启动")
        case .permissions: return ("permissions", "屏幕录制权限")
        case .help: return ("help", "使用说明")
        case .checkUpdates: return ("checkUpdates", "检查更新")
        case .tool(let tool): return ("tool." + tool.rawValue, tool.title)
        case .pin: return ("pin", "锚定截图")
        case .deleteMark: return ("deleteMark", "删除标注")
        case .fit: return ("fit", "适应窗口")
        case .actualSize: return ("actualSize", "实际大小")
        case .zoomIn: return ("zoomIn", "放大")
        case .zoomOut: return ("zoomOut", "缩小")
        }
    }
    var title: String { descriptor.title }
    fileprivate var storageID: String { descriptor.id }
    var isGlobal: Bool {
        switch self {
        case .capture, .extractText, .history, .togglePins: return true
        default: return false
        }
    }
    var allowsPlainKey: Bool {
        switch self {
        case .tool, .pin, .deleteMark, .fit, .actualSize, .zoomIn, .zoomOut: return true
        default: return false
        }
    }
    var group: String {
        if isGlobal { return "全局" }
        if allowsPlainKey { return "编辑器" }
        return "应用"
    }
    var defaultShortcut: CaptureShortcut? {
        func key(_ code: Int, _ character: String, _ flags: NSEvent.ModifierFlags = .command) -> CaptureShortcut {
            CaptureShortcut(keyCode: UInt32(code), modifiers: flags, keyEquivalent: character)
        }
        switch self {
        case .capture: return .defaultValue
        case .extractText: return .textDefaultValue
        case .openImage: return key(kVK_ANSI_O, "o")
        case .settings: return key(kVK_ANSI_Comma, ",")
        case .quit: return key(kVK_ANSI_Q, "q")
        case .save: return key(kVK_ANSI_S, "s")
        case .closeWindow: return key(kVK_ANSI_W, "w")
        case .undo: return key(kVK_ANSI_Z, "z")
        case .redo: return key(kVK_ANSI_Z, "z", [.shift, .command])
        case .cut: return key(kVK_ANSI_X, "x")
        case .copy: return key(kVK_ANSI_C, "c")
        case .paste: return key(kVK_ANSI_V, "v")
        case .selectAll: return key(kVK_ANSI_A, "a")
        case .deleteMark: return key(kVK_Delete, "\u{7f}", [])
        case .tool(let tool):
            let code: Int
            switch tool {
            case .select: code = kVK_ANSI_V
            case .arrow: code = kVK_ANSI_A
            case .line: code = kVK_ANSI_L
            case .pen: code = kVK_ANSI_P
            case .rectangle: code = kVK_ANSI_R
            case .text: code = kVK_ANSI_T
            case .counter: code = kVK_ANSI_N
            case .blur: code = kVK_ANSI_B
            case .mosaic: code = kVK_ANSI_M
            }
            return key(code, tool.key, [])
        default: return nil
        }
    }
}

struct ShortcutBindings: Equatable {
    static let didChange = Notification.Name("MacMarkShortcutBindingsDidChange")
    private static let storageKey = "shortcutBindings"
    private var values: [ShortcutAction: CaptureShortcut] = [:]

    init(defaults: UserDefaults = .standard) {
        let stored = defaults.dictionary(forKey: Self.storageKey)
        for action in ShortcutAction.allCases {
            let entry = stored?[action.storageID]
            if entry as? String == "disabled" { continue }
            let custom = (entry as? [String: Any]).flatMap { CaptureShortcut(stored: $0, allowsPlainKey: action.allowsPlainKey) }
            values[action] = custom ?? action.defaultShortcut
        }
        if stored == nil {
            values[.capture] = CaptureShortcut.load(from: defaults)
            values[.extractText] = CaptureShortcut.load(from: defaults, key: CaptureShortcut.textStorageKey, fallback: .textDefaultValue)
            // ⌘, was available to global shortcuts before the settings window was introduced.
            if let settings = values[.settings], [.capture, .extractText].contains(where: { action in
                values[action].map { Self.overlap($0, settings, includesPhysicalKey: true) } ?? false
            }) {
                values[.settings] = nil
            }
        }
    }

    subscript(_ action: ShortcutAction) -> CaptureShortcut? {
        get { values[action] }
        set { values[action] = newValue }
    }

    func save(to defaults: UserDefaults = .standard) {
        var stored: [String: Any] = [:]
        for action in ShortcutAction.allCases where self[action] != action.defaultShortcut {
            if let value = self[action] {
                stored[action.storageID] = value.stored
            } else {
                stored[action.storageID] = "disabled"
            }
        }
        defaults.set(stored, forKey: Self.storageKey)
    }

    private static let forwardDelete = CaptureShortcut(keyCode: UInt32(kVK_ForwardDelete), modifiers: [],
                                                       keyEquivalent: String(UnicodeScalar(NSDeleteFunctionKey)!))
    private func acceptsForwardDelete(_ action: ShortcutAction) -> Bool {
        action == .deleteMark && self[action] == action.defaultShortcut
    }
    func matches(_ action: ShortcutAction, event: NSEvent) -> Bool {
        guard let shortcut = self[action] else { return false }
        return shortcut.matches(event) || (acceptsForwardDelete(action) && Self.forwardDelete.matches(event))
    }

    private static func overlap(_ lhs: CaptureShortcut, _ rhs: CaptureShortcut, includesPhysicalKey: Bool) -> Bool {
        lhs.modifiers == rhs.modifiers && (lhs.keyEquivalent == rhs.keyEquivalent || (includesPhysicalKey && lhs.keyCode == rhs.keyCode))
    }
    func conflictMessage() -> String? {
        var assigned: [(ShortcutAction, CaptureShortcut)] = []
        for action in ShortcutAction.allCases {
            guard let shortcut = self[action] else { continue }
            guard shortcut.isValid(allowsPlainKey: action.allowsPlainKey) else { return "请为「\(action.title)」选择有效快捷键。" }
            let keys = acceptsForwardDelete(action) ? [shortcut, Self.forwardDelete] : [shortcut]
            for key in keys {
                if let (other, _) = assigned.first(where: { Self.overlap($0.1, key, includesPhysicalKey: action.isGlobal || $0.0.isGlobal) }) {
                    return "「\(other.title)」和「\(action.title)」都使用了 \(key.display)，请更换其中一个快捷键。"
                }
                assigned.append((action, key))
            }
        }
        return nil
    }
}
