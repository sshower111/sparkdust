import MetalKit
import SwiftUI

/// A brain of glowing nerve threads, drawn by the graphics chip so it stays smooth.
/// At rest it keeps its size, drifts a little and slowly glows. Recording wakes it up, and every sound
/// then sends light out along the threads and pushes the brain in a new direction,
/// so it moves the way the person speaks. Every once in a while a neuron fires, and a few more do
/// while the person speaks: a bright dot races along its thread. Once an idea is saved, the brain bursts into dust
/// that drifts away: the idea has left your head.
struct VoiceBrain: View {
    /// How loud the voice is, from 0 to 1.
    let level: Double
    let isRecording: Bool
    /// Turning this on bursts the brain, and turning it off lets it form again.
    var isBurst = false
    /// Follows the finger when the brain is swiped.
    var spin = BrainSpin()

    /// How long the dust takes to drift away.
    static let burstTime = Duration.seconds(1.7)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The drawing covers the whole screen and a bit more, so the halo never meets an edge.
    private static let overflow = 420.0

    var body: some View {
        BrainView(level: level, isRecording: isRecording, isBurst: isBurst, isStill: reduceMotion, spin: spin, overflow: Self.overflow)
            .padding(.vertical, -Self.overflow)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Turns the brain like a globe under a finger. After a flick it keeps going the same way
/// and slows down so that it comes to rest on the view from the side. It never turns back.
@MainActor
final class BrainSpin {
    private(set) var turn = 0.0
    private(set) var tilt = 0.0
    private var speed = 0.0
    private var isHeld = false
    private var last = CGSize.zero
    /// Which way the finger last moved: 1 is right, -1 is left.
    private var direction = 1.0
    /// Where the turn will end, and how quickly it gets there. Worked out once the finger is gone.
    private var landing: (turn: Double, pace: Double)?

    /// About the distance from the brain's center to its edge, so its surface stays under the finger.
    private static let points = 160.0

    var isMoving: Bool { isHeld || abs(speed) > 0.005 || abs(tilt) > 0.001 }

    func drag(to translation: CGSize) {
        if !isHeld { (isHeld, last, speed) = (true, .zero, 0) }
        let step = translation.width - last.width
        if step != 0 { direction = step < 0 ? -1 : 1 }
        turn += step / Self.points
        tilt = min(max(tilt + (translation.height - last.height) / Self.points, -0.8), 0.8)
        last = translation
        landing = nil
    }

    func flick(_ pointsPerSecond: Double) {
        speed = min(max(pointsPerSecond / Self.points, -14), 14)
        if abs(speed) > 0.3 { direction = speed < 0 ? -1 : 1 }
        landing = nil
    }

    /// Also called when the system takes the touch away.
    func letGo() { (isHeld, landing) = (false, nil) }

    fileprivate func advance(by elapsed: Double, isStill: Bool) {
        guard !isHeld else { return }
        if isStill { speed = 0 }
        tilt *= exp(-elapsed * 1.6)
        let landing = landing ?? findLanding(isStill: isStill)
        self.landing = landing
        speed += (landing.pace * landing.pace * (landing.turn - turn) - 2 * landing.pace * speed) * elapsed
        turn += speed * elapsed
    }

    private func findLanding(isStill: Bool) -> (turn: Double, pace: Double) {
        let circle = 2 * Double.pi
        let nearest = (turn / circle).rounded() * circle
        // A small nudge just eases back. Going all the way around for that would be odd.
        if isStill || (abs(speed) < 0.5 && abs(turn - nearest) < 0.6) { return (nearest, 1.6) }
        // The first side view that leaves enough room to slow down.
        let room = max(abs(speed) / 1.5, 0.3)
        let end = direction > 0
            ? ((turn + room) / circle).rounded(.up) * circle
            : ((turn - room) / circle).rounded(.down) * circle
        // At this pace the speed dies away exactly on arrival, so it can't overshoot.
        return (end, max(1, abs(speed) / abs(end - turn)))
    }
}

private struct BrainView: UIViewRepresentable {
    let level: Double
    let isRecording: Bool
    let isBurst: Bool
    let isStill: Bool
    let spin: BrainSpin
    let overflow: Double

    func makeCoordinator() -> BrainRenderer { BrainRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.delegate = context.coordinator
        view.colorPixelFormat = BrainRenderer.pixelFormat
        // Only light is drawn, and it is added to whatever is behind it.
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let renderer = context.coordinator
        renderer.level = level
        renderer.isRecording = isRecording
        renderer.isBurst = isBurst
        renderer.isStill = isStill
        renderer.spin = spin
        renderer.overflow = overflow
    }
}

@MainActor
private final class BrainRenderer: NSObject, MTKViewDelegate {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device = MTLCreateSystemDefaultDevice()
    var level = 0.0
    var isRecording = false
    var isBurst = false
    var isStill = false
    var spin = BrainSpin()
    var overflow = 0.0

    private var motion = VoiceMotion()
    private var last: CFTimeInterval?
    private var tools: Tools?

    /// What the graphics chip needs, made once.
    private struct Tools {
        let queue: any MTLCommandQueue
        let halo, lines, dots: any MTLRenderPipelineState
        let lineBuffer, dotBuffer, dustBuffer: any MTLBuffer
        let lineCount, dotCount, dustCount: Int
    }

    override init() {
        super.init()
        let began = CACurrentMediaTime()
        do { tools = try makeTools() } catch { assertionFailure("The brain can't be drawn: \(error)") }
        #if DEBUG
        FrameMeter.shared.report("FRAMES start after \(Int((CACurrentMediaTime() - began) * 1000)) ms")
        #endif
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        // A pause must not make the brain jump.
        let elapsed = min(now - (last ?? now), 1 / 20)
        last = now
        motion.advance(by: elapsed, heard: level, isRecording: isRecording, isBurst: isBurst, isStill: isStill)
        spin.advance(by: elapsed, isStill: isStill)
        let rate = isRecording || isBurst || spin.isMoving ? 120 : 60
        if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }

        guard let tools, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = tools.queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        var values = uniforms(for: view)
        let length = MemoryLayout<SIMD4<Float>>.stride
        encoder.setVertexBytes(&values, length: length * values.count, index: 1)
        encoder.setFragmentBytes(&values, length: length * values.count, index: 1)

        encoder.setRenderPipelineState(tools.halo)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.setRenderPipelineState(tools.lines)
        encoder.setVertexBuffer(tools.lineBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: tools.lineCount)
        encoder.setRenderPipelineState(tools.dots)
        encoder.setVertexBuffer(tools.dotBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: tools.dotCount)
        let sparks = motion.sparkDots()
        if !sparks.isEmpty, let buffer = device?.makeBuffer(bytes: sparks, length: length * sparks.count) {
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sparks.count / 2)
        }
        if motion.burst > 0 {
            encoder.setVertexBuffer(tools.dustBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: tools.dustCount)
        }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        #if DEBUG
        FrameMeter.shared.add(CACurrentMediaTime() - now)
        #endif
    }

