import Testing
import Foundation
@testable import EditRunKit

/// The Workstation extension's Linux/Code projects ride on the same store:
/// file validation and load-reconciliation accept code-file extensions beyond
/// `.swift`, while Swift projects behave exactly as before.
@Suite struct ProjectCodeFilesTests {
    private static let codeAllowed: Set<String> =
        ProjectStore.codeFileExtensions.union(ProjectStore.swiftFileExtensions)

    @Test func codeFileNamesValidate() throws {
        for name in ["main.py", "bot.py", "main.js", "main.go", "package.json", "requirements.txt", "README.md", "App.swift"] {
            try ProjectStore.validateFileName(name, existing: [], allowedExtensions: Self.codeAllowed)
        }
        // The strict (Swift-project) validation is unchanged: Foo.txt stays invalid there.
        #expect(throws: ProjectStoreError.self) {
            try ProjectStore.validateFileName("Foo.txt", existing: [])
        }
    }

    @Test func badFileNamesStillThrow() {
        for name in [".hidden.py", "noext", "script.rb", "a/b.py", ""] {
            #expect(throws: ProjectStoreError.self) {
                try ProjectStore.validateFileName(name, existing: [], allowedExtensions: Self.codeAllowed)
            }
        }
    }

    @Test func createWithExplicitCodeFilesRoundTrips() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codefiles-\(UUID().uuidString)", isDirectory: true)
        let store = ProjectStore(root: root)
        let project = try store.create(name: "Bot", files: [
            ("main.py", "print('hi')\n"),
            ("requirements.txt", ""),
        ])
        #expect(project.fileOrder == ["main.py", "requirements.txt"])
        // The host writes the linux_code sidecar right after create (as
        // ProjectListView does); load()/read() key their extension set off it.
        let sidecar = #"{"type":"linux_code","createdAt":"2026-01-01T00:00:00Z"}"#
        try Data(sidecar.utf8).write(to: store.directory(project.id).appendingPathComponent(".workstation.json"))
        // load() reconciles fileOrder with disk: code files survive, the
        // manifest JSON at the root does not leak into the file list.
        let loaded = try store.load(project.id)
        #expect(loaded.fileOrder == ["main.py", "requirements.txt"])
        #expect(try store.read(file: "main.py", in: project.id) == "print('hi')\n")
    }

    @Test func swiftProjectsAreUnchanged() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftproj-\(UUID().uuidString)", isDirectory: true)
        let store = ProjectStore(root: root)
        let project = try store.create(name: "App")
        #expect(try store.load(project.id).fileOrder == ProjectTemplate.blank.files.map(\.name))
    }
}
