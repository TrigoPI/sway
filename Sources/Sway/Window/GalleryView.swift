import SwiftUI
import SwayEngine
import UniformTypeIdentifiers

/// The theme on the desktop in a large card, then every theme to pick from.
struct GalleryView: View {
    @ObservedObject var model: AppModel
    @State private var isDropTargeted = false

    var body: some View {
        SectionPage(title: "Your Desktop", subtitle: "Pick a look. Hover over a theme to see it move, and move the mouse over it.") {
            FeaturedTheme(item: GalleryItem(model.aesthetic))

            ThemeGrid(title: "Built In") {
                ForEach(ThemeKind.allCases, id: \.self) { kind in
                    card(.native(kind))
                }
            }

            ThemeGrid(title: "Web Themes") {
                ForEach(model.webThemes, id: \.page) { theme in
                    card(.web(theme))
                }
                ImportCard(isTargeted: isDropTargeted) { model.importTheme() }
            }
        }
        .themeDrop(model: model, isTargeted: $isDropTargeted)
        .onAppear { model.refreshWebThemes() }
    }

    private func card(_ item: GalleryItem) -> some View {
        ThemeCard(item: item, isShown: item.aesthetic == model.aesthetic) {
            withAnimation(.easeInOut(duration: 0.3)) { model.show(item.aesthetic) }
        }
    }
}

/// The theme on the desktop: a large picture, live while hovered, with all
/// that is said about it.
private struct FeaturedTheme: View {
    let item: GalleryItem
    @State private var isLive = false

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            ThemePicture(item: item, isLive: isLive, cornerRadius: 14)
                .frame(maxWidth: 380)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                .onHover { isLive = $0 }
            VStack(alignment: .leading, spacing: 10) {
                Label("On your desktop", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.green)
                Text(item.title)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .contentTransition(.opacity)
                Text(item.blurb)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(item.tags, id: \.self) { Tag(text: $0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        )
        .id(item.id)
    }
}

/// A titled grid of theme cards.
private struct ThemeGrid<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 18, alignment: .top)],
                      alignment: .leading, spacing: 20) {
                content
            }
        }
    }
}

/// The last card of the web themes: imports one, or takes one dropped.
struct ImportCard: View {
    let isTargeted: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(isTargeted ? 0.18 : (isHovered ? 0.08 : 0.04)))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .foregroundStyle(isTargeted ? Color.accentColor : .secondary.opacity(0.5))
                    VStack(spacing: 6) {
                        Image(systemName: isTargeted ? "arrow.down.circle.fill" : "plus.circle")
                            .font(.system(size: 26))
                            .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                        Text(isTargeted ? "Drop to install" : "Import Theme…")
                            .font(.callout.weight(.medium))
                    }
                }
                .aspectRatio(16 / 10, contentMode: .fit)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a theme")
                        .font(.headline)
                    Text("A folder or a .sway file")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }
}

extension View {
    /// Installs a theme folder or `.sway` file dropped on the view.
    func themeDrop(model: AppModel, isTargeted: Binding<Bool>) -> some View {
        onDrop(of: [.fileURL], isTargeted: isTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { model.install(from: url, confirm: false) }
            }
            return true
        }
    }
}
