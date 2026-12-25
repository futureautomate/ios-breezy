import SwiftUI
import UIKit

@MainActor
final class PrompterModel: ObservableObject {
    enum Mode { case idle, rehearsing, recording }
    enum Language: String, CaseIterable, Identifiable {
        case english, hindi
        var id: String { rawValue }
        var localeID: String { self == .english ? "en-US" : "hi-IN" }
        var chip: String { self == .english ? "EN" : "हिं" }
    }

    @Published private(set) var follower: ScriptFollower
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var expanded = false
    @Published private(set) var lost = false
    @Published private(set) var rippleCount = 0
    /// 3·2·1 shown in the strip while the recogniser warms up (hides the slow first words).
    @Published private(set) var countdown: Int?
    /// Seconds from "go" to the first words the recogniser returned (prototype diagnostic).
    @Published private(set) var firstWordDelay: Double?
    private var goAt: Date?
    private var starting = false
    @Published var language: Language {
        didSet { guard language != oldValue else { return }; loadScript() }
    }
    @Published var scriptText: String

    let speech = SpeechEngine()
    let camera = CaptureEngine()

    /// The take just recorded, shown in the review sheet.
    @Published var review: Take?

    private var lastAdvance = Date()
    private var tick: Timer?
    private var demoTicks = 0
    @Published private(set) var fakeLevel: Float = 0

    init() {
        let lang: Language = LaunchOptions.hindi ? .hindi : .english
        language = lang
        let text = UserDefaults.standard.string(forKey: "script.\(lang.rawValue)")
            ?? (lang == .english ? SampleScript.english : SampleScript.hindi)
        scriptText = text
        follower = ScriptFollower(script: text)
        speech.onWords = { [weak self] words in self?.heard(words) }
        let sink = speech.sink
        camera.onAudio = { @Sendable sample, db in sink.handle(sample, db: db) }
        if LaunchOptions.review {
            review = Take(url: URL(fileURLWithPath: "/tmp/demo.mov"), photos: .saved)
        }

        if LaunchOptions.demo { startDemo() }
    }

    var isLive: Bool { mode != .idle }
    var level: Float { LaunchOptions.demo ? fakeLevel : speech.level }

    // MARK: actions

    func toggleRehearse() {
        if isLive || starting { stop() } else { Task { await begin(recording: false) } }
    }

    func toggleRecord() {
        if mode == .recording {
            Task { await finishTake(keepListening: true) }
            return
        }
        if isLive { startTake(); return }   // already rehearsing: record straight away
        guard !starting else { return }
        Task { await begin(recording: true) }
    }

