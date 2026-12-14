import SwiftUI

/// Prototype-only controls: fit the strip to the real island, change text size, edit the script.
struct TuneSheet: View {
    @ObservedObject var model: PrompterModel
    @Binding var cutoutKind: String
    @Binding var islandW: Double
    @Binding var islandH: Double
    @Binding var islandY: Double
    @Binding var stripH: Double
    @Binding var fontSize: Double
    @Binding var showFit: Bool

    @State private var draft = ""
    @State private var hindiAnalyzer = "checking…"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Camera cutout", selection: $cutoutKind) {
                        ForEach(Cutout.Kind.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Toggle("Show fit outline", isOn: $showFit)
                    slider("Island width", $islandW, 100...140, "%.1f")
                    slider("Island height", $islandH, 30...42, "%.1f")
                    slider("Island top", $islandY, 6...16, "%.1f")
                    Button("Reset island fit") { islandW = 126; islandH = 37; islandY = 11 }
                } header: {
                    Text("Fit to your iPhone")
                } footer: {
                    Text("Turn on the outline, then nudge until the cyan line just hugs the real island. The camera border sits 3 pt outside it.")
                }

                Section("Strip") {
                    slider("Height", $stripH, 160...360, "%.0f")
                    slider("Text size", $fontSize, 18...34, "%.0f")
                }

                Section {
                    TextEditor(text: $draft)
                        .frame(minHeight: 180)
                        .font(.body)
                    Button("Use this script") { model.saveScript(draft) }
                    Button("Restore sample", role: .destructive) {
                        model.restoreSample()
                        draft = model.scriptText
                    }
                } header: {
                    Text("Script · \(model.language == .english ? "English" : "हिन्दी")")
                } footer: {
                    Text("New line = new paragraph. Saved separately for English and Hindi.")
                }

                Section("About this build") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    LabeledContent("Recogniser", value: "SFSpeechRecognizer")
                    LabeledContent("SpeechAnalyzer Hindi", value: hindiAnalyzer)
                }
            }
            .navigationTitle("Tune")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { draft = model.scriptText }
            .task { hindiAnalyzer = await SpeechSupport.hindiInfo() }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ fmt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: fmt, value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.5)
        }
    }
}
