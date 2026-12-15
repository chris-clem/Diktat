import Testing
@testable import Dictation

@Test func meetingReminderRequiresSustainedUseAndRearmsAfterSilence() {
    var state = MeetingActivity()
    func update(active: Bool, now: Double) -> Bool { state.update(active: active, now: now) }
    #expect(!update(active: true, now: 0))
    #expect(!update(active: false, now: 2))
    #expect(!update(active: true, now: 4))
    #expect(!update(active: true, now: 6))
    #expect(update(active: true, now: 8))
    #expect(!update(active: true, now: 10))
    #expect(!update(active: false, now: 12))
    #expect(!update(active: true, now: 14))
    #expect(!update(active: true, now: 18))
    #expect(!update(active: false, now: 50))
    #expect(!update(active: true, now: 52))
    #expect(update(active: true, now: 56))
}
