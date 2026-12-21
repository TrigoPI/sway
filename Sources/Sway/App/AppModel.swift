import AppKit
import Combine
import SwayEngine

/// What the user chose and what can be done about it, shared by the menu bar
/// menu and the Sway window so both always show the same: the aesthetic, the
/// web themes installed, the weather and the icon areas' outlines. The app
/// delegate turns changes into windows. Used on the main thread only.
final class AppModel: ObservableObject {
    /// What the desktop shows. Read once the bundled web themes are
    /// installed, so one saved is found.
    @Published private(set) var aesthetic: Aesthetic
    /// The web themes in the themes folder, by name; looked for again by
    /// `refreshWebThemes()`.
    @Published private(set) var webThemes: [WebTheme] = []
    /// Outlines the icon areas on a native theme, to check them by eye.
    @Published var showsIconAreas = false {
        didSet { onIconAreasChange?() }
    }

    let weather = WeatherController()

    /// Called when the desktop must show another aesthetic, or the same one
    /// again from its files.
    var onAestheticChange: (() -> Void)?
    var onIconAreasChange: (() -> Void)?
    /// Called when the weather or its place changes.
    var onWeatherChange: (() -> Void)?
    /// Called the first time ever Location Services are refused.
    var onLocationDenied: (() -> Void)?

    init() {
        WebThemeLibrary.installTemplates()
        aesthetic = .saved
        webThemes = WebThemeLibrary.themes()
        weather.onChange = { [weak self] in
            self?.objectWillChange.send()
            self?.onWeatherChange?()
        }
        weather.onLocationDenied = { [weak self] in self?.onLocationDenied?() }
    }

    // MARK: - The aesthetic

    func show(_ new: Aesthetic) {
        guard new != aesthetic else { return }
        aesthetic = new
        Aesthetic.saved = new
        onAestheticChange?()
    }

    func isShown(_ theme: WebTheme) -> Bool {
        if case .web(let current) = aesthetic { return current.page == theme.page }
        return false
    }

    /// Looks for the web themes in the themes folder again.
    func refreshWebThemes() {
        let found = WebThemeLibrary.themes()
        if found != webThemes { webThemes = found }
    }

    /// Lists the web themes again and loads the one shown from its files,
    /// after they changed; one whose folder is gone gives way to the native
    /// theme.
    func reloadThemes() {
        refreshWebThemes()
        guard case .web(let theme) = aesthetic else { return }
        if theme.page == WebWallpaperView.pageOverride?.standardizedFileURL {
            onAestheticChange?()
        } else if let fresh = WebThemeLibrary.theme(id: theme.id) {
            aesthetic = .web(fresh)
            onAestheticChange?()
        } else {
            show(.native(ThemeKind.saved))
        }
    }

    // MARK: - Installing web themes

    /// Picks a theme's folder or `.sway` file and installs it.
    func importTheme() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Import Theme"
        panel.message = "Choose a theme’s folder (with an index.html) or a .sway file."
        panel.prompt = "Import"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, WebThemeInstaller.fileType, .zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install(from: url, confirm: false)
    }

    /// Installs the theme at `url` and shows it. A theme is code, run
    /// offline in its own folder: one opened from the Finder is installed
    /// only once the user agrees.
    func install(from url: URL, confirm: Bool) {
        NSApp.activate()
        let candidate: WebThemeInstaller.Candidate
        do {
            candidate = try WebThemeInstaller.prepare(url)
        } catch {
            alert("“\(url.lastPathComponent)” is not a Sway theme.", error.localizedDescription)
            return
        }

        var question: String?
        if candidate.replacesExisting {
            question = "A theme called “\(candidate.id)” is installed already. Replace it with this one?"
        } else if confirm {
            question = "Install the theme “\(candidate.name)”? A theme is a web page: it runs offline and reads only its own files."
        }
        if let question {
            let ask = NSAlert()
            ask.messageText = question
            ask.addButton(withTitle: candidate.replacesExisting ? "Replace" : "Install")
            ask.addButton(withTitle: "Cancel")
            guard ask.runModal() == .alertFirstButtonReturn else {
                candidate.discard()
                return
            }
        }

        do {
            let theme = try WebThemeInstaller.install(candidate)
            refreshWebThemes()
            // Show it even when it replaced the theme on screen.
            aesthetic = .native(ThemeKind.saved)
            show(.web(theme))
        } catch {
            alert("“\(candidate.name)” could not be installed.", error.localizedDescription)
        }
    }

    func openThemesFolder() {
        WebThemeLibrary.ensureFolder()
        NSWorkspace.shared.open(WebThemeLibrary.folder)
    }

    /// Opens `THEMES.md`, the guide to making a theme, copied into the
    /// themes folder at each launch.
    func openThemesGuide() {
        let guide = WebThemeLibrary.folder.appendingPathComponent("THEMES.md")
        if FileManager.default.fileExists(atPath: guide.path) {
            NSWorkspace.shared.open(guide)
        } else {
            openThemesFolder()
        }
    }

    func reveal(_ theme: WebTheme) {
        NSWorkspace.shared.activateFileViewerSelecting([theme.folder])
    }

    /// Moves a web theme's folder to the Trash, once the user agrees; the
    /// desktop falls back to the native theme if it showed it.
    func trash(_ theme: WebTheme) {
        NSApp.activate()
        let ask = NSAlert()
        ask.messageText = "Move “\(theme.name)” to the Trash?"
        ask.informativeText = "Its folder goes to the Trash, where you can get it back."
        ask.addButton(withTitle: "Move to Trash")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: theme.folder, resultingItemURL: nil)
        } catch {
            alert("“\(theme.name)” could not be moved to the Trash.", error.localizedDescription)
            return
        }
        refreshWebThemes()
        if isShown(theme) { show(.native(ThemeKind.saved)) }
    }

    func alert(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    // MARK: - Weather

    /// Asks the user for a city in an alert, and looks it up.
    func askForLocation(message: String? = nil) {
        // A menu bar app is not active: bring the alert to the front.
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Set Location"
        alert.informativeText = message
            ?? "Type a city: the Meadow theme shows its weather, sunrise and sunset."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "City"
        field.stringValue = weather.place?.name ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Set")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        findPlace(named: name) { [weak self] failure in
            if let failure { self?.askForLocation(message: failure) }
        }
    }

    /// Looks up a city and makes it the weather's place.
    /// - Parameter done: nil once set, else what went wrong, to show.
    func findPlace(named name: String, done: @escaping (String?) -> Void) {
        OpenMeteo.findPlace(named: name) { [weak self] result in
            switch result {
            case .success(let place):
                self?.weather.place = place
                done(nil)
            case .failure(OpenMeteo.Failure.notFound):
                done("No place called “\(name)” was found. Try another spelling, or a larger city nearby.")
            case .failure:
                done("“\(name)” could not be looked up. Check the connection and try again.")
            }
        }
    }

    func setWeather(_ choice: WeatherController.Choice) {
        weather.choice = choice
    }

    func useMyLocation() {
        weather.place = nil
    }
}
