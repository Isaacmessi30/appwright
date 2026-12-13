import Darwin
import Foundation
import UIKit

/// Result of asking the kernel whether this process currently has JIT mapped.
///
/// `.unknown` is a first-class state, not a failure: `CS_DEBUGGED` reflects a
/// debugger being attached, and JIT enablers (StikDebug and friends) attach via
/// the debug server and may detach afterwards, so a cleared flag does not prove
/// JIT is absent. The UI labels this detection "Experimental".
enum JITDetectionState: Equatable {
    case enabled
    case disabled
    case unknown
}

/// Runtime JIT detection via `csops(CS_OPS_STATUS)`, checking `CS_DEBUGGED`.
@MainActor
final class JITStatusManager: ObservableObject {
    @Published private(set) var state: JITDetectionState = .unknown

    init() {
        refresh()
        // The returned token is intentionally not stored/removed: the closure
        // captures self weakly, so it is inert after deinit, and removing the
        // observer from a @MainActor class's deinit is not allowed.
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var isJITEnabled: Bool { state == .enabled }

    /// Re-reads the process flags. Safe to call whenever the user returns from a
    /// JIT enabler — the foreground refresh covers the common path.
    func refresh() {
        // CS_OPS_STATUS = 0, CS_DEBUGGED = 0x10000000 (sys/codesign.h). Numeric
        // literals: Swift's Darwin overlay does not reliably export the names.
        var flags: uint32_t = 0
        let result = withUnsafeMutableBytes(of: &flags) { bytes in
            csops(getpid(), 0, bytes.baseAddress, MemoryLayout<uint32_t>.size)
        }
        guard result == 0 else {
            state = .unknown
            return
        }
        state = (flags & 0x1000_0000) != 0 ? .enabled : .disabled
    }
}