    /// The numbers every shader shares. The order matches `Shared` in the shader source.
    private func uniforms(for view: MTKView) -> [SIMD4<Float>] {
        let scale = view.contentScaleFactor
        let size = view.drawableSize
        let reach = min(size.width, size.height - 2 * overflow * scale) / 2
        let turn = 0.2 + (0.09 + 0.31 * motion.openness) * sin(motion.sway) + spin.turn
        // Seen from a little above.
        let tilt = 0.18 + spin.tilt
        var values = [
            SIMD4(Float(size.width), Float(size.height), Float(max(reach, 1)), Float(scale)),
            SIMD4(Float(sin(turn)), Float(cos(turn)), Float(0.81 + 0.03 * motion.openness + 0.03 * motion.voice), 1.12),
            SIMD4(Float(motion.openness), Float(motion.voice), Float(motion.breath), Float(motion.shimmer)),
        ]
        for arm in motion.arms { values.append(SIMD4(SIMD3<Float>(arm.direction), Float(arm.length))) }
        for index in stride(from: 0, to: VoiceMotion.memory, by: 4) {
            values.append(SIMD4(motion.sound(index), motion.sound(index + 1), motion.sound(index + 2), motion.sound(index + 3)))
        }
        values.append(SIMD4(Float(motion.burst), Float(motion.presence), Float(sin(tilt)), Float(cos(tilt))))
        return values
    }

    private func makeTools() throws -> Tools? {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        let library = try device.makeLibrary(source: brainShaders, options: nil)
        func pipeline(_ vertex: String, _ fragment: String) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = Self.pixelFormat
            // Light adds up.
            target.isBlendingEnabled = true
            target.destinationRGBBlendFactor = .one
            target.destinationAlphaBlendFactor = .one
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }

