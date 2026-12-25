import SwiftUI
import UIKit

struct PrompterView: View {
    @StateObject private var model = PrompterModel()
    @State private var showTune = LaunchOptions.tune
    @State private var showCamera = LaunchOptions.cameraSettings
    @Environment(\.scenePhase) private var scenePhase

    // Tune values (persisted). Island size/position are approximate until fitted on a real phone.
    @AppStorage("tune.cutout") private var cutoutKind = Cutout.Kind.auto.rawValue
    @AppStorage("tune.islandW") private var islandW = 126.0
    @AppStorage("tune.islandH") private var islandH = 37.0
    @AppStorage("tune.islandY") private var islandY = 11.0
    @AppStorage("tune.stripH") private var stripH = 231.0
    @AppStorage("tune.font") private var fontSize = 24.0
    @AppStorage("tune.showFit") private var showFit = false

    var body: some View {
        GeometryReader { geo in
            let screen = CGSize(width: geo.size.width,
                                height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            let cutout = Cutout.resolve(override: Cutout.Kind(rawValue: cutoutKind) ?? .auto,
                                        screen: screen, safeTop: geo.safeAreaInsets.top,
                                        islandW: islandW, islandH: islandH, islandY: islandY)
            ZStack(alignment: .topLeading) {
                CameraBackground(camera: model.camera)
                IslandStrip(model: model, speech: model.speech, cutout: cutout, screenWidth: screen.width,
                            stripHeight: stripH, fontSize: fontSize, showFit: showFit)
                controls
                    .frame(width: screen.width, height: screen.height, alignment: .bottom)
                    .padding(.bottom, geo.safeAreaInsets.bottom + 8)
            }
            .frame(width: screen.width, height: screen.height, alignment: .topLeading)
            .ignoresSafeArea()
        }
        .background(Ink.page)
        .onAppear { model.screenAppeared() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.screenAppeared() } else if phase == .background { model.screenDisappeared() }
        }
        .sheet(isPresented: $showTune) {
            TuneSheet(model: model, cutoutKind: $cutoutKind, islandW: $islandW, islandH: $islandH,
                      islandY: $islandY, stripH: $stripH, fontSize: $fontSize, showFit: $showFit)
                .presentationDetents([.medium, .large])
                .presentationBackground(.thinMaterial)
        }
        .sheet(isPresented: $showCamera) {
            CameraSettingsSheet(camera: model.camera)
                .presentationDetents([.medium, .large])
                .presentationBackground(.thinMaterial)
        }
        .sheet(item: $model.review) { take in
            TakeReviewSheet(model: model, take: take)
                .presentationDetents([.large])
                .interactiveDismissDisabled(take.photos == .saving)
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if !model.expanded && !model.isLive {
                ScriptPreview(model: model).transition(.opacity)
            }
            StatusLine(model: model, speech: model.speech, camera: model.camera)

            HStack(spacing: 10) {
                ForEach(PrompterModel.Language.allCases) { lang in
                    Button { model.language = lang } label: {
                        Text(lang == .english ? "English" : "हिन्दी")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 13).frame(height: 36)
                            .foregroundStyle(model.language == lang ? Ink.page : Ink.ink2)
                            .background(Capsule().fill(model.language == lang ? Ink.ink : Ink.control))
                    }
                }
                Spacer()
                CameraChips(camera: model.camera) { showCamera = true }
                Button { showTune = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.semibold)).foregroundStyle(Ink.ink2)
                        .frame(width: 44, height: 36).background(Capsule().fill(Ink.control))
                }
                .accessibilityLabel("Tune and edit script")
            }

            HStack(spacing: 14) {
                Button(action: model.toggleRehearse) {
                    Text(model.isLive ? "Stop" : "Rehearse")
                        .font(.headline)
                        .foregroundStyle(Ink.page)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(Capsule().fill(Ink.ink))
                }
                Button(action: model.toggleRecord) {
                    ZStack {
                        Circle().stroke(Ink.ink.opacity(0.9), lineWidth: 3).frame(width: 64, height: 64)
                        RoundedRectangle(cornerRadius: model.mode == .recording ? 6 : 26, style: .continuous)
                            .fill(Ink.red)
                            .frame(width: model.mode == .recording ? 24 : 52, height: model.mode == .recording ? 24 : 52)
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 1), value: model.mode == .recording)
                }
                .accessibilityLabel(model.mode == .recording ? "Stop recording" : "Record")
                Button(action: model.reset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.body.weight(.semibold)).foregroundStyle(Ink.ink2)
                        .frame(width: 56, height: 56).background(Circle().fill(Ink.control))
                }
                .accessibilityLabel("Back to the start of the script")
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Ink.card.opacity(0.92)))
        .padding(.horizontal, 10)
    }
}

