import AVFoundation
import IdeaCore
import SwiftUI

/// Takes one photo after another for a question. The photos aren't saved to the library.
struct CameraView: View {
    /// How many more fit into the question.
    let room: Int
    let finish: ([Data]) -> Void

    @Environment(\.openURL) private var openURL
    @State private var camera = Camera()
    @State private var state = Camera.State.starting
    @State private var photos: [Data] = []
    @State private var isTaking = false
    @State private var missed = false

    private var isFull: Bool { photos.count >= room }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { finish([]) }
                Spacer()
                Button("Done") { finish(photos) }
                    .fontWeight(.semibold)
                    .disabled(photos.isEmpty || isTaking)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 20)
            Spacer(minLength: 0)
            view
            Spacer(minLength: 0)
            taken
            Button { Task { await take() } } label: {
                Circle()
                    .fill(.white)
                    .padding(6)
                    .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
                    .frame(width: 76, height: 76)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .opacity(state != .running || isFull ? 0.3 : 1)
            .disabled(state != .running || isTaking || isFull)
            .accessibilityLabel("Take photo")
            .padding(.vertical, 20)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background(.black)
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.impact, trigger: photos.count) { before, now in now > before }
        .task { state = await camera.start() }
        .onDisappear { camera.stop() }
    }

    @ViewBuilder private var view: some View {
        switch state {
        case .starting, .running:
            CameraPreview(camera: camera)
                .aspectRatio(3 / 4, contentMode: .fit)
                .opacity(isTaking ? 0.4 : 1)
                .accessibilityHidden(true)
        case .notAllowed:
            ContentUnavailableView {
                Label("The camera is turned off for this app", systemImage: "camera")
            } description: {
                Text("You can allow it in Settings.")
            } actions: {
                Button("Open Settings") { if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) } }
            }
        case .missing:
            ContentUnavailableView("The camera can't be used right now", systemImage: "camera")
        }
    }

    private var taken: some View {
        HStack(spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.offset) { index, photo in
                Thumbnail(picture: photo, height: 60)
                    .equatable()
                    .overlay(alignment: .topTrailing) {
                        RemoveButton(name: "Remove photo \(index + 1)") { photos.remove(at: index) }
                    }
            }
            if missed {
                Text("That photo didn't work. Try again.")
            } else if isFull {
                Text("That's the most for one question.").foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .frame(height: 60)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private func take() async {
        guard !isTaking, !isFull else { return }
        isTaking = true
        let photo = await camera.take()
        missed = photo == nil
        if let photo { photos.append(photo) }
        isTaking = false
    }
}

/// The camera on the back. Everything here happens on `queue`, because starting it would block the screen.
final class Camera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    enum State { case starting, running, notAllowed, missing }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "camera")
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var waiting: CheckedContinuation<Data?, Never>?

    #if targetEnvironment(simulator)
    // The simulator has no camera, so made-up photos let the rest be tried.
    private var count = 0

    func start() async -> State { .running }
    func stop() {}

    func take() async -> Data? {
        count += 1
        let picture = await MainActor.run { [count] in
            UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).image { page in
                UIColor.white.setFill()
                page.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
                ("Box \(count)\n\(count * 12) screws" as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 80)])
            }.jpegData(compressionQuality: 0.9)
        }
        return picture.flatMap(Screenshot.prepared)
    }
    #else
    func start() async -> State {
        guard await AVCaptureDevice.requestAccess(for: .video) else { return .notAllowed }
        return await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.open() ? .running : .missing) }
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    /// Nil if it didn't work.
    func take() async -> Data? {
        await withCheckedContinuation { done in
            queue.async {
                // Without a running camera, for example during a call, iOS would end the app here.
                guard self.waiting == nil, self.session.isRunning, let connection = self.output.connection(with: .video),
                      connection.isActive, connection.isEnabled else { return done.resume(returning: nil) }
                // So a photo of a wide page, taken with the phone on its side, is the right way up.
                if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture, connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
                self.waiting = done
                self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
        }
    }

    private func open() -> Bool {
        if session.inputs.isEmpty {
            // The ones with several lenses change to the one for close things by themselves, which helps with small print.
            let kinds: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera]
            guard let device = AVCaptureDevice.DiscoverySession(deviceTypes: kinds, mediaType: .video, position: .back).devices.first,
                  let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(output) else { return false }
            session.beginConfiguration()
            session.sessionPreset = .photo
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
            rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            // These start at the widest view, and the usual one begins where the next lens takes over.
            if let usual = device.virtualDeviceSwitchOverVideoZoomFactors.first, (try? device.lockForConfiguration()) != nil {
                device.videoZoomFactor = CGFloat(truncating: usual)
                device.unlockForConfiguration()
            }
        }
        session.startRunning()
        return session.isRunning
    }
    #endif

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let picture = error == nil ? photo.fileDataRepresentation().flatMap(Screenshot.prepared) : nil
        queue.async { self.finish(picture) }
    }

    /// Always comes last, also when there was no photo.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async { self.finish(nil) }
    }

    private func finish(_ picture: Data?) {
        waiting?.resume(returning: picture)
        waiting = nil
    }
}

private struct CameraPreview: UIViewRepresentable {
    let camera: Camera

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> Screen {
        let screen = Screen()
        screen.backgroundColor = UIColor(white: 0.1, alpha: 1)
        (screen.layer as? AVCaptureVideoPreviewLayer)?.session = camera.session
        return screen
    }

    func updateUIView(_ screen: Screen, context: Context) {}
}
