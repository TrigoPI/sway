import CoreImage
import Metal
import SpriteKit
import SwayEngine

/// Renders a theme off screen, into a Metal texture, one frame at a time:
/// the camera's frames drive it, not a display link. This is what a virtual
/// camera has to do, since nothing of it is on screen.
final class ThemeRenderer {
    /// The theme's scene, in points, as if it covered a small screen.
    static let sceneSize = CGSize(width: 1280, height: 720)
    /// Pixels per point, as on a Retina screen, which the themes assume when
    /// they have no window to ask.
    static let scale = 2

    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    private let renderer: SKRenderer
    private let texture: MTLTexture
    private let pass = MTLRenderPassDescriptor()
    private(set) var scene: WallpaperScene

    /// Where the person moves, in scene coordinates; the scene reads it each frame.
    var pointer: CGPoint?

    /// What the person covers, in scene coordinates.
    var personAreas: [CGRect] = [] {
        didSet { scene.personAreas = personAreas }
    }

    /// Outlines the person areas, to check them by eye.
    var showsPersonAreas = false {
        didSet { scene.showsObstacles = showsPersonAreas }
    }

    init(theme: Theme) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            fatalError("No Metal device")
        }
        self.device = device
        commandQueue = queue
        renderer = SKRenderer(device: device)

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: Int(Self.sceneSize.width) * Self.scale,
            height: Int(Self.sceneSize.height) * Self.scale,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            fatalError("Could not make the render texture")
        }
        self.texture = texture
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        scene = WallpaperScene(size: Self.sceneSize, theme: theme)
        setUp(scene)
    }

    func setTheme(_ theme: Theme) {
        scene = WallpaperScene(size: Self.sceneSize, theme: theme)
        setUp(scene)
    }

    private func setUp(_ scene: WallpaperScene) {
        scene.pointer = { [weak self] in self?.pointer }
        scene.personAreas = personAreas
        scene.showsObstacles = showsPersonAreas
        renderer.scene = scene
        let color = scene.backgroundColor.usingColorSpace(.sRGB) ?? .black
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: color.redComponent, green: color.greenComponent,
            blue: color.blueComponent, alpha: 1
        )
    }

    /// Steps the scene to `time` and draws it.
    /// - Returns: the frame, upright, its extent the texture's size in pixels.
    func render(at time: TimeInterval) -> CIImage {
        renderer.update(atTime: time)
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return CIImage.empty() }
        renderer.render(
            withViewport: CGRect(x: 0, y: 0, width: texture.width, height: texture.height),
            commandBuffer: commandBuffer,
            renderPassDescriptor: pass
        )
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        let image = CIImage(mtlTexture: texture, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
            ?? CIImage.empty()
        // Metal's rows run top down, Core Image's bottom up.
        return image.oriented(.downMirrored)
    }
}
