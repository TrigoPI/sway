import CoreMediaIO
import CoreVideo
import Foundation
import IOKit.audio

/// The Sway Camera. It has two streams: a sink SwayCam feeds its composited
/// frames into, and a source the apps using the camera read. The source runs
/// on its own clock at a steady 30 fps, repeating the last frame SwayCam sent
/// while the next is late, and shows a placeholder while SwayCam sends none.
///
/// While an app uses the camera, the device's `inUseProperty` reads "1":
/// SwayCam watches it, to film only then. Nothing here runs otherwise.
final class CameraDevice: NSObject, CMIOExtensionDeviceSource {
    /// How SwayCam finds the camera, and leaves it out of those it films with.
    /// The same as `VirtualCamera.deviceID` in SwayCam.
    static let deviceID = UUID(uuidString: "1A469D05-7D84-4181-B20F-6E2B7EBA6ABF")!
    /// "1" while an app reads the source stream, else "0". SwayCam reads it
    /// as the property `sinu`, global scope, main element.
    static let inUseProperty = CMIOExtensionProperty(rawValue: "4cc_sinu_glob_0000")

    static let width: Int32 = 1280
    static let height: Int32 = 720
    static let frameDuration = CMTime(value: 1, timescale: 30)

    private enum Tuning {
        /// How often the sink is asked for SwayCam's next frame: twice the
        /// frame rate, so a frame waits at most half a frame to be taken.
        static let sinkInterval: DispatchTimeInterval = .microseconds(16_667)
        /// After this long without a frame from SwayCam, the placeholder shows.
        static let staleAfter: UInt64 = 1_000_000_000
    }

    private(set) var device: CMIOExtensionDevice!
    private var source: SourceStream!
    private var sink: SinkStream!

    /// Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "SwayCamExtension.frames", qos: .userInteractive)
    private var sourceTimer: DispatchSourceTimer?
    private var sinkTimer: DispatchSourceTimer?
    private var sinkClient: CMIOExtensionClient?
    private var consuming = false
    private var latest: CVPixelBuffer?
    private var latestTime: UInt64 = 0
    private var latestFormat: CMVideoFormatDescription?
    private lazy var placeholder = Placeholder.make(width: Int(Self.width), height: Int(Self.height))
    private var inUse = false

    override init() {
        super.init()
        device = CMIOExtensionDevice(localizedName: "Sway Camera", deviceID: Self.deviceID,
                                     legacyDeviceID: Self.deviceID.uuidString, source: self)

        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_32BGRA,
                                       width: Self.width, height: Self.height, extensions: nil,
                                       formatDescriptionOut: &description)
        guard let description else { fatalError("Could not describe the camera's format") }
        let format = CMIOExtensionStreamFormat(formatDescription: description,
                                               maxFrameDuration: Self.frameDuration,
                                               minFrameDuration: Self.frameDuration,
                                               validFrameDurations: nil)

        source = SourceStream(localizedName: "Sway Camera", streamID: UUID(), format: format, device: self)
        sink = SinkStream(localizedName: "Sway Camera Input", streamID: UUID(), format: format, device: self)
        do {
            try device.addStream(source.stream)
            try device.addStream(sink.stream)
        } catch {
            fatalError("Could not add the camera's streams: \(error)")
        }
    }

    // MARK: - Properties

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceTransportType, .deviceModel, Self.inUseProperty]
    }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            result.transportType = kIOAudioDeviceTransportTypeVirtual
        }
        if properties.contains(.deviceModel) {
            result.model = "Sway Camera"
        }
        if properties.contains(Self.inUseProperty) {
            let inUse = queue.sync { self.inUse }
            result.setPropertyState(Self.state(inUse), forProperty: Self.inUseProperty)
        }
        return result
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    private static func state(_ inUse: Bool) -> CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: (inUse ? "1" : "0") as NSString)
    }

    // MARK: - Source: what the apps read

    func startSource() {
        queue.async { [self] in
            guard sourceTimer == nil else { return }
            setInUse(true)
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: Self.frameDuration.seconds, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.sendFrame() }
            timer.resume()
            sourceTimer = timer
        }
    }

    func stopSource() {
        queue.async { [self] in
            sourceTimer?.cancel()
            sourceTimer = nil
            setInUse(false)
        }
    }

    private func setInUse(_ value: Bool) {
        guard inUse != value else { return }
        inUse = value
        device.notifyPropertiesChanged([Self.inUseProperty: Self.state(value)])
    }

    private func sendFrame() {
        let now = Self.hostTimeNow()
        let fresh = latest != nil && now &- latestTime < Tuning.staleAfter
        guard let buffer = fresh ? latest : placeholder else { return }

        if latestFormat.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: buffer) }) ?? true {
            latestFormat = nil
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                         formatDescriptionOut: &latestFormat)
        }
        guard let format = latestFormat else { return }
        var timing = CMSampleTimingInfo(
            duration: Self.frameDuration,
            presentationTimeStamp: CMTime(value: CMTimeValue(now), timescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                 formatDescription: format, sampleTiming: &timing,
                                                 sampleBufferOut: &sample)
        guard let sample else { return }
        source.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: now)
    }

    // MARK: - Sink: what SwayCam feeds

    func startSink(client: CMIOExtensionClient) {
        queue.async { [self] in
            sinkClient = client
            guard sinkTimer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: Tuning.sinkInterval, leeway: .milliseconds(2))
            timer.setEventHandler { [weak self] in self?.consume() }
            timer.resume()
            sinkTimer = timer
        }
    }

    func stopSink() {
        queue.async { [self] in
            sinkTimer?.cancel()
            sinkTimer = nil
            sinkClient = nil
            latest = nil
        }
    }

    private func consume() {
        guard let client = sinkClient, !consuming else { return }
        consuming = true
        sink.stream.consumeSampleBuffer(from: client) { [weak self] sample, sequence, _, hasMore, _ in
            guard let self else { return }
            self.queue.async {
                self.consuming = false
                guard let sample, self.sinkClient != nil else { return }
                let now = Self.hostTimeNow()
                if let buffer = CMSampleBufferGetImageBuffer(sample) {
                    self.latest = buffer
                    self.latestTime = now
                }
                self.sink.stream.notifyScheduledOutputChanged(
                    CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: now)
                )
                if hasMore { self.consume() }
            }
        }
    }

    private static func hostTimeNow() -> UInt64 {
        UInt64(max(0, CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1_000_000_000))
    }
}
