import EditRunKit
import SwiftUI
import UIKit

/// What the New Project sheet hands back: the workspace kind plus the chosen
/// starter (SwiftUI template for `.iosSwift`, code template for `.linuxCode`).
struct NewProjectChoice {
    let type: ProjectType
    let swiftTemplate: ProjectTemplate
    let codeTemplate: CodeTemplate?

    /// The files a project of this choice starts with.
    var files: [(name: String, contents: String)] {
        switch type {
        case .iosSwift: swiftTemplate.files
        case .linuxCode: (codeTemplate ?? .pythonScript).files
        }
    }
}

/// New Project: pick iOS App vs. Linux/Code, a name and a starter template.
/// Creating a Linux/Code project passes the JIT gate (see `JITGate`): strict
/// mode blocks without JIT, lenient mode shows the exact reminder first.
struct NewProjectSheet: View {
    let onCreate: (String, NewProjectChoice) throws -> Void
    /// Opens Settings from the blocked-JIT alert (the sheet dismisses first).
    var onOpenSettings: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type: ProjectType = .iosSwift
    @State private var template: ProjectTemplate
    @State private var codeTemplate: CodeTemplate = .pythonScript
    @State private var errorMessage: String?
    @StateObject private var jit = JITStatusManager()
    @AppStorage(AppConstants.jitExecutionModeKey) private var modeRaw = JITExecutionMode.allowWithoutJIT.rawValue
    @State private var showingJITBlocked = false
    @State private var showingJITWarning = false

    init(initialTemplate: ProjectTemplate = .blank,
         onCreate: @escaping (String, NewProjectChoice) throws -> Void,
         onOpenSettings: (() -> Void)? = nil) {
        self.onCreate = onCreate
        self.onOpenSettings = onOpenSettings
        _template = State(initialValue: initialTemplate)
    }

    private var mode: JITExecutionMode { JITExecutionMode(rawValue: modeRaw) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Project Type") {
                    ForEach(ProjectType.allCases) { option in
                        TypeRow(type: option, isSelected: type == option) { type = option }
                    }
                }
                Section("Name") {
                    TextField("Name", text: $name)
                        .submitLabel(.done)
                }
                if type == .iosSwift {
                    Section("Template") {
                        ForEach(ProjectTemplate.allCases, id: \.self) { option in
                            PickerRow(name: option.name, summary: option.summary,
                                      isSelected: template == option) { template = option }
                        }
                    }
                } else {
                    Section("Template") {
                        ForEach(CodeTemplate.allCases) { option in
                            PickerRow(name: option.name, summary: option.summary,
                                      isSelected: codeTemplate == option) { codeTemplate = option }
                        }
                    }
                }
            }
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: createTapped).disabled(!NameDraft.isSubmittable(name))
                }
            }
            .alert("JIT Required", isPresented: $showingJITBlocked) {
                Button("How to Enable JIT") { UIApplication.shared.open(AppConstants.jitGuideURL) }
                Button("Open Settings") {
                    dismiss()
                    onOpenSettings?()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your settings are configured to only run with JIT enabled. Please enable JIT or change this in Settings.")
            }
            .alert("JIT Recommended", isPresented: $showingJITWarning) {
                Button("How to Enable JIT") { UIApplication.shared.open(AppConstants.jitGuideURL) }
                Button("Continue Without JIT") { createProject() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(JITGate.warningMessage)
            }
            .alert("Couldn't Create Project", isPresented: isShowingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.large])
    }

    private var isShowingError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func createTapped() {
        guard type == .linuxCode else { createProject(); return }
        jit.refresh()
        switch JITGate.decide(state: jit.state, mode: mode) {
        case .proceed: createProject()
        case .blocked: showingJITBlocked = true
        case .needsWarning: showingJITWarning = true
        }
    }

    private func createProject() {
        do {
            try onCreate(name, NewProjectChoice(type: type, swiftTemplate: template,
                                                codeTemplate: type == .linuxCode ? codeTemplate : nil))
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TypeRow: View {
    let type: ProjectType
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                Image(systemName: type.symbolName)
                    .foregroundStyle(type == .iosSwift ? .blue : .purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text(type.displayName).font(.body).foregroundStyle(Color.primary)
                    Text(type == .iosSwift
                         ? "Build & test native iOS apps and export .ipa files. No JIT required."
                         : "Full Linux environment with OpenCode, Python, Node.js, and terminal. JIT recommended.")
                        .font(.subheadline).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct PickerRow: View {
    let name: String
    let summary: String
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body).foregroundStyle(Color.primary)
                    Text(summary).font(.subheadline).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
