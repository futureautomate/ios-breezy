import AVFoundation
import Speech

/// Receives mic buffers from the capture session's queue: feeds the recogniser and measures loudness.
final class TapSink: @unchecked Sendable {
    private let lock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?
    var onLevel: (@Sendable (Float) -> Void)?

    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return _request }
        set { lock.lock(); _request = newValue; lock.unlock() }
    }

    /// `db` is the capture connection's average power (about -60 quiet room … -10 loud speech).
    func handle(_ sample: CMSampleBuffer, db: Float) {
        request?.appendAudioSampleBuffer(sample)
        onLevel?(max(0, min(1, (db + 50) / 32)))   // -50 dB → 0, -18 dB → 1
    }
}

/// Mic + SFSpeechRecognizer. Publishes a smoothed mic level and the words heard so far.
/// Prototype note: SpeechAnalyzer (iOS 26) is the next thing to try; this uses SFSpeechRecognizer so it runs on iOS 17+.
@MainActor
final class SpeechEngine: ObservableObject {
    @Published private(set) var level: Float = 0
    @Published private(set) var running = false
    @Published private(set) var status = ""
    @Published private(set) var onDevice = false
    @Published private(set) var heardCount = 0

    var onWords: (([String]) -> Void)?

    nonisolated let sink = TapSink()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var restartTimer: Timer?
    private var failures: [Date] = []
    private var lastLoudAt: Date?

    /// Mic audio arrives through `sink` from the capture session (it owns the mic for recording too).
    func start(localeID: String, micAvailable: Bool) async {
        guard !running else { return }
        guard micAvailable else {
            status = "Microphone is off. Turn it on in Settings › Breezy."
            return
        }
        let speechOK = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speechOK else {
            status = "Speech recognition is off. Turn it on in Settings › Breezy."
            return
        }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: localeID)), rec.isAvailable else {
            status = "Speech for \(localeID) isn't available on this iPhone."
            return
        }
        recognizer = rec
        onDevice = rec.supportsOnDeviceRecognition
        sink.onLevel = { @Sendable [weak self] v in
            Task { @MainActor in self?.push(level: v) }
        }
        running = true
        failures = []
        status = onDevice ? "Listening · on-device" : "Listening · needs internet for \(localeID)"
        beginTask()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.beginTask() }   // recogniser tasks end after ~1 min
        }
    }

    func stop() {
        restartTimer?.invalidate(); restartTimer = nil
        task?.cancel(); task = nil
        sink.request?.endAudio(); sink.request = nil
        sink.onLevel = nil
        running = false
        level = 0
        status = ""
    }

    private func push(level v: Float) {
        guard running else { return }
        level = level * 0.75 + v * 0.25
        if v > 0.45 { lastLoudAt = Date() }
    }

    private func beginTask() {
        guard running, let recognizer else { return }
        task?.cancel()
        sink.request?.endAudio()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = onDevice
        req.taskHint = .dictation
        req.addsPunctuation = false
        sink.request = req
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let words = result?.bestTranscription.segments.map(\.substring)
            let final = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.running else { return }
                if let words, !words.isEmpty {
                    self.heardCount = words.count
                    self.onWords?(words)
                }
                if final || failed { self.restartSoon(failed: failed) }
            }
        }
    }

    private func restartSoon(failed: Bool) {
        if failed {
            let now = Date()
            failures = failures.filter { now.timeIntervalSince($0) < 5 } + [now]
            if failures.count > 6 {
                status = "Speech stopped responding. Tap Stop, then Rehearse again."
                return
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.beginTask()
        }
    }
}

/// Prototype check: can Apple's newer SpeechAnalyzer (iOS 26+) do Hindi on the iPhone itself?
enum SpeechSupport {
    static func hindiInfo() async -> String {
        if #available(iOS 26.0, *) {
            func hasHindi(_ list: [Locale]) -> Bool {
                list.contains { $0.identifier(.bcp47).lowercased().hasPrefix("hi") }
            }
            let transcriber = await SpeechTranscriber.supportedLocales
            let installed = await SpeechTranscriber.installedLocales
            let dictation = await DictationTranscriber.supportedLocales
            return "Transcriber \(hasHindi(transcriber) ? "yes" : "no")"
                + (hasHindi(installed) ? " (installed)" : "")
                + " · Dictation \(hasHindi(dictation) ? "yes" : "no")"
        }
        return "needs iOS 26"
    }
}
