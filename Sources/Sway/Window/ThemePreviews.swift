import AppKit
import CoreImage
import Metal
import SpriteKit
import SwayEngine

/// Pictures of the themes for the Sway window, taken when first asked for
/// and kept while the window is open.
///
/// A native theme is built off screen at a screen's size, stepped eight
/// seconds so it settles, and drawn once by `SKRenderer` (as SwayCam does);
/// the Meadow gets the weather on the desktop. A web theme shows its folder's
/// `preview.png` (or `.jpg`), else its page is loaded off screen and
/// captured once it has had time to draw. One picture is taken at a time,
/// each on its own turn of the run loop, so the window stays responsive.
final class ThemePreviews: ObservableObject {
    /// The size themes are laid out at for a preview: a 16:10 screen.
    static let sceneSize = CGSize(width: 1440, height: 900)
    /// The pictures' size in pixels: sharp on a Retina screen at the size the
    /// gallery's largest card shows them.
    private static let imageWidth: CGFloat = 960

    enum Key: Hashable {
        case native(ThemeKind)
        case web(id: String, page: URL)
    }

    @Published private(set) var images: [Key: NSImage] = [:]

    /// Hands a native theme what the desktop's would get (the weather).
    private let configure: (Theme) -> Void
    private var queue: [Key] = []
    private var isWorking = false
    private lazy var renderer = NativeRenderer()
    /// The web page being captured, kept alive until it is.
    private var webCapture: (window: NSWindow, view: WebWallpaperView)?

    init(configure: @escaping (Theme) -> Void) {
        self.configure = configure
    }

    /// Takes `key`'s picture if it has none and is not waiting for one.
    func request(_ key: Key) {
        guard images[key] == nil, !queue.contains(key) else { return }
        queue.append(key)
        next()
    }

    /// Takes the picture of `key` again (a web theme whose files changed).
    func forget(_ key: Key) {
        guard images[key] != nil else { return }
        images[key] = nil
        request(key)
    }

    private func next() {
        guard !isWorking, !queue.isEmpty else { return }
        isWorking = true
        let key = queue.removeFirst()
        DispatchQueue.main.async { [weak self] in
            self?.take(key) { [weak self] image in
                guard let self else { return }
                if let image { images[key] = image }
                isWorking = false
                next()
            }
        }
    }

    private func take(_ key: Key, done: @escaping (NSImage?) -> Void) {
        switch key {
        case .native(let kind):
            let theme = kind.makeTheme()
            configure(theme)
            done(renderer?.picture(of: theme, size: Self.sceneSize, width: Self.imageWidth))
        case .web(_, let page):
            let folder = page.deletingLastPathComponent()
            for name in ["preview.png", "preview.jpg", "preview.jpeg"] {
                if let image = NSImage(contentsOf: folder.appendingPathComponent(name)) {
                    done(image)
                    return
                }
            }
            capture(page, done: done)
        }
    }

    /// Loads `page` in a window nobody sees and captures it after a moment.
    private func capture(_ page: URL, done: @escaping (NSImage?) -> Void) {
        guard let screen = NSScreen.main else {
            done(nil)
            return
        }
        let view = WebWallpaperView(screen: screen, page: page, clock: SunClock(coordinate: nil))
        // Off every screen, so it shows nowhere; WebKit still draws it for
        // the snapshot.
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -30000, y: -30000), size: screen.frame.size),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        webCapture = (window, view)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            view.snapshot { image in
                self?.webCapture?.window.close()
                self?.webCapture = nil
                done(image.map { Self.scaled($0, width: Self.imageWidth) })
            }
        }
    }

    private static func scaled(_ image: NSImage, width: CGFloat) -> NSImage {
        guard image.size.width > width else { return image }
        let size = NSSize(width: width, height: (image.size.height * width / image.size.width).rounded())
        return NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }
}

/// Draws a theme's scene once, off screen.
private final class NativeRenderer {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let context: CIContext

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        context = CIContext(mtlDevice: device)
    }

    /// `theme` laid out at `size` points and stepped eight seconds at 20 Hz,
    /// drawn `width` pixels wide.
    func picture(of theme: Theme, size: CGSize, width: CGFloat) -> NSImage? {
        let scene = WallpaperScene(size: size, theme: theme)
        let renderer = SKRenderer(device: device)
        renderer.scene = scene

        let pixels = CGSize(width: width, height: (width * size.height / size.width).rounded())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(pixels.width), height: Int(pixels.height), mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let color = theme.backgroundColor.usingColorSpace(.sRGB) ?? .black
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: 1
        )
        // Steps it as the screen would at its idle rate, so schools spread
        // and things settle, drawing the first frames (SpriteKit loads
        // textures and shaders as it first draws them) and the last.
        let steps = 160
        for step in 0...steps {
            renderer.update(atTime: TimeInterval(step) / 20)
            guard step < 4 || step == steps else { continue }
            guard let commands = queue.makeCommandBuffer() else { return nil }
            renderer.render(
                withViewport: CGRect(origin: .zero, size: pixels),
                commandBuffer: commands,
                renderPassDescriptor: pass
            )
            commands.commit()
            if step == steps { commands.waitUntilCompleted() }
        }

        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let image = CIImage(mtlTexture: texture, options: [.colorSpace: sRGB]),
              // Metal's rows run top down, Core Image's bottom up.
              let picture = context.createCGImage(image.oriented(.downMirrored), from: image.extent, format: .RGBA8, colorSpace: sRGB)
        else { return nil }
        return NSImage(cgImage: picture, size: NSSize(width: pixels.width / 2, height: pixels.height / 2))
    }
}

extension ThemePreviews.Key {
    init(_ aesthetic: Aesthetic) {
        switch aesthetic {
        case .native(let kind): self = .native(kind)
        case .web(let theme): self = .web(id: theme.id, page: theme.page)
        }
    }
}
