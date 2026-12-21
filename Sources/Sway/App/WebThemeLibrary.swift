import Foundation
import SwayEngine

/// A theme made as a web page: a folder with an `index.html` at its root,
/// and optionally a `theme.json` giving its `name` and `author`.
struct WebTheme: Equatable {
    /// The folder's name, unique in the themes folder; what is saved.
    let id: String
    let name: String
    let author: String?
    let folder: URL
    let page: URL

    /// The theme in `folder`, or nil when it has no `index.html`.
    init?(folder: URL) {
        let folder = folder.standardizedFileURL
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("index.html").path) else {
            return nil
        }
        let info = (try? Data(contentsOf: folder.appendingPathComponent("theme.json")))
            .flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
        self.folder = folder
        page = folder.appendingPathComponent("index.html")
        id = folder.lastPathComponent
        name = info?.name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? folder.lastPathComponent
        author = info?.author?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }

    /// Any page, named however (`SWAY_WEB_THEME`).
    init(page: URL) {
        self.page = page.standardizedFileURL
        folder = self.page.deletingLastPathComponent()
        id = folder.lastPathComponent
        name = self.page.lastPathComponent
        author = nil
    }

    private struct Info: Decodable {
        var name: String?
        var author: String?
    }
}

/// The web themes the user has: the subfolders of
/// `~/Library/Application Support/Sway/Themes/`.
enum WebThemeLibrary {
    static let folder: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Sway/Themes", isDirectory: true)
    }()

    /// Makes the themes folder if it is missing.
    static func ensureFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Every theme in the folder, by name.
    static func themes() -> [WebTheme] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return folders
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap(WebTheme.init(folder:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static let installedTemplatesKey = "webTemplatesInstalled"

    /// Copies the themes bundled with the app (`Resources/WebThemes`) into
    /// the themes folder, each once: one the user deleted stays deleted, and
    /// one they edited is never overwritten. Loose files (the guide,
    /// `THEMES.md`) are copied again each launch, so they stay current.
    static func installTemplates() {
        let manager = FileManager.default
        guard let bundled = Bundle.main.url(forResource: "WebThemes", withExtension: nil),
              let entries = try? manager.contentsOfDirectory(
                at: bundled, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
              ) else { return }
        ensureFolder()
        let isFolder = { (url: URL) in (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        for file in entries where !isFolder(file) {
            let destination = folder.appendingPathComponent(file.lastPathComponent)
            try? manager.removeItem(at: destination)
            try? manager.copyItem(at: file, to: destination)
        }
        var installed = Set(UserDefaults.standard.stringArray(forKey: installedTemplatesKey) ?? [])
        for template in entries where isFolder(template) && !installed.contains(template.lastPathComponent) {
            let destination = folder.appendingPathComponent(template.lastPathComponent, isDirectory: true)
            if !manager.fileExists(atPath: destination.path) {
                try? manager.copyItem(at: template, to: destination)
            }
            installed.insert(template.lastPathComponent)
        }
        UserDefaults.standard.set(installed.sorted(), forKey: installedTemplatesKey)
    }

    static func theme(id: String) -> WebTheme? {
        WebTheme(folder: folder.appendingPathComponent(id, isDirectory: true))
    }
}

/// What the wallpaper shows: a native theme or a web theme.
enum Aesthetic: Equatable {
    case native(ThemeKind)
    case web(WebTheme)

    private static let webDefaultsKey = "webTheme"

    /// The saved choice. A web theme is saved by its folder's name next to
    /// the native theme, which stays saved as it was; a web theme whose
    /// folder is gone falls back to the native one.
    /// `SWAY_WEB_THEME` overrides it.
    static var saved: Aesthetic {
        get {
            if let page = WebWallpaperView.pageOverride {
                return .web(WebTheme(page: page))
            }
            if let id = UserDefaults.standard.string(forKey: webDefaultsKey), let theme = WebThemeLibrary.theme(id: id) {
                return .web(theme)
            }
            return .native(ThemeKind.saved)
        }
        set {
            switch newValue {
            case .native(let kind):
                ThemeKind.saved = kind
                UserDefaults.standard.removeObject(forKey: webDefaultsKey)
            case .web(let theme):
                UserDefaults.standard.set(theme.id, forKey: webDefaultsKey)
            }
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
