import Foundation

struct ScriptWord: Identifiable, Equatable {
    let id: Int          // global index in the script
    let text: String     // as written (shown on screen)
    let key: String      // normalised, for matching
    let paragraph: Int
}

/// Keeps the reader's place in the script from what the speech recogniser hears.
/// Pure logic (no audio), so it is unit-tested.
struct ScriptFollower {
    let words: [ScriptWord]
    /// Index of the next word the speaker is expected to say. `words.count` = finished.
    private(set) var cursor = 0

    var isFinished: Bool { cursor >= words.count }

    init(script: String) {
        var out: [ScriptWord] = []
        let paragraphs = script
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for (p, line) in paragraphs.enumerated() {
            for raw in line.split(whereSeparator: { $0.isWhitespace }) {
                let text = String(raw)
                out.append(ScriptWord(id: out.count, text: text, key: Self.normalize(text), paragraph: p))
            }
        }
        words = out
    }

    var paragraphs: [[ScriptWord]] {
        Dictionary(grouping: words, by: \.paragraph).sorted { $0.key < $1.key }.map(\.value)
    }

    /// Feed the recogniser's latest transcription (all words of the current utterance).
    /// Returns true when the cursor moved.
    @discardableResult
    mutating func ingest(_ recognized: [String]) -> Bool {
        let heard = recognized.map(Self.normalize).filter { !$0.isEmpty }
        guard !heard.isEmpty, !words.isEmpty else { return false }
        let tail = Array(heard.suffix(4))

        let lo = max(0, cursor - 8)
        let hi = min(words.count - 1, cursor + 10)
        guard lo <= hi else { return false }

        var best: (p: Int, score: Int)? = nil
        for p in lo...hi {
            var score = 0
            for k in 0..<tail.count {
                let wi = p - k
                guard wi >= 0, Self.same(tail[tail.count - 1 - k], words[wi].key) else { break }
                score += 1
            }
            guard score > 0, accept(p: p, score: score) else { continue }
            if let b = best {
                let closer = abs(p - (cursor - 1)) < abs(b.p - (cursor - 1))
                if score > b.score || (score == b.score && closer) { best = (p, score) }
            } else {
                best = (p, score)
            }
        }
        guard let b = best, b.p + 1 != cursor else { return false }
        cursor = b.p + 1
        return true
    }

    private func accept(p: Int, score: Int) -> Bool {
        let next = p + 1
        if next < cursor { return score >= 3 }                   // going back = the speaker repeated a line
        if score >= 2 { return true }                            // two words in a row agree
        // a single word only counts right where we expect it
        if p == cursor { return true }
        return p <= cursor + 2 && words[p].key.count >= 3
    }

    mutating func jump(to index: Int) {
        cursor = min(max(0, index), words.count)
    }

    mutating func reset() { cursor = 0 }

    // MARK: matching helpers

    static func normalize(_ s: String) -> String {
        // NFC, lowercase, keep letters/marks/digits; fold common Hindi spelling variants.
        let lowered = s.precomposedStringWithCanonicalMapping.lowercased()
        var out = String.UnicodeScalarView()
        for u in lowered.unicodeScalars {
            switch u.value {
            case 0x093C: continue                      // nukta: ज़ == ज
            case 0x0901: out.append(Unicode.Scalar(0x0902)!) // chandrabindu → anusvara (हूँ == हूं)
            default:
                let p = u.properties
                if p.isAlphabetic || p.generalCategory == .decimalNumber
                    || p.generalCategory == .nonspacingMark || p.generalCategory == .spacingMark {
                    out.append(u)
                }
            }
        }
        return String(out)
    }

    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let la = a.count, lb = b.count
        if min(la, lb) >= 3, a.hasPrefix(b) || b.hasPrefix(a) { return true }
        if min(la, lb) >= 4, abs(la - lb) <= 1, levenshtein(a, b) <= 1 { return true }
        return false
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }
}

enum SampleScript {
    static let english = """
    Hi, I'm Tejas. This is a quick test of Breezy, a teleprompter that follows your voice.
    The script sits right under the camera, so your eyes stay close to the lens. When I pause, it waits for me. When I skip a few words, it catches up.
    And if I go off script for a moment, it should find me again when I come back. That's the whole idea: read your script, and look like you didn't.
    """

    static let hindi = """
    नमस्ते, मैं तेजस हूँ। यह ब्रीज़ी का एक छोटा सा टेस्ट है।
    स्क्रिप्ट कैमरे के ठीक नीचे रहती है, इसलिए मेरी नज़र लेंस के पास रहती है। जब मैं रुकता हूँ, तो यह भी रुक जाता है।
    जब मैं आगे बोलता हूँ, तो यह मेरे साथ चलता है। यही इसका पूरा आइडिया है।
    """
}
