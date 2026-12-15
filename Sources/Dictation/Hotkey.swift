import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

struct HotkeyGesture {
    enum Input { case down, up, hold, chord, escape, interrupted }
    enum Action { case start, stop, cancel, preserve }
    private enum State {
        case idle, pressed
        case tapped(TimeInterval)
        case holding, lockedPressed, locked
    }

    private var state = State.idle
    static let holdDelay: TimeInterval = 0.16
    static let doubleTapWindow: TimeInterval = 0.33

    mutating func lock() { state = .locked }

    var pending: Bool {
        if case .pressed = state { return true }
        return false
    }

    var holding: Bool {
        if case .holding = state { return true }
        return false
    }

    mutating func handle(_ input: Input, at time: TimeInterval) -> Action? {
        switch (state, input) {
        case (.holding, .interrupted), (.lockedPressed, .interrupted), (.locked, .interrupted):
            state = .idle
            return .preserve
        case (_, .escape), (.holding, .chord):
            state = .idle
            return .cancel
        case (_, .interrupted), (.pressed, .chord), (.tapped, .chord):
            state = .idle
        case (.tapped(let last), .down) where time - last <= Self.doubleTapWindow:
            state = .lockedPressed
            return .start
        case (.idle, .down), (.tapped, .down):
            state = .pressed
        case (.pressed, .hold):
            state = .holding
            return .start
        case (.pressed, .up):
            state = .tapped(time)
        case (.lockedPressed, .up):
            state = .locked
        case (.holding, .up), (.locked, .down):
            state = .idle
            return .stop
        default:
            break
        }
        return nil
    }

    // Only inspect modifier transitions and whether the key was Escape.
    static func input(type: CGEventType, key: Int, flags: CGEventFlags) -> Input? {
        if type == .keyDown { return key == kVK_Escape ? .escape : .chord }
        guard type == .flagsChanged else { return nil }
        guard key == kVK_RightOption else { return .chord }
        let left = flags.rawValue & UInt64(NX_DEVICELALTKEYMASK) != 0
        let right = flags.rawValue & UInt64(NX_DEVICERALTKEYMASK) != 0
        guard flags.contains(.maskAlternate), !left || right else { return .up }
        let others: CGEventFlags = [.maskCommand, .maskControl, .maskShift, .maskSecondaryFn]
        return left || !flags.intersection(others).isEmpty ? .chord : .down
    }
}

@MainActor
final class Hotkey {
    var openMeeting: (() -> Void)?
    private let start: () -> Void
    private let stop: () -> Void
    private let preserve: () -> Void
    private let cancel: () -> Void
    private var gesture = HotkeyGesture()
    // The port holds an unretained reference to this hotkey. Tear it down with its timer.
    private final class Registration {
        var timer: Timer?
        var tap: CFMachPort?
        deinit {
            timer?.invalidate()
            if let tap { CFMachPortInvalidate(tap) }
        }
    }
    private let registration = Registration()
    private var releaseMissing = false

    init(
        start: @escaping () -> Void, stop: @escaping () -> Void, cancel: @escaping () -> Void,
        preserve: @escaping () -> Void
    ) {
        self.start = start
        self.stop = stop
        self.cancel = cancel
        self.preserve = preserve
    }

    func lock() {
        reset()
        gesture.lock()
    }

    func reset() {
        registration.timer?.invalidate()
        registration.timer = nil
        gesture = HotkeyGesture()
    }

    @discardableResult
    func install() -> Bool {
        if let tap = registration.tap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            return CGEvent.tapIsEnabled(tap: tap)
        }
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                eventsOfInterest: mask,
                callback: { _, type, event, context in
                    guard let context else { return Unmanaged.passUnretained(event) }
                    // The event source is installed exclusively on the main run loop.
                    MainActor.assumeIsolated {
                        let owner = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
                        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                            owner.install()
                            owner.enqueue(.interrupted)
                        } else if type == .keyDown,
                            event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_M,
                            event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                            event.flags.intersection([.maskShift, .maskControl, .maskCommand, .maskAlternate])
                                == [.maskControl, .maskShift]
                        {
                            DispatchQueue.main.async { owner.openMeeting?() }
                        } else if let input = HotkeyGesture.input(
                            type: type, key: Int(event.getIntegerValueField(.keyboardEventKeycode)),
                            flags: event.flags
                        ) {
                            owner.enqueue(input)
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            ), let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        else { return false }

        registration.tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEvent.tapIsEnabled(tap: port)
    }

    // Recorder and Accessibility calls may block. Return from the event tap first.
    private func enqueue(_ input: HotkeyGesture.Input) {
        DispatchQueue.main.async { [weak self] in self?.receive(input) }
    }

    private func receive(_ input: HotkeyGesture.Input) {
        let action = gesture.handle(input, at: ProcessInfo.processInfo.systemUptime)
        if gesture.pending && registration.timer == nil {
            releaseMissing = false
            let timer = Timer(timeInterval: HotkeyGesture.holdDelay, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.gesture.pending {
                        self.receive(.hold)
                    } else {
                        // Allow a queued key-up one tick before treating it as lost.
                        let released = !CGEventSource.flagsState(.combinedSessionState).contains(
                            .maskAlternate)
                        if released && self.releaseMissing { self.receive(.interrupted) }
                        self.releaseMissing = released
                    }
                }
            }
            registration.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if !gesture.pending && !gesture.holding {
            registration.timer?.invalidate()
            registration.timer = nil
        }
        switch action {
        case .start: start()
        case .stop: stop()
        case .cancel: cancel()
        case .preserve: preserve()
        case nil: break
        }
    }
}
