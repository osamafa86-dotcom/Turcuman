import Foundation
import Observation
import SwiftUI
import Testing
import UIKit
@testable import Tercuman

/// The sheet hosted in a window: its content is built once and keeps its state while the room the sheet has
/// changes from "fits" to "does not fit" and back (the keyboard taking and giving back part of a half).
@MainActor
struct HalfSheetTests {
    @Test func contentKeepsItsStateWhenTheRoomChanges() async throws {
        let room = Room()
        let log = AppearanceLog()
        let host = UIHostingController(rootView: RoomSample(room: room, log: log))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        // 600 pt: the 300 pt content fits; 200 pt: it does not and scrolls; then 600 pt again.
        for height: CGFloat in [600, 200, 600, 200, 600] {
            room.height = height
            await settle(host)
            #expect(log.appearances >= 1, "content shown at \(height) pt")
        }
        #expect(log.appearances == 1)
        #expect(log.tokens.count == 1)
    }

    /// Lets SwiftUI take the change and lay the window out again.
    private func settle(_ host: UIViewController) async {
        for _ in 0..<3 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}

/// The height the sheet's parent gives it.
@MainActor
@Observable
private final class Room {
    var height: CGFloat = 600
}

/// How often the sheet's content appeared, and the identities its state had.
@MainActor
private final class AppearanceLog {
    var appearances = 0
    var tokens: Set<UUID> = []
}

private struct RoomSample: View {
    let room: Room
    let log: AppearanceLog

    var body: some View {
        ThemeScope(.ink) {
            VStack(spacing: 0) {
                HalfSheet(isPresented: .constant(true), closeLabel: "close") {
                    StatefulContent(log: log)
                }
                .frame(height: room.height)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Content with its own state: a token made once per identity, recorded each time it appears.
private struct StatefulContent: View {
    let log: AppearanceLog
    @State private var token = UUID()

    var body: some View {
        Color.clear
            .frame(height: 300)
            .onAppear {
                log.appearances += 1
                log.tokens.insert(token)
            }
    }
}
