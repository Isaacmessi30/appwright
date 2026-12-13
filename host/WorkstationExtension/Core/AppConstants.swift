import Foundation

/// Single source for URLs, filenames and storage-path constants used by the
/// Workstation extension. Anything that may need swapping later lives here.
enum AppConstants {
    /// SideStore's JIT guide. Swap in one place if the docs move.
    static let jitGuideURL = URL(string: "https://docs.sidestore.io/docs/advanced/jit")!

    /// Sidecar metadata file stored inside each project folder.
    static let sidecarFileName = ".workstation.json"

    /// Phase 2 Gate C placeholders. These stay nil until the project owner has
    /// built a Debian ARM64 image with OpenCode pre-installed, hosted it, and
    /// recorded its real SHA-256. Never invent a URL or hash here.
    static let linuxImageURL: URL? = nil
    static let linuxImageSHA256: String? = nil

    /// UserDefaults/@AppStorage key for the JIT execution preference.
    static let jitExecutionModeKey = "jitExecutionMode"
}
