import AppKit
import Carbon.HIToolbox

// Opt-in desktop test. The child owns the only window the parent will paste into.
@main @MainActor
struct PasteSmoke {
    static func main() {
        do { try run() } catch {
            print(error)
            exit(1)
        }
    }
    static func run() throws {
        if CommandLine.arguments.count > 1 {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let menu = NSMenu()
            let edit = NSMenu(title: "Edit")
            edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            let editItem = NSMenuItem()
            menu.addItem(editItem)
            editItem.submenu = edit
            app.mainMenu = menu
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 130), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.title = "Diktat paste test"
            let editor = NSTextView(frame: NSRect(x: 10, y: 55, width: 400, height: 65))
            let password = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 400, height: 30))
            window.contentView?.addSubview(editor)
            window.contentView?.addSubview(password)
            window.center()
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            app.activate(ignoringOtherApps: true)
            NotificationCenter.default.addObserver(
                forName: NSText.didChangeNotification, object: editor, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    if editor.string == "Diktat test ä" {
                        window.makeFirstResponder(password)
                        print("Received exact text")
                        fflush(stdout)
                    }
                }
            }
            app.run()
            return
        }
        precondition(
            AXIsProcessTrusted() && CGPreflightPostEventAccess(),
            "Allow Accessibility for the test runner first.")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["fixture"]
        try child.run()
        defer { child.terminate() }
        func wait(_ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(4)
            while !condition() {
                if Date() > deadline { return false }
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            return true
        }
        func focused(_ role: String) -> Bool {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier else {
                return false
            }
            var item: CFTypeRef?
            let app = AXUIElementCreateApplication(child.processIdentifier)
            guard AXUIElementCopyAttributeValue(app, "AXFocusedUIElement" as CFString, &item) == .success,
                let item
            else { return false }
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(
                item as! AXUIElement, (role == "AXTextArea" ? "AXRole" : "AXSubrole") as CFString, &value)
            return value as? String == role
        }
        guard wait({ focused("AXTextArea") }) else { throw Failure.focus }
        let target = Insertion()
        guard focused("AXTextArea") else { throw Failure.focus }
        let enabled = EnableSecureEventInput() == noErr
        defer {
            if enabled { DisableSecureEventInput() }
            Insertion.restoreClipboard()
        }
        guard IsSecureEventInputEnabled(), target.paste("Diktat test ä") else { throw Failure.blocked }
        guard wait({ focused("AXSecureTextField") }) else { throw Failure.delivery }
        Insertion.restoreClipboard()
        guard !target.paste("wrong focus"), !Insertion().paste("protected") else { throw Failure.protection }
        print("PASS: real paste, focus change and password protection")
    }
    enum Failure: Error { case focus, blocked, delivery, protection }
}
