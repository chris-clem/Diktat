import Carbon.HIToolbox
import CoreGraphics
import IOKit.hidsystem
import Testing

@testable import Dictation

struct HotkeyTests {
    @Test func holdStopsOnReleaseOnlyOnce() {
        var g = HotkeyGesture()
        #expect(g.handle(.down, at: 0) == nil)
        #expect(g.pending)
        #expect(g.handle(.hold, at: 0.16) == .start)
        #expect(!g.pending)
        #expect(g.handle(.down, at: 0.17) == nil)
        #expect(g.handle(.up, at: 0.8) == .stop)
        #expect(g.handle(.up, at: 0.9) == nil)
    }

    @Test func doubleTapStartsHandsFreeUntilNextPress() {
        var g = HotkeyGesture()
        #expect(g.handle(.down, at: 0) == nil)
        #expect(g.handle(.up, at: 0.08) == nil)
        #expect(g.handle(.down, at: 0.21) == .start)
        #expect(g.handle(.hold, at: 0.37) == nil)
        #expect(g.handle(.up, at: 0.45) == nil)
        #expect(g.handle(.chord, at: 1) == nil)
        #expect(g.handle(.down, at: 2) == .stop)
        #expect(g.handle(.up, at: 2.1) == nil)
    }

    @Test func staleTapsAndChordsDoNotLock() {
        var g = HotkeyGesture()
        #expect(g.handle(.down, at: 0) == nil)
        #expect(g.handle(.up, at: 0.08) == nil)
        #expect(g.handle(.down, at: 0.5) == nil)
        #expect(g.handle(.chord, at: 0.56) == nil)
        #expect(g.handle(.hold, at: 0.66) == nil)
        #expect(g.handle(.up, at: 0.7) == nil)
        #expect(g.handle(.down, at: 0.75) == nil)
        #expect(g.handle(.hold, at: 0.91) == .start)
        #expect(g.handle(.chord, at: 1) == .cancel)
        #expect(g.handle(.up, at: 1.1) == nil)
    }

    @Test func interruptionsPreserveAudioAndEscapeDiscards() {
        for input in [HotkeyGesture.Input.escape, .interrupted] {
            var g = HotkeyGesture()
            _ = g.handle(.down, at: 0)
            #expect(g.handle(.hold, at: 0.16) == .start)
            #expect(g.handle(input, at: 1) == (input == .escape ? .cancel : .preserve))
            #expect(g.handle(.up, at: 1.1) == nil)
            _ = g.handle(.down, at: 2)
            _ = g.handle(.up, at: 2.05)
            #expect(g.handle(.down, at: 2.1) == .start)
            #expect(g.handle(input, at: 2.12) == (input == .escape ? .cancel : .preserve))
            #expect(g.handle(.up, at: 2.2) == nil)
        }
    }

    @Test func menuRecordingStopsOnNextPress() {
        var g = HotkeyGesture()
        g.lock()
        #expect(g.handle(.down, at: 1) == .stop)
        #expect(g.handle(.up, at: 1.1) == nil)
    }

    @Test func onlyIsolatedRightOptionCanStart() {
        let left = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        let right = CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))
        func modifier(_ key: Int, _ flags: CGEventFlags) -> HotkeyGesture.Input? {
            HotkeyGesture.input(type: .flagsChanged, key: key, flags: flags)
        }
        #expect(modifier(kVK_Option, [.maskAlternate, left]) == .chord)
        #expect(modifier(kVK_RightOption, [.maskAlternate, right]) == .down)
        #expect(modifier(kVK_RightOption, [.maskAlternate]) == .down)
        #expect(modifier(kVK_RightOption, [.maskAlternate, right, .maskShift]) == .chord)
        #expect(modifier(kVK_RightOption, [.maskAlternate, left, right]) == .chord)
        #expect(modifier(kVK_RightOption, [.maskAlternate, left]) == .up)
        #expect(modifier(kVK_RightOption, []) == .up)
        #expect(HotkeyGesture.input(type: .keyDown, key: kVK_Escape, flags: []) == .escape)
        #expect(HotkeyGesture.input(type: .keyDown, key: kVK_ANSI_V, flags: []) == .chord)
    }
}
