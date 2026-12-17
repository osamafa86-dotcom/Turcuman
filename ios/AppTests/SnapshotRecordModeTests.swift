import Foundation
import Testing

/// swift-snapshot-testing reads its record mode from `SNAPSHOT_TESTING_RECORD` in the test process. The CI
/// workflow sets it through `TEST_RUNNER_SNAPSHOT_TESTING_RECORD` and writes the value it expects to
/// `ios/build/expected-snapshot-record-mode`, a channel that does not depend on the environment being checked.
/// The value seen here is written to `ios/build/observed-snapshot-record-mode` for the workflow to report.
/// Outside CI, where no expected file exists, the test only checks that a value present is one the library
/// knows.
struct SnapshotRecordModeTests {
    @Test func recordModeReachesTheTestProcess() throws {
        let observed = ProcessInfo.processInfo.environment["SNAPSHOT_TESTING_RECORD"]
        let build = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try (observed ?? "(unset)").write(
            to: build.appendingPathComponent("observed-snapshot-record-mode"), atomically: true, encoding: .utf8)

        if let observed {
            #expect(["all", "missing", "failed", "never"].contains(observed))
        }
        let expectedFile = build.appendingPathComponent("expected-snapshot-record-mode")
        if FileManager.default.fileExists(atPath: expectedFile.path) {
            let expected = try String(contentsOf: expectedFile, encoding: .utf8)
            #expect(observed == expected)
        }
    }
}
