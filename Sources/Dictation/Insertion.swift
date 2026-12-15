import AppKit
import Carbon.HIToolbox

@MainActor
struct Insertion {
    private static var pendingRestore: (() -> Void)?

    static func restoreClipboard() {
        pendingRestore?()
        pendingRestore = nil
    }

    private let destination = NSWorkspace.shared.frontmostApplication
    private let field = focusedField()
    private static func focusedField() -> AXUIElement? {
        var result: CFTypeRef?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        guard
            AXUIElementCopyAttributeValue(
                system,
                kAXFocusedUIElementAttribute as CFString, &result) == .success,
            let result, CFGetTypeID(result) == AXUIElementGetTypeID()
        else { return nil }
        return (result as! AXUIElement)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func paste(_ text: String) -> Bool {
        guard let destination, destination.isActive, destination != NSRunningApplication.current,
            AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
            let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        if let field {
            guard let current = Self.focusedField(), CFEqual(field, current) else { return false }
            var subrole: CFTypeRef?
            AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
            if subrole as? String == "AXSecureTextField" { return false }
        }
        guard Self.pendingRestore == nil,
            let restore = Self.temporaryCopy(text, to: .general, ready: { destination.isActive })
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
