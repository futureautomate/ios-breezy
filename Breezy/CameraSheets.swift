import AVKit
import SwiftUI
import UIKit

/// Camera settings: lens, resolution, frame rate, stabilisation, mirroring, saving.
struct CameraSettingsSheet: View {
    @ObservedObject var camera: CaptureEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let s = camera.settings
        let fpsOptions = camera.supported[s.resolution] ?? [24, 30, 60]
        NavigationStack {
            Form {
                Section {
                    Picker("Camera", selection: binding(\.position)) {
                        Text("Front").tag(CameraSettings.Position.front)
                        Text("Back").tag(CameraSettings.Position.back)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("Front keeps the script next to the lens. Back gives the best image, but you can't read the script while facing it.")
                }

                Section {
                    Picker("Resolution", selection: binding(\.resolution)) {
                        ForEach(CameraSettings.Resolution.allCases, id: \.self) { r in
                            Text(r == .uhd4K ? "4K" : "1080p").tag(r)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker("Frame rate", selection: binding(\.fps)) {
                        ForEach([24, 30, 60], id: \.self) { f in
                            Text("\(f) fps").tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    if !fpsOptions.contains(s.fps) || (camera.supported[s.resolution]?.isEmpty ?? false) {
                        Text("This camera can't do that. Recording at \(camera.activeLabel) instead.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Toggle("HDR (Dolby Vision)", isOn: binding(\.hdr))
                        .disabled(!camera.hdrSupported)
                    Picker("Stabilisation", selection: binding(\.stabilization)) {
                        Text("Auto").tag(CameraSettings.Stabilization.auto)
                        Text("Off").tag(CameraSettings.Stabilization.off)
                        Text("Standard").tag(CameraSettings.Stabilization.standard)
                        Text("Cinematic").tag(CameraSettings.Stabilization.cinematic)
                    }
                    LabeledContent("Recording at", value: "\(camera.activeLabel) · HEVC")
                    LabeledContent("Stabilisation in use", value: camera.stabilizationActive)
                } header: {
                    Text("Quality")
                } footer: {
                    Text("HDR looks best on iPhone screens. If an editing app shows washed-out colours, turn HDR off.")
                }

                Section("Sound") {
                    Toggle("Stereo", isOn: binding(\.stereo))
                    LabeledContent("Recording", value: camera.micAvailable ? (camera.stereoActive ? "Stereo · wind reduction" : "Mono") : "No microphone access")
                }

                Section {
                    Toggle("Mirror front camera video", isOn: binding(\.mirrorFront))
                    Toggle("Save to Photos automatically", isOn: binding(\.autoSaveToPhotos))
                } footer: {
                    Text("Unmirrored is how others see you, so text behind you reads correctly. Every take is also kept in Files › On My iPhone › Breezy › Takes.")
                }
            }
            .disabled(camera.isRecording)
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func binding<V>(_ key: WritableKeyPath<CameraSettings, V>) -> Binding<V> {
        Binding(get: { camera.settings[keyPath: key] },
                set: { v in var s = camera.settings; s[keyPath: key] = v; camera.update(s) })
    }
}

/// Shown after every take: watch it, save it, share it or delete it.
struct TakeReviewSheet: View {
    @ObservedObject var model: PrompterModel
    let take: Take
    @State private var player: AVPlayer?
    @State private var info = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 16) {
            Capsule().fill(Ink.faint).frame(width: 36, height: 5).padding(.top, 8)
            HStack {
                Text("Your take").font(.title3.weight(.bold)).foregroundStyle(Ink.ink)
                Spacer()
                Text(info).font(.footnote.monospacedDigit()).foregroundStyle(Ink.ink3)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black)
                if let player {
                    VideoPlayer(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                } else {
                    Image(systemName: "film").font(.largeTitle).foregroundStyle(Ink.faint)
                }
            }
            .frame(maxHeight: .infinity)

            photosRow

            HStack(spacing: 12) {
                Button(role: .destructive) { model.deleteReview() } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.headline).frame(maxWidth: .infinity).frame(height: 52)
                        .foregroundStyle(Ink.red).background(Capsule().fill(Ink.control))
                }
                ShareLink(item: take.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.headline).frame(maxWidth: .infinity).frame(height: 52)
                        .foregroundStyle(Ink.ink).background(Capsule().fill(Ink.control))
                }
                Button { model.review = nil } label: {
                    Text("Done").font(.headline).frame(maxWidth: .infinity).frame(height: 52)
                        .foregroundStyle(Ink.page).background(Capsule().fill(Ink.ink))
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
        .background(Ink.page.ignoresSafeArea())
        .task(id: take.id) { await load() }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder private var photosRow: some View {
        let state = model.review?.photos ?? take.photos
        HStack(spacing: 10) {
            switch state {
            case .saved:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.mint)
                Text("Saved to Photos").foregroundStyle(Ink.ink)
            case .saving:
                ProgressView().tint(Ink.ink2)
                Text("Saving to Photos…").foregroundStyle(Ink.ink2)
            case .denied:
                Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.amber)
                Text("Photos access is off. The take is safe in Breezy.").foregroundStyle(Ink.ink2)
                Spacer()
                Button("Allow") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .foregroundStyle(Ink.mint)
            case .failed(let m):
                Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.amber)
                Text("Couldn't save to Photos: \(m)").foregroundStyle(Ink.ink2).lineLimit(2)
                Spacer()
                Button("Retry") { Task { await model.saveReviewToPhotos() } }.foregroundStyle(Ink.mint)
            case .notSaved:
                Button { Task { await model.saveReviewToPhotos() } } label: {
                    Label("Save to Photos", systemImage: "photo.on.rectangle")
                        .font(.headline).frame(maxWidth: .infinity).frame(height: 48)
                        .foregroundStyle(Ink.page).background(Capsule().fill(Ink.mint))
                }
            }
            if state == .saved || state == .saving { Spacer() }
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 48)
    }

    private func load() async {
        guard FileManager.default.fileExists(atPath: take.url.path) else { info = "4K · 30 · 0:42"; return }
        player = AVPlayer(url: take.url)
        let asset = AVURLAsset(url: take.url)
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        var size = ""
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let natural = try? await track.load(.naturalSize) {
            let h = Int(max(natural.width, natural.height))
            size = h >= 3000 ? "4K" : (h >= 1900 ? "1080p" : "\(h)p")
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: take.url.path)[.size] as? Int) ?? 0
        let mb = Double(bytes) / 1_000_000
        let t = Int(seconds.rounded())
        info = "\(size) · \(t / 60):\(String(format: "%02d", t % 60)) · \(mb >= 1000 ? String(format: "%.1f GB", mb / 1000) : String(format: "%.0f MB", mb))"
    }
}
