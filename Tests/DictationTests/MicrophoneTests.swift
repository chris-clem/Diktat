import Testing

@testable import Dictation

@Test func builtInWinsEvenWhenBluetoothIsSystemDefault() throws {
    let inputs = Microphone.choices(
        builtInName: "MacBook", builtInID: "mac", systemID: "headset", other: [("headset", "Sony")])
    #expect(try Microphone.selectedID(nil, options: inputs) == "mac")
    #expect(try Microphone.selectedID(Microphone.system, options: inputs) == "headset")
    #expect(try Microphone.selectedID(Microphone.builtIn, options: inputs) == "mac")
}

@Test func explicitSelectionSurvivesReorderingAndNeverSilentlySwitches() throws {
    let inputs = Microphone.choices(
        builtInName: "MacBook", builtInID: "mac", systemID: "mac", other: [("one", "Sony"), ("two", "Sony")])
    let selection = try #require(inputs.last?.id)
    #expect(try Microphone.selectedID(selection, options: inputs.reversed()) == "two")
    #expect(throws: DictationError.self) {
        try Microphone.selectedID(selection, options: Array(inputs.dropLast()))
    }
}

@Test func missingBuiltInUsesVisibleSystemFallback() throws {
    let inputs = Microphone.choices(
        builtInName: nil, builtInID: nil, systemID: "usb", other: [("usb", "USB")])
    #expect(inputs.first?.name.contains("system default") == true)
    #expect(try Microphone.selectedID(nil, options: inputs) == "usb")
    let empty = Microphone.choices(builtInName: nil, builtInID: nil, systemID: nil, other: [])
    #expect(throws: DictationError.self) { try Microphone.selectedID(nil, options: empty) }
}
