import SpriteKit
import SwiftUI
import SwayEngine

/// A theme's picture, 16:10, rounded: the preview once taken, playing live
/// while `isLive` (native themes only).
struct ThemePicture: View {
    let item: GalleryItem
    var isLive = false
    var cornerRadius: CGFloat = 10
    @EnvironmentObject private var previews: ThemePreviews
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            item.placeholder
            if let image = previews.images[item.previewKey] {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            if isLive, case .native(let kind) = item {
                LiveTheme(kind: kind, configure: model.weather.configure)
                    .transition(.opacity)
            }
        }
        .aspectRatio(16 / 10, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.black.opacity(0.12), lineWidth: 0.5)
        )
        .animation(.easeInOut(duration: 0.25), value: previews.images[item.previewKey] != nil)
        .animation(.easeInOut(duration: 0.3), value: isLive)
        .onAppear { previews.request(item.previewKey) }
    }
}

/// A theme playing in a small view: laid out at a screen's size and drawn
/// scaled down, following the mouse over it. Exists only while shown.
struct LiveTheme: NSViewRepresentable {
    let kind: ThemeKind
    let configure: (Theme) -> Void

    func makeNSView(context: Context) -> SKView {
        let view = SKView()
        view.ignoresSiblingOrder = true
        view.allowsTransparency = false
        let theme = kind.makeTheme()
        configure(theme)
        let size = ThemePreviews.sceneSize
        let scene = WallpaperScene(size: size, theme: theme)
        scene.scaleMode = .aspectFill
        scene.pointer = { [weak view] in
            guard let view, let window = view.window else { return nil }
            let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            guard view.bounds.contains(point), view.bounds.width > 0 else { return nil }
            let scale = max(view.bounds.width / size.width, view.bounds.height / size.height)
            return CGPoint(
                x: (point.x - (view.bounds.width - size.width * scale) / 2) / scale,
                y: (point.y - (view.bounds.height - size.height * scale) / 2) / scale
            )
        }
        view.presentScene(scene)
        return view
    }

    func updateNSView(_ view: SKView, context: Context) {}

    static func dismantleNSView(_ view: SKView, coordinator: ()) {
        view.presentScene(nil)
    }
}

/// A theme in the gallery's grid: its picture (live while hovered), name and
/// first tag; a click puts it on the desktop.
struct ThemeCard: View {
    let item: GalleryItem
    let isShown: Bool
    let action: () -> Void
    @State private var isHovered = false
    @State private var isLive = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ThemePicture(item: item, isLive: isLive)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: isShown ? 3 : 0)
                    )
                    .overlay(alignment: .topTrailing) {
                        if isShown {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 18))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.accentColor)
                                .padding(8)
                                .shadow(color: .black.opacity(0.25), radius: 3)
                        }
                    }
                    .shadow(color: .black.opacity(isHovered ? 0.22 : 0.08), radius: isHovered ? 12 : 4, y: isHovered ? 6 : 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(item.tags.prefix(2).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .scaleEffect(isHovered ? 1.025 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.blurb)
        .onHover { hovering in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { isHovered = hovering }
            if hovering {
                // Plays only once the mouse rests on it, not while it passes.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if isHovered { isLive = true }
                }
            } else {
                isLive = false
            }
        }
    }
}

/// A short label on a coloured capsule.
struct Tag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
    }
}
