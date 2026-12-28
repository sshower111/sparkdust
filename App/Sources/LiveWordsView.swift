import IdeaCore
import SwiftUI

/// Shows the words as they are spoken. When the speech engine changes its mind about one,
/// the new word fades in where the old one was and its neighbors glide into place.
struct LiveWordsView: View {
    let transcript: Transcript

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var live = LiveWords()

    var body: some View {
        WordFlow(lineSpacing: 4) {
            ForEach(live.words) { word in
                Text(word.text)
                    // Words the engine is still deciding on are lighter until they settle.
                    .foregroundStyle(word.isSettled ? .primary : .secondary)
                    .contentTransition(.opacity)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Read out as one text, not word by word.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(transcript.text)
        .onChange(of: transcript, initial: true) { old, new in
            var next = live
            next.update(to: new)
            guard next != live else { return }
            withAnimation(old == new ? nil : .smooth(duration: 0.35)) { live = next }
        }
    }
}

/// Sets views one after another in lines, like words in a paragraph.
private struct WordFlow: Layout {
    let lineSpacing: CGFloat

    struct Lines {
        var width: CGFloat = -1
        var places: [CGPoint] = []
        var size = CGSize.zero
    }

    func makeCache(subviews: Subviews) -> Lines { Lines() }

    func updateCache(_ cache: inout Lines, subviews: Subviews) { cache.width = -1 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Lines) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity, cache: &cache)
        return cache.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Lines) {
        arrange(subviews, width: bounds.width, cache: &cache)
        for (view, place) in zip(subviews, cache.places) {
            view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat, cache: inout Lines) {
        guard cache.width != width || cache.places.count != subviews.count else { return }
        var places: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            places.append(CGPoint(x: x, y: y))
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x + size.width)
            // About as wide as a space.
            x += size.width + size.height * 0.21
        }
        cache = Lines(width: width, places: places, size: CGSize(width: widest, height: y + lineHeight))
    }
}
