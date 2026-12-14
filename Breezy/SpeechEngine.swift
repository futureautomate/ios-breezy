import AVFoundation
import Speech

/// Receives mic buffers on the audio thread: feeds the recogniser and measures loudness.
final class TapSink: @unchecked Sendable {
    private let lock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?
    var onLevel: (@Sendable (Float) -> Void)?

    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return _request }
        set { lock.lock(); _request = newValue; lock.unlock() }
    }

    func handle(_ buffer: AVAudioPCMBuffer) {
        request?.append(buffer)
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 0.000_01))   // ≈ -100…0 dB
        onLevel?(max(0, min(1, (db + 55) / 33)))  // -55 dB → 0, about -22 dB → 1 (measurement mode is quiet)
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

    private let audio = AVAudioEngine()
    private let sink = TapSink()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var restartTimer: Timer?
    private var failures: [Date] = []
    private var lastLoudAt: Date?

    func start(localeID: String) async {
        guard !running else { return }
        status = "Asking for the mic…"
        guard await AVAudioApplication.requestRecordPermission() else {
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

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            sink.onLevel = { @Sendable [weak self] v in
                Task { @MainActor in self?.push(level: v) }
            }
            let input = audio.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            let sink = self.sink
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in sink.handle(buffer) }
            audio.prepare()
            try audio.start()
        } catch {
            status = "Couldn't start the mic (\(error.localizedDescription))."
            return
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
        if audio.isRunning { audio.stop() }
        audio.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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
