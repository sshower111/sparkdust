import AVFoundation

/// Keeps what is being said in a file on the phone, until the Mac has written it up.
/// It is plain 16-bit mono sound without a header, so it is complete at every moment, even after a crash.
public final class RecordingWriter {
    static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    private var url: URL
    private var file: FileHandle?
    private let converter = AudioConverter(output: format)

    public init(to url: URL) {
        self.url = url
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return }
        file = try? FileHandle(forWritingTo: url)
        // Someone's voice doesn't belong in a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? self.url.setResourceValues(values)
    }

    /// A recording with a gap is worse than none. Without one, the words the phone heard are used.
    public func add(_ buffer: AVAudioPCMBuffer) {
        guard let file else { return }
        do {
            let sound = try converter.convert(buffer).audioBufferList.pointee.mBuffers
            guard let bytes = sound.mData else { return }
            try file.write(contentsOf: Data(bytes: bytes, count: Int(sound.mDataByteSize)))
        } catch {
            self.file = nil
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// Converts microphone audio to the format a speech engine wants.
public final class AudioConverter {
    public struct Failure: LocalizedError {
        public var errorDescription: String? { "The sound from the microphone couldn't be used." }
    }

    private let output: AVAudioFormat
    private var converter: AVAudioConverter?

    public init(output: AVAudioFormat) { self.output = output }

    public func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard buffer.format != output else { return buffer }
        // The microphone can change mid-recording, for example when headphones connect.
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: output)
            converter?.primeMethod = .none
        }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { throw Failure() }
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
