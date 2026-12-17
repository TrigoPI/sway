import Foundation
import SystemExtensions

/// Installs the camera extension inside SwayCam, or replaces an older one.
/// macOS only does so for an app in /Applications, and asks the user to
/// allow it once, in System Settings › General › Login Items & Extensions.
final class ExtensionInstaller: NSObject, OSSystemExtensionRequestDelegate {
    enum State: Equatable {
        case idle
        case installing
        case needsApproval
        case installed
        case failed(String)
    }

    /// Called on the main thread.
    var onChange: ((State) -> Void)?
    private(set) var state = State.idle {
        didSet { onChange?(state) }
    }

    /// The extension's bundle identifier: SwayCam's, plus ".extension".
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "") + ".extension" }

    static var isInApplications: Bool {
        Bundle.main.bundleURL.deletingLastPathComponent().path == "/Applications"
    }

    func install() {
        guard Self.isInApplications else {
            state = .failed("Move SwayCam to the Applications folder to install the camera.")
            return
        }
        state = .installing
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Self.identifier,
                                                                 queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func request(_ request: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        state = .needsApproval
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        state = .installed
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        state = .failed(error.localizedDescription)
    }
}
