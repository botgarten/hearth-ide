import Foundation
import Testing
@testable import Hearth

/// "Discard all" / "Reset" in the editor: reverting the hunks must give back the index version.
struct InlineDiffTests {
    private static let cases: [(name: String, index: String, worktree: String)] = [
        ("several edits", "a\nb\nc\nd\ne\nf\n", "a\nB\nc\nd\nE\nE2\nf\n"),
        ("append at end", "a\nb\n", "a\nb\nc\nd\n"),
        ("delete at start", "a\nb\nc\n", "c\n"),
        ("delete at end", "a\nb\nc\n", "a\n"),
        ("delete and insert", "a\nb\nc\nd\n", "x\na\nc\nd\ny\n"),
        ("index without final newline", "a\nb", "a\nb\nc\n"),
        ("worktree drops final newline", "a\nb\n", "a\nB"),
        ("both without final newline", "a\nb", "a\nX"),
        ("emptied", "a\nb\n", ""),
        ("from empty", "", "a\nb\n"),
        ("old single line without newline emptied", "a", ""),
    ]

    @Test(arguments: cases.indices)
    func discardAllRestoresTheIndex(_ i: Int) async throws {
        let c = Self.cases[i]
        let dir = try temporaryFolder("hearth-inline")
        defer { try? FileManager.default.removeItem(at: dir) }
        func git(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-c", "user.email=t@example.test", "-c", "user.name=Tess"] + args
            p.currentDirectoryURL = dir
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            try require(p.terminationStatus == 0, "git \(args.joined(separator: " ")) failed")
        }
        let file = dir.appendingPathComponent("f.txt")
        try git(["init", "-q", "-b", "main"])
        try c.index.write(to: file, atomically: true, encoding: .utf8)
        try git(["add", "f.txt"])
        try c.worktree.write(to: file, atomically: true, encoding: .utf8)

        let diff = await InlineDiff.load(file: file, root: dir.path)
        try require(!diff.hunks.isEmpty, "\(c.name): no hunks")
        let reverted = InlineDiff.revertingAll(diff.hunks, in: c.worktree)
        #expect(reverted == c.index, "\(c.name): \(reverted.debugDescription) != \(c.index.debugDescription)")
        // "Reset" one change at a time (in the order the review offers them) ends at the same place.
        var text = c.worktree
        var hunks = diff.hunks
        while let h = hunks.first {
            text = InlineDiff.reverting(h, in: text)
            try text.write(to: file, atomically: true, encoding: .utf8)
            hunks = await InlineDiff.load(file: file, root: dir.path).hunks
            try require(hunks.count < 20, "\(c.name): no progress")
        }
        #expect(text == c.index, "\(c.name) one by one: \(text.debugDescription)")
    }

    @Test func crlfLinesAreSplitAtTheLineFeed() {
        // Swift treats "\r\n" as one Character, so splitting on "\n" must not see it as one line.
        let diff = InlineDiff.parse("diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -2 +2,2 @@\n-b\r\n+B\r\n+c\r\n")
        #expect(diff.hunks.count == 1)
        #expect(InlineDiff.revertingAll(diff.hunks, in: "a\r\nB\r\nc\r\n") == "a\r\nb\r\n")
    }

    @Test func discardAllEmptiesAnUntrackedFile() async throws {
        let dir = try temporaryFolder("hearth-inline")
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["init", "-q"]
        p.currentDirectoryURL = dir
        try p.run(); p.waitUntilExit()
        let file = dir.appendingPathComponent("new.txt")
        try "x\ny\n".write(to: file, atomically: true, encoding: .utf8)
        let diff = await InlineDiff.load(file: file, root: dir.path)
        #expect(diff.untracked)
        #expect(InlineDiff.revertingAll(diff.hunks, in: "x\ny\n") == "")
    }
}
