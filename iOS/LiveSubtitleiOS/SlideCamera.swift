import AVFoundation
import CoreImage
import LiveSubtitleCore
import SwiftUI

/// スライドを撮るカメラ。写真撮影ではなく映像の 1 コマを保存する。
/// 日本向けの iPhone は写真撮影のシャッター音を消せず、セッション中に鳴らしたくないため。
final class SlideCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// スライドの文字が読める範囲で、容量を抑える。
    private static let jpegQuality = 0.7

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "slide-camera")
    private let lock = NSLock()
    private var latestFrame: CVPixelBuffer?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var isConfigured = false
    private let context = CIContext()

    func start() {
        queue.async { [self] in
            if !isConfigured { configure() }
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    /// 端末の向きに合わせて回転した、直近のコマの JPEG。
    func capture() -> Data? {
        guard let frame = lock.withLock({ latestFrame }) else { return nil }
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        let orientation: CGImagePropertyOrientation = switch Int(angle) {
        case 90: .right
        case 180: .down
        case 270: .left
        default: .up
        }
        let image = CIImage(cvPixelBuffer: frame).oriented(orientation)
        return context.jpegRepresentation(
            of: image,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: Self.jpegQuality]
        )
    }

    private func configure() {
        isConfigured = true
        // 字幕の録音に使っているオーディオセッションをカメラに書き換えさせない。
        session.automaticallyConfiguresApplicationAudioSession = false
        session.sessionPreset = .hd1920x1080
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else { return }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.withLock { latestFrame = frame }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var coordinator: AVCaptureDevice.RotationCoordinator?
        private var observation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, coordinator == nil,
                  let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            else { return }
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            self.coordinator = coordinator
            previewLayer.connection?.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelPreview
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coordinator, _ in
                DispatchQueue.main.async {
                    self?.previewLayer.connection?.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelPreview
                }
            }
        }
    }
}

/// スライドを撮る画面。撮っている間も字幕を追えるよう、最新の字幕を重ねて出す。
struct SlideCameraSheet: View {
    private static let toastDuration: Duration = .seconds(2)
    private static let thumbnailSize: CGFloat = 56

    private enum ShotResult: Equatable {
        case saved(TimeInterval)
        case failed
    }

    @ObservedObject var model: SubtitleModel
    @StateObject private var camera = SlideCamera()
    @State private var lastShot: UIImage?
    @State private var result: ShotResult?
    @State private var flash = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: camera.session).ignoresSafeArea()
            Color.white.opacity(flash ? 0.6 : 0).ignoresSafeArea().allowsHitTesting(false)
            VStack {
                if let line = model.lines.last {
                    Text(line.japanese ?? line.english)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.6), in: .rect(cornerRadius: 10))
                        .padding()
                }
                Spacer()
                if let result {
                    toast(for: result)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                HStack {
                    Button("完了") { dismiss() }
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: Self.thumbnailSize)
                    Spacer()
                    Button(action: shoot) {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 72, height: 72)
                            .overlay(Circle().fill(.white).padding(8))
                    }
                    .accessibilityLabel("スライドを撮る")
                    Spacer()
                    thumbnail
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .animation(.easeOut(duration: 0.25), value: result)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    private var thumbnail: some View {
        ZStack(alignment: .topTrailing) {
            if let lastShot {
                Image(uiImage: lastShot)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white, lineWidth: 2))
                Text("\(model.slideCount)")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 6)
                    .background(.yellow, in: .capsule)
                    .foregroundStyle(.black)
                    .offset(x: 6, y: -6)
            } else {
                Color.clear.frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
            }
        }
    }

    private func toast(for result: ShotResult) -> some View {
        let (text, icon, color): (String, String, Color) = switch result {
        case .saved(let time):
            ("保存しました（\(Duration.seconds(time).formatted(.time(pattern: .hourMinuteSecond)))）", "checkmark.circle.fill", .green)
        case .failed:
            ("撮れませんでした。もう一度押してください", "exclamationmark.triangle.fill", .red)
        }
        return Label(text, systemImage: icon)
            .font(.callout.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(color.opacity(0.85), in: .capsule)
            .padding(.bottom, 12)
    }

    private func shoot() {
        let feedback = UINotificationFeedbackGenerator()
        guard let jpeg = camera.capture(), let time = model.addSlide(jpeg) else {
            feedback.notificationOccurred(.error)
            show(.failed)
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        lastShot = UIImage(data: jpeg)
        flash = true
        withAnimation(.easeOut(duration: 0.3)) { flash = false }
        show(.saved(time))
    }

    private func show(_ newResult: ShotResult) {
        result = newResult
        Task {
            try? await Task.sleep(for: Self.toastDuration)
            if result == newResult { result = nil }
        }
    }
}
