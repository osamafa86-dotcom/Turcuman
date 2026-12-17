import Foundation
import Testing

@Test func theSharedFixturesAreReachable() {
    #expect(FileManager.default.fileExists(atPath: repoRoot.appending(path: "protocol/fixtures/rent-dialogue.jsonl").path))
}
