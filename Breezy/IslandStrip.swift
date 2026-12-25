import SwiftUI

/// The reading strip that grows out of the Dynamic Island (or notch) and stays attached to it.
/// Voice feedback = the strip's edge. Recording = a silent 1pt border just outside the camera.
struct IslandStrip: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject var speech: SpeechEngine
    let cutout: Cutout
    let screenWidth: CGFloat
    let stripHeight: CGFloat
    let fontSize: CGFloat
    let showFit: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expandedRect: CGRect {
        let y: CGFloat = cutout.kind == .island ? cutout.rect.minY : 4
        // At the end of the script the strip shrinks to one quiet row under the island.
        let h = model.follower.isFinished && model.isLive ? cutout.rect.maxY - y + 52 : stripHeight
        return CGRect(x: 10, y: y, width: screenWidth - 20, height: h)
    }
    private var rect: CGRect { model.expanded ? expandedRect : cutout.rect }
    private var topRadius: CGFloat { model.expanded ? (cutout.kind == .island ? 44 : 40) : cutout.rect.height / 2 }
    private var bottomRadius: CGFloat { model.expanded ? 34 : cutout.rect.height / 2 }
    private var level: CGFloat { CGFloat(LaunchOptions.demo ? model.fakeLevel : speech.level) }
    private var edgeColor: Color { model.lost ? Ink.amber : Ink.mint }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The strip itself, plus its voice edge.
            StripShape(top: topRadius, bottom: bottomRadius)
                .fill(Color.black)
                .overlay {
                    if model.expanded && model.isLive {
                        StripShape(top: topRadius, bottom: bottomRadius)
                            .stroke(edgeColor.opacity(0.6 + 0.4 * Double(level)), lineWidth: 2)
                            .shadow(color: edgeColor.opacity(reduceMotion ? 0.45 : 0.3 + 0.6 * Double(level)),
                                    radius: reduceMotion ? 4 : 3 + 16 * level)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)
                            .transition(.opacity)
                    }
                }
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)

            if model.expanded {
                content
                    .frame(width: expandedRect.width, height: expandedRect.height)
                    .clipShape(StripShape(top: topRadius, bottom: bottomRadius))
                    .offset(x: expandedRect.minX, y: expandedRect.minY)
                    .transition(.opacity.animation(.easeOut(duration: 0.25).delay(0.15)))
            }

            if model.expanded && (model.isLive || model.countdown != nil) { cameraBorder }
            ripple
            if showFit {
                RoundedRectangle(cornerRadius: cutout.rect.height / 2, style: .continuous)
                    .stroke(Color.cyan, lineWidth: 1)
                    .frame(width: cutout.rect.width, height: cutout.rect.height)
                    .offset(x: cutout.rect.minX, y: cutout.rect.minY)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: pieces

    private var content: some View {
        let textTop = max(cutout.rect.maxY - expandedRect.minY + 14, 30)
        return ZStack(alignment: .top) {
            if let n = model.countdown {
                Text("\(n)")
                    .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Ink.mint)
                    .contentTransition(.numericText(countsDown: true))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, textTop - 20)
            } else if model.follower.isFinished && model.isLive {
                Text(model.mode == .recording ? "End of script · tap ■ to finish" : "End of script")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Ink.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.top, textTop - 4)
            } else {
                ScriptScroller(model: model, fontSize: fontSize)
                    .padding(.top, textTop)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
            }
            sideLabels
        }
    }

    /// The space either side of the island: language on the left, state on the right.
    private var sideLabels: some View {
        let midY = cutout.rect.midY - expandedRect.minY
        let state: (String, Color) = model.countdown != nil ? ("Get ready", Ink.ink2)
            : model.mode == .recording ? ("● REC", Ink.red)
            : model.lost ? ("Lost you", Ink.amber)
            : model.follower.isFinished ? ("Done", Ink.ink2)
            : ("Following", Ink.mint)
        return HStack {
            Text(model.language.chip)
                .font(.caption2.weight(.bold))
                .foregroundStyle(model.language == .hindi ? Ink.amber : Ink.ink2)
                .padding(.horizontal, 7).frame(height: 18)
                .background(Capsule().fill(model.language == .hindi ? Ink.amberDeep : Ink.control))
            Spacer(minLength: cutout.rect.width + 16)
            if model.mode == .recording, let start = model.camera.recordingStart {
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                    let t = max(0, Int(ctx.date.timeIntervalSince(start)))
                    Text("● \(t / 60):\(String(format: "%02d", t % 60))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Ink.red)
                }
            } else {
                Text(state.0)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.1)
                    .contentTransition(.opacity)
            }
        }
        .padding(.horizontal, 26)
        .frame(height: 20)
        .offset(y: midY - 10)
        .opacity(cutout.kind == .none ? 0 : 1)
    }

    private var borderColor: Color { model.mode == .recording ? Ink.red.opacity(0.75) : Color.white.opacity(0.28) }

    @ViewBuilder private var cameraBorder: some View {
        let r = cutout.rect
        switch cutout.kind {
        case .island:
            Capsule().stroke(borderColor, lineWidth: 1)
                .frame(width: r.width + 6, height: r.height + 6)
                .offset(x: r.minX - 3, y: r.minY - 3)
                .allowsHitTesting(false)
        case .notch:
            Path { p in
                p.move(to: CGPoint(x: r.minX + 18, y: r.maxY + 3))
                p.addLine(to: CGPoint(x: r.maxX - 18, y: r.maxY + 3))
            }
            .stroke(borderColor, style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .allowsHitTesting(false)
        default:
            EmptyView()
        }
    }

    private var ripple: some View {
        let r = cutout.rect
        return Capsule()
            .stroke(Ink.red, lineWidth: 1.5)
            .frame(width: r.width + 6, height: r.height + 6)
            .keyframeAnimator(initialValue: Ripple(), trigger: model.rippleCount) { view, v in
                view.scaleEffect(v.scale).opacity(reduceMotion ? 0 : v.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.0, duration: 0.01)
                    CubicKeyframe(2.2, duration: 0.9)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0.8, duration: 0.01)
                    CubicKeyframe(0.0, duration: 0.9)
                }
            }
            .offset(x: r.minX - 3, y: r.minY - 3)
            .allowsHitTesting(false)
    }
}

