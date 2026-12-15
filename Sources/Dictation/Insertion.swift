import AppKit
import Carbon.HIToolbox

@MainActor
struct Insertion {
    private static var pendingRestore: (() -> Void)?

    static func restoreClipboard() {
        pendingRestore?()
        pendingRestore = nil
    }

    private let destination: NSRunningApplication?
    private let field: AXUIElement?

    init() {
        let app = NSWorkspace.shared.frontmostApplication
        destination = app
        field = app.flatMap { Self.focusedField(in: $0) }
    }

    private static func focusedField(in app: NSRunningApplication) -> AXUIElement? {
        var result: CFTypeRef?
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.2)
        guard
            AXUIElementCopyAttributeValue(target, kAXFocusedUIElementAttribute as CFString, &result)
                == .success,
            let result, CFGetTypeID(result) == AXUIElementGetTypeID()
        else { return nil }
        return (result as! AXUIElement)
    }

    // Secure Input is session-wide. A background browser can keep it on while
    // a different app has focus. Require positive evidence of a plain editor.
    static func allowsPaste(secureInput: Bool, role: String?, subrole: String?, editable: Bool) -> Bool {
        guard subrole != "AXSecureTextField" else { return false }
        guard secureInput else { return true }
        return editable && (role == "AXTextArea" || role == "AXTextField")
            && (subrole == nil || subrole == "AXSearchField")
    }

    private func stillFocused(in app: NSRunningApplication) -> Bool {
        guard app.isActive else { return false }
        let secure = IsSecureEventInputEnabled()
        let current = Self.focusedField(in: app)
        if let field {
            guard let current, CFEqual(field, current) else { return false }
        } else if secure {
            return false
        }
        guard let current else { return !secure }
        AXUIElementSetMessagingTimeout(current, 0.2)
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(current, kAXSubroleAttribute as CFString, &subrole)
        guard status == .success || status == .noValue || status == .attributeUnsupported else {
            return false
        }
        var role: CFTypeRef?
        var editable = DarwinBoolean(false)
        if secure {
            var pid: pid_t = 0
            guard AXUIElementGetPid(current, &pid) == .success, pid == app.processIdentifier,
                AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role) == .success,
                AXUIElementIsAttributeSettable(current, kAXValueAttribute as CFString, &editable) == .success
            else { return false }
        }
        return Self.allowsPaste(
            secureInput: secure, role: role as? String, subrole: subrole as? String,
            editable: editable.boolValue)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func paste(_ text: String) -> Bool {
        guard let destination, destination.isActive, destination != NSRunningApplication.current,
            AXIsProcessTrusted(),
            let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        guard Self.pendingRestore == nil,
            let restore = Self.temporaryCopy(text, to: .general, ready: { stillFocused(in: destination) })
        else {
            return false
        }
        for event in [down, up] {
            event.flags = .maskCommand
            event.postToPid(destination.processIdentifier)
        }
        Self.pendingRestore = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Self.restoreClipboard() }
        return true
    }

    static func temporaryCopy(
        _ text: String, to board: NSPasteboard,
        ready: () -> Bool
    ) -> (() -> Void)? {
        let previous = board.changeCount
        var saved: [NSPasteboardItem] = []
        for item in board.pasteboardItems ?? [] {
            let clone = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), clone.setData(data, forType: type)
                else { return nil }
            }
            saved.append(clone)
        }
        guard previous == board.changeCount, ready() else { return nil }
        let temporary = NSPasteboardItem()
        temporary.setString(text, forType: .string)
        for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"] {
            temporary.setData(Data(), forType: .init(marker))
        }
        board.clearContents()
        guard board.writeObjects([temporary]) else {
            board.writeObjects(saved)
            return nil
        }
        let change = board.changeCount
        return {
            guard board.changeCount == change else { return }
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
    }
}
