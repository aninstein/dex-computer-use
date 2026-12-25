import AVFoundation
import Speech

// SpeechAnalyzer works entirely on the Mac. It does not request the legacy
// speech permission, which macOS can attribute to the CLI's launching app.
@available(macOS 26, *)
final class LocalDictation: @unchecked Sendable {
    private let module = SpeechTranscriber(locale:Locale(identifier:"zh_CN"),preset:.progressiveTranscription)
    private let input = AsyncStream<AnalyzerInput>.makeStream()
    private let converter: AVAudioConverter

    // Resolve assets before opening the mic. Consecutive turns reuse this format,
    // with separate analyzers so late words cannot leak into the next command.
    static func outputFormat() async throws -> AVAudioFormat {
        let module = SpeechTranscriber(locale:Locale(identifier:"zh_CN"),preset:.progressiveTranscription)
        guard SpeechTranscriber.isAvailable,
              await SpeechTranscriber.installedLocales.contains(where:{$0.identifier == "zh_CN"}),
              let output = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module])
        else {throw Failure("请在系统设置 → 键盘 → 听写中添加普通话，或选择云端听写。")}
        return output
    }

    convenience init(format:AVAudioFormat) async throws {
        let output = try await Self.outputFormat()
        try self.init(format:format,output:output)
    }

    init(format:AVAudioFormat,output:AVAudioFormat) throws {
        guard let converter = AVAudioConverter(from:format,to:output) else {throw Failure("无法转换麦克风的音频格式。")}
        converter.primeMethod = .none
        self.converter = converter
    }

    // Only the serial audio tap writes to the converter. The analyzer owns each output buffer.
    func append(_ buffer:AVAudioPCMBuffer) {
        let format = converter.outputFormat
        let frames = ceil(Double(buffer.frameLength)*format.sampleRate/buffer.format.sampleRate)
        guard let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)+16) else {return}
        var supplied = false
        let status = converter.convert(to:pcm,error:nil) { _, state in
            if supplied {state.pointee = .noDataNow; return nil}
            supplied = true
            state.pointee = .haveData
            return buffer
        }
        if status != .error && pcm.frameLength > 0 { input.continuation.yield(AnalyzerInput(buffer:pcm)) }
    }
    func finish() {input.continuation.finish()}

    func recognize(contextualStrings:[String]=[],partial:@escaping @MainActor (String)->Void) async throws -> String {
        let analyzer = SpeechAnalyzer(modules:[module])
        if !contextualStrings.isEmpty {
            let context=AnalysisContext()
            context.contextualStrings[.general]=Array(contextualStrings.prefix(24))
            // Context is optional. Keep on-device recognition available on
            // systems without support for hints in the installed locale.
            try? await analyzer.setContext(context)
            try Task.checkCancellation()
        }
        return try await withTaskCancellationHandler {
            async let analysis:Void = consume(analyzer)
            var committed = ""
            for try await result in module.results {
                try Task.checkCancellation()
                let value = committed + String(result.text.characters)
                if result.isFinal {committed = value}
                await partial(value)
            }
            try await analysis
            try Task.checkCancellation()
            let text = committed.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty else {throw Failure("没有听清，请再试一次。")}
            return text
        } onCancel: {
            self.finish()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private func consume(_ analyzer:SpeechAnalyzer) async throws {
        do {
            try await analyzer.start(inputSequence:input.stream)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}
