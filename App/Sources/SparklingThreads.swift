import SwiftUI

/// Shows that the AI is at work, the way one nerve cell passes something on to the next: a signal spreads through many
/// threads, crosses the gap as dust, and is gathered on the other side into a single point of light.
struct SparklingThreads: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var height = 28.0

    private static let tripTime = 2.4

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { moment in
            Canvas { context, size in
                let trip = (moment.date.timeIntervalSinceReferenceDate / Self.tripTime).truncatingRemainder(dividingBy: 1)
                context.scaleBy(x: size.height / 28, y: size.height / 28)
                ThreadsDrawing(context: context, trip: reduceMotion ? 0.5 : trip).draw()
            }
        }
        .frame(width: height * 3, height: height)
        .accessibilityHidden(true)
    }
}

/// One moment of the picture, which is 84 wide and 28 high.
struct ThreadsDrawing {
    let context: GraphicsContext
    /// From 0 to 1, over and over.
    let trip: Double

    private static let blue = color(0)
    private let end = CGPoint(x: 79, y: 12.5)

    /// Where the signal is, from the start of the threads (0) to the point of light (1). The gap is between 0.4 and 0.6.
    /// It takes its time there, and starts and ends outside, so everything is calm again before the next one.
    private var signal: Double {
        switch trip {
        case ..<0.3: -0.1 + trip / 0.3 * 0.5
        case ..<0.68: 0.4 + (trip - 0.3) / 0.38 * 0.2
        default: 0.6 + (trip - 0.68) / 0.32 * 0.75
        }
    }

    func draw() {
        glow(at: CGPoint(x: 28.5, y: 14), radius: 11, 0.35 + 0.4 * light(at: 0.38))
        glow(at: CGPoint(x: 55.5, y: 14), radius: 11, 0.35 + 0.4 * light(at: 0.62))
        for thread in -4...4 {
            let place = Double(thread) / 4
            drawThread(
                from: CGPoint(x: 1, y: 15.5 + place * 0.9), bend: CGPoint(x: 22, y: 14 + place * 1.2),
                to: CGPoint(x: 33.5 - place * place * 4, y: 14 + place * 8.5), signalAtEnd: 0.4, isGathered: false
            )
            drawThread(
                from: end, bend: CGPoint(x: 62, y: 14 + place * 1.2),
                to: CGPoint(x: 50.5 - place * place * 2.5, y: 14 + place * 11), signalAtEnd: 0.6, isGathered: true
            )
        }
        drawDust()
        drawEnd()
    }

    /// From the far side towards the gap, where it ends in a small light.
    private func drawThread(from start: CGPoint, bend: CGPoint, to tip: CGPoint, signalAtEnd: Double, isGathered: Bool) {
        let steps = 28, farEnd = isGathered ? 1.0 : 0.0
        for step in 0..<steps {
            let along = (Double(step) + 0.5) / Double(steps), lit = light(at: farEnd + (signalAtEnd - farEnd) * along)
            let piece = Path { path in
                path.move(to: curve(start, bend, tip, at: Double(step) / Double(steps)))
                path.addLine(to: curve(start, bend, tip, at: Double(step + 1) / Double(steps)))
            }
            // The first ones come out of the dark.
            let strength = isGathered ? 0.3 + 0.45 * along + 0.4 * lit : 0.75 * along + 0.4 * lit * min(along * 2.5, 1)
            context.stroke(piece, with: .color(Self.color(0.2 + 0.35 * along + lit, strength)), lineWidth: 0.45)
        }
        let lit = light(at: signalAtEnd)
        glow(at: tip, radius: 1.8 + lit, 0.9)
        dot(at: tip, radius: 0.55 + 0.25 * lit, Self.color(0.55 + lit, 0.9))
    }

    private func drawDust() {
        for speck in 0..<90 {
            let way = (signal - 0.39 - chance(speck, 1) * 0.11) / 0.12
            guard way > 0, way < 1 else { continue }
            let across = way * way * (3 - 2 * way), start = chance(speck, 2) * 2 - 1, finish = chance(speck, 3) * 2 - 1
            let place = CGPoint(
                x: 35 + 15 * across,
                y: 14 + (start + (finish - start) * across) * 7.5 + sin(way * .pi) * (chance(speck, 4) - 0.5) * 5
            )
            let size = 0.22 + pow(chance(speck, 5), 2) * 0.6, strength = sqrt(sin(way * .pi))
            if chance(speck, 6) > 0.5 { glow(at: place, radius: size * 5, strength * 0.8) }
            dot(at: place, radius: size, Self.color(0.45 + chance(speck, 7) * 0.7, strength))
        }
    }

    /// All threads meet here: many have become one.
    private func drawEnd() {
        let lit = light(at: 1)
        glow(at: end, radius: 3 + 2 * lit, 0.6 + 0.4 * lit)
        glow(at: end, radius: 3.6 * lit, 0.8 * lit, isWhite: true)
        dot(at: end, radius: 0.8 + 0.7 * lit, Self.color(0.6 + lit))
    }

    // MARK: - Tools

    /// Deep blue at 0 and white at 1.
    private static func color(_ lit: Double, _ opacity: Double = 1) -> Color {
        let lit = min(max(lit, 0), 1)
        return Color(red: 0.16 + 0.84 * lit, green: 0.36 + 0.64 * lit, blue: 0.95 + 0.05 * lit, opacity: min(max(opacity, 0), 1))
    }

    /// Bright when the signal arrives, and then it fades more slowly.
    private func light(at place: Double) -> Double {
        let passed = signal - place
        return exp(-pow(passed / (passed < 0 ? 0.05 : 0.16), 2))
    }

    /// Looks random, but is the same in every picture.
    private func chance(_ index: Int, _ kind: Int) -> Double {
        let value = sin(Double(index) * 127.1 + Double(kind) * 311.7) * 43_758.5453
        return value - value.rounded(.down)
    }

    private func curve(_ start: CGPoint, _ bend: CGPoint, _ end: CGPoint, at along: Double) -> CGPoint {
        let left = 1 - along, (a, b, c) = (left * left, 2 * left * along, along * along)
        return CGPoint(x: a * start.x + b * bend.x + c * end.x, y: a * start.y + b * bend.y + c * end.y)
    }

    private func circle(at middle: CGPoint, _ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: middle.x - radius, y: middle.y - radius, width: 2 * radius, height: 2 * radius))
    }

    private func dot(at middle: CGPoint, radius: Double, _ color: Color) {
        context.fill(circle(at: middle, radius), with: .color(color))
    }

    private func glow(at middle: CGPoint, radius: Double, _ strength: Double, isWhite: Bool = false) {
        guard radius > 0 else { return }
        let color = isWhite ? Color.white : Self.blue
        let gradient = Gradient(colors: [color.opacity(strength), color.opacity(strength * 0.3), color.opacity(0)])
        context.fill(circle(at: middle, radius), with: .radialGradient(gradient, center: middle, startRadius: 0, endRadius: radius))
    }
}
