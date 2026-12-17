import CoreImage
import CoreVideo
import Metal

/// Lays the cut-out person over the theme into a 1280×720 pixel buffer: the
/// frame the Sway Camera sends. It is not mirrored, as a real camera's is
/// not: the apps mirror their own preview.
final class Compositor {
    /// The Sway Camera's frame: the camera's image and the theme are both
    /// scaled to fill it.
    static let outputSize = CGSize(width: 1280, height: 720)

    private let context: CIContext
    private var pool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(commandQueue: MTLCommandQueue) {
        context = CIContext(mtlCommandQueue: commandQueue, options: [.cacheIntermediates: false])
    }

    /// The rect of an image, in its own pixels, that fills a frame: the
    /// middle part when their shapes differ.
    static func crop(of image: CGSize, toFill frame: CGSize) -> CGRect {
        let scale = max(frame.width / image.width, frame.height / image.height)
        let size = CGSize(width: frame.width / scale, height: frame.height / scale)
        return CGRect(
            x: (image.width - size.width) / 2, y: (image.height - size.height) / 2,
            width: size.width, height: size.height
        )
    }

    /// - Parameter personOpacity: below 1, the theme shows through the person.
    func compose(camera: CVPixelBuffer, mask: CVPixelBuffer, background: CIImage,
                 personOpacity: CGFloat = 1) -> CVPixelBuffer? {
        let size = Self.outputSize
        let cameraImage = CIImage(cvPixelBuffer: camera)
        guard cameraImage.extent.width > 0, cameraImage.extent.height > 0,
              let output = makeBuffer(size: size) else { return nil }

        let maskImage = CIImage(cvPixelBuffer: mask)
        var fittedMask = Self.fill(
            maskImage.transformed(by: CGAffineTransform(
                scaleX: cameraImage.extent.width / maskImage.extent.width,
                y: cameraImage.extent.height / maskImage.extent.height
            )),
            size
        )
        if personOpacity < 1 {
            fittedMask = fittedMask.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: personOpacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: personOpacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: personOpacity, w: 0),
            ])
        }

        let composite = Self.fill(cameraImage, size).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: Self.fill(background, size),
            kCIInputMaskImageKey: fittedMask,
        ])
        context.render(composite, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        return output
    }

    /// The image, its extent starting at zero, cropped and scaled to fill `size`.
    private static func fill(_ image: CIImage, _ size: CGSize) -> CIImage {
        let crop = crop(of: image.extent.size, toFill: size)
        let scale = size.width / crop.width
        return image
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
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