        var lines: [SIMD4<Float>] = [], dots: [SIMD4<Float>] = [], dust: [SIMD4<Float>] = []
        for thread in BrainShape.threads {
            let points = zip(thread.points, thread.along).map { SIMD4(SIMD3<Float>($0), Float($1)) }
            for index in 0..<(points.count - 1) {
                lines += [points[index], points[index + 1], SIMD4(Float(thread.shade), 0, 0, 0)]
            }
            for bead in thread.beads {
                let place = points[bead.index] + (points[bead.index + 1] - points[bead.index]) * Float(bead.fraction)
                dots += [place, SIMD4(Float(thread.shade), Float(bead.size), 0, 0)]
            }
            // Dust waits along the threads and only shows once the brain bursts.
            for index in 0..<(points.count - 1) where Double.random(in: 0...1) < 0.45 {
                let place = points[index] + (points[index + 1] - points[index]) * Float.random(in: 0...1)
                dust += [place, SIMD4(Float(thread.shade), Float.random(in: 0.35...1), 2, Float.random(in: 0...1))]
            }
        }
        let stride = MemoryLayout<SIMD4<Float>>.stride
        guard let lineBuffer = device.makeBuffer(bytes: lines, length: lines.count * stride),
              let dotBuffer = device.makeBuffer(bytes: dots, length: dots.count * stride),
              let dustBuffer = device.makeBuffer(bytes: dust, length: dust.count * stride) else { return nil }
        return Tools(
            queue: queue,
            halo: try pipeline("haloVertex", "haloFragment"),
            lines: try pipeline("lineVertex", "lineFragment"),
            dots: try pipeline("dotVertex", "dotFragment"),
            lineBuffer: lineBuffer, dotBuffer: dotBuffer, dustBuffer: dustBuffer,
            lineCount: lines.count / 3, dotCount: dots.count / 2, dustCount: dust.count / 2
        )
    }
}

/// Turns the voice into movement: arms that reach out with each sound and melt back,
/// and a short memory of the voice that lets light travel from the center outward.
/// Everything follows springs, so nothing starts or stops with a jerk.
private struct VoiceMotion {
    fileprivate struct Spring {
        var value = 0.0
        var speed = 0.0

        mutating func follow(_ goal: Double, stiffness: Double, for elapsed: Double) {
            speed += (stiffness * stiffness * (goal - value) - 2 * stiffness * speed) * elapsed
            value += speed * elapsed
        }
    }

    struct Arm {
        var direction = SIMD3<Double>(0, 0, 1)
        fileprivate var spring = Spring()
        fileprivate var goal = 0.0
        var length: Double { max(0, spring.value) }
    }

    /// A dot of light on its way along a thread.
    private struct Spark {
        let thread: Int
        /// Counted in points of the thread.
        var position = 0.0
        let speed = Double.random(in: 24...39)
    }

    /// How many past moments of the voice are kept, 60 a second.
    static let memory = 48

    private var open = Spring(), loudness = Spring(), glow = Spring()
    /// Seconds since the brain burst, or 0 while it is whole.
    private(set) var burst = 0.0
    /// Rises from 0 to 1 while the brain forms again.
    private(set) var presence = 0.0
    private(set) var sway = 0.0
    private(set) var shimmer = 0.0
    private(set) var arms = Array(repeating: Arm(), count: 6)
    private var resting = 0.0
    private var nextArm = 0
    private var sinceArm = 0.0
    private var angle = Double.random(in: 0..<(2 * .pi))
    private var sparks: [Spark] = []
    private var untilSpark = 1.0
    private var history = Array(repeating: 0.0, count: memory)
    private var newest = 0
    private var unrecorded = 0.0

    /// 0 at rest, 1 while recording.
    var openness: Double { min(max(open.value, 0), 1) }
    var voice: Double { min(max(loudness.value, 0), 1) }
    /// The slow glow at rest, from 0 to 1 and back. It changes light only, never size.
    var breath: Double { min(max(glow.value, 0), 1) }

    mutating func advance(by elapsed: Double, heard: Double, isRecording: Bool, isBurst: Bool, isStill: Bool) {
        if isBurst {
            burst += elapsed
            // With reduced motion it fades out instead of flying apart.
            presence = isStill ? max(0, presence - elapsed * 1.5) : 1
            if isStill { burst = 0 }
        } else {
            if burst > 0 { (burst, presence) = (0, 0) }
            presence = min(1, presence + elapsed / (isRecording ? 0.4 : 1.4))
        }
        // The hum of a quiet room must not move anything.
        let target = isRecording ? max(0, (heard - 0.3) / 0.7) : 0
        // Small steps keep the springs calm when a frame is late.
        let steps = max(1, Int((elapsed * 240).rounded(.up)))
        let step = elapsed / Double(steps)
        for _ in 0..<steps {
            open.follow(isRecording ? 1 : 0, stiffness: 6, for: step)
            loudness.follow(target, stiffness: 20, for: step)
            resting = isRecording ? 0 : resting + step
            glow.follow((0.5 - 0.5 * cos(resting * 2 * .pi / 7)) * (isRecording ? 0 : 1), stiffness: 5, for: step)
            // With reduced motion the brain holds still and only its light changes.
            if !isStill { move(step, target: target, isRecording: isRecording) }
            unrecorded += step
            if unrecorded >= 1 / 60 {
                unrecorded -= 1 / 60
                newest = (newest + 1) % Self.memory
                history[newest] = voice
            }
        }
    }