private struct Ripple {
    var scale: CGFloat = 1
    var opacity: Double = 0
}

/// Rounded rect with separate top and bottom radii, animatable (island pill ⇄ strip).
struct StripShape: Shape {
    var top: CGFloat
    var bottom: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let cap = min(r.width, r.height) / 2
        let t = min(top, cap), b = min(bottom, cap)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - t, y: r.minY + t), radius: t, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - b))
        p.addArc(center: CGPoint(x: r.maxX - b, y: r.maxY - b), radius: b, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + b, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + b, y: r.maxY - b), radius: b, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + t))
        p.addArc(center: CGPoint(x: r.minX + t, y: r.minY + t), radius: t, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// Script as tappable words; keeps the current line near the top of the strip.
struct ScriptScroller: View {
    @ObservedObject var model: PrompterModel
    let fontSize: CGFloat

    var body: some View {
        let f = model.follower
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: fontSize * 0.7) {
                    ForEach(Array(f.paragraphs.enumerated()), id: \.offset) { _, para in
                        FlowLayout(spacing: fontSize * 0.28, lineSpacing: fontSize * 0.3) {
                            ForEach(para) { w in
                                Text(w.text)
                                    .font(.system(size: fontSize, weight: .semibold))
                                    .foregroundStyle(color(for: w.id, cursor: f.cursor))
                                    .id("w\(w.id)")   // string ids: Int ids collided with the paragraph ForEach
                                    .onTapGesture { model.jump(to: w.id) }
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.bottom, 200)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                         .init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            // The line being read is always the first line, right under the lens. Said lines leave upwards.
            .onAppear { proxy.scrollTo(anchorID(f.cursor, f.words.count), anchor: .topLeading) }
            .onChange(of: f.cursor) { _, new in
                withAnimation(.spring(response: 0.4, dampingFraction: 1)) {
                    proxy.scrollTo(anchorID(new, f.words.count), anchor: .topLeading)
                }
            }
        }
    }

    private func anchorID(_ cursor: Int, _ count: Int) -> String {
        "w\(min(max(0, cursor), max(0, count - 1)))"
    }

    /// Lead the eye forward: the next word is marked, the next few are brightest, said words fade out.
    private func color(for i: Int, cursor: Int) -> Color {
        if i < cursor { return Ink.ink.opacity(0.28) }     // already said
        if model.lost { return Ink.ink }
        if i == cursor { return Ink.mint }                 // say this next
        if i < cursor + 6 { return Ink.ink }               // coming up
        return Ink.ink2
    }
}

/// Left-aligned wrapping layout for words.
struct FlowLayout: Layout {
    var spacing: CGFloat = 7
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += lineH + lineSpacing; x = 0; lineH = 0 }
            x += sz.width + spacing
            lineH = max(lineH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { y += lineH + lineSpacing; x = bounds.minX; lineH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            lineH = max(lineH, sz.height)
        }
    }
}
