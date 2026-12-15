import SwiftUI

@MainActor
final class Overlay {
    private let panel = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    private var dismissal: Task<Void, Never>?
    private let meter = Meter()
    private var recordingFrame: NSRect?
    private var caption: Caption?

    init() {
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
    }

    func beginRecording(minimal: Bool) {
        display(nil, allowPreview: !minimal)
    }

    func processing(minimal: Bool, fallback: Bool = false) {
        guard !minimal else {
            hide()
            return
        }
        display(fallback ? "Transcribing recording…" : "Transcribing…")
    }

    func show(_ message: String, transient: Bool = false) {
        display(message, transient: transient)
    }

    private func display(_ message: String?, allowPreview: Bool = false, transient: Bool = false) {
        hide()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        if allowPreview { recordingFrame = frame }
        present(CapsuleView(meter: meter, message: message), in: frame)
        if transient {
            dismissal = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { hide() }
            }
        }
    }

    func preview(_ text: String) {
        guard recordingFrame != nil else { return }
        // Trim in blocks so the first line doesn't rewrap with every arriving token.
        let tail = text.suffix(256 + text.count % 256)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !tail.isEmpty { setCaption(.transcript(tail)) }
    }

    func previewUnavailable() {
        setCaption(.unavailable)
    }

    private func setCaption(_ value: Caption.Value) {
        guard let frame = recordingFrame else { return }
        // Grow once on the original screen. New tokens only update the label.
        if let caption {
            if caption.value != value { caption.value = value }
        } else {
            let model = Caption(value)
            caption = model
            present(LiveView(meter: meter, caption: model, width: min(500, frame.width - 40)), in: frame)
        }
    }

    private func present(_ content: some View, in frame: NSRect) {
        let view = NSHostingView(rootView: content)
        panel.contentView = view
        let size = view.fittingSize
        panel.setFrame(
            NSRect(
                x: frame.midX - size.width / 2, y: frame.minY + 18,
                width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    func update(_ level: Double) {
        if !meter.ready { meter.ready = true }
        meter.heights.removeFirst()
        meter.heights.append(max(0, min(1, level)))
    }

    func hide() {
        dismissal?.cancel()
        panel.orderOut(nil)
        panel.contentView = nil
        recordingFrame = nil
        caption = nil
        meter.ready = false
        meter.heights = Array(repeating: 0, count: 6)
    }
}

private final class Meter: ObservableObject {
    @Published var ready = false
    @Published var heights = Array(repeating: 0.0, count: 6)
}

private final class Caption: ObservableObject {
    enum Value: Equatable {
        case transcript(String)
        case unavailable
    }

    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

private struct Waveform: View {
    @ObservedObject var meter: Meter

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<6, id: \.self) { i in
                Capsule().frame(width: 3, height: 4 + 17 * meter.heights[i])
            }
        }
        .opacity(meter.ready ? 1 : 0.35)
        .animation(.linear(duration: 0.06), value: meter.heights)
        .accessibilityHidden(true)
    }
}

private struct CapsuleView: View {
    let meter: Meter
    let message: String?
    var body: some View {
        Group {
            if let message {
                Text(message).font(.system(size: 12, weight: .medium))
            } else {
                Waveform(meter: meter)
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 15)
        .frame(minWidth: 96, minHeight: 40).background(.black, in: Capsule())
    }
}

private struct LiveView: View {
    let meter: Meter
    @ObservedObject var caption: Caption
    let width: CGFloat

    var body: some View {
        HStack(spacing: 16) {
            Waveform(meter: meter)
            Group {
                switch caption.value {
                case .transcript(let text):
                    Text(verbatim: text)
                        .font(.system(size: 15))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        // Show two consecutive lines. SwiftUI's head truncation keeps the first line.
                        .frame(maxHeight: 42, alignment: .bottom)
                        .clipped()
                        .fixedSize(horizontal: false, vertical: true)
                case .unavailable:
                    Text("Recording without live preview")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(width: width, height: 64)
        .background(.black, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
