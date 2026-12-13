import SwiftUI
import UIKit

/// Settings › Performance & JIT. Live (experimental) JIT status, the strict/
/// lenient mode picker, and the SideStore JIT guide link.
struct JITSettingsSection: View {
    @StateObject private var jit = JITStatusManager()
    @AppStorage(AppConstants.jitExecutionModeKey) private var modeRaw = JITExecutionMode.allowWithoutJIT.rawValue

    private var mode: JITExecutionMode {
        JITExecutionMode(rawValue: modeRaw)
    }

    var body: some View {
        Section {
            LabeledContent {
                statusLabel
            } label: {
                Label("JIT Status (Experimental)", systemImage: "bolt.fill")
            }

            Picker("JIT Mode", selection: $modeRaw) {
                ForEach(JITExecutionMode.allCases) { option in
                    VStack(alignment: .leading) {
                        Text(option.displayName)
                        Text(option.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(option.rawValue)
                }
            }
            .pickerStyle(.inline)

            Button {
                UIApplication.shared.open(AppConstants.jitGuideURL)
            } label: {
                Label("How to Enable JIT", systemImage: "safari")
            }
        } header: {
            Text("Performance & JIT")
        } footer: {
            Text("JIT detection is experimental: it reads the process's CS_DEBUGGED flag, which a JIT enabler may clear after detaching. Linux/Code projects can also run without JIT, more slowly.")
        }
        .onAppear { jit.refresh() }
    }

    @ViewBuilder private var statusLabel: some View {
        switch jit.state {
        case .enabled:
            Label("JIT Enabled", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .disabled:
            Label("JIT Not Enabled", systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
        case .unknown:
            Label("Unknown", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
    }
}
