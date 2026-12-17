import AVFoundation
import CoreImage
import os
import Vision

/// The camera, cut out: each frame from the camera is segmented (Vision
/// finds the person) on the capture queue, then handed to the main thread
/// with the person's mask and where they moved.
///
/// The two overlap: the next frame is segmented while the main thread draws
/// the last, so a frame takes the longer of the two steps, not their sum.
/// Frames arriving while segmentation is busy are dropped by the capture
/// output, and a segmented frame is dropped if the main thread is still
/// drawing, so a slow step lowers the frame rate instead of adding delay.
final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Frame {
        let camera: CVPixelBuffer
        let mask: CVPixelBuffer
        /// Where the person moved since the last frame, 0…1 from the top-left
        /// of the camera's (unmirrored) image; nil while they keep still.
        let motion: CGPoint?
        /// The cells of a grid over the image the person mostly covers,
        /// 0…1 from the top-left of the camera's (unmirrored) image.
        let silhouette: [CGRect]
        let segmentationTime: TimeInterval
    }

    /// How finely the person is cut out. Measured on a MacBook Air during a
    /// FaceTime call: `.fast` segments in about 10 ms and keeps 30 fps;
    /// `.balanced` draws a cleaner edge but takes about 40 ms, so 23-27 fps
    /// and twice the CPU. `.accurate` is too slow for video.
    enum Quality: String, CaseIterable {
        case fast, balanced

        var title: String {
            switch self {
            case .fast: "Fast (30 fps)"
            case .balanced: "Balanced (Sharper Edges)"
            }
        }

        fileprivate var level: VNGeneratePersonSegmentationRequest.QualityLevel {
            switch self {
            case .fast: .fast
            case .balanced: .balanced
            }
        }
    }

    var quality: Quality = .fast {
        didSet {
            let level = quality.level
            queue.async { [request] in request.qualityLevel = level }
        }
    }

    /// Called on the main thread; call `done` once the frame is drawn.
    var onFrame: ((Frame, _ done: @escaping () -> Void) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "SwayCam.capture", qos: .userInteractive)
    private let output = AVCaptureVideoDataOutput()
    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .fast
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    /// Whether the main thread is still drawing the last frame.
    private let drawing = OSAllocatedUnfairLock(initialState: false)
    private var previousMask: [UInt8] = []

    private enum Tuning {
        /// The grid the silhouette is cut into: square cells on a 16:9
        /// camera, about the size of a desktop icon in the scene.
        static let gridColumns = 16
        static let gridRows = 9
        /// Share of a cell the person must cover for it to count.
        static let cellCoverage = 0.4
        /// Mask pixels read, one in `step` each way, to find the motion and
        /// the silhouette.
        static let step = 4
        /// Share of the read pixels that must change to count as moving, so
        /// the mask's flicker at the edges is not taken for motion.
        static let minimumMotion = 0.004
    }

    /// The cameras to film with: all but the Sway Camera, which shows
    /// what SwayCam films.
    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices.filter { $0.uniqueID != VirtualCamera.deviceID }
    }

    func start(device: AVCaptureDevice) throws {
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        let input = try AVCaptureDeviceInput(device: device)
        if session.canAddInput(input) { session.addInput(input) }
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        if session.outputs.isEmpty {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(output)
        }
        session.commitConfiguration()
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    /// Turns the camera off; `start` turns it on again.
    func stop() {
        queue.async { [session, weak self] in
            if session.isRunning { session.stopRunning() }
            self?.previousMask = []
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let camera = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let start = CACurrentMediaTime()
        let handler = VNImageRequestHandler(cvPixelBuffer: camera, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let mask = request.results?.first?.pixelBuffer else { return }
        let (motion, silhouette) = read(mask)
        let frame = Frame(
            camera: camera,
            mask: mask,
            motion: motion,
            silhouette: silhouette,
            segmentationTime: CACurrentMediaTime() - start
        )
        let wasDrawing = drawing.withLock { drawing in
            defer { drawing = true }
            return drawing
        }
        guard !wasDrawing else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let onFrame else { return self.drawing.withLock { $0 = false } }
            onFrame(frame) { self.drawing.withLock { $0 = false } }
        }
    }

    /// Reads the mask once for two things: the centre of what changed since
    /// the last frame (a hand waving moves it, the whole body standing still
    /// does not), and the grid cells the person covers.
    private func read(_ mask: CVPixelBuffer) -> (motion: CGPoint?, silhouette: [CGRect]) {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return (nil, []) }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let rowBytes = CVPixelBufferGetBytesPerRow(mask)
        let pixels = base.assumingMemoryBound(to: UInt8.self)

        let columns = width / Tuning.step
        let rows = height / Tuning.step
        let first = previousMask.count != columns * rows
        if first { previousMask = Array(repeating: 0, count: columns * rows) }

        var covered = [Int](repeating: 0, count: Tuning.gridColumns * Tuning.gridRows)
        var sampled = covered
        var sumX = 0, sumY = 0, changed = 0
        for row in 0..<rows {
            let line = pixels + row * Tuning.step * rowBytes
            let cellRow = row * Tuning.gridRows / rows
            for column in 0..<columns {
                let value: UInt8 = line[column * Tuning.step] > 127 ? 1 : 0
                let cell = cellRow * Tuning.gridColumns + column * Tuning.gridColumns / columns
                sampled[cell] += 1
                covered[cell] += Int(value)
                let index = row * columns + column
                if value != previousMask[index] {
                    sumX += column
                    sumY += row
                    changed += 1
                    previousMask[index] = value
                }
            }
        }
        var silhouette: [CGRect] = []
        let cellSize = CGSize(width: 1 / CGFloat(Tuning.gridColumns), height: 1 / CGFloat(Tuning.gridRows))
        for cell in covered.indices where sampled[cell] > 0
            && Double(covered[cell]) >= Tuning.cellCoverage * Double(sampled[cell]) {
            silhouette.append(CGRect(
                x: CGFloat(cell % Tuning.gridColumns) * cellSize.width,
                y: CGFloat(cell / Tuning.gridColumns) * cellSize.height,
                width: cellSize.width, height: cellSize.height
            ))
        }

        guard !first, Double(changed) >= Tuning.minimumMotion * Double(columns * rows) else {
            return (nil, silhouette)
        }
        let motion = CGPoint(
            x: (CGFloat(sumX) / CGFloat(changed) + 0.5) / CGFloat(columns),
            y: (CGFloat(sumY) / CGFloat(changed) + 0.5) / CGFloat(rows)
        )
        return (motion, silhouette)
    }
}