/// One line of prototype diagnostics: what the recogniser is doing.
private struct StatusLine: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject var speech: SpeechEngine
    @ObservedObject var camera: CaptureEngine

    var body: some View {
        let f = model.follower
        let lat = model.firstWordDelay.map { String(format: " · first words %.1fs", $0) } ?? ""
        let state = LaunchOptions.demo ? "Demo · no mic" : (speech.status.isEmpty ? "Ready" : speech.status)
        VStack(alignment: .leading, spacing: 4) {
            Text(state).font(.footnote.weight(.semibold)).foregroundStyle(Ink.ink2)
            if let err = camera.lastError {
                Text(err).font(.footnote.weight(.semibold)).foregroundStyle(Ink.red)
            }
            Text("word \(min(f.cursor, f.words.count))/\(f.words.count) · heard \(speech.heardCount)\(lat) · \(model.language.localeID)")
                .font(.caption.monospacedDigit()).foregroundStyle(Ink.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Idle screen: show what you're about to read, so the first screen isn't empty.
private struct ScriptPreview: View {
    @ObservedObject var model: PrompterModel

    var body: some View {
        let words = model.follower.words
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.language == .english ? "YOUR SCRIPT" : "आपकी स्क्रिप्ट")
                    .font(.caption.weight(.semibold)).foregroundStyle(Ink.ink3)
                Spacer()
                Text("\(words.count) words · about \(max(1, Int((Double(words.count) / 140 * 60).rounded()))) s")
                    .font(.caption.monospacedDigit()).foregroundStyle(Ink.ink3)
            }
            Text(words.prefix(40).map(\.text).joined(separator: " ") + (words.count > 40 ? "…" : ""))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ink.ink)
                .lineSpacing(3)
                .lineLimit(3)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Ink.raised))
    }
}

/// Live front-camera preview behind everything, on whenever this screen is showing.
private struct CameraBackground: View {
    @ObservedObject var camera: CaptureEngine
    @Environment(\.openURL) private var openURL

    @ViewBuilder var body: some View {
        if camera.state == .running {
            CameraPreview(session: camera.session).ignoresSafeArea()
        } else {
            LinearGradient(colors: [Color(hex: 0x1A1D22), Color(hex: 0x0A0B0D)], startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .center) {
                    if camera.state == .denied {
                        VStack(spacing: 10) {
                            Text("Breezy can't see the camera").font(.headline).foregroundStyle(Ink.ink)
                            Text("Allow camera access to frame yourself before you record.")
                                .font(.footnote).foregroundStyle(Ink.ink3).multilineTextAlignment(.center)
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.page)
                            .padding(.horizontal, 18).frame(height: 40).background(Capsule().fill(Ink.ink))
                        }
                        .padding(.horizontal, 40)
                    } else if camera.state == .unavailable || LaunchOptions.demo {
                        Text("Camera preview").font(.footnote).foregroundStyle(Ink.faint)
                    }
                }
                .ignoresSafeArea()
        }
    }

}

/// "4K · 30" quick chip (opens Camera settings) and the flip-camera button.
private struct CameraChips: View {
    @ObservedObject var camera: CaptureEngine
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                Text(camera.activeLabel.isEmpty ? "Camera" : camera.activeLabel)
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .foregroundStyle(Ink.ink2)
                    .padding(.horizontal, 10).frame(height: 36)
                    .background(Capsule().fill(Ink.control))
            }
            .accessibilityLabel("Camera settings, \(camera.activeLabel)")
            Button {
                var s = camera.settings
                s.position = s.position == .front ? .back : .front
                camera.update(s)
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.body.weight(.semibold)).foregroundStyle(Ink.ink2)
                    .frame(width: 40, height: 36).background(Capsule().fill(Ink.control))
            }
            .accessibilityLabel("Switch camera")
        }
        .disabled(camera.isRecording)
        .opacity(camera.isRecording ? 0.4 : 1)
    }
}
