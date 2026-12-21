import Foundation
import UniformTypeIdentifiers

/// Copies a web theme into the themes folder: from a folder, or from a
/// `.sway` file, a zip with the theme's `index.html` at its root or in a
/// single top folder (what Finder's Compress makes of a folder).
enum WebThemeInstaller {
    /// A `.sway` file (declared in Info.plist).
    static let fileType = UTType(exportedAs: "io.github.trigopi.sway.theme", conformingTo: .zip)

    enum Tuning {
        /// The most a theme may take once unpacked.
        static let maximumSize = 200 * 1024 * 1024
    }

    enum Failure: LocalizedError {
        case notATheme
        case tooLarge
        case unreadable

        var errorDescription: String? {
            switch self {
            case .notATheme: return "There is no index.html at its top."
            case .tooLarge: return "It takes more than \(Tuning.maximumSize / 1024 / 1024) MB."
            case .unreadable: return "It could not be read."
            }
        }
    }

    /// A theme ready to install, unpacked into a temporary folder.
    struct Candidate {
        /// Its folder's name once installed, from the file's or folder's name.
        let id: String
        /// Its name, from its theme.json or its folder.
        let name: String
        fileprivate let source: URL
        fileprivate let temporary: URL?

        /// Whether a theme with the same folder name is installed already.
        var replacesExisting: Bool {
            FileManager.default.fileExists(atPath: WebThemeLibrary.folder.appendingPathComponent(id).path)
        }

        /// Removes what was unpacked, when the theme is not installed.
        func discard() {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
        }
    }

    /// Reads `url`, a folder or a `.sway` (or `.zip`) file.
    static func prepare(_ url: URL) throws -> Candidate {
        let id = url.deletingPathExtension().lastPathComponent
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw Failure.unreadable
        }
        if isDirectory.boolValue {
            let root = try themeRoot(in: url)
            guard size(of: root) <= Tuning.maximumSize else { throw Failure.tooLarge }
            return Candidate(id: id, name: name(of: root, id: id), source: root, temporary: nil)
        }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("Sway-\(UUID().uuidString)", isDirectory: true)
        do {
            try unzip(url, into: temporary)
            removeLinks(in: temporary)
            guard size(of: temporary) <= Tuning.maximumSize else { throw Failure.tooLarge }
            let root = try themeRoot(in: temporary)
            return Candidate(id: id, name: name(of: root, id: id), source: root, temporary: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Copies the candidate into the themes folder, replacing a theme with
    /// the same folder name.
    static func install(_ candidate: Candidate) throws -> WebTheme {
        defer { candidate.discard() }
        WebThemeLibrary.ensureFolder()
        let destination = WebThemeLibrary.folder.appendingPathComponent(candidate.id, isDirectory: true)
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.copyItem(at: candidate.source, to: destination)
        removeLinks(in: destination)
        guard let theme = WebTheme(folder: destination) else { throw Failure.notATheme }
        return theme
    }

    // MARK: - Helpers

    /// The folder holding `index.html`: `folder` itself, or its only
    /// subfolder (ignoring hidden ones and `__MACOSX`).
    private static func themeRoot(in folder: URL) throws -> URL {
        let manager = FileManager.default
        if manager.fileExists(atPath: folder.appendingPathComponent("index.html").path) {
            return folder
        }
        let entries = (try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        let folders = entries.filter {
            $0.lastPathComponent != "__MACOSX"
                && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if entries.count == folders.count, folders.count == 1,
           manager.fileExists(atPath: folders[0].appendingPathComponent("index.html").path) {
            return folders[0]
        }
        throw Failure.notATheme
    }

    /// The name its theme.json gives, else the name it will be installed under.
    private static func name(of root: URL, id: String) -> String {
        guard let theme = WebTheme(folder: root), theme.name != root.lastPathComponent else { return id }
        return theme.name
    }

    private static func unzip(_ file: URL, into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", file.path, folder.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Failure.unreadable }
    }

    /// A theme reads only its own folder: a symbolic link could point out of it.
    private static func removeLinks(in folder: URL) {
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return }
        for case let url as URL in walker
        where (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            try? manager.removeItem(at: url)
        }
    }

    private static func size(of folder: URL) -> Int {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in walker {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }
}
