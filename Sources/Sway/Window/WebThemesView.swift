import SwiftUI

/// The web themes installed: put one on the desktop, show it in the Finder,
/// move it to the Trash; import more, and how to make one.
struct WebThemesView: View {
    @ObservedObject var model: AppModel
    @EnvironmentObject private var previews: ThemePreviews
    @State private var isDropTargeted = false

    var body: some View {
        SectionPage(
            title: "Web Themes",
            subtitle: "A web theme is a web page shown as your wallpaper. It runs offline and reads only its own folder."
        ) {
            HStack(spacing: 10) {
                Button { model.importTheme() } label: {
                    Label("Import Theme…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                Button { model.openThemesFolder() } label: {
                    Label("Open Themes Folder", systemImage: "folder")
                }
                Button(action: reload) {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reads the themes folder again, and the theme on the desktop from its files.")
            }
            .controlSize(.large)

            SettingsGroup(title: "Installed") {
                if model.webThemes.isEmpty {
                    Text("No web themes yet. Import one, or drop a .sway file here.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(24)
                }
                ForEach(Array(model.webThemes.enumerated()), id: \.element.page) { index, theme in
                    row(theme, isLast: index == model.webThemes.count - 1)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: isDropTargeted ? 2 : 0)
                    .padding(.top, 26)
            )

            SettingsGroup(title: "Make your own") {
                SettingsRow(
                    symbol: "chevron.left.forwardslash.chevron.right",
                    tint: .orange,
                    title: "Write a theme in HTML, canvas or WebGL",
                    detail: "Sway hands your page the icons, the mouse and the sun. Start from one of the themes above, and share yours as a .sway file.",
                    showsDivider: false
                ) {
                    Button("Read the Guide") { model.openThemesGuide() }
                }
            }
        }
        .themeDrop(model: model, isTargeted: $isDropTargeted)
        .onAppear { model.refreshWebThemes() }
    }

    private func row(_ theme: WebTheme, isLast: Bool) -> some View {
        let item = GalleryItem.web(theme)
        let isShown = model.isShown(theme)
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                ThemePicture(item: item, cornerRadius: 6)
                    .frame(width: 96)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.name).font(.headline)
                    Text(theme.author.map { "By \($0)" } ?? theme.id)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isShown {
                    Label("On your desktop", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                } else {
                    Button("Use") { model.show(.web(theme)) }
                }
                Menu {
                    Button("Show in Finder") { model.reveal(theme) }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { model.trash(theme) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if !isLast {
                Divider().padding(.leading, 124)
            }
        }
    }

    private func reload() {
        for theme in model.webThemes {
            previews.forget(GalleryItem.web(theme).previewKey)
        }
        model.reloadThemes()
    }
}
