import Foundation
import Testing
import TercumanCore

@Suite struct FixtureConformanceTests {
    @Test(arguments: ["rent-dialogue", "fix-a-word", "keep-a-word", "ptt", "pause-resume", "echo-and-noise", "failures"])
    func replayingServerLinesGivesTheExpectedSnapshot(name: String) throws {
        var state = ConversationState()
        for line in try Fixtures.lines(name) where line.dir == "s2c" {
            if let json = line.msg, let msg = Wire.decodeServer(json) {
                state = reduce(state, msg, pair: LanguagePair(mine: .ar, guest: .tr))
            }
        }
        let expected = try String(contentsOf: repoRoot.appending(path: "protocol/fixtures/\(name).expected.json"), encoding: .utf8)
        #expect(try JSONValue(state.snapshotJSON()) == JSONValue(expected))
    }
}
