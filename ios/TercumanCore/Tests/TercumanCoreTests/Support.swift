import Foundation

/// The repository root, where `protocol/` and `design/` live. This file is
/// `ios/TercumanCore/Tests/TercumanCoreTests/Support.swift`, five directories below it.
let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 1...5 { url.deleteLastPathComponent() }
    return url
}()
