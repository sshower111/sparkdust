import AVFoundation
import CoreAudio
import IdeaCore
import Speech

/// The language ideas are spoken in. Version one is English only.
enum SpokenLanguage {
    static let locale = Locale(identifier: "en_US")
}

/// Listens to the microphone and turns speech into text, all on the phone.
/// Audio is never written to disk.
@MainActor
final class SpeechRecorder {
    enum Failure: LocalizedError {
        case microphoneDenied, noMicrophone, languageUnavailable, modelNotDownloaded

        var errorDescription: String? {
            switch self {
            case .microphoneDenied: "Turn on the microphone for \(appName) in Settings, then try again."
            case .noMicrophone: "No microphone is available right now. Another app or a call may be using it."
            case .languageUnavailable: "This iPhone can't turn English speech into text."
            case .modelNotDownloaded: "The speech model isn't on this iPhone yet. Connect to the internet once, then try again."
            }
        }
    }

    var onChange: ((Transcript) -> Void)?
    /// How loud the voice is right now, from 0 to 1.
    var onLevel: ((Double) -> Void)?
    /// A call, Siri or an error ended the recording. What was said so far is still there.
    var onCutOff: (((any Error)?) -> Void)?

    private let engine = AVAudioEngine()
    private var transcript = Transcript()
    private var microphone: AsyncStream<AudioChunk>.Continuation?
    private let levels = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
    private var transcription: Task<Void, Never>?
    private var watchers: [Task<Void, Never>] = []

    init() {
        Task { [weak self, stream = levels.stream] in
            for await level in stream { self?.onLevel?(level) }
        }
    }

    /// Downloads the speech model ahead of time so the first recording starts at once.
    static func prepareModel() async throws {
        try await Listener.make(for: SpokenLanguage.locale).installModelIfNeeded()
    }

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
        let listener = try await Listener.make(for: SpokenLanguage.locale)
        try await listener.installModelIfNeeded()

        transcript = Transcript()
        let (chunks, microphone) = AsyncStream.makeStream(of: AudioChunk.self)
        self.microphone = microphone
        do {
            try startMicrophone()
        } catch {
            microphone.finish()
            stopMicrophone()
            throw error
        }

        // The microphone is already running. Audio queues up while the engine gets ready,
        // so the first words aren't lost.
        transcription = Task { [weak self] in
            do {
                try await Self.transcribe(chunks, with: listener) { [weak self] words, isFinal in
                    guard let self else { return }
                    transcript.add(words, isFinal: isFinal)
                    onChange?(transcript)
                }
            } catch {
                self?.onCutOff?(error)
            }
        }
        watchForInterruptions()
    }

    /// Stops listening, waits for the last words and returns everything that was said.
    func stop() async -> String {
        watchers.forEach { $0.cancel() }
        watchers = []
        stopMicrophone()
        microphone?.finish()
        microphone = nil
        await transcription?.value
        transcription = nil
        return transcript.text
    }

    // MARK: - Microphone

    private func startMicrophone() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        try session.setActive(true)
        try connectMicrophone()
    }

    private func connectMicrophone() throws {
        guard let microphone else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(into: microphone, levels: levels.continuation))
        engine.prepare()
        try engine.start()
    }

    private func stopMicrophone() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Runs on the audio thread, so it must stay free of main-actor state.
    private nonisolated static func tap(
        into microphone: AsyncStream<AudioChunk>.Continuation,
        levels: AsyncStream<Double>.Continuation
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let chunk = AudioChunk(copying: buffer) else { return }
            microphone.yield(chunk)
            levels.yield(chunk.level)
        }
    }

    private func watchForInterruptions() {
        let center = NotificationCenter.default
        watchers = [
            Task { [weak self] in
                let began = AVAudioSession.InterruptionType.began.rawValue
                let types = center.notifications(named: AVAudioSession.interruptionNotification)
                    .compactMap { $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt }
                for await type in types where type == began { self?.onCutOff?(nil) }
            },
            // Plugging in or connecting headphones stops the engine. Pick up with the new microphone.
            Task { [weak self] in
                for await _ in center.notifications(named: .AVAudioEngineConfigurationChange).map({ _ in () }) {
                    do { try self?.connectMicrophone() } catch { self?.onCutOff?(error) }
                }
            },
        ]
    }

    // MARK: - Speech to text

    private nonisolated static func transcribe(
        _ chunks: AsyncStream<AudioChunk>,
        with listener: Listener,
        report: @escaping @MainActor @Sendable (String, Bool) -> Void
    ) async throws {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [listener.module]) else {
            throw Failure.languageUnavailable
        }
        let analyzer = SpeechAnalyzer(modules: [listener.module])
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let reading = Task { try await listener.readResults(report) }
        do {
            try await analyzer.start(inputSequence: inputs)
            let converter = AudioConverter(output: format)
            for await chunk in chunks {
                feed.yield(AnalyzerInput(buffer: try converter.convert(chunk.buffer)))
            }
            feed.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await reading.value
        } catch {
            feed.finish()
            reading.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}

/// Apple's newer speech engine, or the dictation one on devices that don't have it.
private enum Listener: Sendable {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    static func make(for locale: Locale) async throws -> Listener {
        if SpeechTranscriber.isAvailable,
           let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            return .speech(SpeechTranscriber(locale: match, preset: .progressiveTranscription))
        }
        if let match = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            return .dictation(DictationTranscriber(locale: match, preset: .progressiveLongDictation))
        }
        throw SpeechRecorder.Failure.languageUnavailable
    }

    var module: any SpeechModule {
        switch self {
        case .speech(let transcriber): transcriber
        case .dictation(let transcriber): transcriber
        }
    }

    func installModelIfNeeded() async throws {
        guard await AssetInventory.status(forModules: [module]) != .installed else { return }
        do {
            try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
        } catch {
            throw SpeechRecorder.Failure.modelNotDownloaded
        }
    }

    func readResults(_ report: @MainActor @Sendable (String, Bool) -> Void) async throws {
        switch self {
        case .speech(let transcriber):
            for try await result in transcriber.results {
                await report(String(result.text.characters), result.isFinal)
            }
        case .dictation(let transcriber):
            for try await result in transcriber.results {
                await report(String(result.text.characters), result.isFinal)
            }
        }
    }
}

/// A private copy of one slice of microphone audio. The audio system reuses its own buffers,
/// so they can't be handed to another thread. Nothing changes the copy, which makes it safe to send.
private struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer

    init?(copying source: AVAudioPCMBuffer) {
        guard source.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength)
        else { return nil }
        copy.frameLength = source.frameLength
        let from = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (input, output) in zip(from, to) {
            guard let bytes = input.mData, let target = output.mData else { return nil }
            memcpy(target, bytes, Int(min(input.mDataByteSize, output.mDataByteSize)))
        }
        buffer = copy
    }

    /// Loudness from 0 to 1, where quiet rooms sit near 0 and normal speech fills most of the range.
    var level: Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index * buffer.stride] * samples[index * buffer.stride] }
        let decibels = 10 * log10(Double(sum) / Double(buffer.frameLength) + 1e-10)
        return min(max((decibels + 50) / 35, 0), 1)
    }
}

/// Converts microphone audio to the format the speech engine wants.
private final class AudioConverter {
    private let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(output: AVAudioFormat) { self.output = output }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard buffer.format != output else { return buffer }
        // The microphone can change mid-recording, for example when headphones connect.
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: output)
            converter?.primeMethod = .none
        }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
            throw SpeechRecorder.Failure.noMicrophone
        }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var failure: NSError?
        converter.convert(to: result, error: &failure) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        if let failure { throw failure }
        return result
    }
}
