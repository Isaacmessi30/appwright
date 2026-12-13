import SwiftUI

/// The small pill on each Projects-hub row naming the workspace kind.
struct ProjectTypeBadge: View {
    let type: ProjectType

    var body: some View {
        Label(type.displayName, systemImage: type.symbolName)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(fill))
            .accessibilityLabel("Project type: \(type.displayName)")
    }

    private var fill: Color {
        switch type {
        case .iosSwift: .blue
        case .linuxCode: .purple
        }
    }
}
