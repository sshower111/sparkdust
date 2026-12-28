import SwiftUI

/// An answer that is still being written. New words fade in softly, like a hand that writes without stopping.
struct AnswerText: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    var body: some View {
        Text(text)
            .font(.title3)
            .lineSpacing(4)
            .textRenderer(FadingEdge(shown: shown))
            .textSelection(.enabled)
            .onChange(of: text, initial: true) {
                // SwiftUI leaves out the last bit of the animation, so it aims a little further than the last letter.
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.7)) { shown = Double(text.count) * 1.1 + FadingEdge.width * 2 }
            }
    }
}

/// Draws the letters up to `shown`, the last ones lighter and lighter.
private struct FadingEdge: TextRenderer {
    static let width = 14.0

    var shown: Double

    var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var index = 0.0
        for line in layout {
            for run in line {
                for letter in run {
                    var faded = context
                    faded.opacity = min(max((shown - index) / Self.width, 0), 1)
                    faded.draw(letter)
                    index += 1
                }
            }
        }
    }
}

/// Blue and gold dust that drifts by while the AI looks through the ideas.
struct DriftingDust: View {
    private static let blue = Color(red: 0.25, green: 0.45, blue: 1)
    private static let gold = Color(red: 1, green: 0.72, blue: 0.32)

    var body: some View {
        TimelineView(.animation) { moment in
            Canvas { context, size in
                let time = moment.date.timeIntervalSinceReferenceDate
                for index in 0..<34 {
                    let own = Self.random(index, 1), other = Self.random(index, 2)
                    // Each one floats from left to right at its own pace, and fades at both ends.
                    let way = (own + time * (0.05 + 0.07 * other)).truncatingRemainder(dividingBy: 1)
                    let wave = sin(way * 7 + time * 0.5) * 0.26 + sin(time * (0.6 + own) + other * 6) * 0.14
                    let place = CGPoint(x: way * size.width, y: size.height * (0.5 + wave + (other - 0.5) * 0.3))
                    let twinkle = 0.65 + 0.35 * sin(time * (1.2 + own) + Double(index))
                    let radius = 0.8 + 1.7 * Self.random(index, 3)
                    let color = index.isMultiple(of: 4) ? Self.gold : index.isMultiple(of: 5) ? .white : Self.blue
                    let dot = CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: dot), with: .color(color.opacity(sin(way * .pi) * twinkle)))
                }
            }
        }
        .frame(maxWidth: 260)
        .frame(height: 44)
    }

    private static func random(_ index: Int, _ kind: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(kind) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }
}
