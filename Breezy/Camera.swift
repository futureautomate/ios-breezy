import AVFoundation
import Photos
import SwiftUI
import UIKit

/// What the person picks in Camera settings. Stored as JSON in UserDefaults.
struct CameraSettings: Codable, Equatable {
    enum Position: String, Codable, CaseIterable { case front, back }
    enum Resolution: String, Codable, CaseIterable { case uhd4K, hd1080 }
    enum Stabilization: String, Codable, CaseIterable { case off, standard, cinematic }

    var position: Position = .front
    var resolution: Resolution = .uhd4K
    var fps: Int = 30
    var stabilization: Stabilization = .standard
    var mirrorFront = false          // saved video reads like the real world (text not backwards)
    var autoSaveToPhotos = true

    static let key = "camera.settings"
    static func load() -> CameraSettings {
        guard let d = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(CameraSettings.self, from: d) else { return CameraSettings() }
        return s
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) }
    }
}

/// One capture session owns the camera AND the microphone. Its audio feeds both the video file and voice-follow,
/// so recording and listening never fight over the mic.
final class CaptureEngine: NSObject, ObservableObject {
    enum State { case off, running, denied, unavailable }

    @Published private(set) var state: State = .off
    @Published private(set) var micAvailable = false
    @Published private(set) var isRecording = false
    @Published private(set) var recordingStart: Date?
    @Published private(set) var activeLabel = ""                       // "4K · 30"
    @Published private(set) var supported: [CameraSettings.Resolution: [Int]] = [:]
    @Published private(set) var lastError: String?
    @Published private(set) var settings = CameraSettings.load()

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "breezy.session")
    private let dataQueue = DispatchQueue(label: "breezy.data")
    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var configured = false

    /// Called on the capture queue with every mic buffer and its loudness in dB.
    var onAudio: ((CMSampleBuffer, Float) -> Void)?

    // Writer state: only touched on dataQueue.
    private var wantRecord = false
    private var writer: AVAssetWriter?
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var writing = false
    private var fileURL: URL?

    // MARK: lifecycle

    @MainActor
    func start() async {
        guard state != .running else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        micAvailable = mic
        let ok: Bool = await withCheckedContinuation { c in
            sessionQueue.async { c.resume(returning: self.configureAndRun(mic: mic)) }
        }
        state = ok ? .running : .unavailable
    }

    @MainActor
    func stop() {
        guard state == .running, !isRecording else { return }
        sessionQueue.async { [session] in session.stopRunning() }
        state = .off
    }

    @MainActor
    func update(_ new: CameraSettings) {
        guard !isRecording else { return }
        settings = new
        new.save()
        sessionQueue.async { _ = self.applyCamera() }
    }

    private func configureAndRun(mic: Bool) -> Bool {
        if !configured {
            session.automaticallyConfiguresApplicationAudioSession = false
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetooth])
            try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try? audio.setActive(true)

            session.beginConfiguration()
            if mic, let dev = AVCaptureDevice.default(for: .audio),
               let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) {
                session.addInput(input)
            }
            videoOut.alwaysDiscardsLateVideoFrames = true
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            videoOut.setSampleBufferDelegate(self, queue: dataQueue)
            audioOut.setSampleBufferDelegate(self, queue: dataQueue)
            if session.canAddOutput(videoOut) { session.addOutput(videoOut) }
            if session.canAddOutput(audioOut) { session.addOutput(audioOut) }
            session.commitConfiguration()
            configured = true
        }
        guard applyCamera() else { return false }
        if !session.isRunning { session.startRunning() }
        return true
    }

    /// Picks the camera, the best matching format, frame rate, stabilisation, portrait rotation and mirroring.
    private func applyCamera() -> Bool {
        let s = settings
        let position: AVCaptureDevice.Position = s.position == .front ? .front : .back
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else { return false }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if videoInput?.device != dev {
            if let old = videoInput { session.removeInput(old) }
            guard let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { return false }
            session.addInput(input)
            videoInput = input
        }

        var sup: [CameraSettings.Resolution: [Int]] = [:]
        for r in CameraSettings.Resolution.allCases {
            sup[r] = [24, 30, 60].filter { Self.format(dev, r, $0) != nil }
        }
        // Fall back to the nearest thing this camera can do.
        var res = s.resolution, fps = s.fps
        if sup[res]?.contains(fps) != true {
            if let f = sup[res]?.last(where: { $0 <= fps }) ?? sup[res]?.first { fps = f }
            else { res = .hd1080; fps = sup[.hd1080]?.last(where: { $0 <= fps }) ?? 30 }
        }
        if let fmt = Self.format(dev, res, fps), (try? dev.lockForConfiguration()) != nil {
            dev.activeFormat = fmt
            let d = CMTime(value: 1, timescale: CMTimeScale(fps))
            dev.activeVideoMinFrameDuration = d
            dev.activeVideoMaxFrameDuration = d
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            if dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { dev.whiteBalanceMode = .continuousAutoWhiteBalance }
            dev.unlockForConfiguration()
        }

        if let conn = videoOut.connection(with: .video) {
            if conn.isVideoRotationAngleSupported(90) { conn.videoRotationAngle = 90 }   // portrait file
            if conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = position == .front && s.mirrorFront
            }
            if conn.isVideoStabilizationSupported {
                switch s.stabilization {
                case .off: conn.preferredVideoStabilizationMode = .off
                case .standard: conn.preferredVideoStabilizationMode = .standard
                case .cinematic: conn.preferredVideoStabilizationMode = .cinematic
                }
            }
        }

        let label = "\(res == .uhd4K ? "4K" : "HD") · \(fps)"
        DispatchQueue.main.async {
            self.supported = sup
            self.activeLabel = label
        }
        return true
    }

    /// 16:9 8-bit format at the asked size that can run at `fps`. 10-bit HDR formats are skipped on purpose (SDR files play everywhere).
    static func format(_ dev: AVCaptureDevice, _ r: CameraSettings.Resolution, _ fps: Int) -> AVCaptureDevice.Format? {
        let width: Int32 = r == .uhd4K ? 3840 : 1920
        let candidates = dev.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            let eightBit = sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            let rateOK = f.videoSupportedFrameRateRanges.contains {
                $0.maxFrameRate >= Double(fps) - 0.01 && $0.minFrameRate <= Double(fps) + 0.01
            }
            return d.width == width && d.height == width * 9 / 16 && eightBit && rateOK
        }
        return candidates.first(where: { !$0.isVideoBinned }) ?? candidates.first
    }

    // MARK: recording

    @MainActor
    func startRecording() {
        guard state == .running, !isRecording else { return }
        let url = TakeStore.newURL()
        isRecording = true
        recordingStart = Date()
        lastError = nil
        dataQueue.async {
            self.fileURL = url
            self.writer = nil
            self.writing = false
            self.wantRecord = true
        }
    }

    /// Finishes the file. Returns its URL, or nil if nothing usable was written.
    @MainActor
    func stopRecording() async -> URL? {
        guard isRecording else { return nil }
        isRecording = false
        recordingStart = nil
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Finish take")
        defer { UIApplication.shared.endBackgroundTask(bg) }
        let url: URL? = await withCheckedContinuation { c in
            dataQueue.async { self.finishWriting { c.resume(returning: $0) } }
        }
        if url == nil && lastError == nil { lastError = "The take couldn't be saved." }
        return url
    }

    private func finishWriting(_ done: @escaping (URL?) -> Void) {
        wantRecord = false
        guard let w = writer, writing else {
            writer = nil
            done(nil)
            return
        }
        let url = fileURL
        videoIn?.markAsFinished()
        audioIn?.markAsFinished()
        w.finishWriting {
            let ok = w.status == .completed
            self.dataQueue.async {
                self.writer = nil; self.videoIn = nil; self.audioIn = nil; self.writing = false
                done(ok ? url : nil)
            }
        }
    }

    /// Writer is made on the first video frame so the file gets the real (rotated) frame size.
    private func makeWriter(for sample: CMSampleBuffer) {
        guard let url = fileURL, let px = CMSampleBufferGetImageBuffer(sample),
              let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else {
            fail("Couldn't create the video file.")
            return
        }
        var vs: [String: Any] = videoOut.recommendedVideoSettings(forVideoCodecType: .hevc, assetWriterOutputFileType: .mov)
            ?? [AVVideoCodecKey: AVVideoCodecType.hevc]
        vs[AVVideoWidthKey] = CVPixelBufferGetWidth(px)
        vs[AVVideoHeightKey] = CVPixelBufferGetHeight(px)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: vs)
        v.expectsMediaDataInRealTime = true
        guard w.canAdd(v) else { fail("Video format not supported."); return }
        w.add(v)

        if let asettings = audioOut.recommendedAudioSettingsForAssetWriter(writingTo: .mov) as? [String: Any] {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: asettings)
            a.expectsMediaDataInRealTime = true
            if w.canAdd(a) { w.add(a); audioIn = a }
        }
        writer = w
        videoIn = v
    }

    private func fail(_ message: String) {
        wantRecord = false
        writer = nil
        DispatchQueue.main.async { self.lastError = message }
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut {
            let db = connection.audioChannels.first?.averagePowerLevel ?? -160
            onAudio?(sample, db)
            if wantRecord, writing, let a = audioIn, a.isReadyForMoreMediaData { a.append(sample) }
            return
        }
        guard wantRecord else { return }
        if writer == nil { makeWriter(for: sample) }
        guard let w = writer, let v = videoIn else { return }
        if !writing {
            guard w.startWriting() else { fail(w.error?.localizedDescription ?? "Couldn't start writing."); return }
            w.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sample))
            writing = true
        }
        if w.status == .failed { fail(w.error?.localizedDescription ?? "Recording failed."); return }
        if v.isReadyForMoreMediaData { v.append(sample) }
    }
}

/// Takes live in Documents/Takes (visible in the Files app under On My iPhone › Breezy) and can be added to Photos.
enum TakeStore {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func newURL() -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return folder.appendingPathComponent("Breezy \(f.string(from: Date())).mov")
    }

    enum SaveResult: Equatable { case saved, denied, failed(String) }

    static func saveToPhotos(_ url: URL) async -> SaveResult {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return .saved
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
