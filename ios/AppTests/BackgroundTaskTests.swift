import Foundation
import Testing
@testable import Tercuman
import TercumanCore
import UIKit

/// Background tasks the test hands out and expires; ids count from 1, so none is `.invalid`.
@MainActor final class FakeBackgroundTasks: BackgroundTasks {
    private(set) var begun: [UIBackgroundTaskIdentifier] = []
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    /// Calls the expiration handler inside `begin`, before the id is returned (no background time left).
    var expireDuringBegin = false
    private var expirations: [UIBackgroundTaskIdentifier: @MainActor @Sendable () -> Void] = [:]

    func begin(expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier {
        let id = UIBackgroundTaskIdentifier(rawValue: begun.count + 1)
        begun.append(id)
        expirations[id] = expiration
        if expireDuringBegin { expiration() }
        return id
    }

    func end(_ id: UIBackgroundTaskIdentifier) { ended.append(id) }

    /// iOS says the time of `id` is up.
    func expire(_ id: UIBackgroundTaskIdentifier) { expirations[id]?() }
}

private func task(_ n: Int) -> UIBackgroundTaskIdentifier { UIBackgroundTaskIdentifier(rawValue: n) }

/// `ConversationModel.inBackgroundTask`: every task it begins is ended exactly once, after the grace or at expiry.
@MainActor
@Suite(.serialized)
struct BackgroundTaskTests {
    let tasks = FakeBackgroundTasks()

    @Test func theTaskIsEndedOnceAfterTheGrace() async {
        var ran = false
        ConversationModel.inBackgroundTask({ ran = true }, tasks: tasks, grace: .milliseconds(50))
        #expect(ran)
        #expect(tasks.begun == [task(1)])
        #expect(tasks.ended.isEmpty) // not before the grace
        #expect(await eventually { tasks.ended == [task(1)] })
        tasks.expire(task(1)) // a late expiration ends nothing more
        try? await Task.sleep(for: .milliseconds(200))
        #expect(tasks.ended == [task(1)])
    }

    @Test func theTaskIsEndedOnceWhenItExpiresBeforeTheGrace() async {
        ConversationModel.inBackgroundTask({}, tasks: tasks, grace: .milliseconds(300))
        tasks.expire(task(1))
        #expect(tasks.ended == [task(1)])
        try? await Task.sleep(for: .milliseconds(600))
        #expect(tasks.ended == [task(1)])
    }

    @Test func anExpirationBeforeTheIdIsKnownEndsThatTaskOnce() async {
        tasks.expireDuringBegin = true
        ConversationModel.inBackgroundTask({}, tasks: tasks, grace: .milliseconds(300))
        #expect(tasks.ended == [task(1)])
        #expect(!tasks.ended.contains(.invalid))
        try? await Task.sleep(for: .milliseconds(600))
        #expect(tasks.ended == [task(1)])
    }

    @Test func onHiddenTwiceInARowBeginsTwoTasksEachEndedOnce() async throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let tasks = tasks
        let container = AppContainer(
            strings: try AppContainer.bundledStrings(), defaults: scratch.defaults, mic: FakeMic(), sink: FakeSink(),
            route: FakeRoute(), newTransport: TransportFactory().make,
            aroundHidden: { ConversationModel.inBackgroundTask($0, tasks: tasks, grace: .milliseconds(50)) }
        )
        container.conversation.onVisible()
        container.conversation.onHidden()
        container.conversation.onHidden()
        #expect(tasks.begun == [task(1), task(2)])
        #expect(await eventually { tasks.ended.count == 2 })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(tasks.ended.sorted { $0.rawValue < $1.rawValue } == [task(1), task(2)])
    }
}
