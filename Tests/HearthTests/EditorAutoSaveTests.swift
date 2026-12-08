import Foundation
import Testing
@testable import Hearth

@MainActor
@Suite(.serialized)
struct EditorAutoSaveTests {
    private func withMode(_ mode: EditorAutoSave, _ body: () async throws -> Void) async rethrows {
        let before = UserDefaults.standard.string(forKey: EditorAutoSave.key)
        EditorAutoSave.current = mode
        defer { UserDefaults.standard.set(before, forKey: EditorAutoSave.key) }
        try await body()
    }

    @Test func savesAfterAPauseWithoutOverwritingForeignChanges() async throws {
        let dir = try temporaryFolder("hearth-autosave")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mine = dir.appendingPathComponent("a.txt"), theirs = dir.appendingPathComponent("b.txt")
        try "one\n".write(to: mine, atomically: true, encoding: .utf8)
        try "one\n".write(to: theirs, atomically: true, encoding: .utf8)
        try await withMode(.afterDelay) {
            let editor = EditorStore(layout: LayoutStore())
            var refreshed = 0
            editor.didAutoSave = { refreshed += 1 }
            let a = editor.document(for: mine), b = editor.document(for: theirs)
            // Someone else (an agent) writes b.txt after it was opened.
            try await Task.sleep(for: .milliseconds(1100))
            try "agent\n".write(to: theirs, atomically: true, encoding: .utf8)
            a.text = "mine\n"
            b.text = "mine\n"
            try await Task.sleep(for: EditorAutoSave.delay + .milliseconds(500))
            #expect(try String(contentsOf: mine, encoding: .utf8) == "mine\n")
            #expect(!a.isDirty)
            #expect(try String(contentsOf: theirs, encoding: .utf8) == "agent\n", "Foreign change overwritten")
            #expect(b.isDirty && b.changedOnDisk)
            #expect(refreshed == 1)
        }
    }

    @Test func focusModeWaitsForAFocusChange() async throws {
        let dir = try temporaryFolder("hearth-autosave")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.txt")
        try "one\n".write(to: file, atomically: true, encoding: .utf8)
        try await withMode(.onFocusChange) {
            let editor = EditorStore(layout: LayoutStore())
            let doc = editor.document(for: file)
            doc.text = "two\n"
            try await Task.sleep(for: EditorAutoSave.delay + .milliseconds(300))
            #expect(doc.isDirty)
            editor.focusChanged()
            #expect(!doc.isDirty)
            #expect(try String(contentsOf: file, encoding: .utf8) == "two\n")
        }
    }

    @Test func offNeverSaves() async throws {
        let dir = try temporaryFolder("hearth-autosave")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.txt")
        try "one\n".write(to: file, atomically: true, encoding: .utf8)
        try await withMode(.off) {
            let editor = EditorStore(layout: LayoutStore())
            let doc = editor.document(for: file)
            doc.text = "two\n"
            editor.focusChanged()
            try await Task.sleep(for: EditorAutoSave.delay + .milliseconds(300))
            #expect(doc.isDirty)
        }
    }

    @Test func sandboxIsOnUnlessSwitchedOff() throws {
        let old = try JSONDecoder().decode(SandboxSettings.self, from: Data(#"{"domains":["a.example.com"]}"#.utf8))
        #expect(old.enabled, "Existing settings without the key must keep the sandbox")
        var off = SandboxSettings()
        off.enabled = false
        let back = try JSONDecoder().decode(SandboxSettings.self, from: JSONEncoder().encode(off))
        #expect(!back.enabled)
    }
}
