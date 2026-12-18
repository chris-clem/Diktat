import Testing

@testable import Dictation

@Test func builtInWinsEvenWhenBluetoothIsSystemDefault() throws {
    let inputs = Microphone.choices(
        builtInName: "MacBook", builtInID: "mac", systemID: "headset", other: [("headset", "Sony")])
    #expect(try Microphone.selectedID(nil, options: inputs) == "mac")
    #expect(try Microphone.selectedID(Microphone.system, options: inputs) == "headset")
    #expect(try Microphone.selectedID(Microphone.builtIn, options: inputs) == "mac")
}

@Test func explicitSelectionSurvivesReordering() throws {
    let inputs = Microphone.choices(
        builtInName: "MacBook", builtInID: "mac", systemID: "mac", other: [("one", "Sony"), ("two", "Sony")])
    let selection = try #require(inputs.last?.id)
    #expect(try Microphone.selectedID(selection, options: inputs.reversed()) == "two")
}

@Test func unpluggedEarPodsPreferMacBookOverBluetoothAndReturnOnReconnect() throws {
    let selection = "device:earpods"
    let disconnected = Microphone.choices(
        builtInName: "MacBook", builtInID: "mac", systemID: "sony", other: [("sony", "Sony")])
    let fallback = try #require(Microphone.resolvedOption(selection, options: disconnected))
    #expect(fallback.id == selection)
    #expect(fallback.name == "MacBook (fallback)")
    #expect(try Microphone.selectedID(selection, options: disconnected) == "mac")
    let connected = Microphone.choices(
        builtInName: "MacBook", builtInID: "mac", systemID: "sony",
        other: [("sony", "Sony"), ("earpods", "EarPods")])
    #expect(try Microphone.selectedID(selection, options: connected) == "earpods")
    #expect(Microphone.resolvedOption(selection, options: connected)?.name == "EarPods")
}

@Test func missingBuiltInUsesVisibleSystemFallback() throws {
    let inputs = Microphone.choices(
        builtInName: nil, builtInID: nil, systemID: "usb", other: [("usb", "USB")])
    #expect(inputs.first?.name.contains("system default") == true)
    #expect(try Microphone.selectedID(nil, options: inputs) == "usb")
    #expect(try Microphone.selectedID("device:earpods", options: inputs) == "usb")
    let empty = Microphone.choices(builtInName: nil, builtInID: nil, systemID: nil, other: [])
    #expect(throws: DictationError.self) { try Microphone.selectedID(nil, options: empty) }
    #expect(throws: DictationError.self) { try Microphone.selectedID("device:earpods", options: empty) }
}
