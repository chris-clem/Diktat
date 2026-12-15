import AppKit
import Testing

@testable import Dictation

@Test @MainActor func temporaryPastePreservesNewCopiesAndRestoresOldContent() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("vorher", forType: .string)
    #expect(Insertion.temporaryCopy("falscher Fokus", to: board) { false } == nil)
    #expect(board.string(forType: .string) == "vorher")
    let restore = try #require(Insertion.temporaryCopy("Diktat", to: board) { true })
    #expect(board.string(forType: .string) == "Diktat")
    #expect(board.types?.contains(.init("org.nspasteboard.TransientType")) == true)
    restore()
    #expect(board.string(forType: .string) == "vorher")
    let second = try #require(Insertion.temporaryCopy("zweites", to: board) { true })
    board.clearContents()
    board.setString("neu", forType: .string)
    second()
    #expect(board.string(forType: .string) == "neu")
}

@Test @MainActor func secureInputRequiresAnIdentifiedEditableField() {
    for role in ["AXTextArea", "AXTextField"] {
        #expect(Insertion.allowsPaste(secureInput: true, role: role, subrole: nil, editable: true))
        #expect(!Insertion.allowsPaste(secureInput: true, role: role, subrole: nil, editable: false))
        for secure in [true, false] {
            #expect(
                !Insertion.allowsPaste(
                    secureInput: secure, role: role, subrole: "AXSecureTextField", editable: true))
        }
    }
    #expect(!Insertion.allowsPaste(secureInput: true, role: nil, subrole: nil, editable: true))
    #expect(!Insertion.allowsPaste(secureInput: true, role: "AXGroup", subrole: nil, editable: true))
    #expect(
        !Insertion.allowsPaste(secureInput: true, role: "AXTextField", subrole: "unknown", editable: true))
}
