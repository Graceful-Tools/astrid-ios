#if os(iOS) || os(macOS)
import AVFoundation
import Combine
import Speech

/// Listens through the microphone and transcribes on the device for voice add-task (ADEV-745).
///
/// Apple's SpeechAnalyzer with a progressive SpeechTranscriber (iOS 26): the words appear while
/// the person speaks, and the audio never leaves the phone. If the language's model is not on the
/// device yet, the OS fetches it on the first tap (it is the system's asset, not the app's). On
/// iOS before 26 `isSupported` is false and the mic never shows. The Mac uses the same recorder on
/// macOS 26 (ADEV-796), minus the iOS audio session. The rules — when the mic shows, how the words
/// join the field — are in `VoiceAdd` / `VoiceTranscript`.
@MainActor
final class VoiceAddRecorder: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// Asking for the microphone, or the OS is installing the language model.
        case preparing
        case listening
    }

    enum Failure: Error, Equatable {
        case microphoneDenied
        case unavailable
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = VoiceTranscript()

    /// A `VoiceAddSession` while listening; typed loosely because that class is iOS 26 only.
    private var session: AnyObject?

    /// Whether this device can transcribe on device at all.
    static var isSupported: Bool {
        #if DEBUG
        if UITestSession.showsMic(arguments: ProcessInfo.processInfo.arguments) { return true }
        #endif
        if #available(iOS 26, macOS 26, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    /// Starts listening. Throws `Failure` when the microphone is refused or speech is unavailable
    /// for this language; the recorder is back to idle either way.
    func start() async throws {
        guard phase == .idle else { return }
        guard #available(iOS 26, macOS 26, *) else { throw Failure.unavailable }
        phase = .preparing
        transcript = VoiceTranscript()
        let session = VoiceAddSession { [weak self] text, isFinal in
            self?.transcript.apply(text, isFinal: isFinal)
        }
        do {
            guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
            try await session.start()
            self.session = session
            phase = .listening
        } catch {
            await session.cancel()
            phase = .idle
            if let failure = error as? Failure { throw failure }
            AppLog.debug("🎙️ [VoiceAdd] could not start: \(error)")
            throw Failure.unavailable
        }
    }

    /// Stops listening and returns what was said.
    func stop() async -> String {
        guard phase == .listening else { return transcript.text }
        if #available(iOS 26, macOS 26, *), let session = session as? VoiceAddSession {
            await session.finish()
        }
        session = nil
        phase = .idle
        return transcript.text
    }
}

/// One dictation: the audio engine, the analyzer and the results loop.
@available(iOS 26, macOS 26, *)
@MainActor
private final class VoiceAddSession {
    private let onResult: (String, Bool) -> Void
    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: _Concurrency.Task<Void, Never>?

    init(onResult: @escaping (String, Bool) -> Void) {
        self.onResult = onResult
    }

    func start() async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
            throw VoiceAddRecorder.Failure.unavailable
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await install.downloadAndInstall()
        }

        #if os(iOS)
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audio.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let engine = AVAudioEngine()
        self.engine = engine
        let micFormat = engine.inputNode.outputFormat(forBus: 0)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber], considering: micFormat) else { throw VoiceAddRecorder.Failure.unavailable }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        self.input = input
        try await analyzer.prepareToAnalyze(in: format)

        let onResult = onResult
        results = _Concurrency.Task {
            do {
                for try await result in transcriber.results {
                    onResult(String(result.text.characters), result.isFinal)
                }
            } catch {
                AppLog.debug("🎙️ [VoiceAdd] results ended: \(error)")
            }
        }
        try await analyzer.start(inputSequence: stream)
        Self.feed(engine.inputNode, from: micFormat, to: format, into: input)
        engine.prepare()
        try engine.start()
    }

    /// Stops the microphone and waits for the last words to settle.
    func finish() async {
        stopAudio()
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
        } catch {
            AppLog.debug("🎙️ [VoiceAdd] finalize failed: \(error)")
        }
        await results?.value
        release()
    }

    func cancel() async {
        stopAudio()
        if let analyzer { await analyzer.cancelAndFinishNow() }
        results?.cancel()
        release()
    }

    private func stopAudio() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        input?.finish()
    }

    private func release() {
        engine = nil
        analyzer = nil
        input = nil
        results = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// The tap runs on the audio thread, so it is built outside the main actor: a closure formed
    /// in this class would inherit main-actor isolation and trap when the audio thread calls it.
    private nonisolated static func feed(_ node: AVAudioInputNode, from micFormat: AVAudioFormat,
                                         to format: AVAudioFormat,
                                         into input: AsyncStream<AnalyzerInput>.Continuation) {
        let converter = micFormat == format ? nil : AVAudioConverter(from: micFormat, to: format)
        converter?.primeMethod = .none
        node.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buffer, _ in
            guard let converted = convert(buffer, with: converter, to: format) else { return }
            input.yield(AnalyzerInput(buffer: converted))
        }
    }

    private nonisolated static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter?,
                                            to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? output : nil
    }
}
#endif