    private func startTake() {
        guard camera.state == .running else { return }
        camera.startRecording()
        mode = .recording
        rippleCount += 1
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Stops the file, then shows the review sheet and (if on) adds it to Photos.
    private func finishTake(keepListening: Bool) async {
        guard camera.isRecording else { return }
        if mode == .recording { mode = keepListening && speech.running ? .rehearsing : .idle }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard let url = await camera.stopRecording() else { return }
        review = Take(url: url)
        if camera.settings.autoSaveToPhotos { await saveReviewToPhotos() }
    }

    func saveReviewToPhotos() async {
        guard let take = review, take.photos != .saving, take.photos != .saved else { return }
        review?.photos = .saving
        let result = await TakeStore.saveToPhotos(take.url)
        guard review?.id == take.id else { return }
        switch result {
        case .saved: review?.photos = .saved
        case .denied: review?.photos = .denied
        case .failed(let m): review?.photos = .failed(m)
        }
    }

    /// Removes Breezy's own copy. A copy already in Photos stays there.
    func deleteReview() {
        if let take = review { try? FileManager.default.removeItem(at: take.url) }
        review = nil
    }

    /// Grow the strip, count 3·2·1 while the mic and recogniser start, then go.
    private func begin(recording: Bool) async {
        starting = true
        defer { starting = false }
        await camera.start()   // owns the mic; no-op when already running
        withAnimation(.spring(response: 0.5, dampingFraction: 1)) { expanded = true; countdown = 3 }
        async let micReady: Void = speech.start(localeID: language.localeID, micAvailable: camera.micAvailable)
        for n in [3, 2, 1] {
            withAnimation(.easeOut(duration: 0.2)) { countdown = n }
            try? await Task.sleep(for: .milliseconds(800))
            if !starting { break }   // Stop tapped during the countdown
        }
        await micReady
        if !starting { speech.stop(); return }
        withAnimation(.easeOut(duration: 0.2)) { countdown = nil }
        guard speech.running else {
            withAnimation(.spring(response: 0.5, dampingFraction: 1)) { expanded = false }
            return
        }
        if follower.isFinished { follower.reset() }
        mode = .rehearsing
        goAt = Date()
        firstWordDelay = nil
        lastAdvance = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        if recording { startTake() } else { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        startLostWatch()
    }

    func stop() {
        if camera.isRecording { Task { await finishTake(keepListening: false) } }
        starting = false
        countdown = nil
        speech.stop()
        tick?.invalidate(); tick = nil
        mode = .idle
        lost = false
        UIApplication.shared.isIdleTimerDisabled = false
        withAnimation(.spring(response: 0.5, dampingFraction: 1)) { expanded = false }
    }

    func reset() {
        follower.reset()
        lastAdvance = Date()
        lost = false
    }

    func jump(to index: Int) {
        withAnimation(.spring(response: 0.35, dampingFraction: 1)) { follower.jump(to: index) }
        lastAdvance = Date()
        lost = false
    }

    func saveScript(_ text: String) {
        scriptText = text
        UserDefaults.standard.set(text, forKey: "script.\(language.rawValue)")
        follower = ScriptFollower(script: text)
    }

    func restoreSample() {
        UserDefaults.standard.removeObject(forKey: "script.\(language.rawValue)")
        loadScript()
    }

    /// The camera is on for as long as this screen is showing, so framing and light can be set before recording.
    func screenAppeared() {
        guard !LaunchOptions.demo else { return }
        Task { await camera.start() }
    }

    /// Leaving the app finishes and keeps the take; nothing is lost.
    func screenDisappeared() {
        Task {
            if camera.isRecording { await finishTake(keepListening: false) }
            stop()
            camera.stop()
        }
    }

    // MARK: internals

    private func loadScript() {
        if isLive { stop() }
        let text = UserDefaults.standard.string(forKey: "script.\(language.rawValue)")
            ?? (language == .english ? SampleScript.english : SampleScript.hindi)
        scriptText = text
        follower = ScriptFollower(script: text)
    }

    private func heard(_ words: [String]) {
        if firstWordDelay == nil, let goAt { firstWordDelay = Date().timeIntervalSince(goAt) }
        var f = follower
        if f.ingest(words) {
            withAnimation(.spring(response: 0.35, dampingFraction: 1)) { follower = f }
            lastAdvance = Date()
            if lost { withAnimation(.easeOut(duration: 0.25)) { lost = false } }
            if f.isFinished { finished() }
        }
    }

    /// End of script: a rehearsal closes itself; a recording never stops on its own (the person may add a closing line).
    private func finished() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        guard mode == .rehearsing else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if mode == .rehearsing && follower.isFinished { stop() }
        }
    }

    /// "Lost you": the person is clearly talking but the script hasn't moved for a few seconds.
    private func startLostWatch() {
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isLive, !self.follower.isFinished else { return }
                let talking = self.speech.level > 0.3
                let stuck = Date().timeIntervalSince(self.lastAdvance) > 3.5
                let nowLost = talking && stuck
                if nowLost != self.lost { withAnimation(.easeOut(duration: 0.25)) { self.lost = nowLost } }
            }
        }
    }

    // MARK: demo (CI screenshots; no mic/camera)

    private func startDemo() {
        mode = LaunchOptions.record ? .recording : .rehearsing
        lost = LaunchOptions.lost
        expanded = !(LaunchOptions.collapsed || LaunchOptions.autogrow)
        if LaunchOptions.collapsed { mode = .idle; return }
        if LaunchOptions.countdown { countdown = 2 }
        if LaunchOptions.finished { follower.jump(to: follower.words.count); firstWordDelay = 0.9; return }
        follower.jump(to: 14)
        if LaunchOptions.autogrow {
            follower.jump(to: 0)
            Task {
                try? await Task.sleep(for: .seconds(1))
                withAnimation(.spring(response: 0.5, dampingFraction: 1)) { expanded = true }
                if LaunchOptions.record { rippleCount += 1 }
            }
        }
        if LaunchOptions.record && !LaunchOptions.autogrow { rippleCount += 1 }
        tick = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.demoTicks += 1
                let t = Double(self.demoTicks) * 0.08
                let speaking = 0.55 + 0.3 * sin(t * 7.3) * sin(t * 2.1)
                self.fakeLevel = Float(self.lost ? 0.6 : max(0, speaking))
                if LaunchOptions.autogrow, !self.lost, self.demoTicks % 4 == 0, t > 1.6, !self.follower.isFinished {
                    withAnimation(.spring(response: 0.35, dampingFraction: 1)) {
                        self.follower.jump(to: self.follower.cursor + 1)
                    }
                }
            }
        }
    }
}

struct Take: Identifiable {
    enum Photos: Equatable { case notSaved, saving, saved, denied, failed(String) }
    let id = UUID()
    let url: URL
    var photos: Photos = .notSaved
}