    private mutating func move(_ elapsed: Double, target: Double, isRecording: Bool) {
        sway += elapsed * (0.3 + 0.1 * openness + 0.3 * voice)
        shimmer += elapsed * (1 + voice)

        sinceArm += elapsed
        // A sound that gets louder starts an arm, and so does speech that simply goes on.
        let isLouder = target > voice + 0.08
        if target > 0.2, sinceArm > (isLouder ? 0.16 : 0.4) {
            // Turning by well over a third of a circle keeps neighbors in time far apart in space.
            angle += Double.random(in: 1.7...3.1)
            let front = Double.random(in: -0.2...0.6)
            let side = (1 - front * front).squareRoot()
            // An arm that is still out keeps its direction and melts back first.
            if arms[nextArm].length < 0.03 {
                arms[nextArm].direction = SIMD3(cos(angle) * side, sin(angle) * side, front)
            }
            arms[nextArm].goal = target * Double.random(in: 0.4...0.75)
            nextArm = (nextArm + 1) % arms.count
            sinceArm = 0
        }
        for index in arms.indices {
            arms[index].goal = isRecording ? arms[index].goal * exp(-elapsed * 2.4) : 0
            arms[index].spring.follow(arms[index].goal, stiffness: 9, for: elapsed)
        }

        for index in sparks.indices { sparks[index].position += sparks[index].speed * elapsed }
        // The tail still has to run out after the dot reaches the end.
        sparks.removeAll { $0.position > Double(BrainShape.threads[$0.thread].points.count) + 8 }
        // One or two at rest and in pauses, and up to six while the person speaks.
        untilSpark -= elapsed * (0.35 + 0.25 * openness + 10 * voice)
        if untilSpark <= 0 {
            untilSpark = Double.random(in: 0.5...1.5)
            if sparks.count < min(6, 2 + Int((6 * voice).rounded())), burst == 0 { sparks.append(Spark(thread: Int.random(in: 0..<BrainShape.mainCount))) }
        }
    }

    /// The voice a number of moments ago.
    func sound(_ momentsAgo: Int) -> Float {
        Float(history[(newest - momentsAgo + Self.memory) % Self.memory])
    }

    /// Each spark as a bright dot with a tail that fades behind it, two values per dot like the still ones.
    func sparkDots() -> [SIMD4<Float>] {
        var dots: [SIMD4<Float>] = []
        for spark in sparks {
            let points = BrainShape.threads[spark.thread].points
            for step in 0..<26 {
                let position = spark.position - Double(step) * 0.27
                guard position >= 0, position < Double(points.count - 1) else { continue }
                let index = Int(position)
                let place = points[index] + (points[index + 1] - points[index]) * (position - Double(index))
                let fade = 1 - Double(step) / 26
                dots.append(SIMD4(SIMD3<Float>(place), 0))
                dots.append(SIMD4(Float(step == 0 ? 1 : 0.3 * fade * fade), Float(step == 0 ? 1 : 0.45 + 0.35 * fade), 1, 0))
            }
        }
        return dots
    }
}

#if DEBUG
/// Prints the frame rate once a second when launched with `-measure YES`.
@MainActor
private final class FrameMeter {
    static let shared = FrameMeter()
    private let isOn = UserDefaults.standard.bool(forKey: "measure")
    private var frames = 0
    private var work = 0.0
    private var longest = 0.0
    private var previous: CFTimeInterval?
    private var since = CACurrentMediaTime()

    func report(_ text: String) {
        guard isOn else { return }
        print(text)
        fflush(stdout)
    }

    func add(_ seconds: Double) {
        guard isOn else { return }
        let now = CACurrentMediaTime()
        frames += 1
        work += seconds
        longest = max(longest, now - (previous ?? now))
        previous = now
        guard now - since > 1 else { return }
        print("FRAMES \(Int((Double(frames) / (now - since)).rounded())) per second,",
              "\(Int(work / Double(frames) * 1_000_000)) µs of work each, longest gap \(Int(longest * 1000)) ms")
        fflush(stdout)
        (frames, work, longest, since) = (0, 0, 0, now)
    }
}
#endif

#Preview {
    VStack {
        VoiceBrain(level: 0, isRecording: false)
        VoiceBrain(level: 0.9, isRecording: true)
    }
    .background(.black)
}
