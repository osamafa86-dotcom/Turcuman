// One live session per install (spec section 5, "History").
import Foundation

/// Who holds the one live session of this install: the engine closes an older connection of the same install with
/// 4409, which would end it for good.
@MainActor public final class SessionSlot {
    private var holder: SessionClient?

    public init() {}

    /// Stops the client that held the slot (it says `bye`), unless it is `client`, and makes `client` the holder.
    public func take(_ client: SessionClient) {
        let previous = holder
        holder = client
        if let previous, previous !== client { previous.stop() }
    }

    /// Forgets `client` if it holds the slot.
    public func release(_ client: SessionClient) {
        if holder === client { holder = nil }
    }
}
