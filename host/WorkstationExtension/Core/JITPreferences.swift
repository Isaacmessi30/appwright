import Foundation

/// How strictly the Linux/Code workspace requires JIT. Persisted with
/// `@AppStorage(AppConstants.jitExecutionModeKey)`.
enum JITExecutionMode: String, CaseIterable, Identifiable {
    /// Default: warn once, then let the user continue in degraded (no-JIT) mode.
    case allowWithoutJIT = "allow_without_jit"
    /// Strict: Linux/Code projects cannot be created or opened without JIT.
    case requireJITOnly = "require_jit_only"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .allowWithoutJIT: "Allow Running Without JIT"
        case .requireJITOnly: "Only Run With JIT"
        }
    }

    var subtitle: String {
        switch self {
        case .allowWithoutJIT: "Uses interpreter fallback when JIT is off. Slower performance."
        case .requireJITOnly: "Blocks Linux/VM workspaces unless JIT is active."
        }
    }

    init(rawValue: String) {
        self = JITExecutionMode(rawValue: rawValue) ?? .allowWithoutJIT
    }
}

/// What a JIT gate should do before creating/opening a `linuxCode` project.
enum JITGateDecision: Equatable {
    /// JIT confirmed on: proceed silently.
    case proceed
    /// Strict mode and JIT not confirmed: block, show the guide/settings alert.
    case blocked
    /// Lenient mode and JIT not confirmed: show the exact reminder, then proceed
    /// if the user chooses "Continue Without JIT".
    case needsWarning
}

enum JITGate {
    static func decide(state: JITDetectionState, mode: JITExecutionMode) -> JITGateDecision {
        if state == .enabled { return .proceed }
        switch mode {
        case .requireJITOnly: return .blocked
        case .allowWithoutJIT: return .needsWarning
        }
    }

    /// The exact reminder copy for the lenient path. Do not paraphrase.
    static let warningMessage =
        "You have no JIT enabled, which drastically reduces performance. In order for everything to be smooth, please enable JIT. You can still run without JIT, but performance is reduced and not all functions will be enabled."
}
