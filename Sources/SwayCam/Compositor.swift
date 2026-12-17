import CoreImage
import CoreVideo
import Metal

/// Lays the cut-out person over the theme, mirrored like a selfie view, into
/// a pixel buffer the size of the camera's frame. That buffer is what a
/// virtual camera would send on.
final class Compositor {
    private let context: CIContext
    private var pool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(commandQueue: MTLCommandQueue) {
        context = CIContext(mtlCommandQueue: commandQueue, options: [.cacheIntermediates: false])
    }

    /// The rect of the background, in its own pixels, that fills the camera's
    /// frame: the middle part when their shapes differ.
    static func crop(of background: CGSize, toFill frame: CGSize) -> CGRect {
        let scale = max(frame.width / background.width, frame.height / background.height)
        let size = CGSize(width: frame.width / scale, height: frame.height / scale)
        return CGRect(
            x: (background.width - size.width) / 2, y: (background.height - size.height) / 2,
            width: size.width, height: size.height
        )
    }

    /// - Parameter personOpacity: below 1, the theme shows through the person.
    func compose(camera: CVPixelBuffer, mask: CVPixelBuffer, background: CIImage,
                 personOpacity: CGFloat = 1) -> CVPixelBuffer? {
        let person = CIImage(cvPixelBuffer: camera).oriented(.upMirrored)
        let frame = person.extent
        guard frame.width > 0, frame.height > 0, let output = makeBuffer(size: frame.size) else { return nil }

        let maskImage = CIImage(cvPixelBuffer: mask).oriented(.upMirrored)
        var fittedMask = maskImage.transformed(by: CGAffineTransform(
            scaleX: frame.width / maskImage.extent.width,
            y: frame.height / maskImage.extent.height
        ))
        if personOpacity < 1 {
            fittedMask = fittedMask.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: personOpacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: personOpacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: personOpacity, w: 0),
            ])
        }

        let crop = Self.crop(of: background.extent.size, toFill: frame.size)
        let scale = frame.width / crop.width
        let fittedBackground = background
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale)))

        let composite = person.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: fittedBackground,
            kCIInputMaskImageKey: fittedMask,
        ])
        context.render(composite, to: output, bounds: frame, colorSpace: colorSpace)
        return output
    }

    private func makeBuffer(size: CGSize) -> CVPixelBuffer? {
        if pool == nil || poolSize != size {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            poolSize = size
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
