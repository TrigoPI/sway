import AVFoundation
import CoreImage
import os
import Vision

/// The camera, cut out: each frame from the camera is segmented (Vision
/// finds the person) on the capture queue, then handed to the main thread
/// with the person's mask and where they moved.
///
/// Frames arriving while the main thread still works on the last one are
/// dropped, so a slow step lowers the frame rate instead of adding delay.
final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Frame {
        let camera: CVPixelBuffer
        let mask: CVPixelBuffer
        /// Where the person moved since the last frame, 0…1 from the top-left
        /// of the camera's (unmirrored) image; nil while they keep still.
        let motion: CGPoint?
        let segmentationTime: TimeInterval
    }

    /// Called on the main thread; call `done` once the frame is drawn.
    var onFrame: ((Frame, _ done: @escaping () -> Void) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "SwayCam.capture", qos: .userInteractive)
    private let output = AVCaptureVideoDataOutput()
    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = Tuning.quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    private let busy = OSAllocatedUnfairLock(initialState: false)
    private var previousMask: [UInt8] = []

    private enum Tuning {
        /// `.fast` is cheaper and coarser, `.accurate` too slow for video.
        static let quality: VNGeneratePersonSegmentationRequest.QualityLevel = {
            switch ProcessInfo.processInfo.environment["SWAY_CAM_QUALITY"] {
            case "fast": .fast
            case "accurate": .accurate
            default: .balanced
            }
        }()
        /// Mask pixels read, one in `step` each way, to find the motion.
        static let step = 4
        /// Share of the read pixels that must change to count as moving, so
        /// the mask's flicker at the edges is not taken for motion.
        static let minimumMotion = 0.004
    }

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices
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

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let camera = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let wasBusy = busy.withLock { busy in
            defer { busy = true }
            return busy
        }
        guard !wasBusy else { return }

        let start = CACurrentMediaTime()
        let handler = VNImageRequestHandler(cvPixelBuffer: camera, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let mask = request.results?.first?.pixelBuffer else {
            busy.withLock { $0 = false }
            return
        }
        let frame = Frame(
            camera: camera,
            mask: mask,
            motion: motion(in: mask),
            segmentationTime: CACurrentMediaTime() - start
        )
        DispatchQueue.main.async { [weak self] in
            guard let self, let onFrame else { return }
            onFrame(frame) { self.busy.withLock { $0 = false } }
        }
    }

    /// The centre of what changed in the mask since the last frame: a hand
    /// waving moves it, the whole body standing still does not.
    private func motion(in mask: CVPixelBuffer) -> CGPoint? {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let rowBytes = CVPixelBufferGetBytesPerRow(mask)
        let pixels = base.assumingMemoryBound(to: UInt8.self)

        let columns = width / Tuning.step
        let rows = height / Tuning.step
        let first = previousMask.count != columns * rows
        if first { previousMask = Array(repeating: 0, count: columns * rows) }

        var sumX = 0, sumY = 0, changed = 0
        for row in 0..<rows {
            let line = pixels + row * Tuning.step * rowBytes
            for column in 0..<columns {
                let value: UInt8 = line[column * Tuning.step] > 127 ? 1 : 0
                let index = row * columns + column
                if value != previousMask[index] {
                    sumX += column
                    sumY += row
                    changed += 1
                    previousMask[index] = value
                }
            }
        }
        guard !first, Double(changed) >= Tuning.minimumMotion * Double(columns * rows) else { return nil }
        return CGPoint(
            x: (CGFloat(sumX) / CGFloat(changed) + 0.5) / CGFloat(columns),
            y: (CGFloat(sumY) / CGFloat(changed) + 0.5) / CGFloat(rows)
        )
    }
}
