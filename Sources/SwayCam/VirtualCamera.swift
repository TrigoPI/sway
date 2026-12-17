import CoreMediaIO
import CoreVideo
import Foundation

/// The Sway Camera seen from SwayCam, through CoreMediaIO: whether an app is
/// using it, and its sink, where SwayCam enqueues the frames it composites.
///
/// The camera only exists once its extension is installed and approved;
/// until then this waits for it to appear.
final class VirtualCamera {
    /// The same as `CameraDevice.deviceID` in the extension.
    static let deviceID = "1A469D05-7D84-4181-B20F-6E2B7EBA6ABF"

    /// Called on the main thread when an app starts or stops using the camera.
    var onInUseChange: ((Bool) -> Void)?
    private(set) var inUse = false

    private var device: CMIOObjectID?
    private var sinkStream: CMIOStreamID?
    private var queue: CMSimpleQueue?
    private var format: CMVideoFormatDescription?

    private static let inUseAddress = address(fourCC("sinu"))
    private static let devicesAddress = address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))

    init() {
        var devices = Self.devicesAddress
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &devices, .main) { [weak self] _, _ in
            self?.findDevice()
        }
        findDevice()
    }

    var isInstalled: Bool { device != nil }

    /// Starts the sink, so frames can be sent. Does nothing until the camera exists.
    func startSink() {
        guard queue == nil, let device, let sinkStream else { return }
        var unmanaged: Unmanaged<CMSimpleQueue>?
        let status = CMIOStreamCopyBufferQueue(sinkStream, { _, _, _ in }, nil, &unmanaged)
        guard status == noErr, let unmanaged else { return }
        queue = unmanaged.takeRetainedValue()
        if CMIODeviceStartStream(device, sinkStream) != noErr {
            queue = nil
        }
    }

    func stopSink() {
        guard queue != nil, let device, let sinkStream else { return }
        CMIODeviceStopStream(device, sinkStream)
        CMIOStreamCopyBufferQueue(sinkStream, nil, nil, nil)
        queue = nil
    }

    /// Hands a frame to the camera, unless its queue is full: then the
    /// camera is behind and this frame is dropped.
    func send(_ buffer: CVPixelBuffer) {
        guard let queue, CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) else { return }
        if format.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: buffer) }) ?? true {
            format = nil
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                         formatDescriptionOut: &format)
        }
        guard let format else { return }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                 formatDescription: format, sampleTiming: &timing,
                                                 sampleBufferOut: &sample)
        guard let sample else { return }
        CMSimpleQueueEnqueue(queue, element: Unmanaged.passRetained(sample).toOpaque())
    }

    // MARK: - Finding the camera

    private func findDevice() {
        let found = Self.objects(CMIOObjectID(kCMIOObjectSystemObject), Self.devicesAddress)
            .first { Self.string($0, Self.address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceUID))) == Self.deviceID }
        guard found != device else { return }
        if let device {
            var inUse = Self.inUseAddress
            CMIOObjectRemovePropertyListenerBlock(device, &inUse, .main, nil)
        }
        stopSink()
        device = found
        sinkStream = nil
        guard let found else { return setInUse(false) }

        // The sink is the stream data goes into: direction 0 ("output"
        // seen from the app). The source, which apps read, is 1; reading it
        // here would count SwayCam as an app using the camera.
        let streams = Self.objects(found, Self.address(CMIOObjectPropertySelector(kCMIODevicePropertyStreams)))
        sinkStream = streams.first {
            Self.uint32($0, Self.address(CMIOObjectPropertySelector(kCMIOStreamPropertyDirection))) == 0
        }

        var inUse = Self.inUseAddress
        CMIOObjectAddPropertyListenerBlock(found, &inUse, .main) { [weak self] _, _ in
            self?.readInUse()
        }
        readInUse()
    }

    private func readInUse() {
        guard let device else { return }
        setInUse(Self.string(device, Self.inUseAddress) == "1")
    }

    private func setInUse(_ value: Bool) {
        guard inUse != value else { return }
        inUse = value
        onInUseChange?(value)
    }

    // MARK: - CoreMediaIO properties

    private static func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: selector,
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
    }

    private static func fourCC(_ code: String) -> CMIOObjectPropertySelector {
        code.utf8.reduce(0) { $0 << 8 | CMIOObjectPropertySelector($1) }
    }

    private static func objects(_ object: CMIOObjectID, _ address: CMIOObjectPropertyAddress) -> [CMIOObjectID] {
        var address = address
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func string(_ object: CMIOObjectID, _ address: CMIOObjectPropertyAddress) -> String? {
        var address = address
        guard CMIOObjectHasProperty(object, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let status = withUnsafeMutablePointer(to: &value) {
            CMIOObjectGetPropertyData(object, &address, 0, nil,
                                      UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &used, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint32(_ object: CMIOObjectID, _ address: CMIOObjectPropertyAddress) -> UInt32? {
        var address = address
        var value: UInt32 = 0
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, 4, &used, &value) == noErr else { return nil }
        return value
    }
}
