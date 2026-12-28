import IdeaCore
import SwiftUI

/// The brain in the middle is the whole app: tap it to record, and tap it again to stop and save.
/// Swiping the brain spins it, just for fun. Swiping next to it opens the ideas.
struct CaptureScreen: View {
    let phase: CaptureModel.Phase
    let transcript: Transcript
    let level: Double
    /// The picture the idea is about, if there is one.
    var screenshot: UIImage?
    /// An idea was just stored, and its note is about to open.
    var isJustSaved = false
    /// Takes the place of the hint for a moment.
    var notice: String?
    let toggle: () -> Void
    let discard: () -> Void
    let openIdeas: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var asksToDiscard = false
    @State private var spin = BrainSpin()
    @State private var brainSize = CGSize.zero
    @GestureState private var isSpinning = false

    var body: some View {
        GeometryReader { screen in
            let isLarge = textSize.isAccessibilitySize
            let height = screen.size.height
            VStack(spacing: 0) {
                if let screenshot, phase != .idle {
                    Image(uiImage: screenshot)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 12))
                        .frame(height: height * (isLarge ? 0.18 : 0.28))
                        .accessibilityLabel("Your screenshot")
                        .transition(.opacity)
                    words.frame(height: height * (isLarge ? 0.28 : 0.22))
                    brain.frame(height: height * (isLarge ? 0.26 : 0.32))
                } else {
                    words.frame(height: height * (isLarge ? 0.37 : 0.26))
                    brain.frame(height: height * (isLarge ? 0.36 : 0.52))
                }
                Group {
                    if let notice, phase == .idle {
                        Text(notice).fontWeight(.semibold)
                    } else {
                        Text(hint).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .transition(.opacity)
                .animation(.smooth(duration: 0.4), value: notice)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 12).onEnded(openIdeas(after:)))
        }
        // It floats, so nothing moves when it comes and goes.
        .overlay(alignment: .bottom) {
            if phase != .idle { discardButton.transition(.opacity) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Group {
                    if let start {
                        Text(timerInterval: start...start.addingTimeInterval(24 * 3600), countsDown: false).monospacedDigit()
                    } else {
                        // Keeps the bar's place, so the brain doesn't move when a recording starts.
                        Text(verbatim: " ").accessibilityHidden(true)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    /// At the bottom, where the thumb is.
    private var discardButton: some View {
        Button {
            if transcript.text.isEmpty, screenshot == nil { discard() } else { asksToDiscard = true }
        } label: {
            Text("Discard").padding(.horizontal, 12).frame(minHeight: 32)
        }
        .buttonStyle(.glass)
        .disabled(start == nil)
        .confirmationDialog("Discard this idea?", isPresented: $asksToDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive, action: discard)
        }
        .padding(.bottom, 8)
    }

    private var brain: some View {
        Button(action: toggle) {
            VoiceBrain(level: level, isRecording: start != nil, isBurst: isJustSaved, spin: spin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.circle)
        }
        .buttonStyle(BrainStyle())
        // A swipe spins the brain. It takes over from the button, so only a real tap records.
        .highPriorityGesture(
            DragGesture(minimumDistance: 12)
                .updating($isSpinning) { drag, isSpinning, _ in isSpinning = isOnBrain(drag.startLocation) }
                .onChanged { if isOnBrain($0.startLocation) { spin.drag(to: $0.translation) } }
                .onEnded { if isOnBrain($0.startLocation) { spin.flick($0.velocity.width) } else { openIdeas(after: $0) } }
        )
        .onGeometryChange(for: CGSize.self) { $0.size } action: { brainSize = $0 }
        .onChange(of: isSpinning) { _, isSpinning in if !isSpinning { spin.letGo() } }
        .disabled(phase == .preparing || phase == .finishing)
        .accessibilityLabel(start == nil ? "Record an idea" : "Stop and save")
        .sensoryFeedback(trigger: notice) { _, now in now == nil ? nil : .warning }
        .sensoryFeedback(trigger: start != nil) { _, now in now ? .start : .stop }
    }

    /// The brain is wider than it is high, and leaves room for a swipe at both edges of the screen.
    private func isOnBrain(_ point: CGPoint) -> Bool {
        let width = min(brainSize.width * 0.4, brainSize.height * 0.45), height = brainSize.height * 0.32
        guard width > 0, height > 0 else { return true }
        let x = (point.x - brainSize.width / 2) / width, y = (point.y - brainSize.height / 2) / height
        return x * x + y * y < 1
    }

    /// Both directions work, so nobody has to remember which one it is.
    private func openIdeas(after swipe: DragGesture.Value) {
        let across = abs(swipe.predictedEndTranslation.width)
        if phase == .idle, !isJustSaved, across > 80, abs(swipe.translation.width) > abs(swipe.translation.height) * 1.5 { openIdeas() }
    }

    @ViewBuilder private var words: some View {
        if phase == .idle {
            Color.clear
        } else {
            ScrollView {
                LiveWordsView(transcript: transcript)
                    .font(.title2)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
            }
            // The newest words stay right above the brain, and older ones fade away at the top.
            .defaultScrollAnchor(.bottom)
            // The system's own edge under the buttons would draw a line.
            .scrollEdgeEffectHidden(true, for: .all)
            .mask {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0.04), .init(color: .black.opacity(0.12), location: 0.18),
                            .init(color: .black.opacity(0.5), location: 0.36), .init(color: .black, location: 0.6)],
                    startPoint: .top, endPoint: .bottom
                )
            }
        }
    }

    private var hint: LocalizedStringKey {
        switch phase {
        case .idle: isJustSaved ? "Idea saved" : "Tap to record"
        case .preparing: "Getting ready…"
        case .recording: screenshot == nil || !transcript.text.isEmpty ? "Tap to stop" : "Say why it matters"
        case .finishing: "Saving…"
        }
    }

    private var start: Date? {
        if case .recording(let start) = phase { start } else { nil }
    }
}

/// Gives a little under the finger, without the dimming of a normal button.
private struct BrainStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(.spring(duration: 0.3), value: configuration.isPressed)
    }
}

#Preview("Ready") {
    NavigationStack {
        CaptureScreen(phase: .idle, transcript: Transcript(), level: 0, toggle: {}, discard: {}, openIdeas: {})
    }
}

#Preview("Talking") {
    var transcript = Transcript()
    transcript.add("Gym app that times the rest between sets.", isFinal: true)
    transcript.add("It should learn how long", isFinal: false)
    return NavigationStack {
        CaptureScreen(phase: .recording(since: .now), transcript: transcript, level: 0.7, toggle: {}, discard: {}, openIdeas: {})
    }
}
