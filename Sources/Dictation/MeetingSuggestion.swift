import SwiftUI

@MainActor
final class MeetingSuggestion {
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?

    func hide() {
        dismissal?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    func show(_ name: String, open: @escaping () -> Void) {
        hide()
        guard let frame = NSScreen.main?.visibleFrame else { return }
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(
            rootView: HStack(spacing: 12) {
                Image(systemName: "person.2.fill").font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Record this meeting?").font(.headline)
                    Text("\(name) is using the microphone.").foregroundStyle(.secondary).font(.caption)
                }
                Button("Open") { [weak self] in
                    self?.hide()
                    open()
                }
                Button { [weak self] in
                    self?.hide()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain).help("Dismiss")
            }.padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)))
        panel.contentView = view
        let size = view.fittingSize
        panel.setFrame(
            NSRect(
                x: frame.maxX - size.width - 16, y: frame.maxY - size.height - 14,
                width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        dismissal = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(15))
                self?.hide()
            } catch {}
        }
    }
}
