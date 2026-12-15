import Foundation
import MLXAudioCore
import MLXAudioSTT

guard CommandLine.arguments.count == 3 else { exit(64) }
do {
    let model = try await CohereTranscribe2Model.fromModelDirectory(
        URL(fileURLWithPath: CommandLine.arguments[1]))
    let (_, audio) = try loadAudioArray(
        from: URL(fileURLWithPath: CommandLine.arguments[2]), sampleRate: 16_000)
    let result = try model.generate(
        audio: audio,
        generationParameters: STTGenerateParameters(maxTokens: 1024, temperature: 0, language: "auto"),
        options: CohereTranscribe2Options(transcriptMode: .verbatim, wordTimestamps: false))
    try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(result.text))
} catch {
    FileHandle.standardError.write(Data(String(describing: error).utf8))
    exit(1)
}
